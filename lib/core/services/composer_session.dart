import 'package:uuid/uuid.dart';
import '../models/canonical_session.dart';
import '../models/composer_citation.dart';
import '../models/composer_reference.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../models/attachment_draft.dart';
import '../models/composer_action.dart';
import '../models/composer_work.dart';
import '../models/deleted_draft_cleanup.dart';
import '../models/profile_session_key.dart';
import '../models/queued_prompt_draft.dart';
import '../models/reading_snapshot_message.dart' show MessageReplyQuote;
import '../models/remote_agent.dart' show RemoteFollowUpContext;
import '../models/user_message_content.dart';
import 'android_share_intent_service.dart';
import 'attachment_draft_service.dart';
import 'attachment_image_worker.dart';
import 'composer_draft_store.dart';
import 'media_preview_service.dart';

class _QueueEntry {
  _QueueEntry(
    this.value, {
    this.authoredAfterFailure = false,
    this.releasesServerHold,
    this.remoteFollowUp,
  }) : id = ComposerQueueId();
  final ComposerQueueId id;
  // Captured ordering for this live Send; restored work still needs recovery.
  final bool authoredAfterFailure;
  // Only the freshly authored Send can lift a Hermes hold. Restoration
  // retains the work but does not restore that live dispatch intent.
  final int? releasesServerHold;
  RemoteFollowUpContext? remoteFollowUp;
  QueuedPromptDraft value;
  CanonicalAdmission? admission;
}

class _SubmissionWork {
  _SubmissionWork({
    required this.value,
    required this.queue,
    required this.consume,
    this.consumeAttachments = false,
    this.durableOutbox = true,
    this.remoteFollowUp,
  });
  QueuedPromptDraft value;
  final _QueueEntry? queue;
  final bool consume;
  final bool consumeAttachments;
  final bool durableOutbox;
  final RemoteFollowUpContext? remoteFollowUp;
}

/// An issued capture can edit only its owning composer's exact text revision.
final class ComposerVoiceDraft {
  const ComposerVoiceDraft._(this._owner, this._textRevision, this.text);
  final ComposerSession _owner;
  final int _textRevision;
  final String text;
  ProfileSessionKey get key => _owner.key;
}

/// Atomic snapshot of steering input captured under one composer revision.
final class ComposerSteerCapture {
  ComposerSteerCapture({
    required this.revision,
    required this.text,
    Iterable<ComposerReference> references = const [],
    Iterable<ComposerCitation> citations = const [],
    Iterable<ComposerAttachmentObservation> attachments = const [],
    this.remoteFollowUp,
  }) : references = List.unmodifiable(references),
       citations = List.unmodifiable(citations),
       attachments = List.unmodifiable(attachments);

  final int revision;
  final String text;
  final List<ComposerReference> references;
  final List<ComposerCitation> citations;
  final List<ComposerAttachmentObservation> attachments;
  final RemoteFollowUpContext? remoteFollowUp;

  bool get hasAttachments => attachments.isNotEmpty;
}

enum ComposerChange { text, work, status, retention }

/// Owns one captured conversation's unsent work. Runtime and transcript facts
/// remain in the workspace; no mutable work record crosses this interface.
class ComposerSession {
  ComposerSession({
    required this.key,
    required this._store,
    required this._attachments,
    required this._ensureAvailable,
    required this._acknowledgedDeletion,
    required this._runtime,
    required this._isImmediateCommand,
    required this._onChanged,
  });

  final ProfileSessionKey key;
  final ComposerDraftStore _store;
  final AttachmentDraftService _attachments;
  final void Function() _ensureAvailable;
  final bool Function() _acknowledgedDeletion;
  final ComposerRuntimeObservation Function() _runtime;
  final bool Function(String) _isImmediateCommand;
  final void Function(ComposerChange) _onChanged;
  String _text = '', _editText = '';
  List<ComposerReference> _references = const [], _editReferences = const [];
  List<ComposerCitation> _citations = const [], _editCitations = const [];
  RemoteFollowUpContext? _remoteFollowUp;
  bool _uncertain = false, _paused = false, _saving = false;
  bool _serverQueueHeld = false;
  int _serverHoldRevision = 0;
  ComposerQueueControl? _queueControl;
  bool _draining = false, _steering = false, _restored = false;
  bool _closed = false, _transferring = false, _draftChanged = false;
  int _revision = 0,
      _textRevision = 0,
      _preparing = 0,
      _preparationGeneration = 0;
  String? _error;
  ComposerAttachmentPreparation? _attachmentPreparation;
  int _preparationBaseCount = 0;
  Future<void>? _writes;
  final _files = <AttachmentDraft>[];
  final _queue = <_QueueEntry>[];
  final _serverQueue = <_QueueEntry>[];
  final _jobs = <AttachmentImageJob>{};
  Completer<Uint8List>? _clipboardReadCancelled;
  _QueueEntry? _editing;
  final _submissions = <ComposerSubmission, _SubmissionWork>{};
  ComposerTransfer? _transfer;
  final _answerPauses = <ComposerPauseCapture, bool>{};

  ComposerAttachmentObservation _file(AttachmentDraft value) =>
      ComposerAttachmentObservation(
        id: value.id,
        name: value.name,
        mediaType: value.mediaType,
        kind: value.kind,
        status: value.status,
        error: value.error,
        refText: value.refText,
      );
  ComposerQueueObservation _item(_QueueEntry value) => ComposerQueueObservation(
    id: value.id,
    text: value.value.text,
    references: value.value.references,
    citations: value.value.citations,
    attachments: value.value.attachments.map(_file),
    submissionUncertain: value.value.submissionUncertain,
    serverOwned: value.admission != null,
    unknownOutcome: value.admission?.unknown ?? false,
    pendingSteering: value.admission?.steering ?? false,
  );

  ComposerObservation get observation => ComposerObservation(
    revision: _revision,
    textRevision: _textRevision,
    text: _text,
    references: _editing == null ? _references : _editReferences,
    citations: _editing == null ? _citations : _editCitations,
    submissionUncertain: _uncertain,
    // Persistence holds tentative files; publish their thumbnails only on success.
    attachments:
        (_attachmentPreparation == null
                ? _files
                : _files.take(_preparationBaseCount))
            .map(_file),
    queue: [
      ..._serverQueue,
      ..._queue.where(
        (entry) => !_serverQueue.any(
          (accepted) =>
              entry.value.submissionId != null &&
              accepted.admission!.inputId == entry.value.submissionId,
        ),
      ),
    ].map(_item),
    editing: _editing?.id,
    editText: _editText,
    paused: _paused,
    serverQueueHeld: _serverQueueHeld,
    queueControl: _queueControl,
    saving: _saving,
    draining: _draining,
    preparing: _preparing != 0,
    attachmentPreparation: _attachmentPreparation,
    sending: _submissions.isNotEmpty,
    steering: _steering,
    restored: _restored,
    error: _error,
  );
  Future<void>? get admittedWrites => _writes;
  bool canDispatchQueuedPrompt(ComposerQueueId id) {
    final head = _queue.firstOrNull;
    return head != null &&
        identical(head.id, id) &&
        !_paused &&
        _queueControl == null &&
        (!_serverQueueHeld || head.releasesServerHold == _serverHoldRevision);
  }

  CanonicalAdmission? serverAdmission(ComposerQueueId id) => _serverQueue
      .where((entry) => identical(entry.id, id))
      .firstOrNull
      ?.admission;

  /// Returns the immutable reply quote bound to queued entry [id], if any.
  MessageReplyQuote? queuedReplyTo(ComposerQueueId id) =>
      _findEntry(id)?.value.replyTo;

  /// Returns the citations bound to queued entry [id], if any.
  List<ComposerCitation> queuedCitations(ComposerQueueId id) =>
      _findEntry(id)?.value.citations ?? const [];

  /// Returns the immutable reply quote bound to active submission [ticket], if any.
  MessageReplyQuote? submissionReplyTo(ComposerSubmission ticket) =>
      _submissions[ticket]?.value.replyTo;

  /// Stages a new text citation inline at [offset] in the active composer
  /// (or queued edit) and returns the resulting cursor offset, or `null` if
  /// not added.
  Future<int?> addCitation(String rawText, {int? offset}) {
    _ensure();
    final citation = ComposerCitation.create(rawText);
    if (citation == null) return Future.value(null);
    if (_editing != null) {
      if (_saving ||
          _editCitations.length >= ComposerCitation.maxCitationsPerDraft) {
        return Future.value(null);
      }
      final inserted = insertInlineCitation(
        text: _editText,
        citations: _editCitations,
        citation: citation,
        offset: offset,
      );
      _editText = inserted.text;
      _editCitations = inserted.citations;
      _editReferences = retainComposerReferences(_editText, _editReferences);
      _changed(ComposerChange.work);
      return Future.value(inserted.cursorOffset);
    }
    if (_citations.length >= ComposerCitation.maxCitationsPerDraft) {
      return Future.value(null);
    }
    final inserted = insertInlineCitation(
      text: _text,
      citations: _citations,
      citation: citation,
      offset: offset,
    );
    _textRevision++;
    _text = inserted.text;
    _citations = inserted.citations;
    _references = retainComposerReferences(_text, _references);
    _uncertain = false;
    _revision++;
    _changed(ComposerChange.work);
    if (_saving) {
      _draftChanged = true;
      return Future.value(inserted.cursorOffset);
    }
    return _persist().then((_) => inserted.cursorOffset);
  }

