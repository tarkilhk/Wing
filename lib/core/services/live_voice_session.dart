import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/profile_session_key.dart';
import '../models/live_voice_turn.dart';
import 'live_voice_protocol.dart';

export 'live_voice_protocol.dart'
    show
        LiveVideoSource,
        LiveVoiceCallIdentity,
        LiveVoiceCallStats,
        LiveVoiceCapabilities,
        LiveVoiceLane,
        LiveVoiceProviderUsage,
        LiveVoiceVideoPreview,
        LiveVoiceWireProtocol;

/// The canonical conversation owner supplies all work commands and observations.
/// A call never discovers or switches its target after start.
abstract interface class LiveVoiceConversation implements Listenable {
  ProfileSessionKey get key;
  String get title;
  Map<String, String> get completedReplies;
  String get workStatus;
  bool get available;
  Future<LiveVoiceCapabilities> preflight();
  Future<Map<String, dynamic>> negotiate(String offer);
  Future<void> releaseSession(String releaseId);
  Future<String> delegate(
    String action,
    String text, {
    String voiceContext = '',
    required String delegationId,
  });
  void release();
}

abstract interface class LiveVoiceTransport {
  Future<String> open({
    required void Function(Map<String, dynamic>) onEvent,
    required void Function() onReady,
    required void Function() onDisconnected,
    bool offerVideo = false,
  });
  Future<String> reopenOffer({
    required void Function(Map<String, dynamic>) onEvent,
    required void Function() onReady,
    required void Function() onDisconnected,
    bool offerVideo = false,
  });
  bool get hasVideoSender;
  ValueListenable<LiveVoiceVideoPreview?> get videoPreview;
  Future<void> setVideoSource(
    LiveVideoSource source, {
    Future<void> Function()? onScreenShareConsentGranted,
  });
  Future<void> answer(String sdp);
  Future<void> send(Map<String, dynamic> event);
  Future<void> mute(bool muted);
  Future<void> speaker(bool enabled);
  Future<void> close();
}

abstract interface class LiveVoiceBackground {
  Future<void> start(
    String title,
    String payload,
    void Function(String) action,
  );
  Future<void> muted(bool value);
  Future<void> setScreenSharing(bool active);
  Future<void> stop();
}

enum LiveVoicePhase { idle, connecting, listening, ending, failed }

/// Raised by a transport when camera permission was denied by the user.
class LiveVoiceVideoPermissionException implements Exception {
  const LiveVoiceVideoPermissionException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A safe, client-authored explanation from the voice connection adapter.
class LiveVoiceStartException implements Exception {
  const LiveVoiceStartException(
    this.message, {
    this.videoOfferRejected = false,
  });
  final String message;

  /// True when the negotiation failure indicates a video-SDP rejection eligible
  /// for a single audio-only retry.
  final bool videoOfferRejected;
  @override
  String toString() => message;
}

/// App-lifetime owner. Releasing audio never interrupts canonical Hermes work.
class LiveVoiceSession extends ChangeNotifier {
  LiveVoiceSession({required this.createTransport, required this.background});
  final LiveVoiceTransport Function() createTransport;
  final LiveVoiceBackground background;
  LiveVoicePhase _phase = LiveVoicePhase.idle;
  LiveVoiceConversation? _conversation;
  LiveVoiceTransport? _transport;
  LiveVoiceConversation? get conversation => _conversation;
  LiveVoicePhase get phase => _phase;
  bool get muted => _muted;
  bool get speaker => _speaker;
  bool get audioChanging => _audioChanging;
  LiveVideoSource get videoSource => _videoSource;
  LiveVideoSource? get pendingVideoSource =>
      _videoChanging ? _pendingVideoSource : null;
  bool get videoChanging => _videoChanging;
  ValueListenable<LiveVoiceVideoPreview?> get videoPreview => _videoPreview;
  String? get error => _error;
  String? get notice => _notice;
  String get caption => _caption;
  DateTime? get connectedAt => _connectedAt;
  LiveVoiceCapabilities? get capabilities => _capabilities;
  LiveVoiceCallIdentity? get identity => _identity;
  bool get videoReady => _videoReady;
  LiveVoiceCallStats? get stats {
    final identity = _identity;
    if (_connectedAt == null || identity == null) return null;
    final elapsed = _callWatch.elapsed.inSeconds.clamp(0, 864000);
    final video = (_videoSecondsTotal + _videoWatch.elapsed.inSeconds).clamp(
      0,
      elapsed,
    );
    return LiveVoiceCallStats(
      lane: identity.lane,
      model: identity.model,
      elapsedSeconds: elapsed,
      videoSeconds: video,
      providerUsage: _providerUsage,
    );
  }

