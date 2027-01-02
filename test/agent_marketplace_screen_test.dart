import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/screens/bots/agent_marketplace_screen.dart';
import 'package:wing/core/screens/bots/bots_content.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/agent_marketplace_session.dart';
import 'package:wing/core/services/bots_repository.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/connection_manager.dart'
    show DashboardHttpException;
import 'package:wing/core/services/group_observations.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/compact_switch.dart';
import 'package:wing/core/widgets/studio_form_actions.dart';

import 'support/bots_fixture.dart';

const _shaA = '0123456789abcdef0123456789abcdef01234567';
const _shaB = 'fedcba9876543210fedcba9876543210fedcba98';

AdministrationRepository _repo(
  Future<Map<String, dynamic>> Function(
    String method,
    String path,
    Map<String, String> query,
    Map<String, dynamic>? body,
  )
  onRequest,
) => AdministrationRepository(
  connectionId: 'conn-1',
  connectionIdentity: 'https://hermes.example',
  connectionLabel: 'Home Hermes',
  request: onRequest,
  settingsWrite: (_, _, _, _) async => const {'ok': true},
  ownedMutation: (_, _, _, _, _, _) async => const {},
  gateway: (name) => ProfileGateway(
    scope: WorkspaceScope(
      connectionId: 'conn-1',
      connectionIdentity: 'https://hermes.example',
      profileName: name,
    ),
    get: (_, _) async => const {},
    discover: () async => throw UnimplementedError(),
    rpc: (_, _) async => const {},
  ),
);

Widget _host(
  Widget child, {
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) => MaterialApp(
  theme: wingTheme(brightness),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: inner!,
  ),
  home: child,
);

Map<String, dynamic> _catalogPayload({
  List<Map<String, dynamic>> installed = const [],
}) => {
  'entries': [
    {
      'name': 'pr-reviewer',
      'title': 'PR Reviewer',
      'description': 'Reviews pull requests and highlights bugs.',
      'tier': 'official',
      'category': 'engineering',
      'maintainer': 'Nous Research',
      'version': '1.2.0',
      'sha': _shaA,
      'featured': 1,
      'skills': [
        {'name': 'diff-audit', 'description': 'Audits diffs.'},
      ],
      'plugins': [
        {'name': 'gh-helper', 'title': 'GitHub Helper', 'required': true},
      ],
      'routines': [
        {'name': 'pr-digest', 'schedule': '0 9 * * 1-5'},
      ],
      'starters': [
        {'label': 'Audit PR', 'prompt': 'Audit open PRs.'},
      ],
    },
    {
      'name': 'home-chef',
      'title': 'Home Chef',
      'description': 'Plans weekly meals.',
      'tier': 'community',
      'category': 'lifestyle',
      'maintainer': 'Community',
      'version': '1.0.0',
    },
  ],
  'installed': installed,
  'model_key': {'name': 'ANTHROPIC_API_KEY'},
};

