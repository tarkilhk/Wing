import 'package:wing/core/services/group_observations.dart';
import 'package:wing/core/services/workspace_recents_session.dart';
import 'package:wing/core/services/bots_repository.dart';
import 'package:wing/core/widgets/bot_avatar.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'support/bots_fixture.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/bots.dart';
import 'package:wing/core/models/health_alert.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_live_activity.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/screens/workspace_overview_content.dart';
import 'package:wing/core/widgets/recent_identity_card.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/theme/project_icon_glyphs.dart';

const _capture = bool.fromEnvironment('CAPTURE_RECENTS');

class _ActivityHost {
  final live = <String, List<Map<String, dynamic>>>{};
  List<Map<String, dynamic>> inbox = [];
  final failed = <String>{};
  bool includeHistory = false;
  Completer<void>? heldRefresh;
  Completer<void>? refreshStarted;

  Future<ProfileDiscovery> discover() async => ProfileDiscovery(
    profiles: [const HermesProfile(name: 'main')],
    currentName: 'main',
    activeName: 'main',
  );

  ProfileGateway gateway(WorkspaceScope scope) => ProfileGateway(
    scope: scope,
    discover: discover,
    connect: () async {},
    get: (path, query) async => path == 'sessions/search'
        ? {
            'results': [
              for (final row in const [
                {'id': 'running', 'title': 'Running job', 'profile': 'main'},
                {'id': 'needs-input', 'title': 'Question', 'profile': 'main'},
                {
                  'id': 'side-work',
                  'title': 'Deploy checks',
                  'profile': 'main',
                },
                {
                  'id': 'idle-old',
                  'title': 'Idle old server',
                  'profile': 'main',
                },
              ])
                if (row['id'] == query['q'])
                  {
                    'session_id': row['id'],
                    'title': row['title'],
                    'profile': row['profile'],
                  },
            ],
          }
        : RegExp(r'^sessions/[^/]+$').hasMatch(path)
        ? const <Map<String, dynamic>>[
            {'id': 'running', 'title': 'Running job', 'profile': 'main'},
            {'id': 'needs-input', 'title': 'Question', 'profile': 'main'},
            {'id': 'side-work', 'title': 'Deploy checks', 'profile': 'main'},
            {'id': 'idle-old', 'title': 'Idle old server', 'profile': 'main'},
          ].singleWhere(
            (row) => row['id'] == Uri.decodeComponent(path.split('/')[1]),
          )
        : path == 'sessions'
        ? {
            'sessions': [
              if (includeHistory)
                {
                  'id': 'recent',
                  'title': 'Draft the setup guide',
                  'profile': 'main',
                  'last_active':
                      DateTime.now().millisecondsSinceEpoch / 1000 - 7200,
                  'unread': true,
                },
              {'id': 'running', 'title': 'Running job', 'profile': 'main'},
              {'id': 'needs-input', 'title': 'Question', 'profile': 'main'},
              {'id': 'side-work', 'title': 'Deploy checks', 'profile': 'main'},
              {'id': 'idle-old', 'title': 'Idle old server', 'profile': 'main'},
            ],
            'offset': int.parse(query['offset']!),
            'limit': int.parse(query['limit']!),
            'total': includeHistory ? 5 : 4,
          }
        : {
            'session_id': path.split('/')[1],
            'messages': <Map<String, dynamic>>[
              if (includeHistory)
                {
                  'id': 1,
                  'role': 'assistant',
                  'content': 'Guide ready',
                  'timestamp':
                      DateTime.now().millisecondsSinceEpoch / 1000 -
                      (path == 'sessions/needs-input/messages'
                          ? 360
                          : path == 'sessions/running/messages'
                          ? 600
                          : path == 'sessions/side-work/messages'
                          ? 1200
                          : 7200),
                },
            ],
            'pagination': {
              'offset': 0,
              'limit': int.parse(query['limit'] ?? '50'),
              'returned': includeHistory ? 1 : 0,
              'has_more': false,
              'next_cursor': null,
              'order': 'latest',
            },
          },
    rpc: (method, params) async {
      if (method == 'inbox.list') {
        return {
          'items': inbox,
          'unread_count': inbox.where((row) => row['unread'] == true).length,
        };
      }
      if (method == 'subagent.roster') return {'sessions': <Object>[]};
      if (method == 'session.active_list') {
        if (heldRefresh != null) {
          if (refreshStarted?.isCompleted == false) refreshStarted!.complete();
          await heldRefresh!.future;
        }
        if (failed.contains(scope.profileName)) throw StateError('offline');
        return {'sessions': live[scope.profileName] ?? []};
      }
      if (method == 'projects.tree') {
        return {
          'projects': [
            {
              'id': 'sync',
              'label': 'Sync',
              'icon': 'repo',
              'color': '#A78BFA',
              'sessionIds': ['needs-input'],
            },
          ],
        };
      }
      return {};
    },
  );
}

