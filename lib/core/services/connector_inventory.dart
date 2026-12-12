import 'package:flutter/foundation.dart';

import '../models/mcp_tool_filter.dart';
import '../models/profile_connectors.dart';

/// Connection-owned configuration membership, shared by editors and Health.
/// Reads do not connect to MCP servers or execute their configured programs.
class ConnectorInventory extends ChangeNotifier {
  final _filters = <String, Map<String, McpToolFilter>>{};

  /// Only a completed test can establish tool names. Cached status carries a
  /// count, and an include pattern alone cannot prove a tool exists.
  Iterable<ProfileConnector> testedWithAny(
    String profile,
    Set<String> tools,
  ) sync* {
    if (_runtimeErrors.containsKey(profile)) return;
    for (final test in testsFor(profile)) {
      final connector = test.connector;
      final status = _runtime[profile]?.forConnector(connector);
      if (test.passed == true &&
          connector.definition != null &&
          _observations[profile]?.connectors[connector.name]?.definition ==
              connector.definition &&
          _testTickets[profile]?[connector.name] == null &&
          status?.needsAttention != true &&
          status?.status != ConnectorRuntimeStatus.disabled &&
          test.tools.any(tools.contains)) {
        yield connector;
      }
    }
  }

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
  final _pending = <String, Future<Map<String, dynamic>>>{};
  bool _disposed = false;

  Map<String, ConnectorInventoryObservation> get observations =>
      Map.unmodifiable(_observations);

  Iterable<ConnectorTestObservation> testsFor(String profile) =>
      _tests[profile]?.values ?? const [];

  /// Both test entry points publish here. Only a settled test on the same
  /// enabled connector and the latest dispatch can update its finding.
  void Function(bool?, Iterable<ConnectorTool>) beginTest(
    String profile,
    ProfileConnector connector,
  ) {
    final tickets = _testTickets.putIfAbsent(profile, () => {});
    final ticket = Object();
    tickets[connector.name] = (connector, ticket);
    return (passed, tools) {
      if (_disposed || tickets[connector.name]?.$2 != ticket) return;
      tickets.remove(connector.name);
      if (!_contains(_observations[profile], connector)) return;
      _tests.putIfAbsent(profile, () => {})[connector.name] = (
        connector: connector,
        checkedAt: DateTime.now(),
        passed: passed,
        tools: Set.unmodifiable({
          if (passed == true &&
              connector.definition ==
                  _observations[profile]
                      ?.connectors[connector.name]
                      ?.definition)
            for (final tool in tools)
              if (_filters[profile]?[connector.name]?.allows(tool.name) == true)
                tool.name,
        }),
      );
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
    _filters.remove(profile);
    _observations.remove(profile);
    _runtime.remove(profile);
    _runtimeErrors.remove(profile);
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
          final filters = <String, McpToolFilter>{};
          for (final row in (response['servers'] as List).whereType<Map>()) {
            if (!row.containsKey('tools')) continue;
            try {
              filters[row['name'] as String] = McpToolFilter.decode(
                row['tools'],
              );
            } on FormatException {
              // A malformed policy cannot grant access to suggestions.
            }
          }
          _filters[profile] = filters;
          _tests[profile]?.removeWhere(
            (_, test) => !_contains(observation, test.connector),
          );
          _testTickets[profile]?.removeWhere(
            (_, test) => !_contains(observation, test.$1),
          );
          notifyListeners();
        }
        return response;
      } catch (_) {
        if (!_disposed && generation == (_generations[profile] ?? 0)) {
          _filters.remove(profile);
          _observations.remove(profile);
          _runtime.remove(profile);
          _runtimeErrors.remove(profile);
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
