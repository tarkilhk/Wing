import 'dart:typed_data';

import '../models/skill_reader.dart';
import 'chat_outputs_session.dart';
import 'chat_reading_source.dart';
import 'owned_remote_files.dart';
import 'profile_gateway.dart';
import 'skill_reader_session.dart';

/// One trace visit's captured files, output history and profile skill reader.
/// Main and child traces share the same preview and delivery policy owners.
final class TranscriptResourceSession {
  TranscriptResourceSession({
    required this.files,
    required this._readHistory,
    required this._createSkillReader,
    this._openItemsReading,
    this._checkpoint,
  });

  final FileCheckpointRequest? _checkpoint;
  final OwnedRemoteFiles files;
  final Future<ProfileHistoryPage> Function(int, String?) _readHistory;
  final SkillReaderSession Function(SkillReaderTarget) _createSkillReader;
  final ChatReadingSource Function(bool Function())? _openItemsReading;
  bool _closed = false;

  void _requireActive() {
    if (_closed) throw StateError('This trace resource visit is closed.');
  }

  Future<Uint8List> loadImage(String path) async =>
      (await files.downloadPreview(path)).bytes;

  ChatOutputsSession createOutputsSession() => _outputs(null);

  ChatOutputsSession createChatItemsSession() {
    _requireActive();
    return _outputs(_openItemsReading?.call(() => !_closed));
  }

  ChatOutputsSession _outputs(ChatReadingSource? reading) {
    _requireActive();
    return ChatOutputsSession(
      history:
          reading ??
          ChatReadingSource(read: _readHistory, isCurrent: () => !_closed),
      checkpoint: reading == null ? null : _checkpoint,
      download: files.download,
      readText: files.readText,
    );
  }

  SkillReaderSession skillReader(SkillReaderTarget target) {
    _requireActive();
    return _createSkillReader(target);
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    files.dispose();
  }
}
