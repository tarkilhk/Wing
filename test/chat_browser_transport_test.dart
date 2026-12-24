import 'support/wing_client_identity_fixture.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'dart:convert';
import 'dart:async';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/session_visibility.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'dart:io';

import 'support/gateway_application_requests.dart';
import 'support/canonical_gateway_fixture.dart';
import 'package:wing/core/services/ws_client.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/chat_browser_preferences.dart';
import 'package:wing/core/services/bots_repository.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/chat_browser_data.dart';
import 'package:wing/core/services/connection_diagnostics.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/server_connection_status.dart';
import 'package:wing/core/services/workspace_recents_session.dart';

class _StartupTransportMetrics {
  int profilesRequests = 0;
  int profilesActiveRequests = 0;
  int wsTickets = 0;
  int wsConnections = 0;
  int projectsTreeRpcs = 0;
  int sessionListProbeRpcs = 0;
  int inboxListRpcs = 0;
  int closedSockets = 0;
}

void main() {
  test('read acknowledgement supplies stock mutation identity', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final patches = <Map<String, dynamic>>[];
    final snapshots = <Uri>[];
    final subscription = server.listen((request) async {
      Object result;
      if (request.uri.path == '/auth/password-login') {
        await request.drain<void>();
        request.response.headers.add(
          'set-cookie',
          'hermes_session_at=fixture; Path=/',
        );
        result = <String, Object>{};
      } else if (request.uri.path.endsWith('/mutation-snapshot')) {
        snapshots.add(request.uri);
        result = {
          'session_id': 'chat',
          'exists': true,
          'runtime_revision': 7,
          'runtime_generation': 3,
        };
      } else if (request.method == 'PATCH') {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        patches.add(body);
        if (body['request_id'] is! String || body['expected_revision'] != 7) {
          request.response.statusCode = 409;
          result = {'detail': 'mutation_identity_required'};
        } else {
          result = {'ok': true, 'unread': false};
        }
      } else {
        result = switch (request.uri.path) {
          '/api/profiles' => {
            'profiles': [
              {'name': 'personal'},
            ],
          },
          '/api/profiles/active' => {
            'current': 'personal',
            'active': 'personal',
          },
          _ => throw StateError(
            'Unexpected fixture route: ${request.uri.path}',
          ),
        };
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(result));
      await request.response.close();
    });
    final gateway = ProfileGateway.forConnection(
      ConnectionAccess(
        connection: SavedConnection(
          id: 'read-receipt',
          label: 'Fixture',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      ),
      WorkspaceScope(connectionId: 'read-receipt', profileName: 'personal'),

      loadClientIdentity: loadTestWingClientIdentity,
    );
    addTearDown(() async {
      gateway.close();
      await subscription.cancel();
      await server.close(force: true);
    });
    final result = await gateway.updateSession('chat', {
      'unread': false,
    }, canDispatch: () => true);
    expect(result['ok'], true);
    expect(snapshots.single.queryParameters['profile'], 'personal');
    expect(patches.single, containsPair('profile', 'personal'));
    expect(patches.single, containsPair('expected_generation', 3));
    expect(patches.single['request_id'], isNotEmpty);
  });

  test(
    'updateSession advances canonical revision from acknowledged sidebar receipt',
    () async {
      final gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: 'sidebar-rev', profileName: 'a'),
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'a')],
          currentName: 'a',
          activeName: 'a',
        ),
        get: (endpoint, query) async => {
          'session_id': 'chat',
          'exists': true,
          'runtime_revision': 4,
          'runtime_generation': 2,
        },
        ownedPatch: (endpoint, body, canDispatch, onDispatched) async => {
          'ok': true,
          'session_id': 'chat',
          'operation': 'sidebar',
          'revision': 5,
          'execution_generation': 2,
        },
        rpc: (_, _) async => const {},
        loadClientIdentity: loadTestWingClientIdentity,
      );
      addTearDown(gateway.close);
      gateway.canonical.snapshot({
        'session_id': 'chat',
        'revision': 4,
        'execution_generation': 2,
        'authority_epoch': 1,
        'replay_epoch': 'epoch-1',
        'last_sequence': 10,
        'subscription_id': 'sub-1',
        'pending': const [],
      });

      await gateway.updateSession('chat', {
        'unread': false,
      }, canDispatch: () => true);

      expect(gateway.canonical.session('chat')!.revision, 5);
      expect(
        gateway.canonical.mutation('chat', 'compress', const {
          'focus': '--preview',
        })['expected_revision'],
        5,
      );
    },
  );

  Map<String, dynamic> mutationSnapshot() => {
    'session_id': 'chat',
    'exists': true,
    'runtime_revision': 7,
    'runtime_generation': 3,
  };

  for (final owner in ['old', 'conversation-root']) {
    test(
      'workspace move prepares saved chat before fencing owner $owner',
      () async {
        var prepared = false;
        final order = <String>[];
        final gateway = ProfileGateway(
          scope: WorkspaceScope(connectionId: 'move', profileName: 'personal'),
          discover: () async => const ProfileDiscovery(
            profiles: [HermesProfile(name: 'personal')],
            currentName: 'personal',
            activeName: 'personal',
          ),
          get: (endpoint, query) async {
            order.add('snapshot');
            if (prepared) expect(endpoint, 'sessions/$owner/mutation-snapshot');
            return {
              'session_id': prepared ? owner : 'old',
              'exists': true,
              'runtime_revision': prepared ? 2 : 0,
              'runtime_generation': prepared ? 1 : 0,
            };
          },
          rpc: (method, params) async {
            expect(params['profile'], 'personal');
            if (method == 'session.resume') {
              order.add('prepare');
              expect(params['session_id'], 'old');
              expect(params['omit_messages'], true);
              prepared = true;
              return {
                ...canonicalSnapshotFields,
                'session_id': owner,
                'stored_session_id': 'old',
                'info': {'profile_name': 'personal'},
              };
            }
            order.add('move');
            if (!prepared) {
              throw JsonRpcError(
                method,
                'runtime_coordination_required',
                code: 4001,
                reason: 'runtime_coordination_required',
              );
            }
            expect(method, 'session.mutate');
            expect(params['session_id'], owner);
            expect(params['expected_revision'], 2);
            expect(params['expected_generation'], 1);
            expect(params['payload'], {'cwd': '/project'});
            return {
              'session_id': owner,
              'operation': 'workspace',
              'revision': 3,
              'execution_generation': 2,
              'cwd': '/project',
            };
          },
        );
        addTearDown(gateway.close);
        expect(
          (await gateway.moveSession(
            'old',
            '/project',
            canDispatch: () => true,
          ))['cwd'],
          '/project',
        );
        expect(order, ['prepare', 'snapshot', 'move']);
      },
    );
  }

  for (final refusal in ['departure', 'close', 'wrong-profile', 'conflict']) {
    test('workspace move refuses $refusal without replaying writes', () async {
      var active = true, preparations = 0, snapshots = 0, writes = 0;
      late ProfileGateway gateway;
      gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: 'move', profileName: 'personal'),
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'personal')],
          currentName: 'personal',
          activeName: 'personal',
        ),
        get: (endpoint, query) async {
          snapshots++;
          return {
            'session_id': 'old',
            'exists': true,
            'runtime_revision': 0,
            'runtime_generation': 0,
          };
        },
        rpc: (method, params) async {
          if (method == 'session.resume') {
            preparations++;
            if (refusal == 'departure') active = false;
            if (refusal == 'close') gateway.close();
            return {
              ...canonicalSnapshotFields,
              'session_id': 'old',
              'stored_session_id': 'old',
              'info': {
                'profile_name': refusal == 'wrong-profile'
                    ? 'work'
                    : 'personal',
              },
            };
          }
          writes++;
          throw JsonRpcError(
            method,
            'revision_conflict',
            code: 4001,
            reason: 'revision_conflict',
          );
        },
      );
      addTearDown(gateway.close);
      await expectLater(
        gateway.moveSession('old', '/project', canDispatch: () => active),
        throwsA(
          refusal == 'conflict'
              ? isA<JsonRpcError>()
              : refusal == 'wrong-profile'
              ? isA<FormatException>()
              : isA<DashboardRequestNotSentException>(),
        ),
      );
      expect(preparations, 1);
      expect(snapshots, refusal == 'conflict' ? 1 : 0);
      expect(writes, refusal == 'conflict' ? 1 : 0);
    });
  }

  ProfileGateway mutationGateway(ScopedGet read, ScopedOwnedPost patch) =>
      ProfileGateway(
        scope: WorkspaceScope(
          connectionId: 'mutation',
          profileName: 'personal',
        ),
        get: read,
        rpc: (_, _) async => throw StateError('No RPC expected'),
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'personal')],
          currentName: 'personal',
          activeName: 'personal',
        ),
        ownedPatch: patch,
      );

  for (final retirement in ['departure', 'close']) {
    test('session update $retirement during snapshot sends no PATCH', () async {
      final entered = Completer<void>(), release = Completer<void>();
      var active = true, writes = 0;
      final gateway = mutationGateway(
        (endpoint, query) async {
          expect(endpoint, 'sessions/chat/mutation-snapshot');
          expect(query['profile'], 'personal');
          entered.complete();
          await release.future;
          return mutationSnapshot();
        },
        (_, _, _, _) async {
          writes++;
          return {'ok': true};
        },
      );
      addTearDown(() {
        if (!release.isCompleted) release.complete();
        gateway.close();
      });
      final pending = gateway.updateSession('chat', {
        'unread': false,
      }, canDispatch: () => active);
      final checked = expectLater(
        pending,
        throwsA(isA<DashboardRequestNotSentException>()),
      );
      await entered.future.timeout(const Duration(seconds: 5));
      if (retirement == 'departure') {
        active = false;
      } else {
        gateway.close();
      }
      release.complete();
      await checked;
      expect(writes, 0);
    });
  }

  for (final invalid in [
    {'session_id': 'other'},
    {'exists': false},
    {'runtime_revision': null},
    {'runtime_generation': -1},
  ]) {
    test(
      'session update rejects invalid snapshot $invalid before PATCH',
      () async {
        var writes = 0;
        final gateway = mutationGateway(
          (_, _) async => {...mutationSnapshot(), ...invalid},
          (_, _, _, _) async {
            writes++;
            return {'ok': true};
          },
        );
        addTearDown(gateway.close);
        await expectLater(
          gateway.updateSession('chat', {
            'unread': false,
          }, canDispatch: () => true),
          throwsFormatException,
        );
        expect(writes, 0);
      },
    );
  }

  test(
    'session update captures flags before snapshot and issues distinct identities',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      final patches = <Map<String, dynamic>>[];
      final gateway = mutationGateway(
        (_, _) async {
          if (!entered.isCompleted) entered.complete();
          await release.future;
          return mutationSnapshot();
        },
        (_, body, canDispatch, onDispatched) async {
          expect(canDispatch(), true);
          onDispatched();
          patches.add(body);
          return {'ok': true, 'unread': body['unread']};
        },
      );
      addTearDown(() {
        if (!release.isCompleted) release.complete();
        gateway.close();
      });
      final flags = <String, dynamic>{'unread': false};
      final pending = gateway.updateSession(
        'chat',
        flags,
        canDispatch: () => true,
      );
      await entered.future.timeout(const Duration(seconds: 5));
      flags['unread'] = true;
      release.complete();
      await pending;
      await gateway.updateSession('chat', flags, canDispatch: () => true);
      expect(patches.map((body) => body['unread']), [false, true]);
      expect(patches.map((body) => body['request_id']).toSet(), hasLength(2));
    },
  );

  test(
    'session revision conflict is surfaced without replaying the update',
    () async {
      var writes = 0;
      final gateway = mutationGateway((_, _) async => mutationSnapshot(), (
        _,
        _,
        _,
        _,
      ) async {
        writes++;
        throw const DashboardHttpException(409, 'sessions/chat');
      });
      addTearDown(gateway.close);
      await expectLater(
        gateway.updateSession('chat', {
          'unread': false,
        }, canDispatch: () => true),
        throwsA(
          isA<DashboardHttpException>().having(
            (e) => e.statusCode,
            'status',
            409,
          ),
        ),
      );
      expect(writes, 1);
    },
  );

  test(
    'retired captured browser PATCH held at authentication sends zero writes',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final entered = Completer<void>(), release = Completer<void>();
      var writes = 0;
      final subscription = server.listen((request) async {
        Object result;
        if (request.uri.path == '/auth/password-login') {
          await request.drain<void>();
          entered.complete();
          await release.future;
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=fixture; Path=/',
          );
          result = <String, Object>{};
        } else if (request.method == 'PATCH') {
          writes++;
          result = {'ok': true};
        } else {
          result = switch (request.uri.path) {
            '/api/profiles' => {
              'profiles': [
                {'name': 'personal'},
              ],
            },
            '/api/profiles/active' => {
              'current': 'personal',
              'active': 'personal',
            },
            _ => throw StateError(
              'Unexpected fixture route: ${request.uri.path}',
            ),
          };
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(result));
        await request.response.close();
      });
      final connection = SavedConnection(
        id: 'held',
        label: 'Fixture',
        host: '127.0.0.1',
        port: server.port,
        dashboardPortOverride: server.port,
        apiKey: '',
        dashboardUsername: 'fixture',
        dashboardPassword: 'fixture',
      );
      final gateway = ProfileGateway.forConnection(
        ConnectionAccess(connection: connection, dashboardOAuth: null),
        WorkspaceScope(
          connectionId: 'held',
          profileName: 'personal',
          connectionIdentity: 'held-auth',
        ),

        loadClientIdentity: loadTestWingClientIdentity,
      );
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        gateway.close();
        await subscription.cancel();
        await server.close(force: true);
      });
      var active = true;
      final pending = gateway.updateSession('chat', {
        'unread': false,
      }, canDispatch: () => active);
      final checked = expectLater(
        pending,
        throwsA(isA<DashboardRequestNotSentException>()),
      );
      await entered.future.timeout(const Duration(seconds: 5));
      active = false;
      release.complete();
      await checked;
      expect(writes, 0);
    },
  );

  test(
    'profile browsing reuses one sign-in without closing the live socket',
    () async {
      final prematureReads = <Map<String, dynamic>>[];
      final previousPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message != null && message.startsWith('[WingConnection] ')) {
          final event =
              jsonDecode(message.substring('[WingConnection] '.length))
                  as Map<String, dynamic>;
          if (event['event'] == 'gateway.rpc_failed' &&
              event['rpc_method'] == 'session.list') {
            prematureReads.add(event);
          }
        }
        previousPrint(message, wrapWidth: wrapWidth);
      };
      addTearDown(() => debugPrint = previousPrint);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      final requestedProfiles = <String>{};
      var logins = 0;
      final subscription = server.listen((request) async {
        if (request.uri.path == '/api/ws') {
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          gatewayApplicationRequests(socket).listen((raw) {
            final rpc = jsonDecode(raw as String) as Map;
            final params = rpc['params'] as Map;
            requestedProfiles.add(params['profile'] as String);
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': rpc['id'],
                'result':
                    const {
                      'session.active_list',
                      'session.list',
                    }.contains(rpc['method'])
                    ? {'sessions': []}
                    : {'projects': []},
              }),
            );
          });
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
          return;
        }
        Object result;
        if (request.uri.path == '/auth/password-login') {
          logins++;
          await request.drain<void>();
          if (logins > 1) {
            request.response.statusCode = HttpStatus.tooManyRequests;
            await request.response.close();
            return;
          }
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=fixture; Path=/',
          );
          result = <String, Object>{};
        } else {
          expect(request.headers.value('cookie'), 'hermes_session_at=fixture');
          result = switch (request.uri.path) {
            '/api/profiles' => {
              'profiles': [
                {'name': 'personal'},
                {'name': 'work'},
              ],
            },
            '/api/profiles/active' => {
              'current': 'personal',
              'active': 'personal',
            },
            '/api/auth/ws-ticket' => {'ticket': 'fixture-ticket'},
            '/api/sessions' => {
              'sessions': [],
              'offset': int.parse(request.uri.queryParameters['offset']!),
              'limit': int.parse(request.uri.queryParameters['limit']!),
              'total': 0,
            },
            '/api/plugins/wing/sessions/v1' => () {
              request.response.statusCode = HttpStatus.notFound;
              return {'detail': 'Not Found'};
            }(),
            _ => throw StateError('Unexpected fixture route'),
          };
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(result));
        await request.response.close();
      });
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'test',
          label: 'Fixture',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      );
      final gateways = ProfileGatewayConnection(
        access,
        loadClientIdentity: loadTestWingClientIdentity,
      );
      addTearDown(gateways.close);
      final controller = ProfileWorkspaceController(
        access: access,
        gatewayFactory: gateways.create,
        connectionIdentity: 'fixture',
        preferences: preferences,
        appPreferences: appPreferences,
      );
      final browser = ChatBrowserData(controller);
      addTearDown(() async {
        browser.dispose();
        controller.dispose();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });
      await controller.initialize();
      expect(controller.initialized, isTrue);
      final owner = controller.current;
      await browser.chooseVisibility(SessionVisibility.all);
      expect(
        prematureReads,
        isEmpty,
        reason: 'A healthy server must not trigger unopened-socket failures',
      );
      expect(
        controller.browserResource('work').loaded,
        isFalse,
        reason: 'Read-only browsing must not start conversation recovery',
      );
      expect(controller.browserResource('work').reconnectScheduled, isFalse);
      for (var i = 0; i < 5; i++) {
        await browser.refresh(archivedOnly: false);
        expect(
          browser.state.profiles.values.where(
            (profile) => profile.error != null,
          ),
          isEmpty,
        );
      }
      expect(
        browser.state.profiles.values.where((profile) => profile.error != null),
        isEmpty,
      );
      expect(requestedProfiles, containsAll(['personal', 'work']));
      expect(controller.current, same(owner));
      expect(await owner!.gateway.call('session.active_list'), {
        'sessions': [],
      });
      expect(controller.connectionStatus.description, 'Connected');
      expect(
        logins,
        1,
        reason: 'profile readers share the saved connection authentication',
      );
    },
  );

  test(
    'multi-profile cold startup reuses one discovery, one socket, and one project tree per profile',
    () async {
      const profileNames = ['default', 'b', 'c', 'm', 'p'];
      const sessionsPerProfile = 320;
      const recentPerProfile = 4;

      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      final metrics = _StartupTransportMetrics();
      final sockets = <WebSocket>[];
      var chatsReady = false;
      var inboxRequestedBeforeChatsReady = false;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

      List<Map<String, dynamic>> sessionsFor(String profile) => [
        for (var i = 0; i < sessionsPerProfile; i++)
          {
            'id': '$profile-chat-$i',
            'title': 'Chat $i',
            'source': 'desktop',
            'profile': profile,
            'last_active': i < recentPerProfile
                ? now - (i * 60)
                : now - 200000 - (i * 60),
          },
      ];

      final subscription = server.listen((request) async {
        if (request.uri.path == '/api/ws') {
          metrics.wsConnections++;
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          socket.done.whenComplete(() => metrics.closedSockets++);
          gatewayApplicationRequests(socket).listen((raw) async {
            final rpc = jsonDecode(raw as String) as Map;
            final method = rpc['method'] as String;
            final params = (rpc['params'] as Map?) ?? const {};
            if (method == 'projects.tree') {
              metrics.projectsTreeRpcs++;
              await Future<void>.delayed(const Duration(milliseconds: 20));
            } else if (method == 'session.list' && params['limit'] == 1) {
              metrics.sessionListProbeRpcs++;
            } else if (method == 'inbox.list') {
              metrics.inboxListRpcs++;
              if (!chatsReady) inboxRequestedBeforeChatsReady = true;
            }
            final profile = (params['profile'] as String?) ?? 'default';
            final Object result = switch (method) {
              'session.list' => {'sessions': []},
              'session.active_list' => {'sessions': []},
              'inbox.list' => {'items': [], 'unread_count': 0},
              'groups.list' => {'rooms': [], 'next_offset': null},
              'projects.tree' => {
                'projects': [
                  {
                    'id': '$profile-proj',
                    'label': 'Project $profile',
                    'path': '/work/$profile',
                    'lastActive': now,
                    'sessionIds': [
                      for (var i = 0; i < 10; i++) '$profile-chat-$i',
                    ],
                  },
                  {
                    'id': 'home',
                    'label': 'Home',
                    'isNoProject': true,
                    'lastActive': now,
                    'sessionIds': [
                      for (var i = 10; i < sessionsPerProfile; i++)
                        '$profile-chat-$i',
                    ],
                  },
                ],
              },
              _ => <String, Object?>{},
            };
            if (socket.readyState == WebSocket.open) {
              socket.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': rpc['id'],
                  'result': result,
                }),
              );
            }
          });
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
          return;
        }

        final path = request.uri.path;
        if (path == '/auth/password-login') {
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=fixture; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }

        late final Object payload;
        if (path == '/api/profiles') {
          metrics.profilesRequests++;
          payload = {
            'profiles': [
              for (final name in profileNames) {'name': name},
            ],
          };
        } else if (path == '/api/profiles/active') {
          metrics.profilesActiveRequests++;
          payload = {'current': 'default', 'active': 'default'};
        } else if (path == '/api/auth/ws-ticket') {
          metrics.wsTickets++;
          payload = {'ticket': 'ticket-${metrics.wsTickets}'};
        } else if (path == '/api/sessions') {
          final profile = request.uri.queryParameters['profile'] ?? 'default';
          final offset = int.parse(
            request.uri.queryParameters['offset'] ?? '0',
          );
          final limit = int.parse(
            request.uri.queryParameters['limit'] ?? '50',
          );
          final rows = sessionsFor(profile);
          payload = {
            'sessions': rows.skip(offset).take(limit).toList(),
            'offset': offset,
            'limit': limit,
            'total': rows.length,
          };
        } else if (path.startsWith('/api/sessions/') &&
            path.endsWith('/messages')) {
          payload = {
            'messages': [
              {
                'id': 1,
                'role': 'assistant',
                'content': 'Recent reply',
                'timestamp': now - 30,
              },
            ],
            'offset': 0,
            'limit': 20,
            'has_more': false,
          };
        } else {
          payload = <String, Object?>{};
        }

        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(payload));
        await request.response.close();
      });

      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'startup-budget',
          label: 'Budget',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      );
      final gateways = ProfileGatewayConnection(
        access,
        loadClientIdentity: loadTestWingClientIdentity,
      );
      final controller = ProfileWorkspaceController(
        access: access,
        connectionIdentity: 'startup-budget',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: gateways.create,
        readOnlyGatewayFactory: gateways.createReadOnly,
        onAttention: (_) async {},
      );
      final bots = BotsSession((_) async => const []);
      final recents = WorkspaceRecentsSession(
        controller,
        bots,
        foreground: true,
      );
      final browser = ChatBrowserData(controller);

      addTearDown(() async {
        browser.dispose();
        recents.dispose();
        bots.dispose();
        controller.dispose();
        gateways.close();
        appPreferences.dispose();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });

      final chatsSettled = Completer<void>();
      final recentsSettled = Completer<void>();

      void checkProgress() {
        if (!chatsReady &&
            browser.state.profiles.length == profileNames.length &&
            browser.state.profiles.values.every((p) => p.complete)) {
          chatsReady = true;
          if (!chatsSettled.isCompleted) chatsSettled.complete();
        }
        if (controller.recentsLoaded &&
            !recents.contentLoading &&
            !recentsSettled.isCompleted) {
          recentsSettled.complete();
        }
      }

      controller.addListener(checkProgress);
      browser.addListener(checkProgress);
      recents.addListener(checkProgress);

      browser.start();
      recents.warmUp();
      await controller.initialize();
      checkProgress();
      await chatsSettled.future.timeout(const Duration(seconds: 10));
      await recentsSettled.future.timeout(const Duration(seconds: 10));

      expect(
        browser.state.profiles.values.every(
          (p) => p.complete && p.error == null,
        ),
        isTrue,
      );
      expect(browser.entries.length, profileNames.length * sessionsPerProfile);
      expect(controller.recentsLoaded, isTrue);

      expect(metrics.profilesRequests, 1);
      expect(metrics.profilesActiveRequests, 1);
      expect(metrics.wsTickets, 1);
      expect(metrics.wsConnections, 1);
      expect(metrics.projectsTreeRpcs, profileNames.length);
      expect(metrics.sessionListProbeRpcs, 1);
      expect(metrics.inboxListRpcs, profileNames.length);
      expect(
        inboxRequestedBeforeChatsReady,
        isFalse,
        reason: 'Recents warm-up must yield until initial Chats load settles',
      );
      for (final profile in profileNames) {
        final projectEntries = browser.entries
            .where((entry) => entry.projectKey == '$profile/$profile-proj')
            .length;
        expect(projectEntries, 10);
      }
    },
  );

  test(
    'read-only gateway pool shares one socket when no live socket exists and closes when idle',
    () async {
      final metrics = _StartupTransportMetrics();
      final sockets = <WebSocket>[];
      final requestedProfiles = <String>{};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final subscription = server.listen((request) async {
        if (request.uri.path == '/api/ws') {
          metrics.wsConnections++;
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          socket.done.whenComplete(() => metrics.closedSockets++);
          gatewayApplicationRequests(socket).listen((raw) async {
            final rpc = jsonDecode(raw as String) as Map;
            final params = (rpc['params'] as Map?) ?? const {};
            final profile = params['profile'] as String?;
            if (profile != null) requestedProfiles.add(profile);
            await Future<void>.delayed(const Duration(milliseconds: 15));
            if (socket.readyState == WebSocket.open) {
              socket.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': rpc['id'],
                  'result': {'projects': []},
                }),
              );
            }
          });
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
          return;
        }
        if (request.uri.path == '/auth/password-login') {
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=fixture; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/auth/ws-ticket') {
          metrics.wsTickets++;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({'ticket': 't-${metrics.wsTickets}'}),
          );
          await request.response.close();
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });

      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'pool-test',
          label: 'Pool',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      );
      final connection = ProfileGatewayConnection(
        access,
        loadClientIdentity: loadTestWingClientIdentity,
      );
      addTearDown(() async {
        connection.close();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });

      final readers = [
        for (final name in ['alpha', 'beta', 'gamma'])
          connection.createReadOnly(
            WorkspaceScope(connectionId: 'pool-test', profileName: name),
          ),
      ];
      await Future.wait(
        readers.map((reader) async {
          try {
            await reader.connect();
            await reader.call('projects.tree', {'preview_limit': 3});
          } finally {
            reader.close();
          }
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(metrics.wsTickets, 1);
      expect(metrics.wsConnections, 1);
      expect(requestedProfiles, {'alpha', 'beta', 'gamma'});
      expect(
        metrics.closedSockets,
        1,
        reason: 'Shared read-only socket must close once all leases release',
      );
    },
  );

  test(
    'read-only failure on a borrowed live socket leaves the live socket healthy',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      final subscription = server.listen((request) async {
        if (request.uri.path == '/api/ws') {
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          gatewayApplicationRequests(socket).listen((raw) {
            final rpc = jsonDecode(raw as String) as Map;
            final method = rpc['method'] as String;
            final params = (rpc['params'] as Map?) ?? const {};
            if (method == 'projects.tree' && params['profile'] == 'broken') {
              socket.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': rpc['id'],
                  'error': {'code': -32000, 'message': 'profile unavailable'},
                }),
              );
              return;
            }
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': rpc['id'],
                'result':
                    method == 'session.list' || method == 'session.active_list'
                    ? {'sessions': []}
                    : {'projects': []},
              }),
            );
          });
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
          return;
        }
        if (request.uri.path == '/auth/password-login') {
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=fixture; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/auth/ws-ticket') {
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'ticket': 't-live'}));
          await request.response.close();
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });

      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'live-isolation',
          label: 'Isolation',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      );
      final connection = ProfileGatewayConnection(
        access,
        loadClientIdentity: loadTestWingClientIdentity,
      );
      final live = connection.create(
        WorkspaceScope(connectionId: 'live-isolation', profileName: 'default'),
      );
      final readOnly = connection.createReadOnly(
        WorkspaceScope(connectionId: 'live-isolation', profileName: 'broken'),
      );
      addTearDown(() async {
        readOnly.close();
        live.close();
        connection.close();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });

      await live.connect();
      await readOnly.connect();
      await expectLater(
        readOnly.call('projects.tree', {'preview_limit': 3}),
        throwsA(isA<Exception>()),
      );
      readOnly.close();
      expect(await live.call('session.active_list'), {'sessions': []});
      expect(sockets, hasLength(1));
    },
  );

  test(
    'ChatBrowserData prioritizes filtered profiles ahead of unfiltered ones',
    () async {
      final order = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      final subscription = server.listen((request) async {
        if (request.uri.path == '/api/ws') {
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          gatewayApplicationRequests(socket).listen((raw) {
            final rpc = jsonDecode(raw as String) as Map;
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': rpc['id'],
                'result': rpc['method'] == 'projects.tree'
                    ? {'projects': []}
                    : {'sessions': []},
              }),
            );
          });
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
          return;
        }
        if (request.uri.path == '/auth/password-login') {
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=fixture; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        final Object payload = switch (request.uri.path) {
          '/api/profiles' => {
            'profiles': [
              {'name': 'default'},
              {'name': 'alpha'},
              {'name': 'zeta'},
            ],
          },
          '/api/profiles/active' => {
            'current': 'default',
            'active': 'default',
          },
          '/api/auth/ws-ticket' => {'ticket': 't-order'},
          '/api/sessions' => () {
            final profile = request.uri.queryParameters['profile']!;
            if (request.uri.queryParameters['limit'] == '100') {
              order.add(profile);
            }
            return {
              'sessions': <Object>[],
              'offset': int.parse(request.uri.queryParameters['offset']!),
              'limit': int.parse(request.uri.queryParameters['limit']!),
              'total': 0,
            };
          }(),
          _ => <String, Object?>{},
        };
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(payload));
        await request.response.close();
      });

      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'filter-priority',
          label: 'Priority',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      );
      final gateways = ProfileGatewayConnection(
        access,
        loadClientIdentity: loadTestWingClientIdentity,
      );
      final controller = ProfileWorkspaceController(
        access: access,
        connectionIdentity: 'filter-priority',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: gateways.create,
        readOnlyGatewayFactory: gateways.createReadOnly,
      );
      final browser = ChatBrowserData(controller);
      addTearDown(() async {
        browser.dispose();
        controller.dispose();
        gateways.close();
        appPreferences.dispose();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });

      await controller.initialize();
      await browser.chooseView(
        BrowserPreferenceIntent.toggle(BrowserFilter.profile, 'zeta'),
      );
      order.clear();
      await browser.refresh(archivedOnly: false);
      expect(order.first, 'zeta');
    },
  );

  test(
    'Recents and Bots share the workspace WebSocket and DashboardClient across 5 profiles',
    () async {
      final profiles = ['default', 'butler', 'client-work', 'pace', 'memory-eval'];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      var logins = 0;
      var wsTickets = 0;
      var wsConnections = 0;
      var profilesListRpcs = 0;
      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      final subscription = server.listen((request) async {
        if (request.uri.path == '/api/ws') {
          wsConnections++;
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          gatewayApplicationRequests(socket).listen((raw) {
            final rpc = jsonDecode(raw as String) as Map<String, dynamic>;
            final method = rpc['method'] as String;
            if (method == 'profiles.list') profilesListRpcs++;
            final Object result = switch (method) {
              'client.hello' => {'ok': true},
              'projects.tree' => {'projects': <Object>[]},
              'inbox.list' => {'items': <Object>[], 'unread_count': 0},
              'session.active_list' => {'sessions': <Object>[]},
              'profiles.list' => {
                'profiles': [
                  for (final name in profiles)
                    {
                      'name': name,
                      'display_name': name,
                      'description': '$name profile',
                      'is_default': name == 'default',
                      'model': 'model-1',
                      'provider': 'provider-1',
                      'has_avatar': false,
                      'ui_meta': {
                        'hermes-bots': {
                          'title': name,
                          'shape': 'squircle',
                          'color': '#65c7bc',
                        },
                      },
                      'ui_meta_revisions': {'hermes-bots': 1},
                    },
                ],
                'bot_mode_protocol': true,
                'install_id': 'inst-shared-ws',
              },
              'groups.capabilities' => {'available': true},
              'groups.list' => {'groups': <Object>[]},
              _ => {'sessions': <Object>[]},
            };
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': rpc['id'],
                'result': result,
              }),
            );
          });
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
          return;
        }
        if (request.uri.path == '/auth/password-login') {
          logins++;
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=shared; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/auth/ws-ticket') wsTickets++;
        final profile = request.uri.queryParameters['profile'] ?? 'default';
        final Object payload = switch (request.uri.path) {
          '/api/profiles' => {
            'profiles': [
              for (final name in profiles)
                {'name': name, 'is_default': name == 'default'},
            ],
          },
          '/api/profiles/active' => {
            'current': 'default',
            'active': 'default',
          },
          '/api/auth/ws-ticket' => {'ticket': 'shared-ticket'},
          '/api/sessions' => {
            'sessions': profile == 'default'
                ? [
                    {
                      'id': 'recent-1',
                      'title': 'Recent chat',
                      'source': 'desktop',
                      'profile': 'default',
                      'last_active': now - 30,
                    },
                  ]
                : <Object>[],
            'offset': int.parse(request.uri.queryParameters['offset']!),
            'limit': int.parse(request.uri.queryParameters['limit']!),
            'total': profile == 'default' ? 1 : 0,
          },
          '/api/sessions/recent-1/messages' => () {
            expect(request.uri.queryParameters['tool_preview_chars'], '1');
            return {
              'session_id': 'recent-1',
              'profile': 'default',
              'messages': [
                {
                  'id': 10,
                  'role': 'assistant',
                  'content': 'Quick reply',
                  'timestamp': now - 30,
                },
              ],
              'pagination': {
                'offset': 0,
                'limit': int.parse(request.uri.queryParameters['limit'] ?? '1'),
                'returned': 1,
                'order': 'latest',
                'has_more': false,
                'next_cursor': null,
              },
            };
          }(),
          _ => <String, Object?>{},
        };
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(payload));
        await request.response.close();
      });

      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'recents-shared-ws',
          label: 'Shared WS',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      );
      final gateways = ProfileGatewayConnection(
        access,
        loadClientIdentity: loadTestWingClientIdentity,
      );
      final controller = ProfileWorkspaceController(
        access: access,
        connectionIdentity: 'recents-shared-ws',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayConnection: gateways,
      );
      final bots = BotsSession(
        (_) async => [
          BotsRepository.forServer(
            controller.healthSession().server,
            groupObservations: controller.groupObservations,
          ),
        ],
      );
      final recents = WorkspaceRecentsSession(
        controller,
        bots,
        foreground: true,
      );
      addTearDown(() async {
        recents.dispose();
        bots.dispose();
        controller.dispose();
        gateways.close();
        appPreferences.dispose();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });

      await controller.initialize();
      await recents.refresh();
      expect(controller.recentsLoaded, isTrue);
      expect(recents.items().map((item) => item.chat?.key.sessionId), [
        'recent-1',
      ]);
      expect(bots.state.bots, hasLength(5));
      expect(profilesListRpcs, greaterThanOrEqualTo(1));
      expect(
        logins,
        1,
        reason: 'AdministrationRepository must reuse the workspace DashboardClient',
      );
      expect(
        wsTickets,
        1,
        reason: 'Recents and Bots must share one ws-ticket across all 5 profiles',
      );
      expect(
        wsConnections,
        1,
        reason: 'Recents and Bots must reuse the workspace live WebSocket',
      );
    },
  );

  test(
    'createReadOnly waits for an in-flight live connect instead of opening a second WebSocket',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      var wsTickets = 0;
      var wsConnections = 0;
      final subscription = server.listen((request) async {
        if (request.uri.path == '/api/ws') {
          wsConnections++;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          gatewayApplicationRequests(socket).listen((raw) {
            final rpc = jsonDecode(raw as String) as Map<String, dynamic>;
            final method = rpc['method'] as String;
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': rpc['id'],
                'result': method == 'projects.tree'
                    ? {'projects': <Object>[]}
                    : {'sessions': <Object>[]},
              }),
            );
          });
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
          return;
        }
        if (request.uri.path == '/auth/password-login') {
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=race; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/auth/ws-ticket') wsTickets++;
        final Object payload = switch (request.uri.path) {
          '/api/auth/ws-ticket' => {'ticket': 'single-race-ticket'},
          _ => <String, Object?>{},
        };
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(payload));
        await request.response.close();
      });

      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'ws-race',
          label: 'WS Race',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      );
      final gateways = ProfileGatewayConnection(
        access,
        loadClientIdentity: loadTestWingClientIdentity,
      );
      final live = gateways.create(
        WorkspaceScope(
          connectionId: 'ws-race',
          connectionIdentity: 'ws-race',
          profileName: 'pace',
        ),
      );
      final readOnly = gateways.createReadOnly(
        WorkspaceScope(
          connectionId: 'ws-race',
          connectionIdentity: 'ws-race',
          profileName: 'default',
        ),
      );
      addTearDown(() async {
        readOnly.close();
        live.close();
        gateways.close();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });

      // Start live connect, then immediately start a read-only connect while
      // the live handshake is still in flight.
      final liveConnect = live.connect();
      final readOnlyWork = () async {
        await readOnly.connect();
        return readOnly.call('projects.tree', {'preview_limit': 0});
      }();
      await Future.wait([liveConnect, readOnlyWork]);
      expect(
        wsTickets,
        1,
        reason: 'In-flight live connect must prevent a duplicate ws-ticket',
      );
      expect(
        wsConnections,
        1,
        reason: 'In-flight live connect must prevent a duplicate read-only WS',
      );
    },
  );

  test(
    'optionalWingSessionIds parses 200 ids, suppresses repeat 404/405 probes without status or read_failed diagnostics, and resets on disconnect',
    () async {
      final diagnostics = <String>[];
      final previousSink = connectionDiagnosticSink;
      connectionDiagnosticSink = diagnostics.add;
      addTearDown(() => connectionDiagnosticSink = previousSink);

      var mode = '200';
      var probes = 0;
      final status = ServerConnectionStatus('Fixture');
      addTearDown(status.dispose);
      final gateway = ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: WorkspaceScope(connectionId: 'wing-opt', profileName: 'personal'),
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'personal')],
          currentName: 'personal',
          activeName: 'personal',
        ),
        get: (endpoint, query) async {
          expect(endpoint, 'plugins/wing/sessions/v1');
          expect(query, {'profile': 'personal'});
          probes++;
          return switch (mode) {
            '200' => {
              'session_ids': ['  s-1  ', 's-2', '', '   ', 42, null, 's-1'],
            },
            'malformed' => {'session_ids': 'not-a-list'},
            '404' => throw const DashboardHttpException(
              404,
              'plugins/wing/sessions/v1',
            ),
            '405' => throw const DashboardHttpException(
              405,
              'plugins/wing/sessions/v1',
            ),
            _ => throw StateError('unexpected mode'),
          };
        },
        rpc: (_, _) async => const {},
      )..connectionStatus = status;
      addTearDown(gateway.close);

      expect(await gateway.optionalWingSessionIds(), {'s-1', 's-2'});
      expect(probes, 1);

      mode = 'malformed';
      expect(await gateway.optionalWingSessionIds(), isNull);
      expect(probes, 2);

      // Missing plugin returns 404: returns null, suppresses repeat probes,
      // and never degrades ServerConnectionStatus or logs gateway.read_failed.
      mode = '404';
      expect(await gateway.optionalWingSessionIds(), isNull);
      expect(await gateway.optionalWingSessionIds(), isNull);
      expect(probes, 3);
      expect(status.access, ConnectionAvailability.unchecked);
      expect(status.problem, isNull);
      expect(
        diagnostics.where((entry) => entry.contains('gateway.read_failed')),
        isEmpty,
      );

      // Reconnect (disconnect) resets suppression so an upgraded server probes again.
      gateway.disconnect();
      mode = '405';
      expect(await gateway.optionalWingSessionIds(), isNull);
      expect(await gateway.optionalWingSessionIds(), isNull);
      expect(probes, 4);

      gateway.disconnect();
      mode = '200';
      expect(await gateway.optionalWingSessionIds(), {'s-1', 's-2'});
      expect(probes, 5);

      gateway.close();
      expect(await gateway.optionalWingSessionIds(), isNull);
      expect(probes, 5);
    },
  );

  test(
    'vanilla Hermes server returning 404 for plugins/wing/sessions/v1 loads Chats and Recents with zero errors and suppresses repeat probes',
    () async {
      final diagnostics = <String>[];
      final previousSink = connectionDiagnosticSink;
      connectionDiagnosticSink = diagnostics.add;
      addTearDown(() => connectionDiagnosticSink = previousSink);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      var wingSessionProbes = 0;

      final subscription = server.listen((request) async {
        if (WebSocketTransformer.isUpgradeRequest(request)) {
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          gatewayApplicationRequests(socket).listen((raw) {
            final frame = jsonDecode(raw as String) as Map<String, dynamic>;
            final method = frame['method'] as String?;
            final id = frame['id'];
            if (id != null) {
              final result = switch (method) {
                'projects.tree' => {'projects': <Object>[]},
                'inbox.list' => {'items': <Object>[], 'unread_count': 0},
                _ => {'sessions': <Object>[]},
              };
              socket.add(
                jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}),
              );
            }
          });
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
          return;
        }
        if (request.uri.path == '/auth/password-login') {
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=vanilla; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/plugins/wing/sessions/v1') {
          wingSessionProbes++;
          request.response.statusCode = HttpStatus.notFound;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'detail': 'Not Found'}));
          await request.response.close();
          return;
        }
        final Object payload = switch (request.uri.path) {
          '/api/profiles' => {
            'profiles': [
              {'name': 'personal'},
            ],
          },
          '/api/profiles/active' => {
            'current': 'personal',
            'active': 'personal',
          },
          '/api/auth/ws-ticket' => {'ticket': 'vanilla-ticket'},
          '/api/sessions' => {
            'sessions': [
              {
                'id': 'gui-1',
                'profile': 'personal',
                'title': 'Desktop chat',
                'source': 'gui',
                'last_active': now - 60,
                'message_count': 2,
              },
            ],
            'offset': int.parse(request.uri.queryParameters['offset'] ?? '0'),
            'limit': int.parse(request.uri.queryParameters['limit'] ?? '100'),
            'total': 1,
          },
          '/api/sessions/gui-1/messages' => {
            'session_id': 'gui-1',
            'profile': 'personal',
            'messages': [
              {
                'id': 1,
                'role': 'assistant',
                'content': 'Desktop reply',
                'timestamp': now - 60,
              },
            ],
            'pagination': {
              'offset': 0,
              'limit': int.parse(request.uri.queryParameters['limit'] ?? '1'),
              'returned': 1,
              'order': 'latest',
              'has_more': false,
              'next_cursor': null,
            },
          },
          _ => throw StateError('Unexpected route: ${request.uri.path}'),
        };
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(payload));
        await request.response.close();
      });

      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'vanilla',
          label: 'Vanilla',
          host: '127.0.0.1',
          port: server.port,
          dashboardPortOverride: server.port,
          apiKey: '',
          dashboardUsername: 'fixture',
          dashboardPassword: 'fixture',
        ),
        dashboardOAuth: null,
      );
      final gateways = ProfileGatewayConnection(
        access,
        loadClientIdentity: loadTestWingClientIdentity,
      );
      final controller = ProfileWorkspaceController(
        access: access,
        gatewayFactory: gateways.create,
        readOnlyGatewayFactory: gateways.createReadOnly,
        connectionIdentity: 'vanilla',
        preferences: preferences,
        appPreferences: appPreferences,
      );
      final browser = ChatBrowserData(controller);
      final bots = BotsSession((_) async => const []);
      final recents = WorkspaceRecentsSession(
        controller,
        bots,
        foreground: true,
      );
      addTearDown(() async {
        recents.dispose();
        bots.dispose();
        browser.dispose();
        controller.dispose();
        gateways.close();
        appPreferences.dispose();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      });

      await controller.initialize();
      await browser.refresh(archivedOnly: false);
      await recents.refresh(force: true);
      // Repeat refreshes must not re-probe the missing plugin endpoint.
      await browser.refresh(archivedOnly: false);
      await recents.refresh(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(wingSessionProbes, 1);
      expect(browser.readFailure, isNull);
      expect(controller.recentsProfileErrors, isEmpty);
      expect(recents.catalog.error, isNull);
      expect(
        controller.connectionStatus.access,
        ConnectionAvailability.available,
      );
      expect(controller.connectionStatus.problem, isNull);
      expect(
        diagnostics.where((entry) => entry.contains('gateway.read_failed')),
        isEmpty,
      );
      expect(browser.entries.single.id, 'gui-1');
      expect(browser.entries.single.clientName, isNull);
      expect(browser.entries.single.effectiveSource, 'gui');
      expect(controller.recentChats().single.key.sessionId, 'gui-1');
      expect(controller.recentChats().single.clientName, isNull);
    },
  );

  test(
    'DashboardClient sends If-None-Match and reuses cached /api/sessions body on 304 per profile',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final wireStatuses = <(String profile, String? ifNoneMatch, int status)>[];
      final sub = server.listen((request) async {
        if (request.uri.path == '/api/sessions') {
          final profile = request.uri.queryParameters['profile'] ?? 'default';
          final etag = '"sessions-$profile-v1"';
          final inm = request.headers.value('if-none-match');
          if (inm == etag) {
            wireStatuses.add((profile, inm, 304));
            request.response
              ..statusCode = HttpStatus.notModified
              ..headers.set('etag', etag);
            await request.response.close();
            return;
          }
          wireStatuses.add((profile, inm, 200));
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..headers.set('etag', etag)
            ..write(
              jsonEncode({
                'sessions': [
                  {'id': '$profile-chat-1', 'profile': profile},
                ],
                'offset': 0,
                'limit': 20,
                'total': 1,
              }),
            );
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
      final client = DashboardClient(
        host: '127.0.0.1',
        port: server.port,
        proxied: true,
      );
      addTearDown(() async {
        client.close();
        await sub.cancel();
        await server.close(force: true);
      });

      final firstPersonal = await client.apiGet(
        'sessions',
        queryParameters: {'profile': 'personal'},
      );
      final secondPersonal = await client.apiGet(
        'sessions',
        queryParameters: {'profile': 'personal'},
      );
      final firstWork = await client.apiGet(
        'sessions',
        queryParameters: {'profile': 'work'},
      );

      expect((firstPersonal['sessions'] as List).single['id'], 'personal-chat-1');
      expect(secondPersonal, equals(firstPersonal));
      expect((firstWork['sessions'] as List).single['id'], 'work-chat-1');
      expect(wireStatuses, [
        ('personal', null, 200),
        ('personal', '"sessions-personal-v1"', 304),
        ('work', null, 200),
      ]);
    },
  );
}