  LiveVoiceCallStats? get lastCallStats => _lastCallStats;
  final _transcripts = <ProfileSessionKey, List<LiveVoiceTurn>>{};
  final _pendingSpeech = <bool, int>{};
  int _speechSequence = 0;
  List<LiveVoiceTurn> transcript(ProfileSessionKey key) =>
      List.unmodifiable(_transcripts[key] ?? const <LiveVoiceTurn>[]);

  String _recordSpeech(VoiceTranscript event) {
    final key = _conversation!.key;
    final turns = _transcripts.putIfAbsent(key, () => []);
    var index = _pendingSpeech[event.user];
    final previous = index == null ? null : turns[index];
    final accumulated = previous?.text ?? '';
    // Subscription turn.done may contain only a suffix of the spoken turn.
    final text = event.complete
        ? (event.text.length >= accumulated.length ? event.text : accumulated)
        : '$accumulated${event.text}';
    if (text.isEmpty && previous == null) return '';
    final turn = LiveVoiceTurn(
      id: previous?.id ?? 'voice-${++_speechSequence}',
      user: event.user,
      text: text,
      timestamp: previous?.timestamp ?? DateTime.now(),
      complete: event.complete,
    );
    if (index == null) {
      index = turns.length;
      turns.add(turn);
    } else {
      turns[index] = turn;
    }
    if (event.complete) {
      _pendingSpeech.remove(event.user);
    } else {
      _pendingSpeech[event.user] = index;
    }
    return text;
  }

  void _appendRecentSpeech(bool user, String text) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    final line = '${user ? 'User' : 'Voice'}: ${_bounded(cleaned)}';
    _recentSpeech = _speechTail(
      _recentSpeech.isEmpty ? line : '$_recentSpeech\n$line',
    );
  }

  void _flushSpeakerBuffer(bool user) {
    final pending = user ? _input : _output;
    if (user) {
      _input = '';
    } else {
      _output = '';
    }
    _appendRecentSpeech(user, pending);
  }

  void _completePendingSpeaker(bool user) {
    if (_protocol.isLiveApi) {
      _flushSpeakerBuffer(user);
    }
    final index = _pendingSpeech.remove(user);
    if (index == null) return;
    final turns = _transcripts[_conversation?.key];
    if (turns == null || index >= turns.length) return;
    final turn = turns[index];
    turns[index] = LiveVoiceTurn(
      id: turn.id,
      user: turn.user,
      text: turn.text,
      timestamp: turn.timestamp,
      complete: true,
    );
  }

  void _finishSpeech() {
    final turns = _transcripts[_conversation?.key];
    if (turns != null) {
      for (final index in _pendingSpeech.values) {
        final turn = turns[index];
        turns[index] = LiveVoiceTurn(
          id: turn.id,
          user: turn.user,
          text: turn.text,
          timestamp: turn.timestamp,
          complete: true,
        );
      }
    }
    _pendingSpeech.clear();
  }

