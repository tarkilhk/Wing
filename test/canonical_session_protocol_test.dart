import 'dart:async';
import 'dart:convert';

import 'support/wing_client_identity_fixture.dart';
import 'package:wing/core/models/canonical_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/session_control.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/canonical_session_protocol.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_diagnostics.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/services/provider_recovery.dart';
import 'package:wing/core/services/ws_client.dart';

Map<String, dynamic> snapshot({
  String id = 'chat',
  String epoch = 'epoch',
  int sequence = 10,
  int revision = 4,
  int generation = 2,
  List<Map<String, dynamic>> pending = const [],
}) => {
  'session_id': id,
  'revision': revision,
  'execution_generation': generation,
  'authority_epoch': 1,
  'replay_epoch': epoch,
  'last_sequence': sequence,
  'subscription_id': 'subscription-$id',
  'pending': pending,
};
Map<String, dynamic> pending(
  String id, {
  String session = 'chat',
  int sequence = 1,
  String status = 'queued',
}) => {
  'admission_id': id,
  'input_id': 'input-$id',
  'ref': {'session_id': session, 'profile_id': '/profile'},
  'sequence': sequence,
  'status': status,
  'text': 'same text',
  'execution_generation': 2,
  'controls': ['steer', 'replace'],
};
void main() {
  for (final type in ['message.delta', 'approval', 'secret']) {
    test('hello gap fences $type until a fresh snapshot', () {
      final owner = CanonicalSessionProtocol()..snapshot(snapshot());
      owner.clear(); // Reconnect retires write authority before hello replay.
      expect(
        owner.event(
          StreamEvent(
            type: 'session.replay_gap',
            sessionId: 'chat',
            data: {'latest_seq': 20},
            envelope: {'replay_epoch': 'replacement'},
          ),
        ),
        isFalse,
      );
      expect(owner.needsSnapshot('chat'), isTrue);
      final held = StreamEvent(
        type: type,
        sessionId: 'chat',
        data: const {},
        envelope: type == 'message.delta'
            ? {'replay_epoch': 'replacement', 'seq': 21}
            : const {},
      );
      expect(owner.event(held), isFalse);
      expect(owner.session('chat'), isNull);
      expect(owner.needsSnapshot('chat'), isTrue);
      expect(
        owner.snapshot(snapshot(epoch: 'replacement', sequence: 20)),
        isTrue,
      );
      expect(owner.needsSnapshot('chat'), isFalse);
      expect(owner.event(held), isTrue);
    });
  }

  test(
    'ordinary hello replay without a gap does not invent write authority',
    () {
      final owner = CanonicalSessionProtocol();
      for (final type in ['message.delta', 'approval', 'secret']) {
        expect(
          owner.event(
            StreamEvent(type: type, sessionId: 'chat', data: const {}),
          ),
          isTrue,
        );
      }
      expect(owner.needsSnapshot('chat'), isFalse);
      expect(owner.session('chat'), isNull);
    },
  );

  test(
    'a late queued ACK cannot resurrect an admission after newer settlement',
    () {
      final owner = CanonicalSessionProtocol()..snapshot(snapshot(sequence: 0));
      owner.event(
        StreamEvent(
          type: 'session.info',
          sessionId: 'chat',
          data: {'pending': []},
          envelope: {'replay_epoch': 'epoch', 'seq': 1},
        ),
      );
      owner.admission(
        CanonicalAdmission.fromJson(pending('late')),
        inputId: 'input-late',
        text: 'same text',
        observedSequence: 0,
      );
      expect(owner.session('chat')!.pending, isEmpty);
    },
  );

  test('an epoch-changing event rejects an older in-flight snapshot', () {
    final owner = CanonicalSessionProtocol()..snapshot(snapshot());
    owner.event(
      StreamEvent(
        type: 'session.info',
        sessionId: 'chat',
        data: {},
        envelope: {'replay_epoch': 'replacement', 'seq': 1},
      ),
    );
    expect(owner.snapshot(snapshot(sequence: 11)), isFalse);
    expect(owner.needsSnapshot('chat'), isTrue);
    expect(owner.snapshot(snapshot(epoch: 'replacement', sequence: 1)), isTrue);
    expect(owner.session('chat')!.replayEpoch, 'replacement');
    expect(
      owner.event(
        StreamEvent(
          type: 'message.delta',
          sessionId: 'chat',
          data: {'text': 'late'},
          envelope: {'replay_epoch': 'epoch', 'seq': 12},
        ),
      ),
      isFalse,
    );
    expect(owner.needsSnapshot('chat'), isFalse);
    expect(owner.snapshot(snapshot(sequence: 12)), isFalse);
  });

  test('a rejected replacement leaves accepted replay authority usable', () {
    final owner = CanonicalSessionProtocol()..snapshot(snapshot());
    final accepted = owner.session('chat');

    expect(
      () => owner.snapshot(
        snapshot(
          epoch: 'replacement',
          sequence: 1,
          pending: [pending('foreign', session: 'other')],
        ),
      ),
      throwsFormatException,
    );

    expect(owner.session('chat'), same(accepted));
    expect(owner.needsSnapshot('chat'), isFalse);
    expect(
      owner.event(
        StreamEvent(
          type: 'session.info',
          sessionId: 'chat',
          data: {},
          envelope: {'replay_epoch': 'epoch', 'seq': 11},
        ),
      ),
      isTrue,
    );
    expect(owner.snapshot(snapshot(sequence: 12)), isTrue);
    expect(owner.session('chat')!.sequence, 12);
  });

  test('replay gap diagnostics record outcomes without conversation data', () {
    final savedSink = connectionDiagnosticSink;
    final records = <Map<String, dynamic>>[];
    connectionDiagnosticSink = (record) =>
        records.add(jsonDecode(record) as Map<String, dynamic>);
    addTearDown(() => connectionDiagnosticSink = savedSink);
    const chat = 'private-chat';
    const epoch = 'private-replacement-epoch';
    final owner = CanonicalSessionProtocol()..snapshot(snapshot(id: chat));
    owner.event(
      StreamEvent(
        type: 'session.info',
        sessionId: chat,
        data: {},
        envelope: {'replay_epoch': epoch, 'seq': 1},
      ),
    );

    expect(
      () => owner.snapshot(
        snapshot(
          id: chat,
          epoch: epoch,
          sequence: 1,
          pending: [pending('private-input', session: 'different-chat')],
        ),
      ),
      throwsFormatException,
    );
    expect(owner.needsSnapshot(chat), isTrue);
    expect(
      owner.snapshot(snapshot(id: chat, epoch: epoch, sequence: 1)),
      isTrue,
    );
    expect(owner.needsSnapshot(chat), isFalse);

    expect(records.map((record) => record['outcome']), [
      'invalid_pending',
      'recovered',
    ]);
    for (final record in records) {
      expect(record['event'], 'gateway.replay_snapshot');
      expect(record['replacing_epoch'], isTrue);
      expect(
        record.keys,
        everyElement(
          isIn({
            'time',
            'event',
            'outcome',
            'replacing_epoch',
            'resolving_gap',
          }),
        ),
      );
      expect(jsonEncode(record), isNot(contains('private-')));
    }
  });

  test(
    'stock execution envelope advances Stop generation before pending publication',
    () {
      final owner = CanonicalSessionProtocol()
        ..snapshot(snapshot(sequence: 0, generation: 0));
      expect(
        owner.event(
          StreamEvent(
            type: 'message.start',
            sessionId: 'chat',
            data: {},
            envelope: {
              'replay_epoch': 'epoch',
              'seq': 1,
              'authority_epoch': 1,
              'execution_generation': 7,
              'admission_id': 'claim',
            },
          ),
        ),
        isTrue,
      );
      expect(owner.interrupt('chat')['execution_generation'], 7);
      expect(owner.snapshot(snapshot(sequence: 0, generation: 0)), isFalse);
      expect(owner.session('chat')!.sequence, 1);
      expect(owner.session('chat')!.generation, 7);
      expect(
        owner.event(
          StreamEvent(
            type: 'message.delta',
            sessionId: 'chat',
            data: {'text': 'stale'},
            envelope: {
              'replay_epoch': 'epoch',
              'seq': 2,
              'authority_epoch': 2,
              'execution_generation': 7,
            },
          ),
        ),
        isFalse,
      );
      expect(owner.needsSnapshot('chat'), isTrue);
    },
  );

  test(
    'mutations and late Stop use received generation, never a guessed zero',
    () {
      final owner = CanonicalSessionProtocol();
      expect(
        () => owner.mutation('chat', 'rewind', {'target_message_id': 9}),
        throwsStateError,
      );
      owner.snapshot(snapshot());
      final first = owner.mutation('chat', 'rewind', {'target_message_id': 9});
      expect(first, containsPair('expected_revision', 4));
      expect(first, containsPair('expected_generation', 2));
      expect(first['request_id'], isNotEmpty);
      expect(owner.interrupt('chat'), {
        'session_id': 'chat',
        'execution_generation': 2,
      });
      owner.refused(
        'chat',
        JsonRpcError(
          'session.mutate',
          'changed',
          reason: 'revision_conflict',
          data: {'revision': 8, 'execution_generation': 3},
        ),
      );
      expect(owner.interrupt('chat')['execution_generation'], 3);
      expect(
        owner.mutation('chat', 'rewind', {
          'target_message_id': 9,
        })['expected_revision'],
        8,
      );
    },
  );
  test(
    'coalesced delta catch-up advances sequence without forcing a snapshot, while mismatched epochs still gate',
    () {
      final owner = CanonicalSessionProtocol()
        ..snapshot(snapshot(sequence: 10));
      for (final (type, nextSeq) in const [
        ('message.delta', 42),
        ('reasoning.delta', 65),
        ('agent.terminal.output', 90),
      ]) {
        expect(
          owner.event(
            StreamEvent(
              type: type,
              sessionId: 'chat',
              data: const {'text': 'joined'},
              envelope: {
                'replay_epoch': 'epoch',
                'authority_epoch': 1,
                'seq': nextSeq,
              },
            ),
          ),
          isTrue,
        );
        expect(owner.needsSnapshot('chat'), isFalse);
        expect(owner.session('chat')!.sequence, nextSeq);
      }
      // Next non-coalesced record after the coalesced run is contiguous at +1.
      expect(
        owner.event(
          StreamEvent(
            type: 'message.complete',
            sessionId: 'chat',
            data: const {},
            envelope: {
              'replay_epoch': 'epoch',
              'authority_epoch': 1,
              'seq': 91,
            },
          ),
        ),
        isTrue,
      );
      expect(owner.session('chat')!.sequence, 91);

      // Authority-epoch mismatch on a coalesced delta still requires a snapshot.
      expect(
        owner.event(
          StreamEvent(
            type: 'message.delta',
            sessionId: 'chat',
            data: const {'text': 'wrong authority'},
            envelope: {
              'replay_epoch': 'epoch',
              'authority_epoch': 2,
              'seq': 120,
            },
          ),
        ),
        isFalse,
      );
      expect(owner.needsSnapshot('chat'), isTrue);
    },
  );

  test(
    'epoch reset and missing sequence require snapshot without applying later pending',
    () {
      final owner = CanonicalSessionProtocol()
        ..snapshot(snapshot(pending: [pending('one')]));
      expect(
        owner.event(
          StreamEvent(
            type: 'session.info',
            sessionId: 'chat',
            data: {'pending': []},
            envelope: {'replay_epoch': 'epoch', 'seq': 12},
          ),
        ),
        isFalse,
      );
      expect(owner.needsSnapshot('chat'), isTrue);
      expect(owner.session('chat')!.pending.single.id, 'one');
      expect(() => owner.interrupt('chat'), throwsStateError);
      owner.snapshot(
        snapshot(epoch: 'new', sequence: 1, pending: [pending('two')]),
      );
      expect(owner.needsSnapshot('chat'), isFalse);
      expect(owner.replay('chat'), {
        'session_id': 'chat',
        'replay_epoch': 'new',
        'last_sequence': 1,
      });
      expect(
        owner.event(
          StreamEvent(
            type: 'session.info',
            sessionId: 'chat',
            data: {},
            envelope: {'replay_epoch': 'epoch', 'seq': 11},
          ),
        ),
        isFalse,
      );
    },
  );
  test(
    'duplicate event cannot retire work; same text has separate receipt identity',
    () {
      final owner = CanonicalSessionProtocol()
        ..snapshot(
          snapshot(pending: [pending('b', sequence: 2), pending('a')]),
        );
      expect(owner.session('chat')!.pending.map((row) => row.id), ['a', 'b']);
      expect(
        owner.event(
          StreamEvent(
            type: 'session.info',
            sessionId: 'chat',
            data: {'pending': []},
            envelope: {'replay_epoch': 'epoch', 'seq': 10},
          ),
        ),
        isFalse,
      );
      expect(owner.session('chat')!.pending, hasLength(2));
      expect(
        () => owner.snapshot(
          snapshot(pending: [pending('foreign', session: 'other')]),
        ),
        throwsFormatException,
      );
    },
  );
  test('named read-only refusal is scoped and retained through refresh', () {
    final owner = CanonicalSessionProtocol()
      ..snapshot(snapshot())
      ..snapshot(snapshot(id: 'other'));
    owner.refused(
      'chat',
      JsonRpcError('prompt.submit', 'read only', reason: 'session_superseded'),
    );
    owner.snapshot(snapshot());
    expect(owner.session('chat')!.readOnlyReason, 'session_superseded');
    expect(owner.session('other')!.readOnlyReason, isNull);
  });

  test(
    'refused turn controls do not advance cached execution_generation while session.mutate still adopts fences',
    () {
      final owner = CanonicalSessionProtocol()
        ..snapshot(snapshot(revision: 4, generation: 7));
      for (final method in const [
        'session.interrupt',
        'session.steer',
        'session.redirect',
        'approval.respond',
        'clarify.respond',
        'prompt.cancel',
      ]) {
        owner.refused(
          'chat',
          JsonRpcError(
            method,
            'stale generation',
            reason: 'stale_generation',
            data: {'revision': 9, 'execution_generation': 8},
          ),
        );
        expect(owner.session('chat')!.generation, 7, reason: method);
        expect(owner.session('chat')!.revision, 4, reason: method);
        expect(owner.interrupt('chat')['execution_generation'], 7);
      }

      // Only an observed turn start/snapshot advances generation for turn controls.
      owner.refused(
        'chat',
        JsonRpcError(
          'session.mutate',
          'stale mutation',
          reason: 'revision_conflict',
          data: {'revision': 9, 'execution_generation': 8},
        ),
      );
      expect(owner.session('chat')!.revision, 9);
      expect(owner.session('chat')!.generation, 8);
    },
  );
  test(
    'subscription overflow has no sequence and still requires resnapshot',
    () {
      final owner = CanonicalSessionProtocol()..snapshot(snapshot());
      expect(
        owner.event(
          StreamEvent(
            type: 'session.replay_gap',
            sessionId: 'chat',
            data: {'latest_seq': 40},
          ),
        ),
        isFalse,
      );
      expect(owner.needsSnapshot('chat'), isTrue);
    },
  );

  test(
    'approval include, approval.save_rule on timeout, restored clarify admission, provider.auth.*, goal controls, and fork_after_row_id work end-to-end (U01, U07, U12, U13, U17, U25)',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);

      final rpcCalls = <(String, Map<String, dynamic>)>[];
      final authCallbacks = <(String, String?, ProviderAuthHealth)>[];
      late ProfileGateway gw;
      var seq = 1;
      var saveRuleStatus = 'saved';
      var aroundRequests = <int>[];

      final controller = ProfileWorkspaceController(
        connectionIdentity: 'u01-u07-u12-u13-u17-u25',
        access: ConnectionAccess(
          connection: SavedConnection(
            id: 'conn-1',
            label: 'Host',
            host: 'localhost',
            port: 1,
            apiKey: '',
          ),
          dashboardOAuth: null,
        ),
        preferences: preferences,
        appPreferences: appPreferences,
        onProviderAuthChanged: (connId, health, {profileName}) {
          authCallbacks.add((connId, profileName, health));
        },
        gatewayFactory: (WorkspaceScope scope) {
          gw = ProfileGateway(
            scope: scope,
            discover: () async => const ProfileDiscovery(
              profiles: [HermesProfile(name: 'default')],
              currentName: 'default',
              activeName: 'default',
            ),
            get: (endpoint, query) async {
              if (endpoint == 'sessions') {
                return {
                  'offset': 0,
                  'limit': 50,
                  'total': 2,
                  'sessions': [
                    {
                      'id': 'parent-chat',
                      'title': 'Parent',
                      'profile': 'default',
                    },
                    {
                      'id': 'child-chat',
                      'title': 'Child',
                      'profile': 'default',
                      'parent_session_id': 'parent-chat',
                      'fork_after_row_id': 42,
                    },
                  ],
                };
              }
              if (endpoint.endsWith('/messages/around')) {
                final around = int.parse(query['row_id']!);
                aroundRequests.add(around);
                return {
                  'session_id': 'parent-chat',
                  'messages': [
                    {
                      'id': around,
                      'role': 'assistant',
                      'content': 'Branch point',
                    },
                  ],
                  'pagination': {
                    'row_id': around,
                    'offset': 0,
                    'limit': 120,
                    'total': 1,
                    'returned': 1,
                    'has_older': false,
                    'has_newer': false,
                    'order': 'oldest',
                  },
                };
              }
              if (endpoint.endsWith('/messages')) {
                return {
                  'session_id': Uri.decodeComponent(endpoint.split('/')[1]),
                  'messages': [],
                  'pagination': {
                    'offset': 0,
                    'limit': 50,
                    'returned': 0,
                    'has_more': false,
                    'next_cursor': null,
                    'order': 'latest',
                  },
                };
              }
              return {};
            },
            rpc: (method, params) async {
              rpcCalls.add((method, Map<String, dynamic>.from(params)));
              switch (method) {
                case 'projects.tree':
                  return {'projects': []};
                case 'session.resume':
                  final sid = params['session_id'] as String;
                  final snap = {
                    ...snapshot(id: sid, sequence: seq, generation: 5),
                    'stored_session_id': sid,
                    'status': 'idle',
                    'running': false,
                    if (sid == 'child-chat') ...{
                      'parent_session_id': 'parent-chat',
                      'fork_after_row_id': 42,
                    },
                    'info': {'profile_name': 'default'},
                  };
                  gw.canonical.snapshot(snap);
                  return snap;
                case 'approval.respond':
                  return {
                    'prompt_id': params['prompt_id'],
                    'status': 'resolved',
                  };
                case 'approval.pending':
                  return {'approvals': []};
                case 'approval.save_rule':
                  return {'status': saveRuleStatus};
                case 'clarify.respond':
                  return {
                    'prompt_id': params['prompt_id'],
                    'status': 'resolved',
                  };
                case 'provider.auth.status':
                  return {
                    'providers': [
                      {
                        'provider': 'openai-codex',
                        'provider_label': 'OpenAI Codex',
                        'status': 'stale',
                        'cli_command': 'hermes login',
                        'checked_at': 1000,
                      },
                    ],
                  };
                case 'provider.auth.refresh':
                  return {
                    'health': {
                      'provider': 'openai-codex',
                      'provider_label': 'OpenAI Codex',
                      'status': 'healthy',
                      'cli_command': 'hermes login',
                      'checked_at': 2000,
                    },
                  };
                case 'session.control':
                  return {
                    'control': {
                      'goal': params['action'] == 'goal.clear'
                          ? null
                          : {
                              'title': params['action'] == 'goal.edit'
                                  ? (params['args'] as Map)['text']
                                  : 'Ship release',
                              'status': 'active',
                              'turns_used': 1,
                              'max_turns': 5,
                              'created_at': 1234.5,
                              'updated_at': 1234.5,
                              'contract': {
                                'outcome': 'Ship',
                                'verification': '',
                                'constraints': '',
                                'boundaries': '',
                                'stop_when': '',
                              },
                              'subgoals': const [],
                              'gates': const [],
                            },
                      'revision': 'rev-${rpcCalls.length}',
                      'updated_at': 1235.0,
                    },
                    'dispatch': {
                      'type': 'exec',
                      'output': null,
                      'notice': 'Updated.',
                      'message': null,
                      'display': null,
                    },
                  };
                default:
                  return {};
              }
            },
          );
          return gw;
        },
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final child = (await controller.openSession(
        ProfileSessionKey(controller.current!.scope, 'child-chat'),
      ))!;
      expect(controller.forkAfterRowId(child), 42);

      // U01: Batched schedule approval forwards selected 1-based include list.
      gw.onEvent?.call(
        StreamEvent(
          type: 'approval.request',
          sessionId: 'child-chat',
          data: {
            'kind': 'approval',
            'approval_kind': 'schedule',
            'prompt_id': 'sched-1',
            'execution_generation': 5,
            'description': 'Create routines',
            'choices': ['once', 'deny'],
            'jobs': [
              {'index': 1, 'name': 'Friday report', 'summary': 'Every Fri'},
              {'index': 2, 'name': 'Monday triage', 'summary': 'Every Mon'},
            ],
          },
          envelope: {'replay_epoch': 'epoch', 'seq': ++seq},
        ),
      );
      expect(child.runtime.approval?.requestId, 'sched-1');
      await expectLater(
        controller.approve(
          child,
          'once',
          requestId: 'sched-1',
          include: const [],
        ),
        throwsArgumentError,
      );
      await controller.approve(
        child,
        'once',
        requestId: 'sched-1',
        include: const [2],
      );
      final respondCall = rpcCalls.lastWhere((c) => c.$1 == 'approval.respond');
      expect(respondCall.$2['include'], [2]);

      // U12: Timed-out approval with rule_proposal retains expired rule and
      // saves via approval.save_rule.
      gw.onEvent?.call(
        StreamEvent(
          type: 'approval.request',
          sessionId: 'child-chat',
          data: {
            'kind': 'approval',
            'prompt_id': 'cmd-timeout-1',
            'execution_generation': 5,
            'command': 'git status',
            'description': 'Check repo',
            'choices': ['once', 'always', 'deny'],
            'rule_proposal': {
              'kind': 'command',
              'scope': 'profile',
              'pattern_keys': ['git status'],
            },
          },
          envelope: {'replay_epoch': 'epoch', 'seq': ++seq},
        ),
      );
      gw.onEvent?.call(
        StreamEvent(
          type: 'approval.settled',
          sessionId: 'child-chat',
          data: {
            'prompt_id': 'cmd-timeout-1',
            'execution_generation': 5,
            'reason': 'timeout',
          },
          envelope: {'replay_epoch': 'epoch', 'seq': ++seq},
        ),
      );
      expect(child.runtime.expiredApprovalRules, hasLength(1));
      final expired = child.runtime.expiredApprovalRules.single;
      final savedStatus = await controller.saveExpiredApprovalRule(
        child,
        expired,
      );
      expect(savedStatus, 'saved');
      expect(child.runtime.expiredApprovalRules, isEmpty);
      expect(
        rpcCalls.lastWhere((c) => c.$1 == 'approval.save_rule').$2,
        containsPair('request_id', 'cmd-timeout-1'),
      );

      // U07: Restored clarify with older generation (2 < 5) is admitted &
      // answered with its own generation (2); restored approval is NEVER admitted.
      gw.onEvent?.call(
        StreamEvent(
          type: 'approval.request',
          sessionId: 'child-chat',
          data: {
            'kind': 'approval',
            'prompt_id': 'restored-approval-ignored',
            'execution_generation': 2,
            'restored': true,
            'command': 'rm -rf /',
            'choices': ['once', 'deny'],
          },
          envelope: {'replay_epoch': 'epoch', 'seq': ++seq},
        ),
      );
      expect(child.runtime.approvals, isEmpty);

      gw.onEvent?.call(
        StreamEvent(
          type: 'clarify.request',
          sessionId: 'child-chat',
          data: {
            'kind': 'clarify',
            'prompt_id': 'restored-clarify-1',
            'execution_generation': 2,
            'restored': true,
            'question': 'Deploy to staging?',
            'choices': ['Yes', 'No'],
            'remaining_s': 180,
          },
          envelope: {'replay_epoch': 'epoch', 'seq': ++seq},
        ),
      );
      expect(child.runtime.pendingQuestion?.requestId, 'restored-clarify-1');
      expect(child.runtime.pendingQuestion?.restored, isTrue);
      await controller.clarify(child, 'Yes');
      final clarifyCall = rpcCalls.lastWhere((c) => c.$1 == 'clarify.respond');
      expect(clarifyCall.$2['execution_generation'], 2);
      expect(clarifyCall.$2['prompt_id'], 'restored-clarify-1');

      // U13 (H8): Fresh connection automatically queries provider.auth.status
      // without synthetic provider.auth.changed events!
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(rpcCalls.any((c) => c.$1 == 'provider.auth.status'), isTrue);
      expect(
        controller.providerAuthHealth
            .healthFor('default', 'openai-codex')
            ?.isStale,
        isTrue,
      );
      expect(authCallbacks, hasLength(1));

      // Live provider.auth.changed updates store + callback, and refresh
      // updates to healthy.
      gw.onEvent?.call(
        StreamEvent(
          type: 'provider.auth.changed',
          data: {
            'provider': 'openai-codex',
            'provider_label': 'OpenAI Codex',
            'status': 'stale',
            'cli_command': 'hermes login',
            'checked_at': 1500,
            'profile': 'default',
          },
        ),
      );
      expect(
        controller.providerAuthHealth
            .healthFor('default', 'openai-codex')
            ?.isStale,
        isTrue,
      );
      expect(authCallbacks, hasLength(2));
      final refreshOutcome = await controller.refreshProviderAuth(
        'openai-codex',
      );
      expect(refreshOutcome.isHealthy, isTrue);

      // U17: Goal edit, subgoal round guards, continue, dismiss stale goal.
      const goal = SessionGoal(
        title: 'Ship release',
        status: SessionGoalStatus.paused,
        turnsUsed: 5,
        maxTurns: 5,
        createdAt: 1234.5,
        contract: SessionGoalContract(
          outcome: 'Ship',
          verification: '',
          constraints: '',
          boundaries: '',
          stopWhen: '',
        ),
        subgoals: [],
        gates: [],
      );
      expect(
        await controller.editGoal(child, goal, 'Ship v2.1.0 release'),
        isTrue,
      );
      final editCall = rpcCalls.lastWhere((c) => c.$1 == 'session.control');
      expect(editCall.$2['action'], 'goal.edit');
      expect(editCall.$2['args'], {
        'text': 'Ship v2.1.0 release',
        'expected_title': 'Ship release',
        'expected_created_at': 1234.5,
      });
      await controller.controlSession(
        child,
        SessionControlAction.subgoalAdd,
        canDispatch: () => true,
        args: {'text': 'Run tests'},
      );
      final subgoalCall = rpcCalls.lastWhere((c) => c.$1 == 'session.control');
      expect(subgoalCall.$2['args'], {
        'text': 'Run tests',
        'expected_title': 'Ship v2.1.0 release',
        'expected_created_at': 1234.5,
      });
      expect(await controller.continueGoal(child), isTrue);
      expect(
        rpcCalls.lastWhere((c) => c.$1 == 'session.control').$2['action'],
        'goal.resume',
      );
      expect(await controller.dismissStaleGoal(child), isTrue);
      expect(
        rpcCalls.lastWhere((c) => c.$1 == 'session.control').$2['action'],
        'goal.clear',
      );

      // U25 (L3): openParentChat opens parent, jumps directly to fork_after_row_id,
      // and returns null on success.
      expect(await controller.openParentChat(child), isNull);
      expect(controller.current?.chat?.key.sessionId, 'parent-chat');
      expect(aroundRequests, [42]);
    },
  );

  test(
    'goal_resume token preserved through prompt.submit (M3), superseded commands.catalog discarded on skills.changed (M8), fresh auth snapshot synced (H8), and openParentChat surfaces jump failure (L3)',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);

      final authSnapshots = <(String, String, List<ProviderAuthHealth>)>[];
      final submittedPayloads = <Map<String, dynamic>>[];
      var commandCatalogCount = 0;
      final firstCatalogGate = Completer<void>();
      final firstCatalogStarted = Completer<void>();
      var authStatusProviders = <Map<String, dynamic>>[
        {
          'provider': 'anthropic',
          'provider_label': 'Claude',
          'status': 'stale',
          'cli_command': 'claude login',
          'checked_at': 1000,
        },
      ];
      var missingAroundRow = false;
      late ProfileGateway gw;

      final controller = ProfileWorkspaceController(
        connectionIdentity: 'm3-m8-h8-l3-test',
        access: ConnectionAccess(
          connection: SavedConnection(
            id: 'conn-1',
            label: 'Host',
            host: 'localhost',
            port: 1,
            apiKey: '',
          ),
          dashboardOAuth: null,
        ),
        preferences: preferences,
        appPreferences: appPreferences,
        onProviderAuthSnapshot: (connId, profileName, items) {
          authSnapshots.add((connId, profileName, List.of(items)));
        },
        gatewayFactory: (WorkspaceScope scope) {
          gw = ProfileGateway(
            loadClientIdentity: loadTestWingClientIdentity,
            scope: scope,
            discover: () async => const ProfileDiscovery(
              profiles: [HermesProfile(name: 'default')],
              currentName: 'default',
              activeName: 'default',
            ),
            get: (endpoint, query) async {
              if (endpoint == 'sessions') {
                return {
                  'offset': 0,
                  'limit': 50,
                  'total': 2,
                  'sessions': [
                    {
                      'id': 'parent-chat',
                      'title': 'Parent',
                      'profile': 'default',
                    },
                    {
                      'id': 'child-chat',
                      'title': 'Child',
                      'profile': 'default',
                      'parent_session_id': 'parent-chat',
                      'fork_after_row_id': 99,
                    },
                  ],
                };
              }
              if (endpoint.endsWith('/messages/around')) {
                return {
                  'session_id': 'parent-chat',
                  'messages': missingAroundRow
                      ? <Map<String, dynamic>>[]
                      : [
                          {'id': 99, 'role': 'assistant', 'content': 'Branch'},
                        ],
                  'pagination': {
                    'offset': 0,
                    'limit': 120,
                    'returned': missingAroundRow ? 0 : 1,
                    'has_more': false,
                    'next_cursor': null,
                    'order': 'latest',
                  },
                };
              }
              if (endpoint.endsWith('/messages')) {
                return {
                  'session_id': Uri.decodeComponent(endpoint.split('/')[1]),
                  'messages': [],
                  'pagination': {
                    'offset': 0,
                    'limit': 50,
                    'returned': 0,
                    'has_more': false,
                    'next_cursor': null,
                    'order': 'latest',
                  },
                };
              }
              return {};
            },
            rpc: (method, params) async {
              switch (method) {
                case 'projects.tree':
                  return {'projects': []};
                case 'session.resume':
                  final sid = params['session_id'] as String;
                  final snap = {
                    ...snapshot(id: sid, sequence: 1, generation: 1),
                    'stored_session_id': sid,
                    'status': 'idle',
                    'running': false,
                    if (sid == 'child-chat') ...{
                      'parent_session_id': 'parent-chat',
                      'fork_after_row_id': 99,
                    },
                    'info': {'profile_name': 'default'},
                  };
                  gw.canonical.snapshot(snap);
                  return snap;
                case 'provider.auth.status':
                  return {'providers': authStatusProviders};
                case 'commands.catalog':
                  final callNumber = ++commandCatalogCount;
                  if (callNumber == 1) {
                    firstCatalogStarted.complete();
                    await firstCatalogGate.future;
                    return {
                      'pairs': [
                        ['/old-skill', 'Stale skill'],
                      ],
                      'commands': {},
                      'warning': '',
                    };
                  }
                  return {
                    'pairs': [
                      ['/fresh-skill', 'Fresh skill'],
                    ],
                    'commands': {},
                    'warning': '',
                  };
                case 'session.control':
                  return {
                    'control': {
                      'goal': {
                        'title': 'Ship',
                        'status': 'paused',
                        'turns_used': 5,
                        'max_turns': 5,
                        'created_at': 10.0,
                        'updated_at': 10.0,
                        'contract': {
                          'outcome': 'Ship',
                          'verification': '',
                          'constraints': '',
                          'boundaries': '',
                          'stop_when': '',
                        },
                        'subgoals': const [],
                        'gates': const [],
                      },
                      'revision': 'rev-1',
                      'updated_at': 11.0,
                    },
                    'dispatch': {
                      'type': 'send',
                      'output': null,
                      'notice': null,
                      'message': 'Resume goal execution',
                      'display': '/goal continue',
                    },
                    'goal_resume': 'opaque-resume-token-1',
                  };
                case 'command.dispatch':
                  return {
                    'type': 'send',
                    'message': 'Continue for 3 turns',
                    'display': '/goal continue 3',
                    'goal_resume': 'opaque-resume-token-2',
                  };
                case 'prompt.submit':
                  submittedPayloads.add(Map<String, dynamic>.from(params));
                  return {
                    'admission_id': 'adm-${submittedPayloads.length}',
                    'input_id': params['submission_id'],
                    'ref': {
                      'session_id': params['session_id'],
                      'profile_id': '/p',
                    },
                    'sequence': submittedPayloads.length + 1,
                    'status': 'started',
                    'text': params['text'],
                    'execution_generation': 1,
                    'controls': ['steer', 'replace'],
                  };
                default:
                  return {};
              }
            },
          );
          return gw;
        },
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // H8: Authoritative snapshot published on fresh connect, and cleared
      // snapshot clears stale provider on reconnect/refresh.
      expect(authSnapshots, hasLength(1));
      expect(authSnapshots.single.$3.single.provider, 'anthropic');
      expect(authSnapshots.single.$3.single.isStale, isTrue);
      authStatusProviders = [];
      await controller.refreshProviderAuthStatus(profile: 'default');
      expect(authSnapshots, hasLength(2));
      expect(authSnapshots.last.$3, isEmpty);

      final child = (await controller.openSession(
        ProfileSessionKey(controller.current!.scope, 'child-chat'),
      ))!;

      // M3: goal.resume and /goal continue <N> forward opaque goal_resume on prompt.submit.
      expect(await controller.continueGoal(child), isTrue);
      expect(submittedPayloads.last['goal_resume'], 'opaque-resume-token-1');

      gw.onEvent?.call(
        StreamEvent(
          type: 'turn.end',
          sessionId: 'child-chat',
          data: {'text': 'Done'},
          envelope: {'replay_epoch': 'epoch', 'seq': 3},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(await controller.continueGoal(child, turns: 3), isTrue);
      expect(submittedPayloads.last['goal_resume'], 'opaque-resume-token-2');

      // M8: Superseded commands.catalog read is discarded when skills.changed arrives in flight.
      final pendingCatalog = controller.commandCatalog(child);
      await firstCatalogStarted.future;
      gw.onEvent?.call(
        StreamEvent(type: 'skills.changed', data: {'profile': 'default'}),
      );
      firstCatalogGate.complete();
      final resolvedCatalog = await pendingCatalog;
      expect(commandCatalogCount, 2);
      expect(resolvedCatalog.commands.map((c) => c.text), ['/fresh-skill']);

      // L3: openParentChat returns jumpToMessage error when branch-point row is missing,
      // while keeping the opened parent chat visible.
      missingAroundRow = true;
      final jumpError = await controller.openParentChat(child);
      expect(jumpError, isNotNull);
      expect(jumpError, contains("Couldn't jump"));
      expect(controller.current?.chat?.key.sessionId, 'parent-chat');
    },
  );
}
