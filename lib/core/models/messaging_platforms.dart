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
    final looksSecret =
        json['secret'] == true ||
        json['is_secret'] == true ||
        (redacted != null && redacted.isNotEmpty) ||
        lowerKey.contains('token') ||
        lowerKey.contains('secret') ||
        lowerKey.contains('password') ||
        lowerKey.contains('api_key') ||
        lowerKey.endsWith('_key');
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
    this.errorCode,
    this.errorMessage,
    this.updatedAt,
    this.homeChannel,
    this.envVars = const [],
    this.disabledByRelay = false,
    this.relayFronted = false,
  });

  final String id;
  final String name;
  final String description;
  final String docsUrl;
  final bool enabled;
  final bool configured;
  final bool gatewayRunning;
  final String state;
  final String? errorCode;
  final String? errorMessage;
  final DateTime? updatedAt;
  final MessagingHomeChannel? homeChannel;
  final List<MessagingEnvVar> envVars;
  final bool disabledByRelay;
  final bool relayFronted;

  String get normalizedState => state.trim().toLowerCase();
  bool get isConnected => normalizedState == 'connected';
  bool get hasError =>
      (errorMessage != null && errorMessage!.trim().isNotEmpty) ||
      normalizedState == 'error' ||
      normalizedState == 'failed';
  bool get isConfiguredOrActive => configured || isConnected || hasError;

  String get statusLabel {
    if (isConnected) return 'Connected';
    if (hasError) return 'Attention needed';
    if (disabledByRelay) return 'Managed by relay';
    if (configured && !enabled) return 'Disabled';
    if (configured && enabled) {
      return gatewayRunning ? 'Connecting' : 'Gateway stopped';
    }
    return 'Not configured';
  }

  factory MessagingPlatform.fromJson(
    Map<String, dynamic> json, {
    bool includeSettings = true,
  }) {
    final id = (json['id'] as String? ?? '').trim();
    final rawName = (json['name'] as String? ?? '').trim();
    final rawEnv = includeSettings ? json['env_vars'] : null;
    final envVars = <MessagingEnvVar>[
      if (rawEnv is List)
        for (final entry in rawEnv)
          if (entry is Map)
            MessagingEnvVar.fromJson(Map<String, dynamic>.from(entry)),
    ];
    final rawErr = (json['error_message'] as String?)?.trim();
    final rawCode = (json['error_code'] as String?)?.trim();
    final rawUpdated = json['updated_at'];
    DateTime? updatedAt;
    if (rawUpdated is String && rawUpdated.trim().isNotEmpty) {
      updatedAt = DateTime.tryParse(rawUpdated.trim());
    }
    return MessagingPlatform(
      id: id,
      name: rawName.isNotEmpty ? rawName : id,
      description: (json['description'] as String? ?? '').trim(),
      docsUrl: (json['docs_url'] as String? ?? '').trim(),
      enabled: json['enabled'] == true,
      configured: json['configured'] == true,
      gatewayRunning: json['gateway_running'] == true,
      state: (json['state'] as String? ?? '').trim(),
      errorCode: rawCode != null && rawCode.isNotEmpty ? rawCode : null,
      errorMessage: rawErr != null && rawErr.isNotEmpty ? rawErr : null,
      updatedAt: updatedAt,
      homeChannel: MessagingHomeChannel.fromJson(json['home_channel']),
      envVars: List.unmodifiable(envVars),
      disabledByRelay: json['disabled_by_relay'] == true,
      relayFronted: json['relay_fronted'] == true,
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
    this.gatewayStartCommand = '',
  });

  final List<MessagingPlatform> platforms;
  final String gatewayStartCommand;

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
    return MessagingPlatformsSnapshot(
      platforms: List.unmodifiable(items),
      gatewayStartCommand: !includeSettings
          ? ''
          : (json['gateway_start_command'] as String? ?? '').trim(),
    );
  }
}