  bool get active => _conversation != null;
  bool get busy =>
      _phase == LiveVoicePhase.connecting || _phase == LiveVoicePhase.ending;
  bool _muted = false;
  bool _speaker = true;
  bool _audioChanging = false;
  LiveVideoSource _videoSource = LiveVideoSource.none;
  LiveVideoSource _pendingVideoSource = LiveVideoSource.none;
  bool _videoChanging = false;
  int _videoGeneration = 0;
  final Stopwatch _videoWatch = Stopwatch();
  int _videoSecondsTotal = 0;
  final ValueNotifier<LiveVoiceVideoPreview?> _videoPreview = ValueNotifier(
    null,
  );
  ValueListenable<LiveVoiceVideoPreview?>? _transportPreview;
  Future<void>? _videoOperation;
  String? _error;
  String? _notice;
  String _caption = '';
  DateTime? _connectedAt;
  final Stopwatch _callWatch = Stopwatch();
  LiveVoiceCapabilities? _capabilities;
  LiveVoiceCallIdentity? _identity;
  bool _videoReady = false;
  LiveVoiceProviderUsage? _providerUsage;
  LiveVoiceCallStats? _lastCallStats;
  String _input = '', _output = '';
  String _recentSpeech = '';
  String _greeting = '';
  String? _releaseId;
  String? _heldWorkStatus;
  String? _heldVideoStatus;
  bool _hasUserSpeech = false;
  int _generation = 0;
  bool _disposed = false;
  Future<void>? _starting;
  Future<void>? _ending;
  Future<void>? _audioOperation;
  Timer? _connectTimeout;
  LiveVoiceProtocol _protocol = LiveVoiceProtocol();
  final _replies = <String, String>{};
  String _workStatus = '';
  Future<void> _sending = Future.value();
  final _pendingReplies = <String>{};

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  static String? _formatAuthFallback(Object? raw) {
    if (raw is! Map) return null;
    String label(Object? kind) => switch (kind) {
      'subscription' => 'ChatGPT subscription',
      'api_key' => 'OpenAI API key',
      'nous' => 'Nous credits',
      _ => '',
    };
    final from = label(raw['from']);
    final to = label(raw['to']);
    if (to.isEmpty) return null;
    final quota = raw['reason'] == 'quota';
    if (from.isNotEmpty) {
      return quota
          ? '$from reached its voice limit; this call is using your $to.'
          : '$from was unavailable; this call is using your $to.';
    }
    return 'This call switched to your $to.';
  }

  Future<void> start(
    LiveVoiceConversation conversation, {
    Future<void> Function()? prepare,
  }) async {
    if (active || _ending != null) {
      conversation.release();
      return;
    }
    final generation = ++_generation;
    _conversation = conversation;
    _phase = LiveVoicePhase.connecting;
    _error = null;
    _notice = null;
    _caption = '';
    _connectedAt = null;
    _callWatch
      ..stop()
      ..reset();
    _videoWatch
      ..stop()
      ..reset();
    _videoSecondsTotal = 0;
    _videoSource = LiveVideoSource.none;
    _pendingVideoSource = LiveVideoSource.none;
    _videoChanging = false;
    ++_videoGeneration;
    _detachPreview();
    _capabilities = null;
    _identity = null;
    _videoReady = false;
    _providerUsage = null;
    _lastCallStats = null;
    _input = _output = _recentSpeech = _greeting = '';
    _releaseId = null;
    _heldWorkStatus = null;
    _heldVideoStatus = null;
    _hasUserSpeech = false;
    _pendingReplies.clear();
    _muted = false;
    _speaker = true;
    _protocol = LiveVoiceProtocol();
    _replies
      ..clear()
      ..addAll(conversation.completedReplies);
    _workStatus = conversation.workStatus;
    conversation.addListener(_observeConversation);
    _changed();
    final starting = _connect(generation, conversation, prepare);
    _starting = starting;
    await starting;
    if (identical(_starting, starting)) _starting = null;
  }

