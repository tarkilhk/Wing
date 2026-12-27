import 'package:wing/core/models/transcript_message.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wing/core/widgets/chat_image_preview.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'package:wing/core/widgets/markdown_message_content.dart';
import 'helpers/pump_markdown_widget.dart';
import 'package:wing/core/theme/wing_theme.dart';

const _captureImageZoom = bool.fromEnvironment('CAPTURE_IMAGE_ZOOM');

void main() {
  setUpAll(() async {
    if (!_captureImageZoom) return;
    const directory = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(entry.key)..addFont(
            File(
              '$directory/${entry.value}',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  for (final brightness in const [Brightness.dark]) {
    for (final textScale in const [1.0]) {
      for (final portrait in [false, true]) {
        testWidgets(
          'pinch paints beyond original ${portrait ? 'portrait' : 'landscape'} image bounds ${brightness.name} ${textScale}x',
          (tester) async {
            tester.view.physicalSize = Size(textScale == 1 ? 390 : 320, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final boundary = GlobalKey();
            final source = img.Image(
              width: portrait ? 300 : 600,
              height: portrait ? 900 : 300,
            );
            img.fill(source, color: img.ColorRgb8(230, 110, 30));
            await tester.pumpWidget(
              RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: wingTheme(brightness),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(textScale)),
                    child: child!,
                  ),
                  home: ChatImagePreview(
                    bytes: Uint8List.fromList(img.encodePng(source)),
                    title: 'Zoom reference',
                  ),
                ),
              ),
            );
            final image = find.byType(Image);
            await tester.runAsync(
              () => precacheImage(
                tester.widget<Image>(image).image,
                tester.element(image),
              ),
            );
            await tester.pumpAndSettle();
            final bounds = tester.getRect(image);
            final sample = portrait
                ? Offset(bounds.left - 20, bounds.center.dy)
                : Offset(bounds.center.dx, bounds.top - 20);

            Future<List<int>> pixels(String state) async {
              return (await tester.runAsync(() async {
                final render =
                    boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary;
                final frame = await render.toImage();
                final data = await frame.toByteData();
                final offset =
                    (sample.dy.floor() * frame.width + sample.dx.floor()) * 4;
                final pixel = data!.buffer.asUint8List(offset, 4).toList();
                if (_captureImageZoom) {
                  final png = await frame.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  final file = File(
                    'build/feature-verification/image-zoom/${portrait ? 'portrait' : 'landscape'}-${brightness.name}-$textScale-$state.png',
                  );
                  await file.parent.create(recursive: true);
                  await file.writeAsBytes(png!.buffer.asUint8List());
                }
                frame.dispose();
                return pixel;
              }))!;
            }

            expect(await pixels('fit'), isNot([230, 110, 30, 255]));
            final center = bounds.center;
            final left = await tester.startGesture(
              center - const Offset(30, 0),
              pointer: 1,
            );
            final right = await tester.startGesture(
              center + const Offset(30, 0),
              pointer: 2,
            );
            await tester.pump();
            await left.moveBy(const Offset(-70, 0));
            await right.moveBy(const Offset(70, 0));
            await tester.pump();
            await left.up();
            await right.up();
            await tester.pumpAndSettle();
            expect(await pixels('zoom'), [230, 110, 30, 255]);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('image preview opens on tap and returns to the conversation', (
    tester,
  ) async {
    await tester.pumpMarkdownWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileMessage(
            message: TranscriptMessage.fromRow(const {
              'role': 'assistant',
              'content': '![Result chart](/srv/chart.png)',
            }),
            loadAttachmentImage: (_) async => Uint8List.fromList(
              img.encodePng(img.Image(width: 120, height: 80)),
            ),
          ),
        ),
      ),
    );
    final thumbnail = find.descendant(
      of: find.byType(MarkdownMessageContent),
      matching: find.byType(Image),
    );
    await tester.pump();
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(thumbnail).image,
        tester.element(thumbnail),
      ),
    );
    await tester.pumpAndSettle();
    expect(thumbnail, findsOneWidget);
    await tester.tap(thumbnail);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final original = find.descendant(
      of: find.byType(ChatImagePreview),
      matching: find.byType(Image),
    );
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(original).image,
        tester.element(original),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChatImagePreview), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(
      tester.widget<ChatImagePreview>(find.byType(ChatImagePreview)).bytes,
      isNotNull,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatImagePreview), findsNothing);
    expect(thumbnail, findsOneWidget);
  });

  testWidgets('failed image has an external-open fallback', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: ChatImagePreview(
          bytes: Uint8List.fromList([0, 1, 2, 3]),
          title: 'Result',
          onOpenExternal: () async {
            opened = true;
            return null;
          },
        ),
      ),
    );
    final image = find.byType(Image);
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(image).image,
        tester.element(image),
        onError: (_, _) {},
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be previewed'), findsOneWidget);
    expect(find.text('Open in browser'), findsNothing);
    final recovery = find.descendant(
      of: find.byType(ChatImageViewport),
      matching: find.byTooltip('Open in browser'),
    );
    expect(recovery.hitTestable(), findsOneWidget);
    await tester.tap(recovery);
    expect(opened, isTrue);
  });
  testWidgets('share failure stays anchored and retires when retried', (
    tester,
  ) async {
    var delivery = Completer<String?>();
    await tester.pumpWidget(
      MaterialApp(
        home: ChatImagePreview(
          bytes: Uint8List.fromList(
            img.encodePng(img.Image(width: 16, height: 16)),
          ),
          title: 'Result',
          actionLabel: 'Save or share',
          actionIcon: Icons.share_outlined,
          onOpenExternal: () => delivery.future,
        ),
      ),
    );
    final image = find.byType(Image);
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(image).image,
        tester.element(image),
      ),
    );
    await tester.pumpAndSettle();
    final share = find.byTooltip('Save or share');
    final error = find.text('Could not share this image.');
    final anchor = tester.getRect(share);
    await tester.tap(share);
    await tester.pump();
    expect(find.byTooltip('Preparing image'), findsOneWidget);
    delivery.complete('Could not share this image.');
    await tester.pumpAndSettle();
    expect(error, findsOneWidget);
    expect(tester.getRect(error).top, greaterThan(anchor.bottom));
    expect(tester.getRect(share), anchor);
    delivery = Completer<String?>();
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(error, findsNothing);
    delivery.complete(null);
    await tester.pumpAndSettle();
    expect(share.hitTestable(), findsOneWidget);
  });
}
