import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/plugin_multi_profile_deploy.dart';
import 'package:wing/core/models/profile_connectors.dart';
import 'package:wing/core/screens/administration/admin_app_connections_page.dart';
import 'package:wing/core/screens/administration/admin_connectors_page.dart';
import 'package:wing/core/screens/administration/admin_mcp_tool_access_page.dart';
import 'package:wing/core/screens/administration/admin_plugin_deploy_page.dart';
import 'package:wing/core/screens/administration/admin_plugins_page.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/mcp_tool_access_session.dart';
import 'package:wing/core/services/plugin_multi_profile_deploy_session.dart';
import 'package:wing/core/services/profile_connectors_session.dart';
import 'package:wing/core/services/profile_plugins_session.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/compact_switch.dart';
import '../test/support/existing_backend_login.dart';
import '../test/helpers/journey_controls.dart';
import 'support/journey_capture.dart';

// Stock catalog installation is QA setup only. All writes target the runner's
// unique profile; each installed identity is journaled before dispatch and
// removed with readback before the runner deletes its profile.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = true;
  testWidgets('HERMES_V1_PLUGIN_MCP', (tester) async {
    await _journey(tester, 'plugin-mcp', (controller, profile) async {
      final lease = _PluginLease(profile, 'snyk', 'v1-plugin-mcp');
      await lease.begin();
      try {
        final installed = await lease.setupMutation(
          'installing_plugin',
          () => profile.rpc('plugins.manage', {
            'action': 'install',
            'identifier': 'NousResearch/hermes-official-plugins/snyk',
            'ref': 'abec9e822a23089943dd1d476a104bf746f19f86',
            'enable': true,
          }),
        );
        expect(
          installed['ok'],
          isTrue,
          reason: 'Stock catalog installation must succeed',
        );
        final installedRow = (await lease._installed()).single;
        expect(
          installedRow['pinned_sha'],
          'abec9e822a23089943dd1d476a104bf746f19f86',
        );
        await lease.record('installed', {
          'repository':
              'https://github.com/NousResearch/hermes-official-plugins',
          'subdir': 'snyk',
          'installed_sha': installedRow['pinned_sha'] as String,
          'installed_key': installedRow['key'] as String,
          'gateway_reloaded': installed['gateway_reloaded'],
          'restart_required': installed['restart_required'],
        });
        expect(profile.name, lease.nonce);
        final profileRows =
            (await profile.server.read('profiles'))['profiles'] as List;
        final ownedProfile = profileRows.whereType<Map>().singleWhere(
          (row) => row['name'] == lease.nonce,
        );
        final qaHome = ownedProfile['path'];
        expect(ownedProfile['is_default'], isFalse);
        expect(qaHome is String && qaHome.startsWith('/'), isTrue);
        final homeSegments = Uri.file(
          qaHome as String,
          windows: false,
        ).pathSegments;
        expect(homeSegments.last, lease.nonce);
        expect(homeSegments, isNot(contains('..')));
        final activationTarget = <String, dynamic>{
          'name': installedRow['key'] as String,
          'home': qaHome,
        };
        await lease.record('backend_activation_prepared', {
          'qa_home': qaHome,
          'backend_activation_target': activationTarget,
        });
        // Explicit stock cross-process activation is QA fixture setup only.
        // App operations continue through their existing REST owners.
        final activation = await lease.setupMutation(
          'activating_backend',
          () => profile.server.request(
            'POST',
            'dashboard/agent-plugins/activate',
            const {},
            activationTarget,
          ),
        );
        await lease.record('backend_activation_received', {
          'backend_activation_ok': activation['ok'],
          'backend_activation_present': activation['activation'] is Map,
        });
        expect(activation['ok'], isTrue);
        final inventoryResponse = await profile.read('mcp/servers');
        await lease.record('inventory_observed', {
          'inventory': [
            for (final row
                in (inventoryResponse['servers'] as List).whereType<Map>())
              {
                for (final key in const [
                  'name',
                  'source',
                  'plugin',
                  'transport',
                  'auth',
                  'enabled',
                ])
                  key: row[key],
              },
          ],
        });
        final inventory = ProfileConnector.decodeList(inventoryResponse);
        final pluginServers = inventory
            .where((row) => row.plugin == 'snyk')
            .toList();
        expect(
          pluginServers,
          hasLength(1),
          reason:
              'Pinned Snyk must publish one plugin-owned MCP server in the QA profile. See the ownership manifest inventory.',
        );
        final connector = pluginServers.single;
        expect(connector.canConfigure, isFalse);
        expect(connector.enabled, isTrue);
        await _tap(tester, find.text('Connections'));
        await _until(
          tester,
          () => find.byType(AdminAppConnectionsPage).evaluate().isNotEmpty,
          'Connections page opens',
        );
        await _tap(tester, find.text('MCP connectors'));
        await _until(
          tester,
          () => find.byType(AdminConnectorsPage).evaluate().isNotEmpty,
          'Connector inventory opens',
        );
        final owner = _owner<ProfileConnectorsSession>(tester);
        await _until(
          tester,
          () => !owner.state.busy,
          'Plugin connector inventory settles',
        );
        expect(owner.state.error, isNull);
        Finder row() => find.widgetWithText(ListTile, connector.name);
        for (final enabled in [false, true]) {
          await _tap(
            tester,
            find.descendant(of: row(), matching: find.byType(CompactSwitch)),
          );
          await _until(
            tester,
            () => !owner.state.busy,
            'Plugin enablement is reconciled',
          );
          expect(owner.state.error, isNull);
          expect(
            owner.state.connectors
                .singleWhere((r) => r.name == connector.name)
                .enabled,
            enabled,
          );
          final saved = ProfileConnector.decodeList(
            await profile.read('mcp/servers'),
          ).singleWhere((r) => r.name == connector.name);
          expect(saved.plugin, 'snyk');
          expect(saved.enabled, enabled);
          await captureJourney(tester, 'prod-v1-plugin-mcp-enabled-$enabled');
        }
        await _tap(tester, find.text(connector.name));
        await _tap(tester, find.widgetWithText(ListTile, 'Tool access'));
        await _until(
          tester,
          () => find.byType(AdminMcpToolAccessPage).evaluate().isNotEmpty,
          'Plugin checklist opens',
        );
        final editor = _owner<McpToolAccessSession>(tester);
        await _until(
          tester,
          () => editor.phase == McpToolAccessPhase.idle,
          'Real plugin tool discovery settles',
        );
        expect(editor.error, isNull);
        expect(editor.readOnly, isFalse);
        final tools = editor.tools.toList();
        expect(
          tools.length,
          greaterThan(1),
          reason: 'Must discover actual plugin tools',
        );
        await _tap(tester, find.text('Selected tools'));
        await _tap(tester, find.text(tools.first.name));
        await _tap(tester, find.byTooltip('Save tool access'));
        await _until(
          tester,
          () => find.byType(AdminMcpToolAccessPage).evaluate().isEmpty,
          'Plugin filter is saved and read back',
        );
        final config = await profile.read('config', {
          'include_defaults': 'false',
        });
        final plugins = config['plugins'] as Map;
        final override = (plugins['mcp_tools'] as Map)[connector.name] as Map;
        final include = (override['include'] as List).cast<String>();
        expect(include, isNot(contains(tools.first.name)));
        expect(include.toSet(), tools.skip(1).map((t) => t.name).toSet());
        expect(
          (config['mcp_servers'] as Map?)?.containsKey(connector.name) ?? false,
          isFalse,
          reason: 'Access override must not copy the plugin definition',
        );
        await captureJourney(tester, 'prod-v1-plugin-mcp-filter-confirmed');
        await lease.record('verified', {
          'server': connector.name,
          'tools': tools.length,
          'enable_roundtrip': true,
          'filter_readback': true,
        });
        debugPrint(
          'HERMES_V1_PLUGIN_MCP: actual plugin enable/disable and selected-tool override confirmed',
        );
      } finally {
        await lease.close();
      }
    });
  });

  testWidgets('HERMES_V1_PLUGIN_ACTIVATION', (tester) async {
    await _journey(tester, 'plugin-activation', (controller, profile) async {
      final lease = _PluginLease(profile, 'wing', 'v1-plugin-activation');
      await lease.begin();
      try {
        await _tap(tester, find.text('Agent plugins'));
        await _until(
          tester,
          () => find.byType(AdminPluginsPage).evaluate().isNotEmpty,
          'Agent plugins opens',
        );
        final plugins = _owner<ProfilePluginsSession>(tester);
        await _until(
          tester,
          () => !plugins.state.busy && plugins.state.hasObservation,
          'Profile plugin inventory settles',
        );
        expect(plugins.state.error, isNull);
        expect(
          plugins.state.rows.where((row) => row.isWingCompanion),
          isEmpty,
        );
        await _tap(tester, find.byKey(const ValueKey('plugins-tab-market')));
        await _until(
          tester,
          () => plugins.state.catalogLoaded && !plugins.state.catalogLoading,
          'Plugin market catalog loads',
        );
        expect(plugins.state.catalogError, isNull);
        final search = find.byKey(const ValueKey('plugin-market-search'));
        await _tap(tester, search);
        await tester.enterText(search, 'Wing companion');
        await tester.pump();
        await _tap(tester, find.text('Wing Companion'));
        await _until(
          tester,
          () => find.text('Install Wing Companion?').evaluate().isNotEmpty,
          'Wing Companion channel dialog opens',
        );
        await _tap(
          tester,
          find.byKey(const ValueKey('wing-install-channel-catalog')),
        );
        await _tap(tester, find.byTooltip('Install Wing Companion'));
        await _until(
          tester,
          () => find.byType(AdminPluginDeployPage).evaluate().isNotEmpty,
          'Wing Companion deploy page opens',
        );
        final deploy = _owner<PluginMultiProfileDeploySession>(tester);
        await _until(
          tester,
          () => !deploy.state.loadingInventory && deploy.state.hasProfiles,
          'Multi-profile deploy inventory settles',
        );
        expect(deploy.state.inventoryError, isNull);
        final target = deploy.state.profiles.singleWhere(
          (row) => row.profile.name == profile.name,
        );
        expect(target.installed, isNull);
        expect(
          find.byTooltip('Deploy to 1 profile'),
          findsOneWidget,
          reason: 'Only the isolated QA profile must be selected',
        );
        await _tap(tester, find.byKey(const ValueKey('plugin-deploy-confirm')));
        await _until(
          tester,
          () => !deploy.state.deploying && deploy.state.hasFinishedRun,
          'Actual immutable Wing catalog installation settles',
        );
        final row = deploy.state.profiles.singleWhere(
          (row) => row.profile.name == profile.name,
        );
        expect(row.phase, ProfileDeployPhase.succeeded);
        expect(row.installed?.enabled, isTrue);
        expect(row.installed?.version, isNotEmpty);
        expect(row.outcomeSummary, isNotNull);
        expect(row.outcomeSummary, isNot(contains('verification failed')));
        final installedRow = (await lease._installed()).single;
        expect(installedRow['status'], 'enabled');
        await captureJourney(tester, 'prod-v1-plugin-activation-confirmed');
        await lease.record('verified', {
          'version': row.installed?.version,
          'installed_sha':
              row.installed?.pinnedSha ?? installedRow['pinned_sha'],
          'gateway_restart_required': row.needsRestart,
          'guidance': row.outcomeSummary,
        });
        debugPrint(
          'HERMES_V1_PLUGIN_ACTIVATION: immutable Wing Companion installation via Administration -> Agent plugins confirmed',
        );
      } finally {
        await lease.close();
      }
    });
  });
}

