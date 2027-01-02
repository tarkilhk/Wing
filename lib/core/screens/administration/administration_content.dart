import '../../widgets/adaptive_inspector_pane.dart';
import '../../widgets/admin_hermes_guide_pane.dart';
import '../../models/admin_hermes_guide.dart';
import '../../widgets/selection_viewport.dart';
import '../../models/connection.dart';
import '../../models/hermes_profile.dart';
import '../../models/scheduled_task.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../../widgets/wing_app_bar.dart';
import '../../widgets/workspace_picker.dart';
import '../../widgets/workspace_profile_navigation.dart';
import '../../services/administration_logs_session.dart';
import '../../services/operator_tools_session.dart';
import '../../theme/wing_window_class.dart';
import 'admin_operator_panels.dart';
import 'admin_plugins_page.dart';
import 'admin_personalities_page.dart';
import '../../models/app_connections.dart';
import '../../services/profile_plugins_session.dart';
import '../../services/profile_skills_session.dart';
import '../../services/profile_tool_setup_session.dart';
import 'admin_provider_credentials.dart';
import '../../services/profile_capabilities_session.dart';
import '../../models/profile_session_key.dart';
import 'package:wing/core/models/settings_edit.dart';
import 'dart:async';
import '../analytics_content.dart';
import '../desktop_pane_header.dart';
import '../../models/profile_overview_summary.dart';
import '../../services/profile_overview_session.dart';
import '../../services/scheduled_tasks_controller.dart';
import '../../services/profile_diagnostics_controller.dart';
import '../../widgets/workspace_connection_status.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/server_connection_label.dart';
import '../../widgets/profile_selector.dart';
import '../../theme/wing_theme.dart';
import 'admin_profile_overview.dart';
import 'package:flutter/material.dart';
import '../../services/administration_repository.dart';
import '../../services/connection_custom_icon_store.dart';
import '../../services/profile_workspace_controller.dart';
import '../../services/profiles_management_session.dart';
import '../../services/profile_identity_edit_session.dart';
import 'admin_identity_page.dart';
import '../../services/agent_marketplace_session.dart';
import '../bots/agent_marketplace_screen.dart';
import 'admin_profiles_page.dart';
import '../profile_capabilities_screen.dart';
import 'admin_widgets.dart';
import 'admin_settings_page.dart';
import 'admin_memory_page.dart';
import 'admin_health_page.dart';
import 'admin_defaults_page.dart';
import 'admin_connector_routes.dart';
import 'admin_tool_setup_page.dart';
import 'admin_voice_routes.dart';
import '../../services/android_voice.dart';
import 'admin_skills_page.dart';
import 'admin_logs_page.dart';
import '../../models/wing_plugin.dart';
import 'admin_scheduled_tasks_page.dart';

class HermesAdministrationContent extends StatefulWidget {
  final ProfileWorkspaceController controller;
  final VoidCallback onOpenMenu;
  final VoidCallback? onConnections;
  final AdministrationRepository? repository;
  final List<SavedConnection> Function()? savedConnections;
  final Future<void> Function(
    SavedConnection connection, {
    WorkspaceProfileNavigation? approvedNavigation,
  })?
  onSelectConnection;
  final ValueChanged<Future<bool> Function()?>? onRegisterLeaveGuard;
  final Future<void> Function(ProfileSessionKey) onOpenSession;
  final ValueChanged<ScheduledTaskInvestigationRequest>? onInvestigate;
  final ValueChanged<String>? onOpenBotChat;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;
  final void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand;
  final void Function(WorkspaceScope owner, String prompt)? onOpenConnectionDraft;
  final bool healthOnly;
  const HermesAdministrationContent({
    super.key,
    required this.controller,
    required this.onOpenMenu,
    this.onConnections,
    this.repository,
    this.savedConnections,
    this.onSelectConnection,
    this.onRegisterLeaveGuard,
    required this.onOpenSession,
    this.onInvestigate,
    this.onOpenBotChat,
    this.openCardsChat,
    this.onRunPluginCommand,
    this.onOpenConnectionDraft,
    this.healthOnly = false,
  });
  @override
  State<HermesAdministrationContent> createState() =>
      _HermesAdministrationContentState();
}

