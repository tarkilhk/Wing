import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/profile_overview_summary.dart';
import 'package:wing/core/screens/administration/admin_profile_overview.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/connection_custom_icon_store.dart';
import 'package:wing/core/services/profile_overview_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'support/administration_fixture.dart';

void main() {
  late AdministrationFixture fixture;
  late ProfileOverviewSession session;
  setUp(() async {
    fixture = AdministrationFixture('Overview widget');
    session = ProfileOverviewSession(
      fixture.server.profile('personal'),
      refreshWorkspace: () async {},
    );
  });
  tearDown(() => session.dispose());
  Future<void> show(
    WidgetTester tester, {
    Map<ProfileOverviewDestination, FutureOr<void> Function()?> destinations =
        const {},
    ThemeData? theme,
    ConnectionCustomIconStore? customIconStore,
  }) {
    unawaited(session.load());
    return tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: AdminProfileOverview(
            metadata: null,
            session: session,
            selector: const Text('Personal profile'),
            search: const Text('Search settings'),
            destinations: destinations,
            customIconStore: customIconStore,
          ),
        ),
      ),
    );
  }

  testWidgets('stock automatic provider renders as automatic routing', (
    tester,
  ) async {
    fixture.override = (_, path, _, _) async {
      if (path == 'model/info') return {'model': 'stock-model', 'provider': ''};
      return switch (path) {
        'config' => {
          'agent': {'reasoning_effort': 'high'},
        },
        'providers/oauth' => {'providers': []},
        'mcp/servers' => {'servers': []},
        _ => {'data': []},
      };
    };
    await show(tester);
    await tester.pumpAndSettle();
    expect(find.text('stock-model'), findsOneWidget);
    expect(find.text('Automatic provider · Reasoning high'), findsOneWidget);
    expect(find.textContaining('Provider unavailable'), findsNothing);
    expect(
      find.byKey(const ValueKey('overview-connections-empty-categories')),
      findsOneWidget,
    );
    expect(
      find.text('Connect AI providers, apps, MCP and messaging'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Connections hero card renders real brand badges and overflow count',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      fixture.override = (_, path, _, _) async => switch (path) {
        'model/info' => {'model': 'gpt-6.3-astra', 'provider': 'openai-codex'},
        'config' => {
          'agent': {'reasoning_effort': 'high'},
        },
        'providers/oauth' => {
          'providers': [
            {
              'id': 'openai-codex',
              'name': 'ChatGPT',
              'status': {'logged_in': true, 'source_label': 'chatgpt'},
            },
            {
              'id': 'claude-code',
              'name': 'Claude',
              'status': {'logged_in': true, 'source_label': 'claude'},
            },
          ],
        },
        'mcp/servers' => {
          'servers': [
            {
              'name': 'github',
              'enabled': true,
              'transport': 'http',
              'auth': null,
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'home-assistant',
              'enabled': true,
              'transport': 'http',
              'auth': null,
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'grafana',
              'enabled': true,
              'transport': 'http',
              'auth': null,
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'linear',
              'enabled': true,
              'transport': 'http',
              'auth': null,
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'notion',
              'enabled': true,
              'transport': 'http',
              'auth': null,
              'source': 'config',
              'plugin': null,
            },
          ],
        },
        _ => {'data': []},
      };
      var openedConnections = false;
      await show(
        tester,
        theme: profileWorkspaceTheme(wingTheme(Brightness.dark)),
        destinations: {
          ProfileOverviewDestination.access: () async {
            openedConnections = true;
          },
        },
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('overview-connection-badge-provider-openai-codex'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('overview-connection-badge-provider-claude-code'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('overview-connection-badge-overflow')),
        findsOneWidget,
      );
      expect(
        find.text('2 sign-ins reported · chatgpt · 5 connectors'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('Connections')));
      await tester.pumpAndSettle();
      expect(openedConnections, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'returning from a destination refreshes its captured observations',
    (tester) async {
      await show(
        tester,
        destinations: {ProfileOverviewDestination.memory: () async {}},
      );
      await tester.pumpAndSettle();
      fixture.requests.clear();
      await tester.tap(find.byKey(const ValueKey('Memory')));
      await tester.pumpAndSettle();
      expect(fixture.requests.map((r) => r.$2), ['config']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing route while destination is open sends no return reads', (
    tester,
  ) async {
    final navigation = Completer<void>();
    await show(
      tester,
      destinations: {
        ProfileOverviewDestination.models: () => navigation.future,
      },
    );
    await tester.pumpAndSettle();
    fixture.requests.clear();
    await tester.tap(find.byKey(const ValueKey('Models and reasoning')));
    await tester.pumpWidget(const SizedBox());
    session.dispose();
    navigation.complete();
    await tester.pumpAndSettle();
    expect(fixture.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Agent plugins is a top-level overview row and Scheduled tasks is omitted',
    (tester) async {
      var openedPlugins = false;
      await show(
        tester,
        destinations: {
          ProfileOverviewDestination.plugins: () async {
            openedPlugins = true;
          },
        },
      );
      await tester.pumpAndSettle();
      expect(find.text('Capabilities'), findsOneWidget);
      expect(find.text('Capabilities and automation'), findsNothing);
      expect(find.text('Scheduled tasks'), findsNothing);
      expect(find.byKey(const ValueKey('Agent plugins')), findsOneWidget);
      expect(
        find.text('Installed plugins, Market and Git URL'),
        findsOneWidget,
      );
      fixture.requests.clear();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('Agent plugins')),
        200,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('Agent plugins')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('Agent plugins')));
      await tester.pumpAndSettle();
      expect(openedPlugins, isTrue);
      expect(
        fixture.requests.map((r) => r.$2).toSet(),
        {'tools/toolsets', 'mcp/servers'},
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Connections hero card renders synced and live-updated custom icons instead of monograms',
    (tester) async {
      final samplePng = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      final storedIcons = <String, ({String hash, Uint8List bytes})>{};
      final customServer = AdministrationRepository(
        connectionId: 'custom-icon-overview',
        connectionIdentity: 'https://claw.example.test',
        connectionLabel: 'Claw',
        request: (method, path, query, body) async {
          if (method == 'GET' && path == 'plugins/wing/connection-icons/v1') {
            return {
              'icons': {
                for (final entry in storedIcons.entries)
                  entry.key: {
                    'hash': entry.value.hash,
                    'content_type': 'image/png',
                    'bytes': entry.value.bytes.length,
                  },
              },
            };
          }
          if (method == 'PUT' &&
              path.startsWith('plugins/wing/connection-icons/v1/')) {
            final slug = path.split('/').last;
            final bytes = base64Decode(body!['data_base64'] as String);
            storedIcons[slug] = (hash: 'hash_uploaded', bytes: bytes);
            return {'hash': 'hash_uploaded'};
          }
          if (method == 'DELETE' &&
              path.startsWith('plugins/wing/connection-icons/v1/')) {
            final slug = path.split('/').last;
            storedIcons.remove(slug);
            return {'ok': true};
          }
          return switch (path) {
            'model/info' => {
              'model': 'gpt-6.3-astra',
              'provider': 'openai-codex',
            },
            'config' => {
              'agent': {'reasoning_effort': 'high'},
            },
            'providers/oauth' => {
              'providers': [
                {
                  'id': 'openai-codex',
                  'name': 'ChatGPT',
                  'status': {'logged_in': true, 'source_label': 'chatgpt'},
                },
              ],
            },
            'mcp/servers' => {
              'servers': [
                {
                  'name': 'aspire',
                  'enabled': true,
                  'transport': 'http',
                  'auth': null,
                  'source': 'config',
                  'plugin': null,
                },
              ],
            },
            _ => {'data': []},
          };
        },
        downloadBytes: (endpoint, query) async {
          final slug = endpoint.split('/').last;
          final icon = storedIcons[slug];
          if (icon == null) {
            throw StateError('Missing icon $slug');
          }
          return (bytes: icon.bytes, contentDisposition: null);
        },
        settingsWrite: (_, _, _, _) async => const {},
        ownedMutation: (_, _, _, _, _, _) async => const {},
        gateway: (_) => throw UnimplementedError(),
      );
      addTearDown(customServer.close);

      final customSession = ProfileOverviewSession(
        customServer.profile('client-work'),
        refreshWorkspace: () async {},
      );
      addTearDown(customSession.dispose);

      final iconStore = ConnectionCustomIconStore(
        prepareImage: (raw) async => (contentType: 'image/png', bytes: raw),
      );
      storedIcons['aspire'] = (hash: 'hash_v1', bytes: samplePng);

      unawaited(customSession.load());
      await tester.pumpWidget(
        MaterialApp(
          theme: profileWorkspaceTheme(wingTheme(Brightness.dark)),
          home: Scaffold(
            body: AdminProfileOverview(
              metadata: null,
              session: customSession,
              selector: const Text('client-work'),
              search: const Text('Search settings'),
              destinations: const {},
              customIconStore: iconStore,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Synced on entry: renders the custom icon instead of monogram "AS".
      expect(
        find.byKey(const ValueKey('custom-brand-icon-aspire')),
        findsOneWidget,
      );
      expect(find.text('AS'), findsNothing);

      // Removing the custom icon reverts the overview badge live to "AS".
      expect(await iconStore.remove(customServer, 'aspire'), isTrue);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('custom-brand-icon-aspire')),
        findsNothing,
      );
      expect(find.text('AS'), findsOneWidget);

      // Uploading a custom icon updates the overview badge live immediately.
      expect(await iconStore.upload(customServer, 'aspire', samplePng), isTrue);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('custom-brand-icon-aspire')),
        findsOneWidget,
      );
      expect(find.text('AS'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'overview remains reachable at enlarged text ${dark ? 'dark' : 'light'}',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await show(
          tester,
          theme: profileWorkspaceTheme(
            wingTheme(dark ? Brightness.dark : Brightness.light),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('Agent plugins')),
          250,
        );
        expect(find.text('Installed plugins, Market and Git URL'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
