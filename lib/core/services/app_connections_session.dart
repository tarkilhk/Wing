import 'package:flutter/foundation.dart';

import '../models/app_connections.dart';
import '../models/connection_suggestion.dart';
import '../models/messaging_platforms.dart';
import 'administration_repository.dart';
import 'connector_inventory.dart';
import '../models/provider_access.dart';
import '../models/provider_inventory.dart';
import 'messaging_platforms_session.dart';
import 'provider_device_sign_in_session.dart';
import 'ws_client.dart';

/// One route's search, filter and suggestion projection. The connection owns
/// inventory reads, so closing a page never cancels another reader's work.
class AppConnectionsSession extends ChangeNotifier {
  AppConnectionsSession(
    this._profile, {
    AppConnectionsFilter initialFilter = AppConnectionsFilter.all,
  }) : _filter = initialFilter {
    _profile.server.retain();
    for (final source in _sources) {
      source.addListener(_recompute);
    }
    _profile.server.connectorInventory.addListener(_onConnectorInventory);
    _state = _buildState();
    _suggestions = _selectSuggestions();
    _visibleSuggestions = _filterSuggestions();
  }

  final ProfileAdministration _profile;
  late final ProfileInventory _inventory = _profile.inventory;
  late final _sources = [..._inventory.sources.values, _inventory.quota];
  MessagingPlatformsSession createMessagingEditor() =>
      MessagingPlatformsSession(_profile);
  List<MessagingPlatform> get availableMessagingPlatforms =>
      _inventory.messaging.value?.availablePlatforms ?? const [];

  String get scopeLabel => _profile.label;
  String get profileName => _profile.name;

  late AppConnectionsState _state;
  AppConnectionsState get state => _state;

  int _explicitReads = 0;
  bool _starting = false;
  bool _disposed = false;
  final _togglingConnectors = <String>{};
  String? _toggleError;
  final _cliAccounts = <String, List<ProviderCliAccount>>{};
  final _loadingCliAccounts = <String>{};
  final _cliAccountsErrors = <String, String>{};

  int _notificationDepth = 0;
  String _query = '';
  AppConnectionsFilter _filter;
  Object? _lastRuntime;
  String? _lastRuntimeError;
  int _lastTestsHash = 0;

  bool get loading => _sources.any((source) => source.loading);
  bool get toggling => _togglingConnectors.isNotEmpty;
  bool isTogglingConnector(String slug) => _togglingConnectors.contains(slug);
  String? get toggleError => _toggleError;
  Map<String, List<ProviderCliAccount>> get cliLoginAccounts =>
      Map.unmodifiable(_cliAccounts);
  bool isLoadingCliAccounts(String providerId) =>
      _loadingCliAccounts.contains(providerId);
  String? cliAccountsError(String providerId) => _cliAccountsErrors[providerId];
  bool get showProgress =>
      _explicitReads > 0 ||
      _togglingConnectors.isNotEmpty ||
      _loadingCliAccounts.isNotEmpty ||
      _inventory.sources.values.any(
        (source) => source.loading && source.value == null,
      );
  bool get canRecover =>
      !_disposed &&
      !loading &&
      (_inventory.providers.retryable ||
          _inventory.connectors.retryable ||
          _inventory.hosted.error != null);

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

  void _onConnectorInventory() {
    if (_disposed || _starting) return;
    final mcp = _profile.server.connectorInventory;
    final runtime = mcp.runtimeObservations[profileName];
    final runtimeError = mcp.runtimeError(profileName);
    final testsHash = _computeTestsHash(mcp);
    if (identical(runtime, _lastRuntime) &&
        runtimeError == _lastRuntimeError &&
        testsHash == _lastTestsHash) {
      return;
    }
    _recompute();
  }

  int _computeTestsHash(ConnectorInventory mcp) {
    var hash = 0;
    for (final test in mcp.testsFor(profileName)) {
      hash = Object.hash(
        hash,
        test.connector.name,
        test.passed,
        test.checkedAt.microsecondsSinceEpoch,
        test.tools.length,
      );
    }
    return hash;
  }

  void _recompute() {
    if (_disposed || _starting) return;
    _state = _buildState();
    if (!ideasLoading) _suggestions = _selectSuggestions();
    _visibleSuggestions = _filterSuggestions();
    _emit();
  }

