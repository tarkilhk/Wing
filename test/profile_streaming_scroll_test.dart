import 'package:wing/core/models/transcript_reading.dart';
import 'support/composer_fixture.dart';
import 'package:wing/core/models/profile_session_key.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/profile_message.dart';

import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'helpers/pump_markdown_widget.dart';
import 'support/profile_history_fixture.dart';
import 'support/profile_test_helpers.dart';

void main({Future<void> Function(WidgetTester, String)? captureFrame}) {
  const capture = bool.fromEnvironment('CAPTURE_STREAMING_SCROLL');
  setUpAll(() async {
    if (!capture) return;
    await loadCaptureFontsFromDir(const {
      'Roboto': ['Roboto-Regular.ttf'],
      'MaterialIcons': ['MaterialIcons-Regular.otf'],
    });
  });

  Future<void> snapshot(WidgetTester tester, String name) async {
    if (captureFrame != null) await captureFrame(tester, name);
    if (!capture) return;
    await captureKeyPng(
      tester,
      const ValueKey('capture'),
      'build/streaming-scroll/$name.png',
    );
  }

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      for (final unseenFinalText in [false, true]) {
        testWidgets('streaming Markdown reading ${brightness.name} $scale '
            'unseen final text=$unseenFinalText', (tester) async {
          if (tester.binding is AutomatedTestWidgetsFlutterBinding) {
            tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
          }
          final fixture = ProfileHistoryFixture();
          final workspace = await createTestProfileWorkspaceController(
            connection: identityTestConnection(),
            connectionIdentity: 'streaming-scroll',
            gatewayFactory: fixture.gateway,
          );
          final controller = workspace.controller;
          final chat = await openFixtureChat(
            controller: controller,
            key: ProfileSessionKey(controller.current!.scope, 'chat-0'),
            title: 'Streaming answer',
          );

          // This render fixture owns a complete synthetic transcript. Adopt it
          // as a passive snapshot instead of retaining the gateway page cursor.
          chat.reading.installSnapshot(
            TranscriptReadingSnapshot(
              historySessionId: chat.reading.historySessionId,
              messages: [
                {'id': 1, 'role': 'user', 'content': 'Explain how this works.'},
              ],
            ),
          );
          chat.reading.updateStreaming(
            List.generate(
              40,
              (i) => 'Paragraph $i: You can read this answer at your own pace.',
            ).join('\n\n'),
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: RepaintBoundary(
                key: const ValueKey('capture'),
                child: Scaffold(
                  body: ListenableBuilder(
                    listenable: controller,
                    builder: (_, _) => buildTestProfileTranscript(
                      controller: controller,
                      chat: chat,
                      messageBuilder: (message) =>
                          ProfileMessage(message: message.message),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.settleMarkdown();
          final list = find.byKey(const ValueKey('profile-transcript'));
          final scroll = tester.widget<ListView>(list).controller!;
          // With no user scrolling, every update stays at the bottom and its
          // newest text is visible, including when the answer exceeds the screen.
          for (var update = 0; update < 5; update++) {
            chat.reading.appendStreaming('\n\nLive update $update');
            markTranscriptBuilderDirty(tester);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 16));
            await tester.settleMarkdown();
            expect(scroll.offset, closeTo(0, 1));
            expect(
              find
                  .text('Live update $update', findRichText: true)
                  .hitTestable(),
              findsOneWidget,
            );
            expect(find.byKey(const ValueKey('jump-to-latest')), findsNothing);
          }
          await snapshot(tester, '${brightness.name}-$scale-following');
          // Read near the beginning; at enlarged text the saved row is offscreen
          // and the streaming message itself must provide the anchor.
          final marker = find.textContaining(
            'Paragraph 4:',
            findRichText: true,
          );
          await Scrollable.ensureVisible(
            tester.element(marker),
            alignment: 0.3,
          );
          await tester.pumpAndSettle();
          final before = tester.getTopLeft(marker).dy;
          await snapshot(tester, '${brightness.name}-$scale-before');
          for (var update = 0; update < 4; update++) {
            chat.reading.appendStreaming(
              '\n\nMore text is arriving at the bottom. ' * 3,
            );
            markTranscriptBuilderDirty(tester);
            await tester.pump();
            expect(tester.getTopLeft(marker).dy, closeTo(before, 1));
            await tester.pump(const Duration(milliseconds: 16));
            expect(tester.getTopLeft(marker).dy, closeTo(before, 1));
            await tester.settleMarkdown();
            expect(tester.getTopLeft(marker).dy, closeTo(before, 1));
            expect(tester.takeException(), isNull);
          }
          await snapshot(tester, '${brightness.name}-$scale-after');
          final finalParagraphs = unseenFinalText
              ? List.generate(
                  6,
                  (index) =>
                      'Final unseen paragraph $index: '
                      'Completion can include text that was never published live.',
                )
              : <String>[];
          // No intermediate pump: the saved source is newer than the last
          // completed live snapshot, so its first frame must use the ready prefix.
          if (finalParagraphs.isNotEmpty) {
            chat.reading.appendStreaming('\n\n${finalParagraphs.join('\n\n')}');
          }
          final finalSource = chat.reading.streaming;
          chat.reading.installSavedHistory([
            ...chat.reading.messages,
            {'id': 2, 'role': 'assistant', 'content': chat.reading.streaming},
          ]);
          await verifyStreamingToSavedAnchor(tester, chat, marker, before);
          expect(
            tester
                .widgetList<MarkdownBody>(find.bySubtype<MarkdownBody>())
                .any((body) => body.data == finalSource),
            isTrue,
          );
          for (final paragraph in finalParagraphs) {
            expect(find.text(paragraph, findRichText: true), findsOneWidget);
          }
          await tester.pumpAndSettle();
          await tester.settleMarkdown();
          expect(tester.getTopLeft(marker).dy, closeTo(before, 1));
          await tester.tap(find.byKey(const ValueKey('jump-to-latest')));
          await tester.pumpAndSettle();
          expect(scroll.offset, closeTo(0, 1));
          chat.reading.updateStreaming(
            'Following resumes after returning to Latest.',
          );
          markTranscriptBuilderDirty(tester);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          await tester.settleMarkdown();
          expect(scroll.offset, closeTo(0, 1));
          expect(
            find.text(chat.reading.streaming, findRichText: true).hitTestable(),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
