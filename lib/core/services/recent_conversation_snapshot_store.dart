import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../models/recent_conversation.dart';

/// Best-effort disk cache for rendered Recents carousel card PNGs.
/// Restored pixels appear immediately on cold start while fresh previews
/// reconcile in the background, and headless tests cleanly no-op.
final class RecentConversationSnapshotStore {
  RecentConversationSnapshotStore({
    Future<Directory?> Function()? directoryProvider,
    this.maxFiles = 12,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectory,
       isDisabled =
           directoryProvider == null &&
           Platform.environment.containsKey('FLUTTER_TEST');

  static final RecentConversationSnapshotStore shared =
      RecentConversationSnapshotStore();

  final Future<Directory?> Function() _directoryProvider;
  final int maxFiles;
  final bool isDisabled;
  Future<Directory?>? _dirFuture;

  static Future<Directory?> _defaultDirectory() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    try {
      final temp = await getTemporaryDirectory();
      final dir = Directory('${temp.path}/wing_carousel_snapshots_v1');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> _directory() => _dirFuture ??= _directoryProvider();

  Future<bool> get available async =>
      !isDisabled && (await _directory()) != null;

  static String _keyHash(RecentConversationKey key, Object environment) {
    final identity = key.chat != null
        ? 'chat|${key.chat!.workspace.connectionIdentity}|${key.chat!.workspace.profileName}|${key.chat!.sessionId}'
        : 'group|${key.group}';
    final raw = '$identity|$environment';
    var h1 = 0xcbf29ce484222325;
    var h2 = 0x84222325cbf29ce4;
    for (final byte in utf8.encode(raw)) {
      h1 ^= byte;
      h1 = (h1 * 0x100000001b3) & 0x7fffffffffffffff;
      h2 ^= byte ^ 0x5a;
      h2 = (h2 * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return '${h1.toRadixString(16).padLeft(16, '0')}_${h2.toRadixString(16).padLeft(16, '0')}.png';
  }

  Future<Uint8List?> readPng(
    RecentConversationKey key,
    Object environment,
  ) async {
    try {
      final dir = await _directory();
      if (dir == null) return null;
      final file = File('${dir.path}/${_keyHash(key, environment)}');
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  void writePng(
    RecentConversationKey key,
    Object environment,
    Uint8List bytes,
  ) {
    if (bytes.isEmpty) return;
    unawaited(_writeAsync(key, environment, bytes));
  }

  Future<void> _writeAsync(
    RecentConversationKey key,
    Object environment,
    Uint8List bytes,
  ) async {
    try {
      final dir = await _directory();
      if (dir == null) return;
      final fileName = _keyHash(key, environment);
      final target = File('${dir.path}/$fileName');
      final tmp = File('${dir.path}/$fileName.tmp');
      await tmp.writeAsBytes(bytes, flush: false);
      await tmp.rename(target.path);
      final files = <File>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.png')) {
          files.add(entity);
        }
      }
      if (files.length > maxFiles) {
        final stats = await Future.wait(
          files.map((file) async => (file, await file.lastModified())),
        );
        stats.sort((a, b) => b.$2.compareTo(a.$2));
        for (final entry in stats.skip(maxFiles)) {
          unawaited(
            entry.$1.delete().catchError((Object _, StackTrace _) => entry.$1),
          );
        }
      }
    } catch (_) {
      // Best-effort cache; offscreen capture remains authoritative.
    }
  }
}
