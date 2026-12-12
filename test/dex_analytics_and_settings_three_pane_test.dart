import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/screens/analytics_content.dart';
import 'package:wing/core/screens/app_settings_content.dart';
import 'package:wing/core/services/android_voice.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/background_monitoring_service.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/voice_preferences_session.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import 'support/administration_fixture.dart';
import 'support/profile_browser_fixture.dart';

Widget _appShell(
  Widget child, {
  Brightness brightness = Brightness.dark,
  WorkspaceAccent accent = WorkspaceAccent.teal,
  double textScale = 1.0,
}) => MaterialApp(
  theme: profileWorkspaceTheme(wingTheme(brightness), accent: accent),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: StudioLoadingFrame(child: inner!),
  ),
  home: Scaffold(body: child),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Wing',
      packageName: 'com.tarkilhk.wing',
      version: '1.2.3',
      buildNumber: '42',
      buildSignature: '',
    );
  });

  group('Phase 2 DeX 3-pane — Hermes Analytics', () {
    testWidgets(
      'renders 3-pane layout on wide DeX (>= 1200dp) with scope, peak days, insights, and toggle',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final browser = ProfileBrowserFixture();
        final server = AdministrationFixture('Claw');
        addTearDown(server.server.close);
        final prefs = await SharedPreferences.getInstance();
        final appPreferences = AppPreferences(prefs);
        addTearDown(appPreferences.dispose);

        final controller = ProfileWorkspaceController(
          access: ConnectionAccess(
            connection: SavedConnection(
              id: 'host',
              label: 'Claw',
              host: 'localhost',
              port: 1,
              apiKey: '',
            ),
            dashboardOAuth: null,
          ),
          connectionIdentity: 'dex-analytics',
          preferences: prefs,
          appPreferences: appPreferences,
          gatewayFactory: browser.gateway,
        );
        addTearDown(controller.dispose);
        await controller.initialize();

        server.override = (_, path, query, _) async {
          final profile = query['profile'];
          if (path == 'analytics/usage') {
            if (profile == 'work') {
              return {
                'daily': [
                  {
                    'day': '2026-10-08',
                    'input_tokens': 5000,
                    'cache_read_tokens': 15000,
                    'output_tokens': 2000,
                  },
                ],
              };
            }
            return {
              'daily': [
                {
                  'day': '2026-10-08',
                  'input_tokens': 20000,
                  'cache_read_tokens': 80000,
                  'output_tokens': 10000,
                },
                {
                  'day': '2026-10-09',
                  'input_tokens': 40000,
                  'cache_read_tokens': 160000,
                  'output_tokens': 20000,
                },
              ],
            };
          }
          if (profile == 'work') {
            return {
              'models': [
                {
                  'model': 'claude-sonnet',
                  'provider': 'anthropic',
                  'estimated_cost': 4.5,
                  'input_tokens': 5000,
                  'cache_read_tokens': 15000,
                  'output_tokens': 2000,
                },
              ],
            };
          }
          return {
            'models': [
              {
                'model': 'gpt-5-codex',
                'provider': 'openai',
                'estimated_cost': 12.25,
                'input_tokens': 60000,
                'cache_read_tokens': 240000,
                'output_tokens': 30000,
              },
            ],
          };
        };

        await tester.pumpWidget(
          _appShell(
            HermesAnalyticsContent(
              controller: controller,
              repository: server.server,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // All 3 panes mounted on wide DeX.
        expect(
          find.byKey(const ValueKey('usage-desktop-scope-pane')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('usage-desktop-main-pane')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('usage-desktop-inspector-pane')),
          findsOneWidget,
        );
        expect(find.text('Period insights'), findsOneWidget);
        expect(find.text('All profiles · 7D'), findsOneWidget);

        // Token composition & cache efficiency rendered from real loaded data.
        expect(find.text('TOKEN COMPOSITION'), findsOneWidget);
        expect(find.text('COST & CACHE EFFICIENCY'), findsOneWidget);
        expect(find.text('TOP MODELS'), findsOneWidget);
        expect(find.text('80%'), findsOneWidget); // 255k / (65k + 255k) ~ 80%

        // Peak day clickable in Pane 1 -> updates Pane 3 to Day insights.
        final peakDayFinder = find.byKey(
          const ValueKey('usage-peak-day-2026-10-09'),
        );
        expect(peakDayFinder, findsOneWidget);
        await tester.tap(peakDayFinder);
        await tester.pumpAndSettle();
        expect(find.text('Day insights'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('usage-inspector-clear-day')),
          findsOneWidget,
        );

        // Clear day filter via icon-only button returns to Period insights.
        await tester.tap(
          find.byKey(const ValueKey('usage-inspector-clear-day')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Period insights'), findsOneWidget);

        // Switch time period from Pane 1.
        await tester.tap(find.byKey(const ValueKey('usage-period-30')));
        await tester.pumpAndSettle();
        expect(find.text('All profiles · 30D'), findsOneWidget);

        // Switch profile scope from Pane 1 locally without changing workspace.
        final initialWorkspaceProfile = controller.current!.scope.profileName;
        await tester.tap(find.byKey(const ValueKey('usage-profile-work')));
        await tester.pumpAndSettle();
        expect(find.text('work · 7D'), findsOneWidget);
        expect(controller.current!.scope.profileName, initialWorkspaceProfile);
        expect(find.text('USD 4.50'), findsWidgets);

        // Toggle Pane 3 via header button and close button.
        await tester.tap(find.byKey(const ValueKey('adaptive-inspector-close')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('usage-desktop-inspector-pane')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const ValueKey('adaptive-inspector-toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('usage-desktop-inspector-pane')),
          findsOneWidget,
        );

        // Compact / standard viewport (< 1200dp) returns to single-pane layout.
        tester.view.physicalSize = const Size(800, 600);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('usage-desktop-scope-pane')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('usage-desktop-inspector-pane')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'handles missing/zero analytics tokens gracefully in Pane 3 without fabricating values',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final browser = ProfileBrowserFixture();
        final server = AdministrationFixture('Claw');
        addTearDown(server.server.close);
        final prefs = await SharedPreferences.getInstance();
        final appPreferences = AppPreferences(prefs);
        addTearDown(appPreferences.dispose);

        final controller = ProfileWorkspaceController(
          access: ConnectionAccess(
            connection: SavedConnection(
              id: 'host',
              label: 'Claw',
              host: 'localhost',
              port: 1,
              apiKey: '',
            ),
            dashboardOAuth: null,
          ),
          connectionIdentity: 'dex-analytics-empty',
          preferences: prefs,
          appPreferences: appPreferences,
          gatewayFactory: browser.gateway,
        );
        addTearDown(controller.dispose);
        await controller.initialize();

        server.override = (_, path, _, _) async {
          if (path == 'analytics/usage') return {'daily': []};
          return {'models': []};
        };

        await tester.pumpWidget(
          _appShell(
            HermesAnalyticsContent(
              controller: controller,
              repository: server.server,
            ),
            brightness: Brightness.light,
            textScale: 1.5,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('usage-desktop-inspector-pane')),
          findsOneWidget,
        );
        expect(find.text('No recorded usage in this period.'), findsOneWidget);
        expect(find.text('USD 0.00'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Phase 2 DeX 3-pane — App Settings', () {
    testWidgets(
      'renders 3-pane layout on wide DeX, exposes every category control, updates live preview, and toggles Pane 3',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final prefs = await SharedPreferences.getInstance();
        final appPreferences = AppPreferences(prefs);
        addTearDown(appPreferences.dispose);
        final monitoring = ValueNotifier(BackgroundMonitoringState.active);
        addTearDown(monitoring.dispose);

        await tester.pumpWidget(
          _appShell(
            AppSettingsContent(
              preferences: appPreferences,
              pluginServer: null,
              createVoiceSession: () => VoicePreferencesSession(
                preferences: appPreferences,
                device: AndroidVoice.instance,
                hermesProfileLabel: null,
                openHermesSettings: null,
              ),
              onChanged: () {},
              enableNotifications: () async {},
              backgroundMonitoringState: monitoring,
              retryBackgroundMonitoring: () async {},
              openMonitoringBatterySettings: () async {},
            ),
            brightness: Brightness.light,
          ),
        );
        await tester.pumpAndSettle();

        // All 3 panes mounted on wide DeX.
        expect(
          find.byKey(const ValueKey('settings-desktop-categories-pane')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings-desktop-detail-pane')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings-desktop-inspector-pane')),
          findsOneWidget,
        );

        // Default category is Appearance with real controls.
        expect(find.byKey(const ValueKey('theme-dark')), findsOneWidget);
        expect(find.byKey(const ValueKey('accent-iris')), findsOneWidget);
        expect(find.text('Text size'), findsOneWidget);

        // Live Studio preview & runtime card update instantaneously on Theme, Accent & Text size changes.
        await tester.tap(find.byKey(const ValueKey('theme-dark')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('accent-iris')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Text size'));
        await tester.tap(find.text('Text size'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Large'));
        await tester.tap(find.text('Large'));
        await tester.pumpAndSettle();

        final livePreviewContext = tester.element(
          find.byKey(const ValueKey('settings-live-studio-preview')),
        );
        expect(Theme.of(livePreviewContext).brightness, Brightness.dark);
        expect(
          Theme.of(livePreviewContext).colorScheme.primary,
          WorkspaceAccent.iris.dark,
        );
        expect(
          MediaQuery.textScalerOf(livePreviewContext).scale(100),
          closeTo(115, 0.5),
        );
        expect(find.text('Large (115%)'), findsOneWidget);
        expect(find.text('Release readiness'), findsOneWidget);
        expect(find.text('1440 dp · Wide DeX'), findsOneWidget);
        expect(find.text('v1.2.3'), findsOneWidget);
        expect(find.text('Active'), findsOneWidget);
        expect(find.text('Verified'), findsOneWidget);

        // Switch through every remaining category and verify all real controls are reachable.
        await tester.tap(
          find.byKey(const ValueKey('settings-category-workspace')),
        );
        await tester.pumpAndSettle();
        expect(find.widgetWithText(ChoiceChip, 'Queue'), findsOneWidget);
        expect(find.byKey(const ValueKey('link-destination')), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('settings-category-notifications')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Completed work'), findsOneWidget);
        expect(find.text('Needs attention'), findsOneWidget);
        expect(find.text('Routine Inbox'), findsOneWidget);
        expect(find.text('Show message previews'), findsOneWidget);
        expect(find.text('Test notification'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('settings-category-voiceAndPlugins')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('voice-settings')), findsOneWidget);
        expect(find.text('Hermes'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('settings-category-about')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('privacy-policy')), findsOneWidget);
        expect(find.text('Support Wing'), findsOneWidget);
        expect(find.text('Buy me a coffee'), findsOneWidget);
        expect(find.text('Sponsor on GitHub'), findsOneWidget);

        // Toggle Pane 3 cleanly via close & header toggle + Ctrl+. shortcut.
        await tester.tap(find.byKey(const ValueKey('adaptive-inspector-close')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings-desktop-inspector-pane')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('adaptive-inspector-toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings-desktop-inspector-pane')),
          findsOneWidget,
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings-desktop-inspector-pane')),
          findsNothing,
        );

        // Compact / standard viewport (< 1200dp) returns to single-pane layout.
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings-desktop-categories-pane')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('settings-desktop-inspector-pane')),
          findsNothing,
        );
        expect(find.text('Appearance'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
