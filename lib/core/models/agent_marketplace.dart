import 'package:flutter/foundation.dart';

/// Reserved Hermes profile names (matches `hermes_cli/profiles.py`).
const Set<String> _reservedProfileNames = {
  'hermes',
  'default',
  'test',
  'tmp',
  'root',
  'sudo',
  'chat',
  'model',
  'gateway',
  'setup',
  'whatsapp',
  'login',
  'logout',
  'status',
  'cron',
  'doctor',
  'dump',
  'config',
  'pairing',
  'skills',
  'tools',
  'mcp',
  'connectors',
  'sessions',
  'insights',
  'version',
  'update',
  'uninstall',
  'profile',
  'plugins',
  'acp',
};

final RegExp _profileSlugPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');
final RegExp _fullHexShaPattern = RegExp(r'^[0-9a-f]{40}$');
final RegExp _nonPrintablePattern = RegExp(
  r'[\x00-\x1F\x7F-\x9F\u2028\u2029]',
);

/// One example starter prompt advertised by a catalog agent or installed copy.
@immutable
class AgentStarterPrompt {
  const AgentStarterPrompt({required this.label, required this.prompt});

  final String label;
  final String prompt;

  static AgentStarterPrompt? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final label = _trimmed(raw['label']);
    final prompt = _trimmed(raw['prompt']);
    if (label == null || prompt == null) return null;
    return AgentStarterPrompt(label: label, prompt: prompt);
  }
}

/// One declared skill, playbook, connector, plugin, env var or routine item
/// shown in pre-install catalog cards and detail sheets.
@immutable
class AgentCatalogDeclaration {
  const AgentCatalogDeclaration({
    required this.name,
    this.title,
    this.description,
    this.required = false,
    this.schedule,
    this.deliver,
    this.ref,
  });

  final String name;
  final String? title;
  final String? description;
  final bool required;
  final String? schedule;
  final String? deliver;
  final String? ref;

  String get displayLabel => title ?? name;

  static AgentCatalogDeclaration? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final name =
        _trimmed(raw['name']) ?? _trimmed(raw['slug']) ?? _trimmed(raw['id']);
    if (name == null) return null;
    return AgentCatalogDeclaration(
      name: name,
      title: _trimmed(raw['title']),
      description: _trimmed(raw['description']),
      required: raw['required'] == true,
      schedule: _trimmed(raw['schedule']),
      deliver: _trimmed(raw['deliver']),
      ref: _trimmed(raw['ref']),
    );
  }
}

/// One curated agent listing from stock `GET /api/profiles/catalog`.
@immutable
class AgentCatalogEntry {
  AgentCatalogEntry({
    required this.id,
    required this.title,
    required this.description,
    required this.tier,
    required this.category,
    required this.maintainer,
    this.version,
    this.sha,
    this.shaShort,
    this.repo,
    this.docsUrl,
    this.image,
    this.requiresHermes,
    this.bundled = false,
    this.featured,
    Iterable<String> toolsets = const [],
    Iterable<String> tags = const [],
    Iterable<AgentStarterPrompt> starters = const [],
    Iterable<AgentCatalogDeclaration> skills = const [],
    Iterable<AgentCatalogDeclaration> plugins = const [],
    Iterable<AgentCatalogDeclaration> routines = const [],
    Iterable<AgentCatalogDeclaration> connectors = const [],
    Iterable<AgentCatalogDeclaration> mcpServers = const [],
    Iterable<AgentCatalogDeclaration> envRequires = const [],
  }) : toolsets = List.unmodifiable(toolsets),
       tags = List.unmodifiable(tags),
       starters = List.unmodifiable(starters),
       skills = List.unmodifiable(skills),
       plugins = List.unmodifiable(plugins),
       routines = List.unmodifiable(routines),
       connectors = List.unmodifiable(connectors),
       mcpServers = List.unmodifiable(mcpServers),
       envRequires = List.unmodifiable(envRequires);

