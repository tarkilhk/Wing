import 'dart:convert';
import 'dart:typed_data';

import '../models/server_reference.dart';
import 'connection_manager.dart'
    show DashboardHttpException, DashboardRequestNotSentException;

typedef ServerFilesRead =
    Future<Map<String, dynamic>> Function(
      String endpoint,
      Map<String, String> query,
    );
typedef ServerFilesWrite =
    Future<Map<String, dynamic>> Function(
      String endpoint,
      Map<String, dynamic> body,
      bool Function() canDispatch,
    );
typedef ServerFilesDelete =
    Future<Map<String, dynamic>> Function(
      String endpoint,
      Map<String, dynamic> body,
      bool Function() canDispatch,
    );

/// Lightweight change metadata returned by stock `GET /api/fs/stat`.
final class ServerFileStat {
  const ServerFileStat({
    required this.path,
    required this.size,
    required this.stamp,
    this.mtimeMs,
  });

  final String path;
  final int size;
  final String stamp;
  final double? mtimeMs;

  double? get mtimeSeconds => mtimeMs == null ? null : mtimeMs! / 1000.0;

  ServerReferenceEntry toEntry() => ServerReferenceEntry(
    name: ServerReferencePath.pathContext.basename(path),
    path: path,
    directory: false,
    size: size,
    mime: null,
    mtime: mtimeSeconds,
  );
}

/// Stock server-file transport, canonical path admission and confirmed writes.
/// Captured consumers own timing, cancellation and whole-workflow budgets.
final class ServerFilesRepository {
  const ServerFilesRepository({
    required this.read,
    required this.write,
    this.deleteEntry,
    this.writeTextEntry,
  });
  final ServerFilesRead read;
  final ServerFilesWrite? write;
  final ServerFilesDelete? deleteEntry;
  final ServerFilesWrite? writeTextEntry;

  bool get canUpload => write != null;
  bool get canRename => write != null;
  bool get canDelete => deleteEntry != null;
  bool get canWriteText => writeTextEntry != null || write != null;

  Future<bool> readRenameCapability() async {
    final response = await read('status', const {});
    return response['fs_rename'] == true;
  }

  Future<String> defaultDirectory() async {
    final response = await read('fs/default-cwd', const {});
    final path = response['cwd'];
    if (path is! String) {
      throw const FormatException('Invalid profile default directory.');
    }
    ServerReferencePath.admit(path);
    return path;
  }

  ServerReferenceEntry? _parseEntry(Object? row) {
    if (row is! Map ||
        row['name'] is! String ||
        row['path'] is! String ||
        row['is_directory'] is! bool) {
      throw const FormatException('Invalid server entry.');
    }
    final name = row['name'] as String, target = row['path'] as String;
    if (name.isEmpty ||
        ServerReferencePath.pathContext.basename(name) != name ||
        name == '.' ||
        name == '..') {
      throw const FormatException('Invalid server name.');
    }
    try {
      ServerReferencePath.admit(target);
    } on FormatException {
      return null;
    }
    if (row['broken_link'] == true) return null;
    final dir = row['is_directory'] as bool;
    if (!dir &&
        (row['size'] is! int ||
            (row['size'] as int) < 0 ||
            row['mime_type'] is! String)) {
      throw const FormatException('Invalid server file metadata.');
    }
    final mtime = row['mtime'] is num
        ? (row['mtime'] as num).toDouble()
        : null;
    return ServerReferenceEntry(
      name: name,
      path: target,
      directory: dir,
      size: dir ? null : row['size'] as int,
      mime: dir ? null : row['mime_type'] as String,
      mtime: mtime,
    );
  }

  Future<ServerReferenceDirectory> directory(String? requested) async {
    if (requested != null) ServerReferencePath.admit(requested);
    final response = await read('files', {'path': ?requested});
    final path = response['path'],
        parent = response['parent'],
        rows = response['entries'];
    if (path is! String ||
        rows is! List ||
        (parent != null && parent is! String)) {
      throw const FormatException('Invalid server directory.');
    }
    ServerReferencePath.admit(path);
    if (parent is String) ServerReferencePath.admit(parent);
    final rawLockedRoot = response['locked_root'];
    final lockedRoot =
        rawLockedRoot is String && rawLockedRoot.trim().isNotEmpty
        ? rawLockedRoot
        : null;
    final canChangePath = response['can_change_path'] is bool
        ? response['can_change_path'] as bool
        : true;
    final entries = <ServerReferenceEntry>[];
    for (final row in rows) {
      final parsed = _parseEntry(row);
      if (parsed != null) entries.add(parsed);
    }
    return ServerReferenceDirectory(
      path,
      parent as String?,
      entries,
      lockedRoot: lockedRoot,
      canChangePath: canChangePath,
    );
  }