/// Owns the single visit-scoped Administration-local profile selection owner
/// and mounts its [ServerConnectionScope] above [_HermesAdministrationBody] so
/// every pushed route and nested wide pane shares one source of profile truth
/// without disturbing the active chat workspace.
class _HermesAdministrationContentState
    extends State<HermesAdministrationContent> {
  WorkspaceProfileNavigation? _adminProfileNavigation;
  String? _lastWorkspaceProfileName;
  Object? _lastDiscovery;
  List<HermesProfile>? _confirmedRoster;

  List<HermesProfile> get _availableProfiles =>
      _confirmedRoster ?? widget.controller.discovery?.profiles ?? const [];

  HermesProfile? _profileNamed(String name) =>
      _availableProfiles.where((profile) => profile.name == name).firstOrNull;

  @override
  void initState() {
    super.initState();
    if (!widget.healthOnly) {
      _lastWorkspaceProfileName = widget.controller.current?.scope.profileName;
      _lastDiscovery = widget.controller.discovery;
      _adminProfileNavigation = WorkspaceProfileNavigation(
        profileName: _lastWorkspaceProfileName,
        onSelect: (name) async {
          if (_profileNamed(name) == null) return false;
          FocusManager.instance.primaryFocus?.unfocus();
          return true;
        },
      )..addListener(_navigationChanged);
      widget.controller.addListener(_controllerChanged);
      widget.onRegisterLeaveGuard?.call(_confirmLeaveDestination);
    }
  }

  @override
  void dispose() {
    if (!widget.healthOnly) {
      widget.onRegisterLeaveGuard?.call(null);
      widget.controller.removeListener(_controllerChanged);
      _adminProfileNavigation?.removeListener(_navigationChanged);
      _adminProfileNavigation?.dispose();
    }
    super.dispose();
  }

  Future<bool> _confirmLeaveDestination() async {
    final navigation = _adminProfileNavigation;
    if (navigation == null) return true;
    if (!navigation.canRequestSwitch) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Finish or discard your edits before leaving Administration.',
            ),
          ),
        );
      }
      return false;
    }
    return navigation.confirmLeave();
  }

  void _navigationChanged() {
    if (mounted) setState(() {});
  }

  void _controllerChanged() {
    if (!mounted) return;
    final navigation = _adminProfileNavigation;
    if (navigation == null) return;
    if (!identical(widget.controller.discovery, _lastDiscovery)) {
      _lastDiscovery = widget.controller.discovery;
      _confirmedRoster = null;
    }
    final workspaceName = widget.controller.current?.scope.profileName;
    if (workspaceName != _lastWorkspaceProfileName) {
      _lastWorkspaceProfileName = workspaceName;
      navigation.syncExternal(workspaceName);
    } else if (navigation.profileName == null && workspaceName != null) {
      navigation.syncExternal(workspaceName);
    }
    setState(() {});
  }

  void _onRosterSynced(ProfileManagementRosterSync sync) {
    if (!mounted) return;
    final navigation = _adminProfileNavigation;
    if (navigation == null) return;
    _confirmedRoster = sync.profiles;
    final current = navigation.profileName;
    if (sync.mutationConfirmed &&
        sync.renamedFrom != null &&
        sync.renamedTo != null &&
        sync.renamedFrom != sync.renamedTo &&
        current == sync.renamedFrom &&
        sync.profiles.any((p) => p.name == sync.renamedTo)) {
      navigation.syncExternal(sync.renamedTo);
    } else if (current != null && !sync.profiles.any((p) => p.name == current)) {
      final workspaceName = widget.controller.current?.scope.profileName;
      final fallback =
          workspaceName != null &&
              sync.profiles.any((p) => p.name == workspaceName)
          ? workspaceName
          : sync.profiles.any((p) => p.name == 'default')
          ? 'default'
          : sync.profiles.firstOrNull?.name;
      navigation.syncExternal(fallback);
    }
    if (sync.mutationConfirmed) {
      unawaited(widget.controller.refresh());
    }
    setState(() {});
  }

  Future<bool> _selectLocalProfile(String name, {BuildContext? anchor}) async {
    final navigation = _adminProfileNavigation;
    if (navigation == null) return false;
    if (name == navigation.profileName && !navigation.hasPendingRouteSync) {
      return true;
    }
    if (_profileNamed(name) == null) return false;
    if (!navigation.canRequestSwitch) {
      if (anchor != null && anchor.mounted) {
        ScaffoldMessenger.of(anchor).showSnackBar(
          const SnackBar(
            content: Text(
              'Finish or discard your edits before switching profiles.',
            ),
          ),
        );
      }
      return false;
    }
    return navigation.switchTo(name, () async {
      if (_profileNamed(name) == null) return false;
      FocusManager.instance.primaryFocus?.unfocus();
      return true;
    });
  }

  Future<void> _pickAdminWorkspace(
    BuildContext anchor, {
    required WorkspacePickerMode mode,
  }) async {
    final navigation = _adminProfileNavigation;
    if (navigation == null ||
        widget.controller.switching ||
        navigation.switching) {
      return;
    }
    final connections =
        widget.savedConnections?.call() ?? [widget.controller.connection];
    final choice = await showWorkspacePicker(
      anchor,
      connections: connections,
      connectionId: widget.controller.connection.id,
      profiles: _availableProfiles,
      profileName: navigation.profileName,
      busy: widget.controller.switching || navigation.switching,
      mode: mode,
    );
    if (!mounted ||
        !anchor.mounted ||
        choice == null ||
        widget.controller.switching ||
        navigation.switching) {
      return;
    }
    if (choice.kind == WorkspaceChoiceKind.profile) {
      await _selectLocalProfile(choice.id!, anchor: anchor);
      return;
    }
    if (choice.kind == WorkspaceChoiceKind.connection &&
        choice.id == widget.controller.connection.id) {
      return;
    }
    if (!navigation.canRequestSwitch) {
      ScaffoldMessenger.of(anchor).showSnackBar(
        const SnackBar(
          content: Text(
            'Finish or discard your edits before switching instances.',
          ),
        ),
      );
      return;
    }
    if (!await navigation.confirmLeave() || !mounted) return;
    final connection = connections
        .where((item) => item.id == choice.id)
        .firstOrNull;
    if (connection != null && widget.onSelectConnection != null) {
      await widget.onSelectConnection!(
        connection,
        approvedNavigation: navigation,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.healthOnly) {
      return _HermesAdministrationBody(parent: widget);
    }
    final navigation = _adminProfileNavigation!;
    final parentScope = ServerConnectionScope.scopeOf(context);
    return ServerConnectionScope(
      status: parentScope?.status ?? widget.controller.connectionStatus,
      icon: parentScope?.icon ?? widget.controller.connection.icon,
      profileNavigation: navigation,
      onPickWorkspace: (anchor, {required mode}) =>
          unawaited(_pickAdminWorkspace(anchor, mode: mode)),
      child: _HermesAdministrationBody(
        parent: widget,
        adminProfileNavigation: navigation,
        availableProfiles: _availableProfiles,
        onSelectProfile: _selectLocalProfile,
        onRosterSynced: _onRosterSynced,
      ),
    );
  }
}

class _HermesAdministrationBody extends StatefulWidget {
  const _HermesAdministrationBody({
    required this.parent,
    this.adminProfileNavigation,
    this.availableProfiles = const [],
    this.onSelectProfile,
    this.onRosterSynced,
  });

  final HermesAdministrationContent parent;
  final WorkspaceProfileNavigation? adminProfileNavigation;
  final List<HermesProfile> availableProfiles;
  final Future<bool> Function(String name, {BuildContext? anchor})?
  onSelectProfile;
  final ValueChanged<ProfileManagementRosterSync>? onRosterSynced;

  @override
  State<_HermesAdministrationBody> createState() =>
      _HermesAdministrationBodyState();
}

class _HermesAdministrationBodyState extends State<_HermesAdministrationBody> {
  HermesAdministrationContent get _parent => widget.parent;
  ProfileWorkspaceController get _controller => _parent.controller;
  bool get _healthOnly => _parent.healthOnly;
  late final _healthSession = _controller.healthSession(
    repository: _parent.repository,
  );
  late final _server = _healthSession.server;
  HealthOperatorToolsSession? _operatorTools;
  String _search = '';
  String? _wideDetailKey;
  Widget Function(BuildContext, ProfileAdministration)? _wideDetailBuilder;
  String _behaviorSubKey = 'execution';
  String? _behaviorInitialField;
  String? _guideOverrideKey;
  bool _guideOpen = true;
  ProfileOverviewSession? _overviewSession;
  String? _lastDisplayedProfileName;
  String? _widePaneProfileName;
  int _widePaneRevision = 0;
  String? _healthProfileName;
  bool _refreshingHealth = false;
  bool get _checkingProfile => _healthSession.checking(_profile?.name);

  String get _activeGuideKey {
    if (_guideOverrideKey != null) return _guideOverrideKey!;
    final detail = _wideDetailKey ?? 'models';
    if (detail == 'behavior') return _behaviorSubKey;
    return detail;
  }

  void _toggleGuide() {
    setState(() => _guideOpen = !_guideOpen);
  }

  Future<void> _pushWithGuide(
    String guideKey,
    Future<void> Function() push,
  ) async {
    final previous = _guideOverrideKey;
    if (mounted) setState(() => _guideOverrideKey = guideKey);
    try {
      await push();
    } finally {
      if (mounted && _guideOverrideKey == guideKey) {
        setState(() => _guideOverrideKey = previous);
      }
    }
  }

