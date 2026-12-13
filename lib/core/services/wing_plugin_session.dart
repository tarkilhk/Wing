import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/gateway_restart_status.dart';
import '../models/hermes_profile.dart';
import '../models/profile_plugins.dart';
import '../models/wing_plugin.dart';
import 'administration_repository.dart';
import 'gateway_restart_observer.dart';
import 'mcp_error.dart';
import 'wing_plugin_releases.dart';
import 'ws_client.dart';

final class _WingPluginSnapshot {
  const _WingPluginSnapshot({
    required this.profiles,
    required this.release,
    required this.releaseVerified,
  });

  final List<WingPluginProfile> profiles;
  final WingPluginRelease? release;
  final bool releaseVerified;
}

/// Connection-scoped warm cache keyed by [AdministrationRepository] identity so
/// reopening the manager renders immediately while refreshing in parallel.
final Expando<_WingPluginSnapshot> _sessionSnapshots = Expando(
  'wingPluginSnapshots',
);

const int _kCardsReadConcurrency = 3;

/// One captured backend's Wing inventory and explicit maintenance owner.
/// Phase 1 runs `plugins.manage list` serially (enabled profiles first) so
/// multiple profile reads never contend on Hermes's serial WebSocket lane and
/// secret-hydration lock; Phase 2 then fetches HTTP cards permissions/toolsets
/// concurrently without blocking plugin actions.
class WingPluginSession extends ChangeNotifier {
  WingPluginSession(
    this.server, {
    Future<WingPluginRelease> Function()? readRelease,
  }) : _customReadRelease = readRelease {
    server.retain();
    final cached = _sessionSnapshots[server];
    if (cached != null) {
      _profiles = cached.profiles;
      _release = cached.release;
      _releaseVerified = cached.releaseVerified;
    }
  }

  final AdministrationRepository server;
  final Future<WingPluginRelease> Function()? _customReadRelease;

  List<WingPluginProfile> _profiles = const [];
  List<WingPluginProfile> get profiles => List.unmodifiable(_profiles);
  List<WingPluginProfile> get enabledProfiles =>
      List.unmodifiable(_profiles.where((row) => row.isEnabled));
  List<WingPluginProfile> get failedReadProfiles => List.unmodifiable(
    _profiles.where((row) => row.error != null && !row.isEnabled),
  );
  List<WingPluginProfile> get inactiveProfiles => List.unmodifiable(
    _profiles.where(
      (row) => row.observed && row.error == null && !row.isEnabled,
    ),
  );
  List<WingPluginProfile> get pendingProfiles => List.unmodifiable(
    _profiles.where((row) => !row.observed && row.error == null),
  );

  WingPluginRelease? _release;
  WingPluginRelease? get release => _release;
  String? _error, _releaseError;
  String? get error => _error;
  String? get releaseError => _releaseError;
  String? _activeProfile, _activeProfileName, _operationProfileName;
  String? get operationProfileLabel =>
      _operationProfileName == null ? null : _activeProfile;
  String? get activeProfile => _activeProfile;
  String? get activeProfileName => _activeProfileName;

  bool _busy = false, _explicit = false, _updating = false;
  bool _cardsLoading = false;
  bool _hasCompletedRefresh = false;
  bool _lastRefreshSucceeded = false;

  /// True while Phase 1 versions or a mutation is in progress.
  bool get busy => _busy;
  bool get explicitBusy => _busy && _explicit;
  bool get updating => _updating;

  /// True while Phase 2 cards/config observations are still settling.
  bool get cardsLoading => _cardsLoading;

  /// True while any refresh or mutation work is active (for header Wing pulse).
  bool get loadingAny => _busy || _cardsLoading;

  /// True before the first observation arrives with no cached profiles.
  bool get initialSkeleton =>
      !_hasCompletedRefresh && _profiles.isEmpty && _busy;

  bool get lastRefreshSucceeded => _lastRefreshSucceeded;

  bool _releaseVerified = false, _disposed = false;
  int _notifications = 0;
  int _refreshGeneration = 0;

  bool get _canMaintain => !_disposed && !_busy && _releaseVerified;

  bool _needsEnabledUpdate(WingPluginProfile row) =>
      row.observed &&
      row.plugin != null &&
      row.plugin!.enabled &&
      (row.error == null || row.isRetryableFailure) &&
      _release != null &&
      _release!.needsUpdate(row.plugin!);

  bool _needsSingleInstallOrUpdate(WingPluginProfile row) =>
      row.observed &&
      (row.error == null || row.isRetryableFailure) &&
      (row.plugin == null ||
          (row.plugin!.enabled &&
              _release != null &&
              _release!.needsUpdate(row.plugin!)));

  /// Bulk update strictly targets enabled profiles behind the latest release.
  List<WingPluginProfile> get bulkUpdateTargets => _release == null
      ? const []
      : List.unmodifiable(_profiles.where(_needsEnabledUpdate));

  bool get canApply => _canMaintain && _profiles.any(_needsEnabledUpdate);

  bool canApplyTo(String profileName) =>
      _canMaintain &&
      _error == null &&
      _profiles.any(
        (row) =>
            row.profile.name == profileName && _needsSingleInstallOrUpdate(row),
      );

  bool canEnable(String profileName) =>
      !_disposed &&
      !_busy &&
      _profiles.any(
        (row) =>
            row.profile.name == profileName &&
            row.observed &&
            (row.error == null || row.isRetryableFailure) &&
            row.plugin?.enabled == false,
      );

