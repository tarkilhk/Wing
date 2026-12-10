import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/hermes_profile.dart';
import '../models/scheduled_task.dart';
import 'administration_repository.dart';
import 'scheduled_tasks_controller.dart';

/// Ordered display groups for connection-wide routines.
enum ConnectionScheduledTaskGroupKind {
  needsAttention('Needs attention'),
  running('Running'),
  scheduled('Scheduled'),
  paused('Paused'),
  finished('Finished');

  const ConnectionScheduledTaskGroupKind(this.label);
  final String label;
}

/// One routine observation captured with its exact owning profile and controller.
@immutable
class ConnectionScheduledTaskEntry {
  const ConnectionScheduledTaskEntry({
    required this.profile,
    required this.controller,
    required this.task,
    required this.profileName,
    required this.isDefaultProfile,
    String? profileLabel,
  }) : profileLabel = profileLabel ?? profileName;

  final ProfileAdministration profile;
  final ScheduledTasksController controller;
  final ScheduledTask task;
  final String profileName;
  final bool isDefaultProfile;
  final String profileLabel;
}

/// One non-empty ordered group of routines.
@immutable
class ConnectionScheduledTaskGroup {
  const ConnectionScheduledTaskGroup({
    required this.kind,
    required this.entries,
  });

  final ConnectionScheduledTaskGroupKind kind;
  final List<ConnectionScheduledTaskEntry> entries;

  String get label => kind.label;
}

/// Discovers profiles on one Hermes connection and aggregates their leased
/// [ScheduledTasksController] instances without creating duplicate controllers.
class ConnectionScheduledTasksSession extends ChangeNotifier {
  ConnectionScheduledTasksSession({
    required this.server,
    required this._preferences,
    String? initialProfile,
    this._discoverProfiles,
    this._acquireController,
  }) : _selectedProfile = initialProfile {
    server.retain();
  }

  final AdministrationRepository server;
  final SharedPreferences _preferences;
  final Future<List<HermesProfile>> Function()? _discoverProfiles;
  final ScheduledTasksController Function(ProfileAdministration)?
  _acquireController;

  final _profileAdmins = <String, ProfileAdministration>{};
  final _controllers = <String, ScheduledTasksController>{};
  final _profileErrors = <String, String>{};

  List<HermesProfile> _profiles = const [];
  List<ConnectionScheduledTaskEntry> _entries = const [];
  String? _selectedProfile;
  String _searchQuery = '';
  bool _initialized = false;
  bool _loading = false;
  bool _refreshing = false;
  bool _disposed = false;
  String? _error;
  Future<void>? _activeRefresh;

  /// Immutable snapshot of all loaded routines across leased profiles.
  List<ConnectionScheduledTaskEntry> get entries => _entries;

  /// Immutable snapshot of discovered profiles ordered for display.
  List<HermesProfile> get profiles => _profiles;

  /// Selected canonical profile filter, or `null` for All agents.
  String? get selectedProfile => _selectedProfile;

  /// Current search query applied by [groupedEntries].
  String get searchQuery => _searchQuery;

  /// True during the initial load before the first refresh settles.
  bool get loading => _loading;

  /// True whenever a connection-wide refresh is in flight.
  bool get refreshing => _refreshing;

  /// True once at least one refresh cycle has completed.
  bool get initialized => _initialized;

  /// Per-profile refresh errors keyed by canonical profile name.
  Map<String, String> get profileErrors => Map.unmodifiable(_profileErrors);

  /// Profile-discovery failure; null when discovery succeeded.
  String? get error => _error;

  /// Total routines across loaded profiles that need attention.
  int get needsAttentionCount =>
      _entries.where((entry) => entry.task.needsAttention).length;

  /// Leased profile administration handle for [profileName], if discovered.
  ProfileAdministration? profileAdmin(String profileName) =>
      _profileAdmins[profileName];

