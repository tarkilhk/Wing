import 'package:flutter/material.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import '../../models/profile_plugins.dart';
import '../../services/profile_plugins_session.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import 'admin_plugin_detail_page.dart';
import 'admin_widgets.dart';

enum _PluginsTab {
  installed('Installed'),
  market('Market');

  const _PluginsTab(this.label);
  final String label;
}

enum _InstalledFilter {
  all('All'),
  custom('Custom'),
  enabled('Enabled'),
  updates('Updates'),
  bundled('Bundled');

  const _InstalledFilter(this.label);
  final String label;
}

String _compactDescription(String text) =>
    text.replaceAll(RegExp(r'\s+'), ' ').trim();

class AdminPluginsPage extends StatefulWidget {
  const AdminPluginsPage({
    super.key,
    required this.createSession,
    this.onOpenWingCompanion,
    this.onRunTerminalAction,
  });

  final ProfilePluginsSession Function() createSession;
  final VoidCallback? onOpenWingCompanion;
  final ValueChanged<PluginTerminalAction>? onRunTerminalAction;

  @override
  State<AdminPluginsPage> createState() => _AdminPluginsPageState();
}

class _AdminPluginsPageState extends State<AdminPluginsPage> {
  late final _session = widget.createSession();
  final _installedSearchController = TextEditingController();
  final _marketSearchController = TextEditingController();
  _PluginsTab _tab = _PluginsTab.installed;
  _InstalledFilter _installedFilter = _InstalledFilter.all;
  String _installedQuery = '';
  String _marketQuery = '';
  bool? _bundledExpanded;
  int _bundledVisibleLimit = 20;

  @override
  void initState() {
    super.initState();
    _session.refresh();
    _session.loadAutoUpdate();
  }

  @override
  void dispose() {
    _installedSearchController.dispose();
    _marketSearchController.dispose();
    _session.dispose();
    super.dispose();
  }

  void _selectTab(_PluginsTab next) {
    if (_tab == next) return;
    setState(() => _tab = next);
    if (next == _PluginsTab.market) {
      _session.loadCatalog();
    }
  }

  Future<void> _choose(ProfilePlugin row, bool enabled) async {
    await _session.toggle(row, enabled);
    if (!mounted) {
      return;
    }
    final state = _session.state;
    if (state.error == null && state.acknowledgement?.restartRequired == true) {
      adminMessage(
        context,
        'Plugin change saved. Restart Hermes to apply it to running handlers.',
      );
    }
  }

  Future<void> _openDetail(ProfilePlugin row) async {
    await adminPush<void>(
      context,
      (_) => AdminPluginDetailPage(
        session: _session,
        pluginKey: row.key,
        onOpenWingCompanion: widget.onOpenWingCompanion,
        onRunTerminalAction: widget.onRunTerminalAction,
      ),
    );
  }

  Future<void> _inspectAndInstallCatalogEntry(PluginCatalogEntry entry) async {
    final inspected = await _session.inspectSource(catalogName: entry.name);
    if (!mounted || inspected == null) return;
    final confirmed = await _showInspectDialog(
      title: entry.displayTitle,
      repo: entry.repo,
      inspected: inspected,
      knownIssues: entry.knownIssues,
      requiresEnv: entry.requiresEnv,
    );
    if (!mounted || !confirmed) return;
    final outcome = await _session.installPlugin(
      catalogName: entry.name,
      inspectedSha: inspected.sha,
      enable: true,
    );
    if (!mounted || outcome == null) return;
    _handleInstallOutcome(outcome, catalogName: entry.name);
  }

