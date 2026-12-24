import 'dart:async';

import 'package:flutter/material.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import '../../models/hermes_profile.dart';
import '../../models/plugin_multi_profile_deploy.dart';
import '../../models/profile_plugins.dart';
import '../../models/wing_plugin.dart';
import '../../services/plugin_multi_profile_deploy_session.dart';
import '../../services/profile_plugins_session.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_operation_banner.dart';
import 'admin_plugin_deploy_page.dart';
import 'admin_plugin_detail_page.dart';
import 'admin_plugin_skills_page.dart';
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
    this.initialMarketTab = false,
    this.initialCustomFilter = false,
    this.initialMarketQuery = '',
    this.autoOpenMarketIfWingMissing = false,
    this.openCardsChat,
    this.onRunPluginCommand,
    this.onRunTerminalAction,
  });

  final ProfilePluginsSession Function() createSession;
  final bool initialMarketTab;
  final bool initialCustomFilter;
  final String initialMarketQuery;
  final bool autoOpenMarketIfWingMissing;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;
  final void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand;
  final ValueChanged<PluginTerminalAction>? onRunTerminalAction;

  @override
  State<AdminPluginsPage> createState() => _AdminPluginsPageState();
}

class _AdminPluginsPageState extends State<AdminPluginsPage> {
  late final _session = widget.createSession();
  final _installedSearchController = TextEditingController();
  late final _marketSearchController = TextEditingController(
    text: widget.initialMarketQuery,
  );
  late _PluginsTab _tab =
      widget.initialMarketTab ? _PluginsTab.market : _PluginsTab.installed;
  late _InstalledFilter _installedFilter = widget.initialCustomFilter
      ? _InstalledFilter.custom
      : _InstalledFilter.all;
  String _installedQuery = '';
  late String _marketQuery = widget.initialMarketQuery;
  bool _userChangedTab = false;
  bool _resolvedAutoLanding = false;
  bool? _bundledExpanded;
  int _bundledVisibleLimit = 20;
  final StudioOperationController _operation = StudioOperationController();

  @override
  void initState() {
    super.initState();
    if (widget.autoOpenMarketIfWingMissing) {
      _session.addListener(_handleAutoLanding);
    }
    _session.refresh();
    _session.loadAutoUpdate();
    if (widget.initialMarketTab) {
      _session.loadCatalog();
    }
  }

  void _handleAutoLanding() {
    if (!mounted || _resolvedAutoLanding || _userChangedTab) return;
    final state = _session.state;
    if (!state.hasObservation || state.busy) return;
    _resolvedAutoLanding = true;
    _session.removeListener(_handleAutoLanding);
    if (state.error != null || _tab != _PluginsTab.installed) return;
    final hasWing = state.rows.any((row) => row.isWingCompanion);
    if (!hasWing) {
      setState(() => _tab = _PluginsTab.market);
      _session.loadCatalog();
    }
  }

  Future<void> _refreshAll() async {
    if (!_operation.isPending) {
      _operation.clear();
    }
    final refreshFuture = _session.refresh();
    final autoUpdateFuture = _session.state.autoUpdate == null
        ? _session.loadAutoUpdate()
        : null;
    await refreshFuture;
    if (autoUpdateFuture != null) {
      await autoUpdateFuture;
    }
  }

  @override
  void dispose() {
    _operation.dispose();
    _session.removeListener(_handleAutoLanding);
    _installedSearchController.dispose();
    _marketSearchController.dispose();
    _session.dispose();
    super.dispose();
  }

  void _selectTab(_PluginsTab next) {
    _userChangedTab = true;
    if (_tab == next) return;
    if (!_operation.isPending) {
      _operation.clear();
    }
    setState(() => _tab = next);
    if (next == _PluginsTab.market) {
      _session.loadCatalog();
    }
  }

  Future<void> _choose(ProfilePlugin row, bool enabled) async {
    if (!_operation.isPending) {
      _operation.clear();
    }
    await _session.toggle(row, enabled);
    if (!mounted) {
      return;
    }
    if (!enabled) {
      final refusal = _session.state.remoteProfileRefusal;
      if (refusal != null) {
        await confirmForceDisablePlugin(
          context: context,
          session: _session,
          plugin: row,
          refusal: refusal,
        );
        if (!mounted) {
          return;
        }
      }
    }
    final state = _session.state;
    if (state.error == null && state.acknowledgement?.restartRequired == true) {
      adminMessage(
        context,
        'Plugin change saved. Restart Hermes to apply it to running handlers.',
      );
    }
  }

  ValueChanged<PluginTerminalAction>? _terminalActionHandler(
    ProfilePluginsSession session,
  ) {
    final runCommand = widget.onRunPluginCommand;
    if (runCommand != null) {
      return (action) => runCommand(
        session.profileScope,
        action.promptForProfile(session.profileName),
      );
    }
    return widget.onRunTerminalAction;
  }

  Future<void> _updateInstalled() async {
    if (!_session.state.canUpdate || _operation.isPending) return;
    _operation.start(
      title: 'Updating installed plugins…',
      detail: 'Checking and updating plugins on Hermes',
      semanticsLabel: 'Updating installed plugins',
    );
    await _session.updateInstalled();
    if (!mounted) return;
    final state = _session.state;
    if (state.error != null) {
      _operation.clear();
      return;
    }
    final result = state.maintenance;
    if (result == null) {
      _operation.clear();
      return;
    }
    final failedCount = result.results
        .where((row) => row.status == PluginUpdateStatus.failed)
        .length;
    final reviewCount = result.results
        .where((row) => row.status == PluginUpdateStatus.needsReview)
        .length;
    final hasMaintenanceRows =
        result.results.isNotEmpty || result.skipped.isNotEmpty;
    if (result.updated > 0) {
      final title = result.updated == 1
          ? 'Updated 1 plugin'
          : 'Updated ${result.updated} plugins';
      _operation.succeed(
        title: title,
        detail: hasMaintenanceRows
            ? null
            : 'Updated plugins were reloaded on Hermes.',
        semanticsLabel: title,
      );
    } else if (reviewCount > 0 || failedCount > 0) {
      _operation.succeed(
        title: reviewCount > 0
            ? 'Updates need review'
            : 'Plugin update check finished',
        semanticsLabel: 'Plugin update check finished',
      );
    } else {
      _operation.succeed(
        title: 'All plugins up to date',
        detail: hasMaintenanceRows
            ? null
            : result.alreadyCurrent > 0
            ? 'Checked ${result.alreadyCurrent} ${result.alreadyCurrent == 1 ? 'plugin' : 'plugins'}.'
            : 'No updates were available.',
        semanticsLabel: 'All plugins up to date',
      );
    }
  }

