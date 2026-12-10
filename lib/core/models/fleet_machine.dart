import 'backend_update.dart';
import 'connection.dart';
import 'host_resources.dart';

/// Live reachability and gateway health for one Hermes instance in the Fleet.
enum FleetMachineHealth { online, degraded, offline, checking }

/// Immutable point-in-time observation of one saved Hermes machine.
///
/// Combines stock `/api/status`, `/api/system/stats`, optional
/// `/api/hermes/update/check`, and local device counts (active chats,
/// unresolved alerts). Tolerates partial or missing fields from older or
/// degraded servers.
final class FleetMachineSnapshot {
  FleetMachineSnapshot({
    required this.connection,
    required this.health,
    this.hostname,
    this.osSummary,
    this.hermesVersion,
    this.gatewayRunning,
    this.gatewayBusy = false,
    this.gatewayState,
    this.activeAgents = 0,
    this.activeSessions = 0,
    int? profileCount,
    List<String> profileNames = const <String>[],
    this.cpuPercent,
    this.memoryPercent,
    this.diskPercent,
    this.uptime,
    this.loadAverage,
    this.behindCommits,
    this.updateAvailable = false,
    this.canUpdateHermes = false,
    this.localActiveChats = 0,
    this.unresolvedAlerts = 0,
    this.error,
    this.checkedAt,
  }) : profileNames = List<String>.unmodifiable(profileNames),
       profileCount = profileCount ?? profileNames.length;

  final SavedConnection connection;
  final FleetMachineHealth health;
  final String? hostname;
  final String? osSummary;
  final String? hermesVersion;
  final bool? gatewayRunning;
  final bool gatewayBusy;
  final String? gatewayState;
  final int activeAgents;
  final int activeSessions;
  final int profileCount;
  final List<String> profileNames;
  final double? cpuPercent;
  final double? memoryPercent;
  final double? diskPercent;
  final Duration? uptime;
  final HostLoadAverage? loadAverage;
  final int? behindCommits;
  final bool updateAvailable;
  final bool canUpdateHermes;
  final int localActiveChats;
  final int unresolvedAlerts;
  final String? error;
  final DateTime? checkedAt;

  /// Whether at least one successful server reading has been observed.
  bool get hasObservation => checkedAt != null;

  /// Whether CPU, memory, or disk telemetry is present.
  bool get hasResourceMetrics =>
      cpuPercent != null || memoryPercent != null || diskPercent != null;

  /// Normalized version string prefixed with `v` (without double `vv`).
  String? get displayVersion {
    final version = hermesVersion?.trim();
    if (version == null || version.isEmpty) return null;
    return version.startsWith('v') || version.startsWith('V')
        ? version
        : 'v$version';
  }

  /// Compact endpoint address for cards and inspector headers.
  String get endpointSummary =>
      '${connection.host}:${connection.dashboardPort}${connection.dashboardPrefix ?? ''}';

  /// Concise gateway state label for machine cards and inspector.
  String get gatewayLabel {
    if (health == FleetMachineHealth.offline) return 'Unreachable';
    if (health == FleetMachineHealth.checking) return 'Checking';
    if (gatewayRunning == false) return 'Stopped';
    if (activeAgents > 0) return 'Running · $activeAgents active';
    if (gatewayBusy) return 'Running · Busy';
    if (gatewayRunning == true) return 'Idle';
    final state = gatewayState?.trim();
    if (state != null && state.isNotEmpty) {
      return state[0].toUpperCase() + state.substring(1);
    }
    return 'Idle';
  }

  /// Initial placeholder snapshot before a machine's first probe completes.
  factory FleetMachineSnapshot.checking(
    SavedConnection connection, {
    int localActiveChats = 0,
    int unresolvedAlerts = 0,
  }) => FleetMachineSnapshot(
    connection: connection,
    health: FleetMachineHealth.checking,
    localActiveChats: localActiveChats < 0 ? 0 : localActiveChats,
    unresolvedAlerts: unresolvedAlerts < 0 ? 0 : unresolvedAlerts,
  );

