import 'health_alert.dart';
import 'host_thresholds.dart';
import 'profile_connectors.dart';

/// Stateful hysteresis over independent fresh samples. No I/O, timers or UI.
/// Gaps over three times the applicable duration break progress. Collection
/// pauses retain progress; unknown readings retain incidents but reset progress.
class HealthAlertEvaluator {
  HealthAlertEvaluator({
    required this.connectionIdentity,
    required this.connectionLabel,
  });
  final String connectionIdentity, connectionLabel;
  final _alerts = <String, HealthAlert>{};
  final _periods = <String, _Period>{};
  int _occurrence = 0;
  List<HealthAlert> get records => List.unmodifiable(_alerts.values);
  List<HealthAlert> get alerts => List.unmodifiable(
    _alerts.values.where((alert) => alert.resolvedAt == null),
  );

  /// Restart from retained incidents, never from stale hysteresis progress.
  void restore(List<HealthAlert> incidents) {
    for (final alert in incidents) {
      _alerts[alert.id] = alert.copyWith(lastKnown: true);
      if (alert.occurrence > _occurrence) _occurrence = alert.occurrence;
    }
  }

  void resetPeriods() => _periods.clear();
  void pause() {
    for (final entry in _alerts.entries.toList()) {
      _alerts[entry.key] = entry.value.copyWith(lastKnown: true);
    }
  }

  void clearHostAlerts() {
    _alerts.removeWhere((_, alert) => alert.scope == HealthAlertScope.host);
    resetPeriods();
  }

  void remove(String key) {
    _alerts.remove(key);
    _periods.remove(key);
  }

  String hostKey(HostMetric metric) =>
      '$connectionIdentity:host:${metric.name}';

  void applyHostRule(HostMetric metric, HealthAlertRule rule) {
    final key = hostKey(metric);
    final alert = _alerts[key];
    if (!rule.enabled && !rule.nativeCriticalEnabled ||
        alert != null &&
            (alert.severity == HealthAlertSeverity.critical
                ? !rule.nativeCriticalEnabled
                : !rule.enabled)) {
      remove(key);
    }
  }

  void restartHostWarning(HostMetric metric) {
    final key = hostKey(metric);
    _periods.remove(key);
    if (_alerts[key]?.severity == HealthAlertSeverity.warning) {
      _alerts.remove(key);
    }
  }

