// Named constructor parameters keep transport seams explicit.
// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/app_preferences.dart';
import '../models/server_reference.dart';
import 'android_file_delivery_service.dart';
import 'connection_manager.dart' show DashboardRequestNotSentException;
import 'media_preview_service.dart';
import 'owned_remote_files.dart';
import 'remote_file_saver.dart';
import 'remote_files_client.dart';
import 'server_files_browser.dart';
import 'server_files_repository.dart';
import 'web_preview.dart';

@immutable
final class PickedUploadFile {
  const PickedUploadFile({
    required this.name,
    required this.bytes,
    this.mimeType,
  });

  final String name;
  final Uint8List bytes;
  final String? mimeType;
}

typedef ServerUploadFilePicker = Future<PickedUploadFile?> Function();

const int maxServerUploadBytes = 16 * 1024 * 1024;

/// Streams a user-selected Android file into memory within a 16 MiB cap for
/// stock `POST /api/files/upload`.
Future<PickedUploadFile?> pickServerUploadFile() async {
  final picked = await FilePicker.pickFile(type: FileType.any);
  if (picked == null) return null;
  final name = picked.name.trim().isEmpty ? 'upload.bin' : picked.name.trim();
  final builder = BytesBuilder(copy: false);
  var count = 0;
  await for (final chunk in picked.readAsByteStream()) {
    count += chunk.length;
    if (count > maxServerUploadBytes) {
      throw StateError('Choose a file smaller than 16 MB to upload.');
    }
    builder.add(chunk);
  }
  return PickedUploadFile(name: name, bytes: builder.takeBytes());
}

@immutable
final class RemoteFileFingerprint {
  const RemoteFileFingerprint({
    required this.size,
    required this.mtime,
    this.stamp,
  });

  factory RemoteFileFingerprint.fromEntry(ServerReferenceEntry entry) =>
      RemoteFileFingerprint(size: entry.size, mtime: entry.mtime);

  factory RemoteFileFingerprint.fromStat(ServerFileStat stat) =>
      RemoteFileFingerprint(
        size: stat.size,
        mtime: stat.mtimeSeconds,
        stamp: stat.stamp,
      );

  final int? size;
  final double? mtime;
  final String? stamp;

  bool matches(RemoteFileFingerprint other) {
    if (stamp != null && other.stamp != null) {
      return stamp == other.stamp;
    }
    return size == other.size && mtime == other.mtime;
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteFileFingerprint &&
      other.size == size &&
      other.mtime == mtime &&
      other.stamp == stamp;

  @override
  int get hashCode => Object.hash(size, mtime, stamp);
}

enum RemoteFileStatStatus { unchanged, changed, missing }

@immutable
final class RemoteFileStatCheck {
  const RemoteFileStatCheck({
    required this.status,
    this.entry,
    this.fingerprint,
  });

  final RemoteFileStatStatus status;
  final ServerReferenceEntry? entry;
  final RemoteFileFingerprint? fingerprint;
}

@immutable
final class EditableTextDocument {
  const EditableTextDocument({required this.preview, required this.baseline});

  final RemoteTextPreview preview;
  final RemoteFileFingerprint? baseline;
}

final class RemoteFileConflictException implements Exception {
  const RemoteFileConflictException(this.message, {this.latest});

  final String message;
  final ServerReferenceEntry? latest;

  @override
  String toString() => message;
}

/// Tracks an already-open document or preview identity across workspace renames
/// without redirecting unrelated future lookups for recreated paths.
final class ServerFileDocumentHandle extends ChangeNotifier {
  ServerFileDocumentHandle._(this._session, this._path);

  final ServerFilesWorkspaceSession _session;
  String _path;
  bool _closed = false;

  String get path => _path;
  bool get closed => _closed;

  void _applyRename(String oldPath, String newPath) {
    if (_closed) return;
    final updated = _remapRenamedPath(_path, oldPath, newPath);
    if (updated != null && updated != _path) {
      _path = updated;
      notifyListeners();
    }
  }

  Future<ServerReferenceEntry?> stat() {
    _requireOpen();
    return _session.statFile(_path);
  }

  Future<RemoteFileStatCheck> checkChanged(RemoteFileFingerprint? baseline) {
    _requireOpen();
    return _session.checkFileChanged(_path, baseline);
  }

