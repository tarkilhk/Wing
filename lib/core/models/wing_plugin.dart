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
