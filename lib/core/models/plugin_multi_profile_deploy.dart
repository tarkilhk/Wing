import 'hermes_profile.dart';
import 'profile_plugins.dart';
import 'wing_plugin.dart';

/// Operation mode for the multi-profile plugin management screen.
enum PluginMultiProfileMode { deploy, remove }

/// Initial profile pre-selection rule when opening the multi-profile screen.
enum PluginMultiProfileInitialSelection {
  /// Deploy mode selects profiles needing install/sync; Remove mode selects
  /// only the current profile (if removable).
  smart,

  /// Pre-selects only the current profile (when eligible for the active mode).
  currentProfile,

  /// Pre-selects every eligible profile on the server (all reachable profiles
  /// in Deploy mode, or all user-installed profiles in Remove mode).
  all,
}

/// Immutable description of a plugin source being deployed across profiles.
final class PluginDeployTarget {
  const PluginDeployTarget({
    required this.displayName,
    required this.pluginKey,
    this.catalogName,
    this.repo,
    this.inspectedSha,
    this.isWingCompanion = false,
    this.wingChannel,
  }) : assert(
         !isWingCompanion ||
             wingChannel == null ||
             wingChannel != WingPluginChannel.pinned,
       );

  final String displayName;
  final String pluginKey;
  final String? catalogName;
  final String? repo;
  final String? inspectedSha;
  final bool isWingCompanion;
  final WingPluginChannel? wingChannel;

  WingPluginChannel get effectiveWingChannel =>
      wingChannel ?? WingPluginChannel.catalog;

  bool get hasDeployableSource =>
      isWingCompanion ||
      (catalogName != null && catalogName!.trim().isNotEmpty) ||
      (repo != null && repo!.trim().isNotEmpty);

  String get sourceSummary {
    if (isWingCompanion) {
      return effectiveWingChannel == WingPluginChannel.githubMain
          ? 'GitHub main (tarkilhk/wing-hermes-plugin)'
          : 'Official Hermes catalog (wing)';
    }
    if (catalogName != null && catalogName!.trim().isNotEmpty) {
      return 'Catalog · ${catalogName!.trim()}';
    }
    return repo?.trim() ?? pluginKey;
  }

  PluginDeployTarget withWingChannel(WingPluginChannel channel) {
    assert(isWingCompanion && channel != WingPluginChannel.pinned);
    return PluginDeployTarget(
      displayName: displayName,
      pluginKey: pluginKey,
      catalogName: channel == WingPluginChannel.catalog ? 'wing' : null,
      repo: channel == WingPluginChannel.githubMain
          ? WingPluginRelease.repository
          : null,
      inspectedSha: null,
      isWingCompanion: true,
      wingChannel: channel,
    );
  }

  /// Builds a deploy target for the Wing Companion plugin on [channel].
  factory PluginDeployTarget.wing({
    WingPluginChannel channel = WingPluginChannel.catalog,
    String displayName = 'Wing Companion',
  }) {
    final normalized = channel == WingPluginChannel.pinned
        ? WingPluginChannel.githubMain
        : channel;
    return PluginDeployTarget(
      displayName: displayName,
      pluginKey: 'wing',
      catalogName: normalized == WingPluginChannel.catalog ? 'wing' : null,
      repo: normalized == WingPluginChannel.githubMain
          ? WingPluginRelease.repository
          : null,
      isWingCompanion: true,
      wingChannel: normalized,
    );
  }

  /// Builds a deploy target from an already-installed user plugin if a
  /// repeatable install source (Wing Companion, catalog name, or Git origin)
  /// is known.
  static PluginDeployTarget? fromInstalledPlugin(
    ProfilePlugin plugin, {
    String? originUrl,
  }) {
    if (!plugin.isUserInstall) return null;
    if (plugin.isWingCompanion) {
      return PluginDeployTarget.wing(
        channel: plugin.wingChannel == WingPluginChannel.pinned
            ? WingPluginChannel.githubMain
            : plugin.wingChannel,
        displayName: 'Wing Companion',
      );
    }
    final catalog = plugin.catalogName?.trim();
    final origin = originUrl?.trim();
    if ((catalog == null || catalog.isEmpty) &&
        (origin == null || origin.isEmpty)) {
      return null;
    }
    return PluginDeployTarget(
      displayName: plugin.name,
      pluginKey: plugin.key,
      catalogName: catalog != null && catalog.isNotEmpty ? catalog : null,
      repo: origin != null && origin.isNotEmpty ? origin : null,
    );
  }

