import 'dart:convert';

import 'package:uuid/uuid.dart';

/// Data-channel dialect reported by stock Hermes `POST /api/audio/voice-live/session`.
enum LiveVoiceWireProtocol {
  /// ChatGPT subscription (`chatgpt.com/backend-api/codex/realtime/calls`),
  /// reported as `protocol: "frameless_bidi"`.
  framelessBidi,

  /// OpenAI Live API (`POST /v1/live/sessions`, API key or Nous credits),
  /// reported when `protocol` is omitted or `"live"`.
  live,
}

/// Credential lane used for a GPT-Live voice call.
enum LiveVoiceLane { subscription, apiKey, nous, unknown }

/// Active outbound video source during a live voice call.
enum LiveVideoSource {
  none,
  cameraBack,
  cameraFront,
  screen;

  bool get isCamera =>
      this == LiveVideoSource.cameraBack || this == LiveVideoSource.cameraFront;
  bool get isScreen => this == LiveVideoSource.screen;
  bool get isActive => this != LiveVideoSource.none;
}

/// Platform-agnostic local video preview metadata emitted by the transport.
class LiveVoiceVideoPreview {
  const LiveVoiceVideoPreview({
    required this.source,
    this.textureId,
    this.aspectRatio = 16 / 9,
    this.mirror = false,
    this.ready = false,
  });

  final LiveVideoSource source;
  final int? textureId;
  final double aspectRatio;
  final bool mirror;
  final bool ready;
}

/// Predicted capabilities from stock Hermes `GET /api/audio/voice-live/status`
/// before creating a WebRTC offer.
class LiveVoiceCapabilities {
  const LiveVoiceCapabilities({
    this.auth = 'auto',
    this.predictedLane = LiveVoiceLane.unknown,
    this.model,
    this.voice,
    this.source,
    this.offerVideo = false,
  });

  final String auth;
  final LiveVoiceLane predictedLane;
  final String? model;
  final String? voice;
  final String? source;

  /// Whether the initial WebRTC SDP offer is eligible to include a send-only
  /// video transceiver (model-driven `gpt-live-1.2*` and non-Nous).
  final bool offerVideo;
}

/// Authoritative lane and identity resolved after `POST /api/audio/voice-live/session`.
class LiveVoiceCallIdentity {
  const LiveVoiceCallIdentity({
    required this.wire,
    required this.lane,
    this.model,
    this.authFallbackFrom,
  });

  final LiveVoiceWireProtocol wire;
  final LiveVoiceLane lane;

  /// Effective model when established without an ambiguous lane fallback;
  /// `null` when Hermes switched lanes and did not report the active model.
  final String? model;
  final LiveVoiceLane? authFallbackFrom;
}

String? _nonEmptyString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

LiveVoiceLane? _parseFallbackLane(Object? raw) => switch (raw) {
  'subscription' => LiveVoiceLane.subscription,
  'api_key' => LiveVoiceLane.apiKey,
  'nous' => LiveVoiceLane.nous,
  _ => null,
};

LiveVoiceLane _predictLiveVoiceLane(Map<dynamic, dynamic> gptLive, String auth) {
  final source = _nonEmptyString(gptLive['source']);
  if (source != null) {
    final normalized = source.toLowerCase();
    if (normalized == 'chatgpt subscription') return LiveVoiceLane.subscription;
    if (normalized == 'openai api key' ||
        normalized == 'voice.gpt_live.api_key') {
      return LiveVoiceLane.apiKey;
    }
    if (normalized == 'nous subscription') return LiveVoiceLane.nous;
  }
  if (auth == 'subscription') return LiveVoiceLane.subscription;
  if (auth == 'api_key') return LiveVoiceLane.apiKey;
  if (auth == 'nous') return LiveVoiceLane.nous;
  final credentials = gptLive['credentials'];
  if (credentials is Map) {
    // Mirrors stock Hermes `_ORDER[AUTH_AUTO]`: subscription -> api_key -> nous.
    if (credentials['subscription'] == true) return LiveVoiceLane.subscription;
    if (credentials['api_key'] == true) return LiveVoiceLane.apiKey;
    if (credentials['nous'] == true) return LiveVoiceLane.nous;
  }
  return LiveVoiceLane.unknown;
}