class _PluginLease {
  _PluginLease(this.profile, this.name, this.kind);
  final ProfileAdministration profile;
  final String name, kind;
  final details = <String, Object?>{};
  bool _setupMutationPending = false;
  late final File manifest;
  late final String nonce;
  Future<List<Map>> _installed() async =>
      ((await profile.rpc('plugins.manage', {'action': 'list'}))['plugins']
              as List)
          .whereType<Map>()
          .where((row) => row['key'] == name || row['name'] == name)
          .toList();
  Future<void> begin() async {
    nonce = const String.fromEnvironment('WING_QA_NONCE');
    expect(
      RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(nonce),
      isTrue,
      reason: 'Runner must provide its QA resource nonce',
    );
    expect(
      await _installed(),
      isEmpty,
      reason: 'Never replace a pre-existing plugin',
    );
    manifest = File(
      '${Directory.systemTemp.path}/wing-prod-owned-$nonce-$kind.json',
    );
    await record('installing');
    debugPrint('Plugin QA manifest: ${manifest.path}');
  }

  Future<Map<String, dynamic>> setupMutation(
    String phase,
    Future<Map<String, dynamic>> Function() dispatch,
  ) async {
    _setupMutationPending = true;
    await record('${phase}_dispatching', {'setup_mutation_pending': true});
    try {
      final result = await dispatch();
      _setupMutationPending = false;
      await record('${phase}_received', {'setup_mutation_pending': false});
      return result;
    } catch (error) {
      // A gateway error response or an HTTP client refusal settles the call.
      // A timeout, transport loss or server/proxy failure may leave it running.
      if (error is JsonRpcError && error.code != null ||
          error is DashboardHttpException &&
              const {
                400,
                401,
                403,
                404,
                405,
                409,
                410,
                422,
              }.contains(error.statusCode) ||
          error is DashboardRequestNotSentException) {
        _setupMutationPending = false;
      }
      await record('${phase}_failed', {
        'setup_mutation_pending': _setupMutationPending,
        'setup_error_type': error.runtimeType.toString(),
      });
      rethrow;
    }
  }

