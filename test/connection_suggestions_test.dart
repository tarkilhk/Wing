import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/widgets/app_drawer.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/models/connection_suggestion.dart';
import 'package:wing/core/models/hosted_connector_accounts.dart';
import 'package:wing/core/models/profile_connectors.dart';
import 'package:wing/core/screens/administration/admin_app_connections_page.dart';
import 'package:wing/core/screens/administration/admin_hosted_connector_accounts_page.dart';
import 'package:wing/core/screens/administration/connection_suggestions.dart';
import 'package:wing/core/services/app_connections_session.dart';
import 'package:wing/core/services/connector_inventory.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/connection_artwork.dart';
import 'support/administration_fixture.dart';
import 'support/form_family_capture.dart';
import 'support/profile_browser_fixture.dart';

class _Fixture {
  final http = AdministrationFixture();
  final connected = <String>{'gmail', 'googlecalendar'};
  bool fail = false;
  Completer<void>? gate;

  _Fixture() {
    http.rpcOverride = (method, params) async {
      if (method == 'connectors.catalog') {
        await gate?.future;
        if (fail) throw StateError('Catalog unavailable');
        return {
          'connectors': [
            for (final entry in {
              'gmail': 'Gmail',
              'googlecalendar': 'Google Calendar',
              'slack': 'Slack',
              'notion': 'Notion',
              'googledrive': 'Google Drive',
            }.entries)
              {
                'slug': entry.key,
                'name': entry.value,
                'description': 'Read documents',
                'category': 'Work',
              },
          ],
        };
      }
      if (method == 'connectors.accounts') {
        return {
          'accounts': [
            for (final id in connected)
              {
                'connection_id': 'account-$id',
                'connector': id,
                'label': 'Personal',
                'alias': 'personal',
                'active': true,
                'disabled': false,
                'status': 'active',
              },
          ],
        };
      }
      if (method == 'mcp.servers.status') {
        return {'servers': [], 'checked_at': 1234};
      }
      throw StateError('Unexpected RPC $method');
    };
  }
  void addActivityServer() {
    final defaults = AdministrationFixture();
    http.override = (method, path, query, body) async {
      if (path != 'mcp/servers') {
        return defaults.send(method, path, query, body);
      }
      return {
        'servers': [
          {
            'name': 'Activity',
            'transport': 'http',
            'enabled': true,
            'source': 'config',
            'auth': null,
            'plugin': null,
            'tools': null,
          },
        ],
      };
    };
  }

  void verifyActivity() {
    final inventory = http.server.connectorInventory;
    final connector = inventory.observations['work']!.connectors['Activity']!;
    inventory.beginTest('work', connector)(true, const [
      ConnectorTool('health_records', ''),
    ]);
  }

  AppConnectionsSession create() =>
      AppConnectionsSession(http.server.profile('work'));
}

