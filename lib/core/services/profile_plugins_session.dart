import 'package:flutter/foundation.dart';

import '../models/profile_plugins.dart';
import 'administration_repository.dart';
import 'mcp_error.dart';
import 'workspace_connection_failure.dart';
import 'ws_client.dart';

/// One captured profile's plugin inventory, settings, maintenance, and market
/// session; no background polling or journal.
class ProfilePluginsSession extends ChangeNotifier {
  ProfilePluginsSession(this._profile) {
    _profile.server.retain();
  }
  final ProfileAdministration _profile;
  String get scopeLabel => _profile.label;
  String get profileName => _profile.name;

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
  }) => ProfilePluginsState(
    hasObservation: hasObservation ?? _state.hasObservation,
    rows: rows ?? _state.rows,
    phase: phase ?? _state.phase,
    verified: verified ?? _state.verified,
    error: clearError ? null : (error ?? _state.error),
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
  );

  String _readError(Object error) {
    if (error is FormatException) {
      return 'The server returned an invalid response.';
    }
    if (error is JsonRpcError) {
      return mcpErrorMessage(
        error.message,
        summary: 'Hermes refused the plugin request.',
      );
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
          error: dispatched && error is! JsonRpcError && error is! AdministrationFailure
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

  Future<void> toggle(ProfilePlugin opening, bool enabled) async {
    if (_disposed ||
        !_state.canToggle ||
        !_state.rows.any((row) => identical(row, opening))) {
      return;
    }
    final generation = ++_generation;
    final previous = _state;
    var rows = previous.rows;
    var dispatched = false;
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
        final response = await _profile.gateway.togglePlugin(
          opening.key,
          enabled,
          canDispatch: () => _active(generation),
          onDispatched: () => dispatched = true,
        );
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
      final message = acknowledgement != null
          ? error is AdministrationFailure
                ? error.message
                : 'Plugin change saved. Current inventory is unavailable; refresh to check it.'
          : dispatched
          ? 'Plugin change could not be confirmed. Refresh before trying again.'
          : _readError(error);
      _publish(
        _copyState(
          rows: rows,
          phase: ProfilePluginsPhase.idle,
          verified: false,
          hasObservation: previous.hasObservation,
          error: message,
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
          error is JsonRpcError || error is AdministrationFailure;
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
        refusedCleanly = true;
        throw AdministrationFailure(
          'Hermes refused to update ${plugin.name}.',
          serverError: response['error'] is String
              ? response['error'] as String
              : null,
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
      final definite =
          error is JsonRpcError || error is AdministrationFailure;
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
  Future<PluginRemoveOutcome?> removePlugin(ProfilePlugin plugin) async {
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
        {'action': 'remove', 'name': plugin.key},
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
      final definite =
          error is JsonRpcError || error is AdministrationFailure;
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
          verified: refusedCleanly,
          error: message,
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
    _profile.server.retain();
    try {
      _publish(
        _copyState(
          phase: ProfilePluginsPhase.installing,
          verified: false,
          clearError: true,
          retryable: false,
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
      final updatedCatalog = trimmedCatalog == null
          ? _state.catalog
          : _state.catalog
                .map(
                  (entry) => entry.name == trimmedCatalog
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
                          installedSha: inspectedSha ?? entry.sha,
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
            ),
          );
          return scanOutcome;
        }
      }
      final definite =
          error is JsonRpcError || error is AdministrationFailure;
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

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _generation++;
    _catalogGeneration++;
    _autoUpdateGeneration++;
    _profile.server.release();
    if (_notificationDepth == 0) {
      super.dispose();
    }
  }
}
