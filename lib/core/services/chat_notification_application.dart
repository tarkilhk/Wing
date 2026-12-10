import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/chat_notification_content.dart';
import '../models/gateway_approval.dart';
import '../models/group_notification.dart';
import '../models/notification_focus.dart';
import '../models/notification_target.dart';
import '../models/profile_session_key.dart';
import 'app_preferences.dart';
import 'background_monitoring_service.dart';
import 'chat_notification_coordinator.dart';
import 'connection_manager.dart';
import 'native_notification_sink.dart';
import 'notification_delivery_ledger.dart';
import 'notification_diagnostics.dart';
import 'profile_workspace_controller.dart';
import 'profile_workspace_registry.dart';
import 'turn_notification_service.dart';

/// Issued by the application owner. The view only mounts/reuses a route; its
/// opening future and publication authority retain the exact native target.
final class NotificationChatRoute {
  final ProfileWorkspaceController controller;
  final ProfileWorkspaceController? previousController;
  final bool Function() _current;
  final void Function() _routeClosed;
  NotificationChatRoute._(
    this.controller,
    this.previousController,
    this._current,
    this._routeClosed,
  );
  bool get current => _current();
  void closed() => _routeClosed();
}

final class NotificationGroupRoute {
  NotificationGroupRoute._(this.controller, this.target, this._current);
  final ProfileWorkspaceController controller;
  final GroupNotificationTarget target;
  final bool Function() _current;
  bool get current => _current();
}

/// A captured review, not a reusable authorization. Closing its dialog retires
/// unsent decisions; the existing controller remains the physical ACK owner.
final class NotificationApprovalReviewIntent {
  final GatewayApprovalRequest request;
  final String choice;
  final ProfileWorkspaceController changes;
  final ProfileChat _chat;
  final String _requestId;
  final Object _correlation;
  final bool Function() _applicationCurrent;
  bool _closed = false;
  NotificationApprovalReviewIntent._(
    this.request,
    this.choice,
    this.changes,
    this._chat,
    this._requestId,
    this._correlation,
    this._applicationCurrent,
  );
  bool get pending =>
      !_closed &&
      _applicationCurrent() &&
      changes.owns(_chat.key) &&
      identical(changes.findNotificationChat(_chat.key), _chat) &&
      identical(_chat.runtime.approval?.correlation, _correlation);
  bool get offline => _chat.runtime.offline || _chat.runtime.reconnecting;
  Future<void> submit() {
    if (!pending) throw StateError('This approval is no longer pending.');
    return changes.approveNotification(
      _chat,
      choice,
      requestId: _requestId,
      command: request.command.trim(),
      correlation: _correlation,
    );
  }

  void _retire() {
    _closed = true;
  }
}

/// Admits and routes Android notification interactions. The journal owns all
/// durable notice transitions and the workspace owns conversation recovery.
final class ChatNotificationApplication {
  ChatNotificationApplication({
    required this.notices,
    required this.preferences,
    required this.appPreferences,
    required this.manager,
    required this.registry,
    required this.native,
    required this.deliveries,
    required this.ready,
    required this.monitoring,
    required this.showChat,
    required this.showGroup,
    required this.reviewApproval,
    required this.deferShare,
    required this.showOpenError,
    required this.beforeNavigation,
  });
  final ChatNotificationCoordinator notices;
  final SharedPreferences preferences;
  final AppPreferences appPreferences;
  final ConnectionManager manager;
  final ProfileWorkspaceRegistry registry;
  final NativeNotificationSink native;
  final NotificationDeliveryLedger deliveries;
  final Future<void> ready;
  final BackgroundMonitoringService monitoring;
  final Future<void> Function(NotificationChatRoute) showChat;
  final Future<void> Function(NotificationGroupRoute) showGroup;
  final Future<void> Function(NotificationApprovalReviewIntent) reviewApproval;
  final void Function() deferShare;
  final void Function() showOpenError;
  final Future<void> Function() beforeNavigation;
  bool closed = false;
  Timer? _poll;
  Timer? _readRetry;
  bool _polling = false;
  final _initializedOwners = <ProfileWorkspaceController>{};
  int _openGeneration = 0;
  ({ProfileSessionKey key, NotificationFocus? focus, Future<void> opening})?
  _pendingOpen;
  ProfileWorkspaceController? _openingController;

