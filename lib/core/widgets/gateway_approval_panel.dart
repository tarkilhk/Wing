import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/gateway_approval.dart';
import '../theme/wing_theme.dart';
import 'chat_working_border.dart';
import 'selection_viewport.dart';
import 'source_code_text.dart';
import 'studio_error.dart';
import 'studio_form_actions.dart';
import 'studio_loading.dart';
import 'studio_selection_tile.dart';

/// Exact command review shared by chat, bot, group and notification approvals.
/// Completed request receipts belong to Activity; live review stays visible.
class ApprovalRequestDetails extends StatelessWidget {
  const ApprovalRequestDetails({
    super.key,
    required this.request,
    this.compactBoundary = false,
    this.showDetailsDisclosure = true,
    this.codeMaxHeight = 148,
    this.wrapCode = true,
    this.interactiveCode = true,
    this.beforeSubject,
  });

  final GatewayApprovalRequest request;
  final bool compactBoundary;
  final bool showDetailsDisclosure;
  final double codeMaxHeight;
  final bool wrapCode;
  final bool interactiveCode;
  final Widget? beforeSubject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!request.valid) ...[
          const StudioError(
            'This request does not name a valid target. Access cannot be allowed.',
            framed: false,
          ),
          const SizedBox(height: 8),
        ],
        if (request.hasNonLocalRunsOn) ...[
          _ApprovalRunsOnSection(
            runsOn: request.runsOn!,
            boundary: request.boundary,
            compact: compactBoundary,
            guardDescription: !request.isSchedule && request.description.isNotEmpty
                ? request.description
                : null,
          ),
          const SizedBox(height: 8),
        ] else if (request.boundary != null) ...[
          _ApprovalBoundarySection(
            boundary: request.boundary!,
            compact: compactBoundary,
            guardDescription: !request.isSchedule && request.description.isNotEmpty
                ? request.description
                : null,
          ),
          const SizedBox(height: 8),
        ],
        if (beforeSubject case final slot?) ...[
          slot,
          const SizedBox(height: 8),
        ],
        if (request.isSchedule) ...[
          if (request.displaySubject.isNotEmpty)
            viewportSelection(
              SelectableText(
                request.displaySubject,
                selectionWidthStyle: .tight,
              ),
            ),
          if (request.hasEditChanges) ...[
            if (request.displaySubject.isNotEmpty) const SizedBox(height: 8),
            _ApprovalEditChangesSection(changes: request.editChanges),
          ] else if (request.displaySubject.isEmpty &&
              request.edit != null &&
              request.edit!.isNotEmpty)
            Text(
              request.edit!.entries
                  .map((e) => '${e.key}: ${e.value}')
                  .join('\n'),
              style: theme.textTheme.bodyMedium,
            ),
        ] else if (request.isSpend) ...[
          if (request.command.trim().isNotEmpty)
            viewportSelection(
              SelectableText(
                request.command.trim(),
                key: const Key('approval-spend-target'),
                style: theme.textTheme.titleSmall,
                selectionWidthStyle: .tight,
              ),
            ),
          if (request.description.trim().isNotEmpty &&
              request.description.trim() != request.command.trim()) ...[
            if (request.command.trim().isNotEmpty) const SizedBox(height: 6),
            _RecessedSurface(
              child: viewportSelection(
                SelectableText(
                  request.description.trim(),
                  key: const Key('approval-spend-description'),
                  style: theme.textTheme.bodyMedium,
                  selectionWidthStyle: .tight,
                ),
              ),
            ),
          ],
        ] else if (request.fileDiff case final change?) ...[
          viewportSelection(
            SelectableText(change.path, style: theme.textTheme.titleSmall),
          ),
          if (change.partial)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Partial preview · Some changes are omitted.',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          const SizedBox(height: 6),
          _RecessedSurface(child: WingFileDiff(change.diff)),
          if (showDetailsDisclosure)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Original request'),
              children: [
                viewportSelection(SelectableText(request.displaySubject)),
              ],
            ),
        ] else if (request.kind == GatewayApprovalKind.command) ...[
          _ApprovalCodeBox(
            code: request.displaySubject,
            language: request.highlightLanguage,
            maxHeight: codeMaxHeight,
            wrap: wrapCode,
            interactive: interactiveCode,
          ),
        ] else ...[
          viewportSelection(
            SelectableText(
              request.displaySubject,
              selectionWidthStyle: .tight,
            ),
          ),
          if (request.isSandbox) ...[
            if (request.accessLabel case final access?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(access, style: muted),
              ),
            if (request.label case final label? when label.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(GatewayApprovalRequest.displayName(label)),
              ),
            if (request.risk case final risk? when risk.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  GatewayApprovalRequest.displayName(risk),
                  style: muted,
                ),
              ),
          ],
        ],
        if (request.effect case final effect?) ...[
          const SizedBox(height: 8),
          _ApprovalEffectSection(effect: effect),
        ],
        if (request.why case final why? when why.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            why,
            key: const Key('approval-why'),
            style: muted,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        if (showDetailsDisclosure &&
            !compactBoundary &&
            !request.isSchedule &&
            !request.isSpend &&
            request.description.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Hermes request details'),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(request.description, style: muted),
              ),
            ],
          ),
      ],
    );
  }
}

class _RecessedSurface extends StatelessWidget {
  const _RecessedSurface({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: child,
    );
  }
}

class _ApprovalEditChangesSection extends StatelessWidget {
  const _ApprovalEditChangesSection({required this.changes});