  AppConnectionsState _buildState() {
    final items = <AppConnectionItem>[];
    final errors = <AppConnectionSourceError>[];

    final providers = _inventory.providers.value;
    if (providers != null) {
      final windows = _inventory.quota.value ?? const {};
      for (final row in administrationRows(providers['providers'])) {
        final id = row['id'];
        final extras = id is String ? _profile.providerCliExtrasFor(id) : null;
        final enriched = extras == null ? row : {...row, ...extras};
        final entry = ProviderInventoryEntry(ProviderAccess(enriched));
        items.add(
          AppConnectionItem.fromProvider(
            entry,
            profileName: profileName,
            quotaWindow: AppConnectionQuotaWindow.lookupForProvider(
              windows,
              entry.id,
            ),
          ),
        );
      }
    }
    if (_inventory.hosted.value case final hosted?) {
      items.addAll(
        AppConnectionItem.fromHostedApps(
          catalog: hosted.catalog,
          accounts: hosted.accounts,
          profileName: profileName,
          connectorStatuses: _profile.cachedHostedConnectorStatuses,
        ),
      );
    }
    final mcp = _profile.server.connectorInventory;
    final snapshot = _inventory.connectors.value;
    final runtime = mcp.runtimeObservations[profileName];
    final runtimeError = mcp.runtimeError(profileName);
    _lastRuntime = runtime;
    _lastRuntimeError = runtimeError;
    _lastTestsHash = _computeTestsHash(mcp);
    if (snapshot != null) {
      for (final connector in snapshot.connectors.values) {
        items.add(
          AppConnectionItem.fromMcpServer(
            connector,
            profileName: profileName,
            runtime: runtime?.forConnector(connector),
            runtimeUnavailable: runtimeError != null,
          ),
        );
      }
    }
    if (_inventory.messaging.value case final platforms?) {
      for (final platform in platforms.activePlatforms) {
        items.add(
          AppConnectionItem.fromMessagingPlatform(
            platform,
            profileName: profileName,
          ),
        );
      }
    }
    for (final entry in _inventory.sources.entries) {
      final error = entry.value.error;
      if (error == null || entry.key == AppConnectionKind.messaging) continue;
      final name = switch (entry.key) {
        AppConnectionKind.provider => 'Model providers',
        AppConnectionKind.hostedApp => 'Hosted apps',
        AppConnectionKind.mcpServer => 'MCP servers',
        AppConnectionKind.messaging => 'Messaging',
      };
      errors.add(
        AppConnectionSourceError(
          source: entry.key,
          message: '$name: $error',
          retryable:
              entry.key == AppConnectionKind.hostedApp || entry.value.retryable,
        ),
      );
    }

    items.sort(AppConnectionItem.compare);

    return AppConnectionsState(
      items: items,
      sourceErrors: errors,
      loading: loading,
      knownSources: {
        for (final entry in _inventory.sources.entries)
          if (entry.value.value != null) entry.key,
      },
      filter: _filter,
      query: _query,
    );
  }

  // Quota and messaging may take seconds. Neither authorizes a draft.
  bool get ideasLoading => _inventory.hosted.loading;
  bool ideaLoading(ConnectionIdea idea) =>
      ideasLoading || (idea.requiresWorkouts && _inventory.connectors.loading);

  List<ConnectionSuggestion> _suggestions = const [];
  List<ConnectionSuggestion> _visibleSuggestions = const [];
  List<ConnectionSuggestion> get suggestions => _visibleSuggestions;

  List<ConnectionSuggestion> _filterSuggestions() {
    if (_filter != AppConnectionsFilter.all &&
        _filter != AppConnectionsFilter.hostedApps) {
      return const [];
    }
    final normalized = _query.trim().toLowerCase();
    return normalized.isEmpty
        ? _suggestions
        : List.unmodifiable(
            _suggestions.where((row) => row.matchesNormalized(normalized)),
          );
  }

  ConnectionSuggestion? suggestion(ConnectionIdea idea) =>
      _suggestions.where((row) => row.idea == idea).firstOrNull;

  String? draftFor(ConnectionIdea idea) {
    if (_disposed || ideaLoading(idea) || !_inventory.hosted.verified) {
      return null;
    }
    return _selectSuggestions().any((row) => row.idea == idea && row.ready)
        ? idea.prompt
        : null;
  }

  List<ConnectionSuggestion> _selectSuggestions() {
    final hosted = _inventory.hosted.value;
    if (hosted == null || _inventory.hosted.error != null) {
      return const [];
    }
    final mcp = _inventory.connectors;
    return ConnectionSuggestion.select(
      _state.items,
      catalog: {for (final app in hosted.catalog) app.slug},
      workoutServers: {
        if (mcp.verified)
          for (final connector
              in _profile.server.connectorInventory
                  .testedWithAny(profileName, const {
                    'health_records',
                    'list_workouts',
                    'get_workouts',
                    'list_exercise_sessions',
                  }))
            connector.name,
      },
    );
  }

  void search(String value) {
    if (_disposed) return;
    if (_query == value) return;
    _query = value;
    _filterChanged();
  }

  void selectFilter(AppConnectionsFilter value) {
    if (_disposed) return;
    if (_filter == value) return;
    _filter = value;
    _filterChanged();
  }

  // Typing and selecting a filter only change visibility. Preserve the
  // account projections, ordering and curated ideas until a source changes.
  void _filterChanged() {
    _state = _state.filtered(_query, _filter);
    _visibleSuggestions = _filterSuggestions();
    _emit();
  }

  Future<void> load() => _load(explicit: false);
  Future<void> refresh() => _load(explicit: true);