  final String id;
  final String title;
  final String description;
  final String tier; // 'official' | 'verified' | 'community'
  final String category;
  final String maintainer;
  final String? version;
  final String? sha;
  final String? shaShort;
  final String? repo;
  final String? docsUrl;
  final String? image;
  final String? requiresHermes;
  final bool bundled;
  final int? featured;
  final List<String> toolsets;
  final List<String> tags;
  final List<AgentStarterPrompt> starters;
  final List<AgentCatalogDeclaration> skills;
  final List<AgentCatalogDeclaration> plugins;
  final List<AgentCatalogDeclaration> routines;
  final List<AgentCatalogDeclaration> connectors;
  final List<AgentCatalogDeclaration> mcpServers;
  final List<AgentCatalogDeclaration> envRequires;

  String get tierLabel => switch (tier) {
    'official' => 'Official',
    'verified' => 'Verified',
    _ => 'Community',
  };

  bool get isOfficial => tier == 'official';
  bool get isCommunity => tier == 'community';

  String? get shortCommit {
    if (shaShort != null && shaShort!.isNotEmpty) return shaShort;
    if (sha != null && sha!.length >= 7) return sha!.substring(0, 7);
    return null;
  }

  bool matchesQuery(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    return title.toLowerCase().contains(q) ||
        id.toLowerCase().contains(q) ||
        description.toLowerCase().contains(q) ||
        category.toLowerCase().contains(q) ||
        maintainer.toLowerCase().contains(q) ||
        tags.any((t) => t.toLowerCase().contains(q));
  }

  static AgentCatalogEntry? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _trimmed(raw['name']) ?? _trimmed(raw['id']);
    if (id == null) return null;
    final title = _trimmed(raw['title']) ?? id;
    final description = _trimmed(raw['description']) ?? '';
    final tier = _trimmed(raw['tier'])?.toLowerCase() ?? 'community';
    final category = _trimmed(raw['category']) ?? 'general';
    final maintainer = _trimmed(raw['maintainer']) ?? 'Community';
    final sha = _trimmed(raw['sha']);
    return AgentCatalogEntry(
      id: id,
      title: title,
      description: description,
      tier: const {'official', 'verified', 'community'}.contains(tier)
          ? tier
          : 'community',
      category: category,
      maintainer: maintainer,
      version: _trimmed(raw['version']),
      sha: sha,
      shaShort: _trimmed(raw['shaShort']) ?? _trimmed(raw['sha_short']),
      repo: _trimmed(raw['repo']),
      docsUrl: _trimmed(raw['docsUrl']) ?? _trimmed(raw['docs_url']),
      image: _trimmed(raw['image']),
      requiresHermes:
          _trimmed(raw['requiresHermes']) ?? _trimmed(raw['requires_hermes']),
      bundled: raw['bundled'] == true,
      featured: raw['featured'] is int ? raw['featured'] as int : null,
      toolsets: _stringList(raw['toolsets']),
      tags: _stringList(raw['tags']),
      starters: _parseList(raw['starters'], AgentStarterPrompt.tryParse),
      skills: [
        ..._parseList(raw['skills'], AgentCatalogDeclaration.tryParse),
        ..._parseList(raw['playbooks'], AgentCatalogDeclaration.tryParse),
      ],
      plugins: _parseList(raw['plugins'], AgentCatalogDeclaration.tryParse),
      routines: _parseList(raw['routines'], AgentCatalogDeclaration.tryParse),
      connectors: _parseList(
        raw['connectors'],
        AgentCatalogDeclaration.tryParse,
      ),
      mcpServers: _parseList(
        raw['mcpServers'] ?? raw['mcp_servers'],
        AgentCatalogDeclaration.tryParse,
      ),
      envRequires: _parseList(
        raw['envRequires'] ?? raw['env_requires'],
        AgentCatalogDeclaration.tryParse,
      ),
    );
  }
}

/// One profile installed from the Agents Marketplace.
@immutable
class InstalledCatalogAgent {
  InstalledCatalogAgent({
    required this.id,
    required this.name,
    this.displayName,
    this.version,
    this.tier,
    this.description,
    this.recalled,
    this.recalledPaused = false,
    Iterable<AgentStarterPrompt> starters = const [],
  }) : starters = List.unmodifiable(starters);

