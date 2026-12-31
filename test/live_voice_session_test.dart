import 'dart:convert';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/live_voice_session.dart';
import 'package:wing/core/models/transcript_timeline.dart';

import 'support/live_voice_fixture.dart';

class _RecordingVoiceChat extends VoiceChatFixture {
  _RecordingVoiceChat({super.protocol});
  final voiceContexts = <String>[];

  @override
  Future<String> delegate(
    String action,
    String text, {
    String voiceContext = '',
    required String delegationId,
  }) {
    voiceContexts.add(voiceContext);
    return super.delegate(
      action,
      text,
      voiceContext: voiceContext,
      delegationId: delegationId,
    );
  }
}

void main() {
  late VoiceChatFixture chat;
  late VoiceTransportFixture transport;
  late VoiceBackgroundFixture background;
  late LiveVoiceSession voice;
  setUp(() {
    chat = VoiceChatFixture();
    transport = VoiceTransportFixture();
    background = VoiceBackgroundFixture();
    voice = LiveVoiceSession(
      createTransport: () => transport,
      background: background,
    );
  });
  tearDown(() async {
    await voice.end();
    voice.dispose();
    chat.dispose();
  });

  test('speech is retained once, scoped and never submitted as work', () async {
    await voice.start(chat);
    final key = chat.key;
    void speech(String type, String id, String text) => transport.event({
      'type': type,
      'item': {'id': id, 'text': text},
    });
    void done(String id, String role, String text) => transport.event({
      'type': 'turn.done',
      'turn': {'id': id, 'role': role, 'transcript': text},
    });
    speech('input_transcript.added', 'u1', 'What is my full name?');
    speech('input_transcript.added', 'u1', 'What is my full name?');
    final originalId = voice.transcript(key).single.id;
    done('user1', 'user', 'My name?');
    done('user1', 'user', 'My name?');
    speech('output_transcript.added', 'a1', 'Your name is Alex.');
    done('answer1', 'assistant', 'Alex.');
    done('answer1', 'assistant', 'Alex.');
    done('user2', 'user', 'My name?');
    expect(voice.transcript(key).map((t) => t.text), [
      'What is my full name?',
      'Your name is Alex.',
      'My name?',
    ]);
    expect(voice.transcript(key).first.id, originalId);
    expect(voice.transcript(key).map((t) => t.id).toSet(), hasLength(3));
    expect(chat.calls, isEmpty);
    final oldEvent = transport.event;
    await voice.end();
    oldEvent({
      'type': 'turn.done',
      'turn': {'id': 'late', 'role': 'assistant', 'transcript': 'Late'},
    });
    expect(voice.transcript(key), hasLength(3));
    final other = VoiceChatFixture(profile: 'other');
    await voice.start(other);
    expect(voice.transcript(other.key), isEmpty);
    expect(voice.transcript(key), hasLength(3));
    await voice.end();
    other.dispose();
    final again = VoiceChatFixture();
    await voice.start(again);
    done('user1', 'user', 'Another call');
    expect(voice.transcript(key).map((t) => t.text), [
      'What is my full name?',
      'Your name is Alex.',
      'My name?',
      'Another call',
    ]);
    await voice.end();
    again.dispose();
  });

  test('disconnect completes pending speech from both speakers', () async {
    await voice.start(chat);
    transport.event({
      'type': 'input_transcript.added',
      'item': {'id': 'user', 'text': 'Hello there'},
    });
    transport.event({
      'type': 'output_transcript.added',
      'item': {'id': 'answer', 'text': 'Hi'},
    });
    expect(voice.transcript(chat.key).map((turn) => turn.text), [
      'Hello there',
      'Hi',
    ]);
    expect(voice.transcript(chat.key).every((turn) => !turn.complete), isTrue);
    transport.disconnected();
    await settleVoice();
    expect(voice.transcript(chat.key).every((turn) => turn.complete), isTrue);
    expect(chat.calls, isEmpty);
  });

  test(
    'local speech projection preserves saved rows and command authority',
    () async {
      await voice.start(chat);
      transport.event({
        'type': 'turn.done',
        'turn': {'id': 'u', 'role': 'user', 'transcript': 'Read this'},
      });
      final before = DateTime.now().subtract(const Duration(days: 1));
      final after = DateTime.now().add(const Duration(days: 1));
      final rows = [
        {
          'id': 1,
          'role': 'user',
          'content': 'Earlier',
          'timestamp': before.millisecondsSinceEpoch / 1000,
        },
        {
          'id': 2,
          'role': 'assistant',
          'content': 'Hermes result',
          'timestamp': after.millisecondsSinceEpoch / 1000,
        },
      ];
      final native = TranscriptTimeline.project(
        rows,
        presentationId: (row) => row['id']!,
      );
      final merged = native.withVoiceTurns(voice.transcript(chat.key));
      expect(merged.entries.map((e) => e.message.text), [
        'Earlier',
        'Read this',
        'Hermes result',
      ]);
      expect(rows, hasLength(2));
      expect(merged.entries.first, same(native.entries.first));
      expect(merged.entries.last, same(native.entries.last));
      final speech = merged.entries[1];
      expect(speech.sourceIndex, -1);
      expect(speech.savedMessageId, isNull);
      expect(speech.editablePrompt, isFalse);
      expect(speech.branchAnswer, isFalse);
      expect(speech.message.copyText, 'Read this');
    },
  );

  test('startup context cannot delegate work before new user speech', () async {
    await voice.start(chat);
    transport.event({
      'type': 'delegation.created',
      'item': {
        'id': 'historical-work',
        'type': 'delegation',
        'target': 'client',
        'content': [
          {'type': 'input_text', 'text': 'Repeat the old tool call'},
        ],
      },
    });
    await settleVoice();
    expect(chat.calls, isEmpty);
    expect(jsonEncode(transport.sent), contains('Wait for the user to speak'));
    transport.delegate('new-request', 'Now calculate it');
    await settleVoice();
    expect(chat.calls, ['request:Now calculate it']);
  });

  test(
    'failed result delivery is visible and leaves Hermes work alone',
    () async {
      await voice.start(chat);
      await settleVoice();
      transport.failSend = true;
      chat.completeReply('new', 'Completed task');
      await settleVoice();
      expect(voice.active, isFalse);
      expect(voice.error, contains('could not send'));
      expect(chat.calls, isEmpty);
    },
  );

  test('ordinary provider closure does not claim an account limit', () async {
    await voice.start(chat);
    transport.event({'type': 'session.closed', 'reason': 'connection_lost'});
    await settleVoice();
    expect(voice.active, isFalse);
    expect(voice.error, contains('connection'));
    expect(voice.error, isNot(contains('limits')));
  });

  test('rejected provider command does not terminate a healthy call', () async {
    await voice.start(chat);
    transport.event({
      'type': 'error',
      'error': {
        'type': 'invalid_request_error',
        'code': 'invalid_value',
        'message': 'private provider content',
      },
    });
    await settleVoice();
    expect(voice.phase, LiveVoicePhase.listening);
    expect(voice.active, isTrue);
    expect(transport.closed, isFalse);
    expect(voice.error, isNot(contains('private')));
    expect(voice.error, contains('rejected'));
  });

  test(
    'mute uses the local audio transport without a provider update',
    () async {
      await voice.start(chat);
      await settleVoice();
      final updates = transport.sent.length;
      await voice.toggleMute();
      expect(transport.isMuted, isTrue);
      expect(voice.muted, isTrue);
      expect(transport.sent, hasLength(updates));
    },
  );

  test(
    'connecting is visible before audio preparation and End fences it',
    () async {
      final preparation = Completer<void>();
      final start = voice.start(chat, prepare: () => preparation.future);
      expect(voice.phase, LiveVoicePhase.connecting);
      final end = voice.end();
      preparation.complete();
      await Future.wait([start, end]);
      expect(voice.active, isFalse);
      expect(transport.answers, 0);
      expect(background.running, isFalse);
    },
  );

  test(
    'End releases audio and revokes chat before delayed negotiation returns',
    () async {
      chat.negotiation = Completer();
      final start = voice.start(chat);
      await settleVoice();
      final end = voice.end();
      await settleVoice();
      expect(transport.closed, isTrue);
      expect(chat.released, isTrue);
      expect(voice.phase, LiveVoicePhase.ending);
      chat.negotiation!.complete({
        'ok': true,
        'protocol': 'frameless_bidi',
        'transport': {'type': 'webrtc', 'sdp': 'late'},
      });
      await Future.wait([start, end]);
      expect(transport.answers, 0);
      expect(background.running, isFalse);
      expect(voice.active, isFalse);
      expect(chat.calls, isEmpty);
    },
  );
  test(
    'late microphone acquisition cannot start background or negotiate',
    () async {
      transport.opening = Completer();
      final start = voice.start(chat);
      await settleVoice();
      final end = voice.end();
      transport.opening!.complete('late offer');
      await Future.wait([start, end]);
      expect(transport.closed, isTrue);
      expect(background.running, isFalse);
      expect(transport.answers, 0);
    },
  );
  test(
    'delegates native text once, rejects empty requests, and ignores stale events',
    () async {
      await voice.start(chat);
      transport.delegate('one', 'Build it');
      transport.delegate('one', 'Build it');
      transport.delegate('bad', '');
      await settleVoice();
      expect(chat.calls, ['request:Build it']);
      await voice.end();
      transport.delegate('late', 'Stop');
      await settleVoice();
      expect(chat.calls, ['request:Build it']);
    },
  );
  test(
    'barge-in and End leave accepted work alive; explicit stop is separate',
    () async {
      await voice.start(chat);
      transport.delegate('one', 'Long task');
      transport.event({
        'type': 'input_transcript.added',
        'item': {'text': 'How is it going?'},
      });
      await settleVoice();
      expect(chat.calls, ['request:Long task']);
      transport.delegate('two', 'Stop the task');
      await settleVoice();
      expect(chat.calls, ['request:Long task', 'stop:Stop the task']);
      await voice.end();
      expect(chat.calls.length, 2);
    },
  );
  test(
    'late task result after End cannot speak into a subsequent call',
    () async {
      chat.delegation = Completer();
      await voice.start(chat);
      transport.delegate('one', 'Work');
      await settleVoice();
      await voice.end();
      final second = VoiceChatFixture();
      await voice.start(second);
      chat.delegation!.complete('Old result');
      await settleVoice();
      expect(
        transport.sent.where((e) => e['type'] == 'delegation.context.append'),
        isEmpty,
      );
      await voice.end();
      second.dispose();
    },
  );
  test(
    'initial history is context; new completed reply is delivered once',
    () async {
      chat.replies['old'] = 'Past result';
      await voice.start(chat);
      chat.completeReply('new', 'Task finished');
      chat.completeReply('new', 'Task finished');
      await settleVoice();
      final spoken = transport.sent
          .where((e) => e['channel'] == 'speakable')
          .toList();
      expect(spoken.length, 1);
      expect(jsonEncode(spoken.single), contains('Task finished'));
      expect(jsonEncode(spoken.single), isNot(contains('Past result')));
    },
  );
  test(
    'short final transcript does not truncate speech and notification can mute/end',
    () async {
      await voice.start(chat);
      transport.event({
        'type': 'output_transcript.added',
        'item': {'text': 'The complete spoken result'},
      });
      transport.event({
        'type': 'turn.done',
        'turn': {'role': 'assistant', 'transcript': 'result'},
      });
      expect(
        voice.transcript(chat.key).single.text,
        'The complete spoken result',
      );
      expect(voice.caption, 'The complete spoken result');
      expect(voice.connectedAt, isNotNull);
      background.action('mute');
      await settleVoice();
      expect(transport.isMuted, isTrue);
      background.action('end');
      await settleVoice();
      expect(voice.active, isFalse);
    },
  );
  test(
    'failed negotiation settles as visible failure with resources released',
    () async {
      chat.negotiation = Completer();
      final start = voice.start(chat);
      await settleVoice();
      chat.negotiation!.completeError(StateError('private token detail'));
      await start;
      await settleVoice();
      expect(voice.phase, LiveVoicePhase.failed);
      expect(voice.error, isNot(contains('private token')));
      expect(transport.closed, isTrue);
      expect(background.running, isFalse);
      expect(chat.released, isTrue);
    },
  );

  test(
    'OpenAI Live API session holds idle thinking notes, reconstructs delegations, signals mute and releases Nous session IDs',
    () async {
      final apiChat = VoiceChatFixture(
        protocol: 'live',
        greeting: 'Hey, what can I do?',
        releaseId: 'olg_123',
        authFallback: {
          'reason': 'quota',
          'from': 'subscription',
          'to': 'api_key',
        },
      );
      addTearDown(apiChat.dispose);
      await voice.start(apiChat);
      await settleVoice();
      expect(voice.notice, contains('OpenAI API key'));
      // Greeting is spoken on start; idle thinking note is held until user speaks.
      expect(
        transport.sent.where((e) => e['type'] == 'session.thinking.append'),
        isEmpty,
      );
      expect(
        transport.sent.where((e) => e['type'] == 'session.commentary.append'),
        hasLength(1),
      );
      transport.delegate('api-del', 'Check the weather', api: true);
      await settleVoice();
      expect(
        transport.sent.where((e) => e['type'] == 'session.thinking.append'),
        hasLength(1),
      );
      expect(apiChat.calls, ['request:Check the weather']);
      await voice.toggleMute();
      await settleVoice();
      expect(
        transport.sent.where((e) => e['type'] == 'session.input_audio.mute'),
        hasLength(1),
      );
      await voice.toggleMute();
      await settleVoice();
      expect(
        transport.sent.where((e) => e['type'] == 'session.input_audio.unmute'),
        hasLength(1),
      );
      await voice.end();
      expect(apiChat.releasedSessions, ['olg_123']);
    },
  );

  test(
    'hanging up during delayed negotiation still releases returned release_id',
    () async {
      chat.negotiation = Completer();
      final start = voice.start(chat);
      await settleVoice();
      final end = voice.end();
      await settleVoice();
      chat.negotiation!.complete({
        'ok': true,
        'release_id': 'olg_late',
        'transport': {'type': 'webrtc', 'sdp': 'late'},
      });
      await Future.wait([start, end]);
      expect(chat.releasedSessions, ['olg_late']);
    },
  );

  test(
    'Live API flushes speaker buffers on speaker switch and before delegation without concatenation',
    () async {
      final apiChat = _RecordingVoiceChat(protocol: 'live');
      addTearDown(apiChat.dispose);
      await voice.start(apiChat);
      await settleVoice();

      // Turn 1: user -> voice
      transport.event({'type': 'session.input_transcript.delta', 'delta': 'Hello '});
      transport.event({'type': 'session.input_transcript.delta', 'delta': 'Hermes'});
      transport.event({'type': 'session.output_transcript.delta', 'delta': 'Hi '});
      transport.event({'type': 'session.output_transcript.delta', 'delta': 'there'});

      // Turn 2: user -> voice
      transport.event({
        'type': 'session.input_transcript.delta',
        'delta': 'Check my calendar',
      });
      transport.event({
        'type': 'session.output_transcript.delta',
        'delta': 'Checking now',
      });

      // Turn 3: user -> delegate
      transport.event({
        'type': 'session.input_transcript.delta',
        'delta': 'Also check email',
      });
      transport.event({
        'type': 'session.delegation.created',
        'delegation': {'id': 'del-1', 'type': 'delegation', 'target': 'client'},
      });
      await settleVoice();

      expect(apiChat.voiceContexts, hasLength(1));
      expect(apiChat.voiceContexts.single.split('\n'), [
        'User: Hello Hermes',
        'Voice: Hi there',
        'User: Check my calendar',
        'Voice: Checking now',
        'User: Also check email',
      ]);

      // Subsequent user turn + delegation must not concatenate onto Turn 3.
      transport.event({
        'type': 'session.output_transcript.delta',
        'delta': 'On it',
      });
      transport.event({
        'type': 'session.input_transcript.delta',
        'delta': 'Send the draft',
      });
      transport.event({
        'type': 'session.delegation.created',
        'delegation': {'id': 'del-2', 'type': 'delegation', 'target': 'client'},
      });
      await settleVoice();

      expect(apiChat.voiceContexts, hasLength(2));
      expect(apiChat.voiceContexts.last.split('\n'), [
        'User: Hello Hermes',
        'Voice: Hi there',
        'User: Check my calendar',
        'Voice: Checking now',
        'User: Also check email',
        'Voice: On it',
        'User: Send the draft',
      ]);
    },
  );

  test(
    'frameless_bidi voiceContext keeps distinct lines without duplicating completed turns',
    () async {
      final bidiChat = _RecordingVoiceChat(protocol: 'frameless_bidi');
      addTearDown(bidiChat.dispose);
      await voice.start(bidiChat);
      await settleVoice();

      transport.event({
        'type': 'input_transcript.added',
        'item': {'id': 'u1', 'text': 'First question'},
      });
      transport.event({
        'type': 'turn.done',
        'turn': {'id': 'tu1', 'role': 'user', 'transcript': 'First question'},
      });
      transport.event({
        'type': 'output_transcript.added',
        'item': {'id': 'a1', 'text': 'First answer'},
      });
      transport.event({
        'type': 'turn.done',
        'turn': {'id': 'ta1', 'role': 'assistant', 'transcript': 'First answer'},
      });
      transport.delegate('d1', 'Run the report');
      await settleVoice();

      expect(bidiChat.voiceContexts, hasLength(1));
      expect(bidiChat.voiceContexts.single.split('\n'), [
        'User: First question',
        'Voice: First answer',
        'User: Run the report',
      ]);
    },
  );

  test(
    'preflight failure stops before opening audio transport or background service',
    () async {
      chat.preflightGate = Completer<LiveVoiceCapabilities>();
      final start = voice.start(chat);
      await settleVoice();
      chat.preflightGate!.completeError(
        const LiveVoiceStartException(
          'GPT-Live is set to OpenAI API key in this profile.',
        ),
      );
      await start;
      await settleVoice();
      expect(voice.phase, LiveVoicePhase.failed);
      expect(voice.error, contains('OpenAI API key'));
      expect(transport.opened, isFalse);
      expect(background.running, isFalse);
      expect(voice.capabilities, isNull);
      expect(voice.identity, isNull);
    },
  );

  test(
    'End during held preflight prevents transport open and negotiation',
    () async {
      chat.preflightGate = Completer<LiveVoiceCapabilities>();
      final start = voice.start(chat);
      await settleVoice();
      final end = voice.end();
      chat.preflightGate!.complete(
        const LiveVoiceCapabilities(
          auth: 'api_key',
          predictedLane: LiveVoiceLane.apiKey,
          model: 'gpt-live-1.2',
          offerVideo: true,
        ),
      );
      await Future.wait([start, end]);
      expect(transport.opened, isFalse);
      expect(background.running, isFalse);
      expect(voice.active, isFalse);
      expect(voice.capabilities, isNull);
      expect(voice.identity, isNull);
    },
  );

  test(
    'session exposes preflight capabilities and resolved call identity until End',
    () async {
      final apiChat = VoiceChatFixture(
        protocol: 'live',
        capabilities: const LiveVoiceCapabilities(
          auth: 'api_key',
          predictedLane: LiveVoiceLane.apiKey,
          model: 'gpt-live-1.2',
          voice: 'aabha',
          source: 'OpenAI API key',
          offerVideo: true,
        ),
      );
      addTearDown(apiChat.dispose);
      await voice.start(apiChat);
      await settleVoice();
      expect(voice.capabilities?.model, 'gpt-live-1.2');
      expect(voice.capabilities?.offerVideo, isTrue);
      expect(voice.identity?.lane, LiveVoiceLane.apiKey);
      expect(voice.identity?.model, 'gpt-live-1.2');
      expect(voice.identity?.wire, LiveVoiceWireProtocol.live);
      expect(voice.stats?.lane, LiveVoiceLane.apiKey);
      expect(voice.stats?.model, 'gpt-live-1.2');
      expect(voice.stats?.videoSeconds, 0);
      expect(voice.stats?.estimatedApiCostUsd, isNotNull);
      transport.event({
        'type': 'session.closed',
        'reason': 'close_requested',
        'usage': {
          'seconds': 45,
          'active_seconds': 42,
          'paused_seconds': 3,
          'video_seconds': 0,
        },
      });
      await settleVoice();
      expect(voice.capabilities, isNull);
      expect(voice.identity, isNull);
      expect(voice.stats, isNull);
      expect(voice.lastCallStats?.lane, LiveVoiceLane.apiKey);
      expect(voice.lastCallStats?.model, 'gpt-live-1.2');
      expect(voice.lastCallStats?.providerUsage?.seconds, 45);
      expect(voice.lastCallStats?.providerUsage?.activeSeconds, 42);
      expect(voice.lastCallStats?.providerUsage?.pausedSeconds, 3);
      expect(voice.lastCallStats?.providerUsage?.videoSeconds, 0);

      // Starting a new call clears prior lastCallStats cleanly.
      final next = VoiceChatFixture();
      addTearDown(next.dispose);
      await voice.start(next);
      expect(voice.lastCallStats, isNull);
      expect(voice.stats?.lane, LiveVoiceLane.subscription);
      expect(voice.stats?.estimatedApiCostUsd, isNull);
      expect(voice.videoReady, isFalse);
      await voice.end();
    },
  );

  test(
    'videoReady requires accepted H264 video SDP and keeps audio alive when video is declined',
    () async {
      const h264Answer =
          'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:102 H264/90000\r\n';
      final accepted = VoiceChatFixture(
        protocol: 'live',
        answerSdp: h264Answer,
      );
      addTearDown(accepted.dispose);
      await voice.start(accepted);
      await settleVoice();
      expect(transport.offeredVideoHistory, [true]);
      expect(voice.phase, LiveVoicePhase.listening);
      expect(voice.videoReady, isTrue);
      await voice.end();
      expect(voice.videoReady, isFalse);

      // Remote rejects video (port 0): call stays connected audio-only.
      final declined = VoiceChatFixture(
        protocol: 'live',
        answerSdp:
            'v=0\r\n'
            'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
            'm=video 0 UDP/TLS/RTP/SAVPF 102\r\n'
            'a=inactive\r\n',
      );
      addTearDown(declined.dispose);
      await voice.start(declined);
      await settleVoice();
      expect(voice.phase, LiveVoicePhase.listening);
      expect(voice.videoReady, isFalse);
      await voice.end();

      // Nous fallback never enables video even if SDP contains m=video.
      final nous = VoiceChatFixture(
        protocol: 'live',
        releaseId: 'olg_nous',
        answerSdp: h264Answer,
      );
      addTearDown(nous.dispose);
      await voice.start(nous);
      await settleVoice();
      expect(voice.phase, LiveVoicePhase.listening);
      expect(voice.identity?.lane, LiveVoiceLane.nous);
      expect(voice.videoReady, isFalse);
      await voice.end();
    },
  );

  test(
    'video-offer rejection retries once audio-only via reopenOffer without reopening audio lease',
    () async {
      final retryChat = VoiceChatFixture(
        protocol: 'live',
        onNegotiate: (offer, attempt) async {
          if (attempt == 1) {
            expect(offer, 'offer:video');
            throw const LiveVoiceStartException(
              'The voice provider could not accept this chat’s startup context.',
              videoOfferRejected: true,
            );
          }
          expect(offer, 'offer:audio');
          return {
            'ok': true,
            'engine': 'gpt-live',
            'protocol': 'live',
            'session': {'id': 'sess_retry'},
            'transport': {'type': 'webrtc', 'sdp': 'v=0\r\nm=audio 9\r\n'},
          };
        },
      );
      addTearDown(retryChat.dispose);
      await voice.start(retryChat);
      await settleVoice();
      expect(voice.phase, LiveVoicePhase.listening);
      expect(voice.videoReady, isFalse);
      expect(transport.openCount, 1);
      expect(transport.reopenCount, 1);
      expect(transport.offeredVideoHistory, [true, false]);
      expect(retryChat.negotiatedOffers, ['offer:video', 'offer:audio']);
      await voice.end();
    },
  );

  test('non-video negotiation failure never triggers an audio-only retry', () async {
    final deniedChat = VoiceChatFixture(
      protocol: 'live',
      onNegotiate: (_, _) async {
        throw const LiveVoiceStartException(
          'OpenAI rejected this profile’s API key. Replace it in Profile → Providers.',
          videoOfferRejected: false,
        );
      },
    );
    addTearDown(deniedChat.dispose);
    await voice.start(deniedChat);
    await settleVoice();
    expect(voice.phase, LiveVoicePhase.failed);
    expect(transport.openCount, 1);
    expect(transport.reopenCount, 0);
    expect(deniedChat.negotiatedOffers, hasLength(1));
  });

  test(
    'synchronous End inside preflight notification listener prevents transport open',
    () async {
      void cancelOnCapabilities() {
        if (voice.capabilities != null && voice.phase == LiveVoicePhase.connecting) {
          unawaited(voice.end());
        }
      }

      voice.addListener(cancelOnCapabilities);
      addTearDown(() => voice.removeListener(cancelOnCapabilities));
      await voice.start(chat);
      await settleVoice();
      expect(transport.opened, isFalse);
      expect(voice.active, isFalse);
    },
  );

  test(
    'camera toggle, flip, background preemption and permission denial preserve live audio',
    () async {
      const h264Answer =
          'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:102 H264/90000\r\n';
      final apiChat = VoiceChatFixture(
        protocol: 'live',
        answerSdp: h264Answer,
      );
      addTearDown(apiChat.dispose);
      await voice.start(apiChat);
      await settleVoice();
      expect(voice.videoReady, isTrue);
      expect(voice.videoSource, LiveVideoSource.none);

      await voice.toggleCamera();
      expect(voice.videoSource, LiveVideoSource.cameraBack);
      expect(voice.videoPreview.value?.source, LiveVideoSource.cameraBack);
      expect(voice.videoPreview.value?.mirror, isFalse);

      await voice.flipCamera();
      expect(voice.videoSource, LiveVideoSource.cameraFront);
      expect(voice.videoPreview.value?.mirror, isTrue);

      await voice.toggleCamera();
      expect(voice.videoSource, LiveVideoSource.none);
      expect(voice.videoPreview.value, isNull);

      // Backgrounding while camera acquisition is in flight cancels it cleanly.
      final gate = Completer<void>();
      transport.videoGate = gate;
      final pendingStart = voice.toggleCamera();
      await settleVoice();
      expect(voice.videoChanging, isTrue);
      final bgPause = voice.pauseVideoForBackground();
      gate.complete();
      await Future.wait([pendingStart, bgPause]);
      transport.videoGate = null;
      expect(voice.videoSource, LiveVideoSource.none);
      expect(voice.videoChanging, isFalse);
      expect(voice.phase, LiveVoicePhase.listening);
      expect(transport.videoSources.last, LiveVideoSource.none);

      // Permission denial reports a safe error without dropping live audio.
      transport.videoError = const LiveVoiceVideoPermissionException(
        'Allow camera access in Android app permissions to share live video.',
      );
      await voice.toggleCamera();
      expect(voice.videoSource, LiveVideoSource.none);
      expect(voice.phase, LiveVoicePhase.listening);
      expect(voice.error, contains('Allow camera access'));
      transport.videoError = null;
      await voice.end();

      // Subscription / audio-only calls ignore camera and screen toggles cleanly.
      final subChat = VoiceChatFixture(protocol: 'frameless_bidi');
      addTearDown(subChat.dispose);
      final countBefore = transport.videoSources.length;
      await voice.start(subChat);
      await settleVoice();
      expect(voice.videoReady, isFalse);
      await voice.toggleCamera();
      await voice.toggleScreenShare();
      expect(transport.videoSources, hasLength(countBefore));
      await voice.end();
    },
  );

  test(
    'screen share promotes/demotes FGS, survives backgrounding, recovers OS/notification revocation, and signals video-off on next user speech',
    () async {
      const h264Answer =
          'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:102 H264/90000\r\n';
      final apiChat = VoiceChatFixture(
        protocol: 'live',
        answerSdp: h264Answer,
      );
      addTearDown(apiChat.dispose);
      await voice.start(apiChat);
      await settleVoice();
      expect(voice.videoReady, isTrue);

      // Start camera first, then switch directly to screen share (mutual exclusion).
      await voice.toggleCamera();
      expect(voice.videoSource, LiveVideoSource.cameraBack);
      expect(background.screenSharing, isFalse);

      await voice.toggleScreenShare();
      expect(voice.videoSource, LiveVideoSource.screen);
      expect(voice.videoPreview.value, isNull);
      expect(background.screenSharing, isTrue);

      // App backgrounding must keep active screen sharing running.
      await voice.pauseVideoForBackground();
      expect(voice.videoSource, LiveVideoSource.screen);
      expect(background.screenSharing, isTrue);

      // OS revocation stops screen sharing, demotes FGS, keeps audio live,
      // and holds the video-off note until user speech (no idle unprompted reply).
      final sentBeforeRevoke = transport.sent.length;
      background.action('screenShareRevoked');
      await settleVoice();
      expect(voice.videoSource, LiveVideoSource.none);
      expect(voice.phase, LiveVoicePhase.listening);
      expect(background.screenSharing, isFalse);
      expect(transport.sent, hasLength(sentBeforeRevoke));

      // Next user speech flushes the held video-off context note once.
      transport.event({
        'type': 'session.input_transcript.delta',
        'delta': 'Can you still see my screen?',
      });
      await settleVoice();
      expect(
        transport.sent.any(
          (event) =>
              event['type'] == 'session.thinking.append' &&
              (event['content'] as String).contains(
                'stopped sharing their screen',
              ),
        ),
        isTrue,
      );

      // Switching back from screen share to camera demotes FGS cleanly.
      await voice.toggleScreenShare();
      expect(voice.videoSource, LiveVideoSource.screen);
      expect(background.screenSharing, isTrue);
      await voice.toggleCamera();
      expect(voice.videoSource, LiveVideoSource.cameraBack);
      expect(background.screenSharing, isFalse);

      // Stopping camera and resuming camera before user speaks clears stale off note.
      await voice.toggleCamera();
      expect(voice.videoSource, LiveVideoSource.none);
      await voice.toggleCamera();
      expect(voice.videoSource, LiveVideoSource.cameraBack);
      final sentCount = transport.sent.length;
      transport.event({
        'type': 'session.input_transcript.delta',
        'delta': 'Now look at this',
      });
      await settleVoice();
      expect(
        transport.sent.skip(sentCount).any(
          (event) =>
              event['type'] == 'session.thinking.append' &&
              (event['content'] as String).contains('turned off their camera'),
        ),
        isFalse,
      );

      // Notification stopSharing stops active screen sharing and keeps audio live.
      await voice.toggleScreenShare();
      expect(voice.videoSource, LiveVideoSource.screen);
      expect(background.screenSharing, isTrue);
      background.action('stopSharing');
      await settleVoice();
      expect(voice.videoSource, LiveVideoSource.none);
      expect(voice.phase, LiveVoicePhase.listening);
      expect(background.screenSharing, isFalse);

      // Pending screen-share consent is NOT cancelled by app backgrounding.
      final gate = Completer<void>();
      transport.videoGate = gate;
      final pendingScreen = voice.toggleScreenShare();
      expect(voice.videoChanging, isTrue);
      expect(voice.pendingVideoSource, LiveVideoSource.screen);
      await voice.pauseVideoForBackground();
      gate.complete();
      await pendingScreen;
      transport.videoGate = null;
      expect(voice.videoSource, LiveVideoSource.screen);
      expect(background.screenSharing, isTrue);

      // Stop and verify consent denial leaves FGS demoted and audio live.
      await voice.stopVideo();
      expect(background.screenSharing, isFalse);
      transport.videoError = const LiveVoiceVideoPermissionException(
        'Allow screen sharing to show your screen during this voice call.',
      );
      await voice.toggleScreenShare();
      expect(voice.videoSource, LiveVideoSource.none);
      expect(voice.phase, LiveVoicePhase.listening);
      expect(background.screenSharing, isFalse);
      expect(voice.error, contains('Allow screen sharing'));
      transport.videoError = null;

      // Switching screen -> camera when camera permission is denied MUST detach
      // the outbound screen track so screen transmission cannot leak.
      await voice.toggleScreenShare();
      expect(voice.videoSource, LiveVideoSource.screen);
      transport.videoError = const LiveVoiceVideoPermissionException(
        'Allow camera access in Android app permissions to share live video.',
      );
      await voice.toggleCamera();
      expect(voice.videoSource, LiveVideoSource.none);
      expect(background.screenSharing, isFalse);
      expect(transport.videoSources.last, LiveVideoSource.none);
      transport.videoError = null;

      // Switching screen -> camera must NOT be preempted by a revocation event
      // emitted while tearing down the old screen virtual display.
      await voice.toggleScreenShare();
      expect(voice.videoSource, LiveVideoSource.screen);
      final switchGate = Completer<void>();
      transport.videoGate = switchGate;
      final switchToCam = voice.toggleCamera();
      background.action('screenShareRevoked');
      switchGate.complete();
      await switchToCam;
      transport.videoGate = null;
      expect(voice.videoSource, LiveVideoSource.cameraBack);
      expect(background.screenSharing, isFalse);

      // Switching camera -> screen must NOT be cancelled if the consent dialog
      // triggers an app pause while camera was the previous source.
      final consentGate = Completer<void>();
      transport.videoGate = consentGate;
      final switchToScreen = voice.toggleScreenShare();
      await voice.pauseVideoForBackground();
      consentGate.complete();
      await switchToScreen;
      transport.videoGate = null;
      expect(voice.videoSource, LiveVideoSource.screen);
      expect(background.screenSharing, isTrue);

      await voice.end();
    },
  );

  test(
    'hang-up completes and stops foreground service even if a video consent future never settles',
    () async {
      const h264Answer =
          'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 102\r\n'
          'a=recvonly\r\n'
          'a=rtpmap:102 H264/90000\r\n';
      final apiChat = VoiceChatFixture(
        protocol: 'live',
        answerSdp: h264Answer,
      );
      addTearDown(apiChat.dispose);
      await voice.start(apiChat);
      await settleVoice();

      final stuckConsent = Completer<void>();
      transport.videoGate = stuckConsent;
      unawaited(voice.toggleScreenShare());
      await settleVoice();
      expect(voice.videoChanging, isTrue);

      await voice.end();
      expect(voice.phase, LiveVoicePhase.idle);
      expect(background.running, isFalse);
      transport.videoGate = null;
    },
  );
}
