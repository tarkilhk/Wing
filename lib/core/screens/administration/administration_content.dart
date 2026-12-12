import '../../widgets/adaptive_inspector_pane.dart';
import '../../widgets/admin_hermes_guide_pane.dart';
import '../../models/admin_hermes_guide.dart';
import '../../widgets/selection_viewport.dart';
import '../../models/hermes_profile.dart';
import '../../models/scheduled_task.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../../widgets/wing_app_bar.dart';
import '../../services/administration_logs_session.dart';
import '../../services/operator_tools_session.dart';
import '../../theme/wing_window_class.dart';
import 'admin_operator_panels.dart';
import 'admin_plugins_page.dart';
import 'admin_app_connections_page.dart';
import 'admin_messaging_platform_page.dart';
import 'admin_personalities_page.dart';
import '../../models/app_connections.dart';
import '../../services/app_connections_session.dart';
import '../../services/profile_plugins_session.dart';
import '../../services/profile_skills_session.dart';
import '../../services/profile_tool_setup_session.dart';
import 'admin_provider_credentials.dart';
import '../../services/profile_capabilities_session.dart';
import '../../models/profile_session_key.dart';
import 'package:wing/core/models/settings_edit.dart';
import 'dart:async';
import '../analytics_content.dart';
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
import '../../services/profile_workspace_controller.dart';
import '../../services/profiles_management_session.dart';
import '../../services/profile_identity_edit_session.dart';
import 'admin_identity_page.dart';
import 'admin_profiles_page.dart';
import '../profile_capabilities_screen.dart';
import 'admin_widgets.dart';
import 'admin_settings_page.dart';
import 'admin_memory_page.dart';
import 'admin_providers_page.dart';
import 'admin_health_page.dart';
import 'admin_defaults_page.dart';
import 'admin_connector_routes.dart';
import 'admin_tool_setup_page.dart';
import 'admin_voice_routes.dart';
import '../../services/android_voice.dart';
import 'admin_skills_page.dart';
import 'admin_hosted_connector_accounts_page.dart';
import 'admin_logs_page.dart';
import '../../models/wing_plugin.dart';
import '../../services/wing_plugin_session.dart';
import '../../widgets/wing_plugin_page.dart';
import 'admin_scheduled_tasks_page.dart';

class HermesAdministrationContent extends StatefulWidget {
  final ProfileWorkspaceController controller;
  final VoidCallback onOpenMenu;
  final VoidCallback? onConnections;
  final AdministrationRepository? repository;
  final Future<void> Function(ProfileSessionKey) onOpenSession;
  final ValueChanged<ScheduledTaskInvestigationRequest>? onInvestigate;
  final ValueChanged<String>? onOpenBotChat;
  final ValueChanged<String>? onOpenRoutines;
  final ValueChanged<String>? onOpenLibrary;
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
    required this.onOpenSession,
    this.onInvestigate,
    this.onOpenBotChat,
    this.onOpenRoutines,
    this.onOpenLibrary,
    this.openCardsChat,
    this.onRunPluginCommand,
    this.onOpenConnectionDraft,
    this.healthOnly = false,
  });
  @override
  State<HermesAdministrationContent> createState() =>
      _HermesAdministrationContentState();
}

