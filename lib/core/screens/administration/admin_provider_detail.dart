import 'dart:async';

import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/subscription_quota_view.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:flutter/material.dart';

import '../../models/app_connections.dart';
import '../../models/provider_access.dart';
import '../../models/provider_recovery.dart';
import '../../models/provider_inventory.dart';
import '../../services/profile_quota_session.dart';
import '../../services/provider_recovery.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/studio_action_label.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';

class AdminProviderDetail extends StatefulWidget {
  const AdminProviderDetail({
    super.key,
    required this.createSession,
    required this.onDeviceSignIn,
    required this.onKeys,
    this.createQuotaSession,
  });
  final ProviderRecovery Function() createSession;
  final Future<void> Function(BuildContext, ProviderSignInTarget)
  onDeviceSignIn;
  final Future<void> Function(BuildContext) onKeys;
  final ProfileQuotaSession Function()? createQuotaSession;
  @override
  State<AdminProviderDetail> createState() => _AdminProviderDetailState();
}

class _AdminProviderDetailState extends State<AdminProviderDetail> {
  late final _recovery = widget.createSession();
  late final ProfileQuotaSession? _quotaSession = widget.createQuotaSession
      ?.call();
  ProviderRecoveryObservation? get _observation => _recovery.state.observation;
  bool get _isBusy => _recovery.state.busy;
  bool get _isRenewing => _recovery.state.renewing;
  String? get _noticeError => _recovery.state.error;
  String? get _notice => _recovery.state.message;
  @override
  void initState() {
    super.initState();
    _recovery.addListener(_changed);
    _quotaSession?.addListener(_changed);
    unawaited(_recovery.refresh());
    unawaited(_quotaSession?.load());
  }

