import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/chat_output.dart';
import '../models/chat_output_extraction.dart';
import '../models/app_preferences.dart';
import 'android_file_delivery_service.dart';
import 'media_preview_service.dart';
import 'owned_remote_files.dart';
import 'pdf_preview_service.dart';
import 'chat_reading_source.dart';
import 'remote_files_client.dart';
import 'remote_file_saver.dart';
import 'web_preview.dart';
import 'workspace_connection_failure.dart';

enum OutputPreviewKind { image, svg, external, html, pdf, text }

@immutable
final class OutputPreview {
  const OutputPreview({
    required this.kind,
    this.file,
    this.uri,
    this.text,
    this.canOpen = false,
    this.canPlay = false,
    this.isMarkdown = false,
    this.svgSource,
  });
  final OutputPreviewKind kind;
  final RemoteFileDownload? file;
  final Uri? uri;
  final RemoteTextPreview? text;
  final bool canOpen;
  final bool canPlay;
  final bool isMarkdown;
  final String? svgSource;
}

@immutable
final class ChatOutputsObservation {
  ChatOutputsObservation({
    required this.hasObservation,
    required Iterable<ChatOutput> outputs,
    required this.loading,
    required this.hasMore,
    required this.error,
    required this.retryable,
    required this.retryRefresh,
    required this.retired,
  }) : outputs = List.unmodifiable(outputs);
  final List<ChatOutput> outputs;
  final bool loading;
  final bool hasObservation;
  final bool hasMore;
  final String? error;
  final bool retryable;
  final bool retryRefresh;
  final bool retired;
}

/// Captured output discovery, preparation and file-delivery policy for one route.
/// Navigation, theme, focus and rendering belong to the view.
final class ChatOutputsSession extends ChangeNotifier {
  ChatOutputsSession({
    required this._history,
    required Future<RemoteFileDownload> Function(String path) download,
    required Future<RemoteTextPreview> Function(String path) readText,
    Future<void> Function(RemoteFileDownload)? deliver,
    AndroidFileDeliveryService fileDelivery =
        const AndroidFileDeliveryService(),
    MediaPreviewService mediaPreview = const MediaPreviewService(),
  }) : _downloadFile = download,
       _previewText = readText,
       _deliver = deliver ?? shareRemoteFile,
       _viewer = fileDelivery,
       _player = mediaPreview {
    _history.addListener(_historyChanged);
  }

  final ChatReadingSource _history;
  final Future<RemoteFileDownload> Function(String) _downloadFile;
  final Future<RemoteTextPreview> Function(String) _previewText;
  final Future<void> Function(RemoteFileDownload) _deliver;
  final AndroidFileDeliveryService _viewer;
  final MediaPreviewService _player;
  final _outputs =
      <String, ({ChatOutput item, ChatReadingPosition? position})>{};
  ChatReadingContinuation? _next;
  bool _loading = false;
  bool _hasObservation = false;
  String? _error;
  bool _retryable = false;
  bool _retryRefresh = false;
  bool _retired = false;
  bool _active = true;
  int _notificationDepth = 0;

  ChatOutputsObservation get observation => ChatOutputsObservation(
    hasObservation: _hasObservation,
    outputs: _outputs.values.map((entry) => entry.item),
    loading: _loading,
    hasMore: !_retired && (!_hasObservation || _next != null),
    error: _retired
        ? 'This chat changed. Close Chat items and open it again.'
        : _error,
    retryable: !_retired && _retryable,
    retryRefresh: _retryRefresh,
    retired: _retired,
  );

  void _historyChanged() {
    if (!_active || _retired || _history.current) return;
    _retired = true;
    _loading = false;
    _notify();
  }

  Future<void> load({bool refresh = false}) async {
    _historyChanged();
    if (!_active ||
        _retired ||
        _loading ||
        !refresh && _hasObservation && _next == null) {
      return;
    }
    final after = refresh ? null : _next;
    _loading = true;
    _error = null;
    _retryable = false;
    _notify();
    if (!_active || _retired) return;
    try {
      final page = await _history.load(after);
      if (!_active || _retired) return;
      final outputs = extractChatOutputs(page.rows.reversed);
      if (refresh) _outputs.clear();
      for (final output in outputs) {
        _outputs.putIfAbsent(output.target, () {
          final rowId = output.sourceRowId;
          return (
            item: output,
            position: rowId == null ? null : page.positionFor(rowId),
          );
        });
      }
      _next = page.next;
      _hasObservation = true;
    } catch (error) {
      _historyChanged();
      if (!_active || _retired) return;
      _retryable = isTemporaryWorkspaceFailure(error);
      _retryRefresh = refresh;
      _error = _outputs.isEmpty
          ? "Couldn't load this chat's items. Check the Hermes connection, then try again."
          : "Couldn't load more items. Your current results are still here. Check the Hermes connection, then try again.";
    } finally {
      if (_active && !_retired) {
        _loading = false;
        _notify();
      }
    }
  }

  ChatReadingPosition? _positionFor(ChatOutput output) {
    final entry = _outputs[output.target];
    return _active && entry != null && identical(entry.item, output)
        ? entry.position
        : null;
  }

  bool canShowSource(ChatOutput output) => _positionFor(output) != null;

  bool showSource(ChatOutput output) {
    final position = _positionFor(output);
    return position != null && _history.show(position);
  }

  void _requireActive() {
    if (!_active) throw StateError('This output route is closed.');
  }

  Future<RemoteFileDownload> download(String path) async {
    _requireActive();
    final file = await _downloadFile(path);
    _requireActive();
    return file;
  }

