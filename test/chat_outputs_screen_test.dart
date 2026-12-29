import 'package:wing/core/widgets/studio_loading.dart';
import 'support/pull_refresh_helper.dart';
import 'support/test_harness_helpers.dart';
import 'package:wing/core/screens/html_preview_screen.dart';
import 'package:wing/core/services/chat_outputs_session.dart';
import 'package:wing/core/services/chat_reading_source.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:re_editor/re_editor.dart';
import 'package:image/image.dart' as img;
import 'package:wing/core/models/chat_output.dart';
import 'package:wing/core/screens/chat_outputs_screen.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/remote_files_client.dart';
import 'package:wing/core/services/android_file_delivery_service.dart';
import 'package:wing/core/services/media_preview_service.dart';
import 'package:wing/core/services/pdf_preview_service.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/widgets/source_code_block.dart';
import 'package:wing/core/widgets/markdown_message_content.dart';
import 'package:wing/core/widgets/chat_inline_image.dart';
import 'package:wing/core/widgets/web_output_preview.dart';
import 'chat_inline_image_test.dart' show settleImages;
import 'package:wing/core/widgets/resource_filename.dart';
import 'package:wing/core/theme/wing_theme.dart';

class _FileDelivery extends AndroidFileDeliveryService {
  final Future<bool> Function(RemoteFileDownload file, String? mimeType) open;
  _FileDelivery(this.open);

  @override
  Future<bool> openInApp(RemoteFileDownload file, {String? mimeType}) =>
      open(file, mimeType);
}

class _MediaPreview extends MediaPreviewService {
  final Future<bool> Function(
    RemoteFileDownload file,
    String title,
    String? mimeType,
  )
  play;

  const _MediaPreview(this.play);

  @override
  bool supportsType(String filename, {String? mimeType}) => true;

  @override
  Future<bool> open(
    RemoteFileDownload file, {
    required String title,
    String? mimeType,
    Map<String, int>? appearance,
  }) => play(file, title, mimeType);
}

Widget _screen({
  required Future<List<Map<String, dynamic>>> Function() loadHistory,
  required Future<RemoteFileDownload> Function(String path) download,
  required Future<RemoteTextPreview> Function(String path) readText,
  Future<void> Function(RemoteFileDownload)? deliver,
  AndroidFileDeliveryService fileDelivery = const AndroidFileDeliveryService(),
  MediaPreviewService mediaPreview = const MediaPreviewService(),
  FileCheckpointRequest? checkpoint,
  ThemeData? theme,
  TransitionBuilder? builder,
}) => MaterialApp(
  theme: theme,
  builder: builder,
  home: ChatOutputsScreen(
    chatTitle: 'Only this chat',
    createSession: () => ChatOutputsSession(
      checkpoint: checkpoint,
      history: ChatReadingSource(
        read: (offset, _) async => ProfileHistoryPage(
          'chat',
          await loadHistory(),
          offset,
          500,
          isComplete: true,
        ),
      ),
      download: download,
      readText: readText,
      deliver: deliver,
      fileDelivery: fileDelivery,
      mediaPreview: mediaPreview,
    ),
  ),
);

RemoteTextPreview _textPreview(String path) => RemoteTextPreview(
  path: path,
  text: 'void main() {}',
  language: 'dart',
  mimeType: 'text/plain',
  binary: false,
  truncated: false,
);

Finder _viewerAction(String label) => find.byWidgetPredicate(
  (widget) => widget is ResourceViewerAction && widget.label == label,
);

