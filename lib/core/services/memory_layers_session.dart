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
    final inventory = profile.maybeInventory;
    final cached = inventory?.cachedMemoryLayers;
    if (cached != null) {
      _snapshot = cached;
      _providerConfigs.addAll(inventory!.cachedMemoryProviderConfigs);
      final active = cached.effectiveExternalProvider;
      _settled =
          !cached.memoryStatusVerified ||
          !cached.hasExternalProvider ||
          _providerConfigs.containsKey(active);
    }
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
  bool get disposed => _disposed;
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
      canRecover:
          !_disposed && !_loading && !_switching && !_savingConfig && _retryable,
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
    if (_disposed || _switching || _savingConfig) return;
    await _refresh();
  }

  Future<void> _refresh() async {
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
      String? startedProvider;
      Future<void>? providerConfigFuture;
      MemoryProviderConfig? fetchedProviderConfig;
      Object? fetchedConfigFailure;

      void startProviderConfig(String? rawProvider) {
        final normalized = normalizeExternalMemoryProvider(rawProvider);
        if (normalized.isEmpty ||
            startedProvider == normalized ||
            !_owns(generation)) {
          return;
        }
        startedProvider = normalized;
        fetchedProviderConfig = null;
        fetchedConfigFailure = null;
        profile.server.retain();
        providerConfigFuture = () async {
          try {
            final response = await profile.read(
              'memory/providers/${Uri.encodeComponent(normalized)}/config',
            );
            if (_owns(generation) &&
                _ownsConfig(configGeneration) &&
                startedProvider == normalized) {
              fetchedProviderConfig = MemoryProviderConfig.fromJson(response);
            }
          } catch (err) {
            if (startedProvider == normalized) {
              fetchedConfigFailure = err;
            }
          } finally {
            profile.server.release();
          }
        }();
      }

      // Start the active external provider config fetch at t=0 when we already
      // know the configured provider from an earlier read or Administration.
      final hintedProvider =
          _snapshot?.effectiveExternalProvider ??
          profile.maybeInventory?.cachedConfiguredMemoryProvider;
      if (isExternalMemoryProvider(hintedProvider)) {
        startProviderConfig(hintedProvider);
      }

      await Future.wait([
        () async {
          try {
            final status = await profile.read('memory');
            memoryStatus = status;
            if (!_owns(generation)) return;
            // Validate status early so we confirm or switch the provider
            // config fetch as soon as /api/memory returns.
            final preliminary = MemoryLayersSnapshot.fromResponses(
              memoryStatus: status,
            );
            final activeExternal = preliminary.effectiveExternalProvider;
            if (isExternalMemoryProvider(activeExternal)) {
              startProviderConfig(activeExternal);
            } else {
              startedProvider = null;
              providerConfigFuture = null;
              fetchedProviderConfig = null;
              fetchedConfigFailure = null;
            }
          } catch (err) {
            memoryFailure = err;
          }
        }(),
        () async {
          try {
            final loadedConfig = await profile.config();
            config = loadedConfig;
            if (!_owns(generation)) return;
            profile.maybeInventory?.noteConfigMemoryProvider(loadedConfig);
            // Fast /api/config usually finishes well before /api/memory; use
            // its configured provider to start the provider config fetch in
            // parallel instead of waiting for /api/memory to finish first.
            if (startedProvider == null) {
              final memorySection = loadedConfig['memory'];
              final configured = memorySection is Map
                  ? memorySection['provider']
                  : null;
              if (configured is String &&
                  isExternalMemoryProvider(configured)) {
                startProviderConfig(configured);
              }
            }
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

      final activeExternal = decoded?.effectiveExternalProvider ?? '';
      final needsProviderConfig =
          decoded != null &&
          decoded.memoryStatusVerified &&
          isExternalMemoryProvider(activeExternal);
      if (needsProviderConfig) {
        startProviderConfig(activeExternal);
        await providerConfigFuture;
        if (!_owns(generation)) return;
      } else {
        startedProvider = null;
        fetchedProviderConfig = null;
        fetchedConfigFailure = null;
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

      if (needsProviderConfig &&
          startedProvider == activeExternal &&
          _ownsConfig(configGeneration)) {
        if (fetchedProviderConfig != null) {
          _providerConfigs[activeExternal] = fetchedProviderConfig!;
          _configError = null;
        } else if (fetchedConfigFailure != null) {
          _configError = _describeReadError(fetchedConfigFailure!);
        }
      } else if (_ownsConfig(configGeneration)) {
        _configError = null;
      }

      if (_snapshot != null) {
        profile.maybeInventory?.cacheMemoryLayers(_snapshot!, _providerConfigs);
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
    final generation = ++_configGeneration;
    _loadingConfig = true;
    _configError = null;
    profile.server.retain();
    try {
      _emit();
      if (!_ownsConfig(generation)) return null;
      final response = await profile.read(
        'memory/providers/${Uri.encodeComponent(trimmed)}/config',
      );
      if (!_ownsConfig(generation)) return null;
      final decoded = MemoryProviderConfig.fromJson(response);
      _providerConfigs[trimmed] = decoded;
      if (_snapshot != null) {
        profile.maybeInventory?.cacheMemoryLayers(_snapshot!, _providerConfigs);
      }
      return decoded;
    } catch (failure) {
      if (_ownsConfig(generation)) {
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
    ++_generation;
    ++_configGeneration;
    _loading = false;
    _loadingConfig = false;
    var dispatchActive = true;
    var dispatched = false;
    var ok = false;
    _switching = true;
    _actionError = null;
    profile.server.retain();
    try {
      _emit();
      if (_disposed) return false;

      final response = await profile.server.ownedMutation(
        'PUT',
        'memory/provider',
        {'profile': profile.name},
        {'provider': target},
        () => dispatchActive && !_disposed,
        () => dispatched = true,
      );
      if (_disposed) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure.rejected(response);
      }
      ok = true;
    } catch (failure) {
      if (!_disposed) {
        _actionError = _describeWriteError(failure, dispatched: dispatched);
      }
      return false;
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (!ok) {
        _switching = false;
        _emit();
      }
    }

    if (_disposed) {
      _switching = false;
      return false;
    }
    try {
      await _refresh();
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

    ++_generation;
    ++_configGeneration;
    _loading = false;
    _loadingConfig = false;
    var dispatchActive = true;
    var dispatched = false;
    var ok = false;
    _savingConfig = true;
    _actionError = null;
    profile.server.retain();
    try {
      _emit();
      if (_disposed) return false;

      final response = await profile.server.ownedMutation(
        'PUT',
        'memory/providers/${Uri.encodeComponent(trimmed)}/config',
        {'profile': profile.name},
        {'values': sanitized},
        () => dispatchActive && !_disposed,
        () => dispatched = true,
      );
      if (_disposed) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure.rejected(response);
      }
      ok = true;
    } catch (failure) {
      if (!_disposed) {
        _actionError = _describeWriteError(failure, dispatched: dispatched);
      }
      return false;
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (!ok) {
        _savingConfig = false;
        _emit();
      }
    }

    if (_disposed) {
      _savingConfig = false;
      return false;
    }
    try {
      await _refresh();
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

/// Each list is a snapshot of whole entries. Applying one record can invalidate
/// the others, so refresh their previews before admitting the next decision.
class PendingMemorySession extends ChangeNotifier {
  PendingMemorySession(this.profile) {
    profile.server.retain();
  }
  final ProfileAdministration profile;
  List<PendingMemoryChange> _items = const [];
  List<PendingMemoryChange> get items => _items;
  bool? gate;
  bool loading = false;
  bool _writing = false;
  bool _disposed = false;
  String? error, receipt;
  final _applied = <String>{};
  bool applied(PendingMemoryChange item) => _applied.contains(item.id);

  Future<void> refresh() async {
    if (loading || _writing || _disposed) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      await _read();
    } catch (e) {
      if (!_disposed) error = administrationError(e);
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _read() async {
    final data = await profile.read('memory/pending');
    if (_disposed) return;
    final rows = (data['items'] as List)
        .map((row) => PendingMemoryChange(row as Map))
        .toList();
    final ids = <String>{};
    if (rows.any(
      (item) =>
          !RegExp(r'^[a-f0-9]{8}$').hasMatch(item.id) || !ids.add(item.id),
    )) {
      throw const AdministrationFailure('Could not identify pending changes.');
    }
    gate = data['write_approval'] as bool;
    _items = List.unmodifiable(rows);
  }

  Future<void> decide(PendingMemoryChange item, {required bool approve}) async {
    if (_disposed ||
        loading ||
        _writing ||
        error != null ||
        !_items.contains(item) ||
        (approve && (!item.canApprove || applied(item)))) {
      throw const AdministrationFailure(
        'Refresh and review this change again.',
      );
    }
    _writing = true;
    profile.server.retain();
    try {
      final action = approve ? 'approve' : 'discard';
      final result = await profile.write(
        'POST',
        'memory/pending/${item.id}/$action',
      );
      if (_disposed) return;
      if (result['ok'] != true ||
          result[approve ? 'applied' : 'discarded'] != 1 ||
          result['failed'] is! List ||
          (result['failed'] as List).isNotEmpty) {
        throw const AdministrationFailure(
          'Hermes did not confirm this change. Refresh to check its status.',
        );
      }
      if (approve) _applied.add(item.id);
      _items = const [];
      final warnings = result['warnings'];
      receipt = [
        approve ? 'Change applied.' : 'Change discarded.',
        if (result['remaining'] is int) "${result['remaining']} remaining.",
        if (warnings is List) ...warnings.whereType<String>(),
      ].join(' ');
      try {
        await _read();
      } catch (e) {
        if (!_disposed) error = administrationError(e);
      }
    } on DashboardHttpException catch (e) {
      if (e.statusCode == 404) {
        error = 'This change is no longer available. Refresh pending changes.';
        throw AdministrationFailure(error!);
      }
      rethrow;
    } finally {
      _writing = false;
      profile.server.release();
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    profile.server.release();
    super.dispose();
  }
}
