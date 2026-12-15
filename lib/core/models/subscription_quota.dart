import 'model_catalog_details.dart';
import 'provider_access.dart';

/// The four distinct billing / quota patterns observed across Hermes providers.
enum SubscriptionQuotaPattern {
  rollingWindow,
  planAllowance,
  prepaidCredits,
  postpaidSpend,
}

/// Visual tone derived from measured usage, credit floor, or burn pace.
enum QuotaSeverity { normal, warning, danger }

/// Plain-English burn pace band compared against linear elapsed window time.
enum QuotaPaceBand { underPace, onPace, aheadOfPace }

/// Pure linear-time pace assessment for one quota window with a known duration.
///
/// Guardrails suppress noisy early-window multipliers (`< 10%` elapsed), while
/// still flagging genuine early spikes (`>= 25%` already consumed and at least
/// 15 percentage points ahead of elapsed time) as [QuotaPaceBand.aheadOfPace].
/// Untouched windows (`0%` used) leave [band] `null` so no redundant pace label
/// is rendered.
final class QuotaPaceAssessment {
  const QuotaPaceAssessment({
    required this.elapsedFraction,
    required this.paceRatio,
    required this.isAheadOfPace,
    this.band,
    this.projectedTimeToLimit,
    this.projectedEarlyBy,
  });

  /// Fraction of the window duration that has already elapsed (`0.0..1.0`).
  final double elapsedFraction;

  /// `usedFraction / elapsedFraction`, or `null` while elapsed time is too
  /// small (`< 10%`) to form a reliable multiplier.
  final double? paceRatio;

  /// True when consumption is projected to exhaust the window ahead of reset.
  final bool isAheadOfPace;

  /// Plain-English pace classification (`Under pace`, `On pace`, `Ahead of pace`),
  /// or `null` when the window is untouched or still too early to judge.
  final QuotaPaceBand? band;

  /// Estimated remaining time until reaching 100% at the current burn rate.
  final Duration? projectedTimeToLimit;

  /// How far ahead of the scheduled reset the window would exhaust.
  final Duration? projectedEarlyBy;

  int get elapsedPercent => (elapsedFraction.clamp(0.0, 1.0) * 100).round();

  String? get compactPaceLabel {
    final ratio = paceRatio;
    if (ratio == null || !ratio.isFinite || ratio <= 0) return null;
    return '${ratio.toStringAsFixed(1)}×';
  }

  String? statusLabel({required bool exhausted}) {
    if (exhausted) return 'Limit reached';
    final ratio = paceRatio;
    return switch (band) {
      null => null,
      QuotaPaceBand.underPace =>
        ratio != null ? 'Under pace (${ratio.toStringAsFixed(1)}×)' : 'Under pace',
      QuotaPaceBand.onPace =>
        ratio != null ? 'On pace (${ratio.toStringAsFixed(1)}×)' : 'On pace',
      QuotaPaceBand.aheadOfPace => _aheadStatusLabel(ratio),
    };
  }

  String _aheadStatusLabel(double? ratio) {
    final early = projectedEarlyBy;
    final parts = <String>[
      'Ahead of pace',
      if (ratio != null && ratio.isFinite && ratio > 0)
        '${ratio.toStringAsFixed(1)}×',
      if (early != null && early.inMinutes >= 5)
        'runs out ~${formatShortQuotaDuration(early)} early',
    ];
    return parts.join(' · ');
  }

  /// Evaluates burn pace against linear time for a window with known [duration]
  /// and future [resetsAt]. Returns `null` if duration or reset is unknown or
  /// the window has already reset.
  static QuotaPaceAssessment? evaluate({
    required double usedFraction,
    required Duration? duration,
    required DateTime? resetsAt,
    required DateTime now,
  }) {
    if (duration == null || duration <= Duration.zero || resetsAt == null) {
      return null;
    }
    final remaining = resetsAt.difference(now);
    if (remaining <= Duration.zero) return null;
    final totalMs = duration.inMilliseconds;
    final remainingMs = remaining.inMilliseconds.clamp(0, totalMs);
    final elapsedMs = totalMs - remainingMs;
    final elapsedFraction = (elapsedMs / totalMs).clamp(0.0, 1.0);
    final used = usedFraction.clamp(0.0, 1.0);

    // Untouched window: keep elapsed notch position without pace-label clutter.
    if (used <= 0.005) {
      return QuotaPaceAssessment(
        elapsedFraction: elapsedFraction,
        paceRatio: null,
        isAheadOfPace: false,
      );
    }

    // Early-window guardrail (<10% elapsed): suppress noisy multipliers (e.g.
    // "29×"), but still catch genuine spikes (>=25% used & >=15pp ahead).
    if (elapsedFraction < 0.10) {
      final earlySpike =
          used < 1.0 && used >= 0.25 && (used - elapsedFraction) >= 0.15;
      return QuotaPaceAssessment(
        elapsedFraction: elapsedFraction,
        paceRatio: null,
        isAheadOfPace: earlySpike,
        band: earlySpike ? QuotaPaceBand.aheadOfPace : null,
      );
    }

    final ratio = used / elapsedFraction;
    final ahead =
        used < 1.0 &&
        used >= 0.25 &&
        ((used - elapsedFraction) >= 0.15 || ratio >= 1.45);
    final QuotaPaceBand band;
    if (ahead) {
      band = QuotaPaceBand.aheadOfPace;
    } else if (ratio < 0.85 && (elapsedFraction - used) >= 0.05) {
      band = QuotaPaceBand.underPace;
    } else {
      band = QuotaPaceBand.onPace;
    }

    Duration? timeToLimit;
    Duration? earlyBy;
    if (used > 0 && used < 1.0 && elapsedMs > 0) {
      final totalProjectedMs = (elapsedMs / used).round();
      final remainingToLimitMs = totalProjectedMs - elapsedMs;
      if (remainingToLimitMs > 0) {
        timeToLimit = Duration(milliseconds: remainingToLimitMs);
        final earlyMs = remainingMs - remainingToLimitMs;
        if (earlyMs > 0) {
          earlyBy = Duration(milliseconds: earlyMs);
        }
      }
    }

    return QuotaPaceAssessment(
      elapsedFraction: elapsedFraction,
      paceRatio: ratio,
      isAheadOfPace: ahead,
      band: band,
      projectedTimeToLimit: timeToLimit,
      projectedEarlyBy: earlyBy,
    );
  }
}

/// Formats a positive countdown duration (`45s`, `14m`, `2h 15m`, `1d 3h`).
String formatShortQuotaDuration(Duration remaining) {
  if (remaining <= Duration.zero) return '0s';
  if (remaining.inDays >= 1) {
    final hours = remaining.inHours % 24;
    return hours > 0
        ? '${remaining.inDays}d ${hours}h'
        : '${remaining.inDays}d';
  }
  if (remaining.inHours >= 1) {
    final minutes = remaining.inMinutes % 60;
    return minutes > 0
        ? '${remaining.inHours}h ${minutes}m'
        : '${remaining.inHours}h';
  }
  if (remaining.inMinutes >= 1) {
    return '${remaining.inMinutes}m';
  }
  final seconds = remaining.inSeconds < 1 ? 1 : remaining.inSeconds;
  return '${seconds}s';
}

