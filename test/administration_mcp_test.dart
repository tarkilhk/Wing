import 'package:wing/core/widgets/studio_action_label.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'support/form_family_capture.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';
import 'dart:async';
import 'package:wing/core/services/profile_connectors_session.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/screens/administration/admin_connectors_page.dart';
import 'package:wing/core/screens/administration/admin_mcp_tool_access_page.dart';
import 'package:wing/core/screens/administration/connection_brand_mark.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/services/mcp_error.dart';
import 'package:wing/core/screens/administration/admin_connector_routes.dart';
import 'package:wing/core/services/oauth_loopback.dart';
import 'package:wing/core/services/ws_client.dart';
import 'support/administration_fixture.dart';

AdministrationFixture fixtureWith(
  Map<String, dynamic> result, {
  bool pluginOwned = false,
}) {
  final fixture = AdministrationFixture('Claw');
  fixture.override = (method, path, query, body) async {
    if (path == 'mcp/servers') {
      return {
        'servers': [
          {
            'name': 'aspire',
            'url': 'https://example.test/mcp',
            'auth': 'oauth',
            'transport': 'http',
            'enabled': true,
            'source': pluginOwned ? 'plugin' : 'config',
            'plugin': pluginOwned ? 'example-plugin' : null,
            'tools': null,
          },
        ],
      };
    }
    if (path == 'profiles') {
      return {
        'profiles': [
          {'name': 'personal'},
        ],
      };
    }
    if (path == 'profiles/active') return {'current': 'personal'};
    if (path == 'config') {
      return {
        'mcp_servers': {
          'aspire': {'url': 'https://example.test/mcp', 'auth': 'oauth'},
        },
      };
    }
    return Map<String, dynamic>.from(result);
  };
  return fixture;
}

Future<OAuthLoopback> fakeLoopback(
  Uri target,
  Future<bool> Function(Uri) receive,
) async => OAuthLoopback(close: () async {});

Map<String, dynamic> started(Map<String, dynamic> params) => {
  'ok': true,
  'session_id': 'oauth-session',
  'flow': 'pkce',
  'auth_url': Uri.https('oauth.example.test', '/authorize', {
    'state': 'fixture-state',
    'redirect_uri': params['client_redirect_uri'] as String,
  }).toString(),
};

Future<void> testConnection(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.text('Test connection'), 200);
  await tester.tap(find.text('Test connection'));
  await tester.pumpAndSettle();
}

