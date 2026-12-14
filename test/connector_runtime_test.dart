import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:wing/core/screens/administration/admin_connectors_page.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/models/profile_connectors.dart';
import 'package:wing/core/models/health_alert.dart';
import 'package:wing/core/services/administration_overview.dart';
import 'package:wing/core/services/app_connections_session.dart';
import 'package:wing/core/services/connector_inventory.dart';
import 'package:wing/core/services/health_alert_incident_store.dart';
import 'package:wing/core/services/profile_connectors_session.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/widgets/health_alerts/health_alerts_scope.dart';

import 'helpers/journey_controls.dart';
import 'support/administration_fixture.dart';
import 'support/health_alerts_fixture.dart';
import 'support/host_resources_fixture.dart';
import 'support/form_family_capture.dart';

Map<String, dynamic> _member(String name, {String? plugin}) => {
  'name': name,
  'enabled': true,
  'transport': 'http',
  'auth': 'oauth',
  'source': plugin == null ? 'config' : 'plugin',
  'plugin': plugin,
};

Map<String, dynamic> _runtime(
  String name,
  String status, {
  bool auth = false,
  String? plugin,
}) => {
  'name': name,
  'transport': 'http',
  'tools': status == 'connected' ? 3 : 0,
  'connected': status == 'connected',
  'disabled': status == 'disabled',
  'status': status,
  'source': plugin == null ? 'config' : 'plugin',
  'plugin': plugin,
  'needs_auth': auth,
};

Map<String, dynamic> _status(List<Map<String, dynamic>> rows) => {
  'servers': rows,
  'checked_at': DateTime.now().millisecondsSinceEpoch,
};

