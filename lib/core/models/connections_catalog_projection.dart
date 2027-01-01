import 'app_connections.dart';
import 'messaging_platforms.dart';
import 'operator_tools.dart';
import 'provider_inventory.dart';

/// A canonical API-key model provider paired with all alias env-var fields
/// mapped to the same provider slug so search retains every alias while UI
/// sections render one canonical row.
final class CanonicalModelProvider {
  const CanonicalModelProvider({required this.field, required this.aliases});

  final ProviderEnvironmentField field;
  final List<ProviderEnvironmentField> aliases;

  bool matches(String query) =>
      field.matches(query, catalog: true) ||
      aliases.any((alias) => alias.matches(query, catalog: true));
}

/// An incomplete API-key provider surfaced under Needs attention, carrying its
/// pool candidates and ownership classification from [CredentialPoolObservation].
final class IncompleteApiProvider {
  const IncompleteApiProvider({
    required this.field,
    required this.providerSlug,
    required this.entries,
    required this.ownership,
    required this.ownerProfile,
  });

  final ProviderEnvironmentField field;
  final String providerSlug;
  final List<CredentialPoolEntry> entries;
  final CredentialPoolOwnership ownership;
  final String ownerProfile;

  bool get canRemove =>
      ownership == CredentialPoolOwnership.selfOwned ||
      ownership == CredentialPoolOwnership.sharedWithDefault;

  bool get isSharedWithDefault =>
      ownership == CredentialPoolOwnership.sharedWithDefault;
}

/// Summary of the non-OAuth credential pool entries backing one API-key card.
final class ApiKeyPoolSummary {
  const ApiKeyPoolSummary({this.primaryPreview, this.extraBackups = 0});

  final String? primaryPreview;
  final int extraBackups;
}

/// Pure catalog projection over environment keys and credential pool
/// observations for the unified Connections surface.
///
/// Ownership and inherited-key classification stay in [CredentialPoolObservation]
/// (published by `CredentialPoolSession`); UI rendering, dialogs, and mutations
/// stay in `AdminAppConnectionsPage`.
final class ConnectionsCatalogView {
  const ConnectionsCatalogView({
    required this.poolByProvider,
    required this.setModelProviders,
    required this.unsetModelProviders,
    required this.incompleteApiProviders,
    required this.setToolKeys,
    required this.unsetToolKeys,
    required this.canonicalModelProviders,
    required this.allToolKeys,
  });

  final Map<String, List<CredentialPoolEntry>> poolByProvider;
  final List<ProviderEnvironmentField> setModelProviders;
  final List<ProviderEnvironmentField> unsetModelProviders;
  final List<IncompleteApiProvider> incompleteApiProviders;
  final List<ProviderEnvironmentField> setToolKeys;
  final List<ProviderEnvironmentField> unsetToolKeys;
  final List<CanonicalModelProvider> canonicalModelProviders;
  final List<ProviderEnvironmentField> allToolKeys;