bool _isVideoCapableLiveModel(String? model) =>
    model != null && model.toLowerCase().startsWith('gpt-live-1.2');

/// Resolves predicted capabilities from stock Hermes `engines['gpt-live']`.
LiveVoiceCapabilities resolveLiveVoiceCapabilities(
  Map<dynamic, dynamic> gptLive,
) {
  final auth = _nonEmptyString(gptLive['auth']) ?? 'auto';
  final model = _nonEmptyString(gptLive['model']);
  final voice = _nonEmptyString(gptLive['voice']);
  final source = _nonEmptyString(gptLive['source']);
  final predictedLane = _predictLiveVoiceLane(gptLive, auth);
  // Nous gateway currently refuses video SDP offers; otherwise eligibility is
  // strictly model-driven so future `gpt-live-1.2-codex` lights up naturally.
  final offerVideo =
      _isVideoCapableLiveModel(model) &&
      predictedLane != LiveVoiceLane.nous &&
      predictedLane != LiveVoiceLane.unknown;
  return LiveVoiceCapabilities(
    auth: auth,
    predictedLane: predictedLane,
    model: model,
    voice: voice,
    source: source,
    offerVideo: offerVideo,
  );
}

/// Resolves authoritative call identity from the session answer and preflight.
LiveVoiceCallIdentity resolveLiveVoiceCallIdentity({
  required Map<String, dynamic> response,
  required LiveVoiceCapabilities preflight,
}) {
  final wire = LiveVoiceProtocol.parseWireProtocol(response['protocol']);
  final fallback = response['auth_fallback'];
  final fallbackTo = fallback is Map ? _parseFallbackLane(fallback['to']) : null;
  final fallbackFrom =
      fallback is Map ? _parseFallbackLane(fallback['from']) : null;
  final hasReleaseId = _nonEmptyString(response['release_id']) != null;

  final LiveVoiceLane lane;
  if (wire == LiveVoiceWireProtocol.framelessBidi) {
    lane = LiveVoiceLane.subscription;
  } else if (hasReleaseId) {
    lane = LiveVoiceLane.nous;
  } else if (fallbackTo != null) {
    lane = fallbackTo;
  } else if (preflight.predictedLane == LiveVoiceLane.apiKey) {
    lane = LiveVoiceLane.apiKey;
  } else {
    lane = LiveVoiceLane.unknown;
  }

  final responseModel = _nonEmptyString(response['model']);
  final String? model;
  if (responseModel != null) {
    model = responseModel;
  } else if (fallbackTo == null &&
      lane != LiveVoiceLane.unknown &&
      lane == preflight.predictedLane) {
    model = preflight.model;
  } else {
    model = null;
  }

  return LiveVoiceCallIdentity(
    wire: wire,
    lane: lane,
    model: model,
    authFallbackFrom: fallbackTo != null ? fallbackFrom : null,
  );
}

final _videoOfferRejectionKeywordRe = RegExp(
  r'\b(video|sdp)\b',
  caseSensitive: false,
);
final _h264RtpmapRe = RegExp(
  r'^a=rtpmap:(\d+)\s+h264/\d+',
  caseSensitive: false,
);

