import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:wing/core/theme/wing_icons.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/theme/wing_window_class.dart';
import 'package:wing/core/widgets/adaptive_inspector_pane.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import '../../models/profile_session_key.dart';
import '../../models/scheduled_task.dart';
import '../../services/scheduled_task_detail_session.dart';
import '../../services/scheduled_tasks_controller.dart';
import '../../widgets/activity/activity_detail_actions.dart';
import '../../widgets/selection_viewport.dart';
import 'admin_scheduled_task_editor_page.dart';
import 'admin_widgets.dart';
import 'scheduled_task_widgets.dart';

class AdminScheduledTaskDetailPage extends StatefulWidget {
  const AdminScheduledTaskDetailPage({
    super.key,
    required this.controller,
    required this.initial,
    required this.onOpenSession,
    this.onInvestigate,
    this.inspectorOpenListenable,
    this.onToggleInspector,
  });
  final ScheduledTasksController controller;
  final ScheduledTask initial;
  final Future<void> Function(ProfileSessionKey) onOpenSession;
  final ValueChanged<ScheduledTaskInvestigationRequest>? onInvestigate;
  final ValueListenable<bool>? inspectorOpenListenable;
  final VoidCallback? onToggleInspector;
  @override
  State<AdminScheduledTaskDetailPage> createState() =>
      _AdminScheduledTaskDetailPageState();
}

enum _RunTraceEntryKind { tool, assistant }

class _RunTraceEntry {
  const _RunTraceEntry({
    required this.kind,
    required this.label,
    required this.text,
  });

  final _RunTraceEntryKind kind;
  final String label;
  final String text;
}

class _RunTraceState {
  const _RunTraceState({
    this.loading = false,
    this.unavailable = false,
    this.entries = const [],
    this.summary = '',
  });

  final bool loading;
  final bool unavailable;
  final List<_RunTraceEntry> entries;
  final String summary;

  bool get hasContent => entries.isNotEmpty || summary.isNotEmpty;
}

