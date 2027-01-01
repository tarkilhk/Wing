import 'dart:async';

import '../../widgets/studio_form_actions.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/app_connections.dart';
import '../../models/profile_connectors.dart';
import '../../services/connection_custom_icon_store.dart';
import '../../services/profile_connectors_session.dart';
import '../../services/mcp_oauth.dart';
import '../../services/mcp_setup.dart';
import '../../services/oauth_loopback.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/studio_action_label.dart';
import '../../widgets/studio_operation_banner.dart';
import '../../widgets/compact_switch.dart';
import '../../theme/wing_theme.dart';
import 'admin_mcp_tool_access_page.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';

class AdminConnectorsPage extends StatefulWidget {
  const AdminConnectorsPage({
    super.key,
    required this.createSession,
    required this.pushDetail,
    required this.pushSetup,
  });
  final ProfileConnectorsSession Function() createSession;
  final Future<void> Function(
    BuildContext,
    String,
    ConnectorDetailRoute Function(String),
  )
  pushDetail;
  final Future<(String, ProfileConnector)?> Function(
    BuildContext,
    McpSetupSession Function(String),
  )
  pushSetup;
  @override
  State<AdminConnectorsPage> createState() => _AdminConnectorsPageState();
}

class _AdminConnectorsPageState extends State<AdminConnectorsPage> {
  late final _session = widget.createSession();
  final StudioOperationController _operation = StudioOperationController();

  @override
  void initState() {
    super.initState();
    _session.refresh();
    unawaited(ConnectionCustomIconStore.shared.refresh(_session.server));
  }

  @override
  void dispose() {
    _operation.dispose();
    _session.dispose();
    super.dispose();
  }

  Future<void> _open(
    String name, {
    required String profileName,
    required bool signInOnOpen,
  }) async {
    await widget.pushDetail(
      context,
      profileName,
      (selected) => _session.detailForProfile(
        name,
        profileName: selected,
        signInOnOpen: signInOnOpen && selected == profileName,
      ),
    );
    await _session.refresh();
  }

  Future<void> _add() async {
    final created = await widget.pushSetup(context, _session.setupForProfile);
    await _session.refresh();
    if (mounted && created != null) {
      await _open(
        created.$2.name,
        profileName: created.$1,
        signInOnOpen: created.$2.canSignIn,
      );
    }
  }

  Future<void> _toggle(ProfileConnector row, bool value) async {
    if (!_session.state.canMutate) return;
    _operation.start(
      title: 'Updating ${row.name}…',
      detail: value
          ? 'Enabling connector and reconnecting MCP tools'
          : 'Disabling connector and reconnecting MCP tools',
    );
    await _session.toggle(row, value);
    if (!mounted) return;
    final state = _session.state;
    if (state.error == null && state.notice != null) {
      _operation.succeed(
        title: value ? '${row.name} enabled' : '${row.name} disabled',
        detail: state.notice!,
      );
    } else {
      _operation.clear();
    }
  }

