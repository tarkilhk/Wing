import 'package:flutter/foundation.dart';

import '../models/server_reference.dart';
import 'server_files_repository.dart';

/// A filesystem-browser visit, backed by the same managed files owner as @.
final class ServerFilesBrowser extends ChangeNotifier {
  factory ServerFilesBrowser({
    required ServerFilesRepository files,
    required bool Function() isCurrent,
  }) => ServerFilesBrowser._(files, isCurrent);

  ServerFilesBrowser._(this._files, this._isCurrent);

  final ServerFilesRepository _files;
  final bool Function() _isCurrent;
  ServerReferenceDirectory? _directory;
  ServerReferenceDirectory? get directory => _directory;
  List<ServerReferenceEntry> get entries =>
      List.unmodifiable(_directory?.entries ?? const []);
  List<ServerReferenceEntry> get folders => List.unmodifiable(
    _directory?.entries.where((entry) => entry.directory) ?? const [],
  );
  List<ServerReferenceEntry> get files => List.unmodifiable(
    _directory?.entries.where((entry) => !entry.directory) ?? const [],
  );
  String? _fingerprintDirectory;
  Map<String, (int?, double?)> _fingerprints = const {};
  final Set<String> _changedPaths = <String>{};
  Set<String> get changedPaths => Set.unmodifiable(_changedPaths);
  bool _loading = false;
  bool _creating = false;
  bool get busy => _loading || _creating;
  bool get creating => _creating;
  bool get canCreate =>
      !busy && _active && _directory != null && _files.write != null;
  bool get canSelect => !busy && _directory != null && _active;
  String? _requested;
  String? get displayedPath => _loading ? _requested : _directory?.path;
  String? _error;
  String? get error => _error;
  int _generation = 0;
  bool _disposed = false;
  bool get _active => !_disposed && _isCurrent();
  String? _retryPath;
  bool _retryRecordsHistory = true;
  bool _pendingForward = false;
  final List<String> _history = <String>[];

  bool get canGoBack =>
      _active &&
      (_history.isNotEmpty ||
          (_loading && _pendingForward && _directory != null));

  void clearChangedPath(String path) {
    if (_changedPaths.remove(path) && !_disposed) {
      notifyListeners();
    }
  }

  void recordKnownEntry(ServerReferenceEntry entry) {
    if (entry.directory) return;
    if (_fingerprintDirectory != null &&
        ServerReferencePath.pathContext.dirname(entry.path) ==
            _fingerprintDirectory) {
      _fingerprints = {..._fingerprints, entry.path: (entry.size, entry.mtime)};
      if (_changedPaths.remove(entry.path) && !_disposed) {
        notifyListeners();
      }
    }
  }

  Future<void> open([String? path]) =>
      _creating ? Future.value() : _load(path, recordHistory: true);

  Future<void> _load(String? path, {required bool recordHistory}) async {
    if (!_active) return;
    final generation = ++_generation;
    _requested = path;
    _retryPath = path;
    _retryRecordsHistory = recordHistory;
    _pendingForward =
        recordHistory && _directory != null && path != _directory!.path;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final listing = await _files.directory(path);
      if (!_active || generation != _generation) return;
      final previousPath = _directory?.path;
      if (recordHistory &&
          previousPath != null &&
          listing.path != previousPath) {
        final existingIndex = _history.indexOf(listing.path);
        if (existingIndex >= 0) {
          _history.removeRange(existingIndex, _history.length);
        } else {
          _history.add(previousPath);
        }
      }
      final nextFingerprints = <String, (int?, double?)>{
        for (final entry in listing.entries)
          if (!entry.directory) entry.path: (entry.size, entry.mtime),
      };
      if (_fingerprintDirectory == listing.path) {
        _changedPaths.removeWhere((p) => !nextFingerprints.containsKey(p));
        for (final pair in nextFingerprints.entries) {
          final previous = _fingerprints[pair.key];
          if (previous != null && previous != pair.value) {
            _changedPaths.add(pair.key);
          }
        }
      } else {
        _fingerprintDirectory = listing.path;
        _changedPaths.clear();
      }
      _fingerprints = nextFingerprints;
      _directory = listing;
    } catch (_) {
      if (!_active || generation != _generation) return;
      _error = 'Could not open this folder. Check access and try again.';
    } finally {
      if (!_disposed && generation == _generation) {
        _loading = false;
        _pendingForward = false;
        notifyListeners();
      }
    }
  }

  Future<void> refresh() => _creating
      ? Future.value()
      : _load(_directory?.path, recordHistory: false);

  Future<void> retry() => _creating
      ? Future.value()
      : _load(_retryPath, recordHistory: _retryRecordsHistory);

  Future<void> up() async {
    final parent = _directory?.parent;
    if (parent != null && !busy) await open(parent);
  }

  Future<bool> goBack() async {
    if (!_active || _creating) return false;
    if (_loading && _pendingForward && _directory != null) {
      _generation++;
      _loading = false;
      _pendingForward = false;
      _requested = null;
      _error = null;
      notifyListeners();
      return true;
    }
    if (_history.isEmpty) return false;
    final previous = _history.removeLast();
    await _load(previous, recordHistory: false);
    return true;
  }

  Future<bool> createFolder(String name) async {
    final directory = _directory;
    if (!canCreate || directory == null) return false;
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed == '.' ||
        trimmed == '..' ||
        trimmed.contains('/') ||
        ServerReferencePath.pathContext.basename(trimmed) != trimmed ||
        trimmed.contains('\\')) {
      _error = 'Enter a folder name without path separators.';
      notifyListeners();
      return false;
    }
    _creating = true;
    _error = null;
    notifyListeners();
    try {
      final path = ServerReferencePath.pathContext.join(
        directory.path,
        trimmed,
      );
      final confirmed = await _files.createDirectory(
        path,
        canDispatch: () => _active,
      );
      if (!_active) return false;
      await _load(confirmed, recordHistory: true);
      return _active && _error == null;
    } catch (error) {
      if (_active) {
        _error = error is StateError
            ? error.message.toString()
            : 'Could not create this folder. Check access and try again.';
      }
      return false;
    } finally {
      if (!_disposed) {
        _creating = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
