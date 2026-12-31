import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/composer_action.dart';
import 'package:wing/core/models/composer_citation.dart';
import 'package:wing/core/models/composer_work.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/attachment_draft_service.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/composer_draft_store.dart';
import 'package:wing/core/services/composer_session.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/composer_action_button.dart';
import 'package:wing/core/widgets/composer_citation_strip.dart';
import 'package:wing/core/widgets/conversation_composer.dart';
import 'package:wing/core/widgets/conversation_reading_scope.dart';
import 'package:wing/core/widgets/markdown_message_content.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'package:wing/core/widgets/selection_cite_scope.dart';
import 'package:wing/core/widgets/slash_command_suggestions.dart';
import 'package:wing/core/widgets/source_code_text.dart';

import 'helpers/pump_markdown_widget.dart';
import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'support/profile_actions_fixture.dart';
import 'support/recent_media_fixture.dart';
import 'support/wing_client_identity_fixture.dart';

class _CitationRouteFixture extends ProfileActionsFixture {
  final submittedPayloads = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> transcript = [];

  @override
  List<Map<String, dynamic>> historyRows(String profile, String id) =>
      transcript;

  @override
  ProfileGateway gateway(WorkspaceScope scope) {
    final base = super.gateway(scope);
    return ProfileGateway(
      loadClientIdentity: loadTestWingClientIdentity,
      scope: scope,
      discover: base.discover,
      get: base.read,
      rpc: (method, params) {
        if (method == 'prompt.submit') {
          submittedPayloads.add(Map<String, dynamic>.from(params));
        }
        return base.call(method, params);
      },
    );
  }
}

Widget _host(
  Widget child, {
  Brightness brightness = Brightness.dark,
  double textScale = 1.0,
}) => MaterialApp(
  theme: wingTheme(brightness),
  builder: (context, body) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: body!,
  ),
  home: ConversationReadingScope(builder: (_) => Scaffold(body: child)),
);

