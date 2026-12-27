import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/bots.dart';
import 'package:wing/core/models/chat_browser_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/recent_conversation.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/bot_avatar_disk_cache.dart';
import 'package:wing/core/services/bots_repository.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/chat_browser_data.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/group_notification_session.dart';
import 'package:wing/core/services/group_observations.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/services/recent_conversation_snapshot_store.dart';
import 'package:wing/core/services/recent_conversation_snapshots.dart';
import 'package:wing/core/services/server_connection_status.dart';
import 'package:wing/core/services/workspace_recents_session.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/widgets/recent_conversations/conversation_card_snapshots.dart';

import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'support/bots_fixture.dart';
import 'support/canonical_gateway_fixture.dart';
import 'support/profile_browser_fixture.dart';
import 'support/wing_client_identity_fixture.dart';

class _MemoryStore implements CredentialStore {
  final values = <String, String>{};
  int reads = 0;
  @override
  Future<void> delete(String key) async => values.remove(key);
  @override
  Future<String?> read(String key) async {
    reads++;
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

Future<ui.Image> _solidImage(int width, int height) {
  final pixels = Uint8List(width * height * 4)
    ..fillRange(0, width * height * 4, 200);
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'ConnectionManager persists Dashboard auth cookie across cold starts and recovers on 401',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      var logins = 0;
      var activeCookie = 'cookie-1';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sub = server.listen((request) async {
        if (request.uri.path == '/auth/password-login') {
          logins++;
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=$activeCookie; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/profiles') {
          if (request.headers.value('cookie') !=
              'hermes_session_at=$activeCookie') {
            request.response.statusCode = HttpStatus.unauthorized;
            await request.response.close();
            return;
          }
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'profiles': [
                {'name': 'default', 'is_default': true},
              ],
            }),
          );
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
      addTearDown(() async {
        await sub.cancel();
        await server.close(force: true);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final credStore = _MemoryStore();
      final cookieStore = _MemoryStore();

      // Cold start #1: logs in once and persists cookie.
      final firstManager = await ConnectionManager.create(
        prefs,
        credentialStore: credStore,
        cookieStore: cookieStore,
      );
      await firstManager.saveConnection(
        'Cookie Server',
        '127.0.0.1',
        server.port,
        '',
        dashboardPort: server.port,
        dashboardUsername: 'alice',
        dashboardPassword: 'secret',
      );
      final firstGatewayConn = ProfileGatewayConnection(
        firstManager.accessFor(firstManager.getConnections().single),
      );
      addTearDown(firstGatewayConn.close);
      final firstClient = firstGatewayConn.createDashboardReadClient();
      addTearDown(firstClient.close);
      await firstClient.apiGet('profiles');
      expect(logins, 1);
      await Future<void>.delayed(Duration.zero);
      expect(cookieStore.values, isNotEmpty);

      // Cold start #2: brand-new manager reuses persisted cookie with 0 logins!
      final secondManager = await ConnectionManager.create(
        prefs,
        credentialStore: _MemoryStore()..values.addAll(credStore.values),
        cookieStore: cookieStore,
      );
      final secondGatewayConn = ProfileGatewayConnection(
        secondManager.accessFor(secondManager.getConnections().single),
      );
      addTearDown(secondGatewayConn.close);
      final secondClient = secondGatewayConn.createDashboardReadClient();
      addTearDown(secondClient.close);
      await secondClient.apiGet('profiles');
      expect(
        logins,
        1,
        reason: 'Persisted session cookie must skip /auth/password-login',
      );

      // Server rotates cookie -> 401 invalidates stale cookie, re-logs in, succeeds.
      activeCookie = 'cookie-2';
      await secondClient.apiGet('profiles');
      expect(logins, 2);

      // Cold start #3 uses the rotated cookie with 0 extra logins.
      final thirdManager = await ConnectionManager.create(
        prefs,
        credentialStore: _MemoryStore()..values.addAll(credStore.values),
        cookieStore: cookieStore,
      );
      final thirdGatewayConn = ProfileGatewayConnection(
        thirdManager.accessFor(thirdManager.getConnections().single),
      );
      addTearDown(thirdGatewayConn.close);
      final thirdClient = thirdGatewayConn.createDashboardReadClient();
      addTearDown(thirdClient.close);
      await thirdClient.apiGet('profiles');
      expect(logins, 2);
    },
  );

  test(
    'BotAvatarDiskCache serves persisted avatar PNG bytes across cold starts with 0 RPCs',
    () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('wing_avatar_test');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final diskCache = BotAvatarDiskCache(
        directoryProvider: () async => tempDir,
      );
      const png =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aK7sAAAAASUVORK5CYII=';
      var assetRpcs = 0;
      final fixture = BotsFixture();
      fixture.profiles.first['has_avatar'] = true;
      fixture.readHook = (_, method, _) async {
        if (method == 'profiles.get_asset') {
          assetRpcs++;
          return {'found': true, 'data': png};
        }
        return null;
      };

      // Cold start #1: fetches avatar via RPC and writes to disk cache.
      final first = BotsSession(
        (_) async => [fixture.repository],
        avatarDiskCache: diskCache,
      );
      addTearDown(first.dispose);
      first.setVisible(true);
      await first.refresh();
      final atlasBot = first.state.bots.firstWhere(
        (bot) => bot.profile.name == 'atlas',
      );
      final atlasScope = atlasBot.scope;
      final borrower1 = first.createAvatarBorrower();
      addTearDown(borrower1.dispose);
      borrower1.replaceDemand({atlasScope});
      for (var i = 0; i < 100 && borrower1.imageFor(atlasScope) == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(assetRpcs, 1);
      expect(borrower1.imageFor(atlasScope), orderedEquals(base64Decode(png)));
      for (var i = 0; i < 200; i++) {
        if (await diskCache.read(atlasScope, atlasBot.revision) != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      // Cold start #2: brand-new BotsSession loads from disk with 0 RPCs!
      final second = BotsSession(
        (_) async => [fixture.repository],
        avatarDiskCache: diskCache,
      );
      addTearDown(second.dispose);
      second.setVisible(true);
      await second.refresh();
      final borrower2 = second.createAvatarBorrower();
      addTearDown(borrower2.dispose);
      borrower2.replaceDemand({atlasScope});
      for (var i = 0; i < 10 && borrower2.imageFor(atlasScope) == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        assetRpcs,
        1,
        reason: 'Disk-cached bot avatar must avoid profiles.get_asset RPC',
      );
      expect(borrower2.imageFor(atlasScope), orderedEquals(base64Decode(png)));
    },
  );

  test(
    'ConversationCardSnapshots persists PNGs to disk and restores them on cold start',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('wing_snap_test');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final diskStore = RecentConversationSnapshotStore(
        directoryProvider: () async => tempDir,
      );
      final key = RecentConversationKey.chat(
        ProfileSessionKey(
          WorkspaceScope(
            connectionId: 'conn-1',
            connectionIdentity: 'id-1',
            profileName: 'default',
          ),
          'chat-42',
        ),
      );

      // Session #1: captures and persists card snapshot.
      final cache1 = RecentConversationSnapshots();
      addTearDown(cache1.dispose);
      final adapter1 = ConversationCardSnapshots(
        cache1,
        environment: () => 'dark:400x800:1.0',
        liveEnvironment: () => 'live:dark:400x800:1.0',
        diskStore: diskStore,
      );
      final image = await _solidImage(32, 32);
      adapter1.record(key, image, live: false, revision: 'rev-1');
      for (var i = 0; i < 20; i++) {
        final files = await tempDir.list().toList();
        if (files.any((f) => f.path.endsWith('.png'))) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      // Session #2 (cold restart): empty RAM cache restores PNG from disk!
      final cache2 = RecentConversationSnapshots();
      addTearDown(cache2.dispose);
      final adapter2 = ConversationCardSnapshots(
        cache2,
        environment: () => 'dark:400x800:1.0',
        liveEnvironment: () => 'live:dark:400x800:1.0',
        diskStore: diskStore,
      );
      expect(adapter2.imageFor(key), isNull);
      final restored = await adapter2.restoreFromDisk(key);
      expect(restored, isTrue);
      expect(adapter2.imageFor(key), isNotNull);
      expect(adapter2.imageFor(key)!.width, 32);
      expect(
        adapter2.revisionFor(key),
        same(ConversationCardSnapshots.diskRestoredRevision),
      );
    },
  );

  test(
    'Carousel loadPreview sends tool_preview_chars=1 and inline_images=false',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);
      final fixture = ProfileBrowserFixture();
      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'carousel-preview-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: fixture.gateway,
      );
      final bots = BotsSession((_) async => []);
      final recents = WorkspaceRecentsSession(
        controller,
        bots,
        foreground: true,
      );
      final activity = ValueNotifier<ChatNoticeActivity?>(null);
      addTearDown(() {
        activity.dispose();
        recents.dispose();
        bots.dispose();
        controller.dispose();
      });
      await controller.initialize();
      final entry = RecentConversationEntry.chat(
        key: ProfileSessionKey(controller.current!.scope, 'newest'),
        title: 'Newest',
        unread: false,
      );
      final session = controller.recentConversationSession(
        recents: recents,
        entries: [entry],
        onOpenGroup: (_) async {},
        activity: activity,
      );
      addTearDown(session.dispose);
      fixture.reads.clear();
      session.prepare([entry.key]);
      for (var i = 0; i < 10 && session.cardAt(0).preview == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final historyRead = fixture.reads.singleWhere(
        (r) => r.$1 == 'sessions/newest/messages',
      );
      expect(historyRead.$2['tool_preview_chars'], '1');
      expect(historyRead.$2['inline_images'], 'false');
    },
  );

  test(
    'Cold start completes initialize() without waiting for slow projects.tree when persisted snapshot exists',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      var projects = <Map<String, dynamic>>[
        {
          'id': 'proj-1',
          'label': 'Alpha',
          'path': '/alpha',
          'sessionCount': 1,
          'sessionIds': ['newest'],
          'lastActive': 100.0,
        },
      ];
      Completer<void>? projectsGate;

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'default', isDefault: true)],
          currentName: 'default',
          activeName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'sessions': [
                {
                  'id': 'newest',
                  'profile': 'default',
                  'title': 'Newest',
                  'last_active': 100.0,
                  'source': 'web',
                },
              ],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
            };
          }
          return {};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') {
            if (projectsGate case final gate?) await gate.future;
            return {'projects': projects};
          }
          if (method == 'sessions.list') {
            return {'sessions': <Map<String, dynamic>>[]};
          }
          return {};
        },
      );

      final first = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'deferred-projects-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      await first.initialize();
      expect(first.current!.projects.map((p) => p['id']), ['proj-1']);
      first.dispose();

      // Cold start #2: block projects.tree behind a Completer and verify
      // initialize() completes immediately using persisted projects, then
      // refreshes in the background once projects.tree resolves.
      projectsGate = Completer<void>();
      addTearDown(() {
        if (!projectsGate!.isCompleted) projectsGate.complete();
      });
      projects = [
        {
          'id': 'proj-1',
          'label': 'Alpha',
          'path': '/alpha',
          'sessionCount': 1,
          'sessionIds': ['newest'],
          'lastActive': 100.0,
        },
        {
          'id': 'proj-2',
          'label': 'Beta',
          'path': '/beta',
          'sessionCount': 0,
          'sessionIds': <String>[],
          'lastActive': 90.0,
        },
      ];
      final second = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'deferred-projects-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(second.dispose);

      await second.initialize();
      expect(second.initialized, isTrue);
      expect(
        second.current!.projects.map((p) => p['id']),
        ['proj-1'],
        reason:
            'Persisted projects must be visible immediately before live projects.tree finishes',
      );

      projectsGate.complete();
      for (var i = 0; i < 10 && second.current!.projects.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(second.current!.projects.map((p) => p['id']), [
        'proj-1',
        'proj-2',
      ]);
    },
  );

  test(
    'ProfilesRepository(parallel: true) fetches profiles and profiles/active concurrently',
    () async {
      final started = <String>[];
      final profilesGate = Completer<void>();
      final activeGate = Completer<void>();
      final repo = ProfilesRepository((endpoint) async {
        started.add(endpoint);
        if (endpoint == 'profiles') {
          await profilesGate.future;
          return {
            'profiles': [
              {'name': 'default', 'is_default': true},
            ],
          };
        }
        await activeGate.future;
        return {'current': 'default', 'active': 'default'};
      }, parallel: true);

      final discoveryFuture = repo.discover();
      await Future<void>.delayed(Duration.zero);
      expect(
        started,
        containsAll(['profiles', 'profiles/active']),
        reason: 'Both endpoints must start before either completes',
      );
      profilesGate.complete();
      activeGate.complete();
      final discovery = await discoveryFuture;
      expect(discovery.serverPreferred.name, 'default');
    },
  );

  test(
    'DashboardClient.prewarmGatewayCredentials shares one single-use WS ticket with forked readers',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      var ticketRequests = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sub = server.listen((request) async {
        if (request.uri.path == '/auth/password-login') {
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=tok; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/auth/ws-ticket') {
          ticketRequests++;
          await request.drain<void>();
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'ticket': 't-$ticketRequests'}));
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
      addTearDown(() async {
        await sub.cancel();
        await server.close(force: true);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final manager = await ConnectionManager.create(
        prefs,
        credentialStore: _MemoryStore(),
      );
      await manager.saveConnection(
        'Ticket Server',
        '127.0.0.1',
        server.port,
        '',
        dashboardPort: server.port,
        dashboardUsername: 'alice',
        dashboardPassword: 'secret',
      );
      final gatewayConn = ProfileGatewayConnection(
        manager.accessFor(manager.getConnections().single),
      );
      addTearDown(gatewayConn.close);

      gatewayConn.prewarmGatewayCredentials();
      final forked = gatewayConn.createDashboardReadClient();
      addTearDown(forked.close);
      final firstCreds = await forked.gatewayCredentials();
      expect(firstCreds.ticket, 't-1');
      expect(ticketRequests, 1);

      // Single-use ticket must be consumed once; a second call mints a fresh ticket.
      final secondCreds = await forked.gatewayCredentials();
      expect(secondCreds.ticket, 't-2');
      expect(ticketRequests, 2);
    },
  );

  test(
    'ConnectionManager.loadConnectionWithSecrets reads only the target connection from Keystore',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final credStore = _MemoryStore();
      final manager = await ConnectionManager.create(
        prefs,
        credentialStore: credStore,
      );
      final first = await manager.saveConnection(
        'Claw 1',
        '127.0.0.1',
        8642,
        'secret-1',
      );
      await manager.saveConnection('Claw 2', '127.0.0.1', 8643, 'secret-2');
      await manager.saveConnection('Claw 3', '127.0.0.1', 8644, 'secret-3');
      final readsBefore = credStore.reads;

      final loaded = await manager.loadConnectionWithSecrets(first.id);
      expect(loaded?.apiKey, 'secret-1');
      expect(
        credStore.reads - readsBefore,
        1,
        reason:
            'Single-connection entry must read only the target secret, not all saved connections',
      );
    },
  );

  test(
    'Cold start pipelines speculative sessions alongside discovery and overlaps sessions with WS connect',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      Completer<void>? discoverGate;
      Completer<void>? connectGate;
      var sessionsStartedWhileDiscovering = false;
      var sessionsStartedBeforeConnect = false;
      var discoverDone = false;
      var connectDone = false;

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async {
          if (discoverGate case final gate?) await gate.future;
          discoverDone = true;
          return const ProfileDiscovery(
            profiles: [HermesProfile(name: 'default', isDefault: true)],
            currentName: 'default',
            activeName: 'default',
          );
        },
        connect: () async {
          if (connectGate case final gate?) await gate.future;
          connectDone = true;
        },
        get: (path, query) async {
          if (path == 'sessions') {
            if (!discoverDone) sessionsStartedWhileDiscovering = true;
            if (!connectDone) sessionsStartedBeforeConnect = true;
            return {
              'sessions': [
                {
                  'id': 'newest',
                  'profile': 'default',
                  'title': 'Newest',
                  'last_active': 100.0,
                  'source': 'web',
                },
              ],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
            };
          }
          return {};
        },
        rpc: (method, params) async => method == 'projects.tree'
            ? {'projects': <Map<String, dynamic>>[]}
            : {'sessions': <Map<String, dynamic>>[]},
      );

      // Cold start #1 seeds persisted offline snapshot for 'default'.
      final first = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'pipeline-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      await first.initialize();
      first.dispose();

      // Cold start #2 blocks discovery and connect; verify sessions starts during discovery!
      discoverDone = false;
      connectDone = false;
      sessionsStartedWhileDiscovering = false;
      sessionsStartedBeforeConnect = false;
      discoverGate = Completer<void>();
      connectGate = Completer<void>();

      final second = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'pipeline-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(second.dispose);

      final initFuture = second.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(
        sessionsStartedWhileDiscovering,
        isTrue,
        reason:
            'Persisted profile sessions must start in parallel with discovery',
      );
      discoverGate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(sessionsStartedBeforeConnect, isTrue);
      connectGate.complete();
      await initFuture;
      expect(second.initialized, isTrue);
    },
  );

  test(
    'resumeConnection recovers the active profile before background profiles',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      final recoveryConnectOrder = <String>[];
      var recordConnects = false;
      final activeGate = Completer<void>();
      addTearDown(() {
        if (!activeGate.isCompleted) activeGate.complete();
      });

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [
            HermesProfile(name: 'default', isDefault: true),
            HermesProfile(name: 'client-work'),
          ],
          currentName: 'default',
          activeName: 'default',
        ),
        connect: () async {
          if (recordConnects) {
            recoveryConnectOrder.add(scope.profileName);
            if (scope.profileName == 'client-work') {
              await activeGate.future;
            }
          }
        },
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'sessions': <Map<String, dynamic>>[],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 0,
            };
          }
          return {};
        },
        rpc: (method, params) async => method == 'projects.tree'
            ? {'projects': <Map<String, dynamic>>[]}
            : {'sessions': <Map<String, dynamic>>[]},
      );

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'resume-order-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.switchProfile('client-work');
      expect(controller.current!.scope.profileName, 'client-work');

      // Mark both profiles disconnected so both need live recovery on resume.
      controller.connectionStatus.liveChanged('default', false);
      controller.connectionStatus.liveChanged('client-work', false);
      recordConnects = true;

      final resumeFuture = controller.resumeConnection();
      await Future<void>.delayed(Duration.zero);
      expect(
        recoveryConnectOrder,
        ['client-work'],
        reason: 'Active profile must recover before background profiles start',
      );
      activeGate.complete();
      await resumeFuture;
      expect(recoveryConnectOrder, ['client-work', 'default']);
    },
  );

  test(
    'ChatBrowserData publishes Chats immediately from persisted projects snapshot while live projects.tree finishes in background',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      var projects = <Map<String, dynamic>>[
        {
          'id': 'proj-1',
          'label': 'Alpha',
          'path': '/alpha',
          'sessionCount': 1,
          'sessionIds': ['newest'],
          'lastActive': 100.0,
        },
      ];
      Completer<void>? projectsGate;
      addTearDown(() {
        final gate = projectsGate;
        if (gate != null && !gate.isCompleted) {
          gate.complete();
        }
      });

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'default', isDefault: true)],
          currentName: 'default',
          activeName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'sessions': [
                {
                  'id': 'newest',
                  'profile': 'default',
                  'title': 'Newest',
                  'last_active': 100.0,
                  'source': 'web',
                },
              ],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
            };
          }
          return {};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') {
            if (projectsGate case final gate?) await gate.future;
            return {'projects': projects};
          }
          if (method == 'sessions.list') {
            return {'sessions': <Map<String, dynamic>>[]};
          }
          return {};
        },
      );

      // Cold start #1 persists the projects snapshot for 'default'.
      final first = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'browser-defer-projects-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      await first.initialize();
      first.dispose();

      // Cold start #2 blocks live projects.tree; ChatBrowserData must finish
      // loading using the persisted project snapshot, then adopt fresh projects.
      projectsGate = Completer<void>();
      projects = [
        {
          'id': 'proj-1',
          'label': 'Alpha',
          'path': '/alpha',
          'sessionCount': 1,
          'sessionIds': ['newest'],
          'lastActive': 100.0,
        },
        {
          'id': 'proj-2',
          'label': 'Beta',
          'path': '/beta',
          'sessionCount': 0,
          'sessionIds': <String>[],
          'lastActive': 90.0,
        },
      ];
      final second = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'browser-defer-projects-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(second.dispose);
      final browser = ChatBrowserData(second);
      addTearDown(browser.dispose);

      await second.initialize();
      browser.setReadActive(true);
      for (var i = 0; i < 30 && browser.state.loading; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        browser.state.loading,
        isFalse,
        reason:
            'ChatBrowserData must publish immediately from persisted project snapshot',
      );
      expect(
        browser.filterChoices(BrowserFilter.project).map((c) => c.label),
        contains('Alpha · default'),
      );

      projectsGate.complete();
      for (
        var i = 0;
        i < 30 &&
            !browser
                .filterChoices(BrowserFilter.project)
                .any((c) => c.label.startsWith('Beta'));
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        browser.filterChoices(BrowserFilter.project).map((c) => c.label),
        containsAll(['Alpha · default', 'Beta · default']),
      );
    },
  );

  test(
    'Warm resume runs sessions refresh in parallel with chat resume/history',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      var resuming = false;
      final resumeGate = Completer<void>();
      addTearDown(() {
        if (!resumeGate.isCompleted) resumeGate.complete();
      });
      var sessionsStartedWhileResuming = false;

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'default', isDefault: true)],
          currentName: 'default',
          activeName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            if (resuming && !resumeGate.isCompleted) {
              sessionsStartedWhileResuming = true;
            }
            return {
              'sessions': [
                {
                  'id': 'chat-1',
                  'profile': 'default',
                  'title': 'Chat 1',
                  'last_active': 100.0,
                  'source': 'web',
                },
              ],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
            };
          }
          if (path.endsWith('/messages')) {
            return {
              'session_id': 'chat-1',
              'messages': <Map<String, dynamic>>[],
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
          if (method == 'projects.tree') {
            return {'projects': <Map<String, dynamic>>[]};
          }
          if (method == 'sessions.list') {
            return {'sessions': <Map<String, dynamic>>[]};
          }
          if (method == 'session.create' || method == 'session.resume') {
            if (resuming && method == 'session.resume') {
              await resumeGate.future;
            }
            return {
              ...canonicalSnapshotFields,
              'session_id': 'runtime-1',
              'stored_session_id': 'chat-1',
              'session_key': 'chat-1',
              'info': {'profile_name': 'default'},
            };
          }
          return {};
        },
      );

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'parallel-resume-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.createChat(canDispatch: () => true);

      resuming = true;
      final recoveryFuture = controller.resumeConnection();
      await Future<void>.delayed(Duration.zero);
      expect(
        sessionsStartedWhileResuming,
        isTrue,
        reason:
            'Warm resume must refresh sessions in parallel with chat resume/history',
      );
      resumeGate.complete();
      await recoveryFuture;
    },
  );

  test(
    'ChatBrowserData clears loading immediately for secondary profile with persisted projects while live projects.tree is blocked',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      Completer<void>? defaultProjectsGate;
      addTearDown(() {
        final gate = defaultProjectsGate;
        if (gate != null && !gate.isCompleted) {
          gate.complete();
        }
      });

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [
            HermesProfile(name: 'default', isDefault: true),
            HermesProfile(name: 'client-work'),
          ],
          currentName: 'client-work',
          activeName: 'client-work',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'sessions': [
                {
                  'id': '${scope.profileName}-chat-1',
                  'profile': scope.profileName,
                  'title': '${scope.profileName} Chat',
                  'last_active': 100.0,
                  'source': 'web',
                },
              ],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
            };
          }
          return {};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') {
            final gate = defaultProjectsGate;
            if (scope.profileName == 'default' && gate != null) {
              await gate.future;
            }
            return {
              'projects': [
                {
                  'id': '${scope.profileName}-proj-1',
                  'label': '${scope.profileName} Project',
                  'path': '/${scope.profileName}',
                  'sessionCount': 1,
                  'sessionIds': ['${scope.profileName}-chat-1'],
                  'lastActive': 100.0,
                },
              ],
            };
          }
          if (method == 'sessions.list') {
            return {'sessions': <Map<String, dynamic>>[]};
          }
          return {};
        },
      );

      // Cold start #1 persists both profiles' projects snapshots via browser.
      final first = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'secondary-defer-loading-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      await first.initialize();
      final firstBrowser = ChatBrowserData(first);
      await firstBrowser.refresh(archivedOnly: false);
      firstBrowser.dispose();
      first.dispose();

      // Cold start #2 blocks default's live projects.tree behind a Completer.
      // ChatBrowserData must still finish loading (loading == false) without
      // awaiting projectsFuture in finally.
      defaultProjectsGate = Completer<void>();
      final second = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'secondary-defer-loading-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(second.dispose);
      final browser = ChatBrowserData(second)..start();
      addTearDown(browser.dispose);

      await second.initialize();
      for (var i = 0; i < 40 && browser.state.loading; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        browser.state.loading,
        isFalse,
        reason:
            'Deferred secondary profile projects.tree must not keep Chats spinner active in finally',
      );
      expect(browser.hasCompleteSnapshot('default'), isTrue);
      expect(defaultProjectsGate.isCompleted, isFalse);
      defaultProjectsGate.complete();
    },
  );

  test(
    'Healthy live-socket resumeConnection refreshes profiles in parallel without flashing reconnecting',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      final clientWorkGate = Completer<void>();
      addTearDown(() {
        if (!clientWorkGate.isCompleted) clientWorkGate.complete();
      });
      var resuming = false;
      final startedDuringResume = <String>{};
      final gateways = <String, ProfileGateway>{};

      ProfileGateway makeGateway(WorkspaceScope scope) {
        final gateway = ProfileGateway(
          loadClientIdentity: loadTestWingClientIdentity,
          scope: scope,
          discover: () async => const ProfileDiscovery(
            profiles: [
              HermesProfile(name: 'default', isDefault: true),
              HermesProfile(name: 'client-work'),
            ],
            currentName: 'default',
            activeName: 'default',
          ),
          connect: () async {
            if (resuming) {
              startedDuringResume.add(scope.profileName);
              if (scope.profileName == 'client-work') {
                await clientWorkGate.future;
              }
            }
          },
          get: (path, query) async {
            if (path == 'sessions') {
              return {
                'sessions': <Map<String, dynamic>>[],
                'offset': int.parse(query['offset'] ?? '0'),
                'limit': int.parse(query['limit'] ?? '50'),
                'total': 0,
              };
            }
            if (path.endsWith('/messages')) {
              return {
                'session_id': 'chat-${scope.profileName}',
                'messages': <Map<String, dynamic>>[],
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
            if (method == 'projects.tree') {
              return {'projects': <Map<String, dynamic>>[]};
            }
            if (method == 'session.create' || method == 'session.resume') {
              return {
                ...canonicalSnapshotFields,
                'session_id': 'runtime-${scope.profileName}',
                'stored_session_id': 'chat-${scope.profileName}',
                'session_key': 'chat-${scope.profileName}',
                'running': scope.profileName == 'default',
                'info': {'profile_name': scope.profileName},
              };
            }
            return {'sessions': <Map<String, dynamic>>[]};
          },
        );
        gateways[scope.profileName] = gateway;
        return gateway;
      }

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'silent-parallel-resume-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final defaultChat = await controller.createChat(canDispatch: () => true);
      gateways['default']!.onEvent?.call(
        StreamEvent(
          type: 'session.info',
          sessionId: defaultChat.runtime.runtimeId,
          data: {'session_id': defaultChat.runtime.runtimeId, 'running': true},
        ),
      );
      expect(defaultChat.runtime.blocksTurnAdmission, isTrue);
      await controller.switchProfile('client-work');
      expect(controller.connectionStatus.liveAvailable('default'), isTrue);
      expect(controller.connectionStatus.liveAvailable('client-work'), isTrue);

      final observedPhases = <ServerConnectionPhase>[];
      controller.connectionStatus.addListener(() {
        observedPhases.add(controller.connectionStatus.phase);
      });

      resuming = true;
      final resumeFuture = controller.resumeConnection();
      await Future<void>.delayed(Duration.zero);
      expect(
        startedDuringResume,
        containsAll(['client-work', 'default']),
        reason:
            'Active healthy live profiles must refresh in parallel on warm resume',
      );
      expect(
        controller.connectionStatus.phase,
        ServerConnectionPhase.connected,
      );
      expect(controller.recovering, isFalse);
      clientWorkGate.complete();
      await resumeFuture;
      expect(
        observedPhases,
        isNot(contains(ServerConnectionPhase.reconnecting)),
      );
    },
  );

  test(
    'Cold start pre-connects saved Chats filter profile in parallel with active profile',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);
      await appPrefs.chooseBrowserPreferences(
        'filter-preconnect-test',
        BrowserPreferenceIntent.toggle(BrowserFilter.profile, 'default'),
      );

      final activeConnectGate = Completer<void>();
      addTearDown(() {
        if (!activeConnectGate.isCompleted) activeConnectGate.complete();
      });
      final connects = <String>[];

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [
            HermesProfile(name: 'default', isDefault: true),
            HermesProfile(name: 'client-work'),
          ],
          currentName: 'client-work',
          activeName: 'client-work',
        ),
        connect: () async {
          connects.add(scope.profileName);
          if (scope.profileName == 'client-work') {
            await activeConnectGate.future;
          }
        },
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'sessions': <Map<String, dynamic>>[],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 0,
            };
          }
          return {};
        },
        rpc: (method, params) async => method == 'projects.tree'
            ? {'projects': <Map<String, dynamic>>[]}
            : {'sessions': <Map<String, dynamic>>[]},
      );

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'filter-preconnect-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);

      final initFuture = controller.initialize();
      for (var i = 0; i < 20 && !connects.contains('default'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(
        connects,
        containsAll(['default', 'client-work']),
        reason:
            'Saved Chats filter profile must start connecting in parallel during initialize()',
      );
      activeConnectGate.complete();
      await initFuture;
    },
  );

  test(
    'refreshRecents(preferFreshProjects: true) finishes without awaiting slow projects.tree for persisted zero-project and populated profiles',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      Completer<void>? projectsGate;
      addTearDown(() {
        final gate = projectsGate;
        if (gate != null && !gate.isCompleted) gate.complete();
      });

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [
            HermesProfile(name: 'default', isDefault: true),
            HermesProfile(name: 'empty-proj'),
          ],
          currentName: 'default',
          activeName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'sessions': <Map<String, dynamic>>[],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 0,
            };
          }
          return {};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') {
            final gate = projectsGate;
            if (gate != null) await gate.future;
            return {
              'projects': scope.profileName == 'default'
                  ? [
                      {
                        'id': 'p1',
                        'label': 'Alpha',
                        'path': '/alpha',
                        'sessionCount': 0,
                        'sessionIds': <String>[],
                        'lastActive': 100.0,
                      },
                    ]
                  : <Map<String, dynamic>>[],
            };
          }
          if (method == 'inbox.list') {
            return {'items': <Map<String, dynamic>>[], 'unread_count': 0};
          }
          if (method == 'sessions.list' || method == 'session.active_list') {
            return {'sessions': <Map<String, dynamic>>[]};
          }
          return {};
        },
      );

      // Cold start #1 persists both 'default' (1 project) and 'empty-proj' (0 projects).
      final first = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'recents-defer-projects-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      await first.initialize();
      await first.refreshRecents(preferFreshProjects: true);
      first.dispose();

      // Cold start #2 blocks live projects.tree for BOTH profiles.
      // refreshRecents(preferFreshProjects: true) must settle immediately.
      projectsGate = Completer<void>();
      final second = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'recents-defer-projects-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(second.dispose);
      await second.initialize();
      expect(second.browserResource('empty-proj').hasPersistedProjects, isTrue);

      await second
          .refreshRecents(preferFreshProjects: true)
          .timeout(const Duration(seconds: 2));
      expect(second.recentsLoaded, isTrue);
      expect(projectsGate.isCompleted, isFalse);
      projectsGate.complete();
    },
  );

  test(
    'Pending chat restoration resumes multiple saved pending chats in parallel',
    () async {
      final scope = WorkspaceScope(
        connectionId: 'same-id',
        connectionIdentity: 'parallel-pending-test',
        profileName: 'default',
      );
      SharedPreferences.setMockInitialValues({
        'profile_pending_v2_parallel-pending-test': [
          jsonEncode(ProfileSessionKey(scope, 'pending-1').toJson()),
          jsonEncode(ProfileSessionKey(scope, 'pending-2').toJson()),
        ],
      });
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      final firstResumeGate = Completer<void>();
      addTearDown(() {
        if (!firstResumeGate.isCompleted) firstResumeGate.complete();
      });
      final resumedIds = <String>{};

      ProfileGateway makeGateway(WorkspaceScope s) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: s,
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'default', isDefault: true)],
          currentName: 'default',
          activeName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'sessions': <Map<String, dynamic>>[],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 0,
            };
          }
          if (path.endsWith('/messages')) {
            return {
              'session_id': path.split('/')[1],
              'messages': <Map<String, dynamic>>[],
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
          return {'id': path.split('/').last, 'title': 'Pending Chat'};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') {
            return {'projects': <Map<String, dynamic>>[]};
          }
          if (method == 'sessions.list' || method == 'session.active_list') {
            return {'sessions': <Map<String, dynamic>>[]};
          }
          if (method == 'session.resume') {
            final id = params['session_id'] as String;
            resumedIds.add(id);
            if (id == 'pending-1') {
              await firstResumeGate.future;
            }
            return {
              ...canonicalSnapshotFields,
              'session_id': 'runtime-$id',
              'stored_session_id': id,
              'session_key': id,
              'info': {'profile_name': 'default'},
            };
          }
          return {...canonicalSnapshotFields};
        },
      );

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'parallel-pending-test',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);

      final initFuture = controller.initialize();
      for (var i = 0; i < 40 && !resumedIds.contains('pending-2'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(
        resumedIds,
        containsAll(['pending-1', 'pending-2']),
        reason:
            'Pending chats must resume in parallel rather than blocking serially',
      );
      firstResumeGate.complete();
      await initFuture;
    },
  );

  test(
    'Foreground resumeConnection stays silent when unopened snapshot chats are offline',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      SharedPreferences.setMockInitialValues({
        'workspace_reading_v1_silent-snapshot-resume': jsonEncode({
          'selected': 'default',
          'profiles': [
            {
              'name': 'default',
              'archived': false,
              'sessions': [
                {
                  'id': 'old-snap-1',
                  'profile': 'default',
                  'title': 'Old Snap',
                  'source': 'web',
                  'last_active': now - 7200,
                },
              ],
              'projects': <Object>[],
              'chats': [
                {
                  'id': 'old-snap-1',
                  'title': 'Old Snap',
                  'source': 'web',
                  'archived': false,
                  'messages': <Object>[],
                },
              ],
            },
          ],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      const profiles = [HermesProfile(name: 'default', isDefault: true)];

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: profiles,
          activeName: 'default',
          currentName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
              'sessions': [
                {
                  'id': 'old-snap-1',
                  'profile': 'default',
                  'title': 'Old Snap',
                  'source': 'web',
                  'last_active': now - 7200,
                },
              ],
            };
          }
          return {'messages': <Object>[]};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') return {'projects': <Object>[]};
          if (method == 'inbox.list') return {'items': <Object>[]};
          if (method == 'session.active_list') return {'sessions': <Object>[]};
          return {...canonicalSnapshotFields};
        },
      );

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'silent-snapshot-resume',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.current!.chats['old-snap-1']!.runtime.offline, isTrue);

      var sawReconnecting = false;
      void listener() {
        if (controller.connectionStatus.phase ==
            ServerConnectionPhase.reconnecting) {
          sawReconnecting = true;
        }
      }

      controller.connectionStatus.addListener(listener);
      addTearDown(() => controller.connectionStatus.removeListener(listener));

      await controller.resumeConnection(networkChanged: false);
      expect(
        sawReconnecting,
        isFalse,
        reason:
            'Unopened offline snapshot chats must not trigger visible Reconnecting on healthy foreground resume',
      );
    },
  );

  test(
    'refreshRecents skips sessionMetadata and message reads for listed old snapshot chats',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      final oldTime = now - 86400 * 5;
      SharedPreferences.setMockInitialValues({
        'workspace_reading_v1_recents-listed-old': jsonEncode({
          'selected': 'default',
          'profiles': [
            {
              'name': 'default',
              'archived': false,
              'sessions': [
                {
                  'id': 'old-listed-chat',
                  'profile': 'default',
                  'title': 'Old Listed Chat',
                  'source': 'web',
                  'last_active': oldTime,
                },
              ],
              'projects': <Object>[],
              'chats': [
                {
                  'id': 'old-listed-chat',
                  'title': 'Old Listed Chat',
                  'source': 'web',
                  'archived': false,
                  'messages': <Object>[],
                },
              ],
            },
          ],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      const profiles = [HermesProfile(name: 'default', isDefault: true)];
      final queriedOldIds = <String>[];

      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: profiles,
          activeName: 'default',
          currentName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
              'sessions': [
                {
                  'id': 'old-listed-chat',
                  'profile': 'default',
                  'title': 'Old Listed Chat',
                  'source': 'web',
                  'last_active': oldTime,
                },
              ],
            };
          }
          if (path.startsWith('sessions/old-listed-chat')) {
            queriedOldIds.add(path);
          }
          return {'messages': <Object>[]};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') return {'projects': <Object>[]};
          if (method == 'inbox.list') return {'items': <Object>[]};
          if (method == 'session.active_list') return {'sessions': <Object>[]};
          return {...canonicalSnapshotFields};
        },
      );

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'recents-listed-old',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      await controller.refreshRecents(preferFreshProjects: true);
      expect(
        queriedOldIds,
        isEmpty,
        reason:
            'Old snapshot chats already listed in sessions() must not be re-fetched as unlisted Bot Chats',
      );
    },
  );

  test(
    'GroupNotificationSession refreshes multiple group rooms in parallel',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final room1Gate = Completer<void>();
      addTearDown(() {
        if (!room1Gate.isCompleted) room1Gate.complete();
      });
      final startedRooms = <String>{};

      final groupScope = WorkspaceScope(
        connectionId: 'same-id',
        connectionIdentity: 'parallel-group-notif',
        profileName: 'default',
      );
      final session = GroupNotificationSession(
        scope: groupScope,
        instance: 'Test',
        preferences: prefs,
        read: (method, params) async {
          if (method == 'groups.list') {
            return {
              'rooms': [
                {'room_id': 'room-1', 'name': 'Room 1'},
                {'room_id': 'room-2', 'name': 'Room 2'},
              ],
              'next_offset': null,
            };
          }
          if (method == 'groups.state') {
            final roomId = params['room_id'] as String;
            startedRooms.add(roomId);
            if (roomId == 'room-1') {
              await room1Gate.future;
            }
            return {
              'room': {
                'room_id': roomId,
                'name': roomId,
                'status': 'idle',
                'latest_seq': 0,
              },
              'pending_actions': <Object>[],
            };
          }
          return {'events': <Object>[]};
        },
        observations: GroupObservations(groupScope),
        publish: (_) async {},
        command: (_, _) async => <String, dynamic>{},
        publishInputs: (_) async {},
        clearRead: (_, _) async {},
      );
      addTearDown(session.dispose);

      final refreshFuture = session.refresh();
      for (var i = 0; i < 40 && !startedRooms.contains('room-2'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(
        startedRooms,
        containsAll(['room-1', 'room-2']),
        reason:
            'GroupNotificationSession must refresh group rooms in parallel instead of serially',
      );
      room1Gate.complete();
      await refreshFuture;
    },
  );

  test(
    'ChatBrowserData passes exclude_sources in Chats visibility mode instead of fetching all automation rows',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      final listQueries = <Map<String, String>>[];
      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'default', isDefault: true)],
          activeName: 'default',
          currentName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            listQueries.add(Map<String, String>.from(query));
            return {
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
              'sessions': [
                {
                  'id': 'chat-1',
                  'profile': 'default',
                  'title': 'Human Chat',
                  'source': 'web',
                  'last_active': 1700000000,
                },
              ],
            };
          }
          return {'messages': <Object>[]};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') return {'projects': <Object>[]};
          if (method == 'inbox.list') return {'items': <Object>[]};
          if (method == 'session.active_list') return {'sessions': <Object>[]};
          return {...canonicalSnapshotFields};
        },
      );

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'browser-visibility-exclude',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      listQueries.clear();

      final browser = ChatBrowserData(controller);
      addTearDown(browser.dispose);
      await browser.refresh(archivedOnly: false);

      expect(listQueries, isNotEmpty);
      expect(
        listQueries.every(
          (query) =>
              query['exclude_sources'] ==
              'cron,tool,subagent,kanban,oneshot,bot_room',
        ),
        isTrue,
        reason:
            'Chats mode must filter out automated sources server-side to avoid paginating thousands of cron/subagent rows',
      );
    },
  );

  test(
    'Opening an idle offline chat skips the redundant second history fetch when resume keeps the same session',
    () async {
      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPrefs = AppPreferences(prefs);
      addTearDown(appPrefs.dispose);

      var historyReads = 0;
      final contextBreakdownSessions = <Object?>[];
      ProfileGateway makeGateway(WorkspaceScope scope) => ProfileGateway(
        loadClientIdentity: loadTestWingClientIdentity,
        scope: scope,
        discover: () async => const ProfileDiscovery(
          profiles: [HermesProfile(name: 'default', isDefault: true)],
          activeName: 'default',
          currentName: 'default',
        ),
        get: (path, query) async {
          if (path == 'sessions') {
            return {
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '50'),
              'total': 1,
              'sessions': [
                {
                  'id': 'recent-1',
                  'profile': 'default',
                  'title': 'Recent Chat',
                  'source': 'web',
                  'last_active': now - 60,
                },
              ],
            };
          }
          if (path == 'sessions/recent-1/messages') {
            historyReads++;
            return {
              'session_id': 'recent-1',
              'messages': [
                {
                  'id': 1,
                  'role': 'assistant',
                  'content': 'Hello!',
                  'timestamp': now - 60,
                },
              ],
              'pagination': {
                'offset': int.parse(query['offset'] ?? '0'),
                'limit': int.parse(query['limit'] ?? '50'),
                'returned': 1,
                'has_more': false,
                'next_cursor': null,
                'order': 'latest',
              },
            };
          }
          return {'id': 'recent-1', 'title': 'Recent Chat', 'source': 'web'};
        },
        rpc: (method, params) async {
          if (method == 'projects.tree') return {'projects': <Object>[]};
          if (method == 'inbox.list') return {'items': <Object>[]};
          if (method == 'session.active_list') return {'sessions': <Object>[]};
          if (method == 'session.resume') {
            return {
              ...canonicalSnapshotFields,
              'session_id': 'runtime-recent-1',
              'stored_session_id': 'recent-1',
              'session_key': 'recent-1',
              'info': {'profile_name': 'default'},
            };
          }
          if (method == 'session.context_breakdown') {
            contextBreakdownSessions.add(params['session_id']);
            return {
              'context_used': 32768,
              'context_max': 131072,
              'context_percent': 25,
            };
          }
          if (method == 'session.stats') {
            return <String, dynamic>{};
          }
          return {...canonicalSnapshotFields};
        },
      );

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'single-history-open',
        preferences: prefs,
        appPreferences: appPrefs,
        gatewayFactory: makeGateway,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      final key = ProfileSessionKey(controller.current!.scope, 'recent-1');
      final opened = await controller.openSessionForReading(
        key,
        isCurrentRequest: () => true,
        onReadingAvailable: (_) {},
      );
      expect(opened, isNotNull);
      expect(
        historyReads,
        1,
        reason:
            'Opening an idle chat should fetch history once instead of repeating it after session.resume',
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        contextBreakdownSessions,
        contains('runtime-recent-1'),
        reason:
            'Skipping the redundant second history fetch must still refresh context against the resumed runtime',
      );
      expect(opened!.context?.used, 32768);
    },
  );

  test(
    'GroupNotificationSession.ensureActivated does not re-sweep rooms once activated',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var listCalls = 0;
      final groupScope = WorkspaceScope(
        connectionId: 'same-id',
        connectionIdentity: 'ensure-activated-noop',
        profileName: 'default',
      );
      final session = GroupNotificationSession(
        scope: groupScope,
        instance: 'Test',
        preferences: prefs,
        read: (method, params) async {
          if (method == 'groups.list') {
            listCalls++;
            return {'rooms': <Object>[], 'next_offset': null};
          }
          return {'events': <Object>[]};
        },
        observations: GroupObservations(groupScope),
        publish: (_) async {},
        command: (_, _) async => <String, dynamic>{},
        publishInputs: (_) async {},
        clearRead: (_, _) async {},
      );
      addTearDown(session.dispose);

      await session.ensureActivated();
      expect(listCalls, 1);
      await session.ensureActivated();
      expect(
        listCalls,
        1,
        reason:
            'Subsequent ensureActivated calls must not repeat groups.list sweeps',
      );
    },
  );

  test(
    'BotsRepository.presence skips ownership probes for idle resident sessions',
    () async {
      final fixture = BotsFixture();
      final probedKeys = <String>{};
      final repository = BotsRepository(
        scope: fixture.repository.scope,
        instance: fixture.repository.instance,
        groupObservations: fixture.repository.groupObservations,
        read: (profile, method, params) async {
          if (method == 'session.active_list') {
            return {
              'sessions': [
                {
                  'id': 'runtime-idle-1',
                  'session_key': 'idle-chat-1',
                  'status': 'idle',
                },
                {
                  'id': 'runtime-idle-2',
                  'session_key': 'idle-chat-2',
                  'status': 'idle',
                },
              ],
            };
          }
          return fixture.read(profile, method, params);
        },
        command: (_, _, _, _, _) async => <String, dynamic>{},
        ownership: (profile, sessions) async {
          probedKeys.addAll(sessions);
          return const <String>{};
        },
      );
      final roster = await repository.bots();
      final observation = await repository.presence(roster);
      expect(observation.validated, isTrue);
      expect(
        probedKeys,
        isEmpty,
        reason:
            'Idle resident runtimes cannot change bot presence and must not trigger cross-profile ownership probes',
      );
      expect(observation.values.values, everyElement(BotPresence.idle));
    },
  );

  test(
    'ProfileGatewayConnection coalesces concurrent in-flight discover calls',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      var profileRequests = 0;
      var activeRequests = 0;
      final releaseProfiles = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final sub = server.listen((request) async {
        if (request.uri.path == '/auth/password-login') {
          await request.drain<void>();
          request.response.headers.add(
            'set-cookie',
            'hermes_session_at=coalesce; Path=/',
          );
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/profiles') {
          profileRequests++;
          if (profileRequests == 1) await releaseProfiles.future;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'profiles': [
                {'name': 'default', 'is_default': true},
                {'name': 'butler', 'is_default': false},
              ],
            }),
          );
          await request.response.close();
          return;
        }
        if (request.uri.path == '/api/profiles/active') {
          activeRequests++;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({'current': 'default', 'active': 'default'}),
          );
          await request.response.close();
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });
      addTearDown(sub.cancel);

      final access = ConnectionAccess(
        connection: SavedConnection(
          id: 'discover-coalesce',
          label: 'Coalesce',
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
      addTearDown(connection.close);

      final gw1 = connection.create(
        WorkspaceScope(
          connectionId: 'discover-coalesce',
          connectionIdentity: 'discover-coalesce',
          profileName: 'default',
        ),
      );
      final gw2 = connection.createSharedRpc(
        WorkspaceScope(
          connectionId: 'discover-coalesce',
          connectionIdentity: 'discover-coalesce',
          profileName: 'butler',
        ),
      );
      final gw3 = connection.createReadOnly(
        WorkspaceScope(
          connectionId: 'discover-coalesce',
          connectionIdentity: 'discover-coalesce',
          profileName: 'butler',
        ),
      );
      addTearDown(() {
        gw1.close();
        gw2.close();
        gw3.close();
      });

      final concurrent = Future.wait([
        gw1.discover(),
        gw2.discover(),
        gw3.discover(),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      releaseProfiles.complete();
      final results = await concurrent;
      expect(results.map((d) => d.profiles.length), [2, 2, 2]);
      expect(
        profileRequests,
        1,
        reason: 'Concurrent discover() calls must share one in-flight request',
      );
      expect(activeRequests, 1);

      // A sequential discover() after completion must make a fresh request.
      await gw1.discover();
      expect(profileRequests, 2);
      expect(activeRequests, 2);
    },
  );
}
