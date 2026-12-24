import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_plugins.dart';
import 'package:wing/core/models/wing_plugin.dart';
import 'package:wing/core/screens/administration/admin_plugins_page.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_plugins_session.dart';
import 'package:wing/core/services/wing_plugin_releases.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/wing_plugin_settings_card.dart';

const _releaseSha = 'a39afe7ae4acc2f2da50d73b6a117a5ce2f61e1a';
const _oldSha = '5b985c598248d6d4ad22c1d61817e777d3ea3d09';

Map<String, dynamic> _wingPluginRow(
  String version, {
  bool enabled = true,
  String? catalogName,
  String? pinnedSha,
}) => {
  'key': 'wing',
  'name': 'wing',
  'description': 'Wing Companion features',
  'source': 'user',
  'version': version,
  'status': enabled ? 'enabled' : 'disabled',
  'catalog_name': ?catalogName,
  'pinned_sha': ?pinnedSha,
};

AdministrationRepository _settingsCardServer({
  required List<Map<String, dynamic>> plugins,
  Completer<void>? listGate,
  bool failList = false,
}) {
  late final AdministrationRepository server;
  server = AdministrationRepository(
    connectionId: 'wing-card-fixture',
    connectionIdentity: 'wing-card-backend',
    connectionLabel: 'Home Hermes',
    request: (_, endpoint, _, _) async {
      if (endpoint == 'profiles') {
        return {
          'profiles': [
            {'name': 'default', 'is_default': true},
          ],
        };
      }
      if (endpoint == 'profiles/active') return {'active': 'default'};
      if (endpoint == 'dashboard/plugins/catalog') {
        return {
          'entries': [
            {
              'name': 'wing',
              'title': 'Wing Companion',
              'repo': WingPluginRelease.repository,
              'sha': _releaseSha,
              'description': 'Wing companion plugin',
              'tier': 'official',
              'version': '0.6.2',
            },
          ],
        };
      }
      return <String, dynamic>{};
    },
    settingsWrite: (_, _, _, _) async => throw StateError('Unexpected write'),
    ownedMutation: (_, _, _, _, _, _) async =>
        throw StateError('Unexpected mutation'),
    gateway: (name) => ProfileGateway(
      scope: WorkspaceScope(connectionId: 'wing-card-fixture', profileName: name),
      get: (_, _) async => throw StateError('Unexpected get'),
      discover: () => server.discover(),
      connect: () async {},
      rpc: (method, params) async {
        expect(method, 'plugins.manage');
        if (params['action'] == 'list') {
          await listGate?.future;
          if (failList) {
            throw JsonRpcError(method, 'Gateway offline', reason: 'connection_closed');
          }
          return {'plugins': plugins};
        }
        if (params['action'] == 'auto_update') {
          return {'auto_apply': false, 'check_hours': 24};
        }
        return {'ok': true};
      },
    ),
  );
  return server;
}

