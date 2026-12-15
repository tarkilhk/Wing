import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:wing/core/models/answer_versions.dart';
import 'package:wing/core/models/chat_runtime.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/models/wing_plugin.dart';
import 'package:wing/core/widgets/interactive_answer_card.dart';

import '../test/helpers/journey_controls.dart';
import 'hermes_next_conversation_prod_test.dart'
    show
        ownedProductionJourney,
        productionWorkspace,
        sendProductionText,
        showProductionWorkspace,
        waitForProductionState;
import 'support/journey_capture.dart';

const _nonce = String.fromEnvironment('WING_QA_NONCE');
const _profile = String.fromEnvironment('WING_QA_PROFILE');
const _ref = String.fromEnvironment('WING_QA_PLUGIN_REF');

const cases = [
  (
    kind: 'facts',
    prompt: 'What does a canary rollout mean? Answer in one sentence.',
    form: false,
  ),
  (
    kind: 'advice',
    prompt:
        'For a critical service with good monitoring, which rollout strategy would you recommend and why?',
    form: false,
  ),
  (
    kind: 'prose',
    prompt:
        'Explain the trade-offs between a daily and a weekly status report in plain text only.',
    form: false,
  ),
  (
    kind: 'rollout',
    prompt:
        'Let me choose a rollout strategy (canary or phased) and the signals to monitor (latency, errors, or saturation). Then summarize my selections.',
    form: true,
  ),
  (
    kind: 'report',
    prompt:
        'I need to pick the cadence of my report, daily or weekly, and choose which sections to include from progress, costs and risks. Use my choices to summarize the report settings.',
    form: true,
  ),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = true;
  setUpAll(() async {
    expect(_nonce, startsWith('wing-qa-'));
    expect(_profile, _nonce);
    expect(_ref, matches(RegExp(r'^[0-9a-f]{40}$')));
    final setup = await productionWorkspace(
      'wing-a2ui-install-$_nonce',
      profile: _profile,
    );
    final gateway = setup.current!.gateway;
    bool ownsProfile() => setup.current?.scope.profileName == _nonce;
    final installed = await gateway.installPlugin(
      'https://github.com/tarkilhk/wing-hermes-plugin',
      ref: _ref,
      replaceExisting: false,
      canDispatch: ownsProfile,
      onDispatched: () {},
    );
    expect(installed['ok'], isTrue);
    expect(installed['enabled'], isTrue);
    final toggled = await gateway.putOwned(
      'tools/toolsets/${WingCardsSetup.toolset}',
      {'enabled': true},
      canDispatch: ownsProfile,
      onDispatched: () {},
    );
    expect(toggled['enabled'], isTrue);
    expect(toggled['name'], WingCardsSetup.toolset);
  });
  for (final sample in cases) {
    testJourney('Production A2UI ${sample.kind}', (tester) async {
      final owner = await productionWorkspace(
        'wing-a2ui-$_nonce',
        profile: _profile,
      );
      final gateway = owner.current!.gateway;
      await showProductionWorkspace(tester, owner);
      await ownedProductionJourney(
        tester,
        owner,
        sample.kind,
        'Wing A2UI ${sample.kind} $_nonce',
        (chat, checkpoint) async {
          await sendProductionText(tester, sample.prompt);
          String? cardId(Map<String, dynamic> row) =>
              TranscriptMessage.fromRow(row).interactiveAnswerId;
          List<String> replies() => chat.reading.messages
              .where((row) => row['role'] == 'assistant' && cardId(row) == null)
              .map(answerMessageText)
              .where((text) => text.trim().isNotEmpty)
              .toList();
          bool done() =>
              !chat.runtime.blocksTurnAdmission &&
              chat.runtime.execution == ChatExecution.completed;
          await waitForProductionState(
            tester,
            () =>
                (done() && replies().isNotEmpty) ||
                chat.runtime.pendingQuestion != null,
            'Hermes returns a completed reply for ${sample.kind}',
          );
          final clarification = chat.runtime.pendingQuestion != null;
          if (clarification) {
            debugPrint('WING_A2UI_EVAL ${sample.kind} clarification=true');
          }
          expect(chat.runtime.error, isNull);
          final history = await gateway.history(chat.key.sessionId);
          final callIds = {
            for (final row in history.rows)
              if (row['role'] == 'assistant' && row['tool_calls'] is List)
                for (final call in row['tool_calls'] as List)
                  if (call is Map &&
                      call['function']?['name'] == 'wing_present_ui')
                    call['id'] as String,
            // Hermes records the underlying tool on a deferred tool_call result.
            for (final row in history.rows)
              if (row['role'] == 'tool' &&
                  row['tool_name'] == 'wing_present_ui')
                row['tool_call_id'] as String,
          };
          debugPrint(
            'WING_A2UI_EVAL ${sample.kind} tool_calls=${callIds.length}',
          );
          expect(
            callIds,
            sample.form ? isNotEmpty : isEmpty,
            reason:
                'Measure the model decision independently of whether a card could be delivered.',
          );
          if (sample.form) {
            for (final row in history.rows.where(
              (row) =>
                  row['role'] == 'tool' &&
                  callIds.contains(row['tool_call_id']),
            )) {
              final raw = row['content'];
              if (raw is! String) continue;
              final result = jsonDecode(raw);
              if (result is! Map) continue;
              final key = result['surface_id'];
              if (key is! String) continue;
              final answer = await owner.readInteractiveAnswer(chat, key);
              final components =
                  answer.document['createSurface']['components'] as List;
              final pickers = components
                  .where((item) => item['component'] == 'ChoicePicker')
                  .length;
              debugPrint(
                'WING_A2UI_EVAL ${sample.kind} generated_pickers=$pickers delivery=${result['delivery']?['status'] ?? result['delivery']?['error'] ?? 'unconfirmed'}',
              );
              expect(pickers, 2);
              if (result['delivery']?['error'] == 'consent_required') {
                fail(
                  'Hermes requires its conversation.cards grant for this QA profile.',
                );
              }
            }
          }
          expect(
            clarification,
            isFalse,
            reason: 'Hermes opened a clarification request for ${sample.kind}.',
          );
          if (sample.form) {
            await waitForProductionState(
              tester,
              () => find.byTooltip('Send choices').evaluate().isNotEmpty,
              'Hermes posts an interactive card and Wing renders its controls for ${sample.kind}',
            );
          }
          final saved = sample.form
              ? await gateway.history(chat.key.sessionId)
              : history;
          final ids = saved.rows.map(cardId).whereType<String>().toList();
          expect(ids.length, sample.form ? 1 : 0, reason: sample.prompt);
          expect(
            find.byType(InteractiveAnswerCard),
            sample.form ? findsOneWidget : findsNothing,
          );
          if (!sample.form) {
            await captureJourney(tester, 'a2ui-${sample.kind}');
            return;
          }
          final id = ids.single;
          final answer = await owner.readInteractiveAnswer(chat, id);
          final fields =
              (answer.document['createSurface']['components'] as List).where(
                (field) => field['component'] == 'ChoicePicker',
              );
          expect(fields.length, 2);
          final selected = <String, List<String>>{};
          final labels = <String>[];
          for (final field in fields) {
            final options = (field['options'] as List).cast<Map>();
            final count = field['variant'] == 'multipleSelection' ? 2 : 1;
            final values = <String>[];
            for (final option in options.take(count)) {
              final label = option['label'] as String;
              final tile = find.descendant(
                of: find.byType(InteractiveAnswerCard),
                matching: find.text(label),
              );
              await revealJourneyControl(tester, tile);
              await tapJourneyControl(tester, tile);
              values.add(option['value'] as String);
              labels.add(label);
            }
            selected[field['id'] as String] = values;
          }
          await captureJourney(tester, 'a2ui-${sample.kind}-selected');
          final initial = replies().length;
          final send = find.byTooltip('Send choices');
          await revealJourneyControl(tester, send);
          await tapJourneyControl(tester, send);
          await waitForProductionState(
            tester,
            () => done() && replies().length > initial,
            'Hermes completes a second turn after the user submits ${sample.kind}',
          );
          final result = (await owner.readInteractiveAnswer(
            chat,
            id,
          )).response!;
          expect(result['event']['version'], '1.0');
          expect(result['event']['action']['surfaceId'], id);
          expect(result['event']['action']['context']['answers'], selected);
          expect(result['admission_id'], isNotEmpty);
          expect(
            labels.any(
              (label) =>
                  replies().last.toLowerCase().contains(label.toLowerCase()),
            ),
            isTrue,
            reason:
                'The follow-up mentions a choice the person actually selected.',
          );
          await captureJourney(tester, 'a2ui-${sample.kind}-received');
          await checkpoint();
        },
      );
    });
  }
}
