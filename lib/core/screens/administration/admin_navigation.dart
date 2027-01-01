import 'package:flutter/material.dart';
import '../../services/administration_repository.dart';
import '../../widgets/server_connection_label.dart';
import '../../widgets/workspace_picker.dart';

/// Declares how a pushed administration route relates to profile selection.
enum AdminRouteScope {
  /// Connection-wide route (Server operations, Health, Logs, Manage profiles).
  connection,

  /// Profile route that rebuilds with a fresh immutable owner on explicit
  /// profile selection.
  followingProfile,

  /// Profile route permanently bound to its captured owner (operation receipts,
  /// borrowed editor leases, bot/chat handoffs).
  capturedProfile,
}

/// Exposes the resolved [AdminRouteScope] to [AdminPage] and [TaskPage] so
/// header picker capabilities come from typed route scope rather than label
/// string comparison.
class AdminRouteScopeProvider extends InheritedWidget {
  const AdminRouteScopeProvider({
    super.key,
    required this.scope,
    required super.child,
  });

  final AdminRouteScope scope;

  static AdminRouteScope? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AdminRouteScopeProvider>()
      ?.scope;

  @override
  bool updateShouldNotify(AdminRouteScopeProvider oldWidget) =>
      scope != oldWidget.scope;
}

/// Push connection-owned content without changing its captured owner.
Future<T?> adminPush<T>(BuildContext context, WidgetBuilder builder) =>
    _pushAdminRoute(
      context,
      (context, _) => builder(context),
      routeScope: AdminRouteScope.connection,
    );

/// Push a profile route that remains permanently bound to its captured owner
/// and does not offer profile replacement in its header picker.
Future<T?> adminPushCapturedProfile<T>(
  BuildContext context,
  WidgetBuilder builder,
) => _pushAdminRoute(
  context,
  (context, _) => builder(context),
  routeScope: AdminRouteScope.capturedProfile,
);

/// Keep a profile page at its current place in the stack. Each explicit picker
/// selection builds a fresh page with a new immutable owner, so old asynchronous
/// work cannot write to the newly selected profile.
Future<T?> adminPushProfile<T>(
  BuildContext context,
  ProfileAdministration profile,
  Widget Function(BuildContext, ProfileAdministration) builder,
) => _pushAdminRoute(
  context,
  (context, name) =>
      builder(context, name == null ? profile : profile.server.profile(name)),
  routeScope: AdminRouteScope.followingProfile,
);

/// Keep a profile page at its current place in the stack without requiring the
/// caller to depend on [ProfileAdministration]. Each explicit picker selection
/// passes the newly selected profile name to [builder].
Future<T?> adminPushFollowingProfile<T>(
  BuildContext context,
  String initialProfileName,
  Widget Function(BuildContext context, String profileName) builder,
) => _pushAdminRoute(
  context,
  (context, name) => builder(context, name ?? initialProfileName),
  routeScope: AdminRouteScope.followingProfile,
);

Future<T?> _pushAdminRoute<T>(
  BuildContext context,
  Widget Function(BuildContext, String?) builder, {
  required AdminRouteScope routeScope,
}) {
  final scope = ServerConnectionScope.scopeOf(context);
  return Navigator.of(context).push<T>(
    MaterialPageRoute<T>(
      builder: (_) => _AdminRoute(
        scope: scope,
        builder: builder,
        routeScope: routeScope,
      ),
    ),
  );
}

class _AdminRoute extends StatefulWidget {
  const _AdminRoute({
    required this.scope,
    required this.builder,
    required this.routeScope,
  });
  final ServerConnectionScope? scope;
  final Widget Function(BuildContext, String?) builder;
  final AdminRouteScope routeScope;
  bool get followsProfile => routeScope == AdminRouteScope.followingProfile;
  @override
  State<_AdminRoute> createState() => _AdminRouteState();
}

class _AdminRouteState extends State<_AdminRoute> {
  ModalRoute<dynamic>? _route;
  String? _profileName;
  int _revision = 0;
  @override
  void initState() {
    super.initState();
    _revision = widget.scope?.profileNavigation?.revision ?? 0;
    widget.scope?.profileNavigation?.addListener(_selected);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route ??= ModalRoute.of(context);
    if (_route != null) widget.scope?.profileNavigation?.register(_route!);
  }

  void _selected() {
    if (!mounted) return;
    final navigation = widget.scope?.profileNavigation;
    setState(() {
      if (widget.followsProfile &&
          navigation != null &&
          navigation.revision != _revision) {
        _profileName = navigation.profileName;
        _revision = navigation.revision;
      }
    });
  }

  @override
  void dispose() {
    widget.scope?.profileNavigation?.removeListener(_selected);
    if (_route != null) widget.scope?.profileNavigation?.unregister(_route!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = widget.scope;
    final switching = scope?.profileNavigation?.switching ?? false;
    final page = AdminRouteScopeProvider(
      scope: widget.routeScope,
      child: PopScope(
        canPop: !switching,
        child: AbsorbPointer(
          absorbing: switching,
          child: KeyedSubtree(
            key: ValueKey(_profileName),
            child: Builder(
              builder: (context) => widget.builder(context, _profileName),
            ),
          ),
        ),
      ),
    );
    return scope == null
        ? page
        : ServerConnectionScope(
            status: scope.status,
            icon: scope.icon,
            onPickWorkspace: scope.onPickWorkspace == null
                ? null
                : (anchor, {required mode}) => scope.onPickWorkspace!(
                    anchor,
                    mode: widget.followsProfile
                        ? mode
                        : WorkspacePickerMode.connections,
                  ),
            profileNavigation: scope.profileNavigation,
            child: page,
          );
  }
}