  bool canRetryProfile(String profileName) =>
      !_disposed &&
      !_busy &&
      _profiles.any(
        (row) =>
            row.profile.name == profileName &&
            row.error != null &&
            !row.isRetryableFailure,
      );

  bool _canApplyScope(String? name) =>
      name == null ? canApply : canApplyTo(name);

  WingPluginReview? _review;
  WingPluginReview? get review => _review;
  WingPluginRelease? get reviewRelease => _review?.release;
  String? get reviewProfileName => _review?.profileName;
  String? get reviewProfileLabel => _review?.profileName == null
      ? null
      : _profiles
            .where((row) => row.profile.name == _review!.profileName)
            .firstOrNull
            ?.profile
            .label;
  bool get canConfirmReview =>
      _review != null && _canApplyScope(_review!.profileName);

  WingPluginOverview get overview => WingPluginOverview.fromProfiles(
    _profiles,
    _release,
    checking: _busy,
    updating: _updating,
    unavailable: _error != null || _releaseError != null,
  );

  bool _restarting = false;
  GatewayRestartObservation? _restartObservation;
  bool _checkingRestartStatus = false;
  int _restartCheckGeneration = 0;

  GatewayRestartObservation? get restartObservation => _restartObservation;
  bool get checkingRestartStatus => _checkingRestartStatus;
  bool get restartRequired => _profiles.any((row) => row.restartRequired);
  bool get canRestart =>
      !_disposed &&
      !_busy &&
      _error == null &&
      _review == null &&
      _profiles.any((row) => row.plugin != null);

  void _saveSnapshot() {
    if (_disposed || _profiles.isEmpty) return;
    _sessionSnapshots[server] = _WingPluginSnapshot(
      profiles: List.unmodifiable(_profiles),
      release: _release,
      releaseVerified: _releaseVerified,
    );
  }

  Future<void> restartGateway() async {
    if (!canRestart) return;
    _busy = _explicit = _restarting = true;
    _restartCheckGeneration++;
    _error = null;
    _restartObservation = null;
    server.retain();
    bool dispatched = false;
    try {
      _notify();
      if (_disposed) return;
      final receipt = await server.ownedMutation(
        'POST',
        'gateway/restart',
        const {},
        const {},
        () => !_disposed,
        () => dispatched = true,
      );
      if (receipt['ok'] != true ||
          receipt['name'] != 'gateway-restart' ||
          receipt['pid'] is! int) {
        throw const FormatException('Restart was not acknowledged');
      }
      final pid = receipt['pid'] as int;
      final observation = await observeGatewayRestart(server, expectedPid: pid);
      if (_disposed) return;
      if (observation.isFailed) {
        _error = observation.failureReason ?? 'Gateway restart failed.';
        return;
      }
      _restartObservation = observation.isWaiting ? observation : null;
      final rowResult = observation.isCompleted
          ? 'Gateway restarted.'
          : observation.isWaiting
          ? observation.headline
          : 'Gateway restart requested.';
      for (final row in _profiles.toList()) {
        _put(row.copyWith(restartRequired: false, result: rowResult));
      }
    } catch (_) {
      if (!_disposed) {
        _error = dispatched
            ? 'Restart outcome is unknown. Refresh to check the gateway.'
            : 'Could not request the gateway restart. Check the connection and retry.';
      }
    } finally {
      _restarting = _busy = _explicit = false;
      _saveSnapshot();
      _notify();
      server.release();
    }
  }

  /// Re-checks `gateway-restart` progress and active work without sending
  /// another restart request.
  Future<void> checkRestartStatus() async {
    if (_disposed || _checkingRestartStatus || _busy) return;
    final generation = ++_restartCheckGeneration;
    bool active() => !_disposed && generation == _restartCheckGeneration;
    _checkingRestartStatus = true;
    _error = null;
    server.retain();
    _notify();
    try {
      if (!active()) return;
      final observation = await observeGatewayRestart(
        server,
        expectedPid: _restartObservation?.actionPid,
      );
      if (!active()) return;
      if (observation.isFailed) {
        _restartObservation = null;
        _error = observation.failureReason ?? 'Gateway restart failed.';
      } else if (observation.isWaiting) {
        _restartObservation = observation;
      } else {
        _restartObservation = null;
        if (observation.isCompleted) {
          for (final row in _profiles.toList()) {
            _put(
              row.copyWith(
                restartRequired: false,
                result: 'Gateway restarted.',
              ),
            );
          }
        }
      }
    } finally {
      server.release();
      if (active()) {
        _checkingRestartStatus = false;
        _saveSnapshot();
        _notify();
      }
    }
  }

  /// Hides the waiting-for-work restart panel while leaving Hermes's pending
  /// restart in place.
  void dismissRestartObservation() {
    if (_disposed || _restartObservation == null) return;
    _restartObservation = null;
    _notify();
  }

  bool _retryingProfileRead = false;
  String? _cardsProfile;
  String get progressLabel => _restarting
      ? 'Restarting Hermes gateway'
      : _cardsProfile != null
      ? 'Updating interactive cards in $_cardsProfile'
      : _retryingProfileRead && _activeProfile != null
      ? 'Checking Wing plugin in $_activeProfile'
      : _operationProfileName != null && !_updating
      ? 'Enabling Wing in $_activeProfile'
      : _updating
      ? 'Updating Wing plugin in ${_activeProfile ?? 'enabled profiles'}'
      : _cardsLoading && !_busy
      ? 'Checking interactive cards permissions'
      : 'Checking Wing plugin versions';

