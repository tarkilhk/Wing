import 'dart:convert';
import 'package:crypto/crypto.dart';

final class InstalledSkill {
  const InstalledSkill(
    this.name,
    this.description,
    this.provenance,
    this.usage, {
    required this.locked,
    this.enabled = true,
    this.path,
    this.revoked,
    this.hubName,
  });
  final String name, description, provenance;
  final int usage;
  final bool locked;
  final bool enabled;
  final String? path;
  final String? revoked;

  /// Lock-file key recorded in `.hub/lock.json` when it differs from [name].
  final String? hubName;
  String get hubLockKey => hubName ?? name;
  bool get isRevoked => revoked != null && revoked!.isNotEmpty;
  String get identityKey => path ?? name;
  bool get editable =>
      !isRevoked && provenance == 'agent' && !name.startsWith('memory:');
  bool get lockable => !isRevoked;
  bool get uninstallable => provenance == 'hub';
  bool matches(String query) =>
      '$name ${hubName ?? ''} $description ${revoked ?? ''}'
          .toLowerCase()
          .contains(query.toLowerCase());

  static List<InstalledSkill> decode(Map<String, dynamic> response) {
    final rows = response['data'];
    if (rows is! List) throw const FormatException('Invalid skill library');
    final keys = <String>{};
    final decoded = <InstalledSkill>[];
    for (final row in rows) {
      if (row is! Map ||
          row['usage'] is! int ||
          row['enabled'] is! bool ||
          row['locked'] is! bool) {
        throw const FormatException('Invalid installed skill');
      }
      final name = _text(row, 'name');
      final path = _optionalString(row, 'path');
      final revoked = _optionalTrimmed(row, 'revoked');
      final hubName = _optionalTrimmed(row, 'hub_name');
      final key = path ?? name;
      if (!keys.add(key)) {
        throw const FormatException('Invalid installed skill');
      }
      decoded.add(
        InstalledSkill(
          name,
          _text(row, 'description', empty: true),
          _text(row, 'provenance'),
          row['usage'] as int,
          locked: row['locked'] as bool,
          enabled: row['enabled'] as bool,
          path: path,
          revoked: revoked,
          hubName: hubName,
        ),
      );
    }
    return List.unmodifiable(decoded);
  }
}

final class HubSkill {
  const HubSkill(this.name, this.description, this.source, this.identifier);
  final String name, description, source, identifier;
  static List<HubSkill> decode(
    Map<String, dynamic> response, {
    required bool searching,
  }) {
    final rows = response[searching ? 'results' : 'skills'];
    if (rows is! List) throw const FormatException('Invalid skill catalog');
    final ids = <String>{};
    return List.unmodifiable([
      for (final row in rows)
        if (row is Map && ids.add(_text(row, 'identifier')))
          HubSkill(
            _text(row, 'name'),
            _text(row, 'description', empty: true),
            _text(row, 'source', empty: true),
            _text(row, 'identifier'),
          )
        else
          throw const FormatException('Invalid catalog skill'),
    ]);
  }
}

final class SkillInstructions {
  const SkillInstructions(this.name, this.content, this.sourcePath);
  final String name, content;
  final String? sourcePath;
  static SkillInstructions decode(Map<String, dynamic> response, String name) {
    if (response['name'] != name || response['content'] is! String) {
      throw const FormatException('Invalid skill instructions');
    }
    return SkillInstructions(
      name,
      response['content'] as String,
      response['path'] is String ? response['path'] as String : null,
    );
  }
}

/// Only updates reported by Hermes; omitted installations have unknown status.
final class HubSkillUpdate {
  const HubSkillUpdate(this.name, this.identifier, this.source);
  final String name, identifier, source;

  static List<HubSkillUpdate> decode(Map<String, dynamic> response) {
    final rows = response['updates'];
    if (rows is! List) throw const FormatException('Invalid Hub update check');
    return List.unmodifiable([
      for (final row in rows)
        if (row is Map)
          HubSkillUpdate(
            _text(row, 'name'),
            _text(row, 'identifier', empty: true),
            _text(row, 'source', empty: true),
          )
        else
          throw const FormatException('Invalid Hub update'),
    ]);
  }
}

final class HubUpdatesObservation {
  HubUpdatesObservation({
    required Iterable<HubSkillUpdate>? updates,
    required this.pending,
    required this.explicit,
    required this.canCheck,
    required this.error,
  }) : updates = updates == null ? null : List.unmodifiable(updates);

  final List<HubSkillUpdate>? updates;
  final bool pending, explicit, canCheck;
  final String? error;
  bool get showingProgress => pending && explicit;
}

