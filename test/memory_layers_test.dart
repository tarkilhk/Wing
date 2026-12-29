import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/memory_layers.dart';
import 'package:wing/core/screens/administration/admin_memory_page.dart';
import 'package:wing/core/screens/administration/admin_memory_provider_config_page.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/memory_layers_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';

import 'support/administration_fixture.dart';
import 'support/pull_refresh_helper.dart';
import 'support/retained_memory_fixture.dart';

Map<String, dynamic> _hindsightMemoryStatus({
  String active = 'hindsight',
  String hindsightStatus = 'ready',
}) => {
  'active': active,
  'providers': [
    {
      'name': 'hindsight',
      'description': 'External semantic memory via Hindsight.',
      'available': hindsightStatus == 'ready',
      'configured': hindsightStatus != 'needs_config',
      'status': hindsightStatus,
      'setup': {
        'pip_dependencies': ['hindsight-client'],
        'python_dependencies_declared': true,
        'external_dependencies': const [],
        'required_env': const [],
        'dependencies_installed': hindsightStatus != 'unavailable',
      },
    },
    {
      'name': 'retaindb',
      'description': 'RetainDB cloud memory store.',
      'available': false,
      'configured': false,
      'status': 'needs_config',
      'setup': {
        'pip_dependencies': const [],
        'python_dependencies_declared': false,
        'external_dependencies': const [],
        'required_env': ['RETAINDB_API_KEY'],
        'dependencies_installed': true,
      },
    },
  ],
  'builtin_files': {'memory': 2187, 'user': 1377},
};

Map<String, dynamic> _hindsightProviderConfig({
  String mode = 'local_external',
  String localApiUrl = 'http://127.0.0.1:8888',
  String cloudApiUrl = 'https://api.hindsight.vectorize.io',
  String bankId = 'hermes-main',
  bool apiKeySet = true,
  bool includeAdvanced = true,
}) => {
  'name': 'hindsight',
  'label': 'Hindsight',
  'fields': [
    {
      'key': 'mode',
      'label': 'Mode',
      'kind': 'select',
      'description': 'Deployment topology for Hindsight.',
      'placeholder': '',
      'required': true,
      'value': mode,
      'is_set': true,
      'options': [
        {'value': 'local_external', 'label': 'Local external', 'description': ''},
        {'value': 'cloud', 'label': 'Cloud', 'description': ''},
        {'value': 'local_embedded', 'label': 'Local embedded', 'description': ''},
      ],
      'url': '',
      'when': null,
    },
    {
      'key': 'api_url',
      'label': 'Local API URL',
      'kind': 'text',
      'description': 'Local Hindsight endpoint.',
      'placeholder': 'http://127.0.0.1:8888',
      'required': true,
      'value': localApiUrl,
      'is_set': true,
      'options': const [],
      'url': '',
      'when': {'mode': 'local_external'},
    },
    {
      'key': 'api_url',
      'label': 'Cloud API URL',
      'kind': 'text',
      'description': 'Hindsight Cloud endpoint.',
      'placeholder': 'https://api.hindsight.vectorize.io',
      'required': true,
      'value': cloudApiUrl,
      'is_set': true,
      'options': const [],
      'url': '',
      'when': {'mode': 'cloud'},
    },
    {
      'key': 'api_key',
      'label': 'API key',
      'kind': 'secret',
      'description': 'Hindsight Cloud bearer key.',
      'placeholder': 'hsk_...',
      'required': true,
      'value': '',
      'is_set': apiKeySet,
      'options': const [],
      'url': '',
      'when': {'mode': 'cloud'},
    },
    {
      'key': 'bank_id',
      'label': 'Bank ID',
      'kind': 'text',
      'description': 'Memory bank identifier.',
      'placeholder': 'default',
      'required': false,
      'value': bankId,
      'is_set': true,
      'options': const [],
      'url': '',
      'when': null,
    },
    {
      'key': 'memory_mode',
      'label': 'Memory mode',
      'kind': 'select',
      'description': 'How facts are retrieved.',
      'placeholder': '',
      'required': false,
      'value': 'hybrid',
      'is_set': true,
      'options': [
        {'value': 'hybrid', 'label': 'Hybrid', 'description': ''},
        {'value': 'reflect', 'label': 'Reflect', 'description': ''},
      ],
      'url': '',
      'when': null,
    },
    {
      'key': 'recall_budget',
      'label': 'Recall budget',
      'kind': 'select',
      'description': 'Search depth budget.',
      'placeholder': '',
      'required': false,
      'value': 'mid',
      'is_set': true,
      'options': [
        {'value': 'low', 'label': 'Low', 'description': ''},
        {'value': 'mid', 'label': 'Mid', 'description': ''},
        {'value': 'high', 'label': 'High', 'description': ''},
      ],
      'url': '',
      'when': null,
    },
    {
      'key': 'auto_recall',
      'label': 'Auto recall',
      'kind': 'boolean',
      'description': 'Inject relevant memories before each turn.',
      'placeholder': '',
      'required': false,
      'value': true,
      'is_set': true,
      'options': const [],
      'url': '',
      'when': null,
    },
    {
      'key': 'auto_retain',
      'label': 'Auto retain',
      'kind': 'boolean',
      'description': 'Save conversation facts automatically.',
      'placeholder': '',
      'required': false,
      'value': true,
      'is_set': true,
      'options': const [],
      'url': '',
      'when': null,
    },
    {
      'key': 'retain_every_n_turns',
      'label': 'Retain every N turns',
      'kind': 'integer',
      'description': 'Turns between retain batches.',
      'placeholder': '1',
      'required': false,
      'value': '2',
      'is_set': true,
      'options': const [],
      'url': '',
      'when': null,
      'minimum': 1,
      'maximum': 50,
    },
    if (includeAdvanced) ...[
      {
        'key': 'dedup_threshold',
        'label': 'Dedup threshold',
        'kind': 'number',
        'description': 'Similarity threshold for deduplication.',
        'placeholder': '0.85',
        'required': false,
        'value': '0.85',
        'is_set': true,
        'options': const [],
        'url': '',
        'when': null,
        'minimum': 0,
        'maximum': 1,
      },
      {
        'key': 'custom_tag',
        'label': 'Custom tag',
        'kind': 'text',
        'description': 'Optional tag attached to retained items.',
        'placeholder': '',
        'required': false,
        'value': '',
        'is_set': false,
        'options': const [],
        'url': '',
        'when': null,
      },
    ],
  ],
  'setup': {
    'pip_dependencies': ['hindsight-client'],
    'python_dependencies_declared': true,
    'external_dependencies': const [],
    'required_env': const [],
    'dependencies_installed': true,
  },
};

