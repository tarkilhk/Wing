import 'package:flutter/material.dart';

import '../../models/health_alert.dart';
import '../../presentation/health_alert_presentation.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/health_alerts/health_alert_dialog.dart';
import '../../widgets/health_alerts/health_alerts_scope.dart';
import '../health_alert_settings_screen.dart';
import 'admin_widgets.dart';

class AdminHealthAlerts extends StatelessWidget {
  const AdminHealthAlerts({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = HealthAlertsScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Alerts',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              StudioButtonPress(
                child: IconButton(
                  tooltip: 'Alert settings',
                  icon: const Icon(Icons.tune),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => HealthAlertSettingsScreen(
                        session: scope.alerts.settings,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: scope.alerts,
            builder: (context, _) {
              final groups = scope.alerts.groups;
              final history = scope.alerts.resolvedConnectorTests;
              final now = scope.alerts.now;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdminGroup(
                    children: [
                      if (groups.isEmpty)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                          ),
                          leading: Icon(
                            Icons.check_circle_outline,
                            color: WingTokens.of(context).success,
                            size: 22,
                          ),
                          title: const Text('No current alerts'),
                        ),
                      for (final group in groups)
                        _alertRow(context, scope, group, now),
                    ],
                  ),
                  if (history.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                      title: const Text('Resolved connector tests'),
                      children: [
                        for (final test in history)
                          if (test.connectorFinding case ConnectorTestFinding(
                            :final target,
                          ))
                            AdminRow(
                              title: '${target.name} passed a retest',
                              subtitle:
                                  '${healthAlertScopeLabel(test)}\n'
                                  'Failed ${MaterialLocalizations.of(context).formatMediumDate(test.observedAt.toLocal())} '
                                  'at ${TimeOfDay.fromDateTime(test.observedAt.toLocal()).format(context)}',
                              icon: Icons.check_circle_outline,
                              iconColor: WingTokens.of(context).success,
                              onTap: () => scope.openAlert(test),
                            ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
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
