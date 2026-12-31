import 'dart:math' as math;

import 'package:uuid/uuid.dart';

/// Unicode Object Replacement Character (`U+FFFC`) used as the 1-code-unit
/// inline placeholder for each [ComposerCitation] inside a composer text field.
///
/// Flutter's `WidgetSpan` maps 1-to-1 to `0xFFFC` in `InlineSpan.toPlainText()`,
/// so storing `kCitationPlaceholder` in the draft text keeps cursor offsets,
/// IME composing ranges, selection handles, and atomic Backspace deletion in
/// exact sync with the rendered inline citation chips.
const int kCitationPlaceholderCodeUnit = 0xFFFC;
const String kCitationPlaceholder = '\uFFFC';

/// A user-cited text excerpt staged inline inside a conversation composer.
///
/// Citations stay structured while drafting (rendered as inline chips at the
/// cursor position where the user pressed Cite) and serialize to standard
/// Markdown blockquotes in place when dispatched to stock Hermes.
final class ComposerCitation {
  ComposerCitation({
    String? id,
    required String text,
    String? note,
  }) : id = (id == null || id.isEmpty) ? const Uuid().v4() : id,
       text = normalizeText(text) ?? '',
       note = normalizeNote(note);

  static const int maxTextLength = 4000;
  static const int maxNoteLength = 2000;
  static const int maxCitationsPerDraft = 12;
  static const int chipPreviewLength = 64;

  final String id;
  final String text;
  final String? note;

  bool get isValid => text.isNotEmpty;
  bool get hasNote => note != null && note!.isNotEmpty;

  String get excerptPreview => _collapseAndTruncate(text, chipPreviewLength);
  String? get notePreview =>
      hasNote ? _collapseAndTruncate(note!, chipPreviewLength) : null;

  ComposerCitation withNote(String? nextNote) =>
      ComposerCitation(id: id, text: text, note: nextNote);

  static String? normalizeText(String raw) {
    final normalized = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(kCitationPlaceholder, '')
        .trim();
    if (normalized.isEmpty) return null;
    return _truncateUtf16Safe(normalized, maxTextLength);
  }

  static String? normalizeNote(String? raw) {
    if (raw == null) return null;
    final normalized = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(kCitationPlaceholder, '')
        .trim();
    if (normalized.isEmpty) return null;
    return _truncateUtf16Safe(normalized, maxNoteLength);
  }

  static ComposerCitation? create(String rawText, {String? id, String? note}) {
    final normalized = normalizeText(rawText);
    if (normalized == null) return null;
    return ComposerCitation(id: id, text: normalized, note: note);
  }

  static ComposerCitation? fromJson(Object? value) {
    if (value is! Map) return null;
    final rawText = value['text'];
    if (rawText is! String) return null;
    final normalized = normalizeText(rawText);
    if (normalized == null) return null;
    final rawId = value['id'];
    final rawNote = value['note'];
    return ComposerCitation(
      id: rawId is String && rawId.isNotEmpty ? rawId : null,
      text: normalized,
      note: rawNote is String ? rawNote : null,
    );
  }

