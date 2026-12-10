import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'user_message_content.dart';

/// An immutable saved transcript window ready for a reading surface.
@immutable
final class SavedHistoryWindow {
  SavedHistoryWindow({
    required this.sessionId,
    required Iterable<Map<String, dynamic>> rows,
    this.offset = 0,
  }) : rows = List.unmodifiable(rows.map(freezeRow));

  final String sessionId;
  final List<Map<String, dynamic>> rows;
  final int offset;

  static Map<String, dynamic> freezeRow(Map<String, dynamic> row) =>
      row is _SavedHistoryRow ? row : _SavedHistoryRow(row);
}

final class _SavedHistoryRow extends UnmodifiableMapView<String, dynamic> {
  _SavedHistoryRow(Map<String, dynamic> row)
    : super({for (final entry in row.entries) entry.key: _freeze(entry.value)});

  static Object? _freeze(Object? value) => switch (value) {
    Map value => Map<Object?, Object?>.unmodifiable({
      for (final entry in value.entries) entry.key: _freeze(entry.value),
    }),
    List<UserMessageAttachment> value =>
      List<UserMessageAttachment>.unmodifiable(value.map(_copyAttachment)),
    List value => List<Object?>.unmodifiable(value.map(_freeze)),
    UserMessageAttachment value => _copyAttachment(value),
    null || String() || num() || bool() => value,
    _ => throw const FormatException('Unsupported transcript value.'),
  };

  static UserMessageAttachment _copyAttachment(UserMessageAttachment value) =>
      UserMessageAttachment(
        name: value.name,
        target: value.target,
        isImage: value.isImage,
      );
}

/// One issued search result. Selection accepts the issued instance, not its ID.
@immutable
final class ChatReadingMatch {
  const ChatReadingMatch({
    required this.text,
    required this.role,
    required this.canSelect,
  });

  final String text;
  final String role;
  final bool canSelect;
}

@immutable
final class ChatReadingObservation {
  ChatReadingObservation({
    required Iterable<ChatReadingMatch> matches,
    required this.query,
    required this.hasLoadedMessages,
    required this.loading,
    required this.hasMore,
    required this.error,
    required this.retired,
  }) : matches = List.unmodifiable(matches);

  final List<ChatReadingMatch> matches;
  final String query;
  final bool hasLoadedMessages;
  final bool loading;
  final bool hasMore;
  final String? error;
  final bool retired;
}

/// Passive focus facts for the existing transcript viewport.
enum ChatReadingOrigin { find, item, export, timeline }

@immutable
final class ChatReadingFocus {
  const ChatReadingFocus({
    required this.offset,
    required this.rowId,
    required this.origin,
  });
  final int offset;
  final int rowId;
  final ChatReadingOrigin origin;
}