  final String id;
  final String name;
  final String? displayName;
  final String? version;
  final String? tier;
  final String? description;
  final String? recalled;
  final bool recalledPaused;
  final List<AgentStarterPrompt> starters;

  String get title => displayName ?? name;
  bool get isRecalled => recalled != null && recalled!.isNotEmpty;

  bool matchesQuery(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    return title.toLowerCase().contains(q) ||
        name.toLowerCase().contains(q) ||
        id.toLowerCase().contains(q) ||
        (description?.toLowerCase().contains(q) ?? false);
  }

  static InstalledCatalogAgent? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _trimmed(raw['id']);
    final name = _trimmed(raw['name']);
    if (id == null || name == null) return null;
    return InstalledCatalogAgent(
      id: id,
      name: name,
      displayName: _trimmed(raw['display_name']),
      version: _trimmed(raw['version']),
      tier: _trimmed(raw['tier']),
      description: _trimmed(raw['description']),
      recalled: _trimmed(raw['recalled']),
      recalledPaused: raw['recalled_paused'] == true,
      starters: _parseList(raw['starters'], AgentStarterPrompt.tryParse),
    );
  }
}

/// Whether the active profile's model API key can be copied to a new copy.
/// Never carries the key itself, only the optional environment variable name.
@immutable
class CatalogModelKeyOffer {
  const CatalogModelKeyOffer({this.envName});
  final String? envName;

  String get description => envName != null && envName!.isNotEmpty
      ? 'Copies $envName from your active profile to this agent only.'
      : 'Copies your active profile’s configured model key to this agent only.';

  static CatalogModelKeyOffer? tryParse(Object? raw) {
    if (raw is! Map) return null;
    return CatalogModelKeyOffer(envName: _trimmed(raw['name']));
  }
}

/// Snapshot returned by `GET /api/profiles/catalog`.
@immutable
class AgentCatalogSnapshot {
  AgentCatalogSnapshot({
    required Iterable<AgentCatalogEntry> entries,
    required Iterable<InstalledCatalogAgent> installed,
    this.modelKey,
  }) : entries = List.unmodifiable(entries),
       installed = List.unmodifiable(installed);

  final List<AgentCatalogEntry> entries;
  final List<InstalledCatalogAgent> installed;
  final CatalogModelKeyOffer? modelKey;

  List<InstalledCatalogAgent> copiesOf(String catalogId) => [
    for (final copy in installed)
      if (copy.id == catalogId) copy,
  ];

  InstalledCatalogAgent? copyByProfileName(String profileName) {
    for (final copy in installed) {
      if (copy.name == profileName) return copy;
    }
    return null;
  }

  AgentCatalogEntry? entryById(String catalogId) {
    for (final entry in entries) {
      if (entry.id == catalogId) return entry;
    }
    return null;
  }

  /// Centralized update eligibility matching stock Hermes `Version(entry) > Version(installed)`.
  bool hasUpdateForCopy(InstalledCatalogAgent copy) {
    if (copy.isRecalled) return false;
    final entry = entryById(copy.id);
    if (entry == null) return false;
    final target = entry.version?.trim();
    final current = copy.version?.trim();
    if (target == null || target.isEmpty || current == null || current.isEmpty) {
      return false;
    }
    return isCatalogVersionNewer(candidate: target, installed: current);
  }

  List<InstalledCatalogAgent> copiesWithUpdate(String catalogId) => [
    for (final copy in copiesOf(catalogId))
      if (hasUpdateForCopy(copy)) copy,
  ];

  /// Installed copies whose catalog listing was delisted or recalled.
  List<InstalledCatalogAgent> get delistedInstalledCopies => [
    for (final copy in installed)
      if (entryById(copy.id) == null) copy,
  ];