  /// Projects raw environment fields and an optional [CredentialPoolObservation]
  /// into deduplicated provider, incomplete-attention, and tool-key lists.
  factory ConnectionsCatalogView.project({
    required String profileName,
    required List<ProviderEnvironmentField> envFields,
    CredentialPoolObservation? pool,
  }) {
    final poolEntries = pool?.entries ?? const <CredentialPoolEntry>[];
    final poolByProvider = <String, List<CredentialPoolEntry>>{};
    for (final entry in poolEntries) {
      if (entry.provider.isEmpty) continue;
      (poolByProvider[entry.provider] ??= []).add(entry);
    }

    final modelFields = <ProviderEnvironmentField>[];
    final toolFields = <ProviderEnvironmentField>[];
    final seenProviderKeys = <String>{};
    for (final field in envFields) {
      if (!field.editable || field.isMessagingOrSetting) continue;
      if (field.isModelProvider) {
        if (seenProviderKeys.add(field.key)) modelFields.add(field);
      } else if (field.isToolKey) {
        toolFields.add(field);
      }
    }

    final setToolKeys = List<ProviderEnvironmentField>.unmodifiable(
      toolFields.where((f) => f.isSet),
    );
    final unsetToolKeys = List<ProviderEnvironmentField>.unmodifiable(
      toolFields.where((f) => !f.isSet),
    );

    // Collapse alias env vars (e.g. ANTHROPIC_API_KEY / ANTHROPIC_TOKEN /
    // CLAUDE_CODE_OAUTH_TOKEN) once per canonical provider slug across
    // configured, incomplete, available, and search views while retaining
    // every alias for search matching.
    final groupedBySlug = <String, List<ProviderEnvironmentField>>{};
    final fieldsWithoutSlug = <ProviderEnvironmentField>[];
    for (final field in modelFields) {
      final slug = field.canonicalProviderSlug;
      if (slug.isEmpty) {
        fieldsWithoutSlug.add(field);
      } else {
        (groupedBySlug[slug] ??= []).add(field);
      }
    }

    ProviderEnvironmentField pickRepresentative(
      List<ProviderEnvironmentField> group,
    ) {
      final setFields = group.where((f) => f.isSet).toList();
      if (setFields.isNotEmpty) {
        return setFields.where((f) => f.providerPrimary).firstOrNull ??
            setFields.first;
      }
      return group.where((f) => f.providerPrimary).firstOrNull ?? group.first;
    }

    final canonicalModelProviders = <CanonicalModelProvider>[];
    final setModelProviders = <ProviderEnvironmentField>[];
    final unsetModelProviders = <ProviderEnvironmentField>[];
    final incompleteApiProviders = <IncompleteApiProvider>[];

    for (final entry in groupedBySlug.entries) {
      final slug = entry.key;
      final group = List<ProviderEnvironmentField>.unmodifiable(entry.value);
      final representative = pickRepresentative(group);
      canonicalModelProviders.add(
        CanonicalModelProvider(field: representative, aliases: group),
      );
      if (representative.isSet) {
        setModelProviders.add(representative);
        continue;
      }
      final pooled = poolByProvider[slug];
      final apiKeyEntries = pooled == null
          ? const <CredentialPoolEntry>[]
          : pooled.where((e) => !e.isOAuth && !e.hasRefresh).toList();
      final isEffectivelyIncomplete =
          pool?.isEffectivelyIncompleteApiKey ??
          (CredentialPoolEntry e) => e.isIncompleteApiKey;
      if (apiKeyEntries.isNotEmpty &&
          apiKeyEntries.every(isEffectivelyIncomplete)) {
        final ownership =
            pool?.ownershipFor(slug, candidates: apiKeyEntries) ??
            CredentialPoolOwnership.unknown;
        final ownerProfile =
            pool?.removalTargetProfileFor(slug, candidates: apiKeyEntries) ??
            profileName;
        incompleteApiProviders.add(
          IncompleteApiProvider(
            field: representative,
            providerSlug: slug,
            entries: List<CredentialPoolEntry>.unmodifiable(apiKeyEntries),
            ownership: ownership,
            ownerProfile: ownerProfile,
          ),
        );
      } else {
        unsetModelProviders.add(representative);
      }
    }

    for (final field in fieldsWithoutSlug) {
      canonicalModelProviders.add(
        CanonicalModelProvider(field: field, aliases: [field]),
      );
      if (field.isSet) {
        setModelProviders.add(field);
      } else {
        unsetModelProviders.add(field);
      }
    }

    return ConnectionsCatalogView(
      poolByProvider: Map<String, List<CredentialPoolEntry>>.unmodifiable({
        for (final entry in poolByProvider.entries)
          entry.key: List<CredentialPoolEntry>.unmodifiable(entry.value),
      }),
      setModelProviders: List<ProviderEnvironmentField>.unmodifiable(
        setModelProviders,
      ),
      unsetModelProviders: List<ProviderEnvironmentField>.unmodifiable(
        unsetModelProviders,
      ),
      incompleteApiProviders: List<IncompleteApiProvider>.unmodifiable(
        incompleteApiProviders,
      ),
      setToolKeys: setToolKeys,
      unsetToolKeys: unsetToolKeys,
      canonicalModelProviders: List<CanonicalModelProvider>.unmodifiable(
        canonicalModelProviders,
      ),
      allToolKeys: List<ProviderEnvironmentField>.unmodifiable(toolFields),
    );
  }

  /// Resolves the displayed primary preview and backup count for one API-key
  /// provider card from non-OAuth pool entries.
  ApiKeyPoolSummary apiKeySummaryFor(ProviderEnvironmentField field) {
    final slug = field.canonicalProviderSlug;
    final pooled = slug.isEmpty
        ? const <CredentialPoolEntry>[]
        : (poolByProvider[slug] ?? const <CredentialPoolEntry>[])
              .where((e) => !e.isOAuth)
              .toList();
    final primaryPreview =
        pooled
            .where((e) => e.isEnvPrimary && e.keyPreview.isNotEmpty)
            .map((e) => e.keyPreview)
            .firstOrNull ??
        pooled
            .where((e) => e.keyPreview.isNotEmpty)
            .map((e) => e.keyPreview)
            .firstOrNull;
    final extraBackups = pooled.where((e) => e.isManualBackup).length;
    return ApiKeyPoolSummary(
      primaryPreview: primaryPreview,
      extraBackups: extraBackups,
    );
  }
}

