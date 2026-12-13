import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../models/app_preferences.dart';
import '../../models/subscription_quota.dart';
import '../../models/usage_analytics.dart';
import '../../models/usage_cost.dart';
import '../../services/profile_quota_session.dart';
import '../../services/usage_analytics_session.dart';
import '../../theme/wing_theme.dart';
import '../../theme/wing_window_class.dart';
import '../../widgets/adaptive_inspector_pane.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/studio_action_label.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/subscription_quota_view.dart';
import 'usage_charts.dart';

/// Top-level Analytics view tab when live quotas are available.
enum UsageDashboardTab { history, live }

/// Profile scope option presented in the wide DeX Analytics scope rail.
@immutable
class UsageProfileScopeOption {
  const UsageProfileScopeOption({required this.name, required this.label});

  final String name;
  final String label;
}

class UsageDashboard extends StatefulWidget {
  final UsageAnalyticsSession Function() createSession;
  final ProfileQuotaSession Function()? createQuotaSession;
  final UsageDashboardTab initialTab;
  final QuotaDisplayOptions quotaOptions;
  final DateTime Function()? clock;
  final List<UsageProfileScopeOption> availableProfiles;
  final String? selectedProfileName;
  final ValueChanged<String?>? onSelectProfile;
  final String? scopeLabel;

  const UsageDashboard({
    super.key,
    required this.createSession,
    this.createQuotaSession,
    this.initialTab = UsageDashboardTab.history,
    this.quotaOptions = QuotaDisplayOptions.defaults,
    this.clock,
    this.availableProfiles = const [],
    this.selectedProfileName,
    this.onSelectProfile,
    this.scopeLabel,
  });
  @override
  State<UsageDashboard> createState() => _UsageDashboardState();
}

