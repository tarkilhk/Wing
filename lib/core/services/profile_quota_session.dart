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
    this.historyAvailable = false,
    Iterable<String> nonPostpaidProviderSlugs = const [],
    this.checkedAt,
    this.error,
    this.partialFailureCount = 0,
  }) : snapshots = List.unmodifiable(snapshots),
       historySeries = List.unmodifiable(historySeries),
       nonPostpaidProviderSlugs = Set.unmodifiable(nonPostpaidProviderSlugs);

  final List<ProviderQuotaSnapshot> snapshots;
  final List<QuotaHistorySeries> historySeries;

  /// True when Hermes served the optional Wing Companion `/quota-history/v1`
  /// endpoint for at least one profile in this scope (stays false on vanilla
  /// Hermes where the route returns 404/405).
  final bool historyAvailable;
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

final class _WarmQuotaEntry {
  const _WarmQuotaEntry({
    required this.snapshots,
    required this.historySeries,
    required this.historyAvailable,
    required this.nonPostpaidProviderSlugs,
    required this.checkedAt,
  });

  final List<ProviderQuotaSnapshot> snapshots;
  final List<QuotaHistorySeries> historySeries;
  final bool historyAvailable;
  final Set<String> nonPostpaidProviderSlugs;
  final DateTime checkedAt;
}

/// Independent live-quota session for one captured profile set.
///
/// Never imports workspace controllers or historical analytics sessions.
/// Coalesces in-flight reads, streams results progressively as each endpoint
/// lands (so fast cached `model/options` renders immediately without blocking
/// on slow on-demand provider probes or optional history), reuses a bounded
/// warm cache for instant reopen, fences stale/disposed completions, and retains
/// prior observations when a refresh fails.
class ProfileQuotaSession extends ChangeNotifier {
  static const Duration _warmCacheTtl = Duration(minutes: 10);
  static const int _maxWarmEntries = 16;
  static const Duration _pickerUsageTimeout = Duration(seconds: 12);
  static const Duration _historyTimeout = Duration(seconds: 8);
  static const List<Duration> _defaultColdCacheRetryDelays = [
    Duration(milliseconds: 1200),
    Duration(milliseconds: 2200),
  ];
  static final Map<String, _WarmQuotaEntry> _warmCache = {};

  @visibleForTesting
  static void clearWarmCache() => _warmCache.clear();

  ProfileQuotaSession({
    required Iterable<String> profiles,
    required this.readModelOptions,
    this.readPickerUsage,
    this.readQuotaHistory,
    this.historyDays = 7,
    this.providerFilter,
    this.cacheKey,
    List<Duration>? coldCacheRetryDelays,
    DateTime Function()? clock,
  }) : _profiles = List.unmodifiable(profiles),
       _coldCacheRetryDelays = List.unmodifiable(
         coldCacheRetryDelays ?? _defaultColdCacheRetryDelays,
       ),
       _clock = clock ?? DateTime.now {
    final key = cacheKey;
    if (key != null && key.isNotEmpty) {
      final cached = _warmCache[key];
      if (cached != null &&
          _clock().difference(cached.checkedAt) <= _warmCacheTtl) {
        _snapshots = cached.snapshots;
        _historySeries = cached.historySeries;
        _historyAvailable = cached.historyAvailable;
        _nonPostpaidProviderSlugs = cached.nonPostpaidProviderSlugs;
        _checkedAt = cached.checkedAt;
        _loadedOnce = true;
      }
    }
  }

  final List<String> _profiles;
  final ProfileModelOptionsRead readModelOptions;
  final ProfilePickerUsageRead? readPickerUsage;
  final ProfileQuotaHistoryRead? readQuotaHistory;
  final int historyDays;
  final String? providerFilter;
  final String? cacheKey;
  final List<Duration> _coldCacheRetryDelays;
  final DateTime Function() _clock;