  /// Presents review when updating pinned copies or retrying capability/scan
  /// refusals; otherwise starts the update immediately.
  Future<void> requestApply({String? profileName}) async {
    if (_review != null || !_canApplyScope(profileName)) return;
    final targets = _targetRows(profileName);
    if (targets.isEmpty) return;

    final pinnedLabels = [
      for (final row in targets)
        if (row.isPinned && _release!.needsUpdate(row.plugin!))
          row.profile.label,
    ];
    final deltaLines = <String>{
      for (final row in targets) ...row.capabilityDeltaLines,
    }.toList();
    final scanRow = targets
        .where((row) => row.scanBlocked && row.canForceScan)
        .firstOrNull;

    if (pinnedLabels.isNotEmpty || deltaLines.isNotEmpty || scanRow != null) {
      _review = WingPluginReview(
        release: _release!,
        profileName: profileName,
        targetLabels: [for (final row in targets) row.profile.label],
        pinnedLabels: pinnedLabels,
        capabilityDeltaLines: deltaLines,
        scanVerdict: scanRow?.scanVerdict,
        canForceScan: scanRow?.canForceScan ?? false,
        scanFindings: scanRow?.scanFindings ?? const [],
        isInstall: targets.length == 1 && targets.first.plugin == null,
      );
      _notify();
      return;
    }
    await _applyScope(profileName);
  }

  List<WingPluginProfile> _targetRows(String? profileName) {
    if (profileName != null) {
      return _profiles
          .where(
            (row) =>
                row.profile.name == profileName &&
                _needsSingleInstallOrUpdate(row),
          )
          .toList();
    }
    final errored = _profiles
        .where((row) => _needsEnabledUpdate(row) && row.error != null)
        .toList();
    if (errored.isNotEmpty) return errored;
    return _profiles.where(_needsEnabledUpdate).toList();
  }

  Future<void> enable(String profileName) async {
    if (!canEnable(profileName)) return;
    final row = _profiles.firstWhere((row) => row.profile.name == profileName);
    final profile = row.profile;
    var current = row.plugin!;
    var dispatched = false, acknowledged = false;
    var restartRequired = row.restartRequired;
    _refreshGeneration++;
    _busy = _explicit = true;
    _operationProfileName = profileName;
    _activeProfileName = profileName;
    _activeProfile = profile.label;
    server.retain();
    try {
      _notify();
      if (_disposed) return;
      final receipt = await _enablePlugin(
        server.profile(profileName),
        current,
        () => dispatched = true,
      );
      acknowledged = true;
      final activation = receipt.unchanged == true
          ? row.activation ?? receipt
          : receipt;
      if (receipt.unchanged != true) {
        restartRequired = receipt.gatewayRestartRequired;
      }
      if (_disposed) return;
      final enabled = await _read(profile);
      if (_disposed) return;
      if (enabled == null || !enabled.enabled) {
        throw const FormatException('Wing enablement was not confirmed');
      }
      current = enabled;
      _put(
        await _observedProfile(
          profile,
          current,
          restartRequired: restartRequired,
          result: 'Wing enabled. ${activation.guidance}',
          activation: activation,
        ),
      );
    } catch (error) {
      if (_disposed) return;
      final definite = error is JsonRpcError && error.code != null;
      final message = acknowledged
          ? 'Wing enablement was accepted, but verification failed. Refresh to check.'
          : error is JsonRpcError
          ? mcpErrorMessage(
              error.message,
              summary: 'Hermes refused the change.',
            )
          : dispatched
          ? 'Enablement outcome is unknown. Refresh before trying again.'
          : _readError(error);
      _put(
        WingPluginProfile(
          profile: profile,
          plugin: current,
          observed: true,
          error: message,
          definitelyRefused: definite,
          cards: row.cards,
          cardsGranted: row.cardsGranted,
          cardsError: row.cardsError,
          restartRequired: restartRequired,
        ),
      );
    } finally {
      _busy = _explicit = false;
      _operationProfileName = _activeProfile = _activeProfileName = null;
      _saveSnapshot();
      _notify();
      server.release();
    }
  }

  Future<WingPluginActivation> _enablePlugin(
    ProfileAdministration owner,
    ProfilePlugin plugin,
    VoidCallback onDispatched,
  ) async {
    final response = await owner.gateway.togglePlugin(
      plugin.key,
      true,
      canDispatch: () => !_disposed,
      onDispatched: onDispatched,
    );
    ProfilePluginAcknowledgement.decode(response, plugin.key, true);
    return WingPluginActivation.decode(response);
  }

  void cancelReview() {
    if (_disposed || _busy) return;
    _review = null;
    _notify();
  }

  Future<void> confirmReview() async {
    if (!canConfirmReview) return;
    final pending = _review!;
    _review = null;
    await _applyScope(
      pending.profileName,
      approvedPinnedRelease: pending.requiresPinReplacement
          ? pending.release
          : null,
      acceptCapabilities: pending.requiresCapabilityConsent,
      forceScan: pending.requiresScanForce,
    );
  }

  /// Legacy alias kept for existing callers/tests.
  Future<void> confirmPinnedUpdate() => confirmReview();

