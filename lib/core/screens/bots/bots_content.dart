import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/agent_marketplace.dart';
import '../../models/bots.dart';
import '../../models/hermes_profile.dart';
import '../../models/remote_agent.dart';
import '../../models/scheduled_task.dart';
import '../../services/administration_repository.dart';
import '../../services/agent_marketplace_session.dart';
import '../../services/bot_profile_edit_session.dart';
import '../../services/bot_screen_session.dart';
import '../../services/bots_session.dart';
import '../../services/profile_plugins_session.dart';
import '../../services/remote_agents_repository.dart';
import '../../services/remote_agents_session.dart';
import '../../services/scheduled_tasks_controller.dart';
import '../../theme/wing_theme.dart';
import '../../theme/wing_window_class.dart';
import '../../widgets/adaptive_inspector_pane.dart';
import '../../widgets/bot_avatar.dart';
import '../../widgets/bot_group_identity.dart';
import '../../widgets/bots_speed_dial_fab.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/remote_agent_avatar.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/wing_app_bar.dart';
import '../../widgets/workspace_action_menu.dart';
import '../administration/admin_plugin_detail_page.dart';
import '../administration/admin_scheduled_tasks_page.dart';
import '../administration/admin_widgets.dart';
import 'agent_marketplace_screen.dart';
import 'bot_profile_editor.dart';
import 'bot_screen_view.dart';
import 'bot_settings_screen.dart';
import 'bots_create_screen.dart';
import 'remote_agent_add_screen.dart';
import 'remote_agent_detail_screen.dart';

String _botPresenceLabel(BotPresence presence) => switch (presence) {
  BotPresence.working => 'Running',
  BotPresence.groupWorking => 'Group running',
  BotPresence.needsInput => 'Needs input',
  BotPresence.unknown => 'Unknown',
  BotPresence.idle => 'Ready',
};

/// Which top-level navigation surface [BotsContent] renders.
enum BotsSurfaceMode { bots, groups }

/// Filter applied to the unified tabless Bots roster (local bots + A2A remotes).
enum BotsRosterFilter {
  all('All'),
  local('Local'),
  remote('Remote');

  const BotsRosterFilter(this.label);
  final String label;
}

/// Presentation choices live with the workspace route, so Back from a bot chat
/// returns to the same filter and search without giving them I/O authority.
@immutable
class BotsViewState {
  const BotsViewState({
    this.filter = BotsRosterFilter.all,
    this.query = '',
    this.showHidden = false,
  });
  final BotsRosterFilter filter;
  final String query;
  final bool showHidden;
}

class BotsContent extends StatefulWidget {
  const BotsContent({
    super.key,
    required this.session,
    required this.instanceHeader,
    required this.viewState,
    required this.onViewChanged,
    required this.onOpenMenu,
    required this.onOpenChat,
    required this.onOpenGroupMemberChat,
    required this.onOpenGroup,
    this.mode = BotsSurfaceMode.bots,
    this.initialSelectedBotId,
    this.speedDialController,
    this.onInspectBot,
    this.createMarketplaceSession,
    this.acquireRoutines,
    this.onOpenRoutines,
    this.onOpenAdministration,
    this.onOpenConnectionDraft,
    this.activeServerIdentity,
    this.remoteAgentsSession,
    this.onOpenWingCompanionSettings,
    this.onOpenDeployWing,
    this.onEnableToolsetForProfile,
    this.onDelegateViaRemoteAgent,
    this.onOpenDelegationChat,
    this.onPickRemoteAvatar,
  });
  final void Function(WorkspaceScope owner, String prompt)? onOpenConnectionDraft;
  final BotsSession session;
  final BotsSurfaceMode mode;
  final String? initialSelectedBotId;
  final BotsSpeedDialController? speedDialController;
  final ValueChanged<BotRecord>? onInspectBot;
  final AgentMarketplaceSession Function()? createMarketplaceSession;
  final Widget instanceHeader;
  final BotsViewState viewState;
  final ValueChanged<BotsViewState> onViewChanged;
  final VoidCallback onOpenMenu;
  final Future<void> Function(BotRecord) onOpenChat;
  final Future<void> Function(BuildContext, BotRecord) onOpenGroupMemberChat;
  final Future<void> Function(BotGroup) onOpenGroup;
  final ScheduledTasksController Function(ProfileAdministration profile)?
  acquireRoutines;
  final ValueChanged<String>? onOpenRoutines;
  final ValueChanged<String>? onOpenAdministration;
  final String? activeServerIdentity;
  final RemoteAgentsSession? remoteAgentsSession;
  final VoidCallback? onOpenWingCompanionSettings;
  final ValueChanged<String>? onOpenDeployWing;
  final Future<bool> Function(String profileName, String toolset)?
  onEnableToolsetForProfile;
  final Future<void> Function(String profileName, String agentName)?
  onDelegateViaRemoteAgent;
  final Future<void> Function(RemoteDelegation delegation)?
  onOpenDelegationChat;
  final RemoteAgentAvatarPicker? onPickRemoteAvatar;
  @override
  State<BotsContent> createState() => _BotsContentState();
}

