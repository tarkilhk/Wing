import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'attachment_image_preflight.dart';
import 'attachment_image_worker.dart';
import 'bot_avatar_io.dart';
import 'connection_manager.dart';

typedef ConnectionIconPicker = Future<Uint8List?> Function();
typedef ConnectionIconPreparer =
    Future<({String contentType, Uint8List bytes})> Function(Uint8List rawBytes);

typedef ConnectionIconJsonRequest =
    Future<Map<String, dynamic>> Function(
      String method,
      String endpoint,
      Map<String, String> query,
      Map<String, dynamic>? body,
    );

typedef ConnectionIconBytesDownload =
    Future<({Uint8List bytes, String? contentDisposition})> Function(
      String endpoint,
      Map<String, String> query,
    );

/// Minimal host-scoped transport contract implemented by
/// [AdministrationRepository] without introducing a library cycle.
abstract interface class ConnectionIconServer {
  String get connectionIdentity;
  ConnectionIconJsonRequest get request;
  ConnectionIconBytesDownload? get downloadBytes;
}

/// Normalizes a connection ID, MCP server name, or env key into a safe slug
/// accepted by Wing Companion's `/connection-icons/v1/{slug}` endpoint.
///
/// Returns `null` when [rawId] contains no valid slug characters.
String? normalizeConnectionIconSlug(String rawId) {
  final lower = rawId.trim().toLowerCase();
  if (lower.isEmpty) return null;
  var slug = lower
      .replaceAll(RegExp(r'[^a-z0-9_.-]+'), '-')
      .replaceAll(RegExp(r'\.{2,}'), '.')
      .replaceAll(RegExp(r'^[^a-z0-9]+'), '')
      .replaceAll(RegExp(r'[-_.]+$'), '');
  if (slug.isEmpty) return null;
  if (slug.length > 80) {
    slug = slug.substring(0, 80).replaceAll(RegExp(r'[-_.]+$'), '');
  }
  if (slug.isEmpty || !RegExp(r'^[a-z0-9][a-z0-9_.-]{0,79}$').hasMatch(slug)) {
    return null;
  }
  return slug;
}

