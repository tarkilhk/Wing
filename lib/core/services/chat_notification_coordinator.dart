import '../models/recent_conversation.dart';
import '../models/group_notification.dart';
import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_preferences.dart';
import '../models/chat_notification_content.dart';
import '../models/notification_focus.dart';
import '../models/notification_input.dart';
import 'turn_notification_service.dart';
import 'app_preferences.dart';
import 'completion_diagnostics.dart';

import 'package:flutter/foundation.dart';
import '../models/profile_session_key.dart';

import '../models/notification_target.dart';
import 'notification_diagnostics.dart';

enum _ReadStage {
  journalRead(NotificationSettlementPhase.journalRead),
  updateNative(NotificationSettlementPhase.updateNative),
  journalNative(NotificationSettlementPhase.journalNative);

  const _ReadStage(this.phase);
  final NotificationSettlementPhase phase;
}

final class _NoticeRead {
  _NoticeRead(this.focus);

  final NotificationFocus focus;
  _ReadStage stage = _ReadStage.journalRead;
  _ReadStage? failedStage;
}

final class _NoticeResult {
  const _NoticeResult(this.focus, this.content);

  final NotificationFocus focus;
  final ChatNotificationContent content;

  factory _NoticeResult.fromJson(Map<String, dynamic> value) {
    final focus = NotificationFocus.fromJson(
      Map<String, dynamic>.from(value['focus']),
    );
    if (value['identity'] != focus.identity) {
      throw const FormatException(
        'Notification result identity does not match',
      );
    }
    return _NoticeResult(
      focus,
      ChatNotificationContent.fromJson(
        Map<String, dynamic>.from(value['content']),
      ),
    );
  }

  Map<String, Object?> toJson() => {
    'identity': focus.identity,
    'focus': focus.toJson(),
    'content': content.toJson(),
  };
}

class _ChatNotice {
  String title;
  String scope;
  _NoticeResult? result;
  // Observation, delivery and persistence are separate acknowledgments. A
  // failed first delivery must not become durable through another chat's write.
  _NoticeResult? renderedResult;
  _NoticeResult? persistedResult;
  bool resultAlerts = true;
  List<NotificationInput> inputs = [];
  String? dismissed;
  String? posted;
  String? rendered;
  ({String? posted, String? dismissed}) persistedSlot = (
    posted: null,
    dismissed: null,
  );
  _NoticeRead? pendingRead;
  _ChatNotice(this.title, this.scope);
  Map<String, dynamic> toJson() => {
    'title': title,
    'scope': scope,
    'result': renderedResult?.toJson(),
    'inputs': inputs.map((v) => v.toJson()).toList(),
    'dismissed': dismissed,
    'posted': posted,
    'rendered': rendered,
  };
}

typedef _NotificationPolicy = ({
  bool completed,
  bool attention,
  bool inbox,
  bool previews,
});

/// One durable state per scoped chat. Rendering and writes are serialized so a
/// delayed permission check or stale read callback cannot replace a newer state.
class ChatNotificationCoordinator {
  final _activity = ValueNotifier<ChatNoticeActivity?>(null);
  ValueListenable<ChatNoticeActivity?> get activity => _activity;
  int _activitySequence = 0;
  bool _activityClosed = false;

  void _publishActivity(
    String chat,
    NotificationFocus focus,
    ConversationActivityKind kind,
  ) {
    if (_activityClosed) return;
    final RecentConversationKey key;
    try {
      key = switch (NotificationTarget.parse(chat)) {
        ChatNotificationTarget(:final key) => RecentConversationKey.chat(key),
        NotificationRoomTarget(:final room) => RecentConversationKey.group(
          room.key,
        ),
      };
    } on Object {
      return;
    }
    _activity.value = ChatNoticeActivity(
      key: key,
      kind: kind,
      identity: focus.identity,
      sequence: ++_activitySequence,
    );
  }

