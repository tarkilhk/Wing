import '../widgets/activity/activity_detail_actions.dart';
import '../widgets/tool_activity_details.dart';
import '../widgets/email_draft_card.dart';
import '../widgets/interactive_answer_card.dart';
import '../widgets/live_voice_scope.dart';
import '../widgets/anchored_expansion_tile.dart';
import 'package:url_launcher/url_launcher.dart';
import 'administration/admin_widgets.dart'
    show adminConfirmAction, AdminActionResult;
import 'administration/admin_connector_routes.dart';
import 'administration/admin_health_alerts.dart';
import 'administration/provider_recovery_routes.dart';
import '../models/gateway_approval.dart' show GatewayApprovalChoice;
import '../models/reading_snapshot_message.dart' show MessageReplyQuote;
import '../models/composer_citation.dart';
import '../models/composer_reference.dart';
import '../models/remote_agent.dart';
import '../services/remote_agents_repository.dart';
import '../services/remote_agents_session.dart';
import '../widgets/remote_delegations_panel.dart';
import '../widgets/remote_report_card.dart' show RemoteDelegationSentCardHost;
import '../services/provider_recovery.dart' show normalizeProviderAuthSlug;
import '../widgets/session_origin_cues.dart' show SessionForkCue;
import '../widgets/hosted_connection_request_panel.dart';
import '../widgets/conversation_page.dart';
import '../widgets/turn_failure_view.dart';
import 'git_review_screen.dart';
import '../widgets/composer_citation_strip.dart';
import '../widgets/conversation_composer.dart';
import '../widgets/conversation_reading_scope.dart';
import '../widgets/selection_viewport.dart';
import '../theme/wing_icons.dart';
import '../theme/wing_window_class.dart';
import '../widgets/adaptive_workspace_shell.dart';
import '../widgets/bots_speed_dial_fab.dart';
import '../widgets/health_alerts/health_alerts_scope.dart';
import '../widgets/profile_subagent_panel.dart';
import 'package:wing/core/models/transcript_presentation.dart';
import '../models/transcript_timeline_rail.dart';
import '../widgets/conversation_activity.dart';
import '../widgets/studio_form_actions.dart';
import '../widgets/profile_live_work_dock.dart';
import '../models/scheduled_task.dart';
import '../services/scheduled_task_detail_session.dart';
import '../services/scheduled_tasks_controller.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'bots/bot_group_screen.dart';
import '../models/group_notification.dart';
import '../widgets/recent_conversations/conversation_presentation_scope.dart';
import 'bots/bots_create_screen.dart';
import '../models/recent_conversation.dart';
import '../models/bots.dart';
import 'bots/bot_screen_view.dart';
import 'bots/bot_settings_screen.dart';
import '../services/recent_conversation_session.dart';
import '../services/workspace_recents_session.dart';
import '../widgets/chat_notice_activity_scope.dart';
import '../widgets/recent_conversations/recent_conversation_switcher.dart';
import '../widgets/recent_conversations/conversation_preview.dart';
import '../widgets/wing_app_bar.dart';
import '../widgets/bot_avatar.dart';
import '../widgets/activity/skill_document_viewer.dart';
import '../presentation/skill_document.dart';
import '../models/slash_command.dart';
import '../services/profile_capabilities_session.dart';
import '../models/chat_intelligence.dart';
import '../models/app_preferences.dart';
import '../models/subscription_quota.dart';
import '../widgets/subscription_quota_view.dart';
import 'administration/admin_usage_dashboard.dart';
import '../models/chat_runtime.dart';
import '../services/profile_supervision_session.dart';
import '../widgets/deleted_chat_recovery_notice.dart';
import '../models/chat_list_view.dart';
import '../services/chat_browser_data.dart';
import '../services/chat_outputs_session.dart';
import '../services/completion_diagnostics.dart';
import '../models/transcript_timeline.dart';
import '../models/transcript_message.dart';
import '../models/profile_session_key.dart';
import '../models/wing_plugin.dart';
import '../models/hermes_profile.dart';
import 'package:wing/core/models/model_choice.dart';
import '../models/side_question_delivery.dart';
import '../services/workspace_connection_failure.dart';
import '../services/attachment_draft_service.dart';
import '../widgets/server_connection_label.dart';
import '../widgets/workspace_picker.dart';
import '../widgets/workspace_profile_navigation.dart';
import '../models/connection.dart';
import '../widgets/studio_error.dart';
import '../widgets/workspace_connection_status.dart';
import 'dart:async';
import '../widgets/mention_suggestions.dart';

import 'package:flutter/material.dart';
import 'chat_account_usage_screen.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import '../services/background_monitoring_service.dart';
import 'package:flutter/services.dart';

import '../services/profile_workspace_controller.dart';
import '../services/server_connection_status.dart';
import '../models/chat_reading.dart';
import '../services/image_clipboard.dart';
import '../widgets/image_paste_menu.dart';
import '../models/composer_action.dart';
import '../widgets/composer_action_button.dart';
import '../widgets/saved_prompt_edit_sheet.dart';
import 'server_files_screen.dart';
import '../widgets/composer_attachment_tile.dart';
import '../presentation/attachment_preview_image.dart';
import '../services/transcript_resource_session.dart';
import '../widgets/profile_message.dart';
import '../widgets/profile_activity_tabs.dart';
import '../widgets/profile_queued_messages.dart';
import '../models/composer_work.dart';
import '../models/answer_versions.dart';
import '../models/chat_output.dart';
import '../models/gateway_insight.dart';
import '../models/library_item.dart';
import '../services/conversation_export_session.dart';
import '../services/workspace_library_session.dart';
import '../widgets/conversation_export_sheet.dart';
import 'administration/connection_scheduled_tasks_page.dart';
import 'workspace_library_screen.dart';
import '../widgets/answer_actions.dart';
import '../widgets/gateway_approval_panel.dart';
import '../widgets/gateway_sensitive_prompt_panel.dart';
import '../widgets/gateway_clarify_dialog.dart';
import '../widgets/chat_find_sheet.dart';
import '../theme/profile_workspace_theme.dart';
import '../theme/app_preferences_rendering.dart';
import '../services/app_preferences.dart';
import '../theme/wing_theme.dart';
import '../widgets/chat_intelligence_picker.dart';
import '../widgets/chat_model_confirmation.dart';
import '../widgets/context_ring.dart';
import '../widgets/profile_goal_panel.dart';
import '../widgets/profile_background_work_panel.dart';
import '../widgets/slash_command_suggestions.dart';
import '../widgets/side_question_delivery_card.dart';
import 'profile_workspace_browser.dart';
import 'profile_project_actions.dart';
import 'profile_row_actions.dart';
import 'profile_transcript.dart';
import 'chat_outputs_screen.dart';
import '../widgets/app_drawer.dart';
import '../services/profile_plugins_session.dart';
import 'bots/bots_content.dart';
import 'bots/remote_agent_detail_screen.dart';
import '../services/bots_session.dart';
import '../models/bot_delivery.dart';
import '../services/bot_deliveries_session.dart';
import '../widgets/bot_deliveries_panel.dart';
import '../services/bots_repository.dart';
import 'app_settings_content.dart';
import 'analytics_content.dart';
import 'workspace_overview_content.dart';
import '../controllers/voice_input_controller.dart';
import '../widgets/voice_input_activity.dart';
import '../models/voice_processing_settings.dart';
import '../controllers/voice_output_controller.dart';
import '../services/android_voice.dart';
import '../services/voice_preferences_session.dart';
import 'administration/voice_settings_navigation.dart';
import 'administration/provider_access_navigation.dart';

/// Phone workspace with profile selection outside the conversation.
/// Network work and drafts belong to the application controller.
class ProfileWorkspaceScreen extends StatefulWidget {
  final ProfileWorkspaceController controller;
  final bool initialQuickChat;
  final bool initialSearchChats;
  final Future<void> Function()? enableNotifications;
  final ValueListenable<BackgroundMonitoringState>? backgroundMonitoringState;
  final Future<void> Function()? retryBackgroundMonitoring;
  final Future<void> Function()? openMonitoringBatterySettings;
  final VoidCallback? onConnections;
  final Widget Function(BuildContext, VoidCallback onRestored)?
  configurationActions;
  final List<SavedConnection> Function()? savedConnections;
  final Future<void> Function(SavedConnection, AppDestination)?
  onSelectConnection;
  final VoidCallback? onPreferencesChanged;
  final Future<void> Function(ProfileSessionKey)? onCapturePhoto;
  final Future<void> Function(BotGroup)? onCaptureGroupPhoto;
  final BotGroup? initialGroup;
  final GroupNotificationTarget? initialNotificationGroup;
  final bool Function()? initialNotificationGroupCanUse;
  final ValueChanged<Object>? onInitialNotificationGroupError;
  final AppDestination initialDestination;
  final VoiceDevice? voiceDevice;
  final BotsSession Function()? createBotsSession;
  final RemoteAgentsSession Function(ProfileChat chat)?
  createRemoteAgentsSession;
  final ValueChanged<String>? onOpenRemoteAgent;
  final Future<void> Function(ProfileSessionKey, bool Function())?
  onOpenBotChat;
  final ProfileSessionKey? initialBotSession;
  final BotRecord? initialBot;
  final ScheduledTaskInvestigationRequest? initialInvestigation;
  final WorkspaceRecentsSession? sharedRecents;
  final ValueChanged<AppDestination>? onLeaveDetour;
  const ProfileWorkspaceScreen({
    super.key,
    required this.controller,
    this.initialQuickChat = false,
    this.initialSearchChats = false,
    this.enableNotifications,
    this.backgroundMonitoringState,
    this.retryBackgroundMonitoring,
    this.openMonitoringBatterySettings,
    this.onConnections,
    this.configurationActions,
    this.savedConnections,
    this.onSelectConnection,
    this.onPreferencesChanged,
    this.onCapturePhoto,
    this.onCaptureGroupPhoto,
    this.initialGroup,
    this.initialNotificationGroup,
    this.initialNotificationGroupCanUse,
    this.onInitialNotificationGroupError,
    this.initialDestination = AppDestination.chats,
    this.voiceDevice,
    this.createBotsSession,
    this.createRemoteAgentsSession,
    this.onOpenRemoteAgent,
    this.onOpenBotChat,
    this.initialBotSession,
    this.initialBot,
    this.initialInvestigation,
    this.sharedRecents,
    this.onLeaveDetour,
  });
  @override
  ProfileWorkspaceScreenState createState() => ProfileWorkspaceScreenState();
}

