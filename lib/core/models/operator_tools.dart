import 'dart:typed_data';

/// Structured lifecycle observation derived from stock `GET /api/status`.
class GatewayLifecycleSnapshot {
  final bool running;
  final String stateLabel;
  final bool busy;
  final int activeAgents;
  final int activeSessions;
  final String? exitReason;
  final List<String> sharedWith;

  GatewayLifecycleSnapshot({
    required this.running,
    required this.stateLabel,
    required this.busy,
    required this.activeAgents,
    required this.activeSessions,
    this.exitReason,
    List<String> sharedWith = const [],
  }) : sharedWith = List<String>.unmodifiable(sharedWith);

  factory GatewayLifecycleSnapshot.fromJson(Map<String, dynamic> json) {
    final running = json['gateway_running'] == true;
    final rawState = (json['gateway_state'] as String? ?? '').trim();
    final stateLabel = rawState.isNotEmpty
        ? rawState
        : (running ? 'running' : 'stopped');
    final activeAgents = _readInt(json['active_agents']);
    final activeSessions = _readInt(json['active_sessions']);
    final busy =
        json['gateway_busy'] == true ||
        (running && activeAgents > 0 && json['gateway_busy'] == null);
    final rawExit = (json['gateway_exit_reason'] as String?)?.trim();
    final shared = <String>[];
    final rawShared = json['gateway_shared_with'];
    if (rawShared is List) {
      for (final item in rawShared) {
        if (item is String && item.trim().isNotEmpty) {
          shared.add(item.trim());
        }
      }
    }
    return GatewayLifecycleSnapshot(
      running: running,
      stateLabel: stateLabel,
      busy: busy,
      activeAgents: activeAgents,
      activeSessions: activeSessions,
      exitReason: rawExit == null || rawExit.isEmpty ? null : rawExit,
      sharedWith: shared,
    );
  }

  bool get isDraining => stateLabel.toLowerCase() == 'draining';

  String get displayState {
    final normalized = stateLabel.trim().toLowerCase();
    return switch (normalized) {
      'running' => busy ? 'Busy' : 'Running',
      'stopped' => 'Stopped',
      'draining' => 'Draining',
      'starting' => 'Starting',
      'stopping' => 'Stopping',
      'degraded' => 'Degraded',
      '' => running ? 'Running' : 'Stopped',
      _ => '${normalized[0].toUpperCase()}${normalized.substring(1)}',
    };
  }
}

/// Structured refusal returned when `POST /api/gateway/stop` hits HTTP 409
/// because live sessions are active and `interrupt=true` has not been confirmed.
class GatewayBusyException implements Exception {
  final String message;
  final int statusCode;
  final bool canInterrupt;

  const GatewayBusyException(
    this.message, {
    this.statusCode = 409,
    this.canInterrupt = true,
  });

  @override
  String toString() => message;
}

/// One session's checkpoint footprint from stock `GET /api/ops/checkpoints`.
class CheckpointSessionUsage {
  final String sessionId;
  final int fileCount;
  final int bytes;

  const CheckpointSessionUsage({
    required this.sessionId,
    required this.fileCount,
    required this.bytes,
  });

  factory CheckpointSessionUsage.fromJson(Map<String, dynamic> json) {
    final sessionId =
        (json['session'] as String? ?? json['session_id'] as String? ?? '')
            .trim();
    final fileCount = _readInt(json['files'] ?? json['file_count']);
    final bytes = _readInt(json['bytes']);
    return CheckpointSessionUsage(
      sessionId: sessionId,
      fileCount: fileCount < 0 ? 0 : fileCount,
      bytes: bytes < 0 ? 0 : bytes,
    );
  }
}

/// Aggregate rollback checkpoint storage summary from `GET /api/ops/checkpoints`.
class CheckpointsStorageSummary {
  final List<CheckpointSessionUsage> sessions;
  final int totalBytes;
  final int totalFiles;

