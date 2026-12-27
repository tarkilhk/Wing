import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../models/shared_draft.dart';
import '../models/profile_session_key.dart';
import '../models/composer_work.dart';
import 'android_share_intent_service.dart';
import 'attachment_draft_service.dart';
import 'connection_manager.dart';
import 'profile_workspace_controller.dart';
import 'workspace_entry_session.dart';
import 'ws_client.dart';
import 'bots_session.dart';
import 'bot_group_session.dart';
import '../models/bots.dart';

/// Issued for one exact intake item and one Home lifetime. The route borrows it.
class SharedDraftOffer {
  SharedDraftOffer._(
    this._owner,
    this._native,
    this._explicitReview,
    this.connections,
    this.preferredConnection,
  ) : _payload = AndroidSharePayload(
        id: _native.id,
        text: _native.text,
        files: List.unmodifiable(_native.files),
        target: _native.target == null
            ? null
            : Map.unmodifiable(_native.target!),
        pendingCount: _native.pendingCount,
      );
  final SharedDraftSession _owner;
  final AndroidSharePayload _native;
  final bool _explicitReview;
  final List<SavedConnection> connections;
  final SavedConnection? preferredConnection;
  SavedConnection? _selectedConnection;
  WorkspaceEntryPlan? _entry;
  ProfileWorkspaceController? _controller;
  ProfileWorkspaceData? _resource;
  final AndroidSharePayload _payload;
  Object _profileSelection = Object();
  ProfileChat? _initial, _created, _recoveryTarget, _stagedChat;
  BotsSession? _bots;
  List<BotGroup> _groups = const [];
  BotGroup? _stagedGroup;
  BotGroupSession? _groupDraft;
  ({ProfileSessionKey key, ComposerSavedWork draft})? _recovery;
  String? _notice, _error, _prepareError;
  SharedDraftReviewState? _lastReview;
  String _destination = SharedDraftSession._newChat;
  bool _working = false,
      _preparing = false,
      _discardingOffer = false,
      _recoveryApplied = false,
      _staged = false;
  bool _retainWorkspace = false;
}

class SharedDraftNavigation {
  SharedDraftNavigation._(this.entry, this.returnToHome, this.group);
  final BotGroup? group;
  final WorkspaceEntryPlan entry;
  final bool returnToHome;
}

/// One intake/review workflow; existing entry, controller/composer and native
/// queue remain borrowed authorities. This owns no draft persistence or queue.
class SharedDraftSession extends ChangeNotifier {
  SharedDraftSession({
    required ConnectionManager connectionManager,
    required WorkspaceEntrySession entrySession,
    required AndroidShareIntentService? shareIntents,
    this.createBotsSession,
    this.readFilePreview,
  }) : _manager = connectionManager,
       _entry = entrySession,
       _shares = shareIntents {
    _shares?.pendingShare.addListener(_changed);
    _shares?.pendingCapture.addListener(_changed);
    _shares?.shareArrival.addListener(_onShareArrival);
    _shares?.pendingCount.addListener(_changed);
    _shares?.intakeError.addListener(_intakeError);
  }
  static const _newChat = '__new_chat__', _recoverDraft = '__recover_draft__';
  final BotsSession Function()? createBotsSession;
  final Future<Uint8List?> Function(AndroidSharedFile)? readFilePreview;
  final ConnectionManager _manager;
  final WorkspaceEntrySession _entry;
  final AndroidShareIntentService? _shares;
  SharedDraftOffer? _active;
  final _presented = Expando<bool>();
  AndroidSharePayload? get _pending =>
      _shares?.pendingCapture.value ?? _shares?.pendingShare.value;
  SharedDraftNotice? _notice;
  bool _closed = false, _ready = false, _discarding = false;
  String? _deferredId;
  int _notificationDepth = 0;

