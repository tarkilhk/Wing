import 'selection_viewport.dart';
import 'studio_form_actions.dart';
import 'activity/activity_detail_actions.dart';
import 'studio_error.dart';
import 'package:flutter/material.dart';
import '../theme/wing_theme.dart';
import 'profile_transcript_disclosure.dart';
import 'tool_activity_details.dart';
import '../presentation/tool_activity_details.dart';

import '../models/session_control.dart';
import '../services/profile_supervision_session.dart';

/// Displays the server-owned goal for one captured chat and its supported
/// controls. The containing screen decides whether an empty panel is shown.
class ProfileGoalPanel extends StatefulWidget {
  final ProfileSupervisionSession session;
  final bool initiallyExpanded;
  final Future<bool> Function(SessionGoal goal, String text)? onEditGoal;
  final Future<void> Function(SessionGoal goal)? onContinueGoal;
  final Future<void> Function(SessionGoal goal)? onDismissStaleGoal;
  final Future<void> Function(SessionControlAction action)? onControl;
  final bool sessionBusy;
  final DateTime Function()? now;

  const ProfileGoalPanel({
    super.key,
    required this.session,
    this.initiallyExpanded = false,
    this.onEditGoal,
    this.onContinueGoal,
    this.onDismissStaleGoal,
    this.onControl,
    this.sessionBusy = false,
    this.now,
  });

  @override
  State<ProfileGoalPanel> createState() => _ProfileGoalPanelState();
}

class _ProfileGoalPanelState extends State<ProfileGoalPanel> {
  bool _requested = false;
  late bool _expanded = widget.initiallyExpanded;
  bool _continuing = false;
  bool _dismissing = false;
  final _criterionDraft = TextEditingController();
  final _editors = <GoalCriterionEditor>{};

  @override
  void dispose() {
    for (final editor in _editors) {
      editor.dispose();
    }
    _criterionDraft.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _requestRefresh();
  }

