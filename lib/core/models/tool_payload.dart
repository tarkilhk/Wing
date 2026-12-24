import 'dart:convert';

/// Delivery disposition reported on settled connector tool results.
enum ToolEffectDisposition { outcomeUnknown, notSent }

/// Detects Hermes connector delivery disposition from a decoded tool payload
/// (and optional raw output). [ToolEffectDisposition.outcomeUnknown] takes
/// precedence over [ToolEffectDisposition.notSent] because an earlier
/// transmission may have already taken effect remotely.
ToolEffectDisposition? detectToolEffectDisposition(
  Object? decoded, {
  String? raw,
}) {
  var sawNotSent = false;

  bool isNotSentText(Object? value) =>
      value is String &&
      value.trimLeft().toLowerCase().startsWith('not sent:');

  bool isUnknownCode(Object? value) => value == 'OUTCOME_UNKNOWN';

  bool inspectMap(Map map) {
    if (map['effect_disposition'] == 'unknown' || isUnknownCode(map['code'])) {
      return true;
    }
    final error = map['error'];
    if (error is Map) {
      if (isUnknownCode(error['code']) ||
          error['effect_disposition'] == 'unknown') {
        return true;
      }
      if (isNotSentText(error['message'])) {
        sawNotSent = true;
      }
    } else if (isNotSentText(error)) {
      sawNotSent = true;
    }
    if (isNotSentText(map['message']) || isNotSentText(map['detail'])) {
      sawNotSent = true;
    }
    final results = map['results'];
    if (results is List) {
      for (final entry in results) {
        if (entry is Map && inspectMap(entry)) {
          return true;
        }
      }
    }
    return false;
  }

  if (decoded is Map && inspectMap(decoded)) {
    return ToolEffectDisposition.outcomeUnknown;
  }
  if (sawNotSent || isNotSentText(decoded) || isNotSentText(raw)) {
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