  /// Removes a staged inline citation by [id] and returns the resulting cursor
  /// offset, or `null` if [id] was not present.
  Future<int?> removeCitation(String id) {
    _ensure();
    if (_editing != null) {
      if (_saving) return Future.value(null);
      if (!_editCitations.any((c) => c.id == id)) return Future.value(null);
      final removed = removeInlineCitation(
        text: _editText,
        citations: _editCitations,
        id: id,
      );
      _editText = removed.text;
      _editCitations = removed.citations;
      _editReferences = retainComposerReferences(_editText, _editReferences);
      _changed(ComposerChange.work);
      return Future.value(removed.cursorOffset);
    }
    if (!_citations.any((c) => c.id == id)) return Future.value(null);
    final removed = removeInlineCitation(
      text: _text,
      citations: _citations,
      id: id,
    );
    _textRevision++;
    _text = removed.text;
    _citations = removed.citations;
    _references = retainComposerReferences(_text, _references);
    _uncertain = false;
    _revision++;
    _changed(ComposerChange.work);
    if (_saving) {
      _draftChanged = true;
      return Future.value(removed.cursorOffset);
    }
    return _persist().then((_) => removed.cursorOffset);
  }

  /// Updates the optional note attached to staged citation [id].
  Future<void> updateCitationNote(String id, String? note) {
    _ensure();
    if (_editing != null) {
      if (_saving) return Future.value();
      final index = _editCitations.indexWhere((c) => c.id == id);
      if (index < 0) return Future.value();
      final updated = _editCitations[index].withNote(note);
      if (updated == _editCitations[index]) return Future.value();
      final next = List<ComposerCitation>.of(_editCitations)..[index] = updated;
      _editCitations = List.unmodifiable(next);
      _changed(ComposerChange.work);
      return Future.value();
    }
    final index = _citations.indexWhere((c) => c.id == id);
    if (index < 0) return Future.value();
    final updated = _citations[index].withNote(note);
    if (updated == _citations[index]) return Future.value();
    final next = List<ComposerCitation>.of(_citations)..[index] = updated;
    _citations = List.unmodifiable(next);
    _uncertain = false;
    _revision++;
    _changed(ComposerChange.work);
    if (_saving) {
      _draftChanged = true;
      return Future.value();
    }
    return _persist();
  }

  /// Active Wing-owned remote-agent follow-up context staged for this draft.
  RemoteFollowUpContext? get remoteFollowUp => _remoteFollowUp;

  /// Returns the remote follow-up context bound to queued entry [id], if any.
  RemoteFollowUpContext? queuedRemoteFollowUp(ComposerQueueId id) =>
      _findEntry(id)?.remoteFollowUp;

  /// Returns the remote follow-up context bound to active submission [ticket], if any.
  RemoteFollowUpContext? submissionRemoteFollowUp(ComposerSubmission ticket) =>
      _submissions[ticket]?.remoteFollowUp;

  Future<void> setRemoteFollowUp(RemoteFollowUpContext? followUp) {
    _ensure();
    if (_remoteFollowUp == followUp) return Future.value();
    _remoteFollowUp = followUp;
    _revision++;
    _changed(ComposerChange.work);
    if (_saving) {
      _draftChanged = true;
      return Future.value();
    }
    return _persist();
  }

  Future<void> clearRemoteFollowUp() => setRemoteFollowUp(null);

  /// A server snapshot replaces only accepted work. Local unsent preparations
  /// remain separate; matching input identity retires uncertain local copies.
  void observePending(
    Iterable<CanonicalAdmission> pending, {
    required bool held,
    bool notify = true,
  }) {
    if (_serverQueueHeld != held) _serverHoldRevision++;
    _serverQueueHeld = held;
    final previous = {
      for (final item in _serverQueue) item.admission!.id: item,
    };
    final rows = pending.toList();
    _serverQueue.clear();
    for (final row in rows.where(
      (row) =>
          row.queued || row.unknown || row.status == 'started' && row.steering,
    )) {
      final item =
          previous[row.id] ?? _QueueEntry(QueuedPromptDraft(text: row.text));
      item.admission = row;
      final prepared = PreparedComposerMessage.parse(row.text);
      item.value = QueuedPromptDraft(
        text: prepared?.message ?? row.text,
        references: prepared?.references ?? const [],
        submissionId: row.inputId,
        replyTo: previous[row.id]?.value.replyTo,
      );
      _serverQueue.add(item);
    }
    if (_editing?.admission != null && !_serverQueue.contains(_editing)) {
      _editing = null;
      _editText = '';
      _error =
          'That queued message has already moved on. The server has the latest state.';
    }
    if (notify) _changed(ComposerChange.status);
  }

  bool get hasRecoverableSubmissions => _queue.any(
    (entry) =>
        entry.value.submissionUncertain &&
        entry.value.submissionId != null &&
        entry.value.submissionPayload != null,
  );

  Future<void> reconcileSubmissions(
    Future<CanonicalAdmission> Function(Map<String, dynamic>) replay,
  ) async {
    _ensure();
    for (final entry in List<_QueueEntry>.of(_queue)) {
      final input = entry.value;
      final payload = input.submissionPayload;
      if (!input.submissionUncertain ||
          input.submissionId == null ||
          payload == null) {
        continue;
      }
      if (payload['submission_id'] != input.submissionId ||
          payload['session_id'] != _runtime().runtimeId) {
        continue;
      }
      final receipt = await replay(Map<String, dynamic>.from(payload));
      _ensure();
      if (!_queue.contains(entry) || !identical(entry.value, input)) continue;
      if (receipt.sessionId != _runtime().runtimeId) {
        throw const FormatException(
          'Submission recovered in another conversation',
        );
      }
      _queue.remove(entry);
      await _persist();
      await _attachments.removeAll(input.attachments);
      _changed();
    }
  }

  Future<T> serverQueueAction<T>(Future<T> Function() action) async {
    _ensure();
    if (_saving || _steering) {
      throw StateError('Wait for the queue action to finish.');
    }
    _saving = true;
    _error = null;
    _changed();
    try {
      return await action();
    } catch (error) {
      _error = error.toString();
      rethrow;
    } finally {
      _saving = false;
      _changed();
    }
  }

  bool get _hasWork =>
      _text.isNotEmpty ||
      _citations.isNotEmpty ||
      _files.isNotEmpty ||
      _queue.isNotEmpty ||
      _submissions.isNotEmpty ||
      _remoteFollowUp != null;
  bool get _occupied =>
      _saving ||
      _draining ||
      _steering ||
      _preparing != 0 ||
      _submissions.isNotEmpty ||
      _transferring;

  void _ensure() {
    if (_closed || _transferring) {
      throw StateError('This composer is no longer available.');
    }
    _ensureAvailable();
  }

  void _changed([ComposerChange kind = ComposerChange.work]) {
    if (kind == ComposerChange.text || kind == ComposerChange.work) _revision++;
    if (!_closed) _onChanged(kind);
  }

  ComposerVoiceDraft captureVoiceDraft() {
    _ensure();
    return ComposerVoiceDraft._(this, _textRevision, _text);
  }

  Future<void> applyVoiceDraft(ComposerVoiceDraft capture, String text) {
    _ensure();
    if (!identical(capture._owner, this) ||
        capture._textRevision != _textRevision) {
      throw StateError(
        'The draft changed while recording. Please dictate again.',
      );
    }
    return editText(text);
  }

  Future<void> editText(String value, {ComposerReference? reference}) {
    _ensure();
    final reconciled = reconcileInlineCitations(
      oldText: _text,
      newText: value,
      citations: _citations,
    );
    _textRevision++;
    _text = reconciled.text;
    _citations = reconciled.citations;
    _references = retainComposerReferences(_text, [..._references, ?reference]);
    _uncertain = false;
    _revision++;
    _changed(ComposerChange.text);
    if (_saving) {
      _draftChanged = true;
      return Future.value();
    }
    return _persist();
  }

