import 'dart:convert';
import 'hermes_profile.dart';
import 'profile_plugins.dart';
import 'profile_capabilities.dart';

typedef WingCardsChatRequest = ({WorkspaceScope owner, String prompt});

/// Wing publishes stable, three-component release versions.
final class WingPluginVersion implements Comparable<WingPluginVersion> {
  WingPluginVersion._(this.value, this.parts);
  final String value;
  final List<int> parts;
  static WingPluginVersion? parse(String value) {
    if (!RegExp(
      r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$',
    ).hasMatch(value)) {
      return null;
    }
    return WingPluginVersion._(value, value.split('.').map(int.parse).toList());
  }

  @override
  int compareTo(WingPluginVersion other) {
    for (var i = 0; i < parts.length; i++) {
      final difference = parts[i].compareTo(other.parts[i]);
      if (difference != 0) return difference;
    }
    return 0;
  }
}

final class WingPluginRelease {
  const WingPluginRelease(this.version, this.commitSha);
  static const repository = 'https://github.com/tarkilhk/wing-hermes-plugin';
  final WingPluginVersion version;
  final String commitSha;

  String get shortSha =>
      commitSha.length > 7 ? commitSha.substring(0, 7) : commitSha;

  static WingPluginVersion decodeVersion(Object? value) {
    if (value is! Map ||
        value['draft'] != false ||
        value['prerelease'] != false) {
      throw const FormatException('Invalid Wing release');
    }
    final tag = value['tag_name'];
    final version = tag is String && tag.startsWith('v')
        ? WingPluginVersion.parse(tag.substring(1))
        : null;
    if (version == null) {
      throw const FormatException('Invalid Wing release version');
    }
    return version;
  }

  factory WingPluginRelease.fromTagCommit(
    WingPluginVersion version,
    Object? commit,
  ) {
    final sha = commit is Map ? commit['sha'] : null;
    if (sha is! String || !RegExp(r'^[0-9a-f]{40}$').hasMatch(sha)) {
      throw const FormatException(
        'Wing release tag did not resolve to a commit',
      );
    }
    return WingPluginRelease(version, sha);
  }

  bool needsUpdate(ProfilePlugin plugin) {
    final installed = WingPluginVersion.parse(plugin.version);
    return installed == null || installed.compareTo(version) < 0;
  }
}

final class WingCardsSetup {
  static const toolset = 'wing_a2ui';
  static const emailToolset = 'wing_email';

  static String permissionRequest(String profile) {
    if (!HermesProfile.isCanonicalName(profile) || profile == 'current') {
      throw ArgumentError.value(profile, 'profile');
    }
    return 'Please enable interactive cards for my Hermes profile "$profile". '
        'I authorize the Wing plugin to post cards in this profile (conversation.cards). '
        'Use your local interactive terminal to run `hermes --profile $profile plugins enable wing`. '
        'Approve only if the prompt requests conversation.cards alone. '
        'If it requests anything else, stop and tell me. '
        'Verify with `hermes --profile $profile plugins capabilities wing` and report the result. '
        'If the local terminal is unavailable or points to a different installation, stop. '
        'Keep other profiles and permissions unchanged.';
  }

  static String multiProfilePermissionRequest(List<String> profiles) {
    if (profiles.isEmpty ||
        profiles.any(
          (name) => !HermesProfile.isCanonicalName(name) || name == 'current',
        )) {
      throw ArgumentError.value(profiles, 'profiles');
    }
    if (profiles.length == 1) {
      return permissionRequest(profiles.first);
    }
    return 'Please enable interactive cards for these Hermes profiles: ${jsonEncode(profiles)}. '
        'I authorize the Wing plugin to post cards (conversation.cards) in each of these profiles. '
        'Use your local interactive terminal on this Hermes host. '
        'For each named profile, run `hermes --profile PROFILE plugins enable wing` '
        'and approve only if the prompt requests conversation.cards alone. '
        'If any profile requests another capability, stop and tell me. '
        'Verify each profile with `hermes --profile PROFILE plugins capabilities wing` '
        'and report the result for each profile. '
        'If the local terminal is unavailable or points to a different installation, stop. '
        'Keep all other profiles and permissions unchanged.';
  }

