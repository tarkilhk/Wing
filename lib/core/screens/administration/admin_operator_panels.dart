import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/operator_tools.dart';
import '../../models/profile_session_key.dart';
import '../../services/operator_tools_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/gateway_restart_status_panel.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';

bool _isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) >= 24;

Widget _buttonProgress(BuildContext context, String label, {Color? color}) =>
    SizedBox.square(
      dimension: 20,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: color,
        value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
        semanticsLabel: label,
      ),
    );

class _OperatorIconButton extends StatelessWidget {
  const _OperatorIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.busy = false,
    this.busyLabel,
    this.filled = false,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool busy;
  final String? busyLabel;
  final bool filled;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = IconButton.styleFrom(
      minimumSize: const Size.square(48),
      fixedSize: const Size.square(48),
      foregroundColor: color,
      shape: const RoundedRectangleBorder(borderRadius: WingRadius.control),
    );
    if (!busy && !filled && icon == Icons.refresh) {
      return StudioRefreshMorphButton(
        tooltip: tooltip,
        icon: icon,
        iconSize: 20,
        style: style,
        onPressed: onPressed,
      );
    }
    final child = busy
        ? _buttonProgress(
            context,
            busyLabel ?? tooltip,
            color: filled ? Theme.of(context).colorScheme.onPrimary : color,
          )
        : Icon(icon, size: 20);
    return StudioButtonPress(
      child: filled
          ? IconButton.filled(
              tooltip: tooltip,
              style: style,
              onPressed: busy ? null : onPressed,
              icon: child,
            )
          : IconButton(
              tooltip: tooltip,
              style: style,
              onPressed: busy ? null : onPressed,
              icon: child,
            ),
    );
  }
}

/// Compact gateway lifecycle row for Health -> Runtime & Gateway.
///
/// Displays current gateway state, active agents/sessions, icon-only
/// Start / Restart / Stop controls, and an inline HTTP 409 busy-stop
/// confirmation banner offering interrupt Confirm / Cancel.
class AdminGatewayControlsRow extends StatelessWidget {
  const AdminGatewayControlsRow({
    super.key,
    required this.session,
    this.onOpenSession,
  });

  final HealthOperatorToolsSession session;
  final Future<void> Function(ProfileSessionKey)? onOpenSession;

  @override
  Widget build(BuildContext sectionContext) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      final gateway = session.gateway;
      final large = _isLargeText(context);
      final statusColor = gateway == null
          ? tokens.muted
          : gateway.isDraining || gateway.busy
          ? tokens.warning
          : gateway.running
          ? tokens.success
          : tokens.muted;

      final title = gateway == null
          ? 'Gateway'
          : 'Gateway · ${gateway.displayState}';
      final subtitle = gateway != null
          ? '${gateway.activeAgents} ${gateway.activeAgents == 1 ? 'active agent' : 'active agents'} · '
                '${gateway.activeSessions} ${gateway.activeSessions == 1 ? 'session' : 'sessions'}'
          : session.loadingGateway
          ? 'Checking gateway status'
          : 'Gateway status unavailable';