class _UsageDashboardState extends State<UsageDashboard> {
  late final UsageAnalyticsSession _session;
  ProfileQuotaSession? _quotaSession;
  late UsageDashboardTab _tab;
  final _modelColors = <String, int>{};
  String? _selected;
  bool _breakdownModels = true;
  bool _breakdownCost = false;
  bool _trendModels = false;
  bool _trendCost = false;
  bool _refreshing = false;
  bool _opening = true;
  bool _inspectorOpen = true;
  Object? _periodWait;
  int get _days => _session.state.days;
  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _tab = widget.createQuotaSession == null
        ? UsageDashboardTab.history
        : widget.initialTab;
    _session = widget.createSession();
    _quotaSession = widget.createQuotaSession?.call();
    final cached = _session.state;
    _opening =
        cached.data?.models == null &&
        cached.data?.daily == null &&
        cached.year == null;
    _session.addListener(_changed);
    _quotaSession?.addListener(_changed);
    _loadInitial();
    if (_tab == UsageDashboardTab.live) {
      unawaited(_quotaSession?.load());
    }
  }

  Future<void> _loadInitial() async {
    try {
      await _session.load();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _selectTab(UsageDashboardTab next) {
    if (_tab == next) return;
    setState(() => _tab = next);
    if (next == UsageDashboardTab.live) {
      unawaited(_quotaSession?.load());
    }
  }

  @override
  void dispose() {
    _session.removeListener(_changed);
    _session.dispose();
    _quotaSession?.removeListener(_changed);
    _quotaSession?.dispose();
    super.dispose();
  }

  Future<void> _period(int days) async {
    final wait = Object();
    setState(() {
      _periodWait = wait;
      _selected = null;
      Tooltip.dismissAllToolTips();
    });
    try {
      await _session.selectPeriod(days);
    } finally {
      if (mounted && identical(_periodWait, wait)) {
        setState(() => _periodWait = null);
      }
    }
  }

  Future<void> _refreshUsage() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await Future.wait([
        _session.refresh(),
        if (_tab == UsageDashboardTab.live && _quotaSession != null)
          _quotaSession!.refresh(),
      ]);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<bool> _refreshQuotasOnly() async {
    final quota = _quotaSession;
    if (quota == null) return false;
    return quota.refresh();
  }

  /// Derives Pattern 4 (postpaid pay-as-you-go API spend) from already-loaded
  /// historical analytics data without adding extra backend requests.
  List<ProviderQuotaSnapshot> _postpaidSnapshots(
    UsageAnalyticsState observation,
  ) {
    final targetUsd = widget.quotaOptions.postpaidDailyTargetUsd;
    final models = observation.data?.models;
    if (targetUsd <= 0 || models == null || models.rows.isEmpty) {
      return const [];
    }
    final covered = _quotaSession?.state.nonPostpaidProviderSlugs ?? const {};
    var periodSpend = 0.0;
    var hasPostpaid = false;
    for (final row in models.rows) {
      if (row.isApiEquivalent) continue;
      final provider = row.provider;
      if (ProviderQuotaSnapshot.isKnownNonPostpaidProvider(provider)) continue;
      if (provider != null &&
          covered.any(
            (slug) => ProviderQuotaSnapshot.matchesProviderSlug(slug, provider),
          )) {
        continue;
      }
      final amount = row.amount;
      if (amount == null || amount <= 0) continue;
      periodSpend += amount;
      hasPostpaid = true;
    }
    if (!hasPostpaid || periodSpend <= 0) return const [];

    final now = _now();
    final estimatedToday = _days == 1 ? periodSpend : (periodSpend / _days);
    final dayReset = DateTime(now.year, now.month, now.day + 1);
    final usedFrac = (estimatedToday / targetUsd).clamp(0.0, 1.0);
    return [
      ProviderQuotaSnapshot(
        providerSlug: 'postpaid-api',
        providerName: 'Pay-as-you-go API spend',
        pattern: SubscriptionQuotaPattern.postpaidSpend,
        planName: 'Estimated spend',
        todaySpendUsd: estimatedToday,
        weekSpendUsd: _days == 7 ? periodSpend : null,
        dailyTargetUsd: targetUsd.toDouble(),
        meters: [
          QuotaMeterObservation(
            id: 'postpaid-daily-target',
            label: 'Local daily target (\$$targetUsd/day)',
            usedFraction: usedFrac,
            resetsAt: dayReset,
            windowDuration: const Duration(hours: 24),
          ),
        ],
      ),
    ];
  }

  void _toggleInspector() => setState(() => _inspectorOpen = !_inspectorOpen);

  String _resolvedScopeLabel() {
    if (widget.scopeLabel != null && widget.scopeLabel!.trim().isNotEmpty) {
      return widget.scopeLabel!;
    }
    final selectedName = widget.selectedProfileName;
    if (selectedName == null) {
      return widget.availableProfiles.length > 1 ? 'All profiles' : 'Usage';
    }
    for (final profile in widget.availableProfiles) {
      if (profile.name == selectedName) return profile.label;
    }
    return selectedName;
  }

  Color _colorForModel(BuildContext context, String modelId) {
    final colors = usageColors(context);
    return colors[_modelColors.putIfAbsent(
          modelId,
          () => _modelColors.length,
        ) %
        colors.length];
  }

  List<UsageDay> _peakDays(UsageDaily? daily, UsageDaily? year) {
    final source = (daily != null && daily.days.isNotEmpty)
        ? daily.days
        : (year?.days ?? const <UsageDay>[]);
    final candidates =
        source
            .where((d) => !d.isPlaceholder && (d.tokens.total ?? 0) > 0)
            .toList()
          ..sort((a, b) {
            final byTokens = (b.tokens.total ?? 0).compareTo(
              a.tokens.total ?? 0,
            );
            return byTokens != 0 ? byTokens : b.date.compareTo(a.date);
          });
    return candidates.take(5).toList();
  }

  String _number(num? value) => value == null
      ? 'Unavailable'
      : MaterialLocalizations.of(context).formatDecimal(value.toInt());
  String _value(double? value, bool cost) =>
      cost ? formatUsageUsd(value) : compactUsage(value);
  Widget _quiet(String text) =>
      Text(text, style: Theme.of(context).textTheme.bodySmall);

  @override
  Widget build(BuildContext context) => ReadRecovery(
    shouldRetry: () => _session.state.needsRecovery,
    retry: _session.recover,
    child: _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final observation = _session.state;
    final data = observation.data;
    final models = data?.models;
    final daily = data?.daily;
    final modelsError = data?.modelsError;
    final dailyError = data?.dailyError;
    final summary = models?.costs;
    final updatedAt = observation.updatedAt?.toLocal();
    final selected =
        observation.year?.days.where((d) => d.id == _selected).firstOrNull ??
        daily?.days.where((d) => d.id == _selected).firstOrNull;
    final showBreakdown = models != null || selected != null;
    final showTrend = daily != null || _trendModels || _trendCost;
    final costTitle = summary?.isMixed == true
        ? 'Estimated usage value'
        : summary?.hasSubscription == true
        ? 'API-equivalent cost'
        : 'Estimated cost';
    final windowLayout = WingWindowLayout.of(context);
    final quotaLoading =
        _tab == UsageDashboardTab.live && _quotaSession?.state.loading == true;
    return StudioPageLoading(
      active: _tab == UsageDashboardTab.live
          ? quotaLoading
          : (_opening || _refreshing || _periodWait != null),
      label: _tab == UsageDashboardTab.live
          ? 'Loading provider quotas'
          : (_opening || _periodWait != null || data == null
                ? 'Loading usage'
                : 'Refreshing usage'),
      child: windowLayout.supportsInspector
          ? AdaptiveInspectorShortcutScope(
              onToggle: _toggleInspector,
              child: _buildWideDesktopLayout(
                context: context,
                observation: observation,
                models: models,
                daily: daily,
                modelsError: modelsError,
                dailyError: dailyError,
                summary: summary,
                updatedAt: updatedAt,
                selected: selected,
                showBreakdown: showBreakdown,
                showTrend: showTrend,
                costTitle: costTitle,
              ),
            )
          : _buildCompactLayout(
              context: context,
              observation: observation,
              models: models,
              daily: daily,
              modelsError: modelsError,
              dailyError: dailyError,
              summary: summary,
              updatedAt: updatedAt,
              selected: selected,
              showBreakdown: showBreakdown,
              showTrend: showTrend,
              costTitle: costTitle,
            ),
    );
  }

  Widget _buildTabSwitcher(BuildContext context) {
    final tokens = WingTokens.of(context);
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.raised,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          for (final entry in const [
            (UsageDashboardTab.history, 'Hermes'),
            (UsageDashboardTab.live, 'Providers'),
          ])
            Expanded(
              child: StudioButtonPress(
                child: InkWell(
                  key: ValueKey('usage-tab-${entry.$1.name}'),
                  borderRadius: WingRadius.control,
                  onTap: () => _selectTab(entry.$1),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: WingSpacing.sm,
                      vertical: WingSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: _tab == entry.$1
                          ? colors.primaryContainer
                          : Colors.transparent,
                      borderRadius: WingRadius.control,
                    ),
                    child: Text(
                      entry.$2,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: _tab == entry.$1 ? tokens.accent : tokens.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLiveQuotasBody(
    BuildContext context,
    UsageAnalyticsState observation, {
    required bool showSwitcher,
  }) {
    final quota = _quotaSession!;
    final qState = quota.state;
    final postpaid = _postpaidSnapshots(observation);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showSwitcher)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(child: _buildTabSwitcher(context)),
                const SizedBox(width: WingSpacing.xs),
                StudioCheckAction(
                  key: const ValueKey('usage-live-refresh'),
                  busy: qState.loading,
                  onCheck: _refreshQuotasOnly,
                  builder:
                      (
                        context, {
                        required busy,
                        required confirmed,
                        required onPressed,
                      }) => StudioButtonPress(
                        child: IconButton(
                          tooltip: 'Refresh provider quotas',
                          onPressed: onPressed,
                          icon: StudioCheckIcon(
                            icon: Icons.refresh,
                            busy: busy,
                            confirmed: confirmed,
                            busySemanticsLabel: 'Refreshing provider quotas',
                          ),
                        ),
                      ),
                ),
              ],
            ),
          ),
        Expanded(
          child: LiveQuotasPanel(
            state: qState,
            now: _now(),
            onRefresh: _refreshQuotasOnly,
            options: widget.quotaOptions,
            extraSnapshots: postpaid,
          ),
        ),
      ],
    );
  }

  Widget _buildCompactLayout({
    required BuildContext context,
    required UsageAnalyticsState observation,
    required UsageModels? models,
    required UsageDaily? daily,
    required String? modelsError,
    required String? dailyError,
    required UsageCostSummary? summary,
    required DateTime? updatedAt,
    required UsageDay? selected,
    required bool showBreakdown,
    required bool showTrend,
    required String costTitle,
  }) {
    if (_quotaSession != null && _tab == UsageDashboardTab.live) {
      return _buildLiveQuotasBody(context, observation, showSwitcher: true);
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        if (_quotaSession != null) ...[
          _buildTabSwitcher(context),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final days in usagePeriods)
              _Choice(
                key: ValueKey('usage-period-$days'),
                label: '${days}D',
                selected: _days == days,
                neutral: true,
                onPressed: () => _period(days),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _buildStatRow(
          context: context,
          observation: observation,
          models: models,
          summary: summary,
          costTitle: costTitle,
          framed: false,
        ),
      const SizedBox(height: 24),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          Text(
            'Usage by day',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          _quiet('${_days}D selected'),
        ],
      ),
      const SizedBox(height: 8),
      _UsageCalendarSlot(
        daily: observation.year,
        pending: observation.yearLoading,
        error: observation.yearError,
        explicitRefresh: _refreshing,
        periodDates: daily?.reportedDates ?? const {},
        selected: _selected,
        onSelected: (day) =>
            setState(() => _selected = _selected == day.id ? null : day.id),
      ),
      if (observation.year != null && observation.yearError != null)
        Padding(
          key: const ValueKey('usage-retained-year-error'),
          padding: const EdgeInsets.only(top: 8),
          child: StudioError(observation.yearError!),
        ),
      const SizedBox(height: 20),
      _ChartHeader(
        section: 'Breakdown',
        models: _breakdownModels,
        cost: _breakdownCost,
        onGroup: () => setState(() => _breakdownModels = !_breakdownModels),
        onCost: (v) => setState(() => _breakdownCost = v),
      ),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          _quiet(
            selected == null
                ? 'Last $_days ${_days == 1 ? 'day' : 'days'} · all models'
                : MaterialLocalizations.of(
                    context,
                  ).formatFullDate(selected.date),
          ),
          if (selected != null)
            StudioButtonPress(
              child: TextButton(
                onPressed: () => setState(() => _selected = null),
                child: const Text('Selected period'),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      _UsageChartSlot(
        identity: 'breakdown',
        height: _breakdownHeight(context),
        pending: models == null && observation.periodLoading,
        child: modelsError != null && !showBreakdown
            ? _periodReadError(modelsError)
            : _breakdown(models, selected),
      ),
      if (modelsError != null && showBreakdown)
        Padding(
          key: const ValueKey('usage-retained-models-error'),
          padding: const EdgeInsets.only(top: 8),
          child: _periodReadError(
            modelsError,
            retainedAt: models == null ? null : observation.data?.loadedAt,
          ),
        ),
      const SizedBox(height: 24),
      _ChartHeader(
        section: 'Trend',
        models: _trendModels,
        cost: _trendCost,
        onGroup: () => setState(() => _trendModels = !_trendModels),
        onCost: (v) => setState(() => _trendCost = v),
      ),
      const SizedBox(height: 8),
      _UsageChartSlot(
        identity: 'trend',
        height: _trendHeight(context),
        pending: daily == null && observation.periodLoading,
        child: dailyError != null && !showTrend
            ? _periodReadError(dailyError)
            : _trend(daily),
      ),
      if (dailyError != null && showTrend)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _periodReadError(
            dailyError,
            retainedAt: daily == null ? null : observation.data?.loadedAt,
          ),
        ),
      const SizedBox(height: 20),
      _about(models),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: updatedAt == null
                ? const SizedBox.shrink()
                : _quiet(
                    'Updated ${MaterialLocalizations.of(context).formatShortDate(updatedAt)} · ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(updatedAt))}',
                  ),
          ),
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Refresh usage',
              onPressed: _opening || _refreshing ? null : _refreshUsage,
              icon: const Icon(Icons.refresh, size: 18),
            ),
          ),
        ],
      ),
    ],
    );
  }

  Widget _buildStatRow({
    required BuildContext context,
    required UsageAnalyticsState observation,
    required UsageModels? models,
    required UsageCostSummary? summary,
    required String costTitle,
    required bool framed,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final tokens = WingTokens.of(context);
      final data = observation.data;
      Widget wrapCard(Widget child) => framed
          ? Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: WingRadius.card,
                border: Border.all(color: tokens.border.withValues(alpha: 0.75)),
              ),
              child: child,
            )
          : child;
      final stats = [
        wrapCard(
          _Stat(
            key: const ValueKey('usage-token-total'),
            label: 'Tokens',
            pending: models == null && observation.periodLoading,
            value: models == null || models.rows.isEmpty
                ? models == null
                      ? 'Unavailable'
                      : '0'
                : compactUsage(models.tokens.total),
            detail:
                models?.tokens.total == null &&
                    models != null &&
                    models.rows.isNotEmpty
                ? 'Some counts unavailable'
                : 'Across models',
            exact: _number(models?.tokens.total),
          ),
        ),
        wrapCard(
          _Stat(
            key: const ValueKey('usage-cost-total'),
            label: costTitle,
            pending:
                models == null && observation.periodLoading ||
                data?.pricingLoading == true &&
                    models?.rows.any(
                          (row) =>
                              row.unavailable == UsageCostUnavailable.price,
                        ) ==
                        true,
            value: models?.rows.isEmpty == true
                ? 'USD 0.00'
                : formatUsageUsd(summary?.total),
            detail: summary?.isPartial == true
                ? 'Partial total'
                : summary?.hasSubscription == true
                ? 'Not a bill'
                : 'Hermes estimate',
          ),
        ),
      ];
      if (MediaQuery.textScalerOf(context).scale(16) > 24 ||
          constraints.maxWidth < 300) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [stats[0], const SizedBox(height: 12), stats[1]],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: stats[0]),
          const SizedBox(width: 16),
          Expanded(child: stats[1]),
        ],
      );
    },
  );

  Widget _buildWideDesktopLayout({
    required BuildContext context,
    required UsageAnalyticsState observation,
    required UsageModels? models,
    required UsageDaily? daily,
    required String? modelsError,
    required String? dailyError,
    required UsageCostSummary? summary,
    required DateTime? updatedAt,
    required UsageDay? selected,
    required bool showBreakdown,
    required bool showTrend,
    required String costTitle,
  }) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final locale = MaterialLocalizations.of(context);
    final peaks = _peakDays(daily, observation.year);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Pane 1: Scope & Controls rail (252dp)
        Semantics(
          container: true,
          label: 'Usage scope and controls',
          child: SizedBox(
            key: const ValueKey('usage-desktop-scope-pane'),
            width: 252,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.raised,
                border: Border(right: BorderSide(color: tokens.border)),
              ),
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  if (_quotaSession != null) ...[
                    AdaptiveInspectorSection(
                      title: 'View',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _DesktopRailOption(
                            key: const ValueKey('usage-tab-history'),
                            label: 'Hermes',
                            selected: _tab == UsageDashboardTab.history,
                            onTap: () => _selectTab(UsageDashboardTab.history),
                          ),
                          const SizedBox(height: 4),
                          _DesktopRailOption(
                            key: const ValueKey('usage-tab-live'),
                            label: 'Providers',
                            selected: _tab == UsageDashboardTab.live,
                            onTap: () => _selectTab(UsageDashboardTab.live),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],
                  AdaptiveInspectorSection(
                    title: 'Time period',
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final days in usagePeriods)
                          _DesktopRailChip(
                            key: ValueKey('usage-period-$days'),
                            label: '${days}D',
                            selected: _days == days,
                            onTap: () => _period(days),
                          ),
                      ],
                    ),
                  ),
                  if (widget.availableProfiles.length > 1 &&
                      widget.onSelectProfile != null) ...[
                    const SizedBox(height: 18),
                    AdaptiveInspectorSection(
                      title: 'Profile scope',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _DesktopRailOption(
                            key: const ValueKey('usage-profile-all'),
                            label: 'All profiles',
                            selected: widget.selectedProfileName == null,
                            onTap: () => widget.onSelectProfile!(null),
                          ),
                          for (final profile in widget.availableProfiles) ...[
                            const SizedBox(height: 4),
                            _DesktopRailOption(
                              key: ValueKey('usage-profile-${profile.name}'),
                              label: profile.label,
                              selected:
                                  widget.selectedProfileName == profile.name,
                              onTap: () =>
                                  widget.onSelectProfile!(profile.name),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ] else if (widget.scopeLabel != null &&
                      widget.scopeLabel!.trim().isNotEmpty) ...[
                    const SizedBox(height: 18),
                    AdaptiveInspectorSection(
                      title: 'Profile scope',
                      child: AdaptiveInspectorCard(
                        child: AdaptiveInspectorKeyValue(
                          label: 'Profile',
                          value: widget.scopeLabel!,
                          showDivider: false,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  AdaptiveInspectorSection(
                    title: 'Breakdown',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _DesktopRailChip(
                              key: const ValueKey('usage-rail-breakdown-models'),
                              label: 'Models',
                              selected: _breakdownModels,
                              onTap: () =>
                                  setState(() => _breakdownModels = true),
                            ),
                            _DesktopRailChip(
                              key: const ValueKey(
                                'usage-rail-breakdown-token-types',
                              ),
                              label: 'Token types',
                              selected: !_breakdownModels,
                              onTap: () =>
                                  setState(() => _breakdownModels = false),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _DesktopRailChip(
                              key: const ValueKey(
                                'usage-rail-breakdown-tokens',
                              ),
                              label: 'Tokens',
                              selected: !_breakdownCost,
                              onTap: () =>
                                  setState(() => _breakdownCost = false),
                            ),
                            _DesktopRailChip(
                              key: const ValueKey('usage-rail-breakdown-cost'),
                              label: 'Cost',
                              selected: _breakdownCost,
                              onTap: () =>
                                  setState(() => _breakdownCost = true),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  AdaptiveInspectorSection(
                    title: 'Peak days',
                    child: peaks.isEmpty
                        ? AdaptiveInspectorCard(
                            child: Text(
                              observation.periodLoading ||
                                      observation.yearLoading
                                  ? 'Loading daily totals…'
                                  : 'No recorded usage in this period.',
                              style: theme.textTheme.bodySmall,
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < peaks.length; i++) ...[
                                if (i > 0) const SizedBox(height: 4),
                                _DesktopRailOption(
                                  key: ValueKey('usage-peak-day-${peaks[i].id}'),
                                  label: locale.formatShortDate(peaks[i].date),
                                  trailing: compactUsage(peaks[i].tokens.total),
                                  selected: _selected == peaks[i].id,
                                  onTap: () => setState(
                                    () => _selected = _selected == peaks[i].id
                                        ? null
                                        : peaks[i].id,
                                  ),
                                ),
                              ],
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Pane 2: Main Analytics dashboard (flex: 1)
        Expanded(
          key: const ValueKey('usage-desktop-main-pane'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 44,
                padding: const EdgeInsets.only(left: 20, right: 8),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  border: Border(
                    bottom: BorderSide(
                      color: tokens.border.withValues(alpha: 0.65),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              '${_resolvedScopeLabel()} · ${_days}D',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: tokens.onSurface,
                              ),
                            ),
                          ),
                          if (selected != null) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                borderRadius: WingRadius.control,
                              ),
                              child: Text(
                                locale.formatShortDate(selected.date),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: tokens.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            StudioButtonPress(
                              child: IconButton(
                                key: const ValueKey('usage-header-clear-day'),
                                icon: const Icon(Icons.close, size: 16),
                                tooltip: 'Clear day filter',
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    setState(() => _selected = null),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (updatedAt != null &&
                        MediaQuery.textScalerOf(context).scale(14) <= 18)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _quiet(
                          'Updated ${locale.formatShortDate(updatedAt)} · ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(updatedAt))}',
                        ),
                      ),
                    StudioButtonPress(
                      child: IconButton(
                        tooltip: 'Refresh usage',
                        onPressed:
                            _opening || _refreshing ? null : _refreshUsage,
                        icon: const Icon(Icons.refresh, size: 18),
                      ),
                    ),
                    AdaptiveInspectorToggleButton(
                      open: _inspectorOpen,
                      onToggle: _toggleInspector,
                      tooltip: _inspectorOpen
                          ? 'Hide insights'
                          : 'Show insights',
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _quotaSession != null && _tab == UsageDashboardTab.live
                    ? _buildLiveQuotasBody(
                        context,
                        observation,
                        showSwitcher: false,
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                  children: [
                    _buildStatRow(
                      context: context,
                      observation: observation,
                      models: models,
                      summary: summary,
                      costTitle: costTitle,
                      framed: true,
                    ),
                    const SizedBox(height: 24),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      children: [
                        Text(
                          'Usage by day',
                          style: theme.textTheme.titleMedium,
                        ),
                        _quiet('${_days}D selected'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _UsageCalendarSlot(
                      daily: observation.year,
                      pending: observation.yearLoading,
                      error: observation.yearError,
                      explicitRefresh: _refreshing,
                      periodDates: daily?.reportedDates ?? const {},
                      selected: _selected,
                      onSelected: (day) => setState(
                        () => _selected = _selected == day.id ? null : day.id,
                      ),
                    ),
                    if (observation.year != null &&
                        observation.yearError != null)
                      Padding(
                        key: const ValueKey('usage-retained-year-error'),
                        padding: const EdgeInsets.only(top: 8),
                        child: StudioError(observation.yearError!),
                      ),
                    const SizedBox(height: 20),
                    _ChartHeader(
                      section: 'Breakdown',
                      models: _breakdownModels,
                      cost: _breakdownCost,
                      onGroup: () =>
                          setState(() => _breakdownModels = !_breakdownModels),
                      onCost: (v) => setState(() => _breakdownCost = v),
                    ),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        _quiet(
                          selected == null
                              ? 'Last $_days ${_days == 1 ? 'day' : 'days'} · all models'
                              : locale.formatFullDate(selected.date),
                        ),
                        if (selected != null)
                          StudioButtonPress(
                            child: TextButton(
                              onPressed: () =>
                                  setState(() => _selected = null),
                              child: const Text('Selected period'),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _UsageChartSlot(
                      identity: 'breakdown',
                      height: _breakdownHeight(context),
                      pending: models == null && observation.periodLoading,
                      child: modelsError != null && !showBreakdown
                          ? _periodReadError(modelsError)
                          : _breakdown(models, selected),
                    ),
                    if (modelsError != null && showBreakdown)
                      Padding(
                        key: const ValueKey('usage-retained-models-error'),
                        padding: const EdgeInsets.only(top: 8),
                        child: _periodReadError(
                          modelsError,
                          retainedAt: models == null
                              ? null
                              : observation.data?.loadedAt,
                        ),
                      ),
                    const SizedBox(height: 24),
                    _ChartHeader(
                      section: 'Trend',
                      models: _trendModels,
                      cost: _trendCost,
                      onGroup: () =>
                          setState(() => _trendModels = !_trendModels),
                      onCost: (v) => setState(() => _trendCost = v),
                    ),
                    const SizedBox(height: 8),
                    _UsageChartSlot(
                      identity: 'trend',
                      height: _trendHeight(context),
                      pending: daily == null && observation.periodLoading,
                      child: dailyError != null && !showTrend
                          ? _periodReadError(dailyError)
                          : _trend(daily),
                    ),
                    if (dailyError != null && showTrend)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: _periodReadError(
                          dailyError,
                          retainedAt: daily == null
                              ? null
                              : observation.data?.loadedAt,
                        ),
                      ),
                    const SizedBox(height: 20),
                    _about(models),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Pane 3: Day / Period insights inspector (316dp, toggleable)
        if (_inspectorOpen)
          AdaptiveInspectorPane(
            key: const ValueKey('usage-desktop-inspector-pane'),
            title: selected != null ? 'Day insights' : 'Period insights',
            semanticsLabel: 'Usage insights',
            width: 316,
            onClose: _toggleInspector,
            actions: [
              if (selected != null)
                StudioButtonPress(
                  child: IconButton(
                    key: const ValueKey('usage-inspector-clear-day'),
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                    tooltip: 'Clear day filter',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _selected = null),
                  ),
                ),
            ],
            child: _buildInsightsBody(
              context: context,
              models: models,
              daily: daily,
              summary: summary,
              selected: selected,
              costTitle: costTitle,
              peaks: peaks,
            ),
          ),
      ],
    );
  }

  Widget _buildInsightsBody({
    required BuildContext context,
    required UsageModels? models,
    required UsageDaily? daily,
    required UsageCostSummary? summary,
    required UsageDay? selected,
    required String costTitle,
    required List<UsageDay> peaks,
  }) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final locale = MaterialLocalizations.of(context);
    final colors = usageColors(context);

    final activeTokens = selected?.tokens ?? models?.tokens;
    final uncachedInput = activeTokens?.values[0];
    final cachedInput = activeTokens?.values[1];
    final outputTokens = activeTokens?.values[2];
    final activeTotal = activeTokens?.total;

    final double? cacheHitPercent =
        (uncachedInput != null && cachedInput != null)
        ? (uncachedInput + cachedInput == 0
              ? 0.0
              : (cachedInput / (uncachedInput + cachedInput)) * 100.0)
        : null;

    // Daily stats computed strictly from real loaded daily observations.
    final dailyDays = daily?.days ?? const <UsageDay>[];
    final activeDailyCount = dailyDays
        .where((d) => !d.isPlaceholder && (d.tokens.total ?? 0) > 0)
        .length;
    final completeDaily =
        dailyDays.isNotEmpty && dailyDays.every((d) => d.tokens.complete);
    final int? dailyTotal = completeDaily
        ? dailyDays.fold<int>(0, (sum, d) => sum + (d.tokens.total ?? 0))
        : null;
    final double? dailyAverage = (dailyTotal != null && activeDailyCount > 0)
        ? dailyTotal / activeDailyCount
        : null;
    final topPeak = peaks.firstOrNull;

    final compositionSegments = <UsageSegment>[
      if (activeTokens != null)
        for (var i = 0; i < 3; i++)
          UsageSegment(
            id: usageTokenKeys[i],
            label: usageTokenLabels[i],
            value: activeTokens.values[i]?.toDouble(),
            color: colors[i],
          ),
    ];
    final hasNonZeroComposition = compositionSegments.any(
      (s) => (s.value ?? 0) > 0,
    );

    final rankedModels = models == null
        ? const <UsageModelGroup>[]
        : (List<UsageModelGroup>.of(models.groups)..sort((a, b) {
            final aVal = _breakdownCost
                ? a.costs.total
                : a.tokens.total?.toDouble();
            final bVal = _breakdownCost
                ? b.costs.total
                : b.tokens.total?.toDouble();
            if (aVal == null && bVal == null) return a.id.compareTo(b.id);
            if (aVal == null) return 1;
            if (bVal == null) return -1;
            final cmp = bVal.compareTo(aVal);
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          }));

    String tokenShare(int? part) {
      if (part == null) return 'Unavailable';
      if (activeTotal == null || activeTotal <= 0) {
        return compactUsage(part);
      }
      final pct = (part / activeTotal) * 100;
      return '${compactUsage(part)} (${pct.toStringAsFixed(0)}%)';
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        AdaptiveInspectorSection(
          title: selected != null ? 'Selected day' : 'Period summary',
          child: AdaptiveInspectorCard(
            child: selected != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AdaptiveInspectorKeyValue(
                        label: 'Server date',
                        value: locale.formatShortDate(selected.date),
                        monospace: true,
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Total tokens',
                        value: selected.tokens.total == null
                            ? 'Unavailable'
                            : compactUsage(selected.tokens.total),
                        monospace: true,
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Exact tokens',
                        value: _number(selected.tokens.total),
                        monospace: true,
                        showDivider:
                            dailyTotal != null &&
                            dailyTotal > 0 &&
                            selected.tokens.total != null &&
                            (daily?.reportedDates.contains(selected.id) ??
                                false),
                      ),
                      if (dailyTotal != null &&
                          dailyTotal > 0 &&
                          selected.tokens.total != null &&
                          (daily?.reportedDates.contains(selected.id) ?? false))
                        AdaptiveInspectorKeyValue(
                          label: 'Share of ${_days}D',
                          value:
                              '${((selected.tokens.total! / dailyTotal) * 100).toStringAsFixed(1)}%',
                          monospace: true,
                          showDivider: false,
                        ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AdaptiveInspectorKeyValue(
                        label: 'Window',
                        value: 'Last $_days ${_days == 1 ? 'day' : 'days'}',
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Active days',
                        value: daily == null
                            ? 'Unavailable'
                            : '$activeDailyCount / ${dailyDays.length}',
                        monospace: true,
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Active-day avg',
                        value: dailyAverage == null
                            ? '—'
                            : compactUsage(dailyAverage),
                        monospace: true,
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Peak day',
                        value: topPeak == null
                            ? '—'
                            : '${locale.formatShortDate(topPeak.date)} · ${compactUsage(topPeak.tokens.total)}',
                        monospace: true,
                        showDivider: false,
                      ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 16),
        AdaptiveInspectorSection(
          title: 'Token composition',
          child: AdaptiveInspectorCard(
            child: activeTokens == null
                ? Text(
                    'Token breakdown unavailable.',
                    style: theme.textTheme.bodySmall,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (hasNonZeroComposition) ...[
                        UsageComposition(segments: compositionSegments),
                        const SizedBox(height: 10),
                      ],
                      _InspectorTokenRow(
                        color: colors[1],
                        label: usageTokenLabels[1],
                        value: tokenShare(cachedInput),
                        showDivider: true,
                      ),
                      _InspectorTokenRow(
                        color: colors[0],
                        label: usageTokenLabels[0],
                        value: tokenShare(uncachedInput),
                        showDivider: true,
                      ),
                      _InspectorTokenRow(
                        color: colors[2],
                        label: usageTokenLabels[2],
                        value: tokenShare(outputTokens),
                        showDivider: false,
                      ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 16),
        AdaptiveInspectorSection(
          title: 'Cost & cache efficiency',
          child: AdaptiveInspectorCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (cacheHitPercent != null)
                  AdaptiveInspectorMeter(
                    label: 'Cache hit',
                    percent: cacheHitPercent,
                    subtitle: 'of input',
                  )
                else
                  const AdaptiveInspectorKeyValue(
                    label: 'Cache hit',
                    value: 'Unavailable',
                  ),
                AdaptiveInspectorKeyValue(
                  label: costTitle,
                  value: models?.rows.isEmpty == true
                      ? 'USD 0.00'
                      : formatUsageUsd(summary?.total),
                  monospace: true,
                  showDivider:
                      summary?.isMixed == true || summary?.isPartial == true,
                ),
                if (summary?.isMixed == true) ...[
                  AdaptiveInspectorKeyValue(
                    label: 'Hermes estimate',
                    value: formatUsageUsd(summary!.reported),
                    monospace: true,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'API equivalent',
                    value: formatUsageUsd(summary.apiEquivalent),
                    monospace: true,
                    showDivider: summary.isPartial,
                  ),
                ],
                if (summary?.isPartial == true)
                  AdaptiveInspectorKeyValue(
                    label: 'Priced rows',
                    value: '${summary!.pricedCount} / ${summary.models.length}',
                    monospace: true,
                    valueColor: tokens.warning,
                    showDivider: false,
                  ),
                if (selected != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Cost reflects active ${_days}D period (Hermes reports costs by model, not day).',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        AdaptiveInspectorSection(
          title: 'Top models',
          child: AdaptiveInspectorCard(
            child: models == null
                ? Text(
                    'Model breakdown unavailable.',
                    style: theme.textTheme.bodySmall,
                  )
                : rankedModels.isEmpty
                ? Text(
                    'No recorded model usage in this period.',
                    style: theme.textTheme.bodySmall,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (
                        var i = 0;
                        i < math.min(5, rankedModels.length);
                        i++
                      )
                        _InspectorModelRow(
                          color: _colorForModel(context, rankedModels[i].id),
                          model: rankedModels[i].model,
                          tokensLabel: compactUsage(
                            rankedModels[i].tokens.total,
                          ),
                          costLabel: rankedModels[i].costs.total == null
                              ? null
                              : formatUsageUsd(rankedModels[i].costs.total),
                          showDivider:
                              i < math.min(5, rankedModels.length) - 1,
                        ),
                      if (selected != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Period totals (Hermes does not split models by day).',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _periodReadError(
    String message, {
    DateTime? retainedAt,
  }) => StudioError(
    message,
    detail: retainedAt == null
        ? 'Use Refresh to retry.'
        : 'Showing retained data where available. Last successful load ${TimeOfDay.fromDateTime(retainedAt.toLocal()).format(context)}. Use Refresh to retry.',
  );

  Widget _breakdown(UsageModels? models, UsageDay? selected) {
    if (selected != null && (_breakdownModels || _breakdownCost)) {
      return _Unavailable(
        message: _breakdownCost
            ? 'Daily API-equivalent costs need model counts that Hermes does not provide by day.'
            : 'Hermes does not provide a model breakdown by day.',
        action: 'Show daily tokens',
        onPressed: () => setState(() {
          _breakdownModels = false;
          _breakdownCost = false;
        }),
      );
    }
    if (selected == null && models == null) {
      return const Text('Period breakdown unavailable.');
    }
    if (selected == null && models!.rows.isEmpty) {
      return const Text('No recorded model usage in this period.');
    }
    final colors = usageColors(context);
    final segments = <UsageSegment>[];
    if (_breakdownModels) {
      // Assign colours before sorting so each model keeps its identity.
      for (final group in models!.groups) {
        segments.add(
          UsageSegment(
            id: group.id,
            label: group.model,
            value: _breakdownCost
                ? group.costs.total
                : group.tokens.total?.toDouble(),
            color:
                colors[_modelColors.putIfAbsent(
                      group.id,
                      () => _modelColors.length,
                    ) %
                    colors.length],
            partial: _breakdownCost && group.costs.isPartial,
          ),
        );
      }
    } else {
      final tokens = selected?.tokens ?? models!.tokens;
      final costs = models?.tokenCosts;
      if (_breakdownCost && costs == null) {
        return const _Unavailable(
          message:
              'Cost per token type is available only when every model has a complete subscription API estimate. Hermes reports other costs as one combined amount.',
        );
      }
      for (var i = 0; i < 3; i++) {
        segments.add(
          UsageSegment(
            id: usageTokenKeys[i],
            label: usageTokenLabels[i],
            value: _breakdownCost ? costs![i] : tokens.values[i]?.toDouble(),
            color: colors[i],
          ),
        );
      }
    }
    // Rank by the selected measure; unknown amounts follow all known values.
    // Stable IDs break ties and keep the animated bar's segment identities.
    segments.sort((a, b) {
      if (a.value == null && b.value == null) return a.id.compareTo(b.id);
      if (a.value == null) return 1;
      if (b.value == null) return -1;
      final amount = b.value!.compareTo(a.value!);
      return amount != 0 ? amount : a.id.compareTo(b.id);
    });
    final partial = segments.any((s) => s.value == null || s.partial);
    final noValues = segments.every((s) => s.value == null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!noValues) UsageComposition(segments: segments),
        if (partial)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _quiet(
              'Partial breakdown · unavailable values are excluded from the bar.',
            ),
          ),
        const SizedBox(height: 8),
        for (final segment in segments)
          Semantics(
            label:
                '${segment.label}: ${_breakdownCost ? formatUsageUsd(segment.value) : '${_number(segment.value)} tokens'}${segment.partial ? ', partial' : ''}',
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: segment.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: MediaQuery.textScalerOf(context).scale(16) > 24
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                segment.label,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              Text(
                                '${_value(segment.value, _breakdownCost)}${segment.partial ? ' · partial' : ''}',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ],
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  segment.label,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  '${_value(segment.value, _breakdownCost)}${segment.partial ? ' · partial' : ''}',
                                  textAlign: TextAlign.end,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _trend(UsageDaily? daily) {
    if (_trendModels || _trendCost) {
      return _Unavailable(
        message: _trendCost
            ? 'Daily API-equivalent costs are unavailable: daily totals do not identify models.'
            : 'Hermes provides daily tokens by type, but no daily model history.',
        action: 'Show token trend',
        onPressed: () => setState(() {
          _trendModels = false;
          _trendCost = false;
        }),
      );
    }
    if (daily == null) {
      return const Text('Daily usage unavailable.');
    }
    if (daily.days.any((d) => !d.tokens.complete)) {
      return const Text(
        'Some daily token counts are unavailable. Select a date in the grid to inspect its recorded counts.',
      );
    }
    if (daily.days.every((d) => d.tokens.total == 0)) {
      return const Text('No recorded daily tokens in this period.');
    }
    return UsageAreaChart(daily: daily, selected: _selected);
  }

  Widget _about(UsageModels? models) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: const Text('About this usage'),
    childrenPadding: const EdgeInsets.only(bottom: 12),
    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _quiet(
        'Daily charts use Hermes’ server-local session-start dates, not the date of each request. Hermes does not report its timezone or the calendar boundaries of the rolling period. The first and last returned date can be partial days.',
      ),
      const SizedBox(height: 8),
      _quiet(
        'Scroll to browse a year ending at the latest returned date. Blank cells outside the year’s recorded date span have no returned year data. The outline marks dates returned for the selected period, not its calendar boundaries. Day tooltips and breakdowns use the year-wide daily counts; the trend and period totals use the selected rolling window.',
      ),
      const SizedBox(height: 8),
      _quiet(
        'Period model totals also include background usage. Daily charts exclude it, so the totals may differ. Output already includes reasoning tokens.',
      ),
      const SizedBox(height: 8),
      _quiet(
        models?.costs.hasSubscription == true
            ? 'Subscription usage uses models.dev OpenAI API rates shared with the model picker, not billed spend. Estimates exclude cache-write charges and long-context or service-tier adjustments.'
            : 'Costs are Hermes estimates, not provider invoices.',
      ),
      if (models?.costs.isMixed == true) ...[
        const SizedBox(height: 8),
        _quiet(
          'Hermes estimates: ${formatUsageUsd(models!.costs.reported)} · Subscription API equivalent: ${formatUsageUsd(models.costs.apiEquivalent)}',
        ),
      ],
    ],
  );
}

class _Choice extends StatelessWidget {
  final String label;
  final bool selected;
  final bool neutral;
  final VoidCallback onPressed;
  const _Choice({
    required super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.neutral = false,
  });
  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Semantics(
      selected: selected,
      child: StudioButtonPress(
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            foregroundColor: neutral ? tokens.onSurface : null,
            backgroundColor: selected
                ? neutral
                      ? tokens.border.withValues(alpha: .35)
                      : Theme.of(context).colorScheme.primaryContainer
                : Colors.transparent,
          ),
          onPressed: onPressed,
          child: Text(label),
        ),
      ),
    );
  }
}

class _ChartHeader extends StatelessWidget {
  final String section;
  final bool models;
  final bool cost;
  final VoidCallback onGroup;
  final ValueChanged<bool> onCost;
  const _ChartHeader({
    required this.section,
    required this.models,
    required this.cost,
    required this.onGroup,
    required this.onCost,
  });
  @override
  Widget build(BuildContext context) {
    final title = Row(
      children: [
        StudioButtonPress(
          child: IconButton(
            key: ValueKey('usage-${section.toLowerCase()}-group'),
            tooltip:
                'Group ${section.toLowerCase()} by ${models ? 'token type' : 'model'}',
            onPressed: onGroup,
            icon: const Icon(Icons.swap_horiz, size: 18),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '$section per ${models ? 'model' : 'token type'}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ],
    );
    final choices = Wrap(
      alignment: WrapAlignment.end,
      children: [
        _Choice(
          key: ValueKey('usage-${section.toLowerCase()}-tokens'),
          label: 'Tokens',
          selected: !cost,
          onPressed: () => onCost(false),
        ),
        _Choice(
          key: ValueKey('usage-${section.toLowerCase()}-cost'),
          label: 'Cost',
          selected: cost,
          onPressed: () => onCost(true),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 350 ||
            MediaQuery.textScalerOf(context).scale(16) > 20) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              title,
              Align(alignment: Alignment.centerRight, child: choices),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: title),
            const SizedBox(width: 8),
            choices,
          ],
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  final String detail;
  final String? exact;
  final bool pending;
  const _Stat({
    super.key,
    required this.label,
    required this.pending,
    required this.value,
    required this.detail,
    this.exact,
  });
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final theme = Theme.of(context).textTheme;
      Widget line(
        String text,
        TextStyle style,
        List<String> samples, {
        bool placeholder = false,
      }) {
        final height = samples
            .map(
              (sample) => _usageTextHeight(
                context,
                sample,
                style,
                constraints.maxWidth,
              ),
            )
            .reduce(math.max);
        return SizedBox(
          height: height,
          width: double.infinity,
          child: pending && placeholder
              ? _UsageSkeleton(height: height, fraction: .65)
              : Text(text, style: style),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cost provenance can arrive later than counts. Reserve the longest
          // supported label/detail at this width and text scale from frame one.
          line(label, theme.bodySmall!, const [
            'Tokens',
            'Estimated usage value',
            'API-equivalent cost',
          ]),
          const SizedBox(height: 4),
          SizedBox(
            height: _usageTextHeight(
              context,
              '0',
              theme.headlineSmall!,
              double.infinity,
            ),
            width: double.infinity,
            child: pending
                ? const _UsageSkeleton(height: double.infinity, fraction: .8)
                : Tooltip(
                    message: exact ?? value,
                    child: Text(
                      value,
                      style: theme.headlineSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
          ),
          const SizedBox(height: 4),
          line(detail, theme.bodySmall!, const [
            'Some counts unavailable',
            'Across models',
            'Hermes estimate',
          ], placeholder: true),
        ],
      );
    },
  );
}

// Section frames depend on viewport/text geometry, never network completion.
// Unknown model counts scroll inside the reserved breakdown frame.
double _usageTextHeight(
  BuildContext context,
  String text,
  TextStyle style,
  double width,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: width);
  final height = painter.height;
  painter.dispose();
  return height;
}

double _breakdownHeight(BuildContext context) =>
    24 +
    3 *
        math.max(
          48,
          16 +
              (MediaQuery.textScalerOf(context).scale(16) > 24 ? 2 : 1) *
                  _usageTextHeight(
                    context,
                    'Model',
                    Theme.of(context).textTheme.bodyMedium!,
                    double.infinity,
                  ),
        );

double _trendHeight(BuildContext context) =>
    160 +
    26 +
    5 *
        _usageTextHeight(
          context,
          'Tokens',
          Theme.of(context).textTheme.bodySmall!,
          double.infinity,
        );

class _UsageChartSlot extends StatefulWidget {
  const _UsageChartSlot({
    required this.identity,
    required this.height,
    required this.pending,
    required this.child,
  });
  final String identity;
  final double height;
  final bool pending;
  final Widget child;
  @override
  State<_UsageChartSlot> createState() => _UsageChartSlotState();
}

class _UsageChartSlotState extends State<_UsageChartSlot> {
  final _scroll = ScrollController();
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    key: ValueKey('usage-${widget.identity}-slot'),
    height: widget.height,
    child: widget.pending
        ? ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _UsageSkeleton(height: 16, fraction: 1),
                const SizedBox(height: 12),
                if (widget.identity == 'breakdown')
                  for (var i = 0; i < 3; i++)
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _UsageSkeleton(
                          height: 14,
                          fraction: .8 - i * .15,
                        ),
                      ),
                    )
                else
                  const Expanded(
                    child: _UsageSkeleton(height: double.infinity, fraction: 1),
                  ),
              ],
            ),
          )
        : Scrollbar(
            controller: _scroll,
            child: SingleChildScrollView(
              controller: _scroll,
              primary: false,
              child: widget.child,
            ),
          ),
  );
}

class _UsageSkeleton extends StatelessWidget {
  const _UsageSkeleton({required this.height, required this.fraction});
  final double height, fraction;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: fraction,
        child: Container(
          height: height,
          decoration: BoxDecoration(
            color: WingTokens.of(context).border.withValues(alpha: .45),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    ),
  );
}

class _UsageCalendarSlot extends StatelessWidget {
  const _UsageCalendarSlot({
    required this.daily,
    required this.pending,
    required this.error,
    required this.explicitRefresh,
    required this.periodDates,
    required this.selected,
    required this.onSelected,
  });
  final UsageDaily? daily;
  final bool pending;
  final String? error;
  final bool explicitRefresh;
  final Set<String> periodDates;
  final String? selected;
  final ValueChanged<UsageDay> onSelected;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final columns = usageCalendarColumns(width);
      final pitch = (width - 3) / columns;
      final textHeight = usageCalendarDateHeight(context, width);
      final needsPlaceholder = daily == null && pending;
      // The calendar footer can wrap at enlarged text; use its real legend
      // layout to reserve the same space in every state.
      return Column(
        key: const ValueKey('usage-calendar-slot'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (daily?.days.isNotEmpty == true)
            UsageCalendar(
              daily: daily!,
              periodDates: periodDates,
              selected: selected,
              onSelected: onSelected,
            )
          else if (!pending && error != null && daily == null)
            StudioError(error!)
          else ...[
            SizedBox(
              height: textHeight,
              child: needsPlaceholder
                  ? _UsageSkeleton(height: textHeight * .65, fraction: .7)
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 7 * pitch + 3,
              child: needsPlaceholder
                  ? _UsageCalendarLoading(
                      columns: columns,
                      pitch: pitch,
                      showProgress: explicitRefresh || error == null,
                    )
                  : SingleChildScrollView(
                      primary: false,
                      child: Text(
                        daily == null
                            ? 'Activity year unavailable. Period totals may still be available.'
                            : 'No recorded daily usage in the past year.',
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            const UsageCalendarLegend(),
          ],
        ],
      );
    },
  );
}

class _UsageCalendarLoading extends StatefulWidget {
  const _UsageCalendarLoading({
    required this.columns,
    required this.pitch,
    required this.showProgress,
  });

  final int columns;
  final double pitch;
  final bool showProgress;

  @override
  State<_UsageCalendarLoading> createState() => _UsageCalendarLoadingState();
}

class _UsageCalendarLoadingState extends State<_UsageCalendarLoading>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void didUpdateWidget(_UsageCalendarLoading oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showProgress != widget.showProgress) _updateMotion();
  }

  void _updateMotion() {
    final animate =
        widget.showProgress &&
        !MediaQuery.disableAnimationsOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (animate) {
      if (!_sweep.isAnimating) _sweep.repeat();
    } else {
      _sweep.stop();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final base = tokens.border.withValues(alpha: .45);
    return Semantics(
      label: widget.showProgress ? 'Loading usage by day' : null,
      liveRegion: widget.showProgress,
      child: RepaintBoundary(
        key: const ValueKey('usage-calendar-loading'),
        child: CustomPaint(
          painter: _UsageCalendarPlaceholderPainter(
            columns: widget.columns,
            pitch: widget.pitch,
            base: base,
            highlight: Color.lerp(base, tokens.muted, .42)!,
            sweep: _sweep.isAnimating ? _sweep : null,
          ),
        ),
      ),
    );
  }
}

class _UsageCalendarPlaceholderPainter extends CustomPainter {
  _UsageCalendarPlaceholderPainter({
    required this.columns,
    required this.pitch,
    required this.base,
    required this.highlight,
    required this.sweep,
  }) : super(repaint: sweep);

  final int columns;
  final double pitch;
  final Color base, highlight;
  final Animation<double>? sweep;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 3.0;
    final side = pitch - gap;
    if (side <= 0) return;
    final paint = Paint();
    if (sweep case final progress?) {
      final radius = size.width * .25;
      final center = (size.width + 2 * radius) * progress.value - radius;
      paint.shader = LinearGradient(
        colors: [base, highlight, base],
      ).createShader(Rect.fromLTRB(center - radius, 0, center + radius, 1));
    } else {
      paint.color = base;
    }
    for (var column = 0; column < columns; column++) {
      for (var row = 0; row < 7; row++) {
        final cell = Rect.fromLTWH(
          gap + column * pitch,
          gap + row * pitch,
          side,
          side,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(cell, const Radius.circular(2)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_UsageCalendarPlaceholderPainter oldDelegate) =>
      columns != oldDelegate.columns ||
      pitch != oldDelegate.pitch ||
      base != oldDelegate.base ||
      highlight != oldDelegate.highlight ||
      sweep != oldDelegate.sweep;
}

class _Unavailable extends StatelessWidget {
  final String message;
  final String? action;
  final VoidCallback? onPressed;
  const _Unavailable({required this.message, this.action, this.onPressed});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: WingTokens.of(context).raised,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(message, style: Theme.of(context).textTheme.bodySmall),
        if (action != null)
          Align(
            alignment: Alignment.centerLeft,
            child: StudioButtonPress(
              child: TextButton(onPressed: onPressed, child: Text(action!)),
            ),
          ),
      ],
    ),
  );
}

class _DesktopRailChip extends StatelessWidget {
  const _DesktopRailChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.primaryContainer : tokens.surface,
        borderRadius: WingRadius.control,
        child: StudioButtonPress(
          child: InkWell(
            borderRadius: WingRadius.control,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 34, minWidth: 44),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: WingRadius.control,
                border: Border.all(
                  color: selected
                      ? tokens.accent.withValues(alpha: 0.65)
                      : tokens.border.withValues(alpha: 0.7),
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? tokens.accent : tokens.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopRailOption extends StatelessWidget {
  const _DesktopRailOption({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.primaryContainer : tokens.surface,
        borderRadius: WingRadius.control,
        child: StudioButtonPress(
          child: InkWell(
            borderRadius: WingRadius.control,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 36),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: WingRadius.control,
                border: Border.all(
                  color: selected
                      ? tokens.accent.withValues(alpha: 0.65)
                      : tokens.border.withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: selected ? tokens.accent : tokens.onSurface,
                      ),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      trailing!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'monospace',
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: selected ? tokens.accent : tokens.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InspectorTokenRow extends StatelessWidget {
  const _InspectorTokenRow({
    required this.color,
    required this.label,
    required this.value,
    required this.showDivider,
  });

  final Color color;
  final String label;
  final String value;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: showDivider
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(color: tokens.border.withValues(alpha: 0.45)),
              ),
            )
          : null,
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: tokens.muted),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              fontFamily: 'monospace',
              fontFeatures: const [FontFeature.tabularFigures()],
              color: tokens.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _InspectorModelRow extends StatelessWidget {
  const _InspectorModelRow({
    required this.color,
    required this.model,
    required this.tokensLabel,
    required this.costLabel,
    required this.showDivider,
  });

  final Color color;
  final String model;
  final String tokensLabel;
  final String? costLabel;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: showDivider
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(color: tokens.border.withValues(alpha: 0.45)),
              ),
            )
          : null,
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              model,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: tokens.onSurface),
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                tokensLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'monospace',
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: tokens.onSurface,
                ),
              ),
              if (costLabel != null)
                Text(
                  costLabel!,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: tokens.muted,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