  Future<void> _load({
    required bool explicit,
    AppConnectionKind? changed,
  }) async {
    if (_disposed) return;
    if (explicit) _explicitReads++;
    try {
      _starting = true;
      final Future<void> pending;
      if (changed != null) {
        final source = _inventory.sources[changed]!;
        source.invalidate();
        pending = source.load();
      } else {
        pending = _inventory.loadConnections(force: explicit);
      }
      _starting = false;
      if (explicit || loading != _state.loading) _recompute();
      await pending;
    } finally {
      _starting = false;
      if (explicit) _explicitReads--;
      if (!_disposed && explicit) _recompute();
    }
  }

  Future<void> refreshSource(AppConnectionKind kind) =>
      _load(explicit: true, changed: kind);

  /// Toggles whether a connected hosted app is enabled for this profile (agent),
  /// passing `expected_revision` and refreshing policy revision cleanly on
  /// `POLICY_CONFLICT`.
  Future<bool> setHostedConnectorEnabled(
    String slug, {
    required bool enabled,
  }) async {
    if (_disposed || _togglingConnectors.contains(slug)) return false;
    _togglingConnectors.add(slug);
    _toggleError = null;
    _emit();
    _profile.server.retain();
    try {
      var policy = _profile.cachedHostedConnectorPolicy;
      policy ??= await _profile.readHostedConnectorPolicy();
      if (_disposed) return false;
      await _profile.setHostedConnectorEnabled(
        slug,
        enabled: enabled,
        expectedRevision: policy.revision,
      );
      if (_disposed) return false;
      await _profile.readHostedConnectorList();
      if (!_disposed) {
        _recompute();
      }
      return true;
    } catch (failure) {
      if (_disposed) return false;
      final reason = failure is JsonRpcError ? failure.reason : null;
      if (reason == 'POLICY_CONFLICT') {
        try {
          await Future.wait<Object>([
            _profile.readHostedConnectorPolicy(),
            _profile.readHostedConnectorList(),
          ]);
        } catch (_) {
          // Retain the conflict explanation even if refresh fails.
        }
        if (!_disposed) {
          _toggleError =
              'App access changed elsewhere. The latest state is loaded — try again.';
          _recompute();
        }
        return false;
      }
      _toggleError = switch (reason) {
        'NEEDS_NOUS_AUTH' => 'Sign in to Nous for this profile, then retry.',
        'NOT_OWNER' || 'FORBIDDEN_SCOPE' || 'ORG_ACCESS_DENIED' =>
          'This profile cannot change app access for this organization.',
        'ORG_REQUIRED' =>
          'Select an organization in your Nous account before continuing.',
        _ => administrationError(failure, writing: true),
      };
      _emit();
      return false;
    } finally {
      _profile.server.release();
      _togglingConnectors.remove(slug);
      if (!_disposed) _emit();
    }
  }

  void dismissToggleError() {
    if (_disposed || _toggleError == null) return;
    _toggleError = null;
    _emit();
  }

  /// Creates an owned CLI-backed provider sign-in session for [target].
  ProviderDeviceSignInSession createCliSignInSession(
    ProviderSignInTarget target,
  ) => ProviderDeviceSignInSession(_profile, target);

  /// Loads pooled accounts for a CLI-backed provider (`GET .../accounts`).
  Future<void> loadCliLoginAccounts(
    String providerId, {
    bool force = false,
  }) async {
    if (_disposed || _loadingCliAccounts.contains(providerId)) return;
    if (!force && _cliAccounts.containsKey(providerId)) return;
    _loadingCliAccounts.add(providerId);
    _cliAccountsErrors.remove(providerId);
    _emit();
    _profile.server.retain();
    try {
      final accounts = await _profile.readCliLoginAccounts(providerId);
      if (!_disposed) {
        _cliAccounts[providerId] = accounts;
      }
    } catch (failure) {
      if (!_disposed) {
        _cliAccountsErrors[providerId] = administrationError(failure);
      }
    } finally {
      _profile.server.release();
      _loadingCliAccounts.remove(providerId);
      if (!_disposed) _emit();
    }
  }

  /// Removes one pooled CLI account (`DELETE .../accounts/{entry_id}`).
  /// Returns `null` on success, or a user-facing error message on failure.
  Future<String?> removeCliLoginAccount(
    String providerId,
    ProviderCliAccount account,
  ) async {
    if (_disposed) return 'Connections screen closed.';
    var dispatchActive = true;
    _profile.server.retain();
    try {
      await _profile.removeCliLoginAccount(
        providerId,
        account.id,
        canDispatch: () => dispatchActive && !_disposed,
        onDispatched: () {},
      );
      if (!_disposed) {
        final refreshed = await _profile.readCliLoginAccounts(providerId);
        if (!_disposed) {
          _cliAccounts[providerId] = refreshed;
          _cliAccountsErrors.remove(providerId);
          _emit();
        }
      }
      return null;
    } catch (failure) {
      return administrationError(failure, writing: true);
    } finally {
      dispatchActive = false;
      _profile.server.release();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final source in _sources) {
      source.removeListener(_recompute);
    }
    _profile.server.connectorInventory.removeListener(_onConnectorInventory);
    _profile.server.release();
    if (_notificationDepth == 0) super.dispose();
  }
}
