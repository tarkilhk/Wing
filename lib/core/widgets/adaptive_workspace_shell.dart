import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import 'app_drawer.dart';
import 'wing_wordmark.dart';

/// Outer chassis surface shared by desktop-framed shells and rails.
Color _desktopChassisColor(WingTokens tokens) =>
    tokens.brightness == Brightness.dark
    ? Color.lerp(tokens.surface, Colors.black, 0.25)!
    : Color.lerp(tokens.surface, tokens.border, 0.30)!;

/// One destination entry displayed inside [AdaptiveNavigationRail].
@immutable
class AdaptiveNavigationRailItem {
  const AdaptiveNavigationRailItem({
    required this.destination,
    required this.icon,
    required this.tooltip,
    this.showBadge = false,
    this.badgeCount = 0,
    this.isAlert = false,
    this.enabled = true,
  });

  factory AdaptiveNavigationRailItem.fromDestination(
    AppDestination destination, {
    bool showBadge = false,
    int badgeCount = 0,
    bool isAlert = false,
    bool enabled = true,
  }) => AdaptiveNavigationRailItem(
    destination: destination,
    icon: destination.icon,
    tooltip: destination.label,
    showBadge: showBadge,
    badgeCount: badgeCount,
    isAlert: isAlert,
    enabled: enabled,
  );

  final AppDestination destination;
  final IconData icon;
  final String tooltip;
  final bool showBadge;
  final int badgeCount;
  final bool isAlert;
  final bool enabled;

  bool get hasBadge => showBadge || badgeCount > 0;
}

int _destinationGroup(AppDestination destination) => switch (destination) {
  AppDestination.chats ||
  AppDestination.activity ||
  AppDestination.library ||
  AppDestination.routines ||
  AppDestination.bots => 0,
  AppDestination.connections || AppDestination.settings => 1,
  AppDestination.administration ||
  AppDestination.health ||
  AppDestination.analytics => 2,
};

/// Persistent vertical navigation rail for medium, expanded and wide screens
/// (tablets, desktops and Samsung DeX).
///
/// Defaults to the compact 72dp icon-only rail (`expanded: false`). Setting
/// `expanded: true` widens the rail to [expandedWidth] (default 220dp) with
/// full-width labeled rows and optional numeric count pills.
class AdaptiveNavigationRail extends StatelessWidget {
  const AdaptiveNavigationRail({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.leading,
    this.trailing,
    this.width = 72,
    this.expanded = false,
    this.expandedWidth = 220,
    this.onToggleExpanded,
    this.onSearch,
    this.showBrandHeader = false,
    this.bottomPinUtilities = false,
    this.backgroundColor,
    this.showRightBorder = true,
  });

  /// Builds the canonical rail item list mirroring [AppDrawer].
  static List<AdaptiveNavigationRailItem> defaultItems({
    bool hasConnection = true,
    Set<AppDestination> badgedDestinations = const {},
    Map<AppDestination, int> badgeCounts = const {},
  }) => [
    for (final destination in AppDestination.values)
      AdaptiveNavigationRailItem.fromDestination(
        destination,
        showBadge: badgedDestinations.contains(destination),
        badgeCount: badgeCounts[destination] ?? 0,
        isAlert: destination == AppDestination.health,
        enabled:
            hasConnection ||
            destination == AppDestination.connections ||
            destination == AppDestination.settings,
      ),
  ];

  final List<AdaptiveNavigationRailItem> items;
  final AppDestination selected;
  final ValueChanged<AppDestination> onSelected;
  final Widget? leading;
  final Widget? trailing;
  final double width;
  final bool expanded;
  final double expandedWidth;
  final VoidCallback? onToggleExpanded;
  final VoidCallback? onSearch;
  final bool showBrandHeader;
  final bool bottomPinUtilities;
  final Color? backgroundColor;
  final bool showRightBorder;

  bool get _hasHeader =>
      showBrandHeader ||
      onToggleExpanded != null ||
      (expanded && onSearch != null);