  void _changed() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _recovery.removeListener(_changed);
    _recovery.dispose();
    _quotaSession?.removeListener(_changed);
    _quotaSession?.dispose();
    super.dispose();
  }

  Future<void> _checkManually() async {
    await Future.wait([
      _recovery.refresh(),
      if (_quotaSession != null) _quotaSession.refresh(),
    ]);
  }

  Future<void> _renew() => _recovery.renewAccess(
    choose: (entries) => showDialog<ProviderCredential>(
      context: context,
      builder: (context) => StudioDialog(
        title: const Text('Choose a saved sign-in'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in entries)
              StudioButtonPress(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  minTileHeight: 48,
                  onTap: () => Navigator.pop(context, entry),
                  title: Text('${entry.label}\n${entry.source} · ${entry.id}'),
                ),
              ),
          ],
        ),
      ),
    ),
    confirmShared: (description, perform) => _confirmProviderAction(
      context,
      title: 'Renew shared sign-in?',
      description: description,
      action: 'Renew access',
      actionIcon: Icons.refresh,
      destructive: false,
      progressLabel: 'Renewing access',
      perform: perform,
    ),
  );
  Future<void> _remove() => _recovery.removeAccess(
    confirm: (description, perform) => _confirmProviderAction(
      context,
      title: 'Remove saved sign-in?',
      description: description,
      action: 'Remove sign-in',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing sign-in',
      perform: perform,
    ),
  );
  Future<void> _signIn() => _recovery.openSignIn(
    deviceSignIn: (target) => widget.onDeviceSignIn(context, target),
    externalSignIn: (instructions) => adminPush(
      context,
      (context) => AdminProviderInstructions(instructions: instructions),
    ),
  );
  Future<void> _fileRemoval() => _recovery.visit(
    () => adminPush(
      context,
      (context) =>
          AdminProviderFileRemoval(createSession: _recovery.createFileReview),
    ),
  );
  Future<void> _keys() => _recovery.visit(() => widget.onKeys(context));
  @override
  Widget build(BuildContext context) {
    final access = _observation;
    final tokens = WingTokens.of(context);
    final canRenew = access?.canRenew == true;
    final key = access?.managesKeys == true;
    final expired = access?.expired == true;
    final connected = access?.state == ProviderAccessState.connected;
    final hasRemovalRow =
        access != null &&
        (access.canRemove ||
            access.canReviewFile ||
            access.hasRemovalInstructions);

    final quotaState = _quotaSession?.state;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final showQuotaLoading =
        quotaState != null &&
        quotaState.loading &&
        quotaState.snapshots.isEmpty;

    return PopScope(
      canPop: !_isBusy,
      child: AdminPage(
        title: access?.name ?? 'Provider account',
        scope: _recovery.scopeLabel,
        child: StudioRefresh(
          available: false,
          enabled: !_isBusy,
          label: 'Checking provider',
          onRefresh: _checkManually,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(WingSpacing.lg),
            children: [
              if (_noticeError != null) ...[
                AdminNotice.error(_noticeError!),
                const SizedBox(height: WingSpacing.sm),
              ],
              if (_notice != null) ...[
                Semantics(liveRegion: true, child: AdminNotice(_notice!)),
                const SizedBox(height: WingSpacing.sm),
              ],
              if (access == null && _isBusy)
                const StudioPageLoading(
                  active: true,
                  label: 'Loading provider',
                  child: ConnectionDetailSkeleton(sectionRows: 2),
                ),
              if (access != null) ...[
                ConnectionDetailHeroCard(
                  key: const ValueKey('provider-detail-status-card'),
                  leading: ConnectionBrandMark(
                    id: _recovery.providerId,
                    label: access.name,
                    kind: AppConnectionKind.provider,
                    size: 48,
                  ),
                  title: access.statusLabel,
                  titleColor: expired ? tokens.warning : null,
                  statusLabel: connected
                      ? 'Active'
                      : expired
                      ? 'Expired'
                      : null,
                  statusColor: expired ? tokens.warning : tokens.success,
                  statusFilled: true,
                  highlightColor: expired ? tokens.warning : null,
                  subtitle: switch (access.expiresAt) {
                    final expiresAt? =>
                      '${access.expiryPrefix} ${_formatExpiryTimestamp(context, expiresAt)}',
                    null =>
                      connected && access.sourceLabel != 'Not reported'
                          ? access.sourceLabel
                          : null,
                  },
                  detail: connected ? null : access.detail,
                  actions: [
                    if (canRenew)
                      StudioButtonPress(
                        child: FilledButton(
                          onPressed: _isBusy ? null : _renew,
                          child: StudioActionLabel(
                            'Renew access',
                            busy: _isRenewing,
                          ),
                        ),
                      ),
                    if (key)
                      StudioButtonPress(
                        child: FilledButton(
                          onPressed: _isBusy ? null : _keys,
                          child: const Text('Manage API keys'),
                        ),
                      )
                    else if (!canRenew)
                      StudioButtonPress(
                        child: FilledButton(
                          onPressed: _isBusy ? null : _signIn,
                          child: Text(access.signInLabel),
                        ),
                      )
                    else
                      StudioButtonPress(
                        child: OutlinedButton(
                          onPressed: _isBusy ? null : _signIn,
                          child: Text(access.signInLabel),
                        ),
                      ),
                  ],
                  footerMeta: Text(
                    'Checked ${formatCheckedTime(context, access.checkedAt)}',
                    style: tokens.typography.label.copyWith(
                      color: tokens.muted,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 0,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                AnimatedSize(
                  duration: reducedMotion ? Duration.zero : WingMotion.standard,
                  curve: WingMotion.curve,
                  alignment: Alignment.topCenter,
                  child: quotaState != null && quotaState.snapshots.isNotEmpty
                      ? Padding(
                          padding: const EdgeInsets.only(top: WingSpacing.md),
                          child: ProviderQuotaCard(
                            key: ValueKey(
                              'provider-detail-quota-${quotaState.snapshots.first.providerSlug}',
                            ),
                            snapshot: quotaState.snapshots.first,
                            now: DateTime.now(),
                            historySeries: quotaState.historyFor(
                              quotaState.snapshots.first,
                            ),
                            showEmptyHistory: quotaState.historyAvailable,
                          ),
                        )
                      : showQuotaLoading
                      ? Padding(
                          padding: const EdgeInsets.only(top: WingSpacing.md),
                          child: ExcludeSemantics(
                            child: Card(
                              margin: EdgeInsets.zero,
                              child: Padding(
                                padding: const EdgeInsets.all(WingSpacing.lg),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    StudioSkeletonLine(
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                      widthFactor: 0.56,
                                    ),
                                    const SizedBox(height: WingSpacing.sm),
                                    const StudioSkeletonBar(
                                      height: 6,
                                      radius: 3,
                                    ),
                                    const SizedBox(height: WingSpacing.md),
                                    const StudioSkeletonBar(
                                      height: 54,
                                      radius: 6,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                const SizedBox(height: WingSpacing.md),
                AdminDisclosureCard(
                  title: 'Credential details',
                  children: [
                    AdminFactRow(label: 'Source', value: access.sourceLabel),
                    if (access.expiresAt case final expiresAt?)
                      AdminFactRow(
                        label: access.expiryPrefix,
                        value: _formatExpiryTimestamp(context, expiresAt),
                        tabular: true,
                      ),
                    if (access.canRefresh)
                      const AdminFactRow(
                        label: 'Refresh token',
                        value: 'Stored · renewal may still require sign-in',
                      ),
                    if (access.external)
                      const AdminFactRow(
                        label: 'Scope',
                        value:
                            'External · may be shared with other profiles or tools',
                      ),
                    if (access.reportedName != null &&
                        access.reportedName != access.name)
                      AdminFactRow(
                        label: 'Reported name',
                        value: access.reportedName!,
                      ),
                  ],
                ),
                if (hasRemovalRow) ...[
                  const SizedBox(height: WingSpacing.md),
                  AdminGroup(
                    children: [
                      if (access.canRemove)
                        AdminActionRow(
                          title: 'Remove saved sign-in',
                          icon: Icons.delete_outline,
                          destructive: true,
                          showChevron: false,
                          onTap: _isBusy ? null : _remove,
                        )
                      else if (access.canReviewFile)
                        AdminActionRow(
                          title: 'Delete saved credentials',
                          subtitle: 'Shared file on the server',
                          icon: Icons.delete_outline,
                          destructive: true,
                          onTap: _isBusy ? null : _fileRemoval,
                        )
                      else if (access.hasRemovalInstructions)
                        AdminActionRow(
                          title: 'Removal options',
                          icon: Icons.info_outline,
                          onTap: _isBusy
                              ? null
                              : () => adminPush(
                                  context,
                                  (context) => AdminProviderInstructions(
                                    instructions: _recovery.instructions(
                                      removal: true,
                                    ),
                                  ),
                                ),
                        ),
                    ],
                  ),
                ],
              ] else if (!_isBusy)
                AdminStatusCard(
                  icon: Icons.cloud_off_outlined,
                  iconColor: tokens.muted,
                  title: 'Status unavailable',
                  detail: 'Pull down to check credentials from the server.',
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class AdminProviderInstructions extends StatelessWidget {
  const AdminProviderInstructions({super.key, required this.instructions});
  final ProviderRecoveryInstructions instructions;
  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final claude = instructions.claude;
    final removal = instructions.removal;
    final command = instructions.command;
    return AdminPage(
      title: removal ? 'Removal options' : 'Sign-in options',
      scope: instructions.scope,
      child: ListView(
        padding: const EdgeInsets.all(WingSpacing.lg),
        children: [
          ConnectionDetailHeroCard(
            leading: ConnectionBrandMark(
              id: claude ? 'claude-code' : instructions.name,
              label: instructions.name,
              kind: AppConnectionKind.provider,
              size: 46,
            ),
            title: instructions.name,
            statusLabel: removal ? 'External removal' : 'Server sign-in',
            statusColor: removal ? tokens.warning : tokens.accent,
            highlightColor: removal ? tokens.warning : null,
            subtitle: instructions.description,
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (removal)
                  Padding(
                    padding: const EdgeInsets.only(bottom: WingSpacing.md),
                    child: Text(
                      'Removing an external sign-in can affect other profiles and tools using it.',
                      style: tokens.typography.body.copyWith(
                        fontSize: 13,
                        height: 1.35,
                        color: tokens.warning,
                      ),
                    ),
                  ),
                if (command != null) ...[
                  Text(
                    'Command supplied by Hermes',
                    style: tokens.typography.label.copyWith(
                      color: tokens.muted,
                      letterSpacing: 0,
                    ),
                  ),
                  const SizedBox(height: WingSpacing.xs),
                  AdminCodeBlock(text: command, copyTooltip: 'Copy command'),
                  if (claude && !removal)
                    Padding(
                      padding: const EdgeInsets.only(top: WingSpacing.sm),
                      child: Text(
                        'setup-token prints a token; it does not update the credential file shown in Wing. Use /login to replace the stored Claude Code sign-in.',
                        style: tokens.typography.body.copyWith(
                          fontSize: 13,
                          height: 1.35,
                          color: tokens.muted,
                        ),
                      ),
                    ),
                ],
                if (instructions.hint case final hint?)
                  Padding(
                    padding: const EdgeInsets.only(top: WingSpacing.sm),
                    child: Text(
                      hint,
                      style: tokens.typography.body.copyWith(
                        fontSize: 13,
                        height: 1.35,
                        color: tokens.muted,
                      ),
                    ),
                  ),
              ],
            ),
            actions: [
              StudioButtonPress(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Return to check status'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class AdminProviderFileRemoval extends StatefulWidget {
  const AdminProviderFileRemoval({super.key, required this.createSession});
  final ProviderRecovery Function() createSession;
  @override
  State<AdminProviderFileRemoval> createState() =>
      _AdminProviderFileRemovalState();
}

class _AdminProviderFileRemovalState extends State<AdminProviderFileRemoval> {
  late final _recovery = widget.createSession();
  late final _path = TextEditingController(text: _recovery.state.filePath);
  ProviderRecoveryState get _state => _recovery.state;
  ProviderCredentialFile? get _reviewedFile => _state.file;
  bool get _locationConfirmed => _state.fileConfirmed;
  bool get _isBusy => _state.busy;
  bool get _isDeleted => _state.deleted;
  String? get _noticeError => _state.error;
  String? get _outcomeNotice => _state.message;
  @override
  void initState() {
    super.initState();
    _recovery.addListener(_changed);
  }

  void _changed() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _recovery.removeListener(_changed);
    _recovery.dispose();
    _path.dispose();
    super.dispose();
  }

  Future<void> _delete() => _recovery.deleteReviewedFile(
    confirm: (description, perform) => _confirmProviderAction(
      context,
      title: 'Delete saved Claude Code credentials?',
      description: description,
      action: 'Delete credentials',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Deleting credentials',
      perform: perform,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_isBusy,
      child: AdminPage(
        title: 'Delete saved credentials',
        scope: '${_recovery.connectionLabel} / Shared credential file',
        child: ListView(
          padding: const EdgeInsets.all(WingSpacing.lg),
          children: [
            if (_noticeError != null) AdminNotice.error(_noticeError!),
            if (_outcomeNotice != null) AdminNotice(_outcomeNotice!),
            if (!_isDeleted) ...[
              const AdminScopeNote(
                'Confirm where Claude Code stores this sign-in. Hermes reports a default path even when a custom location or system keychain is used.',
              ),
              const SizedBox(height: WingSpacing.md),
              AdminGroup(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(WingSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        viewportSelection(
                          TextField(
                            controller: _path,
                            enabled: !_isBusy,
                            autocorrect: false,
                            enableSuggestions: false,
                            decoration: const InputDecoration(
                              labelText: 'Credential file on server',
                            ),
                            onChanged: _recovery.changeFilePath,
                            selectionWidthStyle: .tight,
                          ),
                        ),
                        const SizedBox(height: WingSpacing.sm),
                        CompactSwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _locationConfirmed,
                          onChanged: _isBusy
                              ? null
                              : _recovery.confirmFileLocation,
                          title: const Text(
                            'This is the file used by this Claude Code sign-in',
                          ),
                        ),
                        Text(
                          'If the sign-in uses a system keychain, remove it using Claude Code on the server instead.',
                          style: tokens.typography.body.copyWith(
                            fontSize: 13,
                            height: 1.35,
                            color: tokens.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WingSpacing.md,
                      vertical: WingSpacing.sm,
                    ),
                    child: Wrap(
                      spacing: WingSpacing.sm,
                      runSpacing: WingSpacing.xs,
                      children: [
                        StudioCheckAction(
                          key: const ValueKey('provider-file-check'),
                          busy: _state.inspectingFile,
                          enabled: _state.canInspectFile,
                          onCheck: () async {
                            await _recovery.checkFile();
                            return _recovery.state.error == null &&
                                _recovery.state.file != null;
                          },
                          builder:
                              (
                                context, {
                                required busy,
                                required confirmed,
                                required onPressed,
                              }) => StudioButtonPress(
                                child: OutlinedButton(
                                  onPressed: onPressed,
                                  child: StudioActionLabel.check(
                                    'Check file',
                                    busy: busy,
                                    confirmed: confirmed,
                                  ),
                                ),
                              ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_reviewedFile != null) ...[
                const SizedBox(height: WingSpacing.md),
                AdminStatusCard(
                  icon: Icons.warning_amber_outlined,
                  iconColor: tokens.danger,
                  title: 'File found',
                  detail:
                      'Deletion affects every profile and tool using this file.',
                  body: AdminCodeBlock(text: _reviewedFile!.path),
                  actions: [
                    StudioButtonPress(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: scheme.error,
                          foregroundColor: scheme.onError,
                        ),
                        onPressed: !_state.canDeleteFile ? null : _delete,
                        child: const Text('Delete credentials'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
            const SizedBox(height: WingSpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: StudioButtonPress(
                child: TextButton(
                  onPressed: _isBusy ? null : () => Navigator.pop(context),
                  child: Text(_isDeleted ? 'Done' : 'Cancel'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _confirmProviderAction(
  BuildContext context, {
  required String title,
  required String description,
  required String action,
  required IconData actionIcon,
  required bool destructive,
  required String progressLabel,
  required Future<ProviderConfirmedOutcome> Function() perform,
}) async {
  await adminConfirmAction<bool>(
    context,
    title,
    description,
    action: action,
    actionIcon: actionIcon,
    destructive: destructive,
    progressLabel: progressLabel,
    onConfirm: () async {
      final outcome = await perform();
      if (outcome.succeeded || !outcome.retryable) {
        return AdminActionResult.completed(outcome.succeeded);
      }
      return AdminActionResult.failed(outcome.error ?? 'Operation failed.');
    },
  );
}

String _formatExpiryTimestamp(BuildContext context, DateTime expiresAt) {
  final expiry = expiresAt.toLocal();
  final date = MaterialLocalizations.of(context).formatMediumDate(expiry);
  final time = TimeOfDay.fromDateTime(expiry).format(context);
  return '$date · $time';
}
