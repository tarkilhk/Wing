import 'package:flutter/material.dart';

import '../models/host_thresholds.dart';
import '../models/health_alert.dart';
import '../widgets/studio_error.dart';

StudioErrorSeverity healthAlertErrorSeverity(HealthAlert alert) =>
    alert.severity == HealthAlertSeverity.critical || !alert.scope.monitored
    ? StudioErrorSeverity.error
    : StudioErrorSeverity.noResult;

String healthAlertScopeLabel(HealthAlert alert) => [
  if (alert.scope == HealthAlertScope.host) 'Host',
  if (alert.scope == HealthAlertScope.profile) 'Profile',
  if (alert.scope == HealthAlertScope.connection) 'Connection',
  alert.connectionLabel,
  ?alert.profileName,
].join(' · ');

String? healthAlertSilencedLabel(
  BuildContext context,
  HealthAlertGroup group,
  DateTime now,
) {
  if (group.remindsAt(now)) return null;
  if (group.acknowledged) return 'Acknowledged';
  final until = TimeOfDay.fromDateTime(group.snoozedUntil(now)!.toLocal());
  return 'Snoozed until ${until.format(context)}';
}

String healthAlertActionLabel(HealthAlert alert) => switch (alert.destination) {
  'Connection details' => 'Open connection details',
  'MCP connectors' =>
    alert.connectorNames.length == 1
        ? 'Open connector ${alert.connectorNames.single}'
        : 'Open MCP connectors',
  'Access and connectors' => 'Open profile access',
  'Models and reasoning' => 'Open models and reasoning',
  'Skills and tools' => 'Open skills and tools',
  'Scheduled tasks' => 'Open scheduled tasks',
  _ => 'Open Hermes health',
};

({String headline, String? detail, String? nextStep, String timeLabel})
healthAlertCopy(HealthAlert alert) {
  final names = alert.connectorNames;
  if (names.isEmpty) {
    return (
      headline: alert.title,
      detail: alert.detail,
      nextStep: null,
      timeLabel: alert.lastKnown ? 'Last known' : 'Observed',
    );
  }
  if (alert.title != HealthAlert.connectorRuntimeTitle) {
    return (
      headline: '${names.single}’s last connection test failed',
      detail: null,
      nextStep: 'Open the connector to retest.',
      timeLabel: 'Last tested',
    );
  }

  final name = names.single;
  final problem = alert.connectorRuntimeProblem;
  final headline = switch ((problem?.needsSignIn, alert.lastKnown)) {
    (true, false) => '$name needs sign-in',
    (true, true) => '$name reported a sign-in problem',
    (false, _) => '$name couldn’t connect',
    (null, _) => 'Check $name’s connection',
  };

  return (
    headline: headline,
    detail: null,
    nextStep: switch ((problem, alert.lastKnown)) {
      ((needsSignIn: true, canSignIn: true), false) =>
        'Open the connector and choose Sign in.',
      ((needsSignIn: true, canSignIn: false), false) =>
        'Open the connector to review its sign-in options.',
      ((needsSignIn: false, canSignIn: _), false) =>
        'Open the connector to test it.',
      _ => 'Open the connector to check its current status.',
    },
    timeLabel: alert.lastKnown ? 'Last reported' : 'Observed',
  );
}

String healthAlertObservedLabel(BuildContext context, HealthAlert alert) {
  final observed = alert.observedAt.toLocal();
  final time = TimeOfDay.fromDateTime(observed).format(context);
  final date = DateUtils.isSameDay(observed, DateTime.now())
      ? ''
      : '${MaterialLocalizations.of(context).formatMediumDate(observed)} · ';
  return '${healthAlertCopy(alert).timeLabel} $date$time';
}

String healthAlertSecondaryHeadline(HealthAlert alert) {
  if (alert.title == HealthAlert.connectorTestTitle) {
    return 'Connection test failed';
  }
  if (alert.connectorRuntimeProblem case final runtime?) {
    return switch ((runtime.needsSignIn, alert.lastKnown)) {
      (true, true) => 'Sign-in was required',
      (true, false) => 'Needs sign-in',
      (false, _) => 'Connector couldn’t connect',
    };
  }
  return healthAlertCopy(alert).headline;
}

String? healthAlertTriggerSummary(HealthAlert alert) {
  final trigger = alert.trigger;
  if (trigger == null) return null;
  final value = trigger.usedPercent;
  final usage = value == null
      ? 'Usage unavailable'
      : '${healthAlertPercentage(value)}% used';
  return trigger.criticalPressure
      ? '$usage · critical pressure reported'
      : '$usage · above ${healthAlertPercentage(trigger.warningAbovePercent)}% for ${trigger.alertMinutes} min';
}

String healthAlertMetricLabel(HostMetric metric) => switch (metric) {
  HostMetric.memoryUsedPercent => 'Memory usage',
  HostMetric.diskUsedPercent => 'Disk usage',
  _ => 'CPU usage',
};

String healthAlertRuleSummary(HostMetric metric, HealthAlertRule rule) {
  if (!rule.enabled) {
    return rule.nativeCriticalEnabled
        ? 'Native critical alerts only'
        : 'Not watched';
  }
  final warning =
      'Above ${healthAlertPercentage(rule.warnAbove)}% for ${rule.alertMinutes} min';
  return healthAlertNativeCriticalLabel(metric) == null
      ? warning
      : '$warning · native critical ${rule.nativeCriticalEnabled ? 'on' : 'off'}';
}

String? healthAlertNativeCriticalLabel(HostMetric metric) => switch (metric) {
  HostMetric.memoryUsedPercent ||
  HostMetric.diskUsedPercent => 'Native Hermes critical pressure alert',
  _ => null,
};

String healthAlertNativeCriticalDetail(HostMetric metric) => switch (metric) {
  HostMetric.memoryUsedPercent =>
    'Below 5% available RAM or 64 MiB free. Alerts immediately.',
  HostMetric.diskUsedPercent =>
    'Below 256 MiB free, or at least 95% used with under 1 GiB free. Alerts immediately.',
  _ => throw ArgumentError.value(metric, 'metric', 'No native pressure signal'),
};

/// Preserve editable precision while omitting the redundant decimal for integers.
String healthAlertPercentage(double value) => value == value.truncateToDouble()
    ? value.toInt().toString()
    : value.toString();
