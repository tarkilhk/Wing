import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_plugins.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/screens/administration/admin_plugins_page.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_plugins_session.dart';
import 'package:wing/core/services/ws_client.dart';
import 'helpers/journey_controls.dart';
import 'support/administration_fixture.dart';
import 'support/form_family_capture.dart';
import 'support/pull_refresh_helper.dart';

class _PluginsFixture {
  final http = AdministrationFixture();
  final calls = <Map<String, dynamic>>[];
  final row = <String, dynamic>{
    'key': 'tools/review',
    'name': 'Review',
    'source': 'user',
    'description': 'Review tools',
    'status': 'disabled',
    'version': '1.0.0',
  };
  bool loseReadback = false, unknownReceipt = false, invalid = false;
  Completer<void>? connected, release, updating, readback;
  Map<String, dynamic> outcome = {
    'results': [
      {'name': 'review', 'status': 'updated', 'detail': ''},
      {'name': 'wider', 'status': 'needs_review', 'detail': 'Adds tools'},
      {'name': 'broken', 'status': 'failed', 'detail': 'Update check failed'},
      {'name': 'raced', 'status': 'current', 'detail': ''},
    ],
    'skipped': [
      {'name': 'held', 'reason': 'Held with --ref'},
    ],
    'current': 2,
  };
  late final AdministrationRepository server = AdministrationRepository(
    connectionId: http.id,
    connectionIdentity: '${http.id}-endpoint',
    connectionLabel: http.id,
    request: http.send,
    settingsWrite: (_, _, _, _) async =>
        throw StateError('Unexpected config write'),
    ownedMutation: (_, _, _, _, _, _) async =>
        throw StateError('Unexpected HTTP write'),
    gateway: (_) => gateway,
  );
  late final ProfileGateway gateway = ProfileGateway(
    scope: WorkspaceScope(connectionId: http.id, profileName: 'work'),
    get: (_, _) async => throw StateError('Unexpected gateway HTTP read'),
    discover: () => server.discover(),
    connect: () async {
      if (release != null && !connected!.isCompleted) {
        connected!.complete();
        await release!.future;
      }
    },
    rpc: (method, params) async {
      expect(method, 'plugins.manage');
      calls.add({...params});
      if (params['action'] == 'list') {
        if (loseReadback &&
            calls.any(
              (call) => {'toggle', 'update_all'}.contains(call['action']),
            )) {
          throw StateError('Readback unavailable');
        }
        if (readback != null &&
            calls.any((call) => call['action'] == 'update_all')) {
          await readback!.future;
        }
        return {
          'plugins': [
            invalid ? {...row, 'status': 7} : row,
          ],
        };
      }
      if (params['action'] == 'update_all') {
        expect(params, {'profile': 'work', 'action': 'update_all'});
        await updating?.future;
        return outcome;
      }
      if (params['action'] == 'auto_update') {
        return {'auto_apply': false, 'check_hours': 24};
      }
      expect(params, {
        'profile': 'work',
        'action': 'toggle',
        'key': 'tools/review',
        'enable': true,
      });
      row['status'] = 'enabled';
      if (unknownReceipt) {
        return {'name': 'tools/review'};
      }
      return {
        'ok': true,
        'name': 'tools/review',
        'unchanged': false,
        'restart_required': false,
        'gateway_reloaded': true,
        'plugin': row,
      };
    },
  );
}

