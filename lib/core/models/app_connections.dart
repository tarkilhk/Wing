import 'hosted_connector_accounts.dart';
import 'messaging_platforms.dart';
import 'profile_connectors.dart';
import 'provider_access.dart';
import 'provider_inventory.dart';

/// The backing integration type represented by a unified Connections row.
enum AppConnectionKind {
  hostedApp('App'),
  provider('Provider'),
  mcpServer('MCP'),
  messaging('Messaging');

  const AppConnectionKind(this.label);
  final String label;
}

/// Visual/semantic tone for a connection's live operational status.
enum AppConnectionStatusTone { ready, attention, error, muted }

/// Filter chips for the App-centric Connections surface.
enum AppConnectionsFilter {
  all('All'),
  needsAttention('Needs attention'),
  hostedApps('Apps'),
  providers('Providers'),
  mcpServers('MCP'),
  messaging('Messaging');

  const AppConnectionsFilter(this.label);
  final String label;
}

/// One partial-source read failure retained alongside healthy sources.
final class AppConnectionSourceError {
  const AppConnectionSourceError({
    required this.source,
    required this.message,
    required this.retryable,
  });

  final AppConnectionKind source;
  final String message;
  final bool retryable;
}

/// Formats a positive countdown duration (`14m`, `2h 15m`, `1d 3h`, `45s`).
String formatQuotaCountdownDuration(Duration remaining) {
  if (remaining <= Duration.zero) return '0s';
  if (remaining.inDays >= 1) {
    final hours = remaining.inHours % 24;
    return hours > 0
        ? '${remaining.inDays}d ${hours}h'
        : '${remaining.inDays}d';
  }
  if (remaining.inHours >= 1) {
    final minutes = remaining.inMinutes % 60;
    return minutes > 0
        ? '${remaining.inHours}h ${minutes}m'
        : '${remaining.inHours}h';
  }
  if (remaining.inMinutes >= 1) {
    return '${remaining.inMinutes}m';
  }
  final seconds = remaining.inSeconds < 1 ? 1 : remaining.inSeconds;
  return '${seconds}s';
}

/// One subscription plan quota or rate-limit reset window parsed from stock
/// `/api/model/options` (`usage.windows`, `usage.accounts`, `plan_usage`, or `limit`).
final class AppConnectionQuotaWindow {
  const AppConnectionQuotaWindow({
    required this.label,
    this.usedPercent,
    this.resetsAt,
  });

  final String label;
  final double? usedPercent;
  final DateTime? resetsAt;

  bool get isExhausted => usedPercent != null && usedPercent! >= 100.0;

  bool isActiveAt(DateTime now) => resetsAt != null && resetsAt!.isAfter(now);

  String remainingLabel(DateTime now) {
    final reset = resetsAt;
    if (reset == null) return 'Ready';
    final remaining = reset.difference(now);
    if (remaining <= Duration.zero) return 'Ready';
    return 'Resets in ${formatQuotaCountdownDuration(remaining)}';
  }

  String summaryLabel(DateTime now) {
    final trimmed = label.trim();
    final active = isActiveAt(now);
    final showPercent = usedPercent != null && (resetsAt == null || active);
    final parts = <String>[
      if (trimmed.isNotEmpty) trimmed,
      if (showPercent) '${usedPercent!.round().clamp(0, 100)}%',
      if (resetsAt != null) remainingLabel(now),
    ];
    return parts.isEmpty ? 'Ready' : parts.join(' · ');
  }

  static double? _parsePercent(Object? value) {
    if (value is num && value.isFinite && value >= 0) {
      return value.toDouble().clamp(0.0, 100.0);
    }
    return null;
  }

