import 'package:wing/core/models/gateway_approval.dart';
import 'package:wing/core/models/gateway_clarify.dart';
import 'package:wing/core/models/hermes_question.dart';
import 'package:wing/core/models/chat_runtime.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/chat_runtime.dart';
import 'package:wing/core/services/connection_access.dart';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';

import 'profile_workspace_controller_test.dart' show Host;

Map<String, dynamic> approval(String id, {String? serverId}) => {
  'request_id': id,
  'server_request_id': ?serverId,
  'command': 'echo $id',
  'choices': ['once', 'deny'],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Host host;
  late ProfileWorkspaceController controller;
  late AppPreferences appPreferences;
  late ProfileChat chat;
  late List<ProfileNotification> alerts;
  late List<ProfileInputNotification> inputSnapshots;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    host = Host();
    alerts = [];
    inputSnapshots = [];
    final preferences = await SharedPreferences.getInstance();
    appPreferences = AppPreferences(preferences);
    controller = ProfileWorkspaceController(
      connectionIdentity: 'host',
      access: ConnectionAccess(
        connection: SavedConnection(
          id: 'host',
          label: 'Home',
          host: 'localhost',
          port: 1,
          apiKey: '',
        ),
        dashboardOAuth: null,
      ),
      preferences: preferences,
      appPreferences: appPreferences,
      gatewayFactory: host.gateway,
      onAttention: (notification) async => alerts.add(notification),
      onNotificationInputs: (snapshot) async => inputSnapshots.add(snapshot),
    );
    await controller.initialize();
    chat = await controller.createChat(canDispatch: () => true);
  });
  tearDown(() {
    controller.dispose();
    appPreferences.dispose();
  });

  test(
    'typed server request retains subject, scopes, lifetime and exact denial reason',
    () async {
      final raw = {
        'request_id': 'folder',
        'server_request_id': 'srq-folder',
        'kind': 'access',
        'path': ' /srv/private  folder ',
        'access': 'read',
        'risk': 'Private files',
        'choices': ['once', 'always', 'deny'],
      };
      host.event('a', 'approval', raw);
      final issued = chat.runtime.approval!;
      expect(issued.request.path, raw['path']);
      host.event('a', 'message.complete', {'text': 'Turn finished'});
      expect(chat.runtime.approval?.requestId, 'folder');
      final gate = Completer<void>();
      host.onClarifyResponse = () => gate.future;
      final sending = controller.approve(
        chat,
        'deny',
        requestId: 'folder',
        correlation: issued.correlation,
        reason: '  Keep these files private  ',
      );
      expect(chat.runtime.approvalResponding, isTrue);
      gate.complete();
      await sending;
      final sent = host.calls.lastWhere((c) => c.$2 == 'request.answer').$3;
      expect(sent['id'], 'srq-folder');
      expect(sent['result'], {
        'choice': 'deny',
        'reason': 'Keep these files private',
      });
      expect(chat.runtime.approval, isNull);
    },
  );

  test(
    'typed server request retires with its authoritative open-request snapshot',
    () {
      final raw = {
        'request_id': 'site',
        'server_request_id': 'srq-site',
        'kind': 'network',
        'host': 'example.org',
        'choices': ['once', 'deny'],
      };
      host.event('a', 'approval', raw);
      host.event('a', 'message.complete', {'text': 'Finished'});
      expect(chat.runtime.approval?.requestId, 'site');
      host.event('a', 'session.info', {
        'open_requests': [
          {
            'id': 'srq-site',
            'method': 'approval',
            'params': {...raw, 'session_id': chat.runtime.runtimeId},
          },
        ],
      });
      expect(chat.runtime.approval?.request.host, 'example.org');
      host.event('a', 'session.info', {'open_requests': []});
      expect(chat.runtime.approval, isNull);
    },
  );

  test(
    'same ID changed exact target invalidates captured notification grant',
    () async {
      final raw = {
        'request_id': 'site',
        'server_request_id': 'srq-site',
        'kind': 'network',
        'host': 'example.org',
        'choices': ['once', 'deny'],
      };
      host.event('a', 'approval', raw);
      final original = chat.runtime.approval!;
      host.event('a', 'approval', {...raw, 'host': ' example.org'});
      await expectLater(
        controller.approveNotification(
          chat,
          'once',
          requestId: 'site',
          command: '',
          correlation: original.correlation,
        ),
        throwsStateError,
      );
      expect(host.calls.where((c) => c.$2 == 'request.answer'), isEmpty);
      expect(chat.runtime.approval?.request.host, ' example.org');
    },
  );

  test(
    'replayed missing subject cannot inherit an earlier grant target',
    () async {
      host.event('a', 'approval', {
        'request_id': 'site',
        'server_request_id': 'srq-site',
        'kind': 'network',
        'host': 'example.org',
        'choices': ['once', 'deny'],
      });
      host.event('a', 'approval', {
        'request_id': 'site',
        'server_request_id': 'srq-site',
        'kind': 'network',
        'choices': ['once', 'deny'],
      });
      expect(chat.runtime.approval!.request.valid, isFalse);
      await expectLater(
        controller.approve(chat, 'once', requestId: 'site'),
        throwsArgumentError,
      );
      expect(host.calls.where((c) => c.$2 == 'request.answer'), isEmpty);
    },
  );

  test(
    'unconfirmed feedback stays with its request when the FIFO advances',
    () async {
      host.pendingApprovals = [approval('one'), approval('two')];
      host.event('a', 'approval', approval('one'));
      host.event('a', 'approval', approval('two'));
      host.approvalFails = true;
      await expectLater(
        controller.approve(chat, 'once', requestId: 'one'),
        throwsA(isA<TimeoutException>()),
      );
      host.event('a', 'approval', approval('one'));
      await Future<void>.delayed(Duration.zero);
      expect(inputSnapshots.last.inputs.first.error, contains('not confirmed'));
      host.pendingApprovals = [approval('two')];
      host.notificationActiveSessions = [
        {'id': chat.runtime.runtimeId, 'session_key': chat.key.sessionId},
      ];
      host.notificationReplay = {'open_requests': [], 'latest_seq': 1};
      // A lost reply retires canonical authority until a fresh resume arrives.
      expect(inputSnapshots.last.inputs, hasLength(2));
      await controller.reconnect(chat.key.workspace);
      await controller.reconcileNotificationRequests({chat.key});
      await Future<void>.delayed(Duration.zero);
      expect(inputSnapshots.last.inputs, hasLength(1));
      expect(inputSnapshots.last.inputs.single.focus.id, 'two');
      expect(inputSnapshots.last.inputs.single.error, isNull);
      expect(
        host.calls.where((call) => call.$2 == 'approval.respond'),
        hasLength(1),
      );
      expect(
        host.calls.where((call) => call.$2 == 'session.resume'),
        isNotEmpty,
      );
    },
  );

  test('expired request.answer is not successful approval', () async {
    host.event('a', 'approval', approval('one', serverId: 'srq-one'));
    host.clarifyResult = {'status': 'expired'};
    await expectLater(
      controller.approve(chat, 'once', requestId: 'one'),
      throwsStateError,
    );
    expect(chat.runtime.approval?.requestId, 'one');
    expect(chat.runtime.decisionError, contains('not confirmed'));
  });

  test(
    'duplicate live delivery updates metadata without re-alerting or reordering',
    () {
      host.event('a', 'approval', approval('one', serverId: 'srq-one'));
      host.event('a', 'approval', approval('two', serverId: 'srq-two'));
      host.event('a', 'approval', approval('one', serverId: 'srq-replay'));
      expect(chat.runtime.approvals, hasLength(2));
      expect(chat.runtime.approval?.serverRequestId, 'srq-replay');
      expect(
        (chat.runtime.approvalPosition, chat.runtime.approvalTotal),
        (1, 2),
      );
      expect(alerts, hasLength(2));
    },
  );

  test(
    'approval arriving during a response survives and keeps input status',
    () async {
      host.event('a', 'approval', approval('one'));
      host.approvalDelay = Completer<void>();
      final response = controller.approve(
        chat,
        'once',
        requestId: chat.runtime.approval!.requestId,
      );
      host.event('a', 'approval', approval('two'));
      await expectLater(
        controller.approve(
          chat,
          'once',
          requestId: chat.runtime.approval!.requestId,
        ),
        throwsStateError,
      );
      host.approvalDelay!.complete();
      await response;
      expect(chat.runtime.approval?.requestId, 'two');
      expect(
        (chat.runtime.approvalPosition, chat.runtime.approvalTotal),
        (2, 2),
      );
      expect(chat.runtime.needsInput, isTrue);
      expect(chat.runtime.approvalResponding, isFalse);
    },
  );

  test('cancellation removes only its matching server request', () {
    host.event('a', 'approval', approval('one', serverId: 'srq-one'));
    host.event('a', 'approval', approval('two', serverId: 'srq-two'));
    host.event('a', 'request.cancel', {
      'id': 'unrelated',
      'method': 'approval',
    });
    expect(chat.runtime.approvals, hasLength(2));
    host.event('a', 'request.cancel', {'id': 'srq-one', 'method': 'approval'});
    expect(chat.runtime.approval?.requestId, 'two');
    expect(chat.runtime.needsInput, isTrue);
    host.event('a', 'request.cancel', {
      'id': 'srq-two',
      'method': 'approval',
      'reason': 'timeout',
    });
    expect(chat.runtime.approval, isNull);
    expect(chat.runtime.execution, ChatExecution.idle);
    expect(
      chat.reading.questionHistory!.question('approval/two')!.status,
      HermesQuestionStatus.expired,
    );
    expect(chat.runtime.error, isNull);
  });

  test(
    'resume restores every pending approval and preserves live reply ownership',
    () async {
      host.pendingApprovals = [approval('one'), approval('two')];
      host.approvalOpenRequests = [
        {
          'method': 'approval',
          'id': 'srq-one',
          'params': {...approval('one'), 'session_id': chat.runtime.runtimeId},
        },
      ];
      await controller.openSession(chat.key);
      await Future<void>.delayed(Duration.zero);
      expect(chat.runtime.approvals, hasLength(2));
      expect(chat.runtime.approval?.serverRequestId, 'srq-one');
      expect(chat.runtime.approvalTotal, 2);
      expect(alerts, isEmpty);
      // The next authoritative read must not clobber the live request metadata.
      await controller.openSession(chat.key);
      await Future<void>.delayed(Duration.zero);
      expect(chat.runtime.approval?.serverRequestId, 'srq-one');
      expect(alerts, isEmpty);
    },
  );

  test(
    'response reads pending queue to recover an approval whose delivery was missed',
    () async {
      host.pendingApprovals = [approval('one'), approval('two')];
      host.event('a', 'approval', approval('one'));
      await controller.approve(
        chat,
        'once',
        requestId: chat.runtime.approval!.requestId,
      );
      expect(chat.runtime.approval?.requestId, 'two');
      expect(chat.runtime.needsInput, isTrue);
      await controller.approve(
        chat,
        'deny',
        requestId: chat.runtime.approval!.requestId,
      );
      expect(chat.runtime.approval, isNull);
      expect(chat.runtime.execution, ChatExecution.idle);
    },
  );

  test('stale pending read cannot erase a newer live approval', () async {
    host.pendingApprovals = [];
    host.pendingApprovalDelay = Completer<void>();
    host.event('a', 'approval', approval('one'));
    final response = controller.approve(
      chat,
      'once',
      requestId: chat.runtime.approval!.requestId,
    );
    await Future<void>.delayed(Duration.zero);
    host.pendingApprovals = [approval('two')];
    host.event('a', 'approval', approval('two'));
    host.pendingApprovalDelay!.complete();
    await response;
    expect(chat.runtime.approval?.requestId, 'two');
    expect(chat.runtime.needsInput, isTrue);
  });

  test('a failed response retains the whole queue for retry', () async {
    host.event('a', 'approval', approval('one'));
    host.event('a', 'approval', approval('two'));
    host.approvalFails = true;
    await expectLater(
      controller.approve(
        chat,
        'once',
        requestId: chat.runtime.approval!.requestId,
      ),
      throwsException,
    );
    expect(chat.runtime.approvals.map((r) => r.requestId), ['one', 'two']);
    expect(chat.runtime.approvalResponding, isFalse);
  });

  test('a stale button cannot approve the next command', () async {
    host.event('a', 'approval', approval('one', serverId: 'srq-one'));
    host.event('a', 'approval', approval('two'));
    host.event('a', 'request.cancel', {'id': 'srq-one', 'method': 'approval'});
    await expectLater(
      controller.approve(chat, 'once', requestId: 'one'),
      throwsStateError,
    );
    expect(chat.runtime.approval?.requestId, 'two');
    expect(host.calls.where((c) => c.$2 == 'approval.respond'), isEmpty);
  });

  test('a newer turn result cannot erase unresolved approvals', () async {
    host.event('a', 'approval', approval('one'));
    host.event('a', 'approval', approval('two'));
    host.event('a', 'message.complete', {'text': 'Done'});
    await Future<void>.delayed(Duration.zero);
    expect(chat.runtime.approvals, hasLength(2));
    expect(chat.runtime.approvalTotal, 2);
  });
  test(
    'completed approval attention and resolution preserve terminal execution',
    () async {
      host.event('a', 'message.start');
      host.event('a', 'message.complete', {'text': 'Finished'});
      expect(chat.runtime.execution, ChatExecution.completed);
      final source = approval('completed-request');
      final choices = <String>['once', 'deny'];
      source['choices'] = choices;
      host.event('a', 'approval', source);
      final retained = chat.runtime.approval!;
      source['command'] = 'Caller rewrite';
      choices.clear();
      expect(retained.request.command, 'echo completed-request');
      expect(retained.request.choices.map((choice) => choice.wireValue), [
        'once',
        'deny',
      ]);
      expect(() => retained.request.choices.clear(), throwsUnsupportedError);
      expect(chat.listObservation.needsInput, isTrue);
      expect(chat.runtime.execution, ChatExecution.completed);
      await controller.approve(chat, 'once', requestId: retained.requestId);
      expect(chat.runtime.approval, isNull);
      expect(chat.runtime.execution, ChatExecution.completed);
      expect(chat.runtime.blocksTurnAdmission, isFalse);
      expect(host.calls.where((call) => call.$2 == 'prompt.submit'), isEmpty);
    },
  );

  test(
    'already resolved closes the prompt without claiming this decision',
    () async {
      host.event('a', 'approval', approval('one'));
      host.approvalAlreadyResolved = true;
      await controller.approve(chat, 'once', requestId: 'one');
      expect(chat.runtime.approval, isNull);
      expect(chat.runtime.decisionError, isNull);
      expect(
        chat.reading.questionHistory!.question('native/0/approval/one')!.status,
        HermesQuestionStatus.closed,
      );
    },
  );

  test(
    'reconciliation clears a desktop decision with a corroborated runtime',
    () async {
      host.pendingApprovals = [approval('one')];
      host.event('a', 'approval', approval('one'));
      await Future<void>.delayed(Duration.zero);
      host.pendingApprovals = [];
      host.notificationActiveSessions = [
        {
          'id': chat.runtime.runtimeId,
          'session_key': chat.key.sessionId,
          'status': 'working',
          'profile': 'a',
        },
      ];
      host.notificationReplay = {
        'open_requests': [],
        'events': [],
        'latest_seq': 1,
      };
      await controller.reconcileNotificationRequests({chat.key});
      expect(chat.runtime.approval, isNull);
    },
  );

  test(
    'unknown runtime emptiness cannot clear an outstanding request',
    () async {
      host.event('a', 'approval', approval('one'));
      host.notificationActiveSessions = [];
      host.notificationReplay = {'open_requests': []};
      host.calls.clear();
      await controller.reconcileNotificationRequests({chat.key});
      expect(chat.runtime.approval?.requestId, 'one');
      expect(
        host.calls.where((call) => call.$2 == 'session.events.since'),
        isEmpty,
      );
    },
  );

  group('U01/U12/U07/U24c ChatRuntime contracts', () {
    test(
      'canonical approval preserves approval_kind, jobs, edit, why, pattern_key, runs_on, boundary, effect, and rule_proposal',
      () {
        final runtime = ChatRuntime(runtimeId: 'sess-1');
        addTearDown(runtime.dispose);

        final admitted = runtime.receiveNativePrompt({
          'kind': 'approval',
          'approval_kind': 'schedule',
          'prompt_id': 'sched-1',
          'execution_generation': 3,
          'command': '<schedule>',
          'description': 'Send Friday summary',
          'pattern_key': 'cron_create',
          'why': 'Proactive routine consent',
          'runs_on': 'docker',
          'boundary': {
            'host': 'tool_host',
            'availability': 'verified',
            'mounts': {'scope': 'host', 'source': 'verified'},
            'network': {'policy': 'on', 'source': 'configured'},
          },
          'effect': {
            'action': 'send',
            'recipients': ['team@example.org'],
            'account': 'bot@example.org',
            'reversible': false,
            'unreadable': ['attachments'],
          },
          'rule_proposal': {
            'kind': 'command_patterns',
            'scope': 'profile',
            'pattern_keys': ['cron_create'],
          },
          'jobs': [
            {
              'index': 1,
              'name': 'Friday summary',
              'summary': 'Fridays at 17:00',
              'schedule': '0 17 * * 5',
            },
            {
              'index': 2,
              'name': 'Monday check',
              'summary': 'Mondays at 09:00',
            },
          ],
          'edit': {'schedule': '0 17 * * 5'},
          'choices': ['once', 'session', 'always', 'deny'],
        });

        expect(admitted, isTrue);
        final approval = runtime.observation.approval!;
        expect(approval.request.kind, GatewayApprovalKind.schedule);
        expect(approval.request.jobs, hasLength(2));
        expect(approval.request.jobs[0].schedule, '0 17 * * 5');
        expect(approval.request.edit, {'schedule': '0 17 * * 5'});
        expect(approval.request.why, 'Proactive routine consent');
        expect(approval.request.patternKey, 'cron_create');
        expect(approval.request.runsOn, 'docker');
        expect(approval.request.boundary?.availability, 'verified');
        expect(approval.request.effect?.recipients, ['team@example.org']);
        expect(approval.request.ruleProposal?.patternKeys, ['cron_create']);

        expect(approval.request.answer('once', include: [2, 1]), {
          'choice': 'once',
          'include': [1, 2],
        });
        expect(
          () => approval.request.answer('once', include: const []),
          throwsArgumentError,
        );
        expect(approval.request.answer('deny', include: [1]), {
          'choice': 'deny',
        });

        // Replay with missing metadata must not inherit stale fields.
        runtime.receiveApproval({
          'request_id': 'sched-1',
          'kind': 'command',
          'command': 'echo clean',
          'choices': ['once', 'deny'],
        });
        final replayed = runtime.observation.approval!;
        expect(replayed.request.kind, GatewayApprovalKind.command);
        expect(replayed.request.jobs, isEmpty);
        expect(replayed.request.runsOn, isNull);
        expect(replayed.request.boundary, isNull);
        expect(replayed.request.effect, isNull);
        expect(replayed.request.ruleProposal, isNull);
      },
    );

    test('guard comparison survives only the same request and generation', () {
      final runtime = ChatRuntime(runtimeId: 'guard');
      addTearDown(runtime.dispose);
      expect(
        runtime.receiveNativePrompt({
          'kind': 'approval',
          'prompt_id': 'write',
          'execution_generation': 4,
          'command': 'write report',
          'choices': ['once', 'deny'],
          'file_diff': {'path': 'report', 'diff': '+masked', 'partial': true},
        }),
        isTrue,
      );
      for (final generation in [4, 5]) {
        expect(
          runtime.reconcileNativeApprovals(runtime.captureApprovalRead(), [
            {
              'request_id': 'write',
              'command': 'write report',
              'choices': ['once', 'deny'],
            },
          ], generation),
          isTrue,
        );
        final diff = runtime.observation.approval!.request.fileDiff;
        expect(diff?.diff, generation == 4 ? '+masked' : null);
      }
    });

    test(
      'reconcileNativeApprovals preserves schedule_edit kind from approval.pending',
      () {
        final runtime = ChatRuntime(runtimeId: 'sess-pending');
        addTearDown(runtime.dispose);

        final ok = runtime.reconcileNativeApprovals(
          runtime.captureApprovalRead(),
          [
            {
              'request_id': 'edit-1',
              'kind': 'schedule_edit',
              'description': 'Change cron to 08:00',
              'choices': ['once', 'deny'],
            },
          ],
          2,
        );
        expect(ok, isTrue);
        expect(
          runtime.observation.approval!.request.kind,
          GatewayApprovalKind.scheduleEdit,
        );
      },
    );

    test('guard comparison survives only the same request and generation', () {
      final runtime = ChatRuntime(runtimeId: 'guard');
      addTearDown(runtime.dispose);
      expect(
        runtime.receiveNativePrompt({
          'kind': 'approval',
          'prompt_id': 'write',
          'execution_generation': 4,
          'command': 'write report',
          'choices': ['once', 'deny'],
          'file_diff': {'path': 'report', 'diff': '+masked', 'partial': true},
        }),
        isTrue,
      );
      for (final generation in [4, 5]) {
        expect(
          runtime.reconcileNativeApprovals(runtime.captureApprovalRead(), [
            {
              'request_id': 'write',
              'command': 'write report',
              'choices': ['once', 'deny'],
            },
          ], generation),
          isTrue,
        );
        final diff = runtime.observation.approval!.request.fileDiff;
        expect(diff?.diff, generation == 4 ? '+masked' : null);
      }
    });

    test(
      'reconcileNativeApprovals preserves previously observed security context for same request and generation while updating membership and choices',
      () {
        final runtime = ChatRuntime(runtimeId: 'sess-h9');
        addTearDown(runtime.dispose);

        expect(
          runtime.receiveNativePrompt({
            'kind': 'approval',
            'prompt_id': 'req-1',
            'execution_generation': 4,
            'command': 'rm -rf /tmp/one',
            'description': 'Remove temp one',
            'runs_on': 'docker',
            'why': 'First dangerous cleanup',
            'choices': ['once', 'session', 'always', 'deny'],
          }),
          isTrue,
        );
        expect(
          runtime.receiveNativePrompt({
            'kind': 'approval',
            'approval_kind': 'schedule',
            'prompt_id': 'req-2',
            'execution_generation': 4,
            'command': 'send-report',
            'description': 'Send weekly summary',
            'pattern_key': 'send_report',
            'why': 'Sends external email to team',
            'runs_on': 'modal',
            'boundary': {
              'host': 'tool_host',
              'availability': 'verified',
              'mounts': {'scope': 'workspace', 'source': 'verified'},
              'network': {'policy': 'on', 'source': 'configured'},
            },
            'effect': {
              'action': 'send',
              'recipients': ['alice@example.org'],
              'account': 'bot@example.org',
              'reversible': false,
              'unreadable': ['attachments'],
            },
            'jobs': [
              {
                'index': 1,
                'name': 'Weekly summary',
                'summary': 'Fridays at 17:00',
                'schedule': '0 17 * * 5',
              },
            ],
            'edit': {'schedule': '0 17 * * 5'},
            'rule_proposal': {
              'kind': 'command_patterns',
              'scope': 'profile',
              'pattern_keys': ['send_report'],
            },
            'choices': ['once', 'session', 'always', 'deny'],
          }),
          isTrue,
        );
        expect(runtime.observation.approvals, hasLength(2));

        // Resolve req-1 and reconcile with a sparse approval.pending snapshot
        // containing only req-2 (omitting rich disclosure fields, narrowing choices).
        final answer = runtime.beginApprovalAnswer('req-1', 'once');
        runtime.finishApprovalAnswer(answer, 'req-1', accepted: true);
        final reconciled = runtime.reconcileNativeApprovals(
          runtime.captureApprovalRead(),
          [
            {
              'request_id': 'req-2',
              'command': 'send-report',
              'description': 'Send weekly summary',
              'choices': ['once', 'deny'],
            },
          ],
          4,
        );
        expect(reconciled, isTrue);
        expect(runtime.observation.approvals, hasLength(1));
        final surviving = runtime.observation.approval!;
        expect(surviving.requestId, 'req-2');
        expect(surviving.request.choices, [
          GatewayApprovalChoice.once,
          GatewayApprovalChoice.deny,
        ]);
        expect(surviving.request.kind, GatewayApprovalKind.schedule);
        expect(surviving.request.runsOn, 'modal');
        expect(surviving.request.boundary?.host, 'tool_host');
        expect(surviving.request.boundary?.availability, 'verified');
        expect(surviving.request.effect?.action, 'send');
        expect(surviving.request.effect?.recipients, ['alice@example.org']);
        expect(surviving.request.why, 'Sends external email to team');
        expect(surviving.request.patternKey, 'send_report');
        expect(surviving.request.edit, {'schedule': '0 17 * * 5'});
        expect(surviving.request.jobs, hasLength(1));
        expect(surviving.request.jobs.single.name, 'Weekly summary');
        expect(surviving.request.ruleProposal?.patternKeys, ['send_report']);

        // A sparse snapshot in a newer execution_generation must NOT inherit
        // disclosure fields from the retired generation.
        expect(
          runtime.reconcileNativeApprovals(
            runtime.captureApprovalRead(),
            [
              {
                'request_id': 'req-2',
                'command': 'echo fresh',
                'description': 'Fresh generation command',
                'choices': ['once', 'deny'],
              },
            ],
            5,
          ),
          isTrue,
        );
        final nextGen = runtime.observation.approval!;
        expect(nextGen.nativeGeneration, 5);
        expect(nextGen.request.kind, GatewayApprovalKind.command);
        expect(nextGen.request.runsOn, isNull);
        expect(nextGen.request.boundary, isNull);
        expect(nextGen.request.effect, isNull);
        expect(nextGen.request.why, isNull);
        expect(nextGen.request.edit, isNull);
        expect(nextGen.request.jobs, isEmpty);
        expect(nextGen.request.patternKey, isNull);
        expect(nextGen.request.ruleProposal, isNull);
      },
    );

    test(
      'timeout cancel retains bounded ExpiredApprovalRule across turn settlement and clears on dismiss, runtime replacement, or TTL expiry',
      () {
        var now = DateTime.utc(2026, 12, 24, 12, 0, 0);
        final runtime = ChatRuntime(
          runtimeId: 'sess-expired',
          now: () => now,
        );
        addTearDown(runtime.dispose);

        runtime.receiveApproval({
          'request_id': 'cmd-1',
          'server_request_id': 'srq-1',
          'command': 'rm -rf tmp',
          'description': 'Clean temp dir',
          'rule_proposal': {
            'kind': 'command_patterns',
            'scope': 'profile',
            'pattern_keys': ['rm_rf'],
          },
          'choices': ['once', 'always', 'deny'],
        });
        runtime.cancelRequest({
          'id': 'srq-1',
          'method': 'approval',
          'reason': 'timeout',
        });
        expect(runtime.observation.approval, isNull);
        expect(runtime.observation.expiredApprovalRule?.requestId, 'cmd-1');
        expect(
          runtime.observation.expiredApprovalRule?.proposal.patternKeys,
          ['rm_rf'],
        );

        // Surviving turn settlement (completeTurn, failTurn, and beginTurn).
        runtime.completeTurn(failed: false, cancelled: false, error: null);
        expect(runtime.observation.expiredApprovalRule?.requestId, 'cmd-1');
        runtime.failTurn('Turn timed out');
        expect(runtime.observation.expiredApprovalRule?.requestId, 'cmd-1');
        runtime.beginTurn(submitting: false);
        expect(runtime.observation.expiredApprovalRule?.requestId, 'cmd-1');

        // Explicit dismiss (also used after saving) removes it.
        runtime.dismissExpiredApprovalRule('cmd-1');
        expect(runtime.observation.expiredApprovalRule, isNull);

        // Non-timeout cancel does not retain an expired rule.
        runtime.receiveApproval({
          'request_id': 'cmd-2',
          'server_request_id': 'srq-2',
          'command': 'rm -rf tmp',
          'rule_proposal': {
            'kind': 'command_patterns',
            'scope': 'profile',
            'pattern_keys': ['rm_rf'],
          },
          'choices': ['once', 'always', 'deny'],
        });
        runtime.cancelRequest({
          'id': 'srq-2',
          'method': 'approval',
          'reason': 'cancelled',
        });
        expect(runtime.observation.expiredApprovalRule, isNull);

        // Bounded retention (8 max) survives turn settlement.
        for (var i = 1; i <= 10; i++) {
          runtime.receiveApproval({
            'request_id': 'cmd-$i',
            'server_request_id': 'srq-$i',
            'command': 'cmd $i',
            'rule_proposal': {
              'kind': 'command_patterns',
              'scope': 'profile',
              'pattern_keys': ['k$i'],
            },
            'choices': ['once', 'always', 'deny'],
          });
          runtime.cancelRequest({
            'id': 'srq-$i',
            'method': 'approval',
            'reason': 'timeout',
          });
        }
        expect(runtime.observation.expiredApprovalRules, hasLength(8));
        expect(
          runtime.observation.expiredApprovalRules.first.requestId,
          'cmd-3',
        );
        expect(runtime.observation.expiredApprovalRule?.requestId, 'cmd-10');

        runtime.completeTurn(failed: false, cancelled: false, error: null);
        expect(runtime.observation.expiredApprovalRules, hasLength(8));
        runtime.failTurn('Later failure');
        expect(runtime.observation.expiredApprovalRules, hasLength(8));

        // 30-minute TTL retires stale proposals automatically.
        now = now.add(const Duration(minutes: 31));
        expect(runtime.observation.expiredApprovalRules, isEmpty);

        // Runtime replacement (session retirement) clears fresh proposals.
        runtime.receiveApproval({
          'request_id': 'cmd-retire',
          'server_request_id': 'srq-retire',
          'command': 'git push',
          'rule_proposal': {
            'kind': 'command_patterns',
            'scope': 'profile',
            'pattern_keys': ['git_push'],
          },
          'choices': ['once', 'always', 'deny'],
        });
        runtime.cancelRequest({
          'id': 'srq-retire',
          'method': 'approval',
          'reason': 'timeout',
        });
        expect(runtime.observation.expiredApprovalRule?.requestId, 'cmd-retire');
        runtime.replaceRuntime('sess-next');
        expect(runtime.observation.expiredApprovalRules, isEmpty);
      },
    );

    test(
      'restored clarify prompts from earlier generations are admitted and settled cleanly while restored approvals are rejected',
      () {
        final runtime = ChatRuntime(runtimeId: 'sess-restored');
        addTearDown(runtime.dispose);

        // Advance native generation to 5.
        runtime.reconcileNativePrompts(const [], 5);

        // Restored approval from older generation MUST be rejected.
        expect(
          runtime.receiveNativePrompt({
            'kind': 'approval',
            'prompt_id': 'old-approval',
            'execution_generation': 2,
            'restored': true,
            'command': 'rm -rf /',
            'choices': ['once', 'deny'],
          }),
          isFalse,
        );
        expect(runtime.observation.approval, isNull);

        // Restored clarify from older generation MUST be admitted.
        expect(
          runtime.receiveNativePrompt({
            'kind': 'clarify',
            'prompt_id': 'clarify-old',
            'execution_generation': 2,
            'restored': true,
            'question': 'Continue deploy?',
            'choices': ['Yes', 'No'],
            'remaining_s': 180,
            'timeout_s': 300,
            'created_at': 1000.0,
            'deadline_at': 1300.0,
          }),
          isTrue,
        );
        final questions = runtime.observation.questions!;
        expect(questions.nativeGeneration, 2);
        expect(questions.pending!.restored, isTrue);
        expect(questions.pending!.remainingS, 180.0);
        expect(questions.pending!.timeoutS, 300);
        expect(questions.pending!.createdAt, 1000.0);
        expect(questions.pending!.deadlineAt, 1300.0);
        expect(questions.pending!.receivedAt, isNotNull);

        // Settle clears it cleanly by its own generation.
        runtime.settleNativePrompt('clarify', 'clarify-old', 2);
        expect(runtime.observation.questions, isNull);
      },
    );

    test(
      'GatewayClarifyRequest counts down monotonically from remaining_s without clock skew',
      () {
        const start = Duration(seconds: 500);
        final request = GatewayClarifyRequest.fromEventData({
          'request_id': 'c-timer',
          'question': 'Pick one',
          'remaining_s': 120.0,
          'deadline_at': 100.0, // deliberately skewed epoch
          'restored': true,
        }, receivedAt: start)!;

        expect(
          request.remainingDuration(now: start),
          const Duration(seconds: 120),
        );
        expect(
          request.remainingDuration(now: start + const Duration(seconds: 45)),
          const Duration(seconds: 75),
        );
        expect(
          request.remainingDuration(now: start + const Duration(seconds: 150)),
          Duration.zero,
        );
      },
    );

    test(
      'non-compression status.update stores diagnosticStatus and clears on delta, tool, or turn end',
      () {
        final runtime = ChatRuntime(runtimeId: 'sess-diag');
        addTearDown(runtime.dispose);

        runtime.beginTurn(submitting: false);
        runtime.observeEvent('status.update', {
          'kind': 'status',
          'text': 'Waiting for network — retrying…',
        });
        expect(runtime.observation.compacting, isFalse);
        expect(
          runtime.observation.diagnosticStatus,
          'Waiting for network — retrying…',
        );

        runtime.observeEvent('message.delta', {'content': 'Back online'});
        expect(runtime.observation.diagnosticStatus, isNull);

        runtime.observeEvent('status.update', {
          'kind': 'process',
          'text': 'Resuming interrupted turn…',
        });
        expect(
          runtime.observation.diagnosticStatus,
          'Resuming interrupted turn…',
        );

        runtime.completeTurn(failed: false, cancelled: false, error: null);
        expect(runtime.observation.diagnosticStatus, isNull);
      },
    );
  });
}
