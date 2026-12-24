import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wing/core/models/server_reference.dart';
import 'package:wing/core/screens/pdf_preview_screen.dart';
import 'package:wing/core/screens/server_files_screen.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/owned_remote_files.dart';
import 'package:wing/core/services/pdf_preview_service.dart';
import 'package:wing/core/services/remote_files_client.dart';
import 'package:wing/core/services/server_files_repository.dart';
import 'package:wing/core/services/server_files_workspace_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/remote_file_preview_launcher.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';
import 'support/pull_refresh_helper.dart';

class _FakeServerFilesHost {
  final directories = <String, List<Map<String, dynamic>>>{
    '/srv/project': [
      {'name': 'docs', 'path': '/srv/project/docs', 'is_directory': true},
      {
        'name': 'README.md',
        'path': '/srv/project/README.md',
        'is_directory': false,
        'size': 15,
        'mtime': 100.0,
        'mime_type': 'text/markdown',
      },
      {
        'name': 'main.dart',
        'path': '/srv/project/main.dart',
        'is_directory': false,
        'size': 14,
        'mtime': 101.0,
        'mime_type': 'text/x-dart',
      },
    ],
    '/srv/project/docs': [
      {'name': 'sub', 'path': '/srv/project/docs/sub', 'is_directory': true},
      {
        'name': 'guide.md',
        'path': '/srv/project/docs/guide.md',
        'is_directory': false,
        'size': 10,
        'mtime': 102.0,
        'mime_type': 'text/markdown',
      },
    ],
    '/srv/project/docs/sub': [
      {
        'name': 'deep.txt',
        'path': '/srv/project/docs/sub/deep.txt',
        'is_directory': false,
        'size': 4,
        'mtime': 103.0,
        'mime_type': 'text/plain',
      },
    ],
    '/srv': [
      {'name': 'project', 'path': '/srv/project', 'is_directory': true},
      {'name': 'other', 'path': '/srv/other', 'is_directory': true},
    ],
    '/srv/other': [
      {
        'name': 'notes.txt',
        'path': '/srv/other/notes.txt',
        'is_directory': false,
        'size': 5,
        'mtime': 104.0,
        'mime_type': 'text/plain',
      },
    ],
  };

  final fileContents = <String, String>{
    '/srv/project/README.md': '# Hello Project',
    '/srv/project/main.dart': 'void main() {}',
    '/srv/project/docs/guide.md': '# Guide',
  };

  final requests = <(String, Object?)>[];
  bool fsRenameSupported = false;
  Completer<void>? readDirectoryGate;
  Completer<void>? uploadGate;
  Completer<void>? renameGate;
  Completer<void>? deleteGate;
  Completer<void>? readTextGate;
  Completer<void>? writeTextGate;
  bool failUpload = false;
  Object? renameError;

