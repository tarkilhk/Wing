import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/models/hosted_connector_accounts.dart';
import 'package:wing/core/models/profile_connectors.dart';
import 'package:wing/core/models/provider_access.dart';
import 'package:wing/core/models/provider_inventory.dart';
import 'package:wing/core/screens/administration/admin_app_connections_page.dart';
import 'package:wing/core/services/app_connections_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/selection_viewport.dart';

import 'support/administration_fixture.dart';

class _ConnectionsFixture {
  final http = AdministrationFixture();
  bool failHosted = false;
  bool failProviders = false;
  bool failMcp = false;
  bool failMcpRuntime = false;

  _ConnectionsFixture() {
    http.override = (method, path, query, body) async {
      if (path == 'profiles') {
        return {
          'profiles': [
            {'name': 'default', 'is_default': true, 'display_name': 'Default'},
            {'name': 'work', 'is_default': false, 'display_name': 'Work'},
          ],
        };
      }
      if (path == 'env') {
        if (failProviders) throw StateError('Env unavailable');
        return {};
      }
      if (path == 'providers/oauth') {
        if (failProviders) throw StateError('Providers unavailable');
        return {
          'providers': [
            {
              'id': 'openai-codex',
              'name': 'ChatGPT / Codex',
              'flow': 'device_code',
              'status': {
                'logged_in': true,
                'source_label': 'OAuth',
                'expires_at': DateTime.now()
                    .toUtc()
                    .add(const Duration(days: 7))
                    .toIso8601String(),
              },
            },
            {
              'id': 'claude-code',
              'name': 'Claude Code',
              'flow': 'device_code',
              'status': {
                'logged_in': true,
                'source_label': 'OAuth',
                'expires_at': DateTime.now()
                    .toUtc()
                    .subtract(const Duration(hours: 2))
                    .toIso8601String(),
              },
            },
          ],
        };
      }
      if (path == 'mcp/servers') {
        if (failMcp) throw StateError('MCP list unavailable');
        return {
          'servers': [
            {
              'name': 'github',
              'transport': 'http',
              'auth': 'oauth',
              'enabled': true,
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'linear',
              'transport': 'http',
              'auth': 'bearer',
              'enabled': false,
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'docs',
              'transport': 'http',
              'auth': null,
              'enabled': true,
              'source': 'plugin',
              'plugin': 'knowledge',
            },
          ],
        };
      }
      throw StateError('Unexpected HTTP $method $path');
    };

    http.rpcOverride = (method, params) async {
      if (method == 'connectors.catalog') {
        if (failHosted) throw StateError('Hosted catalog unavailable');
        return {
          'connectors': [
            {
              'slug': 'gmail',
              'name': 'Gmail',
              'description': 'Email & drafts',
              'category': 'communication',
            },
            {
              'slug': 'slack',
              'name': 'Slack',
              'description': 'Team messaging',
              'category': 'communication',
            },
          ],
        };
      }
      if (method == 'connectors.accounts') {
        if (failHosted) throw StateError('Hosted accounts unavailable');
        return {
          'accounts': [
            {
              'connection_id': 'conn-1',
              'connector': 'gmail',
              'label': 'tarkil@gmail.com',
              'alias': 'tarkil@gmail.com',
              'status': 'active',
              'status_reason': null,
              'active': true,
              'disabled': false,
            },
            {
              'connection_id': 'conn-2',
              'connector': 'slack',
              'label': 'Acme Slack',
              'alias': 'acme',
              'status': 'pending',
              'status_reason': null,
              'active': false,
              'disabled': false,
            },
          ],
        };
      }
      if (method == 'mcp.servers.status') {
        if (failMcpRuntime) throw StateError('Runtime status unavailable');
        return {
          'checked_at': DateTime.now().millisecondsSinceEpoch,
          'servers': [
            {
              'name': 'github',
              'transport': 'http',
              'tools': 12,
              'connected': true,
              'disabled': false,
              'needs_auth': false,
              'status': 'connected',
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'linear',
              'transport': 'http',
              'tools': 0,
              'connected': false,
              'disabled': true,
              'needs_auth': false,
              'status': 'disabled',
              'source': 'config',
              'plugin': null,
            },
            {
              'name': 'docs',
              'transport': 'http',
              'tools': 0,
              'connected': false,
              'disabled': false,
              'needs_auth': true,
              'status': 'failed',
              'source': 'plugin',
              'plugin': 'knowledge',
            },
          ],
        };
      }
      throw StateError('Unexpected RPC $method $params');
    };
  }
}

