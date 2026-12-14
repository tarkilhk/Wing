import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/plugin_multi_profile_deploy.dart';
import '../../models/profile_plugins.dart';
import '../../models/wing_plugin.dart';
import '../../services/plugin_multi_profile_deploy_session.dart';
import '../../theme/profile_colors.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/studio_operation_banner.dart';
import '../../widgets/studio_selection_tile.dart';
import 'admin_plugin_dialogs.dart';
import 'admin_widgets.dart';

/// Multi-profile deployment screen for installing, updating, or switching a
/// plugin's channel across selected profiles on the current server in one go.
class AdminPluginDeployPage extends StatefulWidget {
  const AdminPluginDeployPage({
    super.key,
    required this.createSession,
    this.preferCurrentProfileSelection = false,
    this.openCardsChat,
  });

  final PluginMultiProfileDeploySession Function() createSession;

  /// When opened from a fresh Market/Git install where the current profile does
  /// not yet have the plugin, pre-selects the current profile (while still
  /// offering 1-tap "All" and "Not installed" chips). When opened from a
  /// plugin detail page, pre-selects all profiles that need install/sync.
  final bool preferCurrentProfileSelection;

  /// Optional callback to open a profile's chat with a `conversation.cards`
  /// approval prompt when unpinning Wing Companion requires re-approval.
  final ValueChanged<WingCardsChatRequest>? openCardsChat;

  @override
  State<AdminPluginDeployPage> createState() => _AdminPluginDeployPageState();
}

