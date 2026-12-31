import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/plugin_multi_profile_deploy.dart';
import '../../models/profile_plugins.dart';
import '../../models/wing_plugin.dart';
import '../../services/plugin_deploy_coordinator.dart';
import '../../services/plugin_multi_profile_deploy_session.dart';
import '../../theme/profile_colors.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/plugin_deploy_overlay.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/studio_operation_banner.dart';
import '../../widgets/studio_selection_tile.dart';
import 'admin_plugin_dialogs.dart';
import 'admin_widgets.dart';

/// Multi-profile management screen for installing, syncing, switching channels,
/// or uninstalling a plugin across selected profiles on the current server.
class AdminPluginDeployPage extends StatefulWidget {
  const AdminPluginDeployPage({
    super.key,
    required this.createSession,
    this.existingSession,
    this.initialSelection = PluginMultiProfileInitialSelection.smart,
    this.initialMode = PluginMultiProfileMode.deploy,
    this.allowRemoveMode = false,
    this.openCardsChat,
  });

  final PluginMultiProfileDeploySession Function() createSession;

  /// Optional already-live session passed when returning from the hovering
  /// background deploy card.
  final PluginMultiProfileDeploySession? existingSession;

  /// Controls which profiles are pre-selected once profile inventory settles:
  /// - [PluginMultiProfileInitialSelection.currentProfile]: only the current
  ///   profile (single tap on Install/Update or Trash).
  /// - [PluginMultiProfileInitialSelection.all]: every eligible profile on the
  ///   server (long press on Install/Update or Trash).
  /// - [PluginMultiProfileInitialSelection.smart]: profiles needing sync in
  ///   Deploy mode, or only the current profile in Remove mode.
  final PluginMultiProfileInitialSelection initialSelection;

  /// Starting mode when the page opens. Falls back to
  /// [PluginMultiProfileMode.remove] automatically if the target has no
  /// deployable source.
  final PluginMultiProfileMode initialMode;

  /// Enables switching into (or starting in) [PluginMultiProfileMode.remove].
  final bool allowRemoveMode;

  /// Optional callback to open a profile's chat with a `conversation.cards`
  /// approval prompt when unpinning Wing Companion requires re-approval.
  final ValueChanged<WingCardsChatRequest>? openCardsChat;

  @override
  State<AdminPluginDeployPage> createState() => _AdminPluginDeployPageState();
}

class _AdminPluginDeployPageState extends State<AdminPluginDeployPage> {
  late final PluginMultiProfileDeploySession _session;
  PluginDeployCoordinator? _coordinator;
  final StudioOperationController _operation = StudioOperationController();
  final ScrollController _scrollController = ScrollController();
  final Set<String> _selected = <String>{};
  late PluginMultiProfileMode _mode;
  bool _initialized = false;
  bool _hasSwitchedMode = false;
  bool _userCustomizedSelection = false;
  bool _wasDeploying = false;
  bool _reviewDialogOpen = false;
  bool _backWarningOpen = false;
  bool _detachedFromCoordinator = false;
  String? _lastBannerTitle;
  String? _lastBannerDetail;

  PluginMultiProfileMode _resolveInitialMode(
    PluginMultiProfileDeploySession session,
  ) {
    final state = session.state;
    if (state.deploying || state.hasFinishedRun) {
      return state.activeMode;
    }
    if (!state.target.hasDeployableSource) {
      return PluginMultiProfileMode.remove;
    }
    if (widget.initialMode == PluginMultiProfileMode.remove &&
        widget.allowRemoveMode) {
      return PluginMultiProfileMode.remove;
    }
    return PluginMultiProfileMode.deploy;
  }

  bool get _isRemoveMode => _mode == PluginMultiProfileMode.remove;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    _coordinator = context
        .getInheritedWidgetOfExactType<PluginDeployScope>()
        ?.coordinator;

