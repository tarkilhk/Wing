import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import '../../models/app_connections.dart';
import '../../models/provider_device_sign_in.dart';
import '../../models/provider_inventory.dart';
import '../../services/administration_repository.dart';
import '../../services/connection_custom_icon_store.dart';
import '../../services/oauth_loopback.dart';
import '../../services/operator_tools_session.dart';
import '../../services/provider_credential_edit_session.dart';
import '../../services/provider_device_sign_in_session.dart';
import '../../services/provider_inventory_session.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_action_label.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import 'admin_operator_panels.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';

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
    return ConnectionCustomIconScope(
      store: ConnectionCustomIconStore.shared,
      server: session.profile.server,
      child: AdminPage(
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
                        leading: ConnectionBrandMark(
                          id: field.canonicalProviderSlug.isNotEmpty
                              ? field.canonicalProviderSlug
                              : field.key,
                          label: field.displayName,
                          kind: field.isModelProvider
                              ? AppConnectionKind.provider
                              : null,
                          size: 32,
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
          field: field,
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
    required this.field,
  });
  final ProfileAdministration profile;
  final ProviderEnvironmentField field;
  @override
  State<_CredentialEditor> createState() => _CredentialEditorState();
}

class _CredentialEditorState extends State<_CredentialEditor> {
  final _input = TextEditingController();
  late final session = ProviderCredentialEditSession(
    widget.profile,
    key: widget.field.key,
    isSet: widget.field.isSet,
  );
  CredentialPoolSession? _poolSession;
  late bool _obscure = widget.field.isPassword;
  bool _leave = false;

  String get _providerSlug => widget.field.canonicalProviderSlug;
  bool get _supportsBackupPool =>
      widget.field.isModelProvider && _providerSlug.isNotEmpty;

  CredentialPoolSession _ensurePoolSession() {
    return _poolSession ??= CredentialPoolSession(widget.profile);
  }

  @override
  void dispose() {
    _input.dispose();
    _poolSession?.dispose();
    session.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    if (session.busy) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      adminMessage(context, 'Clipboard is empty.');
      return;
    }
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    session.setDraft(text);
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

  Future<void> _save() async {
    final outcome = await session.save(remove: false);
    if (!mounted) {
      return;
    }
    if (outcome == ProviderCredentialOutcome.saved) {
      _input.clear();
      setState(() => _leave = true);
      adminMessage(
        context,
        'Credential saved. Refresh provider readiness to check access.',
      );
      Navigator.pop(context);
    }
  }

  Future<void> _remove() async {
    if (!session.canRemove) {
      return;
    }
    final outcome = await adminConfirmAction<ProviderCredentialOutcome>(
      context,
      'Remove saved key?',
      'This removes the saved key from ${session.profile.name}. Other credential sources may still be available. The key is not revoked at its provider.',
      action: 'Remove',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing credential',
      onConfirm: () async {
        final result = await session.save(remove: true);
        if (result == ProviderCredentialOutcome.removed ||
            result == ProviderCredentialOutcome.uncertain ||
            session.reviewRequired) {
          return AdminActionResult.completed(result);
        }
        return AdminActionResult.failed(
          session.error ?? 'Could not remove this credential.',
        );
      },
    );
    if (!mounted) {
      return;
    }
    if (outcome == ProviderCredentialOutcome.removed) {
      _input.clear();
      setState(() => _leave = true);
      adminMessage(context, 'Credential removed from this owner.');
      Navigator.pop(context);
    }
  }

  Future<void> _testKey() async {
    if (!session.canTest) {
      return;
    }
    await session.testDraft();
  }

