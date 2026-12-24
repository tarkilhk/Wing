import 'package:flutter/foundation.dart';

import '../models/provider_inventory.dart';
import '../models/provider_access.dart';
import '../models/provider_recovery.dart';
import 'administration_repository.dart';
import 'connection_manager.dart';
import 'ws_client.dart';

/// Maps Wing's OAuth catalog identifiers to upstream `provider.auth.*` slugs.
String normalizeProviderAuthSlug(String providerId) {
  final slug = providerId.trim().toLowerCase();
  if (slug == 'claude-code') return 'anthropic';
  return slug;
}

String _normalizeProfileKey(String? profile) {
  final trimmed = profile?.trim();
  return (trimmed == null || trimmed.isEmpty) ? 'default' : trimmed;
}

bool _isUnsupportedAuthMethodError(Object error) {
  if (error is JsonRpcError) {
    if (error.code == -32601 || error.reason == 'method_not_found') {
      return true;
    }
    final lower = error.message.toLowerCase();
    return lower.contains('unknown method') ||
        lower.contains('method not found') ||
        lower.contains('not supported');
  }
  return false;
}

/// Live OAuth auth-health states emitted by Hermes `provider.auth.*`.
enum ProviderAuthHealthStatus {
  healthy,
  stale,
  absent;

  static ProviderAuthHealthStatus? tryParse(Object? raw) => switch (raw) {
    'healthy' => ProviderAuthHealthStatus.healthy,
    'stale' => ProviderAuthHealthStatus.stale,
    'absent' => ProviderAuthHealthStatus.absent,
    _ => null,
  };

  String get wireValue => name;
}

/// Immutable observation parsed from Hermes `ProviderAuthChangedPayload`
/// (`tui_gateway/contracts/provider_auth.py`).
@immutable
class ProviderAuthHealth {
  const ProviderAuthHealth({
    required this.provider,
    required this.providerLabel,
    required this.status,
    required this.cliCommand,
    required this.checkedAt,
    this.reason,
    this.detail,
    this.profile,
  });

  final String provider;
  final String providerLabel;
  final ProviderAuthHealthStatus status;
  final String cliCommand;
  final DateTime checkedAt;
  final String? reason;
  final String? detail;

  /// Owning profile reported by upstream (`null` denotes `'default'` unless
  /// scoped by the receiving profile channel).
  final String? profile;

  /// Canonical profile name (`'default'` when omitted).
  String get normalizedProfile => _normalizeProfileKey(profile);

  bool get isHealthy => status == ProviderAuthHealthStatus.healthy;
  bool get isStale => status == ProviderAuthHealthStatus.stale;
  bool get isAbsent => status == ProviderAuthHealthStatus.absent;

  /// Parses a `ProviderAuthChangedPayload` map. Throws [FormatException] when
  /// required `provider` or `status` fields are missing or invalid.
  factory ProviderAuthHealth.fromJson(
    Map<String, dynamic> json, {
    String? fallbackProfile,
  }) {
    final rawProvider = json['provider'];
    if (rawProvider is! String || rawProvider.trim().isEmpty) {
      throw const FormatException('ProviderAuthHealth requires provider');
    }
    final provider = rawProvider.trim().toLowerCase();
    final status = ProviderAuthHealthStatus.tryParse(json['status']);
    if (status == null) {
      throw FormatException(
        'Invalid ProviderAuthHealth status: ${json['status']}',
      );
    }
    final rawLabel = json['provider_label'];
    final providerLabel = rawLabel is String && rawLabel.trim().isNotEmpty
        ? rawLabel.trim()
        : provider;
    final rawCommand = json['cli_command'];
    final cliCommand = rawCommand is String ? rawCommand.trim() : '';
    final rawCheckedAt = json['checked_at'];
    final checkedAt = switch (rawCheckedAt) {
      num seconds when seconds.isFinite && seconds > 0 =>
        DateTime.fromMillisecondsSinceEpoch(
          (seconds * 1000).round(),
          isUtc: true,
        ),
      String iso => DateTime.tryParse(iso)?.toUtc() ?? DateTime.now().toUtc(),
      _ => DateTime.now().toUtc(),
    };
    final rawReason = json['reason'];
    final reason = rawReason is String && rawReason.trim().isNotEmpty
        ? rawReason.trim()
        : null;
    final rawDetail = json['detail'];
    final detail = rawDetail is String && rawDetail.trim().isNotEmpty
        ? rawDetail.trim()
        : null;
    final rawProfile = json['profile'];
    final parsedProfile = rawProfile is String && rawProfile.trim().isNotEmpty
        ? rawProfile.trim()
        : null;
    final effectiveProfile =
        parsedProfile ??
        (fallbackProfile != null && fallbackProfile.trim().isNotEmpty
            ? fallbackProfile.trim()
            : null);

    return ProviderAuthHealth(
      provider: provider,
      providerLabel: providerLabel,
      status: status,
      cliCommand: cliCommand,
      checkedAt: checkedAt,
      reason: reason,
      detail: detail,
      profile: effectiveProfile,
    );
  }