    var attachedExisting = false;
    if (widget.existingSession case final existing?) {
      _session = existing;
      attachedExisting = true;
    } else {
      final created = widget.createSession();
      final matched = _coordinator?.matchingSession(
        connectionId: created.connectionId,
        pluginKey: created.state.target.pluginKey,
        isWingCompanion: created.state.target.isWingCompanion,
      );
      if (matched != null) {
        created.dispose();
        _session = matched;
        attachedExisting = true;
      } else {
        _session = created;
      }
    }

    _mode = _resolveInitialMode(_session);
    _wasDeploying = _session.state.deploying;
    if (_coordinator != null && _coordinator!.owns(_session)) {
      _coordinator!.attachViewer(_session, openCardsChat: widget.openCardsChat);
    }
    _session.addListener(_onSessionChanged);

    if (attachedExisting) {
      final state = _session.state;
      _syncSelectionForState(state);
      _syncBannerFromState(state, allowAutoDismiss: false);
      if (state.pendingReview != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_presentPendingReview());
        });
      }
    } else {
      unawaited(_session.load());
    }
  }

  void _detachFromCoordinatorIfOwned() {
    if (_detachedFromCoordinator) return;
    final coordinator = _coordinator;
    if (coordinator != null && coordinator.owns(_session)) {
      _detachedFromCoordinator = true;
      coordinator.detachViewer(_session);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _operation.dispose();
    if (_initialized) {
      _session.removeListener(_onSessionChanged);
      final coordinator = _coordinator;
      if (_detachedFromCoordinator) {
        // Already detached on pop; coordinator owns session lifetime.
      } else if (coordinator != null && coordinator.owns(_session)) {
        _detachFromCoordinatorIfOwned();
      } else if (!_session.isDisposed) {
        _session.dispose();
      }
    }
    super.dispose();
  }

  void _syncBannerFromState(
    PluginMultiProfileDeployState state, {
    required bool allowAutoDismiss,
  }) {
    final status = buildPluginDeployOperationStatus(
      state,
      elapsedSeconds: _coordinator?.elapsedSeconds ?? 0,
    );
    if (status == null) {
      _lastBannerTitle = null;
      _lastBannerDetail = null;
      return;
    }
    switch (status.tone) {
      case StudioOperationTone.running:
        final detail = status.details.isNotEmpty ? status.details.first : null;
        if (_operation.isRunning &&
            _lastBannerTitle == status.title &&
            _lastBannerDetail == detail) {
          return;
        }
        _lastBannerTitle = status.title;
        _lastBannerDetail = detail;
        _operation.start(
          title: status.title,
          detail: detail,
          semanticsLabel: status.semanticsLabel,
        );
      case StudioOperationTone.attention:
        _lastBannerTitle = null;
        _lastBannerDetail = null;
        _operation.pause(
          title: status.title,
          details: status.details,
          semanticsLabel: status.semanticsLabel,
          dismissible: status.canDismiss,
        );
      case StudioOperationTone.succeeded:
        _lastBannerTitle = null;
        _lastBannerDetail = null;
        _operation.succeed(
          title: status.title,
          details: status.details,
          semanticsLabel: status.semanticsLabel,
          duration: allowAutoDismiss
              ? studioOperationConfirmationDuration
              : null,
        );
      case StudioOperationTone.failed:
        _lastBannerTitle = null;
        _lastBannerDetail = null;
        _operation.fail(
          title: status.title,
          details: status.details,
          semanticsLabel: status.semanticsLabel,
        );
    }
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final state = _session.state;
    _syncSelectionForState(state);

    final justFinished = _wasDeploying && !state.deploying;
    _wasDeploying = state.deploying;

    if (state.deploying) {
      _syncBannerFromState(state, allowAutoDismiss: true);
      if (state.pendingReview != null && !_reviewDialogOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_presentPendingReview());
        });
      }
    } else if (justFinished && state.hasFinishedRun) {
      if (state.succeededCount > 0) {
        _selected.removeWhere((name) {
          final row = state.profileNamed(name);
          return row?.phase == ProfileDeployPhase.succeeded;
        });
      }
      _syncBannerFromState(state, allowAutoDismiss: true);
    }
    setState(() {});
  }

  void _syncSelectionForState(PluginMultiProfileDeployState state) {
    final selectable = state.selectableNamesForMode(_mode);
    _selected.removeWhere((name) => !selectable.contains(name));

    if (_userCustomizedSelection ||
        !state.hasProfiles ||
        state.deploying ||
        state.hasFinishedRun) {
      return;
    }
    _applyDefaultSelection(state);
  }

  void _applyDefaultSelection(PluginMultiProfileDeployState state) {
    final effectiveSelection = _hasSwitchedMode
        ? PluginMultiProfileInitialSelection.smart
        : widget.initialSelection;

    if (_isRemoveMode) {
      if (effectiveSelection == PluginMultiProfileInitialSelection.all) {
        if (state.loadingInventory) return;
        _selected
          ..clear()
          ..addAll(state.removableNames);
        return;
      }
      // Safe default for single-tap / smart Remove: pre-select only the current
      // profile once its own inventory has settled as removable.
      final current = state.profileNamed(_session.currentProfileName);
      if (current == null || current.loading) return;
      _selected.clear();
      if (current.isRemovable) {
        _selected.add(current.profile.name);
      }
      return;
    }

    switch (effectiveSelection) {
      case PluginMultiProfileInitialSelection.all:
        _selected
          ..clear()
          ..addAll(state.allSelectableNames);
      case PluginMultiProfileInitialSelection.currentProfile:
        final current = state.profileNamed(_session.currentProfileName);
        _selected.clear();
        if (current != null && current.inventoryError == null) {
          _selected.add(current.profile.name);
        }
      case PluginMultiProfileInitialSelection.smart:
        if (state.loadingInventory) return;
        _selected
          ..clear()
          ..addAll(state.needsSyncNames);
    }
  }

  void _setMode(PluginMultiProfileMode next) {
    if (_session.state.deploying || _mode == next) return;
    if (next == PluginMultiProfileMode.deploy &&
        !_session.state.target.hasDeployableSource) {
      return;
    }
    if (next == PluginMultiProfileMode.remove && !widget.allowRemoveMode) {
      return;
    }
    _operation.clear();
    _session.resetRunResults();
    setState(() {
      _mode = next;
      _hasSwitchedMode = true;
      _userCustomizedSelection = false;
      _selected.clear();
      _syncSelectionForState(_session.state);
    });
  }

  void _selectChannel(WingPluginChannel? channel) {
    if (channel == null || !_session.state.canChangeChannel) return;
    _operation.clear();
    _session.selectWingChannel(channel);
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
    _userCustomizedSelection = false;
    _selected.clear();
    await _session.load(forceRefresh: true);
  }

  void _scrollToTopForBanner() {
    if (!_scrollController.hasClients || _scrollController.offset <= 0) return;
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

  void _adoptSessionIfCoordinated() {
    final coordinator = _coordinator;
    if (coordinator == null) return;
    coordinator.adopt(
      _session,
      mode: _mode,
      allowRemoveMode: widget.allowRemoveMode,
      openCardsChat: widget.openCardsChat,
    );
    coordinator.attachViewer(_session, openCardsChat: widget.openCardsChat);
  }

  Future<void> _runDeploy(Set<String> targetProfiles) async {
    if (_session.state.deploying || targetProfiles.isEmpty) return;
    final target = _session.state.target;
    final total = targetProfiles.length;
    _adoptSessionIfCoordinated();

    _lastBannerTitle = total == 1
        ? 'Deploying ${target.displayName}…'
        : 'Deploying ${target.displayName} (1 of $total)…';
    _lastBannerDetail = 'Starting on Hermes';
    _operation.start(
      title: _lastBannerTitle!,
      detail: _lastBannerDetail,
      semanticsLabel: 'Deploying ${target.displayName}',
    );
    _scrollToTopForBanner();

    await _session.deploy(targetProfiles);
  }

  Future<void> _presentPendingReview() async {
    final review = _session.state.pendingReview;
    if (!mounted || review == null || _reviewDialogOpen) return;
    _reviewDialogOpen = true;
    try {
      final approved = await _handleReview(review);
      _session.resolvePendingReview(approved);
    } finally {
      _reviewDialogOpen = false;
    }
  }

  Future<void> _showDeployingBackWarning() async {
    if (!mounted || _backWarningOpen || !_session.state.deploying) return;
    _backWarningOpen = true;
    final isRemove = _isRemoveMode;
    try {
      final stopRemaining =
          await showDialog<bool>(
            context: context,
            builder: (dialogContext) => StudioDialog(
              title: Text(
                isRemove ? 'Removal in progress' : 'Deployment in progress',
              ),
              content: const Text(
                'Wait until the remaining profiles finish so you do not lose status, or stop remaining profiles first.',
              ),
              actions: [
                StudioFormActions(
                  cancelKey: const ValueKey('plugin-deploy-back-stay'),
                  confirmKey: const ValueKey('plugin-deploy-back-stop'),
                  cancelLabel: 'Keep watching',
                  confirmLabel: 'Stop remaining profiles',
                  confirmIcon: Icons.stop_circle_outlined,
                  destructive: true,
                  onCancel: () => Navigator.pop(dialogContext, false),
                  onConfirm: () => Navigator.pop(dialogContext, true),
                ),
              ],
            ),
          ) ??
          false;
      if (stopRemaining && mounted && _session.state.deploying) {
        _session.cancelRemaining();
      }
    } finally {
      _backWarningOpen = false;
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

  Future<void> _confirmAndRunRemove(Set<String> targetProfiles) async {
    if (_session.state.deploying || targetProfiles.isEmpty) return;
    final state = _session.state;
    final target = state.target;
    final labels = [
      for (final row in state.profiles)
        if (targetProfiles.contains(row.profile.name) && row.isRemovable)
          row.profile.label,
    ];
    if (labels.isEmpty) return;
    final count = labels.length;
    final profileList = labels.length <= 5
        ? labels.join(', ')
        : '${labels.take(4).join(', ')} and ${labels.length - 4} more profiles';

    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => StudioDialog(
            title: Text(
              count == 1
                  ? 'Remove ${target.displayName} from 1 profile?'
                  : 'Remove ${target.displayName} from $count profiles?',
            ),
            content: Text(
              'Uninstall ${target.displayName} from $profileList. '
              'Bundled plugins cannot be removed.',
            ),
            actions: [
              StudioFormActions(
                cancelKey: const ValueKey('plugin-remove-dialog-cancel'),
                confirmKey: const ValueKey('plugin-remove-dialog-confirm'),
                destructive: true,
                cancelLabel: 'Cancel',
                confirmLabel: count == 1
                    ? 'Remove from 1 profile'
                    : 'Remove from $count profiles',
                confirmIcon: Icons.delete_outline,
                onCancel: () => Navigator.pop(dialogContext, false),
                onConfirm: () => Navigator.pop(dialogContext, true),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    await _runRemove(targetProfiles);
  }

  Future<void> _runRemove(Set<String> targetProfiles) async {
    if (_session.state.deploying || targetProfiles.isEmpty) return;
    final target = _session.state.target;
    final total = targetProfiles.length;
    _adoptSessionIfCoordinated();

    _lastBannerTitle = total == 1
        ? 'Removing ${target.displayName}…'
        : 'Removing ${target.displayName} (1 of $total)…';
    _lastBannerDetail = 'Starting on Hermes';
    _operation.start(
      title: _lastBannerTitle!,
      detail: _lastBannerDetail,
      semanticsLabel: 'Removing ${target.displayName}',
    );
    _scrollToTopForBanner();

    await _session.remove(targetProfiles);
    if (!mounted || _session.remoteProfileRefusals.isEmpty) return;
    await _promptForceRemoveIfRefused();
  }

  Future<void> _promptForceRemoveIfRefused() async {
    if (!mounted) return;
    final refusals = _session.remoteProfileRefusals;
    if (refusals.isEmpty) return;
    final target = _session.state.target;
    final refusedProfiles = refusals.keys.toSet();
    final affected = {
      for (final refusal in refusals.values) ...refusal.profiles,
    }.toList()..sort();
    final affectedCopy = affected.isEmpty
        ? 'another profile'
        : affected.length == 1
        ? 'profile "${affected.single}"'
        : 'profiles ${affected.map((p) => '"$p"').join(', ')}';
    await adminConfirmAction<bool>(
      context,
      'Remove ${target.displayName} anyway?',
      '${target.displayName} is currently running $affectedCopy elsewhere. '
          'Turn it off there first for a clean handoff, or remove it anyway to override the check.',
      action: 'Remove anyway',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing ${target.displayName}',
      onConfirm: () async {
        await _session.remove(refusedProfiles, force: true);
        final stillFailed = _session.state.profiles
            .where(
              (row) =>
                  refusedProfiles.contains(row.profile.name) &&
                  row.isTerminalFailure,
            )
            .toList();
        if (stillFailed.isNotEmpty) {
          return AdminActionResult.failed(
            stillFailed.first.outcomeSummary ??
                'Could not remove ${target.displayName}.',
          );
        }
        return const AdminActionResult.completed(true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _session.state;
    final target = state.target;
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final isRemoveMode = _isRemoveMode;
    final showModeToggle = target.hasDeployableSource && widget.allowRemoveMode;

    final selectableNames = state.selectableNamesForMode(_mode);
    final selectedValid = _selected.intersection(selectableNames);
    final selectedCount = selectedValid.length;
    final allQuickSelectNames = isRemoveMode
        ? state.removableNames
        : state.allSelectableNames;
    final needsSyncNames = state.needsSyncNames;
    final notInstalledNames = state.notInstalledNames;
    final disabledRemovableNames = state.disabledRemovableNames;

    final allSelected =
        allQuickSelectNames.isNotEmpty &&
        selectedCount == allQuickSelectNames.length &&
        selectedValid.containsAll(allQuickSelectNames);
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
    final disabledRemovableDistinct =
        disabledRemovableNames.isNotEmpty &&
        disabledRemovableNames.length < allQuickSelectNames.length;
    final disabledRemovableSelected =
        disabledRemovableDistinct &&
        selectedCount == disabledRemovableNames.length &&
        selectedValid.containsAll(disabledRemovableNames);

    final canAct =
        !state.loadingInventory && !state.deploying && selectedCount > 0;
    final failedNames = {for (final p in state.failedProfiles) p.profile.name};

    final pageTitle = isRemoveMode
        ? (target.isWingCompanion
              ? 'Remove Wing'
              : 'Remove ${target.displayName}')
        : (target.isWingCompanion
              ? 'Deploy Wing'
              : 'Deploy ${target.displayName}');

    final batchCardsRequest = !isRemoveMode && widget.openCardsChat != null
        ? _session.batchCardsRequest
        : null;
    final canLeaveWhileDeploying = _coordinator != null;

    return PopScope(
      canPop: canLeaveWhileDeploying || !state.deploying,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _detachFromCoordinatorIfOwned();
        } else if (state.deploying) {
          unawaited(_showDeployingBackWarning());
        }
      },
      child: AdminPage(
          title: pageTitle,
          scope: _session.connectionLabel,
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
                            ? (selectedCount > 0
                                  ? '$selectedCount selected · Checking profiles…'
                                  : 'Checking profiles…')
                            : selectedCount == 0
                            ? (isRemoveMode
                                  ? 'Select profiles to remove'
                                  : 'Select profiles to deploy')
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
                        confirmKey: isRemoveMode
                            ? const ValueKey('plugin-remove-confirm')
                            : const ValueKey('plugin-deploy-confirm'),
                        destructive: isRemoveMode,
                        cancelLabel: 'Close',
                        confirmLabel: isRemoveMode
                            ? (selectedCount == 1
                                  ? 'Remove from 1 profile'
                                  : 'Remove from $selectedCount profiles')
                            : (selectedCount == 1
                                  ? 'Deploy to 1 profile'
                                  : 'Deploy to $selectedCount profiles'),
                        confirmIcon: isRemoveMode
                            ? Icons.delete_outline
                            : Icons.download_outlined,
                        onCancel: () => Navigator.pop(context),
                        onConfirm: canAct
                            ? () => unawaited(
                                isRemoveMode
                                    ? _confirmAndRunRemove(
                                        Set<String>.from(selectedValid),
                                      )
                                    : _runDeploy(
                                        Set<String>.from(selectedValid),
                                      ),
                              )
                            : null,
                        leadingActions: [
                          if (state.hasFinishedRun &&
                              failedNames.isNotEmpty) ...[
                            StudioButtonPress(
                              child: IconButton(
                                key: const ValueKey(
                                  'plugin-deploy-retry-failed',
                                ),
                                tooltip: failedNames.length == 1
                                    ? 'Retry 1 failed profile'
                                    : 'Retry ${failedNames.length} failed profiles',
                                onPressed: () => unawaited(
                                  isRemoveMode
                                      ? (_session
                                                    .remoteProfileRefusals
                                                    .isNotEmpty &&
                                                failedNames.any(
                                                  _session
                                                      .remoteProfileRefusals
                                                      .containsKey,
                                                )
                                            ? _promptForceRemoveIfRefused()
                                            : _confirmAndRunRemove(failedNames))
                                      : _runDeploy(failedNames),
                                ),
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
                ? (isRemoveMode
                      ? 'Removing ${target.displayName}'
                      : 'Deploying ${target.displayName}')
                : 'Loading profiles',
            child: StudioRefresh(
              available: true,
              enabled: state.canRefresh,
              label: 'Loading profiles',
              onRefresh: _refresh,
              child: ListView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.lg,
                  WingSpacing.sm,
                  WingSpacing.lg,
                  WingSpacing.lg,
                ),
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
                    dismissTooltip: isRemoveMode
                        ? 'Dismiss removal status'
                        : 'Dismiss deploy status',
                  ),
                  if (showModeToggle) ...[
                    LayoutBuilder(
                      builder: (context, constraints) =>
                          SegmentedButton<PluginMultiProfileMode>(
                            key: const ValueKey('plugin-deploy-mode-toggle'),
                            showSelectedIcon: false,
                            direction:
                                constraints.maxWidth <
                                    MediaQuery.textScalerOf(context).scale(240)
                                ? Axis.vertical
                                : Axis.horizontal,
                            segments: const [
                              ButtonSegment<PluginMultiProfileMode>(
                                value: PluginMultiProfileMode.deploy,
                                label: Text('Install / sync'),
                              ),
                              ButtonSegment<PluginMultiProfileMode>(
                                value: PluginMultiProfileMode.remove,
                                label: Text('Remove'),
                              ),
                            ],
                            selected: {_mode},
                            onSelectionChanged: state.deploying
                                ? null
                                : (selection) {
                                    if (selection.isEmpty) return;
                                    _setMode(selection.first);
                                  },
                          ),
                    ),
                    const SizedBox(height: WingSpacing.md),
                  ],
                  if (!isRemoveMode && target.isWingCompanion) ...[
                    _DeployWingChannelCard(
                      selected: target.effectiveWingChannel,
                      catalogVersion: state.wingCatalogVersion,
                      githubVersion: state.wingGithubVersion,
                      enabled: state.canChangeChannel,
                      onChanged: _selectChannel,
                    ),
                    const SizedBox(height: WingSpacing.lg),
                  ] else if (!isRemoveMode) ...[
                    Text(
                      target.sourceSummary,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                    if (_session.inspectedCapabilities case final caps?
                        when caps.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.sm),
                      Card(
                        key: const ValueKey(
                          'plugin-deploy-capabilities-summary',
                        ),
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(WingSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Approved capabilities (${caps.declared.length})',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: WingSpacing.xs),
                              for (
                                var i = 0;
                                i < caps.declared.length;
                                i++
                              ) ...[
                                if (i > 0)
                                  const SizedBox(height: WingSpacing.xs),
                                Text(
                                  caps.declared[i],
                                  style: tokens.typography.mono.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (caps.descriptionFor(caps.declared[i])
                                    case final desc when desc.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(desc, style: theme.textTheme.bodySmall),
                                ],
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: WingSpacing.md),
                  ] else ...[
                    Text(
                      'Uninstall user copies from selected profiles. Bundled plugins cannot be removed.',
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
                    Text('Profiles', style: theme.textTheme.titleMedium),
                    const SizedBox(height: WingSpacing.sm),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            key: const ValueKey('plugin-deploy-quick-select'),
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                if (isRemoveMode) ...[
                                  StudioButtonPress(
                                    child: ChoiceChip(
                                      key: const ValueKey(
                                        'plugin-remove-select-all',
                                      ),
                                      showCheckmark: false,
                                      label: Text(
                                        'All installed (${allQuickSelectNames.length})',
                                      ),
                                      selected: allSelected,
                                      onSelected:
                                          state.deploying ||
                                              allQuickSelectNames.isEmpty
                                          ? null
                                          : (_) => _applyQuickSelection(
                                              allQuickSelectNames,
                                            ),
                                    ),
                                  ),
                                  if (disabledRemovableDistinct) ...[
                                    const SizedBox(width: WingSpacing.xs),
                                    StudioButtonPress(
                                      child: ChoiceChip(
                                        key: const ValueKey(
                                          'plugin-remove-select-disabled',
                                        ),
                                        showCheckmark: false,
                                        label: Text(
                                          'Disabled (${disabledRemovableNames.length})',
                                        ),
                                        selected: disabledRemovableSelected,
                                        onSelected: state.deploying
                                            ? null
                                            : (_) => _applyQuickSelection(
                                                disabledRemovableNames,
                                              ),
                                      ),
                                    ),
                                  ],
                                ] else ...[
                                  StudioButtonPress(
                                    child: ChoiceChip(
                                      key: const ValueKey(
                                        'plugin-deploy-select-all',
                                      ),
                                      showCheckmark: false,
                                      label: Text(
                                        'All (${allQuickSelectNames.length})',
                                      ),
                                      selected: allSelected,
                                      onSelected:
                                          state.deploying ||
                                              allQuickSelectNames.isEmpty
                                          ? null
                                          : (_) => _applyQuickSelection(
                                              allQuickSelectNames,
                                            ),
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
                                            : (_) => _applyQuickSelection(
                                                needsSyncNames,
                                              ),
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
                                ],
                                if (selectedCount > 0) ...[
                                  const SizedBox(width: WingSpacing.xs),
                                  StudioButtonPress(
                                    child: ChoiceChip(
                                      key: const ValueKey(
                                        'plugin-deploy-select-clear',
                                      ),
                                      showCheckmark: false,
                                      label: const Text('Clear'),
                                      selected: false,
                                      onSelected: state.deploying
                                          ? null
                                          : (_) =>
                                                _applyQuickSelection(const {}),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (batchCardsRequest != null) ...[
                          const SizedBox(width: WingSpacing.xs),
                          StudioButtonPress(
                            child: IconButton(
                              key: const ValueKey('plugin-deploy-cards-all'),
                              tooltip:
                                  'Ask default to approve Chat cards for all ${state.needsCardsCount} profiles',
                              style: IconButton.styleFrom(
                                minimumSize: const Size.square(48),
                                fixedSize: const Size.square(48),
                                backgroundColor: tokens.warning.withValues(
                                  alpha: 0.16,
                                ),
                                foregroundColor: tokens.warning,
                                side: BorderSide(
                                  color: tokens.warning.withValues(alpha: 0.45),
                                ),
                                shape: const RoundedRectangleBorder(
                                  borderRadius: WingRadius.control,
                                ),
                              ),
                              onPressed: () =>
                                  widget.openCardsChat!(batchCardsRequest),
                              icon: const Icon(Icons.forum_outlined, size: 20),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (!state.loadingInventory &&
                        !state.deploying &&
                        !state.hasFinishedRun &&
                        !isRemoveMode &&
                        needsSyncNames.isEmpty &&
                        selectedCount == 0) ...[
                      const SizedBox(height: WingSpacing.sm),
                      Text(
                        'All profiles already match. Select any profile to reinstall or sync.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ] else if (!state.loadingInventory &&
                        !state.deploying &&
                        !state.hasFinishedRun &&
                        isRemoveMode &&
                        selectableNames.isEmpty) ...[
                      const SizedBox(height: WingSpacing.sm),
                      Text(
                        'No removable user installations found on this server.',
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
                            wingCatalogVersion: state.wingCatalogVersion,
                            wingGithubVersion: state.wingGithubVersion,
                            isRemoveMode: isRemoveMode,
                            selected: selectedValid.contains(row.profile.name),
                            onToggle:
                                state.deploying || !row.canSelectForMode(_mode)
                                ? null
                                : (value) =>
                                      _toggleProfile(row.profile.name, value),
                            onAskCards:
                                !isRemoveMode &&
                                    !state.deploying &&
                                    row.needsCardsReapproval &&
                                    widget.openCardsChat != null
                                ? () => widget.openCardsChat!(
                                    _session.singleCardsRequest(
                                      row.profile.name,
                                    ),
                                  )
                                : null,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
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
    this.wingCatalogVersion,
    this.wingGithubVersion,
    required this.isRemoveMode,
    required this.selected,
    required this.onToggle,
    this.onAskCards,
  });

  final ProfilePluginDeployStatus row;
  final PluginDeployTarget target;
  final String? wingCatalogVersion;
  final String? wingGithubVersion;
  final bool isRemoveMode;
  final bool selected;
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
      ProfileDeployPhase.succeeded => (
        isRemoveMode ? 'Removed' : 'Done',
        tokens.success,
      ),
      ProfileDeployPhase.skipped => ('Skipped', tokens.muted),
      ProfileDeployPhase.failed => ('Failed', tokens.danger),
      ProfileDeployPhase.blocked => ('Blocked', tokens.danger),
    };

    final subtitleColor = switch (row.phase) {
      ProfileDeployPhase.running => tokens.accent,
      ProfileDeployPhase.awaitingReview => tokens.warning,
      ProfileDeployPhase.succeeded =>
        row.needsCardsReapproval ||
                row.needsRestart ||
                row.clearedMemoryProvider
            ? tokens.warning
            : tokens.success,
      ProfileDeployPhase.failed || ProfileDeployPhase.blocked => tokens.danger,
      _ => row.inventoryError != null ? tokens.danger : tokens.muted,
    };

    final mutedInactive =
        isRemoveMode &&
        !row.isRemovable &&
        !row.loading &&
        row.phase == ProfileDeployPhase.idle;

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
              color: mutedInactive
                  ? dotColor.withValues(alpha: 0.45)
                  : dotColor,
              shape: BoxShape.circle,
            ),
          ),
          Text(
            row.profile.label,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: mutedInactive ? tokens.muted : null,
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
                  : isRemoveMode
                  ? row.removalStatusLabel(target)
                  : row.currentStatusLabel(
                      target,
                      catalogVersion: wingCatalogVersion,
                      githubVersion: wingGithubVersion,
                    ),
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
              onPressed: onAskCards,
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
