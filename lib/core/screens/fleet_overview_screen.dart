import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/connection.dart';
import '../models/fleet_machine.dart';
import '../models/host_resources.dart';
import '../services/administration_repository.dart';
import '../services/connection_access.dart';
import '../services/fleet_session.dart';
import '../services/host_resources_session.dart';
import '../services/operator_tools_session.dart';
import '../services/server_connection_status.dart';
import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import '../widgets/adaptive_inspector_pane.dart';
import '../widgets/connection_icon_picker.dart';
import '../widgets/gateway_restart_status_panel.dart';
import '../widgets/selection_viewport.dart';
import '../widgets/studio_error.dart';
import '../widgets/studio_form_actions.dart';
import '../widgets/studio_loading.dart';
import '../widgets/wing_app_bar.dart';

/// Width threshold (dp) for switching between compact phone list and wide
/// Samsung DeX / tablet two-pane cockpit layout.
const double fleetTwoPaneBreakpoint = 840;

/// Left master pane width (dp) in two-pane mode.
const double fleetMasterPaneWidth = 340;

/// Full standalone route hosting [FleetOverviewView] inside a Studio [Scaffold]
/// with [WingAppBar] and an icon-only Add instance floating action button.
class FleetOverviewScreen extends StatelessWidget {
  const FleetOverviewScreen({
    super.key,
    required this.connections,
    this.session,
    this.title = 'Fleet',
    this.twoPane,
    this.autoRefreshOnOpen = true,
    this.drawer,
    this.accessFor,
    this.createOperatorTools,
    this.hostResourcesFor,
    this.wingVersionLoader,
    this.onOpenWorkspace,
    this.onOpenHealth,
    this.onEditConnection,
    this.onRemoveConnection,
    this.onAddConnection,
    this.onRestoreConfig,
    this.onPickIcon,
    this.leadingBuilder,
  });

  final List<SavedConnection> connections;
  final FleetSession? session;
  final String title;
  final bool? twoPane;
  final bool autoRefreshOnOpen;
  final Widget? drawer;
  final ConnectionAccess Function(SavedConnection)? accessFor;
  final HealthOperatorToolsSession Function(SavedConnection)?
  createOperatorTools;
  final HostResourcesSession? Function(SavedConnection)? hostResourcesFor;
  final Future<String?> Function()? wingVersionLoader;
  final ValueChanged<SavedConnection>? onOpenWorkspace;
  final ValueChanged<SavedConnection>? onOpenHealth;
  final ValueChanged<SavedConnection>? onEditConnection;
  final ValueChanged<SavedConnection>? onRemoveConnection;
  final VoidCallback? onAddConnection;
  final VoidCallback? onRestoreConfig;
  final ValueChanged<SavedConnection>? onPickIcon;
  final Widget Function(SavedConnection)? leadingBuilder;

  @override
  Widget build(BuildContext context) {
    final desktopShell = WingWindowLayout.of(context).isTwoPane;
    return Scaffold(
      drawer: desktopShell ? null : drawer,
      appBar: WingAppBar(
        context: context,
        automaticallyImplyLeading: !desktopShell,
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      ),
      body: FleetOverviewView(
        connections: connections,
        session: session,
        twoPane: twoPane,
        autoRefreshOnOpen: autoRefreshOnOpen,
        accessFor: accessFor,
        createOperatorTools: createOperatorTools,
        hostResourcesFor: hostResourcesFor,
        wingVersionLoader: wingVersionLoader,
        onOpenWorkspace: onOpenWorkspace,
        onOpenHealth: onOpenHealth,
        onEditConnection: onEditConnection,
        onRemoveConnection: onRemoveConnection,
        onAddConnection: onAddConnection,
        onRestoreConfig: onRestoreConfig,
        onPickIcon: onPickIcon,
        leadingBuilder: leadingBuilder,
      ),
      floatingActionButton: connections.isNotEmpty && onAddConnection != null
          ? StudioButtonPress(
              child: FloatingActionButton(
                tooltip: 'Add instance',
                onPressed: onAddConnection,
                child: const Icon(Icons.add),
              ),
            )
          : null,
    );
  }
}

/// Embeddable multi-machine Fleet cockpit view.
///
/// Designed for both compact phones (single-column cards that open a machine's
/// workspace on tap) and wide Samsung DeX / tablet displays (`>= 840dp` or
/// [twoPane] override: 340dp master machine list on the left paired with
/// [FleetMachineInspector] on the right).
class FleetOverviewView extends StatefulWidget {
  const FleetOverviewView({
    super.key,
    required this.connections,
    this.session,
    this.twoPane,
    this.autoRefreshOnOpen = true,
    this.accessFor,
    this.createOperatorTools,
    this.hostResourcesFor,
    this.wingVersionLoader,
    this.onOpenWorkspace,
    this.onOpenHealth,
    this.onEditConnection,
    this.onRemoveConnection,
    this.onAddConnection,
    this.onRestoreConfig,
    this.onPickIcon,
    this.leadingBuilder,
  });

  final List<SavedConnection> connections;

  /// Optional caller-owned [FleetSession]. When omitted, this view creates and
  /// disposes an internal session automatically.
  final FleetSession? session;

  /// Optional layout override. When null, automatically switches to two-pane
  /// when `MediaQuery.sizeOf(context).width >= 840`.
  final bool? twoPane;

  /// When true, triggers [FleetSession.refreshAll] when the view opens,
  /// becomes visible again after returning from another page route, or receives
  /// unchecked connections while [connections] is non-empty. Never starts
  /// background polling.
  final bool autoRefreshOnOpen;

  /// Resolves application-owned connection access for on-demand gateway
  /// restart mutations when [createOperatorTools] is not supplied.
  final ConnectionAccess Function(SavedConnection)? accessFor;

  /// Injectable factory for a connection-scoped [HealthOperatorToolsSession].
  /// Owned and cleanly disposed by [FleetOverviewView] when switching machines
  /// or leaving the screen.
  final HealthOperatorToolsSession Function(SavedConnection)?
  createOperatorTools;

  /// Optional borrowed [HostResourcesSession] lookup for live telemetry in the
  /// wide DeX 3rd-pane inspector.
  final HostResourcesSession? Function(SavedConnection)? hostResourcesFor;

  /// Optional loader for the installed Wing client version shown in the wide
  /// DeX Versions & updates inspector card.
  final Future<String?> Function()? wingVersionLoader;

  final ValueChanged<SavedConnection>? onOpenWorkspace;
  final ValueChanged<SavedConnection>? onOpenHealth;
  final ValueChanged<SavedConnection>? onEditConnection;
  final ValueChanged<SavedConnection>? onRemoveConnection;
  final VoidCallback? onAddConnection;
  final VoidCallback? onRestoreConfig;
  final ValueChanged<SavedConnection>? onPickIcon;
  final Widget Function(SavedConnection)? leadingBuilder;

  @override
  State<FleetOverviewView> createState() => _FleetOverviewViewState();
}

class _FleetOverviewViewState extends State<FleetOverviewView> {
  late FleetSession _session;
  bool _ownsSession = false;
  String? _selectedConnectionId;
  bool _rightInspectorOpen = true;
  String? _wingVersion;

  ModalRoute<dynamic>? _observedRoute;
  Animation<double>? _observedSecondaryAnimation;
  bool _routeIsCurrent = true;
  bool _coveredByPageRoute = false;
  bool _needsRefreshOnVisible = true;
  bool _autoRefreshScheduled = false;

  HealthOperatorToolsSession? _operatorTools;
  String? _operatorToolsConnectionId;
  AdministrationRepository? _ownedAdminRepo;
  ServerConnectionStatus? _ownedConnectionStatus;

