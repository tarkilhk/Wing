import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/models/model_catalog.dart';
import 'package:wing/core/models/model_catalog_details.dart';
import 'package:wing/core/models/subscription_quota.dart';
import 'package:wing/core/services/profile_quota_session.dart';

void main() {
  final now = DateTime.utc(2026, 12, 13, 12, 0, 0);

  group('QuotaPaceAssessment linear-time pace and guardrails', () {
    test('stays silent when untouched or early with modest usage', () {
      // Untouched window -> no pace label clutter
      final untouched = QuotaPaceAssessment.evaluate(
        usedFraction: 0.0,
        duration: const Duration(hours: 5),
        resetsAt: now.add(const Duration(hours: 2)),
        now: now,
      );
      expect(untouched, isNotNull);
      expect(untouched!.band, isNull);
      expect(untouched.statusLabel(exhausted: false), isNull);

      // 5h window with 4h 45m remaining -> 5% elapsed, 15% used -> silent
      final earlySmall = QuotaPaceAssessment.evaluate(
        usedFraction: 0.15,
        duration: const Duration(hours: 5),
        resetsAt: now.add(const Duration(hours: 4, minutes: 45)),
        now: now,
      );
      expect(earlySmall, isNotNull);
      expect(earlySmall!.paceRatio, isNull);
      expect(earlySmall.isAheadOfPace, isFalse);
      expect(earlySmall.statusLabel(exhausted: false), isNull);
    });

    test('flags genuine early-window spikes as Ahead of pace without noisy multiplier', () {
      // 7d window with 5d 22h remaining (~15.5% -> test 2h into 7d = 1.2% elapsed, 35% used)
      final earlySpike = QuotaPaceAssessment.evaluate(
        usedFraction: 0.35,
        duration: const Duration(days: 7),
        resetsAt: now.add(const Duration(days: 6, hours: 22)),
        now: now,
      );
      expect(earlySpike, isNotNull);
      expect(earlySpike!.paceRatio, isNull);
      expect(earlySpike.isAheadOfPace, isTrue);
      expect(earlySpike.band, QuotaPaceBand.aheadOfPace);
      expect(earlySpike.statusLabel(exhausted: false), 'Ahead of pace');
    });

    test('distinguishes Under pace from On pace cleanly', () {
      // 5h window with 2h 18m remaining -> 54% elapsed, 38% used -> 0.7x Under pace
      final under = QuotaPaceAssessment.evaluate(
        usedFraction: 0.38,
        duration: const Duration(hours: 5),
        resetsAt: now.add(const Duration(hours: 2, minutes: 18)),
        now: now,
      );
      expect(under, isNotNull);
      expect(under!.elapsedPercent, 54);
      expect(under.isAheadOfPace, isFalse);
      expect(under.band, QuotaPaceBand.underPace);
      expect(under.compactPaceLabel, '0.7×');
      expect(under.statusLabel(exhausted: false), 'Under pace (0.7×)');

      // 5h window with 2h 30m remaining -> 50% elapsed, 50% used -> 1.0x On pace
      final onPace = QuotaPaceAssessment.evaluate(
        usedFraction: 0.50,
        duration: const Duration(hours: 5),
        resetsAt: now.add(const Duration(hours: 2, minutes: 30)),
        now: now,
      );
      expect(onPace, isNotNull);
      expect(onPace!.isAheadOfPace, isFalse);
      expect(onPace.band, QuotaPaceBand.onPace);
      expect(onPace.statusLabel(exhausted: false), 'On pace (1.0×)');
    });

    test('triggers ahead-of-pace alert and projected early exhaustion', () {
      // 5h window with 3h 30m remaining -> 30% elapsed, 58% used -> ~1.9x
      final pace = QuotaPaceAssessment.evaluate(
        usedFraction: 0.58,
        duration: const Duration(hours: 5),
        resetsAt: now.add(const Duration(hours: 3, minutes: 30)),
        now: now,
      );
      expect(pace, isNotNull);
      expect(pace!.elapsedPercent, 30);
      expect(pace.isAheadOfPace, isTrue);
      expect(pace.band, QuotaPaceBand.aheadOfPace);
      expect(pace.compactPaceLabel, '1.9×');
      expect(pace.projectedEarlyBy, isNotNull);
      expect(pace.projectedEarlyBy!.inMinutes, greaterThan(60));
      expect(pace.statusLabel(exhausted: false), startsWith('Ahead of pace · 1.9×'));
      expect(pace.statusLabel(exhausted: false), contains('runs out ~'));
    });

    test('returns null pace for unknown custom window labels', () {
      expect(
        knownQuotaWindowDuration(id: 'custom_bucket', label: 'Mystery tier'),
        isNull,
      );
      final meter = QuotaMeterObservation(
        id: 'custom_bucket',
        label: 'Mystery tier',
        usedFraction: 0.75,
        resetsAt: now.add(const Duration(hours: 2)),
      );
      expect(meter.paceAt(now), isNull);
    });
  });

  group('ProviderQuotaSnapshot decoding across all 4 patterns', () {
    test('decodes rolling windows, pooled accounts, and stock left_fraction plan gauges', () {
      final snapshots = ProviderQuotaSnapshot.decodeModelOptions({
        'providers': [
          {
            'slug': 'openai-codex',
            'name': 'OpenAI subscription',
            'usage': {
              'windows': [
                {
                  'label': 'Session',
                  'used_percent': 58,
                  'resets_at': now
                      .add(const Duration(hours: 3, minutes: 30))
                      .toIso8601String(),
                  'scope': 'account',
                },
                {
                  'label': 'Weekly',
                  'used_percent': 30,
                  'resets_at': now
                      .add(const Duration(days: 4))
                      .toIso8601String(),
                  'scope': 'account',
                },
              ],
            },
          },
          {
            'slug': 'anthropic',
            'name': 'Claude subscription',
            'usage': {
              'accounts': [
                {
                  'id': 'acct-1',
                  'label': 'Personal Pro',
                  'state': 'limited',
                  'resets_at': now
                      .add(const Duration(minutes: 42))
                      .toIso8601String(),
                  'windows': [
                    {
                      'label': 'Current session',
                      'used_percent': 100,
                      'resets_at': now
                          .add(const Duration(minutes: 42))
                          .toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
                {
                  'id': 'acct-2',
                  'label': 'Work Max',
                  'state': 'ready',
                  'windows': [
                    {
                      'label': 'Current session',
                      'used_percent': 15,
                      'resets_at': now
                          .add(const Duration(hours: 3))
                          .toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
              ],
            },
          },
          {
            'slug': 'nous',
            'name': 'Nous Portal',
            'plan_usage': {
              'kind': 'usage_window',
              'plan': 'Plus',
              'credits_pay': false,
              'gauges': [
                {
                  'label': 'day',
                  'left_fraction': 0.34,
                  'scope': 'all',
                  'resets_at_ms': now
                      .add(const Duration(hours: 15, minutes: 20))
                      .millisecondsSinceEpoch,
                },
              ],
            },
          },
        ],
      }, profileName: 'butler');

      expect(snapshots, hasLength(3));

      final codex = snapshots[0];
      expect(codex.pattern, SubscriptionQuotaPattern.rollingWindow);
      expect(codex.profileName, 'butler');
      expect(codex.meters, hasLength(2));
      expect(codex.overallSeverity(now), QuotaSeverity.warning);
      expect(codex.shouldAlertComposer(now), isTrue);

      final claude = snapshots[1];
      expect(claude.isPooled, isTrue);
      expect(claude.accounts, hasLength(2));
      expect(claude.accounts.first.state, AccountUsageState.limited);
      expect(claude.compactSummary(now), '1 of 2 limited');

      // Stock left_fraction=0.34 -> 66% used consistently across all providers.
      final nous = snapshots[2];
      expect(nous.pattern, SubscriptionQuotaPattern.planAllowance);
      expect(nous.planName, 'Plus');
      expect(nous.creditsPay, isFalse);
      expect(nous.meters.single.usedFraction, closeTo(0.66, 0.001));
      expect(nous.meters.single.valueLabel, '66% used');

      // AppConnectionQuotaWindow shares the exact same left_fraction fix.
      final connWindows = AppConnectionQuotaWindow.decodeModelOptions({
        'providers': [
          {
            'slug': 'nous',
            'plan_usage': {
              'kind': 'usage_window',
              'gauges': [
                {
                  'label': 'day',
                  'left_fraction': 0.25,
                  'scope': 'all',
                  'resets_at_ms': now
                      .add(const Duration(hours: 12))
                      .millisecondsSinceEpoch,
                },
              ],
            },
          },
        ],
      }, now: now);
      expect(connWindows['nous']?.usedPercent, closeTo(75.0, 0.01));
    });

    test('filters free/exempt models and model-scoped windows for active chat route', () {
      final catalog = ModelCatalog.fromOptions({
        'providers': [
          {
            'slug': 'nous',
            'name': 'Nous',
            'models': ['hermes-free', 'hermes-large'],
            'usage_levels': {'hermes-free': 'free', 'hermes-large': 'top_tier'},
            'plan_usage': {
              'kind': 'usage_window',
              'plan': 'Plus',
              'gauges': [
                {'label': 'day', 'left_fraction': 0.5, 'scope': 'all'},
                {'label': 'top_tier', 'left_fraction': 0.2, 'scope': 'top_tier'},
              ],
            },
          },
          {
            'slug': 'anthropic',
            'name': 'Claude',
            'models': ['claude-sonnet-4-6', 'claude-opus-4-6'],
            'usage': {
              'windows': [
                {'label': 'Current session', 'used_percent': 30, 'scope': 'account'},
                {'label': 'Opus week', 'used_percent': 80, 'scope': 'model'},
                {'label': 'Sonnet week', 'used_percent': 20, 'scope': 'model'},
              ],
            },
          },
        ],
      });

      // Free model gets no paid allowance cue.
      expect(
        ProviderQuotaSnapshot.fromModelProvider(
          catalog.provider('nous')!,
          activeModel: 'hermes-free',
        ),
        isNull,
      );
      // Large model receives both all + top_tier gauges.
      expect(
        ProviderQuotaSnapshot.fromModelProvider(
          catalog.provider('nous')!,
          activeModel: 'hermes-large',
        )!.meters,
        hasLength(2),
      );

      // Sonnet model omits Opus week and keeps Current session + Sonnet week.
      final sonnetSnap = ProviderQuotaSnapshot.fromModelProvider(
        catalog.provider('anthropic')!,
        activeModel: 'claude-sonnet-4-6',
      )!;
      expect(
        sonnetSnap.meters.map((m) => m.label),
        ['Current session', 'Sonnet week'],
      );
    });

    test('parses OpenRouter credit balance, daily spend, runway, and floor alerts', () {
      final parsed = ProviderQuotaSnapshot.parseCreditLines(const [
        'Credits balance: \$8.40',
        'API key usage: \$36.20 total • \$5.20 today • \$18.10 this week',
      ]);
      expect(parsed.balanceUsd, 8.40);
      expect(parsed.todaySpendUsd, 5.20);

      final snap = ProviderQuotaSnapshot(
        providerSlug: 'openrouter',
        providerName: 'OpenRouter',
        pattern: SubscriptionQuotaPattern.prepaidCredits,
        remainingCreditsUsd: parsed.balanceUsd,
        todaySpendUsd: parsed.todaySpendUsd,
      );
      expect(snap.estimatedRunwayDays, closeTo(1.615, 0.01));
      expect(snap.overallSeverity(now, lowCreditFloorUsd: 5), QuotaSeverity.warning);
      expect(snap.overallSeverity(now, lowCreditFloorUsd: 10), QuotaSeverity.danger);
      expect(snap.compactSummary(now, lowCreditFloorUsd: 5), '\$8.40 left · ~1.6d runway');
    });
  });

  group('ProfileQuotaSession lifecycle', () {
    test('coalesces load, forwards refresh=1, retains data on error, and fences disposal', () async {
      final calls = <(String, bool)>[];
      Completer<Map<String, dynamic>>? gate;
      var fail = false;
      final session = ProfileQuotaSession(
        profiles: const ['default'],
        clock: () => now,
        readModelOptions: (profile, {required refresh}) async {
          calls.add((profile, refresh));
          if (gate case final g?) return g.future;
          if (fail) throw StateError('network down');
          return {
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
                          .add(const Duration(hours: 2))
                          .toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
              },
            ],
          };
        },
      );

      gate = Completer();
      final first = session.load();
      final second = session.load();
      expect(identical(first, second), isTrue);
      expect(session.state.loading, isTrue);
      gate.complete({
        'providers': [
          {
            'slug': 'openai-codex',
            'name': 'OpenAI subscription',
            'usage': {
              'windows': [
                {'label': 'Session', 'used_percent': 42, 'scope': 'account'},
              ],
            },
          },
        ],
      });
      expect(await first, isTrue);
      expect(calls, [('default', false)]);
      expect(session.state.snapshots, hasLength(1));
      expect(session.state.checkedAt, now);

      // Failed explicit refresh retains prior snapshot and sets error.
      gate = null;
      fail = true;
      expect(await session.refresh(), isFalse);
      expect(calls.last, ('default', true));
      expect(session.state.snapshots, hasLength(1));
      expect(session.state.error, contains('last received reading'));

      // Disposal fences in-flight completion without notifying.
      fail = false;
      gate = Completer();
      var notifiedAfterDispose = false;
      session.addListener(() => notifiedAfterDispose = true);
      final lateRefresh = session.refresh();
      notifiedAfterDispose = false;
      session.dispose();
      gate.complete({'providers': []});
      await lateRefresh;
      expect(notifiedAfterDispose, isFalse);
    });

    test('decodes quota-history/v1 series, resets, credit burn, and optional 404 caching', () async {
      final now = DateTime.utc(2026, 12, 13, 12, 0);
      final reset1 = now.subtract(const Duration(days: 2));
      final reset2 = now.add(const Duration(days: 5));
      final payload = {
        'contractVersion': 1,
        'days': 7,
        'series': [
          {
            'provider': 'openai-codex',
            'window_label': 'Weekly',
            'scope': 'account',
            'plan': 'Plus',
            'points': [
              {
                'ts_ms': now.subtract(const Duration(days: 5)).millisecondsSinceEpoch,
                'used_fraction': 0.35,
                'resets_at_ms': reset1.millisecondsSinceEpoch,
              },
              {
                'ts_ms': now.subtract(const Duration(days: 3)).millisecondsSinceEpoch,
                'used_fraction': 0.84,
                'resets_at_ms': reset1.millisecondsSinceEpoch,
              },
              {
                'ts_ms': now.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
                'used_fraction': 0.12,
                'resets_at_ms': reset2.millisecondsSinceEpoch,
              },
              {
                'ts_ms': now.millisecondsSinceEpoch,
                'used_fraction': 0.44,
                'resets_at_ms': reset2.millisecondsSinceEpoch,
              },
            ],
          },
          {
            'provider': 'openrouter',
            'window_label': '__credits__',
            'scope': 'account',
            'points': [
              {
                'ts_ms': now.subtract(const Duration(days: 4)).millisecondsSinceEpoch,
                'credits_remaining_usd': 20.0,
              },
              {
                'ts_ms': now.subtract(const Duration(days: 2)).millisecondsSinceEpoch,
                'credits_remaining_usd': 14.0,
              },
              {
                'ts_ms': now.millisecondsSinceEpoch,
                'credits_remaining_usd': 8.0,
              },
            ],
          },
        ],
      };

      final series = QuotaHistorySeries.decodePayload(payload);
      expect(series, hasLength(2));
      final codex = series[0];
      expect(codex.resetBoundaryIndices, [2]);
      expect(codex.peakBeforeLastReset, closeTo(0.84, 0.001));
      expect(codex.activeLinearWindow(now), isNotNull);

      final openrouter = series[1];
      expect(openrouter.isCreditsSeries, isTrue);
      expect(openrouter.averageDailyCreditBurnUsd, closeTo(3.0, 0.05));

      // Missing plugin (returns null) is cached so subsequent refreshes skip it.
      var historyCalls = 0;
      final session = ProfileQuotaSession(
        profiles: const ['default'],
        readModelOptions: (_, {required refresh}) async => {
          'providers': [
            {
              'slug': 'openai-codex',
              'name': 'OpenAI',
              'usage': {
                'windows': [
                  {'label': 'Weekly', 'used_percent': 44, 'scope': 'account'},
                ],
              },
            },
          ],
        },
        readQuotaHistory: (_, {required days}) async {
          historyCalls++;
          return null;
        },
      );
      addTearDown(session.dispose);
      expect(await session.load(), isTrue);
      expect(await session.refresh(), isTrue);
      expect(historyCalls, 1);
      expect(session.state.error, isNull);
    });

    test(
      'ignores post-reset 0% resetsAt drift so peakBeforeLastReset reports the real prior peak',
      () {
        final reset1 = now.subtract(const Duration(days: 1));
        final reset2 = now.add(const Duration(days: 6));
        final codex = QuotaHistorySeries(
          providerSlug: 'openai-codex',
          windowLabel: 'Weekly',
          points: [
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 3)),
              usedFraction: 0.45,
              resetsAt: reset1,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 2)),
              usedFraction: 0.82,
              resetsAt: reset1,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(hours: 20)),
              usedFraction: 0.0,
              resetsAt: reset2,
            ),
            // Consecutive post-reset 0% samples shifting resetsAt forward and backward > 15m.
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(hours: 14)),
              usedFraction: 0.0,
              resetsAt: reset2.add(const Duration(minutes: 45)),
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(hours: 8)),
              usedFraction: 0.0,
              resetsAt: reset2.add(const Duration(hours: 2)),
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(hours: 2)),
              usedFraction: 0.0,
              resetsAt: reset2.add(const Duration(hours: 1)),
            ),
          ],
        );

        expect(codex.resetBoundaryIndices, [2]);
        expect(codex.peakBeforeLastReset, closeTo(0.82, 0.001));
      },
    );

    test(
      'idle 0% series with shifting resetsAt records no reset boundaries or prev peak',
      () {
        final reset = now.add(const Duration(hours: 5));
        final idle = QuotaHistorySeries(
          providerSlug: 'openai-codex',
          windowLabel: 'Session',
          points: [
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(hours: 4)),
              usedFraction: 0.0,
              resetsAt: reset,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(hours: 2)),
              usedFraction: 0.0,
              resetsAt: reset.add(const Duration(hours: 2)),
            ),
            QuotaHistoryPoint(
              timestamp: now,
              usedFraction: 0.0,
              resetsAt: reset.add(const Duration(hours: 4)),
            ),
          ],
        );

        expect(idle.resetBoundaryIndices, isEmpty);
        expect(idle.peakBeforeLastReset, isNull);
      },
    );

    test(
      'preserves small-cycle resets (<20% peak), coalesces split resets, and tracks later cycles past idle drift',
      () {
        final r1 = now.subtract(const Duration(days: 4));
        final r2 = now.subtract(const Duration(days: 2));
        final r3 = now.add(const Duration(days: 5));

        final smallCycle = QuotaHistorySeries(
          providerSlug: 'openai-codex',
          windowLabel: 'Weekly',
          points: [
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 5)),
              usedFraction: 0.12,
              resetsAt: r1,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 3)),
              usedFraction: 0.0,
              resetsAt: r2,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 2, hours: 18)),
              usedFraction: 0.0,
              resetsAt: r2.add(const Duration(hours: 2)),
            ),
          ],
        );
        expect(smallCycle.resetBoundaryIndices, [1]);
        expect(smallCycle.peakBeforeLastReset, closeTo(0.12, 0.001));

        // resetsAt moves one sample before usedFraction drops -> coalesce into drop index.
        final splitReset = QuotaHistorySeries(
          providerSlug: 'openai-codex',
          windowLabel: 'Weekly',
          points: [
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 3)),
              usedFraction: 0.82,
              resetsAt: r1,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 2, hours: 1)),
              usedFraction: 0.82,
              resetsAt: r2,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 2)),
              usedFraction: 0.0,
              resetsAt: r2,
            ),
          ],
        );
        expect(splitReset.resetBoundaryIndices, [2]);
        expect(splitReset.peakBeforeLastReset, closeTo(0.82, 0.001));

        // Two active cycles with post-reset idle drift in between.
        final multiCycle = QuotaHistorySeries(
          providerSlug: 'openai-codex',
          windowLabel: 'Weekly',
          points: [
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 6)),
              usedFraction: 0.82,
              resetsAt: r1,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 4)),
              usedFraction: 0.0,
              resetsAt: r2,
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 3, hours: 12)),
              usedFraction: 0.0,
              resetsAt: r2.add(const Duration(hours: 3)),
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 3)),
              usedFraction: 0.55,
              resetsAt: r2.add(const Duration(hours: 3)),
            ),
            QuotaHistoryPoint(
              timestamp: now.subtract(const Duration(days: 1)),
              usedFraction: 0.0,
              resetsAt: r3,
            ),
            QuotaHistoryPoint(
              timestamp: now,
              usedFraction: 0.0,
              resetsAt: r3.add(const Duration(hours: 1)),
            ),
          ],
        );
        expect(multiCycle.resetBoundaryIndices, [1, 4]);
        expect(multiCycle.peakBeforeLastReset, closeTo(0.55, 0.001));
      },
    );

    test('fetches stock picker_usage=1 when model/options declares on_demand providers', () async {
      var pickerUsageCalls = 0;
      final session = ProfileQuotaSession(
        profiles: const ['butler'],
        clock: () => now,
        readModelOptions: (_, {required refresh}) async => {
          'providers': [
            {
              'slug': 'openai-codex',
              'name': 'ChatGPT or Codex Subscription',
              'usage': {
                'windows': [
                  {
                    'label': 'Weekly',
                    'used_percent': 43,
                    'resets_at': now.add(const Duration(days: 5)).toIso8601String(),
                    'scope': 'account',
                  },
                ],
              },
            },
            {
              'slug': 'google-ai-ultra',
              'name': 'Google AI Ultra plan',
              'usage': {'on_demand': true, 'display_mode': 'persistent'},
            },
            {
              'slug': 'openrouter',
              'name': 'OpenRouter',
              'usage': {
                'windows': [
                  {'label': 'API key quota', 'used_percent': 9, 'scope': 'account'},
                ],
              },
            },
          ],
        },
        readPickerUsage: (_) async {
          pickerUsageCalls++;
          return {
            'providers': [
              {
                'slug': 'google-ai-ultra',
                'name': 'Google AI Ultra plan',
                'usage': {
                  'on_demand': true,
                  'unavailable': false,
                  'windows': [
                    {
                      'label': 'Gemini Models · 5-hour',
                      'used_percent': 10,
                      'resets_at': now
                          .add(const Duration(hours: 2, minutes: 8))
                          .toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
              },
            ],
          };
        },
      );
      addTearDown(session.dispose);

      expect(await session.load(), isTrue);
      expect(pickerUsageCalls, 1);
      expect(session.state.snapshots.map((s) => s.providerSlug), [
        'google-ai-ultra',
        'openai-codex',
        'openrouter',
      ]);
      final google = session.state.forProvider('google-ai-ultra')!;
      expect(google.providerName, 'Google AI Ultra plan');
      expect(google.meters.single.usedPercent, 10);
      expect(google.meters.single.windowDuration, const Duration(hours: 5));
      expect(
        session.state.nonPostpaidProviderSlugs,
        containsAll(['openai-codex', 'google-ai-ultra', 'openrouter']),
      );

      // Merging picker_usage=1 into base model/options preserves models and
      // populates AppConnectionQuotaWindow for Admin -> Connections too.
      final merged = ProviderQuotaSnapshot.mergeOnDemandPayload(
        {
          'providers': [
            {
              'slug': 'google-ai-ultra',
              'name': 'Google AI Ultra plan',
              'models': ['gemini-4-neon'],
              'usage': {'on_demand': true},
            },
          ],
        },
        {
          'providers': [
            {
              'slug': 'google-ai-ultra',
              'name': 'Google AI Ultra plan',
              'models': [],
              'usage': {
                'on_demand': true,
                'windows': [
                  {
                    'label': 'Gemini Models · 5-hour',
                    'used_percent': 10,
                    'resets_at': now
                        .add(const Duration(hours: 2, minutes: 8))
                        .toIso8601String(),
                    'scope': 'account',
                  },
                ],
              },
            },
          ],
        },
      );
      final providersList = merged['providers'] as List;
      expect((providersList.single as Map)['models'], ['gemini-4-neon']);
      final connWindows = AppConnectionQuotaWindow.decodeModelOptions(
        merged,
        now: now,
      );
      expect(connWindows['google-ai-ultra']?.usedPercent, 10);
    });

    test('publishes fast model/options before slow picker_usage and reuses warm cache', () async {
      ProfileQuotaSession.clearWarmCache();
      addTearDown(ProfileQuotaSession.clearWarmCache);

      final pickerGate = Completer<Map<String, dynamic>>();
      final historyGate = Completer<Map<String, dynamic>?>();
      final session = ProfileQuotaSession(
        profiles: const ['default'],
        cacheKey: 'claw:default',
        clock: () => now,
        readModelOptions: (_, {required refresh}) async => {
          'providers': [
            {
              'slug': 'openai-codex',
              'name': 'ChatGPT or Codex Subscription',
              'usage': {
                'windows': [
                  {
                    'label': 'Weekly',
                    'used_percent': 55,
                    'resets_at': now.add(const Duration(days: 5)).toIso8601String(),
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
        },
        readPickerUsage: (_) => pickerGate.future,
        readQuotaHistory: (_, {required days}) => historyGate.future,
      );
      addTearDown(session.dispose);

      final loadFuture = session.load();
      // Let microtasks run so fast model/options completes while picker_usage & history remain held.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(session.state.loadedOnce, isTrue);
      expect(session.state.snapshots.map((s) => s.providerSlug), ['openai-codex']);
      expect(session.state.loading, isTrue);

      pickerGate.complete({
        'providers': [
          {
            'slug': 'google-ai-ultra',
            'name': 'Google AI Ultra plan',
            'usage': {
              'on_demand': true,
              'windows': [
                {
                  'label': 'Gemini Models · 5-hour',
                  'used_percent': 12,
                  'resets_at': now.add(const Duration(hours: 3)).toIso8601String(),
                  'scope': 'account',
                },
              ],
            },
          },
        ],
      });
      historyGate.complete(null);
      expect(await loadFuture, isTrue);
      expect(session.state.loading, isFalse);
      expect(session.state.snapshots.map((s) => s.providerSlug), [
        'google-ai-ultra',
        'openai-codex',
      ]);

      // A newly created session with the same cacheKey paints warm data immediately on frame 0.
      final reopened = ProfileQuotaSession(
        profiles: const ['default'],
        cacheKey: 'claw:default',
        clock: () => now.add(const Duration(seconds: 30)),
        readModelOptions: (_, {required refresh}) async => {'providers': []},
      );
      addTearDown(reopened.dispose);
      expect(reopened.state.loadedOnce, isTrue);
      expect(reopened.state.snapshots.map((s) => s.providerSlug), [
        'google-ai-ultra',
        'openai-codex',
      ]);
    });

    test('decodes persistent model_shares, precision, thresholds, and show_unavailable', () {
      final reset = now.add(const Duration(days: 18));
      final payload = {
        'providers': [
          {
            'slug': 'google-ai-ultra',
            'name': 'Google AI Ultra plan',
            'models': ['gemini-3.1-pro-preview', 'gemini-3.1-flash-preview'],
            'usage': {
              'display_mode': 'persistent',
              'precision': 1,
              'warn_used_percent': 80,
              'danger_used_percent': 95,
              'show_unavailable': true,
              'summary_label': 'Google AI Ultra monthly allowance',
              'windows': [
                {
                  'label': 'Monthly allowance',
                  'used_percent': 82.4,
                  'resets_at': reset.toIso8601String(),
                  'scope': 'account',
                },
              ],
              'model_shares': [
                {'model_id': 'google/gemini-3.1-pro-preview', 'percent': 68.4},
                {'model_id': 'gemini-3.1-flash-preview', 'percent': 31.6},
                {'model_id': 'ignored-zero', 'percent': 0},
                {'model_id': '', 'percent': 12},
              ],
            },
          },
          {
            'slug': 'custom-unavailable-shown',
            'name': 'Google AI Ultra (outage)',
            'models': ['gemini-3.1-pro-preview'],
            'usage': {
              'display_mode': 'persistent',
              'show_unavailable': true,
              'unavailable': true,
              'summary_label': 'Google AI Ultra monthly allowance',
            },
          },
          {
            'slug': 'custom-unavailable-hidden',
            'name': 'Hidden provider',
            'models': ['hidden-model'],
            'usage': {
              'display_mode': 'low_only',
              'show_unavailable': false,
              'unavailable': true,
            },
          },
        ],
      };

      final snapshots = ProviderQuotaSnapshot.decodeModelOptions(payload);
      expect(snapshots.map((s) => s.providerSlug), [
        'google-ai-ultra',
        'custom-unavailable-shown',
      ]);

      final google = snapshots.first;
      expect(google.planName, isNull);
      expect(google.precision, 1);
      expect(google.unavailable, isFalse);
      expect(google.meters.single.valueLabel, '82.4% used');
      expect(google.meters.single.windowDuration, const Duration(days: 30));
      expect(google.meters.single.severityAt(now), QuotaSeverity.warning);
      expect(google.modelShares, hasLength(2));
      expect(google.modelShares[0].displayName, 'gemini-3.1-pro-preview');
      expect(google.modelShares[0].formattedPercent(precision: 1), '68.4%');
      expect(google.modelShares[1].displayName, 'gemini-3.1-flash-preview');
      expect(google.modelShares[1].formattedPercent(precision: 1), '31.6%');

      final unavailable = snapshots[1];
      expect(unavailable.unavailable, isTrue);
      expect(unavailable.unavailableReason, 'Usage temporarily unavailable');
      expect(unavailable.hasAnyData, isTrue);
      expect(unavailable.overallSeverity(now), QuotaSeverity.normal);
      expect(unavailable.shouldAlertComposer(now), isFalse);
      expect(unavailable.compactSummary(now), 'Usage unavailable');

      // ModelCatalog + fromModelProvider preserve identical fields.
      final catalog = ModelCatalog.fromOptions(payload);
      final fromCatalogGoogle = ProviderQuotaSnapshot.fromModelProvider(
        catalog.provider('google-ai-ultra')!,
      )!;
      expect(fromCatalogGoogle.meters.single.valueLabel, '82.4% used');
      expect(fromCatalogGoogle.modelShares, hasLength(2));

      final fromCatalogUnavail = ProviderQuotaSnapshot.fromModelProvider(
        catalog.provider('custom-unavailable-shown')!,
      )!;
      expect(fromCatalogUnavail.unavailable, isTrue);
      expect(
        ProviderQuotaSnapshot.fromModelProvider(
          catalog.provider('custom-unavailable-hidden')!,
        ),
        isNull,
      );

      // Admin -> Connections quota windows preserve decimal precision and unavailable badge.
      final connWindows = AppConnectionQuotaWindow.decodeModelOptions(
        payload,
        now: now,
      );
      expect(connWindows['google-ai-ultra']!.summaryLabel(now), contains('82.4%'));
      expect(connWindows['custom-unavailable-shown']!.isUnavailable, isTrue);
      expect(
        connWindows['custom-unavailable-shown']!.summaryLabel(now),
        'Usage unavailable',
      );
      expect(connWindows.containsKey('custom-unavailable-hidden'), isFalse);
    });

    test('retries briefly when Hermes account_usage_cache is cold and never caches empty snapshots', () async {
      ProfileQuotaSession.clearWarmCache();
      var reads = 0;
      final session = ProfileQuotaSession(
        profiles: const ['default'],
        cacheKey: 'claw:cold-cache',
        coldCacheRetryDelays: const [Duration.zero, Duration.zero],
        clock: () => now,
        readModelOptions: (_, {required refresh}) async {
          reads++;
          if (reads == 1) {
            // Cold Hermes account_usage_cache: authenticated providers present,
            // no `usage` yet while Hermes warms them in a background thread.
            return {
              'providers': [
                {
                  'slug': 'openai-codex',
                  'name': 'ChatGPT or Codex Subscription',
                  'authenticated': true,
                },
                {
                  'slug': 'openrouter',
                  'name': 'OpenRouter',
                  'authenticated': true,
                },
              ],
            };
          }
          return {
            'providers': [
              {
                'slug': 'openai-codex',
                'name': 'ChatGPT or Codex Subscription',
                'authenticated': true,
                'usage': {
                  'windows': [
                    {
                      'label': 'Weekly',
                      'used_percent': 70,
                      'resets_at': now.add(const Duration(days: 5)).toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
              },
              {
                'slug': 'openrouter',
                'name': 'OpenRouter',
                'authenticated': true,
                'usage': {
                  'windows': [
                    {'label': 'API key quota', 'used_percent': 9, 'scope': 'account'},
                  ],
                },
              },
            ],
          };
        },
      );
      addTearDown(session.dispose);

      expect(await session.load(), isTrue);
      expect(reads, 2);
      expect(session.state.snapshots.map((s) => s.providerSlug), [
        'openai-codex',
        'openrouter',
      ]);

      // Empty result is never written to warm cache, so reopening reloads cleanly.
      ProfileQuotaSession.clearWarmCache();
      var emptyReads = 0;
      final emptySession = ProfileQuotaSession(
        profiles: const ['default'],
        cacheKey: 'claw:empty',
        coldCacheRetryDelays: const [Duration.zero],
        clock: () => now,
        readModelOptions: (_, {required refresh}) async {
          emptyReads++;
          return {
            'providers': [
              {'slug': 'openai-codex', 'name': 'Codex', 'authenticated': false},
            ],
          };
        },
      );
      addTearDown(emptySession.dispose);
      expect(await emptySession.load(), isTrue);
      expect(emptyReads, 1); // Unauthenticated provider triggers zero retries.

      final reopenedEmpty = ProfileQuotaSession(
        profiles: const ['default'],
        cacheKey: 'claw:empty',
        clock: () => now.add(const Duration(seconds: 5)),
        readModelOptions: (_, {required refresh}) async => {'providers': []},
      );
      addTearDown(reopenedEmpty.dispose);
      expect(reopenedEmpty.state.loadedOnce, isFalse);
    });

    test(
      'tracks historyAvailable and re-reads quota-history after on-demand picker_usage completes',
      () async {
        ProfileQuotaSession.clearWarmCache();
        var historyReads = 0;
        var pickerFinished = false;
        final pickerGate = Completer<Map<String, dynamic>>();
        final reset = now.add(const Duration(days: 17, hours: 15));

        final session = ProfileQuotaSession(
          profiles: const ['default'],
          cacheKey: 'claw:on-demand-history',
          clock: () => now,
          readModelOptions: (_, {required refresh}) async => {
            'providers': [
              {
                'slug': 'google-ai-ultra',
                'name': 'Google AI Ultra plan',
                'authenticated': true,
                'usage': {'on_demand': true, 'display_mode': 'persistent'},
              },
            ],
          },
          readPickerUsage: (_) async {
            final res = await pickerGate.future;
            pickerFinished = true;
            return res;
          },
          readQuotaHistory: (_, {required days}) async {
            historyReads++;
            if (!pickerFinished) {
              // Parallel read landed before picker_usage=1 populated Hermes's cache.
              return {'contractVersion': 1, 'days': days, 'series': <Object>[]};
            }
            return {
              'contractVersion': 1,
              'days': days,
              'series': [
                {
                  'provider': 'google-account',
                  'window_label': 'Monthly allowance',
                  'scope': 'account',
                  'points': [
                    {
                      'ts_ms': now.millisecondsSinceEpoch,
                      'used_fraction': 0.45,
                      'resets_at_ms': reset.millisecondsSinceEpoch,
                    },
                  ],
                },
              ],
            };
          },
        );
        addTearDown(session.dispose);

        final loadFuture = session.load();
        await Future<void>.delayed(Duration.zero);
        expect(historyReads, 1);
        expect(session.state.historyAvailable, isTrue);

        pickerGate.complete({
          'providers': [
            {
              'slug': 'google-ai-ultra',
              'name': 'Google AI Ultra plan',
              'usage': {
                'on_demand': true,
                'display_mode': 'persistent',
                'precision': 1,
                'windows': [
                  {
                    'label': 'Monthly allowance',
                    'used_percent': 45.0,
                    'resets_at': reset.toIso8601String(),
                    'scope': 'account',
                  },
                ],
              },
            },
          ],
        });

        expect(await loadFuture, isTrue);
        expect(historyReads, 2);
        expect(session.state.historyAvailable, isTrue);
        final google = session.state.forProvider('google-ai-ultra')!;
        final series = session.state.historyFor(google);
        expect(series, isNotNull);
        expect(series!.points, hasLength(1));
        expect(series.points.single.usedFraction, 0.45);
        expect(series.displayLabel, 'Monthly allowance');

        // Warm cache preserves historyAvailable across instant reopens.
        final reopened = ProfileQuotaSession(
          profiles: const ['default'],
          cacheKey: 'claw:on-demand-history',
          clock: () => now.add(const Duration(seconds: 5)),
          readModelOptions: (_, {required refresh}) async => {'providers': []},
        );
        addTearDown(reopened.dispose);
        expect(reopened.state.historyAvailable, isTrue);

        // Vanilla Hermes (404 -> null) keeps historyAvailable false and never retries.
        var vanillaHistoryReads = 0;
        final vanillaSession = ProfileQuotaSession(
          profiles: const ['default'],
          clock: () => now,
          readModelOptions: (_, {required refresh}) async => {
            'providers': [
              {
                'slug': 'google-ai-ultra',
                'name': 'Google AI Ultra plan',
                'authenticated': true,
                'usage': {'on_demand': true},
              },
            ],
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
                      'label': 'Monthly allowance',
                      'used_percent': 45.0,
                      'resets_at': reset.toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
              },
            ],
          },
          readQuotaHistory: (_, {required days}) async {
            vanillaHistoryReads++;
            return null;
          },
        );
        addTearDown(vanillaSession.dispose);
        expect(await vanillaSession.load(), isTrue);
        expect(vanillaHistoryReads, 1);
        expect(vanillaSession.state.historyAvailable, isFalse);
      },
    );

    test(
      'orders weekly Gemini (antigravity-oauth) first, monthly (google-ai-ultra) second, and picks Gemini 7d trend',
      () async {
        ProfileQuotaSession.clearWarmCache();
        final gemReset = now.add(const Duration(days: 4));
        final gem5hReset = now.add(const Duration(hours: 1, minutes: 19));
        final monthlyReset = now.add(const Duration(days: 17));

        final session = ProfileQuotaSession(
          profiles: const ['default'],
          clock: () => now,
          readModelOptions: (_, {required refresh}) async => {
            'providers': [
              {
                'slug': 'openai-codex',
                'name': 'ChatGPT or Codex Subscription',
                'authenticated': true,
                'usage': {
                  'windows': [
                    {
                      'label': 'Weekly',
                      'used_percent': 82.0,
                      'resets_at': gemReset.toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
              },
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
                      'resets_at': monthlyReset.toIso8601String(),
                      'scope': 'account',
                    },
                  ],
                },
              },
              {
                'slug': 'antigravity-oauth',
                'name': 'Google Antigravity (OAuth)',
                'authenticated': true,
                'usage': {
                  'windows': [
                    {
                      'label': 'Gemini 7d',
                      'used_percent': 26.6,
                      'resets_at': gemReset.toIso8601String(),
                      'scope': 'account',
                    },
                    {
                      'label': 'Gemini 5h',
                      'used_percent': 20.3,
                      'resets_at': gem5hReset.toIso8601String(),
                      'scope': 'account',
                    },
                    {
                      'label': 'Claude/GPT 7d',
                      'used_percent': 0.0,
                      'resets_at': null,
                      'scope': 'account',
                    },
                    {
                      'label': 'Claude/GPT 5h',
                      'used_percent': 0.0,
                      'resets_at': null,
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
              // Listed alphabetically before Gemini 7d, untouched at 0%.
              {
                'provider': 'antigravity-oauth',
                'window_label': 'Claude/GPT 7d',
                'scope': 'account',
                'points': [
                  {
                    'ts_ms': now
                        .subtract(const Duration(hours: 6))
                        .millisecondsSinceEpoch,
                    'used_fraction': 0.0,
                  },
                  {
                    'ts_ms': now.millisecondsSinceEpoch,
                    'used_fraction': 0.0,
                  },
                ],
              },
              {
                'provider': 'antigravity-oauth',
                'window_label': 'Gemini 7d',
                'scope': 'account',
                'points': [
                  {
                    'ts_ms': now
                        .subtract(const Duration(hours: 6))
                        .millisecondsSinceEpoch,
                    'used_fraction': 0.18,
                    'resets_at_ms': gemReset.millisecondsSinceEpoch,
                  },
                  {
                    'ts_ms': now.millisecondsSinceEpoch,
                    'used_fraction': 0.266,
                    'resets_at_ms': gemReset.millisecondsSinceEpoch,
                  },
                ],
              },
            ],
          },
        );
        addTearDown(session.dispose);

        expect(await session.load(), isTrue);
        expect(session.state.snapshots.map((s) => s.providerSlug), [
          'antigravity-oauth',
          'google-ai-ultra',
          'openai-codex',
        ]);
        final agy = session.state.snapshots.first;
        expect(agy.meters[0].shortLabel, 'Gemini 7d');
        expect(agy.meters[1].shortLabel, 'Gemini 5h');
        expect(agy.meters[2].shortLabel, 'Claude/GPT 7d');
        expect(agy.meters[3].shortLabel, 'Claude/GPT 5h');
        expect(
          ProviderQuotaSnapshot.isKnownNonPostpaidProvider('antigravity-oauth'),
          isTrue,
        );
        final primaryHistory = session.state.historyFor(agy);
        expect(primaryHistory?.windowLabel, 'Gemini 7d');
      },
    );

    test(
      'canonicalizes all Antigravity provider aliases and flags cold warmup even when other quotas decoded',
      () {
        final gemReset = now.add(const Duration(days: 4, hours: 6));
        final windows = AppConnectionQuotaWindow.decodeModelOptions({
          'providers': [
            {
              'slug': 'antigravity-oauth',
              'name': 'Google Antigravity (OAuth)',
              'authenticated': true,
              'usage': {
                'windows': [
                  {
                    'label': 'Gemini 7d',
                    'used_percent': 26.6,
                    'resets_at': gemReset.toIso8601String(),
                    'scope': 'account',
                  },
                ],
              },
            },
          ],
        }, now: now);

        for (final alias in const [
          'antigravity',
          'antigravity-oauth',
          'antigravity_oauth',
          'google-antigravity',
          'google_antigravity',
          'agy-oauth',
          'agy_oauth',
        ]) {
          final matched = AppConnectionQuotaWindow.lookupForProvider(
            windows,
            alias,
          );
          expect(matched?.label, 'Gemini 7d', reason: 'alias=$alias');
        }

        final coldPayload = {
          'providers': [
            {
              'slug': 'openai-codex',
              'authenticated': true,
              'usage': {
                'windows': [
                  {
                    'label': 'Weekly',
                    'used_percent': 82.0,
                    'resets_at': gemReset.toIso8601String(),
                  },
                ],
              },
            },
            {
              'slug': 'antigravity',
              'authenticated': true,
            },
          ],
        };
        expect(
          ProviderQuotaSnapshot.needsColdCacheWarmup(
            coldPayload,
            hasDecodedAny: true,
          ),
          isTrue,
        );
        expect(
          ProviderQuotaSnapshot.needsColdCacheWarmup({
            'providers': [
              {
                'slug': 'antigravity',
                'authenticated': true,
                'usage': {
                  'windows': [
                    {
                      'label': 'Gemini 7d',
                      'used_percent': 26.6,
                      'resets_at': gemReset.toIso8601String(),
                    },
                  ],
                },
              },
            ],
          }, hasDecodedAny: true),
          isFalse,
        );
      },
    );
  });
}