  CheckpointsStorageSummary({
    required List<CheckpointSessionUsage> sessions,
    required this.totalBytes,
    int? totalFiles,
  }) : sessions = List<CheckpointSessionUsage>.unmodifiable(sessions),
       totalFiles =
           totalFiles ??
           sessions.fold<int>(0, (sum, entry) => sum + entry.fileCount);

  factory CheckpointsStorageSummary.fromJson(Map<String, dynamic> json) {
    final rawSessions = json['sessions'];
    final sessions = <CheckpointSessionUsage>[];
    if (rawSessions is List) {
      for (final row in rawSessions) {
        if (row is Map) {
          sessions.add(
            CheckpointSessionUsage.fromJson(Map<String, dynamic>.from(row)),
          );
        }
      }
    }
    final summedBytes = sessions.fold<int>(0, (sum, item) => sum + item.bytes);
    final rawTotal = json['total_bytes'];
    final totalBytes = rawTotal is num ? rawTotal.toInt() : summedBytes;
    return CheckpointsStorageSummary(
      sessions: sessions,
      totalBytes: totalBytes < 0 ? 0 : totalBytes,
    );
  }

  int get sessionCount => sessions.length;

  bool get isEmpty => totalBytes == 0 && totalFiles == 0 && sessions.isEmpty;

  String get formatBytes => formatByteCount(totalBytes);

  static String formatByteCount(int bytes) {
    if (bytes <= 0) return '0 B';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    const gb = mb * 1024.0;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(1)} KB';
    return '$bytes B';
  }
}

/// Pending DM pairing request from stock `GET /api/pairing`.
class PairingPendingRequest {
  final String id;
  final String platform;
  final String userId;
  final String username;
  final String? code;
  final DateTime? createdAt;
  final int? ageMinutes;

  const PairingPendingRequest({
    required this.id,
    required this.platform,
    required this.userId,
    required this.username,
    this.code,
    this.createdAt,
    this.ageMinutes,
  });

  factory PairingPendingRequest.fromJson(Map<String, dynamic> json) {
    final id = (json['request_id'] as String? ?? json['id'] as String? ?? '')
        .trim();
    final platform = (json['platform'] as String? ?? '').trim().toLowerCase();
    final userId = '${json['user_id'] ?? ''}'.trim();
    final username =
        (json['user_name'] as String? ?? json['username'] as String? ?? '')
            .trim();
    final rawCode = (json['code'] as String?)?.trim();
    final rawAge = json['age_minutes'];
    return PairingPendingRequest(
      id: id,
      platform: platform,
      userId: userId,
      username: username,
      code: rawCode == null || rawCode.isEmpty ? null : rawCode,
      createdAt: _parseTimestamp(json['created_at']),
      ageMinutes: rawAge is num ? rawAge.toInt() : null,
    );
  }

  String get displayUser => username.isNotEmpty ? username : userId;

  bool get canApproveByRequestId => id.isNotEmpty;
}

/// Approved DM pairing user from stock `GET /api/pairing`.
class PairingApprovedUser {
  final String platform;
  final String userId;
  final String username;
  final DateTime? approvedAt;

  const PairingApprovedUser({
    required this.platform,
    required this.userId,
    required this.username,
    this.approvedAt,
  });

  factory PairingApprovedUser.fromJson(Map<String, dynamic> json) {
    final platform = (json['platform'] as String? ?? '').trim().toLowerCase();
    final userId = '${json['user_id'] ?? ''}'.trim();
    final username =
        (json['user_name'] as String? ?? json['username'] as String? ?? '')
            .trim();
    return PairingApprovedUser(
      platform: platform,
      userId: userId,
      username: username,
      approvedAt: _parseTimestamp(json['approved_at']),
    );
  }

  String get displayUser => username.isNotEmpty ? username : userId;
}

/// Snapshot of pending and approved pairing entries from `GET /api/pairing`.
class PairingSnapshot {
  final List<PairingPendingRequest> pending;
  final List<PairingApprovedUser> approved;

  PairingSnapshot({
    List<PairingPendingRequest> pending = const [],
    List<PairingApprovedUser> approved = const [],
  }) : pending = List<PairingPendingRequest>.unmodifiable(pending),
       approved = List<PairingApprovedUser>.unmodifiable(approved);

