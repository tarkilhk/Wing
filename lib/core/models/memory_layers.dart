/// Models for profile memory layers (`GET /api/memory`) and schema-driven
/// external memory provider configuration (`GET /api/memory/providers/{name}/config`).
library;

/// `memory.provider` values that mean "built-in store only, no external plugin".
const coreMemoryProviderSentinels = <String>{
  '',
  'default',
  'builtin',
  'built-in',
  'none',
};

/// True when [raw] selects an external memory plugin rather than the built-in store.
bool isExternalMemoryProvider(String? raw) {
  if (raw == null) return false;
  return !coreMemoryProviderSentinels.contains(raw.trim().toLowerCase());
}

/// Canonical external provider name, or `''` when built-in only.
String normalizeExternalMemoryProvider(String? raw) =>
    isExternalMemoryProvider(raw) ? raw!.trim() : '';

String memoryProviderDisplayName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return 'Built-in only';
  return trimmed
      .split(RegExp(r'[_-]+'))
      .where((part) => part.isNotEmpty)
      .map(
        (part) =>
            part.length == 1
                ? part.toUpperCase()
                : '${part[0].toUpperCase()}${part.substring(1)}',
      )
      .join(' ');
}

String formatMemoryBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

enum MemoryProviderStatus {
  ready,
  needsConfig,
  unavailable,
  missing,
  unknown;

  static MemoryProviderStatus fromWire(Object? raw) {
    final value = raw is String ? raw.trim().toLowerCase() : '';
    return switch (value) {
      'ready' => MemoryProviderStatus.ready,
      'needs_config' => MemoryProviderStatus.needsConfig,
      'unavailable' => MemoryProviderStatus.unavailable,
      'missing' => MemoryProviderStatus.missing,
      _ => MemoryProviderStatus.unknown,
    };
  }

  String get label => switch (this) {
    MemoryProviderStatus.ready => 'Ready',
    MemoryProviderStatus.needsConfig => 'Needs setup',
    MemoryProviderStatus.unavailable => 'Unavailable',
    MemoryProviderStatus.missing => 'Missing',
    MemoryProviderStatus.unknown => 'Unknown',
  };
}

/// Truthful verification state separating config intent from live discovery.
enum MemoryProviderVerification {
  builtinOnly,
  confirmedReady,
  needsConfig,
  unavailable,
  missing,
  configuredUnverified,
  unverified;

  String get label => switch (this) {
    MemoryProviderVerification.builtinOnly => 'Built-in only',
    MemoryProviderVerification.confirmedReady => 'Confirmed ready',
    MemoryProviderVerification.needsConfig => 'Needs setup',
    MemoryProviderVerification.unavailable => 'Unavailable',
    MemoryProviderVerification.missing => 'Missing',
    MemoryProviderVerification.configuredUnverified => 'Configured (unverified)',
    MemoryProviderVerification.unverified => 'Unverified',
  };
}

class MemoryProviderSetup {
  const MemoryProviderSetup({
    this.dependenciesInstalled = true,
  });

  final bool dependenciesInstalled;

  factory MemoryProviderSetup.fromJson(Object? raw) {
    if (raw is! Map) return const MemoryProviderSetup();
    return MemoryProviderSetup(
      dependenciesInstalled: raw['dependencies_installed'] != false,
    );
  }
}

class MemoryProviderSummary {
  const MemoryProviderSummary({
    required this.name,
    required this.description,
    required this.available,
    required this.configured,
    required this.status,
    required this.setup,
  });

  final String name;
  final String description;
  final bool available;
  final bool configured;
  final MemoryProviderStatus status;
  final MemoryProviderSetup setup;

  String get displayName => memoryProviderDisplayName(name);

  factory MemoryProviderSummary.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('Missing memory provider name');
    }
    return MemoryProviderSummary(
      name: name.trim(),
      description: json['description'] is String
          ? (json['description'] as String).trim()
          : '',
      available: json['available'] == true,
      configured: json['configured'] == true,
      status: MemoryProviderStatus.fromWire(json['status']),
      setup: MemoryProviderSetup.fromJson(json['setup']),
    );
  }
}

class MemoryLayersSnapshot {
  MemoryLayersSnapshot({
    required this.activeProvider,
    required Iterable<MemoryProviderSummary> providers,
    this.builtinMemoryBytes,
    this.builtinUserBytes,
    this.memoryEnabled,
    this.userProfileEnabled,
    this.configuredProvider,
    this.memoryStatusVerified = true,
  }) : providers = List.unmodifiable(providers);