  static List<ComposerCitation> decodeList(Object? value) {
    if (value is! List) return const [];
    final items = <ComposerCitation>[];
    for (final entry in value) {
      final citation = fromJson(entry);
      if (citation != null) {
        items.add(citation);
        if (items.length >= maxCitationsPerDraft) break;
      }
    }
    return List.unmodifiable(items);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    if (note != null) 'note': note,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ComposerCitation &&
          id == other.id &&
          text == other.text &&
          note == other.note;

  @override
  int get hashCode => Object.hash(id, text, note);
}

/// Inserts [citation] inline at [offset] in [text], adding boundary spaces when
/// adjacent text is non-whitespace so the chip breathes cleanly inside the
/// message and stays separated from mentions/commands.
({String text, List<ComposerCitation> citations, int cursorOffset})
insertInlineCitation({
  required String text,
  required List<ComposerCitation> citations,
  required ComposerCitation citation,
  int? offset,
}) {
  final synced = ensureInlineCitationPlaceholders(
    text: text,
    citations: citations,
  );
  final currentText = synced.text;
  final currentCitations = synced.citations;
  final pos = (offset ?? currentText.length).clamp(0, currentText.length);
  var citationIndex = 0;
  for (var i = 0; i < pos; i++) {
    if (currentText.codeUnitAt(i) == kCitationPlaceholderCodeUnit) {
      citationIndex++;
    }
  }
  if (citationIndex > currentCitations.length) {
    citationIndex = currentCitations.length;
  }
  final needsLeadingSpace =
      pos > 0 && !_isBoundaryWhitespace(currentText.codeUnitAt(pos - 1));
  final needsTrailingSpace =
      pos >= currentText.length ||
      !_isBoundaryWhitespace(currentText.codeUnitAt(pos));
  final token =
      '${needsLeadingSpace ? ' ' : ''}$kCitationPlaceholder${needsTrailingSpace ? ' ' : ''}';
  final nextText =
      '${currentText.substring(0, pos)}$token${currentText.substring(pos)}';
  final nextCitations = List<ComposerCitation>.of(currentCitations)
    ..insert(citationIndex, citation);
  final existingSpaceAfter =
      !needsTrailingSpace &&
      pos < currentText.length &&
      currentText.codeUnitAt(pos) == 0x20;
  final cursorOffset = pos + token.length + (existingSpaceAfter ? 1 : 0);
  return (
    text: nextText,
    citations: List.unmodifiable(nextCitations),
    cursorOffset: cursorOffset,
  );
}

/// Removes the inline citation with [id] and its matching placeholder from
/// [text], tidying one redundant adjacent space if present.
({String text, List<ComposerCitation> citations, int cursorOffset})
removeInlineCitation({
  required String text,
  required List<ComposerCitation> citations,
  required String id,
}) {
  final index = citations.indexWhere((c) => c.id == id);
  if (index < 0) {
    return (text: text, citations: citations, cursorOffset: text.length);
  }
  final nextCitations = List<ComposerCitation>.of(citations)..removeAt(index);
  var seen = 0;
  var markerPos = -1;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == kCitationPlaceholderCodeUnit) {
      if (seen == index) {
        markerPos = i;
        break;
      }
      seen++;
    }
  }
  if (markerPos < 0) {
    return (
      text: text,
      citations: List.unmodifiable(nextCitations),
      cursorOffset: text.length,
    );
  }
  var removeStart = markerPos;
  var removeEnd = markerPos + 1;
  final hasSpaceBefore =
      removeStart > 0 && text.codeUnitAt(removeStart - 1) == 0x20;
  final hasSpaceAfter =
      removeEnd < text.length && text.codeUnitAt(removeEnd) == 0x20;
  if (hasSpaceAfter) {
    removeEnd += 1;
  } else if (hasSpaceBefore && removeEnd == text.length) {
    removeStart -= 1;
  }
  final nextText =
      '${text.substring(0, removeStart)}${text.substring(removeEnd)}';
  return (
    text: nextText,
    citations: List.unmodifiable(nextCitations),
    cursorOffset: removeStart.clamp(0, nextText.length),
  );
}

/// Reconciles [citations] after any user text edit from [oldText] to [newText]
/// (typing, Backspace over a chip, Delete, Cut, Paste, or IME replacement).
///
/// Uses longest-common-prefix / longest-common-suffix diffing so deleting one
/// chip removes only that exact citation while preserving every other chip in
/// order. Any orphan `\uFFFC` characters (e.g. pasted without metadata) are
/// stripped so `count('\uFFFC') == citations.length` always holds.
({String text, List<ComposerCitation> citations}) reconcileInlineCitations({
  required String oldText,
  required String newText,
  required List<ComposerCitation> citations,
}) {
  if (citations.isEmpty) {
    return (
      text: newText.contains(kCitationPlaceholder)
          ? newText.replaceAll(kCitationPlaceholder, '')
          : newText,
      citations: const [],
    );
  }
  final oldMarkers = _placeholderOffsets(oldText);
  if (oldMarkers.isEmpty) {
    // Legacy draft without inline markers: keep citations until sent/removed.
    return (
      text: newText.contains(kCitationPlaceholder)
          ? newText.replaceAll(kCitationPlaceholder, '')
          : newText,
      citations: citations,
    );
  }
  final oldLen = oldText.length;
  final newLen = newText.length;
  var prefix = 0;
  final minLen = math.min(oldLen, newLen);
  while (prefix < minLen &&
      oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < minLen - prefix &&
      oldText.codeUnitAt(oldLen - 1 - suffix) ==
          newText.codeUnitAt(newLen - 1 - suffix)) {
    suffix++;
  }
  final oldReplaceEnd = oldLen - suffix;
  final newReplaceEnd = newLen - suffix;

  final keptBefore = <ComposerCitation>[];
  final inReplacedOld = <ComposerCitation>[];
  final keptAfter = <ComposerCitation>[];
  for (var i = 0; i < oldMarkers.length && i < citations.length; i++) {
    final pos = oldMarkers[i];
    if (pos < prefix) {
      keptBefore.add(citations[i]);
    } else if (pos >= oldReplaceEnd) {
      keptAfter.add(citations[i]);
    } else {
      inReplacedOld.add(citations[i]);
    }
  }
  var newInReplacedCount = 0;
  for (var i = prefix; i < newReplaceEnd; i++) {
    if (newText.codeUnitAt(i) == kCitationPlaceholderCodeUnit) {
      newInReplacedCount++;
    }
  }
  final keptInReplaced = inReplacedOld.take(newInReplacedCount).toList();
  final reconciled = List<ComposerCitation>.unmodifiable([
    ...keptBefore,
    ...keptInReplaced,
    ...keptAfter,
  ]);
  final cleanedText = _trimExcessPlaceholders(newText, reconciled.length);
  return (text: cleanedText, citations: reconciled);
}