  /// Suggests a unique, non-default, stock-valid (<= 64 char) profile slug for [catalogId].
  String suggestedCopyName(
    String catalogId, {
    Set<String> existingProfileNames = const {},
  }) {
    final taken = {
      ..._reservedProfileNames,
      ...existingProfileNames.map((n) => n.toLowerCase()),
      ...installed.map((i) => i.name.toLowerCase()),
    };
    final base = normalizeCatalogProfileSlug(catalogId);
    if (!taken.contains(base) && validateCatalogProfileName(base) == null) {
      return base;
    }
    for (var i = 2; i < 1000; i++) {
      final suffix = '-$i';
      final maxPrefix = 64 - suffix.length;
      final prefix = base.length > maxPrefix
          ? base.substring(0, maxPrefix).replaceAll(RegExp(r'[-_]+$'), '')
          : base;
      final candidate = '${prefix.isEmpty ? 'agent' : prefix}$suffix';
      if (!taken.contains(candidate) &&
          validateCatalogProfileName(candidate) == null) {
        return candidate;
      }
    }
    return 'agent-copy';
  }

  static AgentCatalogSnapshot decode(Map<String, dynamic> response) {
    final rawInstalled = response['installed'];
    if (rawInstalled is! List) {
      throw const FormatException('Invalid agent catalog installed list');
    }
    final rawEntries = response['entries'];
    if (rawEntries != null && rawEntries is! List) {
      throw const FormatException('Invalid agent catalog entries list');
    }
    return AgentCatalogSnapshot(
      entries: _parseList(rawEntries, AgentCatalogEntry.tryParse),
      installed: _parseList(rawInstalled, InstalledCatalogAgent.tryParse),
      modelKey: CatalogModelKeyOffer.tryParse(response['model_key']),
    );
  }
}

/// Backend plugin dependency state for an installed copy or pending update.
@immutable
class CatalogPluginReport {
  CatalogPluginReport({
    required this.profile,
    required this.name,
    required this.ref,
    required this.required,
    required this.status,
    required this.catalogRef,
    required this.identifier,
    required this.installed,
    required this.enabled,
    required this.ready,
    this.action,
    this.attempt,
    this.title,
    this.description,
    this.installedRef,
    this.pluginKey,
    this.removedReason,
    Iterable<String> knownIssues = const [],
    Iterable<String> requiresEnv = const [],
    Iterable<String> missingEnv = const [],
    Iterable<String> pendingCapabilities = const [],
    Map<String, String> pendingCapabilityDescriptions = const {},
  }) : knownIssues = List.unmodifiable(knownIssues),
       requiresEnv = List.unmodifiable(requiresEnv),
       missingEnv = List.unmodifiable(missingEnv),
       pendingCapabilities = List.unmodifiable(pendingCapabilities),
       pendingCapabilityDescriptions = Map.unmodifiable(
         pendingCapabilityDescriptions,
       );

  final String profile;
  final String name;
  final String ref;
  final bool required;
  final String status;
  final String? action;
  final String? attempt;
  final String catalogRef;
  final String identifier;
  final String? title;
  final String? description;
  final String? installedRef;
  final String? pluginKey;
  final String? removedReason;
  final bool installed;
  final bool enabled;
  final bool ready;
  final List<String> knownIssues;
  final List<String> requiresEnv;
  final List<String> missingEnv;
  final List<String> pendingCapabilities;
  final Map<String, String> pendingCapabilityDescriptions;

  String get displayName => title ?? name;
  bool get isRemoved =>
      status == 'recalled' || (removedReason != null && removedReason!.isNotEmpty);
  bool get hasValidRef => _fullHexShaPattern.hasMatch(ref);
  bool get hasValidInstalledRef =>
      installedRef != null && _fullHexShaPattern.hasMatch(installedRef!);
  bool get canPrepareInstall => action == 'review_install' && hasValidRef;
  bool get canPrepareEnable => action == 'review_enable' && hasValidRef;
  bool get needsConfigure => action == 'configure';
  bool get needsApproval => action == 'review_capabilities' && pendingCapabilities.isNotEmpty;
  bool get canApprove => needsApproval && hasValidRef && hasValidInstalledRef;
  bool get needsRestart => attempt == 'restart_required';
  bool get isUncertain => attempt == 'uncertain';
  String get shortRef => ref.length >= 7 ? ref.substring(0, 7) : ref;