  Future<void> _reviewPluginUpdate(ProfilePlugin plugin) async {
    if (!_session.state.canToggle || _operation.isPending) return;
    _operation.start(
      title: 'Updating ${plugin.name}…',
      detail: 'Checking source and applying update',
      semanticsLabel: 'Updating ${plugin.name}',
    );
    final outcome = await runInteractivePluginUpdate(
      context: context,
      session: _session,
      plugin: plugin,
      showCompletionSnackbar: false,
      onPhaseChanged: (phase) {
        if (!mounted) return;
        switch (phase) {
          case PluginUpdateActivityPhase.updating:
            _operation.start(
              title: 'Updating ${plugin.name}…',
              detail: 'Checking source and applying update',
              semanticsLabel: 'Updating ${plugin.name}',
            );
          case PluginUpdateActivityPhase.awaitingReview:
            _operation.pause(
              title: 'Review required',
              detail: 'Waiting for your confirmation',
              semanticsLabel: 'Waiting for update confirmation',
            );
          case PluginUpdateActivityPhase.applyingApproved:
            _operation.start(
              title: 'Applying update…',
              detail: 'Running approved update on Hermes',
              semanticsLabel: 'Applying update for ${plugin.name}',
            );
        }
      },
    );
    if (!mounted) return;
    final failed = _session.state.error != null;
    if (outcome == null ||
        failed ||
        (outcome.kind != PluginSingleUpdateKind.updated &&
            outcome.kind != PluginSingleUpdateKind.unchanged)) {
      _operation.clear();
      return;
    }
    if (outcome.kind == PluginSingleUpdateKind.unchanged) {
      _operation.succeed(
        title: 'Already up to date',
        detail: '${outcome.name} is already current.',
        semanticsLabel: '${outcome.name} is already up to date',
      );
      return;
    }
    final refreshed = _session.state.pluginByKey(plugin.key);
    final resolvedVersion = refreshed?.version ?? plugin.version;
    final activation = outcome.activation;
    final detail =
        activation != null &&
            activation.dashboardApiFailed.isNotEmpty &&
            !activation.restartRequired
        ? 'Dashboard API failed to reload (${activation.dashboardApiFailed.join(', ')}); the previous version keeps serving.'
        : activation?.needsRestart == true
        ? 'Restart Hermes to finish applying this update.'
        : activation != null && activation.liveSummaryLines.isNotEmpty
        ? activation.liveSummaryLines.join(' ')
        : 'Updated plugin is active on Hermes.';
    _operation.succeed(
      title: resolvedVersion.isNotEmpty
          ? 'Updated ${outcome.name} to v$resolvedVersion'
          : 'Updated ${outcome.name}',
      detail: detail,
      semanticsLabel: 'Updated ${outcome.name}',
    );
  }

  Future<void> _openDetail(ProfilePlugin row) async {
    final baseProfile = _session.profileName;
    final baseSession = _session;
    final openCardsChat = widget.openCardsChat;
    final onRunPluginCommand = widget.onRunPluginCommand;
    final onRunTerminalAction = widget.onRunTerminalAction;
    await adminPushFollowingProfile<void>(
      context,
      baseProfile,
      (_, selectedProfile) => selectedProfile == baseProfile
          ? AdminPluginDetailPage(
              session: baseSession,
              pluginKey: row.key,
              openCardsChat: openCardsChat,
              onRunPluginCommand: onRunPluginCommand,
              onRunTerminalAction: onRunTerminalAction,
              onInstallWing: (ctx, session) => runWingInstallWorkflow(
                context: ctx,
                session: session,
                replaceCurrentRoute: true,
                openCardsChat: openCardsChat,
                onRunPluginCommand: onRunPluginCommand,
                onRunTerminalAction: onRunTerminalAction,
              ),
            )
          : AdminPluginDetailPage.forProfile(
              createSession: () => baseSession.forProfileName(selectedProfile),
              pluginKey: row.key,
              openCardsChat: openCardsChat,
              onRunPluginCommand: onRunPluginCommand,
              onRunTerminalAction: onRunTerminalAction,
              onInstallWing: (ctx, session) => runWingInstallWorkflow(
                context: ctx,
                session: session,
                replaceCurrentRoute: true,
                openCardsChat: openCardsChat,
                onRunPluginCommand: onRunPluginCommand,
                onRunTerminalAction: onRunTerminalAction,
              ),
            ),
    );
  }

  Future<void> _inspectAndInstallCatalogEntry(PluginCatalogEntry entry) async {
    if (entry.name == 'wing') {
      final existing = _session.state.pluginByKeyOrName('wing');
      if (existing != null) {
        await _openDetail(existing);
        return;
      }
      await runWingInstallWorkflow(
        context: context,
        session: _session,
        catalogEntry: entry,
        operation: _operation,
        openCardsChat: widget.openCardsChat,
        onRunPluginCommand: widget.onRunPluginCommand,
        onRunTerminalAction: widget.onRunTerminalAction,
      );
      return;
    }
    _operation.start(
      title: 'Inspecting ${entry.displayTitle}…',
      detail: 'Reading plugin repository on Hermes',
      semanticsLabel: 'Inspecting ${entry.displayTitle}',
    );
    PluginInspectResult? inspected;
    try {
      inspected = await _session.inspectSource(catalogName: entry.name);
    } finally {
      if (mounted) _operation.clear();
    }
    if (!mounted || inspected == null) return;
    final choice = await _showPluginInspectDialog(
      context,
      title: entry.displayTitle,
      repo: entry.repo,
      inspected: inspected,
      knownIssues: entry.knownIssues,
      requiresEnv: entry.requiresEnv,
    );
    if (!mounted || choice == _InspectInstallChoice.cancel) return;
    await _openMultiProfileDeploy(
      PluginDeployTarget(
        displayName: inspected.agentName ?? entry.displayTitle,
        pluginKey: entry.name,
        catalogName: entry.name,
        repo: entry.repo.isNotEmpty ? entry.repo : null,
        inspectedSha: inspected.sha,
      ),
      initialSelection: choice == _InspectInstallChoice.allProfiles
          ? PluginMultiProfileInitialSelection.all
          : PluginMultiProfileInitialSelection.currentProfile,
      capabilityConsent: inspected.capabilityConsent,
      inspectedCapabilities: inspected.capabilities,
    );
  }

