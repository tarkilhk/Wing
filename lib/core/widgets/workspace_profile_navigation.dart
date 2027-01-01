import 'package:flutter/material.dart';

/// A successful, explicit picker selection rebuilds open profile routes. Each
/// replacement captures a fresh immutable owner; in-flight work keeps the old one.
class WorkspaceProfileNavigation extends ChangeNotifier {
  WorkspaceProfileNavigation({this.profileName, this.onSelect});

  final Future<bool> Function(String name)? onSelect;
  final _routes = <ModalRoute<dynamic>>{};
  final _internalBackOwners = <ModalRoute<dynamic>, Set<Object>>{};
  final _leaveGuards = <ModalRoute<dynamic>, List<Future<bool> Function()>>{};
  bool _preparing = false;
  bool _hasUnpublishedSync = false;
  String? profileName;
  bool switching = false;
  int revision = 0;
  bool _disposed = false;

  /// True after [syncExternal] updated [profileName] while routes remained
  /// open on their earlier captured owner, so an explicit selection matching
  /// [profileName] still publishes a replacement revision.
  bool get hasPendingRouteSync => _hasUnpublishedSync;

  void register(ModalRoute<dynamic> route) => _routes.add(route);
  void unregister(ModalRoute<dynamic> route) {
    _routes.remove(route);
    _internalBackOwners.remove(route);
    _leaveGuards.remove(route);
  }

  /// Marks [route]'s `PopScope` as internal non-destructive back history (for
  /// example category drill-down) rather than an unsaved editor blocker.
  void registerInternalBackRoute(ModalRoute<dynamic> route, Object owner) =>
      (_internalBackOwners[route] ??= <Object>{}).add(owner);
  void unregisterInternalBackRoute(ModalRoute<dynamic> route, Object owner) {
    final owners = _internalBackOwners[route];
    if (owners == null) return;
    owners.remove(owner);
    if (owners.isEmpty) _internalBackOwners.remove(route);
  }

  void registerLeaveGuard(
    ModalRoute<dynamic> route,
    Future<bool> Function() guard,
  ) {
    final guards = _leaveGuards[route] ??= <Future<bool> Function()>[];
    if (!guards.contains(guard)) guards.add(guard);
  }

  void unregisterLeaveGuard(
    ModalRoute<dynamic> route,
    Future<bool> Function() guard,
  ) {
    final guards = _leaveGuards[route];
    if (guards == null) return;
    guards.remove(guard);
    if (guards.isEmpty) _leaveGuards.remove(route);
  }

  bool isInternalBackRoute(ModalRoute<dynamic> route) =>
      (_internalBackOwners[route]?.isNotEmpty ?? false) &&
      !hasLeaveGuard(route);

  bool hasLeaveGuard(ModalRoute<dynamic> route) =>
      _leaveGuards[route]?.isNotEmpty ?? false;

  List<ModalRoute<dynamic>> _trackedRoutes() {
    final ordered = <ModalRoute<dynamic>>[];
    for (final route in _routes) {
      ordered.add(route);
    }
    for (final route in _leaveGuards.keys) {
      if (!_routes.contains(route)) ordered.add(route);
    }
    return ordered;
  }

  bool _routeBlocksWithoutGuard(ModalRoute<dynamic> route) =>
      route.isActive &&
      route.popDisposition == RoutePopDisposition.doNotPop &&
      !hasLeaveGuard(route) &&
      !isInternalBackRoute(route);

  Future<bool> _runLeaveGuards() async {
    final approved = <ModalRoute<dynamic>>{};
    for (final route in _trackedRoutes().reversed) {
      if (!route.isActive) continue;
      final guards = _leaveGuards[route]?.toList();
      if (guards != null && guards.isNotEmpty) {
        for (final guard in guards.reversed) {
          if (!await guard() || _disposed) return false;
        }
        approved.add(route);
        continue;
      }
      if (route.popDisposition != RoutePopDisposition.doNotPop) continue;
      if (isInternalBackRoute(route)) continue;
      return false;
    }
    // A different route may have opened while a confirmation was shown.
    return _trackedRoutes().every(
      (route) =>
          !route.isActive ||
          approved.contains(route) ||
          (route.popDisposition != RoutePopDisposition.doNotPop &&
              !hasLeaveGuard(route)) ||
          isInternalBackRoute(route),
    );
  }

  /// Registered editors can ask to discard or flush. Internal-back routes do
  /// not block replacement. Other blocking routes must finish their own
  /// operation before workspace replacement can be requested.
  bool get canRequestSwitch => !_trackedRoutes().any(_routeBlocksWithoutGuard);

  /// Updates the displayed profile identity from an external workspace change
  /// or roster reconciliation without incrementing [revision], so already-open
  /// editors keep their captured owner.
  void syncExternal(String? name) {
    if (_disposed || profileName == name) return;
    profileName = name;
    if (_routes.isNotEmpty || _leaveGuards.isNotEmpty) {
      _hasUnpublishedSync = true;
    }
    notifyListeners();
  }

  /// Runs registered leave guards (including nested wide-pane routes) before
  /// replacing a pane or switching connections.
  Future<bool> confirmLeave() async {
    if (switching || _preparing || _disposed) return false;
    _preparing = true;
    try {
      return await _runLeaveGuards();
    } finally {
      _preparing = false;
    }
  }

  /// Switches via the owner's configured selection command.
  Future<bool> selectProfile(String name) async {
    if (_disposed) return false;
    if (name == profileName && !_hasUnpublishedSync) return true;
    return switchTo(name, () => onSelect?.call(name) ?? Future.value(true));
  }

  Future<bool> switchTo(String name, Future<bool> Function() select) async {
    if (switching || _preparing || _disposed) return false;
    _preparing = true;
    try {
      if (!await _runLeaveGuards() || _disposed) return false;
      switching = true;
      notifyListeners();
      if (!await select() || _disposed) return false;
      profileName = name;
      _hasUnpublishedSync = false;
      revision++;
      return true;
    } finally {
      switching = false;
      _preparing = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Registers every route pushed into a nested navigator with [navigation] and
/// cleans them up when the nested navigator itself is disposed.
class WorkspaceRouteObserver extends NavigatorObserver {
  WorkspaceRouteObserver(this.navigation);

  final WorkspaceProfileNavigation navigation;
  final _owned = <ModalRoute<dynamic>>{};

  void _track(Route<dynamic>? route) {
    if (route is ModalRoute<dynamic>) {
      _owned.add(route);
      navigation.register(route);
    }
  }

  void _untrack(Route<dynamic>? route) {
    if (route is ModalRoute<dynamic> && _owned.remove(route)) {
      navigation.unregister(route);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _track(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _untrack(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _untrack(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _untrack(oldRoute);
    _track(newRoute);
  }

  void dispose() {
    for (final route in _owned.toList()) {
      navigation.unregister(route);
    }
    _owned.clear();
  }
}
