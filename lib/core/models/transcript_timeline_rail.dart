import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;

import 'transcript_message.dart';
import 'transcript_timeline.dart';

/// Which visible turns become navigable ticks on [TranscriptTimelineRail].
enum TimelineRailScope { conversation, discussion, childRun }

/// One chronological milestone on a transcript's edge timeline rail.
@immutable
final class TimelineRailEntry {
  const TimelineRailEntry({
    required this.id,
    this.rowId,
    this.presentationId,
    required this.preview,
    this.timestamp,
    this.sender,
    this.archived = false,
  });

  final Object id;
  final int? rowId;
  final Object? presentationId;
  final String preview;
  final DateTime? timestamp;
  final String? sender;
  final bool archived;

  /// Anchor identity used by `ProfileTranscript` to jump locally.
  Object? get localAnchorId =>
      presentationId == null ? null : (rowId ?? presentationId);

  bool matchesAnchor(Object anchor) =>
      anchor == id ||
      (rowId != null && anchor == rowId) ||
      (presentationId != null && anchor == presentationId);

  TimelineRailEntry copyWith({
    Object? id,
    int? rowId,
    Object? presentationId,
    String? preview,
    DateTime? timestamp,
    String? sender,
    bool? archived,
  }) => TimelineRailEntry(
    id: id ?? this.id,
    rowId: rowId ?? this.rowId,
    presentationId: presentationId ?? this.presentationId,
    preview: preview ?? this.preview,
    timestamp: timestamp ?? this.timestamp,
    sender: sender ?? this.sender,
    archived: archived ?? this.archived,
  );
}

/// Validated response from stock `GET /api/sessions/{id}/timeline`.
@immutable
final class TimelineIndexPage {
  TimelineIndexPage({
    required this.sessionId,
    required Iterable<TimelineRailEntry> entries,
    required this.hasMore,
    required this.nextCursor,
    required this.total,
  }) : entries = List<TimelineRailEntry>.unmodifiable(entries);

  final String sessionId;
  final List<TimelineRailEntry> entries;
  final bool hasMore;
  final int? nextCursor;
  final int total;
}

/// Validated response from stock `GET /api/sessions/{id}/messages/around`.
@immutable
final class TimelineAroundPage {
  TimelineAroundPage({
    required this.sessionId,
    required Iterable<Map<String, dynamic>> rows,
    required this.rowId,
    required this.offset,
    required this.total,
    required this.hasOlder,
    required this.hasNewer,
  }) : rows = List<Map<String, dynamic>>.unmodifiable(rows);

  final String sessionId;
  final List<Map<String, dynamic>> rows;
  final int rowId;
  final int offset;
  final int total;
  final bool hasOlder;
  final bool hasNewer;
}

final _syntheticPromptPattern = RegExp(
  r'^\s*(?:\[IMPORTANT: Background process |\[ASYNC (?:DELEGATION )?(?:BATCH )?COMPLETE\b|'
  r'A background fan-out of \d+ subagent\(s\) you dispatched earlier has finished\.|'
  r'A background subagent you dispatched earlier has finished\.)',
  caseSensitive: false,
);

final _whitespaceRun = RegExp(r'\s+');

/// Collapses whitespace and truncates like Hermes `timeline_preview`.
String formatTimelinePreview(String raw, {int maxChars = 120}) {
  final collapsed = raw.replaceAll(_whitespaceRun, ' ').trim();
  if (collapsed.isEmpty) return '';
  if (collapsed.length <= maxChars) return collapsed;
  return '${collapsed.substring(0, maxChars - 1).trimRight()}…';
}