  Future<EditableTextDocument> readTextForEdit() {
    _requireOpen();
    return _session.readTextForEdit(_path);
  }

  Future<ServerReferenceEntry?> saveTextEdit(
    String content,
    RemoteFileFingerprint? baseline,
  ) {
    _requireOpen();
    return _session.saveTextEdit(_path, content, baseline);
  }

  Future<RemoteTextPreview> readText() {
    _requireOpen();
    return _session.readText(_path);
  }

  Future<RemoteFileDownload> download() {
    _requireOpen();
    return _session.download(_path);
  }

  void close() => dispose();

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    _session._releaseDocumentHandle(this);
    super.dispose();
  }

  void _requireOpen() {
    if (_closed) {
      throw StateError('This open file handle is closed.');
    }
  }

  static String? _remapRenamedPath(
    String currentPath,
    String oldPath,
    String newPath,
  ) {
    if (currentPath == oldPath) return newPath;
    final prefix = oldPath.endsWith('/') ? oldPath : '$oldPath/';
    if (currentPath.startsWith(prefix)) {
      final normalizedNew = newPath.endsWith('/')
          ? newPath.substring(0, newPath.length - 1)
          : newPath;
      return '$normalizedNew/${currentPath.substring(prefix.length)}';
    }
    return null;
  }
}

/// Coordinates stock server directory browsing, uploads, deletion, preview
/// reads, changed-file stat checks, and conflict-checked in-place text edits.
final class ServerFilesWorkspaceSession extends ChangeNotifier {
  ServerFilesWorkspaceSession({
    required ServerFilesRepository repository,
    required OwnedRemoteFiles remoteFiles,
    required bool Function() isCurrent,
    this.rootPath,
    this.rootLabel,
    this.filePicker,
    this.ownsRemoteFiles = true,
    Future<void> Function(RemoteFileDownload)? deliver,
    Future<bool> Function(RemoteFileDownload)? saveFile,
    AndroidFileDeliveryService fileDelivery =
        const AndroidFileDeliveryService(),
    MediaPreviewService mediaPreview = const MediaPreviewService(),
  }) : _repository = repository,
       _remoteFiles = remoteFiles,
       _isCurrent = isCurrent,
       _deliver = deliver ?? shareRemoteFile,
       _saveFile = saveFile ?? saveRemoteFile,
       _fileDelivery = fileDelivery,
       _mediaPreview = mediaPreview {
    _browser = ServerFilesBrowser(files: _repository, isCurrent: () => _active)
      ..addListener(_browserChanged);
  }

  final ServerFilesRepository _repository;
  final OwnedRemoteFiles _remoteFiles;
  final bool Function() _isCurrent;
  final String? rootPath;
  final String? rootLabel;
  final ServerUploadFilePicker? filePicker;
  final bool ownsRemoteFiles;
  final Future<void> Function(RemoteFileDownload) _deliver;
  final Future<bool> Function(RemoteFileDownload) _saveFile;
  final AndroidFileDeliveryService _fileDelivery;
  final MediaPreviewService _mediaPreview;
  late final ServerFilesBrowser _browser;

  bool _disposed = false;
  bool _mutating = false;
  bool _quietRefresh = false;
  bool _fsRenameSupported = false;
  int _operationToken = 0;
  String? _operationLabel;
  String? _actionError;
  final Set<ServerFileDocumentHandle> _documentHandles =
      <ServerFileDocumentHandle>{};

  bool get _active => !_disposed && _isCurrent();

  ServerReferenceDirectory? get directory => _browser.directory;
  List<ServerReferenceEntry> get entries => _browser.entries;
  List<ServerReferenceEntry> get folders => _browser.folders;
  List<ServerReferenceEntry> get files => _browser.files;
  Set<String> get changedPaths => _browser.changedPaths;
  String? get displayedPath => _browser.displayedPath;
  String? get error => _actionError ?? _browser.error;
  bool get loading => _browser.busy;
  bool get mutating => _mutating;
  bool get busy => _browser.busy || _mutating;
  bool get showHeaderLoading => _mutating || (_browser.busy && !_quietRefresh);
  String? get activeOperationLabel =>
      _operationLabel ??
      (_browser.creating ? 'Creating folder' : 'Loading files');
  String get profileName => _remoteFiles.profileName;
  String? get storedSessionId => _remoteFiles.storedSessionId;

  bool get canGoBack => _active && _browser.canGoBack;