  /// Builds a removal-only target for any user-installed plugin, even when no
  /// repeatable catalog or Git install source is recorded.
  factory PluginDeployTarget.forRemoval(ProfilePlugin plugin) =>
      PluginDeployTarget(
        displayName: plugin.isWingCompanion ? 'Wing Companion' : plugin.name,
        pluginKey: plugin.key,
        catalogName: plugin.catalogName,
        isWingCompanion: plugin.isWingCompanion,
        wingChannel: plugin.isWingCompanion
            ? (plugin.wingChannel == WingPluginChannel.pinned
                  ? WingPluginChannel.githubMain
                  : plugin.wingChannel)
            : null,
      );

  /// Finds the matching installed plugin row in [rows] for this target.
  ProfilePlugin? matchIn(Iterable<ProfilePlugin> rows) {
    for (final row in rows) {
      if (isWingCompanion && row.isWingCompanion) return row;
      if (row.key == pluginKey || row.name == pluginKey) return row;
      if (catalogName != null &&
          catalogName!.isNotEmpty &&
          row.catalogName == catalogName) {
        return row;
      }
      if (row.name == displayName) return row;
    }
    return null;
  }
}

/// Lifecycle state of one profile inside a multi-profile deploy batch.
enum ProfileDeployPhase {
  idle,
  queued,
  running,
  awaitingReview,
  succeeded,
  skipped,
  failed,
  blocked,
}

/// Immutable per-profile observation and deploy result for [PluginDeployTarget].
final class ProfilePluginDeployStatus {
  const ProfilePluginDeployStatus({
    required this.profile,
    required this.isCurrent,
    this.loading = false,
    this.installed,
    this.inventoryError,
    this.phase = ProfileDeployPhase.idle,
    this.outcomeSummary,
    this.needsRestart = false,
    this.needsCardsReapproval = false,
    this.clearedMemoryProvider = false,
  });

  final HermesProfile profile;
  final bool isCurrent;
  final bool loading;
  final ProfilePlugin? installed;
  final String? inventoryError;
  final ProfileDeployPhase phase;
  final String? outcomeSummary;
  final bool needsRestart;
  final bool needsCardsReapproval;
  final bool clearedMemoryProvider;

  bool get isInstalled => installed != null;
  bool get isRemovable =>
      !loading &&
      inventoryError == null &&
      installed != null &&
      installed!.isUserInstall;

  /// Whether the user may toggle this profile row in [mode].
  ///
  /// Still-loading rows stay interactive so clicks register immediately; once
  /// inventory settles, ineligible rows (errored profiles in Deploy mode, or
  /// non-removable profiles in Remove mode) become non-selectable.
  bool canSelectForMode(PluginMultiProfileMode mode) {
    if (inventoryError != null) return false;
    return switch (mode) {
      PluginMultiProfileMode.deploy => true,
      PluginMultiProfileMode.remove => loading || isRemovable,
    };
  }

  bool get isTerminalFailure =>
      phase == ProfileDeployPhase.failed || phase == ProfileDeployPhase.blocked;

  /// Whether this profile does not yet match [target] (missing, disabled,
  /// outdated, or on a different Wing tracking channel).
  bool needsSync(
    PluginDeployTarget target, {
    String? catalogVersion,
    String? githubVersion,
  }) {
    if (loading || inventoryError != null) return false;
    final row = installed;
    if (row == null) return true;
    if (!row.enabled) return true;
    if (target.isWingCompanion) {
      if (row.wingChannel != target.effectiveWingChannel) return true;
      return row.hasActiveChannelUpdate(
        catalogVersion: catalogVersion,
        githubVersion: githubVersion,
      );
    }
    return row.updateAvailable == true;
  }