  Future<void> _persist() {
    if (_acknowledgedDeletion()) return Future.value();
    final outgoing = _submissions.values
        .where((v) => v.queue == null && v.durableOutbox)
        .firstOrNull;
    final text = _text;
    final references = _references;
    final citations = _citations;
    final remoteFollowUp = _remoteFollowUp;
    final files = [
      for (final file in _files)
        if (outgoing?.value.attachments.contains(file) != true) file,
    ];
    final queue = [
      if (outgoing != null) outgoing.value,
      for (final item in _queue) item.value,
    ];
    final uncertain = _uncertain;
    final paused =
        _paused || _editing != null || queue.any((v) => v.submissionUncertain);
    Future<void> save() {
      if (_acknowledgedDeletion()) return Future.value();
      if (remoteFollowUp != null || citations.isNotEmpty) {
        return _store.writeSnapshot(
          profileName: key.workspace.profileName,
          sessionId: key.sessionId,
          snapshot: ComposerDraftSnapshot(
            text: text,
            references: references,
            citations: citations,
            attachments: files,
            queuedPrompts: queue,
            submissionUncertain: uncertain,
            queuePaused: paused,
            remoteFollowUp: remoteFollowUp,
          ),
        );
      }
      return _store.write(
        profileName: key.workspace.profileName,
        sessionId: key.sessionId,
        text: text,
        references: references,
        attachments: files,
        queuedPrompts: queue,
        submissionUncertain: uncertain,
        queuePaused: paused,
      );
    }

    final pending = _writes;
    final writing = pending == null ? save() : pending.then((_) => save());
    final settled = writing.catchError((Object _) {});
    _writes = settled;
    unawaited(
      settled.then((_) {
        if (identical(_writes, settled)) _writes = null;
        _changed(ComposerChange.retention);
      }),
    );
    return writing;
  }

  Future<void> saveWork() => _persist();

  Future<void> discard() async {
    _ensure();
    await _writes;
    _ensure();
    await _store.write(
      profileName: key.workspace.profileName,
      sessionId: key.sessionId,
      text: '',
      attachments: const [],
    );
    _textRevision++;
    _text = '';
    _references = const [];
    _citations = const [];
    _remoteFollowUp = null;
    _uncertain = false;
    _files.clear();
    _queue.clear();
    _paused = false;
    _restored = true;
    _revision++;
    _changed();
  }

  Future<void> recoverFrom(ProfileSessionKey source) async {
    _ensure();
    if (source.workspace != key.workspace ||
        source == key ||
        _hasWork ||
        _occupied) {
      throw StateError('Choose a fresh empty chat for this saved draft.');
    }
    final reservation = beginTransfer();
    try {
      await _writes;
      _ensureTransfer(reservation);
      final value = await _moveRecord(
        source.sessionId,
        key.sessionId,
        forNewSession: true,
      );
      if (value == null) {
        throw StateError('The saved draft is no longer available.');
      }
      // An admitted move settles durably even if its owner retires. Do not
      // publish into a retired destination; the existing record stays recoverable.
      _ensureTransfer(reservation);
      _install(value, preserveText: false);
    } finally {
      cancelTransfer(reservation);
    }
  }

  Future<ComposerPauseCapture> pauseForAnswerEdit() async {
    _ensure();
    final capture = ComposerPauseCapture(), original = _paused;
    _answerPauses[capture] = original;
    try {
      if (_queue.isNotEmpty) {
        _paused = true;
        await _persist();
      }
      return capture;
    } catch (_) {
      _answerPauses.remove(capture);
      if (!_acknowledgedDeletion() && _paused != original) {
        _paused = original;
        try {
          await _persist();
        } catch (_) {
          _error = 'Unsent messages could not be saved.';
        }
      }
      _changed();
      rethrow;
    }
  }

  Future<void> finishAnswerEditPause(
    ComposerPauseCapture capture, {
    required bool definitelyUnsent,
  }) async {
    final original = _answerPauses.remove(capture);
    if (original == null || !definitelyUnsent || _acknowledgedDeletion()) {
      return;
    }
    if (_paused != original) {
      _paused = original;
      await _persist();
      _changed();
    }
  }

  static ComposerSavedWork savedObservation(ComposerDraftSnapshot value) {
    ComposerAttachmentObservation file(AttachmentDraft draft) =>
        ComposerAttachmentObservation(
          id: draft.id,
          name: draft.name,
          mediaType: draft.mediaType,
          kind: draft.kind,
          status: draft.status,
          error: draft.error,
          refText: draft.refText,
        );
    return ComposerSavedWork(
      text: value.text,
      references: value.references,
      citations: value.citations,
      attachments: value.attachments.map(file),
      queuedPrompts: value.queuedPrompts.map(
        (item) => ComposerQueueObservation(
          id: ComposerQueueId(),
          text: item.text,
          references: item.references,
          citations: item.citations,
          attachments: item.attachments.map(file),
          submissionUncertain: item.submissionUncertain,
        ),
      ),
      queuePaused: value.queuePaused,
    );
  }

  List<DeletedDraftFile> deletionFiles() =>
      List.unmodifiable(_allFiles.map(DeletedDraftFile.capture));

  String? get _queueUnavailableReason {
    if (_saving) return 'Wait for the queued message to finish saving.';
    if (_draining) return 'Wait for the queued message to finish sending.';
    if (_steering) return 'Wait for the steering request to finish.';
    if (_runtime().switching) {
      return 'Wait for the conversation to finish switching.';
    }
    return null;
  }

  bool get _queueAvailable => _queueUnavailableReason == null;

  _QueueEntry? _findEntry(ComposerQueueId id) => [
    ..._serverQueue,
    ..._queue,
  ].where((entry) => identical(entry.id, id)).firstOrNull;

  String? _queueEntryUnavailableReason(_QueueEntry? item) {
    if (item == null) return 'This message is no longer in the queue.';
    if (_queueUnavailableReason case final reason?) return reason;
    if (item.value.submissionUncertain) {
      return 'Delivery of this message is unconfirmed. Review its status before changing it.';
    }
    final admission = item.admission;
    if (admission?.unknown == true) {
      return 'Hermes cannot determine whether this message ran. It cannot be changed.';
    }
    if (admission != null && !admission.queued) {
      return 'Hermes has already started this message. It cannot be changed in the queue.';
    }
    if (_editing != null && !identical(_editing, item)) {
      return 'Save or cancel your current queued-message edit first.';
    }
    return null;
  }

  ComposerQueueActions queueActions(ComposerQueueId id) {
    final item = _findEntry(id);
    final admission = item?.admission;
    final supportsEdit =
        item != null &&
        (admission == null || admission.controls.contains('replace'));
    final supportsSteer =
        item != null &&
        item.value.attachments.isEmpty &&
        (admission == null || admission.controls.contains('steer'));
    final unavailable = _queueEntryUnavailableReason(item);
    final text =
        (identical(_editing, item) ? _editText : item?.value.text ?? '').trim();
    final citations = identical(_editing, item)
        ? _editCitations
        : item?.value.citations ?? const <ComposerCitation>[];
    final runtime = _runtime();
    final steerReason =
        unavailable ??
        (!supportsSteer
            ? 'Hermes does not support steering this queued message.'
            : !runtime.connected
            ? 'Reconnect to Hermes before steering this message.'
            : !runtime.canSteer
            ? 'There is no active turn to steer. This message will wait in the queue.'
            : admission != null && text != item.value.text.trim()
            ? 'Save your changes before steering this queued message.'
            : text.isEmpty && citations.isEmpty
            ? 'Enter text before steering this message.'
            : citations.isEmpty && _isImmediateCommand(text)
            ? 'Slash commands cannot be used to steer a turn.'
            : null);
    return ComposerQueueActions(
      supportsEdit: supportsEdit,
      supportsSteer: supportsSteer,
      supportsSendNext:
          admission != null &&
          admission.queued &&
          admission.controls.contains('send_next'),
      sendNextUnavailableReason:
          unavailable ??
          (!runtime.connected
              ? 'Reconnect before running this message.'
              : _editing != null
              ? 'Finish editing the queued message first.'
              : null),
      editUnavailableReason:
          unavailable ??
          (supportsEdit
              ? null
              : 'Hermes does not allow editing this queued message.'),
      steerUnavailableReason: steerReason,
      supportsDelete:
          item != null &&
          (admission == null || admission.queued || admission.unknown),
      deleteUnavailableReason:
          _queueUnavailableReason ??
          (item?.value.submissionUncertain == true
              ? 'Delivery of this message is unconfirmed. Check conversation history before removing it.'
              : null),
    );
  }

