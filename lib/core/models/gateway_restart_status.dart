import 'hermes_profile.dart';
import 'profile_session_key.dart';

/// Lifecycle phase of a requested Hermes gateway restart.
enum GatewayRestartPhase { requested, waiting, completed, failed }

/// One active work unit reported by stock Hermes (`GET /api/hermes/update/active-work`
/// or parsed as a fallback from `GET /api/actions/gateway-restart/status`).
final class GatewayActiveWorkUnit {
  const GatewayActiveWorkUnit({
    required this.kind,
    this.title,
    this.profile,
    this.sessionId,
    this.sessionKey,
    this.elapsedSeconds,
    this.elapsedLabel,
    this.pid,
    this.model,
    this.currentTool,
    this.waitingForUser = false,
    this.jobId,
    this.workId,
    this.rawLine,
  });

  final String kind;
  final String? title;
  final String? profile;
  final String? sessionId;
  final String? sessionKey;
  final int? elapsedSeconds;
  final String? elapsedLabel;
  final int? pid;
  final String? model;
  final String? currentTool;
  final bool waitingForUser;
  final String? jobId;
  final String? workId;
  final String? rawLine;

  static GatewayActiveWorkUnit? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = _cleanString(raw['kind'], maxLength: 64) ?? 'work';
    final title = _cleanString(raw['title'], maxLength: 240);
    final profile = _cleanString(raw['profile'], maxLength: 120);
    final sessionId = _cleanString(raw['session_id'], maxLength: 180);
    final sessionKey = _cleanString(raw['session_key'], maxLength: 240);
    final model = _cleanString(raw['model'], maxLength: 160);
    final currentTool = _cleanString(raw['current_tool'], maxLength: 120);
    final jobId = _cleanString(raw['job_id'], maxLength: 120);
    final workId = _cleanString(raw['work_id'], maxLength: 180);
    final elapsedSeconds = _readNonNegativeInt(raw['elapsed_s']);
    final pid = _readPositiveInt(raw['pid']);
    final waitingForUser = raw['waiting_for_user'] == true;
    return GatewayActiveWorkUnit(
      kind: kind,
      title: title,
      profile: profile,
      sessionId: sessionId,
      sessionKey: sessionKey,
      elapsedSeconds: elapsedSeconds,
      pid: pid,
      model: model,
      currentTool: currentTool,
      waitingForUser: waitingForUser,
      jobId: jobId,
      workId: workId,
    );
  }

  /// Fallback parser for bullet lines printed in `gateway-restart.log`
  /// when `/api/hermes/update/active-work` is unavailable.
  static GatewayActiveWorkUnit? fromLogBullet(String rawLine) {
    final cleaned = _stripAnsi(rawLine).replaceAll('\u0000', '').trim();
    if (cleaned.isEmpty) return null;
    final withoutBullet = cleaned.startsWith('•')
        ? cleaned.substring(1).trim()
        : cleaned;
    if (withoutBullet.isEmpty) return null;

    final lower = withoutBullet.toLowerCase();
    final String kind;
    if (lower.startsWith('process ')) {
      kind = 'process';
    } else if (lower.startsWith('cron ') || lower.startsWith('routine ')) {
      kind = 'cron';
    } else if (lower.startsWith('subagent ') ||
        lower.startsWith('delegation ')) {
      kind = 'delegation';
    } else if (lower.startsWith('chat ') || lower.startsWith('session ')) {
      kind = 'chat';
    } else {
      kind = 'work';
    }

    final pidMatch = _pidRegex.firstMatch(withoutBullet);
    final pid = pidMatch == null ? null : int.tryParse(pidMatch.group(1)!);
    final runningMatch = _runningDurationRegex.firstMatch(withoutBullet);
    final elapsedLabel = runningMatch?.group(1)?.trim();

    return GatewayActiveWorkUnit(
      kind: kind,
      title: _truncate(withoutBullet, 240),
      elapsedLabel: elapsedLabel,
      pid: pid,
      rawLine: _truncate(withoutBullet, 240),
    );
  }

  String get kindLabel => switch (kind.trim().toLowerCase()) {
    'chat' || 'session' || 'managed' => 'Chat',
    'cron' => 'Scheduled task',
    'delegation' || 'subagent' => 'Subagent',
    'process' => 'Background process',
    _ => 'Background work',
  };

  String get displayTitle {
    final preferred = title?.trim();
    if (preferred != null && preferred.isNotEmpty) return preferred;
    final fallback = rawLine?.trim();
    if (fallback != null && fallback.isNotEmpty) return fallback;
    if (jobId != null && jobId!.isNotEmpty) return '$kindLabel ($jobId)';
    return kindLabel;
  }

  String? get formattedElapsed {
    if (elapsedSeconds != null) {
      return formatRestartDuration(elapsedSeconds!);
    }
    final label = elapsedLabel?.trim();
    return label != null && label.isNotEmpty ? label : null;
  }

  /// Structured details ordered by decision value for compact display.
  List<String> get details {
    final items = <String>[kindLabel];
    if (profile != null && profile!.isNotEmpty) {
      items.add('Profile: $profile');
    }
    if (formattedElapsed case final elapsed?) {
      items.add('Running $elapsed');
    }
    if (pid != null) {
      items.add('PID $pid');
    }
    if (currentTool != null && currentTool!.isNotEmpty) {
      items.add('Tool: $currentTool');
    }
    if (model != null && model!.isNotEmpty) {
      items.add(model!);
    }
    if (waitingForUser) {
      items.add('Waiting for your reply');
    }
    if (jobId != null && jobId!.isNotEmpty && !displayTitle.contains(jobId!)) {
      items.add('Job $jobId');
    }
    return List.unmodifiable(items);
  }

  String get detailLine => details.join(' · ');

  /// Builds a navigable chat key when Hermes reported both a profile and a
  /// concrete session id on this connection.
  ProfileSessionKey? sessionKeyFor({
    required String connectionId,
    required String connectionIdentity,
  }) {
    final sid = sessionId?.trim();
    final prof = profile?.trim();
    if (sid == null || sid.isEmpty || prof == null || prof.isEmpty) {
      return null;
    }
    if (connectionId.isEmpty || connectionIdentity.isEmpty) {
      return null;
    }
    return ProfileSessionKey(
      WorkspaceScope(
        connectionId: connectionId,
        connectionIdentity: connectionIdentity,
        profileName: prof,
      ),
      sid,
    );
  }

  static final RegExp _pidRegex = RegExp(
    r'\bpid\s+(\d+)\b',
    caseSensitive: false,
  );
  static final RegExp _runningDurationRegex = RegExp(
    r'\brunning\s+([0-9]+[hms](?:\s*[0-9]+[hms])*)',
    caseSensitive: false,
  );
}