  /// Concise human-readable current installation status prior to deployment.
  String currentStatusLabel(
    PluginDeployTarget target, {
    String? catalogVersion,
    String? githubVersion,
  }) {
    if (loading) return 'Checking installed plugins…';
    if (inventoryError != null) return inventoryError!;
    final row = installed;
    if (row == null) return 'Not installed';
    final parts = <String>[];
    if (row.version.isNotEmpty) {
      parts.add('v${row.version}');
    } else {
      parts.add('Installed');
    }
    if (target.isWingCompanion && row.isUserInstall) {
      parts.add(row.wingChannel.label);
    } else if (row.pinnedSha case final pin? when pin.isNotEmpty) {
      parts.add('Pinned');
    }
    final hasUpdate = target.isWingCompanion
        ? (row.wingChannel == target.effectiveWingChannel &&
              row.hasActiveChannelUpdate(
                catalogVersion: catalogVersion,
                githubVersion: githubVersion,
              ))
        : row.updateAvailable == true;
    if (!row.enabled) {
      parts.add('Disabled');
    } else if (hasUpdate) {
      final updateTarget = target.isWingCompanion
          ? row.availableUpdateTarget(
              catalogVersion: catalogVersion,
              githubVersion: githubVersion,
            )
          : row.displayUpdateTarget;
      parts.add(
        updateTarget != null && updateTarget.isNotEmpty
            ? 'Update available ($updateTarget)'
            : 'Update available',
      );
    } else if (target.isWingCompanion &&
        row.wingChannel == target.effectiveWingChannel) {
      parts.add('Up to date');
    }
    return parts.join(' · ');
  }

  /// Concise human-readable current installation status for Remove mode.
  String removalStatusLabel(PluginDeployTarget target) {
    if (loading) return 'Checking installed plugins…';
    if (inventoryError != null) return inventoryError!;
    final row = installed;
    if (row == null) return 'Not installed';
    if (!row.isUserInstall) return 'Bundled · cannot be removed';
    final parts = <String>[];
    if (row.version.isNotEmpty) {
      parts.add('v${row.version}');
    } else {
      parts.add('Installed');
    }
    if (target.isWingCompanion) {
      parts.add(row.wingChannel.label);
    } else if (row.pinnedSha case final pin? when pin.isNotEmpty) {
      parts.add('Pinned');
    }
    if (!row.enabled) {
      parts.add('Disabled');
    }
    return parts.join(' · ');
  }

  ProfilePluginDeployStatus copyWith({
    bool? loading,
    ProfilePlugin? installed,
    bool clearInstalled = false,
    String? inventoryError,
    bool clearInventoryError = false,
    ProfileDeployPhase? phase,
    String? outcomeSummary,
    bool clearOutcomeSummary = false,
    bool? needsRestart,
    bool? needsCardsReapproval,
    bool? clearedMemoryProvider,
  }) => ProfilePluginDeployStatus(
    profile: profile,
    isCurrent: isCurrent,
    loading: loading ?? this.loading,
    installed: clearInstalled ? null : (installed ?? this.installed),
    inventoryError: clearInventoryError
        ? null
        : (inventoryError ?? this.inventoryError),
    phase: phase ?? this.phase,
    outcomeSummary: clearOutcomeSummary
        ? null
        : (outcomeSummary ?? this.outcomeSummary),
    needsRestart: needsRestart ?? this.needsRestart,
    needsCardsReapproval: needsCardsReapproval ?? this.needsCardsReapproval,
    clearedMemoryProvider:
        clearedMemoryProvider ?? this.clearedMemoryProvider,
  );
}

/// Interactive security-scan or capability-consent prompt surfaced mid-batch.
final class ProfilePluginDeployReview {
  const ProfilePluginDeployReview.scanBlocked({
    required this.profileName,
    required this.profileLabel,
    required this.pluginName,
    required this.scanVerdict,
    required this.scanFindings,
    required this.canForceScan,
    required this.isInstall,
    this.fallbackDetail,
  }) : isCapabilityConsent = false,
       capabilityDetail = null;

  const ProfilePluginDeployReview.capabilityConsent({
    required this.profileName,
    required this.profileLabel,
    required this.pluginName,
    required String detail,
  }) : isCapabilityConsent = true,
       capabilityDetail = detail,
       scanVerdict = null,
       scanFindings = const [],
       canForceScan = true,
       isInstall = false,
       fallbackDetail = null;