  SharedDraftState get state => SharedDraftState(
    hasPending: _pending != null,
    reviewing: _active != null,
    discarding: _discarding,
    canReview:
        !_closed &&
        _active == null &&
        !_discarding &&
        _manager.getConnections().isNotEmpty,
  );
  void start({
    required Future<void>? startupReady,
    required String? deferredShareId,
  }) {
    _deferredId = deferredShareId;
    _intakeError();
    if (startupReady == null) {
      _ready = true;
      _changed();
    } else {
      unawaited(_awaitStartup(startupReady));
    }
  }

  Future<void> _awaitStartup(Future<void> ready) async {
    try {
      await ready;
      if (!_closed) {
        _ready = true;
        _changed();
      }
    } catch (_) {
      if (!_closed) {
        _notice = const SharedDraftNotice(
          'The shared draft could not be opened. It is still available to review.',
          error: true,
        );
        _changed();
      }
    }
  }

  void deferAutoReview(String id) => _deferredId = id;

  void _onShareArrival() {
    if (_closed) return;
    final pending = _shares?.pendingShare.value;
    if (pending != null && _active == null) {
      _presented[pending] = false;
      if (_deferredId == pending.id) _deferredId = null;
      _changed();
    }
  }

  /// Whether this share always opens the destination chooser and can enter
  /// `Add shared content` on Frame 0 before awaiting network preparation.
  bool needsImmediateReview(SharedDraftOffer offer) =>
      offer._payload.target == null || offer._explicitReview;

  void _intakeError() {
    final message = _shares?.intakeError.value;
    if (_closed || message == null) return;
    _notice = SharedDraftNotice(message, error: true);
    _shares!.clearIntakeError();
    _changed();
  }

  SharedDraftNotice? takeNotice() {
    if (_closed) return null;
    final value = _notice;
    _notice = null;
    return value;
  }

