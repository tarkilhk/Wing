import 'package:flutter/foundation.dart';

import '../models/profile_connectors.dart';

/// Connection-owned configuration membership, shared by editors and Health.
/// Reads do not connect to MCP servers or execute their configured programs.
class ConnectorInventory extends ChangeNotifier {
  ConnectorInventory(this._read, this._readRuntime);
  final Future<Map<String, dynamic>> Function(String profile) _read,
      _readRuntime;
  final _runtime = <String, ConnectorRuntimeObservation>{};
  final _runtimeErrors = <String, String>{};
  Map<String, ConnectorRuntimeObservation> get runtimeObservations =>
      Map.unmodifiable(_runtime);
  String? runtimeError(String profile) => _runtimeErrors[profile];
  final _observations = <String, ConnectorInventoryObservation>{};
  final _generations = <String, int>{};
  final _tests = <String, Map<String, ConnectorTestObservation>>{};
  final _testTickets = <String, Map<String, (ProfileConnector, Object)>>{};
  final _supersededRuntimeFailures =
      <String, Map<String, ({String? plugin, bool needsAuth})>>{};
  final _pending = <String, Future<Map<String, dynamic>>>{};
  bool _disposed = false;

  Map<String, ConnectorInventoryObservation> get observations =>
      Map.unmodifiable(_observations);

  Iterable<ConnectorTestObservation> testsFor(String profile) =>
      _tests[profile]?.values ?? const [];

  bool isRuntimeFailureSuperseded(String profile, ProfileConnector connector) {
    final runtime = _runtime[profile]?.forConnector(connector);
    if (runtime == null || !runtime.needsAttention) return false;
    final entry = _supersededRuntimeFailures[profile]?[connector.name];
    if (entry == null || entry.plugin != connector.plugin) return false;
    return !runtime.needsAuth || entry.needsAuth;
  }

  /// Clear superseded cached-runtime failures after an explicit server-wide
  /// MCP reconnect so any failure reported afterward surfaces afresh.
  void clearSupersededRuntimeFailures() {
    if (_supersededRuntimeFailures.isEmpty) return;
    _supersededRuntimeFailures.clear();
    if (!_disposed) notifyListeners();
  }

  /// Both test entry points publish here. Only a settled test on the same
  /// enabled connector and the latest dispatch can update its finding.
  void Function(bool?) beginTest(String profile, ProfileConnector connector) {
    final tickets = _testTickets.putIfAbsent(profile, () => {});
    final ticket = Object();
    tickets[connector.name] = (connector, ticket);
    return (passed) {
      if (_disposed || tickets[connector.name]?.$2 != ticket) return;
      tickets.remove(connector.name);
      if (!_contains(_observations[profile], connector)) return;
      _tests.putIfAbsent(profile, () => {})[connector.name] = (
        connector: connector,
        checkedAt: DateTime.now(),
        passed: passed,
      );
      if (passed == true) {
        final runtime = _runtime[profile]?.forConnector(connector);
        if (runtime != null && runtime.needsAttention) {
          _supersededRuntimeFailures.putIfAbsent(
            profile,
            () => {},
          )[connector.name] = (
            plugin: connector.plugin,
            needsAuth: runtime.needsAuth,
          );
        }
      } else if (passed == false) {
        _supersededRuntimeFailures[profile]?.remove(connector.name);
      }
      notifyListeners();
    };
  }

  bool _contains(
    ConnectorInventoryObservation? inventory,
    ProfileConnector connector,
  ) {
    final current = inventory?.connectors[connector.name];
    return current?.enabled == true && current?.plugin == connector.plugin;
  }

  /// Dispatching a mutation revokes reads begun before the write. Its readback
  /// must start a new read rather than joining an obsolete monitoring request.
  void invalidate(String profile) {
    _generations.update(profile, (value) => value + 1, ifAbsent: () => 1);
    _pending.remove(profile);
    _observations.remove(profile);
    _runtime.remove(profile);
    _runtimeErrors.remove(profile);
    _supersededRuntimeFailures.remove(profile);
    _testTickets.remove(profile)?.clear();
    if (!_disposed) notifyListeners();
  }

  Future<Map<String, dynamic>> refresh(String profile) {
    if (_disposed) return Future.error(StateError('Inventory is closed'));
    if (_pending[profile] case final pending?) return pending;
    final generation = _generations[profile] ?? 0;
    late final Future<Map<String, dynamic>> pending;
    pending = Future<Map<String, dynamic>>.microtask(() async {
      try {
        final runtime = () async {
          try {
            return ConnectorRuntimeObservation.decode(
              await _readRuntime(profile),
              DateTime.now(),
            );
          } catch (_) {
            return null;
          }
        }();
        final response = await _read(profile);
        final observation = ConnectorInventoryObservation.decode(
          response,
          DateTime.now(),
        );
        final cached = await runtime;
        if (!_disposed && generation == (_generations[profile] ?? 0)) {
          if (cached != null) {
            _runtime[profile] = cached;
            _runtimeErrors.remove(profile);
          } else {
            _runtimeErrors[profile] = 'Cached connector status is unavailable.';
          }
          _observations[profile] = observation;
          _tests[profile]?.removeWhere(
            (_, test) => !_contains(observation, test.connector),
          );
          _testTickets[profile]?.removeWhere(
            (_, test) => !_contains(observation, test.$1),
          );
          _supersededRuntimeFailures[profile]?.removeWhere((name, entry) {
            final current = observation.connectors[name];
            if (current?.enabled != true || current?.plugin != entry.plugin) {
              return true;
            }
            if (cached == null) return false;
            final row = cached.forConnector(current);
            return row == null ||
                !row.needsAttention ||
                (row.needsAuth && !entry.needsAuth);
          });
          notifyListeners();
        }
        return response;
      } catch (_) {
        if (!_disposed && generation == (_generations[profile] ?? 0)) {
          _observations.remove(profile);
          _runtime.remove(profile);
          _runtimeErrors.remove(profile);
          _supersededRuntimeFailures.remove(profile);
          notifyListeners();
        }
        rethrow;
      } finally {
        if (identical(_pending[profile], pending)) _pending.remove(profile);
      }
    });
    _pending[profile] = pending;
    return pending;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
