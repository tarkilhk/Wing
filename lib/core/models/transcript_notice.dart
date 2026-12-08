import 'answer_versions.dart';
import 'email_draft.dart';
import 'interactive_answer.dart';
import 'user_message_delivery.dart';

/// A committed stock plugin card carries the same identity live and in history.
/// Only recognized Wing directives can create a native interactive control.
final class TranscriptPluginCard {
  const TranscriptPluginCard._(
    this.identity,
    this.text,
    this.emailDraft,
    this.answerId,
  );

  static const kind = 'plugin_card';
  static const _emailDirective = 'wing-email-draft';
  static final _pluginPattern = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._/@:-]{0,127}$',
  );
  static final _cardPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  final (String, String) identity;
  final String text;
  final EmailDraftReference? emailDraft;
  final String? answerId;

  static String? displayText(Object? value) =>
      value is String &&
          value.length <= 4000 &&
          value.runes.length <= 2000 &&
          value.trim().isNotEmpty
      ? value
      : null;

  static TranscriptPluginCard? fromRow(Map row) {
    if (row['role'] != 'user' || row['display_kind'] != kind) return null;
    final metadata = row['display_metadata'];
    return metadata is Map
        ? _fromWire(metadata['plugin_card'], metadata['display_text'])
        : null;
  }

  static TranscriptPluginCard? fromEvent(Map<String, dynamic> data) =>
      _fromWire(data, data['text']);

  static TranscriptPluginCard? _fromWire(Object? descriptor, Object? display) {
    final text = displayText(display);
    if (text == null || descriptor is! Map) return null;
    final plugin = descriptor['plugin_id'], id = descriptor['card_id'];
    if (plugin is! String ||
        plugin.length > 128 ||
        !_pluginPattern.hasMatch(plugin) ||
        id is! String ||
        id.length > 64 ||
        !_cardPattern.hasMatch(id)) {
      return null;
    }
    EmailDraftReference? draft;
    if (descriptor['directive'] case {
      'name': _emailDirective,
      'attrs': final Map attributes,
    } when plugin == 'wing') {
      final candidate = EmailDraftReference.fromCardAttributes(attributes);
      if (candidate != null && id == '${candidate.id}-v${candidate.version}') {
        draft = candidate;
      }
    }
    final directive = descriptor['directive'];
    final answer =
        plugin == 'wing' &&
            directive is Map &&
            directive['name'] == 'wing-interactive-answer'
        ? interactiveAnswerId(directive['attrs'], id)
        : null;
    return TranscriptPluginCard._((plugin, id), text, draft, answer);
  }

  Map<String, dynamic> get displayMetadata => {
    'display_text': text,
    'plugin_card': {
      'plugin_id': identity.$1,
      'card_id': identity.$2,
      if (answerId case final id?)
        'directive': {
          'name': 'wing-interactive-answer',
          'attrs': {'id': id},
        },
      if (emailDraft case final draft?)
        'directive': {
          'name': _emailDirective,
          'attrs': {'id': draft.id, 'version': draft.version.toString()},
        },
    },
  };
}

/// Hermes display kinds distinguish timeline events and display-only prompts.
/// Keep this projection separate from the stored history and its row IDs.
String? transcriptNoticeKind(Map<String, dynamic> message) {
  final kind = message['display_kind'];
  return kind is String && _noticeKinds.contains(kind)
      ? kind
      : transcriptUserDelivery(message)?.kind;
}

UserMessageDelivery? transcriptUserDelivery(Map<String, dynamic> message) =>
    answerMessageDisplayRole(message) == 'user' &&
        !_noticeKinds.contains(message['display_kind'])
    ? userMessageDelivery(answerMessageDisplayText(message))
    : null;

const _noticeKinds = {
  TranscriptPluginCard.kind,
  'content_refused',
  'async_delegation_complete',
  'process_complete',
  'model_switch',
  'auto_continue',
  'personality_switch',
};

/// The current stock live completion carries a code, not the stored notice.
bool isContentRefusedCompletion(Map<String, dynamic> completion) =>
    completion['failure_reason'] == 'content_policy_blocked' ||
    completion['error_surface'] is Map &&
        completion['error_surface']['code'] == 'content_policy_blocked';

