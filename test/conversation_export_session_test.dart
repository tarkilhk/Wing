import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/conversation_export.dart';
import 'package:wing/core/services/chat_reading_source.dart';
import 'package:wing/core/services/conversation_export_session.dart';
import 'package:wing/core/services/platform_share.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/remote_files_client.dart';

ProfileHistoryPage _page(
  List<Map<String, dynamic>> rows, {
  int offset = 0,
  int limit = 2,
  bool isComplete = false,
  String? nextCursor,
}) => ProfileHistoryPage(
  'chat-1',
  rows,
  offset,
  limit,
  isComplete: isComplete,
  nextCursor: nextCursor,
);

void main() {
  final fixedNow = DateTime.utc(2026, 10, 18, 9, 30);
  final metadata = ConversationExportMetadata(
    chatTitle: 'Architecture Review',
    profileName: 'work',
    projectLabel: 'Wing',
    exportedAt: fixedNow,
  );

  test('loads all pages chronologically, deduplicates ids, and switches options without network', () async {
    var reads = 0;
    final source = ChatReadingSource(
      read: (offset, cursor) async {
        reads++;
        if (offset == 0) {
          return _page([
            {'id': 2, 'role': 'tool', 'tool_name': 'search_docs', 'summary': '2 hits'},
            {'id': 3, 'role': 'assistant', 'content': 'Latest reply'},
          ], offset: 0, limit: 2);
        }
        return _page([
          {'id': 1, 'role': 'user', 'content': 'First question'},
          {'id': 2, 'role': 'tool', 'tool_name': 'search_docs', 'summary': 'duplicate'},
        ], offset: 2, limit: 2, isComplete: true);
      },
    );

    RemoteFileDownload? shared;
    String? sharedSubject;
    String? sharedMime;
    final session = ConversationExportSession(
      source: source,
      metadata: metadata,
      shareFile: (download, {subject, mimeType}) async {
        shared = download;
        sharedSubject = subject;
        sharedMime = mimeType;
      },
      saveFile: (_) async => true,
      now: () => fixedNow,
    );
    addTearDown(session.dispose);

    await session.start();
    expect(reads, 2);
    expect(session.observation.ready, isTrue);
    expect(session.observation.messageCount, 2);
    expect(session.observation.toolSummaryCount, 0);
    expect(session.observation.truncated, isFalse);
    expect(session.observation.filename, 'architecture-review-20261018.md');

    session.setIncludeToolSummaries(true);
    session.setFormat(ConversationExportFormat.plainText);
    expect(reads, 2);
    expect(session.observation.toolSummaryCount, 1);
    expect(session.observation.filename, 'architecture-review-20261018.txt');

    final outcome = await session.share();
    expect(outcome, ConversationExportOutcome.shared);
    expect(shared, isNotNull);
    expect(shared!.filename, 'architecture-review-20261018.txt');
    expect(sharedSubject, 'Architecture Review');
    expect(sharedMime, 'text/plain');
    final text = utf8.decode(shared!.bytes);
    expect(
      text.indexOf('First question'),
      lessThan(text.indexOf('[Tool] Search docs — 2 hits')),
    );
    expect(
      text.indexOf('[Tool] Search docs — 2 hits'),
      lessThan(text.indexOf('Latest reply')),
    );
  });

  test('marks export truncated when maxPages cap is reached', () async {
    var reads = 0;
    final source = ChatReadingSource(
      read: (offset, cursor) async {
        reads++;
        return _page(
          [
            {'id': 100 - offset, 'role': 'user', 'content': 'Message $offset'},
          ],
          offset: offset,
          limit: 1,
          isComplete: false,
        );
      },
    );

    final session = ConversationExportSession(
      source: source,
      metadata: metadata,
      maxPages: 3,
      shareFile: (_, {subject, mimeType}) async {},
      saveFile: (_) async => true,
    );
    addTearDown(session.dispose);

    await session.start();
    expect(reads, 3);
    expect(session.observation.loadedPages, 3);
    expect(session.observation.truncated, isTrue);
    expect(session.observation.messageCount, 3);
  });

  test('enforces single-flight admission, PlatformShareBusy, and save cancel vs error', () async {
    final source = ChatReadingSource(
      read: (_, _) async => _page(
        [
          {'id': 1, 'role': 'user', 'content': 'Hello'},
        ],
        limit: 10,
        isComplete: true,
      ),
    );

    final shareGate = Completer<void>();
    var shareCalls = 0;
    var saveCalls = 0;
    var nextSaveResult = false;
    var throwOnSave = false;

    final session = ConversationExportSession(
      source: source,
      metadata: metadata,
      shareFile: (_, {subject, mimeType}) {
        shareCalls++;
        if (shareCalls == 1) return shareGate.future;
        return Future<void>.error(const PlatformShareBusy());
      },
      saveFile: (_) async {
        saveCalls++;
        if (throwOnSave) throw StateError('disk full');
        return nextSaveResult;
      },
    );
    addTearDown(session.dispose);

    await session.start();

    final firstShare = session.share();
    expect(session.observation.activeAction, ConversationExportAction.share);
    expect(session.observation.busy, isTrue);

    // Concurrent share and save are rejected while first share is in flight.
    expect(await session.share(), isNull);
    expect(await session.save(), isNull);
    expect(shareCalls, 1);
    expect(saveCalls, 0);

    shareGate.complete();
    expect(await firstShare, ConversationExportOutcome.shared);
    expect(session.observation.activeAction, isNull);

    // PlatformShareBusy reports its exact user-facing message.
    expect(await session.share(), isNull);
    expect(session.observation.actionError, const PlatformShareBusy().message);

    // Cancelled save picker returns cancelled with NO error.
    expect(await session.save(), ConversationExportOutcome.cancelled);
    expect(session.observation.actionError, isNull);

    // Save error surfaces a user-facing error.
    throwOnSave = true;
    expect(await session.save(), isNull);
    expect(session.observation.actionError, isNotNull);

    // Successful save clears error and returns saved.
    throwOnSave = false;
    nextSaveResult = true;
    expect(await session.save(), ConversationExportOutcome.saved);
    expect(session.observation.actionError, isNull);
  });

  test('enforces byte-cap guard before invoking share or save', () async {
    final source = ChatReadingSource(
      read: (_, _) async => _page(
        [
          {'id': 1, 'role': 'user', 'content': 'A' * 400},
        ],
        limit: 10,
        isComplete: true,
      ),
    );
    var deliveries = 0;
    final session = ConversationExportSession(
      source: source,
      metadata: metadata,
      maxBytes: 128,
      shareFile: (_, {subject, mimeType}) async => deliveries++,
      saveFile: (_) async {
        deliveries++;
        return true;
      },
    );
    addTearDown(session.dispose);

    await session.start();
    expect(session.observation.exceedsByteLimit, isTrue);
    expect(session.observation.canExport, isFalse);
    expect(await session.share(), isNull);
    expect(await session.save(), isNull);
    expect(deliveries, 0);
    expect(session.observation.actionError, contains('128 B'));
  });

  test('handles load error, retry, source retirement, and re-entrant dispose safely', () async {
    final changes = ChangeNotifier();
    addTearDown(changes.dispose);
    var current = true;
    var attempts = 0;
    final source = ChatReadingSource(
      read: (_, _) async {
        attempts++;
        if (attempts == 1) throw StateError('offline');
        return _page(
          [
            {'id': 1, 'role': 'user', 'content': 'Recovered'},
          ],
          limit: 10,
          isComplete: true,
        );
      },
      isCurrent: () => current,
      changes: changes,
    );

    var deliveries = 0;
    final session = ConversationExportSession(
      source: source,
      metadata: metadata,
      shareFile: (_, {subject, mimeType}) async => deliveries++,
      saveFile: (_) async {
        deliveries++;
        return true;
      },
    );

    await session.start();
    expect(session.observation.loadError, isNotNull);
    expect(session.observation.canRetry, isTrue);

    await session.retry();
    expect(session.observation.loadError, isNull);
    expect(session.observation.ready, isTrue);

    // Retire source via ChangeNotifier; actions must no longer deliver.
    current = false;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    changes.notifyListeners();
    expect(session.observation.retired, isTrue);
    expect(session.observation.canExport, isFalse);
    expect(await session.share(), isNull);
    expect(deliveries, 0);

    // Verify _notificationDepth-safe dispose inside a listener.
    final source2 = ChatReadingSource(
      read: (_, _) async => _page(
        [
          {'id': 1, 'role': 'user', 'content': 'Hi'},
        ],
        limit: 10,
        isComplete: true,
      ),
    );
    final session2 = ConversationExportSession(
      source: source2,
      metadata: metadata,
      shareFile: (_, {subject, mimeType}) async {},
      saveFile: (_) async => true,
    );
    await session2.start();
    session2.addListener(() {
      session2.dispose();
    });
    expect(
      () => session2.setFormat(ConversationExportFormat.plainText),
      returnsNormally,
    );
    session.dispose();
  });
}
