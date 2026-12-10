import 'dart:async';

import 'package:flutter/material.dart';

import '../models/scheduled_task.dart';
import '../services/scheduled_tasks_controller.dart';
import '../theme/profile_colors.dart';
import '../theme/wing_theme.dart';
import 'compact_switch.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

/// One pending user-input request scoped strictly to the current conversation.
@immutable
class ChatOverviewNeed {
  const ChatOverviewNeed({
    required this.title,
    this.detail,
    required this.kind,
  });

  final String title;
  final String? detail;
  final String kind;
}

/// Immutable passive snapshot of the current chat's operational context.
@immutable
class ChatOverviewSnapshot {
  ChatOverviewSnapshot({
    required this.agentName,
    required this.profileName,
    this.isDefaultProfile = false,
    this.connectionLabel,
    this.modelLabel,
    this.contextSummary,
    Iterable<ChatOverviewNeed> needs = const [],
    this.chatItemsCount,
  }) : needs = List.unmodifiable(needs);

  final String agentName;
  final String profileName;
  final bool isDefaultProfile;
  final String? connectionLabel;
  final String? modelLabel;
  final String? contextSummary;
  final List<ChatOverviewNeed> needs;
  final int? chatItemsCount;
}

Future<void> showChatOverviewSheet(
  BuildContext context, {
  required ChatOverviewSnapshot snapshot,
  ScheduledTasksController? Function()? acquireTasks,
  VoidCallback? onReviewNeed,
  VoidCallback? onOpenChatItems,
  VoidCallback? onOpenFiles,
  String? filesSubtitle,
  VoidCallback? onOpenRoutines,
  VoidCallback? onOpenBotOverview,
  VoidCallback? onOpenScreen,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  shape: const RoundedRectangleBorder(borderRadius: WingRadius.sheet),
  builder: (_) => ChatOverviewSheet(
    snapshot: snapshot,
    acquireTasks: acquireTasks,
    onReviewNeed: onReviewNeed,
    onOpenChatItems: onOpenChatItems,
    onOpenFiles: onOpenFiles,
    filesSubtitle: filesSubtitle,
    onOpenRoutines: onOpenRoutines,
    onOpenBotOverview: onOpenBotOverview,
    onOpenScreen: onOpenScreen,
  ),
);

/// Current-chat operational overview bottom sheet.
/// Leases the profile's existing [ScheduledTasksController] rather than
/// duplicating scheduler state or network requests.
class ChatOverviewSheet extends StatefulWidget {
  const ChatOverviewSheet({
    super.key,
    required this.snapshot,
    this.acquireTasks,
    this.onReviewNeed,
    this.onOpenChatItems,
    this.onOpenFiles,
    this.filesSubtitle,
    this.onOpenRoutines,
    this.onOpenBotOverview,
    this.onOpenScreen,
  });

  final ChatOverviewSnapshot snapshot;
  final ScheduledTasksController? Function()? acquireTasks;
  final VoidCallback? onReviewNeed;
  final VoidCallback? onOpenChatItems;
  final VoidCallback? onOpenFiles;
  final String? filesSubtitle;
  final VoidCallback? onOpenRoutines;
  final VoidCallback? onOpenBotOverview;
  final VoidCallback? onOpenScreen;

  @override
  State<ChatOverviewSheet> createState() => _ChatOverviewSheetState();
}

class _ChatOverviewSheetState extends State<ChatOverviewSheet> {
  ScheduledTasksController? _tasks;
  final _pendingToggles = <String>{};
  final _actionErrors = <String, String>{};

  @override
  void initState() {
    super.initState();
    _acquireTasks();
  }

  @override
  void didUpdateWidget(ChatOverviewSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.acquireTasks != oldWidget.acquireTasks) {
      _releaseTasks();
      _pendingToggles.clear();
      _actionErrors.clear();
      _acquireTasks();
    }
  }

  void _acquireTasks() {
    final controller = widget.acquireTasks?.call();
    _tasks = controller;
    if (controller == null) return;
    controller.addListener(_tasksChanged);
    if (controller.tasks == null && !controller.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_tasks, controller) || controller.loading) {
          return;
        }
        unawaited(controller.refresh());
      });
    }
  }

  void _releaseTasks() {
    final controller = _tasks;
    _tasks = null;
    if (controller == null) return;
    controller.removeListener(_tasksChanged);
    controller.release();
  }

  void _tasksChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _releaseTasks();
    super.dispose();
  }

  void _popAndRun(VoidCallback? callback) {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
    callback?.call();
  }

  Future<void> _toggleRoutine(
    ScheduledTasksController controller,
    ScheduledTask task,
    TaskActionChoice toggle,
  ) async {
    if (!toggle.enabled || _pendingToggles.contains(task.id)) return;
    setState(() {
      _pendingToggles.add(task.id);
      _actionErrors.remove(task.id);
    });
    try {
      await controller.perform(task, toggle.kind);
      if (mounted) {
        setState(() {
          _actionErrors.remove(task.id);
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _actionErrors[task.id] = controller.error ?? taskFailure(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _pendingToggles.remove(task.id);
        });
      }
    }
  }

  Widget _agentBadge(BuildContext context) {
    final tokens = WingTokens.of(context);
    final snapshot = widget.snapshot;
    final color = desktopProfileColor(snapshot.profileName) ?? tokens.muted;
    final labelSource = snapshot.agentName.trim().isNotEmpty
        ? snapshot.agentName.trim()
        : snapshot.profileName.trim();
    final initial = labelSource.isEmpty
        ? '?'
        : labelSource.characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        key: const ValueKey('chat-overview-agent-badge'),
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: color.withValues(alpha: .20),
          borderRadius: WingRadius.control,
          border: Border.all(color: color.withValues(alpha: .35)),
        ),
        child: Center(
          child: snapshot.isDefaultProfile
              ? Icon(Icons.home_outlined, size: 18, color: color)
              : Text(
                  initial,
                  style: TextStyle(
                    color: color,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = widget.snapshot;
    final metadataParts = <String>[
      if (snapshot.modelLabel case final model? when model.trim().isNotEmpty)
        model.trim(),
      if (snapshot.contextSummary case final summary?
          when summary.trim().isNotEmpty)
        summary.trim(),
      if (snapshot.connectionLabel case final connection?
          when connection.trim().isNotEmpty)
        connection.trim(),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: _agentBadge(context),
        ),
        const SizedBox(width: WingSpacing.md),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  snapshot.agentName,
                  style: theme.textTheme.titleMedium,
                ),
                if (metadataParts.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    metadataParts.join(' · '),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (widget.onOpenBotOverview != null)
          StudioButtonPress(
            child: IconButton(
              key: const ValueKey('chat-overview-bot-settings'),
              tooltip: 'Bot overview',
              icon: const Icon(Icons.tune_outlined),
              onPressed: () => _popAndRun(widget.onOpenBotOverview),
            ),
          ),
        StudioButtonPress(
          child: IconButton(
            key: const ValueKey('chat-overview-close'),
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => _popAndRun(null),
          ),
        ),
      ],
    );
  }

  Widget _sectionHeading(BuildContext context, String title, {String? trailing}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: WingSpacing.lg, bottom: WingSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
          ),
          if (trailing != null)
            Text(trailing, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  IconData _needIcon(String kind) => switch (kind.toLowerCase()) {
    'approval' => Icons.gpp_maybe_outlined,
    'question' => Icons.help_outline,
    'secret' => Icons.lock_outline,
    _ => Icons.warning_amber_rounded,
  };

  Widget _needsSection(BuildContext context) {
    final needs = widget.snapshot.needs;
    final tokens = WingTokens.of(context);
    final tint = StudioErrorSeverity.noResult.color(tokens);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sectionHeading(context, 'Needs you'),
        StudioErrorFrame(
          key: const ValueKey('chat-overview-needs-card'),
          severity: StudioErrorSeverity.noResult,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var index = 0; index < needs.length; index++) ...[
                if (index > 0)
                  Divider(height: 1, color: tint.withValues(alpha: .22)),
                Builder(
                  builder: (context) {
                    final need = needs[index];
                    return StudioButtonPress(
                      child: InkWell(
                        key: ValueKey('chat-overview-need-$index'),
                        onTap: widget.onReviewNeed == null
                            ? null
                            : () => _popAndRun(widget.onReviewNeed),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: WingSpacing.md,
                              vertical: WingSpacing.sm,
                            ),
                            child: Row(
                              children: [
                                ExcludeSemantics(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: tint.withValues(alpha: .14),
                                    ),
                                    child: SizedBox.square(
                                      dimension: 34,
                                      child: Icon(
                                        _needIcon(need.kind),
                                        size: 18,
                                        color: tint,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: WingSpacing.md),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        need.title,
                                        style: tokens.typography.section
                                            .copyWith(
                                              fontSize: 14,
                                              color: tokens.onSurface,
                                            ),
                                      ),
                                      if (need.detail case final detail?
                                          when detail.trim().isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          detail.trim(),
                                          style: tokens.typography.label
                                              .copyWith(
                                                color: tokens.muted,
                                                fontWeight: FontWeight.w400,
                                                letterSpacing: 0,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (widget.onReviewNeed != null) ...[
                                  const SizedBox(width: WingSpacing.sm),
                                  Icon(
                                    Icons.chevron_right,
                                    size: 20,
                                    color: tokens.muted,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _group(BuildContext context, List<Widget> children) {
    final tokens = WingTokens.of(context);
    return Material(
      color: tokens.raised,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0) const Divider(height: 1),
            children[index],
          ],
        ],
      ),
    );
  }

  String _routinesActionSubtitle() {
    final controller = _tasks;
    if (controller == null) {
      return 'Scheduled work for ${widget.snapshot.agentName}';
    }
    final tasks = controller.tasks;
    if (tasks == null) {
      return 'Scheduled work for ${widget.snapshot.agentName}';
    }
    if (tasks.isEmpty) return 'No routines scheduled';
    final active = tasks
        .where((task) => task.enabled && task.state != 'completed')
        .length;
    final failing = tasks.where((task) => task.needsAttention).length;
    final totalLabel = tasks.length == 1
        ? '1 routine'
        : '${tasks.length} routines';
    final activeLabel = '$active active';
    return failing > 0
        ? '$totalLabel · $activeLabel · $failing needs attention'
        : '$totalLabel · $activeLabel';
  }

  Widget? _quickActionsSection(BuildContext context) {
    final theme = Theme.of(context);
    final rows = <Widget>[
      if (widget.onOpenChatItems != null)
        StudioButtonPress(
          child: ListTile(
            key: const ValueKey('chat-overview-chat-items'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            minTileHeight: 52,
            minVerticalPadding: 6,
            leading: const Icon(Icons.folder_outlined, size: 20),
            title: Text('Chat items', style: theme.textTheme.titleSmall),
            subtitle: Text(
              switch (widget.snapshot.chatItemsCount) {
                null => 'Files, code and outputs from this chat',
                0 => 'No saved items yet',
                1 => '1 item in this chat',
                final count => '$count items in this chat',
              },
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => _popAndRun(widget.onOpenChatItems),
          ),
        ),
      if (widget.onOpenFiles != null)
        StudioButtonPress(
          child: ListTile(
            key: const ValueKey('chat-overview-files'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            minTileHeight: 52,
            minVerticalPadding: 6,
            leading: const Icon(Icons.folder_open_outlined, size: 20),
            title: Text('Files', style: theme.textTheme.titleSmall),
            subtitle: Text(
              widget.filesSubtitle?.trim().isNotEmpty == true
                  ? widget.filesSubtitle!.trim()
                  : 'Browse, preview and edit server files',
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => _popAndRun(widget.onOpenFiles),
          ),
        ),
      if (widget.onOpenScreen != null)
        StudioButtonPress(
          child: ListTile(
            key: const ValueKey('chat-overview-view-screen'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            minTileHeight: 52,
            minVerticalPadding: 6,
            leading: const Icon(Icons.monitor_outlined, size: 20),
            title: Text('View screen', style: theme.textTheme.titleSmall),
            subtitle: Text(
              'Open the bot’s live display',
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => _popAndRun(widget.onOpenScreen),
          ),
        ),
      if (widget.onOpenRoutines != null)
        StudioButtonPress(
          child: ListTile(
            key: const ValueKey('chat-overview-routines'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            minTileHeight: 52,
            minVerticalPadding: 6,
            leading: const Icon(Icons.event_repeat_outlined, size: 20),
            title: Text('Routines', style: theme.textTheme.titleSmall),
            subtitle: Text(
              _routinesActionSubtitle(),
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: () => _popAndRun(widget.onOpenRoutines),
          ),
        ),
    ];
    if (rows.isEmpty) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: WingSpacing.md),
        _group(context, rows),
      ],
    );
  }

  Color _statusDotColor(WingTokens tokens, ScheduledTask task) {
    if (task.needsAttention) return tokens.danger;
    if (task.running) return tokens.running;
    if (task.enabled && !task.paused && task.state != 'completed') {
      return tokens.success;
    }
    return tokens.muted;
  }

  Widget _routineRow(
    BuildContext context,
    ScheduledTasksController controller,
    ScheduledTask task,
  ) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final toggle = controller.toggleChoice(task);
    final busy =
        _pendingToggles.contains(task.id) ||
        controller.updating(task.id) ||
        controller.stopping(task.id);
    final pendingNotice = controller.pendingNotice(task.id);
    final inlineError = pendingNotice ?? _actionErrors[task.id];
    final schedule = task.scheduleLabel.isNotEmpty
        ? task.scheduleLabel
        : task.statusLabel;
    final subtitle = task.needsAttention && task.state != 'error'
        ? '$schedule · Needs attention'
        : schedule;
    final dotColor = _statusDotColor(tokens, task);

    return Padding(
      key: ValueKey('chat-overview-routine-${task.id}'),
      padding: const EdgeInsets.symmetric(
        horizontal: WingSpacing.md,
        vertical: WingSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: WingSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      task.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: task.needsAttention ? tokens.danger : null,
                      ),
                    ),
                  ],
                ),
              ),
              if (busy) ...[
                const SizedBox(width: WingSpacing.sm),
                SizedBox.square(
                  key: ValueKey('chat-overview-routine-pending-${task.id}'),
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: MediaQuery.disableAnimationsOf(context) ? .75 : null,
                    semanticsLabel: task.enabled
                        ? 'Pausing ${task.title}'
                        : 'Resuming ${task.title}',
                  ),
                ),
              ],
              if (toggle != null)
                CompactSwitch(
                  key: ValueKey('chat-overview-routine-switch-${task.id}'),
                  value: task.enabled,
                  semanticLabel: '${toggle.label} ${task.title}',
                  onChanged: busy || !toggle.enabled
                      ? null
                      : (_) => _toggleRoutine(controller, task, toggle),
                ),
            ],
          ),
          if (inlineError != null) ...[
            const SizedBox(height: WingSpacing.sm),
            StudioError(
              inlineError,
              key: ValueKey('chat-overview-routine-error-${task.id}'),
              framed: false,
            ),
          ],
        ],
      ),
    );
  }

  Widget _routinesSection(
    BuildContext context,
    ScheduledTasksController controller,
  ) {
    final theme = Theme.of(context);
    final tasks = controller.tasks;
    final ranked = tasks == null
        ? const <ScheduledTask>[]
        : visibleScheduledTasks(tasks, '', TaskListFilter.all);
    final visible = ranked.take(4).toList();
    final trailing = tasks != null && tasks.length > visible.length
        ? 'Showing ${visible.length} of ${tasks.length}'
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sectionHeading(context, 'Agent routines', trailing: trailing),
        if (tasks == null && controller.loading)
          _group(context, [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WingSpacing.md,
                vertical: WingSpacing.md,
              ),
              child: Center(
                child: SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: MediaQuery.disableAnimationsOf(context) ? .75 : null,
                    semanticsLabel: 'Loading routines',
                  ),
                ),
              ),
            ),
          ])
        else if (tasks == null && controller.error != null)
          StudioRetryNotice(
            message: controller.error!,
            onRetry: controller.refresh,
            busy: controller.loading,
          )
        else if (visible.isEmpty)
          _group(context, [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WingSpacing.md,
                vertical: WingSpacing.md,
              ),
              child: Text(
                'No routines scheduled for this agent.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ])
        else ...[
          _group(context, [
            for (final task in visible) _routineRow(context, controller, task),
          ]),
          if (controller.error != null && _actionErrors.isEmpty) ...[
            const SizedBox(height: WingSpacing.sm),
            StudioRetryNotice(
              message: controller.error!,
              onRetry: controller.refresh,
              busy: controller.loading,
            ),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final quickActions = _quickActionsSection(context);
    return StudioLoadingFrame(
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            WingSpacing.lg,
            WingSpacing.xs,
            WingSpacing.lg,
            WingSpacing.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(context),
              if (widget.snapshot.needs.isNotEmpty) _needsSection(context),
              ?quickActions,
              if (_tasks case final controller?)
                _routinesSection(context, controller),
            ],
          ),
        ),
      ),
    );
  }
}
