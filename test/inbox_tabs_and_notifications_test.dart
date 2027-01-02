import 'dart:convert';

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/chat_notification_content.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/notification_focus.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/screens/workspace_overview_content.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/bots_repository.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/chat_notification_coordinator.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/services/turn_notification_service.dart';
import 'package:wing/core/services/workspace_recents_session.dart';
import 'package:wing/core/theme/wing_theme.dart';

class _RecordingSink extends TurnNotificationSink {
  final List<TurnNotification> shown = [];
  final List<int> cancelled = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<bool?> requestPermission() async => true;

  @override
  Future<bool?> notificationsEnabled() async => true;

  @override
  Future<void> show(TurnNotification notification) async {
    shown.add(notification);
  }

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
  }
}

void main() {
  test('NotificationFocus inbox round-trips cleanly', () {
    const focus = NotificationFocus('inbox', 'run-42');
    final decoded = NotificationFocus.fromJson(focus.toJson());
    expect(decoded, focus);
    expect(decoded.identity, 'inbox:run-42');
  });

  test(
    'ChatNotificationCoordinator gates Inbox notifications independently of completed notifications',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(prefs);
      final sink = _RecordingSink();
      final coordinator = ChatNotificationCoordinator(
        prefs,
        sink,
        appPreferences: appPreferences,
      );

      final chat = jsonEncode(
        ProfileSessionKey(
          WorkspaceScope(
            connectionId: 'conn-1',
            connectionIdentity: 'id-1',
            profileName: 'default',
          ),
          'inbox-run-1',
        ).toJson(),
      );

      // Disable completed chat alerts, keep inbox alerts enabled.
      await appPreferences.setCompletedNotifications(false);
      await coordinator.refreshPreferences();
      await coordinator.result(
        chat: chat,
        title: 'Morning briefing',
        scope: 'claw · default',
        content: ChatNotificationContent.inboxResult('2 new updates ready.'),
        focus: const NotificationFocus('inbox', 'inbox-run-1'),
      );
      expect(sink.shown, hasLength(1));
      expect(sink.shown.single.title, 'Morning briefing');
      expect(sink.shown.single.body, contains('2 new updates ready.'));

      // Disabling inboxNotifications withdraws the notification.
      await appPreferences.setInboxNotifications(false);
      await coordinator.refreshPreferences();
      expect(sink.cancelled, isNotEmpty);

      // Re-enabling inboxNotifications allows new Inbox deliveries.
      await appPreferences.setInboxNotifications(true);
      await coordinator.refreshPreferences();
      await coordinator.result(
        chat: chat,
        title: 'Evening briefing',
        scope: 'claw · default',
        content: ChatNotificationContent.inboxResult('Evening summary ready.'),
        focus: const NotificationFocus('inbox', 'inbox-run-2'),
      );
      expect(sink.shown, hasLength(2));
      expect(sink.shown.last.title, 'Evening briefing');
      appPreferences.dispose();
    },
  );

  testWidgets(
    'WorkspaceActivityContent Recents | Inbox tabs filter Inbox deliveries and notify on new finished Inbox runs',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(prefs);
      final nowSec = DateTime.now().millisecondsSinceEpoch / 1000;
      final inboxList = <Map<String, dynamic>>[
        {
          'session_id': 'inbox-unread',
          'job_name': 'Daily flat search',
          'delivered_at': nowSec - 60,
          'preview': '2 new flats found.',
          'unread': true,
          'running': false,
        },
        {
          'session_id': 'inbox-old-read',
          'job_name': 'Weekly summary',
          'delivered_at': nowSec - 86400 * 3,
          'preview': 'Older read summary.',
          'unread': false,
          'running': false,
        },
      ];
      final notifications = <ProfileNotification>[];

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: SavedConnection(
            id: 'conn-1',
            label: 'claw',
            host: 'localhost',
            port: 9120,
            apiKey: '',
          ),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'inbox-tabs-test',
        preferences: prefs,
        appPreferences: appPreferences,
        onAttention: (notice) async => notifications.add(notice),
        gatewayFactory: (scope) => ProfileGateway(
          scope: scope,
          discover: () async => ProfileDiscovery(
            profiles: const [HermesProfile(name: 'default', isDefault: true)],
            currentName: 'default',
            activeName: 'default',
          ),
          connect: () async {},
          get: (path, query) async {
            if (path == 'sessions') {
              return {
                'sessions': [
                  {
                    'id': 'chat-1',
                    'title': 'Normal chat',
                    'profile': 'default',
                    'source': 'mobile',
                    'last_active': nowSec - 120,
                    'unread': true,
                  },
                ],
                'offset': int.parse(query['offset'] ?? '0'),
                'limit': int.parse(query['limit'] ?? '20'),
                'total': 1,
              };
            }
            if (path == 'sessions/chat-1') {
              return {
                'id': 'chat-1',
                'title': 'Normal chat',
                'profile': 'default',
                'source': 'mobile',
              };
            }
            return {
              'session_id': 'chat-1',
              'messages': [
                {
                  'id': 1,
                  'role': 'assistant',
                  'content': 'Hello there',
                  'timestamp': nowSec - 120,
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
          },
          rpc: (method, params) async {
            if (method == 'inbox.list') {
              return {
                'items': inboxList,
                'unread_count':
                    inboxList.where((row) => row['unread'] == true).length,
              };
            }
            if (method == 'session.active_list' ||
                method == 'subagent.roster') {
              return {'sessions': const <Object>[]};
            }
            if (method == 'projects.tree') {
              return {'projects': const <Object>[]};
            }
            return {};
          },
        ),
      );
      await controller.initialize();
      await controller.refreshRecents();

      // First read seeds quiet baseline; must NOT emit notifications.
      expect(notifications, isEmpty);

      // Adding a newly finished unread Inbox item triggers an Inbox notification.
      inboxList.insert(0, {
        'session_id': 'inbox-fresh',
        'job_name': 'Morning portfolio',
        'delivered_at': nowSec - 5,
        'preview': 'Markets opened flat.',
        'unread': true,
        'running': false,
      });
      await controller.refreshRecents();
      expect(notifications, hasLength(1));
      expect(notifications.single.title, 'Morning portfolio');
      expect(
        notifications.single.content.category,
        ChatNotificationCategory.inbox,
      );
      expect(
        notifications.single.focus,
        const NotificationFocus('inbox', 'inbox-fresh'),
      );

      final bots = BotsSession((_) async => const <BotsRepository>[]);
      await bots.refresh();
      final recents = WorkspaceRecentsSession(
        controller,
        bots,
        foreground: true,
      );

      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var openedRoutines = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: Scaffold(
            body: WorkspaceActivityContent(
              recents: recents,
              visible: true,
              onOpen: (_, _) {},
              onOpenGroup: (_) async {},
              onOpenRoutines: () => openedRoutines = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default tab ('All recent') shows normal chat + unread inbox items, hides >24h read inbox.
      expect(find.byKey(const ValueKey('recents-tab-all')), findsOneWidget);
      expect(find.byKey(const ValueKey('recents-tab-inbox')), findsOneWidget);
      expect(find.text('Inbox (2)'), findsOneWidget);
      expect(find.text('Normal chat'), findsOneWidget);
      expect(find.text('Daily flat search'), findsOneWidget);
      expect(find.text('Weekly summary'), findsNothing);

      // Switching to Inbox tab shows ALL Inbox items (including >24h read) and hides normal chat.
      await tester.tap(find.byKey(const ValueKey('recents-tab-inbox')));
      await tester.pumpAndSettle();
      expect(find.text('Normal chat'), findsNothing);
      expect(find.text('Daily flat search'), findsOneWidget);
      expect(find.text('Weekly summary'), findsOneWidget);

      // Clearing Inbox shows empty state with icon-only Open routines action.
      inboxList.clear();
      await controller.refreshRecents();
      await tester.pumpAndSettle();
      expect(find.text('No routine results yet'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('inbox-open-routines')));
      expect(openedRoutines, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      recents.dispose();
      bots.dispose();
      controller.dispose();
      appPreferences.dispose();
    },
  );

  testWidgets(
    'Inbox tab renders Failed badge, folds repeated job_id runs, filters Unread, marks all read, and gates Archive + Undo on archive:true',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(prefs);
      final nowSec = DateTime.now().millisecondsSinceEpoch / 1000;
      var supportsArchive = true;
      final archivedWrites = <(String, bool)>[];
      final markedRead = <String>[];
      final inboxList = <Map<String, dynamic>>[
        {
          'session_id': 'run-a3',
          'job_id': 'job-a',
          'job_name': 'Hourly health',
          'delivered_at': nowSec - 60,
          'preview': 'Latest check failed on disk.',
          'unread': true,
          'running': false,
          'failed': true,
        },
        {
          'session_id': 'run-a2',
          'job_id': 'job-a',
          'job_name': 'Hourly health',
          'delivered_at': nowSec - 3660,
          'preview': 'Previous run failed too.',
          'unread': true,
          'running': false,
          'failed': true,
        },
        {
          'session_id': 'run-a1',
          'job_id': 'job-a',
          'job_name': 'Hourly health',
          'delivered_at': nowSec - 7260,
          'preview': 'Earlier healthy run.',
          'unread': false,
          'running': false,
          'failed': false,
        },
        {
          'session_id': 'run-b1',
          'job_id': 'job-b',
          'job_name': 'Weekly digest',
          'delivered_at': nowSec - 180,
          'preview': 'All systems nominal.',
          'unread': false,
          'running': false,
          'failed': false,
        },
      ];

      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: SavedConnection(
            id: 'conn-inbox',
            label: 'Home',
            host: 'localhost',
            port: 9119,
            apiKey: 'secret',
          ),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'inbox-features-test',
        preferences: prefs,
        appPreferences: appPreferences,
        gatewayFactory: (scope) => ProfileGateway(
          scope: scope,
          discover: () async => ProfileDiscovery(
            profiles: const [HermesProfile(name: 'default', isDefault: true)],
            currentName: 'default',
            activeName: 'default',
          ),
          connect: () async {},
          get: (path, query) async {
            if (path.endsWith('/mutation-snapshot')) {
              final id = path.split('/')[1];
              return {
                'session_id': id,
                'exists': true,
                'runtime_revision': 1,
                'runtime_generation': 0,
              };
            }
            return {
              'sessions': const <Object>[],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '20'),
              'total': 0,
            };
          },
          ownedPatch: (path, body, canDispatch, onDispatched) async {
            onDispatched();
            final id = path.split('/').last;
            final archived = body['archived'] == true;
            archivedWrites.add((id, archived));
            return {'ok': true, 'session_id': id, 'archived': archived};
          },
          rpc: (method, params) async {
            if (method == 'session.resume') {
              return {
                'session_id': params['session_id'],
                'revision': 1,
                'execution_generation': 0,
                'authority_epoch': 1,
                'replay_epoch': 'ep-1',
                'last_sequence': 0,
                'subscription_id': 'sub-1',
                'pending': const <Object>[],
              };
            }
            if (method == 'inbox.list') {
              return {
                'items': inboxList,
                'unread_count':
                    inboxList.where((row) => row['unread'] == true).length,
                if (supportsArchive) 'archive': true,
              };
            }
            if (method == 'inbox.read') {
              final id = params['session_id'] as String;
              markedRead.add(id);
              for (final row in inboxList) {
                if (row['session_id'] == id) row['unread'] = false;
              }
              return {'session_id': id, 'unread': false};
            }
            if (method == 'session.active_list' ||
                method == 'subagent.roster') {
              return {'sessions': const <Object>[]};
            }
            if (method == 'projects.tree') {
              return {'projects': const <Object>[]};
            }
            return {};
          },
        ),
      );
      await controller.initialize();
      await controller.refreshRecents();

      final bots = BotsSession((_) async => const <BotsRepository>[]);
      await bots.refresh();
      final recents = WorkspaceRecentsSession(
        controller,
        bots,
        foreground: true,
      );

      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: Scaffold(
            body: WorkspaceActivityContent(
              recents: recents,
              visible: true,
              onOpen: (_, _) {},
              onOpenGroup: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Inbox tab.
      await tester.tap(find.byKey(const ValueKey('recents-tab-inbox')));
      await tester.pumpAndSettle();

      // 1) Routine A folds 3 runs to 1 top card + 1 expandable fold row summarizing older unread/failed.
      expect(find.text('Hourly health'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('Weekly digest'), findsOneWidget);
      final foldKey = const ValueKey('inbox-fold-job:conn-inbox:default:job-a');
      expect(find.byKey(foldKey), findsOneWidget);
      expect(find.text('2 older runs · 1 unread · 1 failed'), findsOneWidget);

      // Expand fold to reveal older runs.
      await tester.tap(find.byKey(foldKey));
      await tester.pumpAndSettle();
      expect(find.text('Previous run failed too.'), findsOneWidget);
      expect(find.text('Earlier healthy run.'), findsOneWidget);

      // Collapse fold again.
      await tester.tap(find.byKey(foldKey));
      await tester.pumpAndSettle();
      expect(find.text('Earlier healthy run.'), findsNothing);

      // 2) Unread filter hides read routine B.
      await tester.tap(find.byKey(const ValueKey('recents-inbox-filter-unread')));
      await tester.pumpAndSettle();
      expect(find.text('Hourly health'), findsOneWidget);
      expect(find.text('Weekly digest'), findsNothing);

      // 3) Archive + Undo removes the item and restores it on Undo.
      final archiveBtn = find.byKey(
        const ValueKey('inbox-archive-inbox-features-test/default/run-a3'),
      );
      expect(archiveBtn, findsOneWidget);
      await tester.tap(archiveBtn);
      await tester.pumpAndSettle();
      expect(archivedWrites, [('run-a3', true)]);
      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(archivedWrites, [('run-a3', true), ('run-a3', false)]);

      // 4) Mark all read marks remaining unread items via inbox.read.
      await tester.tap(find.byKey(const ValueKey('inbox-mark-all-read')));
      await tester.pumpAndSettle();
      expect(markedRead, containsAll(['run-a3', 'run-a2']));
      expect(find.text('No unread routine results'), findsOneWidget);

      // 5) When gateway omits archive:true, Archive button stays hidden.
      await tester.tap(find.byKey(const ValueKey('recents-inbox-filter-all')));
      await tester.pumpAndSettle();
      supportsArchive = false;
      await controller.refreshRecents();
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('inbox-archive-inbox-features-test/default/run-b1'),
        ),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      recents.dispose();
      bots.dispose();
      controller.dispose();
      appPreferences.dispose();
    },
  );

  test(
    'stale in-flight inbox.list cannot reinsert an item archived while refresh was pending',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(prefs);
      final nowSec = DateTime.now().millisecondsSinceEpoch / 1000;
      Completer<void>? inboxGate;
      final inboxList = <Map<String, dynamic>>[
        {
          'session_id': 'run-stale-1',
          'job_id': 'job-s',
          'job_name': 'Stale guard',
          'delivered_at': nowSec - 60,
          'preview': 'Finished.',
          'unread': false,
          'running': false,
          'failed': false,
        },
      ];
      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: SavedConnection(
            id: 'conn-stale',
            label: 'Home',
            host: 'localhost',
            port: 9119,
            apiKey: 'secret',
          ),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'inbox-stale-archive-test',
        preferences: prefs,
        appPreferences: appPreferences,
        gatewayFactory: (scope) => ProfileGateway(
          scope: scope,
          discover: () async => ProfileDiscovery(
            profiles: const [HermesProfile(name: 'default', isDefault: true)],
            currentName: 'default',
            activeName: 'default',
          ),
          connect: () async {},
          get: (path, query) async {
            if (path.endsWith('/mutation-snapshot')) {
              return {
                'session_id': path.split('/')[1],
                'exists': true,
                'runtime_revision': 1,
                'runtime_generation': 0,
              };
            }
            return {
              'sessions': const <Object>[],
              'offset': int.parse(query['offset'] ?? '0'),
              'limit': int.parse(query['limit'] ?? '20'),
              'total': 0,
            };
          },
          ownedPatch: (path, body, canDispatch, onDispatched) async {
            onDispatched();
            return {
              'ok': true,
              'session_id': path.split('/').last,
              'archived': body['archived'] == true,
            };
          },
          rpc: (method, params) async {
            if (method == 'inbox.list') {
              if (inboxGate != null) await inboxGate.future;
              return {'items': inboxList, 'unread_count': 0, 'archive': true};
            }
            if (method == 'session.active_list' ||
                method == 'subagent.roster') {
              return {'sessions': const <Object>[]};
            }
            if (method == 'projects.tree') {
              return {'projects': const <Object>[]};
            }
            return {};
          },
        ),
      );
      addTearDown(() {
        controller.dispose();
        appPreferences.dispose();
      });
      await controller.initialize();
      await controller.refreshRecents();
      expect(controller.inboxChats(), hasLength(1));

      // Start an overlapping refresh whose inbox.list still contains run-stale-1,
      // archive run-stale-1 before it returns, and verify the stale response does
      // not reinsert the archived row.
      inboxGate = Completer<void>();
      final overlapping = controller.refreshRecents();
      final key = controller.inboxChats().single.key;
      await controller.archiveInboxItem(key, archived: true);
      expect(controller.inboxChats(), isEmpty);
      inboxGate.complete();
      await overlapping;
      expect(controller.inboxChats(), isEmpty);
    },
  );
}
