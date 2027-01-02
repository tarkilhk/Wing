import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'answer_versions.dart';
import 'transcript_message.dart';
import 'transcript_timeline.dart';
import 'user_message_content.dart';

/// Supported user-facing export formats for a saved conversation.
enum ConversationExportFormat {
  markdown('md', 'text/markdown', 'Markdown (.md)'),
  plainText('txt', 'text/plain', 'Plain text (.txt)');

  const ConversationExportFormat(this.extension, this.mimeType, this.label);

  final String extension;
  final String mimeType;
  final String label;
}

/// Pure formatting options chosen before sharing or saving a conversation.
@immutable
final class ConversationExportOptions {
  const ConversationExportOptions({
    this.format = ConversationExportFormat.markdown,
    this.includeToolSummaries = false,
  });

  final ConversationExportFormat format;
  final bool includeToolSummaries;

  ConversationExportOptions copyWith({
    ConversationExportFormat? format,
    bool? includeToolSummaries,
  }) => ConversationExportOptions(
    format: format ?? this.format,
    includeToolSummaries: includeToolSummaries ?? this.includeToolSummaries,
  );
}

/// Passive metadata describing the exported conversation snapshot.
@immutable
final class ConversationExportMetadata {
  const ConversationExportMetadata({
    required this.chatTitle,
    required this.profileName,
    this.projectLabel,
    this.exportedAt,
  });

  final String chatTitle;
  final String profileName;
  final String? projectLabel;
  final DateTime? exportedAt;
}

/// Immutable exported conversation artifact ready for saving or sharing.
@immutable
final class ConversationExportDocument {
  ConversationExportDocument({
    required this.filename,
    required this.mimeType,
    required this.content,
    required Uint8List bytes,
    required this.messageCount,
    required this.toolSummaryCount,
    required this.redactedCount,
    required this.truncated,
  }) : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  final String filename;
  final String mimeType;
  final String content;
  final Uint8List bytes;
  final int messageCount;
  final int toolSummaryCount;
  final int redactedCount;
  final bool truncated;

  int get byteLength => bytes.length;
  bool get isEmpty => messageCount == 0 && toolSummaryCount == 0;
}

const _excludedDisplayKinds = {
  'sensitive_prompt',
  'secret_prompt',
  'approval_request',
  'approval_response',
};

const _maxSlugLength = 60;
const _maxToolSummaryLength = 120;
const _redactedToken = '[REDACTED]';

/// Produces a safe single-segment filename `<slug>-<YYYYMMDD>.<ext>`.
String conversationExportFilename(
  String chatTitle,
  ConversationExportFormat format, {
  DateTime? exportedAt,
}) {
  final date = exportedAt ?? DateTime.now();
  var slug = chatTitle
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > _maxSlugLength) {
    slug = slug.substring(0, _maxSlugLength).replaceAll(RegExp(r'-+$'), '');
  }
  if (slug.isEmpty) {
    slug = 'conversation';
  }
  final stamp =
      '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';
  return '$slug-$stamp.${format.extension}';
}