class _AdminScheduledTaskDetailPageState
    extends State<AdminScheduledTaskDetailPage>
    with WidgetsBindingObserver {
  ScheduledTasksController get controller => widget.controller;
  late final session = ScheduledTaskDetailSession(
    controller,
    widget.initial,
    isVisible: () => mounted && ModalRoute.of(context)?.isCurrent == true,
    onOpenSession: widget.onOpenSession,
  );
  bool _localInspectorOpen = true;
  String? _selectedRunId;
  final Map<String, _RunTraceState> _runTraces = {};
  final Set<String> _scheduledTraceLoads = {};
  int _traceGeneration = 0;

  ScheduledTaskDetailState get state => session.state;
  List<TaskRun>? get runs => state.history;
  String? get runError => state.error;
  bool get loading => state.loading;
  bool get opening => state.opening;
  bool get _isInspectorOpen =>
      widget.inspectorOpenListenable?.value ?? _localInspectorOpen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) session.refresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    session.resumed(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    _traceGeneration++;
    session.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _toggleInspector() {
    if (widget.onToggleInspector != null) {
      widget.onToggleInspector!();
    } else {
      setState(() => _localInspectorOpen = !_localInspectorOpen);
    }
  }

  Future<void> refresh() {
    _traceGeneration++;
    _runTraces.clear();
    _scheduledTraceLoads.clear();
    return session.refresh();
  }

  TaskRun? _resolveSelectedRun(List<TaskRun>? history) {
    if (history == null || history.isEmpty) return null;
    if (_selectedRunId != null) {
      final match = history.where((r) => r.id == _selectedRunId).firstOrNull;
      if (match != null) return match;
    }
    return history.first;
  }

  void _selectRun(TaskRun run) {
    if (_selectedRunId != run.id) {
      setState(() => _selectedRunId = run.id);
    }
    if (run.isConversation) {
      _scheduleTraceIfNeeded(run);
    }
  }

  void _scheduleTraceIfNeeded(TaskRun run) {
    if (!run.isConversation ||
        _runTraces.containsKey(run.id) ||
        _scheduledTraceLoads.contains(run.id)) {
      return;
    }
    _scheduledTraceLoads.add(run.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_loadRunTrace(run));
    });
  }

  Future<void> _loadRunTrace(TaskRun run) async {
    final generation = _traceGeneration;
    if (_runTraces[run.id]?.loading == true) return;
    setState(() {
      _runTraces[run.id] = const _RunTraceState(loading: true);
    });
    try {
      final response = await controller.readRunMessages(run);
      if (!mounted || generation != _traceGeneration) return;
      final parsed = _parseRunTrace(response['messages']);
      setState(() {
        _runTraces[run.id] = parsed;
      });
    } catch (_) {
      if (!mounted || generation != _traceGeneration) return;
      setState(() {
        _runTraces[run.id] = const _RunTraceState(unavailable: true);
      });
    }
  }

  static _RunTraceState _parseRunTrace(Object? rawMessages) {
    if (rawMessages is! List) {
      return const _RunTraceState(unavailable: true);
    }
    final rows = <Map<String, dynamic>>[
      for (final item in rawMessages)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
    if (rows.isEmpty) {
      return const _RunTraceState(unavailable: true);
    }
    if (rows.every((row) => row['id'] is num)) {
      rows.sort(
        (a, b) => (a['id'] as num).compareTo(b['id'] as num),
      );
    }

    final toolNamesByCallId = <String, String>{};
    for (final row in rows) {
      if (row['role'] == 'assistant' && row['tool_calls'] is List) {
        for (final call in row['tool_calls'] as List) {
          if (call is! Map) continue;
          final callId = call['id']?.toString();
          final fn = call['function'];
          final name = (fn is Map ? fn['name'] : call['name'])?.toString();
          if (callId != null &&
              callId.isNotEmpty &&
              name != null &&
              name.isNotEmpty) {
            toolNamesByCallId[callId] = name;
          }
        }
      }
    }

    final entries = <_RunTraceEntry>[];
    String latestAssistantText = '';
    final seenToolResults = <String>{};

    for (final row in rows) {
      final role = row['role']?.toString().toLowerCase() ?? '';
      final text = _extractMessageText(row['content']).trim();
      if (role == 'tool') {
        final callId = row['tool_call_id']?.toString();
        if (callId != null && callId.isNotEmpty) {
          seenToolResults.add(callId);
        }
        final toolName =
            (row['tool_name'] ??
                    row['name'] ??
                    (callId == null ? null : toolNamesByCallId[callId]))
                ?.toString()
                .trim();
        entries.add(
          _RunTraceEntry(
            kind: _RunTraceEntryKind.tool,
            label: toolName == null || toolName.isEmpty ? 'Tool' : toolName,
            text: _compactSnippet(text, maxChars: 180),
          ),
        );
      } else if (role == 'assistant') {
        if (row['tool_calls'] is List) {
          for (final call in row['tool_calls'] as List) {
            if (call is! Map) continue;
            final callId = call['id']?.toString();
            final fn = call['function'];
            final name = (fn is Map ? fn['name'] : call['name'])
                ?.toString()
                .trim();
            final hasToolResultLater =
                callId != null &&
                rows.any(
                  (r) =>
                      r['role'] == 'tool' &&
                      r['tool_call_id']?.toString() == callId,
                );
            if (!hasToolResultLater && name != null && name.isNotEmpty) {
              entries.add(
                _RunTraceEntry(
                  kind: _RunTraceEntryKind.tool,
                  label: name,
                  text: '',
                ),
              );
            }
          }
        }
        if (text.isNotEmpty) {
          latestAssistantText = text;
          entries.add(
            _RunTraceEntry(
              kind: _RunTraceEntryKind.assistant,
              label: 'Assistant',
              text: text,
            ),
          );
        }
      }
    }

    if (entries.isEmpty && latestAssistantText.isEmpty) {
      return const _RunTraceState(unavailable: true);
    }

    // Keep trace compact for the docked inspector pane.
    final boundedEntries = entries.length > 12
        ? entries.sublist(entries.length - 12)
        : entries;
    return _RunTraceState(
      entries: List.unmodifiable(boundedEntries),
      summary: latestAssistantText,
    );
  }

  static String _extractMessageText(Object? content) {
    if (content is String) return content;
    if (content is List) {
      final buffer = StringBuffer();
      for (final part in content) {
        if (part is String) {
          if (buffer.isNotEmpty) buffer.writeln();
          buffer.write(part);
        } else if (part is Map) {
          final text = part['text'] ?? part['content'];
          if (text is String && text.isNotEmpty) {
            if (buffer.isNotEmpty) buffer.writeln();
            buffer.write(text);
          }
        }
      }
      return buffer.toString();
    }
    return '';
  }

  static String _compactSnippet(String text, {int maxChars = 180}) {
    final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.length <= maxChars) return normalized;
    return '${normalized.substring(0, maxChars - 1)}…';
  }

  String _copyableRunOutput(
    ScheduledTask task,
    TaskRun? run,
    _RunTraceState? trace,
  ) {
    if (run == null) return task.error;
    if (run.isScriptOutput) {
      return run.preview.isNotEmpty ? run.preview : task.error;
    }
    if (trace != null && trace.hasContent) {
      if (trace.summary.isNotEmpty) return trace.summary;
      return trace.entries
          .map((e) => e.text.isEmpty ? e.label : '${e.label}: ${e.text}')
          .join('\n');
    }
    if (run.preview.isNotEmpty) return run.preview;
    return task.error;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.inspectorOpenListenable == null
        ? session
        : Listenable.merge([session, widget.inspectorOpenListenable!]),
    builder: (context, _) {
      final task = state.task;
      final missing = state.missing;
      final toggle = controller.toggleChoice(task);
      final cancel = controller.actionChoice(task, TaskAction.cancel);
      final trigger = controller.actionChoice(task, TaskAction.trigger)!;
      final theme = Theme.of(context);
      final supportsInspector = WingWindowLayout.of(context).supportsInspector;
      final showInspector = supportsInspector && _isInspectorOpen;
      final selectedRun = _resolveSelectedRun(runs);
      if (showInspector && selectedRun != null && selectedRun.isConversation) {
        _scheduleTraceIfNeeded(selectedRun);
      }

      final detailPage = TaskPage(
        title: 'Task details',
        scope: controller.repository.profile.label,
        actions: [
          if (supportsInspector)
            AdaptiveInspectorToggleButton(
              open: _isInspectorOpen,
              onToggle: _toggleInspector,
              tooltip: _isInspectorOpen
                  ? 'Hide schedule & run inspector'
                  : 'Show schedule & run inspector',
            ),
          if (!missing)
            TaskMenu(
              task: task,
              controller: controller,
              showStopProgress: false,
              onEdit: () => adminPushProfile(
                context,
                controller.repository.profile,
                (context, profile) => AdminTaskRoute(
                  profile: profile,
                  acquireController: controller.acquireLease,
                  title: 'Edit task',
                  taskId: task.id,
                  builder: (controller, selectedTask) =>
                      AdminScheduledTaskEditorPage(
                        controller: controller,
                        original: selectedTask,
                      ),
                ),
              ),
            ),
        ],
        bottom: missing && !controller.stopping(task.id)
            ? null
            : Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (controller.updating(task.id))
                    SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: theme.colorScheme.primary,
                        semanticsLabel: 'Updating task',
                        value: MediaQuery.disableAnimationsOf(context)
                            ? .75
                            : null,
                      ),
                    ),
                  for (final choice
                      in missing ? [?cancel] : [?toggle, ?cancel, trigger])
                    StudioButtonPress(
                      child: IconButton.filledTonal(
                        tooltip: choice.label,
                        onPressed: choice.enabled
                            ? () => performTaskAction(
                                context,
                                controller,
                                task,
                                choice.kind,
                              )
                            : null,
                        icon:
                            choice.kind == TaskAction.cancel &&
                                controller.stopping(task.id)
                            ? const TaskStopProgress()
                            : Icon(switch (choice.kind) {
                                TaskAction.pause => Icons.pause_rounded,
                                TaskAction.cancel => Icons.stop_rounded,
                                TaskAction.trigger => Icons.bolt_outlined,
                                _ => Icons.play_arrow_rounded,
                              }),
                      ),
                    ),
                ],
              ),
        child: StudioRefresh(
          available: true,
          label: 'Loading runs',
          onRefresh: refresh,
          child: ListView(
            key: const ValueKey('task-detail-scroll'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              Text(
                task.title,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 12),
              TaskStatus(
                task,
                confirmed:
                    !missing &&
                    controller.checkedAt != null &&
                    controller.error == null,
              ),
              const SizedBox(height: 24),
              if (missing)
                const TaskMessage(
                  'This task is no longer in the schedule. One-time tasks may be removed after their final run. Recent runs remain below.',
                ),
              if (controller.error != null)
                TaskMessage(controller.error!, error: true),
              if (controller.notice != null) TaskMessage(controller.notice!),
              TaskUncertainty(controller: controller, id: task.id),
              if (!missing)
                TaskSurface(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.nextRunHeading,
                          style: TextStyle(
                            fontSize: 12,
                            letterSpacing: 1.2,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          task.nextRunText ?? taskTime(context, task.nextRun),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          task.scheduleLabel,
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 16),
                        const Divider(height: 1),
                        const SizedBox(height: 16),
                        Text(
                          'Run times use your phone’s timezone. Schedule timezone: ${task.timezoneLabel}. Pause changes future runs; Stop cancels the current run.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              if (task.error.isNotEmpty)
                TaskSection(
                  task.needsAttention
                      ? 'Last run needs attention'
                      : 'Last run outcome',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          if (widget.onInvestigate != null &&
                              task.needsAttention)
                            AdminAskHermesButton(
                              label: 'Ask ${task.profileName}',
                              onPressed: () => widget.onInvestigate!(
                                ScheduledTaskInvestigationRequest(
                                  owner: controller.repository.profile.scope,
                                  task: task,
                                ),
                              ),
                            ),
                          ToolDetailCopyButton(
                            label: task.needsAttention
                                ? 'Copy task error'
                                : 'Copy run outcome',
                            text: task.error,
                          ),
                        ],
                      ),
                      TaskMessage(task.error, error: task.needsAttention),
                    ],
                  ),
                ),
              TaskSection(
                'Task',
                child: viewportSelection(
                  SelectableText(task.instructionsDisplay, selectionWidthStyle: .tight),
                ),
              ),
              TaskSection(
                'Details',
                child: TaskSurface(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _fact('Results', task.destinationsDisplay),
                        _fact('Output wrapping', task.outputWrapping.label),
                        _fact('Model', task.modelDisplay),
                        _fact('Missed runs', task.catchUpLabel),
                        if (task.schedule['kind'] == 'cron')
                          _fact('Late-run window', task.graceLabel),
                        if (task.latestExecution case final execution?)
                          _fact(
                            'Latest attempt',
                            '${execution.label}${execution.reason.isEmpty ? '' : ': ${execution.reason}'}',
                          ),
                        _fact(
                          'Last run',
                          task.lastRun == null
                              ? 'No recorded run'
                              : taskTime(context, task.lastRun),
                        ),
                        if (task.text('script').isNotEmpty)
                          _fact('Server script', task.text('script')),
                        if (task.skills.isNotEmpty)
                          _fact('Skills', task.skills.join(', ')),
                        if (task.contextFrom.isNotEmpty)
                          _fact('Context from', task.contextFrom.join(', ')),
                      ],
                    ),
                  ),
                ),
              ),
              TaskSection(
                'Recent runs',
                description: supportsInspector
                    ? 'Select a run to inspect its output or execution trace in the right pane.'
                    : 'Open conversation runs to read the chat. Script runs show their recorded status and output preview here.',
                child: StudioLoadingRegion(
                  available: state.history != null,
                  busy: loading,
                  label: 'Loading runs',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (runError != null)
                        TaskMessage(
                          runError!,
                          error: true,
                          action: StudioButtonPress(
                            child: TextButton(
                              onPressed: loading ? null : refresh,
                              child: const Text('Refresh runs'),
                            ),
                          ),
                        ),
                      if (runs?.isEmpty == true)
                        Text(
                          'No recorded runs yet.',
                          style: theme.textTheme.bodySmall,
                        ),
                      if (runs?.isNotEmpty == true)
                        TaskSurface(
                          child: Column(
                            children: [
                              for (var i = 0; i < runs!.length; i++) ...[
                                if (i > 0) const Divider(height: 1),
                                _runTile(
                                  runs![i],
                                  supportsInspector: supportsInspector,
                                  isSelected:
                                      supportsInspector &&
                                      selectedRun?.id == runs![i].id,
                                ),
                              ],
                            ],
                          ),
                        ),
                      if (state.canShowMore)
                        StudioButtonPress(
                          child: TextButton(
                            onPressed: loading ? null : session.showMore,
                            child: const Text('Show more runs'),
                          ),
                        ),
                      if (state.atLimit)
                        const Text('Showing the latest 100 runs.'),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      if (!supportsInspector) return detailPage;

      final splitContent = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: detailPage),
          if (showInspector) _buildInspectorPane(context, task, selectedRun),
        ],
      );

      if (widget.onToggleInspector != null) {
        return splitContent;
      }
      return AdaptiveInspectorShortcutScope(
        onToggle: _toggleInspector,
        child: splitContent,
      );
    },
  );

  Widget _buildInspectorPane(
    BuildContext context,
    ScheduledTask task,
    TaskRun? selectedRun,
  ) {
    final tokens = WingTokens.of(context);
    final trace = selectedRun == null ? null : _runTraces[selectedRun.id];
    final copyText = _copyableRunOutput(task, selectedRun, trace);
    final showTaskError =
        task.error.isNotEmpty &&
        (runs == null ||
            runs!.isEmpty ||
            selectedRun == null ||
            selectedRun.id == runs!.first.id);

    final runActions = <Widget>[
      if (copyText.isNotEmpty)
        ToolDetailCopyButton(
          key: const ValueKey('routine-inspector-copy-output'),
          label: selectedRun?.isScriptOutput == true
              ? 'Copy output'
              : 'Copy run output',
          text: copyText,
        ),
      if (selectedRun != null && selectedRun.isConversation)
        StudioButtonPress(
          child: IconButton(
            key: const ValueKey('routine-inspector-open-chat'),
            style: activityActionStyle,
            tooltip: 'Open full run chat',
            icon: const Icon(Icons.open_in_new, size: 16),
            onPressed: opening
                ? null
                : () => unawaited(session.open(selectedRun)),
          ),
        ),
      if (task.needsAttention && widget.onInvestigate != null)
        StudioButtonPress(
          child: IconButton(
            key: const ValueKey('routine-inspector-ask-agent'),
            style: activityActionStyle,
            tooltip: 'Ask ${task.profileName}',
            icon: const Icon(WingIcons.newChat, size: 16),
            onPressed: () => widget.onInvestigate!(
              ScheduledTaskInvestigationRequest(
                owner: controller.repository.profile.scope,
                task: task,
              ),
            ),
          ),
        ),
    ];

    return AdaptiveInspectorPane(
      key: const ValueKey('routine-inspector-pane'),
      title: 'Schedule & run',
      width: 320,
      onClose: _toggleInspector,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          AdaptiveInspectorSection(
            title: 'Schedule & delivery',
            child: AdaptiveInspectorCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdaptiveInspectorKeyValue(
                    label: 'Frequency',
                    value: task.scheduleLabel.isNotEmpty
                        ? task.scheduleLabel
                        : task.scheduleInput.isNotEmpty
                        ? task.scheduleInput
                        : '—',
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Timezone',
                    value: task.timezoneLabel,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Next run',
                    value: task.nextRunText ?? taskTime(context, task.nextRun),
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Last run',
                    value: task.lastRun == null
                        ? 'No recorded run'
                        : taskTime(context, task.lastRun),
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Delivery',
                    value: task.destinationsDisplay.isEmpty
                        ? 'Saved on server'
                        : task.destinationsDisplay,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Wrapping',
                    value: task.outputWrapping.label,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Missed runs',
                    value: task.catchUpLabel,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Profile',
                    value: controller.repository.profile.name,
                    showDivider: false,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          AdaptiveInspectorSection(
            title: 'Selected run',
            trailing: runActions.isEmpty
                ? null
                : Row(mainAxisSize: MainAxisSize.min, children: runActions),
            child: _buildSelectedRunBody(
              context,
              tokens: tokens,
              task: task,
              selectedRun: selectedRun,
              trace: trace,
              showTaskError: showTaskError,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedRunBody(
    BuildContext context, {
    required WingTokens tokens,
    required ScheduledTask task,
    required TaskRun? selectedRun,
    required _RunTraceState? trace,
    required bool showTaskError,
  }) {
    final theme = Theme.of(context);
    if (selectedRun == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (loading)
            AdaptiveInspectorCard(
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: tokens.accent,
                      value: MediaQuery.disableAnimationsOf(context)
                          ? 0.75
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Loading recent runs…',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ],
              ),
            )
          else
            AdaptiveInspectorCard(
              child: Text(
                'No recorded runs yet.',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
          if (showTaskError) ...[
            const SizedBox(height: 10),
            _buildErrorCallout(context, tokens, task),
          ],
        ],
      );
    }

    final kindLabel = selectedRun.isConversation
        ? 'Agent session'
        : selectedRun.isScriptOutput
        ? 'Script output'
        : 'Run record';
    final runTitle = selectedRun.title.isNotEmpty
        ? selectedRun.title
        : selectedRun.isConversation
        ? 'Task conversation'
        : selectedRun.isScriptOutput
        ? 'Script run'
        : 'Run record';

    return Column(
      key: ValueKey('routine-inspector-run-${selectedRun.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AdaptiveInspectorCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                runTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: tokens.onSurface,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _InspectorPill(
                    label: kindLabel,
                    color: selectedRun.isConversation
                        ? tokens.accent
                        : tokens.muted,
                  ),
                  if (selectedRun.active)
                    _InspectorPill(
                      key: const ValueKey('routine-inspector-active-badge'),
                      label: 'Active',
                      color: tokens.running,
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                taskTime(context, selectedRun.started),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        if (showTaskError) ...[
          const SizedBox(height: 10),
          _buildErrorCallout(context, tokens, task),
        ],
        const SizedBox(height: 10),
        if (selectedRun.isScriptOutput)
          _buildScriptOutputBox(context, tokens, selectedRun)
        else if (selectedRun.isConversation)
          _buildConversationTrace(context, tokens, selectedRun, trace)
        else
          AdaptiveInspectorCard(
            child: viewportSelection(
              SelectableText(
                selectedRun.preview.isNotEmpty
                    ? selectedRun.preview
                    : 'No recorded output for this run.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.onSurface,
                ),
                selectionWidthStyle: .tight,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildErrorCallout(
    BuildContext context,
    WingTokens tokens,
    ScheduledTask task,
  ) {
    final tone = task.needsAttention ? tokens.danger : tokens.muted;
    return Container(
      key: const ValueKey('routine-inspector-error-callout'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.08),
        borderRadius: WingRadius.control,
        border: Border.all(color: tone.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            task.needsAttention ? 'NEEDS ATTENTION' : 'LAST RUN OUTCOME',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
              color: tone,
            ),
          ),
          const SizedBox(height: 4),
          viewportSelection(
            SelectableText(
              task.error,
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: tokens.onSurface,
              ),
              selectionWidthStyle: .tight,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScriptOutputBox(
    BuildContext context,
    WingTokens tokens,
    TaskRun run,
  ) {
    final output = run.preview.isNotEmpty
        ? run.preview
        : 'No script output recorded.';
    return Container(
      key: const ValueKey('routine-inspector-script-output'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border.withValues(alpha: 0.85)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'SCRIPT OUTPUT',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                    color: tokens.muted,
                  ),
                ),
              ),
              if (run.preview.isNotEmpty)
                ToolDetailCopyButton(
                  key: const ValueKey('routine-inspector-copy-script'),
                  label: 'Copy output',
                  text: run.preview,
                ),
            ],
          ),
          const SizedBox(height: 6),
          viewportSelection(
            SelectableText(
              output,
              style: tokens.typography.mono.copyWith(
                fontSize: 12,
                height: 1.4,
                color: tokens.onSurface,
              ),
              selectionWidthStyle: .tight,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConversationTrace(
    BuildContext context,
    WingTokens tokens,
    TaskRun run,
    _RunTraceState? trace,
  ) {
    final theme = Theme.of(context);
    if (trace == null || trace.loading) {
      return AdaptiveInspectorCard(
        key: const ValueKey('routine-inspector-trace-loading'),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: tokens.accent,
                value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Loading execution trace…',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
          ],
        ),
      );
    }

    if (trace.hasContent) {
      return Column(
        key: const ValueKey('routine-inspector-trace'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < trace.entries.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildTraceEntryCard(context, tokens, trace.entries[i]),
          ],
        ],
      );
    }

    return AdaptiveInspectorCard(
      key: const ValueKey('routine-inspector-preview-fallback'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'RUN PREVIEW',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.5,
              color: tokens.muted,
            ),
          ),
          const SizedBox(height: 6),
          viewportSelection(
            SelectableText(
              run.preview.isNotEmpty
                  ? run.preview
                  : 'Open full run chat to view the full conversation.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.onSurface,
                height: 1.4,
              ),
              selectionWidthStyle: .tight,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTraceEntryCard(
    BuildContext context,
    WingTokens tokens,
    _RunTraceEntry entry,
  ) {
    final isTool = entry.kind == _RunTraceEntryKind.tool;
    return AdaptiveInspectorCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isTool ? Icons.build_outlined : Icons.chat_bubble_outline,
                size: 13,
                color: isTool ? tokens.muted : tokens.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: isTool ? 'monospace' : null,
                    color: isTool ? tokens.muted : tokens.accent,
                  ),
                ),
              ),
            ],
          ),
          if (entry.text.isNotEmpty) ...[
            const SizedBox(height: 5),
            viewportSelection(
              SelectableText(
                entry.text,
                style: isTool
                    ? tokens.typography.mono.copyWith(
                        fontSize: 11.5,
                        height: 1.35,
                        color: tokens.muted,
                      )
                    : TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: tokens.onSurface,
                      ),
                selectionWidthStyle: .tight,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _runTile(
    TaskRun run, {
    required bool supportsInspector,
    required bool isSelected,
  }) {
    final tokens = WingTokens.of(context);
    final tile = StudioButtonPress(
      child: ListTile(
        key: ValueKey('task-run-${run.id}'),
        selected: isSelected,
        selectedTileColor: tokens.accent.withValues(alpha: 0.10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: Icon(
          run.isConversation
              ? run.active
                    ? Icons.play_arrow_rounded
                    : Icons.chat_bubble_outline
              : Icons.description_outlined,
          size: 20,
          color: isSelected ? tokens.accent : null,
        ),
        title: Text(
          run.title.isNotEmpty
              ? run.title
              : run.isConversation
              ? 'Task conversation'
              : run.isScriptOutput
              ? 'Script run'
              : 'Run record',
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${run.isConversation
                  ? 'Conversation'
                  : run.isScriptOutput
                  ? 'Script output'
                  : 'Run record'} · ${taskTime(context, run.started)}${run.active ? ' · Active' : ''}',
            ),
            if (run.preview.isNotEmpty && !run.title.contains(run.preview)) ...[
              const SizedBox(height: 4),
              viewportSelection(SelectableText(run.preview, selectionWidthStyle: .tight)),
            ],
          ],
        ),
        trailing: supportsInspector
            ? Icon(
                Icons.chevron_right,
                size: 18,
                color: isSelected ? tokens.accent : tokens.muted,
              )
            : run.isConversation
            ? const Icon(Icons.chevron_right, size: 18)
            : null,
        onTap: supportsInspector
            ? () => _selectRun(run)
            : run.isConversation && !opening
            ? () => session.open(run)
            : null,
      ),
    );
    return tile;
  }

  Widget _fact(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        viewportSelection(SelectableText(value, selectionWidthStyle: .tight)),
      ],
    ),
  );
}

class _InspectorPill extends StatelessWidget {
  const _InspectorPill({
    super.key,
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(4),
      border: Border.all(color: color.withValues(alpha: 0.35)),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: color,
      ),
    ),
  );
}