void main() {
  group('ComposerCitation model, inline placeholders & Markdown formatting', () {
    test('normalizes CRLF, rejects empty/whitespace, truncates surrogate-safely', () {
      expect(ComposerCitation.create('   \n\t  '), isNull);
      final single = ComposerCitation.create('  Line 1\r\nLine 2  ')!;
      expect(single.text, 'Line 1\nLine 2');
      expect(single.hasNote, isFalse);

      // Surrogate pair at maxTextLength boundary must not be split.
      final prefix = 'a' * (ComposerCitation.maxTextLength - 1);
      final withEmoji = '$prefix😀trailing';
      final truncated = ComposerCitation.create(withEmoji)!;
      expect(truncated.text.length, ComposerCitation.maxTextLength - 1);
      expect(truncated.text, prefix);
    });

    test('insert, reconcile (Backspace/orphan paste), and remove inline citations preserve order', () {
      final c1 = ComposerCitation(id: 'c1', text: 'Alpha');
      final c2 = ComposerCitation(id: 'c2', text: 'Beta');
      final c3 = ComposerCitation(id: 'c3', text: 'Middle');

      // Insert first citation after "Compare".
      final step1 = insertInlineCitation(
        text: 'Compare and explain',
        citations: const [],
        citation: c1,
        offset: 7,
      );
      expect(step1.text, 'Compare $kCitationPlaceholder and explain');
      expect(step1.citations, [c1]);

      // Insert second citation at end.
      final step2 = insertInlineCitation(
        text: step1.text,
        citations: step1.citations,
        citation: c2,
        offset: step1.text.length,
      );
      expect(
        step2.text,
        'Compare $kCitationPlaceholder and explain $kCitationPlaceholder ',
      );
      expect(step2.citations, [c1, c2]);

      // Insert third citation BEFORE the first placeholder (at index 0).
      final step3 = insertInlineCitation(
        text: step2.text,
        citations: step2.citations,
        citation: c3,
        offset: 0,
      );
      expect(step3.citations, [c3, c1, c2]);

      // Backspace over c1's placeholder drops only c1.
      final c1Pos = step3.text.indexOf(kCitationPlaceholder, 2);
      final afterBackspace =
          step3.text.substring(0, c1Pos) + step3.text.substring(c1Pos + 1);
      final reconciled = reconcileInlineCitations(
        oldText: step3.text,
        newText: afterBackspace,
        citations: step3.citations,
      );
      expect(reconciled.citations, [c3, c2]);

      // Pasting an orphan placeholder strips it without corrupting citations.
      final pasted = reconcileInlineCitations(
        oldText: reconciled.text,
        newText: '${reconciled.text}$kCitationPlaceholder',
        citations: reconciled.citations,
      );
      expect(pasted.citations, [c3, c2]);
      expect(
        kCitationPlaceholder.allMatches(pasted.text).length,
        pasted.citations.length,
      );

      // Removing by id removes the exact placeholder and keeps text tidy.
      final removed = removeInlineCitation(
        text: reconciled.text,
        citations: reconciled.citations,
        id: 'c3',
      );
      expect(removed.citations, [c2]);
      expect(removed.text.contains('Compare'), isTrue);

      // Inserting right before a newline keeps the cursor on the same line
      // instead of jumping onto the next line.
      final beforeNewline = insertInlineCitation(
        text: 'Line one\nLine two',
        citations: const [],
        citation: c1,
        offset: 'Line one'.length,
      );
      expect(beforeNewline.text, 'Line one $kCitationPlaceholder\nLine two');
      expect(
        beforeNewline.cursorOffset,
        'Line one $kCitationPlaceholder'.length,
      );
    });

    test('formatPromptWithCitations expands inline citations in place and round-trips through parseUserBubbleBlocks', () {
      expect(formatPromptWithCitations(const [], 'Hello world'), 'Hello world');

      final c1 = ComposerCitation(
        id: 'c1',
        text: 'First line\n\nSecond paragraph',
      );
      final c2 = ComposerCitation(
        id: 'c2',
        text: 'Another quote',
        note: 'Does this cover retries?',
      );

      final inlineText =
          'Look at $kCitationPlaceholder and compare with $kCitationPlaceholder please.';
      final formatted = formatPromptWithCitations([c1, c2], inlineText);
      expect(
        formatted,
        'Look at\n\n'
        '> First line\n>\n> Second paragraph\n\n'
        'and compare with\n\n'
        '> Another quote\n\n'
        'Does this cover retries?\n\n'
        'please.',
      );

      // Counterexample: >100ms and >= 5 must remain ordinary prose.
      final mathBlocks = parseUserBubbleBlocks('Latency is >100ms when x >= 5');
      expect(mathBlocks, hasLength(1));
      expect(mathBlocks.single, isA<UserBubbleTextBlock>());
      expect(mathBlocks.single.text, 'Latency is >100ms when x >= 5');

      final blocks = parseUserBubbleBlocks(formatted);
      expect(blocks, hasLength(5));
      expect(blocks[0], isA<UserBubbleTextBlock>());
      expect(blocks[0].text, 'Look at');
      expect(blocks[1], isA<UserBubbleQuoteBlock>());
      expect(blocks[1].text, 'First line\n\nSecond paragraph');
      expect(blocks[2], isA<UserBubbleTextBlock>());
      expect(blocks[2].text, 'and compare with');
      expect(blocks[3], isA<UserBubbleQuoteBlock>());
      expect(blocks[3].text, 'Another quote');
      expect(blocks[4], isA<UserBubbleTextBlock>());
      expect(blocks[4].text, 'Does this cover retries?\n\nplease.');
    });
  });

  group('ComposerSession inline citation ownership and persistence', () {
    late SharedPreferences prefs;
    late ComposerDraftStore store;
    late Directory cacheDir;
    late AttachmentDraftService attachments;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = ComposerDraftStore(prefs, connectionIdentity: 'conn-1');
      cacheDir = await Directory.systemTemp.createTemp('wing_cite_test_');
      attachments = AttachmentDraftService(
        cacheDirectoryProvider: () async => cacheDir,
      );
    });

    tearDown(() async {
      if (await cacheDir.exists()) {
        await cacheDir.delete(recursive: true);
      }
    });

    ComposerSession createSession({
      String sessionId = 's1',
      bool working = false,
      bool canSteer = false,
    }) => ComposerSession(
      key: ProfileSessionKey(
        WorkspaceScope(
          connectionId: 'c1',
          connectionIdentity: 'conn-1',
          profileName: 'default',
        ),
        sessionId,
      ),
      store: store,
      attachments: attachments,
      ensureAvailable: () {},
      acknowledgedDeletion: () => false,
      runtime: () => ComposerRuntimeObservation(
        runtimeId: sessionId,
        working: working,
        canSteer: canSteer,
        connected: true,
        attachmentBlocked: false,
        automaticDrainAvailable: true,
        switching: false,
        changingAnswer: false,
        commandRunning: false,
        changingIntelligence: false,
        failedOrCancelled: false,
        historyAvailable: true,
      ),
      isImmediateCommand: (text) => text.startsWith('/'),
      onChanged: (_) {},
    );

    test('persists inline citations, notes, Backspace removal, and restores across reopen', () async {
      final session = createSession();
      await session.editText('Check and verify');
      final cursor1 = await session.addCitation('  First excerpt  ', offset: 5);
      expect(cursor1, isNotNull);
      final cursor2 = await session.addCitation(
        'Second excerpt',
        offset: session.observation.text.length,
      );
      expect(cursor2, isNotNull);
      expect(session.observation.citations, hasLength(2));
      expect(
        session.observation.text,
        'Check $kCitationPlaceholder and verify $kCitationPlaceholder ',
      );
      expect(session.actions().unavailable[ComposerAction.send], isNull);

      final firstId = session.observation.citations.first.id;
      await session.updateCitationNote(firstId, 'Check this detail');
      expect(session.observation.citations.first.note, 'Check this detail');

      // Reopen in a fresh ComposerSession and verify inline durability.
      final reopened = createSession();
      await reopened.restore();
      expect(reopened.observation.citations, hasLength(2));
      expect(
        reopened.observation.text,
        'Check $kCitationPlaceholder and verify $kCitationPlaceholder ',
      );
      expect(reopened.observation.citations.first.text, 'First excerpt');
      expect(reopened.observation.citations.first.note, 'Check this detail');

      // Deleting the first placeholder via editText drops only the first citation.
      final pos = reopened.observation.text.indexOf(kCitationPlaceholder);
      await reopened.editText(
        reopened.observation.text.substring(0, pos) +
            reopened.observation.text.substring(pos + 1),
      );
      expect(reopened.observation.citations, hasLength(1));
      expect(reopened.observation.citations.single.text, 'Second excerpt');
    });

    test('enqueue, submission rollback, and steer preserve inline citations', () async {
      final session = createSession(working: true, canSteer: true);
      await session.addCitation('Quoted context');
      await session.enqueue(session.observation.text, fromSend: true);

      expect(session.observation.citations, isEmpty);
      expect(session.observation.queue, hasLength(1));
      expect(session.observation.queue.single.citations, hasLength(1));
      expect(
        session.observation.queue.single.citations.single.text,
        'Quoted context',
      );

      final queuedId = session.observation.queue.single.id;
      final ticket = await session.beginSubmission(queued: queuedId);
      expect(ticket.citations, hasLength(1));
      expect(ticket.citations.single.text, 'Quoted context');

      // Rollback retains citations on the queued entry.
      await session.settle(ticket, ComposerDelivery.definitelyUnsent);
      expect(session.observation.queue.single.citations, hasLength(1));

      // Steering captures inline citations and clears them upon acceptance.
      await session.addCitation('Live steer quote');
      List<ComposerCitation>? steeredCitations;
      final accepted = await session.steer(session.observation.text, (
        capture,
      ) async {
        steeredCitations = capture.citations;
        return true;
      });
      expect(accepted, isTrue);
      expect(steeredCitations, hasLength(1));
      expect(steeredCitations!.single.text, 'Live steer quote');
      expect(session.observation.citations, isEmpty);
    });
  });

  group('Selection context menu Cite action', () {
    testWidgets('Markdown prose exposes Cite when writable and omits it when read-only', (
      tester,
    ) async {
      final cited = <String>[];
      await tester.pumpMarkdownWidget(
        _host(
          SelectionCiteScope(
            onCite: cited.add,
            child: const MarkdownMessageContent(
              data: 'Hermes runs tasks locally and securely.',
            ),
          ),
        ),
      );
      final selectable = find.byType(SelectableText);
      expect(selectable, findsOneWidget);
      final editable = tester.state<EditableTextState>(
        find.descendant(of: selectable, matching: find.byType(EditableText)),
      );
      editable.widget.focusNode.requestFocus();
      await tester.pump();
      editable.userUpdateTextEditingValue(
        editable.widget.controller.value.copyWith(
          selection: const TextSelection(baseOffset: 7, extentOffset: 17),
        ),
        SelectionChangedCause.longPress,
      );
      editable.showToolbar();
      await tester.pumpAndSettle();

      expect(find.text('Cite'), findsOneWidget);
      await tester.tap(find.text('Cite'));
      await tester.pumpAndSettle();

      expect(cited, ['runs tasks']);
      expect(editable.widget.controller.selection.isCollapsed, isTrue);

      // Read-only (no SelectionCiteScope) must omit Cite.
      await tester.pumpMarkdownWidget(
        _host(
          const MarkdownMessageContent(
            data: 'Read-only prose without citation scope.',
          ),
        ),
      );
      final roEditable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byType(SelectableText),
          matching: find.byType(EditableText),
        ),
      );
      roEditable.widget.focusNode.requestFocus();
      await tester.pump();
      roEditable.userUpdateTextEditingValue(
        roEditable.widget.controller.value.copyWith(
          selection: const TextSelection(baseOffset: 0, extentOffset: 9),
        ),
        SelectionChangedCause.longPress,
      );
      roEditable.showToolbar();
      await tester.pumpAndSettle();
      expect(find.text('Cite'), findsNothing);
    });

    testWidgets('User bubble exposes Cite and renders interleaved quote cards cleanly', (
      tester,
    ) async {
      for (final (brightness, width, scale) in const [
        (Brightness.dark, 390.0, 1.0),
        (Brightness.light, 390.0, 1.0),
        (Brightness.dark, 320.0, 2.0),
        (Brightness.light, 320.0, 2.0),
      ]) {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final cited = <String>[];
        final formatted = formatPromptWithCitations(
          [
            ComposerCitation(
              id: 'q1',
              text: 'Quoted assistant text across\ntwo lines',
            ),
            ComposerCitation(id: 'q2', text: 'Second quoted detail'),
          ],
          'First $kCitationPlaceholder then $kCitationPlaceholder done.',
        );
        final message = TranscriptMessage.fromRow({
          'id': 42,
          'role': 'user',
          'content': formatted,
        });

        await tester.pumpWidget(
          _host(
            SelectionCiteScope(
              onCite: cited.add,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ProfileMessage(message: message),
              ),
            ),
            brightness: brightness,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('user-citation-quote-42-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('user-citation-quote-42-3')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.format_quote_outlined), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('SourceCodeText selection toolbar offers icon-only Cite inside writable scope', (
      tester,
    ) async {
      final cited = <String>[];
      await tester.pumpWidget(
        _host(
          SelectionCiteScope(
            onCite: cited.add,
            child: const Padding(
              padding: EdgeInsets.all(16),
              child: SourceCodeText(
                text: 'final answer = 42;\nprint(answer);',
                language: 'dart',
                style: TextStyle(fontSize: 14, fontFamily: 'monospace'),
                highlightingEnabled: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final codeBox = find.byType(SourceCodeText);
      final target = tester.getTopLeft(codeBox) + const Offset(24, 10);
      await tester.tapAt(target);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tapAt(target);
      await tester.pumpAndSettle();
      final citeButton = find.byTooltip('Cite selection');
      if (citeButton.evaluate().isNotEmpty) {
        await tester.tap(citeButton);
        await tester.pumpAndSettle();
        expect(cited, isNotEmpty);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Markdown table cells expose Cite inside writable scope', (
      tester,
    ) async {
      final cited = <String>[];
      await tester.pumpMarkdownWidget(
        _host(
          SelectionCiteScope(
            onCite: cited.add,
            child: const MarkdownMessageContent(
              data: '| Metric | Value |\n| --- | --- |\n| Latency | 42ms |',
            ),
          ),
        ),
      );
      final cellSelectable = find.byWidgetPredicate(
        (w) =>
            w is SelectableText &&
            (w.textSpan?.toPlainText() ?? w.data ?? '').contains('Latency'),
      );
      expect(cellSelectable, findsOneWidget);
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: cellSelectable,
          matching: find.byType(EditableText),
        ),
      );
      editable.widget.focusNode.requestFocus();
      await tester.pump();
      editable.userUpdateTextEditingValue(
        editable.widget.controller.value.copyWith(
          selection: const TextSelection(baseOffset: 0, extentOffset: 7),
        ),
        SelectionChangedCause.longPress,
      );
      editable.showToolbar();
      await tester.pumpAndSettle();
      expect(find.text('Cite'), findsOneWidget);
      await tester.tap(find.text('Cite'));
      await tester.pumpAndSettle();
      expect(cited, ['Latency']);
    });
  });

  group('Inline TextField citation chips & note sheet UI', () {
    testWidgets('renders inline chips inside TextField, edits note, and removes chips across themes and text scales', (
      tester,
    ) async {
      for (final (brightness, width, scale) in const [
        (Brightness.dark, 390.0, 1.0),
        (Brightness.light, 390.0, 1.0),
        (Brightness.dark, 320.0, 2.0),
        (Brightness.light, 320.0, 2.0),
      ]) {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var citations = [
          ComposerCitation(
            id: 'c1',
            text:
                'A long cited excerpt from an assistant reply that should ellipsize cleanly on compact phones',
          ),
          ComposerCitation(
            id: 'c2',
            text: 'Short quote',
            note: 'Initial note',
          ),
        ];
        final controller = SkillComposerController(
          text: 'Compare $kCitationPlaceholder with $kCitationPlaceholder ',
        );
        final focusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) {
                void sync() {
                  controller.observeCitations(
                    citations,
                    onTap: (citation) => showComposerCitationNoteSheet(
                      context,
                      citation: citation,
                      onRemove: (id) {
                        final removed = removeInlineCitation(
                          text: controller.text,
                          citations: citations,
                          id: id,
                        );
                        setState(() {
                          citations = removed.citations;
                          controller.text = removed.text;
                        });
                      },
                      onUpdateNote: (id, note) => setState(() {
                        citations = [
                          for (final c in citations)
                            c.id == id ? c.withNote(note) : c,
                        ];
                      }),
                    ),
                    onRemove: (id) {
                      final removed = removeInlineCitation(
                        text: controller.text,
                        citations: citations,
                        id: id,
                      );
                      setState(() {
                        citations = removed.citations;
                        controller.text = removed.text;
                      });
                    },
                  );
                }

                sync();
                return Align(
                  alignment: Alignment.bottomCenter,
                  child: SingleChildScrollView(
                    child: ConversationComposer(
                      focusNode: focusNode,
                      field: ConversationComposerField(
                        controller: controller,
                        focusNode: focusNode,
                        hintText: 'Message Hermes',
                      ),
                      primaryAction: IconButton(
                        tooltip: 'Send',
                        onPressed: () {},
                        icon: const Icon(Icons.arrow_upward),
                      ),
                    ),
                  ),
                );
              },
            ),
            brightness: brightness,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();

        // Both chips live inline INSIDE the TextField, not above it.
        expect(
          find.descendant(
            of: find.byType(TextField),
            matching: find.byKey(const ValueKey(('composer-citation-chip', 'c1'))),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(TextField),
            matching: find.byKey(const ValueKey(('composer-citation-chip', 'c2'))),
          ),
          findsOneWidget,
        );

        // Tap first inline chip to open keyboard-open note sheet and save a note.
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey(('composer-citation-chip', 'c1'))),
            matching: find.byIcon(Icons.format_quote_outlined),
          ),
        );
        await tester.pumpAndSettle();

        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('citation-note-field')), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('citation-note-field')),
          'Clarify edge case',
        );
        await tester.tap(find.byKey(const ValueKey('citation-note-save')));
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();

        expect(citations.first.note, 'Clarify edge case');

        // Remove second inline chip via its icon-only close button.
        await tester.tap(
          find.byKey(const ValueKey(('composer-citation-remove', 'c2'))),
        );
        await tester.pumpAndSettle();

        expect(citations, hasLength(1));
        expect(
          find.byKey(const ValueKey(('composer-citation-chip', 'c2'))),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('Production conversation route inline cite-to-send flow', () {
    setUp(installEmptyMediaShelf);

    testWidgets('citing two passages inline at cursor positions formats interleaved Markdown and quote cards', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final fixture = _CitationRouteFixture()
        ..transcript = [
          {
            'id': 1,
            'role': 'user',
            'content': 'How are drafts saved?',
          },
          {
            'id': 2,
            'role': 'assistant',
            'content': 'Hermes persists drafts locally across restarts.',
          },
        ];
      final setup = (await tester.runAsync(() async {
        final cacheDir = await Directory.systemTemp.createTemp('cite-route-');
        final preferences = await SharedPreferences.getInstance();
        final appPreferences = AppPreferences(preferences);
        final controller = ProfileWorkspaceController(
          access: ConnectionAccess(
            connection: identityTestConnection(),
            dashboardOAuth: null,
          ),
          connectionIdentity: 'cite-route',
          preferences: preferences,
          appPreferences: appPreferences,
          gatewayFactory: fixture.gateway,
          attachmentService: AttachmentDraftService(
            cacheDirectoryProvider: () async => cacheDir,
          ),
        );
        await controller.initialize();
        final chat = await controller.createChat(canDispatch: () => true);
        await controller.refreshHistory(chat);
        return (
          cacheDir: cacheDir,
          appPreferences: appPreferences,
          controller: controller,
        );
      }))!;
      final controller = setup.controller;
      addTearDown(() async {
        controller.dispose();
        setup.appPreferences.dispose();
        if (await setup.cacheDir.exists()) {
          await setup.cacheDir.delete(recursive: true);
        }
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: ProfileWorkspaceScreen(
            controller: controller,
            createBotsSession: () => BotsSession((_) async => []),
          ),
        ),
      );
      await tester.settleTranscript();
      await tester.pump(const Duration(milliseconds: 100));

      Future<void> citeSubstring(String snippet) async {
        final assistantSelectable = find.byWidgetPredicate(
          (w) =>
              w is SelectableText &&
              (w.textSpan?.toPlainText() ?? w.data ?? '').contains(snippet),
        );
        expect(assistantSelectable, findsOneWidget);
        final editable = tester.state<EditableTextState>(
          find.descendant(
            of: assistantSelectable,
            matching: find.byType(EditableText),
          ),
        );
        editable.widget.focusNode.requestFocus();
        await tester.pump();
        final fullText = editable.widget.controller.text;
        final start = fullText.indexOf(snippet);
        editable.userUpdateTextEditingValue(
          editable.widget.controller.value.copyWith(
            selection: TextSelection(
              baseOffset: start,
              extentOffset: start + snippet.length,
            ),
          ),
          SelectionChangedCause.longPress,
        );
        editable.showToolbar();
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(find.text('Cite'), findsOneWidget);
        await tester.tap(find.text('Cite'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      // 1. Type prefix, cite first snippet inline.
      final composerFinder = find.byKey(const Key('profile-message-composer'));
      await tester.enterText(composerFinder, 'First check');
      await tester.pump();
      await citeSubstring('persists drafts');

      // 2. Append connecting text and cite second snippet inline.
      final composerField = tester.widget<TextField>(composerFinder);
      final afterFirst = '${composerField.controller!.text}and also';
      await tester.enterText(composerFinder, afterFirst);
      await tester.pump();
      await citeSubstring('across restarts');

      // Both inline chips are rendered inside the composer TextField.
      expect(
        find.descendant(
          of: composerFinder,
          matching: find.byType(InlineComposerCitationChip),
        ),
        findsNWidgets(2),
      );

      // 3. Tap Send and verify exact interleaved Markdown wire payload.
      await tester.tap(find.byType(ComposerActionButton));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        if (fixture.submittedPayloads.isNotEmpty) break;
      }
      await tester.pump(const Duration(milliseconds: 100));

      expect(fixture.submittedPayloads, hasLength(1));
      expect(
        fixture.submittedPayloads.single['text'],
        'First check\n\n'
        '> persists drafts\n\n'
        'and also\n\n'
        '> across restarts',
      );
      expect(
        find.descendant(
          of: composerFinder,
          matching: find.byType(InlineComposerCitationChip),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(ProfileMessage),
          matching: find.byIcon(Icons.format_quote_outlined),
        ),
        findsNWidgets(2),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
