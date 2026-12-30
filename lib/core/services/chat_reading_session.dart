import 'package:flutter/foundation.dart';

import '../models/answer_versions.dart';
import '../models/chat_list_view.dart' show sanitizeRemoteReportPreview;
import '../models/chat_reading.dart';
import '../models/transcript_message.dart';
import '../models/transcript_notice.dart';
import 'chat_reading_source.dart';

/// The sole writer of a Find route's loaded pages, search and retry state.
/// Disposing it revokes publication and selection; it does not close its source.
final class ChatReadingSession extends ChangeNotifier {
  ChatReadingSession(this._source) {
    _source.addListener(_sourceChanged);
  }

  final ChatReadingSource _source;
  final _history = <_ReadingRow>[];
  String _query = '';
  ChatReadingContinuation? _next;
  ChatReadingContinuation? _retryAfter;
  bool _hasPage = false;
  bool _loading = false;
  String? _error;
  bool _disposed = false;
  bool _retired = false;
  int _generation = 0;
  int _notificationDepth = 0;

  ChatReadingObservation get observation {
    return ChatReadingObservation(
      matches: _matches.map((entry) => entry.match),
      query: _query.trim(),
      hasLoadedMessages: _history.isNotEmpty,
      loading: _loading,
      hasMore: !_hasPage || _next != null,
      error: _error,
      retired: !_current,
    );
  }

  Iterable<_ReadingRow> get _matches {
    final query = _query.trim().toLowerCase();
    return query.isEmpty
        ? const []
        : _history.reversed.where(
            (entry) => entry.match.text.toLowerCase().contains(query),
          );
  }

  void search(String query) {
    if (_disposed) {
      return;
    }
    _query = query;
    _emit();
  }

  Future<void> start() => _load(null);

  Future<void> loadOlder() async {
    final after = _next;
    if (after != null && _error == null) {
      await _load(after);
    }
  }

  Future<void> retry() => _load(_retryAfter);

  bool select(ChatReadingMatch match) {
    if (!_current || !match.canSelect) {
      return false;
    }
    final entry = _matches
        .where((entry) => identical(entry.match, match))
        .firstOrNull;
    final position = entry?.position;
    return position != null && _source.show(position);
  }

  bool _owns(int generation) => !_disposed && generation == _generation;
  bool get _current => !_disposed && !_retired && _source.current;

  void _sourceChanged() {
    if (_disposed || _retired || _source.current) {
      return;
    }
    _retired = true;
    _emit();
  }

  Future<void> _load(ChatReadingContinuation? after) async {
    if (_disposed || _loading) {
      return;
    }
    if (!_current) {
      _error = 'This chat changed. Close Find and open it again.';
      _emit();
      return;
    }
    final generation = ++_generation;
    _loading = true;
    _error = null;
    _retryAfter = null;
    _emit();
    try {
      if (!_owns(generation) || !_current) {
        return;
      }
      final page = await _source.load(after);
      if (!_owns(generation)) {
        return;
      }
      if (!_current) {
        _error = 'This chat changed. Close Find and open it again.';
        return;
      }
      if (after == null) {
        _history.clear();
      }
      final ids = _history.map((entry) => entry.id).toSet();
      _history.insertAll(0, [
        for (final row in page.rows)
          if (ids.add(row['id'])) _ReadingRow(page, row),
      ]);
      _next = page.next;
      _hasPage = true;
    } catch (_) {
      if (_owns(generation)) {
        _retryAfter = after;
        _error = !_current
            ? 'This chat changed. Close Find and open it again.'
            : _history.isEmpty
            ? "Couldn't search this chat. Check the Hermes connection, then try again."
            : "Couldn't load older messages. Your current results are still here. Check the Hermes connection, then try again.";
      }
    } finally {
      if (_owns(generation)) {
        _loading = false;
        _emit();
      }
    }
  }

  void _emit() {
    if (_disposed) {
      return;
    }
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
    if (_disposed) {
      return;
    }
    _disposed = true;
    ++_generation;
    _source.removeListener(_sourceChanged);
    _history.clear();
    if (_notificationDepth == 0) {
      super.dispose();
    }
  }
}

final class _ReadingRow {
  _ReadingRow(ChatReadingPage page, Map<String, dynamic> row)
    : this._(row, row['id'] is int ? page.positionFor(row['id'] as int) : null);

  _ReadingRow._(Map<String, dynamic> row, this.position)
    : id = row['id'],
      match = _buildMatch(row, position != null);

  final ChatReadingPosition? position;
  final Object? id;
  final ChatReadingMatch match;
}

ChatReadingMatch _buildMatch(Map<String, dynamic> row, bool canSelect) {
  final userMessage = row['role'] == 'user' && !isHiddenAnswerMessage(row)
      ? TranscriptMessage.fromRow(row)
      : null;
  final isRemoteReport =
      userMessage?.kind == TranscriptMessageKind.remoteReport;
  return ChatReadingMatch(
    text: _searchText(row, userMessage: userMessage),
    role: isRemoteReport && userMessage!.sender != null
        ? userMessage.sender!
        : transcriptUserDelivery(row)?.kind == 'agent_message'
        ? transcriptUserDelivery(row)!.sender!
        : transcriptNoticeKind(row) != null
        ? 'system'
        : answerMessageDisplayRole(row) ?? 'message',
    canSelect: canSelect,
  );
}

String _searchText(
  Map<String, dynamic> row, {
  TranscriptMessage? userMessage,
}) {
  if (isHiddenAnswerMessage(row)) {
    return '';
  }
  final notice = transcriptNoticeText(row);
  if (notice != null) {
    return [notice, ?transcriptNoticeResult(row)].join('\n\n');
  }
  if (row['role'] == 'user') {
    final message = userMessage ?? TranscriptMessage.fromRow(row);
    if (message.kind == TranscriptMessageKind.remoteReport) {
      return message.copyText;
    }
    return sanitizeRemoteReportPreview(answerMessageDisplayText(row));
  }
  final content = row['content'] ?? row['text'] ?? row['message'];
  return content is String ? content : content?.toString() ?? '';
}