      final headerCopy = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.router_outlined, size: 22, color: statusColor),
          ),
          const SizedBox(width: WingSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      );

      final startBusy =
          session.gatewayMutating &&
          session.activeGatewayAction == GatewayAction.start;
      final restartBusy =
          session.gatewayMutating &&
          session.activeGatewayAction == GatewayAction.restart;
      final stopBusy =
          session.gatewayMutating &&
          session.activeGatewayAction == GatewayAction.stop;

      final actions = Wrap(
        spacing: WingSpacing.xs,
        runSpacing: WingSpacing.xs,
        children: [
          _OperatorIconButton(
            key: const ValueKey('gateway-start-button'),
            icon: Icons.play_arrow_outlined,
            tooltip: 'Start gateway',
            busy: startBusy,
            busyLabel: 'Starting gateway',
            onPressed: session.gatewayMutating || gateway?.running == true
                ? null
                : () => unawaited(session.startGateway()),
          ),
          _OperatorIconButton(
            key: const ValueKey('gateway-restart-button'),
            icon: Icons.restart_alt,
            tooltip: 'Restart gateway',
            busy: restartBusy,
            busyLabel: 'Restarting gateway',
            onPressed: session.gatewayMutating
                ? null
                : () => unawaited(session.restartGateway()),
          ),
          _OperatorIconButton(
            key: const ValueKey('gateway-stop-button'),
            icon: Icons.stop_outlined,
            tooltip: 'Stop gateway',
            busy: stopBusy,
            busyLabel: 'Stopping gateway',
            color: gateway?.running == false ? null : tokens.danger,
            onPressed: session.gatewayMutating || gateway?.running == false
                ? null
                : () => unawaited(session.stopGateway()),
          ),
        ],
      );

      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (large) ...[
              headerCopy,
              const SizedBox(height: WingSpacing.xs),
              actions,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: headerCopy),
                  const SizedBox(width: WingSpacing.sm),
                  actions,
                ],
              ),
            if (session.stopNeedsInterruptConfirmation) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioErrorFrame(
                key: const ValueKey('gateway-stop-busy-banner'),
                severity: StudioErrorSeverity.noResult,
                child: Padding(
                  padding: const EdgeInsets.all(WingSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      StudioError(
                        'Active sessions are running',
                        detail:
                            session.stopBusyDetail ??
                            'Confirm to interrupt active sessions and stop the gateway.',
                        severity: StudioErrorSeverity.noResult,
                        framed: false,
                      ),
                      const SizedBox(height: WingSpacing.sm),
                      StudioFormActions(
                        cancelKey: const ValueKey(
                          'gateway-stop-interrupt-cancel',
                        ),
                        confirmKey: const ValueKey(
                          'gateway-stop-interrupt-confirm',
                        ),
                        cancelLabel: 'Cancel stop',
                        confirmLabel: 'Interrupt and stop gateway',
                        confirmIcon: Icons.check,
                        destructive: true,
                        busy: stopBusy,
                        progressLabel: 'Stopping gateway',
                        onCancel: session.dismissStopInterruptConfirmation,
                        onConfirm: () =>
                            unawaited(session.stopGateway(interrupt: true)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (session.restartObservation case final restart?
                when restart.isWaiting) ...[
              const SizedBox(height: WingSpacing.sm),
              GatewayRestartStatusPanel(
                observation: restart,
                checking: session.checkingRestartStatus,
                onCheckStatus: session.checkRestartStatus,
                checkSucceeded: () => session.gatewayError == null,
                onDismiss: session.dismissRestartObservation,
                connectionId: session.connectionId,
                connectionIdentity: session.connectionIdentity,
                onOpenSession: onOpenSession,
              ),
            ],
            if (session.gatewayError case final error?) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioRetryNotice(
                message: error,
                busy: session.loadingGateway,
                onRetry: () => unawaited(session.refreshGateway()),
              ),
            ],
            if (session.notice case final notice?) ...[
              const SizedBox(height: WingSpacing.xs),
              Text(
                notice,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Compact rollback checkpoint storage row for Health -> Host & Storage.
///
/// Shows total checkpoint storage size and session count, with an icon-only
/// prune action gated by a destructive confirmation [StudioDialog].
class AdminCheckpointsStorageRow extends StatelessWidget {
  const AdminCheckpointsStorageRow({super.key, required this.session});

  final HealthOperatorToolsSession session;

  Future<void> _confirmAndPrune(
    BuildContext context,
    CheckpointsStorageSummary? summary,
  ) async {
    final detail = summary == null || summary.isEmpty
        ? 'Prune stored rollback checkpoints on ${session.scopeLabel}?'
        : 'Prune ${summary.formatBytes} across ${summary.sessionCount} '
              '${summary.sessionCount == 1 ? 'session' : 'sessions'} '
              '(${summary.totalFiles} ${summary.totalFiles == 1 ? 'file' : 'files'})?';
    final confirmed = await adminConfirm(
      context,
      'Prune checkpoints',
      detail,
      action: 'Prune checkpoints',
      actionIcon: Icons.delete_sweep_outlined,
      destructive: true,
    );
    if (!confirmed) return;
    await session.pruneCheckpoints();
  }

  @override
  Widget build(BuildContext sectionContext) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final summary = session.checkpoints;
      final large = _isLargeText(context);
      final tokens = WingTokens.of(context);

      final subtitle = summary != null
          ? summary.isEmpty
                ? 'No checkpoints stored'
                : '${summary.formatBytes} · ${summary.sessionCount} '
                      '${summary.sessionCount == 1 ? 'session' : 'sessions'} · '
                      '${summary.totalFiles} ${summary.totalFiles == 1 ? 'file' : 'files'}'
          : session.loadingCheckpoints
          ? 'Checking checkpoint storage'
          : 'Checkpoint storage unavailable';

      final canPrune =
          !session.pruningCheckpoints &&
          !session.loadingCheckpoints &&
          summary != null &&
          !summary.isEmpty;

      final copy = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.history_outlined, size: 22),
          ),
          const SizedBox(width: WingSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Checkpoints',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      );

      final pruneButton = _OperatorIconButton(
        key: const ValueKey('checkpoints-prune-button'),
        icon: Icons.delete_sweep_outlined,
        tooltip: 'Prune checkpoints',
        busy: session.pruningCheckpoints,
        busyLabel: 'Pruning checkpoints',
        color: canPrune ? tokens.danger : null,
        onPressed: canPrune
            ? () => unawaited(_confirmAndPrune(context, summary))
            : null,
      );

      final retryButton = session.checkpointsError != null && summary == null
          ? _OperatorIconButton(
              icon: Icons.refresh,
              tooltip: 'Retry checkpoint storage',
              busy: session.loadingCheckpoints,
              busyLabel: 'Checking checkpoint storage',
              onPressed: session.loadingCheckpoints
                  ? null
                  : () => unawaited(session.refreshCheckpoints()),
            )
          : null;

      final actions = Wrap(
        spacing: WingSpacing.xs,
        runSpacing: WingSpacing.xs,
        children: [?retryButton, pruneButton],
      );

      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (large) ...[
              copy,
              const SizedBox(height: WingSpacing.xs),
              Align(alignment: AlignmentDirectional.centerEnd, child: actions),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: copy),
                  const SizedBox(width: WingSpacing.sm),
                  actions,
                ],
              ),
            if (summary != null && session.checkpointsError != null) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioRetryNotice(
                message: session.checkpointsError!,
                busy: session.loadingCheckpoints,
                onRetry: () => unawaited(session.refreshCheckpoints()),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Reusable DM Pairing & Access panel embedded inside Connections -> Messaging.
class AdminMessagingPairingSection extends StatelessWidget {
  const AdminMessagingPairingSection({super.key, required this.session});

  final MessagingPairingSession session;

  Future<void> _openApproveByCodeDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _PairingApproveCodeDialog(session: session),
    );
  }

  Future<void> _confirmRevoke(
    BuildContext context,
    PairingApprovedUser user,
  ) async {
    final confirmed = await adminConfirm(
      context,
      'Revoke pairing access',
      'Revoke ${user.displayUser} (${user.platform}) on ${session.scopeLabel}?',
      action: 'Revoke access',
      actionIcon: Icons.close,
      destructive: true,
    );
    if (!context.mounted || !confirmed) return;
    final current = context.widget;
    if (current is! AdminMessagingPairingSection ||
        !identical(current.session, session)) {
      return;
    }
    await session.revoke(user);
  }

  Future<void> _confirmClearPending(BuildContext context) async {
    final count = session.pending.length;
    final confirmed = await adminConfirm(
      context,
      'Clear pending requests',
      'Discard all $count pending pairing ${count == 1 ? 'request' : 'requests'}?',
      action: 'Clear pending',
      actionIcon: Icons.clear_all,
      destructive: true,
    );
    if (!context.mounted || !confirmed) return;
    final current = context.widget;
    if (current is! AdminMessagingPairingSection ||
        !identical(current.session, session)) {
      return;
    }
    await session.clearPending();
  }

  @override
  Widget build(BuildContext sectionContext) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      final pending = session.pending;
      final approved = session.approved;
      final large = _isLargeText(context);

      return Column(
        key: const ValueKey('messaging-pairing-section'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'DM Pairing & access',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              _OperatorIconButton(
                key: const ValueKey('pairing-section-approve-code'),
                icon: Icons.key_outlined,
                tooltip: 'Approve by pairing code',
                onPressed: session.mutating
                    ? null
                    : () => _openApproveByCodeDialog(context),
              ),
              _OperatorIconButton(
                key: const ValueKey('pairing-section-refresh'),
                icon: Icons.refresh,
                tooltip: 'Refresh pairing',
                busy: session.loading,
                busyLabel: 'Refreshing pairing',
                onPressed: session.busy
                    ? null
                    : () => unawaited(session.refresh()),
              ),
            ],
          ),
          const SizedBox(height: WingSpacing.xs),
          Text(
            'When someone new DMs your bot without being in an allowlist, Hermes sends them a one-time pairing code. Approve pending requests here, enter a code, or revoke paired users.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: WingSpacing.md),
          if (session.error case final error?) ...[
            StudioRetryNotice(
              message: error,
              busy: session.loading,
              onRetry: () => unawaited(session.refresh()),
            ),
            const SizedBox(height: WingSpacing.md),
          ],
          if (session.notice case final notice?) ...[
            Text(
              notice,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
            const SizedBox(height: WingSpacing.sm),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  'Pending requests (${pending.length})',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (pending.isNotEmpty)
                _OperatorIconButton(
                  key: const ValueKey('pairing-clear-pending-button'),
                  icon: Icons.clear_all,
                  tooltip: 'Clear pending requests',
                  busy: session.activeItemKey == 'clear-pending',
                  busyLabel: 'Clearing pending requests',
                  onPressed: session.mutating
                      ? null
                      : () => unawaited(_confirmClearPending(sectionContext)),
                ),
            ],
          ),
          const SizedBox(height: WingSpacing.xs),
          if (pending.isEmpty)
            const AdminNotice('No pending pairing requests.')
          else
            AdminGroup(
              children: [
                for (final request in pending)
                  _PairingPendingTile(
                    request: request,
                    large: large,
                    busy: session.activeItemKey == 'approve:${request.id}',
                    disabled:
                        session.mutating || !request.canApproveByRequestId,
                    onApprove: () => unawaited(
                      session.approve(
                        platform: request.platform,
                        requestId: request.id,
                      ),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: WingSpacing.md),
          Text(
            'Approved DM users (${approved.length})',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: WingSpacing.xs),
          if (approved.isEmpty)
            const AdminNotice(
              'No paired DM users yet. Users in your platform allowlist can already message your bot.',
            )
          else
            AdminGroup(
              children: [
                for (final user in approved)
                  _PairingApprovedTile(
                    user: user,
                    large: large,
                    busy:
                        session.activeItemKey ==
                        'revoke:${user.platform}:${user.userId}',
                    disabled: session.mutating,
                    onRevoke: () =>
                        unawaited(_confirmRevoke(sectionContext, user)),
                  ),
              ],
            ),
        ],
      );
    },
  );
}

class _OperatorActionTile extends StatelessWidget {
  const _OperatorActionTile({
    required this.title,
    required this.subtitle,
    required this.large,
    required this.trailing,
  });

  final String title;
  final String subtitle;
  final bool large;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 2),
        Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: WingSpacing.md,
        vertical: WingSpacing.sm,
      ),
      child: large
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                copy,
                const SizedBox(height: WingSpacing.xs),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: trailing,
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: copy),
                const SizedBox(width: WingSpacing.sm),
                trailing,
              ],
            ),
    );
  }
}

