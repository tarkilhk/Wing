import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:wing/core/screens/administration/admin_connectors_page.dart';
import 'package:wing/core/screens/administration/admin_hosted_connector_accounts_page.dart';
import 'package:wing/core/screens/administration/admin_messaging_platform_page.dart';
import 'package:wing/core/screens/administration/admin_provider_credentials.dart';
import 'package:wing/core/screens/administration/admin_provider_detail.dart';
import 'package:wing/core/services/messaging_platforms_session.dart';
import 'package:wing/core/services/profile_connectors_session.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'support/hosted_connector_fixture.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/services/profile_overview_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/models/hosted_connector_accounts.dart';
import 'package:wing/core/models/profile_connectors.dart';
import 'package:wing/core/models/provider_access.dart';
import 'package:wing/core/models/provider_inventory.dart';
import 'package:wing/core/screens/administration/admin_app_connections_page.dart';
import 'package:wing/core/screens/administration/connection_brand_mark.dart';
import 'package:wing/core/services/app_connections_session.dart';
import 'package:wing/core/services/connection_custom_icon_store.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/operator_tools_session.dart';
import 'package:wing/core/services/provider_credential_edit_session.dart';
import 'package:wing/core/services/provider_inventory_session.dart';
import 'package:wing/core/services/provider_recovery.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/selection_viewport.dart';

import 'support/administration_fixture.dart';

class _ConnectionsFixture {
  final http = AdministrationFixture();
  bool failHosted = false;
  bool failProviders = false;