void main() {
  for (final providersOnly in [false, true]) {
    testWidgets(
      'provider access and app ideas load independently (providers only: $providersOnly)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = _ConnectionsFixture();
        final send = fixture.http.override!;
        final rpc = fixture.http.rpcOverride!;
        // Replay measured parallel HTTP and gateway response times (including
        // ticket acquisition). The test clock samples the screen every 10 ms.
        const times = {
          'env': 158,
          'providers/oauth': 85,
          'profiles': 163,
          'mcp/servers': 53,
          'model/options': 2079,
          'messaging/platforms': 2696,
          'mcp.servers.status': 97,
          'connectors.catalog': 410,
          'connectors.accounts': 729,
        };
        fixture.http.override = (method, path, query, body) async {
          await Future<void>.delayed(Duration(milliseconds: times[path] ?? 0));
          if (path == 'model/options') return {'providers': []};
          if (path == 'messaging/platforms') return {'platforms': []};
          return send(method, path, query, body);
        };
        fixture.http.rpcOverride = (method, params) async {
          await Future<void>.delayed(
            Duration(milliseconds: times[method] ?? 0),
          );
          return rpc(method, params);
        };
        late AppConnectionsSession session;
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: AdminAppConnectionsPage(
              createSession: () => session = AppConnectionsSession(
                fixture.http.server.profile('work'),
              ),
              onOpenDraft: (_) {},
              onOpenProvider: (_, _) async {},
              onOpenHostedApp: (_, _) async {},
            ),
          ),
        );
        if (providersOnly) {
          await tester.tap(find.text('Providers (0)'));
          await tester.pump();
        }
        int? firstProvider, firstIdea;
        final connectedProvider = find.text('ChatGPT / Codex');
        Rect? settledTarget;
        for (var elapsed = 0; elapsed <= 2700; elapsed += 10) {
          if (firstProvider == null &&
              connectedProvider.hitTestable().evaluate().isNotEmpty) {
            firstProvider = elapsed;
          }
          if (firstIdea == null &&
              find.byType(PageView).hitTestable().evaluate().isNotEmpty &&
              session.suggestions.any(
                (row) => session.draftFor(row.idea) != null,
              )) {
            firstIdea = elapsed;
          }
          if (elapsed == 800) {
            expect(session.loading, isTrue);
            settledTarget = tester.getRect(
              providersOnly ? connectedProvider : find.byType(PageView),
            );
          }
          if (!session.loading) break;
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(session.loading, isFalse);
        expect(
          tester.getRect(
            providersOnly ? connectedProvider : find.byType(PageView),
          ),
          settledTarget,
        );
        if (providersOnly) {
          debugPrint(
            'Providers replay: tappable provider at ${firstProvider}ms',
          );
          expect(firstProvider, lessThanOrEqualTo(260));
          expect(firstIdea, isNull);
        } else {
          debugPrint('All replay: actionable idea at ${firstIdea}ms');
          expect(firstIdea, lessThanOrEqualTo(760));
          expect(firstProvider, lessThanOrEqualTo(260));
        }
        expect(fixture.http.requests.map((r) => r.$2), isNot(contains('env')));
        expect(
          fixture.http.requests.map((r) => r.$2),
          isNot(contains('profiles')),
        );
      },
    );
  }

  test('Connections sorts connected, attention, then remaining items', () async {
    final fixture = _ConnectionsFixture();
    final session = AppConnectionsSession(fixture.http.server.profile('work'));
    addTearDown(session.dispose);
    await session.refresh();
    expect(session.state.items.map((item) => item.targetId), [
      'gmail',
      'openai-codex',
      'github',
      'slack',
      'claude-code',
      'docs',
      'linear',
    ]);
  });

  test('AppConnectionItem preserves three separate facts across all sources', () {
    final now = DateTime.utc(2026, 12, 10, 12);
    final provider = AppConnectionItem.fromProvider(
      ProviderInventoryEntry(
        ProviderAccess({
          'id': 'openai-codex',
          'name': 'ChatGPT / Codex',
          'flow': 'device_code',
          'status': {
            'logged_in': true,
            'source_label': 'OAuth',
            'expires_at': now.add(const Duration(days: 5)).toIso8601String(),
          },
        }, now: now),
      ),
      profileName: 'work',
    );
    expect(provider.kind, AppConnectionKind.provider);
    expect(provider.accountSummary, 'Signed in · OAuth');
    expect(provider.agentAccessSummary, contains('work'));
    expect(provider.statusLabel, 'Connected');
    expect(provider.statusTone, AppConnectionStatusTone.ready);

    final hosted = AppConnectionItem.fromHostedApps(
      catalog: const [
        HostedConnector('gmail', 'Gmail', 'Email', 'mail'),
        HostedConnector('notion', 'Notion', 'Docs', 'docs'),
      ],
      accounts: const [
        HostedConnectorAccount(
          id: 'c1',
          connector: 'gmail',
          label: 'tarkil@gmail.com',
          alias: 'tarkil@gmail.com',
          status: 'active',
          statusReason: null,
          active: true,
          disabled: false,
        ),
      ],
      profileName: 'work',
    );
    final gmail = hosted.firstWhere((i) => i.targetId == 'gmail');
    final notion = hosted.firstWhere((i) => i.targetId == 'notion');
    expect(gmail.accountSummary, 'tarkil@gmail.com');
    expect(gmail.agentAccessSummary, 'Enabled for work');
    expect(gmail.statusLabel, 'Connected');
    expect(gmail.statusTone, AppConnectionStatusTone.ready);
    expect(notion.accountSummary, 'Not signed in');
    expect(notion.agentAccessSummary, 'Not connected to work');
    expect(notion.statusTone, AppConnectionStatusTone.muted);

    final mcpNoAuth = AppConnectionItem.fromMcpServer(
      const ProfileConnector(
        name: 'docs',
        transport: 'http',
        authentication: null,
        enabled: true,
        plugin: null,
      ),
      profileName: 'work',
      runtimeUnavailable: true,
    );
    expect(mcpNoAuth.accountSummary, 'Server URL · no account');
    expect(mcpNoAuth.agentAccessSummary, 'Enabled for work');
    expect(mcpNoAuth.statusLabel, 'Status unavailable');

    final mcpBearerDisabled = AppConnectionItem.fromMcpServer(
      const ProfileConnector(
        name: 'linear',
        transport: 'http',
        authentication: 'bearer',
        enabled: false,
        plugin: null,
      ),
      profileName: 'work',
    );
    expect(mcpBearerDisabled.accountSummary, 'Bearer token / auth header');
    expect(mcpBearerDisabled.agentAccessSummary, 'Disabled for work');
    expect(mcpBearerDisabled.statusLabel, 'Disabled');
  });

  test(
    'AppConnectionsSession retains healthy observations and surfaces partial-source error honestly',
    () async {
      final fixture = _ConnectionsFixture()..failHosted = true;
      final session = AppConnectionsSession(fixture.http.server.profile('work'));
      addTearDown(session.dispose);

      await session.refresh();
      final state = session.state;
      expect(state.loading, isFalse);
      expect(state.hasAnyObservation, isTrue);
      // Providers (2) and MCP servers (3) still render even though Hosted failed!
      expect(state.items.where((i) => i.kind == AppConnectionKind.provider), hasLength(2));
      expect(state.items.where((i) => i.kind == AppConnectionKind.mcpServer), hasLength(3));
      expect(state.items.where((i) => i.kind == AppConnectionKind.hostedApp), isEmpty);
      expect(state.sourceErrors, hasLength(1));
      expect(state.sourceErrors.single.source, AppConnectionKind.hostedApp);
      expect(state.sourceErrors.single.message, startsWith('Hosted apps:'));

      // Recover hosted source, then break providers — previous provider observation stays retained!
      fixture.failHosted = false;
      await session.refresh();
      expect(session.state.sourceErrors, isEmpty);
      expect(session.state.items, hasLength(7));

      fixture.failProviders = true;
      await session.refresh();
      expect(session.state.sourceErrors, hasLength(1));
      expect(session.state.sourceErrors.single.source, AppConnectionKind.provider);
      // Retained provider items remain visible alongside fresh hosted + MCP items.
      expect(session.state.items.where((i) => i.kind == AppConnectionKind.provider), hasLength(2));
      expect(session.state.items.where((i) => i.kind == AppConnectionKind.hostedApp), hasLength(2));
    },
  );

  testWidgets(
    'AdminAppConnectionsPage filters, searches, routes to callbacks, and stays clean at 200% text scale',
    (tester) async {
      final fixture = _ConnectionsFixture();
      final opened = <String>[];

      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2.0),
            ),
            child: child!,
          ),
          home: AdminAppConnectionsPage(
            createSession: () =>
                AppConnectionsSession(fixture.http.server.profile('work')),
            onOpenProvider: (_, id) async => opened.add('provider:$id'),
            onOpenHostedApp: (_, slug) async => opened.add('hosted:$slug'),
            onOpenMcpServer: (_, name, plugin) async =>
                opened.add('mcp:$name:${plugin ?? ''}'),
            onOpenAllProviders: (_) async => opened.add('all-providers'),
            onOpenAllMcp: (_) async => opened.add('all-mcp'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search field is wrapped in SelectionViewport.
      expect(
        find.ancestor(
          of: find.byType(TextField),
          matching: find.byType(SelectionViewport),
        ),
        findsOneWidget,
      );

      // Every ChoiceChip has showCheckmark: false.
      for (final chip in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip))) {
        expect(chip.showCheckmark, isFalse);
      }

      // Separate Account & Agent access facts render.
      expect(find.text('Account'), findsWidgets);
      expect(find.text('Agent access'), findsWidgets);

      final listScrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;

      Future<void> scrollAndTap(Finder target, {double delta = 200}) async {
        await tester.scrollUntilVisible(
          target,
          delta,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      // Filter by Needs attention (Claude Code expired, Slack pending, docs needs_auth = 3).
      await tester.tap(find.text('Needs attention (3)'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('connection-provider:claude-code')),
        200,
        scrollable: listScrollable,
      );
      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.text('Gmail'), findsNothing);

      // Tap Claude Code card -> calls onOpenProvider.
      await scrollAndTap(
        find.byKey(const ValueKey('connection-provider:claude-code')),
      );
      expect(opened, contains('provider:claude-code'));

      // Switch to Apps filter and open Gmail (verifying distinct email account summary).
      await scrollAndTap(find.text('Apps (2)'), delta: -200);
      await tester.scrollUntilVisible(
        find.text('tarkil@gmail.com'),
        200,
        scrollable: listScrollable,
      );
      expect(find.text('tarkil@gmail.com'), findsOneWidget);
      await scrollAndTap(find.byKey(const ValueKey('connection-hosted:gmail')));
      expect(opened, contains('hosted:gmail'));

      // Switch to MCP filter and open docs (plugin-owned).
      await scrollAndTap(find.text('MCP (3)'), delta: -200);
      await scrollAndTap(
        find.byKey(const ValueKey('connection-mcp:knowledge:docs')),
      );
      expect(opened, contains('mcp:docs:knowledge'));

      // Scroll to quiet bottom links.
      await scrollAndTap(find.text('Provider access'));
      expect(opened, contains('all-providers'));

      await scrollAndTap(find.text('MCP connectors'));
      expect(opened, contains('all-mcp'));

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );
}
