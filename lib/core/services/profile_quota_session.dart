import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/subscription_quota.dart';

typedef ProfileModelOptionsRead =
    Future<Map<String, dynamic>> Function(
      String profileName, {
      required bool refresh,
    });

typedef ProfilePickerUsageRead =
    Future<Map<String, dynamic>> Function(String profileName);

typedef ProfileQuotaHistoryRead =
    Future<Map<String, dynamic>?> Function(
      String profileName, {
      required int days,
    });

/// Immutable snapshot of live subscription/credit quotas across one or more
/// captured profiles.
final class ProfileQuotaState {
  ProfileQuotaState({
    required Iterable<ProviderQuotaSnapshot> snapshots,
    required this.loading,
    required this.loadedOnce,
    Iterable<QuotaHistorySeries> historySeries = const [],
    Iterable<String> nonPostpaidProviderSlugs = const [],
    this.checkedAt,
    this.error,
    this.partialFailureCount = 0,
  }) : snapshots = List.unmodifiable(snapshots),
       historySeries = List.unmodifiable(historySeries),
       nonPostpaidProviderSlugs = Set.unmodifiable(nonPostpaidProviderSlugs);

  final List<ProviderQuotaSnapshot> snapshots;
  final List<QuotaHistorySeries> historySeries;
  final Set<String> nonPostpaidProviderSlugs;
  final bool loading;
  final bool loadedOnce;
  final DateTime? checkedAt;
  final String? error;
  final int partialFailureCount;

  ProviderQuotaSnapshot? forProvider(String providerSlug) {
    for (final snapshot in snapshots) {
      if (ProviderQuotaSnapshot.matchesProviderSlug(
        snapshot.providerSlug,
        providerSlug,
      )) {
        return snapshot;
      }
    }
    return null;
  }

  QuotaHistorySeries? historyFor(ProviderQuotaSnapshot snapshot) =>
      QuotaHistorySeries.pickPrimaryFor(historySeries, snapshot);
}

/// Independent live-quota session for one captured profile set.
///
/// Never imports workspace controllers or historical analytics sessions.
/// Coalesces in-flight reads, fences stale/disposed completions, and retains
/// prior observations when a refresh fails.
class ProfileQuotaSession extends ChangeNotifier {
  ProfileQuotaSession({
    required Iterable<String> profiles,
    required this.readModelOptions,
    this.readPickerUsage,
    this.readQuotaHistory,
    this.historyDays = 7,
    this.providerFilter,
    DateTime Function()? clock,
  }) : _profiles = List.unmodifiable(profiles),
       _clock = clock ?? DateTime.now;

  final List<String> _profiles;
  final ProfileModelOptionsRead readModelOptions;
  final ProfilePickerUsageRead? readPickerUsage;
  final ProfileQuotaHistoryRead? readQuotaHistory;
  final int historyDays;
  final String? providerFilter;
  final DateTime Function() _clock;

  List<ProviderQuotaSnapshot> _snapshots = const [];
  List<QuotaHistorySeries> _historySeries = const [];
  Set<String> _nonPostpaidProviderSlugs = const {};
  final Set<String> _historyUnsupportedProfiles = {};
  DateTime? _checkedAt;
  String? _error;
  int _partialFailureCount = 0;
  bool _loading = false;
  bool _loadedOnce = false;
  bool _disposed = false;
  int _generation = 0;
  Future<bool>? _pending;

  ProfileQuotaState get state => ProfileQuotaState(
    snapshots: _snapshots,
    historySeries: _historySeries,
    nonPostpaidProviderSlugs: _nonPostpaidProviderSlugs,
    loading: _loading,
    loadedOnce: _loadedOnce,
    checkedAt: _checkedAt,
    error: _error,
    partialFailureCount: _partialFailureCount,
  );

  /// Loads live quotas if not yet loaded, or joins an in-flight read.
  Future<bool> load() => _run(refresh: false);

  /// Forces a fresh backend telemetry read (`refresh=1`) and returns `true`
  /// when the read completes without error.
  Future<bool> refresh() => _run(refresh: true);

  Future<bool> _run({required bool refresh}) {
    if (_disposed) return Future.value(false);
    if (!refresh && _pending != null) return _pending!;
    if (refresh && _pending != null && _loading) {
      // Allow explicit refresh to supersede a non-refresh load; coalesce repeat refreshes.
      if (_refreshInFlight) return _pending!;
    }
    final generation = ++_generation;
    _refreshInFlight = refresh;
    _loading = true;
    notifyListeners();
    final completer = Completer<bool>();
    _pending = completer.future;
    unawaited(_execute(generation, refresh, completer));
    return completer.future;
  }

  bool _refreshInFlight = false;

