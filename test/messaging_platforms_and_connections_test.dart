import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/messaging_platforms.dart';
import 'package:wing/core/screens/administration/admin_app_connections_page.dart';
import 'package:wing/core/screens/administration/admin_messaging_platform_page.dart';
import 'package:wing/core/services/app_connections_session.dart';
import 'package:wing/core/services/operator_tools_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/selection_viewport.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import 'support/administration_fixture.dart';

class _MessagingConnectionsFixture {
  final http = AdministrationFixture('Claw');
  Map<String, dynamic>? lastPutBody;
  String? lastTestedPlatform;
  bool telegramEnabled = true;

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
                  'value': '12345',
                  'description': 'Comma-separated user IDs',
                  'prompt': 'Allowed users',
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
        await tester.tap(find.text('Messaging (1)'));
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

        // Run live 1-tap Test connection.
        await tester.tap(find.byKey(const ValueKey('messaging-platform-test-button')));
        await tester.pumpAndSettle();
        expect(fixture.lastTestedPlatform, 'telegram');
        expect(
          find.textContaining('Restricted to configured allowlist'),
          findsOneWidget,
        );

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
  });
}
