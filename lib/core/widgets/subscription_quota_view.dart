import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/app_preferences.dart';
import '../models/model_catalog_details.dart';
import '../models/subscription_quota.dart';
import '../services/profile_quota_session.dart';
import '../theme/wing_theme.dart';
import 'studio_action_label.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

Color _severityColor(WingTokens tokens, QuotaSeverity severity) =>
    switch (severity) {
      QuotaSeverity.danger => tokens.danger,
      QuotaSeverity.warning => tokens.warning,
      QuotaSeverity.normal => tokens.accent,
    };

/// Compact Studio pill badge used inside quota cards.
class _QuotaBadge extends StatelessWidget {
  const _QuotaBadge({
    required this.label,
    required this.color,
    this.filled = true,
  });

  final String label;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: WingSpacing.sm,
      vertical: 2,
    ),
    decoration: BoxDecoration(
      color: filled ? color.withValues(alpha: 0.14) : Colors.transparent,
      borderRadius: WingRadius.control,
      border: Border.all(color: color.withValues(alpha: filled ? 0.35 : 0.4)),
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
      ),
    ),
  );
}

/// 4dp rounded Studio progress bar with an optional 2px vertical linear-time
/// notch marking elapsed window time.
class QuotaBarTrack extends StatelessWidget {
  const QuotaBarTrack({
    super.key,
    required this.usedFraction,
    required this.fillColor,
    this.elapsedFraction,
    this.barHeight = 4,
    this.trackHeight = 10,
  });

