import 'package:wing/core/models/canonical_session.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/answer_versions.dart';
import 'package:wing/core/models/attachment_draft.dart';
import 'package:wing/core/models/composer_action.dart';
import 'package:wing/core/models/composer_reference.dart';
import 'package:wing/core/models/composer_work.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/queued_prompt_draft.dart';
import 'package:wing/core/models/reading_snapshot_message.dart';
import 'package:wing/core/models/user_message_content.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/attachment_draft_service.dart';
import 'package:wing/core/services/composer_draft_store.dart';
import 'package:wing/core/services/composer_session.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/services/ws_client.dart';
import 'support/canonical_gateway_fixture.dart';
import 'support/wing_client_identity_fixture.dart';

class _Store extends ComposerDraftStore {
  _Store(super.preferences)
    : super(connectionIdentity: 'steering-delivery-test');

  bool failNextWrite = false;

  @override
  Future<void> write({
    required String profileName,
    required String sessionId,
    required String text,
    Iterable<ComposerReference> references = const [],
    required Iterable<AttachmentDraft> attachments,
    bool submissionUncertain = false,
    Iterable<QueuedPromptDraft> queuedPrompts = const [],
    bool queuePaused = false,
  }) async {
    if (failNextWrite) {
      failNextWrite = false;
      throw StateError('Draft save refused.');
    }
    await super.write(
      profileName: profileName,
      sessionId: sessionId,
      text: text,
      references: references,
      attachments: attachments,
      submissionUncertain: submissionUncertain,
      queuedPrompts: queuedPrompts,
      queuePaused: queuePaused,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final key = ProfileSessionKey(
    WorkspaceScope(
      connectionId: 'host',
      connectionIdentity: 'steering-delivery-test',
      profileName: 'default',
    ),
    'chat',
  );
  const reference = ComposerReference(
    kind: ComposerReferenceKind.file,
    token: '@file:/work/note.md',
    target: '/work/note.md',
  );
  late _Store store;
  late ComposerSession composer;
  var working = true;

  ComposerSession create() => ComposerSession(
    key: key,
    store: store,
    attachments: AttachmentDraftService(),
    ensureAvailable: () {},
    acknowledgedDeletion: () => false,
    onChanged: (_) {},
    isImmediateCommand: (_) => false, // This fixture has no command catalog.
    runtime: () => ComposerRuntimeObservation(
      runtimeId: 'runtime',
      working: working,
      canSteer: working,
      attachmentBlocked: false,
      connected: true,
      automaticDrainAvailable: true,
      switching: false,
      changingAnswer: false,
      commandRunning: false,
      changingIntelligence: false,
      failedOrCancelled: false,
      historyAvailable: true,
    ),
  );
  Future<ComposerDraftSnapshot> saved() async =>
      (await store.read(profileName: 'default', sessionId: 'chat'))!;

  Future<void> unexpectedServerResume() async {
    fail('This test only has local queued work.');
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = _Store(await SharedPreferences.getInstance());
    working = true;
    composer = create();
    await composer.restore();
  });
  tearDown(() => composer.dispose());

  CanonicalAdmission admission(
    String id, {
    String status = 'queued',
    List<String> controls = const ['steer', 'replace'],
  }) => CanonicalAdmission(
    id: id,
    inputId: 'input-$id',
    sessionId: 'runtime',
    sequence: 1,
    status: status,
    text: 'Identical text',
    generation: 2,
    controls: controls,
  );

  test('queued edit rejection reports the observed cause', () async {
    composer.observePending([admission('one', controls: [])], held: false);
    final id = composer.observation.queue.single.id;
    await expectLater(
      composer.beginEdit(id),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Hermes does not allow editing this queued message.',
        ),
      ),
    );
    composer.observePending([
      admission('one', status: 'unknown', controls: []),
    ], held: false);
    await expectLater(
      composer.beginEdit(id),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Hermes cannot determine whether this message ran. It cannot be changed.',
        ),
      ),
    );
    composer.observePending([], held: false);
    await expectLater(
      composer.beginEdit(id),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'This message is no longer in the queue.',
        ),
      ),
    );
  });

  test('only a fresh Send can release the observed Hermes hold', () async {
    composer.observePending([admission('server')], held: true);
    working = false;
    await composer.editText('Fresh reply');
    await composer.enqueue('Fresh reply', fromSend: true);
    final local = composer.observation.queue.last.id;
    expect(composer.canDispatchQueuedPrompt(local), isTrue);

    composer.observePending([], held: false);
    composer.observePending([admission('second-server')], held: true);
    expect(composer.canDispatchQueuedPrompt(local), isFalse);
    await composer.drain((_) async {
      fail('An older local row must not release the newer Hermes hold.');
    });
  });

  test(
    'accepted identical rows retain separate identity and server controls',
    () async {
      composer.observePending([
        admission('one'),
        admission('two', controls: []),
      ], held: false);
      final rows = composer.observation.queue;
      expect(rows, hasLength(2));
      expect(rows.every((row) => row.serverOwned), isTrue);
      expect(rows.first.id, isNot(same(rows.last.id)));
      expect(composer.queueActions(rows.first.id).canEdit, isTrue);
      expect(composer.queueActions(rows.last.id).canEdit, isFalse);
      await expectLater(composer.beginEdit(rows.last.id), throwsStateError);
      composer.observePending([admission('two', controls: [])], held: false);
      expect(composer.observation.queue.single.id, same(rows.last.id));
      var dispatches = 0;
      await composer.drain((_) async {
        dispatches++;
        return true;
      });
      expect(dispatches, 0);
    },
  );

  test(
    'unknown acceptance offers acknowledgment but cannot edit or steer',
    () async {
      composer.observePending([
        admission('unknown', status: 'unknown', controls: []),
      ], held: false);
      final row = composer.observation.queue.single;
      expect(row.unknownOutcome, isTrue);
      expect(
        (
          canEdit: composer.queueActions(row.id).canEdit,
          canSteer: composer.queueActions(row.id).canSteer,
          canDelete: composer.queueActions(row.id).canDelete,
        ),
        (canEdit: false, canSteer: false, canDelete: true),
      );
    },
  );

  test(
    'a claimed steering transfer remains visible without queue controls until settled',
    () async {
      final transferred = CanonicalAdmission.fromJson({
        'admission_id': 'one',
        'input_id': 'input-one',
        'ref': {'session_id': 'runtime', 'profile_id': '/profile'},
        'sequence': 1,
        'status': 'started',
        'text': 'Identical text',
        'execution_generation': 2,
        'steering': true,
        'controls': [],
      });
      composer.observePending([admission('one')], held: false);
      final id = composer.observation.queue.single.id;
      composer.observePending([transferred], held: false);
      expect(composer.observation.queue.single.id, same(id));
      expect(composer.observation.queue.single.pendingSteering, isTrue);
      expect(
        (
          canEdit: composer.queueActions(id).canEdit,
          canSteer: composer.queueActions(id).canSteer,
          canDelete: composer.queueActions(id).canDelete,
        ),
        (canEdit: false, canSteer: false, canDelete: false),
      );
      composer.observePending([admission('one')], held: false);
      expect(composer.observation.queue.single.id, same(id));
      expect(composer.queueActions(id).canEdit, isTrue);
      composer.observePending([], held: false);
      expect(composer.observation.queue, isEmpty);
    },
  );

  test(
    'process recovery replays exact durable payload and ID, preserving newer draft',
    () async {
      await composer.editText('Original');
      final ticket = await composer.beginSubmission();
      final payload = <String, dynamic>{
        'session_id': 'runtime',
        'submission_id': ticket.submissionId,
        'text': 'Expanded skill instructions',
        'attachments': [
          {'path': '/cache/upload.png', 'mime': 'image/png'},
        ],
      };
      await composer.prepareDispatch(ticket, payload: payload);
      await composer.settle(ticket, ComposerDelivery.uncertain);
      composer.dispose();
      composer = create();
      await composer.restore();
      await composer.editText('Newer draft');
      var dispatches = 0;
      await composer.reconcileSubmissions((wire) async {
        dispatches++;
        expect(wire, payload);
        return admission('accepted', status: 'started');
      });
      expect(dispatches, 1);
      expect(composer.observation.text, 'Newer draft');
      expect(composer.observation.queue, isEmpty);
      await composer.reconcileSubmissions((_) async {
        fail('Retired input replayed twice');
      });
      expect((await saved()).queuedPrompts, isEmpty);
    },
  );

  test(
    'direct steering captures the selected entry and its references',
    () async {
      await composer.enqueue('Same');
      final text = 'Same ${reference.token}';
      await composer.editText(text, reference: reference);
      await composer.enqueue(text);
      await composer.editText('Separate draft');
      final first = composer.observation.queue.first.id;
      final selected = composer.observation.queue.last.id;
      final entered = Completer<void>();
      final receipt = Completer<bool>();
      final steering = composer.steerQueued(selected, (
        value,
        references,
      ) async {
        expect(value, text);
        expect(references, [reference]);
        final persisted = await saved();
        expect(persisted.queuedPrompts.last.submissionUncertain, isTrue);
        expect(persisted.text, 'Separate draft');
        entered.complete();
        return receipt.future;
      });
      await entered.future;
      expect(composer.observation.queue, hasLength(2));
      expect(composer.queueActions(selected).canSteer, isFalse);
      await composer.editText('Newer draft');
      receipt.complete(true);
      expect(await steering, isTrue);
      expect(composer.observation.queue.single.id, same(first));
      expect(composer.observation.text, 'Newer draft');
      expect(composer.observation.editing, isNull);
      var dispatches = 0;
      expect(
        await composer.steerQueued(selected, (_, _) async {
          dispatches++;
          return true;
        }),
        isFalse,
      );
      expect(dispatches, 0);
    },
  );

  test(
    'direct steering shares rejection and uncertain-delivery recovery',
    () async {
      await composer.enqueue('Selected');
      await composer.editText('Separate draft');
      final selected = composer.observation.queue.single.id;
      expect(
        await composer.steerQueued(selected, (_, _) async => false),
        isFalse,
      );
      expect(composer.queueActions(selected).canSteer, isTrue);
      expect(composer.observation.queue.single.submissionUncertain, isFalse);
      await expectLater(
        composer.steerQueued(selected, (_, _) async {
          throw TimeoutException('Receipt lost');
        }),
        throwsA(isA<TimeoutException>()),
      );
      expect(composer.observation.paused, isTrue);
      expect(composer.observation.queue.single.submissionUncertain, isTrue);
      expect(composer.queueActions(selected).canSteer, isFalse);
      expect(composer.observation.text, 'Separate draft');
      composer.dispose();
      composer = create();
      await composer.restore();
      expect(composer.observation.queue.single.submissionUncertain, isTrue);
      expect(
        composer.queueActions(composer.observation.queue.single.id).canSteer,
        isFalse,
      );
    },
  );

  test('edited steering is durable and uncertain before delivery', () async {
    await composer.enqueue('Original');
    await composer.editText('Separate draft');
    await composer.beginEdit(composer.observation.queue.single.id);
    final text = 'Read ${reference.token} instead';
    composer.editQueuedText(text, reference: reference);
    final dispatched = Completer<void>();
    final receipt = Completer<bool>();
    late String offeredText;
    late ComposerDraftSnapshot offered;
    final steering = composer.steerEdit((value, references) async {
      offeredText = value;
      expect(references.single, reference);
      offered = await saved();
      dispatched.complete();
      return receipt.future;
    });
    await dispatched.future;
    await composer.editText('Newer separate draft');
    receipt.complete(true);
    expect(await steering, isTrue);
    expect(offeredText, text);
    expect(offered.queuedPrompts.single.text, text);
    expect(
      offered.queuedPrompts.single.references.single.target,
      reference.target,
    );
    expect(offered.queuedPrompts.single.submissionUncertain, isTrue);
    expect(offered.queuePaused, isTrue);
    expect(offered.text, 'Separate draft');
    expect(composer.observation.queue, isEmpty);
    expect(composer.observation.text, 'Newer separate draft');
    expect((await saved()).text, 'Newer separate draft');
  });

  test(
    'lost receipt cannot resume or resend after cancellation or restart',
    () async {
      await composer.enqueue('Original');
      await composer.editText('Separate draft');
      await composer.beginEdit(composer.observation.queue.single.id);
      composer.editQueuedText('Attempted edited direction');
      var dispatches = 0;
      await expectLater(
        composer.steerEdit((_, _) async {
          dispatches++;
          throw TimeoutException('Steering receipt lost.');
        }),
        throwsA(isA<TimeoutException>()),
      );
      expect(
        composer.observation.queue.single.text,
        'Attempted edited direction',
      );
      expect(composer.observation.queue.single.submissionUncertain, isTrue);
      await composer.cancelEdit();
      working = false;
      await expectLater(
        composer.resume(
          () async => true,
          releaseServerQueue: unexpectedServerResume,
        ),
        throwsStateError,
      );
      await composer.drain((_) async {
        dispatches++;
        return false;
      });
      composer.dispose();
      composer = create();
      await composer.restore();
      expect(
        composer.observation.queue.single.text,
        'Attempted edited direction',
      );
      expect(composer.observation.queue.single.submissionUncertain, isTrue);
      expect(composer.observation.text, 'Separate draft');
      expect(composer.observation.paused, isTrue);
      await expectLater(
        composer.resume(
          () async => true,
          releaseServerQueue: unexpectedServerResume,
        ),
        throwsStateError,
      );
      await composer.drain((_) async {
        dispatches++;
        return false;
      });
      expect(dispatches, 1);
    },
  );

  test(
    'a restarted owner cannot resend while the steering receipt is held',
    () async {
      await composer.enqueue('Original');
      await composer.beginEdit(composer.observation.queue.single.id);
      composer.editQueuedText('Attempted direction');
      final entered = Completer<void>();
      final receipt = Completer<bool>();
      final steering = composer.steerEdit((_, _) {
        entered.complete();
        return receipt.future;
      });
      await entered.future;
      final restored = create();
      addTearDown(restored.dispose);
      await restored.restore();
      working = false;
      expect(restored.observation.queue.single.text, 'Attempted direction');
      expect(restored.observation.queue.single.submissionUncertain, isTrue);
      await expectLater(
        restored.resume(
          () async => true,
          releaseServerQueue: unexpectedServerResume,
        ),
        throwsStateError,
      );
      var sends = 0;
      await restored.drain((_) async {
        sends++;
        return false;
      });
      expect(sends, 0);
      receipt.complete(true);
      expect(await steering, isTrue);
    },
  );

  test(
    'positive rejection restores the original queued entry and keeps the edit',
    () async {
      final original = 'Original ${reference.token}';
      await composer.editText(original, reference: reference);
      await composer.enqueue(original);
      await composer.editText('Separate draft');
      await composer.beginEdit(composer.observation.queue.single.id);
      composer.editQueuedText('Edited direction');
      expect(await composer.steerEdit((_, _) async => false), isFalse);
      expect(composer.observation.queue.single.text, original);
      expect(composer.observation.queue.single.references.single, reference);
      expect(composer.observation.queue.single.submissionUncertain, isFalse);
      expect(composer.observation.editText, 'Edited direction');
      expect(composer.observation.text, 'Separate draft');
      final record = await saved();
      expect(record.queuedPrompts.single.text, original);
      expect(record.queuedPrompts.single.submissionUncertain, isFalse);
      await composer.cancelEdit();
      working = false;
      await composer.resume(
        () async => true,
        releaseServerQueue: unexpectedServerResume,
      );
      var sends = 0;
      await composer.drain((_) async {
        sends++;
        return false;
      });
      expect(sends, 1);
    },
  );

  test(
    'acknowledgement retires the captured entry among identical queued texts',
    () async {
      await composer.enqueue('Same');
      await composer.enqueue('Same');
      final first = composer.observation.queue.first.id;
      final accepted = composer.observation.queue.last.id;
      await composer.beginEdit(accepted);
      expect(await composer.steerEdit((_, _) async => true), isTrue);
      expect(composer.observation.queue.single.id, same(first));
      expect(composer.observation.queue.single.submissionUncertain, isFalse);
      expect((await saved()).queuedPrompts.single.text, 'Same');
    },
  );

  test(
    'failed preflight persistence never dispatches and restores the queued entry',
    () async {
      await composer.enqueue('Original');
      await composer.editText('Separate draft');
      await composer.beginEdit(composer.observation.queue.single.id);
      composer.editQueuedText('Edited direction');
      store.failNextWrite = true;
      var dispatches = 0;
      await expectLater(
        composer.steerEdit((_, _) async {
          dispatches++;
          return true;
        }),
        throwsStateError,
      );
      expect(dispatches, 0);
      expect(composer.observation.queue.single.text, 'Original');
      expect(composer.observation.queue.single.submissionUncertain, isFalse);
      expect(composer.observation.editText, 'Edited direction');
      expect((await saved()).queuedPrompts.single.text, 'Original');
      expect((await saved()).text, 'Separate draft');
    },
  );

  test(
    'live session sync projects peer prompts, background notices by message_uid, steer submission_id, and steer_evidence (U06)',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);

      late ProfileGateway gw;
      var historyCalls = 0;
      var steerEvidenceToReturn = 'consumed';
      var seq = 1;
      List<Map<String, dynamic>> storedRows = [];

      final controller = ProfileWorkspaceController(
        connectionIdentity: 'u06-sync',
        access: ConnectionAccess(
          connection: SavedConnection(
            id: 'host',
            label: 'Host',
            host: 'localhost',
            port: 1,
            apiKey: '',
          ),
          dashboardOAuth: null,
        ),
        preferences: preferences,
        appPreferences: appPreferences,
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
                return {'offset': 0, 'limit': 50, 'total': 0, 'sessions': []};
              }
              if (endpoint.endsWith('/messages')) {
                historyCalls++;
                return {
                  'session_id': 'rt-u06',
                  'messages': storedRows,
                  'pagination': {
                    'offset': 0,
                    'limit': 50,
                    'returned': storedRows.length,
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
                case 'session.create':
                case 'session.resume':
                  final snap = {
                    ...canonicalSnapshotFields,
                    'session_id': 'rt-u06',
                    'stored_session_id': 'rt-u06',
                    'replay_epoch': 'epoch',
                    'execution_generation': 1,
                    'last_sequence': seq,
                    'status': 'running',
                    'running': true,
                    'info': {'profile_name': 'default'},
                    'pending': [
                      {
                        'admission_id': 'adm-queued-1',
                        'input_id': 'inp-q1',
                        'ref': {'session_id': 'rt-u06', 'profile_id': '/p'},
                        'sequence': 1,
                        'status': 'queued',
                        'text': 'Queued steer',
                        'execution_generation': 1,
                        'controls': ['steer', 'replace'],
                      },
                    ],
                  };
                  gw.canonical.snapshot(snap);
                  return snap;
                case 'session.steer':
                  return {
                    'status': 'queued',
                    'text': params['text'],
                    'execution_generation': 1,
                    'submission_id': 'steer-sub-42',
                  };
                case 'prompt.steer_queued':
                  throw JsonRpcError(
                    'prompt.steer_queued',
                    'already started',
                    reason: 'admission_started',
                  );
                case 'prompt.receipt':
                  return {
                    'admission_id': params['admission_id'],
                    'input_id': 'inp-q1',
                    'ref': {'session_id': 'rt-u06', 'profile_id': '/p'},
                    'sequence': 1,
                    'status': 'terminal',
                    'outcome': 'interrupted',
                    'text': 'Queued steer',
                    'execution_generation': 1,
                    'steering': true,
                    'steer_evidence': steerEvidenceToReturn,
                    'controls': [],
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
      final chat = await controller.createChat(canDispatch: () => true);

      // 1. Peer message.start projects user_text + @image:/srv/shot.png without
      // duplicating matching user_submission_id on replay.
      gw.onEvent?.call(
        StreamEvent(
          type: 'message.start',
          sessionId: 'rt-u06',
          data: {
            'turn_id': 'turn-peer-1',
            'user_text': 'Check this screenshot',
            'user_attachment_refs': ['@image:/srv/shot.png'],
            'user_submission_id': 'peer-sub-1',
            'user_prompt_deferred': true,
          },
          envelope: {
            'replay_epoch': 'epoch',
            'seq': ++seq,
            'authority_epoch': 1,
            'execution_generation': 1,
          },
        ),
      );
      // Duplicate frame with same user_submission_id is ignored.
      gw.onEvent?.call(
        StreamEvent(
          type: 'message.start',
          sessionId: 'rt-u06',
          data: {
            'turn_id': 'turn-peer-1',
            'user_text': 'Check this screenshot',
            'user_attachment_refs': ['@image:/srv/shot.png'],
            'user_submission_id': 'peer-sub-1',
          },
          envelope: {
            'replay_epoch': 'epoch',
            'seq': ++seq,
            'authority_epoch': 1,
            'execution_generation': 1,
          },
        ),
      );
      final peerRows = chat.reading.messages
          .where(
            (r) => answerMessageDisplayMetadata(r)['submission_id'] == 'peer-sub-1',
          )
          .toList();
      expect(peerRows, hasLength(1));
      final parsedPeer = UserMessageContent.fromMessage(peerRows.single);
      expect(parsedPeer.text, 'Check this screenshot');
      expect(parsedPeer.attachments.single.isImage, isTrue);
      expect(parsedPeer.attachments.single.remotePath, '/srv/shot.png');

      // 2. Live background notice painted on message.start keyed by message_uid
      // and retained distinctly across hydration.
      gw.onEvent?.call(
        StreamEvent(
          type: 'message.start',
          sessionId: 'rt-u06',
          data: {
            'turn_id': 'notice-uid-1',
            'display_kind': 'process_complete',
            'display_text': 'Background build finished.',
          },
          envelope: {
            'replay_epoch': 'epoch',
            'seq': ++seq,
            'authority_epoch': 1,
            'execution_generation': 1,
          },
        ),
      );
      gw.onEvent?.call(
        StreamEvent(
          type: 'message.start',
          sessionId: 'rt-u06',
          data: {
            'turn_id': 'notice-uid-2',
            'display_kind': 'process_complete',
            'display_text': 'Background build finished.',
          },
          envelope: {
            'replay_epoch': 'epoch',
            'seq': ++seq,
            'authority_epoch': 1,
            'execution_generation': 1,
          },
        ),
      );
      final liveNotices = chat.reading.messages
          .where((r) => r['display_kind'] == 'process_complete')
          .toList();
      expect(liveNotices, hasLength(2));
      final tok1 = chat.reading.messagePresentationId(liveNotices[0]);
      final tok2 = chat.reading.messagePresentationId(liveNotices[1]);
      expect(identical(tok1, tok2), isFalse);

      storedRows = [
        {
          'id': 10,
          'role': 'user',
          'content': 'Background build finished.',
          'display_kind': 'process_complete',
          'message_uid': 'notice-uid-1',
        },
        {
          'id': 11,
          'role': 'user',
          'content': 'Background build finished.',
          'display_kind': 'process_complete',
          'message_uid': 'notice-uid-2',
        },
      ];
      chat.reading.installSavedPage(
        ProfileHistoryPage('rt-u06', storedRows, 0, 50),
      );
      expect(
        chat.reading.messagePresentationId(chat.reading.messages[0]),
        same(tok1),
      );
      expect(
        chat.reading.messagePresentationId(chat.reading.messages[1]),
        same(tok2),
      );
      expect(readingMessageUid(chat.reading.messages[0]), 'notice-uid-1');

      // 3. Mid-turn steer records submission_id from session.steer ack.
      expect(await controller.steer(chat, 'Focus on tests'), isTrue);
      final steerRow = chat.reading.messages.last;
      expect(steerRow['display_kind'], 'steer');
      expect(
        answerMessageDisplayMetadata(steerRow)['submission_id'],
        'steer-sub-42',
      );

      // 4. Interrupted steer_evidence: 'consumed' settles quietly;
      // 'needs_confirmation' warns cleanly.
      gw.onEvent?.call(
        StreamEvent(
          type: 'session.info',
          sessionId: 'rt-u06',
          data: {
            'running': true,
            'pending': [
              {
                'admission_id': 'adm-queued-1',
                'input_id': 'inp-q1',
                'ref': {'session_id': 'rt-u06', 'profile_id': '/p'},
                'sequence': 1,
                'status': 'queued',
                'text': 'Queued steer',
                'execution_generation': 1,
                'controls': ['steer', 'replace'],
              },
            ],
          },
          envelope: {
            'replay_epoch': 'epoch',
            'seq': ++seq,
            'authority_epoch': 1,
            'execution_generation': 1,
          },
        ),
      );
      final queuedId = chat.composer.observation.queue.single.id;
      steerEvidenceToReturn = 'consumed';
      expect(await controller.steerQueuedPrompt(chat, queuedId), isTrue);

      steerEvidenceToReturn = 'needs_confirmation';
      final queuedId2 = chat.composer.observation.queue.single.id;
      await expectLater(
        controller.steerQueuedPrompt(chat, queuedId2),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Review what changed before sending it again'),
          ),
        ),
      );

      // Deferred peer prompt triggers post-settle history refresh.
      final beforeHistory = historyCalls;
      gw.onEvent?.call(
        StreamEvent(
          type: 'message.complete',
          sessionId: 'rt-u06',
          data: {'turn_id': 'turn-peer-1', 'text': 'Done'},
          envelope: {
            'replay_epoch': 'epoch',
            'seq': ++seq,
            'authority_epoch': 1,
            'execution_generation': 1,
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(historyCalls, greaterThan(beforeHistory));
    },
  );

  test(
    'attachment-aware steering enables text+attachment and attachment-only and captures text, references, and attachments atomically (M2)',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('steer-attach-');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final stagedFile = File('${tempDir.path}/diagram.txt')
        ..writeAsStringSync('diagram data');
      final attachmentService = AttachmentDraftService(
        cacheDirectoryProvider: () async => Directory('${tempDir.path}/cache'),
      );
      final session = ComposerSession(
        key: key,
        store: store,
        attachments: attachmentService,
        ensureAvailable: () {},
        acknowledgedDeletion: () => false,
        onChanged: (_) {},
        isImmediateCommand: (text) => text.startsWith('/'),
        runtime: () => ComposerRuntimeObservation(
          runtimeId: 'runtime',
          working: true,
          canSteer: true,
          attachmentBlocked: false,
          connected: true,
          automaticDrainAvailable: true,
          switching: false,
          changingAnswer: false,
          commandRunning: false,
          changingIntelligence: false,
          failedOrCancelled: false,
          historyAvailable: true,
        ),
      );
      addTearDown(session.dispose);
      await session.restore();

      await session.addFiles([(path: stagedFile.path, name: 'diagram.txt')]);

      // 1. Attachment-only steering is enabled.
      expect(session.actions().unavailable[ComposerAction.steer], isNull);

      // 2. Non-empty text + reference + staged attachment is enabled.
      final steerPrompt = 'Explain ${reference.token} with this diagram';
      await session.editText(steerPrompt, reference: reference);
      expect(session.actions().unavailable[ComposerAction.steer], isNull);

      // Slash command with staged attachment is still rejected for direct steer.
      expect(
        await session.steer('/help', (_) async {
          fail('Slash commands must not be dispatched via steer.');
        }),
        isFalse,
      );

      // 3. Rejected steer preserves text, references, and attachments.
      ComposerSteerCapture? rejectedCapture;
      final expectedRevision = session.observation.revision;
      expect(
        await session.steer(steerPrompt, (capture) async {
          rejectedCapture = capture;
          return false;
        }),
        isFalse,
      );
      expect(rejectedCapture, isNotNull);
      expect(rejectedCapture!.revision, expectedRevision);
      expect(rejectedCapture!.text, steerPrompt);
      expect(rejectedCapture!.references, [reference]);
      expect(rejectedCapture!.attachments.map((a) => a.name), ['diagram.txt']);
      expect(session.observation.text, steerPrompt);
      expect(session.observation.attachments, hasLength(1));

      // 4. Accepted steer captures atomically and clears text + attachments.
      ComposerSteerCapture? acceptedCapture;
      expect(
        await session.steer(steerPrompt, (capture) async {
          acceptedCapture = capture;
          return true;
        }),
        isTrue,
      );
      expect(acceptedCapture!.text, steerPrompt);
      expect(acceptedCapture!.references, [reference]);
      expect(acceptedCapture!.attachments.map((a) => a.name), ['diagram.txt']);
      expect(session.observation.text, isEmpty);
      expect(session.observation.references, isEmpty);
      expect(session.observation.attachments, isEmpty);
    },
  );
}
