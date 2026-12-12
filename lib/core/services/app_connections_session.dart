import 'package:flutter/foundation.dart';

import '../models/app_connections.dart';
import '../models/connection_suggestion.dart';
import '../models/messaging_platforms.dart';
import 'administration_repository.dart';
import 'hosted_connector_accounts_session.dart';
import 'messaging_platforms_session.dart';
import 'profile_connectors_session.dart';
import 'provider_inventory_session.dart';

/// Coordinates refreshing model providers, hosted app accounts, MCP servers,
/// and messaging platforms for one captured profile without duplicating any
/// auth or mutation workflows. Retains each source's last observation
/// independently if another source fails.
class AppConnectionsSession extends ChangeNotifier {
  AppConnectionsSession(
    this._profile, {
    ProviderInventorySession? providers,
    HostedConnectorAccountsSession? hostedApps,
    ProfileConnectorsSession? mcpConnectors,
    MessagingPlatformsSession? messagingPlatforms,
    AppConnectionsFilter initialFilter = AppConnectionsFilter.all,
    this.readQuotaWindows,
  }) : _providers =
           providers ??
           ProviderInventorySession(
             _profile,
             scope: ProviderInventoryScope.inventory,
           ),
       _hostedApps = hostedApps ?? HostedConnectorAccountsSession(_profile),
       _mcpConnectors = mcpConnectors ?? ProfileConnectorsSession(_profile),
       _messagingPlatforms =
           messagingPlatforms ?? MessagingPlatformsSession(_profile),
       _filter = initialFilter {
    _profile.server.retain();
    _providers.addListener(_recompute);
    _hostedApps.addListener(_recompute);
    _mcpConnectors.addListener(_recompute);
    _messagingPlatforms.addListener(_recompute);
    _state = _buildState();
  }

  final ProfileAdministration _profile;
  final ProviderInventorySession _providers;
  final HostedConnectorAccountsSession _hostedApps;
  final ProfileConnectorsSession _mcpConnectors;
  final MessagingPlatformsSession _messagingPlatforms;
  final Future<Map<String, AppConnectionQuotaWindow>> Function()?
  readQuotaWindows;
  Map<String, AppConnectionQuotaWindow> _quotaWindows = const {};

  MessagingPlatformsSession get messagingPlatforms => _messagingPlatforms;
  List<MessagingPlatform> get availableMessagingPlatforms =>
      _messagingPlatforms.snapshot?.availablePlatforms ?? const [];

  String get scopeLabel => _profile.label;
  String get profileName => _profile.name;

  late AppConnectionsState _state;
  AppConnectionsState get state => _state;

  bool _refreshing = false;
  bool _disposed = false;
  int _generation = 0;
  int _notificationDepth = 0;
  String _query = '';
  AppConnectionsFilter _filter;

  bool get loading =>
      _refreshing ||
      _providers.loading ||
      _hostedApps.loading ||
      _mcpConnectors.state.busy ||
      _messagingPlatforms.loading;

  bool get canRecover =>
      !_disposed &&
      !loading &&
      (_providers.canRecover ||
          _mcpConnectors.canRecoverRead ||
          _hostedApps.error != null);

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

  void _recompute() {
    if (_disposed) return;
    // Keep the list anchored while the four independent reads settle.
    if (_refreshing &&
        _state.loading &&
        _state.filter == _filter &&
        _state.query == _query) {
      return;
    }
    _state = _buildState();
    if (!loading) _suggestions = _selectSuggestions();
    _emit();
  }