  static String allProfilesRequest(List<String> profiles) {
    if (profiles.isEmpty ||
        profiles.any(
          (name) => !HermesProfile.isCanonicalName(name) || name == 'current',
        )) {
      throw ArgumentError.value(profiles, 'profiles');
    }
    return 'Enable Wing interactive cards for these Hermes profiles: ${jsonEncode(profiles)}. '
        'I authorize installing or updating the official Wing plugin from '
        '${WingPluginRelease.repository}, enabling wing_a2ui, and granting '
        'conversation.cards in those profiles. '
        'Use the local terminal on this Hermes host. Recheck each named profile first, '
        'skip deleted profiles and profiles already set up, and preserve their other settings. '
        'For each profile, install or update Wing to the current official release if needed, '
        'run hermes --profile PROFILE plugins enable wing in an interactive terminal, '
        'and approve only conversation.cards. If another capability is requested, stop and report it. '
        'Run hermes --profile PROFILE tools enable wing_a2ui --platform cli for each target. '
        'Verify each grant with hermes --profile PROFILE plugins capabilities wing '
        'and verify that wing_a2ui is enabled. '
        'Report success or failure for each profile and any restart requirement. '
        'Use only the named profiles. If the local terminal points to another Hermes installation, stop.';
  }

  static final minimum = WingPluginVersion.parse('0.5.0')!;
  final ProfileCapability? tool;
  final ProfileCapability? emailTool;
  final bool granted;

  const WingCardsSetup(this.tool, this.granted, {this.emailTool});

  static bool supported(ProfilePlugin? plugin) {
    final version = WingPluginVersion.parse(plugin?.version ?? '');
    return plugin?.enabled == true &&
        version != null &&
        version.compareTo(minimum) >= 0;
  }

  factory WingCardsSetup.decode(
    Map<String, dynamic> inventory,
    Map<String, dynamic> config,
  ) {
    final tools = ProfileCapability.decode(
      inventory,
      ProfileCapabilityKind.tools,
    );
    return WingCardsSetup(
      tools.where((row) => row.name == toolset).firstOrNull,
      grantedIn(config),
      emailTool: tools.where((row) => row.name == emailToolset).firstOrNull,
    );
  }

  static bool grantedIn(Map<String, dynamic> config) {
    Object? value = config;
    for (final key in ['plugins', 'entries', 'wing', 'granted_capabilities']) {
      if (value is! Map) {
        throw const FormatException('Invalid Wing plugin settings');
      }
      value = value[key];
      if (value == null) return false;
    }
    if (value is! List || value.any((item) => item is! String)) {
      throw const FormatException('Invalid Wing plugin grants');
    }
    return value.contains('conversation.cards');
  }
}

final class WingPluginProfile {
  const WingPluginProfile({
    required this.profile,
    this.plugin,
    this.observed = false,
    this.error,
    this.result,
    this.cards,
    this.cardsError,
    this.cardsGranted,
    this.restartRequired = false,
    this.activation,
    this.definitelyRefused = false,
    this.consentRequired = false,
    this.capabilityDeltaLines = const [],
    this.scanBlocked = false,
    this.scanVerdict,
    this.canForceScan = false,
    this.scanFindings = const [],
  });

  final HermesProfile profile;
  final ProfilePlugin? plugin;
  final WingCardsSetup? cards;
  final bool? cardsGranted;
  final bool restartRequired;
  final WingPluginActivation? activation;
  final String? cardsError;
  final bool observed;
  final String? error, result;
  final bool definitelyRefused;
  final bool consentRequired;
  final List<String> capabilityDeltaLines;
  final bool scanBlocked;
  final String? scanVerdict;
  final bool canForceScan;
  final List<PluginScanFinding> scanFindings;

  bool get isEnabled => observed && plugin?.enabled == true;
  bool get isPinned => plugin?.pinnedSha?.isNotEmpty == true;
  bool get needsCardsPermission => isEnabled && cardsGranted == false;
  bool get isRetryableFailure =>
      error != null &&
      (definitelyRefused || consentRequired || (scanBlocked && canForceScan));

  String? get shortSha {
    final sha = (plugin?.pinnedSha?.isNotEmpty == true)
        ? plugin!.pinnedSha!
        : (plugin?.installedSha?.isNotEmpty == true)
        ? plugin!.installedSha!
        : null;
    if (sha == null) return null;
    return sha.length > 7 ? sha.substring(0, 7) : sha;
  }

  String get installedLabel => !observed
      ? 'Version unavailable'
      : plugin == null
      ? 'Not installed'
      : 'Version ${plugin!.version.isEmpty ? 'unknown' : plugin!.version} · ${plugin!.status.label}';

