import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/hermes_profile.dart';
import '../../models/profile_overview_summary.dart';
import '../../services/profile_overview_session.dart';
import '../../widgets/studio_error.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';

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

  Widget _connectionsHero(
    BuildContext context,
    ProfileOverviewSummary summary,
  ) {
    final row = summary.rows[ProfileOverviewDestination.access]!;
    final canOpen = widget.destinations[ProfileOverviewDestination.access] != null;
    return _ConnectionsHeroCard(
      key: const ValueKey('Connections'),
      subtitle: _text(row.summary),
      attention: row.attention,
      loading: row.loading,
      badges: summary.connectionBadges,
      onTap: canOpen
          ? () => _openDestination(ProfileOverviewDestination.access)
          : null,
    );
  }

  Widget _modelRow(BuildContext context, ProfileOverviewSummary summary) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final model = summary.modelTitle;
    final metadata = _text(summary.modelMetadata);
    final attention = summary.modelAttention;
    final modelStyle = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: tokens.onSurface,
    );
    final canOpen =
        widget.destinations[ProfileOverviewDestination.models] != null;
    return StudioButtonPress(
      child: InkWell(
        key: const ValueKey('Models and reasoning'),
        onTap: canOpen
            ? () => _openDestination(ProfileOverviewDestination.models)
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Models and reasoning',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 3),
                    if (summary.modelLoading)
                      StudioSkeletonLine(
                        key: const ValueKey('overview-model-title-placeholder'),
                        style: modelStyle,
                        widthFactor: 0.52,
                        semanticsLabel: model,
                      )
                    else
                      Text(model, style: modelStyle),
                    const SizedBox(height: 2),
                    if (summary.modelMetadataLoading)
                      StudioSkeletonLine(
                        key: const ValueKey(
                          'overview-model-metadata-placeholder',
                        ),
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
              if (canOpen) ...[
                const SizedBox(width: WingSpacing.sm),
                const Icon(Icons.chevron_right, size: 20),
              ],
            ],
          ),
        ),
      ),
    );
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
    title: row.destination.label,
    subtitle: _text(row.summary),
    loading: row.loading,
    placeholderKey: ValueKey(
      'overview-row-placeholder-${row.destination.name}',
    ),
    placeholderWidthFactor: switch (row.destination) {
      ProfileOverviewDestination.memory => 0.68,
      ProfileOverviewDestination.behavior => 0.64,
      ProfileOverviewDestination.skills => 0.74,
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
          enabled: !session.refreshing,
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
                _connectionsHero(context, summary),
                if (summary.operationalAttention.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _operationalBanner(context, summary.operationalAttention),
                ],
                _heading('Agent setup'),
                _group([
                  _modelRow(context, summary),
                  _row(summary.rows[ProfileOverviewDestination.identity]!),
                  _row(summary.rows[ProfileOverviewDestination.memory]!),
                  _row(summary.rows[ProfileOverviewDestination.behavior]!),
                ]),
                _heading('Capabilities'),
                _group([
                  _row(summary.rows[ProfileOverviewDestination.skills]!),
                  _row(summary.rows[ProfileOverviewDestination.plugins]!),
                ]),
              ],
            ],
          ),
        ),
      );
    },
  );
}

/// Prominent Connections showcase card at the top of Administration.
/// Reuses [ConnectionBrandMark] for real official brand vectors while keeping
/// stable loading geometry and Studio contrast in both themes and text scales.
class _ConnectionsHeroCard extends StatelessWidget {
  const _ConnectionsHeroCard({
    super.key,
    required this.subtitle,
    required this.badges,
    required this.loading,
    this.attention,
    this.onTap,
  });

  final String subtitle;
  final List<ProfileOverviewConnectionBadge> badges;
  final bool loading;
  final String? attention;
  final VoidCallback? onTap;

  static const double _badgeSize = 36;
  static const double _badgeGap = 8;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final dark = tokens.brightness == Brightness.dark;
    final baseSurface = Color.alphaBlend(
      tokens.accent.withValues(alpha: dark ? 0.11 : 0.07),
      tokens.raised,
    );
    final borderColor = Color.lerp(
      tokens.border,
      tokens.accent,
      dark ? 0.50 : 0.36,
    )!;
    final subtitleColor = Color.lerp(tokens.muted, tokens.onSurface, 0.25);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;

