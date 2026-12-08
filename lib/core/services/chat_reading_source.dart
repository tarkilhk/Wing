import 'package:flutter/foundation.dart';

import '../models/chat_reading.dart';
import 'completion_diagnostics.dart';
import 'profile_gateway.dart';

/// Captures a saved history visit and issues its pagination and reveal handles.
final class ChatReadingSource implements Listenable {
  ChatReadingSource({
    required this._read,
    this._isCurrent,
    this._changes,
    this._reveal,
  });

  final Future<ProfileHistoryPage> Function(int, String?) _read;
  final bool Function()? _isCurrent;
  final Listenable? _changes;
  final bool Function(SavedHistoryWindow, int)? _reveal;

  bool get current => _isCurrent?.call() ?? true;

  Future<ChatReadingPage> load([ChatReadingContinuation? after]) async {
    if (!current) throw StateError('The captured chat changed');
    if (after != null && !identical(after._source, this)) {
      throw ArgumentError('Continuation belongs to a different reading source');
    }
    final cursor = after?._cursor;
    final offset = after?._offset ?? 0;
    final requestedOffset = cursor == null ? offset : 0;
    final started = CompletionDiagnostics.start();
    var outcome = 'failed';
    try {
      final page = await _read(requestedOffset, cursor);
      if (!current) {
        outcome = 'retired';
        throw StateError('The captured chat changed');
      }
      if (page.offset != requestedOffset ||
          (after != null && after._sessionId != page.sessionId) ||
          (cursor != null && cursor == page.nextCursor)) {
        throw const FormatException('Saved history page did not advance');
      }
      final window = SavedHistoryWindow(
        sessionId: page.sessionId,
        rows: page.rows,
        offset: offset,
      );
      final canContinue =
          !page.isComplete &&
          (page.nextCursor != null ||
              cursor == null &&
                  page.rows.isNotEmpty &&
                  page.rows.length == page.limit);
      final next = canContinue
          ? ChatReadingContinuation._(
              this,
              page.sessionId,
              offset + page.rows.length,
              page.nextCursor,
            )
          : null;
      outcome = 'returned';
      return ChatReadingPage._(this, window, next);
    } finally {
      if (CompletionDiagnostics.enabled) {
        final paging = cursor == null ? 'offset' : 'cursor';
        CompletionDiagnostics.finish(
          'history.source.$paging.$outcome',
          started,
        );
      }
    }
  }

  bool canShow(ChatReadingPosition position) =>
      current && _reveal != null && identical(position._source, this);

  bool show(ChatReadingPosition position) =>
      canShow(position) && _reveal!(position._window, position._rowId);

  @override
  void addListener(VoidCallback listener) => _changes?.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _changes?.removeListener(listener);
}

final class ChatReadingContinuation {
  const ChatReadingContinuation._(
    this._source,
    this._sessionId,
    this._offset,
    this._cursor,
  );

  final ChatReadingSource _source;
  final String _sessionId;
  final int _offset;
  final String? _cursor;
}

final class ChatReadingPage {
  ChatReadingPage._(this._source, this._window, this.next);

  final ChatReadingSource _source;
  final SavedHistoryWindow _window;
  final ChatReadingContinuation? next;
  late final _rowIds = rows.map((row) => row['id']).whereType<int>().toSet();

  List<Map<String, dynamic>> get rows => _window.rows;

  ChatReadingPosition? positionFor(int rowId) {
    if (_source._reveal == null || !_rowIds.contains(rowId)) {
      return null;
    }
    return ChatReadingPosition._(_source, _window, rowId);
  }
}

final class ChatReadingPosition {
  const ChatReadingPosition._(this._source, this._window, this._rowId);

  final ChatReadingSource _source;
  final SavedHistoryWindow _window;
  final int _rowId;
}
