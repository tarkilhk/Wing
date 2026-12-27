/// Manual Android verification of the shipped profile screen with isolated data.
/// Debug entry point only. Never install this fixture as Wing.
library;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import '../test/support/profile_intelligence_fixture.dart';
import 'support/profile_fixture_root.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final fixture = ProfileIntelligenceFixture();
  final preferences = await SharedPreferences.getInstance();
  final appPreferences = AppPreferences(preferences);
  final controller = ProfileWorkspaceController(
    appPreferences: appPreferences,
    access: ConnectionAccess(
      connection: SavedConnection(
        id: 'intelligence-device-qa',
        label: 'Picker verification',
        host: '127.0.0.1',
        port: 1,
        apiKey: '',
      ),
      dashboardOAuth: null,
    ),
    connectionIdentity: 'intelligence-device-qa',
    preferences: preferences,
    gatewayFactory: fixture.gateway,
  );
  await controller.initialize();
  await controller.createChat(canDispatch: () => true);
  runProfileFixturePreview(controller);
}