  void _selectOverviewProfile() {
    if (_healthOnly) return;
    final profile = _profile;
    if (_overviewSession?.scope == profile?.scope) return;
    _overviewSession?.removeListener(_overviewChanged);
    _overviewSession?.dispose();
    _overviewSession = profile == null
        ? null
        : ProfileOverviewSession(
            profile,
            refreshWorkspace: _controller.refresh,
          );
    final session = _overviewSession;
    if (session != null) {
      session.addListener(_overviewChanged);
      unawaited(session.load());
    }
  }

  void _overviewChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openDestination(_Destination destination) async {
    final openEditor = destination.open;
    if (openEditor == null) return;
    final session = _overviewSession;
    final overviewDestination = destination.overviewDestination;
    if (!_healthOnly && session != null && overviewDestination != null) {
      await session.review(overviewDestination, openEditor);
    } else {
      await openEditor();
      if (mounted && _healthOnly) await _refreshHealthProfile();
    }
  }

  void _selectHealthProfile() {
    if (!_healthOnly) return;
    _healthSession.select(
      _profile == null ? null : _controller.current?.gateway,
      checkConfiguration: true,
    );
  }

  Future<void> _refreshHealthProfile() {
    final workspace = _controller.current;
    return workspace == null
        ? Future.value()
        : _healthSession.refresh(workspace.gateway, checkConfiguration: true);
  }

  Future<void> Function(
    Future<void> Function(ProfileAdministration profile) openEditor,
  )?
  _reviewAccessCommand() {
    final workspace = _controller.current;
    if (workspace == null || workspace.scope != _profile?.scope) return null;
    return (openEditor) =>
        _healthSession.reviewAccess(workspace.gateway, openEditor);
  }