  ComposerActions actions() {
    final runtime = _runtime(), text = _text.trim();
    final blocked =
        runtime.switching ||
        runtime.changingAnswer ||
        runtime.commandRunning ||
        runtime.changingIntelligence ||
        _saving ||
        _editing != null;
    final hasDraft =
            text.isNotEmpty || _files.isNotEmpty || _citations.isNotEmpty,
        slash = _citations.isEmpty && _isImmediateCommand(text);
    final item = _editing?.value, editedText = _editText.trim();
    final validEdit =
        item != null &&
        !(_editCitations.isEmpty && _isImmediateCommand(editedText)) &&
        (editedText.isNotEmpty ||
            _editCitations.isNotEmpty ||
            item.attachments.isNotEmpty);
    final reasons = runtime.attachmentBlocked
        ? <ComposerAction, ComposerUnavailableReason?>{
            for (final action in ComposerAction.values)
              action: ComposerUnavailableReason.reconnect,
          }
        : !runtime.connected
        ? <ComposerAction, ComposerUnavailableReason?>{
            for (final action in ComposerAction.values)
              action: ComposerUnavailableReason.reconnect,
            ComposerAction.send: blocked
                ? ComposerUnavailableReason.saving
                : _preparing != 0
                ? ComposerUnavailableReason.preparingAttachment
                : !hasDraft
                ? ComposerUnavailableReason.empty
                : slash
                ? ComposerUnavailableReason.disconnectedCommand
                : null,
          }
        : <ComposerAction, ComposerUnavailableReason?>{
            ComposerAction.send: _preparing != 0
                ? ComposerUnavailableReason.preparingAttachment
                : !blocked && hasDraft && (!slash || _submissions.isEmpty)
                ? null
                : ComposerUnavailableReason.currentTurn,
            ComposerAction.steer:
                blocked ||
                    _steering ||
                    _preparing != 0 ||
                    (_files.isNotEmpty && _submissions.isNotEmpty)
                ? ComposerUnavailableReason.steering
                : !runtime.canSteer
                ? ComposerUnavailableReason.needsRunningTurn
                : !hasDraft || slash
                ? ComposerUnavailableReason.textRequired
                : null,
            ComposerAction.stop:
                !blocked && runtime.working && _queueControl == null
                ? null
                : ComposerUnavailableReason.needsRunningTurn,
            ComposerAction.queue: _preparing != 0
                ? ComposerUnavailableReason.preparingAttachment
                : _submissions.isNotEmpty
                ? ComposerUnavailableReason.sending
                : !blocked &&
                      runtime.working &&
                      hasDraft &&
                      !slash &&
                      !_draining
                ? null
                : ComposerUnavailableReason.queueDuringTurn,
          };
    return ComposerActions(
      reasons,
      prefersStopAction:
          runtime.connected &&
          runtime.working &&
          _text.isEmpty &&
          _citations.isEmpty &&
          _files.isEmpty,
      prefersRunningAction:
          runtime.working &&
          _submissions.isEmpty &&
          runtime.connected &&
          !slash,
      canResumeQueue: !_draining && !_saving && _queueControl == null,
      editingBusy: _saving || _steering || runtime.switching,
      canEditText:
          !runtime.commandRunning &&
          !(_editing != null && (_saving || _steering)),
      canEditQueue: _queueAvailable,
      canSaveQueueEdit:
          validEdit && !_saving && !_steering && !runtime.switching,
    );
  }

  ComposerTransfer beginTransfer() {
    _ensure();
    if (_occupied) {
      throw StateError('The draft changed while its chat was reconnecting.');
    }
    _transferring = true;
    return _transfer = ComposerTransfer();
  }

  bool ownsTransfer(ComposerTransfer transfer) =>
      !_closed && identical(_transfer, transfer);
  void cancelTransfer(ComposerTransfer transfer) {
    if (identical(_transfer, transfer)) {
      _transfer = null;
      _transferring = false;
    }
  }

  void _ensureTransfer(ComposerTransfer transfer) {
    if (!ownsTransfer(transfer) || _acknowledgedDeletion()) {
      throw StateError('The draft changed while its chat was reconnecting.');
    }
    _ensureAvailable();
  }

  Future<void> moveInto(
    ComposerTransfer transfer,
    ComposerSession destination, {
    bool forNewSession = false,
  }) async {
    _ensureTransfer(transfer);
    if (identical(destination, this) ||
        destination.key.workspace != key.workspace ||
        destination._hasWork ||
        destination._occupied) {
      throw StateError('The draft destination is no longer available.');
    }
    final target = destination.beginTransfer();
    try {
      await Future.wait<void>([
        ?_writes,
        if (destination._writes != null) destination._writes!,
      ]);
      _ensureTransfer(transfer);
      destination._ensureTransfer(target);
      if (destination._hasWork) {
        throw StateError('The draft destination changed.');
      }
      final value = await _moveRecord(
        key.sessionId,
        destination.key.sessionId,
        destination: destination,
        forNewSession: forNewSession,
      );
      if (forNewSession && value == null) {
        throw StateError('The saved draft is no longer available.');
      }
      // The admitted store move has already settled. Retire the old writer
      // even if its target was closed meanwhile, preventing record recreation.
      _closed = true;
      cancelPreparation();
      destination._ensureTransfer(target);
      if (forNewSession) {
        destination._install(value!, preserveText: false);
      } else {
        destination._text = _text;
        destination._references = _references;
        destination._citations = _citations;
        destination._textRevision = _textRevision;
        destination._uncertain = _uncertain;
        destination._remoteFollowUp = _remoteFollowUp;
        destination._files.addAll(_files);
        destination._queue.addAll(_queue);
        destination._paused = _paused;
        destination._restored = _restored;
        destination._revision = _revision;
      }
      _citations = const [];
      _remoteFollowUp = null;
      _files.clear();
      _queue.clear();
    } finally {
      destination.cancelTransfer(target);
    }
  }

  Future<ComposerDraftSnapshot?> _moveRecord(
    String source,
    String target, {
    ComposerSession? destination,
    required bool forNewSession,
  }) async {
    final moving = _store.move(
      profileName: key.workspace.profileName,
      fromSessionId: source,
      toSessionId: target,
      forNewSession: forNewSession,
    );
    final settled = moving.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _writes = settled;
    if (destination != null) destination._writes = settled;
    try {
      return await moving;
    } finally {
      if (identical(_writes, settled)) _writes = null;
      if (destination != null && identical(destination._writes, settled)) {
        destination._writes = null;
      }
    }
  }

  Future<void> _persistMutation() async {
    do {
      _draftChanged = false;
      await _persist();
    } while (_draftChanged);
  }

  Future<void> restore() async {
    if (_restored) return;
    await _restoreSavedWork(preserveExisting: true);
  }

  /// Explicitly observes the existing per-conversation record. The admitted
  /// tail settles first; a concurrent new edit is never overwritten by its read.
  Future<void> restoreSavedWork() => _restoreSavedWork(preserveExisting: false);

  Future<void> _restoreSavedWork({required bool preserveExisting}) async {
    _ensure();
    if (_occupied) {
      throw StateError(
        'Wait for the current composer operation before restoring saved work.',
      );
    }
    await _writes;
    _ensure();
    if (_occupied) {
      throw StateError('The composer changed before restoring saved work.');
    }
    final revision = _revision;
    final value = await _store.read(
      profileName: key.workspace.profileName,
      sessionId: key.sessionId,
    );
    _ensure();
    if (_occupied) {
      throw StateError('The composer changed while restoring saved work.');
    }
    _restored = true;
    if (value == null) {
      if (revision == _revision && !(preserveExisting && _hasWork)) {
        _textRevision++;
        _text = '';
        _references = const [];
        _citations = const [];
        _remoteFollowUp = null;
        _uncertain = false;
        _files.clear();
        _queue.clear();
        _editing = null;
        _editText = '';
        _editCitations = const [];
        _paused = false;
        _revision++;
      }
      _changed();
      return;
    }
    final preserveText =
        revision != _revision ||
        (preserveExisting &&
            (_text.isNotEmpty ||
                _citations.isNotEmpty ||
                _files.isNotEmpty ||
                _uncertain ||
                _remoteFollowUp != null));
    final preserveQueue = preserveExisting && _queue.isNotEmpty;
    if (!preserveQueue) {
      _queue.clear();
      _editing = null;
      _editText = '';
      _editCitations = const [];
    }
    if (!preserveText) _files.clear();
    _install(value, preserveText: preserveText, preserveQueue: preserveQueue);
  }

  void _install(
    ComposerDraftSnapshot value, {
    required bool preserveText,
    bool preserveQueue = false,
  }) {
    if (!preserveQueue) {
      _queue.addAll(value.queuedPrompts.map(_QueueEntry.new));
      _paused =
          value.queuePaused ||
          value.queuedPrompts.any((v) => v.submissionUncertain);
    }
    if (!preserveText) {
      final synced = ensureInlineCitationPlaceholders(
        text: value.text,
        citations: value.citations,
      );
      _textRevision++;
      _text = synced.text;
      _references = value.references;
      _citations = synced.citations;
      _remoteFollowUp = value.remoteFollowUp;
      _uncertain = value.submissionUncertain;
      _files.addAll(value.attachments);
    }
    if (value.attachments.any(
      (v) => v.status == AttachmentDraftStatus.failed,
    )) {
      _error =
          'A staged attachment is no longer available. Your draft text was kept.';
    } else if (value.submissionUncertain) {
      _error =
          'Delivery is uncertain. Check the server history before sending this draft again.';
    } else if (value.queuedPrompts.any((v) => v.submissionUncertain)) {
      _error =
          'Delivery of a queued message is uncertain. Check history, then edit or remove it before resuming.';
    }
    _revision++;
    _changed();
  }