/// Pure derivation of navigable rail entries from a loaded [TranscriptTimeline].
List<TimelineRailEntry> deriveLoadedTimelineEntries(
  TranscriptTimeline timeline, {
  TimelineRailScope scope = TimelineRailScope.conversation,
}) {
  final result = <TimelineRailEntry>[];
  switch (scope) {
    case TimelineRailScope.conversation:
      for (final section in timeline.sections) {
        if (section.isActivity) continue;
        final entry = section.messages.last;
        if (entry.suppressed || entry.timelineRole != 'user') continue;
        final kind = entry.timelineKind;
        if (kind != TranscriptMessageKind.dialogue &&
            kind != TranscriptMessageKind.steering &&
            kind != TranscriptMessageKind.voice) {
          continue;
        }
        final text = entry.timelinePreviewText.trim();
        if (text.isEmpty || _syntheticPromptPattern.hasMatch(text)) continue;
        final preview = formatTimelinePreview(text);
        if (preview.isEmpty) continue;
        final rowId = entry.savedMessageId ?? (entry.id is int ? entry.id as int : null);
        result.add(
          TimelineRailEntry(
            id: rowId ?? entry.id ?? entry.presentationId,
            rowId: rowId,
            presentationId: entry.presentationId,
            preview: preview,
            timestamp: entry.timestamp,
          ),
        );
      }
      return List<TimelineRailEntry>.unmodifiable(result);

    case TimelineRailScope.discussion:
      for (final section in timeline.sections) {
        if (section.isActivity) continue;
        final entry = section.messages.last;
        if (entry.suppressed) continue;
        final kind = entry.timelineKind;
        if (kind == TranscriptMessageKind.discussionPass ||
            kind == TranscriptMessageKind.hidden ||
            kind == TranscriptMessageKind.notice ||
            kind == TranscriptMessageKind.review ||
            kind == TranscriptMessageKind.system) {
          continue;
        }
        final text = entry.timelinePreviewText.trim();
        if (text.isEmpty || _syntheticPromptPattern.hasMatch(text)) continue;
        final preview = formatTimelinePreview(text);
        if (preview.isEmpty) continue;
        final sender = entry.role == 'user'
            ? 'You'
            : entry.timelineSender?.trim();
        final rowId = entry.savedMessageId ?? (entry.id is int ? entry.id as int : null);
        result.add(
          TimelineRailEntry(
            id: rowId ?? entry.id ?? entry.presentationId,
            rowId: rowId,
            presentationId: entry.presentationId,
            preview: preview,
            timestamp: entry.timestamp,
            sender: sender != null && sender.isNotEmpty ? sender : null,
          ),
        );
      }
      return List<TimelineRailEntry>.unmodifiable(result);

    case TimelineRailScope.childRun:
      for (final section in timeline.sections) {
        if (section.messages.isEmpty) continue;
        final anchor = section.messages.last;
        final rowId = anchor.savedMessageId ?? (anchor.id is int ? anchor.id as int : null);
        if (section.isActivity) {
          final summary = _childActivityPreview(section);
          if (summary.isEmpty) continue;
          result.add(
            TimelineRailEntry(
              id: rowId ?? anchor.id ?? anchor.presentationId,
              rowId: rowId,
              presentationId: anchor.presentationId,
              preview: summary,
              timestamp: anchor.timestamp,
              sender: 'Activity',
            ),
          );
          continue;
        }
        if (anchor.suppressed) continue;
        final text = anchor.timelinePreviewText.trim();
        if (text.isEmpty) continue;
        final preview = formatTimelinePreview(text);
        if (preview.isEmpty) continue;
        result.add(
          TimelineRailEntry(
            id: rowId ?? anchor.id ?? anchor.presentationId,
            rowId: rowId,
            presentationId: anchor.presentationId,
            preview: preview,
            timestamp: anchor.timestamp,
            sender: anchor.role == 'user' ? 'Task' : 'Reply',
          ),
        );
      }
      return List<TimelineRailEntry>.unmodifiable(result);
  }
}

String _childActivityPreview(TranscriptTimelineSection section) {
  final toolNames = <String>[];
  for (final group in section.groups) {
    for (final entry in group.messages) {
      final name = entry.toolName?.trim() ?? '';
      if (name.isNotEmpty && !toolNames.contains(name)) {
        toolNames.add(name);
      }
    }
  }
  if (toolNames.isNotEmpty) {
    final head = toolNames.take(2).join(', ');
    final extra = toolNames.length > 2 ? ' +${toolNames.length - 2}' : '';
    return formatTimelinePreview('$head$extra');
  }
  final count = section.messages.length;
  return count == 1 ? '1 step' : '$count steps';
}

/// Merges a server-backed prompt index with currently loaded transcript entries.
///
/// Loaded entries enrich matching indexed entries with their local
/// `presentationId` (clearing `archived`); newer/local prompts not yet present
/// in the index append in chronological order.
List<TimelineRailEntry> mergeTimelineRailEntries({
  required List<TimelineRailEntry> indexed,
  required List<TimelineRailEntry> loaded,
}) {
  if (indexed.isEmpty) return List<TimelineRailEntry>.unmodifiable(loaded);
  if (loaded.isEmpty) return List<TimelineRailEntry>.unmodifiable(indexed);

  final loadedByRowId = <int, TimelineRailEntry>{
    for (final entry in loaded)
      if (entry.rowId != null) entry.rowId!: entry,
  };
  final seenRowIds = <int>{};
  final merged = <TimelineRailEntry>[];

  for (final entry in indexed) {
    final rowId = entry.rowId;
    if (rowId != null) {
      seenRowIds.add(rowId);
      final live = loadedByRowId[rowId];
      if (live != null) {
        merged.add(
          live.copyWith(
            preview: live.preview.isNotEmpty ? live.preview : entry.preview,
            timestamp: live.timestamp ?? entry.timestamp,
            archived: false,
          ),
        );
        continue;
      }
    }
    merged.add(entry.copyWith(archived: true));
  }

  for (final entry in loaded) {
    final rowId = entry.rowId;
    if (rowId == null || !seenRowIds.contains(rowId)) {
      merged.add(entry.copyWith(archived: false));
    }
  }

  return List<TimelineRailEntry>.unmodifiable(merged);
}

/// Desktop-matched Gaussian fish-eye bar width curve (`timeline-data.ts`).
double timelineRailBarWidth(
  int index,
  double? pointerIndex, {
  required bool scrubbing,
  double restingWidth = 10.0,
  double minScrubWidth = 8.0,
  double maxScrubWidth = 22.0,
}) {
  if (!scrubbing || pointerIndex == null) return restingWidth;
  final distance = (index - pointerIndex).abs();
  if (distance > 3.2) return minScrubWidth;
  final focus = math.exp(-(distance * distance) / 1.35);
  return minScrubWidth + (maxScrubWidth - minScrubWidth) * focus;
}