  @override
  void initState() {
    super.initState();
    _lastDisplayedProfileName = _profile?.name;
    _widePaneProfileName = _profile?.name;
    _widePaneRevision = widget.adminProfileNavigation?.revision ?? 0;
    if (_healthOnly) {
      _healthProfileName = _profile?.name;
      _operatorTools = HealthOperatorToolsSession(_server);
    }
    _controller.addListener(_workspaceChanged);
    widget.adminProfileNavigation?.addListener(_adminProfileChanged);
    _selectHealthProfile();
    _selectOverviewProfile();
    if (_healthOnly) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_healthSession.health.refreshDiagnostics());
          unawaited(_operatorTools?.refresh());
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant _HermesAdministrationBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncProfileState(notify: false);
  }

  void _syncProfileState({bool notify = true}) {
    final name = _profile?.name;
    final navigation = widget.adminProfileNavigation;
    if (!_healthOnly && navigation != null) {
      if (navigation.revision != _widePaneRevision) {
        _widePaneRevision = navigation.revision;
        _widePaneProfileName = name;
        _behaviorInitialField = null;
      } else if (_widePaneProfileName == null && name != null) {
        _widePaneProfileName = name;
      } else if (_widePaneProfileName != null &&
          !widget.availableProfiles.any(
            (p) => p.name == _widePaneProfileName,
          )) {
        _widePaneProfileName = name;
        _behaviorInitialField = null;
      }
    }
    if (_healthOnly && name != _healthProfileName) {
      _healthProfileName = name;
      _selectHealthProfile();
    }
    if (name != _lastDisplayedProfileName) {
      _lastDisplayedProfileName = name;
      _guideOverrideKey = null;
    }
    _selectOverviewProfile();
    if (notify && mounted) setState(() {});
  }

  void _adminProfileChanged() {
    if (!mounted) return;
    _syncProfileState();
  }

  void _workspaceChanged() {
    if (!mounted) return;
    _syncProfileState();
  }

  Future<bool> _confirmWidePaneLeave() async {
    final navigation = widget.adminProfileNavigation;
    if (navigation == null) return true;
    if (!navigation.canRequestSwitch) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Finish or discard your edits before switching sections.',
          ),
        ),
      );
      return false;
    }
    return navigation.confirmLeave();
  }

  ProfileDiagnosticsController? _checksForCurrentProfile() {
    final workspace = _controller.current;
    if (workspace == null || workspace.scope != _profile?.scope) return null;
    return _healthSession.checksFor(workspace.gateway);
  }

  Future<void> _refresh() async {
    if (!_healthOnly) {
      final session = _overviewSession;
      if (session != null) {
        await Future.wait([
          session.refresh(),
          ConnectionCustomIconStore.shared.refresh(_server, force: true),
        ]);
        if (mounted && identical(session, _overviewSession)) {
          if (session.refreshError case final error?) {
            showStudioError(context, error);
          }
        }
      } else {
        await _controller.refresh();
      }
      return;
    }
    if (_refreshingHealth) return;
    setState(() => _refreshingHealth = true);
    try {
      await Future.wait([
        _controller.refresh(),
        _refreshHealthProfile(),
        _controller.hostResources(repository: _parent.repository).refresh(),
        if (_operatorTools case final tools?) tools.refresh(),
      ]);
    } catch (error) {
      if (mounted) {
        showStudioError(context, administrationError(error));
      }
    } finally {
      if (mounted) setState(() => _refreshingHealth = false);
    }
  }

  final _searchInput = TextEditingController();
  @override
  void dispose() {
    _controller.removeListener(_workspaceChanged);
    widget.adminProfileNavigation?.removeListener(_adminProfileChanged);
    _overviewSession?.removeListener(_overviewChanged);
    _overviewSession?.dispose();
    _operatorTools?.dispose();
    _searchInput.dispose();
    super.dispose();
  }

  ProfileAdministration? get _profile {
    if (_healthOnly) {
      final discovery = _controller.discovery;
      final workspaceName = _controller.current?.scope.profileName;
      if (workspaceName == null || discovery?.named(workspaceName) == null) {
        return null;
      }
      return _server.profile(workspaceName);
    }
    final profiles = widget.availableProfiles;
    final selected = widget.adminProfileNavigation?.profileName;
    if (selected != null && profiles.any((p) => p.name == selected)) {
      return _server.profile(selected);
    }
    final workspaceName = _controller.current?.scope.profileName;
    if (workspaceName != null && profiles.any((p) => p.name == workspaceName)) {
      return _server.profile(workspaceName);
    }
    return null;
  }

  Future<void> _manageProfiles() async {
    final archiveProfile = _profile ?? _server.profile('default');
    await adminPush(
      context,
      (context) => AdminProfilesPage(
        createSession: () => ProfilesManagementSession(
          server: _server,
          onRosterSynced: widget.onRosterSynced,
          openProfile: (name) async {
            final select = widget.onSelectProfile;
            if (select != null) {
              return select(name);
            }
            return _controller.switchProfile(name);
          },
        ),
        footer: _AdminProfileArchiveHost(profile: archiveProfile),
        onOpenCatalog: () => adminPush(
          context,
          (context) => AgentMarketplaceScreen(
            createSession: () => AgentMarketplaceSession(
              _server,
              onProfileChanged: (_) => _controller.refresh(),
            ),
            existingProfileNames: {
              for (final p in _controller.discovery?.profiles ?? const [])
                p.name,
            },
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openAdminSection(
    ProfileAdministration profile,
    String key,
    Widget Function(BuildContext, ProfileAdministration) builder,
  ) async {
    if (!_healthOnly && WingWindowLayout.of(context).isTwoPane) {
      if ((_wideDetailKey ?? 'models') == key &&
          _wideDetailBuilder != null &&
          _widePaneProfileName == profile.name) {
        return;
      }
      if (!await _confirmWidePaneLeave() || !mounted) return;
      setState(() {
        _wideDetailKey = key;
        _wideDetailBuilder = builder;
        _widePaneProfileName = profile.name;
        _widePaneRevision =
            widget.adminProfileNavigation?.revision ?? _widePaneRevision;
        _guideOverrideKey = null;
        if (key != 'behavior') _behaviorInitialField = null;
      });
      return;
    }
    await adminPushProfile(context, profile, builder);
  }

  Future<void> _openBehaviorSubSection(
    ProfileAdministration profile,
    String subKey, {
    String? initialField,
  }) async {
    if (!_healthOnly && WingWindowLayout.of(context).supportsInspector) {
      if (_wideDetailKey == 'behavior' &&
          _behaviorSubKey == subKey &&
          _behaviorInitialField == initialField &&
          _widePaneProfileName == profile.name) {
        return;
      }
      if (!await _confirmWidePaneLeave() || !mounted) return;
      setState(() {
        _wideDetailKey = 'behavior';
        _behaviorSubKey = subKey;
        _behaviorInitialField = initialField;
        _widePaneProfileName = profile.name;
        _widePaneRevision =
            widget.adminProfileNavigation?.revision ?? _widePaneRevision;
        _guideOverrideKey = null;
      });
      return;
    }
    await adminPushProfile(
      context,
      profile,
      (context, selected) => _buildBehaviorSubSectionEditor(
        selected,
        subKey,
        initialField: initialField,
      ),
    );
  }

  Widget _buildBehaviorSubSectionEditor(
    ProfileAdministration profile,
    String subKey, {
    String? initialField,
  }) => switch (subKey) {
    'execution' => AdminSettingsPage(
      profile: profile,
      title: 'Execution',
      fields: executionFields,
      initialField: initialField,
    ),
    'approval' => AdminSettingsPage(
      profile: profile,
      title: 'Approval policy',
      fields: approvalFields,
      initialField: initialField,
    ),
    'compression' => AdminSettingsPage(
      profile: profile,
      title: 'Compression',
      fields: compressionFields,
      initialField: initialField,
    ),
    'reach' => AdminSettingsPage(
      profile: profile,
      title: 'Reach and recovery',
      fields: reachFields,
      initialField: initialField,
    ),
    'voice' => profileVoicePage(profile, device: AndroidVoice.instance),
    _ => AdminSettingsPage(
      profile: profile,
      title: 'Execution',
      fields: executionFields,
      initialField: initialField,
    ),
  };

  Widget _buildWideBehaviorSubmenu(
    BuildContext context,
    ProfileAdministration profile,
  ) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const items = <({String key, String title, String subtitle, IconData icon})>[
      (
        key: 'execution',
        title: 'Execution',
        subtitle: 'Agent and subagent limits',
        icon: Icons.rule,
      ),
      (
        key: 'approval',
        title: 'Approval policy',
        subtitle: 'Approvals and command allowlist',
        icon: Icons.shield_outlined,
      ),
      (
        key: 'compression',
        title: 'Compression',
        subtitle: 'Context thresholds and protected messages',
        icon: Icons.compress,
      ),
      (
        key: 'reach',
        title: 'Reach and recovery',
        subtitle: 'Private URLs, redaction and checkpoints',
        icon: Icons.restore,
      ),
      (
        key: 'voice',
        title: 'Voice',
        subtitle: 'Backend speech defaults',
        icon: Icons.mic_none,
      ),
    ];

    return SizedBox(
      key: const ValueKey('admin-wide-behavior-submenu'),
      width: 288,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.surface,
          border: BorderDirectional(
            end: BorderSide(color: tokens.border),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DesktopPaneHeader(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              backgroundColor: tokens.raised,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Behavior',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: tokens.onSurface,
                      ),
                    ),
                  ),
                  Text(
                    profile.name,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                      color: tokens.muted,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(10),
                children: [
                  for (final item in items) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Material(
                        color: _behaviorSubKey == item.key
                            ? scheme.primaryContainer.withValues(alpha: 0.45)
                            : Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: WingRadius.control,
                          side: _behaviorSubKey == item.key
                              ? BorderSide(
                                  color: tokens.accent.withValues(alpha: 0.55),
                                )
                              : BorderSide.none,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: StudioButtonPress(
                          child: InkWell(
                            key: ValueKey('admin-behavior-sub-${item.key}'),
                            onTap: () => unawaited(() async {
                              if (_behaviorSubKey == item.key &&
                                  _behaviorInitialField == null) {
                                return;
                              }
                              if (!await _confirmWidePaneLeave() || !mounted) {
                                return;
                              }
                              setState(() {
                                _behaviorSubKey = item.key;
                                _behaviorInitialField = null;
                                _guideOverrideKey = null;
                              });
                            }()),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    item.icon,
                                    size: 20,
                                    color: _behaviorSubKey == item.key
                                        ? tokens.accent
                                        : tokens.muted,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: tokens.onSurface,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          item.subtitle,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: tokens.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right,
                                    size: 18,
                                    color: _behaviorSubKey == item.key
                                        ? tokens.accent
                                        : tokens.muted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _selector({bool manage = false}) {
    final profiles = _healthOnly
        ? (_controller.discovery?.profiles ?? const <HermesProfile>[])
        : widget.availableProfiles;
    final name = _profile?.name;
    final colors = Theme.of(context).colorScheme;
    final manageAction = manage
        ? Tooltip(
            message: 'Manage profiles',
            child: StudioButtonPress(
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 36),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  visualDensity: VisualDensity.standard,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  foregroundColor: colors.onSurfaceVariant,
                  backgroundColor: colors.surfaceContainerLow,
                  side: BorderSide(color: colors.outlineVariant),
                  shape: RoundedRectangleBorder(
                    borderRadius: WingRadius.control,
                  ),
                ),
                onPressed: _manageProfiles,
                child: const Icon(Icons.manage_accounts_outlined),
              ),
            ),
          )
        : null;
    final selector = profiles.isEmpty
        ? const AdminNotice(
            'No available profiles. Runtime health remains accessible.',
          )
        : ProfileSelector(
            profiles: profiles,
            createColors: _controller.createProfileColors,
            selectedProfile: name,
            padding: EdgeInsets.zero,
            trailing: manageAction,
            onSelected: (choice) {
              final select = widget.onSelectProfile;
              if (select != null) {
                unawaited(select(choice, anchor: context));
              }
            },
          );
    if (!manage || profiles.isNotEmpty) return selector;
    return Row(
      children: [
        Expanded(child: selector),
        manageAction!,
      ],
    );
  }

  Future<void> _identity(ProfileAdministration profile) async {
    final controller = _controller;
    final changed =
        await adminPushProfile<bool>(
          context,
          profile,
          (context, selected) => AdminIdentityPage(
            createSession: () => ProfileIdentityEditSession(selected),
          ),
        ) ??
        false;
    if (changed && mounted && identical(controller, _controller)) {
      await controller.refresh();
    }
  }

  Future<void> _settings(
    ProfileAdministration p,
    String title,
    List<AdminField> fields, {
    String? initialField,
  }) => adminPushProfile(
    context,
    p,
    (context, profile) => AdminSettingsPage(
      profile: profile,
      title: title,
      fields: fields,
      initialField: initialField,
    ),
  );

  Widget _appConnectionsPage(
    ProfileAdministration profile, {
    AppConnectionsFilter initialFilter = AppConnectionsFilter.all,
  }) => profileConnectionsPage(
    profile,
    initialFilter: initialFilter,
    onOpenDraft: _parent.onOpenConnectionDraft == null
        ? null
        : (prompt) => _parent.onOpenConnectionDraft!(profile.scope, prompt),
    wrapNavigation: _pushWithGuide,
    authHealthStore: _controller.providerAuthHealth,
  );

  Widget _menu(String title, String scope, List<Widget> rows) => AdminPage(
    title: title,
    scope: scope,
    child: ListView(
      padding: const EdgeInsets.all(16),
      children: [AdminGroup(children: rows)],
    ),
  );

  List<_Destination> _destinations(ProfileAdministration? p) => [
    _Destination(
      'Profile',
      'Connections',
      'Providers, keys, apps, MCP and messaging',
      Icons.hub_outlined,
      p == null
          ? null
          : () => _openAdminSection(
              p,
              'access',
              (context, profile) => _appConnectionsPage(profile),
            ),
      overviewDestination: ProfileOverviewDestination.access,
    ),
    _Destination(
      'Profile',
      'Models and reasoning',
      'Model, reasoning, helper models and fallbacks',
      Icons.tune,
      p == null
          ? null
          : () => _openAdminSection(
              p,
              'models',
              (context, profile) => AdminDefaultsPage(profile: profile),
            ),
      overviewDestination: ProfileOverviewDestination.models,
    ),
    _Destination(
      'Profile',
      'Identity',
      'Description and SOUL',
      Icons.person_outline,
      p == null
          ? null
          : () => !_healthOnly &&
                    WingWindowLayout.of(context).supportsInspector
                ? _openAdminSection(
                    p,
                    'identity',
                    (context, profile) => AdminIdentityPage(
                      createSession: () => ProfileIdentityEditSession(profile),
                    ),
                  )
                : _identity(p),
      overviewDestination: ProfileOverviewDestination.identity,
    ),
    _Destination(
      'Profile',
      'Conversation styles',
      'Built-in and custom profile styles',
      Icons.auto_awesome_outlined,
      p == null
          ? null
          : () => _openAdminSection(
              p,
              'styles',
              (context, profile) => AdminPersonalitiesPage(profile: profile),
            ),
      overviewDestination: null,
    ),
    _Destination(
      'Profile',
      'Memory',
      'Layers, provider settings and retained memories',
      Icons.bookmark_border,
      p == null
          ? null
          : () => _openAdminSection(
              p,
              'memory',
              (context, profile) => AdminMemoryPage(profile: profile),
            ),
      overviewDestination: ProfileOverviewDestination.memory,
    ),
    _Destination(
      'Profile',
      'Skills and tools',
      'Instructions, toolsets and setup',
      Icons.build_outlined,
      p == null
          ? null
          : () {
              final root = ModalRoute.of(context);
              final navigator = Navigator.of(context);
              return _openAdminSection(
                p,
                'skills',
                (context, profile) => profileCapabilitiesPage(
                  context,
                  profile,
                  openCardsChat: _parent.openCardsChat,
                  onRunPluginCommand: _parent.onRunPluginCommand == null
                      ? null
                      : (owner, prompt) {
                          _parent.onRunPluginCommand!(owner, prompt);
                          if (navigator.mounted) {
                            navigator.popUntil((route) => route == root);
                          }
                        },
                ),
              );
            },
      overviewDestination: ProfileOverviewDestination.skills,
    ),
    _Destination(
      'Profile',
      'Agent plugins',
      'Installed plugins, Market and Git URL',
      Icons.extension_outlined,
      p == null
          ? null
          : () {
              final root = ModalRoute.of(context);
              final navigator = Navigator.of(context);
              return _openAdminSection(
                p,
                'plugins',
                (context, profile) => AdminPluginsPage(
                  createSession: () => ProfilePluginsSession(profile),
                  openCardsChat: _parent.openCardsChat,
                  onRunPluginCommand: _parent.onRunPluginCommand == null
                      ? null
                      : (owner, prompt) {
                          _parent.onRunPluginCommand!(owner, prompt);
                          if (navigator.mounted) {
                            navigator.popUntil((route) => route == root);
                          }
                        },
                ),
              );
            },
      overviewDestination: ProfileOverviewDestination.plugins,
    ),
    _Destination(
      'Profile',
      'Scheduled tasks',
      'Schedules, runs and results',
      Icons.event_repeat_outlined,
      p == null
          ? null
          : () {
              final root = ModalRoute.of(context);
              final navigator = Navigator.of(context);
              return _openAdminSection(
                p,
                'scheduled-tasks',
                (context, profile) => AdminScheduledTasksPage(
                  profile: profile,
                  onInvestigate: _parent.onInvestigate == null
                      ? null
                      : (request) {
                          _parent.onInvestigate!(request);
                          if (navigator.mounted) {
                            navigator.popUntil((route) => route == root);
                          }
                        },
                  acquireController: () => ScheduledTasksController.acquire(
                    profile,
                    _controller.preferences,
                  ),
                  onOpenSession: (key) async {
                    await _parent.onOpenSession(key);
                    if (navigator.mounted) {
                      navigator.popUntil((route) => route == root);
                    }
                  },
                ),
              );
            },
      overviewDestination: null,
    ),
    _Destination(
      'Profile',
      'Behavior',
      'Execution, approval policy, compression and voice',
      Icons.settings_outlined,
      p == null
          ? null
          : () => _openAdminSection(
              p,
              'behavior',
              (context, profile) => _menu('Behavior', profile.label, [
                AdminRow(
                  title: 'Execution',
                  subtitle: 'Agent and subagent limits',
                  icon: Icons.rule,
                  onTap: () => _settings(profile, 'Execution', executionFields),
                ),
                AdminRow(
                  title: 'Approval policy',
                  subtitle: 'Approvals and command allowlist',
                  icon: Icons.shield_outlined,
                  onTap: () =>
                      _settings(profile, 'Approval policy', approvalFields),
                ),
                AdminRow(
                  title: 'Compression',
                  subtitle: 'Context thresholds and protected messages',
                  icon: Icons.compress,
                  onTap: () =>
                      _settings(profile, 'Compression', compressionFields),
                ),
                AdminRow(
                  title: 'Reach and recovery',
                  subtitle: 'Private URLs, redaction and checkpoints',
                  icon: Icons.restore,
                  onTap: () =>
                      _settings(profile, 'Reach and recovery', reachFields),
                ),
                AdminRow(
                  title: 'Voice',
                  subtitle: 'Backend speech defaults',
                  icon: Icons.mic_none,
                  onTap: () => adminPushProfile(
                    context,
                    profile,
                    (context, profile) => profileVoicePage(
                      profile,
                      device: AndroidVoice.instance,
                    ),
                  ),
                ),
              ]),
            ),
      overviewDestination: ProfileOverviewDestination.behavior,
    ),
  ];

  List<_Destination> _searchDestinations(ProfileAdministration? p) => [
    ..._destinations(p),
    for (final group in <String, List<AdminField>>{
      'Memory settings': memoryFields,
      'Execution': executionFields,
      'Approval policy': approvalFields,
      'Compression': compressionFields,
      'Reach and recovery': reachFields,
    }.entries)
      for (final field in group.value)
        _Destination(
          'Profile',
          field.label,
          group.key,
          Icons.tune,
          p == null
              ? null
              : () {
                  final behaviorKey = switch (group.key) {
                    'Execution' => 'execution',
                    'Approval policy' => 'approval',
                    'Compression' => 'compression',
                    'Reach and recovery' => 'reach',
                    _ => null,
                  };
                  if (behaviorKey != null) {
                    return _openBehaviorSubSection(
                      p,
                      behaviorKey,
                      initialField: field.key,
                    );
                  }
                  if (!_healthOnly &&
                      WingWindowLayout.of(context).supportsInspector) {
                    return _openAdminSection(
                      p,
                      'memory',
                      (context, profile) => AdminSettingsPage(
                        profile: profile,
                        title: group.key,
                        fields: group.value,
                        initialField: field.key,
                      ),
                    );
                  }
                  return _settings(
                    p,
                    group.key,
                    group.value,
                    initialField: field.key,
                  );
                },
          overviewDestination: ProfileOverviewDestination.behavior,
        ),
    _Destination(
      'Profile',
      'Helper models',
      'Auxiliary assignments and reset',
      Icons.auto_awesome_outlined,
      p == null
          ? null
          : () => !_healthOnly &&
                    WingWindowLayout.of(context).supportsInspector
                ? _openAdminSection(
                    p,
                    'helper-models',
                    (context, profile) => AdminDefaultsPage(profile: profile),
                  )
                : adminPushProfile(
                    context,
                    p,
                    (context, profile) => AdminDefaultsPage(profile: profile),
                  ),
      overviewDestination: ProfileOverviewDestination.models,
    ),
    _Destination(
      'Profile',
      'Skill Hub',
      'Install, uninstall and update skills',
      Icons.download_outlined,
      p == null
          ? null
          : () => !_healthOnly &&
                    WingWindowLayout.of(context).supportsInspector
                ? _openAdminSection(
                    p,
                    'skills',
                    (context, profile) => AdminSkillHubPage(
                      createSession: () => ProfileSkillsSession.hub(profile),
                    ),
                  )
                : adminPushProfile(
                    context,
                    p,
                    (context, profile) => AdminSkillHubPage(
                      createSession: () => ProfileSkillsSession.hub(profile),
                    ),
                  ),
      overviewDestination: ProfileOverviewDestination.skillHub,
    ),
    _Destination(
      'Profile',
      'MCP connectors',
      'Authentication and tool inventory',
      Icons.link,
      p == null
          ? null
          : () => !_healthOnly &&
                    WingWindowLayout.of(context).supportsInspector
                ? _openAdminSection(
                    p,
                    'connectors',
                    (context, profile) => profileConnectorsPage(profile),
                  )
                : adminPushProfile(
                    context,
                    p,
                    (context, profile) => profileConnectorsPage(profile),
                  ),
      overviewDestination: ProfileOverviewDestination.connectors,
    ),
    _Destination(
      'Profile',
      'Providers & keys',
      'OAuth sign-ins, service keys and credential key pool',
      Icons.key_outlined,
      p == null
          ? null
          : () => _openAdminSection(
              p,
              'providers',
              (context, profile) => _appConnectionsPage(
                profile,
                initialFilter: AppConnectionsFilter.providers,
              ),
            ),
      overviewDestination: ProfileOverviewDestination.access,
    ),
    _Destination(
      'Profile',
      'Messaging & pairing',
      'Telegram, Discord, chat channels and DM pairing access',
      Icons.send_outlined,
      p == null
          ? null
          : () => _openAdminSection(
              p,
              'messaging',
              (context, profile) => _appConnectionsPage(
                profile,
                initialFilter: AppConnectionsFilter.messaging,
              ),
            ),
      overviewDestination: ProfileOverviewDestination.access,
    ),
    _Destination(
      'Analytics',
      'Analytics',
      'Usage, tokens and cost by day and model',
      Icons.bar_chart,
      p == null
          ? null
          : () => adminPushProfile(
              context,
              p,
              (context, profile) => AnalyticsPage(profile: profile),
            ),
      overviewDestination: null,
    ),
    _Destination(
      'Runtime health',
      'Logs',
      'Errors, severity and search',
      Icons.subject,
      () {
        final server = _server;
        return adminPush(
          context,
          (context) => AdminLogsPage(
            createSession: () => AdministrationLogsSession(server),
          ),
        );
      },
      overviewDestination: null,
    ),
  ];

  Widget _searchField() => viewportSelection(
    TextField(
      controller: _searchInput,
      decoration: InputDecoration(
        hintText: MediaQuery.textScalerOf(context).scale(16) >= 24
            ? 'Search'
            : 'Search settings',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _search.isEmpty
            ? null
            : StudioButtonPress(
                child: IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _searchInput.clear();
                    setState(() => _search = '');
                    FocusScope.of(context).unfocus();
                  },
                ),
              ),
      ),
      onChanged: (value) => setState(() => _search = value),
      selectionWidthStyle: .tight,
    ),
  );

  Widget? _searchResults(ProfileAdministration? profile) {
    if (_search.isEmpty) return null;
    final matches = _searchDestinations(
      profile,
    ).where((d) => d.matches(_search)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (matches.isEmpty)
          const AdminNotice(
            'No matching settings. Try a feature name such as memory or providers.',
          ),
        for (final destination in matches)
          AdminRow(
            title: destination.title,
            subtitle:
                '${destination.path}\n${destination.tab.startsWith('Profile') ? '${_server.connectionLabel} / ${profile?.name ?? 'Select a profile'}' : _server.connectionLabel}',
            icon: destination.icon,
            onTap: destination.open == null
                ? null
                : () => _openDestination(destination),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_healthOnly) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          _controller,
          _healthSession.health,
          _healthSession,
        ]),
        builder: (context, _) => AdminHealthContent(
          health: _healthSession.health,
          hostResources: _controller.hostResources(
            repository: _parent.repository,
          ),
          operatorTools: _operatorTools,
          persistenceError: _healthSession.persistenceError,
          profile: _profile,
          chatController: _controller,
          onOpenSession: (key) async {
            final root = ModalRoute.of(context);
            final navigator = Navigator.of(context);
            await _parent.onOpenSession(key);
            if (navigator.mounted) {
              navigator.popUntil((route) => route == root);
            }
          },
          onCheckProfile: _checkingProfile || _controller.switching
              ? null
              : _refreshHealthProfile,
          checkingProfile: _checkingProfile,
          profileCheckedAt: _healthSession.checkedAt(_profile?.name),
          accessChecks: _checksForCurrentProfile,
          onReviewAccess: _reviewAccessCommand(),
          onConnections: _parent.onConnections,
          onRefresh: _refresh,
          onOpenDestination: (title) async {
            final destination = _destinations(
              _profile,
            ).where((d) => d.title == title).firstOrNull;
            if (destination?.open != null) {
              await _openDestination(destination!);
            }
          },
        ),
      );
    }
    final profile = _profile;
    final widePaneProfile = profile == null
        ? null
        : (_widePaneProfileName != null &&
              widget.availableProfiles.any(
                (item) => item.name == _widePaneProfileName,
              ))
        ? _server.profile(_widePaneProfileName!)
        : profile;
    final windowLayout = WingWindowLayout.of(context);
    final tokens = WingTokens.of(context);
    if (profile != null && _overviewSession?.scope != profile.scope) {
      _selectOverviewProfile();
    }
    final overviewSession = _overviewSession;
    final overviewPane = profile == null || overviewSession == null
        ? ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _selector(manage: true),
              const SizedBox(height: 12),
              _searchField(),
              ?_searchResults(profile),
              if (_search.isEmpty)
                const AdminNotice(
                  'Choose an available profile to manage its settings. Health remains accessible.',
                ),
            ],
          )
        : AdminProfileOverview(
            key: ValueKey(profile.scope.storageNamespace),
            metadata:
                widget.availableProfiles
                    .where((item) => item.name == profile.name)
                    .firstOrNull ??
                _controller.discovery?.named(profile.name),
            session: overviewSession,
            selector: _selector(manage: true),
            search: _searchField(),
            searchResults: _searchResults(profile),
            destinations: {
              for (final d in _destinations(profile))
                ?d.overviewDestination: d.open,
            },
          );
    final supportsInspector = windowLayout.supportsInspector;
    final isWideBehavior = supportsInspector && _wideDetailKey == 'behavior';

    final scaffold = Scaffold(
      appBar: WingAppBar(
        context: context,
        leading: windowLayout.isTwoPane
            ? null
            : StudioButtonPress(
                child: IconButton(
                  tooltip: 'Open navigation menu',
                  icon: const Icon(Icons.menu),
                  onPressed: _parent.onOpenMenu,
                ),
              ),
        title: const Text('Administration'),
        contextRow: ServerConnectionLabel(
          label: _server.connectionLabel,
          suffix: profile?.name,
          style: Theme.of(context).textTheme.bodySmall,
          icon: _controller.connection.icon,
          status: _controller.connectionStatus,
        ),
        actions: [
          if (windowLayout.isTwoPane)
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Refresh administration',
                icon: const Icon(Icons.refresh),
                onPressed: _overviewSession?.refreshing == true
                    ? null
                    : _refresh,
              ),
            ),
          if (supportsInspector && profile != null)
            AdaptiveInspectorToggleButton(
              open: _guideOpen,
              onToggle: _toggleGuide,
              tooltip: _guideOpen ? 'Hide Hermes guide' : 'Show Hermes guide',
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: StudioLoadingRegion(
        available: profile != null,
        busy:
            _controller.switching ||
            (widget.adminProfileNavigation?.switching ?? false),
        label: 'Switching profile',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WorkspaceConnectionStatus(
              status: _controller.connectionStatus,
            ),
            if (_controller.error != null)
              ListTile(
                title: StudioError(_controller.error!),
                trailing: StudioButtonPress(
                  child: TextButton(
                    onPressed: _controller.resumeConnection,
                    child: const Text('Retry'),
                  ),
                ),
              ),
            Expanded(
              child: windowLayout.isTwoPane && profile != null
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          key: const ValueKey('admin-wide-master-column'),
                          width: supportsInspector
                              ? 264
                              : windowLayout.masterPaneWidth,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: BorderDirectional(
                                end: BorderSide(color: tokens.border),
                              ),
                            ),
                            child: overviewPane,
                          ),
                        ),
                        if (isWideBehavior) ...[
                          _buildWideBehaviorSubmenu(
                            context,
                            widePaneProfile ?? profile,
                          ),
                          Expanded(
                            child: ColoredBox(
                              key: const ValueKey('admin-wide-behavior-editor'),
                              color: tokens.surface,
                              child: Align(
                                alignment: Alignment.topCenter,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: windowLayout.maxReadingWidth,
                                  ),
                                  child: _WideAdminPaneNavigator(
                                    key: ValueKey((
                                      'admin-wide-behavior-editor',
                                      (widePaneProfile ?? profile)
                                          .scope
                                          .storageNamespace,
                                      _behaviorSubKey,
                                      _behaviorInitialField,
                                    )),
                                    navigation: widget.adminProfileNavigation!,
                                    builder: (_) =>
                                        _buildBehaviorSubSectionEditor(
                                          widePaneProfile ?? profile,
                                          _behaviorSubKey,
                                          initialField: _behaviorInitialField,
                                        ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ] else
                          Expanded(
                            child: _WideAdminPaneNavigator(
                              key: ValueKey((
                                'admin-wide-detail',
                                (widePaneProfile ?? profile)
                                    .scope
                                    .storageNamespace,
                                _wideDetailKey ?? 'models',
                              )),
                              navigation: widget.adminProfileNavigation!,
                              builder: (detailContext) =>
                                  (_wideDetailBuilder ??
                                  (ctx, p) => AdminDefaultsPage(profile: p))(
                                    detailContext,
                                    widePaneProfile ?? profile,
                                  ),
                            ),
                          ),
                        if (supportsInspector && _guideOpen)
                          AdminHermesGuidePane(
                            entry: adminHermesGuideFor(_activeGuideKey),
                            onClose: () => setState(() => _guideOpen = false),
                            onAskHermes: _parent.onOpenBotChat == null
                                ? null
                                : () => _parent.onOpenBotChat!(profile.name),
                          ),
                      ],
                    )
                  : overviewPane,
            ),
          ],
        ),
      ),
    );
    if (!supportsInspector) return scaffold;
    return AdaptiveInspectorShortcutScope(
      onToggle: _toggleGuide,
      child: Focus(autofocus: true, child: scaffold),
    );
  }
}