/// Pure search matches across active connections, canonical API providers,
/// tool keys, and available messaging platforms.
final class ConnectionsSearchProjection {
  const ConnectionsSearchProjection({
    required this.visibleItems,
    required this.matchingModelProviders,
    required this.matchingToolFields,
    required this.matchingAvailableMessaging,
    required this.incompleteBySlug,
  });

  final List<AppConnectionItem> visibleItems;
  final List<CanonicalModelProvider> matchingModelProviders;
  final List<ProviderEnvironmentField> matchingToolFields;
  final List<MessagingPlatform> matchingAvailableMessaging;
  final Map<String, IncompleteApiProvider> incompleteBySlug;

  bool get hasMatches =>
      visibleItems.isNotEmpty ||
      matchingModelProviders.isNotEmpty ||
      matchingToolFields.isNotEmpty ||
      matchingAvailableMessaging.isNotEmpty;
}

/// Pure display projection combining [AppConnectionsState] with
/// [ConnectionsCatalogView] for inherited-toggle visibility, attention counts,
/// hidden-item counts, and search results.
final class ConnectionsDisplayProjection {
  const ConnectionsDisplayProjection({
    required this.catalog,
    required this.isDefaultProfile,
    required this.isSearching,
    required this.totalInheritedCount,
    required this.hideInherited,
    required this.showInheritedToggle,
    required this.visibleItems,
    required this.visibleIncompleteApiProviders,
    required this.attentionItems,
    required this.totalAttentionCount,
    required this.providersAttention,
    required this.hiddenInCurrentView,
    required this.search,
  });

  final ConnectionsCatalogView catalog;
  final bool isDefaultProfile;
  final bool isSearching;
  final int totalInheritedCount;
  final bool hideInherited;
  final bool showInheritedToggle;
  final List<AppConnectionItem> visibleItems;
  final List<IncompleteApiProvider> visibleIncompleteApiProviders;
  final List<AppConnectionItem> attentionItems;
  final int totalAttentionCount;
  final bool providersAttention;
  final int hiddenInCurrentView;
  final ConnectionsSearchProjection? search;

  factory ConnectionsDisplayProjection.build({
    required AppConnectionsState state,
    required ConnectionsCatalogView catalog,
    required String profileName,
    required bool hideInheritedPreference,
    required List<MessagingPlatform> availableMessagingPlatforms,
  }) {
    final query = state.query.trim();
    final isSearching = query.isNotEmpty;
    final isDefaultProfile = profileName == 'default';
    final totalInheritedCount = isDefaultProfile
        ? 0
        : state.items.where((i) => i.inheritedFromDefault).length +
              catalog.incompleteApiProviders
                  .where((i) => i.isSharedWithDefault)
                  .length;
    final hideInherited = !isDefaultProfile && hideInheritedPreference;
    final showInheritedToggle =
        !isDefaultProfile &&
        (totalInheritedCount > 0 || hideInheritedPreference);
    final visibleItems = List<AppConnectionItem>.unmodifiable(
      hideInherited
          ? state.items.where((i) => !i.inheritedFromDefault)
          : state.items,
    );
    final visibleIncompleteApiProviders =
        List<IncompleteApiProvider>.unmodifiable(
          hideInherited
              ? catalog.incompleteApiProviders.where(
                  (i) => !i.isSharedWithDefault,
                )
              : catalog.incompleteApiProviders,
        );
    final attentionItems = List<AppConnectionItem>.unmodifiable(
      visibleItems.where((i) => i.needsAttention),
    );
    final totalAttentionCount =
        attentionItems.length + visibleIncompleteApiProviders.length;
    final providersAttention =
        visibleItems.any(
          (i) => i.kind == AppConnectionKind.provider && i.needsAttention,
        ) ||
        visibleIncompleteApiProviders.isNotEmpty;

    final hiddenInCurrentView = !hideInherited
        ? 0
        : isSearching
        ? _countHiddenInheritedInSearch(state, catalog)
        : switch (state.filter) {
            AppConnectionsFilter.all => totalInheritedCount,
            AppConnectionsFilter.providers =>
              state.items
                      .where(
                        (i) =>
                            i.kind == AppConnectionKind.provider &&
                            i.inheritedFromDefault,
                      )
                      .length +
                  catalog.incompleteApiProviders
                      .where((i) => i.isSharedWithDefault)
                      .length,
            AppConnectionsFilter.needsAttention =>
              state.items
                      .where(
                        (i) => i.needsAttention && i.inheritedFromDefault,
                      )
                      .length +
                  catalog.incompleteApiProviders
                      .where((i) => i.isSharedWithDefault)
                      .length,
            AppConnectionsFilter.hostedApps ||
            AppConnectionsFilter.messaging ||
            AppConnectionsFilter.mcpServers => 0,
          };

    final search = isSearching
        ? _projectSearch(
            state: state,
            catalog: catalog,
            hideInherited: hideInherited,
            availableMessagingPlatforms: availableMessagingPlatforms,
          )
        : null;

    return ConnectionsDisplayProjection(
      catalog: catalog,
      isDefaultProfile: isDefaultProfile,
      isSearching: isSearching,
      totalInheritedCount: totalInheritedCount,
      hideInherited: hideInherited,
      showInheritedToggle: showInheritedToggle,
      visibleItems: visibleItems,
      visibleIncompleteApiProviders: visibleIncompleteApiProviders,
      attentionItems: attentionItems,
      totalAttentionCount: totalAttentionCount,
      providersAttention: providersAttention,
      hiddenInCurrentView: hiddenInCurrentView,
      search: search,
    );
  }

