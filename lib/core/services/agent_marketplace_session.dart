import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/agent_marketplace.dart';
import 'administration_repository.dart';
import 'connection_manager.dart' show DashboardHttpException;

/// Immutable observation snapshot for [AgentMarketplaceSession].
@immutable
class AgentMarketplaceState {
  const AgentMarketplaceState({
    required this.connectionIdentity,
    required this.scopeLabel,
    required this.loading,
    required this.refreshing,
    required this.unsupported,
    required this.hasObservation,
    required this.installing,
    required this.setupLoading,
    required this.pluginBusy,
    required this.updating,
    this.snapshot,
    this.error,
    this.setup,
    this.setupError,
    this.setupKey,
  });

  final String connectionIdentity;
  final String scopeLabel;
  final bool loading;
  final bool refreshing;
  final bool unsupported;
  final bool hasObservation;
  final bool installing;
  final bool setupLoading;
  final bool pluginBusy;
  final bool updating;
  final AgentCatalogSnapshot? snapshot;
  final String? error;
  final CatalogSetupSnapshot? setup;
  final String? setupError;
  final String? setupKey;

  bool get busy => installing || pluginBusy || updating;
}

/// Connection-scoped owner for the stock Hermes v1.1.3+ Agents Marketplace
/// (`GET`/`POST /api/profiles/catalog`, `GET`/`POST /api/profiles/catalog/setup`,
/// `POST /api/profiles/catalog/update`).
///
/// Query parameters stay strictly bound to what stock Hermes validates
/// (`include_entries`, `id`, `name`) so unexpected parameters are never refused
/// with HTTP 400. All reads and writes are generation-fenced and retire cleanly
/// on disposal.
class AgentMarketplaceSession extends ChangeNotifier {
  AgentMarketplaceSession(
    this.server, {
    this.onProfileChanged,
  }) {
    server.retain();
  }

  static final RegExp _sha40 = RegExp(r'^[0-9a-f]{40}$');
  static const Set<String> _validOutcomes = {
    'done',
    'declined',
    'failed',
    'uncertain',
    'restart_required',
  };

  final AdministrationRepository server;
  final Future<void> Function(String profileName)? onProfileChanged;

  String get connectionIdentity => server.connectionIdentity;

  AgentCatalogSnapshot? _snapshot;
  CatalogSetupSnapshot? _setup;
  String? _setupKey;
  String? _error;
  String? _setupError;
  bool _loading = false;
  bool _refreshing = false;
  bool _unsupported = false;
  bool _hasObservation = false;
  bool _installing = false;
  bool _setupLoading = false;
  bool _pluginBusy = false;
  bool _updating = false;
  bool _disposed = false;
  int _catalogGeneration = 0;
  int _setupGeneration = 0;
  int _notificationDepth = 0;

  AgentMarketplaceState get state => AgentMarketplaceState(
    connectionIdentity: server.connectionIdentity,
    scopeLabel: server.connectionLabel,
    loading: _loading,
    refreshing: _refreshing,
    unsupported: _unsupported,
    hasObservation: _hasObservation,
    installing: _installing,
    setupLoading: _setupLoading,
    pluginBusy: _pluginBusy,
    updating: _updating,
    snapshot: _snapshot,
    error: _error,
    setup: _setup,
    setupError: _setupError,
    setupKey: _setupKey,
  );

  bool _ownsCatalog(int generation) =>
      !_disposed && generation == _catalogGeneration;
  bool _ownsSetup(int generation) =>
      !_disposed && generation == _setupGeneration;