/// Nested wide-pane navigator that registers its routes with [navigation] so
/// dirty-editor leave guards and settings flushes protect wide-layout pane,
/// profile, and connection switches.
class _WideAdminPaneNavigator extends StatefulWidget {
  const _WideAdminPaneNavigator({
    super.key,
    required this.navigation,
    required this.builder,
  });

  final WorkspaceProfileNavigation navigation;
  final WidgetBuilder builder;

  @override
  State<_WideAdminPaneNavigator> createState() =>
      _WideAdminPaneNavigatorState();
}

class _WideAdminPaneNavigatorState extends State<_WideAdminPaneNavigator> {
  late final WorkspaceRouteObserver _observer = WorkspaceRouteObserver(
    widget.navigation,
  );

  @override
  void dispose() {
    _observer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Navigator(
    observers: [_observer],
    onGenerateRoute: (_) => MaterialPageRoute<void>(
      builder: (detailContext) => AdminRouteScopeProvider(
        scope: AdminRouteScope.followingProfile,
        child: widget.builder(detailContext),
      ),
    ),
  );
}

/// The dedicated Health destination keeps the same retained observations and
/// profile-scoped actions as Administration without nesting Health there.
class HermesHealthContent extends HermesAdministrationContent {
  const HermesHealthContent({
    super.key,
    required super.controller,
    required super.onOpenMenu,
    super.onConnections,
    super.repository,
    required super.onOpenSession,
    super.onInvestigate,
  }) : super(healthOnly: true);
}

class _Destination {
  final String tab, title, subtitle;
  final IconData icon;
  final FutureOr<void> Function()? open;
  final ProfileOverviewDestination? overviewDestination;
  const _Destination(
    this.tab,
    this.title,
    this.subtitle,
    this.icon,
    this.open, {
    required this.overviewDestination,
  });
  String get path {
    if (tab == 'Profile') {
      if (const {
        'Execution',
        'Approval policy',
        'Compression',
        'Reach and recovery',
      }.contains(subtitle)) {
        return 'Profile › Behavior › $subtitle';
      }
      if (subtitle == 'Memory settings') {
        return 'Profile › Memory › Memory settings';
      }
      return switch (title) {
        'Helper models' => 'Profile › Models and reasoning › Helper models',
        'Skill Hub' => 'Profile › Skills and tools › Skill Hub',
        'MCP connectors' => 'Profile › Connections › MCP connectors',
        _ => 'Profile › $title',
      };
    }
    if (tab == 'Analytics') return 'Usage › Selected profile';
    if (tab == 'Runtime health') return 'Health › Runtime › $title';
    return '$tab › $title';
  }

