import 'dart:convert';

import 'host_thresholds.dart';

enum HealthAlertSeverity { warning, critical }

typedef HealthAlertSilencing = ({bool acknowledged, DateTime? snoozedUntil});

/// Exact connector recovered by an alert. A null plugin identifies a
/// profile-configured connector.
typedef ConnectorAlertTarget = ({
  String connectionIdentity,
  String profileName,
  String name,
  String? plugin,
});

extension ConnectorAlertIdentity on ConnectorAlertTarget {
  String get groupId =>
      'connector:${jsonEncode([connectionIdentity, profileName, name, plugin])}';
  String get runtimeId => '$groupId:runtime';
  String get testId => '$groupId:test';
}

sealed class ConnectorAlertFinding {
  const ConnectorAlertFinding(this.target);

  final ConnectorAlertTarget target;

  String get id => switch (this) {
    ConnectorRuntimeFinding() => target.runtimeId,
    ConnectorTestFinding() => target.testId,
  };

  Object get fingerprint => switch (this) {
    ConnectorRuntimeFinding(:final needsSignIn, :final canSignIn) => (
      target,
      needsSignIn,
      canSignIn,
    ),
    ConnectorTestFinding() => target,
  };
}

final class ConnectorRuntimeFinding extends ConnectorAlertFinding {
  const ConnectorRuntimeFinding(
    super.target, {
    required this.needsSignIn,
    required this.canSignIn,
  });

  final bool needsSignIn, canSignIn;
}

final class ConnectorTestFinding extends ConnectorAlertFinding {
  const ConnectorTestFinding(super.target, {this.resolvedAt});

  final DateTime? resolvedAt;
}

enum HealthAlertScope {
  host,
  profile,
  connection,
  operational;

  bool get monitored => this == host || this == profile;
}

/// The host reading and policy that admitted an occurrence, retained as later
/// readings update its detail or qualify it as last known.
class HealthAlertTrigger {
  const HealthAlertTrigger({
    required this.usedPercent,
    required this.warningAbovePercent,
    required this.alertMinutes,
    required this.criticalPressure,
  });
  final double? usedPercent;
  final double warningAbovePercent;
  final int alertMinutes;
  final bool criticalPressure;
}

class HealthAlert {
  const HealthAlert({
    required this.id,
    required this.connectionIdentity,
    required this.connectionLabel,
    required this.scope,
    required this.title,
    required this.detail,
    required this.severity,
    required this.observedAt,
    required this.occurrence,
    required this.destination,
    this.groupId,
    this.profileName,
    this.trigger,
    this.lastKnown = false,
    this.acknowledged = false,
    this.snoozedUntil,
  }) : connectorFinding = null;

  HealthAlert.connector({
    required ConnectorAlertFinding finding,
    required this.connectionLabel,
    String? title,
    required this.detail,
    required this.observedAt,
    required this.occurrence,
    this.lastKnown = false,
    this.acknowledged = false,
    this.snoozedUntil,
  }) : connectorFinding = finding,
       id = finding.id,
       connectionIdentity = finding.target.connectionIdentity,
       profileName = finding.target.profileName,
       groupId = finding.target.groupId,
       scope = HealthAlertScope.profile,
       severity = HealthAlertSeverity.warning,
       title =
           title ??
           switch (finding) {
             ConnectorRuntimeFinding() => 'Connector runtime',
             ConnectorTestFinding() => 'Connector settings',
           },
       destination = null,
       trigger = null;

  HealthAlert._copy(
    HealthAlert source, {
    bool? lastKnown,
    HealthAlertSilencing? silencing,
    ConnectorTestFinding? retest,
  }) : id = source.id,
       connectionIdentity = source.connectionIdentity,
       connectionLabel = source.connectionLabel,
       profileName = source.profileName,
       groupId = source.groupId,
       scope = source.scope,
       severity = source.severity,
       title = source.title,
       detail = source.detail,
       observedAt = source.observedAt,
       occurrence = source.occurrence,
       destination = source.destination,
       trigger = source.trigger,
       connectorFinding = retest ?? source.connectorFinding,
       lastKnown = lastKnown ?? source.lastKnown,
       acknowledged = silencing?.acknowledged ?? source.acknowledged,
       snoozedUntil = silencing == null
           ? source.snoozedUntil
           : silencing.snoozedUntil;