  void host({
    required HostMetric metric,
    required HealthAlertRule rule,
    required DateTime now,
    DateTime? sampledAt,
    double? value,
    bool critical = false,
    bool pressureKnown = true,
  }) {
    final key = hostKey(metric);
    applyHostRule(metric, rule);
    if (!rule.enabled && !rule.nativeCriticalEnabled) {
      return;
    }
    if (sampledAt == null || value == null && !critical) {
      unknown(key);
      return;
    }
    final existing = _alerts[key];
    final trigger = HealthAlertTrigger(
      usedPercent: value,
      warningAbovePercent: rule.warnAbove,
      alertMinutes: rule.alertMinutes,
      criticalPressure: critical && rule.nativeCriticalEnabled,
    );
    final label = switch (metric) {
      HostMetric.memoryUsedPercent => 'Memory usage',
      HostMetric.diskUsedPercent => 'Disk usage',
      _ => 'CPU usage',
    };
    final detail =
        '${value == null ? 'Usage percentage unavailable' : '${value.toStringAsFixed(0)}% used'} · warning above ${rule.warnAbove}%'
        '\n${switch (metric) {
          HostMetric.memoryUsedPercent => 'Memory pressure can interrupt Hermes processes or cause an out-of-memory failure.',
          HostMetric.diskUsedPercent => 'Low free space can prevent Hermes from saving chats or writing files.',
          _ => 'Sustained CPU usage may slow replies and tools.',
        }}';
    if (critical && rule.nativeCriticalEnabled) {
      _periods.remove(key);
      _put(
        key,
        label == 'Memory usage'
            ? 'Critical memory pressure'
            : 'Critical disk pressure',
        detail,
        HealthAlertScope.host,
        HealthAlertSeverity.critical,
        sampledAt,
        trigger: trigger,
      );
      return;
    }
    if (!rule.enabled && existing == null) return;
    if (value == null) return;
    final clearing =
        existing != null &&
        value < rule.clearBelow &&
        (existing.severity != HealthAlertSeverity.critical || pressureKnown);
    final raising = rule.enabled && existing == null && value > rule.warnAbove;
    if (!clearing && !raising) {
      _periods.remove(key);
    } else {
      final old = _periods[key];
      final duration = Duration(
        minutes: clearing ? rule.clearMinutes : rule.alertMinutes,
      );
      if (old == null ||
          old.clearing != clearing ||
          sampledAt.isBefore(old.last) ||
          sampledAt.difference(old.last) > duration * 3) {
        _periods[key] = _Period(sampledAt, sampledAt, clearing);
      } else {
        old.last = sampledAt;
        if (sampledAt.difference(old.start) >= duration) {
          if (clearing) {
            remove(key);
            return;
          }
          _put(
            key,
            'High ${label.toLowerCase()}',
            detail,
            HealthAlertScope.host,
            HealthAlertSeverity.warning,
            sampledAt,
            trigger: trigger,
          );
          _periods.remove(key);
        }
      }
    }
    if (_alerts[key] case final alert?) {
      _alerts[key] = HealthAlert(
        id: key,
        connectionIdentity: connectionIdentity,
        connectionLabel: connectionLabel,
        scope: alert.scope,
        title: alert.title,
        detail: detail,
        severity: alert.severity,
        observedAt: sampledAt,
        occurrence: alert.occurrence,
        destination: alert.destination,
        trigger: alert.trigger,
        acknowledged: alert.acknowledged,
        snoozedUntil: alert.snoozedUntil,
        lastKnown:
            alert.severity == HealthAlertSeverity.critical && !pressureKnown,
      );
    }
  }

  void finding({
    required String key,
    required String title,
    required String detail,
    required HealthAlertScope scope,
    required DateTime? at,
    required bool? failed,
    required String? destination,
    HealthAlertSeverity severity = HealthAlertSeverity.warning,
    String? profileName,
    String? groupId,
  }) {
    if (failed == null || at == null) {
      unknown(key);
      return;
    }
    if (!failed) {
      remove(key);
      return;
    }
    _put(
      key,
      title,
      detail,
      scope,
      severity,
      at,
      profileName: profileName,
      destination: destination,
      groupId: groupId,
    );
  }

  /// Retire absent failure sources even when their profile is not selected or
  /// its last probe is stale. Membership never proves a surviving probe passed.
  void reconcileConnectors(String profile, ConnectorInventoryObservation data) {
    for (final alert in records) {
      final target = alert.connectorFinding?.target;
      if (target == null ||
          target.profileName != profile ||
          data.checkedAt.isBefore(alert.observedAt)) {
        continue;
      }
      final member = data.connectors[target.name];
      if (member?.enabled != true || member?.plugin != target.plugin) {
        remove(alert.id);
      }
    }
  }

  ConnectorAlertTarget _connectorTarget(
    String profile,
    ProfileConnector connector,
  ) => (
    connectionIdentity: connectionIdentity,
    profileName: profile,
    name: connector.name,
    plugin: connector.plugin,
  );

  void connectorTest(
    String profile,
    ConnectorTestObservation test, {
    required bool current,
    required bool lastKnown,
  }) {
    final finding = ConnectorTestFinding(
      _connectorTarget(profile, test.connector),
    );
    final key = finding.id;
    final previous = _alerts[key];
    final at = test.checkedAt;
    if (previous != null &&
        (at.isBefore(previous.observedAt) ||
            previous.resolvedAt?.isAfter(at) == true)) {
      return;
    }
    if (test.passed == null) {
      unknown(key);
    } else if (test.passed == true) {
      if (previous != null && previous.resolvedAt == null) {
        _alerts[key] = previous.resolveConnectorTest(at);
      }
    } else if (current || previous != null && previous.resolvedAt == null) {
      _putConnector(
        finding,
        'Connection test failed.',
        at,
        lastKnown: lastKnown,
      );
    }
  }

  /// Runtime-only recovery can retire runtime incidents, never failed probes.
  /// Missing/configured/connecting rows leave prior failures unconfirmed.
  void connectorRuntime(
    String profile,
    ConnectorRuntimeObservation? runtime,
    ConnectorInventoryObservation? inventory,
  ) {
    final previous = [
      for (final alert in alerts)
        if (alert.connectorFinding case ConnectorRuntimeFinding(
          :final target,
        ) when target.profileName == profile)
          (alert, target),
    ];
    if (runtime == null || inventory == null) {
      for (final (alert, _) in previous) {
        unknown(alert.id);
      }
      return;
    }
    for (final (alert, target) in previous) {
      if (runtime.receivedAt.isBefore(alert.observedAt)) continue;
      final connector = inventory.connectors[target.name];
      final row = connector?.plugin == target.plugin
          ? runtime.forConnector(connector)
          : null;
      if (row?.recovered == true) {
        remove(alert.id);
      } else if (row?.needsAttention != true) {
        unknown(alert.id);
      }
    }
    for (final issue
        in runtime.issuesFor(inventory.connectors.values).entries) {
      final connector = inventory.connectors[issue.key]!;
      final finding = ConnectorRuntimeFinding(
        _connectorTarget(profile, connector),
        needsSignIn: issue.value.needsAuth,
        canSignIn: connector.canSignIn,
      );
      final old = _alerts[finding.id];
      if (old != null && runtime.receivedAt.isBefore(old.observedAt)) continue;
      _putConnector(finding, issue.value.label, runtime.receivedAt);
    }
  }

  void unknown(String key) {
    _periods.remove(key);
    if (_alerts[key] case final alert?) {
      _alerts[key] = alert.copyWith(lastKnown: true);
    }
  }

  void _put(
    String key,
    String title,
    String detail,
    HealthAlertScope scope,
    HealthAlertSeverity severity,
    DateTime at, {
    String? profileName,
    HealthAlertTrigger? trigger,
    String? destination,
    String? groupId,
  }) {
    final old = _continuingOccurrence(key, severity);
    _alerts[key] = HealthAlert(
      id: key,
      connectionIdentity: connectionIdentity,
      connectionLabel: connectionLabel,
      scope: scope,
      title: title,
      detail: detail,
      severity: severity,
      observedAt: at,
      profileName: profileName,
      destination: destination,
      groupId: groupId,
      trigger: old == null ? trigger : old.trigger,
      occurrence: old?.occurrence ?? ++_occurrence,
      acknowledged: old?.acknowledged ?? false,
      snoozedUntil: old?.snoozedUntil,
    );
  }

  void _putConnector(
    ConnectorAlertFinding finding,
    String detail,
    DateTime at, {
    bool lastKnown = false,
  }) {
    final key = finding.id;
    // A newly reported sign-in requirement needs attention even if the
    // previous connection failure was silenced.
    final prior = _continuingOccurrence(key, HealthAlertSeverity.warning);
    final old = switch ((finding, prior?.connectorFinding)) {
      (
        ConnectorRuntimeFinding(needsSignIn: true),
        ConnectorRuntimeFinding(needsSignIn: false),
      ) =>
        null,
      _ => prior,
    };
    _alerts[key] = HealthAlert.connector(
      finding: finding,
      connectionLabel: connectionLabel,
      detail: detail,
      observedAt: at,
      occurrence: old?.occurrence ?? ++_occurrence,
      acknowledged: old?.acknowledged ?? false,
      snoozedUntil: old?.snoozedUntil,
      lastKnown: lastKnown,
    );
  }

  HealthAlert? _continuingOccurrence(String key, HealthAlertSeverity severity) {
    final old = _alerts[key];
    if (old == null ||
        old.resolvedAt != null ||
        severity.index > old.severity.index) {
      return null;
    }
    return old;
  }

  void applySilencing(HealthAlert choice) {
    if (_alerts[choice.id] case final alert?
        when alert.resolvedAt == null &&
            alert.occurrence == choice.occurrence) {
      _alerts[choice.id] = alert.copyWith(silencing: choice.silencing);
    }
  }
}

class _Period {
  _Period(this.start, this.last, this.clearing);
  final DateTime start;
  DateTime last;
  final bool clearing;
}
