import '../../widgets/studio_error.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/app_connections.dart';
import '../../models/hosted_connector_accounts.dart';
import '../../theme/wing_theme.dart';
import '../../services/administration_repository.dart';
import '../../services/connection_custom_icon_store.dart';
import '../../services/hosted_connector_accounts_session.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';

class AdminHostedConnectorAccountsPage extends StatefulWidget {
  const AdminHostedConnectorAccountsPage({
    super.key,
    required this.profile,
    this.suggested = const [],
    this.focusedSlug,
    this.onOpenProfileSignIn,
  });
  final ProfileAdministration profile;
  final List<String> suggested;
  final String? focusedSlug;
  final Future<void> Function(BuildContext context)? onOpenProfileSignIn;
  @override
  State<AdminHostedConnectorAccountsPage> createState() =>
      _HostedAccountsState();
}

class _HostedAccountsState extends State<AdminHostedConnectorAccountsPage>
    with WidgetsBindingObserver {
  late final _session = HostedConnectorAccountsSession(widget.profile);
  String _query = '';
  bool _openingAuthorization = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _session.setActive(
      (ModalRoute.isCurrentOf(context) ?? true) &&
          (WidgetsBinding.instance.lifecycleState == null ||
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _session.setActive(
        state == AppLifecycleState.resumed &&
            (ModalRoute.isCurrentOf(context) ?? true),
      );
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.dispose();
    super.dispose();
  }

  Future<void> _nameAccount(
    HostedConnector connector, {
    HostedConnectorAccount? account,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    builder: (_) => ConnectionCustomIconScope(
      store: ConnectionCustomIconStore.shared,
      server: widget.profile.server,
      child: _HostedAccountNameForm(
        session: _session,
        connector: connector,
        account: account,
      ),
    ),
  );

  Future<void> _remove(HostedConnectorAccount account) async {
    await adminConfirmAction<bool>(
      context,
      'Remove ${account.title}?',
      'Hermes will lose access through this account. You can connect it again.',
      action: 'Remove account',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing account',
      onConfirm: () async {
        final removed = await _session.remove(account);
        if (removed) return const AdminActionResult.completed(true);
        // When the write outcome is uncertain, the session requires an explicit
        // refresh before any further mutation can dispatch; close the dialog so
        // the user lands directly on the page's Refresh / Retry recovery banner.
        if (!_session.canMutate) {
          return const AdminActionResult.completed(false);
        }
        return AdminActionResult.failed(
          _session.error ?? 'Could not remove ${account.title}.',
        );
      },
    );
  }

  Future<void> _openAuthorization(BuildContext anchor, Uri url) async {
    if (_openingAuthorization) return;
    final key = ('open-hosted-authorization', url);
    dismissTransientError(anchor, errorKey: key);
    setState(() => _openingAuthorization = true);
    try {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw StateError('Could not open authorization');
      }
    } catch (_) {
      if (anchor.mounted) {
        showTransientError(
          anchor,
          'Could not open the sign-in page. Try again.',
          errorKey: key,
          icon: Icons.open_in_new,
        );
      }
    } finally {
      if (mounted) setState(() => _openingAuthorization = false);
    }
  }

  Widget _action(String label, IconData icon, VoidCallback? action) =>
      StudioButtonPress(
        child: IconButton(tooltip: label, onPressed: action, icon: Icon(icon)),
      );

  Iterable<HostedConnector> get _visibleConnectors {
    if (widget.focusedSlug case final slug?) {
      return _session.catalog.where((row) => row.slug == slug);
    }
    final matches = _session.catalog.where((row) => row.matches(_query));
    if (widget.suggested.isEmpty) return matches;
    final bySlug = {for (final row in matches) row.slug: row};
    return [
      for (final slug in widget.suggested) ?bySlug.remove(slug),
      ...bySlug.values,
    ];
  }

  Color _accountStatusColor(
    WingTokens tokens,
    HostedConnectorAccount account,
  ) {
    if (account.disabled) return tokens.muted;
    if (account.active) return tokens.success;
    return switch (account.status) {
      'pending' || 'expired' => tokens.warning,
      'revoked' || 'failed' => tokens.danger,
      _ => tokens.muted,
    };
  }

  (String label, Color color, bool filled, Color? highlight)
  _connectorStatusSummary(
    WingTokens tokens,
    List<HostedConnectorAccount> accounts,
  ) {
    if (accounts.isEmpty) {
      return ('Not connected', tokens.muted, false, null);
    }
    final activeCount = accounts.where((a) => a.active && !a.disabled).length;
    final attention = accounts
        .where((a) => !a.active && !a.disabled)
        .firstOrNull;
    if (attention != null && activeCount == 0) {
      final color = _accountStatusColor(tokens, attention);
      return (attention.statusLabel, color, true, color);
    }
    if (activeCount > 0) {
      return (
        activeCount == 1 ? 'Connected' : '$activeCount accounts',
        tokens.success,
        true,
        null,
      );
    }
    return ('Not connected', tokens.muted, false, null);
  }

  String _formatCategory(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    return trimmed
        .split(RegExp(r'[_-]+'))
        .where((p) => p.isNotEmpty)
        .map((p) => '${p[0].toUpperCase()}${p.substring(1)}')
        .join(' ');
  }

  Widget _buildOperationCard(
    BuildContext context,
    HostedConnectionOperation operation,
  ) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final outcome = operation.outcome;
    final (IconData headerIcon, Color accentColor, Color? surfaceColor) =
        switch (outcome) {
          HostedOperationOutcome.inProgress => (
            Icons.open_in_browser_outlined,
            tokens.accent,
            null,
          ),
          HostedOperationOutcome.complete => (
            Icons.check_circle_outline,
            tokens.success,
            null,
          ),
          HostedOperationOutcome.attention => (
            Icons.warning_amber_rounded,
            tokens.warning,
            tokens.warningSurface,
          ),
          HostedOperationOutcome.failed => (
            Icons.error_outline,
            tokens.danger,
            tokens.dangerSurface,
          ),
          HostedOperationOutcome.cancelled => (
            Icons.cancel_outlined,
            tokens.muted,
            null,
          ),
        };
    final recoveryGuidance = operation.accountRecoveryGuidance;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: surfaceColor,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: accentColor.withValues(alpha: 0.42)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WingSpacing.md,
              WingSpacing.sm + 2,
              WingSpacing.xs,
              WingSpacing.sm + 2,
            ),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.14),
                    borderRadius: WingRadius.control,
                  ),
                  child: Icon(
                    headerIcon,
                    size: 18,
                    color: accentColor,
                  ),
                ),
                const SizedBox(width: WingSpacing.sm + 2),
                Expanded(
                  child: Text(
                    operation.accountCardTitle,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (operation.needsPolling)
                  StudioRefreshMorphButton(
                    key: const ValueKey(
                      'hosted-connector-check-authorization',
                    ),
                    tooltip: 'Check authorization',
                    iconSize: 20,
                    onPressed: !_session.loading && !_session.busy
                        ? _session.checkAuthorization
                        : null,
                  ),
                if (!operation.needsPolling ||
                    !operation.targets.any(
                      (target) => target.needsAuthorization,
                    ))
                  StudioButtonPress(
                    child: IconButton(
                      key: const ValueKey(
                        'hosted-connector-dismiss-operation',
                      ),
                      tooltip: 'Dismiss',
                      onPressed: _session.dismissOperation,
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ),
              ],
            ),
          ),
          for (final target in operation.targets) ...[
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: WingSpacing.md,
                vertical: 2,
              ),
              leading: ConnectionBrandMark(
                id: target.name,
                label: target.name,
                kind: AppConnectionKind.hostedApp,
                size: 32,
              ),
              title: Text(
                target.alias == null
                    ? target.name
                    : '${target.name} · ${target.alias}',
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              subtitle: Text(
                target.detail ?? target.statusLabel,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: outcome == HostedOperationOutcome.failed ||
                          outcome == HostedOperationOutcome.attention
                      ? accentColor
                      : tokens.muted,
                ),
              ),
              trailing: target.needsAuthorization && !operation.settled
                  ? Builder(
                      builder: (anchor) => StudioButtonPress(
                        child: IconButton.filledTonal(
                          tooltip: 'Authorize ${target.name}',
                          onPressed: _openingAuthorization
                              ? null
                              : () => _openAuthorization(
                                  anchor,
                                  target.connectUrl!,
                                ),
                          icon: const Icon(Icons.open_in_new, size: 18),
                        ),
                      ),
                    )
                  : null,
            ),
          ],
          if (recoveryGuidance != null) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WingSpacing.md,
                WingSpacing.sm,
                WingSpacing.md,
                WingSpacing.sm + 2,
              ),
              child: Text(
                recoveryGuidance,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.muted,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAccountRow(
    BuildContext context,
    HostedConnector connector,
    HostedConnectorAccount account,
  ) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final statusColor = _accountStatusColor(tokens, account);

    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: 2,
      children: [
        _action(
          'Rename ${account.title}',
          Icons.edit_outlined,
          _session.canMutate
              ? () => _nameAccount(connector, account: account)
              : null,
        ),
        if (!account.disabled)
          _action(
            'Reconnect ${account.title}',
            Icons.link,
            _session.canMutate
                ? () => _session.connect(connector, reconnect: account)
                : null,
          ),
        StudioButtonPress(
          child: IconButton(
            tooltip: 'Remove ${account.title}',
            onPressed: _session.canMutate ? () => _remove(account) : null,
            icon: Icon(
              Icons.delete_outline,
              color: _session.canMutate ? tokens.danger : null,
            ),
          ),
        ),
      ],
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: WingSpacing.sm,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
              ),
            ),
            Text(
              account.title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: tokens.onSurface,
              ),
            ),
            AdminStatusPill(
              label: account.statusLabel,
              color: statusColor,
              filled: !account.disabled,
            ),
          ],
        ),
        if (account.statusReason?.isNotEmpty == true) ...[
          const SizedBox(height: 4),
          Text(
            account.statusReason!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: account.active ? tokens.muted : statusColor,
            ),
          ),
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WingSpacing.md,
        WingSpacing.sm + 2,
        WingSpacing.xs,
        WingSpacing.sm + 2,
      ),
      child: largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                details,
                const SizedBox(height: WingSpacing.xs),
                Align(alignment: AlignmentDirectional.centerEnd, child: actions),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: details),
                const SizedBox(width: WingSpacing.xs),
                actions,
              ],
            ),
    );
  }

  Widget _buildFocusedConnector(
    BuildContext context,
    HostedConnector connector,
  ) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final appAccounts = _session.accounts
        .where((row) => row.connector == connector.slug)
        .toList();
    final (statusLabel, statusColor, statusFilled, highlightColor) =
        _connectorStatusSummary(tokens, appAccounts);
    final categoryLabel = _formatCategory(connector.category);
    final detailParts = <String>[
      if (categoryLabel.isNotEmpty) categoryLabel,
      if (appAccounts.isNotEmpty)
        '${appAccounts.length} ${appAccounts.length == 1 ? 'account' : 'accounts'} linked for ${widget.profile.name}',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConnectionDetailHeroCard(
          leading: ConnectionBrandMark(
            id: connector.slug,
            label: connector.name,
            kind: AppConnectionKind.hostedApp,
            size: 48,
            tapToCustomize: true,
          ),
          title: connector.name,
          statusLabel: statusLabel,
          statusColor: statusColor,
          statusFilled: statusFilled,
          highlightColor: highlightColor,
          subtitle: connector.description.isNotEmpty
              ? connector.description
              : null,
          detail: detailParts.isEmpty ? null : detailParts.join(' · '),
          actions: [
            Tooltip(
              message: 'Connect ${connector.name} account',
              child: StudioButtonPress(
                child: FilledButton(
                  onPressed: _session.canMutate
                      ? () => _nameAccount(connector)
                      : null,
                  child: Text(
                    appAccounts.isEmpty
                        ? 'Connect account'
                        : 'Connect another account',
                  ),
                ),
              ),
            ),
          ],
        ),
        if (appAccounts.isNotEmpty) ...[
          AdminSectionHeader(
            'Connected accounts',
            subtitle: 'Manage aliases, refresh access, or unlink accounts',
            topPadding: WingSpacing.lg,
          ),
          AdminGroup(
            children: [
              for (final account in appAccounts)
                _buildAccountRow(context, connector, account),
            ],
          ),
        ] else ...[
          const SizedBox(height: WingSpacing.md),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(WingSpacing.lg),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: tokens.accent.withValues(alpha: 0.12),
                      borderRadius: WingRadius.control,
                    ),
                    child: Icon(
                      Icons.link_rounded,
                      size: 18,
                      color: tokens.accent,
                    ),
                  ),
                  const SizedBox(width: WingSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'No accounts connected yet',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Connect one or more ${connector.name} accounts for ${widget.profile.name}, such as separate work and personal accounts.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildDirectoryConnectorCard(
    BuildContext context,
    HostedConnector connector,
  ) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final appAccounts = _session.accounts
        .where((row) => row.connector == connector.slug)
        .toList();
    final (statusLabel, statusColor, statusFilled, highlightColor) =
        _connectorStatusSummary(tokens, appAccounts);

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: highlightColor == null
          ? null
          : highlightColor == tokens.danger
          ? tokens.dangerSurface
          : tokens.warningSurface,
      shape: highlightColor == null
          ? null
          : RoundedRectangleBorder(
              borderRadius: WingRadius.card,
              side: BorderSide(color: highlightColor.withValues(alpha: 0.38)),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WingSpacing.md,
              WingSpacing.md,
              WingSpacing.xs,
              WingSpacing.md,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ConnectionBrandMark(
                  id: connector.slug,
                  label: connector.name,
                  kind: AppConnectionKind.hostedApp,
                  size: 40,
                  tapToCustomize: true,
                ),
                const SizedBox(width: WingSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            connector.name,
                            style: theme.textTheme.titleMedium,
                          ),
                          if (appAccounts.isNotEmpty)
                            AdminStatusPill(
                              label: statusLabel,
                              color: statusColor,
                              filled: statusFilled,
                            ),
                        ],
                      ),
                      if (connector.description.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          connector.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: WingSpacing.xs),
                StudioButtonPress(
                  child: IconButton.filledTonal(
                    tooltip: 'Connect ${connector.name} account',
                    onPressed: _session.canMutate
                        ? () => _nameAccount(connector)
                        : null,
                    icon: const Icon(Icons.add_link, size: 20),
                  ),
                ),
              ],
            ),
          ),
          for (final account in appAccounts) ...[
            const Divider(height: 1),
            _buildAccountRow(context, connector, account),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ConnectionCustomIconScope(
    store: ConnectionCustomIconStore.shared,
    server: widget.profile.server,
    child: ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
      final visible = _visibleConnectors.toList();
      final focusedConnector = widget.focusedSlug != null && visible.isNotEmpty
          ? visible.first
          : null;
      final showInitialSkeleton = _session.loading && !_session.hasObservation;

      return AdminPage(
        title: 'Connected apps',
        scope: _session.scopeLabel,
        actions: [
          if (widget.onOpenProfileSignIn case final openSignIn?)
            _action(
              'Profile sign-in',
              Icons.account_circle_outlined,
              () => openSignIn(context),
            ),
        ],
        child: StudioPageLoading(
          active: _session.loading || _session.busy || _openingAuthorization,
          label: 'Updating connected apps',
          child: StudioRefresh(
            available: _session.hasObservation,
            enabled: !(_session.loading || _session.busy || _openingAuthorization),
            label: 'Updating connected apps',
            onRefresh: _session.refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(WingSpacing.lg),
              children: [
                if (widget.focusedSlug == null) ...[
                  const AdminScopeNote(
                    'Hosted app accounts for this profile. Connect work and personal accounts with separate names.',
                  ),
                  const SizedBox(height: WingSpacing.md),
                  viewportSelection(
                    TextField(
                      decoration: const InputDecoration(
                        labelText: 'Find an app',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (value) => setState(() => _query = value),
                      selectionWidthStyle: .tight,
                    ),
                  ),
                  const SizedBox(height: WingSpacing.md),
                ] else if (!_session.loading &&
                    _session.error == null &&
                    visible.isEmpty)
                  const AdminNotice(
                    'This app is no longer available for this profile.',
                  ),
                if (_session.error != null) ...[
                  AdminNotice.error(
                    _session.error!,
                    retry: _session.loading || _session.busy
                        ? null
                        : _session.refresh,
                  ),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (showInitialSkeleton)
                  ConnectionDetailSkeleton(
                    sectionRows: widget.focusedSlug != null ? 1 : 3,
                    showActionFooter: widget.focusedSlug != null,
                  )
                else ...[
                  if (_session.operation case final operation?) ...[
                    _buildOperationCard(context, operation),
                    const SizedBox(height: WingSpacing.md),
                  ],
                  if (widget.focusedSlug != null && focusedConnector != null)
                    _buildFocusedConnector(context, focusedConnector)
                  else
                    for (var i = 0; i < visible.length; i++) ...[
                      if (i > 0) const SizedBox(height: WingSpacing.sm),
                      _buildDirectoryConnectorCard(context, visible[i]),
                    ],
                  if (!_session.loading &&
                      _session.hasObservation &&
                      _session.catalog.isEmpty)
                    const AdminNotice(
                      'No hosted apps are available for this profile.',
                    ),
                  if (widget.focusedSlug == null &&
                      _session.catalog.isNotEmpty &&
                      !_session.catalog.any((row) => row.matches(_query)))
                    const AdminNotice('No apps match this search.'),
                ],
              ],
            ),
          ),
        ),
      );
    },
    ),
  );
}

