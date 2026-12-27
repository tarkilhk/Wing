import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/attachment_draft_service.dart';
import 'package:wing/core/services/composer_attachment_picker.dart';
import 'package:wing/core/widgets/conversation_composer.dart';

final class _StubFile extends PlatformFile {
  _StubFile(this.uri, {required this.name, this.sizeBytes = 4});
  @override
  final Uri uri;
  @override
  final String name;
  final int sizeBytes;
  @override
  int? lengthSync() => sizeBytes;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubFilePicker extends FilePickerPlatform {
  _StubFilePicker(this.files);
  final List<PlatformFile> files;
  FileType? requestedType;
  bool single = false;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    requestedType = type;
    single = true;
    return files.isEmpty ? null : files.single;
  }

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    requestedType = type;
    return files;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ComposerAttachmentPicker.photoLibraryChannel,
          null,
        );
  });

  test('pickFiles always opens multi-select picker and handles single, multiple, and empty results', () async {
    final original = FilePickerPlatform.instance;
    final singlePicker = _StubFilePicker([
      _StubFile(Uri.file('/cache/item.pdf'), name: 'item.pdf'),
    ]);
    FilePickerPlatform.instance = singlePicker;
    addTearDown(() => FilePickerPlatform.instance = original);

    final singleFiles = await ComposerAttachmentPicker.pickFiles();
    expect(singleFiles.single.name, 'item.pdf');
    expect(singlePicker.single, isFalse);
    expect(singlePicker.requestedType, FileType.any);

    final multiPicker = _StubFilePicker([
      _StubFile(Uri.file('/cache/one.pdf'), name: 'one.pdf'),
      _StubFile(Uri.file('/cache/two.pdf'), name: 'two.pdf'),
    ]);
    FilePickerPlatform.instance = multiPicker;
    final multiFiles = await ComposerAttachmentPicker.pickFiles();
    expect(multiFiles.map((file) => file.name), ['one.pdf', 'two.pdf']);
    expect(multiPicker.single, isFalse);
    expect(multiPicker.requestedType, FileType.any);

    FilePickerPlatform.instance = _StubFilePicker([]);
    expect(await ComposerAttachmentPicker.pickFiles(), isEmpty);
  });

  test('pickPhotoLibrary defaults to multi-select maxItems and honors explicit limits', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ComposerAttachmentPicker.photoLibraryChannel,
          (call) async {
            calls.add(call);
            return [];
          },
        );
    expect(await ComposerAttachmentPicker.pickPhotoLibrary(), isEmpty);
    expect(calls.last.arguments['maxItems'], maxRemoteAttachmentDrafts);
    expect(
      await ComposerAttachmentPicker.pickPhotoLibrary(maxItems: 1),
      isEmpty,
    );
    expect(calls.last.arguments['maxItems'], 1);
  });

  test('Android Photo library invokes native channel for photos and videos', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    MethodCall? captured;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ComposerAttachmentPicker.photoLibraryChannel,
          (call) async {
            captured = call;
            return [
              {
                'path': '/cache/photo_library/1-sunset.jpg',
                'name': 'sunset.jpg',
                'mediaType': 'image/jpeg',
                'byteLength': 2048,
              },
              {
                'path': '/cache/photo_library/2-clip.mp4',
                'name': 'clip.mp4',
                'mediaType': 'video/mp4',
                'byteLength': 409600,
              },
            ];
          },
        );

    final picked = await ComposerAttachmentPicker.pickPhotoLibrary(maxItems: 8);

    expect(captured?.method, 'pick');
    expect(captured?.arguments, {
      'maxItems': 8,
      'maxTotalBytes': maxRemoteAttachmentDraftBytes,
    });
    expect(picked, [
      (
        path: '/cache/photo_library/1-sunset.jpg',
        name: 'sunset.jpg',
        mediaType: 'image/jpeg',
        byteLength: 2048,
      ),
      (
        path: '/cache/photo_library/2-clip.mp4',
        name: 'clip.mp4',
        mediaType: 'video/mp4',
        byteLength: 409600,
      ),
    ]);
  });

  test('Android Photo library empty list does not fall back to FilePicker', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final original = FilePickerPlatform.instance;
    final stub = _StubFilePicker(const []);
    FilePickerPlatform.instance = stub;
    addTearDown(() => FilePickerPlatform.instance = original);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ComposerAttachmentPicker.photoLibraryChannel,
          (_) async => const <Object?>[],
        );

    expect(await ComposerAttachmentPicker.pickPhotoLibrary(), isEmpty);
    expect(stub.requestedType, isNull);
  });

  test('Android Photo library cancellation returns empty list', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ComposerAttachmentPicker.photoLibraryChannel,
          (_) async => throw PlatformException(
            code: 'photo_library_cancelled',
            message: 'Cancelled',
          ),
        );

    expect(await ComposerAttachmentPicker.pickPhotoLibrary(), isEmpty);
  });

  test('Android Photo library errors surface as AttachmentDraftException', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ComposerAttachmentPicker.photoLibraryChannel,
          (_) async => throw PlatformException(
            code: 'too_large',
            message: 'Attachments are limited to 128 MiB total per draft.',
          ),
        );

    await expectLater(
      ComposerAttachmentPicker.pickPhotoLibrary(),
      throwsA(
        isA<AttachmentDraftException>().having(
          (error) => error.message,
          'message',
          'Attachments are limited to 128 MiB total per draft.',
        ),
      ),
    );
  });

  test('Photo library falls back to FileType.media when native channel is absent', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final sandbox = Directory.systemTemp.createTempSync('wing-media-picker-');
    final photo = File('${sandbox.path}/photo.png')..writeAsBytesSync([1, 2]);
    final video = File('${sandbox.path}/clip.mov')..writeAsBytesSync([3, 4, 5]);
    final original = FilePickerPlatform.instance;
    final stub = _StubFilePicker([
      _StubFile(photo.uri, name: 'photo.png', sizeBytes: 2),
      _StubFile(video.uri, name: 'clip.mov', sizeBytes: 3),
    ]);
    FilePickerPlatform.instance = stub;
    addTearDown(() {
      FilePickerPlatform.instance = original;
      sandbox.deleteSync(recursive: true);
    });

    final picked = await ComposerAttachmentPicker.pickPhotoLibrary();

    expect(stub.requestedType, FileType.media);
    expect(picked, [
      (
        path: photo.path,
        name: 'photo.png',
        mediaType: 'image/png',
        byteLength: 2,
      ),
      (
        path: video.path,
        name: 'clip.mov',
        mediaType: 'video/quicktime',
        byteLength: 3,
      ),
    ]);
  });

  test('pickFiles uses FileType.any and rejects missing file paths', () async {
    final original = FilePickerPlatform.instance;
    final stub = _StubFilePicker([
      _StubFile(Uri.parse('content://missing/path'), name: 'notes.pdf'),
    ]);
    FilePickerPlatform.instance = stub;
    addTearDown(() => FilePickerPlatform.instance = original);

    await expectLater(
      ComposerAttachmentPicker.pickFiles(),
      throwsA(isA<AttachmentDraftException>()),
    );
    expect(stub.requestedType, FileType.any);
  });

  test('ComposerAttachmentRequest.pick opens multi-select for photos and files', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    MethodCall? photoCall;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ComposerAttachmentPicker.photoLibraryChannel,
          (call) async {
            photoCall = call;
            return [
              {
                'path': '/cache/photo_library/1-a.jpg',
                'name': 'a.jpg',
                'mediaType': 'image/jpeg',
                'byteLength': 1024,
              },
              {
                'path': '/cache/photo_library/2-b.jpg',
                'name': 'b.jpg',
                'mediaType': 'image/jpeg',
                'byteLength': 2048,
              },
            ];
          },
        );
    final original = FilePickerPlatform.instance;
    final stub = _StubFilePicker([
      _StubFile(Uri.file('/cache/inv1.pdf'), name: 'inv1.pdf'),
      _StubFile(Uri.file('/cache/inv2.pdf'), name: 'inv2.pdf'),
    ]);
    FilePickerPlatform.instance = stub;
    addTearDown(() => FilePickerPlatform.instance = original);

    final photos = await (
      source: ComposerAttachmentSource.photoLibrary,
      recent: const <PickedComposerAttachment>[],
    ).pick(maxItems: 8);
    expect(photoCall?.method, 'pick');
    expect(photoCall?.arguments['maxItems'], 8);
    expect(photos.map((item) => item.name), ['a.jpg', 'b.jpg']);

    final files = await (
      source: ComposerAttachmentSource.files,
      recent: const <PickedComposerAttachment>[],
    ).pick(maxItems: 8);
    expect(stub.single, isFalse);
    expect(stub.requestedType, FileType.any);
    expect(files.map((item) => item.name), ['inv1.pdf', 'inv2.pdf']);
  });
}
