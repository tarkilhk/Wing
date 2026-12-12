import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/wing_theme.dart';

/// Shared docked right-hand 3rd pane for wide Samsung DeX (`>= 1200dp`) screens.
///
/// Renders a hairline-separated Studio raised panel with a slim 44dp header,
/// optional icon-only header actions, and an icon-only Close button.
class AdaptiveInspectorPane extends StatelessWidget {
  const AdaptiveInspectorPane({
    super.key,
    required this.title,
    required this.child,
    this.width = 320,
    this.actions = const [],
    this.onClose,
    this.semanticsLabel,
  });

  final String title;
  final Widget child;
  final double width;
  final List<Widget> actions;
  final VoidCallback? onClose;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: semanticsLabel ?? title,
      child: SizedBox(
        width: width,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.raised,
            border: Border(left: BorderSide(color: tokens.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 44,
                padding: const EdgeInsets.only(left: 14, right: 6),
                decoration: BoxDecoration(
                  color: tokens.raised,
                  border: Border(
                    bottom: BorderSide(
                      color: tokens.border.withValues(alpha: 0.65),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: tokens.onSurface,
                        ),
                      ),
                    ),
                    ...actions,
                    if (onClose != null)
                      StudioButtonPress(
                        child: IconButton(
                          key: const ValueKey('adaptive-inspector-close'),
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: 'Close inspector',
                          visualDensity: VisualDensity.compact,
                          onPressed: onClose,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// Icon-only header button to toggle a screen's docked right 3rd pane (`Ctrl+.`).
class AdaptiveInspectorToggleButton extends StatelessWidget {
  const AdaptiveInspectorToggleButton({
    super.key,
    required this.open,
    required this.onToggle,
    this.tooltip,
  });

  final bool open;
  final VoidCallback onToggle;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return StudioButtonPress(
      child: IconButton(
        key: const ValueKey('adaptive-inspector-toggle'),
        tooltip:
            tooltip ?? (open ? 'Hide right inspector' : 'Show right inspector'),
        icon: const Icon(Icons.view_sidebar_outlined, size: 20),
        isSelected: open,
        style: open
            ? IconButton.styleFrom(
                backgroundColor: scheme.primaryContainer,
                foregroundColor: tokens.accent,
              )
            : null,
        onPressed: onToggle,
      ),
    );
  }
}

/// Wraps a subtree with `Ctrl+.` / `Cmd+.` shortcut support for toggling the
/// active screen's right inspector pane.
class AdaptiveInspectorShortcutScope extends StatelessWidget {
  const AdaptiveInspectorShortcutScope({
    super.key,
    required this.onToggle,
    required this.child,
  });

  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.period, control: true): onToggle,
      const SingleActivator(LogicalKeyboardKey.period, meta: true): onToggle,
    },
    child: Focus(autofocus: true, child: child),
  );
}

/// Uppercase Studio section heading inside an [AdaptiveInspectorPane].
class AdaptiveInspectorSection extends StatelessWidget {
  const AdaptiveInspectorSection({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.titleColor,
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                    color: titleColor ?? tokens.muted,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
        child,
      ],
    );
  }
}

/// Hairline-bordered surface card for key-value metadata rows inside an inspector.
class AdaptiveInspectorCard extends StatelessWidget {
  const AdaptiveInspectorCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border.withValues(alpha: 0.7)),
      ),
      child: child,
    );
  }
}

/// Single key-value row with hairline divider support for [AdaptiveInspectorCard].
class AdaptiveInspectorKeyValue extends StatelessWidget {
  const AdaptiveInspectorKeyValue({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.monospace = false,
    this.showDivider = true,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool monospace;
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
          Text(
            label,
            style: TextStyle(fontSize: 12, color: tokens.muted),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                fontFamily: monospace ? 'monospace' : null,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: valueColor ?? tokens.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact resource meter bar (CPU / Memory / Disk) for Health & Fleet inspectors.
class AdaptiveInspectorMeter extends StatelessWidget {
  const AdaptiveInspectorMeter({
    super.key,
    required this.label,
    required this.percent,
    this.subtitle,
  });

  final String label;
  final double? percent;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final clamped = percent?.clamp(0.0, 100.0);
    final barColor = clamped == null
        ? tokens.muted
        : clamped >= 80
        ? tokens.danger
        : clamped >= 60
        ? tokens.warning
        : tokens.accent;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  subtitle == null || subtitle!.isEmpty
                      ? label
                      : '$label · $subtitle',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: tokens.muted),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                clamped == null ? '—' : '${clamped.round()}%',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'monospace',
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: barColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: clamped == null ? 0 : clamped / 100,
              minHeight: 5,
              backgroundColor: tokens.raised,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
        ],
      ),
    );
  }
}