  /// Normalized active external provider from `/api/memory` (`''` = built-in only).
  final String activeProvider;
  final List<MemoryProviderSummary> providers;
  final int? builtinMemoryBytes;
  final int? builtinUserBytes;
  final bool? memoryEnabled;
  final bool? userProfileEnabled;

  /// Normalized external provider from `/api/config` (`memory.provider`), if read.
  final String? configuredProvider;

  /// True when `GET /api/memory` succeeded; false when only `/api/config` was available.
  final bool memoryStatusVerified;

  String get effectiveExternalProvider {
    if (memoryStatusVerified) return activeProvider;
    return normalizeExternalMemoryProvider(configuredProvider);
  }

  bool get hasExternalProvider =>
      isExternalMemoryProvider(effectiveExternalProvider);

  MemoryProviderSummary? providerNamed(String name) {
    final target = name.trim();
    if (target.isEmpty) return null;
    for (final provider in providers) {
      if (provider.name == target) return provider;
    }
    return null;
  }

  MemoryProviderSummary? get activeProviderSummary =>
      providerNamed(effectiveExternalProvider);

  MemoryProviderVerification get verification {
    if (!memoryStatusVerified) {
      return hasExternalProvider
          ? MemoryProviderVerification.configuredUnverified
          : MemoryProviderVerification.unverified;
    }
    if (!hasExternalProvider) {
      return MemoryProviderVerification.builtinOnly;
    }
    final summary = activeProviderSummary;
    if (summary == null) {
      return MemoryProviderVerification.configuredUnverified;
    }
    return switch (summary.status) {
      MemoryProviderStatus.ready => MemoryProviderVerification.confirmedReady,
      MemoryProviderStatus.needsConfig =>
        MemoryProviderVerification.needsConfig,
      MemoryProviderStatus.unavailable =>
        MemoryProviderVerification.unavailable,
      MemoryProviderStatus.missing => MemoryProviderVerification.missing,
      MemoryProviderStatus.unknown =>
        MemoryProviderVerification.configuredUnverified,
    };
  }

  factory MemoryLayersSnapshot.fromResponses({
    Map<String, dynamic>? memoryStatus,
    Map<String, dynamic>? config,
  }) {
    if (memoryStatus == null && config == null) {
      throw const FormatException('No memory layer data');
    }

    var activeProvider = '';
    var providers = <MemoryProviderSummary>[];
    int? builtinMemoryBytes;
    int? builtinUserBytes;
    final verified = memoryStatus != null;

    if (memoryStatus != null) {
      final rawProviders = memoryStatus['providers'];
      if (rawProviders is! List) {
        throw const FormatException('Invalid memory status response');
      }
      final rawActive = memoryStatus['active'];
      if (rawActive != null && rawActive is! String) {
        throw const FormatException('Invalid active memory provider');
      }
      activeProvider = normalizeExternalMemoryProvider(rawActive as String?);
      providers = [
        for (final row in rawProviders)
          if (row is Map)
            MemoryProviderSummary.fromJson(Map<String, dynamic>.from(row))
          else
            throw const FormatException('Invalid memory provider entry'),
      ];
      final files = memoryStatus['builtin_files'];
      if (files is Map) {
        builtinMemoryBytes = _asInt(files['memory']);
        builtinUserBytes = _asInt(files['user']);
      }
    }

    bool? memoryEnabled;
    bool? userProfileEnabled;
    String? configuredProvider;
    if (config != null) {
      final mem = config['memory'];
      if (mem is Map) {
        if (mem['memory_enabled'] is bool) {
          memoryEnabled = mem['memory_enabled'] as bool;
        }
        if (mem['user_profile_enabled'] is bool) {
          userProfileEnabled = mem['user_profile_enabled'] as bool;
        }
        if (mem.containsKey('provider')) {
          configuredProvider = normalizeExternalMemoryProvider(
            mem['provider']?.toString(),
          );
        }
      }
    }

    return MemoryLayersSnapshot(
      activeProvider: activeProvider,
      providers: providers,
      builtinMemoryBytes: builtinMemoryBytes,
      builtinUserBytes: builtinUserBytes,
      memoryEnabled: memoryEnabled,
      userProfileEnabled: userProfileEnabled,
      configuredProvider: configuredProvider,
      memoryStatusVerified: verified,
    );
  }
}

enum MemoryProviderFieldKind {
  select,
  text,
  secret,
  boolean,
  integer,
  number;

