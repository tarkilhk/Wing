import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/library_item.dart';
import 'package:wing/core/screens/pdf_preview_screen.dart';
import 'package:wing/core/screens/workspace_library_screen.dart';
import 'package:wing/core/services/owned_remote_files.dart';
import 'package:wing/core/services/pdf_preview_service.dart';
import 'package:wing/core/services/remote_files_client.dart';
import 'package:wing/core/services/workspace_library_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_image_preview.dart';
import 'package:wing/core/widgets/markdown_code_block.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'support/pull_refresh_helper.dart';

// 1x1 transparent PNG.
final _samplePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _FakeRemoteFilesDataSource implements RemoteFilesDataSource {
  final downloads = <(String, String, String)>[];
  final textReads = <(String, String, String)>[];
  Future<RemoteFileDownload> Function(
    String path,
    String profileName,
    String sessionId,
  )?
  onDownload;
  Future<RemoteTextPreview> Function(
    String path,
    String profileName,
    String sessionId,
  )?
  onReadText;

  @override
  Future<RemoteFileDownload> download(
    String path, {
    required String profileName,
    required String storedSessionId,
  }) async {
    downloads.add((profileName, storedSessionId, path));
    if (onDownload != null) {
      return onDownload!(path, profileName, storedSessionId);
    }
    return RemoteFileDownload(
      filename: path.split('/').last,
      bytes: path.endsWith('.png') ? _samplePng : utf8.encode('sample-bytes'),
    );
  }

  @override
  Future<RemoteTextPreview> readText(
    String path, {
    required String profileName,
    required String storedSessionId,
  }) async {
    textReads.add((profileName, storedSessionId, path));
    if (onReadText != null) {
      return onReadText!(path, profileName, storedSessionId);
    }
    return RemoteTextPreview(
      path: path,
      text: 'Hello from $path',
      language: 'text',
      mimeType: 'text/plain',
      binary: false,
      truncated: false,
    );
  }
}

class _FakeLibrarySource implements WorkspaceLibrarySource {
  _FakeLibrarySource({
    List<LibraryChatSummary> chats = const [],
    Map<(String, String), List<Map<String, dynamic>>> cached = const {},
    this.onFetch,
    _FakeRemoteFilesDataSource? remoteFiles,
  }) : chats = List.of(chats),
       cached = Map.of(cached),
       remoteFiles = remoteFiles ?? _FakeRemoteFilesDataSource();

  List<LibraryChatSummary> chats;
  Map<(String, String), List<Map<String, dynamic>>> cached;
  Future<List<Map<String, dynamic>>> Function(
    String profileName,
    String sessionId,
    int limit,
  )?
  onFetch;
  final _FakeRemoteFilesDataSource remoteFiles;

  final fetchedChats = <(String, String)>[];
  final openedSources = <LibraryItem>[];
  int openedRemoteFileHandles = 0;
  int releasedRemoteFileHandles = 0;

  @override
  Future<void>? refreshObservedChats() => null;

  @override
  List<LibraryChatSummary> observedChats() => List.of(chats);

  @override
  List<Map<String, dynamic>> cachedMessages(
    String profileName,
    String sessionId,
  ) => cached[(profileName, sessionId)] ?? const [];

  @override
  Future<List<Map<String, dynamic>>> fetchRecentMessages(
    String profileName,
    String sessionId, {
    int limit = 100,
  }) async {
    fetchedChats.add((profileName, sessionId));
    if (onFetch != null) {
      return onFetch!(profileName, sessionId, limit);
    }
    return cached[(profileName, sessionId)] ?? const [];
  }

  @override
  OwnedRemoteFiles openRemoteFiles(String profileName, String sessionId) {
    openedRemoteFileHandles++;
    return OwnedRemoteFiles(
      source: remoteFiles,
      profileName: profileName,
      storedSessionId: sessionId,
      release: () => releasedRemoteFileHandles++,
    );
  }

