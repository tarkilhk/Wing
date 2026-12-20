import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:web_socket_channel/io.dart';

const _fragmentPayloadBytes = 64 * 1024; // Multiple of 4 for RFC 6455 masking.
const _webSocketTcpConnectTimeout = Duration(seconds: 20);

final HttpClient _noRedirectClient = _NoRedirectWebSocketHttpClient();
final HttpClient _fragmentingNoRedirectClient = _NoRedirectWebSocketHttpClient(
  fragmentOutgoingFrames: true,
);

/// Opens a gateway socket without forwarding credentials through redirects.
/// Authentication may be carried in headers or in a stock ticket/token URL.
///
/// When [compression] is disabled, large outgoing data frames are fragmented on
/// the wire so server keepalive PINGs receive timely PONGs during slow uploads.
/// When [connectTimeout] expires before the handshake finishes, any late
/// underlying socket is closed immediately rather than leaked.
/// When [pingInterval] is set, RFC 6455 keepalive PINGs detect half-open links.
IOWebSocketChannel connectAuthenticatedWebSocket(
  Uri uri, {
  required Map<String, String> headers,
  Duration? connectTimeout,
  Duration? pingInterval,
  CompressionOptions compression = CompressionOptions.compressionDefault,
}) {
  final raw = WebSocket.connect(
    uri.toString(),
    headers: headers,
    compression: compression,
    customClient: compression.enabled
        ? _noRedirectClient
        : _fragmentingNoRedirectClient,
  );
  var timedOut = false;
  final configured = raw.then((ws) {
    if (timedOut) {
      unawaited(ws.close());
      throw TimeoutException('WebSocket connection timed out', connectTimeout);
    }
    if (pingInterval != null) ws.pingInterval = pingInterval;
    return ws;
  });
  var socket = configured;
  if (connectTimeout != null) {
    // Observe late completion/errors from the abandoned handshake after timeout.
    configured.ignore();
    socket = configured.timeout(
      connectTimeout,
      onTimeout: () {
        timedOut = true;
        throw TimeoutException(
          'WebSocket connection timed out',
          connectTimeout,
        );
      },
    );
  }
  return IOWebSocketChannel(socket);
}

/// `WebSocket.connect` only calls `openUrl` on its custom client. The SDK
/// otherwise follows redirects and forwards arbitrary headers to the new
/// origin, so authenticated gateways use this narrow fail-closed seam.
class _NoRedirectWebSocketHttpClient implements HttpClient {
  _NoRedirectWebSocketHttpClient({this.fragmentOutgoingFrames = false});

  final bool fragmentOutgoingFrames;
  final HttpClient _inner = HttpClient()
    ..connectionTimeout = _webSocketTcpConnectTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await _inner.openUrl(method, url);
    request.followRedirects = false;
    return fragmentOutgoingFrames
        ? _FragmentingHttpClientRequest(request)
        : request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'WebSocket transport used an unsupported HttpClient operation.',
  );
}

class _FragmentingHttpClientRequest implements HttpClientRequest {
  _FragmentingHttpClientRequest(this._inner);

  final HttpClientRequest _inner;

  @override
  HttpHeaders get headers => _inner.headers;

  @override
  Future<HttpClientResponse> close() async =>
      _FragmentingHttpClientResponse(await _inner.close());

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'WebSocket handshake used an unsupported HttpClientRequest operation.',
  );
}

class _FragmentingHttpClientResponse implements HttpClientResponse {
  _FragmentingHttpClientResponse(this._inner);

  final HttpClientResponse _inner;

  @override
  int get statusCode => _inner.statusCode;

  @override
  HttpHeaders get headers => _inner.headers;

  @override
  Future<Socket> detachSocket() async {
    final socket = await _inner.detachSocket();
    if (_inner.statusCode != HttpStatus.switchingProtocols) return socket;
    return _FragmentingWebSocketSocket(socket);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'WebSocket handshake used an unsupported HttpClientResponse operation.',
  );
}

/// Outgoing WebSocket frame reassembled from `dart:io`'s single-frame writer.
class _OutgoingFrame {
  _OutgoingFrame({
    required this.fin,
    required this.rsv,
    required this.opcode,
    required this.maskKey,
    required this.payloadLength,
  });