  Future<void> _execute(
    int generation,
    bool refresh,
    Completer<bool> completer,
  ) async {
    var ok = false;
    try {
      if (_profiles.isEmpty) {
        if (_accepts(generation)) {
          _snapshots = const [];
          _checkedAt = _clock();
          _error = null;
          _partialFailureCount = 0;
          _loadedOnce = true;
          ok = true;
        }
        return;
      }

      final collected = <ProviderQuotaSnapshot>[];
      final collectedNonPostpaid = <String>{};
      final collectedHistory = <QuotaHistorySeries>[];
      var historySucceeded = false;
      var failures = 0;
      final pickerUsageReader = readPickerUsage;
      final historyReader = readQuotaHistory;

      void addOrReplaceSnapshot(ProviderQuotaSnapshot item) {
        if (providerFilter != null &&
            !ProviderQuotaSnapshot.matchesProviderSlug(
              item.providerSlug,
              providerFilter!,
            )) {
          return;
        }
        final existingIdx = collected.indexWhere(
          (other) =>
              other.profileName == item.profileName &&
              ProviderQuotaSnapshot.matchesProviderSlug(
                other.providerSlug,
                item.providerSlug,
              ),
        );
        if (existingIdx >= 0) {
          collected[existingIdx] = item;
        } else {
          collected.add(item);
        }
      }

      await Future.wait([
        for (final profile in _profiles)
          () async {
            try {
              final payload = await readModelOptions(profile, refresh: refresh);
              collectedNonPostpaid.addAll(
                ProviderQuotaSnapshot.extractNonPostpaidProviderSlugs(payload),
              );
              final labelProfile = _profiles.length > 1 ? profile : null;
              for (final item in ProviderQuotaSnapshot.decodeModelOptions(
                payload,
                profileName: labelProfile,
              )) {
                addOrReplaceSnapshot(item);
              }
              if (pickerUsageReader != null &&
                  ProviderQuotaSnapshot.hasOnDemandProviders(payload)) {
                try {
                  final onDemandPayload = await pickerUsageReader(profile);
                  collectedNonPostpaid.addAll(
                    ProviderQuotaSnapshot.extractNonPostpaidProviderSlugs(
                      onDemandPayload,
                    ),
                  );
                  for (final item in ProviderQuotaSnapshot.decodeModelOptions(
                    onDemandPayload,
                    profileName: labelProfile,
                  )) {
                    addOrReplaceSnapshot(item);
                  }
                } catch (_) {
                  // On-demand plugin usage failure never blocks other providers.
                }
              }
            } catch (_) {
              failures++;
            }
          }(),
        if (historyReader != null)
          for (final profile in _profiles)
            if (!_historyUnsupportedProfiles.contains(profile))
              historyReader(profile, days: historyDays).then((payload) {
                if (payload == null) {
                  _historyUnsupportedProfiles.add(profile);
                  return;
                }
                historySucceeded = true;
                final decoded = QuotaHistorySeries.decodePayload(
                  payload,
                  profileName: _profiles.length > 1 ? profile : null,
                );
                for (final series in decoded) {
                  if (providerFilter == null ||
                      ProviderQuotaSnapshot.matchesProviderSlug(
                        series.providerSlug,
                        providerFilter!,
                      )) {
                    collectedHistory.add(series);
                  }
                }
              }).catchError((Object _) {
                // Optional plugin read: never fail or block live provider quotas.
              }),
      ]);

      if (!_accepts(generation)) return;

      if (historySucceeded) {
        _historySeries = List.unmodifiable(collectedHistory);
      }

      if (failures == _profiles.length) {
        _error = _snapshots.isEmpty
            ? 'Provider quotas could not be loaded.'
            : 'Provider quotas could not be refreshed. Showing the last received reading.';
        _partialFailureCount = failures;
        _loadedOnce = true;
        ok = false;
      } else {
        collected.sort((a, b) {
          final pCmp = (a.profileName ?? '').compareTo(b.profileName ?? '');
          if (pCmp != 0) return pCmp;
          return a.providerName.toLowerCase().compareTo(
            b.providerName.toLowerCase(),
          );
        });
        _snapshots = List.unmodifiable(collected);
        _nonPostpaidProviderSlugs = Set.unmodifiable({
          ...collectedNonPostpaid,
          for (final item in collected) item.providerSlug.trim().toLowerCase(),
        });
        _checkedAt = _clock();
        _partialFailureCount = failures;
        _error = failures > 0
            ? 'Some profiles could not be checked ($failures failed).'
            : null;
        _loadedOnce = true;
        ok = failures == 0;
      }
    } finally {
      if (_accepts(generation)) {
        _pending = null;
        _refreshInFlight = false;
        _loading = false;
        notifyListeners();
      }
      if (!completer.isCompleted) {
        completer.complete(ok);
      }
    }
  }

  bool _accepts(int generation) => !_disposed && generation == _generation;

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _pending = null;
    super.dispose();
  }
}