  @override
  void didUpdateWidget(ProfileGoalPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      for (final editor in _editors) {
        editor.dispose();
      }
      _editors.clear();
      _requested = false;
      _criterionDraft.clear();
      _requestRefresh();
    }
  }

  void _requestRefresh() {
    if (_requested) return;
    _requested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await widget.session.refreshControl();
      } catch (_) {
        // The controller retains the error for the panel.
      }
    });
  }

  Future<void> _refresh() async {
    try {
      await widget.session.refreshControl();
    } catch (_) {
      // The controller retains the error for the panel.
    }
  }

  Future<void> _run(SessionControlAction action) async {
    try {
      if (widget.onControl != null) {
        await widget.onControl!(action);
      } else {
        await widget.session.control(action);
      }
    } catch (_) {
      // The controller retains the error and notice for the panel.
    }
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  Future<void> _editGoal(SessionGoal goal) async {
    final onEditGoal = widget.onEditGoal;
    if (onEditGoal == null) return;
    final session = widget.session;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _EditGoalDialog(
        session: session,
        goal: goal,
        onSave: (text) => onEditGoal(goal, text),
      ),
    );
  }

  Future<void> _continueGoal(SessionGoal goal) async {
    if (_continuing) return;
    setState(() => _continuing = true);
    try {
      if (widget.onContinueGoal != null) {
        await widget.onContinueGoal!(goal);
      } else if (widget.onControl != null) {
        await widget.onControl!(SessionControlAction.goalResume);
      } else {
        await widget.session.control(SessionControlAction.goalResume);
      }
    } catch (_) {
      // The controller retains the error and notice for the panel.
    } finally {
      if (mounted) setState(() => _continuing = false);
    }
  }

  Future<void> _dismissStaleGoal(SessionGoal goal) async {
    if (_dismissing) return;
    setState(() => _dismissing = true);
    try {
      if (widget.onDismissStaleGoal != null) {
        await widget.onDismissStaleGoal!(goal);
      } else if (widget.onControl != null) {
        await widget.onControl!(SessionControlAction.goalClear);
      } else {
        await widget.session.control(SessionControlAction.goalClear);
      }
    } catch (_) {
      // The controller retains the error and notice for the panel.
    } finally {
      if (mounted) setState(() => _dismissing = false);
    }
  }

  Future<void> _addCriterion() async {
    final session = widget.session;
    final editor = session.editCriterion();
    _editors.add(editor);
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AddCriterionDialog(
          session: session,
          editor: editor,
          initialText: _criterionDraft.text,
          onDraftChanged: (value) {
            if (mounted && identical(widget.session, session)) {
              _criterionDraft.text = value;
            }
          },
          onAccepted: () {
            if (mounted && identical(widget.session, session)) {
              _criterionDraft.clear();
            }
          },
        ),
      );
    } finally {
      editor.dispose();
      _editors.remove(editor);
    }
  }

  Future<void> _removeCriterion(int index, String text) async {
    final session = widget.session;
    final review = session.reviewCriteria(index: index);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        scrollable: true,
        title: Text('Remove criterion ${index + 1}?'),
        content: Text(text),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.pop(context, false),
            onConfirm: () => Navigator.pop(context, true),
            confirmLabel: 'Remove criterion',
            confirmIcon: Icons.delete_outline,
            destructive: true,
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !identical(widget.session, session)) {
      return;
    }
    if (!review.current) {
      await _showCriteriaChanged();
      return;
    }
    final accepted = await session.applyCriteriaReview(review);
    if (!accepted &&
        mounted &&
        identical(widget.session, session) &&
        !review.current) {
      await _showCriteriaChanged();
    }
  }

  Future<void> _clearCriteria() async {
    final session = widget.session;
    final review = session.reviewCriteria();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        scrollable: true,
        title: const Text('Clear all criteria?'),
        content: const Text('This removes every criterion from this goal.'),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.pop(context, false),
            onConfirm: () => Navigator.pop(context, true),
            confirmLabel: 'Clear criteria',
            confirmIcon: Icons.delete_outline,
            destructive: true,
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !identical(widget.session, session)) {
      return;
    }
    if (!review.current) {
      await _showCriteriaChanged();
      return;
    }
    final accepted = await session.applyCriteriaReview(review);
    if (!accepted &&
        mounted &&
        identical(widget.session, session) &&
        !review.current) {
      await _showCriteriaChanged();
    }
  }

  Future<void> _showCriteriaChanged() => showDialog<void>(
    context: context,
    builder: (context) => StudioDialog(
      title: const Text('Criteria changed'),
      content: const Text(
        'Hermes updated these criteria. Review the refreshed list before trying again.',
      ),
      actions: [
        StudioButtonPress(
          child: IconButton(
            tooltip: 'Close criteria notice',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ),
      ],
    ),
  );

  Future<void> _clear() async {
    final session = widget.session;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        title: const Text('Clear goal?'),
        content: const Text('This clears the goal on the Hermes server.'),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.pop(context, false),
            onConfirm: () => Navigator.pop(context, true),
            confirmLabel: 'Clear goal',
            confirmIcon: Icons.delete_outline,
            destructive: true,
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && identical(widget.session, session)) {
      await _run(SessionControlAction.goalClear);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final chat = widget.session.state;
      final snapshot = chat.sessionControl;
      final goal = snapshot?.goal;
      final working =
          _continuing ||
          _dismissing ||
          chat.actionBusy ||
          chat.sessionControlLoading ||
          chat.sessionControlWorking;
      final error = chat.sessionControlError;
      final freshSnapshot =
          snapshot != null &&
          goal != null &&
          error == null &&
          !chat.sessionControlLoading;
      final stale =
          freshSnapshot &&
          goal.isStaleAt(_now(), sessionBusy: widget.sessionBusy);
      final showCollapsedContinue =
          !_expanded && freshSnapshot && goal.isBudgetExhausted;
      final showCollapsedDismiss = !_expanded && stale;
      final collapsedTrailing = showCollapsedContinue || showCollapsedDismiss
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showCollapsedContinue)
                  ActivityDetailAction(
                    key: const ValueKey('goal-continue-action'),
                    busy: _continuing,
                    onPressed: working ? null : () => _continueGoal(goal),
                    icon: Icons.play_arrow,
                    label: goal.maxTurns > 0
                        ? 'Continue goal (+${goal.maxTurns} turns)'
                        : 'Continue goal',
                  ),
                if (showCollapsedDismiss)
                  ActivityDetailAction(
                    key: const ValueKey('goal-dismiss-stale-action'),
                    busy: _dismissing,
                    onPressed: working ? null : () => _dismissStaleGoal(goal),
                    icon: Icons.close,
                    label: 'Dismiss stale goal',
                  ),
              ],
            )
          : null;
      return ProfileTranscriptDisclosure(
        key: ValueKey(('goal', chat.key)),
        initiallyExpanded: widget.initiallyExpanded,
        maintainState: false,
        icon: Icons.track_changes_outlined,
        label: 'Goal',
        summary: Text(_summary(goal, chat.sessionControlNotice, stale: stale)),
        trailing: collapsedTrailing,
        onExpansionChanged: (expanded) => setState(() => _expanded = expanded),
        childrenPadding: EdgeInsets.zero,
        children: [
          if (error != null)
            StudioRetryNotice(
              message: error,
              busy: chat.sessionControlLoading,
              onRetry: working ? null : _refresh,
            ),
          if (goal == null && error == null)
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('Hermes has no active goal for this chat.'),
            ),
          if (goal != null)
            ActivityDetailsCard(
              children: [
                _GoalDetails(goal: goal),
                _CriteriaSection(
                  goal: goal,
                  disabled: working,
                  onAdd: _addCriterion,
                  onRemove: _removeCriterion,
                  onClear: _clearCriteria,
                ),
                ActivityDetailStatus(
                  label: goal.status == SessionGoalStatus.done
                      ? 'Completed'
                      : _statusLabel(goal.status),
                  icon: goal.status == SessionGoalStatus.active
                      ? Icons.timelapse_outlined
                      : goal.status == SessionGoalStatus.paused
                      ? Icons.pause_circle_outline
                      : Icons.check_circle_outline,
                  contextFacts: [
                    '${goal.turnsUsed}/${goal.maxTurns} turns',
                    if (stale) 'Stale',
                  ],
                  actions: [
                    _GoalActions(
                      goal: goal,
                      actions: chat.goalActions,
                      disabled: working,
                      stale: stale,
                      continuing: _continuing,
                      dismissing: _dismissing,
                      onEdit:
                          widget.onEditGoal != null &&
                              goal.status != SessionGoalStatus.done
                          ? () => _editGoal(goal)
                          : null,
                      onContinue: goal.isBudgetExhausted
                          ? () => _continueGoal(goal)
                          : null,
                      onDismissStale: stale
                          ? () => _dismissStaleGoal(goal)
                          : null,
                      onAction: _run,
                      onClear: _clear,
                    ),
                  ],
                ),
              ],
            ),
          if (error == null)
            Align(
              alignment: Alignment.centerRight,
              child: ActivityDetailAction(
                busy: chat.sessionControlLoading,
                onPressed: working ? null : _refresh,
                icon: Icons.refresh,
                label: 'Refresh',
              ),
            ),
          if (chat.sessionControlNotice case final notice?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(notice),
            ),
        ],
      );
    },
  );

  static String _summary(
    SessionGoal? goal,
    String? notice, {
    bool stale = false,
  }) {
    if (goal == null) return notice ?? 'Server state';
    return [
      _statusLabel(goal.status),
      '${goal.turnsUsed}/${goal.maxTurns} turns',
      if (stale) 'Stale',
    ].join(' · ');
  }

  static String _statusLabel(SessionGoalStatus status) => switch (status) {
    SessionGoalStatus.active => 'Active',
    SessionGoalStatus.done => 'Done',
    SessionGoalStatus.paused => 'Paused',
  };
}

