import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/remote_agent.dart';
import '../presentation/tool_activity_details.dart';
import '../services/remote_agents_session.dart';
import '../theme/oklch_color.dart';
import '../theme/wing_theme.dart';
import 'activity/activity_detail_actions.dart';
import 'anchored_expansion_tile.dart';
import 'remote_agent_avatar.dart';
import 'studio_error.dart';
import 'studio_loading.dart';
import 'tool_activity_details.dart';

/// Concise summary of active/uncertain/failed remote delegations for the
/// Background work dock header.
String remoteDelegationsSummary(
  List<RemoteDelegation> delegations, {
  String? error,
}) {
  if (delegations.isEmpty) {
    return error != null ? 'Remote delegations unavailable' : '';
  }
  if (error != null) {
    return 'Last received remote delegations';
  }
  final needsInputCount = delegations.where((item) => item.needsInput).length;
  final unknownCount = delegations
      .where((item) => item.isUnknownOutcome)
      .length;
  final parts = <String>[
    '${delegations.length} remote ${delegations.length == 1 ? 'delegation' : 'delegations'}',
    if (needsInputCount > 0) '$needsInputCount needs input',
    if (unknownCount > 0) '$unknownCount unknown',
  ];
  return parts.join(' · ');
}

/// Passive shared-family rows for session-scoped or host-scoped remote
/// delegations inside the Background drawer. Reads and navigation stay with
/// their owners.
class RemoteDelegationsPanel extends StatelessWidget {
  const RemoteDelegationsPanel({
    super.key,
    required this.session,
    this.onFollowUp,
    this.onOpenAgent,
  });

  final RemoteAgentsSession session;
  final ValueChanged<RemoteFollowUpContext>? onFollowUp;
  final ValueChanged<String>? onOpenAgent;

  RemoteAgentAppearance? _appearanceFor(String agent) {
    final agents = session.config?.agents;
    if (agents == null) return null;
    for (final item in agents) {
      if (item.agent == agent) return item.appearance;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final delegations = session.delegations;
      final error = session.delegationsError;
      final busy = session.loadingDelegations;
      if (delegations.isEmpty && error == null && !busy) {
        return const SizedBox.shrink();
      }
      return StudioLoadingRegion(
        busy: busy,
        available: true,
        label: 'Refreshing remote delegations',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: WingSpacing.sm),
                child: StudioError(
                  error,
                  stacked: MediaQuery.textScalerOf(context).scale(14) > 21,
                  action: StudioRefreshMorphButton(
                    key: const ValueKey('remote-delegations-retry'),
                    tooltip: 'Retry',
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      maximumSize: const Size.square(48),
                    ),
                    onPressed: busy
                        ? null
                        : () => unawaited(
                            session.refreshDelegations(explicit: true),
                          ),
                    icon: Icons.refresh,
                    iconSize: 20,
                  ),
                ),
              ),
            for (final delegation in delegations)
              _RemoteDelegationRow(
                key: ValueKey(('remote-delegation', delegation.id)),
                delegation: delegation,
                stale: error != null,
                appearance: _appearanceFor(delegation.agent),
                avatarBytes: session.avatarFor(delegation.agent),
                onFollowUp: delegation.needsInput && onFollowUp != null
                    ? () => onFollowUp!(
                        RemoteFollowUpContext(
                          agent: delegation.agent,
                          requestId: delegation.id,
                          preview: delegation.question?.trim().isNotEmpty == true
                              ? delegation.question!.trim()
                              : delegation.summaryPreview.isNotEmpty
                              ? delegation.summaryPreview
                              : delegation.taskPreview,
                        ),
                      )
                    : null,
                onOpenAgent: onOpenAgent == null
                    ? null
                    : () => onOpenAgent!(delegation.agent),
              ),
          ],
        ),
      );
    },
  );
}

