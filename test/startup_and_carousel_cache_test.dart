import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/recent_conversation.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/bot_avatar_disk_cache.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/services/recent_conversation_snapshot_store.dart';
import 'package:wing/core/services/recent_conversation_snapshots.dart';
import 'package:wing/core/services/workspace_recents_session.dart';
import 'package:wing/core/widgets/recent_conversations/conversation_card_snapshots.dart';

import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'support/bots_fixture.dart';
import 'support/profile_browser_fixture.dart';
import 'support/wing_client_identity_fixture.dart';

class _MemoryStore implements CredentialStore {
  final values = <String, String>{};
  @override
  Future<void> delete(String key) async => values.remove(key);
  @override
  Future<String?> read(String key) async => values[key];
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
      final atlasScope = first.state.bots
          .firstWhere((bot) => bot.profile.name == 'atlas')
          .scope;
      final borrower1 = first.createAvatarBorrower();
      addTearDown(borrower1.dispose);
      borrower1.replaceDemand({atlasScope});
      for (var i = 0; i < 10 && borrower1.imageFor(atlasScope) == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(assetRpcs, 1);
      expect(borrower1.imageFor(atlasScope), orderedEquals(base64Decode(png)));
      await Future<void>.delayed(const Duration(milliseconds: 30));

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
}
