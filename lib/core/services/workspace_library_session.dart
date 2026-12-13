import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/app_preferences.dart';
import '../models/chat_output.dart';
import '../models/chat_output_extraction.dart';
import '../models/library_item.dart';
import 'android_file_delivery_service.dart';
import 'chat_outputs_session.dart';
import 'media_preview_service.dart';
import 'owned_remote_files.dart';
import 'pdf_preview_service.dart';
import 'remote_file_saver.dart';
import 'remote_files_client.dart';
import 'web_preview.dart';

/// Narrow source boundary for cross-chat library discovery and item actions.
abstract class WorkspaceLibrarySource {
  /// Optional refresh hook to populate cross-profile chat summaries before scan.
  Future<void>? refreshObservedChats() => null;

  /// Returns known recent chats across profiles, sorted newest-first.
  List<LibraryChatSummary> observedChats();

  /// Returns already-loaded/cached messages synchronously if available.
  List<Map<String, dynamic>> cachedMessages(
    String profileName,
    String sessionId,
  );

  /// Fetches the latest saved message page for one chat, bounded by [limit].
  Future<List<Map<String, dynamic>>> fetchRecentMessages(
    String profileName,
    String sessionId, {
    int limit = 100,
  });

  /// Opens a remote-files handle bound to one item's exact profile and session.
  OwnedRemoteFiles openRemoteFiles(String profileName, String sessionId);

  /// Opens the originating conversation and jumps to [LibraryItem.output.sourceRowId].
  Future<void> openSourceMessage(LibraryItem item);
}

/// Cross-chat Library controller owning bounded indexing, file preview/share
/// preparation, and generation-fenced lifecycle.
final class WorkspaceLibrarySession extends ChangeNotifier {
  WorkspaceLibrarySession({
    required this._source,
    this.maxServerChats = 24,
    this.maxConcurrency = 3,
    this.pageLimit = 100,
    this.initialProfile,
    Future<void> Function(RemoteFileDownload)? deliver,
    Future<bool> Function(RemoteFileDownload)? saveFile,
    AndroidFileDeliveryService fileDelivery =
        const AndroidFileDeliveryService(),
    MediaPreviewService mediaPreview = const MediaPreviewService(),
  }) : assert(maxServerChats >= 0),
       assert(maxConcurrency >= 1),
       assert(pageLimit >= 1),
       _deliver = deliver ?? shareRemoteFile,
       _saveFile = saveFile ?? saveRemoteFile,
       _viewer = fileDelivery,
       _player = mediaPreview {
    _seedFromCache();
  }

  final WorkspaceLibrarySource _source;
  final int maxServerChats;
  final int maxConcurrency;
  final int pageLimit;
  final String? initialProfile;
  final Future<void> Function(RemoteFileDownload) _deliver;
  final Future<bool> Function(RemoteFileDownload) _saveFile;
  final AndroidFileDeliveryService _viewer;
  final MediaPreviewService _player;

  static const _maxThumbnailEntries = 48;

  final _knownChats = <LibraryChatSummary>[];
  final _profiles = <LibraryProfileSummary>[];
  final _itemsByChat = <(String, String), List<LibraryItem>>{};
  final _indexedChats = <(String, String)>{};
  final _remoteFiles = <(String, String), OwnedRemoteFiles>{};
  final _thumbnailCache = <(String, String, String), Uint8List>{};
  final _inFlightThumbnails = <(String, String, String), Future<Uint8List?>>{};

  bool _loading = false;
  bool _refreshing = false;
  int _failedChatCount = 0;
  String? _error;
  bool _active = true;
  int _generation = 0;
  int _notificationDepth = 0;

  WorkspaceLibraryObservation get observation {
    final knownKeys = {for (final chat in _knownChats) chat.chatKey};
    final indexedCount = _indexedChats.intersection(knownKeys).length;
    return WorkspaceLibraryObservation(
      items: _orderedItems(),
      indexedChatCount: indexedCount,
      totalKnownChatCount: _knownChats.length,
      profileCount: _profiles.length,
      loading: _loading,
      refreshing: _refreshing,
      failedChatCount: _failedChatCount,
      error: _error,
      profiles: _profiles,
    );
  }