  /// Lenient parser returning `null` for malformed payloads.
  static ProviderAuthHealth? tryFromJson(
    Object? raw, {
    String? fallbackProfile,
  }) {
    if (raw is! Map) return null;
    try {
      return ProviderAuthHealth.fromJson(
        Map<String, dynamic>.from(raw),
        fallbackProfile: fallbackProfile,
      );
    } on FormatException {
      return null;
    }
  }

  /// Decodes `provider.auth.status` (`{"providers": [...]}`).
  static List<ProviderAuthHealth> decodeStatusResult(
    Map<String, dynamic> result, {
    String? fallbackProfile,
  }) {
    final rawList = result['providers'];
    if (rawList is! List) return const [];
    final items = <ProviderAuthHealth>[];
    for (final row in rawList) {
      final parsed = tryFromJson(row, fallbackProfile: fallbackProfile);
      if (parsed != null) items.add(parsed);
    }
    return List.unmodifiable(items);
  }

  /// Decodes `provider.auth.refresh` (`{"health": {...}}`).
  static ProviderAuthHealth? decodeRefreshResult(
    Map<String, dynamic> result, {
    String? fallbackProfile,
  }) => tryFromJson(result['health'], fallbackProfile: fallbackProfile);

  Map<String, dynamic> toJson() => {
    'provider': provider,
    'provider_label': providerLabel,
    'status': status.wireValue,
    'cli_command': cliCommand,
    'checked_at': checkedAt.millisecondsSinceEpoch / 1000.0,
    if (reason != null) 'reason': reason,
    if (detail != null) 'detail': detail,
    if (profile != null) 'profile': profile,
  };

  /// Returns a copy with [profile] explicitly populated.
  ProviderAuthHealth withProfile(String profileName) => ProviderAuthHealth(
    provider: provider,
    providerLabel: providerLabel,
    status: status,
    cliCommand: cliCommand,
    checkedAt: checkedAt,
    reason: reason,
    detail: detail,
    profile: _normalizeProfileKey(profileName),
  );

  /// Matches a Wing OAuth catalog provider ID (`claude-code` <-> `anthropic`).
  bool matchesProviderId(String providerId) =>
      normalizeProviderAuthSlug(providerId) ==
      normalizeProviderAuthSlug(provider);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProviderAuthHealth &&
          provider == other.provider &&
          providerLabel == other.providerLabel &&
          status == other.status &&
          cliCommand == other.cliCommand &&
          checkedAt == other.checkedAt &&
          reason == other.reason &&
          detail == other.detail &&
          normalizedProfile == other.normalizedProfile;

  @override
  int get hashCode => Object.hash(
    provider,
    providerLabel,
    status,
    cliCommand,
    checkedAt,
    reason,
    detail,
    normalizedProfile,
  );
}

typedef ProviderAuthStatusRpc =
    Future<Map<String, dynamic>> Function({String? profile});

typedef ProviderAuthRefreshRpc =
    Future<Map<String, dynamic>> Function(String provider, {String? profile});

enum ProviderAuthRefreshOutcomeStatus {
  healthy,
  stale,
  absent,
  unsupported,
  failed,
}

@immutable
class ProviderAuthRefreshOutcome {
  const ProviderAuthRefreshOutcome({
    required this.status,
    this.health,
    this.message,
  });

  final ProviderAuthRefreshOutcomeStatus status;
  final ProviderAuthHealth? health;
  final String? message;

  bool get isHealthy => status == ProviderAuthRefreshOutcomeStatus.healthy;
  bool get isStale => status == ProviderAuthRefreshOutcomeStatus.stale;
  bool get isUnsupported =>
      status == ProviderAuthRefreshOutcomeStatus.unsupported;
  bool get isFailed => status == ProviderAuthRefreshOutcomeStatus.failed;
}

/// Profile-scoped store for live OAuth provider health (`provider.auth.changed`
/// pushes, `provider.auth.status` snapshots, and `provider.auth.refresh` calls).
class ProviderAuthHealthStore extends ChangeNotifier {
  ProviderAuthHealthStore({
    ProviderAuthStatusRpc? statusRpc,
    ProviderAuthRefreshRpc? refreshRpc,
  }) : _statusRpc = statusRpc, // ignore: prefer_initializing_formals
       _refreshRpc = refreshRpc; // ignore: prefer_initializing_formals

  final ProviderAuthStatusRpc? _statusRpc;
  final ProviderAuthRefreshRpc? _refreshRpc;
  final _entries = <(String, String), ProviderAuthHealth>{};
  final _refreshing = <(String, String)>{};
  bool _refreshUnsupported = false;
  bool _disposed = false;

