import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/widgets/studio_loading.dart';

/// Performs a realistic downward pull-to-refresh drag inside [StudioRefresh]
/// (or the supplied scrollable [target]) and advances frames past the release
/// snap and rubber-band Wing handoff into [StudioLoadingSlot].
Future<void> pullToRefresh(
  WidgetTester tester, {
  Finder? target,
  double distance = 360,
  bool settle = false,
}) async {
  final finder =
      target ??
      find.descendant(
        of: find.byType(StudioRefresh).last,
        matching: find.byType(Scrollable),
      ).first;
  final state = tester.state<ScrollableState>(finder);
  if (state.position.pixels > state.position.minScrollExtent) {
    state.position.jumpTo(state.position.minScrollExtent);
    await tester.pump();
  }
  await tester.drag(finder, Offset(0, distance));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 220));
  await tester.pump(const Duration(milliseconds: 900));
  await tester.pump();
  if (settle) {
    await tester.pumpAndSettle();
  }
}