  @override
  Future<void> openSourceMessage(LibraryItem item) async {
    openedSources.add(item);
  }
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 10, 12, 0);

  LibraryChatSummary chat(
    String profile,
    String id,
    String title, {
    required Duration age,
    bool isDefault = false,
  }) => LibraryChatSummary(
    profileName: profile,
    sessionId: id,
    title: title,
    updatedAt: fixedNow.subtract(age),
    isDefaultProfile: isDefault,
  );

  group('WorkspaceLibrarySession', () {
    test('immediately seeds items from cachedMessages using extractChatOutputs', () {
      final source = _FakeLibrarySource(
        chats: [
          chat(
            'default',
            's1',
            'Quarterly Report',
            age: const Duration(minutes: 10),
            isDefault: true,
          ),
          chat('work', 's2', 'Design Review', age: const Duration(hours: 2)),
          chat('work', 's3', 'Uncached Chat', age: const Duration(hours: 4)),
        ],
        cached: {
          ('default', 's1'): [
            {
              'id': 11,
              'role': 'assistant',
              'content':
                  'Ignored code `/api/example.json`\n'
                  'MEDIA:/srv/reports/q4.pdf\n'
                  'See https://docs.example.test/q4',
            },
          ],
          ('work', 's2'): [
            {
              'id': 22,
              'role': 'assistant',
              'content': 'MEDIA:/srv/images/wireframe.png',
            },
          ],
        },
      );

      final session = WorkspaceLibrarySession(source: source);
      addTearDown(session.dispose);

      final obs = session.observation;
      expect(obs.indexedChatCount, 2);
      expect(obs.totalKnownChatCount, 3);
      expect(obs.profileCount, 2);
      expect(obs.counts.all, 3);
      expect(obs.counts.image, 1);
      expect(obs.counts.file, 1);
      expect(obs.counts.link, 1);
      expect(obs.items.map((item) => item.identityKey), [
        ('default', 's1', '/srv/reports/q4.pdf'),
        ('default', 's1', 'https://docs.example.test/q4'),
        ('work', 's2', '/srv/images/wireframe.png'),
      ]);
      expect(obs.items.first.output.sourceRowId, 11);
      expect(obs.profiles.map((p) => (p.profileName, p.isDefaultProfile)), [
        ('default', true),
        ('work', false),
      ]);
    });

    test('caps server scan at maxServerChats and bounds concurrency', () async {
      final chats = [
        for (var i = 0; i < 30; i++)
          chat(
            i.isEven ? 'default' : 'work',
            'session-$i',
            'Chat $i',
            age: Duration(minutes: i),
            isDefault: i.isEven,
          ),
      ];
      var inFlight = 0;
      var maxObservedConcurrency = 0;
      final source = _FakeLibrarySource(
        chats: chats,
        onFetch: (profile, sessionId, limit) async {
          expect(limit, 100);
          inFlight++;
          if (inFlight > maxObservedConcurrency) {
            maxObservedConcurrency = inFlight;
          }
          await Future<void>.delayed(const Duration(milliseconds: 5));
          inFlight--;
          return [
            {
              'id': 1,
              'role': 'assistant',
              'content': 'MEDIA:/srv/out/$sessionId.txt',
            },
          ];
        },
      );

      final session = WorkspaceLibrarySession(
        source: source,
        maxServerChats: 24,
        maxConcurrency: 3,
      );
      addTearDown(session.dispose);

      await session.refresh();

      expect(source.fetchedChats.length, 24);
      expect(maxObservedConcurrency, lessThanOrEqualTo(3));
      expect(maxObservedConcurrency, greaterThanOrEqualTo(2));
      expect(
        source.fetchedChats.map((pair) => pair.$2),
        [for (var i = 0; i < 24; i++) 'session-$i'],
      );
      expect(session.observation.indexedChatCount, 24);
      expect(session.observation.totalKnownChatCount, 30);
      expect(session.observation.items.length, 24);
    });

    test('retires in-flight refresh on dispose and disposes OwnedRemoteFiles', () async {
      final gate = Completer<List<Map<String, dynamic>>>();
      final source = _FakeLibrarySource(
        chats: [
          chat(
            'default',
            's1',
            'Held chat',
            age: const Duration(minutes: 5),
            isDefault: true,
          ),
        ],
        cached: {
          ('default', 's1'): [
            {
              'id': 1,
              'role': 'assistant',
              'content': 'MEDIA:/srv/notes.txt',
            },
          ],
        },
        onFetch: (_, _, _) => gate.future,
      );

      final session = WorkspaceLibrarySession(source: source);
      var notificationsAfterDispose = 0;
      var disposed = false;
      session.addListener(() {
        if (disposed) notificationsAfterDispose++;
      });

      // Open an OwnedRemoteFiles handle through download.
      await session.download(session.observation.items.single);
      expect(source.openedRemoteFileHandles, 1);
      expect(source.releasedRemoteFileHandles, 0);

      final refreshFuture = session.refresh();
      disposed = true;
      session.dispose();
      expect(source.releasedRemoteFileHandles, 1);

      gate.complete([
        {
          'id': 2,
          'role': 'assistant',
          'content': 'MEDIA:/srv/late.txt',
        },
      ]);
      await refreshFuture;

      expect(notificationsAfterDispose, 0);
    });

    test('retires superseded refresh generation when a newer refresh finishes', () async {
      final firstGate = Completer<List<Map<String, dynamic>>>();
      var callCount = 0;
      final source = _FakeLibrarySource(
        chats: [
          chat(
            'default',
            's1',
            'Live chat',
            age: const Duration(minutes: 1),
            isDefault: true,
          ),
        ],
        onFetch: (_, _, _) {
          callCount++;
          if (callCount == 1) return firstGate.future;
          return Future.value([
            {
              'id': 99,
              'role': 'assistant',
              'content': 'MEDIA:/srv/newer.md',
            },
          ]);
        },
      );

      final session = WorkspaceLibrarySession(source: source);
      addTearDown(session.dispose);

      final firstRefresh = session.refresh();
      await session.refresh();

      expect(
        session.observation.items.map((i) => i.output.target),
        ['/srv/newer.md'],
      );

      firstGate.complete([
        {
          'id': 1,
          'role': 'assistant',
          'content': 'MEDIA:/srv/stale.md',
        },
      ]);
      await firstRefresh;

      expect(
        session.observation.items.map((i) => i.output.target),
        ['/srv/newer.md'],
      );
    });

    test('preserves already-indexed items on partial failure and recovers on retry', () async {
      var failSecond = true;
      final source = _FakeLibrarySource(
        chats: [
          chat(
            'default',
            's1',
            'Healthy Chat',
            age: const Duration(minutes: 5),
            isDefault: true,
          ),
          chat('work', 's2', 'Flaky Chat', age: const Duration(minutes: 15)),
        ],
        cached: {
          ('default', 's1'): [
            {
              'id': 5,
              'role': 'assistant',
              'content': 'MEDIA:/srv/existing.pdf',
            },
          ],
        },
        onFetch: (profile, sessionId, _) async {
          if (sessionId == 's2' && failSecond) {
            throw StateError('Temporary server failure');
          }
          if (sessionId == 's1') {
            return [
              {
                'id': 5,
                'role': 'assistant',
                'content': 'MEDIA:/srv/existing.pdf',
              },
            ];
          }
          return [
            {
              'id': 8,
              'role': 'assistant',
              'content': 'MEDIA:/srv/recovered.csv',
            },
          ];
        },
      );

      final session = WorkspaceLibrarySession(source: source);
      addTearDown(session.dispose);

      await session.refresh();
      var obs = session.observation;
      expect(obs.failedChatCount, 1);
      expect(obs.error, isNotNull);
      expect(obs.indexedChatCount, 1);
      expect(obs.totalKnownChatCount, 2);
      expect(obs.items.map((i) => i.output.target), ['/srv/existing.pdf']);

      failSecond = false;
      await session.refresh();
      obs = session.observation;
      expect(obs.failedChatCount, 0);
      expect(obs.error, isNull);
      expect(obs.indexedChatCount, 2);
      expect(obs.items.map((i) => i.output.target), [
        '/srv/existing.pdf',
        '/srv/recovered.csv',
      ]);
    });

    test(
      'loadThumbnail resolves external HTTP(S) image URLs without Hermes downloads, rejects SVG/credentialed URLs, and handles data URIs and server files',
      () async {
        final pngDataUri = 'data:image/png;base64,${base64Encode(_samplePng)}';
        const svgDataUri =
            'data:image/svg+xml;utf8,%3Csvg%20xmlns%3D%22http%3A//www.w3.org/2000/svg%22/%3E';
        final remoteFiles = _FakeRemoteFilesDataSource()
          ..onDownload = (path, profile, sessionId) async {
            if (path == '/srv/huge.png') {
              return RemoteFileDownload(
                filename: 'huge.png',
                bytes: Uint8List(maxFilePreviewBytes + 1),
              );
            }
            return RemoteFileDownload(
              filename: path.split('/').last,
              bytes: _samplePng,
            );
          };
        final source = _FakeLibrarySource(
          chats: [
            chat(
              'butler',
              's-images',
              'Clamp Search',
              age: const Duration(minutes: 5),
            ),
          ],
          cached: {
            ('butler', 's-images'): [
              {
                'id': 1,
                'role': 'assistant',
                'content':
                    '![Clamp](https://ae01.alicdn.com/kf/Sc9f913b683674f7d9d4.jpg)\n'
                    '![Vector](https://cdn.example.test/logo.svg?v=2)\n'
                    '![Creds](https://user:pass@cdn.example.test/secret.jpg)\n'
                    '![Inline]($pngDataUri)\n'
                    '![InlineSvg]($svgDataUri)\n'
                    'MEDIA:/srv/upload_c6j9jleb.jpg\n'
                    'MEDIA:/srv/huge.png',
              },
            ],
          },
          remoteFiles: remoteFiles,
        );

        final session = WorkspaceLibrarySession(source: source);
        addTearDown(session.dispose);

        LibraryItem itemFor(String target) => session.observation.items
            .firstWhere((item) => item.output.target == target);

        final external = await session.loadThumbnail(
          itemFor('https://ae01.alicdn.com/kf/Sc9f913b683674f7d9d4.jpg'),
        );
        expect(external, isNotNull);
        expect(external!.bytes, isNull);
        expect(
          external.uri,
          Uri.parse('https://ae01.alicdn.com/kf/Sc9f913b683674f7d9d4.jpg'),
        );
        expect(remoteFiles.downloads, isEmpty);

        expect(
          await session.loadThumbnail(
            itemFor('https://cdn.example.test/logo.svg?v=2'),
          ),
          isNull,
        );
        expect(
          await session.loadThumbnail(
            itemFor('https://user:pass@cdn.example.test/secret.jpg'),
          ),
          isNull,
        );

        final embedded = await session.loadThumbnail(itemFor(pngDataUri));
        expect(embedded?.bytes, orderedEquals(_samplePng));
        expect(embedded?.uri, isNull);
        expect(await session.loadThumbnail(itemFor(svgDataUri)), isNull);

        final serverFile = await session.loadThumbnail(
          itemFor('/srv/upload_c6j9jleb.jpg'),
        );
        expect(serverFile?.bytes, orderedEquals(_samplePng));
        expect(remoteFiles.downloads, [
          ('butler', 's-images', '/srv/upload_c6j9jleb.jpg'),
        ]);
        // Second call serves from cache without another download.
        final cachedAgain = await session.loadThumbnail(
          itemFor('/srv/upload_c6j9jleb.jpg'),
        );
        expect(cachedAgain?.bytes, orderedEquals(_samplePng));
        expect(remoteFiles.downloads, hasLength(1));

        expect(await session.loadThumbnail(itemFor('/srv/huge.png')), isNull);
      },
    );
  });

  group('WorkspaceLibraryScreen', () {
    testWidgets('renders honest coverage, filters, search, and retry on partial failure', (
      tester,
    ) async {
      var failFlaky = true;
      final cachedMessages = <(String, String), List<Map<String, dynamic>>>{
        ('default', 's1'): [
          {
            'id': 10,
            'role': 'assistant',
            'content':
                'MEDIA:/srv/release-notes.md\n'
                'Read https://status.example.test/release',
          },
        ],
        ('work', 's2'): [
          {
            'id': 20,
            'role': 'assistant',
            'content': 'MEDIA:/srv/mockups/hero.png',
          },
        ],
      };
      final source = _FakeLibrarySource(
        chats: [
          chat(
            'default',
            's1',
            'Release Prep',
            age: const Duration(minutes: 15),
            isDefault: true,
          ),
          chat('work', 's2', 'Design Assets', age: const Duration(hours: 2)),
          chat('work', 's3', 'Older Archive', age: const Duration(days: 2)),
        ],
        cached: cachedMessages,
        onFetch: (profile, sessionId, _) async {
          if (sessionId == 's3' && failFlaky) {
            throw StateError('Connection dropped');
          }
          if (sessionId == 's3') {
            return [
              {
                'id': 30,
                'role': 'assistant',
                'content': 'MEDIA:/srv/archive/budget.csv',
              },
            ];
          }
          return [
            for (final row in cachedMessages[(profile, sessionId)] ?? const [])
              Map<String, dynamic>.from(row),
          ];
        },
      );

      final session = WorkspaceLibrarySession(
        source: source,
        maxServerChats: 3,
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: WorkspaceLibraryScreen(
            session: session,
            now: () => fixedNow,
            autoRefresh: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Honest partial coverage before scan completes.
      expect(
        find.text(
          'Indexed 2 of 3 recent chats across 2 profiles. Older chats are not scanned automatically.',
        ),
        findsOneWidget,
      );
      expect(find.text('All (3)'), findsOneWidget);
      expect(find.text('Images (1)'), findsOneWidget);
      expect(find.text('Files (1)'), findsOneWidget);
      expect(find.text('Links (1)'), findsOneWidget);
      expect(find.byIcon(Icons.home_outlined), findsWidgets);

      // Type filter: Files only.
      await tester.tap(find.byKey(const ValueKey('library-filter-file')));
      await tester.pumpAndSettle();
      expect(find.text('release-notes.md'), findsOneWidget);
      expect(find.text('hero.png'), findsNothing);
      expect(find.text('https://status.example.test/release'), findsNothing);

      // Reset to All, then filter by agent 'work'.
      await tester.tap(find.byKey(const ValueKey('library-filter-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-agent-work')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('library-agent-work')),
            )
            .side
            ?.width,
        2,
      );
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('library-agent-all')))
            .side
            ?.width,
        1,
      );
      expect(find.text('hero.png'), findsOneWidget);
      expect(find.text('release-notes.md'), findsNothing);

      // Back to All agents and search by query.
      await tester.tap(find.byKey(const ValueKey('library-agent-all')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('library-search-field')),
        'status.example.test',
      );
      await tester.pumpAndSettle();
      expect(find.text('https://status.example.test/release'), findsOneWidget);
      expect(find.text('release-notes.md'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();

      // Pull-to-refresh triggers partial failure on s3, preserving existing items + showing Retry.
      await pullToRefresh(tester, settle: true);
      expect(find.byKey(const ValueKey('library-failure-notice')), findsOneWidget);
      final mainScroll = find
          .descendant(
            of: find.byKey(const ValueKey('library-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('release-notes.md'),
        200,
        scrollable: mainScroll,
      );
      expect(find.text('release-notes.md'), findsOneWidget);

      // Retry succeeds and indexes the 3rd chat.
      failFlaky = false;
      await tester.drag(
        find.byKey(const ValueKey('library-scroll')),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Retry'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-failure-notice')), findsNothing);
      expect(
        find.text(
          'Indexed 3 of 3 recent chats across 2 profiles. Older chats are not scanned automatically.',
        ),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('budget.csv'),
        200,
        scrollable: mainScroll,
      );
      expect(find.text('budget.csv'), findsOneWidget);
    });

    testWidgets('shows shared header Wing pulse while refresh is held', (
      tester,
    ) async {
      final gate = Completer<List<Map<String, dynamic>>>();
      final source = _FakeLibrarySource(
        chats: [
          chat(
            'default',
            's1',
            'Active Chat',
            age: const Duration(minutes: 2),
            isDefault: true,
          ),
        ],
        cached: {
          ('default', 's1'): [
            {
              'id': 1,
              'role': 'assistant',
              'content': 'MEDIA:/srv/report.txt',
            },
          ],
        },
        onFetch: (_, _, _) => gate.future,
      );
      final session = WorkspaceLibrarySession(source: source);
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: WorkspaceLibraryScreen(
            session: session,
            now: () => fixedNow,
            autoRefresh: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(StudioLoading), findsNothing);

      await pullToRefresh(tester);

      // Header Wing pulses while content stays visible and usable.
      expect(find.byType(StudioLoading), findsOneWidget);
      expect(find.text('report.txt'), findsOneWidget);

      gate.complete([
        {
          'id': 1,
          'role': 'assistant',
          'content': 'MEDIA:/srv/report.txt',
        },
      ]);
      await tester.pumpAndSettle();
      expect(find.byType(StudioLoading), findsNothing);
    });

    testWidgets('bottom sheet exposes 48dp icon-only Preview, Source, Share, and Copy actions', (
      tester,
    ) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final shareGate = Completer<RemoteFileDownload>();
      final sharedFiles = <RemoteFileDownload>[];
      final openedLinks = <String>[];
      final remoteFiles = _FakeRemoteFilesDataSource()
        ..onDownload = (path, profile, sessionId) {
          if (path == '/srv/brief.txt') return shareGate.future;
          return Future.value(
            RemoteFileDownload(filename: 'photo.png', bytes: _samplePng),
          );
        };

      final source = _FakeLibrarySource(
        chats: [
          chat(
            'work',
            's-work',
            'Client Deliverables',
            age: const Duration(minutes: 30),
          ),
        ],
        cached: {
          ('work', 's-work'): [
            {
              'id': 42,
              'role': 'assistant',
              'content':
                  'MEDIA:/srv/brief.txt\n'
                  'MEDIA:/srv/photo.png\n'
                  'See https://example.test/spec',
            },
          ],
        },
        remoteFiles: remoteFiles,
      );

      final session = WorkspaceLibrarySession(
        source: source,
        deliver: (file) async => sharedFiles.add(file),
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: WorkspaceLibraryScreen(
            session: session,
            now: () => fixedNow,
            autoRefresh: false,
            onOpenLink: (url) async => openedLinks.add(url),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open sheet for file item.
      final mainScroll = find
          .descendant(
            of: find.byKey(const ValueKey('library-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('brief.txt'),
        200,
        scrollable: mainScroll,
      );
      await tester.tap(find.text('brief.txt'));
      await tester.pumpAndSettle();

      // Verify 48dp icon-only targets and tooltips.
      for (final key in [
        'library-action-preview',
        'library-action-source',
        'library-action-share',
        'library-action-copy',
      ]) {
        final button = find.byKey(ValueKey(key));
        expect(button, findsOneWidget);
        final size = tester.getSize(button);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }

      // Copy path action.
      await tester.tap(find.byKey(const ValueKey('library-action-copy')));
      await tester.pump();
      expect(copiedText, '/srv/brief.txt');
      expect(find.text('Copied'), findsOneWidget);

      // Share action shows progress while download is held, then shares.
      await tester.tap(find.byKey(const ValueKey('library-action-share')));
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      shareGate.complete(
        RemoteFileDownload(
          filename: 'brief.txt',
          bytes: Uint8List.fromList(utf8.encode('Brief body')),
        ),
      );
      await tester.pumpAndSettle();
      expect(sharedFiles.map((f) => f.filename), ['brief.txt']);
      expect(remoteFiles.downloads.last, ('work', 's-work', '/srv/brief.txt'));

      // Preview file opens native text preview.
      await tester.tap(find.byKey(const ValueKey('library-action-preview')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MarkdownCodeBlock>(find.byType(MarkdownCodeBlock)).code,
        'Hello from /srv/brief.txt',
      );
      expect(remoteFiles.textReads.last, ('work', 's-work', '/srv/brief.txt'));

      // Return to Library and test Go to source message.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('brief.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-action-source')));
      await tester.pumpAndSettle();
      expect(source.openedSources, hasLength(1));
      expect(source.openedSources.single.output.sourceRowId, 42);
      expect(source.openedSources.single.profileName, 'work');
      expect(source.openedSources.single.sessionId, 's-work');

      // Image preview via OwnedRemoteFiles.
      await tester.drag(
        find.byKey(const ValueKey('library-scroll')),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('photo.png'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-action-preview')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(ChatImagePreview), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Link preview via onOpenLink (no Share action for web links).
      await tester.scrollUntilVisible(
        find.text('https://example.test/spec'),
        200,
        scrollable: mainScroll,
      );
      await tester.tap(find.text('https://example.test/spec'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-action-share')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('library-action-preview')));
      await tester.pumpAndSettle();
      expect(openedLinks, ['https://example.test/spec']);
    });

    for (final brightness in const [Brightness.dark]) {
      testWidgets(
        'renders without overflow at 320dp and 200% text in $brightness',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final source = _FakeLibrarySource(
            chats: [
              chat(
                'default',
                's1',
                'A very long conversation title that wraps nicely on compact screens',
                age: const Duration(hours: 3),
                isDefault: true,
              ),
              chat(
                'engineering-ops',
                's2',
                'Deployment Checklist and Artifacts',
                age: const Duration(days: 1),
              ),
            ],
            cached: {
              ('default', 's1'): [
                {
                  'id': 1,
                  'role': 'assistant',
                  'content':
                      'MEDIA:/srv/very-long-directory/architecture-overview-final-v2.png\n'
                      'MEDIA:/srv/very-long-directory/quarterly-financial-report-2026.pdf\n'
                      'https://docs.example.test/platform/guides/cross-chat-library-spec',
                },
              ],
              ('engineering-ops', 's2'): [
                {
                  'id': 2,
                  'role': 'assistant',
                  'content': 'MEDIA:/srv/diagrams/topology.svg',
                },
              ],
            },
          );

          final session = WorkspaceLibrarySession(source: source);
          addTearDown(session.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: WorkspaceLibraryScreen(
                session: session,
                onOpenMenu: () {},
                connectionLabel: 'Studio Primary Server',
                now: () => fixedNow,
                autoRefresh: false,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Scroll to files and open the detail sheet at 200% text.
          final mainScroll = find
              .descendant(
                of: find.byKey(const ValueKey('library-scroll')),
                matching: find.byType(Scrollable),
              )
              .first;
          await tester.scrollUntilVisible(
            find.text('quarterly-financial-report-2026.pdf'),
            200,
            scrollable: mainScroll,
          );
          await tester.tap(find.text('quarterly-financial-report-2026.pdf'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            tester.getSize(find.byKey(const ValueKey('library-action-copy'))),
            const Size(48, 48),
          );
        },
      );
    }

    testWidgets(
      'previewing a PDF from Library opens PdfPreviewScreen directly without readText',
      (tester) async {
        const channel = MethodChannel(PdfPreviewService.channelName);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async => switch (call.method) {
            'open' => {'documentId': 'lib-pdf', 'pageCount': 1},
            'render' => _samplePng,
            _ => null,
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final remoteFiles = _FakeRemoteFilesDataSource();
        final source = _FakeLibrarySource(
          chats: [
            chat('work', 's-pdf', 'Plans', age: const Duration(minutes: 10)),
          ],
          cached: {
            ('work', 's-pdf'): [
              {
                'id': 1,
                'role': 'assistant',
                'content': 'MEDIA:/srv/VIDGA-timber-v20.pdf',
              },
            ],
          },
          remoteFiles: remoteFiles,
        );
        final session = WorkspaceLibrarySession(source: source);
        addTearDown(session.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: WorkspaceLibraryScreen(
              session: session,
              onOpenMenu: () {},
              connectionLabel: 'Studio Primary Server',
              now: () => fixedNow,
              autoRefresh: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('VIDGA-timber-v20.pdf'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('library-action-preview')));
        await tester.pumpAndSettle();

        expect(find.byType(PdfPreviewScreen), findsOneWidget);
        expect(find.text('Page 1 of 1'), findsOneWidget);
        expect(find.byTooltip('Open in app'), findsOneWidget);
        expect(find.byTooltip('Save or share'), findsOneWidget);
        expect(find.byTooltip('Download'), findsOneWidget);
        expect(remoteFiles.textReads, isEmpty);
        expect(remoteFiles.downloads, [
          ('work', 's-pdf', '/srv/VIDGA-timber-v20.pdf'),
        ]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders external HTTP(S) image miniatures via NetworkImage without Hermes auth and falls back cleanly on HTTP error',
      (tester) async {
        const okUrl = 'https://ae01.alicdn.com/kf/Sc9f913b683674f7d9d4.jpg';
        const brokenUrl = 'https://ae01.alicdn.com/kf/missing.jpg';
        final requestedUrls = <Uri>[];
        await HttpOverrides.runZoned(() async {
          final remoteFiles = _FakeRemoteFilesDataSource();
          final source = _FakeLibrarySource(
            chats: [
              chat('butler', 's-ext', 'G Clamp', age: const Duration(hours: 6)),
            ],
            cached: {
              ('butler', 's-ext'): [
                {
                  'id': 1,
                  'role': 'assistant',
                  'content':
                      '![Clamp]($okUrl)\n'
                      '![Missing]($brokenUrl)',
                },
              ],
            },
            remoteFiles: remoteFiles,
          );
          final session = WorkspaceLibrarySession(source: source);
          addTearDown(session.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(Brightness.dark),
              home: WorkspaceLibraryScreen(
                session: session,
                now: () => fixedNow,
                autoRefresh: false,
              ),
            ),
          );
          await tester.pump();
          await tester.runAsync(() async {
            for (final element in find.byType(Image).evaluate()) {
              final image = element.widget as Image;
              await precacheImage(image.image, element, onError: (_, _) {});
            }
          });
          await tester.pumpAndSettle();

          expect(remoteFiles.downloads, isEmpty);
          expect(requestedUrls, contains(Uri.parse(okUrl)));

          final okTile = find.byKey(
            const ValueKey(('library-item', ('butler', 's-ext', okUrl))),
          );
          final okImageFinder = find.descendant(
            of: okTile,
            matching: find.byType(Image),
          );
          expect(okImageFinder, findsOneWidget);
          final okImage = tester.widget<Image>(okImageFinder);
          final resizeProvider = okImage.image as ResizeImage;
          final networkProvider = resizeProvider.imageProvider as NetworkImage;
          expect(networkProvider.url, okUrl);
          expect(networkProvider.headers, isNull);
          // Decoded image replaces the JPG placeholder icon.
          expect(
            find.descendant(
              of: okTile,
              matching: find.byIcon(Icons.image_outlined),
            ),
            findsNothing,
          );

          // Broken external image cleanly falls back to the JPG placeholder.
          final brokenTile = find.byKey(
            const ValueKey(('library-item', ('butler', 's-ext', brokenUrl))),
          );
          expect(
            find.descendant(
              of: brokenTile,
              matching: find.byIcon(Icons.image_outlined),
            ),
            findsOneWidget,
          );

          // Opening the external image preview still works.
          await tester.tap(okTile);
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('library-action-preview')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          final preview = tester.widget<ChatImagePreview>(
            find.byType(ChatImagePreview),
          );
          expect(preview.uri, Uri.parse(okUrl));
          expect(preview.bytes, isNull);
          expect(tester.takeException(), isNull);
        }, createHttpClient: (_) => _MockImageHttpClient(
          onRequest: (uri) {
            requestedUrls.add(uri);
            return uri.toString() == okUrl ? _samplePng : null;
          },
        ));
      },
    );

    testWidgets(
      'retries transiently failed server image thumbnail after pull-to-refresh',
      (tester) async {
        var failDownload = true;
        final remoteFiles = _FakeRemoteFilesDataSource()
          ..onDownload = (path, profile, sessionId) async {
            if (failDownload) {
              throw StateError('Temporary download failure');
            }
            return RemoteFileDownload(
              filename: path.split('/').last,
              bytes: _samplePng,
            );
          };
        final source = _FakeLibrarySource(
          chats: [
            chat('butler', 's-retry', 'Photos', age: const Duration(hours: 1)),
          ],
          cached: {
            ('butler', 's-retry'): [
              {
                'id': 1,
                'role': 'assistant',
                'content': 'MEDIA:/srv/upload_c6j9jleb.jpg',
              },
            ],
          },
          remoteFiles: remoteFiles,
        );
        final session = WorkspaceLibrarySession(source: source);
        addTearDown(session.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: WorkspaceLibraryScreen(
              session: session,
              now: () => fixedNow,
              autoRefresh: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tile = find.byKey(
          const ValueKey(
            ('library-item', ('butler', 's-retry', '/srv/upload_c6j9jleb.jpg')),
          ),
        );
        expect(
          find.descendant(of: tile, matching: find.byType(Image)),
          findsNothing,
        );

        failDownload = false;
        await pullToRefresh(tester, settle: true);
        await tester.runAsync(() async {
          for (final element in find.byType(Image).evaluate()) {
            final image = element.widget as Image;
            await precacheImage(image.image, element, onError: (_, _) {});
          }
        });
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: tile, matching: find.byType(Image)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: tile, matching: find.byIcon(Icons.image_outlined)),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _MockImageHttpClient implements HttpClient {
  _MockImageHttpClient({required this.onRequest});

  final Uint8List? Function(Uri uri) onRequest;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _MockImageHttpClientRequest(onRequest(url));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockImageHttpClientRequest implements HttpClientRequest {
  _MockImageHttpClientRequest(this._bytes);

  final Uint8List? _bytes;

  @override
  final HttpHeaders headers = _MockHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _MockImageHttpClientResponse(
    _bytes,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpHeaders implements HttpHeaders {
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void forEach(void Function(String name, List<String> values) action) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockImageHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _MockImageHttpClientResponse(this._bytes);

  final Uint8List? _bytes;

  @override
  int get statusCode => _bytes != null ? HttpStatus.ok : HttpStatus.notFound;

  @override
  int get contentLength => _bytes?.length ?? 0;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.fromIterable(
    _bytes != null ? [_bytes] : const <List<int>>[],
  ).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
