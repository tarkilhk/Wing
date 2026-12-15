import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/profile_session_key.dart';
import '../../models/scheduled_task.dart';
import '../../services/administration_repository.dart';
import '../../services/connection_scheduled_tasks_session.dart';
import '../../services/scheduled_tasks_controller.dart';
import '../../services/server_connection_status.dart';
import '../../theme/profile_colors.dart';
import '../../theme/wing_theme.dart';
import '../../theme/wing_window_class.dart';
import '../../widgets/adaptive_inspector_pane.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/server_connection_label.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/wing_app_bar.dart';
import 'admin_navigation.dart';
import 'admin_scheduled_task_detail_page.dart';
import 'admin_scheduled_task_editor_page.dart';
import 'scheduled_task_widgets.dart';

class ConnectionScheduledTasksPage extends StatefulWidget {
  const ConnectionScheduledTasksPage({
    super.key,
    required this.createSession,
    this.onOpenMenu,
    required this.onOpenSession,
    this.onInvestigate,
    this.connectionLabel,
    this.connectionStatus,
  });

  final ConnectionScheduledTasksSession Function() createSession;
  final VoidCallback? onOpenMenu;
  final Future<void> Function(ProfileSessionKey) onOpenSession;
  final ValueChanged<ScheduledTaskInvestigationRequest>? onInvestigate;
  final String? connectionLabel;
  final ServerConnectionStatus? connectionStatus;

  @override
  State<ConnectionScheduledTasksPage> createState() =>
      _ConnectionScheduledTasksPageState();
}

