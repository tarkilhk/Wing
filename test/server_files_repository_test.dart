import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/server_files_repository.dart';

void main() {
  test('default directory uses the profile terminal cwd endpoint', () async {
    final files = ServerFilesRepository(
      read: (endpoint, query) async {
        expect(endpoint, 'fs/default-cwd');
        expect(query, isEmpty);
        return {'cwd': '/workspace/team', 'branch': null};
      },
      write: null,
    );
    expect(await files.defaultDirectory(), '/workspace/team');
  });

  for (final cwd in [null, 42, '', 'relative', '/work/../other']) {
    test('default directory rejects invalid cwd $cwd', () async {
      final files = ServerFilesRepository(
        read: (_, _) async => {'cwd': cwd},
        write: null,
      );
      await expectLater(files.defaultDirectory(), throwsFormatException);
    });
  }

  test(
    'directory keeps canonical folders and omits broken or secret links',
    () async {
      final files = ServerFilesRepository(
        read: (endpoint, query) async {
          expect(endpoint, 'files');
          expect(query, {'path': '/work'});
          return {
            'path': '/work',
            'parent': '/',
            'entries': [
              {
                'name': 'project',
                'path': '/work/project',
                'is_directory': true,
              },
              {
                'name': 'broken',
                'path': '/work/broken',
                'is_directory': true,
                'broken_link': true,
              },
              {'name': 'secret', 'path': '/root/.ssh', 'is_directory': true},
              {'name': 'alias', 'path': '/work/../other', 'is_directory': true},
            ],
          };
        },
        write: null,
      );
      final listing = await files.directory('/work');
      expect(listing.path, '/work');
      expect(listing.parent, '/');
      expect(listing.entries.map((entry) => entry.path), ['/work/project']);
    },
  );

  test('read-only shared files cannot create directories', () async {
    final files = ServerFilesRepository(read: (_, _) async => {}, write: null);
    await expectLater(
      files.createDirectory('/work/new', canDispatch: () => true),
      throwsStateError,
    );
  });

  test('mkdir returns only the confirmed canonical directory', () async {
    var writes = 0;
    final files = ServerFilesRepository(
      read: (_, _) async => {},
      write: (endpoint, body, canDispatch) async {
        expect(endpoint, 'files/mkdir');
        expect(body, {'path': '/work/new'});
        expect(canDispatch(), isTrue);
        writes++;
        return {
          'ok': true,
          'path': '/resolved/new',
          'entry': {'path': '/resolved/new', 'is_directory': true},
        };
      },
    );
    expect(
      await files.createDirectory('/work/new', canDispatch: () => true),
      '/resolved/new',
    );
    expect(writes, 1);
  });

  for (final acknowledgement in <Map<String, dynamic>>[
    {'ok': false},
    {'path': ''},
    {'entry': null},
    {
      'entry': {'path': '/different', 'is_directory': true},
    },
    {
      'entry': {'path': '/work/new', 'is_directory': false},
    },
    {
      'path': '/work/../new',
      'entry': {'path': '/work/../new', 'is_directory': true},
    },
    {
      'path': '/root/.ssh/new',
      'entry': {'path': '/root/.ssh/new', 'is_directory': true},
    },
  ]) {
    test(
      'mkdir rejects unconfirmed or inadmissible acknowledgement $acknowledgement',
      () async {
        final files = ServerFilesRepository(
          read: (_, _) async => {},
          write: (_, _, _) async => {
            'ok': true,
            'path': '/work/new',
            'entry': {'path': '/work/new', 'is_directory': true},
            ...acknowledgement,
          },
        );
        await expectLater(
          files.createDirectory('/work/new', canDispatch: () => true),
          throwsA(anyOf(isA<StateError>(), isA<FormatException>())),
        );
      },
    );
  }

  test(
    'mkdir passes its current admission to the physical write and keeps unsent failure',
    () async {
      var active = true;
      final retired = DashboardRequestNotSentException(StateError('Retired'));
      final files = ServerFilesRepository(
        read: (_, _) async => {},
        write: (_, _, canDispatch) async {
          active = false;
          expect(canDispatch(), isFalse);
          throw retired;
        },
      );
      await expectLater(
        files.createDirectory('/work/new', canDispatch: () => active),
        throwsA(same(retired)),
      );
    },
  );

  test('mkdir rejects credential paths before transport', () async {
    var writes = 0;
    final files = ServerFilesRepository(
      read: (_, _) async => {},
      write: (_, _, _) async {
        writes++;
        return {};
      },
    );
    await expectLater(
      files.createDirectory('/root/.ssh/new', canDispatch: () => true),
      throwsFormatException,
    );
    expect(writes, 0);
  });

  test('shared bytes retain size and canonical read admission', () async {
    var reads = 0;
    var target = '/work/note.md';
    final files = ServerFilesRepository(
      read: (endpoint, query) async {
        reads++;
        if (endpoint == 'files') {
          return {
            'path': '/work',
            'parent': '/',
            'entries': [
              {
                'name': 'note.md',
                'path': '/work/note.md',
                'is_directory': false,
                'size': 4,
                'mime_type': 'text/markdown',
              },
            ],
          };
        }
        expect(endpoint, 'files/read');
        expect(query, {'path': '/work/note.md'});
        return {
          'path': target,
          'size': 4,
          'data_url':
              'data:text/markdown;base64,${base64.encode(utf8.encode('note'))}',
        };
      },
      write: null,
    );
    final entry = await files.entry('/work/note.md');
    await expectLater(files.bytes(entry, maxBytes: 3), throwsFormatException);
    expect(reads, 1);
    expect(utf8.decode(await files.bytes(entry, maxBytes: 4)), 'note');
    target = '/work/replaced.md';
    await expectLater(files.bytes(entry, maxBytes: 4), throwsFormatException);
  });

  test('directory parses mtime, locked_root and can_change_path', () async {
    final files = ServerFilesRepository(
      read: (endpoint, query) async {
        expect(endpoint, 'files');
        return {
          'path': '/srv/project',
          'parent': null,
          'locked_root': '/srv/project',
          'can_change_path': false,
          'entries': [
            {
              'name': 'README.md',
              'path': '/srv/project/README.md',
              'is_directory': false,
              'size': 128,
              'mtime': 1730000123.5,
              'mime_type': 'text/markdown',
            },
          ],
        };
      },
      write: null,
    );
    final listing = await files.directory('/srv/project');
    expect(listing.lockedRoot, '/srv/project');
    expect(listing.canChangePath, isFalse);
    expect(listing.entries.single.mtime, 1730000123.5);
  });

  test('stat calls GET fs/stat and returns null on 404', () async {
    var missing = false;
    var includeMtime = true;
    final files = ServerFilesRepository(
      read: (endpoint, query) async {
        expect(endpoint, 'fs/stat');
        expect(query['path'], '/srv/project/notes.md');
        if (missing) {
          throw const DashboardHttpException(
            404,
            'fs/stat',
            responseDetail: 'File not found',
          );
        }
        return {
          'path': '/srv/project/notes.md',
          'size': 42,
          'stamp': 'abc123stamp',
          if (includeMtime) 'mtimeMs': 100250.0,
        };
      },
      write: null,
    );
    final meta = await files.statMetadata(
      '/srv/project/notes.md',
      sessionId: 'sess-1',
    );
    expect(meta, isNotNull);
    expect(meta!.size, 42);
    expect(meta.stamp, 'abc123stamp');
    expect(meta.mtimeMs, 100250.0);
    expect(meta.mtimeSeconds, 100.25);

    final found = await files.stat('/srv/project/notes.md');
    expect(found, isNotNull);
    expect(found!.size, 42);
    expect(found.mtime, 100.25);

    includeMtime = false;
    final sshStat = await files.statMetadata('/srv/project/notes.md');
    expect(sshStat, isNotNull);
    expect(sshStat!.mtimeMs, isNull);
    expect(sshStat.stamp, 'abc123stamp');

    missing = true;
    expect(await files.stat('/srv/project/notes.md'), isNull);
  });

  test('readRenameCapability reads fs_rename from GET /api/status', () async {
    var supported = true;
    final files = ServerFilesRepository(
      read: (endpoint, query) async {
        expect(endpoint, 'status');
        expect(query, isEmpty);
        return {'fs_rename': supported};
      },
      write: null,
    );
    expect(await files.readRenameCapability(), isTrue);
    supported = false;
    expect(await files.readRenameCapability(), isFalse);
  });

  test('renameEntry sends POST fs/rename, rejects invalid names and surfaces 501 cleanly', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    Object? nextError;
    final files = ServerFilesRepository(
      read: (_, _) async => {},
      write: (endpoint, body, canDispatch) async {
        expect(canDispatch(), isTrue);
        if (nextError != null) throw nextError;
        calls.add((endpoint, body));
        return {'ok': true, 'path': '/srv/project/${body['name']}'};
      },
    );

    final renamed = await files.renameEntry(
      '/srv/project/old.md',
      'new.md',
      canDispatch: () => true,
    );
    expect(renamed, '/srv/project/new.md');
    expect(calls, hasLength(1));
    expect(calls.single.$1, 'fs/rename');
    expect(calls.single.$2, {'path': '/srv/project/old.md', 'name': 'new.md'});

    for (final bad in ['', '   ', '.', '..', 'a/b.md', r'a\b.md', '.env']) {
      await expectLater(
        files.renameEntry('/srv/project/old.md', bad, canDispatch: () => true),
        throwsFormatException,
      );
    }
    await expectLater(
      files.renameEntry('/', 'root2', canDispatch: () => true),
      throwsFormatException,
    );
    expect(calls, hasLength(1));

    nextError = const DashboardHttpException(
      501,
      'fs/rename',
      responseDetail: 'Atomic rename is not supported on this filesystem',
    );
    await expectLater(
      files.renameEntry('/srv/project/old.md', 'new2.md', canDispatch: () => true),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Atomic rename is not supported'),
        ),
      ),
    );

    nextError = const DashboardHttpException(
      501,
      'fs/rename',
      responseDetail:
          "Filesystem rename is not supported for terminal backend 'docker'",
    );
    await expectLater(
      files.renameEntry('/srv/project/old.md', 'new3.md', canDispatch: () => true),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('workspace backend'),
        ),
      ),
    );
  });

  test('delete sends JSON body with recursive flag and guards root/credentials', () async {
    final deleted = <(String, Map<String, dynamic>)>[];
    final files = ServerFilesRepository(
      read: (_, _) async => {},
      write: null,
      deleteEntry: (endpoint, body, canDispatch) async {
        expect(canDispatch(), isTrue);
        deleted.add((endpoint, body));
        return {'ok': true, 'path': body['path']};
      },
    );
    await files.delete('/srv/project/old.txt', canDispatch: () => true);
    await files.delete(
      '/srv/project/dir',
      recursive: true,
      canDispatch: () => true,
    );
    expect(deleted, hasLength(2));
    expect(deleted[0].$1, 'files');
    expect(deleted[0].$2, {
      'path': '/srv/project/old.txt',
      'recursive': false,
    });
    expect(deleted[1].$1, 'files');
    expect(deleted[1].$2, {'path': '/srv/project/dir', 'recursive': true});
    await expectLater(
      files.delete('/', canDispatch: () => true),
      throwsFormatException,
    );
    await expectLater(
      files.delete('/root/.ssh/id_rsa', canDispatch: () => true),
      throwsFormatException,
    );
  });

  test('uploadFile encodes base64 data_url and parses returned entry', () async {
    late String capturedEndpoint;
    late Map<String, dynamic> capturedBody;
    final files = ServerFilesRepository(
      read: (_, _) async => {},
      write: (endpoint, body, canDispatch) async {
        expect(canDispatch(), isTrue);
        capturedEndpoint = endpoint;
        capturedBody = body;
        return {
          'ok': true,
          'path': '/srv/project/hello.txt',
          'entry': {
            'name': 'hello.txt',
            'path': '/srv/project/hello.txt',
            'is_directory': false,
            'size': 5,
            'mtime': 200.0,
            'mime_type': 'text/plain',
          },
        };
      },
    );
    final uploaded = await files.uploadFile(
      directoryPath: '/srv/project',
      fileName: 'hello.txt',
      bytes: utf8.encode('hello'),
      mimeType: 'text/plain',
      canDispatch: () => true,
    );
    expect(capturedEndpoint, 'files/upload');
    expect(capturedBody['path'], '/srv/project/hello.txt');
    expect(capturedBody['overwrite'], isTrue);
    expect(
      capturedBody['data_url'],
      'data:text/plain;base64,${base64Encode(utf8.encode('hello'))}',
    );
    expect(uploaded?.name, 'hello.txt');
    expect(uploaded?.mtime, 200.0);
  });

  test('writeText sends fs/write-text with optional session_id', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    final files = ServerFilesRepository(
      read: (_, _) async => {},
      write: null,
      writeTextEntry: (endpoint, body, canDispatch) async {
        expect(canDispatch(), isTrue);
        calls.add((endpoint, body));
        return {'ok': true, 'path': body['path'], 'byteSize': 11};
      },
    );
    final bytesWithoutSession = await files.writeText(
      path: '/srv/project/app.dart',
      content: 'void main()',
      canDispatch: () => true,
    );
    final bytesWithSession = await files.writeText(
      path: '/srv/project/app.dart',
      content: 'void main()',
      sessionId: 'chat-42',
      canDispatch: () => true,
    );
    expect(bytesWithoutSession, 11);
    expect(bytesWithSession, 11);
    expect(calls, hasLength(2));
    expect(calls[0].$1, 'fs/write-text');
    expect(calls[0].$2, {
      'path': '/srv/project/app.dart',
      'content': 'void main()',
    });
    expect(calls[1].$1, 'fs/write-text');
    expect(calls[1].$2, {
      'path': '/srv/project/app.dart',
      'content': 'void main()',
      'session_id': 'chat-42',
    });
  });
}