/// Canonical upstream window duration inferred only from published Hermes labels
/// or explicit IDs. Unknown/custom plugin labels return `null` (never guessed).
Duration? knownQuotaWindowDuration({required String id, required String label}) {
  final idNorm = id.trim().toLowerCase();
  final labelNorm = label.trim().toLowerCase();
  if (idNorm == 'day' ||
      labelNorm == 'daily allowance' ||
      labelNorm == 'daily' ||
      labelNorm.contains('24h') ||
      labelNorm.contains('24-hour')) {
    return const Duration(hours: 24);
  }
  if (idNorm == 'week' ||
      labelNorm == 'weekly allowance' ||
      labelNorm == 'weekly' ||
      labelNorm == 'weekly limit' ||
      labelNorm == 'current week' ||
      labelNorm == 'opus week' ||
      labelNorm == 'sonnet week' ||
      labelNorm.contains('7d') ||
      labelNorm.contains('7-day')) {
    return const Duration(days: 7);
  }
  if (idNorm == 'month' || labelNorm == 'monthly allowance') {
    return const Duration(days: 30);
  }
  if (idNorm == 'five_hour' ||
      labelNorm == 'session' ||
      labelNorm == 'current session' ||
      labelNorm.contains('5h') ||
      labelNorm.contains('5-hour')) {
    return const Duration(hours: 5);
  }
  return null;
}

/// One model's share of a persistent pooled allowance (proportion of usage so
/// far, never a separate per-model limit).
final class QuotaModelShare {
  const QuotaModelShare({required this.modelId, required this.percent});

  final String modelId;
  final double percent;

  String get displayName {
    final trimmed = modelId.trim();
    final slash = trimmed.lastIndexOf('/');
    return slash >= 0 && slash < trimmed.length - 1
        ? trimmed.substring(slash + 1)
        : trimmed;
  }

  String formattedPercent({int precision = 1}) {
    final clamped = percent.clamp(0.0, 100.0);
    if (precision == 0) return '${clamped.round()}%';
    return '${clamped.toStringAsFixed(1)}%';
  }
}

/// One measurable quota or allowance bar.
final class QuotaMeterObservation {
  const QuotaMeterObservation({
    required this.id,
    required this.label,
    required this.usedFraction,
    this.scope = 'account',
    this.resetsAt,
    this.windowDuration,
    this.showRemaining = false,
    this.detail,
    this.precision = 0,
    this.warnUsedPercent,
    this.dangerUsedPercent,
  });

  final String id;
  final String label;

  /// Consumed fraction in `0.0..1.0`. Even when [showRemaining] is true
  /// (e.g., Nous plan allowances), [usedFraction] stays `1.0 - leftFraction`
  /// so meter fill and linear-time pace share one monotonic scale.
  final double usedFraction;

  /// `account`, `model`, `all`, `top_tier`, etc.
  final String scope;
  final DateTime? resetsAt;
  final Duration? windowDuration;

  /// When true, the primary label reads `<X>% left` instead of `<X>% used`.
  final bool showRemaining;
  final String? detail;

  /// Decimal precision (`0` or `1`) declared by the provider's usage policy.
  final int precision;

  /// Optional provider-declared warning/danger percentage thresholds (`0..100`).
  final double? warnUsedPercent;
  final double? dangerUsedPercent;

  double get usedPercent => (usedFraction.clamp(0.0, 1.0)) * 100.0;
  double get leftFraction => (1.0 - usedFraction).clamp(0.0, 1.0);
  bool get isExhausted => usedFraction >= 1.0;

  bool isActiveAt(DateTime now) => resetsAt == null || resetsAt!.isAfter(now);

  QuotaPaceAssessment? paceAt(DateTime now) => QuotaPaceAssessment.evaluate(
    usedFraction: usedFraction,
    duration: windowDuration,
    resetsAt: resetsAt,
    now: now,
  );

  QuotaSeverity severityAt(DateTime now) {
    final active = isActiveAt(now);
    if (!active) return QuotaSeverity.normal;
    var warnPct = warnUsedPercent ?? 85.0;
    var dangerPct = dangerUsedPercent ?? 100.0;
    if (!warnPct.isFinite || !dangerPct.isFinite || dangerPct < warnPct) {
      warnPct = 85.0;
      dangerPct = 100.0;
    }
    if (isExhausted || usedPercent >= dangerPct) return QuotaSeverity.danger;
    final pace = paceAt(now);
    if (usedPercent >= warnPct || pace?.isAheadOfPace == true) {
      return QuotaSeverity.warning;
    }
    return QuotaSeverity.normal;
  }

  String get valueLabel {
    if (showRemaining) {
      if (leftFraction > 0 && leftFraction < 0.01) return '<1% left';
      return '${(leftFraction * 100).floor()}% left';
    }
    if (precision == 1) {
      if (usedFraction > 0 && usedPercent < 0.1) return '<0.1% used';
      return '${usedPercent.clamp(0.0, 100.0).toStringAsFixed(1)}% used';
    }
    if (usedFraction > 0 && usedFraction < 0.01) return '<1% used';
    return '${usedPercent.round().clamp(0, 100)}% used';
  }

  String get shortLabel {
    final lower = label.trim().toLowerCase();
    if (lower == 'session' ||
        lower == 'current session' ||
        lower == '5h' ||
        lower == '5-hour') {
      return '5h';
    }
    if (lower == 'weekly' || lower == 'current week' || lower == 'weekly limit') {
      return '7d';
    }
    if (lower == 'opus week') return 'Opus 7d';
    if (lower == 'sonnet week') return 'Sonnet 7d';
    if (lower == 'daily allowance' || id == 'day') return 'Daily';
    if (lower == 'weekly allowance' || id == 'week') return 'Weekly';
    if (lower == 'monthly allowance' || id == 'month') return 'Monthly';
    if (lower == 'large models' || id == 'top_tier') return 'Large';
    if (lower == 'api key quota') return 'Key cap';
    return label.trim().isEmpty ? id : label.trim();
  }

  String? resetCountdownLabel(DateTime now) {
    final reset = resetsAt;
    if (reset == null) return null;
    final remaining = reset.difference(now);
    if (remaining <= Duration.zero) return 'Ready';
    return 'Resets in ${formatShortQuotaDuration(remaining)}';
  }

  String compactSummary(DateTime now) {
    final active = isActiveAt(now);
    final pace = active ? paceAt(now) : null;
    final parts = <String>[
      if (shortLabel.isNotEmpty) shortLabel,
      if (active) valueLabel,
      if (pace?.isAheadOfPace == true && pace?.compactPaceLabel != null)
        '${pace!.compactPaceLabel!} pace',
      if (resetsAt != null) resetCountdownLabel(now)!,
    ];
    return parts.isEmpty ? 'Ready' : parts.join(' · ');
  }
}

/// One account inside a multi-account credential pool.
/// No cross-account percentage is ever fabricated across pooled accounts.
final class PooledQuotaAccount {
  PooledQuotaAccount({
    required this.id,
    required this.label,
    required this.state,
    required Iterable<QuotaMeterObservation> meters,
    this.resetsAt,
  }) : meters = List.unmodifiable(meters);