/// Migrates any legacy persisted draft whose [citations] lack inline
/// placeholders in [text] by prepending placeholders cleanly at the start.
({String text, List<ComposerCitation> citations})
ensureInlineCitationPlaceholders({
  required String text,
  required List<ComposerCitation> citations,
}) {
  if (citations.isEmpty) {
    return (
      text: text.contains(kCitationPlaceholder)
          ? text.replaceAll(kCitationPlaceholder, '')
          : text,
      citations: const [],
    );
  }
  final existing = _placeholderOffsets(text).length;
  if (existing == citations.length) {
    return (text: text, citations: citations);
  }
  if (existing > citations.length) {
    return (
      text: _trimExcessPlaceholders(text, citations.length),
      citations: citations,
    );
  }
  final missing = citations.length - existing;
  final prefix = List.filled(missing, kCitationPlaceholder).join(' ');
  final nextText = text.isEmpty
      ? '$prefix '
      : _isBoundaryWhitespace(text.codeUnitAt(0))
      ? '$prefix$text'
      : '$prefix $text';
  return (text: nextText, citations: citations);
}

/// Formats one [ComposerCitation] as a standard Markdown blockquote,
/// followed by its optional user note on a new paragraph.
String formatCitationMarkdown(ComposerCitation citation) {
  final lines = citation.text.split('\n');
  final quoted = [
    for (final line in lines) line.isEmpty ? '>' : '> $line',
  ].join('\n');
  if (citation.hasNote) {
    return '$quoted\n\n${citation.note!}';
  }
  return quoted;
}

/// Combines staged [citations] with authored message [body] into clean Markdown.
///
/// Whenever [body] contains inline [kCitationPlaceholder] markers, each
/// citation is expanded in place right where the user inserted it (with clean
/// blank-line separation so every Markdown client parses each quote block).
/// Legacy citations without inline markers are prepended cleanly. Any stray
/// placeholder character is always stripped before dispatch.
String formatPromptWithCitations(
  Iterable<ComposerCitation> citations,
  String body,
) {
  final list = citations.where((c) => c.isValid).toList(growable: false);
  if (list.isEmpty) {
    return body.contains(kCitationPlaceholder)
        ? body.replaceAll(kCitationPlaceholder, '').trim()
        : body;
  }
  final markerOffsets = _placeholderOffsets(body);
  if (markerOffsets.isEmpty) {
    final trimmedBody = body.trim();
    return [
      for (final citation in list) formatCitationMarkdown(citation),
      if (trimmedBody.isNotEmpty) trimmedBody,
    ].join('\n\n');
  }

  final parts = <String>[];
  var cursor = 0;
  var citationIndex = 0;
  for (final offset in markerOffsets) {
    final before = body.substring(cursor, offset).trim();
    if (before.isNotEmpty) parts.add(before);
    if (citationIndex < list.length) {
      parts.add(formatCitationMarkdown(list[citationIndex]));
      citationIndex++;
    }
    cursor = offset + 1;
  }
  final trailing = body.substring(cursor).trim();
  if (trailing.isNotEmpty) parts.add(trailing);
  if (citationIndex < list.length) {
    final remaining = [
      for (var i = citationIndex; i < list.length; i++)
        formatCitationMarkdown(list[i]),
    ];
    parts.insertAll(0, remaining);
  }
  return parts.join('\n\n');
}

/// Contiguous block within a rendered user bubble.
sealed class UserBubbleBlock {
  const UserBubbleBlock(this.text);
  final String text;
}

