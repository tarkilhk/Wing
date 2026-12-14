import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/media_reference.dart';
import 'package:wing/core/services/media_preview_service.dart';
import 'package:wing/core/services/remote_files_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(MediaPreviewService.channelName);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('opens exact downloaded bytes with title and resolved MIME', () async {
    MethodCall? received;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          received = call;
          return true;
        });
    const service = MediaPreviewService();

    expect(service.supportsType('recording.M4A'), isTrue);
    expect(service.supportsType('report.pdf'), isFalse);
    expect(
      await service.open(
        RemoteFileDownload(filename: 'recording.M4A', bytes: [0, 1, 255]),
        title: 'Meeting recording',
        appearance: const {
          'dark': 1,
          'surface': 0xFF101917,
          'accent': 0xFFA6E3CB,
        },
      ),
      isTrue,
    );
    expect(received?.method, 'open');
    final arguments = received?.arguments as Map<Object?, Object?>;
    expect(arguments['title'], 'Meeting recording');
    expect(arguments['mimeType'], 'audio/mp4');
    expect(arguments['bytes'] as Uint8List, orderedEquals([0, 1, 255]));
    expect(arguments['appearance'], {
      'dark': 1,
      'surface': 0xFF101917,
      'accent': 0xFFA6E3CB,
    });
  });

  test(
    'uses supported supplied MIME and rejects empty or oversized media',
    () async {
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            calls++;
            return true;
          });
      const service = MediaPreviewService();

      expect(
        service.supportsType(
          'unknown.bin',
          mimeType: 'video/webm; charset=utf-8',
        ),
        isTrue,
      );
      await expectLater(
        service.open(
          RemoteFileDownload(filename: 'empty.mp3', bytes: []),
          title: 'Empty',
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        service.open(
          RemoteFileDownload(
            filename: 'large.mp3',
            bytes: Uint8List(MediaPreviewService.maxBytes + 1),
          ),
          title: 'Large',
        ),
        throwsA(isA<StateError>()),
      );
      expect(calls, 0);
    },
  );

  test('generic external files cannot enter the internal media player', () async {
    var called = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          called = true;
          return true;
        });
    const service = MediaPreviewService();
    for (final mime in [
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/octet-stream',
      'audio/x-unknown-wing-format',
    ]) {
      expect(service.supportsType('report.docx', mimeType: mime), isFalse);
      expect(
        await service.open(
          RemoteFileDownload(filename: 'report.docx', bytes: [1]),
          title: 'Report',
          mimeType: mime,
        ),
        isFalse,
      );
    }
    expect(called, isFalse);
  });

  test(
    'redacts native errors and treats a missing bridge as unavailable',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => throw PlatformException(
              code: 'private-native-detail',
              message: '/private/cache/recording.mp3',
            ),
          );
      const service = MediaPreviewService();
      final file = RemoteFileDownload(filename: 'recording.mp3', bytes: [1]);

      await expectLater(
        service.open(file, title: 'Recording'),
        throwsA(
          isA<StateError>()
              .having(
                (error) => error.message,
                'message',
                contains('could not'),
              )
              .having(
                (error) => error.message,
                'private detail',
                isNot(contains('private')),
              ),
        ),
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      expect(await service.open(file, title: 'Recording'), isFalse);
    },
  );

  test('video classification and duration formatting share one policy', () {
    const service = MediaPreviewService();
    for (final name in [
      'clip.mp4',
      'clip.M4V',
      'screen.mov',
      'demo.webm',
      'movie.mkv',
      'old.avi',
      'cam.3gp',
      '/srv/video.mpeg?token=1',
    ]) {
      expect(isSupportedVideoMedia(name), isTrue, reason: name);
      expect(service.supportsVideo(name), isTrue, reason: name);
    }
    expect(isSupportedVideoMedia('song.mp3'), isFalse);
    expect(isSupportedVideoMedia('photo.jpg'), isFalse);
    expect(isSupportedVideoMedia('report.pdf'), isFalse);
    expect(
      isSupportedVideoMedia('blob.bin', mimeType: 'video/mp4; codecs=avc1'),
      isTrue,
    );
    expect(formatVideoDuration(null), isNull);
    expect(formatVideoDuration(0), isNull);
    expect(formatVideoDuration(14500), '0:14');
    expect(formatVideoDuration(65000), '1:05');
    expect(formatVideoDuration(3725000), '1:02:05');
  });

  test(
    'extractThumbnailFromFile, extractThumbnailFromBytes and openFile enforce bounds',
    () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'openFile') return true;
            return {
              'bytes': Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
              'durationMs': 18400,
              'width': 320,
              'height': 512,
            };
          });
      const service = MediaPreviewService();

      final fromFile = await service.extractThumbnailFromFile(
        '/app/files/attachment_drafts/clip.bin',
        maxWidth: 400,
        maxHeight: 400,
      );
      expect(fromFile, isNotNull);
      expect(fromFile!.bytes, orderedEquals([0xFF, 0xD8, 0xFF, 0xD9]));
      expect(fromFile.durationMs, 18400);
      expect(fromFile.formattedDuration, '0:18');
      expect(fromFile.width, 320);
      expect(fromFile.height, 512);
      expect(calls.last.method, 'thumbnailFromFile');

      final fromBytes = await service.extractThumbnailFromBytes(
        Uint8List.fromList([1, 2, 3, 4]),
        filename: 'Screen_Recording.mp4',
      );
      expect(fromBytes, isNotNull);
      expect(calls.last.method, 'thumbnailFromBytes');
      expect((calls.last.arguments as Map)['mimeType'], 'video/mp4');

      // Audio and oversized buffers never cross the native bridge.
      expect(
        await service.extractThumbnailFromBytes(
          Uint8List.fromList([1, 2, 3]),
          filename: 'voice.mp3',
        ),
        isNull,
      );
      expect(
        await service.extractThumbnailFromBytes(
          Uint8List(MediaPreviewService.maxBytes + 1),
          filename: 'huge.mp4',
        ),
        isNull,
      );
      expect(calls, hasLength(2));

      expect(
        await service.openFile(
          '/app/files/attachment_drafts/clip.bin',
          title: 'clip.mp4',
          filename: 'clip.mp4',
          mimeType: 'video/mp4',
          appearance: const {'dark': 1},
        ),
        isTrue,
      );
      expect(calls.last.method, 'openFile');
      expect((calls.last.arguments as Map)['path'], '/app/files/attachment_drafts/clip.bin');
    },
  );

  test(
    'VideoThumbnailCache isolates scopes, coalesces concurrent reads and persists to disk',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('wing-video-thumb-');
      addTearDown(() => tempDir.delete(recursive: true));
      final extractions = <Uint8List>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final bytes = (call.arguments as Map)['bytes'] as Uint8List;
            extractions.add(bytes);
            return {
              'bytes': Uint8List.fromList([0xAA, bytes.first]),
              'durationMs': bytes.first * 1000,
              'width': 240,
              'height': 135,
            };
          });
      final cache = VideoThumbnailCache(
        cacheDirectory: () async => tempDir,
      );

      // Coalesce two concurrent loads for the same (scope, target).
      var fetchesA = 0;
      final gate = Completer<Uint8List>();
      final first = cache.loadRemote(
        scope: 'chat:connA:default:s1',
        target: '/workspace/demo.mp4',
        filename: 'demo.mp4',
        loadBytes: (_) {
          fetchesA++;
          return gate.future;
        },
      );
      final second = cache.loadRemote(
        scope: 'chat:connA:default:s1',
        target: '/workspace/demo.mp4',
        filename: 'demo.mp4',
        loadBytes: (_) {
          fetchesA++;
          return gate.future;
        },
      );
      gate.complete(Uint8List.fromList([11, 22, 33]));
      final results = await Future.wait([first, second]);
      expect(fetchesA, 1);
      expect(extractions, hasLength(1));
      expect(results[0]!.bytes, orderedEquals([0xAA, 11]));
      expect(results[1]!.bytes, orderedEquals([0xAA, 11]));
      expect(results[0]!.formattedDuration, '0:11');

      // Contrasting scope with the exact same target path gets its own thumbnail.
      var fetchesB = 0;
      final otherScope = await cache.loadRemote(
        scope: 'chat:connB:default:s2',
        target: '/workspace/demo.mp4',
        filename: 'demo.mp4',
        loadBytes: (_) async {
          fetchesB++;
          return Uint8List.fromList([29, 30]);
        },
      );
      expect(fetchesB, 1);
      expect(otherScope!.bytes, orderedEquals([0xAA, 29]));
      expect(otherScope.formattedDuration, '0:29');

      // Clearing memory cache still hits disk for scope A without downloading again.
      cache.clear();
      var refetchAfterRestart = 0;
      final fromDisk = await cache.loadRemote(
        scope: 'chat:connA:default:s1',
        target: '/workspace/demo.mp4',
        filename: 'demo.mp4',
        loadBytes: (_) async {
          refetchAfterRestart++;
          return Uint8List.fromList([99]);
        },
      );
      expect(refetchAfterRestart, 0);
      expect(fromDisk, isNotNull);
      expect(fromDisk!.bytes, orderedEquals([0xAA, 11]));
      expect(fromDisk.formattedDuration, '0:11');

      // Oversized FormatException resolves cleanly to null without throwing.
      final oversized = await cache.loadRemote(
        scope: 'chat:connA:default:s1',
        target: '/workspace/huge.mp4',
        filename: 'huge.mp4',
        loadBytes: (_) async =>
            throw const FormatException('Attachment too large to preview'),
      );
      expect(oversized, isNull);
    },
  );
}
