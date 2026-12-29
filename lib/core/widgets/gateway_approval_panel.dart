import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models/gateway_approval.dart';
import '../theme/wing_theme.dart';
import 'selection_viewport.dart';
import 'source_code_text.dart';
import 'studio_error.dart';
import 'studio_form_actions.dart';
import 'studio_selection_tile.dart';

/// Exact command review shared by chat, bot, group and notification approvals.
/// Completed request receipts belong to Activity; live review stays visible.
class ApprovalRequestDetails extends StatelessWidget {
  const ApprovalRequestDetails({super.key, required this.request});

  final GatewayApprovalRequest request;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!request.valid)
          const StudioError(
            'This request does not name a valid target. Access cannot be allowed.',
            framed: false,
          ),
        if (request.hasNonLocalRunsOn) ...[
          _ApprovalRunsOnSection(
            runsOn: request.runsOn!,
            boundary: request.boundary,
          ),
          const SizedBox(height: 8),
        ] else if (request.boundary != null) ...[
          _ApprovalBoundarySection(boundary: request.boundary!),
          const SizedBox(height: 8),
        ],
        if (request.isSchedule) ...[
          if (request.displaySubject.isNotEmpty)
            viewportSelection(
              SelectableText(
                request.displaySubject,
                selectionWidthStyle: .tight,
              ),
            )
          else if (request.edit case final edit? when edit.isNotEmpty)
            Text(
              edit.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
              style: theme.textTheme.bodyMedium,
            ),
        ] else if (request.fileDiff case final change?) ...[
          viewportSelection(
            SelectableText(change.path, style: theme.textTheme.titleSmall),
          ),
          if (change.partial)
            const Text(
              'Partial preview · Some changes are omitted.',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          WingFileDiff(change.diff),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Original request'),
            children: [
              viewportSelection(SelectableText(request.displaySubject)),
            ],
          ),
        ] else ...[
          viewportSelection(
            SelectableText(
              request.displaySubject,
              selectionWidthStyle: .tight,
            ),
          ),
          if (request.isSandbox) ...[
            if (request.accessLabel case final access?) Text(access),
            if (request.label case final label? when label.isNotEmpty)
              Text(GatewayApprovalRequest.displayName(label)),
            if (request.risk case final risk? when risk.isNotEmpty)
              Text(GatewayApprovalRequest.displayName(risk)),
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
        if (!request.isSchedule && request.description.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Hermes request details'),
            children: [Text(request.description)],
          ),
      ],
    );
  }
}

class _ApprovalRunsOnSection extends StatelessWidget {
  const _ApprovalRunsOnSection({
    required this.runsOn,
    this.boundary,
  });

  final String runsOn;
  final GatewayApprovalBoundary? boundary;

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
          _ApprovalBoundarySection(boundary: boundary!),
        ],
      ],
    );
  }
}

class _ApprovalBoundarySection extends StatelessWidget {
  const _ApprovalBoundarySection({required this.boundary});

  final GatewayApprovalBoundary boundary;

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

  @override
  Widget build(BuildContext context) {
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
    Widget factRow(String label, String value, {String? source}) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(width: 68, child: Text(label, style: labelStyle)),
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
          const SizedBox(height: 4),
        ],
        factRow(
          'Where',
          boundary.host == 'device' ? 'Your computer' : 'Agent tool host',
        ),
        factRow('Available', _availabilityLabel(boundary.availability)),
        factRow(
          'Files',
          _filesLabel(boundary.mounts),
          source: boundary.mounts.source,
        ),
        factRow(
          'Network',
          _networkLabel(boundary.network.policy),
          source: boundary.network.source,
        ),
      ],
    );
  }
}

class _ApprovalEffectSection extends StatelessWidget {
  const _ApprovalEffectSection({required this.effect});

  final GatewayApprovalEffect effect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
        color: theme.colorScheme.surfaceContainer,
        borderRadius: WingRadius.control,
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
  late Set<int> _selectedJobIndices;

  @override
  void initState() {
    super.initState();
    _selectedJobIndices = _allJobIndices(widget.request);
  }

  @override
  void didUpdateWidget(covariant GatewayApprovalPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request) {
      final previousIndices = _allJobIndices(oldWidget.request);
      final nextIndices = _allJobIndices(widget.request);
      if (previousIndices.length != nextIndices.length ||
          !previousIndices.containsAll(nextIndices)) {
        _selectedJobIndices = nextIndices;
      }
    }
  }

  static Set<int> _allJobIndices(GatewayApprovalRequest request) => {
    for (final job in request.jobs) job.index,
  };

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final preferred =
          (MediaQuery.sizeOf(context).height -
              MediaQuery.viewInsetsOf(context).bottom) *
          .35;
      final footerWidth =
          widget.request.choices.length * 56.0 + (widget.total > 1 ? 56 : 0);
      final footerRows = math.max(
        1,
        (footerWidth / constraints.maxWidth).ceil(),
      );
      final detailsHeight = constraints.hasBoundedHeight
          ? math.min(
              preferred,
              math.max(0.0, constraints.maxHeight - footerRows * 48),
            )
          : preferred;
      final allowEnabled =
          widget.enabled &&
          !widget.busy &&
          (!widget.request.hasJobs || _selectedJobIndices.isNotEmpty);
      final theme = Theme.of(context);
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
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: detailsHeight),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      widget.request.title,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (widget.error case final message?)
                    StudioError(
                      message,
                      icon: Icons.rule_outlined,
                      framed: false,
                    ),
                  ApprovalRequestDetails(request: widget.request),
                  if (widget.request.isSchedule && widget.request.hasJobs) ...[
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
                              job.name.isNotEmpty && job.summary.isNotEmpty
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
                    Text(widget.request.scopeDescription),
                  ],
                ],
              ),
            ),
          ),
          if (_denying) ...[
            viewportSelection(
              TextField(
                controller: _reason,
                autofocus: true,
                enabled: widget.enabled && !widget.busy,
                maxLength: 500,
                // Keep the decision row reachable when the keyboard leaves a
                // short transcript. Top padding would push it below that viewport.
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
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.total > 1)
                  Text('${widget.position}/${widget.total}'),
                for (final choice in widget.request.choices.reversed)
                  StudioButtonPress(
                    child: choice == GatewayApprovalChoice.deny
                        ? IconButton.outlined(
                            tooltip: 'Reject',
                            onPressed: widget.enabled && !widget.busy
                                ? () {
                                    if (widget.request.isSandbox) {
                                      setState(() => _denying = true);
                                    } else {
                                      _dispatch(choice, null);
                                    }
                                  }
                                : null,
                            icon: const Icon(Icons.close),
                          )
                        : IconButton.filled(
                            tooltip: widget.request.choiceLabel(choice),
                            onPressed: allowEnabled
                                ? () => _dispatch(choice, null)
                                : null,
                            icon: Icon(switch (choice) {
                              GatewayApprovalChoice.once => Icons.check,
                              GatewayApprovalChoice.session =>
                                Icons.playlist_add_check,
                              GatewayApprovalChoice.always => Icons.done_all,
                              GatewayApprovalChoice.deny => Icons.close,
                            }),
                          ),
                  ),
              ],
            ),
        ],
      );
    },
  );
}
