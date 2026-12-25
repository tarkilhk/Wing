part of 'profile_workspace_controller.dart';

class ProfileInputNotification {
  final ProfileSessionKey key;
  final String title;
  final String connectionLabel;
  final List<NotificationInput> inputs;
  final bool alert;
  ProfileInputNotification(
    this.key,
    this.title,
    this.connectionLabel,
    Iterable<NotificationInput> inputs,
    this.alert,
  ) : inputs = List.unmodifiable(inputs);
}

extension ProfileNotificationState on ProfileWorkspaceController {
  Iterable<
    ({ProfileSessionKey? key, String payload, String title, String state})
  >
  get notificationMonitoringChats sync* {
    final seen = <ProfileSessionKey>{};
    for (final group in _groupNotifications.monitoringGroups) {
      yield (
        key: null,
        payload: jsonEncode(
          GroupNotificationTarget(
            WorkspaceScope(
              connectionId: connection.id,
              connectionIdentity: connectionIdentity,
              profileName: 'default',
            ),
            group.roomId,
          ).toJson(),
        ),
        title: group.title,
        state: group.state,
      );
    }
    for (final chat in notificationChats) {
      if (chat.source == 'bot_room') {
        continue;
      }
      final String? state;
      if (chat.runtime.reconnecting && chat.runtime.blocksTurnAdmission) {
        state = 'reconnecting';
      } else if (chat.runtime.approval != null) {
        state = 'needs approval';
      } else if (chat.runtime.pendingQuestion != null ||
          chat.runtime.secureInput != null) {
        state = 'needs input';
      } else if (chat.runtime.blocksTurnAdmission ||
          chat.runtime.commandRunning ||
          chat.composer.observation.draining ||
          chat._subagents.any((s) => !s.isTerminal)) {
        state = 'working';
      } else {
        state = null;
      }
      if (state != null) {
        seen.add(chat.key);
        yield (
          key: chat.key,
          payload: jsonEncode(chat.key.toJson()),
          title: _monitoringChatTitle(chat),
          state: state,
        );
      }
    }
    for (final entry in _backgroundChats.entries) {
      if (_hasLoadedNotificationChat(entry.key, entry.value.sessionId)) {
        continue;
      }
      final state = _uncertainNotificationRuntimes.contains(entry.key)
          ? 'reconnecting'
          : 'working';
      final chat = _notificationSnapshot![entry.key]!.chat;
      if (chat.source == 'bot_room') {
        continue;
      } else {
        if (!seen.add(chat.key)) continue;
        yield (
          key: chat.key,
          payload: jsonEncode(chat.key.toJson()),
          title: _monitoringChatTitle(chat),
          state: state,
        );
      }
    }
    for (final entry in _detachedActivity.entries) {
      final item = entry.value;
      if (item.source == 'bot_room' ||
          (_resources[entry.key.workspace]?.blocksSession(item.sessionId) ??
              false) ||
          !seen.add(entry.key)) {
        continue;
      }
      yield (
        key: entry.key,
        payload: jsonEncode(entry.key.toJson()),
        title: _monitoringTitle(entry.key, item.title, item.source),
        state: _uncertainDetachedWork.contains(entry.key)
            ? 'reconnecting'
            : 'working',
      );
    }
  }

  String _monitoringChatTitle(ProfileChat chat) =>
      _monitoringTitle(chat.key, chat.title, chat.source);

  String _monitoringTitle(ProfileSessionKey key, String title, String? source) {
    if (source == 'desktop' && title == 'Bot Chat') {
      return _discovery?.named(key.workspace.profileName)?.label ??
          key.workspace.profileName;
    }
    if (title.isEmpty || title == 'Hermes session') {
      final sessionId = key.sessionId;
      // Date-prefixed session IDs share their leading characters.
      final shortId = sessionId.length <= 8
          ? sessionId
          : sessionId.substring(sessionId.length - 8);
      return 'Hermes session · $shortId';
    }
    return title;
  }

