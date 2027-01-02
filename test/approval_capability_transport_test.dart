import 'support/canonical_gateway_fixture.dart';
import 'support/wing_client_identity_fixture.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/services/canonical_session_protocol.dart';

void main() {
  test(
    'hello gap fences raced live messages and private requests until snapshot',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final owner = CanonicalSessionProtocol();
      final observed = <String>[];
      final accepted = <String>[];
      final restored = Completer<void>();
      WebSocket? peer;
      Map<String, dynamic> delta() => {
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': 'message.delta',
          'session_id': 'runtime',
          'seq': 11,
          'replay_epoch': 'new-epoch',
          'payload': {'text': 'After the gap'},
        },
      };
      Map<String, dynamic> request(String method) => {
        'jsonrpc': '2.0',
        'id': 'request-$method',
        'method': method,
        'params': {'session_id': 'runtime', 'prompt': 'QA request'},
      };
      void publishHeld(WebSocket socket) {
        socket.add(jsonEncode(delta()));
        socket.add(jsonEncode(request('approval')));
        socket.add(jsonEncode(request('secret')));
      }

      final subscription = server.transform(WebSocketTransformer()).listen((
        socket,
      ) {
        peer = socket;
        announceTestGatewayReady(socket);
        socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map;
          expect(frame['method'], 'client.hello');
          publishHeld(socket);
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'result': {
                'capabilities_result': {'canonical_clarify_batch': true},
                'skin_etag': '',
                'open_requests': [],
                'per_session_replay': [
                  {
                    'session_id': 'runtime',
                    'error': null,
                    'replay_epoch': 'new-epoch',
                    'latest_seq': 10,
                    'events': [],
                    'snapshot_required': true,
                    'truncated': false,
                  },
                ],
              },
            }),
          );
        });
      });
      final client =
          WsClient(
              'http://127.0.0.1:${server.port}',
              clientIdentity: testWingClientIdentity,
              replayCursors: {
                'runtime': (
                  sequence: 9,
                  epoch: 'old-epoch',
                  profile: 'personal',
                ),
              },
            )
            ..onStreamEvent = (event) {
              observed.add(event.type);
              if (owner.event(event)) {
                accepted.add(event.type);
                if (accepted.length == 3 && !restored.isCompleted) {
                  restored.complete();
                }
              }
            };
      addTearDown(() async {
        client.close();
        await peer?.close();
        await subscription.cancel();
        await server.close(force: true);
      });
      await client.connect();
      await client.helloReady;
      expect(observed, [
        'session.replay_gap',
        'approval',
        'secret',
        'message.delta',
      ]);
      expect(accepted, isEmpty);
      expect(owner.needsSnapshot('runtime'), isTrue);
      expect(owner.session('runtime'), isNull);
      expect(
        owner.snapshot({
          'session_id': 'runtime',
          'revision': 1,
          'execution_generation': 1,
          'authority_epoch': 1,
          'replay_epoch': 'new-epoch',
          'last_sequence': 10,
          'subscription_id': 'new-subscription',
          'pending': [],
        }),
        isTrue,
      );
      expect(owner.needsSnapshot('runtime'), isFalse);
      publishHeld(peer!);
      await restored.future.timeout(const Duration(seconds: 2));
      expect(accepted, ['message.delta', 'approval', 'secret']);
    },
  );

  test(
    'unsupported server requests receive a terminal JSON-RPC error',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final reply = Completer<Map<String, dynamic>>();
      WebSocket? peer;
      final subscription = server.transform(WebSocketTransformer()).listen((
        socket,
      ) {
        announceTestGatewayReady(socket);
        peer = socket;
        socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          if (frame['method'] == 'client.hello') {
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
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': 'srq-desktop-only',
                'method': 'fixture.desktop_only',
                'params': {'session_id': 'runtime'},
              }),
            );
          } else if (frame['id'] == 'srq-desktop-only') {
            reply.complete(frame);
          }
        });
      });
      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        clientIdentity: testWingClientIdentity,
      );
      addTearDown(() async {
        client.close();
        await peer?.close();
        await subscription.cancel();
        await server.close(force: true);
      });
      await client.connect();
      final frame = await reply.future.timeout(const Duration(seconds: 2));
      expect(frame['id'], 'srq-desktop-only');
      expect(frame['error']['code'], -32601);
      expect(frame, isNot(contains('result')));
    },
  );

  test(
    'every socket advertises request support before a turn can need approval',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      var opened = Completer<WebSocket>();
      final announcements = <Map<String, dynamic>>[];
      final subscription = server.transform(WebSocketTransformer()).listen((
        socket,
      ) {
        opened.complete(socket);
        sockets.add(socket);
        var answersRequests = false;
        socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          if (frame['method'] == 'client.hello') {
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
            announcements.add(frame);
            answersRequests =
                frame['params']['capabilities']['server_requests'] == true;
            return;
          }
          // Stock server_requests.send_async withdraws approvals without sending
          // them when this specific transport has not advertised support.
          if (answersRequests) {
            for (final id in ['one', 'two']) {
              socket.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': 'srq-$id',
                  'method': 'approval',
                  'params': {
                    'session_id': 'runtime',
                    'request_id': 'queue-$id',
                    'command': 'echo $id',
                    'choices': ['once', 'deny'],
                  },
                }),
              );
            }
          }
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'result': {'requests_delivered': answersRequests},
            }),
          );
        });
      });
      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        clientIdentity: testWingClientIdentity,
      );
      addTearDown(() async {
        client.close();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });
      for (var connection = 0; connection < 2; connection++) {
        final approvals = <StreamEvent>[];
        client.onStreamEvent = approvals.add;
        // An observer can submit immediately: negotiation must precede even it.
        final response = Completer<Map<String, dynamic>>();
        client.onConnectionChanged = (connected) {
          if (connected) {
            response.complete(
              client.send('prompt.submit', {
                'session_id': 'runtime',
                'text': 'fixture',
              }),
            );
          }
        };
        final connecting = client.connect();
        final peer = await opened.future;
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(announcements, hasLength(connection));
        expect(response.isCompleted, isFalse);
        announceTestGatewayReady(peer);
        await connecting;
        final result = await response.future;
        await client.helloReady;
        expect(client.canonicalClarifyBatch, isTrue);
        expect(
          result['result']['requests_delivered'],
          isTrue,
          reason: 'Hermes must not withdraw the approvals as unanswerable',
        );
        expect(approvals.map((e) => e.data['request_id']), [
          'queue-one',
          'queue-two',
        ]);
        expect(announcements, hasLength(connection + 1));
        expect(announcements.last['params']['capabilities'], {
          'server_requests': true,
          'control_refusal_generation': true,
          'client': testWingClientIdentity.wire,
        });
        client.close();
        opened = Completer<WebSocket>();
      }
    },
  );

  test(
    'hello restores scoped replay before raced live frames and one request',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final calls = <String>[];
      final events = <StreamEvent>[];
      WebSocket? peer;
      Map<String, dynamic> event(int seq) => {
        'type': 'message.delta',
        'session_id': 'runtime',
        'seq': seq,
        'replay_epoch': 'epoch-a',
        'payload': {'text': 'part-$seq'},
      };
      final request = {
        'id': 'srq-one',
        'method': 'clarify',
        'params': {'session_id': 'runtime', 'prompt': 'Choose'},
      };
      final subscription = server.transform(WebSocketTransformer()).listen((
        socket,
      ) {
        peer = socket;
        announceTestGatewayReady(socket);
        socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          calls.add(frame['method'] as String);
          expect(frame['params'], {
            'capabilities': {
              'server_requests': true,
              'control_refusal_generation': true,
              'client': testWingClientIdentity.wire,
            },
            'watermarks': {'runtime': 4},
            'session_epochs': {'runtime': 'epoch-a'},
            'session_profiles': {'runtime': 'personal'},
          });
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'method': 'event',
              'params': event(6),
            }),
          );
          socket.add(jsonEncode({'jsonrpc': '2.0', ...request}));
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'result': {
                'capabilities_result': {'canonical_clarify_batch': true},
                'skin_etag': 'skin',
                'per_session_replay': [
                  {
                    'session_id': 'runtime',
                    'replay_epoch': 'epoch-a',
                    'latest_seq': 6,
                    'events': [event(5), event(6)],
                    'truncated': false,
                    'snapshot_required': false,
                    'error': null,
                  },
                ],
                'open_requests': [request],
              },
            }),
          );
        });
      });
      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        clientIdentity: testWingClientIdentity,
        replayCursors: {
          'runtime': (sequence: 4, epoch: 'epoch-a', profile: 'personal'),
        },
      )..onStreamEvent = events.add;
      addTearDown(() async {
        client.close();
        await peer?.close();
        await subscription.cancel();
        await server.close(force: true);
      });
      await client.connect();
      await client.helloReady;
      expect(calls, ['client.hello']);
      expect(
        events
            .where((e) => e.type == 'message.delta')
            .map((e) => e.envelope['seq']),
        [5, 6],
      );
      expect(events.where((e) => e.type == 'clarify'), hasLength(1));
      expect(client.restoredReplayCursors['runtime']?.sequence, 6);
    },
  );

  test(
    'hello isolates gone and replaced sessions from a healthy replay',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final events = <StreamEvent>[];
      WebSocket? peer;
      final subscription = server.transform(WebSocketTransformer()).listen((
        socket,
      ) {
        peer = socket;
        announceTestGatewayReady(socket);
        socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map;
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'result': {
                'capabilities_result': {},
                'skin_etag': '',
                'open_requests': [],
                'per_session_replay': [
                  {'session_id': 'gone', 'error': 'not_found'},
                  {
                    'session_id': 'replaced',
                    'error': null,
                    'replay_epoch': 'new-epoch',
                    'latest_seq': 1,
                    'events': [],
                    'snapshot_required': true,
                    'truncated': false,
                  },
                  {
                    'session_id': 'healthy',
                    'error': null,
                    'replay_epoch': 'epoch',
                    'latest_seq': 3,
                    'events': [],
                    'snapshot_required': false,
                    'truncated': false,
                  },
                ],
              },
            }),
          );
        });
      });
      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        clientIdentity: testWingClientIdentity,
        replayCursors: {
          for (final id in ['gone', 'replaced', 'healthy'])
            id: (sequence: 3, epoch: 'epoch', profile: 'personal'),
        },
      )..onStreamEvent = events.add;
      addTearDown(() async {
        client.close();
        await peer?.close();
        await subscription.cancel();
        await server.close(force: true);
      });
      await client.connect();
      await client.helloReady;
      expect(client.retiredReplaySessions, {'gone', 'replaced'});
      expect(client.restoredReplayCursors.keys, ['healthy']);
      expect(events, hasLength(1));
      expect(events.single.type, 'session.replay_gap');
      expect(events.single.sessionId, 'replaced');
    },
  );

  test(
    'hello restores coalesced delta replay runs without treating seq jumps as gaps',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final events = <StreamEvent>[];
      WebSocket? peer;
      Map<String, dynamic> event(
        String type,
        int seq,
        Map<String, dynamic> payload,
      ) => {
        'type': type,
        'session_id': 'runtime',
        'seq': seq,
        'replay_epoch': 'epoch-a',
        'payload': payload,
      };
      final subscription = server.transform(WebSocketTransformer()).listen((
        socket,
      ) {
        peer = socket;
        announceTestGatewayReady(socket);
        socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'result': {
                'capabilities_result': {'canonical_clarify_batch': true},
                'skin_etag': '',
                'open_requests': <Object>[],
                'per_session_replay': [
                  {
                    'session_id': 'runtime',
                    'error': null,
                    'replay_epoch': 'epoch-a',
                    'latest_seq': 161,
                    'events': [
                      event('message.start', 5, {'turn_id': 't1'}),
                      event('reasoning.delta', 18, {'text': 'joined thinking'}),
                      event('message.delta', 140, {
                        'text': 'joined reply text',
                        'turn_id': 't1',
                        'segment': 0,
                        'offset': 0,
                      }),
                      event('tool.start', 141, {'tool_id': 'call-1'}),
                      event('agent.terminal.output', 160, {
                        'chunk': 'joined stdout',
                      }),
                      event('message.complete', 161, {'turn_id': 't1'}),
                    ],
                    'truncated': false,
                    'snapshot_required': false,
                  },
                ],
              },
            }),
          );
        });
      });
      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        clientIdentity: testWingClientIdentity,
        replayCursors: {
          'runtime': (sequence: 4, epoch: 'epoch-a', profile: 'butler'),
        },
      )..onStreamEvent = events.add;
      addTearDown(() async {
        client.close();
        await peer?.close();
        await subscription.cancel();
        await server.close(force: true);
      });
      await client.connect();
      await client.helloReady;
      expect(events.map((e) => (e.type, e.envelope['seq'])), [
        ('message.start', 5),
        ('reasoning.delta', 18),
        ('message.delta', 140),
        ('tool.start', 141),
        ('agent.terminal.output', 160),
        ('message.complete', 161),
      ]);
      expect(client.retiredReplaySessions, isEmpty);
      expect(client.restoredReplayCursors['runtime']?.sequence, 161);
    },
  );

  test(
    'hello degrades non-coalesced gaps, short windows, and paged windows to replay_gap without failing healthy sessions',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final events = <StreamEvent>[];
      WebSocket? peer;
      final subscription = server.transform(WebSocketTransformer()).listen((
        socket,
      ) {
        peer = socket;
        announceTestGatewayReady(socket);
        socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'result': {
                'capabilities_result': {'canonical_clarify_batch': true},
                'skin_etag': '',
                'open_requests': <Object>[],
                'per_session_replay': [
                  {
                    'session_id': 'non-delta-gap',
                    'error': null,
                    'replay_epoch': 'epoch-a',
                    'latest_seq': 10,
                    'events': [
                      {
                        'type': 'message.delta',
                        'session_id': 'non-delta-gap',
                        'seq': 7,
                        'replay_epoch': 'epoch-a',
                        'payload': {'text': 'partial before gap'},
                      },
                      {
                        'type': 'session.info',
                        'session_id': 'non-delta-gap',
                        'seq': 10,
                        'replay_epoch': 'epoch-a',
                        'payload': {'running': false},
                      },
                    ],
                    'truncated': false,
                    'snapshot_required': false,
                  },
                  {
                    'session_id': 'short-window',
                    'error': null,
                    'replay_epoch': 'epoch-a',
                    'latest_seq': 9,
                    'events': [
                      {
                        'type': 'message.delta',
                        'session_id': 'short-window',
                        'seq': 7,
                        'replay_epoch': 'epoch-a',
                        'payload': {'text': 'incomplete'},
                      },
                    ],
                    'truncated': false,
                    'snapshot_required': false,
                  },
                  {
                    'session_id': 'paged-window',
                    'error': null,
                    'replay_epoch': 'epoch-a',
                    'latest_seq': 9,
                    'events': [
                      {
                        'type': 'message.delta',
                        'session_id': 'paged-window',
                        'seq': 6,
                        'replay_epoch': 'epoch-a',
                        'payload': {'text': 'page-1'},
                      },
                    ],
                    'more': true,
                    'truncated': false,
                    'snapshot_required': false,
                  },
                  {
                    'session_id': 'healthy',
                    'error': null,
                    'replay_epoch': 'epoch-a',
                    'latest_seq': 12,
                    'events': [
                      {
                        'type': 'message.delta',
                        'session_id': 'healthy',
                        'seq': 12,
                        'replay_epoch': 'epoch-a',
                        'payload': {'text': 'complete'},
                      },
                    ],
                    'truncated': false,
                    'snapshot_required': false,
                  },
                ],
              },
            }),
          );
        });
      });
      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        clientIdentity: testWingClientIdentity,
        replayCursors: {
          for (final id in [
            'non-delta-gap',
            'short-window',
            'paged-window',
            'healthy',
          ])
            id: (sequence: 4, epoch: 'epoch-a', profile: 'butler'),
        },
      )..onStreamEvent = events.add;
      addTearDown(() async {
        client.close();
        await peer?.close();
        await subscription.cancel();
        await server.close(force: true);
      });
      await client.connect();
      await client.helloReady;
      expect(client.retiredReplaySessions, {
        'non-delta-gap',
        'short-window',
        'paged-window',
      });
      expect(client.restoredReplayCursors.keys, ['healthy']);
      expect(client.restoredReplayCursors['healthy']?.sequence, 12);
      expect(events.map((e) => (e.sessionId, e.type)), [
        ('non-delta-gap', 'session.replay_gap'),
        ('short-window', 'session.replay_gap'),
        ('paged-window', 'session.replay_gap'),
        ('healthy', 'message.delta'),
      ]);
    },
  );
}
