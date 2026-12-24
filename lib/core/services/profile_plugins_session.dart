import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/hermes_profile.dart';
import '../models/profile_plugins.dart';
import '../models/profile_skills.dart';
import '../models/skill_reader.dart';
import '../models/wing_plugin.dart';
import 'administration_repository.dart';
import 'mcp_error.dart';
import 'skill_reader_session.dart';
import 'wing_plugin_releases.dart';
import 'workspace_connection_failure.dart';
import 'ws_client.dart';

/// One captured profile's plugin inventory, settings, maintenance, and market
/// session; no background polling or journal.
class ProfilePluginsSession extends ChangeNotifier {
  ProfilePluginsSession(
    this._profile, {
    Future<WingPluginRelease> Function({bool forceRefresh})? readWingRelease,
  }) : _readWingRelease = readWingRelease ?? readWingPluginRelease {
    _profile.server.retain();
  }
  final ProfileAdministration _profile;
  final Future<WingPluginRelease> Function({bool forceRefresh})
      _readWingRelease;
  ProfileAdministration get profile => _profile;
  Future<WingPluginRelease> Function({bool forceRefresh}) get readWingRelease =>
      _readWingRelease;
  String get scopeLabel => _profile.label;
  String get profileName => _profile.name;
  WorkspaceScope get profileScope => _profile.scope;

  /// Creates an independent session bound to [profileName] on the same server
  /// while preserving the configured Wing release reader.
  ProfilePluginsSession forProfileName(String profileName) =>
      ProfilePluginsSession(
        _profile.server.profile(profileName),
        readWingRelease: _readWingRelease,
      );

  ProfilePluginsState _state = ProfilePluginsState(
    hasObservation: false,
    rows: const [],
    phase: ProfilePluginsPhase.idle,
    verified: false,
    error: null,
    retryable: false,
    acknowledgement: null,
    maintenance: null,
  );
  ProfilePluginsState get state => _state;

  bool _disposed = false;
  int _generation = 0, _notificationDepth = 0;
  int _catalogGeneration = 0;
  int _autoUpdateGeneration = 0;
  int _wingCardsGeneration = 0;
  int _wingGithubReleaseGeneration = 0;
  bool _wingGithubReleaseLoading = false;

  bool get canRecover => !_disposed && !_state.busy && _state.retryable;
  bool _active(int generation) => !_disposed && generation == _generation;