  Iterable<ProfileChat> get notificationChats =>
      _resources.values.expand((r) => r._chats.values);
  ProfileChat? findNotificationChat(ProfileSessionKey key) =>
      _resources[key.workspace]?._chats[key.sessionId];

  bool _isBotExchangeReply(ProfileChat chat) =>
      _isBotExchangeMessages(chat.reading.messages);

  bool _isBotExchangeMessages(List<Map<String, dynamic>> messages) {
    for (final message in messages.reversed) {
      if (message['role'] != 'user' || isHiddenAnswerMessage(message)) continue;
      final delivery = transcriptUserDelivery(message);
      if (delivery?.kind == 'agent_message') return true;
      // Completion notices and model changes do not replace the initiating
      // message. A later human prompt does: its own answer must still alert.
      if (transcriptNoticeKind(message) != null) continue;
      return false;
    }
    return false;
  }

  Map<String, dynamic>? _latestVisibleAnswer(
    List<Map<String, dynamic>> messages,
  ) => messages.reversed
      .takeWhile((row) => row['role'] != 'user')
      .where(
        (row) =>
            row['role'] == 'assistant' &&
            !isHiddenAnswerMessage(row) &&
            answerMessageText(row).trim().isNotEmpty,
      )
      .firstOrNull;

  Map<String, _SessionChangeDelta>? _parseSessionChangeDeltas(
    Map<String, dynamic> payload,
  ) {
    final changes = payload['changes'];
    final id = payload['broadcast_id'];
    final split = id is String ? id.lastIndexOf(':') : -1;
    if (changes is! List || id is! String || split < 1) return null;
    final epoch = id.substring(0, split);
    final payloadFullRefresh = payload['full_refresh'] == true;
    final parsed = <String, _SessionChangeDelta>{};
    final duplicated = <String>{};
    for (final item in changes) {
      if (item is! Map) continue;
      final profile = item['profile'];
      final sequence = item['seq'];
      if (profile is! String ||
          profile.isEmpty ||
          sequence is! int ||
          sequence < 1) {
        continue;
      }
      if (parsed.containsKey(profile) || duplicated.contains(profile)) {
        parsed.remove(profile);
        duplicated.add(profile);
        continue;
      }
      final rawSessionIds = item['session_ids'];
      final rawDeletedIds = item['deleted_ids'];
      final sessionIds = <String>[];
      final deletedIds = <String>[];
      var validLists = true;
      if (rawSessionIds != null) {
        if (rawSessionIds is! List) {
          validLists = false;
        } else {
          for (final entry in rawSessionIds) {
            if (entry is! String || entry.isEmpty) {
              validLists = false;
              break;
            }
            sessionIds.add(entry);
          }
        }
      }
      if (validLists && rawDeletedIds != null) {
        if (rawDeletedIds is! List) {
          validLists = false;
        } else {
          for (final entry in rawDeletedIds) {
            if (entry is! String || entry.isEmpty) {
              validLists = false;
              break;
            }
            deletedIds.add(entry);
          }
        }
      }
      if (!validLists) continue;
      parsed[profile] = (
        profile: profile,
        epoch: epoch,
        sequence: sequence,
        fullRefresh: payloadFullRefresh || item['full_refresh'] == true,
        treeChanged: item['tree_changed'] != false,
        sessionIds: sessionIds,
        deletedIds: deletedIds,
      );
    }
    return parsed;
  }

  void _clearNotificationSessionDeltas({String? profileName}) {
    if (profileName == null) {
      _notificationConnectionEpoch++;
      _pendingNotificationSessionChanges.clear();
      _notificationSessionNotices.clear();
      return;
    }
    _pendingNotificationSessionChanges.remove(profileName);
    _notificationSessionNotices.remove(profileName);
  }

  void _recordNotifiedAnswerId(ProfileSessionKey key, int messageId) {
    final previous = _notifiedDeltaAnswerIds[key];
    if (previous == null || messageId > previous) {
      _notifiedDeltaAnswerIds[key] = messageId;
    }
  }

