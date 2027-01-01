import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/app_connections.dart';
import '../../models/messaging_platforms.dart';
import '../../models/operator_tools.dart';
import '../../models/provider_device_sign_in.dart';
import '../../models/provider_inventory.dart';
import '../../services/app_connections_session.dart';
import '../../services/connection_custom_icon_store.dart';
import '../../services/operator_tools_session.dart';
import '../../services/provider_credential_edit_session.dart';
import '../../services/provider_device_sign_in_session.dart';
import '../../services/provider_inventory_session.dart';
import '../../services/provider_recovery.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/server_connection_label.dart';
import '../../widgets/workspace_profile_navigation.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_messaging_platform_page.dart';
import 'admin_operator_panels.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';
import 'connection_smart_add_sheet.dart';
import 'connection_suggestions.dart';
import 'provider_recovery_routes.dart';

Future<bool> _launchCliLoginBrowser(Uri url) => launchUrl(
  url,
  mode: LaunchMode.inAppBrowserView,
  browserConfiguration: const BrowserConfiguration(showTitle: true),
);

/// Unified Connections surface over AI providers (OAuth + API keys + backup
/// rotation), hosted app accounts, messaging channels + DM pairing, MCP
/// servers, and tool keys.
class AdminAppConnectionsPage extends StatefulWidget {
  const AdminAppConnectionsPage({
    super.key,
    required this.createSession,
    this.createPairingSession,
    this.createServiceKeysSession,
    this.createCredentialPoolSession,
    this.createCredentialEditor,
    this.onOpenProvider,
    this.onOpenServiceKey,
    this.onOpenServiceKeyCatalog,
    this.onOpenHostedApp,
    this.onOpenDraft,
    this.onOpenMcpServer,
    this.onOpenMessagingPlatform,
    this.onOpenAllMcp,
    this.authHealthStore,
    this.onRefreshAuth,
    this.now = DateTime.now,
    this.openBrowser = _launchCliLoginBrowser,
    this.readClipboard,
    this.customIconStore,
  });

  final AppConnectionsSession Function() createSession;
  final MessagingPairingSession Function()? createPairingSession;
  final ProviderInventorySession Function()? createServiceKeysSession;
  final CredentialPoolSession Function()? createCredentialPoolSession;
  final ProviderCredentialEditSession Function(String key, bool isSet)?
  createCredentialEditor;
  final Future<void> Function(BuildContext context, String providerId)?
  onOpenProvider;
  final Future<void> Function(BuildContext context, String keyName)?
  onOpenServiceKey;
  final Future<void> Function(BuildContext context)? onOpenServiceKeyCatalog;
  final Future<void> Function(BuildContext context, String connectorSlug)?
  onOpenHostedApp;
  final Future<void> Function(
    BuildContext context,
    String serverName,
    String? pluginName,
  )?
  onOpenMcpServer;
  final Future<void> Function(BuildContext context, String platformId)?
  onOpenMessagingPlatform;
  final Future<void> Function(BuildContext context)? onOpenAllMcp;
  final ProviderAuthHealthStore? authHealthStore;
  final ProviderAuthRefreshRpc? onRefreshAuth;
  final DateTime Function() now;
  final Future<bool> Function(Uri url) openBrowser;
  final ValueChanged<String>? onOpenDraft;
  final Future<String?> Function()? readClipboard;
  final ConnectionCustomIconStore? customIconStore;

  @override
  State<AdminAppConnectionsPage> createState() =>
      _AdminAppConnectionsPageState();
}

