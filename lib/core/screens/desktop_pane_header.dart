import 'package:flutter/material.dart';

import '../theme/wing_theme.dart';

/// Shared 44dp header bar for wide desktop/DeX detail panes.
class DesktopPaneHeader extends StatelessWidget {
  const DesktopPaneHeader({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.only(left: 20, right: 8),
    this.backgroundColor,
    this.borderAlpha = 0.65,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? backgroundColor;
  final double borderAlpha;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      height: 44,
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor ?? tokens.surface,
        border: Border(
          bottom: BorderSide(
            color: tokens.border.withValues(alpha: borderAlpha),
          ),
        ),
      ),
      child: child,
    );
  }
}