/// Consolidated observation of a gateway restart from stock Hermes status,
/// action-status, and active-work endpoints.
final class GatewayRestartObservation {
  GatewayRestartObservation({
    required this.phase,
    this.actionPid,
    this.running = false,
    this.exitCode,
    this.waitRemainingSeconds,
    this.reportedWorkCount,
    List<GatewayActiveWorkUnit> activeWork = const [],
    this.failureReason,
    DateTime? checkedAt,
  }) : activeWork = List.unmodifiable(activeWork),
       checkedAt = checkedAt ?? DateTime.now();

  final GatewayRestartPhase phase;
  final int? actionPid;
  final bool running;
  final int? exitCode;
  final int? waitRemainingSeconds;
  final int? reportedWorkCount;
  final List<GatewayActiveWorkUnit> activeWork;
  final String? failureReason;
  final DateTime checkedAt;

  bool get isWaiting => phase == GatewayRestartPhase.waiting;
  bool get isFailed => phase == GatewayRestartPhase.failed;
  bool get isCompleted => phase == GatewayRestartPhase.completed;

  int get blockingWorkCount =>
      activeWork.isNotEmpty ? activeWork.length : (reportedWorkCount ?? 0);

  String get headline {
    if (isWaiting) {
      final count = blockingWorkCount;
      if (count > 0) {
        final noun = count == 1
            ? 'background work item'
            : 'background work items';
        return 'Restart requested. Waiting for $count $noun.';
      }
      return 'Restart requested. Waiting for background work to finish.';
    }
    if (isFailed) {
      return failureReason ?? 'Gateway restart failed.';
    }
    if (isCompleted) {
      return 'Gateway restarted.';
    }
    return 'Gateway restart requested.';
  }

  String? get waitGuidance {
    if (!isWaiting) return null;
    final remaining = waitRemainingSeconds;
    if (remaining != null && remaining > 0) {
      return 'Hermes is draining active work before restarting (up to ${formatRestartDuration(remaining)} left).';
    }
    return 'Hermes is draining active work before restarting.';
  }

