import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wing/core/models/app_preferences.dart';
import 'package:wing/core/models/git_review.dart';
import 'package:wing/core/models/hermes_question.dart';
import 'package:wing/core/models/session_control.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/widgets/activity_display_scope.dart';
import 'package:wing/core/widgets/compact_activity_row.dart';
import 'package:wing/core/widgets/profile_chat_indicator.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'package:wing/core/widgets/source_code_text.dart';
import 'support/process_batch_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/chat_runtime.dart';
import 'package:wing/core/models/gateway_activity.dart';
import 'package:wing/core/models/transcript_timeline.dart';
import 'package:wing/core/services/chat_runtime.dart' as execution;
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/profile_execution_activity.dart';
import 'package:wing/core/widgets/profile_live_execution.dart';
import 'package:wing/core/widgets/activity_time.dart';
import 'package:wing/core/widgets/anchored_expansion_tile.dart';
import 'package:wing/core/widgets/profile_tool_call.dart';
import 'package:wing/core/widgets/profile_tool_activity.dart';
import 'package:wing/core/widgets/tool_activity_details.dart';

import 'helpers/pump_markdown_widget.dart';

void main() {
  testWidgets('live Activity retains a saved process completion output', (
    tester,
  ) async {
    final saved = TranscriptTimeline.project([
      {
        'id': 1,
        'role': 'user',
        'display_kind': 'process_complete',
        'content':
            '[IMPORTANT: Background process proc_test completed normally '
            '(exit code 0).\nCommand: check\nOutput:\nProcess result\n]',
        'display_metadata': {'display_text': 'Background check finished'},
      },
    ], presentationId: (row) => row['id'] as int).sections.single;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileLiveExecution(
            entries: const [],
            savedActivity: saved,
            running: false,
          ),
        ),
      ),
    );
    expect(find.text('Background check finished'), findsNothing);
    await tester.tap(find.text('Activity').first);
    await tester.pumpAndSettle();
    // The outer live disclosure contains the existing execution-run disclosure.
    await tester.tap(find.text('Activity').last);
    await tester.pumpAndSettle();
    expect(find.text('Background check finished'), findsOneWidget);
    await tester.tap(find.text('Process update'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SourceCodeText &&
            widget.text == 'Command: check\nOutput:\nProcess result',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final sample in <String, Map<String, dynamic>>{
    'completed': {
      'content':
          '[IMPORTANT: Background process proc_a completed normally (exit code 0).\nCommand: check\nOutput:\ndone\n]',
    },
    'failed': {
      'content':
          '[IMPORTANT: Background process proc_a exited (exit code 1).\nCommand: check\nOutput:\nfailed\n]',
    },
    'watch match': {
      'content':
          '[IMPORTANT: Background process proc_a matched watch pattern "DevTools listening".\nCommand: check\nOutput:\nlistening\n]',
    },
    'batch': {'content': processBatchEnvelope},
    'missing body': {'content': '', 'display_kind': 'process_complete'},
  }.entries) {
    testWidgets('process row keeps ${sample.key} details and focus', (
      tester,
    ) async {
      final row = {'id': 8, 'role': 'user', ...sample.value};
      final message = TranscriptMessage.fromRow(row);
      final timeline = TranscriptTimeline.project([
        row,
      ], presentationId: (_) => 8);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ProfileActivityTimeline(
                groups: timeline.sections.single.groups,
                expandedMessageId: 8,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CompactActivityRow), findsOneWidget);
      expect(find.byType(ActivityDetailsCard), findsOneWidget);
      expect(find.text('Process update'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);
      expect(find.text(message.text), findsWidgets);
      final output = message.noticeResult;
      if (output == null) {
        expect(find.text('Output'), findsNothing);
      } else {
        expect(
          find.byWidgetPredicate(
            (widget) => widget is SourceCodeText && widget.text == output,
          ),
          findsOneWidget,
        );
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await tester.ensureVisible(find.byTooltip('Copy Output'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Copy Output'));
        await tester.pumpAndSettle();
        expect(copied, output);
        if (sample.key == 'batch') {
          final open = find.byTooltip('Open Output');
          expect(open, findsOneWidget);
          await tester.ensureVisible(open);
          await tester.pumpAndSettle();
          await tester.tap(open);
          await tester.pumpAndSettle();
          expect(
            find.byWidgetPredicate(
              (widget) => widget is SourceCodeText && widget.text == output,
            ),
            findsOneWidget,
          );
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.text('Process update'), findsOneWidget);
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  test('reasoning keeps its first posting time through deltas and sealing', () {
    final runtime = execution.ChatRuntime(runtimeId: 'timed-reasoning');
    runtime.beginTurn(submitting: false);
    final first = DateTime.fromMillisecondsSinceEpoch(1000000);
    runtime.observeReasoning('reasoning.delta', {
      'text': 'First',
    }, receivedAt: first);
    runtime.observeReasoning('reasoning.delta', {
      'text': ' chunk',
    }, receivedAt: first.add(const Duration(seconds: 8)));
    runtime.observeReasoning('reasoning.available', {
      'text': 'Summary',
    }, receivedAt: first.add(const Duration(seconds: 9)));
    expect(
      (runtime.observation.activityEntries.single as ChatReasoningEntry)
          .postedAt,
      first,
    );
    runtime.observeTool('tool.start', {'tool_id': 'next', 'name': 'terminal'});
    final next = first.add(const Duration(seconds: 20));
    runtime.observeReasoning('reasoning.delta', {
      'text': 'Next',
    }, receivedAt: next);
    runtime.finishSegment();
    final entries = runtime.observation.activityEntries
        .whereType<ChatReasoningEntry>();
    expect(entries.map((entry) => entry.postedAt), [first, next]);
    expect(entries.every((entry) => !entry.running), isTrue);
  });

  testWidgets(
    'interval counter ticks alone, freezes and resumes from wall time',
    (tester) async {
      final start = DateTime(2026, 10, 20, 12);
      var now = start.add(const Duration(seconds: 3));
      var parentBuilds = 0;
      Future<void> show({DateTime? end, bool enabled = true}) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TickerMode(
                enabled: enabled,
                child: Builder(
                  builder: (_) {
                    parentBuilds++;
                    return ActivityTime.interval(
                      start: start,
                      end: end,
                      wallClock: () => now,
                    );
                  },
                ),
              ),
            ),
          ),
        );
      }

      await show();
      final builds = parentBuilds;
      expect(find.text('· 3.0 s'), findsOneWidget);
      now = now.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('· 5.0 s'), findsOneWidget);
      expect(parentBuilds, builds);
      await show(enabled: false);
      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('· 5.0 s'), findsOneWidget);
      await show();
      expect(find.text('· 35 s'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('· 45 s'), findsOneWidget);
      await show(end: start.add(const Duration(seconds: 7)));
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('· 7.0 s'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'history commentary does not replay reasoning or move open Activity',
    (tester) async {
      final runtime = execution.ChatRuntime(runtimeId: 'history-commentary');
      runtime.beginTurn(submitting: false);
      for (var i = 0; i < 5; i++) {
        runtime.observeTool('tool.complete', {
          'tool_id': 'earlier-$i',
          'name': 'read_file',
          'result': 'Earlier result $i',
        });
      }
      runtime.observeReasoning('reasoning.delta', {
        'text': 'Checking updates.',
      });
      runtime.observeTool('tool.start', {
        'tool_id': 'current',
        'name': 'terminal',
      });
      const commentary = 'I will compare current upstream.';
      final saved = <Map<String, dynamic>>[
        {'id': 1, 'role': 'user', 'content': 'Check upstream.'},
        {
          'id': 2,
          'role': 'assistant',
          'content': '',
          'reasoning': 'Checking updates.\n\n$commentary',
          'reasoning_content': 'Checking updates.\n\n$commentary',
          'display_reasoning': 'Checking updates.',
          'display_commentary': [commentary],
          'tool_calls': [
            {
              'id': 'current',
              'function': {'name': 'terminal', 'arguments': '{}'},
            },
          ],
        },
      ];
      Future<ChatTranscriptProjection> show(
        List<Map<String, dynamic>> rows,
      ) async {
        final projection = ChatTranscriptProjection(
          savedRows: rows,
          streamingMessage: null,
          runtime: runtime.observation,
          presentationId: (row) => row['id']!,
          liveAnswering: true,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: ProfileLiveExecution(
                  entries: projection.activity,
                  savedActivity: projection.timeline.adjacentLiveActivity,
                ),
              ),
            ),
          ),
        );
        await tester.settleMarkdown();
        return projection;
      }

      await show([saved.first]);
      // Earlier 5-tool phase is on the past rail; expand it to inspect a tool.
      final pastFiveTools = find.text('5 tools');
      await tester.ensureVisible(pastFiveTools);
      await tester.pumpAndSettle();
      await tester.tap(pastFiveTools);
      await tester.pumpAndSettle();
      final originalTool = tester.element(find.byType(ProfileToolCall).first);
      final projection = await show(saved);
      expect(
        find.text('Checking updates.'),
        findsOneWidget,
        reason: 'History must not replay raw reasoning beside its live copy.',
      );
      expect(
        tester.element(find.byType(ProfileToolCall).first),
        same(originalTool),
      );
      // Chronological: past 5 tools sit above active "Checking updates." Focus Card.
      expect(
        tester.getTopLeft(pastFiveTools).dy,
        lessThan(tester.getTopLeft(find.text('Checking updates.')).dy),
      );
      expect(find.text('Timeline'), findsNothing);
      expect(projection.rows.map((row) => row['id']), [1]);
      expect(saved[1]['reasoning'], 'Checking updates.\n\n$commentary');
      expect(
        runtime.observation.activityEntries
            .whereType<ChatReasoningEntry>()
            .single
            .text,
        'Checking updates.',
      );
      // Toggle past phase closed and open again to verify all 5 tools remain.
      await tester.tap(pastFiveTools);
      await tester.pumpAndSettle();
      expect(find.byType(ProfileToolCall), findsOneWidget);
      await tester.tap(pastFiveTools);
      await tester.pumpAndSettle();
      expect(find.byType(ProfileToolCall), findsNWidgets(6));
    },
  );
  test('reasoning overlap requires exact call ownership and received text', () {
    final runtime = execution.ChatRuntime(runtimeId: 'reasoning-scope');
    runtime.beginTurn(submitting: false);
    runtime.observeReasoning('reasoning.delta', {'text': 'Streamed plan'});
    runtime.observeReasoning('reasoning.available', {'text': 'Saved summary'});
    runtime.observeTool('tool.start', {
      'tool_id': 'current',
      'name': 'read_file',
    });
    final matched = <String, dynamic>{
      'id': 1,
      'role': 'assistant',
      'content': '',
      'reasoning': 'Saved summary',
      'tool_calls': [
        {
          'id': 'current',
          'function': {'name': 'read_file', 'arguments': '{}'},
        },
      ],
    };
    final distinct = [
      {...matched, 'id': 2, 'reasoning': 'Unobserved saved reasoning'},
      {...matched, 'id': 3, 'content': 'A saved answer'},
      {...matched, 'id': 4, 'tool_calls': <Object>[]},
      {
        ...matched,
        'id': 5,
        'tool_calls': [
          {'id': 'earlier-turn'},
        ],
      },
      {
        ...matched,
        'id': 6,
        'tool_calls': [
          {'id': 'current'},
          {'id': 'unobserved'},
        ],
      },
    ];
    final projection = ChatTranscriptProjection(
      savedRows: [matched, ...distinct],
      streamingMessage: null,
      runtime: runtime.observation,
      presentationId: (row) => row['id']!,
      liveAnswering: true,
    );
    expect(projection.rows.map((row) => row['id']), [2, 3, 4, 5, 6]);
    expect(projection.activity, hasLength(2));
  });
  test('live history refresh does not replay reasoning before its tools', () {
    final runtime = execution.ChatRuntime(runtimeId: 'reasoning-receipts');
    runtime.beginTurn(submitting: false);
    final rows = <Map<String, dynamic>>[
      {'id': 1, 'role': 'user', 'content': 'Check both sources.'},
    ];
    for (var i = 0; i < 2; i++) {
      runtime.observeReasoning('reasoning.available', {'text': 'Plan $i'});
      runtime.observeTool('tool.complete', {
        'tool_id': 'call-$i',
        'name': 'read_file',
        'result': 'Result $i',
      });
      rows.addAll([
        {
          'id': 2 + i * 2,
          'role': 'assistant',
          'content': '',
          'reasoning': 'Plan $i',
          'tool_calls': [
            {
              'id': 'call-$i',
              'function': {'name': 'read_file', 'arguments': '{}'},
            },
          ],
        },
        {
          'id': 3 + i * 2,
          'role': 'tool',
          'tool_call_id': 'call-$i',
          'content': 'Result $i',
        },
      ]);
    }
    ChatTranscriptProjection project(bool live) => ChatTranscriptProjection(
      savedRows: rows,
      streamingMessage: null,
      runtime: runtime.observation,
      presentationId: (row) => row['id']!,
      liveAnswering: live,
    );
    final live = project(true);
    expect(live.rows.map((row) => row['id']), [1]);
    expect(live.activity, hasLength(4));
    expect(
      live.timeline.sections.where((section) => section.isActivity),
      isEmpty,
    );
    expect(rows, hasLength(5));
    final saved = project(false);
    expect(saved.rows, hasLength(5));
    expect(saved.timeline.sections.last.toolCount, 2);
  });
  test('live Activity association respects conversation boundaries', () {
    final work = <Map<String, dynamic>>[
      {'id': 1, 'role': 'user', 'content': 'Find local lunch.'},
      {
        'id': 2,
        'role': 'assistant',
        'content': '',
        'reasoning': 'Earlier reasoning',
      },
    ];
    TranscriptTimeline project(List<Map<String, dynamic>> rows, {int? live}) =>
        TranscriptTimeline.project(
          rows,
          presentationId: (row) => row['id']!,
          liveMessageIndex: live,
        );
    final pending = project(work);
    expect(pending.adjacentLiveActivity, same(pending.sections.last));
    final streaming = project([
      ...work,
      {'id': 3, 'role': 'assistant', 'content': 'Current answer'},
    ], live: 2);
    expect(
      streaming.adjacentLiveActivity,
      same(streaming.sections[streaming.sections.length - 2]),
    );
    expect(
      project([
        ...work,
        {'id': 3, 'role': 'user', 'content': 'A later question'},
        {'id': 4, 'role': 'assistant', 'content': 'A later answer'},
      ], live: 3).adjacentLiveActivity,
      isNull,
    );
    expect(
      project([
        ...work,
        {'id': 3, 'role': 'assistant', 'content': 'A saved answer'},
        {'id': 4, 'role': 'assistant', 'content': 'Another live answer'},
      ], live: 3).adjacentLiveActivity,
      isNull,
    );
    expect(
      project([
        ...work,
        {'id': 3, 'role': 'system', 'content': 'review: Memory updated'},
      ]).adjacentLiveActivity,
      isNull,
    );
    expect(work, hasLength(2));
  });
  ChatToolEntry tool(String id) => ChatToolEntry(
    GatewayToolActivity(
      toolId: id,
      name: 'read_file',
      phase: GatewayToolActivityPhase.completed,
      arguments: '{"path":"$id.md"}',
      result: '## Received $id\n\nExact received text.',
      durationSeconds: .4,
    ),
  );
  test(
    'history reconciliation retains live ordering until the turn retires',
    () {
      final runtime = execution.ChatRuntime(runtimeId: 'live');
      runtime.beginTurn(submitting: false);
      runtime.observeTool('tool.start', {
        'tool_id': 'one',
        'name': 'read_file',
      });
      runtime.observeTool('tool.complete', {
        'tool_id': 'one',
        'name': 'read_file',
        'result': 'Original output',
      });
      runtime.observeReasoning('reasoning.available', {
        'text': 'Original reasoning',
      });
      runtime.reconcileHistoricalActivity();
      expect(runtime.observation.activityEntries, hasLength(2));
      expect(
        (runtime.observation.activityEntries.first as ChatToolEntry)
            .activity
            .result,
        'Original output',
      );
      runtime.observeExecutionSnapshot({'running': false});
      runtime.reconcileHistoricalActivity();
      expect(runtime.observation.activityEntries, isEmpty);
    },
  );
  ChatReasoningEntry reasoning(String id, String text, {DateTime? at}) =>
      ChatReasoningEntry(
        identity: id,
        text: text,
        source: 'reasoning.available',
        postedAt: at,
      );
  Future<void> show(
    WidgetTester tester,
    List<ChatActivityEntry> entries, {
    TranscriptTimelineSection? saved,
    bool running = true,
    bool writing = false,
    bool failed = false,
    DateTime? startedAt,
    DateTime? endedAt,
    Widget? indicator,
    SessionGoal? goal,
    int activeSubagentCount = 0,
    List<GitReviewWorktree> worktrees = const [],
    ActivityDisplayOptions options = ActivityDisplayOptions.defaults,
    Brightness brightness = Brightness.dark,
    double textScale = 1.0,
    bool disableAnimations = false,
    Size? surfaceSize,
  }) async {
    if (surfaceSize != null) {
      tester.view.physicalSize = surfaceSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: ActivityDisplayScope(options: options, child: child!),
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ProfileLiveExecution(
                entries: entries,
                savedActivity: saved,
                running: running,
                writing: writing,
                failed: failed,
                startedAt: startedAt,
                endedAt: endedAt,
                indicator: indicator,
                goal: goal,
                activeSubagentCount: activeSubagentCount,
                worktrees: worktrees,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> open(WidgetTester tester) async {
    final toggle = find.byKey(const ValueKey('live-activity-toggle'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
  }

  Finder call(String id) => find.byWidgetPredicate(
    (w) => w is ProfileToolCall && w.call.callId == id,
  );

  testWidgets('live Focus Stage opens chronologically with past rail', (
    tester,
  ) async {
    await show(tester, [
      reasoning('one', '## First update\n\nEarlier body.'),
      tool('one'),
      reasoning('two', '**Latest update**\n\nFull reasoning body.'),
      tool('two'),
    ]);
    // Both phases are immediately visible chronologically: past rail above Focus Card.
    expect(find.byKey(const ValueKey('live-activity-past-rail')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-activity-focus-card')), findsOneWidget);
    expect(find.text('First update'), findsOneWidget);
    expect(find.text('1 tool'), findsOneWidget);
    expect(find.text('Earlier body.'), findsNothing);
    expect(find.text('Latest update'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-activity-reasoning-tail')), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('First update')).dy,
      lessThan(tester.getTopLeft(find.text('Latest update')).dy),
    );
    // Active tool is visible immediately inside Focus Card; past tool stays collapsed.
    expect(call('two'), findsOneWidget);
    expect(call('one'), findsNothing);
    expect(find.text('Timeline'), findsNothing);

    // Expanding past phase reveals its full authored reasoning and bare tool row.
    await tester.tap(find.text('First update'));
    await tester.pumpAndSettle();
    await tester.settleMarkdown();
    expect(find.text('Earlier body.', findRichText: true), findsOneWidget);
    expect(call('one'), findsOneWidget);
    expect(
      tester.getTopLeft(call('one')).dy,
      lessThan(tester.getTopLeft(find.text('Latest update')).dy),
    );
  });

  testWidgets('active reasoning expands during streaming and folds on settlement', (
    tester,
  ) async {
    final entries = [
      reasoning(
        'one',
        '## Preparing isolated browser launch\n\nExact reasoning body.',
      ),
      tool('one'),
    ];
    await show(tester, entries);
    expect(find.text('Preparing isolated browser launch'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-activity-reasoning-tail')), findsOneWidget);
    expect(find.byType(ActivityDetailsCard), findsNothing);

    // Tapping Focus Card header expands full reasoning with Copy/View actions.
    await open(tester);
    await tester.settleMarkdown();
    expect(find.byType(ActivityDetailsCard), findsOneWidget);
    expect(
      find.text('Exact reasoning body.', findRichText: true),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('live-activity-reasoning-tail')), findsNothing);

    // Settling folds into Activity · 1 tool with expandable historical reasoning.
    await show(tester, entries, running: false);
    expect(find.text('Activity · 1 tool'), findsOneWidget);
    await open(tester);
    final row = find.byType(ProfileReasoningDisclosure);
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.byType(AnchoredExpansionTile)),
      findsOneWidget,
    );
    await tester.tap(find.text('Preparing isolated browser launch'));
    await tester.pumpAndSettle();
    await tester.settleMarkdown();
    expect(
      find.text('Exact reasoning body.', findRichText: true),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('late tool completion updates its past phase in place', (
    tester,
  ) async {
    final runtime = execution.ChatRuntime(runtimeId: 'late-result');
    runtime.beginTurn(submitting: false);
    runtime.observeReasoning('reasoning.delta', {'text': 'First thought'});
    runtime.observeTool('tool.start', {
      'tool_id': 'slow',
      'name': 'read_file',
      'arguments': {'path': 'slow.md'},
    });
    await show(tester, runtime.observation.activityEntries);
    runtime.observeReasoning('reasoning.delta', {'text': 'Next thought'});
    await show(tester, runtime.observation.activityEntries);
    // Past phase with a still-running tool auto-expands and shows running pill.
    expect(find.text('1 running'), findsOneWidget);
    expect(call('slow'), findsOneWidget);
    final old = tester.element(call('slow'));
    expect(
      tester.getTopLeft(find.text('First thought')).dy,
      lessThan(tester.getTopLeft(call('slow')).dy),
    );
    expect(
      tester.getTopLeft(call('slow')).dy,
      lessThan(tester.getTopLeft(find.text('Next thought')).dy),
    );
    runtime.observeTool('tool.complete', {
      'tool_id': 'slow',
      'name': 'read_file',
      'result': 'Late result',
    });
    await show(tester, runtime.observation.activityEntries);
    expect(find.text('1 running'), findsNothing);
    expect(tester.element(call('slow')), same(old));
    expect(tester.widget<ProfileToolCall>(call('slow')).call.result, isNotNull);
  });

  testWidgets('open tool detail survives promotion when new reasoning arrives', (
    tester,
  ) async {
    final initial = [reasoning('one', 'First heading'), tool('one')];
    await show(tester, initial);
    await tester.tap(find.text('Read file'));
    await tester.pumpAndSettle();
    await tester.settleMarkdown();
    expect(find.byType(ToolActivityDetailsView), findsOneWidget);

    // Promoting Phase 1 to the past rail must auto-expand it and keep the open tool detail visible!
    await show(tester, [
      ...initial,
      reasoning('two', 'Second heading'),
      tool('two'),
    ]);
    await tester.settleMarkdown();
    expect(call('one'), findsOneWidget);
    expect(find.byType(ToolActivityDetailsView), findsOneWidget);
    expect(call('two'), findsOneWidget);
    expect(
      tester.getTopLeft(call('one')).dy,
      lessThan(tester.getTopLeft(call('two')).dy),
    );
  });

  testWidgets('duplicate heading text retains separate event identities', (
    tester,
  ) async {
    await show(tester, [
      reasoning('one', 'Same heading'),
      tool('one'),
      reasoning('two', 'Same heading'),
    ]);
    expect(find.text('Same heading'), findsNWidgets(2));
    expect(
      find.byKey(const ValueKey<Object>(('live-past-step', ('reasoning', 'one')))),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('live-activity-focus-card')), findsOneWidget);
  });

  testWidgets(
    'saved and native runs merge chronologically without rebuilding open calls',
    (tester) async {
      TranscriptTimelineSection saved(List<int> ids) =>
          TranscriptTimeline.project([
            for (final id in ids)
              {
                'id': id,
                'role': 'tool',
                'tool_call_id': 'saved-$id',
                'tool_name': 'read_file',
                'content': 'Result $id',
              },
          ], presentationId: (row) => row['id']!).sections.single;
      await show(tester, [tool('native')], saved: saved([2]));
      final old = tester.element(call('native'));
      expect(
        tester
            .widgetList<ProfileToolCall>(find.byType(ProfileToolCall))
            .map((w) => w.call.callId),
        ['saved-2', 'native'],
      );
      await show(tester, [tool('native')], saved: saved([1, 2]));
      expect(tester.element(call('native')), same(old));
      expect(
        tester
            .widgetList<ProfileToolCall>(find.byType(ProfileToolCall))
            .map((w) => w.call.callId),
        ['saved-1', 'saved-2', 'native'],
      );
    },
  );

  testWidgets('saved reasoning keeps its chronological position beside native reasoning', (
    tester,
  ) async {
    final saved = TranscriptTimeline.project([
      {
        'id': 1,
        'role': 'tool',
        'tool_call_id': 'old',
        'tool_name': 'read_file',
        'content': 'Old result',
      },
      {
        'id': 2,
        'role': 'assistant',
        'content': '',
        'reasoning': 'Saved heading',
      },
      {
        'id': 3,
        'role': 'tool',
        'tool_call_id': 'joined',
        'tool_name': 'read_file',
        'content': 'Joined result',
      },
    ], presentationId: (row) => row['id']!).sections.single;
    await show(tester, [
      tool('native'),
      reasoning('last', 'Native heading'),
    ], saved: saved);
    expect(find.text('1 tool'), findsOneWidget);
    expect(find.text('2 tools'), findsOneWidget);
    expect(find.text('Saved heading'), findsOneWidget);
    expect(find.text('Native heading'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('1 tool')).dy,
      lessThan(tester.getTopLeft(find.text('Saved heading')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Saved heading')).dy,
      lessThan(tester.getTopLeft(find.text('Native heading')).dy),
    );
  });

  testWidgets(
    'phase durations keep chronological boundaries across past rail and Focus Card',
    (tester) async {
      final start = DateTime.fromMillisecondsSinceEpoch(1000000);
      final entries = [
        tool('first'),
        reasoning('r1', 'First', at: start.add(const Duration(seconds: 12))),
        tool('second'),
        reasoning('r2', 'Second', at: start.add(const Duration(seconds: 31))),
        tool('last'),
      ];
      await show(tester, entries, startedAt: start);
      expect(find.text('· 12 s'), findsOneWidget);
      expect(find.text('· 19 s'), findsOneWidget);
      expect(
        tester
            .widgetList<ActivityTime>(find.byType(ActivityTime))
            .any((t) => t.durationSeconds == null),
        isTrue,
      );
      await show(
        tester,
        entries,
        startedAt: start,
        endedAt: start.add(const Duration(seconds: 40)),
        running: false,
      );
      expect(find.byType(ProfileActivitySection), findsNothing);
      await open(tester);
      expect(find.text('· 12 s'), findsOneWidget);
      expect(find.text('· 19 s'), findsOneWidget);
      expect(find.text('· 9.0 s'), findsOneWidget);
    },
  );

  testWidgets('unknown reversed and zero time boundaries remain qualified', (
    tester,
  ) async {
    final start = DateTime.fromMillisecondsSinceEpoch(1000000);
    final entries = [
      tool('first'),
      reasoning('one', 'Boundary', at: start),
      tool('last'),
    ];
    await show(tester, entries);
    expect(find.text('· 0 ms'), findsNothing);
    await show(
      tester,
      entries,
      startedAt: start.add(const Duration(seconds: 1)),
    );
    expect(find.text('· 0 ms'), findsNothing);
    await show(tester, entries, startedAt: start);
    expect(find.text('· 0 ms'), findsOneWidget);
  });

  testWidgets(
    'empty reasoning does not split tools and burst overflow remains reachable',
    (tester) async {
      await show(tester, [
        for (var i = 0; i < 12; i++) tool('old-$i'),
        reasoning('empty', '  \n '),
        reasoning('boundary', 'Check three more'),
        for (var i = 0; i < 5; i++) tool('new-$i'),
      ]);
      // Past phase has 12 tools (empty reasoning did not split them); active Focus Card caps 5 tools -> +2 earlier tools completed.
      expect(find.text('12 tools'), findsOneWidget);
      expect(find.text('+2 earlier tools completed'), findsOneWidget);
      expect(find.byType(ProfileToolCall), findsNWidgets(3));
      await tester.openLiveActivity();
      expect(find.byType(ProfileToolCall), findsNWidgets(17));
      expect(
        tester
            .widgetList<ProfileToolCall>(find.byType(ProfileToolCall))
            .map((w) => w.call.callId),
        [for (var i = 0; i < 12; i++) 'old-$i', for (var i = 0; i < 5; i++) 'new-$i'],
      );
    },
  );

  testWidgets('past rail caps beyond three steps while pinning running and failed steps', (
    tester,
  ) async {
    ChatToolEntry failedTool(String id) => ChatToolEntry(
      GatewayToolActivity(
        toolId: id,
        name: 'terminal',
        phase: GatewayToolActivityPhase.completed,
        arguments: '{"command":"false"}',
        result: '{"exit_code":1,"error":"Exit code 1"}',
      ),
    );
    final entries = <ChatActivityEntry>[
      reasoning('r0', 'Step 0'),
      tool('t0'),
      reasoning('r1', 'Step 1 failed'),
      failedTool('t1-fail'),
      for (var i = 2; i < 7; i++) ...[
        reasoning('r$i', 'Step $i'),
        tool('t$i'),
      ],
      reasoning('r7', 'Current step'),
    ];
    await show(tester, entries);
    // 7 past steps -> pinned: r1 (failed) + last 2 (r5, r6) = 3 visible, 4 folded.
    expect(find.text('+4 earlier steps'), findsOneWidget);
    expect(find.text('Step 1 failed'), findsOneWidget);
    expect(find.text('1 failed'), findsOneWidget);
    expect(find.text('Step 5'), findsOneWidget);
    expect(find.text('Step 6'), findsOneWidget);
    expect(find.text('Step 0'), findsNothing);
    expect(find.text('Current step'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-activity-earlier-steps')));
    await tester.pumpAndSettle();
    expect(find.text('Hide earlier steps'), findsOneWidget);
    expect(find.text('Step 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('single reasoning phase with zero tools shows compact Focus Card', (
    tester,
  ) async {
    await show(tester, [
      reasoning('only', '## Thinking through options\n\nWeighing tradeoffs.'),
    ]);
    expect(find.byKey(const ValueKey('live-activity-past-rail')), findsNothing);
    expect(find.byKey(const ValueKey('live-activity-focus-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('live-activity-tools-overflow')), findsNothing);
    expect(find.text('Thinking through options'), findsOneWidget);
    expect(find.text('Weighing tradeoffs.'), findsOneWidget);

    await show(tester, [
      reasoning('only', '## Thinking through options\n\nWeighing tradeoffs.'),
    ], running: false);
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('0 tools'), findsNothing);
  });

  testWidgets('tool-only turn uses Working heading without duplicating tool title', (
    tester,
  ) async {
    await show(tester, [tool('only')]);
    expect(find.text('Working'), findsOneWidget);
    expect(find.text('Read file'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-activity-reasoning-tail')), findsNothing);
  });

  testWidgets('writing softens Focus Card and retires tail while keeping tap-to-expand', (
    tester,
  ) async {
    final entries = [
      reasoning('r1', '## Drafting answer\n\nSummarizing verified facts.'),
      tool('t1'),
    ];
    await show(tester, entries, writing: true);
    expect(find.text('Drafting answer'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-activity-reasoning-tail')), findsNothing);

    await open(tester);
    await tester.settleMarkdown();
    expect(
      find.text('Summarizing verified facts.', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('failed turn keeps Focus Card open with danger border', (
    tester,
  ) async {
    final entries = [
      reasoning('r1', 'Running build check'),
      ChatToolEntry(
        const GatewayToolActivity(
          toolId: 'bad',
          name: 'terminal',
          phase: GatewayToolActivityPhase.completed,
          result: '{"exit_code":1,"error":"Command failed"}',
        ),
      ),
    ];
    await show(tester, entries, running: true, failed: true);
    final card = tester.widget<Container>(
      find.byKey(const ValueKey('live-activity-focus-card')),
    );
    final decoration = card.decoration! as BoxDecoration;
    expect(
      (decoration.border! as Border).top.color,
      wingTheme(Brightness.dark).extension<WingTokens>()!.danger,
    );
  });

  testWidgets('embedded ActivityDetailsCard omits outer perimeter border inside Focus Card', (
    tester,
  ) async {
    await show(tester, [
      reasoning('r1', '## Reviewing file\n\nInspecting lines.'),
      tool('t1'),
    ]);
    await tester.tap(find.text('Read file'));
    await tester.pumpAndSettle();
    await tester.settleMarkdown();
    final detailsCard = find.byType(ActivityDetailsCard).first;
    final container = tester.widget<Container>(
      find.descendant(of: detailsCard, matching: find.byType(Container)).first,
    );
    final border = (container.decoration! as BoxDecoration).border! as Border;
    expect(border.left, BorderSide.none);
    expect(border.right, BorderSide.none);
    expect(border.top, isNot(BorderSide.none));
  });

  testWidgets('320dp and 200% text with reduced motion renders cleanly with real indicator, timing, context and contrast', (
    tester,
  ) async {
    double contrastRatio(Color foreground, Color background) {
      final fgLum = foreground.computeLuminance();
      final bgLum = background.computeLuminance();
      final lighter = math.max(fgLum, bgLum);
      final darker = math.min(fgLum, bgLum);
      return (lighter + 0.05) / (darker + 0.05);
    }

    final runtime = execution.ChatRuntime(runtimeId: 'a11y-check');
    runtime.beginTurn(submitting: false);
    final startedAt = DateTime.now().subtract(const Duration(seconds: 42));
    const goal = SessionGoal(
      title: 'Verify release readiness',
      status: SessionGoalStatus.active,
      turnsUsed: 3,
      maxTurns: 10,
      contract: SessionGoalContract(
        outcome: 'Ready',
        verification: 'Green',
        constraints: 'Stock',
        boundaries: 'Client',
        stopWhen: 'Verified',
      ),
      subgoals: [],
      gates: [],
    );

    for (final brightness in Brightness.values) {
      final tokens = wingTheme(brightness).extension<WingTokens>()!;
      expect(
        contrastRatio(tokens.muted, tokens.raised),
        greaterThanOrEqualTo(4.5),
        reason: 'Secondary text in ${brightness.name} Focus Card must meet WCAG AA',
      );
      await show(
        tester,
        [
          reasoning('r0', 'Comparing deployment configuration across environments'),
          ChatToolEntry(
            const GatewayToolActivity(
              toolId: 'fail',
              name: 'terminal',
              phase: GatewayToolActivityPhase.completed,
              result: '{"exit_code":1,"error":"Permission denied"}',
            ),
          ),
          reasoning(
            'r1',
            '## Verifying fallback configuration\n\nChecking secondary endpoints and retries.',
          ),
          tool('t1'),
          tool('t2'),
          tool('t3'),
          tool('t4'),
        ],
        startedAt: startedAt,
        indicator: ProfileChatIndicator(
          runtime: runtime.observation,
          subagents: const [],
          unconfirmedSubagentIds: const {},
        ),
        goal: goal,
        activeSubagentCount: 2,
        worktrees: const [
          GitReviewWorktree(
            path: '/repo/wt',
            branch: 'feat/live-ui',
            repo: '/repo',
            subagentId: 'child-1',
            goal: 'Verify release readiness',
          ),
        ],
        brightness: brightness,
        textScale: 2.0,
        disableAnimations: true,
        surfaceSize: const Size(320, 844),
      );
      expect(tester.takeException(), isNull);
      final headingRect = tester.getRect(
        find.text('Verifying fallback configuration'),
      );
      expect(headingRect.width, greaterThan(60));
      expect(headingRect.right, lessThanOrEqualTo(320));
      expect(
        tester.getSize(find.byKey(const ValueKey('live-activity-toggle'))).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey('live-activity-tools-overflow')))
            .height,
        greaterThanOrEqualTo(48),
      );
      expect(find.byKey(const ValueKey('live-activity-context')), findsOneWidget);
      expect(find.byType(ActivityTime), findsWidgets);
    }
  });

  testWidgets('promoted phase with open tool can still be explicitly collapsed and reopened', (
    tester,
  ) async {
    final initial = [reasoning('one', 'First heading'), tool('one')];
    await show(tester, initial);
    await tester.tap(find.text('Read file'));
    await tester.pumpAndSettle();
    await tester.settleMarkdown();
    expect(find.byType(ToolActivityDetailsView), findsOneWidget);

    await show(tester, [
      ...initial,
      reasoning('two', 'Second heading'),
      tool('two'),
    ]);
    await tester.settleMarkdown();
    expect(call('one'), findsOneWidget);
    expect(find.byType(ToolActivityDetailsView), findsOneWidget);

    // Explicitly collapsing the promoted past step must hide its tools.
    await tester.tap(find.text('First heading'));
    await tester.pumpAndSettle();
    expect(call('one'), findsNothing);
    expect(find.byType(ToolActivityDetailsView), findsNothing);

    // Reopening restores the nested open tool state from PageStorage.
    await tester.tap(find.text('First heading'));
    await tester.pumpAndSettle();
    await tester.settleMarkdown();
    expect(call('one'), findsOneWidget);
    expect(find.byType(ToolActivityDetailsView), findsOneWidget);
  });

  testWidgets('collapseLiveThinking keeps promoted running phase reasoning quiet until tapped', (
    tester,
  ) async {
    final runtime = execution.ChatRuntime(runtimeId: 'quiet-promoted');
    runtime.beginTurn(submitting: false);
    runtime.observeReasoning('reasoning.delta', {
      'text': '## Secret first plan\n\nPrivate reasoning details.',
    });
    runtime.observeTool('tool.start', {
      'tool_id': 'slow-quiet',
      'name': 'read_file',
    });
    const quiet = ActivityDisplayOptions(collapseLiveThinking: true);
    await show(tester, runtime.observation.activityEntries, options: quiet);
    expect(find.text('Thinking'), findsOneWidget);
    expect(find.text('Secret first plan'), findsNothing);

    runtime.observeReasoning('reasoning.delta', {
      'text': '## Secret second plan\n\nMore private details.',
    });
    await show(tester, runtime.observation.activityEntries, options: quiet);
    // Promoted past phase keeps its running tool visible, but reasoning stays quiet!
    expect(call('slow-quiet'), findsOneWidget);
    expect(find.text('1 running'), findsOneWidget);
    expect(find.text('Thought'), findsOneWidget);
    expect(find.text('Secret first plan'), findsNothing);
    expect(find.text('Private reasoning details.', findRichText: true), findsNothing);

    // Tapping once explicitly reveals the authored reasoning on demand.
    await tester.tap(find.text('Thought'));
    await tester.pumpAndSettle();
    await tester.settleMarkdown();
    expect(find.text('Secret first plan'), findsWidgets);
    expect(find.text('Private reasoning details.', findRichText: true), findsOneWidget);

    // Tapping again collapses the past step cleanly.
    await tester.tap(find.text('Secret first plan').first);
    await tester.pumpAndSettle();
    expect(call('slow-quiet'), findsNothing);
  });

  testWidgets('streaming reasoning preview advances to show latest wrapped lines', (
    tester,
  ) async {
    const longReasoning = '## Deep investigation\n\n'
        'First paragraph explaining initial context across multiple wrapped lines '
        'in a narrow mobile Focus Card viewport so the first three lines fill up completely.\n\n'
        'Second paragraph adding intermediate verification notes across several more lines '
        'of text before reaching the conclusion.\n\n'
        'DISTINCTIVE_LATEST_SENTENCE_VISIBLE.';
    await show(
      tester,
      [reasoning('long', longReasoning)],
      surfaceSize: const Size(360, 844),
    );
    final tailWidget = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('live-activity-reasoning-tail')),
        matching: find.byType(Text),
      ),
    );
    expect(tailWidget.data, contains('DISTINCTIVE_LATEST_SENTENCE_VISIBLE.'));
    expect(tailWidget.data, startsWith('… '));
  });

  testWidgets('long single-paragraph reasoning without newlines advances tail and expands', (
    tester,
  ) async {
    const singleParagraph =
        'Inspecting every configuration key across the workspace in one continuous '
        'unbroken paragraph without any line breaks so the preview fills well past '
        'three wrapped lines on a phone screen before reaching SINGLE_PARAGRAPH_END.';
    await show(
      tester,
      [reasoning('single-para', singleParagraph)],
      surfaceSize: const Size(360, 844),
    );
    expect(find.text('Thinking'), findsOneWidget);
    final tailWidget = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('live-activity-reasoning-tail')),
        matching: find.byType(Text),
      ),
    );
    expect(tailWidget.data, contains('SINGLE_PARAGRAPH_END.'));
    expect(tailWidget.data, startsWith('… '));

    await open(tester);
    await tester.settleMarkdown();
    expect(find.byType(ActivityDetailsCard), findsOneWidget);
    expect(find.text(singleParagraph, findRichText: true), findsOneWidget);
  });

  testWidgets('active tool burst still folds completed tools alongside a request receipt', (
    tester,
  ) async {
    final request = ChatRequestEntry(
      HermesQuestion(
        id: 'approval/burst',
        requestId: 'req-burst',
        kind: HermesQuestionKind.approval,
        status: HermesQuestionStatus.approved,
        timestamp: DateTime(2026, 12, 27, 12),
        description: 'Approve deploy',
        command: 'deploy --dry-run',
      ),
    );
    await show(tester, [
      reasoning('r1', 'Running checks'),
      tool('t0'),
      tool('t1'),
      request,
      tool('t2'),
      tool('t3'),
      tool('t4'),
    ]);
    // 5 tools + 1 request -> 2 earliest completed tools fold, request + latest 3 tools stay visible.
    expect(find.text('+2 earlier tools completed'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is ProfileToolCall && w.call.requestId == 'req-burst',
      ),
      findsOneWidget,
    );
    expect(find.byType(ProfileToolCall), findsNWidgets(4));
    expect(call('t0'), findsNothing);
    expect(call('t1'), findsNothing);
    expect(call('t2'), findsOneWidget);
    expect(call('t3'), findsOneWidget);
    expect(call('t4'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('live-activity-tools-overflow')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileToolCall), findsNWidgets(6));
    expect(call('t0'), findsOneWidget);
    expect(call('t1'), findsOneWidget);
  });

  testWidgets(
    'settled live execution folds completed multi-delegation runs into tasks complete',
    (tester) async {
      ChatToolEntry delegated(String id) => ChatToolEntry(
        GatewayToolActivity(
          toolId: id,
          name: 'delegate_task',
          phase: GatewayToolActivityPhase.completed,
          arguments: '{"tasks":[{"goal":"Subtask $id"}]}',
          result: '{"results":[{"task_index":0,"status":"completed"}]}',
          durationSeconds: 0.8,
        ),
      );
      await show(
        tester,
        [delegated('sub-1'), delegated('sub-2')],
        running: false,
      );
      await tester.openLiveActivity();
      expect(find.text('2 tasks complete'), findsOneWidget);
      expect(find.byType(ProfileToolCall), findsNothing);
      await tester.tap(find.text('2 tasks complete'));
      await tester.pumpAndSettle();
      expect(find.byType(ProfileToolCall), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'live interim commentary matching active reasoning is deduplicated while live',
    () {
      final runtime = execution.ChatRuntime(runtimeId: 'dedup-interim');
      runtime.beginTurn(submitting: false);
      runtime.observeReasoning('reasoning.available', {
        'text': 'Starting the first of three foreground checks.',
      });
      final rows = <Map<String, dynamic>>[
        {'id': 1, 'role': 'user', 'content': 'Run checks'},
        {
          'role': 'assistant',
          'content': 'Starting the first of three foreground checks.',
          '_reply_interim': true,
          '_reply_sealed': true,
          'timestamp': 1798387140,
        },
        {
          'role': 'assistant',
          'content': 'Distinct mid-turn commentary.',
          '_reply_interim': true,
          '_reply_sealed': true,
          'timestamp': 1798387145,
        },
      ];
      final liveProjection = ChatTranscriptProjection(
        savedRows: rows,
        streamingMessage: null,
        runtime: runtime.observation,
        presentationId: (row) => row['id'] ?? row,
        liveAnswering: true,
      );
      expect(
        liveProjection.rows.map((r) => r['content']),
        ['Run checks', 'Distinct mid-turn commentary.'],
      );
      // Once settled as a final reply (_reply_interim: false), it renders normally.
      final settledRows = [
        rows.first,
        {...rows[1], '_reply_interim': false},
      ];
      final settledProjection = ChatTranscriptProjection(
        savedRows: settledRows,
        streamingMessage: null,
        runtime: runtime.observation,
        presentationId: (row) => row['id'] ?? row,
        liveAnswering: false,
      );
      expect(
        settledProjection.rows.map((r) => r['content']),
        ['Run checks', 'Starting the first of three foreground checks.'],
      );
    },
  );

  testWidgets(
    'distinct live interim commentary renders compactly without copy or footer chrome',
    (tester) async {
      final interimMessage = TranscriptMessage.fromRow({
        'role': 'assistant',
        'content': 'The first check passed. Starting the second.',
        '_reply_interim': true,
        '_reply_sealed': true,
        'timestamp': 1798387140,
      });
      expect(interimMessage.interim, isTrue);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ProfileMessage(
                message: interimMessage,
                onReadAloud: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.settleMarkdown();
      expect(
        find.text(
          'The first check passed. Starting the second.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Copy message'), findsNothing);
      expect(find.byTooltip('Read aloud'), findsNothing);
      expect(
        tester.getSize(find.byType(ProfileMessage)).height,
        lessThan(56),
      );
    },
  );

  testWidgets(
    'expanded saved Activity separates its last tool row from the reply below with a divider and gap',
    (tester) async {
      final timeline = TranscriptTimeline.project([
        {
          'id': 1,
          'role': 'tool',
          'tool_call_id': 'c1',
          'tool_name': 'read_file',
          'content': 'Done',
        },
        {'id': 2, 'role': 'assistant', 'content': 'Reply text right below.'},
      ], presentationId: (row) => row['id'] as int);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ProfileToolActivitySection(
                    section: timeline.sections.first,
                    expandedMessageId: 1,
                  ),
                  const Text('Reply text right below.'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('activity-section-bottom-divider')),
        findsOneWidget,
      );
      final toolBottom = tester.getBottomLeft(find.byType(ProfileToolCall)).dy;
      final replyTop = tester.getTopLeft(find.text('Reply text right below.')).dy;
      expect(replyTop - toolBottom, greaterThanOrEqualTo(20));
    },
  );
}
