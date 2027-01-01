import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/gateway_restart_status.dart';
import '../models/operator_tools.dart';
import 'administration_repository.dart';
import 'connection_manager.dart' show DashboardHttpException;
import 'gateway_restart_observer.dart';
import 'remote_file_saver.dart';
import 'remote_files_client.dart';

/// Gateway lifecycle verbs dispatched by [HealthOperatorToolsSession].
enum GatewayAction { start, stop, restart }

/// Injectable binary-download seam for `GET /api/ops/backup/download`.
typedef ProfileArchiveDownloader =
    Future<ProfileArchiveExportResult> Function({
      required String archivePath,
      required String profileName,
    });

/// Injectable multipart-upload seam for `POST /api/ops/import-upload`.
typedef ProfileArchiveUploader =
    Future<Map<String, dynamic>> Function({
      required Uint8List bytes,
      required String filename,
      required bool force,
      required String profileName,
    });

/// Injectable platform save/share seam for exported `.zip` archives.
typedef ProfileArchiveSaver =
    Future<bool> Function(ProfileArchiveExportResult archive);

/// Injectable platform file-picker seam for importing `.zip` archives.
typedef ProfileArchivePicker = Future<PickedArchiveFile?> Function();

/// Connection-scoped owner for Health operator controls:
/// - Gateway lifecycle (`GET /api/status`, `POST /api/gateway/start|stop|restart`)
/// - Rollback checkpoint storage (`GET /api/ops/checkpoints`, `POST /api/ops/checkpoints/prune`)
class HealthOperatorToolsSession extends ChangeNotifier {
  HealthOperatorToolsSession(this._server) {
    _server.retain();
  }

  final AdministrationRepository _server;

  GatewayLifecycleSnapshot? _gateway;
  String? _gatewayError;
  bool _loadingGateway = false;
  bool _gatewayMutating = false;
  GatewayAction? _activeGatewayAction;
  bool _stopNeedsInterruptConfirmation = false;
  String? _stopBusyDetail;
  GatewayRestartObservation? _restartObservation;
  bool _checkingRestartStatus = false;

  CheckpointsStorageSummary? _checkpoints;
  String? _checkpointsError;
  bool _loadingCheckpoints = false;
  bool _pruningCheckpoints = false;

  String? _notice;
  bool _disposed = false;
  int _gatewayGeneration = 0;
  int _restartCheckGeneration = 0;
  int _checkpointsGeneration = 0;
  int _notificationDepth = 0;

  String get connectionId => _server.connectionId;
  String get connectionIdentity => _server.connectionIdentity;
  String get scopeLabel => _server.connectionLabel;

  GatewayLifecycleSnapshot? get gateway => _gateway;
  String? get gatewayError => _gatewayError;
  bool get loadingGateway => _loadingGateway;
  bool get gatewayMutating => _gatewayMutating;
  GatewayAction? get activeGatewayAction => _activeGatewayAction;
  bool get stopNeedsInterruptConfirmation => _stopNeedsInterruptConfirmation;
  String? get stopBusyDetail => _stopBusyDetail;
  GatewayRestartObservation? get restartObservation => _restartObservation;
  bool get checkingRestartStatus => _checkingRestartStatus;

  CheckpointsStorageSummary? get checkpoints => _checkpoints;
  String? get checkpointsError => _checkpointsError;
  bool get loadingCheckpoints => _loadingCheckpoints;
  bool get pruningCheckpoints => _pruningCheckpoints;

  String? get notice => _notice;
  bool get loading => _loadingGateway || _loadingCheckpoints;
  bool get busy => loading || _gatewayMutating || _pruningCheckpoints;

  bool _gatewayLive(int generation) =>
      !_disposed && generation == _gatewayGeneration;
  bool _checkpointsLive(int generation) =>
      !_disposed && generation == _checkpointsGeneration;

