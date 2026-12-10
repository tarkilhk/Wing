import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/fleet_machine.dart';
import 'connection_access.dart';
import 'connection_manager.dart';
import 'dashboard_oauth_session.dart';
import 'dashboard_read_transport.dart';

/// Injectable single-endpoint probe seam for testing or custom transports.
///
/// [endpoint] is a stock Hermes dashboard API path relative to `/api/`, such as
/// `'status'`, `'system/stats'`, or `'hermes/update/check'`.
typedef FleetProbeRead =
    Future<Map<String, dynamic>> Function(
      SavedConnection connection,
      String endpoint,
    );

/// On-demand multi-machine fleet observer.
///
/// Refreshes strictly on explicit [refreshAll] or [refreshOne] calls — never
/// polls in the background and never leaves open sockets behind.
class FleetSession extends ChangeNotifier {
  FleetSession({
    FleetProbeRead? read,
    ConnectionAccess Function(SavedConnection)? accessFor,
    int Function(String connectionId)? activeChatsFor,
    int Function(String connectionId)? alertsFor,
    this.probeTimeout = const Duration(seconds: 6),
    this.maxConcurrency = 4,
    DateTime Function()? now,
  }) : assert(maxConcurrency > 0, 'maxConcurrency must be positive'),
       // Keep named dependencies public and stored callbacks private.
       // ignore: prefer_initializing_formals
       _read = read,
       // ignore: prefer_initializing_formals
       _accessFor = accessFor,
       // ignore: prefer_initializing_formals
       _activeChatsFor = activeChatsFor,
       // ignore: prefer_initializing_formals
       _alertsFor = alertsFor,
       _now = now ?? DateTime.now;

  final FleetProbeRead? _read;
  final ConnectionAccess Function(SavedConnection)? _accessFor;
  final int Function(String connectionId)? _activeChatsFor;
  final int Function(String connectionId)? _alertsFor;
  final Duration probeTimeout;
  final int maxConcurrency;
  final DateTime Function() _now;

  final List<String> _order = <String>[];
  final Map<String, FleetMachineSnapshot> _snapshots =
      <String, FleetMachineSnapshot>{};
  final Map<String, int> _machineGenerations = <String, int>{};
  final Set<String> _refreshingIds = <String>{};
  final Set<DashboardClient> _activeClients = <DashboardClient>{};

  int _generation = 0;
  int _activeAllGeneration = 0;
  bool _refreshingAll = false;
  DateTime? _lastRefreshedAt;
  bool _disposed = false;
  int _notificationDepth = 0;

  /// Ordered immutable snapshots matching the latest saved connection list.
  List<FleetMachineSnapshot> get snapshots => List<FleetMachineSnapshot>.unmodifiable(
    <FleetMachineSnapshot>[
      for (final id in _order) ?_snapshots[id],
    ],
  );

  /// Latest snapshot for one saved connection, if tracked.
  FleetMachineSnapshot? snapshotFor(String connectionId) =>
      _snapshots[connectionId];

  /// Fleet-wide aggregate counts across all tracked machines.
  FleetSummary get summary => FleetSummary.fromSnapshots(snapshots);

  /// Whether any fleet-wide or per-machine probe is currently running.
  bool get isRefreshing => _refreshingAll || _refreshingIds.isNotEmpty;

  /// Whether a full-fleet [refreshAll] pass is currently running.
  bool get isRefreshingAll => _refreshingAll;

  /// Whether one specific machine is currently being probed.
  bool isRefreshingMachine(String connectionId) =>
      _refreshingIds.contains(connectionId);

  /// Timestamp of the last completed refresh pass or single-machine probe.
  DateTime? get lastRefreshedAt => _lastRefreshedAt;

  /// Synchronizes tracked connection metadata and local counts without making
  /// any network calls.
  void syncConnections(List<SavedConnection> connections) {
    if (_disposed) return;
    final changed = _syncConnectionList(connections);
    if (changed) _publish();
  }

  /// Re-reads local active-chat and alert callbacks without network I/O.
  void updateLocalMetrics() {
    if (_disposed) return;
    var changed = false;
    for (final id in _order) {
      final existing = _snapshots[id];
      if (existing == null) continue;
      final chats = _safeActiveChats(id);
      final alerts = _safeAlerts(id);
      if (existing.localActiveChats != chats ||
          existing.unresolvedAlerts != alerts) {
        _snapshots[id] = existing.copyWith(
          localActiveChats: chats,
          unresolvedAlerts: alerts,
        );
        changed = true;
      }
    }
    if (changed) _publish();
  }