  void activate() {
    registry.addListener(_activityChanged);
    monitoring.state.addListener(_monitoringChanged);
    appPreferences.state.addListener(_preferencesChanged);
    unawaited(_restore().catchError((Object _) {}));
  }

  bool _current(int generation) => !closed && generation == _openGeneration;

  Future<void> openPayload(String payload) async {
    if (closed || payload.isEmpty) return;
    final NotificationTarget target;
    final NotificationFocus? focus;
    try {
      final value = NotificationTarget.decode(payload);
      target = NotificationTarget.fromJson(value);
      focus = target is ChatNotificationTarget && value['focus'] is Map
          ? _decodeFocus(value)
          : null;
    } catch (_) {
      _openGeneration++;
      _openingController?.cancelNotificationOpen();
      _pendingOpen = null;
      recordNotificationFailure(
        NotificationOperation.open,
        NotificationPhase.decode,
        attempt: _openGeneration,
      );
      showOpenError();
      return;
    }
    await _open(target, focus);
  }

  NotificationFocus _decodeFocus(Map<String, dynamic> value) =>
      NotificationFocus.fromJson(Map<String, dynamic>.from(value['focus']));

  Future<void> _open(
    NotificationTarget target,
    NotificationFocus? focus,
  ) async {
    if (target case NotificationRoomTarget(:final room)) {
      final generation = ++_openGeneration;
      _openingController?.cancelNotificationOpen();
      _pendingOpen = null;
      deferShare();
      await _openGroup(room, generation);
      return;
    }
    final key = (target as ChatNotificationTarget).key;
    deferShare();
    final pending = _pendingOpen;
    if (pending != null && pending.key == key && pending.focus == focus) {
      return pending.opening;
    }
    final generation = ++_openGeneration;
    final opening = _openTarget(key, generation, focus);
    _pendingOpen = (key: key, focus: focus, opening: opening);
    try {
      await opening;
    } finally {
      if (identical(_pendingOpen?.opening, opening)) {
        _pendingOpen = null;
      }
    }
  }

  Future<void> _openTarget(
    ProfileSessionKey key,
    int generation,
    NotificationFocus? focus,
  ) async {
    const operation = NotificationOperation.openChat;
    try {
      final connection = await measureNotificationPhase(
        operation,
        NotificationPhase.loadConnections,
        () => _requireConnection(key.workspace.connectionId),
        attempt: generation,
      );
      if (!_current(generation)) return;
      final controller = await measureNotificationPhase(
        operation,
        NotificationPhase.resolveOwner,
        () => registry.forSession(connection, key),
        attempt: generation,
      );
      if (!_current(generation)) return;
      final previous = _openingController;
      if (previous != null && previous != controller) {
        previous.cancelNotificationOpen();
      }
      _openingController = controller;
      final opening = measureNotificationPhase(
        operation,
        NotificationPhase.openAttempt,
        () => controller.openNotification(
          key,
          isCurrent: () => _current(generation),
          inboxReading: focus?.kind == 'inbox',
        ),
        attempt: generation,
      );
      controller.revealNotification(key, focus);
      final route = NotificationChatRoute._(
        controller,
        previous,
        () => _current(generation),
        () {
          if (!closed && identical(_openingController, controller)) {
            controller.cancelNotificationOpen();
          }
        },
      );
      // Observe opening before yielding to route composition, including a
      // synchronously rejected target. Neither future is an implicit retry.
      await Future.wait<void>([
        opening,
        measureNotificationPhase(
          operation,
          NotificationPhase.routeHandoff,
          () => showChat(route),
          attempt: generation,
        ),
      ]);
    } catch (_) {
      if (_current(generation)) showOpenError();
    }
  }

