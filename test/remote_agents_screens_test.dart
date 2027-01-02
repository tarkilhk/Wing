import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/remote_agent.dart';
import 'package:wing/core/models/wing_plugin.dart';
import 'package:wing/core/screens/administration/admin_plugin_detail_page.dart';
import 'package:wing/core/screens/bots/bots_content.dart';
import 'package:wing/core/screens/bots/remote_agent_add_screen.dart';
import 'package:wing/core/screens/bots/remote_agent_detail_screen.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/bots_preferences.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_plugins_session.dart';
import 'package:wing/core/services/remote_agents_repository.dart';
import 'package:wing/core/services/remote_agents_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_working_border.dart';
import 'package:wing/core/widgets/remote_agent_avatar.dart';
import 'package:wing/core/widgets/remote_report_card.dart';
import 'package:wing/core/widgets/studio_form_actions.dart';
import 'package:wing/core/widgets/studio_loading.dart';

const _captureRemoteAgentDetail = bool.fromEnvironment(
  'CAPTURE_REMOTE_AGENT_DETAIL',
);
const _captureFontDir = String.fromEnvironment('CAPTURE_FONT_DIR');

bool _captureFontsLoaded = false;

Future<void> _ensureCaptureFonts() async {
  if (!_captureRemoteAgentDetail || _captureFontsLoaded) return;
  _captureFontsLoaded = true;
  if (_captureFontDir.isEmpty) return;
  for (final entry in const {
    'Roboto': 'Roboto-Regular.ttf',
    'MaterialIcons': 'MaterialIcons-Regular.otf',
  }.entries) {
    final file = File('$_captureFontDir/${entry.value}');
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    final loader = FontLoader(entry.key)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
}

Future<void> _captureBoundary(WidgetTester tester, String name) async {
  if (!_captureRemoteAgentDetail) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture-remote-agent-detail')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/design-previews/remote-agent-detail/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(data!.buffer.asUint8List());
  });
}

final Uint8List _validPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg==',
);

typedef _RecordedCall = ({
  String method,
  String endpoint,
  Map<String, String> query,
  Map<String, dynamic>? body,
});

class _FakeRemoteAgentsTransport implements RemoteAgentsTransport {
  final List<_RecordedCall> calls = [];

  Future<Map<String, dynamic>> Function(
    String endpoint,
    Map<String, String> query,
  )?
  onGetJson;

  Future<Map<String, dynamic>> Function(
    String endpoint,
    Map<String, dynamic> body,
    Map<String, String> query,
  )?
  onPutJson;

  Future<Map<String, dynamic>> Function(
    String endpoint,
    Map<String, dynamic> body,
    Map<String, String> query,
  )?
  onPostJson;

  Future<Map<String, dynamic>> Function(
    String endpoint,
    Map<String, String> query,
  )?
  onDeleteJson;

  Future<Uint8List?> Function(String endpoint, Map<String, String> query)?
  onGetBytes;

  @override
  Future<Map<String, dynamic>> getJson(
    String endpoint, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'GET',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: null,
    ));
    return onGetJson!(endpoint, query);
  }

  @override
  Future<Map<String, dynamic>> putJson(
    String endpoint,
    Map<String, dynamic> body, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'PUT',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: Map<String, dynamic>.from(body),
    ));
    return onPutJson!(endpoint, body, query);
  }

  @override
  Future<Map<String, dynamic>> postJson(
    String endpoint,
    Map<String, dynamic> body, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'POST',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: Map<String, dynamic>.from(body),
    ));
    return onPostJson!(endpoint, body, query);
  }

  @override
  Future<Map<String, dynamic>> deleteJson(
    String endpoint, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'DELETE',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: null,
    ));
    return onDeleteJson!(endpoint, query);
  }

  @override
  Future<Uint8List?> getBytes(
    String endpoint, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'GET_BYTES',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: null,
    ));
    return onGetBytes?.call(endpoint, query);
  }
}

Map<String, dynamic> _configJson({
  String revision = 'rev-1',
  String callbackBaseUrl = 'https://gateway.example.org',
  bool receiverReady = true,
  String? receiverError,
  bool writable = true,
  List<Map<String, dynamic>>? profiles,
  List<Map<String, dynamic>>? agents,
}) => {
  'revision': revision,
  'scope': 'host',
  'profile': 'default',
  'writable': writable,
  'callback_base_url': callbackBaseUrl,
  'receiver': {'ready': receiverReady, 'error': receiverError},
  'profiles':
      profiles ??
      const [
        {'profile': 'default', 'wing_installed': true},
        {'profile': 'ops-bot', 'wing_installed': true},
        {'profile': 'research', 'wing_installed': false},
      ],
  'agents':
      agents ??
      [
        {
          'agent': 'researcher',
          'url': 'https://researcher.example.org',
          'has_secret': true,
          'allowed_profiles': ['default'],
          'appearance': {'shape': 'hexagon', 'color': 'teal'},
          'card': {
            'name': 'Researcher',
            'description': 'Cluster triage and diagnostics peer',
            'skills': ['logs', 'metrics'],
          },
        },
        {
          'agent': 'build-bot',
          'url': 'https://build.example.org',
          'has_secret': true,
          'allowed_profiles': ['default', 'ops-bot'],
          'appearance': {'shape': 'circle', 'color': 'violet'},
          'card': {
            'name': 'Build Runner',
            'description': 'CI build and release helper',
            'skills': ['ci', 'docker'],
          },
        },
      ],
};

Map<String, dynamic> _delegationJson({
  required String id,
  String agent = 'researcher',
  String originProfile = 'ops-bot',
  String sessionId = 'sess-1',
  String deliveryStatus = 'accepted',
  String? reportOutcome,
  String taskPreview = 'Inspect cluster disk space',
  String summaryPreview = '',
  String? question,
}) => {
  'id': id,
  'origin_profile': originProfile,
  'agent': agent,
  'session': sessionId,
  'delivery_status': deliveryStatus,
  'report_outcome': ?reportOutcome,
  'created_at': 1800000000,
  'updated_at': 1800000120,
  'expires': 1800086400,
  'task_preview': taskPreview,
  'summary_preview': summaryPreview,
  'question': ?question,
};

Widget _app({
  required Widget child,
  Brightness brightness = Brightness.dark,
  Size size = const Size(390, 844),
  double textScale = 1.0,
  bool disableAnimations = false,
}) => MaterialApp(
  theme: wingTheme(brightness),
  home: MediaQuery(
    data: MediaQueryData(
      size: size,
      textScaler: TextScaler.linear(textScale),
      disableAnimations: disableAnimations,
    ),
    child: child,
  ),
);

BotsSession _emptyBotsSession() {
  SharedPreferences.setMockInitialValues({});
  return BotsSession(
    (_) async => const [],
    loadPreferences: BotsPreferences.load,
  );
}

AdministrationRepository _wingDetailServer({
  required String profileName,
  required bool initialA2aEnabled,
  required void Function(String toolset, bool enabled) onToolsetWrite,
}) {
  var a2aEnabled = initialA2aEnabled;
  var a2uiEnabled = true;
  var emailEnabled = false;
  late final AdministrationRepository server;
  server = AdministrationRepository(
    connectionId: 'wing-remote-fixture',
    connectionIdentity: 'wing-remote-backend',
    connectionLabel: 'Home Hermes',
    request: (method, endpoint, query, body) async {
      if (endpoint == 'profiles') {
        return {
          'profiles': [
            {'name': 'default', 'is_default': true},
            {'name': 'work', 'is_default': false},
          ],
        };
      }
      if (endpoint == 'profiles/active') return {'active': profileName};
      if (endpoint == 'dashboard/plugins/catalog') {
        return {
          'entries': [
            {
              'name': 'wing',
              'title': 'Wing Companion',
              'repo': WingPluginRelease.repository,
              'sha': 'a39afe7ae4acc2f2da50d73b6a117a5ce2f61e1a',
              'description': 'Wing Companion plugin',
              'tier': 'official',
              'version': '1.2.0',
            },
          ],
        };
      }
      if (endpoint == 'tools/toolsets') {
        return {
          'data': [
            {
              'name': 'wing_a2ui',
              'enabled': a2uiEnabled,
              'configured': true,
              'platform': 'cli',
            },
            {
              'name': 'wing_email',
              'enabled': emailEnabled,
              'configured': true,
              'platform': 'cli',
            },
            {
              'name': 'wing_a2a',
              'enabled': a2aEnabled,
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
                'granted_capabilities': ['conversation.cards'],
              },
            },
          },
        };
      }
      return <String, dynamic>{};
    },
    settingsWrite: (_, _, _, _) async => <String, dynamic>{},
    ownedMutation: (method, endpoint, query, body, canDispatch, onDispatched) async {
      onDispatched();
      if (endpoint.startsWith('tools/toolsets/')) {
        final name = endpoint.substring('tools/toolsets/'.length);
        final enabled = body['enabled'] == true;
        onToolsetWrite(name, enabled);
        if (name == 'wing_a2a') a2aEnabled = enabled;
        if (name == 'wing_a2ui') a2uiEnabled = enabled;
        if (name == 'wing_email') emailEnabled = enabled;
        return {'ok': true};
      }
      return <String, dynamic>{};
    },
    gateway: (name) => ProfileGateway(
      scope: WorkspaceScope(
        connectionId: 'wing-remote-fixture',
        profileName: name,
      ),
      get: (endpoint, query) async {
        if (endpoint == 'tools/toolsets') {
          return {
            'data': [
              {
                'name': 'wing_a2ui',
                'enabled': a2uiEnabled,
                'configured': true,
                'platform': 'cli',
              },
              {
                'name': 'wing_email',
                'enabled': emailEnabled,
                'configured': true,
                'platform': 'cli',
              },
              {
                'name': 'wing_a2a',
                'enabled': a2aEnabled,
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
                  'granted_capabilities': ['conversation.cards'],
                },
              },
            },
          };
        }
        return <String, dynamic>{};
      },
      ownedPut: (endpoint, body, canDispatch, onDispatched) async {
        onDispatched();
        final path = Uri.parse(endpoint).path;
        if (path.startsWith('tools/toolsets/')) {
          final toolName = path.substring('tools/toolsets/'.length);
          final enabled = body['enabled'] == true;
          onToolsetWrite(toolName, enabled);
          if (toolName == 'wing_a2a') a2aEnabled = enabled;
          if (toolName == 'wing_a2ui') a2uiEnabled = enabled;
          if (toolName == 'wing_email') emailEnabled = enabled;
          return {'ok': true};
        }
        return <String, dynamic>{};
      },
      discover: () => server.discover(),
      connect: () async {},
      rpc: (method, params) async {
        if (method == 'plugins.manage' && params['action'] == 'list') {
          return {
            'plugins': [
              {
                'key': 'wing',
                'name': 'wing',
                'description': 'Wing Companion features',
                'source': 'user',
                'version': '1.2.0',
                'status': 'enabled',
                'catalog_name': 'wing',
              },
            ],
          };
        }
        return {'ok': true};
      },
    ),
  );
  return server;
}