  static MemoryProviderFieldKind fromWire(Object? raw) {
    final value = raw is String ? raw.trim().toLowerCase() : '';
    return switch (value) {
      'select' => MemoryProviderFieldKind.select,
      'secret' => MemoryProviderFieldKind.secret,
      'boolean' || 'bool' => MemoryProviderFieldKind.boolean,
      'integer' || 'int' => MemoryProviderFieldKind.integer,
      'number' || 'float' => MemoryProviderFieldKind.number,
      _ => MemoryProviderFieldKind.text,
    };
  }
}

class MemoryProviderFieldOption {
  const MemoryProviderFieldOption({
    required this.value,
    required this.label,
    this.description = '',
  });

  final String value;
  final String label;
  final String description;

  factory MemoryProviderFieldOption.fromJson(Object? raw) {
    if (raw is Map) {
      final value = raw['value']?.toString() ?? '';
      final label = raw['label']?.toString() ?? '';
      return MemoryProviderFieldOption(
        value: value,
        label: label.isEmpty ? value : label,
        description: raw['description']?.toString().trim() ?? '',
      );
    }
    final text = raw?.toString() ?? '';
    return MemoryProviderFieldOption(value: text, label: text);
  }
}

class MemoryProviderField {
  MemoryProviderField({
    required this.key,
    required this.label,
    required this.kind,
    this.description = '',
    this.placeholder = '',
    this.required = false,
    this.value,
    this.isSet = false,
    Iterable<MemoryProviderFieldOption> options = const [],
    this.url = '',
    Map<String, Object?>? when,
    this.minimum,
    this.maximum,
    this.step,
  }) : options = List.unmodifiable(options),
       when = when == null || when.isEmpty ? null : Map.unmodifiable(when);

  final String key;
  final String label;
  final MemoryProviderFieldKind kind;
  final String description;
  final String placeholder;
  final bool required;
  final Object? value;
  final bool isSet;
  final List<MemoryProviderFieldOption> options;
  final String url;
  final Map<String, Object?>? when;
  final num? minimum;
  final num? maximum;
  final num? step;

  /// Evaluates this field's conditional `when` map against [currentValues].
  bool matchesWhen(Map<String, Object?> currentValues) {
    final conditions = when;
    if (conditions == null || conditions.isEmpty) return true;
    for (final entry in conditions.entries) {
      final actual = currentValues[entry.key];
      final expected = entry.value;
      if (!_matchesCondition(actual, expected)) return false;
    }
    return true;
  }

  String optionLabelFor(Object? rawValue) {
    final text = rawValue?.toString() ?? '';
    for (final option in options) {
      if (option.value == text) return option.label;
    }
    return text;
  }

  /// Validates [rawValue] according to schema kind, requiredness, and bounds.
  String? validate(Object? rawValue, {required bool alreadySet}) {
    switch (kind) {
      case MemoryProviderFieldKind.secret:
        final text = rawValue?.toString().trim() ?? '';
        if (required && !alreadySet && text.isEmpty) {
          return 'Required';
        }
        return null;
      case MemoryProviderFieldKind.boolean:
        if (rawValue is! bool) return 'Choose on or off';
        return null;
      case MemoryProviderFieldKind.select:
        final text = rawValue?.toString().trim() ?? '';
        if (text.isEmpty) {
          return required ? 'Required' : null;
        }
        if (options.isNotEmpty &&
            !options.any((option) => option.value == text)) {
          return 'Select a valid option';
        }
        return null;
      case MemoryProviderFieldKind.integer:
        final text = rawValue?.toString().trim() ?? '';
        if (text.isEmpty) {
          return required ? 'Required' : null;
        }
        final parsed = rawValue is int ? rawValue : int.tryParse(text);
        if (parsed == null) return 'Enter a whole number';
        if (minimum != null && parsed < minimum!) {
          return 'Minimum: $minimum';
        }
        if (maximum != null && parsed > maximum!) {
          return 'Maximum: $maximum';
        }
        return null;
      case MemoryProviderFieldKind.number:
        final text = rawValue?.toString().trim() ?? '';
        if (text.isEmpty) {
          return required ? 'Required' : null;
        }
        final parsed = rawValue is num ? rawValue : double.tryParse(text);
        if (parsed == null || !parsed.isFinite) return 'Enter a valid number';
        if (minimum != null && parsed < minimum!) {
          return 'Minimum: $minimum';
        }
        if (maximum != null && parsed > maximum!) {
          return 'Maximum: $maximum';
        }
        return null;
      case MemoryProviderFieldKind.text:
        final text = rawValue?.toString().trim() ?? '';
        if (required && text.isEmpty) return 'Required';
        return null;
    }
  }

