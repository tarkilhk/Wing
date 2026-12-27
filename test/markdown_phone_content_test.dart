import 'package:wing/core/models/transcript_message.dart';
import 'helpers/pump_markdown_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/widgets/adaptive_markdown_table.dart';
import 'package:wing/core/widgets/markdown_message_content.dart';
import 'package:wing/core/widgets/profile_message.dart';

void main() {
  for (final grid in [true, false]) {
    testWidgets(
      'table keeps explicit ${grid ? 'grid' : 'rows'} during message updates',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const small = '| A | B |\n| --- | --- |\n| a | b |';
        const wide =
            '$small\n'
            '| A longer value arriving in the chat | Another long value |';
        var source = grid ? small : wide;
        var streaming = true;
        var nextMessage = false;
        late StateSetter update;
        await tester.pumpMarkdownWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: StatefulBuilder(
                  builder: (context, setState) {
                    update = setState;
                    return Column(
                      children: [
                        MarkdownMessageContent(
                          data: source,
                          streaming: streaming,
                        ),
                        if (nextMessage)
                          const MarkdownMessageContent(data: 'Next reply.'),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
        final label = grid ? 'Read as table' : 'Read as stacked rows';
        await tester.tap(find.byTooltip(label));
        await tester.pump();
        final tableState = tester.state(find.byType(AdaptiveMarkdownTable));
        void expectSelection() {
          expect(
            tester.state(find.byType(AdaptiveMarkdownTable)),
            same(tableState),
          );
          expect(
            tester
                .widget<IconButton>(
                  find.widgetWithIcon(
                    IconButton,
                    grid
                        ? Icons.table_chart_outlined
                        : Icons.view_agenda_outlined,
                  ),
                )
                .isSelected,
            isTrue,
          );
          expect(find.byType(Table), grid ? findsOneWidget : findsNothing);
          expect(tester.takeException(), isNull);
        }

        expectSelection();
        // New content changes whether the table fits. It must not
        // override an explicit selection in either direction.
        update(() => source = grid ? wide : small);
        await tester.pump();
        await tester.settleMarkdown();
        expectSelection();
        update(() {
          streaming = false;
          nextMessage = true;
        });
        await tester.pump();
        await tester.settleMarkdown();
        expectSelection();
        // The most recent explicit choice also survives later updates.
        final otherLabel = grid ? 'Read as stacked rows' : 'Read as table';
        await tester.tap(find.byTooltip(otherLabel));
        await tester.pump();
        update(() => source = grid ? small : wide);
        await tester.pump();
        await tester.settleMarkdown();
        expect(
          tester
              .widget<IconButton>(
                find.widgetWithIcon(
                  IconButton,
                  grid
                      ? Icons.view_agenda_outlined
                      : Icons.table_chart_outlined,
                ),
              )
              .isSelected,
          isTrue,
        );
        expect(find.byType(Table), grid ? findsNothing : findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'saved user attachments display the prompt without expanded context',
    (tester) async {
      await tester.pumpMarkdownWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileMessage(
              message: TranscriptMessage.fromRow({
                'role': 'user',
                'content':
                    '@file:notes.txt\n\nRead the marker.\n\n'
                    '--- Attached Context ---\n\n'
                    '📄 @file:notes.txt\n```\nPRIVATE FILE BODY\n```',
              }),
            ),
          ),
        ),
      );
      expect(find.text('Read the marker.'), findsOneWidget);
      expect(find.text('notes.txt'), findsOneWidget);
      expect(find.text('TXT'), findsOneWidget);
      expect(find.textContaining('PRIVATE FILE BODY'), findsNothing);
    },
  );
}