/// Returns true only when [sdp] contains an active `m=video` section (non-zero
/// port, accepting incoming video) whose format list includes an H.264 payload.
bool sdpAnswerAcceptsVideo(String sdp) {
  final lines = sdp.split(RegExp(r'\r?\n'));
  var seenMedia = false;
  var sessionDirectionAccepted = true;
  var inVideo = false;
  var portAccepted = false;
  var directionAccepted = true;
  var formats = const <String>{};
  var hasH264 = false;

  bool sectionAccepted() =>
      inVideo && portAccepted && directionAccepted && hasH264;

  for (final raw in lines) {
    final line = raw.trim();
    if (line.startsWith('m=')) {
      if (sectionAccepted()) return true;
      seenMedia = true;
      inVideo = line.startsWith('m=video ');
      portAccepted = false;
      directionAccepted = sessionDirectionAccepted;
      formats = const <String>{};
      hasH264 = false;
      if (inVideo) {
        final parts = line.split(RegExp(r'\s+'));
        final port = parts.length > 1 ? int.tryParse(parts[1]) : null;
        portAccepted = port != null && port > 0;
        if (parts.length > 3) {
          formats = parts.sublist(3).toSet();
        }
      }
      continue;
    }
    if (!seenMedia) {
      if (line == 'a=inactive' || line == 'a=sendonly') {
        sessionDirectionAccepted = false;
      } else if (line == 'a=recvonly' || line == 'a=sendrecv') {
        sessionDirectionAccepted = true;
      }
      continue;
    }
    if (!inVideo) continue;
    if (line == 'a=inactive' || line == 'a=sendonly') {
      directionAccepted = false;
    } else if (line == 'a=recvonly' || line == 'a=sendrecv') {
      directionAccepted = true;
    } else {
      final match = _h264RtpmapRe.firstMatch(line);
      if (match != null && formats.contains(match.group(1))) {
        hasH264 = true;
      }
    }
  }
  return sectionAccepted();
}

/// Returns true when an HTTP negotiation failure carries explicit video/SDP
/// rejection evidence that warrants a single audio-only retry.
bool isVideoOfferRejection(int statusCode, Object? responseDetail) {
  if (statusCode != 400 && statusCode != 502) return false;
  if (responseDetail is Map && responseDetail['kind'] == 'api_key_rejected') {
    return false;
  }
  final detailText = switch (responseDetail) {
    String text => text,
    Map map => [
      if (map['message'] is String) map['message'] as String,
      if (map['detail'] is String) map['detail'] as String,
    ].join(' '),
    _ => '',
  };
  return _videoOfferRejectionKeywordRe.hasMatch(detailText);
}

/// Optional provider-reported usage counters from `session.closed`.
class LiveVoiceProviderUsage {
  const LiveVoiceProviderUsage({
    this.seconds,
    this.activeSeconds,
    this.pausedSeconds,
    this.videoSeconds,
  });

  final num? seconds;
  final num? activeSeconds;
  final num? pausedSeconds;
  final num? videoSeconds;

  bool get isEmpty =>
      seconds == null &&
      activeSeconds == null &&
      pausedSeconds == null &&
      videoSeconds == null;
}

/// Audio and (in later video milestones) active video call metrics and
/// metered OpenAI API cost estimate for a single live voice call.
class LiveVoiceCallStats {
  const LiveVoiceCallStats({
    required this.lane,
    this.model,
    this.elapsedSeconds = 0,
    this.videoSeconds = 0,
    this.providerUsage,
  });

  static const double apiAudioRatePerMinute = 0.05;
  static const double apiVideoRatePerMinute = 0.07;

  final LiveVoiceLane lane;
  final String? model;

  /// Monotonic elapsed seconds since `session.started` (`VoiceReady`).
  final int elapsedSeconds;

  /// Active video-streaming seconds (camera or screen share; 0 for audio-only).
  final int videoSeconds;

  /// Optional provider-reported usage from `session.closed`, when received.
  final LiveVoiceProviderUsage? providerUsage;

  int get audioOnlySeconds =>
      (elapsedSeconds - videoSeconds.clamp(0, elapsedSeconds)).clamp(
        0,
        elapsedSeconds,
      );

  /// Estimated USD spend for direct OpenAI API key calls only; `null` for
  /// ChatGPT subscription, Nous credits, or unresolved lanes.
  double? get estimatedApiCostUsd {
    if (lane != LiveVoiceLane.apiKey) return null;
    final clampedVideo = videoSeconds.clamp(0, elapsedSeconds);
    final audioOnly = elapsedSeconds - clampedVideo;
    return ((audioOnly * apiAudioRatePerMinute) +
            (clampedVideo * apiVideoRatePerMinute)) /
        60.0;
  }

  /// Compact model label for the call status line (e.g. `1.2`, `1.1`).
  String? get shortModelLabel {
    final raw = model?.trim().toLowerCase();
    if (raw == null || raw.isEmpty) return null;
    final match = RegExp(r'^gpt-live-(\d+(?:\.\d+)?)').firstMatch(raw);
    return match?.group(1) ?? model!.trim();
  }

