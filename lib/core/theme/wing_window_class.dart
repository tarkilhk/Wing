import 'package:flutter/widgets.dart';

/// Material 3 / Samsung DeX width breakpoints for Wing's adaptive workspace.
enum WingWindowClass {
  /// Narrow phone portrait (`< 600dp`): single pane with drawer navigation.
  compact,

  /// Large phone landscape / narrow DeX window (`600..839dp`): single pane with
  /// persistent navigation rail.
  medium,

  /// Tablet / standard DeX window (`840..1199dp`): navigation rail + two-pane
  /// master/detail workspace.
  expanded,

  /// Wide desktop / DeX display (`>= 1200dp`): navigation rail + master/detail
  /// workspace + optional docked right inspector.
  wide,
}

/// Classifies a logical viewport [width] into its [WingWindowClass].
WingWindowClass wingWindowClassForWidth(double width) {
  if (width < 600) return WingWindowClass.compact;
  if (width < 840) return WingWindowClass.medium;
  if (width < 1200) return WingWindowClass.expanded;
  return WingWindowClass.wide;
}

/// Resolved adaptive layout geometry derived from the current window width.
@immutable
final class WingWindowLayout {
  const WingWindowLayout({
    required this.windowClass,
    required this.width,
  });

  factory WingWindowLayout.fromWidth(double width) => WingWindowLayout(
    windowClass: wingWindowClassForWidth(width),
    width: width,
  );

  /// Classifies a logical viewport [size], keeping short landscape phones
  /// (`height < 560dp`, e.g. `844x390`) in single-pane [WingWindowClass.compact]
  /// so rotating a phone never enters tablet/DeX split panes.
  factory WingWindowLayout.fromSize(Size size) {
    if (size.height > 0 && size.height < 560) {
      return WingWindowLayout(
        windowClass: WingWindowClass.compact,
        width: size.width,
      );
    }
    return WingWindowLayout.fromWidth(size.width);
  }

  factory WingWindowLayout.of(BuildContext context) =>
      WingWindowLayout.fromSize(MediaQuery.sizeOf(context));

  final WingWindowClass windowClass;
  final double width;

  bool get isCompact => windowClass == WingWindowClass.compact;

  bool get showsRail => !isCompact;

  bool get isTwoPane =>
      windowClass == WingWindowClass.expanded ||
      windowClass == WingWindowClass.wide;

  bool get supportsInspector => windowClass == WingWindowClass.wide;

  bool get supportsExpandedRail => windowClass == WingWindowClass.wide;

  double get railWidth => 72;

  double get expandedRailWidth => 220;

  double get masterPaneWidth =>
      windowClass == WingWindowClass.wide ? 340 : 320;

  double get inspectorPaneWidth => 320;

  double get maxReadingWidth => 840;

  double get readingColumnWidth => 760;

  @override
  bool operator ==(Object other) =>
      other is WingWindowLayout &&
      other.windowClass == windowClass &&
      other.width == width;

  @override
  int get hashCode => Object.hash(windowClass, width);

  @override
  String toString() => 'WingWindowLayout($windowClass, width: $width)';
}