void main() {
  setUpAll(() async {
    if (!_capture) return;
    for (final entry in {
      'Roboto': 'build/studio-roboto.ttf',
      'MaterialIcons': 'build/studio-icons.otf',
      'WingProjectIcons': 'assets/fonts/codicons.ttf',
    }.entries) {
      await (FontLoader(entry.key)..addFont(
            File(entry.value).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  late _ActivityHost host;
  late ProfileWorkspaceController controller;
  late AppPreferences preferences;
  late BotsSession bots;
  late WorkspaceRecentsSession recents;
  late BotsFixture fixture;
  late DateTime now;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    host = _ActivityHost()..includeHistory = true;
    final saved = await SharedPreferences.getInstance();
    preferences = AppPreferences(saved);
    controller = ProfileWorkspaceController(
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
      connectionIdentity: 'activity-filter-test',
      preferences: saved,
      appPreferences: preferences,
      gatewayFactory: host.gateway,
    );
    await controller.initialize();
    host.live['main'] = [
      {
        'id': 'runtime-running',
        'session_key': 'running',
        'status': 'working',
        'last_active': DateTime.now().millisecondsSinceEpoch / 1000,
      },
      {
        'id': 'runtime-input',
        'session_key': 'needs-input',
        'status': 'waiting',
        'last_active': 1,
      },
      {
        'id': 'runtime-side',
        'session_key': 'side-work',
        'status': 'idle',
        'last_active': 2,
        'side_tasks_running': 2,
      },
    ];
    await controller.refreshRecents();
    now = DateTime.now();
    fixture = BotsFixture();
    fixture.profiles.first['name'] = 'main';
    fixture.profiles.first['ui_meta']['hermes-bots']['title'] = 'Scout';
    fixture.profiles.first['canonical_session'] = {
      'id': 'running',
      'resolved_id': 'running',
      'preview': 'Body text must stay out of Recents',
    };
    fixture.events.add({
      'room_id': 'room-1',
      'seq': 1,
      'kind': 'message.member',
      'created_at': DateTime.now().millisecondsSinceEpoch / 1000 - 720,
      'actor': {'kind': 'member', 'id': 'atlas', 'display_name': 'Scout'},
      'payload': {'text': 'Room discussion excerpt'},
    });
    bots = BotsSession(
      (_) async => [
        BotsRepository(
          groupObservations: GroupObservations(controller.current!.scope),
          scope: controller.current!.scope,
          instance: 'Host',
          read: fixture.read,

          command: fixture.command,
          ownership: fixture.ownership,
        ),
      ],
      now: () => now,
    );
    await bots.refresh();
    recents = WorkspaceRecentsSession(controller, bots, foreground: true);
  });
  tearDown(() {
    recents.dispose();
    bots.dispose();
    controller.dispose();
    preferences.dispose();
  });

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('Hermes Inbox card in ${brightness.name} at $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        host.inbox = [
          {
            'session_id': 'daily-run',
            'job_id': 'daily',
            'job_name': 'Daily report',
            'delivered_at': DateTime.now().millisecondsSinceEpoch / 1000 + 1,
            'preview': 'Two reports are ready to review.',
            'unread': true,
            'running': true,
          },
        ];
        await recents.refresh(force: true);
        final frame = GlobalKey();
        ProfileRecentChat? opened;
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: wingTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: RepaintBoundary(key: frame, child: child),
            ),
            home: Scaffold(
              appBar: AppBar(title: const Text('Recents')),
              body: WorkspaceActivityContent(
                recents: recents,
                visible: false,
                onOpen: (item, _) => opened = item,
                onOpenGroup: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final card = find.byKey(const ValueKey('activity-main-daily-run'));
        expect(card.hitTestable(), findsOneWidget);
        for (final label in [
          'Hermes Inbox',
          'Daily report',
          'Running',
          'New result',
        ]) {
          expect(
            find.descendant(of: card, matching: find.text(label)),
            findsOneWidget,
          );
        }
        if (_capture) {
          final boundary =
              frame.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            try {
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File(
                'build/recents-review/${brightness.name}-$scale-inbox.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
        await tester.tap(card);
        expect(opened?.key.sessionId, 'daily-run');
        expect(opened?.key.workspace.profileName, 'main');
        expect(tester.takeException(), isNull);
      });

      testWidgets('approved identity cards in ${brightness.name} at $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final frame = GlobalKey();
        ProfileRecentChat? opened;
        List<WorkspaceRecentItem>? displayed;
        String? openedRoom;
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: wingTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: true,
              ),
              child: RepaintBoundary(key: frame, child: child),
            ),
            home: Scaffold(
              appBar: AppBar(title: const Text('Recents')),
              body: WorkspaceActivityContent(
                recents: recents,
                visible: false,
                onOpen: (item, rows) {
                  opened = item;
                  displayed = rows;
                },
                onOpenGroup: (group) async {
                  openedRoom = group.id;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(controller.activityProfileErrors, isEmpty);
        expect(find.byType(FilterChip), findsNothing);
        expect(find.text('Ongoing'), findsNothing);
        expect(find.text('Last 24 hours'), findsNothing);
        expect(find.textContaining('Body text'), findsNothing);
        expect(find.text('Room discussion excerpt'), findsOneWidget);
        expect(find.text('New answer'), findsWidgets);
        expect(find.text('Sync'), findsOneWidget);
        expect(find.byIcon(ProjectIconGlyphs.of('repo')), findsOneWidget);
        controller.current!.gateway.onEvent!(
          StreamEvent(type: 'sessions.changed', sessionId: '', data: const {}),
        );
        controller.showList();
        await tester.pumpAndSettle();
        final assignedRow = find.byKey(
          const ValueKey('activity-main-needs-input'),
        );
        expect(
          find.descendant(of: assignedRow, matching: find.text('Sync')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: assignedRow, matching: find.text('No project')),
          findsNothing,
        );
        expect(find.byIcon(ProjectIconGlyphs.of('repo')), findsOneWidget);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pumpAndSettle();
        final botRow = find.byKey(const ValueKey('activity-main-running'));
        for (
          var wait = 0;
          wait < 20 &&
              find
                  .descendant(of: botRow, matching: find.byType(BotAvatar))
                  .evaluate()
                  .isEmpty;
          wait++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        final avatar = find.descendant(
          of: botRow,
          matching: find.byType(BotAvatar),
        );
        expect(avatar, findsOneWidget);
        final unassignedRow = find.byKey(
          const ValueKey('activity-main-side-work'),
        );
        final groupRow = find.byKey(
          const ValueKey('recent-group-activity-filter-test/room-1'),
        );
        expect(
          find.descendant(of: botRow, matching: find.text('No project')),
          findsNothing,
        );
        expect(
          find.descendant(of: groupRow, matching: find.text('No project')),
          findsNothing,
        );
        final botName = find.descendant(
          of: botRow,
          matching: find.text('Scout'),
        );
        expect(botName, findsOneWidget);
        expect(
          tester.getRect(botName).right,
          lessThan(tester.getRect(avatar).left),
        );
        expect(
          find.descendant(of: botRow, matching: find.text('M')),
          findsNothing,
        );
        expect(
          find.descendant(of: botRow, matching: find.text('Running job')),
          findsNothing,
        );
        if (_capture) {
          final boundary =
              frame.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File(
              'build/recents-review/${brightness.name}-$scale-approved.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        await tester.scrollUntilVisible(
          unassignedRow,
          120,
          scrollable: find.byType(Scrollable),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: unassignedRow, matching: find.text('No project')),
          findsOneWidget,
        );
        final room = find.byKey(
          const ValueKey('recent-group-activity-filter-test/room-1'),
        );
        await tester.ensureVisible(room);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: room, matching: find.text('Research team')),
        );
        await tester.pumpAndSettle();
        expect(openedRoom, 'room-1');
        await tester.scrollUntilVisible(
          botRow,
          -120,
          scrollable: find.byType(Scrollable),
        );
        await tester.pumpAndSettle();
        await tester.tap(botName);
        await tester.pumpAndSettle();
        expect(opened?.key.sessionId, 'running');
        expect(
          displayed!.map((row) => row.chat?.key.sessionId ?? row.group!.id),
          ['needs-input', 'running', 'room-1', 'side-work', 'recent'],
        );
        expect(() => displayed!.clear(), throwsUnsupportedError);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'gateway outage leaves reporting to Alerts in ${brightness.name} at $scale',
        (tester) async {
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final frame = GlobalKey();
          now = now.add(const Duration(minutes: 5));
          controller.connectionStatus.onInterruption = null;
          host.failed.add('main');
          fixture.readHook = (_, _, _) async =>
              throw const SocketException('offline');
          controller.connectionStatus.accessFailed(
            const SocketException('offline'),
          );
          controller.connectionStatus.liveChanged('outage-test', false);
          await controller.refreshRecents();
          await bots.refresh();
          expect(bots.state.errors.length, greaterThan(1));
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: RepaintBoundary(key: frame, child: child),
              ),
              home: Scaffold(
                appBar: AppBar(title: const Text('Recents')),
                body: WorkspaceActivityContent(
                  recents: recents,
                  visible: false,
                  onOpen: (_, _) {},
                  onOpenGroup: (_) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (_capture) {
            final boundary =
                frame.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File(
                'build/recents-review/${brightness.name}-$scale-outage.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
          expect(find.byType(StudioError), findsNothing);
          expect(recents.catalog.error, isNull);
          expect(find.text('Draft the setup guide'), findsOneWidget);
          expect(find.text('Live status could not be loaded.'), findsNothing);
          expect(tester.takeException(), isNull);

          // Transport recovery alone must update the notice without a catalog read.
          controller.connectionStatus.accessAvailable();
          controller.connectionStatus.liveChanged('outage-test', true);
          await tester.pumpAndSettle();
          expect(find.text('Connection interrupted. Try again.'), findsNothing);
          expect(
            find.text('Some recent conversations could not be loaded.'),
            findsOneWidget,
          );
          // Refresh success clears the summary and retains cached content.
          host.failed.clear();
          fixture.readHook = null;
          now = now.add(const Duration(minutes: 5));
          await controller.refreshRecents();
          await bots.refresh();
          await tester.pumpAndSettle();
          expect(find.byType(StudioError), findsNothing);
          await tester.scrollUntilVisible(
            find.text('Draft the setup guide'),
            150,
            scrollable: find.byType(Scrollable),
          );
          expect(find.text('Draft the setup guide'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  testWidgets('offline empty Recents does not claim there are no chats', (
    tester,
  ) async {
    host.includeHistory = false;
    host.live.clear();
    await controller.refreshRecents();
    final emptyBots = BotsSession((_) async => []);
    await emptyBots.refresh();
    final emptyRecents = WorkspaceRecentsSession(
      controller,
      emptyBots,
      foreground: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceActivityContent(
            recents: emptyRecents,
            visible: false,
            onOpen: (_, _) {},
            onOpenGroup: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No recent chats'), findsOneWidget);
    controller.connectionStatus.onInterruption = null;
    controller.connectionStatus.accessFailed(const SocketException('offline'));
    await tester.pumpAndSettle();
    expect(find.text('No recent chats'), findsNothing);
    expect(find.byType(StudioError), findsNothing);
    expect(emptyRecents.contentAvailable, isFalse);
    await tester.pumpWidget(const SizedBox());
    emptyRecents.dispose();
    emptyBots.dispose();
  });
  testWidgets('retains partial status failures with usable chats', (
    tester,
  ) async {
    host.failed.add('main');
    await controller.refreshRecents();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceActivityContent(
            recents: recents,
            visible: false,
            onOpen: (_, _) {},
            onOpenGroup: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Some recent conversations could not be loaded.'),
      findsOneWidget,
    );
    expect(find.text('No recent chats'), findsNothing);
    expect(find.text('Draft the setup guide'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'RecentIdentityCard compactDesktop renders inline age, omits Read footer, highlights selection in ${brightness.name} at $scale',
        (tester) async {
          tester.view.physicalSize = Size(scale == 1 ? 380 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final fixedNow = DateTime(2026, 12, 11, 12, 0);
          final nowSec = fixedNow.millisecondsSinceEpoch / 1000;
          final scope = WorkspaceScope(
            connectionId: 'host',
            connectionIdentity: 'activity-filter-test',
            profileName: 'main',
          );
          final idleRead = WorkspaceRecentItem.chat(
            ProfileRecentChat(
              key: ProfileSessionKey(scope, 'idle-read'),
              title: 'Architecture notes',
              source: 'desktop',
              lastActive: nowSec - 7200,
              messagePreview: 'Everything settled cleanly after the review.',
            ),
            null,
          );
          final selectedIdle = WorkspaceRecentItem.chat(
            ProfileRecentChat(
              key: ProfileSessionKey(scope, 'selected-idle'),
              title: 'Selected thread',
              source: 'desktop',
              lastActive: nowSec - 600,
              messagePreview: 'Ready for the next step.',
            ),
            null,
          );
          final runningUnread = WorkspaceRecentItem.chat(
            ProfileRecentChat(
              key: ProfileSessionKey(scope, 'running-unread'),
              title: 'Release verification',
              source: 'desktop',
              lastActive: nowSec - 10,
              unread: true,
              messagePreview: 'Running integration checks across profiles.',
              activity: ProfileLiveActivity(
                workspace: scope,
                runtimeId: 'rt-1',
                sessionId: 'running-unread',
                title: 'Release verification',
                source: 'desktop',
                lastActive: nowSec - 10,
                state: ProfileLiveActivityState.running,
              ),
            ),
            null,
          );
          final unreadInbox = WorkspaceRecentItem.chat(
            ProfileRecentChat(
              key: ProfileSessionKey(scope, 'inbox-result'),
              title: 'Nightly digest',
              source: 'cron',
              lastActive: nowSec - 180,
              unread: true,
              messagePreview: 'Three summaries filed to Hermes Inbox.',
              inbox: (
                sessionId: 'inbox-result',
                title: 'Nightly digest',
                deliveredAt: nowSec - 180,
                preview: 'Three summaries filed to Hermes Inbox.',
                unread: true,
                running: false,
              ),
            ),
            null,
          );

          Offset? secondaryTapPos;
          final theme = wingTheme(brightness);
          final tokens = theme.extension<WingTokens>()!;
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      RecentIdentityCard(
                        item: idleRead,
                        bots: const [],
                        now: fixedNow,
                        profileChoice: null,
                        isDefault: false,
                        compactDesktop: true,
                        onTap: () {},
                        onSecondaryTapDown: (details) =>
                            secondaryTapPos = details.globalPosition,
                      ),
                      RecentIdentityCard(
                        item: selectedIdle,
                        bots: const [],
                        now: fixedNow,
                        profileChoice: null,
                        isDefault: true,
                        compactDesktop: true,
                        selected: true,
                        onTap: () {},
                      ),
                      RecentIdentityCard(
                        item: runningUnread,
                        bots: const [],
                        now: fixedNow,
                        profileChoice: null,
                        isDefault: false,
                        compactDesktop: true,
                        onTap: () {},
                      ),
                      RecentIdentityCard(
                        item: unreadInbox,
                        bots: const [],
                        now: fixedNow,
                        profileChoice: null,
                        isDefault: false,
                        compactDesktop: true,
                        onTap: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final idleFinder = find.byKey(const ValueKey('activity-main-idle-read'));
          final selectedFinder = find.byKey(
            const ValueKey('activity-main-selected-idle'),
          );
          final runningFinder = find.byKey(
            const ValueKey('activity-main-running-unread'),
          );
          final inboxFinder = find.byKey(
            const ValueKey('activity-main-inbox-result'),
          );

          // Idle read row omits Read footer and places age inline on top row.
          expect(
            find.descendant(of: idleFinder, matching: find.text('Read')),
            findsNothing,
          );
          final idleTitle = find.descendant(
            of: idleFinder,
            matching: find.text('Architecture notes'),
          );
          final idleAge = find.descendant(
            of: idleFinder,
            matching: find.text('2h'),
          );
          expect(idleTitle, findsOneWidget);
          expect(idleAge, findsOneWidget);
          expect(
            tester.widget<Text>(idleAge).style?.fontFeatures,
            contains(const ui.FontFeature.tabularFigures()),
          );
          expect(
            tester.getTopLeft(idleTitle).dy,
            closeTo(tester.getTopLeft(idleAge).dy, 6),
          );
          expect(
            tester.getRect(idleAge).left,
            greaterThanOrEqualTo(tester.getRect(idleTitle).right),
          );

          // Selected row uses primaryContainer fill and 1dp accent-blended border.
          final selectedMaterial = tester.widget<Material>(selectedFinder);
          expect(selectedMaterial.color, theme.colorScheme.primaryContainer);
          final selectedShape = selectedMaterial.shape! as RoundedRectangleBorder;
          expect(
            selectedShape.side.color,
            Color.lerp(tokens.border, tokens.accent, 0.55),
          );
          expect(selectedShape.side.width, 1.0);
          expect(
            find.descendant(of: selectedFinder, matching: find.text('Read')),
            findsNothing,
          );

          // Running + unread row shows green unread dot and status footer.
          expect(
            find.byKey(ValueKey('recent-unread-dot-${runningUnread.identity}')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: runningFinder, matching: find.text('Running')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: runningFinder,
              matching: find.text('New answer'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: runningFinder, matching: find.text('now')),
            findsOneWidget,
          );

          // Unread Inbox row shows Hermes Inbox metadata and New result footer.
          expect(
            find.descendant(
              of: inboxFinder,
              matching: find.text('Hermes Inbox'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: inboxFinder, matching: find.text('New result')),
            findsOneWidget,
          );

          // Secondary tap reports global pointer position.
          final idleCenter = tester.getCenter(idleFinder);
          await tester.tapAt(idleCenter, buttons: kSecondaryMouseButton);
          await tester.pump();
          expect(secondaryTapPos, idleCenter);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'WorkspaceActivityContent desktopSplit header, held refresh, filter, inbox, new chat and secondary tap in ${brightness.name} at $scale',
        (tester) async {
          tester.view.physicalSize = Size(scale == 1 ? 380 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          host.inbox = [
            {
              'session_id': 'daily-run',
              'job_id': 'daily',
              'job_name': 'Daily report',
              'delivered_at': DateTime.now().millisecondsSinceEpoch / 1000 + 1,
              'preview': 'Two reports are ready to review.',
              'unread': true,
              'running': false,
            },
          ];
          await recents.refresh(force: true);
          final selectedItem = recents.items().firstWhere(
            (item) => item.chat?.key.sessionId == 'needs-input',
          );

          ProfileRecentChat? opened;
          var newChatClicks = 0;
          WorkspaceRecentItem? secondaryItem;
          Offset? secondaryPos;
          final theme = wingTheme(brightness);
          final tokens = theme.extension<WingTokens>()!;

          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: WorkspaceActivityContent(
                recents: recents,
                visible: false,
                desktopSplit: true,
                selectedIdentity: selectedItem.identity,
                onNewChat: () => newChatClicks++,
                onItemSecondaryTap: (item, pos) {
                  secondaryItem = item;
                  secondaryPos = pos;
                },
                onOpen: (chat, _) => opened = chat,
                onOpenGroup: (_) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Slim header renders Recents, reserved loading slot, icon-only Refresh and New chat.
          expect(find.text('Recents'), findsOneWidget);
          expect(find.byType(StudioLoadingSlot), findsOneWidget);
          final refreshBtn = find.byKey(
            const ValueKey('recents-desktop-refresh'),
          );
          final newChatBtn = find.byKey(
            const ValueKey('recents-desktop-new-chat'),
          );
          expect(refreshBtn, findsOneWidget);
          expect(newChatBtn, findsOneWidget);
          expect(
            tester.widget<StudioRefreshMorphButton>(refreshBtn).tooltip,
            'Refresh recent chats',
          );
          expect(tester.widget<IconButton>(newChatBtn).tooltip, 'New chat');

          // New chat button works.
          await tester.tap(newChatBtn);
          await tester.pump();
          expect(newChatClicks, 1);

          // Selected identity card is highlighted.
          final selectedCard = find.byKey(
            const ValueKey('activity-main-needs-input'),
          );
          expect(
            tester.widget<Material>(selectedCard).color,
            theme.colorScheme.primaryContainer,
          );
          expect(
            (tester.widget<Material>(selectedCard).shape!
                    as RoundedRectangleBorder)
                .side
                .color,
            Color.lerp(tokens.border, tokens.accent, 0.55),
          );

          // Held refresh shows immediate Wing loading feedback, disables repeat Refresh,
          // keeps cards usable, and settles on completion.
          host.heldRefresh = Completer<void>();
          host.refreshStarted = Completer<void>();
          addTearDown(() {
            if (host.heldRefresh?.isCompleted == false) {
              host.heldRefresh!.complete();
            }
          });
          await tester.tap(refreshBtn);
          await tester.pump();
          await tester.pump();
          await host.refreshStarted!.future;
          await tester.pump();

          final loadingFinder = find.descendant(
            of: find.byType(StudioLoadingSlot),
            matching: find.byType(StudioLoading),
          );
          expect(
            find.byKey(const ValueKey('studio-refresh-morph-wing')),
            findsNothing,
          );
          expect(loadingFinder, findsOneWidget);
          expect(
            tester.widget<StudioLoading>(loadingFinder).label,
            'Refreshing recent chats',
          );
          expect(
            tester.widget<StudioRefreshMorphButton>(refreshBtn).onPressed,
            isNull,
          );

          // Cards remain visible and tappable during held refresh.
          final inboxCard = find.byKey(
            const ValueKey('activity-main-daily-run'),
          );
          await tester.tap(inboxCard);
          await tester.pump();
          expect(opened?.key.sessionId, 'daily-run');

          // Settling refresh clears Wing loading feedback and re-enables Refresh.
          host.heldRefresh!.complete();
          host.heldRefresh = null;
          await tester.pumpAndSettle();
          expect(loadingFinder, findsNothing);
          expect(
            tester.widget<StudioRefreshMorphButton>(refreshBtn).onPressed,
            isNotNull,
          );

          // Right-click callback reports item and global position.
          final targetPos = tester.getCenter(inboxCard);
          await tester.tapAt(targetPos, buttons: kSecondaryMouseButton);
          await tester.pump();
          expect(secondaryItem?.chat?.key.sessionId, 'daily-run');
          expect(secondaryPos, targetPos);

          // Local text filter matches by title, project, and message preview.
          final filterField = find.byKey(
            const ValueKey('recents-desktop-filter'),
          );
          await tester.enterText(filterField, 'Sync');
          await tester.pumpAndSettle();
          expect(selectedCard, findsOneWidget);
          expect(inboxCard, findsNothing);

          await tester.enterText(filterField, 'Room discussion');
          await tester.pumpAndSettle();
          expect(
            find.byKey(
              const ValueKey('recent-group-activity-filter-test/room-1'),
            ),
            findsOneWidget,
          );
          expect(selectedCard, findsNothing);

          // Unmatched filter shows distinct filtered-empty state with clear action.
          await tester.enterText(filterField, 'zzzz-no-match');
          await tester.pumpAndSettle();
          expect(find.text('No matching recent chats'), findsOneWidget);
          expect(find.text('No recent chats'), findsNothing);
          await tester.tap(
            find.byKey(const ValueKey('recents-desktop-clear-filter-empty')),
          );
          await tester.pumpAndSettle();
          expect(inboxCard, findsOneWidget);

          // Inbox tab filters to Inbox deliveries only.
          await tester.tap(find.byKey(const ValueKey('recents-tab-inbox')));
          await tester.pumpAndSettle();
          expect(inboxCard, findsOneWidget);
          expect(selectedCard, findsNothing);

          await tester.tap(find.byKey(const ValueKey('recents-tab-all')));
          await tester.pumpAndSettle();
          expect(selectedCard, findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  testWidgets(
    'desktopSplit error retry and header refresh morph into StudioLoadingSlot',
    (tester) async {
      host.failed.add('main');
      await controller.refreshRecents();
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: WorkspaceActivityContent(
            recents: recents,
            visible: false,
            desktopSplit: true,
            onOpen: (_, _) {},
            onOpenGroup: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final morphWing = find.byKey(const ValueKey('studio-refresh-morph-wing'));
      final loadingFinder = find.descendant(
        of: find.byType(StudioLoadingSlot),
        matching: find.byType(StudioLoading),
      );

      // Error banner Retry launches morph flight, holds slot, then hands off.
      host.heldRefresh = Completer<void>();
      host.refreshStarted = Completer<void>();
      addTearDown(() {
        if (host.heldRefresh?.isCompleted == false) {
          host.heldRefresh!.complete();
        }
      });
      final retryBtn = find.byTooltip('Retry loading recent chats');
      expect(retryBtn, findsOneWidget);
      await tester.tap(retryBtn);
      await tester.pump();
      expect(morphWing, findsOneWidget);
      expect(loadingFinder, findsNothing);
      await host.refreshStarted!.future;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(morphWing, findsNothing);
      expect(loadingFinder, findsOneWidget);
      host.heldRefresh!.complete();
      host.heldRefresh = null;
      await tester.pumpAndSettle();
      expect(loadingFinder, findsNothing);

      // Desktop header Refresh launches the same morph flight into StudioLoadingSlot.
      host.heldRefresh = Completer<void>();
      host.refreshStarted = Completer<void>();
      final headerRefresh = find.byKey(
        const ValueKey('recents-desktop-refresh'),
      );
      await tester.tap(headerRefresh);
      await tester.pump();
      expect(morphWing, findsOneWidget);
      expect(loadingFinder, findsNothing);
      await host.refreshStarted!.future;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(morphWing, findsNothing);
      expect(loadingFinder, findsOneWidget);
      host.heldRefresh!.complete();
      host.heldRefresh = null;
      await tester.pumpAndSettle();
      expect(loadingFinder, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  group('U25 unified Recents Attention segment', () {
    testWidgets(
      'Attention tab composes waits, unread bot groups, and health alerts with coverage caption',
      (tester) async {
        final extraUnreadGroup = BotGroup(
          scope: controller.current!.scope,
          instance: 'Host',
          id: 'room-extra',
          name: 'Ops triage',
          authorityGatewayId: 'gw-1',
          authorityEpoch: 1,
          observationComplete: true,
          preview: 'Waiting for sign-off',
          lastMessageAt: now,
          members: const [],
        );
        final alertGroup = HealthAlertGroup([
          HealthAlert(
            id: 'alert-disk-1',
            connectionIdentity: 'activity-filter-test',
            connectionLabel: 'Host',
            profileName: 'main',
            scope: HealthAlertScope.host,
            title: 'Disk space low',
            detail: 'Root partition at 94% used.',
            severity: HealthAlertSeverity.critical,
            observedAt: now,
            occurrence: 1,
            destination: 'Health',
          ),
        ]);
        HealthAlertGroup? openedAlert;
        BotGroup? openedGroup;
        ProfileRecentChat? openedChat;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(
              body: WorkspaceActivityContent(
                recents: recents,
                visible: false,
                unreadBotGroups: [extraUnreadGroup],
                healthAlerts: [alertGroup],
                onOpenHealthAlert: (group) => openedAlert = group,
                onOpen: (chat, _) => openedChat = chat,
                onOpenGroup: (group) async => openedGroup = group,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final attentionTab = find.byKey(const ValueKey('recents-tab-attention'));
        expect(attentionTab, findsOneWidget);
        // needs-input + room-1 (unread) + room-extra + alert-disk-1 = 4
        expect(find.text('Attention (4)'), findsOneWidget);

        await tester.tap(attentionTab);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('recents-attention-coverage')),
          findsOneWidget,
        );
        expect(find.textContaining('Observed across 1 profile'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('attention-health-alert-alert-disk-1')),
          findsOneWidget,
        );
        expect(find.text('Disk space low'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('activity-main-needs-input')),
          findsOneWidget,
        );
        // Idle non-waiting chats stay out of Attention.
        expect(
          find.byKey(const ValueKey('activity-main-side-work')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('attention-health-alert-alert-disk-1')),
        );
        await tester.pump();
        expect(openedAlert, alertGroup);

        await tester.tap(find.byKey(const ValueKey('activity-main-needs-input')));
        await tester.pump();
        expect(openedChat?.key.sessionId, 'needs-input');

        final extraGroupCard = find.byKey(
          ValueKey('recent-group-${extraUnreadGroup.key}'),
        );
        await tester.scrollUntilVisible(
          extraGroupCard,
          120,
          scrollable: find.byType(Scrollable),
        );
        await tester.tap(extraGroupCard);
        await tester.pump();
        expect(openedGroup?.id, 'room-extra');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  });
}
