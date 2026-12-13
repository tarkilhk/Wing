import 'package:flutter/material.dart';

import '../../models/health_alert.dart';
import '../../presentation/health_alert_presentation.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/health_alerts/health_alert_dialog.dart';
import '../../widgets/health_alerts/health_alerts_scope.dart';
import '../health_alert_settings_screen.dart';
import 'admin_widgets.dart';

class HealthAlertSettingsButton extends StatelessWidget {
  const HealthAlertSettingsButton({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = HealthAlertsScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return StudioButtonPress(
      child: IconButton(
        tooltip: 'Alert settings',
        icon: const Icon(Icons.tune),
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                HealthAlertSettingsScreen(session: scope.alerts.settings),
          ),
        ),
      ),
    );
  }
}

class AdminHealthAlerts extends StatelessWidget {
  const AdminHealthAlerts({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = HealthAlertsScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: scope.alerts,
      builder: (context, _) {
        final groups = scope.alerts.groups;
        if (groups.isEmpty) return const SizedBox.shrink();
        final now = scope.alerts.now;
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Alerts',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 8),
              AdminGroup(
                children: [
                  for (final group in groups)
                    _alertRow(context, scope, group, now),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _alertRow(
    BuildContext context,
    HealthAlertsScope scope,
    HealthAlertGroup group,
    DateTime now,
  ) {
    final alert = group.lead;
    final silenced = healthAlertSilencedLabel(context, group, now);
    final critical = alert.severity == HealthAlertSeverity.critical;
    final tokens = WingTokens.of(context);
    return AdminRow(
      key: ValueKey(group.id),
      title: healthAlertCopy(alert).headline,
      subtitle:
          '${silenced ?? (critical ? 'Critical' : 'Warning')} · ${healthAlertScopeLabel(alert)}',
      icon: switch (silenced) {
        null => Icons.warning_amber_rounded,
        _ when group.acknowledged => Icons.check_circle_outline,
        _ => Icons.snooze_outlined,
      },
      iconColor: silenced != null
          ? Theme.of(context).colorScheme.onSurfaceVariant
          : critical
          ? tokens.danger
          : tokens.warning,
      onTap: () => showHealthAlertDetails(context, scope, group),
    );
  }
}
