import 'dart:async';

import 'helpers/pump_markdown_widget.dart';
import 'support/test_harness_helpers.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/block_reusing_markdown_body.dart';
import 'package:wing/core/widgets/deliverable_attachment.dart';
import 'package:wing/core/widgets/markdown_message_content.dart';
import 'package:wing/core/widgets/profile_message.dart';

Widget _host(
  Widget child, {
  double width = 390,
  double scale = 1,
}) => MaterialApp(
  themeAnimationDuration: Duration.zero,
  theme: ThemeData.light(),
  home: MediaQuery(
    data: MediaQueryData(
      size: Size(width, 800),
      textScaler: TextScaler.linear(scale),
    ),
    child: Scaffold(
      body: SingleChildScrollView(
        child: SizedBox(width: width, child: child),
      ),
    ),
  ),
);

void main() {
  const capture = bool.fromEnvironment('CAPTURE_BLOCKQUOTE_COPY');
  setUpAll(() async {
    if (capture) await loadSdkTestFonts();
  });

  testWidgets('1200-word message retains closed prose widgets and elements', (
    tester,
  ) async {
    final paragraphs = List.generate(
      20,
      (p) => List.generate(60, (w) => 'word${p}_$w').join(' '),
    );
    var retained = 0;
    var created = 0;
    for (var p = 0; p < paragraphs.length; p++) {
      for (var words = 12; words <= 60; words += 12) {
        final before = tester
            .widgetList<SelectableText>(find.byType(SelectableText))
            .toList();
        final elements = {
          for (final widget in before)
            widget: tester.element(find.byWidget(widget)),
        };
        final text = [
          ...paragraphs.take(p),
          paragraphs[p].split(' ').take(words).join(' '),
        ].join('\n\n');
        await tester.pumpMarkdownWidget(
          _host(MarkdownMessageContent(data: text, streaming: true)),
        );
        final after = tester
            .widgetList<SelectableText>(find.byType(SelectableText))
            .toList();
        for (var index = 0; index < after.length; index++) {
          if (index < before.length && identical(before[index], after[index])) {
            expect(
              tester.element(find.byWidget(after[index])),
              same(elements[before[index]]),
            );
            retained++;
          } else {
            created++;
          }
        }
      }
    }
    expect(retained, 950);
    expect(created, 100);
    final finalText = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((widget) => widget.textSpan!.toPlainText())
        .join('\n\n');
    expect(finalText, paragraphs.join('\n\n'));
    expect(finalText.split(RegExp(r'\s+')), hasLength(1200));
    expect(tester.takeException(), isNull);
  });

  testWidgets('nonempty selection survives growth in another paragraph', (
    tester,
  ) async {
    await tester.pumpMarkdownWidget(
      _host(const MarkdownMessageContent(data: 'A completed paragraph.')),
    );
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    final element = tester.element(find.byWidget(text));
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byWidget(text),
        matching: find.byType(EditableText),
      ),
    );
    const selection = TextSelection(baseOffset: 2, extentOffset: 11);
    editable.userUpdateTextEditingValue(
      editable.widget.controller.value.copyWith(selection: selection),
      SelectionChangedCause.longPress,
    );
    await tester.pump();
    expect(editable.widget.controller.selection, selection);
    expect(selection.textInside(editable.widget.controller.text), 'completed');
    await tester.pumpMarkdownWidget(
      _host(
        const MarkdownMessageContent(
          data: 'A completed paragraph.\n\nThe next paragraph starts.',
          streaming: true,
        ),
      ),
    );
    expect(tester.widget<SelectableText>(find.byWidget(text)), same(text));
    expect(tester.element(find.byWidget(text)), same(element));
    expect(editable.mounted, isTrue);
    expect(editable.widget.controller.selection, selection);
    expect(selection.textInside(editable.widget.controller.text), 'completed');
    expect(tester.takeException(), isNull);
  });

  testWidgets('streamed tables retain formatted cells and reference links', (
    tester,
  ) async {
    const prefix = 'Stable paragraph.\n\n';
    const header = '| Name | |\n';
    const body =
        '| --- | --- |\n| **Quarterly planning** | `review` [Report][r] |';
    final calls = <String?>[];
    Widget content(String source) => _host(
      BlockReusingMarkdownBody(
        data: source,
        selectable: true,
        onTapLink: (_, href, _) => calls.add(href),
      ),
      width: 240,
      scale: 2,
    );
    await tester.pumpMarkdownWidget(content('$prefix$header'));
    final stable = tester.element(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            widget.textSpan?.toPlainText() == 'Stable paragraph.',
      ),
    );
    await tester.pumpMarkdownWidget(
      content('$prefix$header$body\n\n[r]: https://example.test/report'),
    );
    expect(
      tester.element(
        find.byWidgetPredicate(
          (widget) =>
              widget is SelectableText &&
              widget.textSpan?.toPlainText() == 'Stable paragraph.',
        ),
      ),
      same(stable),
    );
    expect(find.byType(Table), findsOneWidget);
    await tester.tap(find.byTooltip('Read as stacked rows'));
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsNothing);
    expect(find.text('Column 2'), findsOneWidget);
    void verifyCells() {
      final spans = <TextSpan>[];
      for (final text in tester.widgetList<SelectableText>(
        find.byType(SelectableText),
      )) {
        text.textSpan!.visitChildren((span) {
          if (span is TextSpan) spans.add(span);
          return true;
        });
      }
      expect(
        spans
            .singleWhere((span) => span.text == 'Quarterly planning')
            .style
            ?.fontWeight,
        FontWeight.bold,
      );
      expect(
        spans.singleWhere((span) => span.text == 'review').style?.fontFamily,
        isNotNull,
      );
      final link = spans
          .singleWhere((span) => span.text == 'Report')
          .recognizer;
      expect(link, isA<TapGestureRecognizer>());
      (link! as TapGestureRecognizer).onTap!();
      expect(calls.last, 'https://example.test/report');
    }

    verifyCells();
    await tester.tap(find.byTooltip('Read as table'));
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    verifyCells();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'late reference invalidates affected prose while stable prefix survives',
    (tester) async {
      await tester.pumpMarkdownWidget(
        _host(const MarkdownMessageContent(data: 'Stable\n\n[Report][r]')),
      );
      final before = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .toList();
      await tester.pumpMarkdownWidget(
        _host(
          const MarkdownMessageContent(
            data: 'Stable\n\n[Report][r]\n\n[r]: https://example.test',
          ),
        ),
      );
      final after = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .toList();
      expect(after.first, same(before.first));
      expect(after.last, isNot(same(before.last)));
      expect(after.last.textSpan!.toPlainText(), 'Report');
    },
  );

  testWidgets(
    'retained link uses current callback and removal disposes cleanly',
    (tester) async {
      final key = GlobalKey();
      final calls = <String>[];
      await tester.pumpMarkdownWidget(
        _host(
          BlockReusingMarkdownBody(
            key: key,
            data: '[Link](https://example.test)\n\nTail',
            selectable: true,
            onTapLink: (_, _, _) => calls.add('old'),
          ),
        ),
      );
      final text = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .first;
      TapGestureRecognizer? link;
      text.textSpan!.visitChildren((span) {
        if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
          link = span.recognizer! as TapGestureRecognizer;
        }
        return true;
      });
      expect(link, isNotNull);
      await tester.pumpMarkdownWidget(
        _host(
          BlockReusingMarkdownBody(
            key: key,
            data: '[Link](https://example.test)\n\nLonger tail',
            selectable: true,
            onTapLink: (_, _, _) => calls.add('new'),
          ),
        ),
      );
      expect(
        tester.widgetList<SelectableText>(find.byType(SelectableText)).first,
        same(text),
      );
      link!.onTap!();
      expect(calls, ['new']);
      await tester.pumpMarkdownWidget(
        _host(
          BlockReusingMarkdownBody(key: key, data: 'No link', selectable: true),
        ),
      );
      // A disposed recognizer may retain its onTap field; its pointer tracker is
      // disposed. Verify teardown has no framework error rather than invoke it.
      await tester.pumpMarkdownWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('deliverable retains stable callbacks and updates its owner', (
    tester,
  ) async {
    final calls = <String>[];
    MarkdownMessageContent content(String owner, String tail) =>
        MarkdownMessageContent(
          data: '[Report](/srv/report.md)\n\n$tail',
          deliverables: true,
          onOpenRemoteFile: (_) async {
            calls.add('$owner open');
          },
          onDownloadRemoteFile: (_) async {
            calls.add('$owner download');
            return false;
          },
        );
    final initial = content('old', 'Tail');
    await tester.pumpMarkdownWidget(_host(initial));
    final attachment = tester.widget<DeliverableAttachment>(
      find.byType(DeliverableAttachment),
    );
    final element = tester.element(find.byType(DeliverableAttachment));
    await tester.pumpMarkdownWidget(
      _host(
        MarkdownMessageContent(
          data: '[Report](/srv/report.md)\n\nLonger tail',
          deliverables: true,
          onOpenRemoteFile: initial.onOpenRemoteFile,
          onDownloadRemoteFile: initial.onDownloadRemoteFile,
        ),
      ),
    );
    expect(
      tester.widget<DeliverableAttachment>(find.byType(DeliverableAttachment)),
      same(attachment),
    );
    expect(tester.element(find.byType(DeliverableAttachment)), same(element));
    await tester.pumpMarkdownWidget(_host(content('new', 'Longer tail')));
    expect(
      tester.widget<DeliverableAttachment>(find.byType(DeliverableAttachment)),
      isNot(same(attachment)),
    );
    expect(tester.element(find.byType(DeliverableAttachment)), same(element));
    await tester.tap(find.byTooltip('Open preview'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Download'));
    await tester.pumpAndSettle();
    expect(calls, ['new open', 'new download']);
  });

  test('markdownBlockquoteCopyText preserves structure without quote markers', () {
    const source = '''
> ### Subject line
>
> First **bold** paragraph with `code`, a [link](https://example.test) and a hard break  
> second line.
>
> - First bullet
>   - Nested bullet
> - [x] Done task
> - [ ] Open task
>
> 3. Third item
> 4. Fourth item
>
> > Nested quote paragraph.
>
> | Material | Lead time |
> | --- | --- |
> | Birch | 2 weeks |
''';
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parseLines(source.trim().split('\n'));
    final blockquote = nodes.single as md.Element;
    expect(
      markdownBlockquoteCopyText(blockquote),
      'Subject line\n\n'
      'First bold paragraph with code, a link and a hard break\nsecond line.\n\n'
      '- First bullet\n'
      '  - Nested bullet\n'
      '- [x] Done task\n'
      '- [ ] Open task\n\n'
      '3. Third item\n'
      '4. Fourth item\n\n'
      'Nested quote paragraph.\n\n'
      'Material\tLead time\n'
      'Birch\t2 weeks',
    );
  });

  testWidgets('blockquote copy button copies each quote independently', (
    tester,
  ) async {
    final copied = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    const reply = '''
### 3. What I'd reply to Woodform

I would leave them free to choose the finishing method.

> Hi, thanks for getting back to me!
>
> Yes, matt black on both faces and all edges, including inside the cut-outs.
>
> Thank you!

### 4. What I'd reply to HomeShake

I'd negotiate rather than dismiss them.

> Hi, thank you for the quotation.
>
> Could you confirm the delivery cost?
''';

    await tester.pumpMarkdownWidget(
      _host(const MarkdownMessageContent(data: reply)),
    );

    final buttons = find.byTooltip('Copy quote');
    expect(buttons, findsNWidgets(2));
    expect(find.text('Copy quote'), findsNothing);

    await tester.tap(buttons.first);
    await tester.pump();
    expect(copied, [
      'Hi, thanks for getting back to me!\n\n'
          'Yes, matt black on both faces and all edges, including inside the cut-outs.\n\n'
          'Thank you!',
    ]);
    expect(find.byIcon(Icons.check), findsOneWidget);

    await tester.tap(buttons.last);
    await tester.pump();
    expect(copied.last, 'Hi, thank you for the quotation.\n\nCould you confirm the delivery cost?');
    expect(find.byIcon(Icons.check), findsNWidgets(2));

    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.byIcon(Icons.copy_outlined), findsNWidgets(2));
  });

  testWidgets(
    'blockquote copy shows held progress, blocks repeats, honors reduced motion and recovers on error',
    (tester) async {
      Completer<void>? pending;
      var failNext = false;
      var writes = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          writes++;
          if (failNext) {
            failNext = false;
            throw PlatformException(code: 'clipboard_error');
          }
          if (pending case final active?) {
            await active.future;
          }
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      Widget buildApp(String data, {bool reducedMotion = false}) => MaterialApp(
        theme: wingTheme(Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reducedMotion,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: MarkdownMessageContent(data: data),
          ),
        ),
      );

      pending = Completer<void>();
      await tester.pumpMarkdownWidget(
        buildApp('> First line\n>\n> Second line', reducedMotion: true),
      );

      final button = find.byTooltip('Copy quote');
      await tester.tap(button);
      await tester.pump();

      final progress = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(progress.value, 0.75);
      expect(progress.semanticsLabel, 'Copying quote');
      expect(writes, 1);

      // Repeat tap while pending is ignored.
      await tester.tap(button);
      await tester.pump();
      expect(writes, 1);

      pending.complete();
      pending = null;
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.check), findsOneWidget);

      // Updating the quote text resets the confirmed check icon.
      await tester.pumpMarkdownWidget(
        buildApp('> First line\n>\n> Updated line', reducedMotion: true),
      );
      expect(find.byIcon(Icons.check), findsNothing);

      // Clipboard failure surfaces an anchored error and allows retry.
      failNext = true;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.text('Could not copy quote. Try again.'), findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Could not copy quote. Try again.'), findsNothing);
      expect(find.byIcon(Icons.check), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      expect(find.byIcon(Icons.check), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in const [Brightness.dark, Brightness.light]) {
    for (final enlarged in const [false, true]) {
      final label = '${brightness.name}-${enlarged ? 'enlarged' : 'normal'}';
      testWidgets('blockquote copy layout fits $label in ProfileMessage', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(enlarged ? 320 : 390, 844);
        addTearDown(tester.view.reset);

        const sample = '''
### 3. What I'd reply to Woodform

I would leave them free to choose the most economical finishing method.

> Hi, thanks for getting back to me!
>
> Yes, matt black on both faces and all edges, including inside the cut-outs, with no exposed plywood.
>
> Matching black edge banding isn't specifically required. I'm happy with whichever finishing method you recommend for a smooth, durable, uniform matt black finish.
>
> Thank you!

### 4. Short callout

> Quick note to keep the tolerance explicit.
''';
        await tester.pumpMarkdownWidget(
          RepaintBoundary(
            key: const Key('blockquote-capture'),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(enlarged ? 2 : 1),
                ),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: ProfileMessage(
                    message: TranscriptMessage.fromRow(const {
                      'role': 'assistant',
                      'content': sample,
                    }),
                    showCopyHeader: false,
                  ),
                ),
              ),
            ),
          ),
        );

        final buttons = find.byTooltip('Copy quote');
        expect(buttons, findsNWidgets(2));
        for (var i = 0; i < 2; i++) {
          final rect = tester.getRect(buttons.at(i));
          expect(rect.height, greaterThanOrEqualTo(48));
          expect(rect.width, greaterThanOrEqualTo(44));
          expect(rect.right, lessThanOrEqualTo(enlarged ? 320 : 390));
        }

        if (enlarged) {
          await tester.ensureVisible(buttons.first);
          await tester.pumpAndSettle();
        }
        await captureBoundaryPng(
          tester,
          enabled: capture,
          key: const Key('blockquote-capture'),
          outputPath: 'build/design-previews/blockquote-copy/$label.png',
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