  bool _isCurrent(int generation) => _active && _generation == generation;

  void _requireActive() {
    if (!_active) throw StateError('This library session is closed.');
  }

  List<LibraryChatSummary> _readSortedObservedChats() {
    final raw = _source.observedChats();
    final unique = <(String, String), LibraryChatSummary>{};
    for (final chat in raw) {
      final existing = unique[chat.chatKey];
      if (existing == null || chat.updatedAt.isAfter(existing.updatedAt)) {
        unique[chat.chatKey] = chat;
      }
    }
    final sorted = unique.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return sorted;
  }

  void _syncMetadata(List<LibraryChatSummary> chats) {
    _knownChats
      ..clear()
      ..addAll(chats);
    final profileMap = <String, LibraryProfileSummary>{};
    for (final chat in chats) {
      final existing = profileMap[chat.profileName];
      if (existing == null ||
          (!existing.isDefaultProfile && chat.isDefaultProfile)) {
        profileMap[chat.profileName] = LibraryProfileSummary(
          profileName: chat.profileName,
          isDefaultProfile: chat.isDefaultProfile,
        );
      }
    }
    final sortedProfiles = profileMap.values.toList()
      ..sort((a, b) {
        if (a.isDefaultProfile != b.isDefaultProfile) {
          return a.isDefaultProfile ? -1 : 1;
        }
        return a.profileName.toLowerCase().compareTo(
          b.profileName.toLowerCase(),
        );
      });
    _profiles
      ..clear()
      ..addAll(sortedProfiles);
  }

  void _seedFromCache() {
    try {
      final chats = _readSortedObservedChats();
      _syncMetadata(chats);
      for (final chat in chats) {
        final cached = _source.cachedMessages(chat.profileName, chat.sessionId);
        if (cached.isEmpty) continue;
        _storeExtracted(chat, cached);
      }
    } catch (_) {
      // Initial sync failure is surfaced when refresh runs.
    }
  }

  void _storeExtracted(
    LibraryChatSummary chat,
    List<Map<String, dynamic>> messages,
  ) {
    final outputs = extractChatOutputs(messages.reversed);
    _itemsByChat[chat.chatKey] = [
      for (final output in outputs)
        LibraryItem(
          output: output,
          profileName: chat.profileName,
          sessionId: chat.sessionId,
          chatTitle: chat.title,
          updatedAt: chat.updatedAt,
          isDefaultProfile: chat.isDefaultProfile,
        ),
    ];
    _indexedChats.add(chat.chatKey);
  }

  List<LibraryItem> _orderedItems() {
    final result = <LibraryItem>[];
    for (final chat in _knownChats) {
      final items = _itemsByChat[chat.chatKey];
      if (items != null) result.addAll(items);
    }
    return result;
  }

