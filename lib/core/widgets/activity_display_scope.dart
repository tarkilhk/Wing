import 'package:flutter/widgets.dart';

import '../models/app_preferences.dart';

/// Publishes the active phone-local [ActivityDisplayOptions] down the widget tree
/// so Activity widgets stay decoupled from [AppPreferences] I/O and storage.
class ActivityDisplayScope extends InheritedWidget {
  const ActivityDisplayScope({
    super.key,
    required this.options,
    required super.child,
  });

  final ActivityDisplayOptions options;

  static ActivityDisplayOptions of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ActivityDisplayScope>()
          ?.options ??
      ActivityDisplayOptions.defaults;

  @override
  bool updateShouldNotify(ActivityDisplayScope oldWidget) =>
      oldWidget.options != options;
}
