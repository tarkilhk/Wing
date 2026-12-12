import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../models/app_connections.dart';
import '../../models/messaging_platforms.dart';
import '../../services/app_connections_session.dart';
import '../../services/messaging_platforms_session.dart';
import '../../services/operator_tools_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_loading.dart';
import 'admin_messaging_platform_page.dart';
import 'admin_operator_panels.dart';
import 'admin_widgets.dart';
import 'connection_suggestions.dart';

/// App-centric view over model providers, hosted app accounts, MCP servers,
/// and messaging channels + DM pairing.
/// Delegates all sign-in, OAuth, and configuration flows to existing routes.
class AdminAppConnectionsPage extends StatefulWidget {
  const AdminAppConnectionsPage({
    super.key,
    required this.createSession,
    this.createPairingSession,
    this.onOpenProvider,
    this.onOpenHostedApp,
    this.onOpenDraft,
    this.onOpenMcpServer,
    this.onOpenMessagingPlatform,
    this.onOpenAllProviders,
    this.onOpenAllMcp,
    this.now = DateTime.now,
  });

  final AppConnectionsSession Function() createSession;
  final MessagingPairingSession Function()? createPairingSession;
  final Future<void> Function(BuildContext context, String providerId)?
  onOpenProvider;
  final Future<void> Function(BuildContext context, String connectorSlug)?
  onOpenHostedApp;
  final Future<void> Function(
    BuildContext context,
    String serverName,
    String? pluginName,
  )?
  onOpenMcpServer;
  final Future<void> Function(
    BuildContext context,
    MessagingPlatformsSession session,
    String platformId,
  )?
  onOpenMessagingPlatform;
  final Future<void> Function(BuildContext context)? onOpenAllProviders;
  final Future<void> Function(BuildContext context)? onOpenAllMcp;
  final DateTime Function() now;
  final ValueChanged<String>? onOpenDraft;

  @override
  State<AdminAppConnectionsPage> createState() =>
      _AdminAppConnectionsPageState();
}

