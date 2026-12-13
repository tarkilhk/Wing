import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/conversation_export.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/chat_reading_source.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/conversation_export_session.dart';
import 'package:wing/core/services/platform_share.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/remote_files_client.dart';

import 'support/profile_history_fixture.dart';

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
    expect(session.observation.refreshable, isFalse);
    expect(session.observation.canRefresh, isFalse);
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

  test(
    'refreshes a retired session with fresh source and metadata while preserving options',
    () async {
      final changes1 = ChangeNotifier();
      final changes2 = ChangeNotifier();
      addTearDown(changes1.dispose);
      addTearDown(changes2.dispose);
      var current1 = true;
      var current2 = true;
      var canRecapture = true;
      var clock = DateTime.utc(2026, 10, 18, 9, 30);

      final source1 = ChatReadingSource(
        read: (_, _) async => _page(
          [
            {'id': 1, 'role': 'user', 'content': 'Initial prompt'},
          ],
          limit: 10,
          isComplete: true,
        ),
        isCurrent: () => current1,
        changes: changes1,
      );
      final source2 = ChatReadingSource(
        read: (_, _) async => _page(
          [
            {'id': 1, 'role': 'user', 'content': 'Initial prompt'},
            {
              'id': 2,
              'role': 'tool',
              'tool_name': 'search_docs',
              'summary': 'Fresh hit',
            },
            {'id': 3, 'role': 'assistant', 'content': 'New reply'},
          ],
          limit: 10,
          isComplete: true,
        ),
        isCurrent: () => current2,
        changes: changes2,
      );

      RemoteFileDownload? shared;
      final session = ConversationExportSession(
        source: source1,
        metadata: const ConversationExportMetadata(
          chatTitle: 'Original Title',
          profileName: 'work',
          projectLabel: 'Wing',
        ),
        canRecapture: () => canRecapture,
        recapture: () => canRecapture
            ? ConversationExportCapture(
                source: source2,
                metadata: const ConversationExportMetadata(
                  chatTitle: 'Updated Title',
                  profileName: 'work',
                  projectLabel: 'Wing',
                ),
              )
            : null,
        shareFile: (download, {subject, mimeType}) async {
          shared = download;
        },
        saveFile: (_) async => true,
        now: () => clock,
      );
      addTearDown(session.dispose);

      await session.start();
      session.setFormat(ConversationExportFormat.plainText);
      session.setIncludeToolSummaries(true);
      expect(session.observation.chatTitle, 'Original Title');
      expect(session.observation.messageCount, 1);

      // Retire source1: session becomes retired & refreshable, no stale error text.
      current1 = false;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      changes1.notifyListeners();
      expect(session.observation.retired, isTrue);
      expect(session.observation.refreshable, isTrue);
      expect(session.observation.canRefresh, isTrue);
      expect(session.observation.canExport, isFalse);
      expect(session.observation.loadError, isNull);
      expect(session.observation.actionError, isNull);

      clock = DateTime.utc(2026, 10, 19, 10, 0);
      await session.refresh();
      expect(session.observation.retired, isFalse);
      expect(session.observation.ready, isTrue);
      expect(session.observation.chatTitle, 'Updated Title');
      expect(session.observation.options.format, ConversationExportFormat.plainText);
      expect(session.observation.options.includeToolSummaries, isTrue);
      expect(session.observation.messageCount, 2);
      expect(session.observation.toolSummaryCount, 1);
      expect(session.observation.filename, 'updated-title-20261019.txt');

      // Old source notifications must no longer affect the rebound session.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      changes1.notifyListeners();
      expect(session.observation.retired, isFalse);

      expect(await session.share(), ConversationExportOutcome.shared);
      expect(utf8.decode(shared!.bytes), contains('New reply'));
      expect(utf8.decode(shared!.bytes), contains('[Tool] Search docs — Fresh hit'));

      // Retiring source2 when recapture becomes unavailable disables refresh.
      current2 = false;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      changes2.notifyListeners();
      expect(session.observation.retired, isTrue);
      expect(session.observation.refreshable, isTrue);

      canRecapture = false;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      changes2.notifyListeners();
      expect(session.observation.refreshable, isFalse);
      expect(session.observation.canRefresh, isFalse);
    },
  );

  test(
    'retiring mid-load settles loading immediately, ignores late completion, and allows refresh',
    () async {
      final changes = ChangeNotifier();
      addTearDown(changes.dispose);
      var current1 = true;
      final staleGate = Completer<ProfileHistoryPage>();

      final source1 = ChatReadingSource(
        read: (_, _) => staleGate.future,
        isCurrent: () => current1,
        changes: changes,
      );
      final source2 = ChatReadingSource(
        read: (_, _) async => _page(
          [
            {'id': 10, 'role': 'assistant', 'content': 'Fresh history'},
          ],
          limit: 10,
          isComplete: true,
        ),
        changes: changes,
      );

      final session = ConversationExportSession(
        source: source1,
        metadata: metadata,
        recapture: () => ConversationExportCapture(
          source: source2,
          metadata: metadata,
        ),
        shareFile: (_, {subject, mimeType}) async {},
        saveFile: (_) async => true,
      );
      addTearDown(session.dispose);

      final initialLoad = session.start();
      expect(session.observation.loading, isTrue);

      // Chat changes while initial load is still in flight.
      current1 = false;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      changes.notifyListeners();
      expect(session.observation.loading, isFalse);
      expect(session.observation.retired, isTrue);
      expect(session.observation.canRefresh, isTrue);

      // Late completion of abandoned load must be ignored.
      staleGate.complete(
        _page(
          [
            {'id': 1, 'role': 'user', 'content': 'Stale'},
          ],
          limit: 10,
          isComplete: true,
        ),
      );
      await initialLoad;
      expect(session.observation.retired, isTrue);
      expect(session.observation.ready, isFalse);

      await session.refresh();
      expect(session.observation.retired, isFalse);
      expect(session.observation.ready, isTrue);
      expect(session.observation.messageCount, 1);
    },
  );

  test(
    'defers refresh admission while a native save is active until delivery settles',
    () async {
      final changes = ChangeNotifier();
      addTearDown(changes.dispose);
      var current1 = true;
      final saveGate = Completer<bool>();

      final source1 = ChatReadingSource(
        read: (_, _) async => _page(
          [
            {'id': 1, 'role': 'user', 'content': 'Hello'},
          ],
          limit: 10,
          isComplete: true,
        ),
        isCurrent: () => current1,
        changes: changes,
      );
      final source2 = ChatReadingSource(
        read: (_, _) async => _page(
          [
            {'id': 1, 'role': 'user', 'content': 'Hello'},
            {'id': 2, 'role': 'assistant', 'content': 'Updated'},
          ],
          limit: 10,
          isComplete: true,
        ),
        changes: changes,
      );

      final session = ConversationExportSession(
        source: source1,
        metadata: metadata,
        recapture: () => ConversationExportCapture(
          source: source2,
          metadata: metadata,
        ),
        shareFile: (_, {subject, mimeType}) async {},
        saveFile: (_) => saveGate.future,
      );
      addTearDown(session.dispose);

      await session.start();
      final pendingSave = session.save();
      expect(session.observation.busy, isTrue);

      current1 = false;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      changes.notifyListeners();
      expect(session.observation.retired, isTrue);
      expect(session.observation.refreshable, isTrue);
      expect(session.observation.canRefresh, isFalse);

      saveGate.complete(true);
      expect(await pendingSave, isNull);
      expect(session.observation.busy, isFalse);
      expect(session.observation.canRefresh, isTrue);

      await session.refresh();
      expect(session.observation.retired, isFalse);
      expect(session.observation.messageCount, 2);
    },
  );

  test(
    'ProfileWorkspaceController.openExportSession recaptures same-chat updates and refuses refresh after switching chats',
    () async {
      SharedPreferences.setMockInitialValues({});
      final host = ProfileHistoryFixture()..messageCount = 2;
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      final controller = ProfileWorkspaceController(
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
        gatewayFactory: (scope) {
          final gateway = host.gateway(scope);
          return ProfileGateway(
            scope: scope,
            get: gateway.read,
            rpc: gateway.call,
            discover: gateway.discover,
            connect: gateway.connect,
            close: gateway.close,
            disconnect: gateway.disconnect,
          );
        },
      );
      addTearDown(() {
        controller.dispose();
        appPreferences.dispose();
      });

      await controller.initialize();
      await controller.openSession(
        ProfileSessionKey(controller.current!.scope, 'chat-0'),
      );
      final chat = controller.current!.chat!;
      final session = controller.openExportSession(chat);
      addTearDown(session.dispose);

      await session.start();
      expect(session.observation.ready, isTrue);
      expect(session.observation.messageCount, 2);

      // Update saved history on the same chat: export retires as refreshable.
      host.messageCount = 4;
      await controller.refreshHistory(chat);
      expect(session.observation.retired, isTrue);
      expect(session.observation.refreshable, isTrue);
      expect(session.observation.canRefresh, isTrue);

      // Refresh recaptures the updated chat and loads the new messages.
      await session.refresh();
      expect(session.observation.retired, isFalse);
      expect(session.observation.ready, isTrue);
      expect(session.observation.messageCount, 4);

      // Switching to a different chat retires export without admitting refresh.
      await controller.openSession(
        ProfileSessionKey(controller.current!.scope, 'chat-1'),
      );
      expect(session.observation.retired, isTrue);
      expect(session.observation.refreshable, isFalse);
      expect(session.observation.canRefresh, isFalse);
    },
  );
}