  /// Reads lightweight change metadata via stock `GET /api/fs/stat`.
  /// Returns `null` when the file no longer exists (HTTP 404).
  Future<ServerFileStat?> statMetadata(
    String path, {
    String? sessionId,
  }) async {
    ServerReferencePath.admit(path);
    final trimmedSession = sessionId?.trim();
    late final Map<String, dynamic> response;
    try {
      response = await read('fs/stat', {
        'path': path,
        if (trimmedSession != null && trimmedSession.isNotEmpty)
          'session_id': trimmedSession,
      });
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
    final target = response['path'];
    final size = response['size'];
    final stamp = response['stamp'];
    final rawMtimeMs = response['mtimeMs'];
    if (target is! String ||
        size is! int ||
        size < 0 ||
        stamp is! String ||
        stamp.trim().isEmpty ||
        (rawMtimeMs != null && rawMtimeMs is! num)) {
      throw const FormatException('Invalid server file stat.');
    }
    ServerReferencePath.admit(target);
    return ServerFileStat(
      path: target,
      size: size,
      stamp: stamp.trim(),
      mtimeMs: rawMtimeMs is num ? rawMtimeMs.toDouble() : null,
    );
  }

  /// Stats a single file via stock `GET /api/fs/stat`.
  /// Returns `null` when the file no longer exists (HTTP 404).
  Future<ServerReferenceEntry?> stat(
    String path, {
    String? sessionId,
  }) async => (await statMetadata(path, sessionId: sessionId))?.toEntry();

  Future<ServerReferenceEntry> entry(
    String path, {
    bool canonical = true,
    bool folder = false,
  }) async {
    ServerReferencePath.admit(path);
    if (folder) {
      final listing = await directory(path);
      if (canonical && listing.path != path) {
        throw const FormatException('The selected folder changed. Retry.');
      }
      return ServerReferenceEntry(
        name: ServerReferencePath.pathContext.basename(listing.path),
        path: listing.path,
        directory: true,
        size: null,
        mime: null,
      );
    }
    final listing = await directory(
      ServerReferencePath.pathContext.dirname(path),
    );
    // Selection has already resolved aliases; a later alias to another target
    // is not the selected location. Never read before this canonical preflight.
    return listing.entries
            .where(
              (e) =>
                  (!canonical || e.path == path) &&
                  e.name == ServerReferencePath.pathContext.basename(path),
            )
            .firstOrNull ??
        (throw FormatException(
          '$path is unavailable. Edit the reference and retry.',
        ));
  }

  Future<Uint8List> bytes(
    ServerReferenceEntry entry, {
    required int maxBytes,
  }) async {
    ServerReferencePath.admit(entry.path);
    if (entry.directory || entry.size == null || entry.size! > maxBytes) {
      throw FormatException(
        '${entry.name} is too large to include. Edit the reference.',
      );
    }
    final response = await read('files/read', {'path': entry.path});
    final target = response['path'],
        size = response['size'],
        data = response['data_url'];
    if (target is! String) {
      throw const FormatException('Missing canonical read target.');
    }
    ServerReferencePath.admit(target);
    if (target != entry.path ||
        size is! int ||
        size < 0 ||
        size > maxBytes ||
        data is! String ||
        data.length > maxBytes * 2 + 256) {
      throw const FormatException(
        'The file changed or exceeded the read limit. Retry.',
      );
    }
    final uri = UriData.parse(data);
    if (!uri.isBase64) {
      throw const FormatException('Invalid server file encoding.');
    }
    final bytes = uri.contentAsBytes();
    if (bytes.length != size) {
      throw const FormatException('Incomplete server file read.');
    }
    return bytes;
  }

  Future<String> createDirectory(
    String path, {
    required bool Function() canDispatch,
  }) async {
    ServerReferencePath.admit(path);
    final send = write;
    if (send == null) throw StateError('Server file writes are unavailable');
    late final Map<String, dynamic> directory;
    try {
      directory = await send('files/mkdir', {'path': path}, canDispatch);
    } on DashboardRequestNotSentException {
      rethrow;
    } catch (_) {
      throw StateError(
        'Could not create the project folder. Check the path and permissions, then try again.',
      );
    }
    final folder = directory['path'];
    final entry = directory['entry'];
    if (directory['ok'] != true ||
        folder is! String ||
        folder.trim().isEmpty ||
        entry is! Map ||
        entry['is_directory'] != true ||
        entry['path'] != folder) {
      throw StateError(
        'Hermes did not confirm the project folder. Check the folder and try again.',
      );
    }
    ServerReferencePath.admit(folder);
    return folder;
  }

  Future<void> delete(
    String path, {
    bool recursive = false,
    required bool Function() canDispatch,
  }) async {
    ServerReferencePath.admit(path);
    if (path == '/') {
      throw const FormatException('Cannot delete the filesystem root.');
    }
    final remove = deleteEntry;
    if (remove == null) {
      throw StateError('Server file deletion is unavailable.');
    }
    late final Map<String, dynamic> response;
    try {
      response = await remove('files', {
        'path': path,
        'recursive': recursive,
      }, canDispatch);
    } on DashboardRequestNotSentException {
      rethrow;
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 409 && !recursive) {
        throw StateError('This folder is not empty.');
      }
      if (error.statusCode == 404) {
        throw StateError('This item was already removed on the server.');
      }
      if (error.statusCode == 403) {
        throw StateError('Hermes denied permission to delete this item.');
      }
      throw StateError(
        'Could not delete this item. Check permissions and try again.',
      );
    } catch (_) {
      throw StateError(
        'Could not delete this item. Check the connection and try again.',
      );
    }
    if (response['ok'] != true) {
      throw StateError('Hermes did not confirm deleting this item.');
    }
  }