class _RemoteDelegationRow extends StatelessWidget {
  const _RemoteDelegationRow({
    super.key,
    required this.delegation,
    required this.stale,
    required this.appearance,
    required this.avatarBytes,
    this.onFollowUp,
    this.onOpenAgent,
  });

  final RemoteDelegation delegation;
  final bool stale;
  final RemoteAgentAppearance? appearance;
  final Uint8List? avatarBytes;
  final VoidCallback? onFollowUp;
  final VoidCallback? onOpenAgent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final local = delegation.updatedAt.toLocal();
    final material = MaterialLocalizations.of(context);
    final updated =
        '${material.formatShortDate(local)} · ${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';

    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: RemoteAgentAvatar(
            name: delegation.agent,
            appearance: appearance,
            imageBytes: avatarBytes,
            size: 30,
          ),
        ),
        const SizedBox(width: WingSpacing.sm),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: WingSpacing.sm,
                runSpacing: WingSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    delegation.agent,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: tokens.onSurface,
                    ),
                  ),
                  _DelegationStatusPill(
                    delegation: delegation,
                    stale: stale,
                    tokens: tokens,
                  ),
                ],
              ),
              if (delegation.isUnknownOutcome) ...[
                const SizedBox(height: WingSpacing.xs),
                Text(
                  'Outcome unknown — the remote agent may already have acted. Do not resend blindly.',
                  key: ValueKey(('remote-delegation-unknown', delegation.id)),
                  style: tokens.typography.label.copyWith(
                    color: readableForeground(
                      tokens.warning,
                      [tokens.surface],
                      tokens.brightness,
                      minimum: 4.5,
                    ),
                  ),
                ),
              ] else if (delegation.needsInput &&
                  delegation.question?.trim().isNotEmpty == true) ...[
                const SizedBox(height: WingSpacing.xs),
                Text(
                  delegation.question!.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.typography.label.copyWith(
                    color: tokens.onSurface,
                  ),
                ),
              ] else if (delegation.isFailed &&
                  delegation.failureDetail != null) ...[
                const SizedBox(height: WingSpacing.xs),
                Text(
                  delegation.failureDetail!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.typography.label.copyWith(
                    color: tokens.onSurface,
                  ),
                ),
              ] else if (delegation.taskPreview.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.xs),
                Text(
                  delegation.taskPreview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.typography.label.copyWith(color: tokens.muted),
                ),
              ],
            ],
          ),
        ),
        if (onFollowUp != null)
          StudioButtonPress(
            child: IconButton(
              key: ValueKey(('remote-delegation-follow-up', delegation.id)),
              tooltip: 'Follow up with ${delegation.agent}',
              style: IconButton.styleFrom(
                minimumSize: const Size.square(48),
                maximumSize: const Size.square(48),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
              ),
              onPressed: onFollowUp,
              icon: const Icon(Icons.reply_outlined, size: 18),
            ),
          ),
      ],
    );

    final details = ActivityDetailsCard(
      children: [
        if (delegation.taskPreview.isNotEmpty)
          ActivityDetailSection(
            block: ToolDetailBlock(
              label: 'Task',
              text: delegation.taskPreview,
              copyable: false,
            ),
          ),
        if (delegation.question case final question?
            when question.trim().isNotEmpty)
          ActivityDetailSection(
            block: ToolDetailBlock(
              label: 'Question',
              text: question.trim(),
              copyable: false,
            ),
          ),
        if (delegation.summaryPreview.isNotEmpty)
          ActivityDetailSection(
            block: ToolDetailBlock(
              label: delegation.isFailed ? 'Failure' : 'Summary',
              text: delegation.summaryPreview,
              copyable: false,
            ),
          ),
        if (delegation.pollError case final pollError?
            when pollError.trim().isNotEmpty &&
                pollError.trim() != delegation.summaryPreview)
          ActivityDetailSection(
            block: ToolDetailBlock(
              label: 'Error',
              text: pollError.trim(),
              copyable: false,
            ),
          ),
        if (delegation.statusText case final statusText?
            when statusText.trim().isNotEmpty &&
                statusText.trim() != delegation.summaryPreview)
          ActivityDetailSection(
            block: ToolDetailBlock(
              label: 'Last status',
              text: statusText.trim(),
              copyable: false,
            ),
          ),
        ActivityDetailSection(
          initiallyCollapsed: true,
          viewable: false,
          block: ToolDetailBlock(
            label: 'Raw details',
            text: [
              'Request ID: ${delegation.id}',
              if (delegation.remoteTaskId case final remoteId?
                  when remoteId.isNotEmpty && remoteId != delegation.id)
                'Remote task ID: $remoteId',
              'Origin profile: ${delegation.originProfile}',
              'Delivery status: ${delegation.deliveryStatus.name}',
              if (delegation.reportOutcome case final outcome?)
                'Report outcome: ${outcome.wireValue}',
              if (delegation.deliveryMode case final mode? when mode.isNotEmpty)
                'Delivery mode: $mode',
              if (delegation.pollState case final poll? when poll.isNotEmpty)
                'Poll state: $poll',
              'Created: ${delegation.createdAt.toIso8601String()}',
              'Updated: ${delegation.updatedAt.toIso8601String()}',
              if (delegation.lastCheckedAt case final checked?)
                'Last checked: ${checked.toIso8601String()}',
            ].join('\n'),
            format: ToolDetailFormat.source,
            secondary: true,
            copyable: false,
          ),
        ),
        ActivityDetailStatus(
          label: 'Updated $updated',
          icon: Icons.schedule_outlined,
          actions: [
            if (onFollowUp != null)
              ActivityDetailAction(
                label: 'Follow up with ${delegation.agent}',
                icon: Icons.reply_outlined,
                onPressed: onFollowUp,
              ),
            if (onOpenAgent != null)
              ActivityDetailAction(
                label: 'Open ${delegation.agent}',
                icon: Icons.public,
                onPressed: onOpenAgent,
              ),
          ],
        ),
      ],
    );

    return IconTheme.merge(
      data: const IconThemeData(size: 16),
      child: ListTileTheme.merge(
        minVerticalPadding: 0,
        horizontalTitleGap: 8,
        child: AnchoredExpansionTile(
          minTileHeight: 48,
          tilePadding: const EdgeInsets.symmetric(vertical: WingSpacing.xs),
          childrenPadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: header,
          children: [details],
        ),
      ),
    );
  }
}