  ServerFilesRepository createRepository({
    bool allowDelete = true,
  }) => ServerFilesRepository(
    read: (endpoint, query) async {
      requests.add((endpoint, query));
      if (endpoint == 'status') {
        return {'fs_rename': fsRenameSupported};
      }
      if (endpoint == 'fs/stat') {
        final path = query['path']!;
        final parent = ServerReferencePath.pathContext.dirname(path);
        final rows = directories[parent];
        final match = rows
            ?.where((row) => row['path'] == path && row['is_directory'] == false)
            .firstOrNull;
        if (match == null) {
          throw const DashboardHttpException(
            404,
            'fs/stat',
            responseDetail: 'File not found',
          );
        }
        final size = match['size'] as int;
        final mtime = (match['mtime'] as num).toDouble();
        return {
          'path': path,
          'size': size,
          'mtimeMs': mtime * 1000.0,
          'stamp': 'stamp-$path-$size-$mtime',
        };
      }
      if (endpoint == 'files') {
        if (readDirectoryGate != null) await readDirectoryGate!.future;
        final path = query['path'] ?? '/srv/project';
        final rows = directories[path];
        if (rows == null) {
          throw const DashboardHttpException(
            404,
            'files',
            responseDetail: 'Path not found',
          );
        }
        final parent = path == '/srv'
            ? null
            : ServerReferencePath.pathContext.dirname(path);
        return {
          'path': path,
          'parent': parent,
          'locked_root': '/srv',
          'can_change_path': true,
          'entries': [for (final row in rows) Map<String, dynamic>.from(row)],
        };
      }
      throw StateError('Unexpected read $endpoint');
    },
    write: (endpoint, body, canDispatch) async {
      if (!canDispatch()) {
        throw DashboardRequestNotSentException(StateError('Retired'));
      }
      requests.add((endpoint, body));
      if (endpoint == 'files/mkdir') {
        final path = body['path'] as String;
        final parent = ServerReferencePath.pathContext.dirname(path);
        final name = ServerReferencePath.pathContext.basename(path);
        directories[path] ??= [];
        directories[parent]?.add({
          'name': name,
          'path': path,
          'is_directory': true,
        });
        return {
          'ok': true,
          'path': path,
          'entry': {'name': name, 'path': path, 'is_directory': true},
        };
      }
      if (endpoint == 'files/upload') {
        if (uploadGate != null) await uploadGate!.future;
        if (failUpload) {
          throw const DashboardHttpException(
            500,
            'files/upload',
            responseDetail: 'Disk full',
          );
        }
        final path = body['path'] as String;
        final parent = ServerReferencePath.pathContext.dirname(path);
        final name = ServerReferencePath.pathContext.basename(path);
        final uri = UriData.parse(body['data_url'] as String);
        final bytes = uri.contentAsBytes();
        final entry = {
          'name': name,
          'path': path,
          'is_directory': false,
          'size': bytes.length,
          'mtime': 500.0,
          'mime_type': uri.mimeType,
        };
        directories[parent]?.removeWhere((row) => row['path'] == path);
        directories[parent]?.add(entry);
        fileContents[path] = utf8.decode(bytes, allowMalformed: true);
        return {'ok': true, 'path': path, 'entry': entry};
      }
      if (endpoint == 'fs/rename') {
        if (renameGate != null) await renameGate!.future;
        if (renameError != null) throw renameError!;
        final oldPath = body['path'] as String;
        final newName = body['name'] as String;
        final parent = ServerReferencePath.pathContext.dirname(oldPath);
        final newPath = ServerReferencePath.pathContext.join(parent, newName);
        final rows = directories[parent];
        final existing = rows?.where((row) => row['path'] == oldPath).firstOrNull;
        if (existing == null) {
          throw const DashboardHttpException(
            404,
            'fs/rename',
            responseDetail: 'File not found',
          );
        }
        if (rows!.any((row) => row['path'] == newPath)) {
          throw const DashboardHttpException(
            409,
            'fs/rename',
            responseDetail: 'Path already exists',
          );
        }
        existing['name'] = newName;
        existing['path'] = newPath;
        if (existing['is_directory'] == true) {
          final prefix = '$oldPath/';
          final movedDirectories = <String, List<Map<String, dynamic>>>{};
          for (final dirKey in directories.keys.toList()) {
            if (dirKey == oldPath || dirKey.startsWith(prefix)) {
              final suffix = dirKey.substring(oldPath.length);
              final targetDir = '$newPath$suffix';
              final children = directories.remove(dirKey)!;
              for (final child in children) {
                final childPath = child['path'] as String;
                if (childPath == oldPath || childPath.startsWith(prefix)) {
                  child['path'] =
                      '$newPath${childPath.substring(oldPath.length)}';
                }
              }
              movedDirectories[targetDir] = children;
            }
          }
          directories.addAll(movedDirectories);
          final movedFiles = <String, String>{};
          for (final fileKey in fileContents.keys.toList()) {
            if (fileKey.startsWith(prefix)) {
              movedFiles['$newPath${fileKey.substring(oldPath.length)}'] =
                  fileContents.remove(fileKey)!;
            }
          }
          fileContents.addAll(movedFiles);
        } else {
          final content = fileContents.remove(oldPath);
          if (content != null) fileContents[newPath] = content;
        }
        return {'ok': true, 'path': newPath};
      }
      throw StateError('Unexpected write $endpoint');
    },
    deleteEntry: allowDelete
        ? (endpoint, body, canDispatch) async {
            if (deleteGate != null) await deleteGate!.future;
            if (!canDispatch()) {
              throw DashboardRequestNotSentException(StateError('Retired'));
            }
            requests.add(('DELETE:$endpoint', body));
            final path = body['path'] as String;
            final parent = ServerReferencePath.pathContext.dirname(path);
            directories[parent]?.removeWhere((row) => row['path'] == path);
            directories.remove(path);
            fileContents.remove(path);
            return {'ok': true, 'path': path};
          }
        : null,
    writeTextEntry: (endpoint, body, canDispatch) async {
      if (writeTextGate != null) await writeTextGate!.future;
      if (!canDispatch()) {
        throw DashboardRequestNotSentException(StateError('Retired'));
      }
      requests.add((endpoint, body));
      final path = body['path'] as String;
      final content = body['content'] as String;
      fileContents[path] = content;
      final parent = ServerReferencePath.pathContext.dirname(path);
      final encoded = utf8.encode(content);
      final list = directories[parent];
      if (list != null) {
        for (final row in list) {
          if (row['path'] == path) {
            row['size'] = encoded.length;
            row['mtime'] = ((row['mtime'] as num?)?.toDouble() ?? 100.0) + 1;
          }
        }
      }
      return {'ok': true, 'path': path, 'byteSize': encoded.length};
    },
  );

  ProfileRemoteFilesDataSource createRemoteFilesSource() =>
      _FakeProfileRemoteFilesDataSource(this);

  void mutateFileExternally(String path, String newContent, double newMtime) {
    fileContents[path] = newContent;
    final parent = ServerReferencePath.pathContext.dirname(path);
    for (final row in directories[parent] ?? const <Map<String, dynamic>>[]) {
      if (row['path'] == path) {
        row['size'] = utf8.encode(newContent).length;
        row['mtime'] = newMtime;
      }
    }
  }

  void removeFileExternally(String path) {
    fileContents.remove(path);
    final parent = ServerReferencePath.pathContext.dirname(path);
    directories[parent]?.removeWhere((row) => row['path'] == path);
  }

  void createFileExternally(
    String path,
    String content,
    double mtime, {
    String mimeType = 'text/plain',
  }) {
    final parent = ServerReferencePath.pathContext.dirname(path);
    final name = ServerReferencePath.pathContext.basename(path);
    directories.putIfAbsent(parent, () => <Map<String, dynamic>>[]);
    directories[parent]!.removeWhere((row) => row['path'] == path);
    directories[parent]!.add({
      'name': name,
      'path': path,
      'is_directory': false,
      'size': utf8.encode(content).length,
      'mtime': mtime,
      'mime_type': mimeType,
    });
    fileContents[path] = content;
  }