  /// Leased controller for [profileName], if discovered.
  ScheduledTasksController? controllerFor(String profileName) =>
      _controllers[profileName];

  /// All currently leased controllers (immutable snapshot).
  List<ScheduledTasksController> get controllers =>
      List.unmodifiable(_controllers.values);

  /// Discovered profile metadata for [profileName], if present.
  HermesProfile? profileByName(String profileName) {
    for (final profile in _profiles) {
      if (profile.name == profileName) return profile;
    }
    return null;
  }

  /// Selects a single canonical profile filter, or `null` for All agents.
  void selectProfile(String? profileName) {
    if (_disposed || _selectedProfile == profileName) return;
    _selectedProfile = profileName;
    _emit();
  }

  /// Updates the search query used by [groupedEntries].
  void setSearchQuery(String query) {
    if (_disposed || _searchQuery == query) return;
    _searchQuery = query;
    _emit();
  }

  /// Resets both profile selection and search query.
  void clearFilters() {
    if (_disposed || (_selectedProfile == null && _searchQuery.isEmpty)) return;
    _selectedProfile = null;
    _searchQuery = '';
    _emit();
  }

  /// Refreshes profile discovery and all profile controllers in parallel.
  /// Healthy profiles keep their tasks even if another profile fails.
  Future<void> refresh() {
    if (_disposed) return Future<void>.value();
    final existing = _activeRefresh;
    if (existing != null) return existing;
    final run = _runRefresh();
    _activeRefresh = run;
    return run.whenComplete(() {
      if (identical(_activeRefresh, run)) _activeRefresh = null;
    });
  }

  Future<void> _runRefresh() async {
    _refreshing = true;
    if (!_initialized) _loading = true;
    _error = null;
    _emit();

    try {
      final discovered = await (_discoverProfiles != null
          ? _discoverProfiles()
          : server.discover().then((result) => result.profiles));
      if (_disposed) return;

      final ordered = [...discovered]..sort(HermesProfile.compareForDisplay);
      _profiles = List.unmodifiable(ordered);
      _reconcileLeases(ordered);

      if (_selectedProfile != null &&
          !_profiles.any((profile) => profile.name == _selectedProfile)) {
        _selectedProfile = null;
      }

      await Future.wait([
        for (final profile in _profiles) _refreshProfile(profile.name),
      ]);
      if (_disposed) return;

      _initialized = true;
      _syncFromControllers();
    } catch (failure) {
      if (_disposed) return;
      _error = taskFailure(failure);
      _initialized = true;
    } finally {
      if (!_disposed) {
        _loading = false;
        _refreshing = false;
        _emit();
      }
    }
  }

  void _reconcileLeases(List<HermesProfile> discovered) {
    final activeNames = discovered.map((profile) => profile.name).toSet();

    // Release controllers for profiles that disappeared from the server.
    final removed = _controllers.keys
        .where((name) => !activeNames.contains(name))
        .toList();
    for (final name in removed) {
      final controller = _controllers.remove(name);
      controller?.removeListener(_onControllerChanged);
      controller?.release();
      _profileAdmins.remove(name);
      _profileErrors.remove(name);
    }

    // Acquire leases only for newly discovered profiles.
    for (final profile in discovered) {
      if (_controllers.containsKey(profile.name)) continue;
      final admin = server.profile(profile.name);
      final controller = _acquireController != null
          ? _acquireController(admin)
          : ScheduledTasksController.acquire(admin, _preferences);
      controller.addListener(_onControllerChanged);
      _profileAdmins[profile.name] = admin;
      _controllers[profile.name] = controller;
    }
  }

  Future<void> _refreshProfile(String profileName) async {
    final controller = _controllers[profileName];
    if (controller == null || _disposed) return;
    await controller.refresh();
    if (_disposed) return;
    final failure = controller.error;
    if (failure != null) {
      _profileErrors[profileName] = failure;
    } else {
      _profileErrors.remove(profileName);
    }
  }