class _AdminAppConnectionsPageState extends State<AdminAppConnectionsPage> {
  late final AppConnectionsSession _session = widget.createSession();
  MessagingPairingSession? _pairingSession;
  late final AppLifecycleListener _lifecycle;
  final _searchController = TextEditingController();
  late final ValueNotifier<DateTime> _clock = ValueNotifier(widget.now());
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _session.addListener(_syncCountdownTimer);
    _syncCountdownTimer();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          unawaited(_session.load());
        }
      },
    );
    unawaited(_session.load());
    _loadPairingIfVisible();
  }

  void _loadPairingIfVisible() {
    if (_session.state.filter != AppConnectionsFilter.messaging ||
        _pairingSession != null) {
      return;
    }
    _pairingSession = widget.createPairingSession?.call();
    unawaited(_pairingSession?.refresh());
  }

  @override
  void didUpdateWidget(AdminAppConnectionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.now, widget.now)) {
      _clock.value = widget.now();
      _syncCountdownTimer();
    }
  }

  void _syncCountdownTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (!mounted) return;
    final current = widget.now();
    _clock.value = current;
    DateTime? soonest;
    for (final item in _session.state.items) {
      final reset = item.quotaWindow?.resetsAt;
      if (reset == null || !reset.isAfter(current)) continue;
      if (soonest == null || reset.isBefore(soonest)) {
        soonest = reset;
      }
    }
    if (soonest == null) return;
    final remaining = soonest.difference(current);
    final Duration delay;
    if (remaining <= const Duration(seconds: 60)) {
      delay = const Duration(seconds: 1);
    } else {
      final untilFast = remaining - const Duration(seconds: 60);
      delay = untilFast < const Duration(minutes: 1)
          ? untilFast
          : const Duration(minutes: 1);
    }
    _countdownTimer = Timer(delay, () {
      if (!mounted) return;
      _syncCountdownTimer();
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _clock.dispose();
    _lifecycle.dispose();
    _session.removeListener(_syncCountdownTimer);
    _searchController.dispose();
    _pairingSession?.dispose();
    _session.dispose();
    super.dispose();
  }

  Future<void> _openMessagingPlatform(String platformId) async {
    final editor = _session.createMessagingEditor();
    try {
      final cb = widget.onOpenMessagingPlatform;
      if (cb != null) {
        await cb(context, editor, platformId);
      } else {
        await adminPush(
          context,
          (_) => AdminMessagingPlatformPage(
            session: editor,
            platformId: platformId,
          ),
        );
      }
    } finally {
      editor.dispose();
    }
    if (mounted) {
      await _session.refreshSource(AppConnectionKind.messaging);
    }
  }

  Future<void> _openItem(AppConnectionItem item) async {
    switch (item.kind) {
      case AppConnectionKind.provider:
        final cb = widget.onOpenProvider;
        if (cb == null) return;
        await cb(context, item.targetId);
      case AppConnectionKind.hostedApp:
        final cb = widget.onOpenHostedApp;
        if (cb == null) return;
        await cb(context, item.targetId);
      case AppConnectionKind.mcpServer:
        final cb = widget.onOpenMcpServer;
        if (cb == null) return;
        await cb(context, item.targetId, item.pluginName);
      case AppConnectionKind.messaging:
        await _openMessagingPlatform(item.targetId);
        return;
    }
    if (mounted) {
      await _session.refreshSource(item.kind);
    }
  }

  Future<void> _openRoute(
    AppConnectionKind kind,
    Future<void> Function(BuildContext)? callback,
  ) async {
    if (callback == null) return;
    await callback(context);
    if (mounted) {
      await _session.refreshSource(kind);
    }
  }

  bool _canOpen(AppConnectionItem item) => switch (item.kind) {
    AppConnectionKind.provider => widget.onOpenProvider != null,
    AppConnectionKind.hostedApp => widget.onOpenHostedApp != null,
    AppConnectionKind.mcpServer => widget.onOpenMcpServer != null,
    AppConnectionKind.messaging => true,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final state = _session.state;
      final visible = state.visibleItems;
      return AdminPage(
        title: 'Connections',
        scope: _session.scopeLabel,
        actions: [
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Refresh connections',
              onPressed: state.loading
                  ? null
                  : () {
                      unawaited(_session.refresh());
                      if (_pairingSession case final pairing?
                          when state.filter == AppConnectionsFilter.messaging) {
                        unawaited(pairing.refresh());
                      }
                    },
              icon: const Icon(Icons.refresh),
            ),
          ),
        ],
        child: ReadRecovery(
          shouldRetry: () => _session.canRecover,
          retry: _session.refresh,
          child: StudioPageLoading(
            active: _session.showProgress,
            label: 'Refreshing connections',
            child: ListView(
              padding: const EdgeInsets.all(WingSpacing.lg),
              children: [
                viewportSelection(
                  TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      labelText:
                          widget.onOpenDraft != null &&
                              (state.filter == AppConnectionsFilter.all ||
                                  state.filter ==
                                      AppConnectionsFilter.hostedApps)
                          ? 'Search connections and ideas'
                          : 'Search connections',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: state.query.isEmpty
                          ? null
                          : StudioButtonPress(
                              child: IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _searchController.clear();
                                  _session.search('');
                                },
                                icon: const Icon(Icons.close),
                              ),
                            ),
                    ),
                    onChanged: _session.search,
                    selectionWidthStyle: .tight,
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
                Wrap(
                  spacing: WingSpacing.sm,
                  runSpacing: WingSpacing.xs,
                  children: [
                    for (final filter in AppConnectionsFilter.values)
                      StudioButtonPress(
                        child: ChoiceChip(
                          showCheckmark: false,
                          label: Stack(
                            alignment: Alignment.center,
                            children: [
                              // Reserve two digits while the first count is unknown.
                              Visibility(
                                visible: false,
                                maintainSize: true,
                                maintainAnimation: true,
                                maintainState: true,
                                child: Text('${filter.label} (88)'),
                              ),
                              Text(
                                '${filter.label} (${state.countLabel(filter)})',
                              ),
                            ],
                          ),
                          selected: state.filter == filter,
                          onSelected: (_) {
                            _session.selectFilter(filter);
                            _loadPairingIfVisible();
                          },
                        ),
                      ),
                  ],
                ),
                if (state.sourceErrors.isNotEmpty) ...[
                  const SizedBox(height: WingSpacing.sm),
                  for (final failure in state.sourceErrors)
                    AdminNotice.error(
                      failure.message,
                      retry: state.loading ? null : _session.refresh,
                    ),
                ],
                const SizedBox(height: WingSpacing.md),
                if (widget.onOpenDraft case final draft?
                    when _session.suggestions.isNotEmpty)
                  ConnectionSuggestions(
                    session: _session,
                    onOpen: _openItem,
                    onDraft: draft,
                  ),
                if (state.filter != AppConnectionsFilter.messaging) ...[
                  if (!state.loading &&
                      state.knownSources.length ==
                          AppConnectionKind.values.length &&
                      state.items.isEmpty)
                    const AdminNotice(
                      'No connected apps, providers, MCP servers, or messaging channels found for this profile.',
                    )
                  else if (!state.loading &&
                      state.items.isNotEmpty &&
                      visible.isEmpty &&
                      (widget.onOpenDraft == null ||
                          _session.suggestions.isEmpty))
                    const AdminNotice('No connections match this filter.'),
                ],
                for (final item in visible) ...[
                  _AppConnectionCard(
                    item: item,
                    clock: _clock,
                    onTap: _canOpen(item) ? () => _openItem(item) : null,
                  ),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (state.filter == AppConnectionsFilter.messaging) ...[
                  if (state.knownSources.contains(AppConnectionKind.messaging))
                    _MessagingCatalogSection(
                      query: state.query,
                      hasActiveChannels: visible.isNotEmpty,
                      available: _session.availableMessagingPlatforms,
                      onSelectPlatform: _openMessagingPlatform,
                    ),
                  if (_pairingSession case final pairing?) ...[
                    const SizedBox(height: WingSpacing.lg),
                    const Divider(height: 1),
                    const SizedBox(height: WingSpacing.md),
                    AdminMessagingPairingSection(session: pairing),
                  ],
                ],
                if (state.filter != AppConnectionsFilter.messaging &&
                    (widget.onOpenAllProviders != null ||
                        widget.onOpenAllMcp != null)) ...[
                  const SizedBox(height: WingSpacing.lg),
                  const Divider(height: 1),
                  const SizedBox(height: WingSpacing.md),
                  Text(
                    'Advanced',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: WingSpacing.sm),
                  AdminGroup(
                    children: [
                      if (widget.onOpenAllProviders != null)
                        AdminRow(
                          title: 'Provider access',
                          subtitle:
                              'Key pool, OAuth sign-ins and service keys for this profile',
                          icon: Icons.key_outlined,
                          onTap: () => _openRoute(
                            AppConnectionKind.provider,
                            widget.onOpenAllProviders,
                          ),
                        ),
                      if (widget.onOpenAllMcp != null)
                        AdminRow(
                          title: 'MCP connectors',
                          subtitle:
                              'Add servers, configure tool access, and reconnect MCP tools',
                          icon: Icons.hub_outlined,
                          onTap: () => _openRoute(
                            AppConnectionKind.mcpServer,
                            widget.onOpenAllMcp,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _AppConnectionCard extends StatelessWidget {
  const _AppConnectionCard({
    required this.item,
    required this.clock,
    required this.onTap,
  });

  final AppConnectionItem item;
  final ValueListenable<DateTime> clock;
  final VoidCallback? onTap;

  IconData _kindIcon(AppConnectionItem item) => switch (item.kind) {
    AppConnectionKind.hostedApp => Icons.apps_outlined,
    AppConnectionKind.provider => Icons.auto_awesome_outlined,
    AppConnectionKind.mcpServer => Icons.extension_outlined,
    AppConnectionKind.messaging => messagingPlatformIcon(item.targetId),
  };

  Color _statusColor(BuildContext context, AppConnectionStatusTone tone) {
    final tokens = WingTokens.of(context);
    return switch (tone) {
      AppConnectionStatusTone.ready => tokens.success,
      AppConnectionStatusTone.attention => tokens.warning,
      AppConnectionStatusTone.error => tokens.danger,
      AppConnectionStatusTone.muted => tokens.muted,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final statusColor = _statusColor(context, item.statusTone);
    return Card(
      key: ValueKey('connection-${item.id}'),
      margin: EdgeInsets.zero,
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: WingRadius.card,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: item.kind == AppConnectionKind.hostedApp
                          ? ConnectionMark(item)
                          : Icon(
                              _kindIcon(item),
                              size: 20,
                              color: tokens.muted,
                            ),
                    ),
                    const SizedBox(width: WingSpacing.sm),
                    Expanded(
                      child: Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: WingSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(item.name, style: theme.textTheme.titleMedium),
                          _Badge(
                            label: item.kind.label,
                            color: tokens.muted,
                            filled: false,
                          ),
                          _Badge(
                            label: item.statusLabel,
                            color: statusColor,
                            filled: true,
                          ),
                        ],
                      ),
                    ),
                    if (onTap != null)
                      Icon(Icons.chevron_right, size: 20, color: tokens.muted),
                  ],
                ),
                const SizedBox(height: WingSpacing.sm),
                _FactRow(label: 'Account', value: item.accountSummary),
                const SizedBox(height: WingSpacing.xs),
                _FactRow(label: 'Agent access', value: item.agentAccessSummary),
                if (item.quotaWindow case final quota?) ...[
                  const SizedBox(height: WingSpacing.xs),
                  ValueListenableBuilder<DateTime>(
                    valueListenable: clock,
                    builder: (context, now, _) => _QuotaRow(
                      key: ValueKey('connection-quota-${item.id}'),
                      quota: quota,
                      now: now,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.color,
    required this.filled,
  });

  final String label;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: WingSpacing.sm,
      vertical: 2,
    ),
    decoration: BoxDecoration(
      color: filled ? color.withValues(alpha: 0.14) : Colors.transparent,
      borderRadius: WingRadius.control,
      border: Border.all(color: color.withValues(alpha: filled ? 0.35 : 0.4)),
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _QuotaRow extends StatelessWidget {
  const _QuotaRow({super.key, required this.quota, required this.now});

  final AppConnectionQuotaWindow quota;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final active = quota.isActiveAt(now);
    final color = quota.isExhausted && active
        ? tokens.warning
        : active
        ? tokens.muted
        : tokens.success;
    return Wrap(
      spacing: WingSpacing.sm,
      runSpacing: WingSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Plan quota',
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        _Badge(
          label: quota.summaryLabel(now),
          color: color,
          filled: !active || quota.isExhausted,
        ),
      ],
    );
  }
}

class _FactRow extends StatelessWidget {
  const _FactRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: WingSpacing.sm,
      runSpacing: 2,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}

class _MessagingCatalogSection extends StatelessWidget {
  const _MessagingCatalogSection({
    required this.query,
    required this.hasActiveChannels,
    required this.available,
    required this.onSelectPlatform,
  });

  final String query;
  final bool hasActiveChannels;
  final List<MessagingPlatform> available;
  final Future<void> Function(String platformId) onSelectPlatform;

  @override
  Widget build(BuildContext context) {
    final trimmed = query.trim().toLowerCase();
    final filtered = trimmed.isEmpty
        ? available
        : available
              .where(
                (p) => '${p.name} ${p.id} ${p.description}'
                    .toLowerCase()
                    .contains(trimmed),
              )
              .toList();
    if (!hasActiveChannels && filtered.isEmpty) {
      return const AdminNotice(
        'No messaging platforms reported for this profile.',
      );
    }
    if (filtered.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        key: const ValueKey('messaging-available-platforms'),
        initiallyExpanded: !hasActiveChannels || trimmed.isNotEmpty,
        title: Text('Add messaging channel (${filtered.length})'),
        subtitle: Text(
          'Telegram, Discord, WhatsApp, Slack, Signal, Matrix and more',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        children: [
          for (var i = 0; i < filtered.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            StudioButtonPress(
              child: ListTile(
                key: ValueKey('messaging-available-${filtered[i].id}'),
                leading: Icon(messagingPlatformIcon(filtered[i].id), size: 20),
                title: Text(filtered[i].name),
                subtitle: filtered[i].description.isEmpty
                    ? null
                    : Text(
                        filtered[i].description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () => unawaited(onSelectPlatform(filtered[i].id)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
