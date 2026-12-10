import 'hosted_connector_accounts.dart';
import 'profile_connectors.dart';
import 'provider_access.dart';
import 'provider_inventory.dart';

/// The backing integration type represented by a unified Connections row.
enum AppConnectionKind {
  hostedApp('App'),
  provider('Provider'),
  mcpServer('MCP');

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
  mcpServers('MCP');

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
    required this.needsAttention,
    this.description,
    this.pluginName,
  });

  final String id;
  final String targetId;
  final AppConnectionKind kind;
  final String name;
  final String accountSummary;
  final String agentAccessSummary;
  final String statusLabel;
  final AppConnectionStatusTone statusTone;
  final bool needsAttention;
  final String? description;
  final String? pluginName;

  bool matches(String query, AppConnectionsFilter filter) {
    final filterMatch = switch (filter) {
      AppConnectionsFilter.all => true,
      AppConnectionsFilter.needsAttention => needsAttention,
      AppConnectionsFilter.hostedApps => kind == AppConnectionKind.hostedApp,
      AppConnectionsFilter.providers => kind == AppConnectionKind.provider,
      AppConnectionsFilter.mcpServers => kind == AppConnectionKind.mcpServer,
    };
    if (!filterMatch) return false;
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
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
    return haystack.contains(trimmed);
  }

  int get _sortPriority => switch (statusTone) {
    AppConnectionStatusTone.error => 0,
    AppConnectionStatusTone.attention => 1,
    AppConnectionStatusTone.ready => 2,
    AppConnectionStatusTone.muted => 3,
  };

  int get _kindOrder => switch (kind) {
    AppConnectionKind.hostedApp => 0,
    AppConnectionKind.provider => 1,
    AppConnectionKind.mcpServer => 2,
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
      needsAttention: entry.needsAttention,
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

    for (final connector in catalog) {
      seenSlugs.add(connector.slug);
      final matching = accounts
          .where((row) => row.connector == connector.slug)
          .toList();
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
    final orphanSlugs = accounts
        .map((row) => row.connector)
        .where((slug) => !seenSlugs.contains(slug))
        .toSet();
    for (final slug in orphanSlugs) {
      final matching = accounts.where((row) => row.connector == slug).toList();
      items.add(buildItem(slug: slug, name: slug, matching: matching));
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
      needsAttention: connector.enabled && (runtime?.needsAttention ?? false),
      pluginName: connector.plugin,
    );
  }
}

/// Immutable snapshot of all connection sources for a single profile.
final class AppConnectionsState {
  AppConnectionsState({
    required Iterable<AppConnectionItem> items,
    required Iterable<AppConnectionSourceError> sourceErrors,
    required this.loading,
    required this.hasAnyObservation,
    required this.filter,
    required this.query,
  }) : items = List.unmodifiable(items),
       sourceErrors = List.unmodifiable(sourceErrors);

  final List<AppConnectionItem> items;
  final List<AppConnectionSourceError> sourceErrors;
  final bool loading;
  final bool hasAnyObservation;
  final AppConnectionsFilter filter;
  final String query;

  List<AppConnectionItem> get visibleItems => List.unmodifiable(
    items.where((item) => item.matches(query, filter)),
  );

  int countFor(AppConnectionsFilter candidate) =>
      items.where((item) => item.matches('', candidate)).length;

  bool get hasErrors => sourceErrors.isNotEmpty;
  bool get hasRetryableError => sourceErrors.any((e) => e.retryable);
}