  static const storageKey = 'chat_notification_state';
  final SharedPreferences preferences;
  final AppPreferences appPreferences;
  final TurnNotificationSink sink;
  final Map<String, _ChatNotice> _chats = {};
  Future<void> _tail = Future.value();
  _NotificationPolicy? _lastPreferencePolicy;
  ChatNotificationCoordinator(
    this.preferences,
    this.sink, {
    required this.appPreferences,
  }) {
    final state = appPreferences.current;
    if ([
      AppPreferenceField.completedNotifications,
      AppPreferenceField.attentionNotifications,
      AppPreferenceField.inboxNotifications,
      AppPreferenceField.notificationPreviews,
    ].every(state.isFieldCurrent)) {
      _lastPreferencePolicy = _currentPreferencePolicy;
    }
    final stored = preferences.getString(storageKey);
    if (stored == null) return;
    try {
      for (final entry
          in (jsonDecode(stored) as Map<String, dynamic>).entries) {
        final data = Map<String, dynamic>.from(entry.value);
        final state = _ChatNotice(
          data['title'] as String,
          data['scope'] as String,
        );
        state.result = data['result'] == null
            ? null
            : _NoticeResult.fromJson(Map<String, dynamic>.from(data['result']));
        state.renderedResult = state.result;
        state.persistedResult = state.result;
        state.inputs = (data['inputs'] as List)
            .map(
              (v) => NotificationInput.fromJson(Map<String, dynamic>.from(v)),
            )
            .toList();
        state.dismissed = data['dismissed'] as String?;
        state.posted = data['posted'] as String?;
        state.persistedSlot = (
          posted: state.posted,
          dismissed: state.dismissed,
        );
        state.rendered = data['rendered'] as String?;
        _chats[entry.key] = state;
      }
    } on Object {
      // Invalid local state cannot be used to target a request.
      _chats.clear();
    }
  }

  Future<void> _write({NotificationSettlementPhase? phase}) async {
    Future<void> save() async {
      final saved = await preferences.setString(
        storageKey,
        jsonEncode(_chats.map((key, value) => MapEntry(key, value.toJson()))),
      );
      if (!saved) throw StateError('Notification state was not saved');
    }

    if (CompletionDiagnostics.enabled) {
      await measureNotificationSettlementPhases({
        ?phase,
        for (final state in _chats.values)
          if (state.pendingRead?.stage
              case _ReadStage.journalRead || _ReadStage.journalNative)
            state.pendingRead!.stage.phase,
      }, save);
    } else {
      await save();
    }
    for (final state in _chats.values) {
      state.persistedResult = state.renderedResult;
      state.persistedSlot = (posted: state.posted, dismissed: state.dismissed);
      final read = state.pendingRead;
      switch (read?.stage) {
        case _ReadStage.journalRead:
          read!.stage = _ReadStage.updateNative;
        case _ReadStage.journalNative:
          state.pendingRead = null;
          if (read!.failedStage case final failedStage?) {
            recordNotificationSettlement(
              failedStage.phase,
              NotificationSettlementOutcome.recovered,
            );
          }
        case _ReadStage.updateNative:
        case null:
          break;
      }
    }
  }

  Future<void> _serialize(Future<void> Function() work) {
    final next = _tail.then((_) async {
      final policy = _currentPreferencePolicy;
      var stable = true;
      void observePolicy() {
        // A render can admit different facts after permission yields. Once
        // changed, an ABA return cannot acknowledge that operation as stable.
        if (_currentPreferencePolicy != policy) stable = false;
      }

      appPreferences.state.addListener(observePolicy);
      try {
        await work();
      } catch (_) {
        // Delivery may succeed without journal confirmation. Every operation
        // leaves a queued or explicit refresh eligible after an uncertain write.
        _lastPreferencePolicy = null;
        rethrow;
      } finally {
        if (!stable || _currentPreferencePolicy != policy) {
          _lastPreferencePolicy = null;
        }
        appPreferences.state.removeListener(observePolicy);
      }
    });
    _tail = next.catchError((Object _) {});
    return next;
  }

  NotificationFocus? resultFor(String chat) => _chats[chat]?.result?.focus;

  Future<void> receiveGroupAnswer(GroupAnswerNotification value) => result(
    chat: jsonEncode(value.target.toJson()),
    title: value.title,
    scope: '${value.instance} / Group',
    focus: NotificationFocus('answer', '${value.sequence}'),
    content: ChatNotificationContent.reply(value.text),
  );
  Future<void> receiveGroupInputs(GroupInputNotification value) {
    final chat = jsonEncode(value.target.toJson());
    return _serialize(() async {
      // An empty room-input poll cannot redraw or acknowledge a reply delivery.
      if (value.inputs.isEmpty && (_chats[chat]?.inputs.isEmpty ?? true)) {
        return;
      }
      await _replaceInputs(
        chat: chat,
        title: value.title,
        scope: '${value.instance} / Group',
        captured: value.inputs,
        alert: true,
      );
    });
  }