  bool get canGoUp =>
      !busy &&
      _active &&
      directory?.parent != null &&
      (directory?.canChangePath ?? true);

  bool get canGoRoot => !busy && _active && (directory?.canChangePath ?? true);

  bool get canCreateFolder =>
      !busy && _active && directory != null && _repository.write != null;

  bool get canUpload =>
      !busy &&
      _active &&
      directory != null &&
      _repository.canUpload &&
      filePicker != null;

  bool get fsRenameSupported => _fsRenameSupported && _repository.canRename;

  bool get canRename =>
      !busy && _active && directory != null && fsRenameSupported;

  bool get canDelete => _repository.canDelete;

  bool get canWriteText => _repository.canWriteText;

  /// Opens a tracked document/preview handle for [path] so already-open views
  /// or editors follow subsequent renames in this workspace session, while
  /// fresh path operations always target their literal server path.
  ServerFileDocumentHandle openDocument(String path) {
    _requireActive();
    final handle = ServerFileDocumentHandle._(this, path);
    _documentHandles.add(handle);
    return handle;
  }

  void _releaseDocumentHandle(ServerFileDocumentHandle handle) {
    _documentHandles.remove(handle);
  }

  void _reconcileOpenDocuments(String oldPath, String newPath) {
    if (oldPath == newPath || _documentHandles.isEmpty) return;
    for (final handle in _documentHandles.toList(growable: false)) {
      handle._applyRename(oldPath, newPath);
    }
  }

  Future<void> _loadRenameCapability() async {
    if (!_active || !_repository.canRename) return;
    try {
      final supported = await _repository.readRenameCapability();
      if (_active && _fsRenameSupported != supported) {
        _fsRenameSupported = supported;
        notifyListeners();
      }
    } catch (_) {
      // Fail closed when status cannot confirm fs_rename.
    }
  }

  void _browserChanged() {
    if (!_disposed) notifyListeners();
  }

  void _requireActive() {
    if (!_active) {
      throw StateError('This files workspace is closed.');
    }
  }

  void clearError() {
    if (_actionError == null || _disposed) return;
    _actionError = null;
    notifyListeners();
  }

  void clearChangedFlag(String path) => _browser.clearChangedPath(path);

  Future<T> _runNavigation<T>(
    String label,
    Future<T> Function() action, {
    bool quiet = false,
  }) async {
    final token = ++_operationToken;
    _actionError = null;
    _quietRefresh = quiet;
    if (!quiet) {
      _operationLabel = label;
    }
    try {
      return await action();
    } finally {
      if (!_disposed && token == _operationToken) {
        _quietRefresh = false;
        _operationLabel = null;
        notifyListeners();
      }
    }
  }

  Future<void> open([String? initialPath]) async {
    if (!_active || _mutating) return;
    unawaited(_loadRenameCapability());
    await _runNavigation(
      'Loading files',
      () => _browser.open(initialPath ?? rootPath),
    );
  }

  Future<bool> goBack() async {
    if (!_active || _mutating || !_browser.canGoBack) return false;
    return _runNavigation('Loading folder', _browser.goBack);
  }

  Future<void> openParent() async {
    if (!canGoUp) return;
    await _runNavigation('Loading folder', _browser.up);
  }

  Future<void> openRoot() async {
    if (!canGoRoot) return;
    await open(rootPath);
  }

  Future<void> refresh({bool quiet = false}) async {
    if (!_active || _mutating) return;
    if (quiet && (_browser.busy || directory == null)) return;
    unawaited(_loadRenameCapability());
    final isQuiet = quiet && directory != null;
    await _runNavigation('Refreshing files', _browser.refresh, quiet: isQuiet);
  }

  Future<void> retry() async {
    if (!_active || _mutating) return;
    await _runNavigation('Loading files', _browser.retry);
  }

  Future<bool> createFolder(String name) async {
    if (!canCreateFolder) return false;
    _actionError = null;
    _quietRefresh = false;
    _operationLabel = 'Creating folder';
    notifyListeners();
    try {
      return await _browser.createFolder(name);
    } finally {
      if (!_disposed) {
        _operationLabel = null;
        notifyListeners();
      }
    }
  }

