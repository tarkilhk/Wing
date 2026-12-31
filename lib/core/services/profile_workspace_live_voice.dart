part of 'profile_workspace_controller.dart';

extension WorkspaceLiveVoice on ProfileWorkspaceController {
  void _observeVoiceAdmission(ProfileChat chat, CanonicalAdmission receipt) {
    chat.reading.observeVoiceAdmission(receipt.inputId, receipt.id);
    for (final voice
        in _liveVoiceChats[chat] ?? const <_WorkspaceLiveVoiceConversation>{}) {
      voice.observeAdmission(receipt);
    }
  }

  String? _prepareVoiceReplacement(
    ProfileChat chat,
    String admission,
    String submission,
  ) {
    chat.reading.registerVoiceReplacement(admission, submission);
    String? context;
    for (final voice
        in _liveVoiceChats[chat] ?? const <_WorkspaceLiveVoiceConversation>{}) {
      context = voice.prepareReplacement(admission, submission) ?? context;
    }
    return context;
  }

  LiveVoiceConversation liveVoiceConversation(ProfileChat chat) {
    final resource = _commandOwner(chat);
    if (chat.runtime.offline ||
        chat.readOnlyReason != null ||
        chat.runtime.opening) {
      throw StateError('Connect to this chat before starting voice.');
    }
    final conversation = _WorkspaceLiveVoiceConversation(this, resource, chat);
    (_liveVoiceChats[chat] ??= {}).add(conversation);
    _changed();
    return conversation;
  }
}

class _WorkspaceLiveVoiceConversation implements LiveVoiceConversation {
  _WorkspaceLiveVoiceConversation(this.owner, this.resource, this.chat)
    : key = chat.key,
      _runtime = chat.runtime.runtimeId;
  final ProfileWorkspaceController owner;
  final ProfileWorkspaceData resource;
  final ProfileChat chat;
  final String _runtime;
  final _submissions = <String, String>{};
  final _admissions = <String, String>{};
  final _results = <String, String>{};
  final _pendingSteers = <String>{};
  final _completed = <String, String>{};
  final _requestContexts = <String, String>{};

  String? prepareReplacement(String admission, String submission) {
    if (!available) return null;
    final delegation = _admissions[admission];
    if (delegation == null) return null;
    // Hermes replaces queued work with a new native identity. Bind it before
    // dispatch so even a completion before the replace ACK reaches this call.
    _submissions[submission] = delegation;
    return _requestContexts[delegation];
  }

  void observeAdmission(CanonicalAdmission receipt) {
    final delegation = _submissions.remove(receipt.inputId);
    if (delegation == null) return;
    _admissions[receipt.id] = delegation;
    final result = _results.remove(receipt.id);
    if (result != null) _completed[delegation] = result;
    if (_submissions.isEmpty && _pendingSteers.isEmpty) _results.clear();
  }

  void observeCompletion(Object? admission, String text) {
    if (!available || admission is! String || text.isEmpty) return;
    if (_pendingSteers.contains(admission)) {
      _results[admission] = text;
      return;
    }
    final delegation = _admissions[admission];
    if (delegation != null) {
      _completed[delegation] = text;
    } else if (_submissions.isNotEmpty) {
      // Completion can precede the submit ACK. This is only a call-local
      // transport buffer; Hermes remains the owner of work and saved history.
      _results[admission] = text;
    }
  }

  bool _released = false;
  LiveVoiceCapabilities? _preflight;
  @override
  final ProfileSessionKey key;
  @override
  String get title => chat.title;
  @override
  bool get available =>
      !_released &&
      !owner._closed &&
      chat.key == key &&
      chat.runtime.runtimeId == _runtime &&
      identical(owner._resources[key.workspace], resource) &&
      identical(resource._chats[key.sessionId], chat) &&
      !resource.blocksSession(key.sessionId);
  void _requireAvailable() {
    if (!available) {
      throw StateError('The voice conversation is no longer available.');
    }
    owner._commandOwner(chat);
  }

  static const _maxVoiceContextChars = 8000;
  static const _maxVoiceTurnChars = 1200;
  static const _maxVoiceTurns = 12;
  static final _inlineDataImageUri = RegExp(
    r'data:image/[a-zA-Z0-9.+-]+;base64,[A-Za-z0-9+/=_-]+',
  );

  static bool _isTrailSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

  static String _safePrefix(String text, int maxUnits) {
    if (text.length <= maxUnits) return text;
    var end = maxUnits;
    if (end > 0 && _isTrailSurrogate(text.codeUnitAt(end))) end--;
    return text.substring(0, end);
  }

  static String _safeSuffix(String text, int maxUnits) {
    if (text.length <= maxUnits) return text;
    var start = text.length - maxUnits;
    if (start < text.length && _isTrailSurrogate(text.codeUnitAt(start))) {
      start++;
    }
    return text.substring(start);
  }

