import 'dart:convert';

import 'answer_versions.dart';
import 'user_message_content.dart';
import 'composer_reference.dart';
import 'transcript_notice.dart';

/// Structured quote-reply metadata stored on a user row (`display_metadata.reply_to`).
/// Mirrors upstream `agent/reply_quote.py::normalize_reply_to`.
final class MessageReplyQuote {
  const MessageReplyQuote({
    required this.author,
    required this.excerpt,
    this.messageId,
    this.rowId,
  });

  static const int maxExcerptLength = 2000;
  static const int maxMessageIdLength = 256;

  final String author;
  final String excerpt;
  final String? messageId;
  final int? rowId;

  bool get isUser => author == 'user';

  static MessageReplyQuote? fromJson(Object? value) {
    if (value is! Map) return null;
    final author = value['author'];
    final rawExcerpt = value['excerpt'];
    if ((author != 'user' && author != 'assistant') ||
        rawExcerpt is! String ||
        rawExcerpt.trim().isEmpty) {
      return null;
    }
    var excerpt = rawExcerpt.trim();
    if (excerpt.length > maxExcerptLength) {
      excerpt = excerpt.substring(0, maxExcerptLength);
    }
    String? messageId;
    final rawMessageId = value['message_id'];
    if (rawMessageId is String && rawMessageId.isNotEmpty) {
      messageId = rawMessageId.length > maxMessageIdLength
          ? rawMessageId.substring(0, maxMessageIdLength)
          : rawMessageId;
    }
    int? rowId;
    final rawRowId = value['row_id'];
    if (rawRowId is int && rawRowId > 0) {
      rowId = rawRowId;
    }
    if (messageId == null && rowId == null) return null;
    return MessageReplyQuote(
      author: author as String,
      excerpt: excerpt,
      messageId: messageId,
      rowId: rowId,
    );
  }

  static MessageReplyQuote? fromRow(Map<Object?, Object?> row) {
    final metadata = row['display_metadata'];
    if (metadata is! Map) return null;
    return fromJson(metadata['reply_to']);
  }

  static String? normalizeExcerpt(String text) {
    final collapsed = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (collapsed.isEmpty) return null;
    return collapsed.length > maxExcerptLength
        ? collapsed.substring(0, maxExcerptLength)
        : collapsed;
  }

  Map<String, dynamic> toJson() => {
    'author': author,
    'excerpt': excerpt,
    if (messageId != null) 'message_id': messageId,
    if (rowId != null) 'row_id': rowId,
  };

  @override
  bool operator ==(Object other) =>
      other is MessageReplyQuote &&
      author == other.author &&
      excerpt == other.excerpt &&
      messageId == other.messageId &&
      rowId == other.rowId;

  @override
  int get hashCode => Object.hash(author, excerpt, messageId, rowId);
}

String? _validMessageUid(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.length > 256) return null;
  return trimmed;
}

/// Optional server-assigned unique message identifier used to reconcile live
/// background completion notices with hydrated history rows (`#169529`).
String? readingMessageUid(Map<Object?, Object?> row) {
  final direct = _validMessageUid(row['message_uid']);
  if (direct != null) return direct;
  final metadata = row['display_metadata'];
  if (metadata is Map) return _validMessageUid(metadata['message_uid']);
  return null;
}

/// Fields that describe a saved row's reading presentation, never live state.
/// Capture is shallow: large content is validated by the snapshot encoder after
/// it has selected the worker path, rather than walking it on the UI isolate.
Map<String, dynamic> captureReadingSnapshotMessage(Map<String, dynamic> row) =>
    {
      for (final key in [
        'id',
        'row_id',
        'message_uid',
        'role',
        'content',
        'text',
        'timestamp',
        '_reply_turn',
        '_reply_segment',
        '_reply_offset',
        '_reply_sealed',
        '_reply_admission',
        '_reply_streaming',
        'hidden',
        '_todo_snapshot_synthetic',
        if (row['role'] == 'system') '_review_notice',
        'display_kind',
        'display_content',
        if (row['role'] == 'tool') ...[
          'tool_call_id',
          'tool_name',
          'args',
          'context',
          'summary',
          'labels',
          'duration_s',
          'content_truncated',
        ],
      ])
        if (row.containsKey(key)) key: row[key],
      if (row['display_metadata'] case final Map metadata)
        'display_metadata': {
          for (final key in [
            'task_count',
            'display_text',
            'model_only',
            'submission_id',
            'submission_ids',
            'message_uid',
            if (row['role'] == 'user') 'typed_ask',
            if (row['role'] == 'user') 'reply_to',
          ])
            if (metadata.containsKey(key)) key: metadata[key],
          if (metadata['content_refused'] case final Map refused)
            'content_refused': {
              if (refused['notice'] is String) 'notice': refused['notice'],
            },
          if (row['display_kind'] == TranscriptPluginCard.kind &&
              metadata['plugin_card'] is Map)
            'plugin_card': metadata['plugin_card'],
        },
      if (row['submitted_attachments'] is List)
        'submitted_attachments': [
          for (final attachment in readingSnapshotAttachments(
            row['submitted_attachments'],
          ))
            attachment.toReadingJson(),
        ],
    };