  /// Parses stock Hermes `/api/status`, `/api/system/stats`, and optional
  /// `/api/hermes/update/check` JSON responses into a typed snapshot.
  factory FleetMachineSnapshot.fromResponses({
    required SavedConnection connection,
    Map<String, dynamic>? status,
    Map<String, dynamic>? systemStats,
    Map<String, dynamic>? updateCheck,
    int localActiveChats = 0,
    int unresolvedAlerts = 0,
    DateTime? checkedAt,
    String? error,
  }) {
    final safeLocalChats = localActiveChats < 0 ? 0 : localActiveChats;
    final safeAlerts = unresolvedAlerts < 0 ? 0 : unresolvedAlerts;

    if (status == null && systemStats == null) {
      return FleetMachineSnapshot(
        connection: connection,
        health: FleetMachineHealth.offline,
        localActiveChats: safeLocalChats,
        unresolvedAlerts: safeAlerts,
        error: error,
        checkedAt: checkedAt,
      );
    }

    final overall = _nonEmptyText(status?['overall'])?.toLowerCase();
    final gatewayRunning = _boolOrNull(status?['gateway_running']);
    final gatewayBusy = _boolOrNull(status?['gateway_busy']) ?? false;
    final gatewayState = _nonEmptyText(status?['gateway_state']);
    final activeAgents = _nonNegativeCount(status?['active_agents']);
    final activeSessions = _nonNegativeCount(status?['active_sessions']);
    final canUpdateHermes = _boolOrNull(status?['can_update_hermes']) ?? false;

    final profileNames = _extractProfileNames(status?['profiles']);
    final rawProfileCount = _optionalNonNegativeInt(status?['profile_count']);
    final profileCount = profileNames.isNotEmpty
        ? profileNames.length
        : (rawProfileCount ?? 0);

    final hostname = _nonEmptyText(systemStats?['hostname']);
    final osSummary = _buildOsSummary(systemStats);
    final hermesVersion =
        _nonEmptyText(status?['version']) ??
        _nonEmptyText(systemStats?['hermes_version']);

    final cpuPercent = _percent(systemStats?['cpu_percent']);
    final memoryPercent = _nestedPercent(systemStats?['memory']);
    final diskPercent = _nestedPercent(systemStats?['disk']);

    final uptimeSeconds = _optionalNonNegativeInt(
      systemStats?['uptime_seconds'],
    );
    final uptime = uptimeSeconds != null
        ? Duration(seconds: uptimeSeconds)
        : null;
    final loadAverage = _extractLoadAverage(systemStats?['load_avg']);

    int? behindCommits;
    bool updateAvailable = false;
    if (updateCheck != null && !connection.cloudManagedUpdates) {
      final parsedUpdate = BackendUpdateCheck.fromJson(updateCheck);
      behindCommits = parsedUpdate.behind;
      updateAvailable =
          parsedUpdate.updateAvailable ??
          (behindCommits != null && behindCommits > 0);
    }

    final health = _resolveHealth(
      status: status,
      systemStats: systemStats,
      overall: overall,
      gatewayRunning: gatewayRunning,
      gatewayState: gatewayState,
    );

    return FleetMachineSnapshot(
      connection: connection,
      health: health,
      hostname: hostname,
      osSummary: osSummary,
      hermesVersion: hermesVersion,
      gatewayRunning: gatewayRunning,
      gatewayBusy: gatewayBusy,
      gatewayState: gatewayState,
      activeAgents: activeAgents,
      activeSessions: activeSessions,
      profileCount: profileCount,
      profileNames: profileNames,
      cpuPercent: cpuPercent,
      memoryPercent: memoryPercent,
      diskPercent: diskPercent,
      uptime: uptime,
      loadAverage: loadAverage,
      behindCommits: behindCommits,
      updateAvailable: updateAvailable,
      canUpdateHermes: canUpdateHermes,
      localActiveChats: safeLocalChats,
      unresolvedAlerts: safeAlerts,
      error: error,
      checkedAt: checkedAt,
    );
  }

