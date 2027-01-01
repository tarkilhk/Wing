import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/profile_connectors_session.dart';
import 'package:wing/core/screens/administration/admin_connectors_page.dart';
import 'package:wing/core/services/shared_draft_session.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/services/backup_session.dart';
import 'package:wing/core/services/config_backup_service.dart';
import 'package:wing/core/services/config_backup_io.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/screens/administration/provider_recovery_routes.dart';
import 'package:wing/core/models/settings_edit.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/screens/administration/admin_widgets.dart';
import 'package:wing/core/screens/administration/admin_defaults_page.dart';
import 'package:wing/core/screens/administration/admin_memory_page.dart';
import 'package:wing/core/screens/administration/admin_messaging_platform_page.dart';
import 'package:wing/core/screens/administration/admin_plugins_page.dart';
import 'package:wing/core/screens/analytics_content.dart';
import 'package:wing/core/screens/administration/admin_settings_page.dart';
import 'package:wing/core/screens/administration/admin_connector_routes.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/messaging_platforms_session.dart';
import 'package:wing/core/services/profile_plugins_session.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/app_drawer.dart';
import 'package:wing/core/widgets/profile_selector.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/server_connection_label.dart';
import 'package:wing/main.dart';

import 'home_config_restore_test.dart'
    show createHomeFixture, homeEntryFactory, profileController;
import 'support/profile_browser_fixture.dart';
import 'support/administration_fixture.dart';
import 'support/pull_refresh_helper.dart';

