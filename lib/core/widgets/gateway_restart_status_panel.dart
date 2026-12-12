import 'dart:async';

import 'package:flutter/material.dart';

import '../models/gateway_restart_status.dart';
import '../models/profile_session_key.dart';
import '../theme/wing_theme.dart';
import 'studio_action_label.dart';
import 'studio_error.dart';

/// Shared status panel shown when Hermes accepts a gateway restart request
/// and holds it in a graceful drain while background work finishes.
class GatewayRestartStatusPanel extends StatelessWidget {
  const GatewayRestartStatusPanel({
    super.key,
    required this.observation,
    required this.checking,
    required this.onCheckStatus,
    this.checkSucceeded,
    required this.onDismiss,
    this.connectionId,
    this.connectionIdentity,
    this.onOpenSession,
  });

  final GatewayRestartObservation observation;
  final bool checking;
  final FutureOr<void> Function() onCheckStatus;
  final bool Function()? checkSucceeded;
  final VoidCallback onDismiss;
  final String? connectionId;
  final String? connectionIdentity;
  final Future<void> Function(ProfileSessionKey)? onOpenSession;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final buttonStyle = IconButton.styleFrom(
      minimumSize: const Size.square(48),
      fixedSize: const Size.square(48),
      shape: const RoundedRectangleBorder(borderRadius: WingRadius.control),
    );

    return StudioErrorFrame(
      key: const ValueKey('gateway-restart-waiting-banner'),
      severity: StudioErrorSeverity.noResult,
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            StudioError(
              observation.headline,
              detail: observation.waitGuidance,
              icon: Icons.hourglass_top_rounded,
              severity: StudioErrorSeverity.noResult,
              framed: false,
            ),
            if (observation.activeWork.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              Divider(height: 1, thickness: 1, color: tokens.border),
              for (var i = 0; i < observation.activeWork.length; i++) ...[
                if (i > 0)
                  Divider(height: 1, thickness: 1, color: tokens.border),
                _ActiveWorkRow(
                  work: observation.activeWork[i],
                  largeText: largeText,
                  buttonStyle: buttonStyle,
                  sessionKey:
                      onOpenSession != null &&
                          connectionId != null &&
                          connectionIdentity != null
                      ? observation.activeWork[i].sessionKeyFor(
                          connectionId: connectionId!,
                          connectionIdentity: connectionIdentity!,
                        )
                      : null,
                  onOpenSession: onOpenSession,
                ),
              ],
            ],
            const SizedBox(height: WingSpacing.sm),
            Wrap(
              spacing: WingSpacing.xs,
              runSpacing: WingSpacing.xs,
              alignment: WrapAlignment.end,
              children: [
                StudioCheckAction(
                  key: const ValueKey('gateway-restart-check-action'),
                  busy: checking,
                  onCheck: () async {
                    await onCheckStatus();
                    return checkSucceeded?.call() ?? true;
                  },
                  builder:
                      (
                        context, {
                        required busy,
                        required confirmed,
                        required onPressed,
                      }) => StudioButtonPress(
                        child: IconButton(
                          key: const ValueKey('gateway-restart-check-button'),
                          tooltip: 'Check restart status',
                          style: buttonStyle,
                          onPressed: onPressed,
                          icon: StudioCheckIcon(
                            icon: Icons.refresh,
                            size: 20,
                            busy: busy,
                            confirmed: confirmed,
                            busySemanticsLabel: 'Checking restart status',
                            confirmedSemanticsLabel: 'Restart status checked',
                          ),
                        ),
                      ),
                ),
                StudioButtonPress(
                  child: IconButton(
                    key: const ValueKey('gateway-restart-dismiss-button'),
                    tooltip: 'Keep waiting in background',
                    style: buttonStyle,
                    onPressed: onDismiss,
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveWorkRow extends StatelessWidget {
  const _ActiveWorkRow({
    required this.work,
    required this.largeText,
    required this.buttonStyle,
    required this.sessionKey,
    required this.onOpenSession,
  });

  final GatewayActiveWorkUnit work;
  final bool largeText;
  final ButtonStyle buttonStyle;
  final ProfileSessionKey? sessionKey;
  final Future<void> Function(ProfileSessionKey)? onOpenSession;

  IconData _kindIcon() => switch (work.kind.trim().toLowerCase()) {
    'chat' || 'session' || 'managed' => Icons.chat_bubble_outline,
    'cron' => Icons.schedule,
    'delegation' || 'subagent' => Icons.account_tree_outlined,
    'process' => Icons.terminal,
    _ => Icons.work_outline,
  };

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final openButton = sessionKey != null && onOpenSession != null
        ? StudioButtonPress(
            child: IconButton(
              tooltip: 'Open chat',
              style: buttonStyle,
              onPressed: () => onOpenSession!(sessionKey!),
              icon: const Icon(Icons.chat_bubble_outline, size: 20),
            ),
          )
        : null;

    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          work.displayTitle,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: tokens.onSurface,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          work.detailLine,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: tokens.muted),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WingSpacing.sm),
      child: largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: ExcludeSemantics(
                        child: Icon(_kindIcon(), size: 18, color: tokens.muted),
                      ),
                    ),
                    const SizedBox(width: WingSpacing.sm),
                    Expanded(child: copy),
                  ],
                ),
                if (openButton != null)
                  Align(alignment: Alignment.centerRight, child: openButton),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: ExcludeSemantics(
                    child: Icon(_kindIcon(), size: 18, color: tokens.muted),
                  ),
                ),
                const SizedBox(width: WingSpacing.sm),
                Expanded(child: copy),
                if (openButton != null) ...[
                  const SizedBox(width: WingSpacing.xs),
                  openButton,
                ],
              ],
            ),
    );
  }
}