  void _emit() {
    if (_disposed) return;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      if (_disposed && _notificationDepth == 0) super.dispose();
    }
  }

  /// Refreshes gateway status and checkpoint storage independently so failure
  /// in one never prevents rendering the other.
  Future<void> refresh() async {
    if (_disposed) return;
    _notice = null;
    await Future.wait<void>([refreshGateway(), refreshCheckpoints()]);
  }

  Future<void> refreshGateway() async {
    if (_disposed || _gatewayMutating) return;
    final generation = ++_gatewayGeneration;
    _loadingGateway = true;
    _gatewayError = null;
    _server.retain();
    _emit();
    try {
      if (!_gatewayLive(generation)) return;
      final response = await _server.read('status');
      if (!_gatewayLive(generation)) return;
      final snapshot = GatewayLifecycleSnapshot.fromJson(response);
      _gateway = snapshot;
      _gatewayError = null;
      if (snapshot.isDraining || _restartObservation?.isWaiting == true) {
        final observation = await observeGatewayRestart(
          _server,
          expectedPid: _restartObservation?.actionPid,
          gatewayDraining: snapshot.isDraining,
        );
        if (!_gatewayLive(generation)) return;
        _applyRestartObservation(
          observation,
          wasWaiting: _restartObservation?.isWaiting == true,
        );
      }
    } catch (error) {
      if (_gatewayLive(generation)) {
        _gatewayError = _operatorError(error);
      }
    } finally {
      _server.release();
      if (_gatewayLive(generation)) {
        _loadingGateway = false;
        _emit();
      }
    }
  }

  Future<void> refreshCheckpoints() async {
    if (_disposed || _pruningCheckpoints) return;
    final generation = ++_checkpointsGeneration;
    _loadingCheckpoints = true;
    _checkpointsError = null;
    _server.retain();
    _emit();
    try {
      if (!_checkpointsLive(generation)) return;
      final response = await _server.read('ops/checkpoints');
      if (!_checkpointsLive(generation)) return;
      _checkpoints = CheckpointsStorageSummary.fromJson(response);
      _checkpointsError = null;
    } catch (error) {
      if (_checkpointsLive(generation)) {
        _checkpointsError = _operatorError(error);
      }
    } finally {
      _server.release();
      if (_checkpointsLive(generation)) {
        _loadingCheckpoints = false;
        _emit();
      }
    }
  }

  Future<bool> startGateway() => _runGatewayAction(
    action: GatewayAction.start,
    endpoint: 'gateway/start',
    query: const {},
    successNotice: 'Gateway start requested.',
  );

  Future<bool> restartGateway() => _runGatewayAction(
    action: GatewayAction.restart,
    endpoint: 'gateway/restart',
    query: const {},
    successNotice: 'Gateway restart requested.',
  );

  /// Stops the gateway. When live sessions are active and [interrupt] is false,
  /// a stock HTTP 409 refusal sets [stopNeedsInterruptConfirmation] instead of
  /// surfacing an opaque error so the UI can present an inline confirmation banner.
  Future<bool> stopGateway({bool interrupt = false}) => _runGatewayAction(
    action: GatewayAction.stop,
    endpoint: 'gateway/stop',
    query: {if (interrupt) 'interrupt': 'true'},
    successNotice: interrupt
        ? 'Gateway force-stop requested.'
        : 'Gateway stop requested.',
    allowBusyPrompt: !interrupt,
  );

  void dismissStopInterruptConfirmation() {
    if (_disposed) return;
    if (!_stopNeedsInterruptConfirmation && _stopBusyDetail == null) return;
    _stopNeedsInterruptConfirmation = false;
    _stopBusyDetail = null;
    _emit();
  }

  /// Re-checks gateway status, `gateway-restart` progress, and active work
  /// without sending another restart command.
  Future<void> checkRestartStatus() async {
    if (_disposed || _checkingRestartStatus || _gatewayMutating) return;
    final generation = ++_restartCheckGeneration;
    bool active() => !_disposed && generation == _restartCheckGeneration;
    _checkingRestartStatus = true;
    _gatewayError = null;
    _server.retain();
    _emit();
    try {
      if (!active()) return;
      GatewayLifecycleSnapshot? snapshot;
      Object? statusError;
      try {
        final status = await _server.read('status');
        if (!active()) return;
        snapshot = GatewayLifecycleSnapshot.fromJson(status);
        _gateway = snapshot;
      } catch (error) {
        statusError = error;
      }
      final observation = await observeGatewayRestart(
        _server,
        expectedPid: _restartObservation?.actionPid,
        gatewayDraining: snapshot?.isDraining ?? _gateway?.isDraining,
      );
      if (!active()) return;
      if (statusError != null &&
          !observation.isWaiting &&
          !observation.isFailed &&
          !observation.isCompleted) {
        _gatewayError = _operatorError(statusError);
      } else {
        _applyRestartObservation(
          observation,
          wasWaiting: _restartObservation?.isWaiting == true,
        );
      }
    } finally {
      _server.release();
      if (active()) {
        _checkingRestartStatus = false;
        _emit();
      }
    }
  }

  /// Hides the waiting-for-work restart panel while leaving Hermes's pending
  /// restart in place.
  void dismissRestartObservation() {
    if (_disposed || _restartObservation == null) return;
    _restartObservation = null;
    _notice = 'Gateway restart remains pending on Hermes.';
    _emit();
  }

  void _applyRestartObservation(
    GatewayRestartObservation observation, {
    required bool wasWaiting,
  }) {
    if (observation.isFailed) {
      _restartObservation = null;
      _gatewayError = observation.failureReason ?? 'Gateway restart failed.';
      _notice = null;
      return;
    }
    if (observation.isWaiting) {
      _restartObservation = observation;
      _notice = null;
      return;
    }
    _restartObservation = null;
    if (observation.isCompleted) {
      _notice = 'Gateway restarted.';
    } else if (wasWaiting) {
      _notice = 'Gateway restart is no longer waiting on background work.';
    }
  }

  Future<bool> _runGatewayAction({
    required GatewayAction action,
    required String endpoint,
    required Map<String, String> query,
    required String successNotice,
    bool allowBusyPrompt = false,
  }) async {
    if (_disposed || _gatewayMutating) return false;
    final generation = ++_gatewayGeneration;
    _restartCheckGeneration++;
    _checkingRestartStatus = false;
    bool active() => _gatewayLive(generation);
    _gatewayMutating = true;
    _activeGatewayAction = action;
    _gatewayError = null;
    _notice = null;
    _restartObservation = null;
    if (!allowBusyPrompt) {
      _stopNeedsInterruptConfirmation = false;
      _stopBusyDetail = null;
    }
    _server.retain();
    _emit();
    var succeeded = false;
    try {
      if (!active()) return false;
      final response = await _server.ownedMutation(
        'POST',
        endpoint,
        query,
        const {},
        active,
        _noop,
      );
      if (!active()) return false;
      if (allowBusyPrompt &&
          (response['busy'] == true || response['gateway_busy'] == true) &&
          response['ok'] != true) {
        throw GatewayBusyException(
          _extractDetail(response) ??
              'Active sessions are running. Interrupt them to stop the gateway?',
        );
      }
      if (response['ok'] == false) {
        throw AdministrationFailure(
          _extractDetail(response) ??
              'The server rejected this gateway action.',
        );
      }
      _stopNeedsInterruptConfirmation = false;
      _stopBusyDetail = null;
      try {
        final status = await _server.read('status');
        if (active()) {
          _gateway = GatewayLifecycleSnapshot.fromJson(status);
        }
      } catch (_) {
        // The gateway command itself was acknowledged; keep its confirmation.
      }
      if (!active()) return false;
      if (action == GatewayAction.restart) {
        final expectedPid = response['pid'] is int
            ? response['pid'] as int
            : null;
        final observation = await observeGatewayRestart(
          _server,
          expectedPid: expectedPid,
          gatewayDraining: _gateway?.isDraining,
        );
        if (!active()) return false;
        if (observation.isFailed) {
          throw AdministrationFailure(
            observation.failureReason ?? 'Gateway restart failed.',
          );
        }
        if (observation.isWaiting) {
          _restartObservation = observation;
          _notice = null;
        } else if (observation.isCompleted) {
          _restartObservation = null;
          _notice = 'Gateway restarted.';
        } else {
          _restartObservation = null;
          _notice = successNotice;
        }
      } else {
        _notice = successNotice;
      }
      succeeded = true;
      return true;
    } catch (error) {
      if (!active()) return false;
      final busy = allowBusyPrompt ? _classifyStopBusy(error) : null;
      if (busy != null && busy.canInterrupt) {
        _stopNeedsInterruptConfirmation = true;
        _stopBusyDetail = busy.message;
        _gatewayError = null;
      } else {
        _stopNeedsInterruptConfirmation = false;
        _stopBusyDetail = null;
        _gatewayError = _operatorError(error, writing: true);
      }
      return false;
    } finally {
      _server.release();
      if (_gatewayLive(generation)) {
        _gatewayMutating = false;
        _activeGatewayAction = null;
        if (succeeded) {
          _loadingGateway = false;
        }
        _emit();
      }
    }
  }

  /// Calls `POST /api/ops/checkpoints/prune` and refreshes the storage summary.
  Future<bool> pruneCheckpoints() async {
    if (_disposed || _pruningCheckpoints) return false;
    final generation = ++_checkpointsGeneration;
    bool active() => _checkpointsLive(generation);
    _pruningCheckpoints = true;
    _checkpointsError = null;
    _notice = null;
    _server.retain();
    _emit();
    try {
      if (!active()) return false;
      final response = await _server.ownedMutation(
        'POST',
        'ops/checkpoints/prune',
        const {},
        const {},
        active,
        _noop,
      );
      if (!active()) return false;
      if (response['ok'] == false) {
        throw AdministrationFailure(
          _extractDetail(response) ?? 'Could not prune checkpoints.',
        );
      }
      _notice = 'Checkpoint prune requested.';
      try {
        final refreshed = await _server.read('ops/checkpoints');
        if (active()) {
          _checkpoints = CheckpointsStorageSummary.fromJson(refreshed);
        }
      } catch (_) {
        // Keep the acknowledged prune notice if follow-up read is transiently unavailable.
      }
      return true;
    } catch (error) {
      if (active()) {
        _checkpointsError = _operatorError(error, writing: true);
      }
      return false;
    } finally {
      _server.release();
      if (_checkpointsLive(generation)) {
        _pruningCheckpoints = false;
        _loadingCheckpoints = false;
        _emit();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_gatewayGeneration;
    ++_restartCheckGeneration;
    ++_checkpointsGeneration;
    _server.release();
    if (_notificationDepth == 0) super.dispose();
  }
}

/// Profile-scoped owner for DM messaging pairing (`GET /api/pairing`,
/// `POST /api/pairing/approve`, `POST /api/pairing/revoke`,
/// `POST /api/pairing/clear-pending`).
class MessagingPairingSession extends ChangeNotifier {
  MessagingPairingSession(this._profile) {
    _profile.server.retain();
  }

  final ProfileAdministration _profile;

  PairingSnapshot _snapshot = PairingSnapshot();
  bool _loading = false;
  bool _mutating = false;
  bool _checked = false;
  String? _activeItemKey;
  String? _error;
  String? _notice;
  bool _disposed = false;
  int _generation = 0;
  int _notificationDepth = 0;

  String get profileName => _profile.name;
  String get scopeLabel => _profile.label;
  PairingSnapshot get snapshot => _snapshot;
  List<PairingPendingRequest> get pending => _snapshot.pending;
  List<PairingApprovedUser> get approved => _snapshot.approved;
  bool get loading => _loading;
  bool get mutating => _mutating;
  bool get busy => _loading || _mutating;
  bool get hasObservation => _checked;
  String? get activeItemKey => _activeItemKey;
  String? get error => _error;
  String? get notice => _notice;

  bool _live(int generation) => !_disposed && generation == _generation;

  void _emit() {
    if (_disposed) return;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      if (_disposed && _notificationDepth == 0) super.dispose();
    }
  }

  Future<void> refresh() async {
    if (_disposed || _mutating) return;
    final generation = ++_generation;
    _loading = true;
    _error = null;
    _profile.server.retain();
    _emit();
    try {
      if (!_live(generation)) return;
      final response = await _profile.read('pairing');
      if (!_live(generation)) return;
      _snapshot = PairingSnapshot.fromJson(response);
      _checked = true;
      _error = null;
    } catch (error) {
      if (_live(generation)) {
        _error = _operatorError(error);
      }
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _loading = false;
        _emit();
      }
    }
  }

  /// Approves a pending pairing request by [requestId] or user-relayed [code].
  ///
  /// When [platform] is omitted and [requestId] matches a loaded pending row,
  /// its platform is resolved automatically.
  Future<bool> approve({
    String? platform,
    String? requestId,
    String? code,
  }) async {
    if (_disposed || _mutating) return false;
    final trimmedId = requestId?.trim() ?? '';
    final trimmedCode = code?.trim().toUpperCase() ?? '';
    var resolvedPlatform = platform?.trim().toLowerCase() ?? '';
    if (resolvedPlatform.isEmpty && trimmedId.isNotEmpty) {
      for (final item in _snapshot.pending) {
        if (item.id == trimmedId) {
          resolvedPlatform = item.platform;
          break;
        }
      }
    }
    if (resolvedPlatform.isEmpty ||
        (trimmedId.isEmpty && trimmedCode.isEmpty)) {
      _error = 'Platform and a request or pairing code are required.';
      _emit();
      return false;
    }

    final generation = ++_generation;
    bool active() => _live(generation);
    _mutating = true;
    _activeItemKey = trimmedId.isNotEmpty
        ? 'approve:$trimmedId'
        : 'approve-code:$resolvedPlatform';
    _error = null;
    _notice = null;
    _profile.server.retain();
    _emit();
    try {
      if (!active()) return false;
      final response = await _profile.server.ownedMutation(
        'POST',
        'pairing/approve',
        {'profile': _profile.name},
        {
          'platform': resolvedPlatform,
          if (trimmedId.isNotEmpty) 'request_id': trimmedId,
          if (trimmedCode.isNotEmpty) 'code': trimmedCode,
          'profile': _profile.name,
        },
        active,
        _noop,
      );
      if (!active()) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure(
          _extractDetail(response) ?? 'Could not approve pairing request.',
        );
      }
      _notice = 'Pairing approved.';
      try {
        final refreshed = await _profile.read('pairing');
        if (active()) {
          _snapshot = PairingSnapshot.fromJson(refreshed);
          _checked = true;
        }
      } catch (_) {
        // Keep the confirmed approval notice if follow-up read fails transiently.
      }
      return true;
    } catch (error) {
      if (active()) {
        _error = _operatorError(error, writing: true);
      }
      return false;
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _mutating = false;
        _activeItemKey = null;
        _loading = false;
        _emit();
      }
    }
  }

  Future<bool> revoke(PairingApprovedUser user) async {
    if (_disposed || _mutating) return false;
    final generation = ++_generation;
    bool active() => _live(generation);
    _mutating = true;
    _activeItemKey = 'revoke:${user.platform}:${user.userId}';
    _error = null;
    _notice = null;
    _profile.server.retain();
    _emit();
    try {
      if (!active()) return false;
      final response = await _profile.server.ownedMutation(
        'POST',
        'pairing/revoke',
        {'profile': _profile.name},
        {
          'platform': user.platform,
          'user_id': user.userId,
          'profile': _profile.name,
        },
        active,
        _noop,
      );
      if (!active()) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure(
          _extractDetail(response) ?? 'Could not revoke pairing access.',
        );
      }
      _notice = 'Access revoked.';
      try {
        final refreshed = await _profile.read('pairing');
        if (active()) {
          _snapshot = PairingSnapshot.fromJson(refreshed);
          _checked = true;
        }
      } catch (_) {
        // Keep the confirmed revoke notice if follow-up read fails transiently.
      }
      return true;
    } catch (error) {
      if (active()) {
        _error = _operatorError(error, writing: true);
      }
      return false;
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _mutating = false;
        _activeItemKey = null;
        _loading = false;
        _emit();
      }
    }
  }

  Future<bool> clearPending() async {
    if (_disposed || _mutating) return false;
    final generation = ++_generation;
    bool active() => _live(generation);
    _mutating = true;
    _activeItemKey = 'clear-pending';
    _error = null;
    _notice = null;
    _profile.server.retain();
    _emit();
    try {
      if (!active()) return false;
      final response = await _profile.server.ownedMutation(
        'POST',
        'pairing/clear-pending',
        {'profile': _profile.name},
        const {},
        active,
        _noop,
      );
      if (!active()) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure(
          _extractDetail(response) ?? 'Could not clear pending requests.',
        );
      }
      final cleared = response['cleared'] is num
          ? (response['cleared'] as num).toInt()
          : null;
      _notice = cleared == null
          ? 'Cleared pending requests.'
          : 'Cleared $cleared pending ${cleared == 1 ? 'request' : 'requests'}.';
      try {
        final refreshed = await _profile.read('pairing');
        if (active()) {
          _snapshot = PairingSnapshot.fromJson(refreshed);
          _checked = true;
        }
      } catch (_) {
        // Keep the confirmed clear notice if follow-up read fails transiently.
      }
      return true;
    } catch (error) {
      if (active()) {
        _error = _operatorError(error, writing: true);
      }
      return false;
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _mutating = false;
        _activeItemKey = null;
        _loading = false;
        _emit();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    _profile.server.release();
    if (_notificationDepth == 0) super.dispose();
  }
}