  factory PairingSnapshot.fromJson(Map<String, dynamic> json) {
    final pending = <PairingPendingRequest>[];
    final rawPending = json['pending'];
    if (rawPending is List) {
      for (final row in rawPending) {
        if (row is Map) {
          pending.add(
            PairingPendingRequest.fromJson(Map<String, dynamic>.from(row)),
          );
        }
      }
    }
    final approved = <PairingApprovedUser>[];
    final rawApproved = json['approved'];
    if (rawApproved is List) {
      for (final row in rawApproved) {
        if (row is Map) {
          approved.add(
            PairingApprovedUser.fromJson(Map<String, dynamic>.from(row)),
          );
        }
      }
    }
    return PairingSnapshot(pending: pending, approved: approved);
  }

  bool get isEmpty => pending.isEmpty && approved.isEmpty;
}

/// One redacted credential entry from stock `GET /api/credentials/pool`.
///
/// `index` is 1-based to match stock `DELETE /api/credentials/pool/{provider}/{index}`.
class CredentialPoolEntry {
  final String provider;
  final int index;
  final String id;
  final String label;
  final String keyPreview;
  final int priority;
  final String? lastStatus;
  final int requestCount;
  final String? authType;
  final String? source;
  final bool hasRefresh;

  const CredentialPoolEntry({
    required this.provider,
    required this.index,
    this.id = '',
    required this.label,
    required this.keyPreview,
    required this.priority,
    this.lastStatus,
    required this.requestCount,
    this.authType,
    this.source,
    this.hasRefresh = false,
  });

  factory CredentialPoolEntry.fromJson(
    Map<String, dynamic> json, {
    String? provider,
  }) {
    final resolvedProvider =
        (provider ?? json['provider'] as String? ?? '').trim().toLowerCase();
    final index = _readInt(json['index'], fallback: 1);
    final label = (json['label'] as String? ?? '').trim();
    final preview =
        (json['token_preview'] as String? ??
                json['key_preview'] as String? ??
                '')
            .trim();
    final rawStatus = (json['last_status'] as String?)?.trim();
    final rawAuthType = (json['auth_type'] as String?)?.trim();
    final rawSource = (json['source'] as String?)?.trim();
    return CredentialPoolEntry(
      provider: resolvedProvider,
      index: index,
      id: (json['id'] as String? ?? '').trim(),
      label: label.isNotEmpty ? label : '$resolvedProvider #$index',
      keyPreview: preview,
      priority: _readInt(json['priority']),
      lastStatus: rawStatus == null || rawStatus.isEmpty ? null : rawStatus,
      requestCount: _readInt(json['request_count']),
      authType: rawAuthType == null || rawAuthType.isEmpty ? null : rawAuthType,
      source: rawSource == null || rawSource.isEmpty ? null : rawSource,
      hasRefresh: json['has_refresh'] == true,
    );
  }

  String get identityKey => '$provider:$index';

  /// True when this pool entry was auto-seeded from a primary `.env` variable
  /// (`env:<VAR>`). Removing it via the pool endpoint would also clear `.env`.
  bool get isEnvPrimary => (source ?? '').toLowerCase().startsWith('env:');

  /// True when this pool entry represents an OAuth / subscription token rather
  /// than a static API key.
  bool get isOAuth => (authType ?? '').toLowerCase() == 'oauth';

  /// True when this pool entry is an additional manually-added API key for
  /// rotation/fallback rather than the primary `.env` key or an OAuth login.
  bool get isManualBackup => !isEnvPrimary && !isOAuth;

  /// True when this pool entry is an incomplete static API-key row (never an
  /// OAuth or refresh-token credential) with no key preview stored.
  bool get isIncompleteApiKey => !isOAuth && !hasRefresh && keyPreview.isEmpty;
}