  List<ProviderQuotaSnapshot> _snapshots = const [];
  List<QuotaHistorySeries> _historySeries = const [];
  bool _historyAvailable = false;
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
    historyAvailable: _historyAvailable,
    nonPostpaidProviderSlugs: _nonPostpaidProviderSlugs,
    loading: _loading,
    loadedOnce: _loadedOnce,
    checkedAt: _checkedAt,
    error: _error,
    partialFailureCount: _partialFailureCount,
  );

  /// Loads live quotas if not yet loaded, or joins an in-flight read.
  Future<bool> load() => _run(refresh: false);

  /// Forces a fresh backend telemetry read and returns `true`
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

  void _saveWarmCache() {
    final key = cacheKey;
    final checkedAt = _checkedAt;
    // Never poison the warm cache with an empty observation (e.g., when Hermes
    // had a cold background account_usage_cache on initial open).
    if (key == null ||
        key.isEmpty ||
        checkedAt == null ||
        _snapshots.isEmpty) {
      return;
    }
    _warmCache.remove(key);
    _warmCache[key] = _WarmQuotaEntry(
      snapshots: _snapshots,
      historySeries: _historySeries,
      historyAvailable: _historyAvailable,
      nonPostpaidProviderSlugs: _nonPostpaidProviderSlugs,
      checkedAt: checkedAt,
    );
    while (_warmCache.length > _maxWarmEntries) {
      _warmCache.remove(_warmCache.keys.first);
    }
  }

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
          _saveWarmCache();
          ok = true;
        }
        return;
      }

      final collected = <ProviderQuotaSnapshot>[];
      final collectedNonPostpaid = <String>{};
      final collectedHistoryByProfile = <String, List<QuotaHistorySeries>>{};
      final onDemandSnapshotsByProfile = <String, List<ProviderQuotaSnapshot>>{};
      var historySucceeded = false;
      var failures = 0;
      final pickerUsageReader = readPickerUsage;
      final historyReader = readQuotaHistory;

      List<QuotaHistorySeries> flattenedHistory() => [
        for (final profile in _profiles)
          ...?collectedHistoryByProfile[profile],
      ];

      Future<bool> loadHistoryForProfile(String profile) async {
        if (historyReader == null ||
            _historyUnsupportedProfiles.contains(profile)) {
          return false;
        }
        try {
          final payload = await historyReader(
            profile,
            days: historyDays,
          ).timeout(_historyTimeout);
          if (!_accepts(generation)) return false;
          if (payload == null) {
            _historyUnsupportedProfiles.add(profile);
            return false;
          }
          historySucceeded = true;
          _historyAvailable = true;
          final decoded = QuotaHistorySeries.decodePayload(
            payload,
            profileName: _profiles.length > 1 ? profile : null,
          );
          final filtered = [
            for (final series in decoded)
              if (providerFilter == null ||
                  ProviderQuotaSnapshot.matchesProviderSlug(
                    series.providerSlug,
                    providerFilter!,
                  ))
                series,
          ];
          collectedHistoryByProfile[profile] = filtered;
          _historySeries = List.unmodifiable(flattenedHistory());
          _saveWarmCache();
          notifyListeners();
          return true;
        } catch (_) {
          // Optional plugin read: never fail or block live provider quotas.
          return false;
        }
      }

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

      void publishIntermediateSnapshots() {
        if (!_accepts(generation) || collected.isEmpty) return;
        final sorted = [...collected]
          ..sort((a, b) {
            final pCmp = (a.profileName ?? '').compareTo(b.profileName ?? '');
            if (pCmp != 0) return pCmp;
            return a.providerName.toLowerCase().compareTo(
              b.providerName.toLowerCase(),
            );
          });
        _snapshots = List.unmodifiable(sorted);
        _nonPostpaidProviderSlugs = Set.unmodifiable({
          ...collectedNonPostpaid,
          for (final item in sorted) item.providerSlug.trim().toLowerCase(),
        });
        _checkedAt = _clock();
        _error = null;
        _loadedOnce = true;
        _saveWarmCache();
        notifyListeners();
      }

      await Future.wait([
        for (final profile in _profiles)
          () async {
            try {
              final payload = await readModelOptions(profile, refresh: refresh);
              if (!_accepts(generation)) return;
              collectedNonPostpaid.addAll(
                ProviderQuotaSnapshot.extractNonPostpaidProviderSlugs(payload),
              );
              final labelProfile = _profiles.length > 1 ? profile : null;
              final initialDecoded = ProviderQuotaSnapshot.decodeModelOptions(
                payload,
                profileName: labelProfile,
              );
              for (final item in initialDecoded) {
                addOrReplaceSnapshot(item);
              }
              // Paint fast cached model/options providers immediately before
              // awaiting any cold-cache warm-up or slow on-demand probes.
              publishIntermediateSnapshots();

              final needsColdWarmup =
                  _coldCacheRetryDelays.isNotEmpty &&
                  ((initialDecoded.isEmpty &&
                          ProviderQuotaSnapshot
                              .hasColdBackgroundQuotaCandidates(payload)) ||
                      ProviderQuotaSnapshot.hasColdKnownSubscriptionProvider(
                        payload,
                      ));
              final hasOnDemand =
                  pickerUsageReader != null &&
                  ProviderQuotaSnapshot.hasOnDemandProviders(payload);

              // Run cold-cache follow-up and on-demand picker_usage concurrently
              // so neither blocks the other.
              await Future.wait([
                if (needsColdWarmup)
                  () async {
                    final delays = initialDecoded.isEmpty
                        ? _coldCacheRetryDelays
                        : _coldCacheRetryDelays.take(1);
                    for (final delay in delays) {
                      await Future<void>.delayed(delay);
                      if (!_accepts(generation)) return;
                      try {
                        final warmed = await readModelOptions(
                          profile,
                          refresh: false,
                        );
                        if (!_accepts(generation)) return;
                        collectedNonPostpaid.addAll(
                          ProviderQuotaSnapshot.extractNonPostpaidProviderSlugs(
                            warmed,
                          ),
                        );
                        final warmedDecoded =
                            ProviderQuotaSnapshot.decodeModelOptions(
                              warmed,
                              profileName: labelProfile,
                            );
                        for (final item in warmedDecoded) {
                          addOrReplaceSnapshot(item);
                        }
                        publishIntermediateSnapshots();
                        final stillColdKnown =
                            ProviderQuotaSnapshot
                                .hasColdKnownSubscriptionProvider(warmed);
                        if (!stillColdKnown &&
                            (warmedDecoded.isNotEmpty ||
                                !ProviderQuotaSnapshot
                                    .hasColdBackgroundQuotaCandidates(
                                      warmed,
                                    ))) {
                          break;
                        }
                      } catch (_) {
                        break;
                      }
                    }
                  }(),
                if (hasOnDemand)
                  () async {
                    try {
                      final onDemandPayload = await pickerUsageReader(
                        profile,
                      ).timeout(_pickerUsageTimeout);
                      if (!_accepts(generation)) return;
                      collectedNonPostpaid.addAll(
                        ProviderQuotaSnapshot.extractNonPostpaidProviderSlugs(
                          onDemandPayload,
                        ),
                      );
                      final onDemandDecoded =
                          ProviderQuotaSnapshot.decodeModelOptions(
                            onDemandPayload,
                            profileName: labelProfile,
                          );
                      for (final item in onDemandDecoded) {
                        addOrReplaceSnapshot(item);
                      }
                      if (onDemandDecoded.isNotEmpty) {
                        onDemandSnapshotsByProfile[profile] = onDemandDecoded;
                      }
                      publishIntermediateSnapshots();
                    } catch (_) {
                      // On-demand plugin usage failure/timeout never blocks other providers.
                    }
                  }(),
              ]);
            } catch (_) {
              failures++;
            }
          }(),
        if (historyReader != null)
          for (final profile in _profiles)
            if (!_historyUnsupportedProfiles.contains(profile))
              loadHistoryForProfile(profile),
      ]);

      if (!_accepts(generation)) return;

      // On-demand providers (such as google-ai-ultra) populate Hermes's
      // account_usage_cache only after picker_usage=1 finishes, which races
      // with the parallel quota-history/v1 read above. When history is active
      // and an on-demand provider lacks a 2+ sample curve yet, re-read history
      // once so the freshly cached snapshot is recorded and returned now.
      if (historySucceeded && onDemandSnapshotsByProfile.isNotEmpty) {
        final profilesNeedingFollowUp = <String>[];
        for (final entry in onDemandSnapshotsByProfile.entries) {
          final existing = collectedHistoryByProfile[entry.key] ?? const [];
          final needsFollowUp = entry.value.any((snap) {
            final primary = QuotaHistorySeries.pickPrimaryFor(existing, snap);
            return primary == null || primary.points.length < 2;
          });
          if (needsFollowUp) {
            profilesNeedingFollowUp.add(entry.key);
          }
        }
        if (profilesNeedingFollowUp.isNotEmpty) {
          await Future.wait([
            for (final profile in profilesNeedingFollowUp)
              loadHistoryForProfile(profile),
          ]);
          if (!_accepts(generation)) return;
        }
      }

      if (historySucceeded) {
        _historyAvailable = true;
        _historySeries = List.unmodifiable(flattenedHistory());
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
        _saveWarmCache();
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
