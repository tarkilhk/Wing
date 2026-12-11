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

/// One captured backend's Wing inventory and serial, explicit maintenance batch.
/// Reads and mutations use stock profile routing; GitHub only supplies availability.
class WingPluginSession extends ChangeNotifier {
  WingPluginSession(
    this.server, {
    Future<WingPluginRelease> Function()? readRelease,
  }) : _readRelease = readRelease ?? readWingPluginRelease {
    server.retain();
  }
  final AdministrationRepository server;
  final Future<WingPluginRelease> Function() _readRelease;
  List<WingPluginProfile> _profiles = const [];
  List<WingPluginProfile> get profiles => List.unmodifiable(_profiles);
  WingPluginRelease? _release;
  WingPluginRelease? get release => _release;
  String? _error, _releaseError;
  String? get error => _error;
  String? get releaseError => _releaseError;
  String? _activeProfile, _operationProfileName;
  String? get operationProfileLabel =>
      _operationProfileName == null ? null : _activeProfile;
  String? get activeProfile => _activeProfile;
  bool _busy = false, _explicit = false, _updating = false;
  bool get busy => _busy;
  bool get explicitBusy => _busy && _explicit;
  bool get updating => _updating;
  bool _releaseVerified = false, _disposed = false;
  int _notifications = 0;
  bool get _canMaintain => !_disposed && !_busy && _releaseVerified;
  bool _needsChange(WingPluginProfile row) =>
      row.observed &&
      row.error == null &&
      (row.plugin == null ||
          !row.plugin!.enabled ||
          _release!.needsUpdate(row.plugin!));
  bool get canApply => _canMaintain && _profiles.any(_needsChange);
  bool canApplyTo(String profileName) =>
      _canMaintain &&
      _error == null &&
      _profiles.any(
        (row) => row.profile.name == profileName && _needsChange(row),
      );
  bool canEnable(String profileName) =>
      !_disposed &&
      !_busy &&
      _profiles.any(
        (row) =>
            row.profile.name == profileName &&
            row.observed &&
            row.error == null &&
            row.plugin?.enabled == false,
      );
  bool _canApplyScope(String? name) =>
      name == null ? canApply : canApplyTo(name);

