import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_preferences.dart';
import 'package:wing/core/models/chat_runtime.dart';
import 'package:wing/core/models/gateway_activity.dart';
import 'package:wing/core/models/gateway_insight.dart';
import 'package:wing/core/models/gateway_todo.dart';
import 'package:wing/core/models/git_review.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/hermes_question.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/profile_supervision.dart';
import 'package:wing/core/models/session_control.dart';
import 'package:wing/core/models/transcript_position.dart';
import 'package:wing/core/models/transcript_timeline.dart';
import 'package:wing/core/presentation/tool_call_presentation.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/activity_display_scope.dart';
import 'package:wing/core/widgets/conversation_activity.dart';
import 'package:wing/core/widgets/profile_live_execution.dart';
import 'package:wing/core/widgets/profile_subagent_panel.dart';
import 'package:wing/core/widgets/profile_tool_activity.dart';

class _FakeSupervisionSession extends ChangeNotifier
    implements SubagentInspectionSession {
  _FakeSupervisionSession(this._state);

  ProfileSupervisionObservation _state;

  @override
  ProfileSupervisionObservation get state => _state;

  set state(ProfileSupervisionObservation value) {
    _state = value;
    notifyListeners();
  }

  @override
  Future<void> refreshSubagents() async {}

  @override
  SubagentInspectionDetail openSubagent(String id) {
    final activity = _state.subagents.firstWhere((item) => item.id == id);
    return _FakeSubagentDetail(activity, _state.key);
  }
}

class _FakeSubagentDetail extends ChangeNotifier
    implements SubagentInspectionDetail {
  _FakeSubagentDetail(GatewaySubagentActivity activity, ProfileSessionKey key)
    : _state = SubagentSupervisionObservation(
        activity: activity,
        unconfirmed: false,
        canControl: false,
        acceptsSteer: false,
        steering: false,
        interrupting: false,
        controlMessage: null,
        controlFailed: false,
      ),
      _timeline = _FakeSubagentTimeline(key);

  final SubagentSupervisionObservation _state;
  final _FakeSubagentTimeline _timeline;

  @override
  SubagentSupervisionObservation get state => _state;

  @override
  SubagentTimelineReader get timeline => _timeline;

  @override
  void setActive(bool value) {}

  @override
  Future<bool> steer(String text) async => false;

  @override
  Future<void> interrupt() async {}

  @override
  void dispose() {
    _timeline.dispose();
    super.dispose();
  }
}

