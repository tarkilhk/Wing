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

  test(
    'resolveLiveVoiceCapabilities derives model-driven video eligibility and excludes Nous',
    () {
      final sub11 = resolveLiveVoiceCapabilities({
        'auth': 'subscription',
        'source': 'ChatGPT subscription',
        'model': 'gpt-live-1.1-codex',
        'voice': 'cove',
      });
      expect(sub11.predictedLane, LiveVoiceLane.subscription);
      expect(sub11.model, 'gpt-live-1.1-codex');
      expect(sub11.offerVideo, isFalse);

      // Future Codex upgrade to gpt-live-1.2-codex becomes eligible automatically.
      final sub12 = resolveLiveVoiceCapabilities({
        'auth': 'subscription',
        'source': 'ChatGPT subscription',
        'model': 'gpt-live-1.2-codex',
        'voice': 'sol',
      });
      expect(sub12.predictedLane, LiveVoiceLane.subscription);
      expect(sub12.offerVideo, isTrue);

      final api11 = resolveLiveVoiceCapabilities({
        'auth': 'api_key',
        'source': 'OpenAI API key',
        'model': 'gpt-live-1.1',
        'voice': 'cedar',
      });
      expect(api11.predictedLane, LiveVoiceLane.apiKey);
      expect(api11.offerVideo, isFalse);

      final api12 = resolveLiveVoiceCapabilities({
        'auth': 'api_key',
        'source': 'voice.gpt_live.api_key',
        'model': 'gpt-live-1.2',
        'voice': 'aabha',
      });
      expect(api12.predictedLane, LiveVoiceLane.apiKey);
      expect(api12.offerVideo, isTrue);

      // Nous runs gpt-live-1.2 audio-only today; its gateway refuses video SDP.
      final nous12 = resolveLiveVoiceCapabilities({
        'auth': 'nous',
        'source': 'Nous subscription',
        'model': 'gpt-live-1.2',
        'voice': 'cedar',
      });
      expect(nous12.predictedLane, LiveVoiceLane.nous);
      expect(nous12.offerVideo, isFalse);

      // Falls back cleanly to credentials order when source is absent.
      final inferredAuto = resolveLiveVoiceCapabilities({
        'auth': 'auto',
        'credentials': {
          'subscription': false,
          'api_key': true,
          'nous': true,
        },
        'model': 'gpt-live-1.2',
      });
      expect(inferredAuto.predictedLane, LiveVoiceLane.apiKey);
      expect(inferredAuto.offerVideo, isTrue);
    },
  );

  test(
    'resolveLiveVoiceCallIdentity separates negotiated lane from preflight prediction',
    () {
      const subPreflight = LiveVoiceCapabilities(
        auth: 'auto',
        predictedLane: LiveVoiceLane.subscription,
        model: 'gpt-live-1.1-codex',
        offerVideo: false,
      );
      const apiPreflight = LiveVoiceCapabilities(
        auth: 'api_key',
        predictedLane: LiveVoiceLane.apiKey,
        model: 'gpt-live-1.2',
        offerVideo: true,
      );

      final subConnected = resolveLiveVoiceCallIdentity(
        response: {'ok': true, 'protocol': 'frameless_bidi'},
        preflight: subPreflight,
      );
      expect(subConnected.wire, LiveVoiceWireProtocol.framelessBidi);
      expect(subConnected.lane, LiveVoiceLane.subscription);
      expect(subConnected.model, 'gpt-live-1.1-codex');
      expect(subConnected.authFallbackFrom, isNull);

      final apiConnected = resolveLiveVoiceCallIdentity(
        response: {'ok': true, 'protocol': 'live'},
        preflight: apiPreflight,
      );
      expect(apiConnected.wire, LiveVoiceWireProtocol.live);
      expect(apiConnected.lane, LiveVoiceLane.apiKey);
      expect(apiConnected.model, 'gpt-live-1.2');

      // Fallback from subscription to API key must not misattribute the Codex model.
      final fallbackToApi = resolveLiveVoiceCallIdentity(
        response: {
          'ok': true,
          'auth_fallback': {
            'reason': 'quota',
            'from': 'subscription',
            'to': 'api_key',
          },
        },
        preflight: subPreflight,
      );
      expect(fallbackToApi.lane, LiveVoiceLane.apiKey);
      expect(fallbackToApi.authFallbackFrom, LiveVoiceLane.subscription);
      expect(fallbackToApi.model, isNull);

      // Fallback to Nous carries release_id and preserves unknown model when unspecified.
      final fallbackToNous = resolveLiveVoiceCallIdentity(
        response: {
          'ok': true,
          'release_id': 'olg_99',
          'auth_fallback': {
            'reason': 'refused',
            'from': 'api_key',
            'to': 'nous',
          },
        },
        preflight: apiPreflight,
      );
      expect(fallbackToNous.lane, LiveVoiceLane.nous);
      expect(fallbackToNous.authFallbackFrom, LiveVoiceLane.apiKey);
      expect(fallbackToNous.model, isNull);

      // Explicit response model is honored if Hermes includes it.
      final explicitModel = resolveLiveVoiceCallIdentity(
        response: {
          'ok': true,
          'model': 'gpt-live-1.2',
          'auth_fallback': {
            'reason': 'quota',
            'from': 'subscription',
            'to': 'api_key',
          },
        },
        preflight: subPreflight,
      );
      expect(explicitModel.lane, LiveVoiceLane.apiKey);
      expect(explicitModel.model, 'gpt-live-1.2');

      // Unexplained live response after subscription preflight stays unknown.
      final unexplained = resolveLiveVoiceCallIdentity(
        response: {'ok': true, 'protocol': 'live'},
        preflight: subPreflight,
      );
      expect(unexplained.lane, LiveVoiceLane.unknown);
      expect(unexplained.model, isNull);
    },
  );

  test(
    'session.closed parses rich provider usage and LiveVoiceCallStats computes API-only estimates',
    () {
      final protocol = LiveVoiceProtocol(LiveVoiceWireProtocol.live);
      final closed =
          protocol.accept({
                'type': 'session.closed',
                'reason': 'close_requested',
                'usage': {
                  'seconds': 125,
                  'active_seconds': 120,
                  'paused_seconds': 5,
                  'video_seconds': 60,
                },
              })
              as VoiceClosed;
      expect(closed.usageSeconds, 125);
      expect(closed.usage?.activeSeconds, 120);
      expect(closed.usage?.pausedSeconds, 5);
      expect(closed.usage?.videoSeconds, 60);

      const audioApi = LiveVoiceCallStats(
        lane: LiveVoiceLane.apiKey,
        model: 'gpt-live-1.2',
        elapsedSeconds: 120,
        videoSeconds: 0,
      );
      expect(audioApi.shortModelLabel, '1.2');
      expect(audioApi.audioOnlySeconds, 120);
      expect(audioApi.estimatedApiCostUsd, closeTo(0.10, 0.0001));
      expect(audioApi.formattedEstimatedCost, '~\$0.10');

      const blendedApi = LiveVoiceCallStats(
        lane: LiveVoiceLane.apiKey,
        model: 'gpt-live-1.2-2026-12-18',
        elapsedSeconds: 120,
        videoSeconds: 60,
      );
      expect(blendedApi.shortModelLabel, '1.2');
      expect(blendedApi.audioOnlySeconds, 60);
      expect(blendedApi.estimatedApiCostUsd, closeTo(0.12, 0.0001));
      expect(blendedApi.formattedEstimatedCost, '~\$0.12');

      for (final lane in [
        LiveVoiceLane.subscription,
        LiveVoiceLane.nous,
        LiveVoiceLane.unknown,
      ]) {
        final nonApi = LiveVoiceCallStats(
          lane: lane,
          model: 'gpt-live-1.2',
          elapsedSeconds: 120,
          videoSeconds: 30,
        );
        expect(nonApi.estimatedApiCostUsd, isNull);
        expect(nonApi.formattedEstimatedCost, isNull);
      }
    },
  );

  test(
    'sdpAnswerAcceptsVideo requires active non-zero m=video accepting input with H264',
    () {
      expect(sdpAnswerAcceptsVideo('v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'), isFalse);

      expect(
        sdpAnswerAcceptsVideo(
          'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'a=sendrecv\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:102 H264/90000\r\n',
        ),
        isTrue,
      );

      // Rejected video port (0)
      expect(
        sdpAnswerAcceptsVideo(
          'v=0\r\n'
          'm=video 0 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:102 H264/90000\r\n',
        ),
        isFalse,
      );

      // Inactive or sendonly video direction
      expect(
        sdpAnswerAcceptsVideo(
          'v=0\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=inactive\r\n'
          'a=rtpmap:102 H264/90000\r\n',
        ),
        isFalse,
      );
      expect(
        sdpAnswerAcceptsVideo(
          'v=0\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=sendonly\r\n'
          'a=rtpmap:102 H264/90000\r\n',
        ),
        isFalse,
      );

      // VP8 only (missing H.264)
      expect(
        sdpAnswerAcceptsVideo(
          'v=0\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:96 VP8/90000\r\n',
        ),
        isFalse,
      );

      // Session-level inactive direction applies unless overridden on m=video.
      expect(
        sdpAnswerAcceptsVideo(
          'v=0\r\n'
          'a=inactive\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=rtpmap:102 H264/90000\r\n',
        ),
        isFalse,
      );
      expect(
        sdpAnswerAcceptsVideo(
          'v=0\r\n'
          'a=inactive\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:102 H264/90000\r\n',
        ),
        isTrue,
      );

      // H.264 rtpmap for a payload type not listed in m=video formats is rejected.
      expect(
        sdpAnswerAcceptsVideo(
          'v=0\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:96 VP8/90000\r\n'
          'a=rtpmap:102 H264/90000\r\n',
        ),
        isFalse,
      );
    },
  );

  test(
    'isVideoOfferRejection requires video/SDP evidence and excludes unrelated 400/502s',
    () {
      expect(isVideoOfferRejection(400, 'Unsupported video track in SDP'), isTrue);
      expect(isVideoOfferRejection(400, null), isFalse);
      expect(isVideoOfferRejection(400, 'Invalid startup history payload'), isFalse);
      expect(
        isVideoOfferRejection(502, 'Nous gateway refuses video offers'),
        isTrue,
      );
      expect(
        isVideoOfferRejection(502, {'message': 'failed to parse SDP'}),
        isTrue,
      );
      expect(
        isVideoOfferRejection(502, {
          'kind': 'api_key_rejected',
          'message': 'video key invalid',
        }),
        isFalse,
      );
      expect(isVideoOfferRejection(502, 'upstream provider error'), isFalse);
      expect(isVideoOfferRejection(401, 'video'), isFalse);
      expect(isVideoOfferRejection(403, 'Session access denied'), isFalse);
      expect(isVideoOfferRejection(429, 'rate limited'), isFalse);
      expect(isVideoOfferRejection(503, 'missing credentials'), isFalse);
    },
  );
}
