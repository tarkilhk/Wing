import 'package:flutter/material.dart';

import '../../models/provider_access.dart';
import '../../models/provider_inventory.dart';
import '../../models/provider_recovery.dart';
import '../../services/administration_repository.dart';
import '../../services/profile_quota_session.dart';
import '../../services/provider_recovery.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/studio_action_label.dart';
import 'admin_provider_credentials.dart';
import 'admin_provider_detail.dart';
import 'admin_widgets.dart';

/// Builds a [ProfileQuotaSession] wired to standard Hermes quota endpoints for
/// [profile], optionally scoped to [providerFilter].
ProfileQuotaSession createProfileQuotaSession(
  ProfileAdministration profile, {
  String? providerFilter,
}) => ProfileQuotaSession(
  profiles: [profile.name],
  providerFilter: providerFilter,
  cacheKey: providerFilter == null
      ? '${profile.server.connectionIdentity}:${profile.name}'
      : '${profile.server.connectionIdentity}:${profile.name}:$providerFilter',
  // Never pass refresh=1 to model/options for quotas: in stock Hermes
  // refresh=1 triggers a slow blocking catalog & pricing re-probe and
  // does not change account_usage_cache.
  readModelOptions: (_, {required refresh}) => profile.read('model/options'),
  readPickerUsage: (_) =>
      profile.read('model/options', const {'picker_usage': '1'}),
  readQuotaHistory: (_, {required days}) => profile.optionalRead(
    'plugins/wing/quota-history/v1',
    {'days': '$days'},
  ),
);

/// Refreshes live OAuth health for [providerId] on [profileName] via [store]
/// when it supports refresh, otherwise via a temporary store backed by
/// [refreshRpc] whose updated health is mirrored back into [store].
Future<ProviderAuthRefreshOutcome> refreshLiveProviderAuth({
  required String providerId,
  required String profileName,
  ProviderAuthHealthStore? store,
  ProviderAuthRefreshRpc? refreshRpc,
}) async {
  if (store != null && store.supportsRefresh) {
    return store.refreshProviderAuth(providerId, profile: profileName);
  }
  if (refreshRpc == null) {
    return const ProviderAuthRefreshOutcome(
      status: ProviderAuthRefreshOutcomeStatus.unsupported,
      message:
          'Live credential refresh is unavailable on this server. Sign in instead.',
    );
  }
  final tempStore = ProviderAuthHealthStore(refreshRpc: refreshRpc);
  try {
    final outcome = await tempStore.refreshProviderAuth(
      providerId,
      profile: profileName,
    );
    if (outcome.health != null) {
      store?.recordChanged(outcome.health!, profile: profileName);
    }
    return outcome;
  } finally {
    tempStore.dispose();
  }
}

/// Captures the selected profile at route construction. The completed detail
/// library receives only its typed recovery factory and navigation callbacks.
///
/// When [authHealthStore], [liveAuthHealth], or [onRefreshAuth] is provided,
/// mounts a docked [ProviderAuthRecoveryBanner] whenever live OAuth health is
/// stale so the user can recover open sessions in one tap via
/// `provider.auth.refresh` without waiting for a full sign-in round-trip.
Widget providerRecoveryPage({
  required ProfileAdministration profile,
  required String providerId,
  ProviderAuthHealthStore? authHealthStore,
  ProviderAuthHealth? liveAuthHealth,
  ProviderAuthRefreshRpc? onRefreshAuth,
}) {
  final detail = AdminProviderDetail(
    createSession: () => ProviderRecovery(
      profile,
      providerId: providerId,
    ),
    createQuotaSession: () =>
        createProfileQuotaSession(profile, providerFilter: providerId),
    onDeviceSignIn: (context, target) => adminPushProfile(
      context,
      profile,
      (context, selected) =>
          AdminProviderSignIn(profile: selected, target: target),
    ),
    onKeys: (context) => adminPushProfile(
      context,
      profile,
      (context, selected) => AdminServiceKeyCatalog(profile: selected),
    ),
  );
  if (authHealthStore == null &&
      liveAuthHealth == null &&
      onRefreshAuth == null) {
    return detail;
  }
  return _ProviderRecoveryLiveRoute(
    profile: profile,
    providerId: providerId,
    authHealthStore: authHealthStore,
    initialLiveHealth: liveAuthHealth,
    onRefreshAuth: onRefreshAuth,
    detail: detail,
  );
}