class _FakeSubagentTimeline extends ChangeNotifier
    implements SubagentTimelineReader {
  _FakeSubagentTimeline(this._key);

  final ProfileSessionKey _key;

  @override
  ProfileSessionKey? get resourceKey => null;

  @override
  ChatRuntimeObservation get runtime => _idleRuntime();

  @override
  Map<String, dynamic>? get streamingMessage => null;

  @override
  List<GatewayTodo> get todos => const [];

  @override
  bool get liveAnswering => false;

  @override
  String? get qualification => null;

  @override
  String? get liveError => null;

  @override
  void setActive(bool value) {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> loadOlder() async {}

  @override
  List<Map<String, dynamic>> get messages => const [];

  @override
  Iterable<PositionedHermesQuestion> get requestActivities => const [];

  @override
  String? get historySessionId => null;

  @override
  bool get hasOlderHistory => false;

  @override
  bool get historyLoading => false;

  @override
  bool get historyAvailable => true;

  @override
  bool get historyPaging => false;

  @override
  String? get historyError => null;

  @override
  bool get historyUnavailable => false;

  @override
  TranscriptPosition get readingPosition => const TranscriptPosition();

  @override
  String get streaming => '';

  @override
  Object messagePresentationId(Map<String, dynamic> row) => row['id'] ?? row;

  @override
  void recordReading(TranscriptBookmark? resume, {int? readThrough}) {}

  @override
  ProfileSupervisionObservation get state => ProfileSupervisionObservation(
    key: _key,
    subagents: const [],
    unconfirmedSubagentIds: const [],
    subagentsLoading: false,
    subagentsAvailable: true,
    subagentsError: null,
    sessionControl: null,
    sessionControlLoading: false,
    sessionControlWorking: false,
    sessionControlError: null,
    sessionControlNotice: null,
    processes: const [],
    processesLoading: false,
    processesError: null,
    inlineProcessesError: null,
    actionBusy: false,
    actionError: null,
    stopping: const [],
    processErrors: const {},
  );

  @override
  Future<void> refreshSubagents() async {}

  @override
  SubagentInspectionDetail openSubagent(String id) =>
      throw UnimplementedError();
}

ChatRuntimeObservation _idleRuntime() => ChatRuntimeObservation(
  runtimeId: 'runtime-1',
  execution: ChatExecution.running,
  recovery: ChatRecovery.ready,
  liveSessionConfirmed: true,
  openingError: null,
  mainActivity: ChatMainActivity.working,
  compacting: false,
  mainToolActivity: null,
  toolActivities: const [],
  activityEntries: const [],
  approvals: const [],
  approvalPosition: 0,
  approvalTotal: 0,
  approvalResponding: false,
  questions: null,
  secureInput: null,
  secureResponding: false,
  commandRunning: false,
  changingAnswer: false,
  error: null,
  decisionError: null,
  decisionErrorRequestId: null,
);

SessionGoal _goal({
  String title = 'Ship release verification',
  SessionGoalStatus status = SessionGoalStatus.active,
  int turnsUsed = 3,
  int maxTurns = 10,
  SessionGoalWaitBarrier? waitBarrier,
}) => SessionGoal(
  title: title,
  status: status,
  turnsUsed: turnsUsed,
  maxTurns: maxTurns,
  contract: const SessionGoalContract(
    outcome: 'Verified',
    verification: 'Tests pass',
    constraints: 'Stock API only',
    boundaries: 'Client only',
    stopWhen: 'Green',
  ),
  subgoals: const [],
  gates: const [],
  waitBarrier: waitBarrier,
);

ToolCallPresentation _completedDelegate(
  Object result, {
  Map<String, dynamic>? args,
}) => ToolCallPresentation.live(
  GatewayToolActivity.fromGatewayEvent('tool.complete', {
    'tool_id': 'delegate-call',
    'name': 'delegate_task',
    'result': result,
    'args': ?args,
  })!,
);

void main() {
  test(
    'delegate_task subtitle enriches completion ratio, single group, background and control actions',
    () {
      expect(
        _completedDelegate(
          {
            'results': [
              {'task_index': 0, 'status': 'completed'},
              {'task_index': 1, 'status': 'completed'},
              {'task_index': 2, 'status': 'failed'},
            ],
          },
          args: {
            'tasks': [
              {'goal': 'Check A'},
              {'goal': 'Check B'},
              {'goal': 'Check C'},
            ],
          },
        ).subtitle,
        '3 tasks · 2/3 completed · Check A',
      );

      expect(
        _completedDelegate(
          {
            'status': 'dispatched',
            'mode': 'background',
            'goals': ['Check A', 'Check B', 'Check C'],
            'units': [
              {
                'group': 'review',
                'task_indexes': [0, 2],
              },
            ],
            'inline_results': [
              {'task_index': 1, 'status': 'completed'},
            ],
          },
          args: {
            'tasks': [
              {'goal': 'Check A', 'group': 'review'},
              {'goal': 'Check B'},
              {'goal': 'Check C', 'group': 'review'},
            ],
          },
        ).subtitle,
        '3 tasks · 1/3 completed · review · background · Check A',
      );

      // Multiple distinct groups omit single-group label.
      expect(
        _completedDelegate(
          {},
          args: {
            'tasks': [
              {'goal': 'Check A', 'group': 'review'},
              {'goal': 'Check B', 'group': 'tests'},
            ],
          },
        ).subtitle,
        '2 tasks · Check A',
      );

      expect(
        _completedDelegate(
          {'action': 'steer', 'subagent_id': 'child-1', 'status': 'queued'},
          args: {
            'action': 'steer',
            'subagent_id': 'child-1',
            'message': 'Check line 42 first.',
          },
        ).subtitle,
        'Steering · Check line 42 first.',
      );

      expect(
        _completedDelegate(
          {
            'action': 'stop',
            'subagent_id': 'child-1',
            'status': 'interrupt_requested',
          },
          args: {'action': 'stop', 'subagent_id': 'child-1'},
        ).subtitle,
        'Stop · child-1',
      );

      expect(
        _completedDelegate(
          {'action': 'list', 'subagents': <Object>[]},
          args: {'action': 'list'},
        ).subtitle,
        'List · 0 live',
      );
    },
  );

  test('ProfileSupervisionObservation stores unmodifiable worktrees', () {
    final key = ProfileSessionKey(
      WorkspaceScope(connectionId: 'conn-1', profileName: 'default'),
      'session-1',
    );
    final empty = ProfileSupervisionObservation(
      key: key,
      subagents: const [],
      unconfirmedSubagentIds: const [],
      subagentsLoading: false,
      subagentsAvailable: true,
      subagentsError: null,
      sessionControl: null,
      sessionControlLoading: false,
      sessionControlWorking: false,
      sessionControlError: null,
      sessionControlNotice: null,
      processes: const [],
      processesLoading: false,
      processesError: null,
      inlineProcessesError: null,
      actionBusy: false,
      actionError: null,
      stopping: const [],
      processErrors: const {},
    );
    expect(empty.worktrees, isEmpty);
    expect(
      () => empty.worktrees.add(
        const GitReviewWorktree(
          path: '/work/a',
          branch: 'main',
          repo: '/work',
          subagentId: 'child-1',
          goal: 'Check',
        ),
      ),
      throwsUnsupportedError,
    );

    const wt = GitReviewWorktree(
      path: '/work/.wt/child-1',
      branch: 'feat/wt-a',
      repo: '/work',
      subagentId: 'child-1',
      goal: 'Check',
    );
    final populated = ProfileSupervisionObservation(
      key: key,
      subagents: const [],
      unconfirmedSubagentIds: const [],
      subagentsLoading: false,
      subagentsAvailable: true,
      subagentsError: null,
      sessionControl: null,
      sessionControlLoading: false,
      sessionControlWorking: false,
      sessionControlError: null,
      sessionControlNotice: null,
      processes: const [],
      processesLoading: false,
      processesError: null,
      inlineProcessesError: null,
      actionBusy: false,
      actionError: null,
      stopping: const [],
      processErrors: const {},
      worktrees: [wt],
    );
    expect(populated.worktrees, [wt]);
    expect(() => populated.worktrees.clear(), throwsUnsupportedError);
  });

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'ProfileSubagentPanel renders task index, depth and matched worktree in row and sheet ${brightness.name} $scale',
        (tester) async {
          tester.view.physicalSize = const Size(320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final key = ProfileSessionKey(
            WorkspaceScope(connectionId: 'conn-1', profileName: 'default'),
            'session-1',
          );
          final session = _FakeSupervisionSession(
            ProfileSupervisionObservation(
              key: key,
              subagents: const [
                GatewaySubagentActivity(
                  id: 'child-branch',
                  goal: 'Verify branch worktree',
                  phase: GatewaySubagentPhase.running,
                  model: 'test-model',
                  toolCount: 3,
                  taskIndex: 1,
                  taskCount: 3,
                  depth: 2,
                ),
                GatewaySubagentActivity(
                  id: 'child-detached',
                  goal: 'Verify detached checkout',
                  phase: GatewaySubagentPhase.running,
                  model: 'test-model',
                  taskIndex: 0,
                  taskCount: 1,
                  depth: 1,
                ),
                GatewaySubagentActivity(
                  id: 'child-unmatched',
                  goal: 'Verify plain child',
                  phase: GatewaySubagentPhase.running,
                  model: 'test-model',
                ),
              ],
              unconfirmedSubagentIds: const [],
              subagentsLoading: false,
              subagentsAvailable: true,
              subagentsError: null,
              sessionControl: null,
              sessionControlLoading: false,
              sessionControlWorking: false,
              sessionControlError: null,
              sessionControlNotice: null,
              processes: const [],
              processesLoading: false,
              processesError: null,
              inlineProcessesError: null,
              actionBusy: false,
              actionError: null,
              stopping: const [],
              processErrors: const {},
              worktrees: const [
                GitReviewWorktree(
                  path: '/work/repo/.wt/branch-a',
                  branch: 'feat/wt-a',
                  repo: '/work/repo',
                  subagentId: 'child-branch',
                  goal: 'Verify branch worktree',
                ),
                GitReviewWorktree(
                  path: '/work/repo/.wt/detached-checkout',
                  branch: null,
                  repo: '/work/repo',
                  subagentId: 'child-detached',
                  goal: 'Verify detached checkout',
                ),
                GitReviewWorktree(
                  path: '/work/repo/.wt/other',
                  branch: 'feat/other',
                  repo: '/work/repo',
                  subagentId: 'other-child',
                  goal: 'Unmatched',
                ),
              ],
            ),
          );
          addTearDown(session.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: ListView(
                  children: [
                    ProfileSubagentPanel(
                      session: session,
                      createResources: (_) =>
                          throw UnimplementedError('Unused in test'),
                      initiallyExpanded: true,
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.text(
              'Task 2 of 3 · Depth 2 · test-model · 3 tool calls · feat/wt-a',
            ),
            findsOneWidget,
          );
          // taskCount == 1 and depth == 1 are omitted; null branch falls back to basename.
          expect(
            find.text('test-model · detached-checkout'),
            findsOneWidget,
          );
          // Unmatched child omits worktree, task index, and depth completely.
          expect(find.text('test-model'), findsOneWidget);
          expect(find.textContaining('feat/other'), findsNothing);

          await tester.tap(find.text('Verify branch worktree'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Task').first);
          await tester.pumpAndSettle();

          expect(find.text('Task 2 of 3'), findsOneWidget);
          expect(find.text('Depth 2'), findsOneWidget);
          expect(find.text('Branch: feat/wt-a'), findsOneWidget);
          expect(
            find.text('Worktree: /work/repo/.wt/branch-a'),
            findsOneWidget,
          );
          expect(find.text('Repo: /work/repo'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'ProfileLiveExecution wraps goal, subagent count and worktree context cleanly ${brightness.name} $scale',
        (tester) async {
          tester.view.physicalSize = const Size(320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final entries = <ChatActivityEntry>[
            const ChatReasoningEntry(
              identity: 'r1',
              text: '## Checking repository state',
              source: 'reasoning.available',
            ),
            const ChatToolEntry(
              GatewayToolActivity(
                toolId: 't1',
                name: 'read_file',
                phase: GatewayToolActivityPhase.completed,
              ),
            ),
          ];

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: ActivityDisplayScope(
                options: ActivityDisplayOptions.defaults,
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: ProfileLiveExecution(
                      entries: entries,
                      goal: _goal(
                        title:
                            'Verify long autonomous release workflow across worktrees',
                        status: SessionGoalStatus.paused,
                        turnsUsed: 4,
                        maxTurns: 12,
                        waitBarrier: SessionGoalWaitBarrier.session(
                          target: 'child-1',
                          reason: 'Awaiting child',
                        ),
                      ),
                      activeSubagentCount: 2,
                      worktrees: const [
                        GitReviewWorktree(
                          path: '/work/repo/.wt/feature-worktree-branch-long',
                          branch: 'feature/worktree-branch-long-name',
                          repo: '/work/repo',
                          subagentId: 'child-1',
                          goal: 'Check',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('live-activity-context')),
            findsOneWidget,
          );
          expect(
            find.text(
              'Verify long autonomous release workflow across worktrees · 4/12 turns · Paused · Waiting',
            ),
            findsOneWidget,
          );
          expect(find.text('2 subagents'), findsOneWidget);
          expect(
            find.text('feature/worktree-branch-long-name'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'ProfileLiveExecution omits context line in minimal style and formats multiple worktrees via ConversationActivity',
    (tester) async {
      final key = ProfileSessionKey(
        WorkspaceScope(connectionId: 'conn-1', profileName: 'default'),
        'session-1',
      );
      final inspection = _FakeSupervisionSession(
        ProfileSupervisionObservation(
          key: key,
          subagents: const [],
          unconfirmedSubagentIds: const [],
          subagentsLoading: false,
          subagentsAvailable: true,
          subagentsError: null,
          sessionControl: null,
          sessionControlLoading: false,
          sessionControlWorking: false,
          sessionControlError: null,
          sessionControlNotice: null,
          processes: const [],
          processesLoading: false,
          processesError: null,
          inlineProcessesError: null,
          actionBusy: false,
          actionError: null,
          stopping: const [],
          processErrors: const {},
        ),
      );
      addTearDown(inspection.dispose);

      final activity = ConversationActivity(
        runtime: _idleRuntime(),
        entries: const [
          ChatToolEntry(
            GatewayToolActivity(
              toolId: 't1',
              name: 'read_file',
              phase: GatewayToolActivityPhase.completed,
            ),
          ),
        ],
        todos: const [],
        inspection: inspection,
        agentsBuilder: () => const SizedBox.shrink(),
        live: true,
        taskCount: 0,
        agentCount: 1,
        goal: _goal(title: 'Refactor parser', turnsUsed: 1, maxTurns: 5),
        activeSubagentCount: 1,
        worktrees: const [
          GitReviewWorktree(
            path: '/work/repo/.wt/a',
            branch: 'feat/a',
            repo: '/work/repo',
            subagentId: 'c1',
            goal: 'A',
          ),
          GitReviewWorktree(
            path: '/work/repo/.wt/b',
            branch: 'feat/b',
            repo: '/work/repo',
            subagentId: 'c2',
            goal: 'B',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: ActivityDisplayScope(
            options: ActivityDisplayOptions.defaults,
            child: Scaffold(body: activity.liveExecution()!),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Refactor parser · 1/5 turns'), findsOneWidget);
      expect(find.text('1 subagent'), findsOneWidget);
      expect(find.text('2 worktrees'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: ActivityDisplayScope(
            options: const ActivityDisplayOptions(
              detailStyle: ActivityDetailStyle.minimal,
            ),
            child: Scaffold(body: activity.liveExecution()!),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('live-activity-context')),
        findsNothing,
      );
      expect(find.text('Refactor parser · 1/5 turns'), findsNothing);
      expect(find.text('1 subagent'), findsNothing);
      expect(find.text('2 worktrees'), findsNothing);
    },
  );

  testWidgets(
    'ProfileToolActivitySection includes saved agent count alongside duration and reviews',
    (tester) async {
      final singleAgent = TranscriptTimeline.project([
        {'id': 1, 'role': 'user', 'content': 'Run delegation', 'timestamp': 1000},
        {
          'id': 2,
          'role': 'assistant',
          'content': '',
          'tool_calls': [
            {
              'id': 'call-1',
              'type': 'function',
              'function': {
                'name': 'delegate_task',
                'arguments': jsonEncode({
                  'tasks': [
                    {'goal': 'Inspect logs'},
                  ],
                }),
              },
            },
          ],
        },
        {
          'id': 3,
          'role': 'tool',
          'tool_call_id': 'call-1',
          'content': jsonEncode({
            'results': [
              {'task_index': 0, 'status': 'completed', 'summary': 'Done'},
            ],
          }),
        },
        {'id': 4, 'role': 'assistant', 'content': 'Finished', 'timestamp': 1084},
      ], presentationId: (row) => row['id']!);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileToolActivitySection(
              section: singleAgent.sections.firstWhere((s) => s.isActivity),
            ),
          ),
        ),
      );
      expect(find.text('Activity · 1 tool'), findsOneWidget);
      expect(find.text('· 1m 24s · 1 agent'), findsOneWidget);

      final twoAgentsNoDuration = TranscriptTimeline.project([
        {
          'id': 1,
          'role': 'tool',
          'tool_name': 'delegate_task',
          'content': jsonEncode({
            'results': [
              {'task_index': 0, 'status': 'completed'},
              {'task_index': 1, 'status': 'completed'},
            ],
          }),
        },
      ], presentationId: (row) => row['id']!);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileToolActivitySection(
              section: twoAgentsNoDuration.sections.single,
            ),
          ),
        ),
      );
      expect(find.text('Activity · 1 tool'), findsOneWidget);
      expect(find.text('· 2 agents'), findsOneWidget);
    },
  );
}
