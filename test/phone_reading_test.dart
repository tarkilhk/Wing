import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_question.dart';
import 'package:wing/core/models/transcript_position.dart';
import 'package:wing/core/models/transcript_presentation.dart';
import 'package:wing/core/models/transcript_reader.dart';
import 'package:wing/core/models/transcript_timeline.dart';
import 'package:wing/core/screens/profile_transcript.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/utils/expansion_scroll_controller.dart';
import 'package:wing/core/widgets/adaptive_conversation_composer.dart';
import 'package:wing/core/widgets/adaptive_markdown_table.dart';
import 'package:wing/core/widgets/composer_action_button.dart';
import 'package:wing/core/widgets/conversation_composer.dart';
import 'package:wing/core/widgets/conversation_reading_scope.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'package:wing/core/widgets/transcript_timeline_rail.dart';
import 'package:wing/core/widgets/wing_app_bar.dart';

import 'helpers/journey_controls.dart';
import 'helpers/pump_markdown_widget.dart';
import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'support/profile_actions_fixture.dart';
import 'support/composer_fixture.dart';

const phoneReadingTable = '''
## [My first proposed changes](https://example.com/plan)

| Current UI | Proposed change |
| --- | --- |
| Today says **All normal. A regular training day fits.** Other rules recommend going hard. | Show factual context and the plan we actually agreed, rather than an independent training recommendation. |
| A prominent **Recovery score** combines HRV and resting HR percentiles. | Show the underlying signals separately. Remove the composite from the primary view. |
| Weigh in three times a week to unlock a goal date. | Explain why a projection is unavailable without making it an unlock mechanic. |
''';

class _ReadingFixture extends ProfileActionsFixture {
  String content = phoneReadingTable;

  @override
  List<Map<String, dynamic>> historyRows(String profile, String id) => [
    {'id': 1, 'role': 'assistant', 'content': content},
  ];
}

final class _DesktopTranscriptReader implements TranscriptReader {
  _DesktopTranscriptReader(this.messages);

  @override
  final List<Map<String, dynamic>> messages;

  @override
  Iterable<PositionedHermesQuestion> get requestActivities => const [];

  @override
  String? get historySessionId => 'desktop-session';

  @override
  bool get hasOlderHistory => false;

  @override
  bool get historyLoading => false;

  @override
  bool get historyAvailable => true;

  @override
  bool get historyPaging => false;

  @override
  String? get historyError => null;

  @override
  bool get historyUnavailable => false;

  @override
  TranscriptPosition get readingPosition => const TranscriptPosition();

  @override
  String get streaming => '';

  @override
  Object messagePresentationId(Map<String, dynamic> row) =>
      row['id'] ?? row.hashCode;

  @override
  void recordReading(TranscriptBookmark? resume, {int? readThrough}) {}
}