  AppConnectionsState _buildState() {
    final items = <AppConnectionItem>[];
    final errors = <AppConnectionSourceError>[];

    final providerObservation = _providers.observation;
    if (providerObservation != null) {
      for (final entry in providerObservation.providers) {
        items.add(
          AppConnectionItem.fromProvider(
            entry,
            profileName: profileName,
            quotaWindow: AppConnectionQuotaWindow.lookupForProvider(
              _quotaWindows,
              entry.id,
            ),
          ),
        );
      }
    }
    if (_providers.error case final error?) {
      errors.add(
        AppConnectionSourceError(
          source: AppConnectionKind.provider,
          message: 'Model providers: $error',
          retryable: _providers.canRecover,
        ),
      );
    }

    if (_hostedApps.hasObservation) {
      items.addAll(
        AppConnectionItem.fromHostedApps(
          catalog: _hostedApps.catalog,
          accounts: _hostedApps.accounts,
          profileName: profileName,
        ),
      );
    }
    if (_hostedApps.error case final error?) {
      errors.add(
        AppConnectionSourceError(
          source: AppConnectionKind.hostedApp,
          message: 'Hosted apps: $error',
          retryable: true,
        ),
      );
    }

    final mcpState = _mcpConnectors.state;
    if (mcpState.checked) {
      for (final connector in mcpState.connectors) {
        items.add(
          AppConnectionItem.fromMcpServer(
            connector,
            profileName: profileName,
            runtime: mcpState.runtime?.forConnector(connector),
            runtimeUnavailable: mcpState.runtimeError != null,
          ),
        );
      }
    }
    if (mcpState.error case final error?) {
      errors.add(
        AppConnectionSourceError(
          source: AppConnectionKind.mcpServer,
          message: 'MCP servers: $error',
          retryable: _mcpConnectors.canRecoverRead,
        ),
      );
    }

    if (_messagingPlatforms.hasObservation) {
      for (final platform
          in _messagingPlatforms.snapshot?.activePlatforms ??
              const <MessagingPlatform>[]) {
        items.add(
          AppConnectionItem.fromMessagingPlatform(
            platform,
            profileName: profileName,
          ),
        );
      }
    }

    items.sort(AppConnectionItem.compare);

    return AppConnectionsState(
      items: items,
      sourceErrors: errors,
      loading: loading,
      hasAnyObservation:
          providerObservation != null ||
          _hostedApps.hasObservation ||
          mcpState.checked ||
          _messagingPlatforms.hasObservation,
      filter: _filter,
      query: _query,
    );
  }

  // Publish a complete set after a coordinated refresh. An intermediate
  // provider/connector read must not shuffle the cards under the user's finger.
  List<ConnectionSuggestion> _suggestions = const [];
  List<ConnectionSuggestion> get suggestions {
    if (_filter != AppConnectionsFilter.all &&
        _filter != AppConnectionsFilter.hostedApps) {
      return const [];
    }
    return _query.trim().isEmpty
        ? _suggestions
        : List.unmodifiable(_suggestions.where((row) => row.matches(_query)));
  }

  ConnectionSuggestion? suggestion(ConnectionIdea idea) =>
      _suggestions.where((row) => row.idea == idea).firstOrNull;

  String? draftFor(ConnectionIdea idea) {
    if (_disposed || loading || _hostedApps.error != null) return null;
    return _selectSuggestions().any((row) => row.idea == idea && row.ready)
        ? idea.prompt
        : null;
  }

  List<ConnectionSuggestion> _selectSuggestions() {
    if (!_hostedApps.hasObservation || _hostedApps.error != null) {
      return const [];
    }
    final mcp = _mcpConnectors.state;
    return ConnectionSuggestion.select(
      _state.items,
      catalog: {for (final app in _hostedApps.catalog) app.slug},
      workoutServers: {
        if (mcp.verified && mcp.error == null)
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
    _query = value;
    _recompute();
  }

  void selectFilter(AppConnectionsFilter value) {
    if (_disposed) return;
    _filter = value;
    _recompute();
  }

  Future<void> _refreshQuotaWindows(int generation) async {
    try {
      final windows = readQuotaWindows != null
          ? await readQuotaWindows!()
          : AppConnectionQuotaWindow.decodeModelOptions(
              await _profile.read('model/options'),
            );
      if (!_disposed && generation == _generation) {
        _quotaWindows = Map.unmodifiable(windows);
      }
    } catch (_) {
      // Best-effort: subscription quota windows must never fail Connections.
    }
  }

  Future<void> refresh() async {
    if (_disposed || _refreshing) return;
    final generation = ++_generation;
    _refreshing = true;
    _profile.server.retain();
    _recompute();
    try {
      await Future.wait<void>([
        _providers.refresh(),
        _hostedApps.refresh(),
        _mcpConnectors.refresh(),
        _messagingPlatforms.refresh(bestEffort: true),
        _refreshQuotaWindows(generation),
      ]);
    } finally {
      _profile.server.release();
      if (!_disposed && generation == _generation) {
        _refreshing = false;
        _recompute();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _providers.removeListener(_recompute);
    _hostedApps.removeListener(_recompute);
    _mcpConnectors.removeListener(_recompute);
    _messagingPlatforms.removeListener(_recompute);
    _providers.dispose();
    _hostedApps.dispose();
    _mcpConnectors.dispose();
    _messagingPlatforms.dispose();
    _profile.server.release();
    if (_notificationDepth == 0) {
      super.dispose();
    }
  }
}