  final String id, connectionIdentity, connectionLabel, title, detail;
  final String? profileName;

  /// Recovery route for alerts outside the connector inventory and test ledger.
  final String? destination;
  final String? groupId;
  final ConnectorAlertFinding? connectorFinding;
  DateTime? get resolvedAt => switch (connectorFinding) {
    ConnectorTestFinding(:final resolvedAt) => resolvedAt,
    _ => null,
  };
  final HealthAlertTrigger? trigger;
  final HealthAlertScope scope;
  final HealthAlertSeverity severity;
  final DateTime observedAt;
  final int occurrence;
  final bool lastKnown;
  final bool acknowledged;
  final DateTime? snoozedUntil;
  bool get canOpen =>
      scope != HealthAlertScope.operational || destination != null;
  bool remindsAt(DateTime now) =>
      !acknowledged && (snoozedUntil == null || !now.isBefore(snoozedUntil!));
  HealthAlertSilencing get silencing =>
      (acknowledged: acknowledged, snoozedUntil: snoozedUntil);
  HealthAlert copyWith({bool? lastKnown, HealthAlertSilencing? silencing}) =>
      HealthAlert._copy(this, lastKnown: lastKnown, silencing: silencing);

  HealthAlert resolveConnectorTest(DateTime at) => switch (connectorFinding) {
    ConnectorTestFinding(:final target) => HealthAlert._copy(
      this,
      retest: ConnectorTestFinding(target, resolvedAt: at),
    ),
    _ => throw StateError('Only a connector test has a passing retest.'),
  };
}

/// One recovery destination with independent finding occurrences.
class HealthAlertGroup {
  HealthAlertGroup(Iterable<HealthAlert> alerts)
    : findings = List.unmodifiable(alerts);

  final List<HealthAlert> findings;
  HealthAlert get lead => findings.first;
  String get id => lead.groupId ?? lead.id;
  bool remindsAt(DateTime now) => findings.any((alert) => alert.remindsAt(now));
  HealthAlertSeverity attentionSeverity(DateTime now) =>
      findings.firstWhere((alert) => alert.remindsAt(now)).severity;
  bool announcesAfter(HealthAlertGroup? previous, DateTime now) {
    if (previous == null) return true;
    if (attentionSeverity(now).index > previous.lead.severity.index) {
      return true;
    }
    return previous.findings.any(
      (alert) => alert.id == lead.id && alert.occurrence != lead.occurrence,
    );
  }

  bool get acknowledged => findings.every((alert) => alert.acknowledged);
  DateTime? snoozedUntil(DateTime now) {
    if (remindsAt(now)) return null;
    final deadlines = [
      for (final alert in findings)
        if (!alert.acknowledged) ?alert.snoozedUntil,
    ]..sort();
    return deadlines.firstOrNull;
  }
}

