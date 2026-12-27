import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AndroidSharedFile {
  final String path;
  final String name;
  final String mediaType;
  final int byteLength;

  const AndroidSharedFile({
    required this.path,
    required this.name,
    required this.mediaType,
    required this.byteLength,
  });

  factory AndroidSharedFile.fromMap(Map<Object?, Object?> map) {
    final path = map['path'];
    final name = map['name'];
    final mediaType = map['mediaType'];
    final byteLength = map['byteLength'];
    return AndroidSharedFile(
      path: path is String ? path.trim() : '',
      name: name is String ? name.trim() : '',
      mediaType: mediaType is String
          ? mediaType.trim()
          : 'application/octet-stream',
      byteLength: byteLength is num ? byteLength.toInt() : 0,
    );
  }

  bool get isImage => mediaType.toLowerCase().startsWith('image/');
}

class AndroidSharePayload {
  final String? id;
  final String? text;
  final List<AndroidSharedFile> files;
  final Map<String, String>? target;
  final int pendingCount;

  const AndroidSharePayload({
    this.id,
    this.text,
    this.files = const [],
    this.target,
    this.pendingCount = 1,
  });

  bool get isEmpty => (text == null || text!.isEmpty) && files.isEmpty;

  static AndroidSharePayload? fromPlatform(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final rawId = raw['id'];
    if (rawId is! String) {
      return null;
    }
    final id = rawId.trim();
    if (id.isEmpty) {
      return null;
    }
    final rawText = raw['text'];
    final textValue = rawText is String ? rawText.trim() : null;
    final rawFiles = raw['files'];
    if (rawFiles is! List) {
      return null;
    }
    final files = <AndroidSharedFile>[];
    for (final rawFile in rawFiles) {
      if (rawFile is! Map) {
        return null;
      }
      final file = AndroidSharedFile.fromMap(
        rawFile.map((key, value) => MapEntry<Object?, Object?>(key, value)),
      );
      if (file.path.isEmpty || file.name.isEmpty || file.byteLength <= 0) {
        return null;
      }
      files.add(file);
    }
    final rawPendingCount = raw['pendingCount'];
    final pendingCount = rawPendingCount is int && rawPendingCount > 0
        ? rawPendingCount
        : 1;
    final payload = AndroidSharePayload(
      id: id,
      text: textValue == null || textValue.isEmpty ? null : textValue,
      files: files,
      target: _validatedTarget(raw['target']),
      pendingCount: pendingCount,
    );
    return payload.isEmpty ? null : payload;
  }
}

/// Receives text, URLs, images, and files sent through Android share intents.
class AndroidShareIntentService {
  static const channelName = 'com.tarkilhk.wing/share';
  static const _channel = MethodChannel(channelName);
  static const _genericIntakeError = 'Shared content could not be imported.';
  static const _maxPreviewFileBytes = 32 * 1024 * 1024;