  Future<ServerReferenceEntry?> uploadFile({
    required String directoryPath,
    required String fileName,
    required Uint8List bytes,
    String? mimeType,
    bool overwrite = true,
    required bool Function() canDispatch,
  }) async {
    ServerReferencePath.admit(directoryPath);
    final trimmed = fileName.trim();
    if (trimmed.isEmpty ||
        trimmed == '.' ||
        trimmed == '..' ||
        trimmed.contains('/') ||
        ServerReferencePath.pathContext.basename(trimmed) != trimmed ||
        trimmed.contains('\\')) {
      throw const FormatException(
        'Enter a valid file name without path separators.',
      );
    }
    final targetPath = ServerReferencePath.pathContext.join(
      directoryPath,
      trimmed,
    );
    ServerReferencePath.admit(targetPath);
    final send = write;
    if (send == null) {
      throw StateError('Server file uploads are unavailable.');
    }
    final effectiveMime =
        mimeType != null && mimeType.trim().isNotEmpty
        ? mimeType.trim()
        : 'application/octet-stream';
    final dataUrl = 'data:$effectiveMime;base64,${base64Encode(bytes)}';
    late final Map<String, dynamic> response;
    try {
      response = await send('files/upload', {
        'path': targetPath,
        'data_url': dataUrl,
        'overwrite': overwrite,
      }, canDispatch);
    } on DashboardRequestNotSentException {
      rethrow;
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 413) {
        throw StateError('This file is too large to upload.');
      }
      if (error.statusCode == 409) {
        throw StateError('A file or folder already exists at that path.');
      }
      if (error.statusCode == 403) {
        throw StateError('Hermes denied permission to upload to this folder.');
      }
      throw StateError(
        'Could not upload "$trimmed". Check the folder and try again.',
      );
    } catch (_) {
      throw StateError(
        'Could not upload "$trimmed". Check the connection and try again.',
      );
    }
    if (response['ok'] != true) {
      throw StateError('Hermes did not confirm uploading "$trimmed".');
    }
    final rawEntry = response['entry'];
    if (rawEntry is Map) {
      try {
        return _parseEntry(rawEntry);
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  Future<int> writeText({
    required String path,
    required String content,
    String? sessionId,
    required bool Function() canDispatch,
  }) async {
    ServerReferencePath.admit(path);
    final send = writeTextEntry ?? write;
    if (send == null) {
      throw StateError('Server file editing is unavailable.');
    }
    final trimmedSession = sessionId?.trim();
    final body = <String, dynamic>{
      'path': path,
      'content': content,
      if (trimmedSession != null && trimmedSession.isNotEmpty)
        'session_id': trimmedSession,
    };
    late final Map<String, dynamic> response;
    try {
      response = await send('fs/write-text', body, canDispatch);
    } on DashboardRequestNotSentException {
      rethrow;
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 413) {
        throw StateError('This file is too large to save.');
      }
      if (error.statusCode == 403) {
        throw StateError('Hermes denied permission to edit this file.');
      }
      if (error.statusCode == 404) {
        throw StateError('This file or its parent folder no longer exists.');
      }
      throw StateError(
        'Could not save this file. Check permissions and try again.',
      );
    } catch (_) {
      throw StateError(
        'Could not save this file. Check the connection and try again.',
      );
    }
    if (response['ok'] != true) {
      throw StateError('Hermes did not confirm saving this file.');
    }
    final byteSize = response['byteSize'];
    return byteSize is int ? byteSize : utf8.encode(content).length;
  }

  /// Renames a file or directory in place via stock `POST /api/fs/rename`.
  Future<String> renameEntry(
    String path,
    String newName, {
    required bool Function() canDispatch,
  }) async {
    ServerReferencePath.admit(path);
    if (path == '/') {
      throw const FormatException('Cannot rename the filesystem root.');
    }
    final trimmed = newName.trim();
    if (trimmed.isEmpty ||
        trimmed == '.' ||
        trimmed == '..' ||
        trimmed.contains('/') ||
        trimmed.contains('\\') ||
        trimmed.contains(RegExp(r'[\x00-\x1f]')) ||
        ServerReferencePath.pathContext.basename(trimmed) != trimmed) {
      throw const FormatException(
        'Enter a valid name without path separators.',
      );
    }
    final parent = ServerReferencePath.pathContext.dirname(path);
    final targetPath = ServerReferencePath.pathContext.join(parent, trimmed);
    ServerReferencePath.admit(targetPath);
    final send = write;
    if (send == null) {
      throw StateError('Server file renaming is unavailable.');
    }
    late final Map<String, dynamic> response;
    try {
      response = await send('fs/rename', {
        'path': path,
        'name': trimmed,
      }, canDispatch);
    } on DashboardRequestNotSentException {
      rethrow;
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 501) {
        final raw = error.responseDetail;
        final text = raw is String ? raw.trim() : '';
        final lower = text.toLowerCase();
        if (lower.contains('atomic_rename_unsupported') ||
            lower.contains('atomic rename')) {
          throw StateError(
            'Atomic rename is not supported on this filesystem.',
          );
        }
        if (lower.contains('rename_backend_unsupported') ||
            lower.contains('terminal backend')) {
          throw StateError(
            'Renaming is not supported for this server workspace backend.',
          );
        }
        throw StateError(
          text.isNotEmpty ? text : 'Renaming is not supported on this server.',
        );
      }
      if (error.statusCode == 409) {
        throw StateError('A file or folder with that name already exists.');
      }
      if (error.statusCode == 404) {
        throw StateError('This item no longer exists on the server.');
      }
      if (error.statusCode == 403) {
        throw StateError('Hermes denied permission to rename this item.');
      }
      if (error.statusCode == 400) {
        final detail = error.responseDetail is String
            ? (error.responseDetail as String).trim()
            : '';
        throw StateError(
          detail.isNotEmpty
              ? detail
              : 'Enter a valid name without path separators.',
        );
      }
      throw StateError(
        'Could not rename this item. Check permissions and try again.',
      );
    } catch (_) {
      throw StateError(
        'Could not rename this item. Check the connection and try again.',
      );
    }
    final renamed = response['path'];
    if (response['ok'] != true ||
        renamed is! String ||
        renamed.trim().isEmpty) {
      throw StateError('Hermes did not confirm renaming this item.');
    }
    ServerReferencePath.admit(renamed);
    return renamed;
  }
}