  bool get hasPinnedUpdates => _hasPinnedUpdates(null);
  bool _hasPinnedUpdates(String? profileName) =>
      _release != null &&
      _profiles.any(
        (row) =>
            (profileName == null
                ? _needsEnabledUpdate(row)
                : row.profile.name == profileName &&
                      _needsSingleInstallOrUpdate(row)) &&
            row.isPinned &&
            _release!.needsUpdate(row.plugin!),
      );

  void _notify() {
    if (_disposed) return;
    _notifications++;
    try {
      notifyListeners();
    } finally {
      _notifications--;
      if (_disposed && _notifications == 0) super.dispose();
    }
  }

  Future<ProfilePlugin?> _read(HermesProfile profile) async {
    final rows = ProfilePlugin.inventory(
      await server.profile(profile.name).rpc('plugins.manage', const {
        'action': 'list',
      }),
    );
    final matches = rows
        .where((row) => row.name == 'wing' || row.key == 'wing')
        .toList();
    if (matches.length > 1 ||
        matches.any((row) => row.name != 'wing' || row.key != 'wing')) {
      throw const AdministrationFailure(
        'Wing plugin identity is ambiguous. Review installed plugins in Hermes.',
      );
    }
    return matches.firstOrNull;
  }

  Future<({WingCardsSetup? cards, bool? granted, String? cardsError})>
  _readCards(HermesProfile profile, ProfilePlugin? plugin) async {
    if (_disposed) {
      return (cards: null, granted: null, cardsError: null);
    }
    final owner = server.profile(profile.name);
    try {
      final supported = WingCardsSetup.supported(plugin);
      if (supported) {
        final values = await Future.wait([
          owner.config(),
          owner.read('tools/toolsets'),
        ]);
        final config = values[0];
        final inventory = values[1];
        return (
          cards: WingCardsSetup.decode(inventory, config),
          granted: WingCardsSetup.grantedIn(config),
          cardsError: null,
        );
      }
      final config = await owner.config();
      return (
        cards: null,
        granted: WingCardsSetup.grantedIn(config),
        cardsError: null,
      );
    } catch (_) {
      return (
        cards: null,
        granted: null,
        cardsError: 'Could not check interactive cards. Refresh to try again.',
      );
    }
  }

  Future<WingPluginProfile> _observedProfile(
    HermesProfile profile,
    ProfilePlugin? plugin, {
    String? result,
    bool restartRequired = false,
    WingPluginActivation? activation,
  }) async {
    final cardsResult = await _readCards(profile, plugin);
    return WingPluginProfile(
      profile: profile,
      plugin: plugin,
      observed: true,
      result: result,
      cards: cardsResult.cards,
      cardsGranted: cardsResult.granted,
      restartRequired: restartRequired,
      activation: activation,
      cardsError: cardsResult.cardsError,
    );
  }

  /// Enabled profiles verified as missing `conversation.cards` permission.
  List<WingPluginProfile> get enabledMissingCards => List.unmodifiable(
    _profiles.where(
      (row) => row.isEnabled && row.error == null && row.cardsGranted == false,
    ),
  );

  int get cardsGrantedCount =>
      _profiles.where((row) => row.isEnabled && row.cardsGranted == true).length;
  int get cardsUncheckedCount =>
      _profiles.where((row) => row.isEnabled && row.cardsGranted == null).length;

  /// Prepared chat prompt in `default` covering only enabled profiles missing
  /// `conversation.cards` permission.
  WingCardsChatRequest? get allCardsRequest {
    if (_disposed ||
        _busy ||
        _error != null ||
        _review != null ||
        !_profiles.any(
          (row) => row.profile.name == 'default' && row.error == null,
        )) {
      return null;
    }
    final missing = enabledMissingCards
        .map((row) => row.profile.name)
        .toList();
    if (missing.isEmpty) return null;
    return (
      owner: server.profile('default').scope,
      prompt: WingCardsSetup.allProfilesRequest(missing),
    );
  }

  bool canToggleCardsToolset(WingPluginProfile row) =>
      !_disposed &&
      !_busy &&
      _review == null &&
      _error == null &&
      row.error == null &&
      _profiles.contains(row) &&
      row.cardsError == null &&
      row.cards?.tool != null;

  bool canEnableCards(WingPluginProfile row) =>
      canToggleCardsToolset(row) && row.cards?.tool?.enabled == false;

  Future<void> enableCards(WingPluginProfile row) =>
      toggleCardsToolset(row, true);

  Future<void> toggleCardsToolset(WingPluginProfile row, bool enabled) async {
    if (!canToggleCardsToolset(row)) return;
    final profile = row.profile;
    final owner = server.profile(profile.name);
    _refreshGeneration++;
    _busy = _explicit = true;
    _cardsProfile = profile.label;
    server.retain();
    bool dispatched = false;
    try {
      _notify();
      if (_disposed) return;
      await owner.requireProfile();
      if (_disposed) return;
      final fresh = await _observedProfile(
        profile,
        await _read(profile),
        restartRequired: row.restartRequired,
        activation: row.activation,
        result: row.result,
      );
      if (_disposed) return;
      final tool = fresh.cards?.tool;
      if (tool == null || tool.enabled == enabled) {
        _put(fresh);
        return;
      }
      await owner.gateway.toggleToolset(
        tool.name,
        enabled,
        platform: tool.platform,
        canDispatch: () => !_disposed,
        onDispatched: () => dispatched = true,
      );
      if (_disposed) return;
      final checked = await _observedProfile(
        profile,
        await _read(profile),
        restartRequired: row.restartRequired,
        activation: row.activation,
        result: row.result,
      );
      if (_disposed) return;
      if (checked.cards?.tool?.enabled != enabled) {
        throw const FormatException('Cards toolset change was not verified');
      }
      _put(checked);
    } catch (_) {
      _put(
        row.copyWith(
          cardsError: dispatched
              ? 'Could not confirm the cards change. Refresh to check this profile.'
              : 'Could not update interactive cards. Refresh to check this profile.',
        ),
      );
    } finally {
      _cardsProfile = null;
      _busy = _explicit = false;
      _saveSnapshot();
      _notify();
      server.release();
    }
  }