  AttachmentPreviewSource preview(String id) {
    final file = _allFiles.where((v) => v.id == id).firstOrNull;
    if (file == null) {
      throw StateError('This attachment is no longer available.');
    }
    return _attachments.previewSource(file);
  }

  AttachmentVideoPreviewSource? videoPreview(String id) {
    final file = _allFiles.where((v) => v.id == id).firstOrNull;
    if (file == null || !file.isVideo) return null;
    return _attachments.videoPreviewSource(file);
  }

  Iterable<AttachmentDraft> get _allFiles sync* {
    yield* _files;
    for (final item in _queue) {
      yield* item.value.attachments;
    }
    for (final item in _submissions.values) {
      yield* item.value.attachments;
    }
  }

  bool get canAddAttachment {
    final runtime = _runtime();
    return !_closed &&
        !_transferring &&
        _editing == null &&
        !_saving &&
        _preparing == 0 &&
        !_submissions.values.any((work) => work.consume) &&
        !runtime.changingAnswer &&
        !runtime.commandRunning &&
        !runtime.switching;
  }

  bool canRemoveAttachment(String id) =>
      _editing == null && canAddAttachment && _files.any((v) => v.id == id);

  void cancelPreparation() {
    _preparationGeneration++;
    final clipboard = _clipboardReadCancelled;
    if (clipboard != null && !clipboard.isCompleted) {
      clipboard.completeError(
        StateError('The attachment preparation no longer owns this chat.'),
      );
    }
    for (final job in _jobs.toList()) {
      job.cancel();
    }
    _jobs.clear();
  }

  Future<void> _prepare(
    Future<AttachmentDraft> Function(
      void Function(),
      void Function(AttachmentImageJob),
    )
    prepare,
  ) async {
    _ensure();
    if (!canAddAttachment) throw StateError('Wait for the current turn');
    final generation = ++_preparationGeneration;
    final runtime = _runtime().runtimeId;
    final jobs = <AttachmentImageJob>{};
    void ensure() {
      _ensure();
      if (generation != _preparationGeneration ||
          runtime != _runtime().runtimeId) {
        throw StateError(
          'The attachment preparation no longer owns this chat.',
        );
      }
    }

    void register(AttachmentImageJob job) {
      try {
        ensure();
      } catch (_) {
        job.cancel();
        rethrow;
      }
      jobs.add(job);
      _jobs.add(job);
    }

    _attachmentPreparation = const ComposerAttachmentPreparation(
      imageCount: 1,
      fileCount: 0,
    );
    _preparationBaseCount = _files.length;
    _preparing++;
    _changed();
    AttachmentDraft? value;
    try {
      value = await prepare(ensure, register);
      ensure();
      if (_saving || _submissions.values.any((work) => work.consume)) {
        throw StateError(
          'The composer changed while preparing the attachment.',
        );
      }
      _files.add(value);
      _revision++;
      try {
        await _persist();
      } catch (_) {
        _files.remove(value);
        rethrow;
      }
      _changed();
    } catch (_) {
      if (value != null && !_allFiles.contains(value)) {
        try {
          await _attachments.removeCachedFile(value);
        } catch (_) {}
      }
      rethrow;
    } finally {
      _jobs.removeAll(jobs);
      if (generation == _preparationGeneration) _preparationGeneration++;
      _attachmentPreparation = null;
      _preparing--;
      _changed();
    }
  }

  Future<void> addFiles(List<({String path, String name})> files) =>
      _stageFiles('', [
        for (final file in files)
          (
            path: file.path,
            name: file.name,
            mediaType: inferAttachmentMediaType(file.name),
            isImage: isSupportedAttachmentImageName(file.name),
          ),
      ], requireUnchangedDraft: false);

  Future<void> pasteImage(Future<Uint8List> Function() readImage) =>
      _prepare((ensure, register) async {
        final cancelled = Completer<Uint8List>();
        _clipboardReadCancelled = cancelled;
        final Uint8List bytes;
        try {
          bytes = await Future.any([
            Future.sync(readImage).timeout(
              const Duration(seconds: 20),
              onTimeout: () => throw StateError(
                'Clipboard reading took too long. Copy the image again.',
              ),
            ),
            cancelled.future,
          ]);
        } finally {
          if (identical(_clipboardReadCancelled, cancelled)) {
            _clipboardReadCancelled = null;
          }
        }
        ensure();
        return _attachments.prepareImageBytes(
          bytes: bytes,
          displayName: 'Pasted image',
          existingDrafts: _files,
          onImageJob: register,
        );
      });

  Future<void> removeAttachment(String id) async {
    _ensure();
    if (!canRemoveAttachment(id)) return;
    final file = _files.firstWhere((v) => v.id == id);
    _saving = true;
    _changed();
    try {
      final index = _files.indexOf(file);
      _files.removeAt(index);
      _revision++;
      try {
        await _persist();
      } catch (_) {
        _files.insert(index, file);
        rethrow;
      }
      await _attachments.removeCachedFile(file);
    } finally {
      _saving = false;
      _changed();
    }
  }

  String _append(String current, String incoming) {
    if (incoming.isEmpty) return current;
    if (current.trim().isEmpty) return incoming;
    if (current.endsWith('\n\n')) return '$current$incoming';
    if (current.endsWith('\n')) return '$current\n$incoming';
    return '$current\n\n$incoming';
  }

  Future<void> stageShared(AndroidSharePayload payload) =>
      _stageFiles(payload.text?.trim() ?? '', [
        for (final file in payload.files)
          (
            path: file.path,
            name: file.name,
            mediaType: file.mediaType,
            isImage: file.isImage,
          ),
      ], requireUnchangedDraft: true);

  Future<void> _stageFiles(
    String incoming,
    List<({String path, String name, String mediaType, bool isImage})>
    selected, {
    required bool requireUnchangedDraft,
  }) async {
    _ensure();
    if (!canAddAttachment) throw StateError('Wait for the current turn');
    if (incoming.isEmpty && selected.isEmpty) return;
    final text = _text, revision = _revision;
    final files = List<AttachmentDraft>.of(_files);
    final queue = List<_QueueEntry>.of(_queue);
    final paused = _paused, uncertain = _uncertain;
    final staged = <AttachmentDraft>[];
    final generation = ++_preparationGeneration;
    final runtime = _runtime().runtimeId;
    final jobs = <AttachmentImageJob>{};
    void ensure() {
      _ensure();
      if (generation != _preparationGeneration ||
          runtime != _runtime().runtimeId) {
        throw StateError(
          'The attachment preparation no longer owns this chat.',
        );
      }
    }

    void register(AttachmentImageJob job) {
      try {
        ensure();
      } catch (_) {
        job.cancel();
        rethrow;
      }
      jobs.add(job);
      _jobs.add(job);
    }

    final imageCount = selected.where((file) => file.isImage).length;
    _attachmentPreparation = selected.isEmpty
        ? null
        : ComposerAttachmentPreparation(
            imageCount: imageCount,
            fileCount: selected.length - imageCount,
          );
    _preparationBaseCount = _files.length;
    _preparing++;
    _changed(ComposerChange.status);
    try {
      for (final file in selected) {
        ensure();
        final existing = [...files, ...staged];
        final value = file.isImage
            ? await _attachments.prepareImage(
                sourcePath: file.path,
                displayName: file.name,
                existingDrafts: existing,
                onImageJob: register,
              )
            : await _attachments.prepareGenericFile(
                sourcePath: file.path,
                displayName: file.name,
                mediaType: file.mediaType,
                existingDrafts: existing,
              );
        staged.add(value);
        ensure();
      }
      _attachments.validateRemoteDrafts([...files, ...staged]);
      if (_saving ||
          _submissions.values.any((work) => work.consume) ||
          !_same(_files, files) ||
          (requireUnchangedDraft &&
              (_draining ||
                  (incoming.isNotEmpty && revision != _revision) ||
                  paused != _paused ||
                  uncertain != _uncertain ||
                  !_same(_queue, queue)))) {
        throw StateError(
          'The draft changed while attachments were being prepared. Try again.',
        );
      }
      if (incoming.isNotEmpty) {
        _textRevision++;
        _text = _append(text, incoming);
      }
      _files.addAll(staged);
      _revision++;
      final saving = _persist();
      final stagedRevision = _revision;
      try {
        await saving;
      } catch (_) {
        if (_revision == stagedRevision) {
          _revision++;
          if (incoming.isNotEmpty) {
            _textRevision++;
            _text = text;
          }
          _files
            ..clear()
            ..addAll(files);
        }
        rethrow;
      }
      _changed();
    } catch (_) {
      for (final value in staged) {
        if (_allFiles.contains(value)) continue;
        try {
          await _attachments.removeCachedFile(value);
        } catch (_) {}
      }
      rethrow;
    } finally {
      _jobs.removeAll(jobs);
      if (generation == _preparationGeneration) _preparationGeneration++;
      _attachmentPreparation = null;
      _preparing--;
      _changed();
    }
  }

