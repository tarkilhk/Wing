import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/admin_hermes_guide.dart';
import 'package:wing/core/screens/administration/admin_identity_page.dart';
import 'package:wing/core/screens/administration/admin_memory_page.dart';
import 'package:wing/core/screens/administration/admin_settings_page.dart';
import 'package:wing/core/screens/administration/administration_content.dart';
import 'package:wing/core/screens/bots/bots_content.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/scheduled_tasks_controller.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/adaptive_inspector_pane.dart';
import 'package:wing/core/widgets/admin_hermes_guide_pane.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import 'support/administration_fixture.dart';
import 'support/bots_fixture.dart';
import 'support/profile_browser_fixture.dart';
import 'support/scheduled_tasks_fixture.dart';

Widget _appShell(Widget child, {Brightness brightness = Brightness.dark}) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: profileWorkspaceTheme(
        wingTheme(brightness),
        accent: WorkspaceAccent.teal,
      ),
      builder: (context, inner) => StudioLoadingFrame(child: inner!),
      home: child,
    );

void main() {
  group('Bundled Hermes guide catalog', () {
    test(
      'covers every Administration destination and Behavior sub-section',
      () {
        const requiredKeys = [
          'access',
          'providers',
          'connectors',
          'messaging',
          'behavior',
          'execution',
          'approval',
          'compression',
          'reach',
          'voice',
          'skills',
          'plugins',
          'memory',
          'models',
          'helper-models',
          'scheduled-tasks',
          'identity',
          'styles',
          'profiles',
        ];
        for (final key in requiredKeys) {
          final entry = adminHermesGuideFor(key);
          expect(entry.id, key, reason: 'id for $key');
          expect(entry.title, isNotEmpty, reason: 'title for $key');
          expect(entry.configKey, isNotEmpty, reason: 'configKey for $key');
          expect(entry.fileScope, isNotEmpty, reason: 'fileScope for $key');
          expect(entry.summary, isNotEmpty, reason: 'summary for $key');
          expect(entry.gotchas, isNotEmpty, reason: 'gotchas for $key');
          expect(entry.yamlSnippet, isNotEmpty, reason: 'yamlSnippet for $key');
        }
        expect(adminHermesGuideFor(null).id, 'models');
        expect(adminHermesGuideFor('unknown-section').id, 'models');
      },
    );
  });

  group('Phase 2 DeX 3-pane — Bots', () {
    testWidgets(
      'renders Live & routines right pane with live routine switch, Group activity member jump, and Ctrl+. toggle on wide DeX (>= 1200dp)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        var atlasRoutineEnabled = true;
        final admin = AdministrationFixture('Home server')
          ..override = (method, endpoint, query, body) async {
            if (method == 'GET' && endpoint == 'profiles') {
              return {
                'profiles': [
                  {'name': 'atlas', 'display_name': 'Atlas'},
                  {'name': 'mira', 'display_name': 'Mira'},
                  {'name': 'forge', 'display_name': 'Forge'},
                ],
              };
            }
            if (method == 'GET' && endpoint == 'cron/jobs') {
              final profile = query['profile'] ?? 'atlas';
              if (profile == 'atlas') {
                return {
                  'data': [
                    taskJson(
                      id: 'atlas-morning',
                      name: 'Morning brief',
                      state: atlasRoutineEnabled ? 'scheduled' : 'paused',
                      profile: 'atlas',
                    )
                      ..['enabled'] = atlasRoutineEnabled
                      ..['schedule_display'] = 'Daily at 08:00',
                  ],
                };
              }
              return {'data': const <Map<String, dynamic>>[]};
            }
            if (method == 'POST' &&
                endpoint == 'cron/jobs/atlas-morning/pause') {
              atlasRoutineEnabled = false;
              return taskJson(
                id: 'atlas-morning',
                name: 'Morning brief',
                state: 'paused',
                profile: 'atlas',
              )
                ..['enabled'] = false
                ..['schedule_display'] = 'Daily at 08:00';
            }
            if (method == 'POST' &&
                endpoint == 'cron/jobs/atlas-morning/resume') {
              atlasRoutineEnabled = true;
              return taskJson(
                id: 'atlas-morning',
                name: 'Morning brief',
                state: 'scheduled',
                profile: 'atlas',
              )
                ..['enabled'] = true
                ..['schedule_display'] = 'Daily at 08:00';
            }
            return const {};
          };
        final fixture = BotsFixture(server: admin.server);
        fixture.profiles[0]['model'] = 'claude-sonnet-4-6';
        fixture.profiles[0]['provider'] = 'anthropic';

        final session = BotsSession((_) async => [fixture.repository]);
        addTearDown(session.dispose);
        await session.refresh();

        final openedRoutines = <String>[];
        final openedAdmin = <String>[];
        var viewState = const BotsViewState();

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Future<void> flush() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
        }

        await tester.pumpWidget(
          _appShell(
            StatefulBuilder(
              builder: (context, setState) => BotsContent(
                session: session,
                instanceHeader: const Text('Home server'),
                viewState: viewState,
                onViewChanged: (next) => setState(() => viewState = next),
                onOpenMenu: () {},
                onOpenChat: (_) async {},
                onOpenGroupMemberChat: (_, _) async {},
                onOpenGroup: (_) async {},
                acquireRoutines: (profile) =>
                    ScheduledTasksController.acquire(profile, prefs),
                onOpenRoutines: openedRoutines.add,
                onOpenAdministration: openedAdmin.add,
              ),
            ),
          ),
        );
        await flush();

        // Docked right 3rd pane is open by default on wide DeX.
        expect(find.text('Live & routines'), findsOneWidget);
        expect(find.text('AGENT ROUTINES'), findsOneWidget);
        expect(find.text('Morning brief'), findsOneWidget);
        expect(find.text('Daily at 08:00'), findsOneWidget);
        expect(find.text('AGENT SCREEN'), findsOneWidget);
        expect(find.text('PROFILE & TOOLS'), findsOneWidget);
        expect(find.text('claude-sonnet-4-6'), findsOneWidget);

        // Live pause switch mutates the routine via ScheduledTasksController.
        final routineSwitch = find.byKey(
          const ValueKey('bot-routine-switch-atlas-morning'),
        );
        expect(routineSwitch, findsOneWidget);
        await tester.tap(routineSwitch);
        await flush();
        expect(atlasRoutineEnabled, isFalse);

        // Icon-only quick actions fire callbacks.
        await tester.tap(
          find.byKey(const ValueKey('bots-inspector-open-routines')),
        );
        await flush();
        expect(openedRoutines, ['atlas']);

        await tester.tap(
          find.byKey(const ValueKey('bots-inspector-open-admin')),
        );
        await flush();
        expect(openedAdmin, ['atlas']);

        // Ctrl+. toggles the right inspector pane closed and back open.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await flush();
        expect(find.text('Live & routines'), findsNothing);

        await tester.tap(
          find.byKey(const ValueKey('adaptive-inspector-toggle')),
        );
        await flush();
        expect(find.text('Live & routines'), findsOneWidget);

        // Mount Groups surface and inspect Group activity right pane.
        final jumpedBots = <String>[];
        await tester.pumpWidget(
          _appShell(
            StatefulBuilder(
              builder: (context, setState) => BotsContent(
                mode: BotsSurfaceMode.groups,
                session: session,
                instanceHeader: const Text('Home server'),
                viewState: viewState,
                onViewChanged: (next) => setState(() => viewState = next),
                onOpenMenu: () {},
                onOpenChat: (_) async {},
                onOpenGroupMemberChat: (_, _) async {},
                onOpenGroup: (_) async {},
                onInspectBot: (bot) => jumpedBots.add(bot.profile.name),
              ),
            ),
          ),
        );
        await flush();
        expect(find.text('Group activity'), findsOneWidget);
        expect(find.text('GROUP MEMBERS'), findsOneWidget);
        expect(find.text('GROUP METADATA'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('groups-inspector-pane-open-chat')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('groups-inspector-pane-manage-members')),
          findsOneWidget,
        );

        // Clicking a group member invokes onInspectBot for that bot.
        await tester.tap(find.byKey(const ValueKey('group-member-jump-mira')));
        await flush();
        expect(jumpedBots, ['mira']);

        // Shrinking below 1200dp hides the 3rd pane cleanly.
        tester.view.physicalSize = const Size(1100, 800);
        await flush();
        expect(find.byType(AdaptiveInspectorPane), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'wide group inspector pin button pins and unpins locally via setGroupPinned',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final fixture = BotsFixture();
        final session = BotsSession((_) async => [fixture.repository]);
        addTearDown(session.dispose);
        await session.refresh();

        var viewState = const BotsViewState();
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Future<void> flush() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
        }

        await tester.pumpWidget(
          _appShell(
            StatefulBuilder(
              builder: (context, setState) => BotsContent(
                mode: BotsSurfaceMode.groups,
                session: session,
                instanceHeader: const Text('Home server'),
                viewState: viewState,
                onViewChanged: (next) => setState(() => viewState = next),
                onOpenMenu: () {},
                onOpenChat: (_) async {},
                onOpenGroupMemberChat: (_, _) async {},
                onOpenGroup: (_) async {},
              ),
            ),
          ),
        );
        await flush();

        final pinButton = find.byKey(const ValueKey('groups-inspector-pin'));
        expect(pinButton, findsOneWidget);
        expect(session.state.groups.single.pinned, isFalse);
        expect(tester.widget<IconButton>(pinButton).tooltip, 'Pin to top');

        await tester.tap(pinButton);
        await flush();
        expect(tester.takeException(), isNull);
        expect(fixture.commands, isEmpty);
        expect(session.state.groups.single.pinned, isTrue);
        expect(tester.widget<IconButton>(pinButton).tooltip, 'Unpin');

        await tester.tap(pinButton);
        await flush();
        expect(tester.takeException(), isNull);
        expect(fixture.commands, isEmpty);
        expect(session.state.groups.single.pinned, isFalse);
        expect(tester.widget<IconButton>(pinButton).tooltip, 'Pin to top');
      },
    );
  });

  group('Phase 2 DeX 3-pane — Administration & Hermes guide', () {
    late ProfileWorkspaceController controller;
    late ProfileBrowserFixture profiles;
    late AppPreferences appPreferences;
    late AdministrationFixture admin;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      profiles = ProfileBrowserFixture();
      admin = AdministrationFixture();
      final preferences = await SharedPreferences.getInstance();
      appPreferences = AppPreferences(preferences);
      controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: SavedConnection(
            id: admin.server.connectionId,
            label: 'Home server',
            host: 'localhost',
            port: 1,
            apiKey: '',
          ),
          dashboardOAuth: null,
        ),
        connectionIdentity: admin.server.connectionIdentity,
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: profiles.gateway,
      );
      await controller.initialize();
    });

    tearDown(() {
      controller.dispose();
      appPreferences.dispose();
    });

    testWidgets(
      'opens outward 3-level Behavior drill-down (264dp L1 -> 288dp L2 -> L3 editor) with synced Hermes guide, Ctrl+. toggle, and YAML copy',
      (tester) async {
        String? copiedText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<dynamic, dynamic>;
                copiedText = args['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final askedProfiles = <String>[];
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _appShell(
            HermesAdministrationContent(
              controller: controller,
              repository: admin.server,
              onOpenMenu: () {},
              onOpenSession: (_) async {},
              onOpenBotChat: askedProfiles.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Column 1 is 264dp fixed and Hermes guide right pane (324dp) is open by default.
        final masterRect = tester.getRect(
          find.byKey(const ValueKey('admin-wide-master-column')),
        );
        expect(masterRect.width, 264);
        expect(find.byType(AdminHermesGuidePane), findsOneWidget);
        final guideRect = tester.getRect(find.byType(AdminHermesGuidePane));
        expect(guideRect.width, 324);
        expect(find.text('Hermes guide'), findsOneWidget);

        // Open Behavior -> Column 2 is fixed 288dp (never stretched flex:1) and Column 3 opens Execution editor.
        final behavior = find.byKey(const ValueKey('Behavior'));
        await tester.ensureVisible(behavior);
        await tester.pumpAndSettle();
        await tester.tap(behavior);
        await tester.pumpAndSettle();

        final submenuFinder = find.byKey(
          const ValueKey('admin-wide-behavior-submenu'),
        );
        expect(submenuFinder, findsOneWidget);
        expect(tester.getRect(submenuFinder).width, 288);
        expect(
          find.byKey(const ValueKey('admin-wide-behavior-editor')),
          findsOneWidget,
        );
        expect(find.byType(AdminSettingsPage), findsOneWidget);
        expect(find.text('agent.*, delegation.*'), findsOneWidget);

        // Selecting Approval policy in Column 2 swaps Column 3 & syncs Hermes guide.
        await tester.tap(
          find.byKey(const ValueKey('admin-behavior-sub-approval')),
        );
        await tester.pumpAndSettle();
        expect(find.text('approvals.*, command_allowlist'), findsOneWidget);

        // Selecting Compression in Column 2 syncs Hermes guide to compression.*.
        await tester.tap(
          find.byKey(const ValueKey('admin-behavior-sub-compression')),
        );
        await tester.pumpAndSettle();
        expect(find.text('compression.*'), findsOneWidget);

        // Copy YAML reference copies snippet to Clipboard and shows SnackBar.
        await tester.tap(find.byKey(const ValueKey('admin-guide-copy-yaml')));
        await tester.pumpAndSettle();
        expect(copiedText, contains('compression:'));
        expect(find.textContaining('Copied Compression YAML'), findsOneWidget);

        // Icon-only Ask Hermes button calls onOpenBotChat for the selected profile.
        await tester.tap(find.byKey(const ValueKey('admin-guide-ask-hermes')));
        await tester.pumpAndSettle();
        expect(askedProfiles, ['personal']);

        // Single-level destination (Memory) closes Column 2 and opens real AdminMemoryPage.
        await tester.tap(find.byKey(const ValueKey('Memory')));
        await tester.pumpAndSettle();
        expect(submenuFinder, findsNothing);
        expect(find.byType(AdminMemoryPage), findsOneWidget);
        expect(find.text('memory.*'), findsOneWidget);

        // Single-level destination (Identity) opens real AdminIdentityPage inline on wide DeX.
        await tester.tap(find.byKey(const ValueKey('Identity')));
        await tester.pumpAndSettle();
        expect(find.byType(AdminIdentityPage), findsOneWidget);
        expect(find.text('SOUL.md, profile description'), findsOneWidget);

        // Ctrl+. toggles the Hermes guide pane off and back on.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.byType(AdminHermesGuidePane), findsNothing);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.byType(AdminHermesGuidePane), findsOneWidget);

        // Shrinking below 1200dp hides the guide pane cleanly.
        tester.view.physicalSize = const Size(1000, 800);
        await tester.pumpAndSettle();
        expect(find.byType(AdminHermesGuidePane), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