  final double usedFraction;
  final Color fillColor;
  final double? elapsedFraction;
  final double barHeight;
  final double trackHeight;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final used = usedFraction.clamp(0.0, 1.0);
    final elapsed = elapsedFraction?.clamp(0.02, 0.98);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 120.0;
        return SizedBox(
          height: trackHeight,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: barHeight,
                  width: width,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: tokens.border),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FractionallySizedBox(
                        widthFactor: used,
                        heightFactor: 1,
                        child: ColoredBox(color: fillColor),
                      ),
                    ),
                  ),
                ),
              ),
              if (elapsed != null)
                Positioned(
                  left: (width * elapsed - 1).clamp(0.0, width - 2),
                  top: 0,
                  bottom: 0,
                  child: DecoratedBox(
                    key: const ValueKey('quota-linear-time-notch'),
                    decoration: BoxDecoration(
                      color: tokens.onSurface.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(1),
                    ),
                    child: SizedBox(width: 2, height: trackHeight),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// One labeled quota/allowance row with a [QuotaBarTrack], tabular percentage,
/// reset countdown, and optional linear-time pace readout.
class QuotaNotchBar extends StatelessWidget {
  const QuotaNotchBar({
    super.key,
    required this.meter,
    required this.now,
    this.showPaceNotch = true,
    this.showPaceCaption = true,
  });

  final QuotaMeterObservation meter;
  final DateTime now;
  final bool showPaceNotch;
  final bool showPaceCaption;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final active = meter.isActiveAt(now);
    final severity = meter.severityAt(now);
    final fillColor = active
        ? _severityColor(tokens, severity)
        : tokens.success;
    final pctColor = switch (severity) {
      QuotaSeverity.danger => tokens.danger,
      QuotaSeverity.warning => tokens.warning,
      QuotaSeverity.normal => tokens.onSurface,
    };
    final pace = active && showPaceNotch ? meter.paceAt(now) : null;
    final resetLabel = meter.resetCountdownLabel(now);
    final paceText = pace?.statusLabel(exhausted: meter.isExhausted);

    return Semantics(
      label: [
        meter.label,
        if (active) meter.valueLabel else 'Ready',
        ?paceText,
        ?resetLabel,
      ].join(', '),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: WingSpacing.sm,
            runSpacing: 2,
            children: [
              Text(
                meter.label,
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    active ? meter.valueLabel : 'Ready',
                    style: tokens.typography.label.copyWith(
                      color: active ? pctColor : tokens.success,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                    ),
                  ),
                  if (resetLabel != null)
                    Text(
                      '· $resetLabel',
                      style: tokens.typography.label.copyWith(
                        color: tokens.muted,
                        letterSpacing: 0,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 2),
          QuotaBarTrack(
            usedFraction: active ? meter.usedFraction : 0.0,
            fillColor: fillColor,
            elapsedFraction: pace?.elapsedFraction,
          ),
          if (showPaceCaption && pace != null && paceText != null) ...[
            const SizedBox(height: 2),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: WingSpacing.sm,
              runSpacing: 2,
              children: [
                Text(
                  paceText,
                  style: tokens.typography.label.copyWith(
                    fontSize: 11,
                    letterSpacing: 0,
                    color: switch (severity) {
                      QuotaSeverity.danger => tokens.danger,
                      QuotaSeverity.warning => tokens.warning,
                      QuotaSeverity.normal =>
                        pace.band == QuotaPaceBand.underPace
                            ? tokens.success
                            : tokens.muted,
                    },
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  '${pace.elapsedPercent}% elapsed',
                  style: tokens.typography.label.copyWith(
                    fontSize: 11,
                    letterSpacing: 0,
                    color: tokens.muted,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
          if (meter.detail case final detail?) ...[
            const SizedBox(height: 2),
            Text(
              detail,
              style: tokens.typography.label.copyWith(
                fontSize: 11,
                letterSpacing: 0,
                color: tokens.muted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Shared Studio card rendering any of the four Hermes provider usage patterns
/// (rolling windows, pooled accounts, plan allowances, prepaid credits, or
/// postpaid daily spend).
class ProviderQuotaCard extends StatelessWidget {
  const ProviderQuotaCard({
    super.key,
    required this.snapshot,
    required this.now,
    this.options = QuotaDisplayOptions.defaults,
    this.historySeries,
    this.showEmptyHistory = false,
    this.highlightAsCurrentChat = false,
    this.trailingSlot,
  });

  final ProviderQuotaSnapshot snapshot;
  final DateTime now;
  final QuotaDisplayOptions options;
  final QuotaHistorySeries? historySeries;

  /// When true (the server exposes Wing Companion's `/quota-history/v1`), show
  /// a consistent 7d trend frame even before 2+ samples have been collected for
  /// this provider. Stays false on vanilla Hermes.
  final bool showEmptyHistory;
  final bool highlightAsCurrentChat;
  final Widget? trailingSlot;

  QuotaMeterObservation? _primaryTrendMeter() {
    final candidates = snapshot.allMeters.toList();
    if (candidates.isEmpty) return null;
    int score(QuotaMeterObservation m) {
      final dur = m.windowDuration;
      final scopeBonus = m.scope.toLowerCase() == 'account' || m.scope == 'all'
          ? 20
          : 0;
      final activeBonus = (m.usedFraction > 0 || m.resetsAt != null) ? 10 : 0;
      final geminiBonus = m.label.toLowerCase().contains('gemini') ? 5 : 0;
      final base = dur == null
          ? 15
          : dur.inDays >= 7
          ? 100
          : dur.inHours >= 24
          ? 80
          : 50;
      return base + scopeBonus + activeBonus + geminiBonus;
    }

    candidates.sort((a, b) => score(b).compareTo(score(a)));
    return candidates.first;
  }

  String _emptyHistoryLabel() {
    if (snapshot.pattern == SubscriptionQuotaPattern.prepaidCredits) {
      return 'Credits balance';
    }
    final primary = _primaryTrendMeter();
    if (primary != null) {
      return QuotaHistorySeries.formatWindowLabel(primary.label);
    }
    return 'Quota';
  }

  ({DateTime start, DateTime end})? _fallbackLinearWindow() {
    if (snapshot.pattern == SubscriptionQuotaPattern.prepaidCredits) {
      return null;
    }
    final meter = _primaryTrendMeter();
    final duration = meter?.windowDuration;
    final reset = meter?.resetsAt;
    if (duration == null || reset == null || !reset.isAfter(now)) {
      return null;
    }
    return (start: reset.subtract(duration), end: reset);
  }

  bool get _tracksHistory =>
      snapshot.pattern != SubscriptionQuotaPattern.postpaidSpend &&
      (snapshot.meters.isNotEmpty ||
          snapshot.accounts.isNotEmpty ||
          snapshot.remainingCreditsUsd != null);

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final lowFloor = options.lowCreditFloorUsd.toDouble();
    final runway = snapshot.estimatedRunwayDays;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: WingSpacing.sm,
              runSpacing: WingSpacing.xs,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: WingSpacing.xs,
                  runSpacing: WingSpacing.xs,
                  children: [
                    Text(
                      snapshot.providerName,
                      style: tokens.typography.section.copyWith(fontSize: 14),
                    ),
                    if (highlightAsCurrentChat)
                      _QuotaBadge(label: 'This chat', color: tokens.accent),
                    if (snapshot.profileName case final profile?)
                      _QuotaBadge(
                        label: profile,
                        color: tokens.muted,
                        filled: false,
                      ),
                  ],
                ),
                if (snapshot.unavailable &&
                    snapshot.meters.isEmpty &&
                    snapshot.accounts.isEmpty)
                  _QuotaBadge(
                    label: 'Unavailable',
                    color: tokens.muted,
                    filled: false,
                  )
                else if (snapshot.planName case final plan?
                    when plan.isNotEmpty)
                  Text(
                    plan,
                    style: tokens.typography.label.copyWith(
                      color: tokens.muted,
                      letterSpacing: 0,
                    ),
                  )
                else if (snapshot.isPooled)
                  Text(
                    '${snapshot.accounts.length} pooled',
                    style: tokens.typography.label.copyWith(
                      color: tokens.muted,
                      letterSpacing: 0,
                    ),
                  ),
              ],
            ),
            if (snapshot.pausedLabel case final paused?) ...[
              const SizedBox(height: WingSpacing.xs),
              Text(
                paused,
                style: tokens.typography.label.copyWith(
                  color: tokens.warning,
                  letterSpacing: 0,
                ),
              ),
            ],
            if (snapshot.remainingCreditsUsd case final balance?) ...[
              const SizedBox(height: WingSpacing.sm),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: WingSpacing.sm,
                runSpacing: WingSpacing.xs,
                children: [
                  Text(
                    '\$${balance.toStringAsFixed(2)} remaining',
                    style: tokens.typography.section.copyWith(
                      fontSize: 16,
                      color: balance < lowFloor
                          ? tokens.danger
                          : (runway != null && runway < 2)
                          ? tokens.warning
                          : tokens.onSurface,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                    ),
                  ),
                  if (balance < lowFloor)
                    _QuotaBadge(
                      label: 'Below \$${options.lowCreditFloorUsd} floor',
                      color: tokens.danger,
                    )
                  else if (runway != null)
                    _QuotaBadge(
                      label:
                          '~${runway < 3 ? runway.toStringAsFixed(1) : runway.round()}d runway',
                      color: runway < 2 ? tokens.warning : tokens.success,
                    ),
                ],
              ),
              if (snapshot.todaySpendUsd case final today?) ...[
                const SizedBox(height: 2),
                Text(
                  '\$${today.toStringAsFixed(2)} spent today',
                  style: tokens.typography.label.copyWith(
                    color: tokens.muted,
                    letterSpacing: 0,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ] else if (snapshot.pattern ==
                    SubscriptionQuotaPattern.postpaidSpend &&
                snapshot.todaySpendUsd != null) ...[
              const SizedBox(height: WingSpacing.sm),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: WingSpacing.sm,
                runSpacing: WingSpacing.xs,
                children: [
                  Text(
                    '\$${snapshot.todaySpendUsd!.toStringAsFixed(2)} today',
                    style: tokens.typography.section.copyWith(
                      fontSize: 16,
                      color:
                          snapshot.dailyTargetUsd != null &&
                              snapshot.dailyTargetUsd! > 0 &&
                              snapshot.todaySpendUsd! >=
                                  snapshot.dailyTargetUsd!
                          ? tokens.danger
                          : tokens.onSurface,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                    ),
                  ),
                  if (snapshot.weekSpendUsd case final week?)
                    Text(
                      '\$${week.toStringAsFixed(2)} past 7d',
                      style: tokens.typography.label.copyWith(
                        color: tokens.muted,
                        letterSpacing: 0,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ],
            if (snapshot.unavailable &&
                snapshot.meters.isEmpty &&
                snapshot.accounts.isEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              Text(
                snapshot.unavailableReason ?? 'Usage temporarily unavailable',
                key: const ValueKey('quota-unavailable-reason'),
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  color: tokens.muted,
                ),
              ),
            ],
            if (snapshot.meters.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              for (var i = 0; i < snapshot.meters.length; i++) ...[
                if (i > 0) const SizedBox(height: WingSpacing.sm),
                QuotaNotchBar(
                  meter: snapshot.meters[i],
                  now: now,
                  showPaceNotch: options.showPaceNotch,
                ),
              ],
            ],
            if (snapshot.modelShares.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              _ModelSharesSection(
                shares: snapshot.modelShares,
                precision: snapshot.precision,
              ),
            ],
            if (snapshot.accounts.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              for (var i = 0; i < snapshot.accounts.length; i++) ...[
                if (i > 0) const SizedBox(height: WingSpacing.xs),
                _PooledAccountBox(
                  account: snapshot.accounts[i],
                  now: now,
                  showPaceNotch: options.showPaceNotch,
                ),
              ],
            ],
            if (snapshot.creditsPay case final creditsPay?) ...[
              const SizedBox(height: WingSpacing.xs),
              Text(
                creditsPay
                    ? 'After allowance: Uses credits'
                    : 'After allowance: Stops at the limit',
                style: tokens.typography.label.copyWith(
                  color: tokens.muted,
                  letterSpacing: 0,
                ),
              ),
            ],
            if ((historySeries != null && historySeries!.points.isNotEmpty) ||
                (showEmptyHistory && _tracksHistory)) ...[
              const SizedBox(height: WingSpacing.sm),
              QuotaHistoryChart(
                series: historySeries,
                providerSlug: snapshot.providerSlug,
                fallbackLabel: _emptyHistoryLabel(),
                fallbackLinearWindow: _fallbackLinearWindow(),
                precision: snapshot.precision,
                now: now,
                showPaceReference: options.showPaceNotch,
                accentColor: _severityColor(
                  tokens,
                  snapshot.overallSeverity(
                    now,
                    lowCreditFloorUsd: lowFloor,
                  ),
                ),
              ),
            ],
            if (trailingSlot case final slot?) ...[
              const Divider(height: WingSpacing.lg),
              slot,
            ],
          ],
        ),
      ),
    );
  }
}

class _ModelSharesSection extends StatelessWidget {
  const _ModelSharesSection({required this.shares, required this.precision});

  final List<QuotaModelShare> shares;
  final int precision;

  static List<Color> _palette(WingTokens tokens, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return [
      tokens.accent,
      dark ? const Color(0xFF8B7CF6) : const Color(0xFF6352D9),
      tokens.warning,
      tokens.success,
      dark ? const Color(0xFFF08C5A) : const Color(0xFFC85D28),
      tokens.muted,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final colors = _palette(tokens, Theme.of(context).brightness);
    final effectivePrecision = precision == 0 ? 0 : 1;
    final semanticsSummary = shares
        .map(
          (s) =>
              '${s.displayName} ${s.formattedPercent(precision: effectivePrecision)}',
        )
        .join(', ');

    return Semantics(
      label: 'Usage by model: $semanticsSummary',
      child: Container(
        key: const ValueKey('quota-model-shares'),
        padding: const EdgeInsets.only(top: WingSpacing.sm),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tokens.border)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Usage by model',
              style: tokens.typography.label.copyWith(
                fontSize: 11,
                letterSpacing: 0,
                color: tokens.muted,
              ),
            ),
            const SizedBox(height: WingSpacing.xs),
            ClipRRect(
              key: const ValueKey('quota-model-shares-bar'),
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 5,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < shares.length; i++) ...[
                      if (i > 0)
                        SizedBox(
                          width: 1.5,
                          child: ColoredBox(color: tokens.surface),
                        ),
                      Expanded(
                        flex: (shares[i].percent * 10).round().clamp(1, 10000),
                        child: ColoredBox(color: colors[i % colors.length]),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: WingSpacing.xs),
            for (var i = 0; i < shares.length; i++) ...[
              if (i > 0) const SizedBox(height: 3),
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: colors[i % colors.length],
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: WingSpacing.xs),
                  Expanded(
                    child: Text(
                      shares[i].displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.typography.body.copyWith(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: WingSpacing.sm),
                  Text(
                    shares[i].formattedPercent(precision: effectivePrecision),
                    style: tokens.typography.label.copyWith(
                      fontSize: 12,
                      color: tokens.onSurface,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PooledAccountBox extends StatelessWidget {
  const _PooledAccountBox({
    required this.account,
    required this.now,
    required this.showPaceNotch,
  });

  final PooledQuotaAccount account;
  final DateTime now;
  final bool showPaceNotch;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final (statusLabel, statusColor) = switch (account.state) {
      AccountUsageState.ready => ('Ready', tokens.success),
      AccountUsageState.limited => ('Limited', tokens.danger),
      AccountUsageState.unknown => ('Unknown', tokens.muted),
      AccountUsageState.unavailable => ('Unavailable', tokens.warning),
    };
    return Container(
      padding: const EdgeInsets.all(WingSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: WingSpacing.sm,
            runSpacing: WingSpacing.xs,
            children: [
              Text(
                account.displayName,
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              _QuotaBadge(label: statusLabel, color: statusColor),
            ],
          ),
          if (account.meters.isNotEmpty) ...[
            const SizedBox(height: WingSpacing.xs),
            for (var i = 0; i < account.meters.length; i++) ...[
              if (i > 0) const SizedBox(height: WingSpacing.xs),
              QuotaNotchBar(
                meter: account.meters[i],
                now: now,
                showPaceNotch: showPaceNotch,
              ),
            ],
          ] else if (account.state == AccountUsageState.limited &&
              account.resetsAt != null) ...[
            const SizedBox(height: 2),
            Text(
              'Resets in ${formatShortQuotaDuration(account.resetsAt!.difference(now))}',
              style: tokens.typography.label.copyWith(
                color: tokens.muted,
                letterSpacing: 0,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact 1-line tappable composer cue for the active chat's route.
///
/// Strictly separate from the 32dp Context Ring. Respects [QuotaDisplayOptions]
/// and never renders when [options.composerCue] is [ComposerQuotaCueMode.off].
class ComposerQuotaPill extends StatelessWidget {
  const ComposerQuotaPill({
    super.key,
    required this.snapshot,
    required this.now,
    required this.onTap,
    this.options = QuotaDisplayOptions.defaults,
  });

  final ProviderQuotaSnapshot snapshot;
  final DateTime now;
  final VoidCallback onTap;
  final QuotaDisplayOptions options;

  static bool shouldShow({
    required ProviderQuotaSnapshot? snapshot,
    required DateTime now,
    required QuotaDisplayOptions options,
  }) {
    if (snapshot == null || !snapshot.hasAnyData) return false;
    return switch (options.composerCue) {
      ComposerQuotaCueMode.off => false,
      ComposerQuotaCueMode.always => true,
      ComposerQuotaCueMode.nearOrFastPace => snapshot.shouldAlertComposer(
        now,
        lowCreditFloorUsd: options.lowCreditFloorUsd.toDouble(),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final severity = snapshot.overallSeverity(
      now,
      lowCreditFloorUsd: options.lowCreditFloorUsd.toDouble(),
    );
    final tight = snapshot.tightestMeter(now);
    final pace = tight != null && tight.isActiveAt(now) && options.showPaceNotch
        ? tight.paceAt(now)
        : null;
    final bg = switch (severity) {
      QuotaSeverity.danger => tokens.dangerSurface,
      QuotaSeverity.warning => tokens.warningSurface,
      QuotaSeverity.normal => tokens.surface,
    };
    final borderColor = switch (severity) {
      QuotaSeverity.danger => tokens.danger.withValues(alpha: 0.45),
      QuotaSeverity.warning => tokens.warning.withValues(alpha: 0.45),
      QuotaSeverity.normal => tokens.border,
    };
    final accentColor = _severityColor(tokens, severity);

    final String primaryText;
    final String trailingText;
    final double? barFraction;
    final double? elapsedFraction;

    if (snapshot.remainingCreditsUsd case final balance?) {
      final runway = snapshot.estimatedRunwayDays;
      primaryText = '${snapshot.providerName} · \$${balance.toStringAsFixed(2)} left';
      trailingText = runway != null
          ? '~${runway < 3 ? runway.toStringAsFixed(1) : runway.round()}d'
          : 'Credits';
      barFraction = tight?.usedFraction;
      elapsedFraction = pace?.elapsedFraction;
    } else if (tight != null) {
      final active = tight.isActiveAt(now);
      primaryText =
          '${tight.shortLabel} · ${active ? tight.valueLabel : 'Ready'}';
      final reset = tight.resetCountdownLabel(now);
      trailingText = [
        if (pace?.isAheadOfPace == true)
          pace?.compactPaceLabel != null
              ? 'Ahead · ${pace!.compactPaceLabel!}'
              : 'Ahead of pace',
        if (reset != null) reset.replaceFirst('Resets in ', ''),
      ].join(' · ');
      barFraction = active ? tight.usedFraction : 0.0;
      elapsedFraction = pace?.elapsedFraction;
    } else if (snapshot.todaySpendUsd case final today?) {
      primaryText = 'API spend · \$${today.toStringAsFixed(2)} today';
      trailingText = snapshot.dailyTargetUsd != null &&
              snapshot.dailyTargetUsd! > 0
          ? 'Target \$${snapshot.dailyTargetUsd!.round()}'
          : 'Estimated';
      barFraction =
          snapshot.dailyTargetUsd != null && snapshot.dailyTargetUsd! > 0
          ? (today / snapshot.dailyTargetUsd!).clamp(0.0, 1.0)
          : null;
      elapsedFraction = options.showPaceNotch
          ? ((now.hour * 60 + now.minute) / 1440.0).clamp(0.05, 0.98)
          : null;
    } else {
      primaryText = snapshot.providerName;
      trailingText = snapshot.compactSummary(now);
      barFraction = null;
      elapsedFraction = null;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Semantics(
        button: true,
        label: 'Account quota: $primaryText ${trailingText.isEmpty ? '' : trailingText}. Tap to view details.',
        child: Tooltip(
          message: 'View provider usage & quotas',
          child: Material(
            color: bg,
            shape: RoundedRectangleBorder(
              borderRadius: WingRadius.control,
              side: BorderSide(color: borderColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: StudioButtonPress(
              child: InkWell(
                key: const ValueKey('composer-quota-pill'),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              primaryText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tokens.typography.label.copyWith(
                                fontSize: 11,
                                color: severity == QuotaSeverity.normal
                                    ? tokens.onSurface
                                    : accentColor,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0,
                                fontFeatures: const [
                                  ui.FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          if (trailingText.isNotEmpty) ...[
                            const SizedBox(width: WingSpacing.sm),
                            Flexible(
                              child: Text(
                                trailingText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tokens.typography.label.copyWith(
                                  fontSize: 11,
                                  color: tokens.muted,
                                  letterSpacing: 0,
                                  fontFeatures: const [
                                    ui.FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right,
                            size: 13,
                            color: tokens.muted,
                          ),
                        ],
                      ),
                      if (barFraction != null) ...[
                        const SizedBox(height: 1),
                        QuotaBarTrack(
                          usedFraction: barFraction,
                          fillColor: accentColor,
                          elapsedFraction: elapsedFraction,
                          barHeight: 3,
                          trackHeight: 7,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared Providers quota & credit panel rendered inside Usage (`Providers`)
/// and pushed chat usage views.
class LiveQuotasPanel extends StatelessWidget {
  const LiveQuotasPanel({
    super.key,
    required this.state,
    required this.now,
    required this.onRefresh,
    this.options = QuotaDisplayOptions.defaults,
    this.extraSnapshots = const [],
    this.activeProviderSlug,
    this.activeChatTrailingSlot,
    this.standaloneActiveChatCard,
    this.padding = const EdgeInsets.fromLTRB(16, 0, 16, 24),
  });

  final ProfileQuotaState state;
  final DateTime now;
  final Future<bool> Function() onRefresh;
  final QuotaDisplayOptions options;
  final List<ProviderQuotaSnapshot> extraSnapshots;
  final String? activeProviderSlug;
  final Widget? activeChatTrailingSlot;
  final Widget? standaloneActiveChatCard;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final combined = <ProviderQuotaSnapshot>[
      ...state.snapshots,
      ...extraSnapshots,
    ];

    // Float the active chat's provider to the top when opened from a chat.
    ProviderQuotaSnapshot? activeMatch;
    if (activeProviderSlug != null) {
      final index = combined.indexWhere(
        (s) => ProviderQuotaSnapshot.matchesProviderSlug(
          s.providerSlug,
          activeProviderSlug!,
        ),
      );
      if (index >= 0) {
        activeMatch = combined.removeAt(index);
        combined.insert(0, activeMatch);
      }
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: padding,
      children: [
        if (state.checkedAt case final checkedAt?)
          Padding(
            padding: const EdgeInsets.only(bottom: WingSpacing.sm),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: WingSpacing.sm,
              children: [
                Text(
                  'Checked ${formatCheckedTime(context, checkedAt)}',
                  style: tokens.typography.label.copyWith(
                    color: tokens.muted,
                    letterSpacing: 0,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
                if (options.showPaceNotch)
                  Text(
                    'Vertical tick = elapsed window time',
                    style: tokens.typography.label.copyWith(
                      color: tokens.muted,
                      letterSpacing: 0,
                    ),
                  ),
              ],
            ),
          ),
        if (state.error case final error?) ...[
          StudioRetryNotice(
            message: error,
            onRetry: state.loading ? null : () => onRefresh(),
          ),
          const SizedBox(height: WingSpacing.md),
        ],
        if (activeMatch == null && standaloneActiveChatCard != null) ...[
          standaloneActiveChatCard!,
          const SizedBox(height: WingSpacing.md),
        ],
        if (state.loading && !state.loadedOnce && combined.isEmpty)
          _StableLoadingPlaceholder()
        else if (combined.isEmpty && state.error == null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(WingSpacing.lg),
              child: Text(
                'No provider quotas or prepaid credits were reported for this scope.',
                style: tokens.typography.body.copyWith(color: tokens.muted),
              ),
            ),
          )
        else
          for (var i = 0; i < combined.length; i++) ...[
            if (i > 0) const SizedBox(height: WingSpacing.md),
            ProviderQuotaCard(
              key: ValueKey(
                'quota-card-${combined[i].profileName ?? 'scope'}-${combined[i].providerSlug}',
              ),
              snapshot: combined[i],
              now: now,
              options: options,
              historySeries: state.historyFor(combined[i]),
              showEmptyHistory: state.historyAvailable,
              highlightAsCurrentChat:
                  activeMatch != null && identical(combined[i], activeMatch),
              trailingSlot:
                  activeMatch != null && identical(combined[i], activeMatch)
                  ? activeChatTrailingSlot
                  : null,
            ),
          ],
      ],
    );
  }
}

class _StableLoadingPlaceholder extends StatelessWidget {
  @override
  Widget build(BuildContext context) => const Card(
    child: Padding(
      padding: EdgeInsets.all(WingSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StudioSkeletonBar(height: 16, width: 140, radius: 6),
          ),
          SizedBox(height: WingSpacing.md),
          StudioSkeletonBar(height: 4, radius: 999),
          SizedBox(height: WingSpacing.md),
          StudioSkeletonBar(height: 4, radius: 999),
        ],
      ),
    ),
  );
}

/// Compact 7-day provider quota or credit drawdown chart backed by optional
/// `wing-hermes-plugin` history (`GET /api/plugins/wing/quota-history/v1`).
///
/// Renders cleanly across 0 samples (`Collecting` empty frame), 1 sample
/// (single observed point on the 7-day grid), and 2+ samples (full curve).
class QuotaHistoryChart extends StatelessWidget {
  const QuotaHistoryChart({
    super.key,
    this.series,
    String? providerSlug,
    this.fallbackLabel = 'Quota',
    this.fallbackLinearWindow,
    this.precision = 0,
    required this.now,
    required this.accentColor,
    this.days = 7,
    this.showPaceReference = true,
  }) : providerSlug = providerSlug ?? '';

  final QuotaHistorySeries? series;
  final String providerSlug;
  final String fallbackLabel;
  final ({DateTime start, DateTime end})? fallbackLinearWindow;
  final int precision;
  final DateTime now;
  final Color accentColor;
  final int days;
  final bool showPaceReference;

  String _formatPercent(double fraction) {
    final pct = (fraction * 100.0).clamp(0.0, 100.0);
    return precision == 1 ? '${pct.toStringAsFixed(1)}%' : '${pct.round()}%';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final activeSeries = series;
    final points = activeSeries?.points ?? const <QuotaHistoryPoint>[];
    final effectiveSlug = providerSlug.isNotEmpty
        ? providerSlug
        : (activeSeries?.providerSlug ?? '');
    final displayLabel = activeSeries?.displayLabel ?? fallbackLabel;
    final isCreditsSeries = activeSeries?.isCreditsSeries ?? false;
    final activeWindow =
        activeSeries?.activeLinearWindow(now) ??
        (isCreditsSeries ? null : fallbackLinearWindow);

    final String summaryText;
    final String semanticsText;
    final bool summaryMuted;
    if (points.isEmpty) {
      summaryText = 'Collecting';
      summaryMuted = true;
      semanticsText =
          '$days-day trend for $displayLabel: collecting samples.';
    } else if (points.length == 1) {
      summaryText = '1 sample';
      summaryMuted = true;
      semanticsText =
          '$days-day trend for $displayLabel: 1 sample collected.';
    } else {
      summaryMuted = false;
      final first = points.first;
      final last = points.last;
      final resets = activeSeries!.resetBoundaryIndices;
      final peak = activeSeries.peakBeforeLastReset;
      final avgBurn = activeSeries.averageDailyCreditBurnUsd;
      if (isCreditsSeries) {
        final startBal = first.creditsRemainingUsd;
        final endBal = last.creditsRemainingUsd;
        if (avgBurn != null) {
          summaryText = '~\$${avgBurn.toStringAsFixed(2)}/day avg';
        } else if (startBal != null && endBal != null) {
          summaryText =
              '\$${startBal.toStringAsFixed(2)} → \$${endBal.toStringAsFixed(2)}';
        } else {
          summaryText = '${points.length} samples';
        }
        semanticsText =
            '$days-day credit balance trend for $displayLabel: $summaryText.';
      } else {
        if (peak != null) {
          summaryText = 'Prev peak ${_formatPercent(peak)}';
        } else if (first.usedFraction != null && last.usedFraction != null) {
          summaryText =
              '${_formatPercent(first.usedFraction!)} → ${_formatPercent(last.usedFraction!)}';
        } else {
          summaryText = '${points.length} samples';
        }
        final resetNote = resets.isEmpty
            ? ''
            : ', ${resets.length} ${resets.length == 1 ? 'reset' : 'resets'}';
        semanticsText =
            '$days-day trend for $displayLabel: $summaryText$resetNote.';
      }
    }

    return Semantics(
      label: semanticsText,
      child: Container(
        key: ValueKey('quota-history-chart-$effectiveSlug'),
        padding: const EdgeInsets.fromLTRB(
          WingSpacing.sm,
          WingSpacing.xs,
          WingSpacing.sm,
          WingSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: WingRadius.control,
          border: Border.all(color: tokens.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: WingSpacing.sm,
              runSpacing: 2,
              children: [
                Text(
                  '${days}d trend · $displayLabel',
                  style: tokens.typography.label.copyWith(
                    fontSize: 11,
                    letterSpacing: 0,
                    color: tokens.muted,
                  ),
                ),
                Text(
                  summaryText,
                  style: tokens.typography.label.copyWith(
                    fontSize: 11,
                    letterSpacing: 0,
                    color: summaryMuted ? tokens.muted : tokens.onSurface,
                    fontWeight: summaryMuted ? FontWeight.w500 : FontWeight.w600,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 58,
              child: CustomPaint(
                painter: _QuotaHistoryPainter(
                  series: activeSeries,
                  activeWindow: activeWindow,
                  now: now,
                  days: days,
                  accentColor: accentColor,
                  gridColor: tokens.border,
                  paceColor: tokens.onSurface.withValues(alpha: 0.45),
                  resetColor: tokens.muted.withValues(alpha: 0.55),
                  showPaceReference: showPaceReference,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: WingSpacing.sm,
              children: [
                Text(
                  '${days}d ago',
                  style: tokens.typography.label.copyWith(
                    fontSize: 10,
                    letterSpacing: 0,
                    color: tokens.muted,
                  ),
                ),
                if (!isCreditsSeries &&
                    showPaceReference &&
                    activeWindow != null)
                  Text(
                    'Dashed = linear pace',
                    style: tokens.typography.label.copyWith(
                      fontSize: 10,
                      letterSpacing: 0,
                      color: tokens.muted,
                    ),
                  ),
                Text(
                  'Now',
                  style: tokens.typography.label.copyWith(
                    fontSize: 10,
                    letterSpacing: 0,
                    color: tokens.muted,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QuotaHistoryPainter extends CustomPainter {
  _QuotaHistoryPainter({
    required this.series,
    required this.activeWindow,
    required this.now,
    required this.days,
    required this.accentColor,
    required this.gridColor,
    required this.paceColor,
    required this.resetColor,
    required this.showPaceReference,
  });

  final QuotaHistorySeries? series;
  final ({DateTime start, DateTime end})? activeWindow;
  final DateTime now;
  final int days;
  final Color accentColor;
  final Color gridColor;
  final Color paceColor;
  final Color resetColor;
  final bool showPaceReference;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 4 || size.height <= 4) {
      return;
    }

    const topPad = 4.0;
    const bottomPad = 4.0;
    final plotHeight = size.height - topPad - bottomPad;
    final points = series?.points ?? const <QuotaHistoryPoint>[];
    final latestPointMs = points.isEmpty
        ? now.toUtc().millisecondsSinceEpoch
        : points.last.timestamp.toUtc().millisecondsSinceEpoch;
    final endMs = math.max(now.toUtc().millisecondsSinceEpoch, latestPointMs);
    final startMs = endMs - Duration(days: days).inMilliseconds;
    final spanMs = math.max(1, endMs - startMs);

    double xFor(DateTime ts) {
      final raw = (ts.toUtc().millisecondsSinceEpoch - startMs) / spanMs;
      return raw.clamp(0.0, 1.0) * size.width;
    }

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, topPad),
      Offset(size.width, topPad),
      gridPaint,
    );
    canvas.drawLine(
      Offset(0, topPad + plotHeight * 0.5),
      Offset(size.width, topPad + plotHeight * 0.5),
      gridPaint,
    );
    canvas.drawLine(
      Offset(0, topPad + plotHeight),
      Offset(size.width, topPad + plotHeight),
      gridPaint,
    );

    final activeSeries = series;
    if (activeSeries != null && activeSeries.isCreditsSeries) {
      final values = [
        for (final p in points)
          if (p.creditsRemainingUsd != null) p.creditsRemainingUsd!,
      ];
      if (values.isEmpty) return;
      if (values.length == 1) {
        final pt = points.firstWhere((p) => p.creditsRemainingUsd != null);
        _drawCurve(
          canvas,
          size,
          [Offset(xFor(pt.timestamp), topPad + plotHeight * 0.5)],
          topPad + plotHeight,
        );
        return;
      }
      final minVal = values.reduce(math.min);
      final maxVal = values.reduce(math.max);
      final low = math.max(0.0, minVal * 0.85);
      final high = maxVal <= low ? low + 1.0 : maxVal * 1.08;
      double yForUsd(double usd) {
        final norm = ((usd - low) / (high - low)).clamp(0.0, 1.0);
        return topPad + plotHeight * (1.0 - norm);
      }

      final offsets = <Offset>[
        for (final p in points)
          if (p.creditsRemainingUsd != null)
            Offset(xFor(p.timestamp), yForUsd(p.creditsRemainingUsd!)),
      ];
      _drawCurve(canvas, size, offsets, topPad + plotHeight);
      return;
    }

    double yForFraction(double frac) =>
        topPad + plotHeight * (1.0 - frac.clamp(0.0, 1.0));

    // Vertical dashed reset markers.
    final resetIndices = activeSeries?.resetBoundaryIndices ?? const <int>[];
    final resetPaint = Paint()
      ..color = resetColor
      ..strokeWidth = 1;
    for (final idx in resetIndices) {
      final x = xFor(points[idx].timestamp);
      _drawDashedLine(
        canvas,
        Offset(x, topPad),
        Offset(x, topPad + plotHeight),
        resetPaint,
        dash: 3,
        gap: 3,
      );
    }

    // Dashed linear-pace diagonal across the active rolling window (0% -> 100%).
    if (showPaceReference && activeWindow != null) {
      final wStartMs = activeWindow!.start.toUtc().millisecondsSinceEpoch;
      final wEndMs = activeWindow!.end.toUtc().millisecondsSinceEpoch;
      final wSpan = math.max(1, wEndMs - wStartMs);
      final clippedStartMs = math.max(startMs, wStartMs);
      final clippedEndMs = math.min(endMs, wEndMs);
      if (clippedEndMs > clippedStartMs) {
        final startFrac = ((clippedStartMs - wStartMs) / wSpan).clamp(0.0, 1.0);
        final endFrac = ((clippedEndMs - wStartMs) / wSpan).clamp(0.0, 1.0);
        final p0 = Offset(
          ((clippedStartMs - startMs) / spanMs).clamp(0.0, 1.0) * size.width,
          yForFraction(startFrac),
        );
        final p1 = Offset(
          ((clippedEndMs - startMs) / spanMs).clamp(0.0, 1.0) * size.width,
          yForFraction(endFrac),
        );
        final pacePaint = Paint()
          ..color = paceColor
          ..strokeWidth = 1.25;
        _drawDashedLine(canvas, p0, p1, pacePaint, dash: 4, gap: 3);
      }
    }

    if (points.isEmpty) return;

    // Split segments at reset boundaries so the curve visually resets cleanly.
    final resetSet = resetIndices.toSet();
    final segments = <List<Offset>>[];
    var current = <Offset>[];
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      if (p.usedFraction == null) continue;
      if (resetSet.contains(i) && current.isNotEmpty) {
        segments.add(current);
        current = <Offset>[];
      }
      current.add(Offset(xFor(p.timestamp), yForFraction(p.usedFraction!)));
    }
    if (current.isNotEmpty) {
      segments.add(current);
    }

    for (final segment in segments) {
      _drawCurve(canvas, size, segment, topPad + plotHeight);
    }
  }

  void _drawCurve(
    Canvas canvas,
    Size size,
    List<Offset> offsets,
    double baselineY,
  ) {
    if (offsets.isEmpty) return;
    if (offsets.length == 1) {
      canvas.drawCircle(offsets.first, 2.5, Paint()..color = accentColor);
      return;
    }

    final fillPath = Path()..moveTo(offsets.first.dx, baselineY);
    for (final pt in offsets) {
      fillPath.lineTo(pt.dx, pt.dy);
    }
    fillPath
      ..lineTo(offsets.last.dx, baselineY)
      ..close();
    canvas.drawPath(
      fillPath,
      Paint()
        ..color = accentColor.withValues(alpha: 0.14)
        ..style = PaintingStyle.fill,
    );

    final linePath = Path()..moveTo(offsets.first.dx, offsets.first.dy);
    for (var i = 1; i < offsets.length; i++) {
      linePath.lineTo(offsets[i].dx, offsets[i].dy);
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..color = accentColor
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    canvas.drawCircle(offsets.last, 2.75, Paint()..color = accentColor);
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    required double dash,
    required double gap,
  }) {
    final total = (end - start).distance;
    if (total <= 0) return;
    final dir = (end - start) / total;
    var dist = 0.0;
    while (dist < total) {
      final segEnd = math.min(total, dist + dash);
      canvas.drawLine(start + dir * dist, start + dir * segEnd, paint);
      dist += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _QuotaHistoryPainter oldDelegate) =>
      oldDelegate.series != series ||
      oldDelegate.activeWindow != activeWindow ||
      oldDelegate.now != now ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.showPaceReference != showPaceReference;
}
