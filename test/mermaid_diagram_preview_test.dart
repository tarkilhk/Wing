import 'package:wing/core/models/transcript_message.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/widgets/web_output_preview.dart';
import 'package:wing/core/widgets/markdown_code_block.dart';
import 'package:wing/core/widgets/source_code_block.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'helpers/pump_markdown_widget.dart';

void main() {
  test('only complete non-streaming Mermaid blocks offer rendering', () {
    const source = '```mermaid\ngraph TD\nA --> B\n```';
    final complete =
        splitMarkdownCodeBlocks(source).single as MarkdownCodeBlock;
    expect(complete.previewEnabled, isTrue);
    expect(complete.code, 'graph TD\nA --> B\n');
    expect(
      (splitMarkdownCodeBlocks(source, streaming: true).single
              as MarkdownCodeBlock)
          .previewEnabled,
      isFalse,
    );
    expect(
      (splitMarkdownCodeBlocks('```mermaid\ngraph TD').single
              as MarkdownCodeBlock)
          .previewEnabled,
      isFalse,
    );
  });

  testWidgets('oversized diagrams keep source and copy without a native view', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownCodeBlock(
            language: 'mermaid',
            code: 'A' * (WebOutputPreview.maxMermaidSourceLength + 1),
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<SourceCodeBlock>(find.byType(SourceCodeBlock))
          .headerAction,
      isNull,
    );
    expect(find.byType(SourceCodeBlock), findsOneWidget);
    expect(find.byType(AndroidView), findsNothing);
  });

  testWidgets('diagram opens on tap and returns to chat', (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final nativeCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (call) async {
        nativeCalls.add(call);
        if (call.method == 'create') return 1;
        if (call.method == 'resize') {
          final args = call.arguments as Map;
          return {'width': args['width'], 'height': args['height']};
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      );
    });
    const source = 'graph TD\nA[Plan] --> B[Deliver]\n';
    await tester.pumpMarkdownWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ProfileMessage(
              message: TranscriptMessage.fromRow({
                'role': 'assistant',
                'content': 'A plan\n```mermaid\n$source```',
              }),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(nativeCalls, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.account_tree_outlined));
    await tester.pumpAndSettle();
    final create = nativeCalls.singleWhere((call) => call.method == 'create');
    final args = create.arguments as Map;
    expect(args['viewType'], WebOutputPreview.viewType);
    final params =
        const StandardMessageCodec().decodeMessage(
              ByteData.sublistView(args['params'] as Uint8List),
            )
            as Map<Object?, Object?>;
    expect(params['source'], source);
    expect(params['dark'], isTrue);
    expect(params['format'], 'mermaid');
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.code));
    await tester.pumpAndSettle();
    expect(find.byType(AndroidView), findsNothing);
    expect(find.byType(SourceCodeBlock), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('A plan'), findsOneWidget);
    expect(find.byType(WebOutputPreview), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('complete SVG fences open the shared viewer with exact source', (
    tester,
  ) async {
    final nativeCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (call) async {
        nativeCalls.add(call);
        if (call.method == 'create') return 1;
        if (call.method == 'resize') {
          final args = call.arguments as Map;
          return {'width': args['width'], 'height': args['height']};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );
    const source = '<svg><text>Exact</text></svg>\n';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownCodeBlock(language: 'svg', code: source),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.image_outlined));
    await tester.pumpAndSettle();

    final create = nativeCalls.singleWhere((call) => call.method == 'create');
    final args = create.arguments as Map;
    expect(args['viewType'], WebOutputPreview.viewType);
    final params =
        const StandardMessageCodec().decodeMessage(
              ByteData.sublistView(args['params'] as Uint8List),
            )
            as Map<Object?, Object?>;
    expect(params['source'], source);
    expect(params['dark'], isFalse);
    expect(params['format'], 'svg');
    await tester.tap(find.byIcon(Icons.code));
    await tester.pumpAndSettle();
    expect(find.byType(AndroidView), findsNothing);
    expect(
      tester.widget<SourceCodeBlock>(find.byType(SourceCodeBlock)).code,
      source,
    );
  });

  testWidgets(
    'streaming incomplete and oversized SVG fences stay source-only',
    (tester) async {
      final streaming =
          splitMarkdownCodeBlocks('```svg\n<svg>', streaming: true).single
              as MarkdownCodeBlock;
      final incomplete =
          splitMarkdownCodeBlocks('```svg\n<svg>').single as MarkdownCodeBlock;
      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              streaming,
              MarkdownCodeBlock(
                language: 'svg',
                code: 'x' * (WebOutputPreview.maxSvgSourceLength + 1),
              ),
            ],
          ),
        ),
      );

      expect(streaming.previewEnabled, isFalse);
      expect(incomplete.previewEnabled, isFalse);
      expect(
        tester
            .widgetList<SourceCodeBlock>(find.byType(SourceCodeBlock))
            .every((block) => block.headerAction == null),
        isTrue,
      );
      expect(find.byType(SourceCodeBlock), findsNWidgets(2));
    },
  );
}
