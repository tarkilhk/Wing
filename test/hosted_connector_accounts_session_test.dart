import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/hosted_connector_accounts.dart';
import 'package:wing/core/screens/administration/admin_hosted_connector_accounts_page.dart';
import 'package:wing/core/services/hosted_connector_accounts_session.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/hosted_connection_request_panel.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'support/hosted_connector_fixture.dart';

void main() {
  late HostedConnectorFixture fixture;
  late HostedConnectorAccountsSession session;
  setUp(() {
    fixture = HostedConnectorFixture();
    session = HostedConnectorAccountsSession(
      fixture.server.profile('personal'),
    );
  });
  tearDown(() {
    session.dispose();
  });

  test(
    'catalog reads do not mint identity; rename captures exact account and profile',
    () async {
      await session.refresh();
      expect(fixture.calls.map((call) => call.$1), [
        'connectors.catalog',
        'connectors.accounts',
      ]);
      expect(
        await session.rename(session.accounts.first, 'work-calendar'),
        isTrue,
      );
      final call = fixture.calls.singleWhere(
        (call) => call.$1 == 'connectors.accounts.rename',
      );
      expect(call.$2, {
        'profile': 'personal',
        'connection_id': 'work-id',
        'alias': 'work-calendar',
      });
      expect(session.accounts.map((row) => row.alias), [
        'work-calendar',
        'personal',
      ]);
    },
  );
  test(
    'reconnect binds exact existing ID without creating alias; old snapshots cannot regress',
    () async {
      await session.refresh();
      expect(
        await session.connect(
          session.catalog.single,
          reconnect: session.accounts.last,
        ),
        isTrue,
      );
      final call = fixture.calls.singleWhere(
        (call) => call.$1 == 'connectors.connect',
      );
      expect(call.$2, {
        'profile': 'personal',
        'owner': {'type': 'account'},
        'connectors': ['calendar'],
        'reconnect': true,
        'connection_id': 'personal-id',
      });
      fixture.sequence = 0;
      await session.checkAuthorization();
      expect(session.operation!.sequence, 1);
      fixture.sequence = 2;
      fixture.settled = true;
      await session.checkAuthorization();
      expect(session.operation!.settled, isTrue);
    },
  );
  test(
    'uncertain mutation blocks repeated writes until explicit observation',
    () async {
      await session.refresh();
      final account = session.accounts.first;
      fixture.failMutation = true;
      expect(await session.rename(account, 'new-name'), isFalse);
      expect(session.canMutate, isFalse);
      expect(await session.rename(account, 'new-name'), isFalse);
      expect(
        fixture.calls.where((call) => call.$1 == 'connectors.accounts.rename'),
        hasLength(1),
      );
      fixture.failMutation = false;
      await session.refresh();
      expect(session.canMutate, isTrue);
      expect(session.accounts.first.alias, 'work');
    },
  );
  for (final operation in ['rename', 'remove']) {
    test(
      '$operation acknowledgement requires matching account readback',
      () async {
        await session.refresh();
        final account = session.accounts.first;
        final before = [
          for (final row in fixture.accounts) Map<String, dynamic>.of(row),
        ];
        fixture.rpcOverride = (method, params) async {
          if (method == 'connectors.accounts') return {'accounts': before};
          return fixture.rpc(method, params);
        };
        final confirmed = operation == 'rename'
            ? await session.rename(account, 'new-name')
            : await session.remove(account);
        expect(confirmed, isFalse);
        expect(session.error, contains('could not be confirmed'));
        expect(session.accounts.first.alias, 'work');
        expect(session.canMutate, isFalse);
        expect(
          fixture.calls.where(
            (call) => call.$1 == 'connectors.accounts.$operation',
          ),
          hasLength(1),
        );
        fixture.rpcOverride = fixture.rpc;
        await session.refresh();
        expect(session.canMutate, isTrue);
        expect(
          session.accounts.any(
            (row) => row.id == account.id && row.alias == 'work',
          ),
          isFalse,
        );
      },
    );
  }

  test('disposal during held profile preflight never dispatches', () async {
    await session.refresh();
    final gate = Completer<Map<String, dynamic>>();
    final entered = Completer<void>();
    fixture.override = (method, path, query, body) async {
      if (path == 'profiles') {
        entered.complete();
        return gate.future;
      }
      return {'current': 'personal'};
    };
    final pending = session.remove(session.accounts.first);
    await entered.future;
    session.dispose();
    gate.complete({
      'profiles': [
        {'name': 'personal'},
      ],
    });
    expect(await pending, isFalse);
    expect(
      fixture.calls.where((call) => call.$1 == 'connectors.accounts.remove'),
      isEmpty,
    );
  });
  test('malicious sign-in schemes are never exposed as launchable links', () {
    final operation = fixture.operation();
    (operation['targets'] as List).first['connect_url'] = 'javascript:alert(1)';
    expect(
      HostedConnectionOperation.fromJson(operation).targets.single.connectUrl,
      isNull,
    );
  });
  test(
    'known alias rejection keeps the editable account usable without a refresh gate',
    () async {
      await session.refresh();
      fixture.rpcOverride = (method, params) async {
        if (method == 'connectors.accounts.rename') {
          throw JsonRpcError(
            method,
            'That name is already used.',
            reason: 'ALIAS_TAKEN',
          );
        }
        return fixture.rpc(method, params);
      };
      expect(await session.rename(session.accounts.first, 'personal'), isFalse);
      expect(session.canMutate, isTrue);
      expect(session.error, contains('Choose another name'));
      fixture.rpcOverride = fixture.rpc;
      expect(await session.rename(session.accounts.first, 'work-new'), isTrue);
    },
  );

  group('U03: in-chat MCP disable/remove, update diff, and tool_count', () {
    test(
      'parses previous_target, update, tool_count, disabled, removed, hint and exposes disable/remove steps',
      () {
        final disableTarget = HostedConnectionTarget.fromJson({
          'name': 'github',
          'kind': 'mcp',
          'action': 'disable',
          'state': 'pending',
          'hint': 'Disables tools for this profile only.',
        });
        expect(disableTarget.step, HostedConnectionStep.enable);
        expect(disableTarget.statusLabel, 'Approval required to disable');
        expect(disableTarget.canSkip, isTrue);
        expect(disableTarget.hint, 'Disables tools for this profile only.');

        final removeTarget = HostedConnectionTarget.fromJson({
          'name': 'legacy-mcp',
          'kind': 'mcp',
          'action': 'remove',
          'state': 'pending',
        });
        expect(removeTarget.step, HostedConnectionStep.enable);
        expect(removeTarget.isDestructiveAction, isTrue);
        expect(removeTarget.statusLabel, 'Approval required to remove');

        final updateTarget = HostedConnectionTarget.fromJson({
          'name': 'docs',
          'kind': 'mcp',
          'action': 'install',
          'state': 'pending',
          'update': true,
          'launch': {
            'kind': 'remote',
            'target': 'https://new.example.test/mcp',
            'previous_target': 'https://old.example.test/mcp',
          },
        });
        expect(updateTarget.update, isTrue);
        expect(
          updateTarget.launch?.previousTarget,
          'https://old.example.test/mcp',
        );
        expect(updateTarget.step, HostedConnectionStep.install);
        expect(updateTarget.statusLabel, 'Approval required to update');

        final settledUpdated = HostedConnectionTarget.fromJson({
          'name': 'docs',
          'kind': 'mcp',
          'action': 'install',
          'state': 'connected',
          'update': true,
          'tool_count': 5,
        });
        expect(settledUpdated.statusLabel, 'Updated · 5 tools');

        final settledDisabled = HostedConnectionTarget.fromJson({
          'name': 'github',
          'kind': 'mcp',
          'action': 'disable',
          'state': 'connected',
          'disabled': true,
        });
        expect(settledDisabled.statusLabel, 'Disabled');

        final settledRemoved = HostedConnectionTarget.fromJson({
          'name': 'legacy-mcp',
          'kind': 'mcp',
          'action': 'remove',
          'state': 'connected',
          'removed': true,
        });
        expect(settledRemoved.statusLabel, 'Removed');
      },
    );

    testWidgets(
      'HostedConnectionRequestPanel renders disable/remove actions, old->new update diff, and settled counts',
      (tester) async {
        final responded = <(String, bool)>[];
        final pendingOp = HostedConnectionOperation.fromJson({
          'op_id': 'mcp-u03',
          'seq': 1,
          'deadline_at': 2000000000,
          'settled': false,
          'targets': [
            {
              'name': 'docs',
              'kind': 'mcp',
              'action': 'install',
              'state': 'pending',
              'update': true,
              'hint': 'Switching endpoint URL.',
              'launch': {
                'kind': 'remote',
                'target': 'https://new.example.test/mcp',
                'previous_target': 'https://old.example.test/mcp',
              },
            },
            {
              'name': 'github',
              'kind': 'mcp',
              'action': 'disable',
              'state': 'pending',
            },
            {
              'name': 'legacy-mcp',
              'kind': 'mcp',
              'action': 'remove',
              'state': 'pending',
            },
          ],
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: HostedConnectionRequestPanel(
                  operation: pendingOp,
                  canContinue: true,
                  canRefresh: true,
                  working: false,
                  onContinue: () async {},
                  onRefresh: () async {},
                  onOpenAccounts: () {},
                  onAuthorize: (_) async {},
                  onRespond: (target, {required skip, required credentials}) async {
                    responded.add((target.name, skip));
                  },
                ),
              ),
            ),
          ),
        );

        expect(find.text('Previous target'), findsOneWidget);
        expect(find.text('https://old.example.test/mcp'), findsOneWidget);
        expect(find.text('New target'), findsOneWidget);
        expect(find.text('https://new.example.test/mcp'), findsOneWidget);
        expect(find.text('Switching endpoint URL.'), findsOneWidget);
        expect(find.byTooltip('Update docs'), findsOneWidget);
        expect(find.byTooltip('Disable github'), findsOneWidget);
        expect(find.byTooltip('Remove legacy-mcp'), findsOneWidget);

        await tester.tap(find.byTooltip('Disable github'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Remove legacy-mcp'));
        await tester.pumpAndSettle();
        expect(responded, [('github', false), ('legacy-mcp', false)]);

        final settledOp = HostedConnectionOperation.fromJson({
          'op_id': 'mcp-u03',
          'seq': 2,
          'deadline_at': 2000000000,
          'settled': true,
          'targets': [
            {
              'name': 'docs',
              'kind': 'mcp',
              'action': 'install',
              'state': 'connected',
              'update': true,
              'tool_count': 4,
            },
            {
              'name': 'github',
              'kind': 'mcp',
              'action': 'disable',
              'state': 'connected',
              'disabled': true,
            },
            {
              'name': 'legacy-mcp',
              'kind': 'mcp',
              'action': 'remove',
              'state': 'connected',
              'removed': true,
            },
          ],
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: SingleChildScrollView(
                child: HostedConnectionRequestPanel(
                  operation: settledOp,
                  canContinue: false,
                  canRefresh: false,
                  working: false,
                  onContinue: () async {},
                  onRefresh: () async {},
                  onOpenAccounts: () {},
                  onAuthorize: (_) async {},
                  onRespond: (_, {required skip, required credentials}) async {},
                ),
              ),
            ),
          ),
        );
        expect(find.text('Updated · 4 tools'), findsOneWidget);
        expect(find.text('Disabled'), findsOneWidget);
        expect(find.text('Removed'), findsOneWidget);
      },
    );
  });

  group('U19: in-chat plugin/skill catalog cards', () {
    testWidgets(
      'parses catalog metadata, installs/skips rows, and skips remaining per row',
      (tester) async {
        final responded = <(String, bool)>[];
        final op = HostedConnectionOperation.fromJson({
          'op_id': 'catalog-1',
          'seq': 1,
          'deadline_at': 2000000000,
          'settled': false,
          'targets': [
            {
              'name': 'linear-plugin',
              'kind': 'plugin',
              'action': 'install',
              'state': 'pending',
              'display': 'Linear Integration',
              'description': 'Manage Linear issues and cycles.',
              'tier': 'verified',
              'scan': {
                'status': 'passed',
                'summary': 'No security issues found.',
              },
              'requires_hermes': '>=1.1.0',
              'already_installed': false,
            },
            {
              'name': 'triage-skill',
              'kind': 'skill',
              'action': 'install',
              'state': 'pending',
              'display': 'Issue Triage',
              'description': 'Triage incoming bug reports.',
              'tier': 'community',
              'scan': {
                'status': 'warnings',
                'summary': 'Uses shell commands.',
              },
            },
          ],
        });

        expect(op.targets.first.title, 'Linear Integration');
        expect(op.targets.first.step, HostedConnectionStep.install);
        expect(op.targets.first.canSkip, isTrue);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: HostedConnectionRequestPanel(
                  operation: op,
                  canContinue: true,
                  canRefresh: true,
                  working: false,
                  onContinue: () async {},
                  onRefresh: () async {},
                  onOpenAccounts: () {},
                  onAuthorize: (_) async {},
                  onRespond: (target, {required skip, required credentials}) async {
                    responded.add((target.name, skip));
                  },
                ),
              ),
            ),
          ),
        );

        expect(find.text('Install from catalog'), findsOneWidget);
        expect(find.text('Linear Integration'), findsOneWidget);
        expect(find.text('Manage Linear issues and cycles.'), findsOneWidget);
        expect(
          find.text('Plugin · Verified · Scan passed · Requires Hermes >=1.1.0'),
          findsOneWidget,
        );
        expect(find.text('No security issues found.'), findsOneWidget);
        expect(find.text('Issue Triage'), findsOneWidget);

        await tester.tap(find.byTooltip('Install Linear Integration'));
        await tester.pumpAndSettle();
        expect(responded, [('linear-plugin', false)]);

        responded.clear();
        await tester.tap(find.byTooltip('Skip remaining'));
        await tester.pumpAndSettle();
        expect(responded, [
          ('linear-plugin', true),
          ('triage-skill', true),
        ]);
      },
    );
  });

  group('U16: per-agent connector enable/disable policy', () {
    test(
      'overlapping older full-list read cannot overwrite newer reconciled connector policy state',
      () async {
        final profile = fixture.server.profile('personal');
        final staleListGate = Completer<Map<String, dynamic>>();
        final stalePolicyGate = Completer<Map<String, dynamic>>();
        var listReads = 0;
        var policyReads = 0;

        fixture.rpcOverride = (method, params) async {
          switch (method) {
            case 'connectors.list':
              listReads++;
              if (listReads == 1) return staleListGate.future;
              return {
                'available': true,
                'connectors': [
                  {
                    'connector': 'calendar',
                    'enabled': false,
                    'connected': true,
                    'connection_status': 'active',
                    'status_reason': null,
                    'gateway_disabled_tools': <String>[],
                  },
                ],
              };
            case 'connectors.policy.get':
              policyReads++;
              if (policyReads == 1) return stalePolicyGate.future;
              return {
                'layers': [
                  {
                    'kind': 'member',
                    'revision': 'rev-new',
                    'body': {'mode': 'unrestricted'},
                  },
                ],
                'effective': {
                  'version': 1,
                  'revision': 'rev-new',
                  'issued_at_ms': 1700000001000,
                  'mode': 'unrestricted',
                },
              };
            case 'connectors.policy.set':
              throw JsonRpcError(
                method,
                'Connector policy changed.',
                reason: 'POLICY_CONFLICT',
              );
            default:
              return fixture.rpc(method, params);
          }
        };

        // Start an older full-list + policy read and hold it in flight.
        final olderListRead = profile.readHostedConnectorList();
        final olderPolicyRead = profile.readHostedConnectorPolicy();

        // While held, a toggle hits POLICY_CONFLICT and reconciles newer state.
        final outcome = await profile.toggleHostedConnectorWithReconcile(
          'calendar',
          enabled: false,
          currentPolicy: HostedConnectorPolicy(
            revision: 'rev-old',
            effectiveMode: 'unrestricted',
          ),
        );
        expect(outcome.conflict, isTrue);
        expect(outcome.reconciled, isTrue);
        expect(profile.cachedHostedConnectorPolicy?.revision, 'rev-new');
        expect(profile.cachedHostedConnectorStatuses?['calendar']?.enabled, isFalse);

        // Now complete the older held reads with stale data — they must not win.
        staleListGate.complete({
          'available': true,
          'connectors': [
            {
              'connector': 'calendar',
              'enabled': true,
              'connected': true,
              'connection_status': 'active',
              'status_reason': null,
              'gateway_disabled_tools': <String>[],
            },
          ],
        });
        stalePolicyGate.complete({
          'layers': [
            {
              'kind': 'member',
              'revision': 'rev-old',
              'body': {'mode': 'unrestricted'},
            },
          ],
          'effective': {
            'version': 1,
            'revision': 'rev-old',
            'issued_at_ms': 1700000000000,
            'mode': 'unrestricted',
          },
        });
        await Future.wait([olderListRead, olderPolicyRead]);

        expect(profile.cachedHostedConnectorPolicy?.revision, 'rev-new');
        expect(profile.cachedHostedConnectorStatuses?['calendar']?.enabled, isFalse);
      },
    );
  });

  group('Hosted connector operation card outcomes and recovery', () {
    test(
      'not_connected and failed operations never report in-progress or complete and stop polling',
      () async {
        await session.refresh();
        final baseRpc = fixture.rpc;
        fixture.rpcOverride = (method, params) async {
          if (method == 'connectors.connect') {
            return {
              'op_id': 'reconnect-not-connected',
              'seq': 1,
              'deadline_at': 2000000000,
              'settled': false,
              'targets': [
                {
                  'name': 'calendar',
                  'kind': 'connector',
                  'action': 'authorize',
                  'state': 'not_connected',
                  'detail': 'That account is not connected here.',
                  'connect_url': null,
                },
              ],
            };
          }
          return baseRpc(method, params);
        };

        expect(
          await session.connect(
            session.catalog.single,
            reconnect: session.accounts.first,
          ),
          isTrue,
        );
        final op = session.operation!;
        expect(op.outcome, HostedOperationOutcome.attention);
        expect(op.needsPolling, isFalse);
        expect(op.accountCardTitle, 'Could not authorize');
        expect(
          op.accountRecoveryGuidance,
          'Remove the old entry below and connect a new account.',
        );

        // checkAuthorization does not poll a non-in-flight operation.
        await session.checkAuthorization();
        expect(
          fixture.calls.where(
            (call) => call.$1 == 'connectors.operation.status',
          ),
          isEmpty,
        );

        // Removing the stale account clears the non-polling operation card.
        expect(await session.remove(session.accounts.first), isTrue);
        expect(session.operation, isNull);

        // A settled failed operation never reports Authorization complete.
        final settledFailed = HostedConnectionOperation.fromJson({
          'op_id': 'op-failed',
          'seq': 2,
          'deadline_at': 2000000000,
          'settled': true,
          'targets': [
            {
              'name': 'gmail',
              'kind': 'connector',
              'action': 'authorize',
              'state': 'failed',
              'detail': 'OAuth handshake failed.',
            },
          ],
        });
        expect(settledFailed.outcome, HostedOperationOutcome.failed);
        expect(settledFailed.needsPolling, isFalse);
        expect(settledFailed.accountCardTitle, 'Authorization failed');
        expect(settledFailed.accountRecoveryGuidance, isNotNull);
      },
    );

    testWidgets(
      'AdminHostedConnectorAccountsPage shows truthful failure guidance and Dismiss across themes and 2x text',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        for (final brightness in Brightness.values) {
          for (final scale in [1.0, 2.0]) {
            final pageFixture = HostedConnectorFixture();
            pageFixture.accounts
              ..clear()
              ..add({
                'connection_id': 'gmail-1',
                'connector': 'calendar',
                'label': 'calendar_areca-tother',
                'alias': null,
                'status': 'expired',
                'status_reason': 'Authorization expired — reconnect.',
                'active': false,
                'disabled': false,
              });
            final baseRpc = pageFixture.rpc;
            pageFixture.rpcOverride = (method, params) async {
              if (method == 'connectors.connect') {
                return {
                  'op_id': 'op-not-connected',
                  'seq': 1,
                  'deadline_at': 2000000000,
                  'settled': false,
                  'targets': [
                    {
                      'name': 'calendar',
                      'kind': 'connector',
                      'action': 'authorize',
                      'state': 'not_connected',
                      'detail': 'That account is not connected here.',
                      'connect_url': null,
                    },
                  ],
                };
              }
              return baseRpc(method, params);
            };

            final profile = pageFixture.server.profile('personal');
            await tester.pumpWidget(
              MaterialApp(
                theme: wingTheme(brightness),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: StudioLoadingFrame(
                  child: AdminHostedConnectorAccountsPage(
                    profile: profile,
                    focusedSlug: 'calendar',
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            final reconnectButton = find.byTooltip(
              'Reconnect calendar_areca-tother',
            );
            await tester.scrollUntilVisible(
              reconnectButton,
              160,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
            await tester.tap(reconnectButton);
            await tester.pumpAndSettle();

            final dismissButton = find.byKey(
              const ValueKey('hosted-connector-dismiss-operation'),
            );
            await tester.scrollUntilVisible(
              dismissButton,
              -160,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();

            expect(find.text('Could not authorize'), findsOneWidget);
            expect(find.text('Authorization in progress'), findsNothing);
            expect(find.text('Authorization complete'), findsNothing);
            expect(
              find.text('That account is not connected here.'),
              findsOneWidget,
            );
            expect(
              find.text('Remove the old entry below and connect a new account.'),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('hosted-connector-check-authorization')),
              findsNothing,
            );

            expect(dismissButton, findsOneWidget);
            await tester.tap(dismissButton);
            await tester.pumpAndSettle();

            expect(find.text('Could not authorize'), findsNothing);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          }
        }
      },
    );
  });
}