  void _observeNotificationSessionNotice(Map<String, dynamic> payload) {
    final deltas = _parseSessionChangeDeltas(payload);
    if (deltas == null) {
      if (payload['full_refresh'] == true) {
        final names = payload['profiles'];
        final targets = names is List && names.isNotEmpty
            ? names.whereType<String>().where((name) => name.isNotEmpty)
            : _notificationBaselineSeeded.keys.map(
                (scope) => scope.profileName,
              );
        for (final name in targets) {
          _pendingNotificationSessionChanges.remove(name);
          _notificationBaselineDirty.add(name);
        }
      }
      return;
    }
    for (final delta in deltas.values) {
      final previous = _notificationSessionNotices[delta.profile];
      if (previous?.epoch == delta.epoch &&
          delta.sequence <= previous!.sequence) {
        continue;
      }
      _notificationSessionNotices[delta.profile] = (
        epoch: delta.epoch,
        sequence: delta.sequence,
      );
      if (delta.fullRefresh) {
        _pendingNotificationSessionChanges.remove(delta.profile);
        _notificationBaselineDirty.add(delta.profile);
        continue;
      }
      if (delta.deletedIds.isNotEmpty) {
        final scope = WorkspaceScope(
          connectionId: connection.id,
          connectionIdentity: connectionIdentity,
          profileName: delta.profile,
        );
        final pending = _pendingNotificationSessionChanges[delta.profile];
        for (final id in delta.deletedIds) {
          pending?.remove(id);
          _notificationSessionMessageCounts.remove(
            ProfileSessionKey(scope, id),
          );
        }
        if (pending != null && pending.isEmpty) {
          _pendingNotificationSessionChanges.remove(delta.profile);
        }
      }
      if (_notificationSnapshot == null || delta.sessionIds.isEmpty) continue;
      final pending = _pendingNotificationSessionChanges.putIfAbsent(
        delta.profile,
        () => <String>{},
      );
      pending.addAll(delta.sessionIds);
      if (pending.length >
          ProfileWorkspaceController._maxNotificationDeltaSessions) {
        _pendingNotificationSessionChanges.remove(delta.profile);
        _notificationBaselineDirty.add(delta.profile);
      }
    }
  }

  void _recordNotificationSessionBaseline(
    WorkspaceScope scope,
    ProfileSessionPage page, {
    bool force = false,
  }) {
    final dirty = _notificationBaselineDirty.remove(scope.profileName);
    if (!force && !dirty && _notificationBaselineSeeded.containsKey(scope)) {
      return;
    }
    final known = <String>{};
    double? cutoff;
    for (final row in page.rows) {
      final id = row['id'];
      if (id is! String || id.isEmpty) continue;
      known.add(id);
      final count = row['message_count'];
      if (count is int) {
        _notificationSessionMessageCounts[ProfileSessionKey(scope, id)] = count;
      }
      final stamp = row['last_active'] ?? row['started_at'];
      if (stamp is num && stamp.isFinite) {
        final value = stamp.toDouble();
        if (cutoff == null || value > cutoff) cutoff = value;
      }
    }
    final complete =
        page.offset == 0 &&
        page.nextOffset == null &&
        page.rows.length >= page.total;
    if (cutoff != null &&
        (_notificationServerClockCutoff == null ||
            cutoff > _notificationServerClockCutoff!)) {
      _notificationServerClockCutoff = cutoff;
    }
    _notificationBaselineSeeded[scope] = (
      complete: complete,
      cutoff: cutoff,
      knownSessionIds: known,
    );
  }

  List<ProfileWorkspaceData> _notificationSessionBaselineTargets(
    ProfileDiscovery profiles, {
    required WorkspaceScope activeScope,
    required bool initial,
  }) {
    final targets = <ProfileWorkspaceData>[];
    for (final profile in profiles.profiles) {
      final resource = _resource(profile.name);
      final dirty = _notificationBaselineDirty.contains(profile.name);
      final needsSeed =
          dirty ||
          (initial &&
              resource.scope == activeScope &&
              !_notificationBaselineSeeded.containsKey(resource.scope));
      if (needsSeed) targets.add(resource);
    }
    return targets;
  }

