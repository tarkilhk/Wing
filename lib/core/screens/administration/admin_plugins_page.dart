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

class AdminPluginsPage extends StatefulWidget {
  const AdminPluginsPage({
    super.key,
    required this.createSession,
    this.onOpenWingCompanion,
  });

  final ProfilePluginsSession Function() createSession;
  final VoidCallback? onOpenWingCompanion;

  @override
  State<AdminPluginsPage> createState() => _AdminPluginsPageState();
}

class _AdminPluginsPageState extends State<AdminPluginsPage> {
  late final _session = widget.createSession();
  final _marketSearchController = TextEditingController();
  _PluginsTab _tab = _PluginsTab.installed;
  String _marketQuery = '';

  @override
  void initState() {
    super.initState();
    _session.refresh();
    _session.loadAutoUpdate();
  }

  @override
  void dispose() {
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

  Widget _buildInstalledTab(BuildContext context, ProfilePluginsState state) {
    final autoUpdate = state.autoUpdate;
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
        if (state.maintenance == null && state.rows.isNotEmpty)
          const AdminNotice(
            'Held installs stay unchanged. Updates needing review are skipped.',
          ),
        if (state.maintenance case final result?)
          _MaintenanceResults(result: result),
        if (state.verified && state.rows.isEmpty) ...[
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
        if (state.rows.isNotEmpty)
          AdminGroup(
            children: [
              for (final row in state.rows) _buildPluginRow(context, row, state),
            ],
          ),
        if (autoUpdate != null) ...[
          const SizedBox(height: WingSpacing.md),
          AdminGroup(
            children: [
              CompactSwitchListTile(
                key: const ValueKey('plugins-auto-update-switch'),
                title: const Text('Auto-apply plugin updates'),
                subtitle: Text(
                  autoUpdate.checkHours != null
                      ? 'Checks every ${autoUpdate.checkHours!.toStringAsFixed(autoUpdate.checkHours! == autoUpdate.checkHours!.roundToDouble() ? 0 : 1)}h for unattended updates'
                      : 'Automatically apply safe plugin updates',
                ),
                value: autoUpdate.autoApply,
                onChanged: state.busy
                    ? null
                    : (value) => _session.setAutoUpdate(value),
              ),
            ],
          ),
        ],
        if (widget.onOpenWingCompanion case final openCompanion?) ...[
          const SizedBox(height: WingSpacing.md),
          AdminGroup(
            children: [
              AdminRow(
                title: 'Wing companion plugin',
                subtitle:
                    'Install or update Wing releases and interactive cards across profiles',
                icon: Icons.auto_awesome_outlined,
                onTap: openCompanion,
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
    final subtitleLines = <String>[
      '${row.source} · ${row.status.label}',
      if (row.version.isNotEmpty) 'Version ${row.version}',
      if (row.updateAvailable == true)
        'Update available${(row.catalogVersion ?? row.updateTarget) == null ? '' : ': ${row.catalogVersion ?? row.updateTarget}'}',
      if (row.pinnedSha case final pin? when pin.isNotEmpty) 'Pinned to $pin',
      if (row.hasSettings)
        '${row.settingsSchema.length} ${row.settingsSchema.length == 1 ? 'setting' : 'settings'}',
      if (row.description.isNotEmpty) row.description,
    ];
    return StudioButtonPress(
      child: ListTile(
        key: ValueKey('plugin-row-${row.key}'),
        title: Text(row.name),
        subtitle: Text(subtitleLines.join('\n')),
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
                    entry.description,
                    maxLines: 3,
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
  const _MaintenanceResults({required this.result});
  final PluginMaintenanceResult result;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        liveRegion: true,
        child: AdminNotice(
          '${result.updated} updated · ${result.alreadyCurrent} already current',
        ),
      ),
      AdminGroup(
        children: [
          for (final row in result.results)
            ListTile(
              title: Text(row.name),
              subtitle: Text(
                [
                  row.status.label,
                  if (row.detail.isNotEmpty) row.detail,
                ].join('\n'),
              ),
            ),
          for (final row in result.skipped)
            ListTile(
              title: Text(row.name),
              subtitle: Text('Skipped · ${row.reason}'),
            ),
        ],
      ),
      if (result.needsReview)
        const AdminNotice(
          'Open a plugin to review widened capabilities or security scan findings.',
        ),
      if (result.updated > 0)
        const AdminNotice(
          'Updated plugins were reloaded. New Python tools apply to new sessions.',
        ),
    ],
  );
}
