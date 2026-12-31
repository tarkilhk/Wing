import 'profile_capabilities.dart';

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

/// Update tracking channel for an installed Wing plugin.
enum WingPluginChannel {
  catalog('Official catalog'),
  githubMain('GitHub main'),
  pinned('Pinned');

  const WingPluginChannel(this.label);
  final String label;
}

/// Profile-scoped Chat cards and Remote agents toolset state for the Wing plugin.
final class WingPluginCardsState {
  const WingPluginCardsState({
    required this.granted,
    this.a2uiTool,
    this.emailTool,
    this.a2aTool,
  });

  final bool granted;
  final ProfileCapability? a2uiTool;
  final ProfileCapability? emailTool;
  final ProfileCapability? a2aTool;
}

/// Only the current stock configuration statuses, not runtime handler liveness.
enum ProfilePluginStatus {
  enabled('enabled'),
  disabled('disabled'),
  notEnabled('not enabled');

  const ProfilePluginStatus(this.label);
  final String label;
}

/// Supported schema field types for plugin manifest `config_schema` entries.
enum PluginSettingFieldType {
  string('string'),
  number('number'),
  boolean('boolean'),
  enumValue('enum'),
  secret('secret'),
  json('json');

  const PluginSettingFieldType(this.wireName);
  final String wireName;

  static PluginSettingFieldType? fromWire(Object? value) {
    if (value is! String) return null;
    for (final candidate in values) {
      if (candidate.wireName == value) return candidate;
    }
    return null;
  }
}

/// One `config_schema` key of a plugin manifest. Secret fields never carry values.
final class PluginSettingField {
  PluginSettingField({
    required this.key,
    required this.type,
    required this.label,
    required this.description,
    required this.required,
    this.value,
    this.defaultValue,
    Iterable<String> choices = const [],
    this.env,
    this.hasValue,
  }) : choices = List.unmodifiable(choices);

  final String key;
  final PluginSettingFieldType type;
  final String label;
  final String description;
  final bool required;
  final Object? value;
  final Object? defaultValue;
  final List<String> choices;
  final String? env;
  final bool? hasValue;

  bool get isSecret => type == PluginSettingFieldType.secret;

  static PluginSettingField decode(Object? raw) {
    if (raw is! Map ||
        raw['key'] is! String ||
        (raw['key'] as String).isEmpty) {
      throw const FormatException('Invalid plugin setting field');
    }
    final type = PluginSettingFieldType.fromWire(raw['type']);
    if (type == null) {
      throw const FormatException('Invalid plugin setting field type');
    }
    final label = raw['label'] is String && (raw['label'] as String).isNotEmpty
        ? raw['label'] as String
        : raw['key'] as String;
    final description = raw['description'] is String
        ? raw['description'] as String
        : '';
    final required = raw['required'] == true;
    final rawChoices = raw['choices'];
    final choices = rawChoices is List
        ? rawChoices.whereType<String>().toList()
        : const <String>[];
    return PluginSettingField(
      key: raw['key'] as String,
      type: type,
      label: label,
      description: description,
      required: required,
      // Secret fields never retain a value in the client model.
      value: type == PluginSettingFieldType.secret ? null : raw['value'],
      defaultValue: type == PluginSettingFieldType.secret
          ? null
          : raw['default'],
      choices: choices,
      env: raw['env'] is String ? raw['env'] as String : null,
      hasValue: raw['has_value'] is bool ? raw['has_value'] as bool : null,
    );
  }
}

/// One MCP server declared and surfaced by an installed plugin.
final class PluginServerRow {
  const PluginServerRow({
    required this.name,
    required this.state,
    required this.sentence,
  });

  final String name;
  final String state;
  final String sentence;

  bool get connected => state == 'connected';

  String get stateLabel => switch (state) {
    'connected' => 'Connected',
    'app_not_running' => 'App not running',
    'hermes_not_connected' => 'Hermes not connected',
    'endpoint_unavailable' => 'Endpoint unavailable',
    'no_interactive_session' => 'No interactive session',
    'version_too_old' => 'Version too old',
    'missing_app' => 'Missing app',
    'unsupported_gpu' => 'Unsupported GPU',
    _ => state.replaceAll('_', ' '),
  };

  static PluginServerRow decode(Object? raw) {
    if (raw is! Map ||
        raw['name'] is! String ||
        (raw['name'] as String).isEmpty) {
      throw const FormatException('Invalid plugin server row');
    }
    return PluginServerRow(
      name: raw['name'] as String,
      state: raw['state'] is String ? raw['state'] as String : 'unknown',
      sentence: raw['sentence'] is String ? raw['sentence'] as String : '',
    );
  }
}

/// One MCP server connected immediately at plugin activation.
final class PluginLiveServer {
  PluginLiveServer({
    required this.name,
    required this.connected,
    Iterable<String> tools = const [],
    this.error,
  }) : tools = List.unmodifiable(tools);

  final String name;
  final bool connected;
  final List<String> tools;
  final String? error;

  static PluginLiveServer decode(Object? raw) {
    if (raw is! Map || raw['name'] is! String) {
      throw const FormatException('Invalid live server entry');
    }
    final rawTools = raw['tools'];
    return PluginLiveServer(
      name: raw['name'] as String,
      connected: raw['connected'] == true,
      tools: rawTools is List ? rawTools.whereType<String>() : const [],
      error: raw['error'] is String && (raw['error'] as String).isNotEmpty
          ? raw['error'] as String
          : null,
    );
  }
}

/// One skill immediately available after plugin activation.
final class PluginLiveSkill {
  const PluginLiveSkill({required this.name, this.description = ''});

  final String name;
  final String description;

  static PluginLiveSkill decode(Object? raw) {
    if (raw is! Map || raw['name'] is! String) {
      throw const FormatException('Invalid live skill entry');
    }
    return PluginLiveSkill(
      name: raw['name'] as String,
      description: raw['description'] is String
          ? raw['description'] as String
          : '',
    );
  }
}

