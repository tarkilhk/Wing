import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/models/messaging_platforms.dart';
import 'package:wing/core/screens/administration/admin_app_connections_page.dart';
import 'package:wing/core/screens/administration/admin_connector_routes.dart';
import 'package:wing/core/screens/administration/admin_messaging_platform_page.dart';
import 'package:wing/core/services/app_connections_session.dart';
import 'package:wing/core/services/messaging_platforms_session.dart';
import 'package:wing/core/services/operator_tools_session.dart';
import 'package:wing/core/services/server_connection_status.dart';
import 'package:wing/core/screens/administration/connection_brand_mark.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/server_connection_label.dart';
import 'package:wing/core/widgets/studio_action_label.dart';
import 'package:wing/core/widgets/compact_switch.dart';
import 'package:wing/core/widgets/selection_viewport.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/workspace_picker.dart';
import 'package:wing/core/widgets/workspace_profile_navigation.dart';

import 'support/administration_fixture.dart';

class _MessagingConnectionsFixture {
  final http = AdministrationFixture('Claw');
  Map<String, dynamic>? lastPutBody;
  String? lastTestedPlatform;
  bool telegramEnabled = true;
  String allowedUsers = '12345';
  String? extraThreadMode;
  Completer<Map<String, dynamic>>? pendingTestGate;

  _MessagingConnectionsFixture() {
    http.override = (method, path, query, body) async {
      if (path == 'profiles') {
        return {
          'profiles': [
            {'name': 'default', 'is_default': true, 'display_name': 'Default'},
          ],
        };
      }
      if (path == 'profiles/active') {
        return {'current': 'default', 'active': 'default'};
      }
      if (path == 'env') return {};
      if (path == 'providers/oauth') return {'providers': []};
      if (path == 'mcp/servers') return {'servers': []};
      if (path == 'model/options') {
        return {'providers': []};
      }
      if (path == 'messaging/platforms' && method == 'GET') {
        return {
          'platforms': [
            {
              'id': 'telegram',
              'name': 'Telegram',
              'description': 'Run Hermes from Telegram DMs, groups, and topics.',
              'enabled': telegramEnabled,
              'configured': true,
              'gateway_running': true,
              'state': telegramEnabled ? 'connected' : 'disabled',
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
                {
                  'key': 'TELEGRAM_ALLOWED_USERS',
                  'required': false,
                  'is_set': true,
                  'value': allowedUsers,
                  'description': 'Comma-separated user IDs',
                  'prompt': 'Allowed users',
                },
                if (extraThreadMode != null)
                  {
                    'key': 'TELEGRAM_THREAD_MODE',
                    'required': false,
                    'is_set': true,
                    'value': extraThreadMode,
                    'description': 'Thread routing mode',
                    'prompt': 'Thread mode',
                  },
              ],
            },
            {
              'id': 'slack',
              'name': 'Slack',
              'description': 'Connect Hermes to Slack workspaces.',
              'enabled': false,
              'configured': false,
              'gateway_running': true,
              'state': 'disabled',
              'env_vars': [],
            },
          ],
        };
      }
      if (path == 'messaging/platforms/telegram/test' && method == 'POST') {
        lastTestedPlatform = 'telegram';
        if (pendingTestGate case final gate?) {
          return await gate.future;
        }
        return {
          'ok': true,
          'state': 'connected',
          'message': 'Telegram is connected. Restricted to configured allowlist.',
          'auth_posture': 'allowlist',
        };
      }
      if (path == 'messaging/platforms/telegram' && method == 'PUT') {
        lastPutBody = body;
        if (body?['enabled'] is bool) {
          telegramEnabled = body!['enabled'] as bool;
        }
        return {'ok': true, 'platform': 'telegram', 'hot_served': true};
      }
      if (path == 'pairing' && method == 'GET') {
        return {'pending': [], 'approved': []};
      }
      throw StateError('Unexpected HTTP $method $path');
    };
    http.rpcOverride = (method, params) async {
      if (method == 'connectors.catalog') return {'connectors': []};
      if (method == 'connectors.accounts') return {'accounts': []};
      if (method == 'mcp.servers.status') {
        return {
          'checked_at': DateTime.utc(2026, 12, 10, 12).millisecondsSinceEpoch,
          'servers': [],
        };
      }
      throw StateError('Unexpected RPC $method');
    };
  }
}