void main() {
  setUpAll(loadFormFamilyFonts);
  test(
    'cached runtime distinguishes auth, configured, lazy and invalid facts',
    () {
      final runtime = ConnectorRuntimeObservation.decode(
        _status([
          _runtime('auth', 'failed', auth: true),
          _runtime('not-loaded', 'configured'),
          _runtime('lazy', 'lazy'),
        ]),
        DateTime.now(),
      );
      expect(runtime.rows['auth']!.label, 'Sign in again');
      expect(runtime.rows['not-loaded']!.needsAttention, isFalse);
      expect(runtime.rows['not-loaded']!.recovered, isFalse);
      expect(runtime.rows['lazy']!.recovered, isTrue);
      expect(
        runtime.issuesFor([
          ProfileConnector.decode(_member('auth')),
          ProfileConnector.decode(_member('not-loaded')),
        ]).keys,
        ['auth'],
      );
      expect(
        runtime.issuesFor([
          ProfileConnector.decode({..._member('auth'), 'enabled': false}),
        ]),
        isEmpty,
      );
      expect(() => runtime.rows.clear(), throwsUnsupportedError);
      final invalid = _runtime('invalid', 'connected')..remove('needs_auth');
      expect(
        () => ConnectorRuntimeObservation.decode(
          _status([invalid]),
          DateTime.now(),
        ),
        throwsFormatException,
      );
      expect(
        () => ConnectorRuntimeObservation.decode(
          _status([_runtime('a', 'connected'), _runtime('a', 'configured')]),
          DateTime.now(),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'inventory coalesces reads and fences late cached state after invalidation',
    () async {
      final old = Completer<Map<String, dynamic>>();
      var reads = 0;
      final inventory = ConnectorInventory(
        (_) async => {
          'servers': [_member('docs')],
        },
        (_) async {
          reads++;
          return reads == 1
              ? old.future
              : _status([_runtime('docs', 'connected')]);
        },
      );
      addTearDown(inventory.dispose);
      final first = inventory.refresh('work');
      expect(identical(first, inventory.refresh('work')), isTrue);
      await Future<void>.delayed(Duration.zero);
      inventory.invalidate('work');
      await inventory.refresh('work');
      old.complete(_status([_runtime('docs', 'failed', auth: true)]));
      await first;
      expect(reads, 2);
      expect(
        inventory.runtimeObservations['work']!.rows['docs']!.status,
        ConnectorRuntimeStatus.connected,
      );
    },
  );

  test(
    'runtime read failure preserves configuration and last cached provenance',
    () async {
      var fail = false;
      final inventory = ConnectorInventory(
        (_) async => {
          'servers': [_member('docs')],
        },
        (_) async {
          if (fail) throw TimeoutException('cached read');
          return _status([_runtime('docs', 'failed', auth: true)]);
        },
      );
      addTearDown(inventory.dispose);
      await inventory.refresh('work');
      final last = inventory.runtimeObservations['work'];
      fail = true;
      final membership = await inventory.refresh('work');
      expect(membership['servers'], hasLength(1));
      expect(inventory.observations['work']!.enabled['docs'], isTrue);
      expect(identical(inventory.runtimeObservations['work'], last), isTrue);
      expect(inventory.runtimeError('work'), isNotNull);
    },
  );

  test(
    'production connector owner reads exact scoped status without probes or auth',
    () async {
      final fixture = AdministrationFixture();
      final profiles = <String>[];
      fixture.rpcOverride = (method, params) async {
        expect(method, 'mcp.servers.status');
        profiles.add(params['profile'] as String);
        return _status([_runtime('docs', 'failed', auth: true)]);
      };
      fixture.override = (method, path, query, body) async {
        if (path == 'mcp/servers') {
          return {
            'servers': [_member('docs')],
          };
        }
        throw StateError('Unexpected $method $path');
      };
      final session = ProfileConnectorsSession(fixture.server.profile('work'));
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.state.verified, isTrue);
      final row = session.state.connectors.single;
      expect(row.canSignIn, isTrue);
      expect(session.state.runtime!.forConnector(row)!.needsAuth, isTrue);
      expect(session.state.probe, isNull);
      expect(profiles, ['work']);
      expect(fixture.requests.every((request) => request.$1 == 'GET'), isTrue);
    },
  );

  for (final detail in [false, true]) {
    testWidgets(
      'automatic runtime recovery updates the open ${detail ? 'detail' : 'list'}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final fixture = AdministrationFixture();
        var status = 'failed';
        Completer<void>? runtimeGate;
        fixture.override = (method, path, query, body) async {
          if (path == 'system/stats') return hostStatsPayload();
          if (path == 'status') return hostPressurePayload();
          if (path == 'mcp/servers') {
            return {
              'servers': [_member('docs')],
            };
          }
          throw StateError('Unexpected $method $path');
        };
        fixture.rpcOverride = (method, params) async {
          expectSync(method, 'mcp.servers.status');
          expectSync(params['profile'], 'work');
          if (runtimeGate case final gate?) await gate.future;
          return _status([_runtime('docs', status)]);
        };
        final alerts = HealthAlertsFixture(
          preferences,
          repository: fixture.server,
        );
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(Brightness.dark),
              home: AdminConnectorsPage(
                createSession: () =>
                    ProfileConnectorsSession(fixture.server.profile('work')),
                pushSetup: (_, _) async => throw StateError('Unexpected setup'),
                pushDetail: (context, name, createRoute) =>
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => AdminConnectorDetail(
                          createRoute: () => createRoute(name),
                        ),
                      ),
                    ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (detail) {
            await tester.tap(find.text('docs'));
            await tester.pumpAndSettle();
          }
          final failed = detail
              ? find.textContaining('Cached runtime: Connection failed')
              : find.text('http · Cached: Connection failed');
          expect(failed, findsOneWidget);
          expect(
            alerts.coordinator.alerts.single.connectorFinding,
            isA<ConnectorRuntimeFinding>(),
          );
          expect(
            HealthAlertIncidentStore(
              preferences,
            ).read(fixture.server.connectionIdentity),
            hasLength(1),
          );

          // The existing alert watcher refreshes the shared inventory while the
          // exact page remains mounted. No user refresh or route reopen occurs.
          final reads = fixture.rpcRequests.length;
          runtimeGate = Completer<void>();
          status = 'connected';
          await tester.pump(const Duration(seconds: 15));
          expect(fixture.rpcRequests.length, greaterThan(reads));
          expect(failed, findsOneWidget);
          expect(find.byType(StudioLoading), findsNothing);
          runtimeGate.complete();
          await tester.pumpAndSettle();
          expect(alerts.coordinator.alerts, isEmpty);
          expect(
            HealthAlertIncidentStore(
              preferences,
            ).read(fixture.server.connectionIdentity),
            isEmpty,
          );
          expect(
            detail
                ? find.textContaining('Cached runtime: Connected · 3 tools')
                : find.text('http · Cached: Connected'),
            findsOneWidget,
          );
          expect(failed, findsNothing);

          // Returning from the background must also refresh the same mounted
          // page, including when the server recovered while Wing was paused.
          runtimeGate = null;
          status = 'failed';
          await fixture.server.connectorInventory.refresh('work');
          await tester.pumpAndSettle();
          expect(failed, findsOneWidget);
          alerts.coordinator.setForeground(false);
          status = 'connected';
          runtimeGate = Completer<void>();
          final pausedReads = fixture.rpcRequests.length;
          await tester.pump(const Duration(seconds: 15));
          expect(fixture.rpcRequests.length, pausedReads);
          alerts.coordinator.setForeground(true);
          await tester.pump();
          expect(fixture.rpcRequests.length, greaterThan(pausedReads));
          expect(failed, findsOneWidget);
          runtimeGate.complete();
          await tester.pumpAndSettle();
          expect(failed, findsNothing);
          expect(
            detail
                ? find.textContaining('Cached runtime: Connected · 3 tools')
                : find.text('http · Cached: Connected'),
            findsOneWidget,
          );
          expect(alerts.coordinator.alerts, isEmpty);
          expect(
            HealthAlertIncidentStore(
              preferences,
            ).read(fixture.server.connectionIdentity),
            isEmpty,
          );
          if (detail) expect(find.text('Not tested'), findsOneWidget);
          expect(
            fixture.requests.every((request) => request.$1 == 'GET'),
            isTrue,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          alerts.dispose();
        }
      },
    );
  }

  for (final oldPlugin in <String?>[null, 'plugin-a']) {
    testWidgets('held runtime cannot cross owner $oldPlugin to plugin-b', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final fixture = AdministrationFixture();
      String? configurationPlugin = oldPlugin;
      String? runtimePlugin = oldPlugin;
      var status = 'configured';
      Completer<void>? gate;
      fixture.rpcOverride = (method, params) async {
        expectSync(method, 'mcp.servers.status');
        expectSync(params['profile'], 'work');
        final response = _status([
          _runtime('docs', status, plugin: runtimePlugin),
        ]);
        await gate?.future;
        return response;
      };
      fixture.override = (method, path, query, body) async {
        if (path == 'system/stats') return hostStatsPayload();
        if (path == 'status') return hostPressurePayload();
        if (path == 'mcp/servers') {
          return {
            'servers': [_member('docs', plugin: configurationPlugin)],
          };
        }
        throw StateError('Unexpected $method $path');
      };
      final alerts = HealthAlertsFixture(
        await SharedPreferences.getInstance(),
        repository: fixture.server,
      );
      final overview = AdministrationOverview(fixture.server.profile('work'));
      final connectors = ProfileConnectorsSession(
        fixture.server.profile('work'),
      );
      final health = alerts.owner.healthSession().health;
      health.selectProfile(overview);
      Future<void> refreshTogether() async {
        await Future.wait([
          overview.refresh(keys: {'connectors'}),
          connectors.refresh(),
        ]);
      }

      Iterable<HealthAlert> runtimeAlerts() => alerts.coordinator.alerts.where(
        (alert) => alert.connectorFinding is ConnectorRuntimeFinding,
      );
      await refreshTogether();
      expect(runtimeAlerts(), isEmpty);

      // Membership now belongs to a different owner while the old owner's
      // cached failure arrives late from the concurrently dispatched read.
      configurationPlugin = 'plugin-b';
      status = 'failed';
      gate = Completer<void>();
      final crossingFailure = refreshTogether();
      await tester.pump();
      expect(connectors.state.busy, isTrue);
      gate.complete();
      await crossingFailure;
      expect(
        connectors.state.runtime!.forConnector(
          connectors.state.connectors.single,
        ),
        isNull,
      );
      expect(overview.connectorRuntimeIssues, isEmpty);
      expect(runtimeAlerts(), isEmpty);
      expect(
        health.profileFindings
            .singleWhere((finding) => finding.title == 'Connector settings')
            .detail,
        isNot(contains('runtime connection failed')),
      );

      // Establish a real incident for the current owner, then receive the
      // previous owner's successful runtime. That cannot recover this owner.
      gate = null;
      runtimePlugin = configurationPlugin;
      await refreshTogether();
      expect(overview.connectorRuntimeIssues.keys, ['docs']);
      expect(runtimeAlerts(), hasLength(1));
      runtimePlugin = oldPlugin;
      status = 'connected';
      gate = Completer<void>();
      final crossingRecovery = refreshTogether();
      await tester.pump();
      expect(connectors.state.busy, isTrue);
      gate.complete();
      await crossingRecovery;
      expect(
        connectors.state.runtime!.forConnector(
          connectors.state.connectors.single,
        ),
        isNull,
      );
      expect(overview.connectorRuntimeIssues, isEmpty);
      expect(runtimeAlerts(), hasLength(1));
      expect(runtimeAlerts().single.lastKnown, isTrue);

      // A positively recovered observation for the actual current owner clears.
      gate = null;
      runtimePlugin = configurationPlugin;
      await refreshTogether();
      expect(runtimeAlerts(), isEmpty);
      connectors.dispose();
      overview.dispose();
      alerts.dispose();
      fixture.server.close();
    });
  }

  for (final hasProbeFailure in [false, true]) {
    testWidgets('runtime recovery preserves probe provenance $hasProbeFailure', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final fixture = AdministrationFixture();
      var state = 'failed',
          auth = true,
          unavailable = false,
          membershipUnavailable = false;
      fixture.rpcOverride = (method, params) async {
        expect(method, 'mcp.servers.status');
        if (unavailable) throw TimeoutException('runtime status');
        return _status([_runtime('docs', state, auth: auth)]);
      };
      fixture.override = (method, path, query, body) async {
        if (path == 'system/stats') return hostStatsPayload();
        if (path == 'status') return hostPressurePayload();
        if (path == 'mcp/servers') {
          if (membershipUnavailable) {
            throw StateError('configuration unavailable');
          }
          return {
            'servers': [_member('docs')],
          };
        }
        if (path == 'mcp/servers/docs/test') return {'ok': !hasProbeFailure};
        throw StateError('Unexpected $method $path');
      };
      final alerts = HealthAlertsFixture(
        await SharedPreferences.getInstance(),
        repository: fixture.server,
      );
      final overview = AdministrationOverview(fixture.server.profile('work'));
      final other = AdministrationOverview(fixture.server.profile('personal'));
      final health = alerts.owner.healthSession().health;
      health.selectProfile(overview);
      await overview.refresh(
        keys: {'connectors'},
        testConnectors: hasProbeFailure,
      );
      expect(
        alerts.coordinator.alerts.where(
          (alert) => alert.connectorFinding is ConnectorRuntimeFinding,
        ),
        hasLength(1),
      );
      if (hasProbeFailure) {
        expect(
          alerts.coordinator.alerts.where(
            (alert) => alert.connectorFinding is ConnectorTestFinding,
          ),
          hasLength(1),
        );
      }
      final originalCheck = overview.observations['connectors']!.checkedAt;
      membershipUnavailable = true;
      await expectLater(
        fixture.server.connectorInventory.refresh('work'),
        throwsA(isA<StateError>()),
      );
      expect(
        alerts.coordinator.alerts
            .where((alert) => alert.connectorFinding is ConnectorRuntimeFinding)
            .single
            .lastKnown,
        isTrue,
      );
      membershipUnavailable = false;
      state = 'configured';
      auth = false;
      await fixture.server.connectorInventory.refresh('work');
      expect(
        alerts.coordinator.alerts
            .where((alert) => alert.connectorFinding is ConnectorRuntimeFinding)
            .single
            .lastKnown,
        isTrue,
      );
      state = 'failed';
      auth = true;
      await fixture.server.connectorInventory.refresh('work');
      expect(
        alerts.coordinator.alerts
            .where((alert) => alert.connectorFinding is ConnectorRuntimeFinding)
            .single
            .lastKnown,
        isFalse,
      );
      unavailable = true;
      await fixture.server.connectorInventory.refresh('work');
      expect(
        alerts.coordinator.alerts
            .where((alert) => alert.connectorFinding is ConnectorRuntimeFinding)
            .single
            .lastKnown,
        isTrue,
      );
      unavailable = false;
      state = 'connected';
      auth = false;
      // A different selected profile must not prevent exact old-profile recovery.
      health.selectProfile(other);
      await fixture.server.connectorInventory.refresh('work');
      expect(
        alerts.coordinator.alerts.where(
          (alert) => alert.connectorFinding is ConnectorRuntimeFinding,
        ),
        isEmpty,
      );
      expect(
        alerts.coordinator.alerts.where(
          (alert) => alert.connectorFinding is ConnectorTestFinding,
        ),
        hasLength(hasProbeFailure ? 1 : 0),
      );
      if (hasProbeFailure) {
        await overview.refresh(keys: {'connectors'});
        expect(overview.connectorChecks['docs'], isFalse);
        expect(overview.observations['connectors']!.checkedAt, originalCheck);
      }
      alerts.dispose();
      overview.dispose();
      other.dispose();
      fixture.server.close();
    });
  }

  for (final dark in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('cached connector UI retains test provenance $dark $scale', (
        tester,
      ) async {
        final width = scale == 2 ? 320.0 : 390.0;
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = AdministrationFixture();
        var gate = Completer<void>();
        var unavailable = false;
        var runtimeStatus = 'failed', needsAuth = true;
        fixture.override = (method, path, query, body) async {
          if (path == 'mcp/servers') {
            return {
              'servers': [_member('docs')],
            };
          }
          throw StateError('Unexpected $method $path');
        };
        fixture.rpcOverride = (method, params) async {
          expect(method, 'mcp.servers.status');
          await gate.future;
          if (unavailable) throw TimeoutException('cached status unavailable');
          return _status([_runtime('docs', runtimeStatus, auth: needsAuth)]);
        };
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(key: formFamilyCapture, child: child!),
            ),
            home: AdminConnectorsPage(
              createSession: () =>
                  ProfileConnectorsSession(fixture.server.profile('work')),
              pushSetup: (_, _) async => throw StateError('Unexpected setup'),
              pushDetail: (context, name, createRoute) =>
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => AdminConnectorDetail(
                        createRoute: () => createRoute(name),
                      ),
                    ),
                  ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(StudioLoading), findsWidgets);
        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('http · Cached: Sign in again'), findsOneWidget);
        expect(
          MediaQuery.sizeOf(tester.element(find.byType(ListView))).width,
          width,
        );
        await captureFormFamily(tester, 'connector-cached-list-$dark-$scale');
        gate = Completer<void>();
        await tester.tap(find.byTooltip('Refresh connectors'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(StudioLoading), findsWidgets);
        expect(find.text('http · Cached: Sign in again'), findsOneWidget);
        await captureFormFamily(
          tester,
          'connector-cached-pending-$dark-$scale',
        );
        unavailable = true;
        gate.complete();
        await tester.pumpAndSettle();
        expect(
          find.text('Cached connector status is unavailable.'),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.text('http · Cached: Sign in again'),
          150,
        );
        await dragViewportToControl(
          tester,
          find.byType(Scrollable),
          find.text('http · Cached: Sign in again'),
        );
        expect(
          find.text('http · Cached: Sign in again').hitTestable(),
          findsOneWidget,
        );
        await captureFormFamily(tester, 'connector-cached-failed-$dark-$scale');
        unavailable = false;
        gate = Completer<void>();
        await tester.scrollUntilVisible(
          find.byTooltip('Refresh connectors'),
          -150,
        );
        await dragViewportToControl(
          tester,
          find.byType(Scrollable),
          find.byTooltip('Refresh connectors'),
        );
        await tester.tap(find.byTooltip('Refresh connectors'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(StudioLoading), findsWidgets);
        gate.complete();
        await tester.pumpAndSettle();
        expect(
          find.text('Cached connector status is unavailable.'),
          findsNothing,
        );
        await captureFormFamily(
          tester,
          'connector-cached-recovered-$dark-$scale',
        );
        await tester.scrollUntilVisible(find.text('docs'), -150);
        await dragViewportToControl(
          tester,
          find.byType(Scrollable),
          find.text('docs'),
        );
        await tester.tap(find.text('docs'));
        await tester.pumpAndSettle();
        expect(find.text('Not tested'), findsOneWidget);
        expect(
          find.textContaining('Cached runtime: Sign in again'),
          findsOneWidget,
        );
        expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
        expect(
          find.widgetWithText(OutlinedButton, 'Test connection'),
          findsOneWidget,
        );
        await captureFormFamily(tester, 'connector-cached-detail-$dark-$scale');
        runtimeStatus = 'connected';
        needsAuth = false;
        await fixture.server.connectorInventory.refresh('work');
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Cached runtime: Connected · 3 tools'),
          findsOneWidget,
        );
        expect(find.text('Not tested'), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, 'Test connection'),
          findsOneWidget,
        );
        expect(find.widgetWithText(OutlinedButton, 'Sign in'), findsOneWidget);
        await captureFormFamily(
          tester,
          'connector-cached-live-recovery-$dark-$scale',
        );
        unavailable = true;
        await fixture.server.connectorInventory.refresh('work');
        await tester.pumpAndSettle();
        expect(
          find.text('Cached connector status is unavailable.'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Cached runtime: Connected · 3 tools'),
          findsOneWidget,
        );
        await captureFormFamily(
          tester,
          'connector-cached-live-unavailable-$dark-$scale',
        );
        unavailable = false;
        runtimeStatus = 'failed';
        needsAuth = true;
        await fixture.server.connectorInventory.refresh('work');
        await tester.pumpAndSettle();
        expect(
          find.text('Cached connector status is unavailable.'),
          findsNothing,
        );
        expect(
          find.textContaining('Cached runtime: Sign in again'),
          findsOneWidget,
        );
        await captureFormFamily(
          tester,
          'connector-cached-live-failure-$dark-$scale',
        );
        expect(fixture.requests.every((row) => row.$1 == 'GET'), isTrue);
        expect(
          fixture.rpcRequests.every((row) => row.$2 == 'mcp.servers.status'),
          isTrue,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  for (final dark in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'passing Test connection refreshes Hermes runtime cache and clears alert ($dark, $scale)',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final width = scale == 2 ? 320.0 : 390.0;
          tester.view.physicalSize = Size(width, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final fixture = AdministrationFixture('Claw');
          final preferences = await SharedPreferences.getInstance();
          var runtimeStatus = 'failed';
          var needsAuth = true;
          var reloadCount = 0;
          Completer<Map<String, dynamic>>? probeGate;
          Completer<void>? reloadGate;
          fixture.override = (method, path, query, body) async {
            if (path == 'system/stats') return hostStatsPayload();
            if (path == 'status') return hostPressurePayload();
            if (path == 'profiles') {
              return {
                'profiles': [
                  {'name': 'client-work'},
                ],
              };
            }
            if (path == 'profiles/active') return {'current': 'client-work'};
            if (path == 'mcp/servers') {
              return {
                'servers': [_member('aspire')],
              };
            }
            if (path == 'mcp/servers/aspire/test') {
              if (probeGate case final gate?) return gate.future;
              return {
                'ok': true,
                'tools': [
                  {'name': 'list_accounts', 'description': 'List accounts'},
                ],
              };
            }
            throw StateError('Unexpected $method $path');
          };
          fixture.rpcOverride = (method, params) async {
            expectSync(params['profile'], 'client-work');
            if (method == 'reload.mcp') {
              expectSync(params['confirm'], isTrue);
              reloadCount++;
              if (reloadGate case final gate?) await gate.future;
              runtimeStatus = 'connected';
              needsAuth = false;
              return {'status': 'reloaded'};
            }
            expectSync(method, 'mcp.servers.status');
            return _status([
              _runtime('aspire', runtimeStatus, auth: needsAuth),
            ]);
          };
          final alerts = HealthAlertsFixture(
            preferences,
            repository: fixture.server,
          );
          final connections = AppConnectionsSession(
            fixture.server.profile('client-work'),
          );

          try {
            await tester.pumpWidget(
              HealthAlertsScope(
                alerts: alerts.coordinator,
                openAlert: (_) async {},
                child: MaterialApp(
                  theme: wingTheme(dark ? Brightness.dark : Brightness.light),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                  home: AdminConnectorsPage(
                    createSession: () => ProfileConnectorsSession(
                      fixture.server.profile('client-work'),
                    ),
                    pushSetup: (_, _) async =>
                        throw StateError('Unexpected setup'),
                    pushDetail: (context, name, createRoute) =>
                        Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => AdminConnectorDetail(
                              createRoute: () => createRoute(name),
                            ),
                          ),
                        ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('http · Cached: Sign in again'), findsOneWidget);
            expect(
              find.byKey(const ValueKey('health-alert-bell')),
              findsOneWidget,
            );
            expect(alerts.coordinator.alerts, hasLength(1));

            await tester.tap(find.text('aspire'));
            await tester.pumpAndSettle();
            expect(
              find.textContaining('Cached runtime: Sign in again'),
              findsOneWidget,
            );
            expect(find.text('Not tested'), findsOneWidget);
            expect(
              find.byKey(const ValueKey('health-alert-bell')),
              findsOneWidget,
            );

            probeGate = Completer<Map<String, dynamic>>();
            reloadGate = Completer<void>();
            await tester.scrollUntilVisible(find.text('Test connection'), 200);
            await dragViewportToControl(
              tester,
              find.byType(Scrollable),
              find.text('Test connection'),
            );
            await tester.tap(find.text('Test connection'));
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('Test'));
            await tester.pump();
            expect(find.bySemanticsLabel('Testing connection'), findsOneWidget);
            expect(
              tester
                  .widget<OutlinedButton>(
                    find.widgetWithText(OutlinedButton, 'Test connection'),
                  )
                  .onPressed,
              isNull,
            );
            expect(
              tester
                  .widget<FilledButton>(
                    find.widgetWithText(FilledButton, 'Sign in'),
                  )
                  .onPressed,
              isNull,
            );

            probeGate.complete({
              'ok': true,
              'tools': [
                {'name': 'list_accounts', 'description': 'List accounts'},
              ],
            });
            probeGate = null;
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            // Immediate visible progress while Hermes reconciles cached runtime.
            expect(find.text('Connected'), findsOneWidget);
            expect(
              find.descendant(
                of: find.byType(AppBar),
                matching: find.byType(StudioLoading),
              ),
              findsOneWidget,
            );
            expect(
              tester.widget<StudioLoading>(find.byType(StudioLoading)).label,
              'Reconnecting MCP tools',
            );
            expect(reloadCount, 1);

            reloadGate.complete();
            reloadGate = null;
            await tester.pumpAndSettle();
            expect(find.byType(StudioLoading), findsNothing);
            expect(find.text('Connected'), findsOneWidget);
            expect(
              find.textContaining('Cached runtime: Connected · 3 tools'),
              findsOneWidget,
            );
            expect(
              find.textContaining('Cached runtime: Sign in again'),
              findsNothing,
            );
            expect(alerts.coordinator.alerts, isEmpty);
            expect(
              HealthAlertIncidentStore(
                preferences,
              ).read(fixture.server.connectionIdentity),
              isEmpty,
            );
            expect(
              find.byKey(const ValueKey('health-alert-bell')),
              findsNothing,
            );

            // Testing again once Hermes reports Connected does not trigger reload.mcp.
            await tester.scrollUntilVisible(find.text('Test connection'), 200);
            await tester.tap(find.text('Test connection'));
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('Test'));
            await tester.pumpAndSettle();
            expect(reloadCount, 1);

            // Returning to the connectors list reflects the refreshed runtime.
            await tester.pageBack();
            await tester.pumpAndSettle();
            expect(find.text('http · Cached: Connected'), findsOneWidget);
            expect(find.text('http · Cached: Sign in again'), findsNothing);
            await connections.refresh();
            expect(
              connections.state.items.single.statusTone,
              AppConnectionStatusTone.ready,
            );
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            connections.dispose();
            alerts.dispose();
            fixture.server.close();
          }
        },
      );
    }
  }

  testWidgets(
    'approved OAuth sign-in triggers Hermes runtime cache refresh and clears alert',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final fixture = AdministrationFixture('Claw');
      final preferences = await SharedPreferences.getInstance();
      var runtimeStatus = 'failed';
      var needsAuth = true;
      var reloadCount = 0;
      Completer<void>? reloadGate;
      fixture.configs['client-work'] = {
        'mcp_servers': {
          'aspire': {
            'url': 'https://mcp.aspire.test',
            'auth': 'oauth',
            'oauth': {'redirect_uri': 'https://callback.aspire.test/oauth'},
          },
        },
      };
      fixture.override = (method, path, query, body) async {
        if (path == 'system/stats') return hostStatsPayload();
        if (path == 'status') return hostPressurePayload();
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'client-work'},
            ],
          };
        }
        if (path == 'profiles/active') return {'current': 'client-work'};
        if (path == 'config') return fixture.configs['client-work']!;
        if (path == 'mcp/servers') {
          return {
            'servers': [_member('aspire')],
          };
        }
        throw StateError('Unexpected $method $path');
      };
      var pollStatus = 'pending';
      fixture.rpcOverride = (method, params) async {
        expectSync(params['profile'], 'client-work');
        if (method == 'mcp.servers.status') {
          return _status([_runtime('aspire', runtimeStatus, auth: needsAuth)]);
        }
        if (method == 'mcp.servers.oauth.start') {
          return {
            'ok': true,
            'session_id': 'oauth-1',
            'flow': 'pkce',
            'auth_url':
                'https://auth.aspire.test/authorize?state=s1&redirect_uri=https%3A%2F%2Fcallback.aspire.test%2Foauth',
          };
        }
        if (method == 'mcp.servers.oauth.callback') {
          pollStatus = 'approved';
          return {'ok': true};
        }
        if (method == 'mcp.servers.oauth.poll') {
          return {'ok': true, 'status': pollStatus};
        }
        if (method == 'mcp.servers.oauth.cancel') {
          return {'ok': true, 'status': 'cancelled'};
        }
        if (method == 'reload.mcp') {
          expectSync(params['confirm'], isTrue);
          reloadCount++;
          if (reloadGate case final gate?) await gate.future;
          runtimeStatus = 'connected';
          needsAuth = false;
          return {'status': 'reloaded'};
        }
        throw StateError('Unexpected RPC $method $params');
      };
      final alerts = HealthAlertsFixture(
        preferences,
        repository: fixture.server,
      );

      try {
        await tester.pumpWidget(
          HealthAlertsScope(
            alerts: alerts.coordinator,
            openAlert: (_) async {},
            child: MaterialApp(
              theme: wingTheme(Brightness.dark),
              home: AdminConnectorDetail(
                createRoute: () => ProfileConnectorsSession.openStandaloneDetail(
                  fixture.server.profile('client-work'),
                  'aspire',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Cached runtime: Sign in again'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('health-alert-bell')), findsOneWidget);

        // Cancelling sign-in does not trigger reload.mcp.
        await tester.tap(find.text('Sign in'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(reloadCount, 0);
        expect(find.byKey(const ValueKey('health-alert-bell')), findsOneWidget);

        // Completing sign-in triggers reload.mcp on return and clears the alert.
        reloadGate = Completer<void>();
        await tester.tap(find.text('Sign in'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Start sign-in'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          'https://callback.aspire.test/oauth?code=c1&state=s1',
        );
        await tester.tap(find.text('Complete sign-in'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Check status'));
        await tester.pumpAndSettle();
        expect(find.text('Signed in'), findsOneWidget);
        expect(
          find.textContaining('Close to reconnect MCP tools'),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Close'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(reloadCount, 1);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(StudioLoading),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<StudioLoading>(find.byType(StudioLoading)).label,
          'Reconnecting MCP tools',
        );

        reloadGate.complete();
        reloadGate = null;
        await tester.pumpAndSettle();
        expect(find.byType(StudioLoading), findsNothing);
        expect(
          find.textContaining('Cached runtime: Connected · 3 tools'),
          findsOneWidget,
        );
        expect(alerts.coordinator.alerts, isEmpty);
        expect(find.byKey(const ValueKey('health-alert-bell')), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        alerts.dispose();
        fixture.server.close();
      }
    },
  );

  testWidgets(
    'runtime cache refresh stays truthful on persistent failure, partial reload failure and reconnect',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final fixture = AdministrationFixture('Claw');
      final preferences = await SharedPreferences.getInstance();
      var aspireStatus = 'failed';
      var aspireAuth = true;
      var otherStatus = 'failed';
      var failReload = false;
      var failReadback = false;
      var failReadbackAfterReload = false;
      Object reloadError = JsonRpcError(
        'reload.mcp',
        'did not connect: other',
        code: 5015,
      );
      fixture.override = (method, path, query, body) async {
        if (path == 'system/stats') return hostStatsPayload();
        if (path == 'status') return hostPressurePayload();
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'client-work'},
            ],
          };
        }
        if (path == 'profiles/active') return {'current': 'client-work'};
        if (path == 'mcp/servers') {
          if (failReadback) throw StateError('Offline');
          return {
            'servers': [_member('aspire'), _member('other')],
          };
        }
        if (path == 'mcp/servers/aspire/test') {
          return {'ok': true, 'tools': <Object>[]};
        }
        throw StateError('Unexpected $method $path');
      };
      fixture.rpcOverride = (method, params) async {
        expectSync(params['profile'], 'client-work');
        if (method == 'reload.mcp') {
          if (failReadbackAfterReload) {
            failReadbackAfterReload = false;
            failReadback = true;
          }
          if (failReload) throw reloadError;
          return {'status': 'reloaded'};
        }
        expectSync(method, 'mcp.servers.status');
        return _status([
          _runtime('aspire', aspireStatus, auth: aspireAuth),
          _runtime('other', otherStatus),
        ]);
      };
      final alerts = HealthAlertsFixture(
        preferences,
        repository: fixture.server,
      );

      final session = ProfileConnectorsSession(
        fixture.server.profile('client-work'),
      );
      try {
        await session.refresh();
        expect(
          alerts.coordinator.alerts
              .map((alert) => alert.connectorFinding?.target.name)
              .toSet(),
          {'aspire', 'other'},
        );

        // 1. If Hermes still reports failed after reload.mcp, neither the detail
        // nor the Health alert hides the truthful runtime error.
        final route = session.openDetail('aspire', signInOnOpen: false);
        addTearDown(route.dispose);
        await session.test(route, () async => true);
        expect(session.state.probe?.connected, isTrue);
        expect(
          session.state.runtime
              ?.forConnector(session.connector(route))
              ?.needsAuth,
          isTrue,
        );
        expect(
          alerts.coordinator.alerts
              .map((alert) => alert.connectorFinding?.target.name)
              .toSet(),
          {'aspire', 'other'},
        );

        // 2. If reload.mcp fails and aspire did not recover, surface the reload
        // error while keeping the passing probe result.
        failReload = true;
        reloadError = TimeoutException('reload timeout');
        await session.test(route, () async => true);
        expect(session.state.probe?.connected, isTrue);
        expect(session.state.error, contains('timed out'));

        // 3. If reload.mcp throws mcp_servers_unavailable because another
        // connector failed while aspire itself reconnected, refresh still clears
        // aspire's alert without showing a spurious error on aspire.
        reloadError = JsonRpcError(
          'reload.mcp',
          'did not connect: other',
          code: 5015,
        );
        aspireStatus = 'connected';
        aspireAuth = false;
        await session.test(route, () async => true);
        expect(session.state.probe?.connected, isTrue);
        expect(session.state.error, isNull);
        expect(
          session.state.runtime?.forConnector(session.connector(route))?.status,
          ConnectorRuntimeStatus.connected,
        );
        expect(
          alerts.coordinator.alerts
              .map((alert) => alert.connectorFinding?.target.name)
              .toSet(),
          {'other'},
        );

        // 4. Readback failure after a passing probe + reload preserves Connected.
        aspireStatus = 'failed';
        await fixture.server.connectorInventory.refresh('client-work');
        failReload = false;
        failReadbackAfterReload = true;
        await session.test(route, () async => true);
        expect(session.state.probe?.connected, isTrue);
        expect(
          session.state.error,
          'Connected. The current connector status is unavailable; refresh to check it.',
        );

        // 5. Explicit Reconnect MCP tools targets client-work and refreshes
        // cached runtime so recovered connectors clear their Health alerts.
        failReadback = false;
        await session.refresh();
        aspireStatus = 'connected';
        otherStatus = 'connected';
        await session.reconnect(() async => true);
        expect(session.state.error, isNull);
        expect(session.state.notice, 'MCP tools reconnected.');
        expect(alerts.coordinator.alerts, isEmpty);
      } finally {
        session.dispose();
        alerts.dispose();
        fixture.server.close();
      }
    },
  );
}