void main() {
  const capture = bool.fromEnvironment('CAPTURE_WORKSPACE_PICKER');
  setUpAll(() async {
    if (!capture) return;
    const root = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final font in {
      'Roboto': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(font.key)..addFont(
            File(
              '$root/${font.value}',
            ).readAsBytes().then((bytes) => bytes.buffer.asByteData()),
          ))
          .load();
    }
  });
  late ProfileWorkspaceController controller;
  late AppPreferences appPreferences;
  late ProfileBrowserFixture fixture;
  final first = SavedConnection(
    id: 'claw',
    label: 'Claw',
    host: 'localhost',
    port: 1,
    apiKey: '',
  );
  final second = SavedConnection(
    id: 'travel',
    label: 'Travel server',
    host: 'localhost',
    port: 2,
    apiKey: '',
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fixture = ProfileBrowserFixture();
    final preferences = await SharedPreferences.getInstance();
    appPreferences = AppPreferences(preferences);
    controller = ProfileWorkspaceController(
      access: ConnectionAccess(connection: first, dashboardOAuth: null),
      connectionIdentity: 'picker-claw',
      preferences: preferences,
      appPreferences: appPreferences,
      gatewayFactory: fixture.gateway,
    );
    await controller.initialize();
  });
  tearDown(() {
    controller.dispose();
    appPreferences.dispose();
  });

  Future<void> show(
    WidgetTester tester, {
    AppDestination destination = AppDestination.chats,
    Brightness brightness = Brightness.dark,
    double scale = 1,
    Future<void> Function(SavedConnection, AppDestination)? onConnection,
  }) async {
    tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: RepaintBoundary(key: const ValueKey('capture'), child: child!),
        ),
        home: ProfileWorkspaceScreen(
          controller: controller,
          createBotsSession: () => BotsSession((_) async => const []),
          initialDestination: destination,
          savedConnections: () => [first, second],
          onSelectConnection: onConnection,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final status = find.byKey(const ValueKey('connection-status-target'));
  final picker = find.byKey(const ValueKey('workspace-picker-target'));
  final analyticsPicker = find.byKey(
    const ValueKey('analytics-profile-picker-target'),
  );
  final work = find.byKey(const ValueKey('workspace-profile-work'));

  Future<void> screenshot(WidgetTester tester, String name) async {
    if (!capture) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('capture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/workspace-picker-review/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final destination in [
    AppDestination.chats,
    AppDestination.activity,
    AppDestination.administration,
    AppDestination.health,
  ]) {
    testWidgets('${destination.name} picker follows the displayed scope', (
      tester,
    ) async {
      await show(tester, destination: destination);
      expect(tester.getSize(status).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(picker).height, greaterThanOrEqualTo(48));
      expect(tester.getRect(status).overlaps(tester.getRect(picker)), isFalse);
      await tester.tapAt(tester.getBottomRight(status) - const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(find.text('Connection details'), findsOneWidget);
      expect(work, findsNothing);
      await tester.tap(find.byTooltip('Close connection details'));
      await tester.pumpAndSettle();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.text('Connection details'), findsNothing);
      final includesProfile =
          destination == AppDestination.administration ||
          destination == AppDestination.health;
      expect(work, includesProfile ? findsOneWidget : findsNothing);
      expect(
        find.text('Profile'),
        includesProfile || destination == AppDestination.chats
            ? findsWidgets
            : findsNothing,
      );
      expect(
        find.byTooltip(
          includesProfile ? 'Choose instance and profile' : 'Choose instance',
        ),
        findsOneWidget,
      );
      if (includesProfile) {
        await tester.tap(work);
      } else {
        expect(find.text('Claw · personal'), findsNothing);
        await tester.tap(
          find.byKey(const ValueKey('workspace-connection-claw')),
        );
      }
      await tester.pumpAndSettle();
      // Administration keeps profile selection local without disturbing the
      // active chat workspace; Health remains workspace-scoped.
      expect(
        controller.current!.scope.profileName,
        destination == AppDestination.health ? 'work' : 'personal',
      );
      if (destination == AppDestination.administration) {
        expect(find.text('Claw · work'), findsOneWidget);
        expect(
          tester
              .widget<ProfileSelector>(find.byType(ProfileSelector))
              .selectedProfile,
          'work',
        );
      }
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AppDrawer>(find.byType(AppDrawer, skipOffstage: false))
            .selected,
        destination,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'saved alias updates the open chat ${brightness.name} at $scale',
        (tester) async {
          controller.observeConnectionLabel('claw.tarkilnetwork');
          final key = ProfileSessionKey(controller.current!.scope, 'newest');
          final chat = await controller.openSession(key);
          await controller.updateDraft(chat!, 'Keep this draft');
          await show(tester, brightness: brightness, scale: scale);
          expect(find.text('claw.tarkilnetwork'), findsOneWidget);
          await screenshot(tester, 'alias-before-${brightness.name}-$scale');

          controller.observeConnectionLabel(first.label);
          await tester.pumpAndSettle();
          expect(find.text('claw.tarkilnetwork'), findsNothing);
          expect(find.text('Claw'), findsOneWidget);
          expect(find.text('Keep this draft'), findsOneWidget);
          expect(controller.current!.chat, same(chat));
          await screenshot(tester, 'alias-after-${brightness.name}-$scale');

          await tester.tap(picker);
          await tester.pumpAndSettle();
          expect(find.text('Claw'), findsNWidgets(2));
          await screenshot(tester, 'alias-picker-${brightness.name}-$scale');
          await tester.tap(
            find.byKey(const ValueKey('workspace-connection-claw')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Claw'), findsOneWidget);
          expect(find.text('Keep this draft'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('picker renders ${brightness.name} at $scale', (
        tester,
      ) async {
        await show(
          tester,
          destination: AppDestination.administration,
          brightness: brightness,
          scale: scale,
        );
        await screenshot(tester, 'header-${brightness.name}-$scale');
        await tester.tap(picker);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await screenshot(tester, 'picker-${brightness.name}-$scale');
        final semantics = tester.ensureSemantics();
        await tester.pump();
        final selected = find.descendant(
          of: find.byKey(const ValueKey('workspace-profile-personal')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.selected == true,
          ),
        );
        expect(selected, findsOneWidget);
        expect(tester.getSemantics(selected), isSemantics(isSelected: true));
        semantics.dispose();
        await tester.tapAt(const Offset(5, 800));
        await tester.pumpAndSettle();
        expect(work, findsNothing);
        expect(controller.current!.scope.profileName, 'personal');
        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('nav-activity')));
        await tester.pumpAndSettle();
        expect(find.text('Claw · personal'), findsNothing);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        expect(work, findsNothing);
        expect(find.text('Profile'), findsNothing);
        expect(tester.takeException(), isNull);
        await screenshot(tester, 'connections-${brightness.name}-$scale');
      });
    }
  }

  testWidgets('connection choice retains current section', (tester) async {
    (String, AppDestination)? selected;
    await show(
      tester,
      destination: AppDestination.activity,
      onConnection: (connection, destination) async {
        selected = (connection.id, destination);
      },
    );
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('workspace-connection-travel')));
    await tester.pumpAndSettle();
    expect(selected, ('travel', AppDestination.activity));
  });

  testWidgets(
    'Chats menu returns from a conversation to the list and retains its draft',
    (tester) async {
      final key = ProfileSessionKey(controller.current!.scope, 'newest');
      final chat = await controller.openSession(key);
      await controller.updateDraft(chat!, 'Keep this draft');
      await show(tester);
      expect(find.text('Keep this draft'), findsOneWidget);

      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-chats')));
      await tester.pumpAndSettle();

      expect(controller.current!.chat, isNull);
      expect(find.byTooltip('New chat'), findsOneWidget);
      expect(find.text('Keep this draft'), findsNothing);
      expect(chat.composer.observation.displayedText, 'Keep this draft');

      await controller.openSession(key);
      await tester.pumpAndSettle();
      expect(find.text('Keep this draft'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'conversation header offers only connections and retains its draft',
    (tester) async {
      final chat = await controller.openSession(
        ProfileSessionKey(controller.current!.scope, 'newest'),
      );
      await controller.updateDraft(chat!, 'Keep this draft');
      String? selected;
      await show(
        tester,
        onConnection: (connection, destination) async {
          selected = connection.id;
          expect(destination, AppDestination.chats);
        },
      );
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(work, findsNothing);
      expect(find.text('Profile'), findsNothing);
      expect(find.byTooltip('Choose instance'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('workspace-connection-travel')),
      );
      await tester.pumpAndSettle();
      expect(selected, 'travel');
      expect(controller.current!.scope.profileName, 'personal');
      expect(chat.composer.observation.displayedText, 'Keep this draft');
    },
  );

  testWidgets('server-owned administration header offers only connections', (
    tester,
  ) async {
    await show(tester, destination: AppDestination.administration);
    adminPush(
      tester.element(find.byType(ServerConnectionLabel)),
      (context) => const AdminPage(
        title: 'Server logs',
        scope: 'Claw',
        child: Text('Logs'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(work, findsNothing);
    expect(find.text('Profile'), findsNothing);
    expect(find.byTooltip('Choose instance'), findsOneWidget);
  });

  testWidgets('failed profile switch retains confirmed scope', (tester) async {
    await show(tester, destination: AppDestination.health);
    fixture.failWork = true;
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(work);
    await tester.pumpAndSettle();
    expect(controller.current!.scope.profileName, 'personal');
    expect(controller.error, isNotNull);
  });

  testWidgets(
    'drawer analytics defaults to All and filters without switching workspace',
    (tester) async {
      String? selectedInstance;
      await show(
        tester,
        destination: AppDestination.analytics,
        onConnection: (connection, destination) async {
          selectedInstance = connection.id;
          expect(destination, AppDestination.analytics);
        },
      );
      expect(find.text('Claw'), findsOneWidget);
      expect(find.byTooltip('Choose instance'), findsOneWidget);
      expect(
        tester.getRect(picker).overlaps(tester.getRect(analyticsPicker)),
        isFalse,
      );
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workspace-all-profiles')),
        findsNothing,
      );
      expect(work, findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('workspace-connection-travel')),
      );
      await tester.pumpAndSettle();
      expect(selectedInstance, 'travel');
      expect(find.text('All'), findsOneWidget);
      expect(find.byTooltip('Choose profile'), findsOneWidget);
      await tester.tap(analyticsPicker);
      await tester.pumpAndSettle();
      expect(work, findsOneWidget);
      final all = find.byKey(const ValueKey('workspace-all-profiles'));
      expect(all, findsOneWidget);
      expect(tester.getTopLeft(all).dy, lessThan(tester.getTopLeft(work).dy));
      expect(
        find.byKey(const ValueKey('workspace-connection-claw')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('workspace-connection-travel')),
        findsNothing,
      );
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(controller.current!.scope.profileName, 'personal');
      expect(
        find.descendant(of: analyticsPicker, matching: find.text('work')),
        findsOneWidget,
      );
      expect(find.text('Usage'), findsOneWidget);
      expect(find.byType(HermesAnalyticsContent), findsOneWidget);
      expect(find.byTooltip('Refresh profile status'), findsNothing);
      await tester.tap(analyticsPicker);
      await tester.pumpAndSettle();
      await tester.tap(all);
      await tester.pumpAndSettle();
      expect(find.text('All'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'All analytics picker and held reads ${brightness.name} at $scale',
        (tester) async {
          final administration = AdministrationFixture('Claw');
          addTearDown(administration.server.close);
          controller.healthSession(repository: administration.server);
          Completer<void>? held;
          var fail = false;
          administration.override = (_, path, query, _) async {
            if (path == 'analytics/models') {
              if (query['profile'] == 'work') {
                await held?.future;
                if (fail) throw const FormatException('Unavailable');
              }
              return {
                'models': [
                  {
                    'model': 'example',
                    'provider': 'example',
                    'estimated_cost': query['profile'] == 'work' ? 7 : 3,
                    'input_tokens': 100,
                    'cache_read_tokens': 0,
                    'output_tokens': 10,
                  },
                ],
              };
            }
            return {
              'daily': [
                {
                  'day': '2026-10-14',
                  'input_tokens': 100,
                  'cache_read_tokens': 0,
                  'output_tokens': 10,
                },
              ],
            };
          };
          await show(
            tester,
            destination: AppDestination.analytics,
            brightness: brightness,
            scale: scale,
          );
          expect(find.text('All'), findsOneWidget);
          expect(find.text('Claw'), findsOneWidget);
          expect(
            tester.getSize(analyticsPicker).height,
            greaterThanOrEqualTo(48),
          );
          expect(
            tester.getRect(picker).overlaps(tester.getRect(analyticsPicker)),
            isFalse,
          );
          expect(find.text('USD 10.00'), findsOneWidget);
          await screenshot(tester, 'analytics-all-${brightness.name}-$scale');
          await tester.tap(analyticsPicker);
          await tester.pumpAndSettle();
          final all = find.byKey(const ValueKey('workspace-all-profiles'));
          final selected = find.descendant(
            of: all,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.selected == true,
            ),
          );
          expect(selected, findsOneWidget);
          expect(tester.getSize(all).height, greaterThanOrEqualTo(48));
          await screenshot(
            tester,
            'analytics-picker-${brightness.name}-$scale',
          );
          final cachedReads = administration.requests.length;
          await tester.tap(work);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byType(StudioLoading), findsNothing);
          expect(
            find.descendant(of: analyticsPicker, matching: find.text('work')),
            findsOneWidget,
          );
          expect(controller.current!.scope.profileName, 'personal');
          await screenshot(
            tester,
            'analytics-cached-${brightness.name}-$scale',
          );
          await tester.pumpAndSettle();
          expect(find.byType(StudioLoading), findsNothing);
          expect(find.text('USD 7.00'), findsOneWidget);
          expect(administration.requests.length, cachedReads);
          await tester.tap(analyticsPicker);
          await tester.pumpAndSettle();
          await tester.tap(all);
          await tester.pumpAndSettle();
          expect(find.text('USD 10.00'), findsOneWidget);
          Future<void> revealAnalytics(Finder target) async {
            final scrollable = find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first;
            final position = tester.state<ScrollableState>(scrollable).position;
            if (target.evaluate().isEmpty) {
              position.jumpTo(0);
              await tester.pump();
              for (
                var step = 0;
                target.evaluate().isEmpty && step < 30;
                step++
              ) {
                position.jumpTo(
                  (position.pixels + 180).clamp(0, position.maxScrollExtent),
                );
                await tester.pump();
              }
            }
            expect(target, findsOneWidget);
            await tester.ensureVisible(target);
            await tester.pumpAndSettle();
          }

          held = Completer<void>();
          await pullToRefresh(tester);
          expect(find.byType(StudioLoading), findsOneWidget);
          await screenshot(
            tester,
            'analytics-refresh-${brightness.name}-$scale',
          );
          fail = true;
          held.complete();
          held = null;
          await tester.pumpAndSettle();
          expect(find.byType(StudioLoading), findsNothing);
          final modelError = find.textContaining(
            'work: Could not load model totals.',
          );
          await revealAnalytics(modelError);
          expect(modelError, findsOneWidget);
          await screenshot(
            tester,
            'analytics-failed-${brightness.name}-$scale',
          );
          fail = false;
          await pullToRefresh(tester, settle: true);
          expect(
            find.textContaining('Could not load model totals.'),
            findsNothing,
          );
          expect(controller.current!.scope.profileName, 'personal');
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('Analytics offers only profiles and reloads the selected owner', (
    tester,
  ) async {
    final administration = AdministrationFixture('Claw');
    addTearDown(administration.server.close);
    administration.override = (_, path, _, _) async =>
        path == 'analytics/models' ? {'models': []} : {'daily': []};
    await show(tester, destination: AppDestination.health);
    adminPushProfile(
      tester.element(find.byType(ServerConnectionLabel)),
      administration.server.profile('personal'),
      (_, profile) => AnalyticsPage(profile: profile),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Choose profile'), findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(work, findsOneWidget);
    expect(
      find.byKey(const ValueKey('workspace-connection-claw')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('workspace-connection-travel')),
      findsNothing,
    );
    expect(find.text('Hermes instance'), findsNothing);
    await screenshot(tester, 'usage-profile-only');
    final before = administration.requests.length;
    await tester.tap(work);
    await tester.pumpAndSettle();
    expect(find.text('Usage'), findsOneWidget);
    expect(find.text('Claw / work'), findsOneWidget);
    expect(controller.current!.scope.profileName, 'work');
    expect(administration.requests.skip(before), isNotEmpty);
    expect(
      administration.requests
          .skip(before)
          .every((r) => r.$3['profile'] == 'work'),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile picker keeps Connectors open on the selected profile', (
    tester,
  ) async {
    final administration = AdministrationFixture('Claw');
    addTearDown(administration.server.close);
    await show(tester, destination: AppDestination.health);
    final context = tester.element(find.byType(ServerConnectionLabel));
    adminPushProfile(
      context,
      administration.server.profile('personal'),
      (context, profile) => profileConnectorsPage(profile),
    );
    await tester.pumpAndSettle();
    expect(find.text('MCP connectors'), findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(work);
    await tester.pumpAndSettle();
    expect(find.text('MCP connectors'), findsOneWidget);
    expect(find.text('Claw / work'), findsOneWidget);
    expect(controller.current!.scope.profileName, 'work');
    expect(
      administration.requests.any(
        (request) =>
            request.$2 == 'mcp/servers' && request.$3['profile'] == 'work',
      ),
      isTrue,
    );
  });

  testWidgets(
    'list-borrowed connector detail admits fresh owners across personal work personal',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      administration.override = (method, path, query, body) async {
        expect(method, 'GET');
        expect(path, 'mcp/servers');
        return {
          'servers': [
            {
              'name': 'docs',
              'transport': 'http',
              'auth': null,
              'enabled': true,
              'source': 'config',
              'plugin': null,
            },
          ],
        };
      };
      administration.rpcOverride = (method, params) async {
        expectSync(method, 'mcp.servers.status');
        return {
          'checked_at': DateTime.now().millisecondsSinceEpoch,
          'servers': [
            {
              'name': 'docs',
              'transport': 'http',
              'source': 'config',
              'plugin': null,
              'tools': 0,
              'connected': false,
              'disabled': false,
              'status': 'configured',
              'needs_auth': false,
            },
          ],
        };
      };
      await show(tester, destination: AppDestination.health);
      adminPushProfile(
        tester.element(find.byType(ServerConnectionLabel)),
        administration.server.profile('personal'),
        (_, profile) => profileConnectorsPage(profile),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('docs'));
      await tester.pumpAndSettle();
      expect(find.text('Test connection'), findsOneWidget);
      expect(find.text('Claw / personal'), findsOneWidget);
      for (final selected in ['work', 'personal']) {
        final marker = administration.requests.length;
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('workspace-profile-$selected')));
        await tester.pumpAndSettle();
        expect(controller.current!.scope.profileName, selected);
        expect(find.text('Claw / $selected'), findsOneWidget);
        expect(find.text('Test connection'), findsOneWidget);
        expect(
          administration.requests
              .skip(marker)
              .where(
                (request) =>
                    request.$2 == 'mcp/servers' &&
                    request.$3['profile'] == selected,
              ),
          isNotEmpty,
        );
        expect(tester.takeException(), isNull);
      }
      expect(
        administration.requests.every((request) => request.$1 == 'GET'),
        isTrue,
      );
      expect(administration.rpcRequests, [
        ('personal', 'mcp.servers.status'),
        ('personal', 'mcp.servers.status'),
        ('work', 'mcp.servers.status'),
        ('personal', 'mcp.servers.status'),
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('Health Connectors stays open across profile changes and Back', (
    tester,
  ) async {
    await show(tester, destination: AppDestination.health);
    await tester.scrollUntilVisible(
      find.text('Connectors'),
      200,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('administration-health-findings')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connectors'));
    await tester.pumpAndSettle();
    expect(find.text('Connectors'), findsOneWidget);
    for (final name in ['work', 'personal', 'work']) {
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('workspace-profile-$name')));
      await tester.pumpAndSettle();
      expect(find.text('Connectors'), findsOneWidget);
      expect(find.text('Claw / $name'), findsOneWidget);
      expect(find.text(AppDestination.health.label), findsNothing);
      expect(tester.takeException(), isNull);
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(AppDestination.health.label), findsOneWidget);
    expect(controller.current!.scope.profileName, 'work');
  });

  testWidgets('provider recovery reloads the selected profile before actions', (
    tester,
  ) async {
    final administration = AdministrationFixture('Claw');
    addTearDown(administration.server.close);
    administration.override = (method, path, query, body) async => {
      'providers': query['profile'] == 'personal'
          ? [
              {
                'id': 'claude-code',
                'flow': 'external',
                'status': {
                  'logged_in': true,
                  'source': 'claude_code_cli',
                  'has_refresh_token': true,
                  'expires_at': '2020-01-01T00:00:00Z',
                },
              },
            ]
          : [],
    };
    await show(tester, destination: AppDestination.administration);
    adminPushProfile(
      tester.element(find.byType(ServerConnectionLabel)),
      administration.server.profile('personal'),
      (context, profile) =>
          providerRecoveryPage(profile: profile, providerId: 'claude-code'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Renew access'), findsOneWidget);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(work);
    await tester.pumpAndSettle();
    expect(find.text('Claw / work'), findsOneWidget);
    expect(find.text('Renew access'), findsNothing);
    expect(find.text('Delete saved credentials'), findsNothing);
    expect(administration.requests.last.$3['profile'], 'work');
    expect(
      administration.requests.every((request) => request.$1 == 'GET'),
      isTrue,
    );
    expect(administration.consoleRequests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nested profile routes keep their stack and reload both owners', (
    tester,
  ) async {
    final administration = AdministrationFixture('Claw');
    addTearDown(administration.server.close);
    await show(tester, destination: AppDestination.administration);
    adminPushProfile(
      tester.element(find.byType(ServerConnectionLabel)),
      administration.server.profile('personal'),
      (context, profile) => AdminPage(
        title: 'Parent',
        scope: profile.label,
        child: TextButton(
          onPressed: () => adminPushProfile(
            context,
            profile,
            (context, profile) => profileConnectorsPage(profile),
          ),
          child: const Text('Open connectors'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open connectors'));
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(work);
    await tester.pumpAndSettle();
    expect(find.text('MCP connectors'), findsOneWidget);
    expect(find.text('Claw / work'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Parent'), findsOneWidget);
    expect(find.text('Claw / work'), findsOneWidget);
    await tester.tap(find.text('Open connectors'));
    await tester.pumpAndSettle();
    expect(find.text('MCP connectors'), findsOneWidget);
    expect(find.text('Claw / work'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final fails in [false, true]) {
    testWidgets(
      'nested selection keeps its page while loading (failure: $fails)',
      (tester) async {
        final administration = AdministrationFixture('Claw');
        addTearDown(administration.server.close);
        await show(tester, destination: AppDestination.health);
        adminPushProfile(
          tester.element(find.byType(ServerConnectionLabel)),
          administration.server.profile('personal'),
          (context, profile) => profileConnectorsPage(profile),
        );
        await tester.pumpAndSettle();
        final gate = Completer<void>();
        fixture.delays['work'] = gate;
        fixture.failWork = fails;
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(work);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('MCP connectors'), findsOneWidget);
        expect(find.text('Claw / personal'), findsOneWidget);
        expect(controller.switching, isTrue);
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('MCP connectors'), findsOneWidget);
        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('MCP connectors'), findsOneWidget);
        expect(
          find.text(fails ? 'Claw / personal' : 'Claw / work'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'connector details resolve identity within the selected profile',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      administration.override = (method, path, query, body) async => {
        'servers': query['profile'] == 'personal'
            ? [
                {
                  'name': 'example',
                  'auth': 'oauth',
                  'transport': 'http',
                  'enabled': true,
                  'source': 'config',
                  'plugin': null,
                },
              ]
            : [],
      };
      await show(tester, destination: AppDestination.health);
      adminPushProfile(
        tester.element(find.byType(ServerConnectionLabel)),
        administration.server.profile('personal'),
        (context, profile) => AdminConnectorDetail(
          createRoute: () {
            final parent = ProfileConnectorsSession(profile);
            addTearDown(parent.dispose);
            return parent.openDetail('example', signInOnOpen: false);
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Test connection'), findsOneWidget);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.text('example'), findsOneWidget);
      expect(find.text('Claw / work'), findsOneWidget);
      expect(
        find.text('This connector is not available in this profile.'),
        findsOneWidget,
      );
      expect(find.text('Test connection'), findsNothing);
      expect(find.text('Sign in'), findsNothing);
      expect(
        administration.requests.every((request) => request.$1 == 'GET'),
        isTrue,
      );
    },
  );

  Future<Map<String, dynamic>> defaultAdminSend(
    AdministrationFixture administration,
    String method,
    String path,
    Map<String, String> query,
    Map<String, dynamic>? body,
  ) {
    final saved = administration.override;
    administration.override = null;
    try {
      return administration.send(method, path, query, body);
    } finally {
      administration.override = saved;
    }
  }

  testWidgets(
    'editor flushes dirty auto-save to old profile before switching and handles failed flush',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      Completer<void>? holdWorkSave;
      var failWorkSave = false;
      administration.override = (method, path, query, body) async {
        if (method == 'PUT' &&
            path == 'config' &&
            query['profile'] == 'work') {
          await holdWorkSave?.future;
          if (failWorkSave) throw StateError('save rejected');
        }
        return defaultAdminSend(administration, method, path, query, body);
      };
      await show(tester, destination: AppDestination.administration);
      adminPushProfile(
        tester.element(find.byType(ServerConnectionLabel)),
        administration.server.profile('personal'),
        (context, profile) => AdminSettingsPage(
          profile: profile,
          title: 'Memory settings',
          fields: [memoryFields[2]],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2000'), findsOneWidget);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.text('Memory settings'), findsOneWidget);
      expect(find.text('3000'), findsOneWidget);
      // Chat workspace remains untouched while Administration switches locally.
      expect(controller.current!.scope.profileName, 'personal');

      // Held flush-on-leave: switching to personal flushes 3500 to work first,
      // keeping work open until settled, then switches to personal (2000).
      holdWorkSave = Completer<void>();
      await tester.enterText(find.byType(TextFormField), '3500');
      await tester.pump();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace-profile-personal')),
      );
      await tester.pump();
      expect(find.text('3500'), findsOneWidget);
      expect(find.text('Claw / work'), findsOneWidget);
      holdWorkSave.complete();
      holdWorkSave = null;
      await tester.pumpAndSettle();
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(find.text('2000'), findsOneWidget);
      expect(controller.current!.scope.profileName, 'personal');
      expect(
        (administration.configs['work']!['memory'] as Map)['memory_char_limit'],
        3500,
      );
      expect(
        (administration.configs['personal']!['memory']
            as Map)['memory_char_limit'],
        2000,
      );
      expect(
        administration.requests
            .where((request) => request.$1 == 'PUT')
            .every((request) => request.$3['profile'] == 'work'),
        isTrue,
      );

      // Failed flush-on-leave: switching back to work then failing a save
      // prompts Discard; canceling keeps edits for recovery, discarding switches.
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.text('3500'), findsOneWidget);
      failWorkSave = true;
      await tester.enterText(find.byType(TextFormField), '3600');
      await tester.pump();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace-profile-personal')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Discard edits?'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Claw / work'), findsOneWidget);
      expect(find.text('3600'), findsOneWidget);

      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace-profile-personal')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Discard edits?'), findsOneWidget);
      await tester.tap(find.byTooltip('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(find.text('2000'), findsOneWidget);
      expect(controller.current!.scope.profileName, 'personal');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nested editor guard blocks workspace change', (tester) async {
    await show(tester, destination: AppDestination.administration);
    final context = tester.element(find.byType(ServerConnectionLabel));
    var guarded = false;
    final administration = AdministrationFixture('Claw');
    addTearDown(administration.server.close);
    adminPushProfile(
      context,
      administration.server.profile('personal'),
      (context, profile) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          guarded = !didPop;
        },
        child: const AdminPage(
          title: 'Edit',
          scope: 'Claw / personal',
          child: Text('Unsaved draft'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(work);
    await tester.pumpAndSettle();
    expect(guarded, isFalse);
    expect(
      find.text('Finish or discard your edits before switching profiles.'),
      findsOneWidget,
    );
    expect(find.text('Unsaved draft'), findsOneWidget);
    expect(controller.current!.scope.profileName, 'personal');
  });

  testWidgets(
    'Home replaces connection, preserves section and retained owner',
    (tester) async {
      final homeFixture = await createHomeFixture();
      final manager = homeFixture.manager;
      final appPreferences = homeFixture.appPreferences;
      final a = await manager.saveConnection('Claw', 'localhost', 1, '');
      final b = await manager.saveConnection('Travel', 'localhost', 2, '');
      final owners = <String, ProfileWorkspaceController>{};
      ProfileWorkspaceController owner(SavedConnection connection) =>
          owners.putIfAbsent(
            connection.id,
            () => profileController(connection, manager.prefs, appPreferences),
          );
      await manager.prefs.setString('last_connection_id', a.id);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            createSharedDraftSession: (entry) => SharedDraftSession(
              connectionManager: manager,
              entrySession: entry,
              shareIntents: null,
            ),
            connManager: manager,
            appPreferences: appPreferences,
            createEntrySession: homeEntryFactory(
              tester,
              manager,
              appPreferences,
              create: owner,
              launchIntents: null,
            ),
            createBackupSession: () => BackupSession(
              configuration: ConfigBackupService(
                connectionManager: manager,
                appPreferences: appPreferences,
              ),
              io: ConfigBackupIo(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-activity')));
      await tester.pumpAndSettle();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('workspace-connection-${b.id}')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ProfileWorkspaceScreen>(find.byType(ProfileWorkspaceScreen))
            .controller
            .connection
            .id,
        b.id,
      );
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<AppDrawer>(find.byType(AppDrawer)).selected,
        AppDestination.activity,
      );
      expect(manager.prefs.getString('last_connection_id'), b.id);
      expect(owners[a.id]!.initialized, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'personal chat -> work chip -> Connections -> Messaging category -> platform guards dirty draft, switches locally, and preserves stack',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      controller.healthSession(repository: administration.server);
      administration.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'messaging/platforms') {
          final profile = query['profile'] ?? 'personal';
          return {
            'platforms': [
              {
                'id': 'telegram',
                'name': 'Telegram',
                'description': 'Telegram bot',
                'enabled': true,
                'configured': true,
                'gateway_running': true,
                'state': 'connected',
                'env_vars': [
                  {
                    'key': 'TELEGRAM_ALLOWED_USERS',
                    'required': false,
                    'is_set': true,
                    'value': profile == 'work' ? 'work-user' : 'personal-user',
                    'description': 'Allowed IDs',
                    'prompt': 'Allowed users',
                  },
                ],
              },
            ],
          };
        }
        return defaultAdminSend(administration, method, path, query, body);
      };

      await show(tester, destination: AppDestination.administration);
      expect(controller.current!.scope.profileName, 'personal');

      // Switch Administration locally to work via chip.
      await tester.tap(find.byKey(const ValueKey('profile-work')));
      await tester.pumpAndSettle();
      expect(controller.current!.scope.profileName, 'personal');
      expect(find.text('Claw · work'), findsOneWidget);

      // Open Connections -> Messaging category (activating Connections' internal-Back PopScope) -> Telegram.
      await tester.tap(find.text('Connections').first);
      await tester.pumpAndSettle();
      expect(find.text('Claw / work'), findsOneWidget);
      await tester.tap(find.text('Messaging').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Telegram').first);
      await tester.pumpAndSettle();
      expect(find.text('Claw / work'), findsOneWidget);
      expect(find.text('work-user'), findsOneWidget);

      // Header picker must highlight work (not personal from chat workspace).
      await tester.tap(picker);
      await tester.pumpAndSettle();
      final selectedWork = find.descendant(
        of: work,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && widget.properties.selected == true,
        ),
      );
      expect(selectedWork, findsOneWidget);

      // Pristine switch from Messaging reached via category tab must NOT be blocked
      // by Connections' internal-Back PopScope.
      await tester.tap(
        find.byKey(const ValueKey('workspace-profile-personal')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(find.text('personal-user'), findsOneWidget);
      expect(controller.current!.scope.profileName, 'personal');

      // Switch back to work, enter dirty draft, attempt switch to personal -> cancel keeps draft.
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.text('work-user'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('messaging-env-TELEGRAM_ALLOWED_USERS')),
        'unsaved-work-draft',
      );
      await tester.pumpAndSettle();

      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace-profile-personal')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byTooltip('Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Claw / work'), findsOneWidget);
      expect(find.text('unsaved-work-draft'), findsOneWidget);

      // Retry switch to personal and confirm Discard -> reloads personal cleanly.
      final requestsBeforeSwitch = administration.requests.length;
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workspace-profile-personal')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byTooltip('Discard'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Claw / personal'), findsOneWidget);
      expect(find.text('personal-user'), findsOneWidget);
      expect(find.text('unsaved-work-draft'), findsNothing);
      expect(controller.current!.scope.profileName, 'personal');
      expect(
        administration.requests
            .skip(requestsBeforeSwitch)
            .where((r) => r.$2 == 'messaging/platforms')
            .every((r) => r.$3['profile'] == 'personal'),
        isTrue,
      );

      // Back retains stack depth: Messaging -> Connections (on personal) -> Administration (on personal).
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Connections'), findsOneWidget);
      expect(find.text('Claw / personal'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Administration'), findsOneWidget);
      expect(find.text('Claw · personal'), findsOneWidget);
      expect(controller.current!.scope.profileName, 'personal');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wide layout guards dirty Identity edits on section and profile chip switches',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      administration.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'profiles') {
          return {
            'profiles': [
              {
                'name': 'personal',
                'path': '/home/personal',
                'description': 'Personal profile',
              },
              {
                'name': 'work',
                'path': '/home/work',
                'description': 'Work profile',
              },
            ],
          };
        }
        if (method == 'GET' && path == 'profiles/active') {
          return {'current': 'personal', 'active': 'personal'};
        }
        if (method == 'GET' && path == 'files/read') {
          final bytes = utf8.encode(
            jsonEncode({'description': 'Personal profile'}),
          );
          return {
            'name': 'profile.yaml',
            'path': query['path'] ?? '/home/personal/profile.yaml',
            'mime_type': 'application/yaml',
            'size': bytes.length,
            'data_url': 'data:application/yaml;base64,${base64.encode(bytes)}',
          };
        }
        if (method == 'GET' && path.endsWith('/soul')) {
          return {'content': 'Be helpful.', 'exists': true};
        }
        return defaultAdminSend(administration, method, path, query, body);
      };
      controller.healthSession(repository: administration.server);
      tester.view.physicalSize = const Size(1280, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: ProfileWorkspaceScreen(
            controller: controller,
            createBotsSession: () => BotsSession((_) async => const []),
            initialDestination: AppDestination.administration,
            savedConnections: () => [first, second],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Identity').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('profile-description-field')),
        'Unsaved wide description',
      );
      await tester.pumpAndSettle();

      // Switching master section on wide layout triggers discard confirmation.
      await tester.tap(find.text('Memory').first);
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byTooltip('Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unsaved wide description'), findsOneWidget);

      // An external workspace change preserves the open wide-pane editor draft.
      expect(await controller.switchProfile('work'), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Unsaved wide description'), findsOneWidget);

      // Switching away via the desktop navigation rail also triggers the leave guard.
      await tester.tap(find.text('Chats').first);
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byTooltip('Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unsaved wide description'), findsOneWidget);

      // Ctrl+N (New chat shortcut) also consults the Administration leave guard.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyN);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byTooltip('Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unsaved wide description'), findsOneWidget);

      // After external A->B sync, approving a section switch adopts B (work)
      // as the wide-pane owner instead of opening A (personal).
      await tester.tap(find.text('Memory').first);
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byTooltip('Discard edits'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Claw / work'), findsOneWidget);

      // Switching back to personal externally, re-opening Identity on personal,
      // and explicitly tapping the work chip triggers discard confirmation and
      // switches cleanly without mutating chat.
      expect(await controller.switchProfile('personal'), isTrue);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Identity').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('profile-description-field')),
        'Unsaved second draft',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('profile-work')));
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved changes?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byTooltip('Discard edits'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Claw · work'), findsOneWidget);
      expect(controller.current!.scope.profileName, 'personal');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Manage profiles stays connection-scoped and opens a profile locally in Administration',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      controller.healthSession(repository: administration.server);
      administration.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal', 'path': '/home/personal'},
              {'name': 'work', 'path': '/home/work'},
            ],
          };
        }
        if (method == 'GET' && path == 'profiles/active') {
          return {'current': 'personal', 'active': 'personal'};
        }
        return defaultAdminSend(administration, method, path, query, body);
      };

      await show(tester, destination: AppDestination.administration);
      await tester.tap(find.byTooltip('Manage profiles'));
      await tester.pumpAndSettle();
      expect(find.text('Profiles'), findsOneWidget);

      // Manage profiles is AdminRouteScope.connection -> instances only.
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(work, findsNothing);
      expect(find.text('Profile'), findsNothing);
      await tester.tapAt(const Offset(5, 800));
      await tester.pumpAndSettle();

      // Opening work selects locally in Administration without switching chat workspace.
      await tester.tap(find.text('work').first);
      await tester.pumpAndSettle();
      expect(find.text('Administration'), findsOneWidget);
      expect(find.text('Claw · work'), findsOneWidget);
      expect(controller.current!.scope.profileName, 'personal');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AdminMessagingPlatformPage retains draft across parent rebuilds with new createSession closure',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      administration.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'messaging/platforms') {
          return {
            'platforms': [
              {
                'id': 'telegram',
                'name': 'Telegram',
                'description': 'Telegram bot',
                'enabled': true,
                'configured': true,
                'gateway_running': true,
                'state': 'connected',
                'env_vars': [
                  {
                    'key': 'TELEGRAM_ALLOWED_USERS',
                    'required': false,
                    'is_set': true,
                    'value': '12345',
                    'description': 'Allowed IDs',
                    'prompt': 'Allowed users',
                  },
                ],
              },
            ],
          };
        }
        return defaultAdminSend(administration, method, path, query, body);
      };
      final rebuilds = ValueNotifier<int>(0);
      addTearDown(rebuilds.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: ValueListenableBuilder<int>(
            valueListenable: rebuilds,
            builder: (_, _, _) => AdminMessagingPlatformPage(
              createSession: () => MessagingPlatformsSession(
                administration.server.profile('personal'),
              ),
              platformId: 'telegram',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('messaging-env-TELEGRAM_ALLOWED_USERS')),
        'draft-survives-rebuild',
      );
      await tester.pump();
      rebuilds.value++;
      await tester.pumpAndSettle();
      expect(find.text('draft-survives-rebuild'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AdminPluginsPage detail survives personal -> work -> personal round trip without disposed session error',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      administration.rpcOverride = (method, params) async {
        if (method == 'plugins.manage') {
          if (params['action'] == 'catalog') {
            return {'entries': <Object>[]};
          }
          return {
            'plugins': [
              {
                'key': 'meshy',
                'name': 'meshy',
                'version': '1.0.0',
                'status': 'enabled',
                'source': 'user',
                'description': 'Meshy companion',
                'settings_schema': <Object>[],
              },
            ],
          };
        }
        return {'ok': true};
      };
      await show(tester, destination: AppDestination.administration);
      adminPushProfile(
        tester.element(find.byType(ServerConnectionLabel)),
        administration.server.profile('personal'),
        (_, profile) => AdminPluginsPage(
          createSession: () => ProfilePluginsSession(profile),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('meshy').first);
      await tester.pumpAndSettle();
      expect(find.text('Claw / personal'), findsOneWidget);

      for (final target in ['work', 'personal']) {
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('workspace-profile-$target')));
        await tester.pumpAndSettle();
        expect(find.text('Claw / $target'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      expect(controller.current!.scope.profileName, 'personal');
    },
  );

  testWidgets(
    'Reasoning and speed re-resolves model capabilities for the replacement profile',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      administration.override = (method, path, query, body) async {
        final isWork = query['profile'] == 'work';
        if (method == 'GET' && path == 'model/auxiliary') {
          return {
            'tasks': [
              {
                'task': 'vision',
                'provider': isWork ? 'anthropic' : 'openai',
                'model': isWork ? 'claude-sonnet-4' : 'gpt-5',
                'base_url': '',
                'reasoning_effort': null,
                'local_endpoint': false,
              },
            ],
          };
        }
        if (method == 'GET' && path == 'model/info') {
          return {
            'model': isWork ? 'claude-sonnet-4' : 'gpt-5',
            'provider': isWork ? 'anthropic' : 'openai',
          };
        }
        if (method == 'GET' && path == 'model/options') {
          return {
            'providers': [
              {
                'slug': isWork ? 'anthropic' : 'openai',
                'name': isWork ? 'Anthropic' : 'OpenAI',
                'models': [isWork ? 'claude-sonnet-4' : 'gpt-5'],
                'capabilities': isWork
                    ? <String, dynamic>{}
                    : {
                        'gpt-5': {
                          'reasoning': true,
                          'fast': false,
                          'reasoning_efforts': ['low', 'medium', 'high'],
                        },
                      },
              },
            ],
          };
        }
        return defaultAdminSend(administration, method, path, query, body);
      };

      await show(tester, destination: AppDestination.administration);
      adminPushProfile(
        tester.element(find.byType(ServerConnectionLabel)),
        administration.server.profile('personal'),
        (_, profile) => AdminDefaultsPage(profile: profile),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reasoning and speed'));
      await tester.pumpAndSettle();
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(find.text('Reasoning effort'), findsOneWidget);

      // Switching to work re-resolves work's model (which does not report
      // reasoning capabilities) instead of carrying personal's fields over.
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.text('Claw / work'), findsOneWidget);
      expect(
        find.text(
          'Reasoning and speed capabilities were not reported for this model.',
        ),
        findsOneWidget,
      );
      expect(find.text('Reasoning effort'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Memory provider configuration does not leak opening profile config across profile switch',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      administration.override = (method, path, query, body) async {
        final profile = query['profile'] ?? 'personal';
        if (method == 'GET' && path == 'memory') {
          return {
            'active': 'hindsight',
            'providers': [
              {
                'name': 'hindsight',
                'description': 'External semantic memory via Hindsight.',
                'available': true,
                'configured': true,
                'status': 'ready',
                'setup': {
                  'pip_dependencies': ['hindsight-client'],
                  'python_dependencies_declared': true,
                  'external_dependencies': const <String>[],
                  'required_env': const <String>[],
                  'dependencies_installed': true,
                },
              },
            ],
            'builtin_files': {'memory': 100, 'user': 100},
          };
        }
        if (method == 'GET' && path == 'memory/providers/hindsight/config') {
          return {
            'name': 'hindsight',
            'label': 'Hindsight',
            'fields': [
              {
                'key': 'bank_id',
                'label': 'Bank ID',
                'kind': 'text',
                'description': 'Memory bank',
                'placeholder': '',
                'required': false,
                'value': profile == 'work' ? 'work-bank' : 'personal-bank',
                'is_set': true,
                'url': '',
                'when': null,
              },
            ],
          };
        }
        return defaultAdminSend(administration, method, path, query, body);
      };

      await show(tester, destination: AppDestination.administration);
      adminPushProfile(
        tester.element(find.byType(ServerConnectionLabel)),
        administration.server.profile('personal'),
        (_, profile) => AdminMemoryPage(profile: profile),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Provider configuration').first);
      await tester.pumpAndSettle();
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(find.text('personal-bank'), findsOneWidget);

      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.text('Claw / work'), findsOneWidget);
      expect(find.text('work-bank'), findsOneWidget);
      expect(find.text('personal-bank'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'explicit picker selection matching externally synced profile still replaces an open editor',
    (tester) async {
      final administration = AdministrationFixture('Claw');
      addTearDown(administration.server.close);
      await show(tester, destination: AppDestination.administration);
      adminPushProfile(
        tester.element(find.byType(ServerConnectionLabel)),
        administration.server.profile('personal'),
        (context, profile) => AdminSettingsPage(
          profile: profile,
          title: 'Memory settings',
          fields: [memoryFields[2]],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(find.text('2000'), findsOneWidget);

      // External switch updates Administration overview to work while the open
      // editor retains its captured personal owner.
      expect(await controller.switchProfile('work'), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(find.text('2000'), findsOneWidget);

      // Explicitly selecting work from inside the personal editor still
      // publishes a replacement revision so the editor reloads work.
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(work);
      await tester.pumpAndSettle();
      expect(find.text('Claw / work'), findsOneWidget);
      expect(find.text('3000'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