  void _changed() {
    if (_closed) return;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      if (--_notificationDepth == 0 && _closed) super.dispose();
    }
  }

  bool _owns(SharedDraftOffer offer) =>
      !_closed && identical(offer._owner, this) && identical(_active, offer);
  void _require(SharedDraftOffer offer) {
    if (!_owns(offer)) {
      throw StateError('This shared draft review is no longer open.');
    }
  }

  void _requireIntake(SharedDraftOffer offer) {
    _require(offer);
    if (!identical(_shares?.pendingShare.value, offer._native) &&
        !identical(_shares?.pendingCapture.value, offer._native)) {
      throw StateError(
        'The incoming shared content has changed. Review it again.',
      );
    }
  }

  SharedDraftOffer? claim({
    required bool explicit,
    required bool presentationBlocked,
  }) {
    final payload = _pending;
    if (_closed ||
        !_ready ||
        _entry.state.opening ||
        presentationBlocked ||
        payload == null ||
        !state.canReview ||
        (!explicit &&
            (payload.id == _deferredId || _presented[payload] == true))) {
      return null;
    }
    _presented[payload] = true;
    final offer = SharedDraftOffer._(
      this,
      payload,
      explicit,
      List.unmodifiable(_manager.getConnections()),
      _entry.sharedConnection(payload.target?['connection']),
    );
    _active = offer;
    _entry.suppressStartupRestore();
    _changed();
    return _owns(offer) ? offer : null;
  }

  Future<bool> prepare(
    SharedDraftOffer offer,
    SavedConnection connection, {
    required ProfileSessionKey? reviewDestination,
    bool inlineFailure = false,
  }) async {
    _requireIntake(offer);
    if (offer._entry != null || offer._working || offer._preparing) {
      throw StateError('Wait for this shared draft to open.');
    }
    offer._selectedConnection = connection;
    offer._preparing = true;
    offer._working = !inlineFailure;
    offer._prepareError = null;
    _changed();
    try {
      _requireIntake(offer);
      final entry = await _entry.prepare(connection);
      _requireIntake(offer);
      if (entry == null || !_entry.isCurrent(entry)) {
        throw StateError('The shared draft connection is no longer available.');
      }
      offer._entry = entry;
      final controller = offer._controller = entry.controller;
      controller.addListener(_changed);
      if (controller.discovery == null) await controller.initialize();
      _requireEntry(offer);
      ProfileSessionKey? verified;
      final target = offer._payload.target;
      if (target != null && !target.containsKey('room')) {
        try {
          final key = ProfileSessionKey.fromJson(target);
          if (controller.owns(key) &&
              controller.discovery?.named(key.workspace.profileName) != null) {
            verified = key;
            final destination = await controller.prepareSharedDraftTarget(key);
            _requireEntry(offer);
            final opened = destination?.chat;
            if (opened != null && identical(controller.current?.chat, opened)) {
              offer._initial = opened;
              offer._retainWorkspace = destination!.retainWorkspace;
            }
          }
        } catch (error) {
          _requireEntry(offer);
          if (error is JsonRpcError &&
              error.method == 'session.resume' &&
              error.reason == 'not_found' &&
              verified != null &&
              controller.current?.chats.containsKey(verified.sessionId) ==
                  false) {
            final draft = await controller.savedDraft(verified);
            _requireEntry(offer);
            if (draft != null) offer._recovery = (key: verified, draft: draft);
          }
        }
      }
      final profile = controller.current?.scope.profileName;
      if (profile == null) {
        throw StateError('No profile is available for this shared draft.');
      }
      if (offer._initial == null) {
        await controller.navigateProfile(profile);
        _requireEntry(offer);
      }
      offer._resource = controller.current;
      // A live or recovered capture can attach automatically. Review must
      // still open the chooser if that first attempt could not be saved.
      if (offer._initial != null &&
          !offer._explicitReview &&
          reviewDestination == null) {
        await _stage(offer, offer._initial!);
        return false;
      }
      final bots = offer._bots = createBotsSession?.call();
      if (bots != null) {
        try {
          await bots.refresh();
          _requireEntry(offer);
          offer._groups = bots.state.groups
              .where(
                (group) =>
                    group.scope.connectionId == controller.connection.id &&
                    group.scope.connectionIdentity ==
                        controller.connectionIdentity,
              )
              .toList();
        } catch (_) {
          _requireEntry(offer);
          offer._groups = const [];
        }
      }
      if (target?['room'] case final roomId?) {
        final group = offer._groups
            .where(
              (group) =>
                  group.id == roomId &&
                  group.scope.connectionIdentity ==
                      target!['connection_identity'] &&
                  group.scope.connectionId == target['connection'],
            )
            .firstOrNull;
        if (group != null) {
          offer._destination = _groupDestination(group);
          if (offer._explicitReview) return true;
          await _stageGroup(offer, group);
          return false;
        }
      }
      if (reviewDestination != null &&
          controller.owns(reviewDestination) &&
          reviewDestination.workspace == offer._resource?.scope) {
        final initial = offer._resource?.chats[reviewDestination.sessionId];
        if (initial != null && initial.key == reviewDestination) {
          offer._initial = initial;
        }
      }
      offer._notice = target == null || offer._initial != null
          ? null
          : 'The original chat could not be reopened. Choose a destination below.';
      offer._destination =
          offer._initial?.key.sessionId ??
          (offer._recovery?.key.workspace == offer._resource?.scope
              ? _recoverDraft
              : _newChat);
      return true;
    } catch (error) {
      if (_owns(offer)) {
        final message = offer._staged
            ? 'Content was added to the draft, but opening it could not be completed. Review the destination before adding this content again.'
            : error is AttachmentDraftException
            ? '${error.message} The item is still available to review.'
            : 'The shared draft could not be opened. It is still available to review.';
        if (inlineFailure && !offer._staged) {
          offer._controller?.removeListener(_changed);
          offer._controller = null;
          offer._entry = null;
          offer._resource = null;
          offer._prepareError = message;
        } else {
          _notice = SharedDraftNotice(message, error: true);
        }
      }
      rethrow;
    } finally {
      if (_owns(offer)) {
        offer._preparing = false;
        offer._working = false;
        _changed();
      }
    }
  }

  Future<void> retryPrepare(SharedDraftOffer offer) async {
    if (!_owns(offer) ||
        offer._preparing ||
        offer._working ||
        offer._discardingOffer) {
      return;
    }
    final connection = offer._selectedConnection;
    if (connection == null) return;
    try {
      await prepare(
        offer,
        connection,
        reviewDestination: null,
        inlineFailure: true,
      );
    } catch (_) {
      // Inline error is published on the offer state for retry.
    }
  }

  /// Bounded preview read for one staged image in the active review offer.
  Future<Uint8List?> readImagePreview(
    SharedDraftOffer offer,
    SharedDraftFile file,
  ) async {
    if (!identical(offer._owner, this) || !file.isImage) return null;
    if (file.index < 0 || file.index >= offer._payload.files.length) {
      return null;
    }
    final nativeFile = offer._payload.files[file.index];
    if (readFilePreview case final custom?) {
      return custom(nativeFile);
    }
    return _shares?.readSharedFileBytes(nativeFile);
  }

  Future<bool> discardActive(SharedDraftOffer offer) async {
    if (!_owns(offer) ||
        offer._working ||
        offer._discardingOffer ||
        offer._staged) {
      return false;
    }
    offer._discardingOffer = true;
    offer._error = null;
    _changed();
    try {
      final cleared = await _shares!.acknowledgeShare(offer._native);
      if (!_owns(offer)) return false;
      if (!cleared) {
        offer._error =
            'The shared content could not be discarded. Please try again.';
        return false;
      }
      return true;
    } finally {
      if (_owns(offer)) {
        offer._discardingOffer = false;
        _changed();
      }
    }
  }

  void _requireEntry(SharedDraftOffer offer) {
    _requireIntake(offer);
    if (offer._entry == null || !_entry.isCurrent(offer._entry!)) {
      throw StateError('The selected connection is no longer open.');
    }
  }

  ProfileWorkspaceData _requireReview(SharedDraftOffer offer) {
    _requireEntry(offer);
    final resource = offer._resource;
    if (resource == null || !identical(offer._controller?.current, resource)) {
      throw StateError('The selected profile is no longer open.');
    }
    return resource;
  }

  ProfileWorkspaceData? _reviewForCommand(SharedDraftOffer offer) {
    try {
      return _requireReview(offer);
    } catch (error) {
      if (_owns(offer)) {
        offer._error = _message(error);
        _changed();
      }
      return null;
    }
  }

  SharedDraftReviewState review(SharedDraftOffer offer) {
    if (!identical(offer._owner, this)) {
      throw StateError('This shared draft belongs to another owner.');
    }
    if (!_owns(offer)) {
      // A departing route may render after its commands have retired.
      final retained = offer._lastReview;
      if (retained == null) {
        throw StateError('This shared draft review has not been prepared.');
      }
      return retained;
    }
    final pendingCount = math.max(
      1,
      math.max(offer._payload.pendingCount, _shares?.pendingCount.value ?? 1),
    );
    final files = [
      for (var i = 0; i < offer._payload.files.length; i++)
        SharedDraftFile(
          index: i,
          name: offer._payload.files[i].name,
          byteLength: offer._payload.files[i].byteLength,
          isImage: offer._payload.files[i].isImage,
          mediaType: offer._payload.files[i].mediaType,
        ),
    ];
    final resource = offer._resource;
    final controller = offer._controller;
    if (resource == null || controller == null) {
      return offer._lastReview = SharedDraftReviewState(
        text: offer._payload.text,
        files: files,
        connectionLabel:
            offer._selectedConnection?.label ??
            offer.preferredConnection?.label ??
            '',
        profileName: '',
        profiles: const [],
        destination: offer._destination,
        destinations: const [],
        recovery: null,
        destinationNotice: offer._notice,
        working: offer._working,
        preparing: offer._preparing,
        discarding: offer._discardingOffer,
        prepareError: offer._prepareError,
        pendingCount: pendingCount,
        canLoadMore: false,
        loadingMore: false,
        loadMoreLabel: 'Load more chats',
        addLabel: 'Add to draft',
        pageError: null,
        error: offer._error,
      );
    }
    final profile = resource.scope.profileName;
    final rows = controller.current == resource
        ? resource.sessions
        : const <Map<String, dynamic>>[];
    final initial = offer._initial;
    final recovery = offer._recovery;
    final choices = <SharedDraftDestination>[
      for (final group in offer._groups)
        SharedDraftDestination(
          profileSelection: offer._profileSelection,
          id: _groupDestination(group),
          presentationId: 'share-destination-group-${group.id}',
          label: 'Group · ${group.name}',
        ),
      if (recovery?.key.workspace.profileName == profile)
        SharedDraftDestination(
          profileSelection: offer._profileSelection,
          id: _recoverDraft,
          presentationId: 'share-destination-recover',
          label: 'New chat with recovered draft',
        ),
      SharedDraftDestination(
        profileSelection: offer._profileSelection,
        id: _newChat,
        presentationId: 'share-destination-new',
        label: offer._created == null ? 'New chat' : 'New chat (ready)',
      ),
      for (final row in rows)
        if (row['id'] is String)
          SharedDraftDestination(
            profileSelection: offer._profileSelection,
            id: row['id'] as String,
            presentationId: 'share-destination-${row['id']}',
            label:
                row['title'] is String &&
                    (row['title'] as String).trim().isNotEmpty
                ? row['title'] as String
                : 'Untitled chat',
          ),
      if (initial != null &&
          initial.key.workspace == resource.scope &&
          !rows.any((r) => r['id'] == initial.key.sessionId))
        SharedDraftDestination(
          profileSelection: offer._profileSelection,
          id: initial.key.sessionId,
          presentationId: 'share-destination-${initial.key.sessionId}',
          label: initial.title,
        ),
    ];
    return offer._lastReview = SharedDraftReviewState(
      text: offer._payload.text,
      files: files,
      connectionLabel: controller.connection.label,
      profileName: profile,
      profiles: (controller.discovery?.profiles ?? const []).map(
        (p) => SharedDraftProfile(name: p.name, label: p.label),
      ),
      destination: offer._destination,
      destinations: choices,
      recovery: recovery == null
          ? null
          : SharedDraftRecovery(
              profileName: recovery.key.workspace.profileName,
              text: recovery.draft.text,
              attachmentCount: recovery.draft.attachments.length,
              queuedCount: recovery.draft.queuedPrompts.length,
            ),
      destinationNotice: offer._notice,
      working: offer._working,
      preparing: offer._preparing,
      discarding: offer._discardingOffer,
      prepareError: offer._prepareError,
      pendingCount: pendingCount,
      canLoadMore: resource.nextSessionOffset != null,
      loadingMore: resource.sessionsLoadingMore,
      loadMoreLabel: resource.sessionsPageError == null
          ? 'Load more chats'
          : 'Retry more chats',
      addLabel: offer._destination == _recoverDraft
          ? 'Recover draft and add content'
          : 'Add to draft',
      pageError: offer._error == resource.sessionsPageError
          ? resource.sessionsPageError
          : null,
      error: offer._error == resource.sessionsPageError ? null : offer._error,
    );
  }

  void chooseDestination(
    SharedDraftOffer offer,
    SharedDraftDestination destination,
  ) {
    if (_reviewForCommand(offer) == null) return;
    final id = destination.id;
    if (offer._working ||
        !identical(destination.profileSelection, offer._profileSelection) ||
        !review(offer).destinations.any((d) => d.id == id)) {
      return;
    }
    if (offer._destination != id) offer._created = null;
    offer._destination = id;
    offer._error = null;
    _changed();
  }

  Future<void> chooseProfile(SharedDraftOffer offer, String? name) async {
    final resource = _reviewForCommand(offer);
    if (resource == null) return;
    final controller = offer._controller!;
    if (name == null || name == resource.scope.profileName || offer._working) {
      return;
    }
    offer._working = true;
    offer._error = null;
    _changed();
    try {
      _requireReview(offer);
      await controller.navigateProfile(name);
      _requireEntry(offer);
      if (controller.current?.scope.profileName != name) {
        throw StateError('That profile could not be opened.');
      }
      offer._resource = controller.current;
      offer._profileSelection = Object();
      offer._destination = _newChat;
      offer._initial = null;
      offer._created = null;
    } catch (error) {
      if (_owns(offer)) offer._error = _message(error);
    } finally {
      if (_owns(offer)) {
        offer._working = false;
        _changed();
      }
    }
  }

  Future<void> loadMore(SharedDraftOffer offer) async {
    final resource = _reviewForCommand(offer);
    if (resource == null) return;
    final controller = offer._controller!;
    if (offer._working) return;
    offer._working = true;
    offer._error = null;
    _changed();
    try {
      _requireReview(offer);
      if (resource.selectedProject != null) {
        await controller.selectProject(null);
        _requireReview(offer);
      }
      await controller.loadMoreSessions();
      _requireReview(offer);
      offer._error = resource.sessionsPageError;
    } catch (error) {
      if (_owns(offer)) offer._error = _message(error);
    } finally {
      if (_owns(offer)) {
        offer._working = false;
        _changed();
      }
    }
  }

  Future<bool> add(SharedDraftOffer offer) async {
    final resource = _reviewForCommand(offer);
    if (resource == null) return false;
    final controller = offer._controller!;
    if (offer._working || offer._staged) return false;
    final destination = offer._destination, scope = resource.scope;
    offer._working = true;
    offer._error = null;
    _changed();
    try {
      _requireReview(offer);
      final selectedGroup = offer._groups
          .where((group) => _groupDestination(group) == destination)
          .firstOrNull;
      if (selectedGroup != null) {
        await _stageGroup(offer, selectedGroup);
        return _canNavigate(offer);
      }
      final ProfileChat chat;
      if (destination == _recoverDraft) {
        final recovery = offer._recovery;
        if (recovery == null || recovery.key.workspace != scope) {
          throw StateError(
            'Return to the original profile to recover this draft.',
          );
        }
        if (resource.selectedProject != null) {
          await controller.selectProject(null);
          _requireReview(offer);
        }
        chat =
            offer._recoveryTarget ??
            await controller.createChat(
              owner: scope,
              canDispatch: () {
                try {
                  return identical(_requireReview(offer), resource);
                } catch (_) {
                  return false;
                }
              },
            );
        _requireReview(offer);
        offer._recoveryTarget = chat;
        if (!offer._recoveryApplied) {
          await controller.recoverDraft(recovery.key, chat);
          _requireReview(offer);
          offer._recoveryApplied = true;
        }
      } else if (destination == _newChat) {
        if (offer._created == null && resource.selectedProject != null) {
          await controller.selectProject(null);
          _requireReview(offer);
        }
        chat =
            offer._created ??
            await controller.createChat(
              owner: scope,
              canDispatch: () {
                try {
                  return identical(_requireReview(offer), resource);
                } catch (_) {
                  return false;
                }
              },
            );
        _requireReview(offer);
        offer._created = chat;
      } else {
        await controller.openSession(ProfileSessionKey(scope, destination));
        _requireReview(offer);
        final opened = resource.chats[destination];
        if (resource.selectedSession != destination || opened == null) {
          throw StateError('The selected chat could not be opened.');
        }
        chat = opened;
      }
      await _stage(offer, chat);
      return _canNavigate(offer);
    } catch (error) {
      if (_owns(offer)) offer._error = _message(error);
      return false;
    } finally {
      if (_owns(offer)) {
        offer._working = false;
        _changed();
      }
    }
  }

  static String _groupDestination(BotGroup group) => 'group:${group.key}';

  Future<void> _stageGroup(SharedDraftOffer offer, BotGroup group) async {
    _requireReview(offer);
    if (offer._groupDraft?.group.key != group.key) {
      offer._groupDraft?.dispose();
      offer._groupDraft = offer._bots!.openGroup(group);
    }
    final draft = offer._groupDraft!;
    if (draft.pendingText != null) {
      throw StateError(
        'Open this group and confirm its pending message first.',
      );
    }
    if (!await draft.stageSharedContent(offer._payload)) {
      throw StateError(
        draft.error ?? 'Shared content could not be added to the group.',
      );
    }
    _requireReview(offer);
    offer._staged = true;
    offer._stagedGroup = group;
    final cleared = await _shares!.acknowledgeShare(offer._native);
    if (_owns(offer) && !cleared) {
      _notice = const SharedDraftNotice(
        'Content was added to the group draft, but the incoming share could not be cleared. Discard it from Home to avoid adding it twice.',
        error: true,
      );
    }
  }

  Future<void> _stage(SharedDraftOffer offer, ProfileChat chat) async {
    _requireReview(offer);
    await offer._controller!.stageSharedDraft(chat, offer._payload);
    // Already admitted composer writes settle; close revokes any later native ACK.
    _requireReview(offer);
    offer._staged = true;
    offer._stagedChat = chat;
    final cleared = await _shares!.acknowledgeShare(offer._native);
    if (!_owns(offer)) return;
    if (!cleared) {
      _notice = const SharedDraftNotice(
        'Content was added to the draft, but the incoming share could not be cleared. Discard it from Home to avoid adding it twice.',
        error: true,
      );
    }
    if (!_canNavigate(offer)) {
      throw StateError(
        'Content was added to the draft, but the selected chat changed. Open the destination chat to review it.',
      );
    }
  }

  bool _canNavigate(SharedDraftOffer offer) {
    final chat = offer._stagedChat;
    final resource = offer._resource;
    if (offer._stagedGroup != null) {
      return _owns(offer) &&
          offer._staged &&
          offer._entry != null &&
          _entry.isCurrent(offer._entry!);
    }
    return _owns(offer) &&
        offer._staged &&
        chat != null &&
        resource != null &&
        offer._entry != null &&
        _entry.isCurrent(offer._entry!) &&
        identical(offer._controller?.current, resource) &&
        resource.selectedSession == chat.key.sessionId &&
        identical(resource.chats[chat.key.sessionId], chat) &&
        identical(resource.chat, chat);
  }

  SharedDraftNavigation? navigation(SharedDraftOffer offer) =>
      _canNavigate(offer) &&
          !(offer._retainWorkspace && offer._controller!.hasMountedRoutes)
      ? SharedDraftNavigation._(
          offer._entry!,
          offer._payload.target != null,
          offer._stagedGroup,
        )
      : null;
  void finish(SharedDraftOffer offer) {
    if (!_owns(offer)) return;
    offer._controller?.removeListener(_changed);
    offer._groupDraft?.dispose();
    offer._bots?.dispose();
    _active = null;
    _changed();
  }

  Future<void> discard() async {
    final payload = _pending;
    if (_closed || _active != null || _discarding || payload == null) return;
    _discarding = true;
    _changed();
    if (_closed) return;
    try {
      final cleared = await _shares!.acknowledgeShare(payload);
      if (!_closed && !cleared) {
        _notice = const SharedDraftNotice(
          'The shared content could not be discarded. Please try again.',
          error: true,
        );
      }
    } finally {
      if (!_closed) {
        _discarding = false;
        _changed();
      }
    }
  }

  String _message(Object error) => error is StateError
      ? error.message.toString()
      : error is AttachmentDraftException
      ? error.message
      : 'The shared content could not be added. Try again.';
  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    _active?._controller?.removeListener(_changed);
    _active?._groupDraft?.dispose();
    _active?._bots?.dispose();
    _shares?.pendingShare.removeListener(_changed);
    _shares?.pendingCapture.removeListener(_changed);
    _shares?.shareArrival.removeListener(_onShareArrival);
    _shares?.pendingCount.removeListener(_changed);
    _shares?.intakeError.removeListener(_intakeError);
    if (_notificationDepth == 0) super.dispose();
  }
}