  @override
  Widget build(BuildContext context) => ConnectionCustomIconScope(
    store: ConnectionCustomIconStore.shared,
    server: _session.server,
    child: ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        final state = _session.state;
        final tokens = WingTokens.of(context);
        final onAccent = Theme.of(context).colorScheme.onPrimary;
        return AdminPage(
          title: 'MCP connectors',
          scope: _session.scopeLabel,
          floatingActionButton: state.checked
              ? StudioButtonPress(
                  child: FloatingActionButton(
                    tooltip: 'Add connector',
                    backgroundColor: tokens.accent,
                    foregroundColor: onAccent,
                    onPressed: state.canMutate ? _add : null,
                    child: Icon(Icons.add_rounded, color: onAccent),
                  ),
                )
              : null,
          child: ReadRecovery(
            shouldRetry: () => _session.canRecoverRead,
            retry: _session.refresh,
            child: StudioPageLoading(
            active:
                state.phase == ConnectorPhase.reading ||
                state.phase == ConnectorPhase.saving ||
                state.phase == ConnectorPhase.reconnecting,
            label: switch (state.phase) {
              ConnectorPhase.saving => 'Saving connector setting',
              ConnectorPhase.reconnecting => 'Reconnecting MCP tools',
              _ => 'Loading connectors',
            },
            child: LayoutBuilder(
              builder: (context, constraints) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StudioOperationBanner.controlled(
                    controller: _operation,
                    dismissTooltip: 'Dismiss connector status',
                  ),
                  if (state.error case final error?)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            constraints.maxHeight * (state.checked ? .45 : 1),
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: AdminNotice.error(
                          error,
                          retry:
                              state.busy ||
                                  state.failureScope !=
                                      ConnectorFailureScope.read
                              ? null
                              : _session.refresh,
                        ),
                      ),
                    ),
                  if (!state.checked && state.busy)
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(WingSpacing.lg),
                        children: const [
                          ConnectionDetailSkeleton(
                            sectionRows: 3,
                            showActionFooter: false,
                          ),
                        ],
                      ),
                    ),
                  if (state.checked)
                    Expanded(
                      child: StudioRefresh(
                        available: true,
                        enabled: !state.busy,
                        label: 'Loading connectors',
                        onRefresh: _session.refresh,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(
                            WingSpacing.lg,
                            WingSpacing.lg,
                            WingSpacing.lg,
                            WingSpacing.lg + 76,
                          ),
                          children: [
                            const AdminScopeNote(
                              'Manage the external MCP tool servers available to this profile.',
                            ),
                            if (state.runtimeError case final error?) ...[
                              const SizedBox(height: WingSpacing.sm),
                              AdminNotice.error(error),
                            ],
                            const SizedBox(height: WingSpacing.md),
                            if (state.connectors.isEmpty)
                              Card(
                                margin: EdgeInsets.zero,
                                child: Padding(
                                  padding: const EdgeInsets.all(WingSpacing.lg),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        width: 36,
                                        height: 36,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: tokens.accent.withValues(
                                            alpha: 0.12,
                                          ),
                                          borderRadius: WingRadius.control,
                                        ),
                                        child: Icon(
                                          Icons.hub_outlined,
                                          size: 18,
                                          color: tokens.accent,
                                        ),
                                      ),
                                      const SizedBox(width: WingSpacing.md),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'No MCP connectors yet',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              'No MCP connectors configured for this profile.',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: tokens.muted,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            else
                              for (final row in state.connectors) ...[
                                _connectorRow(row, state),
                                const SizedBox(height: WingSpacing.sm),
                              ],
                            const SizedBox(height: WingSpacing.sm),
                            AdminStatusCard(
                              icon: Icons.hub_outlined,
                              iconColor: tokens.accent,
                              title: 'MCP runtime',
                              detail:
                                  'Apply connector changes or retry connections for this profile.',
                              actions: [
                                AdminReloadConnectorsButton(
                                  session: _session,
                                  operation: _operation,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ),
          ),
        );
      },
    ),
  );

  Color _runtimeStatusColor(WingTokens tokens, ConnectorRuntime? runtime) {
    if (runtime == null) return tokens.muted;
    if (runtime.needsAuth) return tokens.warning;
    return switch (runtime.status) {
      ConnectorRuntimeStatus.connected ||
      ConnectorRuntimeStatus.lazy => tokens.success,
      ConnectorRuntimeStatus.failed => tokens.danger,
      ConnectorRuntimeStatus.connecting => tokens.accent,
      ConnectorRuntimeStatus.disabled ||
      ConnectorRuntimeStatus.configured => tokens.muted,
    };
  }

  Widget _connectorRow(ProfileConnector row, ProfileConnectorsState state) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final runtime = state.runtime?.forConnector(row);
    final statusColor = _runtimeStatusColor(tokens, runtime);
    final highlight = runtime?.needsAttention == true;
    return Card(
      margin: EdgeInsets.zero,
      color: !highlight
          ? null
          : runtime!.status == ConnectorRuntimeStatus.failed
          ? tokens.dangerSurface
          : tokens.warningSurface,
      shape: !highlight
          ? null
          : RoundedRectangleBorder(
              borderRadius: WingRadius.card,
              side: BorderSide(color: statusColor.withValues(alpha: 0.38)),
            ),
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: WingRadius.card,
          onTap: state.canMutate
              ? () => _open(
                  row.name,
                  profileName: _session.profileName,
                  signInOnOpen: false,
                )
              : null,
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ConnectionBrandMark(
                  id: row.name,
                  label: row.name,
                  kind: AppConnectionKind.mcpServer,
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
                          Text(row.name, style: theme.textTheme.titleMedium),
                          if (runtime != null)
                            AdminStatusPill(
                              label: runtime.tools > 0 &&
                                      runtime.status ==
                                          ConnectorRuntimeStatus.connected
                                  ? '${runtime.tools} ${runtime.tools == 1 ? 'tool' : 'tools'}'
                                  : runtime.label,
                              color: statusColor,
                              filled:
                                  runtime.needsAttention ||
                                  runtime.status ==
                                      ConnectorRuntimeStatus.connected,
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          row.transport,
                          if (runtime != null) 'Cached: ${runtime.label}',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: WingSpacing.sm),
                CompactSwitch(
                  semanticLabel: 'Enable ${row.name}',
                  value: row.enabled,
                  onChanged: state.canMutate
                      ? (value) => _toggle(row, value)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AdminConnectorDetail extends StatefulWidget {
  const AdminConnectorDetail({
    super.key,
    required this.createRoute,
    this.bindLoopback = OAuthLoopback.bind,
    this.openBrowser = _launchMcpBrowser,
  });
  final ConnectorDetailRoute Function() createRoute;
  final OAuthLoopbackFactory bindLoopback;
  final Future<bool> Function(Uri) openBrowser;
  @override
  State<AdminConnectorDetail> createState() => _AdminConnectorDetailState();
}

class _AdminConnectorDetailState extends State<AdminConnectorDetail> {
  late final _session = _route.session;
  late final _route = widget.createRoute();
  final _callback = TextEditingController();
  McpOAuth? _signInFlow;
  bool _didAutoSignIn = false;
  bool _testConfirmed = false;
  bool _openingBrowser = false;
  bool _leave = false;
  bool _handlingApproval = false;
  String? _browserError;
  String? _signInNotice;
  Timer? _testConfirmTimer;
  String get _name => _route.name;
  bool get _loading => _session.state.phase == ConnectorPhase.reading;
  bool get _busy => _session.state.busy;
  bool get _testing => _session.state.phase == ConnectorPhase.testing;
  bool get _signInPending => _signInFlow?.pending == true;
  bool get _signInBusy => _signInFlow?.busy == true;
  bool get _signInStarting => _signInFlow?.starting == true;
  bool get _signInActive => _signInPending || _signInBusy || _openingBrowser;
  ProfileConnector? get _configuration => _session.connector(_route);
  ConnectorProbe? get _probe => _session.state.probe;
  String? get _error => _session.state.error;
  String? get _testFailure => _probe?.failure;
  @override
  void initState() {
    super.initState();
    // The inventory may also be observed by the list beneath this route.
    // Begin its initial refresh after child mounting has finished.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _load();
    });
  }

  void _disposeSignInFlow() {
    final flow = _signInFlow;
    _signInFlow = null;
    if (flow != null) {
      flow.removeListener(_onSignInChanged);
      flow.dispose();
    }
  }

  @override
  void dispose() {
    _testConfirmTimer?.cancel();
    _testConfirmTimer = null;
    _disposeSignInFlow();
    _callback.dispose();
    _route.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await _session.refresh();
    if (mounted &&
        !_didAutoSignIn &&
        _route.signInOnOpen &&
        _session.canSignIn(_route)) {
      _didAutoSignIn = true;
      await _signIn();
    }
  }

  Future<void> _refresh() async {
    if (_signInActive) return;
    _disposeSignInFlow();
    setState(() {
      _signInNotice = null;
      _browserError = null;
    });
    await _session.refresh();
  }

  Future<void> _signIn() async {
    if (_signInActive || !_session.canSignIn(_route)) return;
    _disposeSignInFlow();
    _callback.clear();
    _browserError = null;
    _signInNotice = null;
    _handlingApproval = false;
    final flow = _session.createSignIn(
      _route,
      bindLoopback: widget.bindLoopback,
    );
    _signInFlow = flow;
    flow.addListener(_onSignInChanged);
    setState(() {});
    await flow.start();
    if (mounted &&
        identical(_signInFlow, flow) &&
        flow.authUrl != null &&
        flow.pending) {
      await _openSignInBrowser();
    }
  }

  void _onSignInChanged() {
    if (!mounted) return;
    final flow = _signInFlow;
    if (flow == null) return;
    if (flow.callbackAccepted || !flow.pending) _callback.clear();
    if (flow.status == 'approved' && !_handlingApproval) {
      _handlingApproval = true;
      unawaited(Future.microtask(() => _finishApprovedSignIn(flow)));
    }
    setState(() {});
  }

  Future<void> _finishApprovedSignIn(McpOAuth flow) async {
    await _session.returnedFromSignIn(_route, approved: true);
    if (!mounted) return;
    if (identical(_signInFlow, flow)) {
      _disposeSignInFlow();
    }
    setState(() {
      _handlingApproval = false;
      _browserError = null;
      _signInNotice = _session.state.error == null
          ? (_session.state.notice ?? 'Signed in.')
          : null;
    });
  }

  Future<void> _openSignInBrowser() async {
    final flow = _signInFlow;
    final url = flow?.authUrl;
    if (flow == null || url == null || _openingBrowser) return;
    setState(() {
      _openingBrowser = true;
      _browserError = null;
    });
    var opened = false;
    try {
      opened = await widget.openBrowser(url);
    } catch (_) {
      // Never include the authorization URL in diagnostics.
    } finally {
      if (mounted) {
        setState(() {
          _openingBrowser = false;
          if (!opened && identical(_signInFlow, flow)) {
            _browserError = 'Could not open the sign-in page. Try again.';
          }
        });
      }
    }
  }

  Future<void> _submitSignInCallback() async {
    final flow = _signInFlow;
    if (flow == null) return;
    final callback = _callback.text;
    _callback.clear();
    FocusScope.of(context).unfocus();
    await flow.submitCallback(callback);
  }

  Future<void> _cancelSignIn({bool popAfter = false}) async {
    final flow = _signInFlow;
    if (flow == null) {
      if (popAfter && mounted) {
        setState(() => _leave = true);
        Navigator.pop(context);
      }
      return;
    }
    if (flow.busy) return;
    if (!await flow.cancel() || !mounted) return;
    _disposeSignInFlow();
    _browserError = null;
    if (popAfter) {
      setState(() => _leave = true);
      Navigator.pop(context);
      return;
    }
    await _session.returnedFromSignIn(_route, approved: false);
    if (mounted) setState(() {});
  }

  Future<void> _openToolAccess() async {
    final saved = await adminPush<bool>(
      context,
      (_) => AdminMcpToolAccessPage(
        createSession: () => _session.createToolAccess(_route),
      ),
    );
    if (!mounted || saved != true) return;
    adminMessage(
      context,
      'Tool access saved. Reconnect MCP tools to apply it to existing chats.',
    );
  }

  Future<void> _test() async {
    if (_signInActive) return;
    _testConfirmTimer?.cancel();
    _testConfirmTimer = null;
    if (_testConfirmed || _signInNotice != null) {
      setState(() {
        _testConfirmed = false;
        _signInNotice = null;
      });
    }
    await _session.test(_route);
    if (!mounted || _probe?.connected != true) return;
    setState(() => _testConfirmed = true);
    _testConfirmTimer = Timer(studioCheckConfirmationDuration, () {
      if (!mounted) return;
      setState(() => _testConfirmed = false);
    });
  }
  Future<void> _remove() async {
    if (!_session.canConfigure(_route)) return;
    final removed = await adminConfirmAction<bool>(
      context,
      'Remove $_name?',
      'Remove this connector configuration from ${_session.profileName}. Existing sessions may retain their loaded tools.',
      action: 'Remove',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing connector',
      onConfirm: () async {
        if (!_session.state.verified && !_session.state.reviewRequired) {
          await _session.refresh();
          if (!mounted) return const AdminActionResult.completed(false);
          if (_session.state.error != null) {
            return AdminActionResult.failed(_session.state.error!);
          }
          if (_session.connector(_route) == null) {
            return const AdminActionResult.completed(true);
          }
          if (!_session.canConfigure(_route)) {
            return const AdminActionResult.failed(
              'This connector cannot be removed.',
            );
          }
        }
        final ok = await _session.remove(_route, () async => true);
        if (ok) return const AdminActionResult.completed(true);
        final state = _session.state;
        // Uncertain write or post-ACK read failure requires page-level
        // refresh rather than blind retry inside the confirmation dialog.
        if (state.reviewRequired ||
            state.failureScope == ConnectorFailureScope.read) {
          return const AdminActionResult.completed(false);
        }
        return AdminActionResult.failed(
          state.error ?? 'Could not remove connector.',
        );
      },
    );
    if (mounted && removed == true) Navigator.pop(context);
  }

  String _transportLabel(String transport) => switch (transport) {
    'http' => 'Remote (HTTP)',
    'stdio' => 'Local program (stdio)',
    _ => transport,
  };

  String _authLabel(String? auth) => switch (auth) {
    'oauth' => 'OAuth browser sign-in',
    'bearer' => 'Bearer token',
    'headers' => 'Custom headers',
    'none' => 'None',
    null || '' => 'Not reported',
    _ => auth,
  };

  @override
  Widget build(BuildContext context) => ConnectionCustomIconScope(
    store: ConnectionCustomIconStore.shared,
    server: _session.server,
    child: ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
      final configuration = _configuration;
      if (configuration == null) {
        return AdminPage(
          title: _name,
          scope: _session.scopeLabel,
          child: StudioPageLoading(
            active: _loading,
            label: 'Loading connectors',
            child: _loading
                ? ListView(
                    padding: const EdgeInsets.all(WingSpacing.lg),
                    children: const [ConnectionDetailSkeleton(sectionRows: 2)],
                  )
                : ListView(
                    padding: const EdgeInsets.all(WingSpacing.lg),
                    children: [
                      if (_error case final error?)
                        AdminNotice.error(error, retry: _busy ? null : _load)
                      else ...[
                        const AdminNotice(
                          'This connector is not available in this profile.',
                        ),
                        const SizedBox(height: WingSpacing.sm),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: StudioRefreshMorphButton(
                            tooltip: 'Refresh',
                            onPressed: _busy ? null : _load,
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        );
      }

      final state = _session.state;
      final tokens = WingTokens.of(context);
      final reducedMotion = MediaQuery.disableAnimationsOf(context);
      final connected = _probe?.connected == true;
      final cachedRuntime = state.runtime?.forConnector(configuration);
      final prioritizeSignIn =
          configuration.canSignIn && cachedRuntime?.needsAuth == true;

      final (
        heroTitle,
        heroTitleColor,
        heroPillLabel,
        heroPillColor,
        heroPillFilled,
        heroHighlight,
      ) = _testing
          ? (
              configuration.name,
              null,
              null,
              tokens.accent,
              false,
              null,
            )
          : connected
          ? (
              'Connected',
              tokens.success,
              _probe!.tools.isNotEmpty
                  ? '${_probe!.tools.length} ${_probe!.tools.length == 1 ? 'tool' : 'tools'}'
                  : null,
              tokens.success,
              true,
              null,
            )
          : _testFailure != null
          ? (
              'Test failed',
              tokens.danger,
              null,
              tokens.danger,
              true,
              tokens.danger,
            )
          : cachedRuntime != null
          ? switch (cachedRuntime.status) {
              _ when cachedRuntime.needsAuth => (
                'Sign in required',
                tokens.warning,
                'Not tested',
                tokens.muted,
                false,
                tokens.warning,
              ),
              ConnectorRuntimeStatus.connected => (
                cachedRuntime.tools > 0
                    ? 'Active · ${cachedRuntime.tools} ${cachedRuntime.tools == 1 ? 'tool' : 'tools'}'
                    : 'Active',
                tokens.onSurface,
                'Not tested',
                tokens.muted,
                false,
                null,
              ),
              ConnectorRuntimeStatus.failed => (
                'Runtime error',
                tokens.danger,
                'Not tested',
                tokens.muted,
                false,
                tokens.danger,
              ),
              ConnectorRuntimeStatus.lazy => (
                'Ready on first use',
                tokens.onSurface,
                'Not tested',
                tokens.muted,
                false,
                null,
              ),
              ConnectorRuntimeStatus.disabled => (
                'Disabled',
                tokens.muted,
                'Not tested',
                tokens.muted,
                false,
                null,
              ),
              _ => (
                'Not tested',
                tokens.onSurface,
                configuration.enabled ? null : 'Disabled',
                tokens.muted,
                false,
                null,
              ),
            }
          : (
              'Not tested',
              tokens.onSurface,
              configuration.enabled ? null : 'Disabled',
              tokens.muted,
              false,
              null,
            );

      final sourceSummary = configuration.plugin != null
          ? 'Plugin · ${configuration.plugin}'
          : 'Profile config';
      final shortTransport = switch (configuration.transport) {
        'http' => 'HTTP',
        'stdio' => 'Stdio',
        _ => configuration.transport,
      };

      final flow = _signInFlow;
      final signInPending = _signInPending;
      final signInActive = _signInActive;

      return ReadRecovery(
        shouldRetry: () => !_leave && flow?.canRecoverPoll == true,
        retry: () => flow!.poll(),
        child: PopScope(
          canPop: _leave || !signInActive,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !_signInBusy) {
              unawaited(_cancelSignIn(popAfter: true));
            }
          },
          child: AdminPage(
            title: _name,
            scope: _session.scopeLabel,
            child: StudioPageLoading(
              active:
                  state.phase == ConnectorPhase.reading ||
                  state.phase == ConnectorPhase.reconnecting,
              label: switch (state.phase) {
                ConnectorPhase.reconnecting => 'Reconnecting MCP tools',
                _ => 'Loading connectors',
              },
              child: StudioRefresh(
                available: true,
                enabled: !_busy && !signInActive,
                label: 'Loading connectors',
                onRefresh: _refresh,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(WingSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (state.runtimeError case final error?) ...[
                        AdminNotice.error(error),
                        const SizedBox(height: WingSpacing.sm),
                      ],
                      if (flow?.error case final error?) ...[
                        AdminNotice.error(error),
                        const SizedBox(height: WingSpacing.sm),
                      ],
                      if (_browserError case final error?) ...[
                        AdminNotice.error(error),
                        const SizedBox(height: WingSpacing.sm),
                      ],
                      if (_signInNotice case final notice?) ...[
                        Semantics(liveRegion: true, child: AdminNotice(notice)),
                        const SizedBox(height: WingSpacing.sm),
                      ],
                      if (flow != null &&
                          (flow.status == 'error' ||
                              flow.status == 'signedOut')) ...[
                        AdminStatusCard(
                          icon: Icons.account_circle_outlined,
                          iconColor: tokens.accent,
                          title: flow.busy
                              ? 'Checking stored sign-in…'
                              : switch (flow.storedSignIn) {
                                  true => 'A sign-in is still stored',
                                  false => 'No sign-in stored',
                                  null => 'Stored sign-in unknown',
                                },
                          detail: flow.storedSignIn == true
                              ? 'Wing cannot verify the account or whether it still works. Keep it or sign out.'
                              : 'The connector configuration is unchanged.',
                          actions: [
                            if (flow.storedSignIn == true)
                              StudioButtonPress(
                                child: IconButton.outlined(
                                  tooltip: 'Sign out',
                                  icon: const Icon(Icons.logout),
                                  onPressed: () => adminConfirmAction<bool>(
                                    context,
                                    'Sign out of ${flow.name}?',
                                    'Remove the stored sign-in for ${flow.scopeLabel}. Existing connections may stay active. The connector stays configured.',
                                    action: 'Sign out',
                                    actionIcon: Icons.logout,
                                    destructive: true,
                                    progressLabel: 'Signing out',
                                    onConfirm: () async {
                                      await flow.signOut();
                                      return const AdminActionResult.completed(
                                        true,
                                      );
                                    },
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: WingSpacing.md),
                      ],
                      if (signInPending && flow != null) ...[
                        ConnectionDetailHeroCard(
                          leading: ConnectionBrandMark(
                            id: configuration.name,
                            label: configuration.name,
                            kind: AppConnectionKind.mcpServer,
                            size: 48,
                          ),
                          title: flow.callbackAccepted
                              ? 'Authorization received'
                              : 'Waiting for sign-in',
                          titleColor: tokens.accent,
                          highlightColor: tokens.accent,
                          subtitle: '$shortTransport · $sourceSummary',
                          detail: flow.callbackAccepted
                              ? 'Waiting for Hermes to finish sign-in.'
                              : 'Approve access in your browser, then return to Wing.',
                          actions: [
                            if (flow.authUrl != null && !flow.callbackAccepted)
                              StudioButtonPress(
                                child: FilledButton(
                                  onPressed: flow.busy || _openingBrowser
                                      ? null
                                      : _openSignInBrowser,
                                  child: StudioActionLabel(
                                    'Open sign-in page',
                                    busy: _openingBrowser,
                                  ),
                                ),
                              ),
                            StudioCheckAction(
                              key: const ValueKey('mcp-oauth-check-status'),
                              enabled: !flow.busy && !_openingBrowser,
                              onCheck: () async {
                                await flow.poll();
                                return flow.error == null;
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
                                        busySemanticsLabel:
                                            'Checking sign-in status',
                                        confirmedSemanticsLabel:
                                            'Sign-in status checked',
                                      ),
                                    ),
                                  ),
                            ),
                            ConnectionSignInCancelButton(
                              onPressed: flow.busy
                                  ? null
                                  : () => unawaited(_cancelSignIn()),
                              cancelling: flow.cancelling,
                            ),
                          ],
                        ),
                        if (flow.authUrl != null && !flow.callbackAccepted) ...[
                          const SizedBox(height: WingSpacing.md),
                          ConnectionSignInCallbackCard(
                            instructions: flow.manualOnly
                                ? 'This connector uses its registered callback address. After approving access, copy the full address from your browser and paste it below, even if the page does not load.'
                                : 'Return to Wing after approval. If your browser stops at a localhost page, paste its full address below.',
                            fieldLabel: 'Callback URL',
                            controller: _callback,
                            enabled: !flow.busy,
                            busy: flow.submitting,
                            onSubmit: _submitSignInCallback,
                          ),
                        ],
                      ] else
                        ConnectionDetailHeroCard(
                          leading: ConnectionBrandMark(
                            id: configuration.name,
                            label: configuration.name,
                            kind: AppConnectionKind.mcpServer,
                            size: 48,
                            tapToCustomize: true,
                          ),
                          title: heroTitle,
                          titleColor: heroTitleColor,
                          statusLabel: heroPillLabel,
                          statusColor: heroPillColor,
                          statusFilled: heroPillFilled,
                          highlightColor: heroHighlight,
                          subtitle: '$shortTransport · $sourceSummary',
                          body: _buildHeroBody(
                            context,
                            cachedRuntime: cachedRuntime,
                            probe: _probe,
                            reducedMotion: reducedMotion,
                          ),
                          actions: [
                            if (prioritizeSignIn) ...[
                              StudioButtonPress(
                                child: FilledButton(
                                  onPressed:
                                      !signInActive &&
                                          _session.canSignIn(_route)
                                      ? _signIn
                                      : null,
                                  child: StudioActionLabel(
                                    'Sign in',
                                    busy: _signInStarting,
                                  ),
                                ),
                              ),
                              StudioButtonPress(
                                child: OutlinedButton(
                                  onPressed:
                                      !signInActive && _session.state.canMutate
                                      ? _test
                                      : null,
                                  child: StudioActionLabel(
                                    'Test connection',
                                    busy: _testing,
                                    confirmed: _testConfirmed,
                                  ),
                                ),
                              ),
                            ] else ...[
                              StudioButtonPress(
                                child: FilledButton(
                                  onPressed:
                                      !signInActive && _session.state.canMutate
                                      ? _test
                                      : null,
                                  child: StudioActionLabel(
                                    'Test connection',
                                    busy: _testing,
                                    confirmed: _testConfirmed,
                                    confirmedColor: Theme.of(
                                      context,
                                    ).colorScheme.onPrimary,
                                  ),
                                ),
                              ),
                              if (configuration.canSignIn)
                                StudioButtonPress(
                                  child: OutlinedButton(
                                    onPressed:
                                        !signInActive &&
                                            _session.canSignIn(_route)
                                        ? _signIn
                                        : null,
                                    child: StudioActionLabel(
                                      'Sign in',
                                      busy: _signInStarting,
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      const AdminSectionHeader(
                        'Configuration',
                        topPadding: WingSpacing.lg,
                      ),
                      AdminGroup(
                        children: [
                          AdminRow(
                            title: 'Tool access',
                            subtitle: 'Choose which tools this profile can use',
                            icon: Icons.tune,
                            onTap:
                                !signInActive &&
                                    _session.canViewToolAccess(_route)
                                ? _openToolAccess
                                : null,
                          ),
                        ],
                      ),
                      const SizedBox(height: WingSpacing.md),
                      AdminDisclosureCard(
                        title: 'Connector details',
                        children: [
                          AdminFactRow(
                            label: 'Status',
                            value: configuration.enabled
                                ? 'Enabled'
                                : 'Disabled',
                          ),
                          AdminFactRow(
                            label: 'Transport',
                            value: _transportLabel(configuration.transport),
                          ),
                          AdminFactRow(
                            label: 'Authentication',
                            value: _authLabel(configuration.authentication),
                          ),
                          AdminFactRow(label: 'Source', value: sourceSummary),
                          if (_probe case final probe? when probe.connected)
                            AdminFactRow(
                              label: 'Discovered tools',
                              value: '${probe.tools.length}',
                              tabular: true,
                            ),
                        ],
                      ),
                      if (configuration.canSignIn && !signInPending) ...[
                        const SizedBox(height: WingSpacing.md),
                        AdminDisclosureCard(
                          key: ValueKey(flow?.terminalRequired ?? false),
                          initiallyExpanded: flow?.terminalRequired ?? false,
                          title: 'Other sign-in methods',
                          children: [
                            Text(
                              'Device-code sign-in and providers requiring a client metadata document need a terminal on your Hermes server. Run the command for this profile, then return here to test the connector.',
                              style: tokens.typography.body.copyWith(
                                fontSize: 13,
                                height: 1.35,
                                color: tokens.muted,
                              ),
                            ),
                            const SizedBox(height: WingSpacing.sm),
                            AdminCodeBlock(
                              text: _session.terminalCommand(_route),
                              copyTooltip: 'Copy command',
                            ),
                            const SizedBox(height: WingSpacing.sm),
                            Text(
                              'For device-code sign-in, add --flow device. The provider must support it.',
                              style: tokens.typography.body.copyWith(
                                fontSize: 13,
                                height: 1.35,
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: WingSpacing.sm),
                        AdminNotice.error(
                          _error!,
                          retry: _busy || signInActive ? null : _load,
                        ),
                      ],
                      const SizedBox(height: WingSpacing.md),
                      AdminGroup(
                        children: [
                          AdminActionRow(
                            title: 'Remove connector',
                            subtitle: configuration.canConfigure
                                ? null
                                : 'Managed by plugin ${configuration.plugin}',
                            icon: Icons.delete_outline,
                            destructive: true,
                            showChevron: false,
                            onTap:
                                !signInActive && _session.canConfigure(_route)
                                ? _remove
                                : null,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    ),
  );
  Widget? _buildHeroBody(
    BuildContext context, {
    required ConnectorRuntime? cachedRuntime,
    required ConnectorProbe? probe,
    required bool reducedMotion,
  }) {
    final tokens = WingTokens.of(context);
    if (cachedRuntime == null && probe == null) return null;
    final failure = probe?.failure;
    final connected = probe?.connected == true;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (cachedRuntime != null)
          ConnectionDetailInset(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Cached runtime: ${cachedRuntime.label}${cachedRuntime.tools > 0 ? ' · ${cachedRuntime.tools} tools' : ''}',
                  style: tokens.typography.body.copyWith(
                    fontSize: 12.5,
                    height: 1.35,
                    color: tokens.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'This is separate from Test connection.',
                  style: tokens.typography.body.copyWith(
                    fontSize: 12,
                    height: 1.3,
                    color: tokens.muted,
                  ),
                ),
              ],
            ),
          ),
        AnimatedSize(
          duration: reducedMotion ? Duration.zero : WingMotion.standard,
          curve: WingMotion.curve,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: reducedMotion ? Duration.zero : WingMotion.standard,
            switchInCurve: WingMotion.curve,
            switchOutCurve: WingMotion.curve,
            child: probe == null
                ? const SizedBox.shrink(key: ValueKey('connector-test-none'))
                : Padding(
                    key: ValueKey((connected, failure, probe.tools.length)),
                    padding: EdgeInsets.only(
                      top: cachedRuntime != null ? WingSpacing.sm : 0,
                    ),
                    child: StudioTestFeedback(
                      key: const ValueKey('connector-test-result'),
                      tone: failure != null
                          ? StudioTestFeedbackTone.error
                          : StudioTestFeedbackTone.success,
                      message: failure != null
                          ? 'Connection failed'
                          : probe.tools.isNotEmpty
                          ? 'Connected · ${probe.tools.length} ${probe.tools.length == 1 ? 'tool' : 'tools'} discovered.'
                          : 'Connected.',
                      detail: failure,
                      detailLabel: 'Failure details',
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class AdminReloadConnectorsButton extends StatelessWidget {
  const AdminReloadConnectorsButton({
    super.key,
    required this.session,
    this.operation,
  });
  final ProfileConnectorsSession session;
  final StudioOperationController? operation;
  Future<bool> _confirmReconnect(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => StudioDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          scrollable: true,
          title: Text(
            'Reconnect MCP tools?',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          content: const Text(
            'Reconnect tools for this profile using the latest settings and sign-ins.\n\nExisting chats may use more tokens on their next message as their history is resent.',
          ),
          actions: [
            StudioFormActions(
              onCancel: () => Navigator.pop(context, false),
              onConfirm: () => Navigator.pop(context, true),
              confirmLabel: 'Reconnect tools',
              confirmIcon: Icons.sync,
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => StudioButtonPress(
      child: IconButton.outlined(
        tooltip: 'Reconnect MCP tools',
        onPressed: session.state.busy
            ? null
            : () async {
                var started = false;
                await session.reconnect(() async {
                  final confirmed = await _confirmReconnect(context);
                  if (confirmed) {
                    started = true;
                    operation?.start(title: 'Reconnecting MCP tools…');
                  }
                  return confirmed;
                });
                if (!context.mounted) return;
                final state = session.state;
                if (state.error == null && state.notice != null) {
                  if (operation != null) {
                    operation!.succeed(title: state.notice!);
                  } else {
                    adminMessage(context, state.notice!);
                  }
                } else if (started) {
                  operation?.clear();
                }
              },
        icon: const Icon(Icons.refresh),
      ),
    ),
  );
}

Future<bool> _launchMcpBrowser(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);
