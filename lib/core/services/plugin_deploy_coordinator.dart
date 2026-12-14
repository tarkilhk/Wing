import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/plugin_multi_profile_deploy.dart';
import '../models/wing_plugin.dart';
import 'plugin_multi_profile_deploy_session.dart';

/// App-scoped owner for a multi-profile plugin deploy or removal batch so
/// navigating away from the deploy screen keeps the run alive, preserves every
/// profile's live status, and surfaces a hovering card above navigation until
/// the user returns or dismisses settled results.
class PluginDeployCoordinator extends ChangeNotifier {
  static const Duration cleanBackgroundDismissDuration = Duration(seconds: 6);

  PluginMultiProfileDeploySession? _session;
  PluginMultiProfileMode _mode = PluginMultiProfileMode.deploy;
  bool _allowRemoveMode = false;
  ValueChanged<WingCardsChatRequest>? _openCardsChat;

  int _viewerCount = 0;
  bool _showOverlayWhileAway = false;
  bool _wasDeploying = false;
  bool _deferredNotifyScheduled = false;
  String? _elapsedProfileName;
  DateTime? _elapsedStartedAt;
  int _elapsedSeconds = 0;
  Timer? _elapsedTimer;
  Timer? _autoDismissTimer;
  bool _disposed = false;

  PluginMultiProfileDeploySession? get activeSession => _session;
  PluginMultiProfileMode get activeMode => _mode;
  bool get allowRemoveMode => _allowRemoveMode;
  ValueChanged<WingCardsChatRequest>? get openCardsChat => _openCardsChat;
  int get elapsedSeconds => _elapsedSeconds;
  bool get hasAttachedViewer => _viewerCount > 0;

  /// Whether the app-wide hovering status card should currently be displayed.
  bool get showOverlayCard {
    final session = _session;
    if (_disposed || session == null || session.isDisposed) return false;
    if (_viewerCount > 0) return false;
    final state = session.state;
    if (state.deploying) return true;
    return _showOverlayWhileAway && state.hasFinishedRun;
  }

  /// Returns the currently retained session if it matches [connectionId] and
  /// [pluginKey], allowing a newly pushed `AdminPluginDeployPage` to re-attach
  /// to an in-flight or unacknowledged background batch instead of losing state.
  PluginMultiProfileDeploySession? matchingSession({
    required String connectionId,
    required String pluginKey,
    bool isWingCompanion = false,
  }) {
    final session = _session;
    if (_disposed || session == null || session.isDisposed) return null;
    if (session.connectionId != connectionId) return null;
    final currentTarget = session.state.target;
    final matchesTarget = isWingCompanion
        ? currentTarget.isWingCompanion
        : currentTarget.pluginKey == pluginKey;
    if (!matchesTarget) return null;
    if (!session.state.deploying && !_showOverlayWhileAway) return null;
    return session;
  }

  /// Registers [session] as owned by this coordinator (called when starting a
  /// batch or when opening an already-adopted session).
  void adopt(
    PluginMultiProfileDeploySession session, {
    required PluginMultiProfileMode mode,
    required bool allowRemoveMode,
    ValueChanged<WingCardsChatRequest>? openCardsChat,
  }) {
    if (_disposed || session.isDisposed) return;
    if (!identical(_session, session)) {
      _releaseCurrentSession(disposeOld: true);
      _session = session;
      session.addListener(_onSessionChanged);
      _viewerCount = 0;
    }
    _mode = mode;
    _allowRemoveMode = allowRemoveMode;
    _openCardsChat = openCardsChat;
    _showOverlayWhileAway = false;
    _wasDeploying = session.state.deploying;
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _syncElapsedTracking();
    notifyListeners();
  }

  void _notifyDeferred() {
    if (_disposed || _deferredNotifyScheduled) return;
    _deferredNotifyScheduled = true;
    scheduleMicrotask(() {
      _deferredNotifyScheduled = false;
      if (!_disposed) {
        notifyListeners();
      }
    });
  }

