import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'attachment_draft_service.dart';

typedef PickedComposerAttachment = ({
  String path,
  String name,
  String mediaType,
  int byteLength,
});

typedef RecentMedia = ({int id, Duration? duration});
typedef MediaShelf = ({List<RecentMedia> items, bool full, bool camera});

/// Shared platform owner for composer Photo library (photos + videos) and
/// general file picking across normal chats, Bot Chats and group discussions.
class ComposerAttachmentPicker {
  static const photoLibraryChannel = MethodChannel(
    'com.tarkilhk.wing/photo_library',
  );

  static Future<MediaShelf> recent({bool request = false}) async {
    final page = await photoLibraryChannel.invokeMapMethod<String, Object?>(
      request ? 'requestRecent' : 'recent',
    );
    return (
      full: page?['full'] == true,
      camera: page?['camera'] == true,
      items: [
        for (final item in (page?['items'] as List? ?? const []).cast<Map>())
          (
            id: item['id'] as int,
            duration: item['video'] == true
                ? Duration(milliseconds: item['duration'] as int)
                : null,
          ),
      ],
    );
  }

  static Future<Uint8List?> thumbnail(int id) =>
      photoLibraryChannel.invokeMethod<Uint8List>('thumbnail', {'id': id});

  static Future<List<PickedComposerAttachment>> pickRecent(
    List<int> ids,
  ) async {
    final raw = await photoLibraryChannel.invokeListMethod<Object?>('pick', {
      'recentIds': ids,
      'maxItems': ids.length,
      'maxTotalBytes': maxRemoteAttachmentDraftBytes,
    });
    if (raw == null || raw.length != ids.length) {
      throw const AttachmentDraftException(
        'Select the photos or videos again.',
      );
    }
    return _parseNativeItems(raw);
  }

  /// Opens the platform photo library showing both photos and videos.
  ///
  /// On Android, invokes Wing's native Photo Picker channel (`ACTION_PICK_IMAGES`
  /// on Android 11+ with Photo Picker, or `ACTION_GET_CONTENT` filtered strictly
  /// to `image/*` and `video/*` on older devices). Falls back to
  /// `FilePicker in media mode` on non-Android platforms or
  /// when the native Android channel is unavailable (e.g. host widget tests).
  static Future<List<PickedComposerAttachment>> pickPhotoLibrary({
    int maxItems = maxRemoteAttachmentDrafts,
  }) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final raw = await photoLibraryChannel.invokeListMethod<Object?>(
          'pick',
          {
            'maxItems': maxItems,
            'maxTotalBytes': maxRemoteAttachmentDraftBytes,
          },
        );
        if (raw != null) {
          return raw.isEmpty ? const [] : _parseNativeItems(raw);
        }
      } on MissingPluginException {
        // Host tests and non-Android embeds fall back to FilePicker.
      } on PlatformException catch (error) {
        if (error.code == 'photo_library_cancelled') return const [];
        final message = error.message?.trim() ?? '';
        throw AttachmentDraftException(
          message.isEmpty
              ? 'Selected media could not be opened. Choose it again.'
              : message,
        );
      }
    }
    return _pickWithFilePicker(FileType.media, multiple: maxItems > 1);
  }

  /// Opens the general system file picker for arbitrary documents and files,
  /// allowing single or multiple selection.
  static Future<List<PickedComposerAttachment>> pickFiles() =>
      _pickWithFilePicker(FileType.any, multiple: true);

  static Future<List<PickedComposerAttachment>> _pickWithFilePicker(
    FileType type, {
    required bool multiple,
  }) async {
    final files = multiple
        ? await FilePicker.pickFiles(type: type)
        : <PlatformFile>[?await FilePicker.pickFile(type: type)];
    if (files.isEmpty) return const [];
    if (files.any((file) => file.path == null)) {
      throw const AttachmentDraftException(
        'A selected file could not be opened. Select the files again.',
      );
    }
    return [
      for (final file in files)
        (
          path: file.path!,
          name: file.name,
          mediaType: inferAttachmentMediaType(file.name),
          byteLength: _safeLengthSync(file),
        ),
    ];
  }

  static int _safeLengthSync(PlatformFile file) {
    try {
      return file.lengthSync() ?? 0;
    } on NoSuchMethodError {
      return 0;
    }
  }

  static List<PickedComposerAttachment> _parseNativeItems(List<Object?> raw) {
    final items = <PickedComposerAttachment>[];
    for (final entry in raw) {
      if (entry is! Map) {
        throw const AttachmentDraftException(
          'Selected media could not be opened. Choose it again.',
        );
      }
      final path = entry['path'] is String
          ? (entry['path'] as String).trim()
          : '';
      final name = entry['name'] is String
          ? (entry['name'] as String).trim()
          : '';
      final rawMediaType = entry['mediaType'] is String
          ? (entry['mediaType'] as String).trim().toLowerCase()
          : '';
      final byteLength = entry['byteLength'] is num
          ? (entry['byteLength'] as num).toInt()
          : 0;
      if (path.isEmpty || name.isEmpty || byteLength <= 0) {
        throw const AttachmentDraftException(
          'Selected media could not be opened. Choose it again.',
        );
      }
      final mediaType =
          rawMediaType.isNotEmpty && rawMediaType != 'application/octet-stream'
          ? rawMediaType
          : inferAttachmentMediaType(name);
      items.add((
        path: path,
        name: name,
        mediaType: mediaType,
        byteLength: byteLength,
      ));
    }
    return items;
  }
}
