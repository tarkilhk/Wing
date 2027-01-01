import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import '../../models/app_connections.dart';
import '../../models/provider_access.dart';
import '../../models/provider_device_sign_in.dart';
import '../../models/provider_recovery.dart';
import '../../services/oauth_loopback.dart';
import '../../services/profile_quota_session.dart';
import '../../services/provider_device_sign_in_session.dart';
import '../../services/provider_recovery.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_action_label.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/subscription_quota_view.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';

Future<bool> _launchProviderBrowser(Uri url) => launchUrl(
  url,
  mode: LaunchMode.inAppBrowserView,
  browserConfiguration: const BrowserConfiguration(showTitle: true),
);

/// Shared controller bridging [AdminProviderDetail] and an outer recovery
/// banner so sign-in admission and progress stay under one owner.
class ProviderInlineSignInController extends ChangeNotifier {
  bool _active = false;
  Future<void> Function()? _requestHandler;

  bool get active => _active;

  void _attach(Future<void> Function() handler) {
    _requestHandler = handler;
  }

  void _detach(Future<void> Function() handler) {
    if (identical(_requestHandler, handler)) {
      _requestHandler = null;
      _setActive(false);
    }
  }

  void _setActive(bool value) {
    if (_active == value) return;
    _active = value;
    notifyListeners();
  }

  Future<void> requestSignIn() async {
    final handler = _requestHandler;
    if (handler != null) {
      await handler();
    }
  }
}

class AdminProviderDetail extends StatefulWidget {
  const AdminProviderDetail({
    super.key,
    required this.createSession,
    required this.onKeys,
    this.createQuotaSession,
    this.bindLoopback,
    this.openBrowser = _launchProviderBrowser,
    this.signInController,
  });
  final ProviderRecovery Function() createSession;
  final Future<void> Function(BuildContext) onKeys;
  final ProfileQuotaSession Function()? createQuotaSession;
  final OAuthLoopbackFactory? bindLoopback;
  final Future<bool> Function(Uri) openBrowser;
  final ProviderInlineSignInController? signInController;
  @override
  State<AdminProviderDetail> createState() => _AdminProviderDetailState();
}

class _AdminProviderDetailState extends State<AdminProviderDetail> {
  late final _recovery = widget.createSession();
  late final ProfileQuotaSession? _quotaSession = widget.createQuotaSession
      ?.call();
  final _scrollController = ScrollController();
  final _callback = TextEditingController();
  late final Future<void> _initialLoad;
  ProviderDeviceSignInSession? _signIn;
  bool _showExternalSignIn = false;
  bool _openingBrowser = false;
  Uri? _openedCliUrl;
  bool _leave = false;
  bool _handlingApproval = false;
  String? _signInNotice;

  ProviderRecoveryObservation? get _observation => _recovery.state.observation;
  bool get _isBusy => _recovery.state.busy;
  bool get _isRenewing => _recovery.state.renewing;
  String? get _noticeError => _recovery.state.error;
  String? get _notice => _recovery.state.message;
  bool get _signInPending => _signIn?.pending == true;
  bool get _signInBusy => _signIn?.busy == true;
  bool get _signInStarting => _signIn?.starting == true;
  bool get _signInActive => _signInPending || _signInBusy;
  bool get _canStartSignIn => _signIn == null || _signIn!.canStart;

  @override
  void initState() {
    super.initState();
    _recovery.addListener(_changed);
    _quotaSession?.addListener(_changed);
    widget.signInController?._attach(_startSignIn);
    _initialLoad = _recovery.refresh();
    unawaited(_initialLoad);
    unawaited(_quotaSession?.load());
  }

