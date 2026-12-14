import 'dart:async';

import 'package:flutter/material.dart';

import '../models/app_preferences.dart';
import '../models/chat_account_usage.dart';
import '../models/subscription_quota.dart';
import '../services/chat_account_usage_session.dart';
import '../services/profile_quota_session.dart';
import '../theme/wing_theme.dart';
import '../widgets/studio_action_label.dart';
import '../widgets/studio_error.dart';
import '../widgets/studio_loading.dart';
import '../widgets/subscription_quota_view.dart';
import '../widgets/wing_app_bar.dart';

/// A captured chat's read-only provider report, unified with the profile's
/// live subscription quotas & pace when [quotaSession] is supplied.
class ChatAccountUsageScreen extends StatefulWidget {
  const ChatAccountUsageScreen({
    super.key,
    required this.session,
    required this.chatTitle,
    this.quotaSession,
    this.activeProviderSlug,
    this.quotaOptions = QuotaDisplayOptions.defaults,
    this.clock,
  });

  final ChatAccountUsageSession session;
  final String chatTitle;
  final ProfileQuotaSession? quotaSession;
  final String? activeProviderSlug;
  final QuotaDisplayOptions quotaOptions;
  final DateTime Function()? clock;

  @override
  State<ChatAccountUsageScreen> createState() => _ChatAccountUsageScreenState();
}

