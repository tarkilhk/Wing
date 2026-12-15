import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import '../../models/app_connections.dart';
import '../../models/health_finding.dart';
import '../../models/profile_session_key.dart';
import '../../services/administration_health.dart';
import '../../services/administration_logs_session.dart';
import '../../services/administration_repository.dart';
import '../../services/host_resources_session.dart';
import '../../services/operator_tools_session.dart';
import '../../services/profile_diagnostics_controller.dart';
import '../../services/profile_workspace_controller.dart';
import '../../services/server_connection_status.dart';
import '../../theme/wing_theme.dart';
import '../../theme/wing_window_class.dart';
import '../../widgets/adaptive_inspector_pane.dart';
import '../../widgets/health_alerts/health_alerts_scope.dart';
import '../../widgets/profile_diagnostics_panel.dart';
import '../../widgets/studio_error.dart';
import 'admin_connector_routes.dart';
import 'admin_health_alerts.dart';
import 'admin_health_section.dart';
import 'admin_host_health.dart';
import 'admin_logs_page.dart';
import 'admin_runtime_health.dart';
import 'admin_widgets.dart';

Color administrationHealthColor(
  BuildContext context,
  AdministrationHealthStatus status,
) {
  final tokens = WingTokens.of(context);
  return switch (status) {
    AdministrationHealthStatus.healthy => tokens.success,
    AdministrationHealthStatus.warning => tokens.warning,
    AdministrationHealthStatus.failure => tokens.danger,
    AdministrationHealthStatus.unknown => Theme.of(context).colorScheme.outline,
  };
}

StudioErrorSeverity? _findingSeverity(AdministrationHealthFinding finding) {
  if (finding.readFailed ||
      finding.status == AdministrationHealthStatus.failure) {
    return StudioErrorSeverity.error;
  }
  return finding.status == AdministrationHealthStatus.warning
      ? StudioErrorSeverity.noResult
      : null;
}

class AdminHealthContent extends StatefulWidget {
  final AdministrationHealth health;
  final HostResourcesSession hostResources;
  final HealthOperatorToolsSession? operatorTools;
  final String? persistenceError;
  final ProfileAdministration? profile;
  final ProfileDiagnosticsController? Function() accessChecks;
  final VoidCallback? onConnections;
  final Future<void> Function() onRefresh;
  final Future<void> Function()? onCheckProfile;
  final Future<void> Function(
    Future<void> Function(ProfileAdministration profile) openEditor,
  )?
  onReviewAccess;
  final bool checkingProfile;
  final DateTime? profileCheckedAt;
  final Future<void> Function(String destination) onOpenDestination;
  final ProfileWorkspaceController? chatController;
  final Future<void> Function(ProfileSessionKey)? onOpenSession;
  const AdminHealthContent({
    super.key,
    required this.health,
    required this.hostResources,
    this.operatorTools,
    this.persistenceError,
    required this.profile,
    required this.onRefresh,
    required this.onOpenDestination,
    this.onCheckProfile,
    this.checkingProfile = false,
    this.profileCheckedAt,
    required this.accessChecks,
    required this.onReviewAccess,
    this.onConnections,
    this.chatController,
    this.onOpenSession,
  });

  @override
  State<AdminHealthContent> createState() => _AdminHealthContentState();
}

class _AdminHealthContentState extends State<AdminHealthContent> {
  bool _inspectorOpen = true;
  Future<void>? _wideRefresh;
  Future<void>? _inspectorHostRefresh;

  AdministrationHealth get health => widget.health;
  HostResourcesSession get hostResources => widget.hostResources;
  HealthOperatorToolsSession? get operatorTools => widget.operatorTools;
  String? get persistenceError => widget.persistenceError;
  ProfileAdministration? get profile => widget.profile;
  ProfileDiagnosticsController? Function() get accessChecks =>
      widget.accessChecks;
  VoidCallback? get onConnections => widget.onConnections;
  Future<void> Function() get onRefresh => widget.onRefresh;
  Future<void> Function()? get onCheckProfile => widget.onCheckProfile;
  Future<void> Function(
    Future<void> Function(ProfileAdministration profile) openEditor,
  )?
  get onReviewAccess => widget.onReviewAccess;
  bool get checkingProfile => widget.checkingProfile;
  DateTime? get profileCheckedAt => widget.profileCheckedAt;
  Future<void> Function(String destination) get onOpenDestination =>
      widget.onOpenDestination;
  ProfileWorkspaceController? get chatController => widget.chatController;
  Future<void> Function(ProfileSessionKey)? get onOpenSession =>
      widget.onOpenSession;