void main() {
  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'Review staged memory from the named profile $brightness $scale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 800);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final f = AdministrationFixture();
          var discarded = false;
          f.override = (method, path, query, body) async {
            if (path == 'profiles') {
              return {
                'profiles': [
                  {'name': 'work'},
                ],
              };
            }
            if (path == 'profiles/active') return {'current': 'work'};
            if (path == 'memory/pending') {
              expect(query['profile'], 'work');
              return {
                'write_approval': true,
                'items': [
                  if (!discarded)
                    {
                      'id': '1234abcd',
                      'origin': 'background',
                      'summary': 'New detail',
                      'target': 'user',
                      'operations': [
                        {
                          'target': 'user',
                          'action': 'add',
                          'after': 'Entire entry',
                          'pinned': true,
                          'stale': false,
                        },
                      ],
                    },
                ],
              };
            }
            if (path == 'memory/pending/1234abcd/discard') {
              expect(query['profile'], 'work');
              expect(method, 'POST');
              discarded = true;
              return {'ok': true, 'discarded': 1, 'remaining': 0, 'failed': []};
            }
            if (path == 'learning/graph') return {'memory': [], 'nodes': []};
            if (path == 'memory') return _hindsightMemoryStatus();
            if (path == 'memory/providers/hindsight/config') {
              return _hindsightProviderConfig();
            }
            return {};
          };
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: AdminMemoryPage(profile: f.server.profile('work')),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Pending memory changes'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('New detail'));
          await tester.pumpAndSettle();
          expect(find.text('Entire entry'), findsOneWidget);
          final discard = tester.getRect(find.byTooltip('Discard change'));
          final approve = tester.getRect(find.byTooltip('Approve change'));
          expect(
            approve.left - discard.right,
            greaterThanOrEqualTo(WingSpacing.sm),
          );
          await tester.ensureVisible(find.byTooltip('Discard change'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Discard change'));
          await tester.pumpAndSettle();
          expect(discarded, isFalse);
          await tester.tap(find.byTooltip('Discard'));
          await tester.pumpAndSettle();
          expect(discarded, isTrue);
          expect(find.text('No pending changes.'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  test(
    'pending decisions stay scoped and refresh previews after cleanup warnings',
    () async {
      final fixture = AdministrationFixture();
      final session = PendingMemorySession(fixture.server.profile('work'));
      addTearDown(session.dispose);
      final actions = <String>[];
      var reject = true;
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'work'},
            ],
          };
        }
        if (path == 'profiles/active') return {'current': 'work'};
        expect(query['profile'], 'work');
        if (method == 'GET') {
          expect(path, 'memory/pending');
          return {
            'write_approval': false,
            'items': [
              for (final id in [
                'abcd1234',
                '1234abcd',
                if (!reject) 'bbbbcccc',
              ])
                {
                  'id': id,
                  'target': 'user',
                  'origin': 'background',
                  'summary': 'Change',
                  'operations': [
                    if (id != 'bbbbcccc')
                      {
                        'action': 'patch',
                        'target': 'user',
                        'before': 'Entire entry',
                        'after': 'Entire replacement',
                        'pinned': true,
                        'stale': id == '1234abcd',
                      },
                  ],
                },
            ],
          };
        }
        actions.add(path);
        expect(body!['profile'], 'work');
        return {
          'ok': true,
          'applied': reject ? 0 : 1,
          'failed': [
            if (reject) {'error': 'stale'},
          ],
          'warnings': ['Cleanup failed'],
          'remaining': 3,
        };
      };
      await session.refresh();
      expect(session.gate, isFalse);
      final item = session.items.first;
      expect(item.operations.single.before, 'Entire entry');
      await expectLater(
        session.decide(session.items.last, approve: true),
        throwsA(anything),
      );
      await expectLater(session.decide(item, approve: true), throwsA(anything));
      expect(session.items.first, same(item));
      reject = false;
      await session.decide(item, approve: true);
      expect(session.receipt, contains('Cleanup failed'));
      expect(session.items, hasLength(3));
      expect(session.items.last.canApprove, isFalse);
      await expectLater(
        session.decide(session.items.first, approve: true),
        throwsA(anything),
      );
      expect(actions, List.filled(2, 'memory/pending/abcd1234/approve'));
    },
  );

  group('MemoryLayers models', () {
    test('external provider sentinels treat core names as built-in only', () {
      for (final core in [null, '', '  ', 'default', 'DEFAULT', 'builtin', 'built-in', 'none']) {
        expect(isExternalMemoryProvider(core), isFalse);
        expect(normalizeExternalMemoryProvider(core), '');
      }
      expect(isExternalMemoryProvider('hindsight'), isTrue);
      expect(normalizeExternalMemoryProvider(' hindsight '), 'hindsight');
    });

    test('distinguishes confirmed ready, needs setup, unavailable, missing, and configured unverified', () {
      final ready = MemoryLayersSnapshot.fromResponses(
        memoryStatus: _hindsightMemoryStatus(active: 'hindsight', hindsightStatus: 'ready'),
        config: {
          'memory': {
            'memory_enabled': true,
            'user_profile_enabled': false,
            'provider': 'hindsight',
          },
        },
      );
      expect(ready.verification, MemoryProviderVerification.confirmedReady);
      expect(ready.builtinMemoryBytes, 2187);
      expect(ready.builtinUserBytes, 1377);
      expect(ready.memoryEnabled, isTrue);
      expect(ready.userProfileEnabled, isFalse);

      final needsConfig = MemoryLayersSnapshot.fromResponses(
        memoryStatus: _hindsightMemoryStatus(
          active: 'hindsight',
          hindsightStatus: 'needs_config',
        ),
      );
      expect(needsConfig.verification, MemoryProviderVerification.needsConfig);

      final unverified = MemoryLayersSnapshot.fromResponses(
        config: {
          'memory': {'memory_enabled': true, 'provider': 'hindsight'},
        },
      );
      expect(
        unverified.verification,
        MemoryProviderVerification.configuredUnverified,
      );
      expect(unverified.effectiveExternalProvider, 'hindsight');

      final builtin = MemoryLayersSnapshot.fromResponses(
        memoryStatus: _hindsightMemoryStatus(active: ''),
      );
      expect(builtin.verification, MemoryProviderVerification.builtinOnly);
    });

    test('filters duplicate keys by active when branch and computes summary facts', () {
      final config = MemoryProviderConfig.fromJson(_hindsightProviderConfig());
      final initial = config.initialValues();
      expect(initial['mode'], 'local_external');
      expect(initial['api_url'], 'http://127.0.0.1:8888');

      final localVisible = config.visibleFields(initial);
      final localUrlFields = localVisible.where((f) => f.key == 'api_url').toList();
      expect(localUrlFields, hasLength(1));
      expect(localUrlFields.single.label, 'Local API URL');
      expect(localVisible.any((f) => f.key == 'api_key'), isFalse);

      final cloudValues = {...initial, 'mode': 'cloud'};
      final cloudVisible = config.visibleFields(cloudValues);
      final cloudUrlFields = cloudVisible.where((f) => f.key == 'api_url').toList();
      expect(cloudUrlFields, hasLength(1));
      expect(cloudUrlFields.single.label, 'Cloud API URL');
      expect(cloudVisible.any((f) => f.key == 'api_key'), isTrue);

      final facts = config.summaryFacts();
      expect(
        facts.map((f) => f.key).toList(),
        containsAll(['mode', 'api_url', 'bank_id', 'memory_mode', 'recall_budget', 'auto_recall', 'auto_retain', 'retain_every_n_turns']),
      );
    });
  });

  group('MemoryLayersSession', () {
    test('loads status, config, and active provider schema; switches and saves without blank secrets', () async {
      final f = AdministrationFixture();
      var activeProvider = 'hindsight';
      var bankId = 'hermes-main';
      Map<String, dynamic>? lastProviderSaveBody;
      Map<String, dynamic>? lastSwitchBody;

      f.override = (method, path, query, body) async {
        expect(query['profile'], 'personal');
        if (method == 'GET' && path == 'memory') {
          return _hindsightMemoryStatus(active: activeProvider);
        }
        if (method == 'GET' && path == 'config') {
          return {
            'memory': {
              'memory_enabled': true,
              'user_profile_enabled': true,
              'provider': activeProvider,
            },
          };
        }
        if (method == 'GET' && path == 'memory/providers/hindsight/config') {
          return _hindsightProviderConfig(bankId: bankId);
        }
        if (method == 'PUT' && path == 'memory/provider') {
          lastSwitchBody = body;
          activeProvider = body?['provider'] as String? ?? '';
          return {'ok': true, 'active': activeProvider};
        }
        if (method == 'PUT' && path == 'memory/providers/hindsight/config') {
          lastProviderSaveBody = body;
          final values = body?['values'] as Map?;
          if (values?['bank_id'] is String) {
            bankId = values!['bank_id'] as String;
          }
          activeProvider = 'hindsight';
          return {'ok': true, 'active': 'hindsight'};
        }
        throw StateError('Unexpected $method $path');
      };

      final session = MemoryLayersSession(f.server.profile('personal'));
      addTearDown(session.dispose);

      await session.refresh();
      expect(session.state.snapshot?.verification, MemoryProviderVerification.confirmedReady);
      expect(session.state.activeConfig?.name, 'hindsight');
      expect(session.state.activeConfig?.initialValues()['bank_id'], 'hermes-main');

      final saved = await session.saveProviderConfig(
        'hindsight',
        {'bank_id': 'work-bank', 'api_key': '   '},
      );
      expect(saved, isTrue);
      expect(lastProviderSaveBody, {
        'values': {'bank_id': 'work-bank'},
      });
      expect(session.state.activeConfig?.initialValues()['bank_id'], 'work-bank');

      final switched = await session.switchProvider('');
      expect(switched, isTrue);
      expect(lastSwitchBody, {'provider': ''});
      expect(session.state.snapshot?.verification, MemoryProviderVerification.builtinOnly);
    });

    test('surfaces server 400 detail on unready provider activation and respects disposal', () async {
      final f = AdministrationFixture();
      final held = Completer<Map<String, dynamic>>();
      f.override = (method, path, query, body) async {
        if (method == 'PUT' && path == 'memory/provider') {
          throw const DashboardHttpException(
            400,
            'memory/provider',
            responseDetail:
                "Memory provider 'retaindb' is not ready (needs config). Configure it in the dashboard first.",
          );
        }
        if (method == 'GET' && path == 'memory') return held.future;
        return {'memory': {'memory_enabled': true}};
      };

      final session = MemoryLayersSession(f.server.profile('personal'));
      final switched = await session.switchProvider('retaindb');
      expect(switched, isFalse);
      expect(session.state.actionError, contains('not ready (needs config)'));

      final pending = session.refresh();
      session.dispose();
      held.complete(_hindsightMemoryStatus());
      await pending;
      expect(session.state.snapshot, isNull);
    });

    test(
      'commits snapshot and active provider config atomically and overlaps config with /config',
      () async {
        final f = AdministrationFixture();
        final memoryRead = Completer<Map<String, dynamic>>();
        final configRead = Completer<Map<String, dynamic>>();
        final providerConfigRead = Completer<Map<String, dynamic>>();
        var providerConfigRequested = false;

        f.override = (method, path, query, body) {
          if (method == 'GET' && path == 'memory') return memoryRead.future;
          if (method == 'GET' && path == 'config') return configRead.future;
          if (method == 'GET' && path == 'memory/providers/hindsight/config') {
            providerConfigRequested = true;
            return providerConfigRead.future;
          }
          throw StateError('Unexpected $method $path');
        };

        final session = MemoryLayersSession(f.server.profile('personal'));
        addTearDown(session.dispose);

        final states = <MemoryLayersState>[];
        session.addListener(() => states.add(session.state));

        final pending = session.refresh();
        expect(session.state.loading, isTrue);
        expect(session.state.settled, isFalse);

        // Complete GET /api/memory while GET /api/config is still held:
        // active provider config starts immediately, but snapshot stays hidden.
        memoryRead.complete(_hindsightMemoryStatus(active: 'hindsight'));
        await Future<void>.delayed(Duration.zero);
        expect(providerConfigRequested, isTrue);
        expect(session.state.snapshot, isNull);
        expect(session.state.settled, isFalse);

        // Complete GET /api/config while provider config is still held:
        // still no partial snapshot publication.
        configRead.complete({
          'memory': {
            'memory_enabled': true,
            'user_profile_enabled': true,
            'provider': 'hindsight',
          },
        });
        await Future<void>.delayed(Duration.zero);
        expect(session.state.snapshot, isNull);
        expect(session.state.settled, isFalse);

        // Complete provider config: snapshot + activeConfig publish together.
        providerConfigRead.complete(_hindsightProviderConfig());
        await pending;

        expect(session.state.loading, isFalse);
        expect(session.state.settled, isTrue);
        expect(session.state.snapshot?.effectiveExternalProvider, 'hindsight');
        expect(session.state.activeConfig?.name, 'hindsight');
        // Never emitted a state with snapshot != null and activeConfig == null.
        expect(
          states.where((s) => s.snapshot != null && s.activeConfig == null),
          isEmpty,
        );
      },
    );

    test(
      'saveProviderConfig for active provider does not issue a duplicate config GET',
      () async {
        final f = AdministrationFixture();
        var providerConfigGets = 0;

        f.override = (method, path, query, body) async {
          if (method == 'GET' && path == 'memory') {
            return _hindsightMemoryStatus(active: 'hindsight');
          }
          if (method == 'GET' && path == 'config') {
            return {
              'memory': {'memory_enabled': true, 'provider': 'hindsight'},
            };
          }
          if (method == 'GET' && path == 'memory/providers/hindsight/config') {
            providerConfigGets++;
            return _hindsightProviderConfig();
          }
          if (method == 'PUT' && path == 'memory/providers/hindsight/config') {
            return {'ok': true, 'active': 'hindsight'};
          }
          throw StateError('Unexpected $method $path');
        };

        final session = MemoryLayersSession(f.server.profile('personal'));
        addTearDown(session.dispose);

        await session.refresh();
        expect(providerConfigGets, 1);

        final saved = await session.saveProviderConfig('hindsight', {
          'bank_id': 'updated',
        });
        expect(saved, isTrue);
        expect(providerConfigGets, 2);
      },
    );

    test(
      'starts active provider config fetch in parallel from /config or overview hint and reconciles stale hints',
      () async {
        // Case A: fast /config launches provider config while /memory is held.
        final fA = AdministrationFixture();
        final memoryReadA = Completer<Map<String, dynamic>>();
        final configReadA = Completer<Map<String, dynamic>>();
        final providerConfigReadA = Completer<Map<String, dynamic>>();
        var providerGetsA = 0;

        fA.override = (method, path, query, body) {
          if (method == 'GET' && path == 'memory') return memoryReadA.future;
          if (method == 'GET' && path == 'config') return configReadA.future;
          if (method == 'GET' && path == 'memory/providers/hindsight/config') {
            providerGetsA++;
            return providerConfigReadA.future;
          }
          throw StateError('Unexpected $method $path');
        };

        final sessionA = MemoryLayersSession(fA.server.profile('personal'));
        addTearDown(sessionA.dispose);
        final pendingA = sessionA.refresh();

        configReadA.complete({
          'memory': {
            'memory_enabled': true,
            'user_profile_enabled': true,
            'provider': 'hindsight',
          },
        });
        await Future<void>.delayed(Duration.zero);
        expect(providerGetsA, 1);
        expect(sessionA.state.snapshot, isNull);

        providerConfigReadA.complete(_hindsightProviderConfig());
        memoryReadA.complete(_hindsightMemoryStatus(active: 'hindsight'));
        await pendingA;
        expect(providerGetsA, 1);
        expect(sessionA.state.activeConfig?.name, 'hindsight');

        // Case B: overview config hint launches provider config at t=0 before
        // either /memory or /config completes.
        final fB = AdministrationFixture();
        final profileB = fB.server.profile('personal');
        profileB.inventory.noteConfigMemoryProvider({
          'memory': {'provider': 'hindsight'},
        });
        final memoryReadB = Completer<Map<String, dynamic>>();
        final configReadB = Completer<Map<String, dynamic>>();
        var providerGetsB = 0;

        fB.override = (method, path, query, body) async {
          if (method == 'GET' && path == 'memory') return memoryReadB.future;
          if (method == 'GET' && path == 'config') return configReadB.future;
          if (method == 'GET' && path == 'memory/providers/hindsight/config') {
            providerGetsB++;
            return _hindsightProviderConfig();
          }
          throw StateError('Unexpected $method $path');
        };

        final sessionB = MemoryLayersSession(profileB);
        addTearDown(sessionB.dispose);
        final pendingB = sessionB.refresh();
        await Future<void>.delayed(Duration.zero);
        expect(providerGetsB, 1);
        memoryReadB.complete(_hindsightMemoryStatus(active: 'hindsight'));
        configReadB.complete({
          'memory': {'memory_enabled': true, 'provider': 'hindsight'},
        });
        await pendingB;
        expect(providerGetsB, 1);
        expect(sessionB.state.activeConfig?.name, 'hindsight');

        // Case C: stale overview hint is superseded by authoritative /memory.
        final fC = AdministrationFixture();
        final profileC = fC.server.profile('personal');
        profileC.inventory.noteConfigMemoryProvider({
          'memory': {'provider': 'retaindb'},
        });
        final staleConfigRead = Completer<Map<String, dynamic>>();
        fC.override = (method, path, query, body) async {
          if (method == 'GET' && path == 'memory') {
            return _hindsightMemoryStatus(active: 'hindsight');
          }
          if (method == 'GET' && path == 'config') {
            return {
              'memory': {'memory_enabled': true, 'provider': 'hindsight'},
            };
          }
          if (method == 'GET' && path == 'memory/providers/retaindb/config') {
            return staleConfigRead.future;
          }
          if (method == 'GET' && path == 'memory/providers/hindsight/config') {
            return _hindsightProviderConfig(bankId: 'authoritative-bank');
          }
          throw StateError('Unexpected $method $path');
        };

        final sessionC = MemoryLayersSession(profileC);
        addTearDown(sessionC.dispose);
        await sessionC.refresh();
        expect(sessionC.state.snapshot?.effectiveExternalProvider, 'hindsight');
        expect(
          sessionC.state.activeConfig?.initialValues()['bank_id'],
          'authoritative-bank',
        );
        // Complete the stale speculative read after refresh to drain its lease.
        staleConfigRead.complete({
          'name': 'retaindb',
          'label': 'RetainDB',
          'fields': const [],
        });
        await Future<void>.delayed(Duration.zero);
        expect(sessionC.state.activeConfig?.name, 'hindsight');
      },
    );

    test(
      'concurrent refresh during switchProvider or saveProviderConfig does not wedge busy state',
      () async {
        final f = AdministrationFixture();
        var activeProvider = 'hindsight';
        var bankId = 'hermes-main';
        final holdSwitch = Completer<void>();
        final holdFailedSwitch = Completer<void>();
        final holdSave = Completer<void>();
        var memoryGets = 0;

        f.override = (method, path, query, body) async {
          if (method == 'GET' && path == 'memory') {
            memoryGets++;
            return _hindsightMemoryStatus(active: activeProvider);
          }
          if (method == 'GET' && path == 'config') {
            return {
              'memory': {
                'memory_enabled': true,
                'user_profile_enabled': true,
                'provider': activeProvider,
              },
            };
          }
          if (method == 'GET' && path == 'memory/providers/hindsight/config') {
            return _hindsightProviderConfig(bankId: bankId);
          }
          if (method == 'PUT' && path == 'memory/provider') {
            final requested = body?['provider'] as String? ?? '';
            if (requested == 'retaindb') {
              await holdFailedSwitch.future;
              throw const DashboardHttpException(
                400,
                'memory/provider',
                responseDetail: 'Provider retaindb is not ready.',
              );
            }
            await holdSwitch.future;
            activeProvider = requested;
            return {'ok': true, 'active': activeProvider};
          }
          if (method == 'PUT' && path == 'memory/providers/hindsight/config') {
            await holdSave.future;
            final values = body?['values'] as Map?;
            if (values?['bank_id'] is String) {
              bankId = values!['bank_id'] as String;
            }
            activeProvider = 'hindsight';
            return {'ok': true, 'active': 'hindsight'};
          }
          throw StateError('Unexpected $method $path');
        };

        final session = MemoryLayersSession(f.server.profile('personal'));
        addTearDown(session.dispose);
        await session.refresh();
        final getsBeforeSwitch = memoryGets;

        // Concurrent refresh during successful switchProvider must not wedge _switching.
        final switching = session.switchProvider('');
        await Future<void>.delayed(Duration.zero);
        expect(session.state.switching, isTrue);
        expect(session.state.busy, isTrue);

        await session.refresh();
        expect(memoryGets, getsBeforeSwitch);

        holdSwitch.complete();
        expect(await switching, isTrue);
        expect(session.state.switching, isFalse);
        expect(session.state.busy, isFalse);
        expect(
          session.state.snapshot?.verification,
          MemoryProviderVerification.builtinOnly,
        );

        // Concurrent refresh during a failing switchProvider must also release _switching.
        final failingSwitch = session.switchProvider('retaindb');
        await Future<void>.delayed(Duration.zero);
        expect(session.state.switching, isTrue);

        await session.refresh();
        holdFailedSwitch.complete();
        expect(await failingSwitch, isFalse);
        expect(session.state.switching, isFalse);
        expect(session.state.busy, isFalse);
        expect(session.state.actionError, contains('not ready'));

        // Subsequent saveProviderConfig succeeds and survives a concurrent refresh.
        final saving = session.saveProviderConfig('hindsight', {
          'bank_id': 'after-switch',
        });
        await Future<void>.delayed(Duration.zero);
        expect(session.state.savingConfig, isTrue);

        await session.refresh();
        holdSave.complete();
        expect(await saving, isTrue);
        expect(session.state.savingConfig, isFalse);
        expect(session.state.busy, isFalse);
        expect(
          session.state.activeConfig?.initialValues()['bank_id'],
          'after-switch',
        );
      },
    );
  });

  group('AdminMemoryPage & AdminMemoryProviderConfigPage widgets', () {
    testWidgets('shows MemoryLayersCard with summary facts even when retained memories are empty and switches provider', (tester) async {
      final f = AdministrationFixture();
      var active = 'hindsight';
      f.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'learning/graph') {
          return {'memory': const [], 'nodes': const []};
        }
        if (method == 'GET' && path == 'memory') {
          return _hindsightMemoryStatus(active: active);
        }
        if (method == 'GET' && path == 'config') {
          return {
            'memory': {
              'memory_enabled': true,
              'user_profile_enabled': true,
              'provider': active,
            },
          };
        }
        if (method == 'GET' && path == 'memory/providers/hindsight/config') {
          return _hindsightProviderConfig();
        }
        if (method == 'PUT' && path == 'memory/provider') {
          active = body?['provider'] as String? ?? '';
          return {'ok': true, 'active': active};
        }
        throw StateError('Unexpected $method $path');
      };

      await tester.pumpWidget(
        MaterialApp(
          home: AdminMemoryPage(profile: f.server.profile('personal')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Built-in layer'), findsOneWidget);
      expect(find.textContaining('MEMORY.md (On, 2.1 KB)'), findsOneWidget);
      expect(find.text('Hindsight'), findsOneWidget);
      expect(find.text('Confirmed ready'), findsOneWidget);
      expect(find.text('Provider configuration'), findsOneWidget);
      expect(find.textContaining('Bank ID: hermes-main'), findsOneWidget);
      expect(find.text('Nothing remembered yet'), findsOneWidget);

      await tester.tap(find.byTooltip('Switch memory provider'));
      await tester.pumpAndSettle();
      expect(find.text('Built-in only'), findsOneWidget);
      expect(find.text('Retaindb'), findsOneWidget);

      await tester.tap(find.text('Built-in only'));
      await tester.pumpAndSettle();

      expect(active, '');
      expect(find.text('Built-in only'), findsOneWidget);
      expect(find.text('Provider configuration'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('schema editor swaps duplicate keys on mode switch, hides advanced fields, and submits values map', (tester) async {
      final f = AdministrationFixture();
      Map<String, dynamic>? savedBody;
      var savedMode = 'local_external';
      var savedCloudUrl = 'https://api.hindsight.vectorize.io';

      f.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'memory') {
          return _hindsightMemoryStatus(active: 'hindsight');
        }
        if (method == 'GET' && path == 'config') {
          return {'memory': {'memory_enabled': true, 'provider': 'hindsight'}};
        }
        if (method == 'GET' && path == 'memory/providers/hindsight/config') {
          return _hindsightProviderConfig(
            mode: savedMode,
            cloudApiUrl: savedCloudUrl,
          );
        }
        if (method == 'PUT' && path == 'memory/providers/hindsight/config') {
          savedBody = body;
          final values = body?['values'] as Map?;
          if (values?['mode'] is String) savedMode = values!['mode'] as String;
          if (values?['api_url'] is String) {
            savedCloudUrl = values!['api_url'] as String;
          }
          return {'ok': true, 'active': 'hindsight'};
        }
        throw StateError('Unexpected $method $path');
      };

      await tester.pumpWidget(
        MaterialApp(
          home: AdminMemoryProviderConfigPage(
            profile: f.server.profile('personal'),
            providerName: 'hindsight',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Local API URL *'), findsOneWidget);
      expect(find.text('Cloud API URL *'), findsNothing);
      expect(find.text('API key *'), findsNothing);

      // Switch Mode from Local external -> Cloud.
      await tester.tap(find.byKey(const ValueKey('provider-select:mode#0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cloud').last);
      await tester.pumpAndSettle();

      expect(find.text('Local API URL *'), findsNothing);
      expect(find.text('Cloud API URL *'), findsOneWidget);
      expect(find.text('API key *'), findsOneWidget);
      expect(find.text('Set on server'), findsOneWidget);

      // Update Cloud API URL while leaving secret blank.
      await tester.enterText(
        find.byKey(const ValueKey('provider-field:api_url#2')),
        'https://cloud.example.test',
      );
      await tester.pump();

      // Scroll down to verify collapsible Advanced fields section.
      final listScrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Advanced fields (2)'),
        200,
        scrollable: listScrollable,
      );
      expect(find.text('Advanced fields (2)'), findsOneWidget);
      expect(find.text('Dedup threshold'), findsNothing);

      await tester.tap(find.byTooltip('Save changes'));
      await tester.pumpAndSettle();

      expect(savedBody, isNotNull);
      final submittedValues = savedBody!['values'] as Map<String, dynamic>;
      expect(submittedValues['mode'], 'cloud');
      expect(submittedValues['api_url'], 'https://cloud.example.test');
      expect(submittedValues.containsKey('api_key'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'holds reveal through all initial reads in both completion orders without layout jump or premature Wing settle',
      (tester) async {
        for (final memoriesFirst in [true, false]) {
          final f = AdministrationFixture();
          final graphRead = Completer<Map<String, dynamic>>();
          final memoryRead = Completer<Map<String, dynamic>>();
          final configRead = Completer<Map<String, dynamic>>();
          final providerConfigRead = Completer<Map<String, dynamic>>();

          f.override = (method, path, query, body) {
            if (method == 'GET' && path == 'learning/graph') {
              return graphRead.future;
            }
            if (method == 'GET' && path == 'memory') return memoryRead.future;
            if (method == 'GET' && path == 'config') return configRead.future;
            if (method == 'GET' &&
                path == 'memory/providers/hindsight/config') {
              return providerConfigRead.future;
            }
            throw StateError('Unexpected $method $path');
          };

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(Brightness.dark),
              home: StudioLoadingFrame(
                child: AdminMemoryPage(
                  key: ValueKey('memory-order-$memoriesFirst'),
                  profile: f.server.profile('personal'),
                ),
              ),
            ),
          );
          await tester.pump();

          // Frame 0: destination header is immediate, Wing pulses, pulsing
          // skeleton placeholders reserve the layout (never a blank black body).
          expect(find.text('Memory'), findsOneWidget);
          expect(find.byType(StudioLoading), findsOneWidget);
          expect(
            find.byKey(const ValueKey('memory-loading-placeholder')),
            findsOneWidget,
          );
          expect(find.byType(StudioSkeletonBar), findsWidgets);
          expect(find.text('Search memories'), findsNothing);
          expect(find.text('Built-in layer'), findsNothing);

          if (memoriesFirst) {
            // Exact sequence from the recorded regression:
            // 1. learning/graph finishes first -> must NOT jump to y=0 or stop Wing.
            graphRead.complete(currentMemoryGraph());
            await tester.pump();
            await tester.pump();
            expect(find.byType(StudioLoading), findsOneWidget);
            expect(find.text('Search memories'), findsNothing);

            // 2. memory + config finish -> must NOT paint "Loading provider settings…".
            memoryRead.complete(_hindsightMemoryStatus(active: 'hindsight'));
            configRead.complete({
              'memory': {
                'memory_enabled': true,
                'user_profile_enabled': true,
                'provider': 'hindsight',
              },
            });
            await tester.pump();
            await tester.pump();
            expect(find.byType(StudioLoading), findsOneWidget);
            expect(find.text('Loading provider settings…'), findsNothing);
            expect(find.text('Search memories'), findsNothing);

            // 3. provider config finishes -> everything reveals together once.
            providerConfigRead.complete(_hindsightProviderConfig());
          } else {
            // Reverse order: layers + provider config finish before memories.
            memoryRead.complete(_hindsightMemoryStatus(active: 'hindsight'));
            configRead.complete({
              'memory': {
                'memory_enabled': true,
                'user_profile_enabled': true,
                'provider': 'hindsight',
              },
            });
            providerConfigRead.complete(_hindsightProviderConfig());
            await tester.pump();
            await tester.pump();
            expect(find.byType(StudioLoading), findsOneWidget);
            expect(find.text('Built-in layer'), findsNothing);

            graphRead.complete(currentMemoryGraph());
          }

          await tester.pump();
          await tester.pump();
          final cardRectOnReveal = tester.getRect(
            find.byType(MemoryLayersCard),
          );
          final searchRectOnReveal = tester.getRect(
            find.widgetWithText(TextField, 'Search memories'),
          );

          await tester.pumpAndSettle();
          expect(find.byType(StudioLoading), findsNothing);
          expect(
            find.byKey(const ValueKey('memory-loading-placeholder')),
            findsNothing,
          );
          expect(find.byType(StudioSkeletonBar), findsNothing);
          expect(find.text('Built-in layer'), findsOneWidget);
          expect(find.text('Hindsight'), findsOneWidget);
          expect(find.text('Confirmed ready'), findsOneWidget);
          expect(find.text('Provider configuration'), findsOneWidget);
          expect(find.textContaining('Bank ID: hermes-main'), findsOneWidget);
          expect(find.text('Loading provider settings…'), findsNothing);
          expect(find.text('First memory'), findsOneWidget);

          // Geometry stays pixel-identical from reveal through settle.
          expect(
            tester.getRect(find.byType(MemoryLayersCard)),
            cardRectOnReveal,
          );
          expect(
            tester.getRect(find.widgetWithText(TextField, 'Search memories')),
            searchRectOnReveal,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'keeps stable geometry during explicit refresh, layers retry, reduced motion, and route disposal',
      (tester) async {
        final f = AdministrationFixture();
        var graphReads = 0;
        Completer<Map<String, dynamic>>? heldGraphRefresh;
        var failLayers = true;
        Completer<Map<String, dynamic>>? heldLayersRetry;

        f.override = (method, path, query, body) async {
          if (method == 'GET' && path == 'learning/graph') {
            graphReads++;
            if (heldGraphRefresh != null) return heldGraphRefresh.future;
            return currentMemoryGraph();
          }
          if (method == 'GET' && path == 'memory') {
            if (heldLayersRetry != null) return heldLayersRetry.future;
            if (failLayers) {
              throw const DashboardHttpException(404, 'memory');
            }
            return _hindsightMemoryStatus(active: '');
          }
          if (method == 'GET' && path == 'config') {
            if (failLayers) {
              throw const DashboardHttpException(404, 'config');
            }
            return {
              'memory': {'memory_enabled': true, 'user_profile_enabled': true},
            };
          }
          throw StateError('Unexpected $method $path');
        };

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                disableAnimations: true,
                textScaler: TextScaler.linear(2.0),
              ),
              child: StudioLoadingFrame(
                child: AdminMemoryPage(profile: f.server.profile('personal')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Layers failed, yet retained memories are immediately usable.
        expect(find.text('Memory layers'), findsOneWidget);
        expect(find.text('First memory'), findsOneWidget);
        final errorCardRect = tester.getRect(find.byType(MemoryLayersCard));
        final searchRect = tester.getRect(
          find.widgetWithText(TextField, 'Search memories'),
        );

        // Retry memory layers while held: error card stays mounted at exact rect,
        // header Wing pulses, and repeat retry is disabled.
        heldLayersRetry = Completer<Map<String, dynamic>>();
        failLayers = false;
        await tester.tap(find.byTooltip('Retry memory layers'));
        await tester.pump();
        await tester.pump();
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(tester.getRect(find.byType(MemoryLayersCard)), errorCardRect);
        expect(
          tester.getRect(find.widgetWithText(TextField, 'Search memories')),
          searchRect,
        );
        heldLayersRetry.complete(_hindsightMemoryStatus(active: ''));
        heldLayersRetry = null;
        await tester.pumpAndSettle();
        expect(find.byType(StudioLoading), findsNothing);
        expect(find.text('Built-in layer'), findsOneWidget);

        // Explicit pull-to-refresh while held: header Wing pulses, geometry stays fixed.
        final settledCardRect = tester.getRect(find.byType(MemoryLayersCard));
        final settledSearchRect = tester.getRect(
          find.widgetWithText(TextField, 'Search memories'),
        );
        expect(find.text('Refresh memories'), findsNothing);
        heldGraphRefresh = Completer<Map<String, dynamic>>();
        await pullToRefresh(tester);
        expect(find.byType(StudioLoading), findsOneWidget);
        // Repeat pull ignored while refreshing.
        final readsBeforeRepeat = graphReads;
        await pullToRefresh(tester);
        expect(graphReads, readsBeforeRepeat);

        heldGraphRefresh.complete(currentMemoryGraph());
        heldGraphRefresh = null;
        await tester.pumpAndSettle();
        expect(find.byType(StudioLoading), findsNothing);
        expect(tester.getRect(find.byType(MemoryLayersCard)), settledCardRect);
        expect(
          tester.getRect(find.widgetWithText(TextField, 'Search memories')),
          settledSearchRect,
        );

        // Disposal while initial reads are held must not throw.
        final heldOpen = Completer<Map<String, dynamic>>();
        f.override = (method, path, query, body) => heldOpen.future;
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: AdminMemoryPage(
                key: const ValueKey('disposed-memory'),
                profile: f.server.profile('personal'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        heldOpen.complete(currentMemoryGraph());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reopens instantaneously from per-profile cache with quiet background refresh and isolates other profiles',
      (tester) async {
        final f = AdministrationFixture();
        Completer<Map<String, dynamic>>? heldGraph;
        Completer<Map<String, dynamic>>? heldMemory;
        Completer<Map<String, dynamic>>? heldConfig;
        Completer<Map<String, dynamic>>? heldProviderConfig;
        var bankId = 'hermes-main';

        f.override = (method, path, query, body) async {
          if (method == 'GET' && path == 'learning/graph') {
            if (heldGraph != null) return heldGraph.future;
            return currentMemoryGraph();
          }
          if (method == 'GET' && path == 'memory') {
            if (heldMemory != null) return heldMemory.future;
            return _hindsightMemoryStatus(active: 'hindsight');
          }
          if (method == 'GET' && path == 'config') {
            if (heldConfig != null) return heldConfig.future;
            return {
              'memory': {
                'memory_enabled': true,
                'user_profile_enabled': true,
                'provider': 'hindsight',
              },
            };
          }
          if (method == 'GET' && path == 'memory/providers/hindsight/config') {
            if (heldProviderConfig != null) return heldProviderConfig.future;
            return _hindsightProviderConfig(bankId: bankId);
          }
          throw StateError('Unexpected $method $path');
        };

        // First cold open populates the per-profile cache.
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: AdminMemoryPage(
                key: const ValueKey('cold-visit'),
                profile: f.server.profile('personal'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Bank ID: hermes-main'), findsOneWidget);
        expect(find.text('First memory'), findsOneWidget);

        // Leave the page, then reopen the same profile while all reads are held.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        heldGraph = Completer<Map<String, dynamic>>();
        heldMemory = Completer<Map<String, dynamic>>();
        heldConfig = Completer<Map<String, dynamic>>();
        heldProviderConfig = Completer<Map<String, dynamic>>();
        bankId = 'hermes-refreshed';

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: AdminMemoryPage(
                key: const ValueKey('warm-visit'),
                profile: f.server.profile('personal'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Frame 0: warm cached layers, facts, search and memories render
        // immediately, and the background refresh stays quiet (no header Wing).
        expect(find.byType(StudioLoading), findsNothing);
        expect(find.text('Built-in layer'), findsOneWidget);
        expect(find.text('Hindsight'), findsOneWidget);
        expect(find.textContaining('Bank ID: hermes-main'), findsOneWidget);
        expect(find.text('First memory'), findsOneWidget);
        final searchRectWarm = tester.getRect(
          find.widgetWithText(TextField, 'Search memories'),
        );

        // Complete the quiet background refresh -> updated fact appears in place.
        heldGraph.complete(currentMemoryGraph());
        heldMemory.complete(_hindsightMemoryStatus(active: 'hindsight'));
        heldConfig.complete({
          'memory': {
            'memory_enabled': true,
            'user_profile_enabled': true,
            'provider': 'hindsight',
          },
        });
        heldProviderConfig.complete(_hindsightProviderConfig(bankId: bankId));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Bank ID: hermes-refreshed'),
          findsOneWidget,
        );
        expect(
          tester.getRect(find.widgetWithText(TextField, 'Search memories')),
          searchRectWarm,
        );

        // A different profile on the same server stays isolated (starts cold).
        heldGraph = Completer<Map<String, dynamic>>();
        heldMemory = Completer<Map<String, dynamic>>();
        heldConfig = Completer<Map<String, dynamic>>();
        heldProviderConfig = Completer<Map<String, dynamic>>();
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: AdminMemoryPage(
                key: const ValueKey('other-profile'),
                profile: f.server.profile('work'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(find.text('Built-in layer'), findsNothing);
        expect(find.text('First memory'), findsNothing);

        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        heldGraph.complete(currentMemoryGraph());
        heldMemory.complete(_hindsightMemoryStatus(active: ''));
        heldConfig.complete({
          'memory': {'memory_enabled': true},
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    const capturePreviews = bool.fromEnvironment(
      'WING_CAPTURE_MEMORY_PREVIEWS',
    );
    testWidgets(
      'renders AdminMemoryPage previews across themes, loading, error and enlarged text',
      skip: !capturePreviews,
      (tester) async {
        await tester.runAsync(() async {
          for (final (family, path) in const [
            ('Roboto', 'build/studio-roboto.ttf'),
            ('MaterialIcons', 'build/studio-icons.otf'),
            ('monospace', 'build/studio-mono.ttf'),
          ]) {
            final file = File(path);
            if (file.existsSync()) {
              await (FontLoader(family)..addFont(
                    file.readAsBytes().then((b) => b.buffer.asByteData()),
                  ))
                  .load();
            }
          }
        });

        Future<void> snap(String name) async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('memory-preview-boundary')),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final out = File('build/design-previews/admin-memory/$name.png');
            await out.parent.create(recursive: true);
            await out.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        Future<void> renderCase({
          required String name,
          required Brightness brightness,
          required Size size,
          required double textScale,
          bool holdLoading = false,
          bool failLayers = false,
        }) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final f = AdministrationFixture();
          final held = Completer<Map<String, dynamic>>();
          f.override = (method, path, query, body) async {
            if (holdLoading) return held.future;
            if (method == 'GET' && path == 'learning/graph') {
              return currentMemoryGraph();
            }
            if (method == 'GET' && path == 'memory') {
              if (failLayers) {
                throw const DashboardHttpException(404, 'memory');
              }
              return _hindsightMemoryStatus(active: 'hindsight');
            }
            if (method == 'GET' && path == 'config') {
              if (failLayers) {
                throw const DashboardHttpException(404, 'config');
              }
              return {
                'memory': {
                  'memory_enabled': true,
                  'user_profile_enabled': true,
                  'provider': 'hindsight',
                },
              };
            }
            if (method == 'GET' &&
                path == 'memory/providers/hindsight/config') {
              return _hindsightProviderConfig();
            }
            throw StateError('Unexpected $method $path');
          };

          await tester.pumpWidget(
            RepaintBoundary(
              key: const ValueKey('memory-preview-boundary'),
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: wingTheme(brightness),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: size,
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: StudioLoadingFrame(
                    child: AdminMemoryPage(
                      key: ValueKey('preview-$name'),
                      profile: f.server.profile('personal'),
                    ),
                  ),
                ),
              ),
            ),
          );
          if (holdLoading) {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 200));
            await snap(name);
            held.complete(currentMemoryGraph());
          } else {
            await tester.pumpAndSettle();
            await snap(name);
          }
          expect(tester.takeException(), isNull);
        }

        await renderCase(
          name: 'dark-1x-loading',
          brightness: Brightness.dark,
          size: const Size(390, 844),
          textScale: 1.0,
          holdLoading: true,
        );
        await renderCase(
          name: 'dark-1x-settled',
          brightness: Brightness.dark,
          size: const Size(390, 844),
          textScale: 1.0,
        );
        await renderCase(
          name: 'light-1x-settled',
          brightness: Brightness.light,
          size: const Size(390, 844),
          textScale: 1.0,
        );
        await renderCase(
          name: 'dark-2x-settled',
          brightness: Brightness.dark,
          size: const Size(320, 690),
          textScale: 2.0,
        );
        await renderCase(
          name: 'light-2x-error',
          brightness: Brightness.light,
          size: const Size(320, 690),
          textScale: 2.0,
          failLayers: true,
        );
      },
    );

    testWidgets(
      'provider switcher sheet shows pulsating StudioOperationBanner on frame 0 and clears cleanly on failure and success',
      (tester) async {
        final f = AdministrationFixture();
        var active = 'hindsight';
        Completer<void>? switchGate;
        var failSwitch = false;
        f.override = (method, path, query, body) async {
          if (method == 'GET' && path == 'learning/graph') {
            return {'memory': const [], 'nodes': const []};
          }
          if (method == 'GET' && path == 'memory') {
            return _hindsightMemoryStatus(active: active);
          }
          if (method == 'GET' && path == 'config') {
            return {
              'memory': {
                'memory_enabled': true,
                'user_profile_enabled': true,
                'provider': active,
              },
            };
          }
          if (method == 'GET' && path == 'memory/providers/hindsight/config') {
            return _hindsightProviderConfig();
          }
          if (method == 'PUT' && path == 'memory/provider') {
            if (switchGate case final gate?) await gate.future;
            if (failSwitch) {
              throw const DashboardHttpException(
                400,
                'memory/provider',
                responseDetail: 'Switch rejected by server.',
              );
            }
            active = body?['provider'] as String? ?? '';
            return {'ok': true, 'active': active};
          }
          throw StateError('Unexpected $method $path');
        };

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: AdminMemoryPage(profile: f.server.profile('personal')),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Switch memory provider'));
        await tester.pumpAndSettle();

        // Held failure: frame-0 pulsating banner inside sheet, no progress ring, clears on error.
        failSwitch = true;
        switchGate = Completer<void>();
        await tester.tap(find.text('Built-in only'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.byType(StudioOperationBanner), findsOneWidget);
        expect(
          find.byKey(const ValueKey('studio-operation-pulse-box')),
          findsOneWidget,
        );
        expect(find.text('Switching memory provider…'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        switchGate.complete();
        switchGate = null;
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('studio-operation-banner')),
          findsNothing,
        );
        expect(find.text('Switch rejected by server.'), findsOneWidget);

        // Held success: frame-0 pulsating banner -> closes sheet cleanly when done.
        failSwitch = false;
        switchGate = Completer<void>();
        await tester.tap(find.text('Built-in only'));
        await tester.pump();
        expect(find.byType(StudioOperationBanner), findsOneWidget);
        expect(
          find.byKey(const ValueKey('studio-operation-pulse-box')),
          findsOneWidget,
        );
        expect(find.text('Switching memory provider…'), findsOneWidget);

        switchGate.complete();
        switchGate = null;
        await tester.pumpAndSettle();

        expect(active, '');
        expect(find.text('Memory provider'), findsNothing);
        expect(
          find.byKey(const ValueKey('studio-operation-banner')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
