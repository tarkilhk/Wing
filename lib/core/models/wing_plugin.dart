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
}

final class WingCardsSetup {
  static const toolset = 'wing_a2ui';
  static const emailToolset = 'wing_email';
  static const a2aToolset = 'wing_a2a';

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

  static final minimum = WingPluginVersion.parse('0.5.0')!;
  final ProfileCapability? tool;
  final ProfileCapability? emailTool;
  final ProfileCapability? a2aTool;
  final bool granted;

  const WingCardsSetup(
    this.tool,
    this.granted, {
    this.emailTool,
    this.a2aTool,
  });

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
      a2aTool: tools.where((row) => row.name == a2aToolset).firstOrNull,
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
