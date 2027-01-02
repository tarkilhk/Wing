import '../models/wing_client_identity.dart';
// WebSocket client for the Hermes gateway JSON-RPC API (/api/ws).
// Supports both request-response calls AND server-pushed streaming events.
//
// Wire protocol: newline-delimited JSON-RPC 2.0, same as the TUI gateway.
// Requests settle through correlated responses; pushed events arrive separately.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:web_socket_channel/io.dart';

import '../models/connection.dart';
import '../models/gateway_sensitive_prompt.dart';
import '../models/model_catalog_details.dart';
import 'authenticated_web_socket.dart';
import 'connection_diagnostics.dart';

Object? _deepFreezeJson(Object? value) {
  if (value is Map) {
    final copy = <String, dynamic>{};
    for (final entry in value.entries) {
      if (entry.key is! String) continue;
      copy[entry.key as String] = _deepFreezeJson(entry.value);
    }
    return Map<String, dynamic>.unmodifiable(copy);
  }
  if (value is List) {
    return List<dynamic>.unmodifiable(value.map(_deepFreezeJson));
  }
  return value;
}

Map<String, dynamic> _deepFreezeJsonMap(Map<String, dynamic> value) {
  return _deepFreezeJson(value)! as Map<String, dynamic>;
}

Object? _canonicalJsonValue(Object? value) {
  if (value is Map) {
    final keys = value.keys.whereType<String>().toList()..sort();
    return <String, dynamic>{
      for (final key in keys) key: _canonicalJsonValue(value[key]),
    };
  }
  if (value is List) return value.map(_canonicalJsonValue).toList();
  return value;
}

String _canonicalJson(Object? value) => jsonEncode(_canonicalJsonValue(value));

/// A JSON-RPC error response from the gateway.
class JsonRpcError implements Exception {
  final String method;
  final String message;
  final int? code;
  final String? reason;
  final Map<String, dynamic> data;

  JsonRpcError(
    this.method,
    this.message, {
    this.code,
    this.reason,
    Map<String, dynamic>? data,
  }) : data = _deepFreezeJsonMap(data ?? const <String, dynamic>{});

  factory JsonRpcError.fromGateway(
    String method,
    Map<dynamic, dynamic> error, {
    required String fallbackMessage,
  }) {
    final rawData = error['data'];
    final data = rawData is Map
        ? <String, dynamic>{
            for (final entry in rawData.entries)
              if (entry.key is String) entry.key as String: entry.value,
          }
        : const <String, dynamic>{};
    return JsonRpcError(
      method,
      error['message'] is String ? error['message'] as String : fallbackMessage,
      code: error['code'] is int ? error['code'] as int : null,
      reason: data['reason'] is String ? data['reason'] as String : null,
      data: data,
    );
  }

  @override
  String toString() => 'JsonRpcError($method): $message';
}

/// Event types streamed from the gateway during a prompt submission.
class StreamEvent {
  final String type; // 'tool_call', 'tool_result', 'assistant', 'session', etc.
  final Map<String, dynamic> data;
  final String? sessionId;
  final Map<String, dynamic> envelope;

  StreamEvent({
    required this.type,
    required Map<String, dynamic> data,
    this.sessionId,
    Map<String, dynamic>? envelope,
  }) : data = _deepFreezeJsonMap(data),
       envelope = _deepFreezeJsonMap(envelope ?? const <String, dynamic>{});
}

typedef StreamCallback = void Function(StreamEvent event);
typedef ConnectionCallback = void Function(bool connected);
typedef GatewayReplayCursor = ({int sequence, String epoch, String profile});

/// WebSocket client for the Hermes JSON-RPC gateway.
class WsClient {
  static const defaultConnectTimeout = Duration(seconds: 15);
  static const defaultPingInterval = Duration(seconds: 20);

