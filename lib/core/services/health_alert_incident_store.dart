import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import '../models/health_alert.dart';

/// Device-owned unresolved incidents, isolated by exact connection identity.
/// Writes survive route/session disposal and serialize across replacement owners.
class HealthAlertIncidentStore {
  HealthAlertIncidentStore(this.preferences);
  final SharedPreferences preferences;
  static const _prefix = 'wing-health-alert-incidents:';
  static const _connectorDestination = 'MCP connectors';
  final _writes = <String, Future<void>>{};
  final _removals = <String, Future<void>>{};
  String _key(String connection) =>
      '$_prefix${Uri.encodeComponent(connection)}';

  static bool _isEphemeralProcessWatchAlert(Map value, String connection) =>
      value['scope'] == HealthAlertScope.operational.name &&
      value['id'] is String &&
      (value['id'] as String).startsWith('$connection:operational:processes:');

  List<HealthAlert> read(String connection) {
    final key = _key(connection);
    if (_removals.containsKey(key)) return const [];
    final raw = preferences.getString(key);
    if (raw == null) return const [];
    final alerts = (jsonDecode(raw) as List)
        .cast<Map>()
        .where(
          (value) =>
              (value['destination'] != _connectorDestination ||
                  value['groupId'] is String) &&
              !_isEphemeralProcessWatchAlert(value, connection),
        )
        .map(_decode)
        .toList();
    if (alerts.any((alert) => alert.connectionIdentity != connection)) {
      throw const FormatException('Incident connection does not match');
    }
    return alerts;
  }

  Future<void> write(String connection, List<HealthAlert> alerts) {
    // Capture before queuing, so later evaluator changes cannot alter this write.
    final raw = jsonEncode(alerts.map(_encode).toList());
    final key = _key(connection);
    return _enqueue(key, () => preferences.setString(key, raw));
  }

  /// Include queued writes even when the first incident has not reached disk.
  Future<void> retainConnections(Set<String> connections) {
    final keep = connections.map(_key).toSet();
    final obsolete = {
      ...preferences.getKeys().where((key) => key.startsWith(_prefix)),
      ..._writes.keys,
    }.difference(keep);
    return Future.wait([
      for (final key in obsolete)
        _enqueue(key, () => preferences.remove(key), removing: true),
    ]);
  }

  Future<void> _enqueue(
    String key,
    Future<bool> Function() persist, {
    bool removing = false,
  }) {
    final previous = _writes[key] ?? Future<void>.value();
    late final Future<void> write;
    write = previous
        .catchError((Object _) {})
        .then((_) async {
          if (!await persist()) {
            throw StateError('Health alert incidents were not saved');
          }
        })
        .whenComplete(() {
          if (identical(_writes[key], write)) _writes.remove(key);
          if (identical(_removals[key], write)) _removals.remove(key);
        });
    _writes[key] = write;
    if (removing) _removals[key] = write;
    return write;
  }

  Map<String, Object?> _encode(HealthAlert alert) => {
    'id': alert.id,
    'connectionIdentity': alert.connectionIdentity,
    'connectionLabel': alert.connectionLabel,
    'scope': alert.scope.name,
    'title': alert.title,
    'detail': alert.detail,
    'severity': alert.severity.name,
    'observedAt': alert.observedAt.toUtc().toIso8601String(),
    'occurrence': alert.occurrence,
    'destination': alert.connectorFinding == null
        ? alert.destination
        : _connectorDestination,
    'connectorNames': [
      if (alert.connectorFinding case final finding?) finding.target.name,
    ],
    'groupId': ?alert.groupId,
    if (alert.connectorFinding case final finding?)
      'connectorPlugin': finding.target.plugin,
    if (alert.connectorFinding case ConnectorRuntimeFinding(
      :final needsSignIn,
      :final canSignIn,
    ))
      'connectorRuntimeProblem': {
        'needsSignIn': needsSignIn,
        'canSignIn': canSignIn,
      },
    if (alert.resolvedAt case final at?)
      'resolvedAt': at.toUtc().toIso8601String(),
    'profileName': alert.profileName,
    'trigger': alert.trigger == null
        ? null
        : {
            'usedPercent': alert.trigger!.usedPercent,
            'warningAbovePercent': alert.trigger!.warningAbovePercent,
            'alertMinutes': alert.trigger!.alertMinutes,
            'criticalPressure': alert.trigger!.criticalPressure,
          },
    'acknowledged': alert.acknowledged,
    'snoozedUntil': alert.snoozedUntil?.toUtc().toIso8601String(),
  };