  Future<void> share(RemoteFileDownload file) async {
    _requireActive();
    await _deliver(file);
  }

  Future<bool> save(RemoteFileDownload file) async {
    _requireActive();
    return saveRemoteFile(file);
  }

  Future<bool> open(RemoteFileDownload file, {String? mimeType}) async {
    _requireActive();
    return _viewer.openInApp(file, mimeType: mimeType);
  }

  Future<bool> play(
    RemoteFileDownload file, {
    required String title,
    String? mimeType,
    required Map<String, int> appearance,
  }) async {
    _requireActive();
    return _player.open(
      file,
      title: title,
      mimeType: mimeType,
      appearance: appearance,
    );
  }

  Future<void> openLink(String target, WebLinkDestination? destination) async {
    _requireActive();
    await openExternalOutputLink(target, destination);
  }

  Future<OutputPreview> prepare(ChatOutput output) => prepareOutputPreview(
    output: output,
    download: download,
    readText: _previewText,
    supportsPlay: _player.supportsType,
    requireActive: _requireActive,
  );

  void _notify() {
    if (!_active) return;
    ++_notificationDepth;
    try {
      notifyListeners();
    } finally {
      --_notificationDepth;
      if (!_active && _notificationDepth == 0) super.dispose();
    }
  }

  @override
  void dispose() {
    if (!_active) return;
    _active = false;
    _history.removeListener(_historyChanged);
    if (_notificationDepth == 0) super.dispose();
  }
}

Future<void> openExternalOutputLink(
  String target,
  WebLinkDestination? destination,
) async {
  final uri = externalWebLink(target);
  if (uri == null ||
      destination == null ||
      !await openWebLink(uri, destination)) {
    throw StateError('Could not open link');
  }
}

Future<OutputPreview> prepareOutputPreview({
  required ChatOutput output,
  required Future<RemoteFileDownload> Function(String path) download,
  required Future<RemoteTextPreview> Function(String path) readText,
  required bool Function(String label, {String? mimeType}) supportsPlay,
  required void Function() requireActive,
}) async {
  requireActive();
  final path = output.path;
  if (output.kind == ChatOutputKind.image) {
    RemoteFileDownload? file;
    Uri? uri;
    if (path == null &&
        !output.url!.startsWith('data:image/') &&
        (output.isSvg || isSvgFilename(output.label))) {
      return const OutputPreview(kind: OutputPreviewKind.external);
    }
    if (path != null) {
      file = await download(path);
    } else if (output.url!.startsWith('data:image/')) {
      final data = decodeEmbeddedImage(output.url!);
      final extension =
          const {
            'image/png': 'png',
            'image/jpeg': 'jpg',
            'image/gif': 'gif',
            'image/webp': 'webp',
            'image/svg+xml': 'svg',
          }[data.mimeType] ??
          'img';
      file = RemoteFileDownload(
        filename: 'image.$extension',
        bytes: data.bytes,
      );
    } else {
      uri = externalWebLink(output.url!);
      if (uri == null) throw StateError('Invalid image link');
    }
    requireActive();
    if (file != null && file.bytes.length > maxFilePreviewBytes) {
      throw const FormatException('Image attachment too large');
    }
    if (file != null && (output.isSvg || isSvgFilename(file.filename))) {
      return OutputPreview(
        kind: OutputPreviewKind.svg,
        file: file,
        svgSource: utf8.decode(file.bytes),
      );
    }
    return OutputPreview(kind: OutputPreviewKind.image, file: file, uri: uri);
  }
  if (path == null) {
    return const OutputPreview(kind: OutputPreviewKind.external);
  }
  if (_hasHtmlExtension(path) || _hasHtmlExtension(output.label)) {
    return const OutputPreview(kind: OutputPreviewKind.html);
  }
  if (isPdfResource(path: path, label: output.label)) {
    return const OutputPreview(kind: OutputPreviewKind.pdf);
  }
  final text = await readText(path);
  requireActive();
  if (_isHtmlPreview(output, text)) {
    return const OutputPreview(kind: OutputPreviewKind.html);
  }
  if (isPdfResource(
    path: text.path,
    label: output.label,
    mimeType: text.mimeType,
  )) {
    return const OutputPreview(kind: OutputPreviewKind.pdf);
  }
  return OutputPreview(
    kind: OutputPreviewKind.text,
    text: text,
    canOpen: true,
    canPlay: supportsPlay(output.label, mimeType: text.mimeType),
    isMarkdown: _isMarkdownPreview(output, text),
  );
}

bool _isMarkdownPreview(ChatOutput output, RemoteTextPreview preview) {
  if (preview.binary) return false;
  final language = preview.language.trim().toLowerCase();
  final mimeType = preview.mimeType.split(';').first.trim().toLowerCase();
  final label = output.label.toLowerCase();
  final path = preview.path.toLowerCase();
  return language == 'markdown' ||
      language == 'md' ||
      mimeType == 'text/markdown' ||
      label.endsWith('.md') ||
      label.endsWith('.markdown') ||
      path.endsWith('.md') ||
      path.endsWith('.markdown');
}

bool _isHtmlPreview(ChatOutput output, RemoteTextPreview preview) {
  if (preview.binary) return false;
  final mimeType = preview.mimeType.split(';').first.trim().toLowerCase();
  return mimeType == 'text/html' ||
      _hasHtmlExtension(output.label) ||
      _hasHtmlExtension(preview.path);
}

bool _hasHtmlExtension(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.html') || lower.endsWith('.htm');
}
