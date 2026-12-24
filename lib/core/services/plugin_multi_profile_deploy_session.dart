import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/hermes_profile.dart';
import '../models/plugin_multi_profile_deploy.dart';
import '../models/profile_plugins.dart';
import '../models/wing_plugin.dart';
import 'administration_repository.dart';
import 'profile_plugins_session.dart';
import 'wing_plugin_releases.dart';

/// Single owner for discovering every profile's installation status for one
/// [PluginDeployTarget] on a server and sequentially deploying/syncing that
/// plugin across user-selected profiles using stock per-profile Hermes RPCs.
class PluginMultiProfileDeploySession extends ChangeNotifier {
  PluginMultiProfileDeploySession({
    required this._server,
    required PluginDeployTarget target,
    required this._currentProfileName,
    this._currentProfileSession,
    Future<WingPluginRelease> Function({bool forceRefresh})? readWingRelease,
    Map<String, String>? capabilityConsent,
    this.inspectedCapabilities,
  }) : _readWingRelease = readWingRelease ?? readWingPluginRelease,
       _capabilityConsent = capabilityConsent == null
           ? null
           : Map<String, String>.unmodifiable(capabilityConsent),
       _state = PluginMultiProfileDeployState(
         target: target,
         loadingInventory: true,
         inventoryError: null,
         profiles: const [],
         deploying: false,
         cancelling: false,
         activeProfileName: null,
         completedCount: 0,
         totalSelectedCount: 0,
         hasFinishedRun: false,
       );

  /// Creates a server-wide deploy session from an existing captured
  /// [ProfilePluginsSession], keeping [AdministrationRepository] out of views.
  factory PluginMultiProfileDeploySession.fromProfileSession(
    ProfilePluginsSession session,
    PluginDeployTarget target, {
    Map<String, String>? capabilityConsent,
    PluginCapabilityDisclosure? inspectedCapabilities,
  }) => PluginMultiProfileDeploySession(
    server: session.profile.server,
    target: target,
    currentProfileName: session.profileName,
    currentProfileSession: session,
    readWingRelease: session.readWingRelease,
    capabilityConsent: capabilityConsent,
    inspectedCapabilities: inspectedCapabilities,
  );

  static const int _inventoryConcurrency = 3;

  final AdministrationRepository _server;
  final String _currentProfileName;
  final ProfilePluginsSession? _currentProfileSession;
  final Future<WingPluginRelease> Function({bool forceRefresh}) _readWingRelease;
  final Map<String, String>? _capabilityConsent;
  final PluginCapabilityDisclosure? inspectedCapabilities;
  final Map<String, PluginRemoteProfileRefusal> _remoteProfileRefusals = {};

  PluginMultiProfileDeployState _state;
  PluginMultiProfileDeployState get state => _state;
  Map<String, String>? get capabilityConsent => _capabilityConsent;
  Map<String, PluginRemoteProfileRefusal> get remoteProfileRefusals =>
      Map.unmodifiable(_remoteProfileRefusals);

  String get connectionId => _server.connectionId;
  String get connectionLabel => _server.connectionLabel;
  String get currentProfileName => _currentProfileName;
  bool get isDisposed => _disposed;

  WorkspaceScope scopeForProfile(String profileName) =>
      _server.profile(profileName).scope;

  /// Prepared chat request to approve `conversation.cards` for one profile.
  WingCardsChatRequest singleCardsRequest(String profileName) => (
    owner: scopeForProfile(profileName),
    prompt: WingCardsSetup.permissionRequest(profileName),
  );

  /// Prepared chat request in `default` covering all profiles that need
  /// `conversation.cards` approval after a batch finishes. Available only when
  /// two or more profiles need approval, the batch is settled, and a reachable
  /// `default` profile exists on the server.
  WingCardsChatRequest? get batchCardsRequest {
    if (_disposed ||
        _state.deploying ||
        !_state.target.isWingCompanion ||
        _state.activeMode != PluginMultiProfileMode.deploy) {
      return null;
    }
    final missing = _state.needsCardsProfiles;
    if (missing.length < 2) return null;
    final defaultRow = _state.profiles
        .where(
          (row) =>
              (row.profile.isDefault || row.profile.name == 'default') &&
              row.inventoryError == null,
        )
        .firstOrNull;
    if (defaultRow == null) return null;
    return (
      owner: scopeForProfile(defaultRow.profile.name),
      prompt: WingCardsSetup.multiProfilePermissionRequest([
        for (final row in missing) row.profile.name,
      ]),
    );
  }

  int _generation = 0;
  bool _disposed = false;
  bool _cancelRequested = false;
  Completer<bool>? _pendingReviewCompleter;

  /// Resolves the currently paused security-scan or capability-consent review.
  void resolvePendingReview(bool approved) {
    final completer = _pendingReviewCompleter;
    if (completer == null || completer.isCompleted) return;
    _pendingReviewCompleter = null;
    completer.complete(approved);
  }