class _PairingPendingTile extends StatelessWidget {
  const _PairingPendingTile({
    required this.request,
    required this.large,
    required this.busy,
    required this.disabled,
    required this.onApprove,
  });

  final PairingPendingRequest request;
  final bool large;
  final bool busy;
  final bool disabled;
  final VoidCallback onApprove;

  @override
  Widget build(BuildContext context) {
    final details = [
      request.platform,
      if (request.userId.isNotEmpty) request.userId,
      if (request.ageMinutes != null) '${request.ageMinutes}m ago',
    ].join(' · ');

    return _OperatorActionTile(
      title: request.displayUser,
      subtitle: details,
      large: large,
      trailing: _OperatorIconButton(
        key: ValueKey('pairing-approve-${request.id}'),
        icon: Icons.check,
        tooltip: 'Approve ${request.displayUser}',
        filled: true,
        busy: busy,
        busyLabel: 'Approving ${request.displayUser}',
        onPressed: disabled ? null : onApprove,
      ),
    );
  }
}

class _PairingApprovedTile extends StatelessWidget {
  const _PairingApprovedTile({
    required this.user,
    required this.large,
    required this.busy,
    required this.disabled,
    required this.onRevoke,
  });

  final PairingApprovedUser user;
  final bool large;
  final bool busy;
  final bool disabled;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final details = [
      user.platform,
      if (user.userId.isNotEmpty) user.userId,
    ].join(' · ');