final class SkillPreview {
  SkillPreview(
    this.name,
    this.source,
    this.trust,
    this.content, {
    Iterable<String> files = const [],
    this.repo,
    Iterable<String> tags = const [],
  }) : files = List.unmodifiable(files),
       tags = List.unmodifiable(tags);
  final String name, source, trust, content;
  final List<String> files;
  final String? repo;
  final List<String> tags;
  static SkillPreview decode(Map<String, dynamic> response, String identifier) {
    if (response['identifier'] != identifier) {
      throw const FormatException(
        'Skill preview belongs to another catalog entry',
      );
    }
    return SkillPreview(
      _text(response, 'name'),
      _text(response, 'source', empty: true),
      _text(response, 'trust_level'),
      _text(response, 'skill_md', empty: true),
      files: _optionalStringList(response, 'files'),
      repo: _optionalTrimmed(response, 'repo'),
      tags: _optionalStringList(response, 'tags', trim: true),
    );
  }
}

enum SkillScanPolicy {
  allow,
  ask,
  block;

  static SkillScanPolicy parse(String value) => switch (value) {
    'allow' => SkillScanPolicy.allow,
    'ask' => SkillScanPolicy.ask,
    'block' => SkillScanPolicy.block,
    _ => throw const FormatException('Invalid skill security scan policy'),
  };
}

final class SkillSecurityFinding {
  const SkillSecurityFinding({
    required this.severity,
    required this.category,
    required this.description,
    this.file,
    this.line,
  });

  final String severity;
  final String category;
  final String description;
  final String? file;
  final int? line;

  String? get location {
    if (file == null || file!.isEmpty) return null;
    return line != null ? '$file:$line' : file;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SkillSecurityFinding &&
          severity == other.severity &&
          category == other.category &&
          description == other.description &&
          file == other.file &&
          line == other.line;

  @override
  int get hashCode => Object.hash(severity, category, description, file, line);
}

final class SkillSecurityScan {
  SkillSecurityScan({
    required this.verdict,
    required this.summary,
    required this.policy,
    required this.policyReason,
    Iterable<SkillSecurityFinding> findings = const [],
    Map<String, int> severityCounts = const {},
    this.revokedNotice,
  }) : findings = List.unmodifiable(findings),
       severityCounts = Map.unmodifiable(severityCounts);

  factory SkillSecurityScan.revoked(String notice) {
    final trimmed = notice.trim();
    final message = trimmed.isEmpty
        ? 'This skill has been revoked and cannot be installed.'
        : trimmed;
    return SkillSecurityScan(
      verdict: 'revoked',
      summary: message,
      policy: SkillScanPolicy.block,
      policyReason: message,
      revokedNotice: message,
    );
  }

  final String verdict;
  final String summary;
  final SkillScanPolicy policy;
  final String policyReason;
  final List<SkillSecurityFinding> findings;
  final Map<String, int> severityCounts;
  final String? revokedNotice;

  bool get isRevoked => revokedNotice != null && revokedNotice!.isNotEmpty;
  bool get blocksInstall => isRevoked || policy == SkillScanPolicy.block;
  bool get requiresReviewConfirmation =>
      !blocksInstall && policy == SkillScanPolicy.ask;

  /// Returns `true` only when [other] has the same policy, verdict, summary,
  /// revocation state, severity counts, and findings as this scan so install
  /// consent remains bound to what the user reviewed.
  bool matchesReviewed(SkillSecurityScan other) {
    if (verdict != other.verdict ||
        summary != other.summary ||
        policy != other.policy ||
        policyReason != other.policyReason ||
        revokedNotice != other.revokedNotice ||
        findings.length != other.findings.length ||
        severityCounts.length != other.severityCounts.length) {
      return false;
    }
    for (var i = 0; i < findings.length; i++) {
      if (findings[i] != other.findings[i]) return false;
    }
    for (final entry in severityCounts.entries) {
      if (other.severityCounts[entry.key] != entry.value) return false;
    }
    return true;
  }