void main() {
  setUpAll(loadFormFamilyFonts);
  Future<(ProfileBrowserFixture, ProfileWorkspaceController)> showWorkspace(
    WidgetTester tester,
    _Fixture fixture,
    AppDestination destination,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final appPreferences = AppPreferences(preferences);
    final admin = fixture.http.server;
    final profiles = ProfileBrowserFixture();
    final controller = ProfileWorkspaceController(
      access: ConnectionAccess(
        connection: SavedConnection(
          id: admin.connectionId,
          label: 'Server A',
          host: 'localhost',
          port: 1,
          apiKey: '',
        ),
        dashboardOAuth: null,
      ),
      connectionIdentity: admin.connectionIdentity,
      preferences: preferences,
      appPreferences: appPreferences,
      gatewayFactory: profiles.gateway,
    );
    controller.healthSession(repository: admin);
    addTearDown(() {
      controller.dispose();
      appPreferences.dispose();
      admin.close();
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: ProfileWorkspaceScreen(
          controller: controller,
          createBotsSession: () => BotsSession((_) async => const []),
          initialDestination: destination,
        ),
      ),
    );
    return (profiles, controller);
  }

  testWidgets('startup warms only the painted profile without blocking chat', (
    tester,
  ) async {
    final fixture = _Fixture()..gate = Completer<void>();
    final (_, controller) = await showWorkspace(
      tester,
      fixture,
      AppDestination.chats,
    );
    await tester.pumpAndSettle();
    expect(controller.initialized, isTrue);
    expect(controller.current?.scope.profileName, 'personal');
    final catalog = fixture.http.rpcRequests.where(
      (r) => r.$2 == 'connectors.catalog',
    );
    expect(catalog.map((r) => r.$1), ['personal']);
    expect(
      fixture.http.server.profile('personal').inventory.hosted.loading,
      isTrue,
    );
    expect(find.byType(AdminAppConnectionsPage), findsNothing);
    await controller.navigateProfile('work');
    await tester.pumpAndSettle();
    expect(catalog.map((r) => r.$1), ['personal', 'work']);
    fixture.gate!.complete();
    await tester.pumpAndSettle();
    final work = fixture.create();
    addTearDown(work.dispose);
    expect(work.suggestions.first.idea, ConnectionIdea.morningBrief);
    await work.load();
    expect(catalog.length, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(catalog.length, 2);
    expect(fixture.http.requests.where((r) => r.$1 != 'GET'), isEmpty);
    expect(fixture.http.requests.where((r) => r.$2 == 'pairing'), isEmpty);
  });

  testWidgets(
    'administration opens a fresh unsent draft for the captured profile',
    (tester) async {
      final fixture = _Fixture();
      final (profiles, _) = await showWorkspace(
        tester,
        fixture,
        AppDestination.administration,
      );
      await tester.pumpAndSettle();
      expect(find.text('Connections').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Connections'));
      await tester.pumpAndSettle();
      final rail = find.descendant(
        of: find.byType(ConnectionSuggestions),
        matching: find.byType(PageView),
      );
      await tester.ensureVisible(rail);
      await tester.pumpAndSettle();
      await tester.tap(rail);
      await tester.pumpAndSettle();
      final open = find.text('Open in chat');
      await tester.ensureVisible(open);
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(
        profiles.calls.where((c) => c.$2 == 'session.create').map((c) => c.$1),
        ['personal'],
      );
      expect(profiles.calls.any((c) => c.$2 == 'prompt.submit'), isFalse);
      expect(find.text(ConnectionIdea.morningBrief.prompt), findsOneWidget);
    },
  );
  test(
    'all recipes have usable copy, unique titles and illustrated scenes',
    () {
      final slugs = ConnectionIdea.values.expand((e) => e.slugs).toSet();
      final rows = AppConnectionItem.fromHostedApps(
        catalog: [for (final id in slugs) HostedConnector(id, id, '', '')],
        accounts: const [],
        profileName: 'work',
      );
      final suggestions = ConnectionSuggestion.select(
        rows,
        catalog: slugs,
        workoutServers: const {},
      );
      expect(
        suggestions.every((e) => !e.ready && !e.idea.requiresWorkouts),
        isTrue,
      );
      expect(
        suggestions.length,
        ConnectionIdea.values.where((e) => !e.requiresWorkouts).length,
      );
      expect(
        ConnectionIdea.values.map((e) => e.title).toSet(),
        hasLength(ConnectionIdea.values.length),
      );
      expect(
        ConnectionIdea.values.map((e) => e.scene).toSet(),
        ConnectionScene.values.toSet(),
      );
      for (final idea in ConnectionIdea.values) {
        expect(idea.prompt, isNotEmpty);
        expect(idea.slugs, isNotEmpty);
      }
    },
  );
  test(
    'absent catalog entries, replaced and expired accounts cannot authorize drafts',
    () {
      const catalog = [
        HostedConnector('gmail', 'Mail', '', ''),
        HostedConnector('googlecalendar', 'Calendar', '', ''),
      ];
      HostedConnectorAccount account(
        String slug, {
        bool active = true,
        bool disabled = false,
      }) => HostedConnectorAccount(
        id: slug,
        connector: slug,
        label: slug,
        alias: null,
        status: active ? 'active' : 'expired',
        statusReason: null,
        active: active,
        disabled: disabled,
      );
      final items = AppConnectionItem.fromHostedApps(
        catalog: catalog,
        accounts: [
          account('gmail', disabled: true),
          account('gmail', active: false),
          account('googlecalendar'),
          account('slack'),
        ],
        profileName: 'work',
      );
      final rows = ConnectionSuggestion.select(
        items,
        catalog: {'gmail', 'googlecalendar'},
        workoutServers: {},
      );
      expect(rows.any((e) => e.idea == ConnectionIdea.meetingPrep), isFalse);
      expect(rows.first.idea, ConnectionIdea.makeSpaceForFocus);
      expect(
        rows.firstWhere((e) => e.idea == ConnectionIdea.morningBrief).ready,
        isFalse,
      );
    },
  );
  test(
    'only successful tests on the same profile, server definition and allowed tools qualify',
    () async {
      Object? tools;
      var url = 'https://example.com/mcp';
      final inventory = ConnectorInventory(
        (_) async => {
          'servers': [
            {
              'name': 'Health',
              'transport': 'http',
              'enabled': true,
              'source': 'config',
              'auth': null,
              'plugin': null,
              'url': url,
              'tools': tools,
            },
          ],
        },
        (_) async => {'servers': [], 'checked_at': 100},
      );
      addTearDown(inventory.dispose);
      Iterable<ProfileConnector> observed(String name) =>
          inventory.testedWithAny(name, {'health_records'});
      Future<void> check() async {
        await inventory.refresh('work');
        final connector = inventory.observations['work']!.connectors['Health']!;
        inventory.beginTest('work', connector)(true, const [
          ConnectorTool('health_records', 'Read exercise records'),
        ]);
      }

      await inventory.refresh('work');
      expect(observed('work'), isEmpty);
      await check();
      expect(observed('work'), hasLength(1));
      expect(observed('personal'), isEmpty);
      url = 'https://other.example.com/mcp';
      await inventory.refresh('work');
      expect(observed('work'), isEmpty);
      tools = {'include': <String>[]};
      await check();
      expect(observed('work'), isEmpty);
      tools = {
        'exclude': ['health_*'],
      };
      await check();
      expect(observed('work'), isEmpty);
      tools = {
        'include': ['health_*'],
      };
      await check();
      expect(observed('work'), hasLength(1));
      final lateTest = inventory.beginTest(
        'work',
        inventory.observations['work']!.connectors['Health']!,
      );
      inventory.invalidate('work');
      lateTest(true, const [ConnectorTool('health_records', '')]);
      expect(observed('work'), isEmpty);
    },
  );
  test(
    'weekend run follows the allowed workout tool and current calendar',
    () async {
      final fixture = _Fixture();
      fixture.addActivityServer();
      final session = fixture.create();
      addTearDown(session.dispose);
      await session.refresh();
      const idea = ConnectionIdea.planAWeekendRun;
      expect(session.suggestion(idea), isNull);
      fixture.verifyActivity();
      final inventory = fixture.http.server.connectorInventory;
      final connector = inventory.observations['work']!.connectors['Activity']!;
      expect(session.draftFor(idea), idea.prompt);
      expect(session.suggestion(idea)!.connections.map((app) => app.name), [
        'Google Calendar',
        'Activity',
      ]);
      fixture.connected.remove('googlecalendar');
      await session.refresh();
      expect(session.suggestion(idea)!.ready, isFalse);
      fixture.connected.add('googlecalendar');
      await session.refresh();
      expect(session.draftFor(idea), idea.prompt);
      final retest = inventory.beginTest('work', connector);
      expect(session.draftFor(idea), isNull);
      retest(false, const []);
      expect(session.suggestion(idea), isNull);
    },
  );
  test(
    'held refresh preserves the row and suspends draft handoff through failure',
    () async {
      final fixture = _Fixture();
      final session = fixture.create();
      addTearDown(session.dispose);
      await session.refresh();
      const idea = ConnectionIdea.morningBrief;
      expect(session.draftFor(idea), idea.prompt);
      fixture.gate = Completer<void>();
      final waiting = session.refresh();
      expect(session.suggestions.first.idea, idea);
      expect(session.draftFor(idea), isNull);
      fixture.fail = true;
      fixture.gate!.complete();
      await waiting;
      expect(session.suggestions, isEmpty);
      expect(session.draftFor(idea), isNull);
      fixture.fail = false;
      await session.refresh();
      expect(session.draftFor(idea), idea.prompt);
      expect(fixture.http.rpcRequests.every((e) => e.$1 == 'work'), isTrue);
      expect(fixture.http.requests.where((r) => r.$1 != 'GET'), isEmpty);
    },
  );

  testWidgets('a selected connector opens just its own account controls', (
    tester,
  ) async {
    final fixture = _Fixture();
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: AdminHostedConnectorAccountsPage(
          profile: fixture.http.server.profile('work'),
          focusedSlug: 'slack',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Connect Slack account'), findsOneWidget);
    expect(find.byTooltip('Connect Gmail account'), findsNothing);
    expect(find.text('Find an app'), findsNothing);
  });

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      final id = '${brightness.name}-$scale';
      testWidgets('connections to account setup to an unsent prompt $id', (
        tester,
      ) async {
        final fixture = _Fixture()..addActivityServer();
        final drafts = <String>[];
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        late AppConnectionsSession session;
        await tester.pumpWidget(
          RepaintBoundary(
            key: formFamilyCapture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: AdminAppConnectionsPage(
                createSession: () => session = fixture.create(),
                onOpenHostedApp: (_, slug) async {
                  expect(slug, 'slack');
                  fixture.connected.add(slug);
                },
                onOpenDraft: drafts.add,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => precacheImage(
            const ExactAssetImage(
              'assets/connections/catalog.png',
              scale: 96 / 22,
            ),
            tester.element(find.byType(AdminAppConnectionsPage)),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        fixture.verifyActivity();
        await tester.pumpAndSettle();
        await captureFormFamily(tester, 'ideas-connections-$id');
        await tester.ensureVisible(find.byType(PageView));
        await tester.pumpAndSettle();
        await captureFormFamily(tester, 'ideas-home-$id');
        expect(session.suggestions.first.idea, ConnectionIdea.morningBrief);
        final height = tester.getSize(find.byType(PageView)).height;
        await tester.drag(find.byType(PageView), const Offset(-260, 0));
        await tester.pumpAndSettle();
        expect(
          find.text(ConnectionIdea.planAWeekendRun.title).hitTestable(),
          findsOneWidget,
        );
        expect(tester.getSize(find.byType(PageView)).height, height);
        await captureFormFamily(tester, 'ideas-run-$id');
        await tap(
          find.byTooltip('Browse all ${session.suggestions.length} ideas'),
        );
        expect(find.text('Things to try'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, 1200));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Meeting prep');
        await tester.pumpAndSettle();
        expect(find.text('No connections match this filter.'), findsNothing);
        await tester.scrollUntilVisible(
          find.byType(PageView),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tap(find.byType(PageView));
        expect(find.text('Meeting prep'), findsOneWidget);
        expect(find.text('Open in chat'), findsNothing);
        await captureFormFamily(tester, 'ideas-setup-$id');
        await tester.scrollUntilVisible(
          find.text('Slack'),
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tap(find.text('Slack'));
        expect(drafts, isEmpty);
        final open = find.text('Open in chat');
        await tester.scrollUntilVisible(
          open,
          220,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await captureFormFamily(tester, 'ideas-ready-$id');
        await tap(open);
        expect(drafts, [ConnectionIdea.meetingPrep.prompt]);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('all illustrations render without network dependencies', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 936);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      RepaintBoundary(
        key: formFamilyCapture,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Wrap(
            children: [
              for (final scene in ConnectionScene.values)
                SizedBox(
                  width: 360,
                  height: 156,
                  child: ConnectionArtwork(scene),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await captureFormFamily(tester, 'ideas-scenes');
    expect(tester.takeException(), isNull);
  });
}