    return _OperatorActionTile(
      title: user.displayUser,
      subtitle: details,
      large: large,
      trailing: _OperatorIconButton(
        key: ValueKey('pairing-revoke-${user.platform}-${user.userId}'),
        icon: Icons.close,
        tooltip: 'Revoke ${user.displayUser}',
        color: tokens.danger,
        busy: busy,
        busyLabel: 'Revoking ${user.displayUser}',
        onPressed: disabled ? null : onRevoke,
      ),
    );
  }
}

class _PairingApproveCodeDialog extends StatefulWidget {
  const _PairingApproveCodeDialog({required this.session});

  final MessagingPairingSession session;

  @override
  State<_PairingApproveCodeDialog> createState() =>
      _PairingApproveCodeDialogState();
}

class _PairingApproveCodeDialogState extends State<_PairingApproveCodeDialog> {
  final _platform = TextEditingController();
  final _code = TextEditingController();
  bool _submitting = false;
  String? _validationError;

  @override
  void dispose() {
    _platform.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final platform = _platform.text.trim();
    final code = _code.text.trim();
    if (platform.isEmpty || code.isEmpty) {
      setState(() {
        _validationError = 'Enter both a platform and a pairing code.';
      });
      return;
    }
    setState(() {
      _submitting = true;
      _validationError = null;
    });
    final ok = await widget.session.approve(platform: platform, code: code);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final busy = _submitting || widget.session.mutating;
      final error = _validationError ?? widget.session.error;
      return PopScope(
        canPop: !busy,
        child: StudioDialog(
          scrollable: true,
          title: const Text('Approve by pairing code'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                viewportSelection(
                  TextFormField(
                    key: const ValueKey('pairing-code-platform-field'),
                    controller: _platform,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Platform',
                      hintText: 'telegram, discord, whatsapp…',
                    ),
                    selectionWidthStyle: .tight,
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
                viewportSelection(
                  TextFormField(
                    key: const ValueKey('pairing-code-value-field'),
                    controller: _code,
                    enabled: !busy,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Pairing code',
                    ),
                    selectionWidthStyle: .tight,
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: WingSpacing.md),
                  StudioError(error),
                ],
              ],
            ),
          ),
          actions: [
            StudioFormActions(
              cancelKey: const ValueKey('pairing-code-cancel'),
              confirmKey: const ValueKey('pairing-code-confirm'),
              cancelLabel: 'Cancel',
              confirmLabel: 'Approve pairing code',
              busy: busy,
              progressLabel: 'Approving pairing code',
              onCancel: busy ? null : () => Navigator.pop(context, false),
              onConfirm: busy ? null : _submit,
            ),
          ],
        ),
      );
    },
  );
}