  _ConnectionsFixture() {
    http.override = (method, path, query, body) async {
      if (path == 'messaging/platforms') return {'platforms': []};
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
        return {
          'OPENROUTER_API_KEY': {
            'is_set': true,
            'channel_managed': false,
            'category': 'provider',
            'provider_label': 'OpenRouter',
          },
          'TAVILY_API_KEY': {
            'is_set': false,
            'channel_managed': false,
            'category': 'tool',
            'provider_label': 'Tavily',
          },
        };
      }
      if (path == 'credentials/pool') {
        return {
          'providers': {
            'openrouter': [
              {
                'id': 'k1',
                'label': 'Primary key',
                'provider': 'openrouter',
                'masked_key': 'sk-...1234',
                'enabled': true,
                'status': 'active',
              },
            ],
          },
        };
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
  testWidgets('warm-up supplies the first frame and reopening makes no reads', (
    tester,
  ) async {
    final f = _ConnectionsFixture();
    final profile = f.http.server.profile('work');
    final send = f.http.override!;
    final defaults = AdministrationFixture();
    f.http.override = (method, path, query, body) async {
      if (path == 'model/options') return {'providers': []};
      if (path == 'model/info' ||
          path == 'tools/toolsets' ||
          path == 'skills') {
        return defaults.send(method, path, query, body);
      }
      return send(method, path, query, body);
    };
    addTearDown(defaults.server.close);
    addTearDown(f.http.server.close);
    await profile.inventory.warmUp();
    final http = f.http.requests.length;
    final rpc = f.http.rpcRequests.length;
    for (var visit = 0; visit < 2; visit++) {
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(profile),
            onOpenProvider: (_, _) async {},
            onOpenHostedApp: (_, _) async {},
          ),
        ),
      );
      expect(find.byKey(const ValueKey('connections-filter-all')), findsOneWidget);
      expect(find.byKey(const ValueKey('connections-filter-hostedApps')), findsOneWidget);
      expect(find.byKey(const ValueKey('connections-filter-providers')), findsOneWidget);
      expect(find.byKey(const ValueKey('connections-filter-mcpServers')), findsOneWidget);
      expect(find.byKey(const ValueKey('connections-filter-messaging')), findsOneWidget);
      expect(find.text('Claude Code').hitTestable(), findsOneWidget);
      expect(f.http.requests, hasLength(http));
      expect(f.http.rpcRequests, hasLength(rpc));
      await tester.pumpWidget(const SizedBox());
    }
  });

  test(
    'overview, cold open and warm-up share reads and keep profiles separate',
    () async {
      SharedPreferences.setMockInitialValues({});
      final f = _ConnectionsFixture();
      final profile = f.http.server.profile('work');
      final wait = Completer<void>();
      final send = f.http.override!;
      f.http.override = (method, path, query, body) async {
        if (path == 'providers/oauth') await wait.future;
        return send(method, path, query, body);
      };
      final overview = ProfileOverviewSession(
        profile,
        refreshWorkspace: () async {},
      );
      final first = AppConnectionsSession(profile);
      final second = AppConnectionsSession(f.http.server.profile('work'));
      addTearDown(f.http.server.close);
      addTearDown(overview.dispose);
      addTearDown(second.dispose);
      final loading = [
        profile.inventory.warmUp(),
        overview.load(),
        first.load(),
        second.load(),
      ];
      first.dispose();
      expect(second.state.countLabel(AppConnectionsFilter.providers), '…');
      wait.complete();
      await Future.wait(loading);
      expect(second.state.countLabel(AppConnectionsFilter.providers), '2');
      for (final path in ['providers/oauth', 'mcp/servers']) {
        expect(f.http.requests.where((row) => row.$2 == path), hasLength(1));
      }
      expect(
        f.http.rpcRequests.where((r) => r.$2 == 'connectors.catalog'),
        hasLength(1),
      );
      expect(
        overview.overviewOwner.observations['access']!.data!['providers'],
        hasLength(2),
      );
      expect(
        f.http.server.profile('personal').inventory.providers.value,
        isNull,
      );
      final other = _ConnectionsFixture();
      addTearDown(other.http.server.close);
      expect(other.http.server.profile('work').inventory.hosted.value, isNull);
    },
  );

  test(
    'stale counts survive a failed read and an edit supersedes old work',
    () async {
      final f = _ConnectionsFixture();
      final server = f.http.server;
      var time = DateTime.utc(2026, 12, 12);
      final scoped = AdministrationRepository(
        inventoryClock: () => time,
        connectionId: server.connectionId,
        connectionIdentity: server.connectionIdentity,
        connectionLabel: server.connectionLabel,
        request: server.request,
        settingsWrite: server.settingsWrite,
        ownedMutation: server.ownedMutation,
        gateway: server.gateway,
      );
      addTearDown(server.close);
      addTearDown(scoped.close);
      final profile = scoped.profile('work');
      final session = AppConnectionsSession(profile);
      addTearDown(session.dispose);
      final source = profile.inventory.providers;
      await source.load();
      time = time.add(const Duration(minutes: 1));
      await source.load();
      expect(f.http.requests, hasLength(1));
      time = time.add(const Duration(minutes: 28, seconds: 59));
      await source.load();
      expect(f.http.requests, hasLength(1));
      f.failProviders = true;
      time = time.add(const Duration(seconds: 1));
      final stale = source.load();
      expect(source.loading, isTrue);
      expect(session.state.countLabel(AppConnectionsFilter.providers), '2');
      expect(session.showProgress, isFalse);
      await stale;
      expect(source.error, isNotNull);
      expect(session.state.countLabel(AppConnectionsFilter.providers), '2');
      final old = Completer<Map<String, dynamic>>();
      var calls = 0;
      f.http.override = (_, _, _, _) async =>
          ++calls == 1 ? old.future : {'providers': []};
      final before = source.load();
      await session.refreshSource(AppConnectionKind.provider);
      expect(calls, 2);
      expect(session.state.countLabel(AppConnectionsFilter.providers), '0');
      old.complete({
        'providers': [
          {'id': 'stale'},
        ],
      });
      await before;
      expect(session.state.countLabel(AppConnectionsFilter.providers), '0');
      expect(f.http.requests.every((r) => r.$2 == 'providers/oauth'), isTrue);
    },
  );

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
          await tester.tap(
            find.byKey(const ValueKey('connections-filter-providers')),
          );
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

  test('Connections sorts attention, connected, then remaining items', () async {
    final fixture = _ConnectionsFixture();
    final session = AppConnectionsSession(fixture.http.server.profile('work'));
    addTearDown(session.dispose);
    await session.refresh();
    expect(session.state.items.map((item) => item.targetId), [
      'slack',
      'claude-code',
      'docs',
      'gmail',
      'openai-codex',
      'github',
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
      expect(state.countLabel(AppConnectionsFilter.hostedApps), '—');
      expect(state.countLabel(AppConnectionsFilter.all), '5+');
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
            createServiceKeysSession: () => ProviderInventorySession(
              fixture.http.server.profile('work'),
              scope: ProviderInventoryScope.serviceKeys,
            ),
            createCredentialPoolSession: () =>
                CredentialPoolSession(fixture.http.server.profile('work')),
            onOpenProvider: (_, id) async => opened.add('provider:$id'),
            onOpenServiceKey: (_, key) async => opened.add('key:$key'),
            onOpenServiceKeyCatalog: (_) async => opened.add('key-catalog'),
            onOpenHostedApp: (_, slug) async => opened.add('hosted:$slug'),
            onOpenMcpServer: (_, name, plugin) async =>
                opened.add('mcp:$name:${plugin ?? ''}'),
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

      // Configured API-key providers surface right on All, and floating FAB is present.
      expect(find.byKey(const ValueKey('connections-fab')), findsOneWidget);
      expect(find.text('Provider access'), findsNothing);
      expect(find.text('Service keys'), findsNothing);
      expect(find.text('Credential key pool'), findsNothing);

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

      Future<void> tapFilter(AppConnectionsFilter filter) async {
        final chip = find.byKey(ValueKey('connections-filter-${filter.name}'));
        await tester.scrollUntilVisible(
          find.byType(TextField),
          -200,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }

      // Filter by Needs attention (Claude Code expired, Slack pending, docs needs_auth = 3).
      await tapFilter(AppConnectionsFilter.needsAttention);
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
      await tapFilter(AppConnectionsFilter.hostedApps);
      await tester.scrollUntilVisible(
        find.text('tarkil@gmail.com'),
        200,
        scrollable: listScrollable,
      );
      expect(find.text('tarkil@gmail.com'), findsOneWidget);
      await scrollAndTap(find.byKey(const ValueKey('connection-hosted:gmail')));
      expect(opened, contains('hosted:gmail'));

      // Switch to MCP filter and open docs (plugin-owned).
      await tapFilter(AppConnectionsFilter.mcpServers);
      await scrollAndTap(
        find.byKey(const ValueKey('connection-mcp:knowledge:docs')),
      );
      expect(opened, contains('mcp:docs:knowledge'));

      // Scroll to quiet bottom link (no duplicate Provider access row).
      expect(find.text('Provider access'), findsNothing);
      await scrollAndTap(find.text('MCP connectors'));
      expect(opened, contains('all-mcp'));

      // Switch to Providers filter: unified AI providers (OAuth + API keys)
      // without separate top-level Service keys or Credential key pool dumps.
      await tapFilter(AppConnectionsFilter.providers);
      expect(find.text('MCP connectors'), findsNothing);
      expect(find.text('Provider access'), findsNothing);
      expect(find.byKey(const ValueKey('fab-icon-key-plus')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('service-key-OPENROUTER_API_KEY')),
        200,
        scrollable: listScrollable,
      );
      await scrollAndTap(
        find.byKey(const ValueKey('service-key-OPENROUTER_API_KEY')),
      );
      expect(opened, contains('key:OPENROUTER_API_KEY'));

      await scrollAndTap(
        find.byKey(const ValueKey('connections-all-keys-row')),
      );
      expect(opened, contains('key-catalog'));

      // Searching for an unset key name on Providers surfaces it without a false empty notice.
      await tester.scrollUntilVisible(
        find.byType(TextField),
        -200,
        scrollable: listScrollable,
      );
      await tester.enterText(find.byType(TextField), 'TAVILY_API_KEY');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('service-key-TAVILY_API_KEY')),
        findsOneWidget,
      );
      expect(find.text('No providers or keys match this search.'), findsNothing);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  test(
    'closing repository rejects new inventory reads while a lease drains',
    () async {
      final f = _ConnectionsFixture();
      final server = f.http.server;
      final profile = server.profile('work');
      server.retain();
      server.close();
      await profile.inventory.providers.load(force: true);
      expect(f.http.requests, isEmpty);
      server.release();
    },
  );

  test(
    'cross-profile MCP refresh does not notify another profile session and same-profile refresh notifies once',
    () async {
      final f = _ConnectionsFixture();
      final work = f.http.server.profile('work');
      final other = f.http.server.profile('personal');
      final session = AppConnectionsSession(work);
      addTearDown(f.http.server.close);
      addTearDown(session.dispose);
      await session.load();

      var notifications = 0;
      session.addListener(() => notifications++);

      // Unrelated profile refresh must not rebuild work's session.
      await other.inventory.connectors.load(force: true);
      expect(notifications, 0);

      // Refreshing work's connector inventory emits once (not twice via both listeners).
      await f.http.server.connectorInventory.refresh('work');
      expect(notifications, 1);
    },
  );

  test(
    'filtered state shares single-pass counts and matches cross-field queries',
    () async {
      final f = _ConnectionsFixture();
      final session = AppConnectionsSession(f.http.server.profile('work'));
      addTearDown(f.http.server.close);
      addTearDown(session.dispose);
      await session.load();

      expect(session.state.countFor(AppConnectionsFilter.all), 7);
      expect(session.state.countFor(AppConnectionsFilter.hostedApps), 2);
      expect(session.state.countFor(AppConnectionsFilter.providers), 2);
      expect(session.state.countFor(AppConnectionsFilter.mcpServers), 3);
      expect(session.state.countFor(AppConnectionsFilter.needsAttention), 3);

      session.search('gmail app');
      expect(session.state.visibleItems.map((i) => i.targetId), ['gmail']);
      expect(session.state.countFor(AppConnectionsFilter.all), 7);

      // Repeated reads of suggestions return the cached filtered list instance.
      expect(identical(session.suggestions, session.suggestions), isTrue);
    },
  );

  testWidgets(
    'searching keeps ConnectionSuggestions state mounted and resets to page 0',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = _ConnectionsFixture();
      final send = f.http.override!;
      f.http.override = (method, path, query, body) async {
        if (path == 'model/options') return {'providers': []};
        return send(method, path, query, body);
      };
      addTearDown(f.http.server.close);
      final profile = f.http.server.profile('work');

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(profile),
            onOpenDraft: (_) {},
            onOpenProvider: (_, _) async {},
            onOpenHostedApp: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final beforeState = tester.state(find.byType(PageView));
      await tester.enterText(find.byType(TextField), 'gmail');
      await tester.pumpAndSettle();
      final afterState = tester.state(find.byType(PageView));
      expect(identical(beforeState, afterState), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Connections warms cold Antigravity quota alongside warm Codex and on-demand Google AI Ultra',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.now().toUtc();
      final codexReset = now.add(const Duration(days: 4, hours: 10));
      final monthlyReset = now.add(const Duration(days: 17, hours: 14));
      final geminiReset = now.add(const Duration(days: 5, hours: 2));

      final f = _ConnectionsFixture();
      final baseSend = f.http.override!;
      var baseModelOptionsReads = 0;

      f.http.override = (method, path, query, body) async {
        if (path == 'profiles/active') {
          return {'current': 'work', 'active': 'work'};
        }
        if (path == 'providers/oauth') {
          return {
            'providers': [
              {
                'id': 'openai-codex',
                'name': 'ChatGPT / Codex',
                'flow': 'device_code',
                'status': {'logged_in': true, 'source_label': 'chatgpt'},
              },
              {
                'id': 'google-ai-ultra',
                'name': 'Google AI Ultra plan',
                'flow': 'pkce',
                'status': {
                  'logged_in': true,
                  'source_label': 'user@gmail.com',
                },
              },
              {
                'id': 'antigravity',
                'name': 'Google Antigravity (OAuth)',
                'flow': 'external',
                'status': {'logged_in': true},
              },
            ],
          };
        }
        if (path == 'model/options') {
          if (query['picker_usage'] == '1') {
            return {
              'providers': [
                {
                  'slug': 'google-ai-ultra',
                  'name': 'Google AI Ultra plan',
                  'models': ['gemini-4-neon'],
                  'authenticated': true,
                  'usage': {
                    'display_mode': 'persistent',
                    'precision': 1,
                    'windows': [
                      {
                        'label': 'Monthly allowance',
                        'used_percent': 45.0,
                        'resets_at': monthlyReset.toIso8601String(),
                        'scope': 'account',
                      },
                    ],
                  },
                },
              ],
            };
          }
          baseModelOptionsReads++;
          if (baseModelOptionsReads >= 2) {
            return {
              'providers': [
                {
                  'slug': 'openai-codex',
                  'name': 'ChatGPT / Codex',
                  'models': ['gpt-5-codex'],
                  'authenticated': true,
                  'usage': {
                    'windows': [
                      {
                        'label': 'Weekly',
                        'used_percent': 82.0,
                        'resets_at': codexReset.toIso8601String(),
                        'scope': 'account',
                      },
                    ],
                  },
                },
                {
                  'slug': 'google-ai-ultra',
                  'name': 'Google AI Ultra plan',
                  'models': ['gemini-4-neon'],
                  'authenticated': true,
                  'usage': {'on_demand': true},
                },
                {
                  'slug': 'antigravity-oauth',
                  'name': 'Google Antigravity (OAuth)',
                  'models': ['gemini-4-neon'],
                  'authenticated': true,
                  'usage': {
                    'windows': [
                      {
                        'label': 'Gemini 7d',
                        'used_percent': 26.6,
                        'resets_at': geminiReset.toIso8601String(),
                        'scope': 'account',
                      },
                    ],
                  },
                },
              ],
            };
          }
          return {
            'providers': [
              {
                'slug': 'openai-codex',
                'name': 'ChatGPT / Codex',
                'models': ['gpt-5-codex'],
                'authenticated': true,
                'usage': {
                  'windows': [
                    {
                      'label': 'Weekly',
                      'used_percent': 82.0,
                      'resets_at': codexReset.toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
              },
              {
                'slug': 'google-ai-ultra',
                'name': 'Google AI Ultra plan',
                'models': ['gemini-4-neon'],
                'authenticated': true,
                'usage': {'on_demand': true},
              },
              {
                'slug': 'antigravity-oauth',
                'name': 'Google Antigravity (OAuth)',
                'models': ['gemini-4-neon'],
                'authenticated': true,
              },
            ],
          };
        }
        return baseSend(method, path, query, body);
      };

      final server = f.http.server;
      final scoped = AdministrationRepository(
        coldQuotaWarmupDelay: Duration.zero,
        connectionId: server.connectionId,
        connectionIdentity: server.connectionIdentity,
        connectionLabel: server.connectionLabel,
        request: server.request,
        settingsWrite: server.settingsWrite,
        ownedMutation: server.ownedMutation,
        gateway: server.gateway,
      );
      addTearDown(server.close);
      addTearDown(scoped.close);

      final profile = scoped.profile('default');
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(
              profile,
              initialFilter: AppConnectionsFilter.providers,
            ),
            onOpenProvider: (_, _) async {},
            onOpenHostedApp: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(baseModelOptionsReads, 2);
      expect(
        find.byKey(const ValueKey('connection-quota-provider:openai-codex')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('connection-quota-provider:google-ai-ultra')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('connection-quota-provider:antigravity')),
        findsOneWidget,
      );
      expect(find.textContaining('Monthly allowance · 45.0%'), findsOneWidget);
      expect(find.textContaining('Gemini 7d · 27%'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'U16: per-agent connected app switch toggles with expected_revision, busy feedback, and POLICY_CONFLICT recovery',
    (tester) async {
      final f = _ConnectionsFixture();
      final baseHttp = f.http.override!;
      f.http.override = (method, path, query, body) async {
        if (path == 'profiles/active') {
          return {'current': 'work', 'active': 'work'};
        }
        return baseHttp(method, path, query, body);
      };
      final baseRpc = f.http.rpcOverride!;
      var gmailEnabled = true;
      var revision = '01JAAAAAAAAAAAAAAAAAAAAAAA';
      var conflictOnce = true;
      final toggleGate = Completer<void>();
      var holdToggle = false;
      final setParams = <Map<String, dynamic>>[];

      f.http.rpcOverride = (method, params) async {
        if (method == 'connectors.list') {
          return {
            'available': true,
            'connectors': [
              {
                'connector': 'gmail',
                'enabled': gmailEnabled,
                'connected': true,
                'connection_status': 'active',
                'status_reason': null,
                'gateway_disabled_tools': <String>[],
              },
            ],
          };
        }
        if (method == 'connectors.policy.get') {
          return {
            'layers': [
              {
                'kind': 'member',
                'revision': revision,
                'body': {'mode': 'unrestricted'},
              },
            ],
            'effective': {
              'version': 1,
              'revision': revision,
              'issued_at_ms': 1700000000000,
              'mode': 'unrestricted',
            },
          };
        }
        if (method == 'connectors.policy.set') {
          setParams.add(Map<String, dynamic>.of(params));
          if (holdToggle) {
            holdToggle = false;
            await toggleGate.future;
          }
          if (conflictOnce) {
            conflictOnce = false;
            revision = '01JBBBBBBBBBBBBBBBBBBBBBBB';
            throw JsonRpcError(
              method,
              'Connector policy changed. Refresh and try again.',
              reason: 'POLICY_CONFLICT',
            );
          }
          final change = params['change'] as Map;
          gmailEnabled = change['enabled'] as bool;
          revision = '01JCCCCCCCCCCCCCCCCCCCCCCC';
          return {
            'revision': revision,
            'effective': {
              'version': 1,
              'revision': revision,
              'issued_at_ms': 1700000001000,
              'mode': 'unrestricted',
            },
          };
        }
        return baseRpc(method, params);
      };

      final profile = f.http.server.profile('work');
      addTearDown(f.http.server.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(
              profile,
              initialFilter: AppConnectionsFilter.hostedApps,
            ),
            onOpenHostedApp: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Enabled for this agent'), findsOneWidget);
      expect(find.text('Only affects work'), findsOneWidget);
      final toggle = find.byKey(const ValueKey('hosted-toggle-gmail'));
      expect(toggle, findsOneWidget);

      // First toggle hits POLICY_CONFLICT, shows busy state while held, then refreshes revision.
      holdToggle = true;
      await tester.tap(toggle);
      await tester.pump();
      expect(
        tester
            .widget<Switch>(
              find.descendant(of: toggle, matching: find.byType(Switch)),
            )
            .onChanged,
        isNull,
      );
      toggleGate.complete();
      await tester.pumpAndSettle();

      expect(find.textContaining('changed elsewhere'), findsOneWidget);
      expect(find.text('Enabled for this agent'), findsOneWidget);

      // Second toggle succeeds using the refreshed revision.
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(find.text('Disabled for this agent'), findsOneWidget);
      expect(gmailEnabled, isFalse);
      expect(setParams, hasLength(2));
      expect(setParams[0]['expected_revision'], '01JAAAAAAAAAAAAAAAAAAAAAAA');
      expect(setParams[1]['expected_revision'], '01JBBBBBBBBBBBBBBBBBBBBBBB');
      expect(setParams[1]['change'], {
        'type': 'connector',
        'connector': 'gmail',
        'enabled': false,
      });

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'U16: AppConnectionsSession marks state unverified with distinct message when POLICY_CONFLICT refresh fails',
    () async {
      final f = _ConnectionsFixture();
      addTearDown(f.http.server.close);
      final baseHttp = f.http.override!;
      f.http.override = (method, path, query, body) async {
        if (path == 'profiles/active') {
          return {'current': 'work', 'active': 'work'};
        }
        return baseHttp(method, path, query, body);
      };
      final baseRpc = f.http.rpcOverride!;
      var failReconcile = false;

      f.http.rpcOverride = (method, params) async {
        if (method == 'connectors.list') {
          if (failReconcile) throw StateError('Reconcile list failed');
          return {
            'available': true,
            'connectors': [
              {
                'connector': 'gmail',
                'enabled': true,
                'connected': true,
                'connection_status': 'active',
                'status_reason': null,
                'gateway_disabled_tools': <String>[],
              },
            ],
          };
        }
        if (method == 'connectors.policy.get') {
          if (failReconcile) throw StateError('Reconcile policy failed');
          return {
            'layers': [
              {
                'kind': 'member',
                'revision': '01JAAAAAAAAAAAAAAAAAAAAAAA',
                'body': {'mode': 'unrestricted'},
              },
            ],
            'effective': {
              'version': 1,
              'revision': '01JAAAAAAAAAAAAAAAAAAAAAAA',
              'issued_at_ms': 1700000000000,
              'mode': 'unrestricted',
            },
          };
        }
        if (method == 'connectors.policy.set') {
          throw JsonRpcError(
            method,
            'Connector policy changed.',
            reason: 'POLICY_CONFLICT',
          );
        }
        return baseRpc(method, params);
      };

      final profile = f.http.server.profile('work');
      final session = AppConnectionsSession(profile);
      addTearDown(session.dispose);
      await session.load();
      expect(session.verified, isTrue);

      failReconcile = true;
      expect(
        await session.setHostedConnectorEnabled('gmail', enabled: false),
        isFalse,
      );
      expect(session.verified, isFalse);
      expect(session.canRecover, isTrue);
      expect(session.toggleError, contains('changed elsewhere'));
      expect(
        session.toggleError,
        contains('refreshing the latest state failed'),
      );
      expect(session.toggleError, isNot(contains('latest state is loaded')));

      // Explicit refresh recovers verification once the server responds.
      failReconcile = false;
      await session.refresh();
      expect(session.verified, isTrue);
    },
  );

  testWidgets(
    'U23: displays cli_missing guidance, loads pooled CLI accounts, and confirms account removal with busy dialog',
    (tester) async {
      final f = _ConnectionsFixture();
      final baseHttp = f.http.override!;
      final accounts = <Map<String, dynamic>>[
        {
          'id': 'acc-1',
          'label': 'Work Claude',
          'state': 'active',
          'reset_at': null,
          'can_sign_in': true,
        },
        {
          'id': 'acc-2',
          'label': 'Personal Claude',
          'state': 'signed_out',
          'reset_at': null,
          'can_sign_in': true,
        },
      ];
      final deleteGate = Completer<void>();

      f.http.override = (method, path, query, body) async {
        if (path == 'profiles/active') {
          return {'current': 'work', 'active': 'work'};
        }
        if (path == 'providers/oauth') {
          return {
            'providers': [
              {
                'id': 'claude-code',
                'name': 'Claude Code',
                'flow': 'external',
                'cli_login': {'accounts': true},
                'status': {'logged_in': true, 'source_label': 'Claude CLI'},
              },
              {
                'id': 'gemini-cli',
                'name': 'Gemini CLI',
                'flow': 'external',
                'cli_missing': 'Install `gemini` on the server to use this provider.',
                'cli_login': {'accounts': false},
                'status': {'logged_in': false},
              },
            ],
          };
        }
        if (path == 'providers/oauth/claude-code/accounts' && method == 'GET') {
          return {'provider': 'claude-code', 'accounts': [...accounts]};
        }
        if (path == 'providers/oauth/claude-code/accounts/acc-1' &&
            method == 'DELETE') {
          await deleteGate.future;
          accounts.removeWhere((row) => row['id'] == 'acc-1');
          return {'ok': true, 'provider': 'claude-code'};
        }
        return baseHttp(method, path, query, body);
      };

      final profile = f.http.server.profile('work');
      addTearDown(f.http.server.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(
              profile,
              initialFilter: AppConnectionsFilter.providers,
            ),
            onOpenProvider: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // cli_missing install guidance renders and omits CLI sign-in actions.
      expect(
        find.text('Install `gemini` on the server to use this provider.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('cli-sign-in-gemini-cli')), findsNothing);

      // Pooled accounts list renders for cli_login.accounts == true.
      expect(
        find.byKey(const ValueKey('cli-sign-in-claude-code')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('cli-add-account-claude-code')),
        findsOneWidget,
      );
      expect(find.text('Work Claude'), findsOneWidget);
      expect(find.text('Personal Claude'), findsOneWidget);

      // Remove pooled account opens adminConfirmAction dialog and stays busy while held.
      await tester.tap(find.byKey(const ValueKey('cli-remove-claude-code-acc-1')));
      await tester.pumpAndSettle();
      expect(find.text('Remove Work Claude?'), findsOneWidget);

      await tester.tap(find.byTooltip('Remove account'));
      await tester.pump();
      // Dialog stays open while DELETE is in flight.
      expect(find.text('Remove Work Claude?'), findsOneWidget);

      deleteGate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Remove Work Claude?'), findsNothing);
      expect(find.text('Work Claude'), findsNothing);
      expect(find.text('Personal Claude'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Connections surfaces ProviderAuthRecoveryBanner for stale OAuth providers and clears on refresh (H8)',
    (tester) async {
      final f = _ConnectionsFixture();
      final profile = f.http.server.profile('work');
      addTearDown(f.http.server.close);

      var refreshCalls = 0;
      final authStore = ProviderAuthHealthStore(
        refreshRpc: (provider, {String? profile}) async {
          refreshCalls++;
          return {
            'health': {
              'provider': provider,
              'provider_label': 'OpenAI Codex',
              'status': 'healthy',
              'cli_command': 'hermes login',
              'checked_at': 2000,
              'profile': profile ?? 'work',
            },
          };
        },
      );
      addTearDown(authStore.dispose);
      authStore.applyChangedPayload(
        {
          'provider': 'openai-codex',
          'provider_label': 'OpenAI Codex',
          'status': 'stale',
          'detail': 'OAuth token expired for work profile.',
          'cli_command': 'hermes login',
          'checked_at': 1000,
          'profile': 'work',
        },
        profile: 'work',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(
              profile,
              initialFilter: AppConnectionsFilter.providers,
            ),
            authHealthStore: authStore,
            onOpenProvider: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('OpenAI Codex'), findsWidgets);
      expect(
        find.text('OAuth token expired for work profile.'),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('provider-auth-refresh-openai-codex')),
      );
      await tester.pumpAndSettle();
      expect(refreshCalls, 1);
      expect(
        find.text('OAuth token expired for work profile.'),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('All official brand vectors parse into clean bounded paths and resolve Hermes aliases', () {
    expect(kBrandVectorSpecs.length, greaterThanOrEqualTo(600));
    for (final entry in kBrandVectorSpecs.entries) {
      final vb = entry.value.viewBox;
      expect(vb, greaterThan(0), reason: entry.key);
      final margin = vb * 0.08;
      final parsed = parseSvgPathData(
        entry.value.path,
        fillType: entry.value.evenOdd
            ? PathFillType.evenOdd
            : PathFillType.nonZero,
      );
      final metrics = parsed.computeMetrics().toList();
      expect(metrics, isNotEmpty, reason: '${entry.key} has no contours');
      for (final metric in metrics) {
        expect(metric.length, greaterThan(0), reason: entry.key);
        for (var i = 0; i <= 10; i++) {
          final pos =
              metric.getTangentForOffset(metric.length * i / 10)!.position;
          expect(pos.dx, inInclusiveRange(-margin, vb + margin), reason: entry.key);
          expect(pos.dy, inInclusiveRange(-margin, vb + margin), reason: entry.key);
        }
      }
    }

    // Verify canonical Hermes provider, tool, messaging, and MCP aliases resolve.
    const aliasChecks = <String, String>{
      'OPENAI_API_KEY': 'openai',
      'openai-codex': 'openai',
      'OPENROUTER_API_KEY': 'openrouter',
      'ANTHROPIC_API_KEY': 'anthropic',
      'claude-code': 'claude',
      'google-ai-ultra': 'gemini',
      'GEMINI_API_KEY': 'gemini',
      'DEEPSEEK_API_KEY': 'deepseek',
      'MISTRAL_API_KEY': 'mistral',
      'NVIDIA_API_KEY': 'nvidia',
      'HF_TOKEN': 'huggingface',
      'OLLAMA_API_KEY': 'ollama',
      'DASHSCOPE_API_KEY': 'qwen',
      'alibaba-coding-plan': 'alibaba',
      'GLM_API_KEY': 'zhipu',
      'Z_AI_API_KEY': 'zai',
      'KIMI_CN_API_KEY': 'kimi',
      'MINIMAX_API_KEY': 'minimax',
      'FIREWORKS_API_KEY': 'fireworks',
      'GROQ_API_KEY': 'groq',
      'XAI_API_KEY': 'xai',
      'AZURE_FOUNDRY_API_KEY': 'azure',
      'bedrock': 'bedrock',
      'LM_API_KEY': 'lmstudio',
      'BRAVE_SEARCH_API_KEY': 'brave',
      'ELEVENLABS_API_KEY': 'elevenlabs',
      'FAL_KEY': 'fal',
      'FIRECRAWL_API_KEY': 'firecrawl',
      'TAVILY_API_KEY': 'tavily',
      'EXA_API_KEY': 'exa',
      'SEARXNG_URL': 'searxng',
      'whatsapp_cloud': 'whatsapp',
      'bluebubbles': 'apple',
      'google_chat': 'googlechat',
      'weixin': 'wechat',
      'qqbot': 'qq',
      'home_assistant': 'homeassistant',
      'github_mcp': 'github',
      'postgres': 'postgresql',
      'googlesheets': 'googlesheets',
      'figma': 'figma',
    };
    for (final check in aliasChecks.entries) {
      expect(
        resolveBrandVectorKey(check.key),
        check.value,
        reason: 'Alias ${check.key}',
      );
    }
  });

  test('ApiKeyPrefixDetection distinguishes exact, ambiguous sk-, and unknown keys', () {
    expect(ApiKeyPrefixDetection.detect('   ').kind, ApiKeyDetectionKind.empty);

    final openai = ApiKeyPrefixDetection.detect('sk-proj-abc123456');
    expect(openai.kind, ApiKeyDetectionKind.exact);
    expect(openai.match?.envKey, 'OPENAI_API_KEY');
    expect(openai.match?.providerSlug, 'openai-api');

    final openrouter = ApiKeyPrefixDetection.detect('sk-or-v1-abc123');
    expect(openrouter.kind, ApiKeyDetectionKind.exact);
    expect(openrouter.match?.envKey, 'OPENROUTER_API_KEY');

    final anthropic = ApiKeyPrefixDetection.detect('sk-ant-api03-xyz');
    expect(anthropic.kind, ApiKeyDetectionKind.exact);
    expect(anthropic.match?.envKey, 'ANTHROPIC_API_KEY');

    final gemini = ApiKeyPrefixDetection.detect('AIzaSyTestKey12345');
    expect(gemini.kind, ApiKeyDetectionKind.exact);
    expect(gemini.match?.envKey, 'GEMINI_API_KEY');

    final brave = ApiKeyPrefixDetection.detect('BSATestToken12345');
    expect(brave.kind, ApiKeyDetectionKind.exact);
    expect(brave.match?.envKey, 'BRAVE_SEARCH_API_KEY');

    // Stock OpenRouter uses advanced: true and remains a model provider;
    // non-secret base URLs (is_password: false) are excluded from model providers.
    final openrouterField = ProviderEnvironmentField.fromWire(
      'OPENROUTER_API_KEY',
      {
        'is_set': true,
        'channel_managed': false,
        'category': 'provider',
        'provider': 'openrouter',
        'provider_label': 'OpenRouter',
        'is_password': true,
        'advanced': true,
      },
    );
    expect(openrouterField.isModelProvider, isTrue);

    final baseUrlField = ProviderEnvironmentField.fromWire(
      'DEEPSEEK_BASE_URL',
      {
        'is_set': false,
        'channel_managed': false,
        'category': 'provider',
        'provider': 'deepseek',
        'provider_label': 'DeepSeek Base URL',
        'is_password': false,
        'advanced': false,
      },
    );
    expect(baseUrlField.isModelProvider, isFalse);

    // Ambiguous bare sk- must NOT silently guess OpenAI.
    final ambiguous = ApiKeyPrefixDetection.detect('sk-legacy1234567890');
    expect(ambiguous.kind, ApiKeyDetectionKind.ambiguous);
    expect(ambiguous.match, isNull);
    expect(
      ambiguous.candidates.map((c) => c.envKey),
      containsAll(['OPENAI_API_KEY', 'DEEPSEEK_API_KEY']),
    );

    final unknown = ApiKeyPrefixDetection.detect('custom-token-999');
    expect(unknown.kind, ApiKeyDetectionKind.unknown);
    expect(unknown.match, isNull);
  });

  testWidgets(
    'Smart Add FAB auto-detects keys, guards ambiguous sk-, supports backup pool mode, and surfaces incomplete pool entries',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final f = _ConnectionsFixture();
      final baseSend = f.http.override!;
      var openaiSet = false;
      final putGate = Completer<void>();
      var holdPut = false;
      final savedEnvWrites = <(String, String)>[];
      final addedPoolKeys = <Map<String, dynamic>>[];

      f.http.override = (method, path, query, body) async {
        if (path == 'profiles/active') {
          return {'current': 'work', 'active': 'work'};
        }
        if (path == 'env' && method == 'GET') {
          return {
            'OPENAI_API_KEY': {
              'is_set': openaiSet,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'openai-api',
              'provider_label': 'OpenAI API',
              'description': 'Use OpenAI GPT, voice, and image models.',
              'url': 'https://platform.openai.com/api-keys',
            },
            'OPENROUTER_API_KEY': {
              'is_set': true,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'openrouter',
              'provider_label': 'OpenRouter',
              'is_password': true,
              'advanced': true,
            },
            'DEEPSEEK_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'deepseek',
              'provider_label': 'DeepSeek',
              'is_password': true,
            },
            'DEEPSEEK_BASE_URL': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'deepseek',
              'provider_label': 'DeepSeek Base URL',
              'is_password': false,
            },
            'DISCORD_HOME_CHANNEL': {
              'is_set': true,
              'channel_managed': false,
              'category': 'messaging',
              'provider_label': 'Discord',
            },
            'FAL_KEY': {
              'is_set': true,
              'channel_managed': false,
              'category': 'tool',
              'provider_label': 'Fal.ai',
              'is_password': true,
            },
            'SEARXNG_URL': {
              'is_set': true,
              'channel_managed': false,
              'category': 'tool',
              'provider_label': 'SearXNG',
              'is_password': false,
            },
          };
        }
        if (path == 'env' && method == 'PUT') {
          if (holdPut) {
            holdPut = false;
            await putGate.future;
          }
          final key = body!['key'] as String;
          final value = body['value'] as String;
          savedEnvWrites.add((key, value));
          if (key == 'OPENAI_API_KEY') openaiSet = true;
          return {'ok': true, 'key': key};
        }
        if (path == 'credentials/pool' && method == 'GET') {
          return {
            'providers': [
              {
                'provider': 'openai-api',
                'entries': [
                  {
                    'index': 1,
                    'label': 'OPENAI_API_KEY',
                    'key_preview': openaiSet ? 'sk-p…6789' : '',
                    'request_count': 0,
                  },
                ],
              },
              {
                'provider': 'openrouter',
                'entries': [
                  {
                    'index': 1,
                    'label': 'OPENROUTER_API_KEY',
                    'key_preview': 'sk-o…1dd4',
                    'source': 'env:OPENROUTER_API_KEY',
                    'auth_type': 'api_key',
                    'request_count': 120,
                  },
                ],
              },
            ],
          };
        }
        if (path == 'credentials/pool' && method == 'POST') {
          addedPoolKeys.add(Map<String, dynamic>.of(body!));
          return {'ok': true};
        }
        return baseSend(method, path, query, body);
      };

      final profile = f.http.server.profile('work');
      addTearDown(f.http.server.close);
      String? clipboardValue = 'sk-proj-testkey6789';

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(profile),
            createServiceKeysSession: () => ProviderInventorySession(
              profile,
              scope: ProviderInventoryScope.serviceKeys,
            ),
            createCredentialPoolSession: () => CredentialPoolSession(profile),
            createCredentialEditor: (key, isSet) =>
                ProviderCredentialEditSession(profile, key: key, isSet: isSet),
            onOpenProvider: (_, _) async {},
            onOpenServiceKey: (_, _) async {},
            onOpenServiceKeyCatalog: (_) async {},
            onOpenHostedApp: (_, _) async {},
            onOpenAllMcp: (_) async {},
            readClipboard: () async => clipboardValue,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Incomplete OpenAI API pool entry surfaces in Needs attention with Key needed.
      expect(
        find.byKey(const ValueKey('attention-api-key-OPENAI_API_KEY')),
        findsOneWidget,
      );
      expect(find.text('Key needed'), findsOneWidget);
      // Channel home var must NOT appear as an AI provider or tool key.
      expect(
        find.byKey(const ValueKey('service-key-DISCORD_HOME_CHANNEL')),
        findsNothing,
      );
      // On All, FAB shows '+' icon.
      expect(find.byKey(const ValueKey('fab-icon-plus')), findsOneWidget);

      // Switch to Providers: FAB morphs to Key+.
      await tester.tap(
        find.byKey(const ValueKey('connections-filter-providers')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fab-icon-key-plus')), findsOneWidget);

      // Open Smart Add sheet via floating FAB.
      await tester.tap(find.byKey(const ValueKey('connections-fab')));
      await tester.pumpAndSettle();

      // 1) Ambiguous sk- requires explicit provider selection before confirm enables.
      await tester.enterText(
        find.byKey(const ValueKey('smart-add-key-input')),
        'sk-ambiguous-test',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('smart-add-ambiguous-banner')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Save API key'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );

      // 2) Tap 1-tap Paste button -> pastes sk-proj-... -> auto-detects OpenAI API.
      await tester.tap(find.byKey(const ValueKey('smart-add-paste-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('smart-add-detected-OPENAI_API_KEY')),
        findsOneWidget,
      );
      expect(find.text('Detected OpenAI API'), findsOneWidget);

      // Replacing an exact sk-proj- key with bare sk- must clear the stale OpenAI destination!
      await tester.enterText(
        find.byKey(const ValueKey('smart-add-key-input')),
        'sk-ambiguous-again',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('smart-add-detected-OPENAI_API_KEY')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('smart-add-ambiguous-banner')),
        findsOneWidget,
      );

      // Pasting an already-set tool key (FAL_KEY) stays in primary mode with Save enabled.
      await tester.enterText(
        find.byKey(const ValueKey('smart-add-key-input')),
        'fal_replacement_token',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('smart-add-detected-FAL_KEY')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('smart-add-mode-backup')), findsNothing);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Save API key'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNotNull,
      );

      // Re-paste OpenAI project key and save.
      await tester.tap(find.byKey(const ValueKey('smart-add-paste-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('smart-add-detected-OPENAI_API_KEY')),
        findsOneWidget,
      );

      // Save stays open & busy while PUT /api/env is held, then closes on success.
      holdPut = true;
      await tester.tap(find.byTooltip('Save API key'));
      await tester.pump();
      expect(find.byKey(const ValueKey('smart-add-key-input')), findsOneWidget);
      putGate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('smart-add-key-input')), findsNothing);
      expect(savedEnvWrites, [('OPENAI_API_KEY', 'sk-proj-testkey6789')]);
      // Attention banner clears after save + refresh!
      expect(
        find.byKey(const ValueKey('attention-api-key-OPENAI_API_KEY')),
        findsNothing,
      );

      // 3) Reopen FAB: unknown key opens target picker excluding non-secret URL settings.
      await tester.tap(find.byKey(const ValueKey('connections-fab')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('smart-add-key-input')),
        'custom-unrecognized-token',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('smart-add-pick-OPENROUTER_API_KEY')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('smart-add-pick-DEEPSEEK_BASE_URL')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('smart-add-pick-SEARXNG_URL')),
        findsNothing,
      );

      // 4) Paste an OpenRouter key -> defaults to Add as backup key; toggling Replace primary persists on edit.
      clipboardValue = 'sk-or-v1-backupkey999';
      await tester.tap(find.byKey(const ValueKey('smart-add-paste-button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('smart-add-mode-backup')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('smart-add-mode-primary')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('smart-add-key-input')),
        'sk-or-v1-backupkey999x',
      );
      await tester.pumpAndSettle();
      // Still on Replace primary after editing the same OpenRouter key.
      expect(find.byTooltip('Save API key'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('smart-add-mode-backup')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add backup key'));
      await tester.pumpAndSettle();
      expect(addedPoolKeys, hasLength(1));
      expect(addedPoolKeys.single['provider'], 'openrouter');
      expect(addedPoolKeys.single['api_key'], 'sk-or-v1-backupkey999x');

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'every brand vector in kBrandVectorSpecs parses to non-empty geometry and resolves Hermes/taxonomy brands',
    () {
      expect(kBrandVectorSpecs.length, greaterThanOrEqualTo(600));
      for (final entry in kBrandVectorSpecs.entries) {
        final spec = entry.value;
        final path = parseSvgPathData(
          spec.path,
          fillType: spec.evenOdd ? PathFillType.evenOdd : PathFillType.nonZero,
        );
        expect(
          path.getBounds().isEmpty,
          isFalse,
          reason: 'Brand vector "${entry.key}" parsed to empty bounds',
        );
        expect(spec.viewBox, greaterThan(0));
      }

      // Hermes AI providers, OAuth providers, tool keys, messaging, and hosted apps.
      const expectedMappings = <String, String>{
        'OPENAI_API_KEY': 'openai',
        'OPENROUTER_API_KEY': 'openrouter',
        'TOKENHUB_API_KEY': 'tencent',
        'TOKENPLAN_API_KEY': 'tencent',
        'COMMANDCODE_API_KEY': 'commandcode',
        'ZAI_API_KEY': 'zai',
        'Z_AI_API_KEY': 'zai',
        'NOUS_API_KEY': 'nousresearch',
        'HERMES_ANON_API_SECRET': 'nousresearch',
        'GMI_API_KEY': 'gmicloud',
        'BROWSERBASE_API_KEY': 'browserbase',
        'BROWSER_USE_API_KEY': 'browser_use',
        'MEM0_API_KEY': 'mem0',
        'SUPERMEMORY_API_KEY': 'supermemory',
        'KEENABLE_API_KEY': 'keenable',
        'PARALLEL_API_KEY': 'parallel',
        'BRAVE_SEARCH_API_KEY': 'brave',
        'outlook': 'microsoftoutlook',
        'microsoft_onedrive': 'microsoftonedrive',
        'linkedin': 'linkedin',
        'salesforce': 'salesforce',
        'docusign': 'docusign',
        'feishu': 'feishu',
        'dingtalk': 'dingtalk',
        'wecom': 'wecom',
        'photon': 'photon',
        'monday': 'monday',
        'pandadoc': 'pandadoc',
        'granola_mcp': 'granola_mcp',
        'comfy-cloud': 'comfyui',
        'higgsfield': 'higgsfield',
        'context7': 'context7',
        'deepwiki': 'deepwiki',
        'greptile': 'greptile',
        'semgrep': 'semgrep',
        'neon': 'neon',
        'qdrant': 'qdrant',
        'weaviate': 'weaviate',
        'pinecone': 'pinecone',
        'tableau': 'tableau',
        'playwright': 'playwright',
      };
      for (final entry in expectedMappings.entries) {
        expect(
          resolveBrandVectorKey(entry.key),
          entry.value,
          reason: 'Expected "${entry.key}" -> "${entry.value}"',
        );
      }

      // Label-based resolution works for custom MCP server ids.
      expect(
        resolveBrandVectorKey('my-work-server', label: 'Microsoft Outlook'),
        'microsoftoutlook',
      );

      // Hermes plumbing keys must not false-match unrelated SaaS brands.
      expect(resolveBrandVectorKey('RAMP_ROUTER_API_KEY'), isNull);
      expect(resolveBrandVectorKey('API_SERVER_KEY'), isNull);
    },
  );

  testWidgets(
    'ConnectionBrandMark renders monogram badges for unlisted hosted apps instead of generic key icons',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: const Scaffold(
            body: Row(
              children: [
                ConnectionBrandMark(
                  id: 'unlisted_acme_crm',
                  label: 'Acme CRM',
                  kind: AppConnectionKind.hostedApp,
                ),
                ConnectionBrandMark(
                  id: 'RAMP_ROUTER_API_KEY',
                  label: 'Ramp Router',
                  kind: AppConnectionKind.provider,
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('AC'), findsOneWidget);
      expect(find.byIcon(Icons.alt_route_rounded), findsOneWidget);
      expect(find.byIcon(Icons.key_outlined), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'ConnectionCustomIconStore syncs manifest, uses disk cache, uploads, removes, and degrades on 404',
    () async {
      expect(normalizeConnectionIconSlug('Cellar Door'), 'cellar-door');
      expect(normalizeConnectionIconSlug('OPENAI_API_KEY'), 'openai_api_key');
      expect(normalizeConnectionIconSlug('   ...  '), isNull);

      final samplePng = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      final tempDir = await Directory.systemTemp.createTemp(
        'wing_custom_icon_test_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final diskCache = ConnectionIconDiskCache(
        directoryProvider: () async => tempDir,
      );
      var downloads = 0;
      var pluginInstalled = true;
      final storedIcons = <String, ({String hash, Uint8List bytes})>{
        'cellar-door': (hash: 'hash_v1', bytes: samplePng),
      };

      final server = AdministrationRepository(
        connectionId: 'conn-1',
        connectionIdentity: 'https://hermes.example.test',
        connectionLabel: 'Claw',
        request: (method, path, query, body) async {
          if (!pluginInstalled &&
              path.startsWith('plugins/wing/connection-icons/v1')) {
            throw DashboardHttpException(404, path);
          }
          if (method == 'GET' && path == 'plugins/wing/connection-icons/v1') {
            return {
              'icons': {
                for (final e in storedIcons.entries)
                  e.key: {
                    'hash': e.value.hash,
                    'content_type': 'image/png',
                    'bytes': e.value.bytes.length,
                  },
              },
            };
          }
          if (method == 'PUT' &&
              path.startsWith('plugins/wing/connection-icons/v1/')) {
            final slug = Uri.decodeComponent(path.split('/').last);
            final bytes = base64Decode(body!['data_base64'] as String);
            storedIcons[slug] = (hash: 'hash_v2', bytes: bytes);
            return {
              'slug': slug,
              'hash': 'hash_v2',
              'content_type': body['content_type'],
              'bytes': bytes.length,
            };
          }
          if (method == 'DELETE' &&
              path.startsWith('plugins/wing/connection-icons/v1/')) {
            final slug = Uri.decodeComponent(path.split('/').last);
            final removed = storedIcons.remove(slug) != null;
            return {'slug': slug, 'deleted': removed};
          }
          throw StateError('Unexpected $method $path');
        },
        settingsWrite: (_, _, _, _) async => const {},
        ownedMutation: (_, _, _, _, _, _) async => const {},
        gateway: (_) => throw UnimplementedError(),
        downloadBytes: (path, query) async {
          downloads++;
          final slug = Uri.decodeComponent(path.split('/').last);
          final entry = storedIcons[slug]!;
          return (bytes: entry.bytes, contentDisposition: null);
        },
      );
      addTearDown(server.close);

      final store = ConnectionCustomIconStore(
        diskCache: diskCache,
        prepareImage: (raw) async => (contentType: 'image/png', bytes: raw),
      );

      // 1) Initial refresh downloads once and writes to disk cache.
      await store.refresh(server, force: true);
      expect(store.pluginSupportedFor(server.connectionIdentity), isTrue);
      expect(downloads, 1);
      expect(store.bytesFor(server.connectionIdentity, 'cellar-door'), samplePng);

      // Wait briefly for async best-effort disk write, then verify a fresh store
      // hydrates from disk cache with 0 network downloads.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final secondStore = ConnectionCustomIconStore(
        diskCache: diskCache,
        prepareImage: (raw) async => (contentType: 'image/png', bytes: raw),
      );
      await secondStore.refresh(server, force: true);
      expect(downloads, 1);
      expect(
        secondStore.bytesFor(server.connectionIdentity, 'cellar-door'),
        samplePng,
      );

      // 2) Failed replacement download retries cleanly on next refresh instead of retaining stale hash.
      var failNextDownload = true;
      final replacementPng = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEklEQVR42mP8z8AARAwMjDAGACgBA/9R2S/LAAAAAElFTkSuQmCC',
      );
      storedIcons['cellar-door'] = (hash: 'hash_v2_new', bytes: replacementPng);
      final retryServer = AdministrationRepository(
        connectionId: 'conn-1',
        connectionIdentity: 'https://hermes.example.test',
        connectionLabel: 'Claw',
        request: server.request,
        settingsWrite: (_, _, _, _) async => const {},
        ownedMutation: (_, _, _, _, _, _) async => const {},
        gateway: (_) => throw UnimplementedError(),
        downloadBytes: (path, query) async {
          if (failNextDownload) {
            failNextDownload = false;
            throw StateError('transient download failure');
          }
          return (bytes: replacementPng, contentDisposition: null);
        },
      );
      addTearDown(retryServer.close);
      await store.refresh(retryServer, force: true);
      expect(store.bytesFor(server.connectionIdentity, 'cellar-door'), samplePng);
      await store.refresh(retryServer, force: true);
      expect(
        store.bytesFor(server.connectionIdentity, 'cellar-door'),
        replacementPng,
      );

      // 3) Upload and remove update store immediately.
      expect(await store.upload(server, 'my-mcp', samplePng), isTrue);
      expect(store.hasCustomIcon(server.connectionIdentity, 'my-mcp'), isTrue);
      expect(await store.remove(server, 'my-mcp'), isTrue);
      expect(store.hasCustomIcon(server.connectionIdentity, 'my-mcp'), isFalse);

      // 3) Vanilla Hermes without plugin (404) degrades quietly.
      pluginInstalled = false;
      final vanillaStore = ConnectionCustomIconStore(diskCache: diskCache);
      await vanillaStore.refresh(server, force: true);
      expect(
        vanillaStore.pluginSupportedFor(server.connectionIdentity),
        isFalse,
      );
    },
  );

  testWidgets(
    'Long-pressing a connection icon opens the custom icon sheet to upload and reset live',
    (tester) async {
      final samplePng = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      final stored = <String, Uint8List>{};
      final uploadGate = Completer<void>();
      final deleteGate = Completer<void>();
      final server = AdministrationRepository(
        connectionId: 'conn-ui',
        connectionIdentity: 'https://hermes-ui.example.test',
        connectionLabel: 'Claw',
        request: (method, path, query, body) async {
          if (method == 'GET' && path == 'plugins/wing/connection-icons/v1') {
            return {'icons': <String, dynamic>{}};
          }
          if (method == 'PUT' &&
              path == 'plugins/wing/connection-icons/v1/cellar-door') {
            await uploadGate.future;
            final bytes = base64Decode(body!['data_base64'] as String);
            stored['cellar-door'] = bytes;
            return {
              'slug': 'cellar-door',
              'hash': 'abc123',
              'content_type': 'image/png',
              'bytes': bytes.length,
            };
          }
          if (method == 'DELETE' &&
              path == 'plugins/wing/connection-icons/v1/cellar-door') {
            await deleteGate.future;
            stored.remove('cellar-door');
            return {'slug': 'cellar-door', 'deleted': true};
          }
          return const {};
        },
        settingsWrite: (_, _, _, _) async => const {},
        ownedMutation: (_, _, _, _, _, _) async => const {},
        gateway: (_) => throw UnimplementedError(),
      );
      addTearDown(server.close);

      final store = ConnectionCustomIconStore(
        pickImage: () async => samplePng,
        prepareImage: (raw) async => (contentType: 'image/png', bytes: raw),
      );
      await store.refresh(server, force: true);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: ConnectionCustomIconScope(
            store: store,
            server: server,
            child: const Scaffold(
              body: Center(
                child: ConnectionBrandMark(
                  id: 'cellar-door',
                  label: 'Cellar Door',
                  kind: AppConnectionKind.mcpServer,
                  size: 44,
                  tapToCustomize: true,
                ),
              ),
            ),
          ),
        ),
      );

      // Initially shows deterministic monogram CD (no built-in vector for cellar-door).
      expect(find.text('CD'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('custom-brand-icon-cellar-door')),
        findsNothing,
      );

      // Tap icon badge -> opens custom icon sheet -> upload held to verify busy frame!
      await tester.tap(find.byTooltip('Customize Cellar Door icon'));
      await tester.pumpAndSettle();
      expect(find.text('Cellar Door icon'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('custom-icon-upload-button')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Modal must stay open and show busy loading slot without throwing!
      expect(find.text('Cellar Door icon'), findsOneWidget);
      expect(tester.takeException(), isNull);

      uploadGate.complete();
      await tester.pumpAndSettle();

      // Sheet closes on success and live badge now displays the uploaded image.
      expect(find.text('Cellar Door icon'), findsNothing);
      expect(
        find.byKey(const ValueKey('custom-brand-icon-cellar-door')),
        findsOneWidget,
      );
      expect(stored.containsKey('cellar-door'), isTrue);

      // Reopen sheet and tap Reset to default icon (held to verify busy frame) -> reverts cleanly.
      await tester.tap(find.byTooltip('Customize Cellar Door icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom-icon-reset-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Cellar Door icon'), findsOneWidget);
      expect(tester.takeException(), isNull);

      deleteGate.complete();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('custom-brand-icon-cellar-door')),
        findsNothing,
      );
      expect(find.text('CD'), findsOneWidget);
      expect(stored.containsKey('cellar-door'), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Connections All unifies section headers with See all, hides unconnected catalog dumps, and uses compact empty CTA cards',
    (tester) async {
      final f = _ConnectionsFixture();
      addTearDown(f.http.server.close);
      final baseRpc = f.http.rpcOverride!;
      f.http.rpcOverride = (method, params) async {
        if (method == 'connectors.catalog') {
          return {
            'connectors': [
              {
                'slug': 'adobe',
                'name': 'Adobe Marketing Agent',
                'description': 'Use Adobe Marketing Agent through Hermes',
                'category': 'marketing',
              },
              {
                'slug': 'ahrefs',
                'name': 'Ahrefs',
                'description': 'SEO and backlink analytics',
                'category': 'marketing',
              },
              {
                'slug': 'airtable',
                'name': 'Airtable',
                'description': 'Bases, tables and records',
                'category': 'productivity',
              },
              {
                'slug': 'amplitude',
                'name': 'Amplitude',
                'description': 'Product analytics',
                'category': 'analytics',
              },
              {
                'slug': 'apollo',
                'name': 'Apollo',
                'description': 'Sales intelligence',
                'category': 'sales',
              },
              {
                'slug': 'asana',
                'name': 'Asana',
                'description': 'Project tasks',
                'category': 'productivity',
              },
            ],
          };
        }
        if (method == 'connectors.accounts') {
          return {'accounts': []};
        }
        return baseRpc(method, params);
      };

      final profile = f.http.server.profile('work');
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(profile),
            createServiceKeysSession: () => ProviderInventorySession(
              profile,
              scope: ProviderInventoryScope.serviceKeys,
            ),
            createCredentialPoolSession: () => CredentialPoolSession(profile),
            onOpenHostedApp: (_, _) async {},
            onOpenAllMcp: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final listScrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;

      // No legacy inconsistent labels or bottom rows on populated sections.
      expect(find.text('Manage'), findsNothing);
      expect(find.text('All apps'), findsNothing);
      expect(find.text('Browse all 6 apps'), findsNothing);
      expect(find.text('MCP connectors'), findsNothing);

      // Apps section does not dump alphabetical unconnected catalog cards onto All.
      expect(find.text('Adobe Marketing Agent'), findsNothing);
      expect(find.text('Ahrefs'), findsNothing);
      expect(find.text('Amplitude'), findsNothing);

      // Populated AI providers section shows See all and availability subtitle.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('connections-section-action-providers')),
        200,
        scrollable: listScrollable,
      );
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey('connections-section-action-providers'),
          ),
          matching: find.text('See all'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('connections-empty-providers')), findsNothing);

      // Empty Apps section shows See all and one compact full-width Add app card.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('connections-empty-apps')),
        200,
        scrollable: listScrollable,
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('connections-section-action-apps')),
          matching: find.text('See all'),
        ),
        findsOneWidget,
      );
      expect(find.text('Add app'), findsOneWidget);
      expect(
        find.text('6 available · Airtable, Asana, Adobe Marketing Agent and more'),
        findsOneWidget,
      );

      final emptyAppsCard = tester.getRect(
        find.byKey(const ValueKey('connections-empty-apps')),
      );
      expect(emptyAppsCard.width, greaterThan(300));

      // Populated MCP & Tool keys section shows See all and availability subtitle,
      // with no separate bottom MCP connectors row on All.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('connections-section-action-mcp')),
        200,
        scrollable: listScrollable,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('connections-section-action-mcp')),
          matching: find.text('See all'),
        ),
        findsOneWidget,
      );
      expect(find.text('MCP connectors'), findsNothing);

      // Tapping See all on MCP switches to the MCP & Tools tab where MCP connectors lives.
      await tester.tap(
        find.byKey(const ValueKey('connections-section-action-mcp')),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('MCP connectors'),
        200,
        scrollable: listScrollable,
      );
      expect(find.text('MCP connectors'), findsOneWidget);

      // Return to All and tap the Add app card -> opens Apps filter with all 6 apps.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('connections-filter-all')),
        -200,
        scrollable: listScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('connections-filter-all')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('connections-empty-apps')),
        200,
        scrollable: listScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('connections-empty-apps')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Asana'),
        200,
        scrollable: listScrollable,
      );
      expect(find.text('Apollo'), findsOneWidget);
      expect(find.text('Asana'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hosted app detail shows skeleton on held load, hero card, empty state, branded sheet and held removal',
    (tester) async {
      final fixture = HostedConnectorFixture();
      addTearDown(fixture.server.close);
      final baseHostedRpc = fixture.rpcOverride!;
      fixture.rpcOverride = (method, params) async {
        if (method == 'connectors.catalog') {
          return {
            'connectors': [
              {
                'slug': 'adobe',
                'name': 'Adobe Marketing Agent',
                'description': 'Use Adobe Marketing Agent through Hermes',
                'category': 'marketing',
              },
            ],
          };
        }
        return baseHostedRpc(method, params);
      };
      fixture.accounts.clear();
      fixture.accountsGate = Completer<void>();

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminHostedConnectorAccountsPage(
            profile: fixture.server.profile('personal'),
            focusedSlug: 'adobe',
          ),
        ),
      );
      await tester.pump();

      // Frame 0 while held: skeleton placeholders reserve layout alongside header Wing.
      expect(find.byType(ConnectionDetailSkeleton), findsOneWidget);
      expect(find.byType(StudioSkeletonBar), findsWidgets);

      fixture.accountsGate!.complete();
      fixture.accountsGate = null;
      await tester.pumpAndSettle();

      expect(find.byType(ConnectionDetailHeroCard), findsOneWidget);
      expect(find.text('Adobe Marketing Agent'), findsOneWidget);
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.text('No accounts connected yet'), findsOneWidget);
      expect(
        find.byTooltip('Connect Adobe Marketing Agent account'),
        findsOneWidget,
      );

      // Open account naming sheet and verify brand mark + form controls.
      await tester.tap(find.text('Connect account'));
      await tester.pumpAndSettle();
      expect(find.text('Connect Adobe Marketing Agent'), findsOneWidget);
      expect(find.byType(ConnectionBrandMark), findsWidgets);
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();

      // Switch to populated account and verify held destructive removal stays open with progress.
      fixture.accounts
        ..clear()
        ..add({
          'connection_id': 'conn-adobe-1',
          'connector': 'adobe',
          'label': 'Marketing',
          'alias': 'work',
          'status': 'active',
          'status_reason': null,
          'active': true,
          'disabled': false,
        });
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminHostedConnectorAccountsPage(
            profile: fixture.server.profile('personal'),
            focusedSlug: 'adobe',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Connected accounts'), findsOneWidget);
      expect(find.text('work'), findsOneWidget);
      fixture.mutationGate = Completer<void>();
      await tester.tap(find.byTooltip('Remove work'));
      await tester.pumpAndSettle();
      expect(find.text('Remove work?'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove account'));
      await tester.pump();
      // Dialog remains open with active component progress while held.
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      fixture.mutationGate!.complete();
      fixture.mutationGate = null;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('No accounts connected yet'), findsOneWidget);

      // Uncertain removal failure closes the dialog into the page's refresh recovery
      // instead of stranding the user on an unactionable in-dialog Retry button.
      fixture.accounts
        ..clear()
        ..add({
          'connection_id': 'conn-adobe-2',
          'connector': 'adobe',
          'label': 'Personal',
          'alias': 'personal',
          'status': 'active',
          'status_reason': null,
          'active': true,
          'disabled': false,
        });
      fixture.failMutation = true;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminHostedConnectorAccountsPage(
            profile: fixture.server.profile('personal'),
            focusedSlug: 'adobe',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove personal'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove account'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.textContaining('Refresh accounts before trying again.'),
        findsOneWidget,
      );
      expect(find.byTooltip('Retry'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AdminMessagingPlatformPage keeps a single progress cue for held Test and Save and guards Back while saving',
    (tester) async {
      final fixture = AdministrationFixture('Claw');
      addTearDown(fixture.server.close);
      final testGate = Completer<Map<String, dynamic>>();
      final saveGate = Completer<Map<String, dynamic>>();
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'alfred'},
            ],
          };
        }
        if (path == 'profiles/active') return {'current': 'alfred'};
        if (path == 'messaging/platforms' && method == 'GET') {
          return {
            'platforms': [
              {
                'id': 'telegram',
                'name': 'Telegram',
                'description': 'Telegram bot',
                'enabled': true,
                'configured': true,
                'gateway_running': true,
                'state': 'connected',
                'env_vars': [
                  {
                    'key': 'TELEGRAM_ALLOWED_USERS',
                    'required': false,
                    'is_set': true,
                    'value': '12345',
                    'description': 'Allowed IDs',
                    'prompt': 'Allowed users',
                  },
                ],
              },
            ],
          };
        }
        if (path == 'messaging/platforms/telegram/test' && method == 'POST') {
          return testGate.future;
        }
        if (path == 'messaging/platforms/telegram' && method == 'PUT') {
          return saveGate.future;
        }
        return {};
      };

      final session = MessagingPlatformsSession(
        fixture.server.profile('alfred'),
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: StudioLoadingFrame(
            child: AdminMessagingPlatformPage(
              session: session,
              platformId: 'telegram',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Held Test: button spinner owns progress without duplicating the header Wing.
      await tester.tap(find.byKey(const ValueKey('messaging-platform-test-button')));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(StudioLoading), findsNothing);
      testGate.complete({'ok': true, 'state': 'connected', 'message': 'OK'});
      await tester.pumpAndSettle();

      // Held Save: StudioFormActions spinner owns progress without header Wing,
      // and PopScope blocks dismissal while saving.
      await tester.enterText(
        find.byKey(const ValueKey('messaging-env-TELEGRAM_ALLOWED_USERS')),
        '12345,67890',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Save changes'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(StudioLoading), findsNothing);
      expect(
        tester.widget<PopScope>(find.byType(PopScope).first).canPop,
        isFalse,
      );
      saveGate.complete({'ok': true, 'platform': 'telegram'});
      await tester.pumpAndSettle();
      expect(
        tester.widget<PopScope>(find.byType(PopScope).first).canPop,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  const capturePolish = bool.fromEnvironment('CAPTURE_CONNECTIONS_POLISH');
  testWidgets(
    'Connections detail screens render cleanly across dark/light themes and normal/enlarged text',
    (tester) async {
      if (capturePolish) {
        const fontDir = String.fromEnvironment('CAPTURE_FONT_DIR');
        await tester.runAsync(() async {
          for (final entry in {
            'Roboto': 'Roboto-Regular.ttf',
            'MaterialIcons': 'MaterialIcons-Regular.otf',
          }.entries) {
            await (FontLoader(entry.key)..addFont(
                  File(
                    '$fontDir/${entry.value}',
                  ).readAsBytes().then((b) => ByteData.sublistView(b)),
                ))
                .load();
          }
        });
      }

      const captureKey = ValueKey('connections-polish-capture');
      Future<void> capture(String name) async {
        if (!capturePolish) return;
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(captureKey),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final file = File('build/design-previews/connections-polish/$name.png');
            file.parent.createSync(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }

      Future<void> mount(
        Widget page,
        Brightness brightness,
        double scale,
      ) async {
        tester.view.physicalSize = Size(scale > 1 ? 320 : 390, 844);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: page,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      addTearDown(tester.view.reset);

      for (final brightness in Brightness.values) {
        for (final scale in [1.0, 2.0]) {
          final tag = '${brightness.name}-${scale.toInt()}x';

          // 1. Connections All overview (Apps vertical cards).
          final connFixture = _ConnectionsFixture();
          final baseRpc = connFixture.http.rpcOverride!;
          connFixture.http.rpcOverride = (method, params) async {
            if (method == 'connectors.catalog') {
              return {
                'connectors': [
                  {
                    'slug': 'adobe',
                    'name': 'Adobe Marketing Agent',
                    'description': 'Use Adobe Marketing Agent through Hermes',
                    'category': 'marketing',
                  },
                  {
                    'slug': 'ahrefs',
                    'name': 'Ahrefs',
                    'description': 'SEO analytics and keyword insights',
                    'category': 'marketing',
                  },
                  {
                    'slug': 'airtable',
                    'name': 'Airtable',
                    'description': 'Bases, tables and records',
                    'category': 'productivity',
                  },
                  {
                    'slug': 'amplitude',
                    'name': 'Amplitude',
                    'description': 'Product analytics',
                    'category': 'analytics',
                  },
                  {
                    'slug': 'apollo',
                    'name': 'Apollo',
                    'description': 'Lead enrichment',
                    'category': 'sales',
                  },
                ],
              };
            }
            if (method == 'connectors.accounts') return {'accounts': []};
            return baseRpc(method, params);
          };
          await mount(
            AdminAppConnectionsPage(
              createSession: () =>
                  AppConnectionsSession(connFixture.http.server.profile('work')),
              onOpenHostedApp: (_, _) async {},
            ),
            brightness,
            scale,
          );
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('connections-empty-apps')),
            220,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          await capture('01-overview-apps-$tag');
          expect(tester.takeException(), isNull);
          connFixture.http.server.close();

          // 2. Hosted app detail (empty state + sheet with keyboard).
          final hosted = HostedConnectorFixture();
          final baseHostedRpc = hosted.rpcOverride!;
          hosted.rpcOverride = (method, params) async {
            if (method == 'connectors.catalog') {
              return {
                'connectors': [
                  {
                    'slug': 'adobe',
                    'name': 'Adobe Marketing Agent',
                    'description': 'Use Adobe Marketing Agent through Hermes',
                    'category': 'marketing',
                  },
                ],
              };
            }
            return baseHostedRpc(method, params);
          };
          hosted.accounts.clear();
          await mount(
            AdminHostedConnectorAccountsPage(
              profile: hosted.server.profile('personal'),
              focusedSlug: 'adobe',
            ),
            brightness,
            scale,
          );
          await capture('02-hosted-app-empty-$tag');
          expect(tester.takeException(), isNull);
          hosted.server.close();

          // 3. MCP Connector detail (cellar-door with cached runtime).
          final mcpFixture = AdministrationFixture('Claw');
          mcpFixture.override = (method, path, query, body) async {
            if (path == 'profiles') {
              return {
                'profiles': [
                  {'name': 'alfred'},
                ],
              };
            }
            if (path == 'profiles/active') return {'current': 'alfred'};
            if (path == 'mcp/servers') {
              return {
                'servers': [
                  {
                    'name': 'cellar-door',
                    'transport': 'http',
                    'auth': 'bearer',
                    'enabled': true,
                    'source': 'config',
                    'plugin': null,
                  },
                ],
              };
            }
            return {};
          };
          mcpFixture.rpcOverride = (method, params) async {
            if (method == 'mcp.servers.status') {
              return {
                'checked_at': DateTime.utc(2026, 12, 15, 11, 15).millisecondsSinceEpoch,
                'servers': [
                  {
                    'name': 'cellar-door',
                    'transport': 'http',
                    'tools': 16,
                    'connected': true,
                    'disabled': false,
                    'needs_auth': false,
                    'status': 'connected',
                    'source': 'config',
                    'plugin': null,
                  },
                ],
              };
            }
            return {};
          };
          await mount(
            AdminConnectorDetail(
              createRoute: () => ProfileConnectorsSession.openStandaloneDetail(
                mcpFixture.server.profile('alfred'),
                'cellar-door',
              ),
            ),
            brightness,
            scale,
          );
          await capture('03-mcp-detail-$tag');
          expect(tester.takeException(), isNull);
          mcpFixture.server.close();

          // 4. OAuth Provider detail (ChatGPT / Codex).
          final providerFixture = AdministrationFixture('Claw');
          providerFixture.override = (method, path, query, body) async {
            if (path == 'profiles') {
              return {
                'profiles': [
                  {'name': 'alfred'},
                ],
              };
            }
            if (path == 'profiles/active') return {'current': 'alfred'};
            if (path == 'providers/oauth') {
              return {
                'providers': [
                  {
                    'id': 'openai-codex',
                    'name': 'ChatGPT / Codex',
                    'flow': 'device_code',
                    'status': {
                      'logged_in': true,
                      'source': 'hermes-auth-store',
                      'source_label': 'chatgpt',
                      'has_refresh_token': true,
                    },
                  },
                ],
              };
            }
            return {};
          };
          await mount(
            AdminProviderDetail(
              createSession: () => ProviderRecovery(
                providerFixture.server.profile('alfred'),
                providerId: 'openai-codex',
              ),
              onKeys: (_) async {},
            ),
            brightness,
            scale,
          );
          await capture('04-provider-detail-$tag');
          expect(tester.takeException(), isNull);
          providerFixture.server.close();

          // 5. API key editor (OpenRouter).
          final secretFixture = AdministrationFixture('Claw');
          secretFixture.override = (method, path, query, body) async {
            if (path == 'profiles') {
              return {
                'profiles': [
                  {'name': 'alfred'},
                ],
              };
            }
            if (path == 'profiles/active') return {'current': 'alfred'};
            if (path == 'env') {
              return {
                'OPENROUTER_API_KEY': {
                  'is_set': true,
                  'channel_managed': false,
                  'category': 'provider',
                  'provider_label': 'OpenRouter',
                  'description': 'Route requests across frontier models via OpenRouter.',
                  'url': 'https://openrouter.ai/keys',
                },
              };
            }
            return {};
          };
          await mount(
            AdminSecretPage(
              profile: secretFixture.server.profile('alfred'),
              name: 'OPENROUTER_API_KEY',
            ),
            brightness,
            scale,
          );
          await capture('05-api-key-editor-$tag');
          expect(tester.takeException(), isNull);
          secretFixture.server.close();

          // 6. Messaging platform detail (Telegram).
          final msgFixture = AdministrationFixture('Claw');
          msgFixture.override = (method, path, query, body) async {
            if (path == 'profiles') {
              return {
                'profiles': [
                  {'name': 'alfred'},
                ],
              };
            }
            if (path == 'profiles/active') return {'current': 'alfred'};
            if (path == 'messaging/platforms') {
              return {
                'platforms': [
                  {
                    'id': 'telegram',
                    'name': 'Telegram',
                    'description': 'Run Hermes from Telegram DMs, groups, and topics.',
                    'enabled': true,
                    'configured': true,
                    'gateway_running': true,
                    'state': 'connected',
                    'home_channel': {
                      'platform': 'telegram',
                      'chat_id': '6049280298',
                      'name': 'Home',
                    },
                    'env_vars': [
                      {
                        'key': 'TELEGRAM_BOT_TOKEN',
                        'required': true,
                        'is_set': true,
                        'redacted_value': '«redacted:8432...YHRI»',
                        'value': null,
                        'description': 'Bot token from @BotFather',
                        'prompt': 'Telegram bot token',
                      },
                    ],
                  },
                ],
              };
            }
            return {};
          };
          final msgSession = MessagingPlatformsSession(
            msgFixture.server.profile('alfred'),
          );
          await mount(
            AdminMessagingPlatformPage(
              session: msgSession,
              platformId: 'telegram',
            ),
            brightness,
            scale,
          );
          await capture('06-messaging-detail-$tag');
          expect(tester.takeException(), isNull);
          msgSession.dispose();
          msgFixture.server.close();

          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );

  testWidgets(
    'MCP connector removal holds confirmation dialog open, handles rejection retry, reduced motion, and uncertain write recovery',
    (tester) async {
      final fixture = AdministrationFixture('Claw');
      addTearDown(fixture.server.close);
      var removed = false;
      var mode = 'reject';
      Completer<void>? deleteGate;
      var deletes = 0;
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal'},
            ],
          };
        }
        if (path == 'profiles/active') return {'current': 'personal'};
        if (method == 'GET' && path == 'mcp/servers') {
          return {
            'servers': [
              if (!removed)
                {
                  'name': 'aspire',
                  'transport': 'http',
                  'auth': 'oauth',
                  'enabled': true,
                  'source': 'config',
                  'plugin': null,
                },
            ],
          };
        }
        if (method == 'DELETE' && path == 'mcp/servers/aspire') {
          deletes++;
          if (mode == 'reject') {
            mode = 'hold';
            throw DashboardHttpException(409, path);
          }
          if (mode == 'hold') {
            deleteGate = Completer<void>();
            await deleteGate!.future;
            removed = true;
            return {'ok': true};
          }
          if (mode == 'timeout') {
            throw TimeoutException('Timed out');
          }
        }
        throw StateError('Unexpected $method $path');
      };

      final session = ProfileConnectorsSession(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      await session.refresh();

      Future<void> openDetail(WidgetTester tester, {bool reducedMotion = false}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(disableAnimations: reducedMotion),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => AdminConnectorDetail(
                          createRoute: () => session.openDetail(
                            'aspire',
                            signInOnOpen: false,
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Open detail'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open detail'));
        await tester.pumpAndSettle();
      }

      await openDetail(tester, reducedMotion: true);
      await tester.scrollUntilVisible(find.text('Remove connector'), 200);
      await tester.tap(find.text('Remove connector'));
      await tester.pumpAndSettle();
      expect(find.text('Remove aspire?'), findsOneWidget);

      // 1. Clean 409 client rejection stays in dialog with inline StudioError.
      final confirmButton = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byTooltip('Remove'),
      );
      await tester.tap(confirmButton);
      await tester.pumpAndSettle();
      expect(find.text('Remove aspire?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(StudioError),
        ),
        findsOneWidget,
      );
      expect(deletes, 1);

      // 2. Retry while held: dialog stays open with static reduced-motion
      // progress, no competing header Wing, and blocks dismissal/repeat taps.
      await tester.tap(confirmButton);
      await tester.pump();
      await tester.pump();
      expect(find.text('Remove aspire?'), findsOneWidget);
      expect(find.bySemanticsLabel('Removing connector'), findsOneWidget);
      expect(find.byType(StudioLoading), findsNothing);
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        0.75,
      );
      final cancelButton = tester.widget<IconButton>(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
      );
      expect(cancelButton.onPressed, isNull);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.tap(confirmButton, warnIfMissed: false);
      await tester.pump();
      expect(find.text('Remove aspire?'), findsOneWidget);
      expect(deletes, 2);

      deleteGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Remove aspire?'), findsNothing);
      expect(find.text('Open detail'), findsOneWidget);

      // 3. Uncertain timeout after dispatch closes dialog into page recovery.
      removed = false;
      mode = 'timeout';
      await session.refresh();
      await openDetail(tester);
      await tester.scrollUntilVisible(find.text('Remove connector'), 200);
      await tester.tap(find.text('Remove connector'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton);
      await tester.pumpAndSettle();
      expect(find.text('Remove aspire?'), findsNothing);
      expect(
        find.textContaining('Refresh the connector list before retrying.'),
        findsOneWidget,
      );
    },
  );

  test(
    'ConnectionCustomIconStore ignores stale manifest GET results after upload or remove',
    () async {
      final pngBytes = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D,
      ]);
      final getGate = Completer<Map<String, dynamic>>();
      final server = _RaceIconServer(
        connectionIdentity: 'host-race',
        request: (method, path, query, body) async {
          if (method == 'GET') return getGate.future;
          if (method == 'PUT') return {'ok': true, 'hash': 'new-hash'};
          if (method == 'DELETE') return {'ok': true};
          throw StateError('Unexpected $method $path');
        },
        downloadBytes: (_, _) async => (
          bytes: pngBytes,
          contentDisposition: null,
        ),
      );
      final store = ConnectionCustomIconStore(
        prepareImage: (raw) async => (contentType: 'image/png', bytes: raw),
      );
      addTearDown(store.dispose);

      // 1. Start manifest GET before upload completes.
      final refresh1 = store.refresh(server, force: true);
      final uploaded = await store.upload(server, 'aspire', pngBytes);
      expect(uploaded, isTrue);
      expect(store.bytesFor('host-race', 'aspire'), pngBytes);

      // Stale manifest (empty) finishes later -> must NOT wipe uploaded icon.
      getGate.complete({'icons': <String, dynamic>{}});
      await refresh1;
      expect(store.bytesFor('host-race', 'aspire'), pngBytes);
      expect(store.hasCustomIcon('host-race', 'aspire'), isTrue);

      // 2. Start manifest GET before remove completes.
      final getGate2 = Completer<Map<String, dynamic>>();
      final server2 = _RaceIconServer(
        connectionIdentity: 'host-race',
        request: (method, path, query, body) async {
          if (method == 'GET') return getGate2.future;
          if (method == 'DELETE') return {'ok': true};
          throw StateError('Unexpected $method $path');
        },
        downloadBytes: (_, _) async => (
          bytes: pngBytes,
          contentDisposition: null,
        ),
      );
      final refresh2 = store.refresh(server2, force: true);
      final removed = await store.remove(server2, 'aspire');
      expect(removed, isTrue);
      expect(store.hasCustomIcon('host-race', 'aspire'), isFalse);

      // Stale manifest (still listing aspire) finishes later -> must NOT restore.
      getGate2.complete({
        'icons': {
          'aspire': {'hash': 'new-hash'},
        },
      });
      await refresh2;
      expect(store.hasCustomIcon('host-race', 'aspire'), isFalse);
      expect(store.bytesFor('host-race', 'aspire'), isNull);
    },
  );

  test(
    'AppConnectionsSession tracks overview return state across filter transitions',
    () {
      final f = _ConnectionsFixture();
      addTearDown(f.http.server.close);
      final profile = f.http.server.profile('work');

      final fromAll = AppConnectionsSession(profile);
      addTearDown(fromAll.dispose);
      expect(fromAll.state.filter, AppConnectionsFilter.all);
      expect(fromAll.canGoBack, isFalse);
      expect(fromAll.goBack(), isFalse);

      // Entering a category from All enables Back to All, even across sibling tabs.
      fromAll.selectFilter(AppConnectionsFilter.providers);
      expect(fromAll.state.filter, AppConnectionsFilter.providers);
      expect(fromAll.canGoBack, isTrue);

      fromAll.selectFilter(AppConnectionsFilter.hostedApps);
      expect(fromAll.state.filter, AppConnectionsFilter.hostedApps);
      expect(fromAll.canGoBack, isTrue);

      expect(fromAll.goBack(), isTrue);
      expect(fromAll.state.filter, AppConnectionsFilter.all);
      expect(fromAll.canGoBack, isFalse);
      expect(fromAll.goBack(), isFalse);

      // Explicitly selecting All clears Back so the next Back leaves Connections.
      fromAll.selectFilter(AppConnectionsFilter.mcpServers);
      expect(fromAll.canGoBack, isTrue);
      fromAll.selectFilter(AppConnectionsFilter.all);
      expect(fromAll.canGoBack, isFalse);

      // Direct category entry leaves on Back immediately unless the user visits All first.
      final direct = AppConnectionsSession(
        profile,
        initialFilter: AppConnectionsFilter.providers,
      );
      expect(direct.canGoBack, isFalse);
      direct.selectFilter(AppConnectionsFilter.hostedApps);
      expect(direct.canGoBack, isFalse);
      direct.selectFilter(AppConnectionsFilter.all);
      expect(direct.canGoBack, isFalse);
      direct.selectFilter(AppConnectionsFilter.messaging);
      expect(direct.canGoBack, isTrue);
      expect(direct.goBack(), isTrue);
      expect(direct.state.filter, AppConnectionsFilter.all);
      expect(direct.canGoBack, isFalse);

      direct.dispose();
      expect(direct.canGoBack, isFalse);
      expect(direct.goBack(), isFalse);
    },
  );

  for (final (brightness, textScale) in const [
    (Brightness.dark, 1.0),
    (Brightness.light, 1.5),
  ]) {
    testWidgets(
      'Back from Connections inner category returns to All overview before parent '
      '(${brightness.name}, scale $textScale)',
      (tester) async {
        final f = _ConnectionsFixture();
        addTearDown(f.http.server.close);
        final profile = f.http.server.profile('work');

        tester.view.physicalSize = const Size(390, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        Future<void> pushConnections(
          BuildContext context, {
          AppConnectionsFilter initialFilter = AppConnectionsFilter.all,
        }) => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => AdminAppConnectionsPage(
              createSession: () =>
                  AppConnectionsSession(profile, initialFilter: initialFilter),
              createServiceKeysSession: () => ProviderInventorySession(
                profile,
                scope: ProviderInventoryScope.serviceKeys,
              ),
              createCredentialPoolSession: () => CredentialPoolSession(profile),
              onOpenProvider: (context, providerId) =>
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: Text('Detail $providerId')),
                        body: Center(child: Text('Provider detail $providerId')),
                      ),
                    ),
                  ),
            ),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                appBar: AppBar(title: const Text('Administration')),
                body: Column(
                  children: [
                    TextButton(
                      key: const ValueKey('open-connections-all'),
                      onPressed: () => unawaited(pushConnections(context)),
                      child: const Text('Open Connections'),
                    ),
                    TextButton(
                      key: const ValueKey('open-connections-providers'),
                      onPressed: () => unawaited(
                        pushConnections(
                          context,
                          initialFilter: AppConnectionsFilter.providers,
                        ),
                      ),
                      child: const Text('Open Providers Direct'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open Connections (All), scroll down to AI providers -> See all.
        await tester.tap(find.byKey(const ValueKey('open-connections-all')));
        await tester.pumpAndSettle();
        expect(find.text('Connections'), findsOneWidget);

        ScrollableState listScrollable() => tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('connections-section-action-providers')),
          180,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        final savedAllOffset = listScrollable().position.pixels;

        await tester.tap(
          find.byKey(const ValueKey('connections-section-action-providers')),
        );
        await tester.pumpAndSettle();

        // Entering Providers resets scroll to top so search and selected chip are visible.
        expect(listScrollable().position.pixels, 0);
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const ValueKey('connections-filter-providers')),
              )
              .selected,
          isTrue,
        );

        // 2. Open a nested provider detail route, then step Back three times:
        //    Detail -> Providers -> Connections (All) -> Administration.
        await tester.tap(find.text('ChatGPT / Codex').first);
        await tester.pumpAndSettle();
        expect(find.text('Provider detail openai-codex'), findsOneWidget);

        // Back #1: pops Detail -> stays in Connections Providers view.
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Connections'), findsOneWidget);
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const ValueKey('connections-filter-providers')),
              )
              .selected,
          isTrue,
        );

        // Back #2 (AppBar Back): returns to Connections All overview (NOT Administration).
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Connections'), findsOneWidget);
        expect(find.text('Open Connections'), findsNothing);
        if (savedAllOffset > 0) {
          expect(listScrollable().position.pixels, greaterThan(0));
        }

        // Scroll back to top to confirm All chip is selected.
        listScrollable().position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const ValueKey('connections-filter-all')),
              )
              .selected,
          isTrue,
        );

        // 3. System back from a category view (Apps) also returns to All first.
        await tester.ensureVisible(
          find.byKey(const ValueKey('connections-filter-hostedApps')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('connections-filter-hostedApps')),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const ValueKey('connections-filter-hostedApps')),
              )
              .selected,
          isTrue,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Connections'), findsOneWidget);
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const ValueKey('connections-filter-all')),
              )
              .selected,
          isTrue,
        );

        // 4. Back from Connections (All) pops back to Administration.
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Open Connections'), findsOneWidget);
        expect(find.text('Connections'), findsNothing);

        // 5. Direct category entry pops straight back to Administration on first Back.
        await tester.tap(
          find.byKey(const ValueKey('open-connections-providers')),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const ValueKey('connections-filter-providers')),
              )
              .selected,
          isTrue,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Open Connections'), findsOneWidget);
        expect(find.text('Connections'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'deduplicates provider aliases across incomplete/configured/available/search, gates shared-with-default removal, and confirms self-owned removal with held progress and retry',
    (tester) async {
      final f = _ConnectionsFixture();
      final baseSend = f.http.override!;
      final defaultPool = <String, List<Map<String, dynamic>>>{
        'anthropic': [
          {
            'index': 1,
            'id': 'def-anth-1',
            'label': 'ANTHROPIC_API_KEY',
            'source': 'env:ANTHROPIC_API_KEY',
            'auth_type': 'api_key',
            'token_preview': '',
          },
        ],
      };
      final workPool = <String, List<Map<String, dynamic>>>{
        'openai-api': [
          {
            'index': 1,
            'id': 'work-oai-1',
            'label': 'OPENAI_API_KEY',
            'source': 'env:OPENAI_API_KEY',
            'auth_type': 'api_key',
            'token_preview': '',
          },
          {
            'index': 2,
            'id': 'work-oai-2',
            'label': 'Backup OpenAI',
            'source': 'manual',
            'auth_type': 'api_key',
            'token_preview': '',
          },
        ],
        // OAuth-only empty-preview entry must NOT appear as Key needed.
        'xai': [
          {
            'index': 1,
            'id': 'work-xai-oauth',
            'label': 'xAI OAuth',
            'source': 'oauth',
            'auth_type': 'oauth',
            'has_refresh': true,
            'token_preview': '',
          },
        ],
      };
      final openedKeys = <String>[];
      final deleteRequests = <(String, String)>[];
      Completer<void>? heldDelete;
      var failNextDelete = false;

      f.http.override = (method, path, query, body) async {
        if (path == 'config' && method == 'GET') {
          return {
            'auth': {'inherit_default_logins': true},
          };
        }
        if (path == 'env' && method == 'GET') {
          return {
            'ANTHROPIC_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'anthropic',
              'provider_label': 'Anthropic',
              'is_password': true,
              'provider_primary': true,
            },
            'ANTHROPIC_TOKEN': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'anthropic',
              'provider_label': 'Anthropic',
              'is_password': true,
              'provider_primary': false,
            },
            'CLAUDE_CODE_OAUTH_TOKEN': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'anthropic',
              'provider_label': 'Anthropic',
              'is_password': true,
              'provider_primary': false,
            },
            'OPENAI_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'openai-api',
              'provider_label': 'OpenAI API',
              'is_password': true,
              'provider_primary': true,
            },
            'GEMINI_API_KEY': {
              'is_set': true,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'gemini',
              'provider_label': 'Google Gemini',
              'is_password': true,
              'provider_primary': true,
            },
            'GOOGLE_API_KEY': {
              'is_set': true,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'gemini',
              'provider_label': 'Google Gemini',
              'is_password': true,
              'provider_primary': false,
            },
            'KIMI_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'kimi-coding',
              'provider_label': 'Kimi',
              'is_password': true,
              'provider_primary': true,
            },
            'MOONSHOT_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'kimi-coding',
              'provider_label': 'Kimi',
              'is_password': true,
              'provider_primary': false,
            },
            'XAI_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'xai',
              'provider_label': 'xAI',
              'is_password': true,
              'provider_primary': true,
            },
          };
        }
        if (path == 'credentials/pool' && method == 'GET') {
          final targetProfile = query['profile'] ?? 'default';
          final merged = <String, List<Map<String, dynamic>>>{};
          if (targetProfile == 'default') {
            for (final entry in defaultPool.entries) {
              if (entry.value.isNotEmpty) merged[entry.key] = entry.value;
            }
          } else {
            for (final entry in workPool.entries) {
              if (entry.value.isNotEmpty) merged[entry.key] = entry.value;
            }
            for (final entry in defaultPool.entries) {
              if (!merged.containsKey(entry.key) && entry.value.isNotEmpty) {
                merged[entry.key] = entry.value;
              }
            }
          }
          return {
            'providers': [
              for (final entry in merged.entries)
                {'provider': entry.key, 'entries': entry.value},
            ],
          };
        }
        if (path.startsWith('credentials/pool/') && method == 'DELETE') {
          final targetProfile = query['profile'] ?? '';
          deleteRequests.add((targetProfile, path));
          if (heldDelete case final gate?) {
            await gate.future;
          }
          if (failNextDelete) {
            failNextDelete = false;
            throw const DashboardHttpException(
              409,
              'credentials/pool',
              responseDetail: 'Pool write temporarily unavailable',
            );
          }
          final parts = path.split('/');
          final provider = parts[2];
          final idx = int.parse(parts[3]);
          final targetMap = targetProfile == 'default' ? defaultPool : workPool;
          targetMap[provider]?.removeAt(idx - 1);
          return {'ok': true, 'provider': provider, 'count': 0};
        }
        return baseSend(method, path, query, body);
      };

      final profile = f.http.server.profile('client-work');
      addTearDown(f.http.server.close);

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(profile),
            createServiceKeysSession: () => ProviderInventorySession(
              profile,
              scope: ProviderInventoryScope.serviceKeys,
            ),
            createCredentialPoolSession: () => CredentialPoolSession(profile),
            onOpenServiceKey: (_, key) async => openedKeys.add(key),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. All 3 Anthropic aliases collapse to ONE card keyed on the primary env var.
      expect(
        find.byKey(const ValueKey('attention-api-key-ANTHROPIC_API_KEY')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('attention-api-key-ANTHROPIC_TOKEN')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('attention-api-key-CLAUDE_CODE_OAUTH_TOKEN')),
        findsNothing,
      );
      expect(find.text('Anthropic'), findsOneWidget);

      // Shared-with-default entry clearly labels ownership and offers confirmed removal from default.
      expect(find.text('Shared with default'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('attention-api-key-remove-ANTHROPIC_API_KEY')),
        findsOneWidget,
      );
      expect(
        find.byTooltip('Remove Anthropic from default'),
        findsOneWidget,
      );

      // OAuth-only empty-preview pool entry (xAI) must NOT surface as Key needed.
      expect(
        find.byKey(const ValueKey('attention-api-key-XAI_API_KEY')),
        findsNothing,
      );

      // Self-owned OpenAI API card shows Saved in client-work and offers remove.
      expect(
        find.byKey(const ValueKey('attention-api-key-OPENAI_API_KEY')),
        findsOneWidget,
      );
      expect(find.text('Saved in client-work'), findsOneWidget);
      final oaiRemove = find.byKey(
        const ValueKey('attention-api-key-remove-OPENAI_API_KEY'),
      );
      final removeSize = tester.getSize(oaiRemove);
      expect(removeSize.width, greaterThanOrEqualTo(48));
      expect(removeSize.height, greaterThanOrEqualTo(48));
      expect(
        find.byTooltip('Remove OpenAI API from client-work'),
        findsOneWidget,
      );

      // 2. Configured aliases (GEMINI_API_KEY + GOOGLE_API_KEY) and available
      // aliases (KIMI_API_KEY + MOONSHOT_API_KEY) each collapse to ONE entry.
      await tester.tap(
        find.byKey(const ValueKey('connections-filter-providers')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('service-key-GEMINI_API_KEY')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('service-key-GOOGLE_API_KEY')),
        findsNothing,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('service-key-KIMI_API_KEY')),
        120,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        find.byKey(const ValueKey('service-key-KIMI_API_KEY')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('service-key-MOONSHOT_API_KEY')),
        findsNothing,
      );

      // 3. Alias-specific search finds the canonical card without duplicates.
      await tester.drag(find.byType(ListView).first, const Offset(0, 600));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'MOONSHOT_API_KEY');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('service-key-KIMI_API_KEY')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('service-key-MOONSHOT_API_KEY')),
        findsNothing,
      );
      await tester.enterText(find.byType(TextField).first, 'ANTHROPIC_TOKEN');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('attention-api-key-ANTHROPIC_API_KEY')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();

      // 4. Tap remove on self-owned OpenAI API (2 entries): opens confirmation
      // stating the exact confirmed entry count (not key editor).
      await tester.tap(oaiRemove);
      await tester.pumpAndSettle();
      expect(openedKeys, isEmpty);
      expect(find.text('Remove OpenAI API?'), findsOneWidget);
      expect(
        find.textContaining(
          'Removes 2 incomplete OpenAI API entries from client-work.',
        ),
        findsOneWidget,
      );

      // 5. Hold DELETE and confirm: dialog stays open with static reduced-motion
      // progress ring, and repeat taps / Back are blocked.
      heldDelete = Completer<void>();
      failNextDelete = true;
      final confirmButton = find.byTooltip('Remove from client-work');
      await tester.tap(confirmButton);
      await tester.pump();
      // Let preflight GET complete so DELETE is held on highest index (2).
      await tester.pump(const Duration(milliseconds: 20));

      expect(find.text('Remove OpenAI API?'), findsOneWidget);
      final progress = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(progress.value, 0.75);
      await tester.tap(confirmButton, warnIfMissed: false);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Remove OpenAI API?'), findsOneWidget);
      expect(deleteRequests, hasLength(1));
      expect(deleteRequests.single, (
        'client-work',
        'credentials/pool/openai-api/2',
      ));

      // 6. Release with 409 failure: dialog stays open with inline error for retry.
      heldDelete.complete();
      heldDelete = null;
      await tester.pumpAndSettle();
      expect(find.text('Remove OpenAI API?'), findsOneWidget);
      expect(
        find.textContaining('Pool write temporarily unavailable'),
        findsOneWidget,
      );

      // 7. Retry succeeds: dialog closes, snackbar confirms, card disappears.
      await tester.tap(find.byTooltip('Remove from client-work'));
      await tester.pumpAndSettle();
      expect(find.text('Remove OpenAI API?'), findsNothing);
      expect(
        find.byKey(const ValueKey('attention-api-key-OPENAI_API_KEY')),
        findsNothing,
      );
      expect(find.text('OpenAI API removed from client-work.'), findsOneWidget);
      // Let the first snackbar finish before triggering the second removal snackbar.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 8. Remove shared Anthropic directly from client-work via explicit default confirmation.
      final anthRemove = find.byKey(
        const ValueKey('attention-api-key-remove-ANTHROPIC_API_KEY'),
      );
      expect(anthRemove, findsOneWidget);
      await tester.tap(anthRemove);
      await tester.pumpAndSettle();
      expect(find.text('Remove Anthropic from default?'), findsOneWidget);
      expect(
        find.textContaining('Any profiles that inherit from default'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Remove from default'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('attention-api-key-ANTHROPIC_API_KEY')),
        findsNothing,
      );
      expect(find.text('Anthropic removed from default.'), findsOneWidget);
      expect(deleteRequests.last, (
        'default',
        'credentials/pool/anthropic/1',
      ));
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'incomplete provider attention cards and confirmation dialog render cleanly at 320 dp / 200% text (${brightness.name})',
      (tester) async {
        final f = _ConnectionsFixture();
        final baseSend = f.http.override!;
        f.http.override = (method, path, query, body) async {
          if (path == 'config' && method == 'GET') {
            return {
              'auth': {'inherit_default_logins': true},
            };
          }
          if (path == 'env' && method == 'GET') {
            return {
              'ANTHROPIC_API_KEY': {
                'is_set': false,
                'channel_managed': false,
                'category': 'provider',
                'provider': 'anthropic',
                'provider_label': 'Anthropic',
                'is_password': true,
                'provider_primary': true,
              },
              'OPENAI_API_KEY': {
                'is_set': false,
                'channel_managed': false,
                'category': 'provider',
                'provider': 'openai-api',
                'provider_label': 'OpenAI API',
                'is_password': true,
                'provider_primary': true,
              },
            };
          }
          if (path == 'credentials/pool' && method == 'GET') {
            final isDefault = (query['profile'] ?? 'default') == 'default';
            return {
              'providers': [
                {
                  'provider': 'anthropic',
                  'entries': [
                    {
                      'index': 1,
                      'id': 'def-anth',
                      'label': 'ANTHROPIC_API_KEY',
                      'token_preview': '',
                    },
                  ],
                },
                if (!isDefault)
                  {
                    'provider': 'openai-api',
                    'entries': [
                      {
                        'index': 1,
                        'id': 'own-oai',
                        'label': 'OPENAI_API_KEY',
                        'token_preview': '',
                      },
                    ],
                  },
              ],
            };
          }
          return baseSend(method, path, query, body);
        };

        final profile = f.http.server.profile('client-work');
        addTearDown(f.http.server.close);
        await tester.binding.setSurfaceSize(const Size(320, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: AdminAppConnectionsPage(
              createSession: () => AppConnectionsSession(profile),
              createServiceKeysSession: () => ProviderInventorySession(
                profile,
                scope: ProviderInventoryScope.serviceKeys,
              ),
              createCredentialPoolSession: () => CredentialPoolSession(profile),
              onOpenServiceKey: (_, _) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Shared with default'), findsOneWidget);
        expect(
          find.byKey(
            const ValueKey('attention-api-key-remove-ANTHROPIC_API_KEY'),
          ),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.text('Saved in client-work'),
          120,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(find.text('Saved in client-work'), findsOneWidget);
        final oaiRemove = find.byKey(
          const ValueKey('attention-api-key-remove-OPENAI_API_KEY'),
        );
        expect(oaiRemove, findsOneWidget);
        await tester.ensureVisible(oaiRemove);
        await tester.pumpAndSettle();
        await tester.tap(oaiRemove);
        await tester.pumpAndSettle();
        expect(find.text('Remove OpenAI API?'), findsOneWidget);
        expect(find.byTooltip('Remove from client-work'), findsOneWidget);
        expect(find.byTooltip('Cancel'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'marks inherited OAuth and shared pool rows with 7/9 dashed borders and toggles visibility from the subheader without hiding hosted apps',
    (tester) async {
      final f = _ConnectionsFixture();
      final baseSend = f.http.override!;
      f.http.override = (method, path, query, body) async {
        if (path == 'config' && method == 'GET') {
          return {
            'auth': {'inherit_default_logins': true},
          };
        }
        if (path == 'providers/oauth' && method == 'GET') {
          final isDefault = (query['profile'] ?? 'default') == 'default';
          return {
            'providers': [
              {
                'id': 'openai-codex',
                'name': 'ChatGPT / Codex',
                'flow': 'device_code',
                'status': {
                  'logged_in': true,
                  'source_label': 'Codex',
                  'inherited': !isDefault,
                },
              },
              {
                'id': 'claude-code',
                'name': 'Claude Code',
                'flow': 'external',
                'status': {
                  'logged_in': true,
                  'source_label': 'Managed via CLI',
                  'inherited': false,
                },
              },
            ],
          };
        }
        if (path == 'env' && method == 'GET') {
          return {
            'ANTHROPIC_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'anthropic',
              'provider_label': 'Anthropic',
              'is_password': true,
              'provider_primary': true,
            },
            'OPENAI_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'openai-api',
              'provider_label': 'OpenAI API',
              'is_password': true,
              'provider_primary': true,
            },
          };
        }
        if (path == 'credentials/pool' && method == 'GET') {
          final isDefault = (query['profile'] ?? 'default') == 'default';
          return {
            'providers': [
              {
                'provider': 'anthropic',
                'entries': [
                  {
                    'index': 1,
                    'id': 'def-anth-1',
                    'label': 'ANTHROPIC_API_KEY',
                    'token_preview': '',
                  },
                ],
              },
              if (!isDefault)
                {
                  'provider': 'openai-api',
                  'entries': [
                    {
                      'index': 1,
                      'id': 'own-oai-1',
                      'label': 'OPENAI_API_KEY',
                      'token_preview': '',
                    },
                  ],
                },
            ],
          };
        }
        return baseSend(method, path, query, body);
      };

      final profile = f.http.server.profile('client-work');
      addTearDown(f.http.server.close);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(profile),
            createServiceKeysSession: () => ProviderInventorySession(
              profile,
              scope: ProviderInventoryScope.serviceKeys,
            ),
            createCredentialPoolSession: () => CredentialPoolSession(profile),
            onOpenServiceKey: (_, _) async {},
            onOpenProvider: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Subheader toggle appears in the AppBar with exact inherited count (2: Codex + Anthropic).
      final toggle = find.byKey(
        const ValueKey('connections-hide-inherited-toggle'),
      );
      expect(toggle, findsOneWidget);
      expect(
        find.descendant(of: find.byType(AppBar), matching: toggle),
        findsOneWidget,
      );
      expect(find.text('Hide inherited (2)'), findsOneWidget);

      // Inherited cards show origin labels and dashed foreground painters; local cards do not.
      expect(find.text('Shared with default'), findsOneWidget);
      final codexCard = find.byKey(
        const ValueKey('connection-provider:openai-codex'),
      );
      final claudeCard = find.byKey(
        const ValueKey('connection-provider:claude-code'),
      );
      final anthCard = find.byKey(
        const ValueKey('attention-api-key-ANTHROPIC_API_KEY'),
      );
      final oaiCard = find.byKey(
        const ValueKey('attention-api-key-OPENAI_API_KEY'),
      );
      final dashedFrame = find.byKey(const ValueKey('inherited-dashed-frame'));
      expect(anthCard, findsOneWidget);
      expect(oaiCard, findsOneWidget);
      expect(
        find.ancestor(of: anthCard, matching: dashedFrame),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: oaiCard, matching: dashedFrame),
        findsNothing,
      );
      await tester.scrollUntilVisible(
        codexCard,
        140,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Inherited from default'), findsOneWidget);
      expect(codexCard, findsOneWidget);
      expect(
        find.ancestor(of: codexCard, matching: dashedFrame),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        claudeCard,
        140,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(claudeCard, findsOneWidget);
      expect(
        find.ancestor(of: claudeCard, matching: dashedFrame),
        findsNothing,
      );

      // 2. Toggle Hide inherited: hides Codex & Anthropic, keeps Claude Code, OpenAI API & Gmail,
      // and shows the quiet hidden banner with Show recovery.
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('client-work only'), findsOneWidget);
      expect(codexCard, findsNothing);
      expect(anthCard, findsNothing);
      await tester.scrollUntilVisible(
        claudeCard,
        140,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(claudeCard, findsOneWidget);
      await tester.drag(find.byType(ListView).first, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(oaiCard, findsOneWidget);

      final showBtn = find.byKey(
        const ValueKey('connections-show-inherited-button'),
      );
      await tester.scrollUntilVisible(
        showBtn,
        140,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('2 inherited connections hidden'), findsOneWidget);

      // 3. Tapping Show restores inherited rows cleanly.
      await tester.ensureVisible(showBtn);
      await tester.pumpAndSettle();
      await tester.tap(showBtn);
      await tester.pumpAndSettle();
      expect(find.text('Hide inherited (2)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('connections-hidden-inherited-banner')),
        findsNothing,
      );

      // 4. On default profile, the inherited toggle is omitted completely.
      final defaultProfile = f.http.server.profile('default');
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            key: const ValueKey('default-no-inherited-toggle'),
            createSession: () => AppConnectionsSession(defaultProfile),
            createServiceKeysSession: () => ProviderInventorySession(
              defaultProfile,
              scope: ProviderInventoryScope.serviceKeys,
            ),
            createCredentialPoolSession: () =>
                CredentialPoolSession(defaultProfile),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(toggle, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'non-default profile ignores borrowed healthy default env:* pool stubs while keeping orphaned default stubs in Needs attention',
    (tester) async {
      final f = _ConnectionsFixture();
      final baseSend = f.http.override!;
      f.http.override = (method, path, query, body) async {
        final isDefault = (query['profile'] ?? 'default') == 'default';
        if (path == 'env' && method == 'GET') {
          return {
            'OPENAI_API_KEY': {
              'is_set': isDefault,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'openai-api',
              'provider_label': 'OpenAI API',
              'is_password': true,
              'provider_primary': true,
              if (isDefault) 'redacted': 'sk-p...vhMA',
            },
            'ANTHROPIC_API_KEY': {
              'is_set': false,
              'channel_managed': false,
              'category': 'provider',
              'provider': 'anthropic',
              'provider_label': 'Anthropic',
              'is_password': true,
              'provider_primary': true,
            },
          };
        }
        if (path == 'config' && method == 'GET') {
          return {
            'auth': {'inherit_default_logins': true},
          };
        }
        if (path == 'credentials/pool' && method == 'GET') {
          return {
            'providers': [
              {
                'provider': 'openai-api',
                'entries': [
                  {
                    'index': 1,
                    'id': 'def-oai-env',
                    'label': 'OPENAI_API_KEY',
                    'source': 'env:OPENAI_API_KEY',
                    'auth_type': 'api_key',
                    // Hydrated on default; un-hydratable empty stub on client-work.
                    'token_preview': isDefault ? 'sk-p...vhMA' : '',
                  },
                ],
              },
              {
                'provider': 'anthropic',
                'entries': [
                  {
                    'index': 1,
                    'id': 'def-anth-env',
                    'label': 'ANTHROPIC_API_KEY',
                    'source': 'env:ANTHROPIC_API_KEY',
                    'auth_type': 'api_key',
                    // Genuinely empty on BOTH default and client-work.
                    'token_preview': '',
                  },
                ],
              },
            ],
          };
        }
        if (path == 'providers/oauth' && method == 'GET') {
          return {'providers': const <Map<String, dynamic>>[]};
        }
        return baseSend(method, path, query, body);
      };

      final profile = f.http.server.profile('client-work');
      addTearDown(f.http.server.close);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminAppConnectionsPage(
            createSession: () => AppConnectionsSession(profile),
            createServiceKeysSession: () => ProviderInventorySession(
              profile,
              scope: ProviderInventoryScope.serviceKeys,
            ),
            createCredentialPoolSession: () => CredentialPoolSession(profile),
            onOpenServiceKey: (_, _) async {},
            onOpenProvider: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // OpenAI API is valid in default's .env and must NOT show in Needs attention on client-work.
      expect(
        find.byKey(const ValueKey('attention-api-key-OPENAI_API_KEY')),
        findsNothing,
      );
      // Genuinely orphaned Anthropic entry in default STILL appears with Shared with default.
      expect(
        find.byKey(const ValueKey('attention-api-key-ANTHROPIC_API_KEY')),
        findsOneWidget,
      );
      expect(find.text('Shared with default'), findsOneWidget);
      // Inherited count reflects only Anthropic (1), not OpenAI API.
      expect(find.text('Hide inherited (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _RaceIconServer implements ConnectionIconServer {
  _RaceIconServer({
    required this.connectionIdentity,
    required this.request,
    this.downloadBytes,
  });

  @override
  final String connectionIdentity;
  @override
  final ConnectionIconJsonRequest request;
  @override
  final ConnectionIconBytesDownload? downloadBytes;
}
