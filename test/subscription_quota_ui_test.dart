import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/app_preferences.dart';
import 'package:wing/core/models/chat_intelligence.dart';
import 'package:wing/core/models/model_catalog_details.dart';
import 'package:wing/core/models/model_choice.dart';
import 'package:wing/core/models/models_dev_prices.dart';
import 'package:wing/core/models/subscription_quota.dart';
import 'package:wing/core/screens/administration/admin_usage_dashboard.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/profile_quota_session.dart';
import 'package:wing/core/services/usage_analytics.dart';
import 'package:wing/core/services/usage_analytics_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_intelligence_picker.dart';
import 'package:wing/core/widgets/quota_display_settings_card.dart';
import 'package:wing/core/widgets/subscription_quota_view.dart';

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
}