  Future<void> _openProviderUrl() async {
    final url = widget.field.url;
    if (url == null) {
      return;
    }
    try {
      await _launchProviderBrowser(url);
    } catch (_) {
      if (mounted) {
        adminMessage(
          context,
          'Could not open the provider page.',
          isError: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      final reducedMotion = MediaQuery.disableAnimationsOf(context);
      final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
      final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
      final statusPill = AdminStatusPill(
        label: session.isSet ? 'Stored' : 'Not set',
        color: session.isSet ? tokens.success : tokens.muted,
        filled: session.isSet,
      );
      final externalLink = widget.field.url == null
          ? null
          : StudioButtonPress(
              child: IconButton(
                key: const ValueKey('credential-provider-url'),
                tooltip: 'Open provider key page',
                onPressed: session.busy ? null : _openProviderUrl,
                icon: Icon(Icons.open_in_new, size: 18, color: tokens.muted),
              ),
            );
      final testButton = StudioButtonPress(
        child: OutlinedButton(
          key: const ValueKey('credential-test-button'),
          onPressed: session.canTest ? _testKey : null,
          child: StudioActionLabel('Test key', busy: session.testing),
        ),
      );
      final formActions = StudioFormActions(
        onCancel: session.busy ? null : _close,
        onConfirm: session.canSave ? _save : null,
        confirmLabel: 'Save credential',
        busy: session.busy,
        progressLabel: 'Saving credential',
      );
      return PopScope(
        canPop: _leave || (!session.busy && !session.dirty),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            _close();
          }
        },
        child: ConnectionCustomIconScope(
          store: ConnectionCustomIconStore.shared,
          server: session.profile.server,
          child: AdminPage(
            title: widget.field.label,
            scope: session.profile.label,
            child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(WingSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: Card(
                      key: const ValueKey('credential-editor-card'),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Flexible(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(WingSpacing.md),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (session.error case final error?) ...[
                                    AdminNotice.error(error),
                                    if (session.reviewRequired)
                                      Align(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: StudioButtonPress(
                                          child: TextButton(
                                            onPressed: session.busy
                                                ? null
                                                : session.review,
                                            child: const Text(
                                              'Refresh and review',
                                            ),
                                          ),
                                        ),
                                      ),
                                    const SizedBox(height: WingSpacing.sm),
                                  ],
                                  Row(
                                    crossAxisAlignment: largeText
                                        ? CrossAxisAlignment.start
                                        : CrossAxisAlignment.center,
                                    children: [
                                      ConnectionBrandMark(
                                        id: _providerSlug.isNotEmpty
                                            ? _providerSlug
                                            : session.key,
                                        label: widget.field.displayName,
                                        kind: widget.field.isModelProvider
                                            ? AppConnectionKind.provider
                                            : null,
                                        size: 38,
                                        tapToCustomize: true,
                                      ),
                                      const SizedBox(width: WingSpacing.md),
                                      Expanded(
                                        child: Wrap(
                                          alignment:
                                              WrapAlignment.spaceBetween,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          spacing: WingSpacing.sm,
                                          runSpacing: WingSpacing.xs,
                                          children: [
                                            Text(
                                              session.key,
                                              style: tokens.typography.mono
                                                  .copyWith(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                    color: tokens.onSurface,
                                                  ),
                                            ),
                                            statusPill,
                                            if (largeText &&
                                                externalLink != null)
                                              externalLink,
                                          ],
                                        ),
                                      ),
                                      if (!largeText && externalLink != null)
                                        externalLink,
                                    ],
                                  ),
                                  if (widget.field.description.isNotEmpty) ...[
                                    const SizedBox(height: WingSpacing.sm),
                                    Text(
                                      widget.field.description,
                                      style: tokens.typography.body.copyWith(
                                        fontSize: 13,
                                        height: 1.35,
                                        color: tokens.muted,
                                      ),
                                    ),
                                  ],
                                  if (session.isSet) ...[
                                    const SizedBox(height: WingSpacing.xs),
                                    Text(
                                      'Enter a new value to replace it. Existing secrets are never loaded into this form.',
                                      style: tokens.typography.body.copyWith(
                                        fontSize: 12.5,
                                        height: 1.35,
                                        color: tokens.muted,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: WingSpacing.md),
                                  viewportSelection(
                                    TextField(
                                      controller: _input,
                                      obscureText: _obscure,
                                      enabled: !session.busy,
                                      autocorrect: false,
                                      enableSuggestions: false,
                                      textInputAction: TextInputAction.done,
                                      autofillHints: widget.field.isPassword
                                          ? const [AutofillHints.password]
                                          : null,
                                      style: !_obscure
                                          ? tokens.typography.mono.copyWith(
                                              fontSize: 14,
                                              height: 1.35,
                                              color: tokens.onSurface,
                                            )
                                          : null,
                                      decoration: InputDecoration(
                                        labelText: 'New credential',
                                        hintText: widget.field.isPassword
                                            ? 'Paste or enter key'
                                            : 'Enter value',
                                        suffixIcon: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            StudioButtonPress(
                                              child: IconButton(
                                                key: const ValueKey(
                                                  'credential-paste-button',
                                                ),
                                                tooltip: 'Paste from clipboard',
                                                onPressed: session.busy
                                                    ? null
                                                    : _pasteFromClipboard,
                                                icon: const Icon(
                                                  Icons.content_paste_rounded,
                                                  size: 19,
                                                ),
                                              ),
                                            ),
                                            if (widget.field.isPassword)
                                              StudioButtonPress(
                                                child: IconButton(
                                                  key: const ValueKey(
                                                    'credential-visibility-toggle',
                                                  ),
                                                  tooltip: _obscure
                                                      ? 'Show credential'
                                                      : 'Hide credential',
                                                  onPressed: session.busy
                                                      ? null
                                                      : () => setState(
                                                          () => _obscure =
                                                              !_obscure,
                                                        ),
                                                  icon: Icon(
                                                    _obscure
                                                        ? Icons
                                                              .visibility_outlined
                                                        : Icons
                                                              .visibility_off_outlined,
                                                    size: 20,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      onChanged: session.setDraft,
                                      selectionWidthStyle: .tight,
                                    ),
                                  ),
                                  AnimatedSize(
                                    duration: reducedMotion
                                        ? Duration.zero
                                        : WingMotion.standard,
                                    curve: WingMotion.curve,
                                    alignment: Alignment.topCenter,
                                    child: AnimatedSwitcher(
                                      duration: reducedMotion
                                          ? Duration.zero
                                          : WingMotion.standard,
                                      switchInCurve: WingMotion.curve,
                                      switchOutCurve: WingMotion.curve,
                                      child: session.verification == null
                                          ? const SizedBox.shrink(
                                              key: ValueKey('verification-none'),
                                            )
                                          : Padding(
                                              key: ValueKey((
                                                session.verification!.status,
                                                session
                                                    .verification!
                                                    .checkedAt,
                                              )),
                                              padding: const EdgeInsets.only(
                                                top: WingSpacing.sm,
                                              ),
                                              child: _VerificationStrip(
                                                result: session.verification!,
                                              ),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Divider(height: 1),
                          Padding(
                            key: const ValueKey('credential-editor-footer'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: WingSpacing.md,
                              vertical: WingSpacing.sm,
                            ),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final stacked =
                                    largeText || constraints.maxWidth < 290;
                                if (stacked) {
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Align(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: testButton,
                                      ),
                                      const SizedBox(height: WingSpacing.sm),
                                      formActions,
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    testButton,
                                    const Spacer(),
                                    formActions,
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!keyboardOpen && _supportsBackupPool) ...[
                    const SizedBox(height: WingSpacing.md),
                    AdminCredentialPoolSection(
                      key: ValueKey('provider-backup-keys-$_providerSlug'),
                      session: _ensurePoolSession(),
                      initiallyExpanded: false,
                      providerFilter: _providerSlug,
                      manualBackupsOnly: true,
                      title: 'Backup keys',
                      emptyLabel:
                          'Add extra API keys here for automatic fallback if your primary key hits rate limits.',
                      onExpand: () {
                        final pool = _ensurePoolSession();
                        if (!pool.hasObservation && !pool.loading) {
                          unawaited(pool.refresh());
                        }
                      },
                    ),
                  ],
                  if (!keyboardOpen && session.isSet) ...[
                    const SizedBox(height: WingSpacing.md),
                    AdminGroup(
                      children: [
                        AdminActionRow(
                          title: 'Remove stored credential',
                          icon: Icons.delete_outline,
                          destructive: true,
                          showChevron: false,
                          onTap: session.canRemove ? _remove : null,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        ),
      );
    },
  );
}

/// Discreet inline verification capsule anchored directly beneath the key field.
class _VerificationStrip extends StatelessWidget {
  const _VerificationStrip({required this.result});

  final ProviderCredentialVerification result;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final (
      IconData icon,
      Color iconColor,
      Color fill,
      Color border,
      Color textColor,
      String text,
      bool bold,
    ) = switch (result.status) {
      ProviderCredentialVerificationStatus.valid => (
        Icons.check_circle_outline,
        tokens.success,
        tokens.success.withValues(alpha: 0.10),
        tokens.success.withValues(alpha: 0.30),
        tokens.success,
        'Key verified',
        true,
      ),
      ProviderCredentialVerificationStatus.invalid => (
        Icons.error_outline,
        tokens.danger,
        tokens.dangerSurface,
        tokens.danger.withValues(alpha: 0.35),
        tokens.onSurface,
        result.message ??
            'That API key was rejected. Double-check it and try again.',
        false,
      ),
      ProviderCredentialVerificationStatus.unreachable => (
        Icons.cloud_off_outlined,
        tokens.warning,
        tokens.warningSurface,
        tokens.warning.withValues(alpha: 0.35),
        tokens.onSurface,
        result.message != null
            ? '${result.message} You can still save.'
            : 'Could not reach the provider to verify. You can still save.',
        false,
      ),
      ProviderCredentialVerificationStatus.unsupported => (
        Icons.info_outline,
        tokens.muted,
        tokens.surface,
        tokens.border,
        tokens.muted,
        'Live check is not available for this key. You can still save.',
        false,
      ),
      ProviderCredentialVerificationStatus.failed => (
        Icons.warning_amber_outlined,
        tokens.warning,
        tokens.warningSurface,
        tokens.warning.withValues(alpha: 0.35),
        tokens.onSurface,
        result.message != null
            ? '${result.message} You can still save.'
            : 'Could not verify this key right now. You can still save.',
        false,
      ),
    };
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final checkedTime =
        result.status == ProviderCredentialVerificationStatus.valid
        ? formatCheckedTime(context, result.checkedAt)
        : null;
    final timeWidget = checkedTime == null
        ? null
        : Text(
            checkedTime,
            style: tokens.typography.label.copyWith(
              fontSize: 11.5,
              color: tokens.muted,
              fontWeight: FontWeight.w400,
              letterSpacing: 0,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );
    return Semantics(
      key: const ValueKey('credential-verification-status'),
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: WingRadius.control,
          border: Border.all(color: border),
        ),
        child: Row(
          crossAxisAlignment: checkedTime != null && !largeText
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(
                top: checkedTime != null && !largeText ? 0 : 2,
              ),
              child: ExcludeSemantics(
                child: Icon(icon, size: 16, color: iconColor),
              ),
            ),
            const SizedBox(width: WingSpacing.sm),
            Expanded(
              child: largeText && timeWidget != null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          text,
                          style: tokens.typography.body.copyWith(
                            fontSize: 12.5,
                            height: 1.35,
                            fontWeight: bold
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: textColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        timeWidget,
                      ],
                    )
                  : Text(
                      text,
                      style: tokens.typography.body.copyWith(
                        fontSize: 12.5,
                        height: 1.35,
                        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
                        color: textColor,
                      ),
                    ),
            ),
            if (!largeText && timeWidget != null) ...[
              const SizedBox(width: WingSpacing.sm),
              timeWidget,
            ],
          ],
        ),
      ),
    );
  }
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
