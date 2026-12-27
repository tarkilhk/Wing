import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';

import '../../test/helpers/journey_controls.dart';
import '../../test/support/existing_backend_login.dart';
import 'journey_capture.dart';

Future<void> runAdminProdJourney(
  WidgetTester tester,
  String name,
  Future<void> Function(ProfileAdministration) body, {
  String connectionIdPrefix = 'hermes-next-admin-prod',
}) async {
  const url = String.fromEnvironment('WING_HERMES_URL');
  const loginFile = String.fromEnvironment('WING_HERMES_LOGIN_FILE');
  const profileName = String.fromEnvironment('WING_QA_PROFILE');
  expect(url.isNotEmpty && loginFile.isNotEmpty, isTrue);
  expect(
    profileName.startsWith('wing-qa-') &&
        HermesProfile.isCanonicalName(profileName),
    isTrue,
    reason: 'Runner must supply its uniquely owned blank QA profile',
  );
  final connection = await readExistingBackendConnection(
    url: url,
    loginFile: loginFile,
    id: '$connectionIdPrefix-$name',
  );
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final appPreferences = AppPreferences(preferences);
  expect(
    (await appPreferences
            .admitProfileSelection(connection.id, profileName)
            .settled)
        .confirmed,
    isTrue,
  );
  final controller = ProfileWorkspaceController(
    appPreferences: appPreferences,
    access: ConnectionAccess(connection: connection, dashboardOAuth: null),
    connectionIdentity: connection.id,
    preferences: preferences,
  );
  try {
    await controller.initialize();
    expect(controller.current?.scope.profileName, profileName);
    expect(controller.current?.chat, isNull);
    await tester.pumpWidget(
      journeyCaptureBoundary(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: wingTheme(
            journeyTheme == 'dark' ? Brightness.dark : Brightness.light,
          ),
          home: ProfileWorkspaceScreen(
            controller: controller,
            onConnections: () {},
          ),
        ),
      ),
    );
    await adminProdTap(tester, find.byTooltip('Open navigation menu'));
    await adminProdTap(tester, find.text('Hermes administration'));
    await adminProdUntil(
      tester,
      () => find.text('Models and reasoning').evaluate().isNotEmpty,
      'Normal administration destination opens',
    );
    await body(controller.administration().profile(profileName));
    expect(controller.current?.scope.profileName, profileName);
    expect(controller.current?.chat, isNull);
    expect(tester.takeException(), isNull);
  } catch (error, stack) {
    if (find.byKey(const ValueKey('journey-capture')).evaluate().isNotEmpty) {
      try {
        await captureJourney(tester, 'prod-$name-failure', failure: true);
      } catch (_) {
        // Preserve the original verdict when capture itself is unavailable.
      }
    }
    Error.throwWithStackTrace(error, stack);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    appPreferences.dispose();
  }
}

T adminProdOwner<T>(WidgetTester tester) {
  final owners = Set<T>.identity()
    ..addAll(
      tester
          .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
          .map((builder) => builder.listenable)
          .whereType<T>(),
    );
  return owners.single;
}

Future<void> adminProdUntil(
  WidgetTester tester,
  bool Function() condition,
  String reason,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 70));
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  }
  expect(condition(), isTrue, reason: reason);
}

Future<void> adminProdVisible(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    Finder scrollable() => find
        .byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        )
        .hitTestable();
    await adminProdUntil(
      tester,
      () => target.evaluate().isNotEmpty || scrollable().evaluate().isNotEmpty,
      'Destination renders its controls',
    );
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        420,
        scrollable: scrollable().last,
        maxScrolls: 70,
      );
    }
  }
  await revealJourneyControl(tester, target.last);
}

Future<void> adminProdTap(WidgetTester tester, Finder target) async {
  await adminProdVisible(tester, target);
  await tapJourneyControl(tester, target.last);
  await tester.pump();
}