  /// Refreshes all saved machines in parallel with bounded concurrency.
  ///
  /// Retains previous observations on transient failure. Generation-fenced so
  /// stale responses after a newer refresh or [dispose] are discarded.
  Future<void> refreshAll(List<SavedConnection> connections) async {
    if (_disposed) return;
    final gen = ++_generation;
    _activeAllGeneration = gen;

    _syncConnectionList(connections);
    if (connections.isEmpty) {
      _refreshingAll = false;
      _refreshingIds.clear();
      _publish();
      return;
    }

    _refreshingAll = true;
    for (final connection in connections) {
      _machineGenerations[connection.id] = gen;
      _refreshingIds.add(connection.id);
    }
    _publish();

    final queue = List<SavedConnection>.of(connections);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (_disposed) return;
        if (nextIndex >= queue.length) return;
        final connection = queue[nextIndex++];
        if (_machineGenerations[connection.id] != gen) continue;

        final previous = _snapshots[connection.id];
        final result = await _probeMachine(connection, previous);
        if (_disposed || _machineGenerations[connection.id] != gen) continue;
        if (!_order.contains(connection.id)) continue;

        _snapshots[connection.id] = result;
        _refreshingIds.remove(connection.id);
        _lastRefreshedAt = _now();
        _publish();
      }
    }

    final workerCount = connections.length < maxConcurrency
        ? connections.length
        : maxConcurrency;
    await Future.wait<void>(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );

    if (!_disposed && _activeAllGeneration == gen) {
      _refreshingAll = false;
      for (final connection in connections) {
        if (_machineGenerations[connection.id] == gen) {
          _refreshingIds.remove(connection.id);
        }
      }
      _publish();
    }
  }

  /// Refreshes one machine card immediately without probing the rest of the
  /// fleet.
  Future<void> refreshOne(SavedConnection connection) async {
    if (_disposed) return;
    final gen = ++_generation;
    _machineGenerations[connection.id] = gen;

    if (!_order.contains(connection.id)) {
      _order.add(connection.id);
    }
    final existing = _snapshots[connection.id];
    if (existing == null) {
      _snapshots[connection.id] = FleetMachineSnapshot.checking(
        connection,
        localActiveChats: _safeActiveChats(connection.id),
        unresolvedAlerts: _safeAlerts(connection.id),
      );
    } else {
      _snapshots[connection.id] = existing.copyWith(
        connection: connection,
        localActiveChats: _safeActiveChats(connection.id),
        unresolvedAlerts: _safeAlerts(connection.id),
      );
    }
    _refreshingIds.add(connection.id);
    _publish();

    final previous = _snapshots[connection.id];
    final result = await _probeMachine(connection, previous);
    if (_disposed || _machineGenerations[connection.id] != gen) return;
    if (!_order.contains(connection.id)) return;

    _snapshots[connection.id] = result;
    _refreshingIds.remove(connection.id);
    _lastRefreshedAt = _now();
    _publish();
  }

  bool _syncConnectionList(List<SavedConnection> connections) {
    final nextIds = <String>[];
    final seen = <String>{};
    for (final connection in connections) {
      if (seen.add(connection.id)) {
        nextIds.add(connection.id);
      }
    }

    var changed = !listEquals(_order, nextIds);
    _order
      ..clear()
      ..addAll(nextIds);

    final removedIds = _snapshots.keys
        .where((id) => !seen.contains(id))
        .toList(growable: false);
    for (final id in removedIds) {
      _snapshots.remove(id);
      _machineGenerations.remove(id);
      _refreshingIds.remove(id);
      changed = true;
    }

    for (final connection in connections) {
      final chats = _safeActiveChats(connection.id);
      final alerts = _safeAlerts(connection.id);
      final existing = _snapshots[connection.id];
      if (existing == null) {
        _snapshots[connection.id] = FleetMachineSnapshot.checking(
          connection,
          localActiveChats: chats,
          unresolvedAlerts: alerts,
        );
        changed = true;
      } else if (!identical(existing.connection, connection) ||
          existing.localActiveChats != chats ||
          existing.unresolvedAlerts != alerts) {
        _snapshots[connection.id] = existing.copyWith(
          connection: connection,
          localActiveChats: chats,
          unresolvedAlerts: alerts,
        );
        changed = true;
      }
    }
    return changed;
  }

  Future<FleetMachineSnapshot> _probeMachine(
    SavedConnection connection,
    FleetMachineSnapshot? previous,
  ) async {
    DashboardClient? tempClient;
    Future<Map<String, dynamic>> readEndpoint(String endpoint) {
      final customRead = _read;
      if (customRead != null) {
        return customRead(connection, endpoint).timeout(probeTimeout);
      }
      return tempClient!.apiGet(endpoint).timeout(probeTimeout);
    }

    if (_read == null) {
      try {
        tempClient = _createTempClient(connection);
        _activeClients.add(tempClient);
      } catch (error) {
        final localChats = _safeActiveChats(connection.id);
        final alerts = _safeAlerts(connection.id);
        final message = _fleetErrorMessage(error);
        if (previous != null && previous.hasObservation) {
          return previous.copyWith(
            connection: connection,
            health: FleetMachineHealth.offline,
            localActiveChats: localChats,
            unresolvedAlerts: alerts,
            error: message,
          );
        }
        return FleetMachineSnapshot(
          connection: connection,
          health: FleetMachineHealth.offline,
          localActiveChats: localChats,
          unresolvedAlerts: alerts,
          error: message,
        );
      }
    }

    Map<String, dynamic>? statusData;
    Object? statusError;
    Map<String, dynamic>? statsData;
    Object? statsError;
    Map<String, dynamic>? updateData;

    try {
      await Future.wait<void>(<Future<void>>[
        () async {
          try {
            statusData = await readEndpoint('status');
          } catch (error) {
            statusError = error;
          }
        }(),
        () async {
          try {
            statsData = await readEndpoint('system/stats');
          } catch (error) {
            statsError = error;
          }
        }(),
        if (!connection.cloudManagedUpdates)
          () async {
            try {
              updateData = await readEndpoint('hermes/update/check');
            } catch (_) {
              // Best-effort only: update check unavailability never fails the card.
            }
          }(),
      ]);
    } finally {
      if (tempClient != null) {
        _activeClients.remove(tempClient);
        tempClient.close();
      }
    }

    final localChats = _safeActiveChats(connection.id);
    final alerts = _safeAlerts(connection.id);

    if (statusData == null && statsData == null) {
      final message = _fleetErrorMessage(statusError ?? statsError);
      if (previous != null && previous.hasObservation) {
        return previous.copyWith(
          connection: connection,
          health: FleetMachineHealth.offline,
          localActiveChats: localChats,
          unresolvedAlerts: alerts,
          error: message,
        );
      }
      return FleetMachineSnapshot(
        connection: connection,
        health: FleetMachineHealth.offline,
        localActiveChats: localChats,
        unresolvedAlerts: alerts,
        error: message,
      );
    }

    final partialError = statusData == null && statusError != null
        ? _fleetErrorMessage(statusError)
        : null;

    return FleetMachineSnapshot.fromResponses(
      connection: connection,
      status: statusData,
      systemStats: statsData,
      updateCheck: updateData,
      localActiveChats: localChats,
      unresolvedAlerts: alerts,
      checkedAt: _now(),
      error: partialError,
    );
  }

  DashboardClient _createTempClient(SavedConnection connection) {
    final access = _accessFor?.call(connection);
    return DashboardClient(
      host: connection.host,
      port: connection.dashboardPort,
      useHttps: connection.useHttps,
      pathPrefix: connection.dashboardPrefix ?? '',
      proxied: connection.dashboardProxied,
      username: connection.dashboardUsername,
      password: connection.dashboardPassword,
      dashboardOAuth: access?.dashboardOAuth,
      requiresOAuth: connection.isCloud,
      gatewayHeaders: connection.gatewayHeaders,
      authentication: access?.dashboardAuthentication,
      readTimeout: probeTimeout,
    );
  }

  int _safeActiveChats(String connectionId) {
    final count = _activeChatsFor?.call(connectionId) ?? 0;
    return count < 0 ? 0 : count;
  }

  int _safeAlerts(String connectionId) {
    final count = _alertsFor?.call(connectionId) ?? 0;
    return count < 0 ? 0 : count;
  }

  void _publish() {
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

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    for (final client in _activeClients.toList(growable: false)) {
      client.close();
    }
    _activeClients.clear();
    _refreshingIds.clear();
    _refreshingAll = false;
    if (_notificationDepth == 0) {
      super.dispose();
    }
  }
}

String _fleetErrorMessage(Object? error) {
  if (error == null) return 'Could not reach server';
  if (error is DashboardReadTimeout || error is TimeoutException) {
    return 'Timed out waiting for server';
  }
  if (error is DashboardHttpException) {
    if (error.statusCode == 401) return 'Sign-in rejected (401)';
    if (error.statusCode == 403) return 'Access denied (403)';
    return 'Server returned HTTP ${error.statusCode}';
  }
  if (error is CloudAccessException) {
    return 'Sign in to Hermes Cloud again';
  }
  if (error is HandshakeException || error is TlsException) {
    return 'TLS certificate error';
  }
  if (error is SocketException) {
    return 'Host unreachable';
  }
  if (error is FormatException) {
    return 'Unexpected server response';
  }
  return 'Could not reach server';
}