  Widget _buildHeader(BuildContext context) {
    final tokens = WingTokens.of(context);
    final toggleButton = onToggleExpanded == null
        ? null
        : StudioButtonPress(
            child: IconButton(
              key: const ValueKey('rail-toggle-expanded'),
              tooltip: expanded ? 'Collapse navigation' : 'Expand navigation',
              onPressed: onToggleExpanded,
              style: IconButton.styleFrom(
                minimumSize: const Size(48, 48),
                fixedSize: const Size(48, 48),
                foregroundColor: tokens.muted,
                shape: const RoundedRectangleBorder(
                  borderRadius: WingRadius.control,
                ),
              ),
              icon: Icon(
                expanded ? Icons.menu_open : Icons.view_sidebar_outlined,
                size: 20,
              ),
            ),
          );

    if (!expanded) {
      return Padding(
        padding: const EdgeInsets.only(bottom: WingSpacing.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showBrandHeader)
              const Padding(
                padding: EdgeInsets.only(bottom: WingSpacing.sm),
                child: WingFeathers(width: 26),
              ),
            ?toggleButton,
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WingSpacing.md,
        WingSpacing.xs,
        WingSpacing.xs,
        WingSpacing.sm,
      ),
      child: Row(
        children: [
          if (showBrandHeader) const WingWordmark(width: 68),
          const Spacer(),
          if (onSearch != null)
            StudioButtonPress(
              child: IconButton(
                key: const ValueKey('rail-search'),
                tooltip: 'Search workspace',
                onPressed: onSearch,
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  fixedSize: const Size(48, 48),
                  foregroundColor: tokens.muted,
                  shape: const RoundedRectangleBorder(
                    borderRadius: WingRadius.control,
                  ),
                ),
                icon: const Icon(Icons.search, size: 20),
              ),
            ),
          ?toggleButton,
        ],
      ),
    );
  }

  Widget _buildItem(AdaptiveNavigationRailItem item, Color surfaceColor) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: expanded ? WingSpacing.sm : 0,
        vertical: WingSpacing.xs / 2,
      ),
      child: expanded
          ? _ExpandedRailItemRow(
              item: item,
              selected: item.destination == selected,
              onPressed: item.enabled
                  ? () => onSelected(item.destination)
                  : null,
            )
          : _RailItemButton(
              item: item,
              selected: item.destination == selected,
              surfaceColor: surfaceColor,
              onPressed: item.enabled
                  ? () => onSelected(item.destination)
                  : null,
            ),
    );
  }

  Widget _buildBottomPinnedBody(
    BuildContext context,
    BoxConstraints constraints,
    Color surfaceColor,
  ) {
    final primaryItems = [
      for (final item in items)
        if (_destinationGroup(item.destination) == 0) item,
    ];
    final utilityItems = [
      for (final item in items)
        if (_destinationGroup(item.destination) != 0) item,
    ];
    final maxUtilityHeight = constraints.maxHeight.isFinite
        ? (constraints.maxHeight * 0.52).clamp(0.0, double.infinity)
        : double.infinity;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WingSpacing.sm),
      child: Column(
        crossAxisAlignment: expanded
            ? CrossAxisAlignment.stretch
            : CrossAxisAlignment.center,
        children: [
          if (_hasHeader) _buildHeader(context),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: WingSpacing.sm),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: expanded
                    ? CrossAxisAlignment.stretch
                    : CrossAxisAlignment.center,
                children: [
                  if (leading != null) ...[
                    leading!,
                    const SizedBox(height: WingSpacing.md),
                  ],
                  for (final item in primaryItems)
                    _buildItem(item, surfaceColor),
                ],
              ),
            ),
          ),
          if (utilityItems.isNotEmpty) ...[
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: expanded ? WingSpacing.sm : WingSpacing.md,
                vertical: WingSpacing.xs,
              ),
              child: const Divider(height: 1),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxUtilityHeight),
              child: SingleChildScrollView(
                key: const ValueKey('rail-utility-group'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: expanded
                      ? CrossAxisAlignment.stretch
                      : CrossAxisAlignment.center,
                  children: [
                    for (final item in utilityItems)
                      _buildItem(item, surfaceColor),
                  ],
                ),
              ),
            ),
          ],
          if (trailing != null)
            Padding(
              padding: const EdgeInsets.only(top: WingSpacing.sm),
              child: trailing!,
            ),
        ],
      ),
    );
  }

  Widget _buildGroupedBody(
    BuildContext context,
    BoxConstraints constraints,
    Color surfaceColor,
  ) {
    final minHeight = constraints.maxHeight.isFinite
        ? (constraints.maxHeight - WingSpacing.md * 2).clamp(
            0.0,
            double.infinity,
          )
        : 0.0;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: WingSpacing.md),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: expanded
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.center,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: expanded
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.center,
              children: [
                if (_hasHeader) _buildHeader(context),
                if (leading != null) ...[
                  leading!,
                  const SizedBox(height: WingSpacing.md),
                ],
                for (var index = 0; index < items.length; index++) ...[
                  if (index > 0 &&
                      _destinationGroup(items[index].destination) !=
                          _destinationGroup(items[index - 1].destination))
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: expanded ? WingSpacing.sm : WingSpacing.md,
                        vertical: WingSpacing.sm,
                      ),
                      child: const Divider(height: 1),
                    ),
                  _buildItem(items[index], surfaceColor),
                ],
              ],
            ),
            if (trailing != null)
              Padding(
                padding: const EdgeInsets.only(top: WingSpacing.md),
                child: trailing!,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final effectiveWidth = expanded ? expandedWidth : width;
    final effectiveBackground = backgroundColor ?? tokens.raised;

    return Material(
      color: effectiveBackground,
      child: Container(
        width: effectiveWidth,
        decoration: showRightBorder
            ? BoxDecoration(
                border: Border(right: BorderSide(color: tokens.border)),
              )
            : null,
        child: SafeArea(
          right: false,
          child: LayoutBuilder(
            builder: (context, constraints) => bottomPinUtilities
                ? _buildBottomPinnedBody(
                    context,
                    constraints,
                    effectiveBackground,
                  )
                : _buildGroupedBody(context, constraints, effectiveBackground),
          ),
        ),
      ),
    );
  }
}