/// Profile-scoped owner for pooled API credentials
/// (`GET /api/credentials/pool`, `POST /api/credentials/pool`,
/// `DELETE /api/credentials/pool/{provider}/{index}`).
///
/// Submitted raw API keys are never stored, cached, or echoed in session state.
class CredentialPoolSession extends ChangeNotifier {
  CredentialPoolSession(this._profile) {
    _profile.server.retain();
  }

  final ProfileAdministration _profile;

  CredentialPoolSnapshot _snapshot = CredentialPoolSnapshot();
  CredentialPoolSnapshot? _defaultSnapshot;
  bool? _inheritsDefaultLogins;
  bool _loading = false;
  bool _mutating = false;
  bool _checked = false;
  String? _removingKey;
  String? _error;
  String? _notice;
  bool _disposed = false;
  int _generation = 0;
  int _notificationDepth = 0;

  String get profileName => _profile.name;
  String get scopeLabel => _profile.label;
  CredentialPoolSnapshot get snapshot => _snapshot;
  List<CredentialPoolEntry> get entries => _snapshot.entries;
  bool get loading => _loading;
  bool get mutating => _mutating;
  bool get busy => _loading || _mutating;
  bool get hasObservation => _checked;
  String? get removingKey => _removingKey;
  String? get error => _error;
  String? get notice => _notice;