class _BotsContentState extends State<BotsContent> {
  late final _search = TextEditingController(text: widget.viewState.query);
  String? _selectedBotId;
  String? _selectedGroupId;
  String? _selectedRemoteAgentName;
  bool _selectedIsRemote = false;
  bool _inspectorOpen = true;
  RemoteAgentsSession? _ownedRemoteSession;
  String? _ownedRemoteServerIdentity;
  RemoteAgentsSession? _pollingRemoteSession;
  AgentMarketplaceSession? _ownedMarketplaceSession;
  String? _ownedMarketplaceServerIdentity;
  bool _pushedOverlay = false;
  BotsViewState get view => widget.viewState;
  bool get _isGroupsMode => widget.mode == BotsSurfaceMode.groups;
  bool _canUse() => mounted && ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    _selectedBotId = widget.initialSelectedBotId;
    widget.session.addListener(_handleRosterSessionChanged);
    if (!_isGroupsMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (view.filter != BotsRosterFilter.local) {
          _ensureRemoteLoaded();
        }
        _ensureCatalogLoaded();
      });
    }
  }

  void _handleRosterSessionChanged() {
    if (!mounted || _isGroupsMode) return;
    if (_ownedMarketplaceSession == null && _primaryServer() != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _ensureCatalogLoaded();
      });
    }
  }

  @override
  void didUpdateWidget(BotsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_handleRosterSessionChanged);
      widget.session.addListener(_handleRosterSessionChanged);
    }
    if (widget.initialSelectedBotId != null &&
        widget.initialSelectedBotId != oldWidget.initialSelectedBotId) {
      _selectedBotId = widget.initialSelectedBotId;
      _selectedIsRemote = false;
    }
    if (oldWidget.viewState.query != widget.viewState.query &&
        _search.text != widget.viewState.query) {
      _search.value = TextEditingValue(
        text: widget.viewState.query,
        selection: TextSelection.collapsed(
          offset: widget.viewState.query.length,
        ),
      );
    }
    if (oldWidget.remoteAgentsSession != widget.remoteAgentsSession) {
      _stopRemotePolling();
      if (widget.remoteAgentsSession != null) {
        _ownedRemoteSession?.dispose();
        _ownedRemoteSession = null;
        _ownedRemoteServerIdentity = null;
      }
    }
    if (oldWidget.activeServerIdentity != widget.activeServerIdentity) {
      if (widget.remoteAgentsSession == null) {
        _stopRemotePolling();
        _ownedRemoteSession?.dispose();
        _ownedRemoteSession = null;
        _ownedRemoteServerIdentity = null;
      }
      _ownedMarketplaceSession?.dispose();
      _ownedMarketplaceSession = null;
      _ownedMarketplaceServerIdentity = null;
    }
    if (oldWidget.mode != widget.mode) {
      if (_isGroupsMode) {
        _stopRemotePolling();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (view.filter != BotsRosterFilter.local) {
            _ensureRemoteLoaded();
          }
          _ensureCatalogLoaded();
        });
      }
    } else if (!_isGroupsMode &&
        (oldWidget.remoteAgentsSession != widget.remoteAgentsSession ||
            oldWidget.activeServerIdentity != widget.activeServerIdentity ||
            oldWidget.viewState.filter != widget.viewState.filter)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (view.filter != BotsRosterFilter.local) {
          _ensureRemoteLoaded();
        } else {
          _stopRemotePolling();
        }
        _ensureCatalogLoaded();
      });
    }
  }

  AdministrationRepository? _primaryServer() {
    final targetIdentity = widget.activeServerIdentity?.trim();
    final servers = <AdministrationRepository>[];
    for (final instance in widget.session.state.instances) {
      try {
        final server = widget.session.repository(instance.identity).server;
        if (server == null) continue;
        if (targetIdentity != null && targetIdentity.isNotEmpty) {
          if (server.connectionIdentity == targetIdentity ||
              instance.identity == targetIdentity) {
            return server;
          }
        } else {
          servers.add(server);
        }
      } catch (_) {}
    }
    if (targetIdentity != null && targetIdentity.isNotEmpty) {
      return null;
    }
    return servers.length == 1 ? servers.single : null;
  }

  RemoteAgentsSession? _resolveRemoteSession({required bool createIfMissing}) {
    final injected = widget.remoteAgentsSession;
    if (injected != null) return injected;
    if (!createIfMissing) return _ownedRemoteSession;
    final server = _primaryServer();
    if (server == null) return _ownedRemoteSession;
    if (_ownedRemoteSession == null ||
        _ownedRemoteServerIdentity != server.connectionIdentity) {
      _stopRemotePolling();
      _ownedRemoteSession?.dispose();
      _ownedRemoteServerIdentity = server.connectionIdentity;
      _ownedRemoteSession = RemoteAgentsSession(
        repository: RemoteAgentsRepository.forServer(server),
      );
    }
    return _ownedRemoteSession;
  }

  AgentMarketplaceSession? _resolveCatalogSession({
    required bool createIfMissing,
  }) {
    if (_isGroupsMode) return null;
    if (!createIfMissing) return _ownedMarketplaceSession;
    if (widget.createMarketplaceSession != null) {
      return _ownedMarketplaceSession ??= widget.createMarketplaceSession!();
    }
    final server = _primaryServer();
    if (server == null) return _ownedMarketplaceSession;
    if (_ownedMarketplaceSession == null ||
        _ownedMarketplaceServerIdentity != server.connectionIdentity) {
      _ownedMarketplaceSession?.dispose();
      _ownedMarketplaceServerIdentity = server.connectionIdentity;
      final botsSession = widget.session;
      _ownedMarketplaceSession = AgentMarketplaceSession(
        server,
        onProfileChanged: (_) =>
            botsSession.refresh(explicit: true, retryFailures: true),
      );
    }
    return _ownedMarketplaceSession;
  }

  void _ensureCatalogLoaded() {
    final catalog = _resolveCatalogSession(createIfMissing: true);
    if (catalog == null) return;
    final state = catalog.state;
    if (!state.hasObservation && !state.loading && state.error == null) {
      unawaited(catalog.refresh());
    }
    if (mounted) setState(() {});
  }

  ({
    AgentMarketplaceSession Function() create,
    String? connectionIdentity,
  })? _marketplaceFactory() {
    if (widget.createMarketplaceSession case final factory?) {
      return (
        create: factory,
        connectionIdentity:
            _ownedMarketplaceSession?.connectionIdentity ??
            widget.activeServerIdentity,
      );
    }
    final server = _primaryServer();
    if (server == null) return null;
    final botsSession = widget.session;
    return (
      create: () => AgentMarketplaceSession(
        server,
        onProfileChanged: (_) =>
            botsSession.refresh(explicit: true, retryFailures: true),
      ),
      connectionIdentity: server.connectionIdentity,
    );
  }

  Future<void> _openMarketplace({
    String? initialCatalogId,
    String? initialSetupProfile,
  }) async {
    final factory = _marketplaceFactory();
    if (factory == null) return;
    final capturedIdentity = factory.connectionIdentity;
    final botsSession = widget.session;
    await _push(
      AgentMarketplaceScreen(
        createSession: factory.create,
        existingProfileNames: {
          for (final bot in botsSession.state.bots)
            if (capturedIdentity == null ||
                bot.scope.connectionIdentity == capturedIdentity)
              bot.profile.name,
        },
        initialCatalogId: initialCatalogId,
        initialSetupProfile: initialSetupProfile,
        onOpenBotChat: (connectionIdentity, profileName, {initialPrompt}) async {
          if (!mounted) return;
          if (widget.activeServerIdentity != null &&
              widget.activeServerIdentity != connectionIdentity) {
            showStudioError(
              context,
              'The active server changed. Reopen Agents Marketplace on the current server.',
            );
            return;
          }
          var target = botsSession.state.bots
              .where(
                (b) =>
                    b.scope.connectionIdentity == connectionIdentity &&
                    b.profile.name == profileName,
              )
              .firstOrNull;
          if (target == null) {
            await botsSession.refresh(explicit: true, retryFailures: true);
            target = botsSession.state.bots
                .where(
                  (b) =>
                      b.scope.connectionIdentity == connectionIdentity &&
                      b.profile.name == profileName,
                )
                .firstOrNull;
          }
          if (!mounted) return;
          if (target == null) {
            showStudioError(
              context,
              'Could not find profile "$profileName" on this server.',
            );
            return;
          }
          final trimmedPrompt = initialPrompt?.trim();
          if (trimmedPrompt != null &&
              trimmedPrompt.isNotEmpty &&
              widget.onOpenConnectionDraft != null) {
            widget.onOpenConnectionDraft!(target.scope, trimmedPrompt);
            return;
          }
          Navigator.of(context).pop();
          await widget.onOpenChat(target);
        },
        onOpenProfileAdministration: widget.onOpenAdministration == null
            ? null
            : (connectionIdentity, profileName) {
                if (widget.activeServerIdentity != null &&
                    widget.activeServerIdentity != connectionIdentity) {
                  showStudioError(
                    context,
                    'The active server changed. Reopen Agents Marketplace on the current server.',
                  );
                  return;
                }
                if (mounted) Navigator.of(context).pop();
                widget.onOpenAdministration!(profileName);
              },
        onOpenRoutines: widget.onOpenRoutines == null
            ? null
            : (connectionIdentity, profileName) {
                if (widget.activeServerIdentity != null &&
                    widget.activeServerIdentity != connectionIdentity) {
                  showStudioError(
                    context,
                    'The active server changed. Reopen Agents Marketplace on the current server.',
                  );
                  return;
                }
                if (mounted) Navigator.of(context).pop();
                widget.onOpenRoutines!(profileName);
              },
      ),
    );
    if (mounted) {
      unawaited(_ownedMarketplaceSession?.refresh(explicit: true));
    }
  }

  void _stopRemotePolling() {
    final active = _pollingRemoteSession;
    _pollingRemoteSession = null;
    active?.stopPolling();
  }

  void _syncRemotePolling({bool immediate = false}) {
    final shouldPoll =
        mounted &&
        !_isGroupsMode &&
        view.filter != BotsRosterFilter.local &&
        !_pushedOverlay;
    final target = shouldPoll
        ? _resolveRemoteSession(createIfMissing: true)
        : null;
    if (_pollingRemoteSession != null &&
        !identical(_pollingRemoteSession, target)) {
      _pollingRemoteSession!.stopPolling();
      _pollingRemoteSession = null;
    }
    if (target != null && !target.pluginUnavailable) {
      final alreadyPolling =
          identical(_pollingRemoteSession, target) && target.polling;
      _pollingRemoteSession = target;
      if (!alreadyPolling) {
        target.startPolling(immediate: immediate);
      }
    }
  }

  void _ensureRemoteLoaded() {
    final remote = _resolveRemoteSession(createIfMissing: true);
    if (remote == null) return;
    final needsConfig =
        remote.config == null &&
        !remote.pluginUnavailable &&
        !remote.loadingConfig &&
        remote.configError == null;
    if (needsConfig) {
      unawaited(remote.refreshConfig(explicit: true));
    }
    _syncRemotePolling(
      immediate:
          needsConfig ||
          (remote.delegations.isEmpty && !remote.loadingDelegations),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openWingCompanionSettings() async {
    if (widget.onOpenWingCompanionSettings case final openSettings?) {
      openSettings();
      return;
    }
    final server = _primaryServer();
    if (server == null) {
      widget.onOpenAdministration?.call('default');
      return;
    }
    final remote = _resolveRemoteSession(createIfMissing: false);
    await _push(
      AdminPluginDetailPage.forProfile(
        createSession: () => ProfilePluginsSession(server.profile('default')),
        pluginKey: 'wing',
        remoteAgentsSession: remote,
        onOpenRemoteAgents: () {
          if (mounted) Navigator.of(context).pop();
        },
      ),
    );
  }

  void _handleDeployWing(String profile) {
    if (widget.onOpenDeployWing case final deploy?) {
      deploy(profile);
      return;
    }
    final server = _primaryServer();
    if (server != null) {
      unawaited(
        _push(
          AdminPluginDetailPage.forProfile(
            createSession: () => ProfilePluginsSession(server.profile(profile)),
            pluginKey: 'wing',
          ),
        ),
      );
      return;
    }
    widget.onOpenAdministration?.call(profile);
  }

  Future<bool> _handleEnableToolset(String profile, String toolset) async {
    if (widget.onEnableToolsetForProfile case final enable?) {
      return enable(profile, toolset);
    }
    final server = _primaryServer();
    if (server == null) return false;
    final pluginsSession = ProfilePluginsSession(server.profile(profile));
    try {
      await pluginsSession.loadWingCards(forceRefresh: true);
      return await pluginsSession.toggleWingToolset(toolset, true);
    } finally {
      pluginsSession.dispose();
    }
  }

  Future<void> _openRemoteAgentDetail(
    RemoteAgentsSession remote,
    RemoteAgentConfig agent,
  ) => _push(
    RemoteAgentDetailScreen(
      session: remote,
      agentName: agent.agent,
      initialAgent: agent,
      onOpenDeployWing: _handleDeployWing,
      onEnableToolsetForProfile: _handleEnableToolset,
      onDelegateVia: widget.onDelegateViaRemoteAgent,
      onOpenDelegationChat: widget.onOpenDelegationChat,
      onPickAvatar: widget.onPickRemoteAvatar,
    ),
  );

  Future<void> _openAddRemoteAgent(RemoteAgentsSession remote) => _push(
    RemoteAgentAddScreen(
      session: remote,
      onConfigureHostCallback: _openWingCompanionSettings,
      onOpenDeployWing: _handleDeployWing,
      onEnableToolsetForProfile: _handleEnableToolset,
      onPickAvatar: widget.onPickRemoteAvatar,
    ),
  );

  void _toggleInspector() {
    setState(() => _inspectorOpen = !_inspectorOpen);
  }

  Future<void> _openScreen(
    BotRecord bot, {
    BotScreenSession Function()? createSession,
  }) {
    final factory =
        createSession ??
        () => BotScreenSession(
          widget.session.repository(bot.scope.connectionIdentity),
          bot,
        );
    return _push(
      BotScreenView(
        createSession: factory,
        conversation: widget.session,
        readConversation: () => [],
        readRequest: () =>
            'Open the screen from an agent chat to see its conversation here.',
        sendMessage: null,
      ),
    );
  }

  bool _matchesActiveWorkspaceServer(BotRecord bot) {
    final activeIdentity = widget.activeServerIdentity?.trim();
    if (activeIdentity == null || activeIdentity.isEmpty) return true;
    return bot.scope.connectionIdentity == activeIdentity;
  }

  Future<void> _openBotAdministration(BotRecord bot) async {
    if (widget.onOpenAdministration case final openAdmin?
        when _matchesActiveWorkspaceServer(bot)) {
      openAdmin(bot.profile.name);
      return;
    }
    final repository = widget.session.repository(bot.scope.connectionIdentity);
    final server = repository.server;
    if (server == null) return;
    await _push(
      BotSettingsScreen(
        onOpenConnectionDraft: widget.onOpenConnectionDraft,
        profile: server.profile(bot.profile.name),
        bot: bot,
        session: widget.session,
      ),
    );
  }

  Future<void> _openBotRoutines(BotRecord bot) async {
    if (widget.onOpenRoutines case final openRoutines?
        when _matchesActiveWorkspaceServer(bot)) {
      openRoutines(bot.profile.name);
      return;
    }
    final repository = widget.session.repository(bot.scope.connectionIdentity);
    final server = repository.server;
    if (server == null) return;
    final profile = server.profile(bot.profile.name);
    final acquire = widget.acquireRoutines;
    final initial = acquire != null
        ? acquire(profile)
        : await ScheduledTasksController.acquireDefault(profile);
    if (!mounted) {
      initial.release();
      return;
    }
    try {
      await _push(
        AdminScheduledTasksPage(
          profile: profile,
          acquireController: initial.acquireLease,
          onOpenSession: (_) async {},
        ),
      );
    } finally {
      initial.release();
    }
  }

  void _inspectBotFromGroup(BotRecord bot) {
    if (widget.onInspectBot case final inspect?) {
      inspect(bot);
      return;
    }
    unawaited(widget.onOpenChat(bot));
  }

  @override
  void dispose() {
    widget.session.removeListener(_handleRosterSessionChanged);
    _stopRemotePolling();
    _ownedRemoteSession?.dispose();
    _ownedMarketplaceSession?.dispose();
    _search.dispose();
    super.dispose();
  }

  void _change({BotsRosterFilter? filter, String? query, bool? hidden}) {
    final nextFilter = filter ?? view.filter;
    if (nextFilter == BotsRosterFilter.local && _selectedIsRemote) {
      setState(() => _selectedIsRemote = false);
    }
    widget.onViewChanged(
      BotsViewState(
        filter: nextFilter,
        query: query ?? view.query,
        showHidden: hidden ?? view.showHidden,
      ),
    );
    if (!_isGroupsMode) {
      if (nextFilter == BotsRosterFilter.local) {
        _stopRemotePolling();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _ensureRemoteLoaded();
        });
      }
    }
  }

  Future<void> _push(Widget page) async {
    _pushedOverlay = true;
    _stopRemotePolling();
    widget.session.setVisible(false);
    try {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => BotAvatarScope(session: widget.session, child: page),
        ),
      );
    } finally {
      _pushedOverlay = false;
      if (mounted) {
        widget.session.setVisible(true);
        _syncRemotePolling(immediate: false);
      }
    }
  }

  Future<void> _open(BotRecord bot) {
    if (WingWindowLayout.of(context).isTwoPane) {
      setState(() {
        _selectedBotId = bot.id;
        _selectedIsRemote = false;
      });
      return Future.value();
    }
    return widget.onOpenChat(bot);
  }

  Future<void> _editAppearance(BotRecord bot) {
    final repository = widget.session.repository(bot.scope.connectionIdentity);
    return _push(
      BotProfileEditor(
        createSession: () => BotProfileEditSession(
          repository,
          bot,
          avatars: widget.session.createAvatarBorrower(),
          validateImage: (bot) => widget.session.reloadAvatar(bot.scope),
          onSaved: (bot, image, assetSaved) => widget.session.acceptAppearance(
            bot,
            image: image,
            assetSaved: assetSaved,
          ),
        ),
      ),
    );
  }

  Future<void> _botMenu(BuildContext anchor, BotRecord bot) async {
    final repository = widget.session.repository(bot.scope.connectionIdentity);
    final server = repository.server;
    final action = await showWorkspaceActionMenu(
      anchor,
      bot.title,
      '${bot.instance} · ${bot.profile.name}',
      [
        ('screen', 'View screen', Icons.desktop_windows_outlined, true),
        ('pin', bot.pinned ? 'Unpin' : 'Pin', Icons.push_pin_outlined, true),
        (
          'hide',
          bot.hidden ? 'Show agent' : 'Hide agent',
          Icons.visibility_outlined,
          true,
        ),
        ('settings', 'Agent settings', Icons.tune_outlined, server != null),
      ],
      keyPrefix: 'bot-menu',
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'pin':
        await widget.session.setPinned(bot, canUse: _canUse);
      case 'hide':
        await widget.session.setHidden(bot, canUse: _canUse);
      case 'screen':
        await _openScreen(
          bot,
          createSession: () => BotScreenSession(repository, bot),
        );
      case 'settings':
        if (server != null) {
          await _push(
            BotSettingsScreen(
              onOpenConnectionDraft: widget.onOpenConnectionDraft,
              profile: server.profile(bot.profile.name),
              bot: bot,
              session: widget.session,
            ),
          );
        }
    }
  }

  Future<void> _groupMenu(BuildContext anchor, BotGroup group) async {
    final action =
        await showWorkspaceActionMenu(anchor, group.name, group.instance, [
          ('open', 'Open discussion', Icons.forum_outlined, true),
          (
            'pin',
            group.pinned ? 'Unpin' : 'Pin to top',
            Icons.push_pin_outlined,
            true,
          ),
          ('edit', 'Edit group', Icons.edit_outlined, true),
          ('stop', 'Stop group work', Icons.stop_outlined, true),
          ('delete', 'Disband group', Icons.delete_outline, true),
        ], keyPrefix: 'group-menu');
    if (!mounted) return;
    if (action == 'open') {
      await _openGroup(group);
      return;
    }
    if (action == 'edit') await _editGroup(group);
    if (action == 'stop') {
      await widget.session.groupAction(group, 'stop', canUse: _canUse);
    }
    if (action == 'pin') {
      await widget.session.setGroupPinned(group, canUse: _canUse);
    }
    if (!mounted) return;
    if (action == 'delete') {
      var pending = false;
      String? failure;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => PopScope(
            canPop: !pending,
            child: StudioDialog(
              title: Text('Disband ${group.name}?'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Stops group work and removes this room. The agents and their private chats stay available.',
                  ),
                  if (failure != null) ...[
                    const SizedBox(height: 12),
                    StudioError(failure!),
                  ],
                ],
              ),
              actions: [
                StudioFormActions(
                  onCancel: pending ? null : () => Navigator.pop(dialogContext),
                  onConfirm: pending
                      ? null
                      : () async {
                          update(() => pending = true);
                          final saved = await widget.session.groupAction(
                            group,
                            'disband',
                            canUse: () =>
                                mounted &&
                                dialogContext.mounted &&
                                ModalRoute.of(dialogContext)?.isCurrent == true,
                          );
                          if (!dialogContext.mounted) return;
                          if (saved) {
                            Navigator.pop(dialogContext);
                            return;
                          }
                          update(() {
                            pending = false;
                            failure =
                                'Disband could not be confirmed. The group is kept. Retry.';
                          });
                        },
                  busy: pending,
                  progressLabel: 'Disbanding group',
                  confirmLabel: 'Disband group',
                  confirmIcon: Icons.group_remove_outlined,
                  destructive: true,
                ),
              ],
            ),
          ),
        ),
      );
    }
  }

  Future<BotGroup?> _editGroup(BotGroup group) async {
    widget.session.setVisible(false);
    try {
      return await openGroupEditor(
        context,
        widget.session,
        group,
        onOpenMemberChat: widget.onOpenGroupMemberChat,
      );
    } finally {
      if (mounted) widget.session.setVisible(true);
    }
  }

  Future<void> _openGroup(BotGroup group) async {
    widget.session.setVisible(false);
    try {
      await widget.onOpenGroup(group);
    } finally {
      if (mounted) widget.session.setVisible(true);
    }
  }

  @override
  Widget build(BuildContext context) => BotAvatarScope(
    session: widget.session,
    child: _buildWithAvatars(context),
  );

  Widget _buildWithAvatars(BuildContext context) {
    final remoteSession = _isGroupsMode
        ? null
        : _resolveRemoteSession(createIfMissing: false);
    final catalogSession = _isGroupsMode
        ? null
        : _resolveCatalogSession(createIfMissing: false);
    final listenables = <Listenable>[
      widget.session,
      ?remoteSession,
      ?catalogSession,
    ];
    return AnimatedBuilder(
      animation: listenables.length == 1
          ? widget.session
          : Listenable.merge(listenables),
      builder: (context, _) {
        final state = widget.session.state;
        final catalogSnapshot = catalogSession?.state.snapshot;
        final query = view.query.trim().toLowerCase();
        final bots =
            state.bots
                .where(
                  (bot) =>
                      (view.showHidden || !bot.hidden) &&
                      '${bot.title} ${bot.profile.name} ${bot.instance} ${bot.profile.description ?? ''}'
                          .toLowerCase()
                          .contains(query),
                )
                .toList()
              ..sort(BotRecord.compareForRoster);
        final groups =
            state.groups
                .where(
                  (group) =>
                      '${group.name} ${group.instance} ${group.members.map((m) => m.name).join(' ')}'
                          .toLowerCase()
                          .contains(query),
                )
                .toList()
              ..sort((a, b) {
                final pin = (b.pinned ? 1 : 0).compareTo(a.pinned ? 1 : 0);
                return pin != 0 ? pin : a.name.compareTo(b.name);
              });
        final remoteConfig = remoteSession?.config;
        final remoteAgents = (remoteConfig?.agents ?? const <RemoteAgentConfig>[])
            .where(
              (agent) =>
                  '${agent.agent} ${agent.card?.name ?? ''} ${agent.card?.description ?? ''} ${agent.url ?? ''}'
                      .toLowerCase()
                      .contains(query),
            )
            .toList(growable: false);
        final windowLayout = WingWindowLayout.of(context);
        final twoPane = windowLayout.isTwoPane;
        final tokens = WingTokens.of(context);
        final selectedBot = bots.isEmpty
            ? null
            : bots.where((b) => b.id == _selectedBotId).firstOrNull ??
                  bots.first;
        final selectedGroup = groups.isEmpty
            ? null
            : groups.where((g) => g.id == _selectedGroupId).firstOrNull ??
                  groups.first;
        final selectedRemote = remoteAgents.isEmpty
            ? null
            : remoteAgents
                      .where((a) => a.agent == _selectedRemoteAgentName)
                      .firstOrNull ??
                  remoteAgents.first;

        final remoteLoading =
            remoteSession != null &&
            (remoteSession.loadingConfig || remoteSession.saving);
        final remoteAvailable =
            remoteSession == null ||
            remoteSession.config != null ||
            remoteSession.pluginUnavailable ||
            remoteSession.configError != null;
        final showRemoteOnly = !_isGroupsMode && view.filter == BotsRosterFilter.remote;
        final showLocal = !_isGroupsMode && view.filter != BotsRosterFilter.remote;
        final showRemoteSectionInAll =
            !_isGroupsMode &&
            view.filter == BotsRosterFilter.all &&
            (remoteAgents.isNotEmpty ||
                (remoteSession?.configError != null && remoteConfig == null));
        final showFilterRow =
            !_isGroupsMode &&
            (remoteSession != null || _primaryServer() != null);
        final hasCatalog = !_isGroupsMode && _marketplaceFactory() != null;

        final masterList = StudioLoadingRegion(
          busy: showRemoteOnly ? remoteLoading : state.loading || state.busy,
          available: showRemoteOnly
              ? !remoteLoading && remoteAvailable
              : !state.busy &&
                    (_isGroupsMode
                        ? state.groupsAvailable
                        : state.botsAvailable),
          label: _isGroupsMode
              ? 'Loading groups'
              : showRemoteOnly
              ? 'Loading remote agents'
              : 'Loading agents',
          child: StudioRefresh(
            available: false,
            enabled: showRemoteOnly
                ? remoteSession != null && !remoteLoading
                : !(state.loading || state.busy),
            label: _isGroupsMode
                ? 'Refreshing groups'
                : showRemoteOnly
                ? 'Refreshing remote agents'
                : 'Refreshing agents',
            onRefresh: () async {
              if (_isGroupsMode) {
                await widget.session.refresh(
                  explicit: true,
                  retryFailures: true,
                );
                return;
              }
              final tasks = <Future<void>>[];
              if (!showRemoteOnly) {
                tasks.add(
                  widget.session.refresh(explicit: true, retryFailures: true),
                );
                if (catalogSession != null) {
                  tasks.add(catalogSession.refresh(explicit: true));
                }
              }
              if (view.filter != BotsRosterFilter.local) {
                final activeRemote = _resolveRemoteSession(
                  createIfMissing: true,
                );
                if (activeRemote != null) {
                  tasks.add(activeRemote.refreshConfig(explicit: true));
                  tasks.add(activeRemote.refreshDelegations(explicit: true));
                }
              }
              await Future.wait(tasks);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [
                viewportSelection(
                  TextField(
                    key: const ValueKey('bots-search'),
                    controller: _search,
                    onChanged: (text) => _change(query: text),
                    decoration: InputDecoration(
                      hintText: _isGroupsMode
                          ? 'Search groups'
                          : 'Search agents and remote agents',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: view.query.isEmpty
                          ? null
                          : StudioButtonPress(
                              child: IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _search.clear();
                                  _change(query: '');
                                },
                                icon: const Icon(Icons.close),
                              ),
                            ),
                    ),
                    selectionWidthStyle: .tight,
                  ),
                ),
                if (showFilterRow) ...[
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final filter in BotsRosterFilter.values) ...[
                          StudioButtonPress(
                            child: ChoiceChip(
                              key: ValueKey('bots-filter-${filter.name}'),
                              showCheckmark: false,
                              label: Text(switch (filter) {
                                BotsRosterFilter.local =>
                                  'Local (${bots.length})',
                                BotsRosterFilter.remote
                                    when remoteAgents.isNotEmpty =>
                                  'Remote (${remoteAgents.length})',
                                _ => filter.label,
                              }),
                              selected: view.filter == filter,
                              onSelected: (_) => _change(filter: filter),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                ],
                if (!showRemoteOnly)
                  for (final error in state.errors)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: StudioError(error),
                    ),
                const SizedBox(height: 16),
                if (_isGroupsMode) ...[
                  if (groups.isEmpty && !state.loading)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(
                        query.isNotEmpty
                            ? 'No matches. Try another search.'
                            : 'No groups yet. Create a group to bring agents into one discussion.',
                      ),
                    )
                  else
                    for (final group in groups)
                      _groupRow(context, group, state.busy),
                ] else ...[
                  if (showLocal) ...[
                    if (showRemoteSectionInAll && bots.isNotEmpty)
                      _rosterSectionHeader(context, 'My agents', bots.length),
                    if (bots.isEmpty && !state.loading && !showRemoteSectionInAll)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Text(
                          query.isNotEmpty
                              ? 'No matches. Try another search.'
                              : 'Your saved profiles appear here as agents.',
                        ),
                      )
                    else
                      for (final bot in bots)
                        _botRow(
                          context,
                          bot,
                          state.busy,
                          catalogSnapshot: catalogSnapshot,
                          catalogConnectionIdentity:
                              catalogSession?.connectionIdentity,
                        ),
                  ],
                  if (showRemoteSectionInAll) ...[
                    const SizedBox(height: 8),
                    _rosterSectionHeader(
                      context,
                      'Remote agents',
                      remoteAgents.length,
                    ),
                    ..._buildRemoteTabChildren(
                      context,
                      remoteSession: remoteSession,
                      remoteConfig: remoteConfig,
                      remoteAgents: remoteAgents,
                      query: query,
                      twoPane: twoPane,
                    ),
                  ],
                  if (showRemoteOnly)
                    ..._buildRemoteTabChildren(
                      context,
                      remoteSession: remoteSession,
                      remoteConfig: remoteConfig,
                      remoteAgents: remoteAgents,
                      query: query,
                      twoPane: twoPane,
                    ),
                ],
              ],
            ),
          ),
        );

        final supportsInspector = windowLayout.supportsInspector;
        final canAddRemote =
            remoteSession != null &&
            !remoteSession.pluginUnavailable &&
            !remoteLoading &&
            remoteConfig != null &&
            remoteConfig.writable;
        final canCreateLocal = !state.busy && state.instances.isNotEmpty;
        final canCreateGroup = !state.busy && state.groupHosts.isNotEmpty;

        final groupFab = StudioButtonPress(
          child: FloatingActionButton(
            key: const ValueKey('groups-create'),
            tooltip: 'Create group',
            elevation: 2,
            onPressed: canCreateGroup
                ? () => _push(
                    BotsCreateScreen(session: widget.session, group: true),
                  )
                : null,
            child: const Icon(Icons.add),
          ),
        );

        // Order bottom-to-top from +: Agent -> Remote agent -> Marketplace.
        final speedDialActions = <BotsSpeedDialAction>[
          BotsSpeedDialAction(
            key: const ValueKey('bots-speed-dial-new-bot'),
            label: 'Agent',
            tooltip: 'Create agent',
            icon: Icons.smart_toy_outlined,
            highlighted: true,
            onSelected: canCreateLocal
                ? () => _push(
                    BotsCreateScreen(session: widget.session, group: false),
                  )
                : null,
          ),
          BotsSpeedDialAction(
            key: const ValueKey('bots-speed-dial-remote-agent'),
            label: 'Remote agent',
            tooltip: 'Add remote agent',
            icon: Icons.language_outlined,
            onSelected: canAddRemote
                ? () => unawaited(_openAddRemoteAgent(remoteSession))
                : (remoteSession != null
                      ? () => _change(filter: BotsRosterFilter.remote)
                      : null),
          ),
          BotsSpeedDialAction(
            key: const ValueKey('bots-speed-dial-marketplace'),
            label: 'Marketplace',
            tooltip: 'Browse Agents Marketplace',
            icon: Icons.account_balance_outlined,
            onSelected: hasCatalog ? () => unawaited(_openMarketplace()) : null,
          ),
        ];

        final showingRemoteDetail =
            !_isGroupsMode &&
            view.filter != BotsRosterFilter.local &&
            (showRemoteOnly || (_selectedIsRemote && selectedRemote != null));

        final masterWithFab = _isGroupsMode
            ? (twoPane
                  ? Stack(
                      children: [
                        Positioned.fill(child: masterList),
                        PositionedDirectional(
                          end: 16,
                          bottom: 16,
                          child: groupFab,
                        ),
                      ],
                    )
                  : masterList)
            : BotsSpeedDialOverlay(
                controller: widget.speedDialController,
                enabled:
                    hasCatalog || canCreateLocal || remoteSession != null,
                actions: speedDialActions,
                child: masterList,
              );

        final scaffold = Scaffold(
          appBar: WingAppBar(
            context: context,
            leading: twoPane
                ? null
                : StudioButtonPress(
                    child: IconButton(
                      tooltip: 'Open menu',
                      onPressed: widget.onOpenMenu,
                      icon: const Icon(Icons.menu),
                    ),
                  ),
            title: Text(_isGroupsMode ? 'Groups' : 'Agents'),
            contextRow: widget.instanceHeader,
            actions: [
              if (hasCatalog)
                StudioButtonPress(
                  child: IconButton(
                    key: const ValueKey('bots-open-catalog'),
                    tooltip: 'Browse agent catalog',
                    onPressed: () => unawaited(_openMarketplace()),
                    icon: const Icon(Icons.account_balance_outlined),
                  ),
                ),
              if (!_isGroupsMode)
                StudioButtonPress(
                  child: PopupMenuButton<String>(
                    tooltip: 'Roster options',
                    icon: const Icon(Icons.more_horiz),
                    onSelected: (_) => _change(hidden: !view.showHidden),
                    itemBuilder: (_) => [
                      StudioCheckedPopupMenuItem(
                        entry: CheckedPopupMenuItem(
                          value: 'hidden',
                          checked: view.showHidden,
                          child: const Text('Show hidden agents'),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: !twoPane
                ? masterWithFab
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: windowLayout.masterPaneWidth,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: BorderDirectional(
                              end: BorderSide(color: tokens.border),
                            ),
                          ),
                          child: masterWithFab,
                        ),
                      ),
                      Expanded(
                        child: _isGroupsMode
                            ? _buildWideGroupInspector(
                                context,
                                selectedGroup,
                                state.busy,
                                supportsInspector: supportsInspector,
                              )
                            : showingRemoteDetail
                            ? _buildWideRemoteAgentInspector(
                                context,
                                remoteSession,
                                selectedRemote,
                                supportsInspector: supportsInspector,
                              )
                            : _buildWideBotInspector(
                                context,
                                selectedBot,
                                state.busy,
                                supportsInspector: supportsInspector,
                              ),
                      ),
                      if (supportsInspector &&
                          _inspectorOpen &&
                          !showingRemoteDetail)
                        _isGroupsMode
                            ? _buildGroupRightInspectorPane(
                                context,
                                selectedGroup,
                                state.bots,
                                state.busy,
                                windowLayout,
                              )
                            : _buildBotRightInspectorPane(
                                context,
                                selectedBot,
                                state.busy,
                                windowLayout,
                              ),
                    ],
                  ),
          ),
          floatingActionButton: _isGroupsMode && !twoPane ? groupFab : null,
        );

        if (!supportsInspector) return scaffold;
        return AdaptiveInspectorShortcutScope(
          onToggle: _toggleInspector,
          child: Focus(autofocus: true, child: scaffold),
        );
      },
    );
  }

  Widget _rosterSectionHeader(BuildContext context, String title, int count) {
    final tokens = WingTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: tokens.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: tokens.typography.mono.copyWith(
              fontSize: 11.5,
              color: tokens.muted,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildRemoteTabChildren(
    BuildContext context, {
    required RemoteAgentsSession? remoteSession,
    required RemoteAgentsConfigSnapshot? remoteConfig,
    required List<RemoteAgentConfig> remoteAgents,
    required String query,
    required bool twoPane,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);

    if (remoteSession != null &&
        remoteSession.loadingConfig &&
        remoteConfig == null) {
      return const [
        _RemoteListSkeleton(),
      ];
    }

    if (remoteSession != null &&
        remoteSession.configError != null &&
        remoteConfig == null) {
      return [
        StudioRetryNotice(
          message: remoteSession.configError!,
          busy: remoteSession.loadingConfig,
          onRetry: remoteSession.loadingConfig
              ? null
              : () => unawaited(remoteSession.refreshConfig(explicit: true)),
        ),
      ];
    }

    final unconfigured =
        remoteSession == null ||
        remoteSession.pluginUnavailable ||
        remoteConfig == null;

    if (unconfigured) {
      return [
        Card(
          key: const ValueKey('remote-agents-onboarding-card'),
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Install Wing Companion on default for Remote agents',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: WingSpacing.sm),
                Text(
                  'Enable Wing Companion on the default profile to connect standard A2A remote agents across your profiles.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
                StudioButtonPress(
                  child: FilledButton.tonal(
                    key: const ValueKey('remote-agents-open-wing-settings'),
                    onPressed: _openWingCompanionSettings,
                    child: const Text('Open Wing Companion'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }

    final hostUri = Uri.tryParse(remoteConfig.callbackBaseUrl.trim());
    final hostLabel = hostUri != null && hostUri.host.isNotEmpty
        ? hostUri.host
        : remoteConfig.callbackBaseUrl.trim();
    final receiverReady = remoteConfig.receiver.ready;
    final hasCallback = remoteConfig.hasCallbackUrl;
    final receiverColor = receiverReady ? tokens.success : tokens.warning;
    final statusHeadline = !receiverReady
        ? 'Host broker unavailable'
        : hasCallback
        ? (hostLabel.isNotEmpty
              ? 'Push & polling ready · $hostLabel'
              : 'Push & polling ready')
        : 'Polling ready · Push callbacks optional';

    return [
      if (remoteSession.configError != null) ...[
        StudioRetryNotice(
          message: remoteSession.configError!,
          busy: remoteSession.loadingConfig,
          onRetry: remoteSession.loadingConfig
              ? null
              : () => unawaited(remoteSession.refreshConfig(explicit: true)),
        ),
        const SizedBox(height: WingSpacing.md),
      ],
      Card(
        key: const ValueKey('remote-agents-receiver-strip'),
        margin: const EdgeInsets.only(bottom: WingSpacing.md),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            WingSpacing.md,
            WingSpacing.xs,
            WingSpacing.xs,
            WingSpacing.xs,
          ),
          child: Row(
            children: [
              Icon(
                receiverReady
                    ? Icons.check_circle_outline
                    : Icons.warning_amber_rounded,
                size: 16,
                color: receiverColor,
              ),
              const SizedBox(width: WingSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      statusHeadline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (!receiverReady &&
                        (remoteConfig.receiver.error?.isNotEmpty ?? false))
                      Text(
                        remoteConfig.receiver.error!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.warning,
                        ),
                      ),
                  ],
                ),
              ),
              StudioButtonPress(
                child: IconButton(
                  key: const ValueKey('remote-agents-host-settings-button'),
                  tooltip: 'Wing Companion host settings',
                  onPressed: _openWingCompanionSettings,
                  icon: const Icon(Icons.settings_outlined, size: 20),
                ),
              ),
            ],
          ),
        ),
      ),
      if (remoteAgents.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Text(
            query.isNotEmpty
                ? 'No matches. Try another search.'
                : 'No remote agents yet. Tap + to add a remote A2A peer.',
          ),
        )
      else
        for (final agent in remoteAgents)
          _remoteAgentRow(
            context,
            remoteSession: remoteSession,
            agent: agent,
            twoPane: twoPane,
          ),
    ];
  }

  ({String label, Color color, bool working}) _remoteAgentStatus(
    WingTokens tokens,
    RemoteAgentsSession remoteSession,
    RemoteAgentConfig agent,
  ) {
    final rows = remoteSession.delegationsForAgent(agent.agent);
    if (rows.any((row) => row.needsInput)) {
      return (label: 'Needs input', color: tokens.warning, working: false);
    }
    if (rows.any((row) => row.isWorking)) {
      return (label: 'Working', color: tokens.running, working: true);
    }
    if (rows.any((row) => row.isUnknownOutcome)) {
      return (
        label: 'Outcome unknown',
        color: tokens.warning,
        working: false,
      );
    }
    RemoteDelegation? latest;
    for (final row in rows) {
      if (latest == null ||
          row.updatedAt.isAfter(latest.updatedAt) ||
          (row.updatedAt.isAtSameMomentAs(latest.updatedAt) &&
              row.createdAt.isAfter(latest.createdAt))) {
        latest = row;
      }
    }
    if (latest != null && latest.isFailed) {
      return (
        label: 'Last task failed',
        color: tokens.danger,
        working: false,
      );
    }
    return (label: 'Ready', color: tokens.muted, working: false);
  }

  Widget _remoteAgentRow(
    BuildContext context, {
    required RemoteAgentsSession remoteSession,
    required RemoteAgentConfig agent,
    required bool twoPane,
  }) {
    final t = WingTokens.of(context);
    final agentStatus = _remoteAgentStatus(t, remoteSession, agent);
    final description = (agent.card?.description.trim().isNotEmpty ?? false)
        ? agent.card!.description.trim()
        : (agent.card?.name.trim().isNotEmpty ?? false)
        ? agent.card!.name.trim()
        : (agent.url ?? '');
    final profilesSummary = agent.allowedProfiles.isEmpty
        ? 'No profiles allowed'
        : 'Allowed: ${agent.allowedProfiles.join(', ')}';

    return card(
      identity: 'remote-agent-row-${agent.agent}',
      main: StudioButtonPress(
        child: InkWell(
          onTap: () {
            if (twoPane) {
              setState(() {
                _selectedRemoteAgentName = agent.agent;
                _selectedIsRemote = true;
              });
            } else {
              unawaited(_openRemoteAgentDetail(remoteSession, agent));
            }
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            agent.agent,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                          ),
                          AdminStatusPill(
                            label: agentStatus.label,
                            color: agentStatus.color,
                          ),
                        ],
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.45,
                            color: t.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                RemoteAgentAvatar(
                  name: agent.agent,
                  appearance: agent.appearance,
                  imageBytes: remoteSession.avatarFor(agent.agent),
                  size: 48,
                  badgeSurfaceColor: t.raised,
                ),
              ],
            ),
          ),
        ),
      ),
      footer: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            if (agentStatus.working) ...[
              StudioWorkingIndicator.independent(
                label: 'Working',
                size: 13,
                color: t.running,
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                profilesSummary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: t.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideRemoteAgentInspector(
    BuildContext context,
    RemoteAgentsSession? remoteSession,
    RemoteAgentConfig? agent, {
    required bool supportsInspector,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    if (remoteSession == null || agent == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(WingSpacing.xl),
          child: Text(
            'Select a remote agent to inspect its connection, profile access, and delegations.',
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return SingleChildScrollView(
      key: ValueKey('remote-wide-inspector-${agent.agent}'),
      padding: const EdgeInsets.all(WingSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RemoteAgentAvatar(
                name: agent.agent,
                appearance: agent.appearance,
                imageBytes: remoteSession.avatarFor(agent.agent),
                size: 56,
              ),
              const SizedBox(width: WingSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(agent.agent, style: theme.textTheme.headlineSmall),
                    if (agent.url != null && agent.url!.isNotEmpty)
                      Text(
                        agent.url!,
                        style: tokens.typography.mono.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: WingSpacing.md),
          Wrap(
            spacing: WingSpacing.sm,
            runSpacing: WingSpacing.sm,
            children: [
              StudioButtonPress(
                child: FilledButton.tonal(
                  onPressed: () => _openRemoteAgentDetail(remoteSession, agent),
                  child: const Text('Open remote agent details'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
  Widget status(String label) {
    final t = WingTokens.of(context);
    final running = label == 'Running' || label == 'Group running';
    final active = running || label == 'Needs input';
    final c = label == 'Needs input'
        ? t.warning
        : running
        ? t.running
        : t.muted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (active) ...[
          if (running)
            StudioWorkingIndicator.independent(label: label, size: 14, color: c)
          else
            Icon(Icons.chat_bubble_outline, size: 14, color: c),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(label, style: TextStyle(fontSize: 12, color: c)),
        ),
      ],
    );
  }

  Widget card({
    required String identity,
    required Widget main,
    required Widget footer,
  }) {
    final t = WingTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        key: ValueKey(identity),
        color: t.raised,
        shape: RoundedRectangleBorder(
          borderRadius: WingRadius.card,
          side: BorderSide(color: t.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            main,
            Container(
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  t.muted.withValues(alpha: .04),
                  t.raised,
                ),
                border: Border(top: BorderSide(color: t.border)),
              ),
              child: footer,
            ),
          ],
        ),
      ),
    );
  }

  Widget _botRow(
    BuildContext context,
    BotRecord bot,
    bool busy, {
    AgentCatalogSnapshot? catalogSnapshot,
    String? catalogConnectionIdentity,
  }) {
    final t = WingTokens.of(context);
    final key = GlobalKey();
    final label = _botPresenceLabel(bot.presence);
    final matchesCatalogServer =
        catalogConnectionIdentity != null &&
        bot.scope.connectionIdentity == catalogConnectionIdentity;
    final installedCopy = matchesCatalogServer
        ? catalogSnapshot?.copyByProfileName(bot.profile.name)
        : null;
    final catalogHasUpdate =
        installedCopy != null &&
        (catalogSnapshot?.hasUpdateForCopy(installedCopy) ?? false);
    return card(
      identity: 'bot-${bot.id}',
      main: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: StudioButtonPress(
                child: InkWell(
                  onTap: busy ? null : () => _open(bot),
                  onLongPress: busy
                      ? null
                      : () => _botMenu(key.currentContext!, bot),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Text(
                            bot.title,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                          ),
                          if (bot.pinned)
                            Tooltip(
                              message: 'Pinned',
                              child: Icon(
                                Icons.push_pin_outlined,
                                size: 13,
                                color: t.muted,
                              ),
                            ),
                          if (installedCopy?.isRecalled == true)
                            AdminStatusPill(
                              label: 'Recalled',
                              color: t.danger,
                            )
                          else if (catalogHasUpdate)
                            AdminStatusPill(
                              label: 'Update',
                              color: t.warning,
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        bot.preview.isEmpty
                            ? 'Start a conversation'
                            : bot.preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: t.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 56,
              height: 56,
              child: StudioButtonPress(
                child: IconButton(
                  tooltip: 'Edit name & appearance for ${bot.title}',
                  padding: const EdgeInsets.all(4),
                  onPressed: busy ? null : () => _editAppearance(bot),
                  icon: LiveBotAvatar(
                    bot: bot,
                    name: bot.profile.name,
                    size: 48,
                    // The footer owns work feedback; the face keeps identity motion.
                    mood: bot.presence == BotPresence.needsInput
                        ? BotAvatarMood.think
                        : BotAvatarMood.idle,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      footer: Padding(
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          children: [
            Expanded(child: status(label)),
            if (installedCopy != null && _marketplaceFactory() != null)
              StudioButtonPress(
                child: IconButton(
                  key: ValueKey('bot-catalog-setup-${bot.profile.name}'),
                  tooltip: catalogHasUpdate
                      ? 'Review catalog update for ${bot.title}'
                      : 'Review catalog setup for ${bot.title}',
                  onPressed: busy
                      ? null
                      : () => unawaited(
                          _openMarketplace(
                            initialCatalogId: installedCopy.id,
                            initialSetupProfile: bot.profile.name,
                          ),
                        ),
                  icon: Icon(
                    catalogHasUpdate
                        ? Icons.system_update_alt
                        : Icons.account_balance_outlined,
                    size: 18,
                    color: catalogHasUpdate ? t.warning : t.muted,
                  ),
                ),
              ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.textScalerOf(context).scale(16) >= 24
                    ? 100
                    : 110,
              ),
              child: Text(
                bot.instance,
                style: TextStyle(fontSize: 11, color: t.muted),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                key: key,
                tooltip: 'Actions for ${bot.title}',
                onPressed: busy
                    ? null
                    : () => _botMenu(key.currentContext!, bot),
                icon: const Icon(Icons.more_horiz),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupRow(BuildContext context, BotGroup group, bool busy) {
    final t = WingTokens.of(context);
    final key = GlobalKey();
    return card(
      identity: 'group-${group.key}',
      main: StudioButtonPress(
        child: InkWell(
          onTap: busy
              ? null
              : () {
                  if (WingWindowLayout.of(context).isTwoPane) {
                    setState(() => _selectedGroupId = group.id);
                  } else {
                    _openGroup(group);
                  }
                },
          onLongPress: busy
              ? null
              : () => _groupMenu(key.currentContext!, group),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            group.name,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                          ),
                          if (group.pinned)
                            Tooltip(
                              message: 'Pinned',
                              child: Icon(
                                Icons.push_pin_outlined,
                                size: 13,
                                color: t.muted,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Agent group · ${group.members.length}',
                        style: TextStyle(fontSize: 11, color: t.muted),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        group.preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: t.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Edit group ${group.name}',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: busy ? null : () => _editGroup(group),
                    icon: BotGroupIdentity(
                      group: group,
                      bots: widget.session.state.bots,
                      size: 48,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      footer: Padding(
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          children: [
            Expanded(
              child: status(
                group.blocked
                    ? 'Needs input'
                    : group.working
                    ? 'Running'
                    : 'Ready',
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.textScalerOf(context).scale(16) >= 24
                    ? 100
                    : 110,
              ),
              child: Text(
                group.instance,
                style: TextStyle(fontSize: 11, color: t.muted),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                key: key,
                tooltip: 'Actions for ${group.name}',
                onPressed: busy
                    ? null
                    : () => _groupMenu(key.currentContext!, group),
                icon: const Icon(Icons.more_horiz),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideBotInspector(
    BuildContext context,
    BotRecord? bot,
    bool busy, {
    required bool supportsInspector,
  }) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    if (bot == null) {
      return Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(WingSpacing.xl),
              child: Text(
                'Select an agent to view its status and quick controls.',
                style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          if (supportsInspector)
            Positioned(
              top: WingSpacing.sm,
              right: WingSpacing.sm,
              child: AdaptiveInspectorToggleButton(
                open: _inspectorOpen,
                onToggle: _toggleInspector,
                tooltip: _inspectorOpen
                    ? 'Hide live & routines pane'
                    : 'Show live & routines pane',
              ),
            ),
        ],
      );
    }
    final repository = widget.session.repository(bot.scope.connectionIdentity);
    final server = repository.server;
    final presenceLabel = _botPresenceLabel(bot.presence);
    return SingleChildScrollView(
      key: ValueKey('bots-wide-inspector-${bot.id}'),
      padding: const EdgeInsets.all(WingSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LiveBotAvatar(
                bot: bot,
                name: bot.profile.name,
                size: 64,
                mood: bot.presence == BotPresence.needsInput
                    ? BotAvatarMood.think
                    : BotAvatarMood.idle,
              ),
              const SizedBox(width: WingSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(bot.title, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 2),
                    Text(
                      '${bot.instance} · ${bot.profile.name}',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    status(presenceLabel),
                  ],
                ),
              ),
              if (supportsInspector)
                AdaptiveInspectorToggleButton(
                  open: _inspectorOpen,
                  onToggle: _toggleInspector,
                  tooltip: _inspectorOpen
                      ? 'Hide live & routines pane'
                      : 'Show live & routines pane',
                ),
            ],
          ),
          const SizedBox(height: WingSpacing.lg),
          Wrap(
            spacing: WingSpacing.xs,
            runSpacing: WingSpacing.xs,
            children: [
              StudioButtonPress(
                child: IconButton.filled(
                  key: const ValueKey('bots-inspector-open-chat'),
                  tooltip: 'Open chat with ${bot.title}',
                  icon: const Icon(Icons.chat_bubble_outline),
                  onPressed: busy ? null : () => widget.onOpenChat(bot),
                ),
              ),
              StudioButtonPress(
                child: IconButton.filledTonal(
                  key: const ValueKey('bots-inspector-screen'),
                  tooltip: 'View screen',
                  icon: const Icon(Icons.desktop_windows_outlined),
                  onPressed: busy
                      ? null
                      : () => _openScreen(
                          bot,
                          createSession: () =>
                              BotScreenSession(repository, bot),
                        ),
                ),
              ),
              StudioButtonPress(
                child: IconButton.filledTonal(
                  key: const ValueKey('bots-inspector-appearance'),
                  tooltip: 'Edit name & appearance for ${bot.title}',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: busy ? null : () => _editAppearance(bot),
                ),
              ),
              if (server != null)
                StudioButtonPress(
                  child: IconButton.filledTonal(
                    key: const ValueKey('bots-inspector-settings'),
                    tooltip: 'Agent settings',
                    icon: const Icon(Icons.tune_outlined),
                    onPressed: busy
                        ? null
                        : () => _push(
                            BotSettingsScreen(
                              onOpenConnectionDraft: widget.onOpenConnectionDraft,
                              profile: server.profile(bot.profile.name),
                              bot: bot,
                              session: widget.session,
                            ),
                          ),
                  ),
                ),
              StudioButtonPress(
                child: IconButton.filledTonal(
                  key: const ValueKey('bots-inspector-pin'),
                  tooltip: bot.pinned ? 'Unpin' : 'Pin',
                  icon: Icon(
                    bot.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  ),
                  onPressed: busy
                      ? null
                      : () => widget.session.setPinned(bot, canUse: _canUse),
                ),
              ),
            ],
          ),
          if ((bot.profile.description ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: WingSpacing.lg),
            Container(
              padding: const EdgeInsets.all(WingSpacing.md),
              decoration: BoxDecoration(
                color: tokens.raised,
                borderRadius: WingRadius.card,
                border: Border.all(color: tokens.border),
              ),
              child: viewportSelection(
                SelectableText(bot.profile.description!.trim(), selectionWidthStyle: .tight),
              ),
            ),
          ],
          if (bot.preview.trim().isNotEmpty) ...[
            const SizedBox(height: WingSpacing.md),
            Text('Latest activity', style: theme.textTheme.labelMedium),
            const SizedBox(height: WingSpacing.xs),
            Container(
              padding: const EdgeInsets.all(WingSpacing.md),
              decoration: BoxDecoration(
                color: tokens.raised,
                borderRadius: WingRadius.card,
                border: Border.all(color: tokens.border),
              ),
              child: viewportSelection(SelectableText(bot.preview.trim(), selectionWidthStyle: .tight)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWideGroupInspector(
    BuildContext context,
    BotGroup? group,
    bool busy, {
    required bool supportsInspector,
  }) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    if (group == null) {
      return Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(WingSpacing.xl),
              child: Text(
                'Select a group to inspect its members and actions.',
                style: theme.textTheme.bodyMedium?.copyWith(color: tokens.muted),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          if (supportsInspector)
            Positioned(
              top: WingSpacing.sm,
              right: WingSpacing.sm,
              child: AdaptiveInspectorToggleButton(
                open: _inspectorOpen,
                onToggle: _toggleInspector,
                tooltip: _inspectorOpen
                    ? 'Hide group activity pane'
                    : 'Show group activity pane',
              ),
            ),
        ],
      );
    }
    return SingleChildScrollView(
      key: ValueKey('groups-wide-inspector-${group.id}'),
      padding: const EdgeInsets.all(WingSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(group.name, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 2),
                    Text(group.instance, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              if (supportsInspector)
                AdaptiveInspectorToggleButton(
                  open: _inspectorOpen,
                  onToggle: _toggleInspector,
                  tooltip: _inspectorOpen
                      ? 'Hide group activity pane'
                      : 'Show group activity pane',
                ),
            ],
          ),
          const SizedBox(height: WingSpacing.md),
          Wrap(
            spacing: WingSpacing.xs,
            runSpacing: WingSpacing.xs,
            children: [
              StudioButtonPress(
                child: IconButton.filled(
                  key: const ValueKey('groups-inspector-open'),
                  tooltip: 'Open discussion',
                  icon: const Icon(Icons.forum_outlined),
                  onPressed: busy ? null : () => _openGroup(group),
                ),
              ),
              StudioButtonPress(
                child: IconButton.filledTonal(
                  key: const ValueKey('groups-inspector-edit'),
                  tooltip: 'Edit group',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: busy ? null : () => _editGroup(group),
                ),
              ),
              StudioButtonPress(
                child: IconButton.filledTonal(
                  key: const ValueKey('groups-inspector-pin'),
                  tooltip: group.pinned ? 'Unpin' : 'Pin to top',
                  icon: Icon(
                    group.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  ),
                  onPressed: busy
                      ? null
                      : () => widget.session.setGroupPinned(
                          group,
                          canUse: _canUse,
                        ),
                ),
              ),
            ],
          ),
          if (group.members.isNotEmpty) ...[
            const SizedBox(height: WingSpacing.lg),
            Text(
              'Members (${group.members.length})',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: WingSpacing.sm),
            Wrap(
              spacing: WingSpacing.sm,
              runSpacing: WingSpacing.sm,
              children: [
                for (final member in group.members)
                  Chip(label: Text(member.name)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBotRightInspectorPane(
    BuildContext context,
    BotRecord? bot,
    bool busy,
    WingWindowLayout windowLayout,
  ) {
    final tokens = WingTokens.of(context);
    if (bot == null) {
      return AdaptiveInspectorPane(
        key: const ValueKey('bots-right-inspector-empty'),
        title: 'Live & routines',
        width: windowLayout.inspectorPaneWidth,
        onClose: () => setState(() => _inspectorOpen = false),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.lg),
            child: Text(
              'Select an agent to inspect its routines, screen, and profile.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: tokens.muted),
            ),
          ),
        ),
      );
    }
    final repository = widget.session.repository(bot.scope.connectionIdentity);
    final server = repository.server;
    final profileAdmin = server?.profile(bot.profile.name);
    final presenceLabel = _botPresenceLabel(bot.presence);
    final modelLabel = (bot.profile.model ?? '').trim().isNotEmpty
        ? bot.profile.model!.trim()
        : 'Default';
    final providerLabel = (bot.profile.provider ?? '').trim();

    return AdaptiveInspectorPane(
      key: ValueKey('bots-right-inspector-${bot.id}'),
      title: 'Live & routines',
      width: windowLayout.inspectorPaneWidth,
      onClose: () => setState(() => _inspectorOpen = false),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          AdaptiveInspectorSection(
            title: 'Agent routines',
            trailing: StudioButtonPress(
              child: IconButton(
                key: const ValueKey('bots-inspector-open-routines'),
                icon: const Icon(Icons.event_repeat_outlined, size: 18),
                tooltip: 'Open routines',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                onPressed: busy || (widget.onOpenRoutines == null && server == null)
                    ? null
                    : () => _openBotRoutines(bot),
              ),
            ),
            child: _BotRoutinesInspectorSection(
              key: ValueKey('bot-routines-${bot.id}'),
              profile: profileAdmin,
              acquireRoutines: widget.acquireRoutines,
            ),
          ),
          const SizedBox(height: 16),
          AdaptiveInspectorSection(
            title: 'Agent screen',
            trailing: StudioButtonPress(
              child: IconButton(
                key: const ValueKey('bots-inspector-open-screen-pane'),
                icon: const Icon(Icons.desktop_windows_outlined, size: 18),
                tooltip: 'Open screen',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                onPressed: busy ? null : () => _openScreen(bot),
              ),
            ),
            child: AdaptiveInspectorCard(
              padding: EdgeInsets.zero,
              child: StudioButtonPress(
                child: InkWell(
                  key: const ValueKey('bots-inspector-screen-preview'),
                  borderRadius: WingRadius.control,
                  onTap: busy ? null : () => _openScreen(bot),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          height: 84,
                          decoration: BoxDecoration(
                            color: tokens.raised,
                            borderRadius: WingRadius.control,
                            border: Border.all(
                              color: tokens.border.withValues(alpha: 0.75),
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.desktop_windows_outlined,
                                size: 26,
                                color: bot.presence == BotPresence.working ||
                                        bot.presence == BotPresence.groupWorking
                                    ? tokens.running
                                    : tokens.muted,
                              ),
                              const SizedBox(height: 6),
                              status(presenceLabel),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          bot.presence == BotPresence.working ||
                                  bot.presence == BotPresence.groupWorking
                              ? 'Live agent activity detected. Open screen to observe or take control.'
                              : 'Open remote desktop and browser screen for ${bot.title}.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: tokens.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          AdaptiveInspectorSection(
            title: 'Profile & tools',
            trailing:
                widget.onOpenAdministration != null || server != null
                ? StudioButtonPress(
                    child: IconButton(
                      key: const ValueKey('bots-inspector-open-admin'),
                      icon: const Icon(
                        Icons.admin_panel_settings_outlined,
                        size: 18,
                      ),
                      tooltip: 'Open administration',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: busy
                          ? null
                          : () => _openBotAdministration(bot),
                    ),
                  )
                : null,
            child: AdaptiveInspectorCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdaptiveInspectorKeyValue(
                    label: 'Profile',
                    value: bot.profile.name,
                    monospace: true,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Model',
                    value: modelLabel,
                    monospace: true,
                  ),
                  if (providerLabel.isNotEmpty)
                    AdaptiveInspectorKeyValue(
                      label: 'Provider',
                      value: providerLabel,
                    ),
                  AdaptiveInspectorKeyValue(
                    label: 'Host',
                    value: bot.instance,
                    showDivider: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupRightInspectorPane(
    BuildContext tabContext,
    BotGroup? group,
    List<BotRecord> bots,
    bool busy,
    WingWindowLayout windowLayout,
  ) {
    final tokens = WingTokens.of(context);
    if (group == null) {
      return AdaptiveInspectorPane(
        key: const ValueKey('groups-right-inspector-empty'),
        title: 'Group activity',
        width: windowLayout.inspectorPaneWidth,
        onClose: () => setState(() => _inspectorOpen = false),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.lg),
            child: Text(
              'Select a group to inspect its members and status.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: tokens.muted),
            ),
          ),
        ),
      );
    }

    final statusLabel = group.blocked
        ? 'Needs input'
        : group.working
        ? 'Running'
        : 'Ready';
    final statusColor = group.blocked
        ? tokens.warning
        : group.working
        ? tokens.running
        : tokens.muted;

    return AdaptiveInspectorPane(
      key: ValueKey('groups-right-inspector-${group.id}'),
      title: 'Group activity',
      width: windowLayout.inspectorPaneWidth,
      onClose: () => setState(() => _inspectorOpen = false),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          AdaptiveInspectorSection(
            title: 'Group members',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StudioButtonPress(
                  child: IconButton(
                    key: const ValueKey('groups-inspector-pane-open-chat'),
                    icon: const Icon(Icons.forum_outlined, size: 18),
                    tooltip: 'Open group chat',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: busy ? null : () => _openGroup(group),
                  ),
                ),
                StudioButtonPress(
                  child: IconButton(
                    key: const ValueKey('groups-inspector-pane-manage-members'),
                    icon: const Icon(Icons.group_outlined, size: 18),
                    tooltip: 'Manage members',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: busy ? null : () => _editGroup(group),
                  ),
                ),
              ],
            ),
            child: AdaptiveInspectorCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: group.members.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        'No members in this group.',
                        style: TextStyle(fontSize: 12.5, color: tokens.muted),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < group.members.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 1,
                              color: tokens.border.withValues(alpha: 0.45),
                            ),
                          _buildGroupMemberRow(
                            tabContext,
                            group,
                            group.members[i],
                            bots,
                          ),
                        ],
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 16),
          AdaptiveInspectorSection(
            title: 'Group metadata',
            child: AdaptiveInspectorCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdaptiveInspectorKeyValue(label: 'Host', value: group.instance),
                  AdaptiveInspectorKeyValue(
                    label: 'Hosting profile',
                    value: group.scope.profileName,
                    monospace: true,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Members',
                    value: '${group.members.length}',
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Status',
                    value: statusLabel,
                    valueColor: statusColor,
                    showDivider: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupMemberRow(
    BuildContext tabContext,
    BotGroup group,
    BotGroupMember member,
    List<BotRecord> bots,
  ) {
    final tokens = WingTokens.of(context);
    final matchedBot = matchBotGroupMember(group, member, bots);
    final active = group.activeMemberIds.contains(member.id);
    final initial = member.name.trim().isEmpty
        ? '?'
        : member.name.trim().characters.first.toUpperCase();
    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: [
          if (matchedBot != null)
            LiveBotAvatar(
              bot: matchedBot,
              name: matchedBot.profile.name,
              size: 28,
              mood: matchedBot.presence == BotPresence.needsInput
                  ? BotAvatarMood.think
                  : BotAvatarMood.idle,
            )
          else
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: tokens.accent.withValues(alpha: 0.16),
                shape: BoxShape.circle,
                border: Border.all(color: tokens.border),
              ),
              alignment: Alignment.center,
              child: Text(
                initial,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tokens.accent,
                ),
              ),
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  member.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tokens.onSurface,
                  ),
                ),
                Text(
                  '@${member.handle} · ${member.profile}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: tokens.muted),
                ),
              ],
            ),
          ),
          if (active) ...[
            const SizedBox(width: 6),
            StudioWorkingIndicator.independent(
              label: '${member.name} running',
              size: 12,
              color: tokens.running,
            ),
          ],
          if (matchedBot != null) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 16, color: tokens.muted),
          ],
        ],
      ),
    );
    if (matchedBot == null) return rowContent;
    return StudioButtonPress(
      child: InkWell(
        key: ValueKey('group-member-jump-${member.id}'),
        onTap: () => _inspectBotFromGroup(matchedBot),
        child: Tooltip(
          message: 'Inspect ${matchedBot.title}',
          child: rowContent,
        ),
      ),
    );
  }
}

/// Acquires and releases a [ScheduledTasksController] lease for the currently
/// inspected bot in the wide DeX `Live & routines` right pane.
class _BotRoutinesInspectorSection extends StatefulWidget {
  const _BotRoutinesInspectorSection({
    super.key,
    required this.profile,
    this.acquireRoutines,
  });

  final ProfileAdministration? profile;
  final ScheduledTasksController Function(ProfileAdministration profile)?
  acquireRoutines;

  @override
  State<_BotRoutinesInspectorSection> createState() =>
      _BotRoutinesInspectorSectionState();
}

class _BotRoutinesInspectorSectionState
    extends State<_BotRoutinesInspectorSection> {
  ScheduledTasksController? _controller;
  bool _acquiring = false;
  String? _acquireError;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _bindController();
  }

  @override
  void didUpdateWidget(_BotRoutinesInspectorSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile?.scope != widget.profile?.scope ||
        oldWidget.acquireRoutines != widget.acquireRoutines) {
      _releaseController();
      _bindController();
    }
  }

  @override
  void dispose() {
    _releaseController();
    super.dispose();
  }

  void _releaseController() {
    _generation++;
    _acquiring = false;
    _acquireError = null;
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onControllerChanged);
      controller.release();
    }
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _bindController() {
    final profile = widget.profile;
    if (profile == null) return;
    final acquire = widget.acquireRoutines;
    if (acquire != null) {
      _attachController(acquire(profile));
      return;
    }
    final generation = ++_generation;
    _acquiring = true;
    _acquireError = null;
    unawaited(
      ScheduledTasksController.acquireDefault(profile).then(
        (resolved) {
          if (!mounted || generation != _generation) {
            resolved.release();
            return;
          }
          _acquiring = false;
          _acquireError = null;
          _attachController(resolved);
          setState(() {});
        },
        onError: (Object error, StackTrace _) {
          if (!mounted || generation != _generation) return;
          setState(() {
            _acquiring = false;
            _acquireError = 'Could not load routines.';
          });
        },
      ),
    );
  }

  void _attachController(ScheduledTasksController controller) {
    _controller = controller;
    controller.addListener(_onControllerChanged);
    if (controller.tasks == null && !controller.loading) {
      unawaited(controller.refresh());
    }
  }

  Future<void> _toggleTask(ScheduledTask task, TaskActionChoice choice) async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.perform(task, choice.kind);
    } catch (_) {
      // Controller records the error for inline display.
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final profile = widget.profile;
    if (profile == null) {
      return AdaptiveInspectorCard(
        child: Text(
          'Routines unavailable for this connection.',
          style: TextStyle(fontSize: 12.5, color: tokens.muted),
        ),
      );
    }
    final controller = _controller;
    if (_acquireError != null && controller == null && !_acquiring) {
      return AdaptiveInspectorCard(
        child: Row(
          children: [
            Expanded(
              child: Text(
                _acquireError!,
                style: TextStyle(fontSize: 12, color: tokens.danger),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                key: const ValueKey('bot-routines-retry'),
                icon: const Icon(Icons.refresh, size: 18),
                tooltip: 'Retry loading routines',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  setState(() {
                    _releaseController();
                    _bindController();
                  });
                },
              ),
            ),
          ],
        ),
      );
    }
    if (controller == null ||
        ((_acquiring || controller.loading) && controller.tasks == null)) {
      return AdaptiveInspectorCard(
        child: Row(
          children: [
            StudioWorkingIndicator.independent(
              label: 'Loading routines',
              size: 14,
              color: tokens.accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Loading routines…',
                style: TextStyle(fontSize: 12.5, color: tokens.muted),
              ),
            ),
          ],
        ),
      );
    }

    final allTasks = controller.tasks;
    final botTasks = allTasks
        ?.where((task) => task.profileName == profile.name)
        .toList();

    if (controller.error != null && (botTasks == null || botTasks.isEmpty)) {
      return AdaptiveInspectorCard(
        child: Row(
          children: [
            Expanded(
              child: Text(
                controller.error!,
                style: TextStyle(fontSize: 12, color: tokens.danger),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                key: const ValueKey('bot-routines-retry'),
                icon: const Icon(Icons.refresh, size: 18),
                tooltip: 'Retry loading routines',
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(controller.refresh()),
              ),
            ),
          ],
        ),
      );
    }

    if (botTasks == null || botTasks.isEmpty) {
      return AdaptiveInspectorCard(
        child: Text(
          'No scheduled routines for this agent.',
          style: TextStyle(fontSize: 12.5, color: tokens.muted),
        ),
      );
    }

    return AdaptiveInspectorCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < botTasks.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                color: tokens.border.withValues(alpha: 0.45),
              ),
            _buildTaskRow(context, controller, botTasks[i]),
          ],
          if (controller.error != null) ...[
            Divider(height: 1, color: tokens.border.withValues(alpha: 0.45)),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              child: Text(
                controller.error!,
                style: TextStyle(fontSize: 11.5, color: tokens.danger),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTaskRow(
    BuildContext context,
    ScheduledTasksController controller,
    ScheduledTask task,
  ) {
    final tokens = WingTokens.of(context);
    final choice = controller.toggleChoice(task);
    final updating = controller.updating(task.id);
    final subtitle = task.scheduleLabel.isNotEmpty
        ? task.scheduleLabel
        : task.statusLabel;
    final subtitleColor = task.needsAttention
        ? tokens.danger
        : task.running
        ? tokens.running
        : tokens.muted;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: subtitleColor),
                ),
              ],
            ),
          ),
          if (updating)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: StudioWorkingIndicator.independent(
                label: 'Updating ${task.title}',
                size: 13,
                color: tokens.accent,
              ),
            ),
          CompactSwitch(
            key: ValueKey('bot-routine-switch-${task.id}'),
            value: task.enabled,
            semanticLabel:
                '${task.enabled ? 'Pause' : 'Resume'} ${task.title}',
            onChanged: choice != null && choice.enabled && !updating
                ? (_) => unawaited(_toggleTask(task, choice))
                : null,
          ),
        ],
      ),
    );
  }
}

class _RemoteListSkeleton extends StatelessWidget {
  const _RemoteListSkeleton();

  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: Column(
      key: ValueKey('remote-agents-loading-skeleton'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          margin: EdgeInsets.only(bottom: WingSpacing.md),
          child: Padding(
            padding: EdgeInsets.all(WingSpacing.md),
            child: StudioSkeletonBar(height: 14, widthFactor: 0.55),
          ),
        ),
        Card(
          margin: EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StudioSkeletonBar(height: 18, widthFactor: 0.4),
                      SizedBox(height: 8),
                      StudioSkeletonBar(height: 13, widthFactor: 0.78),
                    ],
                  ),
                ),
                SizedBox(width: 12),
                StudioSkeletonBar(height: 48, width: 48, radius: 10),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