  static String _boundTurnText(String text) {
    if (text.length <= _maxVoiceTurnChars) return text;
    const marker = '\n…\n';
    const headChars = 400;
    const tailChars = _maxVoiceTurnChars - headChars - marker.length;
    return '${_safePrefix(text, headChars).trimRight()}$marker'
        '${_safeSuffix(text, tailChars).trimLeft()}';
  }

  List<({String role, String text})> _recentVisibleTurns() {
    final selected = <({String role, String text})>[];
    var used = 0;
    const budget = _maxVoiceContextChars - 512;
    for (var i = chat.reading.messages.length - 1; i >= 0; i--) {
      if (selected.length >= _maxVoiceTurns) break;
      final message = chat.reading.messages[i];
      if (isHiddenAnswerMessage(message)) continue;
      final role = answerMessageDisplayRole(message);
      if (role == null || (role != 'user' && role != 'assistant')) continue;
      final raw =
          (role == 'user'
                  ? answerMessageDisplayText(message)
                  : answerMessageInspectionText(message))
              .replaceAll(_inlineDataImageUri, '[image]')
              .trim();
      if (raw.isEmpty) continue;
      final bounded = _boundTurnText(raw);
      final addition = selected.isEmpty ? bounded.length : bounded.length + 1;
      if (used + addition > budget) {
        if (selected.isEmpty && budget > 0) {
          selected.add((role: role, text: _safeSuffix(bounded, budget)));
        }
        break;
      }
      selected.add((role: role, text: bounded));
      used += addition;
    }
    return selected.reversed.toList(growable: false);
  }

  String get _chatDescription =>
      _safePrefix('Current chat: $title. $workStatus', 512);

  @override
  Map<String, String> get completedReplies => Map.unmodifiable(_completed);

  @override
  String get workStatus => chat.runtime.offline
      ? 'Hermes is reconnecting. Task status is not confirmed.'
      : chat.runtime.needsInput
      ? 'Hermes needs input in the chat. Open it to review the request.'
      : chat.runtime.executionActive
      ? 'Hermes is still working${chat.runtime.tool == null ? '.' : ' with ${chat.runtime.tool}.'}'
      : chat.composer.observation.queue.isNotEmpty
      ? 'There are queued messages in the chat.'
      : 'Hermes is idle.';

  static String _unavailableMessage(Map<dynamic, dynamic> gptLive) {
    final auth = gptLive['auth'];
    return switch (auth) {
      'subscription' =>
        'GPT-Live is set to ChatGPT subscription in this profile. Sign in to OpenAI Codex, or switch to OpenAI API key in Profile → Voice.',
      'api_key' =>
        'GPT-Live is set to OpenAI API key in this profile. Add an OpenAI API key in Profile → Providers, or change the account mode in Profile → Voice.',
      'nous' =>
        'GPT-Live is set to Nous credits in this profile. Sign in to a paid Nous account, or change the account mode in Profile → Voice.',
      _ =>
        'Configure a ChatGPT sign-in, OpenAI API key, or paid Nous account in this Hermes profile to start GPT-Live voice.',
    };
  }