/// Compact collapsible credential key pool section.
/// When [providerFilter] is provided, scopes both the displayed list and the
/// add dialog strictly to that canonical provider slug (e.g. `openai-api`).
class AdminCredentialPoolSection extends StatefulWidget {
  const AdminCredentialPoolSection({
    super.key,
    required this.session,
    this.initiallyExpanded = true,
    this.providerFilter,
    this.manualBackupsOnly = false,
    this.title = 'Credential key pool',
    this.emptyLabel = 'No pooled API keys configured.',
    this.onExpand,
  });

  final CredentialPoolSession session;
  final bool initiallyExpanded;
  final String? providerFilter;
  final bool manualBackupsOnly;
  final String title;
  final String emptyLabel;
  final VoidCallback? onExpand;

  @override
  State<AdminCredentialPoolSection> createState() =>
      _AdminCredentialPoolSectionState();
}

class _AdminCredentialPoolSectionState
    extends State<AdminCredentialPoolSection> {
  late bool _expanded = widget.initiallyExpanded;

  Future<void> _openAddKeyDialog() async {
    await showDialog<bool>(
      context: context,
      builder: (_) => _AddCredentialPoolKeyDialog(
        session: widget.session,
        fixedProvider: widget.providerFilter,
      ),
    );
  }

  Future<void> _confirmRemove(CredentialPoolEntry entry) async {
    final confirmed = await adminConfirm(
      context,
      'Remove pooled key',
      'Remove "${entry.label}" (${entry.provider}) from ${widget.session.scopeLabel}?',
      action: 'Remove pooled key',
      actionIcon: Icons.delete_outline,
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    await widget.session.removeKey(entry);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final tokens = WingTokens.of(context);
      final normalizedFilter = widget.providerFilter?.trim().toLowerCase();
      final entries = session.entries.where((e) {
        if (normalizedFilter != null &&
            normalizedFilter.isNotEmpty &&
            e.provider != normalizedFilter) {
          return false;
        }
        if (widget.manualBackupsOnly && !e.isManualBackup) {
          return false;
        }
        return true;
      }).toList();
      final large = _isLargeText(context);

      final countSummary = session.loading && !session.hasObservation
          ? 'Checking pooled keys'
          : widget.manualBackupsOnly
          ? '${entries.length} backup ${entries.length == 1 ? 'key' : 'keys'} for automatic rotation'
          : normalizedFilter != null && normalizedFilter.isNotEmpty
          ? '${entries.length} pooled ${entries.length == 1 ? 'key' : 'keys'} for automatic rotation'
          : '${entries.length} pooled ${entries.length == 1 ? 'key' : 'keys'}';

      final headerCopy = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 2),
          Text(countSummary, style: Theme.of(context).textTheme.bodySmall),
        ],
      );

      final headerActions = Wrap(
        spacing: WingSpacing.xs,
        runSpacing: WingSpacing.xs,
        children: [
          _OperatorIconButton(
            key: const ValueKey('credential-pool-refresh-button'),
            icon: Icons.refresh,
            tooltip: 'Refresh credential pool',
            busy: session.loading,
            busyLabel: 'Refreshing credential pool',
            onPressed: session.busy ? null : () => unawaited(session.refresh()),
          ),
          _OperatorIconButton(
            key: const ValueKey('credential-pool-add-button'),
            icon: Icons.add,
            tooltip: 'Add pooled API key',
            filled: true,
            onPressed: session.mutating ? null : _openAddKeyDialog,
          ),
          _OperatorIconButton(
            key: const ValueKey('credential-pool-toggle-button'),
            icon: _expanded ? Icons.expand_less : Icons.expand_more,
            tooltip: _expanded
                ? 'Collapse credential pool'
                : 'Expand credential pool',
            onPressed: () {
              final next = !_expanded;
              setState(() => _expanded = next);
              if (next) widget.onExpand?.call();
            },
          ),
        ],
      );

      return AdminGroup(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: WingSpacing.md,
              vertical: WingSpacing.sm,
            ),
            child: large
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerCopy,
                      const SizedBox(height: WingSpacing.xs),
                      headerActions,
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: headerCopy),
                      const SizedBox(width: WingSpacing.sm),
                      headerActions,
                    ],
                  ),
          ),
          if (_expanded) ...[
            if (session.error case final error?)
              Padding(
                padding: const EdgeInsets.all(WingSpacing.md),
                child: StudioRetryNotice(
                  message: error,
                  busy: session.loading,
                  onRetry: () => unawaited(session.refresh()),
                ),
              ),
            if (session.notice case final notice?)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.md,
                  WingSpacing.xs,
                  WingSpacing.md,
                  WingSpacing.xs,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    notice,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                  ),
                ),
              ),
            if (entries.isEmpty && !session.loading)
              Padding(
                padding: const EdgeInsets.all(WingSpacing.md),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    widget.emptyLabel,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              )
            else
              for (final entry in entries)
                _CredentialPoolEntryRow(
                  entry: entry,
                  large: large,
                  removing: session.removingKey == entry.identityKey,
                  disabled: session.mutating,
                  onRemove: () => unawaited(_confirmRemove(entry)),
                ),
          ],
        ],
      );
    },
  );
}

