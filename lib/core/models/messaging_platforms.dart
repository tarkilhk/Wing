import 'package:flutter/foundation.dart' show immutable;

/// One configurable environment variable for a stock Hermes messaging platform
/// returned by `GET /api/messaging/platforms`.
@immutable
final class MessagingEnvVar {
  const MessagingEnvVar({
    required this.key,
    required this.required,
    required this.isSet,
    this.redactedValue,
    this.value,
    this.description = '',
    this.prompt = '',
    this.help = '',
    this.url = '',
    this.isSecret = false,
  });

  final String key;
  final bool required;
  final bool isSet;
  final String? redactedValue;
  final String? value;
  final String description;
  final String prompt;
  final String help;
  final String url;
  final bool isSecret;

  String get displayLabel => prompt.trim().isNotEmpty ? prompt.trim() : key;

  factory MessagingEnvVar.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] as String? ?? '').trim();
    final redacted = (json['redacted_value'] as String?)?.trim();
    final rawValue = json['value'] is String ? (json['value'] as String) : null;
    final lowerKey = key.toLowerCase();
    final explicitPassword = json['is_password'];
    final looksSecret = explicitPassword is bool
        ? (explicitPassword ||
              json['secret'] == true ||
              json['is_secret'] == true)
        : (json['secret'] == true ||
              json['is_secret'] == true ||
              (redacted != null && redacted.isNotEmpty) ||
              lowerKey.contains('token') ||
              lowerKey.contains('secret') ||
              lowerKey.contains('password') ||
              lowerKey.contains('api_key') ||
              lowerKey.endsWith('_key'));
    return MessagingEnvVar(
      key: key,
      required: json['required'] == true,
      isSet: json['is_set'] == true,
      redactedValue: redacted != null && redacted.isNotEmpty ? redacted : null,
      value: rawValue,
      description: (json['description'] as String? ?? '').trim(),
      prompt: (json['prompt'] as String? ?? '').trim(),
      help: (json['help'] as String? ?? '').trim(),
      url: (json['url'] as String? ?? '').trim(),
      isSecret: looksSecret,
    );
  }
}

/// Configured home channel metadata for a messaging platform.
@immutable
final class MessagingHomeChannel {
  const MessagingHomeChannel({
    required this.platform,
    required this.chatId,
    this.name = '',
  });

  final String platform;
  final String chatId;
  final String name;

  String get displayLabel {
    final trimmedName = name.trim();
    final trimmedId = chatId.trim();
    if (trimmedName.isNotEmpty && trimmedId.isNotEmpty) {
      return '$trimmedName · $trimmedId';
    }
    return trimmedName.isNotEmpty ? trimmedName : trimmedId;
  }

  static MessagingHomeChannel? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final chatId = (map['chat_id'] ?? map['id'] ?? '').toString().trim();
    final name = (map['name'] ?? '').toString().trim();
    if (chatId.isEmpty && name.isEmpty) return null;
    return MessagingHomeChannel(
      platform: (map['platform'] ?? '').toString().trim(),
      chatId: chatId,
      name: name,
    );
  }
}

/// Visual tone for a [MessagingPlatform] status label.
enum MessagingPlatformStatusTone { ready, attention, error, muted }

/// Stock Hermes messaging platform status and configuration summary from
/// `GET /api/messaging/platforms`.
@immutable
final class MessagingPlatform {
  const MessagingPlatform({
    required this.id,
    required this.name,
    this.description = '',
    this.docsUrl = '',
    required this.enabled,
    required this.configured,
    required this.gatewayRunning,
    required this.state,
    this.errorMessage,
    this.homeChannel,
    this.envVars = const [],
    this.disabledByRelay = false,
    this.relayFronted = false,
    this.relayExclusive = false,
  }) : _configuredEnvCount = null;

  const MessagingPlatform._(
    this._configuredEnvCount, {
    required this.id,
    required this.name,
    this.description = '',
    this.docsUrl = '',
    required this.enabled,
    required this.configured,
    required this.gatewayRunning,
    required this.state,
    this.errorMessage,
    this.homeChannel,
    this.envVars = const [],
    this.disabledByRelay = false,
    this.relayFronted = false,
    this.relayExclusive = false,
  });

  final String id;
  final String name;
  final String description;
  final String docsUrl;
  final bool enabled;
  final bool configured;
  final bool gatewayRunning;
  final String state;
  final String? errorMessage;
  final MessagingHomeChannel? homeChannel;
  final List<MessagingEnvVar> envVars;
  final int? _configuredEnvCount;
  final bool disabledByRelay;
  final bool relayFronted;
  final bool relayExclusive;