  static int _comparePriority(
    AppConnectionQuotaWindow a,
    AppConnectionQuotaWindow b,
  ) {
    final aExhausted = a.isExhausted ? 1 : 0;
    final bExhausted = b.isExhausted ? 1 : 0;
    if (aExhausted != bExhausted) return bExhausted.compareTo(aExhausted);
    final aPct = a.usedPercent ?? -1.0;
    final bPct = b.usedPercent ?? -1.0;
    if (aPct != bPct) return bPct.compareTo(aPct);
    final aReset = a.resetsAt;
    final bReset = b.resetsAt;
    if (aReset != null && bReset != null) return aReset.compareTo(bReset);
    if (aReset != null) return -1;
    if (bReset != null) return 1;
    return 0;
  }

  static void _collectWindows(
    Object? rawWindows,
    List<AppConnectionQuotaWindow> out,
  ) {
    if (rawWindows is! List) return;
    for (final entry in rawWindows) {
      if (entry is! Map) continue;
      final used = _parsePercent(entry['used_percent']);
      final reset = providerStatusDate(
        entry['resets_at'] ?? entry['resets_at_ms'],
      );
      if (used == null && reset == null) continue;
      final rawLabel = entry['label'];
      final label = rawLabel is String ? rawLabel.trim() : '';
      out.add(
        AppConnectionQuotaWindow(
          label: label,
          usedPercent: used,
          resetsAt: reset,
        ),
      );
    }
  }

  /// Parses subscription quota/reset windows from a stock `/api/model/options`
  /// payload, keyed by normalized lowercase provider slug.
  static Map<String, AppConnectionQuotaWindow> decodeModelOptions(
    Map<String, dynamic> response,
  ) {
    final providers = response['providers'];
    if (providers is! List) return const {};
    final result = <String, AppConnectionQuotaWindow>{};
    for (final row in providers) {
      if (row is! Map) continue;
      final rawSlug = row['slug'];
      if (rawSlug is! String || rawSlug.trim().isEmpty) continue;
      final slug = rawSlug.trim().toLowerCase();
      final candidates = <AppConnectionQuotaWindow>[];

      final usage = row['usage'];
      if (usage is Map) {
        _collectWindows(usage['windows'], candidates);
        final accounts = usage['accounts'];
        if (accounts is List) {
          for (final account in accounts) {
            if (account is! Map) continue;
            final beforeCount = candidates.length;
            _collectWindows(account['windows'], candidates);
            final accountReset = providerStatusDate(account['resets_at']);
            if (accountReset != null && candidates.length == beforeCount) {
              final rawLabel = account['label'];
              candidates.add(
                AppConnectionQuotaWindow(
                  label: rawLabel is String && rawLabel.trim().isNotEmpty
                      ? rawLabel.trim()
                      : 'Account',
                  usedPercent: account['state'] == 'limited' ? 100.0 : null,
                  resetsAt: accountReset,
                ),
              );
            }
          }
        }
      }

      final planUsage = row['plan_usage'];
      if (planUsage is Map && planUsage['gauges'] is List) {
        for (final gauge in planUsage['gauges'] as List) {
          if (gauge is! Map) continue;
          final rawFraction = gauge['used_fraction'];
          final used = rawFraction is num && rawFraction.isFinite
              ? (rawFraction.toDouble() * 100.0).clamp(0.0, 100.0)
              : null;
          final reset = providerStatusDate(
            gauge['resets_at_ms'] ?? gauge['resets_at'],
          );
          if (used == null && reset == null) continue;
          final rawTitle = gauge['title'] ?? gauge['label'];
          candidates.add(
            AppConnectionQuotaWindow(
              label: rawTitle is String ? rawTitle.trim() : '',
              usedPercent: used,
              resetsAt: reset,
            ),
          );
        }
      }

      final limit = row['limit'];
      if (limit is Map && limit['scope'] == 'account') {
        final reset = providerStatusDate(limit['resets_at']);
        if (reset != null) {
          candidates.add(
            AppConnectionQuotaWindow(
              label: 'Rate limit',
              usedPercent: 100.0,
              resetsAt: reset,
            ),
          );
        }
      }

      if (candidates.isEmpty) continue;
      candidates.sort(_comparePriority);
      result[slug] = candidates.first;
    }
    return Map.unmodifiable(result);
  }

