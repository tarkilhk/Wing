import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/services/chat_notification_coordinator.dart';
import 'package:wing/core/services/connection_access.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'profile_notification_coverage_test.dart'
    show NotificationCoverageHost, row, waitForReads;
import 'support/recording_turn_notification_sink.dart';

class _ReadingWriteProbe extends InMemorySharedPreferencesStore {
  _ReadingWriteProbe() : super.empty();

  final snapshots = <String>[];

  @override
  Future<bool> setValue(String type, String key, Object value) {
    if (key.contains('workspace_reading_v1_')) snapshots.add(value as String);
    return super.setValue(type, key, value);
  }
}

Future<void> _drainObservations() async {
  for (var i = 0; i < 100; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test(
    'unchanged background work refreshes presence without saving reading history',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = _ReadingWriteProbe();
      SharedPreferencesStorePlatform.instance = store;
      final preferences = await SharedPreferences.getInstance();
      final settings = AppPreferences(preferences);
      addTearDown(settings.dispose);
      final host = NotificationCoverageHost();
      host.profileNames.addAll(['c', 'd', 'e', 'f', 'g']);
      host.history = [
        for (var i = 0; i < 60; i++)
          {
            'id': i,
            'role': i.isEven ? 'user' : 'assistant',
            'content': 'retained history $i ' * 200,
          },
      ];
      final notices = <ProfileNotification>[];
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'background-work-budget',
        preferences: preferences,
        appPreferences: settings,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();
      final loaded = await owner.createChat(canDispatch: () => true);
      owner.setRouteVisibility(owner, false);
      host.active = [row('outside-runtime', 'outside', 'working')];
      host.changed();
      await _drainObservations();
      // Flush legitimate startup/history dirtiness before observing only work.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      host.changed();
      await _drainObservations();
      for (var i = 0;
          i < 40 &&
              (store.snapshots.isEmpty ||
                  !store.snapshots.last.contains('retained history'));
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      // Allow any in-flight startup snapshot write to settle before recording baseline count.
      var stableCount = store.snapshots.length;
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (store.snapshots.length == stableCount) break;
        stableCount = store.snapshots.length;
      }
      expect(store.snapshots.last, contains('retained history'));
      final writes = store.snapshots.length;
      final metadata = host.metadataReads.length;
      final rosters = host.rosterReads.length;
      final active = host.activeReads;
      for (var i = 0; i < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        host.changed();
        await _drainObservations();
      }
      expect(host.activeReads - active, 2);
      expect(
        host.rosterReads.length - rosters,
        14,
        reason: 'Every profile must still discover newly detached work.',
      );
      expect(
        host.metadataReads.length - metadata,
        2,
        reason:
            'Verified unchanged work reads its exact owner, not all profiles.',
      );
      expect(
        store.snapshots.length,
        writes,
        reason: 'Presence updates must not encode and save unchanged history.',
      );
      expect(owner.hasActiveChats, isTrue);
      expect(notices, isEmpty);
      host.history = [
        {'id': 100, 'role': 'assistant', 'content': 'A changed saved answer'},
      ];
      await owner.refreshHistory(loaded);
      await _drainObservations();
      expect(store.snapshots.length, greaterThan(writes));
      expect(store.snapshots.last, contains('A changed saved answer'));
      host.active = [];
      host.changed();
      await _drainObservations();
      expect(owner.hasActiveChats, isFalse);
    },
  );

  test(
    'working owner reuse still revalidates completion and uncertainty',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      final preferences = await SharedPreferences.getInstance();
      final settings = AppPreferences(preferences);
      addTearDown(settings.dispose);
      final notices = <ProfileNotification>[];
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'working-owner-budget',
        preferences: preferences,
        appPreferences: settings,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();
      host.active = [row('outside-runtime', 'outside', 'working')];
      Future<List<({String profile, String session})>> observe() async {
        final before = host.metadataReads.length;
        host.changed();
        await _drainObservations();
        return host.metadataReads.skip(before).toList();
      }

      expect((await observe()).map((r) => r.profile), ['a', 'b']);
      host.saved['a']!.first['title'] = 'Renamed active work';
      expect((await observe()).map((r) => r.profile), ['a']);
      expect(
        owner.notificationMonitoringChats.single.title,
        'Renamed active work',
      );
      host.failedMetadataProfiles.add('a');
      await observe();
      expect(owner.hasActiveChats, isTrue);
      expect(owner.notificationMonitoringChats.single.state, 'reconnecting');
      host.failedMetadataProfiles.clear();
      expect((await observe()).map((r) => r.profile), ['a', 'b']);
      host.active = [row('outside-runtime', 'outside', 'idle')];
      host.saved['b'] = [
        {'id': 'outside', 'profile': 'b', 'title': 'Collision'},
      ];
      expect((await observe()).map((r) => r.profile), ['a', 'b']);
      expect(notices, isEmpty, reason: 'An ambiguous completion cannot alert.');
      expect(owner.hasActiveChats, isTrue);
      host.saved['b'] = [];
      host.history = [
        {'id': 90, 'role': 'assistant', 'content': 'Verified answer'},
      ];
      await observe();
      expect(notices.single.content.preview, 'Verified answer');
      expect(owner.hasActiveChats, isFalse);
    },
  );

  test(
    'initializing unopened chats never starts work monitoring or reply alerts',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      host.saved['a'] = [
        for (var i = 0; i < 12; i++) {'id': 'chat-$i', 'profile': 'a'},
      ];
      final notices = <ProfileNotification>[];
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'initializing-chats',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();
      final loaded = await owner.createChat(canDispatch: () => true);
      final resumeCount = host.resumeCalls.length;
      for (final status in ['starting', 'idle']) {
        final reads = host.activeReads;
        host.active = [
          for (var i = 0; i < 12; i++) row('runtime-$i', 'chat-$i', status),
          row(loaded.runtime.runtimeId, loaded.key.sessionId, status),
        ];
        host.changed();
        await waitForReads(host, reads + 1);
        expect(
          owner.hasActiveChats,
          isFalse,
          reason: 'Agent initialization is not user work',
        );
        expect(owner.notificationMonitoringChats, isEmpty);
        expect(notices, isEmpty);
        expect(
          host.resumeCalls,
          hasLength(resumeCount),
          reason: 'Initializing an idle loaded chat must not attach it as work',
        );
      }
    },
  );

  for (final scenario in ['removed', 'replacement', 'metadata-failure']) {
    test(
      'retired runtime stops monitoring without inventing a reply ($scenario)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final host = NotificationCoverageHost();
        final notices = <ProfileNotification>[];
        final preferences = await SharedPreferences.getInstance();
        final appPreferences = AppPreferences(preferences);
        addTearDown(appPreferences.dispose);
        final owner = ProfileWorkspaceController(
          access: ConnectionAccess(
            connection: identityTestConnection(),
            dashboardOAuth: null,
          ),
          connectionIdentity: 'retired-runtime',
          preferences: preferences,
          appPreferences: appPreferences,
          gatewayFactory: host.gateway,
          onAttention: (notice) async => notices.add(notice),
        );
        addTearDown(owner.dispose);
        await owner.initialize();
        Future<void> observe() async {
          final reads = host.activeReads;
          host.changed();
          await waitForReads(host, reads + 1);
        }

        host.active = [row('old-runtime', 'outside', 'working')];
        await observe();
        expect(owner.hasActiveChats, isTrue);
        owner.networkUnavailable();
        host.active = switch (scenario) {
          'replacement' => [row('new-runtime', 'outside', 'idle')],
          'metadata-failure' => [row('other-runtime', 'loaded', 'working')],
          _ => [],
        };
        if (scenario == 'metadata-failure') {
          host.failedMetadataProfiles.add('b');
        }
        await observe();
        expect(
          owner.hasActiveChats,
          isFalse,
          reason:
              'A successful complete live list no longer contains the watched runtime',
        );
        expect(owner.notificationMonitoringChats, isEmpty);
        expect(
          notices,
          isEmpty,
          reason: 'Runtime retirement does not establish a completed answer',
        );
      },
    );
  }

  for (final scenario in [
    'normal',
    'disconnect',
    'failed-read',
    'network-resume',
  ]) {
    test('unopened working chat recovered answer after $scenario', () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      final notices = <ProfileNotification>[];
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'outage-investigation',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();
      final initialReads = host.activeReads;
      host.active = [row('outside-runtime', 'outside', 'working')];
      host.changed();
      await waitForReads(host, initialReads + 1);
      expect(owner.hasActiveChats, isTrue);
      if (scenario == 'disconnect' || scenario == 'network-resume') {
        owner.networkUnavailable();
        expect(owner.notificationMonitoringChats.toList(), [
          (
            key: ProfileSessionKey(owner.current!.scope, 'outside'),
            payload: jsonEncode(
              ProfileSessionKey(owner.current!.scope, 'outside').toJson(),
            ),
            title: 'Outside task',
            state: 'reconnecting',
          ),
        ]);
        expect(
          owner.hasActiveChats,
          isTrue,
          reason: 'Connectivity loss is not task completion',
        );
      }
      if (scenario == 'failed-read') {
        host.activeFails = true;
        host.changed();
        await waitForReads(host, initialReads + 2);
        expect(owner.hasActiveChats, isTrue);
        host.activeFails = false;
      }
      host.history = [
        {
          'id': 42,
          'role': 'assistant',
          'content':
              'WING-RECOVERY-2332: Reconnected successfully. The latest answer is ready to read.',
        },
      ];
      host.active = [row('outside-runtime', 'outside', 'idle', 2)];
      if (scenario == 'network-resume') {
        await owner.resumeConnection(networkChanged: true);
      } else {
        host.changed();
        await waitForReads(
          host,
          initialReads + (scenario == 'failed-read' ? 3 : 2),
        );
      }
      // Delivery is intentionally retained until the async notification sink
      // acknowledges it, including when public reconnect itself has returned.
      await Future<void>.delayed(Duration.zero);
      expect(
        notices.map((n) => n.content.preview),
        [host.history.single['content']],
        reason:
            'A known working chat must reconcile its actual answer after the outage',
      );
      expect(owner.hasActiveChats, isFalse);
      host.changed();
      await waitForReads(host, host.activeReads + 1);
      expect(notices, hasLength(1), reason: 'Recovery alerts only once');
    });
  }

  for (final uncertain in [
    'unknown',
    'starting',
    'malformed',
    'duplicate-runtime',
    'ambiguous-owner',
    'history-failure',
  ]) {
    test(
      'retains verified work through $uncertain until exact recovery',
      () async {
        SharedPreferences.setMockInitialValues({});
        final host = NotificationCoverageHost();
        final notices = <ProfileNotification>[];
        final preferences = await SharedPreferences.getInstance();
        final appPreferences = AppPreferences(preferences);
        addTearDown(appPreferences.dispose);
        final owner = ProfileWorkspaceController(
          access: ConnectionAccess(
            connection: identityTestConnection(),
            dashboardOAuth: null,
          ),
          connectionIdentity: 'outage-safeguard',
          preferences: preferences,
          appPreferences: appPreferences,
          gatewayFactory: host.gateway,
          onAttention: (notice) async => notices.add(notice),
        );
        addTearDown(owner.dispose);
        await owner.initialize();
        Future<void> observe() async {
          final reads = host.activeReads;
          host.changed();
          await waitForReads(host, reads + 1);
        }

        host.active = [row('outside-runtime', 'outside', 'working')];
        await observe();
        owner.networkUnavailable();
        host.history = [
          {'id': 77, 'role': 'assistant', 'content': 'Recovered exact answer'},
        ];
        host.active = switch (uncertain) {
          'unknown' => [row('outside-runtime', 'outside', 'unknown')],
          'starting' => [row('outside-runtime', 'outside', 'starting')],
          'malformed' => [{}],
          'duplicate-runtime' => [
            row('outside-runtime', 'outside', 'idle'),
            row('outside-runtime', 'loaded', 'idle'),
          ],
          _ => [row('outside-runtime', 'outside', 'idle')],
        };
        if (uncertain == 'ambiguous-owner') {
          host.saved['b'] = [
            {'id': 'outside', 'title': 'Collision', 'profile': 'b'},
          ];
        }
        host.historyFails = uncertain == 'history-failure';
        await observe();
        expect(notices, isEmpty);
        expect(owner.hasActiveChats, isTrue);
        expect(owner.notificationMonitoringChats.toList(), [
          (
            key: ProfileSessionKey(owner.current!.scope, 'outside'),
            payload: jsonEncode(
              ProfileSessionKey(owner.current!.scope, 'outside').toJson(),
            ),
            title: 'Outside task',
            state: 'reconnecting',
          ),
        ]);
        host.saved['b'] = [];
        host.historyFails = false;
        host.active = [row('outside-runtime', 'outside', 'idle')];
        await observe();
        expect(notices.single.content.preview, 'Recovered exact answer');
        expect(notices.single.focus?.messageId, 77);
        expect(owner.hasActiveChats, isFalse);
      },
    );
  }

  test(
    'monitoring outlives delayed answer fetch and notification acknowledgement',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      final notices = <ProfileNotification>[];
      final delivered = Completer<void>();
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'outage-delivery',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        onAttention: (notice) async {
          notices.add(notice);
          await delivered.future;
        },
      );
      addTearDown(owner.dispose);
      await owner.initialize();
      var reads = host.activeReads;
      host.active = [row('outside-runtime', 'outside', 'working')];
      host.changed();
      await waitForReads(host, reads + 1);
      owner.networkUnavailable();
      host.history = [
        {'id': 9, 'role': 'assistant', 'content': 'Ready'},
      ];
      host.historyDelay = Completer<void>();
      host.active = [row('outside-runtime', 'outside', 'idle')];
      reads = host.activeReads;
      host.changed();
      await waitForReads(host, reads + 1);
      expect(owner.hasActiveChats, isTrue);
      expect(notices, isEmpty);
      host.historyDelay!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(notices.single.content.preview, 'Ready');
      expect(
        owner.hasActiveChats,
        isTrue,
        reason: 'Notification is still being posted',
      );
      delivered.complete();
      await Future<void>.delayed(Duration.zero);
      expect(owner.hasActiveChats, isFalse);
    },
  );

  test(
    'cold idle answers stay silent after disconnect and failed discovery',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      final notices = <ProfileNotification>[];
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'cold-idle',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();
      owner.networkUnavailable();
      host.activeFails = true;
      var reads = host.activeReads;
      host.changed();
      await waitForReads(host, reads + 1);
      host.activeFails = false;
      host.active = [row('outside-runtime', 'outside', 'idle')];
      host.history = [
        {'id': 1, 'role': 'assistant', 'content': 'Old answer'},
      ];
      reads = host.activeReads;
      host.changed();
      await waitForReads(host, reads + 1);
      expect(notices, isEmpty);
      expect(owner.hasActiveChats, isFalse);
    },
  );

  test(
    'recovers short independent-client turns between snapshots across profiles',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      host.saved['a'] = [
        {
          'id': 'outside',
          'title': 'Outside task',
          'profile': 'a',
          'message_count': 2,
          'last_active': 1000.0,
        },
      ];
      host.saved['b'] = [];
      final notices = <ProfileNotification>[];
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'delta-short-turn',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();

      // Independent client completes a short turn on profile 'a' between
      // snapshots; runtime is already idle and was never observed working.
      host.saved['a']!.single['message_count'] = 4;
      host.active = [row('outside-runtime', 'outside', 'idle')];
      host.historyBySession[('a', 'outside')] = [
        {'id': 40, 'role': 'user', 'content': 'Quick check'},
        {'id': 41, 'role': 'assistant', 'content': 'Short turn answer'},
      ];
      var reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 1,
        sessionIds: const ['outside'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();

      expect(notices, hasLength(1));
      expect(notices.single.key.workspace.profileName, 'a');
      expect(notices.single.key.sessionId, 'outside');
      expect(notices.single.content.preview, 'Short turn answer');
      expect(notices.single.focus?.kind, 'answer');
      expect(notices.single.focus?.messageId, 41);

      // Duplicate broadcast_id/seq and title rename with unchanged count do not
      // re-read history or alert again.
      final historyCountAfterFirst = host.historyReads.length;
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 1,
        sessionIds: const ['outside'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      host.saved['a']!.single['title'] = 'Renamed outside task';
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 2,
        sessionIds: const ['outside'],
        treeChanged: true,
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, hasLength(1));
      expect(host.historyReads.length, historyCountAfterFirst);

      // Renaming an older chat on unvisited profile 'b' stays silent.
      host.active = [];
      host.saved['b']!.add({
        'id': 'old-b',
        'title': 'Old B renamed',
        'profile': 'b',
        'message_count': 2,
        'started_at': 800.0,
        'last_active': 900.0,
      });
      host.historyBySession[('b', 'old-b')] = [
        {
          'id': 4,
          'role': 'assistant',
          'content': 'Old B reply',
          'timestamp': 900.0,
        },
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'b',
        sequence: 1,
        sessionIds: const ['old-b'],
        treeChanged: true,
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, hasLength(1));

      // Brand-new finalized chat on unvisited profile 'b' arrives on profile
      // 'a's socket with active_list empty.
      host.saved['b']!.add({
        'id': 'quick-b',
        'title': 'Quick B task',
        'profile': 'b',
        'message_count': 2,
        'started_at': 1015.0,
        'last_active': 1020.0,
      });
      host.historyBySession[('b', 'quick-b')] = [
        {'id': 6, 'role': 'user', 'content': 'Ping B', 'timestamp': 1016.0},
        {
          'id': 7,
          'role': 'assistant',
          'content': 'Done on B',
          'timestamp': 1020.0,
        },
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'b',
        sequence: 2,
        sessionIds: const ['quick-b'],
        treeChanged: true,
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();

      expect(notices, hasLength(2));
      expect(notices.last.key.workspace.profileName, 'b');
      expect(notices.last.key.sessionId, 'quick-b');
      expect(notices.last.title, 'Quick B task');
      expect(notices.last.content.preview, 'Done on B');
      expect(notices.last.focus?.identity, 'answer:durable:quick-b:7');
      expect(notices.last.focus?.messageId, 7);
    },
  );

  test(
    'recovers completion when a working runtime finalizes before idle with delta',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      host.saved['a'] = [
        {
          'id': 'outside',
          'title': 'Outside task',
          'profile': 'a',
          'message_count': 2,
        },
      ];
      final notices = <ProfileNotification>[];
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'delta-finalized-working',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();

      // Observe runtime as working first.
      var reads = host.activeReads;
      host.active = [row('outside-runtime', 'outside', 'working')];
      host.changed();
      await waitForReads(host, reads + 1);
      expect(owner.hasActiveChats, isTrue);

      // Runtime finishes and finalizes before idle is ever observed; server
      // emits a matching sessions.changed delta.
      host.active = [];
      host.saved['a']!.single['message_count'] = 4;
      host.historyBySession[('a', 'outside')] = [
        {'id': 54, 'role': 'user', 'content': 'Finish fast'},
        {'id': 55, 'role': 'assistant', 'content': 'Finalized before idle'},
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 1,
        sessionIds: const ['outside'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();

      expect(notices, hasLength(1));
      expect(notices.single.content.preview, 'Finalized before idle');
      expect(notices.single.focus?.messageId, 55);
      expect(owner.hasActiveChats, isFalse);
    },
  );

  test(
    'ignores non-reply mutations, internal/archived sources, and bot exchanges',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      host.saved['a'] = [
        {
          'id': 'outside',
          'title': 'Outside task',
          'profile': 'a',
          'message_count': 2,
        },
      ];
      final notices = <ProfileNotification>[];
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'delta-filters',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();

      // 1) User-only prompt without assistant reply stays silent.
      host.saved['a']!.single['message_count'] = 3;
      host.historyBySession[('a', 'outside')] = [
        {'id': 1, 'role': 'assistant', 'content': 'Earlier reply'},
        {'id': 2, 'role': 'user', 'content': 'New prompt without reply yet'},
      ];
      var reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 1,
        sessionIds: const ['outside'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, isEmpty);

      // 2) Archived, hidden, automated sources, and bot-exchange replies stay silent.
      host.saved['a']!.addAll([
        {
          'id': 'archived-chat',
          'title': 'Archived',
          'profile': 'a',
          'archived': true,
          'message_count': 2,
        },
        {
          'id': 'hidden-chat',
          'title': 'Hidden',
          'profile': 'a',
          'hidden': true,
          'message_count': 2,
        },
        {
          'id': 'cron-chat',
          'title': 'Cron',
          'profile': 'a',
          'source': 'cron',
          'message_count': 2,
        },
        {
          'id': 'subagent-chat',
          'title': 'Worker',
          'profile': 'a',
          'source': 'subagent',
          'message_count': 2,
        },
        {
          'id': 'room-chat',
          'title': 'Room worker',
          'profile': 'a',
          'source': 'bot_room',
          'message_count': 2,
        },
        {
          'id': 'bot-exchange',
          'title': 'Bot exchange',
          'profile': 'a',
          'message_count': 2,
        },
      ]);
      for (final id in [
        'archived-chat',
        'hidden-chat',
        'cron-chat',
        'subagent-chat',
        'room-chat',
      ]) {
        host.historyBySession[('a', id)] = [
          {'id': 10, 'role': 'assistant', 'content': 'Should not alert'},
        ];
      }
      host.historyBySession[('a', 'bot-exchange')] = [
        {
          'id': 11,
          'role': 'user',
          'content': 'Message from Helper (@helper): From peer',
        },
        {'id': 12, 'role': 'assistant', 'content': 'Private exchange reply'},
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 2,
        sessionIds: const [
          'archived-chat',
          'hidden-chat',
          'cron-chat',
          'subagent-chat',
          'room-chat',
          'bot-exchange',
        ],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, isEmpty);

      // 3) Once 'outside' finishes its assistant reply, it alerts cleanly.
      host.saved['a']!.first['message_count'] = 4;
      host.historyBySession[('a', 'outside')] = [
        {'id': 2, 'role': 'user', 'content': 'New prompt without reply yet'},
        {'id': 3, 'role': 'assistant', 'content': 'Now answered'},
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 3,
        sessionIds: const ['outside'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices.map((n) => n.content.preview), ['Now answered']);
    },
  );

  test(
    'preserves safety across unknown states, read failures, full_refresh, disconnects, and overflowed baselines',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      // Create >100 sessions so the initial baseline page is truncated (hasMore).
      host.saved['a'] = [
        for (var i = 0; i < 105; i++)
          {
            'id': 'chat-$i',
            'title': 'Chat $i',
            'profile': 'a',
            'message_count': 2,
            'last_active': (2000 - i).toDouble(),
            'started_at': (1900 - i).toDouble(),
          },
      ];
      final notices = <ProfileNotification>[];
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'delta-safeguards',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        onAttention: (notice) async => notices.add(notice),
      );
      addTearDown(owner.dispose);
      await owner.initialize();

      // 1) Renaming an older session outside the 100-row baseline window stays
      // silent because its latest message timestamp is not newer than cutoff.
      host.saved['a']![104]['title'] = 'Renamed old chat';
      host.historyBySession[('a', 'chat-104')] = [
        {
          'id': 8,
          'role': 'assistant',
          'content': 'Old answer from last month',
          'timestamp': 1896.0,
        },
      ];
      var reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 1,
        sessionIds: const ['chat-104'],
        treeChanged: true,
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, isEmpty);

      // 2) Unknown runtime status in active_list prevents premature delta alert.
      host.saved['a']![0]['message_count'] = 4;
      host.active = [row('r0', 'chat-0', 'unknown')];
      host.historyBySession[('a', 'chat-0')] = [
        {'id': 20, 'role': 'assistant', 'content': 'Unknown state answer'},
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 2,
        sessionIds: const ['chat-0'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, isEmpty);
      host.active = [];

      // 3) Transient history failure does not invent an alert; recovers once
      // history succeeds.
      host.historyFails = true;
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 3,
        sessionIds: const ['chat-0'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, isEmpty);
      host.historyFails = false;
      reads = host.activeReads;
      host.changed();
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices.map((n) => n.content.preview), ['Unknown state answer']);

      // 4) full_refresh clears pending deltas and quietly re-seeds baseline so
      // pre-existing rows do not alert, while a later turn still alerts.
      host.saved['a']![1]['message_count'] = 4;
      host.historyBySession[('a', 'chat-1')] = [
        {
          'id': 30,
          'role': 'assistant',
          'content': 'Changed before full refresh',
        },
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 4,
        sessionIds: const ['chat-1'],
        fullRefresh: true,
        treeChanged: true,
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, hasLength(1));

      // 5) Disconnect clears pending deltas so pre-disconnect failures do not
      // emit false completions after outage.
      host.saved['a']![2]['message_count'] = 4;
      host.historyBySession[('a', 'chat-2')] = [
        {'id': 40, 'role': 'assistant', 'content': 'Before disconnect'},
      ];
      host.historyFails = true;
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 5,
        sessionIds: const ['chat-2'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      owner.networkUnavailable();
      host.historyFails = false;
      reads = host.activeReads;
      host.changed();
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, hasLength(1));

      // 6) Non-existent / cross-profile 404 session ID in delta stays silent.
      reads = host.activeReads;
      host.changedDelta(
        profile: 'b',
        sequence: 1,
        sessionIds: const ['chat-0'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, hasLength(1));

      // 7) A genuinely new reply on an older session outside the 100-row
      // baseline (timestamp > cutoff) alerts cleanly.
      host.saved['a']![103]['message_count'] = 4;
      host.historyBySession[('a', 'chat-103')] = [
        {
          'id': 91,
          'role': 'assistant',
          'content': 'Fresh reply on old chat',
          'timestamp': 2500.0,
        },
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 6,
        sessionIds: const ['chat-103'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices.last.content.preview, 'Fresh reply on old chat');
      expect(notices.last.focus?.messageId, 91);
    },
  );

  test(
    'deduplicates coinciding idle + delta completion and clears cleanly on read',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = NotificationCoverageHost();
      host.saved['a'] = [
        {
          'id': 'outside',
          'title': 'Outside task',
          'profile': 'a',
          'message_count': 2,
        },
      ];
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final sink = RecordingTurnNotificationSink()..permissionResult = true;
      final coordinator = ChatNotificationCoordinator(
        preferences,
        sink,
        appPreferences: appPreferences,
      );
      addTearDown(coordinator.dispose);
      final notices = <ProfileNotification>[];
      final owner = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'delta-dedup-read',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        notificationResultFor: coordinator.focusFor,
        onAttention: (notice) async {
          notices.add(notice);
          await coordinator.result(
            chat: jsonEncode(notice.key.toJson()),
            title: notice.title,
            scope: notice.connectionLabel,
            focus: notice.focus!,
            content: notice.content,
            alert: notice.alert,
          );
        },
      );
      addTearDown(owner.dispose);
      await owner.initialize();

      // Working chat finishes to idle AND delta names the same session in one
      // reconciliation pass: must alert only once.
      var reads = host.activeReads;
      host.active = [row('outside-runtime', 'outside', 'working')];
      host.changed();
      await waitForReads(host, reads + 1);
      host.saved['a']!.single['message_count'] = 4;
      host.active = [row('outside-runtime', 'outside', 'idle')];
      host.historyBySession[('a', 'outside')] = [
        {'id': 61, 'role': 'assistant', 'content': 'Single deduped reply'},
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 1,
        sessionIds: const ['outside'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();

      expect(notices, hasLength(1));
      final chatTarget = jsonEncode(notices.single.key.toJson());
      expect(coordinator.hasNotice(chatTarget), isTrue);

      // Reading the answer settles the notice cleanly; a later delta without a
      // newer assistant message cannot revive it.
      await coordinator.readTarget(
        notices.single.key,
        notices.single.focus!.identity,
      );
      expect(coordinator.hasNotice(chatTarget), isFalse);
      host.saved['a']!.single['message_count'] = 5;
      host.historyBySession[('a', 'outside')] = [
        {'id': 61, 'role': 'assistant', 'content': 'Single deduped reply'},
      ];
      reads = host.activeReads;
      host.changedDelta(
        profile: 'a',
        sequence: 2,
        sessionIds: const ['outside'],
      );
      await waitForReads(host, reads + 1);
      await _drainObservations();
      expect(notices, hasLength(1));
      expect(coordinator.hasNotice(chatTarget), isFalse);
    },
  );
}