class _ChatAccountUsageScreenState extends State<ChatAccountUsageScreen> {
  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    unawaited(widget.session.refresh());
    unawaited(widget.quotaSession?.load());
  }

  @override
  void dispose() {
    widget.session.dispose();
    widget.quotaSession?.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      widget.session.refresh(),
      if (widget.quotaSession != null) widget.quotaSession!.refresh(),
    ]);
  }

  Widget _reportLines(WingTokens tokens, List<String> lines) => Text(
    lines.join('\n'),
    style: tokens.typography.body.copyWith(color: tokens.onSurface),
  );

  Widget _buildSeparateNousCard(
    BuildContext context,
    ChatAccountUsage report,
  ) {
    final tokens = WingTokens.of(context);
    return Card(
      key: const ValueKey('account-usage-nous-card'),
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              report.nousRoute ? 'Nous account' : 'Separate Nous account',
              style: tokens.typography.section.copyWith(fontSize: 14),
            ),
            const SizedBox(height: WingSpacing.sm),
            _reportLines(tokens, report.nousLines),
          ],
        ),
      ),
    );
  }

  Widget _buildChatReportSection(
    BuildContext context,
    ChatAccountUsageSession session,
  ) {
    final tokens = WingTokens.of(context);
    final report = session.report;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (session.retired)
          const StudioError(
            'This chat is no longer open.',
            detail: 'Go back to return to your workspace.',
          )
        else ...[
          if (session.error case final error?) ...[
            StudioRetryNotice(
              message: error,
              onRetry: session.loading ? null : session.refresh,
            ),
            const SizedBox(height: WingSpacing.lg),
          ],
          if (report != null) ...[
            if (report.lines.isNotEmpty ||
                !report.nousRoute ||
                report.nousLines.isEmpty) ...[
              Text('This chat', style: tokens.typography.section),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (report.lines.isNotEmpty)
              _reportLines(tokens, report.lines)
            else if (!report.nousRoute || report.nousLines.isEmpty)
              Text(
                'No account limits were reported for this chat.',
                style: tokens.typography.body.copyWith(color: tokens.muted),
              ),
            if (report.nousLines.isNotEmpty) ...[
              if (report.lines.isNotEmpty || !report.nousRoute)
                const SizedBox(height: WingSpacing.lg),
              Text(
                report.nousRoute ? 'Nous account' : 'Separate Nous account',
                style: tokens.typography.section,
              ),
              const SizedBox(height: WingSpacing.sm),
              _reportLines(tokens, report.nousLines),
            ],
          ],
        ],
      ],
    );
  }

  List<ProviderQuotaSnapshot> _orderedEnrichedSnapshots(
    ProfileQuotaState raw,
    ChatAccountUsage? report,
    String? activeSlug,
  ) {
    final parsed = report == null || report.lines.isEmpty
        ? (balanceUsd: null, todaySpendUsd: null)
        : ProviderQuotaSnapshot.parseCreditLines(report.lines);

    final list = <ProviderQuotaSnapshot>[];
    var matchedActive = false;
    for (final item in raw.snapshots) {
      final isActive =
          activeSlug != null &&
          ProviderQuotaSnapshot.matchesProviderSlug(
            item.providerSlug,
            activeSlug,
          );
      if (isActive) {
        matchedActive = true;
        list.insert(
          0,
          item.copyWith(
            remainingCreditsUsd: parsed.balanceUsd,
            todaySpendUsd: parsed.todaySpendUsd,
          ),
        );
      } else {
        list.add(item);
      }
    }
    if (!matchedActive && activeSlug != null && parsed.balanceUsd != null) {
      list.insert(
        0,
        ProviderQuotaSnapshot(
          providerSlug: activeSlug.trim().toLowerCase(),
          providerName: activeSlug,
          pattern: SubscriptionQuotaPattern.prepaidCredits,
          remainingCreditsUsd: parsed.balanceUsd,
          todaySpendUsd: parsed.todaySpendUsd,
        ),
      );
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final quota = widget.quotaSession;
    final listenable = quota == null
        ? widget.session
        : Listenable.merge([widget.session, quota]);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final session = widget.session;
        final quotaState = quota?.state;
        final tokens = WingTokens.of(context);
        final busy = session.loading || (quotaState?.loading == true);
        final activeSlug =
            session.activeProviderSlug ?? widget.activeProviderSlug;
        final chatTitle = session.chatTitle ?? widget.chatTitle;
        final snapshots = quotaState == null
            ? const <ProviderQuotaSnapshot>[]
            : _orderedEnrichedSnapshots(quotaState, session.report, activeSlug);
        final hasActiveCard =
            activeSlug != null &&
            snapshots.isNotEmpty &&
            ProviderQuotaSnapshot.matchesProviderSlug(
              snapshots.first.providerSlug,
              activeSlug,
            );

        return StudioLoadingFrame(
          child: Scaffold(
            appBar: WingAppBar(
              context: context,
              title: const Text('Account usage'),
            ),
            body: SafeArea(
              top: false,
              child: StudioPageLoading(
                active: busy,
                label: 'Loading account usage',
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    WingSpacing.lg,
                    WingSpacing.sm,
                    WingSpacing.lg,
                    WingSpacing.lg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              chatTitle,
                              style: tokens.typography.label.copyWith(
                                color: tokens.muted,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                          if (session.error == null)
                            StudioButtonPress(
                              child: IconButton(
                                tooltip: 'Refresh account usage',
                                onPressed: busy || session.retired
                                    ? null
                                    : _refreshAll,
                                icon: const Icon(Icons.refresh, size: 20),
                              ),
                            )
                          else
                            const SizedBox(width: 48, height: 48),
                        ],
                      ),
                      const SizedBox(height: WingSpacing.sm),
                      if (hasActiveCard) ...[
                        if (session.retired)
                          const StudioError(
                            'This chat is no longer open.',
                            detail: 'Go back to return to your workspace.',
                          )
                        else ...[
                          if (session.error case final error?) ...[
                            StudioRetryNotice(
                              message: error,
                              onRetry: busy ? null : _refreshAll,
                            ),
                            const SizedBox(height: WingSpacing.lg),
                          ],
                          ProviderQuotaCard(
                            key: ValueKey(
                              'quota-card-active-${snapshots.first.providerSlug}',
                            ),
                            snapshot: snapshots.first,
                            now: _now(),
                            options: widget.quotaOptions,
                            historySeries: quotaState?.historyFor(
                              snapshots.first,
                            ),
                            showEmptyHistory:
                                quotaState?.historyAvailable ?? false,
                            highlightAsCurrentChat: true,
                          ),
                          if (session.report case final report?
                              when report.nousLines.isNotEmpty) ...[
                            const SizedBox(height: WingSpacing.md),
                            _buildSeparateNousCard(context, report),
                          ],
                        ],
                      ] else ...[
                        _buildChatReportSection(context, session),
                      ],
                      if (snapshots.length > (hasActiveCard ? 1 : 0)) ...[
                        const SizedBox(height: WingSpacing.xl),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: WingSpacing.sm,
                          children: [
                            Text(
                              hasActiveCard
                                  ? 'Other providers in this profile'
                                  : 'Profile providers & credits',
                              style: tokens.typography.section,
                            ),
                            if (quotaState?.checkedAt case final checkedAt?)
                              Text(
                                'Checked ${formatCheckedTime(context, checkedAt)}',
                                style: tokens.typography.label.copyWith(
                                  color: tokens.muted,
                                  letterSpacing: 0,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: WingSpacing.sm),
                        for (
                          var i = hasActiveCard ? 1 : 0;
                          i < snapshots.length;
                          i++
                        ) ...[
                          if (i > (hasActiveCard ? 1 : 0))
                            const SizedBox(height: WingSpacing.md),
                          ProviderQuotaCard(
                            key: ValueKey(
                              'quota-card-other-${snapshots[i].providerSlug}',
                            ),
                            snapshot: snapshots[i],
                            now: _now(),
                            options: widget.quotaOptions,
                            historySeries: quotaState?.historyFor(snapshots[i]),
                            showEmptyHistory:
                                quotaState?.historyAvailable ?? false,
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