  Future<void> _connect(
    int generation,
    LiveVoiceConversation conversation,
    Future<void> Function()? prepare,
  ) async {
    bool current() => generation == _generation && !_disposed;
    var failureMessage =
        'Could not prepare voice. Stop any active recording or playback and try again.';
    try {
      await prepare?.call();
      if (!current()) return;
      failureMessage =
          'Could not reach Hermes to start voice. Check the connection and try again.';
      final capabilities = await conversation.preflight();
      if (!current()) return;
      _capabilities = capabilities;
      _changed();
      if (!current()) return;
      final transport = createTransport();
      _transport = transport;
      _attachPreview(transport.videoPreview);
      failureMessage =
          'Could not open voice audio. Check microphone permission and the connected audio device.';
      var offeredVideo = capabilities.offerVideo;
      void onEvent(Map<String, dynamic> event) {
        if (current()) _event(event);
      }

      void onDisconnected() {
        if (current()) {
          unawaited(
            end(failure: 'Voice disconnected. Start a new call to reconnect.'),
          );
        }
      }

      var offer = await transport.open(
        onEvent: onEvent,
        onReady: () {}, // The channel alone does not confirm a voice session.
        onDisconnected: onDisconnected,
        offerVideo: offeredVideo,
      );
      if (!current()) return;
      failureMessage =
          'Could not keep voice active. Allow Wing notifications and start the call while Wing is open.';
      await background.start(
        conversation.title,
        jsonEncode(conversation.key.toJson()),
        (action) {
          if (!current()) return;
          if (action == 'end') unawaited(end());
          if (action == 'audioInterrupted') {
            unawaited(
              end(
                failure:
                    'Voice ended because another app or phone call needed audio.',
              ),
            );
          }
          if (action == 'mute') unawaited(toggleMute());
          if (action == 'stopSharing' || action == 'screenShareRevoked') {
            final stoppingScreen = _videoChanging
                ? _pendingVideoSource.isScreen
                : _videoSource.isScreen;
            if (stoppingScreen) {
              unawaited(_setVideoSource(LiveVideoSource.none, preempt: true));
            }
          }
        },
      );
      if (!current()) return;
      failureMessage =
          'Could not reach Hermes to start voice. Check the connection and try again.';
      Map<String, dynamic> response;
      try {
        response = await conversation.negotiate(offer);
      } on LiveVoiceStartException catch (error) {
        if (!offeredVideo || !error.videoOfferRejected || !current()) rethrow;
        offeredVideo = false;
        offer = await transport.reopenOffer(
          onEvent: onEvent,
          onReady: () {},
          onDisconnected: onDisconnected,
          offerVideo: false,
        );
        if (!current()) return;
        response = await conversation.negotiate(offer);
      }
      final releaseId = response['release_id'] is String &&
              (response['release_id'] as String).isNotEmpty
          ? response['release_id'] as String
          : null;
      if (!current()) {
        if (releaseId != null) {
          unawaited(conversation.releaseSession(releaseId));
        }
        return;
      }
      final transportMap = response['transport'];
      final sdp = transportMap is Map &&
              transportMap['type'] == 'webrtc' &&
              transportMap['sdp'] is String &&
              (transportMap['sdp'] as String).isNotEmpty
          ? transportMap['sdp'] as String
          : null;
      if (response['ok'] != true || sdp == null) {
        if (releaseId != null) {
          unawaited(conversation.releaseSession(releaseId));
        }
        throw const LiveVoiceStartException(
          'Hermes returned an incompatible voice connection.',
        );
      }
      _releaseId = releaseId;
      _greeting = response['greeting'] is String
          ? (response['greeting'] as String).trim()
          : '';
      _notice = _formatAuthFallback(response['auth_fallback']);
      final identity = resolveLiveVoiceCallIdentity(
        response: response,
        preflight: capabilities,
      );
      _identity = identity;
      _videoReady =
          offeredVideo &&
          transport.hasVideoSender &&
          identity.lane != LiveVoiceLane.nous &&
          sdpAnswerAcceptsVideo(sdp);
      _protocol = LiveVoiceProtocol(identity.wire);
      _connectTimeout = Timer(const Duration(seconds: 25), () {
        if (current()) {
          unawaited(
            end(
              failure:
                  'Voice could not connect. Check the network and try again.',
            ),
          );
        }
      });
      await transport.answer(sdp);
    } catch (error) {
      if (current()) {
        // Do not await end here: teardown waits for this connection attempt.
        unawaited(
          end(
            failure: error is LiveVoiceStartException
                ? error.message
                : failureMessage,
          ),
        );
      }
    }
  }

