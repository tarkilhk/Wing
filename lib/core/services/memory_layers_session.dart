import 'package:flutter/foundation.dart';

import '../models/memory_layers.dart';
import 'administration_repository.dart';
import 'connection_manager.dart';
import 'workspace_connection_failure.dart';

class MemoryLayersState {
  MemoryLayersState({
    required this.snapshot,
    required this.activeConfig,
    required Map<String, MemoryProviderConfig> providerConfigs,
    required this.loading,
    required this.loadingConfig,
    required this.settled,
    required this.switching,
    required this.savingConfig,
    required this.error,
    required this.configError,
    required this.actionError,
    required this.canRecover,
  }) : providerConfigs = Map.unmodifiable(providerConfigs);

  final MemoryLayersSnapshot? snapshot;
  final MemoryProviderConfig? activeConfig;
  final Map<String, MemoryProviderConfig> providerConfigs;
  final bool loading;
  final bool loadingConfig;
  final bool settled;
  final bool switching;
  final bool savingConfig;
  final String? error;
  final String? configError;
  final String? actionError;
  final bool canRecover;

  bool get busy => loading || switching || savingConfig;
  MemoryProviderConfig? configFor(String providerName) =>
      providerConfigs[providerName.trim()];
}

/// Scoped session for profile memory layers (`GET /api/memory`,
/// `PUT /api/memory/provider`, and `GET/PUT /api/memory/providers/{name}/config`).
/// Independent of [RetainedMemoryCatalogSession] so a `/api/memory` failure
/// never blocks or hides retained memories.
class MemoryLayersSession extends ChangeNotifier {
  MemoryLayersSession(this.profile) {
    profile.server.retain();
  }

  final ProfileAdministration profile;

  MemoryLayersSnapshot? _snapshot;
  final _providerConfigs = <String, MemoryProviderConfig>{};
  bool _loading = false;
  bool _loadingConfig = false;
  bool _settled = false;
  bool _switching = false;
  bool _savingConfig = false;
  bool _retryable = false;
  bool _disposed = false;
  String? _error;
  String? _configError;
  String? _actionError;
  int _generation = 0;
  int _configGeneration = 0;

  MemoryLayersState get state {
    final activeName = _snapshot?.effectiveExternalProvider ?? '';
    return MemoryLayersState(
      snapshot: _snapshot,
      activeConfig: activeName.isEmpty ? null : _providerConfigs[activeName],
      providerConfigs: _providerConfigs,
      loading: _loading,
      loadingConfig: _loadingConfig,
      settled: _settled,
      switching: _switching,
      savingConfig: _savingConfig,
      error: _error,
      configError: _configError,
      actionError: _actionError,
      canRecover: !_disposed && !_loading && _retryable,
    );
  }

  bool _owns(int generation) => !_disposed && generation == _generation;
  bool _ownsConfig(int generation) =>
      !_disposed && generation == _configGeneration;