  /// Converts a draft value into the native JSON type expected by Hermes.
  Object? coerceForSubmit(Object? rawValue) {
    switch (kind) {
      case MemoryProviderFieldKind.secret:
        final text = rawValue?.toString().trim() ?? '';
        return text.isEmpty ? null : text;
      case MemoryProviderFieldKind.boolean:
        return _coerceBool(rawValue, fallback: false);
      case MemoryProviderFieldKind.integer:
        if (rawValue is int) return rawValue;
        final text = rawValue?.toString().trim() ?? '';
        return int.tryParse(text) ?? text;
      case MemoryProviderFieldKind.number:
        if (rawValue is num) return rawValue;
        final text = rawValue?.toString().trim() ?? '';
        return double.tryParse(text) ?? text;
      case MemoryProviderFieldKind.select:
      case MemoryProviderFieldKind.text:
        return rawValue?.toString().trim() ?? '';
    }
  }

  factory MemoryProviderField.fromJson(Map<String, dynamic> json) {
    final key = json['key'];
    if (key is! String || key.trim().isEmpty) {
      throw const FormatException('Missing provider config field key');
    }
    final kind = MemoryProviderFieldKind.fromWire(json['kind']);
    final rawOptions = json['options'];
    final options = <MemoryProviderFieldOption>[
      if (rawOptions is List)
        for (final item in rawOptions)
          MemoryProviderFieldOption.fromJson(item),
    ];
    final rawWhen = json['when'];
    Map<String, Object?>? whenMap;
    if (rawWhen is Map && rawWhen.isNotEmpty) {
      whenMap = {
        for (final entry in rawWhen.entries)
          entry.key.toString(): entry.value,
      };
    }
    final rawValue = json['value'];
    final Object normalizedValue = switch (kind) {
      MemoryProviderFieldKind.secret => '',
      MemoryProviderFieldKind.boolean => _coerceBool(rawValue, fallback: false),
      _ => rawValue?.toString() ?? '',
    };

    return MemoryProviderField(
      key: key.trim(),
      label: json['label'] is String && (json['label'] as String).isNotEmpty
          ? json['label'] as String
          : memoryProviderDisplayName(key),
      kind: kind,
      description: json['description'] is String
          ? (json['description'] as String).trim()
          : '',
      placeholder: json['placeholder'] is String
          ? (json['placeholder'] as String).trim()
          : '',
      required: json['required'] == true,
      value: normalizedValue,
      isSet: json['is_set'] == true,
      options: options,
      url: json['url'] is String ? (json['url'] as String).trim() : '',
      when: whenMap,
      minimum: json['minimum'] is num ? json['minimum'] as num : null,
      maximum: json['maximum'] is num ? json['maximum'] as num : null,
      step: json['step'] is num ? json['step'] as num : null,
    );
  }
}

class MemoryProviderFact {
  const MemoryProviderFact({
    required this.key,
    required this.label,
    required this.value,
  });

  final String key;
  final String label;
  final String value;
}

class MemoryProviderConfig {
  MemoryProviderConfig({
    required this.name,
    required this.label,
    required Iterable<MemoryProviderField> fields,
    this.setup = const MemoryProviderSetup(),
  }) : fields = List.unmodifiable(fields);

  final String name;
  final String label;
  final List<MemoryProviderField> fields;
  final MemoryProviderSetup setup;

  /// Computes initial draft values using currently visible branches so
  /// duplicate keys gated by different `when` maps resolve to the active branch.
  Map<String, Object?> initialValues() {
    final values = <String, Object?>{};
    // First pass: unconditional fields establish selectors like `mode`.
    for (final field in fields) {
      if (field.when == null && field.kind != MemoryProviderFieldKind.secret) {
        values[field.key] = field.value;
      }
    }
    // Second pass: conditional fields whose `when` matches current values.
    for (final field in fields) {
      if (field.when != null &&
          field.kind != MemoryProviderFieldKind.secret &&
          field.matchesWhen(values)) {
        values[field.key] = field.value;
      }
    }
    return values;
  }

  /// Filters fields by evaluating `when` against [currentValues], ensuring
  /// duplicate keys under inactive branches are hidden.
  List<MemoryProviderField> visibleFields(Map<String, Object?> currentValues) =>
      List.unmodifiable(
        fields.where((field) => field.matchesWhen(currentValues)),
      );

  static const _summaryPriorityKeys = <String>[
    'mode',
    'api_url',
    'base_url',
    'url',
    'bank_id',
    'memory_mode',
    'recall_budget',
    'auto_recall',
    'auto_retain',
    'retain_every_n_turns',
  ];