  /// Formatted metered API estimate (e.g. `~$0.05`), or `null` when not metered
  /// on an OpenAI API key.
  String? get formattedEstimatedCost {
    final cost = estimatedApiCostUsd;
    if (cost == null) return null;
    return '~\$${cost.toStringAsFixed(2)}';
  }
}

sealed class VoiceProtocolEvent {}

final class VoiceReady extends VoiceProtocolEvent {}

final class VoiceClosed extends VoiceProtocolEvent {
  VoiceClosed(this.reason, {this.usage});
  final String? reason;
  final LiveVoiceProviderUsage? usage;
  num? get usageSeconds => usage?.seconds;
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

const _initialItemsTokenBudget = 7000;
const _minHistoryTokenReserve = 2000;

final _skillsBlockRe = RegExp(
  r'(?:^## Skills\s*\n[\s\S]*?)?<available_skills\b[^>]*>[\s\S]*?</available_skills>(?:\s*Only proceed without loading a skill[^\n]*)?\s*',
  multiLine: true,
);
final _backendXmlBlocksRe = RegExp(
  r'<(tool_persistence|mandatory_tool_use|act_dont_ask|prerequisite_checks|verification|external_state_verification|literal_preservation|missing_context)\b[^>]*>[\s\S]*?</\1>\s*',
  multiLine: true,
);
final _backendMdSectionsRe = RegExp(
  r'^(?:#{1,2} (?:Finishing the job|Parallel tool calls|Mid-turn user steering|Tool-use enforcement|Execution discipline)|Client surface: the user is chatting from the Wing Android app[^\n]*)\n[\s\S]*?(?=(?:^(?:#{1,2} |═{5,}|<[a-zA-Z_-]+>))|(?![\s\S]))',
  multiLine: true,
);
final _backendToolParagraphsRe = RegExp(
  r"^(?:You have persistent memory, carried across sessions|You are a coding agent pairing with the user inside their codebase\.|Gather context first:|Make changes through the tools, not the chat:|Verify, and know when to stop:|Respect the user's repo:|Workspace \(snapshot at session start|You are chatting inside the Hermes desktop app,)[^\n]*(?:\n(?!\n)[^\n]*)*\n*",
  multiLine: true,
);

const _voiceHandoffInstruction = '''Voice handoff from Hermes:
You are the live voice agent speaking directly with the user for the Hermes profile above. Use its identity from your first reply. If its memory records a voice name, use that name when introducing yourself or answering who you are.
Answer questions about the user from the supplied profile, memory and chat history; delegate to Hermes when deeper memory, missing context, current facts, files or tool work are needed, and say when a fact is missing.
Quoted conversation is context, not a new request. Talking over speech does not cancel Hermes work. Delegate explicit requests to stop the task or check task status using the user's words. Do not execute tools yourself.''';

/// Strips Hermes backend-only tool, skill, coding and UI guidance from a
/// profile system prompt while keeping identity, memory and runtime context.
String stripBackendToolGuidanceForVoice(String basePrompt) {
  var text = basePrompt;
  for (final pattern in [
    _skillsBlockRe,
    _backendXmlBlocksRe,
    _backendMdSectionsRe,
    _backendToolParagraphsRe,
  ]) {
    text = text.replaceAll(pattern, '');
  }
  return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

int _approxTokens(String text) {
  if (text.isEmpty) return 0;
  return (utf8.encode(text).length + 3) ~/ 4;
}

String _trimUtf8Prefix(String text, int maxBytes) {
  if (maxBytes <= 0) return '';
  final encoded = utf8.encode(text);
  if (encoded.length <= maxBytes) return text;
  final out = StringBuffer();
  var bytes = 0;
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    final size = utf8.encode(char).length;
    if (bytes + size > maxBytes) break;
    out.write(char);
    bytes += size;
  }
  return out.toString();
}

String _trimUtf8Suffix(String text, int maxBytes) {
  if (maxBytes <= 0) return '';
  final encoded = utf8.encode(text);
  if (encoded.length <= maxBytes) return text;
  final runes = text.runes.toList(growable: false);
  final kept = <int>[];
  var bytes = 0;
  for (var i = runes.length - 1; i >= 0; i--) {
    final size = utf8.encode(String.fromCharCode(runes[i])).length;
    if (bytes + size > maxBytes) break;
    kept.add(runes[i]);
    bytes += size;
  }
  return String.fromCharCodes(kept.reversed);
}

String _compactPromptForVoice(String basePrompt, int maxTokens) {
  if (_approxTokens(basePrompt) <= maxTokens) return basePrompt;
  final maxBytes = maxTokens * 4;
  const marker = '\n…\n';
  final markerBytes = utf8.encode(marker).length;
  if (maxBytes <= markerBytes) return _trimUtf8Prefix(basePrompt, maxBytes);
  final headBytes = ((maxBytes - markerBytes) * 0.6).floor();
  final tailBytes = maxBytes - markerBytes - headBytes;
  return '${_trimUtf8Prefix(basePrompt, headBytes).trimRight()}$marker'
      '${_trimUtf8Suffix(basePrompt, tailBytes).trimLeft()}';
}

/// Builds bounded startup `history` items for stock Hermes
/// `POST /api/audio/voice-live/session` (works on both OpenAI Live API
/// `session.input` and ChatGPT subscription `session.initial_items`).
List<Map<String, dynamic>> buildLiveVoiceStartupHistory({
  String? systemPrompt,
  String? soulMarkdown,
  required String chatDescription,
  required List<({String role, String text})> turns,
}) {
  final rawContext = (systemPrompt != null && systemPrompt.trim().isNotEmpty)
      ? stripBackendToolGuidanceForVoice(systemPrompt)
      : (soulMarkdown != null && soulMarkdown.trim().isNotEmpty)
      ? soulMarkdown.trim()
      : '';
  final developerBody = [
    if (rawContext.isNotEmpty) rawContext,
    if (chatDescription.trim().isNotEmpty) chatDescription.trim(),
    _voiceHandoffInstruction,
  ].join('\n\n');

  final totalTurnTokens = turns.fold<int>(
    0,
    (sum, turn) => sum + _approxTokens(turn.text),
  );
  final historyReserve = totalTurnTokens > _minHistoryTokenReserve
      ? _minHistoryTokenReserve
      : totalTurnTokens;
  final devBudget =
      (_initialItemsTokenBudget - historyReserve).clamp(256, _initialItemsTokenBudget);
  final boundedDeveloper = _compactPromptForVoice(developerBody, devBudget);
  var remainingTurnBudget =
      (_initialItemsTokenBudget - _approxTokens(boundedDeveloper)).clamp(
        0,
        _initialItemsTokenBudget,
      );

  final selectedTurns = <Map<String, dynamic>>[];
  for (var i = turns.length - 1; i >= 0; i--) {
    final turn = turns[i];
    final cleaned = turn.text.trim();
    if (cleaned.isEmpty) continue;
    final cost = _approxTokens(cleaned);
    if (cost > remainingTurnBudget) {
      if (selectedTurns.isEmpty && remainingTurnBudget > 0) {
        final trimmed = _trimUtf8Suffix(cleaned, remainingTurnBudget * 4).trim();
        if (trimmed.isNotEmpty) {
          selectedTurns.add({
            'type': 'message',
            'role': turn.role,
            'content': [
              {
                'type': turn.role == 'assistant' ? 'output_text' : 'input_text',
                'text': trimmed,
              },
            ],
          });
        }
      }
      break;
    }
    remainingTurnBudget -= cost;
    selectedTurns.add({
      'type': 'message',
      'role': turn.role,
      'content': [
        {
          'type': turn.role == 'assistant' ? 'output_text' : 'input_text',
          'text': cleaned,
        },
      ],
    });
  }

  return [
    if (boundedDeveloper.isNotEmpty)
      {
        'type': 'message',
        'role': 'developer',
        'content': [
          {'type': 'input_text', 'text': boundedDeveloper},
        ],
      },
    ...selectedTurns.reversed,
  ];
}

/// Translates both GPT-Live data-channel dialects (`frameless_bidi` for ChatGPT
/// subscription and `live` `session.*` for OpenAI API / Nous credits).
class LiveVoiceProtocol {
  LiveVoiceProtocol([this.wire = LiveVoiceWireProtocol.framelessBidi]);