  void _emit() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void clearActionError() {
    if (_disposed || _actionError == null) return;
    _actionError = null;
    _emit();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final generation = ++_generation;
    final configGeneration = ++_configGeneration;
    _loading = true;
    _retryable = false;
    profile.server.retain();
    try {
      _emit();
      if (!_owns(generation)) return;

      Map<String, dynamic>? memoryStatus;
      Object? memoryFailure;
      Map<String, dynamic>? config;
      Object? configFailure;
      String? fetchedProviderName;
      MemoryProviderConfig? fetchedProviderConfig;
      Object? fetchedConfigFailure;

      await Future.wait([
        () async {
          try {
            final status = await profile.read('memory');
            memoryStatus = status;
            if (!_owns(generation)) return;
            // Validate status early so we can immediately overlap the active
            // external provider config fetch with GET /api/config.
            final preliminary = MemoryLayersSnapshot.fromResponses(
              memoryStatus: status,
            );
            final activeExternal = preliminary.effectiveExternalProvider;
            if (isExternalMemoryProvider(activeExternal)) {
              fetchedProviderName = activeExternal;
              try {
                final response = await profile.read(
                  'memory/providers/${Uri.encodeComponent(activeExternal)}/config',
                );
                if (_owns(generation) && _ownsConfig(configGeneration)) {
                  fetchedProviderConfig = MemoryProviderConfig.fromJson(
                    response,
                  );
                }
              } catch (err) {
                fetchedConfigFailure = err;
              }
            }
          } catch (err) {
            memoryFailure = err;
          }
        }(),
        () async {
          try {
            config = await profile.config();
          } catch (err) {
            configFailure = err;
          }
        }(),
      ]);

      if (!_owns(generation)) return;

      MemoryLayersSnapshot? decoded;
      if (memoryStatus != null && memoryFailure == null) {
        try {
          decoded = MemoryLayersSnapshot.fromResponses(
            memoryStatus: memoryStatus,
            config: config,
          );
        } on FormatException catch (err) {
          memoryFailure = err;
        }
      }

      if (decoded == null && config != null && config!['memory'] is Map) {
        decoded = MemoryLayersSnapshot.fromResponses(config: config);
      }

      // Commit snapshot, error, and active provider config atomically so views
      // never paint an intermediate height before provider facts arrive.
      if (decoded != null) {
        _snapshot = decoded;
        if (memoryFailure != null) {
          _error = _describeReadError(memoryFailure!);
          _retryable = isTemporaryWorkspaceFailure(memoryFailure!);
        } else {
          _error = null;
          _retryable = false;
        }
      } else {
        final primaryFailure =
            memoryFailure ?? configFailure ?? const FormatException();
        _error = _describeReadError(primaryFailure);
        _retryable = isTemporaryWorkspaceFailure(primaryFailure);
      }

      if (fetchedProviderName != null && _ownsConfig(configGeneration)) {
        if (fetchedProviderConfig != null) {
          _providerConfigs[fetchedProviderName!] = fetchedProviderConfig!;
          _configError = null;
        } else if (fetchedConfigFailure != null) {
          _configError = _describeReadError(fetchedConfigFailure!);
        }
      } else if (_ownsConfig(configGeneration)) {
        _configError = null;
      }
    } catch (failure) {
      if (_owns(generation)) {
        _error = _describeReadError(failure);
        _retryable = isTemporaryWorkspaceFailure(failure);
      }
    } finally {
      profile.server.release();
      if (_owns(generation)) {
        _loading = false;
        _settled = true;
        _emit();
      }
    }
  }

  Future<MemoryProviderConfig?> loadProviderConfig(String providerName) async {
    if (_disposed) return null;
    final trimmed = providerName.trim();
    if (trimmed.isEmpty) return null;
    return _loadProviderConfigInternal(trimmed, setGlobalConfigError: true);
  }

  Future<MemoryProviderConfig?> _loadProviderConfigInternal(
    String providerName, {
    required bool setGlobalConfigError,
  }) async {
    final generation = ++_configGeneration;
    _loadingConfig = true;
    if (setGlobalConfigError) {
      _configError = null;
    }
    profile.server.retain();
    try {
      _emit();
      if (!_ownsConfig(generation)) return null;
      final response = await profile.read(
        'memory/providers/${Uri.encodeComponent(providerName)}/config',
      );
      if (!_ownsConfig(generation)) return null;
      final decoded = MemoryProviderConfig.fromJson(response);
      _providerConfigs[providerName] = decoded;
      return decoded;
    } catch (failure) {
      if (_ownsConfig(generation) && setGlobalConfigError) {
        _configError = _describeReadError(failure);
      }
      return null;
    } finally {
      profile.server.release();
      if (_ownsConfig(generation)) {
        _loadingConfig = false;
        _emit();
      }
    }
  }