/// Honest split of what a plugin mutation activated live vs next session vs restart.
final class PluginActivationReceipt {
  PluginActivationReceipt({
    Map<String, List<String>> activatedNow = const {},
    Iterable<PluginLiveServer> liveMcpServers = const [],
    Iterable<PluginLiveSkill> liveSkills = const [],
    Iterable<String> liveDashboardApis = const [],
    Iterable<String> platformsRestarted = const [],
    Iterable<String> dashboardApiFailed = const [],
    Map<String, List<String>> deferred = const {},
    Iterable<String> missingDependencies = const [],
    Iterable<String> missingIn = const [],
    this.loadError,
    required this.restartRequired,
    required this.gatewayReloaded,
  }) : activatedNow = Map.unmodifiable({
         for (final entry in activatedNow.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       liveMcpServers = List.unmodifiable(liveMcpServers),
       liveSkills = List.unmodifiable(liveSkills),
       liveDashboardApis = List.unmodifiable(liveDashboardApis),
       platformsRestarted = List.unmodifiable(platformsRestarted),
       dashboardApiFailed = List.unmodifiable(dashboardApiFailed),
       deferred = Map.unmodifiable({
         for (final entry in deferred.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       missingDependencies = List.unmodifiable(missingDependencies),
       missingIn = List.unmodifiable(missingIn);

  final Map<String, List<String>> activatedNow;
  final List<PluginLiveServer> liveMcpServers;
  final List<PluginLiveSkill> liveSkills;
  final List<String> liveDashboardApis;
  final List<String> platformsRestarted;
  final List<String> dashboardApiFailed;
  final Map<String, List<String>> deferred;
  final List<String> missingDependencies;
  final List<String> missingIn;
  final String? loadError;
  final bool restartRequired;
  final bool gatewayReloaded;

  bool get hasLiveNow =>
      gatewayReloaded ||
      platformsRestarted.isNotEmpty ||
      liveDashboardApis.isNotEmpty ||
      activatedNow.values.any((list) => list.isNotEmpty) ||
      liveMcpServers.isNotEmpty ||
      liveSkills.isNotEmpty;

  bool get hasDeferred => deferred.values.any((list) => list.isNotEmpty);

  bool get needsRestart =>
      restartRequired ||
      missingDependencies.isNotEmpty ||
      missingIn.isNotEmpty ||
      dashboardApiFailed.isNotEmpty ||
      (loadError != null && loadError!.isNotEmpty);

  /// True when the receipt only reports immediate live activation with no
  /// restart requirement, deferred changes, or bundled skills list to inspect.
  bool get isTransientLiveOnly =>
      hasLiveNow && !needsRestart && !hasDeferred && liveSkills.isEmpty;

  /// Concise single-line live activation facts shared by transient and full
  /// activation banners.
  List<String> get liveSummaryLines => [
    if (gatewayReloaded) 'Gateway reloaded live handlers.',
    if (platformsRestarted.isNotEmpty)
      'Platform adapters restarted: ${platformsRestarted.join(', ')}.',
    if (liveDashboardApis.isNotEmpty)
      'Dashboard APIs reloaded: ${liveDashboardApis.join(', ')}.',
    for (final entry in activatedNow.entries)
      '${entry.key.replaceAll('_', ' ')}: ${entry.value.join(', ')}',
    for (final server in liveMcpServers)
      server.connected
          ? 'MCP ${server.name}: connected (${server.tools.length} ${server.tools.length == 1 ? 'tool' : 'tools'})'
          : 'MCP ${server.name}: ${server.error ?? 'not connected'}',
  ];

  static List<String> _decodeNonEmptyStrings(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
  }

  static Map<String, List<String>> _decodeStringMap(Object? raw) {
    if (raw is! Map) return const {};
    final out = <String, List<String>>{};
    for (final entry in raw.entries) {
      if (entry.key is! String) continue;
      final value = entry.value;
      if (value is List) {
        final items = value.whereType<String>().toList();
        if (items.isNotEmpty) out[entry.key as String] = items;
      }
    }
    return out;
  }

  static PluginActivationReceipt? tryDecodeFromResponse(
    Map<String, dynamic> response,
  ) {
    final hasRestart = response['restart_required'] is bool;
    final hasReloaded = response['gateway_reloaded'] is bool;
    final platformsRestarted = _decodeNonEmptyStrings(
      response['platforms_restarted'],
    );
    final rawActivation = response['activation'];
    if (!hasRestart &&
        !hasReloaded &&
        platformsRestarted.isEmpty &&
        rawActivation is! Map) {
      return null;
    }
    final activation = rawActivation is Map ? rawActivation : const {};
    final liveNow = activation['live_now'];
    final mcpServers = <PluginLiveServer>[];
    final skills = <PluginLiveSkill>[];
    var dashboardApis = const <String>[];
    if (liveNow is Map) {
      if (liveNow['mcp_servers'] is List) {
        for (final row in liveNow['mcp_servers'] as List) {
          if (row is Map && row['name'] is String) {
            mcpServers.add(PluginLiveServer.decode(row));
          }
        }
      }
      if (liveNow['skills'] is List) {
        for (final row in liveNow['skills'] as List) {
          if (row is Map && row['name'] is String) {
            skills.add(PluginLiveSkill.decode(row));
          }
        }
      }
      dashboardApis = _decodeNonEmptyStrings(liveNow['dashboard_apis']);
    }
    final rawDeps = activation['missing_dependencies'];
    final rawMissingIn = activation['missing_in'];
    final rawLoadError = activation['load_error'];
    final dashboardApiFailed = _decodeNonEmptyStrings(
      activation['dashboard_api_failed'],
    );
    return PluginActivationReceipt(
      activatedNow: _decodeStringMap(activation['activated_now']),
      liveMcpServers: mcpServers,
      liveSkills: skills,
      liveDashboardApis: dashboardApis,
      platformsRestarted: platformsRestarted,
      dashboardApiFailed: dashboardApiFailed,
      deferred: _decodeStringMap(activation['deferred']),
      missingDependencies: rawDeps is List
          ? rawDeps.whereType<String>()
          : const [],
      missingIn: rawMissingIn is List
          ? rawMissingIn.whereType<String>()
          : const [],
      loadError: rawLoadError is String && rawLoadError.isNotEmpty
          ? rawLoadError
          : null,
      restartRequired: response['restart_required'] == true,
      gatewayReloaded: response['gateway_reloaded'] == true,
    );
  }
}

final class ProfilePlugin {
  ProfilePlugin({
    required this.key,
    required this.name,
    required this.source,
    required this.description,
    required this.status,
    required this.version,
    required this.installedSha,
    required this.catalogVersion,
    required this.catalogSha,
    required this.updateAvailable,
    required this.updateTarget,
    required this.pinnedSha,
    this.portable = false,
    this.installDir = '',
    this.installedSource,
    this.hasDesktopHalf = false,
    this.catalogName,
    this.catalogTier,
    Iterable<PluginServerRow> servers = const [],
    Iterable<PluginSettingField> settingsSchema = const [],
    Iterable<String> tools = const [],
  }) : servers = List.unmodifiable(servers),
       settingsSchema = List.unmodifiable(settingsSchema),
       tools = List.unmodifiable(tools);

  final String key, name, source, description, version;
  final String? installedSha,
      catalogVersion,
      catalogSha,
      updateTarget,
      pinnedSha;
  final bool? updateAvailable;
  final ProfilePluginStatus status;
  final bool portable;
  final String installDir;
  final String? installedSource;
  final bool hasDesktopHalf;
  final String? catalogName;
  final String? catalogTier;
  final List<PluginServerRow> servers;
  final List<PluginSettingField> settingsSchema;
  final List<String> tools;

  static final RegExp _fullGitShaPattern = RegExp(r'^[0-9a-fA-F]{40}$');

  static String? _installedSource(Map value) {
    final sha = value['installed_sha'];
    final source = value['installed_source'];
    if (sha is! String ||
        !_fullGitShaPattern.hasMatch(sha) ||
        source is! String ||
        source.isEmpty ||
        source.contains(RegExp(r'[\s?]'))) {
      return null;
    }
    if (RegExp(r'^git@[a-zA-Z0-9.-]+:[^@]+$').hasMatch(source)) return source;
    final uri = Uri.tryParse(source);
    if (uri == null ||
        uri.host.isEmpty ||
        !const {'http', 'https', 'ssh', 'git'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty &&
            !(uri.scheme == 'ssh' && uri.userInfo == 'git')) {
      return null;
    }
    return source;
  }

  /// Shortens a full 40-character Git SHA to 8 characters (matching Hermes
  /// Desktop's `shortTarget`) while preserving semantic versions and shorter refs.
  static String? formatUpdateTarget(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (_fullGitShaPattern.hasMatch(trimmed)) {
      return trimmed.substring(0, 8);
    }
    return trimmed;
  }

  /// Display label for an available update target: prefers [catalogVersion],
  /// then [updateTarget], then [catalogSha], shortening full Git SHAs to 8 chars.
  String? get displayUpdateTarget =>
      formatUpdateTarget(catalogVersion) ??
      formatUpdateTarget(updateTarget) ??
      formatUpdateTarget(catalogSha);

  bool get enabled => status == ProfilePluginStatus.enabled;
  bool get isUserInstall => source == 'user' || source == 'git';
  bool get hasSettings => settingsSchema.isNotEmpty;
  bool get isWingCompanion =>
      key == 'wing' || name == 'wing' || catalogName == 'wing-companion';

  /// Effective Hermes tracking channel for a Wing installation.
  /// Catalog installs carry [catalogName]; unpinned GitHub installs have
  /// neither [catalogName] nor [pinnedSha]; legacy `--ref` installs carry
  /// [pinnedSha] without [catalogName].
  WingPluginChannel get wingChannel {
    if (catalogName != null && catalogName!.isNotEmpty) {
      return WingPluginChannel.catalog;
    }
    if (pinnedSha != null && pinnedSha!.isNotEmpty) {
      return WingPluginChannel.pinned;
    }
    return WingPluginChannel.githubMain;
  }

  /// Returns the newer release version string (without a leading `v`) available
  /// on [channel] compared to this plugin's installed [version], or `null` if
  /// the installed version is current, ahead, unparseable, or [channel] is
  /// [WingPluginChannel.pinned].
  String? newerVersionForChannel(
    WingPluginChannel channel, {
    String? catalogVersion,
    String? githubVersion,
  }) {
    if (!isUserInstall || !isWingCompanion) return null;
    final candidate = switch (channel) {
      WingPluginChannel.githubMain => githubVersion?.trim(),
      WingPluginChannel.catalog =>
        (catalogVersion != null && catalogVersion.trim().isNotEmpty)
            ? catalogVersion.trim()
            : this.catalogVersion?.trim(),
      WingPluginChannel.pinned => null,
    };
    if (candidate == null || candidate.isEmpty) return null;
    final installedVer = WingPluginVersion.parse(version.trim());
    final candidateVer = WingPluginVersion.parse(candidate);
    if (installedVer == null || candidateVer == null) return null;
    return candidateVer.compareTo(installedVer) > 0 ? candidate : null;
  }

  /// Whether this Wing Companion install has an update available on its
  /// currently tracked channel ([WingPluginChannel.catalog] or
  /// [WingPluginChannel.githubMain]).
  bool hasActiveChannelUpdate({
    String? catalogVersion,
    String? githubVersion,
  }) {
    if (!isUserInstall || !isWingCompanion) return false;
    final channel = wingChannel;
    if (channel == WingPluginChannel.pinned) return false;
    if (newerVersionForChannel(
          channel,
          catalogVersion: catalogVersion,
          githubVersion: githubVersion,
        ) !=
        null) {
      return true;
    }
    return updateAvailable == true;
  }

  /// Whether this user-installed plugin has an available update, combining
  /// Hermes's cached [updateAvailable] flag with active-channel release version
  /// comparison for Wing Companion.
  bool hasAvailableUpdate({
    String? catalogVersion,
    String? githubVersion,
  }) {
    if (!isUserInstall) return false;
    if (isWingCompanion && wingChannel != WingPluginChannel.pinned) {
      return hasActiveChannelUpdate(
        catalogVersion: catalogVersion,
        githubVersion: githubVersion,
      );
    }
    return updateAvailable == true;
  }

  /// Display target for an available update (e.g. `v0.7.2` for a newer Wing
  /// release or [displayUpdateTarget] from Hermes inventory), or `null` when
  /// no update target is known.
  String? availableUpdateTarget({
    String? catalogVersion,
    String? githubVersion,
  }) {
    if (!isUserInstall) return null;
    if (isWingCompanion && wingChannel != WingPluginChannel.pinned) {
      final newer = newerVersionForChannel(
        wingChannel,
        catalogVersion: catalogVersion,
        githubVersion: githubVersion,
      );
      if (newer != null) return 'v$newer';
    }
    return updateAvailable == true ? displayUpdateTarget : null;
  }

  bool sameIdentity(ProfilePlugin other) =>
      key == other.key && name == other.name && source == other.source;

  static ProfilePlugin decode(Object? value) {
    if (value is! Map ||
        value['key'] is! String ||
        (value['key'] as String).isEmpty ||
        value['name'] is! String ||
        (value['name'] as String).isEmpty ||
        value['source'] is! String ||
        value['description'] is! String ||
        value['version'] is! String ||
        value['update_available'] != null &&
            value['update_available'] is! bool) {
      throw const FormatException('Invalid plugin inventory');
    }
    final status = ProfilePluginStatus.values
        .where((status) => status.label == value['status'])
        .firstOrNull;
    if (status == null) {
      throw const FormatException('Invalid plugin status');
    }
    final servers = <PluginServerRow>[];
    if (value['servers'] is List) {
      for (final row in value['servers'] as List) {
        if (row is Map && row['name'] is String && (row['name'] as String).isNotEmpty) {
          servers.add(PluginServerRow.decode(row));
        }
      }
    }
    final settingsSchema = <PluginSettingField>[];
    if (value['settings_schema'] is List) {
      for (final field in value['settings_schema'] as List) {
        if (field is Map &&
            field['key'] is String &&
            (field['key'] as String).isNotEmpty &&
            PluginSettingFieldType.fromWire(field['type']) != null) {
          settingsSchema.add(PluginSettingField.decode(field));
        }
      }
    }
    final tools = value['tools'] is List
        ? (value['tools'] as List).whereType<String>().toList()
        : const <String>[];

    return ProfilePlugin(
      key: value['key'] as String,
      name: value['name'] as String,
      source: value['source'] as String,
      description: value['description'] as String,
      status: status,
      version: value['version'] as String,
      installedSha: _optionalString(value, 'installed_sha'),
      installedSource: _installedSource(value),
      catalogVersion: _optionalString(value, 'catalog_version'),
      catalogSha: _optionalString(value, 'catalog_sha'),
      updateAvailable: value['update_available'] as bool?,
      updateTarget: _optionalString(value, 'update_target'),
      pinnedSha: _optionalString(value, 'pinned_sha'),
      portable: value['portable'] is bool ? value['portable'] as bool : false,
      installDir: value['install_dir'] is String
          ? value['install_dir'] as String
          : '',
      hasDesktopHalf: value['has_desktop_half'] is bool
          ? value['has_desktop_half'] as bool
          : false,
      catalogName: _optionalString(value, 'catalog_name'),
      catalogTier: _optionalString(value, 'catalog_tier'),
      servers: servers,
      settingsSchema: settingsSchema,
      tools: tools,
    );
  }

  static List<ProfilePlugin> inventory(Map<String, dynamic> response) {
    final values = response['plugins'];
    if (values is! List) {
      throw const FormatException('Invalid plugin inventory');
    }
    final rows = values.map(decode).toList();
    if (rows.map((row) => row.key).toSet().length != rows.length) {
      throw const FormatException('Duplicate plugin identity');
    }
    return List.unmodifiable(rows);
  }
}

final class ProfilePluginAcknowledgement {
  const ProfilePluginAcknowledgement({
    required this.key,
    required this.enabled,
    required this.restartRequired,
    this.activation,
  });
  final String key;
  final bool enabled, restartRequired;
  final PluginActivationReceipt? activation;

  static ProfilePluginAcknowledgement decode(
    Map<String, dynamic> response,
    String key,
    bool enabled,
  ) {
    if (response['ok'] != true ||
        response['name'] != key ||
        response['unchanged'] is! bool ||
        response['restart_required'] is! bool ||
        response['gateway_reloaded'] is! bool) {
      throw const FormatException('Plugin change was not acknowledged');
    }
    return ProfilePluginAcknowledgement(
      key: key,
      enabled: enabled,
      restartRequired: response['restart_required'] as bool,
      activation: PluginActivationReceipt.tryDecodeFromResponse(response),
    );
  }
}

/// One security-scan finding returned when a plugin install or update is scan-blocked.
final class PluginScanFinding {
  const PluginScanFinding({
    required this.severity,
    required this.category,
    required this.file,
    required this.line,
    required this.description,
  });

  final String severity;
  final String category;
  final String file;
  final int line;
  final String description;

  static PluginScanFinding decode(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('Invalid plugin scan finding');
    }
    return PluginScanFinding(
      severity: raw['severity'] is String ? raw['severity'] as String : '',
      category: raw['category'] is String ? raw['category'] as String : '',
      file: raw['file'] is String ? raw['file'] as String : '',
      line: raw['line'] is int ? raw['line'] as int : 0,
      description: raw['description'] is String
          ? raw['description'] as String
          : '',
    );
  }
}

enum PluginSingleUpdateKind {
  updated,
  unchanged,
  consentRequired,
  scanBlocked,
}

/// Outcome of updating a single user-installed plugin.
final class PluginSingleUpdateOutcome {
  PluginSingleUpdateOutcome({
    required this.kind,
    required this.name,
    this.sha,
    this.error,
    Map<String, List<String>> delta = const {},
    Iterable<String> deltaLines = const [],
    this.scanVerdict,
    Iterable<PluginScanFinding> scanFindings = const [],
    Iterable<String> warnings = const [],
    this.activation,
  }) : delta = Map.unmodifiable({
         for (final entry in delta.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       deltaLines = List.unmodifiable(deltaLines),
       scanFindings = List.unmodifiable(scanFindings),
       warnings = List.unmodifiable(warnings);

  final PluginSingleUpdateKind kind;
  final String name;
  final String? sha;
  final String? error;
  final Map<String, List<String>> delta;
  final List<String> deltaLines;
  final String? scanVerdict;
  final List<PluginScanFinding> scanFindings;
  final List<String> warnings;
  final PluginActivationReceipt? activation;

  bool get canForceScan =>
      kind == PluginSingleUpdateKind.scanBlocked && scanVerdict == 'caution';

  /// Parses stock Hermes's `plugins.manage update` JSON-RPC scan-block error
  /// report into a structured scan-blocked outcome.
  static PluginSingleUpdateOutcome? tryDecodeScanBlockedError(
    String message, {
    required String fallbackName,
  }) {
    final parsed = _ParsedScanBlock.tryParse(message);
    if (parsed == null) return null;
    return PluginSingleUpdateOutcome(
      kind: PluginSingleUpdateKind.scanBlocked,
      name: fallbackName,
      error: parsed.error,
      scanVerdict: parsed.verdict,
      scanFindings: parsed.findings,
    );
  }

  static PluginSingleUpdateOutcome decode(
    Map<String, dynamic> response,
    String fallbackName,
  ) {
    final name = response['name'] is String && (response['name'] as String).isNotEmpty
        ? response['name'] as String
        : fallbackName;
    final sha = response['sha'] is String ? response['sha'] as String : null;
    final error = response['error'] is String
        ? response['error'] as String
        : null;

    if (response['consent_required'] == true) {
      final rawDelta = response['delta'];
      final delta = <String, List<String>>{};
      if (rawDelta is Map) {
        for (final entry in rawDelta.entries) {
          if (entry.key is String && entry.value is List) {
            delta[entry.key as String] = (entry.value as List)
                .whereType<String>()
                .toList();
          }
        }
      }
      final rawLines = response['delta_lines'];
      final deltaLines = rawLines is List
          ? rawLines.whereType<String>().toList()
          : const <String>[];
      return PluginSingleUpdateOutcome(
        kind: PluginSingleUpdateKind.consentRequired,
        name: name,
        sha: sha,
        error: error,
        delta: delta,
        deltaLines: deltaLines,
      );
    }

    if (response['scan_blocked'] == true) {
      final rawFindings = response['scan_findings'];
      final findings = rawFindings is List
          ? rawFindings.whereType<Map>().map(PluginScanFinding.decode).toList()
          : const <PluginScanFinding>[];
      return PluginSingleUpdateOutcome(
        kind: PluginSingleUpdateKind.scanBlocked,
        name: name,
        sha: sha,
        error: error,
        scanVerdict: response['scan_verdict'] is String
            ? (response['scan_verdict'] as String).toLowerCase()
            : null,
        scanFindings: findings,
      );
    }

    if (response['ok'] != true) {
      throw const FormatException('Plugin update was not acknowledged');
    }

    final unchanged = response['unchanged'] == true;
    final rawWarnings = response['warnings'];
    return PluginSingleUpdateOutcome(
      kind: unchanged
          ? PluginSingleUpdateKind.unchanged
          : PluginSingleUpdateKind.updated,
      name: name,
      sha: sha,
      warnings: rawWarnings is List
          ? rawWarnings.whereType<String>()
          : const [],
      activation: PluginActivationReceipt.tryDecodeFromResponse(response),
    );
  }
}

/// Outcome of removing a user-installed plugin.
final class PluginRemoveOutcome {
  const PluginRemoveOutcome({
    required this.name,
    required this.clearedMemoryProvider,
  });

  final String name;
  final bool clearedMemoryProvider;

  static PluginRemoveOutcome decode(
    Map<String, dynamic> response,
    String fallbackName,
  ) {
    if (response['ok'] != true) {
      throw const FormatException('Plugin removal was not acknowledged');
    }
    final name = response['name'] is String && (response['name'] as String).isNotEmpty
        ? response['name'] as String
        : fallbackName;
    return PluginRemoveOutcome(
      name: name,
      clearedMemoryProvider: response['cleared_memory_provider'] == true,
    );
  }
}

/// One curated Market catalog entry from `GET /api/dashboard/plugins/catalog`.
final class PluginCatalogEntry {
  PluginCatalogEntry({
    required this.name,
    required this.repo,
    required this.sha,
    required this.description,
    required this.tier,
    this.subdir = '',
    Iterable<String> platforms = const [],
    this.title = '',
    this.version = '',
    this.category = '',
    this.maintainer = '',
    this.installed = false,
    this.installedSha,
    this.updateAvailable = false,
    Iterable<String> knownIssues = const [],
    Iterable<String> requiresEnv = const [],
  }) : platforms = List.unmodifiable(platforms),
       knownIssues = List.unmodifiable(knownIssues),
       requiresEnv = List.unmodifiable(requiresEnv),
       _searchIndex = [
         name,
         title,
         if (name == 'wing' || name == 'wing-companion') 'Wing Companion',
         description,
         tier,
         category,
         maintainer,
       ].join(' ').toLowerCase();

  final String name;
  final String repo;
  final String sha;
  final String description;
  final String tier;
  final String subdir;
  final List<String> platforms;
  final String title;
  final String version;
  final String category;
  final String maintainer;
  final bool installed;
  final String? installedSha;
  final bool updateAvailable;
  final List<String> knownIssues;
  final List<String> requiresEnv;
  final String _searchIndex;

  bool get isWingCompanion => name == 'wing' || name == 'wing-companion';
  String get displayTitle {
    if (isWingCompanion &&
        (title.isEmpty || title.trim().toLowerCase() == 'wing')) {
      return 'Wing Companion';
    }
    return title.isNotEmpty ? title : name;
  }
  String get shortSha => sha.length > 7 ? sha.substring(0, 7) : sha;

  bool matches(String normalizedQuery) =>
      normalizedQuery.isEmpty || _searchIndex.contains(normalizedQuery);

  static PluginCatalogEntry decode(Object? raw) {
    if (raw is! Map ||
        raw['name'] is! String ||
        (raw['name'] as String).isEmpty) {
      throw const FormatException('Invalid plugin catalog entry');
    }
    final capabilities = raw['capabilities'];
    final requiresEnv = capabilities is Map && capabilities['requires_env'] is List
        ? (capabilities['requires_env'] as List).whereType<String>()
        : const <String>[];
    return PluginCatalogEntry(
      name: raw['name'] as String,
      repo: raw['repo'] is String ? raw['repo'] as String : '',
      sha: raw['sha'] is String ? raw['sha'] as String : '',
      description: raw['description'] is String
          ? raw['description'] as String
          : '',
      tier: raw['tier'] is String && (raw['tier'] as String).isNotEmpty
          ? raw['tier'] as String
          : 'community',
      subdir: raw['subdir'] is String ? raw['subdir'] as String : '',
      platforms: raw['platforms'] is List
          ? (raw['platforms'] as List).whereType<String>()
          : const [],
      title: raw['title'] is String ? raw['title'] as String : '',
      version: raw['version'] is String ? raw['version'] as String : '',
      category: raw['category'] is String ? raw['category'] as String : '',
      maintainer: raw['maintainer'] is String ? raw['maintainer'] as String : '',
      installed: raw['installed'] == true,
      installedSha: raw['installed_sha'] is String
          ? raw['installed_sha'] as String
          : null,
      updateAvailable: raw['update_available'] == true,
      knownIssues: raw['known_issues'] is List
          ? (raw['known_issues'] as List).whereType<String>()
          : const [],
      requiresEnv: requiresEnv,
    );
  }

  static List<PluginCatalogEntry> decodeCatalog(Map<String, dynamic> response) {
    final raw = response['entries'];
    if (raw is! List) {
      throw const FormatException('Invalid plugin catalog');
    }
    final entries = <PluginCatalogEntry>[];
    for (final row in raw) {
      if (row is Map && row['name'] is String && (row['name'] as String).isNotEmpty) {
        entries.add(decode(row));
      }
    }
    return List.unmodifiable(entries);
  }
}

/// Capability disclosure returned by pre-install `plugins.manage inspect`.
final class PluginCapabilityDisclosure {
  PluginCapabilityDisclosure({
    required Iterable<String> declared,
    required this.hash,
    Map<String, String> descriptions = const {},
  }) : declared = List.unmodifiable(declared),
       descriptions = Map.unmodifiable(descriptions);

  final List<String> declared;
  final String hash;
  final Map<String, String> descriptions;

  bool get isEmpty => declared.isEmpty;
  bool get isNotEmpty => declared.isNotEmpty;

  String descriptionFor(String capabilityId) =>
      descriptions[capabilityId] ?? '';

  /// Builds the wire `capability_consent` object (`{sha, hash}`) for
  /// `plugins.manage install`, or `null` when any required part is absent.
  Map<String, String>? toConsentPayload(String? sha) {
    final trimmedSha = sha?.trim();
    final trimmedHash = hash.trim();
    if (declared.isEmpty ||
        trimmedSha == null ||
        trimmedSha.isEmpty ||
        trimmedHash.isEmpty) {
      return null;
    }
    return {'sha': trimmedSha, 'hash': trimmedHash};
  }

  static PluginCapabilityDisclosure? tryDecode(Object? raw) {
    if (raw is! Map) return null;
    final rawDeclared = raw['declared'];
    final rawHash = raw['hash'];
    if (rawDeclared is! List ||
        rawHash is! String ||
        rawHash.trim().isEmpty) {
      return null;
    }
    final declared = [
      for (final item in rawDeclared)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
    if (declared.isEmpty) return null;
    final descriptions = <String, String>{};
    final rawDescriptions = raw['descriptions'];
    if (rawDescriptions is Map) {
      for (final entry in rawDescriptions.entries) {
        if (entry.key is String && entry.value is String) {
          final key = (entry.key as String).trim();
          final value = (entry.value as String).trim();
          if (key.isNotEmpty && value.isNotEmpty) {
            descriptions[key] = value;
          }
        }
      }
    }
    return PluginCapabilityDisclosure(
      declared: declared,
      hash: rawHash.trim(),
      descriptions: descriptions,
    );
  }
}

/// Structured refusal when Hermes blocks disabling or removing a plugin
/// because it is actively running one or more profiles elsewhere unless
/// retried with `force: true`.
final class PluginRemoteProfileRefusal {
  const PluginRemoteProfileRefusal({
    required this.action,
    required this.pluginName,
    required this.message,
    this.profiles = const [],
  });

  final String action;
  final String pluginName;
  final String message;
  final List<String> profiles;

  static final RegExp _pattern = RegExp(
    r"cannot\s+(disable|remove)\s+plugin\s+'([^']+)'\s+while\s+it\s+is\s+running\s+profiles?\s+(.+?)\s+elsewhere\.",
    caseSensitive: false,
  );
  static final RegExp _quotedProfilePattern = RegExp(r"'([^']+)'");

  static PluginRemoteProfileRefusal? tryParse(
    String? message, {
    String? fallbackAction,
    String? fallbackPluginName,
  }) {
    if (message == null || message.trim().isEmpty) return null;
    final trimmed = message.trim();
    final match = _pattern.firstMatch(trimmed);
    if (match != null) {
      final profiles = [
        for (final m in _quotedProfilePattern.allMatches(match.group(3)!))
          if (m.group(1) != null && m.group(1)!.isNotEmpty) m.group(1)!,
      ];
      return PluginRemoteProfileRefusal(
        action: match.group(1)!.toLowerCase(),
        pluginName: match.group(2)!,
        message: trimmed,
        profiles: List.unmodifiable(profiles),
      );
    }
    final lower = trimmed.toLowerCase();
    if (lower.contains('elsewhere') &&
        lower.contains('profile') &&
        lower.contains('--force')) {
      return PluginRemoteProfileRefusal(
        action:
            fallbackAction ??
            (lower.contains('remove') ? 'remove' : 'disable'),
        pluginName: fallbackPluginName ?? '',
        message: trimmed,
      );
    }
    return null;
  }
}

/// Result of pre-install `plugins.manage` `inspect` (read-only).
final class PluginInspectResult {
  PluginInspectResult({
    required this.ok,
    required this.agent,
    required this.desktop,
    this.agentName,
    this.desktopName,
    this.sha,
    this.capabilities,
    Iterable<String> warnings = const [],
    this.insecure = false,
    this.error,
  }) : warnings = List.unmodifiable(warnings);

  final bool ok;
  final bool agent;
  final bool desktop;
  final String? agentName;
  final String? desktopName;
  final String? sha;
  final PluginCapabilityDisclosure? capabilities;
  final List<String> warnings;
  final bool insecure;
  final String? error;

  String get shortSha =>
      sha == null ? '' : (sha!.length > 10 ? sha!.substring(0, 10) : sha!);

  Map<String, String>? get capabilityConsent =>
      capabilities?.toConsentPayload(sha);

  static PluginInspectResult decode(Map<String, dynamic> response) {
    if (response['ok'] is! bool) {
      throw const FormatException('Invalid plugin inspect result');
    }
    return PluginInspectResult(
      ok: response['ok'] as bool,
      agent: response['agent'] == true,
      desktop: response['desktop'] == true,
      agentName: response['agent_name'] is String
          ? response['agent_name'] as String
          : null,
      desktopName: response['desktop_name'] is String
          ? response['desktop_name'] as String
          : null,
      sha: response['sha'] is String ? response['sha'] as String : null,
      capabilities: PluginCapabilityDisclosure.tryDecode(
        response['capabilities'],
      ),
      warnings: response['warnings'] is List
          ? (response['warnings'] as List).whereType<String>()
          : const [],
      insecure: response['insecure'] == true,
      error: response['error'] is String ? response['error'] as String : null,
    );
  }
}

enum PluginInstallKind { installed, scanBlocked }

/// Result of `plugins.manage` `install`.
final class PluginInstallOutcome {
  PluginInstallOutcome({
    this.kind = PluginInstallKind.installed,
    required this.pluginName,
    required this.enabled,
    this.activation,
    this.error,
    this.scanVerdict,
    Iterable<PluginScanFinding> scanFindings = const [],
    Iterable<String> missingEnv = const [],
    Iterable<String> knownIssues = const [],
    Iterable<String> warnings = const [],
  }) : scanFindings = List.unmodifiable(scanFindings),
       missingEnv = List.unmodifiable(missingEnv),
       knownIssues = List.unmodifiable(knownIssues),
       warnings = List.unmodifiable(warnings);

  final PluginInstallKind kind;
  final String pluginName;
  final bool enabled;
  final PluginActivationReceipt? activation;
  final String? error;
  final String? scanVerdict;
  final List<PluginScanFinding> scanFindings;
  final List<String> missingEnv;
  final List<String> knownIssues;
  final List<String> warnings;

  bool get isScanBlocked => kind == PluginInstallKind.scanBlocked;
  bool get canForceScan =>
      kind == PluginInstallKind.scanBlocked && scanVerdict == 'caution';

  /// Parses stock Hermes's `plugins.manage install` JSON-RPC 5026 scan-block
  /// error report into a structured scan-blocked outcome. Only an explicit
  /// `caution` verdict marks [canForceScan] true; `dangerous` stays blocked.
  static PluginInstallOutcome? tryDecodeScanBlockedError(
    String message, {
    required String fallbackName,
  }) {
    final parsed = _ParsedScanBlock.tryParse(message);
    if (parsed == null) return null;
    return PluginInstallOutcome(
      kind: PluginInstallKind.scanBlocked,
      pluginName: fallbackName,
      enabled: false,
      error: parsed.error,
      scanVerdict: parsed.verdict,
      scanFindings: parsed.findings,
    );
  }

  static PluginInstallOutcome decode(
    Map<String, dynamic> response, {
    String? fallbackName,
  }) {
    if (response['scan_blocked'] == true) {
      final rawFindings = response['scan_findings'];
      final findings = rawFindings is List
          ? rawFindings.whereType<Map>().map(PluginScanFinding.decode).toList()
          : const <PluginScanFinding>[];
      final name = response['plugin_name'] is String &&
              (response['plugin_name'] as String).isNotEmpty
          ? response['plugin_name'] as String
          : response['name'] is String && (response['name'] as String).isNotEmpty
          ? response['name'] as String
          : (fallbackName != null && fallbackName.isNotEmpty
                ? fallbackName
                : 'plugin');
      return PluginInstallOutcome(
        kind: PluginInstallKind.scanBlocked,
        pluginName: name,
        enabled: false,
        error: response['error'] is String ? response['error'] as String : null,
        scanVerdict: response['scan_verdict'] is String
            ? (response['scan_verdict'] as String).toLowerCase()
            : null,
        scanFindings: findings,
      );
    }
    if (response['ok'] != true) {
      throw const FormatException('Plugin install was not acknowledged');
    }
    final name = response['plugin_name'] is String &&
            (response['plugin_name'] as String).isNotEmpty
        ? response['plugin_name'] as String
        : response['name'] is String && (response['name'] as String).isNotEmpty
        ? response['name'] as String
        : throw const FormatException('Missing installed plugin name');
    return PluginInstallOutcome(
      pluginName: name,
      enabled: response['enabled'] != false,
      activation: PluginActivationReceipt.tryDecodeFromResponse(response),
      missingEnv: response['missing_env'] is List
          ? (response['missing_env'] as List).whereType<String>()
          : const [],
      knownIssues: response['known_issues'] is List
          ? (response['known_issues'] as List).whereType<String>()
          : const [],
      warnings: response['warnings'] is List
          ? (response['warnings'] as List).whereType<String>()
          : const [],
    );
  }
}

final class _ParsedScanBlock {
  const _ParsedScanBlock({
    required this.error,
    required this.verdict,
    required this.findings,
  });

  final String error;
  final String verdict;
  final List<PluginScanFinding> findings;

  static final RegExp _headerPattern = RegExp(
    r'security scan blocked plugin (?:install|update):',
    caseSensitive: false,
  );
  static final RegExp _verdictHeaderPattern = RegExp(
    r'Verdict:\s*(CAUTION|DANGEROUS|SAFE)\b',
    caseSensitive: false,
  );
  static final RegExp _verdictSummaryPattern = RegExp(
    r'\b(caution|dangerous)\s+verdict\b',
    caseSensitive: false,
  );
  static final RegExp _findingLinePattern = RegExp(
    r'^\s*(CRITICAL|HIGH|MEDIUM|LOW)\s+(\S+)\s+(.+?):(\d+)\s+"(.*)"\s*$',
  );

  static _ParsedScanBlock? tryParse(String message) {
    final trimmed = message.trim();
    if (!_headerPattern.hasMatch(trimmed)) return null;
    final verdictMatch =
        _verdictHeaderPattern.firstMatch(trimmed) ??
        _verdictSummaryPattern.firstMatch(trimmed);
    final verdict = verdictMatch?.group(1)?.toLowerCase() ?? 'blocked';
    final findings = <PluginScanFinding>[];
    for (final rawLine in trimmed.split('\n')) {
      final match = _findingLinePattern.firstMatch(rawLine);
      if (match == null) continue;
      findings.add(
        PluginScanFinding(
          severity: match.group(1)!.toLowerCase(),
          category: match.group(2)!,
          file: match.group(3)!.trim(),
          line: int.tryParse(match.group(4)!) ?? 0,
          description: match.group(5)!,
        ),
      );
    }
    return _ParsedScanBlock(
      error: trimmed,
      verdict: verdict,
      findings: findings,
    );
  }
}

/// Profile-level `plugins.auto_apply` configuration.
final class PluginAutoUpdateState {
  const PluginAutoUpdateState({
    required this.autoApply,
    this.checkHours,
  });

  final bool autoApply;
  final double? checkHours;

  static PluginAutoUpdateState decode(Map<String, dynamic> response) {
    if (response['auto_apply'] is! bool) {
      throw const FormatException('Invalid auto-update state');
    }
    final rawHours = response['check_hours'];
    return PluginAutoUpdateState(
      autoApply: response['auto_apply'] as bool,
      checkHours: rawHours is num && rawHours.isFinite
          ? rawHours.toDouble()
          : null,
    );
  }
}

String? _optionalString(Map value, String key) {
  final field = value[key];
  if (field != null && field is! String) {
    throw const FormatException('Invalid plugin metadata');
  }
  return field as String?;
}

enum PluginUpdateStatus {
  updated('Updated'),
  current('Already current'),
  failed('Failed'),
  needsReview('Needs review');

  const PluginUpdateStatus(this.label);
  final String label;
}

final class PluginUpdateResult {
  const PluginUpdateResult(this.name, this.status, this.detail);
  final String name, detail;
  final PluginUpdateStatus status;
}

final class PluginUpdateSkip {
  const PluginUpdateSkip(this.name, this.reason);
  final String name, reason;
}

/// One concrete `hermes plugins ...` CLI command Hermes asked the user to
/// review and run in a terminal (for example, updates declaring new Python
/// dependencies that stock Hermes restricts to interactive terminal review).
final class PluginTerminalAction {
  const PluginTerminalAction({
    required this.pluginName,
    required this.command,
    required this.reason,
  });

  final String pluginName;
  final String command;
  final String reason;

  static final RegExp _commandPattern = RegExp(
    r'`(hermes plugins [^`\r\n]+)`',
  );
  static final RegExp _unsafeOrTemplatePattern = RegExp(r'[<>;|&$\r\n`]');
  static final RegExp _safePluginKeyPattern = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._-]*$',
  );

  bool get isAdopt => command.startsWith('hermes plugins adopt ');

  String promptForProfile(String profileName) => isAdopt
      ? 'I reviewed and approved adopting this plugin into Hermes provenance for profile "$profileName".\n\n'
            'Plugin: $pluginName\n'
            'Details from Hermes: $reason\n\n'
            'Please run `$command` in a terminal on the host so Hermes can track future updates. '
            'If the plugin directory is not a git clone with an origin remote, tell me how to reinstall it cleanly from its Git URL and report the result.'
      : 'I reviewed and approved this plugin update for profile "$profileName".\n\n'
            'Plugin: $pluginName\n'
            'Details from Hermes: $reason\n\n'
            'Please run `$command` in a terminal on the host (confirming the approved '
            'dependency or capability prompt if asked) and report the result.';

  static PluginTerminalAction? tryExtract({
    required String pluginName,
    required String? message,
  }) {
    if (message == null || message.trim().isEmpty) return null;
    final match = _commandPattern.firstMatch(message);
    if (match == null) return null;
    final command = match.group(1)!.trim();
    if (command.isEmpty || _unsafeOrTemplatePattern.hasMatch(command)) {
      return null;
    }
    return PluginTerminalAction(
      pluginName: pluginName,
      command: command,
      reason: message.trim(),
    );
  }

  /// Builds a terminal handoff for a skipped plugin with no provenance so the
  /// user can approve running `hermes plugins adopt <key>` in Hermes chat.
  static PluginTerminalAction? tryAdoptSkipped({
    required String pluginKey,
    required String pluginName,
    required String? reason,
  }) {
    if (reason == null || !reason.toLowerCase().contains('no provenance')) {
      return null;
    }
    final key = pluginKey.trim();
    if (key.isEmpty || !_safePluginKeyPattern.hasMatch(key)) {
      return null;
    }
    return PluginTerminalAction(
      pluginName: pluginName.trim().isEmpty ? key : pluginName.trim(),
      command: 'hermes plugins adopt $key',
      reason: reason.trim(),
    );
  }
}

/// A completed batch can contain failures and skipped installs. It makes no
/// promise that every plugin changed or that all new code is active now.
final class PluginMaintenanceResult {
  PluginMaintenanceResult._(this.results, this.skipped, this.current);
  final List<PluginUpdateResult> results;
  final List<PluginUpdateSkip> skipped;
  final int current;
  bool get needsReview =>
      results.any((row) => row.status == PluginUpdateStatus.needsReview);
  int get alreadyCurrent =>
      current +
      results.where((row) => row.status == PluginUpdateStatus.current).length;
  int get updated =>
      results.where((row) => row.status == PluginUpdateStatus.updated).length;

  /// Replaces a stale maintenance entry after a single-plugin update succeeds.
  PluginMaintenanceResult withResolvedPlugin({
    required String key,
    required String name,
    required bool updated,
  }) {
    bool matches(String entryName) => entryName == key || entryName == name;
    final hasMatch =
        results.any((row) => matches(row.name)) ||
        skipped.any((row) => matches(row.name));
    if (!hasMatch) return this;
    final nextStatus = updated
        ? PluginUpdateStatus.updated
        : PluginUpdateStatus.current;
    final nextResults = [
      for (final row in results)
        matches(row.name) ? PluginUpdateResult(row.name, nextStatus, '') : row,
    ];
    final nextSkipped = [
      for (final row in skipped)
        if (!matches(row.name)) row,
    ];
    return PluginMaintenanceResult._(
      List.unmodifiable(nextResults),
      List.unmodifiable(nextSkipped),
      current,
    );
  }

  factory PluginMaintenanceResult.decode(Map<String, dynamic> response) {
    final raw = response['results'], skipped = response['skipped'];
    final current = response['current'];
    if (raw is! List || skipped is! List || current is! int || current < 0) {
      throw const FormatException('Invalid plugin update result');
    }
    final names = <String>{};
    String name(Map row) {
      final name = row['name'];
      if (name is! String || name.isEmpty || !names.add(name)) {
        throw const FormatException('Invalid plugin update identity');
      }
      return name;
    }

    final results = <PluginUpdateResult>[];
    for (final row in raw) {
      if (row is! Map || row['detail'] is! String) {
        throw const FormatException('Invalid plugin update row');
      }
      final status = switch (row['status']) {
        'updated' => PluginUpdateStatus.updated,
        'current' => PluginUpdateStatus.current,
        'failed' => PluginUpdateStatus.failed,
        'needs_review' => PluginUpdateStatus.needsReview,
        _ => throw const FormatException('Invalid plugin update status'),
      };
      results.add(
        PluginUpdateResult(name(row), status, row['detail'] as String),
      );
    }
    final skips = <PluginUpdateSkip>[];
    for (final row in skipped) {
      if (row is! Map || row['reason'] is! String) {
        throw const FormatException('Invalid skipped plugin');
      }
      skips.add(PluginUpdateSkip(name(row), row['reason'] as String));
    }
    return PluginMaintenanceResult._(
      List.unmodifiable(results),
      List.unmodifiable(skips),
      current,
    );
  }
}

/// One skill provided by an installed plugin bundle, with its live profile
/// enabled state and optional on-disk SKILL.md path for viewing.
final class PluginBundledSkill {
  const PluginBundledSkill({
    required this.qualifiedName,
    required this.bareName,
    required this.description,
    required this.enabled,
    this.sourcePath,
    this.hasLocalCopy = false,
  });

  final String qualifiedName;
  final String bareName;
  final String description;
  final bool enabled;
  final String? sourcePath;
  final bool hasLocalCopy;

  bool matches(String normalizedQuery) =>
      normalizedQuery.isEmpty ||
      bareName.toLowerCase().contains(normalizedQuery) ||
      qualifiedName.toLowerCase().contains(normalizedQuery) ||
      description.toLowerCase().contains(normalizedQuery);
}

/// Active in-flight plugin installation state observed by both the dedicated
/// Installing screen and Agent plugins' pinned fallback banner.
final class ActivePluginInstall {
  const ActivePluginInstall({
    required this.displayName,
    required this.sourceLabel,
    required this.startedAt,
    this.inspectedSha,
    this.cautionAccepted = false,
  });

  final String displayName;
  final String sourceLabel;
  final DateTime startedAt;
  final String? inspectedSha;
  final bool cautionAccepted;

  String get shortSha => inspectedSha == null
      ? ''
      : (inspectedSha!.length > 7
            ? inspectedSha!.substring(0, 7)
            : inspectedSha!);
}

enum ProfilePluginsPhase {
  idle,
  loading,
  saving,
  updating,
  inspecting,
  installing,
  removing,
}

final class ProfilePluginsState {
  ProfilePluginsState({
    required this.hasObservation,
    required Iterable<ProfilePlugin> rows,
    required this.phase,
    required this.verified,
    required this.error,
    required this.retryable,
    required this.acknowledgement,
    required this.maintenance,
    this.remoteProfileRefusal,
    this.autoUpdate,
    this.autoUpdateLoading = false,
    this.autoUpdateLoaded = false,
    Iterable<PluginCatalogEntry> catalog = const [],
    this.catalogLoaded = false,
    this.catalogLoading = false,
    this.catalogError,
    Map<String, PluginActivationReceipt> activations = const {},
    this.activeInstall,
    Set<String> disabledSkills = const {},
    this.wingCards,
    this.wingCardsLoading = false,
    this.wingCardsError,
    this.busyWingToolset,
    this.wingGithubVersion,
  }) : rows = List.unmodifiable(rows),
       catalog = List.unmodifiable(catalog),
       activations = Map.unmodifiable(activations),
       disabledSkills = Set.unmodifiable(disabledSkills);

  final List<ProfilePlugin> rows;
  final ProfilePluginsPhase phase;
  final bool verified, retryable;
  final bool hasObservation;
  final String? error;
  final PluginRemoteProfileRefusal? remoteProfileRefusal;
  final ProfilePluginAcknowledgement? acknowledgement;
  final PluginMaintenanceResult? maintenance;
  final PluginAutoUpdateState? autoUpdate;
  final bool autoUpdateLoading;
  final bool autoUpdateLoaded;
  final List<PluginCatalogEntry> catalog;
  final bool catalogLoaded;
  final bool catalogLoading;
  final String? catalogError;
  final Map<String, PluginActivationReceipt> activations;
  final ActivePluginInstall? activeInstall;
  final Set<String> disabledSkills;
  final WingPluginCardsState? wingCards;
  final bool wingCardsLoading;
  final String? wingCardsError;
  final String? busyWingToolset;
  final String? wingGithubVersion;

  bool get busy => phase != ProfilePluginsPhase.idle;
  bool get canToggle => verified && !busy;
  bool get canRefresh => !busy;
  bool get canUpdate => verified && !busy && rows.isNotEmpty;

  ProfilePlugin? pluginByKey(String key) =>
      rows.where((row) => row.key == key).firstOrNull;

  ProfilePlugin? pluginByKeyOrName(String id) =>
      pluginByKey(id) ?? rows.where((row) => row.name == id).firstOrNull;

  PluginUpdateResult? maintenanceResultFor(ProfilePlugin plugin) => maintenance
      ?.results
      .where((row) => row.name == plugin.key || row.name == plugin.name)
      .firstOrNull;

  PluginUpdateSkip? maintenanceSkipFor(ProfilePlugin plugin) => maintenance
      ?.skipped
      .where((row) => row.name == plugin.key || row.name == plugin.name)
      .firstOrNull;

  PluginActivationReceipt? activationFor(String key) => activations[key];

  bool isSkillDisabled(String qualifiedName) {
    if (disabledSkills.contains(qualifiedName)) return true;
    final colon = qualifiedName.indexOf(':');
    if (colon >= 0) {
      final bare = qualifiedName.substring(colon + 1);
      if (disabledSkills.contains(bare)) return true;
    }
    return false;
  }
}
