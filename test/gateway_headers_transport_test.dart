import 'support/canonical_gateway_fixture.dart';
import 'support/wing_client_identity_fixture.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/dashboard_read_transport.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/server_connection_status.dart';
import 'package:wing/core/services/versions_controller.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  test(
    'an unsent read cannot retire a socket still completing admission',
    () async {
      final fixture = await _ProfileAdmissionHost.start();
      addTearDown(fixture.close);
      final changes = <bool>[];
      fixture.gateway.onConnectionChanged = changes.add;
      final connecting = fixture.gateway.connect();
      connecting.ignore();
      final admission = await fixture.admission.future.timeout(
        const Duration(seconds: 2),
      );
      await expectLater(
        fixture.gateway.call('projects.tree'),
        throwsA(
          isA<JsonRpcError>().having(
            (error) => error.reason,
            'reason',
            'connection_closed',
          ),
        ),
      );
      expect(changes, isEmpty);
      fixture.reply(admission, result: {'sessions': []});
      await connecting;
      expect(changes, [true]);
      expect(await fixture.gateway.read('sessions'), {'sessions': []});
    },
  );

  test(
    'a current admitted transport failure still retires that connection',
    () async {
      var disconnected = 0;
      final status = ServerConnectionStatus('Fixture');
      addTearDown(status.dispose);
      final failure = JsonRpcError(
        'projects.tree',
        'Current socket failed',
        reason: 'connection_closed',
      );
      final gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: 'fixture', profileName: 'work'),
        get: (_, _) async => {},
        rpc: (_, _) async => throw failure,
        discover: () async => throw StateError('No discovery expected'),
        disconnect: () => disconnected++,
      )..connectionStatus = status;
      addTearDown(gateway.close);
      final changes = <bool>[];
      gateway.onConnectionChanged = changes.add;
      await gateway.connect();
      expect(status.liveAvailable('work'), isTrue);
      await expectLater(gateway.call('projects.tree'), throwsA(same(failure)));
      expect(disconnected, 1);
      expect(changes, [false]);
      expect(status.liveAvailable('work'), isFalse);
    },
  );

  test(
    'profile admission holds REST browsing until its store is ready',
    () async {
      final fixture = await _ProfileAdmissionHost.start();
      addTearDown(fixture.close);
      final connectionChanges = <bool>[];
      fixture.gateway.onConnectionChanged = connectionChanges.add;
      final browsing = () async {
        await fixture.gateway.connect();
        return fixture.gateway.read('sessions');
      }();
      final request = await fixture.admission.future.timeout(
        const Duration(seconds: 2),
      );
      expect(request['params'], {'profile': 'fresh-profile', 'limit': 1});
      expect(fixture.sessionReads, 0);
      expect(connectionChanges, isEmpty);

      fixture.reply(request, result: {'sessions': []});
      expect(await browsing, {'sessions': []});
      expect(fixture.sessionReads, 1);
      expect(connectionChanges, [true]);
    },
  );

  test(
    'rejected profile admission closes the socket without admitting it',
    () async {
      final fixture = await _ProfileAdmissionHost.start();
      addTearDown(fixture.close);
      final connectionChanges = <bool>[];
      fixture.gateway.onConnectionChanged = connectionChanges.add;
      final rejected = expectLater(
        fixture.gateway.connect(),
        throwsA(
          isA<JsonRpcError>().having(
            (error) => error.message,
            'message',
            'Profile store unavailable',
          ),
        ),
      );
      final request = await fixture.admission.future.timeout(
        const Duration(seconds: 2),
      );
      fixture.reply(
        request,
        error: {'code': -32000, 'message': 'Profile store unavailable'},
      );
      await rejected;
      await fixture.socketClosed.future.timeout(const Duration(seconds: 2));
      expect(connectionChanges, isNot(contains(true)));
    },
  );

  test('closing a profile cancels its pending store admission', () async {
    final fixture = await _ProfileAdmissionHost.start();
    addTearDown(fixture.close);
    final status = ServerConnectionStatus('Fixture');
    addTearDown(status.dispose);
    fixture.gateway.connectionStatus = status;
    final rejected = expectLater(
      fixture.gateway.connect(),
      throwsA(
        isA<JsonRpcError>().having(
          (error) => error.reason,
          'reason',
          'connection_closed',
        ),
      ),
    );
    await fixture.admission.future.timeout(const Duration(seconds: 2));
    fixture.gateway.close();
    await rejected;
    await fixture.socketClosed.future.timeout(const Duration(seconds: 2));
    expect(status.hasLiveObservation('fresh-profile'), isFalse);
  });

  test(
    'disconnect retires pending admission and permits a fresh connection',
    () async {
      final fixture = await _ProfileAdmissionHost.start();
      addTearDown(fixture.close);
      final connectionChanges = <bool>[];
      fixture.gateway.onConnectionChanged = connectionChanges.add;
      final rejected = expectLater(
        fixture.gateway.connect(),
        throwsA(
          isA<JsonRpcError>().having(
            (error) => error.reason,
            'reason',
            'connection_closed',
          ),
        ),
      );
      await fixture.admission.future.timeout(const Duration(seconds: 2));
      fixture.gateway.disconnect();
      await rejected;
      await fixture.socketClosed.future.timeout(const Duration(seconds: 2));
      expect(connectionChanges, isNot(contains(true)));

      fixture.admission = Completer<Map<String, dynamic>>();
      fixture.socketClosed = Completer<void>();
      final reconnected = fixture.gateway.connect();
      final request = await fixture.admission.future.timeout(
        const Duration(seconds: 2),
      );
      fixture.reply(request, result: {'sessions': []});
      await reconnected;
      expect(connectionChanges, [true]);
    },
  );

  test(
    'a retired connect failure cannot mark a newer connection unavailable',
    () async {
      final retired = Completer<void>();
      var attempts = 0;
      final status = ServerConnectionStatus('Fixture');
      addTearDown(status.dispose);
      final gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: 'fixture', profileName: 'work'),
        get: (_, _) async => {},
        rpc: (_, _) async => {},
        discover: () async =>
            throw StateError('Discovery is not part of connection admission'),
        connect: () => ++attempts == 1 ? retired.future : Future<void>.value(),
      )..connectionStatus = status;
      addTearDown(gateway.close);
      final rejected = expectLater(
        gateway.connect(),
        throwsA(isA<JsonRpcError>()),
      );
      gateway.disconnect();
      await gateway.connect();
      retired.completeError(
        JsonRpcError(
          'session.list',
          'Retired socket closed',
          reason: 'connection_closed',
        ),
      );
      await rejected;
      expect(status.liveAvailable('work'), isTrue);
    },
  );

  test(
    'a retired RPC failure leaves the replacement connection usable',
    () async {
      final retired = Completer<Map<String, dynamic>>();
      final failure = JsonRpcError(
        'session.list',
        'Retired socket closed',
        reason: 'connection_closed',
      );
      var connected = false;
      var reads = 0;
      final status = ServerConnectionStatus('Fixture');
      addTearDown(status.dispose);
      final gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: 'fixture', profileName: 'work'),
        get: (_, _) async => {},
        rpc: (_, _) {
          if (!connected) throw StateError('Connection was disconnected');
          return reads++ == 0 ? retired.future : Future.value({'sessions': []});
        },
        discover: () async =>
            throw StateError('Discovery is not part of RPC recovery'),
        connect: () async {
          connected = true;
        },
        disconnect: () {
          connected = false;
        },
      )..connectionStatus = status;
      addTearDown(gateway.close);
      final interruptions = <bool>[];
      gateway.onConnectionChanged = interruptions.add;
      await gateway.connect();
      final rejected = expectLater(
        gateway.call('session.list'),
        throwsA(same(failure)),
      );
      gateway.disconnect();
      await gateway.connect();

      retired.completeError(failure);
      await rejected;
      expect(await gateway.call('session.list'), {'sessions': []});
      expect(status.liveAvailable('work'), isTrue);
      expect(interruptions, isEmpty);
    },
  );

  test('profile and Versions readers reuse one password sign-in', () async {
    SharedPreferences.setMockInitialValues({});
    var logins = 0;
    final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    host.listen((request) async {
      await request.drain<void>();
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (request.uri.path == '/auth/password-login') {
        logins++;
        if (logins > 10) {
          response.statusCode = HttpStatus.tooManyRequests;
          response.write(jsonEncode({'detail': 'Too many login attempts.'}));
        } else {
          response.headers.add(
            'set-cookie',
            'hermes_session_at=fixture; Path=/',
          );
          response.write(jsonEncode({'ok': true}));
        }
      } else {
        expect(request.headers.value('cookie'), 'hermes_session_at=fixture');
        response.write(
          jsonEncode(
            request.uri.path == '/api/health'
                ? {'ok': true, 'version': '1.2.3'}
                : {
                    'current_version': '1.2.3',
                    'update_available': false,
                    'behind': 0,
                  },
          ),
        );
      }
      await response.close();
    });
    addTearDown(() => host.close(force: true));
    final access = ConnectionAccess(
      connection: SavedConnection(
        id: 'phone-sign-in',
        label: 'Fixture',
        host: '127.0.0.1',
        port: host.port,
        dashboardPortOverride: host.port,
        apiKey: '',
        dashboardUsername: 'fixture',
        dashboardPassword: 'fixture',
      ),
      dashboardOAuth: null,
    );
    final workspace = ProfileGatewayConnection(
      access,
      loadClientIdentity: loadTestWingClientIdentity,
    );
    addTearDown(workspace.close);
    final chatGateway = workspace.create(
      WorkspaceScope(
        connectionId: access.connection.id,
        profileName: 'default',
      ),
    );
    addTearDown(chatGateway.close);
    await chatGateway.read('health');
    final administration = AdministrationRepository.forConnection(
      access,
      'fixture',
      connectionStatus: ServerConnectionStatus('Fixture'),

      loadClientIdentity: loadTestWingClientIdentity,
    );
    addTearDown(administration.close);
    await administration.read('health');
    for (final profile in [
      'default',
      'butler',
      'client-work',
      'memory-eval',
      'pace',
      'reminder-inbox',
      'sluice-processing',
    ]) {
      await administration.gateway(profile).read('health');
    }
    for (var opening = 0; opening < 3; opening++) {
      final versions = VersionsController.forConnection(access);
      try {
        await versions.refresh();
        expect(
          versions.server!.check,
          isNotNull,
          reason: 'Opening Versions must not exhaust the sign-in budget.',
        );
      } finally {
        versions.dispose();
      }
    }
    expect(logins, 1);
  });

  test(
    'dashboard sends headers through login with managed auth precedence',
    () async {
      final requests = <http.Request>[];
      final client = DashboardClient(
        host: 'gateway.example',
        useHttps: true,
        username: 'user',
        password: 'password',
        gatewayHeaders: const {
          'CF-Access-Client-Id': 'client-id',
          'CF-Access-Client-Secret': 'client-secret',
        },
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/auth/password-login')) {
            return _response(
              {},
              headers: {'set-cookie': 'hermes_session_at=session; Path=/'},
            );
          }
          if (request.url.path.endsWith('/api/auth/ws-ticket')) {
            return _response({'ticket': 'ticket'});
          }
          return _response({'profiles': <Object>[]});
        }),
      );
      addTearDown(client.close);

      await client.apiGet('profiles');
      expect(await client.mintWebSocketTicket(), 'ticket');

      expect(requests, hasLength(3));
      for (final request in requests) {
        expect(request.followRedirects, isFalse);
        expect(request.headers['cf-access-client-id'], 'client-id');
        expect(request.headers['cf-access-client-secret'], 'client-secret');
        expect(request.headers['content-type'], 'application/json');
      }
      expect(requests.first.headers, isNot(contains('cookie')));
      expect(requests[1].headers['cookie'], 'hermes_session_at=session');
      expect(requests.last.headers['cookie'], 'hermes_session_at=session');
    },
  );

  test(
    'dashboard sends headers through token fetch and proxied APIs',
    () async {
      final tokenRequests = <http.Request>[];
      final tokenClient = DashboardClient(
        host: 'gateway.example',
        useHttps: true,
        gatewayHeaders: const {'X-Access-Secret': 'secret'},
        httpClient: MockClient((request) async {
          tokenRequests.add(request);
          if (request.url.path == '/') {
            return http.Response(
              'window.__HERMES_SESSION_TOKEN__="session-token";',
              200,
            );
          }
          return _response({'profiles': <Object>[]});
        }),
      );
      addTearDown(tokenClient.close);
      await tokenClient.apiGet('profiles');

      expect(tokenRequests, hasLength(2));
      expect(tokenRequests.first.headers['x-access-secret'], 'secret');
      expect(
        tokenRequests.first.headers,
        isNot(contains('x-hermes-session-token')),
      );
      expect(
        tokenRequests.last.headers['x-hermes-session-token'],
        'session-token',
      );

      late http.Request proxiedRequest;
      final proxiedClient = DashboardClient(
        host: 'gateway.example',
        useHttps: true,
        proxied: true,
        gatewayHeaders: const {'X-Access-Secret': 'secret'},
        httpClient: MockClient((request) async {
          proxiedRequest = request;
          return _response({'profiles': <Object>[]});
        }),
      );
      addTearDown(proxiedClient.close);
      await proxiedClient.apiGet('profiles');

      expect(proxiedRequest.headers['x-access-secret'], 'secret');
      expect(proxiedRequest.headers, isNot(contains('cookie')));
      expect(proxiedRequest.headers, isNot(contains('x-hermes-session-token')));
    },
  );

  test('dashboard does not forward custom headers across a redirect', () async {
    var redirectedRequests = 0;
    final destination = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final destinationSub = destination.listen((request) async {
      redirectedRequests++;
      await request.response.close();
    });
    final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sourceSub = source.listen((request) async {
      request.response
        ..statusCode = HttpStatus.found
        ..headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${destination.port}/stolen',
        );
      await request.response.close();
    });
    addTearDown(() async {
      await source.close(force: true);
      await destination.close(force: true);
      await sourceSub.cancel();
      await destinationSub.cancel();
    });
    final client = DashboardClient(
      host: '127.0.0.1',
      port: source.port,
      proxied: true,
      gatewayHeaders: const {'X-Access-Secret': 'secret'},
    );
    addTearDown(client.close);

    await expectLater(
      client.apiGet('profiles'),
      throwsA(
        isA<DashboardHttpException>().having(
          (error) => error.statusCode,
          'statusCode',
          HttpStatus.found,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(redirectedRequests, 0);
  });

  test('websocket sends headers on its direct handshake', () async {
    final requestSeen = Completer<HttpRequest>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      requestSeen.complete(request);
      final socket = await WebSocketTransformer.upgrade(request);
      announceTestGatewayReady(socket);
      await socket.done;
    });
    addTearDown(() async {
      await server.close(force: true);
      await subscription.cancel();
    });
    final client = WsClient(
      'http://127.0.0.1:${server.port}',
      ticket: 'ticket',
      gatewayHeaders: const {'X-Access-Secret': 'secret'},

      clientIdentity: testWingClientIdentity,
    );
    addTearDown(client.close);

    await client.connect();
    final request = await requestSeen.future;
    expect(request.uri.path, '/api/ws');
    expect(request.uri.queryParameters['ticket'], 'ticket');
    expect(request.headers.value('x-access-secret'), 'secret');
  });

  for (final customHeaders in [false, true]) {
    test(
      'websocket rejects redirects with ${customHeaders ? 'headers and a ticket' : 'a token'}',
      () async {
        var redirectedRequests = 0;
        final destination = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final destinationSub = destination.listen((request) async {
          redirectedRequests++;
          await request.response.close();
        });
        final source = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final sourceSub = source.listen((request) async {
          request.response
            ..statusCode = HttpStatus.found
            ..headers.set(
              HttpHeaders.locationHeader,
              'http://127.0.0.1:${destination.port}/api/ws',
            );
          await request.response.close();
        });
        addTearDown(() async {
          await source.close(force: true);
          await destination.close(force: true);
          await sourceSub.cancel();
          await destinationSub.cancel();
        });
        final client = WsClient(
          'http://127.0.0.1:${source.port}',
          token: customHeaders ? null : 'synthetic-token',
          ticket: customHeaders ? 'synthetic-ticket' : null,
          gatewayHeaders: customHeaders
              ? const {'X-Access-Secret': 'secret'}
              : const {},

          clientIdentity: testWingClientIdentity,
        );
        addTearDown(client.close);

        await expectLater(client.connect(), throwsA(anything));
        await Future<void>.delayed(Duration.zero);
        expect(redirectedRequests, 0);
      },
    );
  }

  test(
    'gateway RPC timeout allows long attachment transfers while keeping 30s default',
    () {
      expect(
        ProfileGateway.rpcTimeout('file.attach'),
        const Duration(minutes: 5),
      );
      expect(
        ProfileGateway.rpcTimeout('image.attach_bytes'),
        const Duration(minutes: 5),
      );
      expect(
        ProfileGateway.rpcTimeout('groups.attachment.upload'),
        const Duration(minutes: 5),
      );
      expect(
        ProfileGateway.rpcTimeout('groups.attachment.download'),
        const Duration(minutes: 5),
      );
      expect(
        ProfileGateway.rpcTimeout('session.list'),
        const Duration(seconds: 30),
      );
    },
  );

  test(
    'WsClient disables permessage-deflate negotiation for binary attachment frames',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final extensionsHeader = Completer<String?>();
      final sub = server.listen((request) async {
        extensionsHeader.complete(
          request.headers.value('sec-websocket-extensions'),
        );
        final ws = await WebSocketTransformer.upgrade(request);
        ws.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          if (frame['method'] == 'client.hello') {
            ws.add(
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
          }
        });
        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'event',
            'params': {
              'type': 'gateway.ready',
              'payload': {'session_authority': true},
            },
          }),
        );
      });
      addTearDown(() async {
        await sub.cancel();
        await server.close(force: true);
      });

      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        ticket: 'ticket',
        clientIdentity: testWingClientIdentity,
      );
      addTearDown(client.close);

      await client.connect();
      final header = await extensionsHeader.future;
      expect(header ?? '', isNot(contains('permessage-deflate')));
    },
  );

  test(
    'WsClient fragments large file.attach frames so server pings survive slow uploads',
    () async {
      final wsServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final receivedDataUrl = Completer<String>();
      final serverSub = wsServer.listen((request) async {
        final ws = await WebSocketTransformer.upgrade(
          request,
          compression: CompressionOptions.compressionOff,
        );
        // Mirrors Hermes non-loopback uvicorn keepalive pings (20s/20s scaled down).
        ws.pingInterval = const Duration(seconds: 2);
        ws.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          final method = frame['method'];
          if (method == 'client.hello') {
            ws.add(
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
            return;
          }
          if (method == 'file.attach') {
            final params = frame['params'] as Map<String, dynamic>;
            if (!receivedDataUrl.isCompleted) {
              receivedDataUrl.complete(params['data_url'] as String);
            }
            ws.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': frame['id'],
                'result': {
                  'attached': true,
                  'ref_text': '@file:/attachments/video.mp4',
                },
              }),
            );
          }
        });
        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'event',
            'params': {
              'type': 'gateway.ready',
              'payload': {'session_authority': true},
            },
          }),
        );
      });

      // Throttled TCP proxy modeling 5G + WireGuard uplink slower than pingInterval.
      final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final activeSockets = <Socket>[];
      final proxySub = proxy.listen((clientSock) async {
        activeSockets.add(clientSock);
        if (Platform.isLinux) {
          // Bound loopback recv window (SO_RCVBUF = 8) to model real mobile BDP.
          clientSock.setRawOption(
            RawSocketOption.fromInt(RawSocketOption.levelSocket, 8, 65536),
          );
        }
        final backendSock = await Socket.connect(
          InternetAddress.loopbackIPv4,
          wsServer.port,
        );
        activeSockets.add(backendSock);
        backendSock.listen(
          clientSock.add,
          onDone: clientSock.destroy,
          onError: (_) => clientSock.destroy(),
        );
        var handshakeDone = false;
        final sub = clientSock.listen(null);
        sub.onData((chunk) async {
          if (!handshakeDone) {
            backendSock.add(chunk);
            if (utf8.decode(chunk, allowMalformed: true).contains('\r\n\r\n')) {
              handshakeDone = true;
            }
            return;
          }
          sub.pause();
          const sliceSize = 64 * 1024;
          for (var off = 0; off < chunk.length; off += sliceSize) {
            final end = (off + sliceSize < chunk.length)
                ? off + sliceSize
                : chunk.length;
            try {
              backendSock.add(chunk.sublist(off, end));
              await backendSock.flush();
            } catch (_) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 110));
          }
          sub.resume();
        });
        sub.onDone(backendSock.destroy);
        sub.onError((_) => backendSock.destroy());
      });
      addTearDown(() async {
        for (final sock in activeSockets) {
          sock.destroy();
        }
        await proxySub.cancel();
        await proxy.close();
        await serverSub.cancel();
        await wsServer.close(force: true);
      });

      final client = WsClient(
        'http://127.0.0.1:${proxy.port}',
        ticket: 'ticket',
        clientIdentity: testWingClientIdentity,
      );
      addTearDown(client.close);

      await client.connect();
      await client.helloReady;

      final rng = Random(7);
      // 1 MiB (~1.33 MiB base64) still produces >20 RFC 6455 64 KiB fragments
      // and spans >2s over the throttled proxy so a server ping fires mid-upload
      // without triggering multi-second GC stalls under parallel test load.
      final rawBytes = Uint8List.fromList(
        List<int>.generate(1024 * 1024, (_) => rng.nextInt(256)),
      );
      final dataUrl = 'data:video/mp4;base64,${base64Encode(rawBytes)}';

      final reply = await client.send('file.attach', {
        'session_id': 's1',
        'name': 'video.mp4',
        'data_url': dataUrl,
      }, timeout: const Duration(seconds: 25));
      expect(reply['result'], {
        'attached': true,
        'ref_text': '@file:/attachments/video.mp4',
      });
      expect(await receivedDataUrl.future, dataUrl);
    },
  );

  test(
    'WsClient.connect times out on a stalled handshake without deadlocking sink.close and closes a late upgrade',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = <Socket>[];
      final firstRequestHeaders = Completer<String>();
      final lateSocketClosed = Completer<void>();
      var attempt = 0;

      final serverSub = server.listen((sock) {
        accepted.add(sock);
        final currentAttempt = ++attempt;
        final buf = <int>[];
        var upgraded = false;
        sock.listen(
          (chunk) {
            if (upgraded) return;
            buf.addAll(chunk);
            final text = utf8.decode(buf, allowMalformed: true);
            if (!text.contains('\r\n\r\n')) return;
            if (currentAttempt == 1) {
              if (!firstRequestHeaders.isCompleted) {
                firstRequestHeaders.complete(text);
              }
              // Hold the first handshake past connectTimeout so connect() times out.
              return;
            }
            upgraded = true;
            final key = RegExp(
              r'sec-websocket-key:\s*([^\r\n]+)',
              caseSensitive: false,
            ).firstMatch(text)!.group(1)!.trim();
            final accept = WebSocketChannel.signKey(key);
            sock.add(
              utf8.encode(
                'HTTP/1.1 101 Switching Protocols\r\n'
                'Upgrade: websocket\r\n'
                'Connection: Upgrade\r\n'
                'Sec-WebSocket-Accept: $accept\r\n\r\n',
              ),
            );
            sock.add(
              _serverTextFrame(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'method': 'event',
                  'params': {
                    'type': 'gateway.ready',
                    'payload': {'session_authority': true},
                  },
                }),
              ),
            );
          },
          onDone: () {
            if (currentAttempt == 1 && !lateSocketClosed.isCompleted) {
              lateSocketClosed.complete();
            }
          },
        );
      });
      addTearDown(() async {
        for (final sock in accepted) {
          sock.destroy();
        }
        await serverSub.cancel();
        await server.close();
      });

      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        ticket: 'ticket',
        clientIdentity: testWingClientIdentity,
        connectTimeout: const Duration(milliseconds: 200),
      );
      addTearDown(client.close);

      await expectLater(
        client.connect().timeout(const Duration(seconds: 2)),
        throwsA(isA<TimeoutException>()),
      );

      // Even if the stalled handshake completes late, the abandoned socket must
      // be closed immediately rather than leaked.
      final firstHeaders = await firstRequestHeaders.future.timeout(
        const Duration(seconds: 2),
      );
      final lateKey = RegExp(
        r'sec-websocket-key:\s*([^\r\n]+)',
        caseSensitive: false,
      ).firstMatch(firstHeaders)!.group(1)!.trim();
      accepted.first.add(
        utf8.encode(
          'HTTP/1.1 101 Switching Protocols\r\n'
          'Upgrade: websocket\r\n'
          'Connection: Upgrade\r\n'
          'Sec-WebSocket-Accept: ${WebSocketChannel.signKey(lateKey)}\r\n\r\n',
        ),
      );
      await lateSocketClosed.future.timeout(const Duration(seconds: 2));

      // Reconnecting on the same client succeeds immediately once the server answers.
      await client.connect().timeout(const Duration(seconds: 2));
      expect(await client.waitForGatewayReady(), isA<Map<String, dynamic>>());
    },
  );

  test(
    'WsClient pingInterval detects a silent half-open WebSocket and notifies disconnect',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = <Socket>[];
      final serverSub = server.listen((sock) {
        accepted.add(sock);
        final buf = <int>[];
        var upgraded = false;
        sock.listen((chunk) {
          if (upgraded) {
            // Silently ignore incoming PING frames (simulating a half-open link).
            return;
          }
          buf.addAll(chunk);
          final text = utf8.decode(buf, allowMalformed: true);
          if (!text.contains('\r\n\r\n')) return;
          upgraded = true;
          final key = RegExp(
            r'sec-websocket-key:\s*([^\r\n]+)',
            caseSensitive: false,
          ).firstMatch(text)!.group(1)!.trim();
          sock.add(
            utf8.encode(
              'HTTP/1.1 101 Switching Protocols\r\n'
              'Upgrade: websocket\r\n'
              'Connection: Upgrade\r\n'
              'Sec-WebSocket-Accept: ${WebSocketChannel.signKey(key)}\r\n\r\n',
            ),
          );
          sock.add(
            _serverTextFrame(
              jsonEncode({
                'jsonrpc': '2.0',
                'method': 'event',
                'params': {
                  'type': 'gateway.ready',
                  'payload': {'session_authority': true},
                },
              }),
            ),
          );
        });
      });
      addTearDown(() async {
        for (final sock in accepted) {
          sock.destroy();
        }
        await serverSub.cancel();
        await server.close();
      });

      final disconnected = Completer<void>();
      final client = WsClient(
        'http://127.0.0.1:${server.port}',
        ticket: 'ticket',
        clientIdentity: testWingClientIdentity,
        pingInterval: const Duration(milliseconds: 120),
      );
      addTearDown(client.close);
      client.onConnectionChanged = (connected) {
        if (!connected && !disconnected.isCompleted) disconnected.complete();
      };

      await client.connect().timeout(const Duration(seconds: 2));
      await disconnected.future.timeout(const Duration(seconds: 3));
    },
  );

  test(
    'ProfileGateway.disconnect clears an in-flight connect so a replacement attempt starts immediately',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final firstTicketHeld = Completer<void>();
      final firstTicketStarted = Completer<void>();
      final sockets = <WebSocket>[];
      var ticketRequests = 0;

      final serverSub = server.listen((request) async {
        if (request.uri.path == '/api/auth/ws-ticket') {
          ticketRequests++;
          if (ticketRequests == 1) {
            if (!firstTicketStarted.isCompleted) firstTicketStarted.complete();
            await firstTicketHeld.future;
          }
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'ticket': 't-$ticketRequests'}));
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/ws') {
          final active = await WebSocketTransformer.upgrade(request);
          sockets.add(active);
          active.listen((raw) {
            final frame = jsonDecode(raw as String) as Map<String, dynamic>;
            if (frame['method'] == 'client.hello') {
              active.add(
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
            } else if (frame['method'] == 'session.list') {
              active.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': frame['id'],
                  'result': {'sessions': <Object>[]},
                }),
              );
            }
          });
          active.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'method': 'event',
              'params': {
                'type': 'gateway.ready',
                'payload': {'session_authority': true},
              },
            }),
          );
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });

      final connection = SavedConnection(
        id: 'disconnect-clears-connecting',
        label: 'Fixture',
        host: '127.0.0.1',
        port: server.port,
        dashboardPortOverride: server.port,
        dashboardProxied: true,
        apiKey: '',
      );
      final gateway = ProfileGateway.forConnection(
        ConnectionAccess(connection: connection, dashboardOAuth: null),
        WorkspaceScope(
          connectionId: connection.id,
          connectionIdentity: connection.id,
          profileName: 'work',
        ),
        loadClientIdentity: loadTestWingClientIdentity,
      );
      addTearDown(() async {
        if (!firstTicketHeld.isCompleted) firstTicketHeld.complete();
        gateway.close();
        for (final s in sockets) {
          await s.close();
        }
        await serverSub.cancel();
        await server.close(force: true);
      });

      final firstConnect = gateway.connect();
      firstConnect.ignore();
      await firstTicketStarted.future.timeout(const Duration(seconds: 2));

      // Network loss retires the stalled attempt; a fresh connect must succeed
      // immediately even while the old ws-ticket request is still hanging.
      gateway.disconnect();
      await gateway.connect().timeout(const Duration(seconds: 2));
      expect(ticketRequests, 2);

      // Releasing the abandoned first attempt must fail as retired without
      // disturbing the newly admitted connection.
      firstTicketHeld.complete();
      await expectLater(
        firstConnect,
        throwsA(
          isA<JsonRpcError>().having(
            (e) => e.reason,
            'reason',
            'connection_closed',
          ),
        ),
      );
      expect(await gateway.call('session.list', {'profile': 'work'}), {
        'sessions': <Object>[],
      });
    },
  );

  test(
    'DashboardReadTransport caches ETags on conditional endpoints and synthesizes 200 on 304',
    () async {
      final seenIfNoneMatch = <String, List<String?>>{};
      var sessionsVersion = 1;
      final transport = DashboardReadTransport(
        MockClient((request) async {
          final key = request.url.path;
          seenIfNoneMatch
              .putIfAbsent(key, () => [])
              .add(request.headers['If-None-Match']);
          if (key == '/api/sessions') {
            final currentEtag = '"sessions-v$sessionsVersion"';
            if (request.headers['If-None-Match'] == currentEtag) {
              return http.Response(
                '',
                304,
                headers: {
                  'etag': currentEtag,
                  'set-cookie': 'hermes_session_at=rotated; Path=/',
                },
              );
            }
            return http.Response(
              jsonEncode({'version': sessionsVersion, 'sessions': ['s1']}),
              200,
              headers: {
                'content-type': 'application/json; charset=utf-8',
                'etag': currentEtag,
              },
            );
          }
          final staticEtag = '"etag-$key"';
          if (request.headers['If-None-Match'] == staticEtag) {
            return http.Response('', 304, headers: {'etag': staticEtag});
          }
          return http.Response(
            jsonEncode({'path': key}),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'etag': staticEtag,
            },
          );
        }),
        timeout: const Duration(seconds: 5),
        scopeIdentity: 'conn-1',
      );
      addTearDown(transport.close);

      for (final path in [
        '/api/sessions',
        '/api/sessions/chat-42',
        '/api/sessions/chat-42/messages',
        '/api/projects/tree',
        '/api/profiles/projects/tree',
      ]) {
        final uri = Uri.parse('https://hermes.example$path?profile=default');
        final first = await transport.request('GET', uri, headers: const {});
        expect(first.statusCode, 200);
        final second = await transport.request('GET', uri, headers: const {});
        expect(second.statusCode, 200);
        expect(second.body, first.body);
        expect(second.headers['content-type'], contains('application/json'));
        if (path == '/api/sessions') {
          expect(
            second.headers['set-cookie'],
            'hermes_session_at=rotated; Path=/',
          );
        }
        expect(seenIfNoneMatch[path], [null, isNotNull]);
      }

      // Server mutation invalidates ETag: client sends old ETag, receives fresh
      // 200 with new ETag, and reuses the new cached body on subsequent 304.
      sessionsVersion = 2;
      final sessionsUri = Uri.parse(
        'https://hermes.example/api/sessions?profile=default',
      );
      final refreshed = await transport.request(
        'GET',
        sessionsUri,
        headers: const {},
      );
      expect(refreshed.statusCode, 200);
      expect(jsonDecode(refreshed.body)['version'], 2);
      final cachedV2 = await transport.request(
        'GET',
        sessionsUri,
        headers: const {},
      );
      expect(cachedV2.statusCode, 200);
      expect(jsonDecode(cachedV2.body)['version'], 2);
      expect(seenIfNoneMatch['/api/sessions'], [
        null,
        '"sessions-v1"',
        '"sessions-v1"',
        '"sessions-v2"',
      ]);
    },
  );

  test(
    'DashboardReadTransport isolates ETag cache across scope, auth, profile, LRU, and clearCache',
    () async {
      final seenRequests = <(String uri, String? auth, String? inm)>[];
      final transport = DashboardReadTransport(
        MockClient((request) async {
          final auth = request.headers['Authorization'];
          final inm = request.headers['If-None-Match'];
          seenRequests.add((request.url.toString(), auth, inm));
          final profile = request.url.queryParameters['profile'] ?? 'default';
          final tag = '"tag-$profile-${auth ?? 'none'}"';
          if (inm == tag) {
            return http.Response('', 304, headers: {'etag': tag});
          }
          return http.Response(
            jsonEncode({'profile': profile, 'auth': auth}),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'etag': tag,
            },
          );
        }),
        timeout: const Duration(seconds: 5),
        maxCacheEntries: 2,
      );
      addTearDown(transport.close);

      final defaultUri = Uri.parse(
        'https://hermes.example/api/sessions?profile=default',
      );
      final workUri = Uri.parse(
        'https://hermes.example/api/sessions?profile=work',
      );

      // Same URI under different scope identities never collide.
      final connA = await transport.request(
        'GET',
        defaultUri,
        headers: const {'Authorization': 'Bearer tok-1'},
        scopeIdentity: 'conn-a',
      );
      final connB = await transport.request(
        'GET',
        defaultUri,
        headers: const {'Authorization': 'Bearer tok-1'},
        scopeIdentity: 'conn-b',
      );
      expect(connA.statusCode, 200);
      expect(connB.statusCode, 200);
      expect(seenRequests[0].$3, isNull);
      expect(seenRequests[1].$3, isNull);
      expect(transport.cachedEntryCount, 2);

      // Different auth header on same scope never reuses cached entry, and
      // evicts the least-recently-used entry under maxCacheEntries=2.
      await transport.request(
        'GET',
        defaultUri,
        headers: const {'Authorization': 'Bearer tok-2'},
        scopeIdentity: 'conn-b',
      );
      expect(seenRequests[2].$3, isNull);
      expect(transport.cachedEntryCount, 2);

      // Different profile query never collides with default profile.
      final workRes = await transport.request(
        'GET',
        workUri,
        headers: const {'Authorization': 'Bearer tok-2'},
        scopeIdentity: 'conn-b',
      );
      expect(jsonDecode(workRes.body)['profile'], 'work');
      expect(seenRequests[3].$3, isNull);

      // Scope switch clears cached entries.
      transport.setScopeIdentity('conn-c');
      expect(transport.cachedEntryCount, 0);

      // clearCache removes entries explicitly.
      await transport.request('GET', workUri, headers: const {});
      expect(transport.cachedEntryCount, 1);
      transport.clearCache();
      expect(transport.cachedEntryCount, 0);
    },
  );

  test(
    'DashboardReadTransport does not cache non-eligible endpoints or non-GET methods',
    () async {
      final seenIfNoneMatch = <String?>[];
      final transport = DashboardReadTransport(
        MockClient((request) async {
          seenIfNoneMatch.add(request.headers['If-None-Match']);
          return http.Response(
            jsonEncode({'ok': true}),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'etag': '"non-eligible"',
            },
          );
        }),
        timeout: const Duration(seconds: 5),
        scopeIdentity: 'conn-1',
      );
      addTearDown(transport.close);

      for (final path in [
        '/api/profiles',
        '/api/status',
        '/api/sessions/stats',
        '/api/sessions/search',
        '/api/sessions/chat-1/mutation-snapshot',
        '/api/config',
      ]) {
        final uri = Uri.parse('https://hermes.example$path');
        await transport.request('GET', uri, headers: const {});
        await transport.request('GET', uri, headers: const {});
      }
      await transport.request(
        'POST',
        Uri.parse('https://hermes.example/api/sessions'),
        headers: const {},
        body: '{}',
      );
      await transport.request(
        'POST',
        Uri.parse('https://hermes.example/api/sessions'),
        headers: const {},
        body: '{}',
      );

      expect(transport.cachedEntryCount, 0);
      expect(seenIfNoneMatch.every((v) => v == null), isTrue);
    },
  );

  test(
    'L1: held in-flight 200 and 304 GETs never repopulate cache after clearCache or setScopeIdentity',
    () async {
      final seenIfNoneMatch = <String?>[];
      Completer<http.Response>? heldGate;
      var callCount = 0;

      final transport = DashboardReadTransport(
        MockClient((request) async {
          callCount++;
          seenIfNoneMatch.add(request.headers['If-None-Match']);
          if (heldGate != null) {
            final gate = heldGate!;
            heldGate = null;
            return gate.future;
          }
          return http.Response(
            jsonEncode({'call': callCount}),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'etag': '"etag-$callCount"',
            },
          );
        }),
        timeout: const Duration(seconds: 5),
        scopeIdentity: 'conn-1',
      );
      addTearDown(transport.close);

      final uri = Uri.parse('https://hermes.example/api/sessions?profile=work');

      // 1. Hold an in-flight 200 GET across clearCache() -> late 200 must NOT populate cache.
      final gate200 = Completer<http.Response>();
      heldGate = gate200;
      final inFlight200 = transport.request('GET', uri, headers: const {});
      await Future<void>.delayed(Duration.zero);
      transport.clearCache();
      gate200.complete(
        http.Response(
          jsonEncode({'call': 'late-200'}),
          200,
          headers: {
            'content-type': 'application/json; charset=utf-8',
            'etag': '"etag-late-200"',
          },
        ),
      );
      final late200 = await inFlight200;
      expect(late200.statusCode, 200);
      expect(transport.cachedEntryCount, 0);

      // 2. Populate cache, then hold an in-flight conditional 304 GET across clearCache().
      final primed = await transport.request('GET', uri, headers: const {});
      expect(primed.statusCode, 200);
      expect(transport.cachedEntryCount, 1);

      final gate304 = Completer<http.Response>();
      heldGate = gate304;
      final inFlight304 = transport.request('GET', uri, headers: const {});
      await Future<void>.delayed(Duration.zero);
      expect(seenIfNoneMatch.last, '"etag-2"');
      transport.clearCache();
      expect(transport.cachedEntryCount, 0);
      gate304.complete(
        http.Response('', 304, headers: {'etag': '"etag-2"'}),
      );
      final late304 = await inFlight304;
      // Must NOT repopulate cache and must NOT reuse stale cached entry to synthesize 200.
      expect(late304.statusCode, 304);
      expect(transport.cachedEntryCount, 0);

      // 3. Hold an in-flight 200 GET across setScopeIdentity('conn-2') -> late 200 must NOT populate cache.
      final gateScope200 = Completer<http.Response>();
      heldGate = gateScope200;
      final inFlightScope200 = transport.request('GET', uri, headers: const {});
      await Future<void>.delayed(Duration.zero);
      transport.setScopeIdentity('conn-2');
      gateScope200.complete(
        http.Response(
          jsonEncode({'call': 'old-scope'}),
          200,
          headers: {
            'content-type': 'application/json; charset=utf-8',
            'etag': '"etag-old-scope"',
          },
        ),
      );
      await inFlightScope200;
      expect(transport.cachedEntryCount, 0);

      // 4. Prime under conn-2, then hold a 304 GET across setScopeIdentity('conn-3').
      await transport.request('GET', uri, headers: const {});
      expect(transport.cachedEntryCount, 1);
      final gateScope304 = Completer<http.Response>();
      heldGate = gateScope304;
      final inFlightScope304 = transport.request('GET', uri, headers: const {});
      await Future<void>.delayed(Duration.zero);
      transport.setScopeIdentity('conn-3');
      gateScope304.complete(
        http.Response('', 304, headers: {'etag': '"etag-5"'}),
      );
      final staleScope304 = await inFlightScope304;
      expect(staleScope304.statusCode, 304);
      expect(transport.cachedEntryCount, 0);

      // Next request under conn-3 sends no stale If-None-Match.
      await transport.request('GET', uri, headers: const {});
      expect(seenIfNoneMatch.last, isNull);
    },
  );

  test(
    'L1: ETag cache auth fingerprint uses opaque SHA-256 digest without retaining raw credentials',
    () async {
      const secretBearer = 'Bearer top-secret-bearer-token-999';
      const secretCookie = 'hermes_session_at=top-secret-cookie-888';
      final transport = DashboardReadTransport(
        MockClient((request) async => http.Response(
              jsonEncode({'ok': true}),
              200,
              headers: {
                'content-type': 'application/json; charset=utf-8',
                'etag': '"etag-auth"',
              },
            )),
        timeout: const Duration(seconds: 5),
        scopeIdentity: 'conn-auth',
      );
      addTearDown(transport.close);

      await transport.request(
        'GET',
        Uri.parse('https://hermes.example/api/sessions?profile=default'),
        headers: const {
          'Authorization': secretBearer,
          'Cookie': secretCookie,
        },
      );
      expect(transport.cachedEntryCount, 1);
      final fingerprint = transport.debugCachedAuthFingerprints.single;
      expect(fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(fingerprint, isNot(contains('top-secret-bearer-token-999')));
      expect(fingerprint, isNot(contains('top-secret-cookie-888')));
      expect(fingerprint, isNot(contains('authorization')));
      expect(fingerprint, isNot(contains('cookie')));
    },
  );
}