  Future<void> _openMultiProfileDeploy(
    PluginDeployTarget target, {
    PluginMultiProfileInitialSelection initialSelection =
        PluginMultiProfileInitialSelection.currentProfile,
    Map<String, String>? capabilityConsent,
    PluginCapabilityDisclosure? inspectedCapabilities,
  }) async {
    await adminPush<void>(
      context,
      (_) => AdminPluginDeployPage(
        createSession: () => PluginMultiProfileDeploySession.fromProfileSession(
          _session,
          target,
          capabilityConsent: capabilityConsent,
          inspectedCapabilities: inspectedCapabilities,
        ),
        initialSelection: initialSelection,
        openCardsChat: widget.openCardsChat,
      ),
    );
  }

  Future<void> _promptGitUrlInstall() async {
    final url = await showDialog<String>(
      context: context,
      builder: (context) => const _GitUrlInstallDialog(),
    );
    if (!mounted || url == null || url.isEmpty) return;

    _operation.start(
      title: 'Inspecting repository…',
      detail: 'Reading plugin repository on Hermes',
      semanticsLabel: 'Inspecting plugin repository',
    );
    PluginInspectResult? inspected;
    try {
      inspected = await _session.inspectSource(repo: url);
    } finally {
      if (mounted) _operation.clear();
    }
    if (!mounted || inspected == null) return;
    final choice = await _showPluginInspectDialog(
      context,
      title: inspected.agentName ?? url,
      repo: url,
      inspected: inspected,
    );
    if (!mounted || choice == _InspectInstallChoice.cancel) return;
    await _openMultiProfileDeploy(
      PluginDeployTarget(
        displayName: inspected.agentName ?? url,
        pluginKey: inspected.agentName ?? url,
        repo: url,
        inspectedSha: inspected.sha,
      ),
      initialSelection: choice == _InspectInstallChoice.allProfiles
          ? PluginMultiProfileInitialSelection.all
          : PluginMultiProfileInitialSelection.currentProfile,
      capabilityConsent: inspected.capabilityConsent,
      inspectedCapabilities: inspected.capabilities,
    );
  }

