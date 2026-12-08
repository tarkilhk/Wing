import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/interactive_answer.dart';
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
