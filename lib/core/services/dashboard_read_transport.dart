import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

class DashboardReadTimeout extends TimeoutException {
  DashboardReadTimeout(Duration timeout)
    : super(
        'The server took too long to respond. Check the connection and retry.',
        timeout,
      );

  @override
  String toString() => message!;
}

/// Bounds inactivity and aborts the actual HTTP operation when progress stops.
/// Authentication reads use this same transport before authenticated file reads.
///
/// Maintains a bounded, scope-qualified LRU ETag cache for stock conditional
/// GET endpoints (`/api/sessions`, `/api/sessions/{id}`,
/// `/api/sessions/{id}/messages`, `/api/projects/tree`, and
/// `/api/profiles/projects/tree`). Entries are keyed by explicit scope
/// identity, auth-header fingerprint, and full URI so connection, auth, or
/// profile switches never share cached responses.
class DashboardReadTransport {
  DashboardReadTransport(
    this.client, {
    required this.timeout,
    String? scopeIdentity,
    int maxCacheEntries = 64,
    int maxCachedEntryBytes = 4 * 1024 * 1024,
  }) : _maxCacheEntries = maxCacheEntries < 0 ? 0 : maxCacheEntries,
       _maxCachedEntryBytes =
           maxCachedEntryBytes < 0 ? 0 : maxCachedEntryBytes {
    _scopeIdentity = scopeIdentity;
  }

  final http.Client client;
  final Duration timeout;
  final int _maxCacheEntries;
  final int _maxCachedEntryBytes;
  final _pending = <Completer<void>>{};
  final _etagCache = <_EtagCacheKey, _EtagCacheEntry>{};
  int _cacheGeneration = 0;
  String? _scopeIdentity;
  bool _closed = false;

  /// Current default scope identity applied to conditional GET cache entries.
  String? get scopeIdentity => _scopeIdentity;

  /// Number of entries currently stored in the bounded ETag cache.
  int get cachedEntryCount => _etagCache.length;

  @visibleForTesting
  Iterable<String> get debugCachedAuthFingerprints =>
      _etagCache.keys.map((key) => key.authFingerprint);

  /// Updates the default scope identity and clears cached entries when it
  /// changes so responses from a previous connection or auth scope can never
  /// be reused.
  void setScopeIdentity(String? value) {
    if (_scopeIdentity == value) return;
    _scopeIdentity = value;
    clearCache();
  }

  /// Drops all cached ETag entries and invalidates in-flight cache writes.
  void clearCache() {
    _cacheGeneration++;
    _etagCache.clear();
  }

  /// Returns `true` when [uri] targets one of Hermes's stock conditional
  /// endpoints that emit content-hashed ETags and honor `If-None-Match`.
  static bool isConditionalEndpoint(Uri uri) {
    final path = uri.path;
    final apiIndex = path.lastIndexOf('/api/');
    if (apiIndex < 0) return false;
    var endpoint = path.substring(apiIndex + 5);
    while (endpoint.endsWith('/')) {
      endpoint = endpoint.substring(0, endpoint.length - 1);
    }
    if (endpoint.isEmpty) return false;
    final segments = endpoint.split('/');
    if (segments.length == 1 && segments[0] == 'sessions') {
      return true;
    }
    if (segments.length == 2 &&
        segments[0] == 'sessions' &&
        segments[1].isNotEmpty &&
        segments[1] != 'search' &&
        segments[1] != 'stats') {
      return true;
    }
    if (segments.length == 3 &&
        segments[0] == 'sessions' &&
        segments[1].isNotEmpty &&
        segments[1] != 'empty' &&
        segments[2] == 'messages') {
      return true;
    }
    if (segments.length == 2 &&
        segments[0] == 'projects' &&
        segments[1] == 'tree') {
      return true;
    }
    if (segments.length == 3 &&
        segments[0] == 'profiles' &&
        segments[1] == 'projects' &&
        segments[2] == 'tree') {
      return true;
    }
    return false;
  }

