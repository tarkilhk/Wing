import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/server_files_browser.dart';
import 'package:wing/core/services/server_files_repository.dart';

Map<String, dynamic> listing(String path, {String? parent}) => {
  'path': path,
  'parent': parent,
  'entries': const [],
};

void main() {
  test(
    'latest navigation wins and obsolete completion cannot clear progress',
    () async {
      final first = Completer<Map<String, dynamic>>(),
          second = Completer<Map<String, dynamic>>();
      final browser = ServerFilesBrowser(
        files: ServerFilesRepository(
          read: (_, query) =>
              query['path'] == '/first' ? first.future : second.future,
          write: null,
        ),
        isCurrent: () => true,
      );
      addTearDown(browser.dispose);
      final a = browser.open('/first');
      final b = browser.open('/second');
      first.complete(listing('/first'));
      await a;
      expect(browser.busy, isTrue);
      expect(browser.directory, isNull);
      second.complete(listing('/second'));
      await b;
      expect(browser.directory!.path, '/second');
      expect(browser.busy, isFalse);
    },
  );

  test('retired visit suppresses late directory results', () async {
    final gate = Completer<Map<String, dynamic>>();
    var current = true;
    final browser = ServerFilesBrowser(
      files: ServerFilesRepository(read: (_, _) => gate.future, write: null),
      isCurrent: () => current,
    );
    addTearDown(browser.dispose);
    final read = browser.open();
    current = false;
    gate.complete(listing('/srv'));
    await read;
    expect(browser.directory, isNull);
    expect(browser.canSelect, isFalse);
    expect(browser.busy, isFalse);
  });

  test(
    'failed navigation retains confirmed directory and retry targets failed path',
    () async {
      final paths = <String?>[];
      var failing = true;
      final browser = ServerFilesBrowser(
        files: ServerFilesRepository(
          read: (_, query) async {
            final path = query['path'];
            paths.add(path);
            if (path == '/srv/child' && failing) throw StateError('denied');
            return listing(path ?? '/srv');
          },
          write: null,
        ),
        isCurrent: () => true,
      );
      addTearDown(browser.dispose);
      await browser.open();
      await browser.open('/srv/child');
      expect(browser.directory!.path, '/srv');
      expect(browser.error, isNotNull);
      expect(browser.canSelect, isTrue);
      failing = false;
      await browser.retry();
      expect(paths, [null, '/srv/child', '/srv/child']);
      expect(browser.error, isNull);
      expect(browser.directory!.path, '/srv/child');
    },
  );

  test(
    'creation uses confirmed path and one write; traversal is refused',
    () async {
      final gate = Completer<Map<String, dynamic>>();
      final writes = <String>[];
      final browser = ServerFilesBrowser(
        files: ServerFilesRepository(
          read: (_, query) async => listing(query['path'] ?? '/srv'),
          write: (_, body, active) {
            expect(active(), isTrue);
            writes.add(body['path'] as String);
            return gate.future;
          },
        ),
        isCurrent: () => true,
      );
      addTearDown(browser.dispose);
      await browser.open();
      expect(await browser.createFolder('../outside'), isFalse);
      expect(writes, isEmpty);
      final creating = browser.createFolder('new');
      expect(browser.creating, isTrue);
      expect(browser.canSelect, isFalse);
      expect(await browser.createFolder('duplicate'), isFalse);
      await browser.open('/other');
      expect(browser.directory!.path, '/srv');
      gate.complete({
        'ok': true,
        'path': '/srv/resolved',
        'entry': {'path': '/srv/resolved', 'is_directory': true},
      });
      expect(await creating, isTrue);
      expect(writes, ['/srv/new']);
      expect(browser.directory!.path, '/srv/resolved');
      expect(browser.canSelect, isTrue);
    },
  );

  test(
    'disposing during a write revokes dispatch and ignores late acknowledgement',
    () async {
      final gate = Completer<Map<String, dynamic>>();
      late bool Function() dispatch;
      final browser = ServerFilesBrowser(
        files: ServerFilesRepository(
          read: (_, query) async => listing('/srv'),
          write: (_, body, active) {
            dispatch = active;
            return gate.future;
          },
        ),
        isCurrent: () => true,
      );
      await browser.open();
      final creation = browser.createFolder('new');
      browser.dispose();
      expect(dispatch(), isFalse);
      gate.complete({
        'ok': true,
        'path': '/srv/new',
        'entry': {'path': '/srv/new', 'is_directory': true},
      });
      expect(await creation, isFalse);
    },
  );

  test(
    'tracks changedPaths by (size, mtime) across same-directory refreshes and clears on navigation',
    () async {
      var version = 1;
      final browser = ServerFilesBrowser(
        files: ServerFilesRepository(
          read: (_, query) async {
            final path = query['path'] ?? '/srv';
            if (path == '/srv/sub') {
              return {
                'path': '/srv/sub',
                'parent': '/srv',
                'entries': const [],
              };
            }
            return {
              'path': '/srv',
              'parent': '/',
              'entries': [
                {'name': 'sub', 'path': '/srv/sub', 'is_directory': true},
                {
                  'name': 'report.md',
                  'path': '/srv/report.md',
                  'is_directory': false,
                  'size': version == 1 ? 10 : 24,
                  'mtime': version == 1 ? 100.0 : 200.0,
                  'mime_type': 'text/markdown',
                },
                {
                  'name': 'stable.txt',
                  'path': '/srv/stable.txt',
                  'is_directory': false,
                  'size': 5,
                  'mtime': 50.0,
                  'mime_type': 'text/plain',
                },
              ],
            };
          },
          write: null,
        ),
        isCurrent: () => true,
      );
      addTearDown(browser.dispose);

      await browser.open('/srv');
      expect(browser.folders.map((e) => e.name), ['sub']);
      expect(browser.files.map((e) => e.name), ['report.md', 'stable.txt']);
      expect(browser.entries.length, 3);
      expect(browser.changedPaths, isEmpty);

      version = 2;
      await browser.refresh();
      expect(browser.changedPaths, {'/srv/report.md'});

      browser.clearChangedPath('/srv/report.md');
      expect(browser.changedPaths, isEmpty);

      version = 1;
      await browser.refresh();
      expect(browser.changedPaths, {'/srv/report.md'});

      await browser.open('/srv/sub');
      expect(browser.changedPaths, isEmpty);
    },
  );

  test(
    'goBack steps through visited folders to landing folder, unwinds revisits and ignores refreshes',
    () async {
      final reads = <String?>[];
      final browser = ServerFilesBrowser(
        files: ServerFilesRepository(
          read: (_, query) async {
            final path = query['path'] ?? '/srv/project';
            reads.add(path);
            final parent = switch (path) {
              '/srv/project/a/b' => '/srv/project/a',
              '/srv/project/a' => '/srv/project',
              '/srv/project' => '/srv',
              '/srv/other' => '/srv',
              _ => null,
            };
            return listing(path, parent: parent);
          },
          write: (_, body, active) async {
            expect(active(), isTrue);
            final path = body['path'] as String;
            return {
              'ok': true,
              'path': path,
              'entry': {'path': path, 'is_directory': true},
            };
          },
        ),
        isCurrent: () => true,
      );
      addTearDown(browser.dispose);

      await browser.open('/srv/project');
      expect(browser.canGoBack, isFalse);
      expect(await browser.goBack(), isFalse);

      // Drill down a -> b, refresh b (must not duplicate history), then step back.
      await browser.open('/srv/project/a');
      await browser.open('/srv/project/a/b');
      await browser.refresh();
      expect(browser.canGoBack, isTrue);

      expect(await browser.goBack(), isTrue);
      expect(browser.directory!.path, '/srv/project/a');
      expect(browser.canGoBack, isTrue);

      expect(await browser.goBack(), isTrue);
      expect(browser.directory!.path, '/srv/project');
      expect(browser.canGoBack, isFalse);
      expect(await browser.goBack(), isFalse);

      // Going up above landing folder and into a sibling still steps back to landing.
      await browser.up();
      expect(browser.directory!.path, '/srv');
      await browser.open('/srv/other');
      expect(await browser.goBack(), isTrue);
      expect(browser.directory!.path, '/srv');
      expect(await browser.goBack(), isTrue);
      expect(browser.directory!.path, '/srv/project');
      expect(browser.canGoBack, isFalse);

      // Revisiting an ancestor via up() or root open() unwinds history instead of looping back down.
      await browser.open('/srv/project/a');
      await browser.open('/srv/project/a/b');
      await browser.up();
      expect(browser.directory!.path, '/srv/project/a');
      expect(await browser.goBack(), isTrue);
      expect(browser.directory!.path, '/srv/project');
      expect(browser.canGoBack, isFalse);

      await browser.open('/srv/project/a');
      await browser.open('/srv/project/a/b');
      await browser.open('/srv/project');
      expect(browser.canGoBack, isFalse);

      // Creating a folder opens it and Back returns to the parent folder where we landed.
      expect(await browser.createFolder('created'), isTrue);
      expect(browser.directory!.path, '/srv/project/created');
      expect(browser.canGoBack, isTrue);
      expect(await browser.goBack(), isTrue);
      expect(browser.directory!.path, '/srv/project');
      expect(browser.canGoBack, isFalse);
      expect(reads.last, '/srv/project');
    },
  );

  test(
    'goBack handles failed forward navigation, failed back retry without trapping, and cancels in-flight forward loads',
    () async {
      final slow = Completer<Map<String, dynamic>>();
      var failA = false;
      var failLanding = false;
      final browser = ServerFilesBrowser(
        files: ServerFilesRepository(
          read: (_, query) {
            final path = query['path'] ?? '/srv/project';
            if (path == '/srv/project/slow') return slow.future;
            if (path == '/srv/project/denied') {
              return Future.error(StateError('denied'));
            }
            if (path == '/srv/project/a' && failA) {
              return Future.error(StateError('transient'));
            }
            if (path == '/srv/project' && failLanding) {
              return Future.error(StateError('offline'));
            }
            return Future.value(listing(path));
          },
          write: null,
        ),
        isCurrent: () => true,
      );
      addTearDown(browser.dispose);

      await browser.open('/srv/project');
      expect(browser.canGoBack, isFalse);

      // Failed forward open does not pollute back history.
      await browser.open('/srv/project/denied');
      expect(browser.directory!.path, '/srv/project');
      expect(browser.canGoBack, isFalse);

      // In-flight forward open can be cancelled immediately with goBack().
      final pendingSlow = browser.open('/srv/project/slow');
      expect(browser.busy, isTrue);
      expect(browser.displayedPath, '/srv/project/slow');
      expect(browser.canGoBack, isTrue);
      expect(await browser.goBack(), isTrue);
      expect(browser.busy, isFalse);
      expect(browser.displayedPath, '/srv/project');
      expect(browser.canGoBack, isFalse);
      slow.complete(listing('/srv/project/slow'));
      await pendingSlow;
      expect(browser.directory!.path, '/srv/project');
      expect(browser.canGoBack, isFalse);

      // Failed goBack retains current directory, retries cleanly without pushing current back,
      // and never traps when earlier history is unreachable.
      await browser.open('/srv/project/a');
      await browser.open('/srv/project/a/b');
      failA = true;
      expect(await browser.goBack(), isTrue);
      expect(browser.directory!.path, '/srv/project/a/b');
      expect(browser.error, isNotNull);

      failA = false;
      await browser.retry();
      expect(browser.directory!.path, '/srv/project/a');
      expect(browser.error, isNull);
      expect(browser.canGoBack, isTrue);

      failLanding = true;
      expect(await browser.goBack(), isTrue);
      expect(browser.directory!.path, '/srv/project/a');
      expect(browser.error, isNotNull);
      expect(browser.canGoBack, isFalse);
    },
  );
}