class _AddCriterionDialog extends StatefulWidget {
  final ProfileSupervisionSession session;
  final GoalCriterionEditor editor;
  final String initialText;
  final ValueChanged<String> onDraftChanged;
  final VoidCallback onAccepted;

  const _AddCriterionDialog({
    required this.session,
    required this.editor,
    required this.initialText,
    required this.onDraftChanged,
    required this.onAccepted,
  });

  @override
  State<_AddCriterionDialog> createState() => _AddCriterionDialogState();
}

class _AddCriterionDialogState extends State<_AddCriterionDialog> {
  late final TextEditingController _draft;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _draft = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      final accepted = await widget.editor.submit(_draft.text);
      if (!mounted) return;
      if (accepted) {
        widget.onAccepted();
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final working =
          _adding ||
          widget.session.state.actionBusy ||
          widget.session.state.sessionControlLoading ||
          widget.session.state.sessionControlWorking;
      return PopScope(
        canPop: !working,
        child: StudioDialog(
          scrollable: true,
          title: const Text('Add criterion'),
          content: viewportSelection(
            TextField(
              key: const ValueKey('goal-criterion-draft'),
              controller: _draft,
              enabled: !working,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'Criterion',
                hintText: 'What must be true before this goal is done?',
                errorText: widget.editor.error,
                alignLabelWithHint: true,
                border: const OutlineInputBorder(
                  borderRadius: WingRadius.control,
                ),
              ),
              onChanged: (value) {
                widget.onDraftChanged(value);
                setState(() {});
              },
              selectionWidthStyle: .tight,
            ),
          ),
          actions: [
            StudioFormActions(
              onCancel: working ? null : () => Navigator.pop(context),
              onConfirm: working || !widget.editor.canSubmit(_draft.text)
                  ? null
                  : _add,
              confirmLabel: 'Add criterion',
              busy: _adding,
              progressLabel: 'Adding criterion',
            ),
          ],
        ),
      );
    },
  );
}