  Future<http.Response> request(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    int? maxBytes,
    Duration? inactivityTimeout,
    String? scopeIdentity,
    bool bypassCache = false,
  }) async {
    final normalizedMethod = method.toUpperCase();
    final callerSuppliedIfNoneMatch = _headerValue(headers, 'if-none-match') != null;
    final eligible =
        normalizedMethod == 'GET' &&
        _maxCacheEntries > 0 &&
        !callerSuppliedIfNoneMatch &&
        isConditionalEndpoint(uri);

    for (var attempt = 0; ; attempt++) {
      final generation = _cacheGeneration;
      final cacheKey = eligible
          ? _EtagCacheKey(
              scope: scopeIdentity ?? _scopeIdentity ?? '',
              authFingerprint: _authFingerprint(headers),
              uri: uri.toString(),
            )
          : null;
      final cached = (cacheKey != null && !bypassCache)
          ? _peekCache(cacheKey)
          : null;
      final requestHeaders = cached != null
          ? <String, String>{...headers, 'If-None-Match': cached.etag}
          : headers;
      try {
        final response = await _request(
          method,
          uri,
          headers: requestHeaders,
          body: body,
          maxBytes: maxBytes,
          inactivityTimeout: inactivityTimeout ?? timeout,
        );
        if (cacheKey == null) return response;
        return _reconcileCache(
          cacheKey,
          cached,
          response,
          generation: generation,
          maxBytes: maxBytes,
        );
      } on http.ClientException catch (failure) {
        // A pooled HTTP connection can fail independently of the live chat.
        // Retry an idempotent read once before publishing an access failure.
        // Cancellation belongs to the caller and must never restart its I/O.
        if (normalizedMethod != 'GET' ||
            attempt != 0 ||
            _closed ||
            failure is http.RequestAbortedException) {
          rethrow;
        }
      }
    }
  }

  _EtagCacheEntry? _peekCache(_EtagCacheKey key) => _etagCache[key];

  void _touchCache(_EtagCacheKey key, _EtagCacheEntry entry) {
    _etagCache.remove(key);
    _etagCache[key] = entry;
    while (_etagCache.length > _maxCacheEntries) {
      _etagCache.remove(_etagCache.keys.first);
    }
  }

  http.Response _reconcileCache(
    _EtagCacheKey key,
    _EtagCacheEntry? cached,
    http.Response response, {
    required int generation,
    int? maxBytes,
  }) {
    if (_closed || _cacheGeneration != generation) return response;
    if (response.statusCode == 304 && cached != null) {
      if (maxBytes != null && cached.bodyBytes.length > maxBytes) {
        throw const DashboardReadTooLarge();
      }
      final updatedEtag = _headerValue(response.headers, 'etag')?.trim();
      final effectiveEtag =
          (updatedEtag != null && updatedEtag.isNotEmpty)
              ? updatedEtag
              : cached.etag;
      final refreshedEntry = _EtagCacheEntry(
        etag: effectiveEtag,
        bodyBytes: cached.bodyBytes,
        contentType: cached.contentType,
      );
      _touchCache(key, refreshedEntry);
      final synthesizedHeaders = <String, String>{
        if (cached.contentType != null) 'content-type': cached.contentType!,
        'etag': effectiveEtag,
        ...response.headers,
      };
      return http.Response.bytes(
        Uint8List.fromList(cached.bodyBytes),
        200,
        headers: synthesizedHeaders,
        request: response.request,
        reasonPhrase: 'OK',
      );
    }
    if (response.statusCode == 200) {
      final etag = _headerValue(response.headers, 'etag')?.trim();
      if (etag != null &&
          etag.isNotEmpty &&
          response.bodyBytes.length <= _maxCachedEntryBytes) {
        _touchCache(
          key,
          _EtagCacheEntry(
            etag: etag,
            bodyBytes: Uint8List.fromList(response.bodyBytes),
            contentType: _headerValue(response.headers, 'content-type'),
          ),
        );
      } else {
        _etagCache.remove(key);
      }
    } else if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        response.statusCode == 404 ||
        response.statusCode == 410) {
      _etagCache.remove(key);
    }
    return response;
  }

  static String? _headerValue(Map<String, String> headers, String lowerName) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lowerName) {
        return entry.value;
      }
    }
    return null;
  }

  static const _ignoredAuthFingerprintHeaders = {
    'content-type',
    'accept',
    'accept-encoding',
    'if-none-match',
    'user-agent',
    'connection',
    'keep-alive',
    'host',
  };

  /// Captures an opaque SHA-256 digest of auth/proxy-identifying headers so
  /// credential or connection header changes never collide with cached entries
  /// from another session without retaining raw credentials in cache keys.
  static String _authFingerprint(Map<String, String> headers) {
    if (headers.isEmpty) return '';
    final entries = <MapEntry<String, String>>[];
    for (final entry in headers.entries) {
      final lower = entry.key.toLowerCase();
      if (_ignoredAuthFingerprintHeaders.contains(lower)) continue;
      entries.add(MapEntry(lower, entry.value));
    }
    if (entries.isEmpty) return '';
    entries.sort((a, b) => a.key.compareTo(b.key));
    final canonical = entries.map((e) => '${e.key}=${e.value}').join('\n');
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  Future<http.Response> _request(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    int? maxBytes,
    required Duration inactivityTimeout,
  }) async {
    if (_closed) throw http.RequestAbortedException(uri);
    final abort = Completer<void>();
    _pending.add(abort);
    void cancel() {
      if (!abort.isCompleted) abort.complete();
    }

    final request =
        http.AbortableRequest(method, uri, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll(headers);
    if (body != null) request.body = body;
    final result = Completer<http.Response>();
    Timer? inactivity;
    void progress() {
      if (abort.isCompleted || result.isCompleted) return;
      inactivity?.cancel();
      inactivity = Timer(inactivityTimeout, () {
        if (result.isCompleted) return;
        result.completeError(DashboardReadTimeout(inactivityTimeout));
        cancel();
      });
    }

    progress();
    unawaited(
      _receive(request, abort, maxBytes, progress).then<void>(
        (response) {
          if (!result.isCompleted) result.complete(response);
        },
        onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        },
      ),
    );
    try {
      return await result.future;
    } finally {
      inactivity?.cancel();
      cancel();
      _pending.remove(abort);
    }
  }

  Future<http.Response> _receive(
    http.AbortableRequest request,
    Completer<void> abort,
    int? maxBytes,
    void Function() progress,
  ) async {
    final streamed = await client.send(request);
    progress();
    if (abort.isCompleted ||
        maxBytes != null &&
            streamed.contentLength != null &&
            streamed.contentLength! > maxBytes) {
      await streamed.stream.listen(null).cancel();
      if (abort.isCompleted) throw http.RequestAbortedException(request.url);
      throw const DashboardReadTooLarge();
    }
    final result = Completer<http.Response>();
    final bytes = BytesBuilder(copy: false);
    var received = 0;
    late final StreamSubscription<List<int>> subscription;
    subscription = streamed.stream.listen(
      (chunk) {
        if (result.isCompleted) return;
        received += chunk.length;
        if (maxBytes != null && received > maxBytes) {
          result.completeError(const DashboardReadTooLarge());
          unawaited(subscription.cancel());
        } else {
          if (chunk.isNotEmpty) progress();
          bytes.add(chunk);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      },
      onDone: () {
        if (!result.isCompleted) {
          result.complete(
            http.Response.bytes(
              bytes.takeBytes(),
              streamed.statusCode,
              headers: streamed.headers,
              request: request,
              reasonPhrase: streamed.reasonPhrase,
            ),
          );
        }
      },
      cancelOnError: true,
    );
    unawaited(
      abort.future.then((_) async {
        if (!result.isCompleted) {
          result.completeError(http.RequestAbortedException(request.url));
        }
        await subscription.cancel();
      }),
    );
    return result.future;
  }

  void close() {
    _closed = true;
    clearCache();
    for (final abort in _pending.toList()) {
      if (!abort.isCompleted) abort.complete();
    }
  }
}

class _EtagCacheKey {
  const _EtagCacheKey({
    required this.scope,
    required this.authFingerprint,
    required this.uri,
  });

  final String scope;
  final String authFingerprint;
  final String uri;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _EtagCacheKey &&
          scope == other.scope &&
          authFingerprint == other.authFingerprint &&
          uri == other.uri;

  @override
  int get hashCode => Object.hash(scope, authFingerprint, uri);
}

class _EtagCacheEntry {
  const _EtagCacheEntry({
    required this.etag,
    required this.bodyBytes,
    required this.contentType,
  });

  final String etag;
  final Uint8List bodyBytes;
  final String? contentType;
}

class DashboardReadTooLarge implements Exception {
  const DashboardReadTooLarge();
}