  /// Returns a copy with selected fields replaced. Pass [clearError] to clear
  /// a previous transient error message.
  FleetMachineSnapshot copyWith({
    SavedConnection? connection,
    FleetMachineHealth? health,
    String? hostname,
    String? osSummary,
    String? hermesVersion,
    bool? gatewayRunning,
    bool? gatewayBusy,
    String? gatewayState,
    int? activeAgents,
    int? activeSessions,
    int? profileCount,
    List<String>? profileNames,
    double? cpuPercent,
    double? memoryPercent,
    double? diskPercent,
    Duration? uptime,
    HostLoadAverage? loadAverage,
    int? behindCommits,
    bool? updateAvailable,
    bool? canUpdateHermes,
    int? localActiveChats,
    int? unresolvedAlerts,
    String? error,
    bool clearError = false,
    DateTime? checkedAt,
  }) => FleetMachineSnapshot(
    connection: connection ?? this.connection,
    health: health ?? this.health,
    hostname: hostname ?? this.hostname,
    osSummary: osSummary ?? this.osSummary,
    hermesVersion: hermesVersion ?? this.hermesVersion,
    gatewayRunning: gatewayRunning ?? this.gatewayRunning,
    gatewayBusy: gatewayBusy ?? this.gatewayBusy,
    gatewayState: gatewayState ?? this.gatewayState,
    activeAgents: activeAgents ?? this.activeAgents,
    activeSessions: activeSessions ?? this.activeSessions,
    profileCount: profileCount ?? this.profileCount,
    profileNames: profileNames ?? this.profileNames,
    cpuPercent: cpuPercent ?? this.cpuPercent,
    memoryPercent: memoryPercent ?? this.memoryPercent,
    diskPercent: diskPercent ?? this.diskPercent,
    uptime: uptime ?? this.uptime,
    loadAverage: loadAverage ?? this.loadAverage,
    behindCommits: behindCommits ?? this.behindCommits,
    updateAvailable: updateAvailable ?? this.updateAvailable,
    canUpdateHermes: canUpdateHermes ?? this.canUpdateHermes,
    localActiveChats: localActiveChats ?? this.localActiveChats,
    unresolvedAlerts: unresolvedAlerts ?? this.unresolvedAlerts,
    error: clearError ? null : (error ?? this.error),
    checkedAt: checkedAt ?? this.checkedAt,
  );
}

/// Fleet-wide aggregate metrics across all saved Hermes machines.
final class FleetSummary {
  const FleetSummary({
    required this.total,
    required this.online,
    required this.degraded,
    required this.offline,
    required this.activeAgents,
    required this.unresolvedAlerts,
    this.checking = 0,
  });

  static const empty = FleetSummary(
    total: 0,
    online: 0,
    degraded: 0,
    offline: 0,
    activeAgents: 0,
    unresolvedAlerts: 0,
    checking: 0,
  );

  final int total;
  final int online;
  final int degraded;
  final int offline;
  final int checking;
  final int activeAgents;
  final int unresolvedAlerts;

  int get reachable => online + degraded;

  factory FleetSummary.fromSnapshots(Iterable<FleetMachineSnapshot> snapshots) {
    var total = 0;
    var online = 0;
    var degraded = 0;
    var offline = 0;
    var checking = 0;
    var activeAgents = 0;
    var unresolvedAlerts = 0;

    for (final snapshot in snapshots) {
      total++;
      switch (snapshot.health) {
        case FleetMachineHealth.online:
          online++;
          activeAgents += snapshot.activeAgents;
        case FleetMachineHealth.degraded:
          degraded++;
          activeAgents += snapshot.activeAgents;
        case FleetMachineHealth.offline:
          offline++;
        case FleetMachineHealth.checking:
          checking++;
      }
      unresolvedAlerts += snapshot.unresolvedAlerts;
    }

    return FleetSummary(
      total: total,
      online: online,
      degraded: degraded,
      offline: offline,
      checking: checking,
      activeAgents: activeAgents,
      unresolvedAlerts: unresolvedAlerts,
    );
  }
}

