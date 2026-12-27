import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_model_confirmation.dart';

import 'support/profile_intelligence_fixture.dart';

const _capture = bool.fromEnvironment('CAPTURE_MODEL_CONFIRMATION');
const _frame = Key('confirmation-frame');

void main() {
  setUpAll(() async {
    if (!_capture) return;
    final font = File('build/studio-roboto.ttf');
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
    await loader.load();
  });

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets('reachable actions in ${brightness.name} at $scale text', (
        tester,
      ) async {
        final size = scale == 1 ? const Size(390, 844) : const Size(320, 640);
        const keyboard = 240.0;
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
        addTearDown(tester.view.reset);
        bool? result;
        await tester.pumpWidget(
          RepaintBoundary(
            key: _frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: TextButton(
                      onPressed: () async {
                        result = await showChatModelConfirmation(
                          context,
                          message: ProfileIntelligenceFixture.modelWarning,
                        );
                      },
                      child: const Text('Change model'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        Future<void> open() async {
          result = null;
          await tester.tap(find.text('Change model'));
          await tester.pumpAndSettle();
        }

        await open();
        for (final label in ['Cancel', 'Switch model']) {
          final button = find.byWidgetPredicate(
            (widget) => widget is IconButton && widget.tooltip == label,
          );
          expect(button.hitTestable(), findsOneWidget);
          final rect = tester.getRect(button);
          expect(rect.bottom, lessThanOrEqualTo(size.height - keyboard));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(size.width));
          expect(rect.height, greaterThanOrEqualTo(48));
        }
        expect(tester.takeException(), isNull);
        if (_capture) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(_frame),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final directory = Directory('build/model-confirmation-review')
              ..createSync(recursive: true);
            await File(
              '${directory.path}/${brightness.name}-$scale.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();
        expect(result, isFalse);

        await open();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(result, isFalse);

        await open();
        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(result, isFalse);

        await open();
        await tester.tap(find.byTooltip('Switch model'));
        await tester.pumpAndSettle();
        expect(result, isTrue);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final reduceMotion in [false, true]) {
    testWidgets(
      'async onConfirm holds dialog busy, blocks dismissal, surfaces errors, and closes on retry (reduceMotion: $reduceMotion)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var attempts = 0;
        Completer<void>? gate;
        bool? result;
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: wingTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(disableAnimations: reduceMotion),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () async {
                      result = await showChatModelConfirmation(
                        context,
                        message: ProfileIntelligenceFixture.modelWarning,
                        onConfirm: () {
                          attempts++;
                          gate = Completer<void>();
                          return gate!.future;
                        },
                      );
                    },
                    child: const Text('Change model'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Change model'));
        await tester.pumpAndSettle();
        expect(find.text('Confirm model change'), findsOneWidget);

        await tester.tap(find.byTooltip('Switch model'));
        await tester.pump();
        expect(attempts, 1);
        expect(find.text('Confirm model change'), findsOneWidget);
        final indicator = tester.widget<CircularProgressIndicator>(
          find.byType(CircularProgressIndicator),
        );
        expect(indicator.value, reduceMotion ? 0.75 : isNull);

        // Repeat taps, Back, and outside taps are blocked while busy.
        await tester.tap(find.byTooltip('Switch model'), warnIfMissed: false);
        await tester.binding.handlePopRoute();
        await tester.tapAt(const Offset(4, 4));
        await tester.pump();
        expect(attempts, 1);
        expect(find.text('Confirm model change'), findsOneWidget);

        // Failure settles busy and stays open with inline error.
        gate!.completeError(StateError('Server rejected switch.'));
        await tester.pumpAndSettle();
        expect(find.text('Confirm model change'), findsOneWidget);
        expect(find.text('Server rejected switch.'), findsOneWidget);
        expect(result, isNull);

        // Retry succeeds and closes the dialog.
        await tester.tap(find.byTooltip('Switch model'));
        await tester.pump();
        expect(attempts, 2);
        gate!.complete();
        await tester.pumpAndSettle();
        expect(find.text('Confirm model change'), findsNothing);
        expect(result, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
