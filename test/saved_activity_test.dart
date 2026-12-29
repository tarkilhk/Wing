import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/profile_saved_agents.dart';

import 'helpers/pump_markdown_widget.dart';
import 'support/profile_test_helpers.dart';
import 'package:wing/core/models/gateway_todo.dart';
import 'package:wing/core/models/tool_payload.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/presentation/saved_activity.dart';
import 'package:wing/core/presentation/agent_task_presentation.dart';
import 'package:wing/core/presentation/tool_call_presentation.dart';
import 'package:wing/core/widgets/profile_tool_call.dart';

TranscriptToolResult call(String name, Object output, {Object? args}) =>
    TranscriptToolResult.fromRow({
      'role': 'tool',
      'tool_name': name,
      'content': jsonEncode(output),
      'args': ?args,
    });

void main() {
  test('cold dispatch joins exact goal slots without inventing output', () {
    final saved = SavedActivity(
      [
        call('delegate_task', {
          'status': 'dispatched',
          'goals': ['Same', 'Same', 'Same'],
          'delegation_id': 'd',
          'inline_results': [
            {'task_index': 2, 'status': 'failed'},
          ],
        }),
      ],
      outcomes: const {
        ('d', 1): 'completed',
        ('d', 2): 'completed',
        ('other', 0): 'failed',
      },
    );
    expect(saved.agents.map((a) => a.status), [
      'dispatched',
      'completed',
      'failed',
    ]);
    expect(saved.agents[1].summary, isNull);
    expect(saved.agents[1].taskIndex, 1);
    expect(saved.agents[1].delegationId, 'd');
  });
  for (final example in [
    (
      name: 'stops at the first sentence',
      task: 'Review the report. Check every record.',
      heading: 'Review the report',
    ),
    (
      name: 'omits a final period',
      task: 'Review the report.',
      heading: 'Review the report',
    ),
    (
      name: 'normalizes line breaks',
      task: 'Review\n the report',
      heading: 'Review the report',
    ),
    (
      name: 'preserves periods in filenames URLs and decimal numbers',
      task:
          'Review report.md at https://example.org for 3.5 hours. Then report.',
      heading: 'Review report.md at https://example.org for 3.5 hours',
    ),
  ]) {
    test('agent heading ${example.name}', () {
      expect(agentTaskHeading(example.task), example.heading);
    });
  }
  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets('saved agent heading and exact Task ${brightness.name} $scale', (
        tester,
      ) async {
        const heading =
            'Review the release candidate and compare every supplied record against the original source';
        const task =
            '$heading.\nKeep all instructions intact. Check every record and report uncertainty.';
        final copied = installTestClipboardRecorder(tester);
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final agents = SavedActivity([
          call('delegate_task', {
            'status': 'dispatched',
            'goals': [task],
          }),
        ]).agents;
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(children: [ProfileSavedAgents(agents: agents)]),
            ),
          ),
        );
        final label = tester.widget<Text>(find.text(heading));
        expect(label.maxLines, 2);
        expect(label.overflow, TextOverflow.ellipsis);
        expect(find.text(heading).hitTestable(), findsOneWidget);
        expect(find.text(task), findsNothing);
        await tester.tap(find.text(heading));
        await tester.pumpAndSettle();
        expect(find.text(task), findsOneWidget);
        expect(find.text('Dispatched in background'), findsOneWidget);
        await tester.tap(find.byTooltip('Copy Task'));
        await tester.pump();
        expect(copied.text, task);
        expect(agents.single.goal, task);
        expect(tester.takeException(), isNull);
      });
    }
  }
  test('latest full task snapshot replaces older tasks in received order', () {
    final older = call('todo_list', {
      'revision': 1,
      'todos': [
        {'id': 'old', 'content': 'Superseded', 'status': 'pending'},
      ],
    });
    final newer = call('todo_list', {
      'revision': 2,
      'todos': [
        {'id': 'parent', 'content': 'Parent', 'status': 'in_progress'},
        {
          'id': 'child',
          'content': 'Child',
          'status': 'cancelled',
          'parent': 'parent',
        },
      ],
    });
    final saved = SavedActivity([older, newer]);
    expect(saved.todos.map((t) => t.content), ['Parent', 'Child']);
    expect(saved.todos.last.status, GatewayTodoStatus.cancelled);
    expect(saved.todos.last.parent, 'parent');
  });

  test('an empty full task snapshot clears earlier tasks', () {
    final saved = SavedActivity([
      call('todo_list', {
        'revision': 1,
        'todos': [
          {'id': 'old', 'content': 'Superseded', 'status': 'pending'},
        ],
      }),
      call('todo_list', {'revision': 2, 'todos': []}),
    ]);
    expect(saved.todos, isEmpty);
  });

  test('delegation goals use the exact task index, never result order', () {
    final saved = SavedActivity([
      call(
        'delegate_task',
        {
          'results': [
            {
              'task_index': 1,
              'status': 'failed',
              'error': 'Unavailable',
              'duration_seconds': 2.5,
            },
            {'task_index': 0, 'status': 'completed', 'summary': 'Done'},
            {'task_index': 3, 'status': 'timeout', 'duration_seconds': -1},
          ],
        },
        args: {
          'tasks': [
            {'goal': 'First'},
            {'goal': 'Second'},
          ],
        },
      ),
    ]);
    expect(saved.agents.map((a) => a.goal), [
      'Second',
      'First',
      'Delegated task',
    ]);
    expect(saved.agents.first.notice, 'Failed');
    expect(saved.agents.first.durationSeconds, 2.5);
    expect(saved.agents[1].notice, isNull);
    expect(saved.agents.last.durationSeconds, isNull);
  });

  test(
    'saved background dispatch describes a past dispatch, never live work',
    () {
      final saved = SavedActivity([
        call('delegate_task', {
          'status': 'dispatched',
          'mode': 'background',
          'goals': ['Background', 'Inline'],
          'inline_results': [
            {'task_index': 1, 'status': 'completed', 'duration_seconds': 9},
          ],
        }),
      ]);
      expect(saved.agents.map((a) => a.goal), ['Background', 'Inline']);
      expect(saved.agents.first.notice, 'Dispatched in background');
      expect(saved.agents.first.durationSeconds, isNull);
      expect(saved.agents.last.durationSeconds, 9);
    },
  );

  test(
    'child termination and schema observations stay independently qualified',
    () {
      final saved = SavedActivity([
        call(
          'delegate_task',
          {
            'results': [
              {
                'task_index': 0,
                'status': 'completed',
                'summary': 'Partial research',
                'exit_reason': 'max_iterations',
                'truncated': true,
                'schema_valid': false,
                'schema_note': 'A required field is missing',
                'schema_errors': ['Missing findings'],
              },
              {
                'task_index': 1,
                'status': 'completed',
                'summary_truncated': true,
              },
              {'task_index': 2, 'status': 'completed'},
            ],
          },
          args: {
            'tasks': [
              {'goal': 'First'},
              {'goal': 'Second'},
              {'goal': 'Third'},
            ],
          },
        ),
      ]);
      final limited = saved.agents.first;
      expect(limited.statusLabel, 'Completed');
      expect(limited.failed, isFalse);
      expect(limited.warning, isTrue);
      expect(limited.qualifications, [
        'Stopped at the iteration limit',
        'Output does not meet the requested schema',
      ]);
      expect(limited.schemaNote, 'A required field is missing');
      expect(limited.schemaErrors, ['Missing findings']);
      expect(() => limited.schemaErrors.add('Changed'), throwsUnsupportedError);
      expect(saved.agents[1].qualifications, [
        'Summary shortened by the server',
      ]);
      expect(saved.agents.last.schemaValid, isNull);
      expect(saved.agents.last.truncated, isNull);
      expect(saved.agents.last.warning, isFalse);
      expect(saved.agents.last.qualifications, isEmpty);
    },
  );

  test(
    'saved unknown status stays neutral and unavailable task is not authored',
    () {
      final result = SavedActivity([
        call(
          'delegate_task',
          {
            'results': [
              {'task_index': 3, 'status': 'pending_review'},
            ],
          },
          args: {'goal': 'Unadvertised flat input'},
        ),
      ]).agents.single;
      expect(result.goal, 'Delegated task');
      expect(result.goalSupplied, isFalse);
      expect(result.statusLabel, 'pending review');
      expect(result.terminal, isFalse);
      expect(result.warning, isFalse);
      expect(result.failed, isFalse);
    },
  );

  test('raw child receipt retains exact delivered call bytes', () {
    const raw = '{ "results": [{ "task_index": 0, "status": "completed" }] }';
    final result = SavedActivity([
      TranscriptToolResult.fromRow({
        'role': 'tool',
        'tool_name': 'delegate_task',
        'content': raw,
      }),
    ]).agents.single;
    expect(result.rawDetails, raw);
  });

  testWidgets(
    'empty completed and dispatch receipts retain task and actual state',
    (tester) async {
      final agents = SavedActivity([
        call(
          'delegate_task',
          {
            'results': [
              {'task_index': 0, 'status': 'completed'},
            ],
          },
          args: {
            'tasks': [
              {'goal': 'Inspect the report'},
            ],
          },
        ),
        call('delegate_task', {
          'status': 'dispatched',
          'goals': ['Continue in background'],
        }),
      ]).agents;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: Scaffold(
            body: ListView(children: [ProfileSavedAgents(agents: agents)]),
          ),
        ),
      );
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Dispatched in background'), findsOneWidget);
      await tester.tap(find.text('Inspect the report'));
      await tester.pumpAndSettle();
      expect(find.text('Task'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('No result supplied'), findsOneWidget);
      expect(find.byTooltip('Copy Task'), findsOneWidget);
      expect(find.byTooltip('Copy Output'), findsNothing);
      await tester.tap(find.text('Continue in background'));
      await tester.pumpAndSettle();
      expect(find.text('Task'), findsNWidgets(2));
      expect(find.text('Dispatched in background'), findsOneWidget);
      expect(find.text('No result supplied'), findsOneWidget);
      expect(find.byTooltip('Steer'), findsNothing);
      expect(find.byTooltip('Interrupt'), findsNothing);
    },
  );

  testWidgets(
    'failure explanation appears once and unavailable task has no copy',
    (tester) async {
      final agents = SavedActivity([
        call('delegate_task', {
          'results': [
            {
              'task_index': 0,
              'status': 'failed',
              'summary': 'Provider rejected the request',
              'error': 'Provider rejected the request',
            },
          ],
        }),
      ]).agents;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: ListView(children: [ProfileSavedAgents(agents: agents)]),
          ),
        ),
      );
      await tester.tap(find.text('Delegated task'));
      await tester.pumpAndSettle();
      expect(find.text('Provider rejected the request'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('Output'), findsNothing);
      expect(find.byTooltip('Copy Task'), findsNothing);
      expect(find.byTooltip('Copy Error'), findsNothing);
      expect(find.byTooltip('Copy Raw details'), findsNothing);
    },
  );

  testWidgets('qualified output copy retains exact received summary', (
    tester,
  ) async {
    const summary = '  Useful **partial** report.\n';
    final copied = installTestClipboardRecorder(tester);
    final agents = SavedActivity([
      call(
        'delegate_task',
        {
          'results': [
            {
              'task_index': 0,
              'status': 'completed',
              'summary': summary,
              'exit_reason': 'max_iterations',
              'truncated': true,
              'schema_valid': false,
              'schema_note': 'The requested structure is missing',
              'schema_errors': ['Missing evidence field'],
            },
          ],
        },
        args: {
          'tasks': [
            {'goal': 'Collect evidence'},
          ],
        },
      ),
    ]).agents;
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.light),
        home: Scaffold(
          body: ListView(children: [ProfileSavedAgents(agents: agents)]),
        ),
      ),
    );
    await tester.tap(find.text('Collect evidence'));
    await tester.pumpAndSettle();
    await tester.settleMarkdown();
    expect(find.text('Stopped at the iteration limit'), findsOneWidget);
    expect(
      find.text('Output does not meet the requested schema'),
      findsOneWidget,
    );
    expect(find.text('Missing evidence field'), findsOneWidget);
    expect(find.text('Failed'), findsNothing);
    await tester.ensureVisible(find.byTooltip('Copy Output'));
    await tester.tap(find.byTooltip('Copy Output'));
    await tester.pump();
    expect(copied.text, summary);
    expect(find.byTooltip('Copy Schema finding'), findsNothing);
    expect(find.byTooltip('Copy Output qualification'), findsNothing);
  });

  for (final state in ['completed', 'failed', 'timeout', 'interrupted']) {
    testWidgets('saved $state retains qualifications without a status footer', (
      tester,
    ) async {
      final hasError = state == 'failed' || state == 'timeout';
      final agent = SavedActivity([
        call(
          'delegate_task',
          {
            'results': [
              {
                'task_index': 0,
                'status': state,
                'summary_truncated': true,
                if (hasError) 'summary': 'Provider stopped the task',
                if (hasError) 'error': 'Provider stopped the task',
              },
            ],
          },
          args: {
            'tasks': [
              {'goal': 'Inspect the report'},
            ],
          },
        ),
      ]).agents.single;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: ListView(
              children: [
                ProfileSavedAgents(agents: [agent]),
              ],
            ),
          ),
        ),
      );
      expect(find.text(agent.statusLabel), findsOneWidget);
      await tester.tap(find.text('Inspect the report'));
      await tester.pumpAndSettle();
      expect(find.text(agent.statusLabel), findsOneWidget);
      expect(find.text('Summary shortened by the server'), findsOneWidget);
      expect(
        find.text('Provider stopped the task'),
        hasError ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('No result supplied'),
        hasError ? findsNothing : findsOneWidget,
      );
      expect(find.text('Output'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  test(
    'ordinary results and malformed payloads create no activity categories',
    () {
      final saved = SavedActivity([
        call('web_extract', {
          'results': [
            {'task_index': 0, 'status': 'completed'},
          ],
        }),
        call('search_files', {
          'todos': ['mention'],
        }),
        call('delegate_task', {
          'results': [
            {'task_index': '0', 'status': 'completed'},
          ],
        }),
        TranscriptToolResult.fromRow({'content': 'not JSON'}),
      ]);
      expect(saved.agents, isEmpty);
      expect(saved.todos, isEmpty);
    },
  );

  test(
    'saved agent correlates stock task_index and parses group, tokens, failureReason, missedSteer, and summaryFullPath without fabricating absent values',
    () {
      final saved = SavedActivity([
        call(
          'delegate_task',
          {
            'results': [
              {
                'task_index': 0,
                'status': 'failed',
                'model': 'sample-model',
                'api_calls': 3,
                'tokens': {'input': 1420, 'output': 350},
                'failure_reason': 'rate_limit',
                'missed_steer': 'Focus on line 42.',
                'summary_truncated': true,
                'summary_full_path': '/tmp/hermes/summary-0.md',
                'error': 'Provider quota exceeded.',
              },
              {
                'task_index': 1,
                'status': 'completed',
                'api_calls': -2,
                'tokens': {'input': -5, 'output': 'bad'},
                'failure_reason': '   ',
                'missed_steer': '',
                'summary_full_path': ' ',
              },
            ],
          },
          args: {
            'tasks': [
              {'goal': 'Audit logs', 'group': 'review'},
              {'goal': 'Summarize diff'},
            ],
          },
        ),
        call('delegate_task', {
          'status': 'dispatched',
          'mode': 'background',
          'goals': ['Check A', 'Check B'],
          'units': [
            {
              'delegation_id': 'd-1',
              'group': 'unit-review',
              'task_indexes': [0],
            },
          ],
          'inline_results': [
            {'task_index': 1, 'status': 'completed', 'input_tokens': 80},
          ],
        }),
      ]);
      expect(saved.agents, hasLength(4));
      final first = saved.agents[0];
      expect(first.goal, 'Audit logs');
      expect(first.status, 'failed');
      expect(first.group, 'review');
      expect(first.inputTokens, 1420);
      expect(first.outputTokens, 350);
      expect(first.failureReason, 'rate_limit');
      expect(first.missedSteer, 'Focus on line 42.');
      expect(first.summaryFullPath, '/tmp/hermes/summary-0.md');

      final second = saved.agents[1];
      expect(second.goal, 'Summarize diff');
      expect(second.status, 'completed');
      expect(second.group, isNull);
      expect(second.apiCalls, isNull);
      expect(second.inputTokens, isNull);
      expect(second.outputTokens, isNull);
      expect(second.failureReason, isNull);
      expect(second.missedSteer, isNull);
      expect(second.summaryFullPath, isNull);

      final dispatched = saved.agents[2];
      expect(dispatched.goal, 'Check A');
      expect(dispatched.status, 'dispatched');
      expect(dispatched.group, 'unit-review');
      expect(dispatched.inputTokens, isNull);

      final inline = saved.agents[3];
      expect(inline.goal, 'Check B');
      expect(inline.status, 'completed');
      expect(inline.group, isNull);
      expect(inline.inputTokens, 80);
      expect(inline.outputTokens, isNull);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'saved agent renders group, warning, metrics, missed steer and full summary path ${brightness.name} $scale',
        (tester) async {
          tester.view.physicalSize = const Size(320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final agents = SavedActivity([
            call(
              'delegate_task',
              {
                'results': [
                  {
                    'task_index': 0,
                    'status': 'failed',
                    'summary': 'Partial failure summary',
                    'error': 'Rate limited',
                    'failure_reason': 'rate_limit',
                    'missed_steer': 'Check error logs first.',
                    'summary_truncated': true,
                    'summary_full_path': '/work/logs/summary-0.md',
                    'model': 'sample-model',
                    'api_calls': 1,
                    'tokens': {'input': 1500, 'output': 420},
                  },
                ],
              },
              args: {
                'tasks': [
                  {'goal': 'Audit release artifacts', 'group': 'release-check'},
                ],
              },
            ),
          ]).agents;
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: ListView(children: [ProfileSavedAgents(agents: agents)]),
              ),
            ),
          );
          expect(find.text('Group: release-check'), findsOneWidget);
          expect(
            find.text(
              'Warning: Summary shortened by the server · Reason: rate limit',
            ),
            findsOneWidget,
          );
          expect(
            find.text('sample-model · 1 model call · 1.5k in / 420 out tokens'),
            findsOneWidget,
          );
          await tester.tap(find.text('Audit release artifacts'));
          await tester.pumpAndSettle();
          await tester.settleMarkdown();
          expect(find.text('Steering was not delivered'), findsOneWidget);
          expect(find.text('Check error logs first.'), findsOneWidget);
          expect(
            find.text('Full summary: /work/logs/summary-0.md'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  group('U19: connector failure disposition pills', () {
    test(
      'detectToolEffectDisposition classifies OUTCOME_UNKNOWN, effect_disposition unknown, and Not sent',
      () {
        expect(
          detectToolEffectDisposition({
            'effect_disposition': 'unknown',
            'error': 'Timeout after send',
          }),
          ToolEffectDisposition.outcomeUnknown,
        );
        expect(
          detectToolEffectDisposition({
            'error': {
              'code': 'OUTCOME_UNKNOWN',
              'message': 'STOPPED: outcome is unknown.',
            },
          }),
          ToolEffectDisposition.outcomeUnknown,
        );
        expect(
          detectToolEffectDisposition({
            'results': [
              {
                'name': 'connectors__gmail__send_email',
                'error': {
                  'code': 'OUTCOME_UNKNOWN',
                  'message': 'STOPPED: an earlier attempt was already sent.',
                },
              },
              {
                'name': 'connectors__slack__post_message',
                'error': {
                  'code': 'BATCH_STOPPED',
                  'message': 'Not sent: an earlier call in the batch was rejected.',
                },
              },
            ],
          }),
          ToolEffectDisposition.outcomeUnknown,
        );
        expect(
          detectToolEffectDisposition({
            'error': {
              'code': 'AUTH_REFUSED',
              'message': 'Not sent: the connector gateway refused the sign-in.',
            },
          }),
          ToolEffectDisposition.notSent,
        );
        expect(
          detectToolEffectDisposition(
            'Not sent: connector disabled for this agent.',
          ),
          ToolEffectDisposition.notSent,
        );
        expect(
          detectToolEffectDisposition({
            'results': [
              {
                'name': 'connectors__gmail__send_email',
                'error': {
                  'code': 'AUTH_REFUSED',
                  'message': 'Not sent: the connector gateway refused the sign-in.',
                },
              },
              {
                'name': 'connectors__slack__post_message',
                'error': {
                  'code': 'BATCH_STOPPED',
                  'message': 'Not sent: an earlier call in the batch was rejected.',
                },
              },
            ],
          }),
          ToolEffectDisposition.notSent,
        );
        expect(
          detectToolEffectDisposition({
            'results': [
              {
                'name': 'connectors__gmail__send_email',
                'ok': true,
                'result': {'id': 'msg-1'},
              },
              {
                'name': 'connectors__slack__post_message',
                'error': {
                  'code': 'AUTH_REFUSED',
                  'message': 'Not sent: the connector gateway refused the sign-in.',
                },
              },
            ],
          }),
          ToolEffectDisposition.partial,
        );
        expect(
          detectToolEffectDisposition({
            'results': [
              {
                'name': 'connectors__gmail__send_email',
                'ok': true,
                'result': {'id': 'msg-1'},
              },
              {
                'name': 'connectors__slack__post_message',
                'error': {
                  'code': 'OUTCOME_UNKNOWN',
                  'message': 'STOPPED: outcome is unknown.',
                },
              },
              {
                'name': 'connectors__linear__create_issue',
                'error': {
                  'code': 'BATCH_STOPPED',
                  'message': 'Not sent: an earlier call in the batch stopped.',
                },
              },
            ],
          }),
          ToolEffectDisposition.outcomeUnknown,
        );
        expect(
          detectToolEffectDisposition({
            'results': [
              {'task_index': 0, 'status': 'completed'},
              {'task_index': 1, 'status': 'failed', 'error': 'boom'},
            ],
          }),
          isNull,
        );
        expect(
          detectToolEffectDisposition({'ok': true, 'result': 'Sent'}),
          isNull,
        );
      },
    );

    for (final brightness in const [Brightness.dark]) {
      testWidgets(
        'ProfileToolCall renders Outcome unknown, Partially sent, and Not sent pills cleanly (${brightness.name}, 200% text)',
        (tester) async {
          tester.view.physicalSize = const Size(320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final unknownCall = ToolCallPresentation.saved(
            call('connectors__gmail__send_email', {
              'effect_disposition': 'unknown',
              'error': {
                'code': 'OUTCOME_UNKNOWN',
                'message':
                    'STOPPED: this call was sent, but no answer showed how it ended.',
              },
            }),
          );
          final partialCall = ToolCallPresentation.saved(
            call('tool_call', {
              'results': [
                {
                  'name': 'connectors__gmail__send_email',
                  'ok': true,
                  'result': {'id': 'msg-1'},
                },
                {
                  'name': 'connectors__slack__post_message',
                  'error': {
                    'code': 'AUTH_REFUSED',
                    'message':
                        'Not sent: the connector gateway refused the sign-in.',
                  },
                },
              ],
            }),
          );
          final notSentCall = ToolCallPresentation.saved(
            call('connectors__slack__post_message', {
              'error': {
                'code': 'AUTH_REFUSED',
                'message':
                    'Not sent: the connector gateway refused the sign-in.',
              },
            }),
          );
          expect(unknownCall.outcome, ToolCallOutcome.warning);
          expect(unknownCall.dispositionLabel, 'Outcome unknown');
          expect(partialCall.outcome, ToolCallOutcome.warning);
          expect(partialCall.dispositionLabel, 'Partially sent');
          expect(partialCall.dispositionLabel, isNot('Not sent'));
          expect(notSentCall.outcome, ToolCallOutcome.error);
          expect(notSentCall.dispositionLabel, 'Not sent');

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: Scaffold(
                body: ListView(
                  children: [
                    ProfileToolCall(call: unknownCall),
                    ProfileToolCall(call: partialCall),
                    ProfileToolCall(call: notSentCall),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Outcome unknown'), findsOneWidget);
          expect(find.text('Partially sent'), findsOneWidget);
          expect(find.text('Not sent'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
