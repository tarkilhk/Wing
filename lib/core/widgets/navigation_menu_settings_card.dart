import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../models/navigation_menu_preferences.dart';
import '../services/app_preferences.dart';
import '../theme/wing_theme.dart';
import 'app_drawer.dart';
import 'compact_switch.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

/// Device-owned customization card for Wing's navigation drawer and rail.
///
/// Users show or hide optional sections and drag 48dp handles to reorder items
/// within each menu section (with keyboard Alt+Up/Down and TalkBack custom
/// actions, scroll-aware dragging, zero nested scrollables, and no arrow buttons).
/// Essential destinations (`Chats`, `Fleet`, `App settings`) remain pinned so
/// recovery is always one tap away.
class NavigationMenuSettingsCard extends StatelessWidget {
  const NavigationMenuSettingsCard({
    super.key,
    required this.state,
    required this.preferences,
  });

  final AppPreferencesState state;
  final AppPreferences preferences;

  static const _sections = [
    (0, 'Workspace'),
    (1, 'Wing'),
    (2, 'Server'),
  ];

  @override
  Widget build(BuildContext context) {
    final control = state.navigationMenu;
    final config = state.navigationMenuConfig;
    final enabled = !control.busy && control.choose != null;
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final byId = {for (final d in AppDestination.values) d.name: d};

    return Card(
      key: const ValueKey('navigation-menu-settings-card'),
      child: StudioLoadingRegion(
        available: !control.busy,
        busy: control.busy,
        label: 'Saving navigation menu',
        child: Padding(
          padding: const EdgeInsets.all(WingSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Navigation menu',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Show, hide or drag sections to arrange your menu. Notifications and deep links still open hidden sections.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  StudioButtonPress(
                    child: IconButton(
                      key: const ValueKey('menu-reset'),
                      tooltip: 'Reset navigation menu to defaults',
                      onPressed: enabled && !config.isDefault
                          ? () => control.choose!('')
                          : null,
                      icon: const Icon(Icons.restart_alt, size: 20),
                    ),
                  ),
                ],
              ),
              if (control.notice != null) ...[
                const SizedBox(height: WingSpacing.sm),
                StudioError(control.notice!),
              ],
              if (control.error != null) ...[
                const SizedBox(height: WingSpacing.sm),
                StudioError(control.error!),
              ],
              const SizedBox(height: WingSpacing.sm),
              for (final (sectionIndex, sectionTitle) in _sections) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    WingSpacing.xs,
                    WingSpacing.sm,
                    WingSpacing.xs,
                    WingSpacing.xs,
                  ),
                  child: Text(
                    sectionTitle,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                _SectionReorderColumn(
                  sectionIndex: sectionIndex,
                  destinations: [
                    for (final id in config.idsInSection(sectionIndex))
                      ?byId[id],
                  ],
                  config: config,
                  enabled: enabled,
                  onMove: (oldIndex, targetIndex) {
                    if (!enabled) return;
                    final next = config.moveInSection(
                      sectionIndex,
                      oldIndex,
                      targetIndex,
                    );
                    if (next != config) {
                      HapticFeedback.selectionClick();
                      control.choose!(next.encode());
                    }
                  },
                  onToggle: (destination, visible) {
                    if (!enabled) return;
                    final next = config.withVisible(destination.name, visible);
                    if (next != config) {
                      control.choose!(next.encode());
                    }
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuDragPayload {
  const _MenuDragPayload({required this.sectionIndex, required this.fromIndex});
  final int sectionIndex;
  final int fromIndex;
}

class _SectionReorderColumn extends StatelessWidget {
  const _SectionReorderColumn({
    required this.sectionIndex,
    required this.destinations,
    required this.config,
    required this.enabled,
    required this.onMove,
    required this.onToggle,
  });

  final int sectionIndex;
  final List<AppDestination> destinations;
  final NavigationMenuConfig config;
  final bool enabled;
  final void Function(int oldIndex, int targetIndex) onMove;
  final void Function(AppDestination destination, bool visible) onToggle;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return DecoratedBox(
      key: ValueKey('menu-section-list-$sectionIndex'),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: ClipRRect(
        borderRadius: WingRadius.control,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < destinations.length; index++)
              _DraggableMenuRow(
                key: ValueKey('menu-item-${destinations[index].name}'),
                sectionIndex: sectionIndex,
                index: index,
                sectionLength: destinations.length,
                destination: destinations[index],
                pinned: NavigationMenuConfig.isPinnedId(
                  destinations[index].name,
                ),
                visible: config.isVisible(destinations[index].name),
                enabled: enabled,
                showTopDivider: index > 0,
                tokens: tokens,
                theme: theme,
                onMove: onMove,
                onToggle: onToggle,
              ),
          ],
        ),
      ),
    );
  }
}

class _DraggableMenuRow extends StatelessWidget {
  const _DraggableMenuRow({
    super.key,
    required this.sectionIndex,
    required this.index,
    required this.sectionLength,
    required this.destination,
    required this.pinned,
    required this.visible,
    required this.enabled,
    required this.showTopDivider,
    required this.tokens,
    required this.theme,
    required this.onMove,
    required this.onToggle,
  });