  final ValueNotifier<AndroidSharePayload?> pendingShare =
      ValueNotifier<AndroidSharePayload?>(null);
  // A live capture can arrive while the oldest share awaits review. Keep
  // that review's identity stable through staging and acknowledgement.
  final ValueNotifier<AndroidSharePayload?> pendingCapture = ValueNotifier(
    null,
  );
  // Monotonic arrival signal for live external share intents so a previously
  // dismissed pending share reopens when the user shares again from Android.
  final ValueNotifier<int> shareArrival = ValueNotifier<int>(0);
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  final ValueNotifier<({bool active, int count})> importing =
      ValueNotifier<({bool active, int count})>((active: false, count: 0));
  final ValueNotifier<String?> intakeError = ValueNotifier<String?>(null);

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    _channel.setMethodCallHandler(_handleMethodCall);
    try {
      final raw = await _channel.invokeMethod<Object?>('getPendingShare');
      if (raw != null) {
        _publish(raw);
      }
    } on MissingPluginException {
      // Non-Android hosts have no share-intent bridge.
    } on PlatformException {
      intakeError.value = _genericIntakeError;
    }
  }

  Future<bool> acknowledgeShare(AndroidSharePayload payload) async {
    final capture = identical(pendingCapture.value, payload);
    final slot = capture ? pendingCapture : pendingShare;
    final current = slot.value;
    final id = payload.id;
    if (current == null || id == null || id.isEmpty || current.id != id) {
      return false;
    }
    try {
      final raw = await _channel.invokeMethod<Object?>('acknowledgeShare', {
        'id': id,
      });
      if (slot.value?.id != id) {
        return false;
      }
      if (raw == null) {
        slot.value = null;
        if (!capture) pendingCount.value = 0;
        return true;
      }
      final next = AndroidSharePayload.fromPlatform(raw);
      if (next == null || next.id == id) {
        return false;
      }
      if (capture) {
        pendingCapture.value = null;
        if (pendingShare.value?.id != next.id) pendingShare.value = next;
        pendingCount.value = next.pendingCount;
      } else {
        pendingShare.value = pendingCapture.value?.id == next.id ? null : next;
        pendingCount.value = pendingShare.value == null ? 0 : next.pendingCount;
      }
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> capturePhoto(Map<String, String> target) async {
    final validatedTarget = _validatedTarget(target);
    if (validatedTarget == null) {
      throw StateError('Camera destination is unavailable.');
    }
    try {
      await _channel.invokeMethod<void>('capturePhoto', {
        'target': validatedTarget,
      });
    } on MissingPluginException {
      throw StateError('Camera is unavailable on this device.');
    } on PlatformException {
      throw StateError('Camera could not be opened.');
    }
  }

  /// Bounded read of one staged native intake file for thumbnail/full preview.
  Future<Uint8List?> readSharedFileBytes(AndroidSharedFile file) async {
    final path = file.path.trim();
    if (path.isEmpty ||
        file.byteLength <= 0 ||
        file.byteLength > _maxPreviewFileBytes) {
      return null;
    }
    try {
      final ioFile = File(path);
      if (!ioFile.existsSync()) return null;
      final length = await ioFile.length();
      if (length <= 0 || length > _maxPreviewFileBytes) return null;
      return await ioFile.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'shareImportState':
        final args = call.arguments;
        if (args is Map) {
          final active = args['importing'] == true;
          final rawCount = args['count'];
          final count = rawCount is int && rawCount > 0 ? rawCount : 0;
          importing.value = (active: active, count: active ? count : 0);
        }
        return;
      case 'sharePayload':
        importing.value = (active: false, count: 0);
        _publish(call.arguments, fromLiveIntent: true);
        return;
      case 'shareError':
        importing.value = (active: false, count: 0);
        final message = call.arguments is String
            ? (call.arguments as String).trim()
            : '';
        intakeError.value = message.isEmpty ? _genericIntakeError : message;
        return;
    }
  }

  void _publish(Object? raw, {bool fromLiveIntent = false}) {
    final payload = AndroidSharePayload.fromPlatform(raw);
    if (payload == null) {
      intakeError.value = _genericIntakeError;
      return;
    }
    final current = pendingShare.value;
    if (current?.id == payload.id || pendingCapture.value?.id == payload.id) {
      if (payload.target == null) {
        pendingCount.value = payload.pendingCount;
        if (fromLiveIntent) shareArrival.value++;
      }
      return;
    }
    if (current == null) {
      pendingCount.value = payload.pendingCount;
      pendingShare.value = payload;
      if (fromLiveIntent && payload.target == null) shareArrival.value++;
    } else if (payload.target != null) {
      pendingCapture.value = payload;
    } else if (fromLiveIntent) {
      pendingCount.value = payload.pendingCount;
      shareArrival.value++;
    }
  }

  void clearIntakeError() => intakeError.value = null;

  void dispose() {
    _channel.setMethodCallHandler(null);
    pendingShare.dispose();
    pendingCapture.dispose();
    shareArrival.dispose();
    pendingCount.dispose();
    importing.dispose();
    intakeError.dispose();
  }
}

Map<String, String>? _validatedTarget(Object? raw) {
  if (raw is! Map) {
    return null;
  }
  final keys = raw.containsKey('room')
      ? const ['connection', 'connection_identity', 'room']
      : const ['connection', 'connection_identity', 'profile', 'session'];
  if (raw.keys.any((key) => !keys.contains(key))) return null;
  final target = <String, String>{};
  for (final key in keys) {
    final value = raw[key];
    if (value is! String || value.trim().isEmpty) {
      return null;
    }
    target[key] = value.trim();
  }
  return Map.unmodifiable(target);
}