  Future<void> _openGroup(
    GroupNotificationTarget target,
    int generation,
  ) async {
    const operation = NotificationOperation.openRoom;
    try {
      await ready;
      final connection = await measureNotificationPhase(
        operation,
        NotificationPhase.loadConnections,
        () => _requireConnection(target.scope.connectionId),
        attempt: generation,
      );
      if (!_current(generation)) return;
      final owner = await measureNotificationPhase(
        operation,
        NotificationPhase.resolveOwner,
        () async {
          final owner = await registry.forConnection(connection);
          if (owner.connectionIdentity != target.scope.connectionIdentity) {
            throw StateError('The original connection settings have changed');
          }
          return owner;
        },
        attempt: generation,
      );
      if (!_current(generation)) return;
      await measureNotificationPhase(
        operation,
        NotificationPhase.routeHandoff,
        () => showGroup(
          NotificationGroupRoute._(owner, target, () => _current(generation)),
        ),
        attempt: generation,
      );
    } catch (_) {
      if (_current(generation)) showOpenError();
    }
  }

  Future<SavedConnection> _requireConnection(String id) async {
    final connections = await manager.loadConnectionsWithSecrets();
    return connections.where((value) => value.id == id).firstOrNull ??
        (throw StateError('The original connection is unavailable'));
  }

  Future<void> _restore() async {
    await ready;
    if (closed) return;
    const operation = NotificationOperation.startup;
    final connections = await measureNotificationPhase(
      operation,
      NotificationPhase.loadConnections,
      manager.loadConnectionsWithSecrets,
    );
    final identities = <String, String>{};
    await measureNotificationPhase(
      operation,
      NotificationPhase.resolveOwner,
      () async {
        for (final connection in connections) {
          if (closed) return;
          identities[connection.id] = await registry.identities.resolve(
            connection,
          );
        }
      },
    );
    if (closed) return;
    await measureNotificationPhase(
      operation,
      NotificationPhase.restoreJournal,
      () => notices.restore(
        owns: (chat) {
          try {
            final scope = NotificationTarget.parse(chat).scope;
            return identities[scope.connectionId] == scope.connectionIdentity;
          } catch (_) {
            return false;
          }
        },
      ),
    );
    await _reconcile();
  }

  Future<void> receive(ProfileNotification value) async {
    if (closed) return;
    if (value.content.category == ChatNotificationCategory.inputNeeded) {
      final owner = registry.controllers
          .where((owner) => owner.owns(value.key))
          .firstOrNull;
      final chat = owner?.findNotificationChat(value.key);
      if (chat != null &&
          (chat.runtime.approval != null ||
              chat.runtime.pendingQuestion != null ||
              chat.runtime.secureInput != null)) {
        return;
      }
    }
    await ready;
    if (closed) return;
    final eventId = value.eventId;
    if (eventId != null && !await deliveries.claim(eventId)) return;
    try {
      if (closed) {
        if (eventId != null) await deliveries.release(eventId);
        return;
      }
      await notices.result(
        chat: jsonEncode(value.key.toJson()),
        title: value.title,
        scope: '${value.connectionLabel} / ${value.key.workspace.profileName}',
        focus:
            value.focus ??
            NotificationFocus(
              'status',
              eventId ?? DateTime.now().microsecondsSinceEpoch.toString(),
            ),
        content: value.content,
        alert: value.alert,
      );
    } catch (_) {
      if (eventId != null) await deliveries.release(eventId);
      rethrow;
    }
  }

  Future<void> receiveInputs(ProfileInputNotification value) async {
    await ready;
    if (closed) return;
    await notices.inputs(
      chat: jsonEncode(value.key.toJson()),
      title: value.title,
      scope: '${value.connectionLabel} / ${value.key.workspace.profileName}',
      inputs: value.inputs,
      alert: value.alert,
    );
  }

  Future<void> readChat(ProfileSessionKey key, String identity) =>
      _read(() => notices.readTarget(key, identity));

  Future<void> readRoom(GroupNotificationTarget target, int sequence) =>
      _read(() => notices.readGroupAnswer(target, sequence));

  Future<void> _read(Future<void> Function() settle) async {
    if (closed) return;
    try {
      await settle();
    } catch (_) {
      if (!closed) {
        _readRetry ??= Timer(const Duration(seconds: 1), () {
          _readRetry = null;
          unawaited(notices.retryReads());
        });
      }
      rethrow;
    }
  }

