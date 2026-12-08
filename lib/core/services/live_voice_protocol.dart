import 'dart:convert';

sealed class VoiceProtocolEvent {}

final class VoiceReady extends VoiceProtocolEvent {}

final class VoiceClosed extends VoiceProtocolEvent {
  VoiceClosed(this.reason);
  final String? reason;
}

final class VoiceCommandError extends VoiceProtocolEvent {}

final class VoiceTranscript extends VoiceProtocolEvent {
  VoiceTranscript(this.user, this.text, {this.complete = false, this.id});
  final bool user;
  final String text;
  final bool complete;
  final String? id;
}

final class VoiceDelegation extends VoiceProtocolEvent {
  VoiceDelegation(this.id, this.action, this.text);
  final String id;
  final String action;
  final String text;
}

/// The GPT-Live subscription data channel.
class LiveVoiceProtocol {
  final _seen = <String>{};
  final _transcripts = <String>{};

  VoiceProtocolEvent? accept(Map<String, dynamic> event) {
    final type = event['type'];
    if (type == 'session.started') return VoiceReady();
    if (type == 'error') return VoiceCommandError();
    if (type == 'session.closed' || type == 'session.error') {
      return VoiceClosed(
        event['reason'] is String ? event['reason'] as String : null,
      );
    }
    final item = event['item'];
    if (type == 'input_transcript.added' || type == 'output_transcript.added') {
      if (item is Map && item['text'] is String) {
        final id = item['id'] is String ? item['id'] as String : null;
        if (id != null && !_transcripts.add('$type:$id')) return null;
        return VoiceTranscript(
          type == 'input_transcript.added',
          item['text'] as String,
          id: id,
        );
      }
    }
    if (type == 'turn.done') {
      final turn = event['turn'];
      if (turn is Map && turn['transcript'] is String) {
        final id = turn['id'] is String ? turn['id'] as String : null;
        if (id != null && !_transcripts.add('$type:$id')) return null;
        return VoiceTranscript(
          turn['role'] == 'user',
          turn['transcript'] as String,
          complete: true,
          id: id,
        );
      }
    }
    if (type != 'delegation.created' ||
        item is! Map ||
        item['type'] != 'delegation' ||
        item['target'] != 'client' ||
        item['id'] is! String) {
      return null;
    }
    final id = item['id'] as String;
    if (!_seen.add(id)) return null;
    final content = item['content'];
    final raw = content is List
        ? content
              .whereType<Map>()
              .where((v) => v['type'] == 'input_text')
              .map((v) => v['text'])
              .whereType<String>()
              .join('\n')
        : '';
    return _request(id, raw.trim());
  }

  // Only a whole explicit command controls work. Quoted commands and JSON
  // remain requests for Hermes to interpret.
  static VoiceDelegation _request(String id, String text) {
    if (text.isEmpty || text.length > 32000) {
      return VoiceDelegation(id, 'invalid', '');
    }
    final command = text
        .toLowerCase()
        .replaceAll(RegExp(r'[.!?]+$'), '')
        .trim();
    final action = switch (command) {
      'stop the task' || 'stop working' || 'cancel the task' => 'stop',
      'task status' || 'how is the task going' => 'status',
      _ => 'request',
    };
    return VoiceDelegation(id, action, text);
  }

  List<Map<String, dynamic>> result(String id, String text) => [
    for (final chunk in _chunks(text))
      {
        'type': 'delegation.context.append',
        'delegation_item_id': id,
        'channel': 'speakable',
        'content': [
          {'type': 'input_text', 'text': chunk},
        ],
      },
  ];

  List<Map<String, dynamic>> context(String text, {bool speak = false}) => [
    for (final chunk in _chunks(text))
      {
        'type': 'session.context.append',
        'channel': speak ? 'speakable' : 'commentary',
        'content': [
          {'type': 'input_text', 'text': chunk},
        ],
      },
  ];

  // Appends have a 500-token ceiling. UTF-8 bytes conservatively bound tokens
  // and allow splitting at rune boundaries without losing text.
  static Iterable<String> _chunks(String text) sync* {
    var chunk = StringBuffer(), bytes = 0;
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune),
          size = utf8.encode(String.fromCharCode(rune)).length;
      if (bytes + size > 480) {
        yield chunk.toString();
        chunk = StringBuffer();
        bytes = 0;
      }
      chunk.write(char);
      bytes += size;
    }
    if (chunk.isNotEmpty) yield chunk.toString();
  }
}