  void _publish(ProfilePluginsState state) {
    if (_disposed) {
      return;
    }
    _state = state;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      if (_disposed && _notificationDepth == 0) {
        super.dispose();
      }
    }
  }

  ProfilePluginsState _copyState({
    bool? hasObservation,
    Iterable<ProfilePlugin>? rows,
    ProfilePluginsPhase? phase,
    bool? verified,
    String? error,
    bool clearError = false,
    PluginRemoteProfileRefusal? remoteProfileRefusal,
    bool clearRemoteProfileRefusal = false,
    bool? retryable,
    ProfilePluginAcknowledgement? acknowledgement,
    PluginMaintenanceResult? maintenance,
    bool clearMaintenance = false,
    PluginAutoUpdateState? autoUpdate,
    bool? autoUpdateLoading,
    bool? autoUpdateLoaded,
    Iterable<PluginCatalogEntry>? catalog,
    bool? catalogLoaded,
    bool? catalogLoading,
    String? catalogError,
    bool clearCatalogError = false,
    Map<String, PluginActivationReceipt>? activations,
    ActivePluginInstall? activeInstall,
    bool clearActiveInstall = false,
    Set<String>? disabledSkills,
    Map<String, String>? pluginOrigins,
    WingPluginCardsState? wingCards,
    bool clearWingCards = false,
    bool? wingCardsLoading,
    String? wingCardsError,
    bool clearWingCardsError = false,
    String? busyWingToolset,
    bool clearBusyWingToolset = false,
    String? wingGithubVersion,
  }) => ProfilePluginsState(
    hasObservation: hasObservation ?? _state.hasObservation,
    rows: rows ?? _state.rows,
    phase: phase ?? _state.phase,
    verified: verified ?? _state.verified,
    error: clearError ? null : (error ?? _state.error),
    remoteProfileRefusal: (clearError || clearRemoteProfileRefusal)
        ? null
        : (remoteProfileRefusal ?? _state.remoteProfileRefusal),
    retryable: retryable ?? _state.retryable,
    acknowledgement: acknowledgement ?? _state.acknowledgement,
    maintenance: clearMaintenance ? null : (maintenance ?? _state.maintenance),
    autoUpdate: autoUpdate ?? _state.autoUpdate,
    autoUpdateLoading: autoUpdateLoading ?? _state.autoUpdateLoading,
    autoUpdateLoaded: autoUpdateLoaded ?? _state.autoUpdateLoaded,
    catalog: catalog ?? _state.catalog,
    catalogLoaded: catalogLoaded ?? _state.catalogLoaded,
    catalogLoading: catalogLoading ?? _state.catalogLoading,
    catalogError: clearCatalogError
        ? null
        : (catalogError ?? _state.catalogError),
    activations: activations ?? _state.activations,
    activeInstall: clearActiveInstall
        ? null
        : (activeInstall ?? _state.activeInstall),
    disabledSkills: disabledSkills ?? _state.disabledSkills,
    pluginOrigins: pluginOrigins ?? _state.pluginOrigins,
    wingCards: clearWingCards ? null : (wingCards ?? _state.wingCards),
    wingCardsLoading: wingCardsLoading ?? _state.wingCardsLoading,
    wingCardsError: clearWingCardsError
        ? null
        : (wingCardsError ?? _state.wingCardsError),
    busyWingToolset: clearBusyWingToolset
        ? null
        : (busyWingToolset ?? _state.busyWingToolset),
    wingGithubVersion: wingGithubVersion ?? _state.wingGithubVersion,
  );

  static bool _isServerRpcRefusal(Object error) =>
      error is JsonRpcError && !isTemporaryWorkspaceFailure(error);

  String _readError(Object error) {
    if (error is FormatException) {
      return 'The server returned an invalid response.';
    }
    if (error is JsonRpcError) {
      if (error.reason == 'connection_closed') {
        return 'Connection to Hermes was interrupted. Check the connection and retry.';
      }
      if (error.reason == 'request_timeout') {
        return 'Hermes took too long to respond. Check the connection and retry.';
      }
      if (!isTemporaryWorkspaceFailure(error)) {
        return mcpErrorMessage(
          error.message,
          summary: 'Hermes refused the plugin request.',
        );
      }
    }
    if (error is AdministrationFailure && error.serverError != null) {
      return mcpErrorMessage(
        error.serverError,
        summary: error.message,
      );
    }
    return administrationError(error);
  }

  Future<List<ProfilePlugin>> _read() async => ProfilePlugin.inventory(
    await _profile.rpc('plugins.manage', const {'action': 'list'}),
  );

  Future<Map<String, dynamic>> _callPluginsRpc(
    Map<String, dynamic> params, {
    required bool mutation,
    required bool Function() isActive,
    VoidCallback? onDispatched,
  }) async {
    if (mutation) {
      await _profile.requireProfile();
      if (!isActive()) {
        throw StateError('Plugins session retired');
      }
    }
    await _profile.gateway.connect();
    if (!isActive()) {
      throw StateError('Plugins session retired');
    }
    onDispatched?.call();
    return _profile.gateway.call('plugins.manage', params);
  }

  Map<String, PluginActivationReceipt> _withActivation(
    String key,
    PluginActivationReceipt? receipt,
  ) {
    if (receipt == null) return _state.activations;
    return {..._state.activations, key: receipt};
  }

  Future<void> refresh() async {
    if (_disposed || _state.busy) {
      return;
    }
    final generation = ++_generation;
    _profile.server.retain();
    final previous = _state;
    try {
      _publish(
        _copyState(
          rows: previous.rows,
          hasObservation: previous.hasObservation,
          phase: ProfilePluginsPhase.loading,
          verified: false,
          clearError: true,
          retryable: false,
        ),
      );
      if (!_active(generation)) {
        return;
      }
      final rows = await _read();
      if (!_active(generation)) {
        return;
      }
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: true,
          hasObservation: true,
          clearError: true,
          retryable: false,
        ),
      );
    } catch (error) {
      if (!_active(generation)) {
        return;
      }
      _publish(
        _copyState(
          rows: previous.rows,
          phase: ProfilePluginsPhase.idle,
          hasObservation: previous.hasObservation,
          verified: false,
          error: _readError(error),
          retryable: isTemporaryWorkspaceFailure(error),
        ),
      );
    } finally {
      _profile.server.release();
    }
  }

  /// Reads profile-level `plugins.auto_apply`. Tolerates older servers that
  /// do not expose the `auto_update` action without disrupting inventory.
  Future<void> loadAutoUpdate() async {
    if (_disposed || _state.autoUpdateLoading) return;
    final generation = ++_autoUpdateGeneration;
    _profile.server.retain();
    _publish(_copyState(autoUpdateLoading: true));
    try {
      final response = await _callPluginsRpc(
        const {'action': 'auto_update'},
        mutation: false,
        isActive: () => !_disposed && generation == _autoUpdateGeneration,
      );
      if (_disposed || generation != _autoUpdateGeneration) return;
      final parsed = PluginAutoUpdateState.decode(response);
      _publish(
        _copyState(
          autoUpdate: parsed,
          autoUpdateLoading: false,
          autoUpdateLoaded: true,
        ),
      );
    } catch (_) {
      if (_disposed || generation != _autoUpdateGeneration) return;
      // Optional on older Hermes servers; settle loading without disrupting inventory.
      _publish(
        _copyState(
          autoUpdateLoading: false,
          autoUpdateLoaded: true,
        ),
      );
    } finally {
      _profile.server.release();
    }
  }

  Future<bool> setAutoUpdate(bool enable) async {
    if (_disposed || _state.busy) return false;
    final generation = ++_generation;
    var dispatched = false;
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.saving,
          clearError: true,
          retryable: false,
        ),
      );
      if (!_active(generation)) return false;
      final response = await _callPluginsRpc(
        {'action': 'auto_update', 'enable': enable},
        mutation: true,
        isActive: () => _active(generation),
        onDispatched: () => dispatched = true,
      );
      if (!_active(generation)) return false;
      final updated = PluginAutoUpdateState.decode(response);
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.idle,
          autoUpdate: updated,
          autoUpdateLoading: false,
          autoUpdateLoaded: true,
          clearError: true,
          retryable: false,
        ),
      );
      return true;
    } catch (error) {
      if (!_active(generation)) return false;
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.idle,
          error: dispatched && !_isServerRpcRefusal(error) && error is! AdministrationFailure
              ? 'Auto-update setting could not be confirmed. Refresh before trying again.'
              : _readError(error),
          retryable: false,
        ),
      );
      return false;
    } finally {
      _profile.server.release();
    }
  }

  Future<void> toggle(
    ProfilePlugin opening,
    bool enabled, {
    bool force = false,
  }) async {
    if (_disposed ||
        !_state.canToggle ||
        !_state.rows.any((row) => identical(row, opening))) {
      return;
    }
    final generation = ++_generation;
    final previous = _state;
    var rows = previous.rows;
    var dispatched = false;
    var refusedCleanly = false;
    ProfilePluginAcknowledgement? acknowledgement;
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.saving,
          hasObservation: previous.hasObservation,
          verified: false,
          clearError: true,
          retryable: false,
        ),
      );
      if (!_active(generation)) {
        return;
      }
      rows = await _read();
      if (!_active(generation)) {
        return;
      }
      final current = rows.where((row) => row.key == opening.key).firstOrNull;
      if (current == null || !current.sameIdentity(opening)) {
        throw const AdministrationFailure(
          'Plugin inventory changed. Refresh to continue.',
        );
      }
      if (current.enabled != enabled) {
        if (current.status != opening.status) {
          throw const AdministrationFailure(
            'Plugin setting changed elsewhere. Refresh to continue.',
          );
        }
        await _profile.requireProfile();
        if (!_active(generation)) {
          return;
        }
        final Map<String, dynamic> response;
        if (force) {
          await _profile.gateway.connect();
          if (!_active(generation)) {
            return;
          }
          dispatched = true;
          response = await _profile.gateway.call('plugins.manage', {
            'action': 'toggle',
            'key': opening.key,
            'enable': enabled,
            'force': true,
          });
        } else {
          response = await _profile.gateway.togglePlugin(
            opening.key,
            enabled,
            canDispatch: () => _active(generation),
            onDispatched: () => dispatched = true,
          );
        }
        if (response['ok'] == false) {
          refusedCleanly = true;
          throw AdministrationFailure(
            'Hermes refused to update ${opening.name}.',
            serverError: response['error'] is String
                ? response['error'] as String
                : null,
          );
        }
        acknowledgement = ProfilePluginAcknowledgement.decode(
          response,
          opening.key,
          enabled,
        );
        if (!_active(generation)) {
          return;
        }
        rows = await _read();
        if (!_active(generation)) {
          return;
        }
        final after = rows.where((row) => row.key == opening.key).firstOrNull;
        if (after == null ||
            !after.sameIdentity(opening) ||
            after.enabled != enabled) {
          throw const AdministrationFailure(
            'Plugin change saved, but current settings differ. Refresh to continue.',
          );
        }
      }
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: true,
          hasObservation: true,
          clearError: true,
          retryable: false,
          acknowledgement: acknowledgement ?? previous.acknowledgement,
          activations: _withActivation(opening.key, acknowledgement?.activation),
        ),
      );
    } catch (error) {
      if (!_active(generation)) {
        return;
      }
      final cleanRefusal =
          acknowledgement == null &&
          (refusedCleanly || _isServerRpcRefusal(error));
      final rawServerMessage = error is JsonRpcError
          ? error.message
          : error is AdministrationFailure
          ? (error.serverError ?? error.message)
          : null;
      final remoteRefusal = cleanRefusal && !enabled && !force
          ? PluginRemoteProfileRefusal.tryParse(
              rawServerMessage,
              fallbackAction: 'disable',
              fallbackPluginName: opening.name,
            )
          : null;
      final message = acknowledgement != null
          ? error is AdministrationFailure
                ? error.message
                : 'Plugin change saved. Current inventory is unavailable; refresh to check it.'
          : cleanRefusal
          ? _readError(error)
          : dispatched
          ? 'Plugin change could not be confirmed. Refresh before trying again.'
          : _readError(error);
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: cleanRefusal,
          hasObservation: cleanRefusal ? true : previous.hasObservation,
          error: message,
          remoteProfileRefusal: remoteRefusal,
          clearRemoteProfileRefusal: remoteRefusal == null,
          retryable: false,
          acknowledgement: acknowledgement ?? previous.acknowledgement,
          activations: _withActivation(opening.key, acknowledgement?.activation),
        ),
      );
    } finally {
      _profile.server.release();
    }
  }

  /// Writes non-secret `config_schema` values for [plugin]. Secret schema keys
  /// are always stripped and never transmitted over `plugins.manage settings`.
  Future<bool> saveSettings(
    ProfilePlugin plugin,
    Map<String, Object?> values,
  ) async {
    if (_disposed || !_state.canToggle) return false;
    final secretKeys = {
      for (final field in plugin.settingsSchema)
        if (field.isSecret) field.key,
    };
    final nonSecretValues = <String, dynamic>{
      for (final entry in values.entries)
        if (!secretKeys.contains(entry.key)) entry.key: entry.value,
    };
    final generation = ++_generation;
    var rows = _state.rows;
    var dispatched = false;
    var acknowledged = false;
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.saving,
          verified: false,
          clearError: true,
          retryable: false,
        ),
      );
      if (!_active(generation)) return false;
      final response = await _callPluginsRpc(
        {
          'action': 'settings',
          'key': plugin.key,
          'values': nonSecretValues,
        },
        mutation: true,
        isActive: () => _active(generation),
        onDispatched: () => dispatched = true,
      );
      if (!_active(generation)) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure.rejected(response);
      }
      acknowledged = true;
      rows = await _read();
      if (!_active(generation)) return false;
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: true,
          hasObservation: true,
          clearError: true,
          retryable: false,
        ),
      );
      return true;
    } catch (error) {
      if (!_active(generation)) return false;
      final definite =
          _isServerRpcRefusal(error) || error is AdministrationFailure;
      final message = acknowledged
          ? 'Settings saved. Current plugin inventory is unavailable; refresh to check.'
          : definite
          ? _readError(error)
          : dispatched
          ? 'Plugin settings could not be confirmed. Refresh before trying again.'
          : _readError(error);
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: !dispatched && definite,
          error: message,
          retryable: false,
        ),
      );
      return false;
    } finally {
      _profile.server.release();
    }
  }

  /// Dismisses the last batch maintenance receipt without discarding inventory.
  void clearMaintenance() {
    if (_disposed || _state.busy || _state.maintenance == null) return;
    _publish(_copyState(clearMaintenance: true));
  }

  /// Clears a plugin's activation receipt once read or auto-dismissed.
  void clearActivation(String pluginKey) {
    if (_disposed || !_state.activations.containsKey(pluginKey)) return;
    final next = {..._state.activations}..remove(pluginKey);
    _publish(_copyState(activations: next));
  }

  /// Updates a single user-installed plugin. Returns a structured outcome so
  /// the caller can present capability-delta consent or caution scan review.
  Future<PluginSingleUpdateOutcome?> updatePlugin(
    ProfilePlugin plugin, {
    bool acceptCapabilities = false,
    bool force = false,
  }) async {
    if (_disposed || !_state.canToggle) return null;
    final generation = ++_generation;
    var rows = _state.rows;
    var dispatched = false;
    var refusedCleanly = false;
    PluginSingleUpdateOutcome? outcome;
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.updating,
          verified: false,
          clearError: true,
          retryable: false,
        ),
      );
      if (!_active(generation)) return null;
      final response = await _callPluginsRpc(
        {
          'action': 'update',
          'name': plugin.key,
          if (acceptCapabilities) 'accept_capabilities': true,
          if (force) 'force': true,
        },
        mutation: true,
        isActive: () => _active(generation),
        onDispatched: () => dispatched = true,
      );
      if (!_active(generation)) return null;
      if (response['ok'] == false &&
          response['consent_required'] != true &&
          response['scan_blocked'] != true) {
        final serverError = response['error'] is String
            ? response['error'] as String
            : null;
        final scanOutcome = serverError == null
            ? null
            : PluginSingleUpdateOutcome.tryDecodeScanBlockedError(
                serverError,
                fallbackName: plugin.name,
              );
        if (scanOutcome != null) {
          _publish(
            _copyState(
              rows: rows,
              phase: ProfilePluginsPhase.idle,
              verified: true,
              clearError: true,
              retryable: false,
            ),
          );
          return scanOutcome;
        }
        refusedCleanly = true;
        throw AdministrationFailure(
          'Hermes refused to update ${plugin.name}.',
          serverError: serverError,
        );
      }
      outcome = PluginSingleUpdateOutcome.decode(response, plugin.name);
      if (outcome.kind == PluginSingleUpdateKind.consentRequired ||
          outcome.kind == PluginSingleUpdateKind.scanBlocked) {
        // Nothing changed on disk; restore verified state so user can review & retry.
        _publish(
          _copyState(
            rows: rows,
            phase: ProfilePluginsPhase.idle,
            verified: true,
            clearError: true,
            retryable: false,
          ),
        );
        return outcome;
      }
      final nextActivations = _withActivation(plugin.key, outcome.activation);
      final nextMaintenance = _state.maintenance?.withResolvedPlugin(
        key: plugin.key,
        name: plugin.name,
        updated: outcome.kind == PluginSingleUpdateKind.updated,
      );
      rows = await _read();
      if (!_active(generation)) return outcome;
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: true,
          hasObservation: true,
          clearError: true,
          retryable: false,
          maintenance: nextMaintenance,
          activations: nextActivations,
        ),
      );
      return outcome;
    } catch (error) {
      if (!_active(generation)) return outcome;
      if (outcome == null && _isServerRpcRefusal(error)) {
        final scanOutcome = PluginSingleUpdateOutcome.tryDecodeScanBlockedError(
          (error as JsonRpcError).message,
          fallbackName: plugin.name,
        );
        if (scanOutcome != null) {
          _publish(
            _copyState(
              rows: rows,
              phase: ProfilePluginsPhase.idle,
              verified: true,
              clearError: true,
              retryable: false,
            ),
          );
          return scanOutcome;
        }
      }
      final definite =
          _isServerRpcRefusal(error) || error is AdministrationFailure;
      final message = outcome != null
          ? 'Plugin updated. Current inventory is unavailable; refresh to check it.'
          : definite
          ? _readError(error)
          : dispatched
          ? 'Plugin update could not be confirmed. Refresh before trying again.'
          : _readError(error);
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: refusedCleanly,
          error: message,
          retryable: false,
          activations: _withActivation(plugin.key, outcome?.activation),
        ),
      );
      return outcome;
    } finally {
      _profile.server.release();
    }
  }

  /// Removes a user-installed plugin and surfaces `cleared_memory_provider`.
  Future<PluginRemoveOutcome?> removePlugin(
    ProfilePlugin plugin, {
    bool force = false,
  }) async {
    if (_disposed || !_state.canToggle || !plugin.isUserInstall) return null;
    final generation = ++_generation;
    var rows = _state.rows;
    var dispatched = false;
    var refusedCleanly = false;
    PluginRemoveOutcome? outcome;
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.removing,
          verified: false,
          clearError: true,
          retryable: false,
        ),
      );
      if (!_active(generation)) return null;
      final response = await _callPluginsRpc(
        {
          'action': 'remove',
          'name': plugin.key,
          if (force) 'force': true,
        },
        mutation: true,
        isActive: () => _active(generation),
        onDispatched: () => dispatched = true,
      );
      if (!_active(generation)) return null;
      if (response['ok'] == false) {
        refusedCleanly = true;
        throw AdministrationFailure(
          'Hermes refused to remove ${plugin.name}.',
          serverError: response['error'] is String
              ? response['error'] as String
              : null,
        );
      }
      outcome = PluginRemoveOutcome.decode(response, plugin.name);
      rows = await _read();
      if (!_active(generation)) return outcome;
      final nextActivations = {..._state.activations}..remove(plugin.key);
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: true,
          hasObservation: true,
          clearError: true,
          retryable: false,
          activations: nextActivations,
        ),
      );
      return outcome;
    } catch (error) {
      if (!_active(generation)) return outcome;
      final cleanRefusal =
          outcome == null && (refusedCleanly || _isServerRpcRefusal(error));
      final definite =
          _isServerRpcRefusal(error) || error is AdministrationFailure;
      final rawServerMessage = error is JsonRpcError
          ? error.message
          : error is AdministrationFailure
          ? (error.serverError ?? error.message)
          : null;
      final remoteRefusal = cleanRefusal && !force
          ? PluginRemoteProfileRefusal.tryParse(
              rawServerMessage,
              fallbackAction: 'remove',
              fallbackPluginName: plugin.name,
            )
          : null;
      final message = outcome != null
          ? 'Plugin removed. Current inventory is unavailable; refresh to check it.'
          : definite
          ? _readError(error)
          : dispatched
          ? 'Plugin removal could not be confirmed. Refresh before trying again.'
          : _readError(error);
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: cleanRefusal,
          error: message,
          remoteProfileRefusal: remoteRefusal,
          clearRemoteProfileRefusal: remoteRefusal == null,
          retryable: false,
        ),
      );
      return outcome;
    } finally {
      _profile.server.release();
    }
  }

  /// Read-only pre-install inspection of a catalog entry or Git URL.
  Future<PluginInspectResult?> inspectSource({
    String? catalogName,
    String? repo,
  }) async {
    if (_disposed || _state.busy) return null;
    final trimmedCatalog = catalogName?.trim();
    final trimmedRepo = repo?.trim();
    if ((trimmedCatalog == null || trimmedCatalog.isEmpty) &&
        (trimmedRepo == null || trimmedRepo.isEmpty)) {
      return null;
    }
    final generation = ++_generation;
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.inspecting,
          clearError: true,
          retryable: false,
        ),
      );
      if (!_active(generation)) return null;
      final response = await _callPluginsRpc(
        {
          'action': 'inspect',
          if (trimmedCatalog != null && trimmedCatalog.isNotEmpty)
            'catalog_name': trimmedCatalog,
          if (trimmedRepo != null && trimmedRepo.isNotEmpty)
            'repo': trimmedRepo,
        },
        mutation: false,
        isActive: () => _active(generation),
      );
      if (!_active(generation)) return null;
      final result = PluginInspectResult.decode(response);
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.idle,
          clearError: true,
          retryable: false,
        ),
      );
      return result;
    } catch (error) {
      if (!_active(generation)) return null;
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.idle,
          error: _readError(error),
          retryable: false,
        ),
      );
      return null;
    } finally {
      _profile.server.release();
    }
  }

  /// Installs the agent half of a plugin from the catalog or a Git repo URL.
  /// Desktop JS halves are never installed on Android. Returns a structured
  /// scan-blocked outcome when Hermes blocks on a security scan so the caller
  /// can present findings and (for a `caution` verdict) let the user retry
  /// with `force: true`.
  Future<PluginInstallOutcome?> installPlugin({
    String? catalogName,
    String? repo,
    String? displayName,
    String? inspectedSha,
    Map<String, String>? capabilityConsent,
    String? ref,
    bool enable = true,
    bool force = false,
  }) async {
    if (_disposed || _state.busy) return null;
    final trimmedCatalog = catalogName?.trim();
    final trimmedRepo = repo?.trim();
    if ((trimmedCatalog == null || trimmedCatalog.isEmpty) &&
        (trimmedRepo == null || trimmedRepo.isEmpty)) {
      return null;
    }
    final consentSha = capabilityConsent?['sha']?.trim();
    final consentHash = capabilityConsent?['hash']?.trim();
    final wireCapabilityConsent =
        consentSha != null &&
            consentSha.isNotEmpty &&
            consentHash != null &&
            consentHash.isNotEmpty
        ? {'sha': consentSha, 'hash': consentHash}
        : null;
    final fallbackName = (displayName?.trim().isNotEmpty ?? false)
        ? displayName!.trim()
        : (trimmedCatalog != null && trimmedCatalog.isNotEmpty)
        ? trimmedCatalog
        : trimmedRepo!;
    final generation = ++_generation;
    var rows = _state.rows;
    final previousVerified = _state.verified;
    var dispatched = false;
    PluginInstallOutcome? outcome;
    final activeInstall = ActivePluginInstall(
      displayName: fallbackName,
      sourceLabel: trimmedRepo != null && trimmedRepo.isNotEmpty
          ? trimmedRepo
          : trimmedCatalog!,
      startedAt: DateTime.now(),
      inspectedSha: inspectedSha,
      cautionAccepted: force,
    );
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.installing,
          verified: false,
          clearError: true,
          retryable: false,
          activeInstall: activeInstall,
        ),
      );
      if (!_active(generation)) return null;
      final response = await _callPluginsRpc(
        {
          'action': 'install',
          if (trimmedCatalog != null && trimmedCatalog.isNotEmpty)
            'catalog_name': trimmedCatalog,
          if (trimmedRepo != null && trimmedRepo.isNotEmpty)
            'repo': trimmedRepo,
          if (inspectedSha != null && inspectedSha.isNotEmpty)
            'inspected_sha': inspectedSha,
          'capability_consent': ?wireCapabilityConsent,
          if (ref != null && ref.isNotEmpty) 'ref': ref,
          'enable': enable,
          if (force) 'force': true,
        },
        mutation: true,
        isActive: () => _active(generation),
        onDispatched: () => dispatched = true,
      );
      if (!_active(generation)) return null;
      if (response['ok'] == false && response['scan_blocked'] != true) {
        final serverError = response['error'] is String
            ? response['error'] as String
            : null;
        final scanOutcome = serverError == null
            ? null
            : PluginInstallOutcome.tryDecodeScanBlockedError(
                serverError,
                fallbackName: fallbackName,
              );
        if (scanOutcome != null) {
          _publish(
            _copyState(
              rows: rows,
              phase: ProfilePluginsPhase.idle,
              verified: previousVerified,
              clearError: true,
              retryable: false,
              clearActiveInstall: true,
            ),
          );
          return scanOutcome;
        }
        throw AdministrationFailure(
          'Hermes refused to install the plugin.',
          serverError: serverError,
        );
      }
      outcome = PluginInstallOutcome.decode(
        response,
        fallbackName: fallbackName,
      );
      if (outcome.isScanBlocked) {
        // Nothing was installed on disk; restore verified state so the user
        // can review the findings and retry with force if allowed.
        _publish(
          _copyState(
            rows: rows,
            phase: ProfilePluginsPhase.idle,
            verified: previousVerified,
            clearError: true,
            retryable: false,
            clearActiveInstall: true,
          ),
        );
        return outcome;
      }
      rows = await _read();
      if (!_active(generation)) return outcome;
      final installedRow = rows
          .where(
            (r) =>
                r.name == outcome!.pluginName ||
                r.key == outcome.pluginName ||
                (trimmedCatalog != null && r.catalogName == trimmedCatalog),
          )
          .firstOrNull;
      final activationKey = installedRow?.key ?? outcome.pluginName;
      final matchedCatalogName =
          trimmedCatalog ?? installedRow?.name ?? outcome.pluginName;
      final updatedCatalog = _state.catalog
          .map(
            (entry) => entry.name == matchedCatalogName
                ? PluginCatalogEntry(
                    name: entry.name,
                    repo: entry.repo,
                    sha: entry.sha,
                    description: entry.description,
                    tier: entry.tier,
                    subdir: entry.subdir,
                    platforms: entry.platforms,
                    title: entry.title,
                    version: entry.version,
                    category: entry.category,
                    maintainer: entry.maintainer,
                    installed: true,
                    installedSha:
                        installedRow?.installedSha ?? inspectedSha ?? entry.sha,
                    updateAvailable: false,
                    knownIssues: entry.knownIssues,
                    requiresEnv: entry.requiresEnv,
                  )
                : entry,
          )
          .toList();
      final nextOrigins =
          trimmedRepo != null && trimmedRepo.isNotEmpty
          ? {
              ..._state.pluginOrigins,
              activationKey: _scrubOriginUrl(trimmedRepo),
            }
          : _state.pluginOrigins;
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: true,
          hasObservation: true,
          clearError: true,
          retryable: false,
          catalog: updatedCatalog,
          activations: _withActivation(activationKey, outcome.activation),
          clearActiveInstall: true,
          pluginOrigins: nextOrigins,
        ),
      );
      return outcome;
    } catch (error) {
      if (!_active(generation)) return outcome;
      if (outcome == null && error is JsonRpcError) {
        final scanOutcome = PluginInstallOutcome.tryDecodeScanBlockedError(
          error.message,
          fallbackName: fallbackName,
        );
        if (scanOutcome != null) {
          _publish(
            _copyState(
              rows: rows,
              phase: ProfilePluginsPhase.idle,
              verified: previousVerified,
              clearError: true,
              retryable: false,
              clearActiveInstall: true,
            ),
          );
          return scanOutcome;
        }
      }
      final definite =
          _isServerRpcRefusal(error) || error is AdministrationFailure;
      final message = outcome != null
          ? 'Plugin installed. Current inventory is unavailable; refresh to check it.'
          : definite
          ? _readError(error)
          : dispatched
          ? 'Plugin install could not be confirmed. Refresh before trying again.'
          : _readError(error);
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: false,
          error: message,
          retryable: false,
          clearActiveInstall: true,
        ),
      );
      return outcome;
    } finally {
      _profile.server.release();
    }
  }

  /// Loads the curated Market catalog via `GET /api/dashboard/plugins/catalog`.
  /// Cached in session memory unless [forceRefresh] is true.
  Future<void> loadCatalog({bool forceRefresh = false}) async {
    if (_disposed) return;
    if (_state.catalogLoading) return;
    if (_state.catalogLoaded && !forceRefresh) return;
    final generation = ++_catalogGeneration;
    _profile.server.retain();
    _publish(
      _copyState(
        catalogLoading: true,
        clearCatalogError: true,
      ),
    );
    try {
      final response = await _profile.read('dashboard/plugins/catalog');
      if (_disposed || generation != _catalogGeneration) return;
      final entries = PluginCatalogEntry.decodeCatalog(response);
      _publish(
        _copyState(
          catalog: entries,
          catalogLoaded: true,
          catalogLoading: false,
          clearCatalogError: true,
        ),
      );
    } catch (error) {
      if (_disposed || generation != _catalogGeneration) return;
      _publish(
        _copyState(
          catalogLoading: false,
          catalogError: _readError(error),
        ),
      );
    } finally {
      _profile.server.release();
    }
  }

  /// Fast local search across cached Market catalog entries.
  List<PluginCatalogEntry> searchCatalog(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return _state.catalog;
    return [
      for (final entry in _state.catalog)
        if (entry.matches(normalized)) entry,
    ];
  }

  Future<void> updateInstalled() async {
    if (_disposed || !_state.canUpdate) return;
    final generation = ++_generation;
    final previous = _state;
    var rows = previous.rows;
    var dispatched = false;
    PluginMaintenanceResult? result;
    _profile.server.retain();
    _publish(
      _copyState(
        hasObservation: previous.hasObservation,
        rows: rows,
        phase: ProfilePluginsPhase.updating,
        verified: false,
        clearError: true,
        retryable: false,
      ),
    );
    try {
      if (!_active(generation)) return;
      await _profile.requireProfile();
      if (!_active(generation)) return;
      final response = await _profile.gateway.updateInstalledPlugins(
        canDispatch: () => _active(generation),
        onDispatched: () => dispatched = true,
      );
      result = PluginMaintenanceResult.decode(response);
      if (!_active(generation)) return;
      // Publish the received mixed outcome while retaining pending feedback
      // through readback. A later read failure must not erase this receipt.
      _publish(
        _copyState(
          hasObservation: previous.hasObservation,
          rows: rows,
          phase: ProfilePluginsPhase.updating,
          verified: false,
          clearError: true,
          retryable: false,
          maintenance: result,
        ),
      );
      if (!_active(generation)) return;
      rows = await _read();
      if (!_active(generation)) return;
      _publish(
        _copyState(
          hasObservation: true,
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: true,
          clearError: true,
          retryable: false,
          maintenance: result,
        ),
      );
    } catch (error) {
      if (!_active(generation)) return;
      _publish(
        _copyState(
          hasObservation: previous.hasObservation,
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: false,
          error: result != null
              ? 'Update results received. Current inventory is unavailable; refresh to check it.'
              : dispatched
              ? 'Plugin updates could not be confirmed. Refresh before trying again.'
              : _readError(error),
          retryable: false,
          maintenance: result ?? previous.maintenance,
        ),
      );
    } finally {
      _profile.server.release();
    }
  }

  /// Reader session for viewing a plugin-bundled skill's references and metadata.
  SkillReaderSession skillReader(SkillReaderTarget document) =>
      _profile.server.skillReader(document, profileName);

  /// Loads the skills bundled by [plugin] together with their live enabled
  /// state from `skills.disabled` and whether a same-name local skill exists.
  Future<List<PluginBundledSkill>> loadBundledSkills(
    ProfilePlugin plugin, {
    PluginActivationReceipt? activation,
  }) async {
    if (_disposed) return const [];
    _profile.server.retain();
    try {
      final disabledFuture = _readDisabledSkillNames();
      final localNamesFuture = _readLocalSkillNames();

      final rawSkills = <(String qualified, String bare, String desc, String? path)>[];
      final live = activation?.liveSkills ?? const <PluginLiveSkill>[];
      final installDir = plugin.installDir.trim();
      final skillsRoot = installDir.isNotEmpty
          ? p.posix.join(installDir, 'skills')
          : null;

      if (live.isNotEmpty) {
        for (final entry in live) {
          final qualified = entry.name.trim();
          if (qualified.isEmpty) continue;
          final colon = qualified.indexOf(':');
          final bare = colon >= 0 ? qualified.substring(colon + 1) : qualified;
          final sourcePath = skillsRoot != null && bare.isNotEmpty
              ? p.posix.join(skillsRoot, bare, 'SKILL.md')
              : null;
          rawSkills.add((qualified, bare, entry.description.trim(), sourcePath));
        }
      } else if (skillsRoot != null) {
        final listing = await _profile.read('fs/list', {'path': skillsRoot});
        final entries = listing['entries'];
        if (entries is List) {
          final dirs = entries
              .whereType<Map>()
              .where(
                (e) =>
                    e['isDirectory'] == true &&
                    e['name'] is String &&
                    (e['name'] as String).isNotEmpty &&
                    !(e['name'] as String).startsWith('.'),
              )
              .map((e) => e['name'] as String)
              .toList()
            ..sort();
          final namespace = _portableSkillNamespace(plugin.name);
          for (var i = 0; i < dirs.length; i += 4) {
            if (_disposed) return const [];
            final batch = dirs.skip(i).take(4);
            final readBatch = await Future.wait(
              batch.map((bare) async {
                final skillMd = p.posix.join(skillsRoot, bare, 'SKILL.md');
                final desc = await _readSkillFrontmatterDescription(skillMd);
                if (desc == null) return null;
                return ('$namespace:$bare', bare, desc, skillMd);
              }),
            );
            for (final item in readBatch) {
              if (item != null) rawSkills.add(item);
            }
          }
        }
      }

      final disabled = await disabledFuture;
      final localNames = await localNamesFuture;
      if (!_disposed) {
        _publish(_copyState(disabledSkills: disabled));
      }

      final result = <PluginBundledSkill>[
        for (final (qualified, bare, desc, sourcePath) in rawSkills)
          PluginBundledSkill(
            qualifiedName: qualified,
            bareName: bare,
            description: desc,
            enabled:
                !disabled.contains(qualified) && !disabled.contains(bare),
            sourcePath: sourcePath,
            hasLocalCopy: localNames.contains(bare),
          ),
      ]..sort((a, b) => a.bareName.compareTo(b.bareName));
      return List.unmodifiable(result);
    } finally {
      _profile.server.release();
    }
  }

  /// Reads the raw `SKILL.md` content for one plugin-bundled skill via stock
  /// `/api/fs/read-text` (or `/api/skills/content` fallback) for `SkillDocumentViewer`.
  Future<SkillInstructions> readBundledSkillDocument(
    PluginBundledSkill skill,
  ) async {
    _profile.server.retain();
    try {
      final path = skill.sourcePath;
      if (path != null && path.isNotEmpty) {
        final response = await _profile.read('fs/read-text', {'path': path});
        if (response['binary'] != false || response['text'] is! String) {
          throw const AdministrationFailure(
            'Skill instructions are unavailable.',
          );
        }
        return SkillInstructions(
          skill.qualifiedName,
          response['text'] as String,
          path,
        );
      }
      return SkillInstructions.decode(
        await _profile.read('skills/content', {'name': skill.qualifiedName}),
        skill.qualifiedName,
      );
    } finally {
      _profile.server.release();
    }
  }

  /// Persists enable/disable changes for a plugin's bundled skills using stock
  /// `PUT /api/skills/toggle`, sending only skills whose enabled state changed.
  Future<int> applyBundledSkillSelection(
    List<PluginBundledSkill> initial,
    Set<String> enabledQualifiedNames,
  ) async {
    if (_disposed) return 0;
    final changes = <(String qualified, bool target)>[
      for (final skill in initial)
        if (enabledQualifiedNames.contains(skill.qualifiedName) != skill.enabled)
          (skill.qualifiedName, enabledQualifiedNames.contains(skill.qualifiedName)),
    ];
    if (changes.isEmpty) return 0;
    _profile.server.retain();
    try {
      for (final (qualified, target) in changes) {
        if (_disposed) break;
        final result = await _profile.write('PUT', 'skills/toggle', {
          'name': qualified,
          'enabled': target,
        });
        if (result['ok'] != true) {
          throw AdministrationFailure(
            'Hermes refused to update skill "$qualified".',
            serverError: result['error'] is String
                ? result['error'] as String
                : null,
          );
        }
      }
      if (!_disposed) {
        final nextDisabled = {..._state.disabledSkills};
        for (final (qualified, target) in changes) {
          if (target) {
            nextDisabled.remove(qualified);
          } else {
            nextDisabled.add(qualified);
          }
        }
        _publish(_copyState(disabledSkills: nextDisabled));
      }
      return changes.length;
    } finally {
      _profile.server.release();
    }
  }

  /// Refreshes the profile's `skills.disabled` set into [state.disabledSkills]
  /// so plugin detail receipts can distinguish active vs disabled skills.
  Future<Set<String>> loadDisabledSkills() async {
    if (_disposed) return const {};
    _profile.server.retain();
    try {
      final disabled = await _readDisabledSkillNames();
      if (!_disposed) {
        _publish(_copyState(disabledSkills: disabled));
      }
      return disabled;
    } finally {
      _profile.server.release();
    }
  }

  /// Reads where [plugin] was originally installed from using stock Hermes's
  /// profile-local `plugins/.install-metadata.json` sidecar (with `.git/config`
  /// `remote "origin"` and catalog fallback), caching the result in state.
  Future<String?> loadPluginOrigin(ProfilePlugin plugin) async {
    if (_disposed || !plugin.isUserInstall) return null;
    final cached = _state.originFor(plugin);
    if (cached != null && cached.isNotEmpty) return cached;
    final installDir = plugin.installDir.trim();
    if (installDir.isEmpty) return null;

    _profile.server.retain();
    try {
      String? resolved;
      final pluginsDir = p.posix.dirname(installDir);
      final dirName = p.posix.basename(installDir);

      // 1. Stock Hermes sidecar: <hermes_home>/plugins/.install-metadata.json
      try {
        final metaResp = await _profile.read('fs/read-text', {
          'path': p.posix.join(pluginsDir, '.install-metadata.json'),
        });
        if (metaResp['binary'] == false && metaResp['text'] is String) {
          final raw = jsonDecode(
            (metaResp['text'] as String).replaceFirst('\uFEFF', ''),
          );
          if (raw is Map) {
            final record =
                raw[dirName] ?? raw[plugin.name] ?? raw[plugin.key];
            if (record is Map &&
                record['source'] is String &&
                (record['source'] as String).trim().isNotEmpty) {
              resolved = _scrubOriginUrl((record['source'] as String).trim());
            }
          }
        }
      } catch (_) {
        // Fall through to .git/config fallback.
      }

      // 2. Fallback: <install_dir>/.git/config [remote "origin"] url = ...
      if (resolved == null) {
        try {
          final gitResp = await _profile.read('fs/read-text', {
            'path': p.posix.join(installDir, '.git', 'config'),
          });
          if (gitResp['binary'] == false && gitResp['text'] is String) {
            resolved = _parseGitOriginUrl(gitResp['text'] as String);
          }
        } catch (_) {
          // Best-effort provenance lookup.
        }
      }

      if (!_disposed && resolved != null && resolved.isNotEmpty) {
        _publish(
          _copyState(
            pluginOrigins: {..._state.pluginOrigins, plugin.key: resolved},
          ),
        );
      }
      return resolved;
    } finally {
      _profile.server.release();
    }
  }

  static String? _parseGitOriginUrl(String gitConfig) {
    var inOrigin = false;
    for (final rawLine in gitConfig.split('\n')) {
      final line = rawLine.trim();
      if (line.startsWith('[')) {
        inOrigin = line.toLowerCase() == '[remote "origin"]';
        continue;
      }
      if (!inOrigin) continue;
      final match = RegExp(r'^url\s*=\s*(.+)$').firstMatch(line);
      if (match != null) {
        final url = match.group(1)!.trim();
        if (url.isNotEmpty) return _scrubOriginUrl(url);
      }
    }
    return null;
  }

  static String _scrubOriginUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.userInfo.isNotEmpty) {
      return uri.replace(userInfo: '').toString();
    }
    return raw;
  }

  Future<Set<String>> _readDisabledSkillNames() async {
    try {
      final response = await _profile.read('config');
      final root = response['config'] is Map
          ? response['config'] as Map
          : response;
      final skills = root['skills'];
      if (skills is Map) {
        final disabled = skills['disabled'];
        if (disabled is List) {
          return disabled.whereType<String>().toSet();
        }
        if (disabled is String && disabled.isNotEmpty) {
          return {disabled};
        }
      }
    } catch (_) {
      // Best-effort read; defaults to enabled if config is unavailable.
    }
    return const {};
  }

  Future<Set<String>> _readLocalSkillNames() async {
    try {
      final response = await _profile.read('skills');
      final rows = response['data'];
      if (rows is List) {
        return {
          for (final row in rows)
            if (row is Map &&
                row['name'] is String &&
                (row['name'] as String).isNotEmpty)
              row['name'] as String,
        };
      }
    } catch (_) {
      // Local-duplicate badge is advisory; ignore if unavailable.
    }
    return const {};
  }

  Future<String?> _readSkillFrontmatterDescription(String skillMdPath) async {
    try {
      final response = await _profile.read('fs/read-text', {
        'path': skillMdPath,
      });
      if (response['binary'] != false || response['text'] is! String) {
        return null;
      }
      final text = (response['text'] as String).replaceFirst('\uFEFF', '');
      if (!text.startsWith('---')) return '';
      final end = RegExp(r'\r?\n---\s*(\r?\n|$)').firstMatch(text.substring(3));
      if (end == null) return '';
      final fm = text.substring(3, 3 + end.start);
      final desc = RegExp(
        r'^description:\s*(.+)$',
        multiLine: true,
      ).firstMatch(fm);
      if (desc == null) return '';
      var value = desc.group(1)!.trim();
      if ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))) {
        if (value.length >= 2) {
          value = value.substring(1, value.length - 1);
        }
      }
      return value;
    } catch (_) {
      return null;
    }
  }

  static String _portableSkillNamespace(String name) {
    final buf = StringBuffer();
    for (final code in name.toLowerCase().codeUnits) {
      final ch = String.fromCharCode(code);
      final valid =
          (code >= 97 && code <= 122) ||
          (code >= 48 && code <= 57) ||
          ch == '_' ||
          ch == '-';
      buf.write(valid ? ch : '-');
    }
    final cleaned = buf.toString().replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
    return cleaned.isEmpty ? 'plugin' : cleaned;
  }

  /// Reads Wing's `conversation.cards` permission plus `wing_a2ui` and
  /// `wing_email` toolset states for this profile.
  Future<void> loadWingCards({bool forceRefresh = false}) async {
    if (_disposed) return;
    if (_state.wingCardsLoading) return;
    if (_state.wingCards != null && !forceRefresh) return;
    final generation = ++_wingCardsGeneration;
    _profile.server.retain();
    _publish(
      _copyState(wingCardsLoading: true, clearWingCardsError: true),
    );
    try {
      final values = await Future.wait<Map<String, dynamic>>([
        _profile.config(),
        _profile.read('tools/toolsets'),
      ]);
      if (_disposed || generation != _wingCardsGeneration) return;
      final setup = WingCardsSetup.decode(values[1], values[0]);
      _publish(
        _copyState(
          wingCards: WingPluginCardsState(
            granted: setup.granted,
            a2uiTool: setup.tool,
            emailTool: setup.emailTool,
          ),
          wingCardsLoading: false,
          clearWingCardsError: true,
        ),
      );
    } catch (_) {
      if (_disposed || generation != _wingCardsGeneration) return;
      _publish(
        _copyState(
          wingCardsLoading: false,
          wingCardsError:
              'Could not check chat card permissions. Refresh to try again.',
        ),
      );
    } finally {
      _profile.server.release();
    }
  }

  /// Toggles one Wing toolset (`wing_a2ui` or `wing_email`) on this profile
  /// and verifies the readback against Hermes.
  Future<bool> toggleWingToolset(String toolsetName, bool enabled) async {
    if (_disposed || _state.busy || _state.busyWingToolset != null) {
      return false;
    }
    final generation = ++_wingCardsGeneration;
    var dispatched = false;
    _profile.server.retain();
    _publish(
      _copyState(
        busyWingToolset: toolsetName,
        clearWingCardsError: true,
      ),
    );
    try {
      await _profile.requireProfile();
      if (_disposed || generation != _wingCardsGeneration) return false;
      final initialValues = await Future.wait<Map<String, dynamic>>([
        _profile.config(),
        _profile.read('tools/toolsets'),
      ]);
      if (_disposed || generation != _wingCardsGeneration) return false;
      final fresh = WingCardsSetup.decode(initialValues[1], initialValues[0]);
      final current = toolsetName == WingCardsSetup.toolset
          ? fresh.tool
          : toolsetName == WingCardsSetup.emailToolset
          ? fresh.emailTool
          : null;
      if (current == null) {
        _publish(
          _copyState(
            wingCards: WingPluginCardsState(
              granted: fresh.granted,
              a2uiTool: fresh.tool,
              emailTool: fresh.emailTool,
            ),
            clearBusyWingToolset: true,
            wingCardsError:
                'Hermes has not listed $toolsetName yet. Restart Hermes if needed, then refresh.',
          ),
        );
        return false;
      }
      if (current.enabled != enabled) {
        await _profile.gateway.toggleToolset(
          current.name,
          enabled,
          platform: current.platform,
          canDispatch: () => !_disposed && generation == _wingCardsGeneration,
          onDispatched: () => dispatched = true,
        );
        if (_disposed || generation != _wingCardsGeneration) return false;
      }
      final checkedValues = await Future.wait<Map<String, dynamic>>([
        _profile.config(),
        _profile.read('tools/toolsets'),
      ]);
      if (_disposed || generation != _wingCardsGeneration) return false;
      final checked = WingCardsSetup.decode(checkedValues[1], checkedValues[0]);
      final after = toolsetName == WingCardsSetup.toolset
          ? checked.tool
          : checked.emailTool;
      if (after?.enabled != enabled) {
        throw const FormatException('Toolset change was not verified');
      }
      _publish(
        _copyState(
          wingCards: WingPluginCardsState(
            granted: checked.granted,
            a2uiTool: checked.tool,
            emailTool: checked.emailTool,
          ),
          clearBusyWingToolset: true,
          clearWingCardsError: true,
        ),
      );
      return true;
    } catch (_) {
      if (_disposed || generation != _wingCardsGeneration) return false;
      _publish(
        _copyState(
          clearBusyWingToolset: true,
          wingCardsError: dispatched
              ? 'Could not confirm the $toolsetName change. Refresh to check.'
              : 'Could not update $toolsetName. Refresh to try again.',
        ),
      );
      return false;
    } finally {
      _profile.server.release();
    }
  }

  /// Reads the latest published Wing GitHub release version without blocking
  /// or disrupting plugin inventory. Failures stay silent and retain any
  /// previously observed version.
  Future<void> loadWingGithubRelease({bool forceRefresh = false}) async {
    if (_disposed) return;
    if (!forceRefresh &&
        (_wingGithubReleaseLoading || _state.wingGithubVersion != null)) {
      return;
    }
    final generation = ++_wingGithubReleaseGeneration;
    _wingGithubReleaseLoading = true;
    try {
      final release = await _readWingRelease(forceRefresh: forceRefresh);
      if (_disposed || generation != _wingGithubReleaseGeneration) return;
      if (_state.wingGithubVersion != release.version.value) {
        _publish(_copyState(wingGithubVersion: release.version.value));
      }
    } catch (_) {
      // Optional GitHub metadata; keep inventory and channel switching usable.
    } finally {
      if (generation == _wingGithubReleaseGeneration) {
        _wingGithubReleaseLoading = false;
      }
    }
  }

  /// Switches the installed Wing plugin between Official Hermes catalog
  /// (`catalog_name: "wing"`) and unpinned GitHub `main`
  /// (`repo: tarkilhk/wing-hermes-plugin`, no `ref`).
  ///
  /// Stock Hermes (`_install_plugin_core`) silently retains an existing pin
  /// whenever `install` is called without `ref` for the same pinned source —
  /// which covers both legacy `--ref` pins and Official Hermes catalog pins.
  /// To unpin cleanly onto GitHub `main`, remove the pinned metadata entry
  /// first and then install unpinned `repo` in one continuous operation,
  /// restoring Wing toolset toggles afterward and verifying the post-install
  /// channel before reporting success.
  Future<PluginInstallOutcome?> switchWingChannel(
    WingPluginChannel target, {
    required bool enable,
  }) async {
    assert(target != WingPluginChannel.pinned);
    if (_disposed || _state.busy) return null;
    if (target == WingPluginChannel.pinned) return null;

    final current = _state.rows.where((row) => row.isWingCompanion).firstOrNull;
    final needsRemoveToUnpin =
        target == WingPluginChannel.githubMain &&
        current != null &&
        current.isUserInstall &&
        ((current.pinnedSha?.isNotEmpty ?? false) ||
            (current.catalogName?.isNotEmpty ?? false));

    final previousCards = _state.wingCards;
    PluginInstallOutcome? outcome;
    if (needsRemoveToUnpin) {
      outcome = await _unpinAndInstallWingGithubMain(
        current,
        enable: enable,
      );
    } else {
      outcome = switch (target) {
        WingPluginChannel.catalog => await installPlugin(
          catalogName: 'wing',
          displayName: 'wing',
          force: true,
          enable: enable,
        ),
        WingPluginChannel.githubMain => await installPlugin(
          repo: WingPluginRelease.repository,
          displayName: 'wing',
          force: true,
          enable: enable,
        ),
        WingPluginChannel.pinned => null,
      };
    }

    if (_disposed || outcome == null || outcome.isScanBlocked) {
      return outcome;
    }

    final updated = _state.rows.where((row) => row.isWingCompanion).firstOrNull;
    if (updated == null || updated.wingChannel != target) {
      final actualLabel = updated == null
          ? 'not installed'
          : updated.version.isNotEmpty
          ? '${updated.wingChannel.label} (v${updated.version})'
          : updated.wingChannel.label;
      _publish(
        _copyState(
          error:
              'Hermes left wing on $actualLabel instead of ${target.label}. Refresh or remove and reinstall wing.',
          retryable: false,
        ),
      );
      return null;
    }

    await loadWingCards(forceRefresh: true);
    if (!_disposed && needsRemoveToUnpin && previousCards != null) {
      await _restoreWingToolsetsAfterUnpin(previousCards);
    }
    return outcome;
  }

  Future<PluginInstallOutcome?> _unpinAndInstallWingGithubMain(
    ProfilePlugin current, {
    required bool enable,
  }) async {
    final generation = ++_generation;
    var rows = _state.rows;
    final previousVerified = _state.verified;
    var removed = false;
    var installDispatched = false;
    PluginInstallOutcome? outcome;
    const repo = WingPluginRelease.repository;
    final activeInstall = ActivePluginInstall(
      displayName: 'wing',
      sourceLabel: repo,
      startedAt: DateTime.now(),
      cautionAccepted: true,
    );
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.installing,
          verified: false,
          clearError: true,
          retryable: false,
          activeInstall: activeInstall,
        ),
      );
      if (!_active(generation)) return null;

      final removeResponse = await _callPluginsRpc(
        {'action': 'remove', 'name': current.name},
        mutation: true,
        isActive: () => _active(generation),
      );
      if (!_active(generation)) return null;
      if (removeResponse['ok'] == false) {
        final serverError = removeResponse['error'] is String
            ? removeResponse['error'] as String
            : null;
        throw AdministrationFailure(
          'Hermes refused to remove the pinned wing installation.',
          serverError: serverError,
        );
      }
      removed = true;

      final installResponse = await _callPluginsRpc(
        {
          'action': 'install',
          'repo': repo,
          'enable': enable,
          'force': true,
        },
        mutation: true,
        isActive: () => _active(generation),
        onDispatched: () => installDispatched = true,
      );
      if (!_active(generation)) return null;
      if (installResponse['ok'] == false &&
          installResponse['scan_blocked'] != true) {
        final serverError = installResponse['error'] is String
            ? installResponse['error'] as String
            : null;
        final scanOutcome = serverError == null
            ? null
            : PluginInstallOutcome.tryDecodeScanBlockedError(
                serverError,
                fallbackName: 'wing',
              );
        if (scanOutcome != null) {
          rows = await _readBestEffort(
            fallback: rows.where((r) => !r.isWingCompanion).toList(),
          );
          if (!_active(generation)) return scanOutcome;
          _publish(
            _copyState(
              rows: rows,
              phase: ProfilePluginsPhase.idle,
              verified: true,
              hasObservation: true,
              clearError: true,
              retryable: false,
              clearActiveInstall: true,
            ),
          );
          return scanOutcome;
        }
        throw AdministrationFailure(
          'Hermes refused to install wing from GitHub main.',
          serverError: serverError,
        );
      }

      outcome = PluginInstallOutcome.decode(
        installResponse,
        fallbackName: 'wing',
      );
      if (outcome.isScanBlocked) {
        rows = await _readBestEffort(
          fallback: rows.where((r) => !r.isWingCompanion).toList(),
        );
        if (!_active(generation)) return outcome;
        _publish(
          _copyState(
            rows: rows,
            phase: ProfilePluginsPhase.idle,
            verified: true,
            hasObservation: true,
            clearError: true,
            retryable: false,
            clearActiveInstall: true,
          ),
        );
        return outcome;
      }

      rows = await _read();
      if (!_active(generation)) return outcome;
      final installedRow = rows
          .where((r) => r.isWingCompanion || r.name == outcome!.pluginName)
          .firstOrNull;
      final activationKey = installedRow?.key ?? outcome.pluginName;
      final updatedCatalog = _state.catalog
          .map(
            (entry) => entry.name == 'wing'
                ? PluginCatalogEntry(
                    name: entry.name,
                    repo: entry.repo,
                    sha: entry.sha,
                    description: entry.description,
                    tier: entry.tier,
                    subdir: entry.subdir,
                    platforms: entry.platforms,
                    title: entry.title,
                    version: entry.version,
                    category: entry.category,
                    maintainer: entry.maintainer,
                    installed: installedRow != null,
                    installedSha: installedRow?.installedSha,
                    updateAvailable: false,
                    knownIssues: entry.knownIssues,
                    requiresEnv: entry.requiresEnv,
                  )
                : entry,
          )
          .toList();
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: true,
          hasObservation: true,
          clearError: true,
          retryable: false,
          catalog: updatedCatalog,
          activations: _withActivation(activationKey, outcome.activation),
          clearActiveInstall: true,
          pluginOrigins: {
            ..._state.pluginOrigins,
            activationKey: _scrubOriginUrl(repo),
          },
        ),
      );
      return outcome;
    } catch (error) {
      if (!_active(generation)) return outcome;
      if (outcome == null && error is JsonRpcError) {
        final scanOutcome = PluginInstallOutcome.tryDecodeScanBlockedError(
          error.message,
          fallbackName: 'wing',
        );
        if (scanOutcome != null) {
          if (removed) {
            rows = await _readBestEffort(
              fallback: rows.where((r) => !r.isWingCompanion).toList(),
            );
            if (!_active(generation)) return scanOutcome;
          }
          _publish(
            _copyState(
              rows: rows,
              phase: ProfilePluginsPhase.idle,
              verified: removed ? true : previousVerified,
              clearError: true,
              retryable: false,
              clearActiveInstall: true,
            ),
          );
          return scanOutcome;
        }
      }
      if (removed && outcome == null) {
        rows = await _readBestEffort(
          fallback: rows.where((r) => !r.isWingCompanion).toList(),
        );
        if (!_active(generation)) return null;
      }
      final definite =
          _isServerRpcRefusal(error) || error is AdministrationFailure;
      final detail = _readError(error);
      final message = outcome != null
          ? 'Wing installed from GitHub main. Current inventory is unavailable; refresh to check it.'
          : removed
          ? installDispatched && !definite
                ? 'Removed pinned wing, but installing GitHub main could not be confirmed. Refresh before trying again.'
                : 'Removed pinned wing, but installing GitHub main failed: $detail'
          : detail;
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: false,
          error: message,
          retryable: false,
          clearActiveInstall: true,
        ),
      );
      return outcome;
    } finally {
      _profile.server.release();
    }
  }

  Future<List<ProfilePlugin>> _readBestEffort({
    required List<ProfilePlugin> fallback,
  }) async {
    try {
      return await _read();
    } catch (_) {
      return fallback;
    }
  }

  Future<void> _restoreWingToolsetsAfterUnpin(
    WingPluginCardsState previous,
  ) async {
    final current = _state.wingCards;
    if (current == null) return;
    if (previous.a2uiTool?.enabled == true &&
        current.a2uiTool != null &&
        !current.a2uiTool!.enabled) {
      await toggleWingToolset(WingCardsSetup.toolset, true);
      if (_disposed) return;
    }
    final refreshed = _state.wingCards;
    if (previous.emailTool?.enabled == true &&
        refreshed?.emailTool != null &&
        !refreshed!.emailTool!.enabled) {
      await toggleWingToolset(WingCardsSetup.emailToolset, true);
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _generation++;
    _catalogGeneration++;
    _autoUpdateGeneration++;
    _wingCardsGeneration++;
    _wingGithubReleaseGeneration++;
    _profile.server.release();
    if (_notificationDepth == 0) {
      super.dispose();
    }
  }
}