  Future<void> readGroupAnswer(GroupNotificationTarget target, int sequence) =>
      _serialize(() async {
        final chat = jsonEncode(target.toJson());
        final state = _chats[chat];
        if (state == null) return;
        final focus = resultFor(chat) ?? state.pendingRead?.focus;
        final answerSequence = focus == null ? null : int.tryParse(focus.id);
        if (focus?.kind == 'answer' &&
            answerSequence != null &&
            answerSequence <= sequence) {
          await _readResult(chat, state, focus!.identity);
        }
      });

  Future<void> updateGroupDecision(
    GroupNotificationTarget target,
    NotificationFocus focus, {
    required bool submitting,
    required bool Function() canPublish,
    String? error,
  }) => _serialize(() async {
    if (!canPublish()) return;
    final chat = jsonEncode(target.toJson());
    final state = _chats[chat];
    if (state == null || !state.inputs.any((input) => input.focus == focus)) {
      return;
    }
    state.inputs = [
      for (final input in state.inputs)
        if (input.focus != focus)
          input
        else
          NotificationInput(
            focus: input.focus,
            content: input.content,
            choices: input.choices,
            count: input.count,
            submitting: submitting,
            error: error ?? (submitting ? null : input.error),
          ),
    ];
    await _render(chat, state, alert: false);
    await _write();
  });

  void dispose() {
    if (_activityClosed) return;
    _activityClosed = true;
    _activity.dispose();
  }

  NotificationFocus? focusFor(ProfileSessionKey key) =>
      resultFor(jsonEncode(key.toJson()));
  List<NotificationInput> pendingInputsFor(ProfileSessionKey key) =>
      List.unmodifiable(_chats[jsonEncode(key.toJson())]?.inputs ?? const []);
  Future<void> readTarget(ProfileSessionKey key, String identity) =>
      read(jsonEncode(key.toJson()), identity);
  NotificationInput? inputFor(String chat) => _chats[chat]?.inputs.firstOrNull;
  bool hasNotice(String chat) => _chats[chat]?.posted != null;
  Iterable<String> get chatsWithNotices => _chats.entries
      .where((entry) => entry.value.posted != null)
      .map((entry) => entry.key);

  Future<void> result({
    required String chat,
    required String title,
    required String scope,
    required NotificationFocus focus,
    required ChatNotificationContent content,
    bool alert = true,
  }) => _serialize(() async {
    final state = _chats.putIfAbsent(chat, () => _ChatNotice(title, scope));
    state.title = title;
    state.scope = scope;
    if (state.pendingRead?.focus.identity == focus.identity) return;
    final newlyObserved = state.result?.focus.identity != focus.identity;
    if (!newlyObserved && identical(state.result, state.persistedResult)) {
      return;
    }
    if (newlyObserved) {
      state.resultAlerts = alert;
      state.result = _NoticeResult(focus, content);
    }
    if (newlyObserved &&
        alert &&
        focus.kind == 'answer' &&
        content.category == ChatNotificationCategory.update) {
      _publishActivity(chat, focus, ConversationActivityKind.reply);
    }
    if (!identical(state.result, state.renderedResult)) {
      await _render(
        chat,
        state,
        alert: state.resultAlerts,
        admitBaseline: !state.resultAlerts,
      );
    }
    await _write();
  });

  Future<void> inputs({
    required String chat,
    required String title,
    required String scope,
    required List<NotificationInput> inputs,
    bool alert = true,
  }) {
    final captured = List<NotificationInput>.unmodifiable(inputs);
    return _serialize(
      () => _replaceInputs(
        chat: chat,
        title: title,
        scope: scope,
        captured: captured,
        alert: alert,
      ),
    );
  }

  Future<void> _replaceInputs({
    required String chat,
    required String title,
    required String scope,
    required List<NotificationInput> captured,
    required bool alert,
  }) async {
    final state = _chats.putIfAbsent(chat, () => _ChatNotice(title, scope));
    state.title = title;
    state.scope = scope;
    // Preserve first-seen order across request kinds, refreshes and restarts.
    final previousIdentities = state.inputs
        .map((input) => input.focus.identity)
        .toSet();
    final remaining = {
      for (final input in captured) input.focus.identity: input,
    };
    final ordered = <NotificationInput>[];
    for (final previous in state.inputs) {
      final fresh = remaining.remove(previous.focus.identity);
      if (fresh != null) ordered.add(fresh);
    }
    ordered.addAll(remaining.values);
    state.inputs = ordered;
    final newlyObserved = ordered
        .where((input) => !previousIdentities.contains(input.focus.identity))
        .firstOrNull;
    if (alert && newlyObserved != null) {
      _publishActivity(
        chat,
        newlyObserved.focus,
        ConversationActivityKind.inputNeeded,
      );
    }
    await _render(chat, state, alert: alert);
    await _write();
  }

