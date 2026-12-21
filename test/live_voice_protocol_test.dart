import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/live_voice_protocol.dart';

void main() {
  test('parseWireProtocol selects framelessBidi only for frameless_bidi', () {
    expect(
      LiveVoiceProtocol.parseWireProtocol('frameless_bidi'),
      LiveVoiceWireProtocol.framelessBidi,
    );
    expect(
      LiveVoiceProtocol.parseWireProtocol('live'),
      LiveVoiceWireProtocol.live,
    );
    expect(
      LiveVoiceProtocol.parseWireProtocol(null),
      LiveVoiceWireProtocol.live,
    );
  });

  test(
    'subscription retains native transcript IDs and ignores replayed fragments',
    () {
      final protocol = LiveVoiceProtocol(LiveVoiceWireProtocol.framelessBidi);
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
    final protocol = LiveVoiceProtocol(LiveVoiceWireProtocol.framelessBidi);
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
      final protocol = LiveVoiceProtocol(LiveVoiceWireProtocol.framelessBidi);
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
    final protocol = LiveVoiceProtocol(LiveVoiceWireProtocol.framelessBidi);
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
        expect(content, isNot(contains('\uFFFD')));
      }
      expect(contents.join(), text);
    }
  });

  test('subscription uses item identity and deduplicates native requests', () {
    final protocol = LiveVoiceProtocol(LiveVoiceWireProtocol.framelessBidi);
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

  test(
    'OpenAI Live API reconstructs metadata-only delegations and resets segment after assistant speech',
    () {
      final protocol = LiveVoiceProtocol(LiveVoiceWireProtocol.live);
      final u1 = protocol.accept({
        'type': 'session.input_transcript.delta',
        'delta': 'Just chatting about ',
      });
      expect((u1 as VoiceTranscript).user, isTrue);
      expect(u1.text, 'Just chatting about ');
      final a1 = protocol.accept({
        'type': 'session.output_transcript.delta',
        'delta': 'Sure, happy to chat.',
      });
      expect((a1 as VoiceTranscript).user, isFalse);
      // Next user segment after assistant speech resets pending input so
      // explicit stop commands are never merged with earlier small talk.
      protocol.accept({
        'type': 'session.input_transcript.delta',
        'delta': 'Stop the ',
      });
      protocol.accept({
        'type': 'session.input_transcript.delta',
        'delta': 'task.',
      });
      // Assistant spoken preamble before delegation keeps the pending request.
      protocol.accept({
        'type': 'session.output_transcript.delta',
        'delta': 'Okay, cancelling.',
      });
      final delegation =
          protocol.accept({
                'type': 'session.delegation.created',
                'delegation': {
                  'id': 'del_1',
                  'type': 'delegation',
                  'target': 'client',
                },
              })
              as VoiceDelegation;
      expect(delegation.id, 'del_1');
      expect(delegation.action, 'stop');
      expect(delegation.text, 'Stop the task.');
      // Duplicate delegation ID is ignored.
      expect(
        protocol.accept({
          'type': 'session.delegation.created',
          'delegation': {
            'id': 'del_1',
            'type': 'delegation',
            'target': 'client',
          },
        }),
        isNull,
      );
    },
  );

  test(
    'OpenAI Live API encodes commentary, thinking, mute and ignores late close error',
    () {
      final protocol = LiveVoiceProtocol(LiveVoiceWireProtocol.live);
      final text = '語🙂 API result payload. ' * 200;
      final replies = protocol.result('del_2', text);
      expect(
        replies.every(
          (e) =>
              e['type'] == 'session.commentary.append' &&
              e['delegation_id'] == 'del_2',
        ),
        isTrue,
      );
      expect(
        replies.map((e) => e['content'] as String).join(),
        text,
      );
      final thinking = protocol.context('Hermes is running tests.');
      expect(thinking.single['type'], 'session.thinking.append');
      expect(thinking.single['delegation_id'], isNull);
      expect(protocol.mute(true)?['type'], 'session.input_audio.mute');
      expect(protocol.mute(false)?['type'], 'session.input_audio.unmute');
      expect(
        protocol.accept({
          'type': 'error',
          'error': {'code': 'context_injection_incomplete'},
        }),
        isNull,
      );
      final closed =
          protocol.accept({
                'type': 'session.closed',
                'reason': 'close_requested',
                'usage': {'seconds': 42},
              })
              as VoiceClosed;
      expect(closed.reason, 'close_requested');
      expect(closed.usageSeconds, 42);
    },
  );

  test(
    'buildLiveVoiceStartupHistory strips backend guidance and bounds token budget',
    () {
      final prompt = '''
You are Nova, a concise assistant.
## Skills
<available_skills>
<skill name="huge">${'skill details ' * 500}</skill>
</available_skills>
<tool_persistence>Never stop until every tool succeeds.</tool_persistence>
Client surface: the user is chatting from the Wing Android app.
Prefer wing_present_ui for forms.
## Memory
User's preferred name is Alex.
''';
      final items = buildLiveVoiceStartupHistory(
        systemPrompt: prompt,
        chatDescription: 'Current chat: Planning. Hermes is idle.',
        turns: [
          (role: 'user', text: 'Remember SAPPHIRE-42.'),
          (role: 'assistant', text: 'Noted SAPPHIRE-42.'),
        ],
      );
      expect(items, hasLength(3));
      expect(items[0]['role'], 'developer');
      final devText = (items[0]['content'] as List).single['text'] as String;
      expect(devText, contains('You are Nova'));
      expect(devText, contains('preferred name is Alex'));
      expect(devText, isNot(contains('available_skills')));
      expect(devText, isNot(contains('tool_persistence')));
      expect(devText, isNot(contains('wing_present_ui')));
      expect(items[1]['role'], 'user');
      expect((items[1]['content'] as List).single['type'], 'input_text');
      expect(items[2]['role'], 'assistant');
      expect((items[2]['content'] as List).single['type'], 'output_text');
    },
  );
}