final class UserBubbleQuoteBlock extends UserBubbleBlock {
  const UserBubbleQuoteBlock(super.text);
}

final class UserBubbleTextBlock extends UserBubbleBlock {
  const UserBubbleTextBlock(super.text);
}

/// Splits user message [content] into Markdown blockquote blocks (`> ...`) and
/// ordinary prose segments so sent citations render as compact quote cards in
/// the exact order the user wrote them.
///
/// Lines starting with `>` followed immediately by non-whitespace (e.g. `>100ms`
/// or `>= 5`) stay ordinary prose. When [content] contains no quote blocks,
/// returns a single [UserBubbleTextBlock] containing [content] verbatim.
List<UserBubbleBlock> parseUserBubbleBlocks(String content) {
  if (content.isEmpty) return const [];
  final normalized = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  var hasQuote = false;
  for (final line in lines) {
    if (_isQuoteLine(line)) {
      hasQuote = true;
      break;
    }
  }
  if (!hasQuote) return [UserBubbleTextBlock(content)];

  final rawBlocks = <({bool isQuote, List<String> lines})>[];
  for (final line in lines) {
    final isQuote = _isQuoteLine(line);
    final stripped = isQuote
        ? (line.length >= 2 ? line.substring(2) : '')
        : line;
    if (rawBlocks.isNotEmpty && rawBlocks.last.isQuote == isQuote) {
      rawBlocks.last.lines.add(stripped);
    } else {
      rawBlocks.add((isQuote: isQuote, lines: [stripped]));
    }
  }

  final blocks = <UserBubbleBlock>[];
  for (var i = 0; i < rawBlocks.length; i++) {
    final block = rawBlocks[i];
    if (block.isQuote) {
      final quoteLines = List<String>.of(block.lines);
      while (quoteLines.isNotEmpty && quoteLines.first.trim().isEmpty) {
        quoteLines.removeAt(0);
      }
      while (quoteLines.isNotEmpty && quoteLines.last.trim().isEmpty) {
        quoteLines.removeLast();
      }
      final text = quoteLines.join('\n');
      if (text.isNotEmpty) {
        blocks.add(UserBubbleQuoteBlock(text));
      }
    } else {
      final textLines = List<String>.of(block.lines);
      final afterQuote = i > 0 && rawBlocks[i - 1].isQuote;
      final beforeQuote = i + 1 < rawBlocks.length && rawBlocks[i + 1].isQuote;
      if (afterQuote) {
        while (textLines.isNotEmpty && textLines.first.trim().isEmpty) {
          textLines.removeAt(0);
        }
      }
      if (beforeQuote) {
        while (textLines.isNotEmpty && textLines.last.trim().isEmpty) {
          textLines.removeLast();
        }
      }
      final text = textLines.join('\n');
      if (text.isNotEmpty) {
        blocks.add(UserBubbleTextBlock(text));
      }
    }
  }
  return blocks.isEmpty ? [UserBubbleTextBlock(content)] : blocks;
}

bool _isQuoteLine(String line) => line == '>' || line.startsWith('> ');

bool _isBoundaryWhitespace(int codeUnit) =>
    codeUnit == 0x20 ||
    codeUnit == 0x09 ||
    codeUnit == 0x0A ||
    codeUnit == 0x0D;

List<int> _placeholderOffsets(String text) {
  final offsets = <int>[];
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) == kCitationPlaceholderCodeUnit) {
      offsets.add(i);
    }
  }
  return offsets;
}

String _trimExcessPlaceholders(String text, int maxCount) {
  var kept = 0;
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit == kCitationPlaceholderCodeUnit) {
      if (kept < maxCount) {
        kept++;
        buffer.writeCharCode(unit);
      }
    } else {
      buffer.writeCharCode(unit);
    }
  }
  return buffer.toString();
}

String _collapseAndTruncate(String value, int maxLength) {
  final collapsed = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.length <= maxLength) return collapsed;
  return '${_truncateUtf16Safe(collapsed, maxLength)}…';
}

String _truncateUtf16Safe(String value, int maxLength) {
  if (value.length <= maxLength) return value;
  var end = maxLength;
  if (end > 0) {
    final last = value.codeUnitAt(end - 1);
    // Avoid splitting a UTF-16 surrogate pair.
    if (last >= 0xD800 && last <= 0xDBFF) {
      end -= 1;
    }
  }
  return value.substring(0, end);
}