  /// Performs a bounded scan over up to [maxServerChats] newest chats with
  /// concurrency capped at [maxConcurrency].
  Future<void> refresh() async {
    if (!_active) return;
    final generation = ++_generation;

    final discovery = _source.refreshObservedChats();
    if (discovery != null) {
      _refreshing = true;
      _loading = _orderedItems().isEmpty;
      _failedChatCount = 0;
      _error = null;
      _notify();
      if (!_isCurrent(generation)) return;
      try {
        await discovery;
      } catch (_) {
        // Fall back to already-known chats if cross-profile discovery fails.
      }
      if (!_isCurrent(generation)) return;
    }

    final List<LibraryChatSummary> chats;
    try {
      chats = _readSortedObservedChats();
    } catch (_) {
      if (!_isCurrent(generation)) return;
      _loading = false;
      _refreshing = false;
      _error =
          "Couldn't load recent chats. Check the Hermes connection, then try again.";
      _notify();
      return;
    }

    _syncMetadata(chats);
    final knownKeys = {for (final chat in chats) chat.chatKey};
    _itemsByChat.removeWhere((key, _) => !knownKeys.contains(key));
    _indexedChats.removeWhere((key) => !knownKeys.contains(key));

    // Seed any newly cached chats immediately before network scan.
    for (final chat in chats) {
      if (_indexedChats.contains(chat.chatKey)) continue;
      try {
        final cached = _source.cachedMessages(chat.profileName, chat.sessionId);
        if (cached.isNotEmpty) {
          _storeExtracted(chat, cached);
        }
      } catch (_) {
        // Ignore cache read error; server fetch will attempt recovery.
      }
    }

    final targets = chats.take(maxServerChats).toList();
    if (targets.isEmpty) {
      _loading = false;
      _refreshing = false;
      _failedChatCount = 0;
      _error = null;
      _notify();
      return;
    }

    _refreshing = true;
    _loading = _orderedItems().isEmpty;
    _failedChatCount = 0;
    _error = null;
    _notify();
    if (!_isCurrent(generation)) return;

    var nextIndex = 0;
    var failedCount = 0;

    Future<void> worker() async {
      while (_isCurrent(generation)) {
        final index = nextIndex++;
        if (index >= targets.length) return;
        final chat = targets[index];
        try {
          final messages = await _source.fetchRecentMessages(
            chat.profileName,
            chat.sessionId,
            limit: pageLimit,
          );
          if (!_isCurrent(generation)) return;
          _storeExtracted(chat, messages);
          if (_loading && _orderedItems().isNotEmpty) {
            _loading = false;
          }
          _notify();
        } catch (_) {
          if (!_isCurrent(generation)) return;
          failedCount++;
          _failedChatCount = failedCount;
          _notify();
        }
      }
    }

    final workerCount = math.min(maxConcurrency, targets.length);
    await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
    if (!_isCurrent(generation)) return;

    _refreshing = false;
    _loading = false;
    _failedChatCount = failedCount;
    if (failedCount > 0) {
      final hasItems = _orderedItems().isNotEmpty;
      _error = hasItems
          ? "Couldn't scan $failedCount of ${targets.length} recent ${targets.length == 1 ? 'chat' : 'chats'}. Already indexed items are still shown."
          : "Couldn't scan recent chats. Check the Hermes connection, then try again.";
    } else {
      _error = null;
    }
    _notify();
  }

  OwnedRemoteFiles _remoteFilesFor(String profileName, String sessionId) {
    _requireActive();
    return _remoteFiles.putIfAbsent(
      (profileName, sessionId),
      () => _source.openRemoteFiles(profileName, sessionId),
    );
  }

  Future<RemoteFileDownload> download(LibraryItem item, {String? path}) async {
    _requireActive();
    final targetPath = path ?? item.output.path;
    if (targetPath == null) {
      throw StateError('This item does not have a remote file path.');
    }
    final files = _remoteFilesFor(item.profileName, item.sessionId);
    final file = await files.download(targetPath);
    _requireActive();
    return file;
  }

  Future<RemoteTextPreview> _readText(LibraryItem item, String path) async {
    _requireActive();
    final files = _remoteFilesFor(item.profileName, item.sessionId);
    final preview = await files.readText(path);
    _requireActive();
    return preview;
  }

  Future<void> share(RemoteFileDownload file) async {
    _requireActive();
    await _deliver(file);
  }

  /// Downloads [item] using its originating profile/session `OwnedRemoteFiles`
  /// and shares it via Wing's file delivery helper.
  Future<void> shareItem(LibraryItem item) async {
    final file = await download(item);
    await share(file);
  }

  Future<bool> save(RemoteFileDownload file) async {
    _requireActive();
    return _saveFile(file);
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
    final uri = externalWebLink(target);
    if (uri == null ||
        destination == null ||
        !await openWebLink(uri, destination)) {
      throw StateError('Could not open link');
    }
  }

  Future<void> openSourceMessage(LibraryItem item) async {
    _requireActive();
    await _source.openSourceMessage(item);
  }