class _AdminPluginDeployPageState extends State<AdminPluginDeployPage> {
  late final PluginMultiProfileDeploySession _session = widget.createSession();
  final StudioOperationController _operation = StudioOperationController();
  final ScrollController _scrollController = ScrollController();
  final Set<String> _selected = <String>{};
  bool _userCustomizedSelection = false;
  bool _appliedInitialSelection = false;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSessionChanged);
    unawaited(_session.load());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _operation.dispose();
    _session.removeListener(_onSessionChanged);
    _session.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final state = _session.state;
    if (!state.loadingInventory &&
        state.hasProfiles &&
        !state.deploying &&
        !_appliedInitialSelection) {
      _appliedInitialSelection = true;
      _applySmartDefaultSelection(state);
    }
    setState(() {});
  }

  void _applySmartDefaultSelection(PluginMultiProfileDeployState state) {
    _selected.clear();
    if (widget.preferCurrentProfileSelection) {
      final current = state.profileNamed(_session.currentProfileName);
      if (current != null && current.inventoryError == null) {
        _selected.add(current.profile.name);
        return;
      }
    }
    _selected.addAll(state.needsSyncNames);
  }

  void _selectChannel(WingPluginChannel? channel) {
    if (channel == null || !_session.state.canChangeChannel) return;
    _operation.clear();
    _session.selectWingChannel(channel);
    if (!_userCustomizedSelection) {
      _applySmartDefaultSelection(_session.state);
    }
  }

  void _toggleProfile(String profileName, bool selected) {
    if (_session.state.deploying) return;
    setState(() {
      _userCustomizedSelection = true;
      if (selected) {
        _selected.add(profileName);
      } else {
        _selected.remove(profileName);
      }
    });
  }

  void _applyQuickSelection(Set<String> names) {
    if (_session.state.deploying) return;
    setState(() {
      _userCustomizedSelection = true;
      _selected
        ..clear()
        ..addAll(names);
    });
  }

  Future<void> _refresh() async {
    if (!_session.state.canRefresh) return;
    _operation.clear();
    _appliedInitialSelection = false;
    _userCustomizedSelection = false;
    await _session.load(forceRefresh: true);
  }

  Future<void> _runDeploy(Set<String> targetProfiles) async {
    if (_session.state.deploying || targetProfiles.isEmpty) return;
    final target = _session.state.target;
    final total = targetProfiles.length;

    void syncRunningBanner() {
      if (!mounted) return;
      final state = _session.state;
      if (!state.deploying) return;
      final activeName = state.activeProfileName;
      final activeRow = activeName == null
          ? null
          : state.profileNamed(activeName);
      if (activeRow?.phase == ProfileDeployPhase.awaitingReview) {
        _operation.pause(
          title: 'Review required',
          detail: 'Waiting for your confirmation for ${activeRow!.profile.label}',
          semanticsLabel: 'Waiting for deployment confirmation',
        );
        return;
      }
      final step = (state.completedCount + 1).clamp(1, total);
      final title = total == 1
          ? 'Deploying ${target.displayName}…'
          : 'Deploying ${target.displayName} ($step of $total)…';
      final detail = state.cancelling
          ? 'Stopping after ${activeRow?.profile.label ?? 'current profile'}…'
          : activeRow != null
          ? '${activeRow.profile.label} · ${activeRow.outcomeSummary ?? 'Working on Hermes'}'
          : 'Running on Hermes';
      _operation.start(
        title: title,
        detail: detail,
        semanticsLabel: 'Deploying ${target.displayName}',
      );
    }

    _operation.start(
      title: total == 1
          ? 'Deploying ${target.displayName}…'
          : 'Deploying ${target.displayName} (1 of $total)…',
      detail: 'Starting on Hermes',
      semanticsLabel: 'Deploying ${target.displayName}',
    );
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _scrollController.jumpTo(0);
      } else {
        unawaited(
          _scrollController.animateTo(
            0,
            duration: WingMotion.fast,
            curve: WingMotion.curve,
          ),
        );
      }
    }

    _session.addListener(syncRunningBanner);
    try {
      await _session.deploy(
        targetProfiles,
        onReview: _handleReview,
      );
    } finally {
      _session.removeListener(syncRunningBanner);
    }
    if (!mounted) return;

    final after = _session.state;
    final succeeded = after.succeededCount;
    final failed = after.failedCount;
    final skipped = after.skippedCount;

    if (failed == 0 && skipped == 0 && succeeded > 0) {
      final details = <String>[
        if (after.needsRestartCount > 0)
          '${after.needsRestartCount} ${after.needsRestartCount == 1 ? 'profile needs' : 'profiles need'} a Hermes restart.',
        if (after.needsCardsCount > 0)
          '${after.needsCardsCount} ${after.needsCardsCount == 1 ? 'profile needs' : 'profiles need'} conversation.cards approval in chat.',
        if (after.needsRestartCount == 0 && after.needsCardsCount == 0)
          target.isWingCompanion
              ? 'Tracking ${target.effectiveWingChannel.label}.'
              : 'Installed and active on Hermes.',
      ];
      final title = succeeded == 1
          ? 'Deployed to 1 profile'
          : 'Deployed to $succeeded profiles';
      _operation.succeed(
        title: title,
        details: details,
        semanticsLabel: title,
      );
      setState(() {
        _selected.removeWhere((name) {
          final row = after.profileNamed(name);
          return row?.phase == ProfileDeployPhase.succeeded;
        });
      });
    } else if (succeeded == 0 && failed > 0) {
      _operation.fail(
        title: failed == 1
            ? 'Deploy failed on 1 profile'
            : 'Deploy failed on $failed profiles',
        detail: 'Review the error details below and retry.',
        semanticsLabel: 'Plugin deployment failed',
      );
    } else if (failed > 0 || skipped > 0) {
      final parts = <String>[
        if (succeeded > 0) '$succeeded deployed',
        if (failed > 0) '$failed failed',
        if (skipped > 0) '$skipped skipped',
      ];
      _operation.pause(
        title: 'Deployment finished with notes',
        detail: '${parts.join(' · ')}. Review rows below.',
        semanticsLabel: 'Deployment finished with notes',
      );
      setState(() {
        _selected.removeWhere((name) {
          final row = after.profileNamed(name);
          return row?.phase == ProfileDeployPhase.succeeded;
        });
      });
    } else {
      _operation.clear();
    }
  }

  Future<bool> _handleReview(ProfilePluginDeployReview review) async {
    if (!mounted) return false;
    if (review.isCapabilityConsent) {
      return await showDialog<bool>(
            context: context,
            builder: (context) => StudioDialog(
              title: const Text('Review new capabilities'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Updating ${review.pluginName} in ${review.profileLabel} '
                    'adds new capabilities:',
                  ),
                  const SizedBox(height: WingSpacing.sm),
                  Text(review.capabilityDetail ?? ''),
                ],
              ),
              actions: [
                StudioFormActions(
                  onCancel: () => Navigator.pop(context, false),
                  onConfirm: () => Navigator.pop(context, true),
                  cancelLabel: 'Skip profile',
                  confirmLabel: 'Accept capabilities and continue',
                  confirmIcon: Icons.check,
                ),
              ],
            ),
          ) ??
          false;
    }

    return showPluginScanBlockedDialog(
      context,
      pluginName: '${review.pluginName} (${review.profileLabel})',
      scanVerdict: review.scanVerdict,
      scanFindings: review.scanFindings,
      canForceScan: review.canForceScan,
      isInstall: review.isInstall,
      fallbackDetail: review.fallbackDetail,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _session.state;
    final target = state.target;
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);

    final selectableNames = state.allSelectableNames;
    final selectedValid = _selected.intersection(selectableNames);
    final selectedCount = selectedValid.length;
    final needsSyncNames = state.needsSyncNames;
    final notInstalledNames = state.notInstalledNames;

    final allSelected =
        selectableNames.isNotEmpty &&
        selectedCount == selectableNames.length;
    final needsSyncSelected =
        needsSyncNames.isNotEmpty &&
        selectedCount == needsSyncNames.length &&
        selectedValid.containsAll(needsSyncNames);
    final notInstalledDistinct =
        notInstalledNames.isNotEmpty &&
        notInstalledNames.length != needsSyncNames.length;
    final notInstalledSelected =
        notInstalledDistinct &&
        selectedCount == notInstalledNames.length &&
        selectedValid.containsAll(notInstalledNames);

    final canDeploy =
        !state.loadingInventory && !state.deploying && selectedCount > 0;
    final failedNames = {
      for (final p in state.failedProfiles) p.profile.name,
    };

    return PopScope(
      canPop: !state.deploying,
      child: AdminPage(
        title: target.isWingCompanion
            ? 'Deploy Wing'
            : 'Deploy ${target.displayName}',
        scope: _session.connectionLabel,
        actions: [
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Refresh profiles',
              onPressed: state.canRefresh ? _refresh : null,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ],
        bottomNavigationBar: SafeArea(
          top: false,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border(top: BorderSide(color: tokens.border)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                WingSpacing.lg,
                WingSpacing.sm,
                WingSpacing.lg,
                WingSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      state.deploying
                          ? state.cancelling
                                ? 'Stopping after current profile…'
                                : '${state.completedCount} of ${state.totalSelectedCount} done'
                          : state.loadingInventory
                          ? 'Checking profiles…'
                          : selectedCount == 0
                          ? 'Select profiles to deploy'
                          : '$selectedCount of ${selectableNames.length} selected',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (state.deploying)
                    StudioButtonPress(
                      child: IconButton(
                        key: const ValueKey('plugin-deploy-stop'),
                        tooltip: 'Stop remaining profiles',
                        onPressed: state.cancelling
                            ? null
                            : _session.cancelRemaining,
                        icon: const Icon(Icons.stop_circle_outlined),
                      ),
                    )
                  else
                    StudioFormActions(
                      cancelKey: const ValueKey('plugin-deploy-close'),
                      confirmKey: const ValueKey('plugin-deploy-confirm'),
                      cancelLabel: 'Close',
                      confirmLabel: selectedCount == 1
                          ? 'Deploy to 1 profile'
                          : 'Deploy to $selectedCount profiles',
                      confirmIcon: Icons.download_outlined,
                      onCancel: () => Navigator.pop(context),
                      onConfirm: canDeploy
                          ? () => unawaited(_runDeploy(Set<String>.from(selectedValid)))
                          : null,
                      leadingActions: [
                        if (state.hasFinishedRun && failedNames.isNotEmpty) ...[
                          StudioButtonPress(
                            child: IconButton(
                              key: const ValueKey('plugin-deploy-retry-failed'),
                              tooltip: failedNames.length == 1
                                  ? 'Retry 1 failed profile'
                                  : 'Retry ${failedNames.length} failed profiles',
                              onPressed: () =>
                                  unawaited(_runDeploy(failedNames)),
                              icon: const Icon(Icons.refresh),
                            ),
                          ),
                          const SizedBox(width: WingSpacing.xs),
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        child: StudioPageLoading(
          active: state.loadingInventory || state.deploying,
          label: state.deploying
              ? 'Deploying ${target.displayName}'
              : 'Loading profiles',
          child: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.all(WingSpacing.lg),
            children: [
              StudioOperationBanner.controlled(
                controller: _operation,
                padding: const EdgeInsets.only(bottom: WingSpacing.md),
                bannerKey: const ValueKey('plugin-deploy-operation-banner'),
                pulseBoxKey: const ValueKey('plugin-deploy-pulse-box'),
                settledBoxKey: const ValueKey('plugin-deploy-settled-box'),
                successIndicatorKey: const ValueKey(
                  'plugin-deploy-success-icon',
                ),
                dismissKey: const ValueKey('plugin-deploy-dismiss'),
                dismissTooltip: 'Dismiss deploy status',
              ),
              if (target.isWingCompanion) ...[
                _DeployWingChannelCard(
                  selected: target.effectiveWingChannel,
                  catalogVersion: state.wingCatalogVersion,
                  githubVersion: state.wingGithubVersion,
                  enabled: state.canChangeChannel,
                  onChanged: _selectChannel,
                ),
                const SizedBox(height: WingSpacing.lg),
              ] else ...[
                Text(
                  target.sourceSummary,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
              ],
              if (state.inventoryError != null && !state.hasProfiles)
                AdminNotice.error(
                  state.inventoryError!,
                  retry: state.canRefresh ? _refresh : null,
                )
              else if (!state.hasProfiles && state.loadingInventory)
                const _DeployProfilesSkeleton()
              else if (!state.hasProfiles)
                const AdminNotice('No profiles found on this server.')
              else ...[
                Text(
                  'Profiles',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: WingSpacing.sm),
                SingleChildScrollView(
                  key: const ValueKey('plugin-deploy-quick-select'),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      StudioButtonPress(
                        child: ChoiceChip(
                          key: const ValueKey('plugin-deploy-select-all'),
                          showCheckmark: false,
                          label: Text('All (${selectableNames.length})'),
                          selected: allSelected,
                          onSelected:
                              state.deploying || selectableNames.isEmpty
                              ? null
                              : (_) => _applyQuickSelection(selectableNames),
                        ),
                      ),
                      if (needsSyncNames.isNotEmpty) ...[
                        const SizedBox(width: WingSpacing.xs),
                        StudioButtonPress(
                          child: ChoiceChip(
                            key: const ValueKey(
                              'plugin-deploy-select-needs-sync',
                            ),
                            showCheckmark: false,
                            label: Text(
                              target.isWingCompanion
                                  ? 'Needs sync (${needsSyncNames.length})'
                                  : 'Needs install or update (${needsSyncNames.length})',
                            ),
                            selected: needsSyncSelected,
                            onSelected: state.deploying
                                ? null
                                : (_) => _applyQuickSelection(needsSyncNames),
                          ),
                        ),
                      ],
                      if (notInstalledDistinct) ...[
                        const SizedBox(width: WingSpacing.xs),
                        StudioButtonPress(
                          child: ChoiceChip(
                            key: const ValueKey(
                              'plugin-deploy-select-missing',
                            ),
                            showCheckmark: false,
                            label: Text(
                              'Missing (${notInstalledNames.length})',
                            ),
                            selected: notInstalledSelected,
                            onSelected: state.deploying
                                ? null
                                : (_) => _applyQuickSelection(
                                    notInstalledNames,
                                  ),
                          ),
                        ),
                      ],
                      if (selectedCount > 0) ...[
                        const SizedBox(width: WingSpacing.xs),
                        StudioButtonPress(
                          child: ChoiceChip(
                            key: const ValueKey('plugin-deploy-select-clear'),
                            showCheckmark: false,
                            label: const Text('Clear'),
                            selected: false,
                            onSelected: state.deploying
                                ? null
                                : (_) => _applyQuickSelection(const {}),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!state.loadingInventory &&
                    !state.deploying &&
                    !state.hasFinishedRun &&
                    needsSyncNames.isEmpty &&
                    selectedCount == 0) ...[
                  const SizedBox(height: WingSpacing.sm),
                  Text(
                    'All profiles already match. Select any profile to reinstall or sync.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ],
                const SizedBox(height: WingSpacing.sm),
                AdminGroup(
                  children: [
                    for (final row in state.profiles)
                      _DeployProfileRow(
                        row: row,
                        target: target,
                        selected: selectedValid.contains(row.profile.name),
                        deploying: state.deploying,
                        onToggle:
                            state.deploying ||
                                row.loading ||
                                row.inventoryError != null
                            ? null
                            : (value) =>
                                  _toggleProfile(row.profile.name, value),
                        onAskCards:
                            row.needsCardsReapproval &&
                                widget.openCardsChat != null
                            ? () => widget.openCardsChat!((
                                owner: _session.scopeForProfile(
                                  row.profile.name,
                                ),
                                prompt: WingCardsSetup.permissionRequest(
                                  row.profile.name,
                                ),
                              ))
                            : null,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DeployWingChannelCard extends StatelessWidget {
  const _DeployWingChannelCard({
    required this.selected,
    required this.catalogVersion,
    required this.githubVersion,
    required this.enabled,
    required this.onChanged,
  });

  final WingPluginChannel selected;
  final String? catalogVersion;
  final String? githubVersion;
  final bool enabled;
  final ValueChanged<WingPluginChannel?> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Target channel', style: theme.textTheme.titleMedium),
        const SizedBox(height: WingSpacing.sm),
        AdminGroup(
          children: [
            RadioGroup<WingPluginChannel>(
              groupValue: selected,
              onChanged: enabled ? onChanged : (_) {},
              child: Column(
                children: [
                  StudioRadioTile<WingPluginChannel>(
                    key: const ValueKey('plugin-deploy-channel-catalog'),
                    value: WingPluginChannel.catalog,
                    enabled: enabled,
                    title: const Text('Official Hermes catalog'),
                    subtitle: Text(
                      catalogVersion != null
                          ? 'v$catalogVersion · plugin-catalog/wing.yaml'
                          : 'Hermes curated release',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  StudioRadioTile<WingPluginChannel>(
                    key: const ValueKey('plugin-deploy-channel-github'),
                    value: WingPluginChannel.githubMain,
                    enabled: enabled,
                    title: const Text('GitHub main (tarkilhk)'),
                    subtitle: Text(
                      githubVersion != null
                          ? 'v$githubVersion · Latest from tarkilhk/wing-hermes-plugin'
                          : 'Latest unpinned from tarkilhk/wing-hermes-plugin',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DeployProfileRow extends StatelessWidget {
  const _DeployProfileRow({
    required this.row,
    required this.target,
    required this.selected,
    required this.deploying,
    required this.onToggle,
    this.onAskCards,
  });

  final ProfilePluginDeployStatus row;
  final PluginDeployTarget target;
  final bool selected;
  final bool deploying;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onAskCards;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final dotColor = desktopProfileColor(row.profile.name) ?? tokens.accent;
    final hasOutcome =
        row.phase != ProfileDeployPhase.idle && row.outcomeSummary != null;

    final (String? badgeLabel, Color? badgeColor) = switch (row.phase) {
      ProfileDeployPhase.idle => (null, null),
      ProfileDeployPhase.queued => ('Queued', tokens.muted),
      ProfileDeployPhase.running => ('Working', tokens.accent),
      ProfileDeployPhase.awaitingReview => ('Review', tokens.warning),
      ProfileDeployPhase.succeeded => ('Done', tokens.success),
      ProfileDeployPhase.skipped => ('Skipped', tokens.muted),
      ProfileDeployPhase.failed => ('Failed', tokens.danger),
      ProfileDeployPhase.blocked => ('Blocked', tokens.danger),
    };

    final subtitleColor = switch (row.phase) {
      ProfileDeployPhase.running => tokens.accent,
      ProfileDeployPhase.awaitingReview => tokens.warning,
      ProfileDeployPhase.succeeded =>
        row.needsCardsReapproval || row.needsRestart
            ? tokens.warning
            : tokens.success,
      ProfileDeployPhase.failed || ProfileDeployPhase.blocked => tokens.danger,
      _ => row.inventoryError != null ? tokens.danger : tokens.muted,
    };

    final tile = StudioSelectionTile(
      key: ValueKey('plugin-deploy-profile-${row.profile.name}'),
      value: selected,
      onChanged: onToggle,
      title: Wrap(
        spacing: WingSpacing.xs,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          Text(
            row.profile.label,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (row.isCurrent)
            _InlineBadge(label: 'Current', color: tokens.muted),
          if (badgeLabel != null && badgeColor != null)
            _InlineBadge(label: badgeLabel, color: badgeColor),
        ],
      ),
      subtitle: row.loading
          ? const Padding(
              padding: EdgeInsets.only(top: 6),
              child: StudioSkeletonBar(height: 12, widthFactor: 0.55),
            )
          : Text(
              hasOutcome
                  ? row.outcomeSummary!
                  : row.currentStatusLabel(target),
              style: theme.textTheme.bodySmall?.copyWith(color: subtitleColor),
            ),
    );

    if (onAskCards == null) return tile;
    return Row(
      children: [
        Expanded(child: tile),
        Padding(
          padding: const EdgeInsets.only(right: WingSpacing.xs),
          child: StudioButtonPress(
            child: IconButton(
              key: ValueKey('plugin-deploy-cards-${row.profile.name}'),
              tooltip: 'Ask ${row.profile.label} to approve Chat cards',
              onPressed: deploying ? null : onAskCards,
              icon: const Icon(Icons.chat_bubble_outline, size: 20),
            ),
          ),
        ),
      ],
    );
  }
}

class _InlineBadge extends StatelessWidget {
  const _InlineBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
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

class _DeployProfilesSkeleton extends StatelessWidget {
  const _DeployProfilesSkeleton();

  @override
  Widget build(BuildContext context) => AdminGroup(
    key: const ValueKey('plugin-deploy-profiles-skeleton'),
    children: [
      for (var i = 0; i < 3; i++)
        const Padding(
          padding: EdgeInsets.symmetric(
            horizontal: WingSpacing.md,
            vertical: WingSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StudioSkeletonBar(height: 15, widthFactor: 0.38),
              SizedBox(height: 8),
              StudioSkeletonBar(height: 12, widthFactor: 0.62),
            ],
          ),
        ),
    ],
  );
}
