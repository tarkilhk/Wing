import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/wing_theme.dart';

/// Optional coordinator letting an outer shell (such as [ProfileWorkspaceScreen])
/// intercept Android Back while the speed-dial is open without also triggering
/// drawer open in the same gesture.
class BotsSpeedDialController extends ChangeNotifier {
  bool _open = false;
  VoidCallback? _closeHandler;

  bool get isOpen => _open;

  void _attach(VoidCallback closeHandler) {
    _closeHandler = closeHandler;
  }

  void _detach(VoidCallback closeHandler) {
    if (identical(_closeHandler, closeHandler)) {
      _closeHandler = null;
      if (_open) {
        _open = false;
        notifyListeners();
      }
    }
  }

  void _setOpen(bool value) {
    if (_open == value) return;
    _open = value;
    notifyListeners();
  }

  void close() {
    if (!_open) return;
    _closeHandler?.call();
  }
}

/// One action revealed by [BotsSpeedDialOverlay].
@immutable
class BotsSpeedDialAction {
  const BotsSpeedDialAction({
    required this.key,
    required this.label,
    required this.tooltip,
    required this.icon,
    required this.onSelected,
    this.highlighted = false,
  });

  final Key key;
  final String label;
  final String tooltip;
  final IconData icon;
  final VoidCallback? onSelected;
  final bool highlighted;

  bool get enabled => onSelected != null;
}

/// Studio `+` FAB supporting both tap-to-expand and continuous press-and-drag-up
/// selection (matching Wing's hold-and-slide attachment gesture).
///
/// Renders as a [Stack] overlay host so the scrim and stacked action pills never
/// clip and dismiss cleanly on scrim tap or Back. Hit-tests real rendered row
/// bounds during drag so overshooting above the top item cancels cleanly.
class BotsSpeedDialOverlay extends StatefulWidget {
  const BotsSpeedDialOverlay({
    super.key,
    required this.child,
    required this.actions,
    this.controller,
    this.fabKey = const ValueKey('bots-create'),
    this.fabTooltip = 'Add agent, remote agent or marketplace agent',
    this.enabled = true,
  });

  final Widget child;
  final List<BotsSpeedDialAction> actions;
  final BotsSpeedDialController? controller;
  final Key fabKey;
  final String fabTooltip;
  final bool enabled;

  @override
  State<BotsSpeedDialOverlay> createState() => _BotsSpeedDialOverlayState();
}

class _BotsSpeedDialOverlayState extends State<BotsSpeedDialOverlay> {
  final List<GlobalKey> _rowKeys = [];
  bool _open = false;
  bool _dragging = false;
  int? _hoveredIndex;

  @override
  void initState() {
    super.initState();
    _syncRowKeys();
    widget.controller?._attach(_close);
  }