class _AdminAppConnectionsPageState extends State<AdminAppConnectionsPage> {
  late final AppConnectionsSession _session = widget.createSession();
  ConnectionCustomIconStore get _iconStore =>
      widget.customIconStore ?? ConnectionCustomIconStore.shared;
  MessagingPairingSession? _pairingSession;
  ProviderInventorySession? _serviceKeysSession;
  CredentialPoolSession? _poolSession;
  late final AppLifecycleListener _lifecycle;
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  final _suggestionsKey = GlobalKey();
  late final Map<AppConnectionsFilter, GlobalKey> _filterChipKeys = {
    for (final filter in AppConnectionsFilter.values) filter: GlobalKey(),
  };
  double? _overviewScrollOffset;
  bool _hideInherited = false;
  late final ValueNotifier<DateTime> _clock = ValueNotifier(widget.now());
  Timer? _countdownTimer;
  WorkspaceProfileNavigation? _profileNavigation;
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final navigation = ServerConnectionScope.scopeOf(
      context,
    )?.profileNavigation;
    final route = ModalRoute.of(context);
    if (_profileNavigation == navigation && _route == route) return;
    if (_route != null) {
      _profileNavigation?.unregisterInternalBackRoute(_route!, this);
    }
    _profileNavigation = navigation;
    _route = route;
    if (route != null) {
      navigation?.registerInternalBackRoute(route, this);
    }
  }

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSessionChanged);
    _onSessionChanged();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          unawaited(_session.load());
        }
      },
    );
    unawaited(_session.load());
    unawaited(_iconStore.refresh(_session.server));
    _loadPairingIfVisible();
    _initProviderExtras();
  }

  void _onSessionChanged() {
    _syncCountdownTimer();
    _loadCliAccountsForVisibleProviders();
  }

  void _loadCliAccountsForVisibleProviders() {
    if (!mounted) return;
    for (final item in _session.state.items) {
      if (item.kind == AppConnectionKind.provider && item.cliLoginAccounts) {
        if (!_session.cliLoginAccounts.containsKey(item.targetId) &&
            !_session.isLoadingCliAccounts(item.targetId) &&
            _session.cliAccountsError(item.targetId) == null) {
          unawaited(_session.loadCliLoginAccounts(item.targetId));
        }
      }
    }
  }

  void _onExtrasChanged() {
    if (mounted) setState(() {});
  }

  void _loadPairingIfVisible() {
    if (_session.state.filter != AppConnectionsFilter.messaging ||
        _pairingSession != null) {
      return;
    }
    _pairingSession = widget.createPairingSession?.call();
    unawaited(_pairingSession?.refresh());
  }

  void _initProviderExtras() {
    if (_serviceKeysSession == null &&
        widget.createServiceKeysSession != null) {
      final keys = widget.createServiceKeysSession!();
      keys.search(_session.state.query);
      keys.addListener(_onExtrasChanged);
      _serviceKeysSession = keys;
      unawaited(keys.refresh());
    }
    if (_poolSession == null && widget.createCredentialPoolSession != null) {
      final pool = widget.createCredentialPoolSession!();
      pool.addListener(_onExtrasChanged);
      _poolSession = pool;
      unawaited(pool.refresh());
    }
  }

  @override
  void didUpdateWidget(AdminAppConnectionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.now, widget.now)) {
      _clock.value = widget.now();
      _syncCountdownTimer();
    }
  }

  void _syncCountdownTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (!mounted) return;
    final current = widget.now();
    _clock.value = current;
    DateTime? soonest;
    for (final item in _session.state.items) {
      final reset = item.quotaWindow?.resetsAt;
      if (reset == null || !reset.isAfter(current)) continue;
      if (soonest == null || reset.isBefore(soonest)) {
        soonest = reset;
      }
    }
    if (soonest == null) return;
    final remaining = soonest.difference(current);
    final Duration delay;
    if (remaining <= const Duration(seconds: 60)) {
      delay = const Duration(seconds: 1);
    } else {
      final untilFast = remaining - const Duration(seconds: 60);
      delay = untilFast < const Duration(minutes: 1)
          ? untilFast
          : const Duration(minutes: 1);
    }
    _countdownTimer = Timer(delay, () {
      if (!mounted) return;
      _syncCountdownTimer();
    });
  }

  @override
  void dispose() {
    if (_route != null) {
      _profileNavigation?.unregisterInternalBackRoute(_route!, this);
    }
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _clock.dispose();
    _lifecycle.dispose();
    _session.removeListener(_onSessionChanged);
    _searchController.dispose();
    _scrollController.dispose();
    _pairingSession?.dispose();
    _serviceKeysSession?.removeListener(_onExtrasChanged);
    _serviceKeysSession?.dispose();
    _poolSession?.removeListener(_onExtrasChanged);
    _poolSession?.dispose();
    _session.dispose();
    super.dispose();
  }

  void _selectFilter(AppConnectionsFilter filter) {
    final previous = _session.state.filter;
    if (previous == filter) return;
    if (previous == AppConnectionsFilter.all &&
        filter != AppConnectionsFilter.all) {
      _overviewScrollOffset = _scrollController.hasClients
          ? _scrollController.offset
          : null;
    } else if (filter == AppConnectionsFilter.all) {
      _overviewScrollOffset = null;
    }
    _session.selectFilter(filter);
    _loadPairingIfVisible();
    if (_scrollController.hasClients && _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scrollController.hasClients && _scrollController.offset > 0) {
        _scrollController.jumpTo(0);
      }
      _revealFilterChipNow(filter);
    });
  }

  void _goBack() {
    final restoreOffset = _overviewScrollOffset;
    _overviewScrollOffset = null;
    if (!_session.goBack()) return;
    _loadPairingIfVisible();
    final target = restoreOffset == null || restoreOffset <= 0
        ? 0.0
        : restoreOffset;
    if (target == 0.0 &&
        _scrollController.hasClients &&
        _scrollController.offset > 0) {
      _scrollController.jumpTo(0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scrollController.hasClients) {
        final max = _scrollController.position.maxScrollExtent;
        final clamped = target.clamp(0.0, max);
        if (_scrollController.offset != clamped) {
          _scrollController.jumpTo(clamped);
        }
      }
      _revealFilterChipNow(_session.state.filter);
    });
  }

  void _revealFilterChipNow(AppConnectionsFilter filter) {
    final chipContext = _filterChipKeys[filter]?.currentContext;
    if (chipContext == null) return;
    final renderObject = chipContext.findRenderObject();
    if (renderObject == null) return;
    final scrollable = Scrollable.maybeOf(chipContext, axis: Axis.horizontal);
    if (scrollable == null) return;
    unawaited(
      scrollable.position.ensureVisible(
        renderObject,
        duration: Duration.zero,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ),
    );
  }

  Future<void> _openServiceKey(String keyName) async {
    final cb = widget.onOpenServiceKey;
    if (cb == null) return;
    await cb(context, keyName);
    if (!mounted) return;
    await Future.wait([
      ?_serviceKeysSession?.refresh(),
      ?_poolSession?.refresh(),
    ]);
  }

  Future<void> _openServiceKeyCatalog() async {
    final cb = widget.onOpenServiceKeyCatalog;
    if (cb == null) return;
    await cb(context);
    if (!mounted) return;
    await Future.wait([
      ?_serviceKeysSession?.refresh(),
      ?_poolSession?.refresh(),
    ]);
  }

  Future<void> _openMessagingPlatform(String platformId) async {
    final cb = widget.onOpenMessagingPlatform;
    if (cb != null) {
      await cb(context, platformId);
    } else {
      await adminPushFollowingProfile(
        context,
        _session.profileName,
        (_, selectedProfile) => AdminMessagingPlatformPage(
          createSession: () => _session.createMessagingEditorFor(
            selectedProfile,
          ),
          platformId: platformId,
        ),
      );
    }
    if (mounted) {
      await _session.refreshSource(AppConnectionKind.messaging);
    }
  }

  Future<void> _openItem(AppConnectionItem item) async {
    switch (item.kind) {
      case AppConnectionKind.provider:
        final cb = widget.onOpenProvider;
        if (cb == null) return;
        await cb(context, item.targetId);
      case AppConnectionKind.hostedApp:
        final cb = widget.onOpenHostedApp;
        if (cb == null) return;
        await cb(context, item.targetId);
      case AppConnectionKind.mcpServer:
        final cb = widget.onOpenMcpServer;
        if (cb == null) return;
        await cb(context, item.targetId, item.pluginName);
      case AppConnectionKind.messaging:
        await _openMessagingPlatform(item.targetId);
        return;
    }
    if (mounted) {
      await _session.refreshSource(item.kind);
    }
  }

  Future<void> _openRoute(
    AppConnectionKind kind,
    Future<void> Function(BuildContext)? callback,
  ) async {
    if (callback == null) return;
    await callback(context);
    if (mounted) {
      await _session.refreshSource(kind);
    }
  }

  Future<void> _openCliSignIn(ProviderSignInTarget target) async {
    final approved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CliProviderSignInDialog(
        createSession: () => _session.createCliSignInSession(target),
        openBrowser: widget.openBrowser,
      ),
    );
    if (!mounted) return;
    if (approved == true) {
      await _session.refreshSource(AppConnectionKind.provider);
      if (mounted && target.supportsAccounts) {
        await _session.loadCliLoginAccounts(target.id, force: true);
      }
    }
  }

  Future<void> _removeCliAccount(
    AppConnectionItem item,
    ProviderCliAccount account,
  ) async {
    final removed = await adminConfirmAction<bool>(
      context,
      'Remove ${account.displayLabel}?',
      'Remove this ${item.name} account from ${_session.profileName}? You can sign in again later.',
      action: 'Remove account',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing account',
      onConfirm: () async {
        final error = await _session.removeCliLoginAccount(
          item.targetId,
          account,
        );
        return error == null
            ? const AdminActionResult.completed(true)
            : AdminActionResult.failed(error);
      },
    );
    if (removed == true && mounted) {
      await _session.refreshSource(AppConnectionKind.provider);
    }
  }

  bool get _canShowFab =>
      widget.createCredentialEditor != null ||
      widget.onOpenServiceKey != null ||
      widget.onOpenServiceKeyCatalog != null ||
      widget.onOpenAllMcp != null;

  Future<void> _openSmartAddSheet() async {
    final fields =
        _serviceKeysSession?.observation?.keys ??
        const <ProviderEnvironmentField>[];
    final result = await showModalBottomSheet<SmartAddSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ConnectionCustomIconScope(
        store: _iconStore,
        server: _session.server,
        child: ConnectionSmartAddSheet(
          profileName: _session.profileName,
          fields: fields,
          providersFocus:
              _session.state.filter == AppConnectionsFilter.providers,
          createCredentialEditor: widget.createCredentialEditor,
          poolSession: _poolSession,
          canOpenServiceKey: widget.onOpenServiceKey != null,
          canOpenCatalog: widget.onOpenServiceKeyCatalog != null,
          canOpenMcp: widget.onOpenAllMcp != null,
          readClipboard: widget.readClipboard,
        ),
      ),
    );
    if (!mounted || result == null) return;
    switch (result) {
      case SmartAddSavedKey(:final displayName, :final asBackup):
        adminMessage(
          context,
          asBackup
              ? '$displayName backup key added.'
              : '$displayName key saved.',
        );
        await Future.wait([
          ?_serviceKeysSession?.refresh(),
          ?_poolSession?.refresh(),
        ]);
      case SmartAddOpenServiceKey(:final envKey):
        await _openServiceKey(envKey);
      case SmartAddSwitchFilter(:final filter):
        _selectFilter(filter);
      case SmartAddOpenCatalog():
        await _openServiceKeyCatalog();
      case SmartAddOpenAllMcp():
        await _openRoute(AppConnectionKind.mcpServer, widget.onOpenAllMcp);
    }
  }

  bool _canOpen(AppConnectionItem item) => switch (item.kind) {
    AppConnectionKind.provider => widget.onOpenProvider != null,
    AppConnectionKind.hostedApp => widget.onOpenHostedApp != null,
    AppConnectionKind.mcpServer => widget.onOpenMcpServer != null,
    AppConnectionKind.messaging => true,
  };

  _ConnectionCatalogView _projectCatalog(AppConnectionsState state) {
    final allEnv =
        _serviceKeysSession?.observation?.keys ??
        const <ProviderEnvironmentField>[];
    final poolEntries = _poolSession?.entries ?? const <CredentialPoolEntry>[];
    final poolByProvider = <String, List<CredentialPoolEntry>>{};
    for (final entry in poolEntries) {
      if (entry.provider.isEmpty) continue;
      (poolByProvider[entry.provider] ??= []).add(entry);
    }

    final modelFields = <ProviderEnvironmentField>[];
    final toolFields = <ProviderEnvironmentField>[];
    final seenProviderKeys = <String>{};
    for (final field in allEnv) {
      if (!field.editable || field.isMessagingOrSetting) continue;
      if (field.isModelProvider) {
        if (seenProviderKeys.add(field.key)) modelFields.add(field);
      } else if (field.isToolKey) {
        toolFields.add(field);
      }
    }

    final setToolKeys = toolFields.where((f) => f.isSet).toList();
    final unsetToolKeys = toolFields.where((f) => !f.isSet).toList();

    // Collapse alias env vars (e.g. ANTHROPIC_API_KEY / ANTHROPIC_TOKEN /
    // CLAUDE_CODE_OAUTH_TOKEN) once per canonical provider slug across
    // configured, incomplete, available, and search views while retaining
    // every alias for search matching.
    final groupedBySlug = <String, List<ProviderEnvironmentField>>{};
    final fieldsWithoutSlug = <ProviderEnvironmentField>[];
    for (final field in modelFields) {
      final slug = field.canonicalProviderSlug;
      if (slug.isEmpty) {
        fieldsWithoutSlug.add(field);
      } else {
        (groupedBySlug[slug] ??= []).add(field);
      }
    }

    ProviderEnvironmentField pickRepresentative(
      List<ProviderEnvironmentField> group,
    ) {
      final setFields = group.where((f) => f.isSet).toList();
      if (setFields.isNotEmpty) {
        return setFields.where((f) => f.providerPrimary).firstOrNull ??
            setFields.first;
      }
      return group.where((f) => f.providerPrimary).firstOrNull ?? group.first;
    }

    final canonicalModelProviders = <_CanonicalModelProvider>[];
    final setModelProviders = <ProviderEnvironmentField>[];
    final unsetModelProviders = <ProviderEnvironmentField>[];
    final incompleteApiProviders = <_IncompleteApiProvider>[];

    for (final entry in groupedBySlug.entries) {
      final slug = entry.key;
      final group = entry.value;
      final representative = pickRepresentative(group);
      canonicalModelProviders.add(
        _CanonicalModelProvider(field: representative, aliases: group),
      );
      if (representative.isSet) {
        setModelProviders.add(representative);
        continue;
      }
      final pooled = poolByProvider[slug];
      final apiKeyEntries = pooled == null
          ? const <CredentialPoolEntry>[]
          : pooled.where((e) => !e.isOAuth && !e.hasRefresh).toList();
      final isEffectivelyIncomplete =
          _poolSession?.isEffectivelyIncompleteApiKey ??
          (CredentialPoolEntry e) => e.isIncompleteApiKey;
      if (apiKeyEntries.isNotEmpty &&
          apiKeyEntries.every(isEffectivelyIncomplete)) {
        final ownership =
            _poolSession?.ownershipFor(slug, candidates: apiKeyEntries) ??
            CredentialPoolOwnership.unknown;
        final ownerProfile =
            _poolSession?.removalTargetProfileFor(
              slug,
              candidates: apiKeyEntries,
            ) ??
            _session.profileName;
        incompleteApiProviders.add(
          _IncompleteApiProvider(
            field: representative,
            providerSlug: slug,
            entries: List<CredentialPoolEntry>.unmodifiable(apiKeyEntries),
            ownership: ownership,
            ownerProfile: ownerProfile,
          ),
        );
      } else {
        unsetModelProviders.add(representative);
      }
    }

    for (final field in fieldsWithoutSlug) {
      canonicalModelProviders.add(
        _CanonicalModelProvider(field: field, aliases: [field]),
      );
      if (field.isSet) {
        setModelProviders.add(field);
      } else {
        unsetModelProviders.add(field);
      }
    }

    return _ConnectionCatalogView(
      poolByProvider: poolByProvider,
      setModelProviders: setModelProviders,
      unsetModelProviders: unsetModelProviders,
      incompleteApiProviders: incompleteApiProviders,
      setToolKeys: setToolKeys,
      unsetToolKeys: unsetToolKeys,
      canonicalModelProviders: canonicalModelProviders,
      allToolKeys: toolFields,
    );
  }

  Future<void> _removeIncompleteApiProvider(
    _IncompleteApiProvider item,
  ) async {
    final pool = _poolSession;
    if (pool == null || pool.mutating || !item.canRemove) return;
    final name = item.field.displayName;
    final target = item.ownerProfile;
    final count = item.entries.length;
    final entryPhrase = count == 1
        ? 'this incomplete $name entry'
        : '$count incomplete $name entries';
    final pronoun = count == 1 ? 'it' : 'them';
    final String title;
    final String detail;
    final String progressLabel;
    if (item.isSharedWithDefault) {
      title = 'Remove $name from default?';
      detail =
          'Removes $entryPhrase from default (shared with ${_session.profileName}). Any profiles that inherit from default will also stop showing $pronoun. You can add a key again later.';
      progressLabel = 'Removing $name from default';
    } else if (target == 'default') {
      title = 'Remove $name?';
      detail =
          'Removes $entryPhrase from default. Profiles that inherit from default will also stop showing $pronoun. You can add a key again later.';
      progressLabel = 'Removing $name';
    } else {
      title = 'Remove $name?';
      detail =
          'Removes $entryPhrase from $target. You can add a key again later.';
      progressLabel = 'Removing $name';
    }
    final outcome = await adminConfirmAction<IncompleteProviderRemovalResult>(
      context,
      title,
      detail,
      action: 'Remove from $target',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: progressLabel,
      onConfirm: () async {
        final result = await pool.removeIncompleteProvider(
          item.providerSlug,
          expectedEntries: item.entries,
          targetProfile: target,
        );
        return result.succeeded
            ? AdminActionResult.completed(result)
            : AdminActionResult.failed(
                result.message ?? 'Could not remove incomplete entry.',
              );
      },
    );
    if (outcome != null && outcome.succeeded && mounted) {
      adminMessage(
        context,
        outcome.message ?? '$name removed from $target.',
      );
    }
  }

  Widget _buildApiKeyAttentionCard(_IncompleteApiProvider item) =>
      _ApiKeyAttentionCard(
        item: item,
        profileName: _session.profileName,
        onTap: widget.onOpenServiceKey == null
            ? null
            : () => unawaited(_openServiceKey(item.field.key)),
        onRemove:
            _poolSession == null || _poolSession!.mutating || !item.canRemove
            ? null
            : () => unawaited(_removeIncompleteApiProvider(item)),
      );

  @override
  Widget build(BuildContext context) => ConnectionCustomIconScope(
    store: _iconStore,
    server: _session.server,
    child: ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
      final state = _session.state;
      final keysSession = _serviceKeysSession;
      final onProviders = state.filter == AppConnectionsFilter.providers;
      final keysLoading = keysSession?.loading ?? false;
      final catalog = _projectCatalog(state);
      final tokens = WingTokens.of(context);
      final onAccent = Theme.of(context).colorScheme.onPrimary;
      final query = state.query.trim();
      final isSearching = query.isNotEmpty;
      final isDefaultProfile = _session.profileName == 'default';
      final totalInheritedCount = isDefaultProfile
          ? 0
          : state.items.where((i) => i.inheritedFromDefault).length +
                catalog.incompleteApiProviders
                    .where((i) => i.isSharedWithDefault)
                    .length;
      final hideInherited = !isDefaultProfile && _hideInherited;
      final showInheritedToggle =
          !isDefaultProfile && (totalInheritedCount > 0 || _hideInherited);
      final visibleItems = hideInherited
          ? state.items.where((i) => !i.inheritedFromDefault).toList()
          : state.items;
      final visibleIncompleteApiProviders = hideInherited
          ? catalog.incompleteApiProviders
                .where((i) => !i.isSharedWithDefault)
                .toList()
          : catalog.incompleteApiProviders;

      final attentionItems = visibleItems
          .where((i) => i.needsAttention)
          .toList();
      final totalAttentionCount =
          attentionItems.length + visibleIncompleteApiProviders.length;
      final providersAttention =
          visibleItems.any(
            (i) => i.kind == AppConnectionKind.provider && i.needsAttention,
          ) ||
          visibleIncompleteApiProviders.isNotEmpty;

      final hiddenInCurrentView = !hideInherited
          ? 0
          : isSearching
          ? _countHiddenInheritedInSearch(state, catalog)
          : switch (state.filter) {
              AppConnectionsFilter.all => totalInheritedCount,
              AppConnectionsFilter.providers =>
                state.items
                        .where(
                          (i) =>
                              i.kind == AppConnectionKind.provider &&
                              i.inheritedFromDefault,
                        )
                        .length +
                    catalog.incompleteApiProviders
                        .where((i) => i.isSharedWithDefault)
                        .length,
              AppConnectionsFilter.needsAttention =>
                state.items
                        .where(
                          (i) => i.needsAttention && i.inheritedFromDefault,
                        )
                        .length +
                    catalog.incompleteApiProviders
                        .where((i) => i.isSharedWithDefault)
                        .length,
              AppConnectionsFilter.hostedApps ||
              AppConnectionsFilter.messaging ||
              AppConnectionsFilter.mcpServers => 0,
            };

      final placeToggleInSubheader =
          showInheritedToggle &&
          MediaQuery.textScalerOf(context).scale(16) < 24 &&
          MediaQuery.sizeOf(context).width >= 340;
      final inheritedToggleWidget = showInheritedToggle
          ? _buildHideInheritedToggle(
              context,
              hideInherited: hideInherited,
              inheritedCount: totalInheritedCount,
            )
          : null;

      final switchingProfile =
          ServerConnectionScope.scopeOf(
            context,
          )?.profileNavigation?.switching ??
          false;

      return PopScope(
        canPop: !_session.canGoBack,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || switchingProfile) return;
          if (_session.canGoBack) {
            _goBack();
          }
        },
        child: AdminPage(
          title: 'Connections',
          scope: _session.scopeLabel,
          contextActions: placeToggleInSubheader && inheritedToggleWidget != null
              ? [
                  Padding(
                    padding: const EdgeInsets.only(left: WingSpacing.sm),
                    child: inheritedToggleWidget,
                  ),
                ]
              : const [],
          floatingActionButton: _canShowFab
              ? StudioButtonPress(
                  child: FloatingActionButton(
                    key: const ValueKey('connections-fab'),
                    tooltip: onProviders ? 'Add API key' : 'Add connection',
                    backgroundColor: tokens.accent,
                    foregroundColor: onAccent,
                    onPressed: () => unawaited(_openSmartAddSheet()),
                    child: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : WingMotion.standard,
                      child: onProviders
                          ? KeyPlusIcon(
                              key: const ValueKey('fab-icon-key-plus'),
                              color: onAccent,
                            )
                          : Icon(
                              Icons.add_rounded,
                              key: const ValueKey('fab-icon-plus'),
                              color: onAccent,
                            ),
                    ),
                  ),
                )
              : null,
          child: ReadRecovery(
            shouldRetry: () =>
                _session.canRecover || (keysSession?.canRecover ?? false),
            retry: () async {
              await Future.wait([
                if (_session.canRecover) _session.refresh(),
                if (keysSession?.canRecover ?? false) keysSession!.refresh(),
              ]);
            },
            child: StudioPageLoading(
              active: _session.showProgress || (onProviders && keysLoading),
              label: 'Refreshing connections',
              child: StudioRefresh(
                available: true,
                enabled: !(state.loading || keysLoading),
                label: 'Refreshing connections',
                onRefresh: () async {
                  final futures = <Future<void>>[
                    _session.refresh(),
                    _iconStore.refresh(_session.server, force: true),
                  ];
                  if (_pairingSession case final pairing?
                      when state.filter == AppConnectionsFilter.messaging) {
                    futures.add(pairing.refresh());
                  }
                  if (keysSession != null) {
                    futures.add(keysSession.refresh());
                  }
                  if (_poolSession case final pool?) {
                    futures.add(pool.refresh());
                  }
                  for (final item in state.items) {
                    if (item.kind == AppConnectionKind.provider &&
                        item.cliLoginAccounts) {
                      futures.add(
                        _session.loadCliLoginAccounts(
                          item.targetId,
                          force: true,
                        ),
                      );
                    }
                  }
                  await Future.wait(futures);
                },
                child: ListView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  WingSpacing.lg,
                  WingSpacing.lg,
                  WingSpacing.lg,
                  WingSpacing.lg + (_canShowFab ? 76 : 0),
                ),
                children: [
                  if (!placeToggleInSubheader &&
                      inheritedToggleWidget != null) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: inheritedToggleWidget,
                    ),
                    const SizedBox(height: WingSpacing.sm),
                  ],
                  _buildSearchBar(context, state, onProviders: onProviders),
                  const SizedBox(height: WingSpacing.sm),
                  _buildFilterStrip(
                    context,
                    state,
                    totalAttentionCount: totalAttentionCount,
                    providersAttention: providersAttention,
                    catalog: catalog,
                  ),
                  if (state.sourceErrors.isNotEmpty) ...[
                    const SizedBox(height: WingSpacing.sm),
                    for (final failure in state.sourceErrors)
                      AdminNotice.error(
                        failure.message,
                        retry: state.loading ? null : _session.refresh,
                      ),
                  ],
                  if (keysSession?.error case final keyErr?
                      when onProviders ||
                          state.filter == AppConnectionsFilter.mcpServers) ...[
                    const SizedBox(height: WingSpacing.sm),
                    AdminNotice.error(
                      keyErr,
                      retry: keysSession!.loading ? null : keysSession.refresh,
                    ),
                  ],
                  if (_session.toggleError case final toggleError?) ...[
                    const SizedBox(height: WingSpacing.sm),
                    AdminNotice.error(toggleError),
                  ],
                  if (widget.authHealthStore case final authStore?
                      when state.filter == AppConnectionsFilter.all ||
                          state.filter == AppConnectionsFilter.providers ||
                          state.filter == AppConnectionsFilter.needsAttention)
                    _buildAuthHealthBanners(authStore),
                  const SizedBox(height: WingSpacing.md),
                  if (isSearching)
                    ..._buildSearchResults(
                      context,
                      state,
                      catalog: catalog,
                      keysLoading: keysLoading,
                      hideInherited: hideInherited,
                    )
                  else
                    ...switch (state.filter) {
                      AppConnectionsFilter.all => _buildAllOverview(
                        context,
                        state,
                        catalog: catalog,
                        attentionItems: attentionItems,
                        visibleItems: visibleItems,
                        visibleIncompleteApiProviders:
                            visibleIncompleteApiProviders,
                      ),
                      AppConnectionsFilter.needsAttention =>
                        _buildNeedsAttentionView(
                          context,
                          state,
                          attentionItems: attentionItems,
                          visibleIncompleteApiProviders:
                              visibleIncompleteApiProviders,
                        ),
                      AppConnectionsFilter.providers => _buildProvidersView(
                        context,
                        state,
                        catalog: catalog,
                        hideInherited: hideInherited,
                        visibleIncompleteApiProviders:
                            visibleIncompleteApiProviders,
                      ),
                      AppConnectionsFilter.hostedApps => _buildAppsView(
                        context,
                        state,
                      ),
                      AppConnectionsFilter.messaging => _buildMessagingView(
                        context,
                        state,
                      ),
                      AppConnectionsFilter.mcpServers => _buildMcpAndToolsView(
                        context,
                        state,
                        catalog: catalog,
                      ),
                    },
                  if (hiddenInCurrentView > 0) ...[
                    const SizedBox(height: WingSpacing.sm),
                    _HiddenInheritedBanner(
                      count: hiddenInCurrentView,
                      onShow: () => setState(() => _hideInherited = false),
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
    ),
  );

  Widget _buildSearchBar(
    BuildContext context,
    AppConnectionsState state, {
    required bool onProviders,
  }) => viewportSelection(
    TextField(
      controller: _searchController,
      decoration: InputDecoration(
        labelText: onProviders && widget.createServiceKeysSession != null
            ? 'Search providers and keys'
            : widget.onOpenDraft != null &&
                  (state.filter == AppConnectionsFilter.all ||
                      state.filter == AppConnectionsFilter.hostedApps)
            ? 'Search connections and ideas'
            : 'Search connections',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: state.query.isEmpty
            ? null
            : StudioButtonPress(
                child: IconButton(
                  tooltip: 'Clear search',
                  onPressed: () {
                    _searchController.clear();
                    _session.search('');
                    _serviceKeysSession?.search('');
                  },
                  icon: const Icon(Icons.close),
                ),
              ),
      ),
      onChanged: (value) {
        _session.search(value);
        _serviceKeysSession?.search(value);
      },
      selectionWidthStyle: .tight,
    ),
  );

  Widget _buildFilterStrip(
    BuildContext context,
    AppConnectionsState state, {
    required int totalAttentionCount,
    required bool providersAttention,
    required _ConnectionCatalogView catalog,
  }) {
    final tokens = WingTokens.of(context);
    final orderedFilters = <AppConnectionsFilter>[
      AppConnectionsFilter.all,
      AppConnectionsFilter.providers,
      AppConnectionsFilter.hostedApps,
      AppConnectionsFilter.messaging,
      AppConnectionsFilter.mcpServers,
      if (totalAttentionCount > 0 ||
          state.filter == AppConnectionsFilter.needsAttention)
        AppConnectionsFilter.needsAttention,
    ];

    Widget chipLabel(AppConnectionsFilter filter) {
      final hasToolKeys = catalog.allToolKeys.isNotEmpty;
      final label = switch (filter) {
        AppConnectionsFilter.mcpServers when hasToolKeys => 'MCP & Tools',
        AppConnectionsFilter.needsAttention when totalAttentionCount > 0 =>
          'Needs attention ($totalAttentionCount)',
        _ => filter.label,
      };
      final showDot =
          (filter == AppConnectionsFilter.providers && providersAttention) ||
          (filter == AppConnectionsFilter.needsAttention &&
              totalAttentionCount > 0);
      if (!showDot) return Text(label);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          const SizedBox(width: 6),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: tokens.warning,
              shape: BoxShape.circle,
            ),
          ),
        ],
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < orderedFilters.length; i++) ...[
            if (i > 0) const SizedBox(width: WingSpacing.sm),
            KeyedSubtree(
              key: _filterChipKeys[orderedFilters[i]],
              child: StudioButtonPress(
                child: ChoiceChip(
                  key: ValueKey('connections-filter-${orderedFilters[i].name}'),
                  showCheckmark: false,
                  label: chipLabel(orderedFilters[i]),
                  selected: state.filter == orderedFilters[i],
                  onSelected: (_) => _selectFilter(orderedFilters[i]),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAuthHealthBanners(ProviderAuthHealthStore authStore) =>
      ListenableBuilder(
        listenable: authStore,
        builder: (context, _) {
          final stale = authStore.staleForProfile(_session.profileName);
          if (stale.isEmpty) return const SizedBox.shrink();
          return Column(
            children: [
              for (final health in stale) ...[
                const SizedBox(height: WingSpacing.sm),
                ProviderAuthRecoveryBanner(
                  health: health,
                  onRefreshAuth:
                      (authStore.supportsRefresh ||
                          widget.onRefreshAuth != null)
                      ? () async {
                          final outcome = await refreshLiveProviderAuth(
                            providerId: health.provider,
                            profileName: _session.profileName,
                            store: authStore,
                            refreshRpc: widget.onRefreshAuth,
                          );
                          if (outcome.isHealthy && mounted) {
                            unawaited(
                              _session.refreshSource(
                                AppConnectionKind.provider,
                              ),
                            );
                          }
                          return outcome;
                        }
                      : null,
                  onSignIn: widget.onOpenProvider == null
                      ? null
                      : () async {
                          await widget.onOpenProvider!(
                            context,
                            health.provider,
                          );
                          if (mounted) {
                            await _session.refreshSource(
                              AppConnectionKind.provider,
                            );
                          }
                        },
                ),
              ],
            ],
          );
        },
      );

  Widget _buildHideInheritedToggle(
    BuildContext context, {
    required bool hideInherited,
    required int inheritedCount,
  }) {
    final tokens = WingTokens.of(context);
    final label = hideInherited
        ? '${_session.profileName} only'
        : 'Hide inherited ($inheritedCount)';
    return StudioButtonPress(
      child: FilterChip(
        key: const ValueKey('connections-hide-inherited-toggle'),
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        selected: hideInherited,
        avatar: Icon(
          Icons.filter_list_rounded,
          size: 16,
          color: hideInherited ? tokens.accent : tokens.muted,
        ),
        label: Text(label),
        onSelected: (_) => setState(() => _hideInherited = !_hideInherited),
      ),
    );
  }

  int _countHiddenInheritedInSearch(
    AppConnectionsState state,
    _ConnectionCatalogView catalog,
  ) {
    final normalized = state.query.trim().toLowerCase();
    final hiddenOAuth = state.visibleItems
        .where((i) => i.inheritedFromDefault)
        .length;
    final includeProviders =
        state.filter == AppConnectionsFilter.all ||
        state.filter == AppConnectionsFilter.providers;
    if (!includeProviders) return hiddenOAuth;
    final sharedBySlug = {
      for (final item in catalog.incompleteApiProviders)
        if (item.isSharedWithDefault) item.providerSlug: item,
    };
    final hiddenShared = catalog.canonicalModelProviders
        .where(
          (p) =>
              p.matches(normalized) &&
              sharedBySlug.containsKey(p.field.canonicalProviderSlug),
        )
        .length;
    return hiddenOAuth + hiddenShared;
  }

  List<Widget> _buildAllOverview(
    BuildContext context,
    AppConnectionsState state, {
    required _ConnectionCatalogView catalog,
    required List<AppConnectionItem> attentionItems,
    required List<AppConnectionItem> visibleItems,
    required List<_IncompleteApiProvider> visibleIncompleteApiProviders,
  }) {
    final oauthProviders = visibleItems
        .where((i) => i.kind == AppConnectionKind.provider && !i.needsAttention)
        .toList();
    final connectedOAuthProviders = oauthProviders
        .where((i) => i.connected)
        .toList();
    final availableOAuthProviders = oauthProviders
        .where((i) => !i.connected)
        .toList();

    final hostedApps = visibleItems
        .where(
          (i) => i.kind == AppConnectionKind.hostedApp && !i.needsAttention,
        )
        .toList();
    final connectedApps = hostedApps.where((i) => i.connected).toList();
    final availableApps = hostedApps.where((i) => !i.connected).toList();

    final messagingItems = visibleItems
        .where(
          (i) => i.kind == AppConnectionKind.messaging && !i.needsAttention,
        )
        .toList();
    final availableMessaging = _session.availableMessagingPlatforms;

    final mcpItems = visibleItems
        .where(
          (i) => i.kind == AppConnectionKind.mcpServer && !i.needsAttention,
        )
        .toList();

    final allLoadedEmpty =
        !state.loading &&
        state.knownSources.length == AppConnectionKind.values.length &&
        visibleItems.isEmpty &&
        availableMessaging.isEmpty &&
        catalog.setModelProviders.isEmpty &&
        visibleIncompleteApiProviders.isEmpty &&
        catalog.unsetModelProviders.isEmpty &&
        catalog.setToolKeys.isEmpty &&
        catalog.unsetToolKeys.isEmpty &&
        widget.onOpenAllMcp == null;

    final widgets = <Widget>[];

    // 1. Needs attention (actionable issues first, warm amber surface).
    if (visibleIncompleteApiProviders.isNotEmpty ||
        attentionItems.isNotEmpty) {
      widgets.add(
        _SectionHeading(
          title: 'Needs attention',
          accentColor: WingTokens.of(context).warning,
        ),
      );
      for (final incomplete in visibleIncompleteApiProviders) {
        widgets.add(_buildApiKeyAttentionCard(incomplete));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      for (final item in attentionItems) {
        widgets.add(_buildConnectionCard(item, highlightAttention: true));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      widgets.add(const SizedBox(height: WingSpacing.xs));
    }

    // 2. Illustrated Ready to try carousel (Wing's signature artwork!).
    if (widget.onOpenDraft case final draft?
        when _session.suggestions.isNotEmpty) {
      widgets.add(
        ConnectionSuggestions(
          key: _suggestionsKey,
          session: _session,
          onOpen: _openItem,
          onDraft: draft,
        ),
      );
      widgets.add(const SizedBox(height: WingSpacing.xs));
    }

    if (allLoadedEmpty) {
      widgets.add(
        const AdminNotice(
          'No connected apps, providers, MCP servers, or messaging channels found for this profile.',
        ),
      );
      return widgets;
    }

    // 3. AI providers (connected OAuth plans + set API-key providers).
    final hasConnectedProviders =
        connectedOAuthProviders.isNotEmpty ||
        catalog.setModelProviders.isNotEmpty;
    final availableProviderCount =
        availableOAuthProviders.length + catalog.unsetModelProviders.length;
    final hasProvidersSection =
        hasConnectedProviders || availableProviderCount > 0;
    if (hasProvidersSection) {
      final providerSamples = _pickSampleNames(
        [
          for (final f in catalog.unsetModelProviders)
            (id: f.canonicalProviderSlug, name: f.displayName),
          for (final p in availableOAuthProviders)
            (id: p.targetId, name: p.name),
        ],
        preferredIds: const [
          'anthropic',
          'gemini',
          'google',
          'openai',
          'openrouter',
          'deepseek',
          'groq',
          'xai',
        ],
        limit: hasConnectedProviders ? 2 : 3,
      );
      widgets.add(
        _SectionHeading(
          title: 'AI providers',
          subtitle: hasConnectedProviders && availableProviderCount > 0
              ? _formatMoreAvailable(
                  availableProviderCount,
                  samples: providerSamples,
                )
              : null,
          actionLabel: 'See all',
          actionSemanticLabel: 'See all AI providers',
          actionKey: const ValueKey('connections-section-action-providers'),
          onAction: () => _selectFilter(AppConnectionsFilter.providers),
        ),
      );
      for (final item in connectedOAuthProviders) {
        widgets.add(_buildConnectionCard(item));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      for (final field in catalog.setModelProviders) {
        widgets.add(_buildApiKeyCard(field, catalog: catalog));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      if (!hasConnectedProviders) {
        widgets.add(
          _EmptySectionCtaCard(
            key: const ValueKey('connections-empty-providers'),
            title: 'Add AI provider',
            subtitle: _formatEmptyAvailable(
              availableProviderCount,
              samples: providerSamples,
              fallback: 'Sign in or paste an API key',
            ),
            onTap: () => _selectFilter(AppConnectionsFilter.providers),
          ),
        );
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
    }

    // 4. Hosted Apps (connected apps only; single compact Add app card when empty).
    if (connectedApps.isNotEmpty || availableApps.isNotEmpty) {
      final appSamples = _pickSampleNames(
        [
          for (final app in availableApps) (id: app.targetId, name: app.name),
        ],
        preferredIds: const [
          'gmail',
          'google-calendar',
          'google_calendar',
          'googlecalendar',
          'notion',
          'github',
          'slack',
          'linear',
          'airtable',
          'asana',
        ],
        limit: 3,
      );
      widgets.add(
        _SectionHeading(
          title: 'Apps',
          subtitle: connectedApps.isNotEmpty && availableApps.isNotEmpty
              ? '${availableApps.length} more available'
              : null,
          actionLabel: 'See all',
          actionSemanticLabel: 'See all apps',
          actionKey: const ValueKey('connections-section-action-apps'),
          onAction: () => _selectFilter(AppConnectionsFilter.hostedApps),
        ),
      );
      for (final item in connectedApps) {
        widgets.add(_buildConnectionCard(item));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      if (connectedApps.isEmpty) {
        widgets.add(
          _EmptySectionCtaCard(
            key: const ValueKey('connections-empty-apps'),
            title: 'Add app',
            subtitle: _formatEmptyAvailable(
              availableApps.length,
              samples: appSamples,
              fallback: 'Connect an external app account',
            ),
            onTap: () => _selectFilter(AppConnectionsFilter.hostedApps),
          ),
        );
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
    }

    // 5. Messaging (active channels as full-width cards; single Add card when empty).
    if (messagingItems.isNotEmpty || availableMessaging.isNotEmpty) {
      final messagingSamples = _pickSampleNames(
        [
          for (final p in availableMessaging) (id: p.id, name: p.name),
        ],
        preferredIds: const [
          'telegram',
          'discord',
          'whatsapp',
          'slack',
          'signal',
          'matrix',
        ],
        limit: 3,
      );
      widgets.add(
        _SectionHeading(
          title: 'Messaging',
          subtitle: messagingItems.isNotEmpty && availableMessaging.isNotEmpty
              ? '${availableMessaging.length} more available'
              : null,
          actionLabel: 'See all',
          actionSemanticLabel: 'See all messaging',
          actionKey: const ValueKey('connections-section-action-messaging'),
          onAction: () => _selectFilter(AppConnectionsFilter.messaging),
        ),
      );
      for (final item in messagingItems) {
        widgets.add(_buildConnectionCard(item));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      if (messagingItems.isEmpty) {
        widgets.add(
          _EmptySectionCtaCard(
            key: const ValueKey('connections-empty-messaging'),
            title: 'Add messaging channel',
            subtitle: _formatEmptyAvailable(
              availableMessaging.length,
              samples: messagingSamples,
              fallback: 'Connect a chat platform',
            ),
            onTap: () => _selectFilter(AppConnectionsFilter.messaging),
          ),
        );
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
    }

    // 6. MCP & Tool keys (configured MCP servers + stored tool keys).
    final hasConnectedMcpOrTools =
        mcpItems.isNotEmpty || catalog.setToolKeys.isNotEmpty;
    final hasToolCatalog =
        catalog.setToolKeys.isNotEmpty || catalog.unsetToolKeys.isNotEmpty;
    final hasMcpSection =
        hasConnectedMcpOrTools ||
        catalog.unsetToolKeys.isNotEmpty ||
        widget.onOpenAllMcp != null;
    if (hasMcpSection) {
      final mcpAvailability = _formatMcpAvailability(
        canAddMcp: widget.onOpenAllMcp != null,
        unsetToolKeyCount: catalog.unsetToolKeys.length,
      );
      widgets.add(
        _SectionHeading(
          title: hasToolCatalog ? 'MCP & Tool keys' : 'MCP servers',
          subtitle: hasConnectedMcpOrTools ? mcpAvailability : null,
          actionLabel: 'See all',
          actionSemanticLabel: hasToolCatalog
              ? 'See all MCP and tool keys'
              : 'See all MCP servers',
          actionKey: const ValueKey('connections-section-action-mcp'),
          onAction: () => _selectFilter(AppConnectionsFilter.mcpServers),
        ),
      );
      for (final item in mcpItems) {
        widgets.add(_buildConnectionCard(item));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      for (final field in catalog.setToolKeys) {
        widgets.add(_buildToolKeyCard(field));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      if (!hasConnectedMcpOrTools) {
        final emptyTitle =
            widget.onOpenAllMcp != null && catalog.unsetToolKeys.isNotEmpty
            ? 'Add MCP or tool key'
            : widget.onOpenAllMcp != null
            ? 'Add MCP server'
            : 'Add tool key';
        widgets.add(
          _EmptySectionCtaCard(
            key: const ValueKey('connections-empty-mcp'),
            title: emptyTitle,
            subtitle:
                mcpAvailability ?? 'Add custom servers or search and tool keys',
            onTap: () => _selectFilter(AppConnectionsFilter.mcpServers),
          ),
        );
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
    }

    return widgets;
  }

  static List<String> _pickSampleNames(
    List<({String id, String name})> entries, {
    required List<String> preferredIds,
    required int limit,
  }) {
    if (entries.isEmpty || limit <= 0) return const [];
    final picked = <String>[];
    final seenNames = <String>{};
    final byId = <String, String>{};
    for (final entry in entries) {
      final key = entry.id.trim().toLowerCase();
      if (key.isNotEmpty) {
        byId.putIfAbsent(key, () => entry.name.trim());
      }
    }
    for (final id in preferredIds) {
      final name = byId[id];
      if (name != null &&
          name.isNotEmpty &&
          seenNames.add(name.toLowerCase())) {
        picked.add(name);
        if (picked.length >= limit) return picked;
      }
    }
    for (final entry in entries) {
      final name = entry.name.trim();
      if (name.isNotEmpty && seenNames.add(name.toLowerCase())) {
        picked.add(name);
        if (picked.length >= limit) return picked;
      }
    }
    return picked;
  }

  static String _formatMoreAvailable(
    int count, {
    required List<String> samples,
  }) {
    if (samples.isEmpty) return '$count more available';
    final joined = samples.join(', ');
    final suffix = count > samples.length ? '…' : '';
    return '$count more available · $joined$suffix';
  }

  static String _formatEmptyAvailable(
    int count, {
    required List<String> samples,
    required String fallback,
  }) {
    if (count <= 0) return fallback;
    if (samples.isEmpty) return '$count available';
    final joined = samples.join(', ');
    final tail = count > samples.length ? ' and more' : '';
    return '$count available · $joined$tail';
  }

  static String? _formatMcpAvailability({
    required bool canAddMcp,
    required int unsetToolKeyCount,
  }) {
    final toolText = unsetToolKeyCount > 0
        ? '$unsetToolKeyCount ${unsetToolKeyCount == 1 ? 'tool key' : 'tool keys'} available'
        : null;
    if (canAddMcp && toolText != null) {
      return 'Custom servers · $toolText';
    }
    if (canAddMcp) return 'Add custom servers';
    return toolText;
  }

  List<Widget> _buildNeedsAttentionView(
    BuildContext context,
    AppConnectionsState state, {
    required List<AppConnectionItem> attentionItems,
    required List<_IncompleteApiProvider> visibleIncompleteApiProviders,
  }) {
    if (!state.loading &&
        attentionItems.isEmpty &&
        visibleIncompleteApiProviders.isEmpty) {
      return const [AdminNotice('All configured connections look healthy.')];
    }
    return [
      for (final incomplete in visibleIncompleteApiProviders) ...[
        _buildApiKeyAttentionCard(incomplete),
        const SizedBox(height: WingSpacing.sm),
      ],
      for (final item in attentionItems) ...[
        _buildConnectionCard(item, highlightAttention: true),
        const SizedBox(height: WingSpacing.sm),
      ],
    ];
  }

  List<Widget> _buildProvidersView(
    BuildContext context,
    AppConnectionsState state, {
    required _ConnectionCatalogView catalog,
    required bool hideInherited,
    required List<_IncompleteApiProvider> visibleIncompleteApiProviders,
  }) {
    final oauthItems = hideInherited
        ? state.visibleItems.where((i) => !i.inheritedFromDefault).toList()
        : state.visibleItems;
    final widgets = <Widget>[];

    for (final incomplete in visibleIncompleteApiProviders) {
      widgets.add(_buildApiKeyAttentionCard(incomplete));
      widgets.add(const SizedBox(height: WingSpacing.sm));
    }

    for (final item in oauthItems) {
      widgets.add(
        _buildConnectionCard(item, highlightAttention: item.needsAttention),
      );
      widgets.add(const SizedBox(height: WingSpacing.sm));
    }

    for (final field in catalog.setModelProviders) {
      widgets.add(_buildApiKeyCard(field, catalog: catalog));
      widgets.add(const SizedBox(height: WingSpacing.sm));
    }

    if (catalog.unsetModelProviders.isNotEmpty) {
      widgets.add(
        const _SectionHeading(
          title: 'Add an AI provider',
          subtitle: 'Tap a provider or paste a key with the + button',
        ),
      );
      widgets.add(
        _AddProviderGrid(
          fields: catalog.unsetModelProviders,
          onTap: widget.onOpenServiceKey == null
              ? null
              : (field) => unawaited(_openServiceKey(field.key)),
        ),
      );
      widgets.add(const SizedBox(height: WingSpacing.md));
    }

    if (!state.loading &&
        !(_serviceKeysSession?.loading ?? false) &&
        oauthItems.isEmpty &&
        catalog.setModelProviders.isEmpty &&
        catalog.unsetModelProviders.isEmpty &&
        visibleIncompleteApiProviders.isEmpty) {
      widgets.add(
        const AdminNotice('No AI providers found for this profile.'),
      );
    }

    if (widget.onOpenServiceKeyCatalog != null) {
      widgets.add(const SizedBox(height: WingSpacing.sm));
      widgets.add(
        AdminGroup(
          children: [
            AdminActionRow(
              key: const ValueKey('connections-all-keys-row'),
              title: 'All service keys & variables',
              subtitle: 'Browse every supported provider and tool key',
              icon: Icons.key_outlined,
              onTap: () => unawaited(_openServiceKeyCatalog()),
            ),
          ],
        ),
      );
    }

    return widgets;
  }

  List<Widget> _buildAppsView(
    BuildContext context,
    AppConnectionsState state,
  ) {
    final apps = state.visibleItems;
    final connected = apps
        .where((i) => i.connected || i.needsAttention)
        .toList();
    final available = apps
        .where((i) => !i.connected && !i.needsAttention)
        .toList();
    final widgets = <Widget>[];

    if (widget.onOpenDraft case final draft?
        when _session.suggestions.isNotEmpty) {
      widgets.add(
        ConnectionSuggestions(
          key: _suggestionsKey,
          session: _session,
          onOpen: _openItem,
          onDraft: draft,
        ),
      );
      widgets.add(const SizedBox(height: WingSpacing.xs));
    }

    if (connected.isNotEmpty) {
      widgets.add(
        _SectionHeading(title: 'Connected apps', subtitle: _session.profileName),
      );
      for (final item in connected) {
        widgets.add(
          _buildConnectionCard(item, highlightAttention: item.needsAttention),
        );
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
    }

    if (available.isNotEmpty) {
      widgets.add(
        _SectionHeading(
          title: 'Available apps',
          subtitle: '${available.length} ready to connect',
        ),
      );
      widgets.add(
        _AvailableAppsGrid(
          apps: available,
          onTap: (item) => unawaited(_openItem(item)),
        ),
      );
    }

    if (!state.loading && connected.isEmpty && available.isEmpty) {
      widgets.add(const AdminNotice('No hosted apps found for this profile.'));
    }

    return widgets;
  }

  List<Widget> _buildMessagingView(
    BuildContext context,
    AppConnectionsState state,
  ) {
    final visible = state.visibleItems;
    return [
      for (final item in visible) ...[
        _buildConnectionCard(item, highlightAttention: item.needsAttention),
        const SizedBox(height: WingSpacing.sm),
      ],
      if (state.knownSources.contains(AppConnectionKind.messaging))
        _MessagingCatalogSection(
          query: state.query,
          hasActiveChannels: visible.isNotEmpty,
          available: _session.availableMessagingPlatforms,
          onSelectPlatform: _openMessagingPlatform,
        ),
      if (_pairingSession case final pairing?) ...[
        const SizedBox(height: WingSpacing.lg),
        const Divider(height: 1),
        const SizedBox(height: WingSpacing.md),
        AdminMessagingPairingSection(session: pairing),
      ],
    ];
  }

  List<Widget> _buildMcpAndToolsView(
    BuildContext context,
    AppConnectionsState state, {
    required _ConnectionCatalogView catalog,
  }) {
    final mcpItems = state.visibleItems;
    final widgets = <Widget>[];

    if (mcpItems.isNotEmpty) {
      widgets.add(const _SectionHeading(title: 'MCP servers'));
      for (final item in mcpItems) {
        widgets.add(
          _buildConnectionCard(item, highlightAttention: item.needsAttention),
        );
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
    }

    if (widget.onOpenAllMcp != null) {
      widgets.add(_buildMcpConnectorsRow());
      widgets.add(const SizedBox(height: WingSpacing.md));
    }

    if (catalog.setToolKeys.isNotEmpty || catalog.unsetToolKeys.isNotEmpty) {
      widgets.add(
        const _SectionHeading(
          title: 'Tool & search keys',
          subtitle: 'Web search, scraping, media and utility keys',
        ),
      );
      for (final field in catalog.setToolKeys) {
        widgets.add(_buildToolKeyCard(field));
        widgets.add(const SizedBox(height: WingSpacing.sm));
      }
      if (catalog.unsetToolKeys.isNotEmpty) {
        widgets.add(
          _UnsetToolKeysDisclosure(
            fields: catalog.unsetToolKeys,
            onTap: widget.onOpenServiceKey == null
                ? null
                : (field) => unawaited(_openServiceKey(field.key)),
          ),
        );
      }
    }

    if (!state.loading &&
        mcpItems.isEmpty &&
        catalog.setToolKeys.isEmpty &&
        catalog.unsetToolKeys.isEmpty &&
        widget.onOpenAllMcp == null) {
      widgets.add(
        const AdminNotice('No MCP servers or tool keys found for this profile.'),
      );
    }

    return widgets;
  }

  List<Widget> _buildSearchResults(
    BuildContext context,
    AppConnectionsState state, {
    required _ConnectionCatalogView catalog,
    required bool keysLoading,
    required bool hideInherited,
  }) {
    final normalized = state.query.trim().toLowerCase();
    final visible = hideInherited
        ? state.visibleItems.where((i) => !i.inheritedFromDefault).toList()
        : state.visibleItems;

    final includeProviders =
        state.filter == AppConnectionsFilter.all ||
        state.filter == AppConnectionsFilter.providers;
    final includeTools =
        state.filter == AppConnectionsFilter.all ||
        state.filter == AppConnectionsFilter.providers ||
        state.filter == AppConnectionsFilter.mcpServers;

    final incompleteBySlug = {
      for (final item in catalog.incompleteApiProviders)
        item.providerSlug: item,
    };
    final matchingModelProviders = includeProviders
        ? catalog.canonicalModelProviders.where((p) {
            if (!p.matches(normalized)) return false;
            if (!hideInherited) return true;
            final slug = p.field.canonicalProviderSlug;
            final incomplete = slug.isEmpty ? null : incompleteBySlug[slug];
            return incomplete == null || !incomplete.isSharedWithDefault;
          }).toList()
        : const <_CanonicalModelProvider>[];
    final matchingToolFields = includeTools
        ? catalog.allToolKeys
              .where((f) => f.matches(normalized, catalog: true))
              .toList()
        : const <ProviderEnvironmentField>[];
    final matchingAvailableMessaging =
        (state.filter == AppConnectionsFilter.all ||
            state.filter == AppConnectionsFilter.messaging)
        ? _session.availableMessagingPlatforms
              .where(
                (p) => '${p.name} ${p.id} ${p.description}'
                    .toLowerCase()
                    .contains(normalized),
              )
              .toList()
        : const <MessagingPlatform>[];

    final hasIdeas =
        widget.onOpenDraft != null && _session.suggestions.isNotEmpty;
    final hasAny =
        visible.isNotEmpty ||
        matchingModelProviders.isNotEmpty ||
        matchingToolFields.isNotEmpty ||
        matchingAvailableMessaging.isNotEmpty ||
        hasIdeas;

    final widgets = <Widget>[];
    if (hasIdeas) {
      widgets.add(
        ConnectionSuggestions(
          key: _suggestionsKey,
          session: _session,
          onOpen: _openItem,
          onDraft: widget.onOpenDraft!,
        ),
      );
    }
    if (!state.loading && !keysLoading && !hasAny) {
      widgets.add(
        AdminNotice(
          state.filter == AppConnectionsFilter.providers &&
                  widget.createServiceKeysSession != null
              ? 'No providers or keys match this search.'
              : 'No connections match this search.',
        ),
      );
      return widgets;
    }

    for (final item in visible) {
      widgets.add(
        _buildConnectionCard(item, highlightAttention: item.needsAttention),
      );
      widgets.add(const SizedBox(height: WingSpacing.sm));
    }
    for (final provider in matchingModelProviders) {
      final slug = provider.field.canonicalProviderSlug;
      final incomplete = slug.isEmpty ? null : incompleteBySlug[slug];
      if (incomplete != null) {
        widgets.add(_buildApiKeyAttentionCard(incomplete));
      } else {
        widgets.add(_buildApiKeyCard(provider.field, catalog: catalog));
      }
      widgets.add(const SizedBox(height: WingSpacing.sm));
    }
    for (final field in matchingToolFields) {
      widgets.add(_buildToolKeyCard(field));
      widgets.add(const SizedBox(height: WingSpacing.sm));
    }
    if (matchingAvailableMessaging.isNotEmpty) {
      widgets.add(
        _MessagingCatalogSection(
          query: state.query,
          hasActiveChannels: visible.any(
            (i) => i.kind == AppConnectionKind.messaging,
          ),
          available: matchingAvailableMessaging,
          onSelectPlatform: _openMessagingPlatform,
        ),
      );
    }
    return widgets;
  }

  Widget _buildConnectionCard(
    AppConnectionItem item, {
    bool highlightAttention = false,
  }) => _AppConnectionCard(
    item: item,
    profileName: _session.profileName,
    clock: _clock,
    highlightAttention: highlightAttention,
    toggling:
        item.kind == AppConnectionKind.hostedApp &&
        _session.isTogglingConnector(item.targetId),
    onToggleAgentAccess:
        item.kind == AppConnectionKind.hostedApp &&
            item.connected &&
            item.enabledForAgent != null
        ? (value) => unawaited(
            _session.setHostedConnectorEnabled(item.targetId, enabled: value),
          )
        : null,
    cliAccounts:
        item.kind == AppConnectionKind.provider && item.cliLoginAccounts
        ? _session.cliLoginAccounts[item.targetId]
        : null,
    cliAccountsLoading:
        item.kind == AppConnectionKind.provider &&
        _session.isLoadingCliAccounts(item.targetId),
    cliAccountsError: item.kind == AppConnectionKind.provider
        ? _session.cliAccountsError(item.targetId)
        : null,
    onRetryCliAccounts:
        item.kind == AppConnectionKind.provider && item.cliLoginAccounts
        ? () => unawaited(
            _session.loadCliLoginAccounts(item.targetId, force: true),
          )
        : null,
    onCliSignIn: item.cliLoginTarget != null
        ? (account) =>
              unawaited(_openCliSignIn(item.cliLoginTarget!.withAccount(account)))
        : null,
    onRemoveCliAccount:
        item.kind == AppConnectionKind.provider && item.cliLoginAccounts
        ? (account) => unawaited(_removeCliAccount(item, account))
        : null,
    onTap: _canOpen(item) ? () => _openItem(item) : null,
  );

  Widget _buildApiKeyCard(
    ProviderEnvironmentField field, {
    required _ConnectionCatalogView catalog,
  }) {
    final slug = field.canonicalProviderSlug;
    final pooled = slug.isEmpty
        ? const <CredentialPoolEntry>[]
        : (catalog.poolByProvider[slug] ?? const <CredentialPoolEntry>[])
              .where((e) => !e.isOAuth)
              .toList();
    final primaryPreview =
        pooled
            .where((e) => e.isEnvPrimary && e.keyPreview.isNotEmpty)
            .map((e) => e.keyPreview)
            .firstOrNull ??
        pooled
            .where((e) => e.keyPreview.isNotEmpty)
            .map((e) => e.keyPreview)
            .firstOrNull;
    final extraBackups = pooled.where((e) => e.isManualBackup).length;
    return _ApiKeyProviderCard(
      field: field,
      keyPreview: primaryPreview,
      backupCount: extraBackups,
      onTap: widget.onOpenServiceKey == null
          ? null
          : () => unawaited(_openServiceKey(field.key)),
    );
  }

  Widget _buildToolKeyCard(ProviderEnvironmentField field) => _ToolKeyCard(
    field: field,
    onTap: widget.onOpenServiceKey == null
        ? null
        : () => unawaited(_openServiceKey(field.key)),
  );

  Widget _buildMcpConnectorsRow() => AdminGroup(
    children: [
      AdminRow(
        title: 'MCP connectors',
        subtitle: 'Add servers, configure tool access, and reconnect MCP tools',
        icon: Icons.hub_outlined,
        onTap: () =>
            _openRoute(AppConnectionKind.mcpServer, widget.onOpenAllMcp),
      ),
    ],
  );
}

final class _CanonicalModelProvider {
  const _CanonicalModelProvider({required this.field, required this.aliases});

  final ProviderEnvironmentField field;
  final List<ProviderEnvironmentField> aliases;

  bool matches(String query) =>
      field.matches(query, catalog: true) ||
      aliases.any((alias) => alias.matches(query, catalog: true));
}

final class _IncompleteApiProvider {
  const _IncompleteApiProvider({
    required this.field,
    required this.providerSlug,
    required this.entries,
    required this.ownership,
    required this.ownerProfile,
  });

  final ProviderEnvironmentField field;
  final String providerSlug;
  final List<CredentialPoolEntry> entries;
  final CredentialPoolOwnership ownership;
  final String ownerProfile;

  bool get canRemove =>
      ownership == CredentialPoolOwnership.selfOwned ||
      ownership == CredentialPoolOwnership.sharedWithDefault;
  bool get isSharedWithDefault =>
      ownership == CredentialPoolOwnership.sharedWithDefault;
}

final class _ConnectionCatalogView {
  const _ConnectionCatalogView({
    required this.poolByProvider,
    required this.setModelProviders,
    required this.unsetModelProviders,
    required this.incompleteApiProviders,
    required this.setToolKeys,
    required this.unsetToolKeys,
    required this.canonicalModelProviders,
    required this.allToolKeys,
  });

  final Map<String, List<CredentialPoolEntry>> poolByProvider;
  final List<ProviderEnvironmentField> setModelProviders;
  final List<ProviderEnvironmentField> unsetModelProviders;
  final List<_IncompleteApiProvider> incompleteApiProviders;
  final List<ProviderEnvironmentField> setToolKeys;
  final List<ProviderEnvironmentField> unsetToolKeys;
  final List<_CanonicalModelProvider> canonicalModelProviders;
  final List<ProviderEnvironmentField> allToolKeys;
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.actionSemanticLabel,
    this.actionKey,
    this.onAction,
    this.accentColor,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final String? actionSemanticLabel;
  final Key? actionKey;
  final VoidCallback? onAction;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: WingSpacing.sm, bottom: WingSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (accentColor != null) ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: accentColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: WingSpacing.xs),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: tokens.typography.section.copyWith(
                      fontSize: 14.5,
                      color: accentColor ?? tokens.onSurface,
                    ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
              ],
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: WingSpacing.sm),
            Semantics(
              button: true,
              label: actionSemanticLabel ?? actionLabel,
              excludeSemantics: true,
              child: StudioButtonPress(
                child: InkWell(
                  key: actionKey,
                  borderRadius: WingRadius.control,
                  onTap: onAction,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WingSpacing.xs,
                      vertical: 4,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          actionLabel!,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: tokens.accent,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ApiKeyAttentionCard extends StatelessWidget {
  const _ApiKeyAttentionCard({
    required this.item,
    required this.profileName,
    required this.onTap,
    required this.onRemove,
  });

  final _IncompleteApiProvider item;
  final String profileName;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final field = item.field;
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final String? ownershipLabel = switch (item.ownership) {
      CredentialPoolOwnership.sharedWithDefault => 'Shared with default',
      CredentialPoolOwnership.selfOwned when profileName != 'default' =>
        'Saved in $profileName',
      CredentialPoolOwnership.unknown when profileName != 'default' =>
        'Profile ownership unavailable · pull to refresh',
      _ => null,
    };
    final isInheritedCard =
        item.isSharedWithDefault && profileName != 'default';
    final card = Card(
      key: ValueKey('attention-api-key-${field.key}'),
      margin: EdgeInsets.zero,
      color: tokens.warningSurface,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: isInheritedCard
            ? BorderSide.none
            : BorderSide(color: tokens.warning.withValues(alpha: 0.4)),
      ),
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: WingRadius.card,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              WingSpacing.md,
              WingSpacing.md,
              onRemove != null ? WingSpacing.sm : WingSpacing.md,
              WingSpacing.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ConnectionBrandMark(
                      id: field.canonicalProviderSlug.isNotEmpty
                          ? field.canonicalProviderSlug
                          : field.key,
                      label: field.displayName,
                      kind: AppConnectionKind.provider,
                      size: 38,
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
                                field.displayName,
                                style: theme.textTheme.titleMedium,
                              ),
                              AdminStatusPill(
                                label: 'Key needed',
                                color: tokens.warning,
                                filled: true,
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Paste your ${field.displayName} key to finish setup',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onRemove != null)
                      StudioButtonPress(
                        child: IconButton(
                          key: ValueKey('attention-api-key-remove-${field.key}'),
                          tooltip:
                              'Remove ${field.displayName} from ${item.ownerProfile}',
                          onPressed: onRemove,
                          icon: Icon(
                            Icons.delete_outline,
                            size: 20,
                            color: tokens.muted,
                          ),
                        ),
                      ),
                    if (onTap != null)
                      Icon(Icons.chevron_right, size: 20, color: tokens.warning),
                  ],
                ),
                if (ownershipLabel != null) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isInheritedCard) ...[
                        Icon(
                          Icons.link_rounded,
                          size: 14,
                          color: tokens.warning,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          ownershipLabel,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: item.isSharedWithDefault
                                ? tokens.warning
                                : tokens.muted,
                            fontWeight: item.isSharedWithDefault
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (!isInheritedCard) return card;
    return _DashedCardFrame(
      color: tokens.warning.withValues(
        alpha: tokens.brightness == Brightness.dark ? 0.62 : 0.55,
      ),
      child: card,
    );
  }
}

class _ApiKeyProviderCard extends StatelessWidget {
  const _ApiKeyProviderCard({
    required this.field,
    required this.keyPreview,
    required this.backupCount,
    required this.onTap,
  });

  final ProviderEnvironmentField field;
  final String? keyPreview;
  final int backupCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Card(
      key: ValueKey('service-key-${field.key}'),
      margin: EdgeInsets.zero,
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: WingRadius.card,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Row(
              children: [
                ConnectionBrandMark(
                  id: field.canonicalProviderSlug.isNotEmpty
                      ? field.canonicalProviderSlug
                      : field.key,
                  label: field.displayName,
                  kind: AppConnectionKind.provider,
                  size: 38,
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
                            field.displayName,
                            style: theme.textTheme.titleMedium,
                          ),
                          if (field.isSet)
                            AdminStatusPill(
                              label: 'Key saved',
                              color: tokens.success,
                              filled: true,
                            )
                          else
                            AdminStatusPill(
                              label: 'Not set',
                              color: tokens.muted,
                              filled: false,
                            ),
                          if (backupCount > 0)
                            AdminStatusPill(
                              label: '+$backupCount backup',
                              color: tokens.accent,
                              filled: false,
                            ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      if (keyPreview != null && keyPreview!.isNotEmpty)
                        Text(
                          'API key · $keyPreview',
                          style: tokens.typography.mono.copyWith(
                            fontSize: 12,
                            color: tokens.muted,
                          ),
                        )
                      else
                        Text(
                          field.description.isNotEmpty
                              ? field.description
                              : field.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                    ],
                  ),
                ),
                if (onTap != null)
                  Icon(Icons.chevron_right, size: 20, color: tokens.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolKeyCard extends StatelessWidget {
  const _ToolKeyCard({required this.field, required this.onTap});

  final ProviderEnvironmentField field;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Card(
      key: ValueKey('service-key-${field.key}'),
      margin: EdgeInsets.zero,
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: WingRadius.card,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: WingSpacing.md,
              vertical: WingSpacing.sm + 2,
            ),
            child: Row(
              children: [
                ConnectionBrandMark(
                  id: field.canonicalProviderSlug.isNotEmpty
                      ? field.canonicalProviderSlug
                      : field.key,
                  label: field.displayName,
                  size: 34,
                ),
                const SizedBox(width: WingSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            field.displayName,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (field.isSet)
                            AdminStatusPill(
                              label: field.isPassword ? 'Key saved' : 'Saved',
                              color: tokens.success,
                            )
                          else
                            AdminStatusPill(
                              label: 'Not set',
                              color: tokens.muted,
                              filled: false,
                            ),
                        ],
                      ),
                      Text(
                        field.description.isNotEmpty
                            ? field.description
                            : field.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onTap != null)
                  Icon(Icons.chevron_right, size: 20, color: tokens.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddProviderGrid extends StatelessWidget {
  const _AddProviderGrid({required this.fields, required this.onTap});

  final List<ProviderEnvironmentField> fields;
  final void Function(ProviderEnvironmentField field)? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = largeText || constraints.maxWidth < 340 ? 1 : 2;
        const gap = WingSpacing.sm;
        final width = (constraints.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final field in fields)
              SizedBox(
                width: width,
                child: Card(
                  key: ValueKey('service-key-${field.key}'),
                  margin: EdgeInsets.zero,
                  child: StudioButtonPress(
                    child: InkWell(
                      borderRadius: WingRadius.card,
                      onTap: onTap == null ? null : () => onTap!(field),
                      child: Padding(
                        padding: const EdgeInsets.all(WingSpacing.md),
                        child: Row(
                          children: [
                            ConnectionBrandMark(
                              id: field.canonicalProviderSlug.isNotEmpty
                                  ? field.canonicalProviderSlug
                                  : field.key,
                              label: field.displayName,
                              kind: AppConnectionKind.provider,
                              size: 34,
                            ),
                            const SizedBox(width: WingSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    field.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    'Add API key',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: tokens.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.add_rounded,
                              size: 18,
                              color: tokens.accent,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AvailableAppsGrid extends StatelessWidget {
  const _AvailableAppsGrid({required this.apps, required this.onTap});

  final List<AppConnectionItem> apps;
  final ValueChanged<AppConnectionItem> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = largeText || constraints.maxWidth < 340 ? 1 : 2;
        const gap = WingSpacing.sm;
        final width = (constraints.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final app in apps)
              SizedBox(
                width: width,
                child: Card(
                  key: ValueKey('connection-${app.id}'),
                  margin: EdgeInsets.zero,
                  child: StudioButtonPress(
                    child: InkWell(
                      borderRadius: WingRadius.card,
                      onTap: () => onTap(app),
                      child: Padding(
                        padding: const EdgeInsets.all(WingSpacing.md),
                        child: Row(
                          children: [
                            ConnectionBrandMark.fromItem(app, size: 34),
                            const SizedBox(width: WingSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    app.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    app.description ?? 'Connect account',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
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
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _UnsetToolKeysDisclosure extends StatelessWidget {
  const _UnsetToolKeysDisclosure({required this.fields, required this.onTap});

  final List<ProviderEnvironmentField> fields;
  final void Function(ProviderEnvironmentField field)? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return AdminDisclosureCard(
      title: 'Add tool key (${fields.length})',
      subtitle: 'Brave Search, Tavily, Firecrawl, Fal.ai and more',
      children: [
        for (var i = 0; i < fields.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          StudioButtonPress(
            child: ListTile(
              key: ValueKey('service-key-${fields[i].key}'),
              contentPadding: EdgeInsets.zero,
              leading: ConnectionBrandMark(
                id: fields[i].canonicalProviderSlug.isNotEmpty
                    ? fields[i].canonicalProviderSlug
                    : fields[i].key,
                label: fields[i].displayName,
                size: 32,
              ),
              title: Text(fields[i].displayName),
              subtitle: Text(
                fields[i].description.isNotEmpty
                    ? fields[i].description
                    : fields[i].key,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Icon(
                Icons.chevron_right,
                size: 20,
                color: tokens.muted,
              ),
              onTap: onTap == null ? null : () => onTap!(fields[i]),
            ),
          ),
        ],
      ],
    );
  }
}

class _EmptySectionCtaCard extends StatelessWidget {
  const _EmptySectionCtaCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Card(
      margin: EdgeInsets.zero,
      color: tokens.raised.withValues(
        alpha: tokens.brightness == Brightness.dark ? 0.55 : 0.72,
      ),
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: WingRadius.card,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tokens.accent.withValues(alpha: 0.14),
                    borderRadius: WingRadius.control,
                  ),
                  child: Icon(
                    Icons.add_rounded,
                    size: 20,
                    color: tokens.accent,
                  ),
                ),
                const SizedBox(width: WingSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: WingSpacing.xs),
                Icon(Icons.chevron_right, size: 20, color: tokens.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AppConnectionCard extends StatelessWidget {
  const _AppConnectionCard({
    required this.item,
    required this.profileName,
    required this.clock,
    required this.onTap,
    this.highlightAttention = false,
    this.toggling = false,
    this.onToggleAgentAccess,
    this.cliAccounts,
    this.cliAccountsLoading = false,
    this.cliAccountsError,
    this.onRetryCliAccounts,
    this.onCliSignIn,
    this.onRemoveCliAccount,
  });

  final AppConnectionItem item;
  final String profileName;
  final ValueListenable<DateTime> clock;
  final VoidCallback? onTap;
  final bool highlightAttention;
  final bool toggling;
  final ValueChanged<bool>? onToggleAgentAccess;
  final List<ProviderCliAccount>? cliAccounts;
  final bool cliAccountsLoading;
  final String? cliAccountsError;
  final VoidCallback? onRetryCliAccounts;
  final ValueChanged<String>? onCliSignIn;
  final ValueChanged<ProviderCliAccount>? onRemoveCliAccount;

  Color _statusColor(BuildContext context, AppConnectionStatusTone tone) {
    final tokens = WingTokens.of(context);
    return switch (tone) {
      AppConnectionStatusTone.ready => tokens.success,
      AppConnectionStatusTone.attention => tokens.warning,
      AppConnectionStatusTone.error => tokens.danger,
      AppConnectionStatusTone.muted => tokens.muted,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final statusColor = _statusColor(context, item.statusTone);
    final isInheritedCard =
        item.inheritedFromDefault && profileName != 'default';
    final surfaceColor = highlightAttention
        ? (item.statusTone == AppConnectionStatusTone.error
              ? tokens.dangerSurface
              : tokens.warningSurface)
        : isInheritedCard
        ? Color.lerp(tokens.surface, tokens.raised, 0.55)
        : null;
    final borderSide = isInheritedCard
        ? BorderSide.none
        : !highlightAttention
        ? null
        : BorderSide(color: statusColor.withValues(alpha: 0.38));

    final showCompactSwitch =
        onToggleAgentAccess != null && item.enabledForAgent != null;

    final card = Card(
      key: ValueKey('connection-${item.id}'),
      margin: EdgeInsets.zero,
      color: surfaceColor,
      shape: borderSide == null
          ? null
          : RoundedRectangleBorder(
              borderRadius: WingRadius.card,
              side: borderSide,
            ),
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: WingRadius.card,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ConnectionBrandMark.fromItem(item, size: 38),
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
                                item.name,
                                style: theme.textTheme.titleMedium,
                              ),
                              if (!item.connected ||
                                  item.needsAttention ||
                                  item.enabledForAgent == false ||
                                  item.kind == AppConnectionKind.mcpServer)
                                AdminStatusPill(
                                  label: item.statusLabel,
                                  color: statusColor,
                                  filled:
                                      item.needsAttention ||
                                      item.statusTone ==
                                          AppConnectionStatusTone.ready,
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            item.accountSummary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (showCompactSwitch) ...[
                      const SizedBox(width: WingSpacing.sm),
                      CompactSwitch(
                        key: ValueKey('hosted-toggle-${item.targetId}'),
                        semanticLabel: 'Enable ${item.name} for $profileName',
                        value: item.enabledForAgent!,
                        onChanged: toggling ? null : onToggleAgentAccess,
                      ),
                    ] else if (onTap != null)
                      Icon(Icons.chevron_right, size: 20, color: tokens.muted),
                  ],
                ),
                if (showCompactSwitch) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Text(
                    item.enabledForAgent!
                        ? 'Enabled for this agent'
                        : 'Disabled for this agent',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    'Only affects $profileName',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ] else if (item.needsAttention) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Text(
                    item.agentAccessSummary,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.muted,
                    ),
                  ),
                ],
                if (item.quotaWindow case final quota?) ...[
                  const SizedBox(height: WingSpacing.sm),
                  ValueListenableBuilder<DateTime>(
                    valueListenable: clock,
                    builder: (context, now, _) => _QuotaMeterRow(
                      key: ValueKey('connection-quota-${item.id}'),
                      quota: quota,
                      now: now,
                    ),
                  ),
                ],
                if (isInheritedCard) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.link_rounded,
                        size: 14,
                        color: highlightAttention
                            ? statusColor
                            : tokens.muted,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Inherited from default',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: highlightAttention
                                ? statusColor
                                : tokens.muted,
                            fontWeight: highlightAttention
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (item.cliMissing case final missing?) ...[
                  const SizedBox(height: WingSpacing.sm),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.terminal_outlined,
                          size: 16,
                          color: tokens.warning,
                        ),
                      ),
                      const SizedBox(width: WingSpacing.xs),
                      Expanded(
                        child: Text(
                          missing,
                          key: ValueKey('cli-missing-${item.targetId}'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (onCliSignIn != null) ...[
                  const SizedBox(height: WingSpacing.sm),
                  const Divider(height: 1),
                  const SizedBox(height: WingSpacing.xs),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.cliLoginAccounts ? 'CLI accounts' : 'CLI sign-in',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      StudioButtonPress(
                        child: IconButton.filledTonal(
                          key: ValueKey('cli-sign-in-${item.targetId}'),
                          tooltip: 'Sign in to ${item.name}',
                          onPressed: () => onCliSignIn!('primary'),
                          icon: const Icon(Icons.login_rounded, size: 18),
                        ),
                      ),
                      if (item.cliLoginAccounts) ...[
                        const SizedBox(width: WingSpacing.xs),
                        StudioButtonPress(
                          child: IconButton(
                            key: ValueKey('cli-add-account-${item.targetId}'),
                            tooltip: 'Add ${item.name} account',
                            onPressed: cliAccountsLoading
                                ? null
                                : () => onCliSignIn!('new'),
                            icon: const Icon(
                              Icons.person_add_outlined,
                              size: 18,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (cliAccountsError case final error?)
                    AdminNotice.error(
                      error,
                      retry: cliAccountsLoading ? null : onRetryCliAccounts,
                    ),
                  if (cliAccounts case final accounts?)
                    for (final account in accounts) ...[
                      const SizedBox(height: WingSpacing.xs),
                      Row(
                        key: ValueKey(
                          'cli-account-${item.targetId}-${account.id}',
                        ),
                        children: [
                          Expanded(
                            child: Wrap(
                              spacing: WingSpacing.sm,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  account.displayLabel,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                AdminStatusPill(
                                  label: account.statusLabel,
                                  color: account.state == 'active'
                                      ? tokens.success
                                      : account.state == 'signed_out'
                                      ? tokens.warning
                                      : tokens.muted,
                                  filled: true,
                                ),
                              ],
                            ),
                          ),
                          if (account.canSignIn &&
                              account.state == 'signed_out')
                            StudioButtonPress(
                              child: IconButton(
                                tooltip: 'Sign in ${account.displayLabel}',
                                onPressed: () => onCliSignIn!(account.id),
                                icon: const Icon(Icons.login_rounded, size: 18),
                              ),
                            ),
                          if (onRemoveCliAccount != null)
                            StudioButtonPress(
                              child: IconButton(
                                key: ValueKey(
                                  'cli-remove-${item.targetId}-${account.id}',
                                ),
                                tooltip: 'Remove ${account.displayLabel}',
                                onPressed: () => onRemoveCliAccount!(account),
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: tokens.danger,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (!isInheritedCard) return card;
    final dashColor = highlightAttention
        ? statusColor.withValues(
            alpha: tokens.brightness == Brightness.dark ? 0.62 : 0.55,
          )
        : tokens.muted.withValues(
            alpha: tokens.brightness == Brightness.dark ? 0.56 : 0.50,
          );
    return _DashedCardFrame(color: dashColor, child: card);
  }
}

/// Sleek inline quota progress bar + tabular summary label for subscription
/// OAuth providers.
class _QuotaMeterRow extends StatelessWidget {
  const _QuotaMeterRow({super.key, required this.quota, required this.now});

  final AppConnectionQuotaWindow quota;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final active = quota.isActiveAt(now);
    final hot =
        !quota.isUnavailable &&
        active &&
        (quota.isExhausted || quota.isAheadOfPaceAt(now));
    final barColor = quota.isUnavailable
        ? tokens.muted
        : quota.isExhausted
        ? tokens.danger
        : hot
        ? tokens.warning
        : tokens.accent;
    final fraction = quota.isUnavailable || quota.usedPercent == null
        ? null
        : (quota.usedPercent! / 100.0).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fraction != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 5,
              backgroundColor: tokens.border.withValues(alpha: 0.6),
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 5),
        ],
        Text(
          quota.summaryLabel(now),
          style: theme.textTheme.labelSmall?.copyWith(
            color: hot ? barColor : tokens.muted,
            fontWeight: hot ? FontWeight.w600 : FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _CliProviderSignInDialog extends StatefulWidget {
  const _CliProviderSignInDialog({
    required this.createSession,
    required this.openBrowser,
  });

  final ProviderDeviceSignInSession Function() createSession;
  final Future<bool> Function(Uri url) openBrowser;

  @override
  State<_CliProviderSignInDialog> createState() =>
      _CliProviderSignInDialogState();
}

class _CliProviderSignInDialogState extends State<_CliProviderSignInDialog> {
  late final ProviderDeviceSignInSession _session = widget.createSession();
  final _code = TextEditingController();
  bool _openingBrowser = false;
  Uri? _openedUrl;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onChanged);
    unawaited(_session.start());
  }

  void _onChanged() {
    if (!mounted) return;
    final url = _session.openUrl;
    if (_session.pending && url != null && url != _openedUrl) {
      _openedUrl = url;
      unawaited(_openBrowser(url));
    }
    if (_session.status == ProviderDeviceStatus.approved) {
      Navigator.pop(context, true);
    }
  }

  @override
  void dispose() {
    _session.removeListener(_onChanged);
    _code.dispose();
    _session.dispose();
    super.dispose();
  }

  Future<void> _openBrowser(Uri url) async {
    if (_openingBrowser) return;
    setState(() => _openingBrowser = true);
    try {
      if (!await widget.openBrowser(url)) {
        _session.browserUnavailable();
      }
    } catch (_) {
      _session.browserUnavailable();
    } finally {
      if (mounted) setState(() => _openingBrowser = false);
    }
  }

  Future<void> _submitCode() async {
    final text = _code.text;
    FocusScope.of(context).unfocus();
    final accepted = await _session.submitCallback(text);
    if (mounted && accepted) {
      _code.clear();
    }
  }

  Future<void> _cancel() async {
    if (await _session.cancel() && mounted) {
      Navigator.pop(context, false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      final openUrl = _session.openUrl;
      final isNew = _session.account == 'new';
      final title = isNew
          ? 'Add ${_session.target.name} account'
          : 'Sign in to ${_session.target.name}';
      return PopScope(
        canPop: !_session.pending && !_session.busy,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) unawaited(_cancel());
        },
        child: StudioDialog(
          scrollable: true,
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_session.starting)
                const Text('Starting provider CLI sign-in…')
              else if (_session.pending)
                Text(
                  openUrl != null
                      ? 'Finish sign-in in your browser. If the CLI prompts for a code, paste it below.'
                      : 'Waiting for sign-in link from the provider CLI…',
                ),
              if (_session.cliMessage case final message?) ...[
                const SizedBox(height: WingSpacing.sm),
                Text(
                  message,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: tokens.muted),
                ),
              ],
              if (_session.error case final error?) ...[
                const SizedBox(height: WingSpacing.sm),
                StudioError(error),
              ],
              if (_session.pending && openUrl != null) ...[
                const SizedBox(height: WingSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Sign-in page',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                    StudioButtonPress(
                      child: IconButton.filledTonal(
                        tooltip: 'Open sign-in page',
                        onPressed: _openingBrowser
                            ? null
                            : () => unawaited(_openBrowser(openUrl)),
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      ),
                    ),
                  ],
                ),
              ],
              if (_session.pending) ...[
                const SizedBox(height: WingSpacing.sm),
                viewportSelection(
                  TextField(
                    controller: _code,
                    enabled: _session.canSubmit,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Sign-in code (if requested)',
                    ),
                    onSubmitted: (_) => unawaited(_submitCode()),
                    selectionWidthStyle: .tight,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            StudioFormActions(
              onCancel: _session.cancelling
                  ? null
                  : () => unawaited(_cancel()),
              onConfirm: _session.pending && _session.canSubmit
                  ? () => unawaited(_submitCode())
                  : _session.canStart
                  ? () => unawaited(_session.start())
                  : null,
              confirmLabel: _session.pending ? 'Submit code' : 'Retry sign-in',
              confirmIcon: _session.pending
                  ? Icons.check_rounded
                  : Icons.refresh,
              busy:
                  _session.starting ||
                  _session.submitting ||
                  _session.cancelling,
              progressLabel: _session.cancelling
                  ? 'Cancelling sign-in'
                  : _session.submitting
                  ? 'Submitting code'
                  : 'Starting sign-in',
            ),
          ],
        ),
      );
    },
  );
}

class _MessagingCatalogSection extends StatelessWidget {
  const _MessagingCatalogSection({
    required this.query,
    required this.hasActiveChannels,
    required this.available,
    required this.onSelectPlatform,
  });

  final String query;
  final bool hasActiveChannels;
  final List<MessagingPlatform> available;
  final Future<void> Function(String platformId) onSelectPlatform;

  @override
  Widget build(BuildContext context) {
    final trimmed = query.trim().toLowerCase();
    final filtered = trimmed.isEmpty
        ? available
        : available
              .where(
                (p) => '${p.name} ${p.id} ${p.description}'
                    .toLowerCase()
                    .contains(trimmed),
              )
              .toList();
    if (!hasActiveChannels && filtered.isEmpty) {
      return const AdminNotice(
        'No messaging platforms reported for this profile.',
      );
    }
    if (filtered.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        key: const ValueKey('messaging-available-platforms'),
        initiallyExpanded: !hasActiveChannels || trimmed.isNotEmpty,
        title: Text('Add messaging channel (${filtered.length})'),
        subtitle: Text(
          'Telegram, Discord, WhatsApp, Slack, Signal, Matrix and more',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        children: [
          for (var i = 0; i < filtered.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            StudioButtonPress(
              child: ListTile(
                key: ValueKey('messaging-available-${filtered[i].id}'),
                leading: ConnectionBrandMark(
                  id: filtered[i].id,
                  label: filtered[i].name,
                  kind: AppConnectionKind.messaging,
                  size: 32,
                ),
                title: Text(filtered[i].name),
                subtitle: filtered[i].description.isEmpty
                    ? null
                    : Text(
                        filtered[i].description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () => unawaited(onSelectPlatform(filtered[i].id)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Paints a crisp 7/9 rounded-rect dashed outline around an inherited card,
/// fitting an integer number of dash cycles to the perimeter so corners and
/// the seam join cleanly.
class _DashedCardFrame extends StatelessWidget {
  const _DashedCardFrame({
    required this.color,
    required this.child,
  });

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: const ValueKey('inherited-dashed-frame'),
    foregroundPainter: _DashedRRectPainter(
      color: color,
      borderRadius: WingRadius.card,
    ),
    child: child,
  );
}

class _DashedRRectPainter extends CustomPainter {
  const _DashedRRectPainter({
    required this.color,
    required this.borderRadius,
  });

  static const double _strokeWidth = 1.5;
  static const double _dashLength = 7.0;
  static const double _gapLength = 9.0;

  final Color color;
  final BorderRadius borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _strokeWidth / 2;
    final width = size.width - _strokeWidth;
    final height = size.height - _strokeWidth;
    if (width <= 0 || height <= 0) return;
    final rrect = borderRadius.toRRect(
      Rect.fromLTWH(inset, inset, width, height),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..strokeCap = StrokeCap.round;

    const targetPeriod = _dashLength + _gapLength;
    for (final metric in path.computeMetrics()) {
      final total = metric.length;
      if (total <= 0) continue;
      final cycles = (total / targetPeriod).round().clamp(4, 10000);
      final period = total / cycles;
      final dash = period * (_dashLength / targetPeriod);
      var distance = 0.0;
      while (distance < total) {
        final end = (distance + dash).clamp(0.0, total);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += period;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRectPainter oldDelegate) =>
      color != oldDelegate.color || borderRadius != oldDelegate.borderRadius;
}

class _HiddenInheritedBanner extends StatelessWidget {
  const _HiddenInheritedBanner({
    required this.count,
    required this.onShow,
  });

  final int count;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return _DashedCardFrame(
      color: tokens.border,
      child: Card(
        key: const ValueKey('connections-hidden-inherited-banner'),
        margin: EdgeInsets.zero,
        color: Color.lerp(tokens.surface, tokens.raised, 0.55),
        shape: const RoundedRectangleBorder(
          borderRadius: WingRadius.card,
          side: BorderSide.none,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WingSpacing.md,
            vertical: WingSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$count inherited ${count == 1 ? 'connection' : 'connections'} hidden',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
              ),
              StudioButtonPress(
                child: TextButton(
                  key: const ValueKey('connections-show-inherited-button'),
                  onPressed: onShow,
                  child: const Text('Show'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