  /// Count of set environment variables reported by Hermes, preserved even
  /// when overview snapshots omit `envVars` (`includeSettings: false`).
  int get configuredEnvCount =>
      _configuredEnvCount ?? envVars.where((v) => v.isSet).length;

  String get normalizedState => state.trim().toLowerCase();
  bool get isConnected => normalizedState == 'connected';
  bool get isSharedListener => normalizedState == 'shared';
  bool get isReady => isConnected || isSharedListener || relayExclusive;

  bool get hasError {
    if (relayExclusive || disabledByRelay) return false;
    switch (normalizedState) {
      case 'fatal':
      case 'startup_failed':
      case 'error':
      case 'failed':
        return true;
      case 'connected':
      case 'shared':
      case 'connecting':
      case 'retrying':
      case 'paused':
      case 'pending_restart':
      case 'gateway_stopped':
      case 'disconnected':
      case 'unavailable':
      case 'disabled':
      case 'not_configured':
        return false;
      default:
        return errorMessage != null && errorMessage!.trim().isNotEmpty;
    }
  }

  bool get isConfiguredOrActive =>
      configured ||
      isReady ||
      hasError ||
      (normalizedState.isNotEmpty &&
          normalizedState != 'not_configured' &&
          normalizedState != 'disabled');

  static String _humanizeState(String raw) {
    final cleaned = raw.trim().replaceAll('_', ' ').replaceAll('-', ' ');
    if (cleaned.isEmpty) return 'Unknown';
    return '${cleaned[0].toUpperCase()}${cleaned.substring(1)}';
  }

  /// Authoritative status label and tone mapped directly from stock Hermes
  /// `GET /api/messaging/platforms` states (`connected`, `connecting`,
  /// `retrying`, `pending_restart`, `gateway_stopped`, `disconnected`,
  /// `paused`, `unavailable`, `startup_failed`, `fatal`, `error`, `failed`,
  /// `shared`, `disabled`, `not_configured`) plus relay overrides.
  (String label, MessagingPlatformStatusTone tone) get _resolvedStatus {
    if (relayExclusive) {
      return ('Via Team Gateway', MessagingPlatformStatusTone.ready);
    }
    if (disabledByRelay) {
      return ('Managed by relay', MessagingPlatformStatusTone.muted);
    }
    switch (normalizedState) {
      case 'connected':
        return ('Connected', MessagingPlatformStatusTone.ready);
      case 'shared':
        return ('Shared listener', MessagingPlatformStatusTone.ready);
      case 'connecting':
        return ('Connecting', MessagingPlatformStatusTone.muted);
      case 'retrying':
        return ('Retrying', MessagingPlatformStatusTone.attention);
      case 'pending_restart':
        return ('Restart needed', MessagingPlatformStatusTone.attention);
      case 'gateway_stopped':
        return ('Gateway stopped', MessagingPlatformStatusTone.attention);
      case 'disconnected':
        return ('Disconnected', MessagingPlatformStatusTone.attention);
      case 'paused':
        return ('Paused', MessagingPlatformStatusTone.attention);
      case 'unavailable':
        return ('Unavailable', MessagingPlatformStatusTone.attention);
      case 'startup_failed':
        return ('Startup failed', MessagingPlatformStatusTone.error);
      case 'fatal':
        return ('Error', MessagingPlatformStatusTone.error);
      case 'error':
      case 'failed':
        return ('Connection failed', MessagingPlatformStatusTone.error);
      case 'disabled':
        return configured
            ? ('Disabled', MessagingPlatformStatusTone.muted)
            : ('Not configured', MessagingPlatformStatusTone.muted);
      case 'not_configured':
        return ('Not configured', MessagingPlatformStatusTone.muted);
      case '':
        if (errorMessage != null && errorMessage!.trim().isNotEmpty) {
          return ('Connection failed', MessagingPlatformStatusTone.error);
        }
        if (configured && enabled && !gatewayRunning) {
          return ('Gateway stopped', MessagingPlatformStatusTone.attention);
        }
        if (configured && !enabled) {
          return ('Disabled', MessagingPlatformStatusTone.muted);
        }
        if (configured && enabled) {
          return ('Connecting', MessagingPlatformStatusTone.muted);
        }
        return ('Not configured', MessagingPlatformStatusTone.muted);
      default:
        return (
          _humanizeState(normalizedState),
          hasError
              ? MessagingPlatformStatusTone.error
              : MessagingPlatformStatusTone.muted,
        );
    }
  }

