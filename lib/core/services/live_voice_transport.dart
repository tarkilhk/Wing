import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'live_voice_session.dart';
import 'android_voice.dart';

class WebRtcLiveVoiceTransport implements LiveVoiceTransport {
  RTCPeerConnection? _peer;
  RTCDataChannel? _channel;
  RTCRtpTransceiver? _videoTransceiver;
  MediaStream? _microphone;
  MediaStream? _videoStream;
  RTCVideoRenderer? _videoRenderer;
  LiveVideoSource _activeVideoSource = LiveVideoSource.none;
  final ValueNotifier<LiveVoiceVideoPreview?> _videoPreview = ValueNotifier(
    null,
  );
  bool _closed = false;
  int _attempt = 0;
  int _videoAttempt = 0;
  Completer<void>? _ice;

  @override
  bool get hasVideoSender => _videoTransceiver != null;

  @override
  ValueListenable<LiveVoiceVideoPreview?> get videoPreview => _videoPreview;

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
  Future<void> setVideoSource(
    LiveVideoSource source, {
    Future<void> Function()? onScreenShareConsentGranted,
  }) async {
    final videoAttempt = ++_videoAttempt;
    bool current() => !_closed && videoAttempt == _videoAttempt;

    if (!source.isActive) {
      await _detachAndStopVideo();
      return;
    }
    if (_closed || _videoTransceiver == null) {
      throw StateError('No negotiated video sender is available.');
    }

    if (source.isScreen) {
      // Stop any active camera before requesting fresh MediaProjection consent
      // so cancellation or switching leaves no leaked hardware camera.
      await _detachAndStopVideo();
      if (!current() || _videoTransceiver == null) return;
      final bool granted;
      try {
        granted = await Helper.requestCapturePermission();
      } catch (_) {
        throw const LiveVoiceVideoPermissionException(
          'Allow screen sharing to show your screen during this voice call.',
        );
      }
      if (!current()) return;
      if (!granted) {
        throw const LiveVoiceVideoPermissionException(
          'Allow screen sharing to show your screen during this voice call.',
        );
      }
      await onScreenShareConsentGranted?.call();
      if (!current() || _videoTransceiver == null) return;

      final stream = await navigator.mediaDevices.getDisplayMedia({
        'audio': false,
        'video': true,
      });
      if (!current() || _videoTransceiver == null) {
        await _stopStream(stream);
        return;
      }
      final track = stream.getVideoTracks().firstOrNull;
      if (track == null) {
        await _stopStream(stream);
        throw StateError('Screen capture did not provide a video track.');
      }
      try {
        await _videoTransceiver!.sender.replaceTrack(track);
        await _configureVideoSender(screen: true);
        if (!current()) {
          await _detachTrackQuietly();
          await _stopStream(stream);
          return;
        }
        _videoStream = stream;
        _activeVideoSource = source;
        if (!_closed) _videoPreview.value = null;
      } catch (_) {
        await _detachTrackQuietly();
        await _stopStream(stream);
        rethrow;
      }
      return;
    }

    // Release any existing screen or camera stream before requesting camera
    // permission so a denial never leaves an active screen track transmitting
    // and front/rear camera switches never overlap on single-camera hardware.
    await _detachAndStopVideo();
    if (!current() || _videoTransceiver == null) return;

    final granted = await AndroidVoice.channel.invokeMethod<bool>(
      'requestCameraPermission',
    );
    if (!current()) return;
    if (granted != true) {
      throw const LiveVoiceVideoPermissionException(
        'Allow camera access in Android app permissions to share live video.',
      );
    }

    final stream = await navigator.mediaDevices.getUserMedia({
      'audio': false,
      'video': {
        'facingMode': source == LiveVideoSource.cameraFront
            ? 'user'
            : 'environment',
        'width': {'ideal': 1280, 'max': 1280},
        'height': {'ideal': 720, 'max': 720},
        'frameRate': {'ideal': 15, 'max': 15},
      },
    });
    if (!current() || _videoTransceiver == null) {
      await _stopStream(stream);
      return;
    }
    final track = stream.getVideoTracks().firstOrNull;
    if (track == null) {
      await _stopStream(stream);
      throw StateError('Camera did not provide a video track.');
    }
    try {
      await _videoTransceiver!.sender.replaceTrack(track);
      await _configureVideoSender(screen: false);
      if (!current()) {
        await _detachTrackQuietly();
        await _stopStream(stream);
        return;
      }
      _videoStream = stream;
      _activeVideoSource = source;
      await _bindPreview(stream, source);
    } catch (_) {
      await _detachTrackQuietly();
      await _stopStream(stream);
      rethrow;
    }
  }