String? _nonEmptyText(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

bool? _boolOrNull(Object? value) => value is bool ? value : null;

int? _optionalNonNegativeInt(Object? value) {
  if (value is int && value >= 0) return value;
  if (value is num && value.isFinite && value >= 0 && value == value.roundToDouble()) {
    return value.toInt();
  }
  return null;
}

int _nonNegativeCount(Object? value) {
  final count = _optionalNonNegativeInt(value);
  if (count != null) return count;
  if (value is List) return value.length;
  return 0;
}

double? _percent(Object? value) {
  if (value is! num || !value.isFinite) return null;
  final d = value.toDouble();
  if (d < 0 || d > 100) return null;
  return d;
}

double? _nestedPercent(Object? value) {
  if (value is! Map) return null;
  return _percent(value['percent']);
}

List<String> _extractProfileNames(Object? raw) {
  if (raw is! List) return const <String>[];
  final names = <String>[];
  final seen = <String>{};
  for (final item in raw) {
    String? name;
    if (item is String) {
      name = _nonEmptyText(item);
    } else if (item is Map) {
      name =
          _nonEmptyText(item['name']) ??
          _nonEmptyText(item['display_name']) ??
          _nonEmptyText(item['id']);
    }
    if (name != null && seen.add(name)) {
      names.add(name);
    }
  }
  return List<String>.unmodifiable(names);
}

String? _buildOsSummary(Map<String, dynamic>? stats) {
  if (stats == null) return null;
  final os = _nonEmptyText(stats['os']);
  final release =
      _nonEmptyText(stats['release']) ?? _nonEmptyText(stats['os_release']);
  final arch = _nonEmptyText(stats['arch']);
  final osAndRelease = [?os, ?release].join(' ').trim();
  final parts = <String>[
    if (osAndRelease.isNotEmpty) osAndRelease,
    ?arch,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

HostLoadAverage? _extractLoadAverage(Object? raw) {
  if (raw is! List || raw.length != 3) return null;
  final values = <double>[];
  for (final entry in raw) {
    if (entry is! num || !entry.isFinite || entry < 0) return null;
    values.add(entry.toDouble());
  }
  return HostLoadAverage(values[0], values[1], values[2]);
}

bool _hasUnhealthyComponent(Object? components) {
  if (components is! Map) return false;
  for (final value in components.values) {
    if (value == false) return true;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      if (const {'degraded', 'error', 'down', 'unhealthy', 'failed'}.contains(lower)) {
        return true;
      }
    } else if (value is Map) {
      if (value['ok'] == false) return true;
      final status = _nonEmptyText(value['status'])?.toLowerCase();
      if (status != null &&
          const {'degraded', 'error', 'down', 'unhealthy', 'failed'}.contains(status)) {
        return true;
      }
    }
  }
  return false;
}

FleetMachineHealth _resolveHealth({
  required Map<String, dynamic>? status,
  required Map<String, dynamic>? systemStats,
  required String? overall,
  required bool? gatewayRunning,
  required String? gatewayState,
}) {
  if (status == null) {
    return systemStats != null
        ? FleetMachineHealth.degraded
        : FleetMachineHealth.offline;
  }
  if (overall != null &&
      const {'degraded', 'warning', 'error', 'unhealthy', 'down'}.contains(overall)) {
    return FleetMachineHealth.degraded;
  }
  if (gatewayRunning == false) {
    return FleetMachineHealth.degraded;
  }
  final lowerGatewayState = gatewayState?.toLowerCase();
  if (lowerGatewayState != null &&
      const {'stopped', 'error', 'failed', 'degraded', 'crash'}.contains(lowerGatewayState)) {
    return FleetMachineHealth.degraded;
  }
  if (_hasUnhealthyComponent(status['components'])) {
    return FleetMachineHealth.degraded;
  }
  if (overall == null || overall == 'ok' || overall == 'healthy') {
    return FleetMachineHealth.online;
  }
  return FleetMachineHealth.degraded;
}
