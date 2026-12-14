import 'dart:typed_data';

import 'package:meta/meta.dart';

// Desktop's MEDIA parser at upstream 0caf219aafdf40522f7bfc3ce8756e4eae463a04.
// An extension anchors unquoted paths containing spaces; quoted targets can
// have any extension. Never interpret a server path as a device-local file.
const _extensions =
    'markdown|png|jpg|jpeg|gif|webp|bmp|tiff|svg|mp4|mov|avi|mkv|webm|3gp|'
    'mp3|m2a|wav|ogg|opus|m4a|flac|pdf|docx|doc|odt|rtf|txt|md|epub|'
    'xlsx|xls|ods|csv|tsv|json|xml|yaml|yml|kmz|kml|geojson|gpx|'
    'pptx|ppt|odp|key|zip|tar|gz|tgz|bz2|xz|7z|rar|apk|ipa|html|htm';
final _anchoredPath =
    r'(?:~/|/|[A-Za-z]:[/\\])\S+?(?:[^\S\n]+\S+?)*?\.(?:' +
    _extensions +
    r''')(?=[\s`"'*_,;:)\]}]|MEDIA:|$)''';
final mediaReferencePattern =
    r'''[`"']?MEDIA:\s*(`[^`\n]+`|"[^"\n]+"|'[^'\n]+'|''' +
    _anchoredPath +
    r'''|\S+)[`"']?''';

String mediaReferenceTarget(String value) {
  var target = value.trim();
  if (target.length > 1 &&
      {'`', '"', "'"}.contains(target[0]) &&
      target[0] == target[target.length - 1]) {
    target = target.substring(1, target.length - 1);
  }
  return target.replaceFirst(RegExp(r'''[`"'*_]{1,3}$'''), '');
}

final _imageExtension = RegExp(
  r'\.(?:png|jpe?g|gif|webp|svg|bmp)(?:\?.*)?$',
  caseSensitive: false,
);

bool isMediaImagePath(String path) => _imageExtension.hasMatch(path);

/// Resolves a supported audio/video MIME type from [mimeType] or [filename]'s
/// extension. This is Wing's single finite in-app media classification policy.
String? resolveSupportedMediaMimeType(String filename, {String? mimeType}) {
  final normalized = mimeType?.split(';').first.trim().toLowerCase();
  if (normalized != null && _supportedMediaMimeTypes.contains(normalized)) {
    return normalized;
  }
  var clean = filename.trim();
  final query = clean.indexOf('?');
  if (query >= 0) clean = clean.substring(0, query);
  final fragment = clean.indexOf('#');
  if (fragment >= 0) clean = clean.substring(0, fragment);
  final dot = clean.lastIndexOf('.');
  if (dot < 0 || dot == clean.length - 1) return null;
  return _mediaMimeByExtension[clean.substring(dot + 1).toLowerCase()];
}

/// Whether [filename] / [mimeType] identifies a supported video media item.
bool isSupportedVideoMedia(String filename, {String? mimeType}) =>
    resolveSupportedMediaMimeType(
      filename,
      mimeType: mimeType,
    )?.startsWith('video/') ==
    true;

/// Formats a positive video duration in milliseconds as `m:ss` or `h:mm:ss`.
String? formatVideoDuration(int? durationMs) {
  if (durationMs == null || durationMs <= 0) return null;
  final duration = Duration(milliseconds: durationMs);
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  if (duration.inHours > 0) {
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    return '${duration.inHours}:$minutes:$seconds';
  }
  return '${duration.inMinutes}:$seconds';
}

/// Bounded extracted video-frame thumbnail and optional duration metadata.
@immutable
final class VideoThumbnail {
  VideoThumbnail({
    required List<int> bytes,
    this.durationMs,
    this.width,
    this.height,
  }) : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  final Uint8List bytes;
  final int? durationMs;
  final int? width;
  final int? height;

  String? get formattedDuration => formatVideoDuration(durationMs);
}

const _mediaMimeByExtension = <String, String>{
  'aac': 'audio/aac',
  'flac': 'audio/flac',
  'm4a': 'audio/mp4',
  'mp3': 'audio/mpeg',
  'oga': 'audio/ogg',
  'ogg': 'audio/ogg',
  'wav': 'audio/wav',
  'weba': 'audio/webm',
  '3gp': 'video/3gpp',
  'avi': 'video/x-msvideo',
  'm4v': 'video/mp4',
  'mkv': 'video/x-matroska',
  'mov': 'video/quicktime',
  'mp4': 'video/mp4',
  'mpeg': 'video/mpeg',
  'mpg': 'video/mpeg',
  'webm': 'video/webm',
};

const _supportedMediaMimeTypes = <String>{
  'audio/aac',
  'audio/flac',
  'audio/mp4',
  'audio/mpeg',
  'audio/ogg',
  'audio/wav',
  'audio/webm',
  'audio/x-wav',
  'video/3gpp',
  'video/mp4',
  'video/mpeg',
  'video/quicktime',
  'video/webm',
  'video/x-matroska',
  'video/x-msvideo',
};

String normalizeMediaPath(String value) {
  final normalized = value.trim().replaceFirst(RegExp(r'[),.;]+$'), '');
  if (!normalized.toLowerCase().startsWith('file:')) return normalized;
  final uri = Uri.tryParse(normalized);
  if (uri == null || uri.scheme.toLowerCase() != 'file') return normalized;
  var path = uri.path;
  try {
    path = Uri.decodeComponent(path);
  } on ArgumentError {
    // Keep the gateway path literal when its percent encoding is malformed.
  }
  if (uri.host.isNotEmpty) path = '//${uri.host}$path';
  if (RegExp(r'^/[A-Za-z]:/').hasMatch(path)) path = path.substring(1);
  return path;
}

bool isMediaFilePath(String value) => RegExp(
  r'^(?:file:|/|[~.][\\/]|\.\.[\\/]|[a-z]:[\\/]|\\\\)',
  caseSensitive: false,
).hasMatch(value);

bool isMediaWebUrl(String value) =>
    value.startsWith('http://') || value.startsWith('https://');

bool hasUnsupportedMediaScheme(String value) {
  if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value)) return false;
  return RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:').hasMatch(value);
}