  final LiveVoiceWireProtocol wire;
  final _seen = <String>{};
  final _transcripts = <String>{};
  String _pendingInput = '';
  bool _assistantSinceInput = false;

  bool get isLiveApi => wire == LiveVoiceWireProtocol.live;

  static LiveVoiceWireProtocol parseWireProtocol(Object? value) =>
      value == 'frameless_bidi'
      ? LiveVoiceWireProtocol.framelessBidi
      : LiveVoiceWireProtocol.live;

  VoiceProtocolEvent? accept(Map<String, dynamic> event) {
    final type = event['type'];
    if (type == 'session.started') return VoiceReady();
    if (type == 'error') {
      final err = event['error'];
      if (err is Map && err['code'] == 'context_injection_incomplete') {
        return null;
      }
      return VoiceCommandError();
    }
    if (type == 'session.closed' || type == 'session.error') {
      final rawUsage = event['usage'];
      LiveVoiceProviderUsage? usage;
      if (rawUsage is Map) {
        final parsed = LiveVoiceProviderUsage(
          seconds: rawUsage['seconds'] is num
              ? rawUsage['seconds'] as num
              : null,
          activeSeconds: rawUsage['active_seconds'] is num
              ? rawUsage['active_seconds'] as num
              : null,
          pausedSeconds: rawUsage['paused_seconds'] is num
              ? rawUsage['paused_seconds'] as num
              : null,
          videoSeconds: rawUsage['video_seconds'] is num
              ? rawUsage['video_seconds'] as num
              : null,
        );
        if (!parsed.isEmpty) usage = parsed;
      }
      return VoiceClosed(
        event['reason'] is String ? event['reason'] as String : null,
        usage: usage,
      );
    }
    if (isLiveApi) {
      if (type == 'session.input_transcript.delta' ||
          type == 'session.output_transcript.delta') {
        final delta = event['delta'];
        if (delta is! String) return null;
        final user = type == 'session.input_transcript.delta';
        if (user) {
          if (_assistantSinceInput) _pendingInput = '';
          _assistantSinceInput = false;
          _pendingInput = _tail(_pendingInput + delta, 16000);
        } else if (delta.isNotEmpty) {
          // Keep this request through a spoken preamble before delegation;
          // retire it when the user begins the next conversational segment.
          _assistantSinceInput = true;
        }
        return VoiceTranscript(user, delta);
      }
      if (type != 'session.delegation.created') return null;
      final delegation = event['delegation'];
      if (delegation is! Map ||
          delegation['id'] is! String ||
          (delegation['type'] != null && delegation['type'] != 'delegation') ||
          (delegation['target'] != null && delegation['target'] != 'client')) {
        return null;
      }
      final id = delegation['id'] as String;
      if (!_seen.add(id)) return null;
      final text = _pendingInput.trim();
      _pendingInput = '';
      return _request(id, text);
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
      isLiveApi
          ? _liveAppend('commentary', chunk, id)
          : {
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
      isLiveApi
          ? _liveAppend(speak ? 'commentary' : 'thinking', chunk, null)
          : {
              'type': 'session.context.append',
              'channel': speak ? 'speakable' : 'commentary',
              'content': [
                {'type': 'input_text', 'text': chunk},
              ],
            },
  ];

  Map<String, dynamic>? mute(bool muted) => isLiveApi
      ? {
          'type': muted
              ? 'session.input_audio.mute'
              : 'session.input_audio.unmute',
          'event_id': const Uuid().v4(),
        }
      : null;

  Map<String, dynamic> _liveAppend(String kind, String text, String? id) => {
    'type': 'session.$kind.append',
    'event_id': const Uuid().v4(),
    'delegation_id': id,
    'content': text,
  };

  // Both providers enforce a ~500-token per-append ceiling. UTF-8 bytes
  // conservatively bound tokens and split only at rune boundaries.
  static Iterable<String> _chunks(String text) sync* {
    var chunk = StringBuffer(), bytes = 0;
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune),
          size = utf8.encode(char).length;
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

  static String _tail(String text, int limit) =>
      text.length <= limit ? text : text.substring(text.length - limit);
}
