import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/saved_prompt_edit_sheet.dart';
import 'package:wing/core/widgets/studio_error.dart';

void main() {
  Future<void> openSheet(
    WidgetTester tester, {
    required String initialText,
    required int Function() laterTurns,
    required bool Function() canEdit,
    required SavedPromptEditSubmit onSubmit,
    bool Function()? turnOngoing,
    String? Function()? errorMessage,
    Listenable? listenable,
    Brightness brightness = Brightness.light,
    double textScale = 1.0,
    Size surfaceSize = const Size(390, 844),
    double keyboardHeight = 0,
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Earlier conversation message'),
              ),
              const Spacer(),
              Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showSavedPromptEditSheet(
                    context,
                    initialText: initialText,
                    laterTurns: laterTurns,
                    canEdit: canEdit,
                    turnOngoing: turnOngoing,
                    onSubmit: onSubmit,
                    errorMessage: errorMessage,
                    listenable: listenable,
                  ),
                  child: const Text('Open edit sheet'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open edit sheet'));
    await tester.pumpAndSettle();
  }

  testWidgets('updates copy reactively for ongoing vs finished turns', (
    tester,
  ) async {
    final notifier = ValueNotifier<int>(0);
    addTearDown(notifier.dispose);
    var ongoing = true;

    await openSheet(
      tester,
      initialText: 'Original prompt',
      laterTurns: () => notifier.value,
      canEdit: () => true,
      turnOngoing: () => ongoing,
      listenable: notifier,
      onSubmit: (_, {required expectedLaterTurns}) async => true,
    );

    expect(
      find.text(
        'Stops the current reply, replaces this message, and runs it again.',
      ),
      findsOneWidget,
    );

    notifier.value = 2;
    await tester.pump();
    expect(
      find.text(
        'Stops the current reply, replaces this message, and removes 2 later user turns and their answers before running it again.',
      ),
      findsOneWidget,
    );

    ongoing = false;
    notifier.value = 0;
    await tester.pump();
    expect(
      find.text(
        'Resending replaces this message. '
        'This answer is replaced and the prompt runs again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'leaves upper conversation visible, validates draft, and updates revision impact reactively',
    (tester) async {
      final notifier = ValueNotifier<int>(0);
      addTearDown(notifier.dispose);
      var editable = true;
      (String, int)? submitted;

      await openSheet(
        tester,
        initialText: 'Original prompt',
        laterTurns: () => notifier.value,
        canEdit: () => editable,
        listenable: notifier,
        onSubmit: (text, {required expectedLaterTurns}) async {
          submitted = (text, expectedLaterTurns);
          return true;
        },
      );

      final sheetFinder = find.byKey(const ValueKey('saved-message-edit-sheet'));
      expect(sheetFinder, findsOneWidget);
      final sheetRect = tester.getRect(sheetFinder);
      final earlierRect = tester.getRect(
        find.text('Earlier conversation message'),
      );
      expect(sheetRect.top, greaterThan(earlierRect.bottom));

      expect(
        find.text(
          'Resending replaces this message. '
          'This answer is replaced and the prompt runs again.',
        ),
        findsOneWidget,
      );

      // Update listenable to 2 later turns.
      notifier.value = 2;
      await tester.pump();
      expect(
        find.text(
          'Resending replaces this message. '
          'This removes 2 later user turns and their answers, then runs this prompt again.',
        ),
        findsOneWidget,
      );

      final confirmButtonFinder = find.ancestor(
        of: find.byTooltip('Replace message and resend'),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(confirmButtonFinder).onPressed, isNull);
      expect(
        find.descendant(
          of: confirmButtonFinder,
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );

      final inputFinder = find.byKey(const ValueKey('saved-message-edit-input'));
      await tester.enterText(inputFinder, '   ');
      await tester.pump();
      expect(tester.widget<IconButton>(confirmButtonFinder).onPressed, isNull);

      await tester.enterText(inputFinder, 'Updated prompt');
      await tester.pump();
      expect(
        tester.widget<IconButton>(confirmButtonFinder).onPressed,
        isNotNull,
      );

      // If availability drops mid-edit, submit disables immediately.
      editable = false;
      notifier.value = 1;
      await tester.pump();
      expect(tester.widget<IconButton>(confirmButtonFinder).onPressed, isNull);
      expect(
        find.text(
          'Resending replaces this message. '
          'This removes 1 later user turn and their answers, then runs this prompt again.',
        ),
        findsOneWidget,
      );

      editable = true;
      notifier.value = 1;
      notifier.notifyListeners();
      await tester.pump();
      await tester.tap(confirmButtonFinder);
      await tester.pumpAndSettle();

      expect(submitted, ('Updated prompt', 1));
      expect(sheetFinder, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'shows loading indicator, blocks PopScope while submitting, and recovers on failure',
    (tester) async {
      final firstAttempt = Completer<bool>();
      var attemptCount = 0;
      String? runtimeError;

      await openSheet(
        tester,
        initialText: 'Original prompt',
        laterTurns: () => 0,
        canEdit: () => true,
        errorMessage: () => runtimeError,
        onSubmit: (text, {required expectedLaterTurns}) {
          attemptCount++;
          if (attemptCount == 1) return firstAttempt.future;
          return Future.value(true);
        },
      );

      final inputFinder = find.byKey(const ValueKey('saved-message-edit-input'));
      await tester.enterText(inputFinder, 'Revised prompt');
      await tester.pump();

      final confirmButton = find.byTooltip('Replace message and resend');
      final cancelButton = find.byTooltip('Cancel');
      await tester.tap(confirmButton);
      await tester.pump();

      // Immediate visible progress inside confirm button, input and cancel disabled.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<TextFormField>(inputFinder).enabled, isFalse);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(of: cancelButton, matching: find.byType(IconButton)),
            )
            .onPressed,
        isNull,
      );

      // PopScope blocks maybePop and modal barrier taps while submitting.
      await Navigator.of(tester.element(inputFinder)).maybePop();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('saved-message-edit-sheet')),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(20, 20));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('saved-message-edit-sheet')),
        findsOneWidget,
      );

      // Reject first attempt with error message; draft stays open and editable.
      runtimeError = 'Turn already running';
      firstAttempt.complete(false);
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<TextFormField>(inputFinder).enabled, isTrue);
      expect(find.byKey(const ValueKey('edit-message-error')), findsOneWidget);
      expect(find.text('Turn already running'), findsOneWidget);
      expect(find.byType(StudioError), findsOneWidget);

      // Editing text clears the inline error and allows retry.
      await tester.enterText(inputFinder, 'Revised prompt again');
      await tester.pump();
      expect(find.byKey(const ValueKey('edit-message-error')), findsNothing);

      await tester.tap(confirmButton);
      await tester.pumpAndSettle();
      expect(attemptCount, 2);
      expect(
        find.byKey(const ValueKey('saved-message-edit-sheet')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('falls back to default error message when submit throws', (
    tester,
  ) async {
    await openSheet(
      tester,
      initialText: 'Original',
      laterTurns: () => 0,
      canEdit: () => true,
      onSubmit: (text, {required expectedLaterTurns}) async {
        throw StateError('network dropped');
      },
    );

    await tester.enterText(
      find.byKey(const ValueKey('saved-message-edit-input')),
      'Changed',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Replace message and resend'));
    await tester.pumpAndSettle();

    expect(
      find.text('Hermes did not accept the edited message.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses static progress ring under reduced motion', (tester) async {
    final pending = Completer<bool>();
    await openSheet(
      tester,
      initialText: 'Original',
      laterTurns: () => 0,
      canEdit: () => true,
      disableAnimations: true,
      onSubmit: (_, {required expectedLaterTurns}) => pending.future,
    );

    await tester.enterText(
      find.byKey(const ValueKey('saved-message-edit-input')),
      'Updated',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Replace message and resend'));
    await tester.pump();

    final indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(indicator.value, 0.75);

    pending.complete(true);
    await tester.pumpAndSettle();
  });

  for (final brightness in const [Brightness.dark]) {
    testWidgets(
      'keeps icon-only 48dp actions reachable above keyboard at 320dp/200% (${brightness.name})',
      (tester) async {
        await openSheet(
          tester,
          initialText: 'Original prompt to edit',
          laterTurns: () => 3,
          canEdit: () => true,
          brightness: brightness,
          textScale: 2.0,
          surfaceSize: const Size(320, 640),
          keyboardHeight: 240,
          onSubmit: (_, {required expectedLaterTurns}) async => true,
        );

        final cancel = find.byTooltip('Cancel');
        final confirm = find.byTooltip('Replace message and resend');
        final cancelRect = tester.getRect(cancel);
        final confirmRect = tester.getRect(confirm);

        expect(cancelRect.width, greaterThanOrEqualTo(48));
        expect(cancelRect.height, greaterThanOrEqualTo(48));
        expect(confirmRect.width, greaterThanOrEqualTo(48));
        expect(confirmRect.height, greaterThanOrEqualTo(48));
        expect(confirmRect.bottom, lessThanOrEqualTo(400));
        expect(cancelRect.top, greaterThanOrEqualTo(0));
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'keeps impact copy stable while submitting despite live runtime toggles (${brightness.name} $scale)',
        (tester) async {
          final notifier = ValueNotifier<int>(0);
          addTearDown(notifier.dispose);
          var ongoing = false;
          final held = Completer<bool>();

          await openSheet(
            tester,
            initialText: 'Original prompt',
            laterTurns: () => notifier.value,
            canEdit: () => true,
            turnOngoing: () => ongoing,
            listenable: notifier,
            brightness: brightness,
            textScale: scale,
            disableAnimations: scale == 2.0,
            onSubmit: (_, {required expectedLaterTurns}) => held.future,
          );

          const idleCopy =
              'Resending replaces this message. '
              'This answer is replaced and the prompt runs again.';
          const ongoingCopy =
              'Stops the current reply, replaces this message, and runs it again.';
          expect(find.text(idleCopy), findsOneWidget);

          await tester.enterText(
            find.byKey(const ValueKey('saved-message-edit-input')),
            'Revised prompt',
          );
          await tester.pump();
          await tester.tap(find.byTooltip('Replace message and resend'));
          await tester.pump();

          // Runtime state changes while submitting must not flicker the copy.
          ongoing = true;
          notifier.value = 1;
          await tester.pump();
          expect(find.text(idleCopy), findsOneWidget);
          expect(find.text(ongoingCopy), findsNothing);

          // Once submission fails, reactive updates resume.
          held.complete(false);
          await tester.pumpAndSettle();
          expect(
            find.text(
              'Stops the current reply, replaces this message, and removes '
              '1 later user turn and their answers before running it again.',
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