class _GoalDetails extends StatelessWidget {
  final SessionGoal goal;

  const _GoalDetails({required this.goal});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ActivityDetailSection(
        block: ToolDetailBlock(
          label: 'Objective',
          text: goal.title,
          copyable: true,
        ),
      ),
      _Field(label: 'Outcome', value: goal.contract.outcome),
      _Field(label: 'Verification', value: goal.contract.verification),
      _Field(label: 'Constraints', value: goal.contract.constraints),
      _Field(label: 'Boundaries', value: goal.contract.boundaries),
      _Field(label: 'Stop when', value: goal.contract.stopWhen),
      for (var index = 0; index < goal.gates.length; index++)
        ActivityDetailSection(
          block: ToolDetailBlock(
            label: 'Verification gate ${index + 1}',
            role: ToolDetailRole.command,
            format: ToolDetailFormat.source,
            text: goal.gates[index].command,
            copyable: true,
          ),
          facts: [
            '${goal.gates[index].attempts} attempts',
            '${goal.gates[index].maxRetries} retries allowed',
            '${goal.gates[index].timeoutSeconds}s timeout',
            goal.gates[index].lastExitCode == null
                ? goal.gates[index].attempts == 0
                      ? 'Not run'
                      : 'Exit code not supplied'
                : 'Exit ${goal.gates[index].lastExitCode}',
          ],
        ),
      if (goal.pausedReason case final reason?)
        _Field(label: 'Paused', value: reason, copyable: false),
      if (goal.lastReason case final reason?)
        ActivityDetailSection(
          block: ToolDetailBlock(
            label: 'Latest decision',
            text: reason,
            copyable: false,
          ),
          facts: [
            if (goal.lastVerdict case final verdict?) _verdictText(verdict),
          ],
        )
      else if (goal.lastVerdict case final verdict?)
        ActivityDetailFacts(facts: ['Last verdict: ${_verdictText(verdict)}']),
      if (goal.waitBarrier case final barrier?)
        ActivityDetailStatus(
          label: 'Waiting',
          icon: Icons.schedule_outlined,
          contextFacts: [_barrierText(context, barrier)],
        ),
    ],
  );

  String _barrierText(BuildContext context, SessionGoalWaitBarrier barrier) {
    if (barrier.type == SessionGoalWaitType.until) {
      final local = DateTime.fromMillisecondsSinceEpoch(
        (barrier.untilAt! * 1000).round(),
      ).toLocal();
      final material = MaterialLocalizations.of(context);
      final time = material.formatTimeOfDay(TimeOfDay.fromDateTime(local));
      return '${barrier.reason} (until ${material.formatFullDate(local)} $time)';
    }
    return switch (barrier.type) {
      SessionGoalWaitType.session =>
        '${barrier.reason} (session ${barrier.sessionTarget})',
      SessionGoalWaitType.pid =>
        '${barrier.reason} (process ${barrier.processId})',
      SessionGoalWaitType.until => barrier.reason,
    };
  }

  static String _verdictText(SessionGoalVerdict verdict) => switch (verdict) {
    SessionGoalVerdict.blocked => 'Blocked',
    SessionGoalVerdict.continueRunning => 'Continue',
    SessionGoalVerdict.done => 'Done',
    SessionGoalVerdict.skipped => 'Skipped',
    SessionGoalVerdict.wait => 'Waiting',
  };
}

