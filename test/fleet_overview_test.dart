import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/connection.dart';
import 'package:wing/core/models/fleet_machine.dart';
import 'package:wing/core/screens/fleet_overview_screen.dart';
import 'package:wing/core/services/fleet_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/selection_viewport.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import 'support/pull_refresh_helper.dart';

SavedConnection _conn(
  String id,
  String label, {
  ConnectionIcon icon = ConnectionIcon.server,
  String host = '192.168.1.10',
  int port = 8642,
  int? dashboardPortOverride = 9119,
  String? cloudInstanceId,
}) => SavedConnection(
  id: id,
  label: label,
  icon: icon,
  host: host,
  port: port,
  apiKey: '',
  dashboardPortOverride: dashboardPortOverride,
  cloudInstanceId: cloudInstanceId,
);

Map<String, dynamic> _healthyStatus({
  String version = '0.9.4',
  int activeAgents = 2,
  int activeSessions = 4,
  bool gatewayRunning = true,
  bool gatewayBusy = false,
  String overall = 'ok',
  List<Object> profiles = const ['default', 'research'],
}) => <String, dynamic>{
  'overall': overall,
  'version': version,
  'gateway_running': gatewayRunning,
  'gateway_state': gatewayRunning ? 'running' : 'stopped',
  'active_agents': activeAgents,
  'gateway_busy': gatewayBusy,
  'active_sessions': activeSessions,
  'profiles': profiles,
  'can_update_hermes': true,
};

Map<String, dynamic> _healthyStats({
  String hostname = 'atlas-box',
  String os = 'Linux',
  String release = '6.8',
  String arch = 'x86_64',
  double cpu = 34.2,
  double mem = 61.5,
  double disk = 48.0,
}) => <String, dynamic>{
  'hostname': hostname,
  'os': os,
  'release': release,
  'arch': arch,
  'cpu_percent': cpu,
  'memory': <String, dynamic>{'percent': mem},
  'disk': <String, dynamic>{'percent': disk},
  'uptime_seconds': 93780,
  'load_avg': <double>[0.42, 0.55, 0.48],
};

Widget _harness({
  required Widget child,
  required Size size,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) {
  return MaterialApp(
    theme: wingTheme(brightness),
    home: MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: TextScaler.linear(textScale),
      ),
      child: child,
    ),
  );
}

