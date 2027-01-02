import 'package:flutter/widgets.dart';

/// Visibility of the mounted conversation underneath shared Recents cards.
class ConversationPresentationScope extends InheritedWidget {
  const ConversationPresentationScope({
    super.key,
    required this.visible,
    required this.onRecordingChanged,
    required super.child,
  });
  final bool visible;
  final ValueChanged<bool> onRecordingChanged;
  static ConversationPresentationScope? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ConversationPresentationScope>();
  @override
  bool updateShouldNotify(ConversationPresentationScope oldWidget) =>
      visible != oldWidget.visible ||
      onRecordingChanged != oldWidget.onRecordingChanged;
}
