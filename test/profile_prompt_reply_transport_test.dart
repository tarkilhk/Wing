import 'support/wing_client_identity_fixture.dart';
import 'support/canonical_gateway_fixture.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/attachment_draft_service.dart';
import 'package:wing/core/services/connection_access.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/composer_reference.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/reading_snapshot_message.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'profile_workspace_controller_test.dart' show Host;
import '../integration_test/support/roadmap_emulator_fixture.dart';

void main() {
  for (final kind in [
    'single',
    'batch',
    'sudo',
    'secret',
    'vault.unlock_prompt',
    'vault.save_login',
    'vault.code',
    'approval',
  ]) {
    test(
      '$kind reply passes strict validation over the real gateway socket',
      () async {
        final isSecure = !{'single', 'batch', 'approval'}.contains(kind);
        final inputValue = kind == 'vault.save_login'
            ? jsonEncode({
                'identifier': 'fixture@example.test',
                'password': 'dummy-fixture-value',
              })
            : kind == 'vault.code'
            ? '123 456-78'
            : 'dummy-fixture-value';
        final replyValue = kind == 'vault.code' ? '12345678' : inputValue;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final connected = Completer<WebSocket>();
        final advertised = Completer<void>();
        final replies = <Map<String, dynamic>>[];
        final secretReply = Completer<void>();
        final subscription = server.listen((request) async {
          if (!WebSocketTransformer.isUpgradeRequest(request)) {
            request.response.write(
              'window.__HERMES_SESSION_TOKEN__="fixture-token";',
            );
            await request.response.close();
            return;
          }
          final socket = await WebSocketTransformer.upgrade(request);
          connected.complete(socket);
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'method': 'event',
              'params': {
                'type': 'gateway.ready',
                'payload': {'session_authority': true},
              },
            }),
          );
          socket.listen((raw) {
            final frame = jsonDecode(raw as String) as Map<String, dynamic>;
            final method = frame['method'];
            if (method == null) {
              replies.add(frame);
              secretReply.complete();
              return;
            }
            final params = frame['params'] as Map;
            if (method == 'client.hello') {
              expect(params['capabilities'], {
                'server_requests': true,
                'client': testWingClientIdentity.wire,
              });
              socket.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': frame['id'],
                  'result': {
                    'capabilities_result': {'canonical_clarify_batch': true},
                    'per_session_replay': <Object>[],
                    'open_requests': <Object>[],
                    'skin_etag': '',
                  },
                }),
              );
              advertised.complete();
              return;
            }
            if (method == 'session.list') {
              expect(params, {'profile': 'a', 'limit': 1});
              socket.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': frame['id'],
                  'result': {'sessions': []},
                }),
              );
              return;
            }
            replies.add(frame);
            if (isSecure && method == 'request.answer') {
              socket.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': frame['id'],
                  'result': {'status': 'expired'},
                }),
              );
              secretReply.complete();
              return;
            }
            // Upstream contracts/prompt_voice.py: neither reply is session-scoped.
            final allowed = method == 'clarify.lock'
                ? {'request_id', 'question_id', 'answer', 'profile'}
                : {'id', 'result', 'profile'};
            final unknown = params.keys.where((key) => !allowed.contains(key));
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': frame['id'],
                if (unknown.isNotEmpty)
                  'error': {
                    'code': 4000,
                    'message':
                        'invalid params: ${unknown.first}: Extra inputs are not permitted',
                  }
                else
                  'result': {
                    'status': 'ok',
                    if (method == 'clarify.lock') 'remaining': [],
                  },
              }),
            );
          });
        });
        addTearDown(() async {
          await subscription.cancel();
          await server.close(force: true);
        });
        SharedPreferences.setMockInitialValues({});
        final host = Host();
        final delivered = Completer<void>();
        final secondApprovalDelivered = Completer<void>();
        final connection = SavedConnection(
          id: 'reply-transport',
          label: 'Fixture',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
        );
        final preferences = await SharedPreferences.getInstance();
        final appPreferences = AppPreferences(preferences);
        addTearDown(appPreferences.dispose);
        final controller = ProfileWorkspaceController(
          access: ConnectionAccess(
            connection: connection,
            dashboardOAuth: null,
          ),
          connectionIdentity: 'reply-transport',
          preferences: preferences,
          appPreferences: appPreferences,
          gatewayFactory: (WorkspaceScope scope) {
            final base = host.gateway(scope);
            final wire = ProfileGateway.forConnection(
              ConnectionAccess(connection: connection, dashboardOAuth: null),
              scope,

              loadClientIdentity: loadTestWingClientIdentity,
            );
            final gateway = ProfileGateway(
              loadClientIdentity: loadTestWingClientIdentity,
              scope: scope,
              discover: base.discover,
              get: base.read,
              connect: wire.connect,
              close: wire.close,
              serverResponse: wire.respondToRequest,
              rpc: (method, params) =>
                  {'clarify.lock', 'request.answer'}.contains(method)
                  ? wire.call(method, params)
                  : base.call(method, params),
            );
            wire.onEvent = (event) {
              gateway.onEvent?.call(event);
              if (event.data['request_id'] == 'queue-second' &&
                  !secondApprovalDelivered.isCompleted) {
                secondApprovalDelivered.complete();
              }
              if (!delivered.isCompleted) delivered.complete();
            };
            return gateway;
          },
        );
        addTearDown(controller.dispose);
        await controller.initialize();
        final chat = await controller.createChat(canDispatch: () => true);
        final socket = await connected.future;
        await advertised.future.timeout(const Duration(seconds: 2));
        socket.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 'srq-fixture',
            'method': kind == 'approval'
                ? 'approval'
                : isSecure
                ? kind
                : 'clarify',
            'params': {
              'session_id': chat.runtime.runtimeId,
              if (kind == 'approval') ...{
                'request_id': 'queue-fixture',
                'command': 'echo fixture',
                'choices': ['once', 'deny'],
              },
              if (kind == 'batch')
                'questions': [
                  {
                    'qid': 'q0',
                    'question': 'Which room?',
                    'choices': ['Bedroom'],
                  },
                ]
              else if (kind == 'single')
                'question': 'Which room?'
              else
                'env_var': 'FIXTURE_TOKEN',
            },
          }),
        );
        if (kind == 'approval') {
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 'srq-second',
              'method': 'approval',
              'params': {
                'session_id': chat.runtime.runtimeId,
                'request_id': 'queue-second',
                'command': 'echo second',
                'choices': ['once', 'deny'],
              },
            }),
          );
          await secondApprovalDelivered.future.timeout(
            const Duration(seconds: 2),
          );
        }
        await delivered.future.timeout(const Duration(seconds: 2));
        if (kind == 'approval') {
          expect(chat.runtime.approval?.requestId, 'queue-fixture');
          await controller.approve(
            chat,
            'once',
            requestId: chat.runtime.approval!.requestId,
          );
          expect(chat.runtime.approval?.requestId, 'queue-second');
          expect(
            (chat.runtime.approvalPosition, chat.runtime.approvalTotal),
            (2, 2),
          );
          await controller.approve(chat, 'deny', requestId: 'queue-second');
          expect(chat.runtime.approval, isNull);
        } else if (isSecure) {
          final answering = controller.respondSensitivePrompt(
            chat,
            inputValue,
            expectedRequest: chat.runtime.secureInput!,
          );
          await secretReply.future.timeout(const Duration(seconds: 2));
          expect(replies.single, {
            'jsonrpc': '2.0',
            'id': 'srq-fixture',
            'result': {'value': replyValue},
          });
          expect(chat.runtime.secureInput, isNotNull);
          expect(chat.runtime.secureResponding, isTrue);
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'method': 'event',
              'params': {
                'type': 'request.cancel',
                'sid': chat.runtime.runtimeId,
                'payload': {
                  'id': 'srq-fixture',
                  'method': 'secret',
                  'reason': 'resolved',
                },
              },
            }),
          );
          await answering;
          expect(chat.runtime.secureInput, isNull);
        } else {
          await controller.clarify(
            chat,
            'Bedroom',
            expectedRequest: chat.runtime.questions,
          );
          expect(chat.runtime.questions, isNull);
        }
        expect(replies, hasLength(kind == 'approval' ? 2 : 1));
        if (kind == 'approval') {
          expect(replies.last['params'], {
            'profile': 'a',
            'id': 'srq-second',
            'result': {'choice': 'deny'},
          });
        }
        if (isSecure) return;
        expect(
          replies.first['method'],
          kind == 'batch' ? 'clarify.lock' : 'request.answer',
        );
        expect(replies.first['params'], {
          'profile': 'a',
          if (kind == 'batch') ...{
            'request_id': 'srq-fixture',
            'question_id': 'q0',
            'answer': 'Bedroom',
          } else ...{
            'id': 'srq-fixture',
            'result': kind == 'approval'
                ? {'choice': 'once'}
                : isSecure
                ? {'value': replyValue}
                : {'answer': 'Bedroom'},
          },
        });
      },
    );
  }
  test(
    'native roadmap fixture accepts the production secure response transport',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      final fixture = RoadmapEmulatorFixture();
      final connection = SavedConnection(
        id: 'native-roadmap',
        label: 'Fixture',
        host: 'localhost',
        port: 1,
        apiKey: '',
      );
      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(connection: connection, dashboardOAuth: null),
        connectionIdentity: connection.id,
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: fixture.gateway,
      );
      addTearDown(controller.dispose);
      addTearDown(appPreferences.dispose);
      await controller.initialize();
      final chat = await controller.createChat(canDispatch: () => true);
      fixture.requestVaultUnlock(
        chat.key.workspace.profileName,
        chat.runtime.runtimeId,
      );
      expect(chat.runtime.secureInput?.requestId, 'roadmap-vault-unlock');
      await controller.respondSensitivePrompt(
        chat,
        'synthetic-vault-secret',
        expectedRequest: chat.runtime.secureInput!,
      );
      expect(chat.runtime.secureInput, isNull);
      expect(fixture.sensitiveResponses.single, {
        'id': 'roadmap-vault-unlock',
        'result': {'value': 'synthetic-vault-secret'},
      });
    },
  );

  test(
    'explicit attachment negotiation (C1), direct large HTTP media staging (H6), attachment-aware slash.exec (H4), and quote-reply transport (U14, U15)',
    () async {
      expect(isSupportedAttachmentAudioName('memo.m4a'), isTrue);
      expect(isSupportedAttachmentAudioName('voice.opus'), isTrue);
      expect(isSupportedAttachmentVideoName('demo.mp4'), isTrue);
      expect(isSupportedAttachmentMediaName('notes.pdf'), isFalse);
      expect(inferAttachmentMediaType('memo.m4a'), 'audio/mp4');
      expect(inferAttachmentMediaType('clip.mkv'), 'video/x-matroska');

      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);

      final tmpDir = await Directory.systemTemp.createTemp('wing_u14_u15_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final cacheDir = Directory('${tmpDir.path}/cache')..createSync();
      final smallAudio = File('${tmpDir.path}/note.m4a')
        ..writeAsBytesSync(List<int>.filled(64, 7));
      final largeVideo = File('${tmpDir.path}/large.mp4')
        ..writeAsBytesSync(List<int>.filled(maxInlineMediaAttachBytes + 1024, 3));
      final fallbackAudio = File('${tmpDir.path}/fallback.mp3')
        ..writeAsBytesSync(List<int>.filled(32, 9));
      final reviewClip = File('${tmpDir.path}/review.m4a')
        ..writeAsBytesSync(List<int>.filled(48, 5));

      final rpcCalls = <(String, Map<String, dynamic>)>[];
      final postCalls = <(String, Map<String, dynamic>)>[];
      var rejectMediaMethods = false;
      var canonicalAttachmentsNegotiated = false;
      final serverStagedImages = <Map<String, dynamic>>[];
      final deliveredPlainSubmitMedia = <List<Map<String, dynamic>>>[];
      var reviewAttachmentsUsed = true;
      var refuseReviewAttachments = false;
      var aroundRowIds = <int>[];
      late ProfileGateway gw;

      final controller = ProfileWorkspaceController(
        connectionIdentity: 'u14-u15-test',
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
        attachmentService: AttachmentDraftService(
          cacheDirectoryProvider: () async => cacheDir,
        ),
        gatewayFactory: (WorkspaceScope scope) {
          gw = ProfileGateway(
            loadClientIdentity: loadTestWingClientIdentity,
            scope: scope,
            discover: () async => const ProfileDiscovery(
              profiles: [HermesProfile(name: 'default')],
              currentName: 'default',
              activeName: 'default',
            ),
            post: (endpoint, body) async {
              postCalls.add((endpoint, Map<String, dynamic>.from(body)));
              return {
                'ok': true,
                'path': '/srv/images/uploaded_large.mp4',
                'name': 'uploaded_large.mp4',
                'bytes': maxInlineMediaAttachBytes + 1024,
                'mime_type': 'video/mp4',
              };
            },
            get: (endpoint, query) async {
              if (endpoint == 'sessions') {
                return {'offset': 0, 'limit': 50, 'total': 0, 'sessions': []};
              }
              if (endpoint.endsWith('/messages/around')) {
                final around = int.parse(query['row_id']!);
                aroundRowIds.add(around);
                return {
                  'session_id': 'rt-u14',
                  'messages': [
                    {'id': around, 'role': 'assistant', 'content': 'Original answer'},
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
                  'session_id': 'rt-u14',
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
                case 'runtime.describe':
                  // Stock Hermes session_controls.py:783 refuses non-empty params.
                  expect(params, isEmpty);
                  canonicalAttachmentsNegotiated = true;
                  return {
                    'instance_id': 'inst-1',
                    'profile_id': '/p',
                    'authority_epoch': 1,
                    'capabilities': ['slash-exec-attachments-v1'],
                  };
                case 'projects.tree':
                  return {'projects': []};
                case 'session.create':
                case 'session.resume':
                  final snap = {
                    ...canonicalSnapshotFields,
                    'session_id': 'rt-u14',
                    'stored_session_id': 'rt-u14',
                    'replay_epoch': 'epoch',
                    'execution_generation': 1,
                    'last_sequence': 1,
                    'status': 'idle',
                    'running': false,
                    'info': {'profile_name': 'default'},
                  };
                  gw.canonical.snapshot(snap);
                  return snap;
                case 'media.attach_bytes':
                  if (rejectMediaMethods) {
                    throw JsonRpcError(
                      'media.attach_bytes',
                      'Method not found',
                      code: -32601,
                      reason: 'method_not_found',
                    );
                  }
                  final staged = {
                    'path': '/srv/images/staged_${params['filename']}',
                    'mime': 'audio/mp4',
                  };
                  // Mirror stock Hermes session_images.py:21!
                  if (!canonicalAttachmentsNegotiated) {
                    serverStagedImages.add(staged);
                  }
                  return {
                    'attached': true,
                    'kind': 'audio',
                    'path': staged['path'],
                    'mime': staged['mime'],
                  };
                case 'media.attach':
                  fail(
                    'Canonical sessions must never call legacy sidecar media.attach',
                  );
                case 'file.attach':
                  return {
                    'attached': true,
                    'ref_text': '@file:/srv/uploads/${params['name']}',
                  };
                case 'commands.catalog':
                  return {
                    'pairs': [
                      ['/btw', 'Side question'],
                      ['/review', 'Review code'],
                      ['/refine', 'Refine session'],
                      ['/status', 'Show status'],
                    ],
                    'commands': {
                      '/btw': {'desktop': 'exec'},
                      '/review': {'desktop': 'exec'},
                      '/refine': {'desktop': 'exec'},
                      '/status': {'desktop': 'exec'},
                    },
                    'warning': '',
                  };
                case 'command.dispatch':
                  if (params['name'] == 'review' ||
                      params['name'] == 'refine') {
                    fail(
                      'Attachment-bearing /${params['name']} must call '
                      'slash.exec directly without preliminary command.dispatch',
                    );
                  }
                  return {'type': 'exec', 'output': 'All green'};
                case 'slash.exec':
                  final cmd = (params['command'] as String? ?? '').trim();
                  if (cmd.startsWith('/review') || cmd.startsWith('/refine')) {
                    if (refuseReviewAttachments) {
                      throw JsonRpcError(
                        'slash.exec',
                        '/review does not take attachments',
                        code: 4001,
                        reason: 'invalid_params',
                      );
                    }
                    return {
                      'type': 'exec',
                      'output': reviewAttachmentsUsed
                          ? 'Review started.'
                          : 'Nothing to review yet.',
                      'attachments_used': reviewAttachmentsUsed,
                    };
                  }
                  return {'type': 'exec', 'output': 'Status OK'};
                case 'prompt.btw':
                  return {'task_id': 'side-1'};
                case 'prompt.submit':
                  if (params['attachments'] == null) {
                    // Mirror stock Hermes session_controls.py:1209!
                    deliveredPlainSubmitMedia.add(
                      canonicalAttachmentsNegotiated
                          ? const []
                          : List<Map<String, dynamic>>.from(serverStagedImages),
                    );
                  }
                  return {
                    'admission_id': 'adm-${rpcCalls.length}',
                    'input_id': params['submission_id'],
                    'ref': {'session_id': 'rt-u14', 'profile_id': '/p'},
                    'sequence': rpcCalls.length,
                    'status': params['queued'] == true ? 'queued' : 'started',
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
      final chat = await controller.createChat(canDispatch: () => true);

      // 1. C1 + U14 + U15: runtime.describe negotiates explicit attachments
      // before staging media.attach_bytes; side question with clip followed by
      // plain text-only prompt.submit never leaks staged media.
      await controller.addAttachments(chat, [
        (path: smallAudio.path, name: 'confidential.m4a'),
      ]);
      await chat.composer.editText('/btw summarize this recording');
      await controller.send(chat);
      final describeIdx = rpcCalls.indexWhere((c) => c.$1 == 'runtime.describe');
      final attachIdx = rpcCalls.indexWhere((c) => c.$1 == 'media.attach_bytes');
      expect(describeIdx, greaterThanOrEqualTo(0));
      expect(attachIdx, greaterThan(describeIdx));
      expect(rpcCalls.any((c) => c.$1 == 'prompt.btw'), isTrue);
      expect(chat.composer.observation.text, isEmpty);
      expect(chat.composer.observation.attachments, isEmpty);
      expect(serverStagedImages, isEmpty);

      // Next plain text-only prompt omits `attachments` and receives zero leaked media.
      const quote = MessageReplyQuote(
        author: 'assistant',
        excerpt: 'Original answer excerpt',
        rowId: 77,
      );
      controller.setReplyingTo(chat, quote);
      expect(controller.replyingTo(chat), quote);
      chat.composer.editText('Plain follow-up');
      await controller.send(chat);

      expect(controller.replyingTo(chat), isNull);
      final submit1 = rpcCalls.lastWhere((c) => c.$1 == 'prompt.submit').$2;
      expect(submit1.containsKey('attachments'), isFalse);
      expect(deliveredPlainSubmitMedia.single, isEmpty);
      expect(submit1['reply_to'], quote.toJson());
      final optimisticRow = chat.reading.messages.lastWhere(
        (m) => m['role'] == 'user',
      );
      expect(MessageReplyQuote.fromRow(optimisticRow), quote);

      // Settle turn so next sends run immediately.
      chat.reading.retireReply();
      gw.onEvent?.call(
        StreamEvent(
          type: 'turn.end',
          sessionId: 'rt-u14',
          data: {'text': 'Heard it.'},
          envelope: {'replay_epoch': 'epoch', 'seq': 2},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // 2. H6: Large video (> 4 MiB) uploads via POST /api/chat/media-upload
      // and submits directly in prompt.submit `attachments` with NO media.attach!
      await controller.addAttachments(chat, [
        (path: largeVideo.path, name: 'large.mp4'),
      ]);
      chat.composer.editText('Watch this');
      await controller.send(chat);
      expect(
        postCalls.any((c) => c.$1.startsWith('chat/media-upload')),
        isTrue,
      );
      expect(rpcCalls.any((c) => c.$1 == 'media.attach'), isFalse);
      final submit2 = rpcCalls.lastWhere((c) => c.$1 == 'prompt.submit').$2;
      expect(submit2['attachments'], [
        {'path': '/srv/images/uploaded_large.mp4', 'mime': 'video/mp4'},
      ]);

      gw.onEvent?.call(
        StreamEvent(
          type: 'turn.end',
          sessionId: 'rt-u14',
          data: {'text': 'Watched.'},
          envelope: {'replay_epoch': 'epoch', 'seq': 3},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // 3. H4: Attachment-aware slash.exec for /review and /refine honoring
      // attachments_used + refusal + non-attachment /status retention.
      await controller.addAttachments(chat, [
        (path: reviewClip.path, name: 'review.m4a'),
      ]);
      // Output-only non-attachment command retains staged attachment in composer.
      chat.composer.editText('/status');
      await controller.send(chat);
      expect(chat.composer.observation.attachments, hasLength(1));

      // /review returning attachments_used: false keeps attachment in composer.
      reviewAttachmentsUsed = false;
      chat.composer.editText('/review check timing');
      await controller.send(chat);
      final reviewUnusedCall = rpcCalls.lastWhere((c) => c.$1 == 'slash.exec').$2;
      expect(reviewUnusedCall['command'], '/review check timing');
      expect(reviewUnusedCall['attachments'], [
        {'path': '/srv/images/staged_review.m4a', 'mime': 'audio/mp4'},
      ]);
      expect(chat.composer.observation.attachments, hasLength(1));
      expect(chat.composer.observation.queue, isEmpty);

      // /review refusal keeps attachment in composer and does not strand sends.
      refuseReviewAttachments = true;
      chat.composer.editText('/review refused');
      await controller.send(chat);
      expect(chat.composer.observation.attachments, hasLength(1));
      expect(chat.composer.observation.queue, isEmpty);

      // /review returning attachments_used: true consumes attachment AND clears text cleanly.
      refuseReviewAttachments = false;
      reviewAttachmentsUsed = true;
      chat.composer.editText('/review now');
      await controller.send(chat);
      final reviewUsedCall = rpcCalls.lastWhere((c) => c.$1 == 'slash.exec').$2;
      expect(reviewUsedCall['attachments'], [
        {'path': '/srv/images/staged_review.m4a', 'mime': 'audio/mp4'},
      ]);
      expect(chat.composer.observation.attachments, isEmpty);
      expect(chat.composer.observation.text, isEmpty);
      expect(chat.composer.observation.queue, isEmpty);

      // Fallback to file.attach when server returns -32601 on media.attach_bytes;
      // /refine passes empty attachments: [] alongside @file: ref in command text.
      rejectMediaMethods = true;
      await controller.addAttachments(chat, [
        (path: fallbackAudio.path, name: 'fallback.mp3'),
      ]);
      chat.composer.editText('/refine focus');
      await controller.send(chat);
      expect(rpcCalls.any((c) => c.$1 == 'file.attach'), isTrue);
      final refineCall = rpcCalls.lastWhere((c) => c.$1 == 'slash.exec').$2;
      expect(refineCall['command'], contains('@file:/srv/uploads/fallback.mp3'));
      expect(refineCall['attachments'], isEmpty);
      expect(chat.composer.observation.attachments, isEmpty);

      // 4. jumpToMessage loads off-window row via /messages/around.
      expect(await controller.jumpToMessage(chat, rowId: 77), isNull);
      expect(aroundRowIds, [77]);

      // 5. ProfileGateway.replaceQueuedPrompt forwards reply_to.
      final capturedReplace = <Map<String, dynamic>>[];
      final directGw = ProfileGateway(
        scope: WorkspaceScope(
          connectionId: 'c',
          connectionIdentity: 'ci',
          profileName: 'default',
        ),
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'default')],
          currentName: 'default',
          activeName: 'default',
        ),
        get: (_, _) async => {},
        rpc: (method, params) async {
          if (method == 'prompt.replace_queued') {
            capturedReplace.add(Map<String, dynamic>.from(params));
            return {
              'admission_id': 'adm-new',
              'input_id': params['submission_id'],
              'ref': {'session_id': 's1', 'profile_id': '/p'},
              'sequence': 2,
              'status': 'queued',
              'text': params['text'],
              'execution_generation': 1,
              'controls': ['steer', 'replace'],
            };
          }
          return {};
        },
      );
      await directGw.replaceQueuedPrompt(
        sessionId: 's1',
        admissionId: 'adm-old',
        submissionId: 'sub-2',
        text: 'Updated reply',
        replyTo: quote,
      );
      expect(capturedReplace.single['reply_to'], quote.toJson());
    },
  );

  test(
    'side-question and steering lifecycles settle exactly once on pre-dispatch errors, post-dispatch timeouts, and missing task_id (H5)',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);

      final tmpDir = await Directory.systemTemp.createTemp('wing_h5_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final cacheDir = Directory('${tmpDir.path}/cache')..createSync();
      final clip = File('${tmpDir.path}/clip.m4a')
        ..writeAsBytesSync(List<int>.filled(32, 4));

      var sideMode = 'timeout';
      var steerMode = 'timeout';
      var refLookupFails = false;
      late ProfileGateway gw;

      final controller = ProfileWorkspaceController(
        connectionIdentity: 'h5-test',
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
        attachmentService: AttachmentDraftService(
          cacheDirectoryProvider: () async => cacheDir,
        ),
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
                return {
                  'session_id': 'rt-h5',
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
                case 'runtime.describe':
                  return {'capabilities': ['slash-exec-attachments-v1']};
                case 'projects.tree':
                  return {'projects': []};
                case 'session.create':
                case 'session.resume':
                  final snap = {
                    ...canonicalSnapshotFields,
                    'session_id': 'rt-h5',
                    'stored_session_id': 'rt-h5',
                    'replay_epoch': 'epoch',
                    'execution_generation': 1,
                    'last_sequence': 1,
                    'status': 'idle',
                    'running': false,
                    'info': {'profile_name': 'default'},
                  };
                  gw.canonical.snapshot(snap);
                  return snap;
                case 'media.attach_bytes':
                  return {
                    'attached': true,
                    'kind': 'audio',
                    'path': '/srv/images/staged_clip.m4a',
                    'mime': 'audio/mp4',
                  };
                case 'commands.catalog':
                  return {
                    'pairs': [
                      ['/btw', 'Side question'],
                    ],
                    'commands': {},
                    'warning': '',
                  };
                case 'session.context_breakdown':
                  if (refLookupFails) {
                    throw StateError('Reference lookup crashed');
                  }
                  return {};
                case 'prompt.btw':
                  if (sideMode == 'timeout') {
                    throw JsonRpcError(
                      'prompt.btw',
                      'Timeout',
                      reason: 'request_timeout',
                    );
                  }
                  if (sideMode == 'missing_task_id') {
                    return {'ok': true};
                  }
                  return {'task_id': 'side-ok'};
                case 'session.steer':
                  if (steerMode == 'timeout') {
                    throw JsonRpcError(
                      'session.steer',
                      'Timeout',
                      reason: 'request_timeout',
                    );
                  }
                  if (steerMode == 'refused') {
                    throw JsonRpcError(
                      'session.steer',
                      'invalid params',
                      code: 4001,
                      reason: 'invalid_params',
                    );
                  }
                  return {'status': 'queued', 'submission_id': 'steer-ok'};
                case 'prompt.submit':
                  return {
                    'admission_id': 'adm-1',
                    'input_id': params['submission_id'],
                    'ref': {'session_id': 'rt-h5', 'profile_id': '/p'},
                    'sequence': 2,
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
      final chat = await controller.createChat(canDispatch: () => true);

      // 1. Pre-dispatch error during reference preparation settles definitelyUnsent,
      // retains the draft attachment, and never pollutes or pauses the prompt queue.
      refLookupFails = true;
      await controller.addAttachments(chat, [
        (path: clip.path, name: 'clip.m4a'),
      ]);
      await chat.composer.editText(
        '/btw @file:/work/missing.txt explain',
        reference: const ComposerReference(
          kind: ComposerReferenceKind.file,
          token: '@file:/work/missing.txt',
          target: '/work/missing.txt',
        ),
      );
      await controller.send(chat);
      expect(chat.composer.observation.sending, isFalse);
      expect(chat.composer.observation.queue, isEmpty);
      expect(chat.composer.observation.paused, isFalse);
      expect(chat.composer.observation.submissionUncertain, isFalse);
      expect(chat.composer.observation.attachments, hasLength(1));
      refLookupFails = false;

      // 2. Missing task_id on prompt.btw settles as uncertain on the draft
      // (NEVER accepted and NEVER stuck in the prompt queue).
      sideMode = 'missing_task_id';
      await chat.composer.editText('/btw missing ack');
      await controller.send(chat);
      expect(chat.composer.observation.sending, isFalse);
      expect(chat.composer.observation.queue, isEmpty);
      expect(chat.composer.observation.paused, isFalse);
      expect(chat.composer.observation.submissionUncertain, isTrue);
      expect(chat.composer.observation.attachments, hasLength(1));

      // 3. Post-dispatch timeout on prompt.btw settles as uncertain without
      // inserting a non-deletable item into the prompt queue.
      sideMode = 'timeout';
      await chat.composer.editText('/btw timed out question');
      await controller.send(chat);
      expect(chat.composer.observation.sending, isFalse);
      expect(chat.composer.observation.queue, isEmpty);
      expect(chat.composer.observation.paused, isFalse);
      expect(chat.composer.observation.submissionUncertain, isTrue);
      expect(chat.composer.observation.attachments, hasLength(1));
      // Removing the retained attachment + editing clears uncertainty cleanly.
      await chat.composer.removeAttachment(
        chat.composer.observation.attachments.single.id,
      );
      await controller.reconnect(controller.current!.scope);

      // 4. Steer timeout with attachment settles as uncertain on the draft
      // (leaving composer unstranded and prompt queue unpaused).
      await chat.composer.editText('Start turn to steer');
      await controller.send(chat);
      steerMode = 'timeout';
      await controller.addAttachments(chat, [
        (path: clip.path, name: 'clip.m4a'),
      ]);
      await expectLater(
        controller.steer(chat, 'steer with clip'),
        throwsA(isA<JsonRpcError>()),
      );
      expect(chat.composer.observation.sending, isFalse);
      expect(chat.composer.observation.steering, isFalse);
      expect(chat.composer.observation.queue, isEmpty);
      expect(chat.composer.observation.paused, isFalse);
      expect(chat.composer.observation.submissionUncertain, isTrue);
      expect(chat.composer.observation.attachments, hasLength(1));
    },
  );

  test(
    'queued reply preserves QueuedPromptDraft.replyTo across editing and dispatch (M4)',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);

      final submittedPayloads = <Map<String, dynamic>>[];
      late ProfileGateway gw;

      final controller = ProfileWorkspaceController(
        connectionIdentity: 'm4-test',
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
                return {
                  'session_id': 'rt-m4',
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
                case 'session.create':
                case 'session.resume':
                  final snap = {
                    ...canonicalSnapshotFields,
                    'session_id': 'rt-m4',
                    'stored_session_id': 'rt-m4',
                    'replay_epoch': 'epoch',
                    'execution_generation': 1,
                    'last_sequence': 1,
                    'status': 'running',
                    'running': true,
                    'info': {'profile_name': 'default'},
                  };
                  gw.canonical.snapshot(snap);
                  return snap;
                case 'prompt.submit':
                  submittedPayloads.add(Map<String, dynamic>.from(params));
                  return {
                    'admission_id': 'adm-q-${submittedPayloads.length}',
                    'input_id': params['submission_id'],
                    'ref': {'session_id': 'rt-m4', 'profile_id': '/p'},
                    'sequence': submittedPayloads.length + 1,
                    'status': 'queued',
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
      final chat = await controller.createChat(canDispatch: () => true);

      const quote = MessageReplyQuote(
        author: 'assistant',
        excerpt: 'Quoted line for queued reply',
        rowId: 55,
      );
      // Pause queue so the queued reply stays local while we edit it.
      await chat.composer.pause();
      controller.setReplyingTo(chat, quote);
      await chat.composer.editText('Queued follow-up');
      await controller.queuePrompt(chat, 'Queued follow-up');
      expect(controller.replyingTo(chat), isNull);
      final queuedId = chat.composer.observation.queue.single.id;
      expect(chat.composer.queuedReplyTo(queuedId), quote);

      // Edit the queued reply locally and confirm replyTo is retained.
      await controller.beginQueuedPromptEdit(chat, queuedId);
      controller.updateQueuedPromptEdit(chat, 'Edited queued follow-up');
      await controller.saveQueuedPromptEdit(chat);
      expect(chat.composer.queuedReplyTo(queuedId), quote);

      // Resume queue and verify prompt.submit forwards reply_to!
      await controller.resumeQueue(chat);
      expect(submittedPayloads, hasLength(1));
      expect(submittedPayloads.single['text'], 'Edited queued follow-up');
      expect(submittedPayloads.single['reply_to'], quote.toJson());
    },
  );
}