  static CatalogPluginReport? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final name = _trimmed(raw['name']);
    final ref = _trimmed(raw['ref']) ?? '';
    if (name == null) return null;
    final rawDesc = raw['pending_capability_descriptions'];
    final capDescriptions = <String, String>{};
    if (rawDesc is Map) {
      for (final entry in rawDesc.entries) {
        final k = _trimmed(entry.key);
        final v = _trimmed(entry.value);
        if (k != null && v != null) capDescriptions[k] = v;
      }
    }
    return CatalogPluginReport(
      profile: _trimmed(raw['profile']) ?? '',
      name: name,
      ref: ref,
      required: raw['required'] == true,
      status: _trimmed(raw['status']) ?? 'unknown',
      action: _trimmed(raw['action']),
      attempt: _trimmed(raw['attempt']),
      catalogRef: _trimmed(raw['catalog_ref']) ?? ref,
      identifier: _trimmed(raw['identifier']) ?? name,
      title: _trimmed(raw['title']),
      description: _trimmed(raw['description']),
      installedRef: _trimmed(raw['installed_ref']),
      pluginKey: _trimmed(raw['plugin_key']),
      removedReason: _trimmed(raw['removed_reason']),
      installed: raw['installed'] == true,
      enabled: raw['enabled'] == true,
      ready: raw['ready'] == true,
      knownIssues: _stringList(raw['known_issues']),
      requiresEnv: _stringList(raw['requires_env']),
      missingEnv: _stringList(raw['missing_env']),
      pendingCapabilities: _stringList(raw['pending_capabilities']),
      pendingCapabilityDescriptions: capDescriptions,
    );
  }
}

/// One key, connector or MCP requirement reported by `GET /api/profiles/catalog/setup`.
@immutable
class CatalogRequirement {
  CatalogRequirement({
    required this.kind,
    required this.name,
    required this.title,
    required this.description,
    required this.required,
    required this.status,
    Iterable<String> missingEnv = const [],
    this.url,
    this.command,
    Iterable<String> args = const [],
    Map<String, String> env = const {},
    Map<String, String> headers = const {},
    this.enabled,
  }) : missingEnv = List.unmodifiable(missingEnv),
       args = List.unmodifiable(args),
       env = Map.unmodifiable(env),
       headers = Map.unmodifiable(headers);

  final String kind; // 'env' | 'connector' | 'mcp'
  final String name;
  final String title;
  final String description;
  final bool required;
  final String status; // 'ready' | 'needs_setup' | 'unknown'
  final List<String> missingEnv;
  final String? url;
  final String? command;
  final List<String> args;
  final Map<String, String> env;
  final Map<String, String> headers;
  final bool? enabled;

  bool get isReady => status == 'ready';
  bool get needsSetup => status == 'needs_setup';
  bool get isMcp => kind == 'mcp';

  String? get commandLine {
    if (command == null || command!.isEmpty) return null;
    if (args.isEmpty) return command;
    return '$command ${args.join(' ')}';
  }

  static CatalogRequirement? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final kind = _trimmed(raw['kind']);
    final name = _trimmed(raw['name']);
    if (kind == null || name == null) return null;
    return CatalogRequirement(
      kind: kind,
      name: name,
      title: _trimmed(raw['title']) ?? name,
      description: _trimmed(raw['description']) ?? '',
      required: raw['required'] == true,
      status: _trimmed(raw['status']) ?? 'unknown',
      missingEnv: _stringList(raw['missing_env']),
      url: _trimmed(raw['url']),
      command: _trimmed(raw['command']),
      args: _stringList(raw['args']),
      env: _stringMap(raw['env']),
      headers: _stringMap(raw['headers']),
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : null,
    );
  }
}

/// One routine modified or paused by a catalog update.
@immutable
class CatalogRoutineChange {
  CatalogRoutineChange({
    required this.id,
    required this.name,
    required this.active,
    required this.pauses,
    required this.canKeep,
    Map<String, String> before = const {},
    Map<String, String> after = const {},
    Iterable<String> files = const [],
  }) : before = Map.unmodifiable(before),
       after = Map.unmodifiable(after),
       files = List.unmodifiable(files);

  final String id;
  final String name;
  final bool active;
  final bool pauses;
  final bool canKeep;
  final Map<String, String> before;
  final Map<String, String> after;
  final List<String> files;

