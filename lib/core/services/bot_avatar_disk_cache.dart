import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../models/hermes_profile.dart';

/// Best-effort disk cache for verified bot avatar PNG bytes, keyed by
/// `(connectionIdentity, profileName, revision)`. Never fails or blocks
/// headless tests where platform temp directories are unavailable.
final class BotAvatarDiskCache {
  BotAvatarDiskCache({
    Future<Directory?> Function()? directoryProvider,
    this.maxFiles = 64,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectory,
       isDisabled =
           directoryProvider == null &&
           Platform.environment.containsKey('FLUTTER_TEST');

  static final BotAvatarDiskCache shared = BotAvatarDiskCache();

  final Future<Directory?> Function() _directoryProvider;
  final int maxFiles;
  final bool isDisabled;
  Future<Directory?>? _dirFuture;

  static Future<Directory?> _defaultDirectory() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    try {
      final temp = await getTemporaryDirectory();
      final dir = Directory('${temp.path}/wing_bot_avatars_v1');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> _directory() => _dirFuture ??= _directoryProvider();

  static String _prefixFor(WorkspaceScope scope) {
    final raw = '${scope.connectionIdentity}|${scope.profileName}';
    final encoded = base64Url.encode(utf8.encode(raw)).replaceAll('=', '');
    if (encoded.length <= 72) return encoded;
    return '${encoded.substring(0, 56)}_${_fnv1a64Hex(raw)}';
  }

  static String _fileName(WorkspaceScope scope, int revision) =>
      '${_prefixFor(scope)}_r$revision.png';

  static String _fnv1a64Hex(String input) {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(input)) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  Future<Uint8List?> read(WorkspaceScope scope, int revision) async {
    try {
      final dir = await _directory();
      if (dir == null) return null;
      final file = File('${dir.path}/${_fileName(scope, revision)}');
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  void write(WorkspaceScope scope, int revision, Uint8List bytes) {
    if (isDisabled || bytes.isEmpty) return;
    unawaited(_writeAsync(scope, revision, bytes));
  }

  Future<void> _writeAsync(
    WorkspaceScope scope,
    int revision,
    Uint8List bytes,
  ) async {
    try {
      final dir = await _directory();
      if (dir == null) return;
      final prefix = '${_prefixFor(scope)}_r';
      final targetName = _fileName(scope, revision);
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
          unawaited(entity.delete().catchError((Object _, StackTrace _) => entity));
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
      // Best-effort cache; network remains authoritative.
    }
  }

  void evict(WorkspaceScope scope) {
    if (isDisabled) return;
    unawaited(_evictAsync(scope));
  }

  Future<void> _evictAsync(WorkspaceScope scope) async {
    try {
      final dir = await _directory();
      if (dir == null) return;
      final prefix = '${_prefixFor(scope)}_r';
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (name.startsWith(prefix)) {
          unawaited(entity.delete().catchError((Object _, StackTrace _) => entity));
        }
      }
    } catch (_) {
      // Best-effort cleanup.
    }
  }
}