  String _readError(Object error) => error is FormatException
      ? 'The server returned an invalid plugin response.'
      : error is JsonRpcError
      ? mcpErrorMessage(
          error.message,
          summary: 'Hermes could not read plugin status.',
        )
      : administrationError(error);

  /// Runs Phase 1 (GitHub release + parallel `plugins.manage list`) so update
  /// actions unlock quickly, then runs Phase 2 (parallel `config` +
  /// `tools/toolsets`) without blocking plugin actions.
  Future<bool> refresh({bool explicit = true}) async {
    if (_disposed || _busy) return false;
    final generation = ++_refreshGeneration;
    _busy = true;
    _explicit = explicit;
    _cardsLoading = false;
    _releaseVerified = false;
    _review = null;
    _error = null;
    _releaseError = null;
    server.retain();
    List<HermesProfile> discovered = const [];
    try {
      _notify();
      if (_disposed) return false;
      final results = await Future.wait<Object?>([
        _refreshRelease(explicit: explicit),
        _refreshPhase1Versions(generation),
      ]);
      discovered = results[1] as List<HermesProfile>;
    } finally {
      _hasCompletedRefresh = true;
      if (!_disposed && generation == _refreshGeneration) {
        _busy = false;
        _lastRefreshSucceeded =
            _error == null &&
            _releaseError == null &&
            _profiles.every((row) => row.error == null);
        _saveSnapshot();
        _notify();
      }
      server.release();
    }

    if (_disposed ||
        generation != _refreshGeneration ||
        discovered.isEmpty ||
        _error != null) {
      return _lastRefreshSucceeded;
    }

    // Phase 2: fetch interactive cards permissions/toolsets concurrently in
    // the background without blocking plugin actions.
    _cardsLoading = true;
    server.retain();
    _notify();
    try {
      await _runBounded(discovered, _kCardsReadConcurrency, (profile) async {
        if (_disposed || generation != _refreshGeneration) return;
        final current = _profiles
            .where((row) => row.profile.name == profile.name)
            .firstOrNull;
        if (current == null || current.error != null || !current.observed) {
          return;
        }
        final cardsResult = await _readCards(profile, current.plugin);
        if (_disposed || generation != _refreshGeneration) return;
        final latest = _profiles
            .where((row) => row.profile.name == profile.name)
            .firstOrNull;
        if (latest == null) return;
        _put(
          latest.copyWith(
            cards: cardsResult.cards,
            clearCards: cardsResult.cards == null,
            cardsGranted: cardsResult.granted,
            clearCardsGranted: cardsResult.granted == null,
            cardsError: cardsResult.cardsError,
            clearCardsError: cardsResult.cardsError == null,
          ),
        );
      });
    } finally {
      server.release();
      if (!_disposed && generation == _refreshGeneration) {
        _cardsLoading = false;
        _saveSnapshot();
        _notify();
      }
    }
    return _lastRefreshSucceeded;
  }

  Future<void> _refreshRelease({required bool explicit}) async {
    try {
      final release = _customReadRelease != null
          ? await _customReadRelease()
          : await readWingPluginRelease(forceRefresh: explicit);
      if (_disposed) return;
      _release = release;
      _releaseVerified = true;
    } catch (error) {
      if (!_disposed) {
        _releaseError = error is WingPluginReleaseFailure
            ? error.message
            : 'Could not check GitHub releases. Refresh to try again.';
      }
    }
    _notify();
  }

  /// Retries reading plugin status (and cards permissions) for one profile
  /// whose previous inventory read failed.
  Future<bool> retryProfile(String profileName) async {
    if (!canRetryProfile(profileName)) return false;
    final row = _profiles.firstWhere((row) => row.profile.name == profileName);
    final profile = row.profile;
    final generation = ++_refreshGeneration;
    _busy = true;
    _explicit = true;
    _retryingProfileRead = true;
    _activeProfileName = profileName;
    _activeProfile = profile.label;
    server.retain();
    var ok = false;
    try {
      _put(
        WingPluginProfile(
          profile: profile,
          plugin: row.plugin,
          observed: row.observed,
          cards: row.cards,
          cardsGranted: row.cardsGranted,
          cardsError: row.cardsError,
          restartRequired: row.restartRequired,
          activation: row.activation,
        ),
      );
      if (_disposed || generation != _refreshGeneration) return false;
      final plugin = await _read(profile);
      if (_disposed || generation != _refreshGeneration) return false;
      _put(
        await _observedProfile(
          profile,
          plugin,
          restartRequired: row.restartRequired,
          activation: row.activation,
        ),
      );
      ok = true;
    } catch (error) {
      if (!_disposed && generation == _refreshGeneration) {
        _put(
          WingPluginProfile(
            profile: profile,
            plugin: row.plugin,
            observed: row.observed,
            error: _readError(error),
            cards: row.cards,
            cardsGranted: row.cardsGranted,
            cardsError: row.cardsError,
            restartRequired: row.restartRequired,
            activation: row.activation,
          ),
        );
      }
    } finally {
      server.release();
      if (!_disposed && generation == _refreshGeneration) {
        _busy = false;
        _explicit = false;
        _retryingProfileRead = false;
        _activeProfileName = null;
        _activeProfile = null;
        _lastRefreshSucceeded =
            _error == null &&
            _releaseError == null &&
            _profiles.every((item) => item.error == null);
        _saveSnapshot();
        _notify();
      }
    }
    return ok;
  }