  final String id;
  final String label;
  final AccountUsageState state;
  final List<QuotaMeterObservation> meters;
  final DateTime? resetsAt;

  String get displayName => label.trim().isEmpty ? 'Account' : label.trim();
}

/// Complete, immutable quota/credit/spend observation for one provider within
/// a captured profile.
final class ProviderQuotaSnapshot {
  ProviderQuotaSnapshot({
    required this.providerSlug,
    required this.providerName,
    required this.pattern,
    this.profileName,
    this.planName,
    this.pausedLabel,
    this.creditsPay,
    Iterable<QuotaMeterObservation> meters = const [],
    Iterable<PooledQuotaAccount> accounts = const [],
    Iterable<QuotaModelShare> modelShares = const [],
    this.unavailable = false,
    this.unavailableReason,
    this.precision = 0,
    this.remainingCreditsUsd,
    this.todaySpendUsd,
    this.weekSpendUsd,
    this.dailyTargetUsd,
  }) : meters = List.unmodifiable(meters),
       accounts = List.unmodifiable(accounts),
       modelShares = List.unmodifiable(modelShares);

  final String providerSlug;
  final String providerName;
  final SubscriptionQuotaPattern pattern;
  final String? profileName;
  final String? planName;
  final String? pausedLabel;
  final bool? creditsPay;
  final List<QuotaMeterObservation> meters;
  final List<PooledQuotaAccount> accounts;
  final List<QuotaModelShare> modelShares;
  final bool unavailable;
  final String? unavailableReason;
  final int precision;
  final double? remainingCreditsUsd;
  final double? todaySpendUsd;
  final double? weekSpendUsd;
  final double? dailyTargetUsd;

  bool get isPooled => accounts.isNotEmpty;

  bool get hasAnyData =>
      meters.isNotEmpty ||
      accounts.isNotEmpty ||
      remainingCreditsUsd != null ||
      todaySpendUsd != null ||
      pausedLabel != null ||
      unavailable;

  /// All active meters across top-level windows and pooled accounts.
  Iterable<QuotaMeterObservation> get allMeters sync* {
    yield* meters;
    for (final account in accounts) {
      yield* account.meters;
    }
  }

  /// Estimated credit runway in days when both remaining balance and today's
  /// spend are known and positive.
  double? get estimatedRunwayDays {
    final balance = remainingCreditsUsd;
    final daily = todaySpendUsd;
    if (balance == null || daily == null || daily <= 0) return null;
    return (balance / daily).clamp(0.0, 9999.0);
  }