  List<String> get changedFields {
    final keys = {...before.keys, ...after.keys}.toList()..sort();
    return [
      for (final key in keys)
        if (before[key] != after[key])
          '$key: ${before[key] ?? '(none)'} → ${after[key] ?? '(removed)'}',
    ];
  }

  static CatalogRoutineChange? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _trimmed(raw['id']);
    if (id == null) return null;
    return CatalogRoutineChange(
      id: id,
      name: _trimmed(raw['name']) ?? id,
      active: raw['active'] == true,
      pauses: raw['pauses'] == true,
      canKeep: raw['can_keep'] == true,
      before: _stringMap(raw['before']),
      after: _stringMap(raw['after']),
      files: _stringList(raw['files']),
    );
  }
}

/// Reviewed update plan returned under `setup.update`.
@immutable
class CatalogUpdatePlan {
  CatalogUpdatePlan({
    required this.installedVersion,
    required this.version,
    required this.token,
    required this.canApply,
    Iterable<String> changes = const [],
    Iterable<String> preserved = const [],
    Iterable<String> conflicts = const [],
    Iterable<String> retired = const [],
    Iterable<String> removedDependencies = const [],
    Iterable<String> activeRoutines = const [],
    Iterable<String> requiredEnv = const [],
    Iterable<CatalogRoutineChange> routines = const [],
    Iterable<CatalogPluginReport> plugins = const [],
    this.sourceOld,
    this.sourceNew,
  }) : changes = List.unmodifiable(changes),
       preserved = List.unmodifiable(preserved),
       conflicts = List.unmodifiable(conflicts),
       retired = List.unmodifiable(retired),
       removedDependencies = List.unmodifiable(removedDependencies),
       activeRoutines = List.unmodifiable(activeRoutines),
       requiredEnv = List.unmodifiable(requiredEnv),
       routines = List.unmodifiable(routines),
       plugins = List.unmodifiable(plugins);

  final String installedVersion;
  final String version;
  final String token;
  final bool canApply;
  final List<String> changes;
  final List<String> preserved;
  final List<String> conflicts;
  final List<String> retired;
  final List<String> removedDependencies;
  final List<String> activeRoutines;
  final List<String> requiredEnv;
  final List<CatalogRoutineChange> routines;
  final List<CatalogPluginReport> plugins;
  final String? sourceOld;
  final String? sourceNew;

  bool get hasSourceChange =>
      sourceNew != null && sourceNew!.isNotEmpty && sourceNew != sourceOld;

  static CatalogUpdatePlan? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final token = _trimmed(raw['token']);
    final version = _trimmed(raw['version']);
    if (token == null || version == null) return null;
    final src = raw['source_change'];
    return CatalogUpdatePlan(
      installedVersion: _trimmed(raw['installed_version']) ?? '',
      version: version,
      token: token,
      canApply: raw['can_apply'] == true,
      changes: _stringList(raw['changes']),
      preserved: _stringList(raw['preserved']),
      conflicts: _stringList(raw['conflicts']),
      retired: _stringList(raw['retired']),
      removedDependencies: _stringList(raw['removed_dependencies']),
      activeRoutines: _stringList(raw['active_routines']),
      requiredEnv: _stringList(raw['required_env']),
      routines: _parseList(raw['routines'], CatalogRoutineChange.tryParse),
      plugins: _parseList(raw['plugins'], CatalogPluginReport.tryParse),
      sourceOld: src is Map ? _trimmed(src['old']) : null,
      sourceNew: src is Map ? _trimmed(src['new']) : null,
    );
  }
}

/// Setup & update observation returned by `GET /api/profiles/catalog/setup`.
@immutable
class CatalogSetupSnapshot {
  CatalogSetupSnapshot({
    required this.id,
    required this.version,
    this.profileName,
    Iterable<CatalogPluginReport> plugins = const [],
    Iterable<CatalogRequirement> requirements = const [],
    Iterable<String> toolsets = const [],
    this.update,
  }) : plugins = List.unmodifiable(plugins),
       requirements = List.unmodifiable(requirements),
       toolsets = List.unmodifiable(toolsets);

