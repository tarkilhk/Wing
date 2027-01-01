import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/gateway_restart_status.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/operator_tools.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/screens/administration/admin_operator_panels.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/connection_manager.dart'
    show DashboardHttpException;
import 'package:wing/core/services/operator_tools_session.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/selection_viewport.dart';
import 'package:wing/core/widgets/studio_form_actions.dart';

AdministrationRepository _buildRepo({
  required AdministrationRequest onRequest,
  required AdministrationMutation onMutation,
  VoidCallback? onClose,
}) => AdministrationRepository(
  connectionId: 'conn-1',
  connectionIdentity: 'https://hermes.example',
  connectionLabel: 'Home Hermes',
  request: onRequest,
  settingsWrite: (_, _, _, _) async => const {'ok': true},
  ownedMutation: onMutation,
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
  close: onClose,
);

Widget _themedHost({
  required Widget child,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
  Size surfaceSize = const Size(390, 800),
}) => MaterialApp(
  theme: wingTheme(brightness),
  home: MediaQuery(
    data: MediaQueryData(
      size: surfaceSize,
      textScaler: TextScaler.linear(textScale),
    ),
    child: Scaffold(body: child),
  ),
);

void main() {
  group('Operator tools models', () {
    test('GatewayLifecycleSnapshot parses stock /api/status payload', () {
      final snap = GatewayLifecycleSnapshot.fromJson({
        'gateway_running': true,
        'gateway_state': 'running',
        'gateway_busy': true,
        'active_agents': 3,
        'active_sessions': 5,
        'gateway_shared_with': ['default', 'work'],
      });
      expect(snap.running, isTrue);
      expect(snap.stateLabel, 'running');
      expect(snap.busy, isTrue);
      expect(snap.displayState, 'Busy');
      expect(snap.activeAgents, 3);
      expect(snap.activeSessions, 5);
      expect(snap.sharedWith, ['default', 'work']);
      expect(() => snap.sharedWith.add('x'), throwsUnsupportedError);
    });

    test('CheckpointsStorageSummary totals files and formats bytes', () {
      final summary = CheckpointsStorageSummary.fromJson({
        'sessions': [
          {'session': 'sess-1', 'files': 4, 'bytes': 512 * 1024},
          {'session': 'sess-2', 'files': 6, 'bytes': 2 * 1024 * 1024},
        ],
        'total_bytes': (2 * 1024 * 1024) + (512 * 1024),
      });
      expect(summary.sessionCount, 2);
      expect(summary.totalFiles, 10);
      expect(summary.totalBytes, 2621440);
      expect(summary.formatBytes, '2.5 MB');
      expect(CheckpointsStorageSummary.formatByteCount(0), '0 B');
      expect(CheckpointsStorageSummary.formatByteCount(640), '640 B');
      expect(CheckpointsStorageSummary.formatByteCount(2048), '2.0 KB');
      expect(
        CheckpointsStorageSummary.formatByteCount(3 * 1024 * 1024 * 1024),
        '3.0 GB',
      );
    });

    test('PairingSnapshot parses stock request_id, user_name, and epoch', () {
      final snapshot = PairingSnapshot.fromJson({
        'pending': [
          {
            'platform': 'Telegram',
            'request_id': '0123456789abcdef',
            'user_id': '4242',
            'user_name': 'Alice',
            'age_minutes': 7,
          },
        ],
        'approved': [
          {
            'platform': 'discord',
            'user_id': '9999',
            'user_name': 'Bob',
            'approved_at': 1760000000.5,
          },
        ],
      });
      expect(snapshot.pending, hasLength(1));
      expect(snapshot.pending.first.id, '0123456789abcdef');
      expect(snapshot.pending.first.platform, 'telegram');
      expect(snapshot.pending.first.username, 'Alice');
      expect(snapshot.pending.first.ageMinutes, 7);
      expect(snapshot.approved, hasLength(1));
      expect(snapshot.approved.first.username, 'Bob');
      expect(snapshot.approved.first.approvedAt, isNotNull);
    });

    test(
      'CredentialPoolSnapshot parses stock providers[] with 1-based indices',
      () {
        final snapshot = CredentialPoolSnapshot.fromJson({
          'providers': [
            {
              'provider': 'openai',
              'entries': [
                {
                  'index': 1,
                  'id': 'a1b2c3',
                  'label': 'Primary',
                  'token_preview': 'sk-proj...9xyz',
                  'priority': 0,
                  'last_status': 'ok',
                  'request_count': 12,
                  'auth_type': 'api_key',
                  'source': 'manual',
                },
              ],
            },
          ],
        });
        expect(snapshot.entries, hasLength(1));
        final entry = snapshot.entries.first;
        expect(entry.provider, 'openai');
        expect(entry.index, 1);
        expect(entry.label, 'Primary');
        expect(entry.keyPreview, 'sk-proj...9xyz');
        expect(entry.requestCount, 12);
        expect(entry.lastStatus, 'ok');
        expect(snapshot.providers, ['openai']);
      },
    );

    test('ProfileArchiveExportResult copies bytes immutably', () {
      final raw = Uint8List.fromList([0x50, 0x4b, 0x03, 0x04]);
      final result = ProfileArchiveExportResult(
        filename: 'backup.zip',
        bytes: raw,
      );
      raw[0] = 0x00;
      expect(result.bytes.first, 0x50);
      expect(() => result.bytes[0] = 1, throwsUnsupportedError);
    });
  });

  group('HealthOperatorToolsSession', () {
    test(
      'refreshes status and checkpoints independently on partial failure',
      () async {
        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'status') {
              return {
                'gateway_running': true,
                'gateway_state': 'running',
                'gateway_busy': false,
                'active_agents': 2,
                'active_sessions': 4,
              };
            }
            if (endpoint == 'ops/checkpoints') {
              throw const DashboardHttpException(500, 'ops/checkpoints');
            }
            throw StateError('Unexpected $endpoint');
          },
          onMutation: (_, _, _, _, _, _) async => const {'ok': true},
        );
        final session = HealthOperatorToolsSession(repo);
        await session.refresh();

        expect(session.gateway, isNotNull);
        expect(session.gateway!.running, isTrue);
        expect(session.gateway!.activeAgents, 2);
        expect(session.gatewayError, isNull);
        expect(session.checkpoints, isNull);
        expect(session.checkpointsError, isNotNull);

        session.dispose();
        repo.close();
      },
    );

    test(
      '409 stop refusal sets interrupt confirmation banner then forces stop',
      () async {
        final mutations = <(String, Map<String, String>)>[];
        var gatewayRunning = true;
        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'status') {
              return {
                'gateway_running': gatewayRunning,
                'gateway_state': gatewayRunning ? 'running' : 'stopped',
                'gateway_busy': gatewayRunning,
                'active_agents': gatewayRunning ? 1 : 0,
                'active_sessions': gatewayRunning ? 1 : 0,
              };
            }
            return {'sessions': const [], 'total_bytes': 0};
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                mutations.add((endpoint, Map<String, String>.from(query)));
                if (endpoint == 'gateway/stop' &&
                    query['interrupt'] != 'true') {
                  throw const DashboardHttpException(
                    409,
                    'gateway/stop',
                    responseDetail:
                        '1 live session active. Retry with POST /api/gateway/stop?interrupt=true',
                  );
                }
                if (endpoint == 'gateway/stop' &&
                    query['interrupt'] == 'true') {
                  gatewayRunning = false;
                  return {'ok': true, 'pid': 101, 'name': 'gateway-stop'};
                }
                return {'ok': true, 'pid': 102, 'name': endpoint};
              },
        );

        final session = HealthOperatorToolsSession(repo);
        await session.refresh();
        expect(session.gateway!.running, isTrue);

        final firstAttempt = await session.stopGateway();
        expect(firstAttempt, isFalse);
        expect(session.stopNeedsInterruptConfirmation, isTrue);
        expect(session.stopBusyDetail, contains('live session'));
        expect(session.gatewayError, isNull);

        final forced = await session.stopGateway(interrupt: true);
        expect(forced, isTrue);
        expect(session.stopNeedsInterruptConfirmation, isFalse);
        expect(session.gateway!.running, isFalse);
        expect(mutations, hasLength(2));
        expect(mutations[0].$1, 'gateway/stop');
        expect(mutations[0].$2, isEmpty);
        expect(mutations[1].$1, 'gateway/stop');
        expect(mutations[1].$2, {'interrupt': 'true'});

        expect(await session.startGateway(), isTrue);
        expect(await session.restartGateway(), isTrue);
        expect(mutations[2].$1, 'gateway/start');
        expect(mutations[3].$1, 'gateway/restart');

        session.dispose();
        repo.close();
      },
    );

    test('dispose drops in-flight refresh and releases server lease', () async {
      final statusCompleter = Completer<Map<String, dynamic>>();
      var closed = false;
      final repo = _buildRepo(
        onRequest: (_, endpoint, _, _) {
          if (endpoint == 'status') return statusCompleter.future;
          return Future.value({'sessions': const [], 'total_bytes': 0});
        },
        onMutation: (_, _, _, _, _, _) async => const {'ok': true},
        onClose: () => closed = true,
      );

      final session = HealthOperatorToolsSession(repo);
      final future = session.refreshGateway();
      repo.close();
      expect(closed, isFalse);

      session.dispose();
      statusCompleter.complete({
        'gateway_running': true,
        'gateway_state': 'running',
        'active_agents': 1,
        'active_sessions': 1,
      });
      await future;
      expect(closed, isTrue);
      expect(session.gateway, isNull);
    });

    test(
      'pruneCheckpoints calls POST ops/checkpoints/prune and refreshes summary',
      () async {
        var pruned = false;
        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'ops/checkpoints') {
              return pruned
                  ? {'sessions': const [], 'total_bytes': 0}
                  : {
                      'sessions': [
                        {'session': 's1', 'files': 5, 'bytes': 1048576},
                      ],
                      'total_bytes': 1048576,
                    };
            }
            return {
              'gateway_running': true,
              'gateway_state': 'running',
              'active_agents': 0,
              'active_sessions': 0,
            };
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                expect(method, 'POST');
                expect(endpoint, 'ops/checkpoints/prune');
                pruned = true;
                return {'ok': true, 'pid': 77, 'name': 'checkpoints-prune'};
              },
        );

        final session = HealthOperatorToolsSession(repo);
        await session.refreshCheckpoints();
        expect(session.checkpoints!.formatBytes, '1.0 MB');

        final ok = await session.pruneCheckpoints();
        expect(ok, isTrue);
        expect(session.checkpoints!.totalBytes, 0);
        expect(session.checkpoints!.isEmpty, isTrue);

        session.dispose();
        repo.close();
      },
    );
  });

  group('MessagingPairingSession', () {
    test(
      'refreshes, approves by requestId & code, revokes, and clears pending',
      () async {
        final calls = <String>[];
        var pending = [
          {
            'platform': 'telegram',
            'request_id': 'abcdef0123456789',
            'user_id': 'u-1',
            'user_name': 'Alice',
            'age_minutes': 3,
          },
        ];
        var approved = <Map<String, dynamic>>[];

        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            expect(query['profile'], 'work');
            if (endpoint == 'pairing') {
              return {'pending': pending, 'approved': approved};
            }
            throw StateError('Unexpected GET $endpoint');
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                calls.add('$method $endpoint');
                expect(query['profile'], 'work');
                if (endpoint == 'pairing/approve') {
                  expect(body['profile'], 'work');
                  if (body['request_id'] == 'abcdef0123456789') {
                    pending = [];
                    approved = [
                      {
                        'platform': 'telegram',
                        'user_id': 'u-1',
                        'user_name': 'Alice',
                        'approved_at': 1760000000.0,
                      },
                    ];
                  } else if (body['code'] == 'ABCD2345') {
                    approved = [
                      ...approved,
                      {
                        'platform': 'discord',
                        'user_id': 'u-2',
                        'user_name': 'Cara',
                        'approved_at': 1760000100.0,
                      },
                    ];
                  }
                  return {
                    'ok': true,
                    'user': {'user_id': 'u-1', 'user_name': 'Alice'},
                  };
                }
                if (endpoint == 'pairing/revoke') {
                  approved = approved
                      .where((row) => row['user_id'] != body['user_id'])
                      .toList();
                  return {'ok': true};
                }
                if (endpoint == 'pairing/clear-pending') {
                  final count = pending.length;
                  pending = [];
                  return {'ok': true, 'cleared': count};
                }
                throw StateError('Unexpected $endpoint');
              },
        );

        final session = MessagingPairingSession(repo.profile('work'));
        await session.refresh();
        expect(session.pending, hasLength(1));

        expect(await session.approve(requestId: 'abcdef0123456789'), isTrue);
        expect(session.pending, isEmpty);
        expect(session.approved, hasLength(1));

        expect(
          await session.approve(platform: 'discord', code: 'abcd2345'),
          isTrue,
        );
        expect(session.approved, hasLength(2));

        expect(await session.revoke(session.approved.first), isTrue);
        expect(session.approved, hasLength(1));

        pending = [
          {
            'platform': 'whatsapp',
            'request_id': '1111222233334444',
            'user_id': 'u-9',
            'user_name': 'Dan',
            'age_minutes': 1,
          },
        ];
        expect(await session.clearPending(), isTrue);
        expect(session.pending, isEmpty);
        expect(calls, [
          'POST pairing/approve',
          'POST pairing/approve',
          'POST pairing/revoke',
          'POST pairing/clear-pending',
        ]);

        session.dispose();
        repo.close();
      },
    );
  });

  group('CredentialPoolSession', () {
    test(
      'adds and removes pooled keys without retaining submitted secret',
      () async {
        const secretKey = 'sk-super-secret-value-999999';
        final pool = <Map<String, dynamic>>[];

        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            expect(endpoint, 'credentials/pool');
            expect(query['profile'], 'default');
            return {
              'providers': pool.isEmpty
                  ? const []
                  : [
                      {'provider': 'openai', 'entries': pool},
                    ],
            };
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                expect(query['profile'], 'default');
                if (method == 'POST' && endpoint == 'credentials/pool') {
                  expect(body['provider'], 'openai');
                  expect(body['api_key'], secretKey);
                  expect(body['label'], 'Backup Key');
                  pool.add({
                    'index': 1,
                    'id': 'k1',
                    'label': 'Backup Key',
                    'token_preview': 'sk-sup...9999',
                    'priority': 0,
                    'last_status': 'ok',
                    'request_count': 0,
                  });
                  return {
                    'ok': true,
                    'provider': 'openai',
                    'count': pool.length,
                  };
                }
                if (method == 'DELETE' &&
                    endpoint == 'credentials/pool/openai/1') {
                  pool.clear();
                  return {'ok': true, 'provider': 'openai', 'count': 0};
                }
                throw StateError('Unexpected $method $endpoint');
              },
        );

        final session = CredentialPoolSession(repo.profile('default'));
        await session.refresh();
        expect(session.entries, isEmpty);

        final added = await session.addKey(
          provider: 'OpenAI',
          apiKey: secretKey,
          label: 'Backup Key',
        );
        expect(added, isTrue);
        expect(session.entries, hasLength(1));
        expect(session.entries.first.keyPreview, 'sk-sup...9999');
        expect(session.notice, isNot(contains(secretKey)));
        expect(session.error, isNull);
        expect(session.entries.first.keyPreview, isNot(contains(secretKey)));

        final removed = await session.removeKey(session.entries.first);
        expect(removed, isTrue);
        expect(session.entries, isEmpty);

        session.dispose();
        repo.close();
      },
    );

    test('scrubs submitted secret if backend error echoes it', () async {
      const secretKey = 'sk-echoed-secret-12345';
      final repo = _buildRepo(
        onRequest: (_, _, _, _) async => const {'providers': []},
        onMutation: (_, _, _, _, _, onDispatched) async {
          onDispatched();
          throw const DashboardHttpException(
            400,
            'credentials/pool',
            responseDetail: 'Rejected key $secretKey',
          );
        },
      );

      final session = CredentialPoolSession(repo.profile('default'));
      final added = await session.addKey(provider: 'openai', apiKey: secretKey);
      expect(added, isFalse);
      expect(session.error, isNotNull);
      expect(session.error, isNot(contains(secretKey)));

      session.dispose();
      repo.close();
    });

    test(
      'distinguishes self-owned, shared-with-default (inherited/cloned), inherit_default_logins=false, and unknown ownership',
      () async {
        var inheritDefaultLogins = true;
        var failDefaultRead = false;
        var failConfigRead = false;
        final defaultPool = <String, List<Map<String, dynamic>>>{
          'anthropic': [
            {
              'index': 1,
              'id': 'def111',
              'label': 'ANTHROPIC_API_KEY',
              'source': 'env:ANTHROPIC_API_KEY',
              'auth_type': 'api_key',
              'token_preview': '',
            },
          ],
        };
        final workOwnPool = <String, List<Map<String, dynamic>>>{
          'openai-api': [
            {
              'index': 1,
              'id': 'wrk111',
              'label': 'OPENAI_API_KEY',
              'source': 'env:OPENAI_API_KEY',
              'auth_type': 'api_key',
              'token_preview': '',
            },
            {
              'index': 2,
              'id': 'wrk222',
              'label': 'Backup OpenAI',
              'source': 'manual',
              'auth_type': 'api_key',
              'token_preview': '',
            },
          ],
        };
        final deleteCalls = <(String, String)>[];

        Map<String, dynamic> buildPayload(String profile) {
          final merged = <String, List<Map<String, dynamic>>>{};
          if (profile == 'default') {
            for (final entry in defaultPool.entries) {
              if (entry.value.isNotEmpty) merged[entry.key] = entry.value;
            }
          } else {
            for (final entry in workOwnPool.entries) {
              if (entry.value.isNotEmpty) merged[entry.key] = entry.value;
            }
            if (inheritDefaultLogins) {
              for (final entry in defaultPool.entries) {
                if (!merged.containsKey(entry.key) && entry.value.isNotEmpty) {
                  merged[entry.key] = entry.value;
                }
              }
            }
          }
          return {
            'providers': [
              for (final entry in merged.entries)
                {
                  'provider': entry.key,
                  'entries': [
                    for (var i = 0; i < entry.value.length; i++)
                      {...entry.value[i], 'index': i + 1},
                  ],
                },
            ],
          };
        }

        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'config') {
              if (failConfigRead) {
                throw const DashboardHttpException(500, 'config');
              }
              return {
                'auth': {'inherit_default_logins': inheritDefaultLogins},
              };
            }
            expect(endpoint, 'credentials/pool');
            final profile = query['profile'] ?? 'default';
            if (profile == 'default' && failDefaultRead) {
              throw const DashboardHttpException(500, 'credentials/pool');
            }
            return buildPayload(profile);
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                expect(method, 'DELETE');
                final profile = query['profile']!;
                deleteCalls.add((profile, endpoint));
                final parts = endpoint.split('/');
                final provider = parts[2];
                final idx = int.parse(parts[3]);
                final targetMap = profile == 'default'
                    ? defaultPool
                    : workOwnPool;
                final list = targetMap[provider];
                if (list == null || idx < 1 || idx > list.length) {
                  throw const DashboardHttpException(404, 'credentials/pool');
                }
                list.removeAt(idx - 1);
                return {'ok': true, 'provider': provider, 'count': list.length};
              },
        );

        final session = CredentialPoolSession(repo.profile('client-work'));
        await session.refresh();

        // Matching default entry while inheritance is enabled -> sharedWithDefault.
        // Targeting client-work is refused, while explicitly targeting default succeeds!
        expect(
          session.ownershipFor('anthropic'),
          CredentialPoolOwnership.sharedWithDefault,
        );
        expect(session.canRemoveIncompleteProvider('anthropic'), isTrue);
        expect(session.removalTargetProfileFor('anthropic'), 'default');
        final wrongTargetRefusal = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: session.snapshot.entriesFor('anthropic'),
        );
        expect(wrongTargetRefusal.succeeded, isFalse);
        expect(wrongTargetRefusal.message, contains('default'));
        expect(deleteCalls, isEmpty);

        // Explicitly removing shared Anthropic from default clears both default and client-work.
        final sharedRemoved = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: session.snapshot.entriesFor('anthropic'),
          targetProfile: 'default',
        );
        expect(sharedRemoved.status, IncompleteProviderRemovalStatus.removed);
        expect(deleteCalls, [('default', 'credentials/pool/anthropic/1')]);
        expect(defaultPool['anthropic'], isEmpty);
        expect(session.snapshot.entriesFor('anthropic'), isEmpty);

        // Re-seed default Anthropic for the remaining clone/unknown assertions.
        defaultPool['anthropic'] = [
          {
            'index': 1,
            'id': 'def111',
            'label': 'ANTHROPIC_API_KEY',
            'source': 'env:ANTHROPIC_API_KEY',
            'auth_type': 'api_key',
            'token_preview': '',
          },
        ];
        deleteCalls.clear();

        // Self-owned OpenAI API on client-work -> deletes highest index first.
        expect(
          session.ownershipFor('openai-api'),
          CredentialPoolOwnership.selfOwned,
        );
        expect(session.canRemoveIncompleteProvider('openai-api'), isTrue);
        final oaiResult = await session.removeIncompleteProvider(
          'openai-api',
          expectedEntries: session.snapshot.entriesFor('openai-api'),
        );
        expect(oaiResult.status, IncompleteProviderRemovalStatus.removed);
        expect(deleteCalls, [
          ('client-work', 'credentials/pool/openai-api/2'),
          ('client-work', 'credentials/pool/openai-api/1'),
        ]);
        expect(session.snapshot.entriesFor('openai-api'), isEmpty);

        // Cloned profile (same entry ID as default) with inherit_default_logins=false -> selfOwned!
        deleteCalls.clear();
        workOwnPool['anthropic'] = [
          Map<String, dynamic>.of(defaultPool['anthropic']!.single),
        ];
        inheritDefaultLogins = false;
        await session.refresh();
        expect(
          session.ownershipFor('anthropic'),
          CredentialPoolOwnership.selfOwned,
        );
        expect(session.canRemoveIncompleteProvider('anthropic'), isTrue);
        final cloneResult = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: session.snapshot.entriesFor('anthropic'),
        );
        expect(cloneResult.status, IncompleteProviderRemovalStatus.removed);
        expect(deleteCalls, [('client-work', 'credentials/pool/anthropic/1')]);
        // Default pool was untouched!
        expect(defaultPool['anthropic'], hasLength(1));

        // Failed default pool or config read while entries match default -> unknown (withheld).
        deleteCalls.clear();
        inheritDefaultLogins = true;
        failDefaultRead = true;
        await session.refresh();
        expect(
          session.ownershipFor('anthropic'),
          CredentialPoolOwnership.unknown,
        );
        expect(session.canRemoveIncompleteProvider('anthropic'), isFalse);
        final unknownRefusal = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: session.snapshot.entriesFor('anthropic'),
        );
        expect(unknownRefusal.succeeded, isFalse);
        expect(deleteCalls, isEmpty);

        failDefaultRead = false;
        failConfigRead = true;
        await session.refresh();
        expect(
          session.ownershipFor('anthropic'),
          CredentialPoolOwnership.unknown,
        );
        expect(session.canRemoveIncompleteProvider('anthropic'), isFalse);

        session.dispose();
        repo.close();
      },
    );

    test(
      'preflight aborts if a valid key or unexpected entry appears, handles partial delete retry, and reports local shadow exposure cleanly',
      () async {
        final defaultPool = <String, List<Map<String, dynamic>>>{
          'anthropic': [
            {
              'index': 1,
              'id': 'def111',
              'label': 'ANTHROPIC_API_KEY',
              'source': 'env:ANTHROPIC_API_KEY',
              'auth_type': 'api_key',
              'token_preview': '',
            },
          ],
        };
        final workOwnPool = <String, List<Map<String, dynamic>>>{
          'anthropic': [
            {
              'index': 1,
              'id': 'wrk-shadow-1',
              'label': 'ANTHROPIC_API_KEY',
              'source': 'env:ANTHROPIC_API_KEY',
              'auth_type': 'api_key',
              'token_preview': '',
            },
          ],
          'openai-api': [
            {
              'index': 1,
              'id': 'wrk-oai-1',
              'label': 'OPENAI_API_KEY',
              'source': 'env:OPENAI_API_KEY',
              'auth_type': 'api_key',
              'token_preview': '',
            },
            {
              'index': 2,
              'id': 'wrk-oai-2',
              'label': 'Backup OpenAI',
              'source': 'manual',
              'auth_type': 'api_key',
              'token_preview': '',
            },
          ],
        };
        final deleteCalls = <(String, String)>[];
        var failIndex1Once = true;

        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'config') {
              return {
                'auth': {'inherit_default_logins': true},
              };
            }
            final profile = query['profile'] ?? 'default';
            final merged = <String, List<Map<String, dynamic>>>{};
            if (profile == 'default') {
              for (final e in defaultPool.entries) {
                if (e.value.isNotEmpty) merged[e.key] = e.value;
              }
            } else {
              for (final e in workOwnPool.entries) {
                if (e.value.isNotEmpty) merged[e.key] = e.value;
              }
              for (final e in defaultPool.entries) {
                if (!merged.containsKey(e.key) && e.value.isNotEmpty) {
                  merged[e.key] = e.value;
                }
              }
            }
            return {
              'providers': [
                for (final e in merged.entries)
                  {
                    'provider': e.key,
                    'entries': [
                      for (var i = 0; i < e.value.length; i++)
                        {...e.value[i], 'index': i + 1},
                    ],
                  },
              ],
            };
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                final profile = query['profile']!;
                deleteCalls.add((profile, endpoint));
                final parts = endpoint.split('/');
                final provider = parts[2];
                final idx = int.parse(parts[3]);
                if (provider == 'openai-api' && idx == 1 && failIndex1Once) {
                  failIndex1Once = false;
                  throw const DashboardHttpException(
                    409,
                    'credentials/pool',
                    responseDetail: 'Pool locked; retry shortly',
                  );
                }
                workOwnPool[provider]?.removeAt(idx - 1);
                return {'ok': true, 'provider': provider};
              },
        );

        final session = CredentialPoolSession(repo.profile('client-work'));
        await session.refresh();

        // 1. Local shadow removal exposes default's entry -> removedLocalShadow (not a failure).
        expect(
          session.ownershipFor('anthropic'),
          CredentialPoolOwnership.selfOwned,
        );
        final shadowRes = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: session.snapshot.entriesFor('anthropic'),
        );
        expect(
          shadowRes.status,
          IncompleteProviderRemovalStatus.removedLocalShadow,
        );
        expect(shadowRes.message, contains('Removed from client-work'));
        expect(
          session.ownershipFor('anthropic'),
          CredentialPoolOwnership.sharedWithDefault,
        );

        // 2. Partial deletion followed by retry re-reads live pool and deletes only remaining index 1.
        deleteCalls.clear();
        final confirmedOai = session.snapshot.entriesFor('openai-api');
        final firstTry = await session.removeIncompleteProvider(
          'openai-api',
          expectedEntries: confirmedOai,
        );
        expect(firstTry.status, IncompleteProviderRemovalStatus.failed);
        expect(deleteCalls, [
          ('client-work', 'credentials/pool/openai-api/2'),
          ('client-work', 'credentials/pool/openai-api/1'),
        ]);
        deleteCalls.clear();
        final retryTry = await session.removeIncompleteProvider(
          'openai-api',
          expectedEntries: confirmedOai,
        );
        expect(retryTry.status, IncompleteProviderRemovalStatus.removed);
        expect(deleteCalls, [('client-work', 'credentials/pool/openai-api/1')]);

        // 3. Preflight aborts before DELETE if a newly valid key replaces the stale entry.
        deleteCalls.clear();
        workOwnPool['deepseek'] = [
          {
            'index': 1,
            'id': 'ds-1',
            'label': 'DEEPSEEK_API_KEY',
            'source': 'env:DEEPSEEK_API_KEY',
            'auth_type': 'api_key',
            'token_preview': '',
          },
        ];
        await session.refresh();
        final staleDeepseek = session.snapshot.entriesFor('deepseek');
        // Concurrently, user saves a real key on another device!
        workOwnPool['deepseek'] = [
          {
            'index': 1,
            'id': 'ds-1',
            'label': 'DEEPSEEK_API_KEY',
            'source': 'env:DEEPSEEK_API_KEY',
            'auth_type': 'api_key',
            'token_preview': 'sk-ds…9999',
          },
        ];
        final aborted = await session.removeIncompleteProvider(
          'deepseek',
          expectedEntries: staleDeepseek,
        );
        expect(aborted.status, IncompleteProviderRemovalStatus.failed);
        expect(aborted.message, contains('changed'));
        expect(deleteCalls, isEmpty);

        session.dispose();
        repo.close();
      },
    );

    test(
      'excludes OAuth and refresh-token entries in mixed pools and revalidates between multi-entry DELETE calls',
      () async {
        final workOwnPool = <String, List<Map<String, dynamic>>>{
          'anthropic': [
            {
              'index': 1,
              'id': 'oauth-1',
              'label': 'Anthropic OAuth',
              'source': 'hermes_pkce',
              'auth_type': 'oauth',
              'has_refresh': true,
              'token_preview': '',
            },
            {
              'index': 2,
              'id': 'api-stale-2',
              'label': 'ANTHROPIC_API_KEY',
              'source': 'env:ANTHROPIC_API_KEY',
              'auth_type': 'api_key',
              'has_refresh': false,
              'token_preview': '',
            },
          ],
          'openai-api': [
            {
              'index': 1,
              'id': 'oai-1',
              'label': 'OPENAI_API_KEY',
              'source': 'env:OPENAI_API_KEY',
              'auth_type': 'api_key',
              'token_preview': '',
            },
            {
              'index': 2,
              'id': 'oai-2',
              'label': 'Backup OpenAI',
              'source': 'manual',
              'auth_type': 'api_key',
              'token_preview': '',
            },
          ],
        };
        final deleteCalls = <(String, String)>[];

        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'config') {
              return {
                'auth': {'inherit_default_logins': false},
              };
            }
            return {
              'providers': [
                for (final e in workOwnPool.entries)
                  if (e.value.isNotEmpty)
                    {
                      'provider': e.key,
                      'entries': [
                        for (var i = 0; i < e.value.length; i++)
                          {...e.value[i], 'index': i + 1},
                      ],
                    },
              ],
            };
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                final profile = query['profile']!;
                deleteCalls.add((profile, endpoint));
                final parts = endpoint.split('/');
                final provider = parts[2];
                final idx = int.parse(parts[3]);
                workOwnPool[provider]!.removeAt(idx - 1);
                // Simulate another client saving a valid key at index 1 while
                // index 2 was being deleted!
                if (provider == 'openai-api' && idx == 2) {
                  workOwnPool['openai-api']![0] = {
                    'index': 1,
                    'id': 'oai-1',
                    'label': 'OPENAI_API_KEY',
                    'source': 'env:OPENAI_API_KEY',
                    'auth_type': 'api_key',
                    'token_preview': 'sk-proj…9999',
                  };
                }
                return {'ok': true, 'provider': provider};
              },
        );

        final session = CredentialPoolSession(repo.profile('client-work'));
        await session.refresh();

        // 1. Passing an OAuth/refresh entry is refused without dispatching DELETE.
        final allAnth = session.snapshot.entriesFor('anthropic');
        final oauthRefused = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: allAnth,
        );
        expect(oauthRefused.status, IncompleteProviderRemovalStatus.failed);
        expect(deleteCalls, isEmpty);

        // 2. Passing only the incomplete API-key entry deletes index 2 and preserves OAuth index 1.
        final apiOnly = allAnth.where((e) => e.isIncompleteApiKey).toList();
        expect(apiOnly, hasLength(1));
        final mixedOk = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: apiOnly,
        );
        expect(mixedOk.status, IncompleteProviderRemovalStatus.removed);
        expect(deleteCalls, [('client-work', 'credentials/pool/anthropic/2')]);
        expect(workOwnPool['anthropic'], hasLength(1));
        expect(workOwnPool['anthropic']!.single['id'], 'oauth-1');

        // 3. Multi-entry batch revalidates BEFORE the second DELETE and aborts
        // when index 1 is concurrently replaced with a valid key.
        deleteCalls.clear();
        final confirmedOai = session.snapshot.entriesFor('openai-api');
        expect(confirmedOai, hasLength(2));
        final midBatchAbort = await session.removeIncompleteProvider(
          'openai-api',
          expectedEntries: confirmedOai,
        );
        expect(midBatchAbort.status, IncompleteProviderRemovalStatus.failed);
        expect(midBatchAbort.message, contains('changed'));
        // Only index 2 was deleted; index 1 (now valid) was NEVER deleted!
        expect(deleteCalls, [('client-work', 'credentials/pool/openai-api/2')]);
        expect(workOwnPool['openai-api'], hasLength(1));
        expect(
          workOwnPool['openai-api']!.single['token_preview'],
          'sk-proj…9999',
        );

        session.dispose();
        repo.close();
      },
    );

    test(
      'routes shared API key in a mixed pool (with extra profile-local OAuth row) to default without touching OAuth',
      () async {
        final defaultPool = <String, List<Map<String, dynamic>>>{
          'anthropic': [
            {
              'index': 1,
              'id': 'shared-api-1',
              'label': 'ANTHROPIC_API_KEY',
              'source': 'env:ANTHROPIC_API_KEY',
              'auth_type': 'api_key',
              'has_refresh': false,
              'token_preview': '',
            },
          ],
        };
        final workEffectivePool = <String, List<Map<String, dynamic>>>{
          'anthropic': [
            // Shared incomplete API key also in default
            {
              'index': 1,
              'id': 'shared-api-1',
              'label': 'ANTHROPIC_API_KEY',
              'source': 'env:ANTHROPIC_API_KEY',
              'auth_type': 'api_key',
              'has_refresh': false,
              'token_preview': '',
            },
            // Extra profile-hydrated OAuth credential makes counts differ (2 vs 1)
            {
              'index': 2,
              'id': 'work-oauth-2',
              'label': 'Claude OAuth',
              'source': 'hermes_pkce',
              'auth_type': 'oauth',
              'has_refresh': true,
              'token_preview': '',
            },
          ],
        };
        final deleteCalls = <(String, String)>[];

        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'config') {
              return {
                'auth': {'inherit_default_logins': true},
              };
            }
            final profile = query['profile'] ?? 'default';
            final source = profile == 'default'
                ? defaultPool
                : workEffectivePool;
            return {
              'providers': [
                for (final e in source.entries)
                  if (e.value.isNotEmpty)
                    {'provider': e.key, 'entries': e.value},
              ],
            };
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                final profile = query['profile']!;
                deleteCalls.add((profile, endpoint));
                if (profile == 'default') {
                  defaultPool['anthropic']!.clear();
                  // Simulate inherited entry disappearing while profile-local OAuth remains.
                  workEffectivePool['anthropic'] = [
                    workEffectivePool['anthropic']![1],
                  ];
                }
                return {'ok': true};
              },
        );

        final session = CredentialPoolSession(repo.profile('client-work'));
        await session.refresh();

        final apiCandidates = session.snapshot
            .entriesFor('anthropic')
            .where((e) => !e.isOAuth && !e.hasRefresh)
            .toList();
        expect(apiCandidates, hasLength(1));
        expect(
          session.ownershipFor('anthropic', candidates: apiCandidates),
          CredentialPoolOwnership.sharedWithDefault,
        );
        expect(
          session.removalTargetProfileFor(
            'anthropic',
            candidates: apiCandidates,
          ),
          'default',
        );

        // Targeting client-work is refused (never deletes shared entry locally).
        final refused = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: apiCandidates,
        );
        expect(refused.status, IncompleteProviderRemovalStatus.failed);
        expect(deleteCalls, isEmpty);

        // Explicitly targeting default removes only default's API key and preserves work's OAuth row.
        final removed = await session.removeIncompleteProvider(
          'anthropic',
          expectedEntries: apiCandidates,
          targetProfile: 'default',
        );
        expect(removed.status, IncompleteProviderRemovalStatus.removed);
        expect(deleteCalls, [('default', 'credentials/pool/anthropic/1')]);
        expect(workEffectivePool['anthropic'], hasLength(1));
        expect(workEffectivePool['anthropic']!.single['id'], 'work-oauth-2');

        session.dispose();
        repo.close();
      },
    );

    test(
      'fails truthfully when a shared default row appears alongside a still-present confirmed local row mid-batch',
      () async {
        final defaultPool = <String, List<Map<String, dynamic>>>{
          'openai-api': [
            {
              'index': 1,
              'id': 'def-shared-1',
              'label': 'OPENAI_API_KEY',
              'source': 'env:OPENAI_API_KEY',
              'auth_type': 'api_key',
              'token_preview': '',
            },
          ],
        };
        final workPool = <String, List<Map<String, dynamic>>>{
          'openai-api': [
            {
              'index': 1,
              'id': 'wrk-local-1',
              'label': 'OPENAI_API_KEY',
              'source': 'env:OPENAI_API_KEY',
              'auth_type': 'api_key',
              'token_preview': '',
            },
            {
              'index': 2,
              'id': 'wrk-local-2',
              'label': 'Backup OpenAI',
              'source': 'manual',
              'auth_type': 'api_key',
              'token_preview': '',
            },
          ],
        };
        final deleteCalls = <(String, String)>[];

        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'config') {
              return {
                'auth': {'inherit_default_logins': true},
              };
            }
            final profile = query['profile'] ?? 'default';
            final source = profile == 'default' ? defaultPool : workPool;
            return {
              'providers': [
                for (final e in source.entries)
                  {
                    'provider': e.key,
                    'entries': [
                      for (var i = 0; i < e.value.length; i++)
                        {...e.value[i], 'index': i + 1},
                    ],
                  },
              ],
            };
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                deleteCalls.add((query['profile']!, endpoint));
                // Delete wrk-local-2, and concurrently a shared default entry
                // appears alongside the still-present confirmed wrk-local-1.
                workPool['openai-api'] = [
                  workPool['openai-api']![0],
                  defaultPool['openai-api']![0],
                ];
                return {'ok': true};
              },
        );

        final session = CredentialPoolSession(repo.profile('client-work'));
        await session.refresh();
        final confirmed = session.snapshot.entriesFor('openai-api');
        expect(confirmed, hasLength(2));

        final res = await session.removeIncompleteProvider(
          'openai-api',
          expectedEntries: confirmed,
        );
        expect(res.status, IncompleteProviderRemovalStatus.failed);
        expect(deleteCalls, [('client-work', 'credentials/pool/openai-api/2')]);

        session.dispose();
        repo.close();
      },
    );

    test(
      'ignores borrowed empty env:* stubs whose matching default entry is valid and removes local shadows cleanly',
      () async {
        final defaultSnap = CredentialPoolSnapshot.fromJson({
          'providers': [
            {
              'provider': 'openai',
              'entries': [
                {
                  'index': 1,
                  'id': 'def-oai-env',
                  'label': 'OPENAI_API_KEY',
                  'source': 'env:OPENAI_API_KEY',
                  'auth_type': 'api_key',
                  'token_preview': 'sk-p...vhMA',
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
                  'token_preview': '',
                },
              ],
            },
            {
              'provider': 'openrouter',
              'entries': [
                {
                  'index': 1,
                  'label': 'OPENROUTER_API_KEY',
                  'source': 'env:OPENROUTER_API_KEY',
                  'auth_type': 'api_key',
                  'token_preview': 'sk-o...1dd4',
                },
              ],
            },
          ],
        });

        final borrowedHealthy = const CredentialPoolEntry(
          provider: 'openai',
          index: 1,
          id: 'def-oai-env',
          label: 'OPENAI_API_KEY',
          source: 'env:OPENAI_API_KEY',
          authType: 'api_key',
          keyPreview: '',
          priority: 0,
          requestCount: 0,
        );
        final borrowedOrphan = const CredentialPoolEntry(
          provider: 'anthropic',
          index: 1,
          id: 'def-anth-env',
          label: 'ANTHROPIC_API_KEY',
          source: 'env:ANTHROPIC_API_KEY',
          authType: 'api_key',
          keyPreview: '',
          priority: 0,
          requestCount: 0,
        );
        final localDifferentId = const CredentialPoolEntry(
          provider: 'openai',
          index: 1,
          id: 'work-own-oai',
          label: 'OPENAI_API_KEY',
          source: 'env:OPENAI_API_KEY',
          authType: 'api_key',
          keyPreview: '',
          priority: 0,
          requestCount: 0,
        );
        final idlessHealthy = const CredentialPoolEntry(
          provider: 'openrouter',
          index: 1,
          label: 'OPENROUTER_API_KEY',
          source: 'env:OPENROUTER_API_KEY',
          authType: 'api_key',
          keyPreview: '',
          priority: 0,
          requestCount: 0,
        );
        final manualEmpty = const CredentialPoolEntry(
          provider: 'openai',
          index: 1,
          id: 'def-oai-env',
          label: 'OPENAI_API_KEY',
          source: 'manual',
          authType: 'api_key',
          keyPreview: '',
          priority: 0,
          requestCount: 0,
        );

        expect(
          CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
            profileName: 'client-work',
            entry: borrowedHealthy,
            defaultSnapshot: defaultSnap,
            inheritsDefaultLogins: true,
          ),
          isTrue,
        );
        expect(
          CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
            profileName: 'client-work',
            entry: idlessHealthy,
            defaultSnapshot: defaultSnap,
            inheritsDefaultLogins: true,
          ),
          isTrue,
        );
        expect(
          CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
            profileName: 'client-work',
            entry: borrowedOrphan,
            defaultSnapshot: defaultSnap,
            inheritsDefaultLogins: true,
          ),
          isFalse,
        );
        expect(
          CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
            profileName: 'client-work',
            entry: localDifferentId,
            defaultSnapshot: defaultSnap,
            inheritsDefaultLogins: true,
          ),
          isFalse,
        );
        expect(
          CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
            profileName: 'client-work',
            entry: borrowedHealthy,
            defaultSnapshot: defaultSnap,
            inheritsDefaultLogins: false,
          ),
          isFalse,
        );
        expect(
          CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
            profileName: 'client-work',
            entry: borrowedHealthy,
            defaultSnapshot: defaultSnap,
            inheritsDefaultLogins: null,
          ),
          isFalse,
        );
        expect(
          CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
            profileName: 'default',
            entry: borrowedHealthy,
            defaultSnapshot: defaultSnap,
            inheritsDefaultLogins: true,
          ),
          isFalse,
        );
        expect(
          CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
            profileName: 'client-work',
            entry: manualEmpty,
            defaultSnapshot: defaultSnap,
            inheritsDefaultLogins: true,
          ),
          isFalse,
        );

        // End-to-end session check:
        // 1) Refuses deleting a borrowed healthy default env:* stub.
        // 2) Deleting a self-owned local shadow that then exposes default's
        //    healthy env:* stub returns removed (not removedLocalShadow).
        var localShadowExists = true;
        final deleteCalls = <(String, String)>[];
        final repo = _buildRepo(
          onRequest: (method, endpoint, query, body) async {
            if (endpoint == 'config') {
              return {
                'auth': {'inherit_default_logins': true},
              };
            }
            final profile = query['profile'] ?? 'default';
            if (profile == 'default') {
              return {
                'providers': [
                  {
                    'provider': 'openai',
                    'entries': [
                      {
                        'index': 1,
                        'id': 'def-oai-env',
                        'label': 'OPENAI_API_KEY',
                        'source': 'env:OPENAI_API_KEY',
                        'auth_type': 'api_key',
                        'token_preview': 'sk-p...vhMA',
                      },
                    ],
                  },
                ],
              };
            }
            return {
              'providers': [
                {
                  'provider': 'openai',
                  'entries': [
                    if (localShadowExists)
                      {
                        'index': 1,
                        'id': 'work-own-oai',
                        'label': 'OPENAI_API_KEY',
                        'source': 'env:OPENAI_API_KEY',
                        'auth_type': 'api_key',
                        'token_preview': '',
                      }
                    else
                      {
                        'index': 1,
                        'id': 'def-oai-env',
                        'label': 'OPENAI_API_KEY',
                        'source': 'env:OPENAI_API_KEY',
                        'auth_type': 'api_key',
                        'token_preview': '',
                      },
                  ],
                },
              ],
            };
          },
          onMutation:
              (method, endpoint, query, body, canDispatch, onDispatched) async {
                onDispatched();
                deleteCalls.add((query['profile']!, endpoint));
                localShadowExists = false;
                return {'ok': true};
              },
        );

        final session = CredentialPoolSession(repo.profile('client-work'));
        await session.refresh();
        final localEntries = session.snapshot.entriesFor('openai');
        expect(
          session.isEffectivelyIncompleteApiKey(localEntries.single),
          isTrue,
        );

        final removed = await session.removeIncompleteProvider(
          'openai',
          expectedEntries: localEntries,
        );
        expect(removed.status, IncompleteProviderRemovalStatus.removed);
        expect(deleteCalls, [('client-work', 'credentials/pool/openai/1')]);

        // Now only default's borrowed healthy env:* stub is exposed:
        final exposedStub = session.snapshot.entriesFor('openai');
        expect(
          session.isEffectivelyIncompleteApiKey(exposedStub.single),
          isFalse,
        );
        deleteCalls.clear();
        final refused = await session.removeIncompleteProvider(
          'openai',
          expectedEntries: exposedStub,
          targetProfile: 'default',
        );
        expect(refused.status, IncompleteProviderRemovalStatus.failed);
        expect(deleteCalls, isEmpty);

        session.dispose();
        repo.close();
      },
    );
  });

  group('ProfileArchiveSession', () {
    test('exports zip via ops/backup + download seam + save seam', () async {
      final zipBytes = Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 0x14, 0x00]);
      String? downloadedArchive;
      ProfileArchiveExportResult? savedArchive;

      final repo = _buildRepo(
        onRequest: (method, endpoint, query, body) async {
          if (endpoint == 'actions/backup/status') {
            return {'name': 'backup', 'running': false, 'exit_code': 0};
          }
          throw StateError('Unexpected $endpoint');
        },
        onMutation:
            (method, endpoint, query, body, canDispatch, onDispatched) async {
              onDispatched();
              expect(method, 'POST');
              expect(endpoint, 'ops/backup');
              expect(query['profile'], 'work');
              return {
                'ok': true,
                'pid': 55,
                'name': 'backup',
                'archive': '/home/hermes/backups/hermes-backup-work.zip',
              };
            },
      );

      final session = ProfileArchiveSession(
        repo.profile('work'),
        pollBackupAction: true,
        downloadArchive: ({required archivePath, required profileName}) async {
          downloadedArchive = archivePath;
          expect(profileName, 'work');
          return ProfileArchiveExportResult(
            filename: 'hermes-backup-work.zip',
            bytes: zipBytes,
          );
        },
        saveArchive: (archive) async {
          savedArchive = archive;
          return true;
        },
      );

      final exported = await session.exportArchive();
      expect(exported, isNotNull);
      expect(downloadedArchive, '/home/hermes/backups/hermes-backup-work.zip');
      expect(savedArchive, isNotNull);
      expect(exported!.filename, 'hermes-backup-work.zip');
      expect(exported.bytes, zipBytes);
      expect(exported.saved, isTrue);
      expect(session.notice, contains('hermes-backup-work.zip'));

      session.dispose();
      repo.close();
    });

    test('imports zip via multipart uploader seam with force flag', () async {
      final zipBytes = Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 0xaa]);
      bool? capturedForce;
      String? capturedFilename;

      final repo = _buildRepo(
        onRequest: (_, _, _, _) async => const {},
        onMutation: (_, _, _, _, _, _) async => const {'ok': true},
      );

      final session = ProfileArchiveSession(
        repo.profile('default'),
        uploadArchive:
            ({
              required bytes,
              required filename,
              required force,
              required profileName,
            }) async {
              expect(bytes, zipBytes);
              expect(profileName, 'default');
              capturedForce = force;
              capturedFilename = filename;
              return {
                'ok': true,
                'pid': 88,
                'name': 'import',
                'uploaded_bytes': bytes.length,
              };
            },
      );

      final result = await session.importArchive(
        bytes: zipBytes,
        filename: 'restore.zip',
        force: true,
      );
      expect(result, isNotNull);
      expect(result!.ok, isTrue);
      expect(capturedForce, isTrue);
      expect(capturedFilename, 'restore.zip');
      expect(result.restoredProfile, 'default');
      expect(result.uploadedBytes, zipBytes.length);

      session.dispose();
      repo.close();
    });
  });

  group('Operator UI panels widget tests', () {
    testWidgets(
      'AdminGatewayControlsRow handles 409 busy guard -> confirm interrupt',
      (tester) async {
        var running = true;
        final forceCompleter = Completer<Map<String, dynamic>>();
        final repo = _buildRepo(
          onRequest: (_, endpoint, _, _) async {
            if (endpoint == 'status') {
              return {
                'gateway_running': running,
                'gateway_state': running ? 'running' : 'stopped',
                'gateway_busy': running,
                'active_agents': running ? 2 : 0,
                'active_sessions': running ? 3 : 0,
              };
            }
            return {'sessions': const [], 'total_bytes': 0};
          },
          onMutation: (_, endpoint, query, _, _, onDispatched) async {
            onDispatched();
            if (endpoint == 'gateway/stop' && query['interrupt'] != 'true') {
              throw const DashboardHttpException(
                409,
                'gateway/stop',
                responseDetail: '2 active agents running.',
              );
            }
            if (endpoint == 'gateway/stop' && query['interrupt'] == 'true') {
              running = false;
              return forceCompleter.future;
            }
            return {'ok': true};
          },
        );

        final session = HealthOperatorToolsSession(repo);
        await session.refresh();

        await tester.pumpWidget(
          _themedHost(child: AdminGatewayControlsRow(session: session)),
        );
        expect(find.text('Gateway · Busy'), findsOneWidget);
        expect(find.text('2 active agents · 3 sessions'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('gateway-stop-button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('gateway-stop-busy-banner')),
          findsOneWidget,
        );
        expect(find.text('2 active agents running.'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('gateway-stop-interrupt-confirm')),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsWidgets);

        forceCompleter.complete({'ok': true, 'pid': 9, 'name': 'gateway-stop'});
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('gateway-stop-busy-banner')),
          findsNothing,
        );
        expect(find.text('Gateway · Stopped'), findsOneWidget);

        session.dispose();
        repo.close();
      },
    );

    testWidgets('AdminCheckpointsStorageRow confirms prune in StudioDialog', (
      tester,
    ) async {
      var pruned = false;
      final repo = _buildRepo(
        onRequest: (_, endpoint, _, _) async {
          if (endpoint == 'ops/checkpoints') {
            return pruned
                ? {'sessions': const [], 'total_bytes': 0}
                : {
                    'sessions': [
                      {'session': 's1', 'files': 3, 'bytes': 5 * 1024 * 1024},
                      {'session': 's2', 'files': 2, 'bytes': 3 * 1024 * 1024},
                    ],
                    'total_bytes': 8 * 1024 * 1024,
                  };
          }
          return {'gateway_running': true, 'gateway_state': 'running'};
        },
        onMutation: (_, endpoint, _, _, _, onDispatched) async {
          onDispatched();
          expect(endpoint, 'ops/checkpoints/prune');
          pruned = true;
          return {'ok': true, 'pid': 12};
        },
      );

      final session = HealthOperatorToolsSession(repo);
      await session.refreshCheckpoints();

      await tester.pumpWidget(
        _themedHost(child: AdminCheckpointsStorageRow(session: session)),
      );
      expect(find.text('8.0 MB · 2 sessions · 5 files'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('checkpoints-prune-button')));
      await tester.pumpAndSettle();

      expect(find.byType(StudioDialog), findsOneWidget);
      await tester.tap(find.byTooltip('Prune checkpoints').last);
      await tester.pumpAndSettle();

      expect(find.text('No checkpoints stored'), findsOneWidget);

      session.dispose();
      repo.close();
    });

    testWidgets(
      'AdminMessagingPairingSection approves, revokes, and opens code dialog with SelectionViewport',
      (tester) async {
        var pending = [
          {
            'platform': 'telegram',
            'request_id': '0011223344556677',
            'user_id': 'u-1',
            'user_name': 'Alice',
            'age_minutes': 2,
          },
        ];
        var approved = <Map<String, dynamic>>[];

        final repo = _buildRepo(
          onRequest: (_, endpoint, _, _) async {
            expect(endpoint, 'pairing');
            return {'pending': pending, 'approved': approved};
          },
          onMutation: (_, endpoint, _, body, _, onDispatched) async {
            onDispatched();
            if (endpoint == 'pairing/approve') {
              pending = [];
              approved = [
                {
                  'platform': body['platform'],
                  'user_id': 'u-1',
                  'user_name': 'Alice',
                  'approved_at': 1760000000.0,
                },
              ];
              return {'ok': true};
            }
            if (endpoint == 'pairing/revoke') {
              approved = [];
              return {'ok': true};
            }
            return {'ok': true};
          },
        );

        final session = MessagingPairingSession(repo.profile('default'));
        await session.refresh();
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(WingSpacing.lg),
                children: [AdminMessagingPairingSection(session: session)],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Alice'), findsOneWidget);

        // Open Approve-by-code dialog and confirm SelectionViewport wraps fields.
        await tester.tap(
          find.byKey(const ValueKey('pairing-section-approve-code')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(StudioDialog), findsOneWidget);
        expect(find.byType(SelectionViewport), findsNWidgets(2));
        await tester.tap(find.byKey(const ValueKey('pairing-code-cancel')));
        await tester.pumpAndSettle();

        // Approve pending row.
        await tester.tap(
          find.byKey(const ValueKey('pairing-approve-0011223344556677')),
        );
        await tester.pumpAndSettle();
        expect(find.text('No pending pairing requests.'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('pairing-revoke-telegram-u-1')),
          findsOneWidget,
        );

        // Revoke with confirmation.
        await tester.tap(
          find.byKey(const ValueKey('pairing-revoke-telegram-u-1')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(StudioDialog), findsOneWidget);
        await tester.tap(find.byTooltip('Revoke access'));
        await tester.pumpAndSettle();
        expect(find.textContaining('No paired DM users yet.'), findsOneWidget);

        session.dispose();
        repo.close();
      },
    );

    testWidgets(
      'AdminCredentialPoolSection adds with obscured key & deletes with confirmation',
      (tester) async {
        const secret = 'sk-test-secret-0001';
        final pool = <Map<String, dynamic>>[];

        final repo = _buildRepo(
          onRequest: (_, _, _, _) async => {
            'providers': pool.isEmpty
                ? const []
                : [
                    {'provider': 'openai', 'entries': pool},
                  ],
          },
          onMutation: (method, endpoint, _, body, _, onDispatched) async {
            onDispatched();
            if (method == 'POST' && endpoint == 'credentials/pool') {
              pool.add({
                'index': 1,
                'label': body['label'] ?? 'key #1',
                'token_preview': 'sk-tes...0001',
                'priority': 0,
                'last_status': 'ok',
                'request_count': 4,
              });
              return {'ok': true, 'provider': 'openai', 'count': 1};
            }
            if (method == 'DELETE' && endpoint == 'credentials/pool/openai/1') {
              pool.clear();
              return {'ok': true};
            }
            throw StateError('Unexpected $method $endpoint');
          },
        );

        final session = CredentialPoolSession(repo.profile('default'));
        await session.refresh();

        await tester.pumpWidget(
          _themedHost(
            child: SingleChildScrollView(
              child: AdminCredentialPoolSection(session: session),
            ),
          ),
        );
        expect(find.text('No pooled API keys configured.'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('credential-pool-add-button')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(StudioDialog), findsOneWidget);
        expect(find.byType(SelectionViewport), findsNWidgets(3));

        await tester.enterText(
          find.byKey(const ValueKey('credential-pool-provider-field')),
          'openai',
        );
        await tester.enterText(
          find.byKey(const ValueKey('credential-pool-key-field')),
          secret,
        );
        await tester.enterText(
          find.byKey(const ValueKey('credential-pool-label-field')),
          'Team Key',
        );
        await tester.tap(
          find.byKey(const ValueKey('credential-pool-save-button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Team Key'), findsOneWidget);
        expect(find.textContaining('sk-tes...0001'), findsOneWidget);
        expect(find.textContaining(secret), findsNothing);

        // Delete with confirmation dialog.
        await tester.tap(
          find.byKey(const ValueKey('credential-pool-delete-openai-1')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(StudioDialog), findsOneWidget);
        await tester.tap(find.byTooltip('Remove pooled key'));
        await tester.pumpAndSettle();
        expect(find.text('No pooled API keys configured.'), findsOneWidget);

        session.dispose();
        repo.close();
      },
    );

    testWidgets(
      'AdminProfileArchiveSection exports & imports with immediate feedback',
      (tester) async {
        final exportCompleter = Completer<ProfileArchiveExportResult>();
        final importCompleter = Completer<Map<String, dynamic>>();
        final zipBytes = Uint8List.fromList([0x50, 0x4b, 0x03, 0x04]);

        final repo = _buildRepo(
          onRequest: (_, _, _, _) async => const {},
          onMutation: (_, endpoint, _, _, _, onDispatched) async {
            onDispatched();
            expect(endpoint, 'ops/backup');
            return {
              'ok': true,
              'pid': 4,
              'name': 'backup',
              'archive': '/tmp/hermes-backup.zip',
            };
          },
        );

        final session = ProfileArchiveSession(
          repo.profile('default'),
          downloadArchive: ({required archivePath, required profileName}) =>
              exportCompleter.future,
          uploadArchive:
              ({
                required bytes,
                required filename,
                required force,
                required profileName,
              }) {
                expect(force, isTrue);
                return importCompleter.future;
              },
          pickArchive: () async =>
              PickedArchiveFile(filename: 'my-backup.zip', bytes: zipBytes),
        );

        await tester.pumpWidget(
          _themedHost(child: AdminProfileArchiveSection(session: session)),
        );

        // Export shows immediate progress while held.
        await tester.tap(
          find.byKey(const ValueKey('profile-archive-export-button')),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        exportCompleter.complete(
          ProfileArchiveExportResult(
            filename: 'hermes-backup.zip',
            bytes: zipBytes,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Exported hermes-backup.zip.'), findsOneWidget);

        // Import picks archive -> confirms in StudioDialog -> uploads with progress.
        await tester.tap(
          find.byKey(const ValueKey('profile-archive-import-button')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(StudioDialog), findsOneWidget);
        await tester.tap(find.byTooltip('Restore archive'));
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        importCompleter.complete({
          'ok': true,
          'pid': 9,
          'uploaded_bytes': zipBytes.length,
        });
        await tester.pumpAndSettle();
        expect(find.textContaining('Archive import started'), findsOneWidget);

        session.dispose();
        repo.close();
      },
    );

    for (final brightness in const [Brightness.dark]) {
      testWidgets(
        'all operator panels render cleanly at 200% text in ${brightness.name} theme',
        (tester) async {
          final repo = _buildRepo(
            onRequest: (_, endpoint, _, _) async => switch (endpoint) {
              'status' => {
                'gateway_running': true,
                'gateway_state': 'running',
                'gateway_busy': true,
                'active_agents': 2,
                'active_sessions': 4,
              },
              'ops/checkpoints' => {
                'sessions': [
                  {'session': 's1', 'files': 12, 'bytes': 14 * 1024 * 1024},
                ],
                'total_bytes': 14 * 1024 * 1024,
              },
              'pairing' => {
                'pending': [
                  {
                    'platform': 'telegram',
                    'request_id': '0123456789abcdef',
                    'user_id': '42',
                    'user_name': 'Long Username For Scaling Check',
                    'age_minutes': 5,
                  },
                ],
                'approved': [
                  {
                    'platform': 'discord',
                    'user_id': '99',
                    'user_name': 'Approved Operator Name',
                    'approved_at': 1760000000.0,
                  },
                ],
              },
              'credentials/pool' => {
                'providers': [
                  {
                    'provider': 'openai',
                    'entries': [
                      {
                        'index': 1,
                        'label': 'Production Key Alpha',
                        'token_preview': 'sk-proj...abcd',
                        'priority': 0,
                        'last_status': 'ok',
                        'request_count': 42,
                      },
                    ],
                  },
                ],
              },
              _ => const {},
            },
            onMutation: (_, _, _, _, _, onDispatched) async {
              onDispatched();
              throw const DashboardHttpException(
                409,
                'gateway/stop',
                responseDetail: '2 active agents running.',
              );
            },
          );

          final healthSession = HealthOperatorToolsSession(repo);
          final pairingSession = MessagingPairingSession(
            repo.profile('default'),
          );
          final poolSession = CredentialPoolSession(repo.profile('default'));
          final archiveSession = ProfileArchiveSession(repo.profile('default'));
          await healthSession.refresh();
          await healthSession.stopGateway(); // activate inline 409 busy banner
          await pairingSession.refresh();
          await poolSession.refresh();

          tester.view.physicalSize = const Size(320, 720);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            _themedHost(
              brightness: brightness,
              textScale: 2.0,
              surfaceSize: const Size(320, 720),
              child: ListView(
                children: [
                  AdminGatewayControlsRow(session: healthSession),
                  AdminCheckpointsStorageRow(session: healthSession),
                  AdminCredentialPoolSection(session: poolSession),
                  AdminProfileArchiveSection(session: archiveSession),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Verify 48dp minimum target sizes for icon-only controls.
          final stopSize = tester.getSize(
            find.byKey(const ValueKey('gateway-stop-button')),
          );
          expect(stopSize.width, greaterThanOrEqualTo(48));
          expect(stopSize.height, greaterThanOrEqualTo(48));

          // Also render full AdminMessagingPairingSection at 200% text.
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 720),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: ListView(
                    padding: const EdgeInsets.all(WingSpacing.lg),
                    children: [
                      AdminMessagingPairingSection(session: pairingSession),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          healthSession.dispose();
          pairingSession.dispose();
          poolSession.dispose();
          archiveSession.dispose();
          repo.close();
        },
      );
    }

    test('GatewayRestartObservation parses waiting work and ignores prior log runs', () {
      final obs = GatewayRestartObservation.fromResponses(
        expectedPid: 4192000,
        actionStatus: {
          'name': 'gateway-restart',
          'running': true,
          'pid': 4192000,
          'exit_code': null,
          'lines': [
            '=== gateway-restart started 2026-11-08 23:40:45 ===',
            '✓ User service restarted (PID 2414985)',
            '=== gateway-restart started 2026-12-11 13:58:05 ===',
            '⚠ --yes: restart proceeds: 1 live session(s) would be interrupted.',
            '  • process run agent:main:local:dm:local-40502eff pid 4141673, running 11m57s',
            '⏳ User service restarting gracefully (PID 4068175) — waiting up to 1905s for in-flight turns + drain...',
            '  ⏳ still waiting for idle — 1875s left of this wait (live work is never interrupted; past it the gateway keeps its restart pending)',
            '     waiting on 1 active work unit(s):',
            '       • process run agent:main:local:dm:local-40502eff pid 4141673, running 11m58s',
          ],
        },
        activeWorkResponse: {
          'count': 1,
          'active_work': [
            {
              'kind': 'process',
              'session_id': 'local-40502eff',
              'profile': 'default',
              'title': 'pytest -q integration',
              'elapsed_s': 748,
              'pid': 4141673,
              'current_tool': 'terminal',
              'model': 'gpt-6.1-sol',
              'waiting_for_user': false,
            },
          ],
        },
        gatewayDraining: true,
      );

      expect(obs.phase, GatewayRestartPhase.waiting);
      expect(obs.blockingWorkCount, 1);
      expect(obs.waitRemainingSeconds, 1875);
      expect(
        obs.headline,
        'Restart requested. Waiting for 1 background work item.',
      );
      expect(obs.waitGuidance, contains('31m 15s left'));
      expect(obs.activeWork, hasLength(1));
      final unit = obs.activeWork.single;
      expect(unit.displayTitle, 'pytest -q integration');
      expect(unit.detailLine, contains('Background process'));
      expect(unit.detailLine, contains('Profile: default'));
      expect(unit.detailLine, contains('Running 12m 28s'));
      expect(unit.detailLine, contains('PID 4141673'));
      expect(unit.detailLine, contains('Tool: terminal'));
      expect(unit.detailLine, contains('gpt-6.1-sol'));
      final key = unit.sessionKeyFor(
        connectionId: 'conn-1',
        connectionIdentity: 'https://hermes.example',
      );
      expect(key?.sessionId, 'local-40502eff');
      expect(key?.workspace.profileName, 'default');
    });

    test(
      'GatewayRestartObservation falls back to latest log heartbeat bullets',
      () {
        final obs = GatewayRestartObservation.fromResponses(
          expectedPid: 500,
          actionStatus: {
            'name': 'gateway-restart',
            'running': true,
            'pid': 500,
            'exit_code': null,
            'lines': [
              '=== gateway-restart started 2026-12-11 13:58:05 ===',
              '  ⏳ still waiting for idle — 1875s left of this wait',
              '     waiting on 1 active work unit(s):',
              '       • process run old-heartbeat pid 4141673, running 11m58s',
              '  ⏳ still waiting for idle — 1845s left of this wait',
              '     waiting on 1 active work unit(s):',
              '       • process run latest-heartbeat pid 4141673, running 12m28s',
            ],
          },
          activeWorkResponse: null,
        );

        expect(obs.phase, GatewayRestartPhase.waiting);
        expect(obs.waitRemainingSeconds, 1845);
        expect(obs.activeWork, hasLength(1));
        expect(
          obs.activeWork.single.displayTitle,
          contains('latest-heartbeat'),
        );
        expect(obs.activeWork.single.pid, 4141673);
        expect(obs.activeWork.single.formattedElapsed, '12m28s');
      },
    );

    test(
      'GatewayRestartObservation ignores stale failed action from another pid',
      () {
        final obs = GatewayRestartObservation.fromResponses(
          expectedPid: 9001,
          actionStatus: {
            'name': 'gateway-restart',
            'running': false,
            'pid': 7777,
            'exit_code': 1,
            'lines': ['Refusing old restart'],
          },
          activeWorkResponse: {'count': 0, 'active_work': const []},
        );

        expect(obs.phase, GatewayRestartPhase.requested);
        expect(obs.failureReason, isNull);
      },
    );

    test('GatewayRestartObservation reports non-zero exit failure reason', () {
      final obs = GatewayRestartObservation.fromResponses(
        expectedPid: 9002,
        actionStatus: {
          'name': 'gateway-restart',
          'running': false,
          'pid': 9002,
          'exit_code': 1,
          'lines': [
            '=== gateway-restart started 2026-12-11 14:10:00 ===',
            'User D-Bus session is not available.',
          ],
        },
      );

      expect(obs.phase, GatewayRestartPhase.failed);
      expect(obs.failureReason, 'User D-Bus session is not available.');
    });

    testWidgets(
      'AdminGatewayControlsRow shows waiting work details, opens chat, checks status, and dismisses',
      (tester) async {
        var restartRunning = true;
        var gatewayState = 'running';
        Completer<Map<String, dynamic>>? checkGate;
        final openedSessions = <ProfileSessionKey>[];

        final repo = _buildRepo(
          onRequest: (_, endpoint, _, _) async {
            if (endpoint == 'status') {
              return {
                'gateway_running': true,
                'gateway_state': gatewayState,
                'gateway_busy': restartRunning,
                'active_agents': restartRunning ? 2 : 0,
                'active_sessions': restartRunning ? 2 : 0,
              };
            }
            if (endpoint == 'actions/gateway-restart/status') {
              if (checkGate case final gate?) return gate.future;
              return {
                'name': 'gateway-restart',
                'running': restartRunning,
                'pid': 4200,
                'exit_code': restartRunning ? null : 0,
                'lines': restartRunning
                    ? [
                        '=== gateway-restart started 2026-12-11 13:58:05 ===',
                        '  ⏳ still waiting for idle — 1875s left of this wait',
                        '     waiting on 2 active work unit(s):',
                      ]
                    : [
                        '=== gateway-restart started 2026-12-11 13:58:05 ===',
                        '✓ User service restarted (PID 4201)',
                      ],
              };
            }
            if (endpoint == 'hermes/update/active-work') {
              return {
                'count': restartRunning ? 2 : 0,
                'active_work': restartRunning
                    ? [
                        {
                          'kind': 'chat',
                          'session_id': 'sess-review',
                          'profile': 'client-work',
                          'title': 'Review deployment PR',
                          'elapsed_s': 195,
                          'waiting_for_user': true,
                        },
                        {
                          'kind': 'process',
                          'profile': 'default',
                          'title': 'pytest -q backend',
                          'elapsed_s': 748,
                          'pid': 4141673,
                        },
                      ]
                    : const [],
              };
            }
            return {'sessions': const [], 'total_bytes': 0};
          },
          onMutation: (_, endpoint, _, _, _, onDispatched) async {
            onDispatched();
            expect(endpoint, 'gateway/restart');
            gatewayState = 'draining';
            return {'ok': true, 'pid': 4200, 'name': 'gateway-restart'};
          },
        );

        final session = HealthOperatorToolsSession(repo);
        await session.refresh();

        await tester.pumpWidget(
          _themedHost(
            child: ListView(
              children: [
                AdminGatewayControlsRow(
                  session: session,
                  onOpenSession: (key) async => openedSessions.add(key),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('gateway-restart-button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('gateway-restart-waiting-banner')),
          findsOneWidget,
        );
        expect(
          find.text('Restart requested. Waiting for 2 background work items.'),
          findsOneWidget,
        );
        expect(find.textContaining('31m 15s left'), findsOneWidget);
        expect(find.text('Review deployment PR'), findsOneWidget);
        expect(find.textContaining('Waiting for your reply'), findsOneWidget);
        expect(find.text('pytest -q backend'), findsOneWidget);
        expect(find.textContaining('PID 4141673'), findsOneWidget);

        // Only the session-linked work item exposes Open chat.
        expect(find.byTooltip('Open chat'), findsOneWidget);
        await tester.tap(find.byTooltip('Open chat'));
        await tester.pump();
        expect(openedSessions, hasLength(1));
        expect(openedSessions.single.sessionId, 'sess-review');
        expect(openedSessions.single.workspace.profileName, 'client-work');

        // Check restart status shows immediate progress while held, then clears on completion.
        checkGate = Completer<Map<String, dynamic>>();
        await tester.tap(
          find.byKey(const ValueKey('gateway-restart-check-button')),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsWidgets);

        restartRunning = false;
        gatewayState = 'running';
        checkGate.complete({
          'name': 'gateway-restart',
          'running': false,
          'pid': 4200,
          'exit_code': 0,
          'lines': [
            '=== gateway-restart started 2026-12-11 13:58:05 ===',
            '✓ User service restarted (PID 4201)',
          ],
        });
        checkGate = null;
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('gateway-restart-waiting-banner')),
          findsNothing,
        );
        expect(find.text('Gateway restarted.'), findsOneWidget);

        // Trigger waiting again and verify dismiss leaves restart pending notice.
        restartRunning = true;
        gatewayState = 'draining';
        await session.restartGateway();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('gateway-restart-waiting-banner')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('gateway-restart-dismiss-button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('gateway-restart-waiting-banner')),
          findsNothing,
        );
        expect(
          find.text('Gateway restart remains pending on Hermes.'),
          findsOneWidget,
        );

        session.dispose();
        repo.close();
      },
    );

    for (final brightness in const [Brightness.dark]) {
      testWidgets(
        'GatewayRestartStatusPanel renders cleanly at 320dp and 200% text in ${brightness.name} theme',
        (tester) async {
          final repo = _buildRepo(
            onRequest: (_, endpoint, _, _) async {
              if (endpoint == 'status') {
                return {
                  'gateway_running': true,
                  'gateway_state': 'draining',
                  'gateway_busy': true,
                  'active_agents': 1,
                  'active_sessions': 1,
                };
              }
              if (endpoint == 'actions/gateway-restart/status') {
                return {
                  'name': 'gateway-restart',
                  'running': true,
                  'pid': 4300,
                  'exit_code': null,
                  'lines': [
                    '=== gateway-restart started 2026-12-11 13:58:05 ===',
                    '  ⏳ still waiting for idle — 1800s left of this wait',
                  ],
                };
              }
              if (endpoint == 'hermes/update/active-work') {
                return {
                  'count': 1,
                  'active_work': [
                    {
                      'kind': 'process',
                      'session_id': 'sess-long',
                      'profile': 'client-work',
                      'title': 'Long running background compilation job',
                      'elapsed_s': 905,
                      'pid': 4141673,
                      'current_tool': 'terminal',
                      'waiting_for_user': true,
                    },
                  ],
                };
              }
              return {'sessions': const [], 'total_bytes': 0};
            },
            onMutation: (_, _, _, _, _, onDispatched) async {
              onDispatched();
              return {'ok': true, 'pid': 4300, 'name': 'gateway-restart'};
            },
          );

          final session = HealthOperatorToolsSession(repo);
          // Opening Health while gateway_state is already 'draining' surfaces active work.
          await session.refresh();

          tester.view.physicalSize = const Size(320, 720);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            _themedHost(
              brightness: brightness,
              textScale: 2.0,
              surfaceSize: const Size(320, 720),
              child: ListView(
                children: [
                  AdminGatewayControlsRow(
                    session: session,
                    onOpenSession: (_) async {},
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('gateway-restart-waiting-banner')),
            findsOneWidget,
          );
          for (final finder in [
            find.byKey(const ValueKey('gateway-restart-check-button')),
            find.byKey(const ValueKey('gateway-restart-dismiss-button')),
            find.byTooltip('Open chat'),
          ]) {
            final size = tester.getSize(finder);
            expect(size.width, greaterThanOrEqualTo(48));
            expect(size.height, greaterThanOrEqualTo(48));
          }

          session.dispose();
          repo.close();
        },
      );
    }
  });
}