void main() {
  group('Bots → Remote tab', () {
    testWidgets(
      'renders configured list, receiver strip, search filter, pull-to-refresh, and floating +',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        var configFetches = 0;
        var requestsFetches = 0;
        transport.onGetJson = (endpoint, query) async {
          if (endpoint == RemoteAgentsRepository.configEndpoint) {
            configFetches++;
            return _configJson();
          }
          requestsFetches++;
          return {
            'requests': [
              _delegationJson(
                id: 'req-working',
                agent: 'researcher',
                deliveryStatus: 'accepted',
              ),
              _delegationJson(
                id: 'req-input',
                agent: 'build-bot',
                deliveryStatus: 'delivered',
                reportOutcome: 'needs_input',
                question: 'Promote build 42 to prod?',
              ),
            ],
          };
        };

        final remoteSession = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        final botsSession = _emptyBotsSession();
        addTearDown(() {
          remoteSession.dispose();
          botsSession.dispose();
        });

        await remoteSession.refreshConfig(explicit: true);
        await remoteSession.refreshDelegations(explicit: true);
        configFetches = 0;
        requestsFetches = 0;

        var viewState = const BotsViewState(filter: BotsRosterFilter.remote);
        var openedWingSettings = 0;

        await tester.pumpWidget(
          _app(
            disableAnimations: true,
            child: StatefulBuilder(
              builder: (context, setState) => BotsContent(
                session: botsSession,
                remoteAgentsSession: remoteSession,
                instanceHeader: const Text('Home Hermes'),
                viewState: viewState,
                onViewChanged: (next) => setState(() => viewState = next),
                onOpenMenu: () {},
                onOpenChat: (_) async {},
                onOpenGroupMemberChat: (_, _) async {},
                onOpenGroup: (_) async {},
                onOpenWingCompanionSettings: () => openedWingSettings++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Agents'), findsWidgets);
        expect(find.byKey(const ValueKey('bots-filter-all')), findsOneWidget);
        expect(find.byKey(const ValueKey('bots-filter-local')), findsOneWidget);
        expect(find.byKey(const ValueKey('bots-filter-remote')), findsOneWidget);

        // Host receiver strip + settings shortcut.
        expect(
          find.byKey(const ValueKey('remote-agents-receiver-strip')),
          findsOneWidget,
        );
        expect(
          find.text('Push & polling ready · gateway.example.org'),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('remote-agents-host-settings-button')),
        );
        await tester.pump();
        expect(openedWingSettings, 1);

        // Remote agent cards with active status pills and avatars.
        expect(find.byKey(const ValueKey('remote-agent-row-researcher')), findsOneWidget);
        expect(find.byKey(const ValueKey('remote-agent-row-build-bot')), findsOneWidget);
        expect(find.text('Working'), findsOneWidget);
        expect(find.text('Needs input'), findsOneWidget);
        expect(find.text('Allowed: default'), findsOneWidget);
        expect(find.text('Allowed: default, ops-bot'), findsOneWidget);
        expect(find.byType(RemoteAgentAvatar), findsNWidgets(2));

        // Search filters over agent name / description.
        await tester.enterText(find.byKey(const ValueKey('bots-search')), 'triage');
        await tester.pump();
        expect(find.byKey(const ValueKey('remote-agent-row-researcher')), findsOneWidget);
        expect(find.byKey(const ValueKey('remote-agent-row-build-bot')), findsNothing);

        await tester.enterText(find.byKey(const ValueKey('bots-search')), '');
        await tester.pump();
        expect(find.byKey(const ValueKey('remote-agent-row-build-bot')), findsOneWidget);

        // Pull-to-refresh triggers explicit config + delegations refresh.
        await tester.drag(find.byType(ListView).first, const Offset(0, 320));
        await tester.pumpAndSettle();
        expect(configFetches, greaterThanOrEqualTo(1));
        expect(requestsFetches, greaterThanOrEqualTo(1));

        // Floating + speed-dial opens RemoteAgentAddScreen.
        await tester.tap(find.byKey(const ValueKey('bots-create')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('bots-speed-dial-remote-agent')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(RemoteAgentAddScreen), findsOneWidget);
        expect(find.text('New remote agent'), findsOneWidget);
      },
    );

    testWidgets(
      'shows Ready after a newer success clears an older failure, and Last task failed only when the most recent task failed',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        transport.onGetJson = (endpoint, query) async {
          if (endpoint == RemoteAgentsRepository.configEndpoint) {
            return _configJson();
          }
          return {
            'requests': [
              // researcher: older failed task first in payload, newer completed task second -> Ready.
              {
                ..._delegationJson(
                  id: 'req-pi-old-fail',
                  agent: 'researcher',
                  deliveryStatus: 'delivered',
                  reportOutcome: 'failed',
                ),
                'created_at': '2026-12-30T10:00:00Z',
                'updated_at': '2026-12-30T10:01:00Z',
              },
              {
                ..._delegationJson(
                  id: 'req-pi-new-ok',
                  agent: 'researcher',
                  deliveryStatus: 'delivered',
                  reportOutcome: 'completed',
                ),
                'created_at': '2026-12-30T11:00:00Z',
                'updated_at': '2026-12-30T11:02:00Z',
              },
              // build-bot: older completed task, newer failed task -> Last task failed.
              {
                ..._delegationJson(
                  id: 'req-build-old-ok',
                  agent: 'build-bot',
                  deliveryStatus: 'delivered',
                  reportOutcome: 'completed',
                ),
                'created_at': '2026-12-30T09:00:00Z',
                'updated_at': '2026-12-30T09:05:00Z',
              },
              {
                ..._delegationJson(
                  id: 'req-build-new-fail',
                  agent: 'build-bot',
                  deliveryStatus: 'expired',
                ),
                'created_at': '2026-12-30T12:00:00Z',
                'updated_at': '2026-12-30T12:05:00Z',
              },
            ],
          };
        };

        final remoteSession = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        final botsSession = _emptyBotsSession();
        addTearDown(() {
          remoteSession.dispose();
          botsSession.dispose();
        });

        await remoteSession.refreshConfig(explicit: true);
        await remoteSession.refreshDelegations(explicit: true);

        await tester.pumpWidget(
          _app(
            disableAnimations: true,
            child: BotsContent(
              session: botsSession,
              remoteAgentsSession: remoteSession,
              instanceHeader: const Text('Home Hermes'),
              viewState: const BotsViewState(filter: BotsRosterFilter.remote),
              onViewChanged: (_) {},
              onOpenMenu: () {},
              onOpenChat: (_) async {},
              onOpenGroupMemberChat: (_, _) async {},
              onOpenGroup: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const ValueKey('remote-agent-row-researcher')),
            matching: find.text('Ready'),
          ),
          findsOneWidget,
        );
        expect(find.text('Failed'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('remote-agent-row-build-bot')),
            matching: find.text('Last task failed'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'shows unconfigured onboarding state and opens Wing Companion settings',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport()
          ..onGetJson = (_, _) async =>
              throw const DashboardHttpException(404, 'plugins/wing/a2a/v1/config');
        final remoteSession = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        final botsSession = _emptyBotsSession();
        addTearDown(() {
          remoteSession.dispose();
          botsSession.dispose();
        });

        await remoteSession.refreshConfig(explicit: true);
        var openedWingSettings = 0;

        await tester.pumpWidget(
          _app(
            child: BotsContent(
              session: botsSession,
              remoteAgentsSession: remoteSession,
              instanceHeader: const Text('Home Hermes'),
              viewState: const BotsViewState(filter: BotsRosterFilter.remote),
              onViewChanged: (_) {},
              onOpenMenu: () {},
              onOpenChat: (_) async {},
              onOpenGroupMemberChat: (_, _) async {},
              onOpenGroup: (_) async {},
              onOpenWingCompanionSettings: () => openedWingSettings++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('remote-agents-onboarding-card')),
          findsOneWidget,
        );
        expect(
          find.text('Install Wing Companion on default for Remote agents'),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('remote-agents-open-wing-settings')),
        );
        await tester.pump();
        expect(openedWingSettings, 1);
      },
    );
  });

  group('RemoteAgentAddScreen', () {
    testWidgets(
      'live avatar, callback warning, pre-save test connection, default-only profile access, Deploy button, and pending save lock',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        final testGate = Completer<Map<String, dynamic>>();
        final saveGate = Completer<Map<String, dynamic>>();
        var failTest = false;

        transport.onGetJson = (_, _) async => _configJson(
          callbackBaseUrl: '',
          agents: const [],
        );
        transport.onPostJson = (_, _, _) async {
          if (failTest) {
            return {
              'ok': false,
              'message': 'Unauthorized bearer token.',
            };
          }
          return testGate.future;
        };
        transport.onPutJson = (_, _, _) => saveGate.future;

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);

        var configuredCallback = 0;
        String? deployedProfile;
        var pickOversized = true;

        await tester.pumpWidget(
          _app(
            child: RemoteAgentAddScreen(
              session: session,
              onConfigureHostCallback: () => configuredCallback++,
              onOpenDeployWing: (profile) => deployedProfile = profile,
              onPickAvatar: () async => pickOversized
                  ? (contentType: 'image/png', bytes: Uint8List(46 * 1024))
                  : (contentType: 'image/png', bytes: _validPngBytes),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Empty callbackBaseUrl shows warning banner with Configure button.
        expect(
          find.byKey(const ValueKey('remote-agent-callback-warning')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-configure-callback')),
        );
        await tester.pump();
        expect(configuredCallback, 1);

        // Live avatar reacts to agent name, swatch, and shape.
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-name-field')),
          'net-ops',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('remote-agent-color-violet')));
        await tester.tap(find.byKey(const ValueKey('remote-agent-shape-circle')));
        await tester.pump();
        final liveAvatar = tester.widget<RemoteAgentAvatar>(
          find.byKey(const ValueKey('remote-agent-live-avatar')),
        );
        expect(liveAvatar.name, 'net-ops');
        expect(liveAvatar.color, 'violet');
        expect(liveAvatar.shape, 'circle');
        expect(
          find.byKey(const ValueKey('remote-agent-avatar-badge')),
          findsWidgets,
        );

        // Oversized avatar rejected with clear message; valid PNG accepted.
        await tester.tap(find.byKey(const ValueKey('remote-agent-upload-avatar')));
        await tester.pump();
        expect(find.text('Avatar image must be 45 KB or smaller.'), findsOneWidget);

        pickOversized = false;
        await tester.tap(find.byKey(const ValueKey('remote-agent-upload-avatar')));
        await tester.pump();
        expect(find.text('Avatar image must be 45 KB or smaller.'), findsNothing);
        expect(
          find.byKey(const ValueKey('remote-agent-remove-avatar')),
          findsOneWidget,
        );
        // Remove staged avatar so save focuses on saveConfig payload.
        await tester.tap(find.byKey(const ValueKey('remote-agent-remove-avatar')));
        await tester.pump();

        // Enter URL and shared secret.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('remote-agent-test-button')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('remote-agent-url-field')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-url-field')),
          'https://net-ops.example.org',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('remote-agent-secret-field')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-secret-field')),
          'super-secret-bearer',
        );
        await tester.pump();

        // Test connection failure renders error clearly.
        failTest = true;
        await tester.ensureVisible(
          find.byKey(const ValueKey('remote-agent-test-button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('remote-agent-test-button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('remote-agent-test-error')),
          findsOneWidget,
        );
        expect(find.text('Unauthorized bearer token.'), findsOneWidget);

        // Held Test connection shows pending spinner, then discovered Agent Card.
        failTest = false;
        await tester.tap(find.byKey(const ValueKey('remote-agent-test-button')));
        await tester.pump();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('remote-agent-test-button')),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        testGate.complete({
          'ok': true,
          'message': 'Connected to A2A peer.',
          'card': {
            'name': 'NetOps Peer',
            'description': 'Network diagnostics',
            'skills': ['bgp', 'dns'],
          },
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.byKey(const ValueKey('remote-agent-test-result')),
          findsOneWidget,
        );
        expect(find.text('NetOps Peer'), findsOneWidget);
        expect(find.text('Network diagnostics'), findsOneWidget);
        expect(find.text('bgp'), findsOneWidget);
        expect(find.text('dns'), findsOneWidget);

        // Profile access defaults to ['default'] only; non-Wing profile shows Deploy.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('remote-agent-deploy-research')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        final defaultSwitch = tester.widget<Switch>(
          find.descendant(
            of: find.byKey(const ValueKey('remote-agent-profile-default')),
            matching: find.byType(Switch),
          ),
        );
        final opsSwitch = tester.widget<Switch>(
          find.descendant(
            of: find.byKey(const ValueKey('remote-agent-profile-ops-bot')),
            matching: find.byType(Switch),
          ),
        );
        expect(defaultSwitch.value, isTrue);
        expect(opsSwitch.value, isFalse);
        expect(find.text('Install Wing Companion first'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('remote-agent-deploy-research')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-deploy-research')),
        );
        await tester.pump();
        expect(deployedProfile, 'research');

        // Tap Create (✓): pending save locks StudioFormActions and PopScope.
        await tester.tap(find.byKey(const ValueKey('remote-agent-form-confirm')));
        await tester.pump();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('remote-agent-form-confirm')),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        final cancelBtn = tester.widget<IconButton>(
          find.byKey(const ValueKey('remote-agent-form-cancel')),
        );
        expect(cancelBtn.onPressed, isNull);
        final popScope = tester.widget<PopScope>(find.byType(PopScope));
        expect(popScope.canPop, isFalse);

        // Verify payload defaulted allowed_profiles to ['default'] only.
        final putCall = transport.calls.last;
        expect(putCall.method, 'PUT');
        final savedAgents = putCall.body!['agents'] as List;
        expect(savedAgents, hasLength(1));
        expect((savedAgents.single as Map)['allowed_profiles'], ['default']);
        expect((savedAgents.single as Map)['token'], 'super-secret-bearer');

        saveGate.complete(_configJson(revision: 'rev-2'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'create mode partial-failure retry resumes step 2 without duplicate-name rejection',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        var serverAgents = <Map<String, dynamic>>[];
        var serverRevision = 'rev-1';
        var failAvatarUploadOnce = true;
        var failToolsetOnce = true;
        var saveConfigCount = 0;
        var uploadAvatarCount = 0;
        final toolsetCalls = <(String, String)>[];

        transport.onGetJson = (_, _) async => _configJson(
          revision: serverRevision,
          agents: serverAgents,
        );
        transport.onPutJson = (endpoint, body, query) async {
          if (endpoint.endsWith('/avatar')) {
            uploadAvatarCount++;
            if (failAvatarUploadOnce) {
              failAvatarUploadOnce = false;
              throw DashboardHttpException(
                503,
                endpoint,
                responseDetail: 'Avatar storage temporarily unavailable.',
              );
            }
            serverRevision = 'rev-3';
            return {'avatar_hash': 'a' * 64, 'revision': serverRevision};
          }
          saveConfigCount++;
          serverRevision = 'rev-2';
          serverAgents = (body['agents'] as List)
              .cast<Map<String, dynamic>>();
          return _configJson(revision: serverRevision, agents: serverAgents);
        };

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);

        RemoteAgentConfig? poppedResult;
        await tester.pumpWidget(
          _app(
            child: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      poppedResult = await Navigator.of(context)
                          .push<RemoteAgentConfig?>(
                            MaterialPageRoute(
                              builder: (_) => RemoteAgentAddScreen(
                                session: session,
                                onPickAvatar: () async => (
                                  contentType: 'image/png',
                                  bytes: _validPngBytes,
                                ),
                                onEnableToolsetForProfile:
                                    (profile, toolset) async {
                                      toolsetCalls.add((profile, toolset));
                                      if (profile == 'ops-bot' &&
                                          failToolsetOnce) {
                                        failToolsetOnce = false;
                                        return false;
                                      }
                                      return true;
                                    },
                              ),
                            ),
                          );
                    },
                    child: const Text('Open create'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open create'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-name-field')),
          'retry-peer',
        );
        await tester.tap(find.byKey(const ValueKey('remote-agent-upload-avatar')));
        await tester.pump();

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('remote-agent-secret-field')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-url-field')),
          'https://retry-peer.example.org',
        );
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-secret-field')),
          'secret-token',
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('remote-agent-profile-ops-bot')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-profile-ops-bot')),
        );
        await tester.pump();

        // Attempt 1: step 1 (saveConfig) succeeds, step 2a (uploadAvatar) fails.
        await tester.tap(find.byKey(const ValueKey('remote-agent-form-confirm')));
        await tester.pumpAndSettle();
        expect(saveConfigCount, 1);
        expect(uploadAvatarCount, 1);
        expect(find.byType(RemoteAgentAddScreen), findsOneWidget);
        expect(
          find.text('Avatar storage temporarily unavailable.'),
          findsOneWidget,
        );
        expect(
          find.text('A remote agent named "retry-peer" already exists.'),
          findsNothing,
        );

        // Attempt 2: resumes step 2a (succeeds) -> step 2b fails on ops-bot only.
        await tester.tap(find.byKey(const ValueKey('remote-agent-form-confirm')));
        await tester.pumpAndSettle();
        expect(saveConfigCount, 1); // Step 1 NOT re-run!
        expect(uploadAvatarCount, 2);
        expect(toolsetCalls, [
          ('default', 'wing_a2a'),
          ('ops-bot', 'wing_a2a'),
        ]);
        expect(find.byType(RemoteAgentAddScreen), findsOneWidget);
        expect(
          find.textContaining('wing_a2a could not be enabled on ops-bot'),
          findsOneWidget,
        );

        // Attempt 3: resumes ONLY failed ops-bot toolset (no duplicate save or avatar re-upload).
        await tester.tap(find.byKey(const ValueKey('remote-agent-form-confirm')));
        await tester.pumpAndSettle();
        expect(saveConfigCount, 1);
        expect(uploadAvatarCount, 2);
        expect(toolsetCalls, [
          ('default', 'wing_a2a'),
          ('ops-bot', 'wing_a2a'),
          ('ops-bot', 'wing_a2a'),
        ]);
        expect(find.byType(RemoteAgentAddScreen), findsNothing);
        expect(poppedResult?.agent, 'retry-peer');
      },
    );
  });

  group('RemoteAgentDetailScreen', () {
    testWidgets(
      'edits avatar, shape, URL, and secret directly on the landing screen without a duplicate edit route',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        var serverRevision = 'rev-1';
        var serverUrl = 'https://researcher.example.org';
        var serverShape = 'hexagon';
        var serverColor = 'teal';
        String? serverAvatarHash;
        var activeDelegations = <Map<String, dynamic>>[];
        Completer<Map<String, dynamic>>? saveGate;
        var failConnectionOnce = true;

        transport.onGetJson = (endpoint, query) async {
          if (endpoint == RemoteAgentsRepository.configEndpoint) {
            return _configJson(
              revision: serverRevision,
              agents: [
                {
                  'agent': 'researcher',
                  'url': serverUrl,
                  'has_secret': true,
                  'allowed_profiles': ['default'],
                  'appearance': {
                    'shape': serverShape,
                    'color': serverColor,
                    'avatar_hash': ?serverAvatarHash,
                  },
                  'card': {
                    'name': 'Researcher',
                    'description': 'Cluster triage peer',
                    'skills': ['logs'],
                  },
                },
              ],
            );
          }
          return {'requests': activeDelegations};
        };

        transport.onPutJson = (endpoint, body, query) async {
          if (endpoint.endsWith('/avatar')) {
            serverRevision = 'rev-avatar';
            serverAvatarHash = 'a' * 64;
            return {'avatar_hash': serverAvatarHash!, 'revision': serverRevision};
          }
          if (saveGate != null) {
            final gate = saveGate!;
            saveGate = null;
            return gate.future;
          }
          final agents = (body['agents'] as List).cast<Map<String, dynamic>>();
          final updated = agents.firstWhere((m) => m['agent'] == 'researcher');
          if (updated['url'] == 'https://researcher-v2.example.org:9443' &&
              failConnectionOnce) {
            failConnectionOnce = false;
            throw const DashboardHttpException(
              409,
              'plugins/wing/a2a/v1/config',
              responseDetail: 'Settings changed. Reload before saving.',
            );
          }
          serverUrl = updated['url'] as String;
          final appearance = updated['appearance'] as Map<String, dynamic>;
          serverShape = appearance['shape'] as String? ?? serverShape;
          serverColor = appearance['color'] as String? ?? serverColor;
          serverRevision = 'rev-${transport.calls.length}';
          return _configJson(revision: serverRevision, agents: agents);
        };

        transport.onDeleteJson = (endpoint, query) async {
          serverAvatarHash = null;
          serverRevision = 'rev-avatar-deleted';
          return {'revision': serverRevision};
        };

        transport.onPostJson = (_, body, _) async => {
          'ok': true,
          'message': 'Tested ${body['url']}',
        };

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);
        await session.refreshDelegations(agent: 'researcher', explicit: true);

        await tester.pumpWidget(
          _app(
            child: RemoteAgentDetailScreen(
              session: session,
              agentName: 'researcher',
              onPickAvatar: () async => (
                contentType: 'image/png',
                bytes: _validPngBytes,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // No duplicate edit pen icon in the AppBar.
        expect(
          find.byKey(const ValueKey('remote-agent-detail-edit')),
          findsNothing,
        );
        // Upload avatar and shape controls are directly available on landing screen.
        expect(
          find.byKey(const ValueKey('remote-agent-detail-upload-avatar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('detail-shape-circle')),
          findsOneWidget,
        );

        // 1. Tapping avatar uploads custom image and shows Remove avatar action.
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-avatar-button')),
        );
        await tester.pumpAndSettle();
        expect(session.avatarFor('researcher'), _validPngBytes);
        expect(
          find.byKey(const ValueKey('remote-agent-detail-remove-avatar')),
          findsOneWidget,
        );

        // 2. Changing shape directly saves to host config.
        await tester.tap(find.byKey(const ValueKey('detail-shape-circle')));
        await tester.pumpAndSettle();
        expect(session.config!.agents.single.appearance.shape, 'circle');

        // 3. Removing custom avatar clears it cleanly.
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-remove-avatar')),
        );
        await tester.pumpAndSettle();
        expect(session.avatarFor('researcher'), isNull);
        expect(
          find.byKey(const ValueKey('remote-agent-detail-remove-avatar')),
          findsNothing,
        );

        // 4. Inline URL & secret editing directly inside the landing card.
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-edit-connection')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('remote-agent-detail-connection-editor')),
          findsOneWidget,
        );

        // Changing URL without a fresh secret blocks save.
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-detail-url-field')),
          'https://researcher-v2.example.org:9443',
        );
        await tester.pump();
        final putsBefore = transport.calls.where((c) => c.method == 'PUT').length;
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-connection-save')),
        );
        await tester.pump();
        expect(
          find.text(
            'Enter a fresh bearer token (or clear the saved token) when changing the agent URL.',
          ),
          findsOneWidget,
        );
        expect(
          transport.calls.where((c) => c.method == 'PUT').length,
          putsBefore,
        );

        // Entering a fresh secret enables Test connection against edited URL & secret.
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-detail-secret-field')),
          'fresh-rotated-secret',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('remote-agent-detail-test')));
        await tester.pumpAndSettle();
        expect(
          find.text('Tested https://researcher-v2.example.org:9443'),
          findsOneWidget,
        );

        // First save fails -> inline editor stays open with error & draft preserved.
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-connection-save')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('remote-agent-detail-connection-error')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('remote-agent-detail-connection-editor')),
          findsOneWidget,
        );

        // Retry save held -> busy progress indicator and PopScope(canPop: false).
        final retryGate = Completer<Map<String, dynamic>>();
        saveGate = retryGate;
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-connection-save')),
        );
        await tester.pump();
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey('remote-agent-detail-connection-editor'),
            ),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        final popScope = tester.widget<PopScope>(find.byType(PopScope).first);
        expect(popScope.canPop, isFalse);

        serverUrl = 'https://researcher-v2.example.org:9443';
        retryGate.complete(
          _configJson(
            revision: 'rev-saved',
            agents: [
              {
                'agent': 'researcher',
                'url': serverUrl,
                'has_secret': true,
                'allowed_profiles': ['default'],
                'appearance': {'shape': serverShape, 'color': serverColor},
              },
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('remote-agent-detail-connection-editor')),
          findsNothing,
        );
        expect(find.text('https://researcher-v2.example.org:9443'), findsOneWidget);

        // 5. Rotating shared secret with active delegations confirms via adminConfirmAction.
        activeDelegations = [
          _delegationJson(
            id: 'req-inflight',
            agent: 'researcher',
            deliveryStatus: 'accepted',
          ),
        ];
        await session.refreshDelegations(agent: 'researcher', explicit: true);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-edit-connection')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-detail-secret-field')),
          'second-rotated-secret',
        );
        await tester.pump();

        final putsBeforeRotate = transport.calls
            .where((c) => c.method == 'PUT')
            .length;
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-connection-save')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Rotate bearer token for researcher?'), findsOneWidget);
        expect(
          find.textContaining(
            'Changing credentials may affect in-flight polling or signed push callbacks.',
          ),
          findsOneWidget,
        );
        expect(
          transport.calls.where((c) => c.method == 'PUT').length,
          putsBeforeRotate,
        );

        // Cancel leaves editor open without saving.
        await tester.tap(find.byTooltip('Cancel').last);
        await tester.pumpAndSettle();
        expect(
          transport.calls.where((c) => c.method == 'PUT').length,
          putsBeforeRotate,
        );

        // Confirm saves rotated secret and closes inline editor.
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-connection-save')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Rotate token and save').last);
        await tester.pumpAndSettle();
        final putCall = transport.calls.lastWhere((c) => c.method == 'PUT');
        final savedAgents = (putCall.body!['agents'] as List).cast<Map>();
        final researcherAgent = savedAgents.firstWhere((m) => m['agent'] == 'researcher');
        expect(researcherAgent['token'], 'second-rotated-secret');
        expect(
          find.byKey(const ValueKey('remote-agent-detail-connection-editor')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'shows Upload avatar button by default even when onPickAvatar is omitted',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport()
          ..onGetJson = (endpoint, _) async =>
              endpoint == RemoteAgentsRepository.configEndpoint
              ? _configJson()
              : {'requests': const <Map<String, dynamic>>[]};

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);
        await session.refreshDelegations(agent: 'researcher', explicit: true);

        await tester.pumpWidget(
          _app(
            child: RemoteAgentDetailScreen(
              session: session,
              agentName: 'researcher',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('remote-agent-detail-upload-avatar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('remote-agent-detail-avatar-button')),
          findsOneWidget,
        );
      },
    );
    testWidgets(
      'held two-step profile grant under one loading cue, partial-failure recovery, Test connection, Remove confirm, Delegations tap, and Delegate via sheet',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        var allowedProfiles = ['default'];
        Completer<Map<String, dynamic>>? saveGate;
        var failRemoveOnce = true;

        transport.onGetJson = (endpoint, query) async {
          if (endpoint == RemoteAgentsRepository.configEndpoint) {
            return _configJson(
              agents: [
                {
                  'agent': 'researcher',
                  'url': 'https://researcher.example.org',
                  'has_secret': true,
                  'allowed_profiles': allowedProfiles,
                  'appearance': {'shape': 'hexagon', 'color': 'teal'},
                  'card': {
                    'name': 'Researcher',
                    'description': 'Cluster triage peer',
                    'skills': ['logs', 'metrics'],
                  },
                },
              ],
            );
          }
          return {
            'requests': [
              _delegationJson(
                id: 'req-1',
                agent: 'researcher',
                originProfile: 'ops-bot',
                deliveryStatus: 'accepted',
                taskPreview: 'Audit node memory',
              ),
              _delegationJson(
                id: 'req-2',
                agent: 'researcher',
                originProfile: 'default',
                deliveryStatus: 'delivered',
                reportOutcome: 'needs_input',
                question: 'Should I drain node-02?',
              ),
            ],
          };
        };

        transport.onPutJson = (endpoint, body, query) async {
          if (saveGate != null) {
            final gate = saveGate!;
            saveGate = null;
            return gate.future;
          }
          final agents = body['agents'] as List;
          if (agents.isEmpty && failRemoveOnce) {
            failRemoveOnce = false;
            throw const DashboardHttpException(
              409,
              'plugins/wing/a2a/v1/config',
              responseDetail: 'Revision mismatch',
            );
          }
          return _configJson(
            revision: 'rev-next',
            agents: agents.cast<Map<String, dynamic>>(),
          );
        };

        transport.onPostJson = (_, _, _) async => {
          'ok': true,
          'message': 'Peer healthy.',
          'card': {
            'name': 'Researcher',
            'description': 'Cluster triage peer',
            'skills': ['logs', 'metrics', 'alerts'],
          },
        };

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);
        await session.refreshDelegations(agent: 'researcher', explicit: true);

        Completer<bool>? toolsetGate;
        final toolsetCalls = <(String, String)>[];
        (String, String)? delegatedVia;
        RemoteDelegation? openedDelegation;

        await tester.pumpWidget(
          _app(
            child: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => RemoteAgentDetailScreen(
                            session: session,
                            agentName: 'researcher',
                            onEnableToolsetForProfile: (profile, toolset) {
                              toolsetCalls.add((profile, toolset));
                              return toolsetGate!.future;
                            },
                            onDelegateVia: (profile, agent) async {
                              delegatedVia = (profile, agent);
                            },
                            onOpenDelegationChat: (delegation) async {
                              openedDelegation = delegation;
                            },
                          ),
                        ),
                      );
                    },
                    child: const Text('Open detail'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open detail'));
        await tester.pumpAndSettle();
        expect(find.byType(RemoteAgentDetailScreen), findsOneWidget);

        // 1. Test connection button refreshes card and shows confirmation.
        await tester.tap(find.byKey(const ValueKey('remote-agent-detail-test')));
        await tester.pumpAndSettle();
        expect(find.text('Peer healthy.'), findsOneWidget);
        expect(find.text('alerts'), findsOneWidget);

        // 2. Delegate via… opens bottom sheet listing allowed profiles.
        await tester.tap(find.byKey(const ValueKey('remote-agent-delegate-via')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('delegate-via-profile-default')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('delegate-via-profile-default')));
        await tester.pumpAndSettle();
        expect(delegatedVia, ('default', 'researcher'));

        // 3. Held two-step profile grant under ONE header loading cue + partial-failure recovery.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('detail-profile-switch-ops-bot')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        final grantSaveGate = Completer<Map<String, dynamic>>();
        saveGate = grantSaveGate;
        toolsetGate = Completer<bool>();

        await tester.tap(
          find.byKey(const ValueKey('detail-profile-switch-ops-bot')),
        );
        await tester.pump();

        // Step 1 held: header StudioPageLoading active, no duplicate spinner in profile card.
        final step1Loading = tester.widget<StudioPageLoading>(
          find.byKey(const ValueKey('remote-agent-detail-page-loading')),
        );
        expect(step1Loading.active, isTrue);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('remote-agent-profile-access-card')),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );

        // Complete step 1 -> step 2 (wing_a2a enable) still held under same single loading cue.
        allowedProfiles = ['default', 'ops-bot'];
        grantSaveGate.complete(
          _configJson(
            revision: 'rev-2',
            agents: [
              {
                'agent': 'researcher',
                'url': 'https://researcher.example.org',
                'has_secret': true,
                'allowed_profiles': allowedProfiles,
                'appearance': {'shape': 'hexagon', 'color': 'teal'},
              },
            ],
          ),
        );
        await tester.pump();
        expect(toolsetCalls, [('ops-bot', 'wing_a2a')]);
        final step2Loading = tester.widget<StudioPageLoading>(
          find.byKey(const ValueKey('remote-agent-detail-page-loading')),
        );
        expect(step2Loading.active, isTrue);

        // Step 2 fails -> honest partial-failure recovery with Retry button.
        toolsetGate.complete(false);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('remote-agent-profile-access-error')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Allowed ops-bot on default, but wing_a2a could not be enabled'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('remote-agent-profile-retry-toolset')),
          findsOneWidget,
        );

        // Retry step 2 succeeds and clears partial failure cleanly.
        toolsetGate = Completer<bool>()..complete(true);
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-profile-retry-toolset')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('remote-agent-profile-access-error')),
          findsNothing,
        );
        expect(toolsetCalls, [('ops-bot', 'wing_a2a'), ('ops-bot', 'wing_a2a')]);

        // 4. Delegations card shows rows & tap opens originating chat.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('remote-delegation-req-2')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Working'), findsOneWidget);
        expect(find.text('Needs input'), findsOneWidget);
        expect(find.text('Should I drain node-02?'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('remote-delegation-req-2')));
        await tester.pump();
        expect(openedDelegation?.id, 'req-2');
        expect(openedDelegation?.sessionId, 'sess-1');

        // 5. Remove via adminConfirmAction warns on pending delegations, accurately
        // describes api.py removal semantics without promising .env deletion, holds
        // busy lock, keeps dialog open on failure with inline error, and pops on retry success.
        await tester.tap(find.byKey(const ValueKey('remote-agent-detail-remove')));
        await tester.pumpAndSettle();
        expect(find.text('Remove researcher?'), findsOneWidget);
        expect(find.textContaining('2 active delegations pending'), findsOneWidget);
        expect(
          find.textContaining(
            'Its .env credential remains in default until rotated or removed manually.',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('clears its stored secret'),
          findsNothing,
        );

        // First attempt fails -> dialog stays open with inline error.
        await tester.tap(find.byTooltip('Remove remote agent').last);
        await tester.pumpAndSettle();
        expect(find.text('Remove researcher?'), findsOneWidget);
        expect(find.text('Revision mismatch'), findsOneWidget);

        // Retry held -> dialog stays mounted with busy spinner & PopScope(canPop: false).
        final removeSaveGate = Completer<Map<String, dynamic>>();
        saveGate = removeSaveGate;
        await tester.tap(find.byTooltip('Remove remote agent').last);
        await tester.pump();
        expect(find.text('Remove researcher?'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        final dialogPopScope = tester.widget<PopScope>(find.byType(PopScope).last);
        expect(dialogPopScope.canPop, isFalse);

        removeSaveGate.complete(_configJson(revision: 'rev-3', agents: const []));
        await tester.pumpAndSettle();
        expect(find.byType(RemoteAgentDetailScreen), findsNothing);
      },
    );

    testWidgets(
      'retires safely when user departs while two-step profile grant is held',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final saveGate = Completer<Map<String, dynamic>>();
        final transport = _FakeRemoteAgentsTransport()
          ..onGetJson = (endpoint, query) async {
            if (endpoint == RemoteAgentsRepository.configEndpoint) {
              return _configJson();
            }
            return {'requests': const <Map<String, dynamic>>[]};
          }
          ..onPutJson = (_, _, _) => saveGate.future;

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);

        await tester.pumpWidget(
          _app(
            child: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => RemoteAgentDetailScreen(
                            session: session,
                            agentName: 'researcher',
                            onEnableToolsetForProfile: (_, _) async => true,
                          ),
                        ),
                      );
                    },
                    child: const Text('Go detail'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Go detail'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('detail-profile-switch-ops-bot')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(
          find.byKey(const ValueKey('detail-profile-switch-ops-bot')),
        );
        await tester.pump();

        // Depart while step 1 is still held.
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.pop();
        await tester.pumpAndSettle();
        expect(find.byType(RemoteAgentDetailScreen), findsNothing);

        // Complete held request after departure — must not throw.
        saveGate.complete(_configJson(revision: 'rev-2'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    for (final brightness in [Brightness.dark, Brightness.light]) {
      for (final layout in [
        (width: 390.0, scale: 1.0, label: '390dp/100%'),
        (width: 320.0, scale: 2.0, label: '320dp/200%'),
      ]) {
        testWidgets(
          'renders cleanly without overflow in ${brightness.name} at ${layout.label}',
          (tester) async {
            tester.view.physicalSize = Size(layout.width, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);

            final transport = _FakeRemoteAgentsTransport()
              ..onGetJson = (endpoint, query) async {
                if (endpoint == RemoteAgentsRepository.configEndpoint) {
                  return _configJson();
                }
                return {
                  'requests': [
                    _delegationJson(
                      id: 'req-ok',
                      agent: 'researcher',
                      deliveryStatus: 'delivered',
                      reportOutcome: 'completed',
                      taskPreview: 'Verify backup snapshots across cluster',
                    ),
                  ],
                };
              };

            final session = RemoteAgentsSession(
              repository: RemoteAgentsRepository(transport: transport),
            );
            addTearDown(session.dispose);
            await session.refreshConfig(explicit: true);
            await session.refreshDelegations(agent: 'researcher', explicit: true);

            await _ensureCaptureFonts();
            await tester.pumpWidget(
              RepaintBoundary(
                key: const ValueKey('capture-remote-agent-detail'),
                child: _app(
                  brightness: brightness,
                  size: Size(layout.width, 844),
                  textScale: layout.scale,
                  disableAnimations: true,
                  child: RemoteAgentDetailScreen(
                    session: session,
                    agentName: 'researcher',
                    onOpenDeployWing: (_) {},
                    onDelegateVia: (_, _) async {},
                    onOpenDelegationChat: (_) async {},
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            final tag =
                '${brightness.name}-${layout.width.toInt()}-${(layout.scale * 100).toInt()}';
            await _captureBoundary(tester, 'landing-$tag');

            expect(
              find.byKey(const ValueKey('remote-agent-identity-card')),
              findsOneWidget,
            );
            // Open inline connection editor and verify zero overflow at this width/scale too.
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('remote-agent-detail-edit-connection')),
              250,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.byKey(const ValueKey('remote-agent-detail-edit-connection')),
            );
            await tester.pumpAndSettle();
            await _captureBoundary(tester, 'inline-edit-$tag');
            expect(
              find.byKey(
                const ValueKey('remote-agent-detail-connection-editor'),
              ),
              findsOneWidget,
            );
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('remote-agent-profile-access-card')),
              250,
              scrollable: find.byType(Scrollable).first,
            );
            expect(
              find.byKey(const ValueKey('remote-agent-profile-access-card')),
              findsOneWidget,
            );
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('remote-agent-delegations-card')),
              250,
              scrollable: find.byType(Scrollable).first,
            );
            expect(
              find.byKey(const ValueKey('remote-agent-delegations-card')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets(
      'agent-scoped detail refresh does not clobber other agents on shared session delegations',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        transport.onGetJson = (endpoint, query) async {
          if (endpoint == RemoteAgentsRepository.configEndpoint) {
            return _configJson();
          }
          if (query['agent'] == 'researcher') {
            return {
              'requests': [
                _delegationJson(
                  id: 'req-pi-detail',
                  agent: 'researcher',
                  deliveryStatus: 'accepted',
                  taskPreview: 'Inspect researcher logs',
                ),
              ],
            };
          }
          return {
            'requests': [
              _delegationJson(
                id: 'req-pi-roster',
                agent: 'researcher',
                deliveryStatus: 'accepted',
              ),
              _delegationJson(
                id: 'req-build-roster',
                agent: 'build-bot',
                deliveryStatus: 'delivered',
                reportOutcome: 'needs_input',
                question: 'Approve build release?',
              ),
            ],
          };
        };

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);
        await session.refreshDelegations(explicit: true);
        expect(session.delegations.map((r) => r.id), [
          'req-pi-roster',
          'req-build-roster',
        ]);

        await tester.pumpWidget(
          _app(
            disableAnimations: true,
            child: RemoteAgentDetailScreen(
              session: session,
              agentName: 'researcher',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Detail screen loaded researcher's scoped delegations without wiping build-bot.
        expect(session.delegationsForAgent('researcher').map((r) => r.id), [
          'req-pi-detail',
        ]);
        expect(session.delegations.map((r) => r.id), [
          'req-pi-roster',
          'req-build-roster',
        ]);
        expect(session.delegationsForAgent('build-bot').map((r) => r.id), [
          'req-build-roster',
        ]);
      },
    );
  });

  group('AdminPluginDetailPage Remote agents (Host) section', () {
    testWidgets(
      'on default profile: shows receiver pill, saves Callback base URL via StudioFormActions with CAS revision and restart notice, and opens Bots → Remote',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final toolsetWrites = <(String, bool)>[];
        final server = _wingDetailServer(
          profileName: 'default',
          initialA2aEnabled: false,
          onToolsetWrite: (name, enabled) => toolsetWrites.add((name, enabled)),
        );
        final pluginsSession = ProfilePluginsSession(
          server.profile('default'),
          readWingRelease: ({bool forceRefresh = false}) async =>
              WingPluginRelease(
                WingPluginVersion.parse('1.2.0')!,
                'a39afe7ae4acc2f2da50d73b6a117a5ce2f61e1a',
              ),
        );
        await pluginsSession.refresh();

        final remoteTransport = _FakeRemoteAgentsTransport();
        remoteTransport.onGetJson = (_, _) async => _configJson(
          revision: 'rev-10',
          callbackBaseUrl: 'https://old.example.org',
        );
        remoteTransport.onPutJson = (_, body, _) async => _configJson(
          revision: 'rev-11',
          callbackBaseUrl: body['callback_base_url'] as String,
        );
        final remoteSession = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: remoteTransport),
          profile: 'default',
        );
        await remoteSession.refreshConfig(explicit: true);
        addTearDown(() {
          remoteSession.dispose();
          pluginsSession.dispose();
          server.close();
        });

        var openedBotsRemote = 0;

        await tester.pumpWidget(
          _app(
            child: AdminPluginDetailPage(
              session: pluginsSession,
              pluginKey: 'wing',
              remoteAgentsSession: remoteSession,
              onOpenRemoteAgents: () => openedBotsRemote++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('wing-remote-open-bots-remote')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('wing-remote-open-bots-remote')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Remote agents (Host)'), findsOneWidget);
        expect(find.text('Push & polling ready'), findsOneWidget);
        expect(find.text('2 configured remote agents'), findsOneWidget);

        // Toggle wing_a2a toolset on.
        await tester.ensureVisible(find.byKey(const ValueKey('wing-toolset-a2a')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('wing-toolset-a2a')));
        await tester.pumpAndSettle();
        expect(toolsetWrites, [('wing_a2a', true)]);

        // Edit Callback base URL and save via StudioFormActions.
        await tester.ensureVisible(
          find.byKey(const ValueKey('wing-remote-callback-url')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('wing-remote-callback-url')),
          'https://hermes.example.org',
        );
        await tester.pump();
        await tester.ensureVisible(
          find.byKey(const ValueKey('wing-remote-callback-save')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('wing-remote-callback-save')));
        await tester.pumpAndSettle();

        final putCall = remoteTransport.calls.lastWhere((c) => c.method == 'PUT');
        expect(putCall.body?['revision'], 'rev-10');
        expect(putCall.body?['callback_base_url'], 'https://hermes.example.org');
        expect(
          find.byKey(const ValueKey('wing-remote-callback-restart-notice')),
          findsOneWidget,
        );

        // Open Bots → Remote shortcut works.
        await tester.ensureVisible(
          find.byKey(const ValueKey('wing-remote-open-bots-remote')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('wing-remote-open-bots-remote')));
        await tester.pump();
        expect(openedBotsRemote, 1);
      },
    );

    testWidgets(
      'on non-default profile: shows central host hint, one-tap Switch to default, and local wing_a2a toggle',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final toolsetWrites = <(String, bool)>[];
        final server = _wingDetailServer(
          profileName: 'work',
          initialA2aEnabled: false,
          onToolsetWrite: (name, enabled) => toolsetWrites.add((name, enabled)),
        );
        final pluginsSession = ProfilePluginsSession(
          server.profile('work'),
          readWingRelease: ({bool forceRefresh = false}) async =>
              WingPluginRelease(
                WingPluginVersion.parse('1.2.0')!,
                'a39afe7ae4acc2f2da50d73b6a117a5ce2f61e1a',
              ),
        );
        await pluginsSession.refresh();
        addTearDown(() {
          pluginsSession.dispose();
          server.close();
        });

        var switchedToDefault = 0;

        await tester.pumpWidget(
          _app(
            child: AdminPluginDetailPage(
              session: pluginsSession,
              pluginKey: 'wing',
              onSwitchToDefaultProfile: () => switchedToDefault++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('wing-remote-switch-to-default')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('wing-remote-switch-to-default')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Remote agents (Host)'), findsOneWidget);
        expect(
          find.text(
            'Host callback receiver and remote agent registry run centrally on default.',
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('wing-remote-callback-url')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const ValueKey('wing-remote-switch-to-default')),
        );
        await tester.pump();
        expect(switchedToDefault, 1);

        // Local wing_a2a toggle works on the non-default profile.
        await tester.ensureVisible(find.byKey(const ValueKey('wing-toolset-a2a')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('wing-toolset-a2a')));
        await tester.pumpAndSettle();
        expect(toolsetWrites, [('wing_a2a', true)]);
      },
    );
  });

  group('Standard A2A polling mode, optional token, and cancellation', () {
    testWidgets(
      'Bots → Remote works with empty callback URL and RemoteAgentAddScreen saves an open peer without a bearer token',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        var agents = <Map<String, dynamic>>[];
        transport.onGetJson = (endpoint, _) async {
          if (endpoint == RemoteAgentsRepository.requestsEndpoint) {
            return {'requests': const <Map<String, dynamic>>[]};
          }
          return _configJson(callbackBaseUrl: '', agents: agents);
        };
        transport.onPutJson = (_, body, _) async {
          agents = [
            for (final item in (body['agents'] as List))
              {
                ...Map<String, dynamic>.from(item as Map),
                'has_secret': false,
              },
          ];
          return _configJson(
            revision: 'rev-open-1',
            callbackBaseUrl: '',
            agents: agents,
          );
        };

        final remoteSession = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        final botsSession = _emptyBotsSession();
        addTearDown(() {
          remoteSession.dispose();
          botsSession.dispose();
        });
        await remoteSession.refreshConfig(explicit: true);

        await tester.pumpWidget(
          _app(
            child: BotsContent(
              session: botsSession,
              remoteAgentsSession: remoteSession,
              instanceHeader: const Text('Home Hermes'),
              viewState: const BotsViewState(filter: BotsRosterFilter.remote),
              onViewChanged: (_) {},
              onOpenMenu: () {},
              onOpenChat: (_) async {},
              onOpenGroupMemberChat: (_, _) async {},
              onOpenGroup: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Polling ready · Push callbacks optional'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('remote-agents-onboarding-card')),
          findsNothing,
        );

        await tester.pumpWidget(
          _app(
            child: RemoteAgentAddScreen(session: remoteSession),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-name-field')),
          'local-hermes',
        );
        await tester.enterText(
          find.byKey(const ValueKey('remote-agent-url-field')),
          'http://127.0.0.1:9900/agents/ops',
        );
        await tester.pump();

        // Save with empty bearer token succeeds cleanly.
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-form-confirm')),
        );
        await tester.pumpAndSettle();
        final putCall = transport.calls.lastWhere((c) => c.method == 'PUT');
        final savedList = putCall.body?['agents'] as List;
        expect(savedList, hasLength(1));
        expect((savedList.first as Map)['agent'], 'local-hermes');
        expect((savedList.first as Map).containsKey('token'), isFalse);
      },
    );

    testWidgets(
      'RemoteAgentDetailScreen cancels an active delegation via icon-only button and adminConfirmAction',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final transport = _FakeRemoteAgentsTransport();
        var delegationStatus = 'accepted';
        transport.onGetJson = (endpoint, _) async {
          if (endpoint == RemoteAgentsRepository.requestsEndpoint) {
            return {
              'requests': [
                {
                  ..._delegationJson(
                    id: 'req-active-1',
                    agent: 'researcher',
                    deliveryStatus: delegationStatus,
                  ),
                  'status_text': 'Inspecting pods',
                },
              ],
            };
          }
          return _configJson(
            agents: [
              {
                'agent': 'researcher',
                'url': 'https://researcher.example.org',
                'has_secret': false,
                'allowed_profiles': ['default'],
                'appearance': {'shape': 'hexagon', 'color': 'teal'},
                'card': {
                  'name': 'Researcher',
                  'description': 'Ops peer',
                  'skills': ['logs'],
                  'push_notifications': false,
                  'protocol_version': '1.0',
                },
              },
            ],
          );
        };
        transport.onPostJson = (endpoint, _, _) async {
          if (endpoint ==
              RemoteAgentsRepository.cancelRequestEndpoint('req-active-1')) {
            delegationStatus = 'canceled';
            return {'request_id': 'req-active-1', 'status': 'canceled'};
          }
          return {'ok': true, 'message': 'Connected'};
        };

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);
        await session.refreshDelegations(agent: 'researcher', explicit: true);

        await tester.pumpWidget(
          _app(
            child: RemoteAgentDetailScreen(
              session: session,
              agentName: 'researcher',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('A2A 1.0 · Polling'), findsOneWidget);

        final cancelBtn = find.byKey(
          const ValueKey('remote-delegation-cancel-req-active-1'),
        );
        await tester.scrollUntilVisible(
          cancelBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(cancelBtn);
        await tester.pumpAndSettle();
        expect(find.text('Inspecting pods'), findsOneWidget);

        await tester.tap(cancelBtn);
        await tester.pumpAndSettle();
        expect(find.text('Cancel delegation to researcher?'), findsOneWidget);

        await tester.tap(find.byTooltip('Cancel delegation').last);
        await tester.pumpAndSettle();

        expect(
          transport.calls.any(
            (c) =>
                c.method == 'POST' &&
                c.endpoint ==
                    RemoteAgentsRepository.cancelRequestEndpoint('req-active-1'),
          ),
          isTrue,
        );
        expect(find.text('Canceled'), findsOneWidget);
        expect(cancelBtn, findsNothing);
      },
    );

    testWidgets(
      'RemoteDelegationSentCard renders collapsed live/paused states, manual Check now pull, expand, and settled state',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final sent = RemoteDelegationSentEnvelope.tryParse(
          arguments: const {
            'agent': 'researcher',
            'task': 'Inspect overnight backup logs and verify checksums.',
          },
          resultText:
              '{"request_id":"req-sent-1","status":"accepted","delivery_mode":"polling"}',
        )!;
        expect(sent.requestId, 'req-sent-1');
        expect(sent.initialDeliveryMode, 'polling');

        // List-only calls must NOT materialize as sent delegation cards.
        expect(
          RemoteDelegationSentEnvelope.tryParse(
            arguments: const {},
            resultText: '{"agents":["researcher"]}',
          ),
          isNull,
        );

        var checkCalls = 0;
        Completer<void>? pendingCheck;
        final fixedNow = DateTime(2026, 12, 31, 16, 21, 30);
        final pausedDelegation = RemoteDelegation(
          id: 'req-sent-1',
          originProfile: 'default',
          agent: 'researcher',
          sessionId: 'sess-1',
          deliveryStatus: RemoteDelegationDeliveryStatus.accepted,
          createdAt: fixedNow.subtract(const Duration(minutes: 35)),
          updatedAt: fixedNow.subtract(const Duration(minutes: 5)),
          expiresAt: fixedNow.add(const Duration(hours: 20)),
          taskPreview: 'Inspect overnight backup logs',
          deliveryMode: 'polling',
          pollState: 'paused',
          lastCheckedAt: fixedNow.subtract(const Duration(minutes: 5)),
          canCheck: true,
        );

        await tester.pumpWidget(
          _app(
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: RemoteDelegationSentCard(
                  sent: sent,
                  delegation: pausedDelegation,
                  clock: () => fixedNow,
                  onCheckNow: () {
                    checkCalls++;
                    pendingCheck = Completer<void>();
                    return pendingCheck!.future;
                  },
                  onCancel: () async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Collapsed by default: shows agent, Auto-check paused pill, concise footer, and manual Check now button.
        expect(find.text('researcher'), findsOneWidget);
        expect(find.text('Auto-check paused'), findsOneWidget);
        expect(find.text('Tap check to pull latest status'), findsOneWidget);
        expect(find.textContaining('Last checked 5m ago'), findsOneWidget);
        expect(find.textContaining('Paused ·'), findsNothing);
        expect(find.byKey(const ValueKey(('remote-sent-body', 'req-sent-1'))), findsNothing);
        expect(find.byKey(const ValueKey(('remote-sent-preview', 'req-sent-1'))), findsOneWidget);
        // Idle paused card does not animate ChatWorkingBorder.
        expect(
          tester.widget<ChatWorkingBorder>(find.byType(ChatWorkingBorder)).working,
          isFalse,
        );

        // Tap manual Check now button: animates ChatWorkingBorder while held, then stops when settled.
        await tester.tap(find.byKey(const ValueKey(('remote-sent-check', 'req-sent-1'))));
        await tester.pump();
        expect(checkCalls, 1);
        expect(
          tester.widget<ChatWorkingBorder>(find.byType(ChatWorkingBorder)).working,
          isTrue,
        );
        pendingCheck!.complete();
        await tester.pumpAndSettle();
        expect(
          tester.widget<ChatWorkingBorder>(find.byType(ChatWorkingBorder)).working,
          isFalse,
        );

        // Tap header to expand full sent task & Request ID.
        await tester.tap(find.byKey(const ValueKey(('remote-sent-header', 'req-sent-1'))));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey(('remote-sent-body', 'req-sent-1'))), findsOneWidget);
        expect(find.text('Request ID: req-sent-1'), findsOneWidget);
      },
    );

    testWidgets(
      'RemoteDelegationSentCard shows Polling pill with non-redundant Last checked footer and human-friendly relative ages',
      (tester) async {
        final now = DateTime(2026, 12, 31, 16, 21, 30);
        // Exact relative-age boundaries (including clock skew and 45-59s without 0m ago).
        expect(
          RemoteDelegationSentCard.formatRelativeTime(
            now.add(const Duration(seconds: 15)),
            now: now,
          ),
          '<1m ago',
        );
        expect(
          RemoteDelegationSentCard.formatRelativeTime(now, now: now),
          '<1m ago',
        );
        expect(
          RemoteDelegationSentCard.formatRelativeTime(
            now.subtract(const Duration(seconds: 45)),
            now: now,
          ),
          '<1m ago',
        );
        expect(
          RemoteDelegationSentCard.formatRelativeTime(
            now.subtract(const Duration(seconds: 59)),
            now: now,
          ),
          '<1m ago',
        );
        expect(
          RemoteDelegationSentCard.formatRelativeTime(
            now.subtract(const Duration(seconds: 60)),
            now: now,
          ),
          '1m ago',
        );
        expect(
          RemoteDelegationSentCard.formatRelativeTime(
            now.subtract(const Duration(minutes: 59)),
            now: now,
          ),
          '59m ago',
        );
        expect(
          RemoteDelegationSentCard.formatRelativeTime(
            now.subtract(const Duration(hours: 1)),
            now: now,
          ),
          '1h ago',
        );
        expect(
          RemoteDelegationSentCard.formatRelativeTime(
            now.subtract(const Duration(hours: 23)),
            now: now,
          ),
          '23h ago',
        );
        expect(
          RemoteDelegationSentCard.formatRelativeTime(
            now.subtract(const Duration(hours: 24)),
            now: now,
          ),
          '1d ago',
        );

        final sent = RemoteDelegationSentEnvelope.tryParse(
          arguments: const {
            'agent': 'pi-rse',
            'task': 'Check cluster health on pi-rse.',
          },
          resultText:
              '{"request_id":"req-poll-1","status":"accepted","delivery_mode":"polling"}',
        )!;
        final livePolling = RemoteDelegation(
          id: 'req-poll-1',
          originProfile: 'default',
          agent: 'pi-rse',
          sessionId: 'sess-1',
          deliveryStatus: RemoteDelegationDeliveryStatus.accepted,
          createdAt: DateTime(2026, 12, 31, 16, 21, 0),
          updatedAt: now.subtract(const Duration(seconds: 12)),
          expiresAt: now.add(const Duration(hours: 20)),
          taskPreview: 'Check cluster health on pi-rse.',
          deliveryMode: 'polling',
          pollState: 'active',
          lastCheckedAt: now.subtract(const Duration(seconds: 12)),
          canCheck: true,
        );

        await _ensureCaptureFonts();

        for (final (brightness, width, scale, label) in const [
          (Brightness.dark, 390.0, 1.0, 'sent-polling-dark-normal'),
          (Brightness.light, 390.0, 1.0, 'sent-polling-light-normal'),
          (Brightness.dark, 320.0, 2.0, 'sent-polling-dark-large'),
          (Brightness.light, 320.0, 2.0, 'sent-polling-light-large'),
        ]) {
          tester.view.physicalSize = Size(width, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final checkCompleter = Completer<void>();
          await tester.pumpWidget(
            KeyedSubtree(
              key: ValueKey((brightness, width, scale)),
              child: _app(
                brightness: brightness,
                size: Size(width, 844),
                textScale: scale,
                disableAnimations: false,
                child: RepaintBoundary(
                  key: const ValueKey('capture-remote-agent-detail'),
                  child: Scaffold(
                    body: Padding(
                      padding: const EdgeInsets.all(16),
                      child: RemoteDelegationSentCard(
                        sent: sent,
                        delegation: livePolling,
                        clock: () => now,
                        onCheckNow: () => checkCompleter.future,
                        onCancel: () async {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 550));
          expect(tester.takeException(), isNull);
          await _captureBoundary(tester, label);

          // Active polling pill renders the shared travelling ChatWorkingBorder (not the outer card).
          final pill = find.byKey(
            const ValueKey(('remote-sent-status-pill', 'req-poll-1')),
          );
          final bubble = find.byKey(
            const ValueKey(('remote-sent-bubble', 'req-poll-1')),
          );
          final borderFinder = find.ancestor(
            of: pill,
            matching: find.byType(ChatWorkingBorder),
          );
          expect(borderFinder, findsOneWidget);
          expect(
            find.ancestor(of: bubble, matching: find.byType(ChatWorkingBorder)),
            findsNothing,
          );
          final border = tester.widget<ChatWorkingBorder>(borderFinder);
          expect(border.working, isTrue);
          expect(border.borderRadius, WingRadius.control);

          // Pill says Polling (not Checking); footer says Last checked <1m ago without repeating Polling.
          final footer = find.byKey(
            const ValueKey(('remote-sent-footer', 'req-poll-1')),
          );
          expect(find.descendant(of: pill, matching: find.text('Polling')), findsOneWidget);
          expect(find.descendant(of: pill, matching: find.text('Checking')), findsNothing);
          expect(
            find.descendant(of: footer, matching: find.textContaining('Last checked <1m ago')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: footer, matching: find.textContaining('Polling')),
            findsNothing,
          );
          expect(
            find.descendant(of: footer, matching: find.textContaining('just now')),
            findsNothing,
          );

          // Tapping manual Check now holds immediate feedback without duplicating Checking in the pill.
          await tester.tap(
            find.byKey(const ValueKey(('remote-sent-check', 'req-poll-1'))),
          );
          await tester.pump();
          expect(find.descendant(of: pill, matching: find.text('Polling')), findsOneWidget);
          expect(
            find.descendant(of: footer, matching: find.textContaining('Checking…')),
            findsOneWidget,
          );

          checkCompleter.complete();
          await tester.pump();
          expect(
            find.descendant(of: footer, matching: find.textContaining('Last checked <1m ago')),
            findsOneWidget,
          );
        }
      },
    );

    testWidgets(
      'RemoteDeliveryScenarioBanner classifies Instant push, Push available, Auto-check polling, and Sync only',
      (tester) async {
        final pushCard = RemoteAgentCard(
          name: 'Push Agent',
          pushNotifications: true,
          pollingSupported: true,
          protocolVersion: '1.0',
        );
        final pollCard = RemoteAgentCard(
          name: 'Poll Agent',
          pushNotifications: false,
          pollingSupported: true,
          protocolVersion: '1.0',
        );
        final syncCard = RemoteAgentCard(
          name: 'Sync Agent',
          pushNotifications: false,
          pollingSupported: false,
          protocolVersion: '1.0',
        );

        expect(
          resolveRemoteAgentDeliveryScenario(
            pushCard,
            hostHasCallback: true,
            receiverReady: true,
          ).kind,
          RemoteAgentDeliveryScenarioKind.instantPush,
        );
        expect(
          resolveRemoteAgentDeliveryScenario(
            pushCard,
            hostHasCallback: false,
            receiverReady: true,
          ).kind,
          RemoteAgentDeliveryScenarioKind.pushCallbackNeeded,
        );
        expect(
          resolveRemoteAgentDeliveryScenario(
            pollCard,
            hostHasCallback: false,
            receiverReady: true,
          ).kind,
          RemoteAgentDeliveryScenarioKind.polling,
        );
        expect(
          resolveRemoteAgentDeliveryScenario(
            syncCard,
            hostHasCallback: false,
            receiverReady: true,
          ).kind,
          RemoteAgentDeliveryScenarioKind.syncOnly,
        );

        var configuredPush = 0;
        await tester.pumpWidget(
          _app(
            child: Scaffold(
              body: Column(
                children: [
                  RemoteDeliveryScenarioBanner(
                    card: pushCard,
                    hostHasCallback: false,
                    receiverReady: true,
                    onConfigureHostCallback: () => configuredPush++,
                  ),
                  RemoteDeliveryScenarioBanner(
                    card: syncCard,
                    hostHasCallback: false,
                    receiverReady: true,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Push available · Callback not set'), findsOneWidget);
        expect(find.text('Sync only · No polling'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('remote-scenario-configure-push')));
        await tester.pump();
        expect(configuredPush, 1);
      },
    );

    testWidgets(
      'RemoteAgentAddScreen and RemoteAgentDetailScreen use generic placeholder hints',
      (tester) async {
        final transport = _FakeRemoteAgentsTransport()
          ..onGetJson = (path, query) async {
            if (path == 'plugins/wing/a2a/v1/config') {
              return _configJson();
            }
            return {'requests': const <Map<String, dynamic>>[]};
          };
        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);

        await tester.pumpWidget(_app(child: RemoteAgentAddScreen(session: session)));
        await tester.pumpAndSettle();

        final addNameField = tester.widget<TextField>(
          find.byKey(const ValueKey('remote-agent-name-field')),
        );
        expect(addNameField.decoration?.hintText, 'researcher');

        final addUrlFinder = find.byKey(const ValueKey('remote-agent-url-field'));
        await tester.scrollUntilVisible(
          addUrlFinder,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final addUrlField = tester.widget<TextField>(addUrlFinder);
        expect(addUrlField.decoration?.hintText, 'https://agent.example.org');

        await tester.pumpWidget(
          _app(
            child: RemoteAgentDetailScreen(
              session: session,
              agentName: 'researcher',
              initialAgent: session.config!.agents.first,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final editConnection = find.byKey(
          const ValueKey('remote-agent-detail-edit-connection'),
        );
        await tester.scrollUntilVisible(
          editConnection,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(editConnection);
        await tester.pumpAndSettle();

        final detailUrlFinder = find.byKey(
          const ValueKey('remote-agent-detail-url-field'),
        );
        await tester.scrollUntilVisible(
          detailUrlFinder,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final detailUrlField = tester.widget<TextField>(detailUrlFinder);
        expect(detailUrlField.decoration?.hintText, 'https://agent.example.org');
      },
    );

    testWidgets(
      'RemoteAgentDetailScreen inline pen renames agent with validation, held loading, error retention, and clean 320dp/200% layout',
      (tester) async {
        var currentName = 'pi-rse';
        var currentRev = 'rev-1';
        Completer<Map<String, dynamic>>? renameGate;
        final renameCalls = <(String, Map<String, dynamic>)>[];

        final transport = _FakeRemoteAgentsTransport()
          ..onGetJson = (path, query) async {
            if (path == 'plugins/wing/a2a/v1/config') {
              return _configJson(
                revision: currentRev,
                agents: [
                  {
                    'agent': currentName,
                    'url': 'http://pi-sre:30142',
                    'has_secret': false,
                    'allowed_profiles': ['default'],
                    'appearance': {'shape': 'hexagon', 'color': 'teal'},
                  },
                ],
              );
            }
            return {'requests': const <Map<String, dynamic>>[]};
          }
          ..onPostJson = (path, body, query) async {
            renameCalls.add((path, body));
            if (renameGate != null) {
              return renameGate.future;
            }
            throw DashboardHttpException(409, 'Conflict');
          };

        final session = RemoteAgentsSession(
          repository: RemoteAgentsRepository(transport: transport),
        );
        addTearDown(session.dispose);
        await session.refreshConfig(explicit: true);

        await tester.pumpWidget(
          _app(
            brightness: Brightness.dark,
            size: const Size(390, 844),
            textScale: 1.0,
            child: RemoteAgentDetailScreen(
              session: session,
              agentName: 'pi-rse',
              initialAgent: session.config!.agents.first,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('pi-rse'), findsWidgets);
        final editPen = find.byKey(
          const ValueKey('remote-agent-detail-edit-name'),
        );
        expect(editPen, findsOneWidget);
        await tester.tap(editPen);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('remote-agent-detail-name-editor')),
          findsOneWidget,
        );
        final nameField = find.byKey(
          const ValueKey('remote-agent-detail-name-field'),
        );

        // Invalid slug rejected locally without hitting the server.
        await tester.enterText(nameField, 'bad name!');
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-name-save')),
        );
        await tester.pumpAndSettle();
        expect(renameCalls, isEmpty);
        expect(
          find.textContaining('Use letters, numbers, hyphens'),
          findsOneWidget,
        );

        // First server attempt fails with stale 409 -> refreshes config to fresh server revision
        // while keeping editor open with draft, error, and explicit Reload action.
        currentRev = 'rev-fresh';
        await tester.enterText(nameField, 'pi-sre');
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-name-save')),
        );
        await tester.pumpAndSettle();
        expect(renameCalls, hasLength(1));
        expect(
          renameCalls.single.$1,
          'plugins/wing/a2a/v1/agents/pi-rse/rename',
        );
        expect(renameCalls.single.$2, {
          'new_name': 'pi-sre',
          'revision': 'rev-1',
        });
        expect(
          find.byKey(const ValueKey('remote-agent-detail-name-error')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('remote-agent-detail-name-reload')),
          findsOneWidget,
        );
        expect(session.config?.revision, 'rev-fresh');
        expect(
          tester.widget<TextField>(nameField).controller?.text,
          'pi-sre',
        );

        // Retry with held request -> sends refreshed revision 'rev-fresh', StudioFormActions shows
        // single busy cue, then settles on pi-sre.
        renameGate = Completer<Map<String, dynamic>>();
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-name-save')),
        );
        await tester.pump();
        expect(renameCalls.last.$2, {
          'new_name': 'pi-sre',
          'revision': 'rev-fresh',
        });
        final actions = tester.widget<StudioFormActions>(
          find.byType(StudioFormActions),
        );
        expect(actions.busy, isTrue);
        expect(actions.progressLabel, 'Renaming pi-rse');

        currentName = 'pi-sre';
        currentRev = 'rev-2';
        renameGate.complete({
          ..._configJson(
            revision: currentRev,
            agents: [
              {
                'agent': 'pi-sre',
                'url': 'http://pi-sre:30142',
                'has_secret': false,
                'allowed_profiles': ['default'],
                'appearance': {'shape': 'hexagon', 'color': 'teal'},
              },
            ],
          ),
          'agent': 'pi-sre',
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('remote-agent-detail-name-editor')),
          findsNothing,
        );
        expect(find.text('pi-sre'), findsWidgets);
        expect(find.text('pi-rse'), findsNothing);

        // Verify inline editor renders without overflow at 320dp / 200% light theme.
        await tester.pumpWidget(
          _app(
            brightness: Brightness.light,
            size: const Size(320, 844),
            textScale: 2.0,
            child: RemoteAgentDetailScreen(
              session: session,
              agentName: 'pi-sre',
              initialAgent: session.config!.agents.first,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(
          find.byKey(const ValueKey('remote-agent-detail-edit-name')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('remote-agent-detail-name-editor')),
          findsOneWidget,
        );
      },
    );
  });
}
