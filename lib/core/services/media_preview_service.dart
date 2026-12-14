import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/media_reference.dart';
import 'remote_files_client.dart';

/// Plays authenticated audio/video downloads and extracts bounded video
/// thumbnails through the native media bridge.
class MediaPreviewService {
  static const channelName = 'com.tarkilhk.wing/media_preview';
  static const maxBytes = maxFilePreviewBytes;

  final MethodChannel _channel;

  const MediaPreviewService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  bool supportsType(String filename, {String? mimeType}) {
    final resolved = resolveSupportedMediaMimeType(
      filename,
      mimeType: mimeType,
    );
    return resolved?.startsWith('audio/') == true ||
        resolved?.startsWith('video/') == true;
  }

  bool supportsVideo(String filename, {String? mimeType}) =>
      isSupportedVideoMedia(filename, mimeType: mimeType);

  Future<bool> open(
    RemoteFileDownload file, {
    required String title,
    String? mimeType,
    Map<String, int>? appearance,
  }) async {
    final resolved = resolveSupportedMediaMimeType(
      file.filename,
      mimeType: mimeType,
    );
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

  Future<bool> openFile(
    String path, {
    required String title,
    required String filename,
    String? mimeType,
    Map<String, int>? appearance,
  }) async {
    final resolved = resolveSupportedMediaMimeType(
      filename,
      mimeType: mimeType,
    );
    if (path.trim().isEmpty ||
        resolved == null ||
        (!resolved.startsWith('audio/') && !resolved.startsWith('video/'))) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('openFile', {
            'path': path,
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

  Future<VideoThumbnail?> extractThumbnailFromFile(
    String path, {
    int maxWidth = 512,
    int maxHeight = 512,
  }) async {
    if (path.trim().isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>('thumbnailFromFile', {
        'path': path,
        'maxWidth': maxWidth,
        'maxHeight': maxHeight,
      });
      return _parseThumbnail(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<VideoThumbnail?> extractThumbnailFromBytes(
    Uint8List bytes, {
    required String filename,
    String? mimeType,
    int maxWidth = 512,
    int maxHeight = 512,
  }) async {
    final resolved = resolveSupportedMediaMimeType(
      filename,
      mimeType: mimeType,
    );
    if (resolved == null ||
        !resolved.startsWith('video/') ||
        bytes.isEmpty ||
        bytes.length > maxBytes) {
      return null;
    }
    try {
      final raw = await _channel.invokeMethod<Object?>('thumbnailFromBytes', {
        'bytes': bytes,
        'mimeType': resolved,
        'maxWidth': maxWidth,
        'maxHeight': maxHeight,
      });
      return _parseThumbnail(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  VideoThumbnail? _parseThumbnail(Object? raw) {
    if (raw is! Map) return null;
    final bytes = raw['bytes'];
    if (bytes is! Uint8List || bytes.isEmpty) return null;
    final duration = raw['durationMs'];
    final width = raw['width'];
    final height = raw['height'];
    return VideoThumbnail(
      bytes: bytes,
      durationMs: duration is num && duration > 0 ? duration.toInt() : null,
      width: width is num && width > 0 ? width.toInt() : null,
      height: height is num && height > 0 ? height.toInt() : null,
    );
  }
}

/// Scoped, bounded cache and coalescer for video thumbnails across composer
/// drafts and transcript messages. Keys always pair an authority scope with
/// the attachment target so identical paths never cross connections/sessions.
final class VideoThumbnailCache {
  VideoThumbnailCache({
    MediaPreviewService? service,
    Future<Directory?> Function()? cacheDirectory,
  }) : _service = service ?? const MediaPreviewService(),
       _cacheDirectory = cacheDirectory ?? _defaultCacheDirectory;

  static final VideoThumbnailCache shared = VideoThumbnailCache();

  static const _maxMemoryEntries = 48;
  static const _maxDiskEntries = 64;
  static const _maxConcurrentRemote = 2;

  final MediaPreviewService _service;
  final Future<Directory?> Function() _cacheDirectory;
  final _memory = <(Object, String), VideoThumbnail>{};
  final _inFlight = <(Object, String), Future<VideoThumbnail?>>{};
  final _remoteWaiters = Queue<Completer<void>>();
  int _activeRemote = 0;

  static Future<Directory?> _defaultCacheDirectory() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    try {
      final temp = await getTemporaryDirectory();
      return Directory(
        '${temp.path}${Platform.pathSeparator}video_thumbnails',
      );
    } catch (_) {
      return null;
    }
  }

  VideoThumbnail? peek(Object scope, String target) {
    final key = (scope, target);
    final existing = _memory.remove(key);
    if (existing != null) _memory[key] = existing;
    return existing;
  }

  /// Stores an already-extracted thumbnail under [scope] + [target] (for
  /// example after uploading a locally staged video) so the transcript renders
  /// it immediately without re-downloading the video.
  Future<void> seed(
    Object scope,
    String target,
    VideoThumbnail thumbnail,
  ) async {
    _putMemory((scope, target), thumbnail);
    if (scope is String && scope.isNotEmpty) {
      await _writeDisk(scope, target, thumbnail);
    }
  }

  /// Loads and caches a thumbnail from an app-managed local video file.
  Future<VideoThumbnail?> loadLocalFile({
    required Object scope,
    required String cacheKey,
    required String filePath,
    int maxWidth = 512,
    int maxHeight = 512,
    MediaPreviewService? service,
  }) {
    final key = (scope, cacheKey);
    final cached = peek(scope, cacheKey);
    if (cached != null) return Future<VideoThumbnail?>.value(cached);
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final future = () async {
      try {
        final thumbnail = await (service ?? _service).extractThumbnailFromFile(
          filePath,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
        );
        if (thumbnail != null) _putMemory(key, thumbnail);
        return thumbnail;
      } finally {
        _inFlight.remove(key);
      }
    }();
    _inFlight[key] = future;
    return future;
  }

  /// Loads and caches a thumbnail for a remote video using the captured
  /// [loadBytes] owner. Persistent disk caching is used only when [scope] is a
  /// non-empty canonical authority string.
  Future<VideoThumbnail?> loadRemote({
    required Object scope,
    required String target,
    required String filename,
    required Future<Uint8List> Function(String path) loadBytes,
    int maxWidth = 512,
    int maxHeight = 512,
    MediaPreviewService? service,
  }) {
    final key = (scope, target);
    final cached = peek(scope, target);
    if (cached != null) return Future<VideoThumbnail?>.value(cached);
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final future = () async {
      try {
        if (scope is String && scope.isNotEmpty) {
          final disk = await _readDisk(scope, target);
          if (disk != null) {
            _putMemory(key, disk);
            return disk;
          }
        }
        final Uint8List bytes;
        try {
          bytes = await _withRemoteSlot(() => loadBytes(target));
        } on FormatException {
          return null;
        }
        if (bytes.isEmpty || bytes.length > MediaPreviewService.maxBytes) {
          return null;
        }
        final thumbnail = await (service ?? _service).extractThumbnailFromBytes(
          bytes,
          filename: filename,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
        );
        if (thumbnail != null) {
          _putMemory(key, thumbnail);
          if (scope is String && scope.isNotEmpty) {
            await _writeDisk(scope, target, thumbnail);
          }
        }
        return thumbnail;
      } finally {
        _inFlight.remove(key);
      }
    }();
    _inFlight[key] = future;
    return future;
  }

  Future<T> _withRemoteSlot<T>(Future<T> Function() action) async {
    while (_activeRemote >= _maxConcurrentRemote) {
      final waiter = Completer<void>();
      _remoteWaiters.addLast(waiter);
      await waiter.future;
    }
    _activeRemote++;
    try {
      return await action();
    } finally {
      _activeRemote--;
      if (_remoteWaiters.isNotEmpty) {
        _remoteWaiters.removeFirst().complete();
      }
    }
  }

  void _putMemory((Object, String) key, VideoThumbnail thumbnail) {
    _memory.remove(key);
    _memory[key] = thumbnail;
    while (_memory.length > _maxMemoryEntries) {
      _memory.remove(_memory.keys.first);
    }
  }

  String _diskId(String scope, String target) =>
      sha256.convert(utf8.encode('$scope\u0000$target')).toString();

  Future<VideoThumbnail?> _readDisk(String scope, String target) async {
    try {
      final directory = await _cacheDirectory();
      if (directory == null || !await directory.exists()) return null;
      final id = _diskId(scope, target);
      final imageFile = File('${directory.path}${Platform.pathSeparator}$id.jpg');
      if (!await imageFile.exists()) return null;
      final bytes = await imageFile.readAsBytes();
      if (bytes.isEmpty) return null;
      int? durationMs;
      int? width;
      int? height;
      final metaFile = File('${directory.path}${Platform.pathSeparator}$id.json');
      if (await metaFile.exists()) {
        final decoded = jsonDecode(await metaFile.readAsString());
        if (decoded is Map) {
          final d = decoded['durationMs'];
          final w = decoded['width'];
          final h = decoded['height'];
          if (d is num && d > 0) durationMs = d.toInt();
          if (w is num && w > 0) width = w.toInt();
          if (h is num && h > 0) height = h.toInt();
        }
      }
      return VideoThumbnail(
        bytes: bytes,
        durationMs: durationMs,
        width: width,
        height: height,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeDisk(
    String scope,
    String target,
    VideoThumbnail thumbnail,
  ) async {
    try {
      final directory = await _cacheDirectory();
      if (directory == null) return;
      if (!await directory.exists()) await directory.create(recursive: true);
      final id = _diskId(scope, target);
      final imageFile = File('${directory.path}${Platform.pathSeparator}$id.jpg');
      final metaFile = File('${directory.path}${Platform.pathSeparator}$id.json');
      await imageFile.writeAsBytes(thumbnail.bytes, flush: true);
      await metaFile.writeAsString(
        jsonEncode({
          'durationMs': ?thumbnail.durationMs,
          'width': ?thumbnail.width,
          'height': ?thumbnail.height,
        }),
        flush: true,
      );
      await _pruneDisk(directory);
    } catch (_) {
      // Cache persistence is best-effort and must never fail rendering.
    }
  }

  Future<void> _pruneDisk(Directory directory) async {
    try {
      final images = <({File file, DateTime modified})>[];
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.jpg')) {
          final stat = await entity.stat();
          images.add((file: entity, modified: stat.modified));
        }
      }
      if (images.length <= _maxDiskEntries) return;
      images.sort((a, b) => a.modified.compareTo(b.modified));
      final excess = images.length - _maxDiskEntries;
      for (var index = 0; index < excess; index++) {
        final jpg = images[index].file;
        final meta = File(
          '${jpg.path.substring(0, jpg.path.length - 4)}.json',
        );
        if (await jpg.exists()) await jpg.delete();
        if (await meta.exists()) await meta.delete();
      }
    } catch (_) {
      // Ignore best-effort cleanup errors.
    }
  }

  void clear() {
    _memory.clear();
    _inFlight.clear();
  }
}