class _ConnectionScheduledTasksPageState
    extends State<ConnectionScheduledTasksPage> {
  late final ConnectionScheduledTasksSession _session = widget.createSession();
  final TextEditingController _search = TextEditingController();
  final ValueNotifier<bool> _inspectorOpen = ValueNotifier<bool>(true);
  String? _selectedRoutineKey;

  void _toggleInspector() {
    _inspectorOpen.value = !_inspectorOpen.value;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_session.refresh());
    });
  }

  @override
  void dispose() {
    _inspectorOpen.dispose();
    _search.dispose();
    _session.dispose();
    super.dispose();
  }

  bool get _canCreate {
    if (_session.profiles.isEmpty) return false;
    final selected = _session.selectedProfile;
    if (selected != null) {
      final controller = _session.controllerFor(selected);
      return controller != null && !controller.blocked('__create__');
    }
    return _session.profiles.any((profile) {
      final controller = _session.controllerFor(profile.name);
      return controller != null && !controller.blocked('__create__');
    });
  }

  void _openDetail(ConnectionScheduledTaskEntry entry) {
    if (WingWindowLayout.of(context).isTwoPane) {
      setState(() {
        _selectedRoutineKey = '${entry.profileName}:${entry.task.id}';
      });
      return;
    }
    adminPush(
      context,
      (context) => AdminTaskRoute(
        profile: entry.profile,
        acquireController: entry.controller.acquireLease,
        title: 'Task details',
        taskId: entry.task.id,
        builder: (controller, selectedTask) => AdminScheduledTaskDetailPage(
          controller: controller,
          initial: selectedTask!,
          onOpenSession: widget.onOpenSession,
          onInvestigate: widget.onInvestigate,
        ),
      ),
    );
  }

  void _openEditor(
    ProfileAdministration profile,
    ScheduledTasksController controller, [
    ScheduledTask? task,
  ]) {
    adminPush(
      context,
      (context) => AdminTaskRoute(
        profile: profile,
        acquireController: controller.acquireLease,
        title: task == null ? 'New task' : 'Edit task',
        taskId: task?.id,
        builder: (controller, selectedTask) => AdminScheduledTaskEditorPage(
          controller: controller,
          original: selectedTask,
        ),
      ),
    );
  }

  Future<void> _createRoutine() async {
    final selected = _session.selectedProfile;
    if (selected != null) {
      final profile = _session.profileAdmin(selected);
      final controller = _session.controllerFor(selected);
      if (profile != null &&
          controller != null &&
          !controller.blocked('__create__')) {
        _openEditor(profile, controller);
      }
      return;
    }

    if (_session.profiles.length == 1) {
      final only = _session.profiles.single;
      final profile = _session.profileAdmin(only.name);
      final controller = _session.controllerFor(only.name);
      if (profile != null &&
          controller != null &&
          !controller.blocked('__create__')) {
        _openEditor(profile, controller);
      }
      return;
    }

    final chosenName = await _pickProfileForCreate();
    if (!mounted || chosenName == null) return;
    final profile = _session.profileAdmin(chosenName);
    final controller = _session.controllerFor(chosenName);
    if (profile != null &&
        controller != null &&
        !controller.blocked('__create__')) {
      _openEditor(profile, controller);
    }
  }

  Future<String?> _pickProfileForCreate() => showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * .65;
      return StudioLoadingFrame(
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
                  child: WingModalHeader(
                    title: const Text('Choose agent'),
                    closeLabel: 'Close',
                    onClose: () => Navigator.pop(sheetContext),
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      TaskSurface(
                        child: Column(
                          children: [
                            for (
                              var index = 0;
                              index < _session.profiles.length;
                              index++
                            ) ...[
                              if (index > 0) const Divider(height: 1),
                              Builder(
                                builder: (context) {
                                  final profile = _session.profiles[index];
                                  final controller = _session.controllerFor(
                                    profile.name,
                                  );
                                  final enabled =
                                      controller != null &&
                                      !controller.blocked('__create__');
                                  return StudioButtonPress(
                                    child: ListTile(
                                      key: ValueKey(
                                        'routines-create-agent-${profile.name}',
                                      ),
                                      enabled: enabled,
                                      leading: _ProfileSquare(
                                        profileName: profile.name,
                                        profileLabel: profile.label,
                                        isDefault: profile.isDefault,
                                      ),
                                      title: Text(profile.label),
                                      subtitle: profile.label != profile.name
                                          ? Text(profile.name)
                                          : null,
                                      trailing: const Icon(
                                        Icons.chevron_right,
                                        size: 20,
                                      ),
                                      onTap: enabled
                                          ? () => Navigator.pop(
                                              sheetContext,
                                              profile.name,
                                            )
                                          : null,
                                    ),
                                  );
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  String _partialFailureMessage() {
    final labels = [
      for (final name in _session.profileErrors.keys)
        _session.profileByName(name)?.label ?? name,
    ];
    return 'Could not refresh routines for ${labels.join(', ')}. Other agents remain available.';
  }

  @override
  Widget build(BuildContext context) {
    final effectiveLabel =
        widget.connectionLabel ?? _session.server.connectionLabel;
    final effectiveStatus =
        widget.connectionStatus ?? ServerConnectionScope.of(context);
    final hasConnectionScope =
        effectiveStatus != null || ServerConnectionScope.of(context) != null;

    return ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        final groups = _session.groupedEntries();
        final visibleKeys = {
          for (final group in groups)
            for (final entry in group.entries)
              '${entry.profileName}:${entry.task.id}',
        };
        final hasHiddenStopping = _session.controllers.any(
          (controller) => controller.stoppingTaskIds.any(
            (id) => !visibleKeys.contains(
              '${controller.repository.profile.name}:$id',
            ),
          ),
        );
        final showAgentBadge = _session.selectedProfile == null;
        final windowLayout = WingWindowLayout.of(context);
        final twoPane = windowLayout.isTwoPane;
        final tokens = WingTokens.of(context);
        final allVisibleEntries = [
          for (final group in groups) ...group.entries,
        ];
        final selectedEntry = allVisibleEntries.isEmpty
            ? null
            : allVisibleEntries
                      .where(
                        (entry) =>
                            '${entry.profileName}:${entry.task.id}' ==
                            _selectedRoutineKey,
                      )
                      .firstOrNull ??
                  allVisibleEntries.first;

        return Scaffold(
          appBar: WingAppBar(
            context: context,
            leading: twoPane || widget.onOpenMenu == null
                ? null
                : StudioButtonPress(
                    child: IconButton(
                      tooltip: 'Open navigation menu',
                      icon: const Icon(Icons.menu),
                      onPressed: widget.onOpenMenu,
                    ),
                  ),
            title: const Text('Routines', maxLines: 6),
            contextRow: hasConnectionScope
                ? ServerConnectionLabel(
                    label: effectiveLabel,
                    includeProfiles: false,
                    status: effectiveStatus,
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                : Text(
                    effectiveLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
            actions: [
              if (hasHiddenStopping)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: TaskStopProgress(),
                ),
              if (twoPane)
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Refresh routines',
                    onPressed: _session.refreshing ? null : _session.refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ),
            ],
          ),
          floatingActionButton: _session.profiles.isEmpty
              ? null
              : StudioButtonPress(
                  child: FloatingActionButton(
                    heroTag: 'connection-routines-new',
                    tooltip: 'New routine',
                    onPressed: _canCreate ? _createRoutine : null,
                    child: const Icon(Icons.add),
                  ),
                ),
          body: StudioPageLoading(
            active: _session.refreshing,
            label: 'Refreshing routines',
            child: Builder(
              builder: (context) {
                final masterList = StudioRefresh(
                  available: _session.initialized,
                  enabled: !_session.refreshing,
                  label: 'Refreshing routines',
                  onRefresh: _session.refresh,
                  child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  viewportSelection(
                    TextField(
                      controller: _search,
                      onChanged: _session.setSearchQuery,
                      decoration: const InputDecoration(
                        hintText: 'Search routines',
                        prefixIcon: Icon(Icons.search),
                      ),
                      selectionWidthStyle: .tight,
                    ),
                  ),
                  if (_session.profiles.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Builder(
                              builder: (context) {
                                final pill = ProfilePillStyle.resolve(
                                  tokens: tokens,
                                  profileName: null,
                                  selected: _session.selectedProfile == null,
                                );
                                return StudioButtonPress(
                                  child: ChoiceChip(
                                    key: const ValueKey('routines-filter-all'),
                                    showCheckmark: false,
                                    backgroundColor: pill.background,
                                    selectedColor: pill.background,
                                    side: pill.side,
                                    labelStyle: TextStyle(
                                      fontFamily: WingTypography.sans,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: pill.foreground,
                                    ),
                                    label: const Text('All agents'),
                                    selected: pill.selected,
                                    onSelected: (_) =>
                                        _session.selectProfile(null),
                                  ),
                                );
                              },
                            ),
                          ),
                          for (final profile in _session.profiles)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Builder(
                                builder: (context) {
                                  final isSelected =
                                      _session.selectedProfile == profile.name;
                                  final pill = ProfilePillStyle.resolve(
                                    tokens: tokens,
                                    profileName: profile.name,
                                    selected: isSelected,
                                  );
                                  return StudioButtonPress(
                                    child: ChoiceChip(
                                      key: ValueKey(
                                        'routines-filter-${profile.name}',
                                      ),
                                      showCheckmark: false,
                                      backgroundColor: pill.background,
                                      selectedColor: pill.background,
                                      side: pill.side,
                                      labelStyle: TextStyle(
                                        fontFamily: WingTypography.sans,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: pill.foreground,
                                      ),
                                      avatar: Opacity(
                                        opacity: isSelected ? 1 : .65,
                                        child: _ProfileSquare(
                                          profileName: profile.name,
                                          profileLabel: profile.label,
                                          isDefault: profile.isDefault,
                                        ),
                                      ),
                                      label: Text(profile.label),
                                      selected: isSelected,
                                      onSelected: (_) => _session.selectProfile(
                                        isSelected ? null : profile.name,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (_session.error case final discoveryError?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: StudioRetryNotice(
                        message: discoveryError,
                        onRetry: _session.refresh,
                        busy: _session.refreshing,
                      ),
                    ),
                  if (_session.profileErrors.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: StudioRetryNotice(
                        message: _partialFailureMessage(),
                        onRetry: _session.refresh,
                        busy: _session.refreshing,
                      ),
                    ),
                  for (final controller in _session.controllers) ...[
                    TaskUncertainty(controller: controller, id: '__create__'),
                    for (final id in controller.stopReviewTaskIds)
                      if (!visibleKeys.contains(
                        '${controller.repository.profile.name}:$id',
                      ))
                        TaskUncertainty(controller: controller, id: id),
                  ],
                  if (_session.initialized &&
                      _session.error == null &&
                      groups.isEmpty)
                    _emptyState(context),
                  for (final group in groups) ...[
                    _GroupHeader(group: group),
                    const SizedBox(height: 8),
                    TaskSurface(
                      child: Column(
                        children: [
                          for (
                            var index = 0;
                            index < group.entries.length;
                            index++
                          ) ...[
                            if (index > 0) const Divider(height: 1),
                            _RoutineRow(
                              entry: group.entries[index],
                              showAgentBadge: showAgentBadge,
                              selected:
                                  twoPane &&
                                  selectedEntry != null &&
                                  '${group.entries[index].profileName}:${group.entries[index].task.id}' ==
                                      '${selectedEntry.profileName}:${selectedEntry.task.id}',
                              onTap: () => _openDetail(group.entries[index]),
                              onEdit: () => _openEditor(
                                group.entries[index].profile,
                                group.entries[index].controller,
                                group.entries[index].task,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (groups.isNotEmpty)
                    Text(
                      'Times shown in your phone’s timezone. Schedules run on Hermes.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            );
                if (!twoPane) return masterList;
                final twoPaneBody = Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: windowLayout.masterPaneWidth,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: BorderDirectional(
                            end: BorderSide(color: tokens.border),
                          ),
                        ),
                        child: masterList,
                      ),
                    ),
                    Expanded(
                      child: selectedEntry == null
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(WingSpacing.xl),
                                child: Text(
                                  'Select a routine to inspect its schedule and run history.',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(color: tokens.muted),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : Navigator(
                              key: ValueKey(
                                'routines-wide-detail-${selectedEntry.profileName}-${selectedEntry.task.id}',
                              ),
                              onGenerateRoute: (_) => MaterialPageRoute<void>(
                                builder: (_) => AdminTaskRoute(
                                  profile: selectedEntry.profile,
                                  acquireController:
                                      selectedEntry.controller.acquireLease,
                                  title: 'Task details',
                                  taskId: selectedEntry.task.id,
                                  builder: (controller, selectedTask) =>
                                      AdminScheduledTaskDetailPage(
                                        controller: controller,
                                        initial: selectedTask!,
                                        onOpenSession: widget.onOpenSession,
                                        onInvestigate: widget.onInvestigate,
                                        inspectorOpenListenable: _inspectorOpen,
                                        onToggleInspector: _toggleInspector,
                                      ),
                                ),
                              ),
                            ),
                    ),
                  ],
                );
                if (!windowLayout.supportsInspector) return twoPaneBody;
                return AdaptiveInspectorShortcutScope(
                  onToggle: _toggleInspector,
                  child: twoPaneBody,
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _emptyState(BuildContext context) {
    final hasAnyRoutines = _session.entries.isNotEmpty;
    final hasPartialFailures = _session.profileErrors.isNotEmpty;
    if (!hasAnyRoutines && hasPartialFailures) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.event_repeat_outlined,
            size: 32,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            hasAnyRoutines
                ? 'No matching routines'
                : 'Make room for what’s next.',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            hasAnyRoutines
                ? 'Try another search or clear your filters.'
                : 'No routines on this server yet. Start with a morning briefing or a weekly review.',
          ),
          if (hasAnyRoutines)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: StudioButtonPress(
                child: TextButton(
                  onPressed: () {
                    _search.clear();
                    _session.clearFilters();
                  },
                  child: const Text('Clear filters'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.group});
  final ConnectionScheduledTaskGroup group;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final labelColor = switch (group.kind) {
      ConnectionScheduledTaskGroupKind.needsAttention => tokens.danger,
      ConnectionScheduledTaskGroupKind.running => tokens.accent,
      _ => tokens.muted,
    };
    return Row(
      children: [
        Flexible(
          child: Text(
            group.label,
            style: tokens.typography.label.copyWith(
              color: labelColor,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '${group.entries.length}',
          style: tokens.typography.label.copyWith(color: tokens.muted),
        ),
      ],
    );
  }
}

class _RoutineRow extends StatelessWidget {
  const _RoutineRow({
    required this.entry,
    required this.showAgentBadge,
    this.selected = false,
    required this.onTap,
    required this.onEdit,
  });

  final ConnectionScheduledTaskEntry entry;
  final bool showAgentBadge;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onEdit;

  Color _dotColor(WingTokens tokens, ScheduledTask task) {
    if (task.needsAttention) return tokens.danger;
    if (task.running) return tokens.running;
    if (task.paused ||
        task.state == 'disabled' ||
        task.state == 'completed' ||
        !task.enabled) {
      return tokens.muted;
    }
    return tokens.accent;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final task = entry.task;
    final large = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final statusText = task.needsAttention && task.state != 'error'
        ? 'Last run failed'
        : task.listStatusText ?? taskTime(context, task.nextRun);
    final meta = task.scheduleLabel.isEmpty
        ? statusText
        : '${task.scheduleLabel} · $statusText';
    final metaColor = task.needsAttention
        ? tokens.danger
        : task.running
        ? tokens.accent
        : tokens.muted;
    final dotColor = _dotColor(tokens, task);

    return Material(
      color: selected ? tokens.accent.withValues(alpha: 0.10) : Colors.transparent,
      child: StudioButtonPress(
        child: InkWell(
          key: ValueKey('routine-row-${entry.profileName}-${task.id}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Semantics(
                    label: task.statusLabel,
                    child: ExcludeSemantics(
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        task.title,
                        maxLines: large ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.typography.section.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: tokens.onSurface,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        meta,
                        maxLines: large ? 3 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: metaColor,
                          fontWeight: task.needsAttention || task.running
                              ? FontWeight.w500
                              : FontWeight.w400,
                        ),
                      ),
                      if (entry.controller.updating(task.id))
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Request in progress…',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      if (entry.controller.pendingNotice(task.id) != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Request outcome unknown',
                            style: Theme.of(
                              context,
                            ).textTheme.bodySmall?.copyWith(color: tokens.danger),
                          ),
                        ),
                    ],
                  ),
                ),
                if (showAgentBadge)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Tooltip(
                      message: 'Agent: ${entry.profileLabel}',
                      child: Semantics(
                        label: 'Agent: ${entry.profileLabel}',
                        child: ExcludeSemantics(
                          child: _ProfileSquare(
                            key: ValueKey(
                              'routine-badge-${entry.profileName}-${task.id}',
                            ),
                            profileName: entry.profileName,
                            profileLabel: entry.profileLabel,
                            isDefault: entry.isDefaultProfile,
                          ),
                        ),
                      ),
                    ),
                  ),
                TaskMenu(
                  task: task,
                  controller: entry.controller,
                  onEdit: onEdit,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileSquare extends StatelessWidget {
  const _ProfileSquare({
    super.key,
    required this.profileName,
    required this.profileLabel,
    required this.isDefault,
  });

  final String profileName;
  final String profileLabel;
  final bool isDefault;

  @override
  Widget build(BuildContext context) {
    final color =
        desktopProfileColor(profileName) ?? WingTokens.of(context).muted;
    final initial = profileLabel.trim().isEmpty
        ? profileName.characters.first.toUpperCase()
        : profileLabel.trim().characters.first.toUpperCase();
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .2),
        borderRadius: BorderRadius.circular(3),
      ),
      child: isDefault
          ? Icon(Icons.home_outlined, size: 14, color: color)
          : Text(
              initial,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
    );
  }
}
