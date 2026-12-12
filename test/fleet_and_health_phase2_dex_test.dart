import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/connection.dart';
import 'package:wing/core/screens/administration/admin_health_page.dart';
import 'package:wing/core/screens/administration/admin_logs_page.dart';
import 'package:wing/core/screens/fleet_overview_screen.dart';
import 'package:wing/core/services/administration_health.dart';
import 'package:wing/core/services/fleet_session.dart';
import 'package:wing/core/services/host_resources_session.dart';
import 'package:wing/core/services/operator_tools_session.dart';
import 'package:wing/core/services/server_connection_status.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/adaptive_inspector_pane.dart';
import 'package:wing/core/widgets/gateway_restart_status_panel.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import 'support/administration_fixture.dart';
import 'support/host_resources_fixture.dart';

SavedConnection _conn(
  String id,
  String label, {
  String host = '192.168.1.20',
  int port = 8642,
  int? dashboardPortOverride = 9119,
  ConnectionIcon icon = ConnectionIcon.server,
}) => SavedConnection(
  id: id,
  label: label,
  host: host,
  port: port,
  apiKey: '',
  dashboardPortOverride: dashboardPortOverride,
  icon: icon,
);

Map<String, dynamic> _healthyStatus({
  String version = '0.9.5',
  bool gatewayRunning = true,
  String gatewayState = 'running',
  int activeAgents = 1,
  int activeSessions = 2,
  List<String> profiles = const ['default', 'work'],
}) => <String, dynamic>{
  'overall': 'ok',
  'version': version,
  'gateway_running': gatewayRunning,
  'gateway_state': gatewayState,
  'gateway_busy': activeAgents > 0,
  'active_agents': activeAgents,
  'active_sessions': activeSessions,
  'profiles': profiles,
};

Map<String, dynamic> _healthyStats({
  String hostname = 'atlas.local',
  double cpu = 32,
  double mem = 58,
  double disk = 67,
}) => <String, dynamic>{
  'hostname': hostname,
  'os': 'Linux',
  'os_release': '6.8',
  'arch': 'arm64',
  'python_version': '3.12.3',
  'python_impl': 'CPython',
  'hermes_version': '0.9.5',
  'psutil': true,
  'cpu_count': 8,
  'cpu_percent': cpu,
  'uptime_seconds': 90000,
  'load_avg': [0.42, 0.51, 0.38],
  'memory': {
    'total': 17179869184,
    'used': 9964324126,
    'available': 7215545058,
    'percent': mem,
  },
  'disk': {
    'total': 107374182400,
    'used': 71940702208,
    'free': 35433479192,
    'percent': disk,
  },
};

Widget _harness({
  required Widget child,
  Brightness brightness = Brightness.dark,
  double textScale = 1.0,
}) => MaterialApp(
  theme: wingTheme(brightness),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: StudioLoadingFrame(child: inner!),
  ),
  home: child,
);

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Tracks whether a created [HealthOperatorToolsSession] was disposed cleanly.
class _TrackingOperatorToolsSession extends HealthOperatorToolsSession {
  _TrackingOperatorToolsSession(super.server);

  bool isDisposed = false;

  @override
  void dispose() {
    isDisposed = true;
    super.dispose();
  }
}