  void _event(Map<String, dynamic> event) {
    final parsed = _protocol.accept(event);
    switch (parsed) {
      case VoiceReady():
        if (_phase != LiveVoicePhase.connecting) return;
        _connectTimeout?.cancel();
        _phase = LiveVoicePhase.listening;
        _connectedAt = DateTime.now();
        _callWatch
          ..reset()
          ..start();
        _replies
          ..clear()
          ..addAll(_conversation!.completedReplies);
        if (_protocol.isLiveApi) {
          // GPT-Live API speaks unprompted on idle thinking appends; hold the
          // status note until the user speaks.
          _heldWorkStatus = _conversation!.workStatus;
        } else {
          unawaited(_send(_protocol.context(_conversation!.workStatus)));
        }
        if (_greeting.isNotEmpty) {
          final greeting = _greeting;
          _greeting = '';
          unawaited(_send(_protocol.context(greeting, speak: true)));
        }
        _changed();
      case VoiceTranscript():
        if (_protocol.isLiveApi &&
            !parsed.complete &&
            parsed.text.isNotEmpty) {
          // API mode emits deltas without turn.done; switching speakers seals
          // and flushes the opposite speaker's pending transcript cleanly.
          _completePendingSpeaker(!parsed.user);
        }
        final spoken = _recordSpeech(parsed);
        _caption = _bounded(spoken);
        if (parsed.user && parsed.text.trim().isNotEmpty) {
          _hasUserSpeech = true;
          final held = _heldWorkStatus;
          if (held != null) {
            _heldWorkStatus = null;
            unawaited(_send(_protocol.context(held)));
          }
          final heldVideo = _heldVideoStatus;
          if (heldVideo != null) {
            _heldVideoStatus = null;
            unawaited(_send(_protocol.context(heldVideo)));
          }
        }
        var accumulated = parsed.user ? _input : _output;
        if (parsed.complete) {
          _appendRecentSpeech(parsed.user, spoken);
          accumulated = '';
        } else {
          accumulated = _bounded(accumulated + parsed.text);
        }
        if (parsed.user) {
          _input = accumulated;
        } else {
          _output = accumulated;
        }
        _changed();
      case VoiceDelegation():
        unawaited(_delegate(parsed));
      case VoiceCommandError():
        _error =
            'Voice rejected an update. The call is still connected; check the chat for task results.';
        _changed();
      case VoiceClosed():
        if (parsed.usage != null) _providerUsage = parsed.usage;
        final message = switch (parsed.reason) {
          'expired' =>
            'Voice reached its session duration limit. Start a new call to continue.',
          'content' => 'The voice provider ended this call for safety reasons.',
          'connection_lost' =>
            'Voice lost its connection. Start a new call to reconnect.',
          'close_requested' || 'remote_hangup' =>
            'The voice session ended. Start a new call to continue.',
          _ =>
            'The voice provider ended this session. Start a new call to reconnect.',
        };
        unawaited(end(failure: message));
      case null:
        break;
    }
  }

  static String _speechTail(String text) =>
      text.length > 6000 ? text.substring(text.length - 6000) : text;

  static String _bounded(String text) =>
      text.length > 12000 ? text.substring(text.length - 12000) : text;

  Future<void> _delegate(VoiceDelegation request) async {
    final generation = _generation, conversation = _conversation;
    if (conversation == null) return;
    if (!_hasUserSpeech) {
      await _send(
        _protocol.result(
          request.id,
          'No new user speech has been received in this call. Wait for the user to speak; saved history is context, not a request to repeat work.',
        ),
      );
      return;
    }
    var result = 'The request was not submitted. Please repeat it.';
    try {
      if (request.action == 'invalid' || request.text.trim().isEmpty) {
        throw const FormatException('Invalid voice request');
      }
      if (_protocol.isLiveApi) {
        _completePendingSpeaker(true);
        _completePendingSpeaker(false);
      }
      result = await conversation.delegate(
        request.action,
        request.text,
        delegationId: request.id,
        voiceContext: _speechTail(
          [
            if (_recentSpeech.isNotEmpty) _recentSpeech,
            if (_input.trim().isNotEmpty) 'User: ${_input.trim()}',
            if (_output.trim().isNotEmpty) 'Voice: ${_output.trim()}',
          ].join('\n'),
        ),
      );
    } catch (_) {
      result =
          'Hermes could not confirm that request. Check the chat before trying again; do not assume the task was completed.';
    }
    if (generation != _generation) return;
    await _send(_protocol.result(request.id, result));
  }

