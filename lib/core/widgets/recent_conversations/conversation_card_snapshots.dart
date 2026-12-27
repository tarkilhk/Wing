import 'dart:async';
import 'dart:ui' as ui;

import '../../models/recent_conversation.dart';
import '../../services/recent_conversation_snapshot_store.dart';
import '../../services/recent_conversation_snapshots.dart';

/// Rendering adapter. Image retention, eviction and disposal belong to the
/// workspace catalog; this borrower only supplies and reads raster resources.
final class ConversationCardSnapshots {
  ConversationCardSnapshots(
    this._cache, {
    required this.environment,
    required this.liveEnvironment,
    RecentConversationSnapshotStore? diskStore,
  }) : _diskStore = diskStore ?? RecentConversationSnapshotStore.shared;

  /// Sentinel revision for snapshots restored from the best-effort disk cache.
  /// Displays immediately on cold start while allowing fresh captures to replace it.
  static final Object diskRestoredRevision = Object();

  final RecentConversationSnapshots _cache;
  final Object Function() environment, liveEnvironment;
  final RecentConversationSnapshotStore _diskStore;
  final _restoring = <RecentConversationKey>{};

  int get byteLimit => _cache.byteLimit;
  Iterable<RecentConversationKey> get keys => {
    ..._cache.keysFor(environment()),
    ..._cache.keysFor(liveEnvironment()),
  };

  ui.Image? imageFor(RecentConversationKey key) {
    final resource =
        _cache.snapshotFor(key, environment: liveEnvironment()) ??
        _cache.snapshotFor(key, environment: environment());
    return (resource as _ImageSnapshot?)?.image;
  }

  bool isLive(RecentConversationKey key) =>
      _cache.isLive(key, environment: liveEnvironment());
  Object? revisionFor(RecentConversationKey key) =>
      _cache.revisionFor(key, environment: liveEnvironment()) ??
      _cache.revisionFor(key, environment: environment());

  void reserve(int bytes) => _cache.reserve(bytes);
  void release(int bytes) => _cache.release(bytes);
  void retain(Set<RecentConversationKey> keys) => _cache.retain(keys);

  /// Restores a previously captured card image from disk into the workspace
  /// snapshot cache if no in-memory image is present yet.
  Future<bool> restoreFromDisk(RecentConversationKey key) async {
    if (_diskStore.isDisabled || imageFor(key) != null || !_restoring.add(key)) {
      return false;
    }
    final env = environment();
    try {
      final png = await _diskStore.readPng(key, env);
      if (png == null || environment() != env || imageFor(key) != null) {
        return false;
      }
      final codec = await ui.instantiateImageCodec(png);
      try {
        final frame = await codec.getNextFrame();
        final decoded = frame.image;
        if (environment() != env || imageFor(key) != null) {
          decoded.dispose();
          return false;
        }
        _cache.record(
          key,
          _ImageSnapshot(decoded),
          live: false,
          revision: diskRestoredRevision,
          environment: env,
        );
        return imageFor(key) != null;
      } finally {
        codec.dispose();
      }
    } catch (_) {
      return false;
    } finally {
      _restoring.remove(key);
    }
  }

  void record(
    RecentConversationKey key,
    ui.Image image, {
    required bool live,
    required Object revision,
  }) {
    final env = environment();
    ui.Image? persistClone;
    if (!_diskStore.isDisabled && !identical(revision, diskRestoredRevision)) {
      try {
        persistClone = image.clone();
      } catch (_) {
        persistClone = null;
      }
    }
    _cache.record(
      key,
      _ImageSnapshot(image),
      live: live,
      revision: revision,
      environment: live ? liveEnvironment() : env,
    );
    if (persistClone != null) {
      unawaited(_persistSnapshot(key, env, persistClone));
    }
  }

  Future<void> _persistSnapshot(
    RecentConversationKey key,
    Object env,
    ui.Image clone,
  ) async {
    try {
      if (!await _diskStore.available) return;
      final data = await clone.toByteData(format: ui.ImageByteFormat.png);
      if (data != null && data.lengthInBytes > 0) {
        _diskStore.writePng(key, env, data.buffer.asUint8List());
      }
    } catch (_) {
      // Best-effort persistence; never blocks UI capture or animations.
    } finally {
      clone.dispose();
    }
  }
}

final class _ImageSnapshot implements RecentConversationSnapshot {
  _ImageSnapshot(this.image);
  final ui.Image image;
  @override
  int get byteSize => image.width * image.height * 4;
  @override
  void dispose() => image.dispose();
}
