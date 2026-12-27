import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/health_alert.dart';
import 'background_monitoring_service.dart';
import 'health_alert_settings_session.dart';
import 'health_alerts_session.dart';
import 'health_alert_incident_store.dart';
import 'profile_workspace_controller.dart';
import 'profile_workspace_registry.dart';
import 'provider_recovery.dart';

/// Application lifetime and aggregate only. Connection sessions own incidents;
/// the existing monitoring service determines whether background work is alive.
class HealthAlertsCoordinator extends ChangeNotifier {
  HealthAlertsCoordinator({
    required this.registry,
    required this.settings,
    required this.monitoring,
    required this.incidents,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    registry.addListener(_reconcile);
    monitoring.addListener(_reconcile);
    settings.addListener(_reconcile);
    _reconcile();
  }
  final ProfileWorkspaceRegistry registry;
  final HealthAlertSettingsSession settings;
  final HealthAlertIncidentStore incidents;
  final ValueListenable<BackgroundMonitoringState> monitoring;
  final DateTime Function() _now;
  DateTime get now => _now();
  Timer? _reminder;
  final _sessions = <ProfileWorkspaceController, HealthAlertsSession>{};
  final _listeners = <ProfileWorkspaceController, VoidCallback>{};
  final _activeOwners = <ProfileWorkspaceController>{};
  final _liveProviderAuth =
      <(String connectionIdentity, String profile, String provider), ProviderAuthHealth>{};
  final _liveProviderAuthAlerts =
      <(String connectionIdentity, String profile, String provider), HealthAlert>{};
  int _liveProviderAuthOccurrence = 0;
  bool _foreground = true, _closed = false;
  Set<String>? _lastConfiguration;
  Iterable<ProfileWorkspaceController> get _savedOwners =>
      registry.controllers.where(
        (owner) =>
            registry.configuredIdentities?.contains(owner.connectionIdentity) ==
            true,
      );
  List<HealthAlert> get alerts {
    final result = <HealthAlert>[
      ..._sessions.values.expand((s) => s.alerts),
      if (settings.settings.profile) ..._liveProviderAuthAlerts.values,
    ];
    result.sort((a, b) {
      final severity = b.severity.index.compareTo(a.severity.index);
      return severity != 0 ? severity : a.id.compareTo(b.id);
    });
    return List.unmodifiable(result);
  }

  List<HealthAlertGroup> get groups {
    final byGroup = <String, List<HealthAlert>>{};
    for (final alert in alerts) {
      byGroup.putIfAbsent(alert.groupId ?? alert.id, () => []).add(alert);
    }
    return List.unmodifiable(
      byGroup.values.map((findings) {
        if (findings.length > 1) {
          findings.sort((a, b) {
            final severity = b.severity.index.compareTo(a.severity.index);
            if (severity != 0) return severity;
            final priority = _findingPriority(a).compareTo(_findingPriority(b));
            return priority == 0 ? a.id.compareTo(b.id) : priority;
          });
        }
        return HealthAlertGroup(findings);
      }),
    );
  }

  int _findingPriority(HealthAlert alert) =>
      alert.connectorFinding is ConnectorRuntimeFinding
      ? (alert.lastKnown ? 2 : 0)
      : 1;

  List<HealthAlertGroup> get attentionGroups {
    final time = now;
    return groups.where((group) => group.remindsAt(time)).toList()
      ..sort((a, b) {
        final severity = b
            .attentionSeverity(time)
            .index
            .compareTo(a.attentionSeverity(time).index);
        return severity == 0 ? a.id.compareTo(b.id) : severity;
      });
  }

  void setForeground(bool value) {
    if (value && !_foreground) _activeOwners.clear();
    _foreground = value;
    _reconcile();
  }

  void _reconcile() {
    if (_closed) return;
    final owners = _savedOwners.toSet();
    for (final owner in _sessions.keys.toList()) {
      if (owners.contains(owner)) continue;
      owner.removeListener(_listeners.remove(owner)!);
      final session = _sessions.remove(owner)!;
      _activeOwners.remove(owner);
      session.removeListener(_changed);
      session.dispose();
    }
    final activeIdentities = {for (final owner in owners) owner.connectionIdentity};
    _liveProviderAuth.removeWhere((key, _) => !activeIdentities.contains(key.$1));
    _liveProviderAuthAlerts.removeWhere(
      (key, _) => !activeIdentities.contains(key.$1),
    );
    final configured = registry.configuredIdentities;
    if (configured != null && !identical(configured, _lastConfiguration)) {
      _lastConfiguration = configured;
      unawaited(
        incidents.retainConnections(configured).catchError((
          Object error,
          StackTrace stack,
        ) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'Wing health alerts',
            ),
          );
        }),
      );
    }
    for (final owner in owners) {
      if (!owner.initialized && !_sessions.containsKey(owner)) continue;
      _sessionFor(owner);
      _ownerChanged(owner);
    }
    _changed();
  }

  HealthAlertsSession _sessionFor(ProfileWorkspaceController owner) =>
      _sessions.putIfAbsent(owner, () {
        final session = HealthAlertsSession(
          host: owner.hostResources(),
          connectionStatus: owner.connectionStatus,
          health: owner.healthSession().health,
          settings: settings,
          incidents: incidents,
          now: _now,
        );
        void changed() => _ownerChanged(owner);
        _listeners[owner] = changed;
        owner.addListener(changed);
        session.addListener(_changed);
        return session;
      });

  void _ownerChanged(ProfileWorkspaceController owner) {
    final background =
        monitoring.value == BackgroundMonitoringState.active ||
        monitoring.value == BackgroundMonitoringState.batteryRestricted;
    final active =
        owner.initialized &&
        (_foreground && owner.hasMountedRoutes ||
            background && owner.hasActiveChats);
    _sessions[owner]?.setActive(active);
    final profileMonitoring = active && settings.settings.profile;
    final resumed = profileMonitoring && _activeOwners.add(owner);
    if (!profileMonitoring) _activeOwners.remove(owner);
    if (resumed) {
      unawaited(
        _sessions[owner]!.refreshConnectorInventories(
          discoveredProfiles:
              owner.discovery?.profiles.map((profile) => profile.name) ??
              const [],
        ),
      );
      // Acknowledged incidents still need recovery checks. Use their captured
      // profiles, including those that are not selected in the workspace.
      final profiles = _sessions[owner]!.alerts
          .where((alert) => alert.destination == 'Scheduled tasks')
          .map((alert) => alert.profileName)
          .whereType<String>()
          .toSet();
      for (final name in profiles) {
        unawaited(owner.healthSession().refreshScheduledTasks(name));
      }
    }
    // Borrow existing profile observations. Selection may perform its existing
    // initial/expired access checks; never start server doctor/audit in a watcher.
    if (active &&
        owner.current != null &&
        settings.settings.profile &&
        owner.healthSession().health.profileName !=
            owner.current!.scope.profileName) {
      owner.healthSession().select(owner.current!.gateway);
    }
  }

  void _changed() {
    if (_closed) return;
    _reminder?.cancel();
    _reminder = null;
    if (_foreground ||
        monitoring.value == BackgroundMonitoringState.active ||
        monitoring.value == BackgroundMonitoringState.batteryRestricted) {
      final time = now;
      final deadlines =
          alerts
              .where(
                (a) =>
                    !a.acknowledged &&
                    a.snoozedUntil != null &&
                    a.snoozedUntil!.isAfter(time),
              )
              .map((a) => a.snoozedUntil!)
              .toList()
            ..sort();
      if (deadlines.isNotEmpty) {
        _reminder = Timer(deadlines.first.difference(time), _changed);
      }
    }
    notifyListeners();
  }

  ProfileWorkspaceController? ownerFor(HealthAlert alert) =>
      _sessions.keys
          .where((owner) => owner.connectionIdentity == alert.connectionIdentity)
          .firstOrNull ??
      _savedOwners
          .where((owner) => owner.connectionIdentity == alert.connectionIdentity)
          .firstOrNull;

  ProfileWorkspaceController? _savedOwnerForId(String connectionId) {
    for (final owner in _savedOwners) {
      if (owner.connection.id == connectionId ||
          owner.connectionIdentity == connectionId) {
        return owner;
      }
    }
    return null;
  }

  /// Ingests a live `provider.auth.changed` event for [connectionId].
  /// `stale` events immediately raise or update a profile-scoped OAuth alert;
  /// `healthy` or `absent` events immediately clear it without waiting for
  /// polling. Events for retired connections or older timestamps are ignored.
  void recordProviderAuthChanged(
    String connectionId,
    ProviderAuthHealth health, {
    String? profileName,
  }) {
    if (_closed) return;
    final owner = _savedOwnerForId(connectionId);
    if (owner == null) return;
    final effectiveProfile =
        (health.profile != null && health.profile!.trim().isNotEmpty)
            ? health.profile!.trim()
            : (profileName != null && profileName.trim().isNotEmpty)
            ? profileName.trim()
            : health.normalizedProfile;
    final slug = normalizeProviderAuthSlug(health.provider);
    final key = (owner.connectionIdentity, effectiveProfile, slug);
    final existing = _liveProviderAuth[key];
    if (existing != null && health.checkedAt.isBefore(existing.checkedAt)) {
      return;
    }
    final scoped = health.withProfile(effectiveProfile);
    _liveProviderAuth[key] = scoped;
    _updateLiveProviderAuthAlert(owner, effectiveProfile, slug, key, scoped);
    _changed();
  }

  void _updateLiveProviderAuthAlert(
    ProfileWorkspaceController owner,
    String effectiveProfile,
    String slug,
    (String, String, String) key,
    ProviderAuthHealth scoped,
  ) {
    if (scoped.isStale) {
      final previous = _liveProviderAuthAlerts[key];
      _liveProviderAuthAlerts[key] = HealthAlert(
        id: '${owner.connectionIdentity}:profile:$effectiveProfile:provider-auth:$slug',
        connectionIdentity: owner.connectionIdentity,
        connectionLabel: owner.connection.label,
        scope: HealthAlertScope.profile,
        profileName: effectiveProfile,
        destination: 'Access and connectors',
        title: '${scoped.providerLabel} sign-in',
        detail:
            scoped.detail ??
            'OAuth credentials are stale. Refresh or sign in again.',
        severity: HealthAlertSeverity.critical,
        observedAt: scoped.checkedAt,
        occurrence: previous?.occurrence ?? ++_liveProviderAuthOccurrence,
        acknowledged: previous?.acknowledged ?? false,
        snoozedUntil: previous?.snoozedUntil,
      );
    } else {
      _liveProviderAuthAlerts.remove(key);
    }
  }

  /// Replaces live OAuth provider health observations for one profile from a
  /// `provider.auth.status` snapshot without disturbing sibling profiles.
  void syncProviderAuthSnapshot(
    String connectionId,
    String profileName,
    Iterable<ProviderAuthHealth> items,
  ) {
    if (_closed) return;
    final owner = _savedOwnerForId(connectionId);
    if (owner == null) return;
    final effectiveProfile =
        profileName.trim().isEmpty ? 'default' : profileName.trim();
    final seen = <(String, String, String)>{};
    for (final item in items) {
      final itemProfile =
          (item.profile != null && item.profile!.trim().isNotEmpty)
              ? item.profile!.trim()
              : effectiveProfile;
      if (itemProfile != effectiveProfile) continue;
      final slug = normalizeProviderAuthSlug(item.provider);
      final key = (owner.connectionIdentity, effectiveProfile, slug);
      seen.add(key);
      final existing = _liveProviderAuth[key];
      if (existing != null && item.checkedAt.isBefore(existing.checkedAt)) {
        continue;
      }
      final scoped = item.withProfile(effectiveProfile);
      _liveProviderAuth[key] = scoped;
      _updateLiveProviderAuthAlert(owner, effectiveProfile, slug, key, scoped);
    }
    _liveProviderAuth.removeWhere(
      (key, _) =>
          key.$1 == owner.connectionIdentity &&
          key.$2 == effectiveProfile &&
          !seen.contains(key),
    );
    _liveProviderAuthAlerts.removeWhere(
      (key, _) =>
          key.$1 == owner.connectionIdentity &&
          key.$2 == effectiveProfile &&
          !seen.contains(key),
    );
    _changed();
  }

  /// Forward a completed background observation from its exact connection
  /// owner. Late completions from a retired owner are ignored.
  void observeOperationalError(
    ProfileWorkspaceController owner, {
    required String scope,
    required String title,
    required String detail,
    required bool failed,
    String? destination,
    String? profileName,
  }) {
    if (_closed || !_savedOwners.contains(owner)) return;
    final restored = !_sessions.containsKey(owner);
    // Bots and other readers can observe the saved connection before its Chats
    // workspace has initialized. They may report incidents without starting
    // the monitoring demand that is gated on workspace initialization.
    _sessionFor(owner).observeOperationalError(
      scope: scope,
      title: title,
      detail: detail,
      failed: failed,
      destination: destination,
      profileName: profileName,
    );
    if (restored) _changed();
  }

  bool get saving => _sessions.values.any((session) => session.saving);
  String? error(HealthAlert alert) => _sessions[ownerFor(alert)]?.error;

  void _applyLiveProviderAuthSilencing(
    Iterable<HealthAlert> findings,
    HealthAlertSilencing? Function(HealthAlert current) choose,
  ) {
    var updated = false;
    for (final finding in findings) {
      for (final entry in _liveProviderAuthAlerts.entries.toList()) {
        final current = entry.value;
        if (current.id == finding.id &&
            current.occurrence == finding.occurrence) {
          final next = choose(current);
          if (next != null) {
            _liveProviderAuthAlerts[entry.key] = current.copyWith(
              silencing: next,
            );
            updated = true;
          }
        }
      }
    }
    if (updated) _changed();
  }

  Future<void> _applyGroupSilencing(
    HealthAlertGroup group, {
    required HealthAlertSilencing? Function(HealthAlert current) chooseLive,
    required Future<void> Function(
      HealthAlertsSession session,
      List<HealthAlert> findings,
    )
    forwardToSession,
  }) async {
    final liveIds = {for (final a in _liveProviderAuthAlerts.values) a.id};
    final sessionFindings = group.findings
        .where((f) => !liveIds.contains(f.id))
        .toList();
    _applyLiveProviderAuthSilencing(group.findings, chooseLive);
    if (sessionFindings.isNotEmpty) {
      final session = _sessions[ownerFor(group.lead)];
      if (session != null) {
        await forwardToSession(session, sessionFindings);
      }
    }
  }

  Future<void> acknowledge(HealthAlertGroup group) => _applyGroupSilencing(
    group,
    chooseLive: (current) => current.acknowledged
        ? null
        : (acknowledged: true, snoozedUntil: null),
    forwardToSession: (session, findings) => session.acknowledge(findings),
  );

  Future<void> snooze(HealthAlertGroup group) {
    final time = now;
    return _applyGroupSilencing(
      group,
      chooseLive: (current) => current.remindsAt(time)
          ? (
              acknowledged: false,
              snoozedUntil: time.add(const Duration(minutes: 30)),
            )
          : null,
      forwardToSession: (session, findings) => session.snooze(findings),
    );
  }

  Future<void> unacknowledge(HealthAlertGroup group) => _applyGroupSilencing(
    group,
    chooseLive: (current) => current.acknowledged
        ? (acknowledged: false, snoozedUntil: null)
        : null,
    forwardToSession: (session, findings) => session.unacknowledge(findings),
  );

  Future<void> unsnooze(HealthAlertGroup group) {
    final time = now;
    return _applyGroupSilencing(
      group,
      chooseLive: (current) => !current.acknowledged && !current.remindsAt(time)
          ? (acknowledged: false, snoozedUntil: null)
          : null,
      forwardToSession: (session, findings) => session.unsnooze(findings),
    );
  }

  @override
  void dispose() {
    _closed = true;
    _reminder?.cancel();
    registry.removeListener(_reconcile);
    monitoring.removeListener(_reconcile);
    settings.removeListener(_reconcile);
    for (final e in _sessions.entries) {
      e.key.removeListener(_listeners[e.key]!);
      e.value.removeListener(_changed);
      e.value.dispose();
    }
    _sessions.clear();
    _activeOwners.clear();
    _liveProviderAuth.clear();
    _liveProviderAuthAlerts.clear();
    super.dispose();
  }
}