/// A bounded, typed JSON projection of the display fields understood by the
/// transcript. Metadata retains notice text/count, input identity and model-only marker;
/// arbitrary nested gateway records and decision/transport fields are excluded.
Map<String, dynamic> projectReadingSnapshotMessage(Map row) {
  final result = <String, dynamic>{};
  for (final key in ['id', 'row_id']) {
    final value = row[key];
    if (value is int || value is String) result[key] = value;
  }
  final topMessageUid = _validMessageUid(row['message_uid']);
  if (topMessageUid != null) result['message_uid'] = topMessageUid;
  for (final key in ['_reply_turn', '_reply_admission']) {
    final value = row[key];
    if (value is String && value.isNotEmpty && value.length <= 256) {
      result[key] = value;
    }
  }
  final segment = row['_reply_segment'];
  if (segment is int && segment >= 0) result['_reply_segment'] = segment;
  if (row['_reply_streaming'] == true) result['_reply_streaming'] = true;
  if (row['_reply_sealed'] == true) result['_reply_sealed'] = true;
  final offset = row['_reply_offset'];
  if (offset is int && offset >= 0) result['_reply_offset'] = offset;
  for (final key in ['role', 'display_kind']) {
    final value = row[key];
    if (value is String && value.length <= 128) result[key] = value;
  }
  for (final key in ['hidden', '_todo_snapshot_synthetic']) {
    final value = row[key];
    if (value is bool) result[key] = value;
  }
  final timestamp = row['timestamp'];
  if (timestamp is num && timestamp.isFinite) result['timestamp'] = timestamp;
  for (final key in ['content', 'text', 'display_content']) {
    final value = _content(row[key]);
    final prepared = row['role'] == 'user'
        ? PreparedComposerMessage.fromContent(value)
        : null;
    if (prepared != null) {
      final display = PreparedComposerMessage(
        message: prepared.message,
        context: '',
        references: prepared.references,
        fileReferences: prepared.fileReferences,
        imageReferences: prepared.imageReferences,
      ).wireText;
      result[key] = value is List
          ? [
              {'type': 'text', 'text': display},
              ...value.whereType<Map>().where(
                (part) => {
                  'image_url',
                  'input_image',
                  'image',
                }.contains(part['type']),
              ),
            ]
          : display;
    } else if (value != null) {
      result[key] = value;
    }
  }
  // This marker identifies a received, client-owned reading receipt. It gives
  // no runtime authority and must survive the next authoritative history read.
  final review = row['_review_notice'];
  if (result['role'] == 'system' &&
      result['content'] is String &&
      (result['content'] as String).startsWith('review:') &&
      review is String &&
      review.isNotEmpty) {
    result['_review_notice'] = review;
  }
  final metadata = answerMessageDisplayMetadata(Map<String, dynamic>.from(row));
  final displayMetadata = <String, dynamic>{};
  final metadataMessageUid = _validMessageUid(metadata['message_uid']);
  if (metadataMessageUid != null) {
    displayMetadata['message_uid'] = metadataMessageUid;
  }
  final submission = metadata['submission_id'];
  if (result['role'] == 'user' &&
      submission is String &&
      submission.isNotEmpty &&
      submission.length <= 256) {
    displayMetadata['submission_id'] = submission;
  }
  final rawSubmissionIds = metadata['submission_ids'];
  if (result['role'] == 'user' && rawSubmissionIds is List) {
    final submissionIds = <String>[
      for (final item in rawSubmissionIds.take(64))
        if (item is String && item.isNotEmpty && item.length <= 256) item,
    ];
    if (submissionIds.isNotEmpty) {
      displayMetadata['submission_ids'] = submissionIds;
    }
  }
  if (result['role'] == 'user') {
    final replyTo = MessageReplyQuote.fromJson(metadata['reply_to']);
    if (replyTo != null) displayMetadata['reply_to'] = replyTo.toJson();
  }
  final typedAsk = metadata['typed_ask'];
  if (result['role'] == 'user' &&
      typedAsk is String &&
      typedAsk.trim().isNotEmpty) {
    final prepared = PreparedComposerMessage.parse(typedAsk);
    final projectedAsk = prepared == null
        ? typedAsk
        : PreparedComposerMessage(
            message: prepared.message,
            context: '',
            references: prepared.references,
            fileReferences: prepared.fileReferences,
            imageReferences: prepared.imageReferences,
          ).wireText;
    if (projectedAsk.length <= 65536) {
      displayMetadata['typed_ask'] = projectedAsk;
    }
  }
  final refused = metadata['content_refused'];
  if (result['display_kind'] == 'content_refused' && refused is Map) {
    final notice = refused['notice'];
    if (notice is String && notice.trim().isNotEmpty && notice.length <= 4096) {
      displayMetadata['content_refused'] = {'notice': notice};
    }
  }
  if (metadata['model_only'] case final bool modelOnly) {
    displayMetadata['model_only'] = modelOnly;
  }
  if (result['display_kind'] == TranscriptPluginCard.kind) {
    final card = TranscriptPluginCard.fromRow(row);
    final text = TranscriptPluginCard.displayText(metadata['display_text']);
    if (card != null) {
      displayMetadata.addAll(card.displayMetadata);
    } else if (text != null) {
      displayMetadata['display_text'] = text;
    }
  }
  if (const {
    'async_delegation_complete',
    'process_complete',
  }.contains(result['display_kind'])) {
    final display = metadata['display_text'];
    if (display is String && display.trim().isNotEmpty) {
      displayMetadata['display_text'] = display;
    }
  }
  if (result['display_kind'] == 'async_delegation_complete') {
    final count = metadata['task_count'];
    if (count is num &&
        count.isFinite &&
        count > 0 &&
        count <= 0x7fffffff &&
        count == count.round()) {
      displayMetadata['task_count'] = count.toInt();
    }
  }
  if (displayMetadata.isNotEmpty) result['display_metadata'] = displayMetadata;
  if (row['submitted_attachments'] is List) {
    result['submitted_attachments'] = [
      for (final attachment in readingSnapshotAttachments(
        row['submitted_attachments'],
      ))
        attachment.toReadingJson(),
    ];
  }
  if (result['role'] == 'tool') {
    if (row['content_truncated'] == true) result['content_truncated'] = true;
    for (final key in ['tool_call_id', 'tool_name', 'context', 'summary']) {
      final value = row[key];
      if (value is String && value.trim().isNotEmpty) result[key] = value;
    }
    final seconds = row['duration_s'];
    if (seconds is num && seconds.isFinite && seconds >= 0) {
      result['duration_s'] = seconds;
    }
    final args = row['args'];
    if (args is String) result['args'] = args;
    if (args is Map) result['args'] = jsonEncode(args);
    if (row['labels'] case final List labels) {
      result['labels'] = [
        for (final label in labels)
          if (label is Map &&
              label['text'] is String &&
              label['name'] is String)
            {
              'text': label['text'],
              'name': label['name'],
              if (label['preview'] is String) 'preview': label['preview'],
            },
      ];
    }
  }
  return result;
}