  void _publish(PluginMultiProfileDeployState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  /// Clears per-profile run badges without reloading inventory (for example
  /// when switching between Install/sync and Remove modes).
  void resetRunResults() {
    if (_disposed || _state.deploying) return;
    _remoteProfileRefusals.clear();
    _publish(
      PluginMultiProfileDeployState(
        target: _state.target,
        loadingInventory: _state.loadingInventory,
        inventoryError: _state.inventoryError,
        profiles: [
          for (final row in _state.profiles)
            row.copyWith(
              phase: ProfileDeployPhase.idle,
              clearOutcomeSummary: true,
              needsRestart: false,
              needsCardsReapproval: false,
              clearedMemoryProvider: false,
            ),
        ],
        deploying: false,
        cancelling: false,
        activeProfileName: null,
        completedCount: 0,
        totalSelectedCount: 0,
        hasFinishedRun: false,
        wingCatalogVersion: _state.wingCatalogVersion,
        wingGithubVersion: _state.wingGithubVersion,
      ),
    );
  }

  /// Switches the target Wing update channel before a batch runs.
  void selectWingChannel(WingPluginChannel channel) {
    if (_disposed ||
        !_state.canChangeChannel ||
        channel == WingPluginChannel.pinned ||
        _state.target.effectiveWingChannel == channel) {
      return;
    }
    _publish(
      PluginMultiProfileDeployState(
        target: _state.target.withWingChannel(channel),
        loadingInventory: _state.loadingInventory,
        inventoryError: _state.inventoryError,
        profiles: [
          for (final row in _state.profiles)
            row.copyWith(
              phase: ProfileDeployPhase.idle,
              clearOutcomeSummary: true,
              needsRestart: false,
              needsCardsReapproval: false,
            ),
        ],
        deploying: false,
        cancelling: false,
        activeProfileName: null,
        completedCount: 0,
        totalSelectedCount: 0,
        hasFinishedRun: false,
        wingCatalogVersion: _state.wingCatalogVersion,
        wingGithubVersion: _state.wingGithubVersion,
      ),
    );
  }

  /// Discovers all canonical profiles on the server and reads each profile's
  /// plugin inventory in bounded parallel batches.
  Future<void> load({bool forceRefresh = false}) async {
    if (_disposed || _state.deploying) return;
    _remoteProfileRefusals.clear();
    final generation = ++_generation;
    _server.retain();
    try {
      _publish(
        PluginMultiProfileDeployState(
          target: _state.target,
          loadingInventory: true,
          inventoryError: null,
          profiles: [
            for (final row in _state.profiles)
              row.copyWith(
                loading: true,
                clearInventoryError: true,
                phase: ProfileDeployPhase.idle,
                clearOutcomeSummary: true,
                needsRestart: false,
                needsCardsReapproval: false,
              ),
          ],
          deploying: false,
          cancelling: false,
          activeProfileName: null,
          completedCount: 0,
          totalSelectedCount: 0,
          hasFinishedRun: false,
          wingCatalogVersion: _state.wingCatalogVersion,
          wingGithubVersion: _state.wingGithubVersion,
        ),
      );

      final discovery = await _server.discover();
      if (_disposed || generation != _generation) return;

      final ordered = List<HermesProfile>.from(discovery.profiles)
        ..sort((a, b) {
          if (a.name == _currentProfileName && b.name != _currentProfileName) {
            return -1;
          }
          if (b.name == _currentProfileName && a.name != _currentProfileName) {
            return 1;
          }
          return HermesProfile.compareForDisplay(a, b);
        });

      var rows = [
        for (final profile in ordered)
          ProfilePluginDeployStatus(
            profile: profile,
            isCurrent: profile.name == _currentProfileName,
            loading: true,
          ),
      ];
      _publish(
        PluginMultiProfileDeployState(
          target: _state.target,
          loadingInventory: true,
          inventoryError: null,
          profiles: rows,
          deploying: false,
          cancelling: false,
          activeProfileName: null,
          completedCount: 0,
          totalSelectedCount: 0,
          hasFinishedRun: false,
          wingCatalogVersion: _state.wingCatalogVersion,
          wingGithubVersion: _state.wingGithubVersion,
        ),
      );

      if (_state.target.isWingCompanion) {
        unawaited(_loadWingVersions(generation, forceRefresh: forceRefresh));
      }

      // Read per-profile inventories with bounded concurrency.
      var cursor = 0;
      Future<void> worker() async {
        while (true) {
          if (_disposed || generation != _generation) return;
          final index = cursor++;
          if (index >= ordered.length) return;
          final profile = ordered[index];
          final result = await _inspectProfileInventory(
            profile,
            forceRefresh: forceRefresh,
          );
          if (_disposed || generation != _generation) return;
          rows = [
            for (var i = 0; i < rows.length; i++)
              i == index ? result : rows[i],
          ];
          _publish(
            PluginMultiProfileDeployState(
              target: _state.target,
              loadingInventory: rows.any((r) => r.loading),
              inventoryError: null,
              profiles: rows,
              deploying: false,
              cancelling: false,
              activeProfileName: null,
              completedCount: 0,
              totalSelectedCount: 0,
              hasFinishedRun: false,
              wingCatalogVersion: _state.wingCatalogVersion,
              wingGithubVersion: _state.wingGithubVersion,
            ),
          );
        }
      }

      final workerCount = ordered.length < _inventoryConcurrency
          ? ordered.length
          : _inventoryConcurrency;
      if (workerCount > 0) {
        await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
      }
      if (_disposed || generation != _generation) return;
      _publish(
        PluginMultiProfileDeployState(
          target: _state.target,
          loadingInventory: false,
          inventoryError: null,
          profiles: rows,
          deploying: false,
          cancelling: false,
          activeProfileName: null,
          completedCount: 0,
          totalSelectedCount: 0,
          hasFinishedRun: false,
          wingCatalogVersion: _state.wingCatalogVersion,
          wingGithubVersion: _state.wingGithubVersion,
        ),
      );
    } catch (_) {
      if (_disposed || generation != _generation) return;
      _publish(
        PluginMultiProfileDeployState(
          target: _state.target,
          loadingInventory: false,
          inventoryError:
              'Could not load profiles from ${_server.connectionLabel}. Check the connection and retry.',
          profiles: _state.profiles,
          deploying: false,
          cancelling: false,
          activeProfileName: null,
          completedCount: 0,
          totalSelectedCount: 0,
          hasFinishedRun: false,
          wingCatalogVersion: _state.wingCatalogVersion,
          wingGithubVersion: _state.wingGithubVersion,
        ),
      );
    } finally {
      _server.release();
    }
  }

  Future<void> _loadWingVersions(
    int generation, {
    required bool forceRefresh,
  }) async {
    String? catalogVersion = _state.wingCatalogVersion;
    String? githubVersion = _state.wingGithubVersion;

    final current = _currentProfileSession;
    if (current != null) {
      final cachedCatalog = current.state.catalog
          .where((e) => e.name == 'wing')
          .map((e) => e.version)
          .where((v) => v.isNotEmpty)
          .firstOrNull;
      if (cachedCatalog != null) catalogVersion = cachedCatalog;
      if (current.state.wingGithubVersion != null) {
        githubVersion = current.state.wingGithubVersion;
      }
    }

    try {
      final release = await _readWingRelease(forceRefresh: forceRefresh);
      if (!_disposed && generation == _generation) {
        githubVersion = release.version.value;
      }
    } catch (_) {
      // GitHub version badge is optional metadata; keep going silently.
    }

    if (catalogVersion == null && current != null) {
      try {
        await current.loadCatalog(forceRefresh: forceRefresh);
        if (!_disposed && generation == _generation) {
          catalogVersion = current.state.catalog
              .where((e) => e.name == 'wing')
              .map((e) => e.version)
              .where((v) => v.isNotEmpty)
              .firstOrNull;
        }
      } catch (_) {}
    }

    if (_disposed || generation != _generation) return;
    _publish(
      PluginMultiProfileDeployState(
        target: _state.target,
        loadingInventory: _state.loadingInventory,
        inventoryError: _state.inventoryError,
        profiles: _state.profiles,
        deploying: _state.deploying,
        cancelling: _state.cancelling,
        activeProfileName: _state.activeProfileName,
        completedCount: _state.completedCount,
        totalSelectedCount: _state.totalSelectedCount,
        hasFinishedRun: _state.hasFinishedRun,
        wingCatalogVersion: catalogVersion,
        wingGithubVersion: githubVersion,
      ),
    );
  }

  Future<ProfilePluginDeployStatus> _inspectProfileInventory(
    HermesProfile profile, {
    required bool forceRefresh,
  }) async {
    final current = _currentProfileSession;
    if (!forceRefresh &&
        current != null &&
        profile.name == _currentProfileName &&
        current.state.hasObservation &&
        current.state.error == null) {
      final matched = _state.target.matchIn(current.state.rows);
      return ProfilePluginDeployStatus(
        profile: profile,
        isCurrent: true,
        loading: false,
        installed: matched,
      );
    }

    final session = ProfilePluginsSession(
      _server.profile(profile.name),
      readWingRelease: _readWingRelease,
    );
    try {
      await session.refresh();
      final s = session.state;
      if (s.error != null && !s.hasObservation) {
        return ProfilePluginDeployStatus(
          profile: profile,
          isCurrent: profile.name == _currentProfileName,
          loading: false,
          inventoryError: 'Could not read plugins',
        );
      }
      return ProfilePluginDeployStatus(
        profile: profile,
        isCurrent: profile.name == _currentProfileName,
        loading: false,
        installed: _state.target.matchIn(s.rows),
      );
    } finally {
      session.dispose();
    }
  }

  /// Requests stopping the active batch after the in-flight profile settles.
  void cancelRemaining() {
    if (_disposed || !_state.deploying || _cancelRequested) return;
    _cancelRequested = true;
    _publish(
      PluginMultiProfileDeployState(
        target: _state.target,
        loadingInventory: _state.loadingInventory,
        inventoryError: _state.inventoryError,
        profiles: _state.profiles,
        deploying: true,
        cancelling: true,
        activeProfileName: _state.activeProfileName,
        completedCount: _state.completedCount,
        totalSelectedCount: _state.totalSelectedCount,
        hasFinishedRun: false,
        activeMode: _state.activeMode,
        pendingReview: _state.pendingReview,
        wingCatalogVersion: _state.wingCatalogVersion,
        wingGithubVersion: _state.wingGithubVersion,
      ),
    );
  }

  /// Sequentially deploys or syncs [target] across [selectedProfileNames].
  ///
  /// When Hermes blocks an install or update on a caution security scan or
  /// widened-capability review, either invokes [onReview] or publishes
  /// [PluginMultiProfileDeployState.pendingReview] and awaits
  /// [resolvePendingReview] so background runs can pause cleanly while the
  /// user is on another screen. Approving a caution scan applies to remaining
  /// profiles in this same batch; declining skips remaining unstarted profiles
  /// for the same source.
  Future<void> deploy(
    Set<String> selectedProfileNames, {
    Future<bool> Function(ProfilePluginDeployReview review)? onReview,
  }) async {
    if (_disposed || _state.deploying || _state.loadingInventory) return;
    final target = _state.target;
    final queue = [
      for (final row in _state.profiles)
        if (selectedProfileNames.contains(row.profile.name) &&
            row.inventoryError == null)
          row.profile.name,
    ];
    if (queue.isEmpty) return;

    final generation = ++_generation;
    _cancelRequested = false;
    var approvedCautionForBatch = false;
    var approvedCapabilitiesForBatch = false;
    var completed = 0;

    var rows = [
      for (final row in _state.profiles)
        queue.contains(row.profile.name)
            ? row.copyWith(
                phase: ProfileDeployPhase.queued,
                clearOutcomeSummary: true,
                needsRestart: false,
                needsCardsReapproval: false,
              )
            : row.copyWith(
                phase: ProfileDeployPhase.idle,
                clearOutcomeSummary: true,
                needsRestart: false,
                needsCardsReapproval: false,
              ),
    ];

    void publishProgress({
      required bool deploying,
      String? activeProfileName,
      bool hasFinishedRun = false,
      ProfilePluginDeployReview? pendingReview,
    }) {
      _publish(
        PluginMultiProfileDeployState(
          target: target,
          loadingInventory: false,
          inventoryError: null,
          profiles: rows,
          deploying: deploying,
          cancelling: deploying && _cancelRequested,
          activeProfileName: activeProfileName,
          completedCount: completed,
          totalSelectedCount: queue.length,
          hasFinishedRun: hasFinishedRun,
          activeMode: PluginMultiProfileMode.deploy,
          pendingReview: pendingReview,
          wingCatalogVersion: _state.wingCatalogVersion,
          wingGithubVersion: _state.wingGithubVersion,
        ),
      );
    }

    void updateRow(
      String profileName,
      ProfilePluginDeployStatus Function(ProfilePluginDeployStatus) transform,
    ) {
      rows = [
        for (final row in rows)
          row.profile.name == profileName ? transform(row) : row,
      ];
    }

    _server.retain();
    try {
      publishProgress(deploying: true, activeProfileName: queue.first);

      var stopBatchReason = '';
      for (final profileName in queue) {
        if (_disposed || generation != _generation) return;
        if (_cancelRequested || stopBatchReason.isNotEmpty) {
          final reason = stopBatchReason.isNotEmpty
              ? stopBatchReason
              : 'Cancelled before dispatch';
          updateRow(
            profileName,
            (row) => row.copyWith(
              phase: ProfileDeployPhase.skipped,
              outcomeSummary: reason,
            ),
          );
          completed++;
          publishProgress(deploying: true, activeProfileName: null);
          continue;
        }

        final currentRow = rows.firstWhere(
          (r) => r.profile.name == profileName,
        );
        updateRow(
          profileName,
          (row) => row.copyWith(
            phase: ProfileDeployPhase.running,
            outcomeSummary: target.isWingCompanion && row.isInstalled
                ? 'Switching to ${target.effectiveWingChannel.label}…'
                : row.isInstalled
                ? 'Updating ${target.displayName}…'
                : 'Installing ${target.displayName}…',
          ),
        );
        publishProgress(deploying: true, activeProfileName: profileName);

        final session = ProfilePluginsSession(
          _server.profile(profileName),
          readWingRelease: _readWingRelease,
        );
        try {
          await session.refresh();
          if (_disposed || generation != _generation) return;
          if (session.state.error != null && !session.state.hasObservation) {
            updateRow(
              profileName,
              (row) => row.copyWith(
                phase: ProfileDeployPhase.failed,
                outcomeSummary:
                    session.state.error ?? 'Could not reach this profile.',
              ),
            );
            completed++;
            publishProgress(deploying: true, activeProfileName: profileName);
            continue;
          }

          final existing = target.matchIn(session.state.rows);
          final deployResult = await _deployOneProfile(
            session: session,
            profile: currentRow.profile,
            existing: existing,
            target: target,
            approvedCaution: approvedCautionForBatch,
            approvedCapabilities: approvedCapabilitiesForBatch,
            onRequestReview: (review) async {
              updateRow(
                profileName,
                (row) => row.copyWith(
                  phase: ProfileDeployPhase.awaitingReview,
                  outcomeSummary: 'Waiting for your confirmation',
                ),
              );
              publishProgress(
                deploying: true,
                activeProfileName: profileName,
                pendingReview: onReview == null ? review : null,
              );
              final bool approved;
              if (onReview != null) {
                approved = await onReview(review);
              } else {
                final completer = Completer<bool>();
                _pendingReviewCompleter = completer;
                approved = await completer.future;
                if (identical(_pendingReviewCompleter, completer)) {
                  _pendingReviewCompleter = null;
                }
              }
              if (!_disposed &&
                  generation == _generation &&
                  review.canForceScan) {
                updateRow(
                  profileName,
                  (row) => row.copyWith(
                    phase: ProfileDeployPhase.running,
                    outcomeSummary: approved
                        ? (review.isInstall
                              ? 'Applying approved install…'
                              : 'Applying approved update…')
                        : 'Skipped after review',
                  ),
                );
                publishProgress(
                  deploying: true,
                  activeProfileName: profileName,
                );
              }
              return approved;
            },
          );
          if (_disposed || generation != _generation) return;

          if (deployResult.approvedCaution) {
            approvedCautionForBatch = true;
          }
          if (deployResult.approvedCapabilities) {
            approvedCapabilitiesForBatch = true;
          }
          if (deployResult.declinedScanReview) {
            stopBatchReason = deployResult.phase == ProfileDeployPhase.blocked
                ? 'Skipped · Blocked by security scan'
                : 'Skipped after security-scan review';
          }

          final refreshedRow = target.matchIn(session.state.rows);
          updateRow(
            profileName,
            (row) => row.copyWith(
              installed: refreshedRow ?? row.installed,
              phase: deployResult.phase,
              outcomeSummary: deployResult.summary,
              needsRestart: deployResult.needsRestart,
              needsCardsReapproval: deployResult.needsCardsReapproval,
            ),
          );

          // Keep the caller's live current-profile session synchronized.
          if (profileName == _currentProfileName &&
              deployResult.phase == ProfileDeployPhase.succeeded) {
            final callerSession = _currentProfileSession;
            if (callerSession != null) {
              unawaited(_syncCallerSession(callerSession, target));
            }
          }
        } finally {
          session.dispose();
        }

        completed++;
        publishProgress(deploying: true, activeProfileName: profileName);
      }

      if (_disposed || generation != _generation) return;
      publishProgress(
        deploying: false,
        activeProfileName: null,
        hasFinishedRun: true,
      );
    } finally {
      _server.release();
    }
  }

  /// Sequentially uninstalls [target] from each user-installed profile in
  /// [selectedProfileNames]. Bundled plugins and profiles without the plugin
  /// are skipped truthfully; errors on one profile never abort remaining ones.
  /// Pass [force] true only after the user explicitly confirms overriding a
  /// remote-profile refusal.
  Future<void> remove(
    Set<String> selectedProfileNames, {
    bool force = false,
  }) async {
    if (_disposed || _state.deploying || _state.loadingInventory) return;
    final target = _state.target;
    final queue = [
      for (final row in _state.profiles)
        if (selectedProfileNames.contains(row.profile.name) && row.isRemovable)
          row.profile.name,
    ];
    if (queue.isEmpty) return;
    for (final name in queue) {
      _remoteProfileRefusals.remove(name);
    }

    final generation = ++_generation;
    _cancelRequested = false;
    var completed = 0;

    var rows = [
      for (final row in _state.profiles)
        queue.contains(row.profile.name)
            ? row.copyWith(
                phase: ProfileDeployPhase.queued,
                clearOutcomeSummary: true,
                needsRestart: false,
                needsCardsReapproval: false,
                clearedMemoryProvider: false,
              )
            : row.copyWith(
                phase: ProfileDeployPhase.idle,
                clearOutcomeSummary: true,
                needsRestart: false,
                needsCardsReapproval: false,
                clearedMemoryProvider: false,
              ),
    ];

    void publishProgress({
      required bool deploying,
      String? activeProfileName,
      bool hasFinishedRun = false,
    }) {
      _publish(
        PluginMultiProfileDeployState(
          target: target,
          loadingInventory: false,
          inventoryError: null,
          profiles: rows,
          deploying: deploying,
          cancelling: deploying && _cancelRequested,
          activeProfileName: activeProfileName,
          completedCount: completed,
          totalSelectedCount: queue.length,
          hasFinishedRun: hasFinishedRun,
          activeMode: PluginMultiProfileMode.remove,
          wingCatalogVersion: _state.wingCatalogVersion,
          wingGithubVersion: _state.wingGithubVersion,
        ),
      );
    }

    void updateRow(
      String profileName,
      ProfilePluginDeployStatus Function(ProfilePluginDeployStatus) transform,
    ) {
      rows = [
        for (final row in rows)
          row.profile.name == profileName ? transform(row) : row,
      ];
    }

    _server.retain();
    try {
      publishProgress(deploying: true, activeProfileName: queue.first);

      for (final profileName in queue) {
        if (_disposed || generation != _generation) return;
        if (_cancelRequested) {
          updateRow(
            profileName,
            (row) => row.copyWith(
              phase: ProfileDeployPhase.skipped,
              outcomeSummary: 'Cancelled before dispatch',
            ),
          );
          completed++;
          publishProgress(deploying: true, activeProfileName: null);
          continue;
        }

        updateRow(
          profileName,
          (row) => row.copyWith(
            phase: ProfileDeployPhase.running,
            outcomeSummary: 'Removing ${target.displayName}…',
          ),
        );
        publishProgress(deploying: true, activeProfileName: profileName);

        final session = ProfilePluginsSession(
          _server.profile(profileName),
          readWingRelease: _readWingRelease,
        );
        try {
          await session.refresh();
          if (_disposed || generation != _generation) return;
          if (session.state.error != null && !session.state.hasObservation) {
            updateRow(
              profileName,
              (row) => row.copyWith(
                phase: ProfileDeployPhase.failed,
                outcomeSummary:
                    session.state.error ?? 'Could not reach this profile.',
              ),
            );
            completed++;
            publishProgress(deploying: true, activeProfileName: profileName);
            continue;
          }

          final existing = target.matchIn(session.state.rows);
          if (existing == null) {
            updateRow(
              profileName,
              (row) => row.copyWith(
                clearInstalled: true,
                phase: ProfileDeployPhase.skipped,
                outcomeSummary: 'Already not installed',
              ),
            );
            completed++;
            publishProgress(deploying: true, activeProfileName: profileName);
            continue;
          }
          if (!existing.isUserInstall) {
            updateRow(
              profileName,
              (row) => row.copyWith(
                installed: existing,
                phase: ProfileDeployPhase.skipped,
                outcomeSummary: 'Bundled · cannot be removed',
              ),
            );
            completed++;
            publishProgress(deploying: true, activeProfileName: profileName);
            continue;
          }

          final outcome = await session.removePlugin(existing, force: force);
          if (_disposed || generation != _generation) return;
          if (outcome == null || session.state.error != null) {
            final refusal = session.state.remoteProfileRefusal;
            if (!force && refusal != null) {
              _remoteProfileRefusals[profileName] = refusal;
            }
            updateRow(
              profileName,
              (row) => row.copyWith(
                installed: target.matchIn(session.state.rows) ?? row.installed,
                phase: ProfileDeployPhase.failed,
                outcomeSummary:
                    session.state.error ??
                    'Could not remove ${target.displayName}.',
              ),
            );
          } else {
            updateRow(
              profileName,
              (row) => row.copyWith(
                clearInstalled: true,
                phase: ProfileDeployPhase.succeeded,
                clearedMemoryProvider: outcome.clearedMemoryProvider,
                outcomeSummary: outcome.clearedMemoryProvider
                    ? 'Removed · Active memory provider cleared'
                    : 'Removed',
              ),
            );
            if (profileName == _currentProfileName) {
              final callerSession = _currentProfileSession;
              if (callerSession != null) {
                unawaited(_syncCallerSession(callerSession, target));
              }
            }
          }
        } finally {
          session.dispose();
        }

        completed++;
        publishProgress(deploying: true, activeProfileName: profileName);
      }

      if (_disposed || generation != _generation) return;
      publishProgress(
        deploying: false,
        activeProfileName: null,
        hasFinishedRun: true,
      );
    } finally {
      _server.release();
    }
  }

  Future<void> _syncCallerSession(
    ProfilePluginsSession callerSession,
    PluginDeployTarget target,
  ) async {
    try {
      await callerSession.refresh();
      if (target.isWingCompanion) {
        await callerSession.loadWingCards(forceRefresh: true);
      }
    } catch (_) {
      // Best-effort parent sync; the deploy screen already shows true results.
    }
  }

  Future<_SingleProfileDeployResult> _deployOneProfile({
    required ProfilePluginsSession session,
    required HermesProfile profile,
    required ProfilePlugin? existing,
    required PluginDeployTarget target,
    required bool approvedCaution,
    required bool approvedCapabilities,
    required Future<bool> Function(ProfilePluginDeployReview review)
    onRequestReview,
  }) async {
    if (target.isWingCompanion) {
      return _deployWingToProfile(
        session: session,
        profile: profile,
        existing: existing,
        channel: target.effectiveWingChannel,
        approvedCaution: approvedCaution,
        onRequestReview: onRequestReview,
      );
    }

    // Non-Wing plugin:
    // 1. Not installed -> installPlugin (with caution review loop)
    if (existing == null) {
      return _installNonWingToProfile(
        session: session,
        profile: profile,
        target: target,
        approvedCaution: approvedCaution,
        onRequestReview: onRequestReview,
      );
    }

    // 2. Installed & disabled with no update -> enable in place
    if (!existing.enabled && existing.updateAvailable != true) {
      await session.toggle(existing, true);
      if (session.state.error != null) {
        return _SingleProfileDeployResult(
          phase: ProfileDeployPhase.failed,
          summary: session.state.error!,
        );
      }
      final restartRequired =
          session.state.acknowledgement?.restartRequired == true;
      return _SingleProfileDeployResult(
        phase: ProfileDeployPhase.succeeded,
        summary: restartRequired
            ? 'Enabled · Restart Hermes to apply'
            : existing.version.isNotEmpty
            ? 'Enabled v${existing.version}'
            : 'Enabled',
        needsRestart: restartRequired,
      );
    }

    // 3. Installed & update available (or user explicitly requested sync) -> updatePlugin
    var acceptCaps = approvedCapabilities;
    var forceScan = approvedCaution;
    var learnedCaution = false;
    var learnedCaps = false;

    for (var attempt = 0; attempt < 3; attempt++) {
      final outcome = await session.updatePlugin(
        existing,
        acceptCapabilities: acceptCaps,
        force: forceScan,
      );
      if (outcome == null || session.state.error != null) {
        return _SingleProfileDeployResult(
          phase: ProfileDeployPhase.failed,
          summary:
              session.state.error ?? 'Could not update ${target.displayName}.',
          approvedCaution: learnedCaution,
          approvedCapabilities: learnedCaps,
        );
      }
      if (outcome.kind == PluginSingleUpdateKind.consentRequired) {
        final detailText = outcome.deltaLines.isNotEmpty
            ? outcome.deltaLines.join('\n')
            : (outcome.error?.isNotEmpty == true
                  ? outcome.error!
                  : 'This update adds new capabilities. Confirm to continue.');
        final approved = await onRequestReview(
          ProfilePluginDeployReview.capabilityConsent(
            profileName: profile.name,
            profileLabel: profile.label,
            pluginName: outcome.name,
            detail: detailText,
          ),
        );
        if (!approved) {
          return const _SingleProfileDeployResult(
            phase: ProfileDeployPhase.skipped,
            summary: 'Skipped · New capabilities not approved',
          );
        }
        acceptCaps = true;
        learnedCaps = true;
        continue;
      }
      if (outcome.kind == PluginSingleUpdateKind.scanBlocked) {
        final blocked = await _resolveScanBlock(
          profile: profile,
          pluginName: outcome.name,
          scanVerdict: outcome.scanVerdict,
          scanFindings: outcome.scanFindings,
          canForceScan: outcome.canForceScan,
          isInstall: false,
          alreadyForced: forceScan,
          fallbackDetail: outcome.error,
          onRequestReview: onRequestReview,
        );
        if (blocked != null) return blocked;
        forceScan = true;
        learnedCaution = true;
        continue;
      }

      // Ensure enabled if it was previously disabled.
      final refreshed = target.matchIn(session.state.rows);
      var needsRestart = outcome.activation?.needsRestart == true;
      if (refreshed != null && !refreshed.enabled) {
        await session.toggle(refreshed, true);
        if (session.state.error != null) {
          return _SingleProfileDeployResult(
            phase: ProfileDeployPhase.failed,
            summary: session.state.error!,
            approvedCaution: learnedCaution,
            approvedCapabilities: learnedCaps,
          );
        }
        needsRestart =
            needsRestart ||
            session.state.acknowledgement?.restartRequired == true;
      }
      final ver = (refreshed?.version.isNotEmpty ?? false)
          ? ' v${refreshed!.version}'
          : '';
      return _SingleProfileDeployResult(
        phase: ProfileDeployPhase.succeeded,
        summary: outcome.kind == PluginSingleUpdateKind.unchanged
            ? 'Already current$ver'
            : needsRestart
            ? 'Updated$ver · Needs restart'
            : 'Updated$ver',
        needsRestart: needsRestart,
        approvedCaution: learnedCaution,
        approvedCapabilities: learnedCaps,
      );
    }

    return const _SingleProfileDeployResult(
      phase: ProfileDeployPhase.failed,
      summary: 'Update did not complete.',
    );
  }

  Future<_SingleProfileDeployResult> _installNonWingToProfile({
    required ProfilePluginsSession session,
    required HermesProfile profile,
    required PluginDeployTarget target,
    required bool approvedCaution,
    required Future<bool> Function(ProfilePluginDeployReview review)
    onRequestReview,
  }) async {
    var force = approvedCaution;
    var learnedCaution = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      final outcome = await session.installPlugin(
        catalogName: target.catalogName,
        repo: target.repo,
        displayName: target.displayName,
        inspectedSha: target.inspectedSha,
        capabilityConsent: _capabilityConsent,
        enable: true,
        force: force,
      );
      if (outcome == null || session.state.error != null) {
        return _SingleProfileDeployResult(
          phase: ProfileDeployPhase.failed,
          summary:
              session.state.error ?? 'Could not install ${target.displayName}.',
          approvedCaution: learnedCaution,
        );
      }
      if (outcome.isScanBlocked) {
        final blocked = await _resolveScanBlock(
          profile: profile,
          pluginName: outcome.pluginName,
          scanVerdict: outcome.scanVerdict,
          scanFindings: outcome.scanFindings,
          canForceScan: outcome.canForceScan,
          isInstall: true,
          alreadyForced: force,
          fallbackDetail: outcome.error,
          onRequestReview: onRequestReview,
        );
        if (blocked != null) return blocked;
        force = true;
        learnedCaution = true;
        continue;
      }

      final refreshed = target.matchIn(session.state.rows);
      final ver = (refreshed?.version.isNotEmpty ?? false)
          ? ' v${refreshed!.version}'
          : '';
      final needsRestart = outcome.activation?.needsRestart == true;
      return _SingleProfileDeployResult(
        phase: ProfileDeployPhase.succeeded,
        summary: needsRestart
            ? 'Installed$ver · Needs restart'
            : 'Installed$ver',
        needsRestart: needsRestart,
        approvedCaution: learnedCaution,
      );
    }
    return const _SingleProfileDeployResult(
      phase: ProfileDeployPhase.failed,
      summary: 'Install did not complete.',
    );
  }