void main() {
  for (final pluginOwned in [false, true]) {
    for (final brightness in const [Brightness.dark]) {
      for (final enlarged in [false, true]) {
        testWidgets(
          '${pluginOwned ? 'plugin' : 'config'} tool checklist keeps its draft after a connector change (${brightness.name}, ${enlarged ? 'large' : 'normal'})',
          (tester) async {
            final fixture = fixtureWith({}, pluginOwned: pluginOwned);
            addTearDown(fixture.server.close);
            final fallback = fixture.override!;
            var url = 'https://example.test/mcp';
            var filter = <String, dynamic>{
              'include': ['list_*'],
              'resources': false,
            };
            var writes = 0;
            var discoveries = 0;
            final firstProbe = Completer<Map<String, dynamic>>();
            final saveGate = Completer<void>();
            Map<String, dynamic> probe() => {
              'ok': true,
              'tools': [
                {'name': 'list_issues', 'description': 'List all issues'},
                {'name': 'create_issue', 'description': 'Create an issue'},
              ],
            };
            fixture.override = (method, path, query, body) async {
              if (path == 'mcp/servers' && method == 'GET') {
                expect(query, {'profile': 'personal'});
                return {
                  'servers': [
                    {
                      'name': 'aspire',
                      'url': url,
                      'auth': 'oauth',
                      'transport': 'http',
                      'enabled': true,
                      'source': pluginOwned ? 'plugin' : 'config',
                      'plugin': pluginOwned ? 'example-plugin' : null,
                      'tools': filter,
                    },
                  ],
                };
              }
              if (path == 'mcp/servers/aspire/test') {
                expect(query, {
                  'profile': 'personal',
                  if (discoveries++ > 0) 'refresh': 'true',
                });
                return firstProbe.isCompleted ? probe() : firstProbe.future;
              }
              if (path == 'config' && method == 'GET') {
                expect(query, {
                  'profile': 'personal',
                  'include_defaults': 'false',
                });
                return pluginOwned
                    ? {
                        'plugins': {
                          'mcp_tools': {'aspire': filter},
                        },
                      }
                    : {
                        'mcp_servers': {
                          'aspire': {'url': url, 'tools': filter},
                        },
                      };
              }
              if (path == 'mcp/servers/aspire/tools' && method == 'PUT') {
                writes++;
                expect(query, {'profile': 'personal'});
                expect(body, {
                  'include': ['create_issue', 'list_issues'],
                });
                await saveGate.future;
                filter = {
                  ...filter,
                  'include': ['create_issue', 'list_issues'],
                };
                return {
                  'ok': true,
                  'name': 'aspire',
                  'tools': {
                    'include': ['create_issue', 'list_issues'],
                  },
                };
              }
              return fallback(method, path, query, body);
            };

            tester.view.physicalSize = Size(enlarged ? 320 : 390, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: wingTheme(brightness),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(enlarged ? 2 : 1)),
                  child: RepaintBoundary(key: formFamilyCapture, child: child!),
                ),
                home: AdminConnectorDetail(
                  createRoute: () =>
                      ProfileConnectorsSession.openStandaloneDetail(
                        fixture.server.profile('personal'),
                        'aspire',
                      ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final toolAccess = find.widgetWithText(ListTile, 'Tool access');
            await tester.scrollUntilVisible(toolAccess, 150);
            await tester.pumpAndSettle();
            expect(tester.widget<ListTile>(toolAccess).onTap, isNotNull);
            await tester.tap(toolAccess.hitTestable());
            await tester.pump();
            expect(
              find.byType(AdminMcpToolAccessPage, skipOffstage: false),
              findsOneWidget,
            );
            await tester.pump(const Duration(milliseconds: 300));
            expect(find.byType(StudioLoading), findsOneWidget);
            expect(find.text('Selected tools'), findsNothing);
            firstProbe.complete(probe());
            await tester.pumpAndSettle();
            expect(find.text('1 allowed'), findsOneWidget);
            final viewport = find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first;
            final captureName =
                'mcp-tool-access-${pluginOwned ? 'plugin' : 'config'}-${brightness.name}-$enlarged';
            await captureFormFamily(tester, captureName);
            await tester.scrollUntilVisible(
              find.byType(TextField),
              150,
              scrollable: viewport,
            );
            await tester.enterText(find.byType(TextField), 'create');
            await tester.pumpAndSettle();
            expect(find.text('list_issues'), findsNothing);
            await tester.scrollUntilVisible(
              find.text('create_issue'),
              140,
              scrollable: viewport,
            );
            await tester.tap(find.text('create_issue'));
            await tester.pumpAndSettle();
            expect(find.text('2 allowed'), findsOneWidget);

            url = 'https://replacement.example.test/mcp';
            await tester.tap(find.byTooltip('Save tool access'));
            await tester.pumpAndSettle();
            expect(writes, 0);
            expect(
              find.text(
                'Aspire changed while you were editing. Your selection is kept. '
                'Review the latest settings before saving.',
              ),
              findsOneWidget,
            );
            expect(find.text('2 allowed'), findsOneWidget);
            await captureFormFamily(tester, '$captureName-conflict');
            await tester.ensureVisible(
              find.byTooltip('Review latest settings'),
            );
            await tester.tap(find.byTooltip('Review latest settings'));
            await tester.pumpAndSettle();
            expect(find.text('2 allowed'), findsOneWidget);
            await tester.tap(find.byTooltip('Save tool access'));
            await tester.pump();
            expect(find.bySemanticsLabel('Saving tool access'), findsOneWidget);
            saveGate.complete();
            await tester.pumpAndSettle();
            expect(writes, 1);
            expect(tester.takeException(), isNull);
            expect(
              find.text(
                'Tool access saved. Reconnect MCP tools to apply it to existing chats.',
              ),
              findsOneWidget,
            );
          },
        );
      }
    }
  }

  testWidgets(
    'connector probe uses accessible progress without repeated text',
    (tester) async {
      final fixture = fixtureWith({'ok': true, 'tools': []});
      addTearDown(fixture.server.close);
      final get = fixture.override!;
      final gate = Completer<Map<String, dynamic>>();
      fixture.override = (method, path, query, body) =>
          method == 'POST' ? gate.future : get(method, path, query, body);
      await tester.pumpWidget(
        MaterialApp(
          home: AdminConnectorDetail(
            createRoute: () {
              final parent = ProfileConnectorsSession(
                fixture.server.profile('personal'),
              );
              addTearDown(parent.dispose);
              return parent.openDetail('aspire', signInOnOpen: false);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test connection'));
      await tester.pump();
      expect(find.byType(Dialog), findsNothing);
      expect(find.byIcon(Icons.network_check), findsNothing);
      expect(find.text('Testing connection…'), findsNothing);
      expect(
        find.descendant(
          of: find.widgetWithText(FilledButton, 'Test connection'),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(find.byType(StudioLoading), findsNothing);
      expect(
        find.bySemanticsLabel('Test connection, in progress'),
        findsOneWidget,
      );
      gate.complete({'ok': true, 'tools': []});
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ConnectionDetailHeroCard),
          matching: find.byKey(const ValueKey('connector-test-result')),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'MCP sign-in starts a profile-scoped loopback flow with paste-back',
    (tester) async {
      final fixture = fixtureWith({});
      final calls = <(String, Map<String, dynamic>)>[];
      fixture.rpcOverride = (method, params) async {
        calls.add((method, {...params}));
        return method.endsWith('.start') ? started(params) : {'ok': true};
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminConnectorDetail(
            createRoute: () {
              final parent = ProfileConnectorsSession(
                fixture.server.profile('personal'),
              );
              addTearDown(parent.dispose);
              return parent.openDetail('aspire', signInOnOpen: false);
            },
            bindLoopback: fakeLoopback,
            openBrowser: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Start sign-in'), findsNothing);
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to aspire'), findsNothing);
      expect(find.text('Start sign-in'), findsNothing);
      final oauthCalls = calls
          .where((c) => c.$1.startsWith('mcp.servers.oauth.'))
          .toList();
      expect(oauthCalls.single.$1, 'mcp.servers.oauth.start');
      expect(oauthCalls.single.$2['profile'], 'personal');
      expect(
        Uri.parse(oauthCalls.single.$2['client_redirect_uri'] as String).host,
        '127.0.0.1',
      );
      expect(find.widgetWithText(TextField, 'Callback URL'), findsOneWidget);
      expect(find.text('Complete sign-in'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'MCP sign-in runs inline on the single connector detail screen with immediate start feedback, cancel, and auto-reconcile on approval',
    (tester) async {
      final fixture = fixtureWith({});
      addTearDown(fixture.server.close);
      final startGate = Completer<void>();
      var pollApproved = false;
      final openedUrls = <Uri>[];
      fixture.rpcOverride = (method, params) async {
        if (method == 'mcp.servers.oauth.start') {
          await startGate.future;
          return started(params);
        }
        if (method == 'mcp.servers.oauth.cancel') {
          return {'ok': true};
        }
        if (method == 'mcp.servers.oauth.poll') {
          return {'ok': true, 'status': pollApproved ? 'approved' : 'pending'};
        }
        if (method == 'reload.mcp') {
          return {'status': 'reloaded'};
        }
        if (method == 'mcp.servers.status') {
          return {
            'servers': [
              {
                'name': 'aspire',
                'status': pollApproved ? 'connected' : 'needs_auth',
                'tools': pollApproved ? 3 : 0,
              },
            ],
          };
        }
        throw StateError('Unexpected RPC $method');
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminConnectorDetail(
            createRoute: () {
              final parent = ProfileConnectorsSession(
                fixture.server.profile('personal'),
              );
              addTearDown(parent.dispose);
              return parent.openDetail('aspire', signInOnOpen: false);
            },
            bindLoopback: fakeLoopback,
            openBrowser: (uri) async {
              openedUrls.add(uri);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Single screen: no intermediate Start sign-in screen.
      final signInButton = find.widgetWithText(OutlinedButton, 'Sign in');
      expect(signInButton, findsOneWidget);
      await tester.tap(signInButton);
      await tester.pump();
      // Frame-0 immediate busy cue inside Sign in button; Test connection disabled.
      expect(
        find.descendant(
          of: signInButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Test connection'),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('Sign in to aspire'), findsNothing);

      startGate.complete();
      await tester.pumpAndSettle();
      expect(openedUrls, hasLength(1));
      expect(find.text('Waiting for sign-in'), findsOneWidget);
      expect(find.text('Open sign-in page'), findsOneWidget);
      expect(find.byTooltip('Check status'), findsOneWidget);
      expect(find.byTooltip('Cancel sign-in'), findsOneWidget);
      expect(find.text('Sign in to aspire'), findsNothing);

      // Cancel returns cleanly to resting state on the same screen.
      await tester.tap(find.byTooltip('Cancel sign-in'));
      await tester.pumpAndSettle();
      expect(find.text('Waiting for sign-in'), findsNothing);
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.byType(AdminConnectorDetail), findsOneWidget);

      // Start again and approve via poll: auto-reconciles inline without Close step.
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      pollApproved = true;
      await tester.tap(find.byTooltip('Check status'));
      await tester.pumpAndSettle();
      expect(find.text('Waiting for sign-in'), findsNothing);
      expect(find.text('Signed in.'), findsOneWidget);
      expect(
        fixture.rpcRequests.map((r) => r.$2),
        contains('reload.mcp'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  setUpAll(loadFormFamilyFonts);
  const capture = bool.fromEnvironment('CAPTURE_MCP');
  setUpAll(() async {
    if (!capture) return;
    const root = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final font in {
      'Roboto': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(font.key)..addFont(
            File(
              '$root/${font.value}',
            ).readAsBytes().then((b) => b.buffer.asByteData()),
          ))
          .load();
    }
  });

  test('MCP errors redact credentials while retaining the failure reason', () {
    final message = mcpErrorMessage(
      'OAuth discovery failed: HTTP 401 at '
      'https://owner:fixture-pass@example.test/mcp?token=fixture-query#fixture-fragment\n'
      'Authorization: Bearer fixture-bearer\n'
      'Cookie: session=fixture-cookie; second=fixture-second\n'
      'client_secret="fixture-secret" access_token=fixture-token',
      summary: 'Sign-in did not complete.',
    );
    expect(message, contains('OAuth discovery failed: HTTP 401'));
    expect(message, contains('example.test/mcp'));
    expect(message, isNot(contains('fixture-')));
    for (final error in [
      null,
      '',
      '  ',
      {'token': 'fixture-token'},
    ]) {
      expect(mcpErrorMessage(error, summary: 'Failed.'), 'Failed.');
    }
  });

  testWidgets(
    'failed MCP probe shows the server reason in its captured profile',
    (tester) async {
      final fixture = fixtureWith({
        'ok': false,
        'error': 'OAuth authentication required — no token found.',
        'tools': [],
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminConnectorDetail(
            createRoute: () {
              final parent = ProfileConnectorsSession(
                fixture.server.profile('personal'),
              );
              addTearDown(parent.dispose);
              return parent.openDetail('aspire', signInOnOpen: false);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await testConnection(tester);
      expect(
        find.descendant(
          of: find.byType(ConnectionDetailHeroCard),
          matching: find.widgetWithText(StudioTestFeedback, 'Connection failed'),
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('OAuth authentication required'),
        findsNothing,
      );
      await tester.tap(find.text('Failure details'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('OAuth authentication required'),
        findsOneWidget,
      );
      expect(find.text('The server rejected this change.'), findsNothing);
      expect(find.textContaining('Connected'), findsNothing);
      final request = fixture.requests.singleWhere((r) => r.$1 == 'POST');
      expect(request.$2, 'mcp/servers/aspire/test');
      expect(request.$3, {'profile': 'personal', 'refresh': 'true'});
    },
  );

  for (final polled in [false, true]) {
    testWidgets(
      'MCP sign-in shows ${polled ? 'polled' : 'immediate'} error reason',
      (tester) async {
        final response = <String, dynamic>{
          'flow_id': 'fixture-flow',
          'status': polled ? 'authorization_required' : 'error',
          'error': polled ? null : 'OAuth discovery failed: HTTP 404.',
        };
        final fixture = fixtureWith(response);
        final initial = fixture.override!;
        var signsOut = 0;
        fixture.override = (method, path, query, body) async {
          if (path == 'mcp/servers/aspire/auth') return {'stored': true};
          if (path == 'mcp/servers/aspire/sign-out') {
            expect(method, 'POST');
            expect(query['profile'], 'personal');
            signsOut++;
            return {'ok': true};
          }
          return initial(method, path, query, body);
        };
        fixture.rpcOverride = (method, params) async {
          if (method.endsWith('.start') && polled) return started(params);
          if (method.endsWith('.poll')) {
            return {
              'ok': true,
              'status': 'error',
              'error_message': 'OAuth discovery failed: HTTP 404.',
            };
          }
          throw JsonRpcError(
            method,
            'OAuth discovery failed: HTTP 404.',
            code: 5024,
          );
        };
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: AdminConnectorDetail(
              createRoute: () {
                final parent = ProfileConnectorsSession(
                  fixture.server.profile('personal'),
                );
                addTearDown(parent.dispose);
                return parent.openDetail('aspire', signInOnOpen: false);
              },
              bindLoopback: fakeLoopback,
              openBrowser: (_) async => true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sign in'));
        await tester.pumpAndSettle();
        if (polled) {
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpAndSettle();
        }
        expect(
          find.textContaining('OAuth discovery failed: HTTP 404.'),
          findsOneWidget,
        );
        expect(find.text('Open sign-in page'), findsNothing);
        expect(find.text('A sign-in is still stored'), findsOneWidget);
        await tester.tap(find.byTooltip('Sign out'));
        await tester.pumpAndSettle();
        expect(signsOut, 0);
        await tester.tap(find.byTooltip('Sign out').hitTestable().last);
        await tester.pumpAndSettle();
        expect(signsOut, 1);
        expect(find.text('No sign-in stored'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('a connector test leaves one tool access entry', (tester) async {
    final response = <String, dynamic>{
      'ok': true,
      'tools': [
        {'name': 'fixture_tool', 'description': ''},
      ],
      'prompts': 2,
      'resources': 1,
    };
    final fixture = fixtureWith(response);
    await tester.pumpWidget(
      MaterialApp(
        home: AdminConnectorDetail(
          createRoute: () {
            final parent = ProfileConnectorsSession(
              fixture.server.profile('personal'),
            );
            addTearDown(parent.dispose);
            return parent.openDetail('aspire', signInOnOpen: false);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await testConnection(tester);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('fixture_tool'), findsNothing);
    expect(find.text('Available tools (1)'), findsNothing);
    final access = find.widgetWithText(ListTile, 'Tool access');
    expect(access, findsOneWidget);
    await tester.ensureVisible(access);
    await tester.pumpAndSettle();
    await tester.tap(access);
    await tester.pumpAndSettle();
    expect(find.text('fixture_tool'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    response.addAll({
      'ok': false,
      'error': 'Connection timed out.',
      'tools': [],
    });
    await testConnection(tester);
    expect(
      find.descendant(
        of: find.byType(ConnectionDetailHeroCard),
        matching: find.widgetWithText(StudioTestFeedback, 'Connection failed'),
      ),
      findsOneWidget,
    );
    expect(find.text('Available tools (1)'), findsNothing);
    expect(find.textContaining('Connection timed out.'), findsNothing);
    await tester.tap(find.text('Failure details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connection timed out.'), findsOneWidget);
    expect(find.textContaining('Connected'), findsNothing);
    expect(find.text('fixture_tool'), findsNothing);
  });

  testWidgets('plugin tools reuse the editable tool access page', (
    tester,
  ) async {
    final fixture = fixtureWith({
      'ok': true,
      'tools': [
        {'name': 'plugin_tool', 'description': 'Read a plugin document'},
      ],
    }, pluginOwned: true);
    addTearDown(fixture.server.close);
    await tester.pumpWidget(
      MaterialApp(
        home: AdminConnectorDetail(
          createRoute: () => ProfileConnectorsSession.openStandaloneDetail(
            fixture.server.profile('personal'),
            'aspire',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Tool access'));
    await tester.pumpAndSettle();
    expect(find.text('plugin_tool'), findsOneWidget);
    expect(find.text('Tool access is managed on Hermes.'), findsNothing);
    expect(find.text('Selected tools'), findsOneWidget);
    expect(find.byTooltip('Save tool access'), findsOneWidget);
    expect(
      fixture.requests.where((request) => request.$2 == 'config'),
      isNotEmpty,
    );
  });

  for (final brightness in const [Brightness.dark]) {
    for (final enlarged in [false, true]) {
      testWidgets(
        'connector detail inventory failure ${brightness.name} enlarged=$enlarged',
        (tester) async {
          final fixture = fixtureWith({});
          addTearDown(fixture.server.close);
          final read = fixture.override!;
          var fail = true;
          fixture.override = (method, path, query, body) {
            if (fail && path == 'mcp/servers') {
              throw StateError('Connector inventory unavailable');
            }
            return read(method, path, query, body);
          };
          tester.view.physicalSize = Size(enlarged ? 320 : 390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(enlarged ? 2 : 1)),
                child: RepaintBoundary(key: formFamilyCapture, child: child!),
              ),
              home: profileConnectorIssuePage(
                fixture.server.profile('personal'),
                'aspire',
                plugin: null,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final inventoryFailure = find.byType(StudioError);
          expect(inventoryFailure, findsOneWidget);
          final failure = find.widgetWithText(
            StudioError,
            tester.widget<StudioError>(inventoryFailure).message,
          );
          expect(
            find.text('This connector is not available in this profile.'),
            findsNothing,
          );
          await captureFormFamily(
            tester,
            'error-screen-connector-inventory-${brightness.name}-$enlarged',
          );
          fail = false;
          await tester.tap(find.byTooltip('Retry'));
          await tester.pumpAndSettle();
          expect(failure, findsNothing);
          expect(find.text('Test connection'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
      for (final operation in [
        'test',
        'signin',
        'reload',
        'reconnect-page',
        'reconnect-confirm',
        'tools',
        'tools-open',
      ]) {
        final signIn = operation == 'signin';
        final reload = operation == 'reload';
        final reconnect = operation.startsWith('reconnect-');
        final success = operation.startsWith('tools');
        final name =
            '$operation-${brightness.name}-${enlarged ? 'large' : 'normal'}';
        testWidgets('MCP layout $name', (tester) async {
          tester.view.physicalSize = Size(enlarged ? 320 : 390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final fixture = fixtureWith({
            if (!signIn) 'ok': success,
            'flow_id': 'fixture-flow',
            'status': 'error',
            'error':
                'OAuth discovery failed: HTTP 404 at https://example.test/mcp.',
            'tools': success
                ? [
                    {
                      'name': 'get_accounting_settings',
                      'description':
                          'Read accounting settings for this business.',
                    },
                    {
                      'name': 'list_chart_of_accounts',
                      'description':
                          'List accounts and their codes, names and categories.',
                    },
                    {
                      'name': 'list_journals',
                      'description': 'List journal entries for this business.',
                    },
                  ]
                : [],
            'servers': [],
          });
          if (reload || signIn) {
            fixture.rpcOverride = (method, _) async => throw JsonRpcError(
              method,
              'OAuth discovery failed: HTTP 404 at https://example.test/mcp.',
              code: 5015,
            );
          }
          await tester.pumpWidget(
            RepaintBoundary(
              key: const ValueKey('capture'),
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: wingTheme(brightness),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(enlarged ? 2 : 1)),
                  child: child!,
                ),
                home: reload || reconnect
                    ? profileConnectorsPage(fixture.server.profile('personal'))
                    : AdminConnectorDetail(
                        createRoute: () {
                          final parent = ProfileConnectorsSession(
                            fixture.server.profile('personal'),
                          );
                          addTearDown(parent.dispose);
                          return parent.openDetail(
                            'aspire',
                            signInOnOpen: false,
                          );
                        },
                        bindLoopback: fakeLoopback,
                        openBrowser: (_) async => true,
                      ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (reconnect) {
            await tester.scrollUntilVisible(
              find.byTooltip('Reconnect MCP tools'),
              200,
            );
            await tester.ensureVisible(
              find.byWidgetPredicate(
                (widget) =>
                    widget is IconButton &&
                    widget.tooltip == 'Reconnect MCP tools',
              ),
            );
            await tester.pumpAndSettle();
            if (operation == 'reconnect-confirm') {
              await tester.tap(find.byTooltip('Reconnect MCP tools'));
              await tester.pumpAndSettle();
              expect(find.byType(AlertDialog), findsOneWidget);
              expect(find.textContaining('for this profile'), findsWidgets);
              expect(fixture.rpcRequests, [('personal', 'mcp.servers.status')]);
            }
          } else if (reload) {
            await tester.scrollUntilVisible(
              find.byWidgetPredicate(
                (widget) =>
                    widget is IconButton &&
                    widget.tooltip == 'Reconnect MCP tools',
              ),
              200,
            );
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('Reconnect MCP tools'));
            await tester.pumpAndSettle();
            await tester.tap(find.byTooltip('Reconnect tools'));
            await tester.pumpAndSettle();
          } else if (signIn) {
            await tester.scrollUntilVisible(find.text('Sign in'), 200);
            await tester.tap(find.text('Sign in'));
            await tester.pumpAndSettle();
          } else {
            await testConnection(tester);
            if (!success) {
              expect(
                find.descendant(
                  of: find.byType(ConnectionDetailHeroCard),
                  matching: find.widgetWithText(
                    StudioTestFeedback,
                    'Connection failed',
                  ),
                ),
                findsOneWidget,
              );
              expect(
                find.textContaining('OAuth discovery failed'),
                findsNothing,
              );
            }
          }
          if (success) {
            expect(find.text('Connected'), findsOneWidget);
            expect(find.text('get_accounting_settings'), findsNothing);
            if (operation == 'tools-open') {
              final toolAccess = find.widgetWithText(ListTile, 'Tool access');
              await tester.scrollUntilVisible(toolAccess, 100);
              await tester.pumpAndSettle();
              await tester.tap(toolAccess);
              await tester.pumpAndSettle();
              final viewport = find
                  .descendant(
                    of: find.byType(CustomScrollView),
                    matching: find.byType(Scrollable),
                  )
                  .first;
              await tester.scrollUntilVisible(
                find.text('get_accounting_settings'),
                100,
                scrollable: viewport,
              );
              expect(find.text('get_accounting_settings'), findsOneWidget);
            }
          } else if (!reload && !reconnect) {
            if (!signIn) {
              await tester.scrollUntilVisible(
                find.text('Failure details'),
                100,
              );
              await tester.tap(find.text('Failure details'));
              await tester.pumpAndSettle();
            }
            await tester.scrollUntilVisible(
              find.textContaining('OAuth discovery failed'),
              -200,
            );
            await tester.pumpAndSettle();
          }
          if (!success && !reconnect) {
            expect(
              find.textContaining('OAuth discovery failed'),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
          if (capture) {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('capture')),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File('build/mcp-review/$name.png');
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
          if (operation == 'tools-open') {
            await tester.pageBack();
            await tester.pumpAndSettle();
          }
          if (!reload && !reconnect) {
            await tester.scrollUntilVisible(
              find.text('Remove connector'),
              200,
            );
          }
          if (operation == 'reconnect-confirm') {
            await tester.tap(find.byTooltip('Reconnect tools'));
            await tester.pumpAndSettle();
            expect(find.byType(AlertDialog), findsNothing);
            expect(fixture.rpcRequests, [
              ('personal', 'mcp.servers.status'),
              ('personal', 'reload.mcp'),
              ('personal', 'mcp.servers.status'),
            ]);
            expect(find.text('MCP tools reconnected.'), findsOneWidget);
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  }

  testWidgets(
    'connectors page shows pinned StudioOperationBanner for MCP reconnect and toggle, auto-dismisses green confirmation, and clears on failure',
    (tester) async {
      final fixture = fixtureWith({});
      addTearDown(fixture.server.close);
      var enabled = true;
      Completer<void>? toggleGate;
      Completer<void>? reloadGate;
      var failReload = false;
      final baseOverride = fixture.override!;

      fixture.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'mcp/servers') {
          return {
            'servers': [
              {
                'name': 'aspire',
                'url': 'https://example.test/mcp',
                'auth': 'oauth',
                'transport': 'http',
                'enabled': enabled,
                'source': 'config',
                'plugin': null,
                'tools': null,
              },
            ],
          };
        }
        if (method == 'PUT' && path == 'mcp/servers/aspire/enabled') {
          if (toggleGate case final gate?) await gate.future;
          enabled = body!['enabled'] as bool;
          return {'ok': true, 'name': 'aspire', 'enabled': enabled};
        }
        return baseOverride(method, path, query, body);
      };
      fixture.rpcOverride = (method, params) async {
        if (method == 'mcp.servers.status') {
          return {
            'servers': [],
            'checked_at': DateTime.now().millisecondsSinceEpoch,
          };
        }
        if (method == 'reload.mcp') {
          if (reloadGate case final gate?) await gate.future;
          if (failReload) {
            throw JsonRpcError('reload.mcp', 'Reload failed', code: 5015);
          }
          return {'status': 'reloaded'};
        }
        throw StateError('Unexpected RPC $method');
      };

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: profileConnectorsPage(fixture.server.profile('personal')),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Toggle connector: frame-0 pulsating Updating aspire… banner + header Wing -> 5s green confirmation.
      toggleGate = Completer<void>();
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('studio-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Updating aspire…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      toggleGate.complete();
      toggleGate = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('aspire disabled'), findsOneWidget);
      expect(find.text('Saved. MCP tools reloaded.'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      // 2. Reconnect MCP tools: frame-0 pulsating Reconnecting MCP tools… -> 5s green confirmation.
      reloadGate = Completer<void>();
      await tester.tap(find.byTooltip('Reconnect MCP tools'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Reconnect tools'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('studio-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Reconnecting MCP tools…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      reloadGate.complete();
      reloadGate = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('MCP tools reconnected.'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      // 3. Failed reconnect clears banner cleanly without false green confirmation.
      failReload = true;
      reloadGate = Completer<void>();
      await tester.tap(find.byTooltip('Reconnect MCP tools'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Reconnect tools'));
      await tester.pump();
      expect(find.text('Reconnecting MCP tools…'), findsOneWidget);

      reloadGate.complete();
      reloadGate = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsNothing,
      );
      expect(find.textContaining('Reload failed'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'MCP cancel shows progress only on Cancel button, browser launch guards duplicates, and refresh retires stale stored sign-in',
    (tester) async {
      final fixture = fixtureWith({});
      addTearDown(fixture.server.close);
      final cancelGate = Completer<void>();
      final browserGate = Completer<bool>();
      var holdBrowser = false;
      var browserCalls = 0;
      var failStart = false;
      final baseOverride = fixture.override!;
      fixture.override = (method, path, query, body) async {
        if (path == 'mcp/servers/aspire/auth') return {'stored': true};
        return baseOverride(method, path, query, body);
      };
      fixture.rpcOverride = (method, params) async {
        if (method == 'mcp.servers.oauth.start') {
          if (failStart) {
            throw JsonRpcError(method, 'OAuth failed.', code: 5024);
          }
          return started(params);
        }
        if (method == 'mcp.servers.oauth.cancel') {
          await cancelGate.future;
          return {'ok': true};
        }
        if (method == 'mcp.servers.status') return {'servers': []};
        throw StateError('Unexpected RPC $method');
      };

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminConnectorDetail(
            createRoute: () {
              final parent = ProfileConnectorsSession(
                fixture.server.profile('personal'),
              );
              addTearDown(parent.dispose);
              return parent.openDetail('aspire', signInOnOpen: false);
            },
            bindLoopback: fakeLoopback,
            openBrowser: (_) {
              browserCalls++;
              if (holdBrowser) return browserGate.future;
              return Future.value(true);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(browserCalls, 1);

      // Held browser launch disables duplicate taps.
      holdBrowser = true;
      final openBtn = find.widgetWithText(FilledButton, 'Open sign-in page');
      await tester.tap(openBtn);
      await tester.pump();
      expect(tester.widget<FilledButton>(openBtn).onPressed, isNull);
      await tester.tap(openBtn, warnIfMissed: false);
      await tester.pump();
      expect(browserCalls, 2);
      browserGate.complete(true);
      await tester.pumpAndSettle();

      // Held cancel shows spinner ONLY on Cancel sign-in, NOT on Complete sign-in.
      final cancelBtn = find.byTooltip('Cancel sign-in');
      final submitBtn = find.widgetWithText(OutlinedButton, 'Complete sign-in');
      await tester.tap(cancelBtn);
      await tester.pump();
      expect(
        find.descendant(
          of: cancelBtn,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: submitBtn,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      cancelGate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Waiting for sign-in'), findsNothing);

      // Failed sign-in shows stored sign-in card; refreshing connector retires it.
      failStart = true;
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('A sign-in is still stored'), findsOneWidget);
      await tester.fling(
        find.byType(SingleChildScrollView),
        const Offset(0, 300),
        1000,
      );
      await tester.pumpAndSettle();
      expect(find.text('A sign-in is still stored'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