  static int _countHiddenInheritedInSearch(
    AppConnectionsState state,
    ConnectionsCatalogView catalog,
  ) {
    final normalized = state.query.trim().toLowerCase();
    final hiddenOAuth = state.visibleItems
        .where((i) => i.inheritedFromDefault)
        .length;
    final includeProviders =
        state.filter == AppConnectionsFilter.all ||
        state.filter == AppConnectionsFilter.providers;
    if (!includeProviders) return hiddenOAuth;
    final sharedBySlug = {
      for (final item in catalog.incompleteApiProviders)
        if (item.isSharedWithDefault) item.providerSlug: item,
    };
    final hiddenShared = catalog.canonicalModelProviders
        .where(
          (p) =>
              p.matches(normalized) &&
              sharedBySlug.containsKey(p.field.canonicalProviderSlug),
        )
        .length;
    return hiddenOAuth + hiddenShared;
  }

  static ConnectionsSearchProjection _projectSearch({
    required AppConnectionsState state,
    required ConnectionsCatalogView catalog,
    required bool hideInherited,
    required List<MessagingPlatform> availableMessagingPlatforms,
  }) {
    final normalized = state.query.trim().toLowerCase();
    final visible = List<AppConnectionItem>.unmodifiable(
      hideInherited
          ? state.visibleItems.where((i) => !i.inheritedFromDefault)
          : state.visibleItems,
    );

    final includeProviders =
        state.filter == AppConnectionsFilter.all ||
        state.filter == AppConnectionsFilter.providers;
    final includeTools =
        state.filter == AppConnectionsFilter.all ||
        state.filter == AppConnectionsFilter.providers ||
        state.filter == AppConnectionsFilter.mcpServers;

    final incompleteBySlug = Map<String, IncompleteApiProvider>.unmodifiable({
      for (final item in catalog.incompleteApiProviders)
        item.providerSlug: item,
    });
    final matchingModelProviders = includeProviders
        ? List<CanonicalModelProvider>.unmodifiable(
            catalog.canonicalModelProviders.where((p) {
              if (!p.matches(normalized)) return false;
              if (!hideInherited) return true;
              final slug = p.field.canonicalProviderSlug;
              final incomplete = slug.isEmpty ? null : incompleteBySlug[slug];
              return incomplete == null || !incomplete.isSharedWithDefault;
            }),
          )
        : const <CanonicalModelProvider>[];
    final matchingToolFields = includeTools
        ? List<ProviderEnvironmentField>.unmodifiable(
            catalog.allToolKeys.where(
              (f) => f.matches(normalized, catalog: true),
            ),
          )
        : const <ProviderEnvironmentField>[];
    final matchingAvailableMessaging =
        (state.filter == AppConnectionsFilter.all ||
            state.filter == AppConnectionsFilter.messaging)
        ? List<MessagingPlatform>.unmodifiable(
            availableMessagingPlatforms.where(
              (p) => '${p.name} ${p.id} ${p.description}'
                  .toLowerCase()
                  .contains(normalized),
            ),
          )
        : const <MessagingPlatform>[];

    return ConnectionsSearchProjection(
      visibleItems: visible,
      matchingModelProviders: matchingModelProviders,
      matchingToolFields: matchingToolFields,
      matchingAvailableMessaging: matchingAvailableMessaging,
      incompleteBySlug: incompleteBySlug,
    );
  }
}
