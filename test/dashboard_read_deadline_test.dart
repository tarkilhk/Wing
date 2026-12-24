import 'support/wing_client_identity_fixture.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/dashboard_read_transport.dart';
import 'package:wing/core/models/hermes_profile.dart';

import 'support/loopback_http_fixtures.dart';

void main() {
  useRealHttpClientsForLoopbackFixtures();
  for (final outcome in ['complete', 'stalled', 'closed']) {
    testWidgets('progressing profile history $outcome uses an inactivity limit', (
      tester,
    ) async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      final savedReply = 'Saved reply ${List.filled(65536, 'x').join()}';
      final started = Completer<void>();
      final advances = List.generate(3, (_) => Completer<void>());
      final delivered = List.generate(3, (_) => Completer<void>());
      late HttpServer server;
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          if (request.uri.path == '/') {
            request.response.write(
              'window.__HERMES_SESSION_TOKEN__="fixture";',
            );
          } else {
            expect(request.uri.queryParameters['profile'], 'personal');
            request.response.headers.contentType = ContentType.json;
            final bytes = utf8.encode(
              jsonEncode({
                'session_id': 'chat',
                'messages': [
                  {'id': 1, 'role': 'assistant', 'content': savedReply},
                ],
                'pagination': {
                  'offset': 0,
                  'limit': 50,
                  'order': 'latest',
                  'returned': 1,
                  'has_more': false,
                  'next_cursor': null,
                },
              }),
            );
            final part = (bytes.length / 4).ceil();
            request.response.add(bytes.sublist(0, part));
            await request.response.flush();
            started.complete();
            for (var i = 0; i < advances.length; i++) {
              await advances[i].future;
              try {
                final begin = part * (i + 1);
                request.response.add(
                  bytes.sublist(begin, (begin + part).clamp(0, bytes.length)),
                );
                await request.response.flush();
              } on SocketException {
                break;
              } finally {
                delivered[i].complete();
              }
            }
          }
          await request.response.close();
        });
      });
      final gateway = ProfileGateway.forConnection(
        ConnectionAccess(
          connection: SavedConnection(
            id: 'slow-history',
            label: 'Fixture',
            host: '127.0.0.1',
            port: server.port,
            dashboardPortOverride: server.port,
            apiKey: '',
          ),
          dashboardOAuth: null,
        ),
        WorkspaceScope(connectionId: 'slow-history', profileName: 'personal'),

        loadClientIdentity: loadTestWingClientIdentity,
      );
      addTearDown(() async {
        for (final advance in advances) {
          if (!advance.isCompleted) advance.complete();
        }
        gateway.close();
        await tester.runAsync(() => server.close(force: true));
        HttpOverrides.global = previous;
      });
      ProfileHistoryPage? result;
      Object? failure;
      gateway
          .history('chat')
          .then<void>(
            (value) {
              result = value;
            },
            onError: (Object error) {
              failure = error;
            },
          );
      for (var i = 0; i < 100 && !started.isCompleted; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(started.isCompleted, isTrue);
      for (var i = 0; i < (outcome == 'complete' ? 3 : 2); i++) {
        await tester.pump(const Duration(seconds: 20));
        expect(
          failure,
          isNull,
          reason:
              'History is still receiving bytes after ${(i + 1) * 20} seconds',
        );
        expect(result, isNull);
        advances[i].complete();
        for (var n = 0; n < 100 && !delivered[i].isCompleted; n++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(delivered[i].isCompleted, isTrue);
        // Let the real socket deliver its chunk before advancing the virtual clock.
        for (var n = 0; n < 5; n++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
      }
      if (outcome == 'stalled') {
        await tester.pump(const Duration(seconds: 46));
        expect(failure, isA<DashboardReadTimeout>());
      } else if (outcome == 'closed') {
        gateway.close();
      }
      for (var i = 0; i < 100 && result == null && failure == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      if (outcome == 'complete') {
        expect(failure, isNull);
        expect(result!.rows.single['content'], savedReply);
      } else {
        expect(failure, isNotNull);
        expect(result, isNull);
      }
      gateway.close();
      // Drain dart:io's pooled-connection idle timer in the widget clock.
      await tester.pump(const Duration(seconds: 15));
    });
  }

  test('closing an image reader preserves shared in-flight login', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final loginStarted = Completer<void>();
    final finishLogin = Completer<void>();
    var logins = 0;
    final subscription = server.listen((request) async {
      if (request.uri.path == '/auth/password-login') {
        logins++;
        await utf8.decoder.bind(request).join();
        loginStarted.complete();
        await finishLogin.future;
        request.response.headers.add(
          'set-cookie',
          'hermes_session_at=shared; Path=/',
        );
        request.response.write('{}');
      } else {
        expect(request.headers.value('cookie'), 'hermes_session_at=shared');
        request.response.add(utf8.encode('image'));
      }
      await request.response.close();
    });
    final connection = DashboardClient(
      host: '127.0.0.1',
      port: server.port,
      username: 'fixture',
      password: 'fixture',
    );
    final first = connection.forkReads();
    final second = connection.forkReads();
    addTearDown(() async {
      if (!finishLogin.isCompleted) finishLogin.complete();
      first.close();
      second.close();
      connection.close();
      await server.close(force: true);
      await subscription.cancel();
    });
    final cancelled = expectLater(
      first.apiGetBytes('fs/download'),
      throwsA(isA<DashboardRequestNotSentException>()),
    );
    final surviving = second.apiGetBytes('fs/download');
    await loginStarted.future.timeout(const Duration(seconds: 2));
    first.close();
    finishLogin.complete();
    await cancelled;
    expect((await surviving).body, 'image');
    expect(logins, 1);
  });

  test(
    'image readers share renewal and retain newer cookies after a late 401',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var logins = 0;
      var rejected = 0;
      final renewedRead = Completer<void>();
      final subscription = server.listen((request) async {
        if (request.uri.path == '/auth/password-login') {
          logins++;
          await utf8.decoder.bind(request).join();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=cookie-$logins; Path=/',
          );
          request.response.write('{}');
        } else if (request.headers.value('cookie') ==
            'hermes_session_at=cookie-1') {
          rejected++;
          if (rejected == 2) await renewedRead.future;
          request.response.statusCode = HttpStatus.unauthorized;
        } else {
          expect(request.headers.value('cookie'), 'hermes_session_at=cookie-2');
          if (!renewedRead.isCompleted) renewedRead.complete();
          request.response.add(utf8.encode('image'));
        }
        await request.response.close();
      });
      final connection = DashboardClient(
        host: '127.0.0.1',
        port: server.port,
        username: 'fixture',
        password: 'fixture',
      );
      final first = connection.forkReads();
      final second = connection.forkReads();
      addTearDown(() async {
        if (!renewedRead.isCompleted) renewedRead.complete();
        first.close();
        second.close();
        connection.close();
        await server.close(force: true);
        await subscription.cancel();
      });
      final responses = await Future.wait([
        first.apiGetBytes('fs/download'),
        second.apiGetBytes('fs/download'),
      ]).timeout(const Duration(seconds: 3));
      expect(responses.map((response) => response.body), ['image', 'image']);
      expect(rejected, 2);
      expect(logins, 2);
      expect((await first.apiGetBytes('fs/download')).body, 'image');
      expect(logins, 2);
    },
  );

  test(
    'an explicitly distinct file origin never receives workspace cookies',
    () async {
      final primary = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final files = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var primaryLogins = 0;
      var fileLogins = 0;
      final primarySubscription = primary.listen((request) async {
        if (request.uri.path == '/auth/password-login') {
          primaryLogins++;
          await utf8.decoder.bind(request).join();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=primary; Path=/',
          );
        } else {
          expect(request.headers.value('cookie'), 'hermes_session_at=primary');
        }
        request.response.write('{}');
        await request.response.close();
      });
      final filesSubscription = files.listen((request) async {
        if (request.uri.path == '/auth/password-login') {
          fileLogins++;
          expect(request.headers.value('cookie'), isNull);
          await utf8.decoder.bind(request).join();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=files; Path=/',
          );
          request.response.write('{}');
        } else {
          expect(request.headers.value('cookie'), 'hermes_session_at=files');
          request.response.add([1, 2, 3]);
        }
        await request.response.close();
      });
      final owner = ProfileGatewayConnection(
        ConnectionAccess(
          connection: SavedConnection(
            id: 'origins',
            label: 'Origins',
            host: '127.0.0.1',
            port: 1,
            apiKey: '',
            dashboardPortOverride: primary.port,
            dashboardUsername: 'fixture',
            dashboardPassword: 'fixture',
            desktopGatewayUrl: 'http://localhost:${files.port}',
          ),
          dashboardOAuth: null,
        ),

        loadClientIdentity: loadTestWingClientIdentity,
      );
      final gateway = owner.create(
        WorkspaceScope(connectionId: 'origins', profileName: 'default'),
      );
      addTearDown(() async {
        gateway.close();
        owner.close();
        await primary.close(force: true);
        await files.close(force: true);
        await primarySubscription.cancel();
        await filesSubscription.cancel();
      });
      await gateway.read('profiles');
      for (var i = 0; i < 3; i++) {
        final reader = owner.createFileReadClient();
        try {
          expect((await reader.apiGetBytes('fs/download')).bodyBytes, [
            1,
            2,
            3,
          ]);
        } finally {
          reader.close();
        }
      }
      expect(primaryLogins, 1);
      expect(fileLogins, 1);
    },
  );

  for (final stage in ['headers', 'body', 'authentication', 'ticket']) {
    test('stalled $stage times out and closes the actual socket', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = Completer<void>();
      final disconnected = Completer<void>();
      Socket? peer;
      final serverSub = server.listen((socket) {
        peer = socket;
        var responded = false;
        socket.listen(
          (_) {
            if (!accepted.isCompleted) accepted.complete();
            if (stage == 'body' && !responded) {
              responded = true;
              socket.write('HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nx');
            }
          },
          onDone: () {
            if (!disconnected.isCompleted) disconnected.complete();
          },
          onError: (Object _) {
            if (!disconnected.isCompleted) disconnected.complete();
          },
        );
      });
      final client = DashboardClient(
        host: '127.0.0.1',
        port: server.port,
        proxied: stage != 'authentication',
        readTimeout: const Duration(milliseconds: 150),
      );
      addTearDown(() async {
        client.close();
        peer?.destroy();
        await serverSub.cancel();
        await server.close();
      });
      final request = stage == 'ticket'
          ? client.mintWebSocketTicket()
          : client.apiGetBytes('fs/download', maxBytes: 1024);
      final assertion = expectLater(request, throwsA(isA<TimeoutException>()));
      await accepted.future.timeout(const Duration(seconds: 2));
      await assertion;
      await disconnected.future.timeout(const Duration(seconds: 2));
    });
  }

  test(
    'closing the owner cancels a pending download before its deadline',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = Completer<void>();
      final serverSub = server.listen((request) {
        accepted.complete();
      });
      final client = DashboardClient(
        host: '127.0.0.1',
        port: server.port,
        proxied: true,
        readTimeout: const Duration(seconds: 30),
      );
      addTearDown(() async {
        client.close();
        await server.close(force: true);
        await serverSub.cancel();
      });
      final assertion = expectLater(
        client.apiGetBytes('fs/download'),
        throwsA(isA<Exception>()),
      );
      await accepted.future.timeout(const Duration(seconds: 2));
      client.close();
      await assertion.timeout(const Duration(seconds: 2));
    },
  );

  test(
    'a successful response and one authentication retry remain supported',
    () async {
      var tokens = 0;
      var reads = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final serverSub = server.listen((request) async {
        if (request.uri.path == '/') {
          tokens++;
          request.response.write(
            'window.__HERMES_SESSION_TOKEN__="token-$tokens";',
          );
        } else {
          reads++;
          expect(
            request.headers.value('x-hermes-session-token'),
            'token-$tokens',
          );
          if (reads == 1) {
            request.response.statusCode = HttpStatus.unauthorized;
          } else {
            request.response.add(utf8.encode('report'));
          }
        }
        await request.response.close();
      });
      final client = DashboardClient(host: '127.0.0.1', port: server.port);
      addTearDown(() async {
        client.close();
        await server.close(force: true);
        await serverSub.cancel();
      });
      final response = await client.apiGetBytes('fs/download', maxBytes: 6);
      expect(response.body, 'report');
      expect(tokens, 2);
      expect(reads, 2);
    },
  );

  for (final kind in [
    'apiPost',
    'apiPut',
    'apiPatch',
    'apiDeleteResult',
    'apiWriteOwned',
    'apiPostMultipart',
    'cronRequest',
  ]) {
    for (final stage in ['headers', 'body']) {
      test(
        '$kind stalled $stage enforces default deadline and closes actual socket',
        () async {
          final server = await ServerSocket.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          final accepted = Completer<void>();
          final disconnected = Completer<void>();
          Socket? peer;
          final serverSub = server.listen((socket) {
            peer = socket;
            var responded = false;
            socket.listen(
              (_) {
                if (!accepted.isCompleted) accepted.complete();
                if (stage == 'body' && !responded) {
                  responded = true;
                  socket.write(
                    'HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n{"ok":',
                  );
                }
              },
              onDone: () {
                if (!disconnected.isCompleted) disconnected.complete();
              },
              onError: (Object _) {
                if (!disconnected.isCompleted) disconnected.complete();
              },
            );
          });
          final client = DashboardClient(
            host: '127.0.0.1',
            port: server.port,
            proxied: true,
            readTimeout: const Duration(milliseconds: 150),
          );
          addTearDown(() async {
            client.close();
            peer?.destroy();
            await serverSub.cancel();
            await server.close();
          });

          var dispatched = false;
          final Future<Map<String, dynamic>> request = switch (kind) {
            'apiPost' => client.apiPost('sessions/write', body: {'a': 1}),
            'apiPut' => client.apiPut('sessions/write', body: {'a': 1}),
            'apiPatch' => client.apiPatch('sessions/write', body: {'a': 1}),
            'apiDeleteResult' => client.apiDeleteResult('sessions/write'),
            'apiWriteOwned' => client.apiWriteOwned(
              'PATCH',
              'sessions/write',
              body: {'a': 1},
              canDispatch: () => true,
              onDispatched: () => dispatched = true,
            ),
            'apiPostMultipart' => client.apiPostMultipart(
              'files/upload',
              fieldName: 'file',
              bytes: Uint8List.fromList(const [1, 2, 3, 4]),
              filename: 'sample.bin',
            ),
            'cronRequest' => client.cronRequest('POST', 'cron/jobs', const {}, {
              'name': 'check',
            }),
            _ => throw StateError('Unexpected kind: $kind'),
          };
          final assertion = expectLater(
            request,
            throwsA(
              isA<TimeoutException>().having(
                (error) => error is DashboardRequestNotSentException,
                'not wrapped as unsent after dispatch',
                isFalse,
              ),
            ),
          );
          await accepted.future.timeout(const Duration(seconds: 2));
          await assertion;
          await disconnected.future.timeout(const Duration(seconds: 2));
          if (kind == 'apiWriteOwned') {
            expect(dispatched, isTrue);
          }
        },
      );
    }
  }

  for (final kind in ['apiPost', 'apiPostMultipart']) {
    test(
      'closing the owner cancels an in-flight $kind and closes the socket',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final accepted = Completer<void>();
        final disconnected = Completer<void>();
        Socket? peer;
        final serverSub = server.listen((socket) {
          peer = socket;
          socket.listen(
            (_) {
              if (!accepted.isCompleted) accepted.complete();
            },
            onDone: () {
              if (!disconnected.isCompleted) disconnected.complete();
            },
            onError: (Object _) {
              if (!disconnected.isCompleted) disconnected.complete();
            },
          );
        });
        final client = DashboardClient(
          host: '127.0.0.1',
          port: server.port,
          proxied: true,
          readTimeout: const Duration(seconds: 30),
        );
        addTearDown(() async {
          client.close();
          peer?.destroy();
          await serverSub.cancel();
          await server.close();
        });
        final Future<Map<String, dynamic>> request = kind == 'apiPost'
            ? client.apiPost('sessions/write', body: {'a': 1})
            : client.apiPostMultipart(
                'files/upload',
                fieldName: 'file',
                bytes: Uint8List.fromList(const [1, 2, 3]),
                filename: 'sample.bin',
              );
        final assertion = expectLater(request, throwsA(isA<Exception>()));
        await accepted.future.timeout(const Duration(seconds: 2));
        client.close();
        await assertion.timeout(const Duration(seconds: 2));
        await disconnected.future.timeout(const Duration(seconds: 2));
      },
    );
  }

  test(
    'stalled authentication on owned write and multipart times out without dispatching',
    () async {
      final tokenGate = Completer<http.Response>();
      var writes = 0;
      var dispatched = 0;
      final client = DashboardClient(
        host: 'server',
        readTimeout: const Duration(milliseconds: 100),
        httpClient: MockClient((request) async {
          if (request.url.path == '/') return tokenGate.future;
          writes++;
          return http.Response('{"ok":true}', 200);
        }),
      );
      addTearDown(client.close);

      await expectLater(
        client.apiWriteOwned(
          'PATCH',
          'sessions/write',
          body: {'title': 'hello'},
          canDispatch: () => true,
          onDispatched: () => dispatched++,
        ),
        throwsA(isA<DashboardRequestNotSentException>()),
      );
      await expectLater(
        client.apiPostMultipart(
          'files/upload',
          fieldName: 'file',
          bytes: Uint8List.fromList(const [1, 2, 3]),
          filename: 'sample.bin',
        ),
        throwsA(isA<DashboardRequestNotSentException>()),
      );
      tokenGate.complete(
        http.Response('window.__HERMES_SESSION_TOKEN__="late";', 200),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(writes, 0);
      expect(dispatched, 0);
    },
  );

  test(
    'apiPostMultipart succeeds, supports one 401 auth retry, and handles progressing bodies',
    () async {
      var tokens = 0;
      var uploads = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final serverSub = server.listen((request) async {
        if (request.uri.path == '/') {
          tokens++;
          request.response.write(
            'window.__HERMES_SESSION_TOKEN__="tok-$tokens";',
          );
          await request.response.close();
          return;
        }
        await request.drain<void>();
        uploads++;
        if (uploads == 1) {
          request.response.statusCode = HttpStatus.unauthorized;
          await request.response.close();
          return;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"uploaded":');
        await request.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        request.response.write('true}');
        await request.response.close();
      });
      final client = DashboardClient(
        host: '127.0.0.1',
        port: server.port,
        readTimeout: const Duration(milliseconds: 150),
      );
      addTearDown(() async {
        client.close();
        await serverSub.cancel();
        await server.close(force: true);
      });
      final result = await client.apiPostMultipart(
        'files/upload',
        fieldName: 'file',
        bytes: Uint8List.fromList(const [1, 2, 3]),
        filename: 'sample.bin',
        fields: const {'profile': 'default'},
        timeout: const Duration(milliseconds: 250),
      );
      expect(result, {'uploaded': true});
      expect(tokens, 2);
      expect(uploads, 2);
    },
  );
}
