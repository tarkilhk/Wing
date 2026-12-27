import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/composer_action.dart';
import 'package:wing/core/models/composer_work.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/theme/wing_icons.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/composer_action_button.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'package:wing/core/widgets/profile_queued_messages.dart';

ComposerObservation _observation({
  required List<ComposerQueueObservation> queue,
  ComposerQueueId? editing,
  bool paused = false,
  bool serverQueueHeld = false,
}) => ComposerObservation(
  revision: 1,
  text: '',
  submissionUncertain: false,
  attachments: const [],
  queue: queue,
  editing: editing,
  editText: '',
  paused: paused,
  serverQueueHeld: serverQueueHeld,
  queueControl: null,
  saving: false,
  draining: false,
  preparing: false,
  attachmentPreparation: null,
  sending: false,
  steering: false,
  restored: false,
  error: null,
);

ComposerQueueObservation _queueItem(
  String text, {
  bool serverOwned = false,
  bool unknownOutcome = false,
  bool submissionUncertain = false,
  bool pendingSteering = false,
}) => ComposerQueueObservation(
  id: ComposerQueueId(),
  text: text,
  attachments: const [],
  submissionUncertain: submissionUncertain,
  serverOwned: serverOwned,
  unknownOutcome: unknownOutcome,
  pendingSteering: pendingSteering,
);