class _Field extends StatelessWidget {
  final String label;
  final String value;
  final bool copyable;

  const _Field({
    required this.label,
    required this.value,
    this.copyable = true,
  });

  @override
  Widget build(BuildContext context) => value.trim().isEmpty
      ? const SizedBox.shrink()
      : ActivityDetailSection(
          block: ToolDetailBlock(label: label, text: value, copyable: copyable),
        );
}

class _CriteriaSection extends StatelessWidget {
  final SessionGoal goal;
  final bool disabled;
  final Future<void> Function() onAdd;
  final Future<void> Function(int index, String text) onRemove;
  final Future<void> Function() onClear;

  const _CriteriaSection({
    required this.goal,
    required this.disabled,
    required this.onAdd,
    required this.onRemove,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ActivityDetailStatus(
        label: 'Criteria (${goal.subgoals.length})',
        icon: Icons.checklist_outlined,
        actions: [
          ActivityDetailAction(
            label: 'Add criterion',
            icon: Icons.add,
            onPressed: disabled ? null : onAdd,
          ),
          if (goal.subgoals.isNotEmpty)
            ActivityDetailAction(
              label: 'Clear criteria',
              icon: Icons.clear_all,
              onPressed: disabled ? null : onClear,
            ),
        ],
      ),
      for (var index = 0; index < goal.subgoals.length; index++)
        ActivityDetailSection(
          copyable: false,
          viewable: false,
          block: ToolDetailBlock(
            label: 'Criterion ${index + 1}',
            text: goal.subgoals[index],
          ),
          actions: [
            ActivityDetailAction(
              label: 'Remove criterion ${index + 1}',
              icon: Icons.close,
              onPressed: disabled
                  ? null
                  : () => onRemove(index, goal.subgoals[index]),
            ),
          ],
        ),
    ],
  );
}

class _EditGoalDialog extends StatefulWidget {
  final ProfileSupervisionSession session;
  final SessionGoal goal;
  final Future<bool> Function(String text) onSave;

  const _EditGoalDialog({
    required this.session,
    required this.goal,
    required this.onSave,
  });

  @override
  State<_EditGoalDialog> createState() => _EditGoalDialogState();
}

class _EditGoalDialogState extends State<_EditGoalDialog> {
  late final TextEditingController _draft;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _draft = TextEditingController(text: widget.goal.title);
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  bool _sameRound(SessionGoal? live) {
    if (live == null || live.status == SessionGoalStatus.done) return false;
    if (live.title != widget.goal.title) return false;
    return widget.goal.createdAt == null ||
        live.createdAt == null ||
        live.createdAt == widget.goal.createdAt;
  }

  bool _canSave(SessionGoal? live) {
    final trimmed = _draft.text.trim();
    return trimmed.isNotEmpty &&
        trimmed != widget.goal.title.trim() &&
        widget.session.active &&
        _sameRound(live);
  }