  Future<void> _promptGitUrlInstall() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => StudioDialog(
          title: const Text('Install plugin from Git URL'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Hermes inspects the repository commit before installing its agent half.',
              ),
              const SizedBox(height: WingSpacing.md),
              viewportSelection(
                TextField(
                  key: const ValueKey('plugin-git-url-field'),
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Repository URL or owner/repo',
                    hintText: 'https://github.com/owner/repo',
                  ),
                  onChanged: (_) => setDialogState(() {}),
                  selectionWidthStyle: .tight,
                ),
              ),
            ],
          ),
          actions: [
            StudioFormActions(
              onCancel: () => Navigator.pop(context),
              onConfirm: controller.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, controller.text.trim()),
              cancelLabel: 'Cancel',
              confirmLabel: 'Inspect repository',
              confirmIcon: Icons.search,
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (!mounted || url == null || url.isEmpty) return;

    final inspected = await _session.inspectSource(repo: url);
    if (!mounted || inspected == null) return;
    final confirmed = await _showInspectDialog(
      title: inspected.agentName ?? url,
      repo: url,
      inspected: inspected,
    );
    if (!mounted || !confirmed) return;
    final outcome = await _session.installPlugin(
      repo: url,
      inspectedSha: inspected.sha,
      enable: true,
    );
    if (!mounted || outcome == null) return;
    _handleInstallOutcome(outcome);
  }

  Future<bool> _showInspectDialog({
    required String title,
    required String repo,
    required PluginInspectResult inspected,
    List<String> knownIssues = const [],
    List<String> requiresEnv = const [],
  }) async {
    final canInstall = inspected.ok && inspected.agent;
    return await showDialog<bool>(
          context: context,
          builder: (context) => StudioDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (repo.isNotEmpty) ...[
                  Text('Repository', style: Theme.of(context).textTheme.labelMedium),
                  const SizedBox(height: 2),
                  viewportSelection(
                    SelectableText(
                      repo,
                      style: WingTokens.of(context).typography.mono,
                      selectionWidthStyle: .tight,
                    ),
                  ),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (inspected.sha != null && inspected.sha!.isNotEmpty) ...[
                  Text(
                    'Inspected commit',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 2),
                  viewportSelection(
                    SelectableText(
                      inspected.sha!,
                      style: WingTokens.of(context).typography.mono,
                      selectionWidthStyle: .tight,
                    ),
                  ),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (!inspected.ok)
                  AdminNotice.error(
                    inspected.error ?? 'Could not inspect this plugin source.',
                  )
                else ...[
                  Text(
                    inspected.agent
                        ? 'Agent plugin half: ready to install${inspected.agentName != null ? ' (${inspected.agentName})' : ''}.'
                        : 'No agent plugin half was found in this source. Nothing can be installed on Android.',
                  ),
                  if (inspected.desktop) ...[
                    const SizedBox(height: WingSpacing.xs),
                    Text(
                      'Desktop UI half (${inspected.desktopName ?? 'desktop'}) is skipped on Android — agent half only.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  if (inspected.insecure) ...[
                    const SizedBox(height: WingSpacing.sm),
                    const AdminNotice.error(
                      'This repository uses an insecure URL scheme.',
                    ),
                  ],
                  if (inspected.warnings.isNotEmpty) ...[
                    const SizedBox(height: WingSpacing.sm),
                    for (final warning in inspected.warnings)
                      Padding(
                        padding: const EdgeInsets.only(bottom: WingSpacing.xs),
                        child: Text('• $warning'),
                      ),
                  ],
                  if (requiresEnv.isNotEmpty) ...[
                    const SizedBox(height: WingSpacing.sm),
                    Text(
                      'Required environment variables: ${requiresEnv.join(', ')}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  if (knownIssues.isNotEmpty) ...[
                    const SizedBox(height: WingSpacing.sm),
                    for (final issue in knownIssues)
                      Padding(
                        padding: const EdgeInsets.only(bottom: WingSpacing.xs),
                        child: Text(
                          'Known issue: $issue',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                  ],
                ],
              ],
            ),
            actions: [
              if (canInstall)
                StudioFormActions(
                  onCancel: () => Navigator.pop(context, false),
                  onConfirm: () => Navigator.pop(context, true),
                  cancelLabel: 'Cancel install',
                  confirmLabel: 'Install plugin',
                  confirmIcon: Icons.download_outlined,
                )
              else
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close),
                  ),
                ),
            ],
          ),
        ) ??
        false;
  }

  void _handleInstallOutcome(
    PluginInstallOutcome outcome, {
    String? catalogName,
  }) {
    final notes = <String>[
      'Installed ${outcome.pluginName}.',
      if (outcome.missingEnv.isNotEmpty)
        'Missing .env keys: ${outcome.missingEnv.join(', ')}.',
      if (outcome.activation?.needsRestart == true)
        'Restart Hermes to finish activation.',
    ];
    adminMessage(context, notes.join(' '));
    final installed = _session.state.rows
        .where(
          (row) =>
              row.name == outcome.pluginName ||
              row.key == outcome.pluginName ||
              (catalogName != null && row.catalogName == catalogName),
        )
        .firstOrNull;
    if (installed != null) {
      _openDetail(installed);
    }
  }

  @override
  Widget build(BuildContext context) => AdminPage(
    title: 'Agent plugins',
    scope: _session.scopeLabel,
    child: ReadRecovery(
      shouldRetry: () => _session.canRecover,
      retry: _session.refresh,
      child: ListenableBuilder(
        listenable: _session,
        builder: (context, _) {
          final state = _session.state;
          final loadingActive =
              state.busy || (_tab == _PluginsTab.market && state.catalogLoading);
          final loadingLabel = switch (state.phase) {
            ProfilePluginsPhase.updating => 'Updating installed plugins',
            ProfilePluginsPhase.saving => 'Saving plugin setting',
            ProfilePluginsPhase.inspecting => 'Inspecting plugin source',
            ProfilePluginsPhase.installing => 'Installing plugin',
            ProfilePluginsPhase.removing => 'Removing plugin',
            ProfilePluginsPhase.loading => 'Refreshing plugins',
            ProfilePluginsPhase.idle => 'Loading plugin market',
          };
          return StudioPageLoading(
            active: loadingActive,
            label: loadingLabel,
            child: _tab == _PluginsTab.installed
                ? _buildInstalledTab(context, state)
                : _buildMarketTab(context, state),
          );
        },
      ),
    ),
  );

  Widget _buildTabSelector(ProfilePluginsState state) => Wrap(
    spacing: WingSpacing.sm,
    runSpacing: WingSpacing.xs,
    children: [
      for (final tab in _PluginsTab.values)
        StudioButtonPress(
          child: ChoiceChip(
            showCheckmark: false,
            label: Text(
              tab == _PluginsTab.installed && state.hasObservation
                  ? '${tab.label} (${state.rows.length})'
                  : tab.label,
            ),
            selected: _tab == tab,
            onSelected: (_) => _selectTab(tab),
          ),
        ),
    ],
  );

  Widget _buildTopBar(ProfilePluginsState state, List<Widget> actions) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: WingSpacing.sm,
    runSpacing: WingSpacing.xs,
    children: [
      _buildTabSelector(state),
      Row(mainAxisSize: MainAxisSize.min, children: actions),
    ],
  );

  List<ProfilePlugin> _filterInstalled(
    List<ProfilePlugin> rows,
    _InstalledFilter filter,
  ) {
    final needle = _installedQuery.trim().toLowerCase();
    return [
      for (final row in rows)
        if (_matchesFilter(row, filter) &&
            (needle.isEmpty ||
                row.name.toLowerCase().contains(needle) ||
                row.key.toLowerCase().contains(needle) ||
                row.description.toLowerCase().contains(needle)))
          row,
    ];
  }

  bool _matchesFilter(ProfilePlugin row, _InstalledFilter filter) =>
      switch (filter) {
        _InstalledFilter.all => true,
        _InstalledFilter.custom => row.isUserInstall,
        _InstalledFilter.enabled => row.enabled,
        _InstalledFilter.updates => row.updateAvailable == true,
        _InstalledFilter.bundled => !row.isUserInstall,
      };

  Widget _buildSectionHeader(
    BuildContext context, {
    required String title,
    required String trailing,
  }) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: WingSpacing.md, bottom: WingSpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(color: muted),
              ),
            ),
          ),
          Text(
            trailing,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ],
      ),
    );
  }

  Widget _buildBundledHeader(
    BuildContext context, {
    required int count,
    required int enabledCount,
    required bool expanded,
  }) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: WingSpacing.sm),
      child: StudioButtonPress(
        child: InkWell(
          key: const ValueKey('plugins-bundled-toggle'),
          borderRadius: WingRadius.control,
          onTap: () => setState(() => _bundledExpanded = !expanded),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WingSpacing.xs,
                vertical: WingSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Bundled with Hermes ($count)',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: muted,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    '$enabledCount on',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                  const SizedBox(width: WingSpacing.xs),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: muted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInstalledTab(BuildContext context, ProfilePluginsState state) {
    final autoUpdate = state.autoUpdate;
    final rows = state.rows;
    final customCount = rows.where((r) => r.isUserInstall).length;
    final bundledCount = rows.length - customCount;
    final enabledCount = rows.where((r) => r.enabled).length;
    final updatesCount = rows.where((r) => r.updateAvailable == true).length;

    final availableFilters = <_InstalledFilter>[
      _InstalledFilter.all,
      if (customCount > 0) _InstalledFilter.custom,
      _InstalledFilter.enabled,
      if (updatesCount > 0) _InstalledFilter.updates,
      if (bundledCount > 0) _InstalledFilter.bundled,
    ];
    final activeFilter = availableFilters.contains(_installedFilter)
        ? _installedFilter
        : _InstalledFilter.all;

    final filtered = _filterInstalled(rows, activeFilter);
    final customRows = filtered.where((r) => r.isUserInstall).toList();
    final bundledRows = filtered.where((r) => !r.isUserInstall).toList();
    final searching =
        _installedQuery.trim().isNotEmpty ||
        activeFilter != _InstalledFilter.all;
    final bundledExpanded =
        searching || (_bundledExpanded ?? (bundledRows.length <= 8));
    final visibleBundled = !bundledExpanded
        ? const <ProfilePlugin>[]
        : (searching || bundledRows.length <= _bundledVisibleLimit)
        ? bundledRows
        : bundledRows.take(_bundledVisibleLimit).toList();
    final remainingBundled = bundledRows.length - visibleBundled.length;

    final hasUtilityRows =
        widget.onOpenWingCompanion != null || autoUpdate != null;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildTopBar(state, [
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Install plugin from Git URL',
              onPressed: state.busy ? null : _promptGitUrlInstall,
              icon: const Icon(Icons.add),
            ),
          ),
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Update installed plugins',
              onPressed: state.canUpdate ? _session.updateInstalled : null,
              icon: const Icon(Icons.system_update_alt),
            ),
          ),
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Refresh plugins',
              onPressed: state.canRefresh ? _session.refresh : null,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ]),
        const SizedBox(height: WingSpacing.sm),
        if (state.error != null) AdminNotice.error(state.error!),
        if (state.maintenance case final result?)
          _MaintenanceResults(
            result: result,
            state: state,
            onDismiss: state.busy ? null : _session.clearMaintenance,
            onOpenPlugin: _openDetail,
            onOpenWingCompanion: widget.onOpenWingCompanion,
            onReviewUpdate: (plugin) => runInteractivePluginUpdate(
              context: context,
              session: _session,
              plugin: plugin,
            ),
            onRunTerminalAction: widget.onRunTerminalAction == null
                ? null
                : (action) => confirmAndRunPluginTerminalAction(
                    context: context,
                    action: action,
                    profileName: _session.profileName,
                    onApprove: widget.onRunTerminalAction!,
                  ),
          ),
        if (rows.isNotEmpty) ...[
          viewportSelection(
            TextField(
              key: const ValueKey('plugin-installed-search'),
              controller: _installedSearchController,
              decoration: InputDecoration(
                labelText: 'Search ${rows.length} installed plugins',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _installedQuery.isEmpty
                    ? null
                    : StudioButtonPress(
                        child: IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _installedSearchController.clear();
                            setState(() => _installedQuery = '');
                          },
                          icon: const Icon(Icons.close),
                        ),
                      ),
              ),
              onChanged: (value) => setState(() => _installedQuery = value),
              selectionWidthStyle: .tight,
            ),
          ),
          const SizedBox(height: WingSpacing.sm),
          Wrap(
            spacing: WingSpacing.xs,
            runSpacing: WingSpacing.xs,
            children: [
              for (final filter in availableFilters)
                StudioButtonPress(
                  child: ChoiceChip(
                    key: ValueKey('plugins-filter-${filter.name}'),
                    showCheckmark: false,
                    label: Text(
                      '${filter.label} (${switch (filter) {
                        _InstalledFilter.all => rows.length,
                        _InstalledFilter.custom => customCount,
                        _InstalledFilter.enabled => enabledCount,
                        _InstalledFilter.updates => updatesCount,
                        _InstalledFilter.bundled => bundledCount,
                      }})',
                    ),
                    selected: activeFilter == filter,
                    onSelected: (_) =>
                        setState(() => _installedFilter = filter),
                  ),
                ),
            ],
          ),
        ],
        if (state.verified && rows.isEmpty) ...[
          const AdminNotice('No agent plugins installed in this profile yet.'),
          AdminGroup(
            children: [
              AdminRow(
                title: 'Browse plugin Market',
                subtitle: 'Search curated plugins and install them here',
                icon: Icons.storefront_outlined,
                onTap: () => _selectTab(_PluginsTab.market),
              ),
              AdminRow(
                title: 'Install from Git URL',
                subtitle: 'Inspect a repository URL or owner/repo',
                icon: Icons.add,
                onTap: state.busy ? null : _promptGitUrlInstall,
              ),
            ],
          ),
        ],
        if (rows.isNotEmpty && filtered.isEmpty) ...[
          const SizedBox(height: WingSpacing.sm),
          const AdminNotice('No installed plugins match this filter.'),
        ],
        if (customRows.isNotEmpty) ...[
          _buildSectionHeader(
            context,
            title: 'Installed by you',
            trailing: '${customRows.length}',
          ),
          AdminGroup(
            children: [
              for (final row in customRows)
                _buildPluginRow(context, row, state),
            ],
          ),
        ],
        if (hasUtilityRows && !searching) ...[
          const SizedBox(height: WingSpacing.md),
          AdminGroup(
            children: [
              if (widget.onOpenWingCompanion case final openCompanion?)
                AdminRow(
                  title: 'Wing companion plugin',
                  subtitle:
                      'Manage Wing releases and interactive cards across profiles',
                  icon: Icons.auto_awesome_outlined,
                  onTap: openCompanion,
                ),
              if (autoUpdate != null)
                CompactSwitchListTile(
                  key: const ValueKey('plugins-auto-update-switch'),
                  title: const Text('Auto-apply plugin updates'),
                  subtitle: Text(
                    autoUpdate.checkHours != null
                        ? 'Checks every ${autoUpdate.checkHours!.toStringAsFixed(autoUpdate.checkHours! == autoUpdate.checkHours!.roundToDouble() ? 0 : 1)}h · pinned & review-required skipped'
                        : 'Applies safe updates · pinned & review-required skipped',
                  ),
                  value: autoUpdate.autoApply,
                  onChanged: state.busy
                      ? null
                      : (value) => _session.setAutoUpdate(value),
                ),
            ],
          ),
        ],
        if (bundledRows.isNotEmpty) ...[
          _buildBundledHeader(
            context,
            count: bundledRows.length,
            enabledCount: bundledRows.where((r) => r.enabled).length,
            expanded: bundledExpanded,
          ),
          if (bundledExpanded)
            AdminGroup(
              children: [
                for (final row in visibleBundled)
                  _buildPluginRow(context, row, state),
                if (remainingBundled > 0)
                  StudioButtonPress(
                    child: InkWell(
                      key: const ValueKey('plugins-bundled-show-more'),
                      onTap: () => setState(() => _bundledVisibleLimit += 20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: WingSpacing.lg,
                              vertical: WingSpacing.sm,
                            ),
                            child: Text(
                              'Show more ($remainingBundled remaining)',
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                  ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ],
    );
  }

  Widget _buildPluginRow(
    BuildContext context,
    ProfilePlugin row,
    ProfilePluginsState state,
  ) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final summary = _compactDescription(row.description);
    final updateTarget = row.catalogVersion ?? row.updateTarget;
    final metaParts = <String>[
      if (row.version.isNotEmpty) 'v${row.version}',
      if (row.hasSettings)
        '${row.settingsSchema.length} ${row.settingsSchema.length == 1 ? 'setting' : 'settings'}',
    ];
    return StudioButtonPress(
      child: ListTile(
        key: ValueKey('plugin-row-${row.key}'),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.xs,
        ),
        title: Wrap(
          spacing: WingSpacing.sm,
          runSpacing: WingSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              row.name,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (row.updateAvailable == true)
              _CatalogChip(
                label: updateTarget == null || updateTarget.isEmpty
                    ? 'Update'
                    : 'Update $updateTarget',
                color: tokens.warning,
              ),
            if (row.pinnedSha case final pin? when pin.isNotEmpty)
              _CatalogChip(label: 'Pinned', color: tokens.muted),
          ],
        ),
        subtitle: (summary.isEmpty && metaParts.isEmpty)
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (summary.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (metaParts.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      metaParts.join(' · '),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ],
                ],
              ),
        onTap: () => _openDetail(row),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CompactSwitch(
              key: ValueKey('plugin-toggle-${row.key}'),
              semanticLabel: 'Enable ${row.name}',
              value: row.enabled,
              onChanged: state.canToggle
                  ? (value) => _choose(row, value)
                  : null,
            ),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildMarketTab(BuildContext context, ProfilePluginsState state) {
    final entries = _session.searchCatalog(_marketQuery);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTopBar(state, [
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Install plugin from Git URL',
                    onPressed: state.busy ? null : _promptGitUrlInstall,
                    icon: const Icon(Icons.add),
                  ),
                ),
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Refresh catalog',
                    onPressed: state.catalogLoading
                        ? null
                        : () => _session.loadCatalog(forceRefresh: true),
                    icon: const Icon(Icons.refresh),
                  ),
                ),
              ]),
              const SizedBox(height: WingSpacing.sm),
              viewportSelection(
                TextField(
                  key: const ValueKey('plugin-market-search'),
                  controller: _marketSearchController,
                  decoration: InputDecoration(
                    labelText: state.catalogLoaded
                        ? 'Search ${state.catalog.length} plugins'
                        : 'Search plugin market',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _marketQuery.isEmpty
                        ? null
                        : StudioButtonPress(
                            child: IconButton(
                              tooltip: 'Clear search',
                              onPressed: () {
                                _marketSearchController.clear();
                                setState(() => _marketQuery = '');
                              },
                              icon: const Icon(Icons.close),
                            ),
                          ),
                  ),
                  onChanged: (value) => setState(() => _marketQuery = value),
                  selectionWidthStyle: .tight,
                ),
              ),
              if (state.error != null) AdminNotice.error(state.error!),
              if (state.catalogError != null)
                AdminNotice.error(
                  state.catalogError!,
                  retry: state.catalogLoading
                      ? null
                      : () => _session.loadCatalog(forceRefresh: true),
                ),
            ],
          ),
        ),
        Expanded(
          child: state.catalogLoaded && entries.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: AdminNotice(
                    state.catalog.isEmpty
                        ? 'No catalog plugins are available.'
                        : 'No catalog plugins match this search.',
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  itemCount: entries.length,
                  itemBuilder: (context, index) => _CatalogEntryCard(
                    entry: entries[index],
                    enabled: !state.busy,
                    onTap: () => _inspectAndInstallCatalogEntry(entries[index]),
                  ),
                ),
        ),
      ],
    );
  }
}