class _HermesAdministrationContentState
    extends State<HermesAdministrationContent> {
  late final _healthSession = widget.controller.healthSession(
    repository: widget.repository,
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
    if (widget.healthOnly) return;
    final profile = _profile;
    if (_overviewSession?.scope == profile?.scope) return;
    _overviewSession?.removeListener(_overviewChanged);
    _overviewSession?.dispose();
    _overviewSession = profile == null
        ? null
        : ProfileOverviewSession(
            profile,
            widget.controller.preferences,
            refreshWorkspace: widget.controller.refresh,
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
    if (!widget.healthOnly && session != null && overviewDestination != null) {
      await session.review(overviewDestination, openEditor);
    } else {
      await openEditor();
      if (mounted && widget.healthOnly) await _refreshHealthProfile();
    }
  }

  void _selectHealthProfile() {
    if (!widget.healthOnly) return;
    _healthSession.select(
      _profile == null ? null : widget.controller.current?.gateway,
      checkConfiguration: true,
    );
  }

  Future<void> _refreshHealthProfile() {
    final workspace = widget.controller.current;
    return workspace == null
        ? Future.value()
        : _healthSession.refresh(workspace.gateway, checkConfiguration: true);
  }

  Future<void> _checkProfile() => _refreshHealthProfile();

  Future<void> Function(
    Future<void> Function(ProfileAdministration profile) openEditor,
  )?
  _reviewAccessCommand() {
    final workspace = widget.controller.current;
    if (workspace == null || workspace.scope != _profile?.scope) return null;
    return (openEditor) =>
        _healthSession.reviewAccess(workspace.gateway, openEditor);
  }

  @override
  void initState() {
    super.initState();
    if (widget.healthOnly) {
      _healthProfileName = _profile?.name;
      _operatorTools = HealthOperatorToolsSession(_server);
    }
    widget.controller.addListener(_workspaceChanged);
    _selectHealthProfile();
    _selectOverviewProfile();
    if (widget.healthOnly) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_healthSession.health.refreshDiagnostics());
          unawaited(_operatorTools?.refresh());
        }
      });
    }
  }

  void _workspaceChanged() {
    if (!mounted) return;
    final name = _profile?.name;
    if (widget.healthOnly && name != _healthProfileName) {
      _healthProfileName = name;
      _selectHealthProfile();
    }
    _selectOverviewProfile();
    _guideOverrideKey = null;
    _behaviorInitialField = null;
    setState(() {});
  }

  ProfileDiagnosticsController? _checksForCurrentProfile() {
    final workspace = widget.controller.current;
    if (workspace == null || workspace.scope != _profile?.scope) return null;
    return _healthSession.checksFor(workspace.gateway);
  }

  Future<void> _refresh() async {
    if (!widget.healthOnly) {
      final session = _overviewSession;
      if (session != null) {
        await session.refresh();
        if (mounted && identical(session, _overviewSession)) {
          if (session.refreshError case final error?) {
            showStudioError(context, error);
          }
        }
      } else {
        await widget.controller.refresh();
      }
      return;
    }
    if (_refreshingHealth) return;
    setState(() => _refreshingHealth = true);
    try {
      await Future.wait([
        widget.controller.refresh(),
        _refreshHealthProfile(),
        widget.controller
            .hostResources(repository: widget.repository)
            .refresh(),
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
    widget.controller.removeListener(_workspaceChanged);
    _overviewSession?.removeListener(_overviewChanged);
    _overviewSession?.dispose();
    _operatorTools?.dispose();
    _searchInput.dispose();
    super.dispose();
  }

  ProfileAdministration? get _profile {
    final name = widget.controller.current?.scope.profileName;
    if (name == null || widget.controller.discovery?.named(name) == null) {
      return null;
    }
    return _server.profile(name);
  }

  Future<void> _manageProfiles() async {
    final controller = widget.controller;
    final archiveProfile = _profile ?? _server.profile('default');
    await adminPush(
      context,
      (context) => AdminProfilesPage(
        createSession: () => ProfilesManagementSession(
          server: _server,
          openProfile: controller.switchProfile,
        ),
        footer: _AdminProfileArchiveHost(profile: archiveProfile),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openAdminSection(
    ProfileAdministration profile,
    String key,
    Widget Function(BuildContext, ProfileAdministration) builder,
  ) {
    if (!widget.healthOnly && WingWindowLayout.of(context).isTwoPane) {
      setState(() {
        _wideDetailKey = key;
        _wideDetailBuilder = builder;
        _guideOverrideKey = null;
        if (key != 'behavior') _behaviorInitialField = null;
      });
      return Future.value();
    }
    return adminPushProfile(context, profile, builder);
  }

  Future<void> _openBehaviorSubSection(
    ProfileAdministration profile,
    String subKey, {
    String? initialField,
  }) {
    if (!widget.healthOnly && WingWindowLayout.of(context).supportsInspector) {
      setState(() {
        _wideDetailKey = 'behavior';
        _behaviorSubKey = subKey;
        _behaviorInitialField = initialField;
        _guideOverrideKey = null;
      });
      return Future.value();
    }
    return switch (subKey) {
      'execution' => _settings(
        profile,
        'Execution',
        executionFields,
        initialField: initialField,
      ),
      'approval' => _settings(
        profile,
        'Approval policy',
        approvalFields,
        initialField: initialField,
      ),
      'compression' => _settings(
        profile,
        'Compression',
        compressionFields,
        initialField: initialField,
      ),
      'reach' => _settings(
        profile,
        'Reach and recovery',
        reachFields,
        initialField: initialField,
      ),
      'voice' => adminPushProfile(
        context,
        profile,
        (context, profile) =>
            profileVoicePage(profile, device: AndroidVoice.instance),
      ),
      _ => _settings(
        profile,
        'Execution',
        executionFields,
        initialField: initialField,
      ),
    };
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
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: tokens.raised,
                border: Border(
                  bottom: BorderSide(
                    color: tokens.border.withValues(alpha: 0.65),
                  ),
                ),
              ),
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
                            onTap: () => setState(() {
                              _behaviorSubKey = item.key;
                              _behaviorInitialField = null;
                              _guideOverrideKey = null;
                            }),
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
                                            color: _behaviorSubKey == item.key
                                                ? tokens.onSurface
                                                : tokens.onSurface,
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
    final profiles = widget.controller.discovery?.profiles ?? [];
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
            createColors: widget.controller.createProfileColors,
            selectedProfile: name,
            padding: EdgeInsets.zero,
            trailing: manageAction,
            onSelected: widget.controller.switching
                ? null
                : (choice) async {
                    await widget.controller.switchProfile(choice);
                    if (mounted) setState(() {});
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
    final controller = widget.controller;
    final changed = await showAdminIdentityEditor(
      context,
      createSession: () => ProfileIdentityEditSession(profile),
    );
    if (changed &&
        mounted &&
        identical(controller, widget.controller) &&
        _profile?.scope == profile.scope) {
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
  }) => AdminAppConnectionsPage(
    key: ValueKey(profile.scope),
    onOpenDraft: widget.onOpenConnectionDraft == null
        ? null
        : (prompt) => widget.onOpenConnectionDraft!(profile.scope, prompt),
    createSession: () =>
        AppConnectionsSession(profile, initialFilter: initialFilter),
    createPairingSession: () => MessagingPairingSession(profile),
    onOpenProvider: (context, providerId) => _pushWithGuide(
      'providers',
      () => adminPushProfile(
        context,
        profile,
        (_, profile) => AdminProvidersPage(profile: profile),
      ),
    ),
    onOpenHostedApp: (context, connectorSlug) => _pushWithGuide(
      'access',
      () => adminPushProfile(
        context,
        profile,
        (_, profile) => AdminHostedConnectorAccountsPage(
          profile: profile,
          focusedSlug: connectorSlug,
        ),
      ),
    ),
    onOpenMcpServer: (context, serverName, pluginName) => _pushWithGuide(
      'connectors',
      () => adminPushProfile(
        context,
        profile,
        (_, profile) => profileConnectorIssuePage(
          profile,
          serverName,
          plugin: pluginName,
        ),
      ),
    ),
    onOpenMessagingPlatform: (context, session, platformId) => _pushWithGuide(
      'messaging',
      () => adminPush(
        context,
        (_) => AdminMessagingPlatformPage(
          session: session,
          platformId: platformId,
        ),
      ),
    ),
    onOpenAllProviders: (context) => _pushWithGuide(
      'providers',
      () => adminPushProfile(
        context,
        profile,
        (_, profile) => AdminProvidersPage(profile: profile),
      ),
    ),
    onOpenAllMcp: (context) => _pushWithGuide(
      'connectors',
      () => adminPushProfile(
        context,
        profile,
        (_, profile) => profileConnectorsPage(profile),
      ),
    ),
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
          : () => !widget.healthOnly &&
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
          : () => _openAdminSection(
              p,
              'skills',
              (context, profile) {
                final root = ModalRoute.of(context);
                final navigator = Navigator.of(context);
                return profileCapabilitiesPage(
                  context,
                  profile,
                  openCardsChat: widget.openCardsChat,
                  onRunPluginCommand: widget.onRunPluginCommand == null
                      ? null
                      : (owner, prompt) {
                          widget.onRunPluginCommand!(owner, prompt);
                          if (navigator.mounted) {
                            navigator.popUntil((route) => route == root);
                          }
                        },
                );
              },
            ),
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
                  onOpenWingCompanion: () => unawaited(
                    adminPush(
                      context,
                      (_) => WingPluginManagerPage(
                        createSession: () => WingPluginSession(profile.server),
                        openCardsChat: widget.openCardsChat,
                      ),
                    ),
                  ),
                  onRunTerminalAction: widget.onRunPluginCommand == null
                      ? null
                      : (action) {
                          widget.onRunPluginCommand!(
                            profile.scope,
                            action.promptForProfile(profile.name),
                          );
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
                  onInvestigate: widget.onInvestigate == null
                      ? null
                      : (request) {
                          widget.onInvestigate!(request);
                          if (navigator.mounted) {
                            navigator.popUntil((route) => route == root);
                          }
                        },
                  acquireController: () => ScheduledTasksController.acquire(
                    profile,
                    widget.controller.preferences,
                  ),
                  onOpenSession: (key) async {
                    await widget.onOpenSession(key);
                    if (navigator.mounted) {
                      navigator.popUntil((route) => route == root);
                    }
                  },
                ),
              );
            },
      overviewDestination: ProfileOverviewDestination.scheduledTasks,
    ),
    _Destination(
      'Profile',
      'Access and connectors',
      'Providers, apps, MCP servers and messaging channels',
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
                  if (!widget.healthOnly &&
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
          : () => !widget.healthOnly &&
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
          : () => !widget.healthOnly &&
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
          : () => !widget.healthOnly &&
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
      'Connections',
      'Apps, providers and MCP in one view',
      Icons.hub_outlined,
      p == null
          ? null
          : () => _openAdminSection(
              p,
              'connections',
              (context, profile) => _appConnectionsPage(profile),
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
    if (widget.healthOnly) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          widget.controller,
          _healthSession.health,
          _healthSession,
        ]),
        builder: (context, _) => AdminHealthContent(
          health: _healthSession.health,
          hostResources: widget.controller.hostResources(
            repository: widget.repository,
          ),
          operatorTools: _operatorTools,
          persistenceError: _healthSession.persistenceError,
          profile: _profile,
          chatController: widget.controller,
          onOpenSession: (key) async {
            final root = ModalRoute.of(context);
            final navigator = Navigator.of(context);
            await widget.onOpenSession(key);
            if (navigator.mounted) {
              navigator.popUntil((route) => route == root);
            }
          },
          onCheckProfile: _checkingProfile || widget.controller.switching
              ? null
              : _checkProfile,
          checkingProfile: _checkingProfile,
          profileCheckedAt: _healthSession.checkedAt(_profile?.name),
          accessChecks: _checksForCurrentProfile,
          onReviewAccess: _reviewAccessCommand(),
          onConnections: widget.onConnections,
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
    final windowLayout = WingWindowLayout.of(context);
    final tokens = WingTokens.of(context);
    final overviewPane = profile == null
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
            metadata: widget.controller.discovery?.named(profile.name),
            session: _overviewSession!,
            selector: _selector(manage: true),
            search: _searchField(),
            searchResults: _searchResults(profile),
            destinations: {
              for (final d in _destinations(profile))
                ?d.overviewDestination: d.open,
            },
            onOpenBotChat: widget.onOpenBotChat == null
                ? null
                : () => widget.onOpenBotChat!(profile.name),
            onOpenRoutines: widget.onOpenRoutines == null
                ? null
                : () => widget.onOpenRoutines!(profile.name),
            onOpenLibrary: widget.onOpenLibrary == null
                ? null
                : () => widget.onOpenLibrary!(profile.name),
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
                  onPressed: widget.onOpenMenu,
                ),
              ),
        title: const Text('Administration'),
        contextRow: ServerConnectionLabel(
          label: _server.connectionLabel,
          suffix: profile?.name,
          style: Theme.of(context).textTheme.bodySmall,
          icon: widget.controller.connection.icon,
          status: widget.controller.connectionStatus,
        ),
        actions: [
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Refresh administration',
              icon: const Icon(Icons.refresh),
              onPressed:
                  _overviewSession?.refreshing == true ||
                      widget.controller.switching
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
        available: true,
        busy: widget.controller.switching,
        label: 'Switching profile',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WorkspaceConnectionStatus(
              status: widget.controller.connectionStatus,
            ),
            if (widget.controller.error != null)
              ListTile(
                title: StudioError(widget.controller.error!),
                trailing: StudioButtonPress(
                  child: TextButton(
                    onPressed: widget.controller.retry,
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
                          _buildWideBehaviorSubmenu(context, profile),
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
                                  child: Navigator(
                                    key: ValueKey((
                                      'admin-wide-behavior-editor',
                                      profile.scope.storageNamespace,
                                      _behaviorSubKey,
                                      _behaviorInitialField,
                                    )),
                                    onGenerateRoute: (_) =>
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              _buildBehaviorSubSectionEditor(
                                                profile,
                                                _behaviorSubKey,
                                                initialField:
                                                    _behaviorInitialField,
                                              ),
                                        ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ] else
                          Expanded(
                            child: Navigator(
                              key: ValueKey((
                                'admin-wide-detail',
                                profile.scope.storageNamespace,
                                _wideDetailKey ?? 'models',
                              )),
                              onGenerateRoute: (_) => MaterialPageRoute<void>(
                                builder: (detailContext) =>
                                    (_wideDetailBuilder ??
                                    (ctx, p) => AdminDefaultsPage(profile: p))(
                                      detailContext,
                                      profile,
                                    ),
                              ),
                            ),
                          ),
                        if (supportsInspector && _guideOpen)
                          AdminHermesGuidePane(
                            entry: adminHermesGuideFor(_activeGuideKey),
                            onClose: () => setState(() => _guideOpen = false),
                            onAskHermes: widget.onOpenBotChat == null
                                ? null
                                : () => widget.onOpenBotChat!(profile.name),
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
        'MCP connectors' => 'Profile › Access and connectors › MCP connectors',
        _ => 'Profile › $title',
      };
    }
    if (tab == 'Analytics') return 'Hermes analytics › Selected profile';
    if (tab == 'Runtime health') return 'Health › Runtime › $title';
    return '$tab › $title';
  }

  bool matches(String query) {
    final vocabulary = switch (title) {
      'Access and connectors' =>
        'providers API key credentials login sign-in account',
      'Agent plugins' =>
        'plugin plugins install market catalog git repository extension extensions wing companion',
      'Behavior' => 'timeout voice approvals compression limits',
      'Models and reasoning' => 'models intelligence reasoning speed',
      'Run time budget' || 'Subagent timeout' => 'timeout duration seconds',
      'Skill Hub' => 'install discover skills',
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
    (_, profile) => AdminHostedConnectorAccountsPage(profile: profile),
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
      onOpenWingCompanion: () => unawaited(
        adminPush(
          context,
          (_) => WingPluginManagerPage(
            createSession: () => WingPluginSession(profile.server),
            openCardsChat: openCardsChat,
          ),
        ),
      ),
      onRunTerminalAction: onRunPluginCommand == null
          ? null
          : (action) => onRunPluginCommand(
              profile.scope,
              action.promptForProfile(profile.name),
            ),
    ),
  ),
);
