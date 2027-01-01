import 'support/wing_client_identity_fixture.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:wing/core/widgets/app_drawer.dart';
import 'package:wing/core/services/versions_controller.dart';
import 'dart:async';
import 'dart:io';
import 'package:wing/core/screens/bots/bot_settings_screen.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'support/bots_fixture.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/models/profile_colors.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'package:wing/core/screens/administration/admin_plugins_page.dart';
import 'package:wing/core/screens/administration/administration_content.dart';
import 'package:wing/core/screens/profile_capabilities_screen.dart';
import 'package:wing/core/widgets/profile_selector.dart';
import 'support/administration_fixture.dart';
import 'support/pull_refresh_helper.dart';
import 'support/administration_design_fixture.dart';
import 'support/backend_update_channel_fixture.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'support/profile_browser_fixture.dart';
import 'package:wing/core/services/profile_gateway.dart';

class _AdministrationProfilesFixture extends ProfileBrowserFixture {
  ProfileDiscovery discovery = const ProfileDiscovery(
    profiles: [
      HermesProfile(name: 'personal'),
      HermesProfile(name: 'work'),
    ],
    currentName: 'personal',
    activeName: 'personal',
  );
  @override
  ProfileGateway gateway(WorkspaceScope scope) {
    final wire = super.gateway(scope);
    return ProfileGateway(
      loadClientIdentity: loadTestWingClientIdentity,
      scope: scope,
      discover: () async => discovery,
      get: wire.read,
      rpc: wire.call,
    );
  }
}

class _UpdateAdministrationFixture extends AdministrationFixture {
  final channels = BackendUpdateChannelFixture();

  @override
  Future<Map<String, dynamic>> send(
    String method,
    String path,
    Map<String, String> query,
    Map<String, dynamic>? body,
  ) async {
    if (method == 'GET' && path == 'health') {
      requests.add((method, path, {...query}, body));
      return {
        'ok': true,
        'version': updateCheck['current_version'],
        'commit': BackendUpdateChannelFixture.currentSha,
      };
    }
    if (method == 'GET' && path == 'hermes/update/check') {
      channels.fetchedAt++;
    }
    final channelRead = method != 'GET'
        ? null
        : path == 'profiles'
        ? {
            'profiles': [
              for (final name in configs.keys)
                {'name': name, 'path': BackendUpdateChannelFixture.home},
            ],
          }
        : channels.read(path, query);
    if (channelRead == null) return super.send(method, path, query, body);
    requests.add((method, path, {...query}, body == null ? null : {...body}));
    return channelRead;
  }
}