  Future<_SingleProfileDeployResult> _deployWingToProfile({
    required ProfilePluginsSession session,
    required HermesProfile profile,
    required ProfilePlugin? existing,
    required WingPluginChannel channel,
    required bool approvedCaution,
    required Future<bool> Function(ProfilePluginDeployReview review)
    onRequestReview,
  }) async {
    if (existing != null && existing.isUserInstall) {
      final outcome = await session.switchWingChannel(channel, enable: true);
      if (outcome == null || session.state.error != null) {
        return _SingleProfileDeployResult(
          phase: ProfileDeployPhase.failed,
          summary:
              session.state.error ??
              'Could not switch Wing Companion to ${channel.label}.',
        );
      }
      if (outcome.isScanBlocked) {
        return (await _resolveScanBlock(
          profile: profile,
          pluginName: outcome.pluginName,
          scanVerdict: outcome.scanVerdict,
          scanFindings: outcome.scanFindings,
          canForceScan: outcome.canForceScan,
          isInstall: true,
          alreadyForced: true,
          fallbackDetail: outcome.error,
          onRequestReview: onRequestReview,
        ))!;
      }
      final refreshed = session.state.rows
          .where((r) => r.isWingCompanion)
          .firstOrNull;
      final ver = (refreshed?.version.isNotEmpty ?? false)
          ? ' v${refreshed!.version}'
          : '';
      final needsCards =
          channel == WingPluginChannel.githubMain &&
          session.state.wingCards?.granted == false;
      final needsRestart = outcome.activation?.needsRestart == true;
      final actionWord = existing.wingChannel != channel
          ? 'Switched to ${channel.label}$ver'
          : 'Synced ${channel.label}$ver';
      final suffix = needsCards
          ? ' · Re-approve conversation.cards'
          : needsRestart
          ? ' · Needs restart'
          : '';
      return _SingleProfileDeployResult(
        phase: ProfileDeployPhase.succeeded,
        summary: '$actionWord$suffix',
        needsRestart: needsRestart,
        needsCardsReapproval: needsCards,
      );
    }

    // Fresh Wing install on this profile.
    var force = approvedCaution;
    var learnedCaution = false;
    for (var attempt = 0; attempt < 2; attempt++) {
      final outcome = await session.installPlugin(
        catalogName: channel == WingPluginChannel.catalog ? 'wing' : null,
        repo: channel == WingPluginChannel.githubMain
            ? WingPluginRelease.repository
            : null,
        displayName: 'Wing Companion',
        enable: true,
        force: force,
      );
      if (outcome == null || session.state.error != null) {
        return _SingleProfileDeployResult(
          phase: ProfileDeployPhase.failed,
          summary:
              session.state.error ?? 'Could not install Wing Companion.',
          approvedCaution: learnedCaution,
        );
      }
      if (outcome.isScanBlocked) {
        final blocked = await _resolveScanBlock(
          profile: profile,
          pluginName: outcome.pluginName,
          scanVerdict: outcome.scanVerdict,
          scanFindings: outcome.scanFindings,
          canForceScan: outcome.canForceScan,
          isInstall: true,
          alreadyForced: force,
          fallbackDetail: outcome.error,
          onRequestReview: onRequestReview,
        );
        if (blocked != null) return blocked;
        force = true;
        learnedCaution = true;
        continue;
      }

      await session.loadWingCards(forceRefresh: true);
      final refreshed = session.state.rows
          .where((r) => r.isWingCompanion)
          .firstOrNull;
      final ver = (refreshed?.version.isNotEmpty ?? false)
          ? ' v${refreshed!.version}'
          : '';
      final needsCards = session.state.wingCards?.granted == false;
      final needsRestart = outcome.activation?.needsRestart == true;
      final suffix = needsCards
          ? ' · Approve conversation.cards in chat'
          : needsRestart
          ? ' · Needs restart'
          : '';
      return _SingleProfileDeployResult(
        phase: ProfileDeployPhase.succeeded,
        summary: 'Installed$ver · ${channel.label}$suffix',
        needsRestart: needsRestart,
        needsCardsReapproval: needsCards,
        approvedCaution: learnedCaution,
      );
    }

    return const _SingleProfileDeployResult(
      phase: ProfileDeployPhase.failed,
      summary: 'Wing install did not complete.',
    );
  }

