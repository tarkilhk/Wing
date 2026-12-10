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
  static const toolset = 'wing_answers';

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

  static String allProfilesRequest(List<String> profiles) {
    if (profiles.isEmpty ||
        profiles.any(
          (name) => !HermesProfile.isCanonicalName(name) || name == 'current',
        )) {
      throw ArgumentError.value(profiles, 'profiles');
    }
    return 'Enable Wing interactive cards for these Hermes profiles: ${jsonEncode(profiles)}. '
        'I authorize installing or updating the official Wing plugin from '
        '${WingPluginRelease.repository}, enabling wing_answers, and granting '
        'conversation.cards in those profiles. '
        'Use the local terminal on this Hermes host. Recheck each named profile first, '
        'skip deleted profiles and profiles already set up, and preserve their other settings. '
        'For each profile, install or update Wing to the current official release if needed, '
        'run hermes --profile PROFILE plugins enable wing in an interactive terminal, '
        'and approve only conversation.cards. If another capability is requested, stop and report it. '
        'Run hermes --profile PROFILE tools enable wing_answers --platform cli for each target. '
        'Verify each grant with hermes --profile PROFILE plugins capabilities wing '
        'and verify that wing_answers is enabled. '
        'Report success or failure for each profile and any restart requirement. '
        'Use only the named profiles. If the local terminal points to another Hermes installation, stop.';
  }

  static final minimum = WingPluginVersion.parse('0.5.0')!;
  final ProfileCapability? tool;
  final bool granted;

  const WingCardsSetup(this.tool, this.granted);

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
  String get installedLabel => !observed
      ? 'Version unavailable'
      : plugin == null
      ? 'Not installed'
      : 'Version ${plugin!.version.isEmpty ? 'unknown' : plugin!.version} · ${plugin!.status.label}';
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

/// One projection for the settings card and plugin manager.
final class WingPluginOverview {
  const WingPluginOverview(
    this.title,
    this.detail,
    this.summary,
    this.installedVersions, {
    this.needsAttention = false,
  });
  final String title, detail, summary;
  final String? installedVersions;
  final bool needsAttention;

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
    var ready = 0,
        missing = 0,
        older = 0,
        pinned = 0,
        disabled = 0,
        unknown = 0,
        failed = 0;
    for (final row in rows) {
      if (row.error != null) {
        failed++;
      } else if (!row.observed) {
        unknown++;
      } else if (row.plugin == null) {
        missing++;
      } else if (release == null) {
        unknown++;
      } else if (release.needsUpdate(row.plugin!)) {
        if (row.plugin!.pinnedSha?.isNotEmpty == true) {
          pinned++;
        } else {
          older++;
        }
      } else if (!row.plugin!.enabled) {
        disabled++;
      } else {
        ready++;
      }
    }
    final counts = [
      if (ready > 0) '$ready ready',
      if (older > 0) '$older older',
      if (pinned > 0) '$pinned pinned',
      if (missing > 0) '$missing missing',
      if (disabled > 0) '$disabled disabled',
      if (unknown > 0) '$unknown unavailable',
      if (failed > 0) '$failed failed',
    ].join(' · ');
    if (updating) {
      return WingPluginOverview(
        'Installing or updating Wing…',
        'Results appear in Profiles as each operation finishes.',
        counts,
        installed,
      );
    }
    if (checking && (rows.isEmpty || unknown > 0)) {
      return WingPluginOverview(
        'Checking versions…',
        'Reading the plugin inventory for this server.',
        'Checking versions…',
        installed,
      );
    }
    if (unavailable || unknown > 0) {
      return WingPluginOverview(
        'Could not check versions',
        'Refresh to check before installing or updating.',
        'Version unavailable',
        installed,
        needsAttention: true,
      );
    }
    if (failed > 0) {
      return WingPluginOverview(
        'Some profiles need attention',
        'Open Profiles to see the reason. Refresh before trying again.',
        counts,
        installed,
        needsAttention: true,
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
    if (missing == rows.length) {
      return WingPluginOverview(
        'Not installed',
        'Install Wing on this server for all profiles.',
        'Not installed',
        null,
      );
    }
    if (ready == rows.length) {
      return WingPluginOverview(
        'Up to date',
        'Wing is installed and enabled in every profile.',
        '${release!.version.value} · all $ready profiles',
        installed,
      );
    }
    if (pinned > 0) {
      return WingPluginOverview(
        'Older version is pinned',
        'Review the pinned replacement before updating all profiles.',
        counts,
        installed,
      );
    }
    return WingPluginOverview(
      'Setup incomplete',
      'Install, update or enable Wing where needed.',
      counts,
      installed,
    );
  }
}