void main() {
  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('Review and restore one saved file $brightness $scale', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var restores = 0;
        await tester.pumpWidget(
          _screen(
            theme: wingTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            loadHistory: () async => [
              {'role': 'assistant', 'content': 'MEDIA:/srv/report.txt'},
            ],
            download: (_) => throw StateError('download'),
            readText: (_) => throw StateError('read'),
            checkpoint: (method, params) async {
              if (method == 'rollback.file_restore') {
                restores++;
                return {'ok': true};
              }
              return {
                'enabled': true,
                'current_hash': 'current',
                'versions': [
                  {
                    'hash': 'a' * 40,
                    'timestamp': 15000,
                    'reason': 'Before edit',
                  },
                ],
                if (params['hash'] != null)
                  'preview': {'text': 'saved', 'diff': '-old\n+saved'},
              };
            },
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(_viewerAction('File history for report.txt'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Before edit'));
        await tester.pumpAndSettle();
        expect(find.text('Selected version'), findsOneWidget);
        await tester.ensureVisible(find.byTooltip('Restore this file'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Restore this file'));
        await tester.pumpAndSettle();
        expect(restores, 0);
        await tester.tap(find.byTooltip('Restore file'));
        await tester.pumpAndSettle();
        expect(restores, 1);
        expect(find.text('Chat items'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'loading older items keeps the current rows and shows header feedback',
    (tester) async {
      final older = Completer<ProfileHistoryPage>();
      addTearDown(() {
        if (!older.isCompleted) {
          older.complete(
            ProfileHistoryPage('chat', const [], 500, 500, isComplete: true),
          );
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ChatOutputsScreen(
            chatTitle: 'This chat',
            createSession: () => ChatOutputsSession(
              history: ChatReadingSource(
                read: (offset, _) async => offset == 0
                    ? ProfileHistoryPage(
                        'chat',
                        [
                          {
                            'id': 501,
                            'role': 'assistant',
                            'content': 'Saved /srv/current/report.pdf',
                          },
                          for (var id = 502; id <= 1000; id++)
                            {
                              'id': id,
                              'role': 'assistant',
                              'content': 'Message $id',
                            },
                        ],
                        0,
                        500,
                      )
                    : older.future,
              ),
              download: (_) async => throw StateError('Unexpected download'),
              readText: (_) async => throw StateError('Unexpected preview'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Load older items'));
      await tester.pump();
      await tester.pump();
      expect(find.text('report.pdf'), findsOneWidget);
      expect(find.bySemanticsLabel('Loading chat items'), findsWidgets);
      expect(
        tester
            .widget<IconButton>(
              find.descendant(
                of: find.byType(ResourceViewerAction),
                matching: find.widgetWithIcon(IconButton, Icons.history),
              ),
            )
            .onPressed,
        isNull,
      );
      older.complete(
        ProfileHistoryPage('chat', const [], 500, 500, isComplete: true),
      );
      await tester.pumpAndSettle();
      expect(find.byType(StudioLoading), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'retired history settles a held page and keeps its loaded items',
    (tester) async {
      final current = ValueNotifier(true);
      addTearDown(current.dispose);
      final older = Completer<ProfileHistoryPage>();
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ChatOutputsScreen(
            chatTitle: 'This chat',
            createSession: () => ChatOutputsSession(
              history: ChatReadingSource(
                isCurrent: () => current.value,
                changes: current,
                read: (offset, _) async {
                  reads++;
                  if (offset != 0) return older.future;
                  return const ProfileHistoryPage(
                    'chat',
                    [
                      {
                        'id': 2,
                        'role': 'assistant',
                        'content': 'Saved /srv/report.pdf',
                      },
                    ],
                    0,
                    1,
                  );
                },
              ),
              download: (_) async => throw StateError('Unexpected download'),
              readText: (_) async => throw StateError('Unexpected preview'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Load older items'));
      await tester.pump();
      await tester.pump();
      expect(find.bySemanticsLabel('Loading chat items'), findsWidgets);
      expect(reads, 2);

      current.value = false;
      await tester.pumpAndSettle();
      expect(older.isCompleted, isFalse);
      expect(find.text('report.pdf'), findsOneWidget);
      expect(find.bySemanticsLabel('Loading chat items'), findsNothing);
      expect(find.byTooltip('Load older items'), findsNothing);
      expect(find.byTooltip('Refresh chat items'), findsNothing);
      expect(find.byTooltip('Retry'), findsNothing);
      expect(
        find.text('This chat changed. Close Chat items and open it again.'),
        findsOneWidget,
      );

      older.complete(
        const ProfileHistoryPage(
          'chat',
          [
            {'id': 1, 'role': 'assistant', 'content': 'Saved /srv/late.pdf'},
          ],
          1,
          1,
          isComplete: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('late.pdf'), findsNothing);
      expect(find.text('report.pdf'), findsOneWidget);
      expect(reads, 2);
    },
  );
  const capture = bool.fromEnvironment('CAPTURE_RESOURCE_VIEWERS');
  setUpAll(() async {
    if (!capture) return;
    const root = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final (family, file) in [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ('monospace', 'DejaVuSansMono.ttf'),
    ]) {
      await (FontLoader(family)..addFont(
            File(
              '$root/$file',
            ).readAsBytes().then((b) => b.buffer.asByteData()),
          ))
          .load();
    }
  });
  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'Chat Items groups and returns to the source at ${brightness.name} $scale',
        (tester) async {
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 780);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final boundaryKey = GlobalKey();
          final history = Completer<ProfileHistoryPage>();
          Future<void> captureItems(String state) async {
            if (!capture) return;
            await tester.runAsync(() async {
              final boundary =
                  boundaryKey.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await boundary.toImage(pixelRatio: 1);
              final png = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File(
                'build/resource-viewers/chat-items-${brightness.name}-${scale.toInt()}-$state.png',
              );
              await file.create(recursive: true);
              await file.writeAsBytes(png!.buffer.asUint8List());
              image.dispose();
            });
          }

          int? openedRow;
          var canOpenSource = false;
          var previews = 0;
          var shares = 0;
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: RepaintBoundary(key: boundaryKey, child: child),
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ChatOutputsScreen(
                          chatTitle: 'Website launch',
                          createSession: () => ChatOutputsSession(
                            history: ChatReadingSource(
                              read: (_, _) => history.future,
                              reveal: (page, rowId) {
                                expect(page.sessionId, 'launch');
                                openedRow = rowId;
                                return canOpenSource;
                              },
                            ),
                            download: (path) async {
                              shares++;
                              throw StateError('Unexpected download');
                            },
                            readText: (path) async {
                              previews++;
                              return _textPreview(path);
                            },
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Open the chat items'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open the chat items'));
          await tester.pump();
          expect(
            find.byType(ChatOutputsScreen, skipOffstage: false),
            findsOneWidget,
          );
          await tester.pump(const Duration(milliseconds: 60));
          expect(find.text('Chat items'), findsOneWidget);
          expect(find.text('Website launch'), findsOneWidget);
          // The capture run loads the real Android typeface. The default
          // widget-test font has wider glyphs than Studio's display font.
          if (capture) {
            expect(
              tester
                  .renderObject<RenderParagraph>(find.text('Chat items'))
                  .didExceedMaxLines,
              isFalse,
            );
          }
          expect(find.bySemanticsLabel('Loading chat items'), findsWidgets);
          expect(find.byType(StudioLoading), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 450));
          expect(find.byType(StudioLoading), findsOneWidget);
          await captureItems('loading');
          history.complete(
            ProfileHistoryPage(
              'launch',
              [
                {
                  'id': 27,
                  'role': 'assistant',
                  'content':
                      '[Design review](https://design.example.test/review)',
                },
                {
                  'id': 28,
                  'role': 'assistant',
                  'content': '![Navigation](/work/nav-dark.png)',
                },
                {
                  'id': 29,
                  'role': 'assistant',
                  'content':
                      '[QA report](/work/launch/2026-12-mobile-accessibility-review.pdf)',
                },
                {
                  'id': 30,
                  'role': 'assistant',
                  'content': '[Release notes](/work/release-notes.md)',
                },
                {
                  'id': 31,
                  'role': 'assistant',
                  'content': '![Homepage](/work/homepage.png)',
                },
                {
                  'id': 32,
                  'role': 'assistant',
                  'content':
                      '[Launch checklist](https://example.test/checklist)',
                },
                {
                  'id': 33,
                  'role': 'assistant',
                  'content': '[Partner brief](/work/partner-brief.md)',
                },
              ],
              0,
              500,
              isComplete: true,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.bySemanticsLabel('Loading chat items'), findsNothing);
          for (final label in ['Images', 'Files', 'Links']) {
            expect(find.text(label), findsOneWidget);
          }
          expect(
            tester.getTopLeft(find.text('Images')).dy,
            lessThan(tester.getTopLeft(find.text('Files')).dy),
          );
          expect(
            tester.getTopLeft(find.text('Files')).dy,
            lessThan(tester.getTopLeft(find.text('Links')).dy),
          );
          final notesRow = find.byKey(
            const ValueKey(('chat-item', '/work/release-notes.md')),
          );
          final name = find.text('release-notes.md');
          final preview = find.byTooltip('Preview release-notes.md');
          final share = find.byTooltip('Save or share release-notes.md');
          final source = find.descendant(
            of: notesRow,
            matching: find.byTooltip('Go to message'),
          );
          expect(find.text('/work/release-notes.md'), findsNothing);
          expect(find.byTooltip('Go to message'), findsNWidgets(7));
          expect(find.text('Go to message'), findsNothing);
          expect(
            tester.getSize(notesRow).height,
            lessThanOrEqualTo(scale == 1 ? 44 : 88),
          );
          expect(tester.getSize(preview), const Size.square(32));
          expect(
            tester.getTopLeft(preview).dx,
            lessThan(tester.getTopLeft(share).dx),
          );
          expect(
            tester.getTopLeft(share).dx,
            lessThan(tester.getTopLeft(source).dx),
          );
          if (scale == 2) {
            expect(
              tester.getTopLeft(preview).dy,
              greaterThanOrEqualTo(tester.getBottomLeft(name).dy),
            );
          }
          expect(tester.takeException(), isNull);
          await captureItems('ready');

          await tester.ensureVisible(name);
          await tester.tap(name);
          await tester.pumpAndSettle();
          expect(find.text('/work/release-notes.md'), findsOneWidget);
          expect(previews, 0);
          await captureItems('path');
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.ensureVisible(source);
          await tester.tap(source);
          await tester.pumpAndSettle();
          expect(openedRow, 30);
          expect(find.textContaining('Message unavailable.'), findsOneWidget);
          await captureItems('source-unavailable');
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
          canOpenSource = true;
          await tester.tap(source);
          await tester.pumpAndSettle();
          expect(find.text('Open the chat items'), findsOneWidget);
          expect(find.byType(ChatOutputsScreen), findsNothing);
          expect(previews, 0);
          expect(shares, 0);
        },
      );
    }
  }
  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      for (final intent in [
        'accessible header',
        'file path',
        'formatted copy',
        'raw copy',
      ]) {
        testWidgets('resource $intent ${brightness.name} $scale', (
          tester,
        ) async {
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 780);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          const target =
              '/srv/projects/australia/sources/2026-10-08-perth-return-hotel-flight-gate.md';
          const source =
              '# Perth return-night hotel — wait for flight timing\n\nDecision recorded. **Wait for the flight timing** before selecting the hotel.\n\n- Early departure: check airport access.\n- Later departure: confirm transfer time.\n\n## Evidence\n\nKeep the recorded decision separate from assumptions.\n\nFurther details remain available by scrolling.\n\n';
          String? copied;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                copied = (call.arguments as Map)['text'] as String;
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          final boundaryKey = GlobalKey();
          Future<void> captureViewer(String suffix) async {
            if (!capture) return;
            await tester.runAsync(() async {
              final boundary =
                  boundaryKey.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final rendered = await boundary.toImage(pixelRatio: 1);
              final png = await rendered.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                    'build/resource-viewers/${brightness.name}-${scale.toInt()}$suffix.png',
                  )
                  .create(recursive: true)
                  .then((file) => file.writeAsBytes(png!.buffer.asUint8List()));
              rendered.dispose();
            });
          }

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: RepaintBoundary(key: boundaryKey, child: child),
              ),
              home: ChatOutputsScreen(
                chatTitle: 'Fixture',
                initialOutput: const ChatOutput(
                  kind: ChatOutputKind.file,
                  path: target,
                  url: null,
                  label: '2026-10-08-perth-return-hotel-flight-gate.md',
                ),
                createSession: () => ChatOutputsSession(
                  history: ChatReadingSource(
                    read: (offset, _) async => ProfileHistoryPage(
                      'fixture',
                      const [],
                      offset,
                      500,
                      isComplete: true,
                    ),
                  ),
                  download: (_) async =>
                      throw StateError('No fixture download'),
                  readText: (path) async => RemoteTextPreview(
                    path: target,
                    text: source,
                    language: 'markdown',
                    mimeType: 'text/markdown',
                    binary: false,
                    truncated: false,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final name = find.descendant(
            of: find.byType(ResourceFilename),
            matching: find.byType(Text),
          );
          expect(
            tester.widget<Text>(name).data,
            '2026-10-08-perth-return-hotel-flight-gate.md',
          );
          final toolbarActions = find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(ResourceViewerAction),
          );
          expect(toolbarActions, findsNWidgets(4));
          final controls = toolbarActions
              .evaluate()
              .map((element) => find.byWidget(element.widget))
              .toList();
          final viewport =
              Offset.zero &
              (tester.view.physicalSize / tester.view.devicePixelRatio);
          for (var i = 0; i < controls.length; i++) {
            final button = controls[i];
            expect(button.hitTestable(), findsOneWidget);
            final bounds = tester.getRect(button);
            expect(bounds.width, greaterThan(0));
            expect(bounds.height, greaterThan(0));
            expect(viewport.intersect(bounds), bounds);
            for (var j = i + 1; j < controls.length; j++) {
              expect(bounds.overlaps(tester.getRect(controls[j])), isFalse);
            }
          }
          expect(find.byType(MarkdownMessageContent), findsOneWidget);
          expect(tester.takeException(), isNull);
          await captureViewer('');
          switch (intent) {
            case 'accessible header':
              expect(
                find.byTooltip('Copy content').hitTestable(),
                findsOneWidget,
              );
              expect(
                find.byTooltip('Show Raw content').hitTestable(),
                findsOneWidget,
              );
            case 'file path':
              await tester.tap(find.byTooltip('Show file path').last);
              await tester.pumpAndSettle();
              expect(find.text(target), findsOneWidget);
              await captureViewer('-path');
            case 'formatted copy':
              await tester.tap(find.byTooltip('Copy content'));
              await tester.pump();
              expect(copied, source);
            case 'raw copy':
              await tester.tap(find.byTooltip('Show Raw content'));
              await tester.pump();
              expect(find.byType(MarkdownMessageContent), findsNothing);
              expect(find.text(source), findsOneWidget);
              await captureViewer('-raw');
              await tester.tap(find.byTooltip('Copy content'));
              await tester.pump();
              expect(copied, source);
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
  testWidgets('downloaded image shares its exact bytes with a share glyph', (
    tester,
  ) async {
    final file = RemoteFileDownload(
      filename: 'server-photo.png',
      bytes: img.encodePng(
        img.Image(width: 4, height: 4)..clear(img.ColorRgb8(10, 30, 40)),
      ),
    );
    RemoteFileDownload? delivered;
    final downloads = <String>[];
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/original/photo.png'},
        ],
        download: (path) async {
          downloads.add(path);
          return file;
        },
        readText: (_) async => throw StateError('Unexpected text read'),
        deliver: (value) async => delivered = value,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview photo.png'));
    await settleImages(tester);
    final action = tester.widget<ResourceViewerAction>(
      _viewerAction('Save or share'),
    );
    expect(action.icon, Icons.share_outlined);
    expect(find.text('Save or share'), findsNothing);
    await tester.tap(find.byTooltip('Save or share'));
    await tester.pumpAndSettle();
    expect(downloads, ['/srv/original/photo.png']);
    expect(delivered, same(file));
    expect(tester.takeException(), isNull);
  });
  testWidgets('report appendix resolves beside the document', (tester) async {
    const folder =
        '/home/tarkil/projects/memory-maintenance/reports/monthly-pilot-20260927';
    final reads = <String>[];
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved $folder/report.md'},
        ],
        readText: (path) async {
          reads.add(path);
          if (path != '$folder/report.md' && path != '$folder/details.md') {
            throw const DashboardHttpException(404, 'fs/read-text');
          }
          final filler = List.filled(30, 'Earlier evidence.\n\n').join();
          final source = path.endsWith('/report.md')
              ? '[appendix](details.md#the-six-health-checks)'
              : '# Monthly pilot\n\n$filler## The six health checks\n\nAppendix contents\n\n'
                    '[Corrections](#exact-correction-targets)\n\n$filler'
                    '## Exact correction targets\n\nCorrection contents\n\n$filler';
          return RemoteTextPreview(
            path: path,
            text: source,
            language: 'markdown',
            mimeType: 'text/markdown',
            binary: false,
            truncated: false,
          );
        },
        download: (_) async => throw StateError('Unexpected download'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview report.md'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('appendix', findRichText: true));
    await tester.pumpAndSettle();
    expect(reads, ['$folder/report.md', '$folder/details.md']);
    expect(find.text('Appendix contents'), findsOneWidget);
    final contentTop = tester.getRect(find.byType(AppBar)).bottom;
    expect(
      tester.getRect(find.text('The six health checks')).top,
      inInclusiveRange(
        contentTop,
        tester.view.physicalSize.height / tester.view.devicePixelRatio,
      ),
    );
    await tester.tap(find.text('Corrections', findRichText: true));
    await tester.pumpAndSettle();
    expect(reads, ['$folder/report.md', '$folder/details.md']);
    expect(
      tester.getRect(find.text('Exact correction targets')).top,
      inInclusiveRange(
        contentTop,
        tester.view.physicalSize.height / tester.view.devicePixelRatio,
      ),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('appendix', findRichText: true), findsOneWidget);
  });

  testWidgets('initial output opens directly without loading other history', (
    tester,
  ) async {
    var historyLoads = 0;
    String? previewPath;
    await tester.pumpWidget(
      MaterialApp(
        home: ChatOutputsScreen(
          chatTitle: 'Owned chat',
          initialOutput: const ChatOutput(
            kind: ChatOutputKind.file,
            path: '../exports/report.txt',
            url: null,
            label: 'report.txt',
          ),
          createSession: () => ChatOutputsSession(
            history: ChatReadingSource(
              read: (_, _) async {
                historyLoads++;
                throw StateError('history must not load');
              },
            ),
            readText: (path) async {
              previewPath = path;
              return _textPreview(path);
            },
            download: (_) async => throw StateError('Unexpected download'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(historyLoads, 0);
    expect(previewPath, '../exports/report.txt');
    expect(find.byType(SourceCodeBlock), findsOneWidget);
  });

  testWidgets('initial output retries the same unavailable target', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ChatOutputsScreen(
          chatTitle: 'Owned chat',
          initialOutput: const ChatOutput(
            kind: ChatOutputKind.file,
            path: '/srv/removed/report.txt',
            url: null,
            label: 'report.txt',
          ),
          createSession: () => ChatOutputsSession(
            history: ChatReadingSource(
              read: (_, _) async => throw StateError('Unexpected history'),
            ),
            readText: (path) async {
              attempts++;
              if (attempts == 1) throw StateError('gone');
              return _textPreview(path);
            },
            download: (_) async => throw StateError('Unexpected download'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This file could not be opened. Try again, or refresh the chat.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.byType(SourceCodeBlock), findsOneWidget);
  });

  testWidgets('initial output explains an HTTP access denial', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ChatOutputsScreen(
          chatTitle: 'Owned chat',
          initialOutput: const ChatOutput(
            kind: ChatOutputKind.file,
            path: '/srv/private/report.md',
            url: null,
            label: 'report.md',
          ),
          createSession: () => ChatOutputsSession(
            history: ChatReadingSource(
              read: (_, _) async => throw StateError('Unexpected history'),
            ),
            readText: (_) async =>
                throw const DashboardHttpException(403, 'files/read'),
            download: (_) async => throw StateError('Unexpected download'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Hermes denied access to this file. Ask Hermes for an accessible copy.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'This file could not be opened. It may have moved or be unavailable on Hermes.',
      ),
      findsNothing,
    );
  });

  testWidgets('output preview explains a 404 without offering a retry', (
    tester,
  ) async {
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {
            'role': 'assistant',
            'content': 'Saved /srv/current/export-review.md',
          },
        ],
        download: (_) async => throw StateError('Unexpected download'),
        readText: (_) async =>
            throw const DashboardHttpException(404, 'files/read'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Preview export-review.md'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Hermes could not find this file, or its file service is unavailable. Ask Hermes for a fresh download link.',
      ),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('output preview retries a temporary server failure', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {
            'role': 'assistant',
            'content': 'Saved /srv/current/export-review.md',
          },
        ],
        download: (_) async => throw StateError('Unexpected download'),
        readText: (path) async {
          attempts++;
          if (attempts == 1) {
            throw const DashboardHttpException(503, 'files/read');
          }
          return _textPreview(path);
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Preview export-review.md'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Hermes could not open this file right now. Try again shortly.',
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Retry'), findsOneWidget);

    await tester.tap(find.byTooltip('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.byType(MarkdownMessageContent), findsOneWidget);
  });

  testWidgets('initial output Back to chat returns to its exact caller', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ChatOutputsScreen(
                    chatTitle: 'Original chat',
                    initialOutput: const ChatOutput(
                      kind: ChatOutputKind.file,
                      path: '/srv/removed/report.txt',
                      url: null,
                      label: 'report.txt',
                    ),
                    createSession: () => ChatOutputsSession(
                      history: ChatReadingSource(
                        read: (_, _) async =>
                            throw StateError('Unexpected history'),
                      ),
                      readText: (_) async => throw StateError('gone'),
                      download: (_) async =>
                          throw StateError('Unexpected download'),
                    ),
                  ),
                ),
              ),
              child: const Text('Open owned output'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open owned output'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to chat'));
    await tester.pumpAndSettle();

    expect(find.text('Open owned output'), findsOneWidget);
    expect(find.text('Original chat'), findsNothing);
  });

  testWidgets('late initial response cannot open after returning to chat', (
    tester,
  ) async {
    final pending = Completer<RemoteTextPreview>();
    var started = false;
    addTearDown(() {
      if (!pending.isCompleted) {
        pending.complete(_textPreview('/srv/output/report.txt'));
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ChatOutputsScreen(
                    chatTitle: 'Original chat',
                    initialOutput: const ChatOutput(
                      kind: ChatOutputKind.file,
                      path: '/srv/output/report.txt',
                      url: null,
                      label: 'report.txt',
                    ),
                    createSession: () => ChatOutputsSession(
                      history: ChatReadingSource(
                        read: (_, _) async =>
                            throw StateError('Unexpected history'),
                      ),
                      readText: (_) {
                        started = true;
                        return pending.future;
                      },
                      download: (_) async =>
                          throw StateError('Unexpected download'),
                    ),
                  ),
                ),
              ),
              child: const Text('Open owned output'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open owned output'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Back to chat'), findsOneWidget);
    expect(started, isTrue);
    await tester.tap(find.text('Back to chat'));
    await tester.pumpAndSettle();
    pending.complete(_textPreview('/srv/output/report.txt'));
    await tester.pumpAndSettle();

    expect(find.text('Open owned output'), findsOneWidget);
    expect(find.byType(SourceCodeBlock), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'DOCX handoff stays visible through download and Android ${brightness.name} $scale',
        (tester) async {
          const mime =
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final boundaryKey = GlobalKey();
          Future<void> captureHandoff(String state) async {
            if (!capture) return;
            await tester.runAsync(() async {
              final boundary =
                  boundaryKey.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final frame = await boundary.toImage();
              final bytes = await frame.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File(
                'build/resource-viewers/external-open-${brightness.name}-${scale.toInt()}-$state.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
              frame.dispose();
            });
          }

          Future<void> tapOpen() async {
            final action = find.byTooltip('Open in app');
            if (action.hitTestable().evaluate().isEmpty) {
              await tester.scrollUntilVisible(
                action,
                160,
                scrollable: find.byType(Scrollable).last,
              );
            }
            await tester.ensureVisible(action);
            await tester.pump();
            await tester.tap(action);
          }

          var download = Completer<RemoteFileDownload>();
          var handoff = Completer<bool>();
          var downloads = 0;
          RemoteFileDownload? opened;
          String? openedMime;
          await tester.pumpWidget(
            _screen(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: scale == 2,
                ),
                child: RepaintBoundary(key: boundaryKey, child: child!),
              ),
              loadHistory: () async => [
                {
                  'role': 'assistant',
                  'content': 'Saved /srv/current/report.docx',
                },
              ],
              readText: (path) async => RemoteTextPreview(
                path: path,
                text: '',
                language: '',
                mimeType: mime,
                binary: true,
                truncated: false,
              ),
              download: (path) {
                downloads++;
                return download.future;
              },
              fileDelivery: _FileDelivery((file, type) {
                opened = file;
                openedMime = type;
                return handoff.future;
              }),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Preview report.docx'));
          await tester.pumpAndSettle();
          expect(find.byTooltip('Open in app'), findsOneWidget);
          expect(find.byTooltip('Play media'), findsNothing);
          await captureHandoff('ready');
          final initialHeader = tester.getRect(find.byType(AppBar));
          await tapOpen();
          await tester.pump();
          await tester.pump();
          expect(find.byType(StudioLoading), findsOneWidget);
          expect(find.bySemanticsLabel('Preparing file'), findsWidgets);
          expect(
            find.textContaining('Open this file in a compatible app'),
            findsOneWidget,
          );
          expect(tester.getRect(find.byType(AppBar)), initialHeader);
          expect(opened, isNull);
          await captureHandoff('download');
          download.complete(
            RemoteFileDownload(filename: 'report.docx', bytes: [1, 2]),
          );
          await tester.pump();
          await tester.pump();
          expect(openedMime, mime);
          expect(opened?.filename, 'report.docx');
          expect(find.byType(StudioLoading), findsOneWidget);
          expect(tester.getRect(find.byType(AppBar)), initialHeader);
          await captureHandoff('handoff');
          handoff.complete(false);
          await tester.pumpAndSettle();
          expect(find.byType(StudioLoading), findsNothing);
          expect(
            find.text(
              'No compatible app was found. Use Save or share instead.',
            ),
            findsOneWidget,
          );
          expect(find.byTooltip('Save or share'), findsOneWidget);
          await captureHandoff('no-handler');
          download = Completer<RemoteFileDownload>();
          handoff = Completer<bool>();
          await tapOpen();
          await tester.pump();
          await tester.pump();
          download.complete(
            RemoteFileDownload(filename: 'report.docx', bytes: [3, 4]),
          );
          await tester.pump();
          handoff.completeError(StateError('synthetic launch error'));
          await tester.pumpAndSettle();
          expect(find.byType(StudioLoading), findsNothing);
          expect(find.textContaining('could not be opened'), findsOneWidget);
          download = Completer<RemoteFileDownload>();
          handoff = Completer<bool>();
          await tapOpen();
          await tester.pump();
          await tester.pump();
          download.complete(
            RemoteFileDownload(filename: 'report.docx', bytes: [5, 6]),
          );
          await tester.pump();
          handoff.complete(true);
          await tester.pumpAndSettle();
          expect(find.byType(StudioLoading), findsNothing);
          expect(find.textContaining('could not be opened'), findsNothing);
          expect(find.textContaining('No compatible app'), findsNothing);
          expect(downloads, 3);
          await captureHandoff('success');
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'PDF preview opens directly without read-text and exposes delivery actions',
    (tester) async {
      const channel = MethodChannel(PdfPreviewService.channelName);
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return switch (call.method) {
          'open' => {'documentId': 'from-output', 'pageCount': 1},
          'render' => Uint8List(0),
          _ => null,
        };
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      String? downloadedPath;
      await tester.pumpWidget(
        _screen(
          loadHistory: () async => [
            {'role': 'assistant', 'content': 'Saved /srv/current/report.pdf'},
          ],
          readText: (_) async => throw StateError('Unexpected text preview'),
          download: (path) async {
            downloadedPath = path;
            return RemoteFileDownload(
              filename: 'report.pdf',
              bytes: [37, 80, 68, 70],
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Preview report.pdf'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Read PDF'), findsNothing);
      expect(
        find.textContaining('Open this file in a compatible app'),
        findsNothing,
      );
      expect(downloadedPath, '/srv/current/report.pdf');
      expect(calls.first.arguments, {
        'bytes': Uint8List.fromList([37, 80, 68, 70]),
      });
      expect(
        find.textContaining('This PDF could not be displayed'),
        findsOneWidget,
      );
      expect(find.byTooltip('Open in app'), findsOneWidget);
      expect(find.byTooltip('Save or share'), findsOneWidget);
      expect(find.byTooltip('Download'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(calls.last.method, 'close');
      expect(calls.last.arguments, {'documentId': 'from-output'});
      expect(find.byTooltip('Preview report.pdf'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('PDF open uses original download and keeps save/share fallback', (
    tester,
  ) async {
    const channel = MethodChannel(PdfPreviewService.channelName);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'open' => {'documentId': 'doc-open', 'pageCount': 1},
        'render' => Uint8List(0),
        _ => null,
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    RemoteFileDownload? opened;
    String? mime;
    String? path;
    var downloads = 0;
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/report.pdf'},
        ],
        readText: (_) async => throw StateError('Unexpected text preview'),
        download: (value) async {
          downloads++;
          path = value;
          return RemoteFileDownload(
            filename: 'actual.pdf',
            bytes: [37, 80, 68, 70],
          );
        },
        fileDelivery: _FileDelivery((file, type) async {
          opened = file;
          mime = type;
          return false;
        }),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview report.pdf'));
    await tester.pumpAndSettle();
    expect(downloads, 1);
    expect(opened, isNull);
    await tester.tap(find.byTooltip('Open in app'));
    await tester.pumpAndSettle();
    expect(downloads, 1);
    expect(path, '/srv/current/report.pdf');
    expect(opened?.filename, 'actual.pdf');
    expect(opened?.bytes, [37, 80, 68, 70]);
    expect(mime, 'application/pdf');
    expect(
      find.text('No compatible app was found. Use Save or share instead.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Save or share'), findsOneWidget);
  });

  testWidgets('non-.pdf path with PDF MIME opens PdfPreviewScreen directly', (
    tester,
  ) async {
    const channel = MethodChannel(PdfPreviewService.channelName);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'open' => {'documentId': 'extless', 'pageCount': 1},
        'render' => Uint8List(0),
        _ => null,
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    String? downloadedPath;
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/document.txt'},
        ],
        readText: (path) async => RemoteTextPreview(
          path: path,
          text: '',
          language: '',
          mimeType: 'application/pdf',
          binary: true,
          truncated: false,
        ),
        download: (value) async {
          downloadedPath = value;
          return RemoteFileDownload(
            filename: 'document.pdf',
            bytes: [37, 80, 68, 70],
          );
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview document.txt'));
    await tester.pumpAndSettle();
    expect(downloadedPath, '/srv/current/document.txt');
    expect(find.byTooltip('Open in app'), findsOneWidget);
    expect(find.byTooltip('Save or share'), findsOneWidget);
    expect(find.byTooltip('Download'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing preview during download prevents a late app launch', (
    tester,
  ) async {
    final pending = Completer<RemoteFileDownload>();
    var opened = false;
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/report.docx'},
        ],
        readText: (path) async => RemoteTextPreview(
          path: path,
          text: '',
          language: '',
          mimeType:
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
          binary: true,
          truncated: false,
        ),
        download: (_) => pending.future,
        fileDelivery: _FileDelivery((_, _) async {
          opened = true;
          return true;
        }),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview report.docx'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open in app'));
    await tester.pump();
    expect(
      tester
          .widget<ResourceViewerAction>(_viewerAction('Open in app'))
          .onPressed,
      isNull,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    pending.complete(
      RemoteFileDownload(filename: 'report.docx', bytes: [37, 80, 68, 70]),
    );
    await tester.pumpAndSettle();
    expect(opened, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('media playback downloads the original path and exact bytes', (
    tester,
  ) async {
    String? downloadedPath;
    RemoteFileDownload? played;
    String? title;
    String? mimeType;
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/clip.mp4'},
        ],
        readText: (path) async => RemoteTextPreview(
          path: path,
          text: '',
          language: '',
          mimeType: 'video/mp4',
          binary: true,
          truncated: false,
        ),
        download: (path) async {
          downloadedPath = path;
          return RemoteFileDownload(
            filename: 'server-clip.mp4',
            bytes: [1, 2, 3],
          );
        },
        mediaPreview: _MediaPreview((file, value, type) async {
          played = file;
          title = value;
          mimeType = type;
          return true;
        }),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview clip.mp4'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Play media'));
    await tester.pumpAndSettle();

    expect(downloadedPath, '/srv/current/clip.mp4');
    expect(played?.filename, 'server-clip.mp4');
    expect(played?.bytes, orderedEquals([1, 2, 3]));
    expect(title, 'clip.mp4');
    expect(mimeType, 'video/mp4');
    expect(find.byTooltip('Save or share'), findsOneWidget);
  });

  testWidgets('media playback guard blocks duplicates and closed previews', (
    tester,
  ) async {
    var downloads = 0;
    var plays = 0;
    var pending = Completer<RemoteFileDownload>();
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/clip.mp4'},
        ],
        readText: (path) async => RemoteTextPreview(
          path: path,
          text: '',
          language: '',
          mimeType: 'video/mp4',
          binary: true,
          truncated: false,
        ),
        download: (_) {
          downloads++;
          return pending.future;
        },
        mediaPreview: _MediaPreview((_, _, _) async {
          plays++;
          return true;
        }),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview clip.mp4'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Play media'));
    await tester.tap(find.byTooltip('Play media'));
    await tester.pump();
    expect(downloads, 1);
    expect(
      tester
          .widget<ResourceViewerAction>(_viewerAction('Play media'))
          .onPressed,
      isNull,
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    pending.complete(
      RemoteFileDownload(filename: 'server-clip.mp4', bytes: [1, 2, 3]),
    );
    await tester.pumpAndSettle();
    expect(plays, 0);
  });

  testWidgets(
    'authenticated SVG output uses its original path and shared viewer',
    (tester) async {
      String? downloadedPath;
      const source =
          '<svg xmlns="http://www.w3.org/2000/svg"><text>Hi</text></svg>';
      mockPlatformViewsChannel(tester);
      await tester.pumpWidget(
        _screen(
          loadHistory: () async => [
            {'role': 'assistant', 'content': 'Saved /srv/current/chart.svg'},
          ],
          readText: (_) async => throw StateError('Unexpected text preview'),
          download: (path) async {
            downloadedPath = path;
            return RemoteFileDownload(
              filename: 'server-chart.svg',
              bytes: utf8.encode(source),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Preview chart.svg'));
      await tester.pumpAndSettle();

      expect(downloadedPath, '/srv/current/chart.svg');
      expect(find.byType(WebOutputPreview), findsOneWidget);
      expect(find.byType(AndroidView), findsOneWidget);
      expect(find.byTooltip('Save or share'), findsOneWidget);
      await tester.tap(find.byTooltip('Show source'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SourceCodeBlock>(find.byType(SourceCodeBlock)).code,
        source,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('chart.svg'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HTML preview opens rendered full original directly, even when text is truncated',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? downloadedPath;
      const source =
          '<!doctype html><style>p{color:red}</style><p>Full file</p>';
      final nativeCalls = mockPlatformViewsChannel(tester);
      await tester.pumpWidget(
        _screen(
          loadHistory: () async => [
            {'role': 'assistant', 'content': 'Saved /srv/current/page.txt'},
          ],
          readText: (path) async => RemoteTextPreview(
            path: path,
            text: '<p>short preview</p>',
            language: 'html',
            mimeType: 'text/html; charset=utf-8',
            binary: false,
            truncated: true,
          ),
          download: (path) async {
            downloadedPath = path;
            return RemoteFileDownload(
              filename: 'page.html',
              bytes: utf8.encode(source),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Preview page.txt'));
      await tester.pumpAndSettle();
      expect(
        find.text('Preview shortened by Hermes. Save the file to read it all.'),
        findsNothing,
      );
      expect(downloadedPath, '/srv/current/page.txt');
      expect(find.byType(WebOutputPreview), findsOneWidget);
      final create = nativeCalls.singleWhere((call) => call.method == 'create');
      final args = create.arguments as Map;
      expect(
        const StandardMessageCodec().decodeMessage(
          ByteData.sublistView(args['params'] as Uint8List),
        ),
        allOf(
          containsPair('source', source),
          containsPair('dark', false),
          containsPair('format', 'html'),
          containsPair(
            'palette',
            containsPair(
              'accent',
              Theme.of(
                tester.element(find.byType(AndroidView)),
              ).colorScheme.primary.toARGB32(),
            ),
          ),
        ),
      );
      expect(find.byTooltip('Save or share'), findsOneWidget);
      await tester.tap(find.byTooltip('Show source'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SourceCodeBlock>(find.byType(SourceCodeBlock)).code,
        source,
      );
      expect(find.byTooltip('Show HTML'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Chat items'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing HTML preview prevents a late native view', (
    tester,
  ) async {
    var downloads = 0;
    final pending = Completer<RemoteFileDownload>();
    final nativeCalls = mockPlatformViewsChannel(tester);
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/page.html'},
        ],
        readText: (path) async => RemoteTextPreview(
          path: path,
          text: '<p>preview</p>',
          language: 'html',
          mimeType: 'text/html',
          binary: false,
          truncated: false,
        ),
        download: (_) {
          downloads++;
          return pending.future;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview page.html'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(downloads, 1);
    expect(
      find.descendant(
        of: find.byType(HtmlPreviewScreen),
        matching: find.byType(StudioLoading),
      ),
      findsOneWidget,
    );
    expect(find.text('Open HTML'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    expect(downloads, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    pending.complete(
      RemoteFileDownload(
        filename: 'page.html',
        bytes: utf8.encode('<p>full</p>'),
      ),
    );
    await tester.pumpAndSettle();
    expect(nativeCalls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('oversized HTML reports its preview cap before decoding', (
    tester,
  ) async {
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/page.htm'},
        ],
        readText: (path) async => RemoteTextPreview(
          path: path,
          text: '<p>preview</p>',
          language: 'text',
          mimeType: 'text/plain',
          binary: false,
          truncated: true,
        ),
        download: (_) async => RemoteFileDownload(
          filename: 'page.htm',
          bytes: List.filled(WebOutputPreview.maxHtmlSourceLength + 1, 0xff),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview page.htm'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This HTML file is too large to preview. Use Save or share to open it in another app.',
      ),
      findsOneWidget,
    );
    expect(find.byType(WebOutputPreview), findsNothing);
  });

  testWidgets('shows supplied chat outputs and previews the original path', (
    tester,
  ) async {
    String? readPath;
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/notes.md'},
          {
            'role': 'user',
            'content': 'Another chat mentioned /srv/other/report.pdf',
          },
        ],
        download: (_) async => throw StateError('Unexpected download'),
        readText: (path) async {
          readPath = path;
          return _textPreview(path);
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('notes.md'), findsOneWidget);
    expect(find.text('report.pdf'), findsNothing);

    await tester.tap(find.byTooltip('Preview notes.md'));
    await tester.pumpAndSettle();

    expect(readPath, '/srv/current/notes.md');
    expect(find.byType(MarkdownMessageContent), findsOneWidget);
    expect(find.bySubtype<MarkdownBody>(), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Chat items'), findsOneWidget);
    expect(find.text('notes.md'), findsOneWidget);
  });

  testWidgets(
    'markdown preview is formatted without chat chrome and source stays exact',
    (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      const source =
          '# Release notes\n\n**Ready**\n\n![Remote](https://example.com/a.png)';
      await tester.pumpWidget(
        _screen(
          loadHistory: () async => [
            {'role': 'assistant', 'content': 'Saved /srv/current/notes.md'},
          ],
          readText: (path) async => RemoteTextPreview(
            path: path,
            text: source,
            language: 'text',
            mimeType: 'text/plain',
            binary: false,
            truncated: true,
          ),
          download: (_) async => throw StateError('Unexpected download'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Preview notes.md'));
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownMessageContent), findsOneWidget);
      expect(find.bySubtype<MarkdownBody>(), findsOneWidget);
      expect(find.text('Release notes'), findsOneWidget);
      expect(find.text('Hermes'), findsNothing);
      expect(find.byType(ChatInlineImage), findsOneWidget);
      expect(find.byTooltip('Share file'), findsOneWidget);
      expect(find.text('Copy content'), findsNothing);
      expect(find.text('Save or share'), findsNothing);
      await tester.tap(find.byTooltip('Copy content'));
      await tester.pump();
      expect(copied, source);
      expect(
        find.text('Preview shortened by Hermes. Save the file to read it all.'),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Show Raw content'));
      await tester.pump();
      expect(find.byType(MarkdownMessageContent), findsNothing);
      expect(find.text(source), findsOneWidget);
      expect(find.byTooltip('Show formatted content'), findsOneWidget);
      expect(find.byTooltip('Share file'), findsOneWidget);
      expect(find.text('Save or share'), findsNothing);
      await tester.tap(find.byTooltip('Copy content'));
      await tester.pump();
      expect(copied, source);

      await tester.tap(find.byTooltip('Show formatted content'));
      await tester.pump();
      expect(find.byType(MarkdownMessageContent), findsOneWidget);
    },
  );

  testWidgets(
    'markdown preview opens an explicit Hermes file and returns to its source',
    (tester) async {
      final readPaths = <String>[];
      await tester.pumpWidget(
        _screen(
          loadHistory: () async => [
            {'role': 'assistant', 'content': 'Saved /srv/current/notes.md'},
          ],
          readText: (path) async {
            readPaths.add(path);
            if (path == '/srv/current/notes.md') {
              const source =
                  '# Notes\n\n[Open report](/srv/current/report.txt)';
              return RemoteTextPreview(
                path: path,
                text: source,
                language: 'markdown',
                mimeType: 'text/markdown',
                binary: false,
                truncated: false,
              );
            }
            return RemoteTextPreview(
              path: path,
              text: 'Scoped report contents',
              language: 'text',
              mimeType: 'text/plain',
              binary: false,
              truncated: false,
            );
          },
          download: (_) async => throw StateError('Unexpected download'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Preview notes.md'));
      await tester.pumpAndSettle();
      expect(readPaths, ['/srv/current/notes.md']);

      await tester.tap(find.text('Open report', findRichText: true));
      await tester.pumpAndSettle();

      expect(readPaths, ['/srv/current/notes.md', '/srv/current/report.txt']);
      expect(
        tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!.text,
        'Scoped report contents',
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Notes'), findsOneWidget);
      expect(find.text('Open report'), findsOneWidget);
      expect(find.text('Chat items'), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Chat items'), findsOneWidget);
      expect(find.text('notes.md'), findsOneWidget);
    },
  );

  testWidgets('Markdown share icon retains pending and retry behavior', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 780);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final firstDownload = Completer<RemoteFileDownload>();
    var downloads = 0;
    RemoteFileDownload? delivered;
    final file = RemoteFileDownload(
      filename: 'notes.md',
      bytes: utf8.encode('# Notes'),
    );
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/notes.md'},
        ],
        readText: (path) async => RemoteTextPreview(
          path: path,
          text: '# Notes',
          language: 'markdown',
          mimeType: 'text/markdown',
          binary: false,
          truncated: false,
        ),
        download: (path) async {
          expect(path, '/srv/notes.md');
          downloads++;
          return downloads == 1 ? firstDownload.future : file;
        },
        deliver: (value) async {
          delivered = value;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Preview notes.md'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('notes.md')).bottom,
      lessThan(tester.getRect(find.byTooltip('Share file')).top),
    );
    final share = find.byTooltip('Share file');
    IconButton button() => tester.widget<IconButton>(
      find.ancestor(of: share, matching: find.byType(IconButton)).first,
    );
    await tester.tap(share);
    await tester.pump();
    expect(button().onPressed, isNull);
    firstDownload.completeError(StateError('Unavailable'));
    await tester.pumpAndSettle();
    expect(button().onPressed, isNotNull);
    expect(delivered, isNull);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(downloads, 2);
    expect(delivered, same(file));
    expect(button().onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  for (final sample in [
    (language: 'md', mimeType: 'text/plain', binary: false),
    (language: 'text', mimeType: 'text/markdown; charset=utf-8', binary: false),
    (language: 'markdown', mimeType: 'text/plain', binary: true),
  ]) {
    testWidgets('Markdown admission for $sample', (tester) async {
      await tester.pumpWidget(
        _screen(
          loadHistory: () async => [
            {'role': 'assistant', 'content': 'Saved /srv/current/notes.txt'},
          ],
          readText: (path) async => RemoteTextPreview(
            path: path,
            text: '# Heading',
            language: sample.language,
            mimeType: sample.mimeType,
            binary: sample.binary,
            truncated: false,
          ),
          download: (_) async => throw StateError('Unexpected download'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Preview notes.txt'));
      await tester.pumpAndSettle();
      expect(
        find.byType(MarkdownMessageContent),
        sample.binary ? findsNothing : findsOneWidget,
      );
      expect(
        find.byTooltip('Show Raw content'),
        sample.binary ? findsNothing : findsOneWidget,
      );
      if (sample.binary) {
        expect(find.byTooltip('Save or share'), findsOneWidget);
      } else {
        expect(find.text('Heading'), findsOneWidget);
      }
    });
  }

  testWidgets('delivers the downloaded filename and exact bytes', (
    tester,
  ) async {
    String? downloadPath;
    RemoteFileDownload? delivered;
    await tester.pumpWidget(
      _screen(
        loadHistory: () async => [
          {'role': 'assistant', 'content': 'Saved /srv/current/report.pdf'},
        ],
        download: (path) async {
          downloadPath = path;
          return RemoteFileDownload(
            filename: 'server-report.pdf',
            bytes: [0, 1, 127, 255],
          );
        },
        readText: (_) async => throw StateError('Unexpected preview'),
        deliver: (download) async => delivered = download,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Save or share report.pdf'));
    await tester.pumpAndSettle();

    expect(downloadPath, '/srv/current/report.pdf');
    expect(delivered?.filename, 'server-report.pdf');
    expect(delivered?.bytes, orderedEquals([0, 1, 127, 255]));
  });

  testWidgets('shows loading, empty, and failure states', (tester) async {
    final firstLoad = Completer<List<Map<String, dynamic>>>();
    final failedRefresh = Completer<List<Map<String, dynamic>>>();
    var loads = 0;
    await tester.pumpWidget(
      _screen(
        loadHistory: () {
          loads++;
          if (loads == 1) return firstLoad.future;
          if (loads == 2) return failedRefresh.future;
          return Future.value([]);
        },
        download: (_) async => throw StateError('Unexpected download'),
        readText: (_) async => throw StateError('Unexpected preview'),
      ),
    );

    await tester.pump();
    expect(find.byType(StudioLoading), findsOneWidget);
    firstLoad.complete([]);
    await tester.pumpAndSettle();
    expect(
      find.text('No images, files, or links in this chat.'),
      findsOneWidget,
    );

    await pullToRefresh(tester);
    expect(find.bySemanticsLabel('Loading chat items'), findsWidgets);
    failedRefresh.completeError(StateError('Profile unavailable.'));
    await tester.pumpAndSettle();
    expect(find.text('Profile unavailable.'), findsNothing);
    expect(find.textContaining('Check the Hermes connection'), findsOneWidget);
    expect(find.byTooltip('Retry'), findsOneWidget);

    await tester.tap(find.byTooltip('Retry'));
    await tester.pumpAndSettle();
    expect(
      find.text('No images, files, or links in this chat.'),
      findsOneWidget,
    );
    expect(loads, 3);
  });

  testWidgets('reports denied file access on a narrow 200 percent layout', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: ChatOutputsScreen(
            chatTitle: 'Only this chat',
            createSession: () => ChatOutputsSession(
              history: ChatReadingSource(
                read: (offset, _) async => ProfileHistoryPage(
                  'chat',
                  [
                    {
                      'role': 'assistant',
                      'content': 'Saved /srv/current/very-long-report-name.pdf',
                    },
                  ],
                  offset,
                  500,
                  isComplete: true,
                ),
              ),
              download: (_) async =>
                  throw const DashboardHttpException(403, 'fs/download'),
              readText: (_) async => throw StateError('Unexpected preview'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Save or share very-long-report-name.pdf'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Hermes denied access to this file. Ask Hermes for an accessible copy.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