  /// Resolves a security-scan block across install, update, and Wing deploy
  /// paths with one policy: non-forceable verdicts always present their
  /// findings dialog once and halt the remaining batch; forceable `caution`
  /// verdicts prompt once and return `null` when approved for retry.
  Future<_SingleProfileDeployResult?> _resolveScanBlock({
    required HermesProfile profile,
    required String pluginName,
    required String? scanVerdict,
    required List<PluginScanFinding> scanFindings,
    required bool canForceScan,
    required bool isInstall,
    required bool alreadyForced,
    required String? fallbackDetail,
    required Future<bool> Function(ProfilePluginDeployReview review)
    onRequestReview,
  }) async {
    final errorText = fallbackDetail?.trim() ?? '';
    if (!canForceScan) {
      await onRequestReview(
        ProfilePluginDeployReview.scanBlocked(
          profileName: profile.name,
          profileLabel: profile.label,
          pluginName: pluginName,
          scanVerdict: scanVerdict,
          scanFindings: scanFindings,
          canForceScan: false,
          isInstall: isInstall,
          fallbackDetail: fallbackDetail,
        ),
      );
      return _SingleProfileDeployResult(
        phase: ProfileDeployPhase.blocked,
        summary: errorText.isNotEmpty
            ? errorText
            : 'Blocked by security scan (${scanVerdict ?? 'blocked'})',
        declinedScanReview: true,
      );
    }
    if (alreadyForced) {
      return _SingleProfileDeployResult(
        phase: ProfileDeployPhase.blocked,
        summary: errorText.isNotEmpty
            ? errorText
            : 'Blocked by security scan (${scanVerdict ?? 'blocked'})',
      );
    }
    final approved = await onRequestReview(
      ProfilePluginDeployReview.scanBlocked(
        profileName: profile.name,
        profileLabel: profile.label,
        pluginName: pluginName,
        scanVerdict: scanVerdict,
        scanFindings: scanFindings,
        canForceScan: true,
        isInstall: isInstall,
        fallbackDetail: fallbackDetail,
      ),
    );
    if (!approved) {
      return const _SingleProfileDeployResult(
        phase: ProfileDeployPhase.skipped,
        summary: 'Skipped after security-scan review',
        declinedScanReview: true,
      );
    }
    return null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    final pending = _pendingReviewCompleter;
    _pendingReviewCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(false);
    }
    super.dispose();
  }
}

final class _SingleProfileDeployResult {
  const _SingleProfileDeployResult({
    required this.phase,
    required this.summary,
    this.needsRestart = false,
    this.needsCardsReapproval = false,
    this.approvedCaution = false,
    this.approvedCapabilities = false,
    this.declinedScanReview = false,
  });

  final ProfileDeployPhase phase;
  final String summary;
  final bool needsRestart;
  final bool needsCardsReapproval;
  final bool approvedCaution;
  final bool approvedCapabilities;
  final bool declinedScanReview;
}