  Future<void> _seedNotificationSessionBaselines(
    List<ProfileWorkspaceData> targets,
    int connectionEpoch,
  ) async {
    if (targets.isEmpty) return;
    await Future.wait(
      targets.map((resource) async {
        try {
          final page = await resource.gateway.sessions(
            visibility: SessionVisibility.chats,
            limit: 100,
          );
          if (_closed || connectionEpoch != _notificationConnectionEpoch) {
            return;
          }
          _recordNotificationSessionBaseline(resource.scope, page, force: true);
        } catch (_) {
          // Keep the profile unseeded/dirty without failing notification
          // reconciliation or inventing alerts on unverified history.
        }
      }),
    );
  }

  Future<void> _reconcileNotificationSessionDeltas({
    required ProfileDiscovery profiles,
    required List<Map<String, dynamic>> activeRows,
    required Set<ProfileSessionKey> retiredWorking,
    required Set<ProfileSessionKey> handledSessions,
    required int connectionEpoch,
  }) async {
    if (_pendingNotificationSessionChanges.isEmpty) return;
    final profileNames = profiles.profiles.map((p) => p.name).toSet();
    final activeNonIdleSessionIds = <String>{};
    final idleRuntimeBySessionId = <String, String?>{};
    for (final row in activeRows) {
      final sessionId = row['session_key'] as String;
      final runtimeId = row['id'] as String;
      final status = row['status'] as String;
      final sideTasks = row['side_tasks_running'] as int? ?? 0;
      if (status != 'idle' || sideTasks > 0) {
        activeNonIdleSessionIds.add(sessionId);
        idleRuntimeBySessionId.remove(sessionId);
      } else if (!activeNonIdleSessionIds.contains(sessionId)) {
        idleRuntimeBySessionId.update(
          sessionId,
          (existing) => existing == runtimeId ? runtimeId : null,
          ifAbsent: () => runtimeId,
        );
      }
    }

    final work = <String, List<String>>{};
    for (final entry in _pendingNotificationSessionChanges.entries.toList()) {
      if (!profileNames.contains(entry.key)) {
        _pendingNotificationSessionChanges.remove(entry.key);
        continue;
      }
      work[entry.key] = entry.value.toList();
    }

    for (final MapEntry(key: profileName, value: candidates) in work.entries) {
      if (_closed || connectionEpoch != _notificationConnectionEpoch) return;
      final owner = _resource(profileName);
      for (final sessionId in candidates) {
        if (_closed || connectionEpoch != _notificationConnectionEpoch) return;
        final pending = _pendingNotificationSessionChanges[profileName];
        pending?.remove(sessionId);
        if (pending != null && pending.isEmpty) {
          _pendingNotificationSessionChanges.remove(profileName);
        }
        final key = ProfileSessionKey(owner.scope, sessionId);
        if (owner.blocksSession(sessionId) ||
            handledSessions.contains(key) ||
            activeNonIdleSessionIds.contains(sessionId) ||
            _detachedActivity.containsKey(key)) {
          continue;
        }
        final existing = owner._chats[sessionId];
        if (existing != null &&
            (!existing.runtime.offline ||
                existing.runtime.blocksTurnAdmission ||
                existing.runtime.opening ||
                existing.runtime.reconnecting ||
                existing.composer.observation.sending ||
                _current?.chat == existing)) {
          continue;
        }

        final Map<String, dynamic>? metadata;
        try {
          metadata = await owner.gateway.sessionMetadata(sessionId);
        } on FormatException {
          continue;
        } catch (_) {
          if (!_closed && connectionEpoch == _notificationConnectionEpoch) {
            _pendingNotificationSessionChanges
                .putIfAbsent(profileName, () => <String>{})
                .add(sessionId);
          }
          continue;
        }
        if (_closed || connectionEpoch != _notificationConnectionEpoch) return;
        if (metadata == null) continue;
        if (metadata['archived'] == true) continue;
        final source = metadata['source'] is String
            ? metadata['source'] as String
            : null;
        if (!SessionVisibility.chats.includes(
          source,
          hidden: metadata['hidden'] == true,
        )) {
          continue;
        }

        final messageCount = metadata['message_count'];
        final baseline = _notificationBaselineSeeded[owner.scope];
        final wasKnownAtBaseline =
            baseline?.knownSessionIds.contains(sessionId) ?? false;
        final previousCount = _notificationSessionMessageCounts[key];
        final wasRetiredWorking = retiredWorking.contains(key);
        final serverCutoff = baseline?.cutoff ?? _notificationServerClockCutoff;
        var requireTimestampProof = false;
        var provenNewActivity = false;
        if (messageCount is int) {
          if (previousCount != null) {
            if (messageCount <= previousCount) continue;
            provenNewActivity = true;
          } else if (!wasKnownAtBaseline && (baseline?.complete ?? false)) {
            if (messageCount <= 0) continue;
            provenNewActivity = true;
          } else if (wasRetiredWorking) {
            if (messageCount <= 0) continue;
            provenNewActivity = true;
          } else if (!wasKnownAtBaseline && serverCutoff != null) {
            final startedAt = metadata['started_at'];
            if (startedAt is num &&
                startedAt.isFinite &&
                startedAt.toDouble() > serverCutoff) {
              if (messageCount <= 0) continue;
              provenNewActivity = true;
            } else {
              requireTimestampProof = true;
            }
          } else {
            _notificationSessionMessageCounts[key] = messageCount;
            continue;
          }
        } else if (wasRetiredWorking) {
          provenNewActivity = true;
        } else {
          continue;
        }

        final ProfileHistoryPage history;
        try {
          history = await owner.gateway.history(
            sessionId,
            limit: 20,
            inlineImages: false,
          );
        } on FormatException {
          continue;
        } catch (_) {
          if (!_closed && connectionEpoch == _notificationConnectionEpoch) {
            _pendingNotificationSessionChanges
                .putIfAbsent(profileName, () => <String>{})
                .add(sessionId);
          }
          continue;
        }
        if (_closed || connectionEpoch != _notificationConnectionEpoch) return;
        final currentLoaded = owner._chats[sessionId];
        if (currentLoaded != null &&
            (!currentLoaded.runtime.offline ||
                currentLoaded.runtime.blocksTurnAdmission ||
                currentLoaded.runtime.opening ||
                currentLoaded.runtime.reconnecting ||
                currentLoaded.composer.observation.sending ||
                _current?.chat == currentLoaded)) {
          continue;
        }

        final rows = answerHistoryRows(history.rows);
        if (messageCount is int) {
          _notificationSessionMessageCounts[key] = messageCount;
        }
        final answer = _latestVisibleAnswer(rows);
        if (answer == null) continue;
        final answerId = answer['id'];
        if (answerId is! int) continue;
        if (requireTimestampProof) {
          final stamp = answer['timestamp'];
          if (stamp is! num ||
              !stamp.isFinite ||
              serverCutoff == null ||
              stamp.toDouble() <= serverCutoff) {
            _recordNotifiedAnswerId(key, answerId);
            continue;
          }
          provenNewActivity = true;
        }
        if (!provenNewActivity) continue;
        if (_isBotExchangeMessages(rows)) {
          _recordNotifiedAnswerId(key, answerId);
          continue;
        }
        final lastNotified = _notifiedDeltaAnswerIds[key];
        final currentLoadedMaxId = currentLoaded?.reading.messages
            .map((row) => row['id'])
            .whereType<int>()
            .fold<int?>(null, (max, id) => max == null || id > max ? id : max);
        if ((lastNotified != null && answerId <= lastNotified) ||
            (currentLoadedMaxId != null && answerId <= currentLoadedMaxId) ||
            notificationResultFor?.call(key)?.messageId == answerId) {
          _recordNotifiedAnswerId(key, answerId);
          continue;
        }

        _recordNotifiedAnswerId(key, answerId);
        final rawTitle = metadata['title'];
        final title = rawTitle is String && rawTitle.trim().isNotEmpty
            ? rawTitle.trim()
            : 'Hermes session';
        final focusOwner =
            idleRuntimeBySessionId[sessionId] ?? 'durable:$sessionId';
        _enqueueAttentionNotification(
          ProfileNotification(
            key: key,
            title: title,
            connectionLabel: connection.label,
            content: ChatNotificationContent.reply(answerMessageText(answer)),
            focus: NotificationFocus(
              'answer',
              '$focusOwner:$answerId',
              messageId: answerId,
            ),
          ),
        );
      }
    }
  }