  Future<List<HermesProfile>> _refreshPhase1Versions(int generation) async {
    try {
      final discovery = await server.discover();
      if (_disposed || generation != _refreshGeneration) return const [];
      final old = {for (final row in _profiles) row.profile.name: row};
      _profiles = [
        for (final profile in discovery.profiles)
          WingPluginProfile(
            profile: profile,
            plugin: old[profile.name]?.plugin,
            observed: old[profile.name]?.observed ?? false,
            cards: old[profile.name]?.cards,
            cardsGranted: old[profile.name]?.cardsGranted,
            cardsError: old[profile.name]?.cardsError,
            restartRequired: old[profile.name]?.restartRequired ?? false,
            activation: old[profile.name]?.activation,
          ),
      ];
      _notify();

      // Check previously-enabled profiles first, then default, then the rest,
      // serially so Hermes's per-profile secret hydration lock and serial WS
      // lane never starve concurrent RPC timeouts.
      final readOrder = [
        for (final profile in discovery.profiles)
          if (old[profile.name]?.isEnabled == true) profile,
        for (final profile in discovery.profiles)
          if (old[profile.name]?.isEnabled != true && profile.isDefault)
            profile,
        for (final profile in discovery.profiles)
          if (old[profile.name]?.isEnabled != true && !profile.isDefault)
            profile,
      ];

      for (final profile in readOrder) {
        if (_disposed || generation != _refreshGeneration) return const [];
        final prior = old[profile.name];
        try {
          final plugin = await _read(profile);
          if (_disposed || generation != _refreshGeneration) return const [];
          _put(
            WingPluginProfile(
              profile: profile,
              plugin: plugin,
              observed: true,
              cards: prior?.cards,
              cardsGranted: prior?.cardsGranted,
              cardsError: prior?.cardsError,
              restartRequired: prior?.restartRequired ?? false,
              activation: prior?.activation,
            ),
          );
        } catch (error) {
          if (_disposed || generation != _refreshGeneration) return const [];
          _put(
            WingPluginProfile(
              profile: profile,
              plugin: prior?.plugin,
              observed: prior?.observed ?? false,
              error: _readError(error),
              cards: prior?.cards,
              cardsGranted: prior?.cardsGranted,
              cardsError: prior?.cardsError,
            ),
          );
        }
      }
      return readOrder;
    } catch (error) {
      if (!_disposed && generation == _refreshGeneration) {
        _error = _readError(error);
      }
      _notify();
      return const [];
    }
  }

  Future<void> _runBounded<T>(
    List<T> items,
    int limit,
    Future<void> Function(T item) task,
  ) async {
    if (items.isEmpty) return;
    var index = 0;
    Future<void> worker() async {
      while (index < items.length) {
        final current = items[index++];
        await task(current);
      }
    }

    final count = items.length < limit ? items.length : limit;
    await Future.wait([for (var i = 0; i < count; i++) worker()]);
  }

  void _put(WingPluginProfile row) {
    if (_disposed) return;
    _profiles = [
      for (final old in _profiles)
        old.profile.name == row.profile.name ? row : old,
    ];
    _notify();
  }

  Future<void> applyToAll({
    WingPluginRelease? approvedPinnedRelease,
    bool acceptCapabilities = false,
    bool forceScan = false,
  }) => _applyScope(
    null,
    approvedPinnedRelease: approvedPinnedRelease,
    acceptCapabilities: acceptCapabilities,
    forceScan: forceScan,
  );

