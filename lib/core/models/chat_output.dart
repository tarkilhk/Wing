import 'media_reference.dart';

enum ChatOutputKind { image, file, link }

class ChatOutput {
  final ChatOutputKind kind;
  final String? path;
  final String? url;
  final String label;
  final String? fragment;
  final int? sourceRowId;

  const ChatOutput({
    required this.kind,
    required this.path,
    required this.url,
    required this.label,
    this.fragment,
    this.sourceRowId,
  });

  String get target => path ?? url!;

  bool get isSvg => isSvgFilename(path ?? Uri.tryParse(url ?? '')?.path ?? '');

  bool get isVideo =>
      kind == ChatOutputKind.file &&
      (isSupportedVideoMedia(label) ||
          (path != null && isSupportedVideoMedia(path!)));
}

bool isSvgFilename(String filename) => filename.toLowerCase().endsWith('.svg');

/// Returns a file output for an explicit Markdown target that Hermes can read.
/// Web URLs and other URI schemes are left to their dedicated handlers.
ChatOutput? explicitRemoteFileOutput(String target) {
  final normalized = _normalizeExplicitMarkdownTarget(target);
  if (normalized == null) return null;
  if (isMediaWebUrl(normalized) ||
      hasUnsupportedMediaScheme(normalized) ||
      !_looksLikeExplicitFileTarget(normalized)) {
    return null;
  }
  return ChatOutput(
    kind: isMediaImagePath(normalized)
        ? ChatOutputKind.image
        : ChatOutputKind.file,
    path: normalized,
    url: null,
    label: _decodedPathLabel(normalized),
    fragment: target.contains('#')
        ? _decodeExplicitPath(target.substring(target.indexOf('#') + 1))
        : null,
  );
}

/// Links in a document are relative to that document, not the chat's cwd.
ChatOutput? resolveDocumentFileLink(String target, String documentPath) {
  final output = explicitRemoteFileOutput(
    target.startsWith('#')
        ? Uri(pathSegments: documentPath.split('/')).toString() + target
        : target,
  );
  if (output == null) return null;
  var path = output.path!;
  if (!RegExp(r'^(?:/|~[\\/]|[A-Za-z]:[\\/]|\\\\)').hasMatch(path)) {
    final windows = RegExp(r'^(?:[A-Za-z]:[\\/]|\\\\)').hasMatch(documentPath);
    path = Uri.decodeComponent(
      Uri(
            pathSegments:
                (windows ? documentPath.replaceAll('\\', '/') : documentPath)
                    .split('/'),
          )
          .resolveUri(
            Uri(
              pathSegments: (windows ? path.replaceAll('\\', '/') : path).split(
                '/',
              ),
            ),
          )
          .path,
    );
    if (windows) path = path.replaceAll('/', '\\');
  }
  return ChatOutput(
    kind: output.kind,
    path: path,
    url: null,
    label: output.label,
    fragment: output.fragment,
  );
}

String _decodedPathLabel(String path) =>
    path.split(RegExp(r'[\\/]')).where((part) => part.isNotEmpty).lastOrNull ??
    path;

/// MEDIA carries a literal server filename; percent signs, query characters
/// and Windows separators are not URL syntax (except in an explicit file URI).
ChatOutput? mediaRemoteFileOutput(String target) {
  final path = normalizeMediaPath(target);
  if (isMediaWebUrl(path) ||
      hasUnsupportedMediaScheme(path) ||
      !_looksLikeExplicitFileTarget(path)) {
    return null;
  }
  return ChatOutput(
    kind: isMediaImagePath(path) ? ChatOutputKind.image : ChatOutputKind.file,
    path: path,
    url: null,
    label: _decodedPathLabel(path),
  );
}

String? _normalizeExplicitMarkdownTarget(String target) {
  final value = target.trim();
  if (value.toLowerCase().startsWith('file:')) {
    return normalizeMediaPath(value);
  }
  if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value) || value.startsWith(r'\\')) {
    return _decodeExplicitPath(_withoutUriSuffix(value));
  }
  final uri = Uri.tryParse(value);
  if (uri == null) return _decodeExplicitPath(_withoutUriSuffix(value));
  if (uri.hasScheme || uri.host.isNotEmpty) return null;
  return _decodeExplicitPath(_withoutUriSuffix(value));
}

String _withoutUriSuffix(String value) {
  final query = value.indexOf('?');
  final fragment = value.indexOf('#');
  final end = [
    if (query >= 0) query,
    if (fragment >= 0) fragment,
  ].fold(value.length, (current, index) => index < current ? index : current);
  return value.substring(0, end);
}

String _decodeExplicitPath(String value) {
  try {
    return Uri.decodeComponent(value);
  } on ArgumentError {
    return value;
  }
}

bool _looksLikeExplicitFileTarget(String value) {
  if (isMediaFilePath(value)) return true;
  final leaf = value.split(RegExp(r'[\\/]')).last;
  return leaf.isNotEmpty &&
      leaf != '.' &&
      leaf != '..' &&
      leaf.contains('.') &&
      !leaf.startsWith('#');
}
