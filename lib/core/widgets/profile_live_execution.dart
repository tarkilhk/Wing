import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/app_preferences.dart';
import '../models/chat_output.dart';
import '../models/chat_runtime.dart';
import '../models/git_review.dart';
import '../models/session_control.dart';
import '../models/transcript_message.dart';
import '../models/transcript_timeline.dart';
import '../presentation/tool_activity_details.dart';
import '../presentation/tool_call_presentation.dart';
import '../theme/wing_theme.dart';
import 'activity_display_scope.dart';
import 'activity_time.dart';
import 'anchored_expansion_tile.dart';
import 'profile_activity_tabs.dart';
import 'profile_execution_activity.dart';
import 'profile_tool_activity.dart';
import 'profile_transcript_disclosure.dart';
import 'recent_conversations/conversation_gestures.dart';
import 'studio_loading.dart';
import 'tool_activity_details.dart';

/// Current-turn live execution presentation: chronological completed steps on a
/// quiet Studio rail above one Focus Card for the active phase. Source order
/// and identities remain owned by the runtime and saved history.
class ProfileLiveExecution extends StatefulWidget {
  const ProfileLiveExecution({
    super.key,
    required this.entries,
    this.savedActivity,
    this.startedAt,
    this.endedAt,
    this.running = true,
    this.writing = false,
    this.failed = false,
    this.indicator,
    this.goal,
    this.activeSubagentCount = 0,
    this.worktrees = const [],
    this.loadImage,
    this.onOpenResource,
    this.onShareResource,
  });

  final List<ChatActivityEntry> entries;
  final TranscriptTimelineSection? savedActivity;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final bool running;
  final bool writing;
  final bool failed;
  final Widget? indicator;
  final SessionGoal? goal;
  final int activeSubagentCount;
  final List<GitReviewWorktree> worktrees;
  final Future<Uint8List> Function(String)? loadImage;
  final Future<void> Function(ChatOutput)? onOpenResource;
  final Future<void> Function(ChatOutput)? onShareResource;

  @override
  State<ProfileLiveExecution> createState() => _ProfileLiveExecutionState();
}

final class _LivePhase {
  const _LivePhase({
    required this.identity,
    required this.savedGroups,
    required this.liveEntries,
    required this.startedAt,
    required this.endedAt,
    required this.toolCount,
    required this.runningCount,
    required this.failedCount,
    required this.toolStorageIds,
    this.reasoningText,
    this.reasoningRunning = false,
    this.reasoningSource,
    this.availableText,
  });

  final Object identity;
  final List<TranscriptTimelineGroup> savedGroups;
  final List<ChatActivityEntry> liveEntries;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final int toolCount;
  final int runningCount;
  final int failedCount;
  final List<Object> toolStorageIds;
  final String? reasoningText;
  final bool reasoningRunning;
  final String? reasoningSource;
  final String? availableText;

  bool get hasReasoning =>
      reasoningText != null && reasoningText!.trim().isNotEmpty;
  bool get hasNonReasoningWork =>
      savedGroups.isNotEmpty || liveEntries.isNotEmpty;
}