  final String id;
  final String? profileName;
  final String version;
  final List<CatalogPluginReport> plugins;
  final List<CatalogRequirement> requirements;
  final List<String> toolsets;
  final CatalogUpdatePlan? update;

  int get pendingRequiredCount =>
      plugins.where((p) => p.required && !p.ready).length +
      requirements.where((r) => r.required && r.needsSetup).length;

  /// Returns a copy with any pending update plan cleared (e.g. after HTTP 409
  /// rejects a stale update token so a failed reload cannot leave it actionable).
  CatalogSetupSnapshot withoutUpdate() => CatalogSetupSnapshot(
    id: id,
    version: version,
    profileName: profileName,
    plugins: plugins,
    requirements: requirements,
    toolsets: toolsets,
    update: null,
  );

  static CatalogSetupSnapshot decode(Map<String, dynamic> response) {
    final id = _trimmed(response['id']);
    if (id == null) {
      throw const FormatException('Invalid agent setup response');
    }
    return CatalogSetupSnapshot(
      id: id,
      profileName: _trimmed(response['name']),
      version: _trimmed(response['version']) ?? '',
      plugins: _parseList(response['plugins'], CatalogPluginReport.tryParse),
      requirements: _parseList(
        response['requirements'],
        CatalogRequirement.tryParse,
      ),
      toolsets: _stringList(response['toolsets']),
      update: CatalogUpdatePlan.tryParse(response['update']),
    );
  }
}

@immutable
class CatalogInstallResult {
  CatalogInstallResult({
    required this.name,
    Iterable<String> warnings = const [],
  }) : warnings = List.unmodifiable(warnings);

  final String name;
  final List<String> warnings;

  static CatalogInstallResult decode(Map<String, dynamic> response) {
    final name = _trimmed(response['name']);
    if (name == null) {
      throw const FormatException('Install response missing profile name');
    }
    return CatalogInstallResult(
      name: name,
      warnings: _stringList(response['warnings']),
    );
  }
}

@immutable
class CatalogUpdateResult {
  CatalogUpdateResult({
    required this.name,
    required this.version,
    Iterable<String> warnings = const [],
  }) : warnings = List.unmodifiable(warnings);

  final String name;
  final String version;
  final List<String> warnings;

  static CatalogUpdateResult decode(Map<String, dynamic> response) {
    final name = _trimmed(response['name']);
    if (name == null) {
      throw const FormatException('Update response missing profile name');
    }
    return CatalogUpdateResult(
      name: name,
      version: _trimmed(response['version']) ?? '',
      warnings: _stringList(response['warnings']),
    );
  }
}

/// Compares release versions using PEP-440 / semver numeric parts (including
/// prereleases such as `1.2.0-rc.1`, post releases such as `1.2.post1`, and dev
/// releases such as `1.2.dev1`) so a newer local release or equivalent version
/// notation (`1.2` vs `1.2.0`) is never treated as an update.
bool isCatalogVersionNewer({
  required String candidate,
  required String installed,
}) {
  final a = _parseVersionTuple(candidate);
  final b = _parseVersionTuple(installed);
  if (a == null || b == null) return false;
  final maxLen = a.release.length > b.release.length
      ? a.release.length
      : b.release.length;
  for (var i = 0; i < maxLen; i++) {
    final av = i < a.release.length ? a.release[i] : 0;
    final bv = i < b.release.length ? b.release[i] : 0;
    if (av != bv) return av > bv;
  }
  if (a.stageRank != b.stageRank) return a.stageRank > b.stageRank;
  if (a.preNum != b.preNum) return a.preNum > b.preNum;
  if (a.postRank != b.postRank) return a.postRank > b.postRank;
  if (a.postNum != b.postNum) return a.postNum > b.postNum;
  if (a.devRank != b.devRank) return a.devRank > b.devRank;
  return a.devNum > b.devNum;
}