  @override
  void didUpdateWidget(AdminProviderDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signInController != widget.signInController) {
      oldWidget.signInController?._detach(_startSignIn);
      widget.signInController?._attach(_startSignIn);
      widget.signInController?._setActive(_signInActive);
    }
  }

  void _changed() {
    if (mounted) {
      setState(() {});
    }
  }

  void _syncControllerActive() {
    widget.signInController?._setActive(_signInActive);
  }

  void _disposeSignIn() {
    final session = _signIn;
    _signIn = null;
    if (session != null) {
      session.removeListener(_onSignInChanged);
      session.dispose();
    }
    _syncControllerActive();
  }

  @override
  void dispose() {
    widget.signInController?._detach(_startSignIn);
    _disposeSignIn();
    _scrollController.dispose();
    _callback.dispose();
    _recovery.removeListener(_changed);
    _recovery.dispose();
    _quotaSession?.removeListener(_changed);
    _quotaSession?.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients || _scrollController.offset <= 0) return;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (reducedMotion) {
      _scrollController.jumpTo(0);
    } else {
      unawaited(
        _scrollController.animateTo(
          0,
          duration: WingMotion.standard,
          curve: WingMotion.curve,
        ),
      );
    }
  }

  Future<void> _checkManually({bool clearSignIn = true}) async {
    if (_signInActive) return;
    if (clearSignIn && mounted && _signInNotice != null) {
      setState(() {
        _signInNotice = null;
      });
    }
    await Future.wait([
      _recovery.refresh(),
      if (_quotaSession != null) _quotaSession.refresh(),
    ]);
    if (!mounted || !clearSignIn) return;
    final signIn = _signIn;
    if (signIn == null) return;
    if (signIn.unknownStart) {
      // Preserve uncertainty across failed or unconfirmed refreshes. Only clear
      // the lock once the server explicitly verifies the provider is connected.
      if (_recovery.state.error == null &&
          _observation?.state == ProviderAccessState.connected) {
        _disposeSignIn();
        setState(() {});
      }
      return;
    }
    if (_recovery.state.error == null && signIn.canStart) {
      _disposeSignIn();
      setState(() {});
    }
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

  Future<void> _startSignIn() async {
    if (_signInActive || !_canStartSignIn) return;
    var access = _observation;
    if (access == null) {
      await _initialLoad;
      if (!mounted) return;
      access = _observation;
      if (access == null) {
        if (_isBusy) return;
        await _recovery.refresh();
        if (!mounted) return;
        access = _observation;
        if (access == null) return;
      }
    }
    if (_isBusy || _signInActive || !_canStartSignIn) return;
    final target = access.signIn;
    if (target == null) {
      setState(() {
        _showExternalSignIn = true;
      });
      _scrollToTop();
      return;
    }
    final existing = _signIn;
    final ProviderDeviceSignInSession session;
    if (existing != null) {
      if (!existing.canStart) return;
      if (existing.target.id == target.id &&
          existing.target.flow == target.flow) {
        session = existing;
      } else {
        _disposeSignIn();
        session = _recovery.createSignIn(
          target,
          bindLoopback: widget.bindLoopback,
        );
        _signIn = session;
        session.addListener(_onSignInChanged);
      }
    } else {
      session = _recovery.createSignIn(
        target,
        bindLoopback: widget.bindLoopback,
      );
      _signIn = session;
      session.addListener(_onSignInChanged);
    }
    _callback.clear();
    _openedCliUrl = null;
    _signInNotice = null;
    _showExternalSignIn = false;
    _handlingApproval = false;
    _scrollToTop();
    setState(() {});
    await session.start();
    if (mounted &&
        identical(_signIn, session) &&
        session.isPkce &&
        session.pending &&
        session.session?.authUrl != null) {
      await _openSignInBrowser();
    }
  }

  void _onSignInChanged() {
    if (!mounted) return;
    final session = _signIn;
    if (session == null) return;
    _syncControllerActive();
    if (session.callbackAccepted || !session.pending) {
      _callback.clear();
    }
    if (session.isCliLogin && session.pending) {
      final url = session.openUrl;
      if (url != null && url != _openedCliUrl) {
        _openedCliUrl = url;
        unawaited(_openSignInBrowser());
      }
    }
    if (session.status == ProviderDeviceStatus.approved && !_handlingApproval) {
      _handlingApproval = true;
      unawaited(Future.microtask(() => _finishApprovedSignIn(session)));
    }
    setState(() {});
  }

  Future<void> _finishApprovedSignIn(
    ProviderDeviceSignInSession session,
  ) async {
    final email = session.accountEmail;
    if (identical(_signIn, session)) {
      _disposeSignIn();
    }
    if (!mounted) return;
    setState(() {
      _handlingApproval = false;
      _signInNotice = email != null
          ? 'Sign-in saved for $email.'
          : 'Sign-in saved.';
    });
    await _checkManually(clearSignIn: false);
  }

  Future<void> _openSignInBrowser() async {
    final session = _signIn;
    final url = session?.openUrl;
    if (session == null || url == null || _openingBrowser) return;
    setState(() => _openingBrowser = true);
    try {
      if (!await widget.openBrowser(url)) {
        if (mounted && identical(_signIn, session)) {
          session.browserUnavailable();
        }
      }
    } catch (_) {
      if (mounted && identical(_signIn, session)) {
        session.browserUnavailable();
      }
    } finally {
      if (mounted) setState(() => _openingBrowser = false);
    }
  }

  Future<void> _submitSignInCallback() async {
    final session = _signIn;
    if (session == null) return;
    final callback = _callback.text;
    FocusScope.of(context).unfocus();
    final accepted = await session.submitCallback(callback);
    if (mounted && accepted) {
      _callback.clear();
    }
  }

  Future<void> _cancelSignIn({bool popAfter = false}) async {
    final session = _signIn;
    if (session == null) {
      if (popAfter && mounted) {
        setState(() => _leave = true);
        Navigator.pop(context);
      }
      return;
    }
    if (await session.cancel() && mounted) {
      _disposeSignIn();
      if (popAfter) {
        setState(() => _leave = true);
        Navigator.pop(context);
      } else {
        setState(() {});
      }
    }
  }

  Future<void> _fileRemoval() => _recovery.visit(
    () => adminPushCapturedProfile(
      context,
      (context) =>
          AdminProviderFileRemoval(createSession: _recovery.createFileReview),
    ),
  );
  Future<void> _keys() => _recovery.visit(() => widget.onKeys(context));

  Widget _buildSignInHeroAndForm(
    BuildContext context, {
    required ProviderRecoveryObservation access,
    required ProviderDeviceSignInSession session,
  }) {
    final tokens = WingTokens.of(context);
    final attempt = session.session!;
    final checkStatusButton = StudioCheckAction(
      key: const ValueKey('provider-sign-in-check-status'),
      busy: session.polling,
      enabled: !session.busy,
      onCheck: () async {
        await session.poll();
        return session.error == null;
      },
      builder:
          (
            context, {
            required busy,
            required confirmed,
            required onPressed,
          }) => StudioButtonPress(
            child: IconButton.outlined(
              tooltip: 'Check status',
              onPressed: onPressed,
              icon: StudioCheckIcon(
                icon: Icons.refresh,
                busy: busy,
                confirmed: confirmed,
                size: 18,
                busySemanticsLabel: 'Checking sign-in status',
                confirmedSemanticsLabel: 'Sign-in status checked',
              ),
            ),
          ),
    );
    final cancelButton = ConnectionSignInCancelButton(
      onPressed: session.canClose ? () => unawaited(_cancelSignIn()) : null,
      cancelling: session.cancelling,
    );

    if (attempt.isPkce) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConnectionDetailHeroCard(
            key: const ValueKey('provider-detail-status-card'),
            leading: ConnectionBrandMark(
              id: _recovery.providerId,
              label: access.name,
              kind: AppConnectionKind.provider,
              size: 48,
            ),
            title: session.callbackAccepted
                ? 'Authorization received'
                : 'Waiting for sign-in',
            titleColor: tokens.accent,
            statusLabel: 'Status: ${session.statusLabel}',
            statusColor: tokens.accent,
            highlightColor: tokens.accent,
            detail: session.callbackAccepted
                ? 'Waiting for Hermes to finish sign-in.'
                : session.target.id == 'google-ai-ultra'
                ? 'If Google asks you to match a number, find it in the Google sign-in tab. Use Recent apps to switch between that tab and the Google prompt.'
                : 'Approve access in your browser, then return to Wing.',
            actions: [
              if (!session.callbackAccepted)
                StudioButtonPress(
                  child: FilledButton(
                    onPressed:
                        session.submitting ||
                            session.cancelling ||
                            _openingBrowser
                        ? null
                        : _openSignInBrowser,
                    child: StudioActionLabel(
                      'Open sign-in page',
                      busy: _openingBrowser,
                    ),
                  ),
                ),
              checkStatusButton,
              cancelButton,
            ],
          ),
          if (!session.callbackAccepted) ...[
            const SizedBox(height: WingSpacing.md),
            ConnectionSignInCallbackCard(
              instructions: session.manualOnly
                  ? 'After approving access, copy the full address from your browser and paste it below, even if the page does not load.'
                  : 'Return to Wing after approval. If your browser stops on a localhost page, paste its full address below.',
              fieldLabel: attempt.callbackUri != null
                  ? 'Callback URL'
                  : 'Authorization code or callback URL',
              controller: _callback,
              enabled: session.canSubmit,
              busy: session.submitting,
              onSubmit: _submitSignInCallback,
            ),
          ],
        ],
      );
    }

    if (attempt.isCliLogin) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConnectionDetailHeroCard(
            key: const ValueKey('provider-detail-status-card'),
            leading: ConnectionBrandMark(
              id: _recovery.providerId,
              label: access.name,
              kind: AppConnectionKind.provider,
              size: 48,
            ),
            title: 'Waiting for sign-in',
            titleColor: tokens.accent,
            statusLabel: 'Status: ${session.statusLabel}',
            statusColor: tokens.accent,
            highlightColor: tokens.accent,
            detail: session.openUrl != null
                ? 'Finish sign-in in your browser. If the CLI prompts for a code, paste it below.'
                : 'Waiting for sign-in link from the provider CLI…',
            body:
                session.cliMessage != null ||
                    (session.error != null && session.openUrl != null)
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (session.cliMessage case final message?)
                        Text(
                          message,
                          style: tokens.typography.body.copyWith(
                            fontSize: 13,
                            height: 1.35,
                            color: tokens.muted,
                          ),
                        ),
                      if (session.error != null && session.openUrl != null) ...[
                        if (session.cliMessage != null)
                          const SizedBox(height: WingSpacing.sm),
                        AdminCodeBlock(text: session.openUrl.toString()),
                      ],
                    ],
                  )
                : null,
            actions: [
              if (session.openUrl != null)
                StudioButtonPress(
                  child: FilledButton(
                    onPressed:
                        session.submitting ||
                            session.cancelling ||
                            _openingBrowser
                        ? null
                        : _openSignInBrowser,
                    child: StudioActionLabel(
                      'Open sign-in page',
                      busy: _openingBrowser,
                    ),
                  ),
                ),
              checkStatusButton,
              cancelButton,
            ],
          ),
          if (!session.callbackAccepted) ...[
            const SizedBox(height: WingSpacing.md),
            ConnectionSignInCallbackCard(
              instructions:
                  'If the provider CLI asks for a verification code, paste it below to continue.',
              fieldLabel: 'Sign-in code (if requested)',
              controller: _callback,
              enabled: session.canSubmit,
              busy: session.submitting,
              onSubmit: _submitSignInCallback,
              keyboardType: TextInputType.text,
            ),
          ],
        ],
      );
    }

    return ConnectionDetailHeroCard(
      key: const ValueKey('provider-detail-status-card'),
      leading: ConnectionBrandMark(
        id: _recovery.providerId,
        label: access.name,
        kind: AppConnectionKind.provider,
        size: 48,
      ),
      title: 'Waiting for sign-in',
      titleColor: tokens.accent,
      statusLabel: 'Status: ${session.statusLabel}',
      statusColor: tokens.accent,
      highlightColor: tokens.accent,
      detail: attempt.userCode != null
          ? 'Enter this code on the sign-in page.'
          : 'Continue sign-in on the verification page.',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (attempt.userCode case final userCode?)
            AdminCodeBlock(
              text: userCode,
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontFamily: 'monospace',
                letterSpacing: 1.5,
              ),
              copyTooltip: 'Copy code',
            ),
          if (session.error != null && attempt.verificationUrl != null) ...[
            if (attempt.userCode != null) const SizedBox(height: WingSpacing.sm),
            AdminCodeBlock(text: attempt.verificationUrl.toString()),
          ],
        ],
      ),
      actions: [
        if (attempt.verificationUrl != null)
          StudioButtonPress(
            child: FilledButton(
              onPressed: _openingBrowser ? null : _openSignInBrowser,
              child: StudioActionLabel(
                'Open sign-in page',
                busy: _openingBrowser,
              ),
            ),
          ),
        checkStatusButton,
        cancelButton,
      ],
    );
  }

  Widget _buildExternalInstructionsPanel(
    BuildContext context,
    ProviderRecoveryInstructions instructions,
  ) {
    final tokens = WingTokens.of(context);
    final command = instructions.command;
    return AdminGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(WingSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Server sign-in',
                      style: tokens.typography.section,
                    ),
                  ),
                  StudioButtonPress(
                    child: IconButton(
                      tooltip: 'Dismiss instructions',
                      onPressed: () =>
                          setState(() => _showExternalSignIn = false),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: WingSpacing.xs),
              Text(
                instructions.description,
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  height: 1.35,
                  color: tokens.muted,
                ),
              ),
              if (command != null) ...[
                const SizedBox(height: WingSpacing.md),
                Text(
                  'Command supplied by Hermes',
                  style: tokens.typography.label.copyWith(
                    color: tokens.muted,
                    letterSpacing: 0,
                  ),
                ),
                const SizedBox(height: WingSpacing.xs),
                AdminCodeBlock(text: command, copyTooltip: 'Copy command'),
                if (instructions.claude)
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
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = _observation;
    final tokens = WingTokens.of(context);
    final canRenew = access?.canRenew == true;
    final key = access?.managesKeys == true;
    final expired = access?.expired == true;
    final connected = access?.state == ProviderAccessState.connected;
    final hasRemovalRow =
        access != null && (access.canRemove || access.canReviewFile);
    final hasRemovalInstructions = access?.hasRemovalInstructions == true;

    final quotaState = _quotaSession?.state;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final showQuotaLoading =
        quotaState != null &&
        quotaState.loading &&
        quotaState.snapshots.isEmpty;
    final signIn = _signIn;
    final signInPending = _signInPending && signIn?.session != null;
    final signInActive = _signInActive;
    final signInButtonLabel =
        signIn != null && signIn.statusIsError && signIn.showStart
        ? 'Start again'
        : access?.signInLabel ?? 'Sign in';

    return ReadRecovery(
      shouldRetry: () => !_leave && signIn?.canRecover == true,
      retry: () => signIn!.poll(),
      child: PopScope(
        canPop: _leave || (!_isBusy && !signInActive),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && signInPending && !_signInBusy) {
            unawaited(_cancelSignIn(popAfter: true));
          }
        },
        child: AdminPage(
          title: access?.name ?? 'Provider account',
          scope: _recovery.scopeLabel,
          child: StudioRefresh(
            available: false,
            enabled: !_isBusy && !signInActive,
            label: 'Checking provider',
            onRefresh: _checkManually,
            child: ListView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(WingSpacing.lg),
              children: [
                if (_noticeError != null) ...[
                  AdminNotice.error(_noticeError!),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (signIn?.error case final error?) ...[
                  AdminNotice.error(error),
                  const SizedBox(height: WingSpacing.sm),
                ] else if (signIn != null && signIn.statusIsError) ...[
                  AdminNotice.error('Status: ${signIn.statusLabel}'),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (_notice != null) ...[
                  Semantics(liveRegion: true, child: AdminNotice(_notice!)),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (_signInNotice case final notice?) ...[
                  Semantics(liveRegion: true, child: AdminNotice(notice)),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (access == null && _isBusy)
                  const StudioPageLoading(
                    active: true,
                    label: 'Loading provider',
                    child: ConnectionDetailSkeleton(sectionRows: 2),
                  ),
                if (access != null) ...[
                  if (signInPending && signIn != null)
                    _buildSignInHeroAndForm(
                      context,
                      access: access,
                      session: signIn,
                    )
                  else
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
                              onPressed: _isBusy || signInActive
                                  ? null
                                  : _renew,
                              child: StudioActionLabel(
                                'Renew access',
                                busy: _isRenewing,
                              ),
                            ),
                          ),
                        if (key)
                          StudioButtonPress(
                            child: FilledButton(
                              onPressed: _isBusy || signInActive ? null : _keys,
                              child: const Text('Manage API keys'),
                            ),
                          )
                        else if (!canRenew)
                          StudioButtonPress(
                            child: FilledButton(
                              onPressed:
                                  _isBusy || signInActive || !_canStartSignIn
                                  ? null
                                  : _startSignIn,
                              child: StudioActionLabel(
                                signInButtonLabel,
                                busy: _signInStarting,
                              ),
                            ),
                          )
                        else
                          StudioButtonPress(
                            child: OutlinedButton(
                              onPressed:
                                  _isBusy || signInActive || !_canStartSignIn
                                  ? null
                                  : _startSignIn,
                              child: StudioActionLabel(
                                signInButtonLabel,
                                busy: _signInStarting,
                              ),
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
                  if (!signInPending &&
                      _showExternalSignIn &&
                      access.signIn == null &&
                      !access.managesKeys) ...[
                    const SizedBox(height: WingSpacing.md),
                    _buildExternalInstructionsPanel(
                      context,
                      _recovery.instructions(),
                    ),
                  ],
                  AnimatedSize(
                    duration: reducedMotion
                        ? Duration.zero
                        : WingMotion.standard,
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
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                            onTap: _isBusy || signInActive ? null : _remove,
                          )
                        else if (access.canReviewFile)
                          AdminActionRow(
                            title: 'Delete saved credentials',
                            subtitle: 'Shared file on the server',
                            icon: Icons.delete_outline,
                            destructive: true,
                            onTap: _isBusy || signInActive
                                ? null
                                : _fileRemoval,
                          ),
                      ],
                    ),
                  ],
                  if (hasRemovalInstructions) ...[
                    const SizedBox(height: WingSpacing.md),
                    Builder(
                      builder: (context) {
                        final removal = _recovery.instructions(removal: true);
                        return AdminDisclosureCard(
                          title: 'Removal options',
                          children: [
                            Text(
                              removal.description,
                              style: tokens.typography.body.copyWith(
                                fontSize: 13,
                                height: 1.35,
                                color: tokens.muted,
                              ),
                            ),
                            const SizedBox(height: WingSpacing.sm),
                            Text(
                              'Removing an external sign-in can affect other profiles and tools using it.',
                              style: tokens.typography.body.copyWith(
                                fontSize: 13,
                                height: 1.35,
                                color: tokens.warning,
                              ),
                            ),
                            if (removal.command case final command?) ...[
                              const SizedBox(height: WingSpacing.md),
                              Text(
                                'Command supplied by Hermes',
                                style: tokens.typography.label.copyWith(
                                  color: tokens.muted,
                                  letterSpacing: 0,
                                ),
                              ),
                              const SizedBox(height: WingSpacing.xs),
                              AdminCodeBlock(
                                text: command,
                                copyTooltip: 'Copy command',
                              ),
                            ],
                            if (removal.hint case final hint?)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: WingSpacing.sm,
                                ),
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
                        );
                      },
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