class _CredentialPoolEntryRow extends StatelessWidget {
  const _CredentialPoolEntryRow({
    required this.entry,
    required this.large,
    required this.removing,
    required this.disabled,
    required this.onRemove,
  });

  final CredentialPoolEntry entry;
  final bool large;
  final bool removing;
  final bool disabled;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final metadata = [
      entry.provider,
      if (entry.keyPreview.isNotEmpty) entry.keyPreview,
      '${entry.requestCount} ${entry.requestCount == 1 ? 'request' : 'requests'}',
      if (entry.lastStatus != null && entry.lastStatus!.isNotEmpty)
        entry.lastStatus!,
    ].join(' · ');

    return _OperatorActionTile(
      title: entry.label,
      subtitle: metadata,
      large: large,
      trailing: _OperatorIconButton(
        key: ValueKey('credential-pool-delete-${entry.provider}-${entry.index}'),
        icon: Icons.delete_outline,
        tooltip: 'Remove ${entry.label}',
        color: tokens.danger,
        busy: removing,
        busyLabel: 'Removing ${entry.label}',
        onPressed: disabled ? null : onRemove,
      ),
    );
  }
}

class _AddCredentialPoolKeyDialog extends StatefulWidget {
  const _AddCredentialPoolKeyDialog({
    required this.session,
    this.fixedProvider,
  });