  /// Matches an OAuth provider id (`openai-codex`, `claude-code`, `anthropic`,
  /// `nous`, etc.) to its decoded `/api/model/options` quota window.
  static AppConnectionQuotaWindow? lookupForProvider(
    Map<String, AppConnectionQuotaWindow> windows,
    String providerId,
  ) {
    final normalized = providerId.trim().toLowerCase();
    if (normalized.isEmpty || windows.isEmpty) return null;
    if (windows[normalized] case final direct?) return direct;
    final aliases = switch (normalized) {
      'claude-code' => const ['anthropic', 'claude'],
      'anthropic' => const ['claude-code', 'claude'],
      'openai-codex' => const ['codex'],
      'codex' => const ['openai-codex'],
      _ => const <String>[],
    };
    for (final alias in aliases) {
      if (windows[alias] case final matched?) return matched;
    }
    return null;
  }
}

/// One app or service connection with three strictly separate user-facing facts:
/// 1. [accountSummary] — which account or auth mechanism is configured.
/// 2. [agentAccessSummary] — whether and how the selected profile can use it.
/// 3. [statusLabel] / [statusTone] — current observed connection/readiness state.
final class AppConnectionItem {
  const AppConnectionItem({
    required this.id,
    required this.targetId,
    required this.kind,
    required this.name,
    required this.accountSummary,
    required this.agentAccessSummary,
    required this.statusLabel,
    required this.statusTone,
    required this.connected,
    required this.needsAttention,
    this.description,
    this.pluginName,
    this.quotaWindow,
  });

  final String id;
  final String targetId;
  final AppConnectionKind kind;
  final String name;
  final String accountSummary;
  final String agentAccessSummary;
  final String statusLabel;
  final AppConnectionStatusTone statusTone;
  final bool connected;
  final bool needsAttention;
  final String? description;
  final String? pluginName;
  final AppConnectionQuotaWindow? quotaWindow;

  bool get hasActiveAccount => kind == AppConnectionKind.hostedApp && connected;

  bool matches(String query, AppConnectionsFilter filter) =>
      matchesNormalized(query.trim().toLowerCase(), filter);

  bool matchesNormalized(String normalizedQuery, AppConnectionsFilter filter) {
    final filterMatch = switch (filter) {
      AppConnectionsFilter.all => true,
      AppConnectionsFilter.needsAttention => needsAttention,
      AppConnectionsFilter.hostedApps => kind == AppConnectionKind.hostedApp,
      AppConnectionsFilter.providers => kind == AppConnectionKind.provider,
      AppConnectionsFilter.mcpServers => kind == AppConnectionKind.mcpServer,
      AppConnectionsFilter.messaging => kind == AppConnectionKind.messaging,
    };
    if (!filterMatch) return false;
    if (normalizedQuery.isEmpty) return true;
    if (name.toLowerCase().contains(normalizedQuery) ||
        targetId.toLowerCase().contains(normalizedQuery) ||
        kind.label.toLowerCase().contains(normalizedQuery) ||
        accountSummary.toLowerCase().contains(normalizedQuery) ||
        agentAccessSummary.toLowerCase().contains(normalizedQuery) ||
        statusLabel.toLowerCase().contains(normalizedQuery) ||
        (description?.toLowerCase().contains(normalizedQuery) ?? false) ||
        (pluginName?.toLowerCase().contains(normalizedQuery) ?? false)) {
      return true;
    }
    if (!normalizedQuery.contains(' ')) return false;
    final haystack = [
      name,
      targetId,
      kind.label,
      accountSummary,
      agentAccessSummary,
      statusLabel,
      ?description,
      ?pluginName,
    ].join(' ').toLowerCase();
    return haystack.contains(normalizedQuery);
  }

  int get _sortPriority {
    if (needsAttention) return 1;
    return connected ? 0 : 2;
  }