  factory GatewayRestartObservation.fromResponses({
    int? expectedPid,
    Map<String, dynamic>? actionStatus,
    Map<String, dynamic>? activeWorkResponse,
    bool? gatewayDraining,
    DateTime? checkedAt,
  }) {
    final structuredWork = _parseActiveWork(activeWorkResponse);

    // Determine whether actionStatus belongs to the requested restart.
    final rawPid = _readPositiveInt(actionStatus?['pid']);
    final rawRunning = actionStatus?['running'] == true;
    final actionBelongsToOtherRun =
        expectedPid != null &&
        rawPid != null &&
        rawPid != expectedPid &&
        !rawRunning;

    final effectiveAction = actionBelongsToOtherRun ? null : actionStatus;
    final running = effectiveAction?['running'] == true;
    final exitCode = effectiveAction?['exit_code'] is int
        ? effectiveAction!['exit_code'] as int
        : null;
    final pid = _readPositiveInt(effectiveAction?['pid']) ?? expectedPid;

    final latestLines = _latestRestartSection(effectiveAction?['lines']);
    final logAnalysis = _analyzeRestartLog(latestLines);

    final effectiveWork = structuredWork.isNotEmpty
        ? structuredWork
        : (logAnalysis.waiting
              ? logAnalysis.fallbackWork
              : const <GatewayActiveWorkUnit>[]);
    final reportedCount = activeWorkResponse?['count'] is int
        ? activeWorkResponse!['count'] as int
        : logAnalysis.reportedWorkCount;

    final bool failed =
        effectiveAction != null &&
        !running &&
        exitCode != null &&
        exitCode != 0;
    final bool completed =
        effectiveAction != null &&
        !running &&
        !failed &&
        (logAnalysis.completed || (exitCode == 0 && gatewayDraining != true));
    final bool waiting =
        !failed &&
        !completed &&
        ((effectiveWork.isNotEmpty &&
                (running ||
                    gatewayDraining == true ||
                    logAnalysis.waiting ||
                    (expectedPid != null && effectiveAction == null))) ||
            (running && logAnalysis.waiting) ||
            gatewayDraining == true);

    final GatewayRestartPhase phase;
    if (failed) {
      phase = GatewayRestartPhase.failed;
    } else if (waiting) {
      phase = GatewayRestartPhase.waiting;
    } else if (completed) {
      phase = GatewayRestartPhase.completed;
    } else {
      phase = GatewayRestartPhase.requested;
    }

    final failureReason = failed
        ? (logAnalysis.failureReason ??
              'Gateway restart failed (exit code $exitCode).')
        : null;

    return GatewayRestartObservation(
      phase: phase,
      actionPid: pid,
      running: running,
      exitCode: exitCode,
      waitRemainingSeconds: waiting ? logAnalysis.waitRemainingSeconds : null,
      reportedWorkCount: reportedCount,
      activeWork: waiting ? effectiveWork : const [],
      failureReason: failureReason,
      checkedAt: checkedAt,
    );
  }

  static List<GatewayActiveWorkUnit> _parseActiveWork(
    Map<String, dynamic>? response,
  ) {
    final rawList = response?['active_work'];
    if (rawList is! List) return const [];
    final items = <GatewayActiveWorkUnit>[];
    for (final entry in rawList) {
      final parsed = GatewayActiveWorkUnit.fromJson(entry);
      if (parsed != null) items.add(parsed);
    }
    return items;
  }

  static List<String> _latestRestartSection(Object? rawLines) {
    if (rawLines is! List) return const [];
    final cleaned = <String>[];
    var lastHeader = -1;
    for (final item in rawLines) {
      if (item is! String) continue;
      final line = _stripAnsi(item).replaceAll('\u0000', '').trimRight();
      if (line.trim().isEmpty) continue;
      if (_startHeaderRegex.hasMatch(line.trim())) {
        lastHeader = cleaned.length;
      }
      cleaned.add(line);
    }
    if (lastHeader >= 0) {
      return cleaned.sublist(lastHeader + 1);
    }
    return cleaned;
  }

  static _RestartLogAnalysis _analyzeRestartLog(List<String> lines) {
    int? waitRemainingSeconds;
    int? reportedWorkCount;
    var waiting = false;
    var completed = false;
    var latestBullets = <GatewayActiveWorkUnit>[];
    var collectingBullets = false;

    for (final raw in lines) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;

      if (_completedRegex.hasMatch(trimmed)) {
        completed = true;
      }

      final leftMatch = _waitLeftRegex.firstMatch(trimmed);
      if (leftMatch != null) {
        waitRemainingSeconds = int.tryParse(leftMatch.group(1)!);
        waiting = true;
        collectingBullets = false;
        continue;
      }

      final budgetMatch = _waitBudgetRegex.firstMatch(trimmed);
      if (budgetMatch != null) {
        waitRemainingSeconds ??= int.tryParse(budgetMatch.group(1)!);
        waiting = true;
        collectingBullets = false;
        continue;
      }

      final countMatch = _waitingCountRegex.firstMatch(trimmed);
      if (countMatch != null) {
        reportedWorkCount = int.tryParse(countMatch.group(1)!);
        waiting = true;
        latestBullets = <GatewayActiveWorkUnit>[];
        collectingBullets = true;
        continue;
      }

      final interruptCountMatch = _interruptCountRegex.firstMatch(trimmed);
      if (interruptCountMatch != null) {
        reportedWorkCount ??= int.tryParse(interruptCountMatch.group(1)!);
        latestBullets = <GatewayActiveWorkUnit>[];
        collectingBullets = true;
        continue;
      }

      if (trimmed.startsWith('•')) {
        if (collectingBullets) {
          final parsed = GatewayActiveWorkUnit.fromLogBullet(trimmed);
          if (parsed != null) latestBullets.add(parsed);
        }
        continue;
      }

      collectingBullets = false;
    }