void main() {
  testWidgets('browses, filters updates accurately, and surfaces recalled/delisted copies under Installed', (tester) async {
    final repo = _repo((method, path, query, body) async {
      return _catalogPayload(
        installed: [
          {'id': 'pr-reviewer', 'name': 'pr-reviewer', 'version': '1.1.0'},
          {
            'id': 'retired-agent',
            'name': 'old-bot',
            'display_name': 'Old Bot',
            'version': '0.5.0',
            'recalled': 'Removed due to security advisory.',
          },
        ],
      );
    });

    await tester.pumpWidget(
      _host(
        AgentMarketplaceScreen(
          createSession: () => AgentMarketplaceSession(repo),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('catalog-entry-pr-reviewer')), findsOneWidget);
    expect(find.byKey(const ValueKey('catalog-entry-home-chef')), findsOneWidget);

    // Installed filter is built from installed receipts so delisted/recalled copies appear.
    await tester.tap(find.byKey(const ValueKey('catalog-filter-installed')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('catalog-installed-copy-pr-reviewer')), findsOneWidget);
    expect(find.byKey(const ValueKey('catalog-installed-copy-old-bot')), findsOneWidget);
    expect(find.textContaining('security advisory'), findsOneWidget);

    // Updates filter surfaces pr-reviewer (1.1.0 < 1.2.0).
    await tester.tap(find.byKey(const ValueKey('catalog-filter-updates')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('catalog-entry-pr-reviewer')), findsOneWidget);
    expect(find.byKey(const ValueKey('catalog-entry-home-chef')), findsNothing);
  });

  testWidgets('shows unsupported notice when Hermes returns 404', (tester) async {
    final repo = _repo((method, path, query, body) async {
      throw DashboardHttpException(404, 'Not Found');
    });

    await tester.pumpWidget(
      _host(
        AgentMarketplaceScreen(
          createSession: () => AgentMarketplaceSession(repo),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('catalog-unsupported-card')), findsOneWidget);
    expect(find.textContaining('v1.1.3'), findsOneWidget);
  });

  testWidgets('detail sheet shows MCP disclosure, locks busy sheet against drag/Back, and setup runs prepare->manage->verify + approve + starter draft', (tester) async {
    final installCompleter = Completer<Map<String, dynamic>>();
    final setupCalls = <Map<String, dynamic>>[];
    final openedDrafts = <(String, String, String?)>[];
    var installed = <Map<String, dynamic>>[];
    var pluginStatus = 'missing';
    String? pluginAction = 'review_install';
    var managedCount = 0;

    final repo = _repo((method, path, query, body) async {
      if (method == 'GET' && path == 'profiles/catalog') {
        return _catalogPayload(installed: installed);
      }
      if (method == 'GET' && path == 'profiles/catalog/setup') {
        return {
          'id': query['id'] ?? 'pr-reviewer',
          if (query['name'] != null) 'name': query['name'],
          'version': '1.2.0',
          'requirements': [
            {
              'kind': 'mcp',
              'name': 'github-mcp',
              'title': 'GitHub MCP',
              'description': 'Reads pull requests.',
              'required': true,
              'status': 'needs_setup',
              'command': 'npx',
              'args': ['-y', '@modelcontextprotocol/server-github'],
              'enabled': true,
              'missing_env': ['GITHUB_TOKEN'],
            },
          ],
          'plugins': [
            {
              'profile': query['name'] ?? '',
              'name': 'gh-helper',
              'title': 'GitHub Helper',
              'ref': _shaA,
              if (pluginStatus != 'missing') 'installed_ref': _shaA,
              'required': true,
              'status': pluginStatus,
              'action': ?pluginAction,
              'catalog_ref': _shaA,
              'identifier': 'gh-helper',
              'installed': pluginStatus != 'missing',
              'enabled': pluginStatus == 'ready',
              'ready': pluginStatus == 'ready',
              'pending_capabilities': pluginStatus == 'needs_consent'
                  ? ['network']
                  : const [],
              'pending_capability_descriptions': {
                'network': 'Access GitHub API',
              },
            },
          ],
        };
      }
      if (method == 'POST' && path == 'profiles/catalog') {
        return installCompleter.future;
      }
      if (method == 'POST' && path == 'profiles/catalog/setup') {
        setupCalls.add(Map.of(body!));
        if (body['phase'] == 'verify') {
          pluginStatus = 'needs_consent';
          pluginAction = 'review_capabilities';
        } else if (body['phase'] == 'approve') {
          pluginStatus = 'ready';
          pluginAction = null;
        }
        return {
          'plugin': {
            'profile': body['name'],
            'name': 'gh-helper',
            'title': 'GitHub Helper',
            'ref': _shaA,
            if (pluginStatus != 'missing') 'installed_ref': _shaA,
            'required': true,
            'status': pluginStatus,
            'action': ?pluginAction,
            'catalog_ref': _shaA,
            'identifier': 'gh-helper',
            'installed': pluginStatus != 'missing',
            'enabled': pluginStatus == 'ready',
            'ready': pluginStatus == 'ready',
            'pending_capabilities': pluginStatus == 'needs_consent'
                ? ['network']
                : const [],
          },
        };
      }
      return const {};
    });

    await tester.pumpWidget(
      _host(
        AgentMarketplaceScreen(
          createSession: () => AgentMarketplaceSession(repo),
          onManagePlugin: (profileName, plugin) async {
            managedCount++;
            return 'done';
          },
          onOpenBotChat: (connId, profile, {initialPrompt}) async {
            openedDrafts.add((connId, profile, initialPrompt));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('catalog-inspect-pr-reviewer')));
    await tester.pumpAndSettle();

    // Pre-install MCP disclosure rendered.
    expect(find.textContaining('Runs: npx -y @modelcontextprotocol/server-github'), findsOneWidget);
    expect(find.text('Enabled on install'), findsOneWidget);

    // Model key switch defaults OFF.
    final switchWidget = tester.widget<CompactSwitch>(
      find.byKey(const ValueKey('catalog-install-use-model-key')),
    );
    expect(switchWidget.value, isFalse);

    // Start install and verify held busy sheet cannot be dismissed by drag or Back.
    await tester.tap(find.byKey(const ValueKey('catalog-install-confirm')));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.drag(
      find.byType(StudioFormHeader),
      const Offset(0, 350),
      warnIfMissed: false,
    );
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byKey(const ValueKey('catalog-install-confirm')), findsOneWidget);

    // Complete install; setup sheet opens automatically.
    installed = [
      {'id': 'pr-reviewer', 'name': 'pr-reviewer', 'version': '1.2.0'},
    ];
    installCompleter.complete({'name': 'pr-reviewer', 'warnings': const []});
    await tester.pumpAndSettle();

    // Prepare -> manage -> verify flow for missing installed plugin (no expected_token).
    await tester.tap(find.byKey(const ValueKey('catalog-plugin-install-gh-helper')));
    await tester.pumpAndSettle();
    expect(managedCount, 1);
    expect(setupCalls.map((c) => c['phase']), ['prepare', 'verify']);
    expect(setupCalls.every((c) => !c.containsKey('expected_token')), isTrue);

    // Now approval button is enabled and approves with real installed_ref.
    await tester.tap(find.byKey(const ValueKey('catalog-plugin-approve-gh-helper')));
    await tester.pumpAndSettle();
    expect(setupCalls.last['phase'], 'approve');
    expect(setupCalls.last['installed_ref'], _shaA);
    expect(setupCalls.last.containsKey('expected_token'), isFalse);

    // Starter prompt forwards initialPrompt and exact connectionIdentity.
    await tester.tap(find.byKey(const ValueKey('catalog-starter-Audit PR')));
    await tester.pumpAndSettle();
    expect(openedDrafts, [
      ('https://hermes.example', 'pr-reviewer', 'Audit open PRs.'),
    ]);
  });

  testWidgets('update review sheet isolates candidate plugin token, shows diffs, and resets consent on 409 plan replacement', (tester) async {
    var planVersion = '1.3.0';
    var planToken = 'token-v1';
    var planSourceNew = 'https://github.com/org-b/agent';
    var failFirstApplyWith409 = true;
    final pluginSetupBodies = <Map<String, dynamic>>[];

    final repo = _repo((method, path, query, body) async {
      if (method == 'GET' && path == 'profiles/catalog') {
        return _catalogPayload(
          installed: [
            {'id': 'pr-reviewer', 'name': 'pr-reviewer', 'version': '1.1.0'},
          ],
        );
      }
      if (method == 'GET' && path == 'profiles/catalog/setup') {
        return {
          'id': 'pr-reviewer',
          'name': 'pr-reviewer',
          'version': '1.1.0',
          'plugins': const [],
          'requirements': const [],
          'update': {
            'installed_version': '1.1.0',
            'version': planVersion,
            'token': planToken,
            'can_apply': true,
            'changes': ['Updated review checklist'],
            'retired': ['old-skill.md'],
            'removed_dependencies': ['legacy-plugin'],
            'required_env': ['NEW_TOKEN'],
            'source_change': {
              'old': 'https://github.com/org-a/agent',
              'new': planSourceNew,
            },
            'routines': [
              {
                'id': 'pr-digest',
                'name': 'PR Digest',
                'active': true,
                'pauses': true,
                'can_keep': true,
                'before': {'schedule': '0 9 * * 1-5'},
                'after': {'schedule': '0 8 * * 1-5'},
                'files': ['routines/pr-digest.md'],
              },
            ],
            'plugins': [
              {
                'profile': 'pr-reviewer',
                'name': 'cand-plug',
                'title': 'Candidate Plugin',
                'ref': _shaB,
                'installed_ref': _shaB,
                'required': true,
                'status': 'needs_consent',
                'action': 'review_capabilities',
                'catalog_ref': _shaB,
                'identifier': 'cand-plug',
                'installed': true,
                'enabled': false,
                'ready': false,
                'pending_capabilities': ['fs'],
              },
            ],
          },
        };
      }
      if (method == 'POST' && path == 'profiles/catalog/setup') {
        pluginSetupBodies.add(Map.of(body!));
        return {
          'plugin': {
            'profile': 'pr-reviewer',
            'name': 'cand-plug',
            'title': 'Candidate Plugin',
            'ref': _shaB,
            'installed_ref': _shaB,
            'required': true,
            'status': 'ready',
            'catalog_ref': _shaB,
            'identifier': 'cand-plug',
            'installed': true,
            'enabled': true,
            'ready': true,
          },
        };
      }
      if (method == 'POST' && path == 'profiles/catalog/update') {
        if (failFirstApplyWith409) {
          failFirstApplyWith409 = false;
          planVersion = '1.4.0';
          planToken = 'token-v2';
          planSourceNew = 'https://github.com/org-c/agent';
          throw DashboardHttpException(409, 'Conflict');
        }
        return {'name': 'pr-reviewer', 'version': planVersion, 'warnings': const []};
      }
      return const {};
    });

    await tester.pumpWidget(
      _host(
        AgentMarketplaceScreen(
          createSession: () => AgentMarketplaceSession(repo),
          initialCatalogId: 'pr-reviewer',
          initialSetupProfile: 'pr-reviewer',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('catalog-open-update-review')));
    await tester.pumpAndSettle();

    // Material details & routine diffs visible.
    expect(find.textContaining('old-skill.md'), findsOneWidget);
    expect(find.textContaining('legacy-plugin'), findsOneWidget);
    expect(find.textContaining('NEW_TOKEN'), findsOneWidget);
    expect(find.textContaining('schedule: 0 9 * * 1-5 → 0 8 * * 1-5'), findsOneWidget);

    // Approving candidate plugin sends candidate plan token.
    await tester.tap(
      find.byKey(const ValueKey('catalog-candidate-plugin-approve-cand-plug')),
    );
    await tester.pumpAndSettle();
    expect(pluginSetupBodies.single['expected_token'], 'token-v1');

    // Toggle Keep running and Accept source, then trigger 409 plan replacement.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('catalog-accept-source')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.byKey(const ValueKey('catalog-keep-routine-pr-digest')));
    await tester.tap(find.byKey(const ValueKey('catalog-accept-source')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('catalog-update-apply')));
    await tester.pumpAndSettle();

    // New token-v2 plan replaced token-v1: BOTH switches MUST have been cleared!
    expect(find.textContaining('org-c/agent'), findsOneWidget);
    expect(
      tester
          .widget<CompactSwitch>(
            find.byKey(const ValueKey('catalog-accept-source')),
          )
          .value,
      isFalse,
    );
    expect(
      tester
          .widget<CompactSwitch>(
            find.byKey(const ValueKey('catalog-keep-routine-pr-digest')),
          )
          .value,
      isFalse,
    );
  });

  testWidgets(
    'BotsContent isolates Marketplace badges and actions by connectionIdentity when duplicate profile names exist across servers',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      AdministrationRepository makeServer(String id, String label) =>
          AdministrationRepository(
            connectionId: id,
            connectionIdentity: 'https://$id.example',
            connectionLabel: label,
            request: (method, path, query, body) async {
              if (path == 'profiles/catalog') {
                return _catalogPayload(
                  installed: id == 'server-a'
                      ? [
                          {
                            'id': 'pr-reviewer',
                            'name': 'reviewer',
                            'version': '1.1.0',
                          },
                        ]
                      : const [],
                );
              }
              return const {};
            },
            settingsWrite: (_, _, _, _) async => const {'ok': true},
            ownedMutation: (_, _, _, _, _, _) async => const {},
            gateway: (name) => ProfileGateway(
              scope: WorkspaceScope(
                connectionId: id,
                connectionIdentity: 'https://$id.example',
                profileName: name,
              ),
              get: (_, _) async => const {},
              discover: () async => throw UnimplementedError(),
              rpc: (_, _) async => const {},
            ),
          );

      BotsRepository makeBotsRepo(AdministrationRepository server) {
        final scope = WorkspaceScope(
          connectionId: server.connectionId,
          connectionIdentity: server.connectionIdentity,
          profileName: 'default',
        );
        return BotsRepository(
          scope: scope,
          instance: server.connectionLabel,
          server: server,
          groupObservations: GroupObservations(scope),
          read: (profile, method, params) async => switch (method) {
            'profiles.list' => {
              'profiles': [
                BotsFixture.profile(
                  'reviewer',
                  'Reviewer ${server.connectionLabel}',
                ),
              ],
              'bot_mode_protocol': true,
              'install_id': 'install-${server.connectionId}',
            },
            'sessions.list' => {'sessions': const []},
            'session.active_list' => {'sessions': const []},
            'groups.capabilities' => {'driver': false},
            'groups.list' => {'rooms': const []},
            _ => const {},
          },
          command: (_, _, _, _, _) async => const {},
        );
      }

      final serverA = makeServer('server-a', 'Server A');
      final serverB = makeServer('server-b', 'Server B');
      final botsSession = BotsSession(
        (_) async => [makeBotsRepo(serverA), makeBotsRepo(serverB)],
      );
      addTearDown(botsSession.dispose);
      await botsSession.refresh();

      var view = const BotsViewState(filter: BotsRosterFilter.local);
      final adminOpened = <String>[];
      final routinesOpened = <String>[];
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) => BotsContent(
              session: botsSession,
              activeServerIdentity: serverA.connectionIdentity,
              instanceHeader: const Text('Server A'),
              viewState: view,
              onViewChanged: (next) => setState(() => view = next),
              onOpenMenu: () {},
              onOpenChat: (_) async {},
              onOpenGroupMemberChat: (_, _) async {},
              onOpenGroup: (_) async {},
              onOpenAdministration: adminOpened.add,
              onOpenRoutines: routinesOpened.add,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final cardA = find.byKey(
        const ValueKey('bot-https://server-a.example/reviewer'),
      );
      final cardB = find.byKey(
        const ValueKey('bot-https://server-b.example/reviewer'),
      );
      expect(cardA, findsOneWidget);
      expect(cardB, findsOneWidget);

      // Server A's reviewer has the catalog Update badge & setup button; Server B's MUST NOT.
      expect(
        find.descendant(
          of: cardA,
          matching: find.byKey(const ValueKey('bot-catalog-setup-reviewer')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cardB,
          matching: find.byKey(const ValueKey('bot-catalog-setup-reviewer')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: cardA, matching: find.text('Update')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cardB, matching: find.text('Update')),
        findsNothing,
      );

      // Selecting Server B's reviewer in wide inspector MUST NOT invoke Server A's
      // workspace administration or routines callbacks.
      await tester.tap(cardB);
      await tester.pumpAndSettle();
      final inspectorAdmin = find.byKey(
        const ValueKey('bots-inspector-admin'),
      );
      if (inspectorAdmin.evaluate().isNotEmpty) {
        await tester.tap(inspectorAdmin);
        await tester.pump();
        expect(adminOpened, isEmpty);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'production plugin management back-out verifies as declined and MCP secrets are redacted',
    (tester) async {
      final setupPosts = <Map<String, dynamic>>[];
      final repo = AdministrationRepository(
        connectionId: 'conn-prod-plugin',
        connectionIdentity: 'https://hermes.example',
        connectionLabel: 'Prod',
        request: (method, path, query, body) async {
          if (path == 'profiles/catalog') {
            return _catalogPayload(
              installed: [
                {'id': 'pr-reviewer', 'name': 'reviewer-1', 'version': '1.2.0'},
              ],
            );
          }
          if (method == 'GET' && path == 'profiles/catalog/setup') {
            return {
              'id': 'pr-reviewer',
              'name': query['name'],
              'version': '1.2.0',
              'plugins': [
                {
                  'name': 'gh-helper',
                  'title': 'GitHub Helper',
                  'required': true,
                  'ref': _shaA,
                  'status': 'missing',
                  'action': 'review_install',
                  'installed': false,
                  'enabled': false,
                },
              ],
              'requirements': [
                {
                  'kind': 'mcp',
                  'name': 'github-mcp',
                  'title': 'GitHub MCP',
                  'required': true,
                  'configured': false,
                  'env': {
                    'GH_TOKEN': 'ghp_super_secret_token_123',
                    'ORG_NAME': r'${GITHUB_ORG}',
                  },
                  'headers': {
                    'Authorization': 'Bearer sk-live-secret-999',
                  },
                },
              ],
            };
          }
          if (method == 'POST' && path == 'profiles/catalog/setup') {
            setupPosts.add(Map.of(body!));
            return {
              'plugin': {
                'name': 'gh-helper',
                'title': 'GitHub Helper',
                'required': true,
                'ref': _shaA,
                'status': 'missing',
                'installed': false,
                'enabled': false,
              },
            };
          }
          return const {};
        },
        settingsWrite: (_, _, _, _) async => const {'ok': true},
        ownedMutation: (_, _, _, _, _, _) async => const {},
        gateway: (name) => ProfileGateway(
          scope: WorkspaceScope(
            connectionId: 'conn-prod-plugin',
            connectionIdentity: 'https://hermes.example',
            profileName: name,
          ),
          get: (_, _) async => const {},
          discover: () async => throw UnimplementedError(),
          rpc: (method, params) async => switch (method) {
            'plugins.manage' => {'plugins': const [], 'catalog': const []},
            _ => const {},
          },
        ),
      );

      await tester.pumpWidget(
        _host(
          AgentMarketplaceScreen(
            createSession: () => AgentMarketplaceSession(repo),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open detail sheet first: literal secret values are redacted while ${GITHUB_ORG} stays visible.
      await tester.tap(find.byKey(const ValueKey('catalog-inspect-pr-reviewer')));
      await tester.pumpAndSettle();
      expect(find.textContaining('ghp_super_secret_token_123'), findsNothing);
      expect(find.textContaining('sk-live-secret-999'), findsNothing);
      expect(find.textContaining(r'ORG_NAME=${GITHUB_ORG}'), findsOneWidget);
      expect(find.textContaining('Authorization: Bearer ••••'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('catalog-install-cancel')));
      await tester.pumpAndSettle();

      // Open installed setup sheet and tap real Manage -> AdminPluginsPage -> Back without installing.
      await tester.tap(find.byKey(const ValueKey('catalog-setup-pr-reviewer')));
      await tester.pumpAndSettle();
      final installPluginBtn = find.byKey(
        const ValueKey('catalog-plugin-install-gh-helper'),
      );
      await tester.ensureVisible(installPluginBtn);
      await tester.tap(installPluginBtn);
      await tester.pumpAndSettle();
      expect(find.text('Agent plugins'), findsOneWidget);

      Navigator.of(tester.element(find.text('Agent plugins'))).pop();
      await tester.pumpAndSettle();

      expect(setupPosts.length, greaterThanOrEqualTo(2));
      expect(setupPosts.first['phase'], 'prepare');
      expect(setupPosts.last['phase'], 'verify');
      expect(setupPosts.last['outcome'], 'declined');
    },
  );

  for (final brightness in Brightness.values) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets(
        'browser and detail sheet render without overflow in ${brightness.name} at ${textScale}x on 320dp',
        (tester) async {
          tester.view.physicalSize = const Size(320, 720);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final repo = _repo((method, path, query, body) async {
            if (path == 'profiles/catalog/setup') {
              return {
                'id': 'pr-reviewer',
                'version': '1.2.0',
                'requirements': const [],
                'plugins': const [],
              };
            }
            return _catalogPayload(
              installed: [
                {'id': 'pr-reviewer', 'name': 'pr-reviewer', 'version': '1.1.0'},
              ],
            );
          });

          await tester.pumpWidget(
            _host(
              AgentMarketplaceScreen(
                createSession: () => AgentMarketplaceSession(repo),
              ),
              brightness: brightness,
              textScale: textScale,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final inspectButton = find.byKey(
            const ValueKey('catalog-inspect-pr-reviewer'),
          );
          await tester.scrollUntilVisible(
            inspectButton,
            200,
            scrollable: find
                .byWidgetPredicate(
                  (w) =>
                      w is Scrollable && w.axisDirection == AxisDirection.down,
                )
                .first,
          );
          await tester.pumpAndSettle();
          await tester.tap(inspectButton);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('catalog-install-confirm')),
            findsOneWidget,
          );
        },
      );
    }
  }
}
