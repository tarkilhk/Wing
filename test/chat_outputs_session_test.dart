import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/chat_output.dart';
import 'package:wing/core/services/chat_outputs_session.dart';
import 'package:wing/core/services/chat_reading_source.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/remote_files_client.dart';

void main() {
  test(
    'history distinguishes disabled, empty, binary and image versions',
    () async {
      final reply = <String, dynamic>{
        'enabled': false,
        'versions': [],
        'current_hash': '',
      };
      final owner = ChatOutputsSession(
        history: ChatReadingSource(
          read: (_, _) async => const ProfileHistoryPage(
            'chat',
            [
              {'id': 7, 'role': 'assistant', 'content': 'MEDIA:/srv/asset.png'},
            ],
            0,
            1,
            isComplete: true,
          ),
        ),
        download: (_) => throw StateError('no download'),
        readText: (_) => throw StateError('no read'),
        checkpoint: (method, params) async {
          expect(method, 'rollback.file_history');
          return reply;
        },
      );
      addTearDown(owner.dispose);
      await owner.load();
      final history = owner.fileHistory(owner.observation.outputs.single);
      addTearDown(history.dispose);
      await history.load();
      expect(history.enabled, isFalse);
      reply.addAll({'enabled': true, 'current_hash': 'current'});
      await history.load();
      expect(history.enabled, isTrue);
      expect(history.versions, isEmpty);
      reply['versions'] = [
        {'hash': 'older', 'reason': 'updated', 'timestamp': 10},
      ];
      await history.load();
      reply['preview'] = {'unavailable': 'Binary file'};
      await history.load(history.versions.single);
      expect(history.preview!.unavailable, 'Binary file');
      expect(history.preview!.diff, isNull);
      reply['preview'] = {'image': 'data:image/png;base64,AQID'};
      await history.load(history.versions.single);
      expect(history.preview!.image, [1, 2, 3]);
      expect(history.preview!.text, isNull);
    },
  );

  test(
    'file history consumes the exact reviewed path and digest once',
    () async {
      final calls = <Map<String, dynamic>>[];
      var base = 'first';
      var refuse = true;
      final owner = ChatOutputsSession(
        history: ChatReadingSource(
          read: (offset, _) async => const ProfileHistoryPage(
            'chat',
            [
              {
                'id': 1,
                'role': 'assistant',
                'content': 'MEDIA:/srv/report.txt',
              },
            ],
            0,
            1,
            isComplete: true,
          ),
        ),
        download: (_) => throw StateError('unexpected download'),
        readText: (_) => throw StateError('unexpected file read'),
        checkpoint: (method, params) async {
          expect(params['path'], '/srv/report.txt');
          if (method == 'rollback.file_restore') {
            calls.add(params);
            return {'ok': !refuse, 'error': 'Changed on disk'};
          }
          expect(method, 'rollback.file_history');
          return {
            'enabled': true,
            'versions': [
              {
                'hash': 'full-version-id',
                'timestamp': 12000,
                'reason': 'before edit',
              },
            ],
            'current_hash': base,
            if (params['hash'] == 'full-version-id')
              'preview': {'text': 'saved', 'diff': '-old\n+saved'},
          };
        },
      );
      addTearDown(owner.dispose);
      await owner.load();
      final history = owner.fileHistory(owner.observation.outputs.single);
      addTearDown(history.dispose);
      await history.load();
      base = 'second';
      await history.load(history.versions.single);
      expect(history.preview, isNull);
      await history.load(history.versions.single);
      final review = history.preview!;
      expect(review.text, 'saved');
      expect(await history.restore(review), 'Changed on disk');
      expect(await history.restore(review), isNotNull);
      expect(calls.single, {
        'path': '/srv/report.txt',
        'hash': 'full-version-id',
        'current_hash': 'second',
      });
      refuse = false;
      await history.load();
      await history.load(history.versions.single);
      expect(await history.restore(history.preview!), isNull);
      expect(history.preview, isNull);
      expect(history.versions, isEmpty);
    },
  );

  test(
    'a message jump uses the page and row that produced the shown item',
    () async {
      var latestId = 14;
      final shown = <(int, int, String)>[];
      final owner = ChatOutputsSession(
        history: ChatReadingSource(
          read: (offset, _) async => switch (offset) {
            0 => ProfileHistoryPage(
              'chat',
              [
                {
                  'id': latestId,
                  'role': 'assistant',
                  'content': 'MEDIA:/srv/report.pdf',
                },
              ],
              0,
              1,
            ),
            _ => const ProfileHistoryPage(
              'chat',
              [
                {
                  'id': 8,
                  'role': 'assistant',
                  'content': 'MEDIA:/srv/report.pdf\nMEDIA:/srv/notes.txt',
                },
              ],
              1,
              1,
              isComplete: true,
            ),
          },
          reveal: (page, rowId) {
            shown.add((page.offset, rowId, page.sessionId));
            return page.rows.any((row) => row['id'] == rowId);
          },
        ),
        download: (_) async => throw UnimplementedError(),
        readText: (_) async => throw UnimplementedError(),
      );
      addTearDown(owner.dispose);

      await owner.load();
      final report = owner.observation.outputs.single;
      await owner.load();
      final notes = owner.observation.outputs.last;
      expect(owner.observation.outputs.map((item) => item.sourceRowId), [
        14,
        8,
      ]);
      expect(owner.canShowSource(report), isTrue);
      expect(owner.showSource(report), isTrue);
      expect(owner.showSource(notes), isTrue);
      expect(shown, [(0, 14, 'chat'), (1, 8, 'chat')]);

      latestId = 21;
      await owner.load(refresh: true);
      final updatedReport = owner.observation.outputs.single;
      expect(owner.showSource(report), isFalse);
      expect(owner.showSource(notes), isFalse);
      expect(owner.showSource(updatedReport), isTrue);
      owner.dispose();
      expect(owner.canShowSource(updatedReport), isFalse);
      expect(owner.showSource(updatedReport), isFalse);
      expect(shown, [(0, 14, 'chat'), (1, 8, 'chat'), (0, 21, 'chat')]);
    },
  );

  for (final extension in ['png', 'svg']) {
    test('large remote $extension can download but cannot render', () async {
      final file = RemoteFileDownload(
        filename: 'image.$extension',
        bytes: Uint8List(maxFilePreviewBytes + 1),
      );
      final owner = ChatOutputsSession(
        history: ChatReadingSource(
          read: (_, _) async => throw UnimplementedError(),
        ),
        download: (_) async => file,
        readText: (_) async => throw UnimplementedError(),
      );
      addTearDown(owner.dispose);
      final output = ChatOutput(
        kind: ChatOutputKind.image,
        path: '/srv/image.$extension',
        url: null,
        label: file.filename,
      );
      await expectLater(owner.prepare(output), throwsFormatException);
      expect(await owner.download(output.path!), same(file));
    });
  }

  ChatOutputsSession imageHistory(
    String target,
    List<RemoteFileDownload> deliveries,
  ) {
    final owner = ChatOutputsSession(
      history: ChatReadingSource(
        read: (offset, _) async => ProfileHistoryPage(
          'chat',
          [
            {
              'role': 'tool',
              'name': 'generate_image',
              'content': {'artifact_image': target},
            },
          ],
          offset,
          500,
          isComplete: true,
        ),
      ),
      download: (_) async => throw StateError('must not download'),
      readText: (_) async => throw StateError('must not read text'),
      deliver: (file) async => deliveries.add(file),
    );
    addTearDown(owner.dispose);
    return owner;
  }

  for (final encoding in ['encoded', 'base64', 'percent']) {
    test(
      'oversized $encoding history image cannot preview or share and permits recovery',
      () async {
        final target = switch (encoding) {
          'encoded' => 'data:image/png;base64,${'A' * (45 * 1024 * 1024)}',
          'base64' =>
            'data:image/png;base64,${base64Encode(Uint8List(maxFilePreviewBytes + 1))}',
          _ => 'data:image/png,${'A' * maxFilePreviewBytes}%41',
        };
        final deliveries = <RemoteFileDownload>[];
        final owner = imageHistory(target, deliveries);
        await owner.load();
        final oversized = owner.observation.outputs.single;
        await expectLater(owner.prepare(oversized), throwsFormatException);
        await expectLater(() async {
          final preview = await owner.prepare(oversized);
          await owner.share(preview.file!);
        }, throwsFormatException);
        expect(deliveries, isEmpty);
        final valid = await owner.prepare(
          const ChatOutput(
            kind: ChatOutputKind.image,
            path: null,
            url: 'data:image/png;base64,AQID',
            label: 'Embedded image',
          ),
        );
        await owner.share(valid.file!);
        expect(deliveries.single.bytes, [1, 2, 3]);
        expect(owner.observation.loading, isFalse);
      },
    );
  }

  test(
    'an embedded image at the decoded limit can preview and share',
    () async {
      final deliveries = <RemoteFileDownload>[];
      final owner = imageHistory(
        'data:image/png;base64,${base64Encode(Uint8List(maxFilePreviewBytes))}',
        deliveries,
      );
      await owner.load();
      final preview = await owner.prepare(owner.observation.outputs.single);
      expect(preview.kind, OutputPreviewKind.image);
      expect(preview.file!.filename, 'image.png');
      expect(preview.file!.bytes.length, maxFilePreviewBytes);
      await owner.share(preview.file!);
      expect(deliveries.single, same(preview.file));
    },
  );

  test(
    'percent-encoded SVG keeps its exact preview and shared bytes',
    () async {
      const source =
          '<svg xmlns="http://www.w3.org/2000/svg"><text>ok</text></svg>';
      final deliveries = <RemoteFileDownload>[];
      final owner = imageHistory(
        'data:image/svg+xml,${Uri.encodeComponent(source)}',
        deliveries,
      );
      await owner.load();
      final preview = await owner.prepare(owner.observation.outputs.single);
      expect(preview.kind, OutputPreviewKind.svg);
      expect(preview.svgSource, source);
      await owner.share(preview.file!);
      expect(utf8.decode(deliveries.single.bytes), source);
    },
  );

  test(
    'retiring from a loading observation does not dispatch history',
    () async {
      var reads = 0;
      final owner = ChatOutputsSession(
        history: ChatReadingSource(
          read: (_, _) async {
            reads++;
            throw StateError('must not read');
          },
        ),
        download: (_) async => throw StateError('must not download'),
        readText: (_) async => throw StateError('must not read text'),
      );
      owner.addListener(owner.dispose);
      await owner.load();
      expect(reads, 0);
      await owner.load(refresh: true);
      expect(reads, 0);
      owner.dispose();
    },
  );

  test(
    'PDF outputs prepare directly without readText and PDF MIME resolves to pdf',
    () async {
      var textReads = 0;
      final owner = ChatOutputsSession(
        history: ChatReadingSource(
          read: (_, _) async => const ProfileHistoryPage(
            'chat',
            [
              {
                'id': 1,
                'role': 'assistant',
                'content':
                    'MEDIA:/srv/VIDGA-timber-v20.pdf\n'
                    'MEDIA:/srv/document.txt',
              },
            ],
            0,
            1,
            isComplete: true,
          ),
        ),
        download: (_) async => throw StateError('must not download'),
        readText: (path) async {
          textReads++;
          return RemoteTextPreview(
            path: path,
            text: '',
            language: '',
            mimeType: 'application/pdf',
            binary: true,
            truncated: false,
          );
        },
      );
      addTearDown(owner.dispose);
      await owner.load();
      final outputs = owner.observation.outputs;
      final pdfByExt = outputs.firstWhere(
        (o) => o.path == '/srv/VIDGA-timber-v20.pdf',
      );
      final pdfByMime = outputs.firstWhere(
        (o) => o.path == '/srv/document.txt',
      );

      final direct = await owner.prepare(pdfByExt);
      expect(direct.kind, OutputPreviewKind.pdf);
      expect(textReads, 0);

      final byMime = await owner.prepare(pdfByMime);
      expect(byMime.kind, OutputPreviewKind.pdf);
      expect(textReads, 1);
    },
  );
}