    String? failureReason;
    for (final raw in lines.reversed) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (_hintLineRegex.hasMatch(trimmed)) continue;
      failureReason = _truncate(trimmed, 300);
      break;
    }

    return _RestartLogAnalysis(
      waiting: waiting && !completed,
      completed: completed,
      waitRemainingSeconds: waitRemainingSeconds,
      reportedWorkCount: reportedWorkCount,
      fallbackWork: latestBullets,
      failureReason: failureReason,
    );
  }

  static final RegExp _startHeaderRegex = RegExp(
    r'^=== gateway-restart started\b',
  );
  static final RegExp _waitLeftRegex = RegExp(
    r'still waiting for idle\s+[—-]\s+(\d+)s left\b',
  );
  static final RegExp _waitBudgetRegex = RegExp(
    r'waiting up to (\d+)s for in-flight turns\b',
    caseSensitive: false,
  );
  static final RegExp _waitingCountRegex = RegExp(
    r'waiting on (\d+) active work unit',
    caseSensitive: false,
  );
  static final RegExp _interruptCountRegex = RegExp(
    r'restart proceeds:\s*(\d+) live session',
    caseSensitive: false,
  );
  static final RegExp _completedRegex = RegExp(
    r'(?:^✓\s+.*\brestarted\b|\brestarted \(PID \d+\))',
    caseSensitive: false,
  );
  static final RegExp _hintLineRegex = RegExp(
    r'^finish or kill the work above\b',
    caseSensitive: false,
  );
}

final class _RestartLogAnalysis {
  const _RestartLogAnalysis({
    required this.waiting,
    required this.completed,
    required this.waitRemainingSeconds,
    required this.reportedWorkCount,
    required this.fallbackWork,
    required this.failureReason,
  });

  final bool waiting;
  final bool completed;
  final int? waitRemainingSeconds;
  final int? reportedWorkCount;
  final List<GatewayActiveWorkUnit> fallbackWork;
  final String? failureReason;
}

/// Formats seconds into a compact human duration (e.g., `45s`, `12m 28s`, `1h 4m`).
String formatRestartDuration(int seconds) {
  final clamped = seconds < 0 ? 0 : seconds;
  if (clamped < 60) return '${clamped}s';
  final totalMinutes = clamped ~/ 60;
  final remSeconds = clamped % 60;
  if (totalMinutes < 60) {
    return remSeconds == 0
        ? '${totalMinutes}m'
        : '${totalMinutes}m ${remSeconds}s';
  }
  final hours = totalMinutes ~/ 60;
  final remMinutes = totalMinutes % 60;
  return remMinutes == 0 ? '${hours}h' : '${hours}h ${remMinutes}m';
}

final RegExp _ansiEscapeRegex = RegExp(r'\x1B\[[0-9;?]*[A-Za-z]');

String _stripAnsi(String value) => value.replaceAll(_ansiEscapeRegex, '');

String? _cleanString(Object? value, {required int maxLength}) {
  if (value is! String) return null;
  final cleaned = value.replaceAll('\u0000', '').trim();
  if (cleaned.isEmpty) return null;
  return _truncate(cleaned, maxLength);
}

String _truncate(String value, int maxLength) =>
    value.length <= maxLength ? value : '${value.substring(0, maxLength - 1)}…';

int? _readNonNegativeInt(Object? value) {
  final parsed = switch (value) {
    int n => n,
    double n when n.isFinite => n.round(),
    String s => int.tryParse(s.trim()) ?? double.tryParse(s.trim())?.round(),
    _ => null,
  };
  return parsed != null && parsed >= 0 ? parsed : null;
}

int? _readPositiveInt(Object? value) {
  final parsed = _readNonNegativeInt(value);
  return parsed != null && parsed > 0 ? parsed : null;
}