Uint8List _serverTextFrame(String text) {
  final payload = utf8.encode(text);
  final header = payload.length < 126
      ? <int>[0x81, payload.length]
      : <int>[0x81, 126, (payload.length >> 8) & 0xff, payload.length & 0xff];
  return Uint8List.fromList([...header, ...payload]);
}

http.Response _response(
  Map<String, dynamic> body, {
  Map<String, String> headers = const {},
}) => http.Response(jsonEncode(body), 200, headers: headers);

/// Mirrors stock Hermes: a newly created profile has no REST-readable session
/// store until its gateway has completed the first profile-scoped session read.
class _ProfileAdmissionHost {
  final HttpServer server;
  var admission = Completer<Map<String, dynamic>>();
  var socketClosed = Completer<void>();
  late final ProfileGateway gateway;
  late final StreamSubscription<HttpRequest> subscription;
  WebSocket? socket;
  var storeReady = false;
  var sessionReads = 0;

  _ProfileAdmissionHost(this.server) {
    final connection = SavedConnection(
      id: 'profile-admission',
      label: 'Fixture',
      host: '127.0.0.1',
      port: server.port,
      dashboardPortOverride: server.port,
      apiKey: '',
    );
    gateway = ProfileGateway.forConnection(
      ConnectionAccess(connection: connection, dashboardOAuth: null),
      WorkspaceScope(connectionId: connection.id, profileName: 'fresh-profile'),

      loadClientIdentity: loadTestWingClientIdentity,
    );
    subscription = server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final active = await WebSocketTransformer.upgrade(request);
        socket = active;
        active.listen((raw) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          if (frame['method'] == 'client.hello') {
            active.add(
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
            return;
          }
          expect(frame['method'], 'session.list');
          admission.complete(frame);
        }, onDone: socketClosed.complete);
        active.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'method': 'event',
            'params': {
              'type': 'gateway.ready',
              'payload': {'session_authority': true},
            },
          }),
        );
      } else {
        if (request.uri.path == '/') {
          request.response.write('window.__HERMES_SESSION_TOKEN__="fixture";');
        } else {
          expect(request.uri.path, '/api/sessions');
          expect(request.uri.queryParameters['profile'], 'fresh-profile');
          sessionReads++;
          request.response.headers.contentType = ContentType.json;
          request.response.statusCode = storeReady ? 200 : 503;
          request.response.write(
            jsonEncode(
              storeReady
                  ? {'sessions': []}
                  : {'detail': 'Session store is not initialized'},
            ),
          );
        }
        await request.response.close();
      }
    });
  }

  static Future<_ProfileAdmissionHost> start() async => _ProfileAdmissionHost(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
  );

  void reply(
    Map<String, dynamic> request, {
    Map<String, dynamic>? result,
    Map<String, dynamic>? error,
  }) {
    storeReady = error == null;
    socket!.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': request['id'],
        if (error != null) 'error': error else 'result': result,
      }),
    );
  }

  Future<void> close() async {
    gateway.close();
    await socket?.close();
    await subscription.cancel();
    await server.close(force: true);
  }
}
