import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/wing_theme.dart';

/// One coordinate system for the painted column and its held-pointer hit tests.
Rect composerScrubBounds(
  Rect anchor,
  Size viewport,
  double topInset, {
  required double width,
  required double height,
}) {
  final w = math.min(width, viewport.width - 16);
  final left = (anchor.center.dx - w / 2).clamp(
    8.0,
    math.max(8.0, viewport.width - w - 8),
  );
  final bottom = anchor.top - 8;
  final h = math.min(height, bottom - topInset - 8);
  return Rect.fromLTWH(left.toDouble(), bottom - h, w, h);
}

T? composerScrubHit<T>(Offset point, Rect bounds, List<T> choices) {
  if (!bounds.contains(point)) return null;
  return choices[((point.dy - bounds.top) / bounds.height * choices.length)
      .floor()
      .clamp(0, choices.length - 1)];
}

class ComposerScrubColumn extends StatelessWidget {
  const ComposerScrubColumn({
    super.key,
    required this.bounds,
    required this.children,
    required this.panelKey,
  });
  final Rect bounds;
  final List<Widget> children;
  final Key panelKey;
  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Positioned.fromRect(
      rect: bounds,
      child: Material(
        key: panelKey,
        color: tokens.raised,
        shape: RoundedRectangleBorder(
          borderRadius: WingRadius.control,
          side: BorderSide(color: tokens.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}