void main() {
  group('ComposerActionButton resting glyph and sibling running action', () {
    test('secondaryRunningComposerAction pairs steer and queue only', () {
      expect(
        secondaryRunningComposerAction(ComposerAction.steer),
        ComposerAction.queue,
      );
      expect(
        secondaryRunningComposerAction(ComposerAction.queue),
        ComposerAction.steer,
      );
      expect(secondaryRunningComposerAction(ComposerAction.send), isNull);
      expect(secondaryRunningComposerAction(ComposerAction.stop), isNull);
      expect(secondaryRunningComposerAction(null), isNull);
    });

    testWidgets(
      'ComposerActionButton renders Steer and Queue resting glyphs while keeping hold menu and keyboard shortcuts',
      (tester) async {
        final selected = <ComposerAction>[];
        Future<void> pumpButton(ComposerAction primary) => tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomRight,
                child: ComposerActionButton(
                  primary: primary,
                  resting: primary,
                  unavailable: const {
                    ComposerAction.steer: null,
                    ComposerAction.queue: null,
                    ComposerAction.stop: null,
                  },
                  onSelected: selected.add,
                ),
              ),
            ),
          ),
        );

        await pumpButton(ComposerAction.steer);
        expect(
          find.byKey(const ValueKey('composer-button-icon-steer')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Icon>(
                find.byKey(const ValueKey('composer-button-icon-steer')),
              )
              .icon,
          WingIcons.steer,
        );

        // Hold-and-slide to Stop works from resting Steer.
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(ComposerActionButton)),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          find.byKey(const ValueKey('composer-action-selector')),
          findsOneWidget,
        );
        await gesture.moveTo(
          tester.getCenter(find.byKey(const ValueKey('composer-choice-stop'))),
        );
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(selected, [ComposerAction.stop]);

        // Switch resting glyph to Queue.
        await pumpButton(ComposerAction.queue);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('composer-button-icon-queue')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Icon>(
                find.byKey(const ValueKey('composer-button-icon-queue')),
              )
              .icon,
          WingIcons.queue,
        );

        // Keyboard Down Arrow still opens the choices menu.
        final focusWidget = tester.widget<Focus>(
          find.byKey(const ValueKey('composer-action-focus')),
        );
        focusWidget.focusNode!.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('composer-keyboard-steer')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('composer-keyboard-steer')));
        await tester.pumpAndSettle();
        expect(selected, [ComposerAction.stop, ComposerAction.steer]);
      },
    );

    testWidgets(
      'ComposerSecondaryRunningActionButton dispatches when available and explains when blocked',
      (tester) async {
        var queueTapped = 0;
        var steerTapped = 0;
        String? reportedReason;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ComposerSecondaryRunningActionButton(
                      action: ComposerAction.queue,
                      onSelected: () => queueTapped++,
                    ),
                    ComposerSecondaryRunningActionButton(
                      key: const ValueKey('blocked-steer-callback'),
                      action: ComposerAction.steer,
                      unavailableReason: 'Steer supports text only',
                      onSelected: () => steerTapped++,
                      onUnavailable: (reason) => reportedReason = reason,
                    ),
                    ComposerSecondaryRunningActionButton(
                      key: const ValueKey('blocked-steer-toast'),
                      action: ComposerAction.steer,
                      unavailableReason: 'Steer supports text only',
                      onSelected: () => steerTapped++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        final queueButton = find.byKey(
          const ValueKey('composer-secondary-running-action'),
        );
        expect(queueButton, findsOneWidget);
        expect(find.byTooltip('Queue message'), findsOneWidget);
        expect(tester.getSize(queueButton), const Size(48, 48));
        expect(find.text('Queue message'), findsNothing);

        await tester.tap(queueButton);
        await tester.pump();
        expect(queueTapped, 1);

        // Custom onUnavailable callback fires without invoking onSelected.
        await tester.tap(find.byKey(const ValueKey('blocked-steer-callback')));
        await tester.pump();
        expect(steerTapped, 0);
        expect(reportedReason, 'Steer supports text only');

        // Default anchored transient notice fires when onUnavailable is omitted.
        await tester.tap(find.byKey(const ValueKey('blocked-steer-toast')));
        await tester.pump();
        await tester.pump();
        expect(steerTapped, 0);
        expect(find.text('Steer supports text only'), findsOneWidget);

        // Settle transient notice timer cleanly.
        await tester.pump(const Duration(seconds: 5));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ProfileQueuedMessages direct Resume, Edit, and Actions controls', () {
    testWidgets(
      'shows Resume button in paused header with loading state and avoids toggling expansion',
      (tester) async {
        final item = _queueItem('Queued follow-up');
        var resumeCalls = 0;
        var resuming = false;
        late StateSetter setOuterState;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  setOuterState = setState;
                  return ProfileQueuedMessages(
                    work: _observation(queue: [item], paused: true),
                    onOpenActions: (_) {},
                    onDelete: (_) {},
                    onResumePaused: () => resumeCalls++,
                    resumingPaused: resuming,
                  );
                },
              ),
            ),
          ),
        );

        final resumeFinder = find.byKey(ProfileQueuedMessages.resumeKey);
        expect(resumeFinder, findsOneWidget);
        expect(find.byTooltip('Resume queued messages'), findsOneWidget);
        expect(tester.getSize(resumeFinder).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(resumeFinder).height, greaterThanOrEqualTo(48));

        // Tapping Resume invokes callback without expanding the queue list.
        await tester.tap(resumeFinder);
        await tester.pumpAndSettle();
        expect(resumeCalls, 1);
        expect(find.text('Queued follow-up'), findsNothing);

        // Busy state shows progress indicator and blocks repeat taps & expansion.
        setOuterState(() => resuming = true);
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        await tester.tap(resumeFinder);
        await tester.pump();
        expect(resumeCalls, 1);
        expect(find.text('Queued follow-up'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'expanded rows expose direct Edit and More buttons, support blocked edit explanation, and respect supportsEditFor',
      (tester) async {
        final editable = _queueItem('First queued prompt');
        final blocked = _queueItem('Blocked queued prompt');
        final readOnly = _queueItem('Server notice', serverOwned: true);
        final edited = <ComposerQueueObservation>[];
        final opened = <ComposerQueueObservation>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: Center(
                child: ProfileQueuedMessages(
                  work: _observation(queue: [editable, blocked, readOnly]),
                  onOpenActions: opened.add,
                  onDelete: (_) {},
                  onEditItem: edited.add,
                  supportsEditFor: (item) => !item.serverOwned,
                  editUnavailableReason: (item) => identical(item.id, blocked.id)
                      ? 'Wait for the current edit to finish'
                      : null,
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('3 queued'));
        await tester.pumpAndSettle();

        final editFirst = find.byKey(ProfileQueuedMessages.editKey(editable.id));
        final editBlocked = find.byKey(
          ProfileQueuedMessages.editKey(blocked.id),
        );
        final editReadOnly = find.byKey(
          ProfileQueuedMessages.editKey(readOnly.id),
        );
        final moreReadOnly = find.byKey(
          ProfileQueuedMessages.actionsKey(readOnly.id),
        );

        expect(editFirst, findsOneWidget);
        expect(editBlocked, findsOneWidget);
        expect(editReadOnly, findsNothing);
        expect(moreReadOnly, findsOneWidget);
        expect(tester.getSize(editFirst).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(editFirst).height, greaterThanOrEqualTo(48));

        // Direct edit invokes onEditItem without opening detail sheet.
        await tester.tap(editFirst);
        await tester.pump();
        expect(edited, [editable]);
        expect(opened, isEmpty);

        // Blocked edit shows anchored transient explanation instead of editing.
        await tester.tap(editBlocked);
        await tester.pump();
        await tester.pump();
        expect(edited, [editable]);
        expect(find.text('Wait for the current edit to finish'), findsOneWidget);

        // More button opens row detail sheet.
        await tester.ensureVisible(moreReadOnly);
        await tester.pumpAndSettle();
        await tester.tap(moreReadOnly);
        await tester.pump();
        expect(opened, [readOnly]);

        await tester.pump(const Duration(seconds: 5));
        expect(tester.takeException(), isNull);
      },
    );

    for (final brightness in const [Brightness.dark]) {
      testWidgets(
        'fits without overflow at 320dp and 200% text scale (${brightness.name})',
        (tester) async {
          tester.view.physicalSize = const Size(320, 760);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final item = _queueItem(
            'A longer queued prompt that wraps cleanly beside action buttons',
            submissionUncertain: true,
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ProfileQueuedMessages(
                    work: _observation(queue: [item], paused: true),
                    onOpenActions: (_) {},
                    onDelete: (_) {},
                    onResumePaused: () {},
                    onEditItem: (_) {},
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('1 queued'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(ProfileQueuedMessages.resumeKey),
            findsOneWidget,
          );
          expect(
            find.byKey(ProfileQueuedMessages.editKey(item.id)),
            findsOneWidget,
          );
          expect(
            find.byKey(ProfileQueuedMessages.actionsKey(item.id)),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('ProfileMessage disabled Edit and Restore explanations', () {
    final userMessage = TranscriptMessage.fromRow(const {
      'id': 42,
      'role': 'user',
      'content': 'Earlier saved prompt',
    });

    testWidgets(
      'tapping muted Edit and Restore icons displays anchored transient explanations',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: Center(
                child: ProfileMessage(
                  message: userMessage,
                  showEditAction: true,
                  onEdit: null,
                  editDisabledReason:
                      'Wait for the current turn before editing.',
                  showRestoreAction: true,
                  onRestore: null,
                  restoreDisabledReason: 'Reconnect to restore checkpoints.',
                ),
              ),
            ),
          ),
        );

        final editFinder = find.byKey(const ValueKey('edit-message-42'));
        final restoreFinder = find.byKey(const ValueKey('restore-message-42'));
        expect(editFinder, findsOneWidget);
        expect(restoreFinder, findsOneWidget);

        // Visually muted foreground color when blocked.
        final tokens = WingTokens.light();
        final editStyle = tester.widget<IconButton>(editFinder).style;
        expect(
          editStyle?.foregroundColor?.resolve({}),
          tokens.muted,
        );

        await tester.tap(editFinder);
        await tester.pump();
        await tester.pump();
        expect(
          find.text('Wait for the current turn before editing.'),
          findsOneWidget,
        );

        await tester.tap(restoreFinder);
        await tester.pump();
        await tester.pump();
        expect(
          find.text('Reconnect to restore checkpoints.'),
          findsOneWidget,
        );

        await tester.pump(const Duration(seconds: 5));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'keeps standard disabled IconButton when disabledReason is omitted',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: Center(
                child: ProfileMessage(
                  message: userMessage,
                  showEditAction: true,
                  onEdit: null,
                  showRestoreAction: true,
                  onRestore: null,
                ),
              ),
            ),
          ),
        );

        expect(
          tester
              .widget<IconButton>(find.byKey(const ValueKey('edit-message-42')))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('restore-message-42')),
              )
              .onPressed,
          isNull,
        );
      },
    );
  });
}
