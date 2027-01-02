import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/bot_group_peer.dart';
import 'package:wing/core/models/bots.dart';
import 'package:wing/core/models/chat_reading.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/models/transcript_position.dart';
import 'package:wing/core/models/transcript_presentation.dart';
import 'package:wing/core/models/transcript_reader.dart';
import 'package:wing/core/models/transcript_timeline.dart';
import 'package:wing/core/models/transcript_timeline_rail.dart';
import 'package:wing/core/screens/profile_transcript.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart'
    show DashboardHttpException;
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'package:wing/core/widgets/recent_conversations/conversation_presentation_scope.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/models/hermes_question.dart';

import 'helpers/pump_markdown_widget.dart';
import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'support/composer_fixture.dart';
import 'support/profile_history_fixture.dart';

final class _FakeReader implements TranscriptReader {
  _FakeReader(this.messages);

  @override
  final List<Map<String, dynamic>> messages;

  @override
  Iterable<PositionedHermesQuestion> get requestActivities => const [];

  @override
  String? get historySessionId => 'session-1';

  @override
  bool get hasOlderHistory => false;

  @override
  bool get historyLoading => false;

  @override
  bool get historyAvailable => true;

  @override
  bool get historyPaging => false;

  @override
  String? get historyError => null;

  @override
  bool get historyUnavailable => false;

  TranscriptPosition _position = const TranscriptPosition();

  @override
  TranscriptPosition get readingPosition => _position;

  @override
  String get streaming => '';

  @override
  Object messagePresentationId(Map<String, dynamic> row) =>
      row['id'] ?? identityHashCode(row);

  @override
  void recordReading(TranscriptBookmark? resume, {int? readThrough}) {
    _position = TranscriptPosition(
      resume: resume,
      readThrough: readThrough ?? _position.readThrough,
    );
  }
}

final class _TimelineGatewayFixture extends ProfileHistoryFixture {
  Completer<void>? aroundDelay;
  bool failAround = false;
  bool failTimeline = false;
  Object? timelineError;
  List<Map<String, dynamic>>? customTimelineEntries;
  final _customHistory = <(String, String), List<Map<String, dynamic>>>{};
  int timelineRequests = 0;
  int aroundRequests = 0;

  void setHistory(
    String profile,
    String sessionId,
    List<Map<String, dynamic>> rows,
  ) {
    _customHistory[(profile, sessionId)] = rows;
  }

  @override
  List<Map<String, dynamic>> historyRows(String profile, String id) =>
      _customHistory[(profile, id)] ?? super.historyRows(profile, id);