  /// Stock Hermes folds consecutive chunks of these delta event types into one
  /// catch-up frame stamped with the final chunk's sequence number
  /// (`tui_gateway/event_replay_deltas.py::TEXT_FIELDS`, default on since
  /// upstream commit `52071aafab`).
  static const coalescedReplayDeltaTypes = <String>{
    'message.delta',
    'reasoning.delta',
    'agent.terminal.output',
  };

  /// Whether [sequence] cleanly advances [previousSequence] for an event of
  /// [type] without an unexplained gap.
  static bool advancesReplaySequence(
    String type, {
    required int previousSequence,
    required int sequence,
  }) =>
      sequence == previousSequence + 1 ||
      sequence > previousSequence + 1 &&
          coalescedReplayDeltaTypes.contains(type);

  final String baseUrl;
  final WingClientIdentity _clientIdentity;
  final Map<String, Object?> _diagnosticContext;
  final String? _token;
  final String? _ticket;
  final Map<String, String> _gatewayHeaders;
  final Duration _connectTimeout;
  final Duration? _pingInterval;
  IOWebSocketChannel? _channel;
  bool _connected = false;
  bool canonicalClarifyBatch = false;
  Future<void>? helloReady;
  final Map<String, GatewayReplayCursor> _replayCursors;
  final Map<String, List<StreamEvent>> _heldReplayEvents = {};
  final Map<String, Map<String, dynamic>> _heldReplayRequests = {};
  final Set<String> retiredReplaySessions = {};
  final Map<String, GatewayReplayCursor> restoredReplayCursors = {};
  bool _helloPending = false;
  int _nextId = 1;
  int _connectionGeneration = 0;

  /// Pending requests: id -> (completer, timer).
  final Map<int, _Pending> _pending = {};
  // Only correlation and completion live here; never retain a response value.
  final Map<String, _Pending> _serverResponses = {};

  Completer<Map<String, dynamic>>? _gatewayReadyCompleter;
  Map<String, dynamic>? _gatewayReadyFrame;
  String? _gatewayReadyCanonical;
  JsonRpcError? _gatewayReadyFailure;

  /// Global listener for all parsed gateway events.
  StreamCallback? onStreamEvent;
  ConnectionCallback? onConnectionChanged;

  factory WsClient(
    String baseUrl, {
    required WingClientIdentity clientIdentity,
    String? token,
    String? ticket,
    Map<String, String> gatewayHeaders = const {},
    Map<String, Object?> diagnosticContext = const {},
    Map<String, GatewayReplayCursor> replayCursors = const {},
    Duration connectTimeout = defaultConnectTimeout,
    Duration? pingInterval = defaultPingInterval,
  }) {
    return WsClient._(
      baseUrl,
      clientIdentity,
      token,
      ticket,
      validateGatewayHeaders(gatewayHeaders),
      Map<String, Object?>.unmodifiable(diagnosticContext),
      Map<String, GatewayReplayCursor>.unmodifiable(replayCursors),
      connectTimeout,
      pingInterval,
    );
  }

  WsClient._(
    this.baseUrl,
    this._clientIdentity,
    this._token,
    this._ticket,
    this._gatewayHeaders,
    this._diagnosticContext,
    this._replayCursors,
    this._connectTimeout,
    this._pingInterval,
  );