void main() {
  setUpAll(loadFormFamilyFonts);
  test(
    'immutable captured inventory and ACK survive unavailable readback without replay',
    () async {
      final fixture = _PluginsFixture();
      final session = ProfilePluginsSession(fixture.server.profile('work'));
      addTearDown(session.dispose);
      await session.refresh();
      final original = session.state;
      expect(() => original.rows.clear(), throwsUnsupportedError);
      fixture.row['description'] = 'Changed outside the snapshot';
      expect(original.rows.single.description, 'Review tools');
      fixture.loseReadback = true;
      await session.toggle(original.rows.single, true);
      expect(fixture.row['status'], 'enabled');
      expect(session.state.acknowledgement!.key, 'tools/review');
      expect(session.state.acknowledgement!.enabled, isTrue);
      expect(session.state.error, contains('saved'));
      expect(session.state.verified, isFalse);
      final count = fixture.calls.length;
      await session.toggle(session.state.rows.single, true);
      expect(fixture.calls, hasLength(count));
      fixture.loseReadback = false;
      await session.refresh();
      expect(session.state.rows.single.enabled, isTrue);
      expect(session.state.error, isNull);
      expect(original.rows.single.enabled, isFalse);
      expect(
        fixture.calls.where((call) => call['action'] == 'toggle'),
        hasLength(1),
      );
      expect(fixture.calls.every((call) => call['profile'] == 'work'), isTrue);
    },
  );

  test(
    'malformed observation and an unknown dispatched result require a fresh read',
    () async {
      final fixture = _PluginsFixture()..invalid = true;
      final session = ProfilePluginsSession(fixture.server.profile('work'));
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.state.verified, isFalse);
      expect(session.state.rows, isEmpty);
      expect(session.state.error, contains('invalid response'));
      fixture.invalid = false;
      await session.refresh();
      fixture.unknownReceipt = true;
      await session.toggle(session.state.rows.single, true);
      expect(fixture.row['status'], 'enabled');
      expect(session.state.acknowledgement, isNull);
      expect(session.state.error, contains('could not be confirmed'));
      expect(session.state.canToggle, isFalse);
      await session.toggle(session.state.rows.single, true);
      expect(
        fixture.calls.where((call) => call['action'] == 'toggle'),
        hasLength(1),
      );
      await session.refresh();
      expect(session.state.verified, isTrue);
      expect(session.state.rows.single.enabled, isTrue);
      expect(session.state.acknowledgement, isNull);
    },
  );

  test(
    'retirement during connection admission prevents physical plugin mutation',
    () async {
      final fixture = _PluginsFixture();
      final session = ProfilePluginsSession(fixture.server.profile('work'));
      await session.refresh();
      fixture.connected = Completer<void>();
      fixture.release = Completer<void>();
      final pending = session.toggle(session.state.rows.single, true);
      await fixture.connected!.future;
      final published = session.state;
      session.dispose();
      fixture.server.close();
      fixture.release!.complete();
      await pending;
      expect(
        fixture.calls.where((call) => call['action'] == 'toggle'),
        isEmpty,
      );
      expect(fixture.row['status'], 'disabled');
      expect(identical(session.state, published), isTrue);
    },
  );

  testWidgets(
    'plugin route mounts, toggles and refreshes its captured profile',
    (tester) async {
      final fixture = _PluginsFixture();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => AdminPluginsPage(
                      createSession: () =>
                          ProfilePluginsSession(fixture.server.profile('work')),
                    ),
                  ),
                ),
                child: const Text('Open plugins'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open plugins'));
      await tester.pumpAndSettle();
      expect(find.text('Review'), findsOneWidget);
      final pluginSwitch = find.descendant(
        of: find.byKey(const ValueKey('plugin-row-tools/review')),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(pluginSwitch).value, isFalse);
      await tester.tap(pluginSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(pluginSwitch).value, isTrue);
      await pullToRefresh(tester, settle: true);
      expect(
        fixture.calls.where((call) => call['action'] == 'toggle'),
        hasLength(1),
      );
      expect(fixture.calls.every((call) => call['profile'] == 'work'), isTrue);
      expect(
        fixture.http.requests.where((request) => request.$1 != 'GET'),
        isEmpty,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      final before = fixture.calls.length;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(fixture.calls, hasLength(before));
      expect(tester.takeException(), isNull);
      fixture.server.close();
    },
  );

  test(
    'maintenance keeps mixed receipts through failed readback without replay',
    () async {
      final fixture = _PluginsFixture()..loseReadback = true;
      final session = ProfilePluginsSession(fixture.server.profile('work'));
      addTearDown(session.dispose);
      await session.refresh();
      await session.updateInstalled();
      final result = session.state.maintenance!;
      expect(result.updated, 1);
      expect(result.alreadyCurrent, 3);
      expect(result.needsReview, isTrue);
      expect(result.skipped.single.reason, 'Held with --ref');
      expect(result.results.map((row) => row.status), [
        PluginUpdateStatus.updated,
        PluginUpdateStatus.needsReview,
        PluginUpdateStatus.failed,
        PluginUpdateStatus.current,
      ]);
      expect(() => result.results.clear(), throwsUnsupportedError);
      expect(session.state.error, startsWith('Update results received'));
      expect(session.state.canUpdate, isFalse);
      await session.updateInstalled();
      expect(
        fixture.calls.where((row) => row['action'] == 'update_all'),
        hasLength(1),
      );
      fixture.loseReadback = false;
      await session.refresh();
      expect(session.state.canUpdate, isTrue);
      expect(identical(session.state.maintenance, result), isTrue);
      expect(
        fixture.calls.where((row) => row['action'] == 'update_all'),
        hasLength(1),
      );
    },
  );

  test(
    'unknown maintenance receipt blocks repeated mutation until refresh',
    () async {
      final fixture = _PluginsFixture()..outcome = {'ok': true};
      final session = ProfilePluginsSession(fixture.server.profile('work'));
      addTearDown(session.dispose);
      await session.refresh();
      await session.updateInstalled();
      expect(session.state.maintenance, isNull);
      expect(session.state.error, contains('could not be confirmed'));
      await session.updateInstalled();
      expect(
        fixture.calls.where((row) => row['action'] == 'update_all'),
        hasLength(1),
      );
    },
  );

  test(
    'retired maintenance cannot dispatch after connection admission',
    () async {
      final fixture = _PluginsFixture();
      final session = ProfilePluginsSession(fixture.server.profile('work'));
      await session.refresh();
      fixture.connected = Completer<void>();
      fixture.release = Completer<void>();
      final pending = session.updateInstalled();
      await fixture.connected!.future;
      session.dispose();
      fixture.release!.complete();
      await pending;
      expect(
        fixture.calls.where((row) => row['action'] == 'update_all'),
        isEmpty,
      );
    },
  );

  test(
    'plugin metadata remains supplied and malformed batch identities fail',
    () async {
      final fixture = _PluginsFixture();
      fixture.row.addAll({
        'installed_sha': 'old',
        'catalog_sha': 'new',
        'catalog_version': '2.0.0',
        'update_available': true,
        'pinned_sha': 'held',
      });
      final session = ProfilePluginsSession(fixture.server.profile('work'));
      addTearDown(session.dispose);
      await session.refresh();
      final row = session.state.rows.single;
      expect(row.version, '1.0.0');
      expect(row.catalogVersion, '2.0.0');
      expect(row.installedSha, 'old');
      expect(row.updateAvailable, isTrue);
      expect(row.pinnedSha, 'held');
      expect(
        () => PluginMaintenanceResult.decode({
          'results': [
            {'name': 'same', 'status': 'updated', 'detail': ''},
          ],
          'skipped': [
            {'name': 'same', 'reason': 'held'},
          ],
          'current': 0,
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'displayUpdateTarget shortens full Git SHAs while preserving SemVer labels',
    () {
      const fullSha = '055c8653c7d32c616518101732e3349be3b41a95';
      expect(ProfilePlugin.formatUpdateTarget(fullSha), '055c8653');
      expect(ProfilePlugin.formatUpdateTarget('2.6.0'), '2.6.0');
      expect(ProfilePlugin.formatUpdateTarget('v2.6.0'), 'v2.6.0');
      expect(ProfilePlugin.formatUpdateTarget('   '), isNull);

      ProfilePlugin buildPlugin({
        String? catalogVersion,
        String? updateTarget,
        String? catalogSha,
      }) => ProfilePlugin(
        key: 'example-agent-skills',
        name: 'example-agent-skills',
        source: 'git',
        description: 'Shared skills',
        status: ProfilePluginStatus.enabled,
        version: '2.5.1',
        installedSha: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        catalogVersion: catalogVersion,
        catalogSha: catalogSha,
        updateAvailable: true,
        updateTarget: updateTarget,
        pinnedSha: null,
      );

      expect(
        buildPlugin(updateTarget: fullSha).displayUpdateTarget,
        '055c8653',
      );
      expect(
        buildPlugin(
          catalogVersion: '2.6.0',
          updateTarget: fullSha,
        ).displayUpdateTarget,
        '2.6.0',
      );
      expect(
        buildPlugin(catalogSha: fullSha).displayUpdateTarget,
        '055c8653',
      );
    },
  );

  testWidgets('full 40-char SHA update_target renders shortened in list and detail', (
    tester,
  ) async {
    const fullSha = '055c8653c7d32c616518101732e3349be3b41a95';
    final fixture = _PluginsFixture();
    fixture.row.addAll({
      'name': 'example-agent-skills',
      'key': 'example-agent-skills',
      'version': '2.5.1',
      'update_available': true,
      'update_target': fullSha,
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: AdminPluginsPage(
          createSession: () =>
              ProfilePluginsSession(fixture.server.profile('work')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Update 055c8653'), findsOneWidget);
    expect(find.text('Update $fullSha'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('plugin-row-example-agent-skills')));
    await tester.pumpAndSettle();

    expect(find.text('Update available (055c8653)'), findsOneWidget);
    expect(find.text('Update available ($fullSha)'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final dark in [false, true]) {
    for (final scale in const [1.0]) {
      testWidgets('maintenance pending and results $dark $scale', (
        tester,
      ) async {
        final width = scale == 2 ? 320.0 : 390.0;
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = _PluginsFixture()
          ..updating = Completer<void>()
          ..readback = Completer<void>();
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(key: formFamilyCapture, child: child!),
            ),
            home: AdminPluginsPage(
              createSession: () =>
                  ProfilePluginsSession(fixture.server.profile('work')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          MediaQuery.sizeOf(tester.element(find.byType(ListView))).width,
          width,
        );
        await tester.tap(find.byTooltip('Update installed plugins'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(StudioLoading), findsWidgets);
        await captureFormFamily(
          tester,
          'plugins-maintenance-pending-$dark-$scale',
        );
        expect(
          tester
              .widget<IconButton>(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is IconButton &&
                      widget.tooltip == 'Update installed plugins',
                ),
              )
              .onPressed,
          isNull,
        );
        fixture.updating!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(StudioLoading), findsWidgets);
        fixture.readback!.complete();
        await tester.pumpAndSettle();
        expect(find.text('1 updated · 3 already current'), findsOneWidget);
        await captureFormFamily(
          tester,
          'plugins-maintenance-results-$dark-$scale',
        );
        final listScrollable = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        await dragViewportToControl(
          tester,
          listScrollable,
          find.text('Skipped · Held with --ref'),
        );
        expect(
          find.text('Skipped · Held with --ref').hitTestable(),
          findsOneWidget,
        );
        await captureFormFamily(
          tester,
          'plugins-maintenance-skipped-$dark-$scale',
        );
        await tester.scrollUntilVisible(
          find.byTooltip('Update installed plugins'),
          -300,
          scrollable: listScrollable,
        );
        await dragViewportToControl(
          tester,
          listScrollable,
          find.byTooltip('Update installed plugins'),
        );
        fixture.updating = Completer<void>();
        fixture.readback = null;
        fixture.loseReadback = true;
        await tester.tap(find.byTooltip('Update installed plugins'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(StudioLoading), findsWidgets);
        fixture.updating!.complete();
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Update results received. Current inventory is unavailable; refresh to check it.',
          ),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.text('1 updated · 3 already current'),
          150,
          scrollable: listScrollable,
        );
        await dragViewportToControl(
          tester,
          listScrollable,
          find.text('1 updated · 3 already current'),
        );
        expect(
          find.text('1 updated · 3 already current').hitTestable(),
          findsOneWidget,
        );
        await captureFormFamily(
          tester,
          'plugins-maintenance-failed-$dark-$scale',
        );
        fixture.loseReadback = false;
        fixture.readback = Completer<void>();
        await pullToRefresh(tester, target: listScrollable);
        expect(find.byType(StudioLoading), findsWidgets);
        fixture.readback!.complete();
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Update results received. Current inventory is unavailable; refresh to check it.',
          ),
          findsNothing,
        );
        expect(
          fixture.calls.where((call) => call['action'] == 'update_all'),
          hasLength(2),
        );
        await captureFormFamily(
          tester,
          'plugins-maintenance-recovered-$dark-$scale',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  test(
    'gateway connection_closed and request_timeout are never misreported as Hermes refusals',
    () async {
      final fixture = _PluginsFixture();
      Object? nextError;
      final gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: fixture.http.id, profileName: 'work'),
        get: (_, _) async => throw StateError('Unexpected HTTP read'),
        discover: () => fixture.server.discover(),
        connect: () async {},
        rpc: (method, params) async {
          if (nextError != null) {
            final err = nextError!;
            nextError = null;
            throw err;
          }
          if (params['action'] == 'list') {
            return {
              'plugins': [fixture.row],
            };
          }
          return {'ok': true, 'name': 'tools/review'};
        },
      );
      final server = AdministrationRepository(
        connectionId: fixture.http.id,
        connectionIdentity: '${fixture.http.id}-transport',
        connectionLabel: fixture.http.id,
        request: fixture.http.send,
        settingsWrite: (_, _, _, _) async =>
            throw StateError('Unexpected config write'),
        ownedMutation: (_, _, _, _, _, _) async =>
            throw StateError('Unexpected HTTP write'),
        gateway: (_) => gateway,
      );
      final session = ProfilePluginsSession(server.profile('work'));
      addTearDown(() {
        session.dispose();
        server.close();
      });

      // Read failure on connection_closed reports interruption, not refusal.
      nextError = JsonRpcError(
        'plugins.manage',
        'Desktop gateway connection closed',
        reason: 'connection_closed',
      );
      await session.refresh();
      expect(session.state.error, contains('Connection to Hermes was interrupted'));
      expect(session.state.error, isNot(contains('Hermes refused')));
      expect(session.state.retryable, isTrue);

      // Read failure on request_timeout reports timeout, not refusal.
      nextError = JsonRpcError(
        'plugins.manage',
        'Timeout',
        reason: 'request_timeout',
      );
      await session.refresh();
      expect(session.state.error, contains('took too long to respond'));
      expect(session.state.error, isNot(contains('Hermes refused')));
      expect(session.state.retryable, isTrue);

      // Load valid inventory first, then simulate mid-install connection drop.
      await session.refresh();
      expect(session.state.verified, isTrue);
      nextError = JsonRpcError(
        'plugins.manage',
        'Desktop gateway connection closed',
        reason: 'connection_closed',
      );
      final installOutcome = await session.installPlugin(
        repo: 'https://git.example.com/example-org/agent-skills.git',
        displayName: 'example-agent-skills',
      );
      expect(installOutcome, isNull);
      expect(session.state.error, contains('could not be confirmed'));
      expect(session.state.error, isNot(contains('Hermes refused')));

      // Mid-update connection drop also reports unconfirmed, not refusal.
      await session.refresh();
      nextError = JsonRpcError(
        'plugins.manage',
        'Desktop gateway connection closed',
        reason: 'connection_closed',
      );
      final updateOutcome = await session.updatePlugin(session.state.rows.single);
      expect(updateOutcome, isNull);
      expect(session.state.error, contains('could not be confirmed'));
      expect(session.state.error, isNot(contains('Hermes refused')));

      // Counterexample: real server JSON-RPC refusal still reports Hermes refused.
      await session.refresh();
      nextError = JsonRpcError(
        'plugins.manage',
        'Permission denied for profile',
        code: -32000,
      );
      await session.updatePlugin(session.state.rows.single);
      expect(session.state.error, contains('Hermes refused the plugin request.'));
      expect(session.state.error, contains('Permission denied for profile'));
    },
  );

  test(
    'updatePlugin decodes uppercase CAUTION verdicts and JSON-RPC 5026 text scan blocks',
    () async {
      final decoded = PluginSingleUpdateOutcome.decode(
        {
          'ok': false,
          'name': 'example-agent-skills',
          'scan_blocked': true,
          'scan_verdict': 'CAUTION',
          'error': 'Requires confirmation',
        },
        'example-agent-skills',
      );
      expect(decoded.kind, PluginSingleUpdateKind.scanBlocked);
      expect(decoded.scanVerdict, 'caution');
      expect(decoded.canForceScan, isTrue);

      final fixture = _PluginsFixture();
      final gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: fixture.http.id, profileName: 'work'),
        get: (_, _) async => throw StateError('Unexpected HTTP read'),
        discover: () => fixture.server.discover(),
        connect: () async {},
        rpc: (method, params) async {
          if (params['action'] == 'list') {
            return {
              'plugins': [fixture.row],
            };
          }
          if (params['action'] == 'update') {
            throw JsonRpcError(
              'plugins.manage',
              'Security scan blocked plugin update: Requires confirmation (caution verdict, 1 findings)\n\n'
              'Scan: review (https://git.example.com/example-org/agent-skills.git)  Verdict: CAUTION\n'
              '  HIGH     privilege_escalation skills/ops/SKILL.md:12 "sudo systemctl restart"\n\n'
              'Decision: BLOCKED — Use --force to override.',
              code: 5026,
            );
          }
          return {'ok': true};
        },
      );
      final server = AdministrationRepository(
        connectionId: fixture.http.id,
        connectionIdentity: '${fixture.http.id}-scan-update',
        connectionLabel: fixture.http.id,
        request: fixture.http.send,
        settingsWrite: (_, _, _, _) async =>
            throw StateError('Unexpected config write'),
        ownedMutation: (_, _, _, _, _, _) async =>
            throw StateError('Unexpected HTTP write'),
        gateway: (_) => gateway,
      );
      final session = ProfilePluginsSession(server.profile('work'));
      addTearDown(() {
        session.dispose();
        server.close();
      });

      await session.refresh();
      final outcome = await session.updatePlugin(session.state.rows.single);
      expect(outcome, isNotNull);
      expect(outcome!.kind, PluginSingleUpdateKind.scanBlocked);
      expect(outcome.scanVerdict, 'caution');
      expect(outcome.canForceScan, isTrue);
      expect(outcome.scanFindings, hasLength(1));
      expect(outcome.scanFindings.single.file, 'skills/ops/SKILL.md');
      expect(session.state.error, isNull);
      expect(session.state.verified, isTrue);
    },
  );

  test(
    'PluginInspectResult decodes capabilities and installPlugin forwards capability_consent only when present',
    () async {
      const sha = '055c8653c7d32c616518101732e3349be3b41a95';
      const capHash = 'abc123def456';
      final inspected = PluginInspectResult.decode({
        'ok': true,
        'agent': true,
        'desktop': false,
        'agent_name': 'cards-plugin',
        'sha': sha,
        'capabilities': {
          'declared': ['conversation.cards', 'tools.override'],
          'hash': capHash,
          'descriptions': {
            'conversation.cards': 'Post display-only cards into conversations.',
            'tools.override': 'Replace built-in tools.',
          },
        },
      });
      expect(inspected.capabilities, isNotNull);
      expect(
        inspected.capabilities!.declared,
        ['conversation.cards', 'tools.override'],
      );
      expect(inspected.capabilities!.hash, capHash);
      expect(
        inspected.capabilities!.descriptionFor('conversation.cards'),
        'Post display-only cards into conversations.',
      );
      expect(inspected.capabilityConsent, {'sha': sha, 'hash': capHash});

      // Missing capabilities or missing sha omits consent payload.
      final withoutCaps = PluginInspectResult.decode({
        'ok': true,
        'agent': true,
        'desktop': false,
        'sha': sha,
      });
      expect(withoutCaps.capabilities, isNull);
      expect(withoutCaps.capabilityConsent, isNull);

      final withoutSha = PluginInspectResult.decode({
        'ok': true,
        'agent': true,
        'desktop': false,
        'capabilities': {
          'declared': ['conversation.cards'],
          'hash': capHash,
          'descriptions': {'conversation.cards': 'Post cards.'},
        },
      });
      expect(withoutSha.capabilities, isNotNull);
      expect(withoutSha.capabilityConsent, isNull);

      // Verify wire RPC params with and without capabilityConsent.
      final fixture = _PluginsFixture();
      final sentInstallParams = <Map<String, dynamic>>[];
      final gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: fixture.http.id, profileName: 'work'),
        get: (_, _) async => throw StateError('Unexpected HTTP read'),
        discover: () => fixture.server.discover(),
        connect: () async {},
        rpc: (method, params) async {
          if (params['action'] == 'list') {
            return {
              'plugins': [fixture.row],
            };
          }
          if (params['action'] == 'install') {
            sentInstallParams.add({...params});
            return {
              'ok': true,
              'plugin_name': 'cards-plugin',
              'enabled': true,
              'restart_required': false,
              'gateway_reloaded': true,
            };
          }
          return {'ok': true};
        },
      );
      final server = AdministrationRepository(
        connectionId: fixture.http.id,
        connectionIdentity: '${fixture.http.id}-cap-consent',
        connectionLabel: fixture.http.id,
        request: fixture.http.send,
        settingsWrite: (_, _, _, _) async =>
            throw StateError('Unexpected config write'),
        ownedMutation: (_, _, _, _, _, _) async =>
            throw StateError('Unexpected HTTP write'),
        gateway: (_) => gateway,
      );
      final session = ProfilePluginsSession(server.profile('work'));
      addTearDown(() {
        session.dispose();
        server.close();
      });

      await session.refresh();
      await session.installPlugin(
        catalogName: 'cards-plugin',
        inspectedSha: sha,
        capabilityConsent: inspected.capabilityConsent,
      );
      expect(sentInstallParams.last['capability_consent'], {
        'sha': sha,
        'hash': capHash,
      });

      await session.installPlugin(
        catalogName: 'legacy-plugin',
        inspectedSha: sha,
      );
      expect(sentInstallParams.last.containsKey('capability_consent'), isFalse);
    },
  );

  test(
    'PluginActivationReceipt decodes platforms_restarted, live_now.dashboard_apis, and dashboard_api_failed',
    () {
      final liveOnly = PluginActivationReceipt.tryDecodeFromResponse({
        'restart_required': false,
        'gateway_reloaded': true,
        'platforms_restarted': ['telegram', 'discord'],
        'activation': {
          'live_now': {
            'dashboard_apis': ['wing'],
          },
        },
      });
      expect(liveOnly, isNotNull);
      expect(liveOnly!.platformsRestarted, ['telegram', 'discord']);
      expect(liveOnly.liveDashboardApis, ['wing']);
      expect(liveOnly.dashboardApiFailed, isEmpty);
      expect(liveOnly.hasLiveNow, isTrue);
      expect(liveOnly.needsRestart, isFalse);
      expect(liveOnly.isTransientLiveOnly, isTrue);
      expect(
        liveOnly.liveSummaryLines,
        containsAll([
          'Gateway reloaded live handlers.',
          'Platform adapters restarted: telegram, discord.',
          'Dashboard APIs reloaded: wing.',
        ]),
      );

      final withFailedApi = PluginActivationReceipt.tryDecodeFromResponse({
        'restart_required': false,
        'gateway_reloaded': true,
        'activation': {
          'dashboard_api_failed': ['wing'],
        },
      });
      expect(withFailedApi, isNotNull);
      expect(withFailedApi!.dashboardApiFailed, ['wing']);
      expect(withFailedApi.needsRestart, isTrue);
      expect(withFailedApi.isTransientLiveOnly, isFalse);
    },
  );

  test(
    'toggle and removePlugin parse remote-profile refusal and support force: true retry',
    () async {
      final fixture = _PluginsFixture();
      fixture.row['status'] = 'enabled';
      final rpcCalls = <Map<String, dynamic>>[];
      var removed = false;
      final gateway = ProfileGateway(
        scope: WorkspaceScope(connectionId: fixture.http.id, profileName: 'work'),
        get: (_, _) async => throw StateError('Unexpected HTTP read'),
        discover: () => fixture.server.discover(),
        connect: () async {},
        rpc: (method, params) async {
          rpcCalls.add({...params});
          if (params['action'] == 'list') {
            return {
              'plugins': removed ? const <Map<String, dynamic>>[] : [fixture.row],
            };
          }
          if (params['action'] == 'toggle') {
            if (params['enable'] == false && params['force'] != true) {
              throw JsonRpcError(
                'plugins.manage',
                "Cannot disable plugin 'Review' while it is running profile 'remote-a' elsewhere. "
                "Turn it off for profile 'remote-a' first, or pass --force.",
                code: 5026,
              );
            }
            fixture.row['status'] = params['enable'] == true
                ? 'enabled'
                : 'disabled';
            return {
              'ok': true,
              'name': 'tools/review',
              'unchanged': false,
              'restart_required': false,
              'gateway_reloaded': true,
              'plugin': fixture.row,
            };
          }
          if (params['action'] == 'remove') {
            if (params['force'] != true) {
              throw JsonRpcError(
                'plugins.manage',
                "Cannot remove plugin 'Review' while it is running profiles 'remote-a', 'remote-b' elsewhere. "
                "Turn it off for profiles 'remote-a', 'remote-b' first, or pass --force.",
                code: 5026,
              );
            }
            removed = true;
            return {'ok': true, 'name': 'tools/review'};
          }
          return {'ok': true};
        },
      );
      final server = AdministrationRepository(
        connectionId: fixture.http.id,
        connectionIdentity: '${fixture.http.id}-force-override',
        connectionLabel: fixture.http.id,
        request: fixture.http.send,
        settingsWrite: (_, _, _, _) async =>
            throw StateError('Unexpected config write'),
        ownedMutation: (_, _, _, _, _, _) async =>
            throw StateError('Unexpected HTTP write'),
        gateway: (_) => gateway,
      );
      final session = ProfilePluginsSession(server.profile('work'));
      addTearDown(() {
        session.dispose();
        server.close();
      });

      await session.refresh();
      await session.toggle(session.state.rows.single, false);
      expect(session.state.verified, isTrue);
      expect(session.state.remoteProfileRefusal, isNotNull);
      expect(session.state.remoteProfileRefusal!.action, 'disable');
      expect(session.state.remoteProfileRefusal!.profiles, ['remote-a']);
      expect(session.state.rows.single.enabled, isTrue);

      await session.toggle(session.state.rows.single, false, force: true);
      expect(session.state.error, isNull);
      expect(session.state.remoteProfileRefusal, isNull);
      expect(session.state.rows.single.enabled, isFalse);
      expect(
        rpcCalls
            .where((c) => c['action'] == 'toggle')
            .last['force'],
        isTrue,
      );

      final refusedRemove = await session.removePlugin(session.state.rows.single);
      expect(refusedRemove, isNull);
      expect(session.state.verified, isTrue);
      expect(session.state.remoteProfileRefusal, isNotNull);
      expect(session.state.remoteProfileRefusal!.action, 'remove');
      expect(
        session.state.remoteProfileRefusal!.profiles,
        ['remote-a', 'remote-b'],
      );

      final forcedRemove = await session.removePlugin(
        session.state.rows.single,
        force: true,
      );
      expect(forcedRemove, isNotNull);
      expect(session.state.error, isNull);
      expect(session.state.remoteProfileRefusal, isNull);
      expect(session.state.rows, isEmpty);
      expect(
        rpcCalls
            .where((c) => c['action'] == 'remove')
            .last['force'],
        isTrue,
      );
    },
  );
}