  List<NotificationInput> _notificationInputs(ProfileChat chat) {
    final result = <NotificationInput>[];
    final observation = chat.runtime;
    for (final issued in observation.approvals) {
      final request = issued.request;
      result.add(
        NotificationInput(
          focus: NotificationFocus('approval', issued.requestId),
          content: ChatNotificationContent.approval(
            request.notificationPreview,
            request.description,
          ),
          choices: request.choices.map((v) => v.wireValue).toList(),
          submitting:
              observation.approvalResponding &&
              identical(issued.correlation, observation.approval?.correlation),
          error: observation.decisionErrorRequestId == issued.requestId
              ? observation.decisionError
              : null,
        ),
      );
    }
    final question = observation.pendingQuestion;
    if (question != null) {
      final choices = question.choices.join(' · ');
      result.add(
        NotificationInput(
          focus: NotificationFocus('question', question.requestId),
          content: ChatNotificationContent.input(
            '${question.question}${choices.isEmpty ? '' : '\n$choices'}',
          ),
          count: observation.questions!.pendingCount,
        ),
      );
    }
    final secure = chat.runtime.secureInput;
    if (secure != null) {
      result.add(
        NotificationInput(
          focus: NotificationFocus('secure', secure.requestId),
          content: ChatNotificationContent.secureInput,
          submitting: chat.runtime.secureResponding,
        ),
      );
    }
    return result;
  }