  Future<void> read(String chat, String identity) => _serialize(() async {
    final state = _chats[chat];
    if (state != null) await _readResult(chat, state, identity);
  });

  Future<void> _readResult(
    String chat,
    _ChatNotice state,
    String identity,
  ) async {
    final focus = resultFor(chat);
    if (focus != null && focus.identity == identity) {
      state.pendingRead = _NoticeRead(focus);
      state.result = null;
      // An answer accepted as read can no longer be restored. The native
      // slot retains its own posted marker until its cleanup settles.
      state.renderedResult = null;
    }
    final read = state.pendingRead;
    if (read == null || read.focus.identity != identity) return;
    await _settleRead(chat, state, read);
  }

  Future<void> _settleRead(
    String chat,
    _ChatNotice state,
    _NoticeRead read,
  ) async {
    try {
      if (read.stage == _ReadStage.journalRead) {
        // Suppress the read answer durably before cancellation. The existing
        // posted marker still lets a restarted process clean up its native slot.
        await _write();
      }
      if (read.stage == _ReadStage.updateNative) {
        final newerResult = state.result;
        if (newerResult != null &&
            identical(newerResult, state.renderedResult)) {
          read.stage = _ReadStage.journalNative;
        } else {
          await _render(
            chat,
            state,
            alert: newerResult != null && state.resultAlerts,
          );
        }
      }
      await _write();
    } catch (_) {
      read.failedStage = read.stage;
      recordNotificationSettlement(
        read.stage.phase,
        NotificationSettlementOutcome.failed,
      );
      rethrow;
    }
  }

  Future<void> retryReads() => _serialize(() async {
    for (final entry in _chats.entries) {
      final read = entry.value.pendingRead;
      if (read == null) continue;
      try {
        await _settleRead(entry.key, entry.value, read);
      } catch (_) {
        // Keep this read pending without delaying other conversations.
      }
    }
  });

  Future<void> dismissed(String chat, String revision) => _serialize(() async {
    final state = _chats[chat];
    if (state == null) return;
    final current = state.posted == revision;
    // The native slot may already display a replacement whose journal write
    // failed. Confirm that replacement before releasing a receipt for a slot
    // the durable journal would still restore.
    final retrying =
        !current &&
        (state.persistedSlot.posted == revision ||
            state.dismissed == revision &&
                state.persistedSlot.dismissed != revision);
    if (current) {
      state.dismissed = revision;
      state.posted = null;
      state.rendered = null;
    } else if (!retrying) {
      return;
    }
    try {
      await _write(phase: NotificationSettlementPhase.journalDismissal);
      if (retrying) {
        recordNotificationSettlement(
          NotificationSettlementPhase.journalDismissal,
          NotificationSettlementOutcome.recovered,
        );
      }
    } catch (_) {
      recordNotificationSettlement(
        NotificationSettlementPhase.journalDismissal,
        NotificationSettlementOutcome.failed,
      );
      rethrow;
    }
  });

  /// Android removes notifications on force-stop. Persisted render equality is
  /// not evidence that the system still displays a slot in a new process.
  /// Only previously posted, still-owned notices qualify for a silent redraw.
  Future<void> restore({required bool Function(String chat) owns}) =>
      _serialize(() async {
        for (final entry in _chats.entries.toList()) {
          final state = entry.value;
          if (!owns(entry.key)) {
            if (state.posted != null) {
              await sink.cancel(
                TurnNotificationService.notificationIdFor(entry.key),
              );
            }
            _chats.remove(entry.key);
            continue;
          }
          if (state.posted == null) continue;
          state.rendered = null;
          await _render(entry.key, state, alert: false);
        }
        await _write();
      });

  _NotificationPolicy get _currentPreferencePolicy {
    final state = appPreferences.current;
    return (
      completed: state.completedNotificationsAllowed,
      attention: state.attentionNotificationsAllowed,
      inbox: state.inboxNotificationsAllowed,
      previews: state.notificationPreviewsAllowed,
    );
  }