  static SkillSecurityScan decode(
    Map<String, dynamic> response,
    String identifier,
  ) {
    final returnedId = response['identifier'];
    if (returnedId != null && returnedId != identifier) {
      throw const FormatException(
        'Skill security scan belongs to another catalog entry',
      );
    }
    final verdict = _text(response, 'verdict');
    final summary = _text(response, 'summary', empty: true);
    final policy = SkillScanPolicy.parse(_text(response, 'policy'));
    final policyReason = _text(response, 'policy_reason', empty: true);
    final rawFindings = response['findings'];
    if (rawFindings != null && rawFindings is! List) {
      throw const FormatException('Invalid skill scan findings');
    }
    final findings = <SkillSecurityFinding>[];
    if (rawFindings is List) {
      for (final row in rawFindings) {
        if (row is! Map) {
          throw const FormatException('Invalid skill scan finding');
        }
        final line = row['line'];
        if (line != null && line is! int) {
          throw const FormatException('Invalid skill scan finding line');
        }
        findings.add(
          SkillSecurityFinding(
            severity: _text(row, 'severity'),
            category: _text(row, 'category', empty: true),
            description: _text(row, 'description', empty: true),
            file: _optionalString(row, 'file'),
            line: line as int?,
          ),
        );
      }
    }
    final rawCounts = response['severity_counts'];
    if (rawCounts != null && rawCounts is! Map) {
      throw const FormatException('Invalid skill scan severity counts');
    }
    final counts = <String, int>{};
    if (rawCounts is Map) {
      for (final entry in rawCounts.entries) {
        if (entry.key is! String || entry.value is! int) {
          throw const FormatException('Invalid skill scan severity count');
        }
        counts[entry.key as String] = entry.value as int;
      }
    }
    return SkillSecurityScan(
      verdict: verdict,
      summary: summary,
      policy: policy,
      policyReason: policyReason,
      findings: findings,
      severityCounts: counts,
    );
  }
}

/// Issued identities name borrowed child routes. The owner checks object identity.
final class SkillDetailRoute {
  SkillDetailRoute(this.skill);
  final InstalledSkill skill;
}

final class SkillPreviewRoute {
  SkillPreviewRoute(this.skill);
  final HubSkill skill;
}

final class SkillEditorRoute {
  SkillEditorRoute(this.name, this.initial, {this.path});
  final String name, initial;
  final String? path;
  String get identityKey => path ?? name;
}

final class SkillEditObservation {
  const SkillEditObservation(this.saved, this.draft, this.closeGranted);
  final String saved, draft;
  final bool closeGranted;
  bool get dirty => saved != draft;
  String? get validationError => draft.startsWith('\uFEFF')
      ? 'Remove the leading byte-order mark. Hermes omits it when reading instructions.'
      : draft.trim().isEmpty
      ? 'Instructions cannot be empty.'
      : null;
}

enum SkillsPhase { idle, reading, confirming, saving, result }

final class ProfileSkillsState {
  ProfileSkillsState({
    required Iterable<InstalledSkill> installed,
    required Iterable<HubSkill> catalog,
    required this.instructions,
    required this.preview,
    this.previewScan,
    this.previewScanError,
    required this.edit,
    required this.phase,
    required this.verified,
    required this.hasObservation,
    required this.partial,
    required this.reviewRequired,
    required this.error,
    required this.notice,
    required this.hubUpdates,
    required this.explicitRead,
  }) : installed = List.unmodifiable(installed),
       catalog = List.unmodifiable(catalog);
  final List<InstalledSkill> installed;
  final List<HubSkill> catalog;
  final SkillInstructions? instructions;
  final SkillPreview? preview;
  final SkillSecurityScan? previewScan;
  final String? previewScanError;
  final SkillEditObservation? edit;
  final SkillsPhase phase;
  final bool verified, hasObservation, partial, reviewRequired;
  final String? error, notice;
  final HubUpdatesObservation hubUpdates;
  final bool explicitRead;
  bool hasCollidingSkillName(String name) =>
      installed.where((skill) => skill.name == name).length > 1;
  bool get showingReadProgress =>
      phase == SkillsPhase.reading && (explicitRead || !hasObservation);
  bool get busy => phase != SkillsPhase.idle;
  bool get saving => phase == SkillsPhase.saving;
  bool get canMutate => !busy && verified && !reviewRequired;
  bool get canSave =>
      canMutate && edit?.dirty == true && edit?.validationError == null;
  bool get canPopEditor =>
      edit?.closeGranted == true || !busy && edit?.dirty == false;
}

String skillHubActionName(String verb, String key, {String? profile}) {
  final normalized = key.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-');
  final trimmed = normalized.replaceAll(RegExp(r'^-+|-+$'), '');
  final slug = trimmed.isEmpty
      ? 'skill'
      : trimmed.substring(0, trimmed.length > 48 ? 48 : trimmed.length);
  final profileKey = (profile == null || profile.trim().isEmpty
          ? 'current'
          : profile.trim())
      .toLowerCase();
  final digestInput = '$profileKey:$key';
  return 'skills-$verb-$slug-${sha1.convert(utf8.encode(digestInput)).toString().substring(0, 8)}';
}

String _text(Map row, String key, {bool empty = false}) {
  final value = row[key];
  if (value is! String || !empty && value.isEmpty) {
    throw const FormatException('Invalid skill metadata');
  }
  return value;
}

String? _optionalString(Map row, String key) {
  final value = row[key];
  if (value == null) return null;
  if (value is! String) {
    throw const FormatException('Invalid skill metadata');
  }
  return value.isEmpty ? null : value;
}

String? _optionalTrimmed(Map row, String key) {
  final value = _optionalString(row, key);
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

List<String> _optionalStringList(
  Map row,
  String key, {
  bool trim = false,
}) {
  final value = row[key];
  if (value == null) return const [];
  if (value is! List) {
    throw const FormatException('Invalid skill metadata');
  }
  final out = <String>[];
  for (final item in value) {
    if (item is! String) {
      throw const FormatException('Invalid skill metadata');
    }
    final normalized = trim ? item.trim() : item;
    if (normalized.isNotEmpty) out.add(normalized);
  }
  return out;
}
