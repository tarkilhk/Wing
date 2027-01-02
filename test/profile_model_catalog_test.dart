import 'package:wing/core/services/administration_repository.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/chat_intelligence.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/model_catalog.dart';
import 'package:wing/core/models/model_choice.dart';
import 'package:wing/core/models/models_dev_prices.dart';
import 'package:wing/core/models/model_catalog_details.dart';
import 'package:wing/core/models/subscription_quota.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_model_catalog.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/widgets/chat_intelligence_picker.dart';
import 'support/canonical_gateway_fixture.dart';
import 'support/wing_client_identity_fixture.dart';

Map<String, dynamic> payload(String model) => {
  'providers': [
    {
      'slug': 'openai-codex',
      'name': 'OpenAI subscription',
      'models': [model],
    },
  ],
};

void main() {
  test('plan allowances preserve exhausted gauges and exact model routes', () {
    final catalog = ModelCatalog.fromOptions({
      'providers': [
        {
          'slug': 'nous',
          'name': 'Nous',
          'models': ['large', 'free'],
          'usage_levels': {'large': 'top_tier', 'free': 'free'},
          'plan_usage': {
            'kind': 'usage_window',
            'plan': 'Plus',
            'featured_model_ids': ['free'],
            'credits_pay': false,
            'gauges': [
              {
                'label': 'day',
                'left_fraction': 0,
                'scope': 'all',
                'resets_at_ms': 1793203200000,
              },
              {'label': 'top_tier', 'left_fraction': 0.25, 'scope': 'top_tier'},
            ],
          },
        },
        {
          'slug': 'other',
          'name': 'Other',
          'models': ['large'],
        },
      ],
    });
    final plan = catalog.provider('nous')!.planUsage!;
    expect(plan.gauges.first.leftFraction, 0);
    expect(plan.gauges.first.resetsAt!.millisecondsSinceEpoch, 1793203200000);
    expect(plan.creditsPay, isFalse);
    expect(catalog.choice('nous', 'large')!.allowanceLabel, 'Large');
    expect(catalog.choice('nous', 'free')!.recommended, isTrue);
    expect(catalog.choices.map((choice) => choice.model), [
      'free',
      'large',
      'large',
    ]);
    expect(catalog.choice('nous', 'free')!.allowanceGauges, isEmpty);
    expect(catalog.choice('nous', 'large')!.allowanceGauges, hasLength(2));
    expect(
      catalog.choice('nous', 'large')!.planLimitLabel,
      'Allowance used up',
    );
    expect(catalog.choice('nous', 'free')!.planLimitLabel, isNull);
    expect(catalog.choice('other', 'large')!.allowanceLabel, isNull);
    expect(catalog.choice('other', 'large')!.recommended, isFalse);
  });
  test('plan parsing rejects unknown kinds and invalid reset timestamps', () {
    expect(PlanUsage.parse({'kind': 'unknown'}), isNull);
    final plan = PlanUsage.parse({
      'kind': 'usage_window',
      'gauges': [
        {
          'label': 'day',
          'scope': 'all',
          'left_fraction': 0,
          'resets_at_ms': 9223372036854775807,
        },
      ],
    })!;
    expect(plan.gauges.single.resetsAt, isNull);
    final gauge85 = CurrentPlanGauge.parse({
      'id': 'day',
      'label': 'Daily',
      'used_bp': 8500,
    })!;
    expect(gauge85.usedBasisPoints, 8500);
    expect(
      ProviderQuotaSnapshot.fromCurrentPlanGauge(
        gauge85,
        providerSlug: 'nous',
        providerName: 'Nous',
      ).meters.single.usedPercent,
      85.0,
    );
    expect(
      CurrentPlanGauge.parse({
        'id': 'day',
        'label': 'Daily',
        'used_bp': double.nan,
      }),
      isNull,
    );
    final gaugeNearFull = CurrentPlanGauge.parse({
      'id': 'day',
      'label': 'Daily',
      'used_bp': 9999,
    })!;
    expect(gaugeNearFull.usedBasisPoints, 9999);
    expect(
      ProviderQuotaSnapshot.fromCurrentPlanGauge(
        gaugeNearFull,
        providerSlug: 'nous',
        providerName: 'Nous',
      ).meters.single.valueLabel,
      '100% used',
    );
    final gaugeTiny = CurrentPlanGauge.parse({
      'id': 'day',
      'label': 'Daily',
      'used_bp': 1,
    })!;
    expect(gaugeTiny.usedBasisPoints, 1);
    expect(
      ProviderQuotaSnapshot.fromCurrentPlanGauge(
        gaugeTiny,
        providerSlug: 'nous',
        providerName: 'Nous',
      ).meters.single.valueLabel,
      '<1% used',
    );
  });
  final scope = WorkspaceScope(
    connectionId: 'one',
    connectionIdentity: 'identity',
    profileName: 'work',
  );
  test('closing during public rate enrichment fences publication', () async {
    final held = Completer<ModelsDevPrices>();
    final pricingEntered = Completer<void>();
    final owner = ProfileModelCatalog(
      scope: scope,
      read: ({required refresh, required explicitOnly}) async =>
          payload('example'),
      apiPricing: ({refresh = false}) {
        pricingEntered.complete();
        return held.future;
      },
    );
    final pending = expectLater(owner.load(), throwsStateError);
    await pricingEntered.future;
    owner.close();
    held.complete(ModelsDevPrices({}));
    await pending;
    expect(owner.snapshot, isNull);
  });

  test(
    'refresh supersedes old rate enrichment as well as backend reads',
    () async {
      final held = <Completer<ModelsDevPrices>>[];
      final entered = [Completer<void>(), Completer<void>()];
      final owner = ProfileModelCatalog(
        scope: scope,
        read: ({required refresh, required explicitOnly}) async =>
            payload('example'),
        apiPricing: ({refresh = false}) {
          final next = Completer<ModelsDevPrices>();
          held.add(next);
          entered[held.length - 1].complete();
          return next.future;
        },
      );
      final old = expectLater(owner.load(), throwsStateError);
      await entered[0].future;
      final fresh = owner.load(refresh: true);
      await entered[1].future;
      final rates = ModelsDevPrices.fromJson({
        'openai': {
          'models': {
            'example': {
              'cost': {'input': 2, 'output': 10, 'cache_read': 0.2},
            },
          },
        },
      });
      held[1].complete(rates);
      expect((await fresh).apiPrices.models['example']!.inputUsdPerMillion, 2);
      held[0].complete(ModelsDevPrices({}));
      await old;
      expect(owner.snapshot!.apiPrices, same(rates));
      owner.close();
    },
  );
  test(
    'administration consumers share only their captured profile owner and cannot reopen it after close',
    () async {
      final queries = <Map<String, String>>[];
      final repository = AdministrationRepository(
        connectionId: 'one',
        connectionIdentity: 'identity',
        connectionLabel: 'Test',
        request: (method, endpoint, query, body) async {
          expect(endpoint, 'model/options');
          queries.add(Map.of(query));
          return payload('gpt-6-astra');
        },
        settingsWrite: (_, _, _, _) async =>
            throw StateError('Unexpected write'),
        ownedMutation: (_, _, _, _, _, _) async =>
            throw StateError('Unexpected mutation'),
        gateway: (_) => throw StateError('No socket needed'),
      );
      final work = repository.profile('work').modelCatalog;
      expect(identical(work, repository.profile('work').modelCatalog), isTrue);
      expect(
        identical(work, repository.profile('personal').modelCatalog),
        isFalse,
      );
      await work.load(explicitOnly: true, refresh: true);
      expect(queries.single, {
        'profile': 'work',
        'explicit_only': '1',
        'refresh': '1',
      });
      repository.close();
      await expectLater(work.load(), throwsStateError);
      expect(() => repository.profile('work').modelCatalog, throwsStateError);
      expect(queries, hasLength(1));
    },
  );
  test(
    'concurrent consumers share reads; refresh supersedes held results',
    () async {
      final requests = <Completer<Map<String, dynamic>>>[];
      final refreshes = <bool>[];
      final owner = ProfileModelCatalog(
        scope: scope,
        read: ({required refresh, required explicitOnly}) {
          refreshes.add(refresh);
          final request = Completer<Map<String, dynamic>>();
          requests.add(request);
          return request.future;
        },
      );
      final first = owner.load();
      expect(identical(first, owner.load()), isTrue);
      final old = expectLater(first, throwsStateError);
      final refreshed = owner.load(refresh: true);
      requests[1].complete(payload('gpt-6-astra'));
      await refreshed;
      requests[0].complete(payload('gpt-5.6-sol'));
      await old;
      expect(owner.snapshot!.choices.single.model, 'gpt-6-astra');
      expect(refreshes, [false, true]);
      expect(owner.scope, scope);
      owner.close();
    },
  );
  test(
    'explicit and chat policies never share pending reads or snapshots',
    () async {
      final held = <bool, Completer<Map<String, dynamic>>>{};
      final owner = ProfileModelCatalog(
        scope: scope,
        read: ({required refresh, required explicitOnly}) =>
            (held[explicitOnly] = Completer<Map<String, dynamic>>()).future,
      );
      final chat = owner.load();
      final explicit = owner.load(explicitOnly: true);
      held[true]!.complete(payload('gpt-5.6-sol'));
      expect((await explicit).choices.single.model, 'gpt-5.6-sol');
      expect(owner.snapshot, isNull);
      held[false]!.complete(payload('gpt-6-astra'));
      await chat;
      expect(owner.snapshot!.choices.single.model, 'gpt-6-astra');
      owner.close();
    },
  );
  test(
    'a synchronous transport failure does not poison the next load',
    () async {
      var calls = 0;
      final owner = ProfileModelCatalog(
        scope: scope,
        read: ({required refresh, required explicitOnly}) {
          if (++calls == 1) throw StateError('Closed request');
          return Future.value(payload('gpt-6-astra'));
        },
      );
      await expectLater(owner.load(), throwsStateError);
      expect((await owner.load()).choices.single.model, 'gpt-6-astra');
      expect(calls, 2);
      owner.close();
    },
  );
  test(
    'failed reads retain last snapshot; close fences pending completion',
    () async {
      var fail = false;
      final held = Completer<Map<String, dynamic>>();
      var hold = false;
      final owner = ProfileModelCatalog(
        scope: scope,
        read: ({required refresh, required explicitOnly}) async {
          if (hold) return held.future;
          if (fail) throw StateError('offline');
          return payload('gpt-6-astra');
        },
      );
      await owner.load();
      fail = true;
      await expectLater(owner.load(), throwsStateError);
      expect(owner.snapshot!.choices.single.model, 'gpt-6-astra');
      hold = true;
      final pending = expectLater(owner.load(), throwsStateError);
      owner.close();
      held.complete(payload('gpt-5.6-sol'));
      await pending;
      expect(owner.snapshot, isNull);
      await expectLater(owner.load(), throwsStateError);
    },
  );
  test(
    'pool quotas remain per account; optional and malformed fields stay absent',
    () {
      final catalog = ModelCatalog.fromOptions({
        'providers': [
          {
            'slug': 'openai-codex',
            'name': 'Subscription',
            'models': ['gpt-6-astra'],
            'usage': {
              'accounts': [
                {
                  'id': 'a',
                  'label': 'Personal',
                  'state': 'ready',
                  'windows': [
                    {
                      'label': '5h',
                      'used_percent': 12.5,
                      'scope': 'account',
                      'resets_at': '2026-10-07T15:00:00Z',
                    },
                  ],
                },
                {
                  'id': 'b',
                  'label': 'Work',
                  'state': 'limited',
                  'windows': [
                    {'label': 'Week', 'used_percent': 100, 'scope': 'account'},
                  ],
                  'resets_at': '2026-10-08T15:00:00Z',
                },
                {'id': 'c', 'label': '', 'state': 'unavailable', 'windows': []},
              ],
            },
            'pricing': {
              'gpt-6-astra': {'input': r'$5.00', 'output': null, 'free': false},
            },
          },
        ],
      });
      final usage = catalog.provider('openai-codex')!.usage!;
      expect(usage.windows, isEmpty);
      expect(usage.accounts, hasLength(3));
      expect(usage.accounts.first.windows.single.usedPercent, 12.5);
      expect(usage.accounts[1].state, AccountUsageState.limited);
      expect(usage.accounts[1].resetsAt, DateTime.utc(2026, 10, 8, 15));
      expect(usage.accounts.last.windows, isEmpty);
      expect(catalog.choices.single.controls, isNull);
      expect(catalog.choices.single.prices, isNull);
      expect(() => usage.accounts.clear(), throwsUnsupportedError);
    },
  );

  test(
    'invalidate clears cached snapshots and supersedes in-flight reads (U20)',
    () async {
      final requests = <Completer<Map<String, dynamic>>>[];
      final owner = ProfileModelCatalog(
        scope: scope,
        read: ({required refresh, required explicitOnly}) {
          final completer = Completer<Map<String, dynamic>>();
          requests.add(completer);
          return completer.future;
        },
      );
      final first = owner.load();
      requests[0].complete(payload('gpt-6-astra'));
      await first;
      expect(owner.snapshot!.choices.single.model, 'gpt-6-astra');

      final inflight = expectLater(owner.load(refresh: true), throwsStateError);
      owner.invalidate();
      expect(owner.snapshot, isNull);
      requests[1].complete(payload('stale-model'));
      await inflight;

      final fresh = owner.load();
      requests[2].complete(payload('gpt-6.3-astra'));
      expect((await fresh).choices.single.model, 'gpt-6.3-astra');
      expect(owner.snapshot!.choices.single.model, 'gpt-6.3-astra');
      owner.close();
    },
  );

  test(
    'model_catalog.changed and skills.changed invalidate caches and Astra persistent reasoning clears on route switch (U11, U20)',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);

      var catalogVersion = 1;
      var commandCatalogCalls = 0;
      final mutations = <Map<String, dynamic>>[];
      late ProfileGateway capturedGateway;

      final controller = ProfileWorkspaceController(
        connectionIdentity: 'catalog-u11-u20',
        access: ConnectionAccess(
          connection: SavedConnection(
            id: 'host',
            label: 'Host',
            host: 'localhost',
            port: 1,
            apiKey: '',
          ),
          dashboardOAuth: null,
        ),
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: (WorkspaceScope s) {
          late final ProfileGateway gw;
          gw = ProfileGateway(
            loadClientIdentity: loadTestWingClientIdentity,
            scope: s,
            discover: () async => const ProfileDiscovery(
              profiles: [HermesProfile(name: 'default')],
              currentName: 'default',
              activeName: 'default',
            ),
            get: (endpoint, query) async {
              if (endpoint == 'sessions') {
                return {'offset': 0, 'limit': 50, 'total': 0, 'sessions': []};
              }
              if (endpoint == 'model/info') {
                return {'model': 'gpt-6.3-astra', 'provider': 'openai-codex'};
              }
              if (endpoint == 'model/options') {
                return {
                  'providers': [
                    {
                      'slug': 'openai-codex',
                      'name': 'OpenAI Codex',
                      'models': [
                        'gpt-6.3-astra',
                        'gpt-5.4-mini',
                        if (catalogVersion > 1) 'gpt-6.4-new',
                      ],
                      'controls': {
                        'gpt-6.3-astra': {
                          'reasoning': true,
                          'fast': true,
                          'ultrafast': false,
                          'can_disable_reasoning': true,
                          'capabilities': {'persistent_reasoning': true},
                        },
                        'gpt-5.4-mini': {
                          'reasoning': true,
                          'fast': true,
                          'ultrafast': false,
                          'can_disable_reasoning': true,
                          'capabilities': {'persistent_reasoning': false},
                        },
                      },
                    },
                  ],
                };
              }
              if (endpoint.endsWith('/messages')) {
                return {
                  'session_id': 'rt-1',
                  'messages': [],
                  'pagination': {
                    'offset': 0,
                    'limit': 50,
                    'returned': 0,
                    'has_more': false,
                    'next_cursor': null,
                    'order': 'latest',
                  },
                };
              }
              return {};
            },
            rpc: (method, params) async {
              switch (method) {
                case 'projects.tree':
                  return {'projects': []};
                case 'session.create':
                  final snap = {
                    ...canonicalSnapshotFields,
                    'session_id': 'rt-1',
                    'stored_session_id': 'rt-1',
                    'status': 'idle',
                    'running': false,
                    'info': {
                      'profile_name': s.profileName,
                      'model': 'gpt-6.3-astra',
                      'provider': 'openai-codex',
                      'reasoning_effort': 'persistent',
                    },
                  };
                  gw.canonical.snapshot(snap);
                  return snap;
                case 'config.get':
                  return {
                    'value': params['key'] == 'reasoning'
                        ? 'persistent'
                        : 'normal',
                  };
                case 'commands.catalog':
                  commandCatalogCalls++;
                  return {'pairs': [], 'commands': {}, 'warning': ''};
                case 'session.mutate':
                  mutations.add(Map<String, dynamic>.from(params));
                  final payloadMap = Map<String, dynamic>.from(
                    params['payload'] as Map,
                  );
                  return {
                    'session_id': 'rt-1',
                    'revision': 2,
                    'execution_generation': 1,
                    'status': 'applied',
                    'model': payloadMap['model'],
                    'provider': payloadMap['provider'],
                  };
                default:
                  return {};
              }
            },
          );
          if (s.profileName == 'default') capturedGateway = gw;
          return gw;
        },
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final chat = await controller.createChat(canDispatch: () => true);

      // Load model catalog and command catalog.
      await controller.loadIntelligence(chat);
      expect(capturedGateway.modelCatalog.snapshot, isNotNull);
      expect(chat.reasoningEffort, 'persistent');
      await controller.commandCatalog(chat);
      expect(commandCatalogCalls, 1);

      // Switching away from Astra to a non-persistent route clears 'persistent'
      // and never sends 'reasoning: persistent' to the unsupported route.
      final miniChoice = capturedGateway.modelCatalog.snapshot!
          .choice('openai-codex', 'gpt-5.4-mini')!;
      final switched = await controller.setIntelligence(
        chat,
        ChatIntelligenceSelection(
          choice: miniChoice,
          reasoningEffort: 'persistent',
          fastMode: ChatFastMode.normal,
        ),
        confirmModelChange: (_) async => true,
      );
      expect(switched, isTrue);
      expect(mutations, hasLength(1));
      final mutatePayload = mutations.single['payload'] as Map;
      expect(mutatePayload['model'], 'gpt-5.4-mini');
      expect(mutatePayload.containsKey('reasoning'), isFalse);
      expect(chat.reasoningEffort, isNull);

      // Switching back to a model with configured_effort without explicit edit
      // omits 'reasoning' so Hermes applies its configured level, while an
      // explicit edit sends 'reasoning'.
      final configuredChoice = ModelChoice(
        provider: 'openai-codex',
        model: 'gpt-6.3-astra',
        controls: ModelControls.fromJson({
          'reasoning': true,
          'configured_effort': 'high',
          'reasoning_efforts': ['low', 'medium', 'high'],
        }),
      );
      await controller.setIntelligence(
        chat,
        ChatIntelligenceSelection(
          choice: configuredChoice,
          reasoningEffort: 'high',
          fastMode: ChatFastMode.normal,
          effortExplicitlyEdited: false,
        ),
        confirmModelChange: (_) async => true,
      );
      expect(
        (mutations.last['payload'] as Map).containsKey('reasoning'),
        isFalse,
      );

      await controller.setIntelligence(
        chat,
        ChatIntelligenceSelection(
          choice: miniChoice,
          reasoningEffort: 'low',
          fastMode: ChatFastMode.normal,
          effortExplicitlyEdited: true,
        ),
        confirmModelChange: (_) async => true,
      );
      expect((mutations.last['payload'] as Map)['reasoning'], 'low');

      // Live model_catalog.changed invalidates ProfileModelCatalog snapshot.
      catalogVersion = 2;
      capturedGateway.onEvent?.call(
        StreamEvent(type: 'model_catalog.changed', data: {'profile': 'default'}),
      );
      expect(capturedGateway.modelCatalog.snapshot, isNull);
      final reloaded = await capturedGateway.modelCatalog.load();
      expect(
        reloaded.choices.any((c) => c.model == 'gpt-6.4-new'),
        isTrue,
      );

      // Live skills.changed invalidates commands.catalog cache.
      capturedGateway.onEvent?.call(
        StreamEvent(type: 'skills.changed', data: {'profile': 'default'}),
      );
      await controller.commandCatalog(chat);
      expect(commandCatalogCalls, 2);
    },
  );

  testWidgets(
    'open ChatIntelligenceSheet refreshes in place when model catalog revision advances (M8)',
    (tester) async {
      var version = 1;
      var refreshes = 0;
      final catalog = ProfileModelCatalog(
        scope: scope,
        read: ({required refresh, required explicitOnly}) async =>
            payload(version == 1 ? 'gpt-old-model' : 'gpt-fresh-model'),
      );
      addTearDown(catalog.close);
      final initial = await catalog.load();
      expect(catalog.revision, 0);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatIntelligenceSheet(
              choices: initial.choices,
              initialChoice: initial.choices.single,
              initialReasoningEffort: 'medium',
              initialFastMode: ChatFastMode.normal,
              defaultModel: 'gpt-old-model',
              defaultProvider: 'openai-codex',
              profileName: 'work',
              catalogRevision: catalog.revisionNotifier,
              onRefreshModels: () async {
                refreshes++;
                return (await catalog.load(refresh: true)).choices;
              },
              onReviewProviderAccess: () {},
              onApply: (_) {},
              onCancel: () {},
              onCommit: (_) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Old Model'), findsWidgets);
      expect(find.textContaining('Fresh Model'), findsNothing);

      // Simulate model_catalog.changed advancing the observable revision while open.
      version = 2;
      catalog.invalidate();
      expect(catalog.revision, 1);
      await tester.pumpAndSettle();

      expect(refreshes, 1);
      expect(find.textContaining('Fresh Model'), findsWidgets);
    },
  );
}
