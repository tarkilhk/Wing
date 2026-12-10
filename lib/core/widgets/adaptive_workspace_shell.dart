import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import 'app_drawer.dart';

/// One icon-only destination entry displayed inside [AdaptiveNavigationRail].
@immutable
class AdaptiveNavigationRailItem {
  const AdaptiveNavigationRailItem({
    required this.destination,
    required this.icon,
    required this.tooltip,
    this.showBadge = false,
    this.enabled = true,
  });

  factory AdaptiveNavigationRailItem.fromDestination(
    AppDestination destination, {
    bool showBadge = false,
    bool enabled = true,
  }) => AdaptiveNavigationRailItem(
    destination: destination,
    icon: destination.icon,
    tooltip: destination.label,
    showBadge: showBadge,
    enabled: enabled,
  );

  final AppDestination destination;
  final IconData icon;
  final String tooltip;
  final bool showBadge;
  final bool enabled;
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

/// Persistent 72dp vertical navigation rail for medium, expanded and wide
/// screens (tablets and Samsung DeX). All items are icon-only with tooltips and
/// 48dp touch targets, grouped with dividers matching [AppDrawer].
class AdaptiveNavigationRail extends StatelessWidget {
  const AdaptiveNavigationRail({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.leading,
    this.trailing,
    this.width = 72,
  });

  /// Builds the canonical rail item list mirroring [AppDrawer].
  static List<AdaptiveNavigationRailItem> defaultItems({
    bool hasConnection = true,
    Set<AppDestination> badgedDestinations = const {},
  }) => [
    for (final destination in AppDestination.values)
      AdaptiveNavigationRailItem.fromDestination(
        destination,
        showBadge: badgedDestinations.contains(destination),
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

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Material(
      color: tokens.raised,
      child: Container(
        width: width,
        decoration: BoxDecoration(
          border: Border(right: BorderSide(color: tokens.border)),
        ),
        child: SafeArea(
          right: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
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
                    children: [
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (leading != null) ...[
                            leading!,
                            const SizedBox(height: WingSpacing.md),
                          ],
                          for (var index = 0; index < items.length; index++) ...[
                            if (index > 0 &&
                                _destinationGroup(items[index].destination) !=
                                    _destinationGroup(
                                      items[index - 1].destination,
                                    ))
                              const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: WingSpacing.md,
                                  vertical: WingSpacing.sm,
                                ),
                                child: Divider(height: 1),
                              ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: WingSpacing.xs / 2,
                              ),
                              child: _RailItemButton(
                                item: items[index],
                                selected: items[index].destination == selected,
                                onPressed: items[index].enabled
                                    ? () => onSelected(items[index].destination)
                                    : null,
                              ),
                            ),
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
            },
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
    required this.onPressed,
  });

  final AdaptiveNavigationRailItem item;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final selectedContainer = theme.colorScheme.primaryContainer;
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
              if (item.showBadge)
                Positioned(
                  right: -3,
                  top: -3,
                  child: ExcludeSemantics(
                    child: Container(
                      key: ValueKey('rail-badge-${item.destination.name}'),
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: tokens.accent,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? selectedContainer : tokens.raised,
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

/// Adaptive multi-pane workspace shell supporting compact, medium, expanded and
/// wide breakpoints with zero-loss freeform resizing.
///
/// Both [masterPane] and [detailPane] stay mounted in stable keyed slots across
/// all breakpoint crossings, so active conversation state, scroll positions and
/// composer drafts survive freeform Samsung DeX resizing untouched.
class AdaptiveSplitWorkspace extends StatelessWidget {
  const AdaptiveSplitWorkspace({
    super.key,
    required this.layout,
    this.rail,
    required this.masterPane,
    this.detailPane,
    this.emptyDetailPane,
    this.inspectorPane,
    this.showingDetail = false,
    this.showInspector = false,
  });

  final WingWindowLayout layout;
  final Widget? rail;
  final Widget masterPane;
  final Widget? detailPane;
  final Widget? emptyDetailPane;
  final Widget? inspectorPane;
  final bool showingDetail;
  final bool showInspector;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final showRail = layout.showsRail && rail != null;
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

    return ColoredBox(
      color: tokens.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final totalWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : layout.width;
          final railWidth = showRail
              ? layout.railWidth.clamp(0.0, totalWidth)
              : 0.0;
          final remainingAfterRail = (totalWidth - railWidth).clamp(
            0.0,
            totalWidth,
          );
          final inspectorWidth = visibleInspector
              ? layout.inspectorPaneWidth.clamp(0.0, remainingAfterRail)
              : 0.0;
          final masterWidth = twoPane
              ? layout.masterPaneWidth.clamp(0.0, remainingAfterRail)
              : remainingAfterRail;
          final detailStart = twoPane ? railWidth + masterWidth : railWidth;
          final detailWidth = twoPane
              ? (totalWidth - railWidth - masterWidth - inspectorWidth).clamp(
                  0.0,
                  totalWidth,
                )
              : remainingAfterRail;

          return Stack(
            children: [
              if (showRail)
                PositionedDirectional(
                  key: const ValueKey('adaptive-rail-slot'),
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: railWidth,
                  child: rail!,
                ),
              PositionedDirectional(
                key: const ValueKey('adaptive-master-slot'),
                start: railWidth,
                top: 0,
                bottom: 0,
                width: masterWidth,
                child: Offstage(
                  offstage: !showMaster,
                  child: TickerMode(
                    enabled: showMaster,
                    child: FocusScope(
                      canRequestFocus: showMaster,
                      descendantsAreFocusable: showMaster,
                      descendantsAreTraversable: showMaster,
                      child: Container(
                        decoration: twoPane
                            ? BoxDecoration(
                                border: BorderDirectional(
                                  end: BorderSide(color: tokens.border),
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
                  key: const ValueKey('adaptive-detail-slot'),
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
                        descendantsAreFocusable: showDetail,
                        descendantsAreTraversable: showDetail,
                        child: detailPane!,
                      ),
                    ),
                  ),
                )
              else if (showEmptyDetail)
                PositionedDirectional(
                  key: const ValueKey('adaptive-empty-detail-slot'),
                  start: detailStart,
                  top: 0,
                  bottom: 0,
                  width: detailWidth,
                  child: emptyDetailPane ?? const SizedBox.shrink(),
                ),
              if (visibleInspector)
                PositionedDirectional(
                  key: const ValueKey('adaptive-inspector-slot'),
                  end: 0,
                  top: 0,
                  bottom: 0,
                  width: inspectorWidth,
                  child: Container(
                    decoration: BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(color: tokens.border),
                      ),
                    ),
                    child: inspectorPane!,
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
/// - `Escape`: [onEscape]
/// - `Ctrl+1..9` / `Cmd+1..9`: [onSelectDestinationIndex] (0-based index `0..8`)
class WingWorkspaceShortcuts extends StatelessWidget {
  const WingWorkspaceShortcuts({
    super.key,
    required this.child,
    this.onSearch,
    this.onNewChat,
    this.onToggleInspector,
    this.onEscape,
    this.onSelectDestinationIndex,
    this.focusNode,
    this.autofocus = false,
  });

  final Widget child;
  final VoidCallback? onSearch;
  final VoidCallback? onNewChat;
  final VoidCallback? onToggleInspector;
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