  Future<void> _save() async {
    if (_saving) return;
    final trimmed = _draft.text.trim();
    if (!_canSave(widget.session.state.sessionControl?.goal)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final accepted = await widget.onSave(trimmed);
      if (!mounted) return;
      if (accepted) {
        Navigator.pop(context);
      } else {
        setState(
          () => _error = 'Goal could not be updated. Review it and try again.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is StateError
            ? error.message.toString()
            : 'Goal could not be updated. Review it and try again.',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final state = widget.session.state;
      final live = state.sessionControl?.goal;
      final roundChanged = !widget.session.active || !_sameRound(live);
      final working =
          _saving ||
          state.actionBusy ||
          state.sessionControlLoading ||
          state.sessionControlWorking;
      final errorText = roundChanged
          ? 'Goal changed. Close this dialog and review the goal.'
          : _error;
      return PopScope(
        canPop: !working,
        child: StudioDialog(
          scrollable: true,
          title: const Text('Edit goal'),
          content: viewportSelection(
            TextField(
              key: const ValueKey('goal-edit-draft'),
              controller: _draft,
              enabled: !working,
              autofocus: true,
              minLines: 2,
              maxLines: 6,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                labelText: 'Objective',
                hintText: 'Describe the goal objective',
                errorText: errorText,
                alignLabelWithHint: true,
                border: const OutlineInputBorder(
                  borderRadius: WingRadius.control,
                ),
              ),
              onChanged: (_) => setState(() {}),
              selectionWidthStyle: .tight,
            ),
          ),
          actions: [
            StudioFormActions(
              onCancel: working ? null : () => Navigator.pop(context),
              onConfirm: working || !_canSave(live) ? null : _save,
              confirmLabel: 'Save goal',
              busy: _saving,
              progressLabel: 'Saving goal',
            ),
          ],
        ),
      );
    },
  );
}

class _GoalActions extends StatelessWidget {
  final SessionGoal goal;
  final List<SessionControlAction> actions;
  final bool disabled;
  final bool stale;
  final bool continuing;
  final bool dismissing;
  final Future<void> Function()? onEdit;
  final Future<void> Function()? onContinue;
  final Future<void> Function()? onDismissStale;
  final Future<void> Function(SessionControlAction) onAction;
  final Future<void> Function() onClear;

  const _GoalActions({
    required this.goal,
    required this.actions,
    required this.disabled,
    required this.stale,
    required this.continuing,
    required this.dismissing,
    required this.onEdit,
    required this.onContinue,
    required this.onDismissStale,
    required this.onAction,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 0,
    runSpacing: 0,
    children: [
      if (onEdit != null)
        ActivityDetailAction(
          key: const ValueKey('goal-edit-action'),
          onPressed: disabled ? null : onEdit,
          icon: Icons.edit_outlined,
          label: 'Edit goal',
        ),
      if (actions.contains(SessionControlAction.goalPause))
        ActivityDetailAction(
          onPressed: disabled
              ? null
              : () => onAction(SessionControlAction.goalPause),
          icon: Icons.pause,
          label: 'Pause',
        ),
      if (actions.contains(SessionControlAction.goalResume))
        ActivityDetailAction(
          busy: continuing && onContinue != null,
          onPressed: disabled
              ? null
              : onContinue ?? () => onAction(SessionControlAction.goalResume),
          icon: Icons.play_arrow,
          label: onContinue != null && goal.maxTurns > 0
              ? 'Continue goal (+${goal.maxTurns} turns)'
              : 'Resume',
        ),
      if (actions.contains(SessionControlAction.goalUnwait))
        ActivityDetailAction(
          onPressed: disabled
              ? null
              : () => onAction(SessionControlAction.goalUnwait),
          icon: Icons.play_circle_outline,
          label: 'Resume now',
        ),
      if (stale && onDismissStale != null)
        ActivityDetailAction(
          key: const ValueKey('goal-dismiss-stale-action'),
          busy: dismissing,
          onPressed: disabled ? null : onDismissStale,
          icon: Icons.close,
          label: 'Dismiss stale goal',
        )
      else
        ActivityDetailAction(
          onPressed: disabled ? null : onClear,
          icon: Icons.delete_outline,
          label: 'Clear',
        ),
    ],
  );
}
