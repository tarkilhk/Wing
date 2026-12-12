import 'package:flutter/foundation.dart';

import '../models/app_connections.dart';
import '../models/connection_suggestion.dart';
import '../models/messaging_platforms.dart';
import 'administration_repository.dart';
import 'connector_inventory.dart';
import '../models/provider_access.dart';
import '../models/provider_inventory.dart';
import 'messaging_platforms_session.dart';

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

  int _notificationDepth = 0;
  String _query = '';
  AppConnectionsFilter _filter;
  Object? _lastRuntime;
  String? _lastRuntimeError;
  int _lastTestsHash = 0;

  bool get loading => _sources.any((source) => source.loading);
  bool get showProgress =>
      _explicitReads > 0 ||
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
        final entry = ProviderInventoryEntry(ProviderAccess(row));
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
