import 'dart:async';

import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/provider_inventory.dart';
import '../../models/provider_device_sign_in.dart';
import '../../services/administration_repository.dart';
import '../../services/oauth_loopback.dart';
import '../../services/provider_inventory_session.dart';
import '../../services/provider_credential_edit_session.dart';
import '../../services/provider_device_sign_in_session.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/studio_action_label.dart';
import '../../widgets/studio_error.dart';
import 'admin_widgets.dart';

class AdminServiceKeyCatalog extends StatefulWidget {
  const AdminServiceKeyCatalog({super.key, required this.profile});
  final ProfileAdministration profile;
  @override
  State<AdminServiceKeyCatalog> createState() => _AdminServiceKeyCatalogState();
}

class _AdminServiceKeyCatalogState extends State<AdminServiceKeyCatalog> {
  late final session = ProviderInventorySession(
    widget.profile,
    scope: ProviderInventoryScope.catalog,
  );
  @override
  void initState() {
    super.initState();
    session.refresh();
  }

  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }

  Future<void> _open(ProviderEnvironmentField field) async {
    await adminPushProfile(
      context,
      session.profile,
      (context, profile) => AdminSecretPage(profile: profile, name: field.key),
    );
    await session.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return AdminPage(
      title: 'Add service key',
      scope: session.profile.label,
      child: ProviderInventoryBody(
        session: session,
        builder: (data) => StudioRefresh(
          available: false,
          enabled: !session.loading,
          label: 'Refreshing credentials',
          onRefresh: session.refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(WingSpacing.lg),
          children: [
            viewportSelection(
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Find a service',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: session.search,
                selectionWidthStyle: .tight,
              ),
            ),
            const SizedBox(height: WingSpacing.md),
            if (session.keys.isEmpty)
              const AdminNotice('No services match this search.')
            else
              AdminGroup(
                children: [
                  for (final field in session.keys)
                    StudioButtonPress(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.md,
                        ),
                        minTileHeight: 56,
                        minVerticalPadding: WingSpacing.sm,
                        leading: Icon(
                          Icons.key_outlined,
                          size: 20,
                          color: field.isSet ? tokens.success : tokens.muted,
                        ),
                        title: Wrap(
                          spacing: WingSpacing.sm,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              field.label,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (field.isSet)
                              AdminStatusPill(
                                label: 'Key stored',
                                color: tokens.success,
                              ),
                          ],
                        ),
                        subtitle: Text(
                          field.key,
                          style: tokens.typography.mono.copyWith(
                            fontSize: 12,
                            color: tokens.muted,
                          ),
                        ),
                        trailing: Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: tokens.muted,
                        ),
                        onTap: () => _open(field),
                      ),
                    ),
                ],
              ),
          ],
          ),
        ),
      ),
    );
  }
}

/// Presents passive load/error facts; read ordering and retention belong to the owner.
class ProviderInventoryBody extends StatelessWidget {
  const ProviderInventoryBody({
    super.key,
    required this.session,
    required this.builder,
  });
  final ProviderInventorySession session;
  final Widget Function(ProviderInventory) builder;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => ReadRecovery(
      shouldRetry: () => session.canRecover,
      retry: session.refresh,
      child: StudioLoadingRegion(
        available: session.observation != null,
        busy: session.loading,
        label: 'Loading credentials',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (session.error != null)
              Flexible(
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AdminNotice.error(
                      '${session.observation == null ? '' : 'Last checked ${TimeOfDay.fromDateTime(session.observation!.checkedAt).format(context)}. '}${session.error}',
                      retry: session.loading ? null : session.refresh,
                    ),
                  ),
                ),
              ),
            if (session.observation case final data?)
              Expanded(key: const ValueKey('content'), child: builder(data)),
          ],
        ),
      ),
    ),
  );
}

/// Prepares the selected owner's metadata before admitting a credential draft.
/// Callers supply identity, never a baseline captured from another inventory.
class AdminSecretPage extends StatefulWidget {
  const AdminSecretPage({super.key, required this.profile, required this.name});
  final ProfileAdministration profile;
  final String name;
  @override
  State<AdminSecretPage> createState() => _AdminSecretPageState();
}

class _AdminSecretPageState extends State<AdminSecretPage> {
  late ProviderInventorySession _inventory;

