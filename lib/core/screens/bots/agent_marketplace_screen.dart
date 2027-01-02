import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/agent_marketplace.dart';
import '../../models/profile_plugins.dart';
import '../../services/administration_repository.dart';
import '../../services/agent_marketplace_session.dart';
import '../../services/profile_plugins_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/selection_viewport.dart' show viewportSelection;
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/wing_app_bar.dart';
import '../administration/admin_plugins_page.dart';
import '../administration/admin_widgets.dart' show AdminStatusPill;

enum _CatalogFilter {
  all('All'),
  installed('Installed'),
  updates('Updates'),
  official('Official'),
  community('Community');

  const _CatalogFilter(this.label);
  final String label;
}

/// Curated Hermes Agents Marketplace browser, installer, setup reviewer and
/// update manager backed by stock Hermes v1.1.3+ `/api/profiles/catalog*`.
class AgentMarketplaceScreen extends StatefulWidget {
  const AgentMarketplaceScreen({
    super.key,
    required this.createSession,
    this.existingProfileNames = const {},
    this.initialCatalogId,
    this.initialSetupProfile,
    this.onOpenBotChat,
    this.onOpenProfileAdministration,
    this.onOpenRoutines,
    this.onManagePlugin,
  });

  final AgentMarketplaceSession Function() createSession;
  final Set<String> existingProfileNames;
  final String? initialCatalogId;
  final String? initialSetupProfile;

  /// Invoked with the captured `(connectionIdentity, profileName)` and optional
  /// `initialPrompt` draft.
  final Future<void> Function(
    String connectionIdentity,
    String profileName, {
    String? initialPrompt,
  })?
  onOpenBotChat;
  final void Function(String connectionIdentity, String profileName)?
  onOpenProfileAdministration;
  final void Function(String connectionIdentity, String profileName)?
  onOpenRoutines;

  /// Optional custom plugin-management handoff returning a stock verify outcome
  /// (`done`, `declined`, `failed`, `uncertain`, `restart_required`). When
  /// omitted, Wing pushes `AdminPluginsPage` bound to the session's captured
  /// server and profile.
  final Future<String> Function(
    String profileName,
    CatalogPluginReport plugin,
  )?
  onManagePlugin;

  @override
  State<AgentMarketplaceScreen> createState() => _AgentMarketplaceScreenState();
}

class _AgentMarketplaceScreenState extends State<AgentMarketplaceScreen> {
  late final AgentMarketplaceSession _session;
  final _searchController = TextEditingController();
  _CatalogFilter _filter = _CatalogFilter.all;
  String _query = '';
  bool _openedInitialTarget = false;