/// Defense-in-depth scrubbing of secrets, auth headers, tokens, PEM keys,
/// sensitive assignments, and URL credentials from exported text.
({String text, int redactions}) redactSensitiveExportText(String input) {
  if (input.isEmpty) {
    return (text: input, redactions: 0);
  }
  var text = input;
  var redactions = 0;

  String replace(RegExp pattern, String Function(Match) replacement) {
    return text.replaceAllMapped(pattern, (match) {
      final result = replacement(match);
      if (result != match.group(0)) {
        redactions++;
      }
      return result;
    });
  }

  // 1. Multi-line PEM private key blocks.
  text = replace(_pemPrivateKeyPattern, (_) => _redactedToken);

  // 2. URL basic-auth credentials (scheme://user:pass@host).
  text = replace(_urlBasicAuthPattern, (match) {
    final user = match.group(2)!;
    final pass = match.group(3)!;
    if (user == _redactedToken && pass == _redactedToken) {
      return match.group(0)!;
    }
    return '${match.group(1)}$_redactedToken@';
  });

  // 3. HTTP auth / API key / cookie headers.
  text = replace(_authHeaderPattern, (match) {
    final value = match.group(2)!.trim();
    if (value == _redactedToken) return match.group(0)!;
    return '${match.group(1)}: $_redactedToken';
  });
  text = replace(_cookieHeaderPattern, (match) {
    final value = match.group(2)!.trim();
    if (value == _redactedToken) return match.group(0)!;
    return '${match.group(1)}: $_redactedToken';
  });

  // 4. Sensitive key=value and JSON/YAML key: value assignments.
  text = replace(_sensitiveEqualsPattern, (match) {
    final value = (match.group(3) ?? match.group(4) ?? match.group(5) ?? '')
        .trim();
    if (value.isEmpty || value == _redactedToken) return match.group(0)!;
    final key = match.group(1)!;
    final sep = match.group(2)!;
    if (match.group(3) != null) return '$key$sep"$_redactedToken"';
    if (match.group(4) != null) return "$key$sep'$_redactedToken'";
    return '$key$sep$_redactedToken';
  });
  text = replace(_sensitiveColonPattern, (match) {
    final value = (match.group(4) ?? match.group(5) ?? match.group(6) ?? '')
        .trim();
    if (value.isEmpty ||
        value == _redactedToken ||
        value == 'null' ||
        value == 'true' ||
        value == 'false') {
      return match.group(0)!;
    }
    final quote = match.group(1)!;
    final key = match.group(2)!;
    final sep = match.group(3)!;
    if (match.group(4) != null) return '$quote$key$quote$sep"$_redactedToken"';
    if (match.group(5) != null) return "$quote$key$quote$sep'$_redactedToken'";
    return '$quote$key$quote$sep$_redactedToken';
  });

  // 5. Standalone Bearer tokens.
  text = replace(_bearerTokenPattern, (match) {
    return '${match.group(1)} $_redactedToken';
  });

  // 6. Standalone JWTs.
  text = replace(_jwtPattern, (_) => _redactedToken);

  // 7. Standalone provider keys (OpenAI/Anthropic, GitHub, Slack, AWS, Google).
  text = replace(_providerKeyPattern, (_) => _redactedToken);

  return (text: text, redactions: redactions);
}

final _pemPrivateKeyPattern = RegExp(
  r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----',
);

final _urlBasicAuthPattern = RegExp(
  r'\b([a-zA-Z][a-zA-Z0-9+.-]*://)([^/\s@:]+):([^/\s@]+)@',
);

final _authHeaderPattern = RegExp(
  r'''\b(Authorization|Proxy-Authorization|X-API-Key|X-Auth-Token)\s*:\s*(?:(?:Bearer|Basic|Digest|Token|ApiKey)\s+)?([^\s"'\r\n]+)''',
  caseSensitive: false,
);

final _cookieHeaderPattern = RegExp(
  r'''\b(Cookie|Set-Cookie)\s*:\s*([^"'\r\n]+)''',
  caseSensitive: false,
);

final _sensitiveEqualsPattern = RegExp(
  r'''\b(approval_token|access_token|refresh_token|api_key|apikey|client_secret|password|passwd|secret)(\s*=\s*)(?:"([^"\r\n]+)"|'([^'\r\n]+)'|(\[REDACTED\]|[^\s&;,"'\)\]\}\r\n]+))''',
  caseSensitive: false,
);

final _sensitiveColonPattern = RegExp(
  r'''(["']?)(approval_token|access_token|refresh_token|api_key|apikey|client_secret|password|passwd|secret)\1(\s*:\s*)(?:"([^"\r\n]+)"|'([^'\r\n]+)'|(\[REDACTED\]|[^\s,;"'\)\]\}\r\n]+))''',
  caseSensitive: false,
);

final _bearerTokenPattern = RegExp(
  r'\b(Bearer)\s+([A-Za-z0-9._~+/=-]{8,})',
  caseSensitive: false,
);

final _jwtPattern = RegExp(
  r'\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b',
);

final _providerKeyPattern = RegExp(
  r'\b(?:sk-(?:proj-|ant-|or-|live-|test-)?[A-Za-z0-9_-]{12,}|gh[pousr]_[A-Za-z0-9_]{12,}|github_pat_[A-Za-z0-9_]{16,}|xox[a-zA-Z]-[A-Za-z0-9-]{10,}|A(?:KIA|SIA)[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{20,})\b',
);