  @override
  ProfileGateway gateway(WorkspaceScope scope) {
    final base = super.gateway(scope);
    return ProfileGateway(
      scope: scope,
      get: (path, query) async {
        final timelineMatch = RegExp(
          r'^sessions/([^/]+)/timeline$',
        ).firstMatch(path);
        if (timelineMatch != null) {
          timelineRequests++;
          if (timelineError != null) throw timelineError!;
          if (failTimeline) throw StateError('Timeline unavailable');
          final sessionId = Uri.decodeComponent(timelineMatch.group(1)!);
          final after = int.tryParse(query['after_row_id'] ?? '') ?? 0;
          final custom = customTimelineEntries;
          if (custom != null) {
            final filtered = custom
                .where((entry) => (entry['row_id'] as int) > after)
                .toList();
            return {
              'session_id': sessionId,
              'profile': scope.profileName,
              'entries': filtered,
              'pagination': {
                'limit': int.tryParse(query['limit'] ?? '500') ?? 500,
                'after_row_id': after,
                'returned': filtered.length,
                'total': custom.length,
                'has_more': false,
                'next_cursor': null,
              },
            };
          }
          final rows = historyRows(scope.profileName, sessionId);
          final prompts = rows
              .where((row) => row['role'] == 'user' && (row['id'] as int) > after)
              .toList();
          return {
            'session_id': sessionId,
            'profile': scope.profileName,
            'entries': [
              for (final row in prompts)
                {
                  'row_id': row['id'],
                  'preview': row['content'],
                  'timestamp': 1700000000 + (row['id'] as int) * 60,
                },
            ],
            'pagination': {
              'limit': int.tryParse(query['limit'] ?? '500') ?? 500,
              'after_row_id': after,
              'returned': prompts.length,
              'total': prompts.length,
              'has_more': false,
              'next_cursor': null,
            },
          };
        }

        final aroundMatch = RegExp(
          r'^sessions/([^/]+)/messages/around$',
        ).firstMatch(path);
        if (aroundMatch != null) {
          aroundRequests++;
          await aroundDelay?.future;
          if (failAround) throw StateError('Around unavailable');
          final sessionId = Uri.decodeComponent(aroundMatch.group(1)!);
          final rowId = int.parse(query['row_id']!);
          final limit = int.tryParse(query['limit'] ?? '120') ?? 120;
          final rows = historyRows(scope.profileName, sessionId);
          final startIndex = rows.indexWhere((row) => row['id'] == rowId);
          final slice = startIndex < 0
              ? <Map<String, dynamic>>[]
              : rows.skip(startIndex).take(limit).toList();
          return {
            'session_id': sessionId,
            'profile': scope.profileName,
            'messages': slice,
            'pagination': {
              'row_id': rowId,
              'limit': limit,
              'returned': slice.length,
              'order': 'oldest',
              'offset': startIndex < 0 ? 0 : startIndex,
              'total': rows.length,
              'has_older': startIndex > 0,
              'has_newer':
                  startIndex >= 0 && startIndex + slice.length < rows.length,
            },
          };
        }

        return base.read(path, query);
      },
      rpc: base.call,
      discover: base.discover,
    );
  }
}