  /// Marks that an `AdminPluginDeployPage` is currently mounted and displaying
  /// [session]. Hides the hovering overlay card while the full page is visible.
  void attachViewer(
    PluginMultiProfileDeploySession session, {
    ValueChanged<WingCardsChatRequest>? openCardsChat,
  }) {
    if (_disposed || !identical(_session, session)) return;
    _viewerCount++;
    if (openCardsChat != null) {
      _openCardsChat = openCardsChat;
    }
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _showOverlayWhileAway = false;
    _notifyDeferred();
  }

  /// Marks that an `AdminPluginDeployPage` viewing [session] has left the tree.
  ///
  /// If the batch is still running, keeps [session] alive and reveals the
  /// hovering status card. If the batch has already settled while the user was
  /// viewing the page, retires and disposes [session] cleanly.
  void detachViewer(PluginMultiProfileDeploySession session) {
    if (_disposed || !identical(_session, session)) return;
    if (_viewerCount > 0) _viewerCount--;
    if (_viewerCount > 0) return;

    if (session.state.deploying) {
      _showOverlayWhileAway = true;
      _notifyDeferred();
      return;
    }
    // User stayed on Deploy page until settlement (or returned and reviewed it),
    // then left: retire cleanly so no stale card lingers.
    _releaseCurrentSession(disposeOld: true);
    _notifyDeferred();
  }

  /// Dismisses a finished background status card and retires its session.
  void dismissFinished() {
    final session = _session;
    if (_disposed || session == null) return;
    if (session.state.deploying) return;
    _releaseCurrentSession(disposeOld: true);
    notifyListeners();
  }

  bool owns(PluginMultiProfileDeploySession session) =>
      !_disposed && identical(_session, session);

  void _onSessionChanged() {
    if (_disposed) return;
    final session = _session;
    if (session == null || session.isDisposed) return;

    final state = session.state;
    _mode = state.activeMode;
    _syncElapsedTracking();

    final justFinished = _wasDeploying && !state.deploying;
    _wasDeploying = state.deploying;

    if (justFinished && _viewerCount == 0 && state.hasFinishedRun) {
      _showOverlayWhileAway = true;
      _autoDismissTimer?.cancel();
      _autoDismissTimer = null;
      if (!state.hasFollowUpNotes && state.succeededCount > 0) {
        _autoDismissTimer = Timer(cleanBackgroundDismissDuration, () {
          if (_disposed || _viewerCount > 0) return;
          if (_session?.state.deploying == true) return;
          _releaseCurrentSession(disposeOld: true);
          notifyListeners();
        });
      }
    }
    notifyListeners();
  }

  void _syncElapsedTracking() {
    final session = _session;
    final state = session?.state;
    if (state == null || !state.deploying || state.pendingReview != null) {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
      _elapsedProfileName = null;
      _elapsedStartedAt = null;
      _elapsedSeconds = 0;
      return;
    }

    final activeKey = '${state.activeMode.name}:${state.activeProfileName ?? ''}';
    if (_elapsedProfileName != activeKey || _elapsedStartedAt == null) {
      _elapsedProfileName = activeKey;
      _elapsedStartedAt = DateTime.now();
      _elapsedSeconds = 0;
    }
    _elapsedTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) return;
      final started = _elapsedStartedAt;
      if (started == null || _session?.state.deploying != true) {
        _elapsedTimer?.cancel();
        _elapsedTimer = null;
        return;
      }
      final next = DateTime.now().difference(started).inSeconds;
      if (next != _elapsedSeconds) {
        _elapsedSeconds = next;
        notifyListeners();
      }
    });
  }

  void _releaseCurrentSession({required bool disposeOld}) {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _elapsedProfileName = null;
    _elapsedStartedAt = null;
    _elapsedSeconds = 0;
    _viewerCount = 0;
    _showOverlayWhileAway = false;
    _wasDeploying = false;
    final old = _session;
    _session = null;
    _openCardsChat = null;
    if (old != null) {
      old.removeListener(_onSessionChanged);
      if (disposeOld && !old.isDisposed) {
        old.dispose();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _releaseCurrentSession(disposeOld: true);
    super.dispose();
  }
}