  final List<GatewayApprovalEditChange> changes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final labelStyle = tokens.typography.label.copyWith(color: tokens.muted);
    final beforeStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.muted,
      decoration: TextDecoration.lineThrough,
    );
    final afterStyle = theme.textTheme.bodyMedium?.copyWith(
      color: tokens.onSurface,
    );
    return _RecessedSurface(
      child: Column(
        key: const Key('approval-edit-changes'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < changes.length; i++) ...[
            if (i > 0) Divider(height: 14, color: tokens.border),
            Text(changes[i].field, style: labelStyle),
            const SizedBox(height: 2),
            if (changes[i].before != null)
              viewportSelection(
                SelectableText(
                  changes[i].before!,
                  style: beforeStyle,
                  selectionWidthStyle: .tight,
                ),
              ),
            if (changes[i].after != null)
              viewportSelection(
                SelectableText(
                  changes[i].after!,
                  style: afterStyle,
                  selectionWidthStyle: .tight,
                ),
              )
            else if (changes[i].before != null)
              Text(
                'Removed',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _ApprovalCodeBox extends StatefulWidget {
  const _ApprovalCodeBox({
    required this.code,
    required this.language,
    required this.maxHeight,
    required this.wrap,
    this.interactive = true,
  });

  final String code;
  final String? language;
  final double maxHeight;
  final bool wrap;
  final bool interactive;

  @override
  State<_ApprovalCodeBox> createState() => _ApprovalCodeBoxState();
}

class _ApprovalCodeBoxState extends State<_ApprovalCodeBox> {
  bool _overflowing = false;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final codeView = SourceCodeText(
      text: widget.code,
      language: widget.language,
      wrap: widget.wrap,
      maxHeight: widget.maxHeight,
      style: tokens.typography.mono.copyWith(
        height: 1.45,
        color: tokens.onSurface,
      ),
      onOverflowChanged: (overflow) {
        if (mounted && _overflowing != overflow) {
          setState(() => _overflowing = overflow);
        }
      },
    );
    return Container(
      key: const Key('approval-code-box'),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: widget.interactive
                ? codeView
                : IgnorePointer(child: codeView),
          ),
          if (_overflowing)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 22,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        tokens.surface.withValues(alpha: 0),
                        tokens.surface.withValues(alpha: 0.92),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ApprovalRunsOnSection extends StatelessWidget {
  const _ApprovalRunsOnSection({
    required this.runsOn,
    this.boundary,
    this.compact = false,
    this.guardDescription,
  });

  final String runsOn;
  final GatewayApprovalBoundary? boundary;
  final bool compact;
  final String? guardDescription;

  static String _labelFor(String runsOn) => switch (runsOn) {
    'device' => 'Runs on your computer',
    'ssh' => 'Runs on SSH host',
    'docker' => 'Runs in Docker container',
    'modal' ||
    'managed_modal' ||
    'daytona' ||
    'vercel_sandbox' => 'Runs in cloud sandbox',
    _ => 'Runs in $runsOn environment',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDevice = runsOn == 'device';
    final label = _labelFor(runsOn);
    final hint = isDevice
        ? 'Outside where the agent runs.'
        : 'Mounted files may be affected.';
    return Column(
      key: const Key('approval-runs-on'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                isDevice ? Icons.computer_outlined : Icons.dns_outlined,
                size: 16,
                color: isDevice
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: isDevice
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    TextSpan(
                      text: ' · $hint',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (boundary != null) ...[
          const SizedBox(height: 6),
          _ApprovalBoundarySection(
            boundary: boundary!,
            compact: compact,
            guardDescription: guardDescription,
          ),
        ],
      ],
    );
  }
}

class _ApprovalBoundarySection extends StatefulWidget {
  const _ApprovalBoundarySection({
    required this.boundary,
    this.compact = false,
    this.guardDescription,
  });

  final GatewayApprovalBoundary boundary;
  final bool compact;
  final String? guardDescription;

  @override
  State<_ApprovalBoundarySection> createState() =>
      _ApprovalBoundarySectionState();
}

class _ApprovalBoundarySectionState extends State<_ApprovalBoundarySection> {
  bool _expanded = false;

  static String _availabilityLabel(String value) => switch (value) {
    'verified' => 'Verified',
    'configured' => 'Configured',
    'unavailable' => 'Unavailable',
    _ => 'Unknown',
  };

  static String _filesLabel(GatewayApprovalBoundaryMounts mounts) {
    final base = switch (mounts.scope) {
      'host' => 'Entire host',
      'device' => 'Your whole computer',
      'listed' =>
        mounts.paths == null
            ? 'Not reported'
            : mounts.paths!.isEmpty
            ? 'No folders mounted'
            : mounts.moreCount != null && mounts.moreCount! > 0
            ? '${mounts.paths!.join(', ')}, +${mounts.moreCount} more'
            : mounts.paths!.join(', '),
      _ => 'Not reported',
    };
    return mounts.hostAccess == true ? '$base · host access' : base;
  }

  static String _networkLabel(String policy) => switch (policy) {
    'unrestricted' => 'No sandbox limit',
    'on' => 'On',
    'off' => 'Off',
    _ => 'Not reported',
  };

  static String _compactNetworkLabel(String policy) => switch (policy) {
    'unrestricted' => 'No net limit',
    'on' => 'Network on',
    'off' => 'Network off',
    _ => 'Network unknown',
  };

  Widget _factRow(
    BuildContext context,
    String label,
    String value, {
    String? source,
  }) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final valueStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface,
    );
    final sourceStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final enlarged = MediaQuery.textScalerOf(context).scale(14) > 18;
    if (enlarged) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: labelStyle),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: value, style: valueStyle),
                  if (source != null)
                    TextSpan(text: ' · $source', style: sourceStyle),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(width: 72, child: Text(label, style: labelStyle)),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: value, style: valueStyle),
                  if (source != null)
                    TextSpan(text: ' · $source', style: sourceStyle),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fullDetails(BuildContext context) {
    final boundary = widget.boundary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.guardDescription case final desc? when desc.isNotEmpty)
          _factRow(context, 'Flagged', desc),
        _factRow(
          context,
          'Where',
          boundary.host == 'device' ? 'Your computer' : 'Agent tool host',
        ),
        _factRow(
          context,
          'Available',
          _availabilityLabel(boundary.availability),
        ),
        _factRow(
          context,
          'Files',
          _filesLabel(boundary.mounts),
          source: boundary.mounts.source,
        ),
        _factRow(
          context,
          'Network',
          _networkLabel(boundary.network.policy),
          source: boundary.network.source,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final boundary = widget.boundary;
    final tokens = WingTokens.of(context);
    if (!widget.compact) {
      return Column(
        key: const Key('approval-boundary'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (boundary.unavailable) ...[
            const StudioError(
              'Unavailable right now. This command will not run.',
              key: Key('approval-boundary-unavailable'),
              icon: Icons.warning_amber_rounded,
              framed: false,
            ),
            const SizedBox(height: 6),
          ],
          _fullDetails(context),
        ],
      );
    }

    final hostBroad =
        boundary.mounts.scope == 'host' ||
        boundary.mounts.scope == 'device' ||
        boundary.mounts.hostAccess == true;
    final netBroad = boundary.network.policy == 'unrestricted';

    return Column(
      key: const Key('approval-boundary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (boundary.unavailable) ...[
          const StudioError(
            'Unavailable right now. This command will not run.',
            key: Key('approval-boundary-unavailable'),
            icon: Icons.warning_amber_rounded,
            framed: false,
          ),
          const SizedBox(height: 6),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  _BoundaryPill(
                    label: boundary.host == 'device'
                        ? 'Your computer'
                        : 'Host',
                    caution: boundary.host == 'device',
                  ),
                  _BoundaryPill(
                    label: _filesLabel(boundary.mounts),
                    caution: hostBroad,
                  ),
                  _BoundaryPill(
                    label: _compactNetworkLabel(boundary.network.policy),
                    caution: netBroad,
                  ),
                ],
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                key: const Key('approval-boundary-toggle'),
                tooltip: _expanded
                    ? 'Hide environment details'
                    : 'Show environment details',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                padding: EdgeInsets.zero,
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: tokens.muted,
                ),
              ),
            ),
          ],
        ),
        if (_expanded) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: WingRadius.control,
              border: Border.all(color: tokens.border),
            ),
            child: _fullDetails(context),
          ),
        ],
      ],
    );
  }
}