  /// Prepares a native preview matching `ChatOutputsSession.prepare`, bound to
  /// [item]'s exact profile and session.
  Future<OutputPreview> prepare(LibraryItem item, {ChatOutput? output}) async {
    _requireActive();
    final target = output ?? item.output;
    final path = target.path;
    if (target.kind == ChatOutputKind.image) {
      RemoteFileDownload? file;
      Uri? uri;
      if (path == null &&
          !target.url!.startsWith('data:image/') &&
          (target.isSvg || isSvgFilename(target.label))) {
        return const OutputPreview(kind: OutputPreviewKind.external);
      }
      if (path != null) {
        file = await download(item, path: path);
      } else if (target.url!.startsWith('data:image/')) {
        final data = decodeEmbeddedImage(target.url!);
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
        uri = externalWebLink(target.url!);
        if (uri == null) throw StateError('Invalid image link');
      }
      _requireActive();
      if (file != null && file.bytes.length > maxFilePreviewBytes) {
        throw const FormatException('Image attachment too large');
      }
      if (file != null && (target.isSvg || isSvgFilename(file.filename))) {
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
    if (_hasHtmlExtension(path) || _hasHtmlExtension(target.label)) {
      return const OutputPreview(kind: OutputPreviewKind.html);
    }
    if (isPdfResource(path: path, label: target.label)) {
      return const OutputPreview(kind: OutputPreviewKind.pdf);
    }
    final text = await _readText(item, path);
    _requireActive();
    if (_isHtmlPreview(target, text)) {
      return const OutputPreview(kind: OutputPreviewKind.html);
    }
    if (isPdfResource(
      path: text.path,
      label: target.label,
      mimeType: text.mimeType,
    )) {
      return const OutputPreview(kind: OutputPreviewKind.pdf);
    }
    return OutputPreview(
      kind: OutputPreviewKind.text,
      text: text,
      canOpen: true,
      canPlay: _player.supportsType(target.label, mimeType: text.mimeType),
      isMarkdown: _isMarkdownPreview(target, text),
    );
  }

  /// Loads bounded raster thumbnail bytes for a library image tile.
  /// Returns `null` for SVG, external HTTP(S) URLs, oversized files, or failures.
  Future<Uint8List?> loadThumbnailBytes(LibraryItem item) {
    if (!_active || item.output.kind != ChatOutputKind.image) {
      return Future<Uint8List?>.value(null);
    }
    if (item.output.isSvg || isSvgFilename(item.output.label)) {
      return Future<Uint8List?>.value(null);
    }
    final key = item.identityKey;
    final cached = _thumbnailCache[key];
    if (cached != null) return Future<Uint8List?>.value(cached);
    final pending = _inFlightThumbnails[key];
    if (pending != null) return pending;

    final future = _fetchThumbnailBytes(item, key);
    _inFlightThumbnails[key] = future;
    return future;
  }

  Future<Uint8List?> _fetchThumbnailBytes(
    LibraryItem item,
    (String, String, String) key,
  ) async {
    try {
      Uint8List? bytes;
      final path = item.output.path;
      if (path != null) {
        final file = await download(item, path: path);
        if (!_active || file.bytes.length > maxFilePreviewBytes) return null;
        if (isSvgFilename(file.filename)) return null;
        bytes = file.bytes;
      } else if (item.output.url case final url?
          when url.startsWith('data:image/')) {
        final decoded = decodeEmbeddedImage(url);
        if (decoded.mimeType == 'image/svg+xml') return null;
        bytes = decoded.bytes;
      }
      if (!_active || bytes == null) return null;
      if (_thumbnailCache.length >= _maxThumbnailEntries) {
        _thumbnailCache.remove(_thumbnailCache.keys.first);
      }
      _thumbnailCache[key] = bytes;
      return bytes;
    } catch (_) {
      return null;
    } finally {
      _inFlightThumbnails.remove(key);
    }
  }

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
    _generation++;
    for (final owned in _remoteFiles.values) {
      owned.dispose();
    }
    _remoteFiles.clear();
    _thumbnailCache.clear();
    _inFlightThumbnails.clear();
    if (_notificationDepth == 0) super.dispose();
  }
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
  final label = output.label.toLowerCase();
  final path = preview.path.toLowerCase();
  return mimeType == 'text/html' ||
      label.endsWith('.html') ||
      label.endsWith('.htm') ||
      path.endsWith('.html') ||
      path.endsWith('.htm');
}

bool _hasHtmlExtension(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.html') || lower.endsWith('.htm');
}