  /// Picks the highest-priority meter (exhausted > fast pace > highest usage >
  /// soonest reset) for compact badges or composer cues.
  QuotaMeterObservation? tightestMeter(DateTime now) {
    final candidates = allMeters.toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => _compareMeterPriority(a, b, now));
    return candidates.first;
  }

  static int _compareMeterPriority(
    QuotaMeterObservation a,
    QuotaMeterObservation b,
    DateTime now,
  ) {
    final aSev = a.severityAt(now).index;
    final bSev = b.severityAt(now).index;
    if (aSev != bSev) return bSev.compareTo(aSev);
    final pctCmp = b.usedFraction.compareTo(a.usedFraction);
    if (pctCmp != 0) return pctCmp;
    final aReset = a.resetsAt;
    final bReset = b.resetsAt;
    if (aReset != null && bReset != null) return aReset.compareTo(bReset);
    if (aReset != null) return -1;
    if (bReset != null) return 1;
    return 0;
  }

  QuotaSeverity overallSeverity(DateTime now, {double lowCreditFloorUsd = 5.0}) {
    var highest = QuotaSeverity.normal;
    if (pausedLabel != null) highest = QuotaSeverity.warning;
    if (remainingCreditsUsd != null) {
      if (remainingCreditsUsd! < lowCreditFloorUsd) {
        return QuotaSeverity.danger;
      }
      final runway = estimatedRunwayDays;
      if (runway != null && runway < 2.0) {
        highest = QuotaSeverity.warning;
      }
    }
    if (todaySpendUsd != null &&
        dailyTargetUsd != null &&
        dailyTargetUsd! > 0) {
      final frac = todaySpendUsd! / dailyTargetUsd!;
      if (frac >= 1.0) return QuotaSeverity.danger;
      if (frac >= 0.75) highest = QuotaSeverity.warning;
    }
    for (final account in accounts) {
      if (account.state == AccountUsageState.limited) {
        final active =
            account.resetsAt == null || account.resetsAt!.isAfter(now);
        if (active) {
          highest = QuotaSeverity.warning;
        }
      }
    }
    for (final meter in allMeters) {
      final sev = meter.severityAt(now);
      if (sev.index > highest.index) highest = sev;
    }
    return highest;
  }

  /// Whether a composer cue in "Near limit or fast pace" mode should surface.
  bool shouldAlertComposer(DateTime now, {double lowCreditFloorUsd = 5.0}) {
    if (overallSeverity(now, lowCreditFloorUsd: lowCreditFloorUsd) !=
        QuotaSeverity.normal) {
      return true;
    }
    final tight = tightestMeter(now);
    if (tight != null && tight.isActiveAt(now) && tight.usedFraction >= 0.70) {
      return true;
    }
    return false;
  }

  /// Single compact summary suitable for Connections rows.
  String compactSummary(DateTime now, {double lowCreditFloorUsd = 5.0}) {
    if (remainingCreditsUsd != null) {
      final bal = '\$${remainingCreditsUsd!.toStringAsFixed(2)} left';
      final runway = estimatedRunwayDays;
      if (remainingCreditsUsd! < lowCreditFloorUsd) {
        return '$bal · Low balance';
      }
      if (runway != null) {
        final daysLabel = runway < 3
            ? runway.toStringAsFixed(1)
            : runway.round().toString();
        return '$bal · ~${daysLabel}d runway';
      }
      return bal;
    }
    if (isPooled) {
      final limitedCount = accounts
          .where((a) => a.state == AccountUsageState.limited)
          .length;
      if (limitedCount > 0) {
        return '$limitedCount of ${accounts.length} limited';
      }
      final tight = tightestMeter(now);
      if (tight != null) return tight.compactSummary(now);
      return '${accounts.length} accounts ready';
    }
    final tight = tightestMeter(now);
    if (tight != null) return tight.compactSummary(now);
    if (todaySpendUsd != null) {
      return '\$${todaySpendUsd!.toStringAsFixed(2)} today';
    }
    if (unavailable) return 'Usage unavailable';
    return 'Ready';
  }

  ProviderQuotaSnapshot copyWith({
    double? remainingCreditsUsd,
    double? todaySpendUsd,
    double? weekSpendUsd,
    double? dailyTargetUsd,
  }) => ProviderQuotaSnapshot(
    providerSlug: providerSlug,
    providerName: providerName,
    pattern: pattern,
    profileName: profileName,
    planName: planName,
    pausedLabel: pausedLabel,
    creditsPay: creditsPay,
    meters: meters,
    accounts: accounts,
    modelShares: modelShares,
    unavailable: unavailable,
    unavailableReason: unavailableReason,
    precision: precision,
    remainingCreditsUsd: remainingCreditsUsd ?? this.remainingCreditsUsd,
    todaySpendUsd: todaySpendUsd ?? this.todaySpendUsd,
    weekSpendUsd: weekSpendUsd ?? this.weekSpendUsd,
    dailyTargetUsd: dailyTargetUsd ?? this.dailyTargetUsd,
  );

  /// Returns true when any provider in a stock `/api/model/options` response
  /// declares `usage.on_demand == true` (meaning its live windows require a
  /// follow-up `GET /api/model/options?picker_usage=1` read).
  static bool hasOnDemandProviders(Map<String, dynamic> response) {
    final providers = response['providers'];
    if (providers is! List) return false;
    for (final row in providers) {
      if (row is! Map) continue;
      final usage = row['usage'];
      if (usage is Map && usage['on_demand'] == true) {
        return true;
      }
    }
    return false;
  }

  /// Returns true when a stock `/api/model/options` response contains at least
  /// one authenticated non-custom provider without `usage` or `plan_usage` yet.
  ///
  /// Stock Hermes populates `account_usage_cache` asynchronously in the
  /// background when a cached entry is missing or older than 15 minutes
  /// (`SNAPSHOT_STALE_AFTER_S`), so the first read after idle returns empty
  /// `usage` while `refresh_account_usage_async` warms the cache in ~1–2s.
  static bool hasColdBackgroundQuotaCandidates(Map<String, dynamic> response) {
    final providers = response['providers'];
    if (providers is! List) return false;
    for (final row in providers) {
      if (row is! Map) continue;
      if (row['authenticated'] != true) continue;
      if (row['is_user_defined'] == true) continue;
      final usage = row['usage'];
      if (usage is Map || row['plan_usage'] is Map) continue;
      final rawSlug = row['slug'];
      if (rawSlug is String && rawSlug.trim().isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  /// Returns true when an authenticated built-in subscription or credit
  /// provider that uses Hermes's background `account_usage_cache` has no
  /// `usage` or `plan_usage` attached yet.
  static bool hasColdKnownSubscriptionProvider(Map<String, dynamic> response) {
    final providers = response['providers'];
    if (providers is! List) return false;
    for (final row in providers) {
      if (row is! Map) continue;
      if (row['authenticated'] != true) continue;
      if (row['is_user_defined'] == true) continue;
      final usage = row['usage'];
      if (usage is Map || row['plan_usage'] is Map) continue;
      final rawSlug = row['slug'];
      if (rawSlug is! String || rawSlug.trim().isEmpty) continue;
      final norm = _canonicalAlias(rawSlug.trim().toLowerCase());
      if (norm == 'openai-codex' ||
          norm == 'anthropic' ||
          norm == 'openrouter' ||
          norm == 'nous' ||
          norm == 'antigravity-oauth') {
        return true;
      }
    }
    return false;
  }

  /// Returns true when a `/api/model/options` response warrants a short
  /// follow-up read to pick up asynchronous Hermes `account_usage_cache`
  /// warm-up: either no quotas have decoded yet and a non-custom provider
  /// lacks usage, or a known background-cached subscription/credit provider
  /// still has no `usage` / `plan_usage` attached.
  static bool needsColdCacheWarmup(
    Map<String, dynamic> response, {
    required bool hasDecodedAny,
  }) =>
      (!hasDecodedAny && hasColdBackgroundQuotaCandidates(response)) ||
      hasColdKnownSubscriptionProvider(response);

  /// Merges the `usage` blocks from a stock `/api/model/options?picker_usage=1`
  /// response into the base `/api/model/options` response without losing models,
  /// pricing, or other catalog metadata.
  static Map<String, dynamic> mergeOnDemandPayload(
    Map<String, dynamic> base,
    Map<String, dynamic>? onDemand,
  ) {
    if (onDemand == null) return base;
    final onDemandProviders = onDemand['providers'];
    if (onDemandProviders is! List || onDemandProviders.isEmpty) return base;

    final bySlug = <String, Map<String, dynamic>>{};
    for (final row in onDemandProviders) {
      if (row is! Map) continue;
      final rawSlug = row['slug'];
      if (rawSlug is! String || rawSlug.trim().isEmpty) continue;
      if (row['usage'] is! Map) continue;
      bySlug[rawSlug.trim().toLowerCase()] = Map<String, dynamic>.from(row);
    }
    if (bySlug.isEmpty) return base;

    final baseProviders = base['providers'];
    final merged = <Object?>[];
    final matchedSlugs = <String>{};
    if (baseProviders is List) {
      for (final row in baseProviders) {
        if (row is Map) {
          final rawSlug = row['slug'];
          final slug = rawSlug is String ? rawSlug.trim().toLowerCase() : '';
          final extra = slug.isEmpty ? null : bySlug[slug];
          if (extra != null) {
            matchedSlugs.add(slug);
            merged.add({...row, 'usage': extra['usage']});
            continue;
          }
        }
        merged.add(row);
      }
    }
    for (final entry in bySlug.entries) {
      if (!matchedSlugs.contains(entry.key)) {
        merged.add(entry.value);
      }
    }
    return {...base, 'providers': merged};
  }

  /// Collects canonical provider slugs from `/api/model/options` that are
  /// covered by subscriptions, plan allowances, on-demand quotas, or prepaid
  /// credits so they are never double-counted as pay-as-you-go API spend.
  static Set<String> extractNonPostpaidProviderSlugs(
    Map<String, dynamic> response,
  ) {
    final providers = response['providers'];
    if (providers is! List) return const {};
    final out = <String>{};
    for (final row in providers) {
      if (row is! Map) continue;
      final rawSlug = row['slug'];
      if (rawSlug is! String || rawSlug.trim().isEmpty) continue;
      final slug = rawSlug.trim().toLowerCase();
      final hasUsage = row['usage'] is Map;
      final hasPlan = row['plan_usage'] is Map;
      if (hasUsage || hasPlan || isKnownNonPostpaidProvider(slug)) {
        out.add(_canonicalAlias(slug));
      }
    }
    return out;
  }

  static bool isKnownNonPostpaidProvider(String? providerSlug) {
    if (providerSlug == null || providerSlug.trim().isEmpty) return false;
    final norm = _canonicalAlias(providerSlug.trim().toLowerCase());
    return norm == 'openai-codex' ||
        norm == 'openrouter' ||
        norm == 'nous' ||
        norm == 'antigravity' ||
        norm == 'antigravity-oauth' ||
        norm == 'google-ai-ultra' ||
        norm == 'google-ultra' ||
        norm == 'gemini-cli';
  }

  /// Canonical display ordering for provider quota cards within a profile:
  /// places the primary weekly Gemini quota (`antigravity-oauth`) first,
  /// followed by the separate monthly allowance (`google-ai-ultra`), then
  /// remaining providers alphabetically by display name.
  static int compareDisplayOrder(
    ProviderQuotaSnapshot a,
    ProviderQuotaSnapshot b,
  ) {
    final pCmp = (a.profileName ?? '').compareTo(b.profileName ?? '');
    if (pCmp != 0) return pCmp;
    int rank(ProviderQuotaSnapshot s) {
      final norm = _canonicalAlias(s.providerSlug.trim().toLowerCase());
      return switch (norm) {
        'antigravity-oauth' || 'antigravity' => 0,
        'google-ai-ultra' || 'google-ultra' => 1,
        _ => 2,
      };
    }

    final rCmp = rank(a).compareTo(rank(b));
    if (rCmp != 0) return rCmp;
    return a.providerName.toLowerCase().compareTo(b.providerName.toLowerCase());
  }

  /// Canonical single decoder for stock `/api/model/options` payloads.
  ///
  /// Handles `usage.windows`, `usage.accounts`, `plan_usage.gauges` (correctly
  /// reading `left_fraction`, with fallback to `used_fraction` if ever sent),
  /// and `limit` (`scope == 'account'`).
  static List<ProviderQuotaSnapshot> decodeModelOptions(
    Map<String, dynamic> response, {
    String? profileName,
  }) {
    final providers = response['providers'];
    if (providers is! List) return const [];
    final results = <ProviderQuotaSnapshot>[];

    for (final row in providers) {
      if (row is! Map) continue;
      final rawSlug = row['slug'];
      if (rawSlug is! String || rawSlug.trim().isEmpty) continue;
      final slug = rawSlug.trim().toLowerCase();
      final rawName = row['name'];
      final name = rawName is String && rawName.trim().isNotEmpty
          ? rawName.trim()
          : slug;

      final plan = PlanUsage.parse(row['plan_usage']);
      final meters = <QuotaMeterObservation>[];
      final accounts = <PooledQuotaAccount>[];

      if (plan != null) {
        for (final gauge in plan.gauges) {
          meters.add(
            QuotaMeterObservation(
              id: gauge.id,
              label: gauge.label,
              usedFraction: (1.0 - gauge.leftFraction).clamp(0.0, 1.0),
              scope: gauge.scope.isEmpty ? 'all' : gauge.scope,
              resetsAt: gauge.resetsAt,
              windowDuration: knownQuotaWindowDuration(
                id: gauge.id,
                label: gauge.label,
              ),
            ),
          );
        }
      } else {
        // Check legacy/fallback `plan_usage.gauges` with `used_fraction` if kind wasn't usage_window.
        final rawPlan = row['plan_usage'];
        if (rawPlan is Map && rawPlan['gauges'] is List) {
          for (final g in rawPlan['gauges'] as List) {
            if (g is! Map) continue;
            final left = g['left_fraction'];
            final usedRaw = g['used_fraction'];
            double? usedFrac;
            if (left is num && left.isFinite) {
              usedFrac = (1.0 - left.toDouble()).clamp(0.0, 1.0);
            } else if (usedRaw is num && usedRaw.isFinite) {
              usedFrac = usedRaw.toDouble().clamp(0.0, 1.0);
            }
            final reset = providerStatusDate(
              g['resets_at_ms'] ?? g['resets_at'],
            );
            if (usedFrac == null && reset == null) continue;
            final rawLabel = (g['title'] ?? g['label']);
            final label = rawLabel is String && rawLabel.trim().isNotEmpty
                ? rawLabel.trim()
                : 'Allowance';
            final id = g['label'] is String ? (g['label'] as String) : label;
            meters.add(
              QuotaMeterObservation(
                id: id,
                label: label,
                usedFraction: usedFrac ?? 0.0,
                scope: g['scope'] is String ? g['scope'] as String : 'all',
                resetsAt: reset,
                windowDuration: knownQuotaWindowDuration(id: id, label: label),
              ),
            );
          }
        }
      }

      final usage = row['usage'];
      final modelShares = <QuotaModelShare>[];
      var isUnavailable = false;
      String? unavailableReason;
      var precision = 0;
      double? warnUsedPercent;
      double? dangerUsedPercent;

      if (usage is Map) {
        precision = usage['precision'] == 1 ? 1 : 0;
        warnUsedPercent = _percentThreshold(usage['warn_used_percent']);
        dangerUsedPercent = _percentThreshold(usage['danger_used_percent']);
        if (plan == null) {
          _collectUsageWindows(
            usage['windows'],
            meters,
            precision: precision,
            warnUsedPercent: warnUsedPercent,
            dangerUsedPercent: dangerUsedPercent,
          );
        }
        _collectModelShares(usage['model_shares'], modelShares);
        final persistent = usage['display_mode'] == 'persistent';
        final rawShowUnavailable = usage['show_unavailable'];
        final showUnavailable = rawShowUnavailable is bool
            ? rawShowUnavailable
            : persistent;
        if (usage['unavailable'] == true && showUnavailable) {
          isUnavailable = true;
          final rawReason = usage['unavailable_reason'];
          unavailableReason =
              rawReason is String && rawReason.trim().isNotEmpty
              ? rawReason.trim()
              : 'Usage temporarily unavailable';
        }
        final rawAccounts = usage['accounts'];
        if (rawAccounts is List) {
          for (final entry in rawAccounts) {
            if (entry is! Map) continue;
            final id = entry['id'] is String ? entry['id'] as String : '';
            final label = entry['label'] is String
                ? entry['label'] as String
                : '';
            final stateName = entry['state'] is String
                ? entry['state'] as String
                : 'unknown';
            final acctState =
                AccountUsageState.values
                    .where((s) => s.name == stateName)
                    .firstOrNull ??
                AccountUsageState.unknown;
            final acctMeters = <QuotaMeterObservation>[];
            _collectUsageWindows(
              entry['windows'],
              acctMeters,
              precision: precision,
              warnUsedPercent: warnUsedPercent,
              dangerUsedPercent: dangerUsedPercent,
            );
            final acctReset = providerStatusDate(entry['resets_at']);
            if (acctMeters.isEmpty &&
                acctState == AccountUsageState.limited &&
                acctReset != null) {
              acctMeters.add(
                QuotaMeterObservation(
                  id: 'limited',
                  label: label.trim().isEmpty ? 'Account limit' : label.trim(),
                  usedFraction: 1.0,
                  resetsAt: acctReset,
                ),
              );
            }
            accounts.add(
              PooledQuotaAccount(
                id: id,
                label: label,
                state: acctState,
                meters: acctMeters,
                resetsAt: acctReset,
              ),
            );
          }
        }
      }

      final limit = row['limit'];
      if (limit is Map && limit['scope'] == 'account') {
        final reset = providerStatusDate(limit['resets_at']);
        if (reset != null && !meters.any((m) => m.isExhausted)) {
          meters.add(
            QuotaMeterObservation(
              id: 'account-rate-limit',
              label: 'Rate limit',
              usedFraction: 1.0,
              resetsAt: reset,
            ),
          );
        }
      }

      if (meters.isEmpty &&
          accounts.isEmpty &&
          plan?.pauseLabel == null &&
          !isUnavailable) {
        continue;
      }

      final pattern = plan != null
          ? SubscriptionQuotaPattern.planAllowance
          : slug == 'openrouter'
          ? SubscriptionQuotaPattern.prepaidCredits
          : SubscriptionQuotaPattern.rollingWindow;

      results.add(
        ProviderQuotaSnapshot(
          providerSlug: slug,
          providerName: name,
          pattern: pattern,
          profileName: profileName,
          planName: plan?.plan,
          pausedLabel: plan?.pauseLabel,
          creditsPay: plan?.creditsPay,
          meters: meters,
          accounts: accounts,
          modelShares: modelShares,
          unavailable: isUnavailable && meters.isEmpty && accounts.isEmpty,
          unavailableReason: isUnavailable && meters.isEmpty && accounts.isEmpty
              ? unavailableReason
              : null,
          precision: precision,
        ),
      );
    }

    return List.unmodifiable(results);
  }

  /// Derives a snapshot for a single [ModelProvider] already decoded in a
  /// [ModelCatalog], e.g. for the active chat's composer pill.
  static ProviderQuotaSnapshot? fromModelProvider(
    ModelProvider provider, {
    String? profileName,
    String? activeModel,
  }) {
    final meters = <QuotaMeterObservation>[];
    final accounts = <PooledQuotaAccount>[];
    final plan = provider.planUsage;

    final modelShares = <QuotaModelShare>[];
    var isUnavailable = false;
    String? unavailableReason;
    var precision = 0;

    if (plan != null) {
      final isFree =
          activeModel != null && provider.usageLevels[activeModel] == 'free';
      final isSubBilled =
          activeModel != null && plan.subscriptionModelIds.contains(activeModel);
      if (activeModel != null && (isFree || isSubBilled)) {
        return null;
      }
      final isLarge =
          activeModel != null &&
          (provider.usageLevels[activeModel] == 'top_tier' ||
              plan.topTierModelIds.contains(activeModel));
      for (final gauge in plan.gauges) {
        if (activeModel != null &&
            gauge.scope == 'top_tier' &&
            !isLarge) {
          continue;
        }
        meters.add(
          QuotaMeterObservation(
            id: gauge.id,
            label: gauge.label,
            usedFraction: (1.0 - gauge.leftFraction).clamp(0.0, 1.0),
            scope: gauge.scope.isEmpty ? 'all' : gauge.scope,
            resetsAt: gauge.resetsAt,
            windowDuration: knownQuotaWindowDuration(
              id: gauge.id,
              label: gauge.label,
            ),
          ),
        );
      }
    } else if (provider.usage case final usage?) {
      precision = usage.precision;
      for (final w in usage.windows) {
        if (!_windowMatchesModel(w.label, w.scope, activeModel)) continue;
        meters.add(
          QuotaMeterObservation(
            id: w.label.toLowerCase(),
            label: w.label,
            usedFraction: (w.usedPercent / 100.0).clamp(0.0, 1.0),
            scope: w.scope,
            resetsAt: w.resetsAt,
            windowDuration: knownQuotaWindowDuration(
              id: w.label,
              label: w.label,
            ),
            precision: usage.precision,
            warnUsedPercent: usage.warnUsedPercent,
            dangerUsedPercent: usage.dangerUsedPercent,
          ),
        );
      }
      for (final share in usage.modelShares) {
        modelShares.add(
          QuotaModelShare(modelId: share.modelId, percent: share.percent),
        );
      }
      if (usage.unavailable && usage.showUnavailable) {
        isUnavailable = true;
        unavailableReason =
            usage.unavailableReason ?? 'Usage temporarily unavailable';
      }
      for (final acct in usage.accounts) {
        accounts.add(
          PooledQuotaAccount(
            id: acct.id,
            label: acct.label,
            state: acct.state,
            resetsAt: acct.resetsAt,
            meters: [
              for (final w in acct.windows)
                if (_windowMatchesModel(w.label, w.scope, activeModel))
                  QuotaMeterObservation(
                    id: w.label.toLowerCase(),
                    label: w.label,
                    usedFraction: (w.usedPercent / 100.0).clamp(0.0, 1.0),
                    scope: w.scope,
                    resetsAt: w.resetsAt,
                    windowDuration: knownQuotaWindowDuration(
                      id: w.label,
                      label: w.label,
                    ),
                    precision: usage.precision,
                    warnUsedPercent: usage.warnUsedPercent,
                    dangerUsedPercent: usage.dangerUsedPercent,
                  ),
            ],
          ),
        );
      }
    }

    if (meters.isEmpty &&
        accounts.isEmpty &&
        plan?.pauseLabel == null &&
        !isUnavailable) {
      return null;
    }

    final slug = provider.slug.trim().toLowerCase();
    return ProviderQuotaSnapshot(
      providerSlug: slug,
      providerName: provider.name,
      pattern: plan != null
          ? SubscriptionQuotaPattern.planAllowance
          : slug == 'openrouter'
          ? SubscriptionQuotaPattern.prepaidCredits
          : SubscriptionQuotaPattern.rollingWindow,
      profileName: profileName,
      planName: plan?.plan,
      pausedLabel: plan?.pauseLabel,
      creditsPay: plan?.creditsPay,
      meters: meters,
      accounts: accounts,
      modelShares: modelShares,
      unavailable: isUnavailable && meters.isEmpty && accounts.isEmpty,
      unavailableReason: isUnavailable && meters.isEmpty && accounts.isEmpty
          ? unavailableReason
          : null,
      precision: precision,
    );
  }

  /// Derives a single-meter snapshot from the live `session.usage` `plan_gauge`.
  static ProviderQuotaSnapshot fromCurrentPlanGauge(
    CurrentPlanGauge gauge, {
    required String providerSlug,
    required String providerName,
    String? profileName,
  }) => ProviderQuotaSnapshot(
    providerSlug: providerSlug.trim().toLowerCase(),
    providerName: providerName,
    pattern: SubscriptionQuotaPattern.planAllowance,
    profileName: profileName,
    meters: [
      QuotaMeterObservation(
        id: gauge.id,
        label: gauge.label,
        usedFraction: (gauge.usedBasisPoints.clamp(0, 10000) / 10000.0),
        resetsAt: gauge.resetsAt,
        windowDuration: knownQuotaWindowDuration(
          id: gauge.id,
          label: gauge.label,
        ),
      ),
    ],
  );

  /// Parses optional credit balance (`Credits balance: $XX.XX`) and daily spend
  /// (`$X.XX today`) emitted by stock Hermes `session.account_usage` lines
  /// (e.g. OpenRouter or Codex extra credits). Never invents missing amounts.
  static ({double? balanceUsd, double? todaySpendUsd}) parseCreditLines(
    Iterable<String> lines,
  ) {
    double? balance;
    double? today;
    final balPattern = RegExp(
      r'(?:credits balance|total usable)\s*:\s*\$(\d+(?:\.\d+)?)',
      caseSensitive: false,
    );
    final todayPattern = RegExp(
      r'\$(\d+(?:\.\d+)?)\s+today\b',
      caseSensitive: false,
    );
    for (final line in lines) {
      if (balance == null) {
        final match = balPattern.firstMatch(line);
        if (match != null) balance = double.tryParse(match.group(1)!);
      }
      if (today == null) {
        final match = todayPattern.firstMatch(line);
        if (match != null) today = double.tryParse(match.group(1)!);
      }
    }
    return (balanceUsd: balance, todaySpendUsd: today);
  }

  /// Matches a provider slug/alias (`claude-code` ↔ `anthropic`, `openai-codex` ↔ `codex`).
  static bool matchesProviderSlug(String a, String b) {
    final normA = a.trim().toLowerCase();
    final normB = b.trim().toLowerCase();
    if (normA.isEmpty || normB.isEmpty) return false;
    if (normA == normB) return true;
    return _canonicalAlias(normA) == _canonicalAlias(normB);
  }

  static String _canonicalAlias(String slug) => switch (slug) {
    'claude-code' || 'anthropic' || 'claude' => 'anthropic',
    'openai-codex' || 'codex' => 'openai-codex',
    'antigravity' ||
    'antigravity-oauth' ||
    'antigravity_oauth' ||
    'google-antigravity' ||
    'google_antigravity' ||
    'agy-oauth' ||
    'agy_oauth' => 'antigravity-oauth',
    'google-ai-ultra' ||
    'google_ai_ultra' ||
    'google-account' ||
    'solstice' ||
    'solstice-oauth' => 'google-ai-ultra',
    _ => slug,
  };

  static bool _windowMatchesModel(
    String label,
    String scope,
    String? activeModel,
  ) {
    if (activeModel == null || scope.toLowerCase() != 'model') return true;
    final modelLower = activeModel.toLowerCase();
    final labelLower = label.toLowerCase();
    if (labelLower.contains('opus')) return modelLower.contains('opus');
    if (labelLower.contains('sonnet')) return modelLower.contains('sonnet');
    if (labelLower.contains('haiku')) return modelLower.contains('haiku');
    return true;
  }

  static double? _percentThreshold(Object? value) {
    if (value is! num || !value.isFinite) return null;
    final pct = value.toDouble();
    return pct >= 0 && pct <= 100 ? pct : null;
  }

  static void _collectModelShares(
    Object? rawShares,
    List<QuotaModelShare> out,
  ) {
    if (rawShares is! List) return;
    for (final entry in rawShares) {
      if (entry is! Map) continue;
      final rawId = entry['model_id'];
      final rawPct = entry['percent'];
      if (rawId is! String || rawId.trim().isEmpty) continue;
      if (rawPct is! num || !rawPct.isFinite || rawPct <= 0) continue;
      out.add(
        QuotaModelShare(modelId: rawId.trim(), percent: rawPct.toDouble()),
      );
    }
  }

  static void _collectUsageWindows(
    Object? rawWindows,
    List<QuotaMeterObservation> out, {
    int precision = 0,
    double? warnUsedPercent,
    double? dangerUsedPercent,
  }) {
    if (rawWindows is! List) return;
    for (final entry in rawWindows) {
      if (entry is! Map) continue;
      final used = entry['used_percent'];
      final reset = providerStatusDate(
        entry['resets_at'] ?? entry['resets_at_ms'],
      );
      final usedFraction = used is num && used.isFinite && used >= 0
          ? (used.toDouble() / 100.0).clamp(0.0, 1.0)
          : null;
      if (usedFraction == null && reset == null) continue;
      final rawLabel = entry['label'];
      final label = rawLabel is String ? rawLabel.trim() : '';
      final scope = entry['scope'] is String
          ? (entry['scope'] as String).trim()
          : 'account';
      final detail = entry['detail'] is String
          ? (entry['detail'] as String).trim()
          : null;
      out.add(
        QuotaMeterObservation(
          id: label.toLowerCase(),
          label: label.isEmpty ? 'Usage' : label,
          usedFraction: usedFraction ?? 0.0,
          scope: scope.isEmpty ? 'account' : scope,
          resetsAt: reset,
          windowDuration: knownQuotaWindowDuration(id: label, label: label),
          detail: detail?.isEmpty == true ? null : detail,
          precision: precision,
          warnUsedPercent: warnUsedPercent,
          dangerUsedPercent: dangerUsedPercent,
        ),
      );
    }
  }
}

/// One time-series sample from `GET /api/plugins/wing/quota-history/v1`.
final class QuotaHistoryPoint {
  const QuotaHistoryPoint({
    required this.timestamp,
    this.usedFraction,
    this.resetsAt,
    this.creditsRemainingUsd,
    this.creditsTodayUsd,
  });

  final DateTime timestamp;
  final double? usedFraction;
  final DateTime? resetsAt;
  final double? creditsRemainingUsd;
  final double? creditsTodayUsd;
}

/// One provider/window historical curve captured by `wing-hermes-plugin`.
final class QuotaHistorySeries {
  static const String creditsWindowLabel = '__credits__';

  QuotaHistorySeries({
    required this.providerSlug,
    required this.windowLabel,
    required Iterable<QuotaHistoryPoint> points,
    this.profileName,
    this.accountId = '',
    this.accountLabel = '',
    this.scope = 'account',
    this.plan = '',
  }) : points = List.unmodifiable(points);

  final String providerSlug;
  final String? profileName;
  final String accountId;
  final String accountLabel;
  final String windowLabel;
  final String scope;
  final String plan;
  final List<QuotaHistoryPoint> points;

  bool get isCreditsSeries => windowLabel == creditsWindowLabel;

  Duration? get windowDuration => isCreditsSeries
      ? null
      : knownQuotaWindowDuration(id: windowLabel, label: windowLabel);

  String get displayLabel =>
      isCreditsSeries ? 'Credits balance' : formatWindowLabel(windowLabel);

  /// Formats a raw Hermes quota window label into the compact 7d chart header
  /// label shared by populated and collecting trend frames.
  static String formatWindowLabel(String rawLabel) {
    final trimmed = rawLabel.trim();
    if (trimmed.isEmpty) return 'Quota';
    final lower = trimmed.toLowerCase();
    return switch (lower) {
      'session' || 'current session' => '5h session',
      'weekly' || 'current week' => '7d weekly',
      'day' || 'daily' => 'Daily',
      'month' || 'monthly' => 'Monthly',
      _ => trimmed,
    };
  }

  /// Minimum non-zero usage in a cycle before a `resetsAt` shift is treated as
  /// a cycle reset rather than idle or post-reset window drift.
  static const double _minCycleUsageForReset = 0.01;

  /// Indices into [points] where a new reset window began (either `resetsAt`
  /// shifted forward by >15m after non-trivial usage in the cycle, or
  /// `usedFraction` dropped by >= 20 percentage points).
  List<int> get resetBoundaryIndices {
    if (isCreditsSeries || points.length < 2) return const [];
    final boundaries = <int>[];
    var cyclePeak = points[0].usedFraction ?? 0.0;
    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];
      final prevReset = prev.resetsAt;
      final currReset = curr.resetsAt;
      final prevUsed = prev.usedFraction;
      final currUsed = curr.usedFraction;
      final resetMovedForward =
          prevReset != null &&
          currReset != null &&
          currReset.difference(prevReset).inMinutes > 15;
      final largeDrop =
          prevUsed != null &&
          currUsed != null &&
          (prevUsed - currUsed) >= 0.20;

      if (largeDrop) {
        if (boundaries.isNotEmpty &&
            boundaries.last == i - 1 &&
            prevUsed >= 0.20) {
          // A `resetsAt` shift landed one sample before the usage counter
          // dropped; coalesce them into the drop index.
          boundaries[boundaries.length - 1] = i;
        } else {
          boundaries.add(i);
        }
        cyclePeak = currUsed;
        continue;
      }

      if (resetMovedForward && cyclePeak >= _minCycleUsageForReset) {
        boundaries.add(i);
        cyclePeak = currUsed ?? 0.0;
        continue;
      }

      if (currUsed != null && currUsed > cyclePeak) {
        cyclePeak = currUsed;
      }
    }
    return boundaries;
  }

  /// Peak `% used` reached just before the most recent observed window reset,
  /// or `null` if no reset occurred within this series.
  double? get peakBeforeLastReset {
    final resets = resetBoundaryIndices;
    if (resets.isEmpty) return null;
    final lastResetIndex = resets.last;
    final prevStart = resets.length >= 2 ? resets[resets.length - 2] : 0;
    double? peak;
    for (var i = prevStart; i < lastResetIndex; i++) {
      final u = points[i].usedFraction;
      if (u != null && (peak == null || u > peak)) {
        peak = u;
      }
    }
    return peak;
  }

  /// Average daily balance drop in USD across the observed credits series,
  /// ignoring top-up jumps where the balance increased.
  double? get averageDailyCreditBurnUsd {
    if (!isCreditsSeries || points.length < 2) return null;
    final first = points.first.timestamp;
    final last = points.last.timestamp;
    final spanDays = last.difference(first).inMinutes / 1440.0;
    if (spanDays < 0.25) return null;
    var totalBurn = 0.0;
    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1].creditsRemainingUsd;
      final curr = points[i].creditsRemainingUsd;
      if (prev != null && curr != null && prev > curr) {
        totalBurn += prev - curr;
      }
    }
    if (totalBurn <= 0) return null;
    return totalBurn / spanDays;
  }

  /// Active window start/end bounds for plotting the linear-pace diagonal
  /// (`0% -> 100%`) over the current cycle when known.
  ({DateTime start, DateTime end})? activeLinearWindow(DateTime now) {
    if (isCreditsSeries || points.isEmpty) return null;
    final duration = windowDuration;
    if (duration == null) return null;
    final latestReset = points.last.resetsAt;
    if (latestReset == null || !latestReset.isAfter(now)) return null;
    return (start: latestReset.subtract(duration), end: latestReset);
  }

  static List<QuotaHistorySeries> decodePayload(
    Map<String, dynamic> payload, {
    String? profileName,
  }) {
    final rawSeries = payload['series'];
    if (rawSeries is! List) return const [];
    final out = <QuotaHistorySeries>[];
    for (final item in rawSeries) {
      if (item is! Map) continue;
      final provider = item['provider'] is String
          ? (item['provider'] as String).trim()
          : '';
      final windowLabel = item['window_label'] is String
          ? (item['window_label'] as String).trim()
          : '';
      if (provider.isEmpty || windowLabel.isEmpty) continue;
      final rawPoints = item['points'];
      if (rawPoints is! List) continue;
      final points = <QuotaHistoryPoint>[];
      for (final rawPoint in rawPoints) {
        if (rawPoint is! Map) continue;
        final tsMs = rawPoint['ts_ms'];
        if (tsMs is! num || !tsMs.isFinite) continue;
        final used = rawPoint['used_fraction'];
        final resets = rawPoint['resets_at_ms'];
        final credits = rawPoint['credits_remaining_usd'];
        final today = rawPoint['credits_today_usd'];
        points.add(
          QuotaHistoryPoint(
            timestamp: DateTime.fromMillisecondsSinceEpoch(
              tsMs.round(),
              isUtc: true,
            ),
            usedFraction: used is num && used.isFinite
                ? used.toDouble().clamp(0.0, 1.0)
                : null,
            resetsAt: resets is num && resets.isFinite && resets > 0
                ? DateTime.fromMillisecondsSinceEpoch(
                    resets.round(),
                    isUtc: true,
                  )
                : null,
            creditsRemainingUsd: credits is num && credits.isFinite && credits >= 0
                ? credits.toDouble()
                : null,
            creditsTodayUsd: today is num && today.isFinite && today >= 0
                ? today.toDouble()
                : null,
          ),
        );
      }
      if (points.isEmpty) continue;
      points.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      out.add(
        QuotaHistorySeries(
          providerSlug: provider,
          profileName: profileName,
          accountId: item['account_id'] is String
              ? (item['account_id'] as String).trim()
              : '',
          accountLabel: item['account_label'] is String
              ? (item['account_label'] as String).trim()
              : '',
          windowLabel: windowLabel,
          scope: item['scope'] is String
              ? (item['scope'] as String).trim()
              : 'account',
          plan: item['plan'] is String ? (item['plan'] as String).trim() : '',
          points: points,
        ),
      );
    }
    return out;
  }

  /// Selects the most informative 7-day trend series to display inside
  /// [ProviderQuotaCard] for [snapshot]. Includes 1-sample series so freshly
  /// tracked providers can plot their initial observation while multi-sample
  /// series always take priority.
  static QuotaHistorySeries? pickPrimaryFor(
    Iterable<QuotaHistorySeries> all,
    ProviderQuotaSnapshot snapshot,
  ) {
    final matching = [
      for (final series in all)
        if (series.points.isNotEmpty &&
            series.profileName == snapshot.profileName &&
            ProviderQuotaSnapshot.matchesProviderSlug(
              series.providerSlug,
              snapshot.providerSlug,
            ))
          series,
    ];
    if (matching.isEmpty) return null;

    if (snapshot.pattern == SubscriptionQuotaPattern.prepaidCredits) {
      QuotaHistorySeries? fallbackSingle;
      for (final series in matching) {
        if (!series.isCreditsSeries) continue;
        if (series.points.length >= 2) return series;
        fallbackSingle ??= series;
      }
      if (fallbackSingle != null) return fallbackSingle;
    }

    int score(QuotaHistorySeries s) {
      final multiPointBonus = s.points.length >= 2 ? 1000 : 0;
      if (s.isCreditsSeries) return multiPointBonus + 10;
      final dur = s.windowDuration;
      final scopeBonus = s.scope.toLowerCase() == 'account' || s.scope == 'all'
          ? 20
          : 0;
      final last = s.points.last;
      final activeBonus =
          ((last.usedFraction ?? 0) > 0 || last.resetsAt != null) ? 10 : 0;
      final geminiBonus = s.windowLabel.toLowerCase().contains('gemini')
          ? 5
          : 0;
      final base = dur == null
          ? 15
          : dur.inDays >= 7
          ? 100
          : dur.inHours >= 24
          ? 80
          : 50;
      return multiPointBonus + base + scopeBonus + activeBonus + geminiBonus;
    }

    matching.sort((a, b) {
      final cmp = score(b).compareTo(score(a));
      if (cmp != 0) return cmp;
      return b.points.length.compareTo(a.points.length);
    });
    return matching.first;
  }
}