  HealthAlert _decode(Map value) {
    final trigger = value['trigger'] as Map?;
    final id = value['id'] as String;
    final connection = value['connectionIdentity'] as String;
    final label = value['connectionLabel'] as String;
    final scope = HealthAlertScope.values.byName(value['scope'] as String);
    final title = value['title'] as String;
    final detail = value['detail'] as String;
    final severity = HealthAlertSeverity.values.byName(
      value['severity'] as String,
    );
    final observedAt = DateTime.parse(value['observedAt'] as String);
    final occurrence = value['occurrence'] as int;
    final destination = value['destination'] as String?;
    final profile = value['profileName'] as String?;
    final groupId = value['groupId'] as String?;
    final resolvedAt = value['resolvedAt'] == null
        ? null
        : DateTime.parse(value['resolvedAt'] as String);
    final acknowledged = value['acknowledged'] as bool;
    final snoozedUntil = value['snoozedUntil'] == null
        ? null
        : DateTime.parse(value['snoozedUntil'] as String);
    if (destination == _connectorDestination) {
      if (scope != HealthAlertScope.profile ||
          severity != HealthAlertSeverity.warning ||
          !value.containsKey('connectorPlugin')) {
        throw const FormatException('Invalid connector alert target');
      }
      final target = switch ((
        profile,
        value['connectorNames'],
        value['connectorPlugin'],
      )) {
        (final String profile, [final String name], final String? plugin)
            when profile.isNotEmpty && name.isNotEmpty =>
          (
            connectionIdentity: connection,
            profileName: profile,
            name: name,
            plugin: plugin,
          ),
        _ => throw const FormatException('Invalid connector alert target'),
      };
      if (groupId != target.groupId) {
        throw const FormatException('Connector alert group does not match');
      }
      final problem = value['connectorRuntimeProblem'];
      final finding = switch (problem) {
        {
          'needsSignIn': final bool needsSignIn,
          'canSignIn': final bool canSignIn,
        }
            when id == target.runtimeId && resolvedAt == null =>
          ConnectorRuntimeFinding(
            target,
            needsSignIn: needsSignIn,
            canSignIn: canSignIn,
          ),
        null when id == target.testId => ConnectorTestFinding(
          target,
          resolvedAt: resolvedAt,
        ),
        _ => throw const FormatException('Invalid connector alert finding'),
      };
      return HealthAlert.connector(
        finding: finding,
        connectionLabel: label,
        title: title,
        detail: detail,
        observedAt: observedAt,
        occurrence: occurrence,
        acknowledged: acknowledged,
        snoozedUntil: snoozedUntil,
        lastKnown: true,
      );
    }
    if (resolvedAt != null) {
      throw const FormatException('Invalid resolved health alert');
    }
    return HealthAlert(
      id: id,
      connectionIdentity: connection,
      connectionLabel: label,
      scope: scope,
      title: title,
      detail: detail,
      severity: severity,
      observedAt: observedAt,
      occurrence: occurrence,
      destination: destination,
      groupId: groupId,
      profileName: profile,
      trigger: trigger == null
          ? null
          : HealthAlertTrigger(
              usedPercent: (trigger['usedPercent'] as num?)?.toDouble(),
              warningAbovePercent: (trigger['warningAbovePercent'] as num)
                  .toDouble(),
              alertMinutes: trigger['alertMinutes'] as int,
              criticalPressure: trigger['criticalPressure'] as bool,
            ),
      acknowledged: acknowledged,
      snoozedUntil: snoozedUntil,
      lastKnown: true,
    );
  }
}