/// Projects saved transcript rows into a clean, redacted export document.
ConversationExportDocument buildConversationExport({
  required List<Map<String, dynamic>> rows,
  required ConversationExportMetadata metadata,
  required ConversationExportOptions options,
  bool truncated = false,
}) {
  final exportedAt = metadata.exportedAt ?? DateTime.now();
  var redactedCount = 0;

  String scrub(String value) {
    final result = redactSensitiveExportText(value);
    redactedCount += result.redactions;
    return result.text;
  }

  final rawTitle = metadata.chatTitle.trim().isEmpty
      ? 'Untitled chat'
      : metadata.chatTitle.trim();
  final title = scrub(rawTitle);
  final profile = scrub(
    metadata.profileName.trim().isEmpty
        ? 'default'
        : metadata.profileName.trim(),
  );
  final rawProject = metadata.projectLabel?.trim();
  final project = rawProject != null && rawProject.isNotEmpty
      ? scrub(rawProject)
      : null;

  final admittedRows = <Map<String, dynamic>>[
    for (final row in rows)
      if (!_isExcludedRow(row)) row,
  ];

  final timeline = TranscriptTimeline.project(
    admittedRows,
    presentationId: (row) => row['id'] ?? Object(),
  );

  final items = <_ExportItem>[];
  var messageCount = 0;
  var toolSummaryCount = 0;

  for (final entry in timeline.entries) {
    if (entry.suppressed || entry.emptyAssistant) continue;
    if (entry.role == 'tool') {
      if (!options.includeToolSummaries) continue;
      final tool = entry.tool;
      if (tool == null) continue;
      final line = _formatToolSummary(tool, scrub);
      if (line.isEmpty) continue;
      items.add(_ExportItem.tool(line));
      toolSummaryCount++;
      continue;
    }
    final message = entry.message;
    switch (message.kind) {
      case TranscriptMessageKind.hidden:
      case TranscriptMessageKind.tool:
        continue;
      case TranscriptMessageKind.dialogue:
      case TranscriptMessageKind.voice:
      case TranscriptMessageKind.discussion:
      case TranscriptMessageKind.discussionPass:
        final body = scrub(message.text.trim());
        final attachments = [
          for (final attachment in message.attachments)
            _formatAttachment(attachment, scrub),
        ];
        if (body.isEmpty && attachments.isEmpty) continue;
        final speaker = message.sender?.trim().isNotEmpty == true
            ? scrub(message.sender!.trim())
            : _roleHeading(message.role);
        items.add(
          _ExportItem.message(
            speaker: speaker,
            timestamp: message.timestamp ?? entry.timestamp,
            body: body,
            attachments: attachments,
          ),
        );
        messageCount++;
      case TranscriptMessageKind.remoteReport:
        if (message.remainingHumanText?.trim().isNotEmpty == true) {
          final human = scrub(message.remainingHumanText!.trim());
          if (human.isNotEmpty) {
            items.add(
              _ExportItem.message(
                speaker: _roleHeading('user'),
                timestamp: message.timestamp ?? entry.timestamp,
                body: human,
              ),
            );
            messageCount++;
          }
        }
        for (final report in message.remoteReports) {
          final body = scrub(report.copyText.trim());
          if (body.isEmpty) continue;
          items.add(
            _ExportItem.message(
              speaker: '${scrub(report.agent)} (Remote · ${report.outcomeLabel})',
              timestamp: message.timestamp ?? entry.timestamp,
              body: body,
            ),
          );
          messageCount++;
        }
      case TranscriptMessageKind.botMessage:
        final body = scrub(message.text.trim());
        if (body.isEmpty) continue;
        final senderName = message.sender?.trim();
        final senderHandle = message.senderHandle?.trim();
        final speaker = senderName != null && senderName.isNotEmpty
            ? senderHandle != null &&
                      senderHandle.isNotEmpty &&
                      senderHandle != senderName
                  ? '${scrub(senderName)} (@${scrub(senderHandle)})'
                  : scrub(senderName)
            : 'Agent';
        items.add(
          _ExportItem.message(
            speaker: speaker,
            timestamp: message.timestamp ?? entry.timestamp,
            body: body,
          ),
        );
        messageCount++;
      case TranscriptMessageKind.refused:
        final notice = scrub(message.text.trim());
        if (notice.isEmpty) continue;
        items.add(
          _ExportItem.message(
            speaker: 'Notice',
            timestamp: entry.timestamp,
            body: notice,
          ),
        );
        messageCount++;
      case TranscriptMessageKind.notice:
        final headline = scrub(message.text.trim());
        final detail = message.noticeResult == null
            ? ''
            : scrub(message.noticeResult!.trim());
        final body = [
          if (headline.isNotEmpty) headline,
          if (detail.isNotEmpty && detail != headline) detail,
        ].join('\n\n');
        if (body.isEmpty) continue;
        items.add(
          _ExportItem.message(
            speaker: 'Notice',
            timestamp: entry.timestamp,
            body: body,
          ),
        );
        messageCount++;
      case TranscriptMessageKind.system:
        final body = scrub(message.text.trim());
        if (body.isEmpty) continue;
        items.add(
          _ExportItem.message(
            speaker: 'System',
            timestamp: entry.timestamp,
            body: body,
          ),
        );
        messageCount++;
      case TranscriptMessageKind.review:
        final body = scrub(message.text.trim());
        if (body.isEmpty) continue;
        items.add(
          _ExportItem.message(
            speaker: 'Review',
            timestamp: entry.timestamp,
            body: body,
          ),
        );
        messageCount++;
      case TranscriptMessageKind.steering:
        final body = scrub(message.text.trim());
        if (body.isEmpty) continue;
        items.add(
          _ExportItem.message(
            speaker: 'User',
            timestamp: entry.timestamp,
            body: body,
          ),
        );
        messageCount++;
    }
  }

  final content = switch (options.format) {
    ConversationExportFormat.markdown => _renderMarkdown(
      title: title,
      profile: profile,
      project: project,
      exportedAt: exportedAt,
      truncated: truncated,
      items: items,
    ),
    ConversationExportFormat.plainText => _renderPlainText(
      title: title,
      profile: profile,
      project: project,
      exportedAt: exportedAt,
      truncated: truncated,
      items: items,
    ),
  };

  final bytes = Uint8List.fromList(utf8.encode(content));
  return ConversationExportDocument(
    filename: conversationExportFilename(
      title,
      options.format,
      exportedAt: exportedAt,
    ),
    mimeType: options.format.mimeType,
    content: content,
    bytes: bytes,
    messageCount: messageCount,
    toolSummaryCount: toolSummaryCount,
    redactedCount: redactedCount,
    truncated: truncated,
  );
}