  final CredentialPoolSession session;
  final String? fixedProvider;

  @override
  State<_AddCredentialPoolKeyDialog> createState() =>
      _AddCredentialPoolKeyDialogState();
}

class _AddCredentialPoolKeyDialogState
    extends State<_AddCredentialPoolKeyDialog> {
  late final _provider = TextEditingController(
    text: widget.fixedProvider ?? '',
  );
  final _apiKey = TextEditingController();
  final _label = TextEditingController();
  bool _obscureKey = true;
  bool _submitting = false;
  String? _validationError;

  bool get _hasFixedProvider =>
      widget.fixedProvider != null && widget.fixedProvider!.trim().isNotEmpty;

  @override
  void dispose() {
    _apiKey.clear();
    _provider.dispose();
    _apiKey.dispose();
    _label.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final provider = _hasFixedProvider
        ? widget.fixedProvider!.trim()
        : _provider.text.trim();
    final apiKey = _apiKey.text.trim();
    final label = _label.text.trim();
    if (provider.isEmpty || apiKey.isEmpty) {
      setState(() {
        _validationError = _hasFixedProvider
            ? 'Enter an API key.'
            : 'Enter both a provider and an API key.';
      });
      return;
    }
    setState(() {
      _submitting = true;
      _validationError = null;
    });
    final ok = await widget.session.addKey(
      provider: provider,
      apiKey: apiKey,
      label: label.isEmpty ? null : label,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) {
      _apiKey.clear();
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final busy = _submitting || widget.session.mutating;
      final error = _validationError ?? widget.session.error;
      return PopScope(
        canPop: !busy,
        child: StudioDialog(
          scrollable: true,
          title: Text(
            _hasFixedProvider ? 'Add backup API key' : 'Add pooled API key',
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_hasFixedProvider) ...[
                  viewportSelection(
                    TextFormField(
                      key: const ValueKey('credential-pool-provider-field'),
                      controller: _provider,
                      enabled: !busy,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Provider',
                        hintText: 'openai-api, anthropic, openrouter…',
                      ),
                      selectionWidthStyle: .tight,
                    ),
                  ),
                  const SizedBox(height: WingSpacing.md),
                ],
                viewportSelection(
                  TextFormField(
                    key: const ValueKey('credential-pool-key-field'),
                    controller: _apiKey,
                    enabled: !busy,
                    obscureText: _obscureKey,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'API key',
                      suffixIcon: StudioButtonPress(
                        child: IconButton(
                          tooltip: _obscureKey
                              ? 'Show API key'
                              : 'Hide API key',
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(48),
                            fixedSize: const Size.square(48),
                          ),
                          onPressed: () =>
                              setState(() => _obscureKey = !_obscureKey),
                          icon: Icon(
                            _obscureKey
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                    ),
                    selectionWidthStyle: .tight,
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
                viewportSelection(
                  TextFormField(
                    key: const ValueKey('credential-pool-label-field'),
                    controller: _label,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Label (optional)',
                    ),
                    selectionWidthStyle: .tight,
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: WingSpacing.md),
                  StudioError(error),
                ],
              ],
            ),
          ),
          actions: [
            StudioFormActions(
              cancelKey: const ValueKey('credential-pool-cancel-button'),
              confirmKey: const ValueKey('credential-pool-save-button'),
              cancelLabel: 'Cancel',
              confirmLabel: 'Add API key',
              busy: busy,
              progressLabel: 'Adding API key',
              onCancel: busy ? null : () => Navigator.pop(context, false),
              onConfirm: busy ? null : _submit,
            ),
          ],
        ),
      );
    },
  );
}