class _BoundaryPill extends StatelessWidget {
  const _BoundaryPill({required this.label, this.caution = false});

  final String label;
  final bool caution;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: caution ? tokens.warningSurface : tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(
          color: caution
              ? tokens.blocked.withValues(alpha: 0.48)
              : tokens.border,
        ),
      ),
      child: Text(
        label,
        style: tokens.typography.label.copyWith(
          fontSize: 11,
          color: caution ? tokens.warning : tokens.muted,
        ),
      ),
    );
  }
}

class _ApprovalEffectSection extends StatelessWidget {
  const _ApprovalEffectSection({required this.effect});

  final GatewayApprovalEffect effect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final valueStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface,
    );
    final targetLabel = switch (effect.action) {
      'draft' => 'Draft for',
      'delete' => 'Deletes in',
      _ => 'Sends to',
    };
    final recipients = effect.recipients.isNotEmpty
        ? effect.recipients.join(', ')
        : 'Recipients not read by Hermes';
    final account = effect.account ?? 'Signed-in account (unknown)';
    final reversibilityText = switch (effect.reversible) {
      true => 'Can be undone.',
      false => 'Cannot be undone.',
      null => 'Unknown whether this can be undone.',
    };
    final summaryLine = effect.action == 'draft'
        ? 'Saved as a draft. Nothing is sent. $reversibilityText'
        : reversibilityText;

    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(width: 72, child: Text(label, style: labelStyle)),
          Expanded(child: Text(value, style: valueStyle)),
        ],
      ),
    );

    return Container(
      key: const Key('approval-effect'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row(targetLabel, recipients),
          row('Acts as', account),
          if (effect.unreadable.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 2),
              child: Text(
                'Not read by Hermes: ${effect.unreadable.join(', ')}',
                key: const Key('approval-effect-unreadable'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              summaryLine,
              style: theme.textTheme.bodySmall?.copyWith(
                color: effect.reversible == false
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
                fontWeight: effect.reversible == false
                    ? FontWeight.w600
                    : FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ApprovalAuditCard extends StatelessWidget {
  const _ApprovalAuditCard({
    required this.auditState,
    required this.expandedDetails,
    this.onRetry,
    this.onRunAudit,
  });

  final ApprovalAuditState auditState;
  final bool expandedDetails;
  final VoidCallback? onRetry;
  final VoidCallback? onRunAudit;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);

    if (auditState.status == ApprovalAuditStatus.idle) {
      if (!expandedDetails || onRunAudit == null) {
        return const SizedBox.shrink();
      }
      return Container(
        key: const Key('approval-audit-idle'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: WingRadius.control,
          border: Border.all(color: tokens.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Short command · Audit runs on demand.',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
            StudioRefreshMorphButton(
              tooltip: 'Audit command',
              icon: Icons.manage_search_rounded,
              iconSize: 20,
              color: tokens.accent,
              onPressed: onRunAudit,
            ),
          ],
        ),
      );
    }

    if (auditState.isLoading) {
      return ChatWorkingBorder(
        working: true,
        color: tokens.accent,
        child: Container(
          key: const Key('approval-audit-loading'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: WingRadius.control,
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 14,
                    color: tokens.accent,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      expandedDetails ? 'INDEPENDENT AUDIT' : 'SCRIPT AUDIT',
                      style: tokens.typography.label.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: tokens.accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              StudioSkeletonLine(
                style: theme.textTheme.bodySmall,
                widthFactor: 0.94,
                semanticsLabel: 'Auditing command',
              ),
              const SizedBox(height: 6),
              StudioSkeletonLine(
                style: theme.textTheme.bodySmall,
                widthFactor: 0.72,
              ),
              const SizedBox(height: 8),
              const Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  StudioSkeletonBar(width: 96, height: 18, radius: 4),
                  StudioSkeletonBar(width: 82, height: 18, radius: 4),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (auditState.status == ApprovalAuditStatus.failed) {
      return Container(
        key: const Key('approval-audit-error'),
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: WingRadius.control,
          border: Border.all(color: tokens.border),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, size: 15, color: tokens.warning),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                auditState.error ??
                    'Script audit unavailable · Review raw command below',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
            if (onRetry != null)
              StudioRefreshMorphButton(
                tooltip: 'Retry script audit',
                iconSize: 18,
                onPressed: onRetry,
              ),
          ],
        ),
      );
    }

    final result = auditState.result!;
    final mismatch = result.intentMatch == ApprovalAuditIntentMatch.mismatch;
    final matches =
        !result.partial &&
        result.intentMatch == ApprovalAuditIntentMatch.matches;
    final partialNotice = result.partial && !mismatch;

    return Container(
      key: const Key('approval-audit-ready'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: mismatch ? tokens.dangerSurface : tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(
          color: mismatch
              ? tokens.danger.withValues(alpha: 0.55)
              : tokens.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    mismatch
                        ? Icons.warning_amber_rounded
                        : Icons.verified_user_outlined,
                    size: 14,
                    color: mismatch ? tokens.danger : tokens.accent,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      expandedDetails ? 'INDEPENDENT AUDIT' : 'SCRIPT AUDIT',
                      style: tokens.typography.label.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: mismatch ? tokens.danger : tokens.accent,
                      ),
                    ),
                  ),
                ],
              ),
              if (matches || mismatch || partialNotice)
                Container(
                  key: Key(
                    mismatch
                        ? 'approval-audit-mismatch'
                        : partialNotice
                        ? 'approval-audit-partial'
                        : 'approval-audit-matches',
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: mismatch
                        ? tokens.danger.withValues(alpha: 0.16)
                        : partialNotice
                        ? tokens.warningSurface
                        : tokens.success.withValues(alpha: 0.12),
                    borderRadius: WingRadius.control,
                    border: Border.all(
                      color: mismatch
                          ? tokens.danger.withValues(alpha: 0.5)
                          : partialNotice
                          ? tokens.blocked.withValues(alpha: 0.48)
                          : tokens.success.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        mismatch || partialNotice
                            ? Icons.warning_amber_rounded
                            : Icons.check,
                        size: 12,
                        color: mismatch
                            ? tokens.danger
                            : partialNotice
                            ? tokens.warning
                            : tokens.success,
                      ),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          mismatch
                              ? (result.partial
                                    ? 'Intent mismatch · partial'
                                    : 'Intent mismatch')
                              : partialNotice
                              ? 'Partial audit'
                              : 'Matches intent',
                          style: tokens.typography.label.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: mismatch
                                ? tokens.danger
                                : partialNotice
                                ? tokens.warning
                                : tokens.success,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            result.summary,
            maxLines: expandedDetails ? null : 3,
            overflow: expandedDetails
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.onSurface,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
          if (!expandedDetails && result.facts.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              children: [
                for (final fact in result.facts) _AuditFactChip(fact: fact),
              ],
            ),
          ],
          if (expandedDetails && result.details.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final detail in result.details)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '• ',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        detail,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.onSurface,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _AuditFactChip extends StatelessWidget {
  const _AuditFactChip({required this.fact});
  final ApprovalAuditFact fact;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final (bg, border, fg) = switch (fact.tone) {
      ApprovalAuditTone.danger => (
        tokens.dangerSurface,
        tokens.danger.withValues(alpha: 0.48),
        tokens.danger,
      ),
      ApprovalAuditTone.caution => (
        tokens.warningSurface,
        tokens.blocked.withValues(alpha: 0.48),
        tokens.warning,
      ),
      ApprovalAuditTone.neutral => (tokens.raised, tokens.border, tokens.muted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: WingRadius.control,
        border: Border.all(color: border),
      ),
      child: Text(
        fact.label,
        style: tokens.typography.label.copyWith(fontSize: 10.5, color: fg),
      ),
    );
  }
}

/// Compact notice shown when an approval carrying a [ruleProposal] expires.
/// Saving a rule only applies to future requests and never runs the timed-out action.
class ExpiredApprovalRuleCard extends StatelessWidget {
  const ExpiredApprovalRuleCard({
    super.key,
    required this.rule,
    required this.onSaveRule,
    this.onDismiss,
    this.saving = false,
    this.error,
  });

  final ExpiredApprovalRule rule;
  final VoidCallback? onSaveRule;
  final VoidCallback? onDismiss;
  final bool saving;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = rule.command.trim().isNotEmpty
        ? rule.command.trim()
        : rule.description.trim();
    return Container(
      key: Key('expired-approval-rule-${rule.requestId}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: WingRadius.card,
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Approval timed out', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            'Save rule for next time (does not run this command).',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (preview.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              preview,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            StudioError(error!, framed: false),
          ],
          const SizedBox(height: 8),
          StudioFormActions(
            onCancel: saving ? null : onDismiss,
            cancelLabel: 'Dismiss',
            onConfirm: saving ? null : onSaveRule,
            confirmLabel: 'Save rule for next time',
            confirmIcon: Icons.bookmark_add_outlined,
            busy: saving,
            progressLabel: 'Saving rule',
          ),
        ],
      ),
    );
  }
}

/// Live decisions retain their exact server-owned scopes and shared reviewer.
class GatewayApprovalPanel extends StatefulWidget {
  const GatewayApprovalPanel({
    super.key,
    required this.request,
    required this.onRespond,
    this.onRespondWithInclude,
    this.expiredRule,
    this.onSaveExpiredRule,
    this.onDismissExpiredRule,
    this.savingExpiredRule = false,
    this.expiredRuleError,
    this.auditState = const ApprovalAuditState.idle(),
    this.requestIdentity,
    this.auditListenable,
    this.readAuditState,
    this.readBusy,
    this.readEnabled,
    this.readStillPending,
    this.onRunAudit,
    this.onEnsureAudit,
    this.position = 1,
    this.total = 1,
    this.enabled = true,
    this.error,
    this.busy = false,
  });

  final GatewayApprovalRequest request;
  final void Function(GatewayApprovalChoice choice, String? reason) onRespond;

  /// Optional callback receiving 1-based [include] job indices for batched
  /// `schedule` approvals. Falls back to [onRespond] when omitted.
  final void Function(
    GatewayApprovalChoice choice,
    String? reason,
    List<int>? include,
  )?
  onRespondWithInclude;
  final ExpiredApprovalRule? expiredRule;
  final VoidCallback? onSaveExpiredRule;
  final VoidCallback? onDismissExpiredRule;
  final bool savingExpiredRule;
  final String? expiredRuleError;
  final ApprovalAuditState auditState;
  final Object? requestIdentity;
  final Listenable? auditListenable;
  final ApprovalAuditState Function()? readAuditState;
  final bool Function()? readBusy;
  final bool Function()? readEnabled;
  final bool Function()? readStillPending;
  final VoidCallback? onRunAudit;
  final VoidCallback? onEnsureAudit;
  final int position;
  final int total;
  final bool enabled;
  final String? error;
  final bool busy;

  @override
  State<GatewayApprovalPanel> createState() => _ApprovalPanelState();
}

class _ApprovalPanelState extends State<GatewayApprovalPanel> {
  final _reason = TextEditingController();
  bool _denying = false;
  bool _copied = false;
  Timer? _copyTimer;
  ModalRoute<void>? _inspectSheetRoute;
  late Set<int> _selectedJobIndices;

  @override
  void initState() {
    super.initState();
    _selectedJobIndices = _allJobIndices(widget.request);
    _scheduleAutoAudit();
  }

  bool _sameTarget(
    Object? expectedIdentity,
    GatewayApprovalRequest expectedRequest,
  ) =>
      (expectedIdentity == null || widget.requestIdentity == expectedIdentity) &&
      widget.request.sameRequestAs(expectedRequest);

  @override
  void didUpdateWidget(covariant GatewayApprovalPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameTarget(oldWidget.requestIdentity, oldWidget.request)) {
      _retireInspectSheet();
      final previousIndices = _allJobIndices(oldWidget.request);
      final nextIndices = _allJobIndices(widget.request);
      if (previousIndices.length != nextIndices.length ||
          !previousIndices.containsAll(nextIndices)) {
        _selectedJobIndices = nextIndices;
      }
      _scheduleAutoAudit();
    }
  }

  void _retireInspectSheet() {
    final route = _inspectSheetRoute;
    _inspectSheetRoute = null;
    if (route == null || !route.isActive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) {
        route.navigator?.removeRoute(route);
      }
    });
  }

  void _scheduleAutoAudit() {
    if (widget.onEnsureAudit == null || !widget.request.shouldAutoAudit) return;
    if (widget.auditState.status != ApprovalAuditStatus.idle) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onEnsureAudit?.call();
    });
  }

  static Set<int> _allJobIndices(GatewayApprovalRequest request) => {
    for (final job in request.jobs) job.index,
  };

  @override
  void dispose() {
    _retireInspectSheet();
    _copyTimer?.cancel();
    _reason.dispose();
    super.dispose();
  }

  void _copySubject() {
    final text = widget.request.displaySubject;
    if (text.isEmpty) return;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    _copyTimer?.cancel();
    setState(() => _copied = true);
    _copyTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  void _dispatch(GatewayApprovalChoice choice, String? reason) {
    final List<int>? include;
    if (widget.request.hasJobs && choice != GatewayApprovalChoice.deny) {
      final sorted = _selectedJobIndices.toList()..sort();
      include = sorted;
    } else {
      include = null;
    }
    if (widget.onRespondWithInclude != null) {
      widget.onRespondWithInclude!(choice, reason, include);
    } else {
      widget.onRespond(choice, reason);
    }
  }

  Future<void> _openInspectSheet() async {
    if (_inspectSheetRoute != null && _inspectSheetRoute!.isActive) return;
    final expectedRequest = widget.request;
    final expectedIdentity = widget.requestIdentity;
    final navigator = Navigator.of(context);
    final localizations = MaterialLocalizations.of(context);
    final route = ModalBottomSheetRoute<void>(
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      barrierLabel: localizations.scrimLabel,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _ApprovalInspectSheet(
        request: expectedRequest,
        initialAuditState: widget.auditState,
        auditListenable: widget.auditListenable,
        readAuditState: widget.readAuditState,
        readBusy: widget.readBusy,
        readEnabled: widget.readEnabled,
        readStillPending: () =>
            mounted &&
            _sameTarget(expectedIdentity, expectedRequest) &&
            (widget.readStillPending?.call() ?? true),
        initialBusy: widget.busy,
        initialEnabled: widget.enabled,
        allowGate: !expectedRequest.hasJobs || _selectedJobIndices.isNotEmpty,
        onRunAudit: widget.onRunAudit,
        onDecision: (choice) {
          final currentRoute = ModalRoute.of(sheetContext);
          if (currentRoute != null && currentRoute.isActive) {
            currentRoute.navigator?.removeRoute(currentRoute);
          }
          if (!mounted ||
              !_sameTarget(expectedIdentity, expectedRequest) ||
              !(widget.readStillPending?.call() ?? true)) {
            return;
          }
          if (choice == GatewayApprovalChoice.deny &&
              expectedRequest.isSandbox) {
            setState(() => _denying = true);
          } else {
            _dispatch(choice, null);
          }
        },
      ),
    );
    _inspectSheetRoute = route;
    try {
      await navigator.push(route);
    } finally {
      if (identical(_inspectSheetRoute, route)) {
        _inspectSheetRoute = null;
      }
    }
  }

  Widget _buildActionBar(
    BuildContext context, {
    required bool allowEnabled,
    required bool rejectEnabled,
    required bool mismatch,
    String? guardNote,
  }) {
    final choices = widget.request.choices;
    final hasDeny = choices.contains(GatewayApprovalChoice.deny);
    final allowChoices = choices
        .where((c) => c != GatewayApprovalChoice.deny)
        .toList(growable: false);
    final primaryAllow = allowChoices.contains(GatewayApprovalChoice.once)
        ? GatewayApprovalChoice.once
        : allowChoices.firstOrNull;
    final secondaryAllows = allowChoices
        .where((c) => c != primaryAllow)
        .toList(growable: false);

    return _ApprovalActionFooter(
      request: widget.request,
      hasDeny: hasDeny,
      primaryAllow: primaryAllow,
      secondaryAllows: secondaryAllows,
      allowEnabled: allowEnabled,
      rejectEnabled: rejectEnabled,
      mismatch: mismatch,
      guardNote: guardNote,
      onReject: () {
        if (widget.request.isSandbox) {
          setState(() => _denying = true);
        } else {
          _dispatch(GatewayApprovalChoice.deny, null);
        }
      },
      onAllow: (choice) => _dispatch(choice, null),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final mismatch = widget.auditState.isMismatch;
    final isCommand =
        widget.request.kind == GatewayApprovalKind.command &&
        widget.request.displaySubject.isNotEmpty;
    final showOnDemandAudit =
        widget.request.supportsCommandAudit &&
        widget.auditState.status == ApprovalAuditStatus.idle &&
        widget.onRunAudit != null;

    return StudioPageLoading(
      active: widget.auditState.isLoading && !widget.busy,
      label: 'Auditing command',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableHeight =
              MediaQuery.sizeOf(context).height -
              MediaQuery.viewInsetsOf(context).bottom;
          final preferred = availableHeight * 0.30;
          final bodyMaxHeight = constraints.hasBoundedHeight
              ? math.min(
                  preferred,
                  math.max(96.0, constraints.maxHeight - 128),
                )
              : preferred;
          final allowEnabled =
              widget.enabled &&
              !widget.busy &&
              (!widget.request.hasJobs || _selectedJobIndices.isNotEmpty);
          final rejectEnabled = widget.enabled && !widget.busy;
          final cardBorder = mismatch
              ? tokens.danger.withValues(alpha: 0.65)
              : Color.lerp(tokens.border, tokens.blocked, 0.50)!;
          final leadBg = mismatch
              ? tokens.dangerSurface
              : tokens.blocked.withValues(alpha: 0.14);
          final leadFg = mismatch ? tokens.danger : tokens.blocked;
          final canInspect = isCommand && !_denying;
          final reviewSection = Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Pinned header: never scrolls away with long scripts.
                Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: leadBg,
                        borderRadius: WingRadius.control,
                      ),
                      child: Icon(
                        mismatch
                            ? Icons.warning_amber_rounded
                            : Icons.shield_outlined,
                        size: 15,
                        color: leadFg,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Semantics(
                              header: true,
                              child: Text(
                                widget.request.title,
                                style: theme.textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          if (widget.total > 1) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.surface,
                                borderRadius: WingRadius.control,
                                border: Border.all(color: tokens.border),
                              ),
                              child: Text(
                                '${widget.position}/${widget.total}',
                                style: tokens.typography.label.copyWith(
                                  color: tokens.muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (showOnDemandAudit)
                      StudioRefreshMorphButton(
                        key: const Key('approval-audit-trigger'),
                        tooltip: 'Audit command',
                        icon: Icons.manage_search_rounded,
                        iconSize: 20,
                        color: tokens.accent,
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.auditState.isLoading
                            ? null
                            : widget.onRunAudit,
                      ),
                    if (isCommand)
                      StudioButtonPress(
                        child: IconButton(
                          key: const Key('approval-copy-command'),
                          tooltip: 'Copy command',
                          visualDensity: VisualDensity.compact,
                          onPressed: _copySubject,
                          icon: Icon(
                            _copied ? Icons.check : Icons.copy_outlined,
                            size: 18,
                            color: _copied ? tokens.success : tokens.muted,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: bodyMaxHeight),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.error case final message?) ...[
                          StudioError(
                            message,
                            icon: Icons.rule_outlined,
                            framed: false,
                          ),
                          const SizedBox(height: 8),
                        ],
                        ApprovalRequestDetails(
                          request: widget.request,
                          compactBoundary: true,
                          showDetailsDisclosure:
                              widget.request.boundary == null &&
                              !widget.request.hasNonLocalRunsOn,
                          codeMaxHeight: 112,
                          interactiveCode: !canInspect,
                          beforeSubject:
                              widget.auditState.status !=
                                  ApprovalAuditStatus.idle
                              ? _ApprovalAuditCard(
                                  auditState: widget.auditState,
                                  expandedDetails: false,
                                  onRetry: widget.onRunAudit,
                                )
                              : null,
                        ),
                        if (widget.request.isSchedule &&
                            widget.request.hasJobs) ...[
                          const SizedBox(height: 8),
                          for (final job in widget.request.jobs)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: StudioSelectionTile(
                                key: ValueKey('approval-job-${job.index}'),
                                value: _selectedJobIndices.contains(job.index),
                                onChanged: widget.enabled && !widget.busy
                                    ? (selected) => setState(() {
                                        if (selected) {
                                          _selectedJobIndices.add(job.index);
                                        } else {
                                          _selectedJobIndices.remove(job.index);
                                        }
                                      })
                                    : null,
                                title: Text(
                                  '${job.index}. ${job.name.isNotEmpty ? job.name : job.summary}',
                                ),
                                subtitle:
                                    job.name.isNotEmpty &&
                                        job.summary.isNotEmpty
                                    ? Text(job.summary)
                                    : job.schedule != null
                                    ? Text(job.schedule!)
                                    : null,
                              ),
                            ),
                          Text(
                            _selectedJobIndices.isEmpty
                                ? 'Select at least one routine to allow'
                                : '${_selectedJobIndices.length} of ${widget.request.jobs.length} selected',
                            key: const Key('approval-jobs-count'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (widget.request.isSandbox) ...[
                          const SizedBox(height: 8),
                          Text(
                            widget.request.scopeDescription,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
          final footerSection = Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_denying) ...[
                  viewportSelection(
                    TextField(
                      controller: _reason,
                      autofocus: true,
                      enabled: widget.enabled && !widget.busy,
                      maxLength: 500,
                      // Keep the decision row reachable when the keyboard
                      // leaves a short transcript. Top padding would push
                      // it below that viewport.
                      scrollPadding: const EdgeInsets.only(
                        bottom: kMinInteractiveDimension,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Reason (optional)',
                      ),
                      onSubmitted: widget.enabled && !widget.busy
                          ? (_) => _dispatch(
                              GatewayApprovalChoice.deny,
                              _reason.text,
                            )
                          : null,
                      selectionWidthStyle: .tight,
                    ),
                  ),
                  StudioFormActions(
                    onCancel: widget.busy
                        ? null
                        : () => setState(() => _denying = false),
                    onConfirm: widget.enabled && !widget.busy
                        ? () => _dispatch(
                            GatewayApprovalChoice.deny,
                            _reason.text,
                          )
                        : null,
                    confirmLabel: 'Reject request',
                    confirmIcon: Icons.block,
                  ),
                ] else
                  _buildActionBar(
                    context,
                    allowEnabled: allowEnabled,
                    rejectEnabled: rejectEnabled,
                    mismatch: mismatch,
                    guardNote:
                        !widget.request.isSchedule &&
                            !widget.request.isSpend &&
                            widget.request.description.isNotEmpty
                        ? widget.request.description
                        : null,
                  ),
              ],
            ),
          );

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.expiredRule case final expired?
                  when widget.onSaveExpiredRule != null) ...[
                ExpiredApprovalRuleCard(
                  rule: expired,
                  onSaveRule: widget.onSaveExpiredRule,
                  onDismiss: widget.onDismissExpiredRule,
                  saving: widget.savingExpiredRule,
                  error: widget.expiredRuleError,
                ),
                const SizedBox(height: 8),
              ],
              Material(
                key: const Key('approval-card'),
                color: tokens.raised,
                shape: RoundedRectangleBorder(
                  borderRadius: WingRadius.card,
                  side: BorderSide(color: cardBorder),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (canInspect)
                      StudioButtonPress(
                        child: Semantics(
                          onTapHint: 'Inspect command',
                          child: InkWell(
                            onTap: _openInspectSheet,
                            child: reviewSection,
                          ),
                        ),
                      )
                    else
                      reviewSection,
                    footerSection,
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ApprovalActionFooter extends StatelessWidget {
  const _ApprovalActionFooter({
    required this.request,
    required this.hasDeny,
    required this.primaryAllow,
    required this.secondaryAllows,
    required this.allowEnabled,
    required this.rejectEnabled,
    required this.mismatch,
    required this.onReject,
    required this.onAllow,
    this.guardNote,
  });

  final GatewayApprovalRequest request;
  final bool hasDeny;
  final GatewayApprovalChoice? primaryAllow;
  final List<GatewayApprovalChoice> secondaryAllows;
  final bool allowEnabled;
  final bool rejectEnabled;
  final bool mismatch;
  final VoidCallback onReject;
  final ValueChanged<GatewayApprovalChoice> onAllow;
  final String? guardNote;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Row(
      children: [
        if (guardNote != null)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                guardNote!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
          )
        else
          const Spacer(),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (hasDeny)
              StudioButtonPress(
                child: IconButton.outlined(
                  tooltip: 'Reject',
                  style: mismatch
                      ? IconButton.styleFrom(
                          foregroundColor: tokens.danger,
                          side: BorderSide(
                            color: tokens.danger.withValues(alpha: 0.65),
                          ),
                        )
                      : null,
                  onPressed: rejectEnabled ? onReject : null,
                  icon: const Icon(Icons.close),
                ),
              ),
            if (secondaryAllows.isNotEmpty)
              Semantics(
                container: true,
                button: true,
                enabled: allowEnabled,
                label: 'More approval scopes',
                child: StudioButtonPress(
                  child: PopupMenuButton<GatewayApprovalChoice>(
                    key: const Key('approval-scope-menu'),
                    tooltip: 'More approval scopes',
                    enabled: allowEnabled,
                    position: PopupMenuPosition.over,
                    onSelected: onAllow,
                    itemBuilder: (menuContext) => [
                      for (final choice in secondaryAllows)
                        StudioPopupMenuItem<GatewayApprovalChoice>(
                          value: choice,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  choice == GatewayApprovalChoice.always
                                      ? Icons.done_all
                                      : Icons.playlist_add_check,
                                  size: 18,
                                  color: choice == GatewayApprovalChoice.always
                                      ? tokens.warning
                                      : tokens.accent,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      request.choiceLabel(choice),
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      request.choiceScope(choice),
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
                    ],
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: IconButton.outlined(
                          onPressed: allowEnabled ? () {} : null,
                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (primaryAllow case final choice?)
              StudioButtonPress(
                child: IconButton.filled(
                  tooltip: request.choiceLabel(choice),
                  onPressed: allowEnabled ? () => onAllow(choice) : null,
                  icon: Icon(switch (choice) {
                    GatewayApprovalChoice.once => Icons.check,
                    GatewayApprovalChoice.session => Icons.playlist_add_check,
                    GatewayApprovalChoice.always => Icons.done_all,
                    GatewayApprovalChoice.deny => Icons.close,
                  }),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ApprovalInspectSheet extends StatefulWidget {
  const _ApprovalInspectSheet({
    required this.request,
    required this.initialAuditState,
    required this.initialBusy,
    required this.initialEnabled,
    required this.allowGate,
    required this.onDecision,
    this.auditListenable,
    this.readAuditState,
    this.readBusy,
    this.readEnabled,
    this.readStillPending,
    this.onRunAudit,
  });

  final GatewayApprovalRequest request;
  final ApprovalAuditState initialAuditState;
  final bool initialBusy;
  final bool initialEnabled;
  final bool allowGate;
  final ValueChanged<GatewayApprovalChoice> onDecision;
  final Listenable? auditListenable;
  final ApprovalAuditState Function()? readAuditState;
  final bool Function()? readBusy;
  final bool Function()? readEnabled;
  final bool Function()? readStillPending;
  final VoidCallback? onRunAudit;

  @override
  State<_ApprovalInspectSheet> createState() => _ApprovalInspectSheetState();
}

class _ApprovalInspectSheetState extends State<_ApprovalInspectSheet> {
  bool _wrap = true;
  bool _copied = false;
  Timer? _copyTimer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.auditListenable?.addListener(_onExternalChange);
  }

  @override
  void dispose() {
    widget.auditListenable?.removeListener(_onExternalChange);
    _copyTimer?.cancel();
    super.dispose();
  }

  void _onExternalChange() {
    if (!mounted) return;
    if (widget.readStillPending != null &&
        !widget.readStillPending!() &&
        !_closing) {
      _closing = true;
      final route = ModalRoute.of(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
      });
      return;
    }
    setState(() {});
  }

  void _copy() {
    unawaited(Clipboard.setData(ClipboardData(text: widget.request.displaySubject)));
    _copyTimer?.cancel();
    setState(() => _copied = true);
    _copyTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final auditState = widget.readAuditState?.call() ?? widget.initialAuditState;
    final busy = widget.readBusy?.call() ?? widget.initialBusy;
    final enabled = widget.readEnabled?.call() ?? widget.initialEnabled;
    final mismatch = auditState.isMismatch;
    final choices = widget.request.choices;
    final hasDeny = choices.contains(GatewayApprovalChoice.deny);
    final allowChoices = choices
        .where((c) => c != GatewayApprovalChoice.deny)
        .toList(growable: false);
    final primaryAllow = allowChoices.contains(GatewayApprovalChoice.once)
        ? GatewayApprovalChoice.once
        : allowChoices.firstOrNull;
    final secondaryAllows = allowChoices
        .where((c) => c != primaryAllow)
        .toList(growable: false);

    return StudioLoadingFrame(
      child: StudioPageLoading(
        active: auditState.isLoading || busy,
        label: busy ? 'Sending approval decision' : 'Auditing command',
        child: FractionallySizedBox(
          heightFactor: 0.88,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WingModalHeader(
                  title: Row(
                    children: [
                      Icon(
                        mismatch
                            ? Icons.warning_amber_rounded
                            : Icons.shield_outlined,
                        size: 18,
                        color: mismatch ? tokens.danger : tokens.accent,
                      ),
                      const SizedBox(width: 8),
                      const Flexible(
                        child: Text(
                          'Inspect command',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      StudioButtonPress(
                        child: IconButton(
                          tooltip: _wrap ? 'Scroll horizontally' : 'Wrap lines',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _wrap = !_wrap),
                          icon: Icon(
                            _wrap ? Icons.swap_horiz : Icons.wrap_text,
                            size: 19,
                          ),
                        ),
                      ),
                      StudioButtonPress(
                        child: IconButton(
                          tooltip: 'Copy command',
                          visualDensity: VisualDensity.compact,
                          onPressed: _copy,
                          icon: Icon(
                            _copied ? Icons.check : Icons.copy_outlined,
                            size: 18,
                            color: _copied ? tokens.success : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                  onClose: () => Navigator.of(context).pop(),
                  closeLabel: 'Close',
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.request.supportsCommandAudit) ...[
                          _ApprovalAuditCard(
                            auditState: auditState,
                            expandedDetails: true,
                            onRetry: widget.onRunAudit,
                            onRunAudit: widget.onRunAudit,
                          ),
                          const SizedBox(height: 12),
                        ],
                        _ApprovalCodeBox(
                          code: widget.request.displaySubject,
                          language: widget.request.highlightLanguage,
                          maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                          wrap: _wrap,
                        ),
                        if (widget.request.hasNonLocalRunsOn ||
                            widget.request.boundary != null ||
                            widget.request.effect != null ||
                            (widget.request.why?.isNotEmpty ?? false) ||
                            widget.request.description.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: tokens.surface,
                              borderRadius: WingRadius.control,
                              border: Border.all(color: tokens.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (widget.request.hasNonLocalRunsOn)
                                  _ApprovalRunsOnSection(
                                    runsOn: widget.request.runsOn!,
                                    boundary: widget.request.boundary,
                                    compact: false,
                                    guardDescription:
                                        widget.request.description,
                                  )
                                else if (widget.request.boundary != null)
                                  _ApprovalBoundarySection(
                                    boundary: widget.request.boundary!,
                                    compact: false,
                                    guardDescription:
                                        widget.request.description,
                                  )
                                else if (widget.request.description.isNotEmpty)
                                  Text(
                                    widget.request.description,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: tokens.muted),
                                  ),
                                if (widget.request.effect case final effect?) ...[
                                  const SizedBox(height: 8),
                                  _ApprovalEffectSection(effect: effect),
                                ],
                                if (widget.request.why case final why?
                                    when why.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    why,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: tokens.muted),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _ApprovalActionFooter(
                  request: widget.request,
                  hasDeny: hasDeny,
                  primaryAllow: primaryAllow,
                  secondaryAllows: secondaryAllows,
                  allowEnabled: enabled && !busy && widget.allowGate,
                  rejectEnabled: enabled && !busy,
                  mismatch: mismatch,
                  onReject: () => widget.onDecision(GatewayApprovalChoice.deny),
                  onAllow: widget.onDecision,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