  /// Connect to the WebSocket gateway.
  Future<void> connect() async {
    if (_connected) return;
    if (_channel != null) {
      throw StateError('A WebSocket connection is already in progress');
    }
    final generation = ++_connectionGeneration;
    logConnectionDiagnostic(
      'ws.connect_started',
      details: {..._diagnosticContext, 'generation': generation},
    );
    helloReady = null;
    _helloPending = true;
    _heldReplayEvents.clear();
    _heldReplayRequests.clear();
    retiredReplaySessions.clear();
    restoredReplayCursors.clear();
    _gatewayReadyFrame = null;
    _gatewayReadyCanonical = null;
    _gatewayReadyFailure = null;
    final readyCompleter = Completer<Map<String, dynamic>>();
    _gatewayReadyCompleter = readyCompleter;
    // A transport can close before a caller starts waiting for gateway.ready.
    // Observe that error future immediately; the waiter still receives it.
    readyCompleter.future.ignore();
    final wsUrl = buildWebSocketUrl(baseUrl, token: _token, ticket: _ticket);
    // Disable permessage-deflate so multi-megabyte binary attachment frames
    // (file.attach / image.attach_bytes) do not stall the client isolate or
    // server event loop in zlib, and are fragmented so keepalive PINGs survive
    // slow uplinks.
    final channel = connectAuthenticatedWebSocket(
      Uri.parse(wsUrl),
      headers: _gatewayHeaders,
      connectTimeout: _connectTimeout,
      pingInterval: _pingInterval,
      compression: CompressionOptions.compressionOff,
    );
    _channel = channel;
    channel.stream.listen(
      (message) => _handleMessage(message, generation),
      onError: (Object error, StackTrace stack) {
        if (generation != _connectionGeneration) return;
        logConnectionDiagnostic(
          'ws.stream_failed',
          details: {..._diagnosticContext, 'generation': generation},
          error: error,
          stackTrace: stack,
        );
        _handleClosedConnection(generation);
      },
      onDone: () {
        if (generation != _connectionGeneration) return;
        logConnectionDiagnostic(
          'ws.remote_closed',
          details: {
            ..._diagnosticContext,
            'generation': generation,
            'close_code': channel.closeCode,
            'pending_requests': _pending.length,
            'gateway_ready': _gatewayReadyFrame != null,
          },
        );
        _handleClosedConnection(generation);
      },
    );
    try {
      await channel.ready.timeout(_connectTimeout);
      await waitForGatewayReady();
      if (generation != _connectionGeneration || _channel != channel) {
        throw JsonRpcError(
          'connect',
          'Connection closed during WebSocket setup',
          reason: 'connection_closed',
        );
      }
      _connected = true;
      canonicalClarifyBatch = false;
      helloReady =
          send('client.hello', {
            'capabilities': {
              'server_requests': true,
              'control_refusal_generation': true,
              'client': _clientIdentity.wire,
            },
            'watermarks': {
              for (final entry in _replayCursors.entries)
                entry.key: entry.value.sequence,
            },
            'session_epochs': {
              for (final entry in _replayCursors.entries)
                entry.key: entry.value.epoch,
            },
            'session_profiles': {
              for (final entry in _replayCursors.entries)
                entry.key: entry.value.profile,
            },
          }).then((capabilities) {
            final error = capabilities['error'];
            if (error is Map) {
              throw JsonRpcError.fromGateway(
                'client.hello',
                error,
                fallbackMessage: 'Capability negotiation failed',
              );
            }
            final result = capabilities['result'];
            if (result is! Map || result['capabilities_result'] is! Map) {
              throw const FormatException('Missing client hello result');
            }
            if (generation != _connectionGeneration) return;
            canonicalClarifyBatch =
                result['capabilities_result']['canonical_clarify_batch'] ==
                true;
            _restoreHello(Map<String, dynamic>.from(result), generation);
          });
      helloReady!.ignore();
      logConnectionDiagnostic(
        'ws.connected',
        details: {..._diagnosticContext, 'generation': generation},
      );
      try {
        onConnectionChanged?.call(true);
      } catch (_) {
        // Transport observers cannot turn a live socket into setup failure.
      }
    } catch (error, stack) {
      logConnectionDiagnostic(
        'ws.connect_failed',
        details: {..._diagnosticContext, 'generation': generation},
        error: error,
        stackTrace: stack,
      );
      _handleClosedConnection(generation);
      // Never await sink.close() on a failed handshake: AdapterWebSocketChannel
      // only attaches its sink listener after the underlying socket connects.
      unawaited(channel.sink.close().catchError((Object _) {}));
      rethrow;
    }
  }

