import 'package:flutter/material.dart';

import '../models/plugin_multi_profile_deploy.dart';
import '../services/plugin_deploy_coordinator.dart';
import '../theme/wing_theme.dart';
import 'studio_operation_banner.dart';

/// Shared status projection for both `AdminPluginDeployPage`'s inline banner
/// and the app-wide hovering deploy card so titles, counts, review states, and
/// settled follow-ups have one owner.
StudioOperationStatus? buildPluginDeployOperationStatus(
  PluginMultiProfileDeployState state, {
  int elapsedSeconds = 0,
  bool forOverlay = false,
}) {
  final target = state.target;
  final isRemove = state.activeMode == PluginMultiProfileMode.remove;

  if (state.deploying) {
    final activeName = state.activeProfileName;
    final activeRow = activeName == null
        ? null
        : state.profileNamed(activeName);
    if (activeRow?.phase == ProfileDeployPhase.awaitingReview ||
        state.pendingReview != null) {
      final profileLabel =
          state.pendingReview?.profileLabel ?? activeRow?.profile.label ?? '';
      return StudioOperationStatus.attention(
        title: 'Review required',
        detail: forOverlay
            ? 'Tap to review ${target.displayName} for $profileLabel'
            : 'Waiting for your confirmation for $profileLabel',
        semanticsLabel: 'Waiting for deployment confirmation',
        singleLineTitle: forOverlay,
      );
    }
    final total = state.totalSelectedCount;
    final step = total > 0 ? (state.completedCount + 1).clamp(1, total) : 1;
    final verb = isRemove ? 'Removing' : 'Deploying';
    final title = total <= 1
        ? '$verb ${target.displayName}…'
        : '$verb ${target.displayName} ($step of $total)…';
    final detail = state.cancelling
        ? 'Stopping after ${activeRow?.profile.label ?? 'current profile'}…'
        : activeRow != null
        ? '${activeRow.profile.label} · ${activeRow.outcomeSummary ?? (isRemove ? 'Uninstalling on Hermes' : 'Working on Hermes')}'
        : 'Running on Hermes';
    return StudioOperationStatus.running(
      title: title,
      detail: detail,
      elapsedSeconds: elapsedSeconds,
      semanticsLabel: '$verb ${target.displayName}',
      singleLineTitle: forOverlay,
    );
  }

  if (!state.hasFinishedRun) return null;

  final succeeded = state.succeededCount;
  final failed = state.failedCount;
  final skipped = state.skippedCount;

  if (failed == 0 && skipped == 0 && succeeded > 0) {
    if (isRemove) {
      final clearedCount = state.clearedMemoryProviderCount;
      final details = <String>[
        if (clearedCount > 0)
          clearedCount == 1
              ? 'Active memory provider cleared on 1 profile.'
              : 'Active memory provider cleared on $clearedCount profiles.'
        else
          'Uninstalled from Hermes.',
      ];
      final title = succeeded == 1
          ? 'Removed from 1 profile'
          : 'Removed from $succeeded profiles';
      return StudioOperationStatus.succeeded(
        title: title,
        details: details,
        semanticsLabel: title,
        singleLineTitle: forOverlay,
      );
    }
    final details = <String>[
      if (state.needsRestartCount > 0)
        '${state.needsRestartCount} ${state.needsRestartCount == 1 ? 'profile needs' : 'profiles need'} a Hermes restart.',
      if (state.needsCardsCount > 0)
        '${state.needsCardsCount} ${state.needsCardsCount == 1 ? 'profile needs' : 'profiles need'} conversation.cards approval in chat.',
      if (state.needsRestartCount == 0 && state.needsCardsCount == 0)
        target.isWingCompanion
            ? 'Tracking ${target.effectiveWingChannel.label}.'
            : 'Installed and active on Hermes.',
    ];
    final title = succeeded == 1
        ? 'Deployed to 1 profile'
        : 'Deployed to $succeeded profiles';
    return StudioOperationStatus.succeeded(
      title: title,
      details: details,
      semanticsLabel: title,
      singleLineTitle: forOverlay,
    );
  }

  if (succeeded == 0 && failed > 0) {
    final title = isRemove
        ? (failed == 1
              ? 'Remove failed on 1 profile'
              : 'Remove failed on $failed profiles')
        : (failed == 1
              ? 'Deploy failed on 1 profile'
              : 'Deploy failed on $failed profiles');
    return StudioOperationStatus.failed(
      title: title,
      detail: forOverlay
          ? 'Tap to review errors and retry.'
          : 'Review the error details below and retry.',
      semanticsLabel: isRemove
          ? 'Plugin removal failed'
          : 'Plugin deployment failed',
      singleLineTitle: forOverlay,
    );
  }

  if (failed > 0 || skipped > 0) {
    final verbDone = isRemove ? 'removed' : 'deployed';
    final parts = <String>[
      if (succeeded > 0) '$succeeded $verbDone',
      if (failed > 0) '$failed failed',
      if (skipped > 0) '$skipped skipped',
    ];
    final title = isRemove
        ? 'Removal finished with notes'
        : 'Deployment finished with notes';
    return StudioOperationStatus.attention(
      title: title,
      detail: forOverlay
          ? '${parts.join(' · ')} · Tap to review.'
          : '${parts.join(' · ')}. Review rows below.',
      semanticsLabel: title,
      dismissible: true,
      singleLineTitle: forOverlay,
    );
  }

  return null;
}