bool _isExcludedRow(Map<String, dynamic> row) {
  if (isHiddenAnswerMessage(row)) return true;
  if (row['sensitive'] == true || row['secret'] == true) return true;
  final displayKind = row['display_kind'];
  if (displayKind is String && _excludedDisplayKinds.contains(displayKind)) {
    return true;
  }
  final metadata = answerMessageDisplayMetadata(row);
  if (metadata['sensitive'] == true || metadata['secret'] == true) {
    return true;
  }
  return false;
}

String _roleHeading(String role) => switch (role.trim().toLowerCase()) {
  'user' => 'User',
  'assistant' => 'Assistant',
  'system' => 'System',
  final other when other.isNotEmpty =>
    other[0].toUpperCase() + other.substring(1),
  _ => 'Message',
};

String _formatAttachment(
  UserMessageAttachment attachment,
  String Function(String) scrub,
) {
  final fallback = attachment.isImage ? 'Image' : 'File';
  var name = attachment.name.trim();
  if (name.toLowerCase().startsWith('data:')) {
    name = fallback;
  } else if (name.contains('/') || name.contains(r'\')) {
    name = name.split(RegExp(r'[/\\]')).last.trim();
  }
  name = name.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  if (name.isEmpty) name = fallback;
  final safeName = scrub(name);
  return attachment.isImage ? '[Image: $safeName]' : '[File: $safeName]';
}

/// Emits one compact line using ONLY safe summary metadata: humanized tool name
/// or structured label text, optional single-line truncated summary, and
/// optional duration. Never reads tool arguments, rawResult, or text.
String _formatToolSummary(
  TranscriptToolResult tool,
  String Function(String) scrub,
) {
  final rawLabel = tool.labels
      .map((label) => label.text.trim())
      .where((text) => text.isNotEmpty)
      .firstOrNull;
  final label = scrub(
    _singleLine(
      rawLabel ?? _humanizeToolName(tool.name),
      maxLength: _maxToolSummaryLength,
    ),
  );
  final rawSummary = tool.summary?.trim();
  final summary = rawSummary != null && rawSummary.isNotEmpty
      ? scrub(_singleLine(rawSummary, maxLength: _maxToolSummaryLength))
      : null;
  final duration = tool.durationSeconds == null
      ? null
      : _formatDuration(tool.durationSeconds!);

  final buffer = StringBuffer(label);
  if (summary != null && summary.isNotEmpty && summary != label) {
    buffer.write(' — $summary');
  }
  if (duration != null) {
    buffer.write(' ($duration)');
  }
  return buffer.toString();
}

String _humanizeToolName(String name) {
  final words = name.replaceAll(RegExp(r'[_-]+'), ' ').trim();
  if (words.isEmpty) return 'Tool';
  return words[0].toUpperCase() + words.substring(1);
}

String _singleLine(String value, {required int maxLength}) {
  final collapsed = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.length <= maxLength) return collapsed;
  return '${collapsed.substring(0, maxLength - 1)}…';
}