  void _prepare() {
    _inventory = ProviderInventorySession(
      widget.profile,
      scope: ProviderInventoryScope.catalog,
    )..refresh();
  }

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(AdminSecretPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.profile.server, widget.profile.server) ||
        oldWidget.profile.name != widget.profile.name ||
        oldWidget.name != widget.name) {
      _inventory.dispose();
      _prepare();
    }
  }

  @override
  void dispose() {
    _inventory.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _inventory,
    builder: (context, _) {
      final field = _inventory.observation?.keys
          .where((field) => field.key == widget.name)
          .firstOrNull;
      if (!_inventory.loading &&
          _inventory.error == null &&
          field != null &&
          field.editable) {
        return _CredentialEditor(
          key: ValueKey((
            widget.profile.server,
            widget.profile.name,
            widget.name,
          )),
          profile: widget.profile,
          name: field.key,
          isSet: field.isSet,
        );
      }
      return AdminPage(
        title: widget.name,
        scope: widget.profile.label,
        child: ReadRecovery(
          key: ObjectKey(_inventory),
          shouldRetry: () => _inventory.canRecover,
          retry: _inventory.refresh,
          child: StudioPageLoading(
            active: _inventory.loading,
            label: 'Loading credential',
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!_inventory.loading)
                  AdminNotice.error(
                    _inventory.error ?? 'This credential is unavailable.',
                    retry: _inventory.refresh,
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _CredentialEditor extends StatefulWidget {
  const _CredentialEditor({
    super.key,
    required this.profile,
    required this.name,
    required this.isSet,
  });
  final ProfileAdministration profile;
  final String name;
  final bool isSet;
  @override
  State<_CredentialEditor> createState() => _CredentialEditorState();
}

class _CredentialEditorState extends State<_CredentialEditor> {
  final _input = TextEditingController();
  late final session = ProviderCredentialEditSession(
    widget.profile,
    key: widget.name,
    isSet: widget.isSet,
  );
  bool _leave = false;
  @override
  void dispose() {
    _input.dispose();
    session.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (session.busy) {
      return;
    }
    if (session.dirty &&
        !await adminConfirm(
          context,
          'Discard key?',
          'The new credential has not been confirmed as saved.',
          action: 'Discard',

          actionIcon: Icons.delete_outline,
          destructive: true,
        )) {
      return;
    }
    if (mounted) {
      setState(() => _leave = true);
      Navigator.pop(context);
    }
  }

  Future<void> _save({required bool remove}) async {
    if (remove &&
        !await adminConfirm(
          context,
          'Remove saved key?',
          'This removes the saved key from ${session.profile.name}. Other credential sources may still be available. The key is not revoked at its provider.',
          action: 'Remove',

          actionIcon: Icons.delete_outline,
          destructive: true,
        )) {
      return;
    }
    final outcome = await session.save(remove: remove);
    if (!mounted) {
      return;
    }
    if (outcome == ProviderCredentialOutcome.saved ||
        outcome == ProviderCredentialOutcome.removed) {
      _input.clear();
      setState(() => _leave = true);
      adminMessage(
        context,
        outcome == ProviderCredentialOutcome.removed
            ? 'Credential removed from this owner.'
            : 'Credential saved. Refresh provider readiness to check access.',
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      return PopScope(
        canPop: _leave || (!session.busy && !session.dirty),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            _close();
          }
        },
        child: AdminPage(
          title: session.key,
          scope: session.profile.label,
          bottomNavigationBar: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.raised,
              border: Border(top: BorderSide(color: tokens.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: WingSpacing.lg,
                  vertical: WingSpacing.sm,
                ),
                child: StudioFormActions(
                  onCancel: session.busy ? null : _close,
                  onConfirm: session.canSave
                      ? () => _save(remove: false)
                      : null,
                  confirmLabel: 'Save credential',
                  busy: session.busy,
                  progressLabel: 'Saving credential',
                ),
              ),
            ),
          ),
          child: ListView(
            padding: const EdgeInsets.all(WingSpacing.lg),
            children: [
              if (session.error case final error?) AdminNotice.error(error),
              if (session.reviewRequired)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: StudioButtonPress(
                    child: TextButton(
                      onPressed: session.busy ? null : session.review,
                      child: const Text('Refresh and review'),
                    ),
                  ),
                ),
              AdminGroup(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(WingSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.key_outlined,
                              size: 18,
                              color: session.isSet
                                  ? tokens.success
                                  : tokens.muted,
                            ),
                            const SizedBox(width: WingSpacing.sm),
                            Expanded(
                              child: Text(
                                session.isSet
                                    ? 'Stored on server'
                                    : 'Not stored yet',
                                style: tokens.typography.section.copyWith(
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            AdminStatusPill(
                              label: session.isSet ? 'Set' : 'Not set',
                              color: session.isSet
                                  ? tokens.success
                                  : tokens.muted,
                              filled: session.isSet,
                            ),
                          ],
                        ),
                        const SizedBox(height: WingSpacing.xs),
                        Text(
                          'Enter a new credential. Existing secret values are never loaded into this form.',
                          style: tokens.typography.body.copyWith(
                            fontSize: 13,
                            height: 1.35,
                            color: tokens.muted,
                          ),
                        ),
                        const SizedBox(height: WingSpacing.md),
                        viewportSelection(
                          TextField(
                            controller: _input,
                            obscureText: true,
                            enabled: !session.busy,
                            autocorrect: false,
                            enableSuggestions: false,
                            autofillHints: const [AutofillHints.password],
                            decoration: const InputDecoration(
                              labelText: 'New credential',
                            ),
                            onChanged: session.setDraft,
                            selectionWidthStyle: .tight,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (session.isSet) ...[
                const SizedBox(height: WingSpacing.md),
                AdminGroup(
                  children: [
                    AdminActionRow(
                      title: 'Remove stored credential',
                      icon: Icons.delete_outline,
                      destructive: true,
                      showChevron: false,
                      onTap: session.canRemove
                          ? () => _save(remove: true)
                          : null,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

Future<bool> _launchProviderBrowser(Uri url) => launchUrl(
  url,
  mode: LaunchMode.inAppBrowserView,
  browserConfiguration: const BrowserConfiguration(showTitle: true),
);

class AdminProviderSignIn extends StatefulWidget {
  const AdminProviderSignIn({
    super.key,
    required this.profile,
    required this.target,
    this.bindLoopback = OAuthLoopback.bind,
    this.openBrowser = _launchProviderBrowser,
  });
  final ProfileAdministration profile;
  final ProviderSignInTarget target;
  final OAuthLoopbackFactory bindLoopback;
  final Future<bool> Function(Uri) openBrowser;
  @override
  State<AdminProviderSignIn> createState() => _AdminProviderSignInState();
}

class _AdminProviderSignInState extends State<AdminProviderSignIn> {
  late final session = ProviderDeviceSignInSession(
    widget.profile,
    widget.target,
    bindLoopback: widget.bindLoopback,
  );
  final _callback = TextEditingController();
  bool _leave = false;
  bool _openingBrowser = false;
  Uri? _openedCliUrl;

  @override
  void initState() {
    super.initState();
    session.addListener(_onSessionChanged);
    unawaited(_start());
  }

  void _onSessionChanged() {
    if (!mounted) {
      return;
    }
    if (session.callbackAccepted || !session.pending) {
      _callback.clear();
    }
    if (session.isCliLogin && session.pending) {
      final url = session.openUrl;
      if (url != null && url != _openedCliUrl) {
        _openedCliUrl = url;
        unawaited(_openBrowser());
      }
    }
  }

  @override
  void dispose() {
    session.removeListener(_onSessionChanged);
    _callback.dispose();
    session.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    _openedCliUrl = null;
    await session.start();
    if (mounted &&
        session.isPkce &&
        session.pending &&
        session.session?.authUrl != null) {
      await _openBrowser();
    }
  }

  Future<void> _submit() async {
    final callback = _callback.text;
    FocusScope.of(context).unfocus();
    final accepted = await session.submitCallback(callback);
    if (mounted && accepted) {
      _callback.clear();
    }
  }

  Future<void> _close() async {
    if (await session.cancel() && mounted) {
      setState(() => _leave = true);
      Navigator.pop(context);
    }
  }

  Future<void> _openBrowser() async {
    final url = session.openUrl;
    if (url == null || _openingBrowser) {
      return;
    }
    setState(() => _openingBrowser = true);
    try {
      if (!await widget.openBrowser(url)) {
        session.browserUnavailable();
      }
    } catch (_) {
      session.browserUnavailable();
    } finally {
      if (mounted) setState(() => _openingBrowser = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      final attempt = session.session;
      final approved = session.status == ProviderDeviceStatus.approved;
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
              child: TextButton(
                onPressed: onPressed,
                child: StudioActionLabel.check(
                  'Check status',
                  icon: Icons.refresh,
                  busy: busy,
                  confirmed: confirmed,
                ),
              ),
            ),
      );
      return ReadRecovery(
        shouldRetry: () => session.canRecover,
        retry: session.poll,
        child: PopScope(
          canPop: _leave || (!session.pending && !session.busy),
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              _close();
            }
          },
          child: AdminPage(
            title: 'Sign in to ${session.target.name}',
            scope: session.profile.label,
            child: ListView(
              padding: const EdgeInsets.all(WingSpacing.lg),
              children: [
                AdminScopeNote(
                  'Save this sign-in for ${session.profile.name} on ${session.profile.server.connectionLabel}.',
                ),
                const SizedBox(height: WingSpacing.md),
                if (session.error case final error?) ...[
                  AdminNotice.error(error),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (session.starting)
                  const StudioPageLoading.waiting(label: 'Starting sign-in'),
                if (attempt == null && session.showStart && !session.starting)
                  AdminStatusCard(
                    icon: Icons.login_outlined,
                    iconColor: tokens.accent,
                    title: 'Sign-in ready',
                    actions: [
                      StudioButtonPress(
                        child: FilledButton(
                          onPressed: session.canStart ? _start : null,
                          child: StudioActionLabel(
                            'Try again',
                            busy: session.starting,
                          ),
                        ),
                      ),
                      _closeButton(),
                    ],
                  ),
                if (attempt != null) ...[
                  if (session.statusIsError) ...[
                    StudioError('Status: ${session.statusLabel}'),
                    const SizedBox(height: WingSpacing.md),
                    Wrap(
                      spacing: WingSpacing.sm,
                      runSpacing: WingSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (session.showStart && !session.starting)
                          StudioButtonPress(
                            child: FilledButton(
                              onPressed: session.canStart ? _start : null,
                              child: StudioActionLabel(
                                'Start again',
                                busy: session.starting,
                              ),
                            ),
                          ),
                        _closeButton(),
                      ],
                    ),
                  ] else if (approved)
                    AdminStatusCard(
                      icon: Icons.check_circle_outline,
                      iconColor: tokens.success,
                      title: 'Sign-in saved',
                      detail: session.accountEmail != null
                          ? 'Sign-in saved for ${session.accountEmail}. Return to check credential status.'
                          : 'Sign-in saved. Return to check credential status.',
                      actions: [_closeButton()],
                    )
                  else if (session.pending && attempt.isPkce) ...[
                    AdminStatusCard(
                      icon: Icons.open_in_browser_outlined,
                      iconColor: tokens.accent,
                      title: 'Status: ${session.statusLabel}',
                      detail: session.callbackAccepted
                          ? 'Authorization received. Waiting for Hermes to finish sign-in.'
                          : session.target.id == 'google-ai-ultra'
                          ? 'If Google asks you to match a number, find it in the Google sign-in tab. Use Recent apps to switch between that tab and the Google prompt.'
                          : null,
                      actions: [
                        if (!session.callbackAccepted)
                          StudioButtonPress(
                            child: FilledButton(
                              onPressed:
                                  session.submitting ||
                                      session.cancelling ||
                                      _openingBrowser
                                  ? null
                                  : _openBrowser,
                              child: StudioActionLabel(
                                'Open sign-in page',
                                busy: _openingBrowser,
                              ),
                            ),
                          ),
                        checkStatusButton,
                        _closeButton(),
                      ],
                    ),
                    if (!session.callbackAccepted) ...[
                      const SizedBox(height: WingSpacing.md),
                      AdminGroup(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(WingSpacing.md),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  session.manualOnly
                                      ? 'After approving access, copy the full address from your browser and paste it below, even if the page does not load.'
                                      : 'Return to Wing after approval. If your browser stops on a localhost page, paste its full address below.',
                                  style: tokens.typography.body.copyWith(
                                    fontSize: 13,
                                    height: 1.35,
                                    color: tokens.muted,
                                  ),
                                ),
                                const SizedBox(height: WingSpacing.md),
                                viewportSelection(
                                  TextField(
                                    controller: _callback,
                                    enabled: session.canSubmit,
                                    obscureText: true,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    keyboardType: TextInputType.url,
                                    textInputAction: TextInputAction.done,
                                    decoration: InputDecoration(
                                      labelText: attempt.callbackUri != null
                                          ? 'Callback URL'
                                          : 'Authorization code or callback URL',
                                    ),
                                    onSubmitted: (_) => _submit(),
                                    selectionWidthStyle: .tight,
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
                              children: [
                                StudioButtonPress(
                                  child: OutlinedButton(
                                    onPressed: session.canSubmit
                                        ? _submit
                                        : null,
                                    child: StudioActionLabel(
                                      'Complete sign-in',
                                      busy: session.submitting,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ] else if (session.pending && attempt.isCliLogin) ...[
                    AdminStatusCard(
                      icon: session.openUrl != null
                          ? Icons.open_in_browser_outlined
                          : Icons.terminal_outlined,
                      iconColor: tokens.accent,
                      title: 'Status: ${session.statusLabel}',
                      detail: session.openUrl != null
                          ? 'Finish sign-in in your browser. If the CLI prompts for a code, paste it below.'
                          : 'Waiting for sign-in link from the provider CLI…',
                      body:
                          session.cliMessage != null ||
                              (session.error != null &&
                                  session.openUrl != null)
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
                                if (session.error != null &&
                                    session.openUrl != null) ...[
                                  if (session.cliMessage != null)
                                    const SizedBox(height: WingSpacing.sm),
                                  AdminCodeBlock(
                                    text: session.openUrl.toString(),
                                  ),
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
                                  : _openBrowser,
                              child: StudioActionLabel(
                                'Open sign-in page',
                                busy: _openingBrowser,
                              ),
                            ),
                          ),
                        checkStatusButton,
                        _closeButton(),
                      ],
                    ),
                    if (!session.callbackAccepted) ...[
                      const SizedBox(height: WingSpacing.md),
                      AdminGroup(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(WingSpacing.md),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'If the provider CLI asks for a verification code, paste it below to continue.',
                                  style: tokens.typography.body.copyWith(
                                    fontSize: 13,
                                    height: 1.35,
                                    color: tokens.muted,
                                  ),
                                ),
                                const SizedBox(height: WingSpacing.md),
                                viewportSelection(
                                  TextField(
                                    controller: _callback,
                                    enabled: session.canSubmit,
                                    obscureText: true,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    textInputAction: TextInputAction.done,
                                    decoration: const InputDecoration(
                                      labelText: 'Sign-in code (if requested)',
                                    ),
                                    onSubmitted: (_) => _submit(),
                                    selectionWidthStyle: .tight,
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
                              children: [
                                StudioButtonPress(
                                  child: OutlinedButton(
                                    onPressed: session.canSubmit
                                        ? _submit
                                        : null,
                                    child: StudioActionLabel(
                                      'Complete sign-in',
                                      busy: session.submitting,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ] else if (session.pending) ...[
                    AdminStatusCard(
                      icon: Icons.key_outlined,
                      iconColor: tokens.accent,
                      title: 'Status: ${session.statusLabel}',
                      detail: attempt.userCode != null
                          ? 'Enter this code on the sign-in page.'
                          : 'Continue sign-in on the verification page.',
                      body: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (attempt.userCode case final userCode?)
                            AdminCodeBlock(
                              text: userCode,
                              style: Theme.of(context).textTheme.headlineMedium
                                  ?.copyWith(
                                    fontFamily: 'monospace',
                                    letterSpacing: 1.5,
                                  ),
                              copyTooltip: 'Copy code',
                            ),
                          if (session.error != null &&
                              attempt.verificationUrl != null) ...[
                            if (attempt.userCode != null)
                              const SizedBox(height: WingSpacing.sm),
                            AdminCodeBlock(
                              text: attempt.verificationUrl.toString(),
                            ),
                          ],
                        ],
                      ),
                      actions: [
                        if (attempt.verificationUrl != null)
                          StudioButtonPress(
                            child: FilledButton(
                              onPressed: _openingBrowser ? null : _openBrowser,
                              child: StudioActionLabel(
                                'Open sign-in page',
                                busy: _openingBrowser,
                              ),
                            ),
                          ),
                        checkStatusButton,
                        _closeButton(),
                      ],
                    ),
                  ] else ...[
                    AdminStatusCard(
                      icon: Icons.info_outline,
                      iconColor: tokens.muted,
                      title: 'Status: ${session.statusLabel}',
                      actions: [
                        if (session.showStart && !session.starting)
                          StudioButtonPress(
                            child: FilledButton(
                              onPressed: session.canStart ? _start : null,
                              child: StudioActionLabel(
                                'Start again',
                                busy: session.starting,
                              ),
                            ),
                          ),
                        _closeButton(),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _closeButton() => StudioButtonPress(
    child: IconButton.outlined(
      tooltip: session.pending ? 'Cancel sign-in' : 'Close',
      onPressed: session.canClose ? _close : null,
      icon: session.cancelling
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.close),
    ),
  );
}
