import 'package:flutter/foundation.dart';

import '../models/conversation_export.dart';
import 'chat_reading_source.dart';
import 'platform_share.dart';
import 'remote_file_saver.dart';
import 'remote_files_client.dart';

/// Explicit export delivery action initiated by the user.
enum ConversationExportAction { share, save }

/// Terminal user-facing outcome of an admitted export action.
enum ConversationExportOutcome { saved, cancelled, shared }

/// Captured reading source and metadata for one conversation export snapshot.
@immutable
final class ConversationExportCapture {
  const ConversationExportCapture({
    required this.source,
    required this.metadata,
  });

  final ChatReadingSource source;
  final ConversationExportMetadata metadata;
}

/// Immutable passive state observed by the conversation export sheet.
@immutable
final class ConversationExportObservation {
  const ConversationExportObservation({
    required this.chatTitle,
    required this.options,
    required this.loading,
    required this.loadedPages,
    required this.ready,
    required this.messageCount,
    required this.toolSummaryCount,
    required this.redactedCount,
    required this.byteLength,
    required this.filename,
    required this.truncated,
    required this.exceedsByteLimit,
    required this.isEmpty,
    required this.activeAction,
    required this.loadError,
    required this.actionError,
    required this.retired,
    required this.refreshable,
  });

  final String chatTitle;
  final ConversationExportOptions options;
  final bool loading;
  final int loadedPages;
  final bool ready;
  final int messageCount;
  final int toolSummaryCount;
  final int redactedCount;
  final int byteLength;
  final String? filename;
  final bool truncated;
  final bool exceedsByteLimit;
  final bool isEmpty;
  final ConversationExportAction? activeAction;
  final String? loadError;
  final String? actionError;
  final bool retired;
  final bool refreshable;

  bool get busy => activeAction != null;
  bool get canExport =>
      ready && !loading && !busy && !retired && !isEmpty && !exceedsByteLimit;
  bool get canChangeOptions => !loading && !busy && !retired;
  bool get canRetry => loadError != null && !loading && !busy && !retired;
  bool get canRefresh => retired && refreshable && !loading && !busy;
}

typedef ConversationExportShareFn =
    Future<void> Function(
      RemoteFileDownload download, {
      String? subject,
      String? mimeType,
    });

typedef ConversationExportSaveFn =
    Future<bool> Function(RemoteFileDownload download);

/// Sole owner of loading full saved history, building redacted exports, and
/// admitting single-flight native share/save operations for one export sheet.
final class ConversationExportSession extends ChangeNotifier {
  ConversationExportSession({
    required this._source,
    required this._metadata,
    ConversationExportCapture? Function()? recapture,
    bool Function()? canRecapture,
    ConversationExportShareFn? shareFile,
    ConversationExportSaveFn? saveFile,
    int maxPages = defaultMaxPages,
    int maxBytes = defaultMaxBytes,
    DateTime Function()? now,
  }) : assert(maxPages > 0, 'maxPages must be positive'),
       assert(maxBytes > 0, 'maxBytes must be positive'),
       _recapture = recapture,
       _canRecapture =
           canRecapture ?? (recapture != null ? () => true : () => false),
       _shareFile = shareFile ?? shareRemoteFile,
       _saveFile = saveFile ?? saveRemoteFile,
       _maxPages = maxPages,
       _maxBytes = maxBytes,
       _now = now ?? DateTime.now {
    _source.addListener(_sourceChanged);
  }

  static const defaultMaxPages = 40;
  static const defaultMaxBytes = 16 * 1024 * 1024;

  ChatReadingSource _source;
  ConversationExportMetadata _metadata;
  final ConversationExportCapture? Function()? _recapture;
  final bool Function() _canRecapture;
  final ConversationExportShareFn _shareFile;
  final ConversationExportSaveFn _saveFile;
  final int _maxPages;
  final int _maxBytes;
  final DateTime Function() _now;

  ConversationExportOptions _options = const ConversationExportOptions();
  List<Map<String, dynamic>> _rows = const [];
  ConversationExportDocument? _document;
  DateTime? _exportedAt;
  int _loadedPages = 0;
  bool _loading = false;
  bool _ready = false;
  bool _truncated = false;
  bool _exceedsByteLimit = false;
  ConversationExportAction? _activeAction;
  String? _loadError;
  String? _actionError;
  bool _retired = false;
  bool _lastKnownRefreshable = false;
  bool _disposed = false;
  int _generation = 0;
  int _notificationDepth = 0;