/// Whether a provider's credential-pool entries belong exclusively to the
/// viewed profile, also appear in `default` while inheritance is enabled, or
/// could not be verified.
enum CredentialPoolOwnership {
  /// Provably owned by the viewed profile (viewing `default`, inheritance
  /// disabled via `auth.inherit_default_logins: false`, or entries do not
  /// match `default`).
  selfOwned,

  /// Matching entries also exist in `default` while
  /// `auth.inherit_default_logins` is enabled. Stock `GET /api/credentials/pool`
  /// cannot distinguish a borrowed `default` entry from a `--clone-all` copy,
  /// so removal is withheld on the non-default profile and directed to
  /// `default`.
  sharedWithDefault,

  /// Ownership could not be verified (for example, the `default` pool or
  /// profile config read failed). Destructive removal is withheld.
  unknown,
}

/// Outcome of removing confirmed incomplete (empty-preview) credential-pool
/// entries from a profile.
enum IncompleteProviderRemovalStatus {
  /// All confirmed incomplete entries were removed and no incomplete entry
  /// remains visible for the provider.
  removed,

  /// Confirmed self-owned shadow entries were removed from the active profile,
  /// exposing a separate matching entry in `default`.
  removedLocalShadow,

  /// Removal was refused, aborted during preflight, or failed on the server.
  failed,
}

/// Result returned by [CredentialPoolSession.removeIncompleteProvider].
final class IncompleteProviderRemovalResult {
  const IncompleteProviderRemovalResult.removed()
    : status = IncompleteProviderRemovalStatus.removed,
      message = null;

  const IncompleteProviderRemovalResult.removedLocalShadow(String this.message)
    : status = IncompleteProviderRemovalStatus.removedLocalShadow;

  const IncompleteProviderRemovalResult.failed(String this.message)
    : status = IncompleteProviderRemovalStatus.failed;

  final IncompleteProviderRemovalStatus status;
  final String? message;

  bool get succeeded => status != IncompleteProviderRemovalStatus.failed;
}

/// Flattened snapshot of all pooled credentials from `GET /api/credentials/pool`.
class CredentialPoolSnapshot {
  final List<CredentialPoolEntry> entries;

  CredentialPoolSnapshot({List<CredentialPoolEntry> entries = const []})
    : entries = List<CredentialPoolEntry>.unmodifiable(entries);

  factory CredentialPoolSnapshot.fromJson(Map<String, dynamic> json) {
    final entries = <CredentialPoolEntry>[];
    final rawProviders = json['providers'];
    if (rawProviders is List) {
      for (final group in rawProviders) {
        if (group is! Map) continue;
        final provider = (group['provider'] as String? ?? '')
            .trim()
            .toLowerCase();
        final rawEntries = group['entries'];
        if (rawEntries is! List) continue;
        for (var i = 0; i < rawEntries.length; i++) {
          final row = rawEntries[i];
          if (row is! Map) continue;
          final map = Map<String, dynamic>.from(row);
          map.putIfAbsent('index', () => i + 1);
          entries.add(CredentialPoolEntry.fromJson(map, provider: provider));
        }
      }
    } else if (json['entries'] is List) {
      final rawEntries = json['entries'] as List;
      for (var i = 0; i < rawEntries.length; i++) {
        final row = rawEntries[i];
        if (row is! Map) continue;
        final map = Map<String, dynamic>.from(row);
        map.putIfAbsent('index', () => i + 1);
        entries.add(CredentialPoolEntry.fromJson(map));
      }
    }
    return CredentialPoolSnapshot(entries: entries);
  }

  bool get isEmpty => entries.isEmpty;

  List<String> get providers {
    final names = <String>{for (final entry in entries) entry.provider};
    return List<String>.unmodifiable(names.toList()..sort());
  }

  List<CredentialPoolEntry> entriesFor(String provider) {
    final normalized = provider.trim().toLowerCase();
    if (normalized.isEmpty) return const [];
    return List<CredentialPoolEntry>.unmodifiable(
      entries.where((entry) => entry.provider == normalized),
    );
  }