  int get _kindOrder => switch (kind) {
    AppConnectionKind.hostedApp => 0,
    AppConnectionKind.provider => 1,
    AppConnectionKind.messaging => 2,
    AppConnectionKind.mcpServer => 3,
  };

  static int compare(AppConnectionItem a, AppConnectionItem b) {
    final priority = a._sortPriority.compareTo(b._sortPriority);
    if (priority != 0) return priority;
    final kindCmp = a._kindOrder.compareTo(b._kindOrder);
    if (kindCmp != 0) return kindCmp;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }

  static AppConnectionItem fromProvider(
    ProviderInventoryEntry entry, {
    required String profileName,
    AppConnectionQuotaWindow? quotaWindow,
  }) {
    final accountSummary = switch (entry.state) {
      ProviderAccessState.connected => 'Signed in · ${entry.sourceLabel}',
      ProviderAccessState.expired => 'Expired · ${entry.sourceLabel}',
      ProviderAccessState.signedOut => 'Not signed in',
      ProviderAccessState.external => 'External sign-in · ${entry.sourceLabel}',
      ProviderAccessState.unknown => 'Sign-in status unavailable',
    };
    final agentAccessSummary = switch (entry.state) {
      ProviderAccessState.connected => 'Default model & routing · $profileName',
      ProviderAccessState.expired => 'Paused until renewed for $profileName',
      ProviderAccessState.signedOut =>
        'Not enabled for $profileName until signed in',
      ProviderAccessState.external => 'Managed externally for $profileName',
      ProviderAccessState.unknown => 'Access for $profileName not confirmed',
    };
    final (statusLabel, statusTone) = switch (entry.state) {
      ProviderAccessState.connected => (
        'Connected',
        AppConnectionStatusTone.ready,
      ),
      ProviderAccessState.expired => (
        'Sign in again',
        AppConnectionStatusTone.attention,
      ),
      ProviderAccessState.signedOut => (
        'Not signed in',
        AppConnectionStatusTone.muted,
      ),
      ProviderAccessState.external => (
        'Check external sign-in',
        AppConnectionStatusTone.attention,
      ),
      ProviderAccessState.unknown => (
        'Status unavailable',
        AppConnectionStatusTone.error,
      ),
    };
    return AppConnectionItem(
      id: 'provider:${entry.id}',
      targetId: entry.id,
      kind: AppConnectionKind.provider,
      name: entry.name,
      accountSummary: accountSummary,
      agentAccessSummary: agentAccessSummary,
      statusLabel: statusLabel,
      statusTone: statusTone,
      connected: entry.state == ProviderAccessState.connected,
      needsAttention: entry.needsAttention,
      quotaWindow: quotaWindow,
    );
  }