  bool _same<T>(List<T> a, List<T> b) =>
      a.length == b.length && a.indexed.every((v) => identical(v.$2, b[v.$1]));

  Future<void> enqueue(
    String rawText, {
    bool fromSend = false,
    int? draftRevision,
    MessageReplyQuote? replyTo,
  }) => _enqueue(
    rawText,
    fromSend: fromSend,
    consumeMatchingDraft: draftRevision == null || draftRevision == _revision,
    replyTo: replyTo,
  );

  /// Independent surfaces cannot consume the chat draft, even for identical text.
  Future<void> enqueueExternal(
    String text, {
    String? voiceContext,
    String? submissionId,
    MessageReplyQuote? replyTo,
  }) => _enqueue(
    text,
    fromSend: false,
    consumeMatchingDraft: false,
    voiceContext: voiceContext,
    submissionId: submissionId,
    replyTo: replyTo,
  );

  Future<void> _enqueue(
    String rawText, {
    required bool fromSend,
    required bool consumeMatchingDraft,
    String? voiceContext,
    String? submissionId,
    MessageReplyQuote? replyTo,
  }) async {
    _ensure();
    if (_preparing != 0) {
      throw StateError('Wait for the attachment to finish preparing.');
    }
    if (!fromSend && _submissions.isNotEmpty) {
      throw StateError(
        'Wait for the current message to finish sending before queueing a follow-up.',
      );
    }
    if (_saving || (!fromSend && _draining)) {
      throw StateError('Another queued message is still being saved.');
    }
    final text = rawText.trim();
    final original = _text, uncertain = _uncertain;
    final originalReferences = _references;
    final originalCitations = _citations;
    final originalRemoteFollowUp = _remoteFollowUp;
    final moved = consumeMatchingDraft && _text.trim() == text;
    final itemCitations = moved ? originalCitations : const <ComposerCitation>[];
    if (itemCitations.isEmpty && _isImmediateCommand(text)) {
      throw StateError('Queue a message or attachment, not a slash command.');
    }
    final itemRemoteFollowUp = moved ? originalRemoteFollowUp : null;
    final outgoing = _submissions.values
        .where((v) => v.queue == null)
        .firstOrNull;
    final files = moved
        ? _files
              .where((v) => outgoing?.value.attachments.contains(v) != true)
              .toList()
        : <AttachmentDraft>[];
    if (text.isEmpty && itemCitations.isEmpty && files.isEmpty) {
      throw StateError('Queue a message or attachment, not a slash command.');
    }
    final freshSend =
        fromSend &&
        _queue.isEmpty &&
        (_serverQueue.isEmpty || _serverQueueHeld) &&
        !uncertain;
    final item = _QueueEntry(
      QueuedPromptDraft(
        text: fromSend ? rawText : text,
        voiceContext: voiceContext,
        submissionId: submissionId,
        references: retainComposerReferences(
          rawText,
          consumeMatchingDraft ? originalReferences : const [],
        ),
        citations: itemCitations,
        attachments: files,
        submissionUncertain: moved && uncertain,
        replyTo: replyTo,
      ),
      authoredAfterFailure: freshSend && _runtime().failedOrCancelled,
      releasesServerHold: freshSend && _serverQueueHeld
          ? _serverHoldRevision
          : null,
      remoteFollowUp: itemRemoteFollowUp,
    );
    _saving = true;
    if (freshSend) {
      // An empty outbox has no earlier work for its pause to protect.
      _paused = false;
    }
    _queue.add(item);
    if (moved) {
      _textRevision++;
      _text = '';
      _references = const [];
      _citations = const [];
      _remoteFollowUp = null;
      _uncertain = false;
      _revision++;
    }
    _files.removeWhere(files.contains);
    _changed();
    try {
      await _persistMutation();
    } catch (_) {
      if (item.value.submissionUncertain && _text.isNotEmpty) {
        _paused = true;
      } else {
        _queue.remove(item);
        if (moved) {
          _textRevision++;
          _text = _text.isEmpty ? original : _append(original, _text);
          _references = retainComposerReferences(_text, [
            ...originalReferences,
            ..._references,
          ]);
          if (originalCitations.isNotEmpty) {
            _citations = List.unmodifiable([
              ...originalCitations,
              ..._citations,
            ]);
          }
          _remoteFollowUp ??= originalRemoteFollowUp;
          _uncertain = uncertain;
        }
        for (final file in files.reversed) {
          if (!_files.contains(file)) _files.insert(0, file);
        }
      }
      _saving = false;
      _changed();
      try {
        await _persist();
      } catch (_) {
        _paused = true;
        _error = 'Queue paused. Unsent messages could not be saved.';
        _changed();
        rethrow;
      }
      rethrow;
    } finally {
      _saving = false;
      _changed();
    }
  }

  _QueueEntry _entry(ComposerQueueId id) =>
      _findEntry(id) ??
      (throw StateError('This message is no longer in the queue.'));

  Future<void> beginEdit(ComposerQueueId id) async {
    _ensure();
    if (queueActions(id).editUnavailableReason case final reason?) {
      throw StateError(reason);
    }
    final item = _entry(id);
    if (identical(_editing, item)) return;
    final synced = ensureInlineCitationPlaceholders(
      text: item.value.text,
      citations: item.value.citations,
    );
    _editing = item;
    _editText = synced.text;
    _editReferences = item.value.references;
    _editCitations = synced.citations;
    _changed();
    await _persist();
  }

  void editQueuedText(String text, {ComposerReference? reference}) {
    _ensure();
    if (_editing == null || _saving) return;
    final reconciled = reconcileInlineCitations(
      oldText: _editText,
      newText: text,
      citations: _editCitations,
    );
    _editText = reconciled.text;
    _editCitations = reconciled.citations;
    _editReferences = retainComposerReferences(_editText, [
      ..._editReferences,
      ?reference,
    ]);
    _changed(ComposerChange.text);
  }

  Future<void> cancelEdit() async {
    _ensure();
    if (_saving || _steering) return;
    _editing = null;
    _editText = '';
    _editCitations = const [];
    _changed();
    await _persist();
  }

  Future<void> saveEdit() async {
    _ensure();
    final item = _editing;
    if (item == null) return;
    await editQueued(item.id, _editText);
    await cancelEdit();
  }

  Future<void> editQueued(
    ComposerQueueId id,
    String rawText, {
    MessageReplyQuote? replyTo,
  }) async {
    _ensure();
    if (_draining || _saving) {
      throw StateError('This queued message has changed. Reopen the queue.');
    }
    final item = _entry(id), text = rawText.trim(), original = _entry(id).value;
    final editedCitations = identical(_editing, item)
        ? _editCitations
        : original.citations;
    if ((editedCitations.isEmpty && _isImmediateCommand(text)) ||
        (text.isEmpty &&
            editedCitations.isEmpty &&
            original.attachments.isEmpty)) {
      throw StateError(
        'Enter a message or keep an attachment. Slash commands cannot be queued.',
      );
    }
    _saving = true;
    item.value = QueuedPromptDraft(
      text: text,
      voiceContext: original.voiceContext,
      // A preassigned identity can follow edits until any payload was prepared
      // for dispatch. Reusing a dispatched ID with new text is not safe.
      submissionId:
          !original.submissionUncertain && original.submissionPayload == null
          ? original.submissionId
          : null,
      references: retainComposerReferences(
        text,
        identical(_editing, item) ? _editReferences : original.references,
      ),
      citations: editedCitations,
      attachments: original.attachments,
      submissionUncertain:
          original.submissionUncertain &&
          text == original.text.trim() &&
          editedCitations == original.citations,
      replyTo: replyTo ?? original.replyTo,
    );
    _changed();
    try {
      await _persistMutation();
    } catch (_) {
      item.value = original;
      _paused = true;
      _changed();
      try {
        await _persistMutation();
      } catch (_) {
        _error = 'Queue paused. Unsent messages could not be saved.';
      }
      rethrow;
    } finally {
      _saving = false;
      _changed();
    }
  }

  Future<void> removeQueued(ComposerQueueId id) async {
    _ensure();
    if (_draining || _saving) return;
    final item = _queue.where((value) => identical(value.id, id)).firstOrNull;
    if (item == null) return;
    final index = _queue.indexOf(item);
    _saving = true;
    try {
      _queue.remove(item);
      _changed();
      try {
        await _persistMutation();
      } catch (_) {
        _queue.insert(index > _queue.length ? _queue.length : index, item);
        _paused = true;
        _saving = false;
        _changed();
        try {
          await _persist();
        } catch (_) {
          _error = 'Queue paused. Unsent messages could not be saved.';
        }
        rethrow;
      }
      if (identical(_editing, item)) {
        _editing = null;
        _editText = '';
        await _persist();
      }
      await _attachments.removeAll(item.value.attachments);
    } finally {
      _saving = false;
      _changed();
    }
  }