  WingPluginProfile copyWith({
    ProfilePlugin? plugin,
    bool clearPlugin = false,
    bool? observed,
    String? error,
    bool clearError = false,
    String? result,
    bool clearResult = false,
    WingCardsSetup? cards,
    bool clearCards = false,
    String? cardsError,
    bool clearCardsError = false,
    bool? cardsGranted,
    bool clearCardsGranted = false,
    bool? restartRequired,
    WingPluginActivation? activation,
    bool clearActivation = false,
    bool? definitelyRefused,
    bool? consentRequired,
    List<String>? capabilityDeltaLines,
    bool? scanBlocked,
    String? scanVerdict,
    bool clearScanVerdict = false,
    bool? canForceScan,
    List<PluginScanFinding>? scanFindings,
  }) => WingPluginProfile(
    profile: profile,
    plugin: clearPlugin ? null : (plugin ?? this.plugin),
    observed: observed ?? this.observed,
    error: clearError ? null : (error ?? this.error),
    result: clearResult ? null : (result ?? this.result),
    cards: clearCards ? null : (cards ?? this.cards),
    cardsError: clearCardsError ? null : (cardsError ?? this.cardsError),
    cardsGranted: clearCardsGranted
        ? null
        : (cardsGranted ?? this.cardsGranted),
    restartRequired: restartRequired ?? this.restartRequired,
    activation: clearActivation ? null : (activation ?? this.activation),
    definitelyRefused: definitelyRefused ?? this.definitelyRefused,
    consentRequired: consentRequired ?? this.consentRequired,
    capabilityDeltaLines: capabilityDeltaLines ?? this.capabilityDeltaLines,
    scanBlocked: scanBlocked ?? this.scanBlocked,
    scanVerdict: clearScanVerdict ? null : (scanVerdict ?? this.scanVerdict),
    canForceScan: canForceScan ?? this.canForceScan,
    scanFindings: scanFindings ?? this.scanFindings,
  );
}

/// Review payload shown before replacing pinned copies, accepting widened
/// capabilities/hooks, or forcing a caution-level security scan.
final class WingPluginReview {
  WingPluginReview({
    required this.release,
    this.profileName,
    Iterable<String> targetLabels = const [],
    Iterable<String> pinnedLabels = const [],
    Iterable<String> capabilityDeltaLines = const [],
    this.scanVerdict,
    this.canForceScan = false,
    Iterable<PluginScanFinding> scanFindings = const [],
    this.isInstall = false,
  }) : targetLabels = List.unmodifiable(targetLabels),
       pinnedLabels = List.unmodifiable(pinnedLabels),
       capabilityDeltaLines = List.unmodifiable(capabilityDeltaLines),
       scanFindings = List.unmodifiable(scanFindings);

  final WingPluginRelease release;
  final String? profileName;
  final List<String> targetLabels;
  final List<String> pinnedLabels;
  final List<String> capabilityDeltaLines;
  final String? scanVerdict;
  final bool canForceScan;
  final List<PluginScanFinding> scanFindings;
  final bool isInstall;

  bool get requiresPinReplacement => pinnedLabels.isNotEmpty;
  bool get requiresCapabilityConsent => capabilityDeltaLines.isNotEmpty;
  bool get requiresScanForce => scanVerdict != null && canForceScan;
}

/// Activation belongs to Hermes, independently of the installed version.
final class WingPluginActivation {
  const WingPluginActivation._(
    this.gatewayRestartRequired,
    this.guidance,
    this.stockRestartRequired,
    this.gatewayReloaded,
    this.unchanged,
  );
  final bool gatewayRestartRequired;
  final String guidance;
  final bool stockRestartRequired, gatewayReloaded;
  final bool? unchanged;

  factory WingPluginActivation.decode(Map<String, dynamic> response) {
    final restart = response['restart_required'];
    final reloaded = response['gateway_reloaded'];
    final activation = response['activation'];
    final unchanged = response['unchanged'];
    if (unchanged != null && unchanged is! bool ||
        restart is! bool ||
        reloaded is! bool ||
        activation != null && activation is! Map) {
      throw const FormatException('Plugin activation was not reported');
    }
    final missing = activation is Map ? activation['missing_in'] : null;
    final deferred = activation is Map ? activation['deferred'] : null;
    if (missing != null &&
            (missing is! List ||
                missing.any(
                  (item) => !{'gateway', 'backend'}.contains(item),
                )) ||
        deferred != null &&
            (deferred is! Map ||
                deferred.values.any(
                  (value) =>
                      value is! List || value.any((item) => item is! String),
                )) ||
        response['backend_error'] != null &&
            response['backend_error'] is! String) {
      throw const FormatException('Invalid plugin activation');
    }
    final targets = missing is List ? missing : const [];
    final gateway =
        restart &&
        (!reloaded || targets.isEmpty || targets.contains('gateway'));
    final nextSession =
        deferred is Map &&
        ['tools', 'prompt'].any(
          (key) => deferred[key] is List && (deferred[key] as List).isNotEmpty,
        );
    final messages = [
      if (gateway) 'Restart the Hermes gateway to finish activation.',
      if (targets.contains('backend'))
        'Restart the Hermes dashboard or Desktop app to finish activation.',
      if (nextSession) 'Updated tools and instructions apply in a new chat.',
      if (response['backend_error'] case final String error
          when error.isNotEmpty)
        'Hermes could not activate the dashboard plugin. Check the dashboard.',
      if (activation is Map &&
          activation['load_error'] is String &&
          (activation['load_error'] as String).isNotEmpty)
        'Hermes could not load the updated provider plugin. Check its status.',
    ];
    return WingPluginActivation._(
      gateway,
      messages.isEmpty
          ? reloaded
                ? 'Gateway reloaded the plugin.'
                : 'No activation change was needed.'
          : messages.join(' '),
      restart,
      reloaded,
      unchanged as bool?,
    );
  }
}