  bool get supportsRefresh => _refreshRpc != null && !_refreshUnsupported;

  bool isRefreshing(String profile, String provider) => _refreshing.contains((
    _normalizeProfileKey(profile),
    normalizeProviderAuthSlug(provider),
  ));

  ProviderAuthHealth? healthFor(String profile, String provider) => _entries[(
    _normalizeProfileKey(profile),
    normalizeProviderAuthSlug(provider),
  )];

  List<ProviderAuthHealth> allForProfile(String profile) {
    final key = _normalizeProfileKey(profile);
    final items = [
      for (final entry in _entries.entries)
        if (entry.key.$1 == key) entry.value,
    ]..sort((a, b) => a.provider.compareTo(b.provider));
    return List.unmodifiable(items);
  }

  List<ProviderAuthHealth> staleForProfile(String profile) => List.unmodifiable(
    allForProfile(profile).where((item) => item.isStale),
  );

  List<ProviderAuthHealth> get staleProviders {
    final items = [
      for (final value in _entries.values)
        if (value.isStale) value,
    ]..sort((a, b) {
        final byProfile = a.normalizedProfile.compareTo(b.normalizedProfile);
        return byProfile != 0 ? byProfile : a.provider.compareTo(b.provider);
      });
    return List.unmodifiable(items);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Ingests a single live `provider.auth.changed` observation.
  /// Strictly scoped to `(profile, provider)` and ignores older out-of-order
  /// timestamps.
  void recordChanged(ProviderAuthHealth health, {String? profile}) {
    if (_disposed) return;
    final resolvedProfile = (health.profile != null &&
            health.profile!.trim().isNotEmpty)
        ? health.profile!.trim()
        : _normalizeProfileKey(profile);
    final normalized = health.withProfile(resolvedProfile);
    final key = (resolvedProfile, normalizeProviderAuthSlug(health.provider));
    final existing = _entries[key];
    if (existing != null && normalized.checkedAt.isBefore(existing.checkedAt)) {
      return;
    }
    if (existing == normalized) return;
    _entries[key] = normalized;
    _notify();
  }

  /// Parses and ingests a raw `provider.auth.changed` event payload map.
  ProviderAuthHealth? applyChangedPayload(
    Map<String, dynamic> payload, {
    String? profile,
  }) {
    final parsed = ProviderAuthHealth.tryFromJson(
      payload,
      fallbackProfile: profile,
    );
    if (parsed == null) return null;
    recordChanged(parsed, profile: profile);
    return healthFor(parsed.normalizedProfile, parsed.provider);
  }

  /// Replaces observations for [profile] with a fresh `provider.auth.status`
  /// snapshot without disturbing sibling profiles.
  void applyStatusSnapshot(
    Iterable<ProviderAuthHealth> items, {
    required String profile,
  }) {
    if (_disposed) return;
    final resolvedProfile = _normalizeProfileKey(profile);
    final incoming = <(String, String), ProviderAuthHealth>{};
    for (final item in items) {
      final itemProfile =
          (item.profile != null && item.profile!.trim().isNotEmpty)
              ? item.profile!.trim()
              : resolvedProfile;
      if (itemProfile != resolvedProfile) continue;
      final normalized = item.withProfile(resolvedProfile);
      incoming[(resolvedProfile, normalizeProviderAuthSlug(item.provider))] =
          normalized;
    }
    var changed = false;
    final existingKeys = _entries.keys
        .where((key) => key.$1 == resolvedProfile)
        .toList();
    for (final key in existingKeys) {
      if (!incoming.containsKey(key)) {
        _entries.remove(key);
        changed = true;
      }
    }
    for (final entry in incoming.entries) {
      final prior = _entries[entry.key];
      if (prior != null && entry.value.checkedAt.isBefore(prior.checkedAt)) {
        continue;
      }
      if (prior != entry.value) {
        _entries[entry.key] = entry.value;
        changed = true;
      }
    }
    if (changed) _notify();
  }

  /// Queries `provider.auth.status` for [profile] via the injected RPC.
  /// Returns `null` gracefully when unsupported by pre-v1.1.0 servers.
  Future<List<ProviderAuthHealth>?> loadStatus({
    required String profile,
  }) async {
    final rpc = _statusRpc;
    if (_disposed || rpc == null) return null;
    final resolvedProfile = _normalizeProfileKey(profile);
    try {
      final result = await rpc(profile: resolvedProfile);
      if (_disposed) return null;
      final parsed = ProviderAuthHealth.decodeStatusResult(
        result,
        fallbackProfile: resolvedProfile,
      );
      applyStatusSnapshot(parsed, profile: resolvedProfile);
      return allForProfile(resolvedProfile);
    } on Object catch (error) {
      if (_isUnsupportedAuthMethodError(error)) return null;
      rethrow;
    }
  }

  /// Invokes `provider.auth.refresh` for [provider] in [profile], updating the
  /// stored health observation and returning a typed outcome. Gracefully
  /// reports [ProviderAuthRefreshOutcomeStatus.unsupported] when the server
  /// does not implement `provider.auth.refresh`.
  Future<ProviderAuthRefreshOutcome> refreshProviderAuth(
    String provider, {
    required String profile,
  }) async {
    final resolvedProfile = _normalizeProfileKey(profile);
    final slug = normalizeProviderAuthSlug(provider);
    final rpc = _refreshRpc;
    if (rpc == null || _refreshUnsupported) {
      return const ProviderAuthRefreshOutcome(
        status: ProviderAuthRefreshOutcomeStatus.unsupported,
        message:
            'Live credential refresh is unavailable on this server. Sign in instead.',
      );
    }
    final key = (resolvedProfile, slug);
    if (_disposed || !_refreshing.add(key)) {
      return ProviderAuthRefreshOutcome(
        status: ProviderAuthRefreshOutcomeStatus.failed,
        health: _entries[key],
        message: 'A credential refresh is already in progress.',
      );
    }
    _notify();
    try {
      final result = await rpc(slug, profile: resolvedProfile);
      final parsed = ProviderAuthHealth.decodeRefreshResult(
        result,
        fallbackProfile: resolvedProfile,
      );
      if (parsed == null) {
        return const ProviderAuthRefreshOutcome(
          status: ProviderAuthRefreshOutcomeStatus.failed,
          message:
              'Hermes did not return updated credential health. Sign in instead.',
        );
      }
      final scoped = parsed.withProfile(resolvedProfile);
      if (!_disposed) {
        recordChanged(scoped, profile: resolvedProfile);
      }
      return switch (scoped.status) {
        ProviderAuthHealthStatus.healthy => ProviderAuthRefreshOutcome(
          status: ProviderAuthRefreshOutcomeStatus.healthy,
          health: scoped,
          message: 'Credentials refreshed.',
        ),
        ProviderAuthHealthStatus.stale => ProviderAuthRefreshOutcome(
          status: ProviderAuthRefreshOutcomeStatus.stale,
          health: scoped,
          message:
              scoped.detail ??
              'Credentials are still stale. Sign in again.',
        ),
        ProviderAuthHealthStatus.absent => ProviderAuthRefreshOutcome(
          status: ProviderAuthRefreshOutcomeStatus.absent,
          health: scoped,
          message: scoped.detail ?? 'No saved credentials found. Sign in.',
        ),
      };
    } on Object catch (error) {
      if (_isUnsupportedAuthMethodError(error)) {
        _refreshUnsupported = true;
        return const ProviderAuthRefreshOutcome(
          status: ProviderAuthRefreshOutcomeStatus.unsupported,
          message:
              'Live credential refresh is unavailable on this server. Sign in instead.',
        );
      }
      return ProviderAuthRefreshOutcome(
        status: ProviderAuthRefreshOutcomeStatus.failed,
        health: _entries[key],
        message: providerRecoveryError(error),
      );
    } finally {
      _refreshing.remove(key);
      _notify();
    }
  }

  void clearProfile(String profile) {
    if (_disposed) return;
    final key = _normalizeProfileKey(profile);
    final before = _entries.length;
    _entries.removeWhere((k, _) => k.$1 == key);
    if (_entries.length != before) _notify();
  }

  void clear() {
    if (_disposed) return;
    if (_entries.isEmpty) return;
    _entries.clear();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _entries.clear();
    _refreshing.clear();
    super.dispose();
  }
}

class ProviderRecovery extends ChangeNotifier {
  ProviderRecovery(
    this._profile, {
    required this.providerId,
    ProviderAuthRefreshRpc? refreshAuth,
  }) : _fileBefore = null,
       // ignore: prefer_initializing_formals
       _refreshAuth = refreshAuth {
    _profile.server.retain();
  }
  ProviderRecovery.forFileReview(this._profile, ProviderAccess before)
    : providerId = before.id,
      _refreshAuth = null,
      _access = ProviderAccess(
        _freezeProviderRow(before.row),
        now: before.checkedAt,
      ),
      _fileBefore = ProviderAccess(
        _freezeProviderRow(before.row),
        now: before.checkedAt,
      ) {
    _profile.server.retain();
  }
  final ProfileAdministration _profile;
  final String providerId;
  final ProviderAuthRefreshRpc? _refreshAuth;
  bool get supportsLiveAuthRefresh => _refreshAuth != null;
  String get scopeLabel => _profile.label;
  String get connectionLabel => _profile.server.connectionLabel;
  ProviderAccess? _access;
  final ProviderAccess? _fileBefore;
  bool _busy = false,
      _renewing = false,
      _checking = false,
      _inspectingFile = false,
      _disposed = false;
  bool _admitted = false, _released = false, _notifierDisposed = false;
  int _pending = 0, _notificationDepth = 0;
  String? _error, _message;
  String _filePath = '~/.claude/.credentials.json';
  bool _fileConfirmed = false, _deleted = false;
  ProviderCredentialFile? _file;