  void recordRuntimeFailure() {
    if (_queue.isNotEmpty && _runtime().failedOrCancelled) _paused = true;
  }

  Future<void> pause() async {
    _paused = true;
    await _persist();
    _changed(ComposerChange.status);
  }

  Future<void> stop(
    Future<void> Function() interrupt, {
    required bool Function() active,
    required bool Function(Object) outcomeUnknown,
  }) async {
    _ensure();
    if (_queueControl != null) return;
    _queueControl = ComposerQueueControl.stop;
    _changed(ComposerChange.status);
    var shouldPause = false;
    try {
      await interrupt();
      shouldPause = true;
    } catch (error) {
      shouldPause = outcomeUnknown(error);
      rethrow;
    } finally {
      try {
        if (shouldPause && active() && _queue.isNotEmpty && !_paused) {
          await pause();
        }
      } finally {
        _queueControl = null;
        _changed(ComposerChange.status);
      }
    }
  }

  Future<void> resume(
    Future<bool> Function() verifyHistory, {
    required Future<void> Function() releaseServerQueue,
  }) async {
    _ensure();
    if (_draining || _saving || _transferring || _queueControl != null) return;
    final releaseServer = _serverQueueHeld;
    final resumeLocal = !releaseServer || _paused || _queue.isNotEmpty;
    final uncertain = _queue.any((value) => value.value.submissionUncertain);
    if (!releaseServer && uncertain) {
      throw StateError(
        'Delivery of a queued message is uncertain. Check history, then edit or remove it before resuming.',
      );
    }
    _queueControl = ComposerQueueControl.resume;
    _draining = true;
    _changed(ComposerChange.status);
    try {
      if (releaseServer) await releaseServerQueue();
      if (!resumeLocal) return;
      if (uncertain) {
        throw StateError(
          'Delivery of a queued message is uncertain. Check history, then edit or remove it before resuming.',
        );
      }
      if (!await verifyHistory()) return;
      _ensure();
      _paused = false;
      await _persist();
    } finally {
      _queueControl = null;
      _draining = false;
      _changed(ComposerChange.status);
    }
  }

  Future<ComposerSubmission> beginSubmission({
    String? prompt,
    ComposerQueueId? queued,
    bool preserveComposer = false,
    bool captureAttachments = false,
    bool durableOutbox = true,
    MessageReplyQuote? replyTo,
  }) async {
    _ensure();
    if (_submissions.isNotEmpty || _saving || _preparing != 0) {
      throw StateError('Wait for the current message to finish sending.');
    }
    final item = queued == null ? null : _entry(queued);
    final files =
        item?.value.attachments ??
        ((preserveComposer && !captureAttachments)
            ? <AttachmentDraft>[]
            : List<AttachmentDraft>.of(_files));
    final text = prompt ?? item?.value.text ?? _text;
    final references = retainComposerReferences(
      text,
      item?.value.references ?? _references,
    );
    final citations = item != null
        ? item.value.citations
        : (!preserveComposer ? _citations : const <ComposerCitation>[]);
    final effectiveReplyTo = replyTo ?? item?.value.replyTo;
    final effectiveRemoteFollowUp =
        item != null ? item.remoteFollowUp : (!preserveComposer ? _remoteFollowUp : null);
    final submissionId = item?.value.submissionId ?? const Uuid().v4();
    final ticket = ComposerSubmission(
      submissionId: submissionId,
      voiceContext: item?.value.voiceContext,
      text: text,
      references: references,
      citations: citations,
      attachments: files.map(_file),
    );
    _submissions[ticket] = _SubmissionWork(
      value: QueuedPromptDraft(
        submissionId: submissionId,
        voiceContext: item?.value.voiceContext,
        text: text,
        references: references,
        citations: citations,
        attachments: files,
        replyTo: effectiveReplyTo,
      ),
      queue: item,
      consume: queued == null && !preserveComposer,
      consumeAttachments:
          queued == null && (!preserveComposer || captureAttachments),
      durableOutbox: durableOutbox,
      remoteFollowUp: effectiveRemoteFollowUp,
    );
    if (queued == null && !preserveComposer) {
      _textRevision++;
      _text = '';
      _references = const [];
      _citations = const [];
      _remoteFollowUp = null;
      _uncertain = false;
      _revision++;
    }
    try {
      await _persist();
    } catch (_) {
      await settle(ticket, ComposerDelivery.definitelyUnsent);
      rethrow;
    }
    _changed();
    return ticket;
  }

  _SubmissionWork _submission(ComposerSubmission ticket) =>
      _submissions[ticket] ??
      (throw StateError('This submission no longer owns its work.'));

  Future<
    ({
      List<String> fileReferences,
      List<({String path, String mime})> images,
      List<UserMessageAttachment> display,
    })
  >
  upload(
    ComposerSubmission ticket, {
    required String runtimeId,
    required Future<AttachmentUploadReceipt> Function(ComposerUpload) upload,
  }) async {
    final work = _submission(ticket);
    for (final file in work.value.attachments) {
      if (file.isImage && file.attachedSessionId != runtimeId) {
        file.status = AttachmentDraftStatus.ready;
        file.imagePath = null;
        file.attachedSessionId = null;
      }
    }
    List<String> refs = const [];
    await AttachmentDraftSendCoordinator(_attachments).uploadThenSubmit(
      drafts: work.value.attachments,
      upload: ({required draft, required dataUrl}) {
        _ensure();
        _submission(ticket);
        return upload(
          ComposerUpload(
            name: draft.name,
            isImage: draft.isImage,
            dataUrl: dataUrl,
          ),
        );
      },
      onChanged: (_) {
        _changed();
        return _persist();
      },
      removeCachedFileAfterUpload: false,
      submitPrompt: (value) async {
        _ensure();
        _submission(ticket);
        refs = List.unmodifiable(value);
      },
    );
    final files = work.value.attachments;
    final display = List<UserMessageAttachment>.unmodifiable([
      for (final file in files)
        UserMessageAttachment(
          name: file.name,
          target: file.isImage ? file.imagePath! : file.refText!,
          isImage: file.isImage,
        ),
    ]);
    // Seed uploaded video thumbnails from their local staged files before
    // settle() deletes the staged copies so the sent bubble renders instantly.
    for (var index = 0; index < files.length; index++) {
      final file = files[index];
      if (!file.isVideo) continue;
      final attachment = display[index];
      final source = _attachments.videoPreviewSource(file);
      final cached = source.peekThumbnail() ?? await source.readThumbnail();
      if (cached != null) {
        unawaited(
          VideoThumbnailCache.shared.seed(
            videoThumbnailScope,
            attachment.remotePath,
            cached,
          ),
        );
      }
    }
    return (
      fileReferences: refs,
      images: List<({String path, String mime})>.unmodifiable([
        for (final file in files)
          if (file.isImage) (path: file.imagePath!, mime: file.mediaType),
      ]),
      display: display,
    );
  }

  /// Canonical cache scope for this chat's uploaded/displayed video thumbnails.
  String get videoThumbnailScope =>
      'chat:${_store.connectionIdentity}:${key.workspace.profileName}:${key.sessionId}';

  Future<void> prepareDispatch(
    ComposerSubmission ticket, {
    Map<String, dynamic>? payload,
  }) async {
    _ensure();
    final work = _submission(ticket);
    work.value = QueuedPromptDraft(
      text: work.value.text,
      voiceContext: work.value.voiceContext,
      submissionId: ticket.submissionId,
      submissionPayload: payload == null
          ? null
          : Map<String, dynamic>.from(jsonDecode(jsonEncode(payload)) as Map),
      references: work.value.references,
      citations: work.value.citations,
      attachments: work.value.attachments,
      submissionUncertain: true,
      replyTo: work.value.replyTo,
    );
    if (work.queue != null) work.queue!.value = work.value;
    await _persist();
    _ensure();
  }