  Future<void> interaction(NativeNotificationInteraction value) async {
    if (value.dismissed) {
      if (!closed && value.chat != null && value.revision != null) {
        await notices.dismissed(value.chat!, value.revision!);
      }
      return;
    }
    try {
      if (closed) return;
      if (value.payload.isEmpty) return;
      if (value.choice.isEmpty) {
        await beforeNavigation();
        if (!closed) await openPayload(value.payload);
        return;
      }
      final payload = NotificationTarget.decode(value.payload);
      final target = NotificationTarget.fromJson(payload);
      final focus = _decodeFocus(payload);
      if (target case NotificationRoomTarget(:final room)) {
        await _groupDecision(room, focus, value);
        return;
      }
      final key = (target as ChatNotificationTarget).key;
      if (focus.kind != 'approval' ||
          !{'once', 'session', 'always', 'deny'}.contains(value.choice)) {
        return;
      }
      final connection = (await manager.loadConnectionsWithSecrets())
          .where((connection) => connection.id == key.workspace.connectionId)
          .firstOrNull;
      if (closed) return;
      if (connection == null) {
        showOpenError();
        return;
      }
      final owner = await registry.forSession(connection, key);
      if (closed) return;
      ProfileChat? chat;
      try {
        chat = await owner.loadNotificationApproval(key);
      } catch (_) {
        if (!closed) {
          await native.actionStatus(
            'Approval could not be loaded. Reconnect and tap the notification again.',
          );
        }
        return;
      }
      if (closed || chat == null) return;
      final current = notices.inputFor(jsonEncode(key.toJson()));
      final issued = chat.runtime.approval;
      if ((current != null && current.focus.identity != focus.identity) ||
          issued == null ||
          issued.requestId != focus.id) {
        await native.actionStatus('This approval is no longer pending.');
        return;
      }
      final mustReview =
          value.choice != 'deny' &&
          (issued.request.isSandbox ||
              value.review ||
              !appPreferences.current.notificationPreviewsAllowed ||
              value.choice == 'always' ||
              value.command != issued.request.command.trim());
      if (mustReview) {
        final review = NotificationApprovalReviewIntent._(
          issued.request,
          value.choice,
          owner,
          chat,
          focus.id,
          issued.correlation,
          () => !closed,
        );
        try {
          await reviewApproval(review);
        } finally {
          review._retire();
        }
      } else {
        await owner.approveNotification(
          chat,
          value.choice,
          requestId: focus.id,
          command: value.command!,
          correlation: issued.correlation,
        );
      }
    } catch (_) {
      if (!closed && value.choice.isNotEmpty) {
        await native.actionStatus(
          'Decision not confirmed. Review or retry the notification.',
        );
      }
    } finally {
      await native.finishDirectAction(value);
    }
  }

  Future<void> _groupDecision(
    GroupNotificationTarget target,
    NotificationFocus focus,
    NativeNotificationInteraction value,
  ) async {
    if (focus.kind != 'approval' || !{'once', 'deny'}.contains(value.choice)) {
      return;
    }
    await ready;
    final connection = (await manager.loadConnectionsWithSecrets())
        .where((c) => c.id == target.scope.connectionId)
        .firstOrNull;
    if (closed) return;
    if (connection == null) throw StateError('Original connection unavailable');
    final owner = await registry.forConnection(connection);
    if (closed) return;
    if (owner.connectionIdentity != target.scope.connectionIdentity) {
      throw StateError('Original connection changed');
    }
    if (value.review ||
        (value.choice != 'deny' &&
            !appPreferences.current.notificationPreviewsAllowed)) {
      await beforeNavigation();
      if (!closed) await _open(NotificationRoomTarget(target), null);
      return;
    }
    await _groupDecisionState(target, focus, submitting: true);
    try {
      final confirmed = await owner.approveGroupNotification(
        target,
        focus.id,
        value.choice,
        value.command,
      );
      if (!closed && !confirmed) {
        await native.actionStatus('This approval is no longer pending.');
      }
    } catch (_) {
      await _groupDecisionState(
        target,
        focus,
        submitting: false,
        error: 'Decision not confirmed. Open the group to review.',
      );
      rethrow;
    } finally {
      await _groupDecisionState(target, focus, submitting: false);
    }
  }