const liveContentRefusedNotice =
    'This message was refused by the model’s safety filter. Try a different query.';

/// A refused row is display-only even when its optional notice is malformed.
String? contentRefusedNotice(Map<String, dynamic> message) {
  if (message['display_kind'] != 'content_refused') return null;
  final refused = answerMessageDisplayMetadata(message)['content_refused'];
  final notice = refused is Map ? refused['notice'] : null;
  return notice is String && notice.trim().isNotEmpty
      ? notice
      : 'Message refused';
}

String? transcriptNoticeText(Map<String, dynamic> message) {
  switch (transcriptNoticeKind(message)) {
    case TranscriptPluginCard.kind:
      return TranscriptPluginCard.displayText(
            answerMessageDisplayMetadata(message)['display_text'],
          ) ??
          '';
    case 'content_refused':
      return contentRefusedNotice(message);
    case 'model_switch':
      return 'Model changed';
    case 'auto_continue':
      return 'Resumed interrupted turn';
    case 'personality_switch':
      return 'Personality changed';
    case 'async_delegation_complete':
      final metadata = answerMessageDisplayMetadata(message);
      final display = metadata['display_text'];
      if (display is String && display.trim().isNotEmpty) return display.trim();
      final count = metadata['task_count'];
      return count is num &&
              count.isFinite &&
              count > 0 &&
              count == count.round()
          ? '${count.toInt()} background agent${count == 1 ? '' : 's'} finished'
          : 'Background agent work finished';
    case 'process_complete':
      final process = processCompletionDelivery(answerMessageText(message));
      if (process?.botDelivery == true) return process!.headline;
      final display = answerMessageDisplayMetadata(message)['display_text'];
      return display is String && display.trim().isNotEmpty
          ? display.trim()
          : 'Background process finished';
    default:
      return transcriptUserDelivery(message)?.headline;
  }
}

/// Desktop exposes result bodies on demand, never the model-facing preamble,
/// task goals, or full-transcript footer. Malformed envelopes fail closed.
String? transcriptNoticeResult(Map<String, dynamic> message) {
  if (message['display_kind'] == 'content_refused') {
    return answerMessageDisplayText(message);
  }
  final delivery = transcriptUserDelivery(message);
  if (delivery != null) return delivery.detail.isEmpty ? null : delivery.detail;
  if (transcriptNoticeKind(message) == 'process_complete') {
    final result = processCompletionDelivery(
      answerMessageText(message),
    )?.detail;
    return result == null || result.isEmpty ? null : result;
  }
  if (transcriptNoticeKind(message) != 'async_delegation_complete') return null;
  final raw = answerMessageText(message);
  final text =
      (raw.isNotEmpty
              ? raw
              : answerMessageText({
                  'content': message['display_content'] ?? message['text'],
                }))
          .trimLeft();
  var bodies = [text];
  if (text.startsWith('[ASYNC DELEGATION')) {
    if (text.startsWith('[ASYNC DELEGATION BATCH COMPLETE')) {
      bodies = text.split(_taskBoundary).skip(1).toList();
    } else {
      final result = _resultBoundary.firstMatch(text);
      bodies = result == null ? [] : [text.substring(result.end)];
    }
  }
  final result = bodies
      .map((body) {
        final output = body.startsWith('Cron job ')
            ? _jobOutputBoundary.firstMatch(body)
            : null;
        return (output == null ? body : body.substring(output.end))
            .replaceFirst(_transcriptFooter, '')
            .trim();
      })
      .where((body) => body.isNotEmpty)
      .join('\n\n');
  return result.isEmpty ? null : result;
}

final _taskBoundary = RegExp(
  r'^--- [✓✗⚠] TASK \d+/\d+(?:: [\s\S]*?)? {2}\(status=[^\n]*\) ---\r?\n',
  multiLine: true,
);
final _resultBoundary = RegExp(
  r'^--- (?:RESULT|ERROR) ---\r?\n',
  multiLine: true,
);
final _jobOutputBoundary = RegExp(r'^--- JOB OUTPUT ---\r?\n', multiLine: true);
final _transcriptFooter = RegExp(
  r'\r?\nFull live transcript \(complete tool/assistant trace\): [^\n]*\n*$',
);