  void createDirectoryExternally(String path) {
    final parent = ServerReferencePath.pathContext.dirname(path);
    final name = ServerReferencePath.pathContext.basename(path);
    directories.putIfAbsent(path, () => <Map<String, dynamic>>[]);
    directories.putIfAbsent(parent, () => <Map<String, dynamic>>[]);
    if (!directories[parent]!.any((row) => row['path'] == path)) {
      directories[parent]!.add({
        'name': name,
        'path': path,
        'is_directory': true,
      });
    }
  }
}

class _FakeProfileRemoteFilesDataSource
    implements ProfileRemoteFilesDataSource {
  _FakeProfileRemoteFilesDataSource(this.host);

  final _FakeServerFilesHost host;
  final readTextCalls = <(String, String, String?)>[];

  @override
  Future<RemoteTextPreview> readText(
    String path, {
    required String profileName,
    String? storedSessionId,
  }) async {
    readTextCalls.add((path, profileName, storedSessionId));
    if (host.readTextGate != null) await host.readTextGate!.future;
    final content = host.fileContents[path];
    if (content == null) {
      throw const DashboardHttpException(
        404,
        'fs/read-text',
        responseDetail: 'File not found',
      );
    }
    final isMd = path.endsWith('.md');
    return RemoteTextPreview(
      path: path,
      text: content,
      language: isMd ? 'markdown' : 'dart',
      mimeType: isMd ? 'text/markdown' : 'text/x-dart',
      binary: false,
      truncated: false,
    );
  }

  @override
  Future<RemoteFileDownload> download(
    String path, {
    required String profileName,
    String? storedSessionId,
  }) async {
    final content = host.fileContents[path];
    if (content == null) {
      throw const DashboardHttpException(
        404,
        'fs/download',
        responseDetail: 'File not found',
      );
    }
    return RemoteFileDownload(
      filename: ServerReferencePath.pathContext.basename(path),
      bytes: utf8.encode(content),
    );
  }
}

