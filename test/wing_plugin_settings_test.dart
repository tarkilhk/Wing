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
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'package:wing/core/widgets/web_link_scope.dart';
import 'package:wing/core/widgets/wing_plugin_settings_card.dart';
import 'support/form_family_capture.dart';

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
  final cardWrites = <String>[];
  Completer<void>? cardWriteGate;
  bool loseCardReceipt = false;
  bool updateNeedsRestart = false;
  bool toggleNeedsRestart = false;
  bool? gatewayReloaded;
  Map<String, dynamic>? activation, updateReceipt, toggleReceipt;
  bool omitActivationOutcome = false;
  int restarts = 0;
  Completer<void>? restartGate;
  Map<String, dynamic>? restartActionStatus;
  Map<String, dynamic>? activeWorkResponse;
  Completer<Map<String, dynamic>>? restartStatusGate;
  String? failWrite, failReadback, refuseUpdate;
  String refusal = 'Pinned installation';
  Completer<void>? readGate, writeGate, connectGate, releaseGate, readbackGate;
  Object? releaseFailure;
  bool failRelease = false, loseReceipt = false, closed = false;
  bool failDiscovery = false;
  bool wrongInstalledPin = false;
  final gateways = <String, ProfileGateway>{};
  late final AdministrationRepository server = AdministrationRepository(
    connectionId: 'fixture',
    connectionIdentity: 'fixture-backend',
    connectionLabel: 'Home Hermes',
    request: (_, endpoint, query, _) async {
      final name = query['profile'];
      if (endpoint == 'tools/toolsets') {
        return {
          'data': [
            if (answerTools.containsKey(name))
              {
                'name': 'wing_answers',
                'enabled': answerTools[name],
                'configured': true,
                'platform': 'cli',
              },
          ],
        };
      }
      if (endpoint == 'config') {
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
        if (failDiscovery) throw StateError('Profiles unavailable');
        return {
          'profiles': [
            for (final name in names) {'name': name},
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
          expect(endpoint, 'tools/toolsets/wing_answers?profile=$name');
          expect(body, {'enabled': true});
          expect(active(), isTrue);
          dispatched();
          cardWrites.add(name);
          await cardWriteGate?.future;
          answerTools[name] = true;
          if (loseCardReceipt) throw StateError('Lost receipt');
          return {
            'ok': true,
            'enabled': true,
            'name': 'wing_answers',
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
          }
          await writeGate?.future;
          if (failWrite == name) {
            throw JsonRpcError(method, refusal, code: 4021);
          }
          if (action == 'update' && refuseUpdate == name) {
            return {
              'ok': false,
              'consent_required': true,
              'error': 'New capabilities need review.',
              'delta_lines': ['Adds email draft tools.'],
            };
          }
          if (action == 'install') {
            expect(params, {
              'profile': name,
              'action': 'install',
              'identifier': WingPluginRelease.repository,
              'enable': true,
              'ref': releaseSha,
              'force': rows[name]?['pinned_sha'] != null,
            });
            rows[name] = {
              ...plugin('0.3.0'),
              'pinned_sha': wrongInstalledPin ? oldSha : releaseSha,
            };
            return {
              'ok': true,
              'plugin_name': 'wing',
              'enabled': true,
              'restart_required': false,
              if (!omitActivationOutcome)
                'gateway_reloaded': gatewayReloaded ?? true,
              'activation': activation,
            };
          }
          if (action == 'update') {
            expect(params, {
              'profile': name,
              'action': 'update',
              'name': 'wing',
            });
            rows[name]!['version'] = '0.3.0';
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
      return release();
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
                  WingPluginSettingsCard(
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

const refresh = 'Refresh Wing plugin versions';
const apply = 'Install or update Wing in all profiles';

void main() {
  setUpAll(loadFormFamilyFonts);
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
          final session = fixture.session();
          await frame(tester, session, brightness: brightness, scale: scale);
          await flush(tester);
          await openManager(tester);
          final action = find.byTooltip(apply);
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
          expect(fixture.writes.map((call) => call['profile']), [
            'personal',
            'work',
          ]);
          expect(session.profiles.first.error, isNotNull);
          expect(
            session.profiles.skip(1).every((row) => row.result != null),
            isTrue,
          );
          if (find.text('Restart Hermes gateway?').evaluate().isNotEmpty) {
            await tester.tap(find.byTooltip('Cancel'));
            await flush(tester);
          }
          await tester.ensureVisible(find.text('Profiles'));
          await tester.tap(find.text('Profiles'));
          await tester.pumpAndSettle();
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
      'cards setup checks permission and enables only one profile ${appearance.$1} ${appearance.$2}',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = Fixture()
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
        );
        await openManager(tester);
        await tester.ensureVisible(find.text('Profiles'));
        await tester.tap(find.text('Profiles'));
        await flush(tester);
        expect(fixture.cardWrites, isEmpty);
        final button = find.byTooltip('Enable answers toolset in personal');
        await tester.ensureVisible(button);
        expect(find.text('Answers toolset is off'), findsWidgets);
        expect(
          find.byTooltip('Ask Hermes to enable cards in personal'),
          findsOneWidget,
        );
        await captureFormFamily(
          tester,
          'wing-cards-off-${appearance.$1.name}-${appearance.$2}',
        );
        fixture.cardWriteGate = Completer<void>();
        await tester.tap(button);
        await tester.pump();
        await tester.pump();
        expect(find.byType(StudioLoading), findsOneWidget);
        fixture.cardWriteGate!.complete();
        await flush(tester);
        expect(fixture.cardWrites, ['personal']);
        expect(find.text('Answers toolset is on'), findsOneWidget);
        expect(session.profiles.first.cards!.granted, isFalse);
        expect(session.profiles.last.cards!.tool!.enabled, isFalse);
        fixture.cardGrants.add('personal');
        await tester.tap(find.byTooltip(refresh));
        await flush(tester);
        expect(
          find.text('Answers toolset on · Cards permission granted'),
          findsOneWidget,
        );
        expect(
          find.byTooltip('Ask Hermes to enable cards in personal'),
          findsNothing,
        );
        await captureFormFamily(
          tester,
          'wing-cards-enabled-${appearance.$1.name}-${appearance.$2}',
        );
      },
    );
  }
  test(
    'cards recheck skips changed plugins and prevents replay after an uncertain write',
    () async {
      final fixture = Fixture();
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
      expect(fixture.cardWrites, ['work']);
      await session.refresh();
      expect(session.profiles.last.cards!.tool!.enabled, isTrue);
      expect(session.profiles.last.cards!.granted, isFalse);
    },
  );
  testWidgets(
    'permission control opens the selected profile and closes setup pages',
    (tester) async {
      final fixture = Fixture();
      fixture.rows['work'] = plugin('0.5.0');
      fixture.answerTools['work'] = true;
      WingCardsChatRequest? target;
      await frame(
        tester,
        fixture.session(),
        openCardsChat: (scope) => target = scope,
      );
      await openManager(tester);
      await tester.ensureVisible(find.text('Profiles'));
      await tester.tap(find.text('Profiles'));
      await flush(tester);
      final ask = find.byTooltip('Ask Hermes to enable cards in work');
      await tester.ensureVisible(ask);
      await tester.tap(ask);
      await flush(tester);
      expect(target!.owner, fixture.server.profile('work').scope);
      expect(find.text('App settings'), findsOneWidget);
      expect(find.byTooltip(refresh), findsNothing);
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
    'overview counts grants and asks default for verified missing profiles',
    (tester) async {
      final fixture = Fixture();
      fixture.cardGrants.add('work');
      WingCardsChatRequest? request;
      final session = fixture.session();
      await frame(tester, session, openCardsChat: (value) => request = value);
      await openManager(tester);
      expect(find.text('1 of 3 profiles enabled'), findsOneWidget);
      final ask = find.byTooltip(
        'Ask default to enable cards in missing profiles',
      );
      await tester.ensureVisible(ask);
      await captureFormFamily(tester, 'wing-cards-overview-partial');
      await tester.tap(ask);
      await flush(tester);
      expect(request!.owner.profileName, 'default');
      expect(request!.prompt, contains('["default","personal"]'));
      expect(request!.prompt, isNot(contains('"work"')));
      expect(request!.prompt, contains('enabling wing_answers'));
      expect(fixture.writes, isEmpty);
      expect(fixture.cardWrites, isEmpty);
      expect(find.text('App settings'), findsOneWidget);
    },
  );
  test(
    'overview keeps unknown profiles out of bulk request and settles after refresh',
    () async {
      final fixture = Fixture();
      fixture.failedReads.add('personal');
      fixture.cardGrants.addAll(['default', 'work']);
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.cardsGrantedCount, 2);
      expect(session.cardsUncheckedCount, 1);
      expect(session.allCardsRequest, isNull);
      fixture.failedReads.clear();
      await session.refresh();
      expect(session.allCardsRequest!.prompt, contains('["personal"]'));
      fixture.cardGrants.add('personal');
      await session.refresh();
      expect(session.cardsSummary, '3 of 3 profiles enabled');
      expect(session.allCardsRequest, isNull);
    },
  );
  for (final brightness in [Brightness.light, Brightness.dark]) {
    for (final scale in [1.0, 1.6]) {
      testWidgets('cards overview layout ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = Fixture();
        fixture.names.replaceRange(0, 3, [
          'default',
          'personal',
          'work',
          'travel',
          'research',
          'coding',
          'home',
        ]);
        for (final name in fixture.names) {
          fixture.rows[name] = plugin('0.5.0');
          fixture.answerTools[name] = true;
        }
        fixture.cardGrants.addAll(['default', 'work', 'coding']);
        final session = WingPluginSession(
          fixture.server,
          readRelease: () async => release('0.5.0'),
        );
        await frame(
          tester,
          session,
          brightness: brightness,
          scale: scale,
          openCardsChat: (_) {},
        );
        await openManager(tester);
        await tester.ensureVisible(find.text('Interactive cards'));
        await flush(tester);
        expect(find.text('3 of 7 profiles enabled'), findsOneWidget);
        await captureFormFamily(
          tester,
          'wing-cards-overview-${brightness.name}-$scale',
        );
        fixture.cardGrants.addAll(fixture.names);
        await session.refresh();
        await flush(tester);
        expect(find.text('7 of 7 profiles enabled'), findsOneWidget);
        expect(
          find.byTooltip('Ask default to enable cards in missing profiles'),
          findsNothing,
        );
        await tester.ensureVisible(find.text('Interactive cards'));
        await flush(tester);
        await captureFormFamily(
          tester,
          'wing-cards-all-enabled-${brightness.name}-$scale',
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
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
        final restart = find.byTooltip('Restart Hermes gateway');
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
      await tester.tap(find.byTooltip(apply));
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
    'fresh enable receipt replaces an earlier failed gateway activation',
    (tester) async {
      final fixture = Fixture()..updateNeedsRestart = true;
      fixture.names.replaceRange(0, 3, ['default']);
      fixture.rows['default'] = plugin('0.2.3', enabled: false);
      final session = fixture.session();
      await frame(tester, session);
      await openManager(tester);
      await tester.tap(find.byTooltip(apply));
      await flush(tester);
      expect(fixture.writes.map((call) => call['action']), [
        'update',
        'toggle',
      ]);
      expect(session.profiles.single.activation!.gatewayReloaded, isTrue);
      expect(session.restartRequired, isFalse);
      expect(session.profiles.single.result, contains('Gateway reloaded'));
      expect(session.profiles.single.result, isNot(contains('Restart')));
      expect(find.text('Restart Hermes gateway?'), findsNothing);
      expect(find.text('Gateway restart required'), findsNothing);
    },
  );

  test(
    'fresh enable receipt retains a reported backend dependency gap',
    () async {
      final fixture = Fixture()
        ..updateNeedsRestart = true
        ..toggleReceipt = {
          'unchanged': false,
          'restart_required': true,
          'gateway_reloaded': true,
          'activation': {
            'missing_dependencies': ['example'],
            'missing_in': ['backend'],
          },
        };
      fixture.names.replaceRange(0, 3, ['default']);
      fixture.rows['default'] = plugin('0.2.3', enabled: false);
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      await session.requestApply();
      expect(fixture.writes.map((call) => call['action']), [
        'update',
        'toggle',
      ]);
      expect(session.restartRequired, isFalse);
      expect(session.profiles.single.activation!.stockRestartRequired, isTrue);
      expect(
        session.profiles.single.result,
        contains('Restart the Hermes dashboard'),
      );
      expect(
        session.profiles.single.result,
        isNot(contains('Restart the Hermes gateway')),
      );
    },
  );

  test(
    'unchanged enable receipt preserves the earlier backend observation',
    () async {
      final fixture = Fixture()
        ..updateReceipt = {
          'unchanged': false,
          'restart_required': true,
          'gateway_reloaded': true,
          'activation': {
            'missing_dependencies': ['example'],
            'missing_in': ['backend'],
          },
        }
        ..toggleReceipt = {
          'unchanged': true,
          'restart_required': false,
          'gateway_reloaded': false,
          'activation': null,
        };
      fixture.names.replaceRange(0, 3, ['default']);
      fixture.rows['default'] = plugin('0.2.3', enabled: false);
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      await session.requestApply();
      expect(fixture.writes.map((call) => call['action']), [
        'update',
        'toggle',
      ]);
      expect(session.restartRequired, isFalse);
      expect(session.profiles.single.activation!.gatewayReloaded, isTrue);
      expect(session.profiles.single.activation!.stockRestartRequired, isTrue);
      expect(
        session.profiles.single.result,
        contains('Restart the Hermes dashboard'),
      );
      expect(
        session.profiles.single.result,
        isNot(contains('No activation change')),
      );
    },
  );

  testWidgets(
    'live activation reports deferred tools without a restart prompt',
    (tester) async {
      final fixture = Fixture()
        ..activation = {
          'deferred': {
            'tools': ['wing_answers'],
            'prompt': ['wing'],
          },
        };
      fixture.names.replaceRange(0, 3, ['default']);
      final session = fixture.session();
      await frame(tester, session);
      await openManager(tester);
      fixture.writeGate = Completer<void>();
      await tester.tap(find.byTooltip(apply));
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
    await tester.tap(find.byTooltip(apply));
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
      expect(session.profiles.every((row) => row.error == null), isTrue);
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
      expect(
        fixture.writes.where((call) => call['profile'] == 'default'),
        isEmpty,
      );
      expect(fixture.writes, isEmpty);
      expect(session.error, contains('release changed'));
      // A pin appearing after observation also cannot trigger a forced write.
      fixture.calls.clear();
      await session.applyToAll();
      expect(
        fixture.writes.where((call) => call['profile'] == 'default'),
        isEmpty,
      );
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
      await session.applyToAll();
      expect(session.profiles[1].error, contains('commit does not match'));
      expect(session.canApply, isFalse);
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
    'inline pin review is required and cancelled without mutation',
    () async {
      final fixture = Fixture();
      fixture.rows['default']!['pinned_sha'] = oldSha;
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.overview.summary, contains('pinned'));
      await session.requestApply();
      expect(session.reviewRelease, same(session.release));
      expect(fixture.writes, isEmpty);
      session.cancelReview();
      expect(session.reviewRelease, isNull);
      await session.requestApply();
      await session.confirmPinnedUpdate();
      expect(fixture.writes.first['force'], isTrue);
      expect(session.overview.title, 'Up to date');
    },
  );
  testWidgets('compact card opens manager and profiles on demand', (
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
    expect(find.byTooltip(apply), findsNothing);
    await openManager(tester);
    expect(find.text('Not installed'), findsOneWidget);
    expect(find.text('default'), findsNothing);
    await tester.tap(find.text('Profiles'));
    await flush(tester);
    expect(find.text('default'), findsOneWidget);
    expect(find.text('personal'), findsOneWidget);
    await tester.pageBack();
    await flush(tester);
    await tester.tap(find.byTooltip(apply));
    await flush(tester);
    expect(session.overview.title, 'Up to date');
    expect(
      fixture.writes.every(
        (call) => call['action'] == 'install' && call['force'] == false,
      ),
      isTrue,
    );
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
    'all profiles get scoped install update enable and verified versions',
    () async {
      final fixture = Fixture();
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.canApply, isTrue);
      expect(session.profiles[1].installedLabel, 'Not installed');
      await session.applyToAll();
      expect(fixture.writes.map((call) => call['action']), [
        'update',
        'install',
        'toggle',
      ]);
      expect(
        session.profiles.every(
          (row) =>
              row.plugin?.version == '0.3.0' &&
              row.plugin!.enabled &&
              row.error == null,
        ),
        isTrue,
      );
      expect(session.canApply, isFalse);
    },
  );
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
  test(
    'partial refusal preserves results and continues other profiles without force',
    () async {
      final fixture = Fixture()..refuseUpdate = 'default';
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      await session.applyToAll();
      expect(session.profiles.first.error, contains('New capabilities'));
      expect(session.profiles[1].plugin!.version, '0.3.0');
      expect(session.profiles[2].plugin!.enabled, isTrue);
      expect(session.canApply, isFalse);
      expect(
        fixture.writes.every(
          (call) =>
              call['force'] != true && !call.containsKey('accept_capabilities'),
        ),
        isTrue,
      );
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
    'GitHub failure leaves backend inventory visible and refresh recovers',
    () async {
      final fixture = Fixture()..failRelease = true;
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.profiles.length, 3);
      expect(session.releaseError, isNotNull);
      expect(session.canApply, isFalse);
      fixture.failRelease = false;
      await session.refresh();
      expect(session.releaseError, isNull);
      expect(session.canApply, isTrue);
    },
  );
  for (final (label, target) in [
    ('branch metadata', 'main'),
    ('annotated tag with unrelated target SHA', oldSha),
  ]) {
    test('release tag resolves its own commit with $label', () async {
      final requests = <String>[];
      final result = await http.runWithClient(
        readWingPluginRelease,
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
            await tester.ensureVisible(find.text('Profiles'));
            await tester.tap(find.text('Profiles'));
            await flush(tester);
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
                    find.byWidgetPredicate(
                      (widget) =>
                          widget is IconButton &&
                          widget.tooltip == 'Enable Wing in work',
                    ),
                  )
                  .onPressed,
              isNull,
            );
            await captureFormFamily(
              tester,
              'wing-enable-pending-${brightness.name}-$scale-$failure',
            );
            fixture.writeGate!.complete();
            await flush(tester);
            if (!failure) {
              expect(find.byType(StudioLoading), findsOneWidget);
              expect(fixture.rows['work']!['status'], 'enabled');
              expect(session.profiles.last.plugin!.enabled, isFalse);
              await captureFormFamily(
                tester,
                'wing-enable-readback-${brightness.name}-$scale',
              );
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
              await tester.ensureVisible(
                find.textContaining('Hermes declined enablement.'),
              );
              await flush(tester);
            } else {
              expect(session.profiles.last.plugin!.enabled, isTrue);
              expect(session.profiles.last.error, isNull);
            }
            expect(session.releaseError, isNotNull);
            expect(tester.takeException(), isNull);
            await captureFormFamily(
              tester,
              'wing-enable-settled-${brightness.name}-$scale-$failure',
            );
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
      expect(fixture.writes.map((call) => call['profile']), [
        'default',
        'work',
      ]);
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
    'automatic read stays quiet; refresh and update show held visible feedback',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = Fixture()..readGate = Completer<void>();
      final session = fixture.session();
      await frame(tester, session);
      expect(find.byType(StudioLoading), findsNothing);
      expect(find.text('default'), findsNothing);
      await tester.tap(find.text('Wing plugin'));
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip(refresh), findsOneWidget);
      expect(find.byType(StudioLoading), findsOneWidget);
      fixture.readGate!.complete();
      fixture.readGate = null;
      await flush(tester);
      fixture.releaseGate = Completer<void>();
      await tester.tap(find.byTooltip(refresh));
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      await captureFormFamily(tester, 'wing-plugin-refresh');
      fixture.releaseGate!.complete();
      fixture.releaseGate = null;
      await flush(tester);
      expect(find.byType(StudioLoading), findsNothing);
      fixture.writeGate = Completer<void>();
      await tester.tap(find.byTooltip(apply));
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == apply,
              ),
            )
            .onPressed,
        isNull,
      );
      await captureFormFamily(tester, 'wing-plugin-update');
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
    'update feedback covers readback and failure; reduced motion stays visible',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final fixture = Fixture()
        ..writeGate = Completer<void>()
        ..readbackGate = Completer<void>()
        ..refuseUpdate = 'default';
      final session = fixture.session();
      await frame(tester, session);
      await flush(tester);
      await openManager(tester);
      await tester.tap(find.byTooltip(apply));
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      fixture.writeGate!.complete();
      await flush(tester);
      expect(find.byType(StudioLoading), findsOneWidget);
      expect(session.profiles.first.error, contains('New capabilities'));
      fixture.readbackGate!.complete();
      await flush(tester);
      expect(find.byType(StudioLoading), findsNothing);
      expect(session.profiles[1].plugin!.enabled, isTrue);
      expect(find.text('Restart Hermes gateway?'), findsNothing);
      await captureFormFamily(tester, 'wing-plugin-partial-result');
      await tester.pageBack();
      await flush(tester);
      expect(
        find.descendant(
          of: find.byType(WingPluginSettingsCard),
          matching: find.byType(StudioError),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('settings inventory failure ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(scale == 2 ? 320 : 390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = Fixture()..failDiscovery = true;
        await frame(
          tester,
          fixture.session(),
          brightness: brightness,
          scale: scale,
        );
        await flush(tester);
        final cardError = find.descendant(
          of: find.byType(WingPluginSettingsCard),
          matching: find.byType(StudioError),
        );
        expect(cardError, findsOneWidget);
        expect(
          find.descendant(
            of: cardError,
            matching: find.text('Version unavailable'),
          ),
          findsOneWidget,
        );
        await captureFormFamily(
          tester,
          'wing-plugin-inventory-error-${brightness.name}-$scale',
        );
        await openManager(tester);
        expect(find.text('Could not check versions'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('release reason stays readable ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const message =
            'Could not connect to GitHub. Check your connection and refresh.';
        final fixture = Fixture();
        final session = fixture.session();
        await frame(tester, session, brightness: brightness, scale: scale);
        await flush(tester);
        await openManager(tester);
        fixture.releaseGate = Completer<void>();
        fixture.releaseFailure = const WingPluginReleaseFailure(message);
        await tester.tap(find.byTooltip(refresh));
        await tester.pump();
        await tester.pump();
        expect(find.byType(StudioLoading), findsOneWidget);
        fixture.releaseGate!.complete();
        fixture.releaseGate = null;
        await flush(tester);
        expect(find.byType(StudioLoading), findsNothing);
        expect(find.text(message), findsOneWidget);
        expect(session.profiles.first.plugin!.version, '0.2.3');
        expect(session.canApply, isFalse);
        await tester.ensureVisible(find.text(message));
        await flush(tester);
        expect(find.byTooltip(refresh).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await captureFormFamily(
          tester,
          'release-reason-${brightness.name}-$scale',
        );
        fixture.releaseFailure = null;
        await tester.tap(find.byTooltip(refresh));
        await flush(tester);
        expect(find.text(message), findsNothing);
        expect(session.canApply, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
  testWidgets(
    'refresh failure settles feedback and replacement ignores old completion',
    (tester) async {
      final first = Fixture();
      final session = first.session();
      await frame(tester, session);
      await flush(tester);
      await openManager(tester);
      first.releaseGate = Completer<void>();
      first.failRelease = true;
      await tester.tap(find.byTooltip(refresh));
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      first.releaseGate!.complete();
      first.releaseGate = null;
      await flush(tester);
      expect(find.byType(StudioLoading), findsNothing);
      expect(find.textContaining('Could not check GitHub'), findsOneWidget);
      first.readGate = Completer<void>();
      await tester.tap(find.byTooltip(refresh));
      await tester.pump();
      final second = Fixture();
      second.rows['default'] = plugin('0.9.0');
      await frame(tester, second.session(), key: 'new-server');
      await flush(tester);
      first.readGate!.complete();
      await flush(tester);
      expect(find.text('App settings'), findsOneWidget);
      await openManager(tester);
      expect(find.text('0.3.0 · 0.9.0'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('plugin introduction opens GitHub with feedback and retry', (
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
    expect(
      find.textContaining('Add interactive cards, email drafts and live voice'),
      findsOneWidget,
    );
    final link = find.byTooltip('Open Wing plugin on GitHub');
    await tester.tap(link);
    await flush(tester);
    expect(browser.calls, ['https://github.com/tarkilhk/wing-hermes-plugin']);
    expect(find.byType(StudioLoading), findsOneWidget);
    await tester.tap(link);
    expect(browser.calls.length, 1);
    browser.gate.complete(false);
    await flush(tester);
    expect(find.byType(StudioLoading), findsNothing);
    expect(
      find.text('Could not open GitHub. Please try again.'),
      findsOneWidget,
    );
    browser.gate = Completer<bool>();
    await tester.tap(link);
    await flush(tester);
    browser.gate.complete(true);
    await flush(tester);
    expect(find.text('Could not open GitHub. Please try again.'), findsNothing);
    expect(find.byType(StudioLoading), findsNothing);
    browser.gate = Completer<bool>();
    await tester.tap(link);
    await flush(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    browser.gate.complete(false);
    await flush(tester);
    expect(tester.takeException(), isNull);
  });
  for (final target in ['default', 'personal', 'work']) {
    test('individual maintenance changes only $target', () async {
      final fixture = Fixture();
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      fixture.calls.clear();
      await session.requestApply(profileName: target);
      expect(fixture.writes, isNotEmpty);
      expect(fixture.calls.every((call) => call['profile'] == target), isTrue);
      expect(session.canApplyTo(target), isFalse);
      expect(
        session.profiles.firstWhere((row) => row.profile.name == target).result,
        isNotNull,
      );
      for (final other in fixture.names.where((name) => name != target)) {
        expect(session.canApplyTo(other), isTrue);
      }
    });
  }
  test('a failed other profile does not block the selected profile', () async {
    final fixture = Fixture()..failedReads.add('default');
    final session = fixture.session();
    addTearDown(session.dispose);
    await session.refresh();
    expect(session.canApply, isTrue);
    expect(session.canApplyTo('default'), isFalse);
    expect(session.canApplyTo('personal'), isTrue);
    await session.requestApply(profileName: 'personal');
    expect(fixture.writes.single['profile'], 'personal');
    expect(session.profiles.first.error, isNotNull);
    expect(session.canApplyTo('work'), isTrue);
  });
  test('bulk maintenance continues past an unavailable profile', () async {
    final fixture = Fixture()..failedReads.add('default');
    final session = fixture.session();
    addTearDown(session.dispose);
    await session.refresh();
    expect(session.canApply, isTrue);
    await session.requestApply();
    expect(fixture.writes.map((call) => call['profile']), ['personal', 'work']);
    expect(session.profiles.first.error, isNotNull);
    expect(
      session.profiles.skip(1).every((row) => row.plugin!.enabled),
      isTrue,
    );
    expect(session.profiles.skip(1).every((row) => row.result != null), isTrue);
    expect(session.canApply, isFalse);
  });
  test(
    'profile pin review is scoped, cancellable and retired by refresh',
    () async {
      final fixture = Fixture();
      fixture.rows['default']!['pinned_sha'] = oldSha;
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      await session.requestApply(profileName: 'default');
      expect(session.reviewProfileName, 'default');
      expect(fixture.writes, isEmpty);
      session.cancelReview();
      await session.confirmPinnedUpdate();
      expect(fixture.writes, isEmpty);
      await session.requestApply(profileName: 'default');
      await session.refresh();
      await session.confirmPinnedUpdate();
      expect(fixture.writes, isEmpty);
      await session.requestApply(profileName: 'default');
      await session.confirmPinnedUpdate();
      expect(fixture.writes.single['profile'], 'default');
      expect(fixture.writes.single['force'], isTrue);
      expect(session.canApplyTo('personal'), isTrue);
    },
  );
  test(
    'a removed selected profile never expands the command to all profiles',
    () async {
      final fixture = Fixture();
      final session = fixture.session();
      addTearDown(session.dispose);
      await session.refresh();
      fixture.names.remove('personal');
      await session.requestApply(profileName: 'personal');
      expect(fixture.writes, isEmpty);
      expect(session.error, contains('no longer available'));
      expect(session.canApplyTo('personal'), isFalse);
    },
  );
  test('failed single update requires refresh only for that profile', () async {
    final fixture = Fixture()..failWrite = 'default';
    final session = fixture.session();
    addTearDown(session.dispose);
    await session.refresh();
    await session.requestApply(profileName: 'default');
    expect(session.canApplyTo('default'), isFalse);
    expect(session.canApplyTo('personal'), isTrue);
    final count = fixture.writes.length;
    await session.requestApply(profileName: 'default');
    expect(fixture.writes.length, count);
    fixture.failWrite = null;
    await session.refresh();
    await session.requestApply(profileName: 'default');
    expect(session.profiles.first.error, isNull);
    expect(
      fixture.writes.every((call) => call['profile'] == 'default'),
      isTrue,
    );
  });
  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 1.6]) {
      testWidgets('individual profile controls ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = Fixture()..writeGate = Completer<void>();
        fixture.rows['default']!['pinned_sha'] = oldSha;
        final session = fixture.session();
        await frame(tester, session, brightness: brightness, scale: scale);
        await flush(tester);
        await openManager(tester);
        await tester.ensureVisible(find.text('Profiles'));
        await tester.tap(find.text('Profiles'));
        await tester.pumpAndSettle();
        await captureFormFamily(
          tester,
          'wing-individual-${brightness.name}-$scale',
        );
        await tester.tap(find.byTooltip('Install or update Wing in default'));
        await tester.pumpAndSettle();
        expect(find.text('Profiles'), findsOneWidget);
        expect(
          find.text('Replace the pinned version?').hitTestable(),
          findsOneWidget,
        );
        expect(find.textContaining('in default with'), findsOneWidget);
        expect(fixture.writes, isEmpty);
        await captureFormFamily(
          tester,
          'wing-individual-review-${brightness.name}-$scale',
        );
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();
        expect(fixture.writes, isEmpty);
        await tester.tap(find.byTooltip('Install or update Wing in default'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Replace pinned Wing in default'));
        await flush(tester);
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(fixture.writes.single['profile'], 'default');
        await captureFormFamily(
          tester,
          'wing-individual-pending-${brightness.name}-$scale',
        );
        fixture.writeGate!.complete();
        await flush(tester);
        expect(find.byType(StudioLoading), findsNothing);
        expect(fixture.writes.single['profile'], 'default');
        expect(session.canApplyTo('personal'), isTrue);
        expect(session.profiles.first.error, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
      testWidgets('pinned review ${brightness.name} $scale', (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = Fixture()..writeGate = Completer<void>();
        fixture.rows['default']!['pinned_sha'] = oldSha;
        final session = fixture.session();
        await frame(tester, session, brightness: brightness, scale: scale);
        await flush(tester);
        await openManager(tester);
        await tester.drag(
          find.byType(SingleChildScrollView).last,
          const Offset(0, -600),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(apply));
        await tester.pumpAndSettle();
        expect(
          find.text('Replace the pinned version?').hitTestable(),
          findsOneWidget,
        );
        expect(find.textContaining('caution-level'), findsOneWidget);
        expect(fixture.writes, isEmpty);
        await captureFormFamily(
          tester,
          'wing-pin-review-${brightness.name}-$scale',
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();
        expect(fixture.writes, isEmpty);
        await tester.tap(find.byTooltip(apply));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byTooltip('Replace pinned Wing and update all profiles'),
        );
        await flush(tester);
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(fixture.writes.single['force'], isTrue);
        fixture.writeGate!.complete();
        await flush(tester);
        expect(find.byType(StudioLoading), findsNothing);
        expect(session.profiles.every((row) => row.error == null), isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      });
      testWidgets('settings render ${brightness.name} $scale', (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fixture = Fixture();
        await frame(
          tester,
          fixture.session(),
          brightness: brightness,
          scale: scale,
        );
        await flush(tester);
        await captureFormFamily(
          tester,
          'wing-plugin-${brightness.name}-$scale',
        );
        expect(tester.takeException(), isNull);
        expect(find.text('default'), findsNothing);
        await openManager(tester);
        await captureFormFamily(
          tester,
          'wing-manager-${brightness.name}-$scale',
        );
        expect(
          tester.getSize(find.byTooltip(apply)).height,
          greaterThanOrEqualTo(48),
        );
        await tester.ensureVisible(find.text('Profiles'));
        await tester.tap(find.text('Profiles'));
        await tester.pumpAndSettle();
        expect(find.text('default'), findsOneWidget);
        await captureFormFamily(
          tester,
          'wing-profiles-${brightness.name}-$scale',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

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

      await tester.tap(find.byTooltip('Restart Hermes gateway'));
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
}