void main() {
  setUp(clearWingPluginReleaseCache);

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

  test('activation surfaces deferred tools, load errors, and backend errors', () {
    final activation = WingPluginActivation.decode({
      'restart_required': false,
      'gateway_reloaded': true,
      'backend_error': 'mount failed',
      'activation': {
        'deferred': {
          'tools': ['wing_card'],
        },
        'load_error': 'import boom',
      },
    });
    expect(activation.gatewayRestartRequired, isFalse);
    expect(activation.guidance, contains('new chat'));
    expect(activation.guidance, contains('dashboard plugin'));
    expect(activation.guidance, contains('provider plugin'));
  });

  test('cards distinguish missing tools, decode toolsets, and reject malformed grants', () {
    final emptyInventory = {'data': <Object>[]};
    expect(WingCardsSetup.decode(emptyInventory, {}).granted, isFalse);
    expect(WingCardsSetup.decode(emptyInventory, {}).tool, isNull);
    expect(WingCardsSetup.decode(emptyInventory, {}).emailTool, isNull);

    final populated = WingCardsSetup.decode(
      {
        'data': [
          {
            'name': WingCardsSetup.toolset,
            'enabled': true,
            'configured': true,
            'platform': 'cli',
          },
          {
            'name': WingCardsSetup.emailToolset,
            'enabled': false,
            'configured': true,
            'platform': 'cli',
          },
        ],
      },
      {
        'plugins': {
          'entries': {
            'wing': {
              'granted_capabilities': ['conversation.cards'],
            },
          },
        },
      },
    );
    expect(populated.granted, isTrue);
    expect(populated.tool?.enabled, isTrue);
    expect(populated.emailTool?.enabled, isFalse);

    expect(
      () => WingCardsSetup.decode(emptyInventory, {
        'plugins': {
          'entries': {
            'wing': {'granted_capabilities': 'conversation.cards'},
          },
        },
      }),
      throwsFormatException,
    );
  });

  test('cards permission prompts validate profile names and support multi-profile requests', () {
    expect(
      WingCardsSetup.permissionRequest('work'),
      contains('--profile work plugins enable wing'),
    );
    expect(
      WingCardsSetup.multiProfilePermissionRequest(['work']),
      WingCardsSetup.permissionRequest('work'),
    );
    expect(
      WingCardsSetup.multiProfilePermissionRequest(['default', 'work']),
      contains('["default","work"]'),
    );
    expect(
      WingCardsSetup.allProfilesRequest(['default']),
      contains(WingPluginRelease.repository),
    );
    expect(() => WingCardsSetup.permissionRequest('current'), throwsArgumentError);
    expect(() => WingCardsSetup.multiProfilePermissionRequest([]), throwsArgumentError);
  });

  test('WingCardsSetup.supported enforces enabled state and minimum version', () {
    final old = ProfilePlugin.decode(_wingPluginRow('0.4.9'));
    final disabled = ProfilePlugin.decode(_wingPluginRow('0.6.0', enabled: false));
    final current = ProfilePlugin.decode(_wingPluginRow('0.5.0'));
    expect(WingCardsSetup.supported(null), isFalse);
    expect(WingCardsSetup.supported(old), isFalse);
    expect(WingCardsSetup.supported(disabled), isFalse);
    expect(WingCardsSetup.supported(current), isTrue);
  });

  test('stable versions compare numerically and reject previews', () {
    expect(
      WingPluginVersion.parse('0.10.0')!
          .compareTo(WingPluginVersion.parse('0.9.9')!),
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
      var calls = 0;
      await expectLater(
        http.runWithClient(
          () => readWingPluginRelease(forceRefresh: true),
          () => MockClient((request) {
            calls++;
            expect(
              request.url.toString(),
              'https://api.github.com/repos/tarkilhk/wing-hermes-plugin/releases/latest',
            );
            expect(request.headers.containsKey('authorization'), isFalse);
            return respond();
          }),
        ),
        throwsA(
          isA<WingPluginReleaseFailure>().having(
            (e) => e.message,
            'message',
            message,
          ),
        ),
      );
      expect(calls, 1);

      final recovered = await http.runWithClient(
        () => readWingPluginRelease(forceRefresh: true),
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
                  : {'sha': _releaseSha},
            ),
            200,
          ),
        ),
      );
      expect(recovered.version.value, '0.3.1');
      expect(recovered.commitSha, _releaseSha);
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
        return http.Response(jsonEncode({'sha': _releaseSha}), 200);
      }

      await http.runWithClient(() async {
        final first = await readWingPluginRelease();
        final second = await readWingPluginRelease();
        expect(first.version.value, '0.6.0');
        expect(second.commitSha, _releaseSha);
        expect(hits, 2);
        await readWingPluginRelease(forceRefresh: true);
        expect(hits, 4);
      }, () => MockClient(respond));
    },
  );

  for (final (label, target) in [
    ('branch metadata', 'main'),
    ('annotated tag with unrelated target SHA', _oldSha),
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
          return http.Response(jsonEncode({'sha': _releaseSha}), 200);
        }),
      );
      expect(result.version.value, '0.3.1');
      expect(result.commitSha, _releaseSha);
      expect(requests, [
        '/repos/tarkilhk/wing-hermes-plugin/releases/latest',
        '/repos/tarkilhk/wing-hermes-plugin/commits/v0.3.1',
      ]);
    });
  }

  testWidgets(
    'WingPluginSettingsCard reflects disconnected, loading, installed, error, and opens Agent plugins',
    (tester) async {
      // Disconnected state.
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: const Scaffold(
            body: WingPluginSettingsCard(createPluginsSession: null),
          ),
        ),
      );
      expect(find.text('Wing Companion'), findsOneWidget);
      expect(
        find.text('Connect to Hermes to manage the plugin.'),
        findsOneWidget,
      );

      // Held loading -> installed state -> opens AdminPluginsPage.
      final gate = Completer<void>();
      final server = _settingsCardServer(
        plugins: [_wingPluginRow('0.6.2', catalogName: 'wing')],
        listGate: gate,
      );
      addTearDown(server.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: WingPluginSettingsCard(
              key: const ValueKey('card-installed'),
              createPluginsSession: () => ProfilePluginsSession(
                server.profile('default'),
                readWingRelease: ({bool forceRefresh = false}) async =>
                    WingPluginRelease(
                      WingPluginVersion.parse('0.6.2')!,
                      _releaseSha,
                    ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Checking Wing Companion…'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(
        find.text('default · v0.6.2 · Official catalog'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('wing-plugin-settings-card')));
      await tester.pumpAndSettle();
      expect(find.byType(AdminPluginsPage), findsOneWidget);

      // Initial read failure surfaces actionable error card.
      final failingServer = _settingsCardServer(plugins: const [], failList: true);
      addTearDown(failingServer.close);
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('app-error'),
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: WingPluginSettingsCard(
              key: const ValueKey('card-error'),
              createPluginsSession: () =>
                  ProfilePluginsSession(failingServer.profile('default')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Plugin status unavailable'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
