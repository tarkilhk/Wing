import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_connection_identity.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/main.dart';

Future<void> waitForLiveQaCondition(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 30),
  bool checkExceptions = false,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (checkExceptions) {
      expect(tester.takeException(), isNull);
    }
  }
  expect(condition(), isTrue);
}

Future<ProfileWorkspaceController> mountLiveQaWorkspace(
  WidgetTester tester, {
  required int port,
  required String connectionId,
  required String label,
  String profileName = 'android-qa-a',
  bool resetMockPreferences = false,
  Duration timeout = const Duration(seconds: 30),
  bool checkExceptions = false,
}) async {
  if (resetMockPreferences) {
    SharedPreferences.setMockInitialValues({});
  }
  final preferences = await SharedPreferences.getInstance();
  final manager = await ConnectionManager.create(preferences);
  final connection = SavedConnection(
    id: connectionId,
    label: label,
    host: '127.0.0.1',
    port: port,
    dashboardPortOverride: port,
    apiKey: '',
  );
  await manager.importConnections(
    [connection],
    replaceExisting: false,
    canCommit: () => true,
  );
  await preferences.setString('last_connection_id', connection.id);
  final appPreferences = AppPreferences(preferences);
  addTearDown(appPreferences.dispose);
  expect(
    (await appPreferences
            .admitProfileSelection(
              await ProfileConnectionIdentity().resolve(connection),
              profileName,
            )
            .settled)
        .confirmed,
    isTrue,
  );
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpWidget(
    WingApp(connManager: manager, appPreferences: appPreferences),
  );
  await waitForLiveQaCondition(
    tester,
    () => find.byType(ProfileWorkspaceScreen).evaluate().isNotEmpty,
    timeout: timeout,
    checkExceptions: checkExceptions,
  );
  final controller = tester
      .widget<ProfileWorkspaceScreen>(find.byType(ProfileWorkspaceScreen))
      .controller;
  await waitForLiveQaCondition(
    tester,
    () => controller.current != null || controller.error != null,
    timeout: timeout,
    checkExceptions: checkExceptions,
  );
  return controller;
}