/// Provides the app-scoped [PluginDeployCoordinator] to deploy screens and
/// [PluginDeployLayout].
class PluginDeployScope extends InheritedNotifier<PluginDeployCoordinator> {
  const PluginDeployScope({
    super.key,
    required PluginDeployCoordinator coordinator,
    required this.openDeployPage,
    required super.child,
  }) : super(notifier: coordinator);

  final void Function(PluginDeployCoordinator coordinator) openDeployPage;

  static PluginDeployScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PluginDeployScope>();

  PluginDeployCoordinator get coordinator => notifier!;
}

/// Keeps a hovering multi-profile deploy status card above navigation while the
/// user browses elsewhere, without obstructing AppBar back buttons or chat
/// composers. Automatically hides while `AdminPluginDeployPage` is active.
class PluginDeployLayout extends StatelessWidget {
  const PluginDeployLayout({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = PluginDeployScope.maybeOf(context);
    if (scope == null) return child;
    final coordinator = scope.coordinator;
    final showCard = coordinator.showOverlayCard;
    final session = coordinator.activeSession;
    final status = showCard && session != null
        ? buildPluginDeployOperationStatus(
            session.state,
            elapsedSeconds: coordinator.elapsedSeconds,
            forOverlay: true,
          )
        : null;
    final hasCard = status != null;
    final isRemove = coordinator.activeMode == PluginMultiProfileMode.remove;

    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Overlay.wrap(
        child: SafeArea(
          top: hasCard,
          bottom: false,
          child: Column(
            children: [
              StudioOperationBanner(
                status: status,
                floating: true,
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.md,
                  WingSpacing.xs,
                  WingSpacing.md,
                  WingSpacing.sm,
                ),
                bannerKey: const ValueKey('plugin-deploy-overlay-card'),
                pulseBoxKey: const ValueKey('plugin-deploy-overlay-pulse-box'),
                settledBoxKey: const ValueKey(
                  'plugin-deploy-overlay-settled-box',
                ),
                successIndicatorKey: const ValueKey(
                  'plugin-deploy-overlay-success-icon',
                ),
                dismissKey: const ValueKey('plugin-deploy-overlay-dismiss'),
                dismissTooltip: isRemove
                    ? 'Dismiss removal status'
                    : 'Dismiss deploy status',
                onDismiss: session?.state.deploying == true
                    ? null
                    : coordinator.dismissFinished,
                onTap: hasCard ? () => scope.openDeployPage(coordinator) : null,
              ),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}