class _CatalogEntryCard extends StatelessWidget {
  const _CatalogEntryCard({
    required this.entry,
    required this.enabled,
    required this.onTap,
  });

  final PluginCatalogEntry entry;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: WingSpacing.sm),
      child: Card(
        key: ValueKey('catalog-entry-${entry.name}'),
        margin: EdgeInsets.zero,
        child: StudioButtonPress(
          child: ListTile(
            title: Wrap(
              spacing: WingSpacing.sm,
              runSpacing: WingSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  entry.displayTitle,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                _CatalogChip(label: entry.tier, color: tokens.muted),
                if (entry.installed)
                  _CatalogChip(
                    label: entry.updateAvailable ? 'Update available' : 'Installed',
                    color: entry.updateAvailable
                        ? tokens.warning
                        : tokens.success,
                  ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (entry.description.isNotEmpty) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Text(
                    _compactDescription(entry.description),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const SizedBox(height: WingSpacing.xs),
                Text(
                  [
                    if (entry.version.isNotEmpty) 'v${entry.version}',
                    if (entry.shortSha.isNotEmpty) entry.shortSha,
                    if (entry.platforms.isNotEmpty) entry.platforms.join(', '),
                  ].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: enabled ? onTap : null,
          ),
        ),
      ),
    );
  }
}

class _CatalogChip extends StatelessWidget {
  const _CatalogChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: WingRadius.control,
      border: Border.all(color: color.withValues(alpha: 0.35)),
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _MaintenanceResults extends StatelessWidget {
  const _MaintenanceResults({
    required this.result,
    required this.state,
    required this.onDismiss,
    required this.onOpenPlugin,
    required this.onReviewUpdate,
    this.onOpenWingCompanion,
    this.onRunTerminalAction,
  });

  final PluginMaintenanceResult result;
  final ProfilePluginsState state;
  final VoidCallback? onDismiss;
  final ValueChanged<ProfilePlugin> onOpenPlugin;
  final ValueChanged<ProfilePlugin> onReviewUpdate;
  final VoidCallback? onOpenWingCompanion;
  final ValueChanged<PluginTerminalAction>? onRunTerminalAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final hasRows = result.results.isNotEmpty || result.skipped.isNotEmpty;

    Color statusColor(PluginUpdateStatus status) => switch (status) {
      PluginUpdateStatus.updated => tokens.success,
      PluginUpdateStatus.current => tokens.muted,
      PluginUpdateStatus.needsReview => tokens.warning,
      PluginUpdateStatus.failed => theme.colorScheme.error,
    };

    VoidCallback? tapHandlerFor(ProfilePlugin? matched, {bool skipped = false}) {
      if (matched == null) return null;
      if (skipped && matched.isWingCompanion && onOpenWingCompanion != null) {
        return onOpenWingCompanion;
      }
      return () => onOpenPlugin(matched);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '${result.updated} updated · ${result.alreadyCurrent} already current',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                key: const ValueKey('plugins-maintenance-dismiss'),
                tooltip: 'Dismiss update results',
                onPressed: onDismiss,
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
        if (hasRows)
          AdminGroup(
            children: [
              for (final row in result.results)
                Builder(
                  builder: (context) {
                    final matched = state.pluginByKeyOrName(row.name);
                    final canReviewDirectly =
                        row.status == PluginUpdateStatus.needsReview &&
                        matched != null &&
                        matched.isUserInstall;
                    final terminalAction =
                        row.status == PluginUpdateStatus.failed &&
                            onRunTerminalAction != null
                        ? PluginTerminalAction.tryExtract(
                            pluginName: row.name,
                            message: row.detail,
                          )
                        : null;
                    final onTap = tapHandlerFor(matched);
                    return StudioButtonPress(
                      child: ListTile(
                        key: ValueKey('maintenance-result-${row.name}'),
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.md,
                          vertical: WingSpacing.xs,
                        ),
                        title: Wrap(
                          spacing: WingSpacing.sm,
                          runSpacing: WingSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              row.name,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            _CatalogChip(
                              label: row.status.label,
                              color: statusColor(row.status),
                            ),
                          ],
                        ),
                        subtitle: row.detail.isEmpty
                            ? null
                            : Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  row.detail,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                        onTap: onTap,
                        trailing: canReviewDirectly
                            ? StudioButtonPress(
                                child: IconButton(
                                  key: ValueKey(
                                    'maintenance-review-${row.name}',
                                  ),
                                  tooltip: 'Review and update ${row.name}',
                                  onPressed: state.canToggle
                                      ? () => onReviewUpdate(matched)
                                      : null,
                                  icon: const Icon(Icons.system_update_alt),
                                ),
                              )
                            : terminalAction != null
                            ? StudioButtonPress(
                                child: IconButton(
                                  key: ValueKey(
                                    'maintenance-terminal-${row.name}',
                                  ),
                                  tooltip:
                                      'Approve and run update for ${row.name} in Hermes',
                                  onPressed: state.busy
                                      ? null
                                      : () => onRunTerminalAction!(
                                          terminalAction,
                                        ),
                                  icon: const Icon(Icons.terminal),
                                ),
                              )
                            : onTap != null
                            ? Icon(
                                Icons.chevron_right,
                                color: tokens.muted,
                              )
                            : null,
                      ),
                    );
                  },
                ),
              for (final row in result.skipped)
                Builder(
                  builder: (context) {
                    final matched = state.pluginByKeyOrName(row.name);
                    final onTap = tapHandlerFor(matched, skipped: true);
                    final adoptAction = onRunTerminalAction == null
                        ? null
                        : PluginTerminalAction.tryAdoptSkipped(
                            pluginKey: matched?.key ?? row.name,
                            pluginName: matched?.name ?? row.name,
                            reason: row.reason,
                          );
                    return StudioButtonPress(
                      child: ListTile(
                        key: ValueKey('maintenance-skipped-${row.name}'),
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.md,
                          vertical: WingSpacing.xs,
                        ),
                        title: Text(
                          row.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          'Skipped · ${row.reason}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                        onTap: onTap,
                        trailing: adoptAction != null
                            ? StudioButtonPress(
                                child: IconButton(
                                  key: ValueKey(
                                    'maintenance-adopt-${row.name}',
                                  ),
                                  tooltip:
                                      'Approve and adopt ${row.name} in Hermes',
                                  onPressed: state.busy
                                      ? null
                                      : () => onRunTerminalAction!(adoptAction),
                                  icon: const Icon(Icons.terminal),
                                ),
                              )
                            : onTap != null
                            ? Icon(
                                Icons.chevron_right,
                                color: tokens.muted,
                              )
                            : null,
                      ),
                    );
                  },
                ),
            ],
          ),
        if (result.needsReview)
          const AdminNotice(
            'Tap a plugin or its update icon to review widened capabilities or security scan findings.',
          ),
        if (result.updated > 0)
          const AdminNotice(
            'Updated plugins were reloaded. New Python tools apply to new sessions.',
          ),
        const SizedBox(height: WingSpacing.xs),
      ],
    );
  }
}