  Future<void> record(
    String phase, [
    Map<String, Object?> more = const {},
  ]) async {
    details.addAll(more);
    final staged = File('${manifest.path}.next');
    await staged.writeAsString(
      jsonEncode({
        'nonce': nonce,
        'kind': kind,
        'profile': profile.name,
        'plugin': name,
        'phase': phase,
        'cleanup': phase == 'confirmed_absent'
            ? 'confirmed absent'
            : _setupMutationPending
            ? 'unconfirmed'
            : 'required',
        ...details,
      }),
      flush: true,
    );
    await staged.rename(manifest.path);
  }

  Future<void> close() async {
    if (_setupMutationPending) {
      await record('cleanup_deferred', {'setup_mutation_pending': true});
      debugPrint(
        'Plugin QA cleanup deferred: setup mutation outcome is unconfirmed.',
      );
      return;
    }

    final rows = await _installed();
    if (rows.isNotEmpty) {
      expect(rows, hasLength(1), reason: 'Cleanup identity must remain unique');
      await record('removing');
      final result = await profile.rpc('plugins.manage', {
        'action': 'remove',
        'name': name,
      });
      expect(
        result['ok'],
        isTrue,
        reason: 'Exact QA plugin removal must be acknowledged',
      );
    }
    expect(
      await _installed(),
      isEmpty,
      reason: 'QA plugin cleanup must confirm absence',
    );
    await record('confirmed_absent');
    debugPrint('Plugin QA cleanup confirmed absent: ${profile.name}/$name');
  }
}