  static bool entriesMatchIdentity(
    CredentialPoolEntry a,
    CredentialPoolEntry b,
  ) {
    if (a.provider != b.provider) return false;
    if (a.id.isNotEmpty || b.id.isNotEmpty) {
      return a.id == b.id;
    }
    return a.source == b.source &&
        a.label == b.label &&
        a.authType == b.authType &&
        a.keyPreview == b.keyPreview;
  }

  /// True when [entry] is an empty-preview `env:*` pool row on a non-`default`
  /// profile with login inheritance enabled whose matching row in `default`
  /// has a non-empty static API-key preview.
  ///
  /// Stock Hermes persists `env:*` pool references in `auth.json` without their
  /// secret and re-hydrates them from the active profile's `.env` on each load.
  /// When a named profile falls back to `default`'s `auth.json` without setting
  /// the same `.env` variable locally, `GET /api/credentials/pool` returns
  /// `default`'s `env:*` stub with an empty preview even though `default`'s key
  /// is valid.
  static bool isBorrowedHealthyDefaultEnvEntry({
    required String profileName,
    required CredentialPoolEntry entry,
    CredentialPoolSnapshot? defaultSnapshot,
    bool? inheritsDefaultLogins,
  }) {
    if (profileName.trim().toLowerCase() == 'default') return false;
    if (inheritsDefaultLogins != true || defaultSnapshot == null) return false;
    if (!entry.isEnvPrimary || !entry.isIncompleteApiKey) return false;
    final entrySource = (entry.source ?? '').trim().toLowerCase();
    return defaultSnapshot.entriesFor(entry.provider).any((defEntry) {
      if (!defEntry.isEnvPrimary ||
          defEntry.isOAuth ||
          defEntry.hasRefresh ||
          defEntry.keyPreview.isEmpty) {
        return false;
      }
      if (entry.id.isNotEmpty || defEntry.id.isNotEmpty) {
        return entry.id == defEntry.id;
      }
      return entrySource == (defEntry.source ?? '').trim().toLowerCase() &&
          entry.label == defEntry.label &&
          entry.authType == defEntry.authType;
    });
  }

  /// Determines whether [candidates] (or all [provider] entries on
  /// [profileName] when omitted) are provably self-owned, overlap with entries
  /// in `default` while inheritance is enabled, or cannot be verified.
  static CredentialPoolOwnership resolveOwnership({
    required String profileName,
    required String provider,
    required CredentialPoolSnapshot profileSnapshot,
    CredentialPoolSnapshot? defaultSnapshot,
    bool? inheritsDefaultLogins,
    List<CredentialPoolEntry>? candidates,
  }) {
    if (profileName.trim().toLowerCase() == 'default') {
      return CredentialPoolOwnership.selfOwned;
    }
    if (inheritsDefaultLogins == false) {
      return CredentialPoolOwnership.selfOwned;
    }
    if (defaultSnapshot == null) {
      return CredentialPoolOwnership.unknown;
    }
    final checked = candidates ?? profileSnapshot.entriesFor(provider);
    final def = defaultSnapshot.entriesFor(provider);
    if (checked.isEmpty || def.isEmpty) {
      return CredentialPoolOwnership.selfOwned;
    }
    final hasSharedCandidate = checked.any(
      (entry) =>
          def.any((defEntry) => entriesMatchIdentity(entry, defEntry)),
    );
    if (!hasSharedCandidate) {
      return CredentialPoolOwnership.selfOwned;
    }
    return inheritsDefaultLogins == true
        ? CredentialPoolOwnership.sharedWithDefault
        : CredentialPoolOwnership.unknown;
  }
}

/// Immutable typed observation of a profile's credential pool together with
/// the `default` ownership context resolved by `CredentialPoolSession`.
final class CredentialPoolObservation {
  const CredentialPoolObservation({
    required this.profileName,
    required this.snapshot,
    this.defaultSnapshot,
    this.inheritsDefaultLogins,
  });

  final String profileName;
  final CredentialPoolSnapshot snapshot;
  final CredentialPoolSnapshot? defaultSnapshot;
  final bool? inheritsDefaultLogins;

