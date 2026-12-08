import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:wing/core/models/interactive_answer.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/interactive_answer_card.dart';

import '../test/interactive_answer_test.dart' show document, id;
import 'support/journey_capture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testJourney('Android renders Wing choices and submits the selected value', (
    tester,
  ) async {
    Map<String, dynamic>? sent;
    await tester.pumpWidget(
      journeyCaptureBoundary(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: SafeArea(
              child: ListView(
                children: [
                  InteractiveAnswerScope(
                    owner: id,
                    enabled: true,
                    read: (_) async =>
                        InteractiveAnswer.fromJson(id, {'document': document}),
                    send: (_, event) async {
                      sent = event;
                    },
                    child: const InteractiveAnswerCard(
                      id: id,
                      summary: 'Configure your status report',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weekly'));
    await tester.pumpAndSettle();
    await captureJourney(tester, 'interactive-answer-selected');
    await tester.tap(find.byTooltip('Send choices'));
    await tester.pumpAndSettle();
    expect(sent?['action']['context']['answers'], {
      'cadence': ['weekly'],
    });
    expect(find.byTooltip('Choices sent'), findsOneWidget);
    await captureJourney(tester, 'interactive-answer-submitted');
  });
}
