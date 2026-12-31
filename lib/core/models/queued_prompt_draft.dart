import 'attachment_draft.dart';
import 'composer_citation.dart';
import 'composer_reference.dart';
import 'reading_snapshot_message.dart';

const Object _sentinel = Object();

class QueuedPromptDraft {
  final String text;
  final String? voiceContext;
  final List<ComposerReference> references;
  final List<ComposerCitation> citations;
  final List<AttachmentDraft> attachments;
  final bool submissionUncertain;
  final String? submissionId;
  final Map<String, dynamic>? submissionPayload;
  final MessageReplyQuote? replyTo;

  QueuedPromptDraft({
    required this.text,
    this.voiceContext,
    Iterable<ComposerReference> references = const [],
    Iterable<ComposerCitation> citations = const [],
    Iterable<AttachmentDraft> attachments = const [],
    this.submissionUncertain = false,
    this.submissionId,
    this.submissionPayload,
    this.replyTo,
  }) : references = List.unmodifiable(references),
       citations = List.unmodifiable(citations),
       attachments = List.unmodifiable(attachments);

  QueuedPromptDraft copyWith({
    String? text,
    Object? voiceContext = _sentinel,
    Iterable<ComposerReference>? references,
    Iterable<ComposerCitation>? citations,
    Iterable<AttachmentDraft>? attachments,
    bool? submissionUncertain,
    Object? submissionId = _sentinel,
    Object? submissionPayload = _sentinel,
    Object? replyTo = _sentinel,
  }) => QueuedPromptDraft(
    text: text ?? this.text,
    voiceContext: identical(voiceContext, _sentinel)
        ? this.voiceContext
        : voiceContext as String?,
    references: references ?? this.references,
    citations: citations ?? this.citations,
    attachments: attachments ?? this.attachments,
    submissionUncertain: submissionUncertain ?? this.submissionUncertain,
    submissionId: identical(submissionId, _sentinel)
        ? this.submissionId
        : submissionId as String?,
    submissionPayload: identical(submissionPayload, _sentinel)
        ? this.submissionPayload
        : submissionPayload as Map<String, dynamic>?,
    replyTo: identical(replyTo, _sentinel)
        ? this.replyTo
        : replyTo as MessageReplyQuote?,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QueuedPromptDraft &&
          text == other.text &&
          voiceContext == other.voiceContext &&
          _referencesEqual(references, other.references) &&
          _listEqual(citations, other.citations) &&
          _listEqual(attachments, other.attachments) &&
          submissionUncertain == other.submissionUncertain &&
          submissionId == other.submissionId &&
          _jsonValueEqual(submissionPayload, other.submissionPayload) &&
          replyTo == other.replyTo;

  @override
  int get hashCode => Object.hash(
    text,
    voiceContext,
    Object.hashAll(
      references.map((r) => Object.hash(r.kind, r.token, r.target)),
    ),
    Object.hashAll(citations),
    Object.hashAll(attachments),
    submissionUncertain,
    submissionId,
    _jsonValueHash(submissionPayload),
    replyTo,
  );
}

bool _referencesEqual(List<ComposerReference> a, List<ComposerReference> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].kind != b[i].kind ||
        a[i].token != b[i].token ||
        a[i].target != b[i].target) {
      return false;
    }
  }
  return true;
}

bool _listEqual<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _jsonValueEqual(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) ||
          !_jsonValueEqual(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_jsonValueEqual(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

int _jsonValueHash(Object? value) {
  if (value is Map) {
    final keys = value.keys.toList()..sort((a, b) => '$a'.compareTo('$b'));
    return Object.hashAll([
      for (final key in keys) Object.hash(key, _jsonValueHash(value[key])),
    ]);
  }
  if (value is List) {
    return Object.hashAll(value.map(_jsonValueHash));
  }
  return value.hashCode;
}