  static List<AppConnectionItem> fromHostedApps({
    required List<HostedConnector> catalog,
    required List<HostedConnectorAccount> accounts,
    required String profileName,
  }) {
    final items = <AppConnectionItem>[];
    final seenSlugs = <String>{};

    AppConnectionItem buildItem({
      required String slug,
      required String name,
      String? description,
      required List<HostedConnectorAccount> matching,
    }) {
      final liveAccounts = matching.where((a) => !a.disabled).toList();
      final activeAccounts = liveAccounts.where((a) => a.active).toList();
      final hasPending = liveAccounts.any((a) => a.status == 'pending');
      final hasError = liveAccounts.any(
        (a) => a.status == 'failed' || a.status == 'revoked',
      );
      final hasExpired = liveAccounts.any((a) => a.status == 'expired');

      final String accountSummary;
      if (activeAccounts.length == 1) {
        final account = activeAccounts.single;
        accountSummary = account.title;
      } else if (activeAccounts.length > 1) {
        accountSummary =
            '${activeAccounts.length} accounts · ${activeAccounts.first.title}';
      } else if (liveAccounts.isNotEmpty) {
        final first = liveAccounts.first;
        accountSummary = '${first.title} · ${first.statusLabel}';
      } else {
        accountSummary = 'Not signed in';
      }

      final String agentAccessSummary;
      if (activeAccounts.isNotEmpty) {
        agentAccessSummary = 'Enabled for $profileName';
      } else if (hasPending) {
        agentAccessSummary = 'Requested by $profileName';
      } else if (liveAccounts.isNotEmpty) {
        agentAccessSummary = 'Reconnect required for $profileName';
      } else {
        agentAccessSummary = 'Not connected to $profileName';
      }

      final (String statusLabel, AppConnectionStatusTone statusTone) = () {
        if (activeAccounts.isNotEmpty) {
          if (hasError || hasExpired || hasPending) {
            return ('Connected · attention', AppConnectionStatusTone.attention);
          }
          return ('Connected', AppConnectionStatusTone.ready);
        }
        if (hasError) {
          final failing = liveAccounts.firstWhere(
            (a) => a.status == 'failed' || a.status == 'revoked',
          );
          return (failing.statusLabel, AppConnectionStatusTone.error);
        }
        if (hasExpired) {
          return ('Authorization expired', AppConnectionStatusTone.attention);
        }
        if (hasPending) {
          return ('Authorization pending', AppConnectionStatusTone.attention);
        }
        return ('Not connected', AppConnectionStatusTone.muted);
      }();

      return AppConnectionItem(
        id: 'hosted:$slug',
        targetId: slug,
        kind: AppConnectionKind.hostedApp,
        connected: activeAccounts.isNotEmpty,
        name: name,
        description: description?.isNotEmpty == true ? description : null,
        accountSummary: accountSummary,
        agentAccessSummary: agentAccessSummary,
        statusLabel: statusLabel,
        statusTone: statusTone,
        needsAttention:
            statusTone == AppConnectionStatusTone.attention ||
            statusTone == AppConnectionStatusTone.error,
      );
    }

    final bySlug = <String, List<HostedConnectorAccount>>{};
    for (final account in accounts) {
      (bySlug[account.connector] ??= []).add(account);
    }
    for (final connector in catalog) {
      seenSlugs.add(connector.slug);
      final matching =
          bySlug[connector.slug] ?? const <HostedConnectorAccount>[];
      items.add(
        buildItem(
          slug: connector.slug,
          name: connector.name,
          description: connector.description,
          matching: matching,
        ),
      );
    }

    // Preserve any active/stored accounts whose connector was omitted from catalog.
    for (final entry in bySlug.entries) {
      if (seenSlugs.contains(entry.key)) continue;
      items.add(
        buildItem(slug: entry.key, name: entry.key, matching: entry.value),
      );
    }

    return List.unmodifiable(items);
  }