  void _observeConversation() {
    final conversation = _conversation;
    if (conversation == null) return;
    if (!conversation.available) {
      unawaited(end(failure: 'The original chat is no longer available.'));
      return;
    }
    if (_phase != LiveVoicePhase.listening) return;
    for (final reply in conversation.completedReplies.entries) {
      if (_replies[reply.key] == reply.value ||
          !_pendingReplies.add(reply.key)) {
        continue;
      }
      final generation = _generation;
      unawaited(
        _send(
          _protocol.result(
            reply.key,
            'Hermes replied in the current chat:\n${reply.value}',
          ),
        ).then((sent) {
          if (generation != _generation) return;
          _pendingReplies.remove(reply.key);
          if (sent) _replies[reply.key] = reply.value;
        }),
      );
    }
    final status = conversation.workStatus;
    if (status != _workStatus) {
      _workStatus = status;
      if (_protocol.isLiveApi) {
        _heldWorkStatus = status;
      } else {
        unawaited(_send(_protocol.context(status)));
      }
    }
    _changed();
  }

  // Serialize appends across startup, task receipts and replies. A failed send
  // cannot silently acknowledge work, and old queued sends cannot enter a new call.
  Future<bool> _send(List<Map<String, dynamic>> events) {
    final generation = _generation, transport = _transport;
    final result = Completer<bool>();
    _sending = _sending.then((_) async {
      if (generation != _generation || transport == null) {
        result.complete(false);
        return;
      }
      try {
        for (final event in events) {
          if (generation != _generation) {
            result.complete(false);
            return;
          }
          await transport.send(event).timeout(const Duration(seconds: 5));
        }
        result.complete(true);
      } catch (_) {
        result.complete(false);
        if (generation == _generation) {
          unawaited(
            end(
              failure:
                  'Voice could not send an update. Check the chat for task results, then reconnect.',
            ),
          );
        }
      }
    });
    return result.future;
  }

  Future<void> toggleMute() => _audioChange(() async {
    final next = !_muted;
    await _transport?.mute(next);
    _muted = next;
    await background.muted(next);
    final muteEvent = _protocol.mute(next);
    if (muteEvent != null && _phase == LiveVoicePhase.listening) {
      unawaited(_send([muteEvent]));
    }
  });
  Future<void> toggleSpeaker() => _audioChange(() async {
    final next = !_speaker;
    await _transport?.speaker(next);
    _speaker = next;
  });
  Future<void> _audioChange(Future<void> Function() change) {
    if (!active || busy || _audioChanging) return Future.value();
    return _audioOperation = _changeAudio(change);
  }

  Future<void> _changeAudio(Future<void> Function() change) async {
    _audioChanging = true;
    _changed();
    try {
      await change();
    } catch (_) {
      _error = 'Could not change voice audio. Try again.';
    } finally {
      _audioChanging = false;
      _changed();
    }
  }

  void _attachPreview(ValueListenable<LiveVoiceVideoPreview?> source) {
    _detachPreview();
    _transportPreview = source;
    source.addListener(_syncPreview);
    _syncPreview();
  }

  void _syncPreview() {
    if (_disposed) return;
    _videoPreview.value = _transportPreview?.value;
  }

  void _detachPreview() {
    _transportPreview?.removeListener(_syncPreview);
    _transportPreview = null;
    if (!_disposed) _videoPreview.value = null;
  }

  void _pauseVideoClock() {
    if (_videoWatch.isRunning) {
      _videoWatch.stop();
      _videoSecondsTotal += _videoWatch.elapsed.inSeconds;
      _videoWatch.reset();
    }
  }