  CredentialPoolOwnership ownershipFor(
    String provider, {
    List<CredentialPoolEntry>? candidates,
  }) => CredentialPoolSnapshot.resolveOwnership(
    profileName: _profile.name,
    provider: provider,
    profileSnapshot: _snapshot,
    defaultSnapshot: _defaultSnapshot,
    inheritsDefaultLogins: _inheritsDefaultLogins,
    candidates: candidates,
  );

  bool isBorrowedHealthyDefaultEnvEntry(CredentialPoolEntry entry) =>
      CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
        profileName: _profile.name,
        entry: entry,
        defaultSnapshot: _defaultSnapshot,
        inheritsDefaultLogins: _inheritsDefaultLogins,
      );

  bool isEffectivelyIncompleteApiKey(CredentialPoolEntry entry) =>
      entry.isIncompleteApiKey && !isBorrowedHealthyDefaultEnvEntry(entry);

  bool canRemoveIncompleteProvider(
    String provider, {
    List<CredentialPoolEntry>? candidates,
  }) {
    if (_mutating) return false;
    final ownership = ownershipFor(provider, candidates: candidates);
    return ownership == CredentialPoolOwnership.selfOwned ||
        ownership == CredentialPoolOwnership.sharedWithDefault;
  }

  String removalTargetProfileFor(
    String provider, {
    List<CredentialPoolEntry>? candidates,
  }) =>
      ownershipFor(provider, candidates: candidates) ==
          CredentialPoolOwnership.sharedWithDefault
      ? 'default'
      : _profile.name;

  static bool? _parseInheritDefaultLogins(Map<String, dynamic> config) {
    final auth = config['auth'];
    if (auth is! Map) return true;
    final raw = auth['inherit_default_logins'];
    if (raw == null) return true;
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    if (raw is String) {
      final normalized = raw.trim().toLowerCase();
      if (const {'false', '0', 'no', 'off'}.contains(normalized)) return false;
      if (const {'true', '1', 'yes', 'on'}.contains(normalized)) return true;
    }
    return true;
  }

  Future<({CredentialPoolSnapshot? defaultPool, bool? inheritsDefaultLogins})>
  _readOwnershipContextBestEffort(CredentialPoolSnapshot next) async {
    if (_profile.name == 'default' || next.entries.isEmpty) {
      return (defaultPool: null, inheritsDefaultLogins: null);
    }
    final defaultFuture = _profile.server
        .profile('default')
        .read('credentials/pool')
        .then<CredentialPoolSnapshot?>(CredentialPoolSnapshot.fromJson)
        .catchError((_) => null);
    final configFuture = _profile
        .read('config')
        .then<bool?>(_parseInheritDefaultLogins)
        .catchError((_) => null);
    final (defaultPool, inherits) = await (defaultFuture, configFuture).wait;
    return (defaultPool: defaultPool, inheritsDefaultLogins: inherits);
  }

  bool _live(int generation) => !_disposed && generation == _generation;

  void _emit() {
    if (_disposed) return;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      if (_disposed && _notificationDepth == 0) super.dispose();
    }
  }

  Future<void> refresh() async {
    if (_disposed || _mutating) return;
    final generation = ++_generation;
    _loading = true;
    _error = null;
    _profile.server.retain();
    _emit();
    try {
      if (!_live(generation)) return;
      final response = await _profile.read('credentials/pool');
      if (!_live(generation)) return;
      final next = CredentialPoolSnapshot.fromJson(response);
      final ownership = await _readOwnershipContextBestEffort(next);
      if (!_live(generation)) return;
      _snapshot = next;
      _defaultSnapshot = ownership.defaultPool;
      _inheritsDefaultLogins = ownership.inheritsDefaultLogins;
      _checked = true;
      _error = null;
    } catch (error) {
      if (_live(generation)) {
        _error = _operatorError(error);
      }
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _loading = false;
        _emit();
      }
    }
  }

  Future<bool> addKey({
    required String provider,
    required String apiKey,
    String? label,
  }) async {
    if (_disposed || _mutating) return false;
    final cleanProvider = provider.trim().toLowerCase();
    final cleanKey = apiKey.trim();
    final cleanLabel = label?.trim();
    if (cleanProvider.isEmpty || cleanKey.isEmpty) {
      _error = 'Provider and API key are required.';
      _emit();
      return false;
    }

    final generation = ++_generation;
    bool active() => _live(generation);
    _mutating = true;
    _error = null;
    _notice = null;
    _profile.server.retain();
    _emit();
    try {
      if (!active()) return false;
      final response = await _profile.server.ownedMutation(
        'POST',
        'credentials/pool',
        {'profile': _profile.name},
        {
          'provider': cleanProvider,
          'api_key': cleanKey,
          if (cleanLabel != null && cleanLabel.isNotEmpty) 'label': cleanLabel,
        },
        active,
        _noop,
      );
      if (!active()) return false;
      if (response['ok'] != true) {
        throw const AdministrationFailure('Could not add key to pool.');
      }
      _notice = 'Key added to $cleanProvider pool.';
      _profile.server.notifyProfileMutation(_profile.name, const {
        ProfileHealthMutation.providerAccess,
      });
      try {
        final refreshed = await _profile.read('credentials/pool');
        if (active()) {
          final next = CredentialPoolSnapshot.fromJson(refreshed);
          final ownership = await _readOwnershipContextBestEffort(next);
          if (active()) {
            _snapshot = next;
            _defaultSnapshot = ownership.defaultPool;
            _inheritsDefaultLogins = ownership.inheritsDefaultLogins;
            _checked = true;
          }
        }
      } catch (_) {
        // Keep the confirmed notice if follow-up read fails transiently.
      }
      return true;
    } catch (error) {
      if (active()) {
        // Scrub any accidental echo of the submitted secret before publishing.
        final message = _operatorError(error, writing: true);
        _error = message.contains(cleanKey)
            ? 'Could not add key to pool.'
            : message;
      }
      return false;
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _mutating = false;
        _loading = false;
        _emit();
      }
    }
  }

  Future<bool> removeKey(CredentialPoolEntry entry) async {
    if (_disposed || _mutating) return false;
    final generation = ++_generation;
    bool active() => _live(generation);
    _mutating = true;
    _removingKey = entry.identityKey;
    _error = null;
    _notice = null;
    _profile.server.retain();
    _emit();
    try {
      if (!active()) return false;
      final response = await _profile.server.ownedMutation(
        'DELETE',
        'credentials/pool/${Uri.encodeComponent(entry.provider)}/${entry.index}',
        {'profile': _profile.name},
        const {},
        active,
        _noop,
      );
      if (!active()) return false;
      if (response['ok'] != true) {
        throw AdministrationFailure(
          _extractDetail(response) ?? 'Could not remove pooled key.',
        );
      }
      _notice = 'Removed ${entry.label}.';
      _profile.server.notifyProfileMutation(_profile.name, const {
        ProfileHealthMutation.providerAccess,
      });
      try {
        final refreshed = await _profile.read('credentials/pool');
        if (active()) {
          final next = CredentialPoolSnapshot.fromJson(refreshed);
          final ownership = await _readOwnershipContextBestEffort(next);
          if (active()) {
            _snapshot = next;
            _defaultSnapshot = ownership.defaultPool;
            _inheritsDefaultLogins = ownership.inheritsDefaultLogins;
            _checked = true;
          }
        }
      } catch (_) {
        // Keep the confirmed notice if follow-up read fails transiently.
      }
      return true;
    } catch (error) {
      if (active()) {
        _error = _operatorError(error, writing: true);
      }
      return false;
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _mutating = false;
        _removingKey = null;
        _loading = false;
        _emit();
      }
    }
  }

  static bool _allMatchedDistinct(
    List<CredentialPoolEntry> live,
    List<CredentialPoolEntry> confirmed,
  ) {
    if (live.length > confirmed.length) return false;
    final used = List<bool>.filled(confirmed.length, false);
    for (final candidate in live) {
      var found = false;
      for (var j = 0; j < confirmed.length; j++) {
        if (!used[j] &&
            CredentialPoolSnapshot.entriesMatchIdentity(
              candidate,
              confirmed[j],
            )) {
          used[j] = true;
          found = true;
          break;
        }
      }
      if (!found) return false;
    }
    return true;
  }

  static bool _matchesAnyEntry(
    CredentialPoolEntry candidate,
    List<CredentialPoolEntry> expected,
  ) => expected.any(
    (entry) => CredentialPoolSnapshot.entriesMatchIdentity(candidate, entry),
  );

  /// Re-reads the live pool on [targetProfile] (defaults to [_profile.name], or
  /// `'default'` when explicitly confirmed for a [CredentialPoolOwnership.sharedWithDefault]
  /// row) before EVERY positional `DELETE`, validating that its non-OAuth
  /// API-key entries still consist solely of confirmed empty-preview entries in
  /// [expectedEntries]. Deletes verified entries one by one (highest 1-based
  /// index first), never touching OAuth/refresh credentials, and verifies
  /// readback against both [targetProfile] and [_profile].
  ///
  /// Never deletes when ownership is [CredentialPoolOwnership.unknown], and
  /// aborts before the next dispatch if a valid key or unexpected entry appears
  /// before or between deletes.
  Future<IncompleteProviderRemovalResult> removeIncompleteProvider(
    String provider, {
    required List<CredentialPoolEntry> expectedEntries,
    String? targetProfile,
  }) async {
    if (_disposed) {
      return const IncompleteProviderRemovalResult.failed(
        'This screen is no longer active.',
      );
    }
    if (_mutating) {
      return const IncompleteProviderRemovalResult.failed(
        'Another credential change is already in progress.',
      );
    }
    final cleanProvider = provider.trim().toLowerCase();
    final cleanTarget = (targetProfile ?? _profile.name).trim();
    if (cleanProvider.isEmpty || cleanTarget.isEmpty) {
      return const IncompleteProviderRemovalResult.failed(
        'Provider is required.',
      );
    }
    final deletingFromDefault =
        cleanTarget == 'default' && _profile.name != 'default';
    if (cleanTarget != _profile.name && !deletingFromDefault) {
      return const IncompleteProviderRemovalResult.failed(
        'Invalid target profile for removal.',
      );
    }
    if (expectedEntries.isEmpty ||
        expectedEntries.any(
          (e) =>
              e.provider != cleanProvider || !isEffectivelyIncompleteApiKey(e),
        )) {
      return const IncompleteProviderRemovalResult.failed(
        'Only confirmed incomplete API-key entries can be removed here.',
      );
    }
    final confirmed = List<CredentialPoolEntry>.unmodifiable(expectedEntries);

    final generation = ++_generation;
    bool active() => _live(generation);
    _mutating = true;
    _error = null;
    _notice = null;
    _profile.server.retain();
    _emit();
    var deletedAny = false;
    try {
      if (!active()) {
        return const IncompleteProviderRemovalResult.failed(
          'This screen is no longer active.',
        );
      }

      // Re-read and revalidate ownership, previews, and identities before EACH
      // positional DELETE so concurrent edits between requests cannot shift a
      // valid key or OAuth credential into the target index.
      for (var step = 0; step < confirmed.length; step++) {
        final preflightRaw = await _profile.read('credentials/pool');
        if (!active()) {
          return const IncompleteProviderRemovalResult.failed(
            'This screen is no longer active.',
          );
        }
        final preflightSnapshot = CredentialPoolSnapshot.fromJson(preflightRaw);
        final preflightOwnership = await _readOwnershipContextBestEffort(
          preflightSnapshot,
        );
        if (!active()) {
          return const IncompleteProviderRemovalResult.failed(
            'This screen is no longer active.',
          );
        }
        _snapshot = preflightSnapshot;
        _defaultSnapshot = preflightOwnership.defaultPool;
        _inheritsDefaultLogins = preflightOwnership.inheritsDefaultLogins;
        _checked = true;

        if (deletingFromDefault) {
          final defaultPool = _defaultSnapshot;
          if (defaultPool == null) {
            return const IncompleteProviderRemovalResult.failed(
              'Could not verify the default profile pool. Refresh and try again.',
            );
          }
          final defaultApiEntries = defaultPool
              .entriesFor(cleanProvider)
              .where((entry) => !entry.isOAuth && !entry.hasRefresh)
              .toList();
          if (defaultApiEntries.isEmpty) {
            break;
          }
          // Only delete confirmed entries on default; abort if a valid key or
          // unexpected API-key entry appeared on default.
          if (defaultApiEntries.any((entry) => !entry.isIncompleteApiKey) ||
              !_allMatchedDistinct(defaultApiEntries, confirmed)) {
            return const IncompleteProviderRemovalResult.failed(
              'Credentials for this provider changed on default since you opened this dialog. Close and review before removing.',
            );
          }
          defaultApiEntries.sort((a, b) => b.index.compareTo(a.index));
          final target = defaultApiEntries.first;
          final response = await _profile.server.ownedMutation(
            'DELETE',
            'credentials/pool/${Uri.encodeComponent(cleanProvider)}/${target.index}',
            const {'profile': 'default'},
            const {},
            active,
            _noop,
          );
          if (!active()) {
            return const IncompleteProviderRemovalResult.failed(
              'This screen is no longer active.',
            );
          }
          if (response['ok'] != true) {
            throw AdministrationFailure(
              _extractDetail(response) ?? 'Could not remove incomplete entry.',
            );
          }
          deletedAny = true;
          continue;
        }

        final liveApiEntries = _snapshot
            .entriesFor(cleanProvider)
            .where((entry) => !entry.isOAuth && !entry.hasRefresh)
            .toList();
        if (liveApiEntries.isEmpty) {
          break;
        }
        final liveOwnership = ownershipFor(
          cleanProvider,
          candidates: liveApiEntries,
        );
        if (liveOwnership == CredentialPoolOwnership.sharedWithDefault) {
          final confirmedStillLocal = liveApiEntries.any(
            (entry) =>
                entry.isIncompleteApiKey &&
                _matchesAnyEntry(entry, confirmed) &&
                ownershipFor(cleanProvider, candidates: [entry]) !=
                    CredentialPoolOwnership.sharedWithDefault,
          );
          if (deletedAny && !confirmedStillLocal) {
            return IncompleteProviderRemovalResult.removedLocalShadow(
              'Removed from ${_profile.name}. A matching entry also exists in default.',
            );
          }
          return const IncompleteProviderRemovalResult.failed(
            'This entry is shared with default. Close and choose Remove from default.',
          );
        }
        if (liveOwnership != CredentialPoolOwnership.selfOwned) {
          return const IncompleteProviderRemovalResult.failed(
            'Could not verify which profile owns this entry. Refresh and try again.',
          );
        }
        // Abort if any live API-key entry now has a real key or does not match
        // a distinct entry in the confirmed set.
        if (liveApiEntries.any((entry) => !entry.isIncompleteApiKey) ||
            !_allMatchedDistinct(liveApiEntries, confirmed)) {
          return const IncompleteProviderRemovalResult.failed(
            'Credentials for this provider changed since you opened this dialog. Close and review before removing.',
          );
        }

        liveApiEntries.sort((a, b) => b.index.compareTo(a.index));
        final target = liveApiEntries.first;
        final response = await _profile.server.ownedMutation(
          'DELETE',
          'credentials/pool/${Uri.encodeComponent(cleanProvider)}/${target.index}',
          {'profile': _profile.name},
          const {},
          active,
          _noop,
        );
        if (!active()) {
          return const IncompleteProviderRemovalResult.failed(
            'This screen is no longer active.',
          );
        }
        if (response['ok'] != true) {
          throw AdministrationFailure(
            _extractDetail(response) ?? 'Could not remove incomplete entry.',
          );
        }
        deletedAny = true;
      }

      // Final readback verification against the actual deletion target and the
      // viewed profile.
      final postRaw = await _profile.read('credentials/pool');
      if (!active()) {
        return const IncompleteProviderRemovalResult.failed(
          'This screen is no longer active.',
        );
      }
      final postSnapshot = CredentialPoolSnapshot.fromJson(postRaw);
      final postOwnership = await _readOwnershipContextBestEffort(postSnapshot);
      if (!active()) {
        return const IncompleteProviderRemovalResult.failed(
          'This screen is no longer active.',
        );
      }
      _snapshot = postSnapshot;
      _defaultSnapshot = postOwnership.defaultPool;
      _inheritsDefaultLogins = postOwnership.inheritsDefaultLogins;
      _checked = true;

      if (deletingFromDefault) {
        final defaultRemainingApi =
            (_defaultSnapshot?.entriesFor(cleanProvider) ??
                    const <CredentialPoolEntry>[])
                .where((entry) => !entry.isOAuth && !entry.hasRefresh)
                .toList();
        if (defaultRemainingApi.any(
          (entry) =>
              entry.isIncompleteApiKey && _matchesAnyEntry(entry, confirmed),
        )) {
          return const IncompleteProviderRemovalResult.failed(
            'Could not clear this incomplete entry from default.',
          );
        }
        final profileRemainingApi = _snapshot
            .entriesFor(cleanProvider)
            .where((entry) => !entry.isOAuth && !entry.hasRefresh)
            .toList();
        if (profileRemainingApi.any((entry) => entry.isIncompleteApiKey)) {
          return IncompleteProviderRemovalResult.removedLocalShadow(
            'Removed from default. ${_profile.name} still has its own local copy.',
          );
        }
        return const IncompleteProviderRemovalResult.removed();
      }

      final remainingApiEntries = _snapshot
          .entriesFor(cleanProvider)
          .where((entry) => !entry.isOAuth && !entry.hasRefresh)
          .toList();
      final remainingEffectiveIncomplete = remainingApiEntries
          .where(isEffectivelyIncompleteApiKey)
          .toList();
      if (remainingApiEntries.isEmpty || remainingEffectiveIncomplete.isEmpty) {
        return const IncompleteProviderRemovalResult.removed();
      }
      final confirmedStillSelfOwned = remainingEffectiveIncomplete.any(
        (entry) =>
            _matchesAnyEntry(entry, confirmed) &&
            ownershipFor(cleanProvider, candidates: [entry]) !=
                CredentialPoolOwnership.sharedWithDefault,
      );
      if (confirmedStillSelfOwned) {
        return IncompleteProviderRemovalResult.failed(
          'Could not clear this incomplete entry from ${_profile.name}.',
        );
      }
      final remainingOwnership = ownershipFor(
        cleanProvider,
        candidates: remainingEffectiveIncomplete,
      );
      if (remainingOwnership == CredentialPoolOwnership.sharedWithDefault) {
        return IncompleteProviderRemovalResult.removedLocalShadow(
          'Removed from ${_profile.name}. A matching entry also exists in default.',
        );
      }
      return IncompleteProviderRemovalResult.removedLocalShadow(
        'Removed from ${_profile.name}. Another incomplete entry is still present.',
      );
    } catch (error) {
      if (deletedAny && active()) {
        try {
          final refreshed = await _profile.read('credentials/pool');
          if (active()) {
            final next = CredentialPoolSnapshot.fromJson(refreshed);
            final ownership = await _readOwnershipContextBestEffort(next);
            if (active()) {
              _snapshot = next;
              _defaultSnapshot = ownership.defaultPool;
              _inheritsDefaultLogins = ownership.inheritsDefaultLogins;
              _checked = true;
            }
          }
        } catch (_) {}
      }
      final message = _operatorError(error, writing: true);
      if (active()) {
        _error = message;
      }
      return IncompleteProviderRemovalResult.failed(message);
    } finally {
      if (deletedAny) {
        _profile.server.notifyProfileMutation(cleanTarget, const {
          ProfileHealthMutation.providerAccess,
        });
        if (cleanTarget != _profile.name) {
          _profile.server.notifyProfileMutation(_profile.name, const {
            ProfileHealthMutation.providerAccess,
          });
        }
      }
      _profile.server.release();
      if (_live(generation)) {
        _mutating = false;
        _removingKey = null;
        _loading = false;
        _emit();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    _profile.server.release();
    if (_notificationDepth == 0) super.dispose();
  }
}

/// Profile-scoped owner for `.zip` archive export (`POST /api/ops/backup` ->
/// `GET /api/ops/backup/download`) and restore (`POST /api/ops/import-upload`).
class ProfileArchiveSession extends ChangeNotifier {
  ProfileArchiveSession(
    this._profile, {
    ProfileArchiveDownloader? downloadArchive,
    ProfileArchiveUploader? uploadArchive,
    ProfileArchiveSaver? saveArchive,
    ProfileArchivePicker? pickArchive,
    bool pollBackupAction = false,
    Duration pollInterval = const Duration(milliseconds: 400),
    int maxBackupPolls = 60,
  }) : // Named dependencies are injectable public seams.
       // ignore: prefer_initializing_formals
       _downloadArchive = downloadArchive,
       // ignore: prefer_initializing_formals
       _uploadArchive = uploadArchive,
       // ignore: prefer_initializing_formals
       _saveArchive = saveArchive,
       // ignore: prefer_initializing_formals
       _pickArchive = pickArchive,
       // ignore: prefer_initializing_formals
       _pollBackupAction = pollBackupAction,
       // ignore: prefer_initializing_formals
       _pollInterval = pollInterval,
       // ignore: prefer_initializing_formals
       _maxBackupPolls = maxBackupPolls {
    _profile.server.retain();
  }

  /// Live connection-backed session using [AdministrationRepository]'s binary
  /// download/upload seams and native Android file save/pick bridges.
  factory ProfileArchiveSession.live(ProfileAdministration profile) {
    final downloadBytes = profile.server.downloadBytes;
    final uploadMultipart = profile.server.uploadMultipart;
    return ProfileArchiveSession(
      profile,
      pollBackupAction: true,
      downloadArchive: downloadBytes == null
          ? null
          : ({required archivePath, required profileName}) async {
              final result = await downloadBytes('ops/backup/download', {
                'archive': archivePath,
                'profile': profileName,
              });
              final fallback = archivePath.split(RegExp(r'[\\/]')).last.trim();
              final filename = _extractArchiveFilename(
                result.contentDisposition,
                fallback.isEmpty ? 'hermes-$profileName-backup.zip' : fallback,
              );
              return ProfileArchiveExportResult(
                archivePath: archivePath,
                filename: filename,
                bytes: result.bytes,
              );
            },
      uploadArchive: uploadMultipart == null
          ? null
          : ({
              required bytes,
              required filename,
              required force,
              required profileName,
            }) => uploadMultipart(
              'ops/import-upload',
              {'profile': profileName},
              fieldName: 'file',
              bytes: bytes,
              filename: filename,
              fields: {'force': force ? 'true' : 'false'},
            ),
      saveArchive: (archive) => saveRemoteFile(
        RemoteFileDownload(filename: archive.filename, bytes: archive.bytes),
      ),
      pickArchive: _pickZipArchiveFile,
    );
  }

  static const int _maxImportArchiveBytes = 64 * 1024 * 1024;

  static Future<PickedArchiveFile?> _pickZipArchiveFile() async {
    final picked = await FilePicker.pickFile(type: FileType.any);
    if (picked == null) return null;
    final name = picked.name.trim().isEmpty
        ? 'profile-backup.zip'
        : picked.name.trim();
    final builder = BytesBuilder(copy: false);
    var count = 0;
    await for (final chunk in picked.readAsByteStream()) {
      count += chunk.length;
      if (count > _maxImportArchiveBytes) {
        throw StateError('Choose a backup archive smaller than 64 MB.');
      }
      builder.add(chunk);
    }
    return PickedArchiveFile(filename: name, bytes: builder.takeBytes());
  }

  static String _extractArchiveFilename(String? disposition, String fallback) {
    final header = disposition ?? '';
    final encoded = RegExp(
      r'''filename\*=(?:UTF-8'')?([^;]+)''',
      caseSensitive: false,
    ).firstMatch(header)?.group(1);
    final plain = RegExp(
      r'''filename=["']?([^"';]+)''',
      caseSensitive: false,
    ).firstMatch(header)?.group(1);
    var raw = (encoded ?? plain ?? fallback).trim().replaceAll(
      RegExp(r'''^["']|["']$'''),
      '',
    );
    try {
      raw = Uri.decodeComponent(raw);
    } on FormatException {
      // Keep literal filename if percent encoding is malformed.
    }
    final name = raw.split(RegExp(r'[\\/]')).last.trim();
    return name.isEmpty || name == '.' || name == '..' ? fallback : name;
  }

  final ProfileAdministration _profile;
  final ProfileArchiveDownloader? _downloadArchive;
  final ProfileArchiveUploader? _uploadArchive;
  final ProfileArchiveSaver? _saveArchive;
  final ProfileArchivePicker? _pickArchive;
  final bool _pollBackupAction;
  final Duration _pollInterval;
  final int _maxBackupPolls;

  bool _exporting = false;
  bool _importing = false;
  String? _error;
  String? _notice;
  bool _disposed = false;
  int _generation = 0;
  int _notificationDepth = 0;

  String get profileName => _profile.name;
  String get scopeLabel => _profile.label;
  bool get exporting => _exporting;
  bool get importing => _importing;
  bool get busy => _exporting || _importing;
  String? get error => _error;
  String? get notice => _notice;

  bool _live(int generation) => !_disposed && generation == _generation;

  void _emit() {
    if (_disposed) return;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      if (_disposed && _notificationDepth == 0) super.dispose();
    }
  }

  /// Creates a profile archive via `POST /api/ops/backup`, downloads `.zip`
  /// bytes via the injected downloader (`GET /api/ops/backup/download`), and
  /// hands off to [saveArchive] when provided.
  Future<ProfileArchiveExportResult?> exportArchive() async {
    if (_disposed || busy) return null;
    final downloader = _downloadArchive;
    if (downloader == null) {
      _error = 'Archive download is unavailable on this connection.';
      _emit();
      return null;
    }

    final generation = ++_generation;
    bool active() => _live(generation);
    _exporting = true;
    _error = null;
    _notice = null;
    _profile.server.retain();
    _emit();
    try {
      if (!active()) return null;
      final backup = await _profile.server.ownedMutation(
        'POST',
        'ops/backup',
        {'profile': _profile.name},
        const {},
        active,
        _noop,
      );
      if (!active()) return null;
      if (backup['ok'] == false) {
        throw AdministrationFailure(
          _extractDetail(backup) ?? 'Could not create profile backup.',
        );
      }
      final archivePath = (backup['archive'] as String? ?? '').trim();
      if (archivePath.isEmpty) {
        throw const AdministrationFailure(
          'Backup started without a downloadable archive path.',
        );
      }
      if (_pollBackupAction) {
        await _awaitBackupCompletion(active);
        if (!active()) return null;
      }
      final downloaded = await downloader(
        archivePath: archivePath,
        profileName: _profile.name,
      );
      if (!active()) return null;
      final saved = _saveArchive == null
          ? true
          : await _saveArchive(downloaded);
      if (!active()) return null;
      final result = ProfileArchiveExportResult(
        filename: downloaded.filename,
        bytes: downloaded.bytes,
        archivePath: archivePath,
        saved: saved,
      );
      _notice = saved
          ? 'Exported ${result.filename}.'
          : 'Archive save cancelled.';
      return result;
    } catch (error) {
      if (active()) {
        _error = _operatorError(error, writing: true);
      }
      return null;
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _exporting = false;
        _emit();
      }
    }
  }

  Future<void> _awaitBackupCompletion(bool Function() active) async {
    for (var attempt = 0; attempt < _maxBackupPolls; attempt++) {
      if (!active()) return;
      final status = await _profile.server.read('actions/backup/status');
      if (!active()) return;
      if (status['running'] != true) {
        final exitCode = status['exit_code'];
        if (exitCode is num && exitCode.toInt() != 0) {
          throw const AdministrationFailure(
            'Profile backup failed on the server.',
          );
        }
        return;
      }
      await Future<void>.delayed(_pollInterval);
    }
    throw const AdministrationFailure(
      'Profile backup is still running on the server. Try again shortly.',
    );
  }

  /// Opens the platform archive picker when configured. Returns null when cancelled.
  Future<PickedArchiveFile?> pickArchiveFile() async {
    if (_disposed || busy) return null;
    final picker = _pickArchive;
    if (picker == null) {
      _error = 'Archive picker is unavailable on this platform.';
      _emit();
      return null;
    }
    try {
      return await picker();
    } catch (error) {
      if (!_disposed) {
        _error = _operatorError(error);
        _emit();
      }
      return null;
    }
  }

  /// Uploads `.zip` archive bytes via the injected multipart uploader
  /// (`POST /api/ops/import-upload`).
  Future<ProfileArchiveImportResult?> importArchive({
    required Uint8List bytes,
    required String filename,
    bool force = false,
  }) async {
    if (_disposed || busy) return null;
    final uploader = _uploadArchive;
    if (uploader == null) {
      _error = 'Archive upload is unavailable on this connection.';
      _emit();
      return null;
    }
    if (bytes.isEmpty) {
      _error = 'Selected archive is empty.';
      _emit();
      return null;
    }

    final generation = ++_generation;
    bool active() => _live(generation);
    _importing = true;
    _error = null;
    _notice = null;
    _profile.server.retain();
    _emit();
    try {
      if (!active()) return null;
      final response = await uploader(
        bytes: bytes,
        filename: filename.trim().isEmpty ? 'backup.zip' : filename.trim(),
        force: force,
        profileName: _profile.name,
      );
      if (!active()) return null;
      final result = ProfileArchiveImportResult.fromJson(
        response,
        profileName: _profile.name,
      );
      if (result.ok) {
        _notice = result.detail;
      } else {
        _error = result.detail;
      }
      return result;
    } catch (error) {
      if (active()) {
        _error = _operatorError(error, writing: true);
      }
      return null;
    } finally {
      _profile.server.release();
      if (_live(generation)) {
        _importing = false;
        _emit();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    _profile.server.release();
    if (_notificationDepth == 0) super.dispose();
  }
}

void _noop() {}

GatewayBusyException? _classifyStopBusy(Object error) {
  if (error is GatewayBusyException) return error;
  if (error is DashboardHttpException && error.statusCode == 409) {
    final detail = error.serverMessage?.trim();
    final lower = (detail ?? '').toLowerCase();
    final isNonInterruptibleMultiplex =
        lower.contains('multiplex') &&
        !lower.contains('interrupt') &&
        !lower.contains('session');
    return GatewayBusyException(
      detail != null && detail.isNotEmpty
          ? detail
          : 'Active sessions are running. Interrupt them to stop the gateway?',
      statusCode: 409,
      canInterrupt: !isNonInterruptibleMultiplex,
    );
  }
  return null;
}

String? _extractDetail(Map<String, dynamic> map) {
  final detail = map['detail'] ?? map['message'] ?? map['error'];
  if (detail is String && detail.trim().isNotEmpty) {
    return detail.trim();
  }
  return null;
}

String _operatorError(Object error, {bool writing = false}) {
  if (error is GatewayBusyException) return error.message;
  if (error is AdministrationFailure) return error.message;
  if (error is DashboardHttpException) {
    final detail = error.serverMessage?.trim();
    if (detail != null &&
        detail.isNotEmpty &&
        const {400, 403, 404, 409, 413, 422, 429}.contains(error.statusCode)) {
      return detail;
    }
  }
  return administrationError(error, writing: writing);
}