class _DelegationStatusPill extends StatelessWidget {
  const _DelegationStatusPill({
    required this.delegation,
    required this.stale,
    required this.tokens,
  });

  final RemoteDelegation delegation;
  final bool stale;
  final WingTokens tokens;

  @override
  Widget build(BuildContext context) {
    final dark = tokens.brightness == Brightness.dark;
    final Color accent;
    final Color background;
    if (delegation.isFailed) {
      accent = tokens.danger;
      background = tokens.dangerSurface;
    } else if (delegation.needsInput || delegation.isUnknownOutcome) {
      accent = tokens.warning;
      background = tokens.warningSurface;
    } else if (delegation.isWorking) {
      accent = Theme.of(context).colorScheme.primary;
      background = Color.lerp(tokens.raised, accent, dark ? 0.22 : 0.12)!;
    } else {
      accent = tokens.success;
      background = Color.lerp(tokens.raised, tokens.success, dark ? 0.20 : 0.12)!;
    }
    final border = Color.lerp(tokens.border, accent, dark ? 0.55 : 0.45)!;
    final textColor = readableForeground(
      accent,
      [background],
      tokens.brightness,
      minimum: 4.5,
    );
    final label = stale
        ? 'Last received: ${delegation.statusLabel}'
        : delegation.statusLabel;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: WingRadius.control,
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: tokens.typography.label.copyWith(
          color: textColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