  bool get _current => !_disposed && !_retired && _source.current;
  bool get _refreshable => !_disposed && _recapture != null && _canRecapture();
  bool _owns(int generation) => !_disposed && generation == _generation;

  ConversationExportObservation get observation {
    final doc = _document;
    final retired = !_current;
    return ConversationExportObservation(
      chatTitle: _metadata.chatTitle.trim().isEmpty
          ? 'Untitled chat'
          : _metadata.chatTitle.trim(),
      options: _options,
      loading: _loading,
      loadedPages: _loadedPages,
      ready: _ready && doc != null,
      messageCount: doc?.messageCount ?? 0,
      toolSummaryCount: doc?.toolSummaryCount ?? 0,
      redactedCount: doc?.redactedCount ?? 0,
      byteLength: doc?.byteLength ?? 0,
      filename: doc?.filename,
      truncated: _truncated,
      exceedsByteLimit: _exceedsByteLimit,
      isEmpty: _ready && (doc == null || doc.isEmpty),
      activeAction: _activeAction,
      loadError: _loadError,
      actionError: _actionError,
      retired: retired,
      refreshable: retired && _refreshable,
    );
  }

  Future<void> start() => _loadAll();

  Future<void> retry() => _loadAll();

  /// Recaptures the current chat snapshot when available and reloads history
  /// while preserving the user's chosen format and tool-summary options.
  Future<void> refresh() async {
    if (_disposed || _loading || _activeAction != null) return;
    if (_recapture != null) {
      final capture = _recapture();
      if (capture == null) {
        _markRetired();
        _lastKnownRefreshable = false;
        _emit();
        return;
      }
      _source.removeListener(_sourceChanged);
      _source = capture.source;
      _metadata = capture.metadata;
      _source.addListener(_sourceChanged);
      _retired = false;
      _ready = false;
      _rows = const [];
      _document = null;
      _exportedAt = null;
      _truncated = false;
      _exceedsByteLimit = false;
      _loadError = null;
      _actionError = null;
      _lastKnownRefreshable = false;
    } else if (!_current) {
      _markRetired();
      _emit();
      return;
    }
    await _loadAll();
  }

  void setFormat(ConversationExportFormat format) {
    if (_disposed || _loading || _activeAction != null || !_current) {
      return;
    }
    if (_options.format == format) return;
    _options = _options.copyWith(format: format);
    _actionError = null;
    if (_ready) {
      _rebuildDocument();
    }
    _emit();
  }

  void setIncludeToolSummaries(bool include) {
    if (_disposed || _loading || _activeAction != null || !_current) {
      return;
    }
    if (_options.includeToolSummaries == include) return;
    _options = _options.copyWith(includeToolSummaries: include);
    _actionError = null;
    if (_ready) {
      _rebuildDocument();
    }
    _emit();
  }

  Future<ConversationExportOutcome?> share() =>
      _deliver(ConversationExportAction.share);

  Future<ConversationExportOutcome?> save() =>
      _deliver(ConversationExportAction.save);

  void _markRetired({bool cancelLoad = false}) {
    _retired = true;
    _loadError = null;
    _actionError = null;
    if (cancelLoad && _loading && _activeAction == null) {
      ++_generation;
      _loading = false;
    }
    _lastKnownRefreshable = _refreshable;
  }

  void _sourceChanged() {
    if (_disposed) return;
    if (!_retired && !_source.current) {
      _markRetired(cancelLoad: true);
      _emit();
      return;
    }
    if (_retired) {
      final refreshable = _refreshable;
      if (refreshable != _lastKnownRefreshable) {
        _lastKnownRefreshable = refreshable;
        _emit();
      }
    }
  }

  Future<void> _loadAll() async {
    if (_disposed || _loading || _activeAction != null) return;
    if (!_current) {
      _markRetired();
      _emit();
      return;
    }
    final generation = ++_generation;
    _loading = true;
    _loadedPages = 0;
    _loadError = null;
    _actionError = null;
    _emit();

    final history = <Map<String, dynamic>>[];
    final seenIds = <Object>{};
    ChatReadingContinuation? cursor;
    var pagesLoaded = 0;

    try {
      while (pagesLoaded < _maxPages) {
        if (!_owns(generation)) return;
        if (!_current) {
          _markRetired();
          return;
        }
        final page = await _source.load(cursor);
        if (!_owns(generation)) return;
        if (!_current) {
          _markRetired();
          return;
        }
        pagesLoaded++;
        _loadedPages = pagesLoaded;
        final fresh = <Map<String, dynamic>>[];
        for (final row in page.rows) {
          final id = row['id'];
          if (id == null || seenIds.add(id)) {
            fresh.add(row);
          }
        }
        history.insertAll(0, fresh);
        cursor = page.next;
        if (cursor == null) break;
      }

      if (!_owns(generation)) return;
      _rows = List<Map<String, dynamic>>.unmodifiable(history);
      _truncated = cursor != null;
      _exportedAt = _metadata.exportedAt ?? _now();
      _ready = true;
      _rebuildDocument();
    } catch (_) {
      if (_owns(generation)) {
        if (!_current) {
          _markRetired();
        } else {
          _loadError =
              "Couldn't load conversation history. Check the Hermes connection, then try again.";
        }
      }
    } finally {
      if (_owns(generation)) {
        _loading = false;
        _emit();
      }
    }
  }