  final bool fin;
  final int rsv;
  final int opcode;
  final Uint8List? maskKey;
  final int payloadLength;
  final BytesBuilder _payload = BytesBuilder(copy: false);
  Uint8List? _singleChunk;

  bool get isKeepaliveControl => opcode == 0x09 || opcode == 0x0a;
  bool get isClose => opcode == 0x08;
  int get receivedLength => _singleChunk?.length ?? _payload.length;
  bool get isComplete => receivedLength >= payloadLength;

  void addPayload(Uint8List chunk) {
    if (_singleChunk == null &&
        _payload.isEmpty &&
        chunk.length == payloadLength) {
      _singleChunk = chunk;
      return;
    }
    if (_singleChunk != null) {
      _payload.add(_singleChunk!);
      _singleChunk = null;
    }
    _payload.add(chunk);
  }

  Uint8List takePayload() {
    final single = _singleChunk;
    if (single != null) {
      _singleChunk = null;
      return single;
    }
    return _payload.takeBytes();
  }
}

/// Wraps an upgraded client WebSocket [Socket] to split large uncompressed
/// outgoing data frames into 64 KiB RFC 6455 fragments and interleave PING/PONG
/// control frames between fragments.
///
/// `dart:io`'s `WebSocket` emits every outgoing message as a single `FIN=1`
/// frame, which traps PONG replies behind multi-megabyte video uploads on slow
/// uplinks and triggers server keepalive timeouts.
class _FragmentingWebSocketSocket implements Socket {
  _FragmentingWebSocketSocket(this._inner);

  final Socket _inner;
  final Random _random = Random.secure();
  final Queue<Uint8List> _controlQueue = Queue<Uint8List>();
  final Queue<(_OutgoingFrame, Uint8List)> _dataQueue =
      Queue<(_OutgoingFrame, Uint8List)>();
  final List<int> _headerBuf = <int>[];
  _OutgoingFrame? _parsing;
  Completer<void>? _pumpWake;
  Future<void>? _pumpFuture;
  bool _streamEnded = false;
  bool _closed = false;
  bool _sentClose = false;
  bool _inFragmentedWrite = false;
  Object? _writeError;