class _ProfileLiveExecutionState extends State<ProfileLiveExecution>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  static const _maxVisiblePastPhases = 3;
  static const _maxVisibleActiveTools = 3;

  final _outerAnchor = GlobalKey();
  final _userExpandedPhases = <Object>{};
  final _userCollapsedPhases = <Object>{};
  final _autoExposedToolPhases = <Object>{};
  final _expandedOverflows = <Object>{};
  bool _showAllEarlier = false;
  bool _minimalExpanded = false;
  bool _settledExpanded = false;
  bool _settledVisited = false;
  _LivePhase? _lastActivePhase;

  @override
  void didUpdateWidget(ProfileLiveExecution oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.running && !widget.running) {
      _settledExpanded = widget.failed;
      if (widget.failed) _settledVisited = true;
      _minimalExpanded = false;
    } else if (widget.running && _lastActivePhase != null) {
      final phases = _buildPhases(widget);
      final nextActive = phases.lastOrNull;
      final previous = _lastActivePhase!;
      if (nextActive != null && nextActive.identity != previous.identity) {
        // Never collapse a phase whose tool detail is currently open or still
        // running when a new reasoning phase starts. Keep automatic tool
        // exposure separate from explicit reasoning expansion so
        // collapseLiveThinking never leaks unsolicited reasoning text.
        final storage = PageStorage.maybeOf(context);
        final hasOpenTool =
            storage != null &&
            previous.toolStorageIds.any(
              (id) => storage.readState(context, identifier: id) == true,
            );
        if (hasOpenTool || previous.runningCount > 0) {
          _autoExposedToolPhases.add(previous.identity);
          _userCollapsedPhases.remove(previous.identity);
        }
      }
    }
  }

  List<_LivePhase> _buildPhases(ProfileLiveExecution source) {
    final phases = <_LivePhase>[];
    var savedGroups = <TranscriptTimelineGroup>[];
    var liveEntries = <ChatActivityEntry>[];
    Object identity = 'initial';
    DateTime? phaseStart = source.startedAt;
    String? reasoningText;
    var reasoningRunning = false;
    String? reasoningSource;
    String? availableText;
    var started = false;

    void flush({DateTime? endedAt}) {
      if (!started && savedGroups.isEmpty && liveEntries.isEmpty) return;
      final saved = List<TranscriptTimelineGroup>.unmodifiable(savedGroups);
      final live = List<ChatActivityEntry>.unmodifiable(liveEntries);
      var toolCount = 0;
      var runningCount = 0;
      var failedCount = 0;
      final storageIds = <Object>[];

      for (final group in saved) {
        if (!group.isTool) continue;
        toolCount += group.messages.length;
        for (final result in group.toolResults) {
          final presentation = ToolCallPresentation.saved(result);
          final storageId = presentation.disclosureId ?? presentation.callId;
          if (storageId != null) storageIds.add(('tool-call', storageId));
          if (presentation.outcome == ToolCallOutcome.error) {
            failedCount++;
          }
        }
      }
      for (final entry in live) {
        if (entry is! ChatToolEntry) continue;
        toolCount++;
        final activity = entry.activity;
        final presentation = ToolCallPresentation.live(activity);
        final storageId = presentation.disclosureId ?? presentation.callId;
        if (storageId != null) storageIds.add(('tool-call', storageId));
        if (!activity.isTerminal) {
          runningCount++;
        } else if (presentation.outcome == ToolCallOutcome.error) {
          failedCount++;
        }
      }

      phases.add(
        _LivePhase(
          identity: identity,
          savedGroups: saved,
          liveEntries: live,
          startedAt: phaseStart,
          endedAt: endedAt,
          toolCount: toolCount,
          runningCount: runningCount,
          failedCount: failedCount,
          toolStorageIds: List<Object>.unmodifiable(storageIds),
          reasoningText: reasoningText,
          reasoningRunning: reasoningRunning,
          reasoningSource: reasoningSource,
          availableText: availableText,
        ),
      );
      savedGroups = [];
      liveEntries = [];
      reasoningText = null;
      reasoningRunning = false;
      reasoningSource = null;
      availableText = null;
    }

    for (final group
        in source.savedActivity?.groups ?? const <TranscriptTimelineGroup>[]) {
      if (group.isReasoning) {
        final entry = group.messages.first;
        if (entry.reasoning.trim().isEmpty) continue;
        flush(endedAt: entry.timestamp);
        started = true;
        identity = ('saved-reasoning', entry.presentationId);
        phaseStart = entry.timestamp;
        reasoningText = entry.reasoning;
      } else if (!group.isAgentNotice) {
        started = true;
        savedGroups.add(group);
      }
    }

    for (final entry in source.entries) {
      switch (entry) {
        case ChatToolEntry() || ChatRequestEntry():
          started = true;
          liveEntries.add(entry);
        case ChatReasoningEntry():
          if (entry.text.trim().isEmpty) continue;
          flush(endedAt: entry.postedAt);
          started = true;
          identity = ('reasoning', entry.identity);
          phaseStart = entry.postedAt;
          reasoningText = entry.text;
          reasoningRunning = entry.running;
          reasoningSource = entry.source;
          availableText = entry.availableText;
      }
    }

    flush(endedAt: source.endedAt);
    return phases;
  }

  void _anchorExpansion({required bool expanding}) {
    final anchor = _outerAnchor.currentContext;
    if (anchor == null) return;
    ExpansionAnchorNotification(
      anchor,
      allowBottomGap: expanding,
    ).dispatch(context);
  }

  bool _isPastPhaseAutoExposed(BuildContext context, _LivePhase phase) =>
      !_userCollapsedPhases.contains(phase.identity) &&
      (_autoExposedToolPhases.contains(phase.identity) ||
          _hasOpenToolInPhase(context, phase));

  bool _isPastPhaseOpen(BuildContext context, _LivePhase phase) =>
      _userExpandedPhases.contains(phase.identity) ||
      _isPastPhaseAutoExposed(context, phase);

  void _toggleActivePhase(Object identity) {
    final expanding = !_userExpandedPhases.contains(identity);
    _anchorExpansion(expanding: expanding);
    setState(() {
      if (expanding) {
        _userExpandedPhases.add(identity);
      } else {
        _userExpandedPhases.remove(identity);
      }
    });
  }

  void _togglePastPhase(
    BuildContext context,
    _LivePhase phase,
    ActivityDisplayOptions options,
  ) {
    final userExpanded = _userExpandedPhases.contains(phase.identity);
    final autoExposed = _isPastPhaseAutoExposed(context, phase);
    final currentlyOpen = userExpanded || autoExposed;
    // When collapseLiveThinking kept reasoning quiet while tools were
    // auto-exposed, tapping reveals reasoning first; tapping again collapses
    // the entire step while preserving nested tool disclosure state.
    final revealQuietReasoning =
        autoExposed &&
        !userExpanded &&
        options.collapseLiveThinking &&
        phase.hasReasoning;
    final expanding = !currentlyOpen || revealQuietReasoning;
    _anchorExpansion(expanding: expanding);
    setState(() {
      if (expanding) {
        _userCollapsedPhases.remove(phase.identity);
        _userExpandedPhases.add(phase.identity);
      } else {
        _userExpandedPhases.remove(phase.identity);
        _autoExposedToolPhases.remove(phase.identity);
        _userCollapsedPhases.add(phase.identity);
      }
    });
  }

  void _toggleOverflow(Object identity) {
    final expanding = !_expandedOverflows.contains(identity);
    _anchorExpansion(expanding: expanding);
    setState(() {
      if (expanding) {
        _expandedOverflows.add(identity);
      } else {
        _expandedOverflows.remove(identity);
      }
    });
  }

  void _toggleMinimal() {
    final expanding = !_minimalExpanded;
    _anchorExpansion(expanding: expanding);
    setState(() => _minimalExpanded = expanding);
  }

  void _toggleSettled() {
    final expanding = !_settledExpanded;
    _anchorExpansion(expanding: expanding);
    setState(() {
      _settledExpanded = expanding;
      if (expanding) _settledVisited = true;
    });
  }

  void _toggleEarlierPhases() {
    final expanding = !_showAllEarlier;
    _anchorExpansion(expanding: expanding);
    setState(() => _showAllEarlier = expanding);
  }

  bool _hasOpenToolInPhase(BuildContext context, _LivePhase phase) {
    final storage = PageStorage.maybeOf(context);
    if (storage == null) return false;
    return phase.toolStorageIds.any(
      (id) => storage.readState(context, identifier: id) == true,
    );
  }

  List<String> _contextItems(ActivityDisplayOptions options) {
    if (options.minimal) return const [];
    return [
      if (widget.goal case final goal?)
        [
          if (goal.title.trim().isNotEmpty) goal.title.trim(),
          '${goal.turnsUsed}/${goal.maxTurns} turns',
          if (goal.status == SessionGoalStatus.paused) 'Paused',
          if (goal.waitBarrier != null) 'Waiting',
        ].join(' · '),
      if (widget.activeSubagentCount > 0)
        '${widget.activeSubagentCount} ${widget.activeSubagentCount == 1 ? 'subagent' : 'subagents'}',
      if (widget.worktrees.isNotEmpty)
        widget.worktrees.length == 1
            ? _liveWorktreeLabel(widget.worktrees.single)
            : '${widget.worktrees.length} worktrees',
    ];
  }

  Widget? _intervalFor({
    required DateTime? start,
    required DateTime? end,
    required bool running,
  }) {
    if (start == null) return null;
    if (end != null ? end.isBefore(start) : !running) return null;
    return ActivityTime.interval(start: start, end: end);
  }

  Widget _buildSettledView(
    BuildContext context,
    List<_LivePhase> phases,
    int totalTools,
    int totalFailed,
    WingTokens tokens,
  ) {
    final label = totalTools == 0
        ? 'Activity'
        : 'Activity · $totalTools ${totalTools == 1 ? 'tool' : 'tools'}';
    final duration = _intervalFor(
      start: widget.startedAt,
      end: widget.endedAt,
      running: false,
    );
    return Column(
      key: const ValueKey('live-activity'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: _settledExpanded,
          child: StudioButtonPress(
            child: InkWell(
              key: const ValueKey('live-activity-toggle'),
              onTap: _toggleSettled,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(vertical: WingSpacing.sm),
                child: Row(
                  children: [
                    widget.indicator ?? const StudioWingMark(size: 18),
                    const SizedBox(width: WingSpacing.sm),
                    Expanded(
                      child: Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: WingSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            label,
                            style: tokens.typography.body.copyWith(
                              fontSize: 14,
                              color: tokens.onSurface,
                            ),
                          ),
                          if (duration != null)
                            DefaultTextStyle(
                              style: tokens.typography.label.copyWith(
                                color: tokens.muted,
                              ),
                              child: duration,
                            ),
                          if (totalFailed > 0)
                            _StatusPill(
                              label: '$totalFailed failed',
                              color: tokens.danger,
                              background: tokens.dangerSurface,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: WingSpacing.sm),
                    Icon(
                      _settledExpanded
                          ? Icons.expand_less
                          : Icons.chevron_right,
                      size: 16,
                      color: tokens.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_settledVisited)
          Offstage(
            offstage: !_settledExpanded,
            child: TickerMode(
              enabled: _settledExpanded,
              child: ProfileActivityGuide(
                inset: WingSpacing.sm,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final phase in phases) ...[
                      if (phase.hasReasoning)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: WingSpacing.xs,
                          ),
                          child: ProfileReasoningDisclosure(
                            key: ValueKey(('settled-reasoning', phase.identity)),
                            text: phase.reasoningText!,
                            heading: reasoningHeading(phase.reasoningText!),
                            titleOnly: false,
                            running: false,
                            source: phase.reasoningSource,
                            availableText: phase.availableText,
                          ),
                        ),
                      if (phase.hasNonReasoningWork)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: WingSpacing.xs,
                          ),
                          child: ProfileActivitySection(
                            key: ValueKey(('settled-run', phase.identity)),
                            label: phase.toolCount == 0
                                ? 'Activity'
                                : 'Activity · ${phase.toolCount} ${phase.toolCount == 1 ? 'tool' : 'tools'}',
                            subtitle: _intervalFor(
                              start: phase.startedAt,
                              end: phase.endedAt,
                              running: false,
                            ),
                            detailsBuilder: (_) => ProfileActivityTimeline(
                              groups: phase.savedGroups,
                              currentActivity: [
                                if (phase.liveEntries.isNotEmpty)
                                  ProfileExecutionActivity(
                                    entries: phase.liveEntries,
                                    settled: true,
                                    loadImage: widget.loadImage,
                                    onOpenResource: widget.onOpenResource,
                                    onShareResource: widget.onShareResource,
                                  ),
                              ],
                              loadImage: widget.loadImage,
                              onOpenResource: widget.onOpenResource,
                              onShareResource: widget.onShareResource,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMinimalCollapsed(
    BuildContext context,
    int totalTools,
    WingTokens tokens,
  ) {
    final heading = totalTools > 0
        ? 'Activity · $totalTools ${totalTools == 1 ? 'tool' : 'tools'}'
        : 'Working';
    return Column(
      key: const ValueKey('live-activity'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: false,
          child: StudioButtonPress(
            child: InkWell(
              key: const ValueKey('live-activity-toggle'),
              onTap: _toggleMinimal,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(vertical: WingSpacing.sm),
                child: Row(
                  children: [
                    widget.indicator ?? const StudioWingMark(size: 18),
                    const SizedBox(width: WingSpacing.sm),
                    Expanded(
                      child: Text(
                        heading,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.typography.body.copyWith(fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: WingSpacing.sm),
                    Icon(Icons.chevron_right, size: 16, color: tokens.muted),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPastRail(
    BuildContext context,
    List<_LivePhase> past,
    WingTokens tokens,
    ActivityDisplayOptions options,
  ) {
    if (past.isEmpty) return const SizedBox.shrink();
    final pinned = <int>{};
    if (!_showAllEarlier && past.length > _maxVisiblePastPhases) {
      for (var i = 0; i < past.length; i++) {
        final phase = past[i];
        if (phase.runningCount > 0 ||
            phase.failedCount > 0 ||
            _isPastPhaseOpen(context, phase)) {
          pinned.add(i);
        }
      }
      for (
        var i = past.length - 1;
        i >= 0 && pinned.length < _maxVisiblePastPhases;
        i--
      ) {
        pinned.add(i);
      }
    }
    final folded = <_LivePhase>[];
    final visible = <_LivePhase>[];
    if (!_showAllEarlier && past.length > _maxVisiblePastPhases) {
      for (var i = 0; i < past.length; i++) {
        if (pinned.contains(i)) {
          visible.add(past[i]);
        } else {
          folded.add(past[i]);
        }
      }
    } else {
      visible.addAll(past);
    }
    final foldedFailures = folded.fold(0, (sum, p) => sum + p.failedCount);

    return Column(
      key: const ValueKey('live-activity-past-rail'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (folded.isNotEmpty ||
            (_showAllEarlier && past.length > _maxVisiblePastPhases))
          _RailRow(
            dotColor: tokens.muted,
            stemColor: tokens.border.withValues(alpha: 0.6),
            child: Semantics(
              expanded: _showAllEarlier,
              child: StudioButtonPress(
                child: InkWell(
                  key: const ValueKey('live-activity-earlier-steps'),
                  onTap: _toggleEarlierPhases,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(
                      vertical: WingSpacing.xs,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _showAllEarlier
                                ? 'Hide earlier steps'
                                : '+${folded.length} earlier ${folded.length == 1 ? 'step' : 'steps'}'
                                      '${foldedFailures > 0 ? ' · $foldedFailures failed' : ''}',
                            style: tokens.typography.label.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ),
                        Icon(
                          _showAllEarlier
                              ? Icons.expand_less
                              : Icons.chevron_right,
                          size: 16,
                          color: tokens.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        for (final phase in visible)
          _buildPastStep(context, phase, tokens, options),
      ],
    );
  }

  Widget _buildPastStep(
    BuildContext context,
    _LivePhase phase,
    WingTokens tokens,
    ActivityDisplayOptions options,
  ) {
    final userExpanded = _userExpandedPhases.contains(phase.identity);
    final open = _isPastPhaseOpen(context, phase);
    final showReasoning = phase.hasReasoning && userExpanded;
    final quietHeading =
        options.collapseLiveThinking && !userExpanded && phase.hasReasoning;
    final split = phase.hasReasoning
        ? _splitLiveReasoning(phase.reasoningText!, active: false)
        : null;
    final heading = quietHeading
        ? 'Thought'
        : split != null
        ? split.heading
        : phase.toolCount > 0
        ? 'Used ${phase.toolCount} ${phase.toolCount == 1 ? 'tool' : 'tools'}'
        : 'Worked';
    final dotColor = phase.runningCount > 0
        ? tokens.running
        : phase.failedCount > 0
        ? tokens.danger
        : tokens.muted;
    final interval = _intervalFor(
      start: phase.startedAt,
      end: phase.endedAt,
      running: phase.runningCount > 0,
    );

    return _RailRow(
      key: ValueKey<Object>(('live-past-step', phase.identity)),
      dotColor: dotColor,
      stemColor: tokens.border.withValues(alpha: 0.6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: open,
            child: StudioButtonPress(
              child: InkWell(
                onTap: () => _togglePastPhase(context, phase, options),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(vertical: WingSpacing.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              heading,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: tokens.typography.body.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                height: 1.3,
                                color: quietHeading
                                    ? tokens.muted
                                    : tokens.onSurface,
                              ),
                            ),
                            if (phase.toolCount > 0 ||
                                phase.runningCount > 0 ||
                                phase.failedCount > 0 ||
                                interval != null) ...[
                              const SizedBox(height: 2),
                              Wrap(
                                spacing: WingSpacing.sm,
                                runSpacing: WingSpacing.xs,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (phase.toolCount > 0)
                                    Text(
                                      '${phase.toolCount} ${phase.toolCount == 1 ? 'tool' : 'tools'}',
                                      style: tokens.typography.label.copyWith(
                                        color: tokens.muted,
                                      ),
                                    ),
                                  if (interval != null)
                                    DefaultTextStyle(
                                      style: tokens.typography.label.copyWith(
                                        color: tokens.muted,
                                      ),
                                      child: interval,
                                    ),
                                  if (phase.runningCount > 0)
                                    _StatusPill(
                                      label: '${phase.runningCount} running',
                                      color: tokens.running,
                                      background: tokens.running.withValues(
                                        alpha: 0.14,
                                      ),
                                    ),
                                  if (phase.failedCount > 0)
                                    _StatusPill(
                                      label: '${phase.failedCount} failed',
                                      color: tokens.danger,
                                      background: tokens.dangerSurface,
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: WingSpacing.sm),
                      Icon(
                        open ? Icons.expand_less : Icons.chevron_right,
                        size: 16,
                        color: tokens.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.only(bottom: WingSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showReasoning)
                    _buildExpandedReasoning(
                      phase,
                      showRawDetails: options.showRawDetails,
                    ),
                  if (phase.hasNonReasoningWork)
                    Padding(
                      padding: EdgeInsets.only(
                        top: showReasoning ? WingSpacing.xs : 0,
                      ),
                      child: _buildPhaseWork(
                        phase.savedGroups,
                        phase.liveEntries,
                        settled: phase.runningCount == 0,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildExpandedReasoning(
    _LivePhase phase, {
    required bool showRawDetails,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ActivityDetailsCard(
        children: [
          ActivityDetailSection(
            block: ToolDetailBlock(
              label: 'Reasoning',
              text: phase.reasoningText!,
              markdown: true,
              copyable: true,
            ),
          ),
        ],
      ),
      if (showRawDetails &&
          (phase.reasoningSource != null || phase.availableText != null))
        ProfileTranscriptDisclosure(
          label: 'Raw details',
          icon: Icons.data_object,
          maintainState: false,
          children: [
            ActivityDetailsCard(
              children: [
                if (phase.reasoningSource != null)
                  ActivityDetailSection(
                    copyable: false,
                    viewable: false,
                    block: ToolDetailBlock(
                      label: 'Source',
                      text: phase.reasoningSource!,
                    ),
                  ),
                if (phase.availableText != null)
                  ActivityDetailSection(
                    block: ToolDetailBlock(
                      label: 'Available reasoning',
                      text: phase.availableText!,
                      markdown: true,
                      copyable: true,
                    ),
                  ),
              ],
            ),
          ],
        ),
    ],
  );

  Widget _buildPhaseWork(
    List<TranscriptTimelineGroup> savedGroups,
    List<ChatActivityEntry> liveEntries, {
    required bool settled,
  }) => ProfileActivityTimeline(
    groups: savedGroups,
    currentActivity: [
      if (liveEntries.isNotEmpty)
        ProfileExecutionActivity(
          entries: liveEntries,
          settled: settled,
          loadImage: widget.loadImage,
          onOpenResource: widget.onOpenResource,
          onShareResource: widget.onShareResource,
        ),
    ],
    loadImage: widget.loadImage,
    onOpenResource: widget.onOpenResource,
    onShareResource: widget.onShareResource,
  );

  Widget _buildActiveFocusCard(
    BuildContext context,
    _LivePhase active,
    WingTokens tokens,
    ActivityDisplayOptions options,
    List<String> contextItems,
  ) {
    final activeExpanded = _userExpandedPhases.contains(active.identity);
    final quietThinking =
        options.collapseLiveThinking && active.hasReasoning && !activeExpanded;
    final split = active.hasReasoning
        ? _splitLiveReasoning(active.reasoningText!, active: true)
        : null;
    final heading = quietThinking
        ? 'Thinking'
        : split != null
        ? split.heading
        : 'Working';
    final distinctBody = split?.body ?? '';
    final canExpandReasoning =
        active.hasReasoning &&
        (options.collapseLiveThinking ||
            distinctBody.isNotEmpty ||
            (options.showRawDetails &&
                (active.reasoningSource != null ||
                    active.availableText != null)));
    final onHeaderTap = canExpandReasoning
        ? () => _toggleActivePhase(active.identity)
        : null;
    final interval = _intervalFor(
      start: active.startedAt ?? widget.startedAt,
      end: widget.endedAt,
      running: widget.running && !widget.failed,
    );
    final borderColor = widget.failed
        ? tokens.danger
        : widget.writing
        ? tokens.border
        : Color.lerp(tokens.border, tokens.running, 0.45)!;
    final cardColor = widget.writing
        ? Color.lerp(tokens.surface, tokens.raised, 0.55)!
        : tokens.raised;

    return Container(
      key: const ValueKey('live-activity-focus-card'),
      decoration: BoxDecoration(
        color: cardColor,
        border: Border.all(color: borderColor),
        borderRadius: WingRadius.card,
      ),
      clipBehavior: Clip.antiAlias,
      child: ActivityCardSurfaceScope(
        embedded: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              expanded: canExpandReasoning ? activeExpanded : null,
              child: StudioButtonPress(
                child: InkWell(
                  key: const ValueKey('live-activity-toggle'),
                  onTap: onHeaderTap,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.md,
                      WingSpacing.sm + 2,
                      WingSpacing.md,
                      WingSpacing.sm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child:
                                  widget.indicator ??
                                  const StudioWingMark(size: 18),
                            ),
                            const SizedBox(width: WingSpacing.sm),
                            Expanded(
                              child: Text(
                                heading,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: tokens.typography.body.copyWith(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  height: 1.3,
                                  color: quietThinking
                                      ? tokens.muted
                                      : tokens.onSurface,
                                ),
                              ),
                            ),
                            if (interval != null) ...[
                              const SizedBox(width: WingSpacing.sm),
                              DefaultTextStyle(
                                style: tokens.typography.label.copyWith(
                                  color: tokens.muted,
                                ),
                                child: interval,
                              ),
                            ],
                            if (canExpandReasoning) ...[
                              const SizedBox(width: WingSpacing.xs),
                              Icon(
                                activeExpanded
                                    ? Icons.expand_less
                                    : Icons.chevron_right,
                                size: 16,
                                color: tokens.muted,
                              ),
                            ],
                          ],
                        ),
                        if (contextItems.isNotEmpty) ...[
                          const SizedBox(height: WingSpacing.xs),
                          Padding(
                            padding: const EdgeInsets.only(left: 26),
                            child: Wrap(
                              key: const ValueKey('live-activity-context'),
                              spacing: WingSpacing.sm,
                              runSpacing: WingSpacing.xs,
                              children: [
                                for (final item in contextItems)
                                  Text(
                                    item,
                                    style: tokens.typography.label.copyWith(
                                      color: tokens.muted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        if (active.hasReasoning &&
                            !quietThinking &&
                            !activeExpanded &&
                            !widget.writing &&
                            !widget.failed &&
                            distinctBody.isNotEmpty) ...[
                          const SizedBox(height: WingSpacing.xs + 2),
                          _LiveReasoningTail(
                            key: const ValueKey('live-activity-reasoning-tail'),
                            text: distinctBody,
                            style: tokens.typography.body.copyWith(
                              fontSize: 13,
                              height: 1.45,
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (activeExpanded && active.hasReasoning && !quietThinking)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.md,
                  0,
                  WingSpacing.md,
                  WingSpacing.sm,
                ),
                child: _buildExpandedReasoning(
                  active,
                  showRawDetails: options.showRawDetails,
                ),
              ),
            if (active.hasNonReasoningWork)
              _buildActiveToolsSection(context, active, tokens),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveToolsSection(
    BuildContext context,
    _LivePhase active,
    WingTokens tokens,
  ) {
    final showAll = _expandedOverflows.contains(active.identity);
    final storage = PageStorage.maybeOf(context);
    final items = <_ActiveWorkItem>[
      for (final group in active.savedGroups)
        if (group.isTool)
          for (final result in group.toolResults) _SavedToolItem(result)
        else
          _SavedGroupItem(group),
      for (final entry in active.liveEntries)
        if (entry is ChatToolEntry)
          _LiveToolItem(entry)
        else
          _LiveOtherItem(entry),
    ];
    final toolIndices = <int>[
      for (var i = 0; i < items.length; i++)
        if (items[i] is _SavedToolItem || items[i] is _LiveToolItem) i,
    ];
    final hasOverflowableTools = toolIndices.length > _maxVisibleActiveTools;
    final shouldCap = !showAll && hasOverflowableTools;

    var hiddenCount = 0;
    var allHiddenCompletedCleanly = true;
    List<_ActiveWorkItem> visibleItems = items;

    if (shouldCap) {
      final pinnedTools = <int>{};
      for (final idx in toolIndices) {
        final item = items[idx];
        switch (item) {
          case _SavedToolItem(:final result):
            final presentation = ToolCallPresentation.saved(result);
            final storageId = presentation.disclosureId ?? presentation.callId;
            final isOpen =
                storage != null &&
                storageId != null &&
                storage.readState(
                      context,
                      identifier: ('tool-call', storageId),
                    ) ==
                    true;
            if (presentation.outcome == ToolCallOutcome.error ||
                presentation.outcome == ToolCallOutcome.warning ||
                isOpen) {
              pinnedTools.add(idx);
            }
          case _LiveToolItem(:final entry):
            final activity = entry.activity;
            final presentation = ToolCallPresentation.live(activity);
            final storageId = presentation.disclosureId ?? presentation.callId;
            final isOpen =
                storage != null &&
                storageId != null &&
                storage.readState(
                      context,
                      identifier: ('tool-call', storageId),
                    ) ==
                    true;
            if (!activity.isTerminal ||
                presentation.outcome == ToolCallOutcome.error ||
                presentation.outcome == ToolCallOutcome.warning ||
                isOpen) {
              pinnedTools.add(idx);
            }
          case _SavedGroupItem() || _LiveOtherItem():
            break;
        }
      }
      for (
        var k = toolIndices.length - 1;
        k >= 0 && pinnedTools.length < _maxVisibleActiveTools;
        k--
      ) {
        pinnedTools.add(toolIndices[k]);
      }
      final kept = <_ActiveWorkItem>[];
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final isTool = item is _SavedToolItem || item is _LiveToolItem;
        if (!isTool || pinnedTools.contains(i)) {
          kept.add(item);
        } else {
          hiddenCount++;
          switch (item) {
            case _SavedToolItem(:final result):
              final outcome = ToolCallPresentation.saved(result).outcome;
              if (outcome == ToolCallOutcome.error ||
                  outcome == ToolCallOutcome.warning) {
                allHiddenCompletedCleanly = false;
              }
            case _LiveToolItem(:final entry):
              final activity = entry.activity;
              final outcome = ToolCallPresentation.live(activity).outcome;
              if (!activity.isTerminal ||
                  outcome == ToolCallOutcome.error ||
                  outcome == ToolCallOutcome.warning) {
                allHiddenCompletedCleanly = false;
              }
            case _SavedGroupItem() || _LiveOtherItem():
              break;
          }
        }
      }
      visibleItems = kept;
    }

    // Group contiguous visible items by renderer while preserving exact order
    // and avoiding reparenting across tool bursts.
    final children = <Widget>[];
    var i = 0;
    var segment = 0;
    while (i < visibleItems.length) {
      final current = visibleItems[i];
      if (current is _SavedToolItem) {
        final batch = <TranscriptToolResult>[];
        while (i < visibleItems.length && visibleItems[i] is _SavedToolItem) {
          batch.add((visibleItems[i] as _SavedToolItem).result);
          i++;
        }
        children.add(
          ProfileToolActivity(
            key: ValueKey(('active-saved-tools', active.identity, segment++)),
            results: batch,
            loadImage: widget.loadImage,
            onOpenResource: widget.onOpenResource,
            onShareResource: widget.onShareResource,
          ),
        );
      } else if (current is _SavedGroupItem) {
        final batch = <TranscriptTimelineGroup>[];
        while (i < visibleItems.length && visibleItems[i] is _SavedGroupItem) {
          batch.add((visibleItems[i] as _SavedGroupItem).group);
          i++;
        }
        children.add(
          ProfileActivityTimeline(
            key: ValueKey(('active-saved-groups', active.identity, segment++)),
            groups: batch,
            loadImage: widget.loadImage,
            onOpenResource: widget.onOpenResource,
            onShareResource: widget.onShareResource,
          ),
        );
      } else {
        final batch = <ChatActivityEntry>[];
        while (i < visibleItems.length &&
            (visibleItems[i] is _LiveToolItem ||
                visibleItems[i] is _LiveOtherItem)) {
          final item = visibleItems[i];
          batch.add(
            item is _LiveToolItem
                ? item.entry
                : (item as _LiveOtherItem).entry,
          );
          i++;
        }
        children.add(
          ProfileExecutionActivity(
            key: ValueKey(('active-live-entries', active.identity, segment++)),
            entries: batch,
            settled: !widget.running,
            loadImage: widget.loadImage,
            onOpenResource: widget.onOpenResource,
            onShareResource: widget.onShareResource,
          ),
        );
      }
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: tokens.border.withValues(alpha: 0.65)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(
        WingSpacing.md,
        WingSpacing.xs,
        WingSpacing.md,
        WingSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hiddenCount > 0 || (showAll && hasOverflowableTools))
            Semantics(
              expanded: showAll,
              child: StudioButtonPress(
                child: InkWell(
                  key: const ValueKey('live-activity-tools-overflow'),
                  onTap: () => _toggleOverflow(active.identity),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                      vertical: WingSpacing.xs,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            showAll
                                ? 'Hide earlier tools'
                                : '+$hiddenCount earlier ${hiddenCount == 1 ? 'tool' : 'tools'}'
                                      '${allHiddenCompletedCleanly ? ' completed' : ''}',
                            style: tokens.typography.label.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ),
                        Icon(
                          showAll ? Icons.expand_less : Icons.chevron_right,
                          size: 16,
                          color: tokens.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ...children,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final phases = _buildPhases(widget);
    if (phases.isEmpty) {
      _lastActivePhase = null;
      return const SizedBox.shrink();
    }
    _lastActivePhase = phases.last;

    final tokens = WingTokens.of(context);
    final options = ActivityDisplayScope.of(context);
    final totalTools = phases.fold(0, (sum, phase) => sum + phase.toolCount);
    final totalFailed = phases.fold(0, (sum, phase) => sum + phase.failedCount);
    final contextItems = _contextItems(options);

    final Widget body;
    if (!widget.running && !widget.failed) {
      body = _buildSettledView(context, phases, totalTools, totalFailed, tokens);
    } else if (options.minimal && !_minimalExpanded && !widget.failed) {
      body = _buildMinimalCollapsed(context, totalTools, tokens);
    } else {
      final past = phases.length > 1
          ? phases.sublist(0, phases.length - 1)
          : const <_LivePhase>[];
      final active = phases.last;
      body = Column(
        key: const ValueKey('live-activity'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (options.minimal && _minimalExpanded && !widget.failed)
            Semantics(
              expanded: true,
              child: StudioButtonPress(
                child: InkWell(
                  key: const ValueKey('live-activity-minimal-collapse'),
                  onTap: _toggleMinimal,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(
                      vertical: WingSpacing.xs,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            totalTools > 0
                                ? 'Activity · $totalTools ${totalTools == 1 ? 'tool' : 'tools'}'
                                : 'Working',
                            style: tokens.typography.label.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.expand_less,
                          size: 16,
                          color: tokens.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (past.isNotEmpty) ...[
            _buildPastRail(context, past, tokens, options),
            const SizedBox(height: WingSpacing.xs),
          ],
          _buildActiveFocusCard(context, active, tokens, options, contextItems),
        ],
      );
    }

    return ConversationGestureBoundary(
      blocked: true,
      child: ExpansionSizeObserver(key: _outerAnchor, child: body),
    );
  }
}

class _RailRow extends StatelessWidget {
  const _RailRow({
    super.key,
    required this.dotColor,
    required this.stemColor,
    required this.child,
  });

  final Color dotColor;
  final Color stemColor;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _RailPainter(dotColor: dotColor, stemColor: stemColor),
    child: Padding(
      padding: const EdgeInsets.only(left: 14 + WingSpacing.sm),
      child: child,
    ),
  );
}

class _RailPainter extends CustomPainter {
  const _RailPainter({required this.dotColor, required this.stemColor});

  final Color dotColor;
  final Color stemColor;

  @override
  void paint(Canvas canvas, Size size) {
    const centerX = 7.0;
    const dotCenterY = 22.0;
    const dotRadius = 3.0;
    final dotPaint = Paint()..color = dotColor;
    canvas.drawCircle(const Offset(centerX, dotCenterY), dotRadius, dotPaint);

    const stemTop = dotCenterY + dotRadius + 4.0;
    if (size.height > stemTop) {
      final stemPaint = Paint()
        ..color = stemColor
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.butt;
      canvas.drawLine(
        const Offset(centerX, stemTop),
        Offset(centerX, size.height),
        stemPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_RailPainter oldDelegate) =>
      oldDelegate.dotColor != dotColor || oldDelegate.stemColor != stemColor;
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: color,
        height: 1.3,
      ),
    ),
  );
}

sealed class _ActiveWorkItem {
  const _ActiveWorkItem();
}

final class _SavedToolItem extends _ActiveWorkItem {
  const _SavedToolItem(this.result);
  final TranscriptToolResult result;
}

final class _SavedGroupItem extends _ActiveWorkItem {
  const _SavedGroupItem(this.group);
  final TranscriptTimelineGroup group;
}

final class _LiveToolItem extends _ActiveWorkItem {
  const _LiveToolItem(this.entry);
  final ChatToolEntry entry;
}

final class _LiveOtherItem extends _ActiveWorkItem {
  const _LiveOtherItem(this.entry);
  final ChatActivityEntry entry;
}

/// Non-scrollable 3-line preview that always surfaces the latest wrapped lines
/// of streaming reasoning rather than freezing on the first three lines.
class _LiveReasoningTail extends StatelessWidget {
  const _LiveReasoningTail({
    super.key,
    required this.text,
    required this.style,
  });

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final maxWidth = constraints.maxWidth;
      if (!maxWidth.isFinite || maxWidth <= 0) {
        return Text(
          text,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      }
      final direction = Directionality.of(context);
      final scaler = MediaQuery.textScalerOf(context);
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
      )..layout(maxWidth: maxWidth);
      final lines = painter.computeLineMetrics();
      if (lines.length <= 3) {
        return Text(text, style: style);
      }
      final ellipsisPainter = TextPainter(
        text: TextSpan(text: '… ', style: style),
        textDirection: direction,
        textScaler: scaler,
      )..layout();
      final targetLine = lines[lines.length - 3];
      final start = painter
          .getPositionForOffset(
            Offset(ellipsisPainter.width, targetLine.baseline),
          )
          .offset
          .clamp(0, text.length);
      final tail = text.substring(start).trimLeft();
      final display = start > 0 && tail.isNotEmpty ? '… $tail' : tail;
      return Text(
        display,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    },
  );
}

/// Splits live reasoning into a bounded display heading and optional preview
/// body. Short single-line thoughts stay as a heading without duplicating body;
/// long single-paragraph streams without newlines fall back to a neutral
/// Thinking/Thought heading so the advancing tail and full expansion stay active.
({String heading, String body}) _splitLiveReasoning(
  String text, {
  required bool active,
}) {
  final lines = text.split('\n');
  final firstIndex = lines.indexWhere((line) => line.trim().isNotEmpty);
  if (firstIndex < 0) {
    return (heading: active ? 'Thinking' : 'Thought', body: '');
  }
  final heading = reasoningHeading(text);
  final remainder = lines.skip(firstIndex + 1).join('\n').trim();
  if (remainder.isNotEmpty) {
    return (heading: heading, body: remainder);
  }
  final trimmed = text.trim();
  if (trimmed.length > 90) {
    return (heading: active ? 'Thinking' : 'Thought', body: trimmed);
  }
  return (heading: heading, body: trimmed == heading ? '' : trimmed);
}

String _liveWorktreeLabel(GitReviewWorktree worktree) {
  final branch = worktree.branch?.trim();
  if (branch != null && branch.isNotEmpty) return branch;
  return worktree.path
          .split(RegExp(r'[\\/]'))
          .where((part) => part.isNotEmpty)
          .lastOrNull ??
      worktree.path;
}