  final int sectionIndex;
  final int index;
  final int sectionLength;
  final AppDestination destination;
  final bool pinned;
  final bool visible;
  final bool enabled;
  final bool showTopDivider;
  final WingTokens tokens;
  final ThemeData theme;
  final void Function(int oldIndex, int targetIndex) onMove;
  final void Function(AppDestination destination, bool visible) onToggle;

  void _autoScrollIfNearEdge(BuildContext context, Offset globalPosition) {
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return;
    final renderBox = scrollable.context.findRenderObject();
    if (renderBox is! RenderBox || !renderBox.hasSize) return;
    final topLeft = renderBox.localToGlobal(Offset.zero);
    final top = topLeft.dy;
    final bottom = top + renderBox.size.height;
    const edgeZone = 72.0;
    const step = 18.0;
    final position = scrollable.position;
    if (globalPosition.dy < top + edgeZone && position.pixels > position.minScrollExtent) {
      position.jumpTo((position.pixels - step).clamp(position.minScrollExtent, position.maxScrollExtent));
    } else if (globalPosition.dy > bottom - edgeZone && position.pixels < position.maxScrollExtent) {
      position.jumpTo((position.pixels + step).clamp(position.minScrollExtent, position.maxScrollExtent));
    }
  }

  @override
  Widget build(BuildContext context) {
    final canMoveUp = enabled && index > 0;
    final canMoveDown = enabled && index < sectionLength - 1;
    final customActions = <CustomSemanticsAction, VoidCallback>{
      if (canMoveUp)
        const CustomSemanticsAction(label: 'Move up'): () =>
            onMove(index, index - 1),
      if (canMoveDown)
        const CustomSemanticsAction(label: 'Move down'): () =>
            onMove(index, index + 1),
    };

    final handle = CallbackShortcuts(
      bindings: {
        if (canMoveUp)
          const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
              onMove(index, index - 1),
        if (canMoveDown)
          const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () =>
              onMove(index, index + 1),
      },
      child: Focus(
        canRequestFocus: enabled,
        child: Semantics(
          label: 'Drag to reorder ${destination.label}',
          hint: 'Use Alt+Up or Alt+Down to reorder with keyboard',
          customSemanticsActions: customActions,
          child: Tooltip(
            message: 'Drag to reorder ${destination.label}',
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                key: ValueKey('menu-drag-${destination.name}'),
                child: Icon(
                  Icons.drag_handle,
                  size: 20,
                  color: enabled
                      ? tokens.muted
                      : tokens.muted.withValues(alpha: 0.4),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final draggableHandle = enabled
        ? Draggable<_MenuDragPayload>(
            data: _MenuDragPayload(
              sectionIndex: sectionIndex,
              fromIndex: index,
            ),
            axis: Axis.vertical,
            onDragUpdate: (details) =>
                _autoScrollIfNearEdge(context, details.globalPosition),
            feedback: Material(
              elevation: 4,
              borderRadius: WingRadius.control,
              color: tokens.raised,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: WingSpacing.md,
                  vertical: WingSpacing.sm,
                ),
                decoration: BoxDecoration(
                  borderRadius: WingRadius.control,
                  border: Border.all(color: tokens.accent),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(destination.icon, size: 18, color: tokens.accent),
                    const SizedBox(width: WingSpacing.sm),
                    Text(
                      destination.label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.35, child: handle),
            child: handle,
          )
        : handle;

    return DragTarget<_MenuDragPayload>(
      onWillAcceptWithDetails: (details) =>
          enabled &&
          details.data.sectionIndex == sectionIndex &&
          details.data.fromIndex != index,
      onAcceptWithDetails: (details) => onMove(details.data.fromIndex, index),
      builder: (context, candidateData, rejectedData) {
        final hovered = candidateData.isNotEmpty;
        return Container(
          decoration: BoxDecoration(
            color: hovered
                ? tokens.accent.withValues(alpha: 0.10)
                : tokens.surface,
            border: hovered
                ? Border(top: BorderSide(color: tokens.accent, width: 2))
                : showTopDivider
                ? Border(top: BorderSide(color: tokens.border))
                : null,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: WingSpacing.xs,
              vertical: 2,
            ),
            child: Row(
              children: [
                draggableHandle,
                Icon(
                  destination.icon,
                  size: 20,
                  color: visible
                      ? tokens.onSurface
                      : tokens.muted.withValues(alpha: 0.55),
                ),
                const SizedBox(width: WingSpacing.sm),
                Expanded(
                  child: Text(
                    destination.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: visible
                          ? tokens.onSurface
                          : tokens.muted.withValues(alpha: 0.7),
                      fontWeight: visible ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ),
                if (pinned)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Tooltip(
                      message: 'Always visible in navigation menu',
                      child: Icon(
                        Icons.lock_outline,
                        key: ValueKey('menu-pinned-${destination.name}'),
                        size: 18,
                        color: tokens.muted,
                      ),
                    ),
                  )
                else
                  CompactSwitch(
                    key: ValueKey('menu-toggle-${destination.name}'),
                    value: visible,
                    onChanged: enabled
                        ? (value) => onToggle(destination, value)
                        : null,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
