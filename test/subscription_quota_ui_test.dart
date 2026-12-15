import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/app_preferences.dart';
import 'package:wing/core/models/chat_account_usage.dart';
import 'package:wing/core/models/chat_intelligence.dart';
import 'package:wing/core/models/model_catalog_details.dart';
import 'package:wing/core/models/model_choice.dart';
import 'package:wing/core/models/models_dev_prices.dart';
import 'package:wing/core/models/subscription_quota.dart';
import 'package:wing/core/screens/administration/admin_usage_dashboard.dart';
import 'package:wing/core/screens/chat_account_usage_screen.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/chat_account_usage_session.dart';
import 'package:wing/core/services/profile_quota_session.dart';
import 'package:wing/core/services/usage_analytics.dart';
import 'package:wing/core/services/usage_analytics_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_intelligence_picker.dart';
import 'package:wing/core/widgets/quota_display_settings_card.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/subscription_quota_view.dart';
import 'support/pull_refresh_helper.dart';
import 'package:wing/core/widgets/wing_app_bar.dart';

const _captureQuotaShares = bool.fromEnvironment('CAPTURE_QUOTA_SHARES');

void main() {
  final fixedNow = DateTime.utc(2026, 12, 13, 12, 0, 0);

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'QuotaNotchBar and ProviderQuotaCard render all 4 patterns cleanly (${brightness.name} ${scale}x)',
        (tester) async {
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final snapshots = [
            ProviderQuotaSnapshot(
              providerSlug: 'openai-codex',
              providerName: 'OpenAI subscription',
              pattern: SubscriptionQuotaPattern.rollingWindow,
              planName: 'ChatGPT Plus',
              meters: [
                QuotaMeterObservation(
                  id: 'session',
                  label: 'Session (5h)',
                  usedFraction: 0.58,
                  resetsAt: fixedNow.add(const Duration(hours: 3, minutes: 30)),
                  windowDuration: const Duration(hours: 5),
                ),
              ],
            ),
            ProviderQuotaSnapshot(
              providerSlug: 'anthropic',
              providerName: 'Claude subscription',
              pattern: SubscriptionQuotaPattern.rollingWindow,
              accounts: [
                PooledQuotaAccount(
                  id: 'a1',
                  label: 'Personal Pro',
                  state: AccountUsageState.limited,
                  meters: [
                    QuotaMeterObservation(
                      id: 'five_hour',
                      label: 'Current session',
                      usedFraction: 1.0,
                      resetsAt: fixedNow.add(const Duration(minutes: 42)),
                      windowDuration: const Duration(hours: 5),
                    ),
                  ],
                ),
              ],
            ),
            ProviderQuotaSnapshot(
              providerSlug: 'nous',
              providerName: 'Nous Portal',
              pattern: SubscriptionQuotaPattern.planAllowance,
              planName: 'Plus',
              creditsPay: false,
              meters: [
                QuotaMeterObservation(
                  id: 'day',
                  label: 'Daily allowance',
                  usedFraction: 0.66,
                  resetsAt: fixedNow.add(const Duration(hours: 15)),
                  windowDuration: const Duration(hours: 24),
                ),
              ],
            ),
            ProviderQuotaSnapshot(
              providerSlug: 'openrouter',
              providerName: 'OpenRouter',
              pattern: SubscriptionQuotaPattern.prepaidCredits,
              remainingCreditsUsd: 4.20,
              todaySpendUsd: 3.10,
            ),
          ];

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final s in snapshots) ...[
                        ProviderQuotaCard(
                          snapshot: s,
                          now: fixedNow,
                          highlightAsCurrentChat:
                              s.providerSlug == 'openai-codex',
                        ),
                        const SizedBox(height: 12),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('OpenAI subscription'), findsOneWidget);
          expect(find.text('This chat'), findsOneWidget);
          expect(find.byKey(const ValueKey('quota-linear-time-notch')), findsWidgets);
          expect(find.textContaining('Ahead of pace · 1.9×'), findsOneWidget);
          expect(find.text('Personal Pro'), findsOneWidget);
          expect(find.text('Limited'), findsOneWidget);
          expect(find.text('66% used'), findsOneWidget);
          expect(find.text('\$4.20 remaining'), findsOneWidget);
          expect(find.text('Below \$5 floor'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('ComposerQuotaPill honors mode settings and triggers tap', (
    tester,
  ) async {
    final onPace = ProviderQuotaSnapshot(
      providerSlug: 'openai-codex',
      providerName: 'OpenAI subscription',
      pattern: SubscriptionQuotaPattern.rollingWindow,
      meters: [
        QuotaMeterObservation(
          id: 'session',
          label: 'Session',
          usedFraction: 0.35,
          resetsAt: fixedNow.add(const Duration(hours: 2)),
          windowDuration: const Duration(hours: 5),
        ),
      ],
    );
    final fastPace = ProviderQuotaSnapshot(
      providerSlug: 'openai-codex',
      providerName: 'OpenAI subscription',
      pattern: SubscriptionQuotaPattern.rollingWindow,
      meters: [
        QuotaMeterObservation(
          id: 'session',
          label: 'Session',
          usedFraction: 0.58,
          resetsAt: fixedNow.add(const Duration(hours: 3, minutes: 30)),
          windowDuration: const Duration(hours: 5),
        ),
      ],
    );

    expect(
      ComposerQuotaPill.shouldShow(
        snapshot: onPace,
        now: fixedNow,
        options: const QuotaDisplayOptions(
          composerCue: ComposerQuotaCueMode.nearOrFastPace,
        ),
      ),
      isFalse,
    );
    expect(
      ComposerQuotaPill.shouldShow(
        snapshot: fastPace,
        now: fixedNow,
        options: const QuotaDisplayOptions(
          composerCue: ComposerQuotaCueMode.nearOrFastPace,
        ),
      ),
      isTrue,
    );
    expect(
      ComposerQuotaPill.shouldShow(
        snapshot: fastPace,
        now: fixedNow,
        options: const QuotaDisplayOptions(
          composerCue: ComposerQuotaCueMode.off,
        ),
      ),
      isFalse,
    );

    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: Scaffold(
          body: ComposerQuotaPill(
            snapshot: fastPace,
            now: fixedNow,
            onTap: () => tapped = true,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('composer-quota-pill')));
    await tester.pump();
    expect(tapped, isTrue);
    expect(find.byKey(const ValueKey('quota-linear-time-notch')), findsOneWidget);
  });

  testWidgets('Models sheet places quota shortcut beside Close and invokes callback', (
    tester,
  ) async {
    var opened = false;
    const choice = ModelChoice(provider: 'openai-codex', model: 'gpt-6.1-sol');
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: Scaffold(
          body: ChatIntelligenceSheet(
            choices: const [choice],
            initialChoice: choice,
            initialReasoningEffort: 'high',
            initialFastMode: ChatFastMode.normal,
            defaultModel: 'gpt-6.1-sol',
            profileName: 'butler',
            onRefreshModels: () async => const [choice],
            onReviewProviderAccess: () {},
            onApply: (_) {},
            onCancel: () {},
            onCommit: (_) async => true,
            onOpenQuotas: () => opened = true,
            quotaSeverity: QuotaSeverity.warning,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final shortcut = find.byKey(const Key('chat-model-open-quotas'));
    final close = find.byTooltip('Close');
    expect(shortcut, findsOneWidget);
    expect(close, findsOneWidget);
    // Directly to the left of Close in the Models header row.
    expect(tester.getRect(shortcut).right, lessThanOrEqualTo(tester.getRect(close).left + 1));
    await tester.tap(shortcut);
    await tester.pump();
    expect(opened, isTrue);
  });

  testWidgets('UsageDashboard loads live quotas lazily and renders notch & refresh', (
    tester,
  ) async {
    var quotaReads = 0;
    final repo = UsageAnalyticsRepository(
      read: (profile, endpoint, query) async {
        if (endpoint == 'analytics/usage') return {'daily': []};
        return {
          'models': [
            {
              'model': 'gpt-6-api',
              'provider': 'openai-api',
              'estimated_cost': 14.0,
              'input_tokens': 1000,
              'output_tokens': 200,
              'cache_read_tokens': 0,
            },
            {
              'model': 'openrouter/auto',
              'provider': 'openrouter',
              'estimated_cost': 4.59,
              'input_tokens': 500,
              'output_tokens': 100,
              'cache_read_tokens': 0,
            },
          ],
        };
      },
      apiPricing: ({refresh = false}) async => ModelsDevPrices({}),
    );
    addTearDown(repo.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.light),
        home: Scaffold(
          body: UsageDashboard(
            clock: () => fixedNow,
            quotaOptions: const QuotaDisplayOptions(postpaidDailyTargetUsd: 10),
            createSession: () =>
                UsageAnalyticsSession(UsageAnalyticsReader(repo, const ['butler'])),
            createQuotaSession: () => ProfileQuotaSession(
              profiles: const ['butler'],
              clock: () => fixedNow,
              readModelOptions: (_, {required refresh}) async {
                quotaReads++;
                return {
                  'providers': [
                    {
                      'slug': 'openai-codex',
                      'name': 'OpenAI subscription',
                      'usage': {
                        'windows': [
                          {
                            'label': 'Session',
                            'used_percent': 58,
                            'resets_at': fixedNow
                                .add(const Duration(hours: 3, minutes: 30))
                                .toIso8601String(),
                            'scope': 'account',
                          },
                        ],
                      },
                    },
                    {
                      'slug': 'google-ai-ultra',
                      'name': 'Google AI Ultra plan',
                      'usage': {'on_demand': true},
                    },
                  ],
                };
              },
              readPickerUsage: (_) async => {
                'providers': [
                  {
                    'slug': 'google-ai-ultra',
                    'name': 'Google AI Ultra plan',
                    'usage': {
                      'on_demand': true,
                      'windows': [
                        {
                          'label': 'Gemini Models · 5-hour',
                          'used_percent': 10,
                          'resets_at': fixedNow
                              .add(const Duration(hours: 2))
                              .toIso8601String(),
                          'scope': 'account',
                        },
                      ],
                    },
                  },
                ],
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Default Hermes tab makes zero model/options reads.
    expect(quotaReads, 0);
    expect(find.text('Hermes'), findsOneWidget);
    expect(find.text('Providers'), findsOneWidget);

    // Switching to Providers triggers load and shows live, on-demand & postpaid cards
    // (excluding OpenRouter from postpaid spend: $14 / 7d = $2.00 today, not $18.59).
    await tester.tap(find.byKey(const ValueKey('usage-tab-live')));
    await tester.pumpAndSettle();
    expect(quotaReads, 1);
    expect(find.text('OpenAI subscription'), findsOneWidget);
    expect(find.text('Google AI Ultra plan'), findsOneWidget);
    expect(find.text('Pay-as-you-go API spend'), findsOneWidget);
    expect(find.text('\$2.00 today'), findsOneWidget);
    expect(find.byKey(const ValueKey('quota-linear-time-notch')), findsWidgets);
  });

  for (final config in const [
    (brightness: Brightness.dark, scale: 1.0, reducedMotion: false),
    (brightness: Brightness.light, scale: 2.0, reducedMotion: true),
  ]) {
    testWidgets(
      'Usage Providers pulses header Wing without duplicate refresh spinner (${config.brightness.name} ${config.scale}x)',
      (tester) async {
        tester.view.physicalSize = Size(config.scale == 1.0 ? 390 : 320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var now = DateTime(2026, 12, 14, 12, 0, 5);
        Completer<Map<String, dynamic>>? gate;
        var failNext = false;
        Map<String, dynamic> quotaPayload() => {
          'providers': [
            {
              'slug': 'openai-codex',
              'name': 'OpenAI subscription',
              'usage': {
                'windows': [
                  {
                    'label': 'Session',
                    'used_percent': 42,
                    'resets_at': now
                        .toUtc()
                        .add(const Duration(hours: 3))
                        .toIso8601String(),
                    'scope': 'account',
                  },
                ],
              },
            },
          ],
        };

        final repo = UsageAnalyticsRepository(
          read: (profile, endpoint, query) async =>
              endpoint == 'analytics/usage' ? {'daily': []} : {'models': []},
          apiPricing: ({refresh = false}) async => ModelsDevPrices({}),
        );
        addTearDown(repo.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(config.brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(config.scale),
                disableAnimations: config.reducedMotion,
                alwaysUse24HourFormat: true,
              ),
              child: child!,
            ),
            home: StudioLoadingFrame(
              child: Builder(
                builder: (context) => Scaffold(
                  appBar: WingAppBar(
                    context: context,
                    title: const Text('Usage'),
                  ),
                  body: UsageDashboard(
                    clock: () => now,
                    createSession: () => UsageAnalyticsSession(
                      UsageAnalyticsReader(repo, const ['butler']),
                    ),
                    createQuotaSession: () => ProfileQuotaSession(
                      profiles: const ['butler'],
                      clock: () => now,
                      readModelOptions: (_, {required refresh}) async {
                        final pending = gate;
                        if (pending != null) {
                          return pending.future;
                        }
                        if (failNext) {
                          throw StateError('Quota backend unreachable');
                        }
                        return quotaPayload();
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Hold initial Providers load and switch tabs.
        gate = Completer<Map<String, dynamic>>();
        await tester.tap(find.byKey(const ValueKey('usage-tab-live')));
        await tester.pump();
        await tester.pump();

        expect(find.byKey(const ValueKey('usage-live-refresh')), findsNothing);
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(
          tester.widget<StudioRefresh>(find.byType(StudioRefresh).last).enabled,
          isFalse,
        );

        // Switching back to Hermes while Providers load is held retires the
        // Providers header wait; switching back restores it until settled.
        await tester.tap(find.byKey(const ValueKey('usage-tab-history')));
        await tester.pump();
        await tester.pump();
        expect(find.byType(StudioLoading), findsNothing);
        await tester.tap(find.byKey(const ValueKey('usage-tab-live')));
        await tester.pump();
        await tester.pump();
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        // Complete initial load: header Wing settles and pull-to-refresh re-enables.
        gate.complete(quotaPayload());
        gate = null;
        await tester.pumpAndSettle();
        expect(find.byType(StudioLoading), findsNothing);
        expect(find.text('OpenAI subscription'), findsOneWidget);
        expect(find.text('Checked 12:00:05'), findsOneWidget);
        expect(
          tester.widget<StudioRefresh>(find.byType(StudioRefresh).last).enabled,
          isTrue,
        );

        // Explicit pull-to-refresh while held: header Wing pulses over retained cards,
        // no duplicate CircularProgressIndicator, repeat pull disabled.
        now = DateTime(2026, 12, 14, 12, 0, 19);
        gate = Completer<Map<String, dynamic>>();
        await pullToRefresh(tester);
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('OpenAI subscription'), findsOneWidget);
        expect(
          tester.widget<StudioRefresh>(find.byType(StudioRefresh).last).enabled,
          isFalse,
        );

        // Complete refresh: Wing settles and timestamp updates.
        gate.complete(quotaPayload());
        gate = null;
        await tester.pumpAndSettle();
        expect(find.byType(StudioLoading), findsNothing);
        expect(find.text('Checked 12:00:19'), findsOneWidget);
        expect(
          tester.widget<StudioRefresh>(find.byType(StudioRefresh).last).enabled,
          isTrue,
        );

        // Failed explicit refresh: Wing settles, cards stay visible with retry.
        failNext = true;
        await pullToRefresh(tester, settle: true);
        expect(find.byType(StudioLoading), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(StudioRetryNotice), findsOneWidget);
        expect(
          tester.widget<StudioRefresh>(find.byType(StudioRefresh).last).enabled,
          isTrue,
        );
        await tester.scrollUntilVisible(
          find.text('OpenAI subscription'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('OpenAI subscription'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('QuotaDisplaySettingsCard saves all 4 quota preferences', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final appPrefs = AppPreferences(prefs);
    addTearDown(appPrefs.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ValueListenableBuilder<AppPreferencesState>(
              valueListenable: appPrefs.state,
              builder: (_, state, _) => QuotaDisplaySettingsCard(state: state),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('quota-cue-always')));
    await tester.pumpAndSettle();
    expect(
      appPrefs.current.quotaDisplayOptions.composerCue,
      ComposerQuotaCueMode.always,
    );

    await tester.tap(find.byKey(const ValueKey('quota-pace-notch-switch')));
    await tester.pumpAndSettle();
    expect(appPrefs.current.quotaDisplayOptions.showPaceNotch, isFalse);

    await tester.tap(find.byKey(const ValueKey('quota-credit-floor-10')));
    await tester.pumpAndSettle();
    expect(appPrefs.current.quotaDisplayOptions.lowCreditFloorUsd, 10);

    await tester.tap(find.byKey(const ValueKey('quota-daily-target-25')));
    await tester.pumpAndSettle();
    expect(appPrefs.current.quotaDisplayOptions.postpaidDailyTargetUsd, 25);
  });

  testWidgets(
    'ProviderQuotaCard renders optional 7-day quota and credit trend charts cleanly at 2.0x',
    (tester) async {
      final now = DateTime.utc(2026, 12, 13, 12, 0);
      final reset1 = now.subtract(const Duration(days: 2));
      final reset2 = now.add(const Duration(days: 5));

      final codexSnap = ProviderQuotaSnapshot(
        providerSlug: 'openai-codex',
        providerName: 'OpenAI subscription',
        pattern: SubscriptionQuotaPattern.rollingWindow,
        planName: 'Plus',
        meters: [
          QuotaMeterObservation(
            id: 'weekly',
            label: 'Weekly',
            usedFraction: 0.58,
            resetsAt: reset2,
            windowDuration: const Duration(days: 7),
          ),
        ],
      );
      final codexHistory = QuotaHistorySeries(
        providerSlug: 'openai-codex',
        windowLabel: 'Weekly',
        points: [
          QuotaHistoryPoint(
            timestamp: now.subtract(const Duration(days: 5)),
            usedFraction: 0.40,
            resetsAt: reset1,
          ),
          QuotaHistoryPoint(
            timestamp: now.subtract(const Duration(days: 3)),
            usedFraction: 0.88,
            resetsAt: reset1,
          ),
          QuotaHistoryPoint(
            timestamp: now.subtract(const Duration(days: 1)),
            usedFraction: 0.22,
            resetsAt: reset2,
          ),
          QuotaHistoryPoint(
            timestamp: now,
            usedFraction: 0.58,
            resetsAt: reset2,
          ),
        ],
      );

      final orSnap = ProviderQuotaSnapshot(
        providerSlug: 'openrouter',
        providerName: 'OpenRouter',
        pattern: SubscriptionQuotaPattern.prepaidCredits,
        remainingCreditsUsd: 8.40,
        todaySpendUsd: 2.10,
      );
      final orHistory = QuotaHistorySeries(
        providerSlug: 'openrouter',
        windowLabel: QuotaHistorySeries.creditsWindowLabel,
        points: [
          QuotaHistoryPoint(
            timestamp: now.subtract(const Duration(days: 4)),
            creditsRemainingUsd: 16.40,
          ),
          QuotaHistoryPoint(
            timestamp: now,
            creditsRemainingUsd: 8.40,
          ),
        ],
      );

      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(2.0),
            ),
            child: MaterialApp(
              theme: wingTheme(brightness),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      ProviderQuotaCard(
                        snapshot: codexSnap,
                        now: now,
                        historySeries: codexHistory,
                      ),
                      ProviderQuotaCard(
                        snapshot: orSnap,
                        now: now,
                        historySeries: orHistory,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('quota-history-chart-openai-codex')),
          findsOneWidget,
        );
        expect(find.text('Prev peak 88%'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('quota-history-chart-openrouter')),
          findsOneWidget,
        );
        expect(find.text('~\$2.00/day avg'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'ProviderQuotaCard shows real previous peak and single reset when post-reset 0% samples shift resetsAt',
    (tester) async {
      final now = DateTime.utc(2026, 12, 16, 2, 0);
      final reset1 = now.subtract(const Duration(hours: 12));
      final reset2 = now.add(const Duration(days: 6, hours: 12));
      final codexSnap = ProviderQuotaSnapshot(
        providerSlug: 'openai-codex',
        providerName: 'ChatGPT or Codex Subscription',
        pattern: SubscriptionQuotaPattern.rollingWindow,
        meters: [
          QuotaMeterObservation(
            id: 'weekly',
            label: 'Weekly',
            usedFraction: 0.0,
            resetsAt: reset2.add(const Duration(hours: 2)),
            windowDuration: const Duration(days: 7),
          ),
        ],
      );
      final codexHistory = QuotaHistorySeries(
        providerSlug: 'openai-codex',
        windowLabel: 'Weekly',
        points: [
          QuotaHistoryPoint(
            timestamp: now.subtract(const Duration(days: 3)),
            usedFraction: 0.82,
            resetsAt: reset1,
          ),
          QuotaHistoryPoint(
            timestamp: now.subtract(const Duration(hours: 10)),
            usedFraction: 0.0,
            resetsAt: reset2,
          ),
          QuotaHistoryPoint(
            timestamp: now.subtract(const Duration(hours: 5)),
            usedFraction: 0.0,
            resetsAt: reset2.add(const Duration(hours: 1)),
          ),
          QuotaHistoryPoint(
            timestamp: now,
            usedFraction: 0.0,
            resetsAt: reset2.add(const Duration(hours: 2)),
          ),
        ],
      );

      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(2.0),
            ),
            child: MaterialApp(
              theme: wingTheme(brightness),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: ProviderQuotaCard(
                    snapshot: codexSnap,
                    now: now,
                    historySeries: codexHistory,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Prev peak 82%'), findsOneWidget);
        expect(find.text('Prev peak 0%'), findsNothing);
        expect(
          find.bySemanticsLabel(
            RegExp(r'7-day trend for 7d weekly: Prev peak 82%, 1 reset\.'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'ProviderQuotaCard renders model_shares breakdown and unavailable state across themes and 200% text',
    (tester) async {
      final now = DateTime.utc(2026, 12, 14, 12, 0);
      final reset = now.add(const Duration(days: 18));
      final googleShares = ProviderQuotaSnapshot(
        providerSlug: 'google-ai-ultra',
        providerName: 'Google AI Ultra plan',
        pattern: SubscriptionQuotaPattern.rollingWindow,
        precision: 1,
        meters: [
          QuotaMeterObservation(
            id: 'monthly allowance',
            label: 'Monthly allowance',
            usedFraction: 0.246,
            resetsAt: reset,
            windowDuration: const Duration(days: 30),
            precision: 1,
            warnUsedPercent: 80,
            dangerUsedPercent: 95,
          ),
        ],
        modelShares: const [
          QuotaModelShare(modelId: 'gemini-3.1-pro-preview', percent: 68.4),
          QuotaModelShare(modelId: 'gemini-3.1-flash-preview', percent: 31.6),
        ],
      );
      final googleUnavailable = ProviderQuotaSnapshot(
        providerSlug: 'google-ai-ultra',
        providerName: 'Google AI Ultra plan',
        pattern: SubscriptionQuotaPattern.rollingWindow,
        unavailable: true,
        unavailableReason: 'Usage temporarily unavailable',
      );

      // Composer pill stays quiet in nearOrFastPace for unavailable, shows cleanly in always.
      expect(
        ComposerQuotaPill.shouldShow(
          snapshot: googleUnavailable,
          now: now,
          options: const QuotaDisplayOptions(
            composerCue: ComposerQuotaCueMode.nearOrFastPace,
          ),
        ),
        isFalse,
      );
      expect(
        ComposerQuotaPill.shouldShow(
          snapshot: googleUnavailable,
          now: now,
          options: const QuotaDisplayOptions(
            composerCue: ComposerQuotaCueMode.always,
          ),
        ),
        isTrue,
      );

      if (_captureQuotaShares) {
        final candidates = [
          'build/studio-roboto.ttf',
          '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
        ];
        for (final path in candidates) {
          final font = File(path);
          if (font.existsSync()) {
            final loader = FontLoader('Roboto')
              ..addFont(
                Future.value(ByteData.sublistView(font.readAsBytesSync())),
              );
            await loader.load();
            break;
          }
        }
      }

      const captureKey = Key('quota-shares-capture');
      for (final brightness in Brightness.values) {
        for (final scale in [1.0, 2.0]) {
          tester.view.physicalSize = const Size(390, 620);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            RepaintBoundary(
              key: captureKey,
              child: MediaQuery(
                data: MediaQueryData(
                  size: const Size(390, 620),
                  textScaler: TextScaler.linear(scale),
                ),
                child: MaterialApp(
                  theme: wingTheme(brightness),
                  home: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          ProviderQuotaCard(snapshot: googleShares, now: now),
                          const SizedBox(height: 12),
                          ProviderQuotaCard(
                            snapshot: googleUnavailable,
                            now: now,
                          ),
                          const SizedBox(height: 12),
                          ComposerQuotaPill(
                            snapshot: googleUnavailable,
                            now: now,
                            options: const QuotaDisplayOptions(
                              composerCue: ComposerQuotaCueMode.always,
                            ),
                            onTap: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('24.6% used'), findsOneWidget);
          expect(find.byKey(const ValueKey('quota-model-shares')), findsOneWidget);
          final barSegments = find.descendant(
            of: find.byKey(const ValueKey('quota-model-shares-bar')),
            matching: find.byType(ColoredBox),
          );
          expect(barSegments, findsAtLeastNWidgets(2));
          expect(tester.getSize(barSegments.first).height, 5.0);
          expect(find.text('Usage by model'), findsOneWidget);
          expect(find.text('gemini-3.1-pro-preview'), findsOneWidget);
          expect(find.text('68.4%'), findsOneWidget);
          expect(find.text('gemini-3.1-flash-preview'), findsOneWidget);
          expect(find.text('31.6%'), findsOneWidget);
          expect(find.text('Unavailable'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('quota-unavailable-reason')),
            findsOneWidget,
          );
          expect(find.text('Usage temporarily unavailable'), findsOneWidget);
          expect(find.text('Usage unavailable'), findsOneWidget);
          expect(tester.takeException(), isNull);

          if (_captureQuotaShares) {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(captureKey),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final directory = Directory('build/design-previews/quota-shares')
                ..createSync(recursive: true);
              await File(
                '${directory.path}/${brightness.name}-$scale.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
        }
      }
    },
  );

  testWidgets(
    'ChatAccountUsageScreen omits raw ASCII text on active structured card and renders empty/1-sample 7d trend frames',
    (tester) async {
      final now = DateTime.utc(2026, 12, 15, 0, 51);
      final googleReset = now.add(const Duration(days: 17, hours: 15));
      final codexReset = now.add(const Duration(days: 4, hours: 11));

      if (_captureQuotaShares) {
        final candidates = [
          'build/studio-roboto.ttf',
          '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
        ];
        for (final path in candidates) {
          final font = File(path);
          if (font.existsSync()) {
            final loader = FontLoader('Roboto')
              ..addFont(
                Future.value(ByteData.sublistView(font.readAsBytesSync())),
              );
            await loader.load();
            break;
          }
        }
      }

      const captureKey = Key('account-usage-clean-capture');
      for (final brightness in Brightness.values) {
        for (final scale in [1.0, 2.0]) {
          ProfileQuotaSession.clearWarmCache();
          final authority = ChangeNotifier();
          addTearDown(authority.dispose);
          final chatSession = ChatAccountUsageSession(
            authority,
            () => (
              runtimeId: 'rt-1',
              model: 'gemini-4-neon',
              provider: 'google-ai-ultra',
              title: 'Casual friendly greeting',
              ready: true,
              replayEpoch: null,
              authorityEpoch: null,
            ),
            (_) async => ChatAccountUsage.fromJson({
              'lines': [
                'Google AI Ultra monthly allowance: 45.0% used (55.0% remaining)',
                '[#########-----------]',
                'Resets in 17d 15h (2027-01-01 16:00 +08)',
                'Share of usage by model:',
                '  gemini-4-neon: 100.0%',
              ],
              'nous_lines': ['Nous credits', 'Total usable: \$18.50'],
              'nous_route': false,
            }),
          );
          final quotaSession = ProfileQuotaSession(
            profiles: const ['default'],
            clock: () => now,
            readModelOptions: (_, {required refresh}) async => {
              'providers': [
                {
                  'slug': 'google-ai-ultra',
                  'name': 'Google AI Ultra plan',
                  'authenticated': true,
                  'usage': {
                    'display_mode': 'persistent',
                    'precision': 1,
                    'windows': [
                      {
                        'label': 'Monthly allowance',
                        'used_percent': 45.0,
                        'resets_at': googleReset.toIso8601String(),
                        'scope': 'account',
                      },
                    ],
                    'model_shares': [
                      {'model_id': 'gemini-4-neon', 'percent': 100.0},
                    ],
                  },
                },
                {
                  'slug': 'openai-codex',
                  'name': 'ChatGPT or Codex Subscription',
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
                  'slug': 'anthropic',
                  'name': 'Anthropic',
                  'authenticated': true,
                  'usage': {
                    'windows': [
                      {
                        'label': 'Current week',
                        'used_percent': 30.0,
                        'resets_at': codexReset.toIso8601String(),
                        'scope': 'account',
                      },
                    ],
                  },
                },
              ],
            },
            readQuotaHistory: (_, {required days}) async => {
              'contractVersion': 1,
              'days': days,
              'series': [
                // 2+ points -> full curve
                {
                  'provider': 'openai-codex',
                  'window_label': 'Weekly',
                  'scope': 'account',
                  'points': [
                    {
                      'ts_ms': now
                          .subtract(const Duration(hours: 18))
                          .millisecondsSinceEpoch,
                      'used_fraction': 0.68,
                      'resets_at_ms': codexReset.millisecondsSinceEpoch,
                    },
                    {
                      'ts_ms': now.millisecondsSinceEpoch,
                      'used_fraction': 0.82,
                      'resets_at_ms': codexReset.millisecondsSinceEpoch,
                    },
                  ],
                },
                // 1 point -> single plotted point
                {
                  'provider': 'anthropic',
                  'window_label': 'Current week',
                  'scope': 'account',
                  'points': [
                    {
                      'ts_ms': now.millisecondsSinceEpoch,
                      'used_fraction': 0.30,
                      'resets_at_ms': codexReset.millisecondsSinceEpoch,
                    },
                  ],
                },
                // 0 points for google-ai-ultra -> clean Collecting 7d frame
              ],
            },
          );

          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 960);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            RepaintBoundary(
              key: captureKey,
              child: MediaQuery(
                data: MediaQueryData(
                  size: Size(scale == 1 ? 390 : 320, 960),
                  textScaler: TextScaler.linear(scale),
                ),
                child: MaterialApp(
                  theme: wingTheme(brightness),
                  home: ChatAccountUsageScreen(
                    session: chatSession,
                    chatTitle: 'Casual friendly greeting',
                    quotaSession: quotaSession,
                    activeProviderSlug: 'google-ai-ultra',
                    clock: () => now,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Raw CLI ASCII bar and duplicated prose are NOT dumped inside the card.
          expect(find.textContaining('[#########'), findsNothing);
          expect(
            find.textContaining('Google AI Ultra monthly allowance: 45.0%'),
            findsNothing,
          );
          // Structured Google AI Ultra card + Collecting 7d chart frame ARE shown.
          expect(find.text('Google AI Ultra plan'), findsOneWidget);
          expect(find.text('45.0% used'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('quota-history-chart-google-ai-ultra')),
            findsOneWidget,
          );
          expect(find.text('7d trend · Monthly allowance'), findsOneWidget);
          expect(find.text('Collecting'), findsOneWidget);
          // Separate Nous account remains in its own dedicated card.
          expect(
            find.byKey(const ValueKey('account-usage-nous-card')),
            findsOneWidget,
          );
          expect(find.text('Separate Nous account'), findsOneWidget);
          // 1-sample and 2+-sample charts both render cleanly.
          expect(
            find.byKey(const ValueKey('quota-history-chart-anthropic')),
            findsOneWidget,
          );
          expect(find.text('1 sample'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('quota-history-chart-openai-codex')),
            findsOneWidget,
          );
          expect(find.text('68% → 82%'), findsOneWidget);
          expect(tester.takeException(), isNull);

          if (_captureQuotaShares) {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(captureKey),
            );
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final directory = Directory(
                'build/design-previews/account-usage-clean',
              )..createSync(recursive: true);
              await File(
                '${directory.path}/${brightness.name}-$scale.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }

          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );
}