  @override
  Widget build(BuildContext context) => AdminPage(
    title: 'Agent plugins',
    scope: _session.scopeLabel,
    child: ReadRecovery(
      shouldRetry: () => _session.canRecover,
      retry: _refreshAll,
      child: ListenableBuilder(
        listenable: _session,
        builder: (context, _) {
          final state = _session.state;
          final loadingActive =
              (state.busy &&
                  !(state.phase == ProfilePluginsPhase.installing &&
                      state.activeInstall != null)) ||
              (_tab == _PluginsTab.installed && state.autoUpdateLoading) ||
              (_tab == _PluginsTab.market && state.catalogLoading);
          final loadingLabel = switch (state.phase) {
            ProfilePluginsPhase.updating => 'Updating installed plugins',
            ProfilePluginsPhase.saving => 'Saving plugin setting',
            ProfilePluginsPhase.inspecting => 'Inspecting plugin source',
            ProfilePluginsPhase.installing => 'Installing plugin',
            ProfilePluginsPhase.removing => 'Removing plugin',
            ProfilePluginsPhase.loading => 'Refreshing plugins',
            ProfilePluginsPhase.idle => _tab == _PluginsTab.market
                ? 'Loading plugin market'
                : 'Refreshing plugins',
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
            key: ValueKey('plugins-tab-${tab.name}'),
            showCheckmark: false,
            label: Text(tab.label),
            selected: _tab == tab,
            onSelected: (_) => _selectTab(tab),
          ),
        ),
    ],
  );

  Widget _buildTopBar(ProfilePluginsState state, List<Widget> actions) => Wrap(
    key: const ValueKey('plugins-top-bar'),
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

  Widget _buildAutoUpdateRow(
    BuildContext context,
    ProfilePluginsState state,
  ) {
    final autoUpdate = state.autoUpdate;
    final pending =
        autoUpdate == null && (state.autoUpdateLoading || !state.autoUpdateLoaded);
    final subtitleText = autoUpdate == null
        ? null
        : autoUpdate.checkHours != null
        ? 'Checks every ${autoUpdate.checkHours!.toStringAsFixed(autoUpdate.checkHours! == autoUpdate.checkHours!.roundToDouble() ? 0 : 1)}h · pinned & review-required skipped'
        : 'Applies safe updates · pinned & review-required skipped';
    return CompactSwitchListTile(
      key: const ValueKey('plugins-auto-update-switch'),
      title: const Text('Auto-apply plugin updates'),
      subtitle: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          // Reserve the full two-line subtitle height from frame 1 so the row
          // never shifts when auto_update resolves or is unavailable.
          const Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: ExcludeSemantics(
              child: Text(
                'Applies safe updates · pinned & review-required skipped',
              ),
            ),
          ),
          if (subtitleText != null)
            Text(subtitleText)
          else if (pending)
            const StudioSkeletonBar(
              key: ValueKey('plugins-auto-update-placeholder'),
              height: 12,
              widthFactor: 0.72,
            )
          else
            const Text('Auto-update setting unavailable'),
        ],
      ),
      value: autoUpdate?.autoApply ?? false,
      onChanged: autoUpdate == null || state.busy
          ? null
          : (value) => _session.setAutoUpdate(value),
    );
  }

  Widget _buildInstalledTab(BuildContext context, ProfilePluginsState state) {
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
    final displayedFilters = state.hasObservation
        ? availableFilters
        : _InstalledFilter.values;
    final activeFilter = displayedFilters.contains(_installedFilter)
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

    return StudioRefresh(
      available: state.hasObservation,
      enabled: state.canRefresh,
      label: 'Refreshing plugins',
      onRefresh: _refreshAll,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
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
                onPressed: state.canUpdate && !_operation.isPending
                    ? _updateInstalled
                    : null,
                icon: const Icon(Icons.system_update_alt),
              ),
            ),
          ]),
        const SizedBox(height: WingSpacing.sm),
        StudioOperationBanner.controlled(
          controller: _operation,
          padding: const EdgeInsets.only(bottom: WingSpacing.sm),
        ),
        if (state.activeInstall case final activeInstall?) ...[
          _ActiveInstallBanner(install: activeInstall),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (state.hasObservation && state.error != null)
          AdminNotice.error(state.error!),
        if (state.maintenance case final result?)
          _MaintenanceResults(
            result: result,
            state: state,
            onDismiss: state.busy ? null : _session.clearMaintenance,
            onOpenPlugin: _openDetail,
            onReviewUpdate: _reviewPluginUpdate,
            onRunTerminalAction: _terminalActionHandler(_session) == null
                ? null
                : (action) => confirmAndRunPluginTerminalAction(
                    context: context,
                    action: action,
                    profileName: _session.profileName,
                    onApprove: _terminalActionHandler(_session)!,
                  ),
          ),
        AdminGroup(
          key: const ValueKey('plugins-utility-group'),
          children: [_buildAutoUpdateRow(context, state)],
        ),
        const SizedBox(height: WingSpacing.md),
        viewportSelection(
          TextField(
            key: const ValueKey('plugin-installed-search'),
            controller: _installedSearchController,
            decoration: InputDecoration(
              labelText: state.hasObservation && rows.isNotEmpty
                  ? 'Search ${rows.length} installed plugins'
                  : 'Search installed plugins',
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
        SingleChildScrollView(
          key: const ValueKey('plugins-filter-bar'),
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < displayedFilters.length; i++) ...[
                if (i > 0) const SizedBox(width: WingSpacing.xs),
                StudioButtonPress(
                  child: ChoiceChip(
                    key: ValueKey('plugins-filter-${displayedFilters[i].name}'),
                    showCheckmark: false,
                    disabledColor: WingTokens.of(context).raised,
                    side: BorderSide(color: WingTokens.of(context).border),
                    label: Text(
                      state.hasObservation
                          ? '${displayedFilters[i].label} (${switch (displayedFilters[i]) {
                              _InstalledFilter.all => rows.length,
                              _InstalledFilter.custom => customCount,
                              _InstalledFilter.enabled => enabledCount,
                              _InstalledFilter.updates => updatesCount,
                              _InstalledFilter.bundled => bundledCount,
                            }})'
                          : displayedFilters[i].label,
                    ),
                    selected: activeFilter == displayedFilters[i],
                    onSelected: state.hasObservation
                        ? (_) => setState(
                            () => _installedFilter = displayedFilters[i],
                          )
                        : null,
                  ),
                ),
              ],
            ],
          ),
        ),
        KeyedSubtree(
          key: const ValueKey('plugins-list-slot'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!state.hasObservation && state.busy)
                const _InstalledPluginsSkeleton()
              else if (!state.hasObservation && state.error != null)
                AdminNotice.error(
                  state.error!,
                  retry: state.canRefresh ? _refreshAll : null,
                )
              else if (state.verified && rows.isEmpty) ...[
                const AdminNotice(
                  'No agent plugins installed in this profile yet.',
                ),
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
              ] else ...[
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
                              onTap: () =>
                                  setState(() => _bundledVisibleLimit += 20),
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
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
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
            ],
          ),
        ),
      ],
      ),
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
    final updateTarget = row.displayUpdateTarget;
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
            if (row.isWingCompanion && row.isUserInstall)
              _CatalogChip(
                label: row.wingChannel.label,
                color: switch (row.wingChannel) {
                  WingPluginChannel.pinned => tokens.warning,
                  WingPluginChannel.githubMain => tokens.accent,
                  WingPluginChannel.catalog => tokens.muted,
                },
              )
            else if (row.pinnedSha case final pin? when pin.isNotEmpty)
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
              ]),
              const SizedBox(height: WingSpacing.sm),
              StudioOperationBanner.controlled(
                controller: _operation,
                padding: const EdgeInsets.only(bottom: WingSpacing.sm),
              ),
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
              if (state.catalogLoaded && state.catalogError != null)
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
          key: const ValueKey('plugins-market-list-slot'),
          child: !state.catalogLoaded && state.catalogLoading
              ? const _MarketCatalogSkeleton()
              : StudioRefresh(
                  available: state.catalogLoaded,
                  enabled: !state.catalogLoading,
                  label: 'Refreshing catalog',
                  onRefresh: () => _session.loadCatalog(forceRefresh: true),
                  child: !state.catalogLoaded && state.catalogError != null
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(16),
                          children: [
                            AdminNotice.error(
                              state.catalogError!,
                              retry: () =>
                                  _session.loadCatalog(forceRefresh: true),
                            ),
                          ],
                        )
                      : state.catalogLoaded && entries.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(16),
                          children: [
                            AdminNotice(
                              state.catalog.isEmpty
                                  ? 'No catalog plugins are available.'
                                  : 'No catalog plugins match this search.',
                            ),
                          ],
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                          itemCount: entries.length,
                          itemBuilder: (context, index) => _CatalogEntryCard(
                            entry: entries[index],
                            enabled: !state.busy,
                            onTap: () =>
                                _inspectAndInstallCatalogEntry(entries[index]),
                          ),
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
    this.onRunTerminalAction,
  });

  final PluginMaintenanceResult result;
  final ProfilePluginsState state;
  final VoidCallback? onDismiss;
  final ValueChanged<ProfilePlugin> onOpenPlugin;
  final ValueChanged<ProfilePlugin> onReviewUpdate;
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