class _ProviderRecoveryLiveRoute extends StatefulWidget {
  const _ProviderRecoveryLiveRoute({
    required this.profile,
    required this.providerId,
    required this.detail,
    this.authHealthStore,
    this.initialLiveHealth,
    this.onRefreshAuth,
  });

  final ProfileAdministration profile;
  final String providerId;
  final Widget detail;
  final ProviderAuthHealthStore? authHealthStore;
  final ProviderAuthHealth? initialLiveHealth;
  final ProviderAuthRefreshRpc? onRefreshAuth;

  @override
  State<_ProviderRecoveryLiveRoute> createState() =>
      _ProviderRecoveryLiveRouteState();
}

class _ProviderRecoveryLiveRouteState
    extends State<_ProviderRecoveryLiveRoute> {
  ProviderAuthHealth? _localHealth;

  @override
  void initState() {
    super.initState();
    _localHealth = widget.initialLiveHealth;
    widget.authHealthStore?.addListener(_onStoreChanged);
  }

  @override
  void didUpdateWidget(_ProviderRecoveryLiveRoute oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authHealthStore != widget.authHealthStore) {
      oldWidget.authHealthStore?.removeListener(_onStoreChanged);
      widget.authHealthStore?.addListener(_onStoreChanged);
    }
    if (oldWidget.initialLiveHealth != widget.initialLiveHealth) {
      _localHealth = widget.initialLiveHealth;
    }
  }

  @override
  void dispose() {
    widget.authHealthStore?.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  ProviderAuthHealth? get _activeHealth {
    final fromStore = widget.authHealthStore?.healthFor(
      widget.profile.name,
      widget.providerId,
    );
    return fromStore ?? _localHealth;
  }

  Future<ProviderAuthRefreshOutcome> _refreshLiveAuth() async {
    final usedStore = widget.authHealthStore?.supportsRefresh ?? false;
    final outcome = await refreshLiveProviderAuth(
      providerId: widget.providerId,
      profileName: widget.profile.name,
      store: widget.authHealthStore,
      refreshRpc: widget.onRefreshAuth,
    );
    if (!usedStore && outcome.health != null && mounted) {
      setState(() => _localHealth = outcome.health);
    }
    if (outcome.isHealthy) {
      widget.profile.server.notifyProfileMutation(widget.profile.name, const {
        ProfileHealthMutation.providerAccess,
      });
    }
    return outcome;
  }

  Future<void> _openSignIn() async {
    final health = _activeHealth;
    final row = administrationRows(
      widget.profile.maybeInventory?.providers.value?['providers'],
    ).where((r) => r['id'] == widget.providerId).firstOrNull;
    final target = row == null
        ? null
        : ProviderSignInTarget.tryFromAccess(ProviderAccess(row));
    if (!mounted) return;
    if (target != null) {
      await adminPushProfile(
        context,
        widget.profile,
        (context, selected) =>
            AdminProviderSignIn(profile: selected, target: target),
      );
      return;
    }
    final recovery = ProviderRecovery(
      widget.profile,
      providerId: widget.providerId,
    );
    try {
      final observed = await recovery.observe(widget.providerId);
      final observedTarget = ProviderSignInTarget.tryFromAccess(observed);
      if (!mounted) return;
      if (observedTarget != null) {
        await adminPushProfile(
          context,
          widget.profile,
          (context, selected) =>
              AdminProviderSignIn(profile: selected, target: observedTarget),
        );
      } else {
        final rawCmd = observed.row['cli_command'];
        final command =
            rawCmd is String && rawCmd.trim().isNotEmpty
                ? rawCmd.trim()
                : (health != null && health.cliCommand.isNotEmpty
                    ? health.cliCommand
                    : null);
        await adminPush(
          context,
          (context) => AdminProviderInstructions(
            instructions: ProviderRecoveryInstructions(
              scope: widget.profile.label,
              name: observed.name,
              removal: false,
              claude: observed.id == 'claude-code',
              description: observed.id == 'claude-code'
                  ? 'Open Claude Code on ${widget.profile.server.connectionLabel} and use /login. Then return to Wing and check status.'
                  : 'Complete sign-in using the provider’s tool on ${widget.profile.server.connectionLabel}, then return to Wing and check status.',
              command: command,
            ),
          ),
        );
      }
    } finally {
      recovery.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final health = _activeHealth;
    final hasRefresh =
        (widget.authHealthStore?.supportsRefresh ?? false) ||
        widget.onRefreshAuth != null;
    final showBanner = health != null && health.isStale;
    if (!showBanner) return widget.detail;
    final tokens = WingTokens.of(context);
    return Column(
      children: [
        Expanded(child: widget.detail),
        Material(
          color: tokens.surface,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: tokens.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.lg,
                  WingSpacing.sm,
                  WingSpacing.lg,
                  WingSpacing.sm,
                ),
                child: ProviderAuthRecoveryBanner(
                  health: health,
                  onRefreshAuth: hasRefresh ? _refreshLiveAuth : null,
                  onSignIn: _openSignIn,
                  onHealthUpdated: (updated) {
                    widget.authHealthStore?.recordChanged(
                      updated,
                      profile: widget.profile.name,
                    );
                    if (mounted) setState(() => _localHealth = updated);
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Compact Studio recovery banner for a stale OAuth provider (`provider.auth.changed`).
///
/// Uses standalone [StudioCheckAction] + [StudioCheckIcon] (without driving
/// `StudioPageLoading`) so tapping Refresh shows an immediate single loading
/// cue in the icon button slot, clears recovery state when `provider.auth.refresh`
/// returns `healthy`, and keeps the icon-only Sign in action available if
/// credentials remain `stale` or live refresh is unsupported.
class ProviderAuthRecoveryBanner extends StatefulWidget {
  const ProviderAuthRecoveryBanner({
    super.key,
    required this.health,
    this.onRefreshAuth,
    this.onSignIn,
    this.onHealthUpdated,
  });

  final ProviderAuthHealth health;
  final Future<ProviderAuthRefreshOutcome> Function()? onRefreshAuth;
  final Future<void> Function()? onSignIn;
  final ValueChanged<ProviderAuthHealth>? onHealthUpdated;

  @override
  State<ProviderAuthRecoveryBanner> createState() =>
      _ProviderAuthRecoveryBannerState();
}

class _ProviderAuthRecoveryBannerState
    extends State<ProviderAuthRecoveryBanner> {
  late ProviderAuthHealth _health = widget.health;
  bool _refreshing = false;
  bool _signingIn = false;
  bool _unsupported = false;
  String? _error;

  @override
  void didUpdateWidget(ProviderAuthRecoveryBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.health != oldWidget.health) {
      _health = widget.health;
      if (_health.isHealthy) {
        _error = null;
      }
    }
    if (widget.onRefreshAuth != oldWidget.onRefreshAuth) {
      _unsupported = false;
    }
  }

  Future<bool> _handleRefresh() async {
    final refresh = widget.onRefreshAuth;
    if (refresh == null || _refreshing || _signingIn) return false;
    setState(() {
      _refreshing = true;
      _error = null;
    });
    try {
      final outcome = await refresh();
      if (!mounted) return false;
      final updated = outcome.health;
      if (updated != null) {
        _health = updated;
        widget.onHealthUpdated?.call(updated);
      }
      if (outcome.isHealthy) {
        setState(() {
          _refreshing = false;
          _error = null;
        });
        return true;
      }
      setState(() {
        _refreshing = false;
        if (outcome.isUnsupported) _unsupported = true;
        _error =
            outcome.message ??
            updated?.detail ??
            'Credentials are still stale. Sign in again.';
      });
      return false;
    } on Object catch (error) {
      if (!mounted) return false;
      setState(() {
        _refreshing = false;
        _error = providerRecoveryError(error);
      });
      return false;
    }
  }

  Future<void> _handleSignIn() async {
    final signIn = widget.onSignIn;
    if (signIn == null || _refreshing || _signingIn) return;
    setState(() {
      _signingIn = true;
      _error = null;
    });
    try {
      await signIn();
      if (!mounted) return;
      setState(() => _signingIn = false);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _signingIn = false;
        _error = providerRecoveryError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_health.isStale) return const SizedBox.shrink();
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final busy = _refreshing || _signingIn;
    final canRefresh = widget.onRefreshAuth != null && !_unsupported;
    final detailText =
        _error ??
        _health.detail ??
        'OAuth credentials are stale. Refresh to recover open sessions, or sign in again.';

    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.warning.withValues(alpha: 0.14),
        borderRadius: WingRadius.control,
      ),
      child: SizedBox.square(
        dimension: 34,
        child: Center(
          child: ExcludeSemantics(
            child: Icon(Icons.schedule, size: 18, color: tokens.warning),
          ),
        ),
      ),
    );

    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${_health.providerLabel} sign-in needs attention',
          style: tokens.typography.section.copyWith(color: tokens.warning),
        ),
        const SizedBox(height: 2),
        Semantics(
          liveRegion: _error != null,
          child: Text(
            detailText,
            style: tokens.typography.body.copyWith(
              fontSize: 13,
              height: 1.35,
              color: _error != null ? tokens.danger : tokens.muted,
            ),
          ),
        ),
      ],
    );

    final actionButtons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canRefresh)
          StudioCheckAction(
            key: ValueKey('provider-auth-refresh-action-${_health.provider}'),
            busy: _refreshing,
            enabled: !busy,
            onCheck: _handleRefresh,
            builder: (
              context, {
              required busy,
              required confirmed,
              required onPressed,
            }) => StudioButtonPress(
              child: IconButton(
                key: ValueKey('provider-auth-refresh-${_health.provider}'),
                tooltip: 'Refresh sign-in',
                onPressed: onPressed,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: StudioCheckIcon(
                  icon: Icons.refresh,
                  busy: busy,
                  confirmed: confirmed,
                  size: 20,
                  busySemanticsLabel:
                      'Refreshing ${_health.providerLabel} sign-in',
                  confirmedSemanticsLabel:
                      '${_health.providerLabel} sign-in refreshed',
                ),
              ),
            ),
          ),
        if (widget.onSignIn != null)
          StudioButtonPress(
            child: IconButton(
              key: ValueKey('provider-auth-signin-${_health.provider}'),
              tooltip: 'Sign in',
              onPressed: busy ? null : _handleSignIn,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: const Icon(Icons.login, size: 20),
            ),
          ),
      ],
    );

    return Card(
      key: ValueKey('provider-auth-recovery-banner-${_health.provider}'),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: largeText
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      badge,
                      const SizedBox(width: WingSpacing.md),
                      Expanded(child: copy),
                    ],
                  ),
                  if (canRefresh || widget.onSignIn != null) ...[
                    const SizedBox(height: WingSpacing.xs),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: actionButtons,
                    ),
                  ],
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  badge,
                  const SizedBox(width: WingSpacing.md),
                  Expanded(child: copy),
                  if (canRefresh || widget.onSignIn != null) ...[
                    const SizedBox(width: WingSpacing.xs),
                    actionButtons,
                  ],
                ],
              ),
      ),
    );
  }
}