  WingPluginRelease? _reviewRelease;
  WingPluginRelease? get reviewRelease => _reviewRelease;
  String? _reviewProfileName;
  String? get reviewProfileName => _reviewProfileName;
  String? get reviewProfileLabel => _profiles
      .where((row) => row.profile.name == _reviewProfileName)
      .firstOrNull
      ?.profile
      .label;
  bool get canConfirmReview =>
      _reviewRelease != null && _canApplyScope(_reviewProfileName);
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
      _reviewRelease == null &&
      _profiles.any((row) => row.plugin != null);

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
        _put(
          WingPluginProfile(
            profile: row.profile,
            plugin: row.plugin,
            observed: row.observed,
            cards: row.cards,
            cardsGranted: row.cardsGranted,
            cardsError: row.cardsError,
            activation: row.activation,
            error: row.error,
            result: rowResult,
          ),
        );
      }
    } catch (_) {
      if (!_disposed) {
        _error = dispatched
            ? 'Restart outcome is unknown. Refresh to check the gateway.'
            : 'Could not request the gateway restart. Check the connection and retry.';
      }
    } finally {
      _restarting = _busy = _explicit = false;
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
              WingPluginProfile(
                profile: row.profile,
                plugin: row.plugin,
                observed: row.observed,
                cards: row.cards,
                cardsGranted: row.cardsGranted,
                cardsError: row.cardsError,
                activation: row.activation,
                error: row.error,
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

  String? _cardsProfile;
  String get progressLabel => _restarting
      ? 'Restarting Hermes gateway'
      : _cardsProfile != null
      ? 'Enabling interactive cards in $_cardsProfile'
      : _operationProfileName != null && !_updating
      ? 'Enabling Wing in $_activeProfile'
      : _updating
      ? 'Updating Wing plugin in ${_activeProfile ?? 'all profiles'}'
      : 'Checking Wing plugin versions';

  /// The explicit action presents pin replacement in the manager before writing.
  Future<void> requestApply({String? profileName}) async {
    if (_reviewRelease != null || !_canApplyScope(profileName)) return;
    if (_hasPinnedUpdates(profileName)) {
      _reviewProfileName = profileName;
      _reviewRelease = _release;
      _notify();
      return;
    }
    await _applyScope(profileName);
  }

  Future<void> enable(String profileName) async {
    if (!canEnable(profileName)) return;
    final row = _profiles.firstWhere((row) => row.profile.name == profileName);
    final profile = row.profile;
    var current = row.plugin!;
    var dispatched = false, acknowledged = false;
    var restartRequired = row.restartRequired;
    _busy = _explicit = true;
    _operationProfileName = profileName;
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
      // An unchanged toggle acknowledges configuration without activating again.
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
          cards: row.cards,
          cardsGranted: row.cardsGranted,
          cardsError: row.cardsError,
          restartRequired: restartRequired,
        ),
      );
    } finally {
      _busy = _explicit = false;
      _operationProfileName = _activeProfile = null;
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
    _reviewRelease = null;
    _reviewProfileName = null;
    _notify();
  }

  Future<void> confirmPinnedUpdate() async {
    if (!canConfirmReview) return;
    final approved = _reviewRelease;
    final profileName = _reviewProfileName;
    _reviewRelease = null;
    _reviewProfileName = null;
    await _applyScope(profileName, approvedPinnedRelease: approved);
  }

  bool get hasPinnedUpdates => _hasPinnedUpdates(null);
  bool _hasPinnedUpdates(String? profileName) =>
      _release != null &&
      _profiles.any(
        (row) =>
            (profileName == null || row.profile.name == profileName) &&
            row.plugin != null &&
            row.plugin!.pinnedSha?.isNotEmpty == true &&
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

  Future<WingPluginProfile> _observedProfile(
    HermesProfile profile,
    ProfilePlugin? plugin, {
    String? result,
    bool restartRequired = false,
    WingPluginActivation? activation,
  }) async {
    WingCardsSetup? cards;
    bool? granted;
    String? cardsError;
    if (!_disposed) {
      final owner = server.profile(profile.name);
      try {
        final config = await owner.config();
        granted = WingCardsSetup.grantedIn(config);
        if (!_disposed && WingCardsSetup.supported(plugin)) {
          cards = WingCardsSetup.decode(
            await owner.read('tools/toolsets'),
            config,
          );
        }
      } catch (_) {
        cardsError = 'Could not check interactive cards. Refresh to try again.';
      }
    }
    return WingPluginProfile(
      profile: profile,
      plugin: plugin,
      observed: true,
      result: result,
      cards: cards,
      cardsGranted: granted,
      restartRequired: restartRequired,
      activation: activation,
      cardsError: cardsError,
    );
  }

  int get cardsGrantedCount =>
      _profiles.where((row) => row.cardsGranted == true).length;
  int get cardsUncheckedCount =>
      _profiles.where((row) => row.cardsGranted == null).length;
  String get cardsSummary => _profiles.isEmpty
      ? 'Profile permissions unavailable'
      : '$cardsGrantedCount of ${_profiles.length} profiles enabled';
  String get cardsDetail => cardsUncheckedCount > 0
      ? '$cardsUncheckedCount unchecked. Refresh to check permissions.'
      : 'Ask default to set up the remaining profiles.';
  WingCardsChatRequest? get allCardsRequest {
    if (_disposed ||
        _busy ||
        _error != null ||
        _reviewRelease != null ||
        !_profiles.any(
          (row) => row.profile.name == 'default' && row.error == null,
        )) {
      return null;
    }
    final missing = _profiles
        .where((row) => row.error == null && row.cardsGranted == false)
        .map((row) => row.profile.name)
        .toList();
    if (missing.isEmpty) return null;
    return (
      owner: server.profile('default').scope,
      prompt: WingCardsSetup.allProfilesRequest(missing),
    );
  }

  bool canEnableCards(WingPluginProfile row) =>
      !_disposed &&
      !_busy &&
      _reviewRelease == null &&
      _error == null &&
      row.error == null &&
      _profiles.contains(row) &&
      row.cardsError == null &&
      row.cards?.tool?.enabled == false;

  Future<void> enableCards(WingPluginProfile row) async {
    if (!canEnableCards(row)) return;
    final profile = row.profile;
    final owner = server.profile(profile.name);
    _busy = _explicit = true;
    _cardsProfile = profile.label;
    server.retain();
    bool dispatched = false;
    try {
      _notify();
      if (_disposed) return;
      await owner.requireProfile();
      if (_disposed) return;
      final fresh = await _observedProfile(profile, await _read(profile));
      if (_disposed) return;
      final tool = fresh.cards?.tool;
      if (tool == null || tool.enabled) {
        _put(fresh);
        return;
      }
      await owner.gateway.toggleToolset(
        tool.name,
        true,
        platform: tool.platform,
        canDispatch: () => !_disposed,
        onDispatched: () => dispatched = true,
      );
      if (_disposed) return;
      final checked = await _observedProfile(profile, await _read(profile));
      if (_disposed) return;
      if (checked.cards?.tool?.enabled != true) {
        throw const FormatException(
          'Cards toolset enablement was not verified',
        );
      }
      _put(checked);
    } catch (_) {
      _put(
        WingPluginProfile(
          profile: profile,
          plugin: row.plugin,
          observed: row.observed,
          cardsError: dispatched
              ? 'Could not confirm the cards change. Refresh to check this profile.'
              : 'Could not enable interactive cards. Refresh to check this profile.',
        ),
      );
    } finally {
      _cardsProfile = null;
      _busy = _explicit = false;
      _notify();
      server.release();
    }
  }

  String _readError(Object error) => error is FormatException
      ? 'The server returned an invalid plugin response.'
      : administrationError(error);

  Future<void> refresh({bool explicit = true}) async {
    if (_disposed || _busy) return;
    _busy = true;
    _explicit = explicit;
    _releaseVerified = false;
    _reviewRelease = null;
    _reviewProfileName = null;
    _error = null;
    _releaseError = null;
    server.retain();
    try {
      _notify();
      if (_disposed) return;
      await Future.wait([_refreshRelease(), _refreshProfiles()]);
    } finally {
      if (!_disposed) {
        _busy = false;
        _notify();
      }
      server.release();
    }
  }

  Future<void> _refreshRelease() async {
    try {
      final release = await _readRelease();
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

  Future<void> _refreshProfiles() async {
    try {
      final discovery = await server.discover();
      if (_disposed) return;
      final old = {for (final row in _profiles) row.profile.name: row};
      _profiles = [
        for (final profile in discovery.profiles)
          WingPluginProfile(
            profile: profile,
            plugin: old[profile.name]?.plugin,
            observed: old[profile.name]?.observed ?? false,
          ),
      ];
      _notify();
      for (final profile in discovery.profiles) {
        if (_disposed) return;
        try {
          final plugin = await _read(profile);
          if (_disposed) return;
          _put(
            await _observedProfile(
              profile,
              plugin,
              restartRequired: old[profile.name]?.restartRequired ?? false,
              activation: old[profile.name]?.activation,
            ),
          );
        } catch (error) {
          if (_disposed) return;
          _put(
            WingPluginProfile(
              profile: profile,
              plugin: old[profile.name]?.plugin,
              observed: old[profile.name]?.observed ?? false,
              error: _readError(error),
            ),
          );
        }
      }
    } catch (error) {
      if (!_disposed) _error = _readError(error);
    }
    _notify();
  }

  void _put(WingPluginProfile row) {
    if (_disposed) return;
    _profiles = [
      for (final old in _profiles)
        old.profile.name == row.profile.name ? row : old,
    ];
    _notify();
  }

  Future<void> applyToAll({WingPluginRelease? approvedPinnedRelease}) =>
      _applyScope(null, approvedPinnedRelease: approvedPinnedRelease);

  Future<void> _applyScope(
    String? profileName, {
    WingPluginRelease? approvedPinnedRelease,
  }) async {
    if (!_canApplyScope(profileName)) return;
    if (approvedPinnedRelease != null &&
        !identical(_release, approvedPinnedRelease)) {
      _error = 'The release changed. Review the update again.';
      _notify();
      return;
    }
    final target = _release!;
    _busy = true;
    _explicit = true;
    _updating = true;
    _operationProfileName = profileName;
    _activeProfile = profileName == null
        ? null
        : _profiles
              .firstWhere((row) => row.profile.name == profileName)
              .profile
              .label;
    _error = null;
    server.retain();
    try {
      _notify();
      if (_disposed) return;
      final discovery = await server.discover();
      if (_disposed) return;
      final selected = discovery.profiles
          .where(
            (profile) => profileName == null || profile.name == profileName,
          )
          .toList();
      if (profileName != null && selected.isEmpty) {
        throw const AdministrationFailure(
          'This profile is no longer available. Refresh to check.',
        );
      }
      final old = {for (final row in _profiles) row.profile.name: row};
      _profiles = [
        for (final profile in discovery.profiles)
          if (profileName != null &&
              profile.name != profileName &&
              old.containsKey(profile.name))
            old[profile.name]!
          else
            WingPluginProfile(
              profile: profile,
              plugin: old[profile.name]?.plugin,
              observed: old[profile.name]?.observed ?? false,
            ),
      ];
      for (final profile in selected) {
        if (_disposed) return;
        _activeProfile = profile.label;
        _notify();
        if (_disposed) return;
        await _apply(profile, target, identical(target, approvedPinnedRelease));
      }
    } catch (error) {
      if (!_disposed) _error = _readError(error);
    } finally {
      if (!_disposed) {
        _busy = false;
        _updating = false;
        _activeProfile = null;
        _operationProfileName = null;
        _notify();
      }
      server.release();
    }
  }

  Future<void> _apply(
    HermesProfile profile,
    WingPluginRelease target,
    bool replacePinned,
  ) async {
    final owner = server.profile(profile.name);
    ProfilePlugin? current;
    var observed = false, dispatched = false, acknowledged = false;
    var changed = false, restart = false, readingBack = false;
    final activationGuidance = <String>{};
    WingPluginActivation? lastActivation;
    try {
      // Re-read after every previous profile: installations can be shared.
      current = await _read(profile);
      observed = true;
      if (_disposed) return;
      _put(
        WingPluginProfile(profile: profile, plugin: current, observed: true),
      );
      if (_disposed) return;
      if (current == null || target.needsUpdate(current)) {
        await owner.requireProfile();
        if (_disposed) return;
        final pinned = current?.pinnedSha?.isNotEmpty == true;
        if (pinned && !replacePinned) {
          throw const AdministrationFailure(
            'This Wing version is pinned. Refresh, then choose Install or update to review its replacement.',
          );
        }
        final installing = current == null || pinned;
        final response = installing
            ? await owner.gateway.installPlugin(
                WingPluginRelease.repository,
                ref: target.commitSha,
                replaceExisting: pinned,
                canDispatch: () => !_disposed,
                onDispatched: () => dispatched = true,
              )
            : await owner.gateway.updatePlugin(
                current.key,
                canDispatch: () => !_disposed,
                onDispatched: () => dispatched = true,
              );
        if (_disposed) return;
        if (response['ok'] == false) {
          final details = response['delta_lines'] is List
              ? (response['delta_lines'] as List).whereType<String>().join('\n')
              : '';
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
      if (!current.enabled) {
        await owner.requireProfile();
        if (_disposed) return;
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
        // Changed enablement runs a fresh activation for both processes.
        // Only an explicit unchanged receipt leaves the earlier observation valid.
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
        ),
      );
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_restartCheckGeneration;
    server.release();
    if (_notifications == 0) super.dispose();
  }
}
