import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';

import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'support/profile_actions_fixture.dart';
import 'support/profile_test_helpers.dart';
import 'support/recent_media_fixture.dart';

void main() {
  setUp(installEmptyMediaShelf);
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Camera launches once for the chat that opened the sheet', (
    tester,
  ) async {
    final fixture = ProfileActionsFixture();
    final workspace = await createTestProfileWorkspaceController(
      connection: identityTestConnection(),
      connectionIdentity: 'camera-action',
      gatewayFactory: fixture.gateway,
    );
    final controller = workspace.controller;
    final chat = await controller.createChat(canDispatch: () => true);
    final started = Completer<ProfileSessionKey>();
    final release = Completer<void>();

    await tester.pumpWidget(
      MaterialApp(
        home: ProfileWorkspaceScreen(
          createBotsSession: () => BotsSession((_) async => const []),
          controller: controller,
          onCapturePhoto: (target) async {
            started.complete(target);
            await release.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Attach file'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Photo library'), findsOneWidget);
    expect(find.byTooltip('Camera'), findsOneWidget);
    expect(find.byTooltip('Files'), findsOneWidget);

    await tester.tap(find.byTooltip('Camera'));
    await tester.pump();
    final captured = await started.future;
    expect(captured.toJson(), chat.key.toJson());
    final attachButton = find.ancestor(
      of: find.byTooltip('Attach file'),
      matching: find.byType(IconButton),
    );
    expect(tester.widget<IconButton>(attachButton).onPressed, isNull);

    release.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(attachButton).onPressed, isNotNull);
  });
}