class _InstalledPluginsSkeleton extends StatelessWidget {
  const _InstalledPluginsSkeleton();

  static const _titleFactors = [0.34, 0.56, 0.42, 0.48];
  static const _summaryFactors = [0.88, 0.78, 0.92, 0.82];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExcludeSemantics(
      child: Column(
        key: const ValueKey('plugins-list-placeholder'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(
              top: WingSpacing.md,
              bottom: WingSpacing.xs,
            ),
            child: Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                Visibility(
                  visible: false,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: Text(
                    'Installed by you',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                const Row(
                  children: [
                    Expanded(
                      child: StudioSkeletonBar(height: 12, widthFactor: 0.34),
                    ),
                    StudioSkeletonBar(height: 12, width: 20),
                  ],
                ),
              ],
            ),
          ),
          AdminGroup(
            children: [
              for (var i = 0; i < _titleFactors.length; i++)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: WingSpacing.md,
                    vertical: WingSpacing.xs,
                  ),
                  title: StudioSkeletonBar(
                    height: 15,
                    widthFactor: _titleFactors[i],
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 6),
                      StudioSkeletonBar(
                        height: 12,
                        widthFactor: _summaryFactors[i],
                      ),
                      const SizedBox(height: 6),
                      const StudioSkeletonBar(height: 10, widthFactor: 0.24),
                    ],
                  ),
                  trailing: const SizedBox(
                    width: 68,
                    height: 48,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        StudioSkeletonBar(height: 22, width: 38, radius: 11),
                        SizedBox(width: 10),
                        StudioSkeletonBar(height: 14, width: 10, radius: 3),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MarketCatalogSkeleton extends StatelessWidget {
  const _MarketCatalogSkeleton();

  static const _titleFactors = [0.46, 0.38, 0.54, 0.42, 0.50];

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ListView.builder(
      key: const ValueKey('plugins-market-placeholder'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      itemCount: _titleFactors.length,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: WingSpacing.sm),
        child: Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            title: StudioSkeletonBar(
              height: 15,
              widthFactor: _titleFactors[index],
            ),
            subtitle: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: WingSpacing.sm),
                StudioSkeletonBar(height: 12, widthFactor: 0.86),
                SizedBox(height: 6),
                StudioSkeletonBar(height: 11, widthFactor: 0.45),
              ],
            ),
            trailing: const StudioSkeletonBar(
              height: 14,
              width: 10,
              radius: 3,
            ),
          ),
        ),
      ),
    ),
  );
}

class _GitUrlInstallDialog extends StatefulWidget {
  const _GitUrlInstallDialog();

  @override
  State<_GitUrlInstallDialog> createState() => _GitUrlInstallDialogState();
}

class _GitUrlInstallDialogState extends State<_GitUrlInstallDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StudioDialog(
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
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Repository URL or owner/repo',
              hintText: 'https://github.com/owner/repo',
            ),
            onChanged: (_) => setState(() {}),
            selectionWidthStyle: .tight,
          ),
        ),
      ],
    ),
    actions: [
      StudioFormActions(
        onCancel: () => Navigator.pop(context),
        onConfirm: _controller.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _controller.text.trim()),
        cancelLabel: 'Cancel',
        confirmLabel: 'Inspect repository',
        confirmIcon: Icons.search,
      ),
    ],
  );
}

class _ActiveInstallBanner extends StatelessWidget {
  const _ActiveInstallBanner({required this.install});