  ProviderRecoveryState get state => ProviderRecoveryState(
    observation: _access == null ? null : ProviderRecoveryObservation(_access!),
    busy: _busy,
    renewing: _renewing,
    checking: _checking,
    inspectingFile: _inspectingFile,
    error: _error,
    message: _message,
    filePath: _filePath,
    fileConfirmed: _fileConfirmed,
    file: _file,
    deleted: _deleted,
  );

  void _changed() {
    if (_disposed) {
      return;
    }
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      _finishDisposal();
      if (_disposed && _notificationDepth == 0 && !_notifierDisposed) {
        _notifierDisposed = true;
        super.dispose();
      }
    }
  }

  void _markDispatched() {
    if (_pending > 0) {
      _admitted = true;
    }
  }

  void _ensureAuthority() {
    if (_disposed && !_admitted) {
      throw const _RecoveryRetired();
    }
  }

  void _finishDisposal() {
    if (!_disposed) {
      return;
    }
    if (_pending == 0 && !_released) {
      _released = true;
      _profile.server.release();
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _finishDisposal();
    if (_notificationDepth == 0 && !_notifierDisposed) {
      _notifierDisposed = true;
      super.dispose();
    }
  }

  /// Dialog work and held authentication can be revoked. After actual dispatch of an exact
  /// physical mutation, its captured connection lease drains receipt + readback even if
  /// the route closes. Completion then publishes nothing to the retired route.
  Future<void> _run(
    Future<void> Function() operation, {
    bool renewing = false,
    bool checking = false,
    bool invalidateFile = false,
    bool inspectingFile = false,
  }) async {
    if (_disposed || _busy) {
      return;
    }
    _pending++;
    _busy = true;
    _renewing = renewing;
    _checking = checking;
    _inspectingFile = inspectingFile;
    _error = null;
    _message = null;
    if (invalidateFile) {
      _file = null;
    }
    _changed();
    try {
      _ensureAuthority();
      await operation();
    } on _RecoveryRetired {
      // A closed route never admits a new mutation after its dialog completes.
    } catch (failure) {
      if (!_disposed) {
        _error = checking
            ? 'Status could not be checked. ${_access == null ? 'Try again.' : 'The last observation is shown.'}'
            : providerRecoveryError(failure);
      }
    } finally {
      _admitted = false;
      _busy = false;
      _renewing = false;
      _checking = false;
      _inspectingFile = false;
      _pending--;
      _changed();
      _finishDisposal();
    }
  }

  Future<void> refresh() => _run(() async {
    final observed = await observe(providerId);
    _ensureAuthority();
    _access = observed;
  }, checking: true);

  /// Runs a one-tap live OAuth refresh (`provider.auth.refresh`) via the
  /// injected RPC callback, re-observing provider status on `healthy` and
  /// degrading gracefully when the server does not support the method.
  Future<ProviderAuthRefreshOutcome> refreshProviderAuth() async {
    final rpc = _refreshAuth;
    if (_disposed || rpc == null) {
      return const ProviderAuthRefreshOutcome(
        status: ProviderAuthRefreshOutcomeStatus.unsupported,
        message:
            'Live credential refresh is unavailable on this server. Sign in instead.',
      );
    }
    ProviderAuthRefreshOutcome outcome = const ProviderAuthRefreshOutcome(
      status: ProviderAuthRefreshOutcomeStatus.failed,
      message: 'Another operation is already in progress.',
    );
    await _run(() async {
      final slug = normalizeProviderAuthSlug(providerId);
      try {
        final result = await rpc(slug, profile: _profile.name);
        final parsed = ProviderAuthHealth.decodeRefreshResult(
          result,
          fallbackProfile: _profile.name,
        );
        if (parsed == null) {
          outcome = const ProviderAuthRefreshOutcome(
            status: ProviderAuthRefreshOutcomeStatus.failed,
            message:
                'Hermes did not return updated credential health. Sign in instead.',
          );
          _error = outcome.message;
          return;
        }
        final scoped = parsed.withProfile(_profile.name);
        if (scoped.isHealthy) {
          _profile.server.notifyProfileMutation(_profile.name, const {
            ProfileHealthMutation.providerAccess,
          });
          try {
            final observed = await observe(providerId);
            if (!_disposed) _access = observed;
          } catch (_) {
            // Live refresh already succeeded; keep its confirmation message.
          }
          outcome = ProviderAuthRefreshOutcome(
            status: ProviderAuthRefreshOutcomeStatus.healthy,
            health: scoped,
            message: 'Credentials refreshed.',
          );
          if (!_disposed) _message = outcome.message;
        } else if (scoped.isStale) {
          outcome = ProviderAuthRefreshOutcome(
            status: ProviderAuthRefreshOutcomeStatus.stale,
            health: scoped,
            message:
                scoped.detail ??
                'Credentials are still stale. Sign in again.',
          );
          if (!_disposed) _error = outcome.message;
        } else {
          outcome = ProviderAuthRefreshOutcome(
            status: ProviderAuthRefreshOutcomeStatus.absent,
            health: scoped,
            message: scoped.detail ?? 'No saved credentials found. Sign in.',
          );
          if (!_disposed) _error = outcome.message;
        }
      } on Object catch (error) {
        if (_isUnsupportedAuthMethodError(error)) {
          outcome = const ProviderAuthRefreshOutcome(
            status: ProviderAuthRefreshOutcomeStatus.unsupported,
            message:
                'Live credential refresh is unavailable on this server. Sign in instead.',
          );
          if (!_disposed) _error = outcome.message;
          return;
        }
        outcome = ProviderAuthRefreshOutcome(
          status: ProviderAuthRefreshOutcomeStatus.failed,
          message: providerRecoveryError(error),
        );
        rethrow;
      }
    }, renewing: true);
    return outcome;
  }

  Future<void> renewAccess({
    required Future<ProviderCredential?> Function(List<ProviderCredential>)
    choose,
    required Future<bool> Function(String) confirmShared,
  }) => _run(() async {
    final before = _access;
    if (before == null || ProviderRenewal.forAccess(before) == null) {
      return;
    }
    final entries = await candidates(before);
    _ensureAuthority();
    if (entries.isEmpty) {
      throw const ProviderRecoveryFailure(
        'No matching renewable credential was found for this profile. Use sign-in options instead.',
      );
    }
    _renewing = false;
    _changed();
    _ensureAuthority();
    final selected = entries.length == 1
        ? entries.single
        : await choose(List.unmodifiable(entries));
    _ensureAuthority();
    if (selected == null) {
      return;
    }
    if (!entries.any((entry) => entry.sameIdentity(selected))) {
      throw const ProviderRecoveryFailure(
        'The selected credential changed. Check status before renewing.',
      );
    }
    if (ProviderRenewal.forAccess(before)!.shared &&
        !await confirmShared(
          'This renews the Claude Code sign-in on ${_profile.server.connectionLabel}. Other profiles and Claude Code using this sign-in also receive the renewed credentials.',
        )) {
      return;
    }
    _ensureAuthority();
    _renewing = true;
    _changed();
    final after = await renew(before, selected);
    if (_disposed) {
      return;
    }
    _access = after;
    _message = after.state == ProviderAccessState.connected
        ? 'Renewal completed. Credentials are detected; model access has not been tested.'
        : 'Renewal finished, but access is not confirmed. ${after.state == ProviderAccessState.expired ? 'The token is still expired. Sign in again.' : 'Check status or use sign-in options.'}';
  }, renewing: true);

  Future<void> removeAccess({
    required Future<bool> Function(String) confirm,
  }) => _run(() async {
    final before = _access;
    if (before == null || !ProviderRecoveryObservation(before).canRemove) {
      return;
    }
    if (!await confirm(
      'Remove the Hermes-managed ${before.name} credentials from ${_profile.name} on ${_profile.server.connectionLabel}? This clears this provider’s saved sign-ins for the profile and may stop chats using them. Your provider account is not deleted.',
    )) {
      return;
    }
    _ensureAuthority();
    final after = await remove(before);
    if (_disposed) {
      return;
    }
    _access = after;
    _message = after.hasCredential
        ? 'Saved sign-in removed. Another credential source is still detected.'
        : 'Saved sign-in removed.';
  });

  ProviderRecoveryInstructions instructions({bool removal = false}) {
    final access = _access;
    if (access == null) {
      throw StateError('Provider observation is unavailable');
    }
    final claude = access.id == 'claude-code';
    final rawCommand =
        access.row[removal ? 'disconnect_command' : 'cli_command'];
    final rawHint = access.row['disconnect_hint'];
    return ProviderRecoveryInstructions(
      scope: _profile.label,
      name: access.name,
      removal: removal,
      claude: claude,
      description: removal
          ? 'These credentials are managed outside Hermes. Remove the sign-in using the provider’s tool on ${_profile.server.connectionLabel}.'
          : claude
          ? 'Open Claude Code on ${_profile.server.connectionLabel} and use /login. Then return to Wing and check status.'
          : 'Complete sign-in using the provider’s tool on ${_profile.server.connectionLabel}, then return to Wing and check status.',
      command: rawCommand is String && rawCommand.isNotEmpty
          ? rawCommand
          : null,
      hint: removal && rawHint is String ? rawHint : null,
    );
  }

  Future<void> openSignIn({
    required Future<void> Function(ProviderSignInTarget) deviceSignIn,
    required Future<void> Function(ProviderRecoveryInstructions) externalSignIn,
  }) async {
    if (_disposed || _busy || _access == null) {
      return;
    }
    final target = ProviderRecoveryObservation(_access!).signIn;
    if (target != null) {
      await deviceSignIn(target);
    } else {
      await externalSignIn(instructions());
    }
    if (!_disposed) {
      await refresh();
    }
  }

  Future<void> visit(Future<void> Function() route) async {
    if (_disposed || _busy) {
      return;
    }
    await route();
    if (!_disposed) {
      await refresh();
    }
  }

  ProviderRecovery createFileReview() {
    _ensureAuthority();
    final before = _access;
    if (before == null || !ProviderCredentialFile.supports(before)) {
      throw const ProviderRecoveryFailure(
        'The sign-in changed. Check status and review the file again.',
      );
    }
    return ProviderRecovery.forFileReview(_profile, before);
  }

  void changeFilePath(String value) {
    if (_disposed || _busy) {
      return;
    }
    _filePath = value;
    _file = null;
    _fileConfirmed = false;
    _changed();
  }

  void confirmFileLocation(bool value) {
    if (_disposed || _busy) {
      return;
    }
    _fileConfirmed = value;
    _changed();
  }

  Future<void> checkFile() {
    if (_fileBefore == null || !state.canInspectFile) {
      return Future.value();
    }
    return _run(
      () async {
        final file = await inspectFile(_filePath);
        _ensureAuthority();
        _file = file;
      },
      invalidateFile: true,
      inspectingFile: true,
    );
  }

  Future<void> deleteReviewedFile({
    required Future<bool> Function(String) confirm,
  }) {
    final before = _fileBefore, file = _file;
    if (before == null || file == null || !state.canDeleteFile) {
      return Future.value();
    }
    return _run(() async {
      if (!await confirm(
        'Delete ${file.path} on ${_profile.server.connectionLabel}? Other profiles and Claude Code using this file will lose the saved sign-in. This does not revoke the account or copies already in use.',
      )) {
        return;
      }
      _ensureAuthority();
      try {
        final after = await deleteFile(before, file);
        if (_disposed) {
          return;
        }
        _deleted = true;
        _message = after.hasCredential
            ? 'The file was deleted. Another credential source is still detected.'
            : 'The file was deleted. No Claude Code credentials are detected.';
      } catch (_) {
        if (!_disposed) {
          _file = null;
        }
        rethrow;
      }
    });
  }

  Future<ProviderAccess> observe(String id) async {
    _ensureAuthority();
    if (id != providerId) {
      throw ArgumentError('Unexpected provider identity');
    }
    final data = await _profile.read('providers/oauth');
    final rows = administrationRows(
      data['providers'],
    ).where((row) => row['id'] == id).toList();
    if (rows.length != 1) {
      throw const ProviderRecoveryFailure(
        'This provider is no longer available.',
      );
    }
    ProviderAccess.validateIdentity(rows.single);
    try {
      _profile.inventory.acceptProviders(data);
    } on FormatException {
      // Malformed sibling rows must not block inspecting the requested provider.
    }
    return ProviderAccess(_freezeProviderRow(rows.single));
  }

  Future<String> _command(String command, {bool confirm = false}) async {
    _ensureAuthority();
    await _profile.requireProfile();
    _ensureAuthority();
    final run = _profile.server.providerCommand;
    if (run == null) {
      throw const ProviderRecoveryFailure(
        'Credential renewal is unavailable on this connection.',
      );
    }
    return run(
      _profile.name,
      command,
      confirm: confirm,
      canDispatch: () => !_disposed,
      onDispatched: _markDispatched,
    );
  }

  Future<List<ProviderCredential>> candidates(ProviderAccess access) async {
    final renewal = ProviderRenewal.forAccess(access);
    if (renewal == null) {
      throw const ProviderRecoveryFailure(
        'This credential does not support renewal here. Use sign-in options.',
      );
    }
    final output = await _command('auth list ${renewal.pool}');
    final entries = ProviderCredential.parseList(renewal.pool, output);
    final candidates = entries.where(renewal.accepts).toList();
    // The CLI also accepts labels/indices: don't submit an ID that could
    // become another target if its original entry disappears between calls.
    return candidates
        .where(
          (e) =>
              !entries.any(
                (other) =>
                    other.id != e.id && other.label.toLowerCase() == e.id,
              ) &&
              !(int.tryParse(e.id) != null &&
                  int.parse(e.id) <= entries.length),
        )
        .toList();
  }

  Future<ProviderAccess> renew(
    ProviderAccess before,
    ProviderCredential selected,
  ) async {
    final latest = await observe(before.id);
    final renewal = ProviderRenewal.forAccess(latest);
    if (renewal == null || !sameSource(before, latest)) {
      throw const ProviderRecoveryFailure(
        'The credential source changed. Check status before renewing.',
      );
    }
    final entries = await candidates(latest);
    if (!entries.any((entry) => entry.sameIdentity(selected))) {
      throw const ProviderRecoveryFailure(
        'The selected credential changed. Check status before renewing.',
      );
    }
    await _command(
      'auth refresh ${renewal.pool} ${selected.id}',
      confirm: true,
    );
    _profile.server.notifyProfileMutation(_profile.name, const {
      ProfileHealthMutation.providerAccess,
    });
    try {
      return await observe(before.id);
    } catch (_) {
      throw const ProviderRecoveryFailure(
        'Hermes completed the renewal command, but status could not be checked. Check status before retrying.',
      );
    }
  }

  Future<ProviderAccess> remove(ProviderAccess before) async {
    final latest = await observe(before.id);
    if (!sameSource(before, latest) ||
        !latest.hasCredential ||
        latest.state == ProviderAccessState.unknown ||
        latest.row['disconnectable'] != true) {
      throw const ProviderRecoveryFailure(
        'The credential source changed. Check status before removing it.',
      );
    }
    _ensureAuthority();
    await _profile.requireProfile();
    _ensureAuthority();
    final result = await _profile.server.ownedMutation(
      'DELETE',
      'providers/oauth/${Uri.encodeComponent(before.id)}',
      {'profile': _profile.name},
      {'profile': _profile.name},
      () => !_disposed,
      _markDispatched,
    );
    if (result['ok'] != true) {
      throw const ProviderRecoveryFailure(
        'Credential removal was not confirmed. Check status before retrying.',
      );
    }
    _profile.server.notifyProfileMutation(_profile.name, const {
      ProfileHealthMutation.providerAccess,
    });
    try {
      return await observe(before.id);
    } catch (_) {
      throw const ProviderRecoveryFailure(
        'Saved credentials were removed, but status could not be checked.',
      );
    }
  }

  Future<ProviderCredentialFile> inspectFile(String path) async {
    _ensureAuthority();
    final directory = ProviderCredentialFile.directory(path.trim());
    try {
      final listing = await _profile.server.read('files', {'path': directory});
      return ProviderCredentialFile.fromListing(listing);
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 403) {
        throw const ProviderRecoveryFailure(
          'Hermes does not allow access to this location. Remove the credentials using Claude Code on the server.',
        );
      }
      if (error.statusCode == 404) {
        throw const ProviderRecoveryFailure(
          'The credential location was not found on the server.',
        );
      }
      rethrow;
    }
  }