Future<void> _journey(
  WidgetTester tester,
  String name,
  Future<void> Function(ProfileWorkspaceController, ProfileAdministration) body,
) async {
  const url = String.fromEnvironment('WING_HERMES_URL');
  const loginFile = String.fromEnvironment('WING_HERMES_LOGIN_FILE');
  const profileName = String.fromEnvironment('WING_QA_PROFILE');
  expect(url.isNotEmpty && loginFile.isNotEmpty, isTrue);
  expect(
    profileName.startsWith('wing-qa-') &&
        HermesProfile.isCanonicalName(profileName),
    isTrue,
    reason: 'Runner must supply its uniquely owned blank QA profile',
  );
  final connection = await readExistingBackendConnection(
    url: url,
    loginFile: loginFile,
    id: 'hermes-v1-admin-prod-$name',
  );
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final appPreferences = AppPreferences(preferences);
  expect(
    (await appPreferences
            .admitProfileSelection(connection.id, profileName)
            .settled)
        .confirmed,
    isTrue,
  );
  final controller = ProfileWorkspaceController(
    appPreferences: appPreferences,
    access: ConnectionAccess(connection: connection, dashboardOAuth: null),
    connectionIdentity: connection.id,
    preferences: preferences,
  );
  try {
    await controller.initialize();
    expect(controller.current?.scope.profileName, profileName);
    expect(controller.current?.chat, isNull);
    await tester.pumpWidget(
      journeyCaptureBoundary(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: wingTheme(
            journeyTheme == 'dark' ? Brightness.dark : Brightness.light,
          ),
          home: ProfileWorkspaceScreen(
            controller: controller,
            onConnections: () {},
          ),
        ),
      ),
    );
    await _tap(tester, find.byTooltip('Open navigation menu'));
    await _tap(tester, find.text('Hermes administration'));
    await _until(
      tester,
      () => find.text('Models and reasoning').evaluate().isNotEmpty,
      'Normal administration destination opens',
    );
    await body(controller, controller.administration().profile(profileName));
    expect(controller.current?.scope.profileName, profileName);
    expect(controller.current?.chat, isNull);
    expect(tester.takeException(), isNull);
  } catch (error, stack) {
    if (find.byKey(const ValueKey('journey-capture')).evaluate().isNotEmpty) {
      try {
        await captureJourney(tester, 'prod-$name-failure', failure: true);
      } catch (_) {
        // Preserve the original verdict when capture itself is unavailable.
      }
    }
    Error.throwWithStackTrace(error, stack);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    appPreferences.dispose();
  }
}

T _owner<T>(WidgetTester tester) {
  final owners = Set<T>.identity()
    ..addAll(
      tester
          .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
          .map((builder) => builder.listenable)
          .whereType<T>(),
    );
  return owners.single;
}

Future<void> _until(
  WidgetTester tester,
  bool Function() condition,
  String reason,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 70));
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  }
  expect(condition(), isTrue, reason: reason);
}

Future<void> _visible(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    Finder scrollable() => find
        .byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        )
        .hitTestable();
    await _until(
      tester,
      () => target.evaluate().isNotEmpty || scrollable().evaluate().isNotEmpty,
      'Destination renders its controls',
    );
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        220,
        scrollable: scrollable().last,
        maxScrolls: 30,
      );
    }
  }
  await revealJourneyControl(tester, target.last);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await _visible(tester, target);
  await tapJourneyControl(tester, target.last);
  await tester.pump();
}
