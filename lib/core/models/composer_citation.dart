import 'package:uuid/uuid.dart';

/// A user-cited text excerpt staged in a conversation composer.
///
/// Citations stay structured while drafting (rendered as removable chips) and
/// serialize to standard Markdown blockquotes when dispatched to stock Hermes.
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
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (normalized.isEmpty) return null;
    return _truncateUtf16Safe(normalized, maxTextLength);
  }

  static String? normalizeNote(String? raw) {
    if (raw == null) return null;
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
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
/// Returns [body] unchanged when [citations] is empty.
String formatPromptWithCitations(
  Iterable<ComposerCitation> citations,
  String body,
) {
  final list = citations.where((c) => c.isValid).toList(growable: false);
  if (list.isEmpty) return body;
  final trimmedBody = body.trim();
  return [
    for (final citation in list) formatCitationMarkdown(citation),
    if (trimmedBody.isNotEmpty) trimmedBody,
  ].join('\n\n');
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
/// ordinary prose segments so sent citations render as compact quote cards.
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