  List<CredentialPoolEntry> get entries => snapshot.entries;

  CredentialPoolOwnership ownershipFor(
    String provider, {
    List<CredentialPoolEntry>? candidates,
  }) => CredentialPoolSnapshot.resolveOwnership(
    profileName: profileName,
    provider: provider,
    profileSnapshot: snapshot,
    defaultSnapshot: defaultSnapshot,
    inheritsDefaultLogins: inheritsDefaultLogins,
    candidates: candidates,
  );

  bool isBorrowedHealthyDefaultEnvEntry(CredentialPoolEntry entry) =>
      CredentialPoolSnapshot.isBorrowedHealthyDefaultEnvEntry(
        profileName: profileName,
        entry: entry,
        defaultSnapshot: defaultSnapshot,
        inheritsDefaultLogins: inheritsDefaultLogins,
      );

  bool isEffectivelyIncompleteApiKey(CredentialPoolEntry entry) =>
      entry.isIncompleteApiKey && !isBorrowedHealthyDefaultEnvEntry(entry);

  String removalTargetProfileFor(
    String provider, {
    List<CredentialPoolEntry>? candidates,
  }) =>
      ownershipFor(provider, candidates: candidates) ==
          CredentialPoolOwnership.sharedWithDefault
      ? 'default'
      : profileName;
}

/// Downloaded profile archive (.zip) bytes with immutable backing storage.
final class ProfileArchiveExportResult {
  final String filename;
  final Uint8List bytes;
  final String? archivePath;
  final bool saved;

  ProfileArchiveExportResult({
    required this.filename,
    required List<int> bytes,
    this.archivePath,
    this.saved = true,
  }) : bytes = Uint8List.fromList(bytes).asUnmodifiableView();
}

/// User-selected local archive file ready for upload to `POST /api/ops/import-upload`.
final class PickedArchiveFile {
  final String filename;
  final Uint8List bytes;

  PickedArchiveFile({required this.filename, required List<int> bytes})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();
}

/// Result of uploading a profile archive to `POST /api/ops/import-upload`.
class ProfileArchiveImportResult {
  final bool ok;
  final String detail;
  final String? restoredProfile;
  final int? uploadedBytes;
  final int? actionPid;

  const ProfileArchiveImportResult({
    required this.ok,
    required this.detail,
    this.restoredProfile,
    this.uploadedBytes,
    this.actionPid,
  });

  factory ProfileArchiveImportResult.fromJson(
    Map<String, dynamic> json, {
    String? profileName,
  }) {
    final ok = json['ok'] == true;
    final rawProfile =
        (json['restored_profile'] as String? ??
                json['profile'] as String? ??
                profileName)
            ?.trim();
    final restoredProfile = rawProfile == null || rawProfile.isEmpty
        ? null
        : rawProfile;
    final rawDetail =
        (json['detail'] as String? ?? json['message'] as String?)?.trim();
    final uploaded = json['uploaded_bytes'] is num
        ? (json['uploaded_bytes'] as num).toInt()
        : null;
    final pid = json['pid'] is num ? (json['pid'] as num).toInt() : null;
    final detail = rawDetail != null && rawDetail.isNotEmpty
        ? rawDetail
        : ok
        ? (restoredProfile != null
              ? 'Archive import started for $restoredProfile.'
              : 'Archive import started.')
        : 'Archive import failed.';
    return ProfileArchiveImportResult(
      ok: ok,
      detail: detail,
      restoredProfile: restoredProfile,
      uploadedBytes: uploaded,
      actionPid: pid,
    );
  }
}

int _readInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

DateTime? _parseTimestamp(Object? value) {
  if (value == null) return null;
  if (value is num) {
    final raw = value.toDouble();
    if (!raw.isFinite || raw <= 0) return null;
    // Stock Hermes writes Unix epoch seconds (`time.time()`), while some callers
    // may pass milliseconds. Values > 1e11 are treated as milliseconds.
    final millis = raw > 1e11 ? raw.round() : (raw * 1000).round();
    return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed)?.toUtc();
  }
  return null;
}