  Future<void> _applyScope(
    String? profileName, {
    WingPluginRelease? approvedPinnedRelease,
    bool acceptCapabilities = false,
    bool forceScan = false,
  }) async {
    if (!_canApplyScope(profileName)) return;
    if (approvedPinnedRelease != null &&
        !identical(_release, approvedPinnedRelease)) {
      _error = 'The release changed. Review the update again.';
      _notify();
      return;
    }
    final target = _release!;
    final initialTargets = _targetRows(profileName);
    if (initialTargets.isEmpty) return;
    final targetNames = {for (final row in initialTargets) row.profile.name};

    _refreshGeneration++;
    _cardsLoading = false;
    _busy = true;
    _explicit = true;
    _updating = true;
    _operationProfileName = profileName;
    _activeProfileName = profileName;
    _activeProfile = profileName == null
        ? null
        : initialTargets.first.profile.label;
    _error = null;
    server.retain();
    try {
      _notify();
      if (_disposed) return;
      // Discover once for the entire batch instead of per profile.
      final discovery = await server.discover();
      if (_disposed) return;
      final selected = discovery.profiles
          .where((profile) => targetNames.contains(profile.name))
          .toList();
      if (profileName != null && selected.isEmpty) {
        throw const AdministrationFailure(
          'This profile is no longer available. Refresh to check.',
        );
      }
      final old = {for (final row in _profiles) row.profile.name: row};
      _profiles = [
        for (final profile in discovery.profiles)
          if (targetNames.contains(profile.name))
            WingPluginProfile(
              profile: profile,
              plugin: old[profile.name]?.plugin,
              observed: old[profile.name]?.observed ?? false,
              cards: old[profile.name]?.cards,
              cardsGranted: old[profile.name]?.cardsGranted,
              cardsError: old[profile.name]?.cardsError,
              restartRequired: old[profile.name]?.restartRequired ?? false,
              activation: old[profile.name]?.activation,
            )
          else if (old.containsKey(profile.name))
            old[profile.name]!
          else
            WingPluginProfile(profile: profile),
      ];
      _notify();

      for (final profile in selected) {
        if (_disposed) return;
        _activeProfileName = profile.name;
        _activeProfile = profile.label;
        _notify();
        if (_disposed) return;
        await _apply(
          profile,
          target,
          replacePinned: identical(target, approvedPinnedRelease),
          acceptCapabilities: acceptCapabilities,
          forceScan: forceScan,
          allowInstallMissing: profileName != null,
        );
      }
    } catch (error) {
      if (!_disposed) _error = _readError(error);
    } finally {
      if (!_disposed) {
        _busy = false;
        _updating = false;
        _activeProfile = null;
        _activeProfileName = null;
        _operationProfileName = null;

        // If any target paused for capability consent or forceable scan review
        // and we didn't already send that approval, open the review dialog
        // automatically so the user can approve in one tap.
        final reviewNeeded = _profiles
            .where(
              (row) =>
                  targetNames.contains(row.profile.name) &&
                  ((row.consentRequired && !acceptCapabilities) ||
                      (row.scanBlocked && row.canForceScan && !forceScan)),
            )
            .toList();
        if (reviewNeeded.isNotEmpty && _error == null) {
          final deltaLines = <String>{
            for (final row in reviewNeeded) ...row.capabilityDeltaLines,
          }.toList();
          final pinnedLabels = [
            for (final row in reviewNeeded)
              if (row.isPinned) row.profile.label,
          ];
          final scanRow = reviewNeeded
              .where((row) => row.scanBlocked && row.canForceScan)
              .firstOrNull;
          _review = WingPluginReview(
            release: target,
            profileName: profileName,
            targetLabels: [for (final row in reviewNeeded) row.profile.label],
            pinnedLabels: pinnedLabels,
            capabilityDeltaLines: deltaLines,
            scanVerdict: scanRow?.scanVerdict,
            canForceScan: scanRow?.canForceScan ?? false,
            scanFindings: scanRow?.scanFindings ?? const [],
          );
        }
        _saveSnapshot();
        _notify();
      }
      server.release();
    }
  }