void main() {
  group('FleetMachineSnapshot & FleetSummary', () {
    test('parses healthy full responses cleanly', () {
      final connection = _conn('m1', 'Atlas');
      final checkedAt = DateTime.utc(2026, 12, 10, 14, 0);
      final snapshot = FleetMachineSnapshot.fromResponses(
        connection: connection,
        status: _healthyStatus(
          profiles: [
            {'name': 'default'},
            {'name': 'research'},
            'ops',
          ],
        ),
        systemStats: _healthyStats(),
        updateCheck: <String, dynamic>{
          'update_available': true,
          'behind': 3,
        },
        localActiveChats: 2,
        unresolvedAlerts: 1,
        checkedAt: checkedAt,
      );

      expect(snapshot.health, FleetMachineHealth.online);
      expect(snapshot.hostname, 'atlas-box');
      expect(snapshot.osSummary, 'Linux 6.8 · x86_64');
      expect(snapshot.hermesVersion, '0.9.4');
      expect(snapshot.displayVersion, 'v0.9.4');
      expect(snapshot.gatewayRunning, isTrue);
      expect(snapshot.gatewayLabel, 'Running · 2 active');
      expect(snapshot.activeAgents, 2);
      expect(snapshot.activeSessions, 4);
      expect(snapshot.profileCount, 3);
      expect(snapshot.profileNames, ['default', 'research', 'ops']);
      expect(snapshot.cpuPercent, 34.2);
      expect(snapshot.memoryPercent, 61.5);
      expect(snapshot.diskPercent, 48.0);
      expect(snapshot.uptime, const Duration(seconds: 93780));
      expect(snapshot.loadAverage?.oneMinute, 0.42);
      expect(snapshot.updateAvailable, isTrue);
      expect(snapshot.behindCommits, 3);
      expect(snapshot.localActiveChats, 2);
      expect(snapshot.unresolvedAlerts, 1);
      expect(snapshot.checkedAt, checkedAt);
      expect(snapshot.error, isNull);
    });

    test('tolerates partial and missing fields from older or degraded servers', () {
      final connection = _conn('m2', 'Legacy Box');
      final degraded = FleetMachineSnapshot.fromResponses(
        connection: connection,
        status: <String, dynamic>{
          'overall': 'ok',
          'gateway_running': false,
          'active_agents': 'invalid',
          'profiles': 'not-a-list',
        },
        systemStats: <String, dynamic>{
          'os': 'Darwin',
          'cpu_percent': double.nan,
          'memory': <String, dynamic>{'percent': 150},
        },
        checkedAt: DateTime.utc(2026, 12, 10),
      );

      expect(degraded.health, FleetMachineHealth.degraded);
      expect(degraded.gatewayLabel, 'Stopped');
      expect(degraded.osSummary, 'Darwin');
      expect(degraded.cpuPercent, isNull);
      expect(degraded.memoryPercent, isNull);
      expect(degraded.activeAgents, 0);
      expect(degraded.profileCount, 0);

      final offline = FleetMachineSnapshot.fromResponses(
        connection: connection,
        error: 'Host unreachable',
      );
      expect(offline.health, FleetMachineHealth.offline);
      expect(offline.gatewayLabel, 'Unreachable');
      expect(offline.error, 'Host unreachable');
    });

    test('aggregates healthy, degraded, offline, agents, and alerts accurately', () {
      final c1 = _conn('c1', 'One');
      final c2 = _conn('c2', 'Two');
      final c3 = _conn('c3', 'Three');

      final summary = FleetSummary.fromSnapshots([
        FleetMachineSnapshot(
          connection: c1,
          health: FleetMachineHealth.online,
          activeAgents: 2,
          unresolvedAlerts: 0,
        ),
        FleetMachineSnapshot(
          connection: c2,
          health: FleetMachineHealth.degraded,
          activeAgents: 1,
          unresolvedAlerts: 2,
        ),
        FleetMachineSnapshot(
          connection: c3,
          health: FleetMachineHealth.offline,
          activeAgents: 5, // Retained old count should not inflate live agents.
          unresolvedAlerts: 1, // Unresolved local alerts still count.
        ),
      ]);

      expect(summary.total, 3);
      expect(summary.online, 1);
      expect(summary.degraded, 1);
      expect(summary.offline, 1);
      expect(summary.activeAgents, 3);
      expect(summary.unresolvedAlerts, 3);
    });
  });

  group('FleetSession', () {
    test('probes in parallel with bounded concurrency and ignores update errors', () async {
      final connections = [
        for (var i = 0; i < 5; i++) _conn('m$i', 'Machine $i'),
      ];
      var inFlightMachines = 0;
      var peakInFlightMachines = 0;
      final activeByMachine = <String, int>{};

      final session = FleetSession(
        maxConcurrency: 2,
        activeChatsFor: (id) => id == 'm0' ? 3 : 0,
        alertsFor: (id) => id == 'm1' ? 2 : 0,
        read: (conn, endpoint) async {
          final current = (activeByMachine[conn.id] ?? 0) + 1;
          activeByMachine[conn.id] = current;
          if (current == 1) {
            inFlightMachines++;
            if (inFlightMachines > peakInFlightMachines) {
              peakInFlightMachines = inFlightMachines;
            }
          }
          try {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            if (endpoint == 'hermes/update/check') {
              throw const SocketException('update check unsupported');
            }
            if (endpoint == 'status') {
              return _healthyStatus(
                overall: conn.id == 'm1' ? 'degraded' : 'ok',
                activeAgents: conn.id == 'm0' ? 2 : 0,
              );
            }
            return _healthyStats(hostname: 'host-${conn.id}');
          } finally {
            final remaining = (activeByMachine[conn.id] ?? 1) - 1;
            activeByMachine[conn.id] = remaining;
            if (remaining == 0) inFlightMachines--;
          }
        },
      );
      addTearDown(session.dispose);

      await session.refreshAll(connections);

      expect(peakInFlightMachines, lessThanOrEqualTo(2));
      expect(session.isRefreshing, isFalse);
      expect(session.summary.total, 5);
      expect(session.summary.online, 4);
      expect(session.summary.degraded, 1);
      expect(session.summary.offline, 0);
      expect(session.summary.activeAgents, 2);
      expect(session.summary.unresolvedAlerts, 2);
      expect(session.snapshotFor('m0')?.localActiveChats, 3);
      expect(session.snapshotFor('m0')?.error, isNull);
      expect(session.snapshotFor('m0')?.updateAvailable, isFalse);
    });

    test('retains previous observations on transient failure', () async {
      final c1 = _conn('m1', 'Atlas');
      var shouldFail = false;
      final t1 = DateTime.utc(2026, 12, 10, 10, 0);
      var clock = t1;

      final session = FleetSession(
        now: () => clock,
        read: (conn, endpoint) async {
          if (shouldFail) throw const SocketException('Network down');
          if (endpoint == 'status') return _healthyStatus(version: '1.2.3');
          if (endpoint == 'system/stats') {
            return _healthyStats(hostname: 'atlas-prod', cpu: 52.0);
          }
          return <String, dynamic>{'update_available': false, 'behind': 0};
        },
      );
      addTearDown(session.dispose);

      await session.refreshAll([c1]);
      final first = session.snapshotFor('m1')!;
      expect(first.health, FleetMachineHealth.online);
      expect(first.hostname, 'atlas-prod');
      expect(first.cpuPercent, 52.0);
      expect(first.checkedAt, t1);

      shouldFail = true;
      clock = DateTime.utc(2026, 12, 10, 10, 5);
      await session.refreshOne(c1);

      final retained = session.snapshotFor('m1')!;
      expect(retained.health, FleetMachineHealth.offline);
      expect(retained.hostname, 'atlas-prod');
      expect(retained.hermesVersion, '1.2.3');
      expect(retained.cpuPercent, 52.0);
      expect(retained.checkedAt, t1);
      expect(retained.error, 'Host unreachable');
    });

    test('generation fence discards stale refresh and disposed reads', () async {
      final c1 = _conn('m1', 'Atlas');
      final firstStatus = Completer<Map<String, dynamic>>();
      final secondStatus = Completer<Map<String, dynamic>>();
      var statusCalls = 0;

      final session = FleetSession(
        read: (conn, endpoint) async {
          if (endpoint == 'status') {
            statusCalls++;
            return statusCalls == 1 ? firstStatus.future : secondStatus.future;
          }
          if (endpoint == 'system/stats') {
            return _healthyStats(hostname: 'host-$statusCalls');
          }
          return <String, dynamic>{};
        },
      );

      final firstRun = session.refreshAll([c1]);
      final secondRun = session.refreshOne(c1);

      // Complete newer refresh first, then let stale older refresh complete.
      secondStatus.complete(_healthyStatus(version: '2.0.0'));
      await secondRun;
      expect(session.snapshotFor('m1')?.hermesVersion, '2.0.0');

      firstStatus.complete(_healthyStatus(version: '1.0.0'));
      await firstRun;
      // Newer generation won; stale 1.0.0 was discarded.
      expect(session.snapshotFor('m1')?.hermesVersion, '2.0.0');

      // Now verify generation fence on dispose while a read is in flight.
      final thirdStatus = Completer<Map<String, dynamic>>();
      var notificationsAfterDispose = 0;
      final session2 = FleetSession(
        read: (conn, endpoint) => endpoint == 'status'
            ? thirdStatus.future
            : Future.value(_healthyStats()),
      );
      var disposed = false;
      session2.addListener(() {
        if (disposed) notificationsAfterDispose++;
      });

      final pending = session2.refreshAll([c1]);
      disposed = true;
      session2.dispose();

      thirdStatus.complete(_healthyStatus(version: '3.0.0'));
      await pending;
      expect(notificationsAfterDispose, 0);
    });
  });

  group('FleetOverviewView widget tests', () {
    testWidgets('compact phone (390dp): summary strip, cards, workspace tap, icon-only actions & loading feedback', (
      tester,
    ) async {
      final c1 = _conn('m1', 'Atlas Home', icon: ConnectionIcon.home);
      final c2 = _conn('m2', 'Build Box', icon: ConnectionIcon.terminal);
      final c3 = _conn('m3', 'Lab Node', icon: ConnectionIcon.beaker);

      final refreshGate = Completer<void>();
      var holdRefresh = false;

      final session = FleetSession(
        activeChatsFor: (id) => id == 'm1' ? 2 : 0,
        alertsFor: (id) => id == 'm2' ? 3 : 0,
        read: (conn, endpoint) async {
          if (holdRefresh) await refreshGate.future;
          if (conn.id == 'm3') throw const SocketException('unreachable');
          if (endpoint == 'status') {
            return _healthyStatus(
              overall: conn.id == 'm2' ? 'degraded' : 'ok',
              gatewayRunning: conn.id != 'm2',
              activeAgents: conn.id == 'm1' ? 2 : 0,
              profiles: ['default', 'work'],
            );
          }
          if (endpoint == 'system/stats') {
            return _healthyStats(
              hostname: '${conn.id}.lan',
              cpu: 28,
              mem: 54,
              disk: 71,
            );
          }
          return conn.id == 'm1'
              ? <String, dynamic>{'update_available': true, 'behind': 3}
              : <String, dynamic>{'update_available': false, 'behind': 0};
        },
      );
      addTearDown(session.dispose);

      SavedConnection? openedWorkspace;
      SavedConnection? openedHealth;
      SavedConnection? edited;
      SavedConnection? removed;

      await tester.pumpWidget(
        _harness(
          size: const Size(390, 844),
          child: FleetOverviewScreen(
            connections: [c1, c2, c3],
            session: session,
            onOpenWorkspace: (c) => openedWorkspace = c,
            onOpenHealth: (c) => openedHealth = c,
            onEditConnection: (c) => edited = c,
            onRemoveConnection: (c) => removed = c,
            onAddConnection: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Compact list, NOT two-pane inspector.
      expect(find.byKey(const Key('fleet-compact-list')), findsOneWidget);
      expect(find.byKey(const Key('fleet-two-pane')), findsNothing);
      expect(find.byKey(const Key('fleet-inspector')), findsNothing);

      // Summary strip metrics and status text; mobile omits the page-level
      // Refresh fleet icon because StudioRefresh owns pull-to-refresh.
      expect(find.byKey(const Key('fleet-summary-strip')), findsOneWidget);
      expect(find.byKey(const Key('fleet-refresh-all')), findsNothing);
      expect(find.byTooltip('Refresh fleet'), findsNothing);
      expect(find.text('1 degraded · 1 offline'), findsOneWidget);
      expect(find.text('1/3'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);

      // Rich card details.
      expect(find.text('Atlas Home'), findsOneWidget);
      expect(find.text('Running · 2 active'), findsOneWidget);
      expect(find.text('-3 commits'), findsOneWidget);
      expect(find.text('3 alerts'), findsOneWidget);
      expect(find.text('Stopped'), findsOneWidget);
      expect(find.text('Unreachable'), findsOneWidget);
      expect(find.text('28%'), findsWidgets);

      // Tapping a card on phone opens workspace directly.
      await tester.tap(find.text('Atlas Home'));
      await tester.pumpAndSettle();
      expect(openedWorkspace?.id, 'm1');

      // Icon-only actions: verify 48dp touch targets and callbacks, no visible labels.
      final healthButton = find.byKey(const Key('fleet-health-m1'));
      final editButton = find.byKey(const Key('fleet-edit-m1'));
      final removeButton = find.byKey(const Key('fleet-remove-m1'));
      expect(tester.getSize(healthButton).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(healthButton).height, greaterThanOrEqualTo(48));
      expect(find.text('Open health'), findsNothing);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Remove'), findsNothing);

      await tester.tap(healthButton);
      await tester.pumpAndSettle();
      expect(openedHealth?.id, 'm1');

      await tester.tap(editButton);
      await tester.pumpAndSettle();
      expect(edited?.id, 'm1');

      await tester.tap(removeButton);
      await tester.pumpAndSettle();
      expect(removed?.id, 'm1');

      // Immediate visible loading feedback while an explicit refresh is held.
      holdRefresh = true;
      await tester.tap(find.byKey(const Key('fleet-refresh-m1')));
      await tester.pump();
      await tester.pump();

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        find.byKey(const ValueKey('studio-refresh-morph-wing')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 1250));
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);

      refreshGate.complete();
      await tester.pumpAndSettle();

      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(StudioLoading), findsNothing);
    });

    testWidgets(
      'compact phone (390dp): pull-to-refresh owns whole-fleet refresh with no summary refresh icon',
      (tester) async {
        final c1 = _conn('m1', 'Claw', icon: ConnectionIcon.server);
        final pullGate = Completer<void>();
        var holdPull = false;
        var reads = 0;

        final session = FleetSession(
          read: (conn, endpoint) async {
            reads++;
            if (holdPull) await pullGate.future;
            if (endpoint == 'status') return _healthyStatus();
            if (endpoint == 'system/stats') return _healthyStats();
            return const {'update_available': false, 'behind': 0};
          },
        );
        addTearDown(session.dispose);

        await tester.pumpWidget(
          _harness(
            size: const Size(390, 844),
            child: FleetOverviewScreen(
              connections: [c1],
              session: session,
              onOpenWorkspace: (_) {},
              onAddConnection: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('fleet-refresh-all')), findsNothing);
        expect(find.byTooltip('Refresh fleet'), findsNothing);
        expect(find.text('1 instance'), findsOneWidget);

        final beforePullReads = reads;
        holdPull = true;
        await pullToRefresh(tester);
        expect(reads, greaterThan(beforePullReads));
        expect(find.byType(StudioLoading), findsOneWidget);

        pullGate.complete();
        await tester.pumpAndSettle();
        expect(find.byType(StudioLoading), findsNothing);
      },
    );

    testWidgets('wide DeX (1100dp): two-pane master list + FleetMachineInspector with viewportSelection', (
      tester,
    ) async {
      final c1 = _conn('m1', 'Atlas Home', icon: ConnectionIcon.home);
      final c2 = _conn('m2', 'Studio Server', icon: ConnectionIcon.desktop);

      final session = FleetSession(
        activeChatsFor: (id) => id == 'm2' ? 4 : 1,
        alertsFor: (id) => id == 'm2' ? 2 : 0,
        read: (conn, endpoint) async {
          if (endpoint == 'status') {
            return _healthyStatus(
              activeAgents: conn.id == 'm2' ? 3 : 1,
              profiles: conn.id == 'm2'
                  ? ['default', 'engineering', 'ops']
                  : ['default'],
            );
          }
          if (endpoint == 'system/stats') {
            return _healthyStats(
              hostname: conn.id == 'm2' ? 'studio-dex.local' : 'atlas.local',
              cpu: conn.id == 'm2' ? 77 : 22,
            );
          }
          return <String, dynamic>{'update_available': false, 'behind': 0};
        },
      );
      addTearDown(session.dispose);

      SavedConnection? openedWorkspace;
      SavedConnection? openedHealth;

      await tester.pumpWidget(
        _harness(
          size: const Size(1100, 800),
          child: Scaffold(
            body: FleetOverviewView(
              connections: [c1, c2],
              session: session,
              onOpenWorkspace: (c) => openedWorkspace = c,
              onOpenHealth: (c) => openedHealth = c,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fleet-two-pane')), findsOneWidget);
      expect(find.byKey(const Key('fleet-inspector')), findsOneWidget);
      expect(find.byKey(const Key('fleet-refresh-all')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('fleet-refresh-all')),
          matching: find.byType(StudioRefreshMorphButton),
        ),
        findsOneWidget,
      );
      expect(find.text('atlas.local'), findsOneWidget);

      // Every SelectableText inside the inspector is wrapped in SelectionViewport.
      final selectableFinder = find.descendant(
        of: find.byKey(const Key('fleet-inspector')),
        matching: find.byType(SelectableText),
      );
      expect(selectableFinder, findsWidgets);
      for (final element in selectableFinder.evaluate()) {
        final hasViewport =
            element.findAncestorWidgetOfExactType<SelectionViewport>() != null;
        expect(hasViewport, isTrue);
      }

      // Selecting second machine updates the inspector without opening workspace.
      await tester.tap(find.byKey(const Key('fleet-machine-card-m2')));
      await tester.pumpAndSettle();
      expect(openedWorkspace, isNull);
      expect(find.text('studio-dex.local'), findsOneWidget);
      expect(find.text('engineering'), findsOneWidget);
      expect(find.text('ops'), findsOneWidget);
      expect(find.text('Profiles (3)'), findsOneWidget);

      // Inspector icon-only actions work and meet 48dp target minimum.
      final openWorkspaceBtn = find.byKey(
        const Key('fleet-inspector-open-workspace'),
      );
      final openHealthBtn = find.byKey(
        const Key('fleet-inspector-open-health'),
      );
      expect(tester.getSize(openWorkspaceBtn).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(openWorkspaceBtn).height, greaterThanOrEqualTo(48));

      await tester.tap(openWorkspaceBtn);
      await tester.pumpAndSettle();
      expect(openedWorkspace?.id, 'm2');

      await tester.tap(openHealthBtn);
      await tester.pumpAndSettle();
      expect(openedHealth?.id, 'm2');
    });

    testWidgets('empty state shows Add instance affordance', (tester) async {
      var added = false;
      await tester.pumpWidget(
        _harness(
          size: const Size(390, 844),
          child: Scaffold(
            body: FleetOverviewView(
              connections: const [],
              onAddConnection: () => added = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fleet-empty-state')), findsOneWidget);
      expect(find.text('No Hermes instances yet'), findsOneWidget);

      await tester.tap(find.byKey(const Key('fleet-empty-add')));
      await tester.pumpAndSettle();
      expect(added, isTrue);
    });

    testWidgets(
      'auto-refreshes when returning from a workspace route after deferred cold-start mount and ignores popup dismissals',
      (tester) async {
        final c1 = _conn('m1', 'Claw', icon: ConnectionIcon.server);
        var statusCalls = 0;
        var cpuPercent = 42.0;
        Completer<void>? readGate;

        final session = FleetSession(
          read: (conn, endpoint) async {
            if (endpoint == 'status') statusCalls++;
            if (readGate != null) await readGate.future;
            if (endpoint == 'status') {
              return _healthyStatus(activeAgents: 0, gatewayRunning: true);
            }
            if (endpoint == 'system/stats') {
              return _healthyStats(hostname: 'claw.local', cpu: cpuPercent);
            }
            return const {'update_available': false, 'behind': 0};
          },
        );
        addTearDown(session.dispose);

        final autoRefresh = ValueNotifier<bool>(false);
        addTearDown(autoRefresh.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: MediaQuery(
              data: const MediaQueryData(size: Size(390, 844)),
              child: ValueListenableBuilder<bool>(
                valueListenable: autoRefresh,
                builder: (context, allowAutoRefresh, _) => FleetOverviewScreen(
                  connections: [c1],
                  session: session,
                  autoRefreshOnOpen: allowAutoRefresh,
                  onOpenWorkspace: (_) {
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (routeContext) => Scaffold(
                          body: TextButton(
                            onPressed: () => Navigator.of(routeContext).pop(),
                            child: const Text('Back to Fleet'),
                          ),
                        ),
                      ),
                    );
                  },
                  onEditConnection: (_) {},
                  onAddConnection: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Cold-start auto-entry deferred Fleet probes while Home is about to push workspace.
        expect(statusCalls, 0);
        expect(find.text('Checking'), findsOneWidget);
        expect(find.text('0/1'), findsOneWidget);

        // Workspace pushes over Home; autoRefreshOnOpen flips to true while covered.
        await tester.tap(find.text('Claw'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        autoRefresh.value = true;
        await tester.pump();
        expect(statusCalls, 0);

        // Returning from Workspace triggers automatic refresh with immediate header feedback.
        readGate = Completer<void>();
        await tester.tap(find.text('Back to Fleet'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(statusCalls, 1);
        expect(find.byType(StudioLoading), findsOneWidget);

        readGate.complete();
        readGate = null;
        await tester.pumpAndSettle();

        expect(find.byType(StudioLoading), findsNothing);
        expect(find.text('Checking'), findsNothing);
        expect(find.text('1/1'), findsOneWidget);
        expect(find.text('Idle'), findsOneWidget);
        expect(find.text('42%'), findsOneWidget);

        // Dismissing a PopupRoute (instance options menu) must NOT re-probe Fleet.
        await tester.tap(find.byTooltip('Instance options'));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(statusCalls, 1);

        // Leaving for Workspace and returning refreshes with updated telemetry while
        // keeping the retained observation visible during the held probe.
        await tester.tap(find.text('Claw'));
        await tester.pumpAndSettle();
        expect(statusCalls, 1);

        cpuPercent = 82.0;
        readGate = Completer<void>();
        await tester.tap(find.text('Back to Fleet'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(statusCalls, 2);
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(find.text('42%'), findsOneWidget);

        readGate.complete();
        readGate = null;
        await tester.pumpAndSettle();

        expect(find.byType(StudioLoading), findsNothing);
        expect(find.text('82%'), findsOneWidget);
      },
    );

    testWidgets(
      'auto-refreshes when autoRefreshOnOpen enables while visible or a new unchecked connection arrives, and stays quiet when permanently disabled',
      (tester) async {
        final c1 = _conn('m1', 'Claw');
        final c2 = _conn('m2', 'Studio');
        var statusCalls = 0;

        final session = FleetSession(
          read: (conn, endpoint) async {
            if (endpoint == 'status') {
              statusCalls++;
              return _healthyStatus(activeAgents: 0);
            }
            if (endpoint == 'system/stats') {
              return _healthyStats(hostname: '${conn.id}.local');
            }
            return const {'update_available': false, 'behind': 0};
          },
        );
        addTearDown(session.dispose);

        final autoRefresh = ValueNotifier<bool>(false);
        final connections = ValueNotifier<List<SavedConnection>>([c1]);
        addTearDown(autoRefresh.dispose);
        addTearDown(connections.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: MediaQuery(
              data: const MediaQueryData(size: Size(390, 844)),
              child: ValueListenableBuilder<bool>(
                valueListenable: autoRefresh,
                builder: (context, allowAutoRefresh, _) =>
                    ValueListenableBuilder<List<SavedConnection>>(
                      valueListenable: connections,
                      builder: (context, list, _) => FleetOverviewScreen(
                        connections: list,
                        session: session,
                        autoRefreshOnOpen: allowAutoRefresh,
                        onOpenWorkspace: (_) {
                          Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (routeContext) => Scaffold(
                                body: TextButton(
                                  onPressed: () =>
                                      Navigator.of(routeContext).pop(),
                                  child: const Text('Return'),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // When autoRefreshOnOpen stays false, even pushing and popping a route stays quiet.
        expect(statusCalls, 0);
        await tester.tap(find.text('Claw'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Return'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(statusCalls, 0);

        // Enabling autoRefreshOnOpen while visible (e.g. startup auto-entry aborted) refreshes.
        autoRefresh.value = true;
        await tester.pumpAndSettle();
        expect(statusCalls, 1);
        expect(find.text('1/1'), findsOneWidget);

        // Adding a newly restored unchecked connection while visible refreshes automatically.
        connections.value = [c1, c2];
        await tester.pumpAndSettle();
        expect(statusCalls, 3);
        expect(find.text('2/2'), findsOneWidget);
        expect(find.text('Checking'), findsNothing);
      },
    );

    for (final brightness in const [Brightness.dark]) {
      for (final size in [const Size(390, 844), const Size(1100, 800)]) {
        testWidgets(
          'renders cleanly at 200% text scale in ${brightness.name} mode (${size.width.toInt()}dp)',
          (tester) async {
            final c1 = _conn('m1', 'Production Primary Hermes Host');
            final c2 = _conn('m2', 'Offline Backup Machine');
            final session = FleetSession(
              activeChatsFor: (_) => 3,
              alertsFor: (_) => 2,
              read: (conn, endpoint) async {
                if (conn.id == 'm2') throw const SocketException('down');
                if (endpoint == 'status') return _healthyStatus();
                if (endpoint == 'system/stats') return _healthyStats();
                return <String, dynamic>{
                  'update_available': true,
                  'behind': 4,
                };
              },
            );
            addTearDown(session.dispose);

            await tester.pumpWidget(
              _harness(
                size: size,
                brightness: brightness,
                textScale: 2.0,
                child: FleetOverviewScreen(
                  connections: [c1, c2],
                  session: session,
                  onOpenWorkspace: (_) {},
                  onOpenHealth: (_) {},
                  onEditConnection: (_) {},
                  onRemoveConnection: (_) {},
                  onAddConnection: () {},
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}
