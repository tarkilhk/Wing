import 'package:wing/core/models/transcript_reading.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:wing/core/models/chat_reading.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/chat_reading_source.dart';
import 'package:wing/core/services/completion_diagnostics.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/profile_history_fixture.dart';

void main() {
  group('Saved-history source', () {
    Map<String, dynamic> row(int id) => {
      'id': id,
      'role': 'user',
      'content': 'Message $id',
    };

    test('freezes issued rows and reveals the same immutable window', () async {
      final text = <String, dynamic>{'type': 'text', 'text': 'First message'};
      final content = [text];
      final transportRow = {...row(1), 'content': content};
      final transportRows = [transportRow];
      SavedHistoryWindow? revealed;
      int? revealedRow;
      final source = ChatReadingSource(
        read: (offset, _) async =>
            ProfileHistoryPage('chat', transportRows, offset, 1),
        reveal: (window, rowId) {
          revealed = window;
          revealedRow = rowId;
          return true;
        },
      );
      final page = await source.load();
      final position = page.positionFor(1)!;

      text['text'] = 'Changed in transport';
      content.add({'type': 'text', 'text': 'Late text'});
      transportRow['id'] = 2;
      transportRows.clear();

      expect(page.rows, [
        {
          'id': 1,
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'First message'},
          ],
        },
      ]);
      expect(() => page.rows.clear(), throwsUnsupportedError);
      expect(() => page.rows.single['id'] = 2, throwsUnsupportedError);
      final frozen = page.rows.single['content'] as List;
      expect(() => frozen.clear(), throwsUnsupportedError);
      expect(
        () => (frozen.single as Map)['text'] = 'Changed in reader',
        throwsUnsupportedError,
      );
      expect(page.positionFor(2), isNull);
      expect(source.canShow(position), isTrue);
      expect(source.show(position), isTrue);
      expect(revealed?.sessionId, 'chat');
      expect(revealed?.rows, page.rows);
      expect(revealedRow, 1);
    });

    test('retirement revokes positions and discards a late page', () async {
      final generation = ValueNotifier(0);
      addTearDown(generation.dispose);
      final captured = generation.value;
      final pending = Completer<ProfileHistoryPage>();
      final olderStarted = Completer<void>();
      var reads = 0;
      var otherReads = 0;
      var reveals = 0;
      final source = ChatReadingSource(
        read: (offset, _) async {
          reads++;
          if (offset != 0) {
            olderStarted.complete();
            return pending.future;
          }
          return ProfileHistoryPage('chat', [row(1)], offset, 1);
        },
        changes: generation,
        isCurrent: () => generation.value == captured,
        reveal: (_, _) {
          reveals++;
          return true;
        },
      );
      final other = ChatReadingSource(
        read: (offset, _) async {
          otherReads++;
          return ProfileHistoryPage('chat', [row(1)], offset, 1);
        },
        reveal: (_, _) => true,
      );
      final page = await source.load();
      final position = page.positionFor(1)!;
      final otherPosition = (await other.load()).positionFor(1)!;
      expect(source.canShow(position), isTrue);
      expect(other.canShow(position), isFalse);
      expect(other.show(position), isFalse);
      expect(source.canShow(otherPosition), isFalse);
      expect(source.show(otherPosition), isFalse);
      await expectLater(other.load(page.next!), throwsArgumentError);
      expect(otherReads, 1);

      final older = source.load(page.next!);
      final rejection = expectLater(older, throwsStateError);
      await olderStarted.future;
      expect(reads, 2);
      generation.value++;
      pending.complete(
        ProfileHistoryPage('chat', [row(2)], 1, 1, isComplete: true),
      );
      await rejection;

      expect(source.canShow(position), isFalse);
      expect(source.show(position), isFalse);
      expect(reveals, 0);
      await expectLater(source.load(page.next!), throwsStateError);
      expect(reads, 2);
      expect(other.canShow(otherPosition), isTrue);
    });

    for (final cursor in ['saved-cursor', null]) {
      test(
        'continues by ${cursor == null ? 'offset' : 'cursor'} and stops at an accepted complete page',
        () async {
          CompletionDiagnostics.reset();
          addTearDown(CompletionDiagnostics.reset);
          final reads = <(int, String?)>[];
          final offsets = <int>[];
          final source = ChatReadingSource(
            read: (offset, before) async {
              reads.add((offset, before));
              if (reads.length == 1) {
                return ProfileHistoryPage(
                  'chat',
                  [row(3), row(4)],
                  offset,
                  2,
                  nextCursor: cursor,
                );
              }
              return ProfileHistoryPage(
                'chat',
                [row(1), row(2)],
                offset,
                2,
                isComplete: true,
              );
            },
            reveal: (window, _) {
              offsets.add(window.offset);
              return true;
            },
          );
          final first = await source.load();
          final last = await source.load(first.next!);
          expect(last.next, isNull);
          expect(reads, [(0, null), (cursor == null ? 2 : 0, cursor)]);
          expect(source.show(first.positionFor(3)!), isTrue);
          expect(source.show(last.positionFor(1)!), isTrue);
          expect(offsets, [0, 2]);

          final capture = CompletionDiagnostics.snapshot();
          if (CompletionDiagnostics.enabled) {
            final events = (capture['events']! as List)
                .cast<Map<String, Object?>>()
                .where(
                  (event) =>
                      (event['name'] as String).startsWith('history.source.'),
                );
            expect(events.map((event) => event['name']), [
              'history.source.offset.returned',
              cursor == null
                  ? 'history.source.offset.returned'
                  : 'history.source.cursor.returned',
            ]);
            for (final event in events) {
              expect(
                event.keys,
                unorderedEquals(['name', 'timeUs', 'durationUs']),
              );
              expect(event['timeUs'], isA<int>());
              expect(event['durationUs'], isA<int>());
            }
          } else {
            expect(capture, {'enabled': false});
          }
        },
      );
    }
  });

  late ProfileHistoryFixture host;
  late ProfileWorkspaceController controller;
  late AppPreferences appPreferences;
  late ProfileChat chat;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    host = ProfileHistoryFixture();
    final preferences = await SharedPreferences.getInstance();
    appPreferences = AppPreferences(preferences);
    addTearDown(appPreferences.dispose);
    controller = ProfileWorkspaceController(
      access: ConnectionAccess(
        connection: SavedConnection(
          id: 'host',
          label: 'Test',
          host: 'localhost',
          port: 1,
          apiKey: '',
        ),
        dashboardOAuth: null,
      ),
      connectionIdentity: 'test',
      preferences: preferences,
      appPreferences: appPreferences,
      gatewayFactory: host.gateway,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.openSession(
      ProfileSessionKey(controller.current!.scope, 'chat-0'),
    );
    chat = controller.current!.chat!;
    host.reads.clear();
  });

  test(
    'saved pages use the resolved chat identity and current profile',
    () async {
      chat.reading.installSnapshot(
        TranscriptReadingSnapshot(
          messages: chat.reading.messages,
          historySessionId: 'canonical-chat',
        ),
      );
      final page = await controller.savedHistoryPage(chat);
      expect(page.sessionId, 'canonical-chat');
      expect(page.rows, hasLength(500));
      expect(host.reads.single.$1, 'sessions/canonical-chat/messages');
      expect(host.reads.single.$2, {
        'profile': 'personal',
        'limit': '500',
        'offset': '0',
        'order': 'latest',
        'include_compacted': 'true',
        'inline_images': 'true',
      });
    },
  );

  test('a saved page cannot cross into a different chat', () async {
    host.historySessionIdOverride = 'different';
    await expectLater(controller.savedHistoryPage(chat), throwsFormatException);
  });

  test('Find refuses a held page after another chat becomes current', () async {
    final sourceSession = chat.reading.historySessionId ?? chat.key.sessionId;
    final gate = Completer<void>();
    host.historyDelays[(sourceSession, 0)] = gate;
    final reading = controller.openReadingSession(chat);
    addTearDown(reading.dispose);
    final loading = reading.start();
    await Future<void>.delayed(Duration.zero);
    expect(
      host.reads.where((read) => read.$1 == 'sessions/$sourceSession/messages'),
      hasLength(1),
    );
    expect(reading.observation.loading, isTrue);
    expect(gate.isCompleted, isFalse);
    final replacement = await controller.openSession(
      ProfileSessionKey(chat.key.workspace, 'chat-1'),
    );
    expect(replacement, isNotNull);
    expect(controller.current!.chat, same(replacement));
    expect(replacement, isNot(same(chat)));
    gate.complete();
    await loading;
    reading.search('message');
    expect(reading.observation.matches, isEmpty);
    expect(reading.observation.retired, isTrue);
    expect(controller.readingFocus(replacement!), isNull);
    expect(controller.current!.chat, same(replacement));
    expect(host.calls.where((call) => call.$2 == 'prompt.submit'), isEmpty);
  });

  test(
    'Find accepts only issued matches from the captured history revision',
    () async {
      final reading = controller.openReadingSession(chat);
      addTearDown(reading.dispose);
      await reading.start();
      reading.search('message 620');
      final match = reading.observation.matches.single;
      final before = List<Map<String, dynamic>>.of(chat.reading.messages);
      final status = chat.runtime.execution;
      expect(
        reading.select(
          ChatReadingMatch(
            text: match.text,
            role: match.role,
            canSelect: match.canSelect,
          ),
        ),
        isFalse,
      );
      expect(controller.readingFocus(chat), isNull);
      expect(reading.select(match), isTrue);
      expect(controller.readingFocus(chat)!.rowId, 620);
      expect(controller.readingFocus(chat)!.offset, 0);
      final oldFocus = controller.readingFocus(chat)!;
      final newer = controller.openReadingSession(chat);
      addTearDown(newer.dispose);
      await newer.start();
      newer.search('message 620');
      final newerMatch = newer.observation.matches.single;
      expect(newer.select(newerMatch), isTrue);
      final newerFocus = controller.readingFocus(chat)!;
      expect(newerFocus, isNot(same(oldFocus)));
      controller.releaseReadingFocus(oldFocus);
      expect(controller.readingFocus(chat), same(newerFocus));
      expect(chat.reading.messages, before);
      expect(chat.runtime.execution, status);
      expect(() => reading.observation.matches.clear(), throwsUnsupportedError);
      await controller.refreshHistory(chat);
      expect(newer.select(newerMatch), isFalse);
      expect(controller.readingFocus(chat), isNull);
      expect(host.calls.where((call) => call.$2 == 'prompt.submit'), isEmpty);
      reading.dispose();
      expect(reading.select(match), isFalse);
    },
  );

  test(
    'Find replaces its one nearby window when another chat is selected',
    () async {
      final first = chat;
      final readingA = controller.openReadingSession(first);
      addTearDown(readingA.dispose);
      await readingA.start();
      readingA.search('message 620');
      expect(readingA.select(readingA.observation.matches.single), isTrue);
      final focusA = controller.readingFocus(first)!;
      expect(focusA.rowId, 620);

      final second = await controller.openSession(
        ProfileSessionKey(first.key.workspace, 'chat-1'),
      );
      expect(second, isNotNull);
      expect(second, isNot(same(first)));
      final readingB = controller.openReadingSession(second!);
      addTearDown(readingB.dispose);
      await readingB.start();
      readingB.search('message 619');
      expect(readingB.select(readingB.observation.matches.single), isTrue);
      final focusB = controller.readingFocus(second)!;
      expect(focusB.rowId, 619);
      expect(controller.nearbyReadingMessages(second), isNotEmpty);
      controller.releaseReadingFocus(focusA);
      expect(controller.readingFocus(second), same(focusB));
      expect(controller.nearbyReadingMessages(second), isNotEmpty);

      final returned = await controller.openSession(first.key);
      expect(returned, same(first));
      expect(controller.current!.chat, same(first));
      expect(controller.readingFocus(first), isNull);
      expect(controller.nearbyReadingMessages(first), isNull);
      expect(host.calls.where((call) => call.$2 == 'prompt.submit'), isEmpty);
    },
  );
}