/// The form owns its text controller through the sheet's closing animation.
class _HostedAccountNameForm extends StatefulWidget {
  const _HostedAccountNameForm({
    required this.session,
    required this.connector,
    required this.account,
  });
  final HostedConnectorAccountsSession session;
  final HostedConnector connector;
  final HostedConnectorAccount? account;
  @override
  State<_HostedAccountNameForm> createState() => _HostedAccountNameFormState();
}

class _HostedAccountNameFormState extends State<_HostedAccountNameForm> {
  late final _input = TextEditingController(text: widget.account?.alias ?? '');
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StudioLoadingFrame(
    child: ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) => PopScope(
        canPop: !widget.session.busy,
        child: StudioPageLoading(
          active: widget.session.loading,
          label: 'Refreshing connected apps',
          child: StatefulBuilder(
            builder: (context, update) => StudioFormSheet(
              actions: StudioFormActions(
                onCancel: widget.session.busy
                    ? null
                    : () => Navigator.pop(context),
                onConfirm:
                    !widget.session.canMutate ||
                        !validHostedAccountAlias(_input.text)
                    ? null
                    : () async {
                        final current = widget.account == null
                            ? null
                            : widget.session.accounts
                                  .where((row) => row.id == widget.account!.id)
                                  .firstOrNull;
                        final currentConnector = widget.session.catalog
                            .where((row) => row.slug == widget.connector.slug)
                            .firstOrNull;
                        final success = widget.account == null
                            ? currentConnector == null
                                  ? false
                                  : await widget.session.connect(
                                      currentConnector,
                                      alias: _input.text,
                                    )
                            : current == null
                            ? false
                            : await widget.session.rename(current, _input.text);
                        if (success && context.mounted) {
                          Navigator.pop(context);
                        }
                      },
                confirmLabel: widget.account == null
                    ? 'Connect account'
                    : 'Save account name',
                busy: widget.session.busy,
                progressLabel: widget.account == null
                    ? 'Connecting account'
                    : 'Saving account name',
              ),
              children: [
                StudioFormHeader(
                  title: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      ConnectionBrandMark(
                        id: widget.connector.slug,
                        label: widget.connector.name,
                        kind: AppConnectionKind.hostedApp,
                        size: 36,
                      ),
                      const SizedBox(width: WingSpacing.md),
                      Expanded(
                        child: Text(
                          widget.account == null
                              ? 'Connect ${widget.connector.name}'
                              : 'Name ${widget.connector.name} account',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: WingSpacing.xs),
                Text(
                  widget.account == null
                      ? 'Give this account a short name to tell work and personal connections apart.'
                      : 'Update the display alias for this connected account.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: WingTokens.of(context).muted,
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
                viewportSelection(
                  TextField(
                    controller: _input,
                    autofocus: true,
                    enabled: !widget.session.busy,
                    decoration: const InputDecoration(
                      labelText: 'Account name',
                      helperText:
                          'Lowercase letters, numbers and hyphens; up to 32 characters.',
                      helperMaxLines: 3,
                    ),
                    onChanged: (_) => update(() {}),
                    selectionWidthStyle: .tight,
                  ),
                ),
                if (widget.session.error != null)
                  AdminNotice.error(
                    widget.session.error!,
                    retry: widget.session.busy ? null : widget.session.refresh,
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