void main() {
  test(
    'RemoteFilesClient and OwnedRemoteFiles omit session_id when storedSessionId is null',
    () async {
      final requests = <http.Request>[];
      final dashboard = DashboardClient(
        host: 'hermes.local',
        port: 9120,
        proxied: true,
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/read-text')) {
            return http.Response(
              jsonEncode({
                'path': request.url.queryParameters['path'],
                'text': 'project readme',
                'language': 'markdown',
                'mimeType': 'text/markdown',
                'binary': false,
                'truncated': false,
              }),
              200,
            );
          }
          return http.Response.bytes(
            utf8.encode('project readme'),
            200,
            headers: {'content-disposition': 'attachment; filename=README.md'},
          );
        }),
      );
      addTearDown(dashboard.close);
      final client = RemoteFilesClient(dashboard: dashboard);
      final owned = OwnedRemoteFiles(
        source: client,
        profileName: 'work',
        storedSessionId: null,
        release: () {},
      );
      addTearDown(owned.dispose);

      final text = await owned.readText('/srv/project/README.md');
      final download = await owned.download('/srv/project/README.md');

      expect(text.text, 'project readme');
      expect(download.filename, 'README.md');
      expect(requests[0].url.queryParameters, {
        'path': '/srv/project/README.md',
        'profile': 'work',
      });
      expect(
        requests[0].url.queryParameters.containsKey('session_id'),
        isFalse,
      );
      expect(requests[1].url.queryParameters, {
        'path': '/srv/project/README.md',
        'profile': 'work',
      });
      expect(
        requests[1].url.queryParameters.containsKey('session_id'),
        isFalse,
      );
    },
  );

  test(
    'ServerFilesWorkspaceSession enforces stat conflict check before write-text and disposes OwnedRemoteFiles',
    () async {
      final host = _FakeServerFilesHost();
      var released = 0;
      final session = ServerFilesWorkspaceSession(
        repository: host.createRepository(),
        remoteFiles: OwnedRemoteFiles(
          source: host.createRemoteFilesSource(),
          profileName: 'work',
          storedSessionId: null,
          release: () => released++,
        ),
        isCurrent: () => true,
        rootPath: '/srv/project',
      );

      final doc = await session.readTextForEdit('/srv/project/README.md');
      expect(doc.preview.text, '# Hello Project');
      expect(
        doc.baseline,
        const RemoteFileFingerprint(
          size: 15,
          mtime: 100.0,
          stamp: 'stamp-/srv/project/README.md-15-100.0',
        ),
      );
      expect(host.requests.where((r) => r.$1 == 'fs/stat'), hasLength(1));
      expect(host.requests.where((r) => r.$1 == 'files'), isEmpty);

      // Mutate file externally -> saveTextEdit must refuse overwrite.
      host.mutateFileExternally(
        '/srv/project/README.md',
        '# Server Edit',
        250.0,
      );
      await expectLater(
        session.saveTextEdit(
          '/srv/project/README.md',
          '# Local Edit',
          doc.baseline,
        ),
        throwsA(isA<RemoteFileConflictException>()),
      );
      expect(host.fileContents['/srv/project/README.md'], '# Server Edit');

      // Re-read fresh baseline and save -> succeeds.
      final fresh = await session.readTextForEdit('/srv/project/README.md');
      final updated = await session.saveTextEdit(
        '/srv/project/README.md',
        '# Merged Edit',
        fresh.baseline,
      );
      expect(host.fileContents['/srv/project/README.md'], '# Merged Edit');
      expect(updated?.size, utf8.encode('# Merged Edit').length);

      session.dispose();
      expect(released, 1);
      await expectLater(
        session.statFile('/srv/project/README.md'),
        throwsStateError,
      );
    },
  );

  testWidgets(
    'ServerFilesScreen browses, uploads, creates folder, deletes recursively, and marks updated files on resume/refresh',
    (tester) async {
      final host = _FakeServerFilesHost();
      late ServerFilesWorkspaceSession session;
      var pickerCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: ServerFilesScreen(
            initialPath: '/srv/project',
            createSession: () {
              session = ServerFilesWorkspaceSession(
                repository: host.createRepository(),
                remoteFiles: OwnedRemoteFiles(
                  source: host.createRemoteFilesSource(),
                  profileName: 'work',
                  storedSessionId: null,
                  release: () {},
                ),
                isCurrent: () => true,
                rootPath: '/srv/project',
                rootLabel: 'Project root',
                filePicker: () async {
                  pickerCalls++;
                  return PickedUploadFile(
                    name: 'upload.txt',
                    bytes: Uint8List.fromList(utf8.encode('from phone')),
                    mimeType: 'text/plain',
                  );
                },
              );
              return session;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Displays current path, folders, and files.
      expect(
        find.byKey(const ValueKey('server-files-current-path')),
        findsOneWidget,
      );
      expect(find.text('/srv/project'), findsOneWidget);
      expect(find.text('docs'), findsOneWidget);
      expect(find.text('README.md'), findsOneWidget);
      expect(find.text('main.dart'), findsOneWidget);

      // Verify 48dp touch targets on icon-only controls.
      for (final key in [
        'server-files-up',
        'server-files-root',
        'server-files-upload',
        'server-files-new-folder',
      ]) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      expect(find.byKey(const ValueKey('server-files-refresh')), findsNothing);

      // External update + foreground resume triggers quiet refresh and Updated badge.
      host.mutateFileExternally(
        '/srv/project/README.md',
        '# Updated remotely',
        300.0,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('server-file-updated-/srv/project/README.md'),
        ),
        findsOneWidget,
      );
      expect(find.text('Updated'), findsOneWidget);

      // Upload from phone.
      await tester.tap(find.byKey(const ValueKey('server-files-upload')));
      await tester.pumpAndSettle();
      expect(pickerCalls, 1);
      expect(find.text('upload.txt'), findsOneWidget);

      // Navigate into subfolder and back to project root.
      await tester.tap(
        find.byKey(const ValueKey('server-file-entry-/srv/project/docs')),
      );
      await tester.pumpAndSettle();
      expect(find.text('/srv/project/docs'), findsOneWidget);
      expect(find.text('guide.md'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('server-files-root')));
      await tester.pumpAndSettle();
      expect(find.text('/srv/project'), findsOneWidget);

      // Create new folder via dialog.
      await tester.tap(find.byKey(const ValueKey('server-files-new-folder')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('server-files-new-folder-input')),
        'assets',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('server-files-new-folder-confirm')),
      );
      await tester.pumpAndSettle();
      expect(find.text('/srv/project/assets'), findsOneWidget);
      expect(find.text('This folder is empty.'), findsOneWidget);

      // Go up to /srv/project and delete docs directory recursively.
      await tester.tap(find.byKey(const ValueKey('server-files-up')));
      await tester.pumpAndSettle();
      expect(find.text('/srv/project'), findsOneWidget);

      host.deleteGate = Completer<void>();
      await tester.tap(
        find.byKey(const ValueKey('server-file-delete-/srv/project/docs')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Delete folder?'), findsOneWidget);
      expect(
        find.textContaining('all files and subfolders inside it'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('server-files-delete-confirm')),
      );
      await tester.pump();
      // Dialog stays open with progress indicator while delete is held.
      expect(find.text('Delete folder?'), findsOneWidget);
      host.deleteGate!.complete();
      host.deleteGate = null;
      await tester.pumpAndSettle();
      expect(find.text('Delete folder?'), findsNothing);
      expect(find.text('docs'), findsNothing);
      expect(
        host.requests.any(
          (req) =>
              req.$1 == 'DELETE:files' &&
              (req.$2 as Map)['path'] == '/srv/project/docs' &&
              (req.$2 as Map)['recursive'] == true,
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RemoteFileViewerScreen detects server change and deletion, reloads on tap, and protects quick edits against conflicts',
    (tester) async {
      final host = _FakeServerFilesHost();
      final session = ServerFilesWorkspaceSession(
        repository: host.createRepository(),
        remoteFiles: OwnedRemoteFiles(
          source: host.createRemoteFilesSource(),
          profileName: 'work',
          storedSessionId: null,
          release: () {},
        ),
        isCurrent: () => true,
        rootPath: '/srv/project',
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: RemoteFileViewerScreen(
            session: session,
            path: '/srv/project/README.md',
            title: 'README.md',
            initialFingerprint: const RemoteFileFingerprint(
              size: 15,
              mtime: 100.0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Markdown renders formatted by default, and toggles to raw source.
      expect(find.text('Hello Project'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('remote-file-toggle-markdown')),
      );
      await tester.pumpAndSettle();
      expect(find.text('# Hello Project'), findsOneWidget);

      // Mobile/single-pane hides header refresh icon in favor of pull-to-refresh.
      expect(find.byKey(const ValueKey('remote-file-refresh')), findsNothing);

      // Server updates the file -> pull-to-refresh shows changed-file banner.
      host.mutateFileExternally('/srv/project/README.md', '# Server V2', 400.0);
      await pullToRefresh(tester, settle: true);
      expect(
        find.byKey(const ValueKey('remote-file-changed-banner')),
        findsOneWidget,
      );
      expect(find.text('File changed on server'), findsOneWidget);

      // Tap icon-only Reload button to load the new content.
      await tester.tap(
        find.byKey(const ValueKey('remote-file-reload-changed')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('remote-file-changed-banner')),
        findsNothing,
      );
      expect(find.text('# Server V2'), findsOneWidget);

      // Open quick editor, modify text, simulate concurrent server change -> conflict error keeps draft.
      await tester.tap(find.byKey(const ValueKey('remote-file-edit')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('remote-file-editor-field')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('remote-file-editor-field')),
        '# My Local Draft',
      );
      host.mutateFileExternally(
        '/srv/project/README.md',
        '# Concurrent Server Edit',
        500.0,
      );
      await tester.tap(find.byKey(const ValueKey('remote-file-editor-save')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('remote-file-editor-error')),
        findsOneWidget,
      );
      expect(find.textContaining('changed on the server'), findsOneWidget);
      expect(find.text('# My Local Draft'), findsOneWidget);
      expect(
        host.fileContents['/srv/project/README.md'],
        '# Concurrent Server Edit',
      );

      // Cancel editor, pull-to-refresh and reload fresh version, then edit and save cleanly.
      await tester.tap(find.byKey(const ValueKey('remote-file-editor-cancel')));
      await tester.pumpAndSettle();
      await pullToRefresh(tester, settle: true);
      await tester.tap(
        find.byKey(const ValueKey('remote-file-reload-changed')),
      );
      await tester.pumpAndSettle();
      expect(find.text('# Concurrent Server Edit'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('remote-file-edit')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('remote-file-editor-field')),
        '# Clean Save',
      );
      await tester.tap(find.byKey(const ValueKey('remote-file-editor-save')));
      await tester.pumpAndSettle();
      expect(find.text('# Clean Save'), findsOneWidget);
      expect(host.fileContents['/srv/project/README.md'], '# Clean Save');

      // Delete file on server -> foreground resume shows missing banner while keeping content visible.
      host.removeFileExternally('/srv/project/README.md');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('remote-file-missing-banner')),
        findsOneWidget,
      );
      expect(
        find.text('This file was moved or deleted on the server'),
        findsOneWidget,
      );
      expect(find.text('# Clean Save'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RemoteFileViewerScreen keeps header refresh icon on two-pane desktop widths',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final host = _FakeServerFilesHost();
      final session = ServerFilesWorkspaceSession(
        repository: host.createRepository(),
        remoteFiles: OwnedRemoteFiles(
          source: host.createRemoteFilesSource(),
          profileName: 'work',
          storedSessionId: null,
          release: () {},
        ),
        isCurrent: () => true,
        rootPath: '/srv/project',
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: RemoteFileViewerScreen(
            session: session,
            path: '/srv/project/README.md',
            title: 'README.md',
            initialFingerprint: const RemoteFileFingerprint(
              size: 15,
              mtime: 100.0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('remote-file-refresh')), findsOneWidget);
      host.mutateFileExternally('/srv/project/README.md', '# Server V2', 400.0);
      await tester.tap(find.byKey(const ValueKey('remote-file-refresh')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('remote-file-changed-banner')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    for (final (scale, width) in [(1.0, 390.0), (2.0, 320.0)]) {
      testWidgets(
        'ServerFilesScreen renders cleanly in ${brightness.name} at ${scale}x (${width.toInt()}dp)',
        (tester) async {
          tester.view.physicalSize = Size(width, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final host = _FakeServerFilesHost();
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: ServerFilesScreen(
                initialPath: '/srv/project',
                createSession: () => ServerFilesWorkspaceSession(
                  repository: host.createRepository(),
                  remoteFiles: OwnedRemoteFiles(
                    source: host.createRemoteFilesSource(),
                    profileName: 'work',
                    storedSessionId: null,
                    release: () {},
                  ),
                  isCurrent: () => true,
                  rootPath: '/srv/project',
                  filePicker: () async => null,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Files'), findsOneWidget);
          expect(find.text('README.md'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'ServerFilesScreen Back steps through previous folders with immediate loading feedback until landing folder, then returns to previous screen',
    (tester) async {
      final host = _FakeServerFilesHost();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    unawaited(
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => ServerFilesScreen(
                            initialPath: '/srv/project',
                            createSession: () => ServerFilesWorkspaceSession(
                              repository: host.createRepository(),
                              remoteFiles: OwnedRemoteFiles(
                                source: host.createRemoteFilesSource(),
                                profileName: 'work',
                                storedSessionId: null,
                                release: () {},
                              ),
                              isCurrent: () => true,
                              rootPath: '/srv/project',
                              rootLabel: 'Project root',
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Previous screen'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openFiles() async {
        await tester.tap(find.text('Previous screen'));
        await tester.pumpAndSettle();
        expect(find.text('/srv/project'), findsOneWidget);
      }

      // 1. Drill down /srv/project -> docs -> sub, then step back with system Back (held read)
      //    and app bar Back, then pop to previous screen at landing folder.
      await openFiles();
      await tester.tap(
        find.byKey(const ValueKey('server-file-entry-/srv/project/docs')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('server-file-entry-/srv/project/docs/sub')),
      );
      await tester.pumpAndSettle();
      expect(find.text('/srv/project/docs/sub'), findsOneWidget);

      // Hold the Back read to verify immediate visible path + header Wing feedback.
      host.readDirectoryGate = Completer<void>();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump();
      expect(find.text('Previous screen'), findsNothing);
      expect(find.text('/srv/project/docs'), findsOneWidget);
      expect(find.bySemanticsLabel('Loading folder'), findsOneWidget);
      host.readDirectoryGate!.complete();
      host.readDirectoryGate = null;
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Loading folder'), findsNothing);
      expect(find.text('/srv/project/docs'), findsOneWidget);
      expect(find.text('guide.md'), findsOneWidget);

      // App bar Back arrow also steps back to landing folder.
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('/srv/project'), findsOneWidget);
      expect(find.text('README.md'), findsOneWidget);

      // Back at landing folder pops Files screen back to previous screen.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Previous screen'), findsOneWidget);

      // 2. Navigating up above landing folder and into sibling steps back to landing, then pops.
      await openFiles();
      await tester.tap(find.byKey(const ValueKey('server-files-up')));
      await tester.pumpAndSettle();
      expect(find.text('/srv'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('server-file-entry-/srv/other')),
      );
      await tester.pumpAndSettle();
      expect(find.text('/srv/other'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('/srv'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('/srv/project'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Previous screen'), findsOneWidget);

      // 3. Returning to root via Home unwinds history so Back exits cleanly.
      await openFiles();
      await tester.tap(
        find.byKey(const ValueKey('server-file-entry-/srv/project/docs')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('server-files-root')));
      await tester.pumpAndSettle();
      expect(find.text('/srv/project'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Previous screen'), findsOneWidget);

      // 4. Opening a file viewer pushes on top; Back closes viewer -> subfolder -> landing -> previous screen.
      await openFiles();
      await tester.tap(
        find.byKey(const ValueKey('server-file-entry-/srv/project/docs')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey('server-file-entry-/srv/project/docs/guide.md'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Guide'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('/srv/project/docs'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('/srv/project'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Previous screen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ServerFilesScreen opens PDF files directly in PdfPreviewScreen without readText',
    (tester) async {
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j2ioAAAAASUVORK5CYII=',
      );
      const channel = MethodChannel(PdfPreviewService.channelName);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'open' => {'documentId': 'srv-pdf', 'pageCount': 1},
          'render' => png,
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final host = _FakeServerFilesHost();
      host.directories['/srv/project']!.add({
        'name': 'VIDGA-timber-v20.pdf',
        'path': '/srv/project/VIDGA-timber-v20.pdf',
        'is_directory': false,
        'size': 4,
        'mtime': 102.0,
        'mime_type': 'application/pdf',
      });
      host.fileContents['/srv/project/VIDGA-timber-v20.pdf'] = '%PDF';
      final remoteSource = _FakeProfileRemoteFilesDataSource(host);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: ServerFilesScreen(
            initialPath: '/srv/project',
            createSession: () => ServerFilesWorkspaceSession(
              repository: host.createRepository(),
              remoteFiles: OwnedRemoteFiles(
                source: remoteSource,
                profileName: 'work',
                storedSessionId: null,
                release: () {},
              ),
              isCurrent: () => true,
              rootPath: '/srv/project',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(
          const ValueKey('server-file-entry-/srv/project/VIDGA-timber-v20.pdf'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PdfPreviewScreen), findsOneWidget);
      expect(find.text('Page 1 of 1'), findsOneWidget);
      expect(find.byTooltip('Open in app'), findsOneWidget);
      expect(find.byTooltip('Save or share'), findsOneWidget);
      expect(find.byTooltip('Download'), findsOneWidget);
      expect(remoteSource.readTextCalls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ServerFilesScreen upload shows frame-0 pulsing banner, settles to 5s green confirmation, and clears cleanly on cancel or failure',
    (tester) async {
      final host = _FakeServerFilesHost();
      Completer<PickedUploadFile?>? pickerGate;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: ServerFilesScreen(
            initialPath: '/srv/project',
            createSession: () => ServerFilesWorkspaceSession(
              repository: host.createRepository(),
              remoteFiles: OwnedRemoteFiles(
                source: host.createRemoteFilesSource(),
                profileName: 'work',
                storedSessionId: null,
                release: () {},
              ),
              isCurrent: () => true,
              rootPath: '/srv/project',
              rootLabel: 'Project root',
              filePicker: () => pickerGate!.future,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Upload success: frame-0 pulsing banner -> 5s auto-dismissing green confirmation.
      pickerGate = Completer<PickedUploadFile?>();
      host.uploadGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('server-files-upload')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('server-files-operation-banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('server-files-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Uploading file…'), findsOneWidget);
      expect(find.text('Sending file to Hermes'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      pickerGate.complete(
        PickedUploadFile(
          name: 'report.txt',
          bytes: Uint8List.fromList(utf8.encode('hello')),
          mimeType: 'text/plain',
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.bySemanticsLabel('Uploading file'), findsOneWidget);

      host.uploadGate!.complete();
      host.uploadGate = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('server-files-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('File uploaded'), findsOneWidget);
      expect(find.text('Saved report.txt to Hermes.'), findsOneWidget);
      expect(find.text('report.txt'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('server-files-operation-banner')),
        findsNothing,
      );

      // 2. Cancelled picker clears the running banner cleanly without false success.
      pickerGate = Completer<PickedUploadFile?>();
      await tester.tap(find.byKey(const ValueKey('server-files-upload')));
      await tester.pump();
      expect(find.text('Uploading file…'), findsOneWidget);
      pickerGate.complete(null);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('server-files-operation-banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('server-files-operation-success-icon')),
        findsNothing,
      );

      // 3. Failed upload clears the running banner cleanly and surfaces retry error.
      host.failUpload = true;
      pickerGate = Completer<PickedUploadFile?>();
      await tester.tap(find.byKey(const ValueKey('server-files-upload')));
      await tester.pump();
      expect(find.text('Uploading file…'), findsOneWidget);
      pickerGate.complete(
        PickedUploadFile(
          name: 'broken.txt',
          bytes: Uint8List.fromList(utf8.encode('oops')),
          mimeType: 'text/plain',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('server-files-operation-banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('server-files-operation-success-icon')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('server-files-error')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ServerFilesScreen shows icon-only Rename only when fs_rename is supported, holds StudioDialog busy state, recovers on 501, and tracks renamed path',
    (tester) async {
      final host = _FakeServerFilesHost()..fsRenameSupported = false;
      late ServerFilesWorkspaceSession session;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: ServerFilesScreen(
            initialPath: '/srv/project',
            createSession: () {
              session = ServerFilesWorkspaceSession(
                repository: host.createRepository(),
                remoteFiles: OwnedRemoteFiles(
                  source: host.createRemoteFilesSource(),
                  profileName: 'work',
                  storedSessionId: null,
                  release: () {},
                ),
                isCurrent: () => true,
                rootPath: '/srv/project',
              );
              return session;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hidden when status.fs_rename is false.
      expect(
        find.byKey(const ValueKey('server-file-rename-/srv/project/README.md')),
        findsNothing,
      );

      // Refresh after fs_rename becomes true -> Rename icon appears on rows.
      host.fsRenameSupported = true;
      await session.refresh();
      await tester.pumpAndSettle();
      final renameButton = find.byKey(
        const ValueKey('server-file-rename-/srv/project/README.md'),
      );
      expect(renameButton, findsOneWidget);
      expect(tester.getSize(renameButton).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(renameButton).height, greaterThanOrEqualTo(48));

      // Open Rename dialog -> reject path separator client-side without network call.
      await tester.tap(renameButton);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('server-files-rename-input')),
        'sub/README.md',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('server-files-rename-confirm')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a valid name without path separators.'),
        findsOneWidget,
      );
      expect(host.requests.where((r) => r.$1 == 'fs/rename'), isEmpty);

      // Held 501 failure keeps dialog open with busy StudioFormActions then surfaces error inline.
      host.renameGate = Completer<void>();
      host.renameError = const DashboardHttpException(
        501,
        'fs/rename',
        responseDetail: 'Atomic rename is not supported on this filesystem',
      );
      await tester.enterText(
        find.byKey(const ValueKey('server-files-rename-input')),
        'OVERVIEW.md',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('server-files-rename-confirm')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('server-files-rename-confirm')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Renaming file'), findsOneWidget);
      host.renameGate!.complete();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(
            'Atomic rename is not supported on this filesystem.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('server-files-rename-input')),
        findsOneWidget,
      );

      // Open a tracked handle BEFORE rename so we can verify open-handle reconciliation.
      final openReadmeHandle = session.openDocument('/srv/project/README.md');
      addTearDown(openReadmeHandle.close);

      // Retry succeeds -> closes dialog, refreshes directory, and updates open handle.
      host.renameGate = null;
      host.renameError = null;
      await tester.tap(find.byKey(const ValueKey('server-files-rename-confirm')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('server-files-rename-input')),
        findsNothing,
      );
      expect(find.text('OVERVIEW.md'), findsOneWidget);
      expect(find.text('README.md'), findsNothing);
      expect(openReadmeHandle.path, '/srv/project/OVERVIEW.md');
      final preview = await openReadmeHandle.readText();
      expect(preview.path, '/srv/project/OVERVIEW.md');
      expect(preview.text, '# Hello Project');
      // Fresh literal lookup of the old path is NOT redirected to OVERVIEW.md.
      await expectLater(
        session.readText('/srv/project/README.md'),
        throwsA(isA<DashboardHttpException>()),
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'H7: renaming a.txt -> b.txt never redirects fresh reads, stats, downloads, or edits of a recreated a.txt',
    () async {
      final host = _FakeServerFilesHost()..fsRenameSupported = true;
      host.createFileExternally('/srv/project/a.txt', 'original-A', 100.0);
      final session = ServerFilesWorkspaceSession(
        repository: host.createRepository(),
        remoteFiles: OwnedRemoteFiles(
          source: host.createRemoteFilesSource(),
          profileName: 'work',
          storedSessionId: null,
          release: () {},
        ),
        isCurrent: () => true,
        rootPath: '/srv/project',
      );
      addTearDown(session.dispose);
      await session.open('/srv/project');

      // An already-open handle tracks a.txt across the rename.
      final openHandle = session.openDocument('/srv/project/a.txt');
      addTearDown(openHandle.close);
      final originalEntry = session.entries.firstWhere(
        (e) => e.path == '/srv/project/a.txt',
      );
      final renamed = await session.renameEntry(originalEntry, 'b.txt');
      expect(renamed, '/srv/project/b.txt');
      expect(openHandle.path, '/srv/project/b.txt');

      // Another client creates a brand new a.txt at the old path.
      host.createFileExternally('/srv/project/a.txt', 'brand-new-A', 200.0);

      // Fresh path operations on a.txt must operate strictly on a.txt, never b.txt.
      final statNewA = await session.statFile('/srv/project/a.txt');
      expect(statNewA?.path, '/srv/project/a.txt');
      expect(statNewA?.mtime, 200.0);

      final readNewA = await session.readText('/srv/project/a.txt');
      expect(readNewA.path, '/srv/project/a.txt');
      expect(readNewA.text, 'brand-new-A');

      final downloadNewA = await session.download('/srv/project/a.txt');
      expect(downloadNewA.filename, 'a.txt');
      expect(utf8.decode(downloadNewA.bytes), 'brand-new-A');

      final editDocNewA = await session.readTextForEdit('/srv/project/a.txt');
      expect(editDocNewA.preview.path, '/srv/project/a.txt');
      expect(editDocNewA.preview.text, 'brand-new-A');
      await session.saveTextEdit(
        '/srv/project/a.txt',
        'edited-new-A',
        editDocNewA.baseline,
      );
      expect(host.fileContents['/srv/project/a.txt'], 'edited-new-A');
      expect(host.fileContents['/srv/project/b.txt'], 'original-A');

      // Meanwhile, the pre-rename open handle still operates on b.txt.
      final openRead = await openHandle.readText();
      expect(openRead.path, '/srv/project/b.txt');
      expect(openRead.text, 'original-A');
    },
  );

  test(
    'H7: directory rename and rename chains reconcile only already-open handles while recreated paths remain literal',
    () async {
      final host = _FakeServerFilesHost()..fsRenameSupported = true;
      final session = ServerFilesWorkspaceSession(
        repository: host.createRepository(),
        remoteFiles: OwnedRemoteFiles(
          source: host.createRemoteFilesSource(),
          profileName: 'work',
          storedSessionId: null,
          release: () {},
        ),
        isCurrent: () => true,
        rootPath: '/srv/project',
      );
      addTearDown(session.dispose);
      await session.open('/srv/project');

      // Open handle to descendant before renaming parent directory docs -> guides.
      final guideHandle = session.openDocument('/srv/project/docs/guide.md');
      addTearDown(guideHandle.close);
      final docsEntry = session.entries.firstWhere(
        (e) => e.path == '/srv/project/docs',
      );
      expect(await session.renameEntry(docsEntry, 'guides'), '/srv/project/guides');
      expect(guideHandle.path, '/srv/project/guides/guide.md');

      // Another client recreates /srv/project/docs/guide.md.
      host.createDirectoryExternally('/srv/project/docs');
      host.createFileExternally(
        '/srv/project/docs/guide.md',
        '# Recreated Docs Guide',
        300.0,
        mimeType: 'text/markdown',
      );

      // Fresh read/edit on recreated /srv/project/docs/guide.md targets docs, NOT guides.
      final recreatedDoc = await session.readTextForEdit(
        '/srv/project/docs/guide.md',
      );
      expect(recreatedDoc.preview.path, '/srv/project/docs/guide.md');
      expect(recreatedDoc.preview.text, '# Recreated Docs Guide');
      await session.saveTextEdit(
        '/srv/project/docs/guide.md',
        '# Edited Recreated Docs',
        recreatedDoc.baseline,
      );
      expect(
        host.fileContents['/srv/project/docs/guide.md'],
        '# Edited Recreated Docs',
      );
      expect(host.fileContents['/srv/project/guides/guide.md'], '# Guide');

      // Chain another rename on the moved file: guides/guide.md -> guides/handbook.md -> guides/manual.md.
      await session.open('/srv/project/guides');
      final movedGuideEntry = session.entries.firstWhere(
        (e) => e.path == '/srv/project/guides/guide.md',
      );
      expect(
        await session.renameEntry(movedGuideEntry, 'handbook.md'),
        '/srv/project/guides/handbook.md',
      );
      expect(guideHandle.path, '/srv/project/guides/handbook.md');

      final handbookEntry = session.entries.firstWhere(
        (e) => e.path == '/srv/project/guides/handbook.md',
      );
      expect(
        await session.renameEntry(handbookEntry, 'manual.md'),
        '/srv/project/guides/manual.md',
      );
      expect(guideHandle.path, '/srv/project/guides/manual.md');

      // Recreated intermediate path handbook.md stays completely independent.
      host.createFileExternally(
        '/srv/project/guides/handbook.md',
        '# New Handbook',
        350.0,
        mimeType: 'text/markdown',
      );
      expect(
        (await session.readText('/srv/project/guides/handbook.md')).text,
        '# New Handbook',
      );
      expect((await guideHandle.readText()).path, '/srv/project/guides/manual.md');
      expect((await guideHandle.readText()).text, '# Guide');
    },
  );
}