  @override
  void initState() {
    super.initState();
    _attachSession(widget.session);
    _reconcileSelection();
    unawaited(_loadWingVersion());
    if (widget.connections.isNotEmpty) {
      _session.syncConnections(widget.connections);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRouteObservation();
  }

  void _onSecondaryAnimationStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.forward ||
        status == AnimationStatus.completed) {
      _coveredByPageRoute = true;
    }
  }

  void _syncRouteObservation() {
    final route = ModalRoute.of(context);
    if (!identical(route, _observedRoute)) {
      _observedSecondaryAnimation?.removeStatusListener(
        _onSecondaryAnimationStatusChanged,
      );
      _observedRoute = route;
      _observedSecondaryAnimation = route?.secondaryAnimation;
      _observedSecondaryAnimation?.addStatusListener(
        _onSecondaryAnimationStatusChanged,
      );
      final status = _observedSecondaryAnimation?.status;
      if (status == AnimationStatus.forward ||
          status == AnimationStatus.completed) {
        _coveredByPageRoute = true;
      }
    }

    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final wasCurrent = _routeIsCurrent;
    _routeIsCurrent = isCurrent;
    if (!isCurrent) {
      final status = _observedSecondaryAnimation?.status;
      if (status == AnimationStatus.forward ||
          status == AnimationStatus.completed) {
        _coveredByPageRoute = true;
      }
      return;
    }

    if (!wasCurrent && _coveredByPageRoute) {
      _coveredByPageRoute = false;
      _needsRefreshOnVisible = true;
    }
    _maybeScheduleAutoRefresh();
  }

  bool _hasUncheckedConnection() => widget.connections.any((connection) {
    final snapshot = _session.snapshotFor(connection.id);
    return (snapshot == null ||
            snapshot.health == FleetMachineHealth.checking) &&
        !_session.isRefreshingMachine(connection.id);
  });

  void _maybeScheduleAutoRefresh() {
    if (_autoRefreshScheduled ||
        !widget.autoRefreshOnOpen ||
        widget.connections.isEmpty ||
        !_routeIsCurrent) {
      return;
    }
    if (!_needsRefreshOnVisible && !_hasUncheckedConnection()) {
      return;
    }
    _autoRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoRefreshScheduled = false;
      if (!mounted ||
          !widget.autoRefreshOnOpen ||
          widget.connections.isEmpty ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return;
      }
      _needsRefreshOnVisible = false;
      unawaited(_session.refreshAll(widget.connections));
    });
  }

  Future<void> _loadWingVersion() async {
    try {
      final version = widget.wingVersionLoader != null
          ? await widget.wingVersionLoader!()
          : (await PackageInfo.fromPlatform()).version;
      final trimmed = version?.trim();
      if (mounted && trimmed != null && trimmed.isNotEmpty) {
        setState(() => _wingVersion = trimmed);
      }
    } catch (_) {
      // Unavailable in headless/test environments without package_info mock.
    }
  }

  @override
  void didUpdateWidget(FleetOverviewView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      if (_ownsSession) _session.dispose();
      _attachSession(widget.session);
      _session.syncConnections(widget.connections);
      _needsRefreshOnVisible = true;
    } else if (oldWidget.connections != widget.connections) {
      _session.syncConnections(widget.connections);
    }
    if (oldWidget.createOperatorTools != widget.createOperatorTools ||
        oldWidget.accessFor != widget.accessFor) {
      _disposeOperatorTools();
    }
    _reconcileSelection();
    _maybeScheduleAutoRefresh();
  }

  void _attachSession(FleetSession? provided) {
    if (provided != null) {
      _session = provided;
      _ownsSession = false;
    } else {
      _session = FleetSession();
      _ownsSession = true;
    }
  }

  void _reconcileSelection() {
    if (widget.connections.isEmpty) {
      _selectedConnectionId = null;
      _disposeOperatorTools();
      return;
    }
    final stillPresent = widget.connections.any(
      (connection) => connection.id == _selectedConnectionId,
    );
    if (!stillPresent) {
      _selectedConnectionId = widget.connections.first.id;
    }
    if (_operatorToolsConnectionId != null) {
      final toolsPresent = widget.connections.any(
        (connection) => connection.id == _operatorToolsConnectionId,
      );
      if (!toolsPresent) {
        _disposeOperatorTools();
      }
    }
  }

  void _onOperatorToolsChanged() {
    if (mounted) setState(() {});
  }

  HealthOperatorToolsSession? _ensureOperatorTools(SavedConnection connection) {
    if (_operatorTools != null && _operatorToolsConnectionId == connection.id) {
      return _operatorTools;
    }
    _disposeOperatorTools();
    if (widget.createOperatorTools != null) {
      final session = widget.createOperatorTools!(connection);
      session.addListener(_onOperatorToolsChanged);
      _operatorTools = session;
      _operatorToolsConnectionId = connection.id;
      return session;
    }
    final access =
        widget.accessFor?.call(connection) ??
        (connection.dashboardGrant == null
            ? ConnectionAccess(connection: connection, dashboardOAuth: null)
            : null);
    if (access == null) return null;
    final status = ServerConnectionStatus(connection.label);
    final repo = AdministrationRepository.forConnection(
      access,
      connection.id,
      connectionStatus: status,
    );
    final session = HealthOperatorToolsSession(repo);
    session.addListener(_onOperatorToolsChanged);
    _ownedConnectionStatus = status;
    _ownedAdminRepo = repo;
    _operatorTools = session;
    _operatorToolsConnectionId = connection.id;
    return session;
  }

  void _disposeOperatorTools() {
    final session = _operatorTools;
    _operatorTools = null;
    _operatorToolsConnectionId = null;
    if (session != null) {
      session.removeListener(_onOperatorToolsChanged);
      session.dispose();
    }
    final repo = _ownedAdminRepo;
    _ownedAdminRepo = null;
    repo?.close();
    final status = _ownedConnectionStatus;
    _ownedConnectionStatus = null;
    status?.dispose();
  }

  void _selectConnection(String connectionId) {
    if (_selectedConnectionId == connectionId) return;
    setState(() {
      _selectedConnectionId = connectionId;
      if (_operatorToolsConnectionId != null &&
          _operatorToolsConnectionId != connectionId) {
        _disposeOperatorTools();
      }
    });
  }

  void _toggleRightInspector() {
    setState(() => _rightInspectorOpen = !_rightInspectorOpen);
  }

  Future<void> _confirmAndRestartGateway(SavedConnection connection) async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => StudioDialog(
            scrollable: true,
            title: const Text('Restart Hermes gateway'),
            content: Text(
              'Restart the Hermes gateway on ${connection.label}? Active work may finish draining before the restart completes.',
            ),
            actions: [
              StudioFormActions(
                cancelKey: const ValueKey('fleet-restart-cancel'),
                confirmKey: const ValueKey('fleet-restart-confirm'),
                cancelLabel: 'Cancel',
                confirmLabel: 'Restart Hermes gateway',
                confirmIcon: Icons.restart_alt,
                onCancel: () => Navigator.pop(dialogContext, false),
                onConfirm: () => Navigator.pop(dialogContext, true),
              ),
            ],
          ),
        ) ??
        false;
    if (!mounted || !confirmed) return;

    final tools = _ensureOperatorTools(connection);
    if (tools == null) {
      showStudioError(
        context,
        'Sign in to ${connection.label} before restarting its gateway.',
      );
      return;
    }
    setState(() {
      _selectedConnectionId = connection.id;
    });
    final ok = await tools.restartGateway();
    if (!mounted) return;
    if (ok && tools.restartObservation?.isWaiting != true) {
      unawaited(_refreshOne(connection));
    }
  }

  @override
  void dispose() {
    _observedSecondaryAnimation?.removeStatusListener(
      _onSecondaryAnimationStatusChanged,
    );
    _observedSecondaryAnimation = null;
    _observedRoute = null;
    _disposeOperatorTools();
    if (_ownsSession) {
      _session.dispose();
    }
    super.dispose();
  }

  Future<void> _refreshAll() => _session.refreshAll(widget.connections);

  Future<void> _refreshOne(SavedConnection connection) =>
      _session.refreshOne(connection);

  List<FleetMachineSnapshot> _orderedSnapshots() {
    return <FleetMachineSnapshot>[
      for (final connection in widget.connections)
        _session.snapshotFor(connection.id) ??
            FleetMachineSnapshot.checking(connection),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (widget.connections.isEmpty) {
      return _FleetEmptyState(
        onAddConnection: widget.onAddConnection,
        onRestoreConfig: widget.onRestoreConfig,
      );
    }

    final isTwoPane =
        widget.twoPane ??
        MediaQuery.sizeOf(context).width >= fleetTwoPaneBreakpoint;

    return ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        final snapshots = _orderedSnapshots();
        final summary = FleetSummary.fromSnapshots(snapshots);
        final refreshing = _session.isRefreshing;
        final gatewayMutating = _operatorTools?.gatewayMutating == true;
        final hasAnyObservation = snapshots.any((s) => s.hasObservation);

        return StudioPageLoading(
          active: refreshing || gatewayMutating,
          label: gatewayMutating ? 'Restarting gateway' : 'Refreshing fleet',
          child: isTwoPane
              ? _buildTwoPane(
                  context,
                  snapshots: snapshots,
                  summary: summary,
                  refreshing: refreshing,
                  hasAnyObservation: hasAnyObservation,
                )
              : _buildCompact(
                  context,
                  snapshots: snapshots,
                  summary: summary,
                  refreshing: refreshing,
                  hasAnyObservation: hasAnyObservation,
                ),
        );
      },
    );
  }

  Widget _buildCompact(
    BuildContext context, {
    required List<FleetMachineSnapshot> snapshots,
    required FleetSummary summary,
    required bool refreshing,
    required bool hasAnyObservation,
  }) {
    return StudioRefresh(
      available: hasAnyObservation,
      enabled: !refreshing,
      onRefresh: _refreshAll,
      label: 'Refreshing fleet',
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView.builder(
            key: const Key('fleet-compact-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              WingSpacing.lg,
              WingSpacing.md,
              WingSpacing.lg,
              96,
            ),
            itemCount: snapshots.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: WingSpacing.md),
                  child: _FleetSummaryStrip(
                    summary: summary,
                    refreshing: refreshing,
                    showRefreshAction: false,
                    onRefreshAll: _refreshAll,
                  ),
                );
              }
              final snapshot = snapshots[index - 1];
              final cardTools =
                  _operatorToolsConnectionId == snapshot.connection.id
                  ? _operatorTools
                  : null;
              return Padding(
                padding: const EdgeInsets.only(bottom: WingSpacing.sm),
                child: _FleetMachineCard(
                  snapshot: snapshot,
                  selected: false,
                  refreshing: _session.isRefreshingMachine(
                    snapshot.connection.id,
                  ),
                  operatorTools: cardTools,
                  showGatewayFeedbackInCard: true,
                  onTap: widget.onOpenWorkspace == null
                      ? null
                      : () => widget.onOpenWorkspace!(snapshot.connection),
                  onPickIcon: widget.onPickIcon == null
                      ? null
                      : () => widget.onPickIcon!(snapshot.connection),
                  leading: widget.leadingBuilder?.call(snapshot.connection),
                  onRefresh: () => unawaited(_refreshOne(snapshot.connection)),
                  onRestartGateway: () =>
                      unawaited(_confirmAndRestartGateway(snapshot.connection)),
                  onOpenHealth: widget.onOpenHealth == null
                      ? null
                      : () => widget.onOpenHealth!(snapshot.connection),
                  onEdit: widget.onEditConnection == null
                      ? null
                      : () => widget.onEditConnection!(snapshot.connection),
                  onRemove: widget.onRemoveConnection == null
                      ? null
                      : () => widget.onRemoveConnection!(snapshot.connection),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTwoPane(
    BuildContext context, {
    required List<FleetMachineSnapshot> snapshots,
    required FleetSummary summary,
    required bool refreshing,
    required bool hasAnyObservation,
  }) {
    final selectedSnapshot = snapshots.firstWhere(
      (s) => s.connection.id == _selectedConnectionId,
      orElse: () => snapshots.first,
    );
    final tokens = WingTokens.of(context);
    final windowLayout = WingWindowLayout.of(context);
    final supportsInspector = windowLayout.supportsInspector;
    final selectedTools =
        _operatorToolsConnectionId == selectedSnapshot.connection.id
        ? _operatorTools
        : null;
    final selectedHostResources = widget.hostResourcesFor?.call(
      selectedSnapshot.connection,
    );

    final content = Column(
      key: const Key('fleet-two-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WingSpacing.lg,
            WingSpacing.md,
            WingSpacing.lg,
            WingSpacing.md,
          ),
          child: _FleetSummaryStrip(
            summary: summary,
            refreshing: refreshing,
            showRefreshAction: true,
            onRefreshAll: _refreshAll,
          ),
        ),
        Divider(height: 1, color: tokens.border),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: fleetMasterPaneWidth,
                child: StudioRefresh(
                  available: hasAnyObservation,
                  enabled: !refreshing,
                  onRefresh: _refreshAll,
                  label: 'Refreshing fleet',
                  child: ListView.separated(
                    key: const Key('fleet-master-list'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.md,
                      WingSpacing.md,
                      WingSpacing.md,
                      96,
                    ),
                    itemCount: snapshots.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: WingSpacing.sm),
                    itemBuilder: (context, index) {
                      final snapshot = snapshots[index];
                      final isSelected =
                          snapshot.connection.id ==
                          selectedSnapshot.connection.id;
                      final cardTools =
                          _operatorToolsConnectionId == snapshot.connection.id
                          ? _operatorTools
                          : null;
                      return _FleetMachineCard(
                        snapshot: snapshot,
                        selected: isSelected,
                        refreshing: _session.isRefreshingMachine(
                          snapshot.connection.id,
                        ),
                        operatorTools: cardTools,
                        showGatewayFeedbackInCard: false,
                        onTap: () => _selectConnection(snapshot.connection.id),
                        onPickIcon: widget.onPickIcon == null
                            ? null
                            : () => widget.onPickIcon!(snapshot.connection),
                        leading: widget.leadingBuilder?.call(
                          snapshot.connection,
                        ),
                        onRefresh: () =>
                            unawaited(_refreshOne(snapshot.connection)),
                        onRestartGateway: () => unawaited(
                          _confirmAndRestartGateway(snapshot.connection),
                        ),
                        onOpenHealth: widget.onOpenHealth == null
                            ? null
                            : () => widget.onOpenHealth!(snapshot.connection),
                        onEdit: widget.onEditConnection == null
                            ? null
                            : () =>
                                  widget.onEditConnection!(snapshot.connection),
                        onRemove: widget.onRemoveConnection == null
                            ? null
                            : () => widget.onRemoveConnection!(
                                snapshot.connection,
                              ),
                      );
                    },
                  ),
                ),
              ),
              VerticalDivider(width: 1, thickness: 1, color: tokens.border),
              Expanded(
                child: FleetMachineInspector(
                  snapshot: selectedSnapshot,
                  refreshing: _session.isRefreshingMachine(
                    selectedSnapshot.connection.id,
                  ),
                  operatorTools: selectedTools,
                  onRestartGateway: () => unawaited(
                    _confirmAndRestartGateway(selectedSnapshot.connection),
                  ),
                  supportsRightInspector: supportsInspector,
                  rightInspectorOpen: _rightInspectorOpen,
                  onToggleRightInspector: supportsInspector
                      ? _toggleRightInspector
                      : null,
                  onOpenWorkspace: widget.onOpenWorkspace == null
                      ? null
                      : () =>
                            widget.onOpenWorkspace!(selectedSnapshot.connection),
                  onOpenHealth: widget.onOpenHealth == null
                      ? null
                      : () => widget.onOpenHealth!(selectedSnapshot.connection),
                  onRefresh: () =>
                      unawaited(_refreshOne(selectedSnapshot.connection)),
                  onEdit: widget.onEditConnection == null
                      ? null
                      : () =>
                            widget.onEditConnection!(selectedSnapshot.connection),
                  onRemove: widget.onRemoveConnection == null
                      ? null
                      : () => widget.onRemoveConnection!(
                          selectedSnapshot.connection,
                        ),
                ),
              ),
              if (supportsInspector && _rightInspectorOpen)
                AdaptiveInspectorPane(
                  key: const ValueKey('fleet-right-inspector'),
                  title: 'Resources & server',
                  width: windowLayout.inspectorPaneWidth,
                  onClose: _toggleRightInspector,
                  child: _FleetResourcesInspectorPane(
                    snapshot: selectedSnapshot,
                    hostResources: selectedHostResources,
                    operatorTools: selectedTools,
                    wingVersion: _wingVersion,
                    refreshing: _session.isRefreshingMachine(
                      selectedSnapshot.connection.id,
                    ),
                    onRefreshMachine: () =>
                        unawaited(_refreshOne(selectedSnapshot.connection)),
                    onRestartGateway: () => unawaited(
                      _confirmAndRestartGateway(selectedSnapshot.connection),
                    ),
                    onOpenHealth: widget.onOpenHealth == null
                        ? null
                        : () =>
                              widget.onOpenHealth!(selectedSnapshot.connection),
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    if (!supportsInspector) return content;
    return AdaptiveInspectorShortcutScope(
      onToggle: _toggleRightInspector,
      child: content,
    );
  }
}

/// Right-hand DeX / tablet inspector displaying detailed telemetry, profiles,
/// local activity, alerts, and icon-only controls for the selected machine.
class FleetMachineInspector extends StatelessWidget {
  const FleetMachineInspector({
    super.key,
    required this.snapshot,
    required this.refreshing,
    this.operatorTools,
    this.onRestartGateway,
    this.supportsRightInspector = false,
    this.rightInspectorOpen = false,
    this.onToggleRightInspector,
    this.onOpenWorkspace,
    this.onOpenHealth,
    this.onRefresh,
    this.onEdit,
    this.onRemove,
  });

  final FleetMachineSnapshot snapshot;
  final bool refreshing;
  final HealthOperatorToolsSession? operatorTools;
  final VoidCallback? onRestartGateway;
  final bool supportsRightInspector;
  final bool rightInspectorOpen;
  final VoidCallback? onToggleRightInspector;
  final VoidCallback? onOpenWorkspace;
  final VoidCallback? onOpenHealth;
  final VoidCallback? onRefresh;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final connection = snapshot.connection;
    final healthColor = _healthColor(tokens, snapshot.health);
    final restartingGateway =
        operatorTools?.gatewayMutating == true &&
        operatorTools?.activeGatewayAction == GatewayAction.restart;

    return SingleChildScrollView(
      key: const Key('fleet-inspector'),
      padding: const EdgeInsets.all(WingSpacing.xl),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Reserved 2dp progress bar so refresh feedback never shifts layout.
              SizedBox(
                height: 2,
                child: refreshing || restartingGateway
                    ? LinearProgressIndicator(
                        minHeight: 2,
                        color: tokens.accent,
                        backgroundColor: tokens.border,
                      )
                    : null,
              ),
              const SizedBox(height: WingSpacing.sm),
              // Header: icon + LED + label + selectable endpoint + right inspector toggle.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MachineIdentityAvatar(
                    icon: connection.icon,
                    health: snapshot.health,
                  ),
                  const SizedBox(width: WingSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          connection.label,
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 2),
                        viewportSelection(
                          SelectableText(
                            snapshot.endpointSummary,
                            style: tokens.typography.mono.copyWith(
                              color: tokens.muted,
                            ),
                            selectionWidthStyle: .tight,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (supportsRightInspector && onToggleRightInspector != null)
                    AdaptiveInspectorToggleButton(
                      open: rightInspectorOpen,
                      onToggle: onToggleRightInspector!,
                      tooltip: rightInspectorOpen
                          ? 'Hide resources inspector'
                          : 'Show resources inspector',
                    ),
                ],
              ),
              const SizedBox(height: WingSpacing.md),
              // Icon-only inspector action bar.
              Wrap(
                spacing: WingSpacing.xs,
                runSpacing: WingSpacing.xs,
                children: [
                  if (onOpenWorkspace != null)
                    _FleetIconAction(
                      key: const Key('fleet-inspector-open-workspace'),
                      tooltip: 'Open workspace',
                      icon: Icons.open_in_new,
                      filled: true,
                      onPressed: onOpenWorkspace,
                    ),
                  if (onRestartGateway != null)
                    _FleetIconAction(
                      key: const Key('fleet-inspector-restart-gateway'),
                      tooltip: 'Restart Hermes gateway',
                      icon: Icons.restart_alt,
                      busy: restartingGateway,
                      busyLabel: 'Restarting Hermes gateway',
                      onPressed: operatorTools?.gatewayMutating == true
                          ? null
                          : onRestartGateway,
                    ),
                  if (onOpenHealth != null)
                    _FleetIconAction(
                      key: const Key('fleet-inspector-open-health'),
                      tooltip: 'Open health',
                      icon: Icons.health_and_safety_outlined,
                      onPressed: onOpenHealth,
                    ),
                  if (onRefresh != null)
                    _FleetIconAction(
                      key: const Key('fleet-inspector-refresh'),
                      tooltip: 'Refresh machine',
                      icon: Icons.refresh,
                      onPressed: refreshing ? null : onRefresh,
                    ),
                  if (onEdit != null)
                    _FleetIconAction(
                      key: const Key('fleet-inspector-edit'),
                      tooltip: 'Edit instance',
                      icon: Icons.edit_outlined,
                      onPressed: onEdit,
                    ),
                  if (onRemove != null)
                    _FleetIconAction(
                      key: const Key('fleet-inspector-remove'),
                      tooltip: 'Remove instance',
                      icon: Icons.delete_outline,
                      color: tokens.danger,
                      onPressed: onRemove,
                    ),
                ],
              ),
              const SizedBox(height: WingSpacing.lg),
              // Status badges row.
              Wrap(
                spacing: WingSpacing.sm,
                runSpacing: WingSpacing.xs,
                children: [
                  _StatusPill(
                    label: _healthLabel(snapshot.health),
                    color: healthColor,
                    dot: true,
                  ),
                  _StatusPill(
                    label: snapshot.gatewayLabel,
                    color: _gatewayColor(tokens, snapshot),
                  ),
                  if (snapshot.displayVersion case final version?)
                    _StatusPill(label: version, color: tokens.muted),
                  if (snapshot.updateAvailable &&
                      !connection.cloudManagedUpdates)
                    _StatusPill(
                      label: _updateBadgeText(snapshot),
                      color: tokens.accent,
                      tintedFill: true,
                    ),
                ],
              ),
              if (operatorTools case final tools?)
                _FleetGatewayFeedback(
                  tools: tools,
                  onRetryRestart: onRestartGateway,
                ),
              if (snapshot.error case final error?) ...[
                const SizedBox(height: WingSpacing.md),
                Container(
                  padding: const EdgeInsets.all(WingSpacing.md),
                  decoration: BoxDecoration(
                    color: tokens.dangerSurface,
                    borderRadius: WingRadius.card,
                    border: Border.all(
                      color: tokens.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      viewportSelection(
                        SelectableText(
                          error,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.onSurface,
                          ),
                          selectionWidthStyle: .tight,
                        ),
                      ),
                      if (snapshot.checkedAt != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Showing retained observation from ${_formatTime(context, snapshot.checkedAt!)}.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: WingSpacing.lg),
              // Host resources section.
              _InspectorSection(
                title: 'Host resources',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _InspectorMeterRow(
                      label: 'CPU',
                      percent: snapshot.cpuPercent,
                    ),
                    const SizedBox(height: WingSpacing.sm),
                    _InspectorMeterRow(
                      label: 'Memory',
                      percent: snapshot.memoryPercent,
                    ),
                    const SizedBox(height: WingSpacing.sm),
                    _InspectorMeterRow(
                      label: 'Disk',
                      percent: snapshot.diskPercent,
                    ),
                    const SizedBox(height: WingSpacing.md),
                    Divider(height: 1, color: tokens.border),
                    const SizedBox(height: WingSpacing.sm),
                    _InspectorFactRow(
                      label: 'Hostname',
                      value: snapshot.hostname ?? '—',
                      selectable: snapshot.hostname != null,
                    ),
                    _InspectorFactRow(
                      label: 'System',
                      value: snapshot.osSummary ?? '—',
                    ),
                    _InspectorFactRow(
                      label: 'Uptime',
                      value: _formatUptime(snapshot.uptime),
                    ),
                    if (snapshot.loadAverage case final load?)
                      _InspectorFactRow(
                        label: 'Load (1 / 5 / 15m)',
                        value: _formatLoad(load),
                      ),
                    _InspectorFactRow(
                      label: 'Active sessions',
                      value: '${snapshot.activeSessions}',
                    ),
                    _InspectorFactRow(
                      label: 'Last checked',
                      value: snapshot.checkedAt == null
                          ? 'Not yet checked'
                          : _formatTime(context, snapshot.checkedAt!),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: WingSpacing.md),
              // Profiles section.
              _InspectorSection(
                title: 'Profiles (${snapshot.profileCount})',
                child: snapshot.profileNames.isEmpty
                    ? Text(
                        snapshot.profileCount > 0
                            ? '${snapshot.profileCount} profiles reported'
                            : 'No profiles reported yet.',
                        style: theme.textTheme.bodySmall,
                      )
                    : Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: WingSpacing.sm,
                        children: [
                          for (final profile in snapshot.profileNames)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: WingSpacing.md,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.surface,
                                borderRadius: WingRadius.control,
                                border: Border.all(color: tokens.border),
                              ),
                              child: Text(
                                profile,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontSize: 14,
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: WingSpacing.md),
              // Local activity & alerts section.
              _InspectorSection(
                title: 'Activity & alerts',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _InspectorFactRow(
                      label: 'Active agents',
                      value: '${snapshot.activeAgents}',
                    ),
                    _InspectorFactRow(
                      label: 'Active chats on device',
                      value: '${snapshot.localActiveChats}',
                    ),
                    _InspectorFactRow(
                      label: 'Unresolved alerts',
                      value: '${snapshot.unresolvedAlerts}',
                      valueColor: snapshot.unresolvedAlerts > 0
                          ? tokens.danger
                          : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FleetSummaryStrip extends StatelessWidget {
  const _FleetSummaryStrip({
    required this.summary,
    required this.refreshing,
    required this.showRefreshAction,
    required this.onRefreshAll,
  });

  final FleetSummary summary;
  final bool refreshing;
  final bool showRefreshAction;
  final Future<void> Function() onRefreshAll;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final onlineColor = summary.total == 0
        ? tokens.muted
        : summary.online == summary.total
        ? tokens.success
        : summary.online > 0 || summary.degraded > 0
        ? tokens.warning
        : summary.checking == summary.total
        ? tokens.muted
        : tokens.danger;

    final tiles = <Widget>[
      _SummaryMetricTile(
        key: const Key('fleet-summary-online'),
        label: 'Online',
        value: '${summary.online}/${summary.total}',
        valueColor: onlineColor,
      ),
      _SummaryMetricTile(
        key: const Key('fleet-summary-agents'),
        label: 'Active agents',
        value: '${summary.activeAgents}',
        valueColor: summary.activeAgents > 0
            ? tokens.running
            : tokens.onSurface,
      ),
      _SummaryMetricTile(
        key: const Key('fleet-summary-alerts'),
        label: 'Alerts',
        value: '${summary.unresolvedAlerts}',
        valueColor: summary.unresolvedAlerts > 0
            ? tokens.danger
            : tokens.onSurface,
      ),
    ];

    return Column(
      key: const Key('fleet-summary-strip'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(
            bottom: showRefreshAction ? WingSpacing.xs : WingSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  summary.degraded > 0
                      ? '${summary.degraded} degraded · ${summary.offline} offline'
                      : summary.offline > 0
                      ? '${summary.offline} offline'
                      : '${summary.total} ${summary.total == 1 ? 'instance' : 'instances'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (showRefreshAction)
                _FleetIconAction(
                  key: const Key('fleet-refresh-all'),
                  tooltip: 'Refresh fleet',
                  icon: Icons.refresh,
                  onPressed: refreshing ? null : () => unawaited(onRefreshAll()),
                ),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final scaledFont = MediaQuery.textScalerOf(context).scale(14);
            final useRow = constraints.maxWidth >= 320 && scaledFont <= 22;
            if (useRow) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: tiles[0]),
                  const SizedBox(width: WingSpacing.sm),
                  Expanded(child: tiles[1]),
                  const SizedBox(width: WingSpacing.sm),
                  Expanded(child: tiles[2]),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tiles[0],
                const SizedBox(height: WingSpacing.sm),
                tiles[1],
                const SizedBox(height: WingSpacing.sm),
                tiles[2],
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SummaryMetricTile extends StatelessWidget {
  const _SummaryMetricTile({
    super.key,
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: '$label: $value',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: WingSpacing.md,
            vertical: WingSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: tokens.raised,
            borderRadius: WingRadius.card,
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: valueColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FleetMachineCard extends StatelessWidget {
  const _FleetMachineCard({
    required this.snapshot,
    required this.selected,
    required this.refreshing,
    required this.onTap,
    required this.onPickIcon,
    required this.onRefresh,
    required this.onOpenHealth,
    required this.onEdit,
    required this.onRemove,
    this.operatorTools,
    this.showGatewayFeedbackInCard = false,
    this.onRestartGateway,
    this.leading,
  });

  final FleetMachineSnapshot snapshot;
  final bool selected;
  final bool refreshing;
  final VoidCallback? onTap;
  final VoidCallback? onPickIcon;
  final VoidCallback onRefresh;
  final VoidCallback? onOpenHealth;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;
  final HealthOperatorToolsSession? operatorTools;
  final bool showGatewayFeedbackInCard;
  final VoidCallback? onRestartGateway;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final connection = snapshot.connection;
    final restartingGateway =
        operatorTools?.gatewayMutating == true &&
        operatorTools?.activeGatewayAction == GatewayAction.restart;
    final showMeters =
        (snapshot.health == FleetMachineHealth.online ||
            snapshot.health == FleetMachineHealth.degraded) &&
        snapshot.hasResourceMetrics;

    final metadataParts = <String>[
      ?snapshot.osSummary,
      ?snapshot.displayVersion,
    ];
    final subtitleText = metadataParts.isNotEmpty
        ? metadataParts.join(' · ')
        : snapshot.endpointSummary;

    final cardColor = selected
        ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
        : tokens.raised;
    final borderColor = selected ? tokens.accent : tokens.border;

    return Card(
      key: Key('fleet-machine-card-${connection.id}'),
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: borderColor, width: selected ? 1.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 2,
            child: refreshing || restartingGateway
                ? LinearProgressIndicator(
                    minHeight: 2,
                    color: tokens.accent,
                    backgroundColor: Colors.transparent,
                  )
                : null,
          ),
          StudioButtonPress(
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.md,
                  WingSpacing.md,
                  WingSpacing.md,
                  WingSpacing.xs,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (leading != null)
                          leading!
                        else if (onPickIcon != null)
                          Tooltip(
                            message: 'Change connection icon',
                            child: StudioButtonPress(
                              child: InkWell(
                                borderRadius: WingRadius.control,
                                onTap: onPickIcon,
                                child: SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: Center(
                                    child: _MachineIdentityAvatar(
                                      icon: connection.icon,
                                      health: snapshot.health,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        else
                          _MachineIdentityAvatar(
                            icon: connection.icon,
                            health: snapshot.health,
                          ),
                        const SizedBox(width: WingSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                connection.label,
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitleText,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (onEdit != null || onRemove != null)
                          StudioButtonPress(
                            child: PopupMenuButton<String>(
                              tooltip: 'Instance options',
                              onSelected: (action) {
                                if (action == 'edit') {
                                  onEdit?.call();
                                } else if (action == 'delete') {
                                  onRemove?.call();
                                }
                              },
                              itemBuilder: (_) => [
                                if (onEdit != null)
                                  const StudioPopupMenuItem(
                                    value: 'edit',
                                    child: Text('Edit instance'),
                                  ),
                                if (onRemove != null)
                                  StudioPopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      'Remove instance',
                                      style: TextStyle(
                                        color: theme.colorScheme.error,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: WingSpacing.sm),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _StatusPill(
                          label: snapshot.gatewayLabel,
                          color: _gatewayColor(tokens, snapshot),
                          dot: true,
                        ),
                        if (snapshot.updateAvailable &&
                            !connection.cloudManagedUpdates)
                          _StatusPill(
                            label: _updateBadgeText(snapshot),
                            color: tokens.accent,
                            tintedFill: true,
                          ),
                        if (snapshot.unresolvedAlerts > 0)
                          _StatusPill(
                            label:
                                '${snapshot.unresolvedAlerts} ${snapshot.unresolvedAlerts == 1 ? 'alert' : 'alerts'}',
                            color: tokens.danger,
                            dangerFill: true,
                          ),
                        if (snapshot.profileCount > 0)
                          Text(
                            '${snapshot.profileCount} ${snapshot.profileCount == 1 ? 'profile' : 'profiles'}',
                            style: theme.textTheme.bodySmall,
                          ),
                        if (snapshot.localActiveChats > 0)
                          Text(
                            '${snapshot.localActiveChats} ${snapshot.localActiveChats == 1 ? 'chat' : 'chats'}',
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                    if (showMeters) ...[
                      const SizedBox(height: WingSpacing.sm),
                      _CompactResourceMeters(
                        cpuPercent: snapshot.cpuPercent,
                        memoryPercent: snapshot.memoryPercent,
                        diskPercent: snapshot.diskPercent,
                      ),
                    ],
                    if (snapshot.error case final error?) ...[
                      const SizedBox(height: WingSpacing.sm),
                      Text(
                        snapshot.checkedAt != null
                            ? '$error · Showing last reading'
                            : error,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.danger,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (showGatewayFeedbackInCard && operatorTools != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WingSpacing.md,
                0,
                WingSpacing.md,
                WingSpacing.xs,
              ),
              child: _FleetGatewayFeedback(
                tools: operatorTools!,
                onRetryRestart: onRestartGateway,
              ),
            ),
          // Icon-only quick actions footer.
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WingSpacing.xs,
              0,
              WingSpacing.xs,
              WingSpacing.xs,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(
                spacing: 0,
                runSpacing: 0,
                children: [
                  _FleetIconAction(
                    key: Key('fleet-refresh-${connection.id}'),
                    tooltip: 'Refresh ${connection.label}',
                    icon: Icons.refresh,
                    onPressed: refreshing ? null : onRefresh,
                  ),
                  if (onRestartGateway != null)
                    _FleetIconAction(
                      key: Key('fleet-restart-${connection.id}'),
                      tooltip: 'Restart Hermes gateway for ${connection.label}',
                      icon: Icons.restart_alt,
                      busy: restartingGateway,
                      busyLabel: 'Restarting Hermes gateway',
                      onPressed: operatorTools?.gatewayMutating == true
                          ? null
                          : onRestartGateway,
                    ),
                  if (onOpenHealth != null)
                    _FleetIconAction(
                      key: Key('fleet-health-${connection.id}'),
                      tooltip: 'Open health for ${connection.label}',
                      icon: Icons.health_and_safety_outlined,
                      onPressed: onOpenHealth,
                    ),
                  if (onEdit != null)
                    _FleetIconAction(
                      key: Key('fleet-edit-${connection.id}'),
                      tooltip: 'Edit ${connection.label}',
                      icon: Icons.edit_outlined,
                      onPressed: onEdit,
                    ),
                  if (onRemove != null)
                    _FleetIconAction(
                      key: Key('fleet-remove-${connection.id}'),
                      tooltip: 'Remove ${connection.label}',
                      icon: Icons.delete_outline,
                      color: tokens.danger,
                      onPressed: onRemove,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MachineIdentityAvatar extends StatelessWidget {
  const _MachineIdentityAvatar({required this.icon, required this.health});

  final ConnectionIcon icon;
  final FleetMachineHealth health;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final ledColor = _healthColor(tokens, health);
    return Semantics(
      label: '${icon.label}, ${_healthLabel(health)}',
      child: ExcludeSemantics(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ConnectionIconBadge(icon: icon),
            PositionedDirectional(
              end: -2,
              bottom: -2,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: tokens.raised,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: health == FleetMachineHealth.checking
                    ? SizedBox(
                        width: 8,
                        height: 8,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: tokens.muted,
                        ),
                      )
                    : Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: ledColor,
                          shape: BoxShape.circle,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactResourceMeters extends StatelessWidget {
  const _CompactResourceMeters({
    required this.cpuPercent,
    required this.memoryPercent,
    required this.diskPercent,
  });

  final double? cpuPercent;
  final double? memoryPercent;
  final double? diskPercent;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaledLabel = MediaQuery.textScalerOf(context).scale(12);
        final horizontal = constraints.maxWidth >= 260 && scaledLabel <= 18;
        final items = <Widget>[
          _MiniMeter(label: 'CPU', percent: cpuPercent),
          _MiniMeter(label: 'RAM', percent: memoryPercent),
          _MiniMeter(label: 'Disk', percent: diskPercent),
        ];
        if (horizontal) {
          return Row(
            children: [
              Expanded(child: items[0]),
              const SizedBox(width: WingSpacing.sm),
              Expanded(child: items[1]),
              const SizedBox(width: WingSpacing.sm),
              Expanded(child: items[2]),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            items[0],
            const SizedBox(height: 6),
            items[1],
            const SizedBox(height: 6),
            items[2],
          ],
        );
      },
    );
  }
}

class _ResourceMeter extends StatelessWidget {
  const _ResourceMeter({
    required this.label,
    required this.percent,
    required this.nullValueText,
    required this.nullSemanticsText,
    required this.labelStyle,
    required this.singleLineLabel,
    required this.muteNullValue,
    required this.gap,
    required this.barHeight,
    required this.barRadius,
  });

  final String label;
  final double? percent;
  final String nullValueText;
  final String nullSemanticsText;
  final TextStyle? labelStyle;
  final bool singleLineLabel;
  final bool muteNullValue;
  final double gap;
  final double barHeight;
  final double barRadius;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final valueText = percent == null ? nullValueText : '${percent!.round()}%';
    final fillColor = _meterColor(tokens, percent);

    return Semantics(
      label: '$label: ${percent == null ? nullSemanticsText : valueText}',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: labelStyle,
                    maxLines: singleLineLabel ? 1 : null,
                    overflow: singleLineLabel ? TextOverflow.ellipsis : null,
                  ),
                ),
                Text(
                  valueText,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: muteNullValue && percent == null
                        ? tokens.muted
                        : tokens.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            SizedBox(height: gap),
            SizedBox(
              height: barHeight,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(barRadius),
                child: ColoredBox(
                  color: tokens.border,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: percent == null
                          ? 0
                          : (percent! / 100).clamp(0.0, 1.0),
                      child: ColoredBox(
                        color: fillColor,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniMeter extends StatelessWidget {
  const _MiniMeter({required this.label, required this.percent});

  final String label;
  final double? percent;

  @override
  Widget build(BuildContext context) => _ResourceMeter(
    label: label,
    percent: percent,
    nullValueText: '—',
    nullSemanticsText: 'unavailable',
    labelStyle: Theme.of(context).textTheme.bodySmall,
    singleLineLabel: true,
    muteNullValue: false,
    gap: 3,
    barHeight: 4,
    barRadius: 2,
  );
}

class _InspectorSection extends StatelessWidget {
  const _InspectorSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(WingSpacing.md),
      decoration: BoxDecoration(
        color: tokens.raised,
        borderRadius: WingRadius.card,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: WingSpacing.sm),
          child,
        ],
      ),
    );
  }
}

class _InspectorMeterRow extends StatelessWidget {
  const _InspectorMeterRow({required this.label, required this.percent});

  final String label;
  final double? percent;

  @override
  Widget build(BuildContext context) => _ResourceMeter(
    label: label,
    percent: percent,
    nullValueText: 'Unavailable',
    nullSemanticsText: 'Unavailable',
    labelStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14),
    singleLineLabel: false,
    muteNullValue: true,
    gap: 4,
    barHeight: 6,
    barRadius: 3,
  );
}

class _InspectorFactRow extends StatelessWidget {
  const _InspectorFactRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.selectable = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final labelWidget = Text(label, style: theme.textTheme.bodySmall);
    final valueStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 14,
      color: valueColor,
    );
    final valueWidget = selectable
        ? viewportSelection(SelectableText(value, style: valueStyle, selectionWidthStyle: .tight))
        : Text(value, style: valueStyle);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [labelWidget, const SizedBox(height: 2), valueWidget],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: labelWidget),
                const SizedBox(width: WingSpacing.md),
                Flexible(child: valueWidget),
              ],
            ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.color,
    this.dot = false,
    this.tintedFill = false,
    this.dangerFill = false,
  });

  final String label;
  final Color color;
  final bool dot;
  final bool tintedFill;
  final bool dangerFill;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final fill = dangerFill
        ? tokens.dangerSurface
        : tintedFill
        ? Theme.of(context).colorScheme.primaryContainer
        : tokens.surface;
    final border = dangerFill || tintedFill
        ? color.withValues(alpha: 0.45)
        : tokens.border;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: WingRadius.control,
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: dangerFill || tintedFill ? color : tokens.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FleetGatewayFeedback extends StatelessWidget {
  const _FleetGatewayFeedback({
    required this.tools,
    this.onRetryRestart,
  });

  final HealthOperatorToolsSession tools;
  final VoidCallback? onRetryRestart;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final restart = tools.restartObservation;
    final error = tools.gatewayError;
    final notice = tools.notice;
    final hasWaiting = restart != null && restart.isWaiting;
    if (!hasWaiting && error == null && notice == null) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasWaiting) ...[
          const SizedBox(height: WingSpacing.sm),
          GatewayRestartStatusPanel(
            observation: restart,
            checking: tools.checkingRestartStatus,
            onCheckStatus: tools.checkRestartStatus,
            checkSucceeded: () => tools.gatewayError == null,
            onDismiss: tools.dismissRestartObservation,
            connectionId: tools.connectionId,
            connectionIdentity: tools.connectionIdentity,
          ),
        ],
        if (error != null) ...[
          const SizedBox(height: WingSpacing.sm),
          StudioRetryNotice(
            message: error,
            busy: tools.gatewayMutating || tools.loadingGateway,
            onRetry: onRetryRestart ?? () => unawaited(tools.refreshGateway()),
          ),
        ],
        if (notice != null) ...[
          const SizedBox(height: WingSpacing.xs),
          Text(
            notice,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
        ],
      ],
    );
  }
}

class _FleetResourcesInspectorPane extends StatelessWidget {
  const _FleetResourcesInspectorPane({
    required this.snapshot,
    required this.hostResources,
    required this.operatorTools,
    required this.wingVersion,
    required this.refreshing,
    required this.onRefreshMachine,
    required this.onRestartGateway,
    this.onOpenHealth,
  });

  final FleetMachineSnapshot snapshot;
  final HostResourcesSession? hostResources;
  final HealthOperatorToolsSession? operatorTools;
  final String? wingVersion;
  final bool refreshing;
  final VoidCallback onRefreshMachine;
  final VoidCallback onRestartGateway;
  final VoidCallback? onOpenHealth;

  Future<void> _copySummary(
    BuildContext context,
    HostSystemStats? hostStats,
  ) async {
    final lines = <String>[
      'Instance: ${snapshot.connection.label}',
      'Endpoint: ${snapshot.endpointSummary}',
      'Health: ${_healthLabel(snapshot.health)}',
      'Gateway: ${operatorTools?.gateway?.displayState ?? snapshot.gatewayLabel}',
      if (snapshot.displayVersion case final version?) 'Hermes: $version',
      if (wingVersion case final client?) 'Wing: ${_formatVersion(client)}',
      if ((hostStats?.cpuPercent ?? snapshot.cpuPercent) case final cpu?)
        'CPU: ${cpu.round()}%',
      if ((hostStats?.memory?.usedPercent ?? snapshot.memoryPercent)
          case final mem?)
        'Memory: ${mem.round()}%',
      if ((hostStats?.disk?.usedPercent ?? snapshot.diskPercent)
          case final disk?)
        'Disk: ${disk.round()}%',
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Server summary copied')));
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      ?hostResources,
      ?operatorTools,
    ];
    final body = listenables.isEmpty
        ? _buildContent(context)
        : ListenableBuilder(
            listenable: Listenable.merge(listenables),
            builder: (context, _) => _buildContent(context),
          );
    return body;
  }

  Widget _buildContent(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final hostState = hostResources?.state;
    final hostStats = hostState?.stats.value;
    final telemetryRefreshing = refreshing || (hostState?.refreshing == true);

    final cpuPercent = hostStats?.cpuPercent ?? snapshot.cpuPercent;
    final memPercent = hostStats?.memory?.usedPercent ?? snapshot.memoryPercent;
    final diskPercent = hostStats?.disk?.usedPercent ?? snapshot.diskPercent;

    final cpuSubtitle = hostStats?.logicalCpus == null
        ? null
        : '${hostStats!.logicalCpus} cores';
    final memSubtitle = hostStats?.memory == null
        ? null
        : _formatCapacity(
            hostStats!.memory!.usedBytes,
            hostStats.memory!.totalBytes,
          );
    final diskSubtitle = hostStats?.disk == null
        ? null
        : _formatCapacity(
            hostStats!.disk!.usedBytes,
            hostStats.disk!.totalBytes,
          );

    final hermesVersionText =
        snapshot.displayVersion ??
        (hostStats?.hermesVersion.trim().isNotEmpty == true
            ? _formatVersion(hostStats!.hermesVersion)
            : '—');
    final wingVersionText = wingVersion == null
        ? '—'
        : _formatVersion(wingVersion!);

    final String updateStatusText;
    final Color? updateStatusColor;
    if (snapshot.connection.cloudManagedUpdates) {
      updateStatusText = 'Cloud managed';
      updateStatusColor = tokens.muted;
    } else if (snapshot.updateAvailable) {
      updateStatusText = _updateBadgeText(snapshot);
      updateStatusColor = tokens.accent;
    } else if (!snapshot.hasObservation) {
      updateStatusText = 'Not checked';
      updateStatusColor = tokens.muted;
    } else {
      updateStatusText = 'Up to date';
      updateStatusColor = tokens.success;
    }

    final gatewayStateText =
        operatorTools?.gateway?.displayState ?? snapshot.gatewayLabel;
    final activeAgents =
        operatorTools?.gateway?.activeAgents ?? snapshot.activeAgents;
    final activeSessions =
        operatorTools?.gateway?.activeSessions ?? snapshot.activeSessions;
    final restartingGateway =
        operatorTools?.gatewayMutating == true &&
        operatorTools?.activeGatewayAction == GatewayAction.restart;
    final recentSnippet =
        operatorTools?.restartObservation?.headline ??
        operatorTools?.gatewayError ??
        operatorTools?.notice ??
        snapshot.error;

    return SingleChildScrollView(
      key: const ValueKey('fleet-right-inspector-scroll'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdaptiveInspectorSection(
            title: 'Host telemetry',
            trailing: StudioRefreshMorphButton(
              key: const ValueKey('fleet-inspector-refresh-telemetry'),
              tooltip: 'Refresh telemetry',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: telemetryRefreshing
                  ? null
                  : () {
                      onRefreshMachine();
                      if (hostResources case final hr?) {
                        unawaited(hr.refresh());
                      }
                    },
            ),
            child: AdaptiveInspectorCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdaptiveInspectorMeter(
                    label: 'CPU',
                    percent: cpuPercent,
                    subtitle: cpuSubtitle,
                  ),
                  AdaptiveInspectorMeter(
                    label: 'Memory',
                    percent: memPercent,
                    subtitle: memSubtitle,
                  ),
                  AdaptiveInspectorMeter(
                    label: 'Disk',
                    percent: diskPercent,
                    subtitle: diskSubtitle,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: WingSpacing.md),
          AdaptiveInspectorSection(
            title: 'Versions & updates',
            trailing: StudioRefreshMorphButton(
              key: const ValueKey('fleet-inspector-check-updates'),
              tooltip: 'Check versions & updates',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: refreshing ? null : onRefreshMachine,
            ),
            child: AdaptiveInspectorCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdaptiveInspectorKeyValue(
                    label: 'Wing',
                    value: wingVersionText,
                    monospace: true,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Hermes',
                    value: hermesVersionText,
                    monospace: true,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Updates',
                    value: updateStatusText,
                    valueColor: updateStatusColor,
                    showDivider: false,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: WingSpacing.md),
          AdaptiveInspectorSection(
            title: 'Gateway & actions',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AdaptiveInspectorCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AdaptiveInspectorKeyValue(
                        label: 'Gateway',
                        value: gatewayStateText,
                        valueColor: _gatewayColor(tokens, snapshot),
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Agents',
                        value: '$activeAgents',
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Sessions',
                        value: '$activeSessions',
                      ),
                      AdaptiveInspectorKeyValue(
                        label: 'Endpoint',
                        value: snapshot.endpointSummary,
                        monospace: true,
                        showDivider: false,
                      ),
                    ],
                  ),
                ),
                if (recentSnippet != null && recentSnippet.isNotEmpty) ...[
                  const SizedBox(height: WingSpacing.sm),
                  AdaptiveInspectorCard(
                    child: Text(
                      recentSnippet,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: operatorTools?.gatewayError != null ||
                                snapshot.error != null
                            ? tokens.danger
                            : tokens.muted,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: WingSpacing.sm),
                AdaptiveInspectorCard(
                  padding: const EdgeInsets.all(6),
                  child: Wrap(
                    spacing: WingSpacing.xs,
                    runSpacing: WingSpacing.xs,
                    children: [
                      _FleetIconAction(
                        key: const ValueKey('fleet-pane-restart-gateway'),
                        tooltip: 'Restart Hermes gateway',
                        icon: Icons.restart_alt,
                        busy: restartingGateway,
                        busyLabel: 'Restarting Hermes gateway',
                        onPressed: operatorTools?.gatewayMutating == true
                            ? null
                            : onRestartGateway,
                      ),
                      _FleetIconAction(
                        key: const ValueKey('fleet-pane-copy-summary'),
                        tooltip: 'Copy server summary',
                        icon: Icons.copy_outlined,
                        onPressed: () =>
                            unawaited(_copySummary(context, hostStats)),
                      ),
                      if (onOpenHealth != null)
                        _FleetIconAction(
                          key: const ValueKey('fleet-pane-open-health'),
                          tooltip: 'Open health',
                          icon: Icons.health_and_safety_outlined,
                          onPressed: onOpenHealth,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Icon-only Studio control enforcing 48dp touch targets, tooltips, and
/// [StudioButtonPress] without visible text beside the icon.
class _FleetIconAction extends StatelessWidget {
  const _FleetIconAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.color,
    this.filled = false,
    this.busy = false,
    this.busyLabel,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color? color;
  final bool filled;
  final bool busy;
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      shape: const RoundedRectangleBorder(borderRadius: WingRadius.control),
      backgroundColor: filled ? scheme.primary : null,
      foregroundColor: filled ? scheme.onPrimary : color,
    );

    if (!busy && icon == Icons.refresh) {
      return StudioRefreshMorphButton(
        tooltip: tooltip,
        icon: icon,
        iconSize: 20,
        style: style,
        onPressed: onPressed,
      );
    }

    final iconWidget = busy
        ? SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: filled ? scheme.onPrimary : color,
              value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
              semanticsLabel: busyLabel ?? tooltip,
            ),
          )
        : Icon(icon, size: 20);

    return StudioButtonPress(
      child: IconButton(
        tooltip: tooltip,
        onPressed: busy ? null : onPressed,
        style: style,
        icon: iconWidget,
      ),
    );
  }
}

class _FleetEmptyState extends StatelessWidget {
  const _FleetEmptyState({
    required this.onAddConnection,
    required this.onRestoreConfig,
  });

  final VoidCallback? onAddConnection;
  final VoidCallback? onRestoreConfig;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          key: const Key('fleet-empty-state'),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(WingSpacing.xl),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: WingRadius.card,
                          border: Border.all(color: tokens.border),
                        ),
                        child: Icon(
                          Icons.dns_outlined,
                          size: 28,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: WingSpacing.lg),
                      Text(
                        'No Hermes instances yet',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: WingSpacing.sm),
                      Text(
                        'Add a Hermes host to monitor gateway status, host resources, and active agents across your fleet.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                      if (onAddConnection != null) ...[
                        const SizedBox(height: WingSpacing.xl),
                        SizedBox(
                          width: double.infinity,
                          child: StudioButtonPress(
                            child: FilledButton(
                              key: const Key('fleet-empty-add'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: onAddConnection,
                              child: const Text(
                                'Add instance',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (onRestoreConfig != null) ...[
                        const SizedBox(height: WingSpacing.md),
                        SizedBox(
                          width: double.infinity,
                          child: StudioButtonPress(
                            child: OutlinedButton(
                              key: const Key('fleet-empty-restore'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: onRestoreConfig,
                              child: const Text(
                                'Restore configuration',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Color _healthColor(WingTokens tokens, FleetMachineHealth health) =>
    switch (health) {
      FleetMachineHealth.online => tokens.success,
      FleetMachineHealth.degraded => tokens.warning,
      FleetMachineHealth.offline => tokens.danger,
      FleetMachineHealth.checking => tokens.muted,
    };

String _healthLabel(FleetMachineHealth health) => switch (health) {
  FleetMachineHealth.online => 'Online',
  FleetMachineHealth.degraded => 'Degraded',
  FleetMachineHealth.offline => 'Offline',
  FleetMachineHealth.checking => 'Checking',
};

Color _gatewayColor(WingTokens tokens, FleetMachineSnapshot snapshot) {
  if (snapshot.health == FleetMachineHealth.offline) return tokens.danger;
  if (snapshot.health == FleetMachineHealth.checking) return tokens.muted;
  if (snapshot.gatewayRunning == false) return tokens.warning;
  if (snapshot.activeAgents > 0 || snapshot.gatewayBusy) return tokens.running;
  return tokens.success;
}

Color _meterColor(WingTokens tokens, double? percent) {
  if (percent == null) return tokens.muted;
  if (percent >= 80) return tokens.danger;
  if (percent >= 60) return tokens.warning;
  return tokens.accent;
}

String _updateBadgeText(FleetMachineSnapshot snapshot) {
  final behind = snapshot.behindCommits;
  if (behind != null && behind > 0) {
    return '-$behind ${behind == 1 ? 'commit' : 'commits'}';
  }
  return 'Update';
}

String _formatUptime(Duration? uptime) {
  if (uptime == null) return '—';
  if (uptime.inDays > 0) return '${uptime.inDays}d ${uptime.inHours % 24}h';
  if (uptime.inHours > 0) return '${uptime.inHours}h ${uptime.inMinutes % 60}m';
  return '${uptime.inMinutes}m';
}

String _formatLoad(HostLoadAverage load) =>
    '${load.oneMinute.toStringAsFixed(2)} / '
    '${load.fiveMinutes.toStringAsFixed(2)} / '
    '${load.fifteenMinutes.toStringAsFixed(2)}';

String _formatVersion(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '—';
  return trimmed.startsWith('v') || trimmed.startsWith('V')
      ? trimmed
      : 'v$trimmed';
}

String _formatCapacity(int usedBytes, int totalBytes) =>
    '${(usedBytes / 1073741824).toStringAsFixed(1)} / '
    '${(totalBytes / 1073741824).toStringAsFixed(1)} GiB';

String _formatTime(BuildContext context, DateTime timestamp) {
  final local = timestamp.toLocal();
  final now = DateTime.now();
  final parts = <String>[
    if (local.year != now.year ||
        local.month != now.month ||
        local.day != now.day)
      MaterialLocalizations.of(context).formatShortDate(local),
    TimeOfDay.fromDateTime(local).format(context),
  ];
  return parts.join(', ');
}
