import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';

void main() {
  testWidgets(
    'StudioOperationBanner pulses while running without a progress ring, pauses for review, settles to auto-dismissing green, and honors reduced motion',
    (tester) async {
      final controller = StudioOperationController();
      addTearDown(controller.dispose);
      var dismissedCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StudioOperationBanner.controlled(controller: controller),
              ],
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      // Start: immediate frame-0 pulsing card, zero CircularProgressIndicator.
      controller.start(
        title: 'Switching to GitHub main…',
        detail: 'Reinstalling wing from GitHub main',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('studio-operation-pulse-box')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      final pulseFinder = find.byKey(const ValueKey('studio-operation-pulse-box'));
      final startDeco =
          tester.widget<DecoratedBox>(pulseFinder).decoration as BoxDecoration;
      await tester.pump(const Duration(milliseconds: 800));
      final peakDeco =
          tester.widget<DecoratedBox>(pulseFinder).decoration as BoxDecoration;
      expect(peakDeco.color, isNot(equals(startDeco.color)));
      expect(peakDeco.border, isNot(equals(startDeco.border)));

      // Pause: static amber warning state.
      controller.pause(
        title: 'Review required',
        detail: 'Waiting for your confirmation',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('studio-operation-settled-box')),
        findsOneWidget,
      );
      expect(find.text('Review required'), findsOneWidget);

      // Succeed: steady green confirmation with inline check, auto-dismisses after 5s.
      controller.succeed(
        title: 'Switched to GitHub main',
        detail: 'Now tracking GitHub main (v0.6.2).',
        onDismissed: () => dismissedCount++,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Switched to GitHub main'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsOneWidget);
      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);
      expect(dismissedCount, 1);

      // Fail: never auto-dismisses, stays until manually dismissed.
      controller.fail(
        title: 'Switch failed',
        detail: 'Remote repository unreachable.',
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Switch failed'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('studio-operation-dismiss')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      // Reduced motion: stays static while running and snaps without errors.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();

      controller.start(title: 'Updating plugin…', detail: 'Checking source');
      await tester.pump();
      final rmBox = find.byKey(const ValueKey('studio-operation-pulse-box'));
      final rmDeco1 = tester.widget<AnimatedContainer>(rmBox).decoration;
      await tester.pump(const Duration(milliseconds: 800));
      final rmDeco2 = tester.widget<AnimatedContainer>(rmBox).decoration;
      expect(rmDeco2, equals(rmDeco1));

      controller.clear();
      await tester.pump();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'StudioOperationBanner singleLineTitle fills banner width on one line and truncates with ellipsis without wrapping',
    (tester) async {
      final controller = StudioOperationController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    StudioOperationBanner.controlled(controller: controller),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      controller.start(
        title: 'Short line',
        singleLineTitle: true,
        trackElapsed: false,
      );
      await tester.pump();
      await tester.pump(WingMotion.standard);

      final shortRect = tester.getRect(
        find.byKey(const ValueKey('studio-operation-pulse-box')),
      );
      final shortTextRect = tester.getRect(find.text('Short line'));

      const longLine =
          'Installing collected packages: hermes-agent, anthropic, httpx, pydantic, uvicorn, websockets, fastmcp';
      controller.start(
        title: longLine,
        singleLineTitle: true,
        trackElapsed: false,
      );
      await tester.pump();

      final textWidget = tester.widget<Text>(find.text(longLine));
      expect(textWidget.maxLines, 1);
      expect(textWidget.softWrap, isFalse);
      expect(textWidget.overflow, TextOverflow.ellipsis);

      final longRect = tester.getRect(
        find.byKey(const ValueKey('studio-operation-pulse-box')),
      );
      final longTextRect = tester.getRect(find.text(longLine));
      expect(longRect.height, closeTo(shortRect.height, 0.5));
      expect(longTextRect.height, closeTo(shortTextRect.height, 0.5));
      expect(longTextRect.width, closeTo(longRect.width - WingSpacing.md * 2, 2.0));
      expect(tester.takeException(), isNull);
    },
  );
}