  Future<void> toggleCamera() => _setVideoSource(
    _videoSource.isCamera ? LiveVideoSource.none : LiveVideoSource.cameraBack,
  );

  Future<void> toggleScreenShare() => _setVideoSource(
    _videoSource.isScreen ? LiveVideoSource.none : LiveVideoSource.screen,
  );

  Future<void> stopVideo() {
    if (!_videoSource.isActive && !_videoChanging) return Future.value();
    return _setVideoSource(LiveVideoSource.none, preempt: true);
  }

  Future<void> flipCamera() {
    if (!_videoSource.isCamera) return Future.value();
    return _setVideoSource(
      _videoSource == LiveVideoSource.cameraBack
          ? LiveVideoSource.cameraFront
          : LiveVideoSource.cameraBack,
    );
  }

  /// Stops and disposes active or pending camera capture when Wing leaves the
  /// foreground (Home, app switch, screen lock) while keeping live audio and
  /// intentional screen sharing active.
  Future<void> pauseVideoForBackground() {
    if (!active) return Future.value();
    final stoppingCamera = _videoChanging
        ? _pendingVideoSource.isCamera
        : _videoSource.isCamera;
    if (!stoppingCamera) {
      return Future.value();
    }
    return _setVideoSource(LiveVideoSource.none, preempt: true);
  }

  void _announceVideoStopped(LiveVideoSource previous) {
    if (!previous.isActive || _phase != LiveVoicePhase.listening) return;
    final note = previous.isScreen
        ? 'The user stopped sharing their screen. You can no longer see their screen until they share video again.'
        : 'The user turned off their camera. You can no longer see their camera until they share video again.';
    if (_protocol.isLiveApi) {
      // Hold until the user speaks so Live API does not speak unprompted while idle.
      _heldVideoStatus = note;
    } else {
      unawaited(_send(_protocol.context(note)));
    }
  }

  Future<void> _demoteScreenSharingQuietly() async {
    try {
      await background.setScreenSharing(false);
    } catch (_) {
      /* Keep live audio running even if service demotion fails. */
    }
  }

  Future<void> _setVideoSource(
    LiveVideoSource target, {
    bool preempt = false,
  }) {
    if (!active || _phase != LiveVoicePhase.listening || _transport == null) {
      return Future.value();
    }
    if (target.isActive && !_videoReady) return Future.value();
    if (!preempt && _videoChanging) return Future.value();
    if (!preempt && target == _videoSource) return Future.value();

    final generation = _generation;
    final videoGeneration = ++_videoGeneration;
    _pauseVideoClock();
    _pendingVideoSource = target;
    _videoChanging = true;
    _changed();
    if (_disposed ||
        generation != _generation ||
        videoGeneration != _videoGeneration) {
      return Future.value();
    }
    final prior = _videoOperation ?? Future<void>.value();
    final op = prior.catchError((_) {}).then(
      (_) => _applyVideoSource(target, generation, videoGeneration),
    );
    _videoOperation = op;
    return op;
  }

