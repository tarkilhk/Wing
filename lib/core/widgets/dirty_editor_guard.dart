import 'package:flutter/material.dart';
import 'server_connection_label.dart';
import 'workspace_profile_navigation.dart';

/// Keeps transient editor input on its owning route until departure is
/// approved (either by flushing auto-saved edits or confirming discard).
/// Coordinates Back navigation, profile replacement, wide-pane switches, and
/// instance switches through [WorkspaceProfileNavigation].
class DirtyEditorGuard extends StatefulWidget {
  const DirtyEditorGuard({
    super.key,
    required this.dirty,
    required this.busy,
    this.confirmDiscard,
    this.onLeave,
    this.canPopWhenClean = true,
    this.popResult,
    required this.child,
  }) : assert(
         (confirmDiscard != null) != (onLeave != null),
         'Provide either confirmDiscard or onLeave.',
       );

  final bool dirty;
  final bool busy;
  final Future<bool> Function()? confirmDiscard;
  final Future<bool> Function()? onLeave;
  final bool canPopWhenClean;
  final Object? Function()? popResult;
  final Widget child;

  static DirtyEditorGuardState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<DirtyEditorGuardState>();

  @override
  State<DirtyEditorGuard> createState() => DirtyEditorGuardState();
}

class DirtyEditorGuardState extends State<DirtyEditorGuard> {
  bool _leaving = false;
  bool _confirming = false;
  WorkspaceProfileNavigation? _navigation;
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final navigation = ServerConnectionScope.scopeOf(
      context,
    )?.profileNavigation;
    final route = ModalRoute.of(context);
    if (_navigation == navigation && _route == route) return;
    if (_route != null) {
      _navigation?.unregisterLeaveGuard(_route!, _confirmLeave);
    }
    _navigation = navigation;
    _route = route;
    if (route != null) navigation?.registerLeaveGuard(route, _confirmLeave);
  }

  @override
  void dispose() {
    if (_route != null) {
      _navigation?.unregisterLeaveGuard(_route!, _confirmLeave);
    }
    super.dispose();
  }

  Future<bool> _confirmLeave() async {
    if (_confirming) return false;
    if (widget.onLeave case final onLeave?) {
      _confirming = true;
      try {
        return await onLeave() && mounted;
      } finally {
        _confirming = false;
      }
    }
    if (widget.busy) return false;
    _confirming = true;
    try {
      final approved = !widget.dirty || await widget.confirmDiscard!();
      return approved && mounted && !widget.busy;
    } finally {
      _confirming = false;
    }
  }

  /// Runs the same guarded leave decision used for system Back and pops this
  /// route (when poppable) if departure is approved.
  Future<void> requestClose() async {
    if (!await _confirmLeave()) return;
    final result = widget.popResult?.call();
    setState(() => _leaving = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context, result);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<dynamic>(
    canPop: _leaving || (widget.canPopWhenClean && !widget.dirty && !widget.busy),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) requestClose();
    },
    child: widget.child,
  );
}