class HealthAlertRule {
  HealthAlertRule({
    required this.enabled,
    this.nativeCriticalEnabled = false,
    required this.warnAbove,
    required this.clearBelow,
    required this.alertMinutes,
    required this.clearMinutes,
  }) {
    if (!warnAbove.isFinite ||
        !clearBelow.isFinite ||
        warnAbove > 100 ||
        warnAbove <= 0 ||
        clearBelow < 0 ||
        clearBelow > 100 ||
        alertMinutes < 1 ||
        alertMinutes > 30 ||
        clearMinutes < 1 ||
        clearMinutes > 30) {
      throw ArgumentError(
        'Use 0–100%, a recovery limit below the warning, and 1–30 minutes.',
      );
    }
    if (clearBelow >= warnAbove) {
      throw ArgumentError.value(
        clearBelow,
        'clearBelow',
        'The clear percentage must be lower than the alert percentage.',
      );
    }
  }
  final bool enabled, nativeCriticalEnabled;
  final double warnAbove, clearBelow;
  final int alertMinutes, clearMinutes;
  HealthAlertRule copyWith({
    bool? enabled,
    bool? nativeCriticalEnabled,
    double? warnAbove,
    double? clearBelow,
    int? alertMinutes,
    int? clearMinutes,
  }) => HealthAlertRule(
    enabled: enabled ?? this.enabled,
    nativeCriticalEnabled: nativeCriticalEnabled ?? this.nativeCriticalEnabled,
    warnAbove: warnAbove ?? this.warnAbove,
    clearBelow: clearBelow ?? this.clearBelow,
    alertMinutes: alertMinutes ?? this.alertMinutes,
    clearMinutes: clearMinutes ?? this.clearMinutes,
  );
  Map<String, Object> encode() => {
    'enabled': enabled,
    'nativeCriticalEnabled': nativeCriticalEnabled,
    'warnAbove': warnAbove,
    'clearBelow': clearBelow,
    'alertMinutes': alertMinutes,
    'clearMinutes': clearMinutes,
  };
  factory HealthAlertRule.decode(Map value) => HealthAlertRule(
    enabled: value['enabled'] as bool,
    nativeCriticalEnabled: value['nativeCriticalEnabled'] as bool,
    warnAbove: (value['warnAbove'] as num).toDouble(),
    clearBelow: (value['clearBelow'] as num).toDouble(),
    alertMinutes: value['alertMinutes'] as int,
    clearMinutes: value['clearMinutes'] as int,
  );
}

class HealthAlertSettings {
  HealthAlertSettings({
    this.enabled = true,
    this.profile = true,
    this.animateBell = true,
    this.showNotice = true,
    Map<HostMetric, HealthAlertRule>? rules,
  }) : rules = Map.unmodifiable(
         rules ??
             {
               HostMetric.memoryUsedPercent: HealthAlertRule(
                 enabled: true,
                 nativeCriticalEnabled: true,
                 warnAbove: 90,
                 clearBelow: 85,
                 alertMinutes: 2,
                 clearMinutes: 2,
               ),
               HostMetric.diskUsedPercent: HealthAlertRule(
                 enabled: true,
                 nativeCriticalEnabled: true,
                 warnAbove: 90,
                 clearBelow: 85,
                 alertMinutes: 2,
                 clearMinutes: 2,
               ),
               HostMetric.cpuPercent: HealthAlertRule(
                 enabled: false,
                 warnAbove: 95,
                 clearBelow: 80,
                 alertMinutes: 3,
                 clearMinutes: 3,
               ),
             },
       ) {
    if (this.rules.length != 3 ||
        !hostAlertMetrics.every(this.rules.containsKey)) {
      throw ArgumentError('RAM, disk and CPU rules are required.');
    }
  }
  final bool enabled, profile, animateBell, showNotice;
  final Map<HostMetric, HealthAlertRule> rules;
  HealthAlertSettings copyWith({
    bool? enabled,
    bool? profile,
    bool? animateBell,
    bool? showNotice,
    Map<HostMetric, HealthAlertRule>? rules,
  }) => HealthAlertSettings(
    enabled: enabled ?? this.enabled,
    profile: profile ?? this.profile,
    animateBell: animateBell ?? this.animateBell,
    showNotice: showNotice ?? this.showNotice,
    rules: rules ?? this.rules,
  );
  Map<String, Object> encode() => {
    'enabled': enabled,
    'profile': profile,
    'animateBell': animateBell,
    'showNotice': showNotice,
    'rules': {for (final e in rules.entries) e.key.name: e.value.encode()},
  };
  factory HealthAlertSettings.decode(Map value) => HealthAlertSettings(
    enabled: value['enabled'] as bool,
    profile: value['profile'] as bool,
    animateBell: value['animateBell'] as bool,
    showNotice: value['showNotice'] as bool,
    rules: {
      for (final metric in hostAlertMetrics)
        metric: HealthAlertRule.decode(
          (value['rules'] as Map)[metric.name] as Map,
        ),
    },
  );
}

const hostAlertMetrics = [
  HostMetric.memoryUsedPercent,
  HostMetric.diskUsedPercent,
  HostMetric.cpuPercent,
];
