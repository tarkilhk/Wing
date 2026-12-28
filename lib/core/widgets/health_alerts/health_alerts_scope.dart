import 'package:flutter/widgets.dart';
import '../../models/health_alert.dart';
import '../../services/health_alerts_coordinator.dart';

/// Captured app dependencies available to every route, including nested viewers.
class HealthAlertsScope extends InheritedWidget {
  const HealthAlertsScope({
    super.key,
    required this.alerts,
    required this.openAlert,
    required super.child,
  });
  final HealthAlertsCoordinator alerts;
  final Future<void> Function(HealthAlert) openAlert;
  static HealthAlertsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HealthAlertsScope>();
  @override
  bool updateShouldNotify(HealthAlertsScope oldWidget) =>
      oldWidget.alerts != alerts || oldWidget.openAlert != openAlert;
}

/// Subscribes to the ambient [HealthAlertsCoordinator] and provides the
/// grouped count of alert cards that currently need attention (excluding
/// acknowledged and snoozed groups).
class HealthAlertsAttentionBuilder extends StatelessWidget {
  const HealthAlertsAttentionBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, int attentionCount) builder;

  @override
  Widget build(BuildContext context) {
    final alerts = HealthAlertsScope.maybeOf(context)?.alerts;
    if (alerts == null) return builder(context, 0);
    return ListenableBuilder(
      listenable: alerts,
      builder: (context, _) => builder(context, alerts.attentionGroups.length),
    );
  }
}
