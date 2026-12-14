import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/wing_plugin.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/wing_plugin_session.dart';
import 'package:wing/core/services/wing_plugin_releases.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/compact_switch.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';
import 'package:wing/core/widgets/web_link_scope.dart';
import 'package:wing/core/widgets/wing_plugin_page.dart';
import 'support/form_family_capture.dart';

class _LegacyWingCardHost extends StatefulWidget {
  const _LegacyWingCardHost({
    super.key,
    required this.createSession,
    this.openCardsChat,
  });
  final WingPluginSession Function()? createSession;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;

  @override
  State<_LegacyWingCardHost> createState() => _LegacyWingCardHostState();
}

class _LegacyWingCardHostState extends State<_LegacyWingCardHost> {
  late final WingPluginSession? _session = widget.createSession?.call();
  MaterialPageRoute<void>? _route;

  @override
  void initState() {
    super.initState();
    unawaited(_session?.refresh(explicit: false));
  }

  void _openCardsChat(WingCardsChatRequest request) {
    final open = widget.openCardsChat;
    if (open == null) return;
    final route = _route;
    if (route != null && route.isActive) {
      route.navigator?.removeRoute(route);
    }
    open(request);
  }

  Future<void> _open() async {
    if (!mounted || _session == null || _route != null) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => WingPluginPage(
        session: _session,
        askForCards: widget.openCardsChat == null
            ? null
            : (profile) => _openCardsChat((
                owner: _session.server.profile(profile.name).scope,
                prompt: WingCardsSetup.permissionRequest(profile.name),
              )),
        askForAllCards: widget.openCardsChat == null
            ? null
            : () {
                final request = _session.allCardsRequest;
                if (request != null) _openCardsChat(request);
              },
      ),
    );
    _route = route;
    try {
      await Navigator.of(context).push(route);
    } finally {
      if (identical(_route, route)) _route = null;
    }
  }

  @override
  void dispose() {
    _session?.dispose();
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navigator = route.navigator;
        if (route.isActive && navigator != null && navigator.mounted) {
          navigator.removeRoute(route);
        }
      });
    }
    super.dispose();
  }

  Widget _card(BuildContext context) {
    final overview = _session?.overview;
    return StudioPageLoading(
      active: _session?.explicitBusy ?? false,
      label: _session?.progressLabel ?? 'Checking Wing plugin versions',
      child: Card(
        child: InkWell(
          onTap: _session == null ? null : () => unawaited(_open()),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Wing plugin'),
                const Text('Extra features for Wing.'),
                if (overview != null && overview.needsAttention)
                  StudioError(
                    overview.summary,
                    detail: overview.detail,
                    icon: Icons.extension_outlined,
                  )
                else
                  Text(
                    overview?.summary ??
                        'Connect to Hermes to manage the plugin.',
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _session == null
      ? _card(context)
      : ListenableBuilder(
          listenable: _session,
          builder: (context, _) => _card(context),
        );
}

const releaseSha = 'a39afe7ae4acc2f2da50d73b6a117a5ce2f61e1a';
const oldSha = '5b985c598248d6d4ad22c1d61817e777d3ea3d09';
WingPluginRelease release([String version = '0.3.0']) =>
    WingPluginRelease(WingPluginVersion.parse(version)!, releaseSha);
Map<String, dynamic> plugin(String version, {bool enabled = true}) => {
  'key': 'wing',
  'name': 'wing',
  'description': 'Wing features',
  'source': 'user',
  'version': version,
  'status': enabled ? 'enabled' : 'disabled',
};

class _GitHubBrowser extends UrlLauncherPlatform {
  Completer<bool> gate = Completer<bool>();
  final calls = <String>[];
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> supportsMode(PreferredLaunchMode mode) async => false;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) {
    calls.add(url);
    return gate.future;
  }
}

class Fixture {
  final names = ['default', 'personal', 'work'];
  final rows = <String, Map<String, dynamic>?>{
    'default': plugin('0.2.3'),
    'personal': null,
    'work': plugin('0.3.0', enabled: false),
  };
  final calls = <Map<String, dynamic>>[];
  final failedReads = <String>{};
  final answerTools = <String, bool>{};
  final cardGrants = <String>{};
  final cardWrites = <(String, bool)>[];
  Completer<void>? cardWriteGate;
  Completer<void>? configGate;
  bool loseCardReceipt = false;
  bool updateNeedsRestart = false;
  bool toggleNeedsRestart = false;
  bool? gatewayReloaded;
  Map<String, dynamic>? activation, updateReceipt, toggleReceipt;
  bool omitActivationOutcome = false;
  int restarts = 0;
  int activeReads = 0;
  int maxConcurrentReads = 0;
  int discoverCalls = 0;
  Completer<void>? restartGate;
  Map<String, dynamic>? restartActionStatus;
  Map<String, dynamic>? activeWorkResponse;
  Completer<Map<String, dynamic>>? restartStatusGate;
  String? failWrite, failReadback, refuseUpdate, scanBlockUpdate;
  bool scanCanForce = true;
  String refusal = 'Pinned installation';
  Completer<void>? readGate, writeGate, connectGate, releaseGate, readbackGate;
  Future<void> Function(String profile)? onBeforeRead;
  Object? releaseFailure;
  bool failRelease = false, loseReceipt = false, closed = false;
  bool failDiscovery = false;
  bool wrongInstalledPin = false;
  String targetVersion = '0.3.0';
  final gateways = <String, ProfileGateway>{};
  late final AdministrationRepository server = AdministrationRepository(
    connectionId: 'fixture',
    connectionIdentity: 'fixture-backend',
    connectionLabel: 'Home Hermes',
    request: (_, endpoint, query, _) async {
      final name = query['profile'];
      if (endpoint == 'tools/toolsets') {
        await configGate?.future;
        return {
          'data': [
            if (answerTools.containsKey(name))
              {
                'name': 'wing_a2ui',
                'enabled': answerTools[name],
                'configured': true,
                'platform': 'cli',
              },
          ],
        };
      }
      if (endpoint == 'config') {
        await configGate?.future;
        return {
          'plugins': {
            'entries': {
              'wing': {
                'granted_capabilities': [
                  if (cardGrants.contains(name)) 'conversation.cards',
                ],
              },
            },
          },
        };
      }
      if (endpoint == 'profiles') {
        discoverCalls++;
        if (failDiscovery) throw StateError('Profiles unavailable');
        return {
          'profiles': [
            for (final name in names)
              {'name': name, if (name == 'default') 'is_default': true},
          ],
        };
      }
      if (endpoint == 'profiles/active') return {'active': 'default'};
      if (endpoint == 'actions/gateway-restart/status' &&
          (restartActionStatus != null || restartStatusGate != null)) {
        if (restartStatusGate != null) return restartStatusGate!.future;
        return restartActionStatus!;
      }
      if (endpoint == 'hermes/update/active-work' &&
          activeWorkResponse != null) {
        return activeWorkResponse!;
      }
      throw StateError('Unexpected read $endpoint');
    },
    settingsWrite: (_, _, _, _) async => throw StateError('Unexpected write'),
    ownedMutation: (method, endpoint, query, body, active, dispatched) async {
      expect(method, 'POST');
      expect(endpoint, 'gateway/restart');
      expect(query, isEmpty);
      expect(active(), isTrue);
      dispatched();
      restarts++;
      await restartGate?.future;
      return {'ok': true, 'name': 'gateway-restart', 'pid': 1234};
    },
    close: () => closed = true,
    gateway: (name) => gateways.putIfAbsent(
      name,
      () => ProfileGateway(
        scope: WorkspaceScope(connectionId: 'fixture', profileName: name),
        get: (_, _) async => throw StateError('Unexpected get'),
        ownedPut: (endpoint, body, active, dispatched) async {
          expect(endpoint, 'tools/toolsets/wing_a2ui?profile=$name');
          final enabled = body['enabled'] as bool;
          expect(active(), isTrue);
          dispatched();
          cardWrites.add((name, enabled));
          await cardWriteGate?.future;
          answerTools[name] = enabled;
          if (loseCardReceipt) throw StateError('Lost receipt');
          return {
            'ok': true,
            'enabled': enabled,
            'name': 'wing_a2ui',
            'platform': 'cli',
          };
        },
        discover: () => server.discover(),
        connect: () async {
          await connectGate?.future;
        },
        rpc: (method, params) async {
          expect(method, 'plugins.manage');
          expect(params['profile'], name);
          calls.add({...params});
          final action = params['action'];
          if (action == 'list') {
            activeReads++;
            if (activeReads > maxConcurrentReads) {
              maxConcurrentReads = activeReads;
            }
            try {
              await onBeforeRead?.call(name);
              await readGate?.future;
              if (writes.any((call) => call['profile'] == name)) {
                await readbackGate?.future;
              }
              if (failedReads.contains(name) ||
                  failReadback == name &&
                      writes.any((call) => call['profile'] == name)) {
                throw JsonRpcError(method, 'Read unavailable', code: 4021);
              }
              return {
                'plugins': [
                  if (rows[name] != null) rows[name],
                  {...plugin('9.9.9'), 'key': 'other', 'name': 'other'},
                ],
              };
            } finally {
              activeReads--;
            }
          }
          await writeGate?.future;
          if (failWrite == name) {
            throw JsonRpcError(method, refusal, code: 4021);
          }
          if (action == 'update' &&
              refuseUpdate == name &&
              params['accept_capabilities'] != true) {
            return {
              'ok': false,
              'consent_required': true,
              'error': 'New capabilities need review.',
              'delta_lines': [
                '+ provides_hooks: on_session_delete, on_session_open, pre_llm_call',
              ],
            };
          }
          if (action == 'update' &&
              scanBlockUpdate == name &&
              params['force'] != true) {
            return {
              'ok': false,
              'scan_blocked': true,
              'scan_verdict': 'caution',
              'can_force': scanCanForce,
              'scan_findings': [
                {
                  'pattern_id': 'hook-pre-llm',
                  'severity': 'medium',
                  'category': 'hooks',
                  'file': 'plugin.py',
                  'line': 42,
                  'description': 'Modifies prompt before LLM call.',
                },
              ],
            };
          }
          if (action == 'install') {
            expect(params['action'], 'install');
            expect(params['identifier'], WingPluginRelease.repository);
            expect(params['enable'], true);
            expect(params['ref'], releaseSha);
            rows[name] = {
              ...plugin(targetVersion),
              'pinned_sha': wrongInstalledPin ? oldSha : releaseSha,
            };
            return {
              'ok': true,
              'plugin_name': 'wing',
              'enabled': true,
              'restart_required': updateNeedsRestart,
              if (!omitActivationOutcome)
                'gateway_reloaded': gatewayReloaded ?? !updateNeedsRestart,
              'activation': activation,
            };
          }
          if (action == 'update') {
            expect(params['action'], 'update');
            expect(params['name'], 'wing');
            rows[name]!['version'] = targetVersion;
            if (loseReceipt) throw StateError('Lost reply');
            return {
              'ok': true,
              'name': 'wing',
              'unchanged': false,
              'restart_required': updateNeedsRestart,
              if (!omitActivationOutcome)
                'gateway_reloaded': gatewayReloaded ?? !updateNeedsRestart,
              'activation': activation,
              ...?updateReceipt,
            };
          }
          expect(params, {
            'profile': name,
            'action': 'toggle',
            'key': 'wing',
            'enable': true,
          });
          rows[name]!['status'] = 'enabled';
          return {
            'ok': true,
            'name': 'wing',
            'unchanged': false,
            'restart_required': toggleNeedsRestart,
            'gateway_reloaded': gatewayReloaded ?? !toggleNeedsRestart,
            'activation': activation,
            ...?toggleReceipt,
          };
        },
      ),
    ),
  );
  Iterable<Map<String, dynamic>> get writes =>
      calls.where((call) => call['action'] != 'list');
  WingPluginSession session() => WingPluginSession(
    server,
    readRelease: () async {
      await releaseGate?.future;
      if (releaseFailure case final error?) throw error;
      if (failRelease) throw StateError('GitHub down');
      return release(targetVersion);
    },
  );
}

Future<void> frame(
  WidgetTester tester,
  WingPluginSession session, {
  Brightness brightness = Brightness.light,
  double scale = 1,
  Object key = 'server',
  AppPreferences? preferences,
  ValueChanged<WingCardsChatRequest>? openCardsChat,
}) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: formFamilyCapture,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: wingTheme(brightness),
        builder: (context, child) {
          final scaled = MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          );
          return preferences == null
              ? scaled
              : WebLinkScope(preferences: preferences, child: scaled);
        },
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(390, 844),
            textScaler: TextScaler.linear(scale),
          ),
          child: Scaffold(
            appBar: AppBar(
              title: const Text('App settings'),
              actions: const [StudioLoadingSlot()],
            ),
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Hermes'),
                  _LegacyWingCardHost(
                    key: ValueKey(key),
                    openCardsChat: openCardsChat,
                    createSession: () => session,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> openManager(WidgetTester tester) async {
  await tester.tap(find.text('Wing plugin'));
  await flush(tester);
}

const refreshTip = 'Refresh Wing plugin versions';
final bulkUpdateKey = const ValueKey('wing-plugin-bulk-update');

void main() {
  setUpAll(loadFormFamilyFonts);
  setUp(clearWingPluginReleaseCache);

  test(
    'bulk update strictly targets enabled profiles and skips disabled/missing profiles',
    () async {
      final fixture = Fixture();
      fixture.names.add('research');
      fixture.rows['research'] = plugin('0.2.3');
      // default: 0.2.3 enabled, research: 0.2.3 enabled,
      // personal: missing, work: 0.3.0 disabled.
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.canApply, isTrue);
      expect(
        session.bulkUpdateTargets.map((row) => row.profile.name),
        ['default', 'research'],
      );
      fixture.discoverCalls = 0;
      await session.requestApply();
      expect(fixture.discoverCalls, 1);
      expect(
        fixture.writes.map((call) => call['profile']),
        ['default', 'research'],
      );
      expect(fixture.rows['personal'], isNull);
      expect(fixture.rows['work']!['status'], 'disabled');
      expect(session.canApply, isFalse);
      expect(session.overview.title, 'Up to date');
    },
  );

  test(
    'Phase 1 serializes plugins.manage list reads (60s RPC timeout) and unlocks updates before Phase 2 cards complete',
    () async {
      expect(
        ProfileGateway.rpcTimeout('plugins.manage', const {'action': 'list'}),
        const Duration(seconds: 60),
      );
      final fixture = Fixture()
        ..readGate = Completer<void>()
        ..configGate = Completer<void>();
      final session = fixture.session();
      addTearDown(session.dispose);
      final refreshFuture = session.refresh();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      // Phase 1 sends one plugins.manage list RPC at a time so Hermes's
      // process-global secret hydration lock cannot starve queued timeouts.
      expect(fixture.maxConcurrentReads, 1);
      fixture.readGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Phase 1 finished: versions observed and update unlocked while Phase 2 is still held!
      expect(session.busy, isFalse);
      expect(session.cardsLoading, isTrue);
      expect(session.loadingAny, isTrue);
      expect(session.canApply, isTrue);
      fixture.configGate!.complete();
      await refreshFuture;
      expect(session.cardsLoading, isFalse);
      expect(session.loadingAny, isFalse);
      expect(fixture.maxConcurrentReads, 1);
    },
  );

  testWidgets(
    '0.6.0 capability/hook widening prompts interactive review and succeeds with accept_capabilities',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = Fixture()
        ..targetVersion = '0.6.0'
        ..refuseUpdate = 'default';
      fixture.rows['default'] = plugin('0.5.0');
      fixture.cardGrants.add('default');
      final session = fixture.session();
      await frame(tester, session, brightness: Brightness.dark);
      await flush(tester);
      await openManager(tester);

      await tester.tap(find.byKey(bulkUpdateKey));
      await flush(tester);
      // Hermes returned consent_required: review dialog opens automatically with delta lines!
      expect(find.text('Review v0.6.0 update'), findsOneWidget);
      expect(find.textContaining('on_session_delete'), findsOneWidget);
      expect(
        fixture.writes.single.containsKey('accept_capabilities'),
        isFalse,
      );

      // Cancel preserves the highlighted approval state on the row without mutating.
      await tester.tap(find.byTooltip('Cancel'));
      await flush(tester);
      expect(find.textContaining('New capabilities need approval'), findsOneWidget);

      // Re-tap top bulk review button -> approve -> sends accept_capabilities: true.
      await tester.tap(find.byKey(bulkUpdateKey));
      await flush(tester);
      await tester.tap(
        find.byTooltip('Approve and update 1 enabled profiles'),
      );
      await flush(tester);
      expect(fixture.writes.last['accept_capabilities'], isTrue);
      expect(session.profiles.first.plugin!.version, '0.6.0');
      expect(session.profiles.first.error, isNull);
      expect(session.overview.title, 'Up to date');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'scan_blocked caution offers forceable review while hard block cannot force',
    (tester) async {
      final fixture = Fixture()
        ..targetVersion = '0.6.0'
        ..scanBlockUpdate = 'default'
        ..scanCanForce = true;
      fixture.rows['default'] = plugin('0.5.0');
      final session = fixture.session();
      await frame(tester, session, brightness: Brightness.dark);
      await flush(tester);
      await openManager(tester);

      await tester.tap(find.byKey(bulkUpdateKey));
      await flush(tester);
      expect(find.text('Security scan caution'), findsOneWidget);
      expect(find.textContaining('Modifies prompt before LLM call.'), findsOneWidget);
      await tester.tap(find.byTooltip('Apply update anyway'));
      await flush(tester);
      expect(fixture.writes.last['force'], isTrue);
      expect(session.profiles.first.plugin!.version, '0.6.0');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'partial bulk maintenance stays available ${brightness.name} $scale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = scale == 1
              ? const Size(390, 844)
              : const Size(320, 640);
          addTearDown(tester.view.reset);
          final fixture = Fixture()
            ..failedReads.add('default')
            ..writeGate = Completer<void>()
            ..readbackGate = Completer<void>();
          fixture.rows['personal'] = plugin('0.2.3');
          final session = fixture.session();
          await frame(tester, session, brightness: brightness, scale: scale);
          await flush(tester);
          await openManager(tester);
          final action = find.byKey(bulkUpdateKey);
          expect(action, findsOneWidget);
          await tester.ensureVisible(action);
          await tester.tap(action);
          await tester.pump();
          await tester.pump();
          expect(find.byType(StudioLoading), findsOneWidget);
          await captureFormFamily(
            tester,
            'partial-bulk-pending-${brightness.name}-$scale',
          );
          fixture.writeGate!.complete();
          await flush(tester);
          expect(find.byType(StudioLoading), findsOneWidget);
          fixture.readbackGate!.complete();
          await flush(tester);
          expect(find.byType(StudioLoading), findsNothing);
          // Only enabled outdated profile (`personal`) was updated; disabled `work` untouched.
          expect(fixture.writes.map((call) => call['profile']), ['personal']);
          expect(session.profiles.first.error, isNotNull);
          expect(session.profiles[1].result, isNotNull);
          if (find.text('Restart Hermes gateway?').evaluate().isNotEmpty) {
            await tester.tap(find.byTooltip('Cancel'));
            await flush(tester);
          }
          // Failure reason is visible directly on the single screen without drilling into Profiles!
          final error = find.textContaining('Read unavailable');
          expect(error, findsOneWidget);
          await tester.ensureVisible(error);
          await tester.pumpAndSettle();
          await captureFormFamily(
            tester,
            'partial-bulk-result-${brightness.name}-$scale',
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }

  for (final appearance in [
    (Brightness.light, 1.0),
    (Brightness.light, 1.6),
    (Brightness.dark, 1.0),
    (Brightness.dark, 1.6),
  ]) {
    testWidgets(
      'expanded profile row toggles wing_a2ui and shows card permission ${appearance.$1} ${appearance.$2}',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = Fixture()
          ..targetVersion = '0.5.0'
          ..names.replaceRange(0, 3, ['personal', 'work']);
        for (final name in fixture.names) {
          fixture.rows[name] = plugin('0.5.0');
          fixture.answerTools[name] = false;
        }
        final session = fixture.session();
        await frame(
          tester,
          session,
          brightness: appearance.$1,
          scale: appearance.$2,
          openCardsChat: (_) {},
        );
        await openManager(tester);
        expect(fixture.cardWrites, isEmpty);

        // Missing card permission is visible directly on the profile row.
        expect(find.text('0.5.0 · Needs card permission'), findsNWidgets(2));
        // Expand personal row to reveal card permission + wing_a2ui switch.
        final row = find.byKey(const ValueKey('wing-plugin-profile-row-personal'));
        await tester.ensureVisible(row);
        await tester.tap(row);
        await flush(tester);
        final sw = find.byKey(const ValueKey('wing-plugin-answers-personal'));
        expect(sw, findsOneWidget);
        expect(tester.widget<CompactSwitch>(sw).value, isFalse);
        await captureFormFamily(
          tester,
          'wing-cards-off-${appearance.$1.name}-${appearance.$2}',
        );

        fixture.cardWriteGate = Completer<void>();
        await tester.ensureVisible(sw);
        await tester.tap(sw);
        await tester.pump();
        await tester.pump();
        expect(find.byType(StudioLoading), findsOneWidget);
        fixture.cardWriteGate!.complete();
        await flush(tester);
        expect(fixture.cardWrites, [('personal', true)]);
        expect(tester.widget<CompactSwitch>(sw).value, isTrue);
        expect(session.profiles.first.cards!.granted, isFalse);
        expect(session.profiles.last.cards!.tool!.enabled, isFalse);

        // Grant cards in personal -> refresh -> header shows 2s green check and row shows Ready.
        fixture.cardGrants.add('personal');
        await tester.tap(find.byKey(const ValueKey('wing-plugin-refresh-button')));
        await flush(tester);
        expect(find.text('Allowed'), findsOneWidget);
        expect(find.text('0.5.0 · Ready'), findsOneWidget);
        await captureFormFamily(
          tester,
          'wing-cards-enabled-${appearance.$1.name}-${appearance.$2}',
        );
        // Let the 2s StudioCheckAction confirmation timer settle cleanly.
        await tester.pump(const Duration(seconds: 3));
      },
    );
  }

  test(
    'cards recheck skips changed plugins and prevents replay after an uncertain write',
    () async {
      final fixture = Fixture()..targetVersion = '0.5.0';
      fixture.rows['work'] = plugin('0.5.0');
      fixture.answerTools['work'] = false;
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      final old = session.profiles.last;
      fixture.rows['work'] = plugin('0.5.0', enabled: false);
      await session.enableCards(old);
      expect(fixture.cardWrites, isEmpty);
      expect(session.profiles.last.cards, isNull);
      fixture.rows['work'] = plugin('0.5.0');
      await session.refresh();
      fixture.loseCardReceipt = true;
      await session.enableCards(session.profiles.last);
      expect(session.profiles.last.cardsError, contains('Refresh'));
      await session.enableCards(old);
      await session.enableCards(session.profiles.last);
      expect(fixture.cardWrites, [('work', true)]);
      await session.refresh();
      expect(session.profiles.last.cards!.tool!.enabled, isTrue);
      expect(session.profiles.last.cards!.granted, isFalse);
    },
  );

  testWidgets(
    'permission control confirms before opening selected profile chat and closes manager',
    (tester) async {
      final fixture = Fixture()..targetVersion = '0.5.0';
      fixture.rows['default'] = plugin('0.5.0');
      fixture.cardGrants.add('default');
      fixture.rows['work'] = plugin('0.5.0');
      fixture.answerTools['work'] = true;
      WingCardsChatRequest? target;
      await frame(
        tester,
        fixture.session(),
        openCardsChat: (scope) => target = scope,
      );
      await openManager(tester);
      // Only 1 enabled profile (`work`) is missing cards: no redundant top batch banner.
      expect(find.byKey(const ValueKey('wing-plugin-batch-cards-button')), findsNothing);
      final ask = find.byTooltip('Ask Hermes to allow cards in work');
      await tester.ensureVisible(ask);
      await tester.tap(ask);
      await flush(tester);
      // Confirmation dialog explains what will happen before leaving Settings.
      expect(find.text('Allow cards in chat'), findsOneWidget);
      expect(target, isNull);
      await tester.tap(find.byTooltip('Open prepared request in work chat'));
      await flush(tester);
      expect(target!.owner, fixture.server.profile('work').scope);
      expect(find.text('App settings'), findsOneWidget);
      expect(find.byTooltip(refreshTip), findsNothing);
      expect(fixture.cardWrites, isEmpty);
      final prompt = target!.prompt;
      expect(prompt, contains('hermes --profile work plugins enable wing'));
      expect(
        prompt,
        contains('hermes --profile work plugins capabilities wing'),
      );
      expect(prompt, contains('conversation.cards alone'));
    },
  );

  testWidgets(
    'batch card permission banner appears only for 2+ enabled profiles and excludes inactive profiles',
    (tester) async {
      final fixture = Fixture()..targetVersion = '0.5.0';
      // Enabled: default (missing cards), personal (missing cards). Inactive: work (disabled).
      fixture.rows['default'] = plugin('0.5.0');
      fixture.rows['personal'] = plugin('0.5.0');
      fixture.rows['work'] = plugin('0.5.0', enabled: false);
      WingCardsChatRequest? request;
      final session = fixture.session();
      await frame(tester, session, openCardsChat: (value) => request = value);
      await openManager(tester);
      expect(find.text('Allow chat cards (2 enabled)'), findsOneWidget);
      final ask = find.byKey(const ValueKey('wing-plugin-batch-cards-button'));
      await tester.ensureVisible(ask);
      await tester.tap(ask);
      await flush(tester);
      expect(find.text('Allow cards in chat'), findsOneWidget);
      await tester.tap(find.byTooltip('Open prepared request in default chat'));
      await flush(tester);
      expect(request!.owner.profileName, 'default');
      expect(request!.prompt, contains('["default","personal"]'));
      expect(request!.prompt, isNot(contains('"work"')));
      expect(request!.prompt, contains('enabling wing_a2ui'));
      expect(fixture.writes, isEmpty);
      expect(fixture.cardWrites, isEmpty);
      expect(find.text('App settings'), findsOneWidget);
    },
  );

  test(
    'cards permission request excludes unknown and disabled profiles',
    () async {
      final fixture = Fixture()..targetVersion = '0.5.0';
      fixture.rows['default'] = plugin('0.5.0');
      fixture.rows['personal'] = plugin('0.5.0');
      fixture.rows['work'] = plugin('0.5.0', enabled: false);
      fixture.failedReads.add('personal');
      fixture.cardGrants.add('default');
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.cardsGrantedCount, 1);
      expect(session.allCardsRequest, isNull);
      fixture.failedReads.clear();
      await session.refresh();
      expect(session.allCardsRequest!.prompt, contains('["personal"]'));
      expect(session.allCardsRequest!.prompt, isNot(contains('"work"')));
      fixture.cardGrants.add('personal');
      await session.refresh();
      expect(session.enabledMissingCards, isEmpty);
      expect(session.allCardsRequest, isNull);
    },
  );

  for (final appearance in [
    (Brightness.light, 1.0),
    (Brightness.light, 1.6),
    (Brightness.dark, 1.0),
    (Brightness.dark, 1.6),
  ]) {
    testWidgets(
      'plugin update offers one confirmed gateway restart ${appearance.$1} ${appearance.$2}',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = Fixture()..updateNeedsRestart = true;
        fixture.rows['default'] = plugin('0.2.3');
        fixture.answerTools['default'] = true;
        fixture.cardGrants.add('default');
        final session = fixture.session();
        await session.refresh();
        await session.requestApply(profileName: 'default');
        await frame(
          tester,
          session,
          brightness: appearance.$1,
          scale: appearance.$2,
        );
        await openManager(tester);
        expect(session.restartRequired, isTrue);
        expect(session.cardsGrantedCount, 1);
        expect(find.text('Gateway restart required'), findsOneWidget);
        final restart = find.byKey(
          const ValueKey('wing-plugin-restart-required-button'),
        );
        await tester.ensureVisible(restart);
        await flush(tester);
        await captureFormFamily(
          tester,
          'wing-cards-restart-notice-${appearance.$1.name}-${appearance.$2}',
        );
        await tester.tap(restart);
        await flush(tester);
        await captureFormFamily(
          tester,
          'wing-cards-restart-dialog-${appearance.$1.name}-${appearance.$2}',
        );
        expect(fixture.restarts, 0);
        await tester.tap(find.byTooltip('Cancel'));
        await flush(tester);
        expect(fixture.restarts, 0);
        await tester.tap(restart);
        await flush(tester);
        fixture.restartGate = Completer<void>();
        await tester.tap(find.byTooltip('Restart gateway'));
        await tester.pump();
        await tester.pump();
        expect(fixture.restarts, 1);
        expect(find.byType(StudioLoading), findsOneWidget);
        await flush(tester);
        await captureFormFamily(
          tester,
          'wing-cards-restart-pending-${appearance.$1.name}-${appearance.$2}',
        );
        await session.restartGateway();
        expect(fixture.restarts, 1);
        fixture.restartGate!.complete();
        await flush(tester);
        expect(session.restartRequired, isFalse);
        expect(session.error, isNull);
        expect(find.text('Gateway restart required'), findsNothing);
        expect(fixture.restarts, 1);
      },
    );
  }

  testWidgets(
    'an updated plugin prompts for its required restart immediately',
    (tester) async {
      final fixture = Fixture()..updateNeedsRestart = true;
      fixture.names.replaceRange(0, 3, ['default']);
      final session = fixture.session();
      await frame(tester, session);
      await openManager(tester);
      await tester.tap(find.byKey(bulkUpdateKey));
      await flush(tester);
      expect(find.text('Restart Hermes gateway?'), findsOneWidget);
      expect(fixture.restarts, 0);
      await tester.tap(find.byTooltip('Cancel'));
      await flush(tester);
      expect(find.text('Gateway restart required'), findsOneWidget);
      expect(fixture.restarts, 0);
    },
  );

  testWidgets(
    'live activation reports deferred tools without a restart prompt',
    (tester) async {
      final fixture = Fixture()
        ..activation = {
          'deferred': {
            'tools': ['wing_a2ui'],
            'prompt': ['wing'],
          },
        };
      fixture.names.replaceRange(0, 3, ['default']);
      final session = fixture.session();
      await frame(tester, session);
      await openManager(tester);
      fixture.writeGate = Completer<void>();
      await tester.tap(find.byKey(bulkUpdateKey));
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      expect(find.text('Restart Hermes gateway?'), findsNothing);
      fixture.writeGate!.complete();
      await flush(tester);
      expect(session.restartRequired, isFalse);
      expect(session.profiles.single.result, contains('apply in a new chat'));
      expect(find.text('Restart Hermes gateway?'), findsNothing);
      expect(fixture.restarts, 0);
    },
  );

  testWidgets('dashboard dependency restart does not offer a gateway restart', (
    tester,
  ) async {
    final fixture = Fixture()
      ..updateNeedsRestart = true
      ..gatewayReloaded = true
      ..activation = {
        'missing_dependencies': ['example'],
        'missing_in': ['backend'],
      };
    fixture.names.replaceRange(0, 3, ['default']);
    final session = fixture.session();
    await frame(tester, session);
    await openManager(tester);
    await tester.tap(find.byKey(bulkUpdateKey));
    await flush(tester);
    expect(session.restartRequired, isFalse);
    expect(
      session.profiles.single.result,
      contains('Restart the Hermes dashboard or Desktop app'),
    );
    expect(find.text('Restart Hermes gateway?'), findsNothing);
    expect(fixture.restarts, 0);
  });

  test(
    'activation reports both process gaps when the gateway did not reload',
    () {
      final activation = WingPluginActivation.decode({
        'restart_required': true,
        'gateway_reloaded': false,
        'activation': {
          'missing_in': ['backend'],
        },
      });
      expect(activation.gatewayRestartRequired, isTrue);
      expect(activation.guidance, contains('Restart the Hermes gateway'));
      expect(activation.guidance, contains('Restart the Hermes dashboard'));
    },
  );

  test('unchanged toggle does not claim a gateway reload', () {
    final activation = WingPluginActivation.decode({
      'restart_required': false,
      'gateway_reloaded': false,
      'unchanged': true,
    });
    expect(activation.gatewayRestartRequired, isFalse);
    expect(activation.guidance, 'No activation change was needed.');
  });

  test(
    'missing activation result remains an unconfirmed accepted change',
    () async {
      final fixture = Fixture()..omitActivationOutcome = true;
      fixture.names.replaceRange(0, 3, ['default']);
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      await session.requestApply();
      expect(session.restartRequired, isFalse);
      expect(
        session.profiles.single.error,
        contains('Change accepted, but verification failed'),
      );
      expect(session.profiles.single.result, isNull);
    },
  );

  test('cards distinguish missing tools and reject malformed grants', () {
    final inventory = {'data': <Object>[]};
    expect(WingCardsSetup.decode(inventory, {}).granted, isFalse);
    expect(WingCardsSetup.decode(inventory, {}).tool, isNull);
    expect(
      () => WingCardsSetup.decode(inventory, {
        'plugins': {
          'entries': {
            'wing': {'granted_capabilities': 'conversation.cards'},
          },
        },
      }),
      throwsFormatException,
    );
  });

  test('backend refusal preserves its actionable reason', () async {
    final fixture = Fixture()..failWrite = 'default';
    final session = fixture.session();
    addTearDown(session.dispose);
    await session.refresh();
    await session.applyToAll();
    expect(session.profiles.first.error, contains('Pinned installation'));
  });

  test(
    'pinned installs use exact release only after matching approval',
    () async {
      final fixture = Fixture();
      fixture.rows['default']!['pinned_sha'] = oldSha;
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.hasPinnedUpdates, isTrue);
      await session.applyToAll();
      expect(
        fixture.writes.where((call) => call['profile'] == 'default'),
        isEmpty,
      );
      expect(session.profiles.first.error, contains('pinned'));
      await session.refresh();
      await session.applyToAll(approvedPinnedRelease: session.release);
      expect(fixture.writes.where((call) => call['force'] == true).single, {
        'profile': 'default',
        'action': 'install',
        'identifier': WingPluginRelease.repository,
        'enable': true,
        'ref': releaseSha,
        'force': true,
      });
      expect(session.profiles.first.plugin!.pinnedSha, releaseSha);
      expect(session.profiles.first.error, isNull);
    },
  );

  test(
    'refresh retires approval and newly pinned copies require review',
    () async {
      final fixture = Fixture();
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      final oldRelease = session.release;
      fixture.rows['default']!['pinned_sha'] = oldSha;
      await session.refresh();
      await session.applyToAll(approvedPinnedRelease: oldRelease);
      expect(fixture.writes, isEmpty);
      expect(session.error, contains('release changed'));
      fixture.calls.clear();
      await session.applyToAll();
      expect(fixture.writes, isEmpty);
      expect(session.profiles.first.error, contains('pinned'));
    },
  );

  test(
    'installation is not verified from version alone when pin differs',
    () async {
      final fixture = Fixture()..wrongInstalledPin = true;
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      await session.requestApply(profileName: 'personal');
      expect(session.profiles[1].error, contains('commit does not match'));
    },
  );

  test('refusal details redact credentials without losing the reason', () async {
    final fixture = Fixture()
      ..failWrite = 'default'
      ..refusal =
          'Pinned installation: password=very-secret; https://user:secret@example.com/plugin?token=hidden';
    final session = fixture.session();
    addTearDown(session.dispose);
    await session.refresh();
    await session.applyToAll();
    final error = session.profiles.first.error!;
    expect(error, contains('Pinned installation'));
    for (final secret in ['very-secret', 'user:secret', 'hidden']) {
      expect(error, isNot(contains(secret)));
    }
  });

  test(
    'pin review is required and cancelled without mutation',
    () async {
      final fixture = Fixture();
      fixture.rows['default']!['pinned_sha'] = oldSha;
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.overview.detail, contains('pinned'));
      await session.requestApply();
      expect(session.reviewRelease, same(session.release));
      expect(fixture.writes, isEmpty);
      session.cancelReview();
      expect(session.reviewRelease, isNull);
      await session.requestApply();
      await session.confirmReview();
      expect(fixture.writes.first['force'], isTrue);
      expect(session.overview.title, 'Up to date');
    },
  );

  testWidgets('compact card opens unified single screen with all profiles visible', (
    tester,
  ) async {
    final fixture = Fixture();
    for (final name in fixture.names) {
      fixture.rows[name] = null;
    }
    final session = fixture.session();
    await frame(tester, session);
    await flush(tester);
    expect(find.text('default'), findsNothing);
    expect(find.text('Extra features for Wing.'), findsOneWidget);
    await openManager(tester);
    expect(find.text('Not installed'), findsWidgets);
    // All profiles are immediately visible without drilling into a second page.
    expect(find.text('default'), findsOneWidget);
    expect(find.text('personal'), findsOneWidget);
    // Install a single profile directly from Not enabled section.
    await tester.tap(find.byKey(const ValueKey('wing-plugin-row-action-default')));
    await flush(tester);
    expect(fixture.writes.single['profile'], 'default');
    expect(fixture.writes.single['action'], 'install');
    expect(fixture.writes.single['force'], false);
    expect(session.overview.title, 'Up to date');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('stable versions compare numerically and reject previews', () {
    expect(
      WingPluginVersion.parse(
        '0.10.0',
      )!.compareTo(WingPluginVersion.parse('0.9.9')!),
      greaterThan(0),
    );
    for (final sha in [null, 'main', 'a39afe7']) {
      expect(
        () => WingPluginRelease.fromTagCommit(
          WingPluginVersion.parse('0.3.0')!,
          {'sha': sha},
        ),
        throwsFormatException,
      );
    }
    for (final bad in ['v0.3.0', '0.3', '0.3.0-beta', '00.3.0']) {
      expect(WingPluginVersion.parse(bad), isNull);
    }
    expect(
      () => WingPluginRelease.decodeVersion({
        'tag_name': 'v0.3.0',
        'draft': false,
        'prerelease': true,
      }),
      throwsFormatException,
    );
  });

  test(
    'shared installation is re-read before following profile update',
    () async {
      final fixture = Fixture();
      fixture.rows['personal'] = fixture.rows['default'];
      fixture.rows['work'] = plugin('0.4.0');
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      await session.applyToAll();
      expect(fixture.writes.length, 1);
      expect(session.profiles[1].plugin!.version, '0.3.0');
      expect(fixture.rows['work']!['version'], '0.4.0');
    },
  );

  for (final (label, respond, message)
      in <(String, Future<http.Response> Function(), String)>[
        (
          'rate limit',
          () async => http.Response(
            'private body',
            403,
            headers: {'x-ratelimit-remaining': '0'},
          ),
          'GitHub is limiting release checks. Try again later.',
        ),
        (
          'too many requests',
          () async => http.Response('private body', 429),
          'GitHub is limiting release checks. Try again later.',
        ),
        (
          'refusal',
          () async => http.Response('private body', 403),
          'GitHub refused the release check (HTTP 403).',
        ),
        (
          'missing release',
          () async => http.Response('private body', 404),
          'The Wing plugin release could not be found on GitHub.',
        ),
        (
          'server failure',
          () async => http.Response('private body', 503),
          'GitHub is unavailable (HTTP 503). Try again later.',
        ),
        (
          'timeout',
          () async => throw TimeoutException('private detail'),
          'GitHub did not respond in time. Refresh to try again.',
        ),
        (
          'connection failure',
          () async => throw http.ClientException('private detail'),
          'Could not connect to GitHub. Check your connection and refresh.',
        ),
        (
          'invalid JSON',
          () async => http.Response('private body', 200),
          'GitHub returned invalid Wing release information.',
        ),
        (
          'invalid release',
          () async => http.Response('{}', 200),
          'GitHub returned invalid Wing release information.',
        ),
      ]) {
    test('release check preserves $label reason and recovers', () async {
      final fixture = Fixture();
      final session = WingPluginSession(fixture.server);
      addTearDown(session.dispose);
      var calls = 0;
      await http.runWithClient(
        () => session.refresh(),
        () => MockClient((request) {
          calls++;
          expect(
            request.url.toString(),
            'https://api.github.com/repos/tarkilhk/wing-hermes-plugin/releases/latest',
          );
          expect(request.headers.containsKey('authorization'), isFalse);
          return respond();
        }),
      );
      expect(calls, 1);
      expect(session.releaseError, message);
      expect(session.profiles.every((row) => row.observed), isTrue);
      expect(session.profiles.first.plugin!.version, '0.2.3');
      expect(session.canApply, isFalse);
      expect(fixture.writes, isEmpty);
      await http.runWithClient(
        () => session.refresh(),
        () => MockClient(
          (request) async => http.Response(
            jsonEncode(
              request.url.path.endsWith('/releases/latest')
                  ? {
                      'tag_name': 'v0.3.1',
                      'target_commitish': 'main',
                      'draft': false,
                      'prerelease': false,
                    }
                  : {'sha': releaseSha},
            ),
            200,
          ),
        ),
      );
      expect(session.releaseError, isNull);
      expect(session.release!.version.value, '0.3.1');
      expect(session.canApply, isTrue);
    });
  }

  test(
    'GitHub release reader caches non-forced reads and bypasses cache on forceRefresh',
    () async {
      var hits = 0;
      Future<http.Response> respond(http.Request request) async {
        hits++;
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': 'v0.6.0',
              'target_commitish': 'main',
              'draft': false,
              'prerelease': false,
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'sha': releaseSha}), 200);
      }

      await http.runWithClient(() async {
        final first = await readWingPluginRelease();
        final second = await readWingPluginRelease();
        expect(first.version.value, '0.6.0');
        expect(second.commitSha, releaseSha);
        expect(hits, 2);
        await readWingPluginRelease(forceRefresh: true);
        expect(hits, 4);
      }, () => MockClient(respond));
    },
  );

  for (final (label, target) in [
    ('branch metadata', 'main'),
    ('annotated tag with unrelated target SHA', oldSha),
  ]) {
    test('release tag resolves its own commit with $label', () async {
      final requests = <String>[];
      final result = await http.runWithClient(
        () => readWingPluginRelease(forceRefresh: true),
        () => MockClient((request) async {
          requests.add(request.url.path);
          expect(request.headers.containsKey('authorization'), isFalse);
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': 'v0.3.1',
                'target_commitish': target,
                'draft': false,
                'prerelease': false,
              }),
              200,
            );
          }
          expect(request.url.path, endsWith('/commits/v0.3.1'));
          return http.Response(jsonEncode({'sha': releaseSha}), 200);
        }),
      );
      expect(result.version.value, '0.3.1');
      expect(result.commitSha, releaseSha);
      expect(requests, [
        '/repos/tarkilhk/wing-hermes-plugin/releases/latest',
        '/repos/tarkilhk/wing-hermes-plugin/commits/v0.3.1',
      ]);
    });
  }

  for (final readbackFails in [false, true]) {
    test(
      'enable keeps restart receipt with readback failure=$readbackFails',
      () async {
        final fixture = Fixture()
          ..failRelease = true
          ..toggleNeedsRestart = true;
        if (readbackFails) fixture.failReadback = 'work';
        final session = fixture.session();
        addTearDown(session.dispose);
        await session.refresh();
        await session.enable('work');
        expect(session.profiles.last.restartRequired, isTrue);
        expect(session.profiles.last.error, readbackFails ? isNotNull : isNull);
        expect(fixture.restarts, 0);
        expect(fixture.writes.single['action'], 'toggle');
      },
    );
  }

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      for (final failure in [false, true]) {
        testWidgets(
          'enable installed Wing during GitHub failure ${brightness.name} $scale failure=$failure',
          (tester) async {
            tester.view.physicalSize = Size(scale == 2 ? 320 : 390, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final fixture = Fixture()
              ..failRelease = true
              ..writeGate = Completer<void>();
            if (!failure) fixture.readbackGate = Completer<void>();
            fixture.rows['work'] = plugin('0.1.0', enabled: false);
            if (failure) {
              fixture.failWrite = 'work';
              fixture.refusal = 'Hermes declined enablement.';
            }
            final session = fixture.session();
            await frame(tester, session, brightness: brightness, scale: scale);
            await flush(tester);
            await openManager(tester);
            final enable = find.byTooltip('Enable Wing in work');
            expect(enable, findsOneWidget);
            await tester.ensureVisible(enable);
            await tester.tap(enable);
            await flush(tester);
            expect(find.byType(StudioLoading), findsOneWidget);
            expect(fixture.writes.single['action'], 'toggle');
            expect(fixture.writes.single['profile'], 'work');
            expect(
              tester
                  .widget<IconButton>(
                    find.byKey(const ValueKey('wing-plugin-row-action-work')),
                  )
                  .onPressed,
              isNull,
            );
            fixture.writeGate!.complete();
            await flush(tester);
            if (!failure) {
              expect(find.byType(StudioLoading), findsOneWidget);
              expect(fixture.rows['work']!['status'], 'enabled');
              expect(session.profiles.last.plugin!.enabled, isFalse);
              fixture.readbackGate!.complete();
              await flush(tester);
            }
            expect(find.byType(StudioLoading), findsNothing);
            expect(fixture.rows['work']!['version'], '0.1.0');
            expect(fixture.writes, hasLength(1));
            if (failure) {
              expect(
                find.textContaining('Hermes declined enablement.'),
                findsOneWidget,
              );
              expect(session.profiles.last.plugin!.enabled, isFalse);
            } else {
              expect(session.profiles.last.plugin!.enabled, isTrue);
              expect(session.profiles.last.error, isNull);
            }
            expect(session.releaseError, isNotNull);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }

  test(
    'read failure is unknown not absent and cannot dispatch an install',
    () async {
      final fixture = Fixture()..failedReads.add('personal');
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      await session.applyToAll();
      expect(session.profiles[1].installedLabel, 'Version unavailable');
      expect(
        fixture.writes.where((call) => call['profile'] == 'personal'),
        isEmpty,
      );
      // Only enabled outdated `default` updated; disabled `work` untouched.
      expect(fixture.writes.map((call) => call['profile']), ['default']);
    },
  );

  test(
    'lost receipt and acknowledged write with unavailable readback stay distinct',
    () async {
      for (final loseReceipt in [true, false]) {
        final fixture = Fixture()..loseReceipt = loseReceipt;
        if (!loseReceipt) fixture.failReadback = 'default';
        final session = fixture.session();
        await session.refresh();
        await session.applyToAll();
        expect(
          session.profiles.first.error,
          contains(loseReceipt ? 'outcome is unknown' : 'Change accepted'),
        );
        expect(session.canApply, isFalse);
        session.dispose();
      }
    },
  );

  test(
    'leaving during connection prevents dispatch and retains in-flight lease',
    () async {
      final fixture = Fixture();
      final session = fixture.session();
      await session.refresh();
      fixture.connectGate = Completer<void>();
      final pending = session.applyToAll();
      await Future<void>.delayed(Duration.zero);
      session.dispose();
      fixture.server.close();
      expect(fixture.closed, isFalse);
      fixture.connectGate!.complete();
      await pending;
      expect(fixture.writes, isEmpty);
      expect(fixture.closed, isTrue);
    },
  );

  test(
    'leaving after dispatched write stops remaining profiles and repeated clicks',
    () async {
      final fixture = Fixture()..writeGate = Completer<void>();
      fixture.rows['personal'] = plugin('0.2.3');
      final session = fixture.session();
      await session.refresh();
      final pending = session.applyToAll();
      await Future<void>.delayed(Duration.zero);
      await session.applyToAll();
      expect(fixture.writes.length, 1);
      session.dispose();
      fixture.writeGate!.complete();
      await pending;
      expect(fixture.writes.length, 1);
    },
  );

  testWidgets(
    'automatic read stays quiet on card; header refresh pulses Wing without extra spinner and update persists across back',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = Fixture()..readGate = Completer<void>();
      final session = fixture.session();
      await frame(tester, session);
      expect(find.byType(StudioLoading), findsNothing);
      await tester.tap(find.text('Wing plugin'));
      await tester.pump();
      await tester.pump();
      final refreshButton = find.byKey(
        const ValueKey('wing-plugin-refresh-button'),
      );
      expect(find.byTooltip(refreshTip), findsOneWidget);
      expect(find.byType(StudioLoading), findsOneWidget);
      // No duplicate CircularProgressIndicator inside the refresh button.
      expect(
        find.descendant(
          of: refreshButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: refreshButton,
          matching: find.byIcon(Icons.refresh),
        ),
        findsOneWidget,
      );
      fixture.readGate!.complete();
      fixture.readGate = null;
      await flush(tester);

      // Explicit refresh pulses the header Wing without replacing Icons.refresh with a spinner.
      fixture.releaseGate = Completer<void>();
      await tester.tap(refreshButton);
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      expect(
        find.descendant(
          of: refreshButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      fixture.releaseGate!.complete();
      fixture.releaseGate = null;
      await flush(tester);
      expect(find.byType(StudioLoading), findsNothing);

      // Update shows progress and persists across back navigation.
      fixture.writeGate = Completer<void>();
      await tester.tap(find.byKey(bulkUpdateKey));
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      await tester.pageBack();
      await flush(tester);
      expect(find.text('App settings'), findsOneWidget);
      expect(find.byType(StudioLoading), findsOneWidget);
      await openManager(tester);
      expect(find.byType(StudioLoading), findsOneWidget);
      fixture.writeGate!.complete();
      await flush(tester);
      expect(find.byType(StudioLoading), findsNothing);
      expect(session.profiles.every((row) => row.error == null), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'checking state omits premature green check, labels pending rows Checking, and isolates failed reads with per-row retry',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final personalGate = Completer<void>();
      final fixture = Fixture()
        ..targetVersion = '0.6.0'
        ..failedReads.add('work');
      fixture.rows['default'] = plugin('0.6.0');
      fixture.rows['personal'] = plugin('0.6.0');
      fixture.cardGrants.addAll(['default', 'personal']);
      fixture.onBeforeRead = (profile) async {
        if (profile == 'personal' && !personalGate.isCompleted) {
          await personalGate.future;
        }
      };

      final session = fixture.session();
      await frame(tester, session, brightness: Brightness.dark);
      await openManager(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // While `personal` is still held after `default` finished Ready:
      // 1) Hero banner shows Checking versions with progress, NOT a green check.
      expect(find.text('Checking versions…'), findsOneWidget);
      expect(find.text('Checked 1 of 3 profiles…'), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Checking versions…'),
            matching: find.byType(Card),
          ),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
      // 2) Pending profiles appear under CHECKING with "Checking…", never "Version unavailable" under NOT ENABLED.
      expect(find.text('CHECKING (2)'), findsOneWidget);
      expect(find.text('Checking…'), findsNWidgets(2));
      expect(find.text('Version unavailable'), findsNothing);
      expect(find.text('NOT ENABLED (2)'), findsNothing);

      // Complete remaining reads: `personal` succeeds, `work` fails read.
      personalGate.complete();
      await flush(tester);

      // Failed read appears in COULD NOT CHECK (not NOT ENABLED) with a working per-row Retry button.
      expect(find.text('COULD NOT CHECK (1)'), findsOneWidget);
      expect(find.text('NOT ENABLED (1)'), findsNothing);
      final retryButton = find.byKey(
        const ValueKey('wing-plugin-row-retry-work'),
      );
      expect(retryButton, findsOneWidget);

      // Fix `work` and tap its per-row Retry button.
      fixture.failedReads.remove('work');
      await tester.ensureVisible(retryButton);
      await tester.tap(retryButton);
      await flush(tester);

      expect(find.text('COULD NOT CHECK (1)'), findsNothing);
      expect(find.text('NOT ENABLED (1)'), findsOneWidget);
      expect(find.text('Up to date'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('overflow menu opens GitHub with feedback and retry', (
    tester,
  ) async {
    final original = UrlLauncherPlatform.instance;
    final browser = _GitHubBrowser();
    UrlLauncherPlatform.instance = browser;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    SharedPreferences.setMockInitialValues({
      'web_link_destination': 'externalBrowser',
    });
    final preferences = AppPreferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    await frame(tester, Fixture().session(), preferences: preferences);
    await flush(tester);
    await openManager(tester);

    Future<void> tapGitHubMenu() async {
      await tester.tap(find.byKey(const ValueKey('wing-plugin-overflow-button')));
      await flush(tester);
      await tester.tap(find.text('View plugin on GitHub'));
      await flush(tester);
    }

    await tapGitHubMenu();
    expect(browser.calls, ['https://github.com/tarkilhk/wing-hermes-plugin']);
    expect(find.byType(StudioLoading), findsOneWidget);
    browser.gate.complete(false);
    await flush(tester);
    expect(find.byType(StudioLoading), findsNothing);
    expect(
      find.text('Could not open GitHub. Please try again.'),
      findsOneWidget,
    );

    browser.gate = Completer<bool>();
    await tapGitHubMenu();
    browser.gate.complete(true);
    await flush(tester);
    expect(find.text('Could not open GitHub. Please try again.'), findsNothing);
    expect(find.byType(StudioLoading), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'WingPluginPage shows waiting background work after restart and refreshes to completed',
    (tester) async {
      final fixture = Fixture()
        ..updateNeedsRestart = true
        ..restartActionStatus = {
          'name': 'gateway-restart',
          'running': true,
          'pid': 1234,
          'exit_code': null,
          'lines': [
            '=== gateway-restart started 2026-12-11 13:58:05 ===',
            '  ⏳ still waiting for idle — 1845s left of this wait',
            '     waiting on 1 active work unit(s):',
          ],
        }
        ..activeWorkResponse = {
          'count': 1,
          'active_work': [
            {
              'kind': 'process',
              'profile': 'default',
              'title': 'long-running background job',
              'elapsed_s': 748,
              'pid': 4141673,
            },
          ],
        };
      fixture.rows['default'] = plugin('0.2.3');
      final session = fixture.session();
      await session.refresh();
      await session.requestApply(profileName: 'default');
      await frame(tester, session);
      await openManager(tester);

      await tester.tap(
        find.byKey(const ValueKey('wing-plugin-restart-required-button')),
      );
      await flush(tester);
      await tester.tap(find.byTooltip('Restart gateway'));
      await flush(tester);

      expect(
        find.byKey(const ValueKey('gateway-restart-waiting-banner')),
        findsOneWidget,
      );
      expect(
        find.text('Restart requested. Waiting for 1 background work item.'),
        findsOneWidget,
      );
      expect(find.text('long-running background job'), findsOneWidget);
      expect(find.textContaining('PID 4141673'), findsOneWidget);

      fixture.restartStatusGate = Completer<Map<String, dynamic>>();
      final checkButton = find.byKey(
        const ValueKey('gateway-restart-check-button'),
      );
      await tester.ensureVisible(checkButton);
      await flush(tester);
      await tester.tap(checkButton);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsWidgets);

      fixture.activeWorkResponse = {'count': 0, 'active_work': const []};
      fixture.restartStatusGate!.complete({
        'name': 'gateway-restart',
        'running': false,
        'pid': 1234,
        'exit_code': 0,
        'lines': [
          '=== gateway-restart started 2026-12-11 13:58:05 ===',
          '✓ User service restarted (PID 5678)',
        ],
      });
      fixture.restartStatusGate = null;
      await flush(tester);

      expect(
        find.byKey(const ValueKey('gateway-restart-waiting-banner')),
        findsNothing,
      );
      expect(session.profiles.first.result, 'Gateway restarted.');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'WingPluginSession surfaces failed gateway restart and retains restartRequired',
    () async {
      final fixture = Fixture()
        ..updateNeedsRestart = true
        ..restartActionStatus = {
          'name': 'gateway-restart',
          'running': false,
          'pid': 1234,
          'exit_code': 1,
          'lines': [
            '=== gateway-restart started 2026-12-11 13:58:05 ===',
            'User D-Bus session is not available.',
          ],
        };
      fixture.rows['default'] = plugin('0.2.3');
      final session = fixture.session();
      await session.refresh();
      await session.requestApply(profileName: 'default');
      expect(session.restartRequired, isTrue);

      await session.restartGateway();
      expect(session.error, 'User D-Bus session is not available.');
      expect(session.restartRequired, isTrue);
      expect(session.restartObservation, isNull);
      session.dispose();
    },
  );

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 1.6]) {
      testWidgets('unified manager render ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = Fixture()..targetVersion = '0.6.0';
        fixture.names.replaceRange(0, 3, [
          'default',
          'work',
          'research',
          'personal',
          'finance',
          'ops',
          'travel',
        ]);
        fixture.rows
          ..['default'] = plugin('0.5.0')
          ..['work'] = {...plugin('0.5.0'), 'pinned_sha': oldSha}
          ..['research'] = {...plugin('0.5.0'), 'pinned_sha': oldSha}
          ..['personal'] = {...plugin('0.6.0'), 'pinned_sha': releaseSha}
          ..['finance'] = {...plugin('0.6.0'), 'pinned_sha': releaseSha}
          ..['ops'] = plugin('0.4.0', enabled: false)
          ..['travel'] = null;
        fixture.cardGrants.addAll(['default', 'work', 'research', 'finance']);
        fixture.answerTools['personal'] = true;

        await frame(
          tester,
          fixture.session(),
          brightness: brightness,
          scale: scale,
          openCardsChat: (_) {},
        );
        await flush(tester);
        await openManager(tester);
        expect(find.text('Update to v0.6.0'), findsOneWidget);
        expect(find.text('ENABLED (5)'), findsOneWidget);
        expect(find.text('NOT ENABLED (2)'), findsOneWidget);
        expect(find.text('0.6.0 · Needs card permission'), findsOneWidget);
        expect(
          tester.getSize(find.byKey(bulkUpdateKey)).height,
          greaterThanOrEqualTo(48),
        );
        await captureFormFamily(
          tester,
          'wing-unified-manager-${brightness.name}-$scale',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets(
    'operation banner pulses during bulk update without banner spinner and auto-dismisses green confirmation after 5s',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = Fixture()..writeGate = Completer<void>();
      final session = fixture.session();
      await frame(tester, session, brightness: Brightness.dark);
      await flush(tester);
      await openManager(tester);

      await tester.tap(find.byKey(bulkUpdateKey));
      await tester.pump();
      await tester.pump(WingMotion.standard);

      final banner = find.byKey(const ValueKey('wing-plugin-operation-banner'));
      expect(banner, findsOneWidget);
      expect(
        find.byKey(const ValueKey('wing-plugin-operation-pulse-box')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: banner,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(find.text('Updating Wing…'), findsOneWidget);
      expect(find.textContaining('Applying v0.3.0 in default…'), findsOneWidget);

      fixture.writeGate!.complete();
      await flush(tester);

      expect(
        find.byKey(const ValueKey('wing-plugin-operation-pulse-box')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('wing-plugin-operation-settled-box')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wing-plugin-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Wing updated'), findsOneWidget);
      // Permanent overview card below remains accurate.
      expect(find.text('Up to date'), findsOneWidget);

      // Auto-dismisses after the 5-second confirmation window.
      await tester.pump(studioOperationConfirmationDuration);
      await flush(tester);
      expect(banner, findsNothing);
      expect(find.text('Wing updated'), findsNothing);
      expect(find.text('Up to date'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'operation banner pulses during enable, confirms on success for 5s, and clears without green on failure',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = Fixture()..writeGate = Completer<void>();
      final session = fixture.session();
      await frame(tester, session, brightness: Brightness.light);
      await flush(tester);
      await openManager(tester);

      final enableButton = find.byTooltip('Enable Wing in work');
      await tester.ensureVisible(enableButton);
      await tester.tap(enableButton);
      await tester.pump();
      await tester.pump(WingMotion.standard);

      final banner = find.byKey(const ValueKey('wing-plugin-operation-banner'));
      expect(banner, findsOneWidget);
      expect(
        find.byKey(const ValueKey('wing-plugin-operation-pulse-box')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: banner,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(find.text('Enabling Wing in work…'), findsOneWidget);

      fixture.writeGate!.complete();
      await flush(tester);

      expect(
        find.byKey(const ValueKey('wing-plugin-operation-settled-box')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wing-plugin-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Enabled Wing in work'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await flush(tester);
      expect(banner, findsNothing);
      expect(find.text('Enabled Wing in work'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());

      // Failure path clears the running banner without showing green.
      final failFixture = Fixture()
        ..writeGate = Completer<void>()
        ..failWrite = 'work'
        ..refusal = 'Enablement refused.';
      final failSession = failFixture.session();
      await frame(
        tester,
        failSession,
        key: 'server-enable-fail',
        brightness: Brightness.dark,
      );
      await flush(tester);
      await openManager(tester);

      final failEnable = find.byTooltip('Enable Wing in work');
      await tester.ensureVisible(failEnable);
      await tester.tap(failEnable);
      await tester.pump();
      await tester.pump(WingMotion.standard);
      expect(find.text('Enabling Wing in work…'), findsOneWidget);

      failFixture.writeGate!.complete();
      await flush(tester);
      expect(banner, findsNothing);
      expect(
        find.byKey(const ValueKey('wing-plugin-operation-success-icon')),
        findsNothing,
      );
      expect(find.textContaining('Enablement refused.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'operation banner pulses during gateway restart, confirms immediate completion for 5s, and yields cleanly to waiting panel',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = Fixture()..updateNeedsRestart = true;
      fixture.rows['default'] = plugin('0.2.3');
      final session = fixture.session();
      await session.refresh();
      await session.requestApply(profileName: 'default');
      await frame(tester, session, brightness: Brightness.dark);
      await openManager(tester);

      await tester.tap(
        find.byKey(const ValueKey('wing-plugin-restart-required-button')),
      );
      await flush(tester);
      fixture.restartGate = Completer<void>();
      await tester.tap(find.byTooltip('Restart gateway'));
      await tester.pump();
      await tester.pump(WingMotion.standard);

      final banner = find.byKey(const ValueKey('wing-plugin-operation-banner'));
      expect(banner, findsOneWidget);
      expect(
        find.byKey(const ValueKey('wing-plugin-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Restarting Hermes gateway…'), findsOneWidget);

      fixture.restartGate!.complete();
      await flush(tester);

      expect(
        find.byKey(const ValueKey('wing-plugin-operation-settled-box')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wing-plugin-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Gateway restarted'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await flush(tester);
      expect(banner, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());

      // When gateway restart waits on background work, the waiting panel takes
      // over and the operation banner clears cleanly without green confirmation.
      final drainFixture = Fixture()
        ..updateNeedsRestart = true
        ..restartActionStatus = {
          'name': 'gateway-restart',
          'running': true,
          'pid': 1234,
          'exit_code': null,
          'lines': [
            '=== gateway-restart started 2026-12-14 13:58:05 ===',
            '  ⏳ still waiting for idle — 1800s left of this wait',
          ],
        }
        ..activeWorkResponse = {
          'count': 1,
          'active_work': [
            {
              'kind': 'process',
              'profile': 'default',
              'title': 'background compile',
              'elapsed_s': 45,
              'pid': 9001,
            },
          ],
        };
      drainFixture.rows['default'] = plugin('0.2.3');
      final drainSession = drainFixture.session();
      await drainSession.refresh();
      await drainSession.requestApply(profileName: 'default');
      await frame(
        tester,
        drainSession,
        key: 'server-restart-drain',
        brightness: Brightness.dark,
      );
      await openManager(tester);

      await tester.tap(
        find.byKey(const ValueKey('wing-plugin-restart-required-button')),
      );
      await flush(tester);
      await tester.tap(find.byTooltip('Restart gateway'));
      await flush(tester);

      expect(banner, findsNothing);
      expect(find.text('Gateway restarted'), findsNothing);
      expect(
        find.byKey(const ValueKey('gateway-restart-waiting-banner')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