  Future<ProviderAccess> deleteFile(
    ProviderAccess before,
    ProviderCredentialFile file,
  ) async {
    final latest = await observe(before.id);
    if (!ProviderCredentialFile.supports(latest) ||
        !sameSource(before, latest)) {
      throw const ProviderRecoveryFailure(
        'The sign-in changed. Check status and review the file again.',
      );
    }
    final current = await inspectFile(file.path);
    if (!file.sameFile(current)) {
      throw const ProviderRecoveryFailure(
        'The credential file changed. Review it again before deleting.',
      );
    }
    try {
      _ensureAuthority();
      final result = await _profile.server.ownedMutation(
        'DELETE',
        'files',
        const {},
        {'path': file.path, 'recursive': false},
        () => !_disposed,
        _markDispatched,
      );
      if (result['ok'] != true) {
        throw const ProviderRecoveryFailure(
          'File deletion was not confirmed. Check status before retrying.',
        );
      }
      _profile.server.notifyProfileMutation(_profile.name, const {
        ProfileHealthMutation.providerAccess,
      });
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 403) {
        throw const ProviderRecoveryFailure(
          'Hermes does not allow deletion at this location. Remove the credentials on the server.',
        );
      }
      rethrow;
    }
    try {
      return await observe(before.id);
    } catch (_) {
      throw const ProviderRecoveryFailure(
        'The credential file was deleted, but status could not be checked.',
      );
    }
  }

  static bool sameSource(ProviderAccess a, ProviderAccess b) =>
      a.id == b.id &&
      a.status['source'] == b.status['source'] &&
      a.status['source_label'] == b.status['source_label'] &&
      a.status['token_preview'] == b.status['token_preview'] &&
      a.status['expires_at'] == b.status['expires_at'];
}

String providerRecoveryError(Object error) => error is ProviderRecoveryFailure
    ? error.message
    : administrationError(error, writing: true);

class _RecoveryRetired implements Exception {
  const _RecoveryRetired();
}

Map<String, dynamic> _freezeProviderRow(Map<String, dynamic> row) {
  Object? freeze(Object? value) {
    if (value is Map) {
      return Map.unmodifiable({
        for (final e in value.entries) e.key: freeze(e.value),
      });
    }
    if (value is List) {
      return List.unmodifiable(value.map(freeze));
    }
    return value;
  }

  return Map.unmodifiable({
    for (final e in row.entries) e.key: freeze(e.value),
  });
}