/// Best-effort disk cache for custom connection icon bytes, keyed by
/// `(connectionIdentity, slug, sha256Hash)`.
final class ConnectionIconDiskCache {
  ConnectionIconDiskCache({
    Future<Directory?> Function()? directoryProvider,
    this.maxFiles = 128,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectory,
       isDisabled =
           directoryProvider == null &&
           Platform.environment.containsKey('FLUTTER_TEST');

  static final ConnectionIconDiskCache shared = ConnectionIconDiskCache();

  final Future<Directory?> Function() _directoryProvider;
  final int maxFiles;
  final bool isDisabled;
  Future<Directory?>? _dirFuture;

  static Future<Directory?> _defaultDirectory() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    try {
      final temp = await getTemporaryDirectory();
      final dir = Directory('${temp.path}/wing_connection_icons_v1');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> _directory() => _dirFuture ??= _directoryProvider();

  static String _fnv1a64Hex(String input) {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(input)) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  static String _prefixFor(String hostIdentity, String slug) =>
      '${_fnv1a64Hex(hostIdentity)}_$slug';

  static String _fileName(String hostIdentity, String slug, String hash) {
    final shortHash = hash.length > 16 ? hash.substring(0, 16) : hash;
    return '${_prefixFor(hostIdentity, slug)}_$shortHash.img';
  }

  Future<Uint8List?> read(
    String hostIdentity,
    String slug,
    String hash,
  ) async {
    if (isDisabled || hash.isEmpty) return null;
    try {
      final dir = await _directory();
      if (dir == null) return null;
      final file = File('${dir.path}/${_fileName(hostIdentity, slug, hash)}');
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  void write(String hostIdentity, String slug, String hash, Uint8List bytes) {
    if (isDisabled || hash.isEmpty || bytes.isEmpty) return;
    unawaited(_writeAsync(hostIdentity, slug, hash, bytes));
  }

  void delete(String hostIdentity, String slug) {
    if (isDisabled) return;
    unawaited(_deleteAsync(hostIdentity, slug));
  }

  Future<void> _writeAsync(
    String hostIdentity,
    String slug,
    String hash,
    Uint8List bytes,
  ) async {
    try {
      final dir = await _directory();
      if (dir == null) return;
      final prefix = '${_prefixFor(hostIdentity, slug)}_';
      final targetName = _fileName(hostIdentity, slug, hash);
      final target = File('${dir.path}/$targetName');
      final tmp = File('${dir.path}/$targetName.tmp');
      await tmp.writeAsBytes(bytes, flush: false);
      await tmp.rename(target.path);
      final entries = <File>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (name.endsWith('.tmp')) continue;
        if (name.startsWith(prefix) && name != targetName) {
          unawaited(
            entity.delete().catchError((Object _, StackTrace _) => entity),
          );
          continue;
        }
        entries.add(entity);
      }
      if (entries.length > maxFiles) {
        final stats = await Future.wait(
          entries.map((file) async => (file, await file.lastModified())),
        );
        stats.sort((a, b) => b.$2.compareTo(a.$2));
        for (final entry in stats.skip(maxFiles)) {
          unawaited(
            entry.$1.delete().catchError((Object _, StackTrace _) => entry.$1),
          );
        }
      }
    } catch (_) {
      // Best-effort cache; plugin storage on the Hermes host is authoritative.
    }
  }

  Future<void> _deleteAsync(String hostIdentity, String slug) async {
    try {
      final dir = await _directory();
      if (dir == null) return;
      final prefix = '${_prefixFor(hostIdentity, slug)}_';
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (name.startsWith(prefix)) {
          unawaited(
            entity.delete().catchError((Object _, StackTrace _) => entity),
          );
        }
      }
    } catch (_) {
      // Ignore cache cleanup errors.
    }
  }
}

class _HostIconState {
  bool? pluginSupported;
  bool refreshing = false;
  DateTime? lastSyncedAt;
  final Map<String, String> manifestHashes = {};
  final Map<String, String> loadedHashes = {};
  final Map<String, Uint8List> bytes = {};
  final Map<String, int> mutationRevisions = {};
  final Set<String> downloading = {};
  final Set<String> busy = {};
  final Map<String, String> errors = {};
}

/// Host-keyed store for cross-device custom connection icons backed by
/// Wing Companion's `/api/plugins/wing/connection-icons/v1` API and a local
/// hash-addressed disk cache.
class ConnectionCustomIconStore extends ChangeNotifier {
  ConnectionCustomIconStore({
    ConnectionIconDiskCache? diskCache,
    ConnectionIconPicker? pickImage,
    ConnectionIconPreparer? prepareImage,
    DateTime Function()? clock,
  }) : _diskCache = diskCache ?? ConnectionIconDiskCache.shared,
       // ignore: prefer_initializing_formals
       _pickImage = pickImage,
       // ignore: prefer_initializing_formals
       _prepareImage = prepareImage,
       _clock = clock ?? DateTime.now;

  static final ConnectionCustomIconStore shared = ConnectionCustomIconStore();

  static const int maxIconBytes = 45 * 1024;
  static const String basePath = 'plugins/wing/connection-icons/v1';
  static String iconEndpoint(String slug) =>
      '$basePath/${Uri.encodeComponent(slug)}';

  final ConnectionIconDiskCache _diskCache;
  final ConnectionIconPicker? _pickImage;
  final ConnectionIconPreparer? _prepareImage;
  final DateTime Function() _clock;
  final Map<String, _HostIconState> _hosts = {};

  _HostIconState _stateFor(String hostIdentity) =>
      _hosts.putIfAbsent(hostIdentity, _HostIconState.new);

  /// Whether the Wing Companion connection-icons endpoint is available on
  /// [hostIdentity] (`null` before first check, `false` on HTTP 404/405).
  bool? pluginSupportedFor(String hostIdentity) =>
      _hosts[hostIdentity]?.pluginSupported;

  /// Returns cached custom icon image bytes for [rawId] on [hostIdentity],
  /// or `null` when no custom icon is set or loaded.
  Uint8List? bytesFor(String hostIdentity, String rawId) {
    final slug = normalizeConnectionIconSlug(rawId);
    if (slug == null) return null;
    return _hosts[hostIdentity]?.bytes[slug];
  }

  /// True when a custom icon is registered in the host manifest or loaded for
  /// [rawId] on [hostIdentity].
  bool hasCustomIcon(String hostIdentity, String rawId) {
    final slug = normalizeConnectionIconSlug(rawId);
    if (slug == null) return false;
    final state = _hosts[hostIdentity];
    if (state == null) return false;
    return state.bytes.containsKey(slug) ||
        state.manifestHashes.containsKey(slug);
  }

  bool isBusy(String hostIdentity, String rawId) {
    final slug = normalizeConnectionIconSlug(rawId);
    if (slug == null) return false;
    return _hosts[hostIdentity]?.busy.contains(slug) ?? false;
  }

  String? errorFor(String hostIdentity, String rawId) {
    final slug = normalizeConnectionIconSlug(rawId);
    if (slug == null) return null;
    return _hosts[hostIdentity]?.errors[slug];
  }

  void clearError(String hostIdentity, String rawId) {
    final slug = normalizeConnectionIconSlug(rawId);
    if (slug == null) return;
    if (_hosts[hostIdentity]?.errors.remove(slug) != null) {
      notifyListeners();
    }
  }

  /// Picks a PNG, JPEG, or WebP image from the device using Wing's bounded
  /// preflight picker.
  Future<Uint8List?> pickImage() {
    final custom = _pickImage;
    if (custom != null) return custom();
    return BotAvatarIo().pick(maxBytes: maxRoomPictureInputBytes);
  }

  /// Crops, strips metadata, and compresses [rawBytes] into a <= 256 px and
  /// <= 45 KB PNG or JPEG ready for Wing Companion's icon store.
  Future<({String contentType, Uint8List bytes})> prepareIcon(
    Uint8List rawBytes,
  ) async {
    final custom = _prepareImage;
    if (custom != null) return custom(rawBytes);
    final encoded = await compute(encodeRoomThumbnail, (
      rawBytes,
      maxIconBytes,
    ));
    final contentType = detectIconMimeType(encoded);
    if (contentType == null) {
      throw const FormatException('Prepared icon image format is unsupported.');
    }
    return (contentType: contentType, bytes: encoded);
  }

  static String? detectIconMimeType(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    return null;
  }

  static bool _isPluginAbsentError(Object error) {
    if (error is DashboardHttpException &&
        (error.statusCode == 404 || error.statusCode == 405)) {
      return true;
    }
    final msg = error.toString().toLowerCase();
    return msg.contains('404') || msg.contains('not found');
  }

  /// Syncs the host's custom connection icon manifest and downloads any icons
  /// missing from memory and disk cache. Degrades quietly on vanilla Hermes
  /// servers without the Wing Companion plugin (`404`/`405`).
  Future<void> refresh(
    ConnectionIconServer server, {
    bool force = false,
  }) async {
    final hostId = server.connectionIdentity;
    final state = _stateFor(hostId);
    if (state.refreshing) return;
    if (!force &&
        state.lastSyncedAt != null &&
        _clock().difference(state.lastSyncedAt!) < const Duration(seconds: 20)) {
      return;
    }

    state.refreshing = true;
    final startRevisions = Map<String, int>.of(state.mutationRevisions);
    try {
      final body = await server.request('GET', basePath, const {}, null);
      state.pluginSupported = true;
      state.lastSyncedAt = _clock();

      final rawIcons = body['icons'];
      final nextHashes = <String, String>{};
      if (rawIcons is Map) {
        for (final entry in rawIcons.entries) {
          final slug = normalizeConnectionIconSlug(entry.key.toString());
          if (slug == null) continue;
          final meta = entry.value;
          if (meta is Map && meta['hash'] is String) {
            final hash = (meta['hash'] as String).trim();
            if (hash.isNotEmpty) nextHashes[slug] = hash;
          }
        }
      }

      bool mutatedSinceStart(String slug) =>
          state.busy.contains(slug) ||
          (state.mutationRevisions[slug] ?? 0) != (startRevisions[slug] ?? 0);

      var changed = false;
      final removedSlugs = state.manifestHashes.keys
          .where((slug) => !nextHashes.containsKey(slug))
          .toList();
      for (final slug in removedSlugs) {
        if (mutatedSinceStart(slug)) continue;
        state.manifestHashes.remove(slug);
        state.loadedHashes.remove(slug);
        state.bytes.remove(slug);
        _diskCache.delete(hostId, slug);
        changed = true;
      }

      final toLoad = <(String, String)>[];
      for (final entry in nextHashes.entries) {
        final slug = entry.key;
        final hash = entry.value;
        if (mutatedSinceStart(slug)) continue;
        final prevManifest = state.manifestHashes[slug];
        if (prevManifest != hash) {
          state.manifestHashes[slug] = hash;
          changed = true;
        }
        if (state.loadedHashes[slug] != hash || !state.bytes.containsKey(slug)) {
          toLoad.add((slug, hash));
        }
      }

      if (changed) notifyListeners();

      // Bound concurrent icon downloads to 4 at a time.
      const maxConcurrent = 4;
      for (var i = 0; i < toLoad.length; i += maxConcurrent) {
        final batch = toLoad.sublist(
          i,
          i + maxConcurrent > toLoad.length ? toLoad.length : i + maxConcurrent,
        );
        await Future.wait([
          for (final (slug, hash) in batch)
            _hydrateIcon(server, hostId, state, slug, hash),
        ]);
      }
    } catch (error) {
      state.lastSyncedAt = _clock();
      if (_isPluginAbsentError(error)) {
        final wasDifferent = state.pluginSupported != false;
        state.pluginSupported = false;
        if (wasDifferent) notifyListeners();
      }
    } finally {
      state.refreshing = false;
    }
  }

  Future<void> _hydrateIcon(
    ConnectionIconServer server,
    String hostId,
    _HostIconState state,
    String slug,
    String hash,
  ) async {
    if (state.downloading.contains(slug)) return;
    state.downloading.add(slug);
    try {
      final cached = await _diskCache.read(hostId, slug, hash);
      if (cached != null &&
          cached.length <= maxIconBytes &&
          state.manifestHashes[slug] == hash) {
        state.bytes[slug] = cached;
        state.loadedHashes[slug] = hash;
        notifyListeners();
        return;
      }

      final download = server.downloadBytes;
      if (download == null) return;
      final result = await download(iconEndpoint(slug), const {});
      if (result.bytes.isEmpty ||
          result.bytes.length > maxIconBytes ||
          detectIconMimeType(result.bytes) == null) {
        return;
      }
      if (state.manifestHashes[slug] != hash) return;
      state.bytes[slug] = result.bytes;
      state.loadedHashes[slug] = hash;
      _diskCache.write(hostId, slug, hash, result.bytes);
      notifyListeners();
    } catch (_) {
      // Non-fatal: built-in vector/monogram remains visible until next refresh.
    } finally {
      state.downloading.remove(slug);
    }
  }

  /// Prepares and uploads a custom icon for [rawId] to Wing Companion on
  /// [server], updating local memory and disk caches immediately on success.
  Future<bool> upload(
    ConnectionIconServer server,
    String rawId,
    Uint8List rawBytes,
  ) async {
    final slug = normalizeConnectionIconSlug(rawId);
    if (slug == null) return false;
    final hostId = server.connectionIdentity;
    final state = _stateFor(hostId);
    if (state.busy.contains(slug)) return false;

    state.busy.add(slug);
    state.errors.remove(slug);
    notifyListeners();
    try {
      final prepared = await prepareIcon(rawBytes);
      final resp = await server.request('PUT', iconEndpoint(slug), const {}, {
        'data_base64': base64Encode(prepared.bytes),
        'content_type': prepared.contentType,
      });
      final hash = (resp['hash'] is String && (resp['hash'] as String).isNotEmpty)
          ? (resp['hash'] as String).trim()
          : 'local_${prepared.bytes.length}';
      state.mutationRevisions[slug] = (state.mutationRevisions[slug] ?? 0) + 1;
      state.pluginSupported = true;
      state.manifestHashes[slug] = hash;
      state.loadedHashes[slug] = hash;
      state.bytes[slug] = prepared.bytes;
      state.errors.remove(slug);
      _diskCache.write(hostId, slug, hash, prepared.bytes);
      return true;
    } catch (error) {
      if (_isPluginAbsentError(error)) {
        state.pluginSupported = false;
        state.errors[slug] =
            'Update or install the Wing Companion plugin on this server to sync custom icons.';
      } else {
        state.errors[slug] = _friendlyError(
          error,
          fallback: 'Could not upload custom icon. Try again.',
        );
      }
      return false;
    } finally {
      state.busy.remove(slug);
      notifyListeners();
    }
  }

  /// Removes a custom icon for [rawId] from Wing Companion on [server] and
  /// reverts the badge to its built-in vector or monogram.
  Future<bool> remove(ConnectionIconServer server, String rawId) async {
    final slug = normalizeConnectionIconSlug(rawId);
    if (slug == null) return false;
    final hostId = server.connectionIdentity;
    final state = _stateFor(hostId);
    if (state.busy.contains(slug)) return false;

    state.busy.add(slug);
    state.errors.remove(slug);
    notifyListeners();
    try {
      await server.request('DELETE', iconEndpoint(slug), const {}, null);
      state.mutationRevisions[slug] = (state.mutationRevisions[slug] ?? 0) + 1;
      state.manifestHashes.remove(slug);
      state.loadedHashes.remove(slug);
      state.bytes.remove(slug);
      state.errors.remove(slug);
      _diskCache.delete(hostId, slug);
      return true;
    } catch (error) {
      state.errors[slug] = _friendlyError(
        error,
        fallback: 'Could not remove custom icon. Try again.',
      );
      return false;
    } finally {
      state.busy.remove(slug);
      notifyListeners();
    }
  }

  static String _friendlyError(Object error, {required String fallback}) {
    if (error is FormatException && error.message.trim().isNotEmpty) {
      return error.message.trim();
    }
    if (error is StateError && error.message.trim().isNotEmpty) {
      return error.message.trim();
    }
    if (error is DashboardHttpException) {
      final detail = error.responseDetail?.toString().trim() ?? '';
      if (detail.isNotEmpty) return detail;
    }
    return fallback;
  }
}