  static AppConnectionItem fromMcpServer(
    ProfileConnector connector, {
    required String profileName,
    ConnectorRuntime? runtime,
    bool runtimeUnavailable = false,
  }) {
    final auth = connector.authentication?.trim();
    final String accountSummary;
    if (auth == 'oauth') {
      if (runtime?.needsAuth == true) {
        accountSummary = 'OAuth · sign-in required';
      } else if (runtime?.status == ConnectorRuntimeStatus.connected) {
        accountSummary = 'Signed in · OAuth';
      } else {
        accountSummary = 'OAuth account';
      }
    } else if (auth == 'bearer' || auth == 'header' || auth == 'token') {
      accountSummary = 'Bearer token / auth header';
    } else if (auth != null && auth.isNotEmpty) {
      accountSummary = 'Auth: $auth';
    } else if (connector.transport == 'http') {
      accountSummary = 'Server URL · no account';
    } else if (connector.transport == 'stdio') {
      accountSummary = 'Local command · no account';
    } else {
      accountSummary = 'No account configured';
    }

    final String agentAccessSummary;
    if (!connector.enabled) {
      agentAccessSummary = 'Disabled for $profileName';
    } else if (connector.plugin != null) {
      agentAccessSummary =
          'Enabled for $profileName · via ${connector.plugin} plugin';
    } else {
      agentAccessSummary = 'Enabled for $profileName';
    }

    final (String statusLabel, AppConnectionStatusTone statusTone) = () {
      if (!connector.enabled) {
        return ('Disabled', AppConnectionStatusTone.muted);
      }
      if (runtime != null) {
        if (runtime.needsAuth) {
          return ('Sign in again', AppConnectionStatusTone.attention);
        }
        return switch (runtime.status) {
          ConnectorRuntimeStatus.connected => (
            runtime.tools > 0
                ? 'Connected · ${runtime.tools} ${runtime.tools == 1 ? 'tool' : 'tools'}'
                : 'Connected',
            AppConnectionStatusTone.ready,
          ),
          ConnectorRuntimeStatus.lazy => (
            'Ready on first use',
            AppConnectionStatusTone.ready,
          ),
          ConnectorRuntimeStatus.connecting => (
            'Connecting',
            AppConnectionStatusTone.muted,
          ),
          ConnectorRuntimeStatus.failed => (
            'Connection failed',
            AppConnectionStatusTone.error,
          ),
          ConnectorRuntimeStatus.disabled => (
            'Disabled',
            AppConnectionStatusTone.muted,
          ),
          ConnectorRuntimeStatus.configured => (
            'Runtime not observed',
            AppConnectionStatusTone.muted,
          ),
        };
      }
      if (runtimeUnavailable) {
        return ('Status unavailable', AppConnectionStatusTone.muted);
      }
      return ('Configured', AppConnectionStatusTone.muted);
    }();

    final idPrefix = connector.plugin == null
        ? 'mcp:${connector.name}'
        : 'mcp:${connector.plugin}:${connector.name}';

    return AppConnectionItem(
      id: idPrefix,
      targetId: connector.name,
      kind: AppConnectionKind.mcpServer,
      name: connector.name,
      accountSummary: accountSummary,
      agentAccessSummary: agentAccessSummary,
      statusLabel: statusLabel,
      statusTone: statusTone,
      connected:
          connector.enabled &&
          runtime?.status == ConnectorRuntimeStatus.connected,
      needsAttention: connector.enabled && (runtime?.needsAttention ?? false),
      pluginName: connector.plugin,
    );
  }

  static AppConnectionItem fromMessagingPlatform(
    MessagingPlatform platform, {
    required String profileName,
  }) {
    final home = platform.homeChannel?.displayLabel;
    final setCount = platform.envVars.where((v) => v.isSet).length;
    final accountSummary = home != null && home.isNotEmpty
        ? 'Home channel · $home'
        : setCount > 0
        ? '$setCount ${setCount == 1 ? 'credential' : 'credentials'} configured'
        : 'Not configured';
    final agentAccessSummary = platform.disabledByRelay
        ? 'Managed by relay for $profileName'
        : platform.enabled
        ? 'Enabled for $profileName'
        : 'Disabled for $profileName';
    final (String statusLabel, AppConnectionStatusTone statusTone) = () {
      if (platform.isConnected) {
        return ('Connected', AppConnectionStatusTone.ready);
      }
      if (platform.hasError) {
        return (
          platform.errorMessage ?? 'Connection failed',
          AppConnectionStatusTone.error,
        );
      }
      if (platform.configured && platform.enabled && !platform.gatewayRunning) {
        return ('Gateway stopped', AppConnectionStatusTone.attention);
      }
      if (platform.configured && !platform.enabled) {
        return ('Disabled', AppConnectionStatusTone.muted);
      }
      if (platform.configured && platform.enabled) {
        return ('Connecting', AppConnectionStatusTone.muted);
      }
      return ('Not configured', AppConnectionStatusTone.muted);
    }();
    return AppConnectionItem(
      id: 'messaging:${platform.id}',
      targetId: platform.id,
      kind: AppConnectionKind.messaging,
      name: platform.name,
      accountSummary: accountSummary,
      agentAccessSummary: agentAccessSummary,
      statusLabel: statusLabel,
      statusTone: statusTone,
      connected: platform.isConnected,
      needsAttention:
          platform.hasError ||
          (platform.configured && platform.enabled && !platform.gatewayRunning),
      description: platform.description.isEmpty ? null : platform.description,
    );
  }
}

