import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'live_voice_session.dart';
import 'android_voice.dart';

class WebRtcLiveVoiceTransport implements LiveVoiceTransport {
  RTCPeerConnection? _peer;
  RTCDataChannel? _channel;
  RTCRtpTransceiver? _videoTransceiver;
  MediaStream? _microphone;
  bool _closed = false;
  int _attempt = 0;
  Completer<void>? _ice;

  @override
  bool get hasVideoSender => _videoTransceiver != null;

  @override
  Future<String> open({
    required void Function(Map<String, dynamic>) onEvent,
    required void Function() onReady,
    required void Function() onDisconnected,
    bool offerVideo = false,
  }) async {
    await const MethodChannel(
      'com.tarkilhk.wing/live_voice',
    ).invokeMethod<void>('prepare');
    final granted = await AndroidVoice.channel.invokeMethod<bool>(
      'requestLivePermissions',
    );
    if (granted != true) throw StateError('Microphone permission is required');
    if (_closed) throw StateError('Call ended');
    await Helper.setAndroidAudioConfiguration(
      AndroidAudioConfiguration.communication,
    );
    if (_closed) throw StateError('Call ended');
    final microphone = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': false,
    });
    _microphone = microphone;
    if (_closed) {
      await _releaseMicrophone();
      throw StateError('Call ended');
    }
    await Helper.setMicrophoneMuted(false);
    if (_closed) throw StateError('Call ended');
    return _createPeerAttempt(
      onEvent: onEvent,
      onReady: onReady,
      onDisconnected: onDisconnected,
      offerVideo: offerVideo,
    );
  }

  @override
  Future<String> reopenOffer({
    required void Function(Map<String, dynamic>) onEvent,
    required void Function() onReady,
    required void Function() onDisconnected,
    bool offerVideo = false,
  }) async {
    if (_closed || _microphone == null) {
      throw StateError('Call ended');
    }
    await _disposePeerAttempt();
    if (_closed) throw StateError('Call ended');
    return _createPeerAttempt(
      onEvent: onEvent,
      onReady: onReady,
      onDisconnected: onDisconnected,
      offerVideo: offerVideo,
    );
  }

  Future<String> _createPeerAttempt({
    required void Function(Map<String, dynamic>) onEvent,
    required void Function() onReady,
    required void Function() onDisconnected,
    required bool offerVideo,
  }) async {
    final attempt = ++_attempt;
    bool current() => !_closed && attempt == _attempt;
    final ice = Completer<void>();
    _ice = ice;

    final peer = await createPeerConnection({});
    _peer = peer;
    if (!current()) {
      await peer.close();
      await peer.dispose();
      throw StateError('Call ended');
    }
    peer.onIceGatheringState = (state) {
      if (current() &&
          state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !ice.isCompleted) {
        ice.complete();
      }
    };
    peer.onConnectionState = (state) {
      if (!current()) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        onDisconnected();
      }
    };
    final microphone = _microphone!;
    for (final track in microphone.getAudioTracks()) {
      await peer.addTrack(track, microphone);
    }
    if (!current()) throw StateError('Call ended');
    if (offerVideo) {
      final transceiver = await peer.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly),
      );
      if (!current()) throw StateError('Call ended');
      _videoTransceiver = transceiver;
      await _preferH264(transceiver);
      if (!current()) throw StateError('Call ended');
    }
    final channel = await peer.createDataChannel(
      'oai-events',
      RTCDataChannelInit(),
    );
    _channel = channel;
    if (!current()) {
      await channel.close();
      throw StateError('Call ended');
    }
    channel.onDataChannelState = (state) {
      if (current() && state == RTCDataChannelState.RTCDataChannelOpen) {
        onReady();
      }
    };
    channel.onMessage = (message) {
      if (!current() || message.isBinary || message.text.length > 256 * 1024) {
        return;
      }
      try {
        final event = jsonDecode(message.text);
        if (event is Map<String, dynamic>) onEvent(event);
      } on FormatException {
        /* Ignore malformed provider events, never execute them. */
      }
    };
    final offer = await peer.createOffer({'offerToReceiveAudio': true});
    await peer.setLocalDescription(offer);
    if (peer.iceGatheringState ==
            RTCIceGatheringState.RTCIceGatheringStateComplete &&
        !ice.isCompleted) {
      ice.complete();
    }
    await ice.future.timeout(const Duration(seconds: 12));
    if (!current()) throw StateError('Call ended');
    await Helper.setSpeakerphoneOnButPreferBluetooth();
    return (await peer.getLocalDescription())!.sdp!;
  }

  static Future<void> _preferH264(RTCRtpTransceiver transceiver) async {
    try {
      final capabilities = await getRtpSenderCapabilities('video');
      final codecs = capabilities.codecs;
      if (codecs == null || codecs.isEmpty) return;
      final h264 = <RTCRtpCodecCapability>[];
      final rest = <RTCRtpCodecCapability>[];
      for (final codec in codecs) {
        if (codec.mimeType.toLowerCase() == 'video/h264') {
          h264.add(codec);
        } else {
          rest.add(codec);
        }
      }
      if (h264.isEmpty) return;
      await transceiver.setCodecPreferences([...h264, ...rest]);
    } catch (_) {
      // Keep default device codec order if codec preference negotiation is unsupported.
    }
  }

  /// Replaces the outbound video track on the negotiated `sendonly` transceiver
  /// without tearing down or renegotiating the WebRTC session.
  Future<void> setVideoTrack(MediaStreamTrack? track) async {
    final transceiver = _videoTransceiver;
    if (_closed || transceiver == null) {
      throw StateError('No negotiated video sender is available.');
    }
    await transceiver.sender.replaceTrack(track);
  }

  @override
  Future<void> answer(String sdp) async {
    if (!_closed) {
      await _peer?.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
    }
  }

  @override
  Future<void> send(Map<String, dynamic> event) async {
    final channel = _channel;
    if (_closed || channel?.state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('Voice data channel is not open');
    }
    await channel!.send(RTCDataChannelMessage(jsonEncode(event)));
  }

  @override
  Future<void> mute(bool muted) async {
    if (!_closed) await Helper.setMicrophoneMuted(muted);
  }

  @override
  Future<void> speaker(bool enabled) => Helper.setSpeakerphoneOn(enabled);

  Future<void> _disposePeerAttempt() async {
    ++_attempt;
    final ice = _ice;
    _ice = null;
    if (ice != null && !ice.isCompleted) ice.complete();
    final channel = _channel, peer = _peer;
    _channel = null;
    _peer = null;
    _videoTransceiver = null;
    try {
      await channel?.close();
    } finally {
      try {
        await peer?.close();
      } finally {
        await peer?.dispose();
      }
    }
  }

  Future<void> _releaseMicrophone() async {
    final stream = _microphone;
    _microphone = null;
    if (stream == null) return;
    for (final track in stream.getTracks()) {
      await track.stop();
    }
    await stream.dispose();
  }

  @override
  Future<void> close() async {
    if (_closed) {
      await _releaseMicrophone();
      return;
    }
    try {
      await send({'type': 'session.close'});
    } catch (_) {
      /* Release audio even when the transport has already failed. */
    }
    _closed = true;
    try {
      await _disposePeerAttempt();
    } finally {
      await _releaseMicrophone();
    }
  }
}

class AndroidLiveVoiceBackground implements LiveVoiceBackground {
  static const _channel = MethodChannel('com.tarkilhk.wing/live_voice');
  @override
  Future<void> start(
    String title,
    String payload,
    void Function(String) action,
  ) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'action' && call.arguments is String) {
        action(call.arguments as String);
      }
    });
    await _channel.invokeMethod<void>('start', {
      'title': title,
      'payload': payload,
    });
  }

  @override
  Future<void> muted(bool value) => _channel.invokeMethod('muted', value);
  @override
  Future<void> stop() async {
    await _channel.invokeMethod<void>('stop');
    _channel.setMethodCallHandler(null);
  }
}