  final ActivePluginInstall install;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('plugins-active-install-banner'),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.accent),
      ),
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.accent.withValues(alpha: 0.14),
                borderRadius: WingRadius.control,
              ),
              child: SizedBox.square(
                dimension: 36,
                child: Center(
                  child: StudioWorkingIndicator(
                    label: 'Installing ${install.displayName}',
                    color: tokens.accent,
                    size: 18,
                  ),
                ),
              ),
            ),
            const SizedBox(width: WingSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Installing ${install.displayName}…',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    install.cautionAccepted
                        ? 'Caution override accepted · running on Hermes'
                        : 'Installing and activating on Hermes',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Immediate destination opened the moment the user confirms installing a
/// plugin from Market or a Git URL. Keeps unmistakable live feedback visible
/// for the entire Hermes install (including caution scan review + force retry),
/// then transitions seamlessly into skill selection when the plugin bundles
/// multiple skills.
class AdminPluginInstallPage extends StatefulWidget {
  const AdminPluginInstallPage({
    super.key,
    required this.session,
    required this.displayName,
    required this.sourceLabel,
    this.catalogName,
    this.repo,
    this.inspectedSha,
    this.capabilityConsent,
    this.openCardsChat,
    this.onRunPluginCommand,
    this.onRunTerminalAction,
  });

  final ProfilePluginsSession session;
  final String displayName;
  final String sourceLabel;
  final String? catalogName;
  final String? repo;
  final String? inspectedSha;
  final Map<String, String>? capabilityConsent;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;
  final void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand;
  final ValueChanged<PluginTerminalAction>? onRunTerminalAction;

  @override
  State<AdminPluginInstallPage> createState() => _AdminPluginInstallPageState();
}

enum _InstallScreenPhase { installing, awaitingCaution, error, pickSkills }

class _AdminPluginInstallPageState extends State<AdminPluginInstallPage> {
  _InstallScreenPhase _phase = _InstallScreenPhase.installing;
  bool _cautionAccepted = false;
  String? _error;
  late DateTime _startedAt = DateTime.now();
  Timer? _clockTimer;
  int _elapsedSeconds = 0;

  ProfilePlugin? _installedPlugin;
  PluginInstallOutcome? _installOutcome;
  List<PluginBundledSkill>? _bundledSkills;
  bool _loadingSkills = false;
  String? _skillsLoadError;

  String get _shortSha {
    final sha = widget.inspectedSha ?? '';
    return sha.length > 7 ? sha.substring(0, 7) : sha;
  }

  @override
  void initState() {
    super.initState();
    _startClock();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_runInstall(force: false));
      }
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  void _startClock() {
    _startedAt = DateTime.now();
    _elapsedSeconds = 0;
    _clockTimer?.cancel();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _phase != _InstallScreenPhase.installing) return;
      final next = DateTime.now().difference(_startedAt).inSeconds;
      if (next != _elapsedSeconds) {
        setState(() => _elapsedSeconds = next);
      }
    });
  }

  String _formatElapsed(int seconds) {
    final mins = seconds ~/ 60;
    final secs = (seconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Future<void> _runInstall({required bool force}) async {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      _phase = _InstallScreenPhase.installing;
      _cautionAccepted = force;
      _error = null;
    });
    _startClock();

    final outcome = await widget.session.installPlugin(
      catalogName: widget.catalogName,
      repo: widget.repo,
      displayName: widget.displayName,
      inspectedSha: widget.inspectedSha,
      capabilityConsent: widget.capabilityConsent,
      enable: true,
      force: force,
    );
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;

    if (outcome == null) {
      _clockTimer?.cancel();
      setState(() {
        _phase = _InstallScreenPhase.error;
        _error =
            widget.session.state.error ??
            'Could not install ${widget.displayName}.';
      });
      return;
    }

    if (outcome.isScanBlocked) {
      _clockTimer?.cancel();
      if (force) {
        setState(() {
          _phase = _InstallScreenPhase.error;
          _error =
              outcome.error ??
              'Hermes blocked installation of ${outcome.pluginName}.';
        });
        return;
      }
      setState(() => _phase = _InstallScreenPhase.awaitingCaution);
      final approved = await showPluginScanBlockedDialog(
        context,
        pluginName: outcome.pluginName,
        scanVerdict: outcome.scanVerdict,
        scanFindings: outcome.scanFindings,
        canForceScan: outcome.canForceScan,
        isInstall: true,
        fallbackDetail: outcome.error,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!approved) {
        Navigator.pop(context);
        return;
      }
      await _runInstall(force: true);
      return;
    }

    _clockTimer?.cancel();
    final installed = widget.session.state.rows
        .where(
          (row) =>
              row.name == outcome.pluginName ||
              row.key == outcome.pluginName ||
              (widget.catalogName != null &&
                  row.catalogName == widget.catalogName),
        )
        .firstOrNull;
    final liveSkills = outcome.activation?.liveSkills ?? const [];
    final shouldPickSkills =
        installed != null && (liveSkills.length > 1 || installed.portable);

    if (shouldPickSkills) {
      setState(() {
        _installedPlugin = installed;
        _installOutcome = outcome;
        _phase = _InstallScreenPhase.pickSkills;
        _loadingSkills = true;
        _skillsLoadError = null;
      });
      await _loadSkillsForPicker(installed, outcome.activation);
      return;
    }

    _finishToDetail(outcome, installed);
  }

  Future<void> _loadSkillsForPicker(
    ProfilePlugin plugin,
    PluginActivationReceipt? activation,
  ) async {
    try {
      final skills = await widget.session.loadBundledSkills(
        plugin,
        activation: activation,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (skills.isEmpty) {
        _finishToDetail(_installOutcome!, plugin);
        return;
      }
      setState(() {
        _bundledSkills = skills;
        _loadingSkills = false;
        _skillsLoadError = null;
      });
    } catch (error) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _loadingSkills = false;
        _skillsLoadError = 'Could not load bundled skills: $error';
      });
    }
  }

  void _finishToDetail(
    PluginInstallOutcome outcome,
    ProfilePlugin? installed, {
    String? customNotice,
  }) {
    final notes = <String>[
      customNotice ?? 'Installed ${outcome.pluginName}.',
      if (outcome.missingEnv.isNotEmpty)
        'Missing .env keys: ${outcome.missingEnv.join(', ')}.',
      if (outcome.activation?.needsRestart == true)
        'Restart Hermes to finish activation.',
    ];
    adminMessage(context, notes.join(' '));
    if (installed != null) {
      final baseProfile = widget.session.profileName;
      final baseSession = widget.session;
      final openCardsChat = widget.openCardsChat;
      final onRunPluginCommand = widget.onRunPluginCommand;
      final onRunTerminalAction = widget.onRunTerminalAction;
      adminPushReplacementFollowingProfile<void, void>(
        context,
        baseProfile,
        (_, selectedProfile) => selectedProfile == baseProfile
            ? AdminPluginDetailPage(
                session: baseSession,
                pluginKey: installed.key,
                openCardsChat: openCardsChat,
                onRunPluginCommand: onRunPluginCommand,
                onRunTerminalAction: onRunTerminalAction,
                onInstallWing: (ctx, session) => runWingInstallWorkflow(
                  context: ctx,
                  session: session,
                  replaceCurrentRoute: true,
                  openCardsChat: openCardsChat,
                  onRunPluginCommand: onRunPluginCommand,
                  onRunTerminalAction: onRunTerminalAction,
                ),
              )
            : AdminPluginDetailPage.forProfile(
                createSession: () =>
                    baseSession.forProfileName(selectedProfile),
                pluginKey: installed.key,
                openCardsChat: openCardsChat,
                onRunPluginCommand: onRunPluginCommand,
                onRunTerminalAction: onRunTerminalAction,
                onInstallWing: (ctx, session) => runWingInstallWorkflow(
                  context: ctx,
                  session: session,
                  replaceCurrentRoute: true,
                  openCardsChat: openCardsChat,
                  onRunPluginCommand: onRunPluginCommand,
                  onRunTerminalAction: onRunTerminalAction,
                ),
              ),
      );
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);

    if (_phase == _InstallScreenPhase.pickSkills && _installedPlugin != null) {
      final plugin = _installedPlugin!;
      final outcome = _installOutcome!;
      return PluginSkillsScaffold(
        session: widget.session,
        plugin: plugin,
        skills: _bundledSkills,
        loading: _loadingSkills,
        error: _skillsLoadError,
        postInstall: true,
        onRetryLoad: () => _loadSkillsForPicker(plugin, outcome.activation),
        onSkipOrCancel: () => _finishToDetail(
          outcome,
          plugin,
          customNotice: 'Installed ${outcome.pluginName} · all skills enabled.',
        ),
        onSaved: (enabledCount, totalCount) => _finishToDetail(
          outcome,
          plugin,
          customNotice:
              'Installed ${outcome.pluginName} · $enabledCount of $totalCount skills active.',
        ),
      );
    }

    final installing = _phase == _InstallScreenPhase.installing;
    final awaitingCaution = _phase == _InstallScreenPhase.awaitingCaution;
    return AdminPage(
      title: installing || awaitingCaution
          ? 'Installing plugin'
          : widget.displayName,
      scope: widget.session.scopeLabel,
      child: ListView(
          padding: const EdgeInsets.all(WingSpacing.lg),
          children: [
            if (installing || awaitingCaution) ...[
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(WingSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        awaitingCaution
                            ? 'Review security scan'
                            : 'Installing ${widget.displayName}',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        awaitingCaution
                            ? 'Waiting for your confirmation · nothing installed yet'
                            : '${_cautionAccepted ? 'Accepted · ' : ''}Running on Hermes · ${_formatElapsed(_elapsedSeconds)}',
                        key: const ValueKey('plugin-install-elapsed'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: WingSpacing.md),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.sm,
                          vertical: WingSpacing.xs + 2,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: WingRadius.control,
                          border: Border.all(color: tokens.border),
                        ),
                        child: Text(
                          _shortSha.isEmpty
                              ? widget.sourceLabel
                              : '${widget.sourceLabel} · $_shortSha',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.typography.mono.copyWith(
                            fontSize: 12,
                            color: tokens.muted,
                          ),
                        ),
                      ),
                      const SizedBox(height: WingSpacing.md),
                      _InstallStepRow(
                        done: true,
                        label: _shortSha.isEmpty
                            ? 'Repository inspected'
                            : 'Repository inspected at commit $_shortSha',
                      ),
                      if (awaitingCaution) ...[
                        const SizedBox(height: WingSpacing.sm),
                        const _InstallStepRow(
                          done: true,
                          label: 'Security scan returned caution findings',
                        ),
                      ] else ...[
                        if (_cautionAccepted) ...[
                          const SizedBox(height: WingSpacing.sm),
                          const _InstallStepRow(
                            done: true,
                            label: 'Security scan caution override accepted',
                          ),
                        ],
                        const SizedBox(height: WingSpacing.sm),
                        const _InstallStepRow(
                          done: false,
                          label: 'Cloning, installing and activating on Hermes…',
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: WingSpacing.md),
              Text(
                awaitingCaution
                    ? 'Review the security scan findings to decide whether to continue.'
                    : 'Installation continues on Hermes even if you go back to Agent plugins.',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ] else ...[
              AdminNotice.error(
                _error ?? 'Could not install ${widget.displayName}.',
                retry: () => _runInstall(force: _cautionAccepted),
              ),
            ],
          ],
        ),
    );
  }
}