  Future<void> refreshPreferences() => _serialize(() async {
    // Unrelated settings observations do not invalidate native render equality.
    // Startup force-redraw is explicitly owned by restore(), not this signal.
    final policy = _currentPreferencePolicy;
    if (policy == _lastPreferencePolicy) return;
    for (final entry in _chats.entries) {
      entry.value.rendered = null;
      await _render(entry.key, entry.value, alert: false);
    }
    await _write();
    // Only a full refresh can acknowledge all chats. The serialized-operation
    // boundary revokes this acknowledgment if any policy changed during it.
    _lastPreferencePolicy = policy;
  });

  bool _categoryAllowed(ChatNotificationContent content) =>
      switch (content.category) {
        ChatNotificationCategory.inbox =>
          appPreferences.current.inboxNotificationsAllowed,
        _ =>
          content.needsAttention
              ? appPreferences.current.attentionNotificationsAllowed
              : appPreferences.current.completedNotificationsAllowed,
      };

  Future<void> _withdraw(String chat, _ChatNotice state) async {
    if (state.posted != null) {
      await sink.cancel(TurnNotificationService.notificationIdFor(chat));
    }
    state.posted = null;
    state.rendered = null;
  }

  Future<void> _render(
    String chat,
    _ChatNotice state, {
    required bool alert,
    bool admitBaseline = false,
  }) async {
    final read = state.pendingRead;
    if (read?.stage == _ReadStage.journalRead) await _write();
    final acknowledged = read?.stage == _ReadStage.updateNative
        ? await measureNotificationSettlementPhases({
            read!.stage.phase,
          }, () => _renderNotice(chat, state, alert: alert))
        : await _renderNotice(chat, state, alert: alert);
    // A quiet baseline intentionally admits history. A quiet redraw that has
    // no existing native slot cannot confirm an earlier failed fresh delivery.
    if (acknowledged || admitBaseline) state.renderedResult = state.result;
    if (read?.stage == _ReadStage.updateNative) {
      read!.stage = _ReadStage.journalNative;
    }
  }

  Future<bool> _renderNotice(
    String chat,
    _ChatNotice state, {
    required bool alert,
  }) async {
    final first = state.inputs.firstOrNull;
    final result = state.result;
    if (first == null && result == null) {
      if (state.posted != null) {
        await sink.cancel(TurnNotificationService.notificationIdFor(chat));
      }
      state.posted = null;
      state.rendered = null;
      return true;
    }
    final content = first?.content ?? result!.content;
    // Known-disabled categories can withdraw without a platform permission read.
    if (!_categoryAllowed(content)) {
      await _withdraw(chat, state);
      return true;
    }
    // The native permission read can yield to a confirmed preference change.
    // Capture dispatch facts only after it settles, before physical delivery.
    final permitted = await sink.notificationsEnabled() != false;
    if (!_categoryAllowed(content)) {
      await _withdraw(chat, state);
      return true;
    }
    if (!permitted) return true;
    final focus = first?.focus ?? result!.focus;
    final revision = first == null
        ? focus.identity
        : jsonEncode(
            state.inputs
                .map((v) => [v.focus.identity, v.count, v.content.preview])
                .toList(),
          );
    // Silent baselines may reconcile existing alerts but never post history.
    if (state.dismissed == revision) return true;
    if (!alert && state.posted == null) return false;
    final preview = appPreferences.current.notificationPreviewsAllowed;
    final counts = <String, int>{};
    for (final input in state.inputs) {
      counts.update(
        input.focus.kind,
        (n) => n + input.count,
        ifAbsent: () => input.count,
      );
    }
    final pending = counts.entries
        .map(
          (e) => switch (e.key) {
            'approval' => '${e.value} approval${e.value == 1 ? '' : 's'}',
            'question' => '${e.value} question${e.value == 1 ? '' : 's'}',
            _ => '${e.value} secure input${e.value == 1 ? '' : 's'}',
          },
        )
        .join(' · ');
    final payload = jsonEncode({
      ...jsonDecode(chat) as Map<String, dynamic>,
      'focus': focus.toJson(),
      'revision': revision,
    });
    final notification = TurnNotification.chat(
      payload: payload,
      chatIdentity: chat,
      title: state.title,
      scopeLabel: state.scope,
      content: content,
      showPreview: preview,
      focus: focus,
      revision: revision,
      choices: preview ? first?.choices ?? const [] : const [],
      pending: pending,
      submitting: first?.submitting ?? false,
      actionError: first?.error,
      alert: alert && state.posted != revision,
    );
    final rendered = jsonEncode(notification.toJson());
    if (state.rendered == rendered) return true;
    await sink.show(notification);
    state.posted = revision;
    state.rendered = rendered;
    return true;
  }
}