  /// Extracts concise at-a-glance facts for the active provider summary card.
  /// Prefers well-known keys when present and falls back cleanly for any schema.
  List<MemoryProviderFact> summaryFacts() {
    final values = initialValues();
    final visible = visibleFields(values);
    final byKey = <String, MemoryProviderField>{};
    for (final field in visible) {
      if (field.kind == MemoryProviderFieldKind.secret) continue;
      byKey.putIfAbsent(field.key, () => field);
    }

    final facts = <MemoryProviderFact>[];
    final included = <String>{};

    void addField(MemoryProviderField field) {
      if (!included.add(field.key)) return;
      final formatted = _formatFactValue(field, values[field.key]);
      if (formatted == null || formatted.isEmpty) return;
      facts.add(
        MemoryProviderFact(
          key: field.key,
          label: field.label,
          value: formatted,
        ),
      );
    }

    for (final key in _summaryPriorityKeys) {
      final field = byKey[key];
      if (field != null) addField(field);
    }

    if (facts.isEmpty) {
      for (final field in visible) {
        if (field.kind == MemoryProviderFieldKind.secret) continue;
        addField(field);
        if (facts.length >= 5) break;
      }
    }

    return List.unmodifiable(facts);
  }

  factory MemoryProviderConfig.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('Missing provider config name');
    }
    final rawFields = json['fields'];
    if (rawFields is! List) {
      throw const FormatException('Missing provider config fields');
    }
    return MemoryProviderConfig(
      name: name.trim(),
      label: json['label'] is String && (json['label'] as String).isNotEmpty
          ? json['label'] as String
          : memoryProviderDisplayName(name),
      fields: [
        for (final row in rawFields)
          if (row is Map)
            MemoryProviderField.fromJson(Map<String, dynamic>.from(row))
          else
            throw const FormatException('Invalid provider config field'),
      ],
      setup: MemoryProviderSetup.fromJson(json['setup']),
    );
  }
}

String? _formatFactValue(MemoryProviderField field, Object? value) {
  if (field.kind == MemoryProviderFieldKind.boolean) {
    return _coerceBool(value, fallback: false) ? 'On' : 'Off';
  }
  if (field.kind == MemoryProviderFieldKind.select) {
    final label = field.optionLabelFor(value).trim();
    return label.isEmpty ? null : label;
  }
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

bool _matchesCondition(Object? actual, Object? expected) {
  if (expected is bool) {
    return _coerceBool(actual, fallback: false) == expected;
  }
  final expectedStr = expected?.toString() ?? '';
  if (actual is bool) {
    final lowered = expectedStr.trim().toLowerCase();
    if (lowered == 'true' || lowered == '1') return actual;
    if (lowered == 'false' || lowered == '0') return !actual;
  }
  return (actual?.toString() ?? '') == expectedStr;
}

bool _coerceBool(Object? raw, {required bool fallback}) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  if (raw is String) {
    final lower = raw.trim().toLowerCase();
    if (const {'1', 'true', 'yes', 'on'}.contains(lower)) return true;
    if (const {'0', 'false', 'no', 'off'}.contains(lower)) return false;
  }
  return fallback;
}

int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

class PendingMemoryOperation {
  PendingMemoryOperation(Map row)
    : action = row['action'] as String,
      target = row['target'] as String,
      before = row['before'] as String?,
      after = row['after'] as String?,
      pinned = row['pinned'] == true,
      stale = row['stale'] != false;

  final String action, target;
  final String? before, after;
  final bool pinned, stale;

  bool get complete =>
      target.isNotEmpty &&
      switch (action) {
        'add' => after?.isNotEmpty == true,
        'remove' => before?.isNotEmpty == true,
        'replace' ||
        'patch' => before?.isNotEmpty == true && after?.isNotEmpty == true,
        _ => false,
      };
}

class PendingMemoryChange {
  PendingMemoryChange(Map row)
    : id = row['id'] as String,
      target = row['target'] as String,
      origin = row['origin'] as String,
      summary = row['summary'] as String,
      operations = List.unmodifiable(
        (row['operations'] as List).map(
          (op) => PendingMemoryOperation(op as Map),
        ),
      ),
      _stale = row['stale'] == true,
      _unpinned = row['unpinned'] == true;
  final String id, target, origin, summary;
  final List<PendingMemoryOperation> operations;
  final bool _stale, _unpinned;
  bool get stale => _stale || operations.any((op) => op.stale);
  bool get unpinned => _unpinned || operations.any((op) => !op.pinned);
  bool get readable =>
      operations.isNotEmpty && operations.every((op) => op.complete);
  bool get canApprove => readable && !stale && !unpinned;
}