/// Immutable snapshot of all connection sources for a single profile.
final class AppConnectionsState {
  AppConnectionsState({
    required Iterable<AppConnectionItem> items,
    required Iterable<AppConnectionSourceError> sourceErrors,
    required this.loading,
    required Set<AppConnectionKind> knownSources,
    required this.filter,
    required this.query,
  }) : knownSources = Set.unmodifiable(knownSources),
       items = List.unmodifiable(items),
       sourceErrors = List.unmodifiable(sourceErrors),
       _sharedCounts = null;

  AppConnectionsState._filtered(
    AppConnectionsState source,
    this.query,
    this.filter,
  ) : items = source.items,
      sourceErrors = source.sourceErrors,
      loading = source.loading,
      knownSources = source.knownSources,
      _sharedCounts = source._counts;

  AppConnectionsState filtered(String query, AppConnectionsFilter filter) =>
      AppConnectionsState._filtered(this, query, filter);

  final List<AppConnectionItem> items;
  final List<AppConnectionSourceError> sourceErrors;
  final bool loading;
  final Set<AppConnectionKind> knownSources;
  final Map<AppConnectionsFilter, int>? _sharedCounts;

  late final Map<AppConnectionsFilter, int> _counts =
      _sharedCounts ?? _computeCounts(items);

  static Map<AppConnectionsFilter, int> _computeCounts(
    List<AppConnectionItem> items,
  ) {
    var attention = 0, hosted = 0, providers = 0, mcp = 0, messaging = 0;
    for (final item in items) {
      if (item.needsAttention) attention++;
      switch (item.kind) {
        case AppConnectionKind.hostedApp:
          hosted++;
        case AppConnectionKind.provider:
          providers++;
        case AppConnectionKind.mcpServer:
          mcp++;
        case AppConnectionKind.messaging:
          messaging++;
      }
    }
    return {
      AppConnectionsFilter.all: items.length,
      AppConnectionsFilter.needsAttention: attention,
      AppConnectionsFilter.hostedApps: hosted,
      AppConnectionsFilter.providers: providers,
      AppConnectionsFilter.mcpServers: mcp,
      AppConnectionsFilter.messaging: messaging,
    };
  }

  String countLabel(AppConnectionsFilter filter) {
    final known = switch (filter) {
      AppConnectionsFilter.providers => knownSources.contains(
        AppConnectionKind.provider,
      ),
      AppConnectionsFilter.hostedApps => knownSources.contains(
        AppConnectionKind.hostedApp,
      ),
      AppConnectionsFilter.mcpServers => knownSources.contains(
        AppConnectionKind.mcpServer,
      ),
      AppConnectionsFilter.messaging => knownSources.contains(
        AppConnectionKind.messaging,
      ),
      AppConnectionsFilter.all || AppConnectionsFilter.needsAttention =>
        knownSources.length == AppConnectionKind.values.length,
    };
    final count = countFor(filter);
    if (known) return count.toString();
    if (count > 0) return '$count+';
    return loading ? '…' : '—';
  }

  final AppConnectionsFilter filter;
  final String query;

  late final List<AppConnectionItem> visibleItems = () {
    final normalized = query.trim().toLowerCase();
    return List<AppConnectionItem>.unmodifiable(
      items.where((item) => item.matchesNormalized(normalized, filter)),
    );
  }();

  int countFor(AppConnectionsFilter candidate) => _counts[candidate] ?? 0;

  bool get hasErrors => sourceErrors.isNotEmpty;
  bool get hasRetryableError => sourceErrors.any((e) => e.retryable);
}