/// Compact profile archive (.zip) export/restore card for `AdminProfilesPage`.
class AdminProfileArchiveSection extends StatelessWidget {
  const AdminProfileArchiveSection({super.key, required this.session});

  final ProfileArchiveSession session;

  Future<void> _handleImport(BuildContext context) async {
    final picked = await session.pickArchiveFile();
    if (!context.mounted || picked == null) return;
    final confirmed = await adminConfirm(
      context,
      'Restore profile archive',
      'Restore "${picked.filename}" into ${session.profileName}? Existing profile files will be overwritten.',
      action: 'Restore archive',
      actionIcon: Icons.upload_outlined,
      destructive: true,
    );
    if (!context.mounted || !confirmed) return;
    await session.importArchive(
      bytes: picked.bytes,
      filename: picked.filename,
      force: true,
    );
  }

  @override
  Widget build(BuildContext sectionContext) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      final large = _isLargeText(context);

      final copy = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.folder_zip_outlined, size: 22),
          ),
          const SizedBox(width: WingSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Profile archive (.zip)',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  'Back up or restore ${session.profileName} configuration and data.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      );

      final actions = Wrap(
        spacing: WingSpacing.xs,
        runSpacing: WingSpacing.xs,
        children: [
          _OperatorIconButton(
            key: const ValueKey('profile-archive-export-button'),
            icon: Icons.download_outlined,
            tooltip: 'Export profile archive',
            busy: session.exporting,
            busyLabel: 'Exporting profile archive',
            onPressed: session.busy
                ? null
                : () => unawaited(session.exportArchive()),
          ),
          _OperatorIconButton(
            key: const ValueKey('profile-archive-import-button'),
            icon: Icons.upload_outlined,
            tooltip: 'Import profile archive',
            busy: session.importing,
            busyLabel: 'Importing profile archive',
            onPressed: session.busy
                ? null
                : () => unawaited(_handleImport(context)),
          ),
        ],
      );

      return AdminGroup(
        children: [
          Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (large) ...[
                  copy,
                  const SizedBox(height: WingSpacing.xs),
                  actions,
                ] else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: copy),
                      const SizedBox(width: WingSpacing.sm),
                      actions,
                    ],
                  ),
                if (session.error case final error?) ...[
                  const SizedBox(height: WingSpacing.sm),
                  StudioError(error),
                ],
                if (session.notice case final notice?) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Text(
                    notice,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    },
  );
}