  Future<String?> _readProfileSoulFallback() async {
    try {
      final response = await resource.gateway.read(
        'profiles/${Uri.encodeComponent(key.workspace.profileName)}/soul',
      );
      final exists = response['exists'];
      final content = response['content'];
      if (exists == true && content is String && content.trim().isNotEmpty) {
        return content;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static LiveVoiceStartException _mapHttpError(
    DashboardHttpException error, {
    required bool negotiating,
  }) {
    // Never display raw provider bodies: they may contain account or key details.
    final detail = error.responseDetail;
    final apiKeyRejected =
        detail is Map && detail['kind'] == 'api_key_rejected';
    final message = switch (error.statusCode) {
      404 || 405 =>
        'This Hermes server does not support native GPT-Live voice. Update Hermes to start live voice.',
      400 || 413 =>
        'The voice provider could not accept this chat’s startup context.',
      401 || 403 when !negotiating =>
        'Wing could not access live voice on Hermes. Reconnect this server in Connection settings.',
      401 || 403 =>
        'The voice provider did not authorize this session. Check this Hermes profile’s ChatGPT sign-in or OpenAI API key.',
      429 =>
        'Voice is limited right now. Check your ChatGPT voice allowance or OpenAI API quota before trying again.',
      502 when apiKeyRejected =>
        'OpenAI rejected this profile’s API key. Replace it in Profile → Providers.',
      503 =>
        'GPT-Live needs a ChatGPT sign-in, OpenAI API key, or paid Nous account in this Hermes profile.',
      _ =>
        'Hermes could not establish the voice connection. Check its logs and try again.',
    };
    return LiveVoiceStartException(
      message,
      videoOfferRejected:
          negotiating && isVideoOfferRejection(error.statusCode, detail),
    );
  }

  @override
  Future<LiveVoiceCapabilities> preflight() async {
    _requireAvailable();
    try {
      final status = await resource.gateway.read('audio/voice-live/status');
      _requireAvailable();
      final engines = status['engines'];
      final gptLive = engines is Map ? engines['gpt-live'] : null;
      if (status['ok'] != true || gptLive is! Map) {
        throw const LiveVoiceStartException(
          'This Hermes server does not support native GPT-Live voice. Update Hermes.',
        );
      }
      if (gptLive['available'] != true) {
        throw LiveVoiceStartException(_unavailableMessage(gptLive));
      }
      final capabilities = resolveLiveVoiceCapabilities(gptLive);
      _preflight = capabilities;
      return capabilities;
    } on DashboardHttpException catch (error) {
      throw _mapHttpError(error, negotiating: false);
    }
  }

  @override
  Future<Map<String, dynamic>> negotiate(String offer) async {
    _requireAvailable();
    const route = 'audio/voice-live';
    if (_preflight == null) {
      await preflight();
      _requireAvailable();
    }
    var negotiating = false;
    try {
      String? prompt;
      String? soul;
      try {
        final info = await resource.gateway.call('session.info', {
          'session_id': _runtime,
        });
        _requireAvailable();
        prompt = info['system_prompt'] as String?;
      } catch (_) {
        // Fresh or transiently busy runtimes may not expose session.info yet.
      }
      if (prompt == null || prompt.isEmpty) {
        try {
          final saved = await resource.gateway.sessionMetadata(key.sessionId);
          _requireAvailable();
          prompt = saved?['system_prompt'] as String?;
        } catch (_) {
          // Brand-new chats have no saved session metadata yet.
        }
      }
      if (prompt == null || prompt.isEmpty) {
        soul = await _readProfileSoulFallback();
        _requireAvailable();
      }
      final historyItems = buildLiveVoiceStartupHistory(
        systemPrompt: prompt,
        soulMarkdown: soul,
        chatDescription: _chatDescription,
        turns: _recentVisibleTurns(),
      );
      negotiating = true;
      final response = await resource.gateway
          .postOwned(
            '$route/session',
            {'engine': 'gpt-live', 'sdp': offer, 'history': historyItems},
            canDispatch: () => available,
            onDispatched: () {},
          )
          .timeout(const Duration(seconds: 70));
      if (!available) {
        final releaseId = response['release_id'];
        if (releaseId is String && releaseId.isNotEmpty) {
          unawaited(releaseSession(releaseId));
        }
      }
      _requireAvailable();
      return response;
    } on DashboardHttpException catch (error) {
      throw _mapHttpError(error, negotiating: negotiating);
    }
  }

  @override
  Future<void> releaseSession(String releaseId) async {
    if (releaseId.isEmpty) return;
    try {
      await resource.gateway
          .postOwned(
            'audio/voice-live/release',
            {'engine': 'gpt-live', 'release_id': releaseId},
            canDispatch: () => true,
            onDispatched: () {},
          )
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      // Best effort: the Nous gateway's sweep settles any unconfirmed close.
    }
  }

  @override
  Future<String> delegate(
    String action,
    String text, {
    String voiceContext = '',
    required String delegationId,
  }) async {
    _requireAvailable();
    switch (action) {
      case 'status':
        return workStatus;
      case 'stop':
        if (!chat.runtime.executionActive) {
          return 'There is no running task to stop. $workStatus';
        }
        await owner.stop(chat, holdQueue: false);
        return 'The stop request was sent to Hermes.';
      case 'request':
        final id = delegationId;
        final running = resource.gateway.canonical
            .session(_runtime)
            ?.pending
            .where((row) => row.status == 'started' && !row.steering)
            .firstOrNull;
        if (chat.runtime.canSteer && running != null) {
          _pendingSteers.add(running.id);
          bool accepted;
          try {
            accepted = await owner._steerRuntime(
              chat,
              text,
              selected: const [],
            );
          } finally {
            _pendingSteers.remove(running.id);
          }
          if (accepted) {
            _admissions[running.id] = id;
            final result = _results.remove(running.id);
            if (result != null) _completed[id] = result;
            owner._changed();
          }
          return accepted
              ? 'Hermes accepted your request while continuing its task.'
              : 'Hermes did not accept the request.';
        }
        if (text.trim().isEmpty) {
          throw const FormatException('Empty voice request');
        }
        final submission = const Uuid().v4();
        chat.reading.registerVoiceSubmission(submission);
        _submissions[submission] = id;
        _requestContexts[id] = voiceContext;
        try {
          await chat.composer.enqueueExternal(
            text,
            voiceContext: voiceContext,
            submissionId: submission,
          );
        } catch (_) {
          _submissions.remove(submission);
          rethrow;
        }
        unawaited(owner._drainQueuedPrompts(chat));
        return 'Your request was added to the current chat. $workStatus';
      default:
        throw const FormatException('Unknown voice action');
    }
  }

  @override
  void addListener(VoidCallback listener) {
    owner.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    owner.removeListener(listener);
  }

  @override
  void release() {
    if (_released) return;
    _released = true;
    _preflight = null;
    final leases = owner._liveVoiceChats[chat];
    leases?.remove(this);
    if (leases?.isEmpty == true) owner._liveVoiceChats.remove(chat);
    if (!owner._closed) owner._changed();
  }
}