void main() {
  group('TranscriptTimelineRail domain policy', () {
    test('formatTimelinePreview collapses whitespace and truncates', () {
      expect(formatTimelinePreview('  hello\n\tworld  '), 'hello world');
      final long = 'a' * 140;
      final formatted = formatTimelinePreview(long);
      expect(formatted.length, 120);
      expect(formatted.endsWith('…'), isTrue);
    });

    test('deriveLoadedTimelineEntries filters per scope', () {
      final chatRows = <Map<String, dynamic>>[
        {'id': 1, 'role': 'user', 'content': 'First human prompt'},
        {'id': 2, 'role': 'assistant', 'content': 'First reply'},
        {
          'id': 3,
          'role': 'user',
          'display_kind': 'internal_notification',
          'content': 'Automated update',
        },
        {
          'id': 4,
          'role': 'user',
          'content': '[IMPORTANT: Background process done]',
        },
        {'id': 5, 'role': 'user', 'content': 'Second human prompt'},
        {'id': 6, 'role': 'assistant', 'content': 'Second reply'},
      ];
      final timeline = TranscriptTimeline.project(
        chatRows,
        presentationId: (row) => row['id']!,
      );
      final entries = deriveLoadedTimelineEntries(
        timeline,
        scope: TimelineRailScope.conversation,
      );
      expect(entries.map((e) => e.rowId).toList(), [1, 5]);
      expect(entries.map((e) => e.preview).toList(), [
        'First human prompt',
        'Second human prompt',
      ]);

      final childEntries = deriveLoadedTimelineEntries(
        timeline,
        scope: TimelineRailScope.childRun,
      );
      expect(childEntries.length, greaterThanOrEqualTo(4));
      expect(childEntries.first.sender, 'Task');
      expect(childEntries[1].sender, 'Reply');
    });

    test('deriveLoadedTimelineEntries handles group discussions', () {
      final now = DateTime.utc(2026, 12, 10, 12, 0);
      final group = BotGroup(
        scope: WorkspaceScope(
          connectionId: 'c1',
          connectionIdentity: 'id-1',
          profileName: 'default',
        ),
        instance: 'Test',
        id: 'g1',
        name: 'Review',
        authorityGatewayId: 'gw-1',
        authorityEpoch: 1,
        observationComplete: true,
        members: const [
          BotGroupMember(
            id: 'm1',
            name: 'Atlas',
            handle: '@atlas',
            profile: 'atlas',
            target: BotGroupTarget.local('atlas'),
          ),
        ],
      );
      final events = [
        BotGroupEvent(
          eventId: 'e1',
          kind: 'message.user',
          sequence: 1,
          actor: 'user',
          actorId: 'u1',
          actorName: 'You',
          timestamp: now,
          text: 'Check status',
        ),
        BotGroupEvent(
          eventId: 'e2',
          kind: 'message.member',
          sequence: 2,
          actor: 'bot',
          actorId: 'm1',
          actorName: 'Atlas',
          timestamp: now.add(const Duration(seconds: 5)),
          text: 'All green',
        ),
        BotGroupEvent(
          eventId: 'e3',
          kind: 'turn.settled',
          sequence: 3,
          actor: 'bot',
          actorId: 'm2',
          actorName: 'Nova',
          passedMemberId: 'm2',
          timestamp: now.add(const Duration(seconds: 10)),
          text: '',
        ),
      ];
      final rows = [
        for (final event in events)
          {
            'id': event.sequence,
            'role': event.kind == 'message.user' ? 'user' : 'assistant',
            'content': event.text,
            '_event': event,
          },
      ];
      final timeline = TranscriptTimeline.project(
        rows,
        presentationId: (row) => row['id']!,
        messageProjection: (row) => TranscriptMessage.discussion(
          group: group,
          event: row['_event']! as BotGroupEvent,
        ),
      );
      final entries = deriveLoadedTimelineEntries(
        timeline,
        scope: TimelineRailScope.discussion,
      );
      expect(entries.map((e) => e.rowId).toList(), [1, 2]);
      expect(entries.map((e) => e.sender).toList(), ['You', 'Atlas']);
    });

    test('mergeTimelineRailEntries enriches loaded rows and keeps order', () {
      final merged = mergeTimelineRailEntries(
        indexed: const [
          TimelineRailEntry(
            id: 1,
            rowId: 1,
            preview: 'Older prompt',
            archived: true,
          ),
          TimelineRailEntry(
            id: 5,
            rowId: 5,
            preview: 'Loaded prompt',
            archived: true,
          ),
        ],
        loaded: const [
          TimelineRailEntry(
            id: 5,
            rowId: 5,
            presentationId: 'p5',
            preview: 'Loaded prompt',
            archived: false,
          ),
          TimelineRailEntry(
            id: 'local-1',
            presentationId: 'local-1',
            preview: 'Brand new prompt',
            archived: false,
          ),
        ],
      );
      expect(merged.length, 3);
      expect(merged[0].archived, isTrue);
      expect(merged[1].archived, isFalse);
      expect(merged[1].presentationId, 'p5');
      expect(merged[2].id, 'local-1');
    });

    test('timelineRailBarWidth stays uniform at rest and peaks on scrub', () {
      expect(timelineRailBarWidth(3, 3.0, scrubbing: false), 10.0);
      final peak = timelineRailBarWidth(3, 3.0, scrubbing: true);
      final neighbor = timelineRailBarWidth(4, 3.0, scrubbing: true);
      final far = timelineRailBarWidth(10, 3.0, scrubbing: true);
      expect(peak, greaterThan(neighbor));
      expect(neighbor, greaterThan(far));
    });
  });

  group('ProfileGateway stock timeline endpoints', () {
    Future<ProfileDiscovery> emptyDiscover() async => const ProfileDiscovery(
      profiles: [],
      currentName: 'default',
      activeName: 'default',
    );

    test('sessionTimeline and sessionMessagesAround validate wire responses', () async {
      final scope = WorkspaceScope(
        connectionId: 'c1',
        connectionIdentity: 'id-1',
        profileName: 'default',
      );
      final gateway = ProfileGateway(
        scope: scope,
        get: (path, query) async {
          if (path == 'sessions/s1/timeline') {
            return {
              'session_id': 's1',
              'profile': 'default',
              'entries': [
                {'row_id': 1, 'preview': 'First', 'timestamp': 1700000001},
                {'row_id': 3, 'preview': 'Second', 'timestamp': 1700000005},
              ],
              'pagination': {
                'limit': 500,
                'after_row_id': 0,
                'returned': 2,
                'total': 2,
                'has_more': false,
                'next_cursor': null,
              },
            };
          }
          if (path == 'sessions/s1/messages/around') {
            expect(query['row_id'], '1');
            expect(query['tool_preview_chars'], '4096');
            return {
              'session_id': 's1',
              'profile': 'default',
              'messages': [
                {'id': 1, 'role': 'user', 'content': 'First'},
                {'id': 2, 'role': 'assistant', 'content': 'Answer'},
              ],
              'pagination': {
                'row_id': 1,
                'limit': 120,
                'returned': 2,
                'order': 'oldest',
                'offset': 0,
                'total': 10,
                'has_older': false,
                'has_newer': true,
              },
            };
          }
          throw StateError('Unexpected $path');
        },
        rpc: (_, _) async => const {},
        discover: emptyDiscover,
      );

      final index = await gateway.sessionTimeline('s1');
      expect(index.entries.length, 2);
      expect(index.entries.first.rowId, 1);
      expect(index.entries.first.archived, isTrue);

      final around = await gateway.sessionMessagesAround(
        's1',
        rowId: 1,
        toolPreviewChars: 4096,
      );
      expect(around.rows.length, 2);
      expect(around.hasNewer, isTrue);
    });

    test('sessionTimeline rejects mismatched profile', () async {
      final scope = WorkspaceScope(
        connectionId: 'c1',
        connectionIdentity: 'id-1',
        profileName: 'default',
      );
      final gateway = ProfileGateway(
        scope: scope,
        get: (_, _) async => {
          'session_id': 's1',
          'profile': 'other',
          'entries': const <Object>[],
          'pagination': {
            'limit': 500,
            'after_row_id': 0,
            'returned': 0,
            'total': 0,
            'has_more': false,
            'next_cursor': null,
          },
        },
        rpc: (_, _) async => const {},
        discover: emptyDiscover,
      );

      await expectLater(
        gateway.sessionTimeline('s1'),
        throwsFormatException,
      );
    });
  });

  group('ProfileWorkspaceController timeline ownership', () {
    late ProfileWorkspaceController controller;
    late WorkspaceRuntimeFixture runtimes;
    late _TimelineGatewayFixture host;
    late ProfileChat chat;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      runtimes = WorkspaceRuntimeFixture();
      host = _TimelineGatewayFixture()..messageCount = 240;
      final preferences = await SharedPreferences.getInstance();
      controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'timeline-controller-test',
        preferences: preferences,
        appPreferences: AppPreferences(preferences),
        gatewayFactory: host.gateway,
        runtimeFactory: runtimes.create,
      );
      await controller.initialize();
      chat = await openFixtureChat(
        controller: controller,
        key: ProfileSessionKey(controller.current!.scope, 'chat-0'),
        title: 'Long chat',
      );
      await controller.refreshHistory(chat);
    });

    tearDown(() {
      controller.dispose();
    });

    test('loads timeline index for long chat and jumps to archived prompt with held feedback', () async {
      // Trigger lazy timeline index read for a chat with older history.
      expect(chat.reading.hasOlderHistory, isTrue);
      controller.timelineEntriesFor(chat);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final entries = controller.timelineEntriesFor(chat);
      expect(host.timelineRequests, 1);
      expect(entries.length, 120);
      expect(entries.first.rowId, 1);

      // Hold the /messages/around request and verify immediate pending state.
      final hold = Completer<void>();
      host.aroundDelay = hold;
      final jumpFuture = controller.jumpToTimelinePrompt(chat, entries.first);
      expect(controller.timelineJumping(chat), isTrue);
      expect(controller.timelineJumpRowId(chat), 1);

      hold.complete();
      final error = await jumpFuture;
      expect(error, isNull);
      expect(controller.timelineJumping(chat), isFalse);
      final focus = controller.readingFocus(chat);
      expect(focus?.origin, ChatReadingOrigin.timeline);
      expect(focus?.rowId, 1);
      expect(controller.nearbyReadingMessages(chat)?.first['id'], 1);

      // Jumping to a prompt already in the live tail exits archive mode without another HTTP call.
      final aroundBefore = host.aroundRequests;
      final liveEntry = entries.last;
      final liveError = await controller.jumpToTimelinePrompt(chat, liveEntry);
      expect(liveError, isNull);
      expect(host.aroundRequests, aroundBefore);
      expect(controller.readingFocus(chat), isNull);
      expect(chat.reading.readingPosition.resume?.messageId, liveEntry.rowId);
    });

    test('failed archived jump settles busy state and retains current transcript', () async {
      host.failAround = true;
      final error = await controller.jumpToTimelinePrompt(
        chat,
        const TimelineRailEntry(
          id: 1,
          rowId: 1,
          preview: 'Old prompt',
          archived: true,
        ),
      );
      expect(error, isNotNull);
      expect(controller.timelineJumping(chat), isFalse);
      expect(controller.readingFocus(chat), isNull);
    });

    test('switching chat retires an in-flight archived jump', () async {
      final hold = Completer<void>();
      host.aroundDelay = hold;
      final jumpFuture = controller.jumpToTimelinePrompt(
        chat,
        const TimelineRailEntry(
          id: 1,
          rowId: 1,
          preview: 'Old prompt',
          archived: true,
        ),
      );
      expect(controller.timelineJumping(chat), isTrue);

      final second = await openFixtureChat(
        controller: controller,
        key: ProfileSessionKey(controller.current!.scope, 'chat-1'),
        title: 'Second chat',
      );
      hold.complete();
      final error = await jumpFuture;
      expect(error, isNull);
      expect(controller.readingFocus(second), isNull);
      expect(controller.readingFocus(chat), isNull);
    });

    test('fetches timeline for compacted chats and avoids looping on synthetic user rows', () async {
      final compactHost = _TimelineGatewayFixture()..messageCount = 0;
      compactHost.customTimelineEntries = [
        {'row_id': 41000, 'preview': 'Pre-compaction prompt', 'timestamp': 1700000000.0},
        {'row_id': 42993, 'preview': 'Original prompt', 'timestamp': 1700001000.0},
      ];
      final preferences = await SharedPreferences.getInstance();
      final compactController = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'timeline-compact-test',
        preferences: preferences,
        appPreferences: AppPreferences(preferences),
        gatewayFactory: compactHost.gateway,
        runtimeFactory: WorkspaceRuntimeFixture().create,
      );
      addTearDown(compactController.dispose);
      await compactController.initialize();
      final compactChat = await openFixtureChat(
        controller: compactController,
        key: ProfileSessionKey(compactController.current!.scope, 'compact-chat'),
        title: 'Compacted',
      );
      compactHost.setHistory(
        compactController.current!.scope.profileName,
        'compact-chat',
        [
          {'id': 42993, 'role': 'user', 'content': 'Original prompt'},
          {'id': 43114, 'role': 'assistant', 'content': 'Reply'},
          {
            'id': 43193,
            'role': 'user',
            'display_kind': 'async_delegation_complete',
            'content': '[ASYNC DELEGATION COMPLETE]',
          },
          {'id': 43194, 'role': 'assistant', 'content': 'Follow-up'},
        ],
      );
      await compactController.refreshHistory(compactChat);
      expect(compactChat.reading.hasOlderHistory, isFalse);

      compactController.timelineEntriesFor(compactChat);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final entries = compactController.timelineEntriesFor(compactChat);
      expect(compactHost.timelineRequests, 1);
      expect(entries.map((e) => e.rowId).toList(), [41000, 42993]);

      // Calling again with higher synthetic user row (43193 > 42993) must not loop.
      compactController.timelineEntriesFor(compactChat);
      await Future<void>.delayed(Duration.zero);
      expect(compactHost.timelineRequests, 1);
    });

    test('fetches timeline when heavy-tool tail has no user row and retries transient errors only', () async {
      var now = DateTime.utc(2026, 12, 14, 12, 0);
      final toolHost = _TimelineGatewayFixture()..messageCount = 0;
      toolHost.customTimelineEntries = [
        {'row_id': 10, 'preview': 'First prompt', 'timestamp': 1700000000.0},
        {'row_id': 200, 'preview': 'Second prompt', 'timestamp': 1700001000.0},
      ];
      toolHost.failTimeline = true;
      final preferences = await SharedPreferences.getInstance();
      final retryController = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'timeline-retry-test',
        preferences: preferences,
        appPreferences: AppPreferences(preferences),
        gatewayFactory: toolHost.gateway,
        runtimeFactory: WorkspaceRuntimeFixture().create,
        now: () => now,
      );
      addTearDown(retryController.dispose);
      await retryController.initialize();
      final profileName = retryController.current!.scope.profileName;
      toolHost.setHistory(profileName, 'tool-heavy', [
        {'id': 501, 'role': 'assistant', 'content': 'Working...'},
        {'id': 502, 'role': 'tool', 'tool_name': 'terminal', 'content': 'ok'},
        {'id': 503, 'role': 'assistant', 'content': 'Done.'},
      ]);
      final toolChat = await openFixtureChat(
        controller: retryController,
        key: ProfileSessionKey(retryController.current!.scope, 'tool-heavy'),
        title: 'Tool heavy',
      );
      await retryController.refreshHistory(toolChat);

      // First attempt fails transiently.
      retryController.timelineEntriesFor(toolChat);
      await Future<void>.delayed(Duration.zero);
      expect(toolHost.timelineRequests, 1);

      // Immediately calling again respects cooldown.
      toolHost.failTimeline = false;
      retryController.timelineEntriesFor(toolChat);
      await Future<void>.delayed(Duration.zero);
      expect(toolHost.timelineRequests, 1);

      // After cooldown, retry succeeds even with zero user rows in the tail.
      now = now.add(const Duration(seconds: 31));
      retryController.timelineEntriesFor(toolChat);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(toolHost.timelineRequests, 2);
      expect(
        retryController.timelineEntriesFor(toolChat).map((e) => e.rowId).toList(),
        [10, 200],
      );

      // HTTP 404 marks unsupported and does not retry even after cooldown.
      toolHost.setHistory(profileName, 'unsupported-chat', [
        {'id': 1, 'role': 'user', 'content': 'Hi'},
      ]);
      final unsupportedChat = await openFixtureChat(
        controller: retryController,
        key: ProfileSessionKey(retryController.current!.scope, 'unsupported-chat'),
        title: 'Old backend',
      );
      await retryController.refreshHistory(unsupportedChat);
      toolHost.timelineError = const DashboardHttpException(404, 'sessions/unsupported-chat/timeline');
      final before = toolHost.timelineRequests;
      retryController.timelineEntriesFor(unsupportedChat);
      await Future<void>.delayed(Duration.zero);
      expect(toolHost.timelineRequests, before + 1);
      now = now.add(const Duration(minutes: 5));
      retryController.timelineEntriesFor(unsupportedChat);
      await Future<void>.delayed(Duration.zero);
      expect(toolHost.timelineRequests, before + 1);
    });
  });

  group('TranscriptTimelineRail & ProfileTranscript UI', () {
    List<Map<String, dynamic>> sampleRows(int turns) => [
      for (var i = 1; i <= turns; i++) ...[
        {'id': i * 2 - 1, 'role': 'user', 'content': 'Prompt number $i'},
        {
          'id': i * 2,
          'role': 'assistant',
          'content': 'Detailed reply for turn $i.\n\nSecond paragraph $i.',
        },
      ],
    ];

    Widget buildHarness({
      required List<Map<String, dynamic>> rows,
      ThemeData? theme,
      double textScale = 1.0,
      bool disableAnimations = false,
      bool presentationVisible = true,
      bool timelineLoading = false,
      int? timelineBusyRowId,
      int? focusedMessageId,
      bool focusArchiveWindow = false,
      VoidCallback? onBackToLatest,
      List<TimelineRailEntry> timelineIndex = const [],
      Future<void> Function(TimelineRailEntry)? onJumpToTimelineEntry,
      TimelineRailScope scope = TimelineRailScope.conversation,
    }) {
      final reader = _FakeReader(rows);
      final timeline = TranscriptTimeline.project(
        rows,
        presentationId: reader.messagePresentationId,
      );
      return MaterialApp(
        theme: theme ?? wingTheme(Brightness.dark),
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(390, 844),
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: StudioLoadingFrame(
            child: Scaffold(
              appBar: AppBar(title: const Text('Test chat')),
              body: ConversationPresentationScope(
                visible: presentationVisible,
                onRecordingChanged: (_) {},
                child: ProfileTranscript(
                  presentation: TranscriptPresentation.capture(
                    identity: 'chat-ui-test',
                    reader: reader,
                    timeline: timeline,
                    needsInput: false,
                    turnAdmissionBlocked: false,
                  ),
                  onRefreshHistory: () async {},
                  messageBuilder: (entry) => ProfileMessage(
                    message: entry.message,
                  ),
                  tail: const [],
                  timelineScope: scope,
                  timelineIndex: timelineIndex,
                  timelineLoading: timelineLoading,
                  timelineBusyRowId: timelineBusyRowId,
                  focusedMessageId: focusedMessageId,
                  focusLabel: 'Earlier history',
                  focusArchiveWindow: focusArchiveWindow,
                  onBackToLatest: onBackToLatest,
                  onJumpToTimelineEntry: onJumpToTimelineEntry,
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('hides rail for short single-turn chat and passive previews', (tester) async {
      await tester.pumpWidget(buildHarness(rows: sampleRows(1)));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('transcript-timeline-rail')), findsNothing);

      await tester.pumpWidget(
        buildHarness(rows: sampleRows(6), presentationVisible: false),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('transcript-timeline-rail')), findsNothing);
    });

    testWidgets('shows uniform scroll-position tick rail on long single-turn chat without preview card', (tester) async {
      final longBody = List.generate(
        60,
        (i) => 'Paragraph ${i + 1}: Detailed measurement and findings for section ${i + 1}.',
      ).join('\n\n');
      final rows = <Map<String, dynamic>>[
        {'id': 1, 'role': 'user', 'content': 'Single long-reply prompt'},
        {'id': 2, 'role': 'assistant', 'content': longBody},
      ];
      await tester.pumpWidget(buildHarness(rows: rows));
      await tester.settleTranscript();
      await tester.pumpAndSettle();

      final railFinder = find.byKey(const ValueKey('transcript-timeline-rail'));
      expect(railFinder, findsOneWidget);

      AnimatedOpacity opacityWidget() => tester.widget<AnimatedOpacity>(
        find.descendant(of: railFinder, matching: find.byType(AnimatedOpacity)),
      );
      expect(opacityWidget().opacity, closeTo(0.16, 0.01));

      final scroll = tester
          .widget<ScrollView>(find.byKey(const ValueKey('profile-transcript')))
          .controller!;
      expect(scroll.position.maxScrollExtent, greaterThan(100));
      expect(scroll.position.pixels, closeTo(0.0, 1.0));

      // Drag toward the top of the rail -> wakes to 1.0, scrolls toward oldest
      // content, and does NOT show a user-message preview card.
      final rect = tester.getRect(railFinder);
      final gesture = await tester.startGesture(
        Offset(rect.center.dx, rect.bottom - 10),
      );
      await gesture.moveTo(Offset(rect.center.dx, rect.top + 8));
      await tester.pump();

      expect(opacityWidget().opacity, 1.0);
      expect(find.byKey(const ValueKey('timeline-scrub-preview')), findsNothing);
      expect(
        scroll.position.pixels,
        greaterThan(scroll.position.maxScrollExtent * 0.75),
      );

      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pumpAndSettle();
      expect(opacityWidget().opacity, closeTo(0.16, 0.01));

      // Tapping the bottom of the rail returns toward latest content.
      final updatedRect = tester.getRect(railFinder);
      expect(updatedRect.height, closeTo(rect.height, 0.5));
      await tester.tapAt(Offset(updatedRect.center.dx, updatedRect.bottom - 8));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(scroll.position.pixels, lessThan(40.0));
    });

    testWidgets('fades when idle, wakes on drag with preview, and jumps directly', (tester) async {
      await tester.pumpWidget(buildHarness(rows: sampleRows(12)));
      await tester.pumpAndSettle();

      final railFinder = find.byKey(const ValueKey('transcript-timeline-rail'));
      expect(railFinder, findsOneWidget);

      // Quiet faded opacity at rest.
      AnimatedOpacity opacityWidget() => tester.widget<AnimatedOpacity>(
        find.descendant(of: railFinder, matching: find.byType(AnimatedOpacity)),
      );
      expect(opacityWidget().opacity, closeTo(0.16, 0.01));

      // Drag vertically along the rail -> wakes to 1.0 and shows preview card.
      final rect = tester.getRect(railFinder);
      final gesture = await tester.startGesture(
        Offset(rect.center.dx, rect.bottom - 10),
      );
      await gesture.moveTo(Offset(rect.center.dx, rect.top + 10));
      await tester.pump();

      expect(opacityWidget().opacity, 1.0);
      expect(find.byKey(const ValueKey('timeline-scrub-preview')), findsOneWidget);
      expect(find.textContaining('#1 / 12'), findsOneWidget);

      // Releasing jumps directly and hides the scrub preview card.
      await gesture.up();
      await tester.pump();
      expect(find.byKey(const ValueKey('timeline-scrub-preview')), findsNothing);

      // After idle timeout, rail settles back to quiet faded opacity.
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pumpAndSettle();
      expect(opacityWidget().opacity, closeTo(0.16, 0.01));
    });

    testWidgets('short tap jumps directly to archived entry and renders archive window header', (tester) async {
      TimelineRailEntry? jumped;
      await tester.pumpWidget(
        buildHarness(
          rows: sampleRows(4).skip(4).toList(), // only turns 3 and 4 loaded
          timelineIndex: const [
            TimelineRailEntry(
              id: 1,
              rowId: 1,
              preview: 'Archived turn one',
              archived: true,
            ),
            TimelineRailEntry(
              id: 3,
              rowId: 3,
              preview: 'Archived turn two',
              archived: true,
            ),
            TimelineRailEntry(
              id: 5,
              rowId: 5,
              preview: 'Prompt number 3',
              archived: true,
            ),
            TimelineRailEntry(
              id: 7,
              rowId: 7,
              preview: 'Prompt number 4',
              archived: true,
            ),
          ],
          onJumpToTimelineEntry: (entry) async {
            jumped = entry;
          },
        ),
      );
      await tester.pumpAndSettle();

      final railFinder = find.byKey(const ValueKey('transcript-timeline-rail'));
      final rect = tester.getRect(railFinder);
      await tester.tapAt(Offset(rect.center.dx, rect.top + 8));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(jumped?.rowId, 1);

      // Render archived window mode with Earlier history header & Back to latest button.
      var returned = false;
      await tester.pumpWidget(
        buildHarness(
          rows: sampleRows(4),
          focusedMessageId: 1,
          focusArchiveWindow: true,
          timelineLoading: true,
          timelineBusyRowId: 1,
          onBackToLatest: () => returned = true,
        ),
      );
      await tester.pump();
      expect(find.text('Earlier history'), findsOneWidget);
      expect(find.byTooltip('Back to latest'), findsOneWidget);
      expect(railFinder, findsOneWidget);
      await tester.tap(find.byTooltip('Back to latest'));
      expect(returned, isTrue);
    });

    testWidgets('renders cleanly across Light/Dark themes, 200% text, reduced motion, and child runs', (tester) async {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        for (final scale in [1.0, 2.0]) {
          await tester.pumpWidget(
            buildHarness(
              rows: sampleRows(6),
              theme: wingTheme(brightness),
              textScale: scale,
              disableAnimations: scale > 1.0,
              scope: TimelineRailScope.childRun,
            ),
          );
          await tester.pump();
          final railFinder = find.byKey(
            const ValueKey('transcript-timeline-rail'),
          );
          expect(railFinder, findsOneWidget);
          final rect = tester.getRect(railFinder);
          final gesture = await tester.startGesture(rect.center);
          await gesture.moveBy(const Offset(0, -24));
          await tester.pump();
          expect(
            find.byKey(const ValueKey('timeline-scrub-preview')),
            findsOneWidget,
          );
          await gesture.up();
          await tester.pump(const Duration(milliseconds: 1200));
          expect(tester.takeException(), isNull);
        }
      }
    });
  });
}