  Future<void> _groupDecisionState(
    GroupNotificationTarget target,
    NotificationFocus focus, {
    required bool submitting,
    String? error,
  }) => notices.updateGroupDecision(
    target,
    focus,
    submitting: submitting,
    error: error,
    canPublish: () => !closed,
  );

  void _monitoringChanged() {
    if (closed) return;
    final active =
        monitoring.state.value == BackgroundMonitoringState.active ||
        monitoring.state.value == BackgroundMonitoringState.batteryRestricted;
    if (!active) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    _poll ??= Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_reconcile().catchError((Object _) {})),
    );
  }

  Future<void> _reconcile() async {
    if (closed || _polling) return;
    _polling = true;
    try {
      final keys = notices.chatsWithNotices
          .map(NotificationTarget.parse)
          .whereType<ChatNotificationTarget>()
          .map((target) => target.key)
          .toSet();
      for (final owner in registry.controllers.toList()) {
        if (closed) return;
        if (!owner.initialized) continue;
        await owner.reconcileNotificationRequests(
          keys.where(owner.owns).toSet(),
        );
      }
    } finally {
      _polling = false;
    }
  }

  void _activityChanged() {
    if (closed) return;
    final owners = registry.controllers.toList();
    _initializedOwners.retainAll(owners);
    var initialized = false;
    for (final owner in owners) {
      if (owner.initialized && _initializedOwners.add(owner)) {
        initialized = true;
      }
      for (final chat in owner.notificationChats) {
        chat.reading.restoreNotificationReadTarget(notices.focusFor(chat.key));
      }
    }
    unawaited(syncMonitoring().catchError((Object _) {}));
    if (initialized) unawaited(_reconcile().catchError((Object _) {}));
  }

  void _preferencesChanged() {
    if (closed) return;
    unawaited(syncMonitoring().catchError((Object _) {}));
    unawaited(
      ready
          .then((_) async {
            if (!closed) await notices.refreshPreferences();
          })
          .catchError((Object _) {}),
    );
  }

  Future<void> requestStartupPermission() async {
    if (closed || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    const key = 'notification_permission_requested';
    if (preferences.getBool(key) == true) return;
    try {
      await ready;
      if (closed) return;
      final enabled = await native.notificationsEnabled();
      if (closed) return;
      if (enabled != true) await native.requestPermission();
      if (closed) return;
      // Both acceptance and denial suppress future startup prompts. A platform
      // failure leaves the same existing key unacknowledged and retryable.
      await preferences.setBool(key, true);
    } catch (_) {
      /* Permission setup cannot prevent startup. */
    }
  }

  Future<void> enable() async {
    await ready;
    if (closed) return;
    final granted = await native.requestPermission();
    if (closed) return;
    if (granted == false) {
      throw StateError('Notifications are disabled in Android settings.');
    }
    await native.show(
      const TurnNotification(
        id: 214600,
        title: 'Wing notification test',
        body: 'Local alerts are working on this device.',
        payload: '',
        channel: TurnNotificationService.turnChannel,
      ),
    );
    unawaited(syncMonitoring().catchError((Object _) {}));
  }

  Future<void> syncMonitoring() async {
    if (closed) return;
    await ready;
    if (!closed) await monitoring.sync();
  }

  Future<void> resumed() async {
    unawaited(syncMonitoring().catchError((Object _) {}));
    unawaited(_retrySettlements().catchError((Object _) {}));
    await _reconcile();
  }

  Future<void> _retrySettlements() async {
    await ready;
    if (closed) return;
    await Future.wait([notices.retryReads(), native.retryDismissals()]);
  }

  void close() {
    closed = true;
    _openGeneration++;
    _openingController?.cancelNotificationOpen();
    _poll?.cancel();
    _readRetry?.cancel();
    _initializedOwners.clear();
    registry.removeListener(_activityChanged);
    monitoring.state.removeListener(_monitoringChanged);
    appPreferences.state.removeListener(_preferencesChanged);
    native.close();
  }
}