  @override
  void didUpdateWidget(AdminHealthContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.hostResources, widget.hostResources)) {
      _inspectorHostRefresh = null;
    }
    if (!identical(oldWidget.health, widget.health)) {
      _wideRefresh = null;
    }
  }

  void _toggleInspector() {
    setState(() => _inspectorOpen = !_inspectorOpen);
  }

  Future<void> _runWideRefresh() async {
    if (_wideRefresh != null) return;
    final pending = onRefresh();
    setState(() {
      _wideRefresh = pending;
    });
    try {
      await pending;
    } finally {
      if (mounted && identical(_wideRefresh, pending)) {
        setState(() => _wideRefresh = null);
      }
    }
  }

  Future<void> _runInspectorHostRefresh() async {
    if (_inspectorHostRefresh != null) return;
    final pending = hostResources.refresh();
    setState(() {
      _inspectorHostRefresh = pending;
    });
    try {
      await pending;
    } finally {
      if (mounted && identical(_inspectorHostRefresh, pending)) {
        setState(() => _inspectorHostRefresh = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final findings = health.profileFindings;
    final mainScrollBody = StudioRefresh(
      available: true,
      label: 'Refreshing health',
      onRefresh: onRefresh,
      child: SingleChildScrollView(
        key: const PageStorageKey('administration-health-findings'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (persistenceError case final message?)
              AdminNotice.error(message),
            const AdminHealthAlerts(),
            AdminHostHealth(
              resources: hostResources,
              operatorTools: operatorTools,
            ),
            const SizedBox(height: 16),
            AdminRuntimeHealth(
              health: health,
              operatorTools: operatorTools,
              chatController: chatController,
              onOpenSession: onOpenSession,
            ),
            const SizedBox(height: 16),
            StudioPageLoading(
              active: checkingProfile,
              label: 'Checking profile health',
              child: AdminHealthSectionHeading(
                title: 'Profile',
                checkedAt: profileCheckedAt,
                checking: checkingProfile,
                incomplete: health.profileCheckIncomplete,
                refresh: StudioRefreshMorphButton(
                  tooltip: 'Refresh profile status',
                  onPressed: profile == null || checkingProfile
                      ? null
                      : onCheckProfile,
                ),
              ),
            ),
            if (profile == null)
              const AdminNotice('Select an available profile to view its health.')
            else ...[
              AdminGroup(
                children: [
                  if (accessChecks() case final checks?
                      when onReviewAccess != null)
                    ProfileModelAccessRow(
                      controller: checks,
                      modelObservation: health.modelAccess,
                      refreshing: health.modelAccess.loading,
                      onRetry: () => onCheckProfile?.call(),
                      onManageConnections: onConnections,
                      onFixAccess: () => _fixAccess(context),
                    )
                  else
                    const AdminNotice(
                      'Model access is unavailable for this profile.',
                    ),
                  _configuration(context),
                  for (final (title, source, icon) in [
                    ('Tool setup', 'Tool setup', Icons.handyman_outlined),
                    (
                      'Connectors',
                      'Connector settings',
                      Icons.extension_outlined,
                    ),
                    ('Scheduled tasks', 'Scheduled tasks', Icons.schedule),
                  ])
                    _row(
                      context,
                      title,
                      findings.where((f) => f.title == source).firstOrNull,
                      icon,
                      () => _detail(context, title, source),
                    ),
                ],
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: StudioButtonPress(
                  child: IconButton(
                    tooltip: 'What’s checked?',
                    onPressed: () => showHealthCheckExplanation(context),
                    icon: const Icon(Icons.info_outline, size: 18),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final windowLayout = WingWindowLayout.of(context);
    if (!windowLayout.supportsInspector) {
      return mainScrollBody;
    }

    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final scopeText = profile == null
        ? health.server.connectionLabel
        : '${health.server.connectionLabel} / ${profile!.name}';

    return AdaptiveInspectorShortcutScope(
      onToggle: _toggleInspector,
      child: Focus(
        autofocus: true,
        child: Row(
          key: const ValueKey('health-wide-layout'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    key: const ValueKey('health-wide-header'),
                    padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      border: Border(
                        bottom: BorderSide(
                          color: tokens.border.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            scopeText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: tokens.onSurface,
                            ),
                          ),
                        ),
                        StudioPageLoading(
                          active: _wideRefresh != null,
                          label: 'Refreshing health',
                          child: StudioRefreshMorphButton(
                            key: const ValueKey('health-wide-refresh'),
                            tooltip: 'Refresh health',
                            iconSize: 20,
                            onPressed: _wideRefresh != null
                                ? null
                                : () => unawaited(_runWideRefresh()),
                          ),
                        ),
                        AdaptiveInspectorToggleButton(
                          open: _inspectorOpen,
                          onToggle: _toggleInspector,
                          tooltip: _inspectorOpen
                              ? 'Hide telemetry inspector'
                              : 'Show telemetry inspector',
                        ),
                      ],
                    ),
                  ),
                  Expanded(child: mainScrollBody),
                ],
              ),
            ),
            if (_inspectorOpen)
              AdaptiveInspectorPane(
                key: const ValueKey('health-right-inspector'),
                title: 'Telemetry & recovery',
                width: windowLayout.inspectorPaneWidth,
                onClose: _toggleInspector,
                child: StudioPageLoading(
                  active: _inspectorHostRefresh != null,
                  label: 'Refreshing host resources',
                  child: _HealthTelemetryInspector(
                    health: health,
                    hostResources: hostResources,
                    operatorTools: operatorTools,
                    onRefreshHost: _inspectorHostRefresh != null
                        ? null
                        : _runInspectorHostRefresh,
                    onConnections: onConnections,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _configuration(BuildContext context) {
    final issues = health.configurationIssues;
    final error = health.configurationReadError;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Configuration',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: WingSpacing.xs),
          if (health.configurationRefresh(profile?.name) != null ||
              (checkingProfile && issues == null && error == null))
            Semantics(
              liveRegion: true,
              child: Text(
                'Checking configuration…',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else if (error != null)
            StudioError(
              'Could not check configuration',
              detail: error,
              framed: false,
            )
          else if (issues == null || issues.isEmpty)
            Text(
              issues == null
                  ? 'Not checked yet'
                  : 'No configuration issues reported',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          for (final issue
              in issues ?? const <AdministrationConfigurationIssue>[])
            Padding(
              padding: const EdgeInsets.only(top: WingSpacing.xs),
              child: Semantics(
                label: switch (issue.severity) {
                  AdministrationConfigurationSeverity.warning => 'Warning',
                  AdministrationConfigurationSeverity.error => 'Error',
                },
                child: StudioError(
                  issue.message,
                  detail: issue.hint.isEmpty ? null : issue.hint,
                  framed: false,
                  announce: false,
                  severity: switch (issue.severity) {
                    AdministrationConfigurationSeverity.warning =>
                      StudioErrorSeverity.noResult,
                    AdministrationConfigurationSeverity.error =>
                      StudioErrorSeverity.error,
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String title,
    AdministrationHealthFinding? finding,
    IconData icon,
    VoidCallback onTap,
  ) {
    final severity = finding == null ? null : _findingSeverity(finding);
    final healthy = finding?.status == AdministrationHealthStatus.healthy;
    final tile = StudioButtonPress(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        minTileHeight: 64,
        minVerticalPadding: severity == null ? 8 : 12,
        leading: severity != null
            ? null
            : Icon(
                icon,
                color: finding == null
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : administrationHealthColor(context, finding.status),
                size: 22,
              ),
        title: severity != null
            ? StudioError(
                title,
                detail: finding!.detail,
                framed: false,
                severity: severity,
              )
            : Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: severity != null
            ? null
            : Text(
                finding?.detail ?? 'Not checked',
                style: Theme.of(context).textTheme.bodySmall,
              ),
        trailing: healthy ? null : const Icon(Icons.chevron_right, size: 20),
        onTap: healthy ? null : onTap,
      ),
    );
    return severity == null
        ? tile
        : StudioErrorFrame(severity: severity, child: tile);
  }

  Widget _observation(
    BuildContext context,
    AdministrationHealthFinding finding,
  ) {
    final severity = _findingSeverity(finding);
    return Padding(
      padding: severity == null ? const EdgeInsets.all(16) : EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (severity != null)
            StudioError(finding.detail, severity: severity)
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  switch (finding.status) {
                    AdministrationHealthStatus.healthy => Icons.info_outline,
                    AdministrationHealthStatus.unknown => Icons.help_outline,
                    _ => Icons.error_outline,
                  },
                  color: administrationHealthColor(context, finding.status),
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    finding.detail,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          if (finding.checkedAt case final at?) ...[
            const SizedBox(height: 8),
            Text(
              'Checked ${TimeOfDay.fromDateTime(at).format(context)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _detail(BuildContext context, String title, String source) =>
      adminPushProfile(
        context,
        profile!,
        (context, profile) => ListenableBuilder(
          listenable: health,
          builder: (context, _) {
            final finding = health.profileName == profile.name
                ? health.profileFindings
                      .where((f) => f.title == source)
                      .firstOrNull
                : null;
            return AdminPage(
              title: title,
              scope: profile.label,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (finding case final finding?)
                    if (_findingSeverity(finding) == null)
                      AdminGroup(children: [_observation(context, finding)])
                    else
                      _observation(context, finding)
                  else
                    const AdminNotice(
                      'Not checked. Return to Health and check this profile.',
                    ),
                  const SizedBox(height: 16),
                  if (finding?.destination case final destination?)
                    AdminGroup(
                      children: [
                        AdminRow(
                          title: switch (title) {
                            'Tool setup' => 'Skills and tools',
                            'Connectors' => 'Manage connectors',
                            _ => 'Manage scheduled tasks',
                          },
                          subtitle: 'Review configuration',
                          icon: Icons.tune,
                          onTap: () => title == 'Connectors'
                              ? adminPushProfile(
                                  context,
                                  profile,
                                  (context, profile) =>
                                      profileConnectorsPage(profile),
                                )
                              : onOpenDestination(destination),
                        ),
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      );

  Future<void> _fixAccess(BuildContext context) =>
      onReviewAccess!((profile) async {
        await adminPushProfile(
          context,
          profile,
          (context, profile) => profileConnectionsPage(
            profile,
            initialFilter: AppConnectionsFilter.providers,
          ),
        );
      });
}

class _HealthTelemetryInspector extends StatelessWidget {
  const _HealthTelemetryInspector({
    required this.health,
    required this.hostResources,
    required this.operatorTools,
    required this.onRefreshHost,
    required this.onConnections,
  });

  final AdministrationHealth health;
  final HostResourcesSession hostResources;
  final HealthOperatorToolsSession? operatorTools;
  final Future<void> Function()? onRefreshHost;
  final VoidCallback? onConnections;

  Future<void> _copySummary(
    BuildContext context, {
    required String connectionLabel,
    required String gatewayLabel,
    required int alertCount,
    required String diagnosticsSummary,
  }) async {
    final stats = hostResources.state.stats.value;
    final lines = <String>[
      'Server: ${health.server.connectionLabel}',
      'Connection: $connectionLabel',
      'Gateway: $gatewayLabel',
      'Active alerts: $alertCount',
      'Diagnostics: $diagnosticsSummary',
      if (stats?.cpuPercent case final cpu?) 'CPU: ${cpu.round()}%',
      if (stats?.memory case final mem?) 'Memory: ${mem.usedPercent.round()}%',
      if (stats?.disk case final disk?) 'Disk: ${disk.usedPercent.round()}%',
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Health summary copied')));
  }

  Future<void> _confirmAndRestartGateway(
    BuildContext context,
    HealthOperatorToolsSession tools,
  ) async {
    final confirmed = await adminConfirm(
      context,
      'Restart Hermes gateway',
      'Restart the Hermes gateway on ${tools.scopeLabel}? Active work may finish draining before the restart completes.',
      action: 'Restart Hermes gateway',
      actionIcon: Icons.restart_alt,
      destructive: false,
    );
    if (!context.mounted || !confirmed) return;
    await tools.restartGateway();
  }

  String _diagnosticsSummary() {
    if (health.serverChecking) return 'Running…';
    final observations = health.diagnostics;
    if (observations.isEmpty) return 'Not run';
    var issues = 0;
    var failed = 0;
    for (final obs in observations.values) {
      if (obs.diagnosis?.hasIssues == true ||
          obs.audit?.hasVulnerabilities == true) {
        issues++;
      }
      if (obs.failed == true) {
        failed++;
      }
    }
    if (failed > 0) {
      return '$failed ${failed == 1 ? 'check' : 'checks'} failed';
    }
    if (issues > 0) {
      return '$issues ${issues == 1 ? 'check' : 'checks'} with findings';
    }
    return '${observations.length} ${observations.length == 1 ? 'check' : 'checks'} ok';
  }

  Color _connectionColor(WingTokens tokens, ServerConnectionStatus? status) {
    if (status == null) return tokens.success;
    return switch (status.phase) {
      ServerConnectionPhase.connected => tokens.success,
      ServerConnectionPhase.limited ||
      ServerConnectionPhase.reconnecting => tokens.warning,
      ServerConnectionPhase.disconnected => tokens.danger,
      ServerConnectionPhase.unchecked => tokens.muted,
    };
  }

  @override
  Widget build(BuildContext context) {
    final alertsScope = HealthAlertsScope.maybeOf(context);
    final listenables = <Listenable>[
      hostResources,
      health,
      ?operatorTools,
      ?health.connectionStatus,
      ?alertsScope?.alerts,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final tokens = WingTokens.of(context);
        final hostState = hostResources.state;
        final stats = hostState.stats.value;
        final connectionStatus = health.connectionStatus;
        final connectionLabel = connectionStatus?.description ?? 'Connected';
        final gateway = operatorTools?.gateway;
        final gatewayLabel = gateway != null
            ? gateway.displayState
            : operatorTools?.loadingGateway == true
            ? 'Checking…'
            : '—';
        final alertCount = alertsScope?.alerts.groups.length ?? 0;
        final diagnosticsSummary = _diagnosticsSummary();
        final findings = health.profileFindings;
        final modelFinding = findings
            .where((f) => f.title == 'Model selection')
            .firstOrNull;
        final connectorFinding = findings
            .where((f) => f.title == 'Connector settings')
            .firstOrNull;

        final cpuSubtitle = stats?.logicalCpus == null
            ? null
            : '${stats!.logicalCpus} cores';
        final memSubtitle = stats?.memory == null
            ? null
            : _inspectorCapacity(
                stats!.memory!.usedBytes,
                stats.memory!.totalBytes,
              );
        final diskSubtitle = stats?.disk == null
            ? null
            : _inspectorCapacity(
                stats!.disk!.usedBytes,
                stats.disk!.totalBytes,
              );

        return SingleChildScrollView(
          key: const ValueKey('health-right-inspector-scroll'),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AdaptiveInspectorSection(
                title: 'Host telemetry',
                trailing: StudioRefreshMorphButton(
                  key: const ValueKey('health-inspector-refresh-host'),
                  tooltip: 'Refresh host telemetry',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: hostState.refreshing || onRefreshHost == null
                      ? null
                      : () => unawaited(onRefreshHost!()),
                ),
                child: AdaptiveInspectorCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AdaptiveInspectorMeter(
                        label: 'CPU',
                        percent: stats?.cpuPercent,
                        subtitle: cpuSubtitle,
                      ),
                      AdaptiveInspectorMeter(
                        label: 'Memory',
                        percent: stats?.memory?.usedPercent,
                        subtitle: memSubtitle,
                      ),
                      AdaptiveInspectorMeter(
                        label: 'Disk',
                        percent: stats?.disk?.usedPercent,
                        subtitle: diskSubtitle,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: WingSpacing.md),
              AdaptiveInspectorSection(
                title: 'Runtime & transport',
                child: AdaptiveInspectorCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AdaptiveInspectorKeyValue(
                        label: 'Status',
                        value: connectionLabel,
                        valueColor: _connectionColor(tokens, connectionStatus),
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Gateway',
                        value: gatewayLabel,
                        valueColor: gateway == null
                            ? tokens.muted
                            : gateway.isDraining || gateway.busy
                            ? tokens.warning
                            : gateway.running
                            ? tokens.success
                            : tokens.muted,
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Alerts',
                        value: '$alertCount',
                        valueColor: alertCount > 0
                            ? tokens.danger
                            : tokens.success,
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Checks',
                        value: diagnosticsSummary,
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Model',
                        value: modelFinding?.detail ?? 'Not checked',
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Connectors',
                        value: connectorFinding?.detail ?? 'Not checked',
                        showDivider: false,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: WingSpacing.md),
              AdaptiveInspectorSection(
                title: 'Recovery shortcuts',
                child: AdaptiveInspectorCard(
                  padding: const EdgeInsets.all(6),
                  child: Wrap(
                    spacing: WingSpacing.xs,
                    runSpacing: WingSpacing.xs,
                    children: [
                      _HealthInspectorAction(
                        key: const ValueKey('health-inspector-run-diagnostics'),
                        tooltip: 'Run all diagnostics',
                        icon: Icons.medical_services_outlined,
                        onPressed: health.canRunAllDiagnostics
                            ? () => unawaited(health.runAllDiagnostics())
                            : null,
                      ),
                      _HealthInspectorAction(
                        key: const ValueKey('health-inspector-open-logs'),
                        tooltip: 'View server logs',
                        icon: Icons.subject,
                        onPressed: () {
                          final server = health.server;
                          adminPush(
                            context,
                            (_) => AdminLogsPage(
                              createSession: () =>
                                  AdministrationLogsSession(server),
                            ),
                          );
                        },
                      ),
                      _HealthInspectorAction(
                        key: const ValueKey('health-inspector-copy-summary'),
                        tooltip: 'Copy health summary',
                        icon: Icons.copy_outlined,
                        onPressed: () => unawaited(
                          _copySummary(
                            context,
                            connectionLabel: connectionLabel,
                            gatewayLabel: gatewayLabel,
                            alertCount: alertCount,
                            diagnosticsSummary: diagnosticsSummary,
                          ),
                        ),
                      ),
                      if (onConnections != null)
                        _HealthInspectorAction(
                          key: const ValueKey('health-inspector-connections'),
                          tooltip: 'Manage connections',
                          icon: Icons.hub_outlined,
                          onPressed: onConnections,
                        ),
                      if (operatorTools case final tools?)
                        _HealthInspectorAction(
                          key: const ValueKey(
                            'health-inspector-restart-gateway',
                          ),
                          tooltip: 'Restart Hermes gateway',
                          icon: Icons.restart_alt,
                          busy:
                              tools.gatewayMutating &&
                              tools.activeGatewayAction ==
                                  GatewayAction.restart,
                          busyLabel: 'Restarting Hermes gateway',
                          onPressed: tools.gatewayMutating
                              ? null
                              : () => unawaited(
                                  _confirmAndRestartGateway(context, tools),
                                ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _HealthInspectorAction extends StatelessWidget {
  const _HealthInspectorAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.busy = false,
    this.busyLabel,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool busy;
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    final style = IconButton.styleFrom(
      minimumSize: const Size.square(48),
      fixedSize: const Size.square(48),
      shape: const RoundedRectangleBorder(borderRadius: WingRadius.control),
    );
    return StudioButtonPress(
      child: IconButton(
        tooltip: tooltip,
        style: style,
        onPressed: busy ? null : onPressed,
        icon: busy
            ? SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
                  semanticsLabel: busyLabel ?? tooltip,
                ),
              )
            : Icon(icon, size: 20),
      ),
    );
  }
}

String _inspectorCapacity(int usedBytes, int totalBytes) =>
    '${(usedBytes / 1073741824).toStringAsFixed(1)} / '
    '${(totalBytes / 1073741824).toStringAsFixed(1)} GiB';