  @override
  void didUpdateWidget(BotsSpeedDialOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.actions.length != widget.actions.length) {
      _syncRowKeys();
    }
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller?._detach(_close);
      widget.controller?._attach(_close);
      widget.controller?._setOpen(_open);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(_close);
    super.dispose();
  }

  void _syncRowKeys() {
    while (_rowKeys.length < widget.actions.length) {
      _rowKeys.add(GlobalKey());
    }
    if (_rowKeys.length > widget.actions.length) {
      _rowKeys.removeRange(widget.actions.length, _rowKeys.length);
    }
  }

  void _setOpenState(bool nextOpen, {bool? dragging, int? hoveredIndex}) {
    setState(() {
      _open = nextOpen;
      if (dragging != null) _dragging = dragging;
      _hoveredIndex = hoveredIndex;
    });
    widget.controller?._setOpen(nextOpen);
  }

  void _close() {
    if (!_open && !_dragging) return;
    _setOpenState(false, dragging: false, hoveredIndex: null);
  }

  void _toggle() {
    if (!widget.enabled) return;
    _setOpenState(!_open, dragging: false, hoveredIndex: null);
  }

  void _startDrag() {
    if (!widget.enabled) return;
    HapticFeedback.lightImpact();
    _setOpenState(true, dragging: true, hoveredIndex: null);
  }

  /// Hit-tests rendered bounds of each speed-dial row in global coordinates.
  /// Overshooting above the top row or returning onto the FAB returns `null`
  /// so accidental drags cancel safely instead of clamping to the last item.
  int? _hitTestRow(Offset globalPosition) {
    const verticalSlack = 6.0;
    const horizontalSlop = 48.0;
    for (var i = 0; i < _rowKeys.length; i++) {
      final ctx = _rowKeys[i].currentContext;
      if (ctx == null) continue;
      final renderBox = ctx.findRenderObject();
      if (renderBox is! RenderBox || !renderBox.hasSize) continue;
      final topLeft = renderBox.localToGlobal(Offset.zero);
      final rect = Rect.fromLTWH(
        topLeft.dx - horizontalSlop,
        topLeft.dy - verticalSlack,
        renderBox.size.width + horizontalSlop * 2,
        renderBox.size.height + verticalSlack * 2,
      );
      if (rect.contains(globalPosition)) {
        return i;
      }
    }
    return null;
  }

  void _updateDragGlobal(Offset globalPosition) {
    if (!_dragging) return;
    final nextIndex = _hitTestRow(globalPosition);
    if (nextIndex != _hoveredIndex) {
      if (nextIndex != null) {
        HapticFeedback.selectionClick();
      }
      setState(() => _hoveredIndex = nextIndex);
    }
  }

  void _endDrag() {
    if (!_dragging) return;
    final selectedIndex = _hoveredIndex;
    if (selectedIndex != null &&
        selectedIndex >= 0 &&
        selectedIndex < widget.actions.length &&
        widget.actions[selectedIndex].enabled) {
      _setOpenState(false, dragging: false, hoveredIndex: null);
      widget.actions[selectedIndex].onSelected?.call();
      return;
    }
    // Released outside any target (e.g. overshoot above top or back on FAB):
    // cancel selection cleanly while keeping or closing based on drag start.
    _setOpenState(false, dragging: false, hoveredIndex: null);
  }

  void _triggerAction(BotsSpeedDialAction action) {
    if (!action.enabled) return;
    _close();
    action.onSelected?.call();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final animDuration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);

    final stack = Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_open)
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('bots-speed-dial-scrim'),
              behavior: HitTestBehavior.opaque,
              onTap: _close,
              child: ColoredBox(
                color: Colors.black.withValues(
                  alpha: tokens.brightness == Brightness.dark ? 0.48 : 0.24,
                ),
              ),
            ),
          ),
        PositionedDirectional(
          end: 16,
          bottom: 16,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (_open) ...[
                // Render highest index at top, index 0 closest to the FAB
                // so dragging upward passes through 0 -> 1 -> 2.
                for (var i = widget.actions.length - 1; i >= 0; i--) ...[
                  _SpeedDialRow(
                    key: _rowKeys[i],
                    action: widget.actions[i],
                    active: _hoveredIndex == i,
                    onTap: () => _triggerAction(widget.actions[i]),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPressStart: widget.enabled ? (_) => _startDrag() : null,
                onLongPressMoveUpdate: widget.enabled
                    ? (details) => _updateDragGlobal(details.globalPosition)
                    : null,
                onLongPressEnd: widget.enabled ? (_) => _endDrag() : null,
                onLongPressCancel: _close,
                onVerticalDragStart: widget.enabled
                    ? (_) => _startDrag()
                    : null,
                onVerticalDragUpdate: widget.enabled
                    ? (details) => _updateDragGlobal(details.globalPosition)
                    : null,
                onVerticalDragEnd: widget.enabled ? (_) => _endDrag() : null,
                onVerticalDragCancel: _close,
                child: Semantics(
                  button: true,
                  enabled: widget.enabled,
                  label: _open ? 'Close create menu' : widget.fabTooltip,
                  child: StudioButtonPress(
                    child: FloatingActionButton(
                      key: widget.fabKey,
                      // Omit framework long-press Tooltip on FAB so it never
                      // competes with hold-and-slide gesture recognition.
                      elevation: 2,
                      backgroundColor: _open
                          ? colors.surfaceContainerHighest
                          : null,
                      foregroundColor: _open ? tokens.onSurface : null,
                      onPressed: widget.enabled ? _toggle : null,
                      child: AnimatedRotation(
                        turns: _open ? 0.125 : 0.0,
                        duration: animDuration,
                        child: const Icon(Icons.add),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    // When an outer controller coordinates Back (ProfileWorkspaceScreen), avoid
    // a competing nested PopScope so Back closes only the dial without also
    // firing the workspace's drawer handler.
    if (widget.controller != null) return stack;
    return PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _open) _close();
      },
      child: stack,
    );
  }
}

class _SpeedDialRow extends StatelessWidget {
  const _SpeedDialRow({
    super.key,
    required this.action,
    required this.active,
    required this.onTap,
  });

  final BotsSpeedDialAction action;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accentFill = active || action.highlighted;
    final bgColor = !action.enabled
        ? tokens.raised.withValues(alpha: 0.6)
        : active
        ? colors.primary
        : tokens.raised;
    final fgColor = !action.enabled
        ? tokens.muted.withValues(alpha: 0.5)
        : active
        ? colors.onPrimary
        : tokens.onSurface;
    final iconBg = !action.enabled
        ? tokens.surface
        : accentFill
        ? colors.primary
        : colors.primaryContainer;
    final iconFg = !action.enabled
        ? tokens.muted.withValues(alpha: 0.5)
        : accentFill
        ? colors.onPrimary
        : colors.onPrimaryContainer;

    return Tooltip(
      message: action.tooltip,
      child: Semantics(
        button: true,
        enabled: action.enabled,
        selected: active,
        label: action.tooltip,
        child: StudioButtonPress(
          child: Material(
            key: action.key,
            color: Colors.transparent,
            child: InkWell(
              onTap: action.enabled ? onTap : null,
              borderRadius: WingRadius.card,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 120),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: bgColor,
                      borderRadius: WingRadius.control,
                      border: Border.all(
                        color: active ? colors.primary : tokens.border,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Text(
                      action.label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: iconBg,
                      borderRadius: WingRadius.card,
                      border: Border.all(
                        color: accentFill ? colors.primary : tokens.border,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.16),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Icon(action.icon, color: iconFg, size: 22),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