  final String profileName;
  final String profileLabel;
  final String pluginName;
  final bool isCapabilityConsent;
  final String? capabilityDetail;
  final String? scanVerdict;
  final List<PluginScanFinding> scanFindings;
  final bool canForceScan;
  final bool isInstall;
  final String? fallbackDetail;
}

/// Immutable state snapshot published by `PluginMultiProfileDeploySession`.
final class PluginMultiProfileDeployState {
  PluginMultiProfileDeployState({
    required this.target,
    required this.loadingInventory,
    required this.inventoryError,
    required Iterable<ProfilePluginDeployStatus> profiles,
    required this.deploying,
    required this.cancelling,
    required this.activeProfileName,
    required this.completedCount,
    required this.totalSelectedCount,
    required this.hasFinishedRun,
    this.activeMode = PluginMultiProfileMode.deploy,
    this.pendingReview,
    this.wingCatalogVersion,
    this.wingGithubVersion,
  }) : profiles = List.unmodifiable(profiles);

  final PluginDeployTarget target;
  final bool loadingInventory;
  final String? inventoryError;
  final List<ProfilePluginDeployStatus> profiles;
  final bool deploying;
  final bool cancelling;
  final String? activeProfileName;
  final int completedCount;
  final int totalSelectedCount;
  final bool hasFinishedRun;
  final PluginMultiProfileMode activeMode;
  final ProfilePluginDeployReview? pendingReview;
  final String? wingCatalogVersion;
  final String? wingGithubVersion;

  bool get hasProfiles => profiles.isNotEmpty;
  bool get canRefresh => !loadingInventory && !deploying;
  bool get canChangeChannel => target.isWingCompanion && !deploying;

  int get succeededCount =>
      profiles.where((p) => p.phase == ProfileDeployPhase.succeeded).length;
  int get failedCount => profiles.where((p) => p.isTerminalFailure).length;
  int get skippedCount =>
      profiles.where((p) => p.phase == ProfileDeployPhase.skipped).length;
  int get needsRestartCount => profiles
      .where((p) => p.phase == ProfileDeployPhase.succeeded && p.needsRestart)
      .length;
  List<ProfilePluginDeployStatus> get needsCardsProfiles => [
    for (final p in profiles)
      if (p.phase == ProfileDeployPhase.succeeded && p.needsCardsReapproval) p,
  ];
  int get needsCardsCount => needsCardsProfiles.length;
  int get clearedMemoryProviderCount => profiles
      .where(
        (p) =>
            p.phase == ProfileDeployPhase.succeeded && p.clearedMemoryProvider,
      )
      .length;
  bool get hasFollowUpNotes =>
      failedCount > 0 ||
      skippedCount > 0 ||
      needsCardsCount > 0 ||
      needsRestartCount > 0;

  List<ProfilePluginDeployStatus> get failedProfiles => [
    for (final p in profiles)
      if (p.isTerminalFailure) p,
  ];

  Set<String> get needsSyncNames => {
    for (final p in profiles)
      if (p.needsSync(
        target,
        catalogVersion: wingCatalogVersion,
        githubVersion: wingGithubVersion,
      ))
        p.profile.name,
  };

  Set<String> get notInstalledNames => {
    for (final p in profiles)
      if (!p.loading && p.inventoryError == null && !p.isInstalled)
        p.profile.name,
  };

  Set<String> get allSelectableNames => {
    for (final p in profiles)
      if (p.inventoryError == null) p.profile.name,
  };

  /// Profile names currently interactive for [mode], including still-loading
  /// rows whose selections are retained if they remain eligible once inventory
  /// settles.
  Set<String> selectableNamesForMode(PluginMultiProfileMode mode) => {
    for (final p in profiles)
      if (p.canSelectForMode(mode)) p.profile.name,
  };

  Set<String> get removableNames => {
    for (final p in profiles)
      if (p.isRemovable) p.profile.name,
  };

  Set<String> get disabledRemovableNames => {
    for (final p in profiles)
      if (p.isRemovable && !p.installed!.enabled) p.profile.name,
  };

  ProfilePluginDeployStatus? profileNamed(String name) {
    for (final row in profiles) {
      if (row.profile.name == name) return row;
    }
    return null;
  }
}