  Future<String?> renameEntry(
    ServerReferenceEntry entry,
    String newName,
  ) async {
    if (!_active || busy || !fsRenameSupported) return null;
    _mutating = true;
    _actionError = null;
    _operationLabel = entry.directory ? 'Renaming folder' : 'Renaming file';
    notifyListeners();
    try {
      final renamedPath = await _repository.renameEntry(
        entry.path,
        newName,
        canDispatch: () => _active,
      );
      if (!_active) return null;
      _reconcileOpenDocuments(entry.path, renamedPath);
      _browser.clearChangedPath(entry.path);
      _mutating = false;
      _operationLabel = 'Refreshing files';
      notifyListeners();
      await _browser.refresh();
      return _active ? renamedPath : null;
    } on DashboardRequestNotSentException {
      return null;
    } catch (error) {
      if (_active) {
        _actionError = _friendlyError(
          error,
          fallback: 'Could not rename "${entry.name}". Try again.',
        );
      }
      return null;
    } finally {
      if (!_disposed) {
        _mutating = false;
        _operationLabel = null;
        notifyListeners();
      }
    }
  }

  Future<bool> deleteItem(ServerReferenceEntry entry) async {
    if (!_active || busy || !canDelete) return false;
    _mutating = true;
    _actionError = null;
    _operationLabel = entry.directory ? 'Deleting folder' : 'Deleting file';
    notifyListeners();
    try {
      await _repository.delete(
        entry.path,
        recursive: entry.directory,
        canDispatch: () => _active,
      );
      if (!_active) return false;
      _mutating = false;
      _operationLabel = 'Refreshing files';
      notifyListeners();
      await _browser.refresh();
      return _active && _browser.error == null;
    } on DashboardRequestNotSentException {
      return false;
    } catch (error) {
      if (_active) {
        _actionError = _friendlyError(
          error,
          fallback: 'Could not delete "${entry.name}". Try again.',
        );
      }
      return false;
    } finally {
      if (!_disposed) {
        _mutating = false;
        _operationLabel = null;
        notifyListeners();
      }
    }
  }

  Future<ServerReferenceEntry?> uploadPickedFile([
    PickedUploadFile? picked,
  ]) async {
    final current = directory;
    if (!_active || busy || current == null || !_repository.canUpload) {
      return null;
    }
    PickedUploadFile? file = picked;
    if (file == null) {
      final picker = filePicker;
      if (picker == null) return null;
      try {
        file = await picker();
      } catch (error) {
        if (_active) {
          _actionError = _friendlyError(
            error,
            fallback: 'Could not read the selected file from this device.',
          );
          notifyListeners();
        }
        return null;
      }
      if (file == null || !_active) return null;
    }
    _mutating = true;
    _actionError = null;
    _operationLabel = 'Uploading file';
    notifyListeners();
    try {
      final uploaded = await _repository.uploadFile(
        directoryPath: current.path,
        fileName: file.name,
        bytes: file.bytes,
        mimeType: file.mimeType,
        overwrite: true,
        canDispatch: () => _active,
      );
      if (!_active) return null;
      if (uploaded != null) {
        _browser.recordKnownEntry(uploaded);
      }
      _mutating = false;
      _operationLabel = 'Refreshing files';
      notifyListeners();
      await _browser.refresh();
      return uploaded;
    } on DashboardRequestNotSentException {
      return null;
    } catch (error) {
      if (_active) {
        _actionError = _friendlyError(
          error,
          fallback: 'Could not upload "${file.name}". Try again.',
        );
      }
      return null;
    } finally {
      if (!_disposed) {
        _mutating = false;
        _operationLabel = null;
        notifyListeners();
      }
    }
  }

  Future<ServerReferenceEntry?> statFile(String path) async {
    _requireActive();
    final entry = await _repository.stat(
      path,
      sessionId: storedSessionId,
    );
    _requireActive();
    return entry;
  }

  Future<RemoteFileStatCheck> checkFileChanged(
    String path,
    RemoteFileFingerprint? baseline,
  ) async {
    _requireActive();
    final latest = await _repository.statMetadata(
      path,
      sessionId: storedSessionId,
    );
    _requireActive();
    if (latest == null) {
      return const RemoteFileStatCheck(status: RemoteFileStatStatus.missing);
    }
    final fingerprint = RemoteFileFingerprint.fromStat(latest);
    final entry = latest.toEntry();
    if (baseline != null && !baseline.matches(fingerprint)) {
      return RemoteFileStatCheck(
        status: RemoteFileStatStatus.changed,
        entry: entry,
        fingerprint: fingerprint,
      );
    }
    return RemoteFileStatCheck(
      status: RemoteFileStatStatus.unchanged,
      entry: entry,
      fingerprint: fingerprint,
    );
  }