  /// Switches active external memory provider (`''` for built-in only) via
  /// `PUT /api/memory/provider?profile=<name>` and performs readback refresh.
  Future<bool> switchProvider(String providerNameOrEmpty) async {
    if (_disposed || _switching || _savingConfig) return false;
    final target = normalizeExternalMemoryProvider(providerNameOrEmpty);
    final generation = ++_generation;
    var dispatchActive = true;
    var dispatched = false;
    var ok = false;
    _switching = true;
    _actionError = null;
    profile.server.retain();
    try {
      _emit();
      if (!_owns(generation)) return false;

      final response = await profile.server.ownedMutation(
        'PUT',
        'memory/provider',
        {'profile': profile.name},
        {'provider': target},
        () => dispatchActive && _owns(generation),
        () => dispatched = true,
      );
      if (!_owns(generation)) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure.rejected(response);
      }
      ok = true;
    } catch (failure) {
      if (_owns(generation)) {
        _actionError = _describeWriteError(failure, dispatched: dispatched);
      }
      return false;
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (!ok && _owns(generation)) {
        _switching = false;
        _emit();
      }
    }

    if (_disposed) {
      _switching = false;
      return false;
    }
    try {
      await refresh();
    } finally {
      _switching = false;
      _emit();
    }
    return true;
  }

  /// Saves schema-driven configuration values via
  /// `PUT /api/memory/providers/{name}/config?profile=<name>` with body
  /// `{"values": {...}}`. Blank secrets are stripped and never sent.
  Future<bool> saveProviderConfig(
    String providerName,
    Map<String, Object?> changedValues, {
    MemoryProviderConfig? schema,
  }) async {
    if (_disposed || _switching || _savingConfig) return false;
    final trimmed = providerName.trim();
    if (trimmed.isEmpty) return false;

    final activeSchema = schema ?? _providerConfigs[trimmed];
    final secretKeys = <String>{
      if (activeSchema != null)
        for (final field in activeSchema.fields)
          if (field.kind == MemoryProviderFieldKind.secret) field.key,
    };

    final sanitized = <String, dynamic>{};
    for (final entry in changedValues.entries) {
      if (secretKeys.contains(entry.key)) {
        final secretText = entry.value?.toString().trim() ?? '';
        if (secretText.isEmpty) continue;
        sanitized[entry.key] = secretText;
      } else {
        sanitized[entry.key] = entry.value;
      }
    }

    final generation = ++_generation;
    var dispatchActive = true;
    var dispatched = false;
    var ok = false;
    _savingConfig = true;
    _actionError = null;
    profile.server.retain();
    try {
      _emit();
      if (!_owns(generation)) return false;

      final response = await profile.server.ownedMutation(
        'PUT',
        'memory/providers/${Uri.encodeComponent(trimmed)}/config',
        {'profile': profile.name},
        {'values': sanitized},
        () => dispatchActive && _owns(generation),
        () => dispatched = true,
      );
      if (!_owns(generation)) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure.rejected(response);
      }
      ok = true;
    } catch (failure) {
      if (_owns(generation)) {
        _actionError = _describeWriteError(failure, dispatched: dispatched);
      }
      return false;
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (!ok && _owns(generation)) {
        _savingConfig = false;
        _emit();
      }
    }

    if (_disposed) {
      _savingConfig = false;
      return false;
    }
    try {
      await refresh();
      if (!_disposed &&
          (_snapshot?.effectiveExternalProvider ?? '') != trimmed) {
        await loadProviderConfig(trimmed);
      }
    } finally {
      _savingConfig = false;
      _emit();
    }
    return true;
  }

  static String _describeReadError(Object failure) {
    if (failure is FormatException) {
      return 'Memory provider status is unavailable.';
    }
    if (failure is DashboardHttpException &&
        const {404, 405, 501}.contains(failure.statusCode)) {
      return 'Memory provider status is unavailable on this server.';
    }
    if (failure is AdministrationFailure) {
      return failure.message;
    }
    return 'Could not load memory layers.';
  }

  static String _describeWriteError(Object failure, {required bool dispatched}) {
    if (failure is DashboardHttpException) {
      if (const {400, 403, 404, 409, 422}.contains(failure.statusCode) &&
          failure.serverMessage != null &&
          failure.serverMessage!.isNotEmpty) {
        return failure.serverMessage!;
      }
    }
    if (failure is AdministrationFailure) {
      return failure.serverError ?? failure.message;
    }
    if (dispatched) {
      return 'The result could not be confirmed. Refresh before retrying.';
    }
    return administrationError(failure, writing: true);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _configGeneration++;
    profile.server.release();
    super.dispose();
  }
}