  void _handleClosedConnection(int generation) {
    if (generation != _connectionGeneration) return;
    // Invalidate this socket before any completion or observer can enqueue
    // more work. Buffered callbacks from it now fail the generation guard.
    _connectionGeneration = generation + 1;
    final wasConnected = _connected || _channel != null;
    _connected = false;
    _channel = null;
    // Reject all pending request-response calls.
    for (final entry in [..._pending.values, ..._serverResponses.values]) {
      entry.timer?.cancel();
      if (!entry.completer.isCompleted) {
        entry.completer.completeError(
          JsonRpcError(
            entry.method,
            'Desktop gateway connection closed',
            reason: 'connection_closed',
          ),
        );
      }
    }
    _pending.clear();
    _serverResponses.clear();
    final closeError =
        _gatewayReadyFailure ??
        JsonRpcError(
          'gateway.ready',
          'Connection closed before gateway.ready',
          reason: 'connection_closed',
        );
    _gatewayReadyFailure = closeError;
    _gatewayReadyFrame = null;
    _gatewayReadyCanonical = null;
    final ready = _gatewayReadyCompleter;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(closeError);
    }
    _gatewayReadyCompleter = null;
    if (wasConnected) {
      try {
        onConnectionChanged?.call(false);
      } catch (_) {
        // Observer failures cannot keep a rejected socket logically active.
      }
    }
  }

  /// Produces the gateway `/api/ws` URL. Secured Desktop gateways use a
  /// single-use ticket; insecure legacy gateways still use a session token.
  static String buildWebSocketUrl(
    String baseUrl, {
    String? token,
    String? ticket,
  }) {
    final socketBase = baseUrl
        .replaceFirst('http://', 'ws://')
        .replaceFirst('https://', 'wss://');
    final uri = Uri.parse('$socketBase/api/ws');
    final credential = ticket?.trim().isNotEmpty == true
        ? {'ticket': ticket!.trim()}
        : token?.trim().isNotEmpty == true
        ? {'token': token!.trim()}
        : const <String, String>{};
    return uri.replace(queryParameters: credential).toString();
  }

  /// Handle inbound messages.
  void _handleMessage(dynamic msg, int generation) {
    if (generation != _connectionGeneration) return;
    try {
      Map<String, dynamic> data;
      if (msg is String) {
        data = jsonDecode(msg) as Map<String, dynamic>;
      } else if (msg is Map<String, dynamic>) {
        data = msg;
      } else {
        return;
      }

      final id = data['id'];
      final method = data['method'] as String?;
      final params = data['params'];

      // Hermes asks the client directly using a server-owned string ID. These
      // frames are requests, not responses to our integer-ID RPC calls.
      if ((method == 'approval' ||
              method == 'clarify' ||
              GatewaySensitivePromptRequest.kindForMethod(method) != null) &&
          id is String &&
          id.isNotEmpty &&
          params is Map<String, dynamic>) {
        final sessionId = params['session_id'];
        if (sessionId is! String || sessionId.isEmpty) return;
        if (_helloPending && _replayCursors.containsKey(sessionId)) {
          _heldReplayRequests[id] = data;
          return;
        }
        _dispatchEvent(
          StreamEvent(
            type: method!,
            sessionId: sessionId,
            data: {
              ...params,
              // Approval has both a queue-entry ID and a server-request ID.
              if (method == 'approval')
                'server_request_id': id
              else
                'request_id': id,
            },
          ),
        );
        return;
      }

      // Advertising request support also obliges us to reject methods without
      // an Android handler, so Hermes can settle them instead of waiting.
      if (id is String && method != null) {
        _channel?.sink.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': id,
            'error': {
              'code': -32601,
              'message': 'Unsupported server request: $method',
            },
          }),
        );
        return;
      }

      // Server-pushed events have the JSON-RPC method `event` and carry their
      // actual type/session/payload inside params.
      if (method == 'event' && id == null && params is Map<String, dynamic>) {
        if (params['type'] == 'gateway.ready') {
          _handleGatewayReady(data, generation);
          return;
        }
        final event = parseGatewayEvent(params);
        if (event != null) {
          if (event.type == 'request.cancel') {
            final pending = _serverResponses.remove(event.data['id']);
            if (pending != null) {
              pending.timer?.cancel();
              if (event.data['reason'] == 'resolved') {
                pending.completer.complete({});
              } else {
                pending.completer.completeError(
                  JsonRpcError(
                    'server.response',
                    'The secure request ended before the response was confirmed',
                    reason: 'request_ended',
                  ),
                );
              }
            }
          }
          if (_helloPending && _replayCursors.containsKey(event.sessionId)) {
            _heldReplayEvents
                .putIfAbsent(event.sessionId!, () => [])
                .add(event);
          } else {
            _dispatchEvent(event);
          }
        }
        return;
      }

      // Correlated response to a pending request.
      if (id != null) {
        final pending = _pending[id];
        if (pending != null) {
          _pending.remove(id);
          pending.timer?.cancel();
          pending.completer.complete(data);
          return;
        }
      }
    } catch (_) {
      // Ignore parse errors
    }
  }

  void _restoreHello(Map<String, dynamic> result, int generation) {
    final windows = result['per_session_replay'];
    final requests = result['open_requests'];
    if (windows is! List || requests is! List) {
      throw const FormatException('Missing hello replay or open requests');
    }
    final seen = <String>{};
    final sequences = <String, int>{};
    final epochs = <String, String>{};
    final replay = <StreamEvent>[];
    for (final raw in windows) {
      if (raw is! Map || raw['session_id'] is! String) {
        throw const FormatException('Invalid hello replay session');
      }
      final id = raw['session_id'] as String;
      final cursor = _replayCursors[id];
      if (cursor == null || !seen.add(id)) {
        throw const FormatException('Unexpected hello replay session');
      }
      if (raw['error'] != null) {
        if (raw['error'] == 'not_found') retiredReplaySessions.add(id);
        continue;
      }
      final epoch = raw['replay_epoch'];
      final latest = raw['latest_seq'];
      final events = raw['events'];
      if (epoch is! String || latest is! int || latest < 0 || events is! List) {
        throw const FormatException('Invalid hello replay window');
      }
      epochs[id] = epoch;
      void recordGap() {
        retiredReplaySessions.add(id);
        sequences[id] = latest;
        replay.add(
          StreamEvent(
            type: 'session.replay_gap',
            sessionId: id,
            data: {'replay_epoch': epoch, 'latest_seq': latest},
            envelope: {'replay_epoch': epoch},
          ),
        );
      }

      if (raw['snapshot_required'] == true ||
          raw['truncated'] == true ||
          raw['more'] == true ||
          epoch != cursor.epoch ||
          latest < cursor.sequence) {
        recordGap();
        continue;
      }
      var sequence = cursor.sequence;
      var incomplete = false;
      final restored = <StreamEvent>[];
      for (final value in events) {
        if (value is! Map<String, dynamic>) {
          throw const FormatException('Invalid hello replay event');
        }
        final event = parseGatewayEvent({...value, 'replayed': true});
        final seq = value['seq'];
        if (event == null ||
            event.sessionId != id ||
            value['replay_epoch'] != epoch ||
            seq is! int ||
            seq > latest) {
          throw const FormatException('Hello replay event owner mismatch');
        }
        if (seq <= sequence) continue;
        if (!advancesReplaySequence(
          event.type,
          previousSequence: sequence,
          sequence: seq,
        )) {
          incomplete = true;
          break;
        }
        sequence = seq;
        restored.add(event);
      }
      if (incomplete || sequence != latest) {
        recordGap();
        continue;
      }
      sequences[id] = sequence;
      restoredReplayCursors[id] = (
        sequence: sequence,
        epoch: epoch,
        profile: cursor.profile,
      );
      replay.addAll(restored);
    }
    if (seen.length != _replayCursors.length) {
      throw const FormatException('Hello omitted a replay session');
    }
    _helloPending = false;
    for (final event in replay) {
      if (generation != _connectionGeneration) return;
      _dispatchEvent(event);
    }
    // Replayed questions use the same request parser and socket response owner.
    // Neither their answers nor a previous socket's response is retained.
    final open = <String, Map<String, dynamic>>{};
    for (final raw in requests) {
      if (raw is! Map<String, dynamic> ||
          raw['id'] is! String ||
          raw['params'] is! Map ||
          !_replayCursors.containsKey(raw['params']['session_id'])) {
        throw const FormatException('Hello request owner mismatch');
      }
      open[raw['id'] as String] = raw;
    }
    open.addAll(_heldReplayRequests);
    _heldReplayRequests.clear();
    for (final request in open.values) {
      if (generation != _connectionGeneration) return;
      _handleMessage(request, generation);
    }
    for (final entry in _heldReplayEvents.entries.toList()) {
      var sequence =
          sequences[entry.key] ?? _replayCursors[entry.key]!.sequence;
      final epoch = epochs[entry.key] ?? _replayCursors[entry.key]!.epoch;
      for (final event in entry.value) {
        if (generation != _connectionGeneration) return;
        final seq = event.envelope['seq'];
        if (seq is int) {
          if (event.envelope['replay_epoch'] != epoch || seq <= sequence) {
            continue;
          }
          sequence = seq;
        }
        _dispatchEvent(event);
      }
    }
    _heldReplayEvents.clear();
    logConnectionDiagnostic(
      'ws.hello',
      details: {
        ..._diagnosticContext,
        'rpc_method': 'client.hello',
        'replayed_sessions': windows.length,
        'open_requests': requests.length,
      },
    );
  }

  void _handleGatewayReady(Map<String, dynamic> data, int generation) {
    if (generation != _connectionGeneration) return;
    final frame = _deepFreezeJsonMap(data);
    final canonical = _canonicalJson(frame);
    final pinned = _gatewayReadyCanonical;
    if (pinned == null) {
      logConnectionDiagnostic(
        'ws.gateway_ready',
        details: {
          ..._diagnosticContext,
          'generation': generation,
          'session_authority':
              frame['params']?['payload']?['session_authority'] == true,
        },
      );
      _gatewayReadyCanonical = canonical;
      _gatewayReadyFrame = frame;
      final ready = _gatewayReadyCompleter;
      if (ready != null && !ready.isCompleted) ready.complete(frame);
      return;
    }
    if (pinned == canonical) return;

    logConnectionDiagnostic(
      'ws.gateway_ready_drift',
      details: {..._diagnosticContext, 'generation': generation},
    );
    _gatewayReadyFailure = JsonRpcError(
      'gateway.ready',
      'Gateway ready frame changed on the active connection',
      reason: 'gateway_ready_drift',
    );
    final channel = _channel;
    _handleClosedConnection(generation);
    channel?.sink.close();
  }

  /// Dispatch a server-pushed event to registered listeners.
  static StreamEvent? parseGatewayEvent(Map<String, dynamic> params) {
    final rawType = params['type'];
    if (rawType is! String || rawType.isEmpty) return null;
    final payload = params['payload'];
    final data = payload is Map<String, dynamic>
        ? Map<String, dynamic>.from(payload)
        : <String, dynamic>{};
    final sessionCandidates = <Object?>[params['session_id'], params['sid']];
    String? sessionId;
    for (final candidate in sessionCandidates) {
      if (candidate is String &&
          candidate.isNotEmpty &&
          candidate.length <= 256 &&
          candidate.trim() == candidate &&
          !candidate.codeUnits.any(
            (unit) => unit < 32 || unit >= 127 && unit <= 159,
          )) {
        sessionId = candidate;
        break;
      }
    }
    if (sessionId != null && sessionId.isNotEmpty) {
      data['session_id'] = sessionId;
    }
    return StreamEvent(
      type: rawType,
      data: data,
      sessionId: sessionId,
      envelope: params,
    );
  }

  /// Wait for the capability-bearing greeting emitted by this exact socket.
  Future<Map<String, dynamic>> waitForGatewayReady({
    Duration timeout = const Duration(seconds: 15),
  }) {
    final failure = _gatewayReadyFailure;
    if (failure != null) return Future<Map<String, dynamic>>.error(failure);
    final frame = _gatewayReadyFrame;
    if (frame != null) return Future<Map<String, dynamic>>.value(frame);
    final ready = _gatewayReadyCompleter;
    if (ready == null) {
      throw StateError('connect must run before waiting for gateway.ready');
    }
    return ready.future.timeout(timeout);
  }

  void _dispatchEvent(StreamEvent event) {
    try {
      onStreamEvent?.call(event);
    } catch (_) {
      // Observer failures do not alter transport state.
    }
  }

  /// Send a JSON-RPC method call and wait for response.
  Future<Map<String, dynamic>> send(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (!_connected || _channel == null) {
      throw JsonRpcError(
        method,
        'Connection unavailable',
        reason: 'connection_closed',
      );
    }

    final id = _nextId++;
    final encoded = jsonEncode({
      'jsonrpc': '2.0',
      'method': method,
      'params': params,
      'id': id,
    });
    final completer = Completer<Map<String, dynamic>>();
    final timer = Timer(timeout, () {
      logConnectionDiagnostic(
        'ws.rpc_timeout',
        details: {
          ..._diagnosticContext,
          'generation': _connectionGeneration,
          'rpc_method': method,
          'request_id': id,
          'timeout_ms': timeout.inMilliseconds,
        },
      );
      _pending.remove(id);
      if (!completer.isCompleted) {
        completer.completeError(
          JsonRpcError(method, 'Timeout', reason: 'request_timeout'),
        );
      }
    });

    _pending[id] = _Pending(method, completer, timer);
    _channel!.sink.add(encoded);
    return completer.future;
  }

  /// Answer the original server request on this subscribed socket. A response
  /// frame has no RPC acknowledgement; the canonical owner confirms settlement
  /// with request.cancel reason=resolved. Never replay a secret after reconnect.
  Future<void> respondToRequest(
    String requestId,
    Map<String, dynamic> result, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final channel = _channel;
    if (!_connected || channel == null) {
      throw JsonRpcError(
        'server.response',
        'Connection unavailable',
        reason: 'connection_closed',
      );
    }
    if (_serverResponses.containsKey(requestId)) {
      throw StateError('A response is already being submitted.');
    }
    final completer = Completer<Map<String, dynamic>>();
    final timer = Timer(timeout, () {
      _serverResponses.remove(requestId);
      completer.completeError(
        JsonRpcError(
          'server.response',
          'Hermes did not confirm the response',
          reason: 'request_timeout',
        ),
      );
    });
    _serverResponses[requestId] = _Pending('server.response', completer, timer);
    try {
      channel.sink.add(
        jsonEncode({'jsonrpc': '2.0', 'id': requestId, 'result': result}),
      );
      await completer.future;
    } finally {
      timer.cancel();
      _serverResponses.remove(requestId);
    }
  }

  static String normalizeReasoningEffort(Object? value) {
    final normalized = value?.toString().trim().toLowerCase() ?? '';
    return reasoningEffortLadder.contains(normalized) ? normalized : 'medium';
  }

  /// Close the connection.
  void close() {
    if (!_connected && _channel == null) return;
    final generation = _connectionGeneration;
    final channel = _channel;
    logConnectionDiagnostic(
      'ws.local_closed',
      details: {
        ..._diagnosticContext,
        'generation': generation,
        'pending_requests': _pending.length,
      },
    );
    _handleClosedConnection(generation);
    channel?.sink.close();
  }
}

class _Pending {
  final String method;
  final Completer<Map<String, dynamic>> completer;
  final Timer? timer;
  _Pending(this.method, this.completer, this.timer);
}