/// One projection for the settings card and plugin manager, scoped to enabled
/// profiles for bulk updates while keeping inactive profiles visible separately.
final class WingPluginOverview {
  const WingPluginOverview(
    this.title,
    this.detail,
    this.summary,
    this.installedVersions, {
    this.checking = false,
    this.needsAttention = false,
    this.enabledCount = 0,
    this.enabledReadyCount = 0,
    this.enabledBehindCount = 0,
    this.enabledPinnedCount = 0,
    this.enabledFailedCount = 0,
    this.enabledConsentCount = 0,
    this.inactiveCount = 0,
  });

  final String title, detail, summary;
  final String? installedVersions;
  final bool checking;
  final bool needsAttention;
  final int enabledCount;
  final int enabledReadyCount;
  final int enabledBehindCount;
  final int enabledPinnedCount;
  final int enabledFailedCount;
  final int enabledConsentCount;
  final int inactiveCount;

  bool get isUpToDate =>
      !checking &&
      !needsAttention &&
      enabledCount > 0 &&
      enabledBehindCount == 0 &&
      enabledFailedCount == 0 &&
      enabledReadyCount == enabledCount;

  factory WingPluginOverview.fromProfiles(
    List<WingPluginProfile> rows,
    WingPluginRelease? release, {
    required bool checking,
    required bool updating,
    required bool unavailable,
  }) {
    final versions =
        rows
            .where((row) => row.observed && row.plugin != null)
            .map(
              (row) =>
                  row.plugin!.version.isEmpty ? 'Unknown' : row.plugin!.version,
            )
            .toSet()
            .toList()
          ..sort((a, b) {
            final first = WingPluginVersion.parse(a),
                second = WingPluginVersion.parse(b);
            return first != null && second != null
                ? first.compareTo(second)
                : a.compareTo(b);
          });
    final installed = versions.isEmpty ? null : versions.join(' · ');

    var enabledCount = 0,
        enabledReady = 0,
        enabledBehind = 0,
        enabledPinned = 0,
        enabledFailed = 0,
        enabledConsent = 0,
        disabled = 0,
        missing = 0,
        unknown = 0,
        otherFailed = 0;

    for (final row in rows) {
      if (row.error != null) {
        if (row.observed && row.plugin?.enabled == true) {
          enabledCount++;
          enabledFailed++;
          if (row.consentRequired) enabledConsent++;
        } else {
          otherFailed++;
        }
      } else if (!row.observed) {
        unknown++;
      } else if (row.plugin == null) {
        missing++;
      } else if (!row.plugin!.enabled) {
        disabled++;
      } else {
        enabledCount++;
        if (release == null) {
          unknown++;
        } else if (release.needsUpdate(row.plugin!)) {
          enabledBehind++;
          if (row.isPinned) enabledPinned++;
        } else {
          enabledReady++;
        }
      }
    }

    final inactiveCount = missing + disabled;
    final totalFailed = enabledFailed + otherFailed;

    final counts = [
      if (enabledReady > 0) '$enabledReady ready',
      if (enabledBehind > 0) '$enabledBehind behind',
      if (disabled > 0) '$disabled disabled',
      if (missing > 0) '$missing not installed',
      if (unknown > 0) '$unknown unavailable',
      if (totalFailed > 0) '$totalFailed failed',
    ].join(' · ');

    if (updating) {
      return WingPluginOverview(
        'Updating enabled profiles',
        enabledCount > 0
            ? '$enabledReady of $enabledCount on v${release?.version.value ?? ''}'
            : 'Applying Wing plugin changes…',
        counts,
        installed,
        enabledCount: enabledCount,
        enabledReadyCount: enabledReady,
        enabledBehindCount: enabledBehind,
        enabledPinnedCount: enabledPinned,
        enabledFailedCount: enabledFailed,
        enabledConsentCount: enabledConsent,
        inactiveCount: inactiveCount,
      );
    }
    if (checking && (rows.isEmpty || unknown > 0)) {
      final settled = rows.where((row) => row.observed || row.error != null).length;
      final detail = rows.isEmpty
          ? 'Reading plugin versions across profiles.'
          : 'Checked $settled of ${rows.length} ${rows.length == 1 ? 'profile' : 'profiles'}…';
      return WingPluginOverview(
        'Checking versions…',
        detail,
        'Checking versions…',
        installed,
        checking: true,
        enabledCount: enabledCount,
        enabledReadyCount: enabledReady,
        enabledBehindCount: enabledBehind,
        enabledPinnedCount: enabledPinned,
        enabledFailedCount: enabledFailed,
        enabledConsentCount: enabledConsent,
        inactiveCount: inactiveCount,
      );
    }
    if (unavailable || unknown > 0) {
      return WingPluginOverview(
        'Could not check versions',
        'Refresh to check before installing or updating.',
        'Version unavailable',
        installed,
        needsAttention: true,
        enabledCount: enabledCount,
        enabledReadyCount: enabledReady,
        enabledBehindCount: enabledBehind,
        enabledPinnedCount: enabledPinned,
        enabledFailedCount: enabledFailed,
        enabledConsentCount: enabledConsent,
        inactiveCount: inactiveCount,
      );
    }
    if (totalFailed > 0) {
      final onlyConsent =
          enabledFailed > 0 &&
          otherFailed == 0 &&
          enabledConsent == enabledFailed;
      final title = onlyConsent
          ? '$enabledConsent enabled ${enabledConsent == 1 ? 'profile needs' : 'profiles need'} approval'
          : '$totalFailed ${totalFailed == 1 ? 'profile needs' : 'profiles need'} attention';
      final detail = onlyConsent
          ? 'v${release!.version.value} declares new capabilities or hooks that require review.'
          : 'Review the highlighted ${totalFailed == 1 ? 'profile' : 'profiles'} below.';
      return WingPluginOverview(
        title,
        detail,
        counts,
        installed,
        needsAttention: true,
        enabledCount: enabledCount,
        enabledReadyCount: enabledReady,
        enabledBehindCount: enabledBehind,
        enabledPinnedCount: enabledPinned,
        enabledFailedCount: enabledFailed,
        enabledConsentCount: enabledConsent,
        inactiveCount: inactiveCount,
      );
    }
    if (rows.isEmpty) {
      return WingPluginOverview(
        'No profiles found',
        'Refresh to check this server’s profiles.',
        'No profiles found',
        installed,
      );
    }
    if (enabledCount == 0) {
      if (missing == rows.length) {
        return WingPluginOverview(
          'Not installed',
          'Add interactive cards, email drafts and live voice by installing Wing in any profile below.',
          'Not installed',
          null,
          inactiveCount: inactiveCount,
        );
      }
      return WingPluginOverview(
        'Not enabled',
        'Enable Wing in any profile below to use cards, email drafts and live voice.',
        counts,
        installed,
        inactiveCount: inactiveCount,
      );
    }
    if (enabledBehind == 0 && enabledReady == enabledCount) {
      return WingPluginOverview(
        'Up to date',
        'Wing v${release!.version.value} is running in ${enabledCount == 1 ? '1 enabled profile' : 'all $enabledCount enabled profiles'}.',
        '${release.version.value} · $enabledReady enabled',
        installed,
        enabledCount: enabledCount,
        enabledReadyCount: enabledReady,
        inactiveCount: inactiveCount,
      );
    }
    final detailParts = [
      '$enabledBehind of $enabledCount enabled ${enabledCount == 1 ? 'profile' : 'profiles'} behind',
      if (enabledPinned > 0) '$enabledPinned pinned',
    ];
    return WingPluginOverview(
      'Update to v${release!.version.value}',
      detailParts.join(' · '),
      '$enabledBehind update${enabledBehind == 1 ? '' : 's'} available',
      installed,
      enabledCount: enabledCount,
      enabledReadyCount: enabledReady,
      enabledBehindCount: enabledBehind,
      enabledPinnedCount: enabledPinned,
      inactiveCount: inactiveCount,
    );
  }
}
