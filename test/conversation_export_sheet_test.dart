import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/conversation_export.dart';
import 'package:wing/core/services/chat_reading_source.dart';
import 'package:wing/core/services/conversation_export_session.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/conversation_export_sheet.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'package:wing/core/widgets/studio_loading.dart';

ProfileHistoryPage _page(
  List<Map<String, dynamic>> rows, {
  int offset = 0,
  int limit = 20,
  bool isComplete = true,
}) => ProfileHistoryPage(
  'chat-1',
  rows,
  offset,
  limit,
  isComplete: isComplete,
);

Widget _app({
  required Brightness brightness,
  required ConversationExportSession Function() createSession,
  bool enlarged = false,
  bool reducedMotion = false,
  ValueChanged<ConversationExportOutcome?>? onOutcome,
}) => MaterialApp(
  theme: wingTheme(brightness),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(enlarged ? 2.0 : 1.0),
      disableAnimations: reducedMotion,
    ),
    child: child!,
  ),
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          onPressed: () async {
            final outcome = await showConversationExportSheet(
              context,
              createSession: createSession,
            );
            onOutcome?.call(outcome);
          },
          child: const Text('Open export'),
        ),
      ),
    ),
  ),
);

void main() {
  final metadata = ConversationExportMetadata(
    chatTitle: 'Weekly Planning',
    profileName: 'work',
    exportedAt: DateTime.utc(2026, 10, 18, 12, 0),
  );

  for (final brightness in Brightness.values) {
    for (final enlarged in [false, true]) {
      testWidgets(
        'sheet renders loading, format/tools options, privacy note, and icon-only footer (${brightness.name}, enlarged=$enlarged)',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(enlarged ? 320 : 390, 844);
          addTearDown(tester.view.reset);

          final loadGate = Completer<ProfileHistoryPage>();
          var reads = 0;

          await tester.pumpWidget(
            _app(
              brightness: brightness,
              enlarged: enlarged,
              reducedMotion: enlarged,
              createSession: () => ConversationExportSession(
                source: ChatReadingSource(
                  read: (_, _) {
                    reads++;
                    return loadGate.future;
                  },
                ),
                metadata: metadata,
                shareFile: (_, {subject, mimeType}) async {},
                saveFile: (_) async => true,
              ),
            ),
          );

          await tester.tap(find.text('Open export'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump();

          expect(find.text('Export chat'), findsOneWidget);
          expect(find.text('Weekly Planning'), findsOneWidget);
          expect(find.byType(StudioLoading), findsOneWidget);

          // Icon-only 48x48 footer controls; no visible action text beside icons.
          for (final tooltip in [
            'Cancel',
            'Save to device',
            'Share conversation',
          ]) {
            final finder = find.byTooltip(tooltip);
            expect(finder, findsOneWidget);
            final size = tester.getSize(finder);
            expect(size.width, greaterThanOrEqualTo(48));
            expect(size.height, greaterThanOrEqualTo(48));
          }
          expect(find.text('Cancel'), findsNothing);
          expect(find.text('Save'), findsNothing);
          expect(find.text('Share'), findsNothing);

          // Complete load.
          loadGate.complete(
            _page([
              {'id': 1, 'role': 'user', 'content': 'Hello'},
              {
                'id': 2,
                'role': 'tool',
                'tool_name': 'search_web',
                'summary': 'Found docs',
              },
              {'id': 3, 'role': 'assistant', 'content': 'Hi there'},
            ]),
          );
          await tester.pumpAndSettle();

          expect(find.byType(StudioLoading), findsNothing);
          expect(find.textContaining('2 messages'), findsOneWidget);
          expect(
            find.text(
              'Excludes private/secret prompts, approval tokens, auth headers, credentials, and unsent drafts.',
            ),
            findsOneWidget,
          );

          // Toggle format and tool summaries with zero additional network calls.
          await tester.ensureVisible(
            find.byKey(const Key('conversation-export-format-plain-text')),
          );
          await tester.tap(
            find.byKey(const Key('conversation-export-format-plain-text')),
          );
          await tester.pump();
          await tester.ensureVisible(
            find.byKey(const Key('conversation-export-tools-toggle')),
          );
          await tester.tap(
            find.byKey(const Key('conversation-export-tools-toggle')),
          );
          await tester.pump();

          expect(reads, 1);
          expect(find.textContaining('1 tool'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'save and share show in-button progress through settlement, respect reduced motion, and pop on success',
    (tester) async {
      final saveGate = Completer<bool>();
      final shareGate = Completer<void>();
      ConversationExportOutcome? result;

      await tester.pumpWidget(
        _app(
          brightness: Brightness.dark,
          reducedMotion: true,
          onOutcome: (outcome) => result = outcome,
          createSession: () => ConversationExportSession(
            source: ChatReadingSource(
              read: (_, _) async => _page([
                {'id': 1, 'role': 'user', 'content': 'Ship it'},
              ]),
            ),
            metadata: metadata,
            saveFile: (_) => saveGate.future,
            shareFile: (_, {subject, mimeType}) => shareGate.future,
          ),
        ),
      );

      await tester.tap(find.text('Open export'));
      await tester.pumpAndSettle();

      // Tap Save: indicator appears inside Save button with value 0.75 under reduced motion.
      await tester.tap(find.byKey(const Key('conversation-export-save')));
      await tester.pump();

      final saveProgress = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: find.byKey(const Key('conversation-export-save')),
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(saveProgress.value, 0.75);
      expect(
        find.descendant(
          of: find.byKey(const Key('conversation-export-share')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );

      // Cancelling file picker settles progress and keeps sheet open with no error.
      saveGate.complete(false);
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(StudioError), findsNothing);
      expect(find.text('Export chat'), findsOneWidget);

      // Tap Share: indicator appears inside Share button, then pops with shared.
      await tester.tap(find.byKey(const Key('conversation-export-share')));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('conversation-export-share')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );

      shareGate.complete();
      await tester.pumpAndSettle();
      expect(result, ConversationExportOutcome.shared);
      expect(find.text('Export chat'), findsNothing);
    },
  );

  testWidgets('surfaces retry notice on load failure and recovers on retry', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      _app(
        brightness: Brightness.light,
        createSession: () => ConversationExportSession(
          source: ChatReadingSource(
            read: (_, _) async {
              attempts++;
              if (attempts == 1) throw StateError('network down');
              return _page([
                {'id': 1, 'role': 'assistant', 'content': 'Back online'},
              ]);
            },
          ),
          metadata: metadata,
          saveFile: (_) async => true,
          shareFile: (_, {subject, mimeType}) async {},
        ),
      ),
    );

    await tester.tap(find.text('Open export'));
    await tester.pumpAndSettle();

    expect(find.byType(StudioRetryNotice), findsOneWidget);
    await tester.tap(find.byTooltip('Retry'));
    await tester.pumpAndSettle();

    expect(find.byType(StudioRetryNotice), findsNothing);
    expect(find.textContaining('1 message'), findsOneWidget);
  });
}