  Future<void> settle(
    ComposerSubmission ticket,
    ComposerDelivery delivery, {
    String? error,
  }) async {
    final work = _submissions.remove(ticket);
    if (work == null) return;
    final accepted = delivery == ComposerDelivery.accepted;
    if (accepted) {
      if (work.queue != null) _queue.remove(work.queue);
      if (work.consume || work.consumeAttachments) {
        _files.removeWhere(work.value.attachments.contains);
        if (work.consume) _uncertain = false;
      }
    } else {
      final value = QueuedPromptDraft(
        text: work.value.text,
        voiceContext: work.value.voiceContext,
        submissionId: ticket.submissionId,
        submissionPayload: work.value.submissionPayload,
        references: work.value.references,
        citations: work.value.citations,
        attachments: work.value.attachments,
        submissionUncertain: delivery == ComposerDelivery.uncertain,
        replyTo: work.value.replyTo,
      );
      if (!work.durableOutbox) {
        if (delivery == ComposerDelivery.uncertain) {
          _uncertain = true;
        }
        if (work.consume &&
            work.value.citations.isNotEmpty &&
            _citations.isEmpty) {
          _citations = work.value.citations;
        }
        if (work.consume && work.remoteFollowUp != null && _remoteFollowUp == null) {
          _remoteFollowUp = work.remoteFollowUp;
        }
      } else if (work.consume) {
        _files.removeWhere(value.attachments.contains);
        _queue.insert(
          0,
          _QueueEntry(value, remoteFollowUp: work.remoteFollowUp),
        );
        _paused = true;
      } else if (work.queue != null) {
        work.queue!.value = value;
      } else if (delivery == ComposerDelivery.uncertain &&
          !work.consumeAttachments) {
        _queue.insert(
          0,
          _QueueEntry(value, remoteFollowUp: work.remoteFollowUp),
        );
        _paused = true;
      }
    }
    _error = error;
    try {
      await _persist();
    } catch (_) {
      _paused = true;
      _error = accepted
          ? 'The message was accepted. Remaining unsent work could not be saved.'
          : 'Queue paused. Unsent messages could not be saved.';
      if (!accepted) rethrow;
      // ACK has already retired this exact head. Retry only its durable local
      // removal before releasing files; never restore or resend accepted work.
      // If this also fails, the last uncertain record and its files stay intact.
      await _persist();
    } finally {
      _changed();
    }
    if (accepted) await _attachments.removeAll(work.value.attachments);
  }

  /// Unified attachment-aware steering admission for both composer Steer and
  /// `/steer <text>` (with or without staged attachments).
  ///
  /// Captures [requestedText], retained references, and staged attachments
  /// atomically under one composer revision before invoking [send].
  Future<bool> steer(
    String requestedText,
    Future<bool> Function(ComposerSteerCapture capture) send,
  ) async {
    _ensure();
    final text = requestedText.trim();
    final capturedFiles = List<AttachmentDraft>.of(_files);
    final hasAttachments = capturedFiles.isNotEmpty;
    final consumesDraft = text == _text.trim();
    final capturedCitations = consumesDraft
        ? _citations
        : const <ComposerCitation>[];
    final hasCitations = capturedCitations.isNotEmpty;
    if ((text.isEmpty && !hasAttachments && !hasCitations) ||
        (!hasCitations && _isImmediateCommand(text)) ||
        _steering ||
        _saving ||
        _preparing != 0 ||
        _editing != null ||
        (hasAttachments && _submissions.isNotEmpty) ||
        !_runtime().canSteer) {
      return false;
    }
    final capturedRevision = _revision;
    final capturedTextRevision = _textRevision;
    final capturedRemoteFollowUp = consumesDraft ? _remoteFollowUp : null;
    final capturedReferences = retainComposerReferences(text, _references);
    final capture = ComposerSteerCapture(
      revision: capturedRevision,
      text: text,
      references: capturedReferences,
      citations: capturedCitations,
      attachments: capturedFiles.map(_file),
      remoteFollowUp: capturedRemoteFollowUp,
    );
    _steering = true;
    _changed();
    try {
      final accepted = await send(capture);
      if (accepted) {
        final shouldClearText =
            consumesDraft && capturedTextRevision == _textRevision;
        final shouldClearCitations =
            hasCitations && _citations == capturedCitations;
        final shouldClearFollowUp =
            capturedRemoteFollowUp != null &&
            _remoteFollowUp == capturedRemoteFollowUp;
        final remainingFiles = [
          for (final file in capturedFiles)
            if (_files.contains(file)) file,
        ];
        final shouldClearFiles = remainingFiles.isNotEmpty;
        if (shouldClearText ||
            shouldClearCitations ||
            shouldClearFiles ||
            shouldClearFollowUp) {
          if (shouldClearText) {
            _textRevision++;
            _text = '';
            _references = const [];
            _uncertain = false;
          }
          if (shouldClearCitations) {
            _citations = const [];
          }
          if (shouldClearFollowUp) {
            _remoteFollowUp = null;
          }
          if (shouldClearFiles) {
            _files.removeWhere(remainingFiles.contains);
          }
          _revision++;
          await _persist();
          if (shouldClearFiles) {
            await _attachments.removeAll(remainingFiles);
          }
        }
      }
      return accepted;
    } finally {
      _steering = false;
      _changed();
    }
  }

  Future<bool> steerQueued(
    ComposerQueueId id,
    Future<bool> Function(String text, List<ComposerReference> references) send,
  ) async {
    _ensure();
    if (!queueActions(id).canSteer) return false;
    final item = _entry(id);
    return _steerQueued(
      item,
      identical(_editing, item) ? _editText.trim() : item.value.text.trim(),
      identical(_editing, item) ? _editReferences : item.value.references,
      send,
    );
  }

  Future<bool> steerEdit(
    Future<bool> Function(String text, List<ComposerReference> references) send,
  ) async {
    _ensure();
    final item = _editing;
    if (item == null) return false;
    return steerQueued(item.id, send);
  }

  Future<bool> _steerQueued(
    _QueueEntry item,
    String text,
    Iterable<ComposerReference> references,
    Future<bool> Function(String text, List<ComposerReference> references) send,
  ) async {
    final original = item.value;
    _saving = true;
    var accepted = false, attempted = false;
    // Queue recovery must retain the exact text offered to steering, including
    // edits not yet saved into the original entry. Persist uncertainty before
    // handing it to the runtime; a lost receipt cannot make it ordinary unsent
    // work on the next launch.
    item.value = QueuedPromptDraft(
      text: text,
      voiceContext: original.voiceContext,
      references: retainComposerReferences(text, references),
      citations: identical(_editing, item) ? _editCitations : original.citations,
      attachments: original.attachments,
      submissionUncertain: true,
      replyTo: original.replyTo,
    );
    _changed();
    try {
      await _persistMutation();
      _ensure();
      attempted = true;
      _steering = true;
      accepted = await send(text, List.unmodifiable(item.value.references));
      if (accepted) {
        _queue.remove(item);
        if (identical(_editing, item)) {
          _editing = null;
          _editText = '';
          _editReferences = const [];
          _editCitations = const [];
        }
      } else {
        // False is the runtime's positive rejection, not a missing receipt.
        item.value = original;
      }
    } catch (_) {
      if (attempted) {
        _paused = true;
      } else {
        // Persistence/admission failed before the runtime was called.
        item.value = original;
      }
      rethrow;
    } finally {
      _steering = false;
      try {
        await _persistMutation();
      } catch (_) {
        _paused = true;
        _error = accepted
            ? 'Steering was sent. The remaining queue could not be saved.'
            : 'Queue paused. Unsent messages could not be saved.';
        rethrow;
      } finally {
        _saving = false;
        _changed();
      }
    }
    return accepted;
  }

  Future<void> drain(Future<bool> Function(ComposerQueueId) submit) async {
    if (_closed ||
        _transferring ||
        _saving ||
        _draining ||
        _preparing != 0 ||
        _editing != null ||
        _submissions.isNotEmpty ||
        _queue.isEmpty ||
        !canDispatchQueuedPrompt(_queue.first.id)) {
      return;
    }
    final runtime = _runtime();
    if (!runtime.automaticDrainAvailable) return;
    try {
      _ensureAvailable();
    } catch (_) {
      return;
    }
    if (!runtime.historyAvailable ||
        (runtime.failedOrCancelled && !_queue.first.authoredAfterFailure) ||
        _uncertain ||
        _queue.any((v) => v.value.submissionUncertain)) {
      await pause();
      return;
    }
    _draining = true;
    try {
      while (!_closed &&
          !_saving &&
          _queue.isNotEmpty &&
          canDispatchQueuedPrompt(_queue.first.id) &&
          _runtime().automaticDrainAvailable) {
        _ensureAvailable();
        final prompt = _queue.first.id;
        await _persist();
        if (!canDispatchQueuedPrompt(prompt) ||
            !_runtime().automaticDrainAvailable) {
          break;
        }
        if (!await submit(prompt)) {
          _paused = true;
          break;
        }
      }
    } catch (_) {
      _paused = true;
      _error = 'Queue paused. Check this chat before resuming.';
    } finally {
      _draining = false;
      try {
        await _persist();
      } catch (_) {
        _paused = true;
        _error = 'Queue paused. Unsent messages could not be saved.';
      }
      _changed();
    }
  }

  /// Runtime command completion can consume only its captured draft revision.
  Future<void> finishCommand(
    int revision, {
    int? textRevision,
    String? prefill,
  }) async {
    if (textRevision != null
        ? _textRevision != textRevision
        : _revision != revision) {
      return;
    }
    _textRevision++;
    _text = prefill ?? '';
    _references = const [];
    _uncertain = false;
    _revision++;
    await _persist();
    _changed();
  }

  /// ACK revokes future admission before cleanup waits these already owned writes.
  Future<void>? retireAcknowledgedDeletion() {
    _closed = true;
    cancelPreparation();
    return _writes;
  }

  void dispose() {
    _closed = true;
    cancelPreparation();
  }
}
