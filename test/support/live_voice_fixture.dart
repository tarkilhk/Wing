import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/services/live_voice_session.dart';

class VoiceChatFixture extends ChangeNotifier implements LiveVoiceConversation {
  VoiceChatFixture({
    this.profile = 'work',
    this.protocol = 'frameless_bidi',
    this.greeting,
    this.releaseId,
    this.authFallback,
    this.capabilities,
    this.answerSdp,
    this.onNegotiate,
  });
  final String profile;
  final String? protocol;
  final String? greeting;
  final String? releaseId;
  final Map<String, dynamic>? authFallback;
  final LiveVoiceCapabilities? capabilities;
  final String? answerSdp;
  final Future<Map<String, dynamic>> Function(String offer, int attempt)?
  onNegotiate;
  final calls = <String>[];
  final negotiatedOffers = <String>[];
  final releasedSessions = <String>[];
  final replies = <String, String>{};
  bool released = false;
  Completer<LiveVoiceCapabilities>? preflightGate;
  Completer<Map<String, dynamic>>? negotiation;
  Completer<String>? delegation;
  @override
  ProfileSessionKey get key => ProfileSessionKey(
    WorkspaceScope(
      connectionId: 'local',
      connectionIdentity: 'identity',
      profileName: profile,
    ),
    'chat1',
  );
  @override
  String get title => 'Voice task';
  @override
  Map<String, String> get completedReplies => replies;
  @override
  String get workStatus => 'Hermes is working.';
  @override
  bool get available => !released;
  @override
  Future<LiveVoiceCapabilities> preflight() =>
      preflightGate?.future ??
      Future.value(
        capabilities ??
            LiveVoiceCapabilities(
              auth: protocol == 'frameless_bidi' ? 'subscription' : 'api_key',
              predictedLane: protocol == 'frameless_bidi'
                  ? LiveVoiceLane.subscription
                  : LiveVoiceLane.apiKey,
              model: protocol == 'frameless_bidi'
                  ? 'gpt-live-1.1-codex'
                  : 'gpt-live-1.2',
              offerVideo: protocol != 'frameless_bidi',
            ),
      );
  @override
  Future<Map<String, dynamic>> negotiate(String offer) {
    negotiatedOffers.add(offer);
    if (onNegotiate != null) {
      return onNegotiate!(offer, negotiatedOffers.length);
    }
    return negotiation?.future ??
        Future.value({
          'ok': true,
          'engine': 'gpt-live',
          if (protocol != null) 'protocol': protocol,
          if (greeting != null) 'greeting': greeting,
          if (releaseId != null) 'release_id': releaseId,
          if (authFallback != null) 'auth_fallback': authFallback,
          'session': {'id': 'sess_1'},
          'transport': {
            'type': 'webrtc',
            'sdp': answerSdp ?? 'v=0\r\nm=audio 9\r\n',
          },
        });
  }

  @override
  Future<void> releaseSession(String releaseId) async {
    releasedSessions.add(releaseId);
  }

  @override
  Future<String> delegate(
    String action,
    String text, {
    String voiceContext = '',
    required String delegationId,
  }) async {
    calls.add('$action:$text');
    return delegation == null ? 'Accepted' : await delegation!.future;
  }

  @override
  void release() {
    released = true;
  }

  void completeReply(String id, String text) {
    replies[id] = text;
    notifyListeners();
  }
}

class VoiceTransportFixture implements LiveVoiceTransport {
  late void Function(Map<String, dynamic>) event;
  late void Function() ready;
  late void Function() disconnected;
  final sent = <Map<String, dynamic>>[];
  Completer<String>? opening;
  Completer<void>? videoGate;
  Object? videoError;
  final videoSources = <LiveVideoSource>[];
  final videoPreviewNotifier = ValueNotifier<LiveVoiceVideoPreview?>(null);
  bool opened = false, closed = false, isMuted = false;
  int openCount = 0;
  int reopenCount = 0;
  final offeredVideoHistory = <bool>[];
  bool _hasVideoSender = false;
  int answers = 0;
  bool failSend = false;

  @override
  bool get hasVideoSender => _hasVideoSender;

  @override
  ValueListenable<LiveVoiceVideoPreview?> get videoPreview =>
      videoPreviewNotifier;

  @override
  Future<void> setVideoSource(
    LiveVideoSource source, {
    Future<void> Function()? onScreenShareConsentGranted,
  }) async {
    videoSources.add(source);
    final gate = videoGate;
    if (gate != null && source.isActive) {
      await gate.future;
    }
    final err = videoError;
    if (err != null && source.isActive) {
      throw err;
    }
    if (source.isScreen) {
      await onScreenShareConsentGranted?.call();
    }
    videoPreviewNotifier.value = source.isCamera
        ? LiveVoiceVideoPreview(
            source: source,
            mirror: source == LiveVideoSource.cameraFront,
            ready: false,
          )
        : null;
  }

  @override
  Future<String> open({
    required void Function(Map<String, dynamic>) onEvent,
    required void Function() onReady,
    required void Function() onDisconnected,
    bool offerVideo = false,
  }) async {
    opened = true;
    openCount++;
    offeredVideoHistory.add(offerVideo);
    _hasVideoSender = offerVideo;
    event = onEvent;
    ready = onReady;
    disconnected = onDisconnected;
    return opening == null
        ? (offerVideo ? 'offer:video' : 'offer:audio')
        : await opening!.future;
  }

  @override
  Future<String> reopenOffer({
    required void Function(Map<String, dynamic>) onEvent,
    required void Function() onReady,
    required void Function() onDisconnected,
    bool offerVideo = false,
  }) async {
    reopenCount++;
    offeredVideoHistory.add(offerVideo);
    _hasVideoSender = offerVideo;
    event = onEvent;
    ready = onReady;
    disconnected = onDisconnected;
    return offerVideo ? 'offer:video' : 'offer:audio';
  }

  @override
  Future<void> answer(String sdp) async {
    answers++;
    ready();
    event({'type': 'session.started'});
  }

  @override
  Future<void> send(Map<String, dynamic> event) async {
    if (failSend) throw StateError('channel failed');
    sent.add(event);
  }

  @override
  Future<void> mute(bool muted) async {
    isMuted = muted;
  }

  @override
  Future<void> speaker(bool enabled) async {}
  @override
  Future<void> close() async {
    closed = true;
  }

  void delegate(String id, String text, {bool api = false}) {
    if (api) {
      event({'type': 'session.input_transcript.delta', 'delta': text});
      event({
        'type': 'session.delegation.created',
        'delegation': {'id': id, 'type': 'delegation', 'target': 'client'},
      });
      return;
    }
    event({
      'type': 'input_transcript.added',
      'item': {'text': text},
    });
    event({
      'type': 'delegation.created',
      'item': {
        'id': id,
        'type': 'delegation',
        'target': 'client',
        'content': [
          {'type': 'input_text', 'text': text},
        ],
      },
    });
  }
}

class VoiceBackgroundFixture implements LiveVoiceBackground {
  bool running = false;
  bool screenSharing = false;
  final screenSharingHistory = <bool>[];
  late void Function(String) action;
  @override
  Future<void> start(
    String title,
    String payload,
    void Function(String) action,
  ) async {
    this.action = action;
    running = true;
    screenSharing = false;
  }

  @override
  Future<void> muted(bool value) async {}
  @override
  Future<void> setScreenSharing(bool active) async {
    screenSharing = active;
    screenSharingHistory.add(active);
  }

  @override
  Future<void> stop() async {
    running = false;
    screenSharing = false;
  }
}

Future<void> settleVoice() => Future<void>.delayed(Duration.zero);