  Future<void> _configureVideoSender({required bool screen}) async {
    final sender = _videoTransceiver?.sender;
    if (sender == null) return;
    try {
      final params = sender.parameters;
      final encodings = params.encodings;
      if (encodings == null || encodings.isEmpty) return;
      for (final encoding in encodings) {
        encoding.maxFramerate = screen ? 10 : 15;
        encoding.maxBitrate = 1500000;
      }
      await sender.setParameters(params);
    } catch (_) {
      // Keep default sender parameters if the platform rejects tuning.
    }
  }

  Future<void> _bindPreview(MediaStream stream, LiveVideoSource source) async {
    var renderer = _videoRenderer;
    if (renderer == null) {
      renderer = RTCVideoRenderer();
      await renderer.initialize();
      if (_closed || !identical(_videoStream, stream)) {
        await renderer.dispose();
        return;
      }
      renderer.addListener(_publishPreview);
      _videoRenderer = renderer;
    }
    renderer.srcObject = stream;
    _publishPreview();
  }

  void _publishPreview() {
    if (_closed || !_activeVideoSource.isActive) {
      if (!_closed) _videoPreview.value = null;
      return;
    }
    final renderer = _videoRenderer;
    final value = renderer?.value;
    final ratio = value != null && value.aspectRatio > 0
        ? value.aspectRatio
        : 16 / 9;
    _videoPreview.value = LiveVoiceVideoPreview(
      source: _activeVideoSource,
      textureId: renderer?.textureId,
      aspectRatio: ratio,
      mirror: _activeVideoSource == LiveVideoSource.cameraFront,
      ready: renderer?.renderVideo == true && renderer?.textureId != null,
    );
  }

  Future<void> _detachTrackQuietly() async {
    try {
      await _videoTransceiver?.sender.replaceTrack(null);
    } catch (_) {
      /* Ignore detach errors during teardown or source switch. */
    }
  }

  Future<void> _stopStream(MediaStream? stream) async {
    if (stream == null) return;
    for (final track in stream.getTracks()) {
      try {
        await track.stop();
      } catch (_) {
        /* Continue stopping remaining tracks. */
      }
    }
    try {
      await stream.dispose();
    } catch (_) {
      /* Ignore already-disposed stream. */
    }
  }

  Future<void> _detachAndStopVideo() async {
    _activeVideoSource = LiveVideoSource.none;
    if (!_closed) _videoPreview.value = null;
    final renderer = _videoRenderer;
    if (renderer != null) {
      try {
        renderer.srcObject = null;
      } catch (_) {
        /* Ignore already-disposed renderer. */
      }
    }
    await _detachTrackQuietly();
    final stream = _videoStream;
    _videoStream = null;
    await _stopStream(stream);
  }

  Future<void> _disposeVideoRenderer() async {
    final renderer = _videoRenderer;
    _videoRenderer = null;
    if (renderer == null) return;
    renderer.removeListener(_publishPreview);
    try {
      renderer.srcObject = null;
    } catch (_) {
      /* Ignore already-disposed renderer. */
    }
    try {
      await renderer.dispose();
    } catch (_) {
      /* Continue teardown. */
    }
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
    ++_videoAttempt;
    final ice = _ice;
    _ice = null;
    if (ice != null && !ice.isCompleted) ice.complete();
    final channel = _channel, peer = _peer;
    _channel = null;
    _peer = null;
    try {
      await _detachAndStopVideo();
    } finally {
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
      try {
        await _disposeVideoRenderer();
      } finally {
        await _releaseMicrophone();
        _videoPreview.dispose();
      }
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
  Future<void> setScreenSharing(bool active) =>
      _channel.invokeMethod<void>('setScreenSharing', active);
  @override
  Future<void> stop() async {
    await _channel.invokeMethod<void>('stop');
    _channel.setMethodCallHandler(null);
  }
}
