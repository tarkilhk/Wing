import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/app_preferences.dart';
import 'package:wing/core/models/config_backup_operation.dart';
import 'package:wing/core/models/navigation_menu_preferences.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/config_backup_service.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/adaptive_workspace_shell.dart';
import 'package:wing/core/widgets/app_drawer.dart';
import 'package:wing/core/widgets/bots_speed_dial_fab.dart';
import 'package:wing/core/widgets/navigation_menu_settings_card.dart';

import 'support/test_harness_helpers.dart';

void main() {
  test('NavigationMenuConfig strict schema rejects malformed/incomplete/extra payloads', () {
    final defaults = NavigationMenuConfig.defaults();
    expect(defaults.isDefault, isTrue);
    expect(defaults.encode(), '');
    expect(NavigationMenuConfig.isValidEncoded(''), isTrue);

    // Pinned destinations cannot be hidden.
    expect(defaults.withVisible('chats', false), defaults);
    expect(defaults.withVisible('connections', false), defaults);
    expect(defaults.withVisible('settings', false), defaults);

    // Reject forged pinned ID in hidden list.
    expect(
      NavigationMenuConfig.isValidEncoded(
        '{"v":1,"order":${_jsonList(NavigationMenuConfig.defaultOrder)},"hidden":["chats"]}',
      ),
      isFalse,
    );
    // Reject incomplete order.
    expect(
      NavigationMenuConfig.isValidEncoded(
        '{"v":1,"order":["chats","bots"],"hidden":[]}',
      ),
      isFalse,
    );
    // Reject unknown IDs and extra fields.
    expect(
      NavigationMenuConfig.isValidEncoded(
        '{"v":1,"order":${_jsonList(NavigationMenuConfig.defaultOrder)},"hidden":["bogus"]}',
      ),
      isFalse,
    );
    expect(
      NavigationMenuConfig.isValidEncoded(
        '{"v":1,"order":${_jsonList(NavigationMenuConfig.defaultOrder)},"hidden":[],"extra":true}',
      ),
      isFalse,
    );
    // Reject cross-section disorder (section 1 before section 0).
    final crossSection = [
      'connections',
      ...NavigationMenuConfig.defaultOrder.where((id) => id != 'connections'),
    ];
    expect(
      NavigationMenuConfig.isValidEncoded(
        '{"v":1,"order":${_jsonList(crossSection)},"hidden":[]}',
      ),
      isFalse,
    );
    expect(NavigationMenuConfig.isValidEncoded('not-json'), isFalse);

    // Valid customized hide + reorder round-trips cleanly.
    final customized = defaults
        .withVisible('library', false)
        .withVisible('analytics', false)
        .moveInSection(0, 5, 1); // move 'groups' to index 1
    expect(customized.isHidden('library'), isTrue);
    expect(customized.isHidden('analytics'), isTrue);
    expect(customized.idsInSection(0)[1], 'groups');

    final encoded = customized.encode();
    expect(NavigationMenuConfig.isValidEncoded(encoded), isTrue);
    expect(NavigationMenuConfig.tryDecode(encoded), customized);
  });

  test('AppPreferences and ConfigBackupService round-trip navigationMenu', () async {
    SharedPreferences.setMockInitialValues({});
    final rawPrefs = await SharedPreferences.getInstance();
    final prefs = AppPreferences(rawPrefs);
    final manager = await ConnectionManager.create(
      rawPrefs,
      credentialStore: MemoryCredentialStore(),
    );
    addTearDown(prefs.dispose);

    final custom = NavigationMenuConfig.defaults()
        .withVisible('library', false)
        .moveInSection(0, 5, 1);
    await prefs.setNavigationMenu(custom);

    final backupService = ConfigBackupService(
      connectionManager: manager,
      appPreferences: prefs,
    );
    final exported = await backupService.export(appVersion: '1.0.0');
    expect(
      exported.preferences[AppPreferenceField.navigationMenu.storageKey],
      custom.encode(),
    );

    await prefs.resetNavigationMenu();
    expect(prefs.current.navigationMenuConfig.isDefault, isTrue);

    await backupService.import(
      exported,
      mode: ConfigImportMode.merge,
      canCommit: () => true,
    );
    expect(prefs.current.navigationMenuConfig, custom);
  });

  testWidgets(
    'NavigationMenuSettingsCard uses 48dp drag handles (no arrow buttons), supports real drag reorder, and updates live Drawer + Rail',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final rawPrefs = await SharedPreferences.getInstance();
      final prefs = AppPreferences(rawPrefs);
      addTearDown(prefs.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: ValueListenableBuilder<AppPreferencesState>(
            valueListenable: prefs.state,
            builder: (context, state, _) => Scaffold(
              drawer: AppDrawer(
                selected: AppDestination.settings,
                menuConfig: state.navigationMenuConfig,
                onSelected: (_) {},
              ),
              body: SingleChildScrollView(
                child: NavigationMenuSettingsCard(
                  state: state,
                  preferences: prefs,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 48dp drag handle present; NO up/down arrow buttons.
      final handleBox = tester.getSize(
        find.ancestor(
          of: find.byKey(const ValueKey('menu-drag-groups')),
          matching: find.byType(SizedBox),
        ).first,
      );
      expect(handleBox.width, greaterThanOrEqualTo(48));
      expect(handleBox.height, greaterThanOrEqualTo(48));
      expect(find.byIcon(Icons.arrow_upward), findsNothing);
      expect(find.byIcon(Icons.arrow_downward), findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);

      // Real drag reorder: drag Groups onto Recents.
      final dragStart = tester.getCenter(
        find.byKey(const ValueKey('menu-drag-groups')),
      );
      final dropTarget = tester.getCenter(
        find.byKey(const ValueKey('menu-item-activity')),
      );
      final gesture = await tester.startGesture(dragStart);
      await tester.pump();
      await gesture.moveTo(dropTarget);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(prefs.current.navigationMenuConfig.idsInSection(0)[1], 'groups');

      // Toggle off Library and verify live Drawer + Rail reflect custom order & visibility.
      await tester.tap(find.byKey(const ValueKey('menu-toggle-library')));
      await tester.pumpAndSettle();
      expect(prefs.current.navigationMenuConfig.isHidden('library'), isTrue);

      final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
      scaffoldState.openDrawer();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nav-library')), findsNothing);
      final drawerTiles = tester
          .widgetList<ListTile>(
            find.descendant(
              of: find.byType(AppDrawer),
              matching: find.byType(ListTile),
            ),
          )
          .map((t) => t.key)
          .toList();
      expect(drawerTiles[1], const ValueKey('nav-groups'));

      // Verify live AdaptiveNavigationRail reflects customized order & visibility.
      final railItems = AdaptiveNavigationRail.defaultItems(
        menuConfig: prefs.current.navigationMenuConfig,
      );
      expect(railItems[1].destination, AppDestination.groups);
      expect(
        railItems.any((item) => item.destination == AppDestination.library),
        isFalse,
      );

      // Close drawer and verify Reset restores defaults.
      Navigator.of(tester.element(find.byType(AppDrawer))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('menu-reset')));
      await tester.pumpAndSettle();
      expect(prefs.current.navigationMenuConfig.isDefault, isTrue);

      // Mount a live AdaptiveNavigationRail with customized config to verify live rendering.
      final customConfig = NavigationMenuConfig.defaults()
          .withVisible('library', false)
          .moveInSection(0, 5, 1);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: AdaptiveNavigationRail(
              selected: AppDestination.chats,
              expanded: true,
              items: AdaptiveNavigationRail.defaultItems(
                menuConfig: customConfig,
              ),
              onSelected: (_) {},
              onToggleExpanded: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Groups'), findsOneWidget);
      expect(find.text('Agents'), findsOneWidget);
      expect(find.text('Library'), findsNothing);
    },
  );

  testWidgets('AppDrawer omits trailing divider when all server items are hidden', (tester) async {
    final config = NavigationMenuConfig.defaults()
        .withVisible('administration', false)
        .withVisible('health', false)
        .withVisible('analytics', false);

    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: Scaffold(
          body: AppDrawer(
            selected: AppDestination.chats,
            menuConfig: config,
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('nav-groups')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-administration')), findsNothing);
    expect(find.byType(Divider), findsOneWidget);
  });

  testWidgets('BotsSpeedDialOverlay supports tap, long-press-drag hit testing, overshoot cancel, and PopScope Back close', (tester) async {
    final picked = <String>[];
    final dialController = BotsSpeedDialController();
    addTearDown(dialController.dispose);
    var poppedRoot = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              if (dialController.isOpen) {
                dialController.close();
              } else {
                poppedRoot = true;
              }
            }
          },
          child: Scaffold(
            body: BotsSpeedDialOverlay(
              controller: dialController,
              actions: [
                BotsSpeedDialAction(
                  key: const ValueKey('bots-speed-dial-new-bot'),
                  label: 'Agent',
                  tooltip: 'Create agent',
                  icon: Icons.smart_toy_outlined,
                  highlighted: true,
                  onSelected: () => picked.add('new-bot'),
                ),
                BotsSpeedDialAction(
                  key: const ValueKey('bots-speed-dial-remote-agent'),
                  label: 'Remote agent',
                  tooltip: 'Add remote agent',
                  icon: Icons.language_outlined,
                  onSelected: () => picked.add('remote'),
                ),
                BotsSpeedDialAction(
                  key: const ValueKey('bots-speed-dial-marketplace'),
                  label: 'Marketplace',
                  tooltip: 'Browse Agents Marketplace',
                  icon: Icons.account_balance_outlined,
                  onSelected: () => picked.add('marketplace'),
                ),
              ],
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );

    // Tap expands speed dial in bottom-to-top order (Agent < Remote agent < Marketplace by Y).
    await tester.tap(find.byKey(const ValueKey('bots-create')));
    await tester.pumpAndSettle();
    expect(dialController.isOpen, isTrue);
    final yNewBot = tester.getCenter(find.byKey(const ValueKey('bots-speed-dial-new-bot'))).dy;
    final yRemote = tester.getCenter(find.byKey(const ValueKey('bots-speed-dial-remote-agent'))).dy;
    final yMarket = tester.getCenter(find.byKey(const ValueKey('bots-speed-dial-marketplace'))).dy;
    expect(yNewBot, greaterThan(yRemote));
    expect(yRemote, greaterThan(yMarket));

    // Real system Back route pop closes the speed dial first without popping the root.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(dialController.isOpen, isFalse);
    expect(poppedRoot, isFalse);

    // Genuine long-press + slide up to middle row (Remote agent) fires Remote agent.
    final fabCenter = tester.getCenter(find.byKey(const ValueKey('bots-create')));
    final lp = await tester.startGesture(fabCenter);
    await tester.pump(const Duration(milliseconds: 600));
    expect(dialController.isOpen, isTrue);
    final remoteCenter = tester.getCenter(
      find.byKey(const ValueKey('bots-speed-dial-remote-agent')),
    );
    await lp.moveTo(remoteCenter);
    await tester.pump();
    await lp.up();
    await tester.pumpAndSettle();
    expect(picked, ['remote']);

    // Overshooting far above Marketplace cancels safely instead of firing Marketplace.
    final overshoot = await tester.startGesture(fabCenter);
    await tester.pump(const Duration(milliseconds: 600));
    await overshoot.moveTo(const Offset(100, 20));
    await tester.pump();
    await overshoot.up();
    await tester.pumpAndSettle();
    expect(picked, ['remote']); // unchanged!
  });
}

String _jsonList(List<String> items) =>
    '[${items.map((e) => '"$e"').join(',')}]';
