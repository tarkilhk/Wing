import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/live_voice_protocol.dart';

void main() {
  test(
    'subscription retains native transcript IDs and ignores replayed fragments',
    () {
      final protocol = LiveVoiceProtocol();
      final delta = {
        'type': 'output_transcript.added',
        'item': {'id': 'fragment', 'text': 'Hello'},
      };
      expect((protocol.accept(delta) as VoiceTranscript).id, 'fragment');
      expect(protocol.accept(delta), isNull);
      final done = {
        'type': 'turn.done',
        'turn': {'id': 'turn', 'role': 'assistant', 'transcript': 'Hello'},
      };
      final transcript = protocol.accept(done) as VoiceTranscript;
      expect(
        (transcript.id, transcript.complete, transcript.text),
        ('turn', true, 'Hello'),
      );
      expect(protocol.accept(done), isNull);
    },
  );

  test('subscription accepts the live provider plain-text delegation', () {
    final protocol = LiveVoiceProtocol();
    // Captured from the published plugin's live spoken calculation test.
    final request =
        protocol.accept({
              'type': 'delegation.created',
              'item': {
                'id': 'captured-delegation',
                'type': 'delegation',
                'content': [
                  {
                    'type': 'input_text',
                    'text':
                        'Ask Hermes to use its terminal tool to calculate one hundred and thirty-seven times twenty-nine and read me the result',
                  },
                ],
                'handoff_id': 'handoff_1',
                'target': 'client',
                'user_bidi_turn_id': 'captured-user-turn',
              },
              'offset_ms': 9600,
            })
            as VoiceDelegation;
    expect(request.action, 'request');
    expect(request.text, contains('terminal tool'));
  });
  test('subscription only treats whole explicit commands as work controls', () {
    for (final (text, action) in [
      ('Stop the task.', 'stop'),
      ('How is the task going?', 'status'),
      ('Explain what "stop the task" means', 'request'),
      ('Do not stop working', 'request'),
      ('{"action":"stop","text":"example"}', 'request'),
      ('', 'invalid'),
      ('x' * 32001, 'invalid'),
    ]) {
      final protocol = LiveVoiceProtocol();
      final request =
          protocol.accept({
                'type': 'delegation.created',
                'item': {
                  'id': 'item',
                  'type': 'delegation',
                  'target': 'client',
                  'content': [
                    {'type': 'input_text', 'text': text},
                  ],
                },
              })
              as VoiceDelegation;
      expect(request.action, action);
    }
  });
  test('subscription appends split losslessly below the token ceiling', () {
    final text = '語🙂 context with Hermes results. ' * 1000;
    final protocol = LiveVoiceProtocol();
    final result = protocol.result('d', text);
    final context = protocol.context(text);
    expect(
      result.every((event) => event['type'] == 'delegation.context.append'),
      isTrue,
    );
    expect(
      context.every((event) => event['type'] == 'session.context.append'),
      isTrue,
    );
    for (final events in [result, context]) {
      final contents = [
        for (final event in events)
          (event['content'] as List).single['text'] as String,
      ];
      for (final content in contents) {
        expect(utf8.encode(content).length, lessThanOrEqualTo(480));
        expect(content, isNot(contains('�')));
      }
      expect(contents.join(), text);
    }
  });
  test('subscription uses item identity and deduplicates native requests', () {
    final protocol = LiveVoiceProtocol();
    final event = {
      'type': 'delegation.created',
      'item': {
        'id': 'item',
        'handoff_id': 'other',
        'type': 'delegation',
        'target': 'client',
        'content': [
          {'type': 'input_text', 'text': 'stop'},
        ],
      },
    };
    final request = protocol.accept(event) as VoiceDelegation;
    expect(request.id, 'item');
    expect(request.action, 'request');
    expect(protocol.accept(event), isNull);
  });
}