  void _rebuildDocument() {
    final document = buildConversationExport(
      rows: _rows,
      metadata: ConversationExportMetadata(
        chatTitle: _metadata.chatTitle,
        profileName: _metadata.profileName,
        projectLabel: _metadata.projectLabel,
        exportedAt: _exportedAt ?? _metadata.exportedAt ?? _now(),
      ),
      options: _options,
      truncated: _truncated,
    );
    _document = document;
    _exceedsByteLimit = document.byteLength > _maxBytes;
  }

  Future<ConversationExportOutcome?> _deliver(
    ConversationExportAction action,
  ) async {
    if (_disposed || _loading || _activeAction != null || !_ready) {
      return null;
    }
    if (!_current) {
      _markRetired();
      _emit();
      return null;
    }
    final document = _document;
    if (document == null || document.isEmpty) {
      return null;
    }
    if (document.byteLength > _maxBytes) {
      _exceedsByteLimit = true;
      _actionError =
          'This export is too large to share or save (${_formatByteLimit(_maxBytes)} limit).';
      _emit();
      return null;
    }

    final generation = ++_generation;
    _activeAction = action;
    _actionError = null;
    _emit();
    if (!_owns(generation)) return null;
    if (!_current) {
      _activeAction = null;
      _markRetired();
      _emit();
      return null;
    }

    final download = RemoteFileDownload(
      filename: document.filename,
      bytes: document.bytes,
    );

    try {
      switch (action) {
        case ConversationExportAction.share:
          final subject = _metadata.chatTitle.trim().isEmpty
              ? document.filename
              : redactSensitiveExportText(_metadata.chatTitle.trim()).text;
          await _shareFile(
            download,
            subject: subject,
            mimeType: document.mimeType,
          );
          if (!_owns(generation)) return null;
          if (!_current) {
            _markRetired();
            return null;
          }
          return ConversationExportOutcome.shared;
        case ConversationExportAction.save:
          final saved = await _saveFile(download);
          if (!_owns(generation)) return null;
          if (!_current) {
            _markRetired();
            return null;
          }
          return saved
              ? ConversationExportOutcome.saved
              : ConversationExportOutcome.cancelled;
      }
    } on PlatformShareBusy catch (error) {
      if (_owns(generation)) {
        _actionError = error.message;
      }
      return null;
    } catch (_) {
      if (_owns(generation)) {
        if (!_current) {
          _markRetired();
        } else {
          _actionError = action == ConversationExportAction.share
              ? "Couldn't share this conversation. Try again."
              : "Couldn't save this conversation. Try again.";
        }
      }
      return null;
    } finally {
      if (_owns(generation)) {
        _activeAction = null;
        _emit();
      }
    }
  }

  void _emit() {
    if (_disposed) return;
    ++_notificationDepth;
    try {
      notifyListeners();
    } finally {
      --_notificationDepth;
      if (_disposed && _notificationDepth == 0) {
        super.dispose();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    _source.removeListener(_sourceChanged);
    _rows = const [];
    _document = null;
    if (_notificationDepth == 0) {
      super.dispose();
    }
  }
}

String _formatByteLimit(int bytes) {
  if (bytes >= 1024 * 1024) {
    final mib = bytes / (1024 * 1024);
    final label = mib == mib.truncateToDouble()
        ? mib.toStringAsFixed(0)
        : mib.toStringAsFixed(1);
    return '$label MiB';
  }
  if (bytes >= 1024) {
    final kib = bytes / 1024;
    final label = kib == kib.truncateToDouble()
        ? kib.toStringAsFixed(0)
        : kib.toStringAsFixed(1);
    return '$label KiB';
  }
  return '$bytes B';
}