void main() {
  group('Phase 2 DeX & Mobile — Fleet Gateway Restart + 3rd Pane', () {
    testWidgets(
      'compact mobile (390dp): prominent icon-only Restart Hermes gateway with confirmation, immediate feedback, and drain status panel',
      (tester) async {
        final c1 = _conn('m1', 'Atlas Home', icon: ConnectionIcon.home);
        final restartGate = Completer<void>();
        var restartCalls = 0;

        final admin = AdministrationFixture('Atlas Home')
          ..override = (method, endpoint, query, body) async {
            if (method == 'POST' && endpoint == 'gateway/restart') {
              restartCalls++;
              await restartGate.future;
              return {'ok': true, 'pid': 4242};
            }
            if (method == 'GET' && endpoint == 'status') {
              return _healthyStatus(gatewayState: 'draining', activeAgents: 1);
            }
            if (method == 'GET' &&
                endpoint == 'actions/gateway-restart/status') {
              return {
                'running': true,
                'pid': 4242,
                'output': 'Draining active background jobs before restart...',
              };
            }
            if (method == 'GET' && endpoint == 'hermes/update/active-work') {
              return {
                'active_work': [
                  {
                    'kind': 'chat',
                    'title': 'Nightly triage',
                    'profile': 'default',
                    'session_id': 'sess-99',
                  },
                ],
              };
            }
            return const {};
          };
        addTearDown(admin.server.close);

        final createdSessions = <_TrackingOperatorToolsSession>[];
        final fleet = FleetSession(
          read: (conn, endpoint) async {
            if (endpoint == 'status') return _healthyStatus();
            if (endpoint == 'system/stats') return _healthyStats();
            return const {'update_available': false, 'behind': 0};
          },
        );
        addTearDown(fleet.dispose);

        _setViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          _harness(
            child: FleetOverviewScreen(
              connections: [c1],
              session: fleet,
              createOperatorTools: (_) {
                final session = _TrackingOperatorToolsSession(admin.server);
                createdSessions.add(session);
                return session;
              },
              onOpenWorkspace: (_) {},
              onOpenHealth: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final restartBtn = find.byKey(const Key('fleet-restart-m1'));
        expect(restartBtn, findsOneWidget);
        expect(
          find.descendant(
            of: restartBtn,
            matching: find.byIcon(Icons.restart_alt),
          ),
          findsOneWidget,
        );
        expect(tester.getSize(restartBtn).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(restartBtn).height, greaterThanOrEqualTo(48));
        // Icon-only: no visible restart text beside the button before tapping.
        expect(find.text('Restart Hermes gateway'), findsNothing);

        // Tap -> confirmation dialog opens; cancel does not send POST.
        await tester.tap(restartBtn);
        await tester.pumpAndSettle();
        expect(find.text('Restart Hermes gateway'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('fleet-restart-cancel')));
        await tester.pumpAndSettle();
        expect(restartCalls, 0);

        // Tap again -> confirm -> immediate visible feedback while held.
        await tester.tap(restartBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('fleet-restart-confirm')));
        await tester.pump();
        await tester.pump();

        expect(restartCalls, 1);
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(
          find.descendant(
            of: restartBtn,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );

        // Complete restart POST -> server reports draining -> GatewayRestartStatusPanel shown.
        restartGate.complete();
        await tester.pumpAndSettle();

        expect(find.byType(GatewayRestartStatusPanel), findsOneWidget);
        expect(
          find.byKey(const ValueKey('gateway-restart-waiting-banner')),
          findsOneWidget,
        );
        expect(find.text('Nightly triage'), findsOneWidget);

        // Unmounting disposes the operator tools session cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        expect(createdSessions, hasLength(1));
        expect(createdSessions.single.isDisposed, isTrue);
      },
    );

    testWidgets(
      'wide DeX (1360dp): 3rd pane Resources & server toggleable via button & Ctrl+., live telemetry, versions & gateway restart disposal on switch',
      (tester) async {
        final c1 = _conn('m1', 'Atlas Home', icon: ConnectionIcon.home);
        final c2 = _conn('m2', 'Studio Box', icon: ConnectionIcon.desktop);

        final hostFixture = HostResourcesFixture();
        addTearDown(hostFixture.server.close);
        final hostSession = HostResourcesSession(hostFixture.server);
        addTearDown(hostSession.dispose);
        await hostSession.refresh();

        final adminFixture = AdministrationFixture('Atlas Home')
          ..override = (method, endpoint, query, body) async {
            if (method == 'POST' && endpoint == 'gateway/restart') {
              return {'ok': true, 'pid': 7711};
            }
            if (method == 'GET' && endpoint == 'status') {
              return _healthyStatus(gatewayState: 'draining', activeAgents: 2);
            }
            if (method == 'GET' &&
                endpoint == 'actions/gateway-restart/status') {
              return {'running': true, 'pid': 7711, 'output': 'Waiting...'};
            }
            if (method == 'GET' && endpoint == 'hermes/update/active-work') {
              return const {'active_work': <Map<String, dynamic>>[]};
            }
            return const {};
          };
        addTearDown(adminFixture.server.close);

        final sessions = <_TrackingOperatorToolsSession>[];
        var openedHealthId = '';
        final fleet = FleetSession(
          read: (conn, endpoint) async {
            if (endpoint == 'status') {
              return _healthyStatus(
                version: conn.id == 'm1' ? '0.9.5' : '0.9.4',
                activeAgents: conn.id == 'm1' ? 2 : 0,
              );
            }
            if (endpoint == 'system/stats') {
              return _healthyStats(
                hostname: conn.id == 'm1' ? 'atlas.local' : 'studio.local',
                cpu: conn.id == 'm1' ? 41 : 19,
                mem: 62,
                disk: 74,
              );
            }
            return conn.id == 'm1'
                ? const {'update_available': true, 'behind': 2}
                : const {'update_available': false, 'behind': 0};
          },
        );
        addTearDown(fleet.dispose);

        _setViewport(tester, const Size(1360, 840));
        await tester.pumpWidget(
          _harness(
            child: FleetOverviewScreen(
              connections: [c1, c2],
              session: fleet,
              wingVersionLoader: () async => '1.9.0',
              hostResourcesFor: (c) => c.id == 'm1' ? hostSession : null,
              createOperatorTools: (_) {
                final session = _TrackingOperatorToolsSession(
                  adminFixture.server,
                );
                sessions.add(session);
                return session;
              },
              onOpenWorkspace: (_) {},
              onOpenHealth: (c) => openedHealthId = c.id,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Docked right 3rd pane is open by default on wide DeX (>= 1200dp).
        final rightPane = find.byKey(const ValueKey('fleet-right-inspector'));
        expect(rightPane, findsOneWidget);
        expect(find.text('Resources & server'), findsOneWidget);
        expect(find.text('HOST TELEMETRY'), findsOneWidget);
        expect(find.text('VERSIONS & UPDATES'), findsOneWidget);
        expect(find.text('GATEWAY & ACTIONS'), findsOneWidget);
        expect(
          find.descendant(
            of: rightPane,
            matching: find.byType(AdaptiveInspectorMeter),
          ),
          findsNWidgets(3),
        );
        // Versions & updates card renders Wing client & Hermes host versions.
        expect(find.text('v1.9.0'), findsOneWidget);
        expect(find.text('v0.9.5'), findsWidgets);
        expect(find.text('-2 commits'), findsWidgets);

        // Quick action jump to Health works.
        await tester.tap(find.byKey(const ValueKey('fleet-pane-open-health')));
        await tester.pumpAndSettle();
        expect(openedHealthId, 'm1');

        // Restart Hermes gateway from selected machine header action bar.
        final inspectorRestart = find.byKey(
          const Key('fleet-inspector-restart-gateway'),
        );
        expect(inspectorRestart, findsOneWidget);
        await tester.tap(inspectorRestart);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('fleet-restart-confirm')));
        await tester.pumpAndSettle();

        expect(find.byType(GatewayRestartStatusPanel), findsOneWidget);
        expect(sessions, hasLength(1));
        expect(sessions.first.isDisposed, isFalse);

        // Switching to machine 2 disposes machine 1's operator tools cleanly.
        await tester.tap(find.byKey(const Key('fleet-machine-card-m2')));
        await tester.pumpAndSettle();
        expect(sessions.first.isDisposed, isTrue);
        expect(find.byType(GatewayRestartStatusPanel), findsNothing);
        expect(find.text('studio.local'), findsOneWidget);

        // Toggle right inspector closed and open via header toggle button.
        final toggleBtn = find.byKey(const ValueKey('adaptive-inspector-toggle'));
        expect(toggleBtn, findsOneWidget);
        await tester.tap(toggleBtn);
        await tester.pumpAndSettle();
        expect(rightPane, findsNothing);

        await tester.tap(toggleBtn);
        await tester.pumpAndSettle();
        expect(rightPane, findsOneWidget);

        // Toggle via Ctrl+. keyboard shortcut.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(rightPane, findsNothing);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(rightPane, findsOneWidget);

        // Close button inside AdaptiveInspectorPane closes it too.
        await tester.tap(find.byKey(const ValueKey('adaptive-inspector-close')));
        await tester.pumpAndSettle();
        expect(rightPane, findsNothing);
      },
    );

    testWidgets(
      'wide DeX (1360dp) Fleet renders cleanly at 200% text scale in dark and light themes',
      (tester) async {
        final c1 = _conn('m1', 'Production Primary Hermes Host');
        final fleet = FleetSession(
          read: (conn, endpoint) async {
            if (endpoint == 'status') return _healthyStatus();
            if (endpoint == 'system/stats') return _healthyStats();
            return const {'update_available': true, 'behind': 3};
          },
        );
        addTearDown(fleet.dispose);

        _setViewport(tester, const Size(1360, 840));
        for (final brightness in Brightness.values) {
          await tester.pumpWidget(
            _harness(
              brightness: brightness,
              textScale: 2.0,
              child: FleetOverviewScreen(
                connections: [c1],
                session: fleet,
                wingVersionLoader: () async => '1.9.0',
                onOpenWorkspace: (_) {},
                onOpenHealth: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('fleet-right-inspector')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('Phase 2 DeX — Hermes Health 3rd Pane Telemetry & Recovery', () {
    testWidgets(
      'wide DeX (1360dp) shows toggleable Telemetry & recovery inspector with meters, runtime summary, and shortcuts; hidden at 800dp',
      (tester) async {
        final fixture = HostResourcesFixture();
        addTearDown(fixture.server.close);
        final hostResources = HostResourcesSession(fixture.server);
        addTearDown(hostResources.dispose);
        final status = ServerConnectionStatus('Home server')
          ..access = ConnectionAvailability.available;
        addTearDown(status.dispose);
        final health = AdministrationHealth(
          fixture.server,
          connectionStatus: status,
        );
        addTearDown(health.dispose);
        final operatorTools = HealthOperatorToolsSession(fixture.server);
        addTearDown(operatorTools.dispose);

        await hostResources.refresh();
        await operatorTools.refreshGateway();

        // Standard 800x600 viewport (< 1200dp): NO right inspector pane.
        _setViewport(tester, const Size(800, 600));
        await tester.pumpWidget(
          _harness(
            child: Scaffold(
              body: AdminHealthContent(
                health: health,
                hostResources: hostResources,
                operatorTools: operatorTools,
                profile: null,
                accessChecks: () => null,
                onReviewAccess: null,
                onRefresh: hostResources.refresh,
                onOpenDestination: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('health-right-inspector')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('adaptive-inspector-toggle')),
          findsNothing,
        );

        // Wide DeX 1360x840 viewport (>= 1200dp): docked right inspector open by default.
        var connectionsOpened = false;
        _setViewport(tester, const Size(1360, 840));
        await tester.pumpWidget(
          _harness(
            child: Scaffold(
              body: AdminHealthContent(
                health: health,
                hostResources: hostResources,
                operatorTools: operatorTools,
                profile: null,
                accessChecks: () => null,
                onReviewAccess: null,
                onConnections: () => connectionsOpened = true,
                onRefresh: hostResources.refresh,
                onOpenDestination: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rightPane = find.byKey(const ValueKey('health-right-inspector'));
        expect(rightPane, findsOneWidget);
        expect(find.text('Telemetry & recovery'), findsOneWidget);
        expect(find.text('HOST TELEMETRY'), findsOneWidget);
        expect(find.text('RUNTIME & TRANSPORT'), findsOneWidget);
        expect(find.text('RECOVERY SHORTCUTS'), findsOneWidget);
        expect(
          find.descendant(
            of: rightPane,
            matching: find.byType(AdaptiveInspectorMeter),
          ),
          findsNWidgets(3),
        );

        // Refresh host telemetry button triggers hostResources.refresh().
        final beforeRequests = fixture.requests.length;
        await tester.tap(
          find.byKey(const ValueKey('health-inspector-refresh-host')),
        );
        await tester.pumpAndSettle();
        expect(fixture.requests.length, greaterThan(beforeRequests));

        // Manage connections shortcut invokes callback.
        await tester.tap(
          find.byKey(const ValueKey('health-inspector-connections')),
        );
        await tester.pumpAndSettle();
        expect(connectionsOpened, isTrue);

        // Toggle via header toggle button & Ctrl+. shortcut.
        final toggleBtn = find.byKey(const ValueKey('adaptive-inspector-toggle'));
        await tester.tap(toggleBtn);
        await tester.pumpAndSettle();
        expect(rightPane, findsNothing);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(rightPane, findsOneWidget);

        // View logs shortcut opens AdminLogsPage.
        await tester.tap(
          find.byKey(const ValueKey('health-inspector-open-logs')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AdminLogsPage), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'wide DeX (1360dp) Health renders cleanly at 200% text scale in dark and light themes',
      (tester) async {
        final fixture = HostResourcesFixture();
        addTearDown(fixture.server.close);
        final hostResources = HostResourcesSession(fixture.server);
        addTearDown(hostResources.dispose);
        final health = AdministrationHealth(fixture.server);
        addTearDown(health.dispose);
        await hostResources.refresh();

        _setViewport(tester, const Size(1360, 840));
        for (final brightness in Brightness.values) {
          await tester.pumpWidget(
            _harness(
              brightness: brightness,
              textScale: 2.0,
              child: Scaffold(
                body: AdminHealthContent(
                  health: health,
                  hostResources: hostResources,
                  profile: null,
                  accessChecks: () => null,
                  onReviewAccess: null,
                  onRefresh: hostResources.refresh,
                  onOpenDestination: (_) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('health-right-inspector')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