  String get statusLabel => _resolvedStatus.$1;
  MessagingPlatformStatusTone get statusTone => _resolvedStatus.$2;
  bool get needsAttention =>
      statusTone == MessagingPlatformStatusTone.attention ||
      statusTone == MessagingPlatformStatusTone.error;

  factory MessagingPlatform.fromJson(
    Map<String, dynamic> json, {
    bool includeSettings = true,
  }) {
    final id = (json['id'] as String? ?? '').trim();
    final rawName = (json['name'] as String? ?? '').trim();
    final rawEnvList = json['env_vars'];
    var configuredEnvCount = 0;
    if (rawEnvList is List) {
      for (final entry in rawEnvList) {
        if (entry is Map && entry['is_set'] == true) {
          configuredEnvCount++;
        }
      }
    }
    final rawEnv = includeSettings ? rawEnvList : null;
    final envVars = <MessagingEnvVar>[
      if (rawEnv is List)
        for (final entry in rawEnv)
          if (entry is Map)
            MessagingEnvVar.fromJson(Map<String, dynamic>.from(entry)),
    ];
    final rawErr = (json['error_message'] as String?)?.trim();
    _expectOptionalString(json['error_code'] as String?);
    return MessagingPlatform._(
      configuredEnvCount,
      id: id,
      name: rawName.isNotEmpty ? rawName : id,
      description: (json['description'] as String? ?? '').trim(),
      docsUrl: (json['docs_url'] as String? ?? '').trim(),
      enabled: json['enabled'] == true,
      configured: json['configured'] == true,
      gatewayRunning: json['gateway_running'] == true,
      state: (json['state'] as String? ?? '').trim(),
      errorMessage: rawErr != null && rawErr.isNotEmpty ? rawErr : null,
      homeChannel: MessagingHomeChannel.fromJson(json['home_channel']),
      envVars: List.unmodifiable(envVars),
      disabledByRelay: json['disabled_by_relay'] == true,
      relayFronted: json['relay_fronted'] == true,
      relayExclusive: json['relay_exclusive'] == true,
    );
  }
}

/// Result returned by `POST /api/messaging/platforms/{platform_id}/test`.
@immutable
final class MessagingPlatformTestResult {
  const MessagingPlatformTestResult({
    required this.platformId,
    required this.ok,
    required this.state,
    required this.message,
    this.authPosture,
  });

  final String platformId;
  final bool ok;
  final String state;
  final String message;
  final String? authPosture;

  bool get isWarningPosture =>
      authPosture != null && authPosture!.trim().toLowerCase() == 'deny_all';

  factory MessagingPlatformTestResult.fromJson(
    String platformId,
    Map<String, dynamic> json,
  ) {
    final posture = (json['auth_posture'] as String?)?.trim();
    return MessagingPlatformTestResult(
      platformId: platformId,
      ok: json['ok'] == true,
      state: (json['state'] as String? ?? '').trim(),
      message: (json['message'] as String? ?? '').trim(),
      authPosture: posture != null && posture.isNotEmpty ? posture : null,
    );
  }
}

/// Complete snapshot decoded from `GET /api/messaging/platforms`.
@immutable
final class MessagingPlatformsSnapshot {
  const MessagingPlatformsSnapshot({
    required this.platforms,
  });

  final List<MessagingPlatform> platforms;

  List<MessagingPlatform> get activePlatforms => [
    for (final p in platforms)
      if (p.isConfiguredOrActive) p,
  ];

  List<MessagingPlatform> get availablePlatforms => [
    for (final p in platforms)
      if (!p.isConfiguredOrActive) p,
  ];

  MessagingPlatform? byId(String id) {
    final needle = id.trim().toLowerCase();
    for (final p in platforms) {
      if (p.id.toLowerCase() == needle) return p;
    }
    return null;
  }

  factory MessagingPlatformsSnapshot.fromJson(
    Map<String, dynamic> json, {
    bool includeSettings = true,
  }) {
    final raw = json['platforms'];
    final items = <MessagingPlatform>[
      if (raw is List)
        for (final entry in raw)
          if (entry is Map)
            MessagingPlatform.fromJson(
              Map<String, dynamic>.from(entry),
              includeSettings: includeSettings,
            ),
    ];
    items.sort((a, b) {
      int rank(MessagingPlatform p) {
        if (p.hasError) return 0;
        if (p.isConnected) return 1;
        if (p.configured || p.enabled) return 2;
        return 3;
      }

      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    if (includeSettings) {
      _expectOptionalString(json['gateway_start_command'] as String?);
    }
    return MessagingPlatformsSnapshot(
      platforms: List.unmodifiable(items),
    );
  }
}

void _expectOptionalString(String? _) {}
