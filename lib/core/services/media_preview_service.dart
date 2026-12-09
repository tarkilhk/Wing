import 'package:flutter/services.dart';

import 'remote_files_client.dart';

/// Plays an authenticated audio or video download in the native media viewer.
class MediaPreviewService {
  static const channelName = 'com.tarkilhk.wing/media_preview';
  static const maxBytes = maxFilePreviewBytes;

  final MethodChannel _channel;

  const MediaPreviewService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  bool supportsType(String filename, {String? mimeType}) {
    final resolved = _resolveMediaMimeType(filename, mimeType: mimeType);
    return resolved?.startsWith('audio/') == true ||
        resolved?.startsWith('video/') == true;
  }

  Future<bool> open(
    RemoteFileDownload file, {
    required String title,
    String? mimeType,
    Map<String, int>? appearance,
  }) async {
    final resolved = _resolveMediaMimeType(file.filename, mimeType: mimeType);
    if (resolved == null ||
        (!resolved.startsWith('audio/') && !resolved.startsWith('video/'))) {
      return false;
    }
    if (file.bytes.isEmpty || file.bytes.length > maxBytes) {
      throw StateError('This media could not be played on this device.');
    }
    try {
      return await _channel.invokeMethod<bool>('open', {
            'bytes': file.bytes,
            'title': title,
            'mimeType': resolved,
            'appearance': ?appearance,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      throw StateError('This media could not be played on this device.');
    }
  }
}

String? _resolveMediaMimeType(String filename, {String? mimeType}) {
  final normalized = mimeType?.split(';').first.trim().toLowerCase();
  if (normalized != null && _supportedMimeTypes.contains(normalized)) {
    return normalized;
  }
  final dot = filename.lastIndexOf('.');
  if (dot < 0 || dot == filename.length - 1) {
    return null;
  }
  return _mimeByExtension[filename.substring(dot + 1).toLowerCase()];
}

const _mimeByExtension = <String, String>{
  'aac': 'audio/aac',
  'flac': 'audio/flac',
  'm4a': 'audio/mp4',
  'mp3': 'audio/mpeg',
  'oga': 'audio/ogg',
  'ogg': 'audio/ogg',
  'wav': 'audio/wav',
  'weba': 'audio/webm',
  'avi': 'video/x-msvideo',
  'm4v': 'video/mp4',
  'mkv': 'video/x-matroska',
  'mov': 'video/quicktime',
  'mp4': 'video/mp4',
  'mpeg': 'video/mpeg',
  'mpg': 'video/mpeg',
  'webm': 'video/webm',
};

const _supportedMimeTypes = <String>{
  'audio/aac',
  'audio/flac',
  'audio/mp4',
  'audio/mpeg',
  'audio/ogg',
  'audio/wav',
  'audio/webm',
  'audio/x-wav',
  'video/mp4',
  'video/mpeg',
  'video/quicktime',
  'video/webm',
  'video/x-matroska',
  'video/x-msvideo',
};