class ProfileWorkspaceScreenState extends State<ProfileWorkspaceScreen>
    with WidgetsBindingObserver {
  ProfileWorkspaceController get controller => widget.controller;
  BotsSession? _botsOwner;
  WorkspaceRecentsSession? _recentsOwner;
  WorkspaceLibrarySession? _librarySession;
  String? _routinesInitialProfile;
  int _routinesRevision = 0;
  BotsViewState _botsView = const BotsViewState();
  BotsViewState _groupsView = const BotsViewState();
  String? _selectedBotId;
  final _botsSpeedDial = BotsSpeedDialController();
  final _senderAppearances =
      <(ProfileSessionKey, String), Future<BotRecord?>>{};
  int _conversationNavigation = 0;
  String? _pendingChatTitle;
  WorkspaceScope? _pendingChatScope;
  String _pendingChatLoadingLabel = 'Opening chat';
  BotRecord? _pendingBot;
  String? _pendingChatError;
  Future<void> Function()? _retryChatEntry;
  WorkspaceRecentsSession? get _borrowedRecents => widget.sharedRecents;
  BotsSession get _bots {
    if (_borrowedRecents case final borrowed?) return borrowed.bots;
    if (_botsOwner == null) {
      final bots = _botsOwner =
          widget.createBotsSession?.call() ??
          BotsSession(
            (canUse) async => [
              BotsRepository.forServer(
                controller.healthSession().server,
                groupObservations: controller.groupObservations,
              ),
            ],
          );
      _recentsOwner = WorkspaceRecentsSession(
        controller,
        bots,
        foreground: _appIsActive,
      );
    }
    return _botsOwner!;
  }

  WorkspaceRecentsSession get _recents {
    if (_borrowedRecents case final borrowed?) return borrowed;
    _bots;
    return _recentsOwner!;
  }

  RemoteAgentsSession? _hostRemoteAgents;
  String? _hostRemoteAgentsIdentity;
  final _transcriptController = ConversationTranscriptController();

  void _releaseHostRemoteAgents() {
    _hostRemoteAgents?.dispose();
    _hostRemoteAgents = null;
    _hostRemoteAgentsIdentity = null;
  }

  RemoteAgentsSession? _ensureHostRemoteAgents() {
    if (!controller.hasAdministrationTransport) {
      _releaseHostRemoteAgents();
      return null;
    }
    final identity = controller.connectionIdentity;
    if (_hostRemoteAgents != null && _hostRemoteAgentsIdentity == identity) {
      return _hostRemoteAgents;
    }
    _releaseHostRemoteAgents();
    _hostRemoteAgentsIdentity = identity;
    _hostRemoteAgents = RemoteAgentsSession(
      repository: RemoteAgentsRepository.forServer(controller.administration()),
    );
    return _hostRemoteAgents;
  }

  void _unwindCoveringRoutes() {
    if (!mounted) return;
    final root = ModalRoute.of(context);
    if (root != null && root.isActive) {
      Navigator.of(context).popUntil((route) => route == root);
    }
  }

  Future<void> _openRemoteAgentDetail(String agentName) async {
    if (widget.onOpenRemoteAgent case final external?) {
      external(agentName);
      return;
    }
    final chat = controller.current?.chat;
    final injected =
        chat != null ? widget.createRemoteAgentsSession?.call(chat) : null;
    final session = injected ?? _ensureHostRemoteAgents();
    if (session == null) return;
    final ownsSession = injected != null;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => RemoteAgentDetailScreen(
            agentName: agentName,
            session: session,
            onOpenDeployWing: _openDeployWingForProfile,
            onEnableToolsetForProfile: _enableWingToolsetForProfile,
            onDelegateVia: _delegateViaRemoteAgent,
            onOpenDelegationChat: _openRemoteDelegationChat,
          ),
        ),
      );
    } finally {
      if (ownsSession) session.dispose();
    }
  }

  void _openWingCompanionHostSettings() {
    _unwindCoveringRoutes();
    unawaited(
      _run(() async {
        if (controller.current?.scope.profileName != 'default') {
          await controller.switchProfile('default');
        }
        if (mounted) {
          _selectDestination(AppDestination.administration);
        }
      }),
    );
  }

  void _openDeployWingForProfile(String profileName) {
    _unwindCoveringRoutes();
    unawaited(
      _run(() async {
        if (controller.current?.scope.profileName != profileName) {
          await controller.switchProfile(profileName);
        }
        if (mounted) {
          _selectDestination(AppDestination.administration);
        }
      }),
    );
  }

  Future<bool> _enableWingToolsetForProfile(
    String profileName,
    String toolset,
  ) async {
    if (!controller.hasAdministrationTransport) return false;
    final plugins = ProfilePluginsSession(
      controller.administration().profile(profileName),
    );
    try {
      await plugins.loadWingCards(forceRefresh: true);
      return await plugins.toggleWingToolset(toolset, true);
    } finally {
      plugins.dispose();
    }
  }

  Future<void> _delegateViaRemoteAgent(
    String profileName,
    String agentName,
  ) async {
    _unwindCoveringRoutes();
    final scope = WorkspaceScope(
      connectionId: controller.connection.id,
      connectionIdentity: controller.connectionIdentity,
      profileName: profileName,
    );
    final token = composerAgentToken(agentName);
    await _openDraftChat(
      scope,
      '$token ',
      title: 'Delegate to $agentName',
      label: 'Opening delegation chat',
      recovery: 'Reopen Remote agents and try again.',
      reference: ComposerReference(
        kind: ComposerReferenceKind.remoteAgent,
        token: token,
        target: agentName,
      ),
    );
  }

  Future<void> _openRemoteDelegationChat(RemoteDelegation delegation) async {
    _unwindCoveringRoutes();
    final scope = WorkspaceScope(
      connectionId: controller.connection.id,
      connectionIdentity: controller.connectionIdentity,
      profileName: delegation.originProfile,
    );
    final key = ProfileSessionKey(scope, delegation.sessionId);
    await _openConversationDestination(
      (_) async => key,
      title: 'Delegation · ${delegation.agent}',
      label: 'Opening conversation',
      owner: scope,
      resumeStoredChat: true,
      origin: _destination,
    );
  }

  Future<void> _openProfileBotChat(String profile) async {
    if (_destination != AppDestination.chats ||
        controller.current?.chat != null) {
      return;
    }
    final scope = WorkspaceScope(
      connectionId: controller.connection.id,
      connectionIdentity: controller.connectionIdentity,
      profileName: profile,
    );
    await _openConversationDestination(
      (current) => _bots.openProfile(scope, canUse: current),
      title: 'Agent chat',
      label: 'Opening agent chat',
      owner: scope,
      resumeStoredChat: true,
      origin: AppDestination.chats,
    );
  }

  Future<void> _openBotChat(
    ProfileSessionKey key, {
    AppDestination origin = AppDestination.bots,
  }) => _openConversationDestination(
    (_) async => key,
    title: 'Agent chat',
    label: 'Opening agent chat',
    owner: key.workspace,
    resumeStoredChat: true,
    origin: origin,
  );

  Future<void> _openBot(
    BotRecord bot, {
    AppDestination origin = AppDestination.bots,
    AppDestination? returnOrigin,
  }) => _openConversationDestination(
    (current) => _bots.open(bot, canUse: current),
    title: bot.title,
    label: 'Opening agent chat',
    owner: bot.scope,
    resumeStoredChat: true,
    bot: bot,
    origin: origin,
    returnOrigin: returnOrigin,
  );

  /// Admit the chat destination synchronously, before creation/history/send I/O.
  Future<void> openTaskInvestigation(
    ScheduledTaskInvestigationRequest request,
  ) {
    final workspace = controller;
    ScheduledTaskInvestigationSession? investigation;
    return _openConversationDestination(
      (current) => (investigation ??= ScheduledTaskInvestigationSession(
        request,
        workspace,
      )).open(canUse: current),
      title: 'New chat',
      label: 'Opening investigation chat',
      owner: request.owner,
      resumeStoredChat: false,
      origin: _destination,
    );
  }

  Future<void> _openCardsPermissionChat(WingCardsChatRequest request) {
    if (mounted) {
      final root = ModalRoute.of(context);
      if (root != null && root.isActive) {
        Navigator.of(context).popUntil((route) => route == root);
      }
    }
    return _openDraftChat(
      request.owner,
      request.prompt,
      title: 'Cards permission',
      label: 'Opening cards permission chat',
      recovery: 'Reopen Wing plugin settings.',
    );
  }

  void _openConnectionDraft(WorkspaceScope owner, String prompt) {
    if (!mounted) return;
    final root = ModalRoute.of(context);
    if (root == null || !root.isActive) return;
    Navigator.of(context).popUntil((route) => route == root);
    unawaited(
      _openDraftChat(
        owner,
        prompt,
        title: 'New chat',
        label: 'Opening chat draft',
        recovery: 'Reopen Connections on the original profile.',
      ),
    );
  }

  Future<void> _openDraftChat(
    WorkspaceScope owner,
    String prompt, {
    required String title,
    required String label,
    required String recovery,
    ComposerReference? reference,
  }) {
    final workspace = controller;
    ProfileChat? prepared;
    return _openConversationDestination(
      (current) async {
        if (owner.connectionId != workspace.connection.id ||
            owner.connectionIdentity != workspace.connectionIdentity) {
          throw StateError('The connection changed. $recovery');
        }
        prepared ??= await workspace.createBrowserChat(
          profileName: owner.profileName,
          initialDraft: prompt,
          canDispatch: current,
        );
        if (reference != null && current()) {
          await workspace.updateDraft(
            prepared!,
            prompt,
            reference: reference,
          );
        }
        return prepared!.key;
      },
      title: title,
      label: label,
      owner: owner,
      resumeStoredChat: false,
      origin: _destination,
    );
  }

  Future<void> _openApprovedPluginCommandChat(
    WorkspaceScope owner,
    String prompt,
  ) {
    final workspace = controller;
    ProfileChat? prepared;
    var submitted = false;
    return _openConversationDestination(
      (current) async {
        if (owner.connectionId != workspace.connection.id ||
            owner.connectionIdentity != workspace.connectionIdentity) {
          throw StateError('The connection changed. Reopen Agent plugins.');
        }
        if (prepared == null) {
          prepared = await workspace.createBrowserChat(
            profileName: owner.profileName,
            initialDraft: prompt,
            canDispatch: current,
          );
        } else if (prepared!.reading.historyError != null) {
          await workspace.refreshHistory(prepared!);
        }
        if (!current()) throw StateError('Chat opening was cancelled.');
        if (prepared!.reading.historyError case final error?) {
          throw StateError(error);
        }
        if (workspace.switching ||
            workspace.current?.scope != owner ||
            workspace.current?.chat?.key != prepared!.key) {
          throw StateError(
            'Chat saved in ${owner.profileName}. Open it from Chats.',
          );
        }
        if (!submitted) {
          submitted = true;
          await workspace.send(prepared!);
        }
        return prepared!.key;
      },
      title: 'Plugin update',
      label: 'Opening plugin update chat',
      owner: owner,
      resumeStoredChat: false,
      origin: _destination,
    );
  }

  Future<void> _openConversationDestination(
    Future<ProfileSessionKey?> Function(bool Function()) resolve, {
    required String title,
    required String label,
    required WorkspaceScope owner,
    required bool resumeStoredChat,
    BotRecord? bot,
    AppDestination origin = AppDestination.bots,
    AppDestination? returnOrigin,
    bool keepDestination = false,
  }) async {
    if (_destination != origin) return;
    final returnTo = returnOrigin ?? _chatOrigin ?? origin;
    final targetDestination = keepDestination ? origin : AppDestination.chats;
    // Enter before identity, resume or history I/O. The captured visit owns
    // completion; leaving the loading screen retires that navigation.
    if (!keepDestination) {
      _selectDestination(AppDestination.chats);
    } else {
      _activeGroup.value = null;
      _groupRecordingKey = null;
    }
    _chatOrigin = returnTo;
    final navigation = ++_conversationNavigation;
    final workspace = controller;
    bool current() =>
        mounted &&
        identical(controller, workspace) &&
        navigation == _conversationNavigation &&
        _destination == targetDestination;
    setState(() {
      _pendingChatTitle = title;
      _pendingChatScope = owner;
      _pendingChatLoadingLabel = label;
      _pendingBot = bot;
      _pendingChatError = null;
      _retryChatEntry = () => _openConversationDestination(
        resolve,
        title: title,
        label: label,
        owner: owner,
        resumeStoredChat: resumeStoredChat,
        bot: bot,
        origin: targetDestination,
        returnOrigin: returnTo,
        keepDestination: keepDestination,
      );
    });
    _syncRouteVisibility();
    try {
      final key = await resolve(current);
      if (!current()) return;
      if (key == null) {
        throw StateError(
          bot == null
              ? 'Chat could not be opened'
              : _bots.state.errors.lastOrNull ?? 'Agent chat could not be opened',
        );
      }
      if (!controller.owns(key)) {
        final open = widget.onOpenBotChat;
        if (open == null) {
          throw StateError('Open this agent from its saved instance');
        }
        await open(key, current);
        if (current()) throw StateError('Agent chat could not be opened');
        return;
      }
      // Creation already selected and initialized the fresh chat. Stored Bot
      // entries still require their canonical resume/history admission.
      final chat = resumeStoredChat
          ? await controller.openSessionForReading(
              key,
              isCurrentRequest: current,
              onReadingAvailable: (chat) {
                if (!current()) return;
                setState(() {
                  _pendingChatTitle = null;
                  _pendingChatScope = null;
                  _pendingBot = null;
                  _retryChatEntry = null;
                });
                _syncRouteVisibility();
              },
            )
          : controller.notificationChat ?? controller.current?.chat;
      if (!current()) return;
      if (chat == null || (!resumeStoredChat && chat.key != key)) {
        throw StateError('Chat could not be opened');
      }
      setState(() {
        _pendingChatTitle = null;
        _pendingChatScope = null;
        _pendingBot = null;
        _retryChatEntry = null;
      });
      _syncRouteVisibility();
    } catch (error) {
      if (!current()) return;
      setState(
        () => _pendingChatError = error is StateError
            ? error.message.toString()
            : conversationOpeningFailureMessage(error),
      );
    }
  }

  (ProfileWorkspaceController, ChatReadingFocus)? _renderedReadingFocus;
  final _composer = SkillComposerController();
  late final _profileNavigation = WorkspaceProfileNavigation(
    onSelect: (name) {
      _cancelVoice();
      FocusManager.instance.primaryFocus?.unfocus();
      controller.cancelNotificationOpen();
      return controller.switchProfile(
        name,
        resetNavigation: _destination == AppDestination.chats,
      );
    },
  );
  final _composerFocus = FocusNode();
  final _chatSearchFocus = FocusNode();
  _SteerError? _steerError;
  final _queuedEditErrors = <ProfileSessionKey, String>{};
  final _traceResources = <TranscriptResourceSession>{};
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  int _settingsRevision = 0;
  String? _analyticsProfileName;
  ProfileSessionKey? _composerKey;
  Future<BotRecord?>? _conversationBot;
  ProfileSessionKey? _loadingIntelligence;
  ProfileChat? _promotingMessage;
  final _notificationAnchors = <(ProfileSessionKey, String), GlobalKey>{};
  Widget _notificationAnchor(
    ProfileChat chat,
    String kind,
    String id,
    Widget child,
  ) {
    final key = (chat.key, '$kind:$id');
    return KeyedSubtree(
      key: _notificationAnchors.putIfAbsent(key, GlobalKey.new),
      child: child,
    );
  }

  Map<String, GlobalKey> _chatNotificationAnchors(ProfileChat chat) {
    final ids = <String>[
      if (chat.runtime.error != null &&
          chat.reading.notificationReadTarget?.kind == 'status')
        chat.reading.notificationReadTarget!.identity,
      for (final request in chat.runtime.approvals)
        "approval:${request.requestId}",
      if (chat.runtime.pendingQuestion != null)
        "question:${chat.runtime.pendingQuestion!.requestId}",
      if (chat.runtime.secureInput != null)
        'secure:${chat.runtime.secureInput!.requestId}',
      for (final delivery in chat.sideQuestionDeliveries)
        '${delivery.kind == SideQuestionDeliveryKind.backgroundTask ? 'background' : 'side'}:${delivery.taskId ?? ''}',
    ];
    return {
      for (final id in ids)
        id: _notificationAnchors.putIfAbsent((chat.key, id), GlobalKey.new),
    };
  }

  BotDeliveriesSession? _deliveries;
  ProfileSessionKey? _deliveriesChat;

  void _releaseDeliveries() {
    _deliveries?.removeListener(_deliveriesChanged);
    _deliveries?.dispose();
    _deliveries = null;
    _deliveriesChat = null;
  }

  void _deliveriesChanged() {
    if (mounted) setState(() {});
  }

  void _bindDeliveries(ProfileChat chat, BotRecord? bot) {
    final repository = bot == null
        ? null
        : _bots.availableRepository(bot.scope);
    if (bot == null ||
        repository == null ||
        !bot.describesConversation(chat.key)) {
      _releaseDeliveries();
      return;
    }
    if (_deliveriesChat != chat.key ||
        !identical(_deliveries?.repository, repository)) {
      _releaseDeliveries();
      _deliveriesChat = chat.key;
      _deliveries = BotDeliveriesSession(sender: bot, repository: repository)
        ..addListener(_deliveriesChanged);
    }
    _syncDeliveriesVisibility();
  }

  void _syncDeliveriesVisibility() {
    final chat = controller.notificationChat ?? controller.current?.chat;
    _deliveries?.setActive(
      _hasChatFocus &&
          chat != null &&
          chat.key == _deliveriesChat &&
          !chat.runtime.offline &&
          !chat.runtime.opening &&
          !chat.runtime.reconnecting,
    );
  }

  RemoteAgentsSession? _remoteAgents;
  ProfileSessionKey? _remoteAgentsChat;
  bool _remoteAgentsVisible = false;
  Timer? _remoteAgentsConfigTimer;

  void _releaseRemoteAgents() {
    _remoteAgentsConfigTimer?.cancel();
    _remoteAgentsConfigTimer = null;
    _remoteAgentsVisible = false;
    _remoteAgents?.removeListener(_remoteAgentsChanged);
    _remoteAgents?.dispose();
    _remoteAgents = null;
    _remoteAgentsChat = null;
  }

  void _remoteAgentsChanged() {
    if (mounted) setState(() {});
  }

  void _bindRemoteAgents(ProfileChat chat) {
    if (widget.createRemoteAgentsSession == null &&
        !controller.hasAdministrationTransport) {
      _releaseRemoteAgents();
      return;
    }
    if (_remoteAgentsChat != chat.key || _remoteAgents == null) {
      _releaseRemoteAgents();
      _remoteAgentsChat = chat.key;
      final session =
          (widget.createRemoteAgentsSession?.call(chat) ??
                RemoteAgentsSession(
                  repository: RemoteAgentsRepository.forServer(
                    controller.administration(),
                  ),
                  profile: chat.key.workspace.profileName,
                ))
            ..addListener(_remoteAgentsChanged);
      _remoteAgents = session;
      _remoteAgentsConfigTimer = Timer(Duration.zero, () {
        _remoteAgentsConfigTimer = null;
        if (!mounted ||
            !identical(_remoteAgents, session) ||
            session.disposed ||
            session.pluginUnavailable ||
            session.config != null) {
          return;
        }
        unawaited(session.refreshConfig(explicit: false));
      });
    }
    _syncRemoteAgentsPolling();
  }

  void _syncRemoteAgentsPolling() {
    final session = _remoteAgents;
    if (session == null) return;
    final chat = controller.notificationChat ?? controller.current?.chat;
    final shouldPoll =
        _hasChatFocus &&
        chat != null &&
        chat.key == _remoteAgentsChat &&
        !chat.runtime.offline &&
        !chat.runtime.opening &&
        !chat.runtime.reconnecting &&
        !session.pluginUnavailable;
    if (shouldPoll && !_remoteAgentsVisible) {
      _remoteAgentsVisible = true;
      session.startPolling(
        originProfile: chat.key.workspace.profileName,
        sessionId: chat.key.sessionId,
        activeOnly: true,
      );
    } else if (!shouldPoll && _remoteAgentsVisible) {
      _remoteAgentsVisible = false;
      session.stopPolling();
    }
  }

  RemoteAgentAppearance? _remoteAppearanceFor(String agent) {
    final agents = _remoteAgents?.config?.agents;
    if (agents == null) return null;
    for (final item in agents) {
      if (item.agent == agent) return item.appearance;
    }
    return null;
  }

  Uint8List? _remoteAvatarBytesFor(String agent) =>
      _remoteAgents?.avatarFor(agent);

  Future<void> _checkRemoteDelegation(String requestId, String agent) async {
    final session = _remoteAgents;
    if (session == null) return;
    final result = await session.checkDelegation(requestId);
    if (!mounted) return;
    if (!result.ok && result.error != null) {
      showTransientError(
        context,
        result.error!,
        errorKey: 'check-remote-delegation-$requestId',
      );
    }
  }

  Future<void> _cancelRemoteDelegation(String requestId, String agent) async {
    final session = _remoteAgents;
    if (session == null) return;
    await adminConfirmAction<bool>(
      context,
      'Cancel delegation to $agent?',
      'Requests A2A task cancellation on $agent and stops waiting for its reply.',
      action: 'Cancel delegation',
      actionIcon: Icons.cancel_outlined,
      destructive: true,
      progressLabel: 'Canceling delegation',
      onConfirm: () async {
        final ok = await session.cancelDelegation(requestId);
        if (!ok) {
          return AdminActionResult.failed(
            session.saveError ?? 'Delegation could not be canceled.',
          );
        }
        return const AdminActionResult.completed(true);
      },
    );
  }

  RemoteDelegationSentCardHost _buildRemoteSentCardHost() =>
      RemoteDelegationSentCardHost(
        listenable: _remoteAgents,
        delegationFor: (requestId) => _remoteAgents?.delegationById(requestId),
        isChecking: (requestId) =>
            _remoteAgents?.isCheckingDelegation(requestId) ?? false,
        appearanceFor: _remoteAppearanceFor,
        avatarBytesFor: _remoteAvatarBytesFor,
        onCheckNow: _remoteAgents == null ? null : _checkRemoteDelegation,
        onCancel: _remoteAgents == null ? null : _cancelRemoteDelegation,
        onOpenAgent: _openRemoteAgentDetail,
      );

  void _stageRemoteFollowUp(ProfileChat chat, RemoteFollowUpContext followUp) {
    unawaited(controller.setRemoteFollowUp(chat, followUp));
    _liveWorkDock.currentState?.dismiss();
    _composerFocus.requestFocus();
  }

  void _syncRouteVisibility() {
    controller.setRouteVisibility(this, _hasChatFocus);
    _syncDeliveriesVisibility();
    _syncRemoteAgentsPolling();
    _schedulePendingIntelligenceConfirmation();
  }

  PendingIntelligenceConfirmation? _presentingIntelligenceConfirmation;
  bool _intelligenceConfirmationOpen = false;

  void _schedulePendingIntelligenceConfirmation() {
    if (!mounted || !_hasChatFocus || _intelligenceConfirmationOpen) return;
    final chat = controller.current?.chat;
    final confirmation = chat?.pendingIntelligenceConfirmation;
    if (chat == null ||
        confirmation == null ||
        _presentingIntelligenceConfirmation == confirmation) {
      return;
    }
    _presentingIntelligenceConfirmation = confirmation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_presentPendingIntelligenceConfirmation(chat, confirmation));
    });
  }

  Future<void> _presentPendingIntelligenceConfirmation(
    ProfileChat chat,
    PendingIntelligenceConfirmation confirmation,
  ) async {
    if (!mounted ||
        !_hasChatFocus ||
        _intelligenceConfirmationOpen ||
        controller.current?.chat != chat ||
        chat.pendingIntelligenceConfirmation != confirmation) {
      if (_presentingIntelligenceConfirmation == confirmation) {
        _presentingIntelligenceConfirmation = null;
      }
      return;
    }
    _intelligenceConfirmationOpen = true;
    try {
      final confirmed = await showChatModelConfirmation(
        context,
        message: confirmation.message,
        onConfirm: () {
          final active = chat.pendingIntelligenceConfirmation ?? confirmation;
          return controller.confirmPendingIntelligence(chat, active);
        },
      );
      if (!confirmed && mounted) {
        final active = chat.pendingIntelligenceConfirmation;
        if (active != null && active.runtimeId == confirmation.runtimeId) {
          controller.dismissPendingIntelligenceConfirmation(chat, active);
        }
      }
    } finally {
      _intelligenceConfirmationOpen = false;
      if (_presentingIntelligenceConfirmation == confirmation) {
        _presentingIntelligenceConfirmation = null;
      }
      if (mounted) _schedulePendingIntelligenceConfirmation();
    }
  }

  Future<void> _openTeammateChat(
    BotDeliveriesSession session,
    BotDelivery delivery,
  ) {
    final sender = session.sender;
    final repository = session.repository;
    return _openConversationDestination(
      (_) => repository.existingTeammateChat(sender, delivery.target),
      title: delivery.targetHandle,
      label: 'Opening teammate chat',
      owner: WorkspaceScope(
        connectionId: sender.scope.connectionId,
        connectionIdentity: sender.scope.connectionIdentity,
        profileName: delivery.target,
      ),
      resumeStoredChat: true,
      origin: AppDestination.chats,
    );
  }

  ProfileSupervisionSession? _supervision;
  ProfileChat? _supervisionChat;
  ProfileSupervisionSession _supervisionFor(ProfileChat chat) {
    if (!identical(_supervisionChat, chat) || _supervision?.active != true) {
      _supervision?.dispose();
      _supervisionChat = chat;
      _supervision = ProfileSupervisionSession(
        controller: controller,
        chat: chat,
      );
    }
    return _supervision!;
  }

  void _supervisionWorkspaceChanged() {
    _syncDeliveriesVisibility();
    _syncRemoteAgentsPolling();
    if (_hostRemoteAgents != null &&
        (!controller.hasAdministrationTransport ||
            _hostRemoteAgentsIdentity != controller.connectionIdentity)) {
      _releaseHostRemoteAgents();
    }
    final current = controller.notificationChat ?? controller.current?.chat;
    if (_supervision != null &&
        (!identical(current, _supervisionChat) || !_supervision!.active)) {
      _supervision!.dispose();
      _supervision = null;
      _supervisionChat = null;
    }
  }

  bool _launchingCamera = false;
  late final _voiceInput = VoiceInputController(
    device: widget.voiceDevice ?? AndroidVoice.instance,
  );
  late final _voiceOutput = VoiceOutputController(
    widget.voiceDevice ?? AndroidVoice.instance,
  );

  void _syncVoiceTarget() {
    final target = _activeGroup.value != null ? null : controller.voiceTarget;
    _voiceInput.retainTarget(target);
    _voiceOutput.retainTarget(target);
  }

  void _cancelVoice() {
    unawaited(_voiceInput.cancel().catchError((Object _) {}));
    unawaited(_voiceOutput.stop().catchError((Object _) {}));
  }

  VoidCallback? _hermesSpeechSettingsLink(BuildContext context) {
    final profile = controller.current?.scope.profileName;
    if (profile == null) return null;
    final target = controller.administration().profile(profile);
    final status = controller.connectionStatus;
    return () => unawaited(
      _run(
        () => openProfileVoiceSettings(
          context,
          profile: target,
          connectionStatus: status,
        ),
      ),
    );
  }

  Future<void> _requestDictation(ProfileChat chat) async {
    if (LiveVoiceScope.maybeOf(context)?.session.active == true) return;
    final capture = controller.captureVoiceDraft(chat);
    final selection = _composer.selection;
    _composerFocus.unfocus();
    await _voiceInput.dictate(
      target: chat.key,
      draft: VoiceDraft(
        text: capture.text,
        selectionStart: selection.start,
        selectionEnd: selection.end,
      ),
      settings: () => controller.appPreferences.current.voiceInputSettings,
      stopPlayback: _voiceOutput.stop,
      admitsTarget: (target) => controller.admitsDictation(chat, target),
      admitPresentation: () => mounted && _showsInlineConversation,
      createRemote: (target) => controller.voiceForChat(chat, target),
      applyDraft: (text) => controller.applyVoiceDraft(chat, capture, text),
      onApplied: (result) {
        _composer.value = TextEditingValue(
          text: result.text,
          selection: TextSelection.collapsed(offset: result.selectionEnd),
        );
      },
      onNotice: (message) => showStudioError(context, message),
    );
  }

  Future<void> _requestReadAloud(
    ProfileChat chat,
    Map<String, dynamic> message,
  ) => _voiceOutput.readAloud(
    reply: controller.voiceReply(chat, message),
    settings: () => controller.appPreferences.current.voiceOutputSettings,
    cancelDictation: _voiceInput.cancel,
    admitsTarget: (target) => controller.admitsVoice(chat, target),
    admitPresentation: () =>
        mounted && LiveVoiceScope.maybeOf(context)?.session.active != true,
    createRemote: (target) => controller.voiceForChat(chat, target),
    onNotice: (notice) => showStudioError(context, notice),
  );

  Widget _voiceActivity() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      VoiceInputActivity(context: context, controller: _voiceInput),
      if (_voiceOutput.owner != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                _voiceOutput.preparing ? 'Preparing speech…' : 'Reading aloud',
              ),
              StudioButtonPress(
                child: TextButton(
                  onPressed: _voiceOutput.stop,
                  child: const Text('Stop speech'),
                ),
              ),
            ],
          ),
        ),
      if (_voiceOutput.error != null)
        Padding(
          padding: const EdgeInsets.all(12),
          child: StudioError(_voiceOutput.error!),
        ),
    ],
  );

  bool _canPasteImage(ProfileChat chat) =>
      controller.canAddAttachment(chat) && !_launchingCamera;
  late AppDestination _destination;
  AppDestination? _chatOrigin;
  bool _routeIsCurrent = true;
  bool _appIsActive = true;
  RecentConversationSession? _recentVisit, _pendingRecentVisit;
  final _activeGroup = ValueNotifier<BotGroup?>(null);
  final _recentSwitcher = GlobalKey<RecentConversationSwitcherState>();
  GlobalKey<ProfileLiveWorkDockState> _liveWorkDock = GlobalKey();
  ProfileChat? _recentRenderedChat;
  BotGroup? _recentRenderedGroup;
  String? _groupRecordingKey;
  bool _conversationObscured = false;
  bool _restoreComposerFocus = false;
  final _composerSelections = <ProfileSessionKey, TextSelection>{};

  void _disposeRecentVisit() {
    _pendingRecentVisit?.dispose();
    _pendingRecentVisit = null;
    _recentVisit?.dispose();
    _recentVisit = null;
    _recentRenderedChat = null;
    _recentRenderedGroup = null;
    _groupRecordingKey = null;
    _conversationObscured = false;
    _restoreComposerFocus = false;
    _composerSelections.clear();
  }

  void _replaceRecentVisit(RecentConversationSession visit) {
    if (!identical(_recentVisit, visit)) {
      _recentVisit?.dispose();
      _recentVisit = visit;
    }
  }

  void _selectGroupInVisit(BotGroup group) {
    _groupRecordingKey = null;
    _activeGroup.value = group;
    controller.showList();
    _syncRouteVisibility();
    _syncVoiceTarget();
  }

  void _clearGroupInVisit() {
    _groupRecordingKey = null;
    _activeGroup.value = null;
    _syncRouteVisibility();
    _syncVoiceTarget();
  }

  SavedConnection? _groupConnection(BotGroup group) =>
      group.scope.connectionIdentity == controller.connectionIdentity
      ? controller.connection
      : widget.savedConnections
            ?.call()
            .where((connection) => connection.id == group.scope.connectionId)
            .firstOrNull;

  ServerConnectionStatus? _groupConnectionStatus(BotGroup group) =>
      _bots.repository(group.scope.connectionIdentity).connectionStatus;

  Widget _recentPreview(RecentConversationCard card) {
    final group = card.entry.group;
    return BotAvatarScope(
      session: _bots,
      prepared: true,
      child: ConversationPreview(
        card: card,
        connectionLabel: group?.instance ?? controller.connection.label,
        connectionIcon: group == null
            ? controller.connection.icon
            : _groupConnection(group)?.icon,
        connectionStatus: group == null
            ? controller.connectionStatus
            : _groupConnectionStatus(group),
      ),
    );
  }

  Future<void> _openGroupBotChat(BotRecord bot) async {
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    final returnOrigin = _recentVisit?.modeEnabled == true
        ? AppDestination.activity
        : (_chatOrigin ?? AppDestination.bots);
    _activeGroup.value = null;
    _groupRecordingKey = null;
    _disposeRecentVisit();
    await _openBot(bot, origin: _destination, returnOrigin: returnOrigin);
  }

  Future<void> _openGroupEditorBotChat(
    BuildContext editorContext,
    BotRecord bot,
  ) async {
    if (!mounted ||
        !editorContext.mounted ||
        ModalRoute.isCurrentOf(editorContext) != true) {
      return;
    }
    final editorRoute = ModalRoute.of(editorContext);
    await Navigator.of(editorContext).push<void>(
      MaterialPageRoute(
        builder: (_) => ProfileWorkspaceScreen(
          controller: controller,
          sharedRecents: _recents,
          initialBot: bot,
          onLeaveDetour: (destination) {
            if (destination != AppDestination.bots) {
              _leaveConversation(destination);
              return;
            }
            controller.showList();
            Navigator.of(editorContext).popUntil((route) => route == editorRoute);
          },
          enableNotifications: widget.enableNotifications,
          backgroundMonitoringState: widget.backgroundMonitoringState,
          retryBackgroundMonitoring: widget.retryBackgroundMonitoring,
          openMonitoringBatterySettings: widget.openMonitoringBatterySettings,
          onConnections: widget.onConnections,
          configurationActions: widget.configurationActions,
          savedConnections: widget.savedConnections,
          onSelectConnection: widget.onSelectConnection,
          onPreferencesChanged: widget.onPreferencesChanged,
          onCapturePhoto: widget.onCapturePhoto,
          onCaptureGroupPhoto: widget.onCaptureGroupPhoto,
          voiceDevice: widget.voiceDevice,
          createBotsSession: widget.createBotsSession,
          createRemoteAgentsSession: widget.createRemoteAgentsSession,
          onOpenRemoteAgent: _openRemoteAgentDetail,
          onOpenBotChat: widget.onOpenBotChat,
        ),
      ),
    );
  }

  Future<void> _openRecentGroup(
    BotGroup group, {
    AppDestination origin = AppDestination.activity,
    bool stayInActivity = false,
  }) async {
    final current = origin == AppDestination.activity
        ? (_bots.groupForKey(group.key) ?? group)
        : group;
    _conversationNavigation++;
    _cancelVoice();
    _pendingChatTitle = null;
    _pendingChatScope = null;
    _pendingBot = null;
    _pendingChatError = null;
    _retryChatEntry = null;
    _conversationBot = null;
    _chatOrigin = origin;
    if (!stayInActivity) {
      _destination = AppDestination.chats;
      _botsOwner?.setVisible(false);
    }
    _groupRecordingKey = null;
    _activeGroup.value = current;
    controller.showList();
    final entry = RecentConversationEntry.group(
      current,
      unread: _bots.groupReads.unread(current),
    );
    final fromRecents = origin == AppDestination.activity;
    final visit = fromRecents
        ? controller.recentConversationSession(
            recents: _recents,
            entries: [
              for (final item in _recents.items()) item.conversation,
              if (!_recents.items().any(
                (item) => item.conversation.key == entry.key,
              ))
                entry,
            ],
            activeGroup: _activeGroup,
            onSelectGroup: _selectGroupInVisit,
            onClearGroup: _clearGroupInVisit,
            activity: ChatNoticeActivityScope.of(context),
          )
        : controller.directRecentConversationSession(
            entry: entry,
            recents: _recents,
            activeGroup: _activeGroup,
            onSelectGroup: _selectGroupInVisit,
            onClearGroup: _clearGroupInVisit,
            activity: () => ChatNoticeActivityScope.of(context),
          );
    _replaceRecentVisit(visit);
    _recentRenderedGroup = current;
    _recentRenderedChat = null;
    setState(() {});
    _syncRouteVisibility();
    _syncVoiceTarget();
  }

  Future<void> showNotificationGroup(
    GroupNotificationTarget target,
    bool Function() canUse,
  ) async {
    if (!mounted || !canUse()) return;
    if (target.scope.connectionIdentity != controller.connectionIdentity ||
        target.scope.connectionId != controller.connection.id) {
      throw StateError('Group belongs to another connection');
    }
    if (_activeGroup.value?.key == target.key &&
        _showsInlineConversation &&
        _routeIsCurrent) {
      return;
    }
    await _bots.refresh();
    if (!mounted || !canUse()) return;
    final group = _bots.groupForKey(target.key);
    if (group == null) throw StateError('The shared group is unavailable');
    await _openRecentGroup(group, origin: AppDestination.activity);
  }

  Future<void> _openRecentConversation(
    ProfileRecentChat item,
    List<WorkspaceRecentItem> displayed, {
    bool stayInActivity = false,
  }) => _openConversationDestination(
    (current) async {
      final visit = controller.recentConversationSession(
        recents: _recents,
        entries: displayed.map((item) => item.conversation),
        activeGroup: _activeGroup,
        onSelectGroup: _selectGroupInVisit,
        onClearGroup: _clearGroupInVisit,
        activity: ChatNoticeActivityScope.of(context),
      );
      _pendingRecentVisit = visit;
      final opened = await visit.select(RecentConversationKey.chat(item.key));
      if (!current() || _pendingRecentVisit != visit) {
        visit.dispose();
        return null;
      }
      _pendingRecentVisit = null;
      if (!opened) {
        final error =
            visit.error ?? 'Could not open this conversation. Try again.';
        visit.dispose();
        throw StateError(error);
      }
      _replaceRecentVisit(visit);
      _recentRenderedChat =
          controller.notificationChat ?? controller.current?.chat;
      _recentRenderedGroup = null;
      return item.key;
    },
    title: item.title,
    label: 'Opening chat',
    owner: item.key.workspace,
    resumeStoredChat: false,
    origin: AppDestination.activity,
    keepDestination: stayInActivity,
  );

  Widget _groupDetailPane(BuildContext context, BotGroup group) {
    final desktopShell = WingWindowLayout.of(context).isTwoPane;
    final status = _groupConnectionStatus(group);
    final connection = _groupConnection(group);
    final screen = BotGroupScreen(
      key: ValueKey(group.key),
      voiceInputSettings: () =>
          controller.appPreferences.current.voiceInputSettings,
      voiceDevice: widget.voiceDevice,
      stopVoicePlayback: _voiceOutput.stop,
      createSession: () => _bots.claimGroup(group),
      releaseSession: _bots.releaseGroup,
      scaffoldKey: desktopShell ? null : _scaffoldKey,
      drawer: desktopShell ? null : _drawer(),
      onOpenMenu: desktopShell
          ? null
          : () => _scaffoldKey.currentState?.openDrawer(),
      onBack: _leaveChat,
      interceptSystemBack: true,
      onCapturePhoto: widget.onCaptureGroupPhoto == null
          ? null
          : () => widget.onCaptureGroupPhoto!(group),
      onEdit: (group) => openGroupEditor(
        context,
        _bots,
        group,
        onOpenMemberChat: _openGroupEditorBotChat,
      ),
      onOpenBotChat: _openGroupBotChat,
      onOpenBotSettings: (bot) => _openBotSettings(bot),
    );
    return status == null
        ? screen
        : ServerConnectionScope(
            status: status,
            icon: connection?.icon,
            onPickWorkspace: (anchor, {required mode}) =>
                unawaited(_pickWorkspace(anchor, mode: mode)),
            child: screen,
          );
  }

  Widget _activeConversationPane(
    BuildContext context, {
    required ProfileChat? chat,
    required BotGroup? group,
  }) {
    final chatKey = group != null
        ? RecentConversationKey.group(group.key)
        : RecentConversationKey.chat(chat!.key);
    if (_recentVisit?.active != true) {
      _recentVisit?.dispose();
      final entry = group != null
          ? RecentConversationEntry.group(
              group,
              unread: _bots.groupReads.unread(group),
            )
          : RecentConversationEntry.chat(
              key: chat!.key,
              title: chat.title,
              unread: false,
            );
      _recentVisit = controller.directRecentConversationSession(
        entry: entry,
        recents: _recents,
        activeGroup: _activeGroup,
        onSelectGroup: _selectGroupInVisit,
        onClearGroup: _clearGroupInVisit,
        activity: () => ChatNoticeActivityScope.of(context),
      );
      _recentRenderedChat = chat;
      _recentRenderedGroup = group;
    }
    final visit = _recentVisit!;
    final groupRecording = group != null && _groupRecordingKey == group.key;
    final chatEditingQueued =
        group == null && chat?.composer.observation.editingEntry != null;
    final content = group != null
        ? _groupDetailPane(context, group)
        : _chatDetailPane(context, chat!);
    return RecentConversationSwitcher(
      key: _recentSwitcher,
      session: visit,
      chatKey: chatKey,
      previewBuilder: _recentPreview,
      gesturesEnabled:
          _hasWorkspaceFocus &&
          !_voiceInput.active &&
          _voiceOutput.owner == null &&
          !groupRecording &&
          !chatEditingQueued,
      nudgesEnabled:
          _hasWorkspaceFocus &&
          !_voiceInput.active &&
          _voiceOutput.owner == null &&
          !groupRecording,
      onPresentationChanged: (obscured, stack) {
        final wasObscured = _conversationObscured;
        _conversationObscured = obscured;
        final isChat = _activeGroup.value == null;
        if (isChat && stack && _composerFocus.hasFocus) {
          // A focused Android field can retain focus after Back hides its
          // keyboard. Preserve the visible editing state when leaving cards.
          _restoreComposerFocus = MediaQuery.viewInsetsOf(context).bottom > 0;
          _composerFocus.unfocus();
        }
        _syncRouteVisibility();
        if (wasObscured != obscured && mounted) {
          setState(() {});
        }
        if (isChat && wasObscured && !obscured) {
          // Recheck actual answer visibility once the normal transcript is
          // revealed. Captures and passive cards never acknowledge a read.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _hasChatFocus) setState(() {});
          });
        }
        if (isChat && !obscured && _restoreComposerFocus) {
          _restoreComposerFocus = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _hasChatFocus) _composerFocus.requestFocus();
          });
        }
      },
      child: ConversationPresentationScope(
        // A popup disables gestures without hiding the discussion; BotGroupScreen
        // owns its own ModalRoute.isCurrentOf / menu-retirement visibility fence.
        visible:
            _appIsActive &&
            _pendingChatTitle == null &&
            _showsInlineConversation &&
            !_conversationObscured,
        onRecordingChanged: (recording) {
          if (!mounted) return;
          final targetKey = group?.key;
          final next = recording ? targetKey : null;
          if (recording && _activeGroup.value?.key != targetKey) return;
          if (!recording &&
              _groupRecordingKey != null &&
              _groupRecordingKey != targetKey) {
            return;
          }
          if (_groupRecordingKey != next) {
            setState(() => _groupRecordingKey = next);
          }
        },
        child: content,
      ),
    );
  }

  bool _isTwoPane = false;

  bool get _showsInlineConversation =>
      _destination == AppDestination.chats ||
      (_destination == AppDestination.activity && _isTwoPane);

  WorkspaceScope? _preparedInventory;
  void _scheduleInventory() {
    if (!mounted ||
        !_hasWorkspaceFocus ||
        !controller.initialized ||
        controller.initialBrowserLoading) {
      return;
    }
    final scope = controller.current?.scope;
    if (scope == null || scope == _preparedInventory) return;
    _preparedInventory = scope;
    // Let the selected workspace paint before starting speculative reads.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || scope != _preparedInventory) return;
      if (!_hasWorkspaceFocus || controller.current?.scope != scope) {
        _preparedInventory = null;
        return;
      }
      unawaited(
        controller.warmProfileInventory(
          scope,
          visible: () => mounted && _hasWorkspaceFocus,
        ),
      );
    });
  }

  bool get _hasWorkspaceFocus => _routeIsCurrent && _appIsActive;

  bool get _hasConversationFocus =>
      _hasWorkspaceFocus &&
      _pendingChatTitle == null &&
      _showsInlineConversation &&
      !_conversationObscured;

  bool get _hasChatFocus =>
      _hasConversationFocus && _activeGroup.value == null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isTwoPane = WingWindowLayout.of(context).isTwoPane;
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _routeIsCurrent = isCurrent;
    _scheduleInventory();
    _syncRouteVisibility();
  }

  @override
  void initState() {
    super.initState();
    _destination = widget.initialDestination;
    if (widget.initialInvestigation case final request?) {
      _destination = AppDestination.chats;
      _pendingChatTitle = 'New chat';
      _pendingChatScope = request.owner;
      _pendingChatLoadingLabel = 'Opening investigation chat';
    }
    if (widget.initialGroup case final group?) {
      _destination = AppDestination.chats;
      _pendingChatTitle = group.name;
      _pendingChatScope = group.scope;
      _pendingChatLoadingLabel = 'Opening group';
      _retryChatEntry = () => _openInitialGroup(group);
    }
    if (widget.initialBot case final bot?) {
      _destination = AppDestination.chats;
      _chatOrigin = AppDestination.bots;
      _pendingChatTitle = bot.title;
      _pendingChatScope = bot.scope;
      _pendingChatLoadingLabel = 'Opening agent chat';
      _pendingBot = bot;
    }
    _appIsActive =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    controller.addListener(_scheduleInventory);
    controller.addListener(_syncVoiceTarget);
    controller.addListener(_supervisionWorkspaceChanged);
    controller.addListener(_schedulePendingIntelligenceConfirmation);
    controller.addListener(_reconcileExternalChatSelection);
    WidgetsBinding.instance.addObserver(this);
    controller.setRouteMounted(this, true);
    _syncRouteVisibility();
    // Shortcut navigation can reuse an owner still observed by the outgoing
    // route. Start its notifications after both routes finish building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _recents.warmUp();
      unawaited(_enter());
    });
  }

  void _reconcileExternalChatSelection() {
    if (!mounted ||
        _activeGroup.value == null ||
        _recentVisit?.selecting == true) {
      return;
    }
    final externalChat = controller.notificationChat ?? controller.current?.chat;
    if (externalChat == null) return;
    _activeGroup.value = null;
    _groupRecordingKey = null;
    _disposeRecentVisit();
    _syncRouteVisibility();
    _syncVoiceTarget();
  }

  Future<void> _openInitialNotificationGroup(
    GroupNotificationTarget target,
  ) async {
    bool canUse() =>
        mounted && (widget.initialNotificationGroupCanUse?.call() ?? true);
    try {
      await showNotificationGroup(target, canUse);
    } catch (error) {
      if (!canUse()) return;
      if (widget.onInitialNotificationGroupError case final report?) {
        report(error);
      } else {
        _handleRunError(error);
      }
    }
  }

  Future<void> _openInitialGroup(BotGroup group) async {
    if (!mounted || _pendingChatTitle == null) return;
    setState(() => _pendingChatError = null);
    try {
      await _bots.refresh();
      if (!mounted || _pendingChatTitle == null) return;
      final current = _bots.groupForKey(group.key);
      if (current == null) {
        throw StateError(
          'The group could not be opened. Refresh and try again.',
        );
      }
      setState(() {
        _pendingChatTitle = null;
        _pendingChatScope = null;
        _retryChatEntry = null;
      });
      await _openRecentGroup(current);
    } catch (error) {
      if (mounted && _pendingChatTitle != null) {
        setState(() => _pendingChatError = workspaceFailureMessage(error));
      }
    }
  }

  Future<void> _retryInitialEntry() async {
    if (!mounted || _pendingChatTitle == null) return;
    setState(() => _pendingChatError = null);
    if (controller.current == null && controller.notificationChat == null) {
      await controller.initialize();
    }
    if (!mounted || _pendingChatTitle == null) return;
    if (controller.current == null) {
      setState(() {
        _pendingChatError =
            controller.error ??
            (widget.initialGroup != null
                ? 'The group could not be opened. Refresh and try again.'
                : 'Agent chat could not be opened.');
        _retryChatEntry = _retryInitialEntry;
      });
      return;
    }
    if (widget.initialGroup case final group?) {
      await _openInitialGroup(group);
      return;
    }
    if (widget.initialNotificationGroup case final target?) {
      await _openInitialNotificationGroup(target);
      return;
    }
    if (widget.initialBot case final bot?) {
      await _openBot(bot, origin: AppDestination.chats);
      return;
    }
  }

  Future<void> _enter() async {
    if (widget.initialInvestigation case final request?) {
      await openTaskInvestigation(request);
      return;
    }
    if (widget.initialNotificationGroup case final target?) {
      await _openInitialNotificationGroup(target);
      return;
    }
    if (controller.notificationChat != null) {
      unawaited(controller.resumeConnection());
    }
    if (!controller.initialized && controller.notificationChat == null) {
      await controller.initialize();
    }
    if (!mounted) return;
    if (controller.current == null) {
      if (_pendingChatTitle != null &&
          (widget.initialGroup != null || widget.initialBot != null)) {
        setState(() {
          _pendingChatError =
              controller.error ??
              (widget.initialGroup != null
                  ? 'The group could not be opened. Refresh and try again.'
                  : 'Agent chat could not be opened.');
          _retryChatEntry = _retryInitialEntry;
        });
      }
      return;
    }
    if (widget.initialGroup case final group?) {
      await _openInitialGroup(group);
      return;
    }
    if (widget.initialNotificationGroup case final target?) {
      await _openInitialNotificationGroup(target);
      return;
    }
    if (widget.initialBot case final bot?) {
      await _openBot(bot, origin: AppDestination.chats);
      return;
    }
    if (widget.initialBotSession case final key?) {
      await _openBotChat(key);
      return;
    }
    if (_destination == AppDestination.bots ||
        _destination == AppDestination.groups) {
      _bots.setVisible(_appIsActive);
    }
    if (_destination == AppDestination.activity) {
      await _recents.refresh();
    }
    if (widget.initialSearchChats) {
      await controller.navigateProfile(controller.current!.scope.profileName);
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _chatSearchFocus.requestFocus();
      });
    }
    if (widget.initialQuickChat) {
      await _run(() async {
        await controller.createChat(canDispatch: () => mounted);
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ({
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.detached,
    }.contains(state)) {
      _cancelVoice();
    }
    final active = state == AppLifecycleState.resumed;
    _recentsOwner?.setForeground(active);
    _botsOwner?.setVisible(
      active &&
          (_destination == AppDestination.bots ||
              _destination == AppDestination.groups),
    );
    _supervision?.setActive(active);
    if (_appIsActive != active) {
      // A notification handoff can render the answer while inactive. Rebuild
      // on resume so the transcript checks its visibility again.
      setState(() => _appIsActive = active);
      _preparedInventory = null;
      _scheduleInventory();
    }
    _syncRouteVisibility();
  }

  void _handleRunError(Object e, {void Function(String)? onFailure}) {
    if (isTemporaryWorkspaceFailure(e)) {
      unawaited(controller.resumeConnection());
      return;
    }
    if (!mounted) return;
    final message = switch (e) {
      AttachmentDraftException error => error.message,
      StateError error => error.message.toString(),
      FormatException error => error.message,
      _ => workspaceFailureMessage(e),
    };
    if (onFailure == null) {
      showStudioError(context, message);
    } else {
      onFailure(message);
    }
  }

  Future<void> _run(
    Future<void> Function() action, {
    void Function(String)? onFailure,
  }) async {
    try {
      await action();
    } catch (e) {
      _handleRunError(e, onFailure: onFailure);
    }
  }

  @override
  void dispose() {
    _disposeLibrarySession();
    _releaseDeliveries();
    _releaseRemoteAgents();
    _releaseHostRemoteAgents();
    _disposeRecentVisit();
    _activeGroup.dispose();
    _recentsOwner?.dispose();
    _botsOwner?.dispose();
    _botsSpeedDial.dispose();
    _conversationBody?.dispose();
    _conversationBody = null;
    if (_renderedReadingFocus case final rendered?) {
      rendered.$1.releaseReadingFocus(rendered.$2);
    }
    for (final files in _traceResources) {
      files.dispose();
    }
    _traceResources.clear();
    controller.removeListener(_scheduleInventory);
    controller.removeListener(_syncVoiceTarget);
    controller.removeListener(_supervisionWorkspaceChanged);
    controller.removeListener(_schedulePendingIntelligenceConfirmation);
    controller.removeListener(_reconcileExternalChatSelection);
    _supervision?.dispose();
    _voiceInput.dispose();
    _voiceOutput.dispose();
    controller.setRouteVisibility(this, false);
    controller.setRouteMounted(this, false);
    WidgetsBinding.instance.removeObserver(this);
    _profileNavigation.dispose();
    _composer.dispose();
    _composerFocus.dispose();
    _chatSearchFocus.dispose();
    _quickCompose.dispose();
    _quickComposeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BotAvatarScope(session: _bots, child: _buildWithAvatars(context));

  Widget _buildWithAvatars(BuildContext context) =>
      ValueListenableBuilder<AppPreferencesState>(
        valueListenable: controller.appPreferences.state,
        builder: (context, preferences, _) => Theme(
          data: profileWorkspaceTheme(
            Theme.of(context),
            accent:
                preferences.values.accent?.appearance ?? WorkspaceAccent.teal,
          ),
          child: ServerConnectionScope(
            key: ValueKey(_destination),
            status: controller.connectionStatus,
            icon: controller.connection.icon,
            profileNavigation: _profileNavigation,
            onPickWorkspace: (anchor, {required mode}) =>
                unawaited(_pickWorkspace(anchor, mode: mode)),
            child: Builder(builder: (context) => _buildWorkspace(context)),
          ),
        ),
      );

  Future<void> _pickWorkspace(
    BuildContext anchor, {
    required WorkspacePickerMode mode,
  }) async {
    if (controller.switching) return;
    final choice = await showWorkspacePicker(
      anchor,
      connections: widget.savedConnections?.call() ?? [controller.connection],
      connectionId: controller.connection.id,
      profiles: controller.discovery?.profiles ?? const [],
      profileName: mode == WorkspacePickerMode.analytics
          ? _analyticsProfileName
          : controller.current?.scope.profileName,
      busy: controller.switching,
      mode: mode,
    );
    if (!mounted || !anchor.mounted || choice == null || controller.switching) {
      return;
    }
    if (mode == WorkspacePickerMode.analytics) {
      if (_analyticsProfileName != choice.id) {
        setState(() => _analyticsProfileName = choice.id);
      }
      return;
    }
    if (choice.kind == WorkspaceChoiceKind.connection &&
        choice.id == controller.connection.id) {
      return;
    }
    if (choice.kind == WorkspaceChoiceKind.profile &&
        choice.id == controller.current?.scope.profileName) {
      return;
    }
    if (choice.kind == WorkspaceChoiceKind.profile) {
      final name = choice.id!;
      if (!_profileNavigation.canRequestSwitch) {
        ScaffoldMessenger.of(anchor).showSnackBar(
          const SnackBar(
            content: Text(
              'Finish or discard your edits before switching profiles.',
            ),
          ),
        );
        return;
      }
      await _run(() async {
        var attempted = false;
        final changed = await _profileNavigation.switchTo(name, () {
          attempted = true;
          _cancelVoice();
          FocusManager.instance.primaryFocus?.unfocus();
          controller.cancelNotificationOpen();
          return controller.switchProfile(
            name,
            resetNavigation: _destination == AppDestination.chats,
          );
        });
        if (!changed &&
            attempted &&
            mounted &&
            anchor.mounted &&
            controller.error != null) {
          showStudioError(anchor, controller.error!);
        }
      });
      return;
    }
    if (!_profileNavigation.canRequestSwitch) {
      ScaffoldMessenger.of(anchor).showSnackBar(
        const SnackBar(
          content: Text(
            'Finish or discard your edits before switching instances.',
          ),
        ),
      );
      return;
    }
    if (!await _profileNavigation.confirmLeave() || !mounted) return;
    final connection = widget.savedConnections
        ?.call()
        .where((connection) => connection.id == choice.id)
        .firstOrNull;
    if (connection != null) {
      await _switchToConnection(
        connection,
        approvedNavigation: _profileNavigation,
      );
    }
  }

  Future<void> _switchToConnection(
    SavedConnection connection, {
    WorkspaceProfileNavigation? approvedNavigation,
  }) async {
    if (!mounted) return;
    // Connection changes leave this workspace; respect editor guards first.
    final navigator = Navigator.of(context);
    final root = ModalRoute.of(context);
    while (mounted) {
      Route<dynamic>? top;
      navigator.popUntil((route) {
        top = route;
        return true;
      });
      if (top == root) break;
      final currentTop = top;
      if (currentTop == null) return;
      final approved =
          approvedNavigation != null &&
          currentTop is ModalRoute<dynamic> &&
          (approvedNavigation.hasLeaveGuard(currentTop) ||
              approvedNavigation.isInternalBackRoute(currentTop));
      if (currentTop.popDisposition != RoutePopDisposition.pop && !approved) {
        await navigator.maybePop();
        return;
      }
      navigator.pop();
    }
    if (!mounted) return;
    _cancelVoice();
    FocusManager.instance.primaryFocus?.unfocus();
    if (widget.onSelectConnection != null) {
      await _run(() => widget.onSelectConnection!(connection, _destination));
    }
  }

  void _syncComposer(ProfileChat? chat) {
    if (_composerKey != chat?.key ||
        _composer.text != (chat?.composer.observation.displayedText ?? '')) {
      final changedChat = _composerKey != chat?.key;
      if (changedChat) {
        _steerError = null;
        _releaseDeliveries();
        _releaseRemoteAgents();
        _clearConversationRendering();
        _liveWorkDock = GlobalKey();
        _conversationBot = null;
        _senderAppearances.clear();
      }
      if (changedChat && _recentVisit?.active == true && _composerKey != null) {
        _composerSelections[_composerKey!] = _composer.selection;
      }
      _composerKey = chat?.key;
      _composer.setScope(chat?.key);
      final text = chat?.composer.observation.displayedText ?? '';
      final selection = changedChat ? _composerSelections[chat?.key] : null;
      _composer.value = TextEditingValue(
        text: chat?.composer.observation.displayedText ?? '',
        selection:
            selection != null &&
                selection.isValid &&
                selection.end <= text.length
            ? selection
            : TextSelection.collapsed(offset: text.length),
      );
    }
    _composer.observeReferences(
      chat?.composer.observation.references ?? const [],
    );
    _observeComposerCitations(chat);
  }

  void _observeComposerCitations(ProfileChat? chat) {
    final canEdit =
        chat != null &&
        chat.readOnlyReason == null &&
        !chat.readingInboxResult &&
        !_voiceInput.active &&
        chat.composer.actions().canEditText;
    _composer.observeCitations(
      chat?.composer.observation.citations ?? const [],
      onTap: canEdit
          ? (citation) => unawaited(
              showComposerCitationNoteSheet(
                context,
                citation: citation,
                onRemove: (id) => _removeInlineCitation(chat, id),
                onUpdateNote: (id, note) =>
                    unawaited(controller.updateCitationNote(chat, id, note)),
              ),
            )
          : null,
      onRemove: canEdit ? (id) => _removeInlineCitation(chat, id) : null,
    );
  }

  void _removeInlineCitation(ProfileChat chat, String id) {
    unawaited(
      controller.removeCitation(chat, id).then((cursor) {
        if (cursor != null && mounted && _composerKey == chat.key) {
          _composer.selection = TextSelection.collapsed(
            offset: cursor.clamp(0, _composer.text.length),
          );
        }
      }),
    );
  }

  ProfileWorkspaceController? _browserOwner;
  ProfileWorkspaceBrowser? _browser;
  bool _railCollapsed = false;
  final _quickCompose = TextEditingController();
  final _quickComposeFocus = FocusNode(debugLabel: 'quick-compose');
  bool _quickComposeBusy = false;

  ProfileWorkspaceBrowser _ensureBrowser() {
    if (_browser == null || _browserOwner != controller) {
      _browserOwner = controller;
      _browser = ProfileWorkspaceBrowser(
        key: ValueKey(controller),
        createData: () => ChatBrowserData(controller),
        connectionLabel: controller.connection.label,
        connectionIcon: controller.connection.icon,
        connectionStatus: controller.connectionStatus,
        createColors: controller.createProfileColors,
        deletionRecovery: DeletedChatRecoveryNotice(
          presentation: controller.deletedDraftCleanupPresentation,
        ),
        newProject: _projectDialog,
        onOpenBotChat: _openProfileBotChat,
        onBrowseProjectFiles: (scope, project) =>
            _openProjectFiles(scope, project),
        onReadProjectAgents: controller.readProjectAgents,
        onUnshareProject: controller.unshareProjectFromCurrentAgent,
        onSetProjectAgents:
            (scope, projectId, agents, {required canDispatch}) =>
                controller.setProjectAgents(
                  scope,
                  projectId,
                  agents,
                  canDispatch: canDispatch,
                ),
        drawer: _drawer(),
        searchFocusNode: _chatSearchFocus,
      );
    }
    return _browser!;
  }

  Map<AppDestination, int> _destinationBadges(int healthAlerts) {
    final inboxUnread = _recents.inboxUnreadCount;
    return {
      if (inboxUnread > 0) AppDestination.activity: inboxUnread,
      if (healthAlerts > 0) AppDestination.health: healthAlerts,
    };
  }

  Future<bool> Function()? _administrationLeaveGuard;

  Future<bool> _requestDestination(
    AppDestination target, {
    bool leaveConversation = false,
  }) async {
    if (_destination == AppDestination.administration &&
        target != AppDestination.administration) {
      final guard = _administrationLeaveGuard;
      if (guard != null && (!await guard() || !mounted)) return false;
    }
    if (leaveConversation) {
      _leaveConversation(target);
    } else {
      _selectDestination(target);
    }
    return true;
  }

  void _focusWorkspaceSearch() {
    final activeChat = controller.notificationChat ?? controller.current?.chat;
    if (_showsInlineConversation && activeChat != null) {
      unawaited(_openFind(activeChat));
    } else {
      unawaited(() async {
        if (_destination != AppDestination.chats) {
          if (!await _requestDestination(AppDestination.chats) || !mounted) {
            return;
          }
        }
        _chatSearchFocus.requestFocus();
      }());
    }
  }

  Widget _navigationRail(BuildContext context, WingWindowLayout windowLayout) {
    final expanded = windowLayout.supportsExpandedRail && !_railCollapsed;
    return ValueListenableBuilder<AppPreferencesState>(
      valueListenable: controller.appPreferences.state,
      builder: (context, prefsState, _) => HealthAlertsAttentionBuilder(
        builder: (context, healthAlerts) => AdaptiveNavigationRail(
          items: AdaptiveNavigationRail.defaultItems(
            badgeCounts: _destinationBadges(healthAlerts),
            menuConfig: prefsState.navigationMenuConfig,
          ),
          selected: _destination,
          expanded: expanded,
          expandedWidth: windowLayout.expandedRailWidth,
          showBrandHeader: true,
          backgroundColor: Colors.transparent,
          showRightBorder: false,
          onToggleExpanded: windowLayout.supportsExpandedRail
              ? () => setState(() => _railCollapsed = !_railCollapsed)
              : null,
          onSearch: _focusWorkspaceSearch,
          onSelected: (destination) => unawaited(
            _requestDestination(
              destination,
              leaveConversation: destination == AppDestination.chats,
            ),
          ),
        ),
      ),
    );
  }

  Widget _desktopStatusStrip(
    BuildContext context,
    ProfileChat? chat, {
    BotGroup? group,
  }) {
    final tokens = WingTokens.of(context);
    final groupStatus = group == null ? null : _groupConnectionStatus(group);
    final phase = groupStatus?.phase ?? controller.connectionStatus.phase;
    final statusColor = switch (phase) {
      ServerConnectionPhase.connected => tokens.success,
      ServerConnectionPhase.reconnecting ||
      ServerConnectionPhase.limited => tokens.warning,
      ServerConnectionPhase.disconnected => tokens.danger,
      ServerConnectionPhase.unchecked => tokens.muted,
    };
    final scopeLabel = group != null
        ? group.name
        : chat != null
        ? controller.chatProjectLabel(chat)
        : controller.current?.scope.profileName ?? _destination.label;
    final modelLabel = group == null ? chat?.model : null;
    final contextTag = group != null
        ? '${group.members.length} agents'
        : chat?.context == null
        ? null
        : '${chat!.context!.percent.round()}% context';
    return AdaptiveDesktopStatusStrip(
      statusLabel: group?.instance ?? controller.connection.label,
      statusColor: statusColor,
      scopeLabel: scopeLabel,
      metadataTags: [
        if (modelLabel != null && modelLabel.trim().isNotEmpty)
          modelLabel.trim(),
        ?contextTag,
      ],
    );
  }

  void _openWideQuickCompose() {
    _disposeRecentVisit();
    _activeGroup.value = null;
    controller.showList();
    setState(() {
      _pendingChatTitle = null;
      _pendingChatError = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _quickComposeFocus.requestFocus();
    });
  }

  Future<void> _submitWideQuickCompose() async {
    final text = _quickCompose.text.trim();
    if (text.isEmpty || _quickComposeBusy || controller.switching) return;
    setState(() => _quickComposeBusy = true);
    try {
      await _run(() async {
        final chat = await controller.createChat(canDispatch: () => mounted);
        if (!mounted) return;
        _quickCompose.clear();
        controller.updateDraft(chat, text);
        await controller.send(chat);
      });
    } finally {
      if (mounted) setState(() => _quickComposeBusy = false);
    }
  }

  Future<void> _showRecentItemContextMenu(
    WorkspaceRecentItem item,
    Offset globalPosition,
  ) async {
    final overlay =
        Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final position = RelativeRect.fromRect(
      Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
      Offset.zero & overlay.size,
    );
    final action = await showMenu<String>(
      context: context,
      position: position,
      items: [
        if (item.chat != null)
          const StudioPopupMenuItem(
            value: 'open',
            child: Text('Open in Chats'),
          ),
        const StudioPopupMenuItem(
          value: 'copy-title',
          child: Text('Copy title'),
        ),
      ],
    );
    if (!mounted || action == null) return;
    if (action == 'copy-title') {
      final title = item.group?.name ?? item.bot?.title ?? item.chat!.title;
      await Clipboard.setData(ClipboardData(text: title));
    } else if (action == 'open' && item.chat != null) {
      unawaited(
        _run(() => _openRecentConversation(item.chat!, _recents.items())),
      );
    }
  }

  Widget _emptyWideChatPane(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final profileLabel = controller.current?.scope.profileName ?? 'default';
    return Scaffold(
      key: const ValueKey('wide-quick-compose-pane'),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Ask Hermes anything',
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: WingSpacing.xs),
                Text(
                  'Start a conversation on ${controller.connection.label} ($profileLabel) or pick one from the list.',
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: WingSpacing.lg),
                Material(
                  color: tokens.raised,
                  shape: RoundedRectangleBorder(
                    borderRadius: WingRadius.card,
                    side: BorderSide(color: tokens.border),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                    child: Focus(
                      onKeyEvent: (_, event) {
                        if (isHardwareSendShortcut(event)) {
                          unawaited(_submitWideQuickCompose());
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: viewportSelection(
                              TextField(
                                key: const ValueKey('wide-quick-compose-input'),
                                controller: _quickCompose,
                                focusNode: _quickComposeFocus,
                                minLines: 2,
                                maxLines: 5,
                                enabled: !_quickComposeBusy,
                                textInputAction: TextInputAction.newline,
                                decoration: const InputDecoration(
                                  hintText:
                                      'Start a task… (Ctrl+Enter to send)',
                                  border: InputBorder.none,
                                  isDense: true,
                                ),
                                selectionWidthStyle: .tight,
                              ),
                            ),
                          ),
                          const SizedBox(width: WingSpacing.sm),
                          StudioButtonPress(
                            child: IconButton.filled(
                              key: const ValueKey('wide-quick-compose-send'),
                              tooltip: 'Send message',
                              onPressed: _quickComposeBusy
                                  ? null
                                  : () => unawaited(_submitWideQuickCompose()),
                              icon: _quickComposeBusy
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        semanticsLabel: 'Starting conversation',
                                      ),
                                    )
                                  : const Icon(Icons.arrow_upward),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chatDetailPane(BuildContext context, ProfileChat chat) {
    _conversationBot ??= _bots.botForConversation(chat.key);
    return ListenableBuilder(
      listenable: _bots,
      builder: (context, _) => FutureBuilder<BotRecord?>(
        future: _conversationBot,
        initialData: _bots.cachedAppearance(chat.key),
        builder: (context, snapshot) {
          final candidate = _bots.cachedAppearance(chat.key);
          final bot = candidate?.describesConversation(chat.key) == true
              ? candidate
              : null;
          _bindDeliveries(chat, bot);
          _bindRemoteAgents(chat);
          return _conversationPage(context, chat, bot);
        },
      ),
    );
  }

  Widget _wrapWorkspaceShortcuts(BuildContext context, Widget child) {
    final windowLayout = WingWindowLayout.of(context);
    return WingWorkspaceShortcuts(
      onSearch: _focusWorkspaceSearch,
      onNewChat: () {
        if (windowLayout.isTwoPane &&
            (_destination == AppDestination.chats ||
                _destination == AppDestination.activity)) {
          _openWideQuickCompose();
          return;
        }
        unawaited(
          _run(() async {
            if (_destination == AppDestination.administration) {
              final guard = _administrationLeaveGuard;
              if (guard != null && (!await guard() || !mounted)) return;
            }
            await controller.createChat(canDispatch: () => mounted);
            if (mounted) _selectDestination(AppDestination.chats);
          }),
        );
      },
      onToggleRail: windowLayout.supportsExpandedRail
          ? () => setState(() => _railCollapsed = !_railCollapsed)
          : null,
      onSelectDestinationIndex: (index) {
        final visible = controller.appPreferences.current.navigationMenuConfig
            .visibleOrdered(AppDestination.values, (d) => d.name);
        if (index < 0 || index >= visible.length) return;
        final target = visible[index];
        unawaited(
          _requestDestination(
            target,
            leaveConversation: target == AppDestination.chats,
          ),
        );
      },
      child: child,
    );
  }

  Widget _buildWorkspace(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      controller,
      _recents,
      _activeGroup,
      _voiceInput,
      _voiceOutput,
      ?_recentVisit,
    ]),
    builder: (context, _) {
      final windowLayout = WingWindowLayout.of(context);
      _isTwoPane = windowLayout.isTwoPane;
      final desktopShell = windowLayout.isTwoPane;
      final expandedRail = windowLayout.supportsExpandedRail && !_railCollapsed;
      final effectiveRailWidth = expandedRail
          ? windowLayout.expandedRailWidth
          : windowLayout.railWidth;
      final current = controller.current;
      final selectedGroup = _activeGroup.value;
      final selectedChat = selectedGroup == null
          ? (controller.notificationChat ?? current?.chat)
          : null;
      final selecting = _recentVisit?.selecting == true;
      final group = selecting
          ? (_recentRenderedGroup ??
                (_recentRenderedChat == null ? selectedGroup : null))
          : selectedGroup;
      final chat = selecting
          ? (_recentRenderedChat ?? (group == null ? selectedChat : null))
          : selectedChat;
      if (!selecting && _recentVisit?.active == true) {
        _recentRenderedGroup = group;
        _recentRenderedChat = chat;
      }
      _syncComposer(group == null ? chat : null);

      // Recents Option A: List-Detail Split Workspace on >= 840dp (tablets & DeX).
      if (_destination == AppDestination.activity && windowLayout.isTwoPane) {
        _browser = null;
        return _buildTwoPaneChatWorkspace(
          context,
          windowLayout: windowLayout,
          effectiveRailWidth: effectiveRailWidth,
          chat: chat,
          group: group,
          masterPane: _activityContent(
            context,
            desktopSplit: true,
            chat: chat,
            group: group,
          ),
        );
      }

      // Chats List-Detail Split Workspace on >= 840dp (tablets & DeX).
      if (_destination == AppDestination.chats && windowLayout.isTwoPane) {
        return _buildTwoPaneChatWorkspace(
          context,
          windowLayout: windowLayout,
          effectiveRailWidth: effectiveRailWidth,
          chat: chat,
          group: group,
          masterPane: _ensureBrowser(),
        );
      }

      if (_pendingChatTitle != null) {
        return _wrapWorkspaceShortcuts(context, _chatOpening(context));
      }

      if (_destination != AppDestination.chats) {
        _browser = null;
        final secondary = _secondaryDestination(context);
        return _wrapWorkspaceShortcuts(
          context,
          desktopShell
              ? AdaptiveDesktopFrame(
                  layout: windowLayout,
                  rail: _navigationRail(context, windowLayout),
                  railWidth: effectiveRailWidth,
                  statusStrip: _desktopStatusStrip(context, chat, group: group),
                  child: secondary,
                )
              : secondary,
        );
      }

      if (chat == null && group == null) {
        _bots.setSelectedAvatar(null);
        _disposeRecentVisit();
        // Transcript notifications must not recreate the Chats subtree.
        // The list spans profiles. Capturing a menu's target profile keeps the
        // same visit alive; leaving the list or changing its connection does not.
        return _wrapWorkspaceShortcuts(context, _ensureBrowser());
      }
      _browser = null;
      return _wrapWorkspaceShortcuts(
        context,
        _activeConversationPane(context, chat: chat, group: group),
      );
    },
  );

  Widget _chatOpening(BuildContext context) {
    final windowLayout = WingWindowLayout.of(context);
    final desktopShell = windowLayout.isTwoPane;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leaveChat();
      },
      child: Scaffold(
        key: _scaffoldKey,
        drawer: desktopShell ? null : _drawer(),
        appBar: WingAppBar(
          context: context,
          automaticallyImplyLeading: !desktopShell,
          leading: desktopShell
              ? null
              : StudioButtonPress(
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back),
                    tooltip: 'Back',
                    onPressed: _leaveChat,
                  ),
                ),
          title: WingConversationTitle(title: _pendingChatTitle!),
          contextRow: ServerConnectionLabel(
            label: _pendingBot?.instance ?? controller.connection.label,
            suffix: _pendingBot == null ? _pendingChatScope?.profileName : null,
            icon:
                _pendingBot == null ||
                    _pendingBot!.scope.connectionIdentity ==
                        controller.connectionIdentity
                ? controller.connection.icon
                : null,
            status:
                _pendingBot == null ||
                    _pendingBot!.scope.connectionIdentity ==
                        controller.connectionIdentity
                ? controller.connectionStatus
                : _bots
                      .repository(_pendingBot!.scope.connectionIdentity)
                      .connectionStatus,
          ),
        ),
        body: StudioLoadingRegion(
          busy: _pendingChatError == null,
          available: false,
          label: _pendingChatLoadingLabel,
          child: _pendingChatError == null
              ? const SizedBox.expand()
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: StudioError(_pendingChatError!)),
                      StudioButtonPress(
                        child: IconButton(
                          icon: const Icon(Icons.refresh),
                          tooltip: 'Retry',
                          onPressed: () => unawaited(_retryChatEntry!()),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Future<void> _openBotSettings(
    BotRecord bot, {
    BuildContext? routeContext,
  }) async {
    final target = routeContext ?? context;
    if (!mounted || !target.mounted || ModalRoute.isCurrentOf(target) != true) {
      return;
    }
    final bots = _bots;
    final server = bots.repository(bot.scope.connectionIdentity).server;
    if (server == null) return;
    await Navigator.push<void>(
      target,
      MaterialPageRoute(
        builder: (_) => BotSettingsScreen(
          onOpenConnectionDraft: _openConnectionDraft,
          profile: server.profile(bot.profile.name),
          bot: bot,
          session: bots,
          onRunPluginCommand: (owner, prompt) {
            if (target.mounted) {
              Navigator.of(target).popUntil((route) => route.isFirst);
            }
            unawaited(_openApprovedPluginCommandChat(owner, prompt));
          },
        ),
      ),
    );
    if (!mounted) return;
    bots.invalidateAppearances(bot.scope);
    setState(() => _conversationBot = null);
  }

  ValueNotifier<Widget>? _conversationBody;
  Object? _conversationFrameInputs;
  Widget? _conversationFrame;

  Widget _retainedConversationFrame(
    ProfileChat chat,
    WingAppBar header,
    Widget body,
  ) {
    // Publish the changing reading/composer below the stable Scaffold. The
    // frame retains its own keyboard, navigation and inherited-state listeners.
    final desktopShell = WingWindowLayout.of(context).isTwoPane;
    final inputs = (
      controller,
      chat,
      header,
      _destination,
      desktopShell,
      controller.access,
      controller.connectionStatus,
    );
    if (_conversationFrameInputs == inputs && _conversationBody != null) {
      _conversationBody!.value = body;
      return _conversationFrame!;
    }
    // Never mutate an earlier frame's ValueNotifier while RecentConversationSwitcher
    // may still hold that outgoing ConversationPage in _selectionChild during expansion.
    final notifier = ValueNotifier<Widget>(body);
    _conversationBody = notifier;
    _conversationFrameInputs = inputs;
    return _conversationFrame = ConversationPage(
      scaffoldKey: _scaffoldKey,
      drawer: desktopShell ? null : _drawer(),
      header: header,
      body: ValueListenableBuilder<Widget>(
        valueListenable: notifier,
        builder: (_, content, _) => content,
      ),
    );
  }

  Widget _buildTwoPaneChatWorkspace(
    BuildContext context, {
    required WingWindowLayout windowLayout,
    required double effectiveRailWidth,
    required ProfileChat? chat,
    BotGroup? group,
    required Widget masterPane,
  }) {
    if (chat == null && group == null && _pendingChatTitle == null) {
      _bots.setSelectedAvatar(null);
      _disposeRecentVisit();
    }
    final activeDetail = _pendingChatTitle != null
        ? _chatOpening(context)
        : (chat == null && group == null)
        ? null
        : _activeConversationPane(context, chat: chat, group: group);
    return _wrapWorkspaceShortcuts(
      context,
      AdaptiveSplitWorkspace(
        layout: windowLayout,
        framed: true,
        rail: _navigationRail(context, windowLayout),
        railWidth: effectiveRailWidth,
        statusStrip: _desktopStatusStrip(context, chat, group: group),
        masterPane: masterPane,
        detailPane: activeDetail,
        emptyDetailPane: _emptyWideChatPane(context),
        showingDetail: activeDetail != null,
      ),
    );
  }

  Object? _conversationHeaderInputs;
  WingAppBar? _conversationHeader;
  WingAppBar _retainedConversationHeader(
    BuildContext context,
    ProfileChat chat,
    BotRecord? bot,
  ) {
    final title = BotConversationTitle(
      title: chat.title,
      bot: bot,
      // The conversation status owns work feedback; retain the face's identity motion.
      mood: BotAvatarMood.idle,
    );
    final canOpenBotSettings =
        bot != null && _bots.availableRepository(bot.scope)?.server != null;
    final parentSessionId = controller.parentSessionId(chat);
    final forkAfterRowId = controller.forkAfterRowId(chat);
    final landscape = ConversationReadingScope.compact(context);
    final reading = ConversationReadingScope.maybeOf(context)?.active == true;
    final compactReading = landscape || reading;
    final stackChatScope =
        !compactReading &&
        bot == null &&
        MediaQuery.textScalerOf(context).scale(12) > 18 &&
        MediaQuery.sizeOf(context).width < 480;
    final canMoveProject =
        !chat.runtime.opening &&
        !chat.runtime.offline &&
        !controller.switching &&
        !(controller.current?.mutatingSessions.contains(chat.key.sessionId) ??
            false);
    final canDelete =
        !chat.runtime.blocksTurnAdmission &&
        !controller.switching &&
        controller.current?.scope == chat.key.workspace &&
        controller.owns(chat.key) &&
        !(controller.current?.mutatingSessions.contains(chat.key.sessionId) ??
            false);
    void runChatAction(
      Future<void> Function(BrowserActionSession issued) action, {
      VoidCallback? beforeAcquire,
    }) => unawaited(
      _run(() async {
        beforeAcquire?.call();
        final browser = ChatBrowserData(controller);
        try {
          final issued = browser.chatActionsFor(chat.key);
          try {
            if (mounted) await action(issued);
          } finally {
            issued.dispose();
          }
        } finally {
          browser.dispose();
        }
      }),
    );
    void openProjectPicker() =>
        runChatAction((issued) => showChatProjectPicker(context, issued));
    void openRename() =>
        runChatAction((issued) => showChatRenameDialog(context, issued));
    void deleteChat() {
      final isDetour = widget.onLeaveDetour != null;
      runChatAction(
        beforeAcquire: _composerFocus.unfocus,
        (issued) async {
          final deleted = await showChatDeleteDialog(this.context, issued);
          if (deleted && mounted && (isDetour || !_isTwoPane)) {
            _leaveChat();
          }
        },
      );
    }
    final windowLayout = WingWindowLayout.of(context);
    final desktopShell = windowLayout.isTwoPane;
    final desktopInlineHeader = compactReading || desktopShell;
    final inputs = (
      context,
      chat,
      bot,
      chat.title,
      canOpenBotSettings,
      parentSessionId,
      forkAfterRowId,
      stackChatScope,
      desktopInlineHeader,
      desktopShell,
      reading,
      landscape,
      canMoveProject,
      canDelete,
      chat.runtime.opening,
      chat.runtime.offline,
      controller.chatProjectLabel(chat),
      controller.chatProject(chat),
      controller.connection.label,
      controller.connection.icon,
      controller.connectionStatus,
      controller.refreshingWorkspace,
      Theme.of(context),
      MediaQuery.sizeOf(context),
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
    );
    if (_conversationHeaderInputs == inputs) return _conversationHeader!;
    _conversationHeaderInputs = inputs;
    Widget interactiveTitle(String tooltip, VoidCallback onTap) => Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        child: StudioButtonPress(
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: title,
            ),
          ),
        ),
      ),
    );
    return _conversationHeader = WingAppBar(
      context: context,
      inlineContext: desktopInlineHeader,
      automaticallyImplyLeading: !desktopShell,
      leading: desktopShell
          ? null
          : StudioButtonPress(
              child: IconButton(
                icon: const Icon(Icons.menu),
                tooltip: 'Open navigation menu',
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              ),
            ),
      title: canOpenBotSettings
          ? interactiveTitle('Agent settings', () => _openBotSettings(bot))
          : bot != null
          ? title
          : interactiveTitle('Rename chat', openRename),
      contextHeight: stackChatScope ? 96 : 48,
      contextRow: reading && !landscape
          ? null
          : LayoutBuilder(
              builder: (context, constraints) {
                final scopeStyle = Theme.of(context).textTheme.labelMedium
                    ?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w400,
                    );
                final server = ServerConnectionLabel(
                  label: controller.connection.label,
                  icon: controller.connection.icon,
                  status: controller.connectionStatus,
                  style: scopeStyle,
                );
                if (bot != null) return server;
                final unknownOpeningProject =
                    chat.projectId == null &&
                    (chat.runtime.opening || chat.runtime.offline);
                final projectLabel = unknownOpeningProject
                    ? chat.key.workspace.profileName
                    : controller.chatProjectLabel(chat);
                final projectAppearance = unknownOpeningProject
                    ? null
                    : controller.chatProject(chat);
                final project = Tooltip(
                  message: 'Move to project: $projectLabel',
                  child: Semantics(
                    button: true,
                    enabled: canMoveProject,
                    focusable: canMoveProject,
                    onTap: canMoveProject ? openProjectPicker : null,
                    label: '$projectLabel. Move to project',
                    excludeSemantics: true,
                    child: StudioButtonPress(
                      child: InkWell(
                        key: const ValueKey('chat-project-picker'),
                        borderRadius: WingRadius.control,
                        onTap: canMoveProject ? openProjectPicker : null,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: 48,
                            minWidth: 48,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            widthFactor: 1,
                            heightFactor: 1,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (projectAppearance != null) ...[
                                  projectAvatar(
                                    context,
                                    projectAppearance,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Flexible(
                                  child: Text(
                                    projectLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: scopeStyle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
                if (stackChatScope) {
                  return Column(
                    key: const ValueKey('chat-scope-stacked'),
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [server, project],
                  );
                }
                return Row(
                  key: const ValueKey('chat-scope-inline'),
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * .5,
                      ),
                      child: server,
                    ),
                    ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text('·', style: scopeStyle),
                      ),
                    ),
                    Expanded(child: project),
                  ],
                );
              },
            ),
      actions: [
        if (SessionForkCue.isVisible(parentSessionId))
          Center(
            child: SessionForkCue(
              parentSessionId: parentSessionId,
              forkAfterRowId: forkAfterRowId,
              onTap: (parentId, forkRowId) => unawaited(
                _run(() => _openParentChat(chat, forkAfterRowId: forkRowId)),
              ),
            ),
          ),
        StudioButtonPress(
          child: PopupMenuButton<String>(
            tooltip: 'Chat actions',
            icon: const Icon(Icons.more_vert),
            onSelected: (action) {
              if (action == 'refresh') {
                unawaited(_run(controller.refresh));
              } else if (action == 'find') {
                unawaited(_openFind(chat));
              } else if (action == 'export') {
                unawaited(_openExport(chat));
              } else if (action == 'account-usage') {
                _openAccountUsageScreen(chat);
              } else if (action == 'items') {
                unawaited(_run(() => _openChatItems(chat)));
              } else if (action == 'files') {
                unawaited(_openChatFiles(chat));
              } else if (action == 'git') {
                final review = controller.openGitReview(chat);
                final scope = chat.title;
                unawaited(
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) =>
                          GitReviewScreen(session: review, scope: scope),
                    ),
                  ),
                );
              } else if (action == 'screen') {
                unawaited(_run(() => _openScreen(chat)));
              } else if (action == 'parent') {
                unawaited(
                  _run(
                    () => _openParentChat(chat, forkAfterRowId: forkAfterRowId),
                  ),
                );
              } else if (action == 'delete') {
                deleteChat();
              }
            },
            itemBuilder: (menuContext) => [
              _chatActionMenuItem(
                menuContext,
                value: 'screen',
                icon: Icons.monitor_outlined,
                label: 'View screen',
              ),
              _chatActionMenuItem(
                menuContext,
                value: 'items',
                icon: Icons.collections_bookmark_outlined,
                label: 'Chat items',
              ),
              _chatActionMenuItem(
                menuContext,
                value: 'files',
                icon: Icons.folder_open_outlined,
                label: 'Files',
              ),
              _chatActionMenuItem(
                menuContext,
                value: 'find',
                icon: Icons.search,
                label: 'Find in chat',
              ),
              _chatActionMenuItem(
                menuContext,
                value: 'export',
                icon: Icons.download_outlined,
                label: 'Export chat',
              ),
              _chatActionMenuItem(
                menuContext,
                value: 'git',
                icon: Icons.account_tree_outlined,
                label: 'Git review',
              ),
              _chatActionMenuItem(
                menuContext,
                value: 'account-usage',
                icon: Icons.bar_chart_outlined,
                label: 'Account usage',
              ),
              if (parentSessionId != null)
                _chatActionMenuItem(
                  menuContext,
                  value: 'parent',
                  icon: Icons.subdirectory_arrow_left,
                  label: 'Parent chat',
                ),
              const PopupMenuDivider(),
              _chatActionMenuItem(
                menuContext,
                value: 'refresh',
                icon: Icons.refresh,
                label: 'Refresh workspace',
                enabled: !controller.refreshingWorkspace,
              ),
              const PopupMenuDivider(),
              _chatActionMenuItem(
                menuContext,
                value: 'delete',
                icon: Icons.delete_outline,
                label: 'Delete',
                enabled: canDelete,
                destructive: true,
              ),
            ],
          ),
        ),
      ],
    );
  }

  StudioPopupMenuItem<String> _chatActionMenuItem(
    BuildContext context, {
    required String value,
    required IconData icon,
    required String label,
    bool enabled = true,
    bool destructive = false,
  }) {
    final theme = Theme.of(context);
    final iconColor = !enabled
        ? theme.disabledColor
        : destructive
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    final textColor = !enabled
        ? theme.disabledColor
        : destructive
        ? theme.colorScheme.error
        : theme.colorScheme.onSurface;
    return StudioPopupMenuItem<String>(
      value: value,
      enabled: enabled,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: WingSpacing.md),
          Flexible(
            child: Text(label, style: TextStyle(color: textColor)),
          ),
        ],
      ),
    );
  }

  Widget _conversationPage(
    BuildContext context,
    ProfileChat chat,
    BotRecord? bot,
  ) => ConversationReadingScope(
    key: ValueKey(('reading', chat.key)),
    builder: (context) => _readingConversationPage(context, chat, bot),
  );

  Widget _readingConversationPage(
    BuildContext context,
    ProfileChat chat,
    BotRecord? bot,
  ) {
    _bots.setSelectedAvatar(bot?.scope);
    final queueControl = chat.composer.observation.queueControl;
    final conversation = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (ConversationReadingScope.maybeOf(context)?.active == true) {
            ConversationReadingScope.maybeOf(context)!.exit();
          } else if (_scaffoldKey.currentState?.isDrawerOpen == true) {
            _scaffoldKey.currentState?.closeDrawer();
          } else if (_liveWorkDock.currentState?.dismiss() == true) {
            return;
          } else if (_recentSwitcher.currentState?.dismissStack() == true) {
            return;
          } else if (chat.composer.observation.editingEntry != null) {
            unawaited(_run(() => controller.cancelQueuedPromptEdit(chat)));
          } else {
            _leaveChat();
          }
        }
      },
      child: _retainedConversationFrame(
        chat,
        _retainedConversationHeader(context, chat, bot),
        StudioPageLoading(
          active:
              chat.refreshingConversation ||
              controller.refreshingWorkspace ||
              chat.branchingAnswer ||
              chat.changingIntelligence ||
              _loadingIntelligence == chat.key ||
              queueControl != null ||
              (chat.composer.observation.saving && _promotingMessage != chat) ||
              chat.composer.observation.steering ||
              chat.runtime.approvalResponding ||
              chat.auditingCurrentApproval,
          label: chat.refreshingConversation
              ? 'Refreshing conversation'
              : controller.refreshingWorkspace
              ? 'Refreshing workspace'
              : chat.branchingAnswer
              ? 'Preparing answer'
              : queueControl != null
              ? queueControl.label
              : chat.composer.observation.steering
              ? 'Steering message'
              : chat.composer.observation.saving
              ? 'Saving message'
              : chat.runtime.approvalResponding
              ? 'Sending approval decision'
              : chat.auditingCurrentApproval
              ? 'Auditing command'
              : 'Updating model settings',
          child: StudioLoadingRegion(
            busy: controller.switching || chat.refreshingConversation,
            available:
                !chat.runtime.opening || chat.reading.messages.isNotEmpty,
            label: 'Updating conversation',
            child: Column(
              children: [
                WorkspaceConnectionStatus(
                  status: controller.connectionStatus,
                  showHint:
                      chat.runtime.openingError == null &&
                      (!chat.runtime.opening ||
                          chat.reading.messages.isNotEmpty),
                ),
                if (controller.error != null)
                  MaterialBanner(
                    content: StudioError(controller.error!),
                    actions: [
                      StudioButtonPress(
                        child: TextButton(
                          onPressed: () => _run(controller.resumeConnection),
                          child: const Text('Retry'),
                        ),
                      ),
                    ],
                  ),
                if (chat.runtime.openingError != null &&
                    chat.reading.messages.isNotEmpty)
                  MaterialBanner(
                    forceActionsBelow: true,
                    content: StudioError(chat.runtime.openingError!),
                    actions: [
                      StudioButtonPress(
                        child: IconButton(
                          tooltip: 'Retry',
                          onPressed:
                              controller.recovering ||
                                  chat.refreshingConversation
                              ? null
                              : () => _run(
                                  () => controller.retryConversation(chat),
                                ),
                          icon: const Icon(Icons.refresh),
                        ),
                      ),
                    ],
                  ),
                if (!chat.readingInboxResult)
                  ListenableBuilder(
                    listenable: controller.providerAuthHealth,
                    builder: (context, _) {
                      final profileName = chat.key.workspace.profileName;
                      final stale = controller.providerAuthHealth
                          .staleForProfile(profileName);
                      if (stale.isEmpty) return const SizedBox.shrink();
                      final targetProvider = chat.provider?.trim();
                      final health =
                          (targetProvider != null && targetProvider.isNotEmpty
                              ? stale
                                    .where(
                                      (item) =>
                                          normalizeProviderAuthSlug(
                                            item.provider,
                                          ) ==
                                          normalizeProviderAuthSlug(
                                            targetProvider,
                                          ),
                                    )
                                    .firstOrNull
                              : null) ??
                          stale.first;
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(
                          WingSpacing.md,
                          WingSpacing.xs,
                          WingSpacing.md,
                          0,
                        ),
                        child: ProviderAuthRecoveryBanner(
                          health: health,
                          onRefreshAuth: () => controller.refreshProviderAuth(
                            health.provider,
                            profile: profileName,
                          ),
                          onSignIn: controller.hasAdministrationTransport
                              ? () async {
                                  final admin = controller
                                      .administration()
                                      .profile(profileName);
                                  await Navigator.of(context).push<void>(
                                    MaterialPageRoute(
                                      builder: (_) => providerRecoveryPage(
                                        profile: admin,
                                        providerId: health.provider,
                                        authHealthStore:
                                            controller.providerAuthHealth,
                                      ),
                                    ),
                                  );
                                }
                              : null,
                        ),
                      );
                    },
                  ),
                Expanded(child: _chat(chat, context, bot)),
              ],
            ),
          ),
        ),
      ),
    );
    return bot == null
        ? conversation
        : BotConversationScope(
            bot: bot,
            name: bot.title,
            onSenderTap: (anchor) =>
                unawaited(_openBotSettings(bot, routeContext: anchor)),
            child: conversation,
          );
  }

  Future<void> _openScreen(ProfileChat chat) async {
    final workspace = controller;
    bool current() =>
        mounted &&
        identical(controller, workspace) &&
        !controller.switching &&
        identical(controller.current?.chat, chat) &&
        _showsInlineConversation;
    final session = await _bots.openScreen(chat.key.workspace, canUse: current);
    if (session == null) return;
    if (!mounted || !current()) {
      session.dispose();
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BotScreenView(
          createSession: () => session,
          conversation: workspace,
          readConversation: () =>
              [
                    for (final row in [
                      ...chat.reading.messages,
                      ?chat.reading.streamingMessage,
                    ])
                      TranscriptMessage.fromRow(row),
                  ]
                  .where(
                    (message) =>
                        message.kind == TranscriptMessageKind.dialogue &&
                        message.text.isNotEmpty,
                  )
                  .toList(),
          readRequest: () =>
              chat.runtime.pendingQuestion?.question ??
              (chat.runtime.secureInput != null
                  ? 'The agent needs private input. Return to chat to answer securely.'
                  : chat.runtime.approvals.isNotEmpty
                  ? 'The agent needs your approval. Open the conversation to review it.'
                  : null),
          sendMessage: (text) async {
            if (!current()) {
              throw StateError('This conversation is no longer active.');
            }
            await workspace.queueScreenMessage(chat, text);
          },
        ),
      ),
    );
  }

  Future<void> _openFind(ProfileChat chat) async {
    await showChatFindSheet(
      context,
      createSession: () => controller.openReadingSession(chat),
    );
  }

  Future<void> _openExport(ProfileChat chat) async {
    final outcome = await showConversationExportSheet(
      context,
      createSession: () => controller.openExportSession(chat),
    );
    if (mounted && outcome == ConversationExportOutcome.saved) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Conversation saved')));
    }
  }

  Future<void> _openChatFiles(ProfileChat chat) async {
    final initialPath = controller.chatFilesInitialDirectory(chat);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ServerFilesScreen(
          createSession: () => controller.openChatFilesWorkspace(chat),
          initialPath: initialPath,
        ),
      ),
    );
  }

  Future<void> _openProjectFiles(
    WorkspaceScope scope,
    BrowserProject project,
  ) async {
    final dir = project.directory.trim();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ServerFilesScreen(
          createSession: () => controller.openProjectFilesWorkspace(
            scope,
            initialDirectory: dir.isEmpty ? null : dir,
            projectName: project.name,
          ),
          initialPath: dir.isEmpty ? null : dir,
          title: project.name.trim().isEmpty
              ? 'Files'
              : '${project.name} files',
        ),
      ),
    );
  }

  String? _savedPromptBlockedReason(ProfileChat chat, {required bool restore}) {
    final action = restore ? 'restore a checkpoint' : 'edit this message';
    if (controller.connectionStatus.access !=
            ConnectionAvailability.available ||
        controller.connectionStatus.phase ==
            ServerConnectionPhase.reconnecting ||
        chat.runtime.reconnecting ||
        chat.runtime.offline) {
      return 'Reconnect to $action.';
    }
    if (chat.runtime.execution == ChatExecution.submitting ||
        chat.composer.observation.sending) {
      return 'Wait for the message to finish sending to $action.';
    }
    if (chat.runtime.commandRunning) {
      return 'Wait for the current command to finish to $action.';
    }
    if (chat.runtime.changingAnswer || chat.branchingAnswer) {
      return 'Wait for the current revision to finish to $action.';
    }
    return 'Cannot $action right now.';
  }

  ChatReadingFocus? _readingFocus(ProfileChat chat) {
    final focus = controller.readingFocus(chat);
    if (focus != null) {
      _renderedReadingFocus = (controller, focus);
    }
    return focus;
  }

  Future<void> _openOutputsScreen(
    ProfileChat chat, {
    required ChatOutputsSession Function(TranscriptResourceSession files)
    createSession,
    ChatOutput? initialOutput,
  }) async {
    final files = _retainTraceResources(chat);
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatOutputsScreen(
            chatTitle: chat.title,
            initialOutput: initialOutput,
            createSession: () => createSession(files),
          ),
        ),
      );
    } finally {
      _releaseTraceResources(files);
    }
  }

  Future<void> _openChatItems(ProfileChat chat) => _openOutputsScreen(
    chat,
    createSession: (files) => files.createChatItemsSession(),
  );

  Future<void> _openAnswerOutput(ProfileChat chat, ChatOutput output) =>
      _openOutputsScreen(
        chat,
        initialOutput: output,
        createSession: (files) => files.createOutputsSession(),
      );

  bool _ownsRenderedChat(
    ProfileWorkspaceController workspace,
    ProfileChat chat,
    ProfileSessionKey owner,
  ) =>
      mounted &&
      identical(controller, workspace) &&
      identical(workspace.notificationChat ?? workspace.current?.chat, chat) &&
      chat.key == owner;

  Future<bool> _downloadAnswerOutput(
    ProfileChat chat,
    ChatOutput output,
  ) async {
    final owner = chat.key;
    final capturedController = controller;
    final files = _retainTraceResources(chat);
    try {
      return await files.files.downloadAndSave(
        output.path!,
        admitPresentation: () =>
            _ownsRenderedChat(capturedController, chat, owner) &&
            ModalRoute.of(context)?.isCurrent == true,
      );
    } finally {
      _releaseTraceResources(files);
    }
  }

  Future<void> _shareToolResource(ProfileChat chat, ChatOutput output) async {
    final owner = chat.key;
    final capturedController = controller;
    final files = _retainTraceResources(chat);
    try {
      await files.files.downloadAndShare(
        output.path!,
        admitPresentation: () =>
            _ownsRenderedChat(capturedController, chat, owner) &&
            ModalRoute.of(context)?.isCurrent == true,
      );
    } finally {
      _releaseTraceResources(files);
    }
  }

  (ProfileWorkspaceController, ProfileChat, ProfileSessionKey)?
  _resourceCallbackOwner;
  ({
    Future<Uint8List> Function(String) image,
    Future<void> Function(ChatOutput) open,
    Future<void> Function(ChatOutput) share,
    Future<bool> Function(ChatOutput) save,
  })?
  _resourceCallbackBundle;

  ({
    Future<Uint8List> Function(String) image,
    Future<void> Function(ChatOutput) open,
    Future<void> Function(ChatOutput) share,
    Future<bool> Function(ChatOutput) save,
  })
  _resourceCallbacks(ProfileChat chat) {
    final capturedController = controller;
    final owner = (capturedController, chat, chat.key);
    if (_resourceCallbackOwner == owner) return _resourceCallbackBundle!;
    void requireOwner() {
      if (!_ownsRenderedChat(capturedController, chat, owner.$3)) {
        throw StateError('This conversation resource owner is closed.');
      }
    }

    _resourceCallbackOwner = owner;
    return _resourceCallbackBundle = (
      image: (path) async {
        requireOwner();
        final bytes = await _loadAttachmentImage(chat, path);
        requireOwner();
        return bytes;
      },
      open: (output) async {
        requireOwner();
        await _openAnswerOutput(chat, output);
      },
      share: (output) async {
        requireOwner();
        await _shareToolResource(chat, output);
      },
      save: (output) async {
        requireOwner();
        return _downloadAnswerOutput(chat, output);
      },
    );
  }

  Future<Uint8List> _loadAttachmentImage(ProfileChat chat, String path) async {
    final files = _retainTraceResources(chat);
    try {
      return await files.loadImage(path);
    } finally {
      _releaseTraceResources(files);
    }
  }

  TranscriptResourceSession _retainTraceResources(ProfileChat chat) {
    final files = controller.traceResources(chat.key);
    _traceResources.add(files);
    return files;
  }

  void _releaseTraceResources(TranscriptResourceSession files) {
    if (_traceResources.remove(files)) files.dispose();
  }

  ((ProfileSessionKey, String, String), String)? _approvalError;
  ((ProfileSessionKey, String, String), String)? _composerAnswerError;

  Widget _questionPanel(ProfileChat chat) {
    final payload = chat.runtime.questions!;
    final question = payload.pending!;
    final key = (chat.key, chat.runtime.runtimeId, question.requestId);
    final error = _composerAnswerError;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GatewayClarifyDialog(
          key: ValueKey((chat.key, question.requestId)),
          requests: payload.questions,
          answeredIds: payload.answeredIds,
          lockedAnswers: payload.lockedAnswers,
          onActivity: () => unawaited(
            controller.reportClarifyActivity(chat, question.requestId),
          ),
          onSkip: () => controller.skipClarification(chat, payload),
          onRespond: (answers) =>
              controller.clarifySet(chat, answers, expectedRequest: payload),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (error != null && error.$1 == key)
              Expanded(
                child: StudioError(
                  error.$2,
                  icon: Icons.keyboard_return,
                  framed: false,
                ),
              )
            else
              const Spacer(),
            ListenableBuilder(
              listenable: Listenable.merge([
                controller.composerChanges,
                controller,
              ]),
              builder: (context, _) => StudioButtonPress(
                child: IconButton(
                  tooltip: 'Answer with composer text',
                  onPressed: controller.canAnswerWithComposer(chat)
                      ? () {
                          if (_composerAnswerError != null) {
                            setState(() => _composerAnswerError = null);
                          }
                          _run(
                            () => controller.answerWithComposer(chat),
                            onFailure: (message) {
                              if (!_hasChatFocus ||
                                  controller.current?.chat != chat ||
                                  chat.runtime.runtimeId != key.$2 ||
                                  chat.runtime.pendingQuestion?.requestId !=
                                      key.$3) {
                                return;
                              }
                              setState(
                                () => _composerAnswerError = (key, message),
                              );
                            },
                          );
                        }
                      : null,
                  icon: chat.answeringQuestion
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.keyboard_return),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _openParentChat(ProfileChat chat, {int? forkAfterRowId}) async {
    final error = await controller.openParentChat(
      chat,
      forkAfterRowId: forkAfterRowId,
    );
    if (error != null && mounted) {
      showTransientError(context, error, errorKey: ('parent-jump', chat.key));
    }
  }

  Future<void> _openReplyTarget(
    ProfileChat chat,
    MessageReplyQuote quote,
  ) async {
    final error = await controller.jumpToMessage(
      chat,
      rowId: quote.rowId,
      messageId: quote.messageId,
    );
    if (error != null && mounted) {
      showTransientError(context, error, errorKey: ('reply-jump', chat.key));
    }
  }

  Widget _answer(
    BuildContext itemContext,
    ProfileChat chat,
    TranscriptTimelineEntry entry, {
    required List<Map<String, dynamic>> capturedRows,
    bool showCopyHeader = true,
    bool allowSavedActions = true,
  }) {
    if (entry.suppressed) return const SizedBox.shrink();
    if (entry.message.kind == TranscriptMessageKind.voice) {
      return ProfileMessage(
        key: ValueKey(entry.presentationId),
        message: entry.message,
        loadImages: false,
      );
    }
    final displayedHistory = capturedRows;
    // Resolve only the captured immutable input used by existing runtime commands.
    // The ordinal itself never admits an execution or a replacement chat.
    final message = displayedHistory[entry.sourceIndex];
    final attachmentImagesAvailable =
        controller.connectionStatus.transportAvailability ==
        ConnectionAvailability.available;
    final attachmentImagesReconnecting =
        !attachmentImagesAvailable &&
        controller.connectionStatus.recoveryAttemptInProgress;
    if (entry.message.kind == TranscriptMessageKind.botMessage) {
      final handle = entry.message.senderHandle;
      final appearance = handle == null
          ? null
          : _senderAppearances.putIfAbsent((
              chat.key,
              handle,
            ), () => _bots.appearanceForSender(chat.key.workspace, handle));
      return FutureBuilder<BotRecord?>(
        key: ValueKey((chat.key, entry.presentationId, handle)),
        future: appearance,
        builder: (context, snapshot) => ProfileMessage(
          message: entry.message,
          senderAppearance: snapshot.data,
          loadAttachmentImage: _resourceCallbacks(chat).image,
          videoThumbnailScope: chat.composer.videoThumbnailScope,
          attachmentImagesAvailable: attachmentImagesAvailable,
          attachmentImagesReconnecting: attachmentImagesReconnecting,
          onOpenRemoteFile: _resourceCallbacks(chat).open,
          onDownloadRemoteFile: _resourceCallbacks(chat).save,
        ),
      );
    }
    final savedPrompt = allowSavedActions && entry.editablePrompt;
    final editablePrompt =
        allowSavedActions && controller.isEditablePromptRow(chat, message);
    final savedAnswer = allowSavedActions && entry.branchAnswer;
    final enabled =
        chat.readOnlyReason == null &&
        !chat.runtime.opening &&
        !chat.runtime.offline &&
        !controller.recovering &&
        !chat.runtime.blocksTurnAdmission &&
        !chat.runtime.changingAnswer &&
        !chat.branchingAnswer &&
        !chat.changingIntelligence &&
        !chat.runtime.commandRunning &&
        !controller.switching;
    final replyTo = entry.message.role == 'user'
        ? MessageReplyQuote.fromRow(message)
        : null;
    final replyQuote = chat.readOnlyReason == null
        ? ProfileTranscript.replyQuoteFor(entry, message)
        : null;
    final onReplyHandler = ProfileTranscript.onReplyOf(itemContext);
    final onOpenReplyTarget = ProfileTranscript.onOpenReplyTargetOf(
      itemContext,
    );
    final onFollowUpRemoteReport = ProfileTranscript.onFollowUpRemoteReportOf(
      itemContext,
    );
    final onOpenRemoteAgent = ProfileTranscript.onOpenRemoteAgentOf(
      itemContext,
    );
    final remoteAvatarBytesFor = ProfileTranscript.remoteAvatarBytesForOf(
      itemContext,
    );
    final remoteAppearanceFor = ProfileTranscript.remoteAppearanceForOf(
      itemContext,
    );
    final body = ProfileMessage(
      key: ValueKey(entry.presentationId),
      message: entry.message,
      showCopyHeader: showCopyHeader,
      replyTo: replyTo,
      onReply: replyQuote != null && onReplyHandler != null
          ? () => onReplyHandler(replyQuote)
          : null,
      onOpenReplyTarget: onOpenReplyTarget,
      onFollowUpRemoteReport: onFollowUpRemoteReport,
      onOpenRemoteAgent: onOpenRemoteAgent,
      remoteAvatarBytesFor: remoteAvatarBytesFor,
      remoteAppearanceFor: remoteAppearanceFor,
      onReadAloud: entry.message.role == 'assistant'
          ? () => _run(() => _requestReadAloud(chat, message))
          : null,
      showEditAction: editablePrompt,
      showRestoreAction: savedPrompt,
      onRestore: savedPrompt && controller.canRestoreSavedPrompt(chat, message)
          ? () => _restoreSavedMessage(chat, message)
          : null,
      restoreDisabledReason:
          savedPrompt && !controller.canRestoreSavedPrompt(chat, message)
          ? _savedPromptBlockedReason(chat, restore: true)
          : null,
      onEdit: editablePrompt && controller.canEditSavedPrompt(chat, message)
          ? () => _editSavedMessage(chat, message)
          : null,
      editDisabledReason:
          editablePrompt && !controller.canEditSavedPrompt(chat, message)
          ? _savedPromptBlockedReason(chat, restore: false)
          : null,
      actions: savedAnswer
          ? _answerActions(
              chat,
              message,
              enabled: enabled,
              messageId: entry.savedMessageId!,
            )
          : null,
      readingAloud:
          _voiceOutput.owner == controller.voiceReplyKey(chat, message),
      loadAttachmentImage: _resourceCallbacks(chat).image,
      videoThumbnailScope: chat.composer.videoThumbnailScope,
      attachmentImagesAvailable: attachmentImagesAvailable,
      attachmentImagesReconnecting: attachmentImagesReconnecting,
      onOpenRemoteFile: _resourceCallbacks(chat).open,
      onShareRemoteFile: _resourceCallbacks(chat).share,
      onDownloadRemoteFile: _resourceCallbacks(chat).save,
    );
    if (chat.reading.isVoiceTaskReply(message)) {
      return AnchoredExpansionTile(
        key: ValueKey((chat.key, entry.presentationId, 'voice-task')),
        title: Text(
          'Hermes task details',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        shape: const Border(),
        collapsedShape: const Border(),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [body],
      );
    }
    return body;
  }

  Widget _answerActions(
    ProfileChat chat,
    Map<String, dynamic> message, {
    required bool enabled,
    required int messageId,
  }) {
    return AnswerActions(
      key: ValueKey('answer-actions-$messageId'),
      busy: chat.runtime.changingAnswer,
      onReadAloud: () => _run(() => _requestReadAloud(chat, message)),
      readingAloud:
          _voiceOutput.owner == controller.voiceReplyKey(chat, message),
      branchUnavailableReason:
          controller.branchAnswerRestriction(chat, message: message) ??
          (chat.runtime.commandRunning
              ? 'Wait for the current command to finish before branching.'
              : null),
      onBranch: controller.canBranchAnswer(chat) && !chat.runtime.commandRunning
          ? () => _openConversationDestination(
              (current) async => (await controller.branchAnswer(
                chat,
                chat.reading.messages.indexWhere(
                  (row) => answerMessageId(row) == messageId,
                ),
                isCurrentRequest: current,
              ))?.key,
              title: 'New chat',
              label: 'Forking chat',
              owner: chat.key.workspace,
              resumeStoredChat: false,
              origin: AppDestination.chats,
            )
          : null,
      onRegenerate: enabled
          ? () => _regenerateSavedAnswer(chat, message)
          : null,
    );
  }

  int _laterUserTurns(ProfileChat chat, Map<String, dynamic> message) {
    final index = chat.reading.messages.indexWhere(
      (row) => answerMessageId(row) == answerMessageId(message),
    );
    if (index < 0) return 0;
    return chat.reading.messages
        .skip(index + 1)
        .where(isHumanAnswerPrompt)
        .length;
  }

  String _revisionImpact(int turns) {
    return turns == 0
        ? 'This answer is replaced and the prompt runs again.'
        : 'This removes $turns later user ${turns == 1 ? 'turn' : 'turns'} and their answers, then runs this prompt again.';
  }

  Future<void> _regenerateSavedAnswer(
    ProfileChat chat,
    Map<String, dynamic> message,
  ) async {
    final laterTurns = _laterUserTurns(chat, message);
    if (laterTurns > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => StudioDialog(
          title: const Text('Replace this answer and later work?'),
          content: Text(_revisionImpact(laterTurns)),
          actions: [
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Cancel regeneration',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context, false),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Regenerate and remove later turns',
                icon: const Icon(Icons.refresh),
                onPressed: () => Navigator.pop(context, true),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _run(
      () => controller.branchAnswer(
        chat,
        chat.reading.messages.indexWhere(
          (row) => answerMessageId(row) == answerMessageId(message),
        ),
        regenerate: true,
        expectedLaterTurns: laterTurns,
      ),
    );
  }

  Future<void> _restoreSavedMessage(
    ProfileChat chat,
    Map<String, dynamic> message,
  ) async {
    final confirmed = await showDialog<int>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final laterTurns = _laterUserTurns(chat, message);
          return StudioDialog(
            insetPadding: const EdgeInsets.all(WingSpacing.lg),
            titleTextStyle: Theme.of(context).textTheme.titleMedium,
            title: const Text('Restore to this checkpoint?'),
            scrollable: true,
            content: Text(_revisionImpact(laterTurns)),
            actions: [
              StudioButtonPress(
                child: IconButton(
                  key: const ValueKey('restore-message-cancel'),
                  tooltip: 'Cancel restore',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
              StudioButtonPress(
                child: IconButton(
                  key: const ValueKey('restore-message-confirm'),
                  tooltip: 'Restore and rerun',
                  onPressed: controller.canRestoreSavedPrompt(chat, message)
                      ? () => Navigator.pop(context, laterTurns)
                      : null,
                  icon: const Icon(Icons.undo),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != null && mounted) {
      await _run(
        () => controller.restoreSavedPrompt(
          chat,
          message,
          expectedLaterTurns: confirmed,
        ),
      );
    }
  }

  Future<void> _editSavedMessage(
    ProfileChat chat,
    Map<String, dynamic> message,
  ) async {
    final target = controller.capturePromptEditTarget(chat, message);
    await showSavedPromptEditSheet(
      context,
      initialText: answerMessageDisplayText(message),
      laterTurns: () => controller.laterUserTurnsForPrompt(chat, target),
      canEdit: () => controller.canEditPromptTarget(chat, target),
      turnOngoing: () =>
          !chat.runtime.changingAnswer && chat.runtime.blocksTurnAdmission,
      listenable: controller,
      errorMessage: () => chat.runtime.error,
      onSubmit: (text, {required expectedLaterTurns}) =>
          controller.editPromptTarget(
            chat,
            target,
            text,
            expectedLaterTurns: expectedLaterTurns,
          ),
    );
  }

  Widget _approvalTailPanel(ProfileChat chat, ChatApproval request) {
    final expired = chat.runtime.expiredApprovalRule;
    final key = (chat.key, chat.runtime.runtimeId, request.requestId);
    final error = _approvalError;
    void respond(
      GatewayApprovalChoice choice,
      String? reason,
      List<int>? include,
    ) {
      if (_approvalError != null) {
        setState(() => _approvalError = null);
      }
      _run(
        () => controller.approve(
          chat,
          choice.wireValue,
          requestId: request.requestId,
          correlation: request.correlation,
          reason: reason,
          include: include,
        ),
        onFailure: (message) {
          if (!_hasChatFocus ||
              controller.current?.chat != chat ||
              chat.runtime.runtimeId != key.$2 ||
              chat.runtime.approval?.requestId != key.$3) {
            return;
          }
          setState(() => _approvalError = (key, message));
        },
      );
    }

    return _notificationAnchor(
      chat,
      'approval',
      request.requestId,
      GatewayApprovalPanel(
        key: ValueKey((chat.key, request.correlation)),
        request: request.request,
        expiredRule: expired,
        onSaveExpiredRule: expired == null
            ? null
            : () => unawaited(
                controller.saveExpiredApprovalRule(chat, expired),
              ),
        onDismissExpiredRule: expired == null
            ? null
            : () =>
                controller.dismissExpiredApprovalRule(chat, expired.requestId),
        savingExpiredRule:
            expired != null &&
            chat.isSavingExpiredApprovalRule(expired.requestId),
        expiredRuleError: expired == null
            ? null
            : chat.expiredApprovalRuleError(expired.requestId),
        position: chat.runtime.approvalPosition,
        total: chat.runtime.approvalTotal,
        requestIdentity: request.correlation,
        auditState: chat.approvalAuditState(request),
        auditListenable: controller,
        readAuditState: () => chat.approvalAuditState(request),
        readBusy: () => chat.runtime.approvalResponding,
        readEnabled: () =>
            !chat.runtime.approvalResponding && !chat.runtime.reconnecting,
        readStillPending: () => chat.runtime.approvals.any(
          (item) =>
              item.requestId == request.requestId &&
              item.correlation == request.correlation,
        ),
        onEnsureAudit: () => controller.ensureApprovalAudit(chat, request),
        onRunAudit: () =>
            unawaited(controller.auditApproval(chat, request, force: true)),
        enabled:
            !chat.runtime.approvalResponding && !chat.runtime.reconnecting,
        error: error != null && error.$1 == key ? error.$2 : null,
        busy: chat.runtime.approvalResponding,
        onRespond: (choice, reason) => respond(choice, reason, null),
        onRespondWithInclude: respond,
      ),
    );
  }

  Widget _chat(ProfileChat chat, BuildContext context, BotRecord? bot) {
    final nearby = controller.nearbyReadingMessages(chat);
    final live = nearby == null ? chat.reading.streamingMessage : null;
    final groupStarted = CompletionDiagnostics.enabled
        ? CompletionDiagnostics.start()
        : 0;
    final liveAnswering = nearby == null && _liveAnswering(chat);
    final projection = ChatTranscriptProjection(
      savedRows: nearby ?? chat.reading.messages,
      requestActivities: chat.reading.requestActivities,
      readingWindow: nearby != null,
      streamingMessage: live,
      runtime: chat.runtime,
      presentationId: chat.reading.messagePresentationId,
      liveAnswering: liveAnswering,
    );
    final displayRows = projection.rows;
    final voice = LiveVoiceScope.maybeOf(context)?.session;
    final timeline = nearby == null && voice != null
        ? projection.timeline.withVoiceTurns(voice.transcript(chat.key))
        : projection.timeline;
    // Put the following reply's Copy beside its own Activity disclosure. The
    // immutable section identity keeps normal, paged and Find views consistent.
    final activityReplies = <Object, TranscriptTimelineEntry>{};
    for (var i = 0; i + 1 < timeline.sections.length; i++) {
      final section = timeline.sections[i];
      final next = timeline.sections[i + 1];
      final reply = next.messages.last;
      if (section.isActivity &&
          !section.hasLatestReview &&
          !next.isActivity &&
          reply.role == 'assistant' &&
          reply.message.kind == TranscriptMessageKind.dialogue) {
        activityReplies[section.presentationIds.last] = reply;
      }
    }
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.finish(
        'transcript.group_sync',
        groupStarted,
        values: {
          'rows':
              (nearby ?? chat.reading.messages).length + (live == null ? 0 : 1),
          'sections': timeline.sections.length,
        },
      );
    }
    final activity = _conversationActivity(
      chat,
      entries: projection.activity,
      beforeMessagePresentationId:
          projection.retainedActivityBeforePresentationId,
      hasSavedLiveActivity: timeline.adjacentLiveActivity != null,
    );
    final focus = _readingFocus(chat);
    List<Widget> buildWorkPanels() => [
      if (chat.sessionControl?.goal != null)
        ProfileGoalPanel(
          key: ValueKey(('goal', chat.key)),
          session: _supervisionFor(chat),
          onEditGoal: (goal, text) => controller.editGoal(chat, goal, text),
          onContinueGoal: (_) => controller.continueGoal(chat),
          onDismissStaleGoal: (_) => controller.dismissStaleGoal(chat),
          sessionBusy: chat.runtime.executionActive,
        ),
      if (chat.sessionControl?.loop != null ||
          chat.sessionControl?.heartbeat != null)
        ProfileBackgroundWorkPanel(
          key: ValueKey(('background', chat.key)),
          session: _supervisionFor(chat),
        ),
    ];
    final content = SkillReaderScope(
      createReader: (document) => controller.skillReader(
        document.readerTarget,
        chat.key.workspace.profileName,
      ),
      child: ConversationLayout(
        needsInput: chat.runtime.needsInput,
        transcript: ProfileTranscript(
          controller: _transcriptController,
          outcomes: chat.outcomes,
          key: ValueKey((
            chat.key,
            _readingFocus(chat)?.offset,
            _readingFocus(chat)?.rowId,
          )),
          presentation: TranscriptPresentation.capture(
            identity: chat.key,
            reader: chat.reading,
            timeline: timeline,
            needsInput: chat.runtime.needsInput,
            inputNeededLabel: chat.runtime.inputNeededLabel,
            turnAdmissionBlocked: chat.runtime.blocksTurnAdmission,
          ),
          openingContent: chat.runtime.opening
              ? ProfileTranscriptOpening(
                  status: controller.connectionStatus,
                  error: chat.runtime.openingError,
                  onRetry: () => controller.retryConversation(chat),
                )
              : null,
          notificationReading: chat.reading,
          onReadThrough: (id) => controller.acknowledgeVisibleReading(chat, id),
          onAnswerRead: (target) =>
              controller.notificationAnswerRead(chat, target),
          onRefreshHistory: () => controller.refreshHistory(chat),
          onLoadOlder: () => controller.loadOlderMessages(chat),
          loadFullToolOutput: (preview) =>
              controller.readFullToolOutput(chat, preview),
          activityTrailingBuilder: (section) {
            if (bot != null) return null;
            final reply = activityReplies[section.presentationIds.last];
            if (reply == null) return null;
            return reply.streaming
                ? const SizedBox(width: 44, height: 48)
                : ProfileMessage.copyAction(context, reply.message);
          },
          messageBuilder: (entry) => Builder(
            builder: (itemContext) => _answer(
              itemContext,
              chat,
              entry,
              capturedRows: displayRows,
              showCopyHeader: !activityReplies.values.any(
                (reply) => reply.presentationId == entry.presentationId,
              ),
              allowSavedActions: nearby == null,
            ),
          ),
          onReply: (quote) {
            controller.setReplyingTo(chat, quote);
            _composerFocus.requestFocus();
          },
          onOpenReplyTarget: (quote) =>
              unawaited(_openReplyTarget(chat, quote)),
          onCite:
              chat.readOnlyReason == null &&
                  !chat.readingInboxResult &&
                  !_voiceInput.active &&
                  chat.composer.actions().canEditText
              ? (selectedText) {
                  final insertOffset = _composer.selection.isValid
                      ? _composer.selection.extentOffset.clamp(
                          0,
                          _composer.text.length,
                        )
                      : _composer.text.length;
                  unawaited(
                    controller
                        .addCitation(chat, selectedText, offset: insertOffset)
                        .then((cursor) {
                          if (cursor != null &&
                              mounted &&
                              _composerKey == chat.key) {
                            _composer.selection = TextSelection.collapsed(
                              offset: cursor.clamp(0, _composer.text.length),
                            );
                            _composerFocus.requestFocus();
                          }
                        }),
                  );
                }
              : null,
          onFollowUpRemoteReport: chat.readOnlyReason == null
              ? (report) => _stageRemoteFollowUp(
                  chat,
                  RemoteFollowUpContext(
                    agent: report.agent,
                    requestId: report.contextId,
                    preview: report.previewLine.isNotEmpty
                        ? report.previewLine
                        : report.headline,
                  ),
                )
              : null,
          onOpenRemoteAgent: _openRemoteAgentDetail,
          remoteAvatarBytesFor: _remoteAvatarBytesFor,
          remoteAppearanceFor: _remoteAppearanceFor,
          remoteSentHost: _buildRemoteSentCardHost(),
          focusedMessageId: focus?.rowId,
          focusLabel: switch (focus?.origin) {
            ChatReadingOrigin.item => 'Source message',
            ChatReadingOrigin.timeline => 'Earlier history',
            _ => 'Search result',
          },
          focusArchiveWindow: focus?.origin == ChatReadingOrigin.timeline,
          timelineScope: TimelineRailScope.conversation,
          timelineIndex: controller.timelineEntriesFor(chat),
          timelineLoading: controller.timelineJumping(chat),
          timelineBusyRowId: controller.timelineJumpRowId(chat),
          onJumpToTimelineEntry: (entry) async {
            final error = await controller.jumpToTimelinePrompt(chat, entry);
            if (error != null && mounted) {
              showTransientError(
                this.context,
                error,
                errorKey: ('timeline-jump', chat.key),
              );
            }
          },
          notificationAnchors: _chatNotificationAnchors(chat),
          onBackToLatest: _readingFocus(chat) == null
              ? null
              : () => controller.backToLatest(chat),
          loadImage: _resourceCallbacks(chat).image,
          onOpenResource: _resourceCallbacks(chat).open,
          onShareResource: _resourceCallbacks(chat).share,
          activity: activity,
          additionalActivityTabs: liveAnswering
              ? const []
              : [
                  if (chat.sessionControl?.goal != null ||
                      chat.sessionControl?.loop != null ||
                      chat.sessionControl?.heartbeat != null)
                    ProfileActivityTab(
                      id: 'work',
                      label: 'Work',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: buildWorkPanels(),
                      ),
                    ),
                ],
          tail: [
            if (liveAnswering) ...buildWorkPanels(),
            if (chat.composer.observation.error case final error?
                when error != chat.runtime.error)
              StudioError(error),
            if (chat.runtime.error != null &&
                (chat.runtime.failure?.contentRefused != true ||
                    chat.reading.notificationReadTarget?.kind == 'status'))
              chat.reading.notificationReadTarget?.kind == 'status'
                  ? _notificationAnchor(
                      chat,
                      'status',
                      chat.reading.notificationReadTarget!.id,
                      _failureView(chat),
                    )
                  : _failureView(chat),
            if (chat.connectionOperation case final operation?
                when !chat.readingInboxResult)
              HostedConnectionRequestPanel(
                key: ValueKey((chat.key, chat.runtime.runtimeId, operation.id)),
                operation: operation,
                canContinue: controller.canContinueConnectionOperation(
                  chat,
                  operation,
                ),
                canRefresh: controller.canRefreshConnectionOperation(
                  chat,
                  operation,
                ),
                working: chat.connectionOperationWorking,
                onContinue: () =>
                    controller.continueConnectionOperation(chat, operation),
                onRefresh: () =>
                    controller.refreshConnectionOperation(chat, operation),
                onRespond: (target, {required skip, required credentials}) =>
                    controller.respondToConnectionTarget(
                      chat,
                      operation,
                      target,
                      skip: skip,
                      credentials: credentials,
                    ),
                onAuthorize: (target) async {
                  await controller.authorizeConnectionTarget(
                    chat,
                    operation,
                    target,
                    openUrl: (uri) =>
                        launchUrl(uri, mode: LaunchMode.externalApplication),
                  );
                },
                onOpenAccounts: () {
                  if (!controller.canContinueConnectionOperation(
                    chat,
                    operation,
                  )) {
                    return;
                  }
                  final profile = controller.administration().profile(
                    chat.key.workspace.profileName,
                  );
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => profileHostedAppsPage(
                        profile,
                        suggested: operation.suggested,
                        authHealthStore: controller.providerAuthHealth,
                      ),
                    ),
                  );
                },
              ),
            if (chat.runtime.approval case final request?
                when !chat.readingInboxResult)
              _approvalTailPanel(chat, request),
            if (chat.runtime.expiredApprovalRule case final expired?
                when !chat.readingInboxResult && chat.runtime.approval == null)
              ExpiredApprovalRuleCard(
                key: ValueKey((chat.key, 'expired-rule', expired.requestId)),
                rule: expired,
                saving: chat.isSavingExpiredApprovalRule(expired.requestId),
                error: chat.expiredApprovalRuleError(expired.requestId),
                onSaveRule: () => unawaited(
                  controller.saveExpiredApprovalRule(chat, expired),
                ),
                onDismiss: () => controller.dismissExpiredApprovalRule(
                  chat,
                  expired.requestId,
                ),
              ),
            if (chat.runtime.secureInput case final request?
                when !chat.readingInboxResult)
              _notificationAnchor(
                chat,
                'secure',
                request.requestId,
                GatewaySensitivePromptPanel(
                  key: ValueKey((chat.key, request.kind, request.requestId)),
                  request: request,
                  enabled:
                      !chat.runtime.secureResponding &&
                      !chat.runtime.reconnecting,
                  onRespond: (value) => controller.respondSensitivePrompt(
                    chat,
                    value,
                    expectedRequest: request,
                  ),
                ),
              ),
            for (final delivery in chat.sideQuestionDeliveries)
              _notificationAnchor(
                chat,
                delivery.kind == SideQuestionDeliveryKind.backgroundTask
                    ? 'background'
                    : 'side',
                delivery.taskId ?? '',
                SideQuestionDeliveryCard(
                  key: ValueKey((
                    chat.key,
                    delivery.kind,
                    delivery.taskId,
                    delivery.state,
                  )),
                  delivery: delivery,
                ),
              ),
            if (!chat.readingInboxResult &&
                chat.runtime.pendingQuestion != null)
              _notificationAnchor(
                chat,
                'question',
                chat.runtime.pendingQuestion!.requestId,
                _questionPanel(chat),
              )
            else if (!chat.readingInboxResult &&
                chat.runtime.expiredClarificationNotice != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  key: const Key('clarify-expired-notice'),
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: WingRadius.card,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.timer_off_outlined,
                        size: 18,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          chat.runtime.expiredClarificationNotice!,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      StudioButtonPress(
                        child: IconButton(
                          key: const Key('clarify-expired-dismiss'),
                          tooltip: 'Dismiss notice',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () =>
                              controller.dismissExpiredClarification(chat),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        footerBuilder: chat.readingInboxResult
            ? (context, _) => Padding(
                padding: const EdgeInsets.all(WingSpacing.sm),
                child: Text(
                  'Routine running · Reply when it finishes',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              )
            : (context, constraints) => _composerPanel(
                chat,
                constraints,
                hasSavedLiveActivity: timeline.adjacentLiveActivity != null,
              ),
      ),
    );
    return LiveVoiceChatLocation(
      conversation: RecentConversationKey.chat(chat.key),
      enabled: _hasChatFocus,
      child: EmailDraftScope(
        owner: chat.key,
        read: (reference) => controller.readEmailDraft(chat, reference),
        child: InteractiveAnswerScope(
          owner: chat.key,
          enabled: _hasChatFocus && !chat.readingInboxResult,
          read: (id) => controller.readInteractiveAnswer(chat, id),
          send: (id, event) =>
              controller.sendInteractiveAnswer(chat, id, event),
          child: content,
        ),
      ),
    );
  }

  Future<void> _inspectSkill(ProfileChat chat, SlashCommand skill) async {
    final resource = controller.current;
    if (!skill.isSkill || resource == null || resource.chat != chat) return;
    final session = ProfileCapabilitiesSession(resource.gateway);
    try {
      final instructions = await session.instructions(skill.text.substring(1));
      if (!mounted ||
          controller.current != resource ||
          resource.chat != chat ||
          instructions == null) {
        return;
      }
      final document = SkillDocument.fromReceived(
        name: instructions.name,
        content: instructions.content,
        sourcePath: instructions.sourcePath,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SkillDocumentViewer(
            document: document,
            createReader: () => session.reader(document.readerTarget),
          ),
        ),
      );
    } finally {
      session.dispose();
    }
  }

  bool _liveAnswering(ProfileChat chat) =>
      _readingFocus(chat) == null &&
      (chat.runtime.executionActive || chat.runtime.needsInput);

  ConversationActivity _conversationActivity(
    ProfileChat chat, {
    List<ChatActivityEntry>? entries,
    Object? beforeMessagePresentationId,
    bool hasSavedLiveActivity = false,
  }) {
    final remoteAgents = _remoteAgents;
    final remoteAvailable = remoteAgents != null && !remoteAgents.pluginUnavailable;
    final remoteDelegationsVisible =
        remoteAvailable &&
        (remoteAgents.delegations.isNotEmpty ||
            remoteAgents.delegationsError != null ||
            remoteAgents.loadingDelegations);
    final remoteDelegationCount = remoteAvailable
        ? remoteAgents.delegations.length
        : 0;
    return ConversationActivity(
      runtime: chat.runtime,
      entries: entries ?? chat.runtime.activityEntries,
      beforeMessagePresentationId: beforeMessagePresentationId,
      hasSavedLiveActivity: hasSavedLiveActivity,
      goal: chat.sessionControl?.goal,
      activeSubagentCount: chat.currentSubagents
          .where(
            (s) =>
                s.status == GatewaySubagentStatus.running ||
                s.status == GatewaySubagentStatus.queued,
          )
          .length,
      worktrees: chat.worktrees,
      todos: chat.currentTodos,
      inspection: _supervisionFor(chat),
      agentsBuilder: () => ProfileSubagentPanel(
        session: _supervisionFor(chat),
        createResources: controller.traceResources,
      ),
      live: _liveAnswering(chat),
      taskCount: chat.todoRevision == null ? null : chat.currentTodos.length,
      agentCount: chat.subagentsAvailable ? chat.currentSubagents.length : null,
      processCount:
          chat.currentProcesses.isNotEmpty ||
              chat.processesError != null ||
              (_deliveries?.state.visible ?? false) ||
              remoteDelegationsVisible
          ? chat.currentProcesses.length +
                (_deliveries?.state.deliveries.length ?? 0) +
                remoteDelegationCount
          : null,
      processes: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_deliveries case final deliveries?)
            BotDeliveriesPanel(
              session: deliveries,
              onOpen: (delivery) =>
                  unawaited(_openTeammateChat(deliveries, delivery)),
            ),
          if (remoteAvailable)
            RemoteDelegationsPanel(
              session: remoteAgents,
              onFollowUp: chat.readOnlyReason == null
                  ? (followUp) => _stageRemoteFollowUp(chat, followUp)
                  : null,
              onOpenAgent: _openRemoteAgentDetail,
            ),
          ProfileProcessPanel(session: _supervisionFor(chat)),
        ],
      ),
      processSummary: ListenableBuilder(
        listenable: Listenable.merge([
          _supervisionFor(chat),
          ?_deliveries,
          ?remoteAgents,
        ]),
        builder: (context, _) {
          final remoteSummary = remoteAvailable
              ? remoteDelegationsSummary(
                  remoteAgents.delegations,
                  error: remoteAgents.delegationsError,
                )
              : '';
          final summary = [
            _supervisionFor(chat).state.processSummary,
            _deliveries?.state.summary ?? '',
            remoteSummary,
          ].where((text) => text.isNotEmpty).join(' · ');
          return summary.isEmpty
              ? const SizedBox.shrink()
              : ActivityDetailFacts(facts: [summary]);
        },
      ),
      onProcessesSelected: () async {
        await Future.wait([
          _supervisionFor(chat).refreshProcesses(),
          // The dock owns explicit selection feedback for this combined read.
          if (_deliveries case final deliveries?)
            deliveries.refresh(explicit: false),
          if (remoteAvailable)
            remoteAgents.refreshDelegations(explicit: false),
        ]);
      },
    );
  }

  bool _showLiveWorkDock(ProfileChat chat) =>
      _conversationActivity(chat).hasDock;

  void _clearConversationRendering() {
    _conversationFrameInputs = _conversationFrame = null;
    _conversationBody = null;
    _conversationHeaderInputs = _conversationHeader = null;
    _workDockInputs = _workDock = null;
    _contextRingInputs = _contextRing = null;
    _intelligenceButtonInputs = _intelligenceButton = null;
    _composerFieldInputs = _composerField = null;
    _actionButtonInputs = _actionButton = null;
  }

  Object? _workDockInputs;
  Widget? _workDock;
  Widget _composerWorkDock(ProfileChat chat) {
    final session = _supervisionFor(chat);
    final remoteAgents = _remoteAgents;
    final inputs = (
      chat,
      chat.workRevision,
      session,
      _liveWorkDock,
      _deliveries?.state,
      remoteAgents?.delegations,
      remoteAgents?.delegationsError,
      remoteAgents?.loadingDelegations,
      remoteAgents?.pluginUnavailable,
    );
    if (_workDockInputs == inputs) return _workDock!;
    _workDockInputs = inputs;
    return _workDock = _conversationActivity(chat).dock(key: _liveWorkDock);
  }

  Object? _contextRingInputs;
  Widget? _contextRing;
  Widget _composerContextRing(ProfileChat chat) {
    final inputs = (
      chat,
      chat.context,
      chat.promptCache,
      chat.contextCompressions,
      chat.contextRefreshPending,
      chat.contextError,
    );
    if (_contextRingInputs == inputs) return _contextRing!;
    _contextRingInputs = inputs;
    return _contextRing = ContextRing(
      key: ValueKey(('context-ring', chat.key)),
      occupancy: chat.context,
      promptCache: chat.promptCache,
      compressions: chat.contextCompressions,
      loading: chat.contextRefreshPending,
      error: chat.contextError,
      onRefresh: () =>
          unawaited(controller.refreshContext(chat, userInitiated: true)),
    );
  }

  Object? _intelligenceButtonInputs;
  Widget? _intelligenceButton;
  Widget _composerIntelligenceButton(BuildContext context, ProfileChat chat) {
    final runtime = chat.runtime;
    final enabled =
        !runtime.opening &&
        !runtime.offline &&
        !controller.recovering &&
        !runtime.reconnecting &&
        chat.readOnlyReason == null &&
        !runtime.changingAnswer &&
        !runtime.commandRunning &&
        !controller.switching &&
        !chat.changingIntelligence &&
        _loadingIntelligence == null;
    final observation = controller.modelObservation(chat);
    final inputs = (
      context,
      chat,
      chat.model,
      chat.provider,
      observation,
      chat.fastMode,
      chat.reasoningEffort,
      chat.pendingIntelligence,
      chat.pendingIntelligenceConfirmation,
      enabled,
    );
    if (_intelligenceButtonInputs == inputs) return _intelligenceButton!;
    _intelligenceButtonInputs = inputs;
    final controls = ChatIntelligenceButton(
      key: ValueKey(('chat-intelligence', chat.key)),
      model: chat.model ?? 'Model',
      provider: chat.provider,
      observation: observation,
      fastMode: chat.fastMode,
      onReasoningChanged: (effort) =>
          _run(() => _changeModelControls(chat, reasoning: effort)),
      onFastChanged: (anchor, mode) {
        final errorKey = ('change-chat-fast-mode', chat.key);
        dismissTransientError(anchor, errorKey: errorKey);
        _run(
          () => _changeModelControls(chat, fast: mode),
          onFailure: (message) => showTransientError(
            anchor,
            message,
            errorKey: errorKey,
            icon: Icons.bolt_outlined,
          ),
        );
      },
      reasoningEffort:
          chat.reasoningEffort ?? observation?.configuredEffort ?? 'default',
      onPressed: enabled
          ? () => _run(() => _chooseIntelligence(chat, context))
          : null,
    );
    final pending = chat.pendingIntelligence;
    final pendingConfirmation = chat.pendingIntelligenceConfirmation;
    final pendingLabel = pending == null
        ? null
        : pendingConfirmation != null
        ? 'Confirm next turn: ${pending.choice.model} · ${pending.reasoningEffort}'
        : 'Next turn: ${pending.choice.model} · ${pending.reasoningEffort}';
    return _intelligenceButton = pendingLabel == null
        ? controls
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              controls,
              if (pendingConfirmation != null)
                StudioButtonPress(
                  child: InkWell(
                    borderRadius: WingRadius.control,
                    onTap: () => unawaited(
                      _presentPendingIntelligenceConfirmation(
                        chat,
                        pendingConfirmation,
                      ),
                    ),
                    child: Text(
                      pendingLabel,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                )
              else
                Text(
                  pendingLabel,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
            ],
          );
  }

  void _handleHardwareSend(ProfileChat chat) {
    if (chat.composer.observation.editingEntry != null) {
      unawaited(_run(() => controller.saveQueuedPromptEdit(chat)));
      return;
    }
    final primary = chat.composer.actions().primaryAction(
      controller.appPreferences.current.preferredRunningAction,
    );
    if (primary != null && primary != ComposerAction.stop) {
      _performComposerAction(chat, primary);
    }
  }

  Object? _composerFieldInputs;
  Widget? _composerField;

  Widget _composerTextField(BuildContext context, ProfileChat chat) {
    final scope = LiveVoiceScope.maybeOf(context);
    final inputs = (
      context,
      chat,
      !_voiceInput.active && chat.composer.actions().canEditText,
      chat.composer.observation.editingEntry != null,
      chat.runtime.blocksTurnAdmission,
      _canPasteImage(chat),
      _voiceInput.canDictate(controller.canDictate(chat)),
      scope?.session,
      scope?.session.active,
      chat.runtime.offline,
      chat.readOnlyReason,
    );
    if (_composerFieldInputs == inputs) return _composerField!;
    _composerFieldInputs = inputs;
    // Native editing listens to its controller. Answer growth does not change
    // field chrome; keep its subtree until an actual field capability changes.
    final field = ConversationComposerField(
      fieldKey: const Key('profile-message-composer'),
      controller: _composer,
      focusNode: _composerFocus,
      enabled: !_voiceInput.active && chat.composer.actions().canEditText,
      contentInsertionConfiguration: _canPasteImage(chat)
          ? ContentInsertionConfiguration(
              allowedMimeTypes: ImageClipboard.mimeTypes,
              onContentInserted: (content) => _run(() async {
                if (!_canPasteImage(chat)) {
                  throw StateError('Wait before adding another image.');
                }
                await controller.addPastedImage(
                  chat,
                  () => ImageClipboard.keyboardImage(content),
                );
              }),
            )
          : null,
      contextMenuBuilder: (context, editableText) {
        if (!_canPasteImage(chat)) {
          return AdaptiveTextSelectionToolbar.editableText(
            editableTextState: editableText,
          );
        }
        return ImagePasteMenu(
          editableText: editableText,
          onPasteImage: () => _run(() async {
            if (!_canPasteImage(chat)) {
              throw StateError('Wait before adding another image.');
            }
            await controller.addPastedImage(chat, ImageClipboard.readImage);
          }),
        );
      },
      onChanged: (value) {
        if (chat.composer.observation.editingEntry != null) {
          _queuedEditErrors.remove(chat.key);
          controller.updateQueuedPromptEdit(chat, value);
          return;
        }
        _clearSteerError(chat, composerOnly: true);
        unawaited(_saveComposerDraft(chat, value));
      },
      onHardwareSend: () => _handleHardwareSend(chat),
      microphone: chat.composer.observation.editingEntry == null
          ? _dictationButton(chat)
          : null,
      hintText: chat.composer.observation.editingEntry != null
          ? 'Edit queued message'
          : chat.runtime.blocksTurnAdmission
          ? 'Draft your next message'
          : 'Message Hermes or type /',
    );
    return _composerField = Row(
      children: [
        Expanded(child: field),
        if (chat.composer.observation.editingEntry == null && scope != null)
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Start voice conversation',
              icon: const Icon(Icons.call_outlined),
              onPressed:
                  scope.session.active ||
                      chat.runtime.offline ||
                      chat.readOnlyReason != null
                  ? null
                  : () => _run(() async {
                      await scope.session.start(
                        controller.liveVoiceConversation(chat),
                        prepare: () async {
                          await _voiceInput.cancel();
                          await _voiceOutput.stop();
                        },
                      );
                    }),
            ),
          ),
      ],
    );
  }

  Widget _composerAttachmentTile(
    ProfileChat chat,
    ComposerAttachmentObservation file,
  ) {
    final preview = file.isImage ? chat.composer.preview(file.id) : null;
    final videoPreview = file.isVideo
        ? chat.composer.videoPreview(file.id)
        : null;
    return ComposerAttachmentTile(
      key: ValueKey(file.id),
      name: file.name,
      kind: file.kind,
      isVideo: file.isVideo,
      videoThumbnailKey: videoPreview,
      error: file.error,
      previewImage: preview == null ? null : AttachmentPreviewImage(preview),
      readPreview: preview?.readBytes,
      initialVideoThumbnail: videoPreview?.peekThumbnail(),
      readVideoThumbnail: videoPreview?.readThumbnail,
      onPlayVideo: videoPreview == null
          ? null
          : (appearance) => videoPreview.openPlayback(appearance: appearance),
      onRemove: !controller.canRemoveAttachment(chat, file.id)
          ? null
          : () => _run(() => controller.removeAttachment(chat, file.id)),
    );
  }

  int _composerSaveRevision = 0;
  ProfileSessionKey? _composerSaveFailedFor;

  Future<void> _saveComposerDraft(ProfileChat chat, String text) async {
    final revision = ++_composerSaveRevision;
    var failed = false;
    try {
      await controller.updateDraft(chat, text);
    } catch (_) {
      failed = true;
    }
    if (!mounted || revision != _composerSaveRevision) return;
    final failure = failed ? chat.key : null;
    if (_composerSaveFailedFor != failure) {
      setState(() => _composerSaveFailedFor = failure);
    }
  }

  Widget _composerPanel(
    ProfileChat chat,
    BoxConstraints constraints, {
    bool hasSavedLiveActivity = false,
  }) => ListenableBuilder(
    listenable: controller.composerChanges,
    builder: (context, _) {
      _syncComposer(chat);
      final referenceEdit = chat.composer.observation.editing;
      final composerObservation = chat.composer.observation;
      final composerAttachments =
          composerObservation.editingEntry?.attachments ??
          composerObservation.attachments;
      final attachmentPreparation = composerObservation.attachmentPreparation;
      return ConversationFooter(
        constraints: constraints,
        controller: _composer,
        suggestions: Stack(
          children: [
            if (!chat.runtime.opening &&
                !chat.runtime.offline &&
                !chat.runtime.reconnecting &&
                !chat.runtime.commandRunning &&
                chat.composer.observation.editingEntry == null)
              SingleChildScrollView(
                child: SlashCommandSuggestions(
                  key: ValueKey(chat.key),
                  loadCompletion: (query) =>
                      controller.completeCommand(chat, query),
                  refreshCommands: () => controller.refreshCommandCatalog(chat),
                  saveDraft: (text) => _saveComposerDraft(chat, text),
                  inspectSkill: (skill) => _inspectSkill(chat, skill),
                  composer: _composer,
                ),
              ),
            if (!chat.runtime.commandRunning)
              MentionSuggestions(
                key: ValueKey(('references', chat.key, referenceEdit)),
                composer: _composer,
                composerFocus: _composerFocus,
                load: (query, directory, canRead) => controller.completeMention(
                  chat,
                  query,
                  directory: directory,
                  bots: _bots,
                  canRead: canRead,
                  remoteAvatarBytesForAgent: _remoteAvatarBytesFor,
                ),
                select: (text, reference) async {
                  if (chat.composer.observation.editing != referenceEdit) {
                    throw StateError('The edited message changed.');
                  }
                  if (referenceEdit != null) {
                    controller.updateQueuedPromptEdit(
                      chat,
                      text,
                      reference: reference,
                    );
                  } else {
                    await controller.updateDraft(
                      chat,
                      text,
                      reference: reference,
                    );
                  }
                },
              ),
          ],
        ),
        child: StudioLoadingRegion(
          busy: chat.runtime.commandRunning,
          available: true,
          label: 'Updating conversation',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _conversationActivity(
                chat,
                hasSavedLiveActivity: hasSavedLiveActivity,
              ).status(
                key: const ValueKey('profile-activity-status'),
                saving: chat.composer.observation.saving,
              ),
              ProfileQueuedMessages(
                key: ValueKey(('queued-messages', chat.key)),
                work: chat.composer.observation,
                steerErrorFor: (id) {
                  final failure = _steerError;
                  return failure != null && failure.matchesQueued(chat, id)
                      ? failure.message
                      : null;
                },
                onOpenActions: (prompt) => _showQueuedActions(chat, prompt),
                onDelete: !chat.composer.actions().canEditQueue
                    ? null
                    : (prompt) => _deleteQueuedPrompt(chat, prompt),
                onResumePaused: chat.composer.actions().canResumeQueue
                    ? () {
                        _clearSteerError(chat, queuedOnly: true);
                        _runQueueControl(
                          chat,
                          () => controller.resumeQueue(chat),
                        );
                      }
                    : null,
                resumingPaused:
                    chat.composer.observation.queueControl ==
                    ComposerQueueControl.resume,
                onEditItem: (prompt) => _beginQueuedEdit(chat, prompt),
                supportsEditFor: (prompt) =>
                    chat.composer.queueActions(prompt.id).supportsEdit,
                editUnavailableReason: (prompt) =>
                    chat.composer.queueActions(prompt.id).editUnavailableReason,
              ),
              _composerQuotaCue(context, chat),
              ConversationComposer(
                dock: _showLiveWorkDock(chat) ? _composerWorkDock(chat) : null,
                replyingTo: controller.replyingTo(chat),
                onClearReply: () => controller.clearReplyingTo(chat),
                beforeField: [
                  if (chat.composer.observation.editingEntry == null &&
                      controller.remoteFollowUp(chat) != null)
                    _ComposerRemoteFollowUpBar(
                      followUp: controller.remoteFollowUp(chat)!,
                      onClear: () =>
                          unawaited(controller.clearRemoteFollowUp(chat)),
                    ),
                  if (chat.composer.observation.editingEntry != null)
                    Row(
                      children: [
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Editing queued message',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                        ),
                        _composerContextRing(chat),
                      ],
                    ),
                  if (composerAttachments.isNotEmpty ||
                      attachmentPreparation != null)
                    ComposerAttachmentStrip(
                      key: ValueKey(('composer-attachments', chat.key)),
                      preparing: attachmentPreparation != null,
                      children: [
                        for (final (index, file) in composerAttachments.indexed)
                          ComposerAttachmentSlot(
                            key: ValueKey(('composer-attachment-slot', index)),
                            child: _composerAttachmentTile(chat, file),
                          ),
                        if (attachmentPreparation != null)
                          ComposerAttachmentSlot(
                            key: ValueKey((
                              'composer-attachment-slot',
                              composerAttachments.length,
                            )),
                            child: ComposerPendingAttachmentTile(
                              key: const ValueKey(
                                'composer-pending-attachment',
                              ),
                              preparation: attachmentPreparation,
                            ),
                          ),
                      ],
                    ),
                  _voiceActivity(),
                  if (_steerError case final failure?
                      when failure.matchesComposer(
                        chat,
                        controller.remoteFollowUp(chat),
                      ))
                    StudioError(failure.message, icon: WingIcons.steer),
                  if (_composerSaveFailedFor == chat.key)
                    const StudioError(
                      'Could not save draft',
                      detail: 'Edit your draft to try again.',
                      icon: Icons.save_outlined,
                    ),
                ],
                field: _composerTextField(context, chat),
                focusNode: _composerFocus,
                primaryAction: _composerActionButton(chat),
                editing: chat.composer.observation.editingEntry != null,
                attachmentOwner: chat.key,
                remainingAttachments:
                    maxRemoteAttachmentDrafts - composerAttachments.length,
                canCapturePhoto: widget.onCapturePhoto != null,
                onAttach: !controller.canAddAttachment(chat) || _launchingCamera
                    ? null
                    : (request) => _run(() async {
                        final target = chat.key;
                        if (request.source == ComposerAttachmentSource.camera) {
                          if (_launchingCamera) {
                            return;
                          }
                          setState(() => _launchingCamera = true);
                          try {
                            await widget.onCapturePhoto!(target);
                          } finally {
                            if (mounted) {
                              setState(() => _launchingCamera = false);
                            }
                          }
                          return;
                        }
                        final files = await request.pick(
                          maxItems: maxRemoteAttachmentDrafts,
                        );
                        if (files.isEmpty) {
                          return;
                        }
                        await controller.addAttachments(chat, [
                          for (final file in files)
                            (path: file.path, name: file.name),
                        ]);
                      }),
                controls: chat.composer.observation.editingEntry != null
                    ? [Expanded(child: _queuedEditActions(chat))]
                    : [
                        _composerContextRing(chat),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _composerIntelligenceButton(context, chat),
                          ),
                        ),
                      ],
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _failureView(ProfileChat chat) {
    final failure = chat.runtime.failure;
    if (failure == null) return StudioError(chat.runtime.error!);
    if (failure.contentRefused) {
      return StudioError(
        '${failure.title}. ${failure.recovery}',
        severity: StudioErrorSeverity.noResult,
        framed: false,
      );
    }
    return TurnFailureView(
      key: ValueKey(('failure', chat.key, failure)),
      failure: failure,
      onRetry: () =>
          unawaited(_run(() => controller.retryFailedTurn(chat, failure))),
      onContinue: () => controller.continueFailedTurn(chat, failure),
      onChooseModel: () => _chooseIntelligence(chat, context),
      onReviewProvider: () => openProfileProviderAccess(
        context,
        profile: controller.administration().profile(
          chat.key.workspace.profileName,
        ),
        connectionStatus: controller.connectionStatus,
      ),
      onSelectModel: chat.fastMode == null || chat.reasoningEffort == null
          ? null
          : (suggestion) async {
              if (controller.current?.chat != chat ||
                  !identical(chat.runtime.failure, failure)) {
                throw StateError(
                  'This failure belongs to another turn. Review the current chat.',
                );
              }
              return controller.setIntelligence(
                chat,
                ChatIntelligenceSelection(
                  choice: ModelChoice(
                    provider: suggestion.provider,
                    model: suggestion.model,
                  ),
                  reasoningEffort: chat.reasoningEffort!,
                  fastMode: chat.fastMode!,
                  effortExplicitlyEdited: false,
                ),
                confirmModelChange: (message) async => mounted
                    ? showChatModelConfirmation(context, message: message)
                    : false,
              );
            },
    );
  }

  void _openAccountUsageScreen(ProfileChat chat) {
    final session = controller.openAccountUsage(chat);
    final quotaSession = controller.openProfileQuotaSession(chat);
    final title = chat.title;
    final activeProvider = chat.provider;
    final options = controller.appPreferences.current.quotaDisplayOptions;
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ChatAccountUsageScreen(
            session: session,
            chatTitle: title,
            quotaSession: quotaSession,
            activeProviderSlug: activeProvider,
            quotaOptions: options,
          ),
        ),
      ),
    );
  }

  Future<void> _openProfileLiveQuotas(ProfileChat chat) async {
    final profile = controller.administration().profile(
      chat.key.workspace.profileName,
    );
    final options = controller.appPreferences.current.quotaDisplayOptions;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AnalyticsPage(
          profile: profile,
          initialTab: UsageDashboardTab.live,
          quotaOptions: options,
        ),
      ),
    );
  }

  QuotaSeverity _catalogQuotaSeverity(List<ModelChoice> choices) {
    final now = DateTime.now();
    final lowFloor = controller
        .appPreferences
        .current
        .quotaDisplayOptions
        .lowCreditFloorUsd
        .toDouble();
    final seen = <String>{};
    var highest = QuotaSeverity.normal;
    for (final choice in choices) {
      final info = choice.providerInfo;
      if (info == null || !seen.add(info.slug)) continue;
      final snapshot = ProviderQuotaSnapshot.fromModelProvider(info);
      if (snapshot == null) continue;
      final severity = snapshot.overallSeverity(
        now,
        lowCreditFloorUsd: lowFloor,
      );
      if (severity.index > highest.index) highest = severity;
    }
    return highest;
  }

  Widget _composerQuotaCue(BuildContext context, ProfileChat chat) =>
      ValueListenableBuilder<AppPreferencesState>(
        valueListenable: controller.appPreferences.state,
        builder: (context, prefState, _) {
          final options = prefState.quotaDisplayOptions;
          if (options.composerCue == ComposerQuotaCueMode.off) {
            return const SizedBox.shrink();
          }
          final now = DateTime.now();
          ProviderQuotaSnapshot? snapshot;
          if (chat.planGauge case final gauge?) {
            snapshot = ProviderQuotaSnapshot.fromCurrentPlanGauge(
              gauge,
              providerSlug: chat.provider ?? 'plan',
              providerName: chat.provider ?? 'Plan',
            );
          } else {
            final choice = controller.modelObservation(chat);
            final providerInfo = choice?.providerInfo;
            if (providerInfo != null) {
              snapshot = ProviderQuotaSnapshot.fromModelProvider(
                providerInfo,
                activeModel: chat.model,
              );
            }
          }
          if (!ComposerQuotaPill.shouldShow(
            snapshot: snapshot,
            now: now,
            options: options,
          )) {
            return const SizedBox.shrink();
          }
          return ComposerQuotaPill(
            snapshot: snapshot!,
            now: now,
            options: options,
            onTap: () => _openAccountUsageScreen(chat),
          );
        },
      );

  Future<void> _chooseIntelligence(
    ProfileChat chat,
    BuildContext context,
  ) async {
    setState(() => _loadingIntelligence = chat.key);
    try {
      final options = await controller.loadIntelligence(chat);
      if (!mounted ||
          !context.mounted ||
          controller.current?.chat != chat ||
          controller.switching) {
        return;
      }
      setState(() => _loadingIntelligence = null);
      final choice = options.choices
          .where(
            (choice) =>
                choice.model == chat.model &&
                (chat.provider == null || choice.provider == chat.provider),
          )
          .firstOrNull;
      // Keep an existing model visible even if it is absent from today's catalog.
      final initial =
          choice ??
          ModelChoice(
            provider: chat.provider ?? options.defaultProvider ?? '',
            model: chat.model ?? options.defaultModel,
          );
      await showChatIntelligencePicker(
        context: context,
        choices: options.choices,
        initialChoice: chat.pendingIntelligence?.choice ?? initial,
        initialReasoningEffort:
            chat.pendingIntelligence?.reasoningEffort ??
            chat.reasoningEffort ??
            initial.configuredEffort ??
            'medium',
        initialFastMode: chat.fastMode!,
        defaultModel: options.defaultModel,
        defaultProvider: options.defaultProvider,
        profileName: chat.key.workspace.profileName,
        refreshModels: () => controller.refreshModelChoices(chat),
        reviewProviderAccess: () => openProfileProviderAccess(
          context,
          profile: controller.administration().profile(
            chat.key.workspace.profileName,
          ),
          connectionStatus: controller.connectionStatus,
        ),
        modelPreferences: controller.appPreferences.modelSelectionPreferences,
        onToggleFavorite: (choice) => unawaited(
          controller.appPreferences.toggleFavoriteModel(
            choice.provider,
            choice.model,
          ),
        ),
        onResetModelPreferences: () => unawaited(
          controller.appPreferences.resetModelSelectionPreferences(),
        ),
        openProfileDefaults: () => openProfileModelDefaults(
          context,
          profile: controller.administration().profile(
            chat.key.workspace.profileName,
          ),
          connectionStatus: controller.connectionStatus,
        ),
        openQuotas: () => _openProfileLiveQuotas(chat),
        quotaSeverity: _catalogQuotaSeverity(options.choices),
        catalogRevision: controller.modelCatalogRevision(chat),
        onCommit: (selection) async {
          return controller.setIntelligence(
            chat,
            selection,
            confirmModelChange: (message) async {
              if (!mounted || !context.mounted) return false;
              return showChatModelConfirmation(context, message: message);
            },
          );
        },
      );
    } finally {
      if (mounted) setState(() => _loadingIntelligence = null);
    }
  }

  Future<void> _changeModelControls(
    ProfileChat chat, {
    String? reasoning,
    ChatFastMode? fast,
  }) async {
    final choice = controller.modelObservation(chat);
    final mode = chat.fastMode;
    final effort = chat.reasoningEffort;
    if (choice == null || mode == null || effort == null) return;
    await controller.setIntelligence(
      chat,
      ChatIntelligenceSelection(
        choice: choice,
        reasoningEffort: reasoning ?? effort,
        fastMode: fast ?? mode,
      ),
      confirmModelChange: (message) async => mounted
          ? showChatModelConfirmation(context, message: message)
          : false,
    );
  }

  Map<ComposerAction, String?> _composerActionLabels(ProfileChat chat) {
    if (chat.readOnlyReason != null) {
      return {
        for (final action in ComposerAction.values)
          action: 'This history is read-only. Start a new chat to continue.',
      };
    }
    return _voiceInput
        .composerAvailability(chat.composer.actions())
        .map(
          (action, reason) => MapEntry(action, switch (reason) {
            null => null,
            ComposerUnavailableReason.dictation =>
              'Finish or cancel dictation first',
            ComposerUnavailableReason.reconnect =>
              'Reconnect to use this action',
            ComposerUnavailableReason.saving =>
              'Wait for this draft to finish saving',
            ComposerUnavailableReason.preparingAttachment =>
              'Wait for the attachment to finish preparing',
            ComposerUnavailableReason.empty =>
              'Type a message or add an attachment',
            ComposerUnavailableReason.disconnectedCommand =>
              'Reconnect before running a command',
            ComposerUnavailableReason.currentTurn =>
              'Wait for the current turn',
            ComposerUnavailableReason.steering => 'Wait before steering',
            ComposerUnavailableReason.needsRunningTurn =>
              action == ComposerAction.stop
                  ? 'No running turn to stop'
                  : 'Steer needs a running turn',
            ComposerUnavailableReason.textOnly => 'Steer supports text only',
            ComposerUnavailableReason.textRequired => 'Type a message to steer',
            ComposerUnavailableReason.sending =>
              'Wait for the current message to finish sending',
            ComposerUnavailableReason.queueDuringTurn =>
              'Queue a draft during a running turn',
          }),
        );
  }

  Widget _dictationButton(ProfileChat chat) => VoiceInputButton(
    controller: _voiceInput,
    enabled:
        LiveVoiceScope.maybeOf(context)?.session.active != true &&
        _voiceInput.canDictate(controller.canDictate(chat)),
    onPressed: () => _run(() => _requestDictation(chat)),
  );

  Object? _actionButtonInputs;
  Widget? _actionButton;
  Widget _composerActionButton(ProfileChat chat) {
    final actions = chat.composer.actions();
    final primary = actions.primaryAction(
      controller.appPreferences.current.preferredRunningAction,
    );
    final resting = actions.prefersStopAction
        ? ComposerAction.stop
        : primary == null
        ? null
        : actions.prefersRunningAction
        ? primary
        : ComposerAction.send;
    final secondary = actions.prefersRunningAction && !actions.prefersStopAction
        ? secondaryRunningComposerAction(primary)
        : null;
    final unavailable = _composerActionLabels(chat);
    final inputs = (
      chat,
      primary,
      resting,
      secondary,
      unavailable[ComposerAction.send],
      unavailable[ComposerAction.steer],
      unavailable[ComposerAction.stop],
      unavailable[ComposerAction.queue],
    );
    if (_actionButtonInputs == inputs) return _actionButton!;
    _actionButtonInputs = inputs;
    final primaryButton = ComposerActionButton(
      key: ValueKey(chat.key),
      primary: primary,
      resting: resting,
      unavailable: unavailable,
      onSelected: (action) => _performComposerAction(chat, action),
    );
    if (secondary == null) {
      return _actionButton = primaryButton;
    }
    return _actionButton = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ComposerSecondaryRunningActionButton(
          action: secondary,
          unavailableReason: unavailable[secondary],
          onSelected: unavailable[secondary] == null
              ? () => _performComposerAction(chat, secondary)
              : null,
        ),
        const SizedBox(width: WingSpacing.xs),
        primaryButton,
      ],
    );
  }

  Future<void> _performComposerAction(
    ProfileChat chat,
    ComposerAction action,
  ) async {
    if (controller.current?.chat != chat ||
        _composerActionLabels(chat)[action] != null) {
      return;
    }
    final text = chat.composer.observation.text.trim();
    switch (action) {
      case ComposerAction.send:
        _clearSteerError(chat, composerOnly: true);
        unawaited(_transcriptController.showLatest());
        final notification = await _runValue(
          () => controller.send(
            chat,
            confirmMcpReload: (message) => _confirmMcpReload(chat, message),
          ),
        );
        if (notification != null &&
            mounted &&
            controller.current?.chat == chat &&
            _showsInlineConversation) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(notification),
                duration: const Duration(seconds: 5),
              ),
            );
        }
      case ComposerAction.stop:
        _clearSteerError(chat);
        await _runQueueControl(chat, () => controller.stop(chat));
      case ComposerAction.queue:
        _clearSteerError(chat, composerOnly: true);
        await _run(() => controller.queuePrompt(chat, text));
      case ComposerAction.steer:
        await _steer(chat, () => controller.steer(chat, text));
    }
  }

  Future<bool> _confirmMcpReload(ProfileChat chat, String message) async {
    if (!mounted ||
        _destination != AppDestination.chats ||
        controller.current?.chat != chat ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    _composerFocus.unfocus();
    return await showDialog<bool>(
          context: context,
          builder: (context) => StudioDialog(
            title: const Text('Reload MCP tools?'),
            content: Text(message),
            actions: [
              StudioFormActions(
                onCancel: () => Navigator.pop(context, false),
                onConfirm: () => Navigator.pop(context, true),
                confirmLabel: 'Reload MCP tools',
                confirmIcon: Icons.sync,
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _beginQueuedEdit(
    ProfileChat chat,
    ComposerQueueObservation prompt,
  ) => _run(() async {
    _clearSteerError(chat, queued: prompt.id);
    _queuedEditErrors.remove(chat.key);
    await controller.beginQueuedPromptEdit(chat, prompt.id);
    if (mounted && controller.current?.chat == chat) {
      _composerFocus.requestFocus();
    }
  });

  Future<void> _runQueuedEdit(
    ProfileChat chat,
    Future<void> Function() action,
  ) async {
    setState(() => _queuedEditErrors.remove(chat.key));
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(
          () => _queuedEditErrors[chat.key] = switch (error) {
            StateError error => error.message.toString(),
            FormatException error => error.message,
            _ => error.toString(),
          },
        );
      }
    }
  }

  Widget _queuedActionButton({
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
    String? unavailableReason,
  }) {
    final button = StudioButtonPress(
      child: IconButton(
        tooltip: unavailableReason == null ? label : null,
        onPressed: onPressed,
        icon: Icon(icon),
      ),
    );
    if (unavailableReason == null) return button;
    return Semantics(
      label: label,
      enabled: false,
      child: Tooltip(
        message: unavailableReason,
        triggerMode: TooltipTriggerMode.tap,
        preferBelow: false,
        showDuration: const Duration(seconds: 3),
        margin: const EdgeInsets.symmetric(horizontal: WingSpacing.md),
        child: button,
      ),
    );
  }

  Widget _queuedEditActions(ProfileChat chat) {
    final prompt = chat.composer.observation.editingEntry!;
    final saving = chat.composer.actions().editingBusy;
    final actions = chat.composer.actions();
    final valid = actions.canSaveQueueEdit;
    final queuedActions = chat.composer.queueActions(prompt.id);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_queuedEditErrors[chat.key] case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: StudioError(error),
            ),
          if (prompt.serverOwned)
            const Text(
              'Saving a replacement moves it to the end of the queue.',
            ),
          StudioFormActions(
            busy: saving,
            onCancel: () => _run(() => controller.cancelQueuedPromptEdit(chat)),
            cancelLabel: 'Cancel queued message editing',
            onConfirm: !valid
                ? null
                : () => _runQueuedEdit(
                    chat,
                    () => controller.saveQueuedPromptEdit(chat),
                  ),
            confirmLabel: 'Save queued message',
            progressLabel: 'Saving queued message',
            leadingActions: [
              if (queuedActions.supportsSteer)
                _queuedActionButton(
                  label: 'Steer queued message',
                  icon: WingIcons.steer,
                  unavailableReason: queuedActions.steerUnavailableReason,
                  onPressed: saving || !queuedActions.canSteer
                      ? null
                      : () => _runQueuedEdit(chat, () async {
                          final accepted = await controller
                              .steerQueuedPromptEdit(chat);
                          if (!accepted) {
                            throw StateError(
                              'Hermes rejected the steering message.',
                            );
                          }
                        }),
                ),
              if (queuedActions.supportsSteer)
                const SizedBox(width: WingSpacing.sm),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _deleteQueuedPrompt(
    ProfileChat chat,
    ComposerQueueObservation prompt,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        title: Text(
          prompt.unknownOutcome
              ? 'Acknowledge unknown outcome?'
              : 'Delete queued instruction?',
        ),
        scrollable: true,
        content: Text(
          [
            prompt.unknownOutcome
                ? 'Hermes cannot determine whether this ran. Acknowledging it releases the queue without running it again.'
                : prompt.serverOwned
                ? 'Cancel delivery of this message to Hermes? It will be removed from the queue.'
                : 'Remove this unsent message from the queue?',
            formatPromptWithCitations(prompt.citations, prompt.text),
            ...prompt.attachments.map((attachment) => attachment.name),
          ].where((part) => part.isNotEmpty).join('\n\n'),
        ),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.pop(context, false),
            onConfirm: () => Navigator.pop(context, true),
            confirmLabel: prompt.unknownOutcome
                ? 'Acknowledge unknown outcome'
                : 'Delete queued message',
            confirmIcon: Icons.delete_outline,
            destructive: true,
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      _clearSteerError(chat, queued: prompt.id);
      await _run(() => controller.removeQueuedPrompt(chat, prompt.id));
    }
  }

  Future<void> _showQueuedActions(
    ProfileChat chat,
    ComposerQueueObservation prompt,
  ) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      requestFocus: false,
      builder: (sheetContext) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final actions = chat.composer.queueActions(prompt.id);
          final current = chat.composer.observation.queue
              .where((row) => identical(row.id, prompt.id))
              .firstOrNull;
          final selected = current ?? prompt;
          final media = MediaQuery.of(context);
          return Padding(
            padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
            child: SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (media.size.height - media.viewInsets.bottom - 24)
                      .clamp(0.0, media.size.height),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Queued message',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          if (formatPromptWithCitations(
                            selected.citations,
                            selected.text,
                          ).isNotEmpty)
                            ToolDetailCopyButton(
                              label: 'Copy queued message',
                              text: formatPromptWithCitations(
                                selected.citations,
                                selected.text,
                              ),
                            ),
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: 'Close queued message actions',
                              onPressed: () => Navigator.pop(sheetContext),
                              icon: const Icon(Icons.close),
                            ),
                          ),
                        ],
                      ),
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (current == null)
                                const Text(
                                  'This message is no longer in the queue.',
                                ),
                              if (selected.unknownOutcome)
                                const Text(
                                  'Hermes cannot determine whether this message ran. Acknowledge the outcome to release the queue without running it again.',
                                ),
                              if (selected.submissionUncertain)
                                const Text(
                                  'Delivery is unconfirmed. Check conversation history before retrying.',
                                ),
                              if (formatPromptWithCitations(
                                selected.citations,
                                selected.text,
                              ).isNotEmpty)
                                viewportSelection(
                                  SelectableText(
                                    formatPromptWithCitations(
                                      selected.citations,
                                      selected.text,
                                    ),
                                    selectionWidthStyle: .tight,
                                  ),
                                ),
                              if (selected.attachments.isNotEmpty)
                                Text(
                                  selected.attachments
                                      .map((file) => file.name)
                                      .join(', '),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (actions.supportsEdit)
                            _queuedActionButton(
                              label: 'Edit queued message',
                              icon: Icons.edit_outlined,
                              unavailableReason: actions.editUnavailableReason,
                              onPressed: actions.canEdit
                                  ? () => Navigator.pop(sheetContext, 'edit')
                                  : null,
                            ),
                          if (actions.supportsSteer)
                            _queuedActionButton(
                              label: 'Steer queued message',
                              icon: WingIcons.steer,
                              unavailableReason: actions.steerUnavailableReason,
                              onPressed: actions.canSteer
                                  ? () => Navigator.pop(sheetContext, 'steer')
                                  : null,
                            ),
                          if (actions.supportsSendNext)
                            _queuedActionButton(
                              label: 'Interrupt and run next',
                              icon: Icons.skip_next_rounded,
                              unavailableReason:
                                  actions.sendNextUnavailableReason,
                              onPressed: actions.canSendNext
                                  ? () => Navigator.pop(sheetContext, 'next')
                                  : null,
                            ),
                          if (actions.supportsDelete)
                            _queuedActionButton(
                              label: selected.unknownOutcome
                                  ? 'Acknowledge unknown outcome'
                                  : 'Delete queued message',
                              icon: selected.unknownOutcome
                                  ? Icons.check
                                  : Icons.delete_outline,
                              unavailableReason:
                                  actions.deleteUnavailableReason,
                              onPressed: actions.canDelete
                                  ? () => Navigator.pop(sheetContext, 'delete')
                                  : null,
                            ),
                          if (chat.composer.observation.hasPausedQueue)
                            StudioButtonPress(
                              child: IconButton(
                                tooltip: 'Resume queued messages',
                                onPressed:
                                    chat.composer.actions().canResumeQueue
                                    ? () =>
                                          Navigator.pop(sheetContext, 'resume')
                                    : null,
                                icon: const Icon(Icons.play_arrow),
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
        },
      ),
    );
    if (!mounted || action == null || controller.current?.chat != chat) return;
    switch (action) {
      case 'edit':
        await _beginQueuedEdit(chat, prompt);
      case 'steer':
        await _steer(
          chat,
          () => controller.steerQueuedPrompt(chat, prompt.id),
          queued: prompt.id,
        );
      case 'next':
        await adminConfirmAction<bool>(
          context,
          'Run this message next?',
          'This interrupts the current turn and resumes a paused queue. The other messages keep their order.',
          action: 'Interrupt and run next',
          actionIcon: Icons.skip_next_rounded,
          destructive: true,
          progressLabel: 'Moving message to the front',
          onConfirm: () async {
            if (!mounted || controller.current?.chat != chat) {
              return const AdminActionResult.failed('This chat changed.');
            }
            _clearSteerError(chat, queued: prompt.id);
            // The confirmation owns progress until the receipt settles.
            _promotingMessage = chat;
            try {
              await controller.sendQueuedNext(chat, prompt.id);
              return const AdminActionResult.completed(true);
            } on StateError catch (error) {
              return AdminActionResult.failed(error.message);
            } finally {
              _promotingMessage = null;
            }
          },
        );
      case 'delete':
        await _deleteQueuedPrompt(chat, prompt);
      case 'resume':
        _clearSteerError(chat, queuedOnly: true);
        await _runQueueControl(chat, () => controller.resumeQueue(chat));
    }
  }

  Future<void> _runQueueControl(
    ProfileChat chat,
    Future<void> Function() action,
  ) => _run(
    action,
    onFailure: (message) {
      if (mounted &&
          _showsInlineConversation &&
          identical(controller.current?.chat, chat)) {
        showStudioError(context, message);
      }
    },
  );

  void _clearSteerError(
    ProfileChat chat, {
    bool composerOnly = false,
    bool queuedOnly = false,
    ComposerQueueId? queued,
  }) {
    final failure = _steerError;
    if (!mounted || failure == null || failure.key != chat.key) return;
    if (composerOnly && failure.queued != null) return;
    if (queuedOnly && failure.queued == null) return;
    if (queued != null && !identical(failure.queued, queued)) return;
    setState(() => _steerError = null);
  }

  Future<void> _steer(
    ProfileChat chat,
    Future<bool> Function() submit, {
    ComposerQueueId? queued,
  }) async {
    if (_steerError != null) setState(() => _steerError = null);
    String? error;
    try {
      if (!await submit()) error = 'Hermes rejected the steering message.';
    } catch (failure) {
      error = switch (failure) {
        AttachmentDraftException error => error.message,
        StateError error => error.message.toString(),
        FormatException error => error.message,
        _ => steerFailureMessage(failure),
      };
    }
    if (error != null && mounted && controller.current?.chat == chat) {
      final observation = chat.composer.observation;
      setState(
        () => _steerError = _SteerError(
          key: chat.key,
          queued: queued,
          message: error!,
          textRevision: queued == null ? observation.textRevision : null,
          attachmentIds: queued == null
              ? [for (final file in observation.attachments) file.id]
              : const [],
          remoteFollowUp: queued == null
              ? controller.remoteFollowUp(chat)
              : null,
        ),
      );
    }
  }

  Future<T?> _runValue<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (e) {
      _handleRunError(e);
      return null;
    }
  }

  void _handleBack() {
    if (_destination == AppDestination.bots && _botsSpeedDial.isOpen) {
      _botsSpeedDial.close();
      return;
    }
    if (_scaffoldKey.currentState?.isDrawerOpen == true) {
      unawaited(SystemNavigator.pop());
    } else {
      _scaffoldKey.currentState?.openDrawer();
    }
  }

  Widget _drawer() => ListenableBuilder(
    listenable: Listenable.merge([_recents, controller.appPreferences.state]),
    builder: (context, _) => HealthAlertsAttentionBuilder(
      builder: (context, healthAlerts) => AppDrawer(
        selected: _destination,
        menuConfig: controller.appPreferences.current.navigationMenuConfig,
        access: controller.access,
        connectionStatus: controller.connectionStatus,
        badges: _destinationBadges(healthAlerts),
        onSelected: (destination) => unawaited(
          _requestDestination(
            destination,
            leaveConversation: destination == AppDestination.chats,
          ),
        ),
      ),
    ),
  );

  void _leaveChat() {
    if (_recentSwitcher.currentState?.dismissStack() == true) return;
    final origin = _chatOrigin ?? AppDestination.chats;
    _leaveConversation(
      _recentVisit?.modeEnabled == true ? AppDestination.activity : origin,
    );
  }

  void _leaveConversation(AppDestination destination) {
    if (widget.onLeaveDetour case final onLeave?) {
      _conversationNavigation++;
      _activeGroup.value = null;
      _disposeRecentVisit();
      onLeave(destination);
      return;
    }
    final workspaceRoute = ModalRoute.of(context);
    _activeGroup.value = null;
    _disposeRecentVisit();
    controller.showList();
    _selectDestination(destination);
    Navigator.of(context).popUntil((route) => route == workspaceRoute);
  }

  void _disposeLibrarySession() {
    _librarySession?.dispose();
    _librarySession = null;
  }

  WorkspaceLibrarySession _ensureLibrarySession() =>
      _librarySession ??= controller.openLibrarySession(
        onOpenSourceMessage: _openLibrarySourceMessage,
      );

  Future<void> _openLibrarySourceMessage(LibraryItem item) async {
    final key = ProfileSessionKey(
      WorkspaceScope(
        connectionId: controller.connection.id,
        connectionIdentity: controller.connectionIdentity,
        profileName: item.profileName,
      ),
      item.sessionId,
    );
    final opened = await controller.openSession(
      key,
      propagateHistoryFailure: true,
    );
    if (!mounted) return;
    _selectDestination(AppDestination.chats);
    final sourceRowId = item.output.sourceRowId;
    if (opened != null && sourceRowId != null) {
      unawaited(controller.revealSavedRow(opened, sourceRowId));
    }
  }

  void _openRoutines({String? profileName}) {
    _routinesInitialProfile = profileName;
    _routinesRevision++;
    _selectDestination(AppDestination.routines);
  }

  void _selectDestination(AppDestination destination) {
    _conversationNavigation++;
    _pendingChatTitle = null;
    _pendingChatScope = null;
    _pendingBot = null;
    _pendingChatError = null;
    _retryChatEntry = null;
    _conversationBot = null;
    _activeGroup.value = null;
    _disposeRecentVisit();
    _chatOrigin = null;
    _cancelVoice();
    FocusManager.instance.primaryFocus?.unfocus();
    if (destination == AppDestination.connections) {
      if (widget.onConnections != null) {
        widget.onConnections!();
      } else {
        Navigator.of(context).maybePop();
      }
      return;
    }
    if (destination != AppDestination.library) {
      _disposeLibrarySession();
    }
    if (destination != AppDestination.routines) {
      _routinesInitialProfile = null;
    }
    setState(() => _destination = destination);
    if (destination == AppDestination.bots ||
        destination == AppDestination.groups) {
      _bots.setVisible(_appIsActive);
    } else {
      _botsOwner?.setVisible(false);
    }
    _syncRouteVisibility();
    if (destination == AppDestination.activity) {
      unawaited(_run(_recents.refresh));
    }
  }

  /// Bring a reused workspace route back to its chat after a notification tap.
  void showNotificationChat() {
    _activeGroup.value = null;
    _disposeRecentVisit();
    _chatOrigin = null;
    setState(() {});
    if (_destination != AppDestination.chats) {
      _selectDestination(AppDestination.chats);
    }
    _syncRouteVisibility();
  }

  Widget _instanceHeader() => Align(
    alignment: Alignment.centerLeft,
    child: ServerConnectionLabel(
      label: controller.connection.label,
      icon: controller.connection.icon,
      status: controller.connectionStatus,
    ),
  );

  Widget _secondaryDestination(BuildContext context) {
    final desktopShell = WingWindowLayout.of(context).isTwoPane;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        key: _scaffoldKey,
        drawer: desktopShell ? null : _drawer(),
        appBar:
            _destination == AppDestination.administration ||
                _destination == AppDestination.bots ||
                _destination == AppDestination.groups ||
                _destination == AppDestination.library ||
                _destination == AppDestination.routines
            ? null
            : WingAppBar(
                context: context,
                automaticallyImplyLeading: !desktopShell,
                title: Text(_destination.label, maxLines: 6, softWrap: true),
                contextRow: _destination == AppDestination.analytics
                    ? (WingWindowLayout.of(context).supportsInspector
                          ? _instanceHeader()
                          : Row(
                              children: [
                                Flexible(child: _instanceHeader()),
                                const SizedBox(width: 16),
                                Flexible(
                                  child: WorkspaceProfilePicker(
                                    label: _analyticsProfileName == null
                                        ? 'All'
                                        : controller.discovery
                                                  ?.named(
                                                    _analyticsProfileName!,
                                                  )
                                                  ?.label ??
                                              _analyticsProfileName!,
                                    onPressed: (anchor) => unawaited(
                                      _pickWorkspace(
                                        anchor,
                                        mode: WorkspacePickerMode.analytics,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ))
                    : _destination == AppDestination.activity ||
                          _destination == AppDestination.health
                    ? ServerConnectionLabel(
                        label: controller.connection.label,
                        icon: controller.connection.icon,
                        suffix: _destination == AppDestination.activity
                            ? null
                            : controller.current?.scope.profileName,
                        status: controller.connectionStatus,
                      )
                    : null,
                actions: [
                  if (_destination == AppDestination.health)
                    const HealthAlertSettingsButton(),
                  if (_destination == AppDestination.settings &&
                      widget.configurationActions != null)
                    widget.configurationActions!(context, () {
                      if (mounted) setState(() => _settingsRevision++);
                    }),
                ],
              ),
        body: () {
          final showWorkspaceChrome =
              _destination != AppDestination.bots &&
              _destination != AppDestination.groups &&
              _destination != AppDestination.library &&
              _destination != AppDestination.routines &&
              _destination != AppDestination.settings &&
              _destination != AppDestination.administration;
          Future<void> openSession(ProfileSessionKey key) async {
            await controller.openSession(key, propagateHistoryFailure: true);
            if (mounted) _selectDestination(AppDestination.chats);
          }

          return StudioLoadingRegion(
            available: true,
            busy: controller.switching && showWorkspaceChrome,
            label: 'Updating conversation',
            child: Column(
              children: [
                if (showWorkspaceChrome)
                  WorkspaceConnectionStatus(status: controller.connectionStatus),
                if (controller.error != null && showWorkspaceChrome)
                  ListTile(
                    title: StudioError(controller.error!),
                    trailing: StudioButtonPress(
                      child: TextButton(
                        onPressed: () => _run(controller.resumeConnection),
                        child: const Text('Retry'),
                      ),
                    ),
                  ),
                Expanded(
                  child: switch (_destination) {
                    AppDestination.bots => BotsContent(
                      key: const ValueKey('destination-bots'),
                      mode: BotsSurfaceMode.bots,
                      initialSelectedBotId: _selectedBotId,
                      speedDialController: _botsSpeedDial,
                      onOpenConnectionDraft: _openConnectionDraft,
                      session: _bots,
                      activeServerIdentity: controller.connectionIdentity,
                      remoteAgentsSession: _ensureHostRemoteAgents(),
                      instanceHeader: _instanceHeader(),
                      viewState: _botsView,
                      onViewChanged: (view) => setState(() => _botsView = view),
                      onOpenMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      onOpenChat: _openBot,
                      onOpenGroupMemberChat: _openGroupEditorBotChat,
                      onOpenGroup: (group) =>
                          _openRecentGroup(group, origin: AppDestination.groups),
                      acquireRoutines: (profile) =>
                          ScheduledTasksController.acquire(
                            profile,
                            controller.preferences,
                          ),
                      onOpenRoutines: (profileName) =>
                          _openRoutines(profileName: profileName),
                      onOpenWingCompanionSettings:
                          _openWingCompanionHostSettings,
                      onOpenDeployWing: _openDeployWingForProfile,
                      onEnableToolsetForProfile: _enableWingToolsetForProfile,
                      onDelegateViaRemoteAgent: _delegateViaRemoteAgent,
                      onOpenDelegationChat: _openRemoteDelegationChat,
                      onOpenAdministration: (profileName) {
                        unawaited(
                          _run(() async {
                            if (controller.current?.scope.profileName !=
                                profileName) {
                              await controller.switchProfile(profileName);
                            }
                            if (mounted) {
                              _selectDestination(AppDestination.administration);
                            }
                          }),
                        );
                      },
                    ),
                    AppDestination.groups => BotsContent(
                      key: const ValueKey('destination-groups'),
                      mode: BotsSurfaceMode.groups,
                      onOpenConnectionDraft: _openConnectionDraft,
                      session: _bots,
                      activeServerIdentity: controller.connectionIdentity,
                      instanceHeader: _instanceHeader(),
                      viewState: _groupsView,
                      onViewChanged: (view) =>
                          setState(() => _groupsView = view),
                      onOpenMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      onOpenChat: _openBot,
                      onOpenGroupMemberChat: _openGroupEditorBotChat,
                      onOpenGroup: (group) =>
                          _openRecentGroup(group, origin: AppDestination.groups),
                      onInspectBot: (bot) {
                        setState(() {
                          _selectedBotId = bot.id;
                          _botsView = BotsViewState(
                            filter: BotsRosterFilter.all,
                            showHidden: bot.hidden
                                ? true
                                : _botsView.showHidden,
                          );
                        });
                        _selectDestination(AppDestination.bots);
                      },
                    ),
                    AppDestination.analytics => HermesAnalyticsContent(
                      key: ValueKey(controller.connectionIdentity),
                      controller: controller,
                      profileName: _analyticsProfileName,
                    ),
                    AppDestination.settings => AppSettingsContent(
                      pluginServer: controller.hasAdministrationTransport
                          ? controller.administration()
                          : null,
                      activeProfileName: controller.current?.scope.profileName,
                      openCardsChat: (scope) =>
                          unawaited(_openCardsPermissionChat(scope)),
                      onRunPluginCommand: (owner, prompt) => unawaited(
                        _openApprovedPluginCommandChat(owner, prompt),
                      ),
                      key: ValueKey(_settingsRevision),
                      preferences: controller.appPreferences,
                      createVoiceSession: () => VoicePreferencesSession(
                        preferences: controller.appPreferences,
                        device: AndroidVoice.instance,
                        hermesProfileLabel:
                            controller.current?.scope.profileName,
                        openHermesSettings: _hermesSpeechSettingsLink(context),
                      ),
                      enableNotifications: widget.enableNotifications,
                      backgroundMonitoringState:
                          widget.backgroundMonitoringState,
                      retryBackgroundMonitoring:
                          widget.retryBackgroundMonitoring,
                      openMonitoringBatterySettings:
                          widget.openMonitoringBatterySettings,
                    ),
                    AppDestination.activity => _activityContent(
                      context,
                      desktopSplit: false,
                    ),
                    AppDestination.library => WorkspaceLibraryScreen(
                      key: ValueKey(controller.connectionIdentity),
                      session: _ensureLibrarySession(),
                      onOpenMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      connectionLabel: controller.connection.label,
                      connectionStatus: controller.connectionStatus,
                    ),
                    AppDestination.routines => ConnectionScheduledTasksPage(
                      key: ValueKey((
                        controller.connectionIdentity,
                        _routinesInitialProfile,
                        _routinesRevision,
                      )),
                      createSession: () => controller.openRoutinesSession(
                        initialProfile: _routinesInitialProfile,
                      ),
                      onOpenMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      connectionLabel: controller.connection.label,
                      connectionStatus: controller.connectionStatus,
                      onInvestigate: (request) =>
                          unawaited(openTaskInvestigation(request)),
                      onOpenSession: openSession,
                    ),
                    AppDestination.health => HermesHealthContent(
                      onOpenMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      key: ValueKey(controller.connectionIdentity),
                      controller: controller,
                      onInvestigate: (request) =>
                          unawaited(openTaskInvestigation(request)),
                      onOpenSession: openSession,
                      onConnections: () =>
                          _selectDestination(AppDestination.connections),
                    ),
                    _ => HermesAdministrationContent(
                      onOpenConnectionDraft: _openConnectionDraft,
                      onOpenMenu: () => _scaffoldKey.currentState?.openDrawer(),
                      key: ValueKey(controller.connectionIdentity),
                      controller: controller,
                      savedConnections: widget.savedConnections,
                      onRegisterLeaveGuard: (guard) =>
                          _administrationLeaveGuard = guard,
                      onSelectConnection: (connection, {approvedNavigation}) =>
                          _switchToConnection(
                            connection,
                            approvedNavigation: approvedNavigation,
                          ),
                      onInvestigate: (request) =>
                          unawaited(openTaskInvestigation(request)),
                      onOpenBotChat: (profileName) => unawaited(
                        _run(() async {
                          final scope = WorkspaceScope(
                            connectionId: controller.connection.id,
                            connectionIdentity: controller.connectionIdentity,
                            profileName: profileName,
                          );
                          await _openConversationDestination(
                            (current) =>
                                _bots.openProfile(scope, canUse: current),
                            title: 'Agent chat',
                            label: 'Opening agent chat',
                            owner: scope,
                            resumeStoredChat: true,
                            origin: AppDestination.administration,
                          );
                        }),
                      ),
                      openCardsChat: (scope) =>
                          unawaited(_openCardsPermissionChat(scope)),
                      onRunPluginCommand: (owner, prompt) => unawaited(
                        _openApprovedPluginCommandChat(owner, prompt),
                      ),
                      onOpenSession: openSession,
                      onConnections: () =>
                          _selectDestination(AppDestination.connections),
                    ),
                  },
                ),
              ],
            ),
          );
        }(),
      ),
    );
  }

  Widget _activityContent(
    BuildContext context, {
    required bool desktopSplit,
    ProfileChat? chat,
    BotGroup? group,
  }) => WorkspaceActivityContent(
    recents: _recents,
    visible: _appIsActive && _routeIsCurrent,
    desktopSplit: desktopSplit,
    selectedIdentity: !desktopSplit
        ? null
        : group != null
        ? RecentConversationKey.group(group.key)
        : chat != null
        ? RecentConversationKey.chat(chat.key)
        : null,
    onNewChat: desktopSplit ? _openWideQuickCompose : null,
    onOpenGroup: (group) => _openRecentGroup(
      group,
      origin: AppDestination.activity,
      stayInActivity: desktopSplit,
    ),
    onOpen: (item, displayed) => unawaited(
      _run(
        () => _openRecentConversation(
          item,
          displayed,
          stayInActivity: desktopSplit,
        ),
      ),
    ),
    onOpenRoutines: _openRoutines,
    onItemSecondaryTap: desktopSplit ? _showRecentItemContextMenu : null,
  );

  Future<void> _projectDialog(ChatBrowserData browser) {
    final ownerScope = controller.current?.scope;
    final availableAgents = [
      for (final profile in browser.creationProfiles) profile.name,
    ];
    final initialAgents = [if (ownerScope != null) ownerScope.profileName];
    return browser.createProject(
      showEditor: (createFolders, loadDefaultFolder, create) {
        if (!mounted) return Future.value();
        return showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ProjectEditorDialog.create(
            loadDefaultFolder: loadDefaultFolder,
            createFolders: createFolders,
            availableAgents: availableAgents,
            initialAgents: initialAgents,
            save: create,
            onSaveWithAgents: (draft, agents) async {
              if (ownerScope == null ||
                  controller.switching ||
                  controller.current?.scope != ownerScope) {
                throw StateError(
                  'Profile changed. Open the project dialog again.',
                );
              }
              await controller.createProject(
                draft.name.trim(),
                draft.path.trim(),
                color: draft.color,
                icon: draft.icon,
                agents: agents,
                canDispatch: () =>
                    mounted &&
                    !controller.switching &&
                    controller.current?.scope == ownerScope,
              );
            },
          ),
        );
      },
    );
  }
}

class _ComposerRemoteFollowUpBar extends StatelessWidget {
  const _ComposerRemoteFollowUpBar({
    required this.followUp,
    required this.onClear,
  });

  final RemoteFollowUpContext followUp;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      key: const ValueKey('composer-remote-follow-up-bar'),
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: ClipRRect(
        borderRadius: WingRadius.control,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
            border: BorderDirectional(
              start: BorderSide(color: colors.primary, width: 2.5),
            ),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 2, 4),
            child: Row(
              children: [
                Icon(
                  Icons.reply_outlined,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Follow up · ${followUp.agent}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (followUp.preview.isNotEmpty)
                        Text(
                          followUp.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurface,
                          ),
                        ),
                    ],
                  ),
                ),
                StudioButtonPress(
                  child: IconButton(
                    key: const ValueKey('composer-remote-follow-up-cancel'),
                    tooltip: 'Cancel follow-up',
                    onPressed: onClear,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      maximumSize: const Size(48, 48),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _SteerError {
  const _SteerError({
    required this.key,
    required this.message,
    this.queued,
    this.textRevision,
    this.attachmentIds = const [],
    this.remoteFollowUp,
  });

  final ProfileSessionKey key;
  final ComposerQueueId? queued;
  final String message;
  final int? textRevision;
  final List<String> attachmentIds;
  final RemoteFollowUpContext? remoteFollowUp;

  bool matchesComposer(
    ProfileChat chat,
    RemoteFollowUpContext? currentRemoteFollowUp,
  ) {
    if (key != chat.key || queued != null) return false;
    final observation = chat.composer.observation;
    if (observation.editingEntry != null) return false;
    if (observation.textRevision != textRevision) return false;
    if (currentRemoteFollowUp != remoteFollowUp) return false;
    if (observation.attachments.length != attachmentIds.length) return false;
    for (var i = 0; i < attachmentIds.length; i++) {
      if (observation.attachments[i].id != attachmentIds[i]) return false;
    }
    return true;
  }

  bool matchesQueued(ProfileChat chat, ComposerQueueId id) =>
      key == chat.key &&
      identical(queued, id) &&
      chat.composer.observation.queue.any((row) => identical(row.id, id));
}
