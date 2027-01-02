import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/gateway_approval.dart';
import 'package:wing/core/widgets/notification_approval_review.dart';
import 'package:wing/core/widgets/gateway_approval_panel.dart';

void main() {
  testWidgets('failed decision keeps review open and retries only explicitly', (
    tester,
  ) async {
    final changes = ChangeNotifier();
    addTearDown(changes.dispose);
    var attempts = 0;
    final gate = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => NotificationApprovalReview(
                request: GatewayApprovalRequest.fromEventData({
                  'command': 'print(1)',
                  'file_diff': {
                    'path': 'report.txt',
                    'diff': '+masked',
                    'partial': true,
                  },
                  'choices': ['once', 'deny'],
                }),
                choice: 'once',
                changes: changes,
                offline: () => false,
                pending: () => true,
                submit: () async {
                  attempts++;
                  if (attempts == 1) {
                    await gate.future;
                    throw StateError('offline');
                  }
                },
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Partial preview'), findsOneWidget);
    await tester.tap(find.byTooltip('Allow once'));
    await tester.pump();
    expect(find.bySemanticsLabel('Sending approval decision'), findsOneWidget);
    expect(
      find
          .descendant(
            of: find.byType(NotificationApprovalReview),
            matching: find.byType(CircularProgressIndicator),
          )
          .hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Sending decision…'), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Review command'), findsOneWidget);
    expect(find.byType(ApprovalRequestDetails), findsOneWidget);
    expect(
      find.text('Decision not confirmed. Check the connection, then retry.'),
      findsOneWidget,
    );
    changes.notifyListeners();
    await tester.pumpAndSettle();
    expect(attempts, 1);
    await tester.tap(find.byTooltip('Allow once'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Review command'), findsNothing);
  });

  testWidgets('spend approval notification review shows cost and approves once', (
    tester,
  ) async {
    final changes = ChangeNotifier();
    addTearDown(changes.dispose);
    var submitted = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => NotificationApprovalReview(
                request: GatewayApprovalRequest.fromEventData({
                  'approval_kind': 'spend',
                  'title': 'Start this paid video?',
                  'command': 'veo-3 · 8s clip',
                  'description': 'Price: \$1.20 · Balance: \$18.80',
                  'choices': ['once', 'deny'],
                }),
                choice: 'once',
                changes: changes,
                offline: () => false,
                pending: () => true,
                submit: () async {
                  submitted++;
                },
              ),
            ),
            child: const Text('Open spend'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open spend'));
    await tester.pumpAndSettle();
    expect(find.text('Start this paid video?'), findsOneWidget);
    expect(find.text('Price: \$1.20 · Balance: \$18.80'), findsOneWidget);
    expect(find.text('Approve this paid action once.'), findsOneWidget);
    await tester.tap(find.byTooltip('Allow once'));
    await tester.pumpAndSettle();
    expect(submitted, 1);
  });
}