  void _emit() {
    if (_disposed) return;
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

  /// Loads `GET /api/profiles/catalog`. On HTTP 404 (pre-v1.1.3 gateway),
  /// marks [AgentMarketplaceState.unsupported] without faking an empty catalog.
  Future<void> refresh({bool explicit = false}) async {
    if (_disposed) return;
    final generation = ++_catalogGeneration;
    _loading = !_hasObservation;
    _refreshing = explicit || _hasObservation;
    _error = null;
    _emit();
    try {
      final response = await server.request(
        'GET',
        'profiles/catalog',
        const {},
        null,
      );
      if (!_ownsCatalog(generation)) return;
      _snapshot = AgentCatalogSnapshot.decode(response);
      _unsupported = false;
      _hasObservation = true;
      _error = null;
    } on DashboardHttpException catch (err) {
      if (!_ownsCatalog(generation)) return;
      if (err.statusCode == 404) {
        _unsupported = true;
        _hasObservation = true;
        _snapshot = null;
        _error =
            'This Hermes server does not support the Agents Marketplace yet. Update Hermes to v1.1.3 or later.';
      } else {
        _error = _catalogError(err);
      }
    } catch (err) {
      if (!_ownsCatalog(generation)) return;
      _error = _catalogError(err);
    } finally {
      if (_ownsCatalog(generation)) {
        _loading = false;
        _refreshing = false;
        _emit();
      }
    }
  }

  /// Loads `GET /api/profiles/catalog/setup` for either pre-install preview
  /// ([profileName] omitted) or an installed copy ([profileName] non-empty).
  Future<CatalogSetupSnapshot?> loadSetup({
    required String catalogId,
    String? profileName,
  }) async {
    if (_disposed) return null;
    final key = '$catalogId|${profileName ?? ''}';
    final generation = ++_setupGeneration;
    _setupKey = key;
    if (_setup?.id != catalogId || _setup?.profileName != profileName) {
      _setup = null;
    }
    _setupLoading = true;
    _setupError = null;
    _emit();
    try {
      final query = <String, String>{
        'id': catalogId,
        if (profileName != null && profileName.isNotEmpty) 'name': profileName,
      };
      final response = await server.request(
        'GET',
        'profiles/catalog/setup',
        query,
        null,
      );
      if (!_ownsSetup(generation)) return null;
      final decoded = CatalogSetupSnapshot.decode(response);
      _setup = decoded;
      _setupError = null;
      return decoded;
    } catch (err) {
      if (!_ownsSetup(generation)) return null;
      _setupError = _catalogError(err);
      return null;
    } finally {
      if (_ownsSetup(generation)) {
        _setupLoading = false;
        _emit();
      }
    }
  }

  /// Installs a separate non-default profile from the catalog via
  /// `POST /api/profiles/catalog`. Never coerces or auto-enables `use_model_key`.
  Future<CatalogInstallResult> install({
    required String catalogId,
    required String profileName,
    String? displayName,
    String? expectedVersion,
    String? expectedSha,
    bool useModelKey = false,
  }) async {
    if (_disposed) throw StateError('Agent marketplace session is closed.');
    if (_installing) {
      throw const AdministrationFailure(
        'Another installation is already running.',
      );
    }
    final normalizedName = profileName.trim().toLowerCase();
    final validation = validateCatalogProfileName(normalizedName);
    if (validation != null) throw AdministrationFailure(validation);
    final displayValidation = validateCatalogDisplayName(displayName);
    if (displayValidation != null) {
      throw AdministrationFailure(displayValidation);
    }

    final trimmedDisplay = displayName?.trim();
    final body = <String, dynamic>{
      'id': catalogId,
      'name': normalizedName,
      if (trimmedDisplay != null && trimmedDisplay.isNotEmpty)
        'display_name': trimmedDisplay,
      if (expectedVersion != null && expectedVersion.isNotEmpty)
        'expected_version': expectedVersion,
      if (expectedSha != null && _sha40.hasMatch(expectedSha))
        'expected_sha': expectedSha,
      if (useModelKey) 'use_model_key': true,
    };

    _installing = true;
    _emit();
    server.retain();
    try {
      final response = await server.request(
        'POST',
        'profiles/catalog',
        const {},
        body,
      );
      final result = CatalogInstallResult.decode(response);
      if (!_disposed) {
        await refresh(explicit: true);
      }
      if (!_disposed && onProfileChanged != null) {
        try {
          await onProfileChanged!(result.name);
        } catch (_) {
          // Roster sync failure must not undo a confirmed server install.
        }
      }
      return result;
    } on DashboardHttpException catch (err) {
      throw AdministrationFailure(_catalogError(err));
    } finally {
      server.release();
      if (!_disposed) {
        _installing = false;
        _emit();
      }
    }
  }

  /// Runs one phase (`prepare`, `verify`, or `approve`) of plugin dependency
  /// setup on `POST /api/profiles/catalog/setup`.
  ///
  /// Strictly validates 40-hex `ref` / `installed_ref`, omits `capabilities`
  /// and `installed_ref` outside `phase == 'approve'`, and passes `expected_token`
  /// ONLY when evaluating a candidate update dependency (never for installed
  /// manifest dependencies).
  Future<CatalogPluginReport> checkPlugin({
    required String catalogId,
    required String profileName,
    required String plugin,
    required String ref,
    required String phase,
    String outcome = 'done',
    String? expectedToken,
    List<String>? capabilities,
    String? installedRef,
    bool reloadSetupAfter = true,
  }) async {
    if (_disposed) throw StateError('Agent marketplace session is closed.');
    if (_pluginBusy) {
      throw const AdministrationFailure(
        'Another plugin check is already running.',
      );
    }
    if (!const {'prepare', 'verify', 'approve'}.contains(phase)) {
      throw ArgumentError.value(phase, 'phase');
    }
    if (!_sha40.hasMatch(ref)) {
      throw const AdministrationFailure(
        'Plugin reference is incomplete. Refresh setup and try again.',
      );
    }
    if (phase == 'verify' && !_validOutcomes.contains(outcome)) {
      throw ArgumentError.value(outcome, 'outcome');
    }
    if (phase == 'approve') {
      if (installedRef == null || !_sha40.hasMatch(installedRef)) {
        throw const AdministrationFailure(
          'Cannot approve capabilities until the installed plugin revision is confirmed.',
        );
      }
      if (capabilities == null || capabilities.isEmpty) {
        throw const AdministrationFailure(
          'No pending capabilities were reviewed for approval.',
        );
      }
    }

    final body = <String, dynamic>{
      'id': catalogId,
      'name': profileName,
      'plugin': plugin,
      'ref': ref,
      'phase': phase,
      if (phase == 'verify') 'outcome': outcome,
      if (expectedToken != null && expectedToken.trim().isNotEmpty)
        'expected_token': expectedToken.trim(),
      if (phase == 'approve') ...{
        'capabilities': capabilities,
        'installed_ref': installedRef,
      },
    };

    _pluginBusy = true;
    _setupError = null;
    _emit();
    server.retain();
    try {
      final response = await server.request(
        'POST',
        'profiles/catalog/setup',
        const {},
        body,
      );
      final updated = CatalogPluginReport.tryParse(response['plugin']);
      if (updated == null) {
        throw const FormatException('Invalid plugin setup response');
      }
      if (!_disposed && reloadSetupAfter) {
        await loadSetup(catalogId: catalogId, profileName: profileName);
      }
      return updated;
    } on DashboardHttpException catch (err) {
      final msg = _catalogError(err);
      if (!_disposed) {
        _setupError = msg;
        if (err.statusCode == 409) {
          if (expectedToken != null && expectedToken.trim().isNotEmpty) {
            _setup = _setup?.withoutUpdate();
          }
          _emit();
          unawaited(loadSetup(catalogId: catalogId, profileName: profileName));
        }
      }
      throw AdministrationFailure(msg);
    } finally {
      server.release();
      if (!_disposed) {
        _pluginBusy = false;
        _emit();
      }
    }
  }

  /// Applies a reviewed catalog update via `POST /api/profiles/catalog/update`.
  /// Sends `keep_running` only when non-empty and `accept_source: true` only
  /// when explicitly accepted.
  Future<CatalogUpdateResult> applyUpdate({
    required String catalogId,
    required String profileName,
    required String expectedToken,
    List<String> keepRunning = const [],
    bool acceptSource = false,
  }) async {
    if (_disposed) throw StateError('Agent marketplace session is closed.');
    if (_updating) {
      throw const AdministrationFailure('Another update is already running.');
    }

    final body = <String, dynamic>{
      'id': catalogId,
      'name': profileName,
      'expected_token': expectedToken,
      if (keepRunning.isNotEmpty) 'keep_running': keepRunning,
      if (acceptSource) 'accept_source': true,
    };

    _updating = true;
    _setupError = null;
    _emit();
    server.retain();
    try {
      final response = await server.request(
        'POST',
        'profiles/catalog/update',
        const {},
        body,
      );
      final result = CatalogUpdateResult.decode(response);
      if (!_disposed) {
        await Future.wait([
          refresh(explicit: true),
          loadSetup(catalogId: catalogId, profileName: profileName),
        ]);
      }
      if (!_disposed && onProfileChanged != null) {
        try {
          await onProfileChanged!(result.name);
        } catch (_) {
          // Keep confirmed update result even if secondary sync fails.
        }
      }
      return result;
    } on DashboardHttpException catch (err) {
      final msg = _catalogError(err);
      if (!_disposed) {
        _setupError = msg;
        if (err.statusCode == 409) {
          _setup = _setup?.withoutUpdate();
          _emit();
          unawaited(loadSetup(catalogId: catalogId, profileName: profileName));
        }
      }
      throw AdministrationFailure(msg);
    } finally {
      server.release();
      if (!_disposed) {
        _updating = false;
        _emit();
      }
    }
  }

  static String _catalogError(Object error) {
    if (error is DashboardHttpException) {
      final serverMessage = error.serverMessage?.trim();
      if (serverMessage != null && serverMessage.isNotEmpty) {
        return serverMessage;
      }
      return switch (error.statusCode) {
        403 => 'This agent is unavailable or was removed from the catalog.',
        404 => 'This agent or catalog endpoint was not found on Hermes.',
        409 =>
          'Agent setup, name or release changed. Review the latest state and try again.',
        503 => 'This agent operation requires local configuration on Hermes.',
        _ => administrationError(error),
      };
    }
    return administrationError(error);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _catalogGeneration++;
    _setupGeneration++;
    server.release();
    if (_notificationDepth == 0) {
      super.dispose();
    }
  }
}