({
  List<int> release,
  int stageRank,
  int preNum,
  int postRank,
  int postNum,
  int devRank,
  int devNum,
})?
_parseVersionTuple(String raw) {
  var cleaned = raw.trim().toLowerCase();
  if (cleaned.startsWith('v')) cleaned = cleaned.substring(1);
  final match = RegExp(
    r'^(\d+(?:\.\d+)*)'
    r'(?:[-._]?(a|alpha|b|beta|c|rc|pre|preview)(?:[-._]?(\d+))?)?'
    r'(?:(?:[-._]?(post|rev|r)(?:[-._]?(\d+))?)|(?:-(\d+)))?'
    r'(?:[-._]?dev(?:[-._]?(\d+))?)?'
    r'(?:\+.*)?$',
  ).firstMatch(cleaned);
  if (match == null) return null;
  final release = [
    for (final part in match.group(1)!.split('.')) int.parse(part),
  ];
  final preTag = match.group(2);
  final postTag = match.group(4);
  final implicitPost = match.group(6);
  final hasPost = postTag != null || implicitPost != null;
  final hasDev = RegExp(r'[-._]?dev(?:\d+)?(?:\+.*)?$').hasMatch(cleaned);

  // PEP 440 ordering: final dev < pre dev < pre < final < post dev < post
  final stageRank = switch (preTag) {
    null => (hasDev && !hasPost) ? 0 : 4,
    'rc' || 'c' => 3,
    'b' || 'beta' => 2,
    'a' || 'alpha' || 'pre' || 'preview' => 1,
    _ => 0,
  };
  final preNum = int.tryParse(match.group(3) ?? '') ?? 0;
  final postRank = hasPost ? 1 : 0;
  final postNum = int.tryParse(match.group(5) ?? implicitPost ?? '') ?? 0;
  final devRank = hasDev ? 0 : 1; // dev sorts before non-dev of same stage/post
  final devNum = int.tryParse(match.group(7) ?? '') ?? 0;
  return (
    release: release,
    stageRank: stageRank,
    preNum: preNum,
    postRank: postRank,
    postNum: postNum,
    devRank: devRank,
    devNum: devNum,
  );
}

/// Normalizes a user-entered slug to Hermes's safe 64-char lowercase profile grammar.
String normalizeCatalogProfileSlug(String raw) {
  var cleaned = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
  if (cleaned.length > 64) {
    cleaned = cleaned.substring(0, 64).replaceAll(RegExp(r'[-_]+$'), '');
  }
  if (cleaned.isEmpty ||
      !_profileSlugPattern.hasMatch(cleaned) ||
      _reservedProfileNames.contains(cleaned)) {
    return 'agent';
  }
  return cleaned;
}

/// Validates a non-default profile slug matching stock `hermes_cli/profiles.py`.
String? validateCatalogProfileName(String raw) {
  final normalized = raw.trim().toLowerCase();
  if (normalized.isEmpty) return 'Enter a profile name.';
  if (normalized == 'default') {
    return 'Choose a name other than default.';
  }
  if (!_profileSlugPattern.hasMatch(normalized)) {
    return 'Use lowercase letters, numbers, hyphens or underscores (starting with a letter or number, up to 64 characters).';
  }
  if (_reservedProfileNames.contains(normalized)) {
    return '“$normalized” is reserved by Hermes. Choose a different name.';
  }
  return null;
}

/// Validates optional display name matching `ProfileCatalogInstall._display_name`.
String? validateCatalogDisplayName(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (_nonPrintablePattern.hasMatch(raw) || trimmed.runes.length > 64) {
    return 'Use 1 to 64 printable characters on one line for the display name.';
  }
  return null;
}

String? _trimmed(Object? value) {
  if (value is! String) return null;
  final t = value.trim();
  return t.isEmpty ? null : t;
}

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return [for (final item in value) ?_trimmed(item)];
}

Map<String, String> _stringMap(Object? value) {
  if (value is! Map) return const {};
  final out = <String, String>{};
  for (final entry in value.entries) {
    final k = _trimmed(entry.key);
    final v = _trimmed(entry.value);
    if (k != null && v != null) out[k] = v;
  }
  return out;
}

List<T> _parseList<T>(Object? raw, T? Function(Object?) parser) {
  if (raw is! List) return const [];
  return [for (final item in raw) ?parser(item)];
}
