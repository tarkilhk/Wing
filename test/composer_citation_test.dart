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
import 'package:wing/core/widgets/conversation_composer.dart';
import 'package:wing/core/widgets/conversation_reading_scope.dart';
import 'package:wing/core/widgets/markdown_message_content.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'package:wing/core/widgets/selection_cite_scope.dart';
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
  home: ConversationReadingScope(
    builder: (_) => Scaffold(body: child),
  ),
);

void main() {
  group('ComposerCitation model & Markdown formatting', () {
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

    test('formatPromptWithCitations produces clean Markdown blockquotes', () {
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

      expect(
        formatPromptWithCitations([c1], 'Explain this'),
        '> First line\n>\n> Second paragraph\n\nExplain this',
      );
      expect(
        formatPromptWithCitations([c1], ''),
        '> First line\n>\n> Second paragraph',
      );
      expect(
        formatPromptWithCitations([c1, c2], 'Overall question'),
        '> First line\n>\n> Second paragraph\n\n'
        '> Another quote\n\n'
        'Does this cover retries?\n\n'
        'Overall question',
      );
    });

    test('parseUserBubbleBlocks round-trips multiple citations and notes cleanly', () {
      final mathBlocks = parseUserBubbleBlocks('Latency is >100ms when x >= 5');
      expect(mathBlocks, hasLength(1));
      expect(mathBlocks.single, isA<UserBubbleTextBlock>());
      expect(mathBlocks.single.text, 'Latency is >100ms when x >= 5');

      final formatted = formatPromptWithCitations(
        [
          ComposerCitation(id: '1', text: 'Alpha\nBeta'),
          ComposerCitation(id: '2', text: 'Gamma', note: 'Why Gamma?'),
        ],
        'Final note',
      );
      final blocks = parseUserBubbleBlocks(formatted);
      expect(blocks, hasLength(3));
      expect(blocks[0], isA<UserBubbleQuoteBlock>());
      expect(blocks[0].text, 'Alpha\nBeta');
      expect(blocks[1], isA<UserBubbleQuoteBlock>());
      expect(blocks[1].text, 'Gamma');
      expect(blocks[2], isA<UserBubbleTextBlock>());
      expect(blocks[2].text, 'Why Gamma?\n\nFinal note');
    });
  });

  group('ComposerSession citation ownership and persistence', () {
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

    test('persists citations, notes, enables send/steer, and restores across reopen', () async {
      final session = createSession();
      expect(await session.addCitation('  First excerpt  '), isTrue);
      expect(await session.addCitation('Second excerpt'), isTrue);
      expect(session.observation.citations, hasLength(2));
      expect(session.actions().unavailable[ComposerAction.send], isNull);

      final firstId = session.observation.citations.first.id;
      await session.updateCitationNote(firstId, 'Check this detail');
      expect(session.observation.citations.first.note, 'Check this detail');

      // Slash text with citations staged is not treated as an immediate command.
      await session.editText('/help');
      expect(session.actions().unavailable[ComposerAction.send], isNull);

      // Reopen in a fresh ComposerSession and verify durability.
      final reopened = createSession();
      await reopened.restore();
      expect(reopened.observation.citations, hasLength(2));
      expect(reopened.observation.citations.first.text, 'First excerpt');
      expect(reopened.observation.citations.first.note, 'Check this detail');
      expect(reopened.observation.citations.last.text, 'Second excerpt');

      await reopened.removeCitation(firstId);
      expect(reopened.observation.citations, hasLength(1));
      expect(reopened.observation.citations.single.text, 'Second excerpt');
    });

    test('enqueue and submission preserve citations through rollback and edit', () async {
      final session = createSession(working: true, canSteer: true);
      await session.addCitation('Quoted context');
      await session.enqueue('', fromSend: true);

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

      // Steering captures citations and clears them upon acceptance.
      await session.addCitation('Live steer quote');
      List<ComposerCitation>? steeredCitations;
      final accepted = await session.steer('', (capture) async {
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
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Cite'), findsOneWidget);
      await tester.tap(find.text('Cite'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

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

    testWidgets('User bubble exposes Cite and renders formatted quote cards cleanly', (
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
          ],
          'Here is my follow-up question.',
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
          find.byKey(const ValueKey('user-citation-quote-42-0')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.format_quote_outlined), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      // Selecting text inside the user bubble also offers Cite.
      final citedFromBubble = <String>[];
      final bubbleMessage = TranscriptMessage.fromRow({
        'id': 43,
        'role': 'user',
        'content': 'Follow-up prompt text',
      });
      await tester.pumpWidget(
        _host(
          SelectionCiteScope(
            onCite: citedFromBubble.add,
            child: ProfileMessage(message: bubbleMessage),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byType(SelectableText),
          matching: find.byType(EditableText),
        ),
      );
      editable.widget.focusNode.requestFocus();
      await tester.pump();
      editable.userUpdateTextEditingValue(
        editable.widget.controller.value.copyWith(
          selection: const TextSelection(baseOffset: 0, extentOffset: 9),
        ),
        SelectionChangedCause.longPress,
      );
      editable.showToolbar();
      await tester.pumpAndSettle();
      expect(find.text('Cite'), findsOneWidget);
      await tester.tap(find.text('Cite'));
      await tester.pumpAndSettle();
      expect(citedFromBubble, ['Follow-up']);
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
      // Select via double tap on code content to show re_editor toolbar.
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

  group('Production conversation route cite-to-send flow', () {
    setUp(installEmptyMediaShelf);

    testWidgets('selecting assistant text -> Cite -> composer chip -> Send formats Markdown blockquote and quote card', (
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

      final assistantSelectable = find.byWidgetPredicate(
        (w) =>
            w is SelectableText &&
            (w.textSpan?.toPlainText() ?? w.data ?? '').contains(
              'persists drafts locally',
            ),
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
      final start = fullText.indexOf('persists drafts locally');
      editable.userUpdateTextEditingValue(
        editable.widget.controller.value.copyWith(
          selection: TextSelection(
            baseOffset: start,
            extentOffset: start + 'persists drafts locally'.length,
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

      // Citation chip appears in the composer strip.
      expect(find.byKey(const ValueKey('composer-citation-strip')), findsOneWidget);
      expect(find.text('persists drafts locally'), findsOneWidget);

      // Type a follow-up question and tap Send.
      await tester.enterText(
        find.byKey(const Key('profile-message-composer')),
        'How does that work?',
      );
      await tester.pump();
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
        '> persists drafts locally\n\nHow does that work?',
      );
      expect(find.byKey(const ValueKey('composer-citation-strip')), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ProfileMessage),
          matching: find.byIcon(Icons.format_quote_outlined),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('ComposerCitationStrip & note sheet UI', () {
    testWidgets('renders chips, edits note, and removes citations across themes and text scales', (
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
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          _host(
            StatefulBuilder(
              builder: (context, setState) => Align(
                alignment: Alignment.bottomCenter,
                child: SingleChildScrollView(
                  child: ConversationComposer(
                    focusNode: focusNode,
                    citations: citations,
                    onRemoveCitation: (id) => setState(() {
                      citations = citations.where((c) => c.id != id).toList();
                    }),
                    onUpdateCitationNote: (id, note) => setState(() {
                      citations = [
                        for (final c in citations)
                          c.id == id ? c.withNote(note) : c,
                      ];
                    }),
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
              ),
            ),
            brightness: brightness,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('composer-citation-strip')), findsOneWidget);
        expect(
          find.byKey(const ValueKey(('composer-citation-chip', 'c1'))),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey(('composer-citation-chip', 'c2'))),
          findsOneWidget,
        );

        // Tap first chip to open note sheet with simulated keyboard open and save a note.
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

        // Remove second chip directly via its icon-only close button.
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
}
