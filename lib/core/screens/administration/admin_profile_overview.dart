import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/hermes_profile.dart';
import '../../models/profile_overview_summary.dart';
import '../../services/profile_overview_session.dart';
import '../../widgets/studio_error.dart';
import 'admin_widgets.dart';
import 'scheduled_task_widgets.dart';

class AdminProfileOverview extends StatefulWidget {
  const AdminProfileOverview({
    super.key,
    required this.metadata,
    required this.session,
    required this.selector,
    required this.search,
    this.searchResults,
    required this.destinations,
  });
  final HermesProfile? metadata;
  final ProfileOverviewSession session;
  final Widget selector;
  final Widget search;
  final Widget? searchResults;
  final Map<ProfileOverviewDestination, FutureOr<void> Function()?>
  destinations;

  @override
  State<AdminProfileOverview> createState() => _AdminProfileOverviewState();
}

class _AdminProfileOverviewState extends State<AdminProfileOverview> {
  ProfileOverviewSession get session => widget.session;

  final _scrollController = ScrollController();
  double? _overviewScrollOffset;

  @override
  void didUpdateWidget(AdminProfileOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchResults == null && widget.searchResults != null) {
      _overviewScrollOffset = _scrollController.hasClients
          ? _scrollController.offset
          : null;
    } else if (oldWidget.searchResults != null &&
        widget.searchResults == null) {
      final offset = _overviewScrollOffset;
      _overviewScrollOffset = null;
      if (offset != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollController.hasClients) return;
          _scrollController.jumpTo(
            offset.clamp(0, _scrollController.position.maxScrollExtent),
          );
        });
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  String _text(OverviewText text) => text.render(
    integer: MaterialLocalizations.of(context).formatDecimal,
    checkedTime: (time) => TimeOfDay.fromDateTime(time).format(context),
    taskTime: (time) => taskTime(context, time),
  );

  Future<void> _openDestination(ProfileOverviewDestination destination) {
    final openEditor = widget.destinations[destination];
    return openEditor == null
        ? Future.value()
        : session.review(destination, openEditor);
  }

  Widget _operationalBanner(
    BuildContext context,
    List<ProfileOperationalAttention> items,
  ) {
    final tokens = WingTokens.of(context);
    final hasError = items.any((item) => item.isError);
    final frameSeverity = hasError
        ? StudioErrorSeverity.error
        : StudioErrorSeverity.noResult;
    return StudioErrorFrame(
      key: const ValueKey('operational-attention-banner'),
      severity: frameSeverity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < items.length; index++) ...[
            if (index > 0)
              Divider(
                height: 1,
                color: frameSeverity.color(tokens).withValues(alpha: .22),
              ),
            Builder(
              builder: (context) {
                final item = items[index];
                final severity = item.isError
                    ? StudioErrorSeverity.error
                    : StudioErrorSeverity.noResult;
                final tint = severity.color(tokens);
                final canOpen = widget.destinations[item.destination] != null;
                return StudioButtonPress(
                  child: InkWell(
                    key: ValueKey(
                      'operational-attention-${item.destination.name}',
                    ),
                    onTap: canOpen
                        ? () => _openDestination(item.destination)
                        : null,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.md,
                          vertical: WingSpacing.sm,
                        ),
                        child: Row(
                          children: [
                            ExcludeSemantics(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: tint.withValues(alpha: .14),
                                ),
                                child: SizedBox.square(
                                  dimension: 32,
                                  child: Icon(
                                    severity.glyph,
                                    size: 18,
                                    color: tint,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: WingSpacing.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    item.title,
                                    style: tokens.typography.section.copyWith(
                                      fontSize: 14,
                                      color: tokens.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.typography.label.copyWith(
                                      color: tokens.muted,
                                      fontWeight: FontWeight.w400,
                                      letterSpacing: 0,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (canOpen) ...[
                              const SizedBox(width: WingSpacing.sm),
                              Icon(
                                Icons.chevron_right,
                                size: 20,
                                color: tokens.muted,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _modelBrief(BuildContext context, ProfileOverviewSummary summary) {
    final theme = Theme.of(context);
    final model = summary.modelTitle;
    final metadata = _text(summary.modelMetadata);
    final attention = summary.modelAttention;
    final titleStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w600,
    );
    return _group([
      StudioButtonPress(
        child: InkWell(
          key: const ValueKey('Models and reasoning'),
          onTap: widget.destinations[ProfileOverviewDestination.models] == null
              ? null
              : () => _openDestination(ProfileOverviewDestination.models),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Models and reasoning',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    if (widget.destinations[ProfileOverviewDestination
                            .models] !=
                        null)
                      const Icon(Icons.chevron_right, size: 20),
                  ],
                ),
                const SizedBox(height: 4),
                if (summary.modelLoading)
                  _OverviewPlaceholderLine(
                    key: const ValueKey('overview-model-title-placeholder'),
                    style: titleStyle,
                    widthFactor: 0.52,
                    semanticsLabel: model,
                  )
                else
                  Text(model, style: titleStyle),
                const SizedBox(height: 4),
                if (summary.modelMetadataLoading)
                  _OverviewPlaceholderLine(
                    key: const ValueKey('overview-model-metadata-placeholder'),
                    style: theme.textTheme.bodySmall,
                    widthFactor: 0.62,
                    semanticsLabel: metadata,
                  )
                else
                  Text(metadata, style: theme.textTheme.bodySmall),
                if (attention != null) ...[
                  const SizedBox(height: 4),
                  AdminAttention(attention),
                ],
              ],
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _group(List<Widget> children) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var index = 0; index < children.length; index++) ...[
          if (index > 0) const Divider(height: 1),
          children[index],
        ],
      ],
    ),
  );

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(title, style: Theme.of(context).textTheme.titleMedium),
    ),
  );

  Widget _row(ProfileOverviewRow row) => _ProfileOverviewRow(
    key: ValueKey(row.destination.label),
    attention: row.attention,
    icon: row.destination == ProfileOverviewDestination.access
        ? Icons.hub_outlined
        : null,
    detail: row.detail,
    title: row.destination.label,
    subtitle: _text(row.summary),
    loading: row.loading,
    placeholderKey: ValueKey(
      'overview-row-placeholder-${row.destination.name}',
    ),
    placeholderWidthFactor: switch (row.destination) {
      ProfileOverviewDestination.access => 0.72,
      ProfileOverviewDestination.memory => 0.68,
      ProfileOverviewDestination.behavior => 0.64,
      ProfileOverviewDestination.skills => 0.74,
      ProfileOverviewDestination.scheduledTasks => 0.56,
      _ => 0.62,
    },
    onTap: widget.destinations[row.destination] == null
        ? null
        : () => _openDestination(row.destination),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final summary = session.summary;
      return StudioPageLoading(
        active: session.showHeaderLoading,
        label: session.explicitRefreshing
            ? 'Refreshing profile'
            : 'Loading profile',
        child: StudioRefresh(
          available: false,
          label: 'Refreshing profile',
          onRefresh: session.refresh,
          child: ListView(
          controller: _scrollController,
          key: PageStorageKey('admin-overview:${session.storageNamespace}'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            widget.selector,
            if (widget.metadata?.description?.trim() case final description?
                when description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  description,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 12),
            widget.search,
            if (widget.searchResults case final results?)
              results
            else ...[
              const SizedBox(height: 12),
              _group([_row(summary.rows[ProfileOverviewDestination.access]!)]),
              const SizedBox(height: 12),
              if (summary.operationalAttention.isNotEmpty) ...[
                _operationalBanner(context, summary.operationalAttention),
                const SizedBox(height: 16),
              ],
              _modelBrief(context, summary),
              _heading('Agent setup'),
              _group([
                _row(summary.rows[ProfileOverviewDestination.identity]!),
                _row(summary.rows[ProfileOverviewDestination.memory]!),
                _row(summary.rows[ProfileOverviewDestination.behavior]!),
              ]),
              _heading('Capabilities and automation'),
              _group([
                _row(summary.rows[ProfileOverviewDestination.skills]!),
                _row(summary.rows[ProfileOverviewDestination.plugins]!),
                _row(summary.rows[ProfileOverviewDestination.scheduledTasks]!),
              ]),
            ],
          ],
        ),
      ),
      );
    },
  );
}

class _OverviewPlaceholderLine extends StatelessWidget {
  const _OverviewPlaceholderLine({
    super.key,
    required this.style,
    required this.widthFactor,
    required this.semanticsLabel,
  });

  final TextStyle? style;
  final double widthFactor;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final fontSize =
        style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 14;
    final barHeight = (MediaQuery.textScalerOf(context).scale(fontSize) * 0.62)
        .clamp(10.0, 26.0);
    return Semantics(
      label: semanticsLabel,
      excludeSemantics: true,
      child: SizedBox(
        width: double.infinity,
        child: Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            // The real style's line box owns the placeholder's height across
            // normal and enlarged text scales so settlement never shifts rows.
            Visibility(
              visible: false,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Text('M', maxLines: 1, style: style),
            ),
            FractionallySizedBox(
              widthFactor: widthFactor,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.border.withValues(alpha: .45),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: SizedBox(width: double.infinity, height: barHeight),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact grouped rows keep changed observations visible without moving the
/// destination, and let task details and large text grow naturally.
class _ProfileOverviewRow extends StatefulWidget {
  const _ProfileOverviewRow({
    super.key,
    required this.title,
    required this.subtitle,
    this.attention,
    this.detail,
    this.icon,
    this.loading = false,
    this.placeholderKey,
    this.placeholderWidthFactor = 0.64,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String? attention;
  final String? detail;
  final IconData? icon;
  final bool loading;
  final Key? placeholderKey;
  final double placeholderWidthFactor;
  final VoidCallback? onTap;

  @override
  State<_ProfileOverviewRow> createState() => _ProfileOverviewRowState();
}

class _ProfileOverviewRowState extends State<_ProfileOverviewRow> {
  Timer? _timer;
  bool _changed = false;

  @override
  void didUpdateWidget(_ProfileOverviewRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.loading &&
        !widget.loading &&
        oldWidget.subtitle != widget.subtitle &&
        !oldWidget.subtitle.toLowerCase().contains('loading') &&
        !oldWidget.subtitle.contains('Schedules unavailable') &&
        !MediaQuery.disableAnimationsOf(context)) {
      _timer?.cancel();
      _changed = true;
      _timer = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _changed = false);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      animationDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      color: _changed ? theme.colorScheme.primaryContainer : Colors.transparent,
      child: StudioButtonPress(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          minTileHeight: 56,
          minVerticalPadding: 8,
          leading: widget.icon == null
              ? null
              : Icon(widget.icon, color: theme.colorScheme.primary),
          title: Text(
            widget.title,
            style: widget.icon == null
                ? theme.textTheme.titleSmall
                : theme.textTheme.titleMedium,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.attention case final attention?) ...[
                const SizedBox(height: 4),
                AdminAttention(attention),
                const SizedBox(height: 4),
              ],
              if (widget.detail case final detail?)
                Text(detail, style: theme.textTheme.bodySmall),
              if (widget.loading)
                _OverviewPlaceholderLine(
                  key: widget.placeholderKey,
                  style: theme.textTheme.bodySmall,
                  widthFactor: widget.placeholderWidthFactor,
                  semanticsLabel: widget.subtitle,
                )
              else
                Text(widget.subtitle, style: theme.textTheme.bodySmall),
            ],
          ),
          trailing: widget.onTap == null
              ? null
              : const Icon(Icons.chevron_right, size: 20),
          onTap: widget.onTap,
        ),
      ),
    );
  }
}