  @override
  Future addStream(Stream<List<int>> stream) {
    final done = Completer<void>();
    _pumpFuture ??= _runPump();
    late StreamSubscription<List<int>> subscription;
    subscription = stream.listen(
      (chunk) {
        if (_writeError != null || _closed) return;
        _ingest(chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
        _wakePump();
      },
      onError: (Object error, StackTrace stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      },
      onDone: () async {
        _streamEnded = true;
        _wakePump();
        try {
          await _pumpFuture;
          if (!done.isCompleted) done.complete();
        } catch (error, stack) {
          if (!done.isCompleted) done.completeError(error, stack);
        }
      },
      cancelOnError: true,
    );
    _pumpFuture!.catchError((Object error, StackTrace stack) {
      subscription.cancel();
      if (!done.isCompleted) done.completeError(error, stack);
    });
    return done.future;
  }

  void _ingest(Uint8List data) {
    var offset = 0;
    while (offset < data.length) {
      final frame = _parsing;
      if (frame == null) {
        _headerBuf.add(data[offset++]);
        final parsed = _tryParseHeader(_headerBuf);
        if (parsed != null) {
          _headerBuf.clear();
          if (parsed.payloadLength == 0) {
            _enqueueFrame(parsed, Uint8List(0));
          } else {
            _parsing = parsed;
          }
        }
      } else {
        final needed = frame.payloadLength - frame.receivedLength;
        final available = data.length - offset;
        final take = available < needed ? available : needed;
        final slice = (offset == 0 && take == data.length)
            ? data
            : Uint8List.sublistView(data, offset, offset + take);
        frame.addPayload(slice);
        offset += take;
        if (frame.isComplete) {
          _parsing = null;
          _enqueueFrame(frame, frame.takePayload());
        }
      }
    }
  }

  _OutgoingFrame? _tryParseHeader(List<int> buf) {
    if (buf.length < 2) return null;
    final b0 = buf[0];
    final b1 = buf[1];
    final masked = (b1 & 0x80) != 0;
    final len7 = b1 & 0x7f;
    var headerLen = 2 + (masked ? 4 : 0);
    if (len7 == 126) {
      headerLen += 2;
    } else if (len7 == 127) {
      headerLen += 8;
    }
    if (buf.length < headerLen) return null;

    var pos = 2;
    int payloadLen;
    if (len7 < 126) {
      payloadLen = len7;
    } else if (len7 == 126) {
      payloadLen = (buf[pos] << 8) | buf[pos + 1];
      pos += 2;
    } else {
      payloadLen = 0;
      for (var i = 0; i < 8; i++) {
        payloadLen = (payloadLen << 8) | buf[pos + i];
      }
      pos += 8;
    }
    Uint8List? maskKey;
    if (masked) {
      maskKey = Uint8List.fromList(buf.sublist(pos, pos + 4));
    }
    return _OutgoingFrame(
      fin: (b0 & 0x80) != 0,
      rsv: b0 & 0x70,
      opcode: b0 & 0x0f,
      maskKey: maskKey,
      payloadLength: payloadLen,
    );
  }

  void _enqueueFrame(_OutgoingFrame frame, Uint8List payload) {
    if (frame.isKeepaliveControl || (frame.isClose && _inFragmentedWrite)) {
      _controlQueue.add(_assembleFrame(frame, payload));
      return;
    }
    _dataQueue.add((frame, payload));
  }

  Uint8List _assembleFrame(_OutgoingFrame frame, Uint8List payload) {
    final header = _buildHeader(
      fin: frame.fin,
      rsv: frame.rsv,
      opcode: frame.opcode,
      maskKey: frame.maskKey,
      payloadLength: payload.length,
    );
    if (payload.isEmpty) return header;
    final combined = Uint8List(header.length + payload.length);
    combined.setRange(0, header.length, header);
    combined.setRange(header.length, combined.length, payload);
    return combined;
  }

  Uint8List _buildHeader({
    required bool fin,
    required int rsv,
    required int opcode,
    required Uint8List? maskKey,
    required int payloadLength,
  }) {
    final masked = maskKey != null;
    var headerSize = masked ? 6 : 2;
    if (payloadLength > 65535) {
      headerSize += 8;
    } else if (payloadLength > 125) {
      headerSize += 2;
    }
    final header = Uint8List(headerSize);
    var index = 0;
    header[index++] = (fin ? 0x80 : 0) | rsv | (opcode & 0x0f);
    if (payloadLength > 65535) {
      header[index++] = (masked ? 0x80 : 0) | 127;
      for (var shift = 56; shift >= 0; shift -= 8) {
        header[index++] = (payloadLength >> shift) & 0xff;
      }
    } else if (payloadLength > 125) {
      header[index++] = (masked ? 0x80 : 0) | 126;
      header[index++] = (payloadLength >> 8) & 0xff;
      header[index++] = payloadLength & 0xff;
    } else {
      header[index++] = (masked ? 0x80 : 0) | payloadLength;
    }
    if (masked) {
      header.setRange(index, index + 4, maskKey);
    }
    return header;
  }

  void _wakePump() {
    final wake = _pumpWake;
    if (wake != null && !wake.isCompleted) {
      _pumpWake = null;
      wake.complete();
    }
  }

  Future<void> _drainControls() async {
    while (_controlQueue.isNotEmpty && !_closed) {
      final bytes = _controlQueue.removeFirst();
      final isClose = (bytes[0] & 0x0f) == 0x08;
      _inner.add(bytes);
      await _inner.flush();
      if (isClose) {
        _sentClose = true;
        _dataQueue.clear();
        return;
      }
    }
  }

  Future<void> _runPump() async {
    try {
      while (!_closed) {
        await _drainControls();
        if (_sentClose || _closed) break;
        if (_dataQueue.isNotEmpty) {
          final (frame, payload) = _dataQueue.removeFirst();
          await _writeQueuedFrame(frame, payload);
          continue;
        }
        if (_streamEnded) break;
        final wake = Completer<void>();
        _pumpWake = wake;
        await wake.future;
      }
    } catch (error) {
      _writeError = error;
      _controlQueue.clear();
      _dataQueue.clear();
      rethrow;
    }
  }

  Future<void> _writeQueuedFrame(
    _OutgoingFrame frame,
    Uint8List payload,
  ) async {
    if (frame.isClose ||
        payload.length <= _fragmentPayloadBytes ||
        frame.rsv != 0 ||
        !frame.fin) {
      final header = _buildHeader(
        fin: frame.fin,
        rsv: frame.rsv,
        opcode: frame.opcode,
        maskKey: frame.maskKey,
        payloadLength: payload.length,
      );
      _inner.add(header);
      if (payload.isNotEmpty) _inner.add(payload);
      await _inner.flush();
      if (frame.isClose) {
        _sentClose = true;
        _dataQueue.clear();
      }
      return;
    }

    _inFragmentedWrite = true;
    try {
      final oldMask = frame.maskKey;
      var offset = 0;
      var first = true;
      while (offset < payload.length && !_closed && !_sentClose) {
        await _drainControls();
        if (_closed || _sentClose) return;
        final end = offset + _fragmentPayloadBytes < payload.length
            ? offset + _fragmentPayloadBytes
            : payload.length;
        final isLast = end == payload.length;
        final chunk = Uint8List.sublistView(payload, offset, end);

        Uint8List? fragmentMask = oldMask;
        if (oldMask != null) {
          // Fresh random masking key per RFC 6455 §5.3. Since offset is a
          // multiple of 4, XORing in-place with (oldMask ^ newMask) remasks
          // the already-masked slice without allocating another copy.
          fragmentMask = Uint8List(4);
          for (var i = 0; i < 4; i++) {
            fragmentMask[i] = _random.nextInt(256);
          }
          _remaskInPlace(chunk, oldMask, fragmentMask);
        }

        final header = _buildHeader(
          fin: isLast,
          rsv: 0,
          opcode: first ? frame.opcode : 0x00,
          maskKey: fragmentMask,
          payloadLength: chunk.length,
        );
        _inner.add(header);
        _inner.add(chunk);
        await _inner.flush();
        first = false;
        offset = end;
      }
    } finally {
      _inFragmentedWrite = false;
    }
  }

  static void _remaskInPlace(
    Uint8List chunk,
    Uint8List oldMask,
    Uint8List newMask,
  ) {
    final d0 = oldMask[0] ^ newMask[0];
    final d1 = oldMask[1] ^ newMask[1];
    final d2 = oldMask[2] ^ newMask[2];
    final d3 = oldMask[3] ^ newMask[3];
    var i = 0;
    if ((chunk.offsetInBytes & 15) == 0 && chunk.length >= 16) {
      final delta = d0 | (d1 << 8) | (d2 << 16) | (d3 << 24);
      final blockMask = Int32x4(delta, delta, delta, delta);
      final blockCount = chunk.length >> 4;
      final blocks = Int32x4List.view(
        chunk.buffer,
        chunk.offsetInBytes,
        blockCount,
      );
      for (var b = 0; b < blockCount; b++) {
        blocks[b] ^= blockMask;
      }
      i = blockCount << 4;
    }
    for (; i < chunk.length; i++) {
      chunk[i] ^= switch (i & 3) {
        0 => d0,
        1 => d1,
        2 => d2,
        _ => d3,
      };
    }
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _inner.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void add(List<int> data) => _inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _inner.addError(error, stackTrace);

  @override
  Future close() {
    _closed = true;
    _dataQueue.clear();
    _wakePump();
    return _inner.close();
  }

  @override
  void destroy() {
    _closed = true;
    _controlQueue.clear();
    _dataQueue.clear();
    _wakePump();
    _inner.destroy();
  }

  @override
  Future get done => _inner.done;

  @override
  Future flush() => _inner.flush();

  @override
  Encoding get encoding => _inner.encoding;

  @override
  set encoding(Encoding value) => _inner.encoding = value;

  @override
  InternetAddress get address => _inner.address;

  @override
  int get port => _inner.port;

  @override
  InternetAddress get remoteAddress => _inner.remoteAddress;

  @override
  int get remotePort => _inner.remotePort;

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _inner.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);

  @override
  void write(Object? object) => _inner.write(object);

  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      _inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _inner.writeln(object);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