  void _publishNotificationInputs(
    ProfileChat chat, {
    bool? alert,
    bool confirmedSnapshot = false,
  }) {
    if (chat.source == 'bot_room') return;
    final inputs = _notificationInputs(chat);
    final fingerprint = jsonEncode(inputs.map((v) => v.toJson()).toList());
    final savedInputs = _notificationInputsFor?.call(chat.key) ?? const [];
    final reconcileSaved =
        confirmedSnapshot &&
        savedInputs.isNotEmpty &&
        fingerprint != jsonEncode(savedInputs.map((v) => v.toJson()).toList());
    if (fingerprint == chat._notificationInputFingerprint && !reconcileSaved) {
      return;
    }
    final established = chat._notificationInputFingerprint != null;
    chat._notificationInputFingerprint = fingerprint;
    if (!established && inputs.isEmpty && !reconcileSaved) return;
    final quiet = chat._notificationInputsQuiet;
    chat._notificationInputsQuiet = false;
    final callback = onNotificationInputs;
    if (callback != null) {
      _trackNotificationWork(
        () => callback(
          ProfileInputNotification(
            chat._key,
            chat._title,
            connection.label,
            inputs,
            alert ?? (established && !quiet),
          ),
        ),
      );
    }
  }

  void _trackNotificationWork(Future<void> Function() callback) {
    _pendingNotifications++;
    unawaited(
      Future<void>.sync(callback).catchError((Object _) {}).whenComplete(() {
        _pendingNotifications--;
        if (!_closed) _changed();
      }),
    );
  }

  void notificationAnswerRead(ProfileChat chat, NotificationFocus target) {
    if (_closed ||
        !visible ||
        _current?.chat != chat ||
        chat.runtime.opening ||
        chat.runtime.offline ||
        chat.reading.historyLoading ||
        chat.reading.historyError != null ||
        chat.reading.notificationReadTarget?.identity != target.identity) {
      return;
    }
    if (!chat.reading.acknowledgeNotificationRead(target)) return;
    final callback = onNotificationRead;
    if (callback != null) {
      _trackNotificationWork(() => callback(chat._key, target.identity));
    }
  }