  Future<EditableTextDocument> readTextForEdit(String path) async {
    _requireActive();
    ServerFileStat? metadata;
    try {
      metadata = await _repository.statMetadata(
        path,
        sessionId: storedSessionId,
      );
    } catch (_) {
      metadata = null;
    }
    _requireActive();
    final preview = await _remoteFiles.readText(path);
    _requireActive();
    if (preview.binary) {
      throw StateError('Binary files cannot be edited as text.');
    }
    if (preview.truncated) {
      throw StateError('This file is too large to edit in place.');
    }
    final baseline = metadata == null
        ? null
        : RemoteFileFingerprint.fromStat(metadata);
    return EditableTextDocument(preview: preview, baseline: baseline);
  }

  /// Writes updated text back to Hermes after verifying via `stat` that the
  /// file has not been modified or removed on the server since [baseline].
  Future<ServerReferenceEntry?> saveTextEdit(
    String path,
    String content,
    RemoteFileFingerprint? baseline,
  ) async {
    _requireActive();
    if (!canWriteText) {
      throw StateError('Server file editing is unavailable.');
    }
    if (baseline != null) {
      final latest = await _repository.statMetadata(
        path,
        sessionId: storedSessionId,
      );
      _requireActive();
      if (latest == null) {
        throw const RemoteFileConflictException(
          'This file was moved or deleted on the server. Copy your changes before closing.',
        );
      }
      final latestFingerprint = RemoteFileFingerprint.fromStat(latest);
      if (!baseline.matches(latestFingerprint)) {
        throw RemoteFileConflictException(
          'This file changed on the server since you opened it. Reload to avoid overwriting newer changes.',
          latest: latest.toEntry(),
        );
      }
    }
    await _repository.writeText(
      path: path,
      content: content,
      sessionId: storedSessionId,
      canDispatch: () => _active,
    );
    _requireActive();
    ServerReferenceEntry? updated;
    try {
      updated = await _repository.stat(path, sessionId: storedSessionId);
    } catch (_) {
      updated = null;
    }
    if (_active && updated != null) {
      _browser.recordKnownEntry(updated);
    }
    return updated;
  }

  Future<RemoteTextPreview> readText(String path) async {
    _requireActive();
    final preview = await _remoteFiles.readText(path);
    _requireActive();
    return preview;
  }

  Future<RemoteFileDownload> download(String path) async {
    _requireActive();
    final file = await _remoteFiles.download(path);
    _requireActive();
    return file;
  }

  Future<bool> saveDownload(RemoteFileDownload file) async {
    _requireActive();
    return _saveFile(file);
  }

  Future<void> shareDownload(RemoteFileDownload file) async {
    _requireActive();
    await _deliver(file);
  }

  Future<bool> openInApp(RemoteFileDownload file, {String? mimeType}) async {
    _requireActive();
    return _fileDelivery.openInApp(file, mimeType: mimeType);
  }

  bool supportsMediaPlayback(String filename, {String? mimeType}) =>
      _mediaPreview.supportsType(filename, mimeType: mimeType);

  Future<bool> playMedia(
    RemoteFileDownload file, {
    required String title,
    String? mimeType,
    required Map<String, int> appearance,
  }) async {
    _requireActive();
    return _mediaPreview.open(
      file,
      title: title,
      mimeType: mimeType,
      appearance: appearance,
    );
  }

  Future<void> openLink(String target, WebLinkDestination? destination) async {
    _requireActive();
    final uri = externalWebLink(target);
    if (uri == null ||
        destination == null ||
        !await openWebLink(uri, destination)) {
      throw StateError('Could not open link');
    }
  }

  String _friendlyError(Object error, {required String fallback}) {
    if (error is StateError) return error.message.toString();
    if (error is FormatException) return error.message;
    if (error is RemoteFileConflictException) return error.message;
    return fallback;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final handle in _documentHandles.toList(growable: false)) {
      handle.close();
    }
    _browser.removeListener(_browserChanged);
    _browser.dispose();
    if (ownsRemoteFiles) {
      _remoteFiles.dispose();
    }
    super.dispose();
  }
}