void main({
  Future<void> Function(WidgetTester, String)? capture,
  Future<void> Function(WidgetTester, bool)? rotate,
}) {
  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'phone reading preserves chat and draft ${brightness.name} $scale',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final preferences = await SharedPreferences.getInstance();
          final appPreferences = AppPreferences(preferences);
          final fixture = _ReadingFixture();
          final runtimes = WorkspaceRuntimeFixture();
          final controller = ProfileWorkspaceController(
            access: ConnectionAccess(
              connection: identityTestConnection(),
              dashboardOAuth: null,
            ),
            connectionIdentity: 'phone-reading',
            preferences: preferences,
            appPreferences: appPreferences,
            gatewayFactory: fixture.gateway,
            runtimeFactory: runtimes.create,
          );
          addTearDown(controller.dispose);
          addTearDown(appPreferences.dispose);
          await controller.initialize();
          final chat = await controller.createChat(canDispatch: () => true);
          await controller.refreshHistory(chat);
          await controller.updateDraft(chat, 'Keep this unsent draft.');
          if (rotate == null) {
            tester.view.physicalSize = const Size(390, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
          } else {
            await rotate(tester, false);
          }
          await tester.pumpMarkdownWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: ProfileWorkspaceScreen(
                controller: controller,
                createBotsSession: () => BotsSession((_) async => []),
              ),
            ),
          );
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          await tester.settleMarkdown();
          final table = find.byType(AdaptiveMarkdownTable);
          expect(table, findsOneWidget);
          expect(
            find.descendant(of: table, matching: find.byType(Table)),
            findsOneWidget,
          );
          final tableState = tester.state(table);
          final field = find.byKey(const Key('profile-message-composer'));
          final draft = tester.widget<TextField>(field).controller!;
          final link = find.text(
            'My first proposed changes',
            findRichText: true,
          );
          await tester.ensureVisible(link);
          await tester.pumpAndSettle();
          await capture?.call(
            tester,
            'phone-link-before-${brightness.name}-$scale',
          );
          final editable = tester
              .stateList<EditableTextState>(find.byType(EditableText))
              .singleWhere(
                (state) =>
                    state.textEditingValue.text == 'My first proposed changes',
              );
          final render = editable.renderEditable;
          final firstGlyph = render
              .getBoxesForSelection(
                const TextSelection(baseOffset: 0, extentOffset: 1),
              )
              .single
              .toRect();
          await tester.longPressAt(render.localToGlobal(firstGlyph.center));
          await tester.pumpAndSettle();
          for (final label in [
            'Select text',
            'Copy URL',
            'Open in external browser',
            'Open here',
          ]) {
            expect(find.text(label).hitTestable(), findsOneWidget);
          }
          await capture?.call(
            tester,
            'phone-link-menu-${brightness.name}-$scale',
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('Open here'), findsNothing);
          expect(tester.widget<TextField>(field).controller, same(draft));

          final portraitHeader = tester
              .widget<WingAppBar>(find.byType(WingAppBar))
              .preferredSize
              .height;
          final enter = find.byTooltip('Enter reading mode');
          await tester.ensureVisible(enter);
          await tester.pump();
          expect(enter, findsOneWidget);
          expect(
            find.descendant(of: find.byType(WingAppBar), matching: enter),
            findsNothing,
          );
          await capture?.call(tester, 'phone-table-${brightness.name}-$scale');
          await tester.ensureVisible(find.byTooltip('Read as table'));
          await tester.pump();
          await tester.tap(find.byTooltip('Read as table'));
          await tester.pump();
          expect(
            find.descendant(of: table, matching: find.byType(Table)),
            findsOneWidget,
          );
          fixture.content = phoneReadingTable.replaceFirst(
            'Today says',
            'Today said',
          );
          await controller.refreshHistory(chat);
          await tester.pump();
          await tester.settleMarkdown();
          expect(tester.state(table), same(tableState));
          expect(
            find.descendant(of: table, matching: find.byType(Table)),
            findsOneWidget,
          );
          await capture?.call(
            tester,
            'phone-table-updated-${brightness.name}-$scale',
          );
          await tester.ensureVisible(find.byTooltip('Read as stacked rows'));
          await tester.pump();
          await tester.tap(find.byTooltip('Read as stacked rows'));
          await tester.pumpAndSettle();
          await tapJourneyControl(tester, enter);
          await tester.pump();
          expect(field, findsNothing);
          expect(
            tester
                .widget<WingAppBar>(find.byType(WingAppBar))
                .preferredSize
                .height,
            lessThan(portraitHeader),
          );
          expect(find.byTooltip('Exit reading mode'), findsOneWidget);
          expect(tester.state(table), same(tableState));
          expect(controller.current!.chat, same(chat));
          await capture?.call(
            tester,
            'phone-reading-${brightness.name}-$scale',
          );

          if (rotate == null) {
            tester.view.physicalSize = const Size(844, 390);
          } else {
            await rotate(tester, true);
          }
          await tester.pump();
          await tester.settleMarkdown();
          await tester.pump();
          await tester.pumpAndSettle();
          expect(find.byTooltip('Exit reading mode'), findsOneWidget);
          expect(
            find.descendant(of: table, matching: find.byType(Table)),
            findsNothing,
            reason: 'Rotation must retain the most recent explicit choice.',
          );
          await capture?.call(
            tester,
            'phone-reading-landscape-${brightness.name}-$scale',
          );
          // Rotation can restore the transcript offset after the first reveal.
          await tapJourneyControl(tester, find.byTooltip('Exit reading mode'));
          await tester.pump();
          expect(tester.widget<TextField>(field).controller, same(draft));
          expect(draft.text, 'Keep this unsent draft.');
          await tester.pumpAndSettle();
          expect(find.byType(ComposerActionButton), findsOneWidget);
          expect(find.byTooltip('Attach file'), findsNothing);
          expect(
            tester
                .widget<WingAppBar>(find.byType(WingAppBar))
                .preferredSize
                .height,
            lessThan(portraitHeader),
          );
          await capture?.call(
            tester,
            'phone-compact-${brightness.name}-$scale',
          );
          await tester.tap(find.byTooltip('Expand composer controls'));
          await tester.pump();
          expect(find.byTooltip('Attach file'), findsOneWidget);
          await tester.tap(find.byTooltip('Collapse composer controls'));
          await tester.pump();
          await tester.tap(field);
          await tester.pump();
          if (rotate == null) {
            expect(find.byTooltip('Attach file'), findsOneWidget);
            tester.view.viewInsets = const FakeViewPadding(bottom: 240);
          }
          if (rotate != null) {
            for (var i = 0; i < 50 && tester.view.viewInsets.bottom == 0; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            expect(tester.view.viewInsets.bottom, greaterThan(0));
          }
          await tester.pumpAndSettle();
          expect(find.byTooltip('Attach file'), findsNothing);
          final send = find.byType(ComposerActionButton);
          expect(send.hitTestable(), findsOneWidget);
          final usableBottom =
              (tester.view.physicalSize.height -
                  tester.view.viewInsets.bottom) /
              tester.view.devicePixelRatio;
          expect(
            tester.getBottomLeft(send).dy,
            lessThanOrEqualTo(usableBottom),
          );
          expect(tester.getTopLeft(field).dy, greaterThanOrEqualTo(0));
          await capture?.call(
            tester,
            'phone-composing-${brightness.name}-$scale',
          );
          await tester.tap(find.byTooltip('Expand composer controls'));
          await tester.pump();
          if (rotate == null) tester.view.resetViewInsets();
          if (rotate != null) {
            for (var i = 0; i < 50 && tester.view.viewInsets.bottom > 0; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            expect(tester.view.viewInsets.bottom, 0);
          }
          await tester.pumpAndSettle();
          await tester.settleMarkdown();
          expect(find.byTooltip('Attach file'), findsOneWidget);
          await tester.tap(find.byTooltip('Collapse composer controls'));
          await tester.pumpAndSettle();
          if (enter.evaluate().isEmpty) {
            await tester.tap(find.byTooltip('Latest'));
            await tester.pumpAndSettle();
            await tester.settleMarkdown();
          }
          await tapJourneyControl(tester, enter);
          await tester.pump();
          await tester.binding.handlePopRoute();
          await tester.pump();
          expect(field, findsOneWidget);
          expect(controller.current!.chat, same(chat));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  if (rotate == null) {
    group('Desktop reading measure (Samsung DeX)', () {
      testWidgets(
        'AdaptiveConversationComposer caps at 760dp centered on DeX and preserves text and focus across resizes',
        (tester) async {
          final textController = TextEditingController();
          final focusNode = FocusNode();
          addTearDown(textController.dispose);
          addTearDown(focusNode.dispose);

          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1440, 900);
          addTearDown(tester.view.reset);

          final fieldKey = const ValueKey('dex-composer-field');
          final innerColumnFinder = find.descendant(
            of: find.byType(AdaptiveConversationComposer),
            matching: find.byType(Column),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(Brightness.dark),
              home: ConversationReadingScope(
                builder: (_) => Scaffold(
                  body: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Spacer(),
                      AdaptiveConversationComposer(
                        focusNode: focusNode,
                        field: TextField(
                          key: fieldKey,
                          controller: textController,
                          focusNode: focusNode,
                        ),
                        controls: [
                          IconButton(
                            tooltip: 'Attach file',
                            onPressed: () {},
                            icon: const Icon(Icons.add),
                          ),
                        ],
                        primaryAction: IconButton(
                          tooltip: 'Send',
                          onPressed: () {},
                          icon: const Icon(Icons.send),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // At 1440dp (DeX), composer caps at <= 760dp and centers symmetrically.
          final desktopRect = tester.getRect(innerColumnFinder.first);
          expect(desktopRect.width, lessThanOrEqualTo(760.0));
          expect(desktopRect.width, closeTo(760.0, 0.5));
          expect(desktopRect.center.dx, closeTo(720.0, 0.5));

          // Focus and type draft text.
          await tester.tap(find.byKey(fieldKey));
          await tester.pump();
          await tester.enterText(
            find.byKey(fieldKey),
            'DeX reading measure draft',
          );
          await tester.pump();
          expect(focusNode.hasFocus, isTrue);
          expect(textController.text, 'DeX reading measure draft');
          final editableBefore = tester.state<EditableTextState>(
            find.byType(EditableText),
          );

          // Resize 1440dp -> 390dp (phone): full width, text + focus preserved.
          tester.view.physicalSize = const Size(390, 844);
          await tester.pumpAndSettle();
          final phoneRect = tester.getRect(innerColumnFinder.first);
          expect(phoneRect.width, closeTo(390.0, 0.5));
          expect(phoneRect.left, closeTo(0.0, 0.5));
          expect(phoneRect.right, closeTo(390.0, 0.5));
          expect(focusNode.hasFocus, isTrue);
          expect(textController.text, 'DeX reading measure draft');
          expect(
            tester.state<EditableTextState>(find.byType(EditableText)),
            same(editableBefore),
          );

          // Resize 390dp -> 1440dp (DeX): back to <= 760dp centered, state intact.
          tester.view.physicalSize = const Size(1440, 900);
          await tester.pumpAndSettle();
          final restoredRect = tester.getRect(innerColumnFinder.first);
          expect(restoredRect.width, lessThanOrEqualTo(760.0));
          expect(restoredRect.width, closeTo(760.0, 0.5));
          expect(restoredRect.center.dx, closeTo(720.0, 0.5));
          expect(focusNode.hasFocus, isTrue);
          expect(textController.text, 'DeX reading measure draft');
          expect(
            tester.state<EditableTextState>(find.byType(EditableText)),
            same(editableBefore),
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'ConversationComposer centers its card around 760dp on 1440dp DeX and stays full width at 390dp',
        (tester) async {
          final textController = TextEditingController();
          final focusNode = FocusNode();
          addTearDown(textController.dispose);
          addTearDown(focusNode.dispose);

          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1440, 900);
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(Brightness.light),
              home: ConversationReadingScope(
                builder: (_) => Scaffold(
                  body: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Spacer(),
                      ConversationComposer(
                        focusNode: focusNode,
                        field: ConversationComposerField(
                          controller: textController,
                          focusNode: focusNode,
                          hintText: 'Message',
                        ),
                        primaryAction: IconButton(
                          tooltip: 'Send',
                          onPressed: () {},
                          icon: const Icon(Icons.send),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final innerRect = tester.getRect(
            find.byType(AdaptiveConversationComposer),
          );
          expect(innerRect.width, lessThanOrEqualTo(760.0));
          expect(innerRect.center.dx, closeTo(720.0, 0.5));
          final cardRect = tester.getRect(
            find.byKey(const ValueKey('conversation-composer')),
          );
          expect(cardRect.center.dx, closeTo(720.0, 0.5));
          expect(cardRect.width, lessThanOrEqualTo(778.0));

          tester.view.physicalSize = const Size(390, 844);
          await tester.pumpAndSettle();
          final phoneCardRect = tester.getRect(
            find.byKey(const ValueKey('conversation-composer')),
          );
          // 390dp minus 16dp horizontal padding on each side = 358dp.
          expect(phoneCardRect.width, closeTo(358.0, 0.5));
          expect(tester.takeException(), isNull);
        },
      );

      for (final brightness in const [Brightness.dark]) {
        for (final scale in const [1.0]) {
          testWidgets(
            'ProfileTranscript centers messages within 760dp at 1440dp and spans full width at 390dp (${brightness.name}, ${scale}x)',
            (tester) async {
              tester.view.devicePixelRatio = 1;
              tester.view.physicalSize = const Size(1440, 900);
              addTearDown(tester.view.reset);

              final rows = <Map<String, dynamic>>[
                {
                  'id': 1,
                  'role': 'user',
                  'content':
                      'Summarize the weekly plan for Samsung DeX reading layout.',
                },
                {
                  'id': 2,
                  'role': 'assistant',
                  'content':
                      'Here is a comfortable reading measure that keeps long prose centered without stretching edge-to-edge across wide desktop monitors.',
                },
                {
                  'id': 3,
                  'role': 'user',
                  'content':
                      'Confirm the timeline rail stays anchored at the right edge.',
                },
              ];
              final reader = _DesktopTranscriptReader(rows);
              final timeline = TranscriptTimeline.project(
                rows,
                presentationId: reader.messagePresentationId,
              );
              final presentation = TranscriptPresentation.capture(
                identity: 'dex-transcript-${brightness.name}-$scale',
                reader: reader,
                timeline: timeline,
                needsInput: false,
                turnAdmissionBlocked: false,
              );

              await tester.pumpMarkdownWidget(
                MaterialApp(
                  theme: wingTheme(brightness),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                  home: Scaffold(
                    body: ProfileTranscript(
                      presentation: presentation,
                      onRefreshHistory: () async {},
                      tail: const [],
                      messageBuilder: (entry) => ProfileMessage(
                        key: ValueKey('dex-msg-${entry.id}'),
                        message: entry.message,
                      ),
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              await tester.settleMarkdown();
              await tester.pump();

              // Scroll view spans full 1440dp pane width; timeline rail anchors at right edge.
              final scrollRect = tester.getRect(
                find.byKey(const ValueKey('profile-transcript')),
              );
              expect(scrollRect.width, closeTo(1440.0, 0.5));
              final rail = find.byType(TranscriptTimelineRail);
              expect(rail, findsOneWidget);
              expect(tester.getRect(rail).right, closeTo(1440.0, 0.5));
              final visibleRailTrack = find.descendant(
                of: rail,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics &&
                      widget.properties.label == 'Conversation timeline',
                ),
              );
              expect(visibleRailTrack, findsOneWidget);
              final trackRect = tester.getRect(visibleRailTrack);
              expect(trackRect.right, closeTo(1440.0, 0.5));
              expect(trackRect.width, greaterThan(0));
              expect(trackRect.height, greaterThanOrEqualTo(48.0));

              // Every message row anchor is <= 760dp wide and centered at x=720dp.
              final anchors = find.byType(TranscriptScrollAnchor);
              expect(anchors, findsNWidgets(rows.length));
              for (var i = 0; i < rows.length; i++) {
                final anchorRect = tester.getRect(anchors.at(i));
                expect(anchorRect.width, lessThanOrEqualTo(760.0));
                expect(anchorRect.width, closeTo(760.0, 0.5));
                expect(anchorRect.center.dx, closeTo(720.0, 0.5));
              }
              final msg2Rect = tester.getRect(
                find.byKey(const ValueKey('dex-msg-2')),
              );
              expect(msg2Rect.width, lessThanOrEqualTo(760.0));
              expect(msg2Rect.left, greaterThanOrEqualTo(340.0));
              expect(msg2Rect.right, lessThanOrEqualTo(1100.0));
              expect(tester.takeException(), isNull);

              // At 390dp (phone portrait): messages span full 390dp width.
              tester.view.physicalSize = const Size(390, 844);
              await tester.pumpAndSettle();
              await tester.settleMarkdown();
              await tester.pump();
              final phoneAnchorCount = anchors.evaluate().length;
              expect(phoneAnchorCount, greaterThan(0));
              for (var i = 0; i < phoneAnchorCount; i++) {
                final phoneAnchorRect = tester.getRect(anchors.at(i));
                expect(phoneAnchorRect.width, closeTo(390.0, 0.5));
                expect(phoneAnchorRect.left, closeTo(0.0, 0.5));
                expect(phoneAnchorRect.right, closeTo(390.0, 0.5));
              }
              expect(tester.takeException(), isNull);

              // At 844x390 (phone landscape, height < 560 -> compact): full 844dp width.
              tester.view.physicalSize = const Size(844, 390);
              await tester.pumpAndSettle();
              await tester.settleMarkdown();
              await tester.pump();
              final landscapeAnchorCount = anchors.evaluate().length;
              expect(landscapeAnchorCount, greaterThan(0));
              for (var i = 0; i < landscapeAnchorCount; i++) {
                final landscapeAnchorRect = tester.getRect(anchors.at(i));
                expect(landscapeAnchorRect.width, closeTo(844.0, 0.5));
              }
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox.shrink());
            },
          );
        }
      }
    });
  }
}