class _InstallStepRow extends StatelessWidget {
  const _InstallStepRow({required this.done, required this.label});

  final bool done;
  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: SizedBox.square(
            dimension: 20,
            child: done
                ? Icon(
                    Icons.check_circle_outline,
                    size: 18,
                    color: tokens.success,
                  )
                : Center(
                    child: StudioWorkingIndicator(
                      label: label,
                      color: tokens.accent,
                      size: 18,
                    ),
                  ),
          ),
        ),
        const SizedBox(width: WingSpacing.sm),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: done ? tokens.muted : tokens.onSurface,
              fontWeight: done ? FontWeight.w400 : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _WingInstallChannelDialog extends StatefulWidget {
  const _WingInstallChannelDialog({
    required this.session,
    required this.profileName,
    required this.catalogVersion,
  });

  final ProfilePluginsSession session;
  final String profileName;
  final String catalogVersion;

  @override
  State<_WingInstallChannelDialog> createState() =>
      _WingInstallChannelDialogState();
}

class _WingInstallChannelDialogState extends State<_WingInstallChannelDialog> {
  WingPluginChannel _selected = WingPluginChannel.catalog;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return StudioDialog(
      title: const Text('Install Wing Companion?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Choose which update channel Hermes should track for Wing Companion in ${widget.profileName}:',
          ),
          const SizedBox(height: WingSpacing.md),
          AdminGroup(
            children: [
              ListenableBuilder(
                listenable: widget.session,
                builder: (context, _) {
                  final resolvedCatalogVersion =
                      widget.catalogVersion.isNotEmpty
                      ? widget.catalogVersion
                      : (widget.session.state.catalog
                                .where((entry) => entry.name == 'wing')
                                .map((entry) => entry.version)
                                .where((v) => v.isNotEmpty)
                                .firstOrNull ??
                            '');
                  return StudioButtonPress(
                    child: ListTile(
                      key: const ValueKey('wing-install-channel-catalog'),
                      tileColor: _selected == WingPluginChannel.catalog
                          ? theme.colorScheme.primaryContainer.withValues(
                              alpha: 0.45,
                            )
                          : null,
                      title: Wrap(
                        spacing: WingSpacing.sm,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Official Hermes catalog',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: _selected == WingPluginChannel.catalog
                                  ? tokens.accent
                                  : null,
                            ),
                          ),
                          if (resolvedCatalogVersion.isNotEmpty)
                            _CatalogChip(
                              label: 'v$resolvedCatalogVersion',
                              color: _selected == WingPluginChannel.catalog
                                  ? tokens.accent
                                  : tokens.muted,
                            ),
                        ],
                      ),
                      subtitle: const Padding(
                        padding: EdgeInsets.only(top: 3),
                        child: Text('Reviewed pin in plugin-catalog/wing.yaml.'),
                      ),
                      onTap: () =>
                          setState(() => _selected = WingPluginChannel.catalog),
                    ),
                  );
                },
              ),
              ListenableBuilder(
                listenable: widget.session,
                builder: (context, _) {
                  final githubVersion = widget.session.state.wingGithubVersion;
                  return StudioButtonPress(
                    child: ListTile(
                      key: const ValueKey('wing-install-channel-github'),
                      tileColor: _selected == WingPluginChannel.githubMain
                          ? theme.colorScheme.primaryContainer.withValues(
                              alpha: 0.45,
                            )
                          : null,
                      title: Wrap(
                        spacing: WingSpacing.sm,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'GitHub main (tarkilhk)',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: _selected == WingPluginChannel.githubMain
                                  ? tokens.accent
                                  : null,
                            ),
                          ),
                          if (githubVersion != null && githubVersion.isNotEmpty)
                            _CatalogChip(
                              label: 'v$githubVersion',
                              color: _selected == WingPluginChannel.githubMain
                                  ? tokens.accent
                                  : tokens.muted,
                            ),
                        ],
                      ),
                      subtitle: const Padding(
                        padding: EdgeInsets.only(top: 3),
                        child: Text(
                          'Unpinned tarkilhk/wing-hermes-plugin tracked natively by Hermes.',
                        ),
                      ),
                      onTap: () => setState(
                        () => _selected = WingPluginChannel.githubMain,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
      actions: [
        StudioFormActions(
          onCancel: () => Navigator.of(context).pop(),
          onConfirm: () => Navigator.of(context).pop(
            _WingInstallSelection(
              channel: _selected,
              initialSelection:
                  PluginMultiProfileInitialSelection.currentProfile,
            ),
          ),
          onConfirmLongPress: () => Navigator.of(context).pop(
            _WingInstallSelection(
              channel: _selected,
              initialSelection: PluginMultiProfileInitialSelection.all,
            ),
          ),
          cancelLabel: 'Cancel',
          confirmLabel: 'Install Wing Companion',
          confirmSemanticsHint: 'Tap for current profile. Hold for all profiles.',
          confirmIcon: Icons.system_update_alt,
        ),
      ],
    );
  }
}