  bool matches(String query) {
    final vocabulary = switch (title) {
      'Connections' =>
        'access connectors providers API key credentials login sign-in account',
      'Agent plugins' =>
        'plugin plugins install market catalog git repository extension extensions wing companion',
      'Behavior' => 'timeout voice approvals compression limits',
      'Models and reasoning' => 'models intelligence reasoning speed',
      'Run time budget' || 'Subagent timeout' => 'timeout duration seconds',
      'Skill Hub' => 'install discover skills',
      'Scheduled tasks' => 'routines routine cron schedules automation',
      _ => '',
    };
    return '$title $subtitle $vocabulary'.toLowerCase().contains(
      query.trim().toLowerCase(),
    );
  }
}

/// Hosts a route-owned [ProfileArchiveSession] inside [AdminProfilesPage].
class _AdminProfileArchiveHost extends StatefulWidget {
  const _AdminProfileArchiveHost({required this.profile});
  final ProfileAdministration profile;

  @override
  State<_AdminProfileArchiveHost> createState() =>
      _AdminProfileArchiveHostState();
}

class _AdminProfileArchiveHostState extends State<_AdminProfileArchiveHost> {
  late final ProfileArchiveSession _session = ProfileArchiveSession.live(
    widget.profile,
  );

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AdminProfileArchiveSection(session: _session);
}

/// Shared composition for the profile menu and alert recovery.
Widget profileCapabilitiesPage(
  BuildContext context,
  ProfileAdministration profile, {
  ValueChanged<WingCardsChatRequest>? openCardsChat,
  void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand,
}) => ProfileCapabilitiesScreen(
  createSession: () => ProfileCapabilitiesSession(
    profile.gateway,
    onToolsChanged: () => profile.server.notifyProfileMutation(
      profile.name,
      const {ProfileHealthMutation.toolSetup},
    ),
  ),
  connectionLabel: profile.server.connectionLabel,
  onConnectedApps: () => adminPushProfile(
    context,
    profile,
    (_, profile) => profileHostedAppsPage(profile),
  ),
  onMcpConnectors: () => adminPushProfile(
    context,
    profile,
    (_, profile) => profileConnectorsPage(profile),
  ),
  onToolSetup: (name) => adminPushProfile(
    context,
    profile,
    (context, profile) => name == 'tts'
        ? profileSpeechSynthesisPage(profile, device: AndroidVoice.instance)
        : AdminToolSetupPage(
            createSession: () => ProfileToolSetupSession(profile, tool: name),
            onCredential: (context, field) => adminPushProfile(
              context,
              profile,
              (context, profile) =>
                  AdminSecretPage(profile: profile, name: field.key),
            ),
          ),
  ),
  onLibrary: () => adminPushProfile(
    context,
    profile,
    (context, profile) => AdminSkillLibraryPage(
      createSession: () => ProfileSkillsSession.library(profile),
    ),
  ),
  onHub: () => adminPushProfile(
    context,
    profile,
    (context, profile) => AdminSkillHubPage(
      createSession: () => ProfileSkillsSession.hub(profile),
    ),
  ),
  onPlugins: () => adminPushProfile(
    context,
    profile,
    (context, profile) => AdminPluginsPage(
      createSession: () => ProfilePluginsSession(profile),
      openCardsChat: openCardsChat,
      onRunPluginCommand: onRunPluginCommand,
    ),
  ),
);