  void _onControllerChanged() {
    if (_disposed) return;
    _syncFromControllers();
    _emit();
  }

  void _syncFromControllers() {
    final collected = <ConnectionScheduledTaskEntry>[];
    for (final profile in _profiles) {
      final admin = _profileAdmins[profile.name];
      final controller = _controllers[profile.name];
      if (admin == null || controller == null) continue;

      final failure = controller.error;
      if (failure != null) {
        _profileErrors[profile.name] = failure;
      } else {
        _profileErrors.remove(profile.name);
      }

      final tasks = controller.tasks;
      if (tasks == null) continue;
      for (final task in tasks) {
        collected.add(
          ConnectionScheduledTaskEntry(
            profile: admin,
            controller: controller,
            task: task,
            profileName: profile.name,
            isDefaultProfile: profile.isDefault,
            profileLabel: profile.label,
          ),
        );
      }
    }
    _entries = List.unmodifiable(collected);
  }

  /// Groups routines in canonical priority order:
  /// `Needs attention`, `Running`, `Scheduled`, `Paused`, `Finished`,
  /// respecting [selectedProfile] and [searchQuery].
  List<ConnectionScheduledTaskGroup> groupedEntries() {
    final normalized = _searchQuery.toLowerCase().trim();
    final buckets =
        <ConnectionScheduledTaskGroupKind, List<ConnectionScheduledTaskEntry>>{
          for (final kind in ConnectionScheduledTaskGroupKind.values) kind: [],
        };

    for (final entry in _entries) {
      if (_selectedProfile != null && entry.profileName != _selectedProfile) {
        continue;
      }
      if (normalized.isNotEmpty) {
        final haystack =
            '${entry.task.title} ${entry.task.prompt} ${entry.task.scheduleLabel} ${entry.profileName} ${entry.profileLabel}'
                .toLowerCase();
        if (!haystack.contains(normalized)) continue;
      }
      buckets[_groupFor(entry.task)]!.add(entry);
    }

    final result = <ConnectionScheduledTaskGroup>[];
    for (final kind in ConnectionScheduledTaskGroupKind.values) {
      final list = buckets[kind]!;
      if (list.isEmpty) continue;
      list.sort((a, b) {
        if (kind == ConnectionScheduledTaskGroupKind.scheduled) {
          final aNext = a.task.nextRun?.millisecondsSinceEpoch ??
              8640000000000000;
          final bNext = b.task.nextRun?.millisecondsSinceEpoch ??
              8640000000000000;
          final byTime = aNext.compareTo(bNext);
          if (byTime != 0) return byTime;
        }
        final byTitle = a.task.title.toLowerCase().compareTo(
          b.task.title.toLowerCase(),
        );
        if (byTitle != 0) return byTitle;
        return a.profileName.compareTo(b.profileName);
      });
      result.add(
        ConnectionScheduledTaskGroup(kind: kind, entries: List.unmodifiable(list)),
      );
    }
    return List.unmodifiable(result);
  }

  static ConnectionScheduledTaskGroupKind _groupFor(ScheduledTask task) {
    if (task.needsAttention) {
      return ConnectionScheduledTaskGroupKind.needsAttention;
    }
    if (task.running) {
      return ConnectionScheduledTaskGroupKind.running;
    }
    if (task.state == 'completed') {
      return ConnectionScheduledTaskGroupKind.finished;
    }
    if (task.paused || task.state == 'disabled' || !task.enabled) {
      return ConnectionScheduledTaskGroupKind.paused;
    }
    return ConnectionScheduledTaskGroupKind.scheduled;
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final controller in _controllers.values) {
      controller.removeListener(_onControllerChanged);
      controller.release();
    }
    _controllers.clear();
    _profileAdmins.clear();
    _profileErrors.clear();
    server.release();
    super.dispose();
  }
}