/// Restore the existing typed presentation list at the storage boundary. Neither
/// this list nor its names/references can acknowledge an upload or a decision.
List<UserMessageAttachment> readingSnapshotAttachments(Object? value) {
  if (value is! List) return [];
  return [
    for (final item in value.take(16))
      if (item is UserMessageAttachment && item.canCacheReadingMetadata)
        item
      else if (item is! UserMessageAttachment)
        ?UserMessageAttachment.fromReadingJson(item),
  ];
}

Object? _content(Object? value) {
  if (value is String) return value;
  if (value is Map) return _part(value);
  // A row can have a bounded list of content parts, but cannot carry an
  // arbitrary-depth nested document through a recognized display field.
  if (value is! List || value.length > 256) return null;
  final parts = <Object>[];
  for (final part in value) {
    if (part is String) {
      parts.add(part);
    } else if (part is Map) {
      final projected = _part(part);
      if (projected != null) parts.add(projected);
    }
  }
  return parts;
}

Map<String, dynamic>? _part(Map part) {
  final type = part['type'];
  if (type != null && (type is! String || type.length > 128)) return null;
  final result = <String, dynamic>{
    if (type is String) 'type': type,
    if (part['text'] is String) 'text': part['text'],
    if (const {'text', 'input_text', 'output_text'}.contains(type) &&
        part['content'] is String)
      'content': part['content'],
  };
  if (const {'image_url', 'input_image', 'image'}.contains(type)) {
    for (final key in ['name', 'url']) {
      if (part[key] is String) result[key] = part[key];
    }
    final image = part['image_url'];
    if (image is String) {
      result['image_url'] = image;
    } else if (image is Map && image['url'] is String) {
      result['image_url'] = {'url': image['url']};
    }
  }
  return result.isEmpty ? null : result;
}