  /// The application captured the original scoped target before navigation.
  void revealNotification(ProfileSessionKey key, NotificationFocus? focus) {
    if (_closed || !owns(key)) return;
    final chat = findNotificationChat(key);
    if (chat == null) return;
    chat.reading.revealNotification(focus);
    chat.reading.restoreNotificationReadTarget(
      notificationResultFor?.call(key),
    );
  }

  /// Reconcile only notification-bearing chats. Caller owns watcher cadence.
  Future<void> reconcileNotificationRequests(
    Set<ProfileSessionKey> keys,
  ) async {
    final source = _current;
    if (source != null) unawaited(_refreshDetachedWork(source));
    Future<Map<String, dynamic>>? activeSnapshot;
    for (final key in keys) {
      if (_closed) return;
      if (!owns(key)) continue;
      final savedInputs = _notificationInputsFor?.call(key) ?? const [];
      var chat = findNotificationChat(key);
      if (chat != null &&
          (chat.runtime.opening ||
              chat.runtime.reconnecting ||
              chat.runtime.approvalResponding ||
              chat.runtime.secureResponding)) {
        continue;
      }
      if (savedInputs.isNotEmpty && (chat == null || chat.runtime.offline)) {
        try {
          chat = await loadNotificationApproval(key);
        } catch (_) {
          // An unavailable saved target does not establish remote resolution.
          continue;
        }
      }
      if (chat == null ||
          chat.runtime.offline ||
          chat.runtime.opening ||
          chat.runtime.reconnecting ||
          chat.runtime.approvalResponding ||
          chat.runtime.secureResponding) {
        continue;
      }
      if (chat.runtime.approval == null &&
          chat.runtime.questions == null &&
          chat.runtime.secureInput == null &&
          _notificationInputsFor?.call(key).isNotEmpty != true) {
        continue;
      }
      final resource = _owned(chat);
      final runtime = chat.runtime.runtimeId;
      final read = _captureResume(resource, chat, startRead: false);
      final before = jsonEncode(
        _notificationInputs(chat).map((v) => v.toJson()).toList(),
      );
      try {
        // The active-list mapping corroborates the runtime; an unknown runtime's
        // empty replay alone must never be interpreted as successful resolution.
        activeSnapshot ??= resource.gateway.call('session.active_list', {});
        final active = await activeSnapshot;
        final sessions = ProfileGateway.records(active['sessions']);
        if (!sessions.any(
          (row) => row['id'] == runtime && row['session_key'] == key.sessionId,
        )) {
          continue;
        }
        if (resource.gateway.canonical.session(runtime) == null) {
          await _recoverCanonicalSnapshot(chat);
          continue;
        }
        final cursor = resource.gateway.canonical.replay(runtime);
        final snapshot = await resource.gateway.call(
          'session.events.since',
          cursor,
        );
        if (snapshot['snapshot_required'] == true ||
            snapshot['truncated'] == true ||
            snapshot['replay_epoch'] != cursor['replay_epoch']) {
          await _recoverCanonicalSnapshot(chat);
          continue;
        }
        if (_closed ||
            !read.current() ||
            chat.runtime.runtimeId != runtime ||
            snapshot['open_requests'] is! List ||
            before !=
                jsonEncode(
                  _notificationInputs(chat).map((v) => v.toJson()).toList(),
                )) {
          continue;
        }
        for (final row in ProfileGateway.records(snapshot['events'])) {
          final event = WsClient.parseGatewayEvent(row);
          if (event != null && event.sessionId == runtime) {
            _event(resource, event);
          }
        }
        if (resource.gateway.canonical.needsSnapshot(runtime)) continue;
        chat._runtime.reconcileOpenRequests(snapshot['open_requests']);
        await _refreshApprovals(chat, notifyNew: true);
        _publishNotificationInputs(chat, confirmedSnapshot: true);
        _changed();
      } catch (_) {
        // Failure/absence of a valid snapshot leaves the notice and request intact.
      }
    }
  }
}
