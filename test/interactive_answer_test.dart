import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/interactive_answer.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/widgets/interactive_answer_card.dart';

const id = 'ui_0123456789abcdef0123456789abcdef01234567';

final document = <String, dynamic>{
  'version': '1.0',
  'createSurface': {
    'surfaceId': id,
    'catalogId': wingAnswerCatalog,
    'components': [
      {
        'id': 'root',
        'component': 'Column',
        'children': ['cadence'],
      },
      {
        'id': 'cadence',
        'component': 'ChoicePicker',
        'label': 'Report cadence',
        'variant': 'mutuallyExclusive',
        'value': {'@path': '/answers/cadence'},
        'options': [
          {'label': 'Daily', 'value': 'daily'},
          {'label': 'Weekly', 'value': 'weekly'},
        ],
      },
    ],
    'dataModel': {
      'answers': {'cadence': <String>[]},
    },
  },
};

void main() {
  test('Only the matching saved Wing card can open a form', () {
    Map<String, dynamic> row({
      String role = 'user',
      String plugin = 'wing',
      String ref = id,
    }) => {
      'role': role,
      'display_kind': 'plugin_card',
      'display_metadata': {
        'display_text': 'Choose a cadence',
        'plugin_card': {
          'plugin_id': plugin,
          'card_id': id,
          'directive': {
            'name': 'wing-interactive-answer',
            'attrs': {'id': ref},
          },
        },
      },
    };
    expect(TranscriptMessage.fromRow(row()).interactiveAnswerId, id);
    for (final stray in [
      row(role: 'assistant'),
      row(plugin: 'another-plugin'),
      row(ref: 'other'),
      {'role': 'assistant', 'content': document.toString()},
    ]) {
      expect(TranscriptMessage.fromRow(stray).interactiveAnswerId, isNull);
    }
  });

  testWidgets(
    'inactive cards API explains activation instead of a generic load failure',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InteractiveAnswerScope(
              owner: id,
              enabled: true,
              read: (_) async => throw const InteractiveAnswerLoadFailure(
                wingCardsRestartMessage,
              ),
              send: (_, _) async {},
              child: const InteractiveAnswerCard(
                id: id,
                summary: 'Weekend choices',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(wingCardsRestartMessage), findsOneWidget);
      expect(find.text('Could not load this answer.'), findsNothing);
    },
  );

  testWidgets('Multiple choices submit exactly the options still selected', (
    tester,
  ) async {
    final body = Map<String, dynamic>.from(document['createSurface']);
    final question = Map<String, dynamic>.from(
      (body['components'] as List).last,
    );
    question['variant'] = 'multipleSelection';
    body['components'] = [(body['components'] as List).first, question];
    Map<String, dynamic>? received;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveAnswerScope(
            owner: id,
            enabled: true,
            read: (_) async => InteractiveAnswer({
              'version': '1.0',
              'createSurface': body,
            }, null),
            send: (_, event) async {
              received = event;
            },
            child: const InteractiveAnswerCard(
              id: id,
              summary: 'Select the report schedules',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['Daily', 'Weekly', 'Daily']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Send choices'));
    await tester.pumpAndSettle();
    expect(received?['action']['context']['answers'], {
      'cadence': ['weekly'],
    });
  });

  testWidgets('A confirmed answer restores choices without sending again', (
    tester,
  ) async {
    final response = {
      'admission_id': 'confirmed',
      'event': {
        'version': '1.0',
        'action': {
          'context': {
            'answers': {
              'cadence': ['weekly'],
            },
          },
        },
      },
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveAnswerScope(
            owner: id,
            enabled: true,
            read: (_) async => InteractiveAnswer(document, response),
            send: (_, _) =>
                throw StateError('Reading a form attempted to submit'),
            child: const InteractiveAnswerCard(
              id: id,
              summary: 'Report settings',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Choices sent'), findsOneWidget);
    expect(find.byTooltip('Send choices'), findsNothing);
    final selected = tester.widget<RadioGroup<String>>(
      find.byType(RadioGroup<String>),
    );
    expect(selected.groupValue, 'weekly');
  });

  testWidgets(
    'Native picker submits its A2UI action and retries the same selection',
    (tester) async {
      final events = <Map<String, dynamic>>[];
      var response = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InteractiveAnswerScope(
              owner: id,
              enabled: true,
              read: (_) async =>
                  InteractiveAnswer.fromJson(id, {'document': document}),
              send: (_, event) {
                events.add(event);
                return response.future;
              },
              child: const InteractiveAnswerCard(
                id: id,
                summary: 'Configure your report',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Report cadence'), findsOneWidget);
      await tester.tap(find.byTooltip('Send choices'));
      await tester.pump();
      expect(find.text('Choose an answer for each question.'), findsOneWidget);
      expect(events, isEmpty);
      await tester.tap(find.text('Weekly'));
      await tester.pump();
      await tester.tap(find.byTooltip('Send choices'));
      await tester.pump();
      expect(events.single['version'], '1.0');
      final action = events.single['action'];
      expect(action['surfaceId'], id);
      expect(action['context'], {
        'answers': {
          'cadence': ['weekly'],
        },
      });
      expect(find.byTooltip('Send choices'), findsNothing);
      response.completeError(StateError('lost receipt'));
      await tester.pump();
      expect(find.byTooltip('Retry sending choices'), findsOneWidget);
      response = Completer<void>();
      await tester.tap(find.byTooltip('Retry sending choices'));
      await tester.pump();
      expect(events.last, events.first);
      response.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Choices sent'), findsOneWidget);
    },
  );
}