String _formatDuration(double seconds) {
  if (seconds < 1) return '${(seconds * 1000).round()} ms';
  return '${seconds.toStringAsFixed(seconds < 10 ? 1 : 0)} s';
}

String _formatTimestamp(DateTime value) {
  final date =
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';
  final time =
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
  return value.isUtc ? '$date $time UTC' : '$date $time';
}

String _renderMarkdown({
  required String title,
  required String profile,
  required String? project,
  required DateTime exportedAt,
  required bool truncated,
  required List<_ExportItem> items,
}) {
  final buffer = StringBuffer()
    ..writeln('# $title')
    ..writeln()
    ..writeln('- **Profile:** $profile');
  if (project != null) {
    buffer.writeln('- **Project:** $project');
  }
  buffer.writeln('- **Exported:** ${_formatTimestamp(exportedAt)}');
  if (truncated) {
    buffer.writeln(
      '- **Note:** Only the most recent saved history pages were included.',
    );
  }
  if (items.isEmpty) {
    return buffer.toString();
  }
  buffer
    ..writeln()
    ..writeln('---');
  for (final item in items) {
    buffer.writeln();
    if (item.toolLine != null) {
      buffer.writeln('- Tool: ${item.toolLine}');
      continue;
    }
    final heading = item.timestamp == null
        ? '## ${item.speaker}'
        : '## ${item.speaker} (${_formatTimestamp(item.timestamp!)})';
    buffer.writeln(heading);
    if (item.body.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(item.body);
    }
    if (item.attachments.isNotEmpty) {
      buffer.writeln();
      for (final attachment in item.attachments) {
        buffer.writeln(attachment);
      }
    }
  }
  return buffer.toString();
}

String _renderPlainText({
  required String title,
  required String profile,
  required String? project,
  required DateTime exportedAt,
  required bool truncated,
  required List<_ExportItem> items,
}) {
  final buffer = StringBuffer()
    ..writeln(title)
    ..writeln('Profile: $profile');
  if (project != null) {
    buffer.writeln('Project: $project');
  }
  buffer.writeln('Exported: ${_formatTimestamp(exportedAt)}');
  if (truncated) {
    buffer.writeln(
      'Note: Only the most recent saved history pages were included.',
    );
  }
  if (items.isEmpty) {
    return buffer.toString();
  }
  buffer
    ..writeln()
    ..writeln('----------------------------------------');
  for (final item in items) {
    buffer.writeln();
    if (item.toolLine != null) {
      buffer.writeln('[Tool] ${item.toolLine}');
      continue;
    }
    final heading = item.timestamp == null
        ? '${item.speaker}:'
        : '${item.speaker} (${_formatTimestamp(item.timestamp!)}):';
    buffer.writeln(heading);
    if (item.body.isNotEmpty) {
      buffer.writeln(item.body);
    }
    for (final attachment in item.attachments) {
      buffer.writeln(attachment);
    }
  }
  return buffer.toString();
}

final class _ExportItem {
  const _ExportItem.message({
    required this.speaker,
    required this.body,
    this.timestamp,
    this.attachments = const [],
  }) : toolLine = null;

  const _ExportItem.tool(this.toolLine)
    : speaker = '',
      body = '',
      timestamp = null,
      attachments = const [];

  final String speaker;
  final String body;
  final DateTime? timestamp;
  final List<String> attachments;
  final String? toolLine;
}