void main() {
  const capture = bool.fromEnvironment('CAPTURE_ADMINISTRATION');
  if (capture) {
    setUpAll(() async {
      const root = String.fromEnvironment('CAPTURE_FONT_DIR');
      for (final font in {
        'Roboto': 'roboto-regular.ttf',
        'MaterialIcons': 'materialicons-regular.otf',
        'monospace': 'monospace.ttf',
      }.entries) {
        await (FontLoader(font.key)..addFont(
              File(
                '$root/${font.value}',
              ).readAsBytes().then((bytes) => bytes.buffer.asByteData()),
            ))
            .load();
      }
    });
  }
  late ProfileWorkspaceController controller;
  late _AdministrationProfilesFixture profiles;
  late AppPreferences appPreferences;
  late AdministrationFixture admin;
  late GlobalKey<ScaffoldState> shellKey;
  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'Wing',
      packageName: 'com.tarkilhk.wing',
      version: '1.0.1',
      buildNumber: '2260',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({});
    profiles = _AdministrationProfilesFixture();
    admin = AdministrationFixture();
    shellKey = GlobalKey<ScaffoldState>();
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
  Future<void> show(
    WidgetTester tester,
    Brightness brightness, {
    double scale = 1,
    double width = 390,
    WorkspaceAccent accent = WorkspaceAccent.teal,
    bool healthOnly = false,
    void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand,
  }) async {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('admin-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: profileWorkspaceTheme(wingTheme(brightness), accent: accent),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            key: shellKey,
            drawer: AppDrawer(
              selected: healthOnly
                  ? AppDestination.health
                  : AppDestination.administration,
              onSelected: (_) {},
              access: controller.access,
              connectionStatus: controller.connectionStatus,
              versionsControllerFactory: (_) => VersionsController(
                updateStore: backendUpdateStoreFixture(),
                gateway: admin.server.gateway('default'),
              ),
            ),
            body: healthOnly
                ? HermesHealthContent(
                    onOpenMenu: () => shellKey.currentState!.openDrawer(),
                    onOpenSession: (_) async {},
                    controller: controller,
                    repository: admin.server,
                    onConnections: () {},
                  )
                : HermesAdministrationContent(
                    onOpenMenu: () => shellKey.currentState!.openDrawer(),
                    onOpenSession: (_) async {},
                    controller: controller,
                    repository: admin.server,
                    onConnections: () {},
                    onRunPluginCommand: onRunPluginCommand,
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<Finder> showProfileRefresh(WidgetTester tester) async {
    final refresh = find.byTooltip('Refresh profile status');
    await tester.scrollUntilVisible(
      refresh,
      200,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(refresh.hitTestable(), findsOneWidget);
    return refresh;
  }

  Future<void> screenshot(
    WidgetTester tester,
    String name, {
    bool settle = true,
  }) async {
    if (!capture) return;
    // Asset decoding runs outside the widget test's fake clock.
    for (final element in find.byType(Image).evaluate()) {
      final widget = element.widget as Image;
      await tester.runAsync(() => precacheImage(widget.image, element));
    }
    if (settle) await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('admin-preview')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/administration-preview/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('ordinary Administration does not start retained Health checks', (
    tester,
  ) async {
    await show(tester, Brightness.dark);
    expect(find.byType(HermesAdministrationContent), findsOneWidget);
    expect(
      controller.healthSession(repository: admin.server).overviews,
      isEmpty,
    );
    expect(
      admin.requests.where((request) => request.$2.startsWith('ops/')),
      isEmpty,
    );
    expect(
      admin.rpcRequests.where((request) => request.$2 == 'setup.runtime_check'),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'pull refresh reloads overview reads without duplicate action',
    (tester) async {
      await show(tester, Brightness.dark);
      admin.requests.clear();
      expect(find.byTooltip('Refresh administration'), findsNothing);
      await pullToRefresh(tester);
      // Reconnect joins journal work created by the async fixture setup. Let
      // its real event queue advance while observing the actual control state.
      for (
        var attempt = 0;
        attempt < 40 &&
            !tester
                .widget<StudioRefresh>(find.byType(StudioRefresh).last)
                .enabled;
        attempt++
      ) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(
        tester.widget<StudioRefresh>(find.byType(StudioRefresh).last).enabled,
        isTrue,
      );
      expect(tester.takeException(), isNull);
      for (final endpoint in [
        'config',
        'model/info',
        'skills',
        'tools/toolsets',
        'providers/oauth',
        'mcp/servers',
      ]) {
        expect(
          admin.requests.where((r) => r.$1 == 'GET' && r.$2 == endpoint),
          hasLength(1),
          reason: endpoint,
        );
      }
      expect(
        admin.requests.where((r) => r.$2 == 'cron/jobs'),
        isEmpty,
      );
      expect(find.text('Refresh overview', skipOffstage: false), findsNothing);
      expect(admin.requests.where((r) => r.$1 != 'GET'), isEmpty);
    },
  );

  testWidgets(
    'Health entry performs diagnostics without switching server profile',
    (tester) async {
      await show(tester, Brightness.dark, healthOnly: true);
      await showProfileRefresh(tester);
      expect(admin.requests.where((r) => r.$2 == 'profiles/active'), isEmpty);
      expect(
        admin.requests.where((r) => r.$1 != 'GET').map((r) => (r.$1, r.$2)),
        [('POST', 'ops/doctor'), ('POST', 'ops/security-audit')],
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'returning from an editor does not refresh a newly selected profile',
    (tester) async {
      await show(tester, Brightness.dark);
      try {
        await tester.enterText(
          find.byWidgetPredicate(
            (widget) => widget is TextField && !widget.readOnly,
          ),
          'Memory budget',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Memory budget').last);
        await tester.pumpAndSettle();
        expect(find.text('Memory settings'), findsOneWidget);
        expect(find.text('Server A / personal'), findsOneWidget);
        expect(
          admin.requests.where(
            (request) =>
                request.$1 == 'GET' &&
                request.$2 == 'config' &&
                request.$3['profile'] == 'personal',
          ),
          isNotEmpty,
        );

        expect(await controller.switchProfile('work'), isTrue);
        await tester.pumpAndSettle();
        expect(controller.current?.scope.profileName, 'work');
        // The open editor keeps its original scope while the underlying
        // Administration route has finished loading the newly selected owner.
        expect(find.text('Server A / personal'), findsOneWidget);
        expect(
          admin.requests.where(
            (request) =>
                request.$1 == 'GET' &&
                request.$2 == 'config' &&
                request.$3['profile'] == 'work',
          ),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
        final readsBeforeReturn = admin.requests.length;
        final rpcBeforeReturn = admin.rpcRequests.length;

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(HermesAdministrationContent), findsOneWidget);
        expect(controller.current?.scope.profileName, 'work');
        expect(
          tester
              .widget<ProfileSelector>(find.byType(ProfileSelector))
              .selectedProfile,
          'work',
        );
        expect(tester.takeException(), isNull);
        expect(
          admin.requests
              .skip(readsBeforeReturn)
              .where((request) => request.$3['profile'] == 'work'),
          isEmpty,
          reason: 'Returning from the personal editor cannot refresh work.',
        );
        expect(
          admin.rpcRequests
              .skip(rpcBeforeReturn)
              .where((request) => request.$1 == 'work'),
          isEmpty,
        );
        expect(admin.requests.where((request) => request.$1 != 'GET'), isEmpty);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'direct profile choices switch Administration locally and retain canonical ownership',
    (tester) async {
      await show(tester, Brightness.dark);
      expect(find.byType(ProfileSelector), findsOneWidget);
      expect(find.text('Change'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('profile-work')));
      await tester.pumpAndSettle();
      // Switching in Administration does not disturb the active chat workspace.
      expect(controller.current?.scope.profileName, 'personal');
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester
            .widget<ProfileSelector>(find.byType(ProfileSelector))
            .selectedProfile,
        'work',
      );
      await tester.tap(find.text('Memory'));
      await tester.pumpAndSettle();
      expect(
        admin.requests
            .where((r) => r.$2 == 'learning/graph')
            .last
            .$3['profile'],
        'work',
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final (brightness, scale, width) in [
    (Brightness.light, 1.0, 390.0),
    (Brightness.dark, 1.0, 390.0),
    (Brightness.light, 2.0, 320.0),
    (Brightness.dark, 2.0, 320.0),
  ]) {
    testWidgets(
      'profile switch updates immediately with header Wing and stable placeholders ${brightness.name} $scale',
      (tester) async {
        profiles.discovery = const ProfileDiscovery(
          profiles: [
            HermesProfile(name: 'personal'),
            HermesProfile(
              name: 'work',
              description: 'Client delivery and code review workspace.',
            ),
          ],
          currentName: 'personal',
          activeName: 'personal',
        );
        await controller.switchProfile('personal');
        await show(tester, brightness, scale: scale, width: width);
        final workCompleters = <String, Completer<Map<String, dynamic>>>{};
        admin.override = (method, path, query, body) {
          if (query['profile'] == 'work') {
            return (workCompleters[path] = Completer<Map<String, dynamic>>())
                .future;
          }
          return admin.send(method, path, query, body);
        };

        await tester.ensureVisible(find.byKey(const ValueKey('profile-work')));
        await tester.tap(find.byKey(const ValueKey('profile-work')));
        // Frame 1: immediate switch before any work read completes.
        await tester.pump();
        // Post-frame loading publication from StudioPageLoading to StudioLoadingSlot.
        await tester.pump();

        expect(controller.current?.scope.profileName, 'personal');
        expect(controller.switching, isFalse);
        expect(
          tester
              .widget<ProfileSelector>(find.byType(ProfileSelector))
              .selectedProfile,
          'work',
        );
        expect(find.text('Server A · work'), findsOneWidget);
        expect(
          find.text('Client delivery and code review workspace.'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('studio-loading-slot')),
            matching: find.byType(StudioLoading),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('overview-row-placeholder-access')),
          findsOneWidget,
        );
        if (scale == 1.0) {
          expect(
            find.byKey(const ValueKey('overview-model-title-placeholder')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('overview-model-metadata-placeholder')),
            findsOneWidget,
          );
        } else {
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('Models and reasoning')),
            120,
            scrollable: find
                .byWidgetPredicate(
                  (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
                )
                .first,
          );
          expect(
            find.byKey(const ValueKey('overview-model-title-placeholder')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('overview-model-metadata-placeholder')),
            findsOneWidget,
          );
        }
        // No redundant visible Loading… captions alongside the header Wing.
        expect(find.text('Loading…'), findsNothing);
        expect(find.text('Loading schedules…'), findsNothing);

        await screenshot(
          tester,
          '${brightness.name}-$scale-profile-switch-loading',
          settle: false,
        );

        final accessRectBefore = scale == 1.0
            ? tester.getRect(find.byKey(const ValueKey('Connections')))
            : null;
        final modelRectBefore = tester.getRect(
          find.byKey(const ValueKey('Models and reasoning')),
        );

        // Settle reads in staggered order; header Wing stays until last settles.
        workCompleters['model/info']!.complete({
          'model': 'gpt-6.1-sol',
          'provider': 'codex',
        });
        await tester.pump();
        await tester.pump();
        expect(find.text('gpt-6.1-sol'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('overview-model-metadata-placeholder')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('studio-loading-slot')),
            matching: find.byType(StudioLoading),
          ),
          findsOneWidget,
        );

        workCompleters['config']!.complete({
          'agent': {'reasoning_effort': 'high'},
          'memory': {'memory_enabled': true, 'memory_char_limit': 2200},
          'approvals': {'mode': 'smart'},
          'compression': {'enabled': true},
        });
        workCompleters['providers/oauth']!.complete({'providers': []});
        workCompleters['mcp/servers']!.complete({'servers': []});
        workCompleters['skills']!.complete({'data': []});
        await tester.pump();
        await tester.pump();
        // tools/toolsets still held -> header Wing remains active.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('studio-loading-slot')),
            matching: find.byType(StudioLoading),
          ),
          findsOneWidget,
        );

        workCompleters['tools/toolsets']!.complete({'data': []});
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const ValueKey('studio-loading-slot')),
            matching: find.byType(StudioLoading),
          ),
          findsNothing,
        );
        expect(find.text('codex · Reasoning high'), findsOneWidget);
        if (accessRectBefore != null) {
          expect(
            tester.getRect(find.byKey(const ValueKey('Connections'))).top,
            accessRectBefore.top,
          );
        }
        if (scale == 1.0) {
          final modelRectAfter = tester.getRect(
            find.byKey(const ValueKey('Models and reasoning')),
          );
          expect(modelRectAfter.height, modelRectBefore.height);
        }
        await screenshot(
          tester,
          '${brightness.name}-$scale-profile-switch-settled',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'rapid profile switching stays responsive while reads are held and ignores stale completions',
    (tester) async {
      await show(tester, Brightness.dark);
      final workCompleters = <String, Completer<Map<String, dynamic>>>{};
      admin.override = (method, path, query, body) {
        if (query['profile'] == 'work') {
          return (workCompleters[path] = Completer<Map<String, dynamic>>())
              .future;
        }
        return admin.send(method, path, query, body);
      };

      await tester.tap(find.byKey(const ValueKey('profile-work')));
      await tester.pump();
      await tester.pump();
      expect(
        tester
            .widget<ProfileSelector>(find.byType(ProfileSelector))
            .selectedProfile,
        'work',
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-loading-slot')),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );

      // Immediately switch back to personal while work is still held.
      await tester.tap(find.byKey(const ValueKey('profile-personal')));
      await tester.pump();
      await tester.pump();
      expect(
        tester
            .widget<ProfileSelector>(find.byType(ProfileSelector))
            .selectedProfile,
        'personal',
      );
      expect(find.text('Server A · personal'), findsOneWidget);
      // Cached personal observations appear immediately with no header Wing.
      expect(find.text('Research model'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-loading-slot')),
          matching: find.byType(StudioLoading),
        ),
        findsNothing,
      );

      // Completing superseded work reads does not affect personal.
      for (final entry in workCompleters.entries) {
        entry.value.complete(
          entry.key == 'model/info'
              ? {'model': 'stale-work-model', 'provider': 'work'}
              : {'data': [], 'providers': [], 'servers': []},
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('Research model'), findsOneWidget);
      expect(find.text('stale-work-model'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'explicit refresh pulses header Wing over retained content while returning from an editor stays quiet',
    (tester) async {
      await show(tester, Brightness.dark);
      expect(find.text('Research model'), findsOneWidget);

      // Explicit header refresh shows Wing over retained data, disables repeat
      // refresh, keeps ProfileSelector operable, and settles on failure.
      final refreshCompleters = <String, Completer<Map<String, dynamic>>>{};
      admin.override = (method, path, query, body) =>
          (refreshCompleters[path] = Completer<Map<String, dynamic>>()).future;

      await pullToRefresh(tester);
      expect(find.text('Research model'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-loading-slot')),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<StudioRefresh>(find.byType(StudioRefresh).last).enabled,
        isFalse,
      );
      expect(
        tester
            .widget<ProfileSelector>(find.byType(ProfileSelector))
            .onSelected,
        isNotNull,
      );

      for (final completer in refreshCompleters.values) {
        completer.completeError(StateError('offline'));
      }
      for (
        var attempt = 0;
        attempt < 40 &&
            !tester
                .widget<StudioRefresh>(find.byType(StudioRefresh).last)
                .enabled;
        attempt++
      ) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      expect(
        tester.widget<StudioRefresh>(find.byType(StudioRefresh).last).enabled,
        isTrue,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-loading-slot')),
          matching: find.byType(StudioLoading),
        ),
        findsNothing,
      );
      expect(find.text('Research model'), findsOneWidget);
      expect(find.text('Refresh unavailable'), findsWidgets);

      // Returning from an editor refreshes targeted observations quietly.
      admin.override = null;
      await tester.tap(find.byKey(const ValueKey('Models and reasoning')));
      await tester.pumpAndSettle();
      final returnConfig = Completer<Map<String, dynamic>>();
      admin.override = (method, path, query, body) =>
          path == 'config' ? returnConfig.future : admin.send(method, path, query, body);
      await tester.pageBack();
      await tester.pump();
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-loading-slot')),
          matching: find.byType(StudioLoading),
        ),
        findsNothing,
      );
      returnConfig.complete({
        'memory': {'memory_enabled': true, 'memory_char_limit': 2000},
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reduced motion renders static header Wing during held profile switch',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await show(tester, Brightness.dark);
      final workCompleters = <String, Completer<Map<String, dynamic>>>{};
      admin.override = (method, path, query, body) {
        if (query['profile'] == 'work') {
          return (workCompleters[path] = Completer<Map<String, dynamic>>())
              .future;
        }
        return admin.send(method, path, query, body);
      };

      await tester.tap(find.byKey(const ValueKey('profile-work')));
      await tester.pump();
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-loading-slot')),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('overview-model-title-placeholder')),
        findsOneWidget,
      );

      for (final completer in workCompleters.values) {
        completer.complete({'data': [], 'providers': [], 'servers': []});
      }
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-loading-slot')),
          matching: find.byType(StudioLoading),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final (brightness, scale, width) in [
    (Brightness.light, 1.0, 390.0),
    (Brightness.dark, 1.0, 390.0),
    (Brightness.light, 2.0, 320.0),
    (Brightness.dark, 2.0, 320.0),
  ]) {
    testWidgets('profile color picker ${brightness.name} $scale', (
      tester,
    ) async {
      await show(tester, brightness, scale: scale, width: width);
      await tester.ensureVisible(find.byKey(const ValueKey('profile-work')));
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const ValueKey('profile-work')));
      await tester.pumpAndSettle();
      expect(find.text('Color for work'), findsOneWidget);
      await screenshot(tester, '${brightness.name}-$scale-profile-colors');
      await tester.tap(find.byKey(const ValueKey('profile-color-8')));
      await tester.pumpAndSettle();
      expect(
        appPreferences
            .profileColorsFor(controller.connectionIdentity)
            .value
            .profiles['work']!
            .selected,
        ProfileColorChoice.blue,
      );
      await screenshot(tester, '${brightness.name}-$scale-profile-blue');
      expect(tester.takeException(), isNull);
    });
  }

  for (final mode in ['light', 'dark', 'narrow']) {
    testWidgets('profile brief and attention hierarchy $mode', (tester) async {
      final fixture = AdministrationDesignFixture();
      admin = fixture;
      profiles.discovery = ProfileDiscovery(
        profiles: [
          HermesProfile(
            name: 'personal',
            displayName: 'Personal',
            description: fixture.description,
          ),
          const HermesProfile(
            name: 'work',
            displayName: 'Client research and planning',
          ),
        ],
        currentName: 'personal',
        activeName: 'personal',
      );
      await controller.switchProfile('personal');
      await show(
        tester,
        mode == 'light' ? Brightness.light : Brightness.dark,
        width: mode == 'narrow' ? 320 : 390,
        scale: mode == 'narrow' ? 2 : 1,
      );
      expect(find.text(fixture.description), findsOneWidget);
      expect(find.byKey(const ValueKey('profile-brief')), findsNothing);
      expect(find.text('Describe this agent'), findsNothing);
      await screenshot(tester, '$mode-profile-brief');
      await tester.scrollUntilVisible(
        find.text('Connections'),
        200,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Sign-in expired'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Skills and tools'),
        200,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Setup needed'), findsOneWidget);
      await screenshot(tester, '$mode-profile-attention');
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets('versions and updates ${brightness.name} at $scale text', (
        tester,
      ) async {
        admin = _UpdateAdministrationFixture();
        await show(
          tester,
          brightness,
          scale: scale,
          width: scale == 2 ? 320 : 390,
        );
        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('menu-server-version')),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.sync), findsOneWidget);
        await screenshot(tester, '${brightness.name}-$scale-versions-entry');
        final checksBefore = admin.requests
            .where((r) => r.$2 == 'hermes/update/check')
            .length;
        await tester.tap(find.byKey(const ValueKey('menu-server-version')));
        await tester.pumpAndSettle();
        expect(find.text('1.2.3'), findsOneWidget);
        expect(
          find.text('Update available · 3 commits behind main'),
          findsOneWidget,
        );
        expect(find.byTooltip('Reconnect MCP tools'), findsNothing);
        expect(find.byTooltip('Check update progress'), findsNothing);
        expect(
          admin.requests.where((r) => r.$2 == 'hermes/update/check').length,
          checksBefore + 1,
        );
        await screenshot(tester, '${brightness.name}-$scale-versions');
        await tester.ensureVisible(find.byTooltip('Changes in this update'));
        await tester.pumpAndSettle();
        final requestCount = admin.requests.length;
        await tester.tap(find.byTooltip('Changes in this update'));
        await tester.pumpAndSettle();
        expect(find.text('Showing 2 of 3 commits'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Keep scheduled tasks running after reconnecting'),
          160,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Keep scheduled tasks running after reconnecting'),
          findsOneWidget,
        );
        expect(find.text('Commit: abc1234'), findsNothing);
        expect(admin.requests, hasLength(requestCount));
        await screenshot(tester, '${brightness.name}-$scale-changes');
        await tester.scrollUntilVisible(
          find.text('Commit details'),
          -160,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Commit details'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Commit: abc1234'),
          160,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Commit: abc1234'), findsOneWidget);
        await screenshot(tester, '${brightness.name}-$scale-changes-details');
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await screenshot(tester, '${brightness.name}-$scale-changes-bottom');
        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.byTooltip('Update backend'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final (brightness, scale, width, label) in [
    (Brightness.dark, 1.0, 390.0, 'dark-phone-connections'),
    (Brightness.light, 1.0, 390.0, 'light-phone-connections'),
    (Brightness.dark, 2.0, 320.0, 'dark-narrow-200-connections'),
    (Brightness.light, 2.0, 320.0, 'light-narrow-200-connections'),
    (Brightness.dark, 1.0, 1024.0, 'dark-wide-two-pane-connections'),
  ]) {
    testWidgets('Connections hero showcase renders cleanly in $label', (
      tester,
    ) async {
      profiles.discovery = const ProfileDiscovery(
        profiles: [
          HermesProfile(name: 'default', isDefault: true),
          HermesProfile(name: 'alfred'),
          HermesProfile(name: 'butler'),
          HermesProfile(name: 'client-work'),
          HermesProfile(name: 'memory'),
        ],
        currentName: 'default',
        activeName: 'default',
      );
      admin.override = (method, path, query, body) async => switch (path) {
        'model/info' => {'model': 'gpt-6.3-astra', 'provider': 'openai-codex'},
        'config' => {
          'agent': {'reasoning_effort': 'high'},
          'memory': {'memory_enabled': true, 'memory_char_limit': 2200},
          'approvals': {'mode': 'smart'},
          'compression': {'enabled': true},
        },
        'providers/oauth' => {
          'providers': [
            {
              'id': 'openai-codex',
              'name': 'ChatGPT',
              'status': {'logged_in': true, 'source_label': 'chatgpt'},
            },
            {
              'id': 'claude-code',
              'name': 'Claude',
              'status': {'logged_in': true, 'source_label': 'claude'},
            },
          ],
        },
        'mcp/servers' => {
          'servers': [
            {
              'name': 'github',
              'enabled': true,
              'transport': 'http',
              'auth': null,
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'home-assistant',
              'enabled': true,
              'transport': 'http',
              'auth': null,
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'grafana',
              'enabled': true,
              'transport': 'http',
              'auth': null,
              'source': 'config',
              'plugin': null,
            },
          ],
        },
        'messaging/platforms' => {
          'platforms': [
            {
              'id': 'telegram',
              'name': 'Telegram',
              'configured': true,
              'enabled': true,
              'connected': true,
              'gateway_running': true,
              'env_vars': [],
            },
            {
              'id': 'discord',
              'name': 'Discord',
              'configured': true,
              'enabled': true,
              'connected': true,
              'gateway_running': true,
              'env_vars': [],
            },
          ],
        },
        'skills' => {
          'data': [
            for (var i = 0; i < 12; i++) {'name': 'skill-$i', 'enabled': true},
          ],
        },
        'tools/toolsets' => {
          'data': [
            for (var i = 0; i < 8; i++)
              {'name': 'tool-$i', 'enabled': true, 'configured': true},
          ],
        },
        _ => {'data': []},
      };
      admin.rpcOverride = (method, _) async => switch (method) {
        'connectors.catalog' => {
          'connectors': [
            {
              'slug': 'gmail',
              'name': 'Gmail',
              'description': 'Email',
              'category': 'productivity',
            },
            {
              'slug': 'googlecalendar',
              'name': 'Google Calendar',
              'description': 'Calendar',
              'category': 'productivity',
            },
          ],
        },
        'connectors.accounts' => {
          'accounts': [
            {
              'connection_id': 'acc-1',
              'connector': 'gmail',
              'label': 'Work',
              'status': 'active',
              'active': true,
              'disabled': false,
            },
          ],
        },
        'mcp.servers.status' => {'servers': []},
        _ => throw StateError('Unexpected RPC $method'),
      };
      await controller.switchProfile('default');
      // Warm hosted + messaging on the shared profile inventory just like
      // ProfileInventory.warmUp() does in production.
      final defaultProfile = admin.server.profile('default');
      await Future.wait([
        defaultProfile.inventory.hosted.load(),
        defaultProfile.inventory.messaging.load(),
      ]);
      await show(tester, brightness, scale: scale, width: width);
      expect(find.byKey(const ValueKey('Connections')), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('overview-connection-badge-provider-openai-codex'),
        ),
        findsOneWidget,
      );
      await screenshot(tester, label);
      if (scale > 1.0) {
        await tester.scrollUntilVisible(
          find.text('Capabilities'),
          200,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first,
        );
        await tester.pumpAndSettle();
      }
      expect(find.text('Capabilities'), findsOneWidget);
      expect(find.text('Scheduled tasks'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in const [Brightness.dark]) {
    testWidgets(
      'administration and Health entry fit ${brightness.name} and preserve ownership',
      (tester) async {
        await show(tester, brightness);
        expect(find.text('Models and reasoning'), findsOneWidget);
        expect(find.text('Identity'), findsOneWidget);
        final connections = find.text('Connections');
        expect(connections.hitTestable(), findsOneWidget);
        expect(
          tester.getTopLeft(connections).dy,
          lessThan(tester.getTopLeft(find.text('Models and reasoning')).dy),
        );
        await screenshot(tester, '${brightness.name}-profile');
        expect(find.byType(TabBar), findsNothing);
        expect(find.text('Profiles'), findsNothing);
        expect(find.text('Versions & updates'), findsNothing);
        await show(tester, brightness, scale: 2, width: 320);
        expect(tester.takeException(), isNull);
        await screenshot(tester, '${brightness.name}-profile-large-text');
        await show(tester, brightness, healthOnly: true);
        await showProfileRefresh(tester);
        await screenshot(tester, '${brightness.name}-health-profile');
        await tester.scrollUntilVisible(
          find.text('Server'),
          -250,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Runtime profile:'), findsNothing);
        expect(find.byTooltip('Run all diagnostics'), findsOneWidget);
        expect(admin.requests.where((r) => r.$2 == 'profiles/active'), isEmpty);
        await screenshot(tester, '${brightness.name}-health');
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('all root owners remain reachable at 320dp and 200 percent', (
    tester,
  ) async {
    await show(tester, Brightness.dark, scale: 2, width: 320);
    await screenshot(tester, 'narrow-profile');
    await tester.scrollUntilVisible(
      find.text('Agent plugins'),
      300,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Scheduled tasks'), findsNothing);
    await screenshot(tester, 'narrow-profile-bottom');
    await show(tester, Brightness.dark, scale: 2, width: 320, healthOnly: true);
    await screenshot(tester, 'narrow-health');
    await tester.scrollUntilVisible(
      find.text('Doctor'),
      100,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    await screenshot(tester, 'narrow-health-runtime');
    expect(tester.takeException(), isNull);
  });

  testWidgets('runtime health remains available without a selected profile', (
    tester,
  ) async {
    final previous = controller;
    controller = ProfileWorkspaceController(
      access: previous.access,
      connectionIdentity: 'unselected-administration',
      preferences: previous.preferences,
      appPreferences: appPreferences,
      gatewayFactory: profiles.gateway,
    );
    previous.dispose();
    expect(controller.current, isNull);
    await show(tester, Brightness.dark, scale: 1.3, healthOnly: true);
    expect(find.byType(TabBar), findsNothing);
    expect(find.textContaining('Runtime profile:'), findsNothing);
    await tester.scrollUntilVisible(
      find.byTooltip('Run all diagnostics'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byTooltip('Run all diagnostics'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await screenshot(tester, 'large-text-missing-profile');
  });

  for (final fromBot in [false, true]) {
    final entry = fromBot ? 'Bot settings' : 'Administration';
    testWidgets('Connections opens Google AI Ultra directly from $entry', (
      tester,
    ) async {
      final defaults = AdministrationFixture();
      addTearDown(defaults.server.close);
      final detail = Completer<void>();
      var hold = false;
      var missing = false;
      admin.override = (method, path, query, body) async {
        if (path != 'providers/oauth') {
          return defaults.send(method, path, query, body);
        }
        if (hold) await detail.future;
        return {
          'providers': [
            {
              'id': 'claude-code',
              'name': 'Claude Code',
              'flow': 'device_code',
              'status': {'logged_in': false},
            },
            if (!missing)
              {
                'id': 'google-ai-ultra',
                'name': 'Google AI Ultra plan',
                'flow': 'pkce',
                'disconnectable': true,
                'status': {'logged_in': false},
              },
          ],
        };
      };
      admin.rpcOverride = (method, _) async => switch (method) {
        'connectors.catalog' => {'connectors': []},
        'connectors.accounts' => {'accounts': []},
        'mcp.servers.status' => {'servers': []},
        _ => throw StateError('Unexpected RPC $method'),
      };
      if (fromBot) {
        final bots = BotsFixture(server: admin.server);
        final session = BotsSession((_) async => [bots.repository]);
        addTearDown(session.dispose);
        await session.refresh();
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: BotSettingsScreen(
              profile: admin.server.profile('atlas'),
              bot: session.state.bots.first,
              session: session,
            ),
          ),
        );
        await tester.pumpAndSettle();
      } else {
        await show(tester, Brightness.dark);
      }
      await tester.tap(find.text('Connections'));
      await tester.pumpAndSettle();
      if (fromBot) {
        await tester.ensureVisible(
          find.byKey(const ValueKey('connections-empty-providers')),
        );
        await tester.tap(
          find.byKey(const ValueKey('connections-empty-providers')),
        );
        await tester.pumpAndSettle();
      } else {
        await tester.tap(
          find.byKey(const ValueKey('connections-filter-providers')),
        );
        await tester.pumpAndSettle();
      } else {
        final addProvider = find.byKey(
          const ValueKey('connections-empty-providers'),
        );
        await tester.ensureVisible(addProvider);
        await tester.pumpAndSettle();
        await tester.tap(addProvider);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text('Google AI Ultra plan'));
      await tester.pumpAndSettle();
      hold = true;
      await tester.tap(find.text('Google AI Ultra plan'));
      await tester.pump();
      expect(find.text('Provider account', skipOffstage: false), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      if (!fromBot) {
        await screenshot(tester, 'google-ultra-wait', settle: false);
      }
      missing = fromBot;
      detail.complete();
      await tester.pumpAndSettle();
      if (missing) {
        expect(
          find.text('Status could not be checked. Try again.'),
          findsOneWidget,
        );
        missing = false;
        expect(find.text('Check status'), findsNothing);
        await pullToRefresh(tester, settle: true);
      }
      if (!fromBot) await screenshot(tester, 'google-ultra-tap');
      expect(find.text('Profile access'), findsNothing);
      expect(find.text('Google AI Ultra plan'), findsOneWidget);
      expect(
        find.text(fromBot ? 'Server A / atlas' : 'Server A / personal'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, 'Sign in').hitTestable(),
        findsOneWidget,
      );
      expect(admin.requests.where((r) => r.$1 != 'GET'), isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Google AI Ultra plan').hitTestable(), findsOneWidget);
      final providers = find.byKey(
        const ValueKey('connections-filter-providers'),
      );
      await tester.scrollUntilVisible(
        providers,
        -200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(tester.widget<ChoiceChip>(providers).selected, isTrue);
    });
  }

  testWidgets('search shows owner and opens the one scoped editor', (
    tester,
  ) async {
    await show(tester, Brightness.light);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && !widget.readOnly,
      ),
      'providers',
    );
    await tester.pumpAndSettle();
    expect(find.text('Providers'), findsNothing);
    expect(
      find.text('Profile › Connections\nServer A / personal'),
      findsOneWidget,
    );
    expect(
      find.text('Profile › Providers & keys\nServer A / personal'),
      findsOneWidget,
    );
    await tester.tap(find.text('Providers & keys'));
    await tester.pumpAndSettle();
    await screenshot(tester, 'connections-providers');
    expect(find.text('Connections'), findsOneWidget);
    expect(find.text('Profile access'), findsNothing);
    expect(find.text('Provider access'), findsNothing);
    expect(find.text('Server A / personal'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('connections-filter-providers')),
          )
          .selected,
      isTrue,
    );
    expect(find.byKey(const ValueKey('connections-fab')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('connections-all-keys-row')),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && !widget.readOnly,
      ),
      'Memory budget',
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Profile › Memory › Memory settings\nServer A / personal'),
      findsOneWidget,
    );
    await tester.tap(find.text('Memory budget').last);
    await tester.pumpAndSettle();
    expect(find.text('Server A / personal'), findsOneWidget);
    expect(find.text('Memory settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.tap(find.byType(TextFormField).last);
    await tester.pumpAndSettle();
    await screenshot(tester, 'light-editor-keyboard');
    expect(find.byTooltip('Save changes'), findsNothing);
    expect(find.byType(TextFormField).last.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'profile management scrolls after the last profile ${brightness.name} $scale',
        (tester) async {
          profiles.discovery = const ProfileDiscovery(
            profiles: [
              HermesProfile(name: 'personal'),
              HermesProfile(name: 'client-work'),
              HermesProfile(name: 'reminder-inbox'),
              HermesProfile(name: 'last-profile'),
            ],
            currentName: 'personal',
            activeName: 'personal',
          );
          await controller.switchProfile('personal');
          await show(
            tester,
            brightness,
            scale: scale,
            width: scale == 2 ? 320 : 390,
          );
          final manage = find.byTooltip('Manage profiles');
          final selector = find.byKey(const ValueKey('profile-selector'));
          final last = find.byKey(const ValueKey('profile-last-profile'));
          expect(manage.hitTestable(), findsNothing);
          await screenshot(
            tester,
            '${brightness.name}-$scale-profile-row-start',
          );
          await tester.drag(selector, const Offset(-1600, 0));
          await tester.pumpAndSettle();
          expect(manage.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(manage).left,
            greaterThan(tester.getRect(last).right),
          );
          expect(tester.getSize(manage).height, greaterThanOrEqualTo(48));
          expect(tester.takeException(), isNull);
          await screenshot(tester, '${brightness.name}-$scale-profile-row-end');
          await tester.tap(manage);
          await tester.pumpAndSettle();
          expect(find.byTooltip('Create profile'), findsOneWidget);
          await tester.tap(find.text('personal').first);
          await tester.pumpAndSettle();
          expect(find.text('Connections').hitTestable(), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Models and reasoning'),
            200,
            scrollable: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ).first,
          );
          expect(find.text('Models and reasoning'), findsOneWidget);
          expect(find.byTooltip('Create profile'), findsNothing);
        },
      );
    }
  }

  testWidgets(
    'unknown credential results offer retry without administrative navigation',
    (tester) async {
      await show(tester, Brightness.dark, healthOnly: true);
      final refresh = await showProfileRefresh(tester);
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text('Check incomplete'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Fix access'), findsNothing);
      expect(find.text('Manage provider access'), findsNothing);
      expect(find.text('Change model'), findsNothing);
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Model access'), findsOneWidget);
      expect(find.text('Profile access'), findsNothing);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final accent in WorkspaceAccent.values) {
      testWidgets(
        'administration preserves the ${accent.name} accent in ${brightness.name}',
        (tester) async {
          await show(tester, brightness, accent: accent);
          final theme = Theme.of(
            tester.element(find.byType(HermesAdministrationContent)),
          );
          expect(
            theme.colorScheme.primary,
            brightness == Brightness.dark ? accent.dark : accent.light,
          );

          await screenshot(tester, '${brightness.name}-${accent.name}-profile');
        },
      );
    }
  }

  testWidgets('Health runtime findings survive returning from an action', (
    tester,
  ) async {
    admin.override = AdministrationDesignFixture().send;
    await show(tester, Brightness.dark, healthOnly: true);
    await tester.scrollUntilVisible(
      find.text('Doctor'),
      100,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Doctor'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Failed'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Doctor'),
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.byType(HermesHealthContent), findsOneWidget);
    expect(find.textContaining('Failed'), findsOneWidget);
    expect(find.text('Doctor'), findsOneWidget);
    expect(
      admin.requests.where((r) => r.$1 == 'POST' && r.$2 == 'ops/doctor'),
      hasLength(1),
    );
    expect(
      admin.requests.where((r) => r.$2 == 'actions/doctor/status'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'runtime metadata failure does not hide supported server health actions',
    (tester) async {
      admin.override = (method, path, query, body) async =>
          throw StateError('offline');
      await show(tester, Brightness.dark, healthOnly: true);
      await tester.scrollUntilVisible(
        find.text('Doctor'),
        100,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Profile scope unavailable'), findsNothing);
      expect(find.text('Doctor'), findsOneWidget);
      expect(find.text('Logs'), findsOneWidget);
      expect(find.byTooltip('Run all diagnostics'), findsOneWidget);
    },
  );

  testWidgets('scheduled tasks opens from Administration search with captured ownership', (
    tester,
  ) async {
    await show(tester, Brightness.light);
    final selected = controller.current!.scope.profileName;
    admin.override = (method, path, query, body) async => {'data': []};
    expect(find.text('Scheduled tasks'), findsNothing);
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && !widget.readOnly,
      ),
      'routines',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scheduled tasks'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'No scheduled tasks for this profile. Start with a morning briefing or a weekly review.',
      ),
      findsOneWidget,
    );
    expect(
      admin.requests.where((r) => r.$2 == 'cron/jobs').last.$3['profile'],
      selected,
    );
    expect(find.text('Server A / $selected'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Models and reasoning'), findsOneWidget);
  });

  testWidgets(
    'running an approved plugin command from Skills and tools pops back to Administration',
    (tester) async {
      admin.rpcOverride = (method, params) async {
        if (method == 'plugins.manage') {
          final action = params['action'];
          if (action == 'list') {
            return {
              'plugins': [
                {
                  'key': 'meshy',
                  'name': 'meshy',
                  'source': 'user',
                  'description': '3D asset generation plugin',
                  'status': 'enabled',
                  'version': '1.2.0',
                  'portable': true,
                },
              ],
            };
          }
          if (action == 'auto_update') {
            return {'auto_apply': false};
          }
          if (action == 'update_all') {
            return {
              'results': [
                {
                  'name': 'meshy',
                  'status': 'failed',
                  'detail':
                      'Run `hermes plugins update meshy` in a terminal to review new dependencies.',
                },
              ],
              'skipped': <Map<String, dynamic>>[],
              'current': 0,
            };
          }
        }
        if (method == 'mcp.servers.status') {
          return {
            'servers': <Map<String, dynamic>>[],
            'checked_at': DateTime.now().millisecondsSinceEpoch,
          };
        }
        throw StateError('Unexpected RPC $method $params');
      };

      final commands = <(WorkspaceScope, String)>[];
      await show(
        tester,
        Brightness.dark,
        onRunPluginCommand: (owner, prompt) => commands.add((owner, prompt)),
      );

      await tester.scrollUntilVisible(
        find.text('Skills and tools'),
        250,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skills and tools'));
      await tester.pumpAndSettle();
      expect(find.byType(ProfileCapabilitiesScreen), findsOneWidget);

      await tester.tap(find.byTooltip('Manage capabilities'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Agent plugins'));
      await tester.pumpAndSettle();
      expect(find.byType(AdminPluginsPage), findsOneWidget);

      await tester.tap(find.byTooltip('Update installed plugins'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('maintenance-terminal-meshy')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Approve and run with Hermes'));
      await tester.pumpAndSettle();

      expect(commands, hasLength(1));
      expect(commands.single.$1.profileName, 'personal');
      expect(commands.single.$2, contains('hermes plugins update meshy'));
      expect(find.byType(AdminPluginsPage), findsNothing);
      expect(find.byType(ProfileCapabilitiesScreen), findsNothing);
      expect(find.byType(HermesAdministrationContent), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