  Future<void> _apply(
    HermesProfile profile,
    WingPluginRelease target, {
    required bool replacePinned,
    required bool acceptCapabilities,
    required bool forceScan,
    required bool allowInstallMissing,
  }) async {
    final owner = server.profile(profile.name);
    final prior = _profiles
        .where((row) => row.profile.name == profile.name)
        .firstOrNull;
    ProfilePlugin? current = prior?.plugin;
    var observed = prior?.observed ?? false;
    var dispatched = false, acknowledged = false;
    var changed = false, restart = prior?.restartRequired ?? false;
    var readingBack = false;
    final activationGuidance = <String>{};
    WingPluginActivation? lastActivation = prior?.activation;
    try {
      // Re-read after previous profile in case installations are shared.
      current = await _read(profile);
      observed = true;
      if (_disposed) return;
      _put(
        WingPluginProfile(
          profile: profile,
          plugin: current,
          observed: true,
          cards: prior?.cards,
          cardsGranted: prior?.cardsGranted,
          cardsError: prior?.cardsError,
          restartRequired: restart,
          activation: lastActivation,
        ),
      );
      if (_disposed) return;

      // In bulk mode, never install into missing profiles or re-enable disabled
      // profiles if state changed on the server since discovery.
      if (!allowInstallMissing && (current == null || !current.enabled)) {
        return;
      }

      if (current == null || target.needsUpdate(current)) {
        final pinned = current?.pinnedSha?.isNotEmpty == true;
        if (pinned && !replacePinned) {
          throw const AdministrationFailure(
            'This Wing version is pinned. Review its replacement before updating.',
          );
        }
        final installing = current == null || pinned;
        final response = installing
            ? await owner.gateway.installPlugin(
                WingPluginRelease.repository,
                ref: target.commitSha,
                replaceExisting: pinned || forceScan,
                acceptCapabilities: acceptCapabilities,
                canDispatch: () => !_disposed,
                onDispatched: () => dispatched = true,
              )
            : await owner.gateway.updatePlugin(
                current.key,
                acceptCapabilities: acceptCapabilities,
                force: forceScan,
                canDispatch: () => !_disposed,
                onDispatched: () => dispatched = true,
              );
        if (_disposed) return;
        if (response['ok'] == false) {
          if (response['consent_required'] == true) {
            final deltaLines = _decodeDeltaLines(response);
            final summary = response['error'] is String &&
                    (response['error'] as String).trim().isNotEmpty
                ? (response['error'] as String).trim()
                : 'New capabilities or hooks need approval.';
            _put(
              WingPluginProfile(
                profile: profile,
                plugin: current,
                observed: true,
                error: summary,
                definitelyRefused: true,
                consentRequired: true,
                capabilityDeltaLines: deltaLines.isEmpty
                    ? [summary]
                    : deltaLines,
                cards: prior?.cards,
                cardsGranted: prior?.cardsGranted,
                cardsError: prior?.cardsError,
                restartRequired: restart,
                activation: lastActivation,
              ),
            );
            return;
          }
          if (response['scan_blocked'] == true) {
            final verdict = response['scan_verdict'] is String
                ? response['scan_verdict'] as String
                : 'blocked';
            final canForce = response['can_force'] == true;
            final findings = response['scan_findings'] is List
                ? [
                    for (final item in response['scan_findings'] as List)
                      if (item is Map) PluginScanFinding.decode(item),
                  ]
                : const <PluginScanFinding>[];
            final summary = canForce
                ? 'Security scan returned "$verdict". Review findings to continue.'
                : 'Security scan blocked this update ($verdict).';
            _put(
              WingPluginProfile(
                profile: profile,
                plugin: current,
                observed: true,
                error: summary,
                definitelyRefused: true,
                scanBlocked: true,
                scanVerdict: verdict,
                canForceScan: canForce,
                scanFindings: findings,
                cards: prior?.cards,
                cardsGranted: prior?.cardsGranted,
                cardsError: prior?.cardsError,
                restartRequired: restart,
                activation: lastActivation,
              ),
            );
            return;
          }
          final details = _decodeDeltaLines(response).join('\n');
          throw AdministrationFailure(
            mcpErrorMessage(
              '${response['error'] ?? 'Update needs review in Hermes.'}${details.isEmpty ? '' : '\n$details'}',
              summary: 'Hermes refused the change.',
            ),
          );
        }
        final name = installing ? response['plugin_name'] : response['name'];
        if (response['ok'] != true || name != 'wing') {
          throw const FormatException('Wing update was not acknowledged');
        }
        acknowledged = true;
        changed = true;
        final activation = WingPluginActivation.decode(response);
        lastActivation = activation;
        restart = activation.gatewayRestartRequired;
        activationGuidance.add(activation.guidance);
        readingBack = true;
        current = await _read(profile);
        readingBack = false;
        if (_disposed) return;
        if (installing && current?.pinnedSha != target.commitSha) {
          throw const AdministrationFailure(
            'Installed commit does not match the GitHub release. Refresh to check.',
          );
        }
      }
      if (current == null) {
        throw const AdministrationFailure(
          'Wing is still missing after installation. Refresh to check.',
        );
      }
      if (!current.enabled && allowInstallMissing) {
        acknowledged = false;
        dispatched = false;
        final receipt = await _enablePlugin(
          owner,
          current,
          () => dispatched = true,
        );
        if (_disposed) return;
        acknowledged = true;
        changed = true;
        if (receipt.unchanged != true || lastActivation == null) {
          restart = receipt.gatewayRestartRequired;
          activationGuidance
            ..clear()
            ..add(receipt.guidance);
          lastActivation = receipt;
        }
        readingBack = true;
        current = await _read(profile);
        readingBack = false;
        if (_disposed) return;
      }
      if (current == null || !current.enabled) {
        throw const AdministrationFailure(
          'Wing enablement could not be verified. Refresh to check.',
        );
      }
      if (target.needsUpdate(current)) {
        throw const AdministrationFailure(
          'Installed version is still behind the GitHub release. Review the plugin source or pin in Hermes.',
        );
      }
      _put(
        await _observedProfile(
          profile,
          current,
          restartRequired: restart,
          activation: lastActivation,
          result: changed
              ? 'Updated. ${activationGuidance.join(' ')}'
              : 'Already up to date.',
        ),
      );
    } catch (error) {
      if (_disposed) return;
      final definite =
          error is AdministrationFailure ||
          (error is JsonRpcError && error.code != null);
      final message = readingBack
          ? 'Change accepted, but verification failed. Refresh to check the installed version.'
          : definite
          ? (error is JsonRpcError
                ? mcpErrorMessage(
                    error.message,
                    summary: 'Hermes refused the change.',
                  )
                : _readError(error))
          : acknowledged
          ? 'Change accepted, but verification failed. Refresh to check the installed version.'
          : dispatched
          ? 'Update outcome is unknown. Refresh before trying again.'
          : _readError(error);
      _put(
        WingPluginProfile(
          profile: profile,
          plugin: current,
          observed: observed,
          error: message,
          definitelyRefused: definite && !readingBack && !acknowledged,
          cards: prior?.cards,
          cardsGranted: prior?.cardsGranted,
          cardsError: prior?.cardsError,
          restartRequired: restart,
          activation: lastActivation,
        ),
      );
    }
  }

  List<String> _decodeDeltaLines(Map<String, dynamic> response) {
    final raw = response['delta_lines'];
    if (raw is List) {
      final lines = raw
          .whereType<String>()
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
      if (lines.isNotEmpty) return lines;
    }
    final delta = response['delta'];
    if (delta is Map) {
      final out = <String>[];
      for (final entry in delta.entries) {
        if (entry.value is List) {
          final items = (entry.value as List).whereType<String>().toList();
          if (items.isNotEmpty) out.add('${entry.key}: ${items.join(', ')}');
        }
      }
      return out;
    }
    return const [];
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_refreshGeneration;
    ++_restartCheckGeneration;
    server.release();
    if (_notifications == 0) super.dispose();
  }
}