    return Material(
      color: baseSurface,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tokens.accent.withValues(alpha: dark ? 0.13 : 0.09),
              tokens.accent.withValues(alpha: 0.0),
            ],
          ),
        ),
        child: StudioButtonPress(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      ExcludeSemantics(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: tokens.accent.withValues(
                              alpha: dark ? 0.18 : 0.14,
                            ),
                            borderRadius: WingRadius.control,
                            border: Border.all(
                              color: tokens.accent.withValues(alpha: 0.32),
                            ),
                          ),
                          child: SizedBox.square(
                            dimension: 32,
                            child: Icon(
                              Icons.hub_outlined,
                              size: 18,
                              color: tokens.accent,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Connections',
                            maxLines: 1,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 20,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                              color: tokens.onSurface,
                            ),
                          ),
                        ),
                      ),
                      if (onTap != null) ...[
                        const SizedBox(width: WingSpacing.sm),
                        ExcludeSemantics(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: tokens.accent.withValues(
                                alpha: dark ? 0.18 : 0.13,
                              ),
                              borderRadius: WingRadius.control,
                            ),
                            child: SizedBox.square(
                              dimension: 28,
                              child: Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: tokens.accent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildShowcaseDock(
                    context,
                    tokens: tokens,
                    dark: dark,
                    largeText: largeText,
                  ),
                  const SizedBox(height: 10),
                  if (loading)
                    StudioSkeletonLine(
                      key: const ValueKey('overview-row-placeholder-access'),
                      style: theme.textTheme.bodySmall,
                      widthFactor: 0.72,
                      semanticsLabel: subtitle,
                    )
                  else
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: subtitleColor,
                      ),
                    ),
                  if (attention case final warning?) ...[
                    const SizedBox(height: 6),
                    AdminAttention(warning),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShowcaseDock(
    BuildContext context, {
    required WingTokens tokens,
    required bool dark,
    required bool largeText,
  }) {
    if (loading) {
      return ExcludeSemantics(
        child: SizedBox(
          height: _badgeSize,
          child: Row(
            children: [
              for (var i = 0; i < 4; i++) ...[
                if (i > 0) const SizedBox(width: _badgeGap),
                StudioSkeletonBar(
                  key: ValueKey('overview-connections-badge-placeholder-$i'),
                  width: _badgeSize,
                  height: _badgeSize,
                  radius: 10,
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (badges.isNotEmpty) {
      return ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 320.0;
            final maxSlots =
                ((maxWidth + _badgeGap) / (_badgeSize + _badgeGap))
                    .floor()
                    .clamp(3, 8);
            final hasOverflow = badges.length > maxSlots;
            final visibleCount = hasOverflow ? maxSlots - 1 : badges.length;
            final visible = badges.take(visibleCount).toList();
            final remaining = badges.length - visibleCount;
            return SizedBox(
              height: _badgeSize,
              child: Row(
                children: [
                  for (var i = 0; i < visible.length; i++) ...[
                    if (i > 0) const SizedBox(width: _badgeGap),
                    ConnectionBrandMark(
                      key: ValueKey(
                        'overview-connection-badge-${visible[i].kind.name}-${visible[i].id}',
                      ),
                      id: visible[i].id,
                      kind: visible[i].kind,
                      size: _badgeSize,
                    ),
                  ],
                  if (remaining > 0) ...[
                    const SizedBox(width: _badgeGap),
                    Container(
                      key: const ValueKey('overview-connection-badge-overflow'),
                      width: _badgeSize,
                      height: _badgeSize,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: tokens.accent.withValues(
                          alpha: dark ? 0.18 : 0.12,
                        ),
                        borderRadius: BorderRadius.circular(_badgeSize * 0.27),
                        border: Border.all(
                          color: tokens.accent.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '+$remaining',
                            maxLines: 1,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: tokens.accent,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      );
    }

    const categories = <(IconData, String)>[
      (Icons.auto_awesome_outlined, 'Providers'),
      (Icons.apps_outlined, 'Apps'),
      (Icons.send_outlined, 'Messaging'),
      (Icons.hub_outlined, 'MCP'),
    ];
    return ExcludeSemantics(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: largeText ? 0 : _badgeSize),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            key: const ValueKey('overview-connections-empty-categories'),
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (icon, label) in categories)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surface.withValues(alpha: dark ? 0.55 : 0.80),
                    borderRadius: WingRadius.control,
                    border: Border.all(
                      color: tokens.border.withValues(alpha: 0.85),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 14, color: tokens.accent),
                        const SizedBox(width: 5),
                        Text(
                          label,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: tokens.onSurface.withValues(alpha: 0.85),
                                fontWeight: FontWeight.w500,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact grouped rows keep changed observations visible without moving the
/// destination, and let enlarged text grow naturally.
class _ProfileOverviewRow extends StatefulWidget {
  const _ProfileOverviewRow({
    super.key,
    required this.title,
    required this.subtitle,
    this.attention,
    this.loading = false,
    this.placeholderKey,
    this.placeholderWidthFactor = 0.64,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String? attention;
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
          title: Text(widget.title, style: theme.textTheme.titleSmall),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.attention case final attention?) ...[
                const SizedBox(height: 4),
                AdminAttention(attention),
                const SizedBox(height: 4),
              ],
              if (widget.loading)
                StudioSkeletonLine(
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