class _RailItemButton extends StatelessWidget {
  const _RailItemButton({
    required this.item,
    required this.selected,
    required this.surfaceColor,
    required this.onPressed,
  });

  final AdaptiveNavigationRailItem item;
  final bool selected;
  final Color surfaceColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final selectedContainer = theme.colorScheme.primaryContainer;
    final badgeColor = item.isAlert ? tokens.warning : tokens.accent;
    final foregroundColor = !item.enabled
        ? tokens.muted.withValues(alpha: .45)
        : selected
        ? tokens.accent
        : tokens.muted;

    return Semantics(
      selected: selected,
      child: StudioButtonPress(
        child: IconButton(
          key: ValueKey('rail-${item.destination.name}'),
          tooltip: item.tooltip,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            fixedSize: const Size(48, 48),
            backgroundColor: selected ? selectedContainer : Colors.transparent,
            foregroundColor: foregroundColor,
            disabledForegroundColor: tokens.muted.withValues(alpha: .45),
            shape: const RoundedRectangleBorder(
              borderRadius: WingRadius.control,
            ),
          ),
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(item.icon, size: 22),
              if (item.hasBadge)
                Positioned(
                  right: -3,
                  top: -3,
                  child: ExcludeSemantics(
                    child: Container(
                      key: ValueKey('rail-badge-${item.destination.name}'),
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: badgeColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? selectedContainer : surfaceColor,
                          width: 1.5,
                        ),
                      ),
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

class _ExpandedRailItemRow extends StatelessWidget {
  const _ExpandedRailItemRow({
    required this.item,
    required this.selected,
    required this.onPressed,
  });

  final AdaptiveNavigationRailItem item;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
    final selectedContainer = theme.colorScheme.primaryContainer;
    final badgeColor = item.isAlert ? tokens.warning : tokens.accent;
    final iconColor = !item.enabled
        ? tokens.muted.withValues(alpha: .45)
        : selected
        ? tokens.accent
        : tokens.muted;
    final labelColor = !item.enabled
        ? tokens.muted.withValues(alpha: .45)
        : selected
        ? tokens.onSurface
        : tokens.onSurface.withValues(alpha: .80);

    final badgeText = item.badgeCount > 99 ? '99+' : '${item.badgeCount}';
    final semanticLabel = item.badgeCount > 0
        ? '${item.tooltip}, ${item.badgeCount} ${item.isAlert ? 'alerts' : 'unread'}'
        : item.tooltip;

    Widget? trailingBadge;
    if (item.badgeCount > 0) {
      trailingBadge = ExcludeSemantics(
        child: Container(
          key: ValueKey('rail-badge-${item.destination.name}'),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
          ),
          child: Text(
            badgeText,
            style: theme.textTheme.labelSmall?.copyWith(
              color: badgeColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    } else if (item.showBadge) {
      trailingBadge = ExcludeSemantics(
        child: Container(
          key: ValueKey('rail-badge-${item.destination.name}'),
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: badgeColor, shape: BoxShape.circle),
        ),
      );
    }

    return Semantics(
      selected: selected,
      button: true,
      enabled: item.enabled,
      label: semanticLabel,
      child: Material(
        color: selected ? selectedContainer : Colors.transparent,
        borderRadius: WingRadius.control,
        clipBehavior: Clip.antiAlias,
        child: StudioButtonPress(
          child: InkWell(
            key: ValueKey('rail-${item.destination.name}'),
            onTap: onPressed,
            borderRadius: WingRadius.control,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: WingSpacing.xs,
                ),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: Icon(item.icon, size: 20, color: iconColor),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ExcludeSemantics(
                        child: Text(
                          item.tooltip,
                          maxLines: largeText ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13.5,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: labelColor,
                          ),
                        ),
                      ),
                    ),
                    if (trailingBadge != null) ...[
                      const SizedBox(width: WingSpacing.xs),
                      trailingBadge,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Framed desktop outer shell placing an optional navigation [rail] on a darker
/// outer chassis, with [child] inside a bordered rounded workspace canvas and
/// an optional slim 28dp bottom [statusStrip].
///
/// On compact phone viewports (`!layout.showsRail`), renders [child] directly
/// with zero framing overhead.
class AdaptiveDesktopFrame extends StatelessWidget {
  const AdaptiveDesktopFrame({
    super.key,
    required this.layout,
    this.rail,
    this.railWidth,
    required this.child,
    this.statusStrip,
  });

  final WingWindowLayout layout;
  final Widget? rail;
  final double? railWidth;
  final Widget child;
  final Widget? statusStrip;

  @override
  Widget build(BuildContext context) {
    if (!layout.showsRail) return child;
    final tokens = WingTokens.of(context);
    final chassisColor = _desktopChassisColor(tokens);

    return ColoredBox(
      key: const ValueKey('adaptive-desktop-chassis'),
      color: chassisColor,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rail != null)
            if (railWidth != null)
              SizedBox(width: railWidth, child: rail!)
            else
              rail!,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    key: const ValueKey('adaptive-desktop-canvas'),
                    margin: EdgeInsets.fromLTRB(
                      rail != null ? 0 : 8,
                      8,
                      8,
                      statusStrip == null ? 8 : 0,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: tokens.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: MediaQuery.removePadding(
                      context: context,
                      removeBottom: statusStrip != null,
                      child: child,
                    ),
                  ),
                ),
                if (statusStrip != null)
                  ConstrainedBox(
                    key: const ValueKey('adaptive-desktop-status-strip'),
                    constraints: const BoxConstraints(minHeight: 28),
                    child: statusStrip!,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Slim presentation-only status strip displayed along the bottom edge of
/// [AdaptiveDesktopFrame] or a framed [AdaptiveSplitWorkspace].
class AdaptiveDesktopStatusStrip extends StatelessWidget {
  const AdaptiveDesktopStatusStrip({
    super.key,
    required this.statusLabel,
    this.statusColor,
    this.scopeLabel,
    this.metadataTags = const [],
    this.onTapStatus,
  });

  final String statusLabel;
  final Color? statusColor;
  final String? scopeLabel;
  final List<String> metadataTags;
  final VoidCallback? onTapStatus;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final dotColor = statusColor ?? tokens.success;
    final cleanScope = scopeLabel?.trim();
    final visibleTags = [
      for (final tag in metadataTags)
        if (tag.trim().isNotEmpty) tag.trim(),
    ];
    final labelStyle = tokens.typography.label.copyWith(
      fontSize: 11,
      color: tokens.muted,
      fontWeight: FontWeight.w500,
    );
    final monoStyle = tokens.typography.mono.copyWith(
      fontSize: 11,
      color: tokens.muted,
    );

    final leadingContent = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Container(
            key: const ValueKey('status-strip-dot'),
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            statusLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: labelStyle,
          ),
        ),
        if (cleanScope != null && cleanScope.isNotEmpty) ...[
          Text(' · ', style: labelStyle),
          Flexible(
            child: Text(
              cleanScope,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelStyle,
            ),
          ),
        ],
      ],
    );

    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: WingSpacing.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(
            children: [
              Flexible(
                flex: 3,
                child: onTapStatus != null
                    ? StudioButtonPress(
                        child: InkWell(
                          onTap: onTapStatus,
                          borderRadius: WingRadius.control,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: WingSpacing.xs,
                              vertical: 4,
                            ),
                            child: leadingContent,
                          ),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.xs,
                        ),
                        child: leadingContent,
                      ),
              ),
              if (visibleTags.isNotEmpty) ...[
                const SizedBox(width: WingSpacing.sm),
                Flexible(
                  flex: 2,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text(
                      visibleTags.join(' · '),
                      key: const ValueKey('status-strip-metadata'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: monoStyle,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Adaptive multi-pane workspace shell supporting compact, medium, expanded and
/// wide breakpoints with zero-loss freeform resizing.
///
/// Both [masterPane] and [detailPane] stay mounted in stable keyed slots across
/// all breakpoint crossings (including when [framed] is enabled), so active
/// conversation state, scroll positions and composer drafts survive freeform
/// Samsung DeX resizing untouched.
class AdaptiveSplitWorkspace extends StatelessWidget {
  const AdaptiveSplitWorkspace({
    super.key,
    required this.layout,
    this.rail,
    this.railWidth,
    required this.masterPane,
    this.detailPane,
    this.emptyDetailPane,
    this.inspectorPane,
    this.showingDetail = false,
    this.showInspector = false,
    this.framed = false,
    this.statusStrip,
  });

  final WingWindowLayout layout;
  final Widget? rail;
  final double? railWidth;
  final Widget masterPane;
  final Widget? detailPane;
  final Widget? emptyDetailPane;
  final Widget? inspectorPane;
  final bool showingDetail;
  final bool showInspector;
  final bool framed;
  final Widget? statusStrip;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final showRail = layout.showsRail && rail != null;
    final isFramedDesktop = framed && showRail;
    final effectiveStatusStrip = isFramedDesktop ? statusStrip : null;
    final hasDetail = detailPane != null;
    final twoPane = layout.isTwoPane;
    final showMaster = twoPane || !showingDetail || !hasDetail;
    final showDetail = hasDetail && (twoPane || showingDetail);
    final showEmptyDetail = twoPane && !hasDetail;
    final visibleInspector =
        layout.supportsInspector &&
        showInspector &&
        hasDetail &&
        inspectorPane != null;

    final chassisColor = _desktopChassisColor(tokens);
    final canvasMargin = isFramedDesktop
        ? EdgeInsets.fromLTRB(0, 8, 8, effectiveStatusStrip == null ? 8 : 0)
        : EdgeInsets.zero;
    final canvasRadius = isFramedDesktop
        ? BorderRadius.circular(10)
        : BorderRadius.zero;

    return ColoredBox(
      color: isFramedDesktop ? chassisColor : tokens.surface,
      child: LayoutBuilder(
        builder: (context, outerConstraints) {
          final totalWidth = outerConstraints.maxWidth.isFinite
              ? outerConstraints.maxWidth
              : layout.width;
          final effectiveRailWidth = showRail
              ? (railWidth ?? layout.railWidth).clamp(0.0, totalWidth)
              : 0.0;

          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showRail)
                SizedBox(
                  key: const ValueKey('adaptive-rail-slot'),
                  width: effectiveRailWidth,
                  child: rail!,
                ),
              Expanded(
                key: const ValueKey('adaptive-workspace-canvas-column'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Padding(
                        key: const ValueKey('adaptive-workspace-canvas'),
                        padding: canvasMargin,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: tokens.surface,
                            borderRadius: canvasRadius,
                          ),
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              borderRadius: canvasRadius,
                              border: isFramedDesktop
                                  ? Border.all(color: tokens.border)
                                  : null,
                            ),
                            child: ClipRRect(
                              borderRadius: canvasRadius,
                              clipBehavior: isFramedDesktop
                                  ? Clip.antiAlias
                                  : Clip.none,
                              child: MediaQuery.removePadding(
                                context: context,
                                removeBottom: effectiveStatusStrip != null,
                                child: Material(
                                  type: MaterialType.transparency,
                                  child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      final canvasWidth =
                                          constraints.maxWidth.isFinite
                                          ? constraints.maxWidth
                                          : (totalWidth - effectiveRailWidth)
                                                .clamp(0.0, totalWidth);
                                      final inspectorWidth = visibleInspector
                                          ? layout.inspectorPaneWidth.clamp(
                                              0.0,
                                              canvasWidth,
                                            )
                                          : 0.0;
                                      final masterWidth = twoPane
                                          ? layout.masterPaneWidth.clamp(
                                              0.0,
                                              canvasWidth,
                                            )
                                          : canvasWidth;
                                      final detailStart = twoPane
                                          ? masterWidth
                                          : 0.0;
                                      final detailWidth = twoPane
                                          ? (canvasWidth -
                                                    masterWidth -
                                                    inspectorWidth)
                                                .clamp(0.0, canvasWidth)
                                          : canvasWidth;

                                      return Stack(
                                        children: [
                                          PositionedDirectional(
                                            key: const ValueKey(
                                              'adaptive-master-slot',
                                            ),
                                            start: 0,
                                            top: 0,
                                            bottom: 0,
                                            width: masterWidth,
                                            child: Offstage(
                                              offstage: !showMaster,
                                              child: TickerMode(
                                                enabled: showMaster,
                                                child: FocusScope(
                                                  canRequestFocus: showMaster,
                                                  descendantsAreFocusable:
                                                      showMaster,
                                                  descendantsAreTraversable:
                                                      showMaster,
                                                  child: Container(
                                                    decoration: twoPane
                                                        ? BoxDecoration(
                                                            border:
                                                                BorderDirectional(
                                                                  end: BorderSide(
                                                                    color: tokens
                                                                        .border,
                                                                  ),
                                                                ),
                                                          )
                                                        : null,
                                                    child: masterPane,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          if (hasDetail)
                                            PositionedDirectional(
                                              key: const ValueKey(
                                                'adaptive-detail-slot',
                                              ),
                                              start: detailStart,
                                              top: 0,
                                              bottom: 0,
                                              width: detailWidth,
                                              child: Offstage(
                                                offstage: !showDetail,
                                                child: TickerMode(
                                                  enabled: showDetail,
                                                  child: FocusScope(
                                                    canRequestFocus: showDetail,
                                                    descendantsAreFocusable:
                                                        showDetail,
                                                    descendantsAreTraversable:
                                                        showDetail,
                                                    child: detailPane!,
                                                  ),
                                                ),
                                              ),
                                            )
                                          else if (showEmptyDetail)
                                            PositionedDirectional(
                                              key: const ValueKey(
                                                'adaptive-empty-detail-slot',
                                              ),
                                              start: detailStart,
                                              top: 0,
                                              bottom: 0,
                                              width: detailWidth,
                                              child:
                                                  emptyDetailPane ??
                                                  const SizedBox.shrink(),
                                            ),
                                          if (visibleInspector)
                                            PositionedDirectional(
                                              key: const ValueKey(
                                                'adaptive-inspector-slot',
                                              ),
                                              end: 0,
                                              top: 0,
                                              bottom: 0,
                                              width: inspectorWidth,
                                              child: Container(
                                                decoration: BoxDecoration(
                                                  border: BorderDirectional(
                                                    start: BorderSide(
                                                      color: tokens.border,
                                                    ),
                                                  ),
                                                ),
                                                child: inspectorPane!,
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (effectiveStatusStrip != null)
                      ConstrainedBox(
                        key: const ValueKey('adaptive-desktop-status-strip'),
                        constraints: const BoxConstraints(minHeight: 28),
                        child: effectiveStatusStrip,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Returns `true` only when [event] is a hardware `Ctrl+Enter` or `Cmd+Enter`
/// key-down press. Plain `Enter` always returns `false` so physical keyboards
/// insert a newline by default.
bool isHardwareSendShortcut(KeyEvent event) {
  if (event is! KeyDownEvent) return false;
  final key = event.logicalKey;
  if (key != LogicalKeyboardKey.enter &&
      key != LogicalKeyboardKey.numpadEnter) {
    return false;
  }
  final keyboard = HardwareKeyboard.instance;
  final hasPrimaryModifier =
      keyboard.isControlPressed || keyboard.isMetaPressed;
  return hasPrimaryModifier &&
      !keyboard.isAltPressed &&
      !keyboard.isShiftPressed;
}

class _SearchWorkspaceIntent extends Intent {
  const _SearchWorkspaceIntent();
}

class _NewChatWorkspaceIntent extends Intent {
  const _NewChatWorkspaceIntent();
}

class _ToggleInspectorWorkspaceIntent extends Intent {
  const _ToggleInspectorWorkspaceIntent();
}

class _ToggleRailWorkspaceIntent extends Intent {
  const _ToggleRailWorkspaceIntent();
}

class _EscapeWorkspaceIntent extends Intent {
  const _EscapeWorkspaceIntent();
}

class _SelectDestinationWorkspaceIntent extends Intent {
  const _SelectDestinationWorkspaceIntent(this.index);

  final int index;
}

class _GuardedCallbackAction<T extends Intent> extends Action<T> {
  _GuardedCallbackAction(this.callback);

  final void Function(T intent)? callback;

  @override
  bool isEnabled(T intent) => callback != null;

  @override
  Object? invoke(T intent) {
    callback?.call(intent);
    return null;
  }
}

/// Hardware keyboard shortcuts wrapper for the Wing workspace.
///
/// Bindings:
/// - `Ctrl+K` / `Cmd+K`: [onSearch]
/// - `Ctrl+N` / `Cmd+N`: [onNewChat]
/// - `Ctrl+.` / `Cmd+.`: [onToggleInspector]
/// - `Ctrl+B` / `Cmd+B`: [onToggleRail]
/// - `Escape`: [onEscape]
/// - `Ctrl+1..9` / `Cmd+1..9`: [onSelectDestinationIndex] (0-based index `0..8`)
class WingWorkspaceShortcuts extends StatelessWidget {
  const WingWorkspaceShortcuts({
    super.key,
    required this.child,
    this.onSearch,
    this.onNewChat,
    this.onToggleInspector,
    this.onToggleRail,
    this.onEscape,
    this.onSelectDestinationIndex,
    this.focusNode,
    this.autofocus = false,
  });

  final Widget child;
  final VoidCallback? onSearch;
  final VoidCallback? onNewChat;
  final VoidCallback? onToggleInspector;
  final VoidCallback? onToggleRail;
  final VoidCallback? onEscape;

  /// Called with a 0-based destination index (`0` for `Ctrl/Cmd+1` through `8`
  /// for `Ctrl/Cmd+9`).
  final ValueChanged<int>? onSelectDestinationIndex;

  final FocusNode? focusNode;
  final bool autofocus;

  static final Map<ShortcutActivator, Intent> _shortcuts = {
    const SingleActivator(
      LogicalKeyboardKey.keyK,
      control: true,
      includeRepeats: false,
    ): const _SearchWorkspaceIntent(),
    const SingleActivator(
      LogicalKeyboardKey.keyK,
      meta: true,
      includeRepeats: false,
    ): const _SearchWorkspaceIntent(),
    const SingleActivator(
      LogicalKeyboardKey.keyN,
      control: true,
      includeRepeats: false,
    ): const _NewChatWorkspaceIntent(),
    const SingleActivator(
      LogicalKeyboardKey.keyN,
      meta: true,
      includeRepeats: false,
    ): const _NewChatWorkspaceIntent(),
    const SingleActivator(
      LogicalKeyboardKey.period,
      control: true,
      includeRepeats: false,
    ): const _ToggleInspectorWorkspaceIntent(),
    const SingleActivator(
      LogicalKeyboardKey.period,
      meta: true,
      includeRepeats: false,
    ): const _ToggleInspectorWorkspaceIntent(),
    const SingleActivator(
      LogicalKeyboardKey.keyB,
      control: true,
      includeRepeats: false,
    ): const _ToggleRailWorkspaceIntent(),
    const SingleActivator(
      LogicalKeyboardKey.keyB,
      meta: true,
      includeRepeats: false,
    ): const _ToggleRailWorkspaceIntent(),
    const SingleActivator(
      LogicalKeyboardKey.escape,
      includeRepeats: false,
    ): const _EscapeWorkspaceIntent(),
    for (var i = 0; i < _digitKeys.length; i++) ...{
      SingleActivator(
        _digitKeys[i],
        control: true,
        includeRepeats: false,
      ): _SelectDestinationWorkspaceIntent(i),
      SingleActivator(
        _digitKeys[i],
        meta: true,
        includeRepeats: false,
      ): _SelectDestinationWorkspaceIntent(i),
    },
  };

  static const List<LogicalKeyboardKey> _digitKeys = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  @override
  Widget build(BuildContext context) {
    final content = focusNode != null || autofocus
        ? Focus(focusNode: focusNode, autofocus: autofocus, child: child)
        : child;
    return Shortcuts(
      shortcuts: _shortcuts,
      child: Actions(
        actions: <Type, Action<Intent>>{
          _SearchWorkspaceIntent: _GuardedCallbackAction<_SearchWorkspaceIntent>(
            onSearch == null ? null : (_) => onSearch!(),
          ),
          _NewChatWorkspaceIntent:
              _GuardedCallbackAction<_NewChatWorkspaceIntent>(
                onNewChat == null ? null : (_) => onNewChat!(),
              ),
          _ToggleInspectorWorkspaceIntent:
              _GuardedCallbackAction<_ToggleInspectorWorkspaceIntent>(
                onToggleInspector == null ? null : (_) => onToggleInspector!(),
              ),
          _ToggleRailWorkspaceIntent:
              _GuardedCallbackAction<_ToggleRailWorkspaceIntent>(
                onToggleRail == null ? null : (_) => onToggleRail!(),
              ),
          _EscapeWorkspaceIntent: _GuardedCallbackAction<_EscapeWorkspaceIntent>(
            onEscape == null ? null : (_) => onEscape!(),
          ),
          _SelectDestinationWorkspaceIntent:
              _GuardedCallbackAction<_SelectDestinationWorkspaceIntent>(
                onSelectDestinationIndex == null
                    ? null
                    : (intent) => onSelectDestinationIndex!(intent.index),
              ),
        },
        child: content,
      ),
    );
  }
}