  @override
  void initState() {
    super.initState();
    _session = widget.createSession();
    _session.addListener(_onSessionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_enter());
    });
  }

  Future<void> _enter() async {
    await _session.refresh();
    if (!mounted || _openedInitialTarget) return;
    _openedInitialTarget = true;
    final snapshot = _session.state.snapshot;
    if (snapshot == null) return;
    final initialProfile = widget.initialSetupProfile?.trim();
    if (initialProfile != null && initialProfile.isNotEmpty) {
      final copy = snapshot.copyByProfileName(initialProfile);
      final catalogId = copy?.id ?? widget.initialCatalogId?.trim();
      if (catalogId != null && catalogId.isNotEmpty) {
        await _openInstalledSetup(
          catalogId: catalogId,
          profileName: initialProfile,
          entry: snapshot.entryById(catalogId),
          copy: copy,
        );
        return;
      }
    }
    final initialCatalogId = widget.initialCatalogId?.trim();
    if (initialCatalogId != null && initialCatalogId.isNotEmpty) {
      final entry = snapshot.entryById(initialCatalogId);
      if (entry != null) {
        await _openEntryDetail(entry);
      }
    }
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionChanged);
    _session.dispose();
    _searchController.dispose();
    super.dispose();
  }

  List<AgentCatalogEntry> _filteredEntries(AgentCatalogSnapshot snapshot) {
    final entries = <AgentCatalogEntry>[];
    for (final entry in snapshot.entries) {
      if (!entry.matchesQuery(_query)) continue;
      final copies = snapshot.copiesOf(entry.id);
      final matchesFilter = switch (_filter) {
        _CatalogFilter.all => true,
        _CatalogFilter.installed => copies.isNotEmpty,
        _CatalogFilter.updates => snapshot.copiesWithUpdate(entry.id).isNotEmpty,
        _CatalogFilter.official => entry.isOfficial,
        _CatalogFilter.community => entry.isCommunity,
      };
      if (matchesFilter) entries.add(entry);
    }
    entries.sort((a, b) {
      final aFeatured = a.featured ?? 9999;
      final bFeatured = b.featured ?? 9999;
      if (aFeatured != bFeatured) return aFeatured.compareTo(bFeatured);
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return entries;
  }

  Future<String> _managePlugin(
    String profileName,
    CatalogPluginReport plugin,
  ) async {
    if (widget.onManagePlugin case final custom?) {
      return custom(profileName, plugin);
    }
    final profile = _session.server.profile(profileName);
    ProfilePlugin? findRow(Iterable<ProfilePlugin> rows) {
      for (final row in rows) {
        if (row.name == plugin.name ||
            row.key == plugin.name ||
            row.catalogName == plugin.name) {
          return row;
        }
      }
      return null;
    }

    var beforeKnown = false;
    ProfilePlugin? beforeRow;
    try {
      final rawBefore = await profile.rpc('plugins.manage', const {
        'action': 'list',
      });
      beforeRow = findRow(ProfilePlugin.inventory(rawBefore));
      beforeKnown = true;
    } catch (_) {
      beforeKnown = false;
    }

    var sawRestartRequired = false;
    var sawError = false;
    if (!mounted) return 'uncertain';
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AdminPluginsPage(
          createSession: () {
            final pluginsSession = ProfilePluginsSession(profile);
            pluginsSession.addListener(() {
              final st = pluginsSession.state;
              if (st.error != null) {
                sawError = true;
              }
              if (st.acknowledgement?.restartRequired == true) {
                sawRestartRequired = true;
              }
              final target = findRow(st.rows);
              if (target != null &&
                  st.activations[target.key]?.needsRestart == true) {
                sawRestartRequired = true;
              }
              if (st.activations[plugin.name]?.needsRestart == true) {
                sawRestartRequired = true;
              }
            });
            return pluginsSession;
          },
          initialMarketTab: plugin.canPrepareInstall,
          initialMarketQuery: plugin.name,
        ),
      ),
    );

    if (sawRestartRequired) {
      return 'restart_required';
    }
    ProfilePlugin? afterRow;
    try {
      final rawAfter = await profile.rpc('plugins.manage', const {
        'action': 'list',
      });
      afterRow = findRow(ProfilePlugin.inventory(rawAfter));
    } catch (_) {
      return sawError ? 'failed' : 'uncertain';
    }

    if (plugin.canPrepareInstall) {
      if (afterRow != null &&
          (beforeRow == null ||
              afterRow.status == ProfilePluginStatus.enabled ||
              afterRow.installedSha != beforeRow.installedSha ||
              afterRow.version != beforeRow.version)) {
        return 'done';
      }
      return sawError ? 'failed' : 'declined';
    }
    if (plugin.status == 'disabled') {
      if (afterRow?.status == ProfilePluginStatus.enabled) {
        return 'done';
      }
      return sawError ? 'failed' : 'declined';
    }
    if (!beforeKnown) {
      if (afterRow != null && afterRow.status == ProfilePluginStatus.enabled) {
        return 'done';
      }
      return sawError ? 'failed' : 'uncertain';
    }
    final changed =
        afterRow != null &&
        (beforeRow == null ||
            afterRow.status != beforeRow.status ||
            afterRow.installedSha != beforeRow.installedSha ||
            afterRow.version != beforeRow.version);
    if (changed) {
      return 'done';
    }
    return sawError ? 'failed' : 'declined';
  }

  Future<void> _openEntryDetail(AgentCatalogEntry entry) async {
    final snapshot = _session.state.snapshot;
    if (snapshot == null) return;
    final result = await showModalBottomSheet<_CatalogDetailOutcome>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false,
      showDragHandle: false,
      builder: (_) => StudioLoadingFrame(
        child: _AgentCatalogDetailSheet(
          session: _session,
          entry: entry,
          snapshot: snapshot,
          existingProfileNames: widget.existingProfileNames,
          onOpenBotChat: widget.onOpenBotChat,
        ),
      ),
    );
    if (!mounted || result == null) return;
    final latestSnapshot = _session.state.snapshot;
    final targetProfile = result.profileName;
    if (result.warnings.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Added $targetProfile with warnings: ${result.warnings.join(' ')}',
          ),
        ),
      );
    } else if (result.installedNow) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added $targetProfile to your agents.')),
      );
    }
    await _openInstalledSetup(
      catalogId: entry.id,
      profileName: targetProfile,
      entry: latestSnapshot?.entryById(entry.id) ?? entry,
      copy: latestSnapshot?.copyByProfileName(targetProfile),
    );
  }

  Future<void> _openInstalledSetup({
    required String catalogId,
    required String profileName,
    AgentCatalogEntry? entry,
    InstalledCatalogAgent? copy,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false,
      showDragHandle: false,
      builder: (_) => StudioLoadingFrame(
        child: _AgentInstalledSetupSheet(
          session: _session,
          catalogId: catalogId,
          profileName: profileName,
          entry: entry,
          copy: copy,
          onOpenBotChat: widget.onOpenBotChat,
          onOpenProfileAdministration: widget.onOpenProfileAdministration,
          onOpenRoutines: widget.onOpenRoutines,
          onManagePlugin: _managePlugin,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _session.state;
    final snapshot = state.snapshot;
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final entries = snapshot == null
        ? const <AgentCatalogEntry>[]
        : _filteredEntries(snapshot);
    final installedCopies = snapshot == null
        ? const <InstalledCatalogAgent>[]
        : snapshot.installed
              .where((copy) {
                final entry = snapshot.entryById(copy.id);
                return copy.matchesQuery(_query) ||
                    (entry?.matchesQuery(_query) ?? false);
              })
              .toList(growable: false);
    final installedCount = snapshot?.installed.length ?? 0;
    final updatesCount = snapshot == null
        ? 0
        : snapshot.installed.where(snapshot.hasUpdateForCopy).length;

    return StudioLoadingFrame(
      child: Scaffold(
        appBar: WingAppBar(
          context: context,
          title: const Text('Agents'),
          contextRow: Text(
            state.scopeLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
        ),
        body: StudioPageLoading(
          active: state.loading || state.refreshing,
          label: state.loading
              ? 'Loading agent catalog'
              : 'Refreshing agent catalog',
          child: StudioRefresh(
            available: state.hasObservation,
            enabled: !state.loading && !state.busy,
            label: 'Refreshing agent catalog',
            onRefresh: () => _session.refresh(explicit: true),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(
                    WingSpacing.md,
                    WingSpacing.sm,
                    WingSpacing.md,
                    WingSpacing.xl,
                  ),
                  children: [
                    if (!state.unsupported) ...[
                      _buildSearchField(context, tokens),
                      const SizedBox(height: WingSpacing.sm),
                      _buildFilterRow(
                        installedCount: installedCount,
                        updatesCount: updatesCount,
                      ),
                      const SizedBox(height: WingSpacing.md),
                    ],
                    if (state.loading && !state.hasObservation) ...[
                      const _CatalogSkeletonCard(),
                      const SizedBox(height: WingSpacing.sm),
                      const _CatalogSkeletonCard(),
                      const SizedBox(height: WingSpacing.sm),
                      const _CatalogSkeletonCard(),
                    ] else if (state.unsupported) ...[
                      _buildUnsupportedCard(context, state),
                    ] else if (state.error != null && snapshot == null) ...[
                      StudioRetryNotice(
                        message: state.error!,
                        busy: state.loading || state.refreshing,
                        tooltip: 'Retry loading catalog',
                        onRetry: state.loading || state.refreshing
                            ? null
                            : () => unawaited(_session.refresh(explicit: true)),
                      ),
                    ] else if (snapshot != null) ...[
                      if (state.error != null) ...[
                        StudioRetryNotice(
                          message: state.error!,
                          busy: state.refreshing,
                          tooltip: 'Retry loading catalog',
                          onRetry: state.refreshing
                              ? null
                              : () =>
                                    unawaited(_session.refresh(explicit: true)),
                        ),
                        const SizedBox(height: WingSpacing.md),
                      ],
                      if (_filter == _CatalogFilter.installed) ...[
                        if (installedCopies.isEmpty)
                          _buildEmptyState(context, tokens)
                        else
                          for (final copy in installedCopies) ...[
                            _InstalledCopyCard(
                              copy: copy,
                              entry: snapshot.entryById(copy.id),
                              hasUpdate: snapshot.hasUpdateForCopy(copy),
                              onOpenSetup: () => unawaited(
                                _openInstalledSetup(
                                  catalogId: copy.id,
                                  profileName: copy.name,
                                  entry: snapshot.entryById(copy.id),
                                  copy: copy,
                                ),
                              ),
                            ),
                            const SizedBox(height: WingSpacing.sm),
                          ],
                      ] else if (entries.isEmpty)
                        _buildEmptyState(context, tokens)
                      else
                        for (final entry in entries) ...[
                          _CatalogAgentCard(
                            entry: entry,
                            copies: snapshot.copiesOf(entry.id),
                            updatableCopies: snapshot.copiesWithUpdate(
                              entry.id,
                            ),
                            preferUpdateTarget:
                                _filter == _CatalogFilter.updates,
                            onInspect: () => unawaited(_openEntryDetail(entry)),
                            onOpenSetup: (copy) => unawaited(
                              _openInstalledSetup(
                                catalogId: entry.id,
                                profileName: copy.name,
                                entry: entry,
                                copy: copy,
                              ),
                            ),
                          ),
                          const SizedBox(height: WingSpacing.sm),
                        ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchField(BuildContext context, WingTokens tokens) =>
      viewportSelection(
        TextField(
          key: const ValueKey('catalog-search-field'),
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search catalog agents…',
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _query.isEmpty
                ? null
                : StudioButtonPress(
                    child: IconButton(
                      key: const ValueKey('catalog-search-clear'),
                      tooltip: 'Clear search',
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ),
            isDense: true,
          ),
          selectionWidthStyle: .tight,
        ),
      );

  Widget _buildFilterRow({
    required int installedCount,
    required int updatesCount,
  }) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final filter in _CatalogFilter.values) ...[
          StudioButtonPress(
            child: ChoiceChip(
              key: ValueKey('catalog-filter-${filter.name}'),
              showCheckmark: false,
              label: Text(switch (filter) {
                _CatalogFilter.installed when installedCount > 0 =>
                  'Installed ($installedCount)',
                _CatalogFilter.updates when updatesCount > 0 =>
                  'Updates ($updatesCount)',
                _ => filter.label,
              }),
              selected: _filter == filter,
              onSelected: (_) => setState(() => _filter = filter),
            ),
          ),
          const SizedBox(width: WingSpacing.xs),
        ],
      ],
    ),
  );

  Widget _buildUnsupportedCard(
    BuildContext context,
    AgentMarketplaceState state,
  ) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Card(
      key: const ValueKey('catalog-unsupported-card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.account_balance_outlined, color: tokens.muted, size: 24),
            const SizedBox(width: WingSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Agents Marketplace unavailable',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: WingSpacing.xs),
                  Text(
                    state.error ??
                        'Update this Hermes server to v1.1.3 or later to browse and install curated agents.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ],
              ),
            ),
            StudioRefreshMorphButton(
              tooltip: 'Recheck catalog availability',
              onPressed: state.refreshing
                  ? null
                  : () => unawaited(_session.refresh(explicit: true)),
              icon: Icons.refresh,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, WingTokens tokens) {
    final theme = Theme.of(context);
    final message = _query.trim().isNotEmpty
        ? 'No catalog agents match “${_query.trim()}”.'
        : switch (_filter) {
            _CatalogFilter.installed =>
              'No marketplace agents are installed on this Hermes server yet.',
            _CatalogFilter.updates =>
              'All installed marketplace agents are up to date.',
            _ => 'No catalog agents are available right now.',
          };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WingSpacing.xl),
      child: Center(
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
        ),
      ),
    );
  }
}

class _InstalledCopyCard extends StatelessWidget {
  const _InstalledCopyCard({
    required this.copy,
    required this.entry,
    required this.hasUpdate,
    required this.onOpenSetup,
  });

  final InstalledCatalogAgent copy;
  final AgentCatalogEntry? entry;
  final bool hasUpdate;
  final VoidCallback onOpenSetup;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Material(
      key: ValueKey('catalog-installed-copy-${copy.name}'),
      color: tokens.raised,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: StudioButtonPress(
        child: InkWell(
          onTap: onOpenSetup,
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: WingSpacing.xs,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            copy.title,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (copy.isRecalled)
                            AdminStatusPill(
                              label: 'Recalled',
                              color: tokens.danger,
                            )
                          else if (entry == null)
                            AdminStatusPill(
                              label: 'Delisted',
                              color: tokens.muted,
                            )
                          else if (hasUpdate)
                            AdminStatusPill(
                              label: 'Update',
                              color: tokens.warning,
                            )
                          else
                            AdminStatusPill(
                              label: 'Installed',
                              color: tokens.success,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          copy.name,
                          if (copy.version != null) 'v${copy.version}',
                          if (hasUpdate && entry?.version != null)
                            '→ v${entry!.version}',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                      if (copy.isRecalled) ...[
                        const SizedBox(height: WingSpacing.xs),
                        Text(
                          copy.recalled!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.danger,
                          ),
                        ),
                      ] else if ((copy.description ?? entry?.description ?? '')
                          .isNotEmpty) ...[
                        const SizedBox(height: WingSpacing.xs),
                        Text(
                          copy.description ?? entry!.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                StudioButtonPress(
                  child: IconButton(
                    key: ValueKey('catalog-installed-setup-${copy.name}'),
                    tooltip: hasUpdate
                        ? 'Review update for ${copy.title}'
                        : 'Review setup for ${copy.title}',
                    onPressed: onOpenSetup,
                    icon: Icon(
                      hasUpdate ? Icons.system_update_alt : Icons.tune_outlined,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CatalogAgentCard extends StatelessWidget {
  const _CatalogAgentCard({
    required this.entry,
    required this.copies,
    required this.updatableCopies,
    this.preferUpdateTarget = false,
    required this.onInspect,
    required this.onOpenSetup,
  });

  final AgentCatalogEntry entry;
  final List<InstalledCatalogAgent> copies;
  final List<InstalledCatalogAgent> updatableCopies;
  final bool preferUpdateTarget;
  final VoidCallback onInspect;
  final ValueChanged<InstalledCatalogAgent> onOpenSetup;

  String _initials() {
    final parts = entry.title
        .trim()
        .split(RegExp(r'[\s_-]+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'AG';
    if (parts.length == 1) {
      return parts.first
          .substring(0, parts.first.length >= 2 ? 2 : 1)
          .toUpperCase();
    }
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final tierColor = switch (entry.tier) {
      'official' => tokens.accent,
      'verified' => tokens.success,
      _ => tokens.muted,
    };
    final hasUpdate = updatableCopies.isNotEmpty;
    final recalledCopy = copies.where((c) => c.isRecalled).firstOrNull;
    final targetCopy = preferUpdateTarget
        ? (updatableCopies.firstOrNull ?? recalledCopy ?? copies.firstOrNull)
        : (recalledCopy ?? updatableCopies.firstOrNull ?? copies.firstOrNull);

    return Material(
      key: ValueKey('catalog-entry-${entry.id}'),
      color: tokens.raised,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioButtonPress(
            child: InkWell(
              onTap: onInspect,
              child: Padding(
                padding: const EdgeInsets.all(WingSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: tierColor.withValues(alpha: 0.14),
                            borderRadius: WingRadius.control,
                            border: Border.all(
                              color: tierColor.withValues(alpha: 0.30),
                            ),
                          ),
                          child: Text(
                            _initials(),
                            style: tokens.typography.mono.copyWith(
                              color: tierColor,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const SizedBox(width: WingSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: WingSpacing.xs,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    entry.title,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  AdminStatusPill(
                                    label: entry.tierLabel,
                                    color: tierColor,
                                  ),
                                  if (recalledCopy != null)
                                    AdminStatusPill(
                                      label: 'Recalled',
                                      color: tokens.danger,
                                    )
                                  else if (hasUpdate)
                                    AdminStatusPill(
                                      label: 'Update',
                                      color: tokens.warning,
                                    )
                                  else if (copies.isNotEmpty)
                                    AdminStatusPill(
                                      label: 'Installed',
                                      color: tokens.success,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  entry.maintainer,
                                  if (entry.version != null) 'v${entry.version}',
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (entry.description.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.sm),
                      Text(
                        entry.description,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: tokens.onSurface.withValues(alpha: 0.88),
                        ),
                      ),
                    ],
                    const SizedBox(height: WingSpacing.sm),
                    Wrap(
                      spacing: WingSpacing.xs,
                      runSpacing: WingSpacing.xs,
                      children: [
                        _MetaTag(label: entry.category),
                        if (entry.skills.isNotEmpty)
                          _MetaTag(
                            label:
                                '${entry.skills.length} ${entry.skills.length == 1 ? 'skill' : 'skills'}',
                          ),
                        if (entry.plugins.isNotEmpty)
                          _MetaTag(
                            label:
                                '${entry.plugins.length} ${entry.plugins.length == 1 ? 'plugin' : 'plugins'}',
                          ),
                        if (entry.routines.isNotEmpty)
                          _MetaTag(
                            label:
                                '${entry.routines.length} paused ${entry.routines.length == 1 ? 'routine' : 'routines'}',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: WingSpacing.md,
              vertical: WingSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                tokens.muted.withValues(alpha: .04),
                tokens.raised,
              ),
              border: Border(top: BorderSide(color: tokens.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    copies.isEmpty
                        ? 'Installs as a separate agent profile'
                        : copies.length == 1
                        ? 'Installed as ${copies.single.name}'
                        : '${copies.length} copies installed',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ),
                if (targetCopy != null)
                  StudioButtonPress(
                    child: IconButton(
                      key: ValueKey('catalog-setup-${entry.id}'),
                      tooltip:
                          'Review setup and updates for ${targetCopy.title}',
                      onPressed: () => onOpenSetup(targetCopy),
                      icon: Icon(
                        hasUpdate
                            ? Icons.system_update_alt
                            : Icons.tune_outlined,
                        size: 20,
                      ),
                    ),
                  ),
                StudioButtonPress(
                  child: IconButton(
                    key: ValueKey('catalog-inspect-${entry.id}'),
                    tooltip: copies.isEmpty
                        ? 'Inspect and add ${entry.title}'
                        : 'Add another copy of ${entry.title}',
                    onPressed: onInspect,
                    icon: const Icon(Icons.add, size: 20),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaTag extends StatelessWidget {
  const _MetaTag({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: tokens.muted),
      ),
    );
  }
}

class _CatalogSkeletonCard extends StatelessWidget {
  const _CatalogSkeletonCard();

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Material(
      color: tokens.raised,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const StudioSkeletonBar(height: 44, width: 44, radius: 10),
                const SizedBox(width: WingSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StudioSkeletonLine(
                        style: theme.textTheme.titleMedium,
                        widthFactor: 0.55,
                      ),
                      const SizedBox(height: 6),
                      StudioSkeletonLine(
                        style: theme.textTheme.bodySmall,
                        widthFactor: 0.35,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: WingSpacing.md),
            StudioSkeletonLine(
              style: theme.textTheme.bodyMedium,
              widthFactor: 0.92,
            ),
            const SizedBox(height: 6),
            StudioSkeletonLine(
              style: theme.textTheme.bodyMedium,
              widthFactor: 0.68,
            ),
          ],
        ),
      ),
    );
  }
}

class _CatalogDetailOutcome {
  const _CatalogDetailOutcome({
    required this.profileName,
    required this.installedNow,
    this.warnings = const [],
  });

  final String profileName;
  final bool installedNow;
  final List<String> warnings;
}

class _AgentCatalogDetailSheet extends StatefulWidget {
  const _AgentCatalogDetailSheet({
    required this.session,
    required this.entry,
    required this.snapshot,
    required this.existingProfileNames,
    this.onOpenBotChat,
  });

  final AgentMarketplaceSession session;
  final AgentCatalogEntry entry;
  final AgentCatalogSnapshot snapshot;
  final Set<String> existingProfileNames;
  final Future<void> Function(
    String connectionIdentity,
    String profileName, {
    String? initialPrompt,
  })?
  onOpenBotChat;

  @override
  State<_AgentCatalogDetailSheet> createState() =>
      _AgentCatalogDetailSheetState();
}

class _AgentCatalogDetailSheetState extends State<_AgentCatalogDetailSheet> {
  late final TextEditingController _profileNameController;
  late final TextEditingController _displayNameController;
  bool _useModelKey = false;
  bool _submitting = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _profileNameController = TextEditingController(
      text: widget.snapshot.suggestedCopyName(
        widget.entry.id,
        existingProfileNames: widget.existingProfileNames,
      ),
    );
    _displayNameController = TextEditingController(text: widget.entry.title);
    widget.session.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(widget.session.loadSetup(catalogId: widget.entry.id));
      }
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    _profileNameController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  String? get _nameError =>
      validateCatalogProfileName(_profileNameController.text);

  String? get _displayNameError =>
      validateCatalogDisplayName(_displayNameController.text);

  Future<void> _install() async {
    if (_submitting || _nameError != null || _displayNameError != null) return;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      final result = await widget.session.install(
        catalogId: widget.entry.id,
        profileName: _profileNameController.text.trim().toLowerCase(),
        displayName: _displayNameController.text.trim(),
        expectedVersion: widget.entry.version,
        expectedSha: widget.entry.sha,
        useModelKey: _useModelKey,
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        _CatalogDetailOutcome(
          profileName: result.name,
          installedNow: true,
          warnings: result.warnings,
        ),
      );
    } on AdministrationFailure catch (err) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitError = err.message;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitError = administrationError(err);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final state = widget.session.state;
    final busy = _submitting || state.installing;
    final latestSnapshot = state.snapshot ?? widget.snapshot;
    final copies = latestSnapshot.copiesOf(widget.entry.id);
    final setup =
        state.setup?.id == widget.entry.id && state.setup?.profileName == null
        ? state.setup
        : null;
    final setupPreviewKey = '${widget.entry.id}|';
    final previewLoading =
        state.setupLoading && state.setupKey == setupPreviewKey;
    final previewError = state.setupKey == setupPreviewKey
        ? state.setupError
        : null;
    final modelKey = latestSnapshot.modelKey;
    final nameError = _nameError;
    final displayNameError = _displayNameError;
    final previewReady = setup != null && !previewLoading && previewError == null;
    final canInstall =
        !busy && previewReady && nameError == null && displayNameError == null;

    return PopScope(
      canPop: !busy,
      child: StudioPageLoading(
        active: previewLoading,
        label: 'Loading agent preview',
        child: StudioFormSheet(
          header: StudioFormHeader(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.entry.title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  [
                    widget.entry.tierLabel,
                    widget.entry.maintainer,
                    if (widget.entry.version != null) 'v${widget.entry.version}',
                    if (widget.entry.shortCommit != null)
                      widget.entry.shortCommit!,
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
              ],
            ),
          ),
          actions: StudioFormActions(
            cancelKey: const ValueKey('catalog-install-cancel'),
            confirmKey: const ValueKey('catalog-install-confirm'),
            onCancel: busy ? null : () => Navigator.pop(context),
            onConfirm: canInstall ? _install : null,
            confirmLabel: 'Install ${widget.entry.title}',
            confirmIcon: Icons.download_outlined,
            busy: busy,
            progressLabel: 'Installing ${widget.entry.title}',
          ),
          children: [
            if (widget.entry.description.isNotEmpty) ...[
              Text(widget.entry.description, style: theme.textTheme.bodyMedium),
              const SizedBox(height: WingSpacing.md),
            ],
            if (copies.isNotEmpty) ...[
              _SectionHeader('Installed copies'),
              for (final copy in copies)
                Card(
                  margin: const EdgeInsets.only(bottom: WingSpacing.xs),
                  child: ListTile(
                    dense: true,
                    title: Text(copy.title),
                    subtitle: Text(
                      [
                        copy.name,
                        if (copy.version != null) 'v${copy.version}',
                        if (copy.isRecalled) 'Recalled',
                        if (latestSnapshot.hasUpdateForCopy(copy))
                          'Update available',
                      ].join(' · '),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.onOpenBotChat != null)
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: 'Open chat with ${copy.title}',
                              onPressed: busy
                                  ? null
                                  : () {
                                      Navigator.pop(context);
                                      unawaited(
                                        widget.onOpenBotChat!(
                                          widget.session.connectionIdentity,
                                          copy.name,
                                        ),
                                      );
                                    },
                              icon: const Icon(
                                Icons.chat_bubble_outline,
                                size: 20,
                              ),
                            ),
                          ),
                        StudioButtonPress(
                          child: IconButton(
                            tooltip:
                                'Review setup and updates for ${copy.title}',
                            onPressed: busy
                                ? null
                                : () => Navigator.pop(
                                    context,
                                    _CatalogDetailOutcome(
                                      profileName: copy.name,
                                      installedNow: false,
                                    ),
                                  ),
                            icon: const Icon(Icons.tune_outlined, size: 20),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: WingSpacing.md),
            ],
            if (previewLoading && setup == null) ...[
              const StudioSkeletonBar(height: 16, widthFactor: 0.4),
              const SizedBox(height: WingSpacing.xs),
              const StudioSkeletonBar(height: 44, radius: 8),
              const SizedBox(height: WingSpacing.md),
            ] else if (previewError != null) ...[
              StudioRetryNotice(
                message: previewError,
                busy: previewLoading,
                tooltip: 'Retry agent setup preview',
                onRetry: previewLoading
                    ? null
                    : () => unawaited(
                        widget.session.loadSetup(catalogId: widget.entry.id),
                      ),
              ),
              const SizedBox(height: WingSpacing.md),
            ],
            _buildIncludedCapabilities(context, setup, tokens),
            const SizedBox(height: WingSpacing.md),
            _SectionHeader('Add agent'),
            Text(
              'Installs into its own Hermes profile so your default profile stays untouched. Bundled routines stay paused until you turn them on.',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
            const SizedBox(height: WingSpacing.sm),
            viewportSelection(
              TextFormField(
                key: const ValueKey('catalog-install-name'),
                controller: _profileNameController,
                enabled: !busy,
                onChanged: (_) => setState(() => _submitError = null),
                decoration: InputDecoration(
                  labelText: 'Profile name',
                  helperText: 'Unique lowercase Hermes profile slug.',
                  errorText: nameError,
                ),
                selectionWidthStyle: .tight,
              ),
            ),
            const SizedBox(height: WingSpacing.sm),
            viewportSelection(
              TextFormField(
                key: const ValueKey('catalog-install-display-name'),
                controller: _displayNameController,
                enabled: !busy,
                onChanged: (_) => setState(() => _submitError = null),
                decoration: InputDecoration(
                  labelText: 'Display name (optional)',
                  errorText: displayNameError,
                ),
                selectionWidthStyle: .tight,
              ),
            ),
            if (modelKey != null) ...[
              const SizedBox(height: WingSpacing.sm),
              Material(
                color: tokens.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: WingRadius.control,
                  side: BorderSide(color: tokens.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WingSpacing.md,
                    vertical: WingSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Copy active model key',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              modelKey.description,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: WingSpacing.sm),
                      CompactSwitch(
                        key: const ValueKey('catalog-install-use-model-key'),
                        value: _useModelKey,
                        onChanged: busy
                            ? null
                            : (value) => setState(() => _useModelKey = value),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_submitError != null) ...[
              const SizedBox(height: WingSpacing.md),
              StudioError(_submitError!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildIncludedCapabilities(
    BuildContext context,
    CatalogSetupSnapshot? setup,
    WingTokens tokens,
  ) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    final hasAny =
        entry.skills.isNotEmpty ||
        entry.plugins.isNotEmpty ||
        entry.routines.isNotEmpty ||
        entry.toolsets.isNotEmpty ||
        entry.starters.isNotEmpty ||
        (setup?.requirements.isNotEmpty ?? false) ||
        entry.repo != null ||
        entry.docsUrl != null;
    if (!hasAny) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader('What is included'),
        if (entry.skills.isNotEmpty) ...[
          _BulletGroup(
            title: 'Skills & playbooks',
            items: [
              for (final s in entry.skills)
                s.description == null
                    ? s.displayLabel
                    : '${s.displayLabel} — ${s.description}',
            ],
          ),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (entry.plugins.isNotEmpty) ...[
          _BulletGroup(
            title: 'Plugins (reviewed before enabling)',
            items: [
              for (final p in entry.plugins)
                '${p.displayLabel}${p.required ? ' (required)' : ''}',
            ],
          ),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (entry.routines.isNotEmpty) ...[
          _BulletGroup(
            title: 'Paused routines',
            items: [
              for (final r in entry.routines)
                [
                  r.displayLabel,
                  if (r.schedule != null) r.schedule!,
                  if (r.deliver != null) '→ ${r.deliver!}',
                ].join(' · '),
            ],
          ),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (setup != null && setup.requirements.isNotEmpty) ...[
          Text(
            'Setup requirements & MCP disclosures',
            style: theme.textTheme.labelMedium?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: 4),
          for (final req in setup.requirements)
            _RequirementDisclosureTile(requirement: req),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (entry.toolsets.isNotEmpty) ...[
          Text(
            'Toolsets',
            style: theme.textTheme.labelMedium?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final t in entry.toolsets) _MetaTag(label: t)],
          ),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (entry.starters.isNotEmpty) ...[
          Text(
            'Starter prompts',
            style: theme.textTheme.labelMedium?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: 4),
          for (final starter in entry.starters)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '• ${starter.label}: ${starter.prompt}',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (entry.repo != null || entry.docsUrl != null) ...[
          Text(
            'Source',
            style: theme.textTheme.labelMedium?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: 4),
          for (final link in [
            if (entry.repo != null) ('Repository', entry.repo!),
            if (entry.docsUrl != null) ('Documentation', entry.docsUrl!),
          ])
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${link.$1}: ${link.$2}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.typography.mono.copyWith(
                      fontSize: 12,
                      color: tokens.muted,
                    ),
                  ),
                ),
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Copy ${link.$1.toLowerCase()} URL',
                    onPressed: () {
                      unawaited(Clipboard.setData(ClipboardData(text: link.$2)));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('${link.$1} URL copied.')),
                      );
                    },
                    icon: const Icon(Icons.copy_outlined, size: 18),
                  ),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

class _RequirementDisclosureTile extends StatelessWidget {
  const _RequirementDisclosureTile({required this.requirement});
  final CatalogRequirement requirement;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(WingSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                requirement.title,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              AdminStatusPill(
                label: requirement.required ? 'Required' : 'Optional',
                color: requirement.required ? tokens.warning : tokens.muted,
              ),
              if (requirement.isMcp && requirement.enabled != null)
                AdminStatusPill(
                  label: requirement.enabled!
                      ? 'Enabled on install'
                      : 'Disabled on install',
                  color: requirement.enabled! ? tokens.accent : tokens.muted,
                ),
            ],
          ),
          if (requirement.description.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              requirement.description,
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
          ],
          if (requirement.commandLine != null) ...[
            const SizedBox(height: 4),
            Text(
              'Runs: ${requirement.commandLine}',
              style: tokens.typography.mono.copyWith(
                fontSize: 11,
                color: tokens.muted,
              ),
            ),
          ],
          if (requirement.url != null) ...[
            const SizedBox(height: 3),
            Text(
              'URL: ${requirement.url}',
              style: tokens.typography.mono.copyWith(
                fontSize: 11,
                color: tokens.muted,
              ),
            ),
          ],
          if (requirement.env.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              'Env: ${requirement.env.entries.map((e) => '${e.key}=${_redactDisclosureValue(e.value)}').join(', ')}',
              style: tokens.typography.mono.copyWith(
                fontSize: 11,
                color: tokens.muted,
              ),
            ),
          ],
          if (requirement.headers.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              'Headers: ${requirement.headers.entries.map((e) => '${e.key}: ${_redactDisclosureValue(e.value)}').join(', ')}',
              style: tokens.typography.mono.copyWith(
                fontSize: 11,
                color: tokens.muted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Masks literal secret values in MCP env/header disclosures while preserving
/// `${VAR}` / `$VAR` placeholders and already-masked values.
String _redactDisclosureValue(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return trimmed;
  if (RegExp(r'^\$\{[A-Za-z_][A-Za-z0-9_]*\}$').hasMatch(trimmed) ||
      RegExp(r'^\$[A-Za-z_][A-Za-z0-9_]*$').hasMatch(trimmed) ||
      trimmed.contains('••••') ||
      trimmed == '***' ||
      trimmed == '[redacted]') {
    return trimmed;
  }
  final bearerMatch = RegExp(
    r'^(Bearer|Basic|Token)\s+(.+)$',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (bearerMatch != null) {
    final scheme = bearerMatch.group(1)!;
    final token = bearerMatch.group(2)!.trim();
    if (RegExp(r'^\$\{[A-Za-z_][A-Za-z0-9_]*\}$').hasMatch(token) ||
        RegExp(r'^\$[A-Za-z_][A-Za-z0-9_]*$').hasMatch(token)) {
      return '$scheme $token';
    }
    return '$scheme ••••';
  }
  return '••••';
}

class _AgentInstalledSetupSheet extends StatefulWidget {
  const _AgentInstalledSetupSheet({
    required this.session,
    required this.catalogId,
    required this.profileName,
    required this.onManagePlugin,
    this.entry,
    this.copy,
    this.onOpenBotChat,
    this.onOpenProfileAdministration,
    this.onOpenRoutines,
  });

  final AgentMarketplaceSession session;
  final String catalogId;
  final String profileName;
  final Future<String> Function(String profileName, CatalogPluginReport plugin)
  onManagePlugin;
  final AgentCatalogEntry? entry;
  final InstalledCatalogAgent? copy;
  final Future<void> Function(
    String connectionIdentity,
    String profileName, {
    String? initialPrompt,
  })?
  onOpenBotChat;
  final void Function(String connectionIdentity, String profileName)?
  onOpenProfileAdministration;
  final void Function(String connectionIdentity, String profileName)?
  onOpenRoutines;

  @override
  State<_AgentInstalledSetupSheet> createState() =>
      _AgentInstalledSetupSheetState();
}

class _AgentInstalledSetupSheetState extends State<_AgentInstalledSetupSheet> {
  String? _actionError;
  String? _notice;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          widget.session.loadSetup(
            catalogId: widget.catalogId,
            profileName: widget.profileName,
          ),
        );
      }
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  Future<void> _prepareAndManagePlugin(
    CatalogPluginReport plugin, {
    String? expectedToken,
  }) async {
    setState(() {
      _actionError = null;
      _notice = null;
    });
    try {
      final prepared = await widget.session.checkPlugin(
        catalogId: widget.catalogId,
        profileName: widget.profileName,
        plugin: plugin.name,
        ref: plugin.ref,
        phase: 'prepare',
        expectedToken: expectedToken,
        reloadSetupAfter: false,
      );
      if (!mounted) return;
      final outcome = await widget.onManagePlugin(
        widget.profileName,
        prepared,
      );
      if (!mounted) return;
      final verified = await widget.session.checkPlugin(
        catalogId: widget.catalogId,
        profileName: widget.profileName,
        plugin: prepared.name,
        ref: prepared.ref,
        phase: 'verify',
        outcome: outcome,
        expectedToken: expectedToken,
      );
      if (!mounted) return;
      setState(() {
        _notice = verified.needsRestart
            ? '${verified.displayName} updated — restart Hermes to finish activation.'
            : verified.isUncertain
            ? '${verified.displayName} outcome is uncertain. Refresh to recheck.'
            : verified.needsApproval
            ? '${verified.displayName} requires capability approval below.'
            : verified.ready
            ? '${verified.displayName} is ready.'
            : '${verified.displayName}: ${verified.status}.';
      });
    } on AdministrationFailure catch (err) {
      if (!mounted) return;
      setState(() => _actionError = err.message);
    } catch (err) {
      if (!mounted) return;
      setState(() => _actionError = administrationError(err));
    }
  }

  Future<void> _approvePlugin(
    CatalogPluginReport plugin, {
    String? expectedToken,
  }) async {
    if (!plugin.canApprove) return;
    setState(() {
      _actionError = null;
      _notice = null;
    });
    try {
      final updated = await widget.session.checkPlugin(
        catalogId: widget.catalogId,
        profileName: widget.profileName,
        plugin: plugin.name,
        ref: plugin.ref,
        phase: 'approve',
        expectedToken: expectedToken,
        capabilities: plugin.pendingCapabilities,
        installedRef: plugin.installedRef,
      );
      if (!mounted) return;
      setState(() {
        _notice = updated.ready
            ? '${updated.displayName} capabilities approved and ready.'
            : '${updated.displayName}: ${updated.status}.';
      });
    } on AdministrationFailure catch (err) {
      if (!mounted) return;
      setState(() => _actionError = err.message);
    } catch (err) {
      if (!mounted) return;
      setState(() => _actionError = administrationError(err));
    }
  }

  Future<void> _openUpdateReview() async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false,
      showDragHandle: false,
      builder: (_) => StudioLoadingFrame(
        child: _AgentUpdateReviewSheet(
          session: widget.session,
          catalogId: widget.catalogId,
          profileName: widget.profileName,
          onManagePlugin: widget.onManagePlugin,
          onOpenProfileAdministration: widget.onOpenProfileAdministration,
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() => _notice = result);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final state = widget.session.state;
    final busy = state.pluginBusy || state.updating;
    final loadingAny = state.setupLoading || busy;
    final latestCopy =
        state.snapshot?.copyByProfileName(widget.profileName) ?? widget.copy;
    final latestEntry =
        state.snapshot?.entryById(widget.catalogId) ?? widget.entry;
    final setup =
        state.setup?.id == widget.catalogId &&
            state.setup?.profileName == widget.profileName
        ? state.setup
        : null;
    final starters = (latestCopy?.starters.isNotEmpty ?? false)
        ? latestCopy!.starters
        : (latestEntry?.starters ?? const <AgentStarterPrompt>[]);

    return PopScope(
      canPop: !busy,
      child: StudioPageLoading(
        active: loadingAny,
        label: state.updating
            ? 'Applying catalog update'
            : state.pluginBusy
            ? 'Checking plugin dependency'
            : 'Checking agent setup',
        child: StudioFormSheet(
          header: StudioFormHeader(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  latestCopy?.title ?? latestEntry?.title ?? widget.profileName,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  [
                    widget.profileName,
                    if (latestCopy?.version != null) 'v${latestCopy!.version}',
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
              ],
            ),
          ),
          actions: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.onOpenProfileAdministration != null)
                  StudioButtonPress(
                    child: IconButton(
                      tooltip: 'Open profile administration',
                      onPressed: busy
                          ? null
                          : () {
                              Navigator.pop(context);
                              widget.onOpenProfileAdministration!(
                                widget.session.connectionIdentity,
                                widget.profileName,
                              );
                            },
                      icon: const Icon(Icons.manage_accounts_outlined),
                    ),
                  ),
                if (widget.onOpenRoutines != null)
                  StudioButtonPress(
                    child: IconButton(
                      tooltip: 'Open paused routines',
                      onPressed: busy
                          ? null
                          : () {
                              Navigator.pop(context);
                              widget.onOpenRoutines!(
                                widget.session.connectionIdentity,
                                widget.profileName,
                              );
                            },
                      icon: const Icon(Icons.event_repeat_outlined),
                    ),
                  ),
                StudioRefreshMorphButton(
                  tooltip: 'Refresh setup status',
                  onPressed: loadingAny
                      ? null
                      : () => unawaited(
                          widget.session.loadSetup(
                            catalogId: widget.catalogId,
                            profileName: widget.profileName,
                          ),
                        ),
                  icon: Icons.refresh,
                ),
                if (widget.onOpenBotChat != null)
                  StudioButtonPress(
                    child: IconButton.filled(
                      key: const ValueKey('catalog-setup-open-chat'),
                      tooltip: 'Open chat with ${widget.profileName}',
                      onPressed: busy
                          ? null
                          : () {
                              Navigator.pop(context);
                              unawaited(
                                widget.onOpenBotChat!(
                                  widget.session.connectionIdentity,
                                  widget.profileName,
                                ),
                              );
                            },
                      icon: const Icon(Icons.chat_bubble_outline),
                    ),
                  ),
                const SizedBox(width: WingSpacing.xs),
                StudioButtonPress(
                  child: IconButton(
                    key: const ValueKey('catalog-setup-close'),
                    tooltip: 'Close setup',
                    onPressed: busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ),
              ],
            ),
          ),
          children: [
            if (latestCopy?.isRecalled == true) ...[
              StudioError(
                'This catalog agent was recalled: ${latestCopy!.recalled}',
              ),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (_notice != null) ...[
              Container(
                padding: const EdgeInsets.all(WingSpacing.sm),
                decoration: BoxDecoration(
                  color: tokens.success.withValues(alpha: 0.12),
                  borderRadius: WingRadius.control,
                  border: Border.all(
                    color: tokens.success.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  _notice!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.onSurface,
                  ),
                ),
              ),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (_actionError != null) ...[
              StudioError(_actionError!),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (state.setupError != null) ...[
              StudioRetryNotice(
                message: state.setupError!,
                busy: state.setupLoading,
                tooltip: 'Retry setup check',
                onRetry: loadingAny
                    ? null
                    : () => unawaited(
                        widget.session.loadSetup(
                          catalogId: widget.catalogId,
                          profileName: widget.profileName,
                        ),
                      ),
              ),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (state.setupLoading && setup == null) ...[
              StudioSkeletonLine(
                style: theme.textTheme.titleSmall,
                widthFactor: 0.45,
              ),
              const SizedBox(height: WingSpacing.sm),
              const StudioSkeletonBar(height: 56, radius: 10),
              const SizedBox(height: WingSpacing.sm),
              const StudioSkeletonBar(height: 56, radius: 10),
            ] else if (setup != null) ...[
              if (setup.update case final plan?) ...[
                Card(
                  key: const ValueKey('catalog-update-summary-card'),
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    title: Text('Update available · v${plan.version}'),
                    subtitle: Text(
                      'v${plan.installedVersion} → v${plan.version}'
                      '${plan.canApply ? ' · Ready to review' : ' · Review candidate dependencies'}',
                    ),
                    trailing: StudioButtonPress(
                      child: IconButton.filledTonal(
                        key: const ValueKey('catalog-open-update-review'),
                        tooltip: 'Review update to v${plan.version}',
                        onPressed: loadingAny
                            ? null
                            : () => unawaited(_openUpdateReview()),
                        icon: const Icon(Icons.system_update_alt, size: 20),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
              ],
              if (setup.requirements.isNotEmpty) ...[
                _SectionHeader('Requirements & keys'),
                for (final req in setup.requirements)
                  _buildRequirementCard(context, req, busy),
                const SizedBox(height: WingSpacing.md),
              ],
              if (setup.plugins.isNotEmpty) ...[
                _SectionHeader('Installed plugins'),
                for (final plugin in setup.plugins)
                  _PluginDependencyCard(
                    keyPrefix: 'catalog-plugin',
                    plugin: plugin,
                    busy: loadingAny,
                    onPrepareAndManage: () =>
                        unawaited(_prepareAndManagePlugin(plugin)),
                    onApprove: () => unawaited(_approvePlugin(plugin)),
                    onConfigure: widget.onOpenProfileAdministration == null
                        ? null
                        : () {
                            Navigator.pop(context);
                            widget.onOpenProfileAdministration!(
                              widget.session.connectionIdentity,
                              widget.profileName,
                            );
                          },
                  ),
                const SizedBox(height: WingSpacing.md),
              ],
              if (setup.requirements.isEmpty &&
                  setup.plugins.isEmpty &&
                  setup.update == null) ...[
                Container(
                  padding: const EdgeInsets.all(WingSpacing.md),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: WingRadius.control,
                    border: Border.all(color: tokens.border),
                  ),
                  child: Text(
                    'No pending setup steps. This agent is ready to chat.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
              ],
            ],
            if (starters.isNotEmpty) ...[
              _SectionHeader('Try asking'),
              for (final starter in starters)
                Card(
                  margin: const EdgeInsets.only(bottom: WingSpacing.xs),
                  child: ListTile(
                    dense: true,
                    title: Text(starter.label),
                    subtitle: Text(
                      starter.prompt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StudioButtonPress(
                          child: IconButton(
                            tooltip: 'Copy starter prompt',
                            onPressed: () {
                              unawaited(
                                Clipboard.setData(
                                  ClipboardData(text: starter.prompt),
                                ),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Starter prompt copied.'),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_outlined, size: 18),
                          ),
                        ),
                        if (widget.onOpenBotChat != null)
                          StudioButtonPress(
                            child: IconButton(
                              key: ValueKey('catalog-starter-${starter.label}'),
                              tooltip: 'Start chat draft with ${starter.label}',
                              onPressed: busy
                                  ? null
                                  : () {
                                      Navigator.pop(context);
                                      unawaited(
                                        widget.onOpenBotChat!(
                                          widget.session.connectionIdentity,
                                          widget.profileName,
                                          initialPrompt: starter.prompt,
                                        ),
                                      );
                                    },
                              icon: const Icon(Icons.send_outlined, size: 18),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRequirementCard(
    BuildContext context,
    CatalogRequirement req,
    bool busy,
  ) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final pillColor = req.isReady
        ? tokens.success
        : req.required
        ? tokens.warning
        : tokens.muted;
    final pillLabel = req.isReady
        ? 'Ready'
        : req.needsSetup
        ? (req.required ? 'Needs setup' : 'Optional')
        : 'Check';
    return Card(
      margin: const EdgeInsets.only(bottom: WingSpacing.xs),
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        req.title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      AdminStatusPill(label: pillLabel, color: pillColor),
                      if (req.isMcp && req.enabled != null)
                        AdminStatusPill(
                          label: req.enabled! ? 'Enabled' : 'Disabled',
                          color: req.enabled! ? tokens.accent : tokens.muted,
                        ),
                    ],
                  ),
                  if (req.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      req.description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ],
                  if (req.commandLine != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Runs: ${req.commandLine}',
                      style: tokens.typography.mono.copyWith(
                        fontSize: 11,
                        color: tokens.muted,
                      ),
                    ),
                  ],
                  if (req.url != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'URL: ${req.url}',
                      style: tokens.typography.mono.copyWith(
                        fontSize: 11,
                        color: tokens.muted,
                      ),
                    ),
                  ],
                  if (req.missingEnv.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Missing: ${req.missingEnv.join(', ')}',
                      style: tokens.typography.mono.copyWith(
                        fontSize: 11,
                        color: tokens.warning,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (widget.onOpenProfileAdministration != null && !req.isReady)
              StudioButtonPress(
                child: IconButton(
                  tooltip: 'Configure ${req.title} in profile administration',
                  onPressed: busy
                      ? null
                      : () {
                          Navigator.pop(context);
                          widget.onOpenProfileAdministration!(
                            widget.session.connectionIdentity,
                            widget.profileName,
                          );
                        },
                  icon: const Icon(Icons.manage_accounts_outlined, size: 20),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Dedicated update-review form sheet with fixed [StudioFormActions] footer,
/// candidate plugin review (`expected_token`), and token-bound consent state.
class _AgentUpdateReviewSheet extends StatefulWidget {
  const _AgentUpdateReviewSheet({
    required this.session,
    required this.catalogId,
    required this.profileName,
    required this.onManagePlugin,
    this.onOpenProfileAdministration,
  });

  final AgentMarketplaceSession session;
  final String catalogId;
  final String profileName;
  final Future<String> Function(String profileName, CatalogPluginReport plugin)
  onManagePlugin;
  final void Function(String connectionIdentity, String profileName)?
  onOpenProfileAdministration;

  @override
  State<_AgentUpdateReviewSheet> createState() =>
      _AgentUpdateReviewSheetState();
}

class _AgentUpdateReviewSheetState extends State<_AgentUpdateReviewSheet> {
  String? _reviewedPlanToken;
  final Set<String> _keepRunning = {};
  bool _acceptSource = false;
  String? _actionError;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _reviewedPlanToken = widget.session.state.setup?.update?.token;
    widget.session.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    final latestToken = widget.session.state.setup?.update?.token;
    if (latestToken != _reviewedPlanToken) {
      // Clear consent whenever the reviewed plan identity changes (e.g. HTTP 409).
      _reviewedPlanToken = latestToken;
      _keepRunning.clear();
      _acceptSource = false;
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  Future<void> _prepareAndManageCandidatePlugin(
    CatalogPluginReport plugin,
    String candidateToken,
  ) async {
    setState(() {
      _actionError = null;
      _notice = null;
    });
    try {
      final prepared = await widget.session.checkPlugin(
        catalogId: widget.catalogId,
        profileName: widget.profileName,
        plugin: plugin.name,
        ref: plugin.ref,
        phase: 'prepare',
        expectedToken: candidateToken,
        reloadSetupAfter: false,
      );
      if (!mounted) return;
      final outcome = await widget.onManagePlugin(
        widget.profileName,
        prepared,
      );
      if (!mounted) return;
      final verified = await widget.session.checkPlugin(
        catalogId: widget.catalogId,
        profileName: widget.profileName,
        plugin: prepared.name,
        ref: prepared.ref,
        phase: 'verify',
        outcome: outcome,
        expectedToken: candidateToken,
      );
      if (!mounted) return;
      setState(() {
        _notice = verified.ready
            ? '${verified.displayName} is ready for update.'
            : '${verified.displayName}: ${verified.status}.';
      });
    } on AdministrationFailure catch (err) {
      if (!mounted) return;
      setState(() => _actionError = err.message);
    } catch (err) {
      if (!mounted) return;
      setState(() => _actionError = administrationError(err));
    }
  }

  Future<void> _approveCandidatePlugin(
    CatalogPluginReport plugin,
    String candidateToken,
  ) async {
    if (!plugin.canApprove) return;
    setState(() {
      _actionError = null;
      _notice = null;
    });
    try {
      final updated = await widget.session.checkPlugin(
        catalogId: widget.catalogId,
        profileName: widget.profileName,
        plugin: plugin.name,
        ref: plugin.ref,
        phase: 'approve',
        expectedToken: candidateToken,
        capabilities: plugin.pendingCapabilities,
        installedRef: plugin.installedRef,
      );
      if (!mounted) return;
      setState(() {
        _notice = updated.ready
            ? '${updated.displayName} capabilities approved.'
            : '${updated.displayName}: ${updated.status}.';
      });
    } on AdministrationFailure catch (err) {
      if (!mounted) return;
      setState(() => _actionError = err.message);
    } catch (err) {
      if (!mounted) return;
      setState(() => _actionError = administrationError(err));
    }
  }

  Future<void> _applyUpdate(CatalogUpdatePlan plan) async {
    if (plan.token != _reviewedPlanToken) return;
    setState(() {
      _actionError = null;
      _notice = null;
    });
    try {
      final result = await widget.session.applyUpdate(
        catalogId: widget.catalogId,
        profileName: widget.profileName,
        expectedToken: plan.token,
        keepRunning: _keepRunning.toList()..sort(),
        acceptSource: plan.hasSourceChange && _acceptSource,
      );
      if (!mounted) return;
      final summary = result.warnings.isEmpty
          ? 'Updated ${result.name} to v${result.version}.'
          : 'Updated ${result.name} to v${result.version}. ${result.warnings.join(' ')}';
      Navigator.pop(context, summary);
    } on AdministrationFailure catch (err) {
      if (!mounted) return;
      setState(() => _actionError = err.message);
    } catch (err) {
      if (!mounted) return;
      setState(() => _actionError = administrationError(err));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final state = widget.session.state;
    final plan =
        state.setup?.id == widget.catalogId &&
            state.setup?.profileName == widget.profileName
        ? state.setup?.update
        : null;
    final busy = state.updating || state.pluginBusy;
    final reloading = state.setupLoading;
    final canApply =
        plan != null &&
        !busy &&
        !reloading &&
        plan.canApply &&
        plan.token == _reviewedPlanToken &&
        (!plan.hasSourceChange || _acceptSource);

    return PopScope(
      canPop: !busy,
      child: StudioPageLoading(
        active: reloading || state.pluginBusy,
        label: state.pluginBusy
            ? 'Checking candidate dependency'
            : 'Refreshing update review',
        child: StudioFormSheet(
          header: StudioFormHeader(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Review update · ${widget.profileName}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (plan != null)
                  Text(
                    'v${plan.installedVersion} → v${plan.version}',
                    style: tokens.typography.mono.copyWith(
                      fontSize: 12,
                      color: tokens.muted,
                    ),
                  ),
              ],
            ),
          ),
          actions: StudioFormActions(
            cancelKey: const ValueKey('catalog-update-dismiss'),
            confirmKey: const ValueKey('catalog-update-apply'),
            onCancel: busy ? null : () => Navigator.pop(context),
            onConfirm: canApply ? () => unawaited(_applyUpdate(plan)) : null,
            confirmLabel: plan == null
                ? 'Update unavailable'
                : 'Apply update to v${plan.version}',
            confirmIcon: Icons.system_update_alt,
            busy: state.updating,
            progressLabel: 'Updating ${widget.profileName}',
          ),
          children: [
            if (_notice != null) ...[
              Container(
                padding: const EdgeInsets.all(WingSpacing.sm),
                decoration: BoxDecoration(
                  color: tokens.success.withValues(alpha: 0.12),
                  borderRadius: WingRadius.control,
                  border: Border.all(
                    color: tokens.success.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(_notice!, style: theme.textTheme.bodySmall),
              ),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (_actionError != null) ...[
              StudioError(_actionError!),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (state.setupError != null) ...[
              StudioRetryNotice(
                message: state.setupError!,
                busy: reloading,
                tooltip: 'Retry update review',
                onRetry: busy || reloading
                    ? null
                    : () => unawaited(
                        widget.session.loadSetup(
                          catalogId: widget.catalogId,
                          profileName: widget.profileName,
                        ),
                      ),
              ),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (plan == null)
              Text(
                reloading
                    ? 'Loading latest update plan…'
                    : 'No update is currently available for this profile.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.muted,
                ),
              )
            else ...[
              Row(
                children: [
                  AdminStatusPill(
                    label: plan.canApply ? 'Ready to apply' : 'Action required',
                    color: plan.canApply ? tokens.warning : tokens.danger,
                  ),
                ],
              ),
              if (plan.plugins.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.md),
                _SectionHeader('Candidate release plugins'),
                for (final plugin in plan.plugins)
                  _PluginDependencyCard(
                    keyPrefix: 'catalog-candidate-plugin',
                    plugin: plugin,
                    busy: busy || reloading,
                    onPrepareAndManage: () => unawaited(
                      _prepareAndManageCandidatePlugin(plugin, plan.token),
                    ),
                    onApprove: () => unawaited(
                      _approveCandidatePlugin(plugin, plan.token),
                    ),
                    onConfigure: widget.onOpenProfileAdministration == null
                        ? null
                        : () {
                            Navigator.pop(context);
                            widget.onOpenProfileAdministration!(
                              widget.session.connectionIdentity,
                              widget.profileName,
                            );
                          },
                  ),
              ],
              if (plan.changes.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.sm),
                _BulletGroup(title: 'Changes', items: plan.changes),
              ],
              if (plan.conflicts.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.sm),
                _BulletGroup(title: 'Local conflicts', items: plan.conflicts),
              ],
              if (plan.preserved.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.sm),
                _BulletGroup(
                  title: 'Preserved local files',
                  items: plan.preserved,
                ),
              ],
              if (plan.retired.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.sm),
                _BulletGroup(title: 'Retired files', items: plan.retired),
              ],
              if (plan.removedDependencies.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.sm),
                _BulletGroup(
                  title: 'Removed dependencies',
                  items: plan.removedDependencies,
                ),
              ],
              if (plan.requiredEnv.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.sm),
                _BulletGroup(
                  title: 'Required environment variables',
                  items: plan.requiredEnv,
                ),
              ],
              if (plan.activeRoutines.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.sm),
                _BulletGroup(
                  title: 'Active routines affected',
                  items: plan.activeRoutines,
                ),
              ],
              if (plan.routines.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.sm),
                _SectionHeader('Routine changes'),
                for (final routine in plan.routines)
                  Card(
                    margin: const EdgeInsets.only(bottom: WingSpacing.xs),
                    child: Padding(
                      padding: const EdgeInsets.all(WingSpacing.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  routine.name,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (routine.pauses && routine.canKeep)
                                CompactSwitch(
                                  key: ValueKey(
                                    'catalog-keep-routine-${routine.id}',
                                  ),
                                  value: _keepRunning.contains(routine.id),
                                  onChanged: busy || reloading
                                      ? null
                                      : (keep) => setState(() {
                                          if (keep) {
                                            _keepRunning.add(routine.id);
                                          } else {
                                            _keepRunning.remove(routine.id);
                                          }
                                        }),
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            !routine.pauses
                                ? 'Updated in place.'
                                : routine.canKeep
                                ? 'Pauses on update unless you toggle Keep running above.'
                                : 'Mandatory pause on update (re-enable in Routines after reviewing).',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                          for (final diff in routine.changedFields) ...[
                            const SizedBox(height: 3),
                            Text(
                              '• $diff',
                              style: tokens.typography.mono.copyWith(
                                fontSize: 11,
                                color: tokens.onSurface,
                              ),
                            ),
                          ],
                          if (routine.files.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              'Files: ${routine.files.join(', ')}',
                              style: tokens.typography.mono.copyWith(
                                fontSize: 11,
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
              if (plan.hasSourceChange) ...[
                const SizedBox(height: WingSpacing.sm),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(WingSpacing.sm),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Accept source change',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${plan.sourceOld ?? 'previous'} → ${plan.sourceNew}',
                                style: tokens.typography.mono.copyWith(
                                  fontSize: 11,
                                  color: tokens.warning,
                                ),
                              ),
                            ],
                          ),
                        ),
                        CompactSwitch(
                          key: const ValueKey('catalog-accept-source'),
                          value: _acceptSource,
                          onChanged: busy || reloading
                              ? null
                              : (v) => setState(() => _acceptSource = v),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _PluginDependencyCard extends StatelessWidget {
  const _PluginDependencyCard({
    required this.keyPrefix,
    required this.plugin,
    required this.busy,
    required this.onPrepareAndManage,
    required this.onApprove,
    this.onConfigure,
  });

  final String keyPrefix;
  final CatalogPluginReport plugin;
  final bool busy;
  final VoidCallback onPrepareAndManage;
  final VoidCallback onApprove;
  final VoidCallback? onConfigure;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final pillColor = plugin.isRemoved ||
            plugin.status == 'incompatible' ||
            plugin.status == 'conflict' ||
            plugin.status == 'version_conflict'
        ? tokens.danger
        : plugin.ready
        ? tokens.success
        : plugin.needsApproval || plugin.needsRestart || plugin.isUncertain
        ? tokens.warning
        : tokens.accent;
    final pillLabel = switch (plugin.status) {
      'ready' => 'Ready',
      'missing' => 'Not installed',
      'disabled' => 'Disabled',
      'needs_setup' => 'Needs config',
      'needs_consent' => 'Needs approval',
      'recalled' => 'Recalled',
      'incompatible' => 'Incompatible',
      'version_conflict' => 'Version conflict',
      'conflict' => 'Conflict',
      'not_found' => 'Not found',
      _ => plugin.status,
    };

    return Card(
      key: ValueKey('$keyPrefix-${plugin.name}'),
      margin: const EdgeInsets.only(bottom: WingSpacing.xs),
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        plugin.displayName,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      AdminStatusPill(label: pillLabel, color: pillColor),
                    ],
                  ),
                ),
                if (plugin.canPrepareInstall)
                  StudioButtonPress(
                    child: IconButton(
                      key: ValueKey('$keyPrefix-install-${plugin.name}'),
                      tooltip: 'Review and install ${plugin.displayName}',
                      onPressed: busy ? null : onPrepareAndManage,
                      icon: const Icon(Icons.download_outlined, size: 20),
                    ),
                  ),
                if (plugin.canPrepareEnable)
                  StudioButtonPress(
                    child: IconButton(
                      key: ValueKey('$keyPrefix-enable-${plugin.name}'),
                      tooltip: 'Review and enable ${plugin.displayName}',
                      onPressed: busy ? null : onPrepareAndManage,
                      icon: const Icon(Icons.power_settings_new, size: 20),
                    ),
                  ),
                if (plugin.needsConfigure && onConfigure != null)
                  StudioButtonPress(
                    child: IconButton(
                      key: ValueKey('$keyPrefix-configure-${plugin.name}'),
                      tooltip: 'Configure ${plugin.displayName}',
                      onPressed: busy ? null : onConfigure,
                      icon: const Icon(Icons.manage_accounts_outlined, size: 20),
                    ),
                  ),
                if (plugin.needsApproval)
                  StudioButtonPress(
                    child: IconButton.filled(
                      key: ValueKey('$keyPrefix-approve-${plugin.name}'),
                      tooltip: plugin.canApprove
                          ? 'Approve capabilities for ${plugin.displayName}'
                          : 'Waiting for verified plugin revision before approval',
                      onPressed: !busy && plugin.canApprove ? onApprove : null,
                      icon: const Icon(Icons.verified_user_outlined, size: 20),
                    ),
                  ),
              ],
            ),
            if (plugin.description != null) ...[
              const SizedBox(height: 4),
              Text(
                plugin.description!,
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ],
            if (plugin.needsRestart) ...[
              const SizedBox(height: 4),
              Text(
                'Hermes restart required to activate this plugin.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.warning,
                ),
              ),
            ],
            if (plugin.isUncertain) ...[
              const SizedBox(height: 4),
              Text(
                'Previous plugin action outcome was uncertain. Refresh to recheck.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.warning,
                ),
              ),
            ],
            if (plugin.removedReason != null) ...[
              const SizedBox(height: 4),
              Text(
                plugin.removedReason!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.danger,
                ),
              ),
            ],
            if (plugin.needsApproval) ...[
              const SizedBox(height: WingSpacing.xs),
              Text(
                'Requested capabilities:',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.warning,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              for (final cap in plugin.pendingCapabilities)
                Text(
                  '• $cap${plugin.pendingCapabilityDescriptions[cap] != null ? ' — ${plugin.pendingCapabilityDescriptions[cap]}' : ''}',
                  style: theme.textTheme.bodySmall,
                ),
            ],
            if (plugin.missingEnv.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Missing env: ${plugin.missingEnv.join(', ')}',
                style: tokens.typography.mono.copyWith(
                  fontSize: 11,
                  color: tokens.warning,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: WingSpacing.xs),
    child: Text(
      title,
      style: Theme.of(
        context,
      ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
}

class _BulletGroup extends StatelessWidget {
  const _BulletGroup({required this.title, required this.items});
  final String title;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.labelMedium?.copyWith(color: tokens.muted),
        ),
        const SizedBox(height: 2),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text('• $item', style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}