void main() {
  group('Unified Connections + Messaging & DM Pairing', () {
    test('MessagingPlatformsSnapshot decodes and sorts active before available', () {
      final snapshot = MessagingPlatformsSnapshot.fromJson({
        'platforms': [
          {
            'id': 'slack',
            'name': 'Slack',
            'enabled': false,
            'configured': false,
            'gateway_running': true,
            'state': 'disabled',
          },
          {
            'id': 'telegram',
            'name': 'Telegram',
            'enabled': true,
            'configured': true,
            'gateway_running': true,
            'state': 'connected',
            'home_channel': {
              'platform': 'telegram',
              'chat_id': '6049280298',
              'name': 'Home',
            },
          },
        ],
      });
      expect(snapshot.activePlatforms.map((p) => p.id), ['telegram']);
      expect(snapshot.availablePlatforms.map((p) => p.id), ['slack']);
      expect(snapshot.byId('telegram')?.homeChannel?.displayLabel, 'Home · 6049280298');
    });

    testWidgets(
      'Connections shows active Telegram in All and full Messaging + DM Pairing section under Messaging filter',
      (tester) async {
        final fixture = _MessagingConnectionsFixture();
        final profile = fixture.http.server.profile('default');

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: AdminAppConnectionsPage(
                createSession: () => AppConnectionsSession(profile),
                createPairingSession: () => MessagingPairingSession(profile),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(profile.inventory.messaging.value!.byId('telegram')!.envVars, isEmpty);
        // Active messaging channel appears directly in All; unconfigured Slack stays tucked away.
        expect(find.byKey(const ValueKey('connection-messaging:telegram')), findsOneWidget);
        expect(find.text('Telegram'), findsOneWidget);
        expect(find.text('Slack'), findsNothing);

        expect(fixture.http.requests.where((r) => r.$2 == 'pairing'), isEmpty);
        // Switch to Messaging filter: shows active Telegram, expandable Slack catalog, and contextualised DM Pairing.
        await tester.tap(
          find.byKey(const ValueKey('connections-filter-messaging')),
        );
        await tester.pumpAndSettle();

        expect(fixture.http.requests.where((r) => r.$2 == 'pairing'), hasLength(1));
        expect(find.byKey(const ValueKey('messaging-available-platforms')), findsOneWidget);
        expect(find.byKey(const ValueKey('messaging-pairing-section')), findsOneWidget);
        expect(find.textContaining('one-time pairing code'), findsOneWidget);

        // Tap Telegram -> opens rich AdminMessagingPlatformPage.
        await tester.tap(find.byKey(const ValueKey('connection-messaging:telegram')));
        await tester.pumpAndSettle();
        expect(find.byType(AdminMessagingPlatformPage), findsOneWidget);
        expect(find.byType(SelectionViewport), findsWidgets);

        // Run live 1-tap Test connection from inside ConnectionDetailHeroCard.
        final testButton = find.byKey(
          const ValueKey('messaging-platform-test-button'),
        );
        expect(
          find.descendant(
            of: find.byType(ConnectionDetailHeroCard),
            matching: testButton,
          ),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.network_check_outlined), findsNothing);
        await tester.tap(testButton);
        await tester.pumpAndSettle();
        expect(fixture.lastTestedPlatform, 'telegram');
        expect(
          find.descendant(
            of: find.byType(ConnectionDetailHeroCard),
            matching: find.byKey(
              const ValueKey('messaging-platform-test-result'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('Restricted to configured allowlist'),
          findsOneWidget,
        );
        await tester.pump(studioCheckConfirmationDuration);

        // Update allowed users and save.
        await tester.enterText(
          find.byKey(const ValueKey('messaging-env-TELEGRAM_ALLOWED_USERS')),
          '12345,67890',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Save changes'));
        await tester.pumpAndSettle();
        expect(fixture.lastPutBody?['env']?['TELEGRAM_ALLOWED_USERS'], '12345,67890');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'pull-to-refresh reconciles clean fields and new env vars while preserving dirty edits',
      (tester) async {
        final fixture = _MessagingConnectionsFixture();
        final session = MessagingPlatformsSession(
          fixture.http.server.profile('default'),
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

        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('messaging-env-TELEGRAM_ALLOWED_USERS')),
              )
              .controller!
              .text,
          '12345',
        );
        expect(
          tester.widget<CompactSwitch>(find.byType(CompactSwitch)).value,
          isTrue,
        );
        Finder saveButton() => find.ancestor(
          of: find.byTooltip('Save changes'),
          matching: find.byType(IconButton),
        );

        expect(
          tester.widget<IconButton>(saveButton()).onPressed,
          isNull,
        );

        // Server changes enabled, existing env value, and adds a brand-new env var.
        fixture.telegramEnabled = false;
        fixture.allowedUsers = '99999';
        fixture.extraThreadMode = 'topic';
        await tester.tap(find.byTooltip('Reload settings'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          tester.widget<CompactSwitch>(find.byType(CompactSwitch)).value,
          isFalse,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('messaging-env-TELEGRAM_ALLOWED_USERS')),
              )
              .controller!
              .text,
          '99999',
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('messaging-env-TELEGRAM_THREAD_MODE')),
              )
              .controller!
              .text,
          'topic',
        );
        // Clean form remains clean after reload (Save stays disabled).
        expect(
          tester.widget<IconButton>(saveButton()).onPressed,
          isNull,
        );

        // User edits Allowed users -> Reload disables while dirty; background
        // session refresh preserves the dirty edit and updates untouched fields.
        await tester.enterText(
          find.byKey(const ValueKey('messaging-env-TELEGRAM_ALLOWED_USERS')),
          '55555',
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<IconButton>(saveButton()).onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<StudioRefreshMorphButton>(
                find.byType(StudioRefreshMorphButton),
              )
              .onPressed,
          isNull,
        );

        fixture.telegramEnabled = true;
        fixture.allowedUsers = '77777';
        fixture.extraThreadMode = 'flat';
        await session.refresh();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        // Dirty user edit is preserved; untouched fields update to server values.
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('messaging-env-TELEGRAM_ALLOWED_USERS')),
              )
              .controller!
              .text,
          '55555',
        );
        expect(
          tester.widget<CompactSwitch>(find.byType(CompactSwitch)).value,
          isTrue,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('messaging-env-TELEGRAM_THREAD_MODE')),
              )
              .controller!
              .text,
          'flat',
        );
        expect(
          tester.widget<IconButton>(saveButton()).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'held Test connection animates inside the hero card button without header loading and settles inline',
      (tester) async {
        final fixture = _MessagingConnectionsFixture();
        final gate = Completer<Map<String, dynamic>>();
        fixture.pendingTestGate = gate;
        final session = MessagingPlatformsSession(
          fixture.http.server.profile('default'),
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

        final testButton = find.byKey(
          const ValueKey('messaging-platform-test-button'),
        );
        expect(testButton, findsOneWidget);
        expect(find.byIcon(Icons.network_check_outlined), findsNothing);

        await tester.tap(testButton);
        await tester.pump();

        // In-button spinner is active; no top-bar header loading spinner runs.
        expect(
          find.descendant(
            of: testButton,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<FilledButton>(testButton).onPressed,
          isNull,
        );
        expect(
          tester
              .widgetList<StudioPageLoading>(find.byType(StudioPageLoading))
              .every((w) => !w.active),
          isTrue,
        );
        expect(find.byType(StudioLoading), findsNothing);

        gate.complete({
          'ok': false,
          'state': 'error',
          'message': 'Bot token was rejected.',
        });
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(ConnectionDetailHeroCard),
            matching: find.byKey(
              const ValueKey('messaging-platform-test-result'),
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('Bot token was rejected.'), findsOneWidget);
        expect(
          tester.widget<FilledButton>(testButton).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'AdminMessagingPlatformPage omits pull-to-refresh, clears stale test results on failure/save, and never suppresses save notice',
      (tester) async {
        final fixture = _MessagingConnectionsFixture();
        addTearDown(fixture.http.server.close);
        final session = MessagingPlatformsSession(
          fixture.http.server.profile('default'),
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

        // Draft editor uses explicit reload button, never pull-to-refresh.
        expect(find.byType(StudioRefresh), findsNothing);
        expect(find.byTooltip('Reload settings'), findsOneWidget);

        // 1. Successful test renders green result.
        final testButton = find.byKey(
          const ValueKey('messaging-platform-test-button'),
        );
        await tester.tap(testButton);
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Telegram is connected. Restricted to configured allowlist.',
          ),
          findsOneWidget,
        );

        // 2. Transport failure on repeat test clears the stale green result.
        final baseOverride = fixture.http.override!;
        var failTest = true;
        fixture.http.override = (method, path, query, body) async {
          if (failTest && method == 'POST' && path.endsWith('/test')) {
            throw TimeoutException('offline');
          }
          return baseOverride(method, path, query, body);
        };
        await tester.tap(testButton);
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Telegram is connected. Restricted to configured allowlist.',
          ),
          findsNothing,
        );

        // 3. Re-run passing test, then edit a setting: Reload disables while
        // dirty, and saving clears the old test result and shows save notice.
        failTest = false;
        await tester.tap(testButton);
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Telegram is connected. Restricted to configured allowlist.',
          ),
          findsOneWidget,
        );

        await tester.tap(find.byType(CompactSwitch));
        await tester.pump();
        expect(
          tester
              .widget<StudioRefreshMorphButton>(
                find.byType(StudioRefreshMorphButton),
              )
              .onPressed,
          isNull,
        );

        await tester.tap(find.byTooltip('Save changes'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Telegram is connected. Restricted to configured allowlist.',
          ),
          findsNothing,
        );
        expect(
          find.text('Saved and applied to the running gateway.'),
          findsOneWidget,
        );
      },
    );

    test(
      'AppConnectionItem.fromMessagingPlatform never shows Not configured for configured platforms even when overview strips env settings',
      () {
        final apiServerWithDescription = MessagingPlatform.fromJson({
          'id': 'api_server',
          'name': 'API server',
          'description': 'OpenAI-compatible HTTP API server',
          'enabled': true,
          'configured': true,
          'gateway_running': true,
          'state': 'connecting',
          'env_vars': [],
        }, includeSettings: false);
        final apiWithDescItem = AppConnectionItem.fromMessagingPlatform(
          apiServerWithDescription,
          profileName: 'client-work',
        );
        expect(apiWithDescItem.statusLabel, 'Connecting');
        expect(
          apiWithDescItem.accountSummary,
          'OpenAI-compatible HTTP API server',
        );

        final apiServerBlankDescription = MessagingPlatform.fromJson({
          'id': 'api_server',
          'name': 'API server',
          'enabled': true,
          'configured': true,
          'gateway_running': true,
          'state': 'connecting',
          'env_vars': [],
        }, includeSettings: false);
        final apiBlankDescItem = AppConnectionItem.fromMessagingPlatform(
          apiServerBlankDescription,
          profileName: 'client-work',
        );
        expect(apiBlankDescItem.statusLabel, 'Connecting');
        expect(apiBlankDescItem.accountSummary, 'Configured');

        final slackStrippedSettings = MessagingPlatform.fromJson({
          'id': 'slack',
          'name': 'Slack',
          'enabled': true,
          'configured': true,
          'gateway_running': true,
          'state': 'connected',
          'env_vars': [
            {'key': 'SLACK_BOT_TOKEN', 'required': true, 'is_set': true},
            {'key': 'SLACK_SIGNING_SECRET', 'required': false, 'is_set': false},
          ],
        }, includeSettings: false);
        expect(slackStrippedSettings.envVars, isEmpty);
        expect(slackStrippedSettings.configuredEnvCount, 1);
        final slackItem = AppConnectionItem.fromMessagingPlatform(
          slackStrippedSettings,
          profileName: 'client-work',
        );
        expect(slackItem.accountSummary, '1 credential configured');

        final relayManaged = MessagingPlatform.fromJson({
          'id': 'telegram',
          'name': 'Telegram',
          'enabled': false,
          'configured': true,
          'gateway_running': true,
          'state': 'disabled',
          'disabled_by_relay': true,
        }, includeSettings: false);
        final relayItem = AppConnectionItem.fromMessagingPlatform(
          relayManaged,
          profileName: 'client-work',
        );
        expect(relayItem.statusLabel, 'Managed by relay');
        expect(relayItem.accountSummary, 'Managed by relay');

        final unconfigured = MessagingPlatform.fromJson({
          'id': 'discord',
          'name': 'Discord',
          'enabled': false,
          'configured': false,
          'gateway_running': true,
          'state': 'disabled',
        }, includeSettings: false);
        final unconfiguredItem = AppConnectionItem.fromMessagingPlatform(
          unconfigured,
          profileName: 'client-work',
        );
        expect(unconfiguredItem.statusLabel, 'Not configured');
        expect(unconfiguredItem.accountSummary, 'Not configured');
      },
    );

    testWidgets(
      'Connections renders configured API server without contradictory Not configured subtitle',
      (tester) async {
        final fixture = _MessagingConnectionsFixture();
        final baseOverride = fixture.http.override!;
        fixture.http.override = (method, path, query, body) async {
          if (path == 'messaging/platforms' && method == 'GET') {
            return {
              'platforms': [
                {
                  'id': 'api_server',
                  'name': 'API server',
                  'description': 'OpenAI-compatible HTTP API server',
                  'enabled': true,
                  'configured': true,
                  'gateway_running': true,
                  'state': 'connecting',
                  'env_vars': [],
                },
                {
                  'id': 'slack',
                  'name': 'Slack',
                  'enabled': false,
                  'configured': false,
                  'gateway_running': true,
                  'state': 'disabled',
                  'env_vars': [],
                },
              ],
            };
          }
          return baseOverride(method, path, query, body);
        };
        final profile = fixture.http.server.profile('default');

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: AdminAppConnectionsPage(
                createSession: () => AppConnectionsSession(profile),
                createPairingSession: () => MessagingPairingSession(profile),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final card = find.byKey(
          const ValueKey('connection-messaging:api_server'),
        );
        expect(card, findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('API server')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.text('Connecting')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: card,
            matching: find.text('OpenAI-compatible HTTP API server'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.text('Not configured')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'maps every stock Hermes messaging platform state truthfully instead of defaulting to Connecting',
      () {
        MessagingPlatform make({
          required String state,
          bool enabled = true,
          bool configured = true,
          bool gatewayRunning = true,
          String? errorMessage,
          bool disabledByRelay = false,
          bool relayExclusive = false,
        }) => MessagingPlatform.fromJson({
          'id': 'api_server',
          'name': 'API server',
          'enabled': enabled,
          'configured': configured,
          'gateway_running': gatewayRunning,
          'state': state,
          'error_message': ?errorMessage,
          'disabled_by_relay': disabledByRelay,
          'relay_exclusive': relayExclusive,
          'env_vars': [
            {'key': 'API_SERVER_KEY', 'required': false, 'is_set': true},
          ],
        }, includeSettings: false);

        final cases = <(String, MessagingPlatform, String, AppConnectionStatusTone, bool, bool)>[
          (
            'connected',
            make(state: 'connected'),
            'Connected',
            AppConnectionStatusTone.ready,
            true,
            false,
          ),
          (
            'shared',
            make(state: 'shared'),
            'Shared listener',
            AppConnectionStatusTone.ready,
            true,
            false,
          ),
          (
            'connecting',
            make(state: 'connecting'),
            'Connecting',
            AppConnectionStatusTone.muted,
            false,
            false,
          ),
          (
            'retrying',
            make(
              state: 'retrying',
              errorMessage: 'The connection dropped; reconnecting',
            ),
            'Retrying',
            AppConnectionStatusTone.attention,
            false,
            true,
          ),
          (
            'pending_restart',
            make(state: 'pending_restart'),
            'Restart needed',
            AppConnectionStatusTone.attention,
            false,
            true,
          ),
          (
            'gateway_stopped',
            make(state: 'gateway_stopped', gatewayRunning: false),
            'Gateway stopped',
            AppConnectionStatusTone.attention,
            false,
            true,
          ),
          (
            'disconnected',
            make(state: 'disconnected'),
            'Disconnected',
            AppConnectionStatusTone.attention,
            false,
            true,
          ),
          (
            'paused',
            make(
              state: 'paused',
              errorMessage: 'auto-paused after repeated failures',
            ),
            'Paused',
            AppConnectionStatusTone.attention,
            false,
            true,
          ),
          (
            'unavailable',
            make(state: 'unavailable'),
            'Unavailable',
            AppConnectionStatusTone.attention,
            false,
            true,
          ),
          (
            'startup_failed',
            make(state: 'startup_failed', errorMessage: 'Port 8642 in use'),
            'Startup failed',
            AppConnectionStatusTone.error,
            false,
            true,
          ),
          (
            'fatal',
            make(state: 'fatal', errorMessage: 'No bot token configured'),
            'Error',
            AppConnectionStatusTone.error,
            false,
            true,
          ),
          (
            'error',
            make(state: 'error'),
            'Connection failed',
            AppConnectionStatusTone.error,
            false,
            true,
          ),
          (
            'failed',
            make(state: 'failed'),
            'Connection failed',
            AppConnectionStatusTone.error,
            false,
            true,
          ),
          (
            'disabled configured',
            make(state: 'disabled', enabled: false, configured: true),
            'Disabled',
            AppConnectionStatusTone.muted,
            false,
            false,
          ),
          (
            'disabled unconfigured',
            make(state: 'disabled', enabled: false, configured: false),
            'Not configured',
            AppConnectionStatusTone.muted,
            false,
            false,
          ),
          (
            'not_configured',
            make(state: 'not_configured', enabled: true, configured: false),
            'Not configured',
            AppConnectionStatusTone.muted,
            false,
            false,
          ),
          (
            'relay_exclusive',
            make(
              state: 'disabled',
              enabled: false,
              configured: false,
              relayExclusive: true,
            ),
            'Via Team Gateway',
            AppConnectionStatusTone.ready,
            true,
            false,
          ),
          (
            'disabled_by_relay',
            make(
              state: 'disabled',
              enabled: false,
              configured: true,
              disabledByRelay: true,
            ),
            'Managed by relay',
            AppConnectionStatusTone.muted,
            false,
            false,
          ),
          (
            'unknown future state',
            make(state: 'waiting_approval'),
            'Waiting approval',
            AppConnectionStatusTone.muted,
            false,
            false,
          ),
          (
            'empty state fallback stopped',
            make(state: '', gatewayRunning: false),
            'Gateway stopped',
            AppConnectionStatusTone.attention,
            false,
            true,
          ),
          (
            'empty state fallback running',
            make(state: '', gatewayRunning: true),
            'Connecting',
            AppConnectionStatusTone.muted,
            false,
            false,
          ),
        ];

        for (final (name, platform, expectedLabel, expectedTone, expectedConnected, expectedAttention)
            in cases) {
          expect(platform.statusLabel, expectedLabel, reason: name);
          final item = AppConnectionItem.fromMessagingPlatform(
            platform,
            profileName: 'client-work',
          );
          expect(item.statusLabel, expectedLabel, reason: '$name item label');
          expect(item.statusTone, expectedTone, reason: '$name item tone');
          expect(item.connected, expectedConnected, reason: '$name connected');
          expect(
            item.needsAttention,
            expectedAttention,
            reason: '$name needsAttention',
          );
        }

        // Error/reason message surfaces in accountSummary without overflowing the pill.
        final startupFailed = AppConnectionItem.fromMessagingPlatform(
          make(state: 'startup_failed', errorMessage: 'Port 8642 in use'),
          profileName: 'client-work',
        );
        expect(startupFailed.statusLabel, 'Startup failed');
        expect(
          startupFailed.accountSummary,
          '1 credential configured · Port 8642 in use',
        );
        final retrying = AppConnectionItem.fromMessagingPlatform(
          make(
            state: 'retrying',
            errorMessage: 'The connection dropped; reconnecting',
          ),
          profileName: 'client-work',
        );
        expect(retrying.statusLabel, 'Retrying');
        expect(
          retrying.accountSummary,
          '1 credential configured · The connection dropped; reconnecting',
        );
      },
    );

    testWidgets(
      'Connections renders pending_restart API server as Restart needed under Needs attention instead of Connecting',
      (tester) async {
        final fixture = _MessagingConnectionsFixture();
        final baseOverride = fixture.http.override!;
        fixture.http.override = (method, path, query, body) async {
          if (path == 'messaging/platforms' && method == 'GET') {
            return {
              'platforms': [
                {
                  'id': 'api_server',
                  'name': 'API server',
                  'description':
                      'Expose Hermes as an OpenAI-compatible HTTP API for tools like Open WebUI.',
                  'enabled': true,
                  'configured': true,
                  'gateway_running': true,
                  'state': 'pending_restart',
                  'env_vars': [
                    {'key': 'API_SERVER_ENABLED', 'required': false, 'is_set': true},
                    {'key': 'API_SERVER_KEY', 'required': false, 'is_set': true},
                    {'key': 'API_SERVER_PORT', 'required': false, 'is_set': true},
                    {'key': 'API_SERVER_HOST', 'required': false, 'is_set': true},
                  ],
                },
              ],
            };
          }
          return baseOverride(method, path, query, body);
        };
        final profile = fixture.http.server.profile('client-work');

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: AdminAppConnectionsPage(
                createSession: () => AppConnectionsSession(profile),
                createPairingSession: () => MessagingPairingSession(profile),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final card = find.byKey(
          const ValueKey('connection-messaging:api_server'),
        );
        expect(card, findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('Restart needed')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.text('Connecting')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: card,
            matching: find.text('4 credentials configured'),
          ),
          findsOneWidget,
        );
        expect(find.text('Needs attention'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AdminMessagingPlatformPage opened from profileConnectionsPage preserves profile switching and reloads the selected profile',
      (tester) async {
        final fixture = _MessagingConnectionsFixture();
        final baseOverride = fixture.http.override!;
        fixture.http.override = (method, path, query, body) async {
          if (path == 'profiles') {
            return {
              'profiles': [
                {'name': 'default', 'is_default': true, 'display_name': 'Default'},
                {
                  'name': 'client-work',
                  'is_default': false,
                  'display_name': 'client-work',
                },
              ],
            };
          }
          if (path == 'credentials/pool') return {'providers': []};
          if (path == 'config') {
            return {
              'auth': {'inherit_default_logins': true},
            };
          }
          if (path == 'messaging/platforms' && method == 'GET') {
            final profileName = query['profile'] ?? 'default';
            return {
              'platforms': [
                {
                  'id': 'api_server',
                  'name': 'API server',
                  'description': 'OpenAI-compatible HTTP API',
                  'enabled': profileName == 'client-work',
                  'configured': true,
                  'gateway_running': true,
                  'state': profileName == 'client-work'
                      ? 'pending_restart'
                      : 'disabled',
                  'env_vars': [
                    {
                      'key': 'API_SERVER_PORT',
                      'required': false,
                      'is_set': true,
                      'is_password': false,
                      'redacted_value': profileName == 'client-work'
                          ? '8643'
                          : '8642',
                      'value': null,
                      'prompt': 'API server port',
                    },
                  ],
                },
              ],
            };
          }
          return baseOverride(method, path, query, body);
        };

        final status = ServerConnectionStatus('Claw');
        addTearDown(status.dispose);
        final nav = WorkspaceProfileNavigation();
        addTearDown(nav.dispose);
        WorkspacePickerMode? requestedMode;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: ServerConnectionScope(
              status: status,
              profileNavigation: nav,
              onPickWorkspace: (_, {required mode}) {
                requestedMode = mode;
                unawaited(nav.switchTo('client-work', () async => true));
              },
              child: StudioLoadingFrame(
                child: profileConnectionsPage(
                  fixture.http.server.profile('default'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open API server detail from Connections.
        await tester.tap(
          find.byKey(const ValueKey('connection-messaging:api_server')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AdminMessagingPlatformPage), findsOneWidget);
        expect(find.text('Claw / default'), findsOneWidget);
        expect(find.text('Disabled'), findsOneWidget);

        // Tap the header scope picker: it must include profiles (not connections-only).
        await tester.tap(find.byKey(const ValueKey('workspace-picker-target')));
        await tester.pumpAndSettle();
        expect(requestedMode, WorkspacePickerMode.connectionAndProfile);

        // After selecting client-work, the page rebuilds with client-work's session.
        expect(find.text('Claw / client-work'), findsOneWidget);
        expect(find.text('Restart needed'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AdminMessagingPlatformPage honors is_password and reports when cleared keys remain set in Hermes server environment',
      (tester) async {
        final fixture = _MessagingConnectionsFixture();
        final baseOverride = fixture.http.override!;
        var clearPersistsInReadback = false;
        List<dynamic>? lastClearEnv;
        fixture.http.override = (method, path, query, body) async {
          if (path == 'messaging/platforms' && method == 'GET') {
            return {
              'platforms': [
                {
                  'id': 'api_server',
                  'name': 'API server',
                  'enabled': false,
                  'configured': true,
                  'gateway_running': true,
                  'state': 'disabled',
                  'env_vars': [
                    {
                      'key': 'API_SERVER_PORT',
                      'required': false,
                      'is_set': !clearPersistsInReadback,
                      'is_password': false,
                      'redacted_value': clearPersistsInReadback ? null : '8642',
                      'value': null,
                      'prompt': 'API server port',
                    },
                    {
                      'key': 'API_SERVER_KEY',
                      'required': false,
                      'is_set': !clearPersistsInReadback,
                      'is_password': true,
                      'redacted_value': clearPersistsInReadback
                          ? null
                          : 'abcd...1234',
                      'value': null,
                      'prompt': 'API server auth key',
                    },
                  ],
                },
              ],
            };
          }
          if (path == 'messaging/platforms/api_server' && method == 'PUT') {
            lastClearEnv = body?['clear_env'] as List<dynamic>?;
            return {'ok': true, 'platform': 'api_server', 'hot_served': true};
          }
          return baseOverride(method, path, query, body);
        };

        final session = MessagingPlatformsSession(
          fixture.http.server.profile('default'),
        );
        addTearDown(session.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: AdminMessagingPlatformPage(
                session: session,
                platformId: 'api_server',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Non-password port field omits obscure eye icon, while secret key shows it.
        expect(find.byTooltip('Show API server port'), findsNothing);
        expect(find.byTooltip('Show API server auth key'), findsOneWidget);

        // Clear API server port -> server keeps reporting it set (e.g. default os.environ).
        await tester.tap(find.byTooltip('Clear API server port'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Save changes'));
        await tester.pumpAndSettle();

        expect(lastClearEnv, ['API_SERVER_PORT']);
        expect(
          find.textContaining('Hermes still reports API server port set'),
          findsOneWidget,
        );

        // When readback confirms removal, notice stays clean and trash icon disappears.
        clearPersistsInReadback = true;
        await tester.tap(find.byTooltip('Clear API server port'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Save changes'));
        await tester.pumpAndSettle();

        expect(
          find.text('Saved and applied to the running gateway.'),
          findsOneWidget,
        );
        expect(find.byTooltip('Clear API server port'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