final class _WingInstallSelection {
  const _WingInstallSelection({
    required this.channel,
    required this.initialSelection,
  });

  final WingPluginChannel channel;
  final PluginMultiProfileInitialSelection initialSelection;
}

enum _InspectInstallChoice { cancel, currentProfile, allProfiles }

Future<_InspectInstallChoice> _showPluginInspectDialog(
  BuildContext context, {
  required String title,
  required String repo,
  required PluginInspectResult inspected,
  List<String> knownIssues = const [],
  List<String> requiresEnv = const [],
}) async {
  final canInstall = inspected.ok && inspected.agent;
  return await showDialog<_InspectInstallChoice>(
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
                if (inspected.capabilities case final caps?
                    when caps.isNotEmpty) ...[
                  const SizedBox(height: WingSpacing.md),
                  Container(
                    key: const ValueKey('plugin-inspect-capabilities'),
                    padding: const EdgeInsets.all(WingSpacing.sm),
                    decoration: BoxDecoration(
                      color: WingTokens.of(context).surface,
                      borderRadius: WingRadius.control,
                      border: Border.all(color: WingTokens.of(context).border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Declared capabilities (${caps.declared.length})',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: WingSpacing.xs),
                        for (var i = 0; i < caps.declared.length; i++) ...[
                          if (i > 0) const SizedBox(height: WingSpacing.xs),
                          Text(
                            caps.declared[i],
                            style: WingTokens.of(context).typography.mono
                                .copyWith(fontWeight: FontWeight.w600),
                          ),
                          if (caps.descriptionFor(caps.declared[i])
                              case final desc when desc.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              desc,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ],
                        const SizedBox(height: WingSpacing.xs),
                        Text(
                          'Confirming install grants these declared capabilities.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: WingTokens.of(context).muted),
                        ),
                      ],
                    ),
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
                onCancel: () =>
                    Navigator.pop(context, _InspectInstallChoice.cancel),
                onConfirm: () => Navigator.pop(
                  context,
                  _InspectInstallChoice.currentProfile,
                ),
                onConfirmLongPress: () => Navigator.pop(
                  context,
                  _InspectInstallChoice.allProfiles,
                ),
                cancelLabel: 'Cancel install',
                confirmLabel: 'Install plugin',
                confirmSemanticsHint:
                    'Tap for current profile. Hold for all profiles.',
                confirmIcon: Icons.download_outlined,
              )
            else
              StudioButtonPress(
                child: IconButton(
                  tooltip: 'Close',
                  onPressed: () =>
                      Navigator.pop(context, _InspectInstallChoice.cancel),
                  icon: const Icon(Icons.close),
                ),
              ),
          ],
        ),
      ) ??
      _InspectInstallChoice.cancel;
}

/// Shared Wing Companion channel-choice, source inspection, and install
/// workflow used from both Market and a profile-switched detail screen.
Future<void> runWingInstallWorkflow({
  required BuildContext context,
  required ProfilePluginsSession session,
  PluginCatalogEntry? catalogEntry,
  StudioOperationController? operation,
  bool replaceCurrentRoute = false,
  ValueChanged<WingCardsChatRequest>? openCardsChat,
  void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand,
  ValueChanged<PluginTerminalAction>? onRunTerminalAction,
}) async {
  unawaited(session.loadWingGithubRelease());
  if (catalogEntry == null && !session.state.catalogLoaded) {
    unawaited(session.loadCatalog());
  }
  final resolvedEntry =
      catalogEntry ??
      session.state.catalog
          .where((entry) => entry.name == 'wing')
          .firstOrNull;
  final selection = await showDialog<_WingInstallSelection>(
    context: context,
    builder: (context) => _WingInstallChannelDialog(
      session: session,
      profileName: session.profileName,
      catalogVersion: resolvedEntry?.version ?? '',
    ),
  );
  if (!context.mounted || selection == null) return;

  final channel = selection.channel;
  await adminPush<void>(
    context,
    (_) => AdminPluginDeployPage(
      createSession: () => PluginMultiProfileDeploySession.fromProfileSession(
        session,
        PluginDeployTarget.wing(channel: channel),
      ),
      initialSelection: selection.initialSelection,
      allowRemoveMode: true,
      openCardsChat: openCardsChat,
    ),
  );
}
