import 'dart:convert';

/// Delivery disposition reported on settled connector tool results.
enum ToolEffectDisposition { outcomeUnknown, partial, notSent }

/// Detects Hermes connector delivery disposition from a decoded tool payload
/// (and optional raw output). [ToolEffectDisposition.outcomeUnknown] takes
/// precedence over [ToolEffectDisposition.partial] and
/// [ToolEffectDisposition.notSent] because an earlier transmission may have
/// already taken effect remotely. Aggregate [ToolEffectDisposition.notSent] is
/// reserved for single unsent calls or batches where every item is unsent.
ToolEffectDisposition? detectToolEffectDisposition(
  Object? decoded, {
  String? raw,
}) {
  bool isNotSentText(Object? value) =>
      value is String &&
      value.trimLeft().toLowerCase().startsWith('not sent:');

  bool isUnknownCode(Object? value) => value == 'OUTCOME_UNKNOWN';

  bool isUnknownMap(Map map) {
    if (map['effect_disposition'] == 'unknown' || isUnknownCode(map['code'])) {
      return true;
    }
    final error = map['error'];
    if (error is Map &&
        (isUnknownCode(error['code']) ||
            error['effect_disposition'] == 'unknown')) {
      return true;
    }
    return false;
  }

  bool isNotSentMap(Map map) {
    if (map['effect_disposition'] == 'not_sent') return true;
    final error = map['error'];
    if (error is Map) {
      if (error['effect_disposition'] == 'not_sent' ||
          isNotSentText(error['message'])) {
        return true;
      }
    } else if (isNotSentText(error)) {
      return true;
    }
    return isNotSentText(map['message']) || isNotSentText(map['detail']);
  }

  ToolEffectDisposition? classifyEntry(Object? value) {
    if (value is String) {
      return isNotSentText(value) ? ToolEffectDisposition.notSent : null;
    }
    if (value is! Map) return null;
    if (isUnknownMap(value)) return ToolEffectDisposition.outcomeUnknown;
    final results = value['results'];
    if (results is List && results.isNotEmpty) {
      var sawNotSent = false;
      var sawPartial = false;
      var notSentCount = 0;
      for (final entry in results) {
        final itemDisposition = classifyEntry(entry);
        if (itemDisposition == ToolEffectDisposition.outcomeUnknown) {
          return ToolEffectDisposition.outcomeUnknown;
        }
        if (itemDisposition == ToolEffectDisposition.partial) {
          sawPartial = true;
        } else if (itemDisposition == ToolEffectDisposition.notSent) {
          sawNotSent = true;
          notSentCount++;
        }
      }
      if (sawPartial) return ToolEffectDisposition.partial;
      if (sawNotSent) {
        return notSentCount == results.length
            ? ToolEffectDisposition.notSent
            : ToolEffectDisposition.partial;
      }
      if (isNotSentMap(value)) return ToolEffectDisposition.partial;
      return null;
    }
    return isNotSentMap(value) ? ToolEffectDisposition.notSent : null;
  }

  final classified = classifyEntry(decoded);
  if (classified != null) return classified;
  if (isNotSentText(raw)) {
    return ToolEffectDisposition.notSent;
  }
  return null;
}

/// Decode delivered JSON for presentation, preserving raw output at its source.
Object? decodeToolPayload(String? raw) {
  if (raw == null) return null;
  var text = raw.trim();
  // Stock Hermes wraps external output with a security preamble. Preserve the
  // exact wrapper in raw details; extract only its enclosed data for display.
  if (text.startsWith('<untrusted_tool_result ') &&
      text.endsWith('</untrusted_tool_result>')) {
    final start = RegExp(r'^\s*[{\[]', multiLine: true).firstMatch(text);
    if (start != null) {
      text = text
          .substring(start.start, text.lastIndexOf('</untrusted_tool_result>'))
          .trim();
    }
  }
  try {
    return jsonDecode(text);
  } on FormatException {
    return _decodeBeforeHermesAdvisories(text) ?? raw;
  }
}

// Temporary, user-approved workaround for stock Hermes appending plain-text
// runtime advisories to JSON receipts:
// https://github.com/NousResearch/hermes-agent/issues/136238
// https://github.com/NousResearch/hermes-agent/pull/136241
// Check their status regularly during tool-parser maintenance. Once the upstream
// fix is implemented, verify stock Hermes preserves JSON and remove this helper,
// its matcher and the trailer-specific regression cases. Keep raw-preservation
// coverage. Never replace a recorded receipt with a fresh skills API read.
final _hermesAdvisoryTrailer = RegExp(
  r'\r?\n\r?\n\[(?:'
  r'Tool loop (?:warning|hard stop): [a-z_]+; count=\d+; [^\r\n]+'
  r'|hermes note: (?:this is the \d+(?:st|nd|rd|th) consecutive identical call to '
  r'|the last \d+ rounds repeated the same cycle of \d+ tool calls )[^\r\n]+'
  r')\]$',
);

Map? _decodeBeforeHermesAdvisories(String text) {
  var body = text;
  while (true) {
    final trailer = _hermesAdvisoryTrailer.firstMatch(body);
    if (trailer == null) break;
    body = body.substring(0, trailer.start).trimRight();
  }
  if (body == text) return null;
  // Only a complete JSON object qualifies; damaged JSON or unrelated trailing
  // text remains raw. The source receipt still includes every advisory byte.
  try {
    final decoded = jsonDecode(body);
    return decoded is Map ? decoded : null;
  } on FormatException {
    return null;
  }
}