  Future<void> _applyVideoSource(
    LiveVideoSource target,
    int generation,
    int videoGeneration,
  ) async {
    bool current() =>
        !_disposed &&
        generation == _generation &&
        videoGeneration == _videoGeneration;
    if (!current()) return;
    final transport = _transport;
    final previousSource = _videoSource;
    var promotedScreenShare = false;
    try {
      if (transport == null) return;
      await transport.setVideoSource(
        target,
        onScreenShareConsentGranted: target.isScreen
            ? () async {
                if (!current()) throw StateError('Video request superseded');
                await background.setScreenSharing(true);
                promotedScreenShare = true;
              }
            : null,
      );
      if (!current()) {
        if (target.isActive && !_disposed && generation == _generation) {
          try {
            await transport.setVideoSource(LiveVideoSource.none);
          } catch (_) {
            /* Best effort cleanup of superseded video acquisition. */
          }
        }
        if (promotedScreenShare || previousSource.isScreen) {
          await _demoteScreenSharingQuietly();
        }
        return;
      }
      if (!target.isScreen && (promotedScreenShare || previousSource.isScreen)) {
        await _demoteScreenSharingQuietly();
        if (!current()) return;
      }
      _videoSource = target;
      if (target.isActive) {
        _heldVideoStatus = null;
        _videoWatch
          ..reset()
          ..start();
      } else if (previousSource.isActive) {
        _announceVideoStopped(previousSource);
      }
    } on LiveVoiceVideoPermissionException catch (error) {
      if (transport != null && previousSource.isActive) {
        try {
          await transport.setVideoSource(LiveVideoSource.none);
        } catch (_) {
          /* Never leave a prior outbound track live after a permission denial. */
        }
      }
      if (promotedScreenShare || previousSource.isScreen) {
        await _demoteScreenSharingQuietly();
      }
      if (!current()) return;
      _videoSource = LiveVideoSource.none;
      if (previousSource.isActive) _announceVideoStopped(previousSource);
      _error = error.message;
    } catch (_) {
      if (transport != null) {
        try {
          await transport.setVideoSource(LiveVideoSource.none);
        } catch (_) {
          /* Keep the audio call alive even if video cleanup fails. */
        }
      }
      if (promotedScreenShare || previousSource.isScreen) {
        await _demoteScreenSharingQuietly();
      }
      if (!current()) return;
      _videoSource = LiveVideoSource.none;
      if (previousSource.isActive) _announceVideoStopped(previousSource);
      _error = target.isScreen
          ? 'Could not start screen sharing. The voice call is still connected.'
          : target.isCamera
          ? 'Could not start the camera. The voice call is still connected.'
          : 'Could not stop video sharing cleanly.';
    } finally {
      if (current()) {
        _pendingVideoSource = LiveVideoSource.none;
        _videoChanging = false;
        _changed();
      }
    }
  }

  Future<void> end({String? failure}) {
    if (_ending != null) return _ending!;
    ++_generation;
    ++_videoGeneration;
    _pauseVideoClock();
    _finishSpeech();
    _connectTimeout?.cancel();
    _phase = LiveVoicePhase.ending;
    _changed();
    final ending = _close(failure);
    _ending = ending;
    return ending;
  }

  Future<void> _close(String? failure) async {
    // Revoke dispatch immediately, then release audio before waiting for I/O.
    _callWatch.stop();
    _pauseVideoClock();
    final finalStats = stats;
    if (finalStats != null) _lastCallStats = finalStats;
    _detachPreview();
    final conversation = _conversation;
    final releaseId = _releaseId;
    _releaseId = null;
    _heldWorkStatus = null;
    _heldVideoStatus = null;
    conversation?.removeListener(_observeConversation);
    if (releaseId != null && conversation != null) {
      unawaited(conversation.releaseSession(releaseId));
    }
    conversation?.release();
    try {
      await _transport?.close();
    } catch (_) {
      /* Continue releasing service and lease. */
    }
    await _starting;
    await _audioOperation;
    // Do not allow an abandoned platform consent dialog to stall hang-up or
    // wake-lock release; late completions are fenced by _generation/_videoGeneration.
    await _videoOperation?.timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    _audioOperation = null;
    _videoOperation = null;
    _transport = null;
    try {
      await background.stop();
    } catch (_) {
      /* Audio has already closed. */
    }
    _conversation = null;
    _connectedAt = null;
    _callWatch.reset();
    _videoWatch.reset();
    _videoSecondsTotal = 0;
    _videoSource = LiveVideoSource.none;
    _pendingVideoSource = LiveVideoSource.none;
    _videoChanging = false;
    _capabilities = null;
    _identity = null;
    _videoReady = false;
    _providerUsage = null;
    _phase = failure == null ? LiveVoicePhase.idle : LiveVoicePhase.failed;
    _error = failure;
    if (failure != null) _notice = null;
    _ending = null;
    _changed();
  }

  void dismissError() {
    _error = null;
    if (!active) _phase = LiveVoicePhase.idle;
    _changed();
  }

  void dismissNotice() {
    _notice = null;
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _detachPreview();
    _videoPreview.dispose();
    unawaited(end());
    super.dispose();
  }
}
