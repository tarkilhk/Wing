import '../models/email_draft.dart';
import '../models/conversation_export.dart';
import '../models/library_item.dart';
import 'connection_scheduled_tasks_session.dart';
import 'conversation_export_session.dart';
import 'server_files_workspace_session.dart';
import 'workspace_library_session.dart';
import '../models/interactive_answer.dart';
import '../models/chat_account_usage.dart';
import '../models/git_review.dart';
import 'chat_account_usage_session.dart';
import 'profile_quota_session.dart';
import 'git_review_session.dart';
import '../models/model_catalog_details.dart';
import '../models/canonical_session.dart';
import 'package:uuid/uuid.dart';
import '../models/turn_failure.dart';
import '../models/hosted_connector_accounts.dart';
import 'chat_transcript_events.dart';
import 'hermes_question_history.dart';
import 'subagent_timeline_session.dart';
import '../models/operational_error.dart';
import 'transcript_resource_session.dart';
import 'group_observations.dart';
import '../models/server_reference.dart';
import '../models/composer_citation.dart';
import '../models/composer_reference.dart';
import 'composer_reference_repository.dart';
import 'composer_reference_preparation.dart';
import '../models/recent_conversation.dart';
import '../models/transcript_message.dart';
import '../models/transcript_position.dart';
import '../models/transcript_timeline_rail.dart';
import 'recent_conversation_session.dart';
import 'bots_session.dart';
import 'group_notification_session.dart';
import '../models/group_notification.dart';
import 'workspace_recents_cache.dart';
import 'recent_conversation_snapshots.dart';
import '../models/bots.dart';
import 'package:wing/core/models/model_catalog.dart';
import 'package:wing/core/models/chat_intelligence.dart';
import 'package:wing/core/models/model_choice.dart';
import 'dart:async';
import 'conversation_reading_memory.dart';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'administration_health_session.dart';
import 'host_resources_session.dart';
import 'administration_repository.dart';
import 'mcp_oauth.dart';
import 'oauth_loopback.dart';
import 'skill_reader_session.dart';
import '../models/skill_reader.dart';
import 'app_preferences.dart';
import 'connection_diagnostics.dart';
import 'profile_colors_session.dart';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/deleted_draft_cleanup.dart';
import '../models/chat_list_status.dart';
import '../models/chat_list_view.dart';
import '../models/profile_session_key.dart';
import '../models/browser_mutation.dart';
import '../models/context_occupancy.dart';
import '../models/chat_notification_content.dart';
import '../models/session_visibility.dart';
import '../models/answer_versions.dart';
import '../models/user_message_content.dart';
import '../models/transcript_notice.dart';
import '../models/hermes_profile.dart';
import '../models/gateway_insight.dart';
import '../models/gateway_process.dart';
import '../models/gateway_todo.dart';
import '../models/profile_live_activity.dart';
import '../models/detached_work.dart';
import '../models/composer_work.dart';
import 'composer_session.dart';
import '../models/transcript_reading.dart';
import '../models/review_notice.dart';
import 'transcript_reading.dart';
import '../models/chat_reading.dart';
import 'chat_reading_session.dart';
import 'chat_reading_source.dart';
import '../models/session_control.dart';
import '../models/profile_supervision.dart';
import '../models/side_question_delivery.dart';
import '../models/slash_command.dart';
import 'attachment_draft_service.dart';
import 'composer_draft_store.dart';
import 'deleted_draft_cleanup_store.dart';
import 'completion_diagnostics.dart';
import 'remote_files_client.dart';
import 'owned_remote_files.dart';
import 'hermes_voice.dart';
import 'live_voice_protocol.dart';
import 'live_voice_session.dart';
import '../models/voice_processing_settings.dart';
import 'connection_manager.dart';
import 'connection_access.dart';
import 'profile_gateway.dart';
import '../models/chat_runtime.dart';
import 'chat_runtime.dart' as execution;
import '../models/profile_selection.dart';
import 'profiles_repository.dart';
import 'ws_client.dart';
import 'workspace_connection_failure.dart';
import 'server_connection_status.dart';
import 'workspace_snapshot_store.dart';
import '../models/gateway_approval.dart';
import '../models/gateway_sensitive_prompt.dart';
import '../models/reading_snapshot_message.dart';
import '../models/remote_agent.dart';
import 'android_share_intent_service.dart';
import 'provider_recovery.dart';
import '../models/notification_focus.dart';
import '../models/notification_input.dart';

part 'profile_workspace_references.dart';
part 'profile_workspace_live_voice.dart';
part 'profile_workspace_notifications.dart';
part 'profile_workspace_recents.dart';
part 'profile_workspace_deleted_drafts.dart';

class ProfileChat {
  ContextOccupancy? _context;
  PromptCacheWindow? _promptCache;
  int _contextGeneration = 0;
  int _contextUsageRevision = 0;
  int? _contextCompressions;
  bool _contextLoading = false;
  bool _contextExplicitRefresh = false;
  String? _contextError;
  ProfileSessionKey _key;
  String _title;
  String _source;
  String? _clientName;
  String? _cwd;
  String? _terminalBackend;
  String? _parentSessionId;
  int? _forkAfterRowId;
  MessageReplyQuote? _replyingTo;
  final Map<String, MessageReplyQuote> _submissionReplyQuotes = {};
  final Map<String, ({String path, String mime})> _stagedMediaByRef = {};
  bool _needsPostSettleHistoryRefresh = false;
  final Set<String> _savingExpiredApprovalRules = {};
  final Map<String, String> _expiredApprovalRuleErrors = {};
  final Map<Object, ApprovalAuditState> _approvalAudits = {};
  final Map<Object, Object> _approvalAuditTokens = {};
  double _lastActive = DateTime.now().millisecondsSinceEpoch / 1000;
  String? _projectId;
  bool _projectLoading = false;
  bool _projectLookupFailed = false;
  String? _model;
  String? _provider;
  String? _reasoningEffort;
  ChatFastMode? _fastMode;
  bool? _yolo;
  bool _changingIntelligence = false;
  ChatIntelligenceSelection? _pendingIntelligence;
  PendingIntelligenceConfirmation? _pendingIntelligenceConfirmation;
  CurrentPlanGauge? _planGauge;
  CurrentPlanGauge? get planGauge => _planGauge;
  String? _readOnlyReason;
  bool _inboxReading = false;
  bool _inboxRunActive = false;
  bool _attachmentRefused = false;

  /// Foreground attachment and explicit refusal cannot admit composer work.
  /// Background network recovery can still accept an offline queued message.
  bool get attachmentBlocked =>
      _attachmentRefused ||
      refreshingConversation && runtime.opening && runtime.openingError == null;
  HostedConnectionOperation? _connectionOperation;
  Object? _connectionOperationAction;
  bool _answeringQuestion = false;
  bool _branchingAnswer = false;
  String? _intelligenceRuntime;
  int _intelligenceReadGeneration = 0;
  int _intelligenceRevision = 0;
  final execution.ChatRuntime _runtime;
  ChatRuntimeObservation get runtime => _runtime.observation;
  ComposerSession _composer;
  ComposerSession get composer => _composer;
  final TranscriptReading reading;
  Object? _readingRefresh;
  bool get refreshingConversation => _readingRefresh != null;

  final List<({GatewayNotice notice, String identity})> _reviewNotices = [];
  GatewayTodoState _taskState = GatewayTodoState();
  List<GatewaySubagentActivity> _subagents = [];
  List<GitReviewWorktree> _worktrees = const [];
  int _worktreesRevision = 0;
  final Map<SubagentRun, int> _subagentCompletionTurns = {};
  final Set<SubagentRun> _retiredSubagents = {};
  Map<DelegationTask, String> _outcomes = const {};
  Map<DelegationTask, String> get outcomes => _outcomes;
  final Set<String> _unconfirmedSubagentIds = {};
  int _subagentsRevision = 0;
  bool _subagentsLoading = false;
  String? _subagentsError;
  int _subagentsLoadGeneration = 0;
  List<GatewayProcessActivity> _processes = [];
  final Map<String, int> _processCompletionTurns = {};
  bool _processesLoading = false;
  final _processReads = <String, int>{};
  (String, Future<bool>)? _automaticProcessRead;
  String? _processesError;
  bool _passiveProcessFailure = false, _explicitAutomaticProcessRead = false;
  final Set<String> _dismissedProcessIds = {};
  final Set<String> _stoppingProcessIds = {};
  int _processesReadGeneration = 0;
  SessionControlSnapshot? _sessionControl;
  bool _sessionControlLoading = false;
  bool _sessionControlWorking = false;
  String? _sessionControlError;
  String? _sessionControlNotice;
  int _sessionControlGeneration = 0;
  int _sessionControlEventRevision = 0;
  bool _sessionControlReadAttempted = false;
  bool _markReadFailed = false;
  String? _commandNotification;

  final List<SideQuestionDelivery> _sideQuestionDeliveries = [];
  String? _notificationInputFingerprint;
  bool _notificationInputsQuiet = false;
  bool _notificationTargetRestored = false;
  bool _archived = false;
  bool? _hidden;
  bool _replaceableUnsubmittedRuntime = false;
  bool _replacingExpiredRuntime = false;
  Completer<void>? _replacementCompletion;

  // Canonical facts are written only by this containing workspace library.
  ContextOccupancy? get context => _context;
  PromptCacheWindow? get promptCache => _promptCache;
  int? get contextCompressions => _contextCompressions;
  bool get contextLoading => _contextLoading;
  bool get contextRefreshPending => _contextLoading && _contextExplicitRefresh;
  String? get contextError => _contextError;
  ProfileSessionKey get key => _key;
  String get title => _title;
  String get source => _source;
  String? get clientName => _clientName;
  bool get _usesLocalTerminal => _terminalBackend == 'local';
  String? get parentSessionId => _parentSessionId;
  int? get forkAfterRowId => _forkAfterRowId;
  MessageReplyQuote? get replyingTo => _replyingTo;
  RemoteFollowUpContext? get remoteFollowUp => _composer.remoteFollowUp;
  bool isSavingExpiredApprovalRule(String requestId) =>
      _savingExpiredApprovalRules.contains(requestId);
  String? expiredApprovalRuleError(String requestId) =>
      _expiredApprovalRuleErrors[requestId];
  static Object approvalAuditKey(ChatApproval approval) =>
      (approval.correlation, approval.request.auditSignature);
  ApprovalAuditState approvalAuditState(ChatApproval approval) =>
      _approvalAudits[approvalAuditKey(approval)] ??
      const ApprovalAuditState.idle();
  bool get auditingCurrentApproval {
    final current = runtime.approval;
    return current != null && approvalAuditState(current).isLoading;
  }
  List<GitReviewWorktree> get worktrees => List.unmodifiable(_worktrees);
  double get lastActive => _lastActive;
  String? get projectId => _projectId;
  bool get projectLoading => _projectLoading;
  bool get projectLookupFailed => _projectLookupFailed;
  String? get model => _model;
  String? get provider => _provider;
  String? get reasoningEffort => _reasoningEffort;
  ChatFastMode? get fastMode => _fastMode;
  bool? get yolo => _yolo;
  bool get changingIntelligence => _changingIntelligence;
  ChatIntelligenceSelection? get pendingIntelligence => _pendingIntelligence;
  PendingIntelligenceConfirmation? get pendingIntelligenceConfirmation =>
      _pendingIntelligenceConfirmation;
  String? get readOnlyReason =>
      readingInboxResult ? 'cron_session_running' : _readOnlyReason;
  bool get readingInboxResult => _inboxReading && _inboxRunActive;
  HostedConnectionOperation? get connectionOperation => _connectionOperation;
  bool get connectionOperationWorking => _connectionOperationAction != null;
  bool get answeringQuestion => _answeringQuestion;
  bool get branchingAnswer => _branchingAnswer;
  String? get intelligenceRuntime => _intelligenceRuntime;
  List<GatewayNotice> get reviewNotices =>
      List.unmodifiable(_reviewNotices.map((receipt) => receipt.notice));
  List<GatewayTodo> get todos => _taskState.todos;
  int? get todoRevision => _taskState.revision;
  List<GatewayTodo> get currentTodos => _taskState.current(
    active: runtime.executionActive,
    turn: _runtime.turnRevision,
  );
  Object? _workInputs;
  Object _workRevision = Object();

  /// Opaque invalidation for supervision, independent of growing answer text.
  /// Compare canonical facts here rather than cloning detached work snapshots
  /// merely to decide whether a borrower needs to render them again.
  Object get workRevision {
    final inputs = (
      runtime.runtimeId,
      _runtime.turnRevision,
      runtime.executionActive,
      _taskState.todos,
      _taskState.revision,
      _subagentsRevision,
      _worktreesRevision,
      _subagentsLoadGeneration,
      _subagentsLoading,
      _subagentsError,
      _sessionControl,
      _sessionControlLoading,
      _sessionControlWorking,
      _sessionControlError,
      _sessionControlNotice,
      _processes,
      _processesLoading,
      _processesError,
      _passiveProcessFailure,
    );
    if (_workInputs != inputs) {
      _workInputs = inputs;
      _workRevision = Object();
    }
    return _workRevision;
  }

  List<GatewaySubagentActivity> get subagents =>
      List.unmodifiable(_subagents.map(copySupervisedSubagent));

  /// Unfinished work and terminal observations from the still-active round.
  /// Keep older canonical records for open details and duplicate-event merging;
  /// their saved results belong to historical Activity, outside the live dock.
  List<GatewaySubagentActivity> get currentSubagents => List.unmodifiable(
    _subagents
        .where(
          (item) =>
              !item.isTerminal ||
              runtime.executionActive &&
                  _subagentCompletionTurns[item.run] == _runtime.turnRevision,
        )
        .map(copySupervisedSubagent),
  );
  Set<String> get unconfirmedSubagentIds =>
      Set.unmodifiable(_unconfirmedSubagentIds);
  bool get subagentsLoading => _subagentsLoading;
  bool get subagentsAvailable =>
      _subagentsRevision > 0 || _subagents.isNotEmpty;
  String? get subagentsError => _subagentsError;
  List<GatewayProcessActivity> get processes => List.unmodifiable(_processes);

  /// Running work survives its parent; exited rows belong only to their round.
  List<GatewayProcessActivity> get currentProcesses => List.unmodifiable(
    _processes.where(
      (process) =>
          process.isRunning ||
          runtime.executionActive &&
              _processCompletionTurns[process.id] == _runtime.turnRevision,
    ),
  );
  bool get processesLoading => _processesLoading;
  String? get processesError => _processesError;
  String? get inlineProcessesError =>
      _passiveProcessFailure ? null : _processesError;
  SessionControlSnapshot? get sessionControl =>
      copySupervisedControl(_sessionControl);
  bool get sessionControlLoading => _sessionControlLoading;
  bool get sessionControlWorking => _sessionControlWorking;
  String? get sessionControlError => _sessionControlError;
  String? get sessionControlNotice => _sessionControlNotice;
  bool get markReadFailed => _markReadFailed;
  List<SideQuestionDelivery> get sideQuestionDeliveries =>
      List.unmodifiable(_sideQuestionDeliveries);
  bool get archived => _archived;
  bool? get hidden => _hidden;

  ProfileChat({
    required ProfileSessionKey key,
    required this._runtime,
    required this._title,
    this._source = '',
    this._clientName,
    this._parentSessionId,
    this._forkAfterRowId,
    this._projectId,
    required ComposerSession composer,
    required this.reading,
  }) : _key = key,
       _composer = composer {
    if (composer.key != key) {
      throw ArgumentError('Composer and chat must share the exact owner.');
    }
    if (reading.scope != key.workspace) {
      throw ArgumentError('Reading and chat must share the exact workspace.');
    }
  }

  ChatListRuntimeObservation get listObservation => (
    needsInput: runtime.needsInput,
    working:
        runtime.activity(
          backgroundWorking: _subagents.any((item) => !item.isTerminal),
        ) ==
        ProfileLiveActivityState.running,
    hasMessages: reading.messages.isNotEmpty,
  );
}

final class _CommandCatalogRead {
  _CommandCatalogRead(this.runtimeId);
  final String runtimeId;
  late final Future<SlashCatalog> future;
  SlashCatalog? value;
}

class ProfileWorkspaceData {
  _CommandCatalogRead? _commandCatalog;
  int _commandCatalogGeneration = 0;
  bool _authStatusRequestedForConnection = false;
  final ProfileGateway gateway;
  List<Map<String, dynamic>> _sessions = const [];
  int? _nextSessionOffset;
  bool _sessionsLoadingMore = false;
  String? _sessionsPageError;
  int _sessionGeneration = 0;
  bool _archivedOnly = false;
  final Set<String> _mutatingSessions = {};
  final Set<String> _deletedSessions = {};
  final Set<String> _quarantinedSessions = {};
  bool blocksSession(String id) =>
      _deletedSessions.contains(id) || _quarantinedSessions.contains(id);
  final _deletedDraftCleanup =
      <String, ({List<DeletedDraftFile> files, Future<void>? writes})>{};
  List<Map<String, dynamic>> _projects = const [];
  bool _creatingProject = false;
  String? _projectsError;
  Map<String, String?>? _projectMembership;
  Map<String, String> _projectMembershipLabels = {};
  Future<void>? _projectMembershipRead;
  int _projectMembershipGeneration = 0;
  int _projectMembershipLimit = 0;
  bool _projectMembershipCoverageChecked = false;
  DateTime? _projectTreeFreshAt;
  int _projectTreeFreshLimit = 0;
  List<Map<String, dynamic>>? _projectTreeFreshSaved;
  ({String epoch, int sequence})? _projectSessionNotice;
  final Map<String, ProfileChat> _chats = {};
  final Map<String, String> _clientNames = {};
  int _clientNamesRevision = 0;
  String? _selectedSession;
  Map<String, dynamic>? _selectedProject;
  List<Map<String, dynamic>> _projectSessions = const [];
  String? _projectSessionsError;
  bool _projectSessionsLoading = false;
  int _projectGeneration = 0;
  int _reconnectAttempt = 0;
  int _liveConnectionGeneration = 0;
  Timer? _retry;
  bool _reconnecting = false;
  Future<void>? _reconnectFuture;
  bool _restartReconnect = false;
  bool _recovering = false;
  bool _loaded = false;
  bool _offlineSnapshot = false;
  bool _hasPersistedProjects = false;
  String? _reconnectError;

  List<Map<String, dynamic>> get sessions => _sessions;
  int? get nextSessionOffset => _nextSessionOffset;
  bool get sessionsLoadingMore => _sessionsLoadingMore;
  String? get sessionsPageError => _sessionsPageError;
  int get sessionGeneration => _sessionGeneration;
  bool get archivedOnly => _archivedOnly;
  Set<String> get mutatingSessions => Set.unmodifiable(_mutatingSessions);
  Set<String> get deletedSessions => Set.unmodifiable(_deletedSessions);
  Set<String> get quarantinedSessions => Set.unmodifiable(_quarantinedSessions);
  List<Map<String, dynamic>> get projects => _projects;
  bool confirmsUnassignedProject(String sessionId) =>
      _projectMembership != null &&
      _projectMembership!.containsKey(sessionId) &&
      _projectMembership![sessionId] == null;
  bool get creatingProject => _creatingProject;
  String? get projectsError => _projectsError;
  Map<String, ProfileChat> get chats => Map.unmodifiable(_chats);
  int get clientNamesRevision => _clientNamesRevision;
  String? clientNameFor(String sessionId) => _clientNames[sessionId];
  bool _recordClientName(String sessionId, String clientName) {
    final normalized = clientName.trim();
    if (normalized.isEmpty || _clientNames[sessionId] == normalized) {
      return false;
    }
    _clientNames[sessionId] = normalized;
    _clientNamesRevision++;
    return true;
  }

  String? get selectedSession => _selectedSession;
  Map<String, dynamic>? get selectedProject => _selectedProject;
  List<Map<String, dynamic>> get projectSessions => _projectSessions;
  String? get projectSessionsError => _projectSessionsError;
  bool get projectSessionsLoading => _projectSessionsLoading;
  int get projectGeneration => _projectGeneration;
  int get reconnectAttempt => _reconnectAttempt;
  bool get recovering => _recovering;
  bool get loaded => _loaded;
  bool get offlineSnapshot => _offlineSnapshot;
  bool get hasPersistedProjects => _hasPersistedProjects;
  String? get reconnectError => _reconnectError;
  bool get reconnectScheduled => _retry != null;

  ProfileWorkspaceData(this.gateway);
  WorkspaceScope get scope => gateway.scope;
  ProfileChat? get chat => _chats[_selectedSession];
  List<Map<String, dynamic>> get visibleSessions =>
      _selectedProject == null ? _sessions : _projectSessions;
}

enum _NotificationActivity { running, waiting, idle }

class _NotificationSession {
  final ProfileChat chat;
  final _NotificationActivity activity;

  const _NotificationSession(this.chat, this.activity);
}

typedef _SessionChangeDelta = ({
  String profile,
  String epoch,
  int sequence,
  bool fullRefresh,
  bool treeChanged,
  List<String> sessionIds,
  List<String> deletedIds,
});

typedef _NotificationSessionBaseline = ({
  bool complete,
  double? cutoff,
  Set<String> knownSessionIds,
});

/// A chat with recent messages, optionally enriched with current live work.
class ProfileRecentChat {
  final ProfileSessionKey key;
  final String title;
  final String? source;
  final String? clientName;
  final double lastActive;
  final ProfileLiveActivity? activity;
  final bool unread;
  final BrowserProject? project;
  final String messagePreview;
  final ProfileInboxItem? inbox;
  final String? parentSessionId;

  const ProfileRecentChat({
    required this.key,
    required this.title,
    required this.source,
    this.clientName,
    required this.lastActive,
    this.activity,
    this.unread = false,
    this.project,
    this.messagePreview = '',
    this.inbox,
    this.parentSessionId,
  });

  ProfileLiveActivityState? get state => activity?.state;
  int get sideTasksRunning => activity?.sideTasksRunning ?? 0;
}

typedef ProfileGatewayFactory = ProfileGateway Function(WorkspaceScope scope);

/// Runtime composition captures both the durable owner and the admitted live ID.
typedef ProfileChatRuntimeFactory =
    execution.ChatRuntime Function(ProfileSessionKey key, String runtimeId);

class ProfileNotification {
  final ProfileSessionKey key;
  final String title;
  final String connectionLabel;
  final ChatNotificationContent content;
  final String? eventId;
  final NotificationFocus? focus;
  final bool alert;

  const ProfileNotification({
    required this.key,
    required this.title,
    required this.connectionLabel,
    required this.content,
    this.eventId,
    this.focus,
    this.alert = true,
  });
}

typedef ProfileAttention =
    Future<void> Function(ProfileNotification notification);

/// Owned by the application, not the workspace/chat widgets. A foreground
/// switch never closes a socket, changes a chat owner, or cancels a turn.
class ProfileWorkspaceController extends ChangeNotifier {
  // Draft text affects the composer, not saved history, notification inputs or
  // background monitoring. Keep keystrokes off the workspace-wide update path.
  final _composerChanges = ChangeNotifier();
  Listenable get composerChanges => _composerChanges;
  Timer? _streamPresentationTimer;
  final _pendingStreamChats = <ProfileSessionKey>{};
  final _retentionChanges = ChangeNotifier();
  Listenable get retentionChanges => _retentionChanges;

  // Runtime events invalidate one browser row. A null chat means saved lists,
  // discovery, navigation or other workspace state may have changed.
  final _browserChanges =
      ValueNotifier<({int revision, ProfileSessionKey? chat})>((
        revision: 0,
        chat: null,
      ));
  ValueListenable<({int revision, ProfileSessionKey? chat})>
  get browserChanges => _browserChanges;

  final _browserMutations = ValueNotifier<BrowserMutation?>(null);
  ValueListenable<BrowserMutation?> get browserMutations => _browserMutations;

  void _browserMutated(BrowserMutation mutation) {
    if (_closed) return;
    _browserMutations.value = mutation;
    _changed();
  }

  ProfileLiveActivityState? reportedActivityFor(ProfileSessionKey key) =>
      _liveActivity
          .where(
            (item) =>
                item.workspace == key.workspace &&
                item.sessionId == key.sessionId,
          )
          .firstOrNull
          ?.state ??
      _detachedActivity[key]?.state;

  /// Unsorted identities whose live state can affect the browser. Saved chats
  /// without a runtime do not need to be visited on an activity notification.
  Iterable<ProfileSessionKey> get browserRuntimeKeys sync* {
    yield* _detachedActivity.keys;
    for (final item in _liveActivity) {
      yield ProfileSessionKey(item.workspace, item.sessionId);
    }
    for (final resource in _resources.values) {
      for (final chat in resource._chats.values) {
        yield chat._key;
      }
    }
  }

  static const _maxReviewNotices = 20;

  final ConnectionAccess access;
  late SavedConnection _connection = access.connection;
  SavedConnection get connection => _connection;

  /// Saved presentation can change without retargeting this workspace's clients.
  void observeConnectionLabel(String label) {
    if (_connection.label == label) return;
    _connection = _connection.copyWith(label: label);
    notifyListeners();
  }

  final String connectionIdentity;
  final SharedPreferences preferences;
  final AppPreferences appPreferences;
  ProfileColorsSession createProfileColors() => ProfileColorsSession(
    preferences: appPreferences,
    connectionIdentity: connectionIdentity,
  );
  AdministrationHealthSession? _healthSession;
  HostResourcesSession? _hostResources;

  /// Whether administration reads have a matching transport. A custom gateway
  /// must supply its own administration repository rather than falling back to
  /// speculative reads against an implicit dashboard.
  bool get hasAdministrationTransport =>
      _usesRealGateway || !(_healthSession?.ownsServer ?? true);

  /// Routes borrow the captured connection's server adapter. Its authentication
  /// and pool survive screen re-entry; only the workspace retires the adapter.
  /// Constructing the health owner does not dispatch diagnostics.
  AdministrationRepository administration() => healthSession().server;

  /// A custom gateway must supply its own administration transport. Never
  /// start speculative reads against a different, implicit dashboard.
  Future<void> warmProfileInventory(
    WorkspaceScope scope, {
    required bool Function() visible,
  }) async {
    bool active() => !_closed && _current?.scope == scope && visible();
    if (!active() || !_initialized || initialBrowserLoading) return;
    if (!hasAdministrationTransport) return;
    await administration()
        .profile(scope.profileName)
        .inventory
        .warmUp(stillActive: active);
  }

  /// One host-data owner per captured connection, shared by all surfaces.
  HostResourcesSession hostResources({AdministrationRepository? repository}) =>
      _hostResources ??= HostResourcesSession(
        healthSession(repository: repository).server,
      );
  SkillReaderSession skillReader(SkillReaderTarget document, String profile) =>
      healthSession().server.skillReader(document, profile);
  AdministrationHealthSession healthSession({
    AdministrationRepository? repository,
  }) => _healthSession ??= AdministrationHealthSession(
    repository ??
        AdministrationRepository.forConnection(
          access,
          connectionIdentity,
          connectionStatus: connectionStatus,
          gatewayConnection: _gatewayConnection,
        ),
    preferences,
    connectionStatus: connectionStatus,
    ownsServer: repository == null,
  );
  late final ProfileGatewayFactory _factory;
  late final ProfileGatewayFactory _readOnlyFactory;
  final ProfileChatRuntimeFactory _runtimeFactory;
  final ProfileGatewayConnection _gatewayConnection;
  final bool _ownsGatewayConnection;
  final bool _usesRealGateway;
  Future<ProfileDiscovery>? _discoveringProfiles;
  final _browserProjectsInFlight =
      <
        String,
        ({
          int generation,
          int sessionLimit,
          List<bool Function()> readers,
          Future<List<Map<String, dynamic>>> future,
        })
      >{};
  final _wingSessionsInFlight =
      <
        WorkspaceScope,
        ({Future<void> future, List<bool Function()> callers})
      >{};
  int _initialBrowserLoads = 0;
  bool get initialBrowserLoading => _initialBrowserLoads > 0;
  int? _startupBrowserReadyGeneration;
  bool get startupBrowserReady =>
      !_closed &&
      _startupBrowserReadyGeneration == _generation &&
      _discovery != null;
  ({
    String profile,
    int generation,
    Future<List<Map<String, dynamic>>?> future,
  })?
  _pendingInitialProjects;

  /// Joins the initial profile's in-flight `projects.tree` read during startup
  /// so the Chats browser overlaps with `switchProfile` without duplicating it.
  Future<List<Map<String, dynamic>>?>? pendingInitialProjects(String profile) {
    final pending = _pendingInitialProjects;
    if (_closed ||
        pending == null ||
        pending.profile != profile ||
        pending.generation != _generation) {
      return null;
    }
    return pending.future;
  }

  void beginInitialBrowserLoad() {
    if (_closed) return;
    _initialBrowserLoads++;
  }

  void endInitialBrowserLoad() {
    if (_initialBrowserLoads <= 0) return;
    _initialBrowserLoads--;
    if (_initialBrowserLoads == 0 && !_closed) {
      // Defer notification off dispose() frames while the widget tree is locked.
      scheduleMicrotask(() {
        if (!_closed && _initialBrowserLoads == 0) _changed();
      });
    }
  }

  static const _freshDiscoveryMaxAge = Duration(seconds: 10);

  ProfileDiscovery? get _freshDiscovery {
    final discovered = _discovery;
    final freshAt = _discoveryFreshAt;
    if (discovered == null || freshAt == null) return null;
    if (_now().difference(freshAt) >= _freshDiscoveryMaxAge) return null;
    return discovered;
  }

  Future<ProfileDiscovery> _discoverProfiles() {
    final pending = _discoveringProfiles;
    if (pending != null) return pending;
    late final Future<ProfileDiscovery> request;
    request = _resource('default').gateway
        .discover()
        .then((discovered) {
          if (!_closed && _adoptDiscovery(discovered) && _initialized) {
            _changed(saveReading: false);
          }
          return discovered;
        })
        .whenComplete(() {
          if (identical(_discoveringProfiles, request)) {
            _discoveringProfiles = null;
          }
        });
    return _discoveringProfiles = request;
  }

  final AttachmentDraftService attachments;
  late final ComposerDraftStore _drafts;
  late final DeletedDraftCleanupStore _deletedDrafts;
  final _deletedDraftCleanupPresentation =
      ValueNotifier<DeletedDraftCleanupPresentation>(
        const DeletedDraftCleanupPresentation.empty(),
      );
  final _deletedDraftPresence = <ProfileSessionKey, SessionPresence>{};
  final _deletedDraftRecoveryErrors = <ProfileSessionKey, String>{};
  Map<(String, String), _DeletedDraftCleanupPublicationInput>
  _publishedDeletedDraftInputs = const {};
  final ProfileAttention? onAttention;
  final void Function(
    String connectionId,
    ProviderAuthHealth health, {
    String? profileName,
  })?
  _onProviderAuthChanged;
  final void Function(
    String connectionId,
    String profileName,
    List<ProviderAuthHealth> items,
  )?
  _onProviderAuthSnapshot;
  late final ProviderAuthHealthStore _providerAuthHealth =
      ProviderAuthHealthStore(
        statusRpc: ({String? profile}) async {
          final result = await _resource(
            profile ?? 'default',
          ).gateway.readProviderAuthStatus();
          if (result == null) {
            throw JsonRpcError(
              'provider.auth.status',
              'Method not found',
              code: -32601,
              reason: 'method_not_found',
            );
          }
          return result;
        },
        refreshRpc: (provider, {String? profile}) async {
          final result = await _resource(
            profile ?? 'default',
          ).gateway.refreshProviderAuth(provider);
          if (result == null) {
            throw JsonRpcError(
              'provider.auth.refresh',
              'Method not found',
              code: -32601,
              reason: 'method_not_found',
            );
          }
          return result;
        },
      );
  ProviderAuthHealthStore get providerAuthHealth => _providerAuthHealth;
  final OperationalErrorReporter? _onOperationalError;
  final DateTime Function() _now;
  final Future<void> Function(ProfileInputNotification)? onNotificationInputs;
  final Future<void> Function(ProfileSessionKey, String)? onNotificationRead;
  final NotificationFocus? Function(ProfileSessionKey)? notificationResultFor;
  final List<NotificationInput> Function(ProfileSessionKey)?
  _notificationInputsFor;
  final Map<WorkspaceScope, ProfileWorkspaceData> _resources = {};
  final Map<ProfileSessionKey, ProfileChat> _recoveredDraftTargets = {};
  final Set<ProfileSessionKey> _recoveringStoredDrafts = {};
  final Set<ProfileSessionKey> _unrestoredPending = {};
  bool _pendingOwnersSeeded = false;
  ProfileDiscovery? _discovery;
  DateTime? _discoveryFreshAt;
  ProfileDiscovery? get discovery => _discovery;
  ProfileWorkspaceData? _current;
  ProfileWorkspaceData? get current => _current;
  Future<void>? _workspaceRefreshFuture;
  bool get refreshingWorkspace => _workspaceRefreshFuture != null;
  int _readingRequestGeneration = 0;
  _ChatReadingWindow? _activeReadingWindow;
  static const _maxTimelineCaches = 12;
  static const _timelineRetryDelay = Duration(seconds: 30);
  final _timelineIndices = <Object, _CachedTimelineIndex>{};
  final _timelineInflight = <Object>{};
  final _timelineUnsupported = <Object>{};
  final _timelineRetryAfter = <Object, DateTime>{};
  static const _maxInteractiveAnswerSessionCache = 64;
  final _interactiveAnswerSessionIds = <(ProfileSessionKey, String), String>{};
  int _timelineJumpGeneration = 0;
  ({ProfileSessionKey key, int rowId})? _timelineJumpBusy;
  String? _pendingProfile;
  String? _error;
  String? _failedSwitchProfile;
  String? _failedSwitchError;
  String? get error => _error ?? _current?._reconnectError;
  final Set<Object> _visibleRoutes = {};
  final Map<Object, ProfileSessionKey?> _mountedRoutes = {};
  bool get visible => _visibleRoutes.isNotEmpty;
  bool get hasMountedRoutes => _mountedRoutes.isNotEmpty;

  /// Visibility controls read acknowledgements; mounted routes own state even
  /// while covered by another route or while the activity is backgrounded.
  void setRouteMounted(Object route, bool mounted) {
    if (_closed) return;
    if (mounted) {
      _mountedRoutes.putIfAbsent(route, () => _current?.chat?._key);
    } else {
      _mountedRoutes.remove(route);
      _visibleRoutes.remove(route);
    }
    _scheduleRetention();
    _syncProcessWatch();
  }

  /// A covered or disposed route releases only its own visibility claim. The
  /// same retained controller can also be displayed by a notification route.
  void setRouteVisibility(Object route, bool isVisible) {
    if (isVisible) {
      _visibleRoutes.add(route);
      if (_mountedRoutes.containsKey(route)) {
        _mountedRoutes[route] = _current?.chat?._key;
      }
    } else {
      _visibleRoutes.remove(route);
    }
    _syncProcessWatch();
  }

  int _generation = 0;
  int _navigationGeneration = 0;
  bool _closed = false;
  bool _initialized = false;
  bool get initialized => _initialized;
  Object? _initializationFailure;
  bool _profileSelectionRepairRequired = false;
  late final ServerConnectionStatus connectionStatus;
  late final WorkspaceSnapshotStore _snapshots;
  final _savedToolDurationRevisions = Expando<(ProfileSessionKey, int)>();
  DateTime? _lastSnapshot;
  bool _readingSnapshotDirty = false;
  ProfileSessionKey? _notificationTarget;
  ProfileChat? get notificationChat =>
      _resources[_notificationTarget?.workspace]?._chats[_notificationTarget
          ?.sessionId];
  Timer? _notificationRetry;
  Future<void>? _notificationOpening;
  Future<void>? _notificationResume;
  int _notificationAttempts = 0;
  int _notificationGeneration = 0;
  bool Function()? _notificationIsCurrent;

  Future<void>? _initializing;
  Timer? _initializationRetry;
  int _initializationAttempt = 0;
  int _initializationRun = 0;
  int _initializationSettledRun = 0;
  bool _recoveringInitialization = false;
  bool get recovering =>
      _recoveringInitialization || (_current?._recovering ?? false);
  bool get recoveryInProgress =>
      _initializing != null || (_current?._reconnecting ?? false);
  bool _openingSavedDraft = false;
  Future<void> _journalQueue = Future.value();
  List<ProfileLiveActivity> _liveActivity = const [];
  Map<ProfileSessionKey, ProfileLiveActivity> _detachedActivity = const {};
  final _uncertainDetachedWork = <ProfileSessionKey>{};
  Map<String, String> _detachedWorkErrors = const {};
  Future<void>? _detachedWorkRefresh;
  int _detachedWorkGeneration = 0;
  Map<String, String> _activityProfileErrors = const {};
  bool _activityLoading = false;
  bool get activityLoading => _activityLoading;
  int _activityGeneration = 0;
  Future<void>? _activityRefreshInFlight;
  Map<String, _NotificationSession>? _notificationSnapshot;
  Map<String, ProfileSessionKey> _backgroundChats = const {};
  final _uncertainNotificationRuntimes = <String>{};
  final _notificationSessionNotices =
      <String, ({String epoch, int sequence})>{};
  final _pendingNotificationSessionChanges = <String, Set<String>>{};
  final _notificationSessionMessageCounts = <ProfileSessionKey, int>{};
  final _notificationBaselineSeeded =
      <WorkspaceScope, _NotificationSessionBaseline>{};
  final _notificationBaselineDirty = <String>{};
  final _notifiedDeltaAnswerIds = <ProfileSessionKey, int>{};
  double? _notificationServerClockCutoff;
  int _notificationConnectionEpoch = 0;
  static const _maxNotificationDeltaSessions = 64;
  int _pendingNotifications = 0;
  int _pendingCompletions = 0;
  int _pendingPrivateCompletions = 0;
  int _pendingWorkspaceOperations = 0;
  bool _retentionScheduled = false;
  static const settledChatLimit = 20;

  final _liveVoiceChats = <ProfileChat, Set<_WorkspaceLiveVoiceConversation>>{};

  bool _chatOwnsWork(ProfileWorkspaceData resource, ProfileChat chat) =>
      _liveVoiceChats.containsKey(chat) ||
      chat.runtime.blocksTurnAdmission ||
      chat.runtime.activity(
            backgroundWorking: chat._subagents.any((item) => !item.isTerminal),
          ) !=
          null ||
      chat._unconfirmedSubagentIds.isNotEmpty ||
      chat._sideQuestionDeliveries.any(
        (delivery) => delivery.state == SideQuestionDeliveryState.pending,
      ) ||
      chat.runtime.opening ||
      (!chat.composer.observation.restored && !chat.runtime.offline) ||
      chat.reading.historyLoading ||
      chat._projectLoading ||
      chat.composer.observation.text.isNotEmpty ||
      chat.remoteFollowUp != null ||
      chat.composer.observation.submissionUncertain ||
      chat.composer.observation.sending ||
      chat.composer.observation.attachments.isNotEmpty ||
      chat.composer.observation.queue.isNotEmpty ||
      chat.composer.observation.editing != null ||
      chat.composer.observation.editText.isNotEmpty ||
      chat.composer.observation.saving ||
      chat.composer.observation.draining ||
      chat.composer.observation.steering ||
      chat.runtime.approval != null ||
      chat.runtime.questions != null ||
      chat.runtime.secureInput != null ||
      chat.runtime.approvalResponding ||
      chat.runtime.secureResponding ||
      chat.runtime.commandRunning ||
      chat._runtime.commandDispatchPending ||
      chat.runtime.changingAnswer ||
      chat._changingIntelligence ||
      chat._sessionControlLoading ||
      chat._sessionControlWorking ||
      chat._subagentsLoading ||
      chat._processesLoading ||
      chat._processes.any((process) => process.isRunning) ||
      chat._stoppingProcessIds.isNotEmpty ||
      chat.composer.observation.preparing ||
      chat._replacingExpiredRuntime ||
      chat._replacementCompletion != null ||
      chat.composer.admittedWrites != null ||
      chat.reading.notificationReadTarget != null ||
      resource._mutatingSessions.contains(chat._key.sessionId) ||
      _unrestoredPending.contains(chat._key) ||
      reportedActivityFor(chat._key) != null;

  /// Current saved owners are retained by the registry. Obsolete owners may
  /// retire only once all mounted, async, recovery and delivery leases settle.
  bool get hasRetentionObligations =>
      _mountedRoutes.isNotEmpty ||
      switching ||
      recoveryInProgress ||
      _activityLoading ||
      _openingSavedDraft ||
      _notificationTarget != null ||
      _notificationOpening != null ||
      _notificationReconciliation != null ||
      _detachedWorkRefresh != null ||
      _pendingWorkspaceOperations > 0 ||
      _unrestoredPending.isNotEmpty ||
      _liveActivity.isNotEmpty ||
      _detachedActivity.isNotEmpty ||
      hasActiveChats ||
      _resources.values.any(
        (resource) =>
            resource._mutatingSessions.isNotEmpty ||
            resource._deletedDraftCleanup.isNotEmpty ||
            resource._projectMembershipRead != null ||
            resource._sessionsLoadingMore ||
            resource._projectSessionsLoading ||
            resource._reconnecting ||
            resource._chats.values.any((chat) => _chatOwnsWork(resource, chat)),
      );

  @visibleForTesting
  int get retainedChatCount => _resources.values.fold(
    0,
    (count, resource) => count + resource._chats.length,
  );

  void _scheduleRetention() {
    if (_closed || _retentionScheduled) return;
    _retentionScheduled = true;
    scheduleMicrotask(() {
      _retentionScheduled = false;
      if (_closed) return;
      pruneSettledState();
      // Route release and composer changes can settle leases without changing
      // the monitoring fingerprint. The registry must still see that release.
      _retentionChanges.notifyListeners();
    });
  }

  void pruneSettledState() {
    if (_closed || _pendingNotifications > 0 || _pendingCompletions > 0) return;
    final settled = <(ProfileWorkspaceData, ProfileChat)>[];
    for (final resource in _resources.values) {
      for (final chat in resource._chats.values) {
        if (identical(resource, _current) &&
                resource._selectedSession == chat._key.sessionId ||
            _mountedRoutes.containsValue(chat._key) ||
            _chatOwnsWork(resource, chat)) {
          continue;
        }
        settled.add((resource, chat));
      }
    }
    settled.sort((a, b) => b.$2.lastActive.compareTo(a.$2.lastActive));
    var removed = false;
    for (final entry in settled.skip(settledChatLimit)) {
      entry.$2.composer.cancelPreparation();
      entry.$1._chats.remove(entry.$2._key.sessionId);
      entry.$2._runtime.dispose();
      entry.$2.reading.dispose();
      _recoveredDraftTargets.removeWhere(
        (_, chat) => identical(chat, entry.$2),
      );
      removed = true;
    }
    if (removed) _changed();
  }

  Future<T> _retainWorkspaceOperation<T>(Future<T> Function() operation) async {
    _pendingWorkspaceOperations++;
    try {
      return await operation();
    } finally {
      _pendingWorkspaceOperations--;
      _scheduleRetention();
    }
  }

  /// Retain live work until its final state and notification have been saved.
  /// Failed snapshot reads do not prove previously active chats have finished.
  bool get hasActiveChats =>
      _groupNotifications.hasActiveGroups ||
      _detachedActivity.values.any((item) => item.source != 'bot_room') ||
      _pendingNotifications > 0 ||
      _pendingCompletions > _pendingPrivateCompletions ||
      _resources.values.any(
        (resource) => resource._chats.values.any((chat) {
          if (chat.source == 'bot_room') return false;
          final waiting =
              chat.runtime.needsInput ||
              chat.runtime.reconnecting &&
                  (chat.runtime.approval != null ||
                      chat.runtime.questions != null ||
                      chat.runtime.secureInput != null);
          return (!waiting &&
                  (chat.runtime.blocksTurnAdmission ||
                      chat.runtime.commandRunning)) ||
              chat.composer.observation.draining ||
              chat._subagents.any((task) => !task.isTerminal);
        }),
      ) ||
      _backgroundChats.entries.any(
        (entry) =>
            _notificationSnapshot?[entry.key]?.chat.source != 'bot_room' &&
            !_hasLoadedNotificationChat(entry.key, entry.value.sessionId),
      );

  GroupObservations get groupObservations => _groupObservations;
  late final GroupObservations _groupObservations = GroupObservations(
    WorkspaceScope(
      connectionId: connection.id,
      connectionIdentity: connectionIdentity,
      profileName: 'default',
    ),
  );
  late final GroupNotificationSession _groupNotifications;
  late final bool _groupNotificationsEnabled;
  Future<void> activateGroupNotifications() => _groupNotificationsEnabled
      ? _groupNotifications.activate()
      : Future.value();

  Future<void> ensureGroupNotificationsActivated() => _groupNotificationsEnabled
      ? _groupNotifications.ensureActivated()
      : Future.value();

  /// Views and composition issue commands; the retained watcher stays private.
  Future<void> refreshGroupNotifications() => _groupNotificationsEnabled
      ? _groupNotifications.refresh()
      : Future.value();
  Future<bool> approveGroupNotification(
    GroupNotificationTarget target,
    String focus,
    String choice,
    String? command,
  ) {
    if (_closed ||
        target.scope.connectionId != connection.id ||
        target.scope.connectionIdentity != connectionIdentity) {
      throw StateError('The original connection is unavailable');
    }
    return _groupNotifications.resolveApproval(
      target.roomId,
      focus,
      choice,
      command,
    );
  }

  void setGroupNotificationsForeground(bool foreground) =>
      _groupNotifications.setForeground(foreground);
  void _requireGroupOwner(BotGroup group) {
    if (group.scope.connectionId != connection.id ||
        group.scope.connectionIdentity != connectionIdentity) {
      throw StateError('Group belongs to another connection');
    }
  }

  Future<void> beginGroupSend(BotGroup group, String eventId) async {
    _requireGroupOwner(group);
    if (!_groupNotificationsEnabled || _closed) return;
    await _groupNotifications.beginSend(group.id, group.name, eventId);
    await _groupNotifications.activate();
  }

  Future<void> finishGroupSend(
    BotGroup group,
    String eventId, {
    required bool dispatched,
    int? sequence,
  }) {
    _requireGroupOwner(group);
    if (!_groupNotificationsEnabled || _closed) return Future.value();
    return _groupNotifications.endSend(
      group.id,
      eventId,
      dispatched: dispatched,
      sequence: sequence,
    );
  }

  Future<void> acknowledgeGroupAnswer(BotGroup group, int sequence) {
    _requireGroupOwner(group);
    if (!_groupNotificationsEnabled || _closed) return Future.value();
    return _groupNotifications.acknowledge(group.id, sequence);
  }

  Future<void>? _notificationReconciliation;
  bool _notificationReconcileAgain = false;
  late AppPreferenceControl<SessionVisibility> _lastVisibilityPresentation;
  late final ValueListenable<ProfileSelectionFact> _profileSelection;
  String? _selectionError;
  bool get requiresProfileSelectionRepair =>
      !_initialized &&
      (_profileSelectionRepairRequired ||
          _initializationFailure is ProfileSelectionRepairRequired ||
          switch (_profileSelection.value.validity) {
            ProfileSelectionValidity.invalid ||
            ProfileSelectionValidity.unavailable ||
            ProfileSelectionValidity.unverified => true,
            _ => false,
          });
  bool get profileSelectionRepairBusy =>
      switching || _profileSelection.value.busy;
  Future<void>? _visibilityRefresh;
  SessionVisibility? get sessionVisibility => visibilityControl.selected;
  AppPreferenceControl<SessionVisibility> get visibilityControl =>
      appPreferences.visibilityFor(connection.id);
  bool includesSession(String? source, {bool hidden = false}) =>
      sessionVisibility?.includes(source, hidden: hidden) == true;
  SessionVisibility _requiredSessionVisibility() =>
      sessionVisibility ??
      (throw StateError('Repair the saved chat filter before loading chats.'));

  ProfileWorkspaceController({
    required this.access,
    required this.connectionIdentity,
    required this.preferences,
    required this.appPreferences,
    ProfileGatewayFactory? gatewayFactory,
    ProfileGatewayFactory? readOnlyGatewayFactory,
    ProfileGatewayConnection? gatewayConnection,
    ProfileChatRuntimeFactory? runtimeFactory,
    OAuthLoopbackFactory bindOAuthLoopback = OAuthLoopback.bind,
    AttachmentDraftService? attachmentService,
    ComposerDraftStore? draftStore,
    this.onAttention,
    void Function(
      String connectionId,
      ProviderAuthHealth health, {
      String? profileName,
    })?
    onProviderAuthChanged,
    void Function(
      String connectionId,
      String profileName,
      List<ProviderAuthHealth> items,
    )?
    onProviderAuthSnapshot,
    OperationalErrorReporter? onOperationalError,
    this.onNotificationInputs,
    this.onNotificationRead,
    this.notificationResultFor,
    Future<void> Function(GroupAnswerNotification)? onGroupAnswer,
    Future<void> Function(GroupInputNotification)? onGroupInputs,
    Future<void> Function(GroupNotificationTarget, int)? onGroupAnswerRead,
    List<NotificationInput> Function(ProfileSessionKey)? notificationInputsFor,
    DateTime Function()? now,
    // Keep injected callbacks private behind the workspace boundary.
    // ignore: prefer_initializing_formals
  }) : _notificationInputsFor = notificationInputsFor,
       // ignore: prefer_initializing_formals
       _onProviderAuthChanged = onProviderAuthChanged,
       // ignore: prefer_initializing_formals
       _onProviderAuthSnapshot = onProviderAuthSnapshot,
       // ignore: prefer_initializing_formals
       _onOperationalError = onOperationalError,
       _now = now ?? DateTime.now,
       _gatewayConnection =
           gatewayConnection ?? ProfileGatewayConnection(access),
       _ownsGatewayConnection = gatewayConnection == null,
       _usesRealGateway = gatewayFactory == null,
       _runtimeFactory = runtimeFactory ?? _createRuntime,
       // ignore: prefer_initializing_formals
       _bindOAuthLoopback = bindOAuthLoopback,
       attachments = attachmentService ?? AttachmentDraftService() {
    _factory = gatewayFactory ?? _gatewayConnection.create;
    _readOnlyFactory =
        readOnlyGatewayFactory ??
        gatewayFactory ??
        _gatewayConnection.createReadOnly;
    if (connectionIdentity.isEmpty) {
      throw ArgumentError('A verified connection identity is required');
    }
    _lastVisibilityPresentation = visibilityControl;
    _drafts =
        draftStore ??
        ComposerDraftStore(preferences, connectionIdentity: connectionIdentity);
    connectionStatus = ServerConnectionStatus(connection.label);
    _groupNotificationsEnabled =
        onAttention != null || onGroupAnswer != null || onGroupInputs != null;
    _groupNotifications = GroupNotificationSession(
      observations: groupObservations,
      scope: WorkspaceScope(
        connectionId: connection.id,
        connectionIdentity: connectionIdentity,
        profileName: 'default',
      ),
      instance: connection.label,
      preferences: preferences,
      read: (method, params) async {
        final gateway = _resource('default').gateway;
        await gateway.connect();
        return gateway.call(method, params);
      },
      command: (method, params) async {
        final gateway = _resource('default').gateway;
        await gateway.connect();
        if (_closed) throw StateError('Connection retired');
        return gateway.call(method, params);
      },
      publishInputs: (inputs) async {
        if (onGroupInputs == null) {
          if (inputs.inputs.isNotEmpty) {
            throw StateError('Group approval delivery unavailable');
          }
          return;
        }
        await onGroupInputs(inputs);
      },
      publish: (answer) async {
        if (onGroupAnswer == null) {
          throw StateError('Group notification delivery is unavailable');
        }
        await onGroupAnswer(answer);
      },
      clearRead: (target, sequence) async =>
          onGroupAnswerRead?.call(target, sequence),
    );
    _groupNotifications.addListener(_monitoringChanged);
    connectionStatus.retry = resumeConnection;
    connectionStatus.onInterruption = () {
      final resource = _current;
      if (!_closed &&
          _initialized &&
          _notificationTarget == null &&
          resource != null &&
          !connectionStatus.liveAvailable(resource.scope.profileName)) {
        _scheduleReconnect(resource);
        _changed();
      }
    };
    _deletedDrafts = DeletedDraftCleanupStore(
      preferences,
      connectionId: connection.id,
      connectionIdentity: connectionIdentity,
    );
    _snapshots = WorkspaceSnapshotStore(preferences, connectionIdentity);
    _restoreReadingSnapshot();
    appPreferences.state.addListener(_visibilityChanged);
    _profileSelection = appPreferences.profileSelectionFor(connectionIdentity);
    _profileSelection.addListener(_selectionChanged);
  }

  void _selectionChanged() {
    if (_closed) return;
    final fact = _profileSelection.value;
    if (fact.error != null || error == _selectionError) _error = fact.error;
    _selectionError = fact.error;
    _changed();
    if (_profileSelectionRepairRequired && !_initialized && !fact.busy) {
      final generation = _generation;
      scheduleMicrotask(() async {
        try {
          await _finishInitialization(generation);
          if (!_closed && generation == _generation) _changed();
        } catch (failure) {
          if (!_closed && generation == _generation) {
            _initializationFailed(failure);
            _changed();
          }
        }
      });
    }
  }

  Future<void> setSessionVisibility(SessionVisibility value) async {
    if (_closed || switching) return;
    await appPreferences.setConnectionVisibility(connection.id, value);
    await _visibilityRefresh;
  }

  Future<void> toggleSessionVisibility() => setSessionVisibility(
    _requiredSessionVisibility() == SessionVisibility.all
        ? SessionVisibility.chats
        : SessionVisibility.all,
  );

  void _visibilityChanged() {
    if (_closed) return;
    final next = visibilityControl;
    final previous = _lastVisibilityPresentation;
    final modeChanged = next.selected != previous.selected;
    _lastVisibilityPresentation = next;
    if (modeChanged) {
      for (final data in _resources.values) {
        _invalidateSessionLoad(data);
        data._sessions = _readonlyWorkspaceRows([]);
        data._nextSessionOffset = 0;
        data._sessionsPageError = null;
      }
      if (next.selected != null && (_current != null || _discovery != null)) {
        _visibilityRefresh = _reloadVisibility(next.selected!);
      }
    }
    if (modeChanged ||
        next.busy != previous.busy ||
        next.notice != previous.notice ||
        next.error != previous.error) {
      _changed();
    }
  }

  Future<void> _reloadVisibility(SessionVisibility value) async {
    final resource = _current;
    if (resource == null) {
      if (!_closed && sessionVisibility == value) await initialize();
      return;
    }
    try {
      await _refreshSessions(resource);
    } catch (_) {
      if (!_closed && _current == resource && sessionVisibility == value) {
        resource._sessionsPageError = 'Could not load chats.';
        _changed();
      }
    }
    if (!_closed && _current == resource && sessionVisibility == value) {
      _changed();
    }
  }

  Iterable<ProfileChat> get activity => _resources.values
      .expand((r) => r._chats.values)
      .where(
        (chat) =>
            chat.runtime.execution != ChatExecution.idle ||
            chat.runtime.needsInput ||
            chat.runtime.reconnecting,
      );
  List<ProfileLiveActivity> get liveActivity {
    // Live events can report work before the global active-session snapshot.
    // Merge by the owned chat identity so both sources produce one row.
    final items = {
      ..._detachedActivity,
      for (final item in _liveActivity)
        ProfileSessionKey(item.workspace, item.sessionId): item,
    };
    for (final resource in _resources.values) {
      for (final chat in resource._chats.values) {
        final state = chat.runtime.activity(
          backgroundWorking: chat._subagents.any((item) => !item.isTerminal),
        );
        if (state == null) continue;
        final reported = items[chat._key];
        items[chat._key] = ProfileLiveActivity(
          workspace: chat._key.workspace,
          runtimeId: chat.runtime.runtimeId,
          sessionId: chat._key.sessionId,
          title: chat._title,
          source: chat._source,
          lastActive: chat._lastActive,
          state: state,
          sideTasksRunning: reported?.sideTasksRunning ?? 0,
        );
      }
    }
    return List.unmodifiable(
      items.values
          .where(
            (item) =>
                !(_resources[item.workspace]?.blocksSession(item.sessionId) ??
                    false),
          )
          .toList()
        ..sort((a, b) => b.lastActive.compareTo(a.lastActive)),
    );
  }

  List<ProfileRecentChat> _savedRecents = const [];
  final _recentInbox = <ProfileSessionKey, ProfileInboxItem>{};
  final _archivedInboxCache = <ProfileSessionKey, ProfileInboxItem>{};
  final _inboxReadVersions = <ProfileSessionKey, int>{};
  final _inboxArchivedVersions = <ProfileSessionKey, int>{};
  final _inboxNotifiedBaseline = <WorkspaceScope, Set<String>>{};
  final _inboxNotificationChecks = <WorkspaceScope, Future<void>>{};
  final _inboxNotificationRecheck = <WorkspaceScope>{};
  int _inboxReadVersion = 0;
  final _recentSessionRows = <ProfileSessionKey, Map<String, dynamic>>{};
  final _recentMessageTimes = <ProfileSessionKey, double>{};
  final _recentMessagePreviews = <ProfileSessionKey, String>{};
  // TranscriptReading replaces its immutable rows on every history edit.
  // Weak keys reuse unchanged excerpts without retaining evicted histories.
  final _recentReadingSummaries = Expando<({double? time, String preview})>();

  ({double? time, String preview}) _recentReadingSummary(
    List<Map<String, dynamic>> messages,
  ) {
    if (_recentReadingSummaries[messages] case final cached?) return cached;
    final started = CompletionDiagnostics.start();
    final summary = (
      time: _latestMessageTime(messages),
      preview: sanitizeRemoteReportPreview(
        recentChatMessagePreview(messages) ?? '',
      ),
    );
    CompletionDiagnostics.finish('recents.reading_summary', started);
    return _recentReadingSummaries[messages] = summary;
  }

  bool _recentsLoading = false;
  Future<void>? _recentsRefresh;
  bool get recentsLoading => _recentsLoading;
  bool _recentsLoaded = false;
  bool get recentsLoaded => _recentsLoaded;
  int _recentsAvailableProfiles = 0;
  int get recentsAvailableProfiles => _recentsAvailableProfiles;
  int _recentsGeneration = 0;
  Map<String, String> _recentsProfileErrors = const {};

  Map<String, String> get recentsProfileErrors =>
      Map.unmodifiable({..._recentsProfileErrors, ...activityProfileErrors});

  static double? _latestMessageTime(List<Map<String, dynamic>> messages) {
    double? latest;
    for (final message in messages) {
      final time = message['timestamp'];
      if (time is num && time.isFinite && (latest == null || time > latest)) {
        latest = time.toDouble();
      }
    }
    return latest;
  }

  /// Null means an older page is needed to find an answer or reach the read
  /// watermark. Tool execution, hidden context and outgoing prompts are not
  /// answers, even though stock session activity can mark them unread.
  static bool? _recentUnreadAnswer(
    List<Map<String, dynamic>> messages,
    num? lastRead, {
    int? readThrough,
  }) {
    for (final row in messages.reversed) {
      final message = TranscriptMessage.fromRow(row);
      final calls = row['tool_calls'];
      final time = row['timestamp'];
      if (message.role != 'assistant' ||
          message.kind != TranscriptMessageKind.dialogue ||
          message.text.trim().isEmpty ||
          (calls is List && calls.isNotEmpty)) {
        continue;
      }
      final id = row['id'];
      if (readThrough != null && id is int) return id > readThrough;
      if (time is! num || !time.isFinite) continue;
      return lastRead == null || time > lastRead;
    }
    final time = _latestMessageTime(messages);
    if (readThrough != null) {
      int? latestId;
      for (final row in messages.reversed) {
        final id = row['id'];
        if (id is int) {
          latestId = id;
          break;
        }
      }
      if (latestId != null && latestId <= readThrough) return false;
    }
    return lastRead != null && time != null && time <= lastRead ? false : null;
  }

  final _readAcknowledgements = Expando<int>();
  final _readingAcknowledgementsPending = <ProfileChat>{};

  /// Saved reading acknowledges sidebar metadata independently of live runtime
  /// attachment. Stock Hermes accepts a timestamp, not a message ID. The
  /// in-memory watermark remains authoritative for detecting newer unseen IDs.
  Future<void> acknowledgeVisibleReading(
    ProfileChat chat,
    int messageId,
  ) async {
    bool admitted() =>
        !_closed &&
        visible &&
        identical(_current?.chat, chat) &&
        !chat.reading.historyLoading &&
        chat.reading.historyError == null;
    if (!admitted() ||
        _readingAcknowledgementsPending.contains(chat) ||
        (!chat._inboxReading &&
            (_readAcknowledgements[chat] ?? -1) >= messageId)) {
      return;
    }
    final latestAnswer = chat.reading.messages.reversed.where((row) {
      final message = TranscriptMessage.fromRow(row);
      final calls = row['tool_calls'];
      return row['id'] is int &&
          message.role == 'assistant' &&
          message.kind == TranscriptMessageKind.dialogue &&
          message.text.trim().isNotEmpty &&
          !(calls is List && calls.isNotEmpty);
    }).firstOrNull;
    final latestAnswerId = latestAnswer?['id'];
    if (latestAnswerId is! int || latestAnswerId > messageId) return;
    final generation = chat.reading.historyGeneration;
    final key = chat.key;
    _readingAcknowledgementsPending.add(chat);
    try {
      bool current() =>
          admitted() &&
          chat.key == key &&
          chat.reading.historyGeneration == generation;
      if (chat._inboxReading) {
        if (_recentInbox[key]?.unread == true) {
          await _owned(chat).gateway.acknowledgeInbox(
            key.sessionId,
            canDispatch: () => current() && _recentInbox[key]?.unread == true,
          );
          if (_recentInbox[key] case final item? when !_closed) {
            _recentInbox[key] = (
              sessionId: item.sessionId,
              jobId: item.jobId,
              title: item.title,
              deliveredAt: item.deliveredAt,
              preview: item.preview,
              unread: false,
              running: item.running,
              failed: item.failed,
              supportsArchive: item.supportsArchive,
            );
            _inboxReadVersions[key] = ++_inboxReadVersion;
            chat._markReadFailed = false;
            _changed();
          }
        }
      } else {
        await mutateSession(
          key,
          changes: const {'unread': false},
          observedReadThrough: messageId,
          canDispatch: current,
        );
        if (!_closed) _readAcknowledgements[chat] = messageId;
      }
    } catch (failure, stack) {
      logConnectionDiagnostic(
        'reading.acknowledgement_failed',
        details: {
          'connection': key.workspace.connectionId,
          'profile': key.workspace.profileName,
          ...workspaceFailureDiagnostic(failure),
        },
        error: failure,
        stackTrace: stack,
      );
      if (admitted() && chat.reading.historyGeneration == generation) {
        chat._markReadFailed = true;
        _changed();
      }
    } finally {
      _readingAcknowledgementsPending.remove(chat);
      final newer = chat.reading.readingPosition.readThrough;
      if (admitted() && newer != null && newer > messageId) {
        unawaited(acknowledgeVisibleReading(chat, newer));
      }
    }
  }

  bool _recentChatUnread(ProfileSessionKey key) {
    final resource = _resources[key.workspace];
    final row =
        _recentSessionRows[key] ??
        resource?._sessions
            .where((row) => row['id'] == key.sessionId)
            .firstOrNull;
    final observedAt = _recentMessageTimes[key];
    final chat = resource?._chats[key.sessionId];
    final localRead = ConversationReadingRegistry(
      preferences,
    ).chat(key).position.readThrough;
    if (localRead != null &&
        chat != null &&
        _recentUnreadAnswer(
              chat.reading.messages,
              null,
              readThrough: localRead,
            ) ==
            true) {
      return true;
    }
    if (observedAt != null && chat != null) {
      final lastRead = row?['last_read_at'];
      final watermark =
          lastRead is num && lastRead.isFinite && lastRead > observedAt
          ? lastRead
          : observedAt;
      // A newer delivered answer supersedes the cached list's unread flag.
      // Prompts/tools cannot promote unread, and partial/older reading cannot
      // clear a server-confirmed unread answer.
      if (_recentUnreadAnswer(chat.reading.messages, watermark) == true) {
        return true;
      }
    }
    if (row?['unread'] == true &&
        chat != null &&
        chat.reading.messages.isNotEmpty) {
      final lastRead = row?['last_read_at'];
      final explicitUnread = lastRead is num && lastRead == 0;
      final latestRowTime = _latestMessageTime(chat.reading.messages);
      final chatCoversLatestObservation =
          observedAt == null ||
          (latestRowTime != null && latestRowTime >= observedAt);
      if (!explicitUnread && chatCoversLatestObservation) {
        final latest = TranscriptMessage.fromRow(chat.reading.messages.last);
        if (latest.kind == TranscriptMessageKind.remoteReport) {
          final watermark =
              lastRead is num && lastRead.isFinite ? lastRead : observedAt;
          final unreadAnswer = _recentUnreadAnswer(
            chat.reading.messages,
            watermark,
            readThrough: localRead,
          );
          if (unreadAnswer == false ||
              (unreadAnswer == null && !chat.reading.hasOlderHistory)) {
            return false;
          }
        }
      }
    }
    return row?['unread'] == true;
  }

  static const _recentsObservationCacheLimit = 120;
  String get _recentsObservationCacheKey =>
      'recents_observations_v1_$connectionIdentity';
  Map<String, _RecentObservationCacheEntry>? _recentsObservationCache;
  bool _recentsObservationCacheDirty = false;

  Map<String, _RecentObservationCacheEntry> _loadRecentsObservationCache() {
    if (_recentsObservationCache case final loaded?) return loaded;
    final loaded = <String, _RecentObservationCacheEntry>{};
    final raw = preferences.getString(_recentsObservationCacheKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key;
            final value = entry.value;
            if (key is! String || value is! Map) continue;
            final lastActive = value['la'];
            final messageCount = value['mc'];
            final rowUnread = value['ru'];
            final lastRead = value['lr'];
            final localRead = value['loc'];
            final time = value['t'];
            final preview = value['p'];
            final unread = value['u'];
            if (lastActive is! num ||
                !lastActive.isFinite ||
                messageCount is! int ||
                messageCount <= 0 ||
                rowUnread is! bool ||
                preview is! String ||
                unread is! bool) {
              continue;
            }
            if (lastRead != null && (lastRead is! num || !lastRead.isFinite)) {
              continue;
            }
            if (localRead != null && localRead is! int) continue;
            if (time != null && (time is! num || !time.isFinite)) continue;
            loaded[key] = (
              lastActive: lastActive.toDouble(),
              messageCount: messageCount,
              rowUnread: rowUnread,
              lastRead: (lastRead as num?)?.toDouble(),
              localRead: localRead as int?,
              time: (time as num?)?.toDouble(),
              preview: preview,
              unread: unread,
            );
          }
        }
      } catch (_) {
        // Ignore corrupted local cache; fresh reads repopulate it.
      }
    }
    return _recentsObservationCache = loaded;
  }

  int? _recentLocalReadThrough(
    WorkspaceScope scope,
    String id, {
    required bool checkUnread,
    required num? lastRead,
  }) => checkUnread && lastRead == 0
      ? null
      : ConversationReadingRegistry(
          preferences,
        ).chat(ProfileSessionKey(scope, id)).position.readThrough;

  ({bool rowUnread, double? lastRead, int? localRead})
  _recentObservationMetadata(
    ProfileWorkspaceData resource,
    Map<String, dynamic> row,
    String id,
  ) {
    final rowUnread = row['unread'] == true;
    final rawLastRead = row['last_read_at'];
    final lastRead = rawLastRead is num && rawLastRead.isFinite
        ? rawLastRead.toDouble()
        : null;
    final localRead = _recentLocalReadThrough(
      resource.scope,
      id,
      checkUnread: rowUnread,
      lastRead: lastRead,
    );
    return (rowUnread: rowUnread, lastRead: lastRead, localRead: localRead);
  }

  ({double? time, String preview, bool unread})? _cachedRecentObservation(
    ProfileWorkspaceData resource,
    Map<String, dynamic> row,
  ) {
    final isActive = row['is_active'] == true;
    final messageCount = row['message_count'];
    if (!isActive && messageCount is int && messageCount == 0) {
      return (time: null, preview: '', unread: false);
    }
    final lastActive = row['last_active'];
    if (isActive ||
        messageCount is! int ||
        messageCount <= 0 ||
        lastActive is! num ||
        !lastActive.isFinite) {
      return null;
    }
    final id = row['id'] as String;
    final cache = _loadRecentsObservationCache();
    final cached = cache['${resource.scope.profileName}/$id'];
    if (cached == null) return null;
    final meta = _recentObservationMetadata(resource, row, id);
    if (cached.lastActive != lastActive.toDouble() ||
        cached.messageCount != messageCount ||
        cached.rowUnread != meta.rowUnread ||
        cached.lastRead != meta.lastRead ||
        cached.localRead != meta.localRead) {
      return null;
    }
    return (time: cached.time, preview: cached.preview, unread: cached.unread);
  }

  void _recordRecentObservation(
    ProfileWorkspaceData resource,
    Map<String, dynamic> row,
    ({double? time, String preview, bool unread}) observation,
  ) {
    if (row['is_active'] == true) return;
    final messageCount = row['message_count'];
    final lastActive = row['last_active'];
    if (messageCount is! int ||
        messageCount <= 0 ||
        lastActive is! num ||
        !lastActive.isFinite) {
      return;
    }
    final id = row['id'] as String;
    final meta = _recentObservationMetadata(resource, row, id);
    final cache = _loadRecentsObservationCache();
    cache['${resource.scope.profileName}/$id'] = (
      lastActive: lastActive.toDouble(),
      messageCount: messageCount,
      rowUnread: meta.rowUnread,
      lastRead: meta.lastRead,
      localRead: meta.localRead,
      time: observation.time,
      preview: observation.preview,
      unread: observation.unread,
    );
    _recentsObservationCacheDirty = true;
  }

  void _persistRecentsObservationCache() {
    if (!_recentsObservationCacheDirty) return;
    final cache = _recentsObservationCache;
    if (cache == null) return;
    _recentsObservationCacheDirty = false;
    final entries = cache.entries.toList()
      ..sort((a, b) => b.value.lastActive.compareTo(a.value.lastActive));
    if (entries.length > _recentsObservationCacheLimit) {
      entries.removeRange(_recentsObservationCacheLimit, entries.length);
      cache
        ..clear()
        ..addEntries(entries);
    }
    final payload = <String, Object?>{
      for (final entry in entries)
        entry.key: {
          'la': entry.value.lastActive,
          'mc': entry.value.messageCount,
          'ru': entry.value.rowUnread,
          if (entry.value.lastRead != null) 'lr': entry.value.lastRead,
          if (entry.value.localRead != null) 'loc': entry.value.localRead,
          if (entry.value.time != null) 't': entry.value.time,
          'p': entry.value.preview,
          'u': entry.value.unread,
        },
    };
    unawaited(
      preferences
          .setString(_recentsObservationCacheKey, jsonEncode(payload))
          .catchError((Object _, StackTrace _) => false),
    );
  }

  /// Freshness, excerpt and answer eligibility share stock history reads.
  /// Paging stops once the excerpt and unread answer are known, without ever
  /// acknowledging a chat during a passive refresh.
  Future<({double? time, String preview, bool unread})>
  _recentMessageObservation(
    ProfileWorkspaceData resource,
    String id,
    int generation, {
    bool checkUnread = false,
    Object? lastRead,
    double? minTimestamp,
  }) async {
    // Recents skips tool outputs completely; request the smallest valid server
    // preview so tool-heavy chats transfer kilobytes instead of megabytes.
    const recentsToolPreviewChars = 1;
    // Cap backward cursor paging to 2 pages of 20 messages (max 41 messages
    // total) so long tool-calling tails never download megabytes of assistant
    // tool_calls/reasoning payloads just to find a preview excerpt.
    const maxCursorPages = 2;
    var page = await resource.gateway.history(
      id,
      limit: 1,
      inlineImages: false,
      toolPreviewChars: recentsToolPreviewChars,
    );
    final time = _latestMessageTime(page.rows);
    if (time == null || (minTimestamp != null && time < minTimestamp)) {
      return (time: time, preview: '', unread: false);
    }
    var preview = recentChatMessagePreview(page.rows);
    final watermark = lastRead is num && lastRead.isFinite ? lastRead : null;
    // Stock zero is an explicit unread choice, independent of local progress.
    final localRead = _recentLocalReadThrough(
      resource.scope,
      id,
      checkUnread: checkUnread,
      lastRead: watermark,
    );
    bool? unread = checkUnread || watermark != null || localRead != null
        ? _recentUnreadAnswer(page.rows, watermark, readThrough: localRead)
        : false;
    var cursorPages = 0;
    while ((preview == null || unread == null) &&
        page.nextCursor != null &&
        cursorPages < maxCursorPages &&
        !_closed &&
        generation == _recentsGeneration) {
      cursorPages++;
      page = await resource.gateway.history(
        id,
        beforeCursor: page.nextCursor,
        limit: 20,
        inlineImages: false,
        toolPreviewChars: recentsToolPreviewChars,
      );
      preview ??= recentChatMessagePreview(page.rows);
      unread ??= _recentUnreadAnswer(
        page.rows,
        watermark,
        readThrough: localRead,
      );
    }
    return (
      time: time,
      preview: sanitizeRemoteReportPreview(preview ?? ''),
      unread: unread ?? false,
    );
  }

  /// Recency is independent of live status: completed and idle chats stay here.
  /// Technical sessions stay hidden regardless of the chat browser preference.
  List<ProfileRecentChat> recentChats({DateTime? now}) {
    final cutoff =
        (now ?? DateTime.now()).millisecondsSinceEpoch / 1000 - 86400;
    final items = <ProfileSessionKey, ProfileRecentChat>{};
    for (final item in [
      ..._savedRecents,
      for (final resource in _resources.values)
        for (final chat in resource._chats.values)
          if (_recentReadingSummary(chat.reading.messages) case (
            time: final time?,
            preview: final preview,
          ))
            ProfileRecentChat(
              key: chat._key,
              title: chat._title,
              source: chat._source,
              clientName:
                  chat._clientName ??
                  resource._clientNames[chat._key.sessionId],
              lastActive: time,
              messagePreview: preview,
              parentSessionId: chat._parentSessionId,
            ),
    ]) {
      if (!SessionVisibility.chats.includes(item.source) ||
          item.lastActive < cutoff ||
          (_resources[item.key.workspace]?.blocksSession(item.key.sessionId) ??
              false)) {
        continue;
      }
      final previous = items[item.key];
      if (previous == null || item.lastActive > previous.lastActive) {
        items[item.key] = item;
      }
    }
    for (final live in liveActivity) {
      if (!SessionVisibility.chats.includes(live.source)) continue;
      final key = ProfileSessionKey(live.workspace, live.sessionId);
      final previous = items[key];
      items[key] = ProfileRecentChat(
        key: key,
        title: live.title,
        source: live.source,
        clientName:
            previous?.clientName ??
            _resources[key.workspace]?._chats[key.sessionId]?._clientName ??
            _resources[key.workspace]?._clientNames[key.sessionId],
        lastActive: previous?.lastActive ?? _recentMessageTimes[key] ?? 0,
        activity: live,
        messagePreview:
            previous?.messagePreview ?? _recentMessagePreviews[key] ?? '',
        parentSessionId:
            previous?.parentSessionId ??
            _resources[key.workspace]?._chats[key.sessionId]?._parentSessionId,
      );
    }
    for (final MapEntry(key: key, value: inbox) in _recentInbox.entries) {
      if (_resources[key.workspace]?.blocksSession(key.sessionId) == true ||
          (!inbox.unread && !inbox.running && inbox.deliveredAt < cutoff)) {
        continue;
      }
      items[key] = ProfileRecentChat(
        key: key,
        title: inbox.title,
        source: items[key]?.source ?? 'cron',
        clientName: items[key]?.clientName,
        lastActive: inbox.deliveredAt,
        unread: inbox.unread,
        messagePreview: recentMessageExcerpt(inbox.preview),
        inbox: inbox,
        parentSessionId: items[key]?.parentSessionId,
      );
    }
    return [
      for (final item in items.values)
        ProfileRecentChat(
          key: item.key,
          title:
              item.inbox?.title ??
              _resources[item.key.workspace]
                  ?._chats[item.key.sessionId]
                  ?.title ??
              item.title,
          source: item.source,
          clientName:
              _resources[item.key.workspace]
                  ?._chats[item.key.sessionId]
                  ?._clientName ??
              _resources[item.key.workspace]?._clientNames[item
                  .key
                  .sessionId] ??
              item.clientName,
          lastActive: item.lastActive,
          activity: item.activity,
          unread: item.inbox?.unread ?? _recentChatUnread(item.key),
          project: _recentProject(item.key),
          messagePreview: item.messagePreview,
          inbox: item.inbox,
          parentSessionId:
              _resources[item.key.workspace]
                  ?._chats[item.key.sessionId]
                  ?._parentSessionId ??
              item.parentSessionId,
        ),
    ]..sort((a, b) => b.lastActive.compareTo(a.lastActive));
  }

  /// True when at least one profile's Inbox read failed in the latest refresh.
  bool get inboxReadIncomplete => _recentsProfileErrors.keys.any(
    (key) => key == 'recents' || key.startsWith('inbox:'),
  );

  /// Archives or unarchives an Inbox delivery session via stock session update.
  /// Works across any owned profile in the Inbox, not only the active profile.
  Future<void> archiveInboxItem(
    ProfileSessionKey key, {
    required bool archived,
  }) async {
    if (_closed) return;
    if (!owns(key)) {
      throw ArgumentError('Wrong connection settings or host');
    }
    final previous = _recentInbox[key];
    if (archived && previous != null && !previous.supportsArchive) {
      throw StateError('This Hermes server does not support Inbox archive.');
    }
    if (archived && previous?.running == true) {
      throw StateError('Wait for this routine run to finish before archiving.');
    }
    final resource = _resource(key.workspace.profileName);
    final chat = resource._chats[key.sessionId];
    if (archived && chat?.runtime.blocksTurnAdmission == true) {
      throw StateError('Wait for this chat to finish before archiving.');
    }
    await _retainWorkspaceOperation(() async {
      await resource.gateway.updateSession(
        key.sessionId,
        {'archived': archived},
        canDispatch: () => !_closed,
      );
      if (_closed) return;
      if (chat != null) chat._archived = archived;
      if (archived) {
        final removed = _recentInbox.remove(key);
        if (removed != null) {
          _archivedInboxCache[key] = removed;
          while (_archivedInboxCache.length > 16) {
            _archivedInboxCache.remove(_archivedInboxCache.keys.first);
          }
        }
        _inboxArchivedVersions[key] = ++_inboxReadVersion;
        _inboxReadVersions.remove(key);
        _changed();
      } else {
        _inboxArchivedVersions.remove(key);
        final restored = _archivedInboxCache.remove(key);
        if (restored != null) {
          _recentInbox[key] = restored;
        }
        _changed();
        unawaited(refreshRecents().catchError((_) {}));
      }
    });
  }

  /// Marks the given unread Inbox items read via stock `inbox.read` in bounded
  /// batches. Never fails silently: returns counts of marked and failed items.
  Future<({int marked, int failed})> markAllInboxRead(
    Iterable<ProfileSessionKey> keys,
  ) async {
    if (_closed) return (marked: 0, failed: 0);
    final targets = <ProfileSessionKey>[];
    final seen = <ProfileSessionKey>{};
    for (final key in keys) {
      if (!owns(key) || !seen.add(key)) continue;
      if (_recentInbox[key]?.unread == true) {
        targets.add(key);
      }
    }
    if (targets.isEmpty) return (marked: 0, failed: 0);
    var marked = 0;
    var failed = 0;
    var cursor = 0;
    Future<void> worker() async {
      while (!_closed && cursor < targets.length) {
        final key = targets[cursor++];
        if (_recentInbox[key]?.unread != true) continue;
        try {
          final resource = _resource(key.workspace.profileName);
          await resource.gateway.acknowledgeInbox(
            key.sessionId,
            canDispatch: () => !_closed && _recentInbox[key]?.unread == true,
          );
          if (_recentInbox[key] case final item? when !_closed) {
            _recentInbox[key] = (
              sessionId: item.sessionId,
              jobId: item.jobId,
              title: item.title,
              deliveredAt: item.deliveredAt,
              preview: item.preview,
              unread: false,
              running: item.running,
              failed: item.failed,
              supportsArchive: item.supportsArchive,
            );
            _inboxReadVersions[key] = ++_inboxReadVersion;
          }
          marked++;
        } catch (_) {
          failed++;
        }
      }
    }

    await Future.wait(
      List.generate(math.min(4, targets.length), (_) => worker()),
    );
    if (!_closed && marked > 0) _changed();
    return (marked: marked, failed: failed);
  }

  /// All observed Hermes Inbox routine deliveries across profiles, newest first,
  /// without the 24-hour read cutoff used by the mixed Recents view.
  List<ProfileRecentChat> inboxChats() {
    final result = <ProfileRecentChat>[];
    for (final MapEntry(key: key, value: inbox) in _recentInbox.entries) {
      if (_resources[key.workspace]?.blocksSession(key.sessionId) == true) {
        continue;
      }
      result.add(
        ProfileRecentChat(
          key: key,
          title: inbox.title,
          source: 'cron',
          lastActive: inbox.deliveredAt,
          unread: inbox.unread,
          project: _recentProject(key),
          messagePreview: recentMessageExcerpt(inbox.preview),
          inbox: inbox,
        ),
      );
    }
    return result..sort((a, b) => b.lastActive.compareTo(a.lastActive));
  }

  BrowserProject? _recentProject(ProfileSessionKey key) {
    final resource = _resources[key.workspace];
    final projectId =
        resource?._chats[key.sessionId]?._projectId ??
        resource?._projectMembership?[key.sessionId];
    final row = resource?._projects
        .where((p) => p['id'] == projectId)
        .firstOrNull;
    return row == null ? null : BrowserProject.fromWire(row);
  }

  RecentConversationSession recentConversationSession({
    required Iterable<RecentConversationEntry> entries,
    required WorkspaceRecentsCache recents,
    required ValueListenable<ChatNoticeActivity?> activity,
    ValueListenable<BotGroup?>? activeGroup,
    void Function(BotGroup)? onSelectGroup,
    VoidCallback? onClearGroup,
  }) => RecentConversationSession.fromRecents(
    entries: entries,
    source: _WorkspaceRecentConversationSource(
      this,
      recents,
      activeGroup: activeGroup,
      onSelectGroup: onSelectGroup,
      onClearGroup: onClearGroup,
    ),
    activity: activity,
  );

  RecentConversationSession directRecentConversationSession({
    required RecentConversationEntry entry,
    required WorkspaceRecentsCache recents,
    required ValueListenable<ChatNoticeActivity?> Function() activity,
    ValueListenable<BotGroup?>? activeGroup,
    void Function(BotGroup)? onSelectGroup,
    VoidCallback? onClearGroup,
  }) => RecentConversationSession.fromChat(
    chat: entry,
    source: _WorkspaceRecentConversationSource(
      this,
      recents,
      activeGroup: activeGroup,
      onSelectGroup: onSelectGroup,
      onClearGroup: onClearGroup,
    ),
    activity: activity,
  );

  Future<void> refreshRecents({bool preferFreshProjects = false}) {
    if (_recentsRefresh case final pending?) return pending;
    final completion = Completer<void>();
    // Install the shared operation before publishing Loading to observers.
    _recentsRefresh = completion.future;
    unawaited(() async {
      try {
        await _refreshRecents(preferFreshProjects: preferFreshProjects);
        completion.complete();
      } catch (error, stack) {
        completion.completeError(error, stack);
      } finally {
        _recentsRefresh = null;
      }
    }());
    return completion.future;
  }

  Future<void> _refreshRecents({bool preferFreshProjects = false}) async {
    final generation = ++_recentsGeneration;
    _recentsLoading = true;
    _changed();
    Future<void>? liveRefresh;
    try {
      final cachedProfiles = preferFreshProjects ? _freshDiscovery : null;
      final reusedDiscovery = cachedProfiles != null;
      var profiles = cachedProfiles ?? await _discoverProfiles();
      if (_closed || generation != _recentsGeneration) return;
      liveRefresh = refreshActivity(discovery: profiles);
      final cutoff = DateTime.now().millisecondsSinceEpoch / 1000 - 86400;
      final capturedInboxReadVersion = _inboxReadVersion;
      final deferredProjectProfiles = <String>[];
      final results = await Future.wait(
        profiles.profiles.map((profile) async {
          final resource = _resource(profile.name);
          var mayBeMissingProfile = false;
          unawaited(
            syncWingSessions(
              resource,
              isActive: () => !_closed && generation == _recentsGeneration,
            ),
          );
          final inbox = _readRecentsInbox(
            resource.scope,
            canRead: () => !_closed && generation == _recentsGeneration,
            onError: (error) {
              if (_mayBeMissingProfileError(error)) {
                mayBeMissingProfile = true;
              }
            },
          );
          final deferProjects =
              preferFreshProjects &&
              (resource._hasPersistedProjects || resource._projects.isNotEmpty);
          Future<void>? projectsFuture;
          if (deferProjects) {
            deferredProjectProfiles.add(profile.name);
          } else {
            projectsFuture =
                browserProjects(
                      profile.name,
                      sessionLimit: ProfileGateway.projectSessionScanLimit,
                      canRead: () =>
                          !_closed && generation == _recentsGeneration,
                      preferFresh: preferFreshProjects,
                    )
                    .then((projects) {
                      if (!_closed && generation == _recentsGeneration) {
                        resource._projects = _readonlyWorkspaceRows(projects);
                        resource._hasPersistedProjects = true;
                      }
                    })
                    .catchError((Object _, StackTrace _) {
                      // Project context is optional; keep independently readable chats.
                    });
          }
          final items = <ProfileSessionKey, ProfileRecentChat>{};
          final rows = <ProfileSessionKey, Map<String, dynamic>>{};
          void recordRecentRow(
            ProfileSessionKey key,
            Map<String, dynamic> row, {
            required double time,
            required String preview,
            required bool unread,
          }) {
            rows[key] = {...row, 'unread': unread};
            _recentMessageTimes[key] = time;
            _recentMessagePreviews[key] = preview;
            final title = row['title'] as String?;
            final rowClientName = parseSessionClientName(row);
            if (rowClientName != null) {
              resource._recordClientName(key.sessionId, rowClientName);
            }
            items[key] = ProfileRecentChat(
              key: key,
              title: title == null || title.trim().isEmpty
                  ? 'Chat'
                  : title.trim(),
              source: row['source'] as String?,
              clientName:
                  rowClientName ?? resource._clientNames[key.sessionId],
              lastActive: time,
              messagePreview: preview,
              parentSessionId: _serverParent(
                row['parent_session_id'],
                key.sessionId,
              ),
            );
          }

          final checkedSessions = <String>{};
          final listedSessions = <String>{};
          String? profileError;
          try {
            int? offset = 0;
            while (offset != null) {
              final page = await resource.gateway.sessions(
                offset: offset,
                limit: 100,
                includeArchived: true,
              );
              if (_closed || generation != _recentsGeneration) break;
              if (offset == 0) {
                _recordNotificationSessionBaseline(resource.scope, page);
              }
              var hasRecent = false;
              var unpinnedDescending = true;
              num? lastUnpinnedTime;
              final candidates = <Map<String, dynamic>>[];
              for (final row in page.rows) {
                final rowId = row['id'];
                if (rowId is String) listedSessions.add(rowId);
                final time = row['last_active'];
                if (time is! num || !time.isFinite) continue;
                if (row['pinned'] != true) {
                  if (lastUnpinnedTime != null && time > lastUnpinnedTime) {
                    unpinnedDescending = false;
                  }
                  lastUnpinnedTime = time;
                }
                if (time < cutoff) continue;
                hasRecent = true;
                if (!SessionVisibility.chats.includes(
                  row['source'] as String?,
                )) {
                  continue;
                }
                if (checkedSessions.add(row['id'] as String)) {
                  candidates.add(row);
                }
              }
              // Session activity includes heartbeats and creation. Check actual
              // message timestamps with bounded, read-only history requests.
              if (candidates.isNotEmpty) {
                final messages =
                    <
                      ({
                        Map<String, dynamic> row,
                        double? time,
                        String preview,
                        bool unread,
                      })
                    >[];
                var cursor = 0;
                Future<void> candidateWorker() async {
                  while (!_closed &&
                      generation == _recentsGeneration &&
                      cursor < candidates.length) {
                    final row = candidates[cursor++];
                    final cached = _cachedRecentObservation(resource, row);
                    final message =
                        cached ??
                        await _recentMessageObservation(
                          resource,
                          row['id'] as String,
                          generation,
                          checkUnread: row['unread'] == true,
                          lastRead: row['last_read_at'],
                          minTimestamp: cutoff,
                        );
                    if (cached == null &&
                        !_closed &&
                        generation == _recentsGeneration) {
                      _recordRecentObservation(resource, row, message);
                    }
                    messages.add((
                      row: row,
                      time: message.time,
                      preview: message.preview,
                      unread: message.unread,
                    ));
                  }
                }

                await Future.wait(
                  List.generate(
                    math.min(8, candidates.length),
                    (_) => candidateWorker(),
                  ),
                );
                if (_closed || generation != _recentsGeneration) {
                  if (projectsFuture != null) await projectsFuture;
                  return (
                    profile: profile.name,
                    items: <ProfileRecentChat>[],
                    rows: <ProfileSessionKey, Map<String, dynamic>>{},
                    error: null as String?,
                    inbox: await inbox,
                    mayBeMissingProfile: mayBeMissingProfile,
                  );
                }
                for (final result in messages) {
                  final time = result.time;
                  if (time == null || time < cutoff) continue;
                  final row = result.row;
                  final key = ProfileSessionKey(
                    resource.scope,
                    row['id'] as String,
                  );
                  recordRecentRow(
                    key,
                    row,
                    time: time,
                    preview: result.preview,
                    unread: result.unread,
                  );
                }
              }
              final reachedCutoff =
                  unpinnedDescending &&
                  lastUnpinnedTime != null &&
                  lastUnpinnedTime < cutoff;
              offset = hasRecent && !reachedCutoff ? page.nextOffset : null;
            }
            // Stock session lists omit hidden canonical Bot Chats. Their
            // retained transcript is not a read receipt: fetch the exact owner
            // and compare its watermark with current saved message freshness.
            final unlisted = resource._chats.values
                .where(
                  (chat) =>
                      SessionVisibility.chats.includes(chat.source) &&
                      !resource.blocksSession(chat.key.sessionId) &&
                      !checkedSessions.contains(chat.key.sessionId) &&
                      !listedSessions.contains(chat.key.sessionId),
                )
                .map((chat) => chat.key)
                .toList();
            for (var start = 0; start < unlisted.length; start += 4) {
              final observations = await Future.wait(
                unlisted.skip(start).take(4).map((key) async {
                  final row = await resource.gateway.sessionMetadata(
                    key.sessionId,
                  );
                  if (row == null) return null;
                  final activityTime =
                      row['last_active'] ?? row['last_activity_at'];
                  if (activityTime is num &&
                      activityTime.isFinite &&
                      activityTime < cutoff) {
                    return null;
                  }
                  final message = await _recentMessageObservation(
                    resource,
                    key.sessionId,
                    generation,
                    checkUnread: true,
                    lastRead: row['last_read_at'],
                    minTimestamp: cutoff,
                  );
                  return (
                    key: key,
                    row: row,
                    time: message.time,
                    preview: message.preview,
                    unread: message.unread,
                  );
                }),
              );
              if (_closed || generation != _recentsGeneration) break;
              for (final observation in observations) {
                if (observation == null) continue;
                final time = observation.time;
                if (time == null || time < cutoff) continue;
                final row = observation.row;
                if (!SessionVisibility.chats.includes(
                  row['source'] as String?,
                )) {
                  continue;
                }
                recordRecentRow(
                  observation.key,
                  row,
                  time: time,
                  preview: observation.preview,
                  unread: observation.unread,
                );
              }
            }
          } catch (error) {
            if (_mayBeMissingProfileError(error)) {
              mayBeMissingProfile = true;
            }
            profileError = 'Recent chats unavailable for ${profile.label}.';
          }
          if (projectsFuture != null) await projectsFuture;
          return (
            profile: profile.name,
            items: items.values.toList(),
            rows: rows,
            error: profileError,
            inbox: await inbox,
            mayBeMissingProfile: mayBeMissingProfile,
          );
        }),
      );
      if (_closed || generation != _recentsGeneration) return;
      if (reusedDiscovery &&
          results.any((result) => result.mayBeMissingProfile)) {
        try {
          final fresh = await _discoverProfiles();
          if (_closed || generation != _recentsGeneration) return;
          final currentNames = fresh.profiles.map((p) => p.name).toSet();
          final staleFailure = results.any(
            (result) =>
                result.mayBeMissingProfile &&
                !currentNames.contains(result.profile),
          );
          if (staleFailure) {
            profiles = fresh;
            await liveRefresh;
            if (_closed || generation != _recentsGeneration) return;
            liveRefresh = refreshActivity(discovery: fresh);
          }
        } catch (_) {
          // Keep the observed profile errors when re-discovery fails.
        }
      }
      final activeResults = [
        for (final result in results)
          if (profiles.named(result.profile) != null) result,
      ];
      final activeDeferredProjectProfiles = [
        for (final profileName in deferredProjectProfiles)
          if (profiles.named(profileName) != null) profileName,
      ];
      if (!_closed &&
          generation == _recentsGeneration &&
          activeDeferredProjectProfiles.isNotEmpty) {
        unawaited(
          _refreshDeferredRecentsProjects(
            activeDeferredProjectProfiles,
            generation,
          ),
        );
      }
      if (_closed || generation != _recentsGeneration) return;
      final previousRows = Map.of(_recentSessionRows);
      final previousChats = _savedRecents;
      _recentSessionRows.clear();
      final retained = <ProfileSessionKey, ProfileRecentChat>{};
      for (final result in activeResults) {
        if (result.error != null) {
          for (final chat in previousChats) {
            if (chat.key.workspace.profileName != result.profile) continue;
            retained[chat.key] = chat;
            if (previousRows[chat.key] case final row?) {
              _recentSessionRows[chat.key] = row;
            }
          }
        }
        for (final chat in result.items) {
          retained[chat.key] = chat;
        }
        _recentSessionRows.addAll(result.rows);
      }
      _savedRecents = List.unmodifiable(retained.values);
      _recentInbox.removeWhere(
        (key, _) => profiles.named(key.workspace.profileName) == null,
      );
      for (final result in activeResults) {
        final inbox = result.inbox;
        if (inbox == null) continue;
        final scope = _resource(result.profile).scope;
        final items = {
          for (final item in inbox)
            ProfileSessionKey(scope, item.sessionId): item,
        };
        _recentInbox.removeWhere(
          (key, _) => key.workspace == scope && !items.containsKey(key),
        );
        for (final MapEntry(key: key, value: item) in items.entries) {
          // The listing may predate a read or archive confirmed during refresh.
          if ((_inboxArchivedVersions[key] ?? 0) > capturedInboxReadVersion) {
            continue;
          }
          if ((_inboxReadVersions[key] ?? 0) > capturedInboxReadVersion) {
            continue;
          }
          _recentInbox[key] = item;
          final chat = _resources[scope]?._chats[key.sessionId];
          if (chat != null && chat._inboxReading) {
            chat._inboxRunActive = item.running;
          }
        }
        _inboxArchivedVersions.removeWhere(
          (key, version) =>
              key.workspace == scope &&
              version <= capturedInboxReadVersion &&
              !items.containsKey(key),
        );
        _observeInboxNotifications(scope, inbox);
      }
      _inboxReadVersions.removeWhere(
        (key, _) => !_recentInbox.containsKey(key),
      );
      _recentsProfileErrors = {
        for (final result in activeResults) ...{
          if (result.error != null) result.profile: result.error!,
          if (result.inbox == null)
            'inbox:${result.profile}':
                'Hermes Inbox unavailable for ${result.profile}.',
        },
      };
      _recentsAvailableProfiles = activeResults
          .where((result) => result.error == null)
          .length;
    } catch (_) {
      if (_closed || generation != _recentsGeneration) return;
      _recentsProfileErrors = {'recents': 'Recent chats could not be loaded.'};
      _recentsAvailableProfiles = 0;
    } finally {
      if (liveRefresh != null) await liveRefresh;
      if (!_closed && generation == _recentsGeneration) {
        final missingLive = [
          for (final live in liveActivity)
            if (SessionVisibility.chats.includes(live.source) &&
                !_recentMessageTimes.containsKey(
                  ProfileSessionKey(live.workspace, live.sessionId),
                ))
              live,
        ];
        if (missingLive.isNotEmpty) {
          final liveMessages = await Future.wait(
            missingLive.map((live) async {
              final key = ProfileSessionKey(live.workspace, live.sessionId);
              try {
                final message = await _recentMessageObservation(
                  _resource(live.workspace.profileName),
                  live.sessionId,
                  generation,
                );
                return (key: key, message: message);
              } catch (_) {
                /* Unknown message age stays unknown, never a runtime age. */
                return null;
              }
            }),
          );
          if (!_closed && generation == _recentsGeneration) {
            for (final entry in liveMessages) {
              if (entry == null) continue;
              final time = entry.message.time;
              if (time != null) {
                _recentMessageTimes[entry.key] = time;
                _recentMessagePreviews[entry.key] = entry.message.preview;
              }
            }
          }
        }
      }
      if (!_closed && generation == _recentsGeneration) {
        _persistRecentsObservationCache();
        _recentsLoaded = true;
        _recentsLoading = false;
        _changed();
      }
    }
  }

  Future<void> _refreshDeferredRecentsProjects(
    List<String> profileNames,
    int generation,
  ) async {
    // Refresh persisted project trees one profile at a time after Recents has
    // settled so heavy projects.tree scans never starve Recents or chat opens.
    for (final profileName in profileNames) {
      if (_closed ||
          generation != _recentsGeneration ||
          _notificationTarget != null) {
        return;
      }
      final resource = _resource(profileName);
      final freshAt = resource._projectTreeFreshAt;
      if (freshAt != null &&
          DateTime.now().difference(freshAt) < const Duration(seconds: 60)) {
        continue;
      }
      try {
        final projects = await browserProjects(
          profileName,
          sessionLimit: ProfileGateway.projectSessionScanLimit,
          canRead: () => !_closed && generation == _recentsGeneration,
          preferFresh: true,
        );
        if (_closed || generation != _recentsGeneration) return;
        resource._projects = _readonlyWorkspaceRows(projects);
        resource._hasPersistedProjects = true;
        unawaited(_saveReadingSnapshot());
        _changed();
      } catch (_) {
        // Keep persisted projects on transient background failure.
      }
    }
  }

  static bool _mayBeMissingProfileError(Object error) =>
      (error is DashboardHttpException && error.statusCode == 404) ||
      (error is JsonRpcError && error.code == 4001);

  Future<List<ProfileInboxItem>?> _readRecentsInbox(
    WorkspaceScope scope, {
    required bool Function() canRead,
    void Function(Object error)? onError,
  }) async {
    final reader = _readOnlyFactory(scope);
    try {
      await reader.connect();
      return canRead() ? await reader.inbox() : null;
    } catch (error) {
      onError?.call(error);
      return null;
    } finally {
      reader.close();
    }
  }

  Map<String, String> get activityProfileErrors =>
      Map.unmodifiable({..._activityProfileErrors, ..._detachedWorkErrors});
  bool get switching => _pendingProfile != null;
  String get _journalKey => 'profile_pending_v2_$connectionIdentity';

  bool owns(ProfileSessionKey key) =>
      key.workspace.connectionId == connection.id &&
      key.workspace.connectionIdentity == connectionIdentity;

  /// Forward observations from readers owned by this live connection.
  void reportOperationalError(OperationalErrorObservation observation) {
    if (_closed || observation.connectionIdentity != connectionIdentity) return;
    _onOperationalError?.call(observation);
  }

  Future<ComposerSavedWork?> savedDraft(ProfileSessionKey key) async {
    if (!owns(key)) {
      throw ArgumentError('Wrong connection settings or host');
    }
    if (_deletedDrafts.blocks(key.workspace.profileName, key.sessionId)) {
      return Future.value(null);
    }
    final value = await _drafts.read(
      profileName: key.workspace.profileName,
      sessionId: key.sessionId,
    );
    return value == null ? null : ComposerSession.savedObservation(value);
  }

  int get savedDraftRevision => _drafts.revision;

  List<ComposerDraftSummary> savedDrafts(WorkspaceScope owner) {
    if (!owns(ProfileSessionKey(owner, 'draft'))) {
      throw ArgumentError('Wrong connection settings or host');
    }
    return _drafts
        .summaries(profileName: owner.profileName)
        .where(
          (draft) => !_deletedDrafts.blocks(owner.profileName, draft.sessionId),
        )
        .toList();
  }

  Future<void> openSavedDraft(WorkspaceScope owner, String sessionId) async {
    final key = ProfileSessionKey(owner, sessionId);
    if (!owns(key)) {
      throw ArgumentError('Wrong connection settings or host');
    }
    if (sessionId.isEmpty || switching || _current?.scope != owner) {
      throw StateError('Profile changed. Open the draft again.');
    }
    if (_openingSavedDraft) {
      throw StateError('Wait for the saved draft to open.');
    }
    _openingSavedDraft = true;
    try {
      if (await savedDraft(key) == null) {
        throw StateError('The saved draft is no longer available.');
      }
      if (_closed || switching || _current?.scope != owner) {
        throw StateError('Profile changed. Open the draft again.');
      }
      try {
        final opened = await openSession(key);
        if (opened == null) {
          throw StateError('The saved draft could not be opened.');
        }
        return;
      } on JsonRpcError catch (error) {
        if (!_isMissingSessionResume(error)) rethrow;
      }
      if (_closed || switching || _current?.scope != owner) {
        throw StateError('Profile changed. Open the draft again.');
      }
      if (await savedDraft(key) == null) {
        throw StateError('The saved draft is no longer available.');
      }
      final destination = await createChat(
        owner: owner,
        canDispatch: () => !_closed && !switching && current?.scope == owner,
      );
      await recoverDraft(key, destination);
    } finally {
      _openingSavedDraft = false;
      _scheduleRetention();
    }
  }

  Future<void> discardSavedDraft(
    WorkspaceScope owner,
    ComposerDraftSummary draft,
  ) async {
    final key = ProfileSessionKey(owner, draft.sessionId);
    if (!owns(key)) throw ArgumentError('Wrong connection settings or host');
    if (_openingSavedDraft) {
      throw StateError('Wait for the saved draft action to finish.');
    }
    if (_deletedDrafts.blocks(owner.profileName, draft.sessionId)) {
      throw StateError('Chat deletion is pending. Local work is kept.');
    }
    final chat = _resources[owner]?._chats[draft.sessionId];
    void checkAvailable() {
      if (_closed || switching || _current?.scope != owner) {
        throw StateError('Profile changed. Open the draft actions again.');
      }
      if (chat != null &&
          (chat.runtime.blocksTurnAdmission ||
              chat == _current?.chat ||
              chat.composer.observation.saving ||
              chat.composer.observation.draining ||
              chat.composer.observation.preparing ||
              chat._replacingExpiredRuntime ||
              chat.composer.observation.sending)) {
        throw StateError('This draft is in use. Close the chat and try again.');
      }
    }

    checkAvailable();
    _openingSavedDraft = true;
    try {
      await chat?.composer.admittedWrites;
      checkAvailable();
      final currentDraft = _drafts
          .summaries(profileName: owner.profileName)
          .where((value) => value.sessionId == draft.sessionId)
          .firstOrNull;
      if (currentDraft == null) return;
      if (currentDraft != draft) {
        throw StateError(
          'The draft changed. Open its actions again to review it.',
        );
      }
      if (chat == null) {
        await _clearStoredDraft(owner, draft.sessionId);
      } else {
        await chat.composer.discard();
      }
      _changed();
    } finally {
      _openingSavedDraft = false;
      _scheduleRetention();
    }
  }

  void _changed({ProfileSessionKey? browserChat, bool saveReading = true}) {
    if (_closed) return;
    _syncProcessWatch();
    _pruneDepartedConnectionOAuthRelays();
    _publishDeletedDraftCleanupPresentation();
    if (_closed) return;
    // Every general update already exposes the latest ingested text. Cancel
    // deferred presentation, including other chats' browser row invalidations.
    if (_pendingStreamChats.any((key) => key != browserChat)) {
      browserChat = null;
    }
    _streamPresentationTimer?.cancel();
    _streamPresentationTimer = null;
    _pendingStreamChats.clear();
    for (final route in _visibleRoutes) {
      if (_mountedRoutes.containsKey(route)) {
        _mountedRoutes[route] = _current?.chat?._key;
      }
    }
    _scheduleRetention();
    if (saveReading) _readingSnapshotDirty = true;
    // Later stream presentation can flush a recent durable change, but never
    // makes unchanged history dirty or needs its own persistence timer.
    if (_readingSnapshotDirty &&
        (_lastSnapshot == null ||
            DateTime.now().difference(_lastSnapshot!).inSeconds >= 1)) {
      unawaited(_saveReadingSnapshot());
    }
    for (final chat in notificationChats) {
      if (!chat._notificationTargetRestored) {
        chat._notificationTargetRestored = true;
        chat.reading.restoreNotificationReadTarget(
          notificationResultFor?.call(chat._key),
        );
      }
      _publishNotificationInputs(chat);
    }
    _browserChanges.value = (
      revision: _browserChanges.value.revision + 1,
      chat: browserChat,
    );
    notifyListeners();
  }

  // Presence, delivery and group cursors do not change saved reading history.
  // Keep publishing these observations, including failures and settlement.
  void _monitoringChanged() => _changed(saveReading: false);

  void _streamChanged(ProfileChat chat, {required bool immediate}) {
    if (immediate || _streamPresentationTimer == null) {
      // Live text and reasoning are not part of the reading cache. Saving the
      // unchanged history here repeats preparation throughout a long response.
      _changed(browserChat: chat._key, saveReading: false);
      _startStreamPresentationWindow();
    } else {
      _pendingStreamChats.add(chat._key);
    }
  }

  void _startStreamPresentationWindow() {
    if (_closed) return;
    // Growing Markdown reparses and lays out its entire live body. Ingest every
    // chunk immediately, but bound those presentation updates to ten per second.
    _streamPresentationTimer = Timer(const Duration(milliseconds: 100), () {
      _streamPresentationTimer = null;
      if (_closed || _pendingStreamChats.isEmpty) return;
      final chat = _pendingStreamChats.length == 1
          ? _pendingStreamChats.single
          : null;
      _changed(browserChat: chat, saveReading: false);
      _startStreamPresentationWindow();
    });
  }

  List<Map<String, dynamic>> _snapshotRecords(Object? value) => value is List
      ? value
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
      : [];

  void _restoreReadingSnapshot() {
    final snapshot = _snapshots.read();
    for (final saved in _snapshotRecords(snapshot['profiles'])) {
      final name = saved['name'];
      if (name is! String) continue;
      final resource = _resource(name).._offlineSnapshot = true;
      resource._archivedOnly = saved['archived'] == true;
      final savedClientNames = saved['client_names'];
      if (savedClientNames is Map) {
        for (final entry in savedClientNames.entries) {
          final sessionId = entry.key;
          final clientName = entry.value;
          if (sessionId is String &&
              clientName is String &&
              clientName.trim().isNotEmpty &&
              !resource.blocksSession(sessionId)) {
            resource._recordClientName(sessionId, clientName);
          }
        }
      }
      resource._sessions = _readonlyWorkspaceRows(
        _enrichClientNames(
          resource,
          _snapshotRecords(saved['sessions'])
              .where(
                (row) =>
                    row['id'] is String &&
                    !resource.blocksSession(row['id'] as String),
              )
              .toList(),
        ),
      );
      resource._projects = _readonlyWorkspaceRows(
        _snapshotRecords(saved['projects']),
      );
      resource._hasPersistedProjects = saved.containsKey('projects');
      for (final row in _snapshotRecords(saved['chats'])) {
        final id = row['id'];
        if (id is! String || resource.blocksSession(id)) continue;
        final chatClientName =
            parseSessionClientName(row) ?? resource._clientNames[id];
        if (chatClientName != null) {
          resource._recordClientName(id, chatClientName);
        }
        resource._chats[id] =
            _createChatRecord(
                key: ProfileSessionKey(resource.scope, id),
                runtimeId: id,
                title: row['title'] is String ? row['title'] as String : 'Chat',
                source: row['source'] is String ? row['source'] as String : '',
                clientName: chatClientName,
                projectId: row['project'] is String
                    ? row['project'] as String
                    : null,
              )
              .._runtime.installOfflineReading()
              .._archived = row['archived'] == true
              ..reading.installSnapshot(
                TranscriptReadingSnapshot(
                  messages: _snapshotRecords(row['messages']),
                  historySessionId: row['history_session'] is String
                      ? row['history_session'] as String
                      : null,
                ),
              );
        final chat = resource._chats[id]!;
        for (final message in chat.reading.messages.where(
          isLocalReviewMessage,
        )) {
          final text = reviewMessageText(message);
          if (text == null) continue;
          final notice = GatewayNotice.fromGatewayEvent('review.summary', {
            'text': text,
          });
          final identity = message['_review_notice'] as String;
          if (notice != null &&
              !chat._reviewNotices.any(
                (existing) => existing.identity == identity,
              )) {
            chat._reviewNotices.add((notice: notice, identity: identity));
          }
        }
      }
      if (snapshot['selected'] == name) _current = resource;
    }
  }

  Future<void> _saveReadingSnapshot() async {
    _readingSnapshotDirty = false;
    _lastSnapshot = DateTime.now();
    try {
      for (final resource in _resources.values.toList()) {
        for (final chat in resource._chats.values.toList()) {
          final key = chat._key;
          if (resource.blocksSession(key.sessionId)) continue;
          final revision = chat.reading.toolDurationRevision;
          final saved = (key, revision);
          if (_savedToolDurationRevisions[chat] == saved) continue;
          await _snapshots.writeToolDurations(
            resource.scope.profileName,
            key.sessionId,
            chat.reading.captureToolDurations(),
          );
          _savedToolDurationRevisions[chat] = saved;
        }
      }
      await _snapshots.write({
        'selected': _current?.scope.profileName,
        'profiles': [
          for (final resource
              in _resources.values
                  .where(
                    (r) =>
                        r.loaded ||
                        r.offlineSnapshot ||
                        r._chats.isNotEmpty ||
                        r._projects.isNotEmpty ||
                        r._hasPersistedProjects,
                  )
                  .take(12))
            {
              'name': resource.scope.profileName,
              'archived': resource._archivedOnly,
              'sessions': resource._sessions.take(200).toList(),
              'projects': resource._projects.take(100).toList(),
              if (resource._clientNames.isNotEmpty)
                'client_names': Map<String, String>.from(resource._clientNames),
              'chats': [
                for (final chat
                    in (resource._chats.values.toList()..sort(
                          (a, b) => b.lastActive.compareTo(a.lastActive),
                        ))
                        .take(10))
                  {
                    'id': chat._key.sessionId,
                    'title': chat._title,
                    'history_session': chat.reading.historySessionId,
                    'source': chat._source,
                    if (chat._clientName != null)
                      'client_name': chat._clientName,
                    'project': chat._projectId,
                    'archived': chat._archived,
                    'messages': chat.reading.captureSnapshot().messages,
                  },
              ],
            },
        ],
      });
    } catch (_) {
      /* Reading snapshots must never block the live workspace. */
      if (!_closed) _readingSnapshotDirty = true;
    }
  }

  /// Establish the destination synchronously, before any network operation.
  Future<void> openNotification(
    ProfileSessionKey key, {
    String? title,
    bool Function()? isCurrent,
    bool inboxReading = false,
  }) {
    if (!owns(key)) throw ArgumentError('Wrong connection settings or host');
    cancelNotificationOpen();
    _notificationTarget = key;
    _notificationIsCurrent = isCurrent;
    _notificationAttempts = 0;
    final resource = _resource(key.workspace.profileName);
    // A chat destination supersedes older profile-list publication immediately.
    // Its connection and history load are owned by this opening, not the browser.
    ++_generation;
    _cancelOlderLoads();
    if (_current != null) _invalidateSessionLoad(_current!);
    if (_current != resource) _invalidateSessionLoad(resource);
    _pendingProfile = null;
    final row = resource._sessions
        .where((r) => r['id'] == key.sessionId)
        .firstOrNull;
    final chat = resource._chats.putIfAbsent(
      key.sessionId,
      () => _createChatRecord(
        key: key,
        runtimeId: key.sessionId,
        title: title ?? row?['title'] as String? ?? 'Chat',
        clientName:
            (row == null ? null : parseSessionClientName(row)) ??
            resource._clientNames[key.sessionId],
      ).._runtime.installOfflineReading(),
    );
    if (title != null) chat._title = title;
    chat._inboxReading = inboxReading;
    chat._inboxRunActive =
        inboxReading && (_recentInbox[key]?.running ?? false);
    chat._runtime.beginOpening();
    if (_notificationNeedsConnectionIndicator(key)) {
      connectionStatus.beginRecovery('notification');
    }
    _changed();
    return _retryNotification();
  }

  bool _notificationNeedsConnectionIndicator(ProfileSessionKey key) =>
      !_initialized ||
      !connectionStatus.liveAvailable(key.workspace.profileName) ||
      connectionStatus.hasFailedRecovery('notification');

  Future<void> _resumeNotification() {
    if (_notificationResume case final pending?) return pending;
    final generation = _notificationGeneration;
    // Keep the connection status recovering while an older opening settles and
    // the fresh attempt starts. Concurrent resumes share this recovery.
    final target = _notificationTarget;
    if (target != null && _notificationNeedsConnectionIndicator(target)) {
      connectionStatus.beginRecovery('notification-resume');
    }
    return _notificationResume = _resumeNotificationAfterOpening(generation)
        .whenComplete(() {
          if (generation == _notificationGeneration) {
            _notificationResume = null;
            connectionStatus.endRecovery('notification-resume');
          }
        });
  }

  Future<void> _resumeNotificationAfterOpening(int generation) async {
    await _notificationOpening;
    if (_closed ||
        generation != _notificationGeneration ||
        _notificationTarget == null) {
      return;
    }
    _notificationAttempts = 0;
    notificationChat?._runtime.beginOpening();
    await _retryNotification();
  }

  Future<void> _retryNotification() {
    if (_notificationOpening != null) return _notificationOpening!;
    _notificationRetry?.cancel();
    _notificationRetry = null;
    final generation = _notificationGeneration;
    return _notificationOpening = _openNotificationAttempt(generation)
        .whenComplete(() {
          if (generation == _notificationGeneration) {
            _notificationOpening = null;
          }
        });
  }

  Future<void> _openNotificationAttempt(int generation) async {
    final key = _notificationTarget;
    bool valid() =>
        !_closed &&
        generation == _notificationGeneration &&
        key == _notificationTarget &&
        (_notificationIsCurrent?.call() ?? true);
    if (key == null || !valid()) {
      if (!_closed && generation == _notificationGeneration) {
        _retireNotificationOpen();
        _changed();
      }
      return;
    }
    final chat = notificationChat!;
    final inboxReading = chat._inboxReading;
    var settled = false;
    if (_notificationNeedsConnectionIndicator(key)) {
      connectionStatus.beginRecovery('notification');
    }
    try {
      await _restoreDraft(chat);
      if (!valid()) return;
      if (!_initialized) await initialize();
      if (!valid()) return;
      if (!_initialized) {
        throw _initializationFailure ?? TimeoutException('Connecting');
      }
      await _resource(key.workspace.profileName).gateway.connect();
      if (!valid()) return;
      final opened = await _openSession(
        key,
        inboxReading: inboxReading,
        propagateHistoryFailure: true,
        isCurrentRequest: valid,
      );
      if (!valid()) return;
      if (opened == null) {
        throw _initializationFailure ?? TimeoutException('Connecting');
      }
      if (!chat.readingInboxResult) chat._runtime.recovered();
      _resource(key.workspace.profileName)._offlineSnapshot = false;
      final row = _resource(
        key.workspace.profileName,
      ).sessions.where((row) => row['id'] == key.sessionId).firstOrNull;
      if (row?['title'] is String) chat._title = row!['title'] as String;
      _notificationTarget = null;
      settled = true;
      connectionStatus.endRecovery('notification');
      // Clearing the target makes valid() false, so the finally block cannot
      // publish this transition. Notify now to release the composer immediately.
      _changed();
      await _drainQueuedPrompts(chat);
    } catch (failure) {
      if (!valid()) return;
      if (isTemporaryWorkspaceFailure(failure)) {
        _error = null;
        // Keep recovering a waking network without requiring another tap.
        // Never replay a submitted prompt.
        final delay = _recoveryDelay(_notificationAttempts);
        _notificationAttempts++;
        settled = true;
        connectionStatus.waitForRecovery('notification');
        _notificationRetry = Timer(delay, () {
          if (valid()) {
            unawaited(_retryNotification());
          } else if (!_closed && generation == _notificationGeneration) {
            _retireNotificationOpen();
            _changed();
          }
        });
      } else {
        _error = null;
        if (isConversationAttachmentRefused(failure)) {
          chat._attachmentRefused = true;
        }
        chat._runtime.finishOpening(
          error: _isMissingSessionFailure(failure)
              ? 'This conversation is no longer available.'
              : conversationOpeningFailureMessage(failure),
        );
        settled = true;
        connectionStatus.failRecovery(
          'notification',
          chat.runtime.openingError!,
        );
      }
    } finally {
      if (!settled && !_closed && generation == _notificationGeneration) {
        _retireNotificationOpen();
        _changed();
      } else if (valid()) {
        _changed();
      }
    }
  }

  bool _isMissingSessionFailure(Object failure) =>
      failure is JsonRpcError && _isMissingSessionResume(failure) ||
      failure is DashboardHttpException && failure.statusCode == 404;

  void cancelNotificationOpen() {
    _retireNotificationOpen();
    _navigationGeneration++;
  }

  void _retireNotificationOpen() {
    notificationChat?._runtime.cancelOpening();
    _notificationTarget = null;
    _notificationGeneration++;
    _notificationRetry?.cancel();
    _notificationOpening = null;
    _notificationResume = null;
    connectionStatus.endRecovery('notification');
    connectionStatus.endRecovery('notification-resume');
  }

  /// Read access for the connection-wide browser; this never changes navigation.
  ProfileWorkspaceData browserResource(String name) {
    if (_discovery?.named(name) == null) {
      throw StateError('Profile is no longer available');
    }
    return _resource(name);
  }

  /// Quietly syncs optional Wing plugin 0.6.0+ session attribution for [name].
  Future<void> syncWingSessionsForProfile(
    String name, {
    bool Function()? isActive,
  }) {
    if (_closed || (isActive != null && !isActive())) {
      return Future<void>.value();
    }
    if (_discovery?.named(name) == null) return Future<void>.value();
    return syncWingSessions(_resource(name), isActive: isActive);
  }

  /// Quietly enriches profile session attribution from Hermes Wing plugin
  /// 0.6.0+ (`GET plugins/wing/sessions/v1`). Concurrent callers for the same
  /// profile coalesce onto one in-flight read; missing or failing endpoints
  /// are no-ops.
  Future<void> syncWingSessions(
    ProfileWorkspaceData resource, {
    bool Function()? isActive,
  }) async {
    if (_closed ||
        (isActive != null && !isActive()) ||
        !identical(_resources[resource.scope], resource)) {
      return;
    }
    final check = isActive ?? () => true;
    final existing = _wingSessionsInFlight[resource.scope];
    if (existing != null) {
      existing.callers.add(check);
      try {
        await existing.future;
      } finally {
        existing.callers.remove(check);
      }
      return;
    }
    final callers = <bool Function()>[check];
    bool anyActive() =>
        !_closed &&
        identical(_resources[resource.scope], resource) &&
        callers.any((candidate) => candidate());
    late final Future<void> pending;
    pending = (() async {
      try {
        final ids = await resource.gateway.optionalWingSessionIds();
        if (ids == null || ids.isEmpty || !anyActive()) return;
        var changed = false;
        for (final id in ids) {
          if (resource.blocksSession(id)) continue;
          if (resource._recordClientName(id, 'wing')) {
            changed = true;
          }
          final chat = resource._chats[id];
          if (chat != null && chat._clientName != 'wing') {
            chat._clientName = 'wing';
            changed = true;
          }
        }
        List<Map<String, dynamic>> tagged(List<Map<String, dynamic>> rows) {
          if (!rows.any(
            (row) =>
                ids.contains(row['id']) &&
                parseSessionClientName(row) != 'wing',
          )) {
            return rows;
          }
          changed = true;
          return _readonlyWorkspaceRows([
            for (final row in rows)
              ids.contains(row['id']) ? {...row, 'client_name': 'wing'} : row,
          ]);
        }

        resource._sessions = tagged(resource._sessions);
        resource._projectSessions = tagged(resource._projectSessions);
        if (changed) {
          _readingSnapshotDirty = true;
          _changed();
        }
      } finally {
        if (identical(_wingSessionsInFlight[resource.scope]?.future, pending)) {
          _wingSessionsInFlight.remove(resource.scope);
        }
      }
    })();
    _wingSessionsInFlight[resource.scope] = (future: pending, callers: callers);
    await pending;
  }

  /// Observe one retained runtime by its captured identity. Streaming row
  /// invalidation must not reopen or scan the connection-wide browser index.
  ProfileChat? browserChat(ProfileSessionKey key) {
    if (!owns(key)) throw ArgumentError('Wrong connection settings or host');
    return _resources[key.workspace]?._chats[key.sessionId];
  }

  /// Canonical browsing uses a connected reader, never an unopened chat socket.
  Future<ProfileCanonicalBotChat?> browserCanonicalBotChat(
    String name, {
    required bool Function() canRead,
  }) async {
    if (_closed || !canRead()) throw StateError('Browser is closed');
    final reader = _readOnlyFactory(browserResource(name).scope);
    try {
      await reader.connect();
      if (_closed || !canRead()) throw StateError('Browser is closed');
      return await reader.canonicalBotChat();
    } finally {
      reader.close();
    }
  }

  static const _freshProjectTreeMaxAge = Duration(seconds: 10);

  /// Returns the cached live `projects.tree` snapshot for [profile] only while
  /// it is uninvalidated, within the freshness window, and covers at least
  /// [minSessionLimit] sessions.
  List<Map<String, dynamic>>? freshBrowserProjects(
    String profile, {
    required int minSessionLimit,
  }) {
    if (_closed) return null;
    final resource =
        _resources[WorkspaceScope(
          connectionId: connection.id,
          connectionIdentity: connectionIdentity,
          profileName: profile,
        )];
    if (resource == null ||
        resource._projectsError != null ||
        resource._archivedOnly) {
      return null;
    }
    final freshAt = resource._projectTreeFreshAt;
    final freshSaved = resource._projectTreeFreshSaved;
    if (freshAt == null || freshSaved == null) return null;
    if (resource._projectTreeFreshLimit < minSessionLimit) return null;
    if (DateTime.now().difference(freshAt) >= _freshProjectTreeMaxAge) {
      return null;
    }
    return freshSaved;
  }

  void _rebindSelectedProject(ProfileWorkspaceData resource) {
    final selectedId = resource._selectedProject?['id'];
    if (selectedId != null) {
      resource._selectedProject = _readonlyOptionalWorkspaceRow(
        resource._projects
                .where((project) => project['id'] == selectedId)
                .firstOrNull ??
            resource._selectedProject,
      );
    }
  }

  void _recordLocalProjectMembership(
    ProfileWorkspaceData resource,
    String sessionId,
    String? projectId,
  ) {
    (resource._projectMembership ??= {})[sessionId] = projectId;
    var changed = false;
    final updated = <Map<String, dynamic>>[];
    for (final project in resource._projects) {
      final isTarget = projectId != null && project['id'] == projectId;
      final existingIds = project['sessionIds'] is List
          ? (project['sessionIds'] as List).whereType<String>().toList()
          : null;
      if (isTarget) {
        if (existingIds == null) {
          updated.add({
            ...project,
            'sessionIds': [sessionId],
          });
          changed = true;
        } else if (!existingIds.contains(sessionId)) {
          updated.add({
            ...project,
            'sessionIds': [...existingIds, sessionId],
          });
          changed = true;
        } else {
          updated.add(project);
        }
      } else if (existingIds != null && existingIds.contains(sessionId)) {
        updated.add({
          ...project,
          'sessionIds': existingIds.where((id) => id != sessionId).toList(),
        });
        changed = true;
      } else {
        updated.add(project);
      }
    }
    if (!changed) return;
    resource._projects = _readonlyWorkspaceRows(updated);
    _rebindSelectedProject(resource);
  }

  /// Project browsing uses short-lived readers, never the conversation socket.
  /// Bound the caller's concurrency instead of retaining a socket per profile.
  Future<List<Map<String, dynamic>>> browserProjects(
    String name, {
    required int sessionLimit,
    required bool Function() canRead,
    bool preferFresh = false,
  }) async {
    if (_closed || !canRead()) throw StateError('Browser is closed');
    final resource = browserResource(name);
    final generation = resource._projectMembershipGeneration;
    if (preferFresh) {
      final fresh = freshBrowserProjects(name, minSessionLimit: sessionLimit);
      if (fresh != null) return fresh;
    }
    final existing = _browserProjectsInFlight[name];
    if (existing != null &&
        existing.generation == generation &&
        existing.sessionLimit >= sessionLimit) {
      existing.readers.add(canRead);
      try {
        final result = await existing.future;
        if (_closed || !canRead()) throw StateError('Browser is closed');
        return result;
      } finally {
        existing.readers.remove(canRead);
      }
    }
    final readers = <bool Function()>[canRead];
    bool anyActive() => !_closed && readers.any((check) => check());
    late final Future<List<Map<String, dynamic>>> pending;
    pending =
        (() async {
          final reader = _readOnlyFactory(resource.scope);
          try {
            await reader.connect();
            if (!anyActive()) throw StateError('Browser is closed');
            final result = await reader.call('projects.tree', {
              'preview_limit': 0,
              'session_limit': sessionLimit,
            });
            if (result['projects'] is! List) {
              throw const FormatException('Missing project tree');
            }
            final projects = ProfileGateway.records(result['projects']).map((
              project,
            ) {
              if (project['id'] is! String ||
                  project['label'] is! String ||
                  project['sessionIds'] is! List ||
                  (project['sessionIds'] as List).any(
                    (id) => id is! String || id.isEmpty,
                  )) {
                throw const FormatException('Invalid project membership');
              }
              return {
                ...project,
                'name': project['label'],
                'primary_path': project['path'],
              };
            }).toList();
            final savedList =
                projects.where(ProfileGateway.isSavedProject).toList()..sort(
                  (a, b) => ((b['lastActive'] as num?) ?? 0).compareTo(
                    (a['lastActive'] as num?) ?? 0,
                  ),
                );
            final savedProjects = List<Map<String, dynamic>>.unmodifiable(
              savedList,
            );
            if (anyActive() &&
                generation == resource._projectMembershipGeneration) {
              resource._projectMembershipCoverageChecked =
                  resource._projectMembershipCoverageChecked &&
                  sessionLimit >= resource._projectMembershipLimit;
              resource._projectMembershipLimit = sessionLimit;
              resource._projectTreeFreshAt = DateTime.now();
              resource._projectTreeFreshLimit = sessionLimit;
              resource._projectTreeFreshSaved = savedProjects;
              resource._projects = _readonlyWorkspaceRows(savedProjects);
              resource._hasPersistedProjects = true;
              _rebindSelectedProject(resource);
              unawaited(_saveReadingSnapshot());
              resource._projectMembershipLabels = {
                for (final project in projects)
                  if (ProfileGateway.isSavedProject(project))
                    project['id'] as String: project['label'] as String,
              };
              resource._projectMembership = {
                for (final project in projects)
                  for (final id in project['sessionIds'] as List)
                    if (id is String)
                      id: ProfileGateway.isSavedProject(project)
                          ? project['id'] as String
                          : null,
              };
              for (final chat in resource._chats.values) {
                if (resource._projectMembership!.containsKey(
                  chat.key.sessionId,
                )) {
                  chat._projectId =
                      resource._projectMembership![chat.key.sessionId];
                  chat._projectLookupFailed = false;
                }
              }
            }
            return savedProjects;
          } finally {
            reader.close();
          }
        })().whenComplete(() {
          if (identical(_browserProjectsInFlight[name]?.future, pending)) {
            _browserProjectsInFlight.remove(name);
          }
        });
    _browserProjectsInFlight[name] = (
      generation: generation,
      sessionLimit: sessionLimit,
      readers: readers,
      future: pending,
    );
    final result = await pending;
    if (_closed || !canRead()) throw StateError('Browser is closed');
    return result;
  }

  bool _sessionNoticeKeepsProjectMembership(
    ProfileWorkspaceData resource,
    Map<String, dynamic> payload,
  ) {
    final deltas = _parseSessionChangeDeltas(payload);
    final delta = deltas?[resource.scope.profileName];
    if (delta == null) {
      resource._projectSessionNotice = null;
      return false;
    }
    final previous = resource._projectSessionNotice;
    if (previous?.epoch == delta.epoch &&
        delta.sequence <= previous!.sequence) {
      return true;
    }
    resource._projectSessionNotice = (
      epoch: delta.epoch,
      sequence: delta.sequence,
    );
    // A skipped notice could have changed the tree even when this later
    // notice contains only updated chat content. Refresh the affected scope.
    return previous?.epoch == delta.epoch &&
        delta.sequence == previous!.sequence + 1 &&
        !delta.fullRefresh &&
        !delta.treeChanged;
  }

  void _invalidateProjectMembership(ProfileWorkspaceData resource) {
    resource._projectMembershipGeneration++;
    // Stale membership is still the last confirmed display observation.
    // Retain it through pending/failed reads; resetting coverage forces a read.
    resource._projectMembershipLabels = {};
    resource._projectMembershipRead = null;
    resource._projectMembershipLimit = 0;
    resource._projectMembershipCoverageChecked = false;
    resource._projectTreeFreshAt = null;
    resource._projectTreeFreshLimit = 0;
    resource._projectTreeFreshSaved = null;
  }

  Future<void> _readProjectMembership(ProfileWorkspaceData resource) {
    if (resource._projectMembership != null &&
        resource._projectMembershipCoverageChecked) {
      return Future.value();
    }
    if (resource._projectMembershipRead != null) {
      return resource._projectMembershipRead!;
    }
    late final Future<void> pending;
    final generation = resource._projectMembershipGeneration;
    pending =
        () async {
          // The tree is capped and filters archived, child and non-chat sessions.
          // Use the complete list's count to cover large histories. Only explicit
          // Home or automatic-folder membership proves no saved project; an
          // absent key remains unknown.
          final page = await resource.gateway.sessions(
            visibility: SessionVisibility.all,
            limit: 1,
          );
          if (_closed || generation != resource._projectMembershipGeneration) {
            return;
          }
          final limit = math.max(
            ProfileGateway.projectSessionScanLimit,
            page.total,
          );
          if (resource._projectMembership == null ||
              resource._projectMembershipLimit < limit) {
            await browserProjects(
              resource.scope.profileName,
              sessionLimit: limit,
              canRead: () =>
                  !_closed && identical(_resources[resource.scope], resource),
            );
          }
          if (!_closed && generation == resource._projectMembershipGeneration) {
            resource._projectMembershipCoverageChecked = true;
          }
        }().whenComplete(() {
          if (identical(resource._projectMembershipRead, pending)) {
            resource._projectMembershipRead = null;
          }
        });
    return resource._projectMembershipRead = pending;
  }

  // Live transports may be opened for Activity or restored pending input
  // without loading that profile's chat list. Every observation contributing
  // to the connection label must remain eligible for recovery.
  bool _needsLiveRecovery(ProfileWorkspaceData resource) =>
      resource._loaded ||
      _unrestoredPending.any((key) => key.workspace == resource.scope) ||
      resource._chats.values.any(
        (chat) =>
            chat.runtime.blocksTurnAdmission ||
            chat.composer.observation.queue.isNotEmpty,
      ) ||
      connectionStatus.hasLiveObservation(resource.scope.profileName);

  ProfileWorkspaceData _resource(String name) {
    final scope = WorkspaceScope(
      connectionId: connection.id,
      connectionIdentity: connectionIdentity,
      profileName: name,
    );
    return _resources.putIfAbsent(scope, () {
      final resource = ProfileWorkspaceData(_factory(scope));
      for (final receipt in _deletedDrafts.receipts.where(
        (r) => r.profile == name,
      )) {
        if (receipt.confirmed) {
          resource._deletedSessions.add(receipt.session);
          if (receipt.phase != DeletedDraftCleanupPhase.completed) {
            resource._deletedDraftCleanup[receipt.session] = (
              files: receipt.files,
              writes: null,
            );
          }
        } else {
          resource._quarantinedSessions.add(receipt.session);
        }
      }
      resource.gateway.connectionStatus = connectionStatus;
      resource.gateway.onEvent = (event) => _event(resource, event);
      resource.gateway.onConnectionChanged = (connected) {
        if (connected && !_closed) {
          _scheduleProviderAuthStatusRefresh(resource);
          return;
        }
        if (!connected && !_closed) {
          resource._liveConnectionGeneration++;
          resource._authStatusRequestedForConnection = false;
          _invalidateProjectMembership(resource);
          _clearNotificationSessionDeltas(
            profileName: resource == _current ? null : scope.profileName,
          );
          // Losing transport does not erase work already verified as unfinished.
          _uncertainNotificationRuntimes.addAll(_backgroundChats.keys);
          _detachedWorkGeneration++;
          _uncertainDetachedWork.addAll(_detachedActivity.keys);
          for (final chat in resource._chats.values.where(
            (c) => c.runtime.blocksTurnAdmission,
          )) {
            chat._runtime.beginRecovery();
          }
          if (_needsLiveRecovery(resource)) {
            connectionStatus.liveChanged(scope.profileName, false);
            if (_notificationTarget == null) _scheduleReconnect(resource);
          }
          _changed();
        }
      };
      return resource;
    });
  }

  Future<void> initialize() {
    if (_closed) return Future.value();
    return _initializing ??= _initialize().whenComplete(() {
      _initializing = null;
      _changed();
    });
  }

  Future<void> _initialize() async {
    final run = ++_initializationRun;
    connectionStatus.beginRecovery('initialization');
    logConnectionDiagnostic(
      'workspace.initialization_started',
      details: {
        'connection': connection.id,
        'attempt': _initializationAttempt,
        'generation': _generation,
      },
    );
    _initializationFailure = null;
    final generation = _generation;
    _initializationRetry?.cancel();
    _initializationRetry = null;
    _error = null;
    try {
      // Unresolved durable owners survive unrelated journal writes even when
      // discovery or the saved restart selection prevents opening a profile.
      _seedPendingOwners();
      if (_usesRealGateway) {
        // Mint the host-level WS ticket in parallel with profile discovery.
        _gatewayConnection.prewarmGatewayCredentials();
      }
      ({
        String profile,
        bool archivedOnly,
        int sessionGeneration,
        Future<(int, ProfileSessionPage)> future,
      })?
      speculativeSessions;
      final candidateProfile =
          _profileSelection.value.selectedName ?? _current?.scope.profileName;
      final visibility = sessionVisibility;
      if (candidateProfile != null &&
          visibility != null &&
          _deletedDrafts.receipts.isEmpty) {
        final candidateResource =
            _resources[WorkspaceScope(
              connectionId: connection.id,
              connectionIdentity: connectionIdentity,
              profileName: candidateProfile,
            )];
        if (candidateResource != null && candidateResource._offlineSnapshot) {
          if (_usesRealGateway) {
            // Overlap WS handshake + client.hello with profile discovery.
            candidateResource.gateway.connect().ignore();
            _preconnectSavedBrowserProfiles(
              excludeProfile: candidateProfile,
              requireOfflineSnapshot: true,
            );
          }
          final archivedOnly = candidateResource._archivedOnly;
          final sessionGeneration = candidateResource._sessionGeneration;
          final future = candidateResource.gateway
              .sessions(visibility: visibility, archivedOnly: archivedOnly)
              .then((page) => (sessionGeneration, page));
          future.ignore();
          speculativeSessions = (
            profile: candidateProfile,
            archivedOnly: archivedOnly,
            sessionGeneration: sessionGeneration,
            future: future,
          );
        }
      }
      // This temporary owner is used only for host-level discovery, not data.
      final profiles = await _discoverProfiles();
      if (_closed || generation != _generation) return;
      _adoptDiscovery(profiles);
      await _recoverDeletedDrafts();
      if (_closed || generation != _generation) return;
      final initial = appPreferences.initialProfileSelection(
        connectionIdentity,
        availableNames: _discovery!.profiles.map((profile) => profile.name),
        preferredName: _discovery!.serverPreferred.name,
      );
      _preconnectSavedBrowserProfiles(excludeProfile: initial);
      if (!await _switchProfile(
        initial,
        preloadedDiscovery: profiles,
        prestartedSessions: speculativeSessions,
      )) {
        return;
      }
    } catch (e, stack) {
      if (_closed || generation != _generation) return;
      _initializationFailed(e, stack);
      _changed();
    } finally {
      // A superseded initialization (for example, a chat or profile opened
      // before startup settled) must not leave its recovery lock active.
      if (!_closed && _initializationSettledRun != run) {
        connectionStatus.endRecovery('initialization');
      }
    }
  }

  Future<void> _finishInitialization(int generation) async {
    if (_closed || generation != _generation || _initialized) return;
    if (_profileSelectionRepairRequired) {
      final selection = _profileSelection.value;
      if (selection.busy ||
          selection.validity != ProfileSelectionValidity.valid ||
          selection.selectedName != _current?.scope.profileName) {
        return;
      }
    }
    // Admit the connection-owned restoration once before any awaited work.
    // A subsequent profile navigation cannot duplicate this initialization.
    _initialized = true;
    logConnectionDiagnostic(
      'workspace.initialized',
      details: {
        'connection': connection.id,
        'profile': _current?.scope.profileName,
        'attempt': _initializationAttempt,
      },
    );
    _initializationFailure = null;
    _profileSelectionRepairRequired = false;
    _initializationSettledRun = _initializationRun;
    connectionStatus.endRecovery('initialization');
    _recoveringInitialization = false;
    _initializationAttempt = 0;
    // Publish initialized workspace immediately so the Chats browser can start
    // reading in parallel with background pending/notification reconciliation.
    _changed();
    await Future.wait([_restorePending(), _restoreWaitingOutboxes()]);
    if (_closed) return;
    if (generation == _generation && onAttention != null && _current != null) {
      await Future.wait([
        _groupNotifications.activate(),
        _scheduleNotificationReconciliation(_current!, discovery: _discovery),
      ]);
    }
  }

  static Duration _recoveryDelay(int attempt) =>
      Duration(seconds: attempt >= 5 ? 30 : 1 << attempt);

  void _initializationFailed(Object failure, [StackTrace? stack]) {
    _initializationSettledRun = _initializationRun;
    _initializationFailure = failure;
    if (failure is ProfileSelectionRepairRequired) {
      _profileSelectionRepairRequired = true;
    }
    _recoveringInitialization = isTemporaryWorkspaceFailure(failure);
    logConnectionDiagnostic(
      'workspace.initialization_failed',
      details: {
        'connection': connection.id,
        'attempt': _initializationAttempt,
        'generation': _generation,
        ...workspaceFailureDiagnostic(failure),
      },
      error: failure,
      stackTrace: stack,
    );
    _error = _recoveringInitialization
        ? null
        : failure is ProfileSelectionRepairRequired
        ? failure.message
        : workspaceFailureMessage(failure);
    if (_recoveringInitialization && !_closed && _notificationTarget == null) {
      logConnectionDiagnostic(
        'workspace.initialization_retry_scheduled',
        details: {
          'connection': connection.id,
          'attempt': _initializationAttempt + 1,
          'delay_ms': _recoveryDelay(_initializationAttempt).inMilliseconds,
        },
      );
      _initializationRetry?.cancel();
      connectionStatus.waitForRecovery('initialization');
      _initializationRetry = Timer(
        _recoveryDelay(_initializationAttempt++),
        () {
          _initializationRetry = null;
          unawaited(initialize());
        },
      );
    } else {
      logConnectionDiagnostic(
        'workspace.initialization_stopped',
        details: {
          'connection': connection.id,
          'attempt': _initializationAttempt,
          'retryable': _recoveringInitialization,
          'notification_opening': _notificationTarget != null,
        },
      );
      if (_notificationTarget != null ||
          failure is ProfileSelectionRepairRequired) {
        // Notification opening owns its outer retry timer; profile-selection
        // repair has its own presentation and is not a connection failure.
        connectionStatus.endRecovery('initialization');
      } else {
        connectionStatus.failRecovery(
          'initialization',
          workspaceFailureMessage(failure),
        );
      }
    }
  }

  void networkUnavailable() {
    if (_closed || (!_initialized && !recovering && notificationChat == null)) {
      return;
    }
    connectionStatus.accessFailed(const SocketException('Network unavailable'));
    _clearNotificationSessionDeltas();
    _detachedWorkGeneration++;
    _uncertainDetachedWork.addAll(_detachedActivity.keys);
    _changed();
    for (final resource in _resources.values.where(_needsLiveRecovery)) {
      resource.gateway.disconnect();
      resource.gateway.onConnectionChanged?.call(false);
    }
  }

  void _preconnectSavedBrowserProfiles({
    required String? excludeProfile,
    bool requireOfflineSnapshot = false,
  }) {
    final preferred =
        appPreferences
            .browserPreferencesSnapshot(connectionIdentity)
            .display
            ?.profiles ??
        const <String>{};
    final targets = <String>[
      for (final name in preferred)
        if (name != excludeProfile) name,
    ];
    if (targets.isEmpty && _usesRealGateway && _discovery != null) {
      for (final resource in _resources.values) {
        final name = resource.scope.profileName;
        if (name != excludeProfile &&
            resource._offlineSnapshot &&
            _discovery!.named(name) != null) {
          targets.add(name);
          break;
        }
      }
    }
    var started = 0;
    for (final name in targets) {
      if (started >= 2) break;
      final scope = WorkspaceScope(
        connectionId: connection.id,
        connectionIdentity: connectionIdentity,
        profileName: name,
      );
      if (requireOfflineSnapshot) {
        final existing = _resources[scope];
        if (existing == null || !existing._offlineSnapshot) continue;
        existing.gateway.connect().ignore();
        started++;
      } else {
        if (_discovery?.named(name) == null) continue;
        browserResource(name).gateway.connect().ignore();
        started++;
      }
    }
  }

  bool _isConnectionLiveForBackgroundRestore(ProfileWorkspaceData resource) =>
      connectionStatus.liveAvailable(resource.scope.profileName) &&
      !resource._recovering &&
      (resource != _current || !resource._offlineSnapshot) &&
      resource._reconnectError == null &&
      resource._retry == null &&
      !connectionStatus.hasFailedRecovery(resource.scope.profileName) &&
      !resource._chats.values.any(
        (chat) =>
            !resource.blocksSession(chat._key.sessionId) &&
            !_unrestoredPending.contains(chat._key) &&
            ((chat.runtime.reconnecting && chat == resource.chat) ||
                (chat.runtime.offline &&
                    (chat == resource.chat ||
                        chat.runtime.blocksTurnAdmission))),
      );

  bool _isLiveResumeCandidateHealthy(ProfileWorkspaceData resource) =>
      _isConnectionLiveForBackgroundRestore(resource) &&
      !_unrestoredPending.any((key) => key.workspace == resource.scope);

  bool _isHealthyForBriefResume(ProfileWorkspaceData resource) =>
      _isLiveResumeCandidateHealthy(resource) &&
      connectionStatus.access == ConnectionAvailability.available &&
      !resource._chats.values.any(
        (chat) =>
            !resource.blocksSession(chat._key.sessionId) &&
            (chat.runtime.openingError != null ||
                (chat.composer.observation.queue.isNotEmpty &&
                    !chat.runtime.blocksTurnAdmission)),
      );

  bool _shouldSkipForegroundResume(
    ProfileWorkspaceData resource, {
    required bool networkChanged,
    required bool skipHealthyLive,
  }) {
    if (networkChanged || !_isHealthyForBriefResume(resource)) return false;
    if (skipHealthyLive) return true;
    // Healthy idle background profiles keep their live WebSockets without
    // piling onto the server on every foreground return.
    return resource != _current &&
        !resource._chats.values.any(
          (chat) =>
              !resource.blocksSession(chat._key.sessionId) &&
              (chat.runtime.blocksTurnAdmission ||
                  chat.composer.observation.queue.isNotEmpty),
        );
  }

  /// Foreground entry also recovers a workspace that never finished loading.
  Future<void> resumeConnection({
    bool networkChanged = false,
    bool skipHealthyLive = false,
  }) async {
    if (_closed) return;
    logConnectionDiagnostic(
      'workspace.resume',
      details: {
        'connection': connection.id,
        'network_changed': networkChanged,
        'skip_healthy_live': skipHealthyLive,
        'initialized': _initialized,
        'recovering': recovering,
        'notification_opening': _notificationTarget != null,
      },
    );
    if (_notificationTarget != null) {
      await _resumeNotification();
    } else if (!_initialized) {
      _initializationAttempt = 0;
      await initialize();
    } else {
      final candidates = _resources.values
          .where(
            (resource) =>
                _needsLiveRecovery(resource) &&
                !_shouldSkipForegroundResume(
                  resource,
                  networkChanged: networkChanged,
                  skipHealthyLive: skipHealthyLive,
                ),
          )
          .toList();
      final current = _current;
      final currentNeedsReconnect =
          current != null &&
          candidates.contains(current) &&
          !_isLiveResumeCandidateHealthy(current);
      if (currentNeedsReconnect) {
        await _resumeResource(current, networkChanged: networkChanged);
        if (_closed) return;
        final others = candidates
            .where(
              (resource) =>
                  resource != current &&
                  _needsLiveRecovery(resource) &&
                  !_shouldSkipForegroundResume(
                    resource,
                    networkChanged: networkChanged,
                    skipHealthyLive: skipHealthyLive,
                  ),
            )
            .toList();
        if (others.isNotEmpty) {
          await Future.wait(
            others.map(
              (resource) =>
                  _resumeResource(resource, networkChanged: networkChanged),
            ),
          );
        }
      } else {
        await Future.wait(
          candidates.map(
            (resource) =>
                _resumeResource(resource, networkChanged: networkChanged),
          ),
        );
      }
    }
  }

  Future<void> _resumeResource(
    ProfileWorkspaceData resource, {
    required bool networkChanged,
  }) async {
    var liveVerified = false;
    if (networkChanged &&
        connectionStatus.liveAvailable(resource.scope.profileName)) {
      // A default-route change does not retire sockets on a still-working
      // network. Verify the existing socket before restoring its conversations.
      // Retire the socket explicitly if the route probe fails or times out.
      try {
        await resource.gateway.call('session.active_list');
        liveVerified = true;
        if (_closed ||
            (!resource._recovering &&
                resource._retry == null &&
                !_unrestoredPending.any(
                  (key) => key.workspace == resource.scope,
                ))) {
          return;
        }
      } catch (failure) {
        if (_closed) return;
        if (isTemporaryWorkspaceFailure(failure) &&
            connectionStatus.liveAvailable(resource.scope.profileName)) {
          resource.gateway.disconnect();
          connectionStatus.liveChanged(resource.scope.profileName, false);
          resource.gateway.onConnectionChanged?.call(false);
        }
        // Borrowers of an in-flight restoration must await a fresh pass if its
        // transport stopped responding while it was reading history.
        if (resource._reconnectFuture != null &&
            !connectionStatus.liveAvailable(resource.scope.profileName)) {
          resource._restartReconnect = true;
        }
      }
    } else if (networkChanged &&
        resource._reconnectFuture != null &&
        !connectionStatus.liveAvailable(resource.scope.profileName)) {
      resource._restartReconnect = true;
    }
    if (!_closed) {
      await _reconnectResource(
        resource,
        allowSilent: !networkChanged || liveVerified,
      );
    }
  }

  bool _adoptDiscovery(ProfileDiscovery discovered) {
    _discoveryFreshAt = _now();
    final previous = _discovery;
    if (previous != null &&
        previous.currentName == discovered.currentName &&
        previous.activeName == discovered.activeName &&
        listEquals(previous.profiles, discovered.profiles)) {
      return false;
    }
    _discovery = ProfileDiscovery(
      profiles: List.unmodifiable(discovered.profiles),
      currentName: discovered.currentName,
      activeName: discovered.activeName,
    );
    final names = _discovery!.profiles.map((profile) => profile.name).toSet();
    _recentsProfileErrors = Map.unmodifiable({
      for (final entry in _recentsProfileErrors.entries)
        if (entry.key == 'recents' ||
            (entry.key.startsWith('inbox:')
                ? names.contains(entry.key.substring(6))
                : names.contains(entry.key)))
          entry.key: entry.value,
    });
    _activityProfileErrors = Map.unmodifiable({
      for (final entry in _activityProfileErrors.entries)
        if (entry.key == 'server' ||
            entry.key == 'ownership' ||
            names.contains(entry.key))
          entry.key: entry.value,
    });
    _detachedWorkErrors = Map.unmodifiable({
      for (final entry in _detachedWorkErrors.entries)
        if (entry.key == 'detached' || names.contains(entry.key))
          entry.key: entry.value,
    });
    return true;
  }

  Future<bool> switchProfile(String name, {bool resetNavigation = false}) =>
      _switchProfile(name, resetNavigation: resetNavigation);

  Future<bool> _switchProfile(
    String name, {
    bool resetNavigation = false,
    ProfileDiscovery? preloadedDiscovery,
    ({
      String profile,
      bool archivedOnly,
      int sessionGeneration,
      Future<(int, ProfileSessionPage)> future,
    })?
    prestartedSessions,
  }) async {
    final generation = ++_generation;
    final navigating = _current?.scope.profileName != name || resetNavigation;
    _cancelOlderLoads();
    if (_current != null) _invalidateSessionLoad(_current!);
    final target = _resource(name);
    if (target != _current) _invalidateSessionLoad(target);
    _pendingProfile = navigating ? name : null;
    _error = null;
    _failedSwitchProfile = null;
    _failedSwitchError = null;
    _changed(saveReading: false);
    try {
      final profiles = preloadedDiscovery ?? await target.gateway.discover();
      if (profiles.named(name) == null) {
        throw StateError('Profile $name is no longer available');
      }
      final archivedOnly = resetNavigation ? false : target._archivedOnly;
      Future<(int, ProfileSessionPage)> readSessions() async => (
        target._sessionGeneration,
        await target.gateway.sessions(
          visibility: _requiredSessionVisibility(),
          archivedOnly: archivedOnly,
        ),
      );
      final sessionsFuture =
          (prestartedSessions != null &&
              prestartedSessions.profile == name &&
              prestartedSessions.archivedOnly == archivedOnly &&
              prestartedSessions.sessionGeneration == target._sessionGeneration)
          ? prestartedSessions.future
          : readSessions();
      sessionsFuture.ignore();
      await target.gateway.connect();
      _scheduleProviderAuthStatusRefresh(target);
      final projectsFuture = target.gateway
          .projects()
          .then<(List<Map<String, dynamic>>?, String?)>(
            (value) => (value, null),
            onError: (Object _, StackTrace _) =>
                (null, 'Projects are unavailable for $name.'),
          );
      final deferInitialProjects =
          preloadedDiscovery != null &&
          target._offlineSnapshot &&
          target._hasPersistedProjects;
      if (preloadedDiscovery != null && !_closed && generation == _generation) {
        _pendingInitialProjects = (
          profile: name,
          generation: generation,
          future: projectsFuture.then((result) => result.$1),
        );
        _startupBrowserReadyGeneration = generation;
        _changed(saveReading: false);
      }
      var (sessionReadGeneration, sessions) = await sessionsFuture;
      List<Map<String, dynamic>>? projects;
      String? projectError;
      if (deferInitialProjects) {
        final startProjectGeneration = target._projectGeneration;
        unawaited(
          projectsFuture.then((result) {
            if (_pendingInitialProjects?.generation == generation) {
              _pendingInitialProjects = null;
            }
            if (_closed ||
                generation != _generation ||
                target._projectGeneration != startProjectGeneration) {
              return;
            }
            final (freshProjects, freshError) = result;
            if (freshProjects != null) {
              target._projects = _readonlyWorkspaceRows(freshProjects);
              target._hasPersistedProjects = true;
              _invalidateProjectMembership(target);
              target._projectTreeFreshAt = DateTime.now();
              target._projectTreeFreshLimit =
                  !target._offlineSnapshot && sessions.total <= 2000
                  ? ProfileGateway.projectSessionScanLimit
                  : 2000;
              target._projectTreeFreshSaved = target._projects;
            }
            target._projectsError = freshError;
            _changed();
            if (freshProjects != null) {
              unawaited(_saveReadingSnapshot());
            }
          }),
        );
      } else {
        (projects, projectError) = await projectsFuture;
        if (_pendingInitialProjects?.generation == generation) {
          _pendingInitialProjects = null;
        }
      }
      if (_startupBrowserReadyGeneration == generation) {
        _startupBrowserReadyGeneration = null;
      }
      if (_closed || generation != _generation) return false;
      // Turn completion and chat edits can supersede the catalog independently
      // of profile navigation. Read the current catalog before committing.
      while (sessionReadGeneration != target._sessionGeneration) {
        (sessionReadGeneration, sessions) = await readSessions();
        if (_closed || generation != _generation) return false;
      }
      target._archivedOnly = archivedOnly;
      _replaceSessions(target, sessions);
      if (!deferInitialProjects) {
        if (projects != null) {
          target._projects = _readonlyWorkspaceRows(projects);
          target._hasPersistedProjects = true;
        }
        _invalidateProjectMembership(target);
        if (projects != null) {
          target._projectTreeFreshAt = DateTime.now();
          target._projectTreeFreshLimit = sessions.total <= 2000
              ? ProfileGateway.projectSessionScanLimit
              : 2000;
          target._projectTreeFreshSaved = target._projects;
        }
        target._projectsError = projectError;
      }
      if (resetNavigation) {
        target._selectedSession = null;
        target._selectedProject = null;
        target._projectGeneration++;
        target._projectSessions = _readonlyWorkspaceRows([]);
        target._projectSessionsLoading = false;
        target._projectSessionsError = null;
      }
      final selectedId = target._selectedProject?['id'];
      if (selectedId != null) {
        final selected = target._projects
            .where((p) => p['id'] == selectedId)
            .firstOrNull;
        if (selected != null) {
          target._selectedProject = _readonlyOptionalWorkspaceRow(selected);
          unawaited(_loadProject(target, selected));
        } else {
          target._projectGeneration++;
          target._projectSessionsLoading = false;
          target._projectSessions = _readonlyWorkspaceRows([]);
          target._projectSessionsError = 'The selected project is unavailable.';
        }
      }
      _adoptDiscovery(profiles);
      _current = target;
      target._loaded = true;
      target._offlineSnapshot = false;
      _pendingProfile = null;
      final admission = appPreferences.admitProfileSelection(
        connectionIdentity,
        name,
      );
      if (!admission.queuedBehindSelection) {
        final settlement = await appPreferences.settleProfileSelection(
          connectionIdentity,
        );
        if (!settlement.confirmed && !_closed && generation == _generation) {
          _error = appPreferences
              .profileSelectionFor(connectionIdentity)
              .value
              .error;
        }
      }
      if (_closed || generation != _generation || _current != target) {
        return false;
      }
      if (_initializing != null || _profileSelectionRepairRequired) {
        await _finishInitialization(generation);
      }
      if (_closed || generation != _generation || _current != target) {
        return false;
      }
      _changed();
      unawaited(_saveReadingSnapshot());
      return true;
    } catch (e, stack) {
      if (_pendingInitialProjects?.generation == generation) {
        _pendingInitialProjects = null;
      }
      if (_startupBrowserReadyGeneration == generation) {
        _startupBrowserReadyGeneration = null;
      }
      if (!_closed && generation == _generation) {
        logConnectionDiagnostic(
          'workspace.profile_open_failed',
          details: {
            'connection': connection.id,
            'profile': name,
            'generation': generation,
            ...workspaceFailureDiagnostic(e),
          },
          error: e,
          stackTrace: stack,
        );
        _pendingProfile = null;
        _initializationFailure = e;
        if (!_initialized) {
          _initializationFailed(e, stack);
        } else if (isTemporaryWorkspaceFailure(e)) {
          _scheduleReconnect(target);
          if (target != _current) {
            _error = workspaceFailureMessage(e);
            _failedSwitchProfile = target.scope.profileName;
            _failedSwitchError = error;
          }
        } else {
          _error = e is StateError
              ? e.message.toString()
              : workspaceFailureMessage(e);
        }
        _changed();
      }
      return false;
    }
  }

  Future<void> refresh() {
    if (_closed) return Future.value();
    final pending = _workspaceRefreshFuture;
    if (pending != null) return pending;
    final request = _refreshWorkspace().whenComplete(() {
      _workspaceRefreshFuture = null;
      _changed();
    });
    _workspaceRefreshFuture = request;
    _changed();
    return request;
  }

  Future<void> _refreshWorkspace() async {
    final resource = _current;
    if (resource == null) {
      await initialize();
      return;
    }
    resource._commandCatalogGeneration++;
    resource._commandCatalog = null;
    if (await switchProfile(resource.scope.profileName)) {
      await _reconnectResource(resource, allowSilent: true);
    }
    if (_unrestoredPending.isNotEmpty) await _restorePending();
  }

  Future<void> _refreshDetachedWork(
    ProfileWorkspaceData source, {
    ProfileDiscovery? discovery,
  }) {
    if (_closed) return Future.value();
    return _detachedWorkRefresh ??= _readDetachedWork(source, discovery)
        .whenComplete(() {
          _detachedWorkRefresh = null;
          _monitoringChanged();
        });
  }

  Future<void> _readDetachedWork(
    ProfileWorkspaceData source,
    ProfileDiscovery? discovery,
  ) async {
    final generation = _detachedWorkGeneration;
    try {
      final profiles = discovery ?? await source.gateway.discover();
      if (discovery == null &&
          !_closed &&
          _adoptDiscovery(profiles) &&
          _initialized) {
        _changed(saveReading: false);
      }
      // Borrow the source socket. Passive observation must not open transport
      // or bypass the workspace's recovery backoff. Explicit refresh
      // and recovery establish it; an unavailable socket preserves uncertainty.
      // Target resources below supply scoped metadata, never attachments.
      if (_closed || generation != _detachedWorkGeneration) return;
      final names = profiles.profiles.map((profile) => profile.name).toSet();
      // Catalog retirement is independent of any slow profile's roster read.
      _detachedActivity = Map.unmodifiable({
        for (final entry in _detachedActivity.entries)
          if (names.contains(entry.key.workspace.profileName))
            entry.key: entry.value,
      });
      _uncertainDetachedWork.removeWhere(
        (key) => !names.contains(key.workspace.profileName),
      );
      _detachedWorkErrors = Map.unmodifiable({
        for (final entry in _detachedWorkErrors.entries)
          if (names.contains(entry.key)) entry.key: entry.value,
      });
      _monitoringChanged();
      await Future.wait(
        profiles.profiles.map((profile) async {
          final resource = _resource(profile.name);
          final scope = resource.scope;
          final prior = {
            for (final entry in _detachedActivity.entries)
              if (entry.key.workspace == scope) entry.key: entry.value,
          };
          final next = <ProfileSessionKey, ProfileLiveActivity>{};
          final uncertain = <ProfileSessionKey>{};
          var failed = false;
          try {
            final rows = DetachedWork.parseRoster(
              await source.gateway.detachedWorkRoster(profile.name),
            );
            final running = rows.where((row) => row.isRunning).toList();
            for (var offset = 0; offset < running.length; offset += 4) {
              await Future.wait(
                running.skip(offset).take(4).map((row) async {
                  final key = ProfileSessionKey(scope, row.sessionId);
                  try {
                    final metadata = await resource.gateway.sessionMetadata(
                      row.sessionId,
                    );
                    if (metadata == null) return;
                    final title = metadata['title'];
                    final sourceName = metadata['source'];
                    final lastActive = metadata['last_active'];
                    next[key] = ProfileLiveActivity(
                      workspace: scope,
                      runtimeId: null,
                      sessionId: row.sessionId,
                      title: title is String && title.trim().isNotEmpty
                          ? title.trim()
                          : _fallbackSessionTitle(row.sessionId),
                      source: sourceName is String ? sourceName : null,
                      lastActive: lastActive is num && lastActive.isFinite
                          ? lastActive.toDouble()
                          : 0,
                      state: ProfileLiveActivityState.running,
                    );
                  } catch (_) {
                    failed = true;
                    final previous = prior[key];
                    if (previous != null) {
                      next[key] = previous;
                      uncertain.add(key);
                    }
                  }
                }),
              );
              if (_closed || generation != _detachedWorkGeneration) return;
            }
          } catch (_) {
            failed = true;
            next.addAll(prior);
            uncertain.addAll(prior.keys);
          }
          if (_closed || generation != _detachedWorkGeneration) return;
          // Publish this profile as soon as it settles. Another profile's
          // roster or metadata cannot delay its presence or retirement.
          _detachedActivity = Map.unmodifiable({
            for (final entry in _detachedActivity.entries)
              if (entry.key.workspace != scope) entry.key: entry.value,
            ...next,
          });
          _uncertainDetachedWork
            ..removeWhere((key) => key.workspace == scope)
            ..addAll(uncertain);
          _detachedWorkErrors = Map.unmodifiable({
            for (final entry in _detachedWorkErrors.entries)
              if (entry.key != profile.name) entry.key: entry.value,
            if (failed)
              profile.name: 'Background work unavailable for ${profile.label}.',
          });
          _monitoringChanged();
        }),
      );
    } catch (_) {
      if (_closed || generation != _detachedWorkGeneration) return;
      _uncertainDetachedWork.addAll(_detachedActivity.keys);
      _detachedWorkErrors = const {
        'detached': 'Background work could not be loaded.',
      };
    }
  }

  Future<void> refreshActivity({ProfileDiscovery? discovery}) {
    if (_activityRefreshInFlight case final pending?) return pending;
    late final Future<void> run;
    run = _refreshActivity(discovery: discovery).whenComplete(() {
      if (identical(_activityRefreshInFlight, run)) {
        _activityRefreshInFlight = null;
      }
    });
    return _activityRefreshInFlight = run;
  }

  Future<void> _refreshActivity({ProfileDiscovery? discovery}) async {
    final generation = ++_activityGeneration;
    Future<void>? detachedRefresh;
    _activityLoading = true;
    _activityProfileErrors = const {};
    _changed();
    try {
      final profiles = discovery ?? await _discoverProfiles();
      final activeResource = _resource(profiles.serverPreferred.name);
      // Recents can refresh as foreground recovery restores this same profile.
      // Borrow the owned recovery before reading live activity.
      final recovery = activeResource._reconnectFuture;
      if (recovery != null) {
        await recovery;
        if (!connectionStatus.liveAvailable(activeResource.scope.profileName)) {
          throw StateError('Live activity connection was not restored.');
        }
      } else {
        await activeResource.gateway.connect();
      }
      if (_closed || generation != _activityGeneration) return;
      detachedRefresh = _refreshDetachedWork(
        activeResource,
        discovery: profiles,
      );
      final response = await activeResource.gateway.call('session.active_list');
      if (response['sessions'] is! List) {
        throw const FormatException('Missing active sessions');
      }
      final activeRows = <Map<String, dynamic>>[];
      final seenRuntimeSessions = <(String, String)>{};
      for (final row in ProfileGateway.records(response['sessions'])) {
        final runtimeId = row['id'];
        final sessionId = row['session_key'];
        final status = row['status'];
        final lastActive = row['last_active'];
        final reportedSideTasks = row['side_tasks_running'];
        final sideTasksRunning = reportedSideTasks is int
            ? reportedSideTasks
            : 0;
        if (runtimeId is! String ||
            runtimeId.isEmpty ||
            sessionId is! String ||
            sessionId.isEmpty ||
            status is! String ||
            (reportedSideTasks != null && reportedSideTasks is! int) ||
            sideTasksRunning < 0 ||
            (lastActive != null && lastActive is! num)) {
          throw const FormatException('Invalid active session');
        }
        final foregroundState = switch (status) {
          'waiting' => ProfileLiveActivityState.needsInput,
          'working' => ProfileLiveActivityState.running,
          'starting' => ProfileLiveActivityState.running,
          _ => null,
        };
        final state =
            foregroundState ??
            (sideTasksRunning > 0 ? ProfileLiveActivityState.running : null);
        if (state == null || !seenRuntimeSessions.add((runtimeId, sessionId))) {
          continue;
        }
        activeRows.add({...row, '_activity_state': state});
      }

      final sessionIds = activeRows
          .map((row) => row['session_key'] as String)
          .toSet();
      final ownership = await Future.wait(
        profiles.profiles.map((profile) async {
          final resource = _resource(profile.name);
          try {
            final matches = <String, Map<String, dynamic>>{};
            if (sessionIds.isNotEmpty) {
              final entries = await Future.wait(
                sessionIds.map((sessionId) async {
                  final metadata = await resource.gateway.sessionMetadata(
                    sessionId,
                  );
                  return (sessionId, metadata);
                }),
              );
              for (final (sessionId, metadata) in entries) {
                if (metadata != null) matches[sessionId] = metadata;
              }
            }
            return (
              profile: profile.name,
              resource: resource,
              matches: matches,
              error: null as String?,
            );
          } catch (_) {
            return (
              profile: profile.name,
              resource: resource,
              matches: <String, Map<String, dynamic>>{},
              error: 'Live status unavailable for ${profile.label}.',
            );
          }
        }),
      );
      if (_closed || generation != _activityGeneration) return;
      final discoveredNames = profiles.profiles.map((p) => p.name).toSet();
      final allProfilesVerified = ownership.every(
        (result) => result.error == null,
      );
      final items = <ProfileLiveActivity>[];
      var hidden = 0;
      for (final row in activeRows) {
        final runtimeId = row['id'] as String;
        final sessionId = row['session_key'] as String;
        final localOwners =
            <({ProfileWorkspaceData resource, ProfileChat chat})>[
              for (final resource in _resources.values)
                if (discoveredNames.contains(resource.scope.profileName))
                  for (final chat in resource._chats.values)
                    if (chat.runtime.runtimeId == runtimeId &&
                        chat._key.sessionId == sessionId)
                      (resource: resource, chat: chat),
            ];
        ProfileWorkspaceData? owner;
        String? title;
        String? source;
        if (localOwners.length == 1) {
          owner = localOwners.single.resource;
          final metadata = ownership
              .where((result) => result.resource == owner)
              .firstOrNull
              ?.matches[sessionId];
          final metadataTitle = metadata?['title'];
          final metadataSource = metadata?['source'];
          if (metadataSource is String) {
            localOwners.single.chat._source = metadataSource;
          }
          source = localOwners.single.chat._source;
          if (metadataTitle is String && metadataTitle.trim().isNotEmpty) {
            localOwners.single.chat._title = metadataTitle.trim();
          }
          title = localOwners.single.chat._title.trim();
        } else if (localOwners.isEmpty && allProfilesVerified) {
          final savedOwners = ownership
              .where((result) => result.matches.containsKey(sessionId))
              .toList();
          if (savedOwners.length == 1) {
            owner = savedOwners.single.resource;
            source =
                savedOwners.single.matches[sessionId]?['source'] as String?;
            final metadataTitle =
                savedOwners.single.matches[sessionId]?['title'];
            if (metadataTitle is String) title = metadataTitle.trim();
          }
        }
        if (owner == null) {
          hidden++;
          continue;
        }
        items.add(
          ProfileLiveActivity(
            workspace: owner.scope,
            runtimeId: runtimeId,
            sessionId: sessionId,
            source: source,
            title: title == null || title.isEmpty
                ? _fallbackSessionTitle(sessionId)
                : title,
            lastActive: (row['last_active'] as num?)?.toDouble() ?? 0,
            state: row['_activity_state'] as ProfileLiveActivityState,
            sideTasksRunning: row['side_tasks_running'] is int
                ? row['side_tasks_running'] as int
                : 0,
          ),
        );
      }
      items.sort((a, b) => b.lastActive.compareTo(a.lastActive));
      _liveActivity = List.unmodifiable(items);
      _activityProfileErrors = Map.unmodifiable({
        for (final result in ownership)
          if (result.error != null) result.profile: result.error!,
        if (hidden > 0)
          'ownership':
              'Some live sessions were hidden because their profile could not be verified.',
      });
    } catch (_) {
      if (_closed || generation != _activityGeneration) return;
      _liveActivity = const [];
      _activityProfileErrors = const {
        'server': 'Live status could not be loaded.',
      };
    } finally {
      // Publish canonical activity immediately, while the existing explicit
      // refresh feedback remains active until detached reads also settle.
      if (!_closed && generation == _activityGeneration) _changed();
      await detachedRefresh;
      if (!_closed && generation == _activityGeneration) {
        _activityLoading = false;
        _changed();
      }
    }
  }

  /// Profile navigation always enters that profile's root tree, never a stale
  /// project or chat retained from an earlier visit. Running owners are kept.
  Future<void> navigateProfile(String name) async {
    await switchProfile(name, resetNavigation: true);
  }

  void _invalidateSessionLoad(ProfileWorkspaceData resource) {
    resource._sessionGeneration++;
    resource._sessionsLoadingMore = false;
  }

  void _cancelOlderLoads() {
    for (final resource in _resources.values) {
      for (final chat in resource._chats.values) {
        chat.reading.cancelReads();
      }
    }
  }

  /// Read-only transcript hydration, also usable without attaching a runtime.
  Future<void> refreshHistory(
    ProfileChat chat, {
    bool propagateFailure = false,
  }) => _refreshHistory(
    chat,
    propagateFailure: propagateFailure,
    awaitContext: false,
  );

  Future<void> _refreshHistory(
    ProfileChat chat, {
    required bool propagateFailure,
    required bool awaitContext,
  }) async {
    final resource = _owned(chat);
    final key = chat._key;
    final runtimeId = chat.runtime.runtimeId;
    bool currentRead() =>
        !_closed &&
        chat._key == key &&
        chat.runtime.runtimeId == runtimeId &&
        identical(resource._chats[key.sessionId], chat) &&
        !resource.blocksSession(key.sessionId);
    final refreshed = await chat.reading.refresh(
      sessionId: key.sessionId,
      runtimeId: chat.readingInboxResult ? null : runtimeId,
      canPublish: currentRead,
      onChanged: () {
        if (!currentRead()) return;
        _changed(browserChat: key);
        if (!chat.reading.historyLoading) {
          // Optional replay can settle after refresh's final snapshot flush.
          // Persist its measured facts even inside the general update throttle.
          unawaited(_saveReadingSnapshot());
        }
      },
      propagateFailure: propagateFailure,
    );
    if (refreshed && currentRead()) {
      chat._runtime.reconcileHistoricalActivity();
      if (!chat.readingInboxResult) {
        final contextRead = refreshContext(chat);
        if (awaitContext) {
          await contextRead;
        } else {
          unawaited(contextRead);
        }
      }
      unawaited(_saveReadingSnapshot());
    }
  }

  /// A Find route captures one actual chat, segment and history revision.
  /// Its observations never become execution or live-input authority.
  ChatReadingSession openReadingSession(ProfileChat chat) =>
      ChatReadingSession(_captureChatReading(chat, ChatReadingOrigin.find));

  ProfileChat? _currentExportChat(
    ProfileChat originalChat,
    ProfileSessionKey initialKey,
  ) {
    if (_closed) return null;
    final resource = _current;
    if (resource == null) return null;
    final currentChat = resource.chat;
    if (currentChat == null) return null;
    if (!identical(_resources[currentChat._key.workspace], resource)) {
      return null;
    }
    if (!identical(resource._chats[currentChat._key.sessionId], currentChat)) {
      return null;
    }
    if (resource.blocksSession(currentChat._key.sessionId)) return null;
    final sameChat =
        identical(currentChat, originalChat) || currentChat._key == initialKey;
    return sameChat ? currentChat : null;
  }

  ConversationExportSession openExportSession(ProfileChat chat) {
    final initialKey = chat._key;
    ConversationExportCapture captureFor(ProfileChat target) =>
        ConversationExportCapture(
          source: _captureChatReading(
            target,
            ChatReadingOrigin.export,
            allowReveal: false,
          ),
          metadata: ConversationExportMetadata(
            chatTitle: target.title,
            profileName: target.key.workspace.profileName,
            projectLabel: chatProjectLabel(target),
          ),
        );

    final initial = captureFor(chat);
    return ConversationExportSession(
      source: initial.source,
      metadata: initial.metadata,
      canRecapture: () => _currentExportChat(chat, initialKey) != null,
      recapture: () {
        final target = _currentExportChat(chat, initialKey);
        return target == null ? null : captureFor(target);
      },
    );
  }

  String? chatFilesInitialDirectory(ProfileChat chat) {
    final cwd = chat._cwd?.trim();
    if (cwd != null && cwd.isNotEmpty) {
      return cwd;
    }
    final projectDir = chatProject(chat)?.directory.trim();
    if (projectDir != null && projectDir.isNotEmpty) {
      return projectDir;
    }
    return null;
  }

  ServerFilesWorkspaceSession openChatFilesWorkspace(ProfileChat chat) {
    final resource = _owned(chat);
    final filesClient = RemoteFilesClient(
      dashboard: _gatewayConnection.createFileReadClient(),
    );
    final initialDir = chatFilesInitialDirectory(chat);
    final projectLabel = chatProjectLabel(chat);
    return ServerFilesWorkspaceSession(
      repository: resource.gateway.files,
      remoteFiles: OwnedRemoteFiles(
        source: filesClient,
        profileName: chat.key.workspace.profileName,
        storedSessionId: chat.key.sessionId,
        release: filesClient.close,
      ),
      isCurrent: () =>
          !_closed &&
          identical(_resources[chat._key.workspace], resource) &&
          _isOwnedChat(chat),
      rootPath: initialDir,
      rootLabel: projectLabel.isNotEmpty ? projectLabel : chat.title,
      filePicker: pickServerUploadFile,
    );
  }

  ServerFilesWorkspaceSession openProjectFilesWorkspace(
    WorkspaceScope scope, {
    String? initialDirectory,
    String? projectName,
  }) {
    if (_closed ||
        scope.connectionId != connection.id ||
        scope.connectionIdentity != connectionIdentity) {
      throw StateError('This workspace controller is closed.');
    }
    final resource = _resource(scope.profileName);
    final filesClient = RemoteFilesClient(
      dashboard: _gatewayConnection.createFileReadClient(),
    );
    final trimmedDir = initialDirectory?.trim();
    return ServerFilesWorkspaceSession(
      repository: resource.gateway.files,
      remoteFiles: OwnedRemoteFiles(
        source: filesClient,
        profileName: scope.profileName,
        storedSessionId: null,
        release: filesClient.close,
      ),
      isCurrent: () => !_closed && identical(_resources[scope], resource),
      rootPath: trimmedDir != null && trimmedDir.isNotEmpty ? trimmedDir : null,
      rootLabel: projectName,
      filePicker: pickServerUploadFile,
    );
  }

  ChatReadingSource _captureChatReading(
    ProfileChat chat,
    ChatReadingOrigin origin, {
    bool Function()? isVisitCurrent,
    bool allowReveal = true,
  }) {
    final visit = _WorkspaceChatReading(
      this,
      _owned(chat),
      chat,
      ++_readingRequestGeneration,
      origin,
    );
    return ChatReadingSource(
      read: visit.read,
      isCurrent: () => visit.current && (isVisitCurrent?.call() ?? true),
      changes: this,
      reveal: allowReveal ? visit.show : null,
    );
  }

  _ChatReadingWindow? _readingWindow(ProfileChat chat) {
    final window = _activeReadingWindow;
    if (window != null && !window.source._ownsHistory) {
      _activeReadingWindow = null;
      return null;
    }
    return window != null &&
            identical(window.source.chat, chat) &&
            window.source._sameHistory
        ? window
        : null;
  }

  ChatReadingFocus? readingFocus(ProfileChat chat) {
    final window = _readingWindow(chat);
    return window?.focus;
  }

  /// Existing transcript grouping consumes the reading owner's immutable rows.
  /// Find's observation and selection interface never exposes these maps.
  List<Map<String, dynamic>>? nearbyReadingMessages(ProfileChat chat) =>
      _readingWindow(chat)?.page.rows;

  /// A closing viewport can release only the exact focus it rendered.
  void releaseReadingFocus(ChatReadingFocus focus) {
    if (!identical(_activeReadingWindow?.focus, focus)) {
      return;
    }
    _activeReadingWindow = null;
    if (!_closed) {
      _changed();
    }
  }

  void backToLatest(ProfileChat chat) {
    if (_closed || !identical(_current?.chat, chat)) {
      return;
    }
    final clearedJump = _timelineJumpBusy?.key == chat._key;
    if (clearedJump) {
      ++_timelineJumpGeneration;
      _timelineJumpBusy = null;
    }
    if (_readingWindow(chat) == null) {
      if (clearedJump) _changed();
      return;
    }
    chat.reading.recordReading(null);
    _activeReadingWindow = null;
    _changed();
  }

  /// Read-only cached timeline prompt index for [chat]. Quietly populates from
  /// stock `GET /api/sessions/{id}/timeline` once saved history is available.
  List<TimelineRailEntry> timelineEntriesFor(ProfileChat chat) {
    if (_closed || !_isOwnedChat(chat)) return const [];
    final sessionId = chat.reading.historySessionId ?? chat._key.sessionId;
    if (sessionId.isEmpty) return const [];
    final key = (chat._key, sessionId, chat.reading.historyGeneration);
    final cached = _timelineIndices[key];
    final newestSavedUserRowId = _newestSavedUserRowId(chat.reading.messages);
    final retryAfter = _timelineRetryAfter[key];
    final retryAllowed = retryAfter == null || !_now().isBefore(retryAfter);
    final hasSavedHistory =
        chat.reading.hasOlderHistory ||
        chat.reading.messages.isNotEmpty ||
        cached != null;
    final needsRefresh =
        cached == null ||
        (!cached.hasMore &&
            newestSavedUserRowId != null &&
            newestSavedUserRowId > cached.observedUserRowId);
    final shouldFetch =
        chat.reading.historyAvailable &&
        hasSavedHistory &&
        !_timelineInflight.contains(key) &&
        !_timelineUnsupported.contains(key) &&
        retryAllowed &&
        needsRefresh;
    if (shouldFetch) {
      unawaited(
        _loadTimelineIndex(
          chat,
          sessionId,
          key,
          cached,
          requestedUserRowId: newestSavedUserRowId,
        ),
      );
    }
    return cached?.entries ?? const [];
  }

  int? timelineJumpRowId(ProfileChat chat) =>
      _timelineJumpBusy?.key == chat._key ? _timelineJumpBusy!.rowId : null;

  bool timelineJumping(ProfileChat chat) => timelineJumpRowId(chat) != null;

  /// Jump to an archived or cross-window timeline prompt via stock
  /// `GET /api/sessions/{id}/messages/around`. Returns null on success or
  /// retirement, or a readable error message on failure.
  Future<String?> jumpToTimelinePrompt(
    ProfileChat chat,
    TimelineRailEntry entry,
  ) => jumpToMessage(chat, rowId: entry.rowId);

  /// Jump to a specific message in [chat] by durable [rowId] or [messageId]
  /// (used by quote-reply headers and forked chat branch-point cues).
  /// Returns null on success or retirement, or a readable error message.
  Future<String?> jumpToMessage(
    ProfileChat chat, {
    int? rowId,
    String? messageId,
  }) async {
    if (_closed || !_isOwnedChat(chat)) return null;
    int? resolvedRowId = rowId != null && rowId > 0 ? rowId : null;
    final trimmedMessageId = messageId?.trim();
    if (resolvedRowId == null &&
        trimmedMessageId != null &&
        trimmedMessageId.isNotEmpty) {
      final match = chat.reading.messages.where((row) {
        if (row['id']?.toString() == trimmedMessageId ||
            row['row_id']?.toString() == trimmedMessageId) {
          return true;
        }
        if (readingMessageUid(row) == trimmedMessageId) return true;
        final subId = answerMessageDisplayMetadata(row)['submission_id'];
        return subId is String && subId == trimmedMessageId;
      }).firstOrNull;
      if (match == null) {
        return "Couldn't find that message in the loaded conversation.";
      }
      final matchId = answerMessageId(match);
      if (matchId != null && matchId > 0) {
        resolvedRowId = matchId;
      } else {
        ++_timelineJumpGeneration;
        _timelineJumpBusy = null;
        _activeReadingWindow = null;
        chat.reading.recordReading(
          TranscriptBookmark(
            messageId: chat.reading.messagePresentationId(match),
            fraction: 0,
            alignment: 0.02,
          ),
        );
        _changed();
        return null;
      }
    }
    if (resolvedRowId == null || resolvedRowId < 1) return null;

    // If the target row is already in the live tail, return to live history
    // anchored directly at that row without issuing a redundant network read.
    final inLiveTail = chat.reading.messages.any(
      (row) => row['id'] == resolvedRowId || row['row_id'] == resolvedRowId,
    );
    if (inLiveTail) {
      ++_timelineJumpGeneration;
      _timelineJumpBusy = null;
      _activeReadingWindow = null;
      chat.reading.recordReading(
        TranscriptBookmark(
          messageId: resolvedRowId,
          fraction: 0,
          alignment: 0.02,
        ),
      );
      _changed();
      return null;
    }

    final resource = _owned(chat);
    final sessionId = chat.reading.historySessionId ?? chat._key.sessionId;
    final historyGeneration = chat.reading.historyGeneration;
    final jumpGeneration = ++_timelineJumpGeneration;
    final readingGeneration = ++_readingRequestGeneration;
    _timelineJumpBusy = (key: chat._key, rowId: resolvedRowId);
    _changed();

    try {
      final page = await resource.gateway.sessionMessagesAround(
        sessionId,
        rowId: resolvedRowId,
        limit: 120,
        toolPreviewChars: 4096,
      );
      final stillCurrent =
          !_closed &&
          jumpGeneration == _timelineJumpGeneration &&
          identical(_current?.chat, chat) &&
          chat.reading.historyGeneration == historyGeneration &&
          (chat.reading.historySessionId ?? chat._key.sessionId) == sessionId;
      if (!stillCurrent) {
        return null;
      }
      _timelineJumpBusy = null;
      if (!page.rows.any(
        (row) => row['id'] == resolvedRowId || row['row_id'] == resolvedRowId,
      )) {
        _changed();
        return "Couldn't jump to that message. It may no longer exist in saved history.";
      }
      final visit = _WorkspaceChatReading(
        this,
        resource,
        chat,
        readingGeneration,
        ChatReadingOrigin.timeline,
      );
      _activeReadingWindow = _ChatReadingWindow(
        visit,
        SavedHistoryWindow(
          sessionId: page.sessionId,
          rows: page.rows,
          offset: page.offset,
        ),
        resolvedRowId,
      );
      _changed();
      return null;
    } catch (_) {
      if (!_closed && jumpGeneration == _timelineJumpGeneration) {
        _timelineJumpBusy = null;
        _changed();
        return "Couldn't jump to that message. Check the Hermes connection, then try again.";
      }
      return null;
    }
  }

  /// Active quote-reply target staged for [chat]'s composer, if any.
  MessageReplyQuote? replyingTo(ProfileChat chat) =>
      _isOwnedChat(chat) ? chat._replyingTo : null;

  /// Sets or clears the quote-reply target staged for [chat]'s composer.
  void setReplyingTo(ProfileChat chat, MessageReplyQuote? quote) {
    if (_closed || !_isOwnedChat(chat)) return;
    final clearedRemote = quote != null && chat.composer.remoteFollowUp != null;
    if (chat._replyingTo == quote && !clearedRemote) return;
    chat._replyingTo = quote;
    if (clearedRemote && !chat.readingInboxResult) {
      unawaited(chat.composer.clearRemoteFollowUp().catchError((Object _) {}));
    }
    _changed(saveReading: false);
    _composerChanges.notifyListeners();
  }

  /// Clears any staged quote-reply target on [chat].
  void clearReplyingTo(ProfileChat chat) => setReplyingTo(chat, null);

  /// Active Wing-owned remote-agent follow-up context staged for [chat]'s
  /// composer, if any. Never serialized into vanilla Hermes `reply_to`.
  RemoteFollowUpContext? remoteFollowUp(ProfileChat chat) =>
      _isOwnedChat(chat) ? chat.composer.remoteFollowUp : null;

  /// Sets or clears the remote-agent follow-up context staged for [chat]'s
  /// composer and persists it via [ComposerSession].
  Future<void> setRemoteFollowUp(
    ProfileChat chat,
    RemoteFollowUpContext? followUp,
  ) async {
    if (_closed || !_isOwnedChat(chat)) return;
    final clearedReply = followUp != null && chat._replyingTo != null;
    if (chat.composer.remoteFollowUp == followUp && !clearedReply) return;
    if (clearedReply) {
      chat._replyingTo = null;
    }
    if (!chat.readingInboxResult) {
      await chat.composer.setRemoteFollowUp(followUp);
    }
    if (_closed || !_isOwnedChat(chat)) return;
    _changed(saveReading: false);
    _composerChanges.notifyListeners();
  }

  /// Clears any staged remote-agent follow-up context on [chat].
  Future<void> clearRemoteFollowUp(ProfileChat chat) =>
      setRemoteFollowUp(chat, null);

  /// Adds a user-selected text citation inline at [offset] in [chat]'s
  /// composer draft and returns the resulting cursor offset.
  Future<int?> addCitation(
    ProfileChat chat,
    String rawText, {
    int? offset,
  }) async {
    if (_closed || !_isOwnedChat(chat) || chat.readingInboxResult) {
      return null;
    }
    final cursor = await chat.composer.addCitation(rawText, offset: offset);
    if (cursor != null && !_closed && _isOwnedChat(chat)) {
      _composerChanges.notifyListeners();
    }
    return cursor;
  }

  /// Removes a staged inline citation [id] from [chat]'s composer draft and
  /// returns the resulting cursor offset.
  Future<int?> removeCitation(ProfileChat chat, String id) async {
    if (_closed || !_isOwnedChat(chat) || chat.readingInboxResult) return null;
    final cursor = await chat.composer.removeCitation(id);
    if (!_closed && _isOwnedChat(chat)) {
      _composerChanges.notifyListeners();
    }
    return cursor;
  }

  /// Updates the optional note attached to staged citation [id] on [chat].
  Future<void> updateCitationNote(
    ProfileChat chat,
    String id,
    String? note,
  ) async {
    if (_closed || !_isOwnedChat(chat) || chat.readingInboxResult) return;
    await chat.composer.updateCitationNote(id, note);
    if (!_closed && _isOwnedChat(chat)) {
      _composerChanges.notifyListeners();
    }
  }

  void _scheduleProviderAuthStatusRefresh(ProfileWorkspaceData resource) {
    if (_closed || resource._authStatusRequestedForConnection) return;
    resource._authStatusRequestedForConnection = true;
    unawaited(
      refreshProviderAuthStatus(profile: resource.scope.profileName).catchError(
        (Object _) {
          resource._authStatusRequestedForConnection = false;
          return null;
        },
      ),
    );
  }

  /// Queries `provider.auth.status` for [profile] (defaults to active profile).
  Future<List<ProviderAuthHealth>?> refreshProviderAuthStatus({
    String? profile,
  }) async {
    if (_closed) return null;
    final targetProfile = profile?.trim().isNotEmpty == true
        ? profile!.trim()
        : (current?.scope.profileName ?? 'default');
    final items = await _providerAuthHealth.loadStatus(profile: targetProfile);
    if (items != null && !_closed) {
      if (_onProviderAuthSnapshot case final onSnapshot?) {
        onSnapshot(connection.id, targetProfile, items);
      } else {
        for (final item in items) {
          _onProviderAuthChanged?.call(
            connection.id,
            item,
            profileName: targetProfile,
          );
        }
      }
    }
    return items;
  }

  /// Refreshes OAuth credentials for [provider] via `provider.auth.refresh`
  /// and forwards updated health to the registered auth observer.
  Future<ProviderAuthRefreshOutcome> refreshProviderAuth(
    String provider, {
    String? profile,
  }) async {
    final targetProfile = profile?.trim().isNotEmpty == true
        ? profile!.trim()
        : (current?.scope.profileName ?? 'default');
    final outcome = await _providerAuthHealth.refreshProviderAuth(
      provider,
      profile: targetProfile,
    );
    if (!_closed && outcome.health != null) {
      _onProviderAuthChanged?.call(
        connection.id,
        outcome.health!,
        profileName: targetProfile,
      );
    }
    return outcome;
  }

  bool _isOwnedChat(ProfileChat chat) {
    final resource = _resources[chat._key.workspace];
    return resource != null &&
        identical(resource._chats[chat._key.sessionId], chat) &&
        !resource.blocksSession(chat._key.sessionId);
  }

  int? _newestSavedUserRowId(List<Map<String, dynamic>> rows) {
    for (var i = rows.length - 1; i >= 0; i--) {
      final row = rows[i];
      if (row['role'] == 'user' && row['id'] is int && (row['id'] as int) > 0) {
        return row['id'] as int;
      }
    }
    return null;
  }

  Future<void> _loadTimelineIndex(
    ProfileChat chat,
    String sessionId,
    Object cacheKey,
    _CachedTimelineIndex? previous, {
    required int? requestedUserRowId,
  }) async {
    _timelineInflight.add(cacheKey);
    try {
      if (_closed || !_isOwnedChat(chat)) return;
      final resource = _owned(chat);
      final afterRowId = previous?.nextCursor ?? previous?.lastRowId ?? 0;
      final page = await resource.gateway.sessionTimeline(
        sessionId,
        limit: 500,
        afterRowId: afterRowId,
      );
      if (_closed ||
          !_isOwnedChat(chat) ||
          (chat.reading.historySessionId ?? chat._key.sessionId) != sessionId) {
        return;
      }
      final byId = <int, TimelineRailEntry>{
        for (final entry in previous?.entries ?? const <TimelineRailEntry>[])
          if (entry.rowId != null) entry.rowId!: entry,
      };
      for (final entry in page.entries) {
        if (entry.rowId != null) {
          byId[entry.rowId!] = entry;
        }
      }
      final entries = List<TimelineRailEntry>.unmodifiable(byId.values);
      var maxRowId = previous?.lastRowId;
      for (final entry in entries) {
        final rowId = entry.rowId;
        if (rowId != null && (maxRowId == null || rowId > maxRowId)) {
          maxRowId = rowId;
        }
      }
      final observedUserRowId = math.max(
        previous?.observedUserRowId ?? 0,
        math.max(requestedUserRowId ?? 0, maxRowId ?? 0),
      );
      _timelineRetryAfter.remove(cacheKey);
      _timelineIndices.remove(cacheKey);
      _timelineIndices[cacheKey] = _CachedTimelineIndex(
        entries: entries,
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
        lastRowId: maxRowId,
        observedUserRowId: observedUserRowId,
      );
      while (_timelineIndices.length > _maxTimelineCaches) {
        _timelineIndices.remove(_timelineIndices.keys.first);
      }
      _changed();
    } on DashboardHttpException catch (error) {
      if (const {404, 405, 501}.contains(error.statusCode)) {
        _timelineUnsupported.add(cacheKey);
      } else {
        _timelineRetryAfter[cacheKey] = _now().add(_timelineRetryDelay);
      }
    } catch (_) {
      // Transient failures retry after cooldown; unsupported servers fall back quietly.
      _timelineRetryAfter[cacheKey] = _now().add(_timelineRetryDelay);
    } finally {
      _timelineInflight.remove(cacheKey);
    }
  }

  Future<ProfileHistoryPage> savedHistoryPage(
    ProfileChat chat, {
    int offset = 0,
    String? beforeCursor,
  }) {
    _owned(chat);
    return chat.reading.savedPage(
      chat.reading.historySessionId ?? chat._key.sessionId,
      offset: offset,
      beforeCursor: beforeCursor,
    );
  }

  String _interactiveAnswerPath(String sessionId, String id) {
    if (interactiveAnswerId({'id': id}, id) == null) {
      throw const FormatException('Invalid interactive answer reference');
    }
    return 'plugins/wing/answers/v1/${Uri.encodeComponent(sessionId)}/$id';
  }

  List<String> _interactiveAnswerSessionCandidates(
    ProfileChat chat,
    String id,
  ) {
    final candidates = <String>[];
    void add(String? sessionId) {
      if (sessionId != null &&
          sessionId.isNotEmpty &&
          !candidates.contains(sessionId)) {
        candidates.add(sessionId);
      }
    }

    add(_interactiveAnswerSessionIds[(chat.key, id)]);
    add(chat.reading.historySessionId);
    add(chat.runtime.runtimeId);
    add(chat.key.sessionId);
    return candidates;
  }

  void _rememberInteractiveAnswerSession(
    ProfileSessionKey key,
    String id,
    String sessionId,
  ) {
    final cacheKey = (key, id);
    _interactiveAnswerSessionIds.remove(cacheKey);
    _interactiveAnswerSessionIds[cacheKey] = sessionId;
    while (_interactiveAnswerSessionIds.length >
        _maxInteractiveAnswerSessionCache) {
      _interactiveAnswerSessionIds.remove(
        _interactiveAnswerSessionIds.keys.first,
      );
    }
  }

  Future<InteractiveAnswer> readInteractiveAnswer(
    ProfileChat chat,
    String id,
  ) async {
    final resource = _owned(chat);
    final candidates = _interactiveAnswerSessionCandidates(chat, id);
    DashboardHttpException? lastNotFound;
    for (final sessionId in candidates) {
      try {
        final result = await resource.gateway.read(
          _interactiveAnswerPath(sessionId, id),
        );
        _rememberInteractiveAnswerSession(chat.key, id, sessionId);
        return InteractiveAnswer.fromJson(id, result);
      } on DashboardHttpException catch (error) {
        if (error.statusCode == 404) {
          lastNotFound = error;
          continue;
        }
        rethrow;
      }
    }
    throw lastNotFound ??
        const FormatException('Missing interactive answer session');
  }

  Future<void> sendInteractiveAnswer(
    ProfileChat chat,
    String id,
    Map<String, dynamic> event,
  ) async {
    final resource = _commandOwner(chat);
    final runtime = chat.runtime.runtimeId;
    final key = chat.key;
    final candidates = _interactiveAnswerSessionCandidates(chat, id);
    final gateway = resource.gateway;
    bool current() =>
        !_closed &&
        _current?.chat == chat &&
        !chat.readingInboxResult &&
        chat.readOnlyReason == null &&
        !chat.attachmentBlocked &&
        chat.key == key &&
        chat.runtime.runtimeId == runtime &&
        gateway.canonical.session(runtime) != null;
    void requireCurrent() {
      if (!current()) {
        throw StateError('Reopen this chat to send your choices.');
      }
      _commandOwner(chat);
    }

    requireCurrent();
    Map<String, dynamic>? recorded;
    String? ownerPath;
    DashboardHttpException? lastNotFound;
    for (final sessionId in candidates) {
      final candidatePath = _interactiveAnswerPath(sessionId, id);
      try {
        recorded = await gateway.postOwned(
          '$candidatePath/action',
          event,
          canDispatch: current,
          onDispatched: () {},
        );
        ownerPath = candidatePath;
        _rememberInteractiveAnswerSession(key, id, sessionId);
        break;
      } on DashboardHttpException catch (error) {
        if (error.statusCode == 404) {
          lastNotFound = error;
          continue;
        }
        rethrow;
      }
    }
    if (recorded == null || ownerPath == null) {
      throw lastNotFound ??
          const FormatException('Missing interactive answer session');
    }
    final text = recorded['text'];
    if (recorded['submission_id'] != id ||
        text is! String ||
        text.isEmpty ||
        recorded['event']?['action']?['surfaceId'] != id) {
      throw const FormatException('Unexpected interactive answer receipt');
    }
    if (recorded['admission_id'] is String) return;
    requireCurrent();
    final sequence = gateway.canonical.session(runtime)!.sequence;
    // Identical persisted choices keep one canonical submission through lost receipts.
    final receipt = await gateway.submitPrompt(
      sessionId: runtime,
      submissionId: id,
      text: text,
    );
    await gateway.postOwned(
      '$ownerPath/receipt',
      {'admission_id': receipt.id},
      canDispatch: current,
      onDispatched: () {},
    );
    if (!_closed && chat.key == key && chat.runtime.runtimeId == runtime) {
      gateway.canonical.admission(
        receipt,
        inputId: id,
        text: text,
        observedSequence: sequence,
      );
      _observeCanonicalPending(chat);
      _changed();
    }
  }

  Future<List<GitReviewWorktree>> readGitWorktrees(ProfileChat chat) async {
    final resource = _owned(chat);
    final read = _captureResume(resource, chat, startRead: false);
    final runtime = chat.runtime.runtimeId;
    final authority = resource.gateway.canonical.session(runtime);
    final response = await resource.gateway.call('session.worktrees', {
      'session_id': runtime,
    });
    final current = resource.gateway.canonical.session(runtime);
    if (!read.current() ||
        current?.authorityEpoch != authority?.authorityEpoch ||
        current?.replayEpoch != authority?.replayEpoch) {
      throw StateError('This conversation changed. Reopen Git review.');
    }
    final worktrees = GitReviewWorktree.decode(response);
    chat._worktrees = worktrees;
    chat._worktreesRevision++;
    _changed();
    return worktrees;
  }

  Future<EmailDraft> readEmailDraft(
    ProfileChat chat,
    EmailDraftReference reference,
  ) async {
    _owned(chat);
    final profile = chat.key.workspace.profileName;
    final client = _gatewayConnection.createDashboardReadClient();
    try {
      final data = await client.apiGet(
        'plugins/wing/drafts/v1/${reference.id}/versions/${reference.version}',
        queryParameters: {'profile': profile},
      );
      return EmailDraft.fromJson(reference, data);
    } finally {
      client.close();
    }
  }

  Future<TranscriptToolResult> readFullToolOutput(
    ProfileChat chat,
    TranscriptToolResult preview,
  ) async {
    final resource = _owned(chat);
    final key = chat.key;
    final stored = chat.reading.historySessionId;
    final id = preview.id;
    if (!preview.outputPreview || id is! int || stored == null) {
      throw StateError('This tool has no saved output to load.');
    }
    final row = await resource.gateway.savedToolOutput(stored, id);
    if (_closed ||
        !identical(_resources[key.workspace], resource) ||
        !identical(resource._chats[key.sessionId], chat) ||
        chat.key != key ||
        chat.reading.historySessionId != stored ||
        resource.blocksSession(key.sessionId)) {
      throw StateError('The conversation changed while loading tool output.');
    }
    return preview.withFullOutput(row);
  }

  TranscriptResourceSession traceResources(ProfileSessionKey key) {
    final resource = _resources[key.workspace];
    if (_closed || !owns(key) || resource == null) {
      throw StateError('This trace workspace is closed.');
    }
    final chat = resource._chats[key.sessionId];
    final files = RemoteFilesClient(
      dashboard: _gatewayConnection.createFileReadClient(),
    );
    final runtime = chat?.runtime.runtimeId;
    return TranscriptResourceSession(
      checkpoint: chat == null || runtime == null || _current?.chat != chat
          ? null
          : (method, params) async {
              void requireCurrent() {
                if (_current?.chat != chat ||
                    chat.key != key ||
                    chat.runtime.runtimeId != runtime ||
                    !identical(_commandOwner(chat), resource)) {
                  throw StateError('The owning chat changed.');
                }
              }

              requireCurrent();
              final result = await resource.gateway.call(method, {
                ...params,
                'session_id': runtime,
              });
              requireCurrent();
              return result;
            },
      files: OwnedRemoteFiles(
        source: files,
        profileName: key.workspace.profileName,
        storedSessionId: key.sessionId,
        release: files.close,
      ),
      // Mounted chats retain their authoritative reading workflow, including
      // a live turn whose rows are not durable yet. Child visits stay passive.
      readHistory: chat == null
          ? (offset, cursor) => resource.gateway.history(
              key.sessionId,
              offset: offset,
              beforeCursor: cursor,
              inlineImages: false,
            )
          : (offset, cursor) =>
                savedHistoryPage(chat, offset: offset, beforeCursor: cursor),
      createSkillReader: resource.gateway.skillReader,
      openItemsReading: chat == null
          ? null
          : (isVisitCurrent) => _captureChatReading(
              chat,
              ChatReadingOrigin.item,
              isVisitCurrent: isVisitCurrent,
            ),
    );
  }

  /// Opens a connection-wide Routines session across all profiles on this server.
  ConnectionScheduledTasksSession openRoutinesSession({
    String? initialProfile,
  }) => ConnectionScheduledTasksSession(
    server: administration(),
    preferences: preferences,
    initialProfile: initialProfile,
  );

  /// Opens a bounded cross-chat Library session over observed chats on this server.
  WorkspaceLibrarySession openLibrarySession({
    String? initialProfile,
    required Future<void> Function(LibraryItem) onOpenSourceMessage,
  }) {
    if (_closed) {
      throw StateError('This workspace controller is closed.');
    }
    return WorkspaceLibrarySession(
      source: _WorkspaceLibrarySource(this, onOpenSourceMessage),
      initialProfile: initialProfile,
    );
  }

  /// Jumps the active chat reading window to a saved row ID when present in
  /// recent saved history pages.
  Future<bool> revealSavedRow(ProfileChat chat, int rowId) async {
    final source = _captureChatReading(chat, ChatReadingOrigin.item);
    ChatReadingContinuation? cursor;
    for (var pageIndex = 0; pageIndex < 4 && source.current; pageIndex++) {
      final page = await source.load(cursor);
      final position = page.positionFor(rowId);
      if (position != null) return source.show(position);
      cursor = page.next;
      if (cursor == null) break;
    }
    return false;
  }

  /// Opens a live account-report visit for [chat]. Follows route, runtime and
  /// reconnect updates for the same chat while retiring only if the chat or
  /// profile itself departs.
  ChatAccountUsageSession openAccountUsage(ProfileChat chat) {
    final resource = _owned(chat);
    final key = chat.key;
    ChatAccountUsageRoute? observe() {
      if (_closed ||
          !identical(_current, resource) ||
          !identical(resource.chat, chat) ||
          !identical(_resources[key.workspace], resource) ||
          !identical(resource._chats[key.sessionId], chat) ||
          resource.blocksSession(key.sessionId) ||
          chat.key != key) {
        return null;
      }
      final runtime = chat.runtime.runtimeId;
      final now = resource.gateway.canonical.session(runtime);
      return (
        runtimeId: runtime,
        model: chat.model,
        provider: chat.provider,
        title: chat.title,
        ready: !resource.gateway.canonical.needsSnapshot(runtime),
        replayEpoch: now?.replayEpoch,
        authorityEpoch: now?.authorityEpoch,
      );
    }

    return ChatAccountUsageSession(this, observe, (runtimeId) async {
      final current = observe();
      if (current == null || !current.ready || current.runtimeId != runtimeId) {
        throw StateError('Account report route updated');
      }
      return ChatAccountUsage.fromJson(
        await resource.gateway.call('session.account_usage', {
          'session_id': runtimeId,
        }),
      );
    });
  }

  /// Captures the chat's workspace gateway for reading live profile quotas.
  ProfileQuotaSession openProfileQuotaSession(ProfileChat chat) {
    final resource = _owned(chat);
    final profileName = chat.key.workspace.profileName;
    return ProfileQuotaSession(
      profiles: [profileName],
      cacheKey: '${chat.key.workspace.connectionIdentity}:$profileName',
      readModelOptions: (_, {required refresh}) =>
          resource.gateway.read('model/options'),
      readPickerUsage: (_) =>
          resource.gateway.read('model/options', const {'picker_usage': '1'}),
      readQuotaHistory: (_, {required days}) =>
          resource.gateway.optionalWingQuotaHistory(days: days),
    );
  }

  Future<void> refreshContext(
    ProfileChat chat, {
    bool userInitiated = false,
  }) async {
    if (_closed || chat.runtime.offline) return;
    final resource = _owned(chat);
    final key = chat._key;
    final gateway = resource.gateway;
    final runtime = chat.runtime.runtimeId;
    final generation = ++chat._contextGeneration;
    final usageRevision = chat._contextUsageRevision;
    chat._contextExplicitRefresh = userInitiated || chat.contextRefreshPending;
    chat._contextLoading = true;
    _changed();
    ContextOccupancy? value;
    PromptCacheWindow? cache;
    String? error;
    try {
      final observations = await Future.wait([
        gateway.call('session.context_breakdown', {'session_id': runtime}),
        gateway.call('session.stats', {'session_id': runtime}),
      ]);
      cache = PromptCacheWindow.fromJson(observations[0]['prompt_cache']);
      value = ContextOccupancy.fromJson(
        _contextUsage({
          ...observations[0],
          ...observations[1],
          'config_context_length': observations[1]['config_context_length'],
        }),
      );
    } catch (_) {
      error = 'Couldn’t load the context breakdown.';
    }
    if (_closed ||
        chat._key != key ||
        !identical(resource._chats[key.sessionId], chat) ||
        chat.runtime.runtimeId != runtime ||
        chat._contextGeneration != generation) {
      return;
    }
    if (error == null) {
      // Usage streams independently of this read. Accept the category estimate
      // without rolling newer totals back to when the request started.
      chat._context = chat._contextUsageRevision == usageRevision
          ? value
          : chat._context?.withCategories(value?.categories ?? const []);
      chat._promptCache = cache;
    }
    chat._contextLoading = false;
    chat._contextError = error;
    _changed();
  }

  Future<void> refreshSubagents(ProfileChat chat) async {
    final resource = _owned(chat);
    final runtime = chat.runtime.runtimeId;
    final turn = chat._runtime.turnRevision;
    final revision = chat._subagentsRevision;
    final before = chat._subagents;
    final loadGeneration = ++chat._subagentsLoadGeneration;
    chat._subagentsLoading = true;
    _changed();
    try {
      final response = await resource.gateway.call('subagent.list', {
        'session_id': runtime,
      });
      if (!_subagentReadIsCurrent(
        resource,
        chat,
        runtime,
        revision,
        before,
        loadGeneration,
      )) {
        return;
      }
      final raw = response['subagents'];
      if (raw is! List) throw const FormatException('Missing subagent list');
      final snapshot = <GatewaySubagentActivity>[];
      for (final value in raw) {
        if (value is! Map) {
          throw const FormatException('Invalid subagent row');
        }
        final item = GatewaySubagentActivity.fromSnapshot(
          Map<String, dynamic>.from(value),
        );
        if (item == null) {
          throw const FormatException('Invalid subagent row');
        }
        snapshot.add(item);
      }
      final outcomes = delegationOutcomes(response);
      final ids = <String>{};
      final next = List<GatewaySubagentActivity>.of(before);
      final duplicates = <String>{};
      for (final item in snapshot) {
        if (!ids.add(item.id)) duplicates.add(item.id);
      }
      ids.removeAll(duplicates);
      for (final item in snapshot) {
        if (duplicates.contains(item.id)) {
          outcomes.remove(item.task);
          continue;
        }
        if (chat._retiredSubagents.contains(item.run)) {
          ids.remove(item.id);
          continue;
        }
        _mergeChild(chat, next, item, turn, snapshot: true);
      }
      final seen = <DelegationTask>{};
      for (final item in next) {
        final task = item.task;
        if (task == null) continue;
        if (!seen.add(task) ||
            duplicates.contains(item.id) ||
            (ids.contains(item.id) && !item.isTerminal)) {
          outcomes.remove(task);
        }
      }
      chat._unconfirmedSubagentIds.clear();
      for (var i = 0; i < next.length; i++) {
        final item = next[i];
        if (item.isTerminal || ids.contains(item.id)) continue;
        final status = outcomes[item.task];
        if (status == null) {
          chat._unconfirmedSubagentIds.add(item.id);
        } else {
          next[i] = item.settled(status);
          chat._subagentCompletionTurns[item.run] = turn;
        }
      }
      chat._outcomes = Map.unmodifiable(outcomes);
      chat._subagentsError = null;
      chat._subagents = next;
      chat._subagentsRevision++;
    } catch (_) {
      if (_subagentReadIsCurrent(
        resource,
        chat,
        runtime,
        revision,
        before,
        loadGeneration,
      )) {
        chat._subagentsError = 'Subagents could not be refreshed.';
      }
    } finally {
      if (!_closed &&
          identical(_resources[chat._key.workspace], resource) &&
          identical(resource._chats[chat._key.sessionId], chat) &&
          chat.runtime.runtimeId == runtime &&
          chat._subagentsLoadGeneration == loadGeneration) {
        chat._subagentsLoading = false;
        _changed();
      }
    }
  }

  SubagentTimelineSession openSubagentTimeline(ProfileChat chat, String id) {
    final resource = _ownedSubagent(chat, id);
    final initial = chat.subagents.firstWhere((item) => item.id == id);
    final child = initial.childSessionId;
    final runtime = chat.runtime.runtimeId;
    final key = chat.key;
    bool current() =>
        !_closed &&
        identical(_current, resource) &&
        identical(resource.chat, chat) &&
        identical(_resources[key.workspace], resource) &&
        identical(resource._chats[key.sessionId], chat) &&
        chat.runtime.runtimeId == runtime &&
        !chat._subagents.any(
          (item) => item.id == id && item.differsFrom(initial),
        );
    final protocol = resource.gateway.canonical;
    final authority = protocol.session(runtime);
    bool admitted() =>
        current() &&
        chat.key == key &&
        !resource.blocksSession(key.sessionId) &&
        !protocol.needsSnapshot(runtime) &&
        protocol.session(runtime)?.replayEpoch == authority?.replayEpoch &&
        protocol.session(runtime)?.authorityEpoch == authority?.authorityEpoch;
    return SubagentTimelineSession(
      onOperationalError: reportOperationalError,
      scope: key.workspace,
      parentSessionId: runtime,
      subagentId: id,
      initialChildSessionId: child,
      isCurrent: admitted,
      read: (method, params) async {
        if (!admitted()) throw StateError('Subagent inspection retired');
        return resource.gateway.call(method, params);
      },
    );
  }

  Future<bool> steerSubagent(
    ProfileChat chat,
    String id,
    String text, {
    required bool Function() canDispatch,
  }) async {
    final message = text.trim();
    if (message.isEmpty) return false;
    final resource = _ownedSubagent(chat, id, active: true);
    final run = chat._subagents.firstWhere((item) => item.id == id).run;
    final runtime = chat.runtime.runtimeId;
    if (!canDispatch()) return false;
    final response = await resource.gateway.call('subagent.steer', {
      'session_id': runtime,
      'subagent_id': id,
      'text': message,
    });
    if (!_subagentTargetIsCurrent(resource, chat, runtime, run)) {
      return false;
    }
    return response['status'] == 'queued' && response['subagent_id'] == id;
  }

  Future<bool> interruptSubagent(
    ProfileChat chat,
    String id, {
    required bool Function() canDispatch,
  }) async {
    final resource = _ownedSubagent(chat, id, active: true);
    final run = chat._subagents.firstWhere((item) => item.id == id).run;
    final runtime = chat.runtime.runtimeId;
    if (!canDispatch()) return false;
    final response = await resource.gateway.call('subagent.interrupt', {
      'session_id': runtime,
      'subagent_id': id,
    });
    if (!_subagentTargetIsCurrent(resource, chat, runtime, run)) {
      return false;
    }
    return response['found'] == true && response['subagent_id'] == id;
  }

  ProfileWorkspaceData _ownedSubagent(
    ProfileChat chat,
    String id, {
    bool active = false,
  }) {
    final resource = active ? _commandOwner(chat) : _owned(chat);
    final item = chat._subagents.where((item) => item.id == id).firstOrNull;
    if (id.trim().isEmpty || item == null || (active && item.isTerminal)) {
      throw ArgumentError('Subagent does not belong to this chat');
    }
    return resource;
  }

  bool _subagentReadIsCurrent(
    ProfileWorkspaceData resource,
    ProfileChat chat,
    String runtime,
    int revision,
    List<GatewaySubagentActivity> before,
    int loadGeneration,
  ) =>
      !_closed &&
      identical(_resources[chat._key.workspace], resource) &&
      identical(resource._chats[chat._key.sessionId], chat) &&
      chat.runtime.runtimeId == runtime &&
      chat._subagentsLoadGeneration == loadGeneration &&
      chat._subagentsRevision == revision &&
      identical(chat._subagents, before);

  bool _subagentTargetIsCurrent(
    ProfileWorkspaceData resource,
    ProfileChat chat,
    String runtime,
    SubagentRun run,
  ) =>
      !_closed &&
      identical(_resources[chat._key.workspace], resource) &&
      identical(resource._chats[chat._key.sessionId], chat) &&
      chat.runtime.runtimeId == runtime &&
      chat._subagents.any((item) => item.run == run);

  static const _backgroundCommandsInlineError =
      'Could not refresh background commands.';
  static const _backgroundCommandsAlertTitle =
      'Background commands unavailable';
  static const _processOperationalPrefix = 'processes:';

  Timer? _processWatchTimer;
  (ProfileChat, String)? _processWatchTarget;
  Object? _processWatchRead;
  bool _processWatchPending = false;
  bool _processWatchPolling = false;
  final Set<ProfileSessionKey> _reportedProcessIncidentChats = {};

  String _processOperationalScope(ProfileSessionKey key) =>
      '$_processOperationalPrefix${key.workspace.profileName}:${key.sessionId}';

  String _backgroundCommandsAlertDetail(ProfileChat chat) {
    final title = chat.title.trim();
    if (title.isNotEmpty && title != 'Chat' && title != 'New chat') {
      return 'Could not refresh background terminal commands in “$title”. Open its Background tab to retry.';
    }
    return 'Could not refresh background terminal commands. Open the chat’s Background tab to retry.';
  }

  void _clearProcessOperationalError(ProfileSessionKey key) {
    _reportedProcessIncidentChats.remove(key);
    reportOperationalError(
      OperationalErrorObservation(
        connectionIdentity: connectionIdentity,
        profileName: key.workspace.profileName,
        operation: _processOperationalScope(key),
        title: _backgroundCommandsAlertTitle,
        error: null,
      ),
    );
  }

  bool _canWatchProcesses(ProfileWorkspaceData resource, ProfileChat chat) =>
      !_closed &&
      visible &&
      !chat.runtime.offline &&
      !chat.runtime.opening &&
      !chat.runtime.reconnecting &&
      !resource._recovering &&
      !resource._reconnecting &&
      connectionStatus.liveAvailable(resource.scope.profileName);

  void _syncProcessWatch() {
    final chat = notificationChat ?? _current?.chat;
    if (_reportedProcessIncidentChats.isNotEmpty) {
      final retained = {?_current?.chat?._key, ?notificationChat?._key};
      for (final key in _reportedProcessIncidentChats.toList()) {
        if (!retained.contains(key)) {
          _clearProcessOperationalError(key);
        }
      }
    }
    final resource = chat == null ? null : _resources[chat._key.workspace];
    final target =
        chat != null &&
            resource != null &&
            identical(resource._chats[chat._key.sessionId], chat) &&
            _canWatchProcesses(resource, chat)
        ? (chat, chat.runtime.runtimeId)
        : null;
    if (_processWatchPolling &&
        target != null &&
        (target.$1.processesError != null ||
            !target.$1._processes.any((process) => process.isRunning))) {
      _processWatchTimer?.cancel();
      _processWatchTimer = null;
      _processWatchPolling = false;
    }
    if (_processWatchTarget != target) {
      _processWatchTimer?.cancel();
      _processWatchTimer = null;
      _processWatchRead = null;
      _processWatchPending = false;
      _processWatchTarget = target;
      if (target != null) _queueProcessWatch(Duration.zero);
    } else if (target != null &&
        _processWatchRead == null &&
        _processWatchTimer == null &&
        !target.$1.processesLoading &&
        target.$1.processesError == null &&
        target.$1._processes.any((process) => process.isRunning)) {
      _queueProcessWatch(const Duration(seconds: 5), polling: true);
    }
  }

  // The foreground route is the only polling consumer. Events discover new
  // processes even when the current snapshot is empty; a burst costs one read.
  void _processToolSettled(ProfileChat chat) {
    if (_processWatchTarget?.$1 != chat) return;
    if (_processWatchRead != null) {
      _processWatchPending = true;
    } else {
      _processWatchTimer?.cancel();
      _processWatchTimer = null;
      _queueProcessWatch(const Duration(milliseconds: 200));
    }
  }

  void _queueProcessWatch(Duration delay, {bool polling = false}) {
    final target = _processWatchTarget;
    if (target == null || _processWatchTimer != null) return;
    _processWatchPolling = polling;
    _processWatchTimer = Timer(delay, () async {
      _processWatchPolling = false;
      _processWatchTimer = null;
      if (_closed || _processWatchTarget != target) return;
      if ((target.$1._processReads[target.$2] ?? 0) > 0) {
        _queueProcessWatch(const Duration(seconds: 5));
        return;
      }
      final read = _processWatchRead = Object();
      final future = _refreshProcesses(target.$1, quiet: true);
      target.$1._automaticProcessRead = (target.$2, future);
      await future;
      if (target.$1._automaticProcessRead?.$2 == future) {
        target.$1._automaticProcessRead = null;
      }
      if (_closed ||
          _processWatchRead != read ||
          _processWatchTarget != target) {
        return;
      }
      _processWatchRead = null;
      if (_processWatchPending) {
        _processWatchPending = false;
        _queueProcessWatch(const Duration(milliseconds: 200));
      } else {
        _syncProcessWatch();
      }
    });
  }

  Future<void> refreshProcesses(ProfileChat chat) async {
    final automatic = chat._automaticProcessRead;
    if (automatic != null && automatic.$1 == chat.runtime.runtimeId) {
      chat._explicitAutomaticProcessRead = true;
      await automatic.$2;
    } else {
      await _refreshProcesses(chat);
    }
  }

  // A destructive command needs its own accepted read. Ordinary refreshes may
  // be superseded without an error, but cannot prove the list for /stop.
  Future<bool> _refreshProcesses(
    ProfileChat chat, {
    bool requireCurrentRead = false,
    bool quiet = false,
  }) async {
    final resource = _owned(chat);
    final runtime = chat.runtime.runtimeId;
    final before = chat._processes;
    final turn = chat._runtime.turnRevision;
    final generation = ++chat._processesReadGeneration;
    final previousError = chat._processesError;
    final previousInline = chat.inlineProcessesError;
    if (quiet) chat._explicitAutomaticProcessRead = false;
    chat._processReads.update(runtime, (count) => count + 1, ifAbsent: () => 1);
    if (!quiet) {
      chat._processesLoading = true;
      // Keep failed reads actionable and the empty Background category present
      // until a fresh snapshot confirms recovery.
      _changed(saveReading: false);
    }
    try {
      final response = await resource.gateway.call('process.list', {
        'session_id': runtime,
      });
      if (!_processReadIsCurrent(resource, chat, runtime, before, generation)) {
        return !requireCurrentRead;
      }
      final raw = response['processes'];
      if (raw is! List) throw const FormatException('Missing process list');
      final next = <GatewayProcessActivity>[];
      final reported = <String>{};
      for (final value in raw) {
        if (value is! Map) {
          throw const FormatException('Invalid process row');
        }
        final process = GatewayProcessActivity.fromJson(
          Map<String, dynamic>.from(value),
        );
        if (process == null) {
          throw const FormatException('Invalid process row');
        }
        if (reported.add(process.id)) next.add(process);
      }
      chat._dismissedProcessIds.retainWhere(reported.contains);
      chat._processCompletionTurns.removeWhere(
        (id, _) => !reported.contains(id),
      );
      for (final process in next) {
        if (!process.isRunning) {
          chat._processCompletionTurns.putIfAbsent(
            process.id,
            () => chat.runtime.executionActive ? turn : -1,
          );
        }
      }
      final admitted = next
          .where((process) => !chat._dismissedProcessIds.contains(process.id))
          .toList();
      if (!listEquals(
        before.map((process) => process.observation).toList(),
        admitted.map((process) => process.observation).toList(),
      )) {
        chat._processes = admitted;
      }
      chat._processesError = null;
      chat._passiveProcessFailure = false;
      _clearProcessOperationalError(chat.key);
      return true;
    } catch (error) {
      if (_processReadIsCurrent(resource, chat, runtime, before, generation)) {
        final transportInterrupted =
            !connectionStatus.liveAvailable(resource.scope.profileName) ||
            resource._recovering ||
            resource._reconnecting ||
            chat.runtime.offline ||
            chat.runtime.opening ||
            chat.runtime.reconnecting ||
            error is JsonRpcError && error.reason == 'connection_closed';
        if (quiet &&
            !chat._explicitAutomaticProcessRead &&
            transportInterrupted) {
          return false;
        }
        chat._processesError = _backgroundCommandsInlineError;
        chat._passiveProcessFailure =
            quiet &&
            !chat._explicitAutomaticProcessRead &&
            chat.currentProcesses.isNotEmpty;
        if (quiet && !transportInterrupted) {
          _reportedProcessIncidentChats.add(chat.key);
          reportOperationalError(
            OperationalErrorObservation(
              connectionIdentity: connectionIdentity,
              profileName: chat.key.workspace.profileName,
              operation: _processOperationalScope(chat.key),
              title: _backgroundCommandsAlertTitle,
              error: _backgroundCommandsAlertDetail(chat),
            ),
          );
        }
        return false;
      }
      return !requireCurrentRead;
    } finally {
      final remainingReads = chat._processReads[runtime]! - 1;
      if (remainingReads == 0) {
        chat._processReads.remove(runtime);
      } else {
        chat._processReads[runtime] = remainingReads;
      }
      if (_processOwnerIsCurrent(resource, chat, runtime) &&
          chat._processesReadGeneration == generation) {
        chat._processesLoading = false;
        if (!quiet ||
            !identical(before, chat._processes) ||
            previousError != chat._processesError ||
            previousInline != chat.inlineProcessesError) {
          _changed(browserChat: chat.key, saveReading: false);
        }
      }
    }
  }

  Future<bool> stopProcess(
    ProfileChat chat,
    String id, {
    required bool Function() canDispatch,
  }) async {
    final resource = _commandOwner(chat);
    final runtime = chat.runtime.runtimeId;
    final process = chat._processes.where((item) => item.id == id).firstOrNull;
    if (id.isEmpty ||
        process == null ||
        !process.isRunning ||
        !chat._stoppingProcessIds.add(id)) {
      return false;
    }
    chat._processesError = null;
    chat._passiveProcessFailure = false;
    _changed();
    try {
      _commandOwner(chat);
      if (!canDispatch()) return false;
      final response = await resource.gateway.call('process.kill', {
        'session_id': runtime,
        'process_id': id,
      });
      if (!_processOwnerIsCurrent(resource, chat, runtime)) return false;
      final status = response['status'];
      final responseSessionId = response['session_id'];
      final responseProcessId = response['process_id'];
      final hasConflictingId =
          responseSessionId != null && responseSessionId != id ||
          responseProcessId != null && responseProcessId != id;
      final acknowledged = status == 'killed'
          ? responseSessionId == id && !hasConflictingId
          : status == 'already_exited' && !hasConflictingId;
      if (!acknowledged) {
        chat._processesError =
            'The server did not confirm that the process stopped.';
        _changed();
        return false;
      }
      final refreshed = await _refreshProcesses(chat);
      if (!_processOwnerIsCurrent(resource, chat, runtime)) return false;
      if (!refreshed) {
        chat._processesError =
            'The process stop was acknowledged, but the process list could not be refreshed.';
        _changed();
      }
      return true;
    } catch (_) {
      if (_processOwnerIsCurrent(resource, chat, runtime)) {
        chat._processesError =
            'Stop could not be confirmed. Refresh before trying again.';
        _changed();
      }
      return false;
    } finally {
      chat._stoppingProcessIds.remove(id);
      if (_processOwnerIsCurrent(resource, chat, runtime)) _changed();
    }
  }

  void dismissProcess(ProfileChat chat, String id) {
    _owned(chat);
    final process = chat._processes.where((item) => item.id == id).firstOrNull;
    if (process == null || process.isRunning) return;
    chat._dismissedProcessIds.add(id);
    chat._processes = chat._processes.where((item) => item.id != id).toList();
    chat._processesReadGeneration++;
    chat._processesLoading = false;
    _changed();
  }

  bool _processOwnerIsCurrent(
    ProfileWorkspaceData resource,
    ProfileChat chat,
    String runtime,
  ) =>
      !_closed &&
      identical(_resources[chat._key.workspace], resource) &&
      identical(resource._chats[chat._key.sessionId], chat) &&
      chat.runtime.runtimeId == runtime;

  bool _processReadIsCurrent(
    ProfileWorkspaceData resource,
    ProfileChat chat,
    String runtime,
    List<GatewayProcessActivity> source,
    int generation,
  ) =>
      _processOwnerIsCurrent(resource, chat, runtime) &&
      identical(chat._processes, source) &&
      chat._processesReadGeneration == generation;

  Future<void> refreshSessionControl(ProfileChat chat) async {
    final resource = _owned(chat);
    final runtime = chat.runtime.runtimeId;
    final eventRevision = chat._sessionControlEventRevision;
    final generation = ++chat._sessionControlGeneration;
    chat._sessionControlReadAttempted = true;
    chat._sessionControlLoading = true;
    _changed();
    try {
      final response = await resource.gateway.call('session.control.read', {
        'session_id': runtime,
      });
      if (!_processOwnerIsCurrent(resource, chat, runtime) ||
          chat._sessionControlGeneration != generation ||
          chat._sessionControlEventRevision != eventRevision) {
        return;
      }
      final snapshot = SessionControlSnapshot.parse(response);
      if (snapshot == null) {
        throw const FormatException('Invalid session control response');
      }
      chat._sessionControl = snapshot;
      chat._sessionControlError = null;
    } catch (_) {
      if (_processOwnerIsCurrent(resource, chat, runtime) &&
          chat._sessionControlGeneration == generation &&
          chat._sessionControlEventRevision == eventRevision) {
        chat._sessionControlError = 'Could not refresh session controls.';
      }
    } finally {
      if (_processOwnerIsCurrent(resource, chat, runtime) &&
          chat._sessionControlGeneration == generation) {
        chat._sessionControlLoading = false;
        _changed();
      }
    }
  }

  Future<bool> controlSession(
    ProfileChat chat,
    SessionControlAction action, {
    required bool Function() canDispatch,
    Map<String, dynamic> args = const <String, dynamic>{},
  }) async {
    final resource = _commandOwner(chat);
    if (chat._sessionControlWorking) return false;
    final requestArgs = Map<String, dynamic>.from(args);
    if (action == SessionControlAction.subgoalAdd &&
        !requestArgs.containsKey('expected_title')) {
      final activeGoal = chat._sessionControl?.goal;
      if (activeGoal != null) {
        requestArgs['expected_title'] = activeGoal.title;
        if (activeGoal.createdAt != null &&
            !requestArgs.containsKey('expected_created_at')) {
          requestArgs['expected_created_at'] = activeGoal.createdAt;
        }
      }
    }
    final runtime = chat.runtime.runtimeId;
    final eventRevision = chat._sessionControlEventRevision;
    chat._sessionControlGeneration++;
    chat._sessionControlLoading = false;
    chat._sessionControlWorking = true;
    chat._sessionControlError = null;
    chat._sessionControlNotice = null;
    _changed();
    try {
      _commandOwner(chat);
      if (!canDispatch()) return false;
      final response = await resource.gateway.call('session.control', {
        'session_id': runtime,
        'action': action.wireValue,
        'args': requestArgs,
      });
      if (!_processOwnerIsCurrent(resource, chat, runtime)) return false;
      final snapshot = SessionControlSnapshot.parse(response);
      final dispatch = _sessionControlDispatch(response['dispatch']);
      if (snapshot == null || dispatch == null) {
        throw const FormatException('Invalid session control action response');
      }
      final eventArrived = chat._sessionControlEventRevision != eventRevision;
      if (eventArrived && chat._sessionControl?.revision != snapshot.revision) {
        chat._sessionControlError =
            'Session control state changed while this action was being confirmed. Refresh before trying again.';
        return false;
      }
      chat._sessionControl = snapshot;
      chat._sessionControlReadAttempted = true;

      if (dispatch.type == 'send') {
        final message = dispatch.message?.trim() ?? '';
        if (message.isEmpty) {
          chat._sessionControlError = _sessionContinuationError;
          return false;
        }
        final goalResume = response['goal_resume'];
        final accepted = await _sendPrompt(
          chat,
          prompt: message,
          display: dispatch.display,
          preserveComposer: true,
          goalResume: goalResume,
        );
        if (!accepted) {
          if (_processOwnerIsCurrent(resource, chat, runtime)) {
            chat._sessionControlError = _sessionContinuationError;
          }
          return false;
        }
      }
      if (!_processOwnerIsCurrent(resource, chat, runtime)) return false;
      final feedback = dispatch.type == 'exec'
          ? dispatch.output ?? dispatch.notice
          : dispatch.notice;
      chat._sessionControlNotice =
          GatewayNotice.safeLine(feedback, 1000) ?? 'Session controls updated.';
      return true;
    } catch (_) {
      if (_processOwnerIsCurrent(resource, chat, runtime)) {
        chat._sessionControlError =
            chat._sessionControlEventRevision != eventRevision
            ? 'Session controls changed, but the action was not confirmed. Refresh before trying again.'
            : 'Session control failed. Refresh before trying again.';
      }
      return false;
    } finally {
      if (_processOwnerIsCurrent(resource, chat, runtime)) {
        chat._sessionControlWorking = false;
        _changed();
      }
    }
  }

  /// Edits the active goal objective in place with optimistic round guards
  /// (`expected_title` and `expected_created_at`).
  Future<bool> editGoal(
    ProfileChat chat,
    SessionGoal goal,
    String text, {
    bool Function()? canDispatch,
  }) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return Future<bool>.value(false);
    return controlSession(
      chat,
      SessionControlAction.goalEdit,
      canDispatch: canDispatch ?? () => !_closed && _isOwnedChat(chat),
      args: goal.editArgs(trimmed),
    );
  }

  /// Resumes a paused goal (optionally granting a specific [turns] budget via
  /// `/goal continue <N>` when supplied, otherwise using `goal.resume`).
  Future<bool> continueGoal(
    ProfileChat chat, {
    int? turns,
    bool Function()? canDispatch,
  }) async {
    final admitted = canDispatch ?? () => !_closed && _isOwnedChat(chat);
    if (turns == null) {
      return controlSession(
        chat,
        SessionControlAction.goalResume,
        canDispatch: admitted,
      );
    }
    if (turns < 1) {
      throw ArgumentError.value(turns, 'turns', 'must be positive');
    }
    final resource = _commandOwner(chat);
    if (chat._sessionControlWorking) return false;
    final runtime = chat.runtime.runtimeId;
    chat._sessionControlWorking = true;
    chat._sessionControlError = null;
    chat._sessionControlNotice = null;
    _changed();
    try {
      if (!admitted()) return false;
      final result = await resource.gateway.dispatchCommand(
        sessionId: runtime,
        name: 'goal',
        argument: 'continue $turns',
        canDispatch: () =>
            admitted() && _processOwnerIsCurrent(resource, chat, runtime),
      );
      if (!_processOwnerIsCurrent(resource, chat, runtime)) return false;
      if (result['type'] == 'send' &&
          result['message'] is String &&
          (result['message'] as String).trim().isNotEmpty) {
        final accepted = await _sendPrompt(
          chat,
          prompt: (result['message'] as String).trim(),
          display: result['display'] as String? ?? '/goal continue $turns',
          preserveComposer: true,
          goalResume: result['goal_resume'],
        );
        if (!accepted) {
          if (_processOwnerIsCurrent(resource, chat, runtime)) {
            chat._sessionControlError = _sessionContinuationError;
          }
          return false;
        }
      }
      unawaited(refreshSessionControl(chat));
      return true;
    } catch (_) {
      if (_processOwnerIsCurrent(resource, chat, runtime)) {
        chat._sessionControlError =
            'Could not continue this goal. Refresh before trying again.';
      }
      return false;
    } finally {
      if (_processOwnerIsCurrent(resource, chat, runtime)) {
        chat._sessionControlWorking = false;
        _changed();
      }
    }
  }

  /// Dismisses a stale or completed goal via `goal.clear`.
  Future<bool> dismissStaleGoal(
    ProfileChat chat, {
    bool Function()? canDispatch,
  }) => controlSession(
    chat,
    SessionControlAction.goalClear,
    canDispatch: canDispatch ?? () => !_closed && _isOwnedChat(chat),
  );

  ({
    String type,
    String? output,
    String? notice,
    String? message,
    String? display,
  })?
  _sessionControlDispatch(dynamic value) {
    if (value is! Map) return null;
    const fields = {'type', 'output', 'notice', 'message', 'display'};
    if (fields.any((key) => !value.containsKey(key)) ||
        value['type'] != 'exec' && value['type'] != 'send' ||
        [
          value['output'],
          value['notice'],
          value['message'],
          value['display'],
        ].any((field) => field != null && field is! String)) {
      return null;
    }
    return (
      type: value['type'] as String,
      output: value['output'] as String?,
      notice: value['notice'] as String?,
      message: value['message'] as String?,
      display: value['display'] as String?,
    );
  }

  static const _sessionContinuationError =
      'The session changed, but its continuation was not accepted. Check this chat and refresh session controls before trying again.';

  Map<String, dynamic> _contextUsage(Map usage) {
    final used = usage['context_tokens'], maximum = usage['context_length'];
    if (used is num &&
        used.isFinite &&
        used >= 0 &&
        maximum is num &&
        maximum.isFinite &&
        maximum > 0) {
      return {
        ...usage,
        'context_used': used.clamp(0, maximum),
        'context_max': maximum,
        'context_percent': (used / maximum * 100).clamp(0, 100),
        'context_estimated': usage['context_source'] != 'provider_usage',
      };
    }
    return Map<String, dynamic>.from(usage);
  }

  void _updateContext(ProfileChat chat, Map usage) {
    usage = _contextUsage(usage);
    if (usage.containsKey('plan_gauge') || usage.containsKey('calls')) {
      chat._planGauge = CurrentPlanGauge.parse(usage['plan_gauge']);
    }
    final explicitRefresh = chat.contextRefreshPending;
    final compressions = usage['compressions'];
    final compressionChanged =
        compressions is int &&
        compressions >= 0 &&
        chat._contextCompressions != null &&
        chat._contextCompressions != compressions;
    if (compressions is int && compressions >= 0) {
      chat._contextCompressions = compressions;
    }
    if (compressionChanged) _invalidateContextDetails(chat);
    if (!usage.keys.any((key) => key.toString().startsWith('context_'))) {
      if (compressionChanged) {
        unawaited(refreshContext(chat, userInitiated: explicitRefresh));
      }
      return;
    }
    final previous = chat._context;
    chat._contextUsageRevision++;
    chat._context = ContextOccupancy.fromJson({
      if (previous != null) ...{
        'context_used': previous.used,
        'context_max': previous.max,
        'context_percent': previous.percent,
        'context_estimated': previous.estimated,
        'config_context_length': previous.configuredMax,
      },
      ...Map<String, dynamic>.from(usage),
    })?.withCategories(previous?.categories ?? const []);
    if (compressionChanged) {
      unawaited(refreshContext(chat, userInitiated: explicitRefresh));
    }
  }

  void _invalidateContextDetails(ProfileChat chat) {
    chat._contextGeneration++;
    chat._context = chat._context?.withoutCategories();
    chat._promptCache = null;
    chat._contextLoading = false;
    chat._contextError = null;
  }

  Future<void> loadOlderMessages(ProfileChat chat) async {
    final resource = _owned(chat);
    final key = chat._key;
    await chat.reading.loadOlder(
      canPublish: () =>
          !_closed &&
          !switching &&
          identical(_current?.chat, chat) &&
          chat._key == key &&
          identical(resource._chats[key.sessionId], chat) &&
          !resource.blocksSession(key.sessionId),
      onChanged: () {
        if (!_closed) _changed();
      },
    );
  }

  void _replaceSessions(
    ProfileWorkspaceData resource,
    ProfileSessionPage page,
  ) {
    resource._sessions = _readonlyWorkspaceRows(
      _enrichClientNames(
        resource,
        _mergeSessionRows(
          [],
          page.rows,
        ).where((row) => !resource.blocksSession(row['id'] as String)).toList(),
      ),
    );
    resource._nextSessionOffset = page.nextOffset;
    resource._sessionsPageError = null;
    if (!resource._archivedOnly && page.offset == 0) {
      _recordNotificationSessionBaseline(resource.scope, page);
    }
  }

  List<Map<String, dynamic>> _enrichClientNames(
    ProfileWorkspaceData resource,
    List<Map<String, dynamic>> rows,
  ) => [
    for (final row in rows)
      () {
        final id = row['id'];
        if (id is! String) return row;
        final confirmed = parseSessionClientName(row);
        if (confirmed != null) {
          resource._recordClientName(id, confirmed);
          return row;
        }
        final known = resource._clientNames[id];
        return known == null ? row : {...row, 'client_name': known};
      }(),
  ];

  List<Map<String, dynamic>> _mergeSessionRows(
    List<Map<String, dynamic>> previous,
    List<Map<String, dynamic>> incoming,
  ) => <String, Map<String, dynamic>>{
    for (final row in previous) row['id'] as String: row,
    for (final row in incoming) row['id'] as String: row,
  }.values.toList();

  /// A navigation or refresh invalidates publication, not the owning socket or
  /// any running turn. A failed page keeps its offset and existing rows for retry.
  Future<void> loadMoreSessions() async {
    final resource = _current;
    if (_closed ||
        switching ||
        resource == null ||
        resource._selectedProject != null ||
        resource._sessionsLoadingMore ||
        resource._nextSessionOffset == null) {
      return;
    }
    final generation = resource._sessionGeneration;
    final offset = resource._nextSessionOffset!;
    resource._sessionsLoadingMore = true;
    resource._sessionsPageError = null;
    _changed();
    bool valid() =>
        !_closed &&
        _current == resource &&
        !switching &&
        generation == resource._sessionGeneration;
    try {
      final page = await resource.gateway.sessions(
        visibility: _requiredSessionVisibility(),
        offset: offset,
        archivedOnly: resource._archivedOnly,
      );
      if (!valid()) return;
      resource._sessions = _readonlyWorkspaceRows(
        _enrichClientNames(
          resource,
          _mergeSessionRows(resource._sessions, page.rows)
              .where((row) => !resource.blocksSession(row['id'] as String))
              .toList(),
        ),
      );
      resource._nextSessionOffset = page.nextOffset;
    } catch (_) {
      if (valid()) {
        resource._sessionsPageError = 'Could not load more chats.';
      }
    } finally {
      if (valid()) {
        resource._sessionsLoadingMore = false;
        _changed();
      }
    }
  }

  Future<void> _refreshSessions(ProfileWorkspaceData resource) async {
    _invalidateSessionLoad(resource);
    final generation = resource._sessionGeneration;
    final page = await resource.gateway.sessions(
      visibility: _requiredSessionVisibility(),
      archivedOnly: resource._archivedOnly,
    );
    if (!_closed && generation == resource._sessionGeneration) {
      _replaceSessions(resource, page);
    }
  }

  ProfileWorkspaceData _writable() {
    if (switching || _current == null) {
      throw StateError('Wait for profile loading');
    }
    return _current!;
  }

  /// New chat needs a validated profile and live transport, not its chat list
  /// or project tree. Those reads remain owned by the connection-wide browser.
  Future<ProfileChat> createBrowserChat({
    required String profileName,
    required bool Function() canDispatch,
    String? initialDraft,
  }) {
    if (_closed || !canDispatch()) {
      throw StateError('Chat creation was cancelled.');
    }
    final resource = browserResource(profileName);
    // This explicit destination supersedes unfinished profile navigation and
    // refresh publication, including a refresh of the same profile.
    final generation = ++_generation;
    _cancelOlderLoads();
    if (_current != null) _invalidateSessionLoad(_current!);
    if (_current != resource) _invalidateSessionLoad(resource);
    _pendingProfile = null;
    return _createChat(
      resource,
      initialDraft: initialDraft,
      browserGeneration: generation,
      canDispatch: canDispatch,
    );
  }

  Future<ProfileChat> createChat({
    required bool Function() canDispatch,
    Map<String, dynamic>? inProject,
    WorkspaceScope? owner,
  }) async {
    final resource = _writable();
    if (owner != null && owner != resource.scope) {
      throw StateError('Profile changed. Open the menu again.');
    }
    final project = inProject ?? resource._selectedProject;
    if (project != null && !resource._projects.contains(project)) {
      throw ArgumentError('Wrong project owner');
    }
    return _createChat(resource, project: project, canDispatch: canDispatch);
  }

  /// Start an independent profile chat with a local, unsent composer draft.
  /// The captured owner also owns the draft if selection changes in flight.
  Future<ProfileChat> createDraftChat({
    required bool Function() canDispatch,
    required WorkspaceScope owner,
    required String text,
  }) async {
    final resource = _writable();
    if (owner != resource.scope) {
      throw StateError('Profile changed. Try again with the selected profile.');
    }
    return _createChat(resource, initialDraft: text, canDispatch: canDispatch);
  }

  Future<ProfileChat> _createChat(
    ProfileWorkspaceData resource, {
    Map<String, dynamic>? project,
    String? initialDraft,
    int? browserGeneration,
    required bool Function() canDispatch,
  }) => _retainWorkspaceOperation(
    () => _createOwnedChat(
      resource,
      project: project,
      initialDraft: initialDraft,
      browserGeneration: browserGeneration,
      canDispatch: canDispatch,
    ),
  );

  Future<ProfileChat> _createOwnedChat(
    ProfileWorkspaceData resource, {
    Map<String, dynamic>? project,
    String? initialDraft,
    int? browserGeneration,
    required bool Function() canDispatch,
  }) async {
    final navigation = ++_navigationGeneration;
    final projectPath = project?['primary_path'];
    if (project != null &&
        (projectPath is! String || projectPath.trim().isEmpty)) {
      throw StateError('The selected project directory is unavailable.');
    }
    final response = await resource.gateway.createSession(
      cwd: projectPath as String?,
      cwdExplicit: project != null,
      canDispatch: () =>
          !_closed &&
          (browserGeneration == null
              ? identical(current, resource)
              : browserGeneration == _generation && !switching) &&
          canDispatch(),
    );
    if (_closed) {
      throw StateError(
        'Chat created in ${resource.scope.profileName}. Reopen the workspace to find it in Chats.',
      );
    }
    _invalidateProjectMembership(resource);
    final id = response['stored_session_id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('Missing durable session identity');
    }
    final createdInfo = response['info'] is Map
        ? response['info'] as Map
        : null;
    final createdClientName =
        (createdInfo == null ? null : parseSessionClientName(createdInfo)) ??
        parseSessionClientName(response);
    final createdSource =
        createdInfo?['source'] is String &&
            (createdInfo!['source'] as String).trim().isNotEmpty
        ? (createdInfo['source'] as String).trim()
        : 'desktop';
    if (createdClientName != null) {
      resource._recordClientName(id, createdClientName);
    }
    final chat =
        _createChatRecord(
            key: ProfileSessionKey(resource.scope, id),
            runtimeId: response['session_id'] as String,
            title: 'New chat',
            source: createdSource,
            clientName: createdClientName,
            projectId: project?['id'] as String?,
          )
          .._replaceableUnsubmittedRuntime = true
          .._hidden = false;
    resource._chats[id] = chat;
    _recordLocalProjectMembership(resource, id, chat._projectId);
    _hydrateIntelligence(chat, response);
    unawaited(_observeModelControls(chat));
    _applyTodoSnapshot(chat, response['todo_state']);
    await _restoreDraft(chat);
    if (initialDraft != null) await updateDraft(chat, initialDraft);
    if (browserGeneration != null &&
        browserGeneration == _generation &&
        navigation == _navigationGeneration &&
        !switching &&
        canDispatch()) {
      // Publish the profile and its confirmed new chat together. Publishing
      // the profile earlier would replace the browser and revoke its request
      // while discovery or connection preparation is still in flight.
      _current = resource;
      resource._selectedSession = id;
      resource._offlineSnapshot = false;
      resource._selectedProject = null;
      resource._projectSessions = _readonlyWorkspaceRows([]);
      resource._projectSessionsError = null;
      resource._projectGeneration++;
      resource._projectSessionsLoading = false;
      _error = null;
      _failedSwitchProfile = null;
      _failedSwitchError = null;
      appPreferences.admitProfileSelection(
        connectionIdentity,
        resource.scope.profileName,
      );
      unawaited(appPreferences.settleProfileSelection(connectionIdentity));
    } else if (browserGeneration == null &&
        _current == resource &&
        !switching &&
        navigation == _navigationGeneration) {
      resource._selectedSession = id;
    }
    _browserMutated(
      SessionBrowserMutation(
        resource.scope,
        id,
        changes: {'client_name': ?createdClientName},
        projectId: chat._projectId,
      ),
    );
    await refreshHistory(chat);
    return chat;
  }

  Future<void> recoverDraft(
    ProfileSessionKey source,
    ProfileChat destination,
  ) async {
    if (!owns(source)) {
      throw ArgumentError('Wrong connection settings or host');
    }
    if (_recoveringStoredDrafts.contains(source)) {
      throw StateError('This saved draft is already being recovered.');
    }
    _commandOwner(destination);
    if (source.workspace != destination._key.workspace) {
      throw ArgumentError('Draft and destination must use the same profile');
    }
    if (_deletedDrafts.blocks(source.workspace.profileName, source.sessionId)) {
      throw StateError('Chat deletion is pending. Local work is kept.');
    }
    final sourceChat = _resources[source.workspace]?._chats[source.sessionId];
    if (sourceChat != null && !sourceChat.runtime.offline ||
        source.sessionId == destination._key.sessionId ||
        !destination._replaceableUnsubmittedRuntime ||
        !destination.composer.observation.restored ||
        destination.runtime.blocksTurnAdmission ||
        destination.composer.observation.text.isNotEmpty ||
        destination.composer.observation.attachments.isNotEmpty ||
        destination.composer.observation.queue.isNotEmpty ||
        destination.composer.observation.saving ||
        destination.composer.observation.draining ||
        destination.runtime.changingAnswer ||
        destination._changingIntelligence ||
        destination.runtime.commandRunning ||
        destination.composer.observation.steering ||
        destination.composer.observation.preparing ||
        destination.composer.admittedWrites != null ||
        destination._replacementCompletion != null) {
      throw StateError('Choose a fresh empty chat for this saved draft.');
    }

    final completion = Completer<void>();
    destination
      .._replacingExpiredRuntime = true
      .._replacementCompletion = completion;
    try {
      if (sourceChat == null) {
        // A source materialized by a concurrent read cannot become a new
        // writer while its existing record is moving to the verified target.
        _recoveringStoredDrafts.add(source);
        await destination.composer.recoverFrom(source);
      } else {
        final transfer = sourceChat.composer.beginTransfer();
        try {
          await sourceChat.composer.moveInto(
            transfer,
            destination.composer,
            forNewSession: true,
          );
        } finally {
          sourceChat.composer.cancelTransfer(transfer);
        }
        if (identical(
          _resources[source.workspace]?._chats[source.sessionId],
          sourceChat,
        )) {
          _resources[source.workspace]?._chats.remove(source.sessionId);
          sourceChat._runtime.dispose();
          sourceChat.reading.dispose();
        }
      }
      _commandOwner(destination);
      _recoveredDraftTargets[source] = destination;
      _changed();
    } finally {
      _recoveringStoredDrafts.remove(source);
      destination._replacingExpiredRuntime = false;
      if (identical(destination._replacementCompletion, completion)) {
        destination._replacementCompletion = null;
      }
      completion.complete();
    }
  }

  /// The browser supplies captured identity and route authority, never a
  /// mutable workspace owner. Recovery policy stays with the connection owner.
  Future<void> openBrowserSession(
    ProfileSessionKey key, {
    String? title,
    required bool Function() isCurrentRequest,
    bool inboxReading = false,
  }) async {
    if (_closed || !isCurrentRequest()) return;
    if (!owns(key)) throw ArgumentError('Wrong connection settings or host');
    // Publish every explicit destination before I/O, including during profile
    // refresh. Browser disposal transfers authority to the opening generation;
    // Back or a newer destination can still cancel its connection/history reads.
    await openNotification(key, title: title, inboxReading: inboxReading);
  }

  /// A saved chat needs a validated profile and transport, not a list/tree.
  /// Keep the existing browser snapshot while the exact destination is opened.
  Future<bool> _selectChatProfile(
    WorkspaceScope scope,
    bool Function()? isCurrentRequest, {
    bool propagateFailure = false,
  }) async {
    final generation = ++_generation;
    final resource = _resource(scope.profileName);
    _cancelOlderLoads();
    if (_current != null) _invalidateSessionLoad(_current!);
    if (_current != resource) _invalidateSessionLoad(resource);
    _pendingProfile = null;
    bool valid() =>
        !_closed &&
        generation == _generation &&
        (isCurrentRequest?.call() ?? true);
    try {
      Future<void>? speculativeConnect;
      if (_discovery?.named(scope.profileName) != null) {
        speculativeConnect = resource.gateway.connect()..ignore();
      }
      final profiles = await resource.gateway.discover();
      if (!valid()) return false;
      if (profiles.named(scope.profileName) == null) {
        throw StateError('Profile ${scope.profileName} is no longer available');
      }
      await (speculativeConnect ?? resource.gateway.connect());
      if (!valid()) return false;
      _adoptDiscovery(profiles);
      _current = resource;
      _error = null;
      _failedSwitchProfile = null;
      _failedSwitchError = null;
      appPreferences.admitProfileSelection(
        connectionIdentity,
        scope.profileName,
      );
      unawaited(appPreferences.settleProfileSelection(connectionIdentity));
      return true;
    } catch (failure) {
      if (!valid()) return false;
      _initializationFailure = failure;
      _error = failure is StateError
          ? failure.message.toString()
          : workspaceFailureMessage(failure);
      _failedSwitchProfile = scope.profileName;
      _failedSwitchError = _error;
      _changed();
      if (propagateFailure) rethrow;
      return false;
    }
  }

  Future<ProfileChat?> openSession(
    ProfileSessionKey key, {
    bool recoverExpiredDraft = false,
    bool propagateHistoryFailure = false,
    bool Function()? isCurrentRequest,
  }) => _openSession(
    key,
    recoverExpiredDraft: recoverExpiredDraft,
    propagateHistoryFailure: propagateHistoryFailure,
    isCurrentRequest: isCurrentRequest,
  );

  /// Reveal owned reading while resume/history reconciliation continues.
  /// The operation retains its resources and reports refresh failures on that
  /// same reading instead of replacing it with an empty opening screen.
  Future<ProfileChat?> openSessionForReading(
    ProfileSessionKey key, {
    required bool Function() isCurrentRequest,
    required void Function(ProfileChat) onReadingAvailable,
    bool inboxReading = false,
  }) => _retainWorkspaceOperation(() async {
    ProfileChat? reading;
    final token = Object();
    bool ownsReading() =>
        reading != null &&
        identical(_resources[key.workspace]?._chats[key.sessionId], reading) &&
        identical(reading!._readingRefresh, token);
    try {
      return await _openSession(
        key,
        inboxReading: inboxReading,
        isCurrentRequest: isCurrentRequest,
        propagateHistoryFailure: true,
        onReadingAvailable: (chat) {
          if (reading != null || !isCurrentRequest()) return;
          reading = chat;
          chat._readingRefresh = token;
          if (!inboxReading) chat._runtime.beginOpening();
          onReadingAvailable(chat);
          _changed();
        },
      );
    } catch (failure) {
      if (reading == null) rethrow;
      if (ownsReading() && isCurrentRequest()) {
        if (isTemporaryWorkspaceFailure(failure)) {
          // Let profile recovery reattach the selected chat. The failed RPC
          // may already have scheduled it when retiring the transport.
          _scheduleReconnect(_resources[key.workspace]!);
          return reading;
        }
        if (isConversationAttachmentRefused(failure)) {
          reading!._attachmentRefused = true;
        }
        reading!._runtime.finishOpening(
          error: _isMissingSessionFailure(failure)
              ? 'This conversation is no longer available. Your saved messages are kept.'
              : failure is JsonRpcError
              ? conversationOpeningFailureMessage(failure)
              : 'Could not refresh this conversation.',
        );
      }
      return reading;
    } finally {
      if (ownsReading()) {
        reading!._readingRefresh = null;
        if (reading!.runtime.opening && reading!.runtime.openingError == null) {
          if (reading!.runtime.offline) {
            reading!._runtime.cancelOpening();
          } else {
            reading!._runtime.finishOpening();
          }
        }
        _changed();
      }
    }
  });

  /// Retry this conversation's attachment without treating a refusal as loss of
  /// the whole workspace connection. Saved reading and drafts stay mounted.
  Future<void> retryConversation(ProfileChat chat) async {
    _owned(chat);
    if (chat.refreshingConversation) return;
    if (_notificationTarget == chat.key) {
      final token = Object();
      chat._readingRefresh = token;
      _changed();
      try {
        await _resumeNotification();
      } finally {
        if (identical(chat._readingRefresh, token)) {
          chat._readingRefresh = null;
          _changed();
        }
      }
      return;
    }
    await openSessionForReading(
      chat.key,
      inboxReading: chat._inboxReading,
      isCurrentRequest: () => !_closed && identical(_current?.chat, chat),
      onReadingAvailable: (_) {},
    );
  }

  /// Camera intake borrows a mounted draft without navigation or server reads.
  /// An absent destination still uses the exact saved-chat recovery workflow.
  Future<({ProfileChat chat, bool retainWorkspace})?> prepareSharedDraftTarget(
    ProfileSessionKey key,
  ) async {
    if (!owns(key)) throw ArgumentError('Wrong connection settings or host');
    if (_closed) return null;
    final retained = _resources[key.workspace]?._chats[key.sessionId];
    final replacement = retained?._replacementCompletion;
    if (replacement != null) await replacement.future;
    if (_closed) return null;
    final chat = _recoveredDraftTarget(key) ?? retained;
    if (chat != null &&
        !switching &&
        hasMountedRoutes &&
        identical(current?.chat, chat)) {
      _commandOwner(chat);
      return (chat: chat, retainWorkspace: true);
    }
    final opened = await openSession(key, recoverExpiredDraft: true);
    return opened == null ? null : (chat: opened, retainWorkspace: false);
  }

  Future<ProfileChat?> _openSession(
    ProfileSessionKey key, {
    bool inboxReading = false,
    bool recoverExpiredDraft = false,
    bool propagateHistoryFailure = false,
    bool Function()? isCurrentRequest,
    void Function(ProfileChat)? onReadingAvailable,
  }) async {
    final openWatch = Stopwatch()..start();
    var selectProfileMs = 0;
    var historyMs = 0;
    var resumeMs = 0;
    var initialHistoryRefreshed = false;
    String? initialHistorySessionId;
    var skippedSecondHistory = false;
    final navigation = ++_navigationGeneration;
    if (!owns(key)) {
      throw ArgumentError('Wrong connection settings or host');
    }
    if (_closed || isCurrentRequest?.call() == false) return null;
    final retainedResource = _resources[key.workspace];
    final retained = retainedResource?._chats[key.sessionId];
    if (onReadingAvailable != null &&
        _initialized &&
        retainedResource?._offlineSnapshot == false &&
        !retainedResource!.blocksSession(key.sessionId) &&
        retained != null &&
        retained.composer.observation.restored &&
        retained.reading.historySessionId != null) {
      _cancelOlderLoads();
      if (_current != retainedResource || switching) {
        // Browser-list loading is independent of retained conversation reading.
        // Retained profile facts can be selected without rereading discovery,
        // chat lists and projects. Supersede any older profile navigation.
        ++_generation;
        if (_current != null) _invalidateSessionLoad(_current!);
        _invalidateSessionLoad(retainedResource);
        _current = retainedResource;
        _pendingProfile = null;
        _error = null;
        _failedSwitchProfile = null;
        _failedSwitchError = null;
        appPreferences.admitProfileSelection(
          connectionIdentity,
          key.workspace.profileName,
        );
        unawaited(appPreferences.settleProfileSelection(connectionIdentity));
      }
      retainedResource._selectedSession = key.sessionId;
      retained._inboxReading = inboxReading;
      retained._inboxRunActive =
          inboxReading && (_recentInbox[key]?.running ?? false);
      if (_notificationTarget != null && _notificationTarget != key) {
        _retireNotificationOpen();
      }
      onReadingAvailable(retained);
      _changed();
    }
    if (recoverExpiredDraft) {
      final replacement = _resources[key.workspace]
          ?._chats[key.sessionId]
          ?._replacementCompletion;
      if (replacement != null) {
        await replacement.future;
        if (_recoveredDraftTarget(key) == null) {
          throw StateError('The draft could not be reconnected.');
        }
      }
    }
    final recovered = recoverExpiredDraft ? _recoveredDraftTarget(key) : null;
    if (recovered != null) {
      key = recovered._key;
    }
    // A newer selection must supersede an unfinished switch even when the
    // user chooses a chat in the profile that is still on screen.
    if (_current?.scope != key.workspace || switching) {
      final selectWatch = Stopwatch()..start();
      final selected = await _selectChatProfile(
        key.workspace,
        isCurrentRequest,
        propagateFailure: propagateHistoryFailure,
      );
      selectProfileMs = selectWatch.elapsedMilliseconds;
      if (!selected) return null;
    }
    if (isCurrentRequest?.call() == false) return null;
    final resource = _resource(key.workspace.profileName);
    if (resource.blocksSession(key.sessionId)) {
      throw StateError(
        resource._quarantinedSessions.contains(key.sessionId)
            ? 'Chat deletion is uncertain. Local work is kept until an owned absence can be verified.'
            : 'Chat was deleted',
      );
    }
    _cancelOlderLoads();
    var chat = resource._chats[key.sessionId];
    var replacedExpiredDraft = false;
    var resumedOnCreation = false;
    if (chat == null) {
      // A UI visit reads saved history independently of runtime attachment.
      // Non-view callers still require a canonical receipt before proceeding.
      final response = onReadingAvailable == null
          ? await resource.gateway.resume(key.sessionId)
          : null;
      if (_closed ||
          !identical(_resources[key.workspace], resource) ||
          resource.blocksSession(key.sessionId)) {
        return null;
      }
      final concurrent = resource._chats[key.sessionId];
      if (concurrent != null) {
        chat = concurrent;
      } else {
        var sessionRow = <Map<String, dynamic>>[
          ?_recentSessionRows[key],
          ...resource.visibleSessions,
          ...resource._sessions,
        ].where((row) => row['id'] == key.sessionId).firstOrNull;
        if (sessionRow == null) {
          try {
            sessionRow = await resource.gateway.sessionMetadata(key.sessionId);
          } catch (_) {
            // Keep the conversation readable; unverified local membership
            // cannot reveal a potentially hidden chat in the default list.
          }
          if (_closed ||
              resource.blocksSession(key.sessionId) ||
              !identical(_resources[key.workspace], resource)) {
            return null;
          }
        }
        if (response?.containsKey('parent_session_id') == true) {
          _applyServerParentRows(
            resource,
            key.sessionId,
            response!['parent_session_id'],
          );
        }
        final responseInfo = response?['info'] is Map
            ? response!['info'] as Map
            : null;
        final resolvedForkRow = _serverForkAfterRowId(
          response?.containsKey('fork_after_row_id') == true
              ? response!['fork_after_row_id']
              : responseInfo?.containsKey('fork_after_row_id') == true
              ? responseInfo!['fork_after_row_id']
              : sessionRow?['fork_after_row_id'],
        );
        if (resolvedForkRow != null) {
          _applyServerForkRows(resource, key.sessionId, resolvedForkRow);
        }
        final confirmedClient =
            (responseInfo == null
                ? null
                : parseSessionClientName(responseInfo)) ??
            (response == null ? null : parseSessionClientName(response)) ??
            (sessionRow == null ? null : parseSessionClientName(sessionRow)) ??
            resource._clientNames[key.sessionId];
        if (confirmedClient != null) {
          resource._recordClientName(key.sessionId, confirmedClient);
        }
        chat = _createChatRecord(
          key: key,
          runtimeId: response?['session_id'] as String? ?? key.sessionId,
          source: sessionRow?['source']?.toString() ?? '',
          clientName: confirmedClient,
          title: sessionRow?['title']?.toString() ?? 'Chat',
          parentSessionId: _serverParent(
            response?.containsKey('parent_session_id') == true
                ? response!['parent_session_id']
                : sessionRow?['parent_session_id'],
            key.sessionId,
          ),
          forkAfterRowId: resolvedForkRow,
        );
        resource._chats[key.sessionId] = chat;
        chat._inboxReading = inboxReading;
        chat._inboxRunActive =
            inboxReading && (_recentInbox[key]?.running ?? false);
        chat._hidden = sessionRow == null
            ? null
            : sessionRow['hidden'] == true || sessionRow['hidden'] == 1;
        chat._archived =
            sessionRow?['archived'] == true ||
            sessionRow?['archived'] == 1 ||
            resource._archivedOnly;
        if (resource.blocksSession(key.sessionId)) {
          chat.composer.cancelPreparation();
          resource._chats.remove(key.sessionId);
          chat._runtime.dispose();
          chat.reading.dispose();
          return null;
        }
        if (response != null) {
          _hydrate(chat, response);
          resumedOnCreation = true;
        } else {
          // The durable ID locates saved rows; it grants no runtime authority.
          chat._runtime.installOfflineReading();
        }
        await _restoreDraft(chat);
      }
    }
    chat._inboxReading = inboxReading;
    chat._inboxRunActive =
        inboxReading && (_recentInbox[key]?.running ?? false);
    if (chat.runtime.offline) {
      if (_closed || isCurrentRequest?.call() == false) return null;
      if (_current == resource &&
          !switching &&
          navigation == _navigationGeneration) {
        resource._selectedSession = key.sessionId;
      }
      final historyWatch = Stopwatch()..start();
      await refreshHistory(
        chat,
        propagateFailure: onReadingAvailable != null || propagateHistoryFailure,
      );
      historyMs += historyWatch.elapsedMilliseconds;
      initialHistoryRefreshed = chat.reading.historyError == null;
      initialHistorySessionId = chat.reading.historySessionId;
      if (_closed ||
          isCurrentRequest?.call() == false ||
          navigation != _navigationGeneration ||
          !identical(resource._chats[key.sessionId], chat)) {
        return null;
      }
      if (_notificationTarget != null && _notificationTarget != key) {
        _retireNotificationOpen();
      }
      onReadingAvailable?.call(chat);
      _changed();
      if (isCurrentRequest?.call() == false ||
          navigation != _navigationGeneration) {
        return null;
      }
    }
    if (!resumedOnCreation &&
        chat.runtime.execution != ChatExecution.submitting &&
        !chat.composer.observation.sending) {
      chat._runtime.invalidateResume();
      final read = _captureResume(resource, chat);
      // A chat opened elsewhere may have progressed while this view was away.
      // Keep an in-flight local submission intact until its acknowledgement.
      Map<String, dynamic>? response;
      final resumeWatch = Stopwatch()..start();
      try {
        response = await resource.gateway.resume(key.sessionId);
      } on JsonRpcError catch (error) {
        if (!read.owned()) return null;
        if (!read.current()) return chat;
        if (!recoverExpiredDraft || !_isMissingSessionResume(error)) rethrow;
        var recovered = _recoveredDraftTarget(key);
        final replacement = chat._replacementCompletion;
        if (recovered == null && replacement != null) {
          await replacement.future;
          recovered = _recoveredDraftTarget(key);
          if (recovered == null) rethrow;
        }
        if (recovered != null) {
          chat = recovered;
          key = recovered._key;
        } else {
          if (!_isDefinitivelyExpiredDraft(chat, error)) rethrow;
          await _replaceExpiredDraftRuntime(resource, chat);
          key = chat._key;
        }
        replacedExpiredDraft = true;
      } catch (_) {
        if (!read.owned()) return null;
        if (!read.current()) return chat;
        rethrow;
      } finally {
        resumeMs += resumeWatch.elapsedMilliseconds;
      }
      if (_closed || resource.blocksSession(key.sessionId)) {
        return null;
      }
      if (!replacedExpiredDraft && !read.owned()) return null;
      if (response != null && read.current()) {
        _hydrate(chat, response);
        chat._parentSessionId = response.containsKey('parent_session_id')
            ? _serverParent(response['parent_session_id'], key.sessionId)
            : parentSessionId(chat);
        if (response.containsKey('parent_session_id')) {
          _applyServerParentRows(
            resource,
            key.sessionId,
            response['parent_session_id'],
          );
        }
        final resumedInfo = response['info'] is Map
            ? response['info'] as Map
            : null;
        if (response.containsKey('fork_after_row_id') ||
            resumedInfo?.containsKey('fork_after_row_id') == true) {
          final rawFork = response.containsKey('fork_after_row_id')
              ? response['fork_after_row_id']
              : resumedInfo!['fork_after_row_id'];
          chat._forkAfterRowId = _serverForkAfterRowId(rawFork);
          _applyServerForkRows(resource, key.sessionId, rawFork);
        }
        await _restoreDraft(chat);
      }
    }
    if (_closed || !identical(resource._chats[chat._key.sessionId], chat)) {
      return null;
    }
    // The user may have navigated again while resume was in flight.
    if (isCurrentRequest?.call() == false) return null;
    if (_current == resource &&
        !switching &&
        navigation == _navigationGeneration) {
      resource._selectedSession = chat._key.sessionId;
      if (_notificationTarget != null && _notificationTarget != chat._key) {
        _retireNotificationOpen();
      }
    }
    _changed();
    if (_current?.chat == chat) {
      unawaited(refreshSessionControl(chat));
      unawaited(refreshSubagents(chat));
      unawaited(_loadChatProject(resource, chat));
      final canSkipSecondHistory =
          initialHistoryRefreshed &&
          !replacedExpiredDraft &&
          !chat.runtime.blocksTurnAdmission &&
          chat.reading.historySessionId == initialHistorySessionId &&
          chat.reading.historyError == null;
      if (canSkipSecondHistory) {
        skippedSecondHistory = true;
        chat._runtime.reconcileHistoricalActivity();
        if (!chat.readingInboxResult) {
          unawaited(refreshContext(chat));
        }
      } else {
        final historyWatch = Stopwatch()..start();
        await refreshHistory(chat, propagateFailure: propagateHistoryFailure);
        historyMs += historyWatch.elapsedMilliseconds;
      }
      chat._runtime.recovered();
      logConnectionDiagnostic(
        'chat.opened',
        details: {
          'connection': connection.id,
          'profile': resource.scope.profileName,
          'elapsed_ms': openWatch.elapsedMilliseconds,
          'select_profile_ms': selectProfileMs,
          'history_ms': historyMs,
          'resume_ms': resumeMs,
          'skipped_second_history': skippedSecondHistory,
        },
      );
      if (!_closed &&
          _current?.chat == chat &&
          navigation == _navigationGeneration &&
          isCurrentRequest?.call() != false &&
          chat.reading.historyError == null) {
        onReadingAvailable?.call(chat);
      }
      if (!_closed &&
          _current?.chat == chat &&
          navigation == _navigationGeneration &&
          isCurrentRequest?.call() != false &&
          !chat.reading.historyLoading &&
          chat.reading.historyError == null) {
        // Direct Bot/Activity opens can select a restored profile without a
        // browser refresh. Resume and fresh history restore its send authority.
        resource._offlineSnapshot = false;
      }
      if (!chat.runtime.blocksTurnAdmission &&
          chat.reading.historyError == null) {
        chat.reading.updateStreaming('');
      }
      if (!replacedExpiredDraft) await _drainQueuedPrompts(chat);
    }
    return _current == resource && identical(_current?.chat, chat)
        ? chat
        : null;
  }

  ProfileChat? _recoveredDraftTarget(ProfileSessionKey key) {
    final recovered = _recoveredDraftTargets[key];
    return recovered != null &&
            identical(
              _resources[key.workspace]?._chats[recovered._key.sessionId],
              recovered,
            )
        ? recovered
        : null;
  }

  bool _isDefinitivelyExpiredDraft(ProfileChat chat, JsonRpcError error) {
    return chat._replaceableUnsubmittedRuntime &&
        !chat._replacingExpiredRuntime &&
        (chat.composer.observation.preparing ? 1 : 0) == 0 &&
        !chat.runtime.blocksTurnAdmission &&
        !chat.runtime.changingAnswer &&
        !chat._changingIntelligence &&
        !chat.runtime.commandRunning &&
        !chat.composer.observation.saving &&
        !chat.composer.observation.draining &&
        !chat.composer.observation.steering &&
        !chat.runtime.approvalResponding &&
        !chat.runtime.secureResponding &&
        _isMissingSessionResume(error);
  }

  bool _isMissingSessionResume(JsonRpcError error) =>
      error.method == 'session.resume' && error.reason == 'not_found';

  Future<void> _replaceExpiredDraftRuntime(
    ProfileWorkspaceData resource,
    ProfileChat chat,
  ) async {
    final oldKey = chat._key;
    final oldRuntime = chat.runtime.runtimeId;
    if (chat._replacingExpiredRuntime ||
        !identical(resource._chats[oldKey.sessionId], chat)) {
      throw StateError('The draft changed while its chat was reconnecting.');
    }
    final oldComposer = chat.composer;
    final transfer = oldComposer.beginTransfer();
    final replacementCompletion = Completer<void>();
    chat
      .._replacingExpiredRuntime = true
      .._replacementCompletion = replacementCompletion;
    bool unchanged() =>
        !_closed &&
        identical(resource._chats[oldKey.sessionId], chat) &&
        chat._key == oldKey &&
        chat.runtime.runtimeId == oldRuntime &&
        chat._replaceableUnsubmittedRuntime &&
        oldComposer.ownsTransfer(transfer);

    try {
      await chat.composer.saveWork();
      if (!unchanged()) {
        throw StateError('The draft changed while its chat was reconnecting.');
      }
      String? cwd;
      if (chat._projectId != null) {
        final project = resource._projects
            .where((candidate) => candidate['id'] == chat._projectId)
            .firstOrNull;
        final projectPath = project?['primary_path'];
        if (projectPath is! String || projectPath.isEmpty) {
          throw StateError(
            'The original project destination is unavailable. The draft was not moved.',
          );
        }
        cwd = projectPath;
      }
      final created = await resource.gateway.createSession(
        cwd: cwd,
        cwdExplicit: chat._projectId != null,
        canDispatch: unchanged,
      );
      if (!unchanged()) {
        throw StateError('The draft changed while its chat was reconnecting.');
      }
      final newSessionId = created['stored_session_id'];
      final newRuntime = created['session_id'];
      if (newSessionId is! String ||
          newSessionId.isEmpty ||
          newRuntime is! String ||
          newRuntime.isEmpty ||
          newSessionId == oldKey.sessionId ||
          resource._chats.containsKey(newSessionId)) {
        throw const FormatException('Missing replacement session identity');
      }

      final preserveIntelligence = chat._intelligenceRuntime == oldRuntime;
      if (preserveIntelligence &&
          chat._model != null &&
          chat._provider != null) {
        final modelResult = await resource.gateway
            .mutateSession(newRuntime, 'model', {
              'model': chat._model!,
              'provider': chat._provider!,
              if (chat._reasoningEffort != null)
                'reasoning': chat._reasoningEffort!,
            });
        if (modelResult['status'] == 'confirmation_required') {
          throw StateError(
            modelResult['confirm_message']?.toString() ??
                'Model needs confirmation.',
          );
        }
      }
      if (preserveIntelligence && chat._fastMode != null) {
        final fastResult = await resource.gateway.call('config.set', {
          'session_id': newRuntime,
          'key': 'fast',
          'value': chat._fastMode!.name,
        });
        if (ChatFastMode.fromValue(fastResult['value']) != chat._fastMode) {
          throw StateError(
            'Fast mode could not be restored for the replacement chat.',
          );
        }
      }
      if (chat._yolo != null) {
        await resource.gateway.call('config.set', {
          'session_id': newRuntime,
          'key': 'yolo',
          'value': chat._yolo! ? '1' : '0',
        });
      }
      if (!unchanged()) {
        throw StateError('The draft changed while its chat was reconnecting.');
      }

      final replacementComposer = _createComposer(
        ProfileSessionKey(resource.scope, newSessionId),
        () => chat,
      );
      await oldComposer.moveInto(transfer, replacementComposer);
      if (_closed ||
          !identical(resource._chats[oldKey.sessionId], chat) ||
          chat._key != oldKey ||
          chat.runtime.runtimeId != oldRuntime) {
        replacementComposer.dispose();
        throw StateError('The draft changed while its chat was reconnecting.');
      }
      chat._composer = replacementComposer;

      final wasPending = _unrestoredPending.remove(oldKey);
      chat.composer.cancelPreparation();
      resource._chats.remove(oldKey.sessionId);
      chat._intelligenceRevision++;
      chat
        .._key = ProfileSessionKey(resource.scope, newSessionId)
        .._intelligenceRuntime = preserveIntelligence ? newRuntime : null
        .._replyingTo = null
        .._submissionReplyQuotes.clear()
        .._stagedMediaByRef.clear()
        .._savingExpiredApprovalRules.clear()
        .._expiredApprovalRuleErrors.clear()
        .._approvalAudits.clear()
        .._approvalAuditTokens.clear()
        ..reading.resetHistorySegment()
        .._runtime.replaceRuntime(newRuntime);
      final replacementInfo = created['info'] is Map
          ? created['info'] as Map
          : null;
      final replacementClient =
          (replacementInfo == null
              ? null
              : parseSessionClientName(replacementInfo)) ??
          parseSessionClientName(created) ??
          chat._clientName;
      if (replacementClient != null) {
        chat._clientName = replacementClient;
        resource._recordClientName(newSessionId, replacementClient);
      }
      resource._chats[newSessionId] = chat;
      if (!chat.readingInboxResult && chat.composer.remoteFollowUp != null) {
        unawaited(
          chat.composer.clearRemoteFollowUp().catchError((Object _) {}),
        );
      }
      _invalidateProjectMembership(resource);
      _recordLocalProjectMembership(resource, newSessionId, chat._projectId);
      _recoveredDraftTargets[oldKey] = chat;
      if (resource._selectedSession == oldKey.sessionId) {
        resource._selectedSession = newSessionId;
      }
      if (wasPending) _unrestoredPending.add(chat._key);
      resource._retry?.cancel();
      resource._retry = null;
      resource._reconnectAttempt = 0;
      resource._reconnectError = null;
    } finally {
      oldComposer.cancelTransfer(transfer);
      chat._replacingExpiredRuntime = false;
      if (identical(chat._replacementCompletion, replacementCompletion)) {
        chat._replacementCompletion = null;
      }
      replacementCompletion.complete();
    }
  }

  BrowserProject? chatProject(ProfileChat chat) {
    final project = _owned(chat)._projects
        .where((project) => project['id'] == chat._projectId)
        .firstOrNull;
    return project == null ? null : BrowserProject.fromWire(project);
  }

  String chatProjectLabel(ProfileChat chat) {
    final resource = _owned(chat);
    if (chat._projectId != null) {
      return resource._projectMembershipLabels[chat._projectId] ??
          resource._projects
                  .where((project) => project['id'] == chat._projectId)
                  .firstOrNull?['name']
              as String? ??
          'Project unavailable';
    }
    if (chat._projectLoading) return 'Loading project';
    if (chat._projectLookupFailed) return 'Project unavailable';
    return 'Unassigned';
  }

  Future<void> _loadChatProject(
    ProfileWorkspaceData resource,
    ProfileChat chat,
  ) async {
    if (chat._projectLoading) return;
    chat._projectLoading = true;
    chat._projectLookupFailed = false;
    _changed();
    try {
      if (resource._projectsError != null) {
        throw StateError('Projects unavailable');
      }
      if (resource._projectMembershipLimit == 0 ||
          resource._projectMembership?.containsKey(chat._key.sessionId) !=
              true) {
        await _readProjectMembership(resource);
      }
      if (_closed) return;
      final membership = resource._projectMembership;
      if (membership == null || !membership.containsKey(chat._key.sessionId)) {
        chat._projectLookupFailed = true;
      } else {
        chat._projectId = membership[chat._key.sessionId];
      }
    } catch (_) {
      chat._projectLookupFailed = true;
    } finally {
      chat._projectLoading = false;
      _changed();
    }
  }

  void showList() {
    cancelNotificationOpen();
    _navigationGeneration++;
    _cancelOlderLoads();
    _current?._selectedSession = null;
    _changed();
  }

  Future<void> mutateSession(
    ProfileSessionKey key, {
    Map<String, dynamic> changes = const {},
    bool delete = false,
    int? observedReadThrough,
    required bool Function() canDispatch,
  }) => _retainWorkspaceOperation(
    () => _mutateSession(
      key,
      changes: changes,
      delete: delete,
      observedReadThrough: observedReadThrough,
      canDispatch: canDispatch,
    ),
  );

  Future<void> _mutateSession(
    ProfileSessionKey key, {
    required Map<String, dynamic> changes,
    required bool delete,
    required int? observedReadThrough,
    required bool Function() canDispatch,
  }) async {
    if (_closed || !canDispatch()) throw StateError('Workspace is closed');
    final resource = _writable();
    if (!owns(key) || resource.scope != key.workspace) {
      throw StateError('Profile changed. Open the menu again.');
    }
    final id = key.sessionId;
    if (resource._mutatingSessions.contains(id)) return;
    final chat = resource._chats[id];
    final viewedAt = changes['unread'] == false && chat != null
        ? _latestMessageTime(chat.reading.messages)
        : null;
    if ((delete || changes.containsKey('archived')) &&
        chat?.runtime.blocksTurnAdmission == true) {
      throw StateError(
        'Wait for this chat to finish before archiving or deleting.',
      );
    }
    resource._mutatingSessions.add(id);
    DeletedDraftCleanupReceipt? prepared;
    _changed();
    try {
      if (resource.blocksSession(id)) {
        if (!delete) {
          throw StateError('Chat deletion is pending; local work is kept.');
        }
        if (resource._quarantinedSessions.contains(id)) {
          await _reconcileDeletedDraft(resource, id);
          if (resource._quarantinedSessions.contains(id)) {
            throw StateError(
              'Chat deletion is uncertain. Local work is kept; no delete was repeated.',
            );
          }
        }
        await _cleanupDeletedDraft(resource, id);
        return;
      }
      final storedDraft = delete && chat == null
          ? await _drafts.read(
              profileName: resource.scope.profileName,
              sessionId: id,
            )
          : null;
      int? markedThrough;
      if (!delete &&
          changes['unread'] == false &&
          observedReadThrough == null) {
        final latest = await resource.gateway.history(
          id,
          limit: 1,
          inlineImages: false,
        );
        markedThrough = latest.rows.lastOrNull?['id'] as int?;
      }
      Map<String, dynamic> updated = changes;
      if (delete) {
        final files = [
          ...?chat?.composer.deletionFiles(),
          ...?storedDraft?.attachments.map(DeletedDraftFile.capture),
          ...?storedDraft?.queuedPrompts
              .expand((v) => v.attachments)
              .map(DeletedDraftFile.capture),
        ];
        resource._quarantinedSessions.add(id);
        prepared = await _deletedDrafts.prepare(
          profile: resource.scope.profileName,
          session: id,
          files: files,
        );
        if (_closed) {
          throw StateError('Workspace closed before deletion was sent');
        }
        await resource.gateway.deleteSession(
          id,
          allowAbsent:
              chat?._replaceableUnsubmittedRuntime == true &&
              chat!.reading.messages.isEmpty,
          canDispatch: () =>
              !_closed && identical(current, resource) && canDispatch(),
        );
      } else if (changes.length == 1 &&
          changes.containsKey('title') &&
          chat?._replaceableUnsubmittedRuntime == true) {
        if (!identical(current, resource) || !canDispatch()) {
          throw StateError('Profile changed. Open the chat editor again.');
        }
        final result = await resource.gateway.mutateSession(
          chat!.runtime.runtimeId,
          'rename',
          {'title': changes['title']},
        );
        if (result['session_id'] != chat.runtime.runtimeId ||
            result['title'] is! String) {
          throw const FormatException('Invalid chat title acknowledgement');
        }
        updated = {'title': result['title']};
      } else {
        final result = await resource.gateway.updateSession(
          id,
          changes,
          canDispatch: () =>
              !_closed && identical(current, resource) && canDispatch(),
        );
        updated = {
          ...changes,
          if (changes.containsKey('title')) 'title': result['title'],
          if (changes['unread'] == true) 'last_read_at': 0.0,
        };
      }
      if (_closed && !delete) return;
      if (delete) {
        _recentSessionRows.remove(key);
        _recentMessageTimes.remove(key);
      } else if (_recentSessionRows[key] case final row?) {
        _recentSessionRows[key] = {...row, ...updated};
      }
      if (changes.containsKey('unread') && observedReadThrough == null) {
        if (changes['unread'] == false) {
          ConversationReadingRegistry(
            preferences,
          ).chat(key).record(null, readThrough: markedThrough);
        }
        if (chat != null) _readAcknowledgements[chat] = null;
      }
      _invalidateSessionLoad(resource);
      if (delete || changes.containsKey('archived')) {
        _invalidateProjectMembership(resource);
        resource._nextSessionOffset = 0;
      }
      resource._projectGeneration++;
      resource._projectSessionsLoading = false;
      List<Map<String, dynamic>> apply(List<Map<String, dynamic>> rows) => [
        for (final row in rows)
          if (!(row['id'] == id &&
              (delete ||
                  (changes.containsKey('archived') &&
                      changes['archived'] != resource._archivedOnly))))
            row['id'] == id ? {...row, ...updated} : row,
      ];
      resource._sessions = _readonlyWorkspaceRows(apply(resource._sessions));
      resource._projectSessions = _readonlyWorkspaceRows(
        apply(resource._projectSessions),
      );
      if (delete) {
        final cachedAttachments = chat == null
            ? [
                ...?storedDraft?.attachments.map(DeletedDraftFile.capture),
                ...?storedDraft?.queuedPrompts
                    .expand((v) => v.attachments)
                    .map(DeletedDraftFile.capture),
              ]
            : chat.composer.deletionFiles();
        resource._deletedDraftCleanup[id] = (
          files: cachedAttachments,
          writes: chat?.composer.retireAcknowledgedDeletion(),
        );
        resource._quarantinedSessions.remove(id);
        resource._deletedSessions.add(id);
        if (chat != null) {
          chat.composer.cancelPreparation();
          chat._runtime.dispose();
          chat.reading.dispose();
        }
        resource._chats.remove(id);
      } else if (chat != null) {
        if (updated['title'] is String) {
          chat._title = updated['title'] as String;
        }
        if (updated['archived'] is bool) {
          chat._archived = updated['archived'] as bool;
        }
        if (updated['unread'] == false) {
          chat._markReadFailed = false;
          // The successful explicit read acknowledges the delivered history.
          // Keep that boundary with the existing Recents message observation so
          // the same retained answer cannot reassert unread on the next frame.
          if (viewedAt != null && viewedAt > (_recentMessageTimes[key] ?? 0)) {
            _recentMessageTimes[key] = viewedAt;
          }
        }
      }
      if (resource._selectedSession == id &&
          (delete || changes['archived'] == true)) {
        resource._selectedSession = null;
      }
      if (delete && _notificationTarget == key) {
        cancelNotificationOpen();
      }
      _browserMutated(
        SessionBrowserMutation(
          resource.scope,
          id,
          changes: updated,
          deleted: delete,
        ),
      );
      if (delete) await _cleanupDeletedDraft(resource, id);
    } catch (failure) {
      if (!_closed &&
          failure is DashboardRequestNotSentException &&
          prepared != null) {
        try {
          await _deletedDrafts.retirePrepared(prepared);
        } catch (_) {
          // An unacknowledged local journal retirement keeps quarantine.
        }
      }
      if (delete &&
          _deletedDrafts.receipt(resource.scope.profileName, id) == null) {
        resource._quarantinedSessions.remove(id);
      }
      if (resource._quarantinedSessions.contains(id) &&
          resource._selectedSession == id) {
        resource._selectedSession = null;
      }
      rethrow;
    } finally {
      resource._mutatingSessions.remove(id);
      _changed();
    }
  }

  Future<void> _recoverDeletedDrafts() async {
    for (final receipt in _deletedDrafts.receipts) {
      if (_closed) return;
      final resource = _resource(receipt.profile);
      try {
        if (!receipt.confirmed) {
          await _reconcileDeletedDraft(resource, receipt.session);
        }
        if (_closed) return;
        if (resource._deletedSessions.contains(receipt.session)) {
          await _cleanupDeletedDraft(resource, receipt.session);
        }
      } catch (_) {
        _error = resource._quarantinedSessions.contains(receipt.session)
            ? 'A chat deletion is uncertain. Local work is kept.'
            : 'Chat deleted. Local draft cleanup is pending; retry cleans only local copies.';
      }
    }
  }

  Future<void> _reconcileDeletedDraft(
    ProfileWorkspaceData resource,
    String id,
  ) async {
    final presence = await resource.gateway.verifyDeletedSession(id);
    if (_closed) return;
    _deletedDraftPresence[ProfileSessionKey(resource.scope, id)] = presence;
    if (presence != SessionPresence.absent) return;
    // This is a scoped observation, not an atomic revision or a replayed DELETE.
    resource._quarantinedSessions.remove(id);
    resource._deletedSessions.add(id);
    final chat = resource._chats.remove(id);
    if (chat != null) {
      chat.composer.cancelPreparation();
      chat._runtime.dispose();
      chat.reading.dispose();
    }
    if (resource._selectedSession == id) resource._selectedSession = null;
    resource._deletedDraftCleanup[id] = (
      files: chat?.composer.deletionFiles() ?? const [],
      writes: chat?.composer.retireAcknowledgedDeletion(),
    );
    _browserMutated(SessionBrowserMutation(resource.scope, id, deleted: true));
  }

  Future<void> _cleanupDeletedDraft(
    ProfileWorkspaceData resource,
    String id,
  ) async {
    final receipt = _deletedDrafts.receipt(resource.scope.profileName, id);
    if (receipt == null ||
        receipt.phase == DeletedDraftCleanupPhase.completed) {
      return;
    }
    if (!resource._deletedSessions.contains(id)) return;
    final cleanup = resource._deletedDraftCleanup[id];
    try {
      // ACK publication already detached the chat. Captured older writes must
      // finish before the final metadata read and destructive local cleanup.
      await cleanup?.writes;
      final stored = await _drafts.read(
        profileName: resource.scope.profileName,
        sessionId: id,
      );
      final confirmed = receipt.acknowledged([
        ...?cleanup?.files,
        ...?stored?.attachments.map(DeletedDraftFile.capture),
        ...?stored?.queuedPrompts
            .expand((p) => p.attachments)
            .map(DeletedDraftFile.capture),
      ]);
      // Persist every file before clearing work. A failed ACK write leaves the
      // earlier prepared receipt durable and conservatively quarantined on boot.
      await _deletedDrafts.acknowledge(
        profile: resource.scope.profileName,
        session: id,
        files: confirmed.files,
      );
      final batch = await attachments.validateDeletedDraftCleanup(
        confirmed.files.map((f) => f.attachment()),
      );
      await _clearStoredDraft(resource.scope, id);
      await attachments.removeDeletedDraftCleanup(batch);
      await _snapshots.deleteToolDurations(resource.scope.profileName, id);
      await _deletedDrafts.complete(resource.scope.profileName, id);
      resource._deletedDraftCleanup.remove(id);
      _scheduleRetention();
    } catch (_) {
      throw StateError(
        'Chat deleted. Local draft cleanup failed; retry only cleans local copies.',
      );
    }
  }

  /// A null project returns the chat to its captured profile's default folder.
  Future<bool> moveSessionToProject(
    ProfileSessionKey key,
    Map<String, dynamic>? project, {
    required bool Function() canDispatch,
  }) => _retainWorkspaceOperation(
    () => _moveSessionToProject(key, project, canDispatch: canDispatch),
  );

  Future<bool> _moveSessionToProject(
    ProfileSessionKey key,
    Map<String, dynamic>? project, {
    required bool Function() canDispatch,
  }) async {
    final resource = _writable();
    if (!owns(key) || resource.scope != key.workspace) {
      throw StateError('Profile changed. Open the menu again.');
    }
    if (project != null &&
        (!resource._projects.contains(project) ||
            project['isNoProject'] == true ||
            ProfileGateway.projectDirectory(project).isEmpty)) {
      throw StateError('Project is unavailable. Open the menu again.');
    }
    final id = key.sessionId;
    if (resource._mutatingSessions.contains(id)) return false;
    if (resource._chats[id]?.runtime.blocksTurnAdmission == true) {
      throw StateError('Wait for this chat to finish before moving.');
    }
    resource._mutatingSessions.add(id);
    _changed();
    try {
      final directory = project == null
          ? await resource.gateway.files.defaultDirectory()
          : ProfileGateway.projectDirectory(project);
      final updated = await resource.gateway.moveSession(
        id,
        directory,
        canDispatch: () =>
            !_closed && identical(current, resource) && canDispatch(),
      );
      if (_closed) return true;
      _invalidateSessionLoad(resource);
      resource._projectGeneration++;
      resource._projectSessionsLoading = false;
      List<Map<String, dynamic>> moved(List<Map<String, dynamic>> rows) => [
        for (final row in rows) row['id'] == id ? {...row, ...updated} : row,
      ];
      resource._sessions = _readonlyWorkspaceRows(moved(resource._sessions));
      resource._projectSessions = _readonlyWorkspaceRows(
        moved(resource._projectSessions),
      );
      _invalidateProjectMembership(resource);
      _recordLocalProjectMembership(resource, id, project?['id'] as String?);
      resource._chats[id]?._projectId = project?['id'] as String?;
      // Do not leave a moved row in its old folder while the tree reloads.
      if (project == null ||
          resource._selectedProject?['id'] != project['id']) {
        resource._projectSessions = _readonlyWorkspaceRows([
          for (final row in resource._projectSessions)
            if (row['id'] != id) row,
        ]);
      }
      _browserMutated(
        SessionBrowserMutation(
          resource.scope,
          id,
          changes: updated,
          projectId: project?['id'] as String?,
        ),
      );
      return true;
    } finally {
      resource._mutatingSessions.remove(id);
      _changed();
    }
  }

  Future<void> selectProject(Map<String, dynamic>? project) {
    _navigationGeneration++;
    final resource = _writable();
    if (project != null && !resource._projects.contains(project)) {
      throw ArgumentError('Wrong project owner');
    }
    _invalidateSessionLoad(resource);
    resource._selectedProject = _readonlyOptionalWorkspaceRow(project);
    resource._selectedSession = null;
    resource._projectSessions = _readonlyWorkspaceRows([]);
    resource._projectSessionsError = null;
    resource._projectGeneration++;
    resource._projectSessionsLoading = false;
    _changed();
    return project == null ? Future.value() : _loadProject(resource, project);
  }

  Future<void> _loadProject(
    ProfileWorkspaceData resource,
    Map<String, dynamic> project,
  ) async {
    final generation = ++resource._projectGeneration;
    resource._projectSessionsLoading = true;
    _changed();
    try {
      final rows = <String, Map<String, dynamic>>{};
      final cursors = <String>{};
      String? cursor;
      do {
        final page = await resource.gateway.projectSessions(
          project['id'] as String,
          cursor: cursor,
        );
        if (_closed || generation != resource._projectGeneration) return;
        for (final row in page.rows) {
          rows[row['id'] as String] = row;
        }
        cursor = page.cursor;
        if (cursor != null && !cursors.add(cursor)) {
          throw const FormatException('Project page did not advance');
        }
      } while (cursor != null);
      resource._projectSessions = _readonlyWorkspaceRows(
        _enrichClientNames(
          resource,
          rows.values
              .where((row) => !resource.blocksSession(row['id'] as String))
              .toList(),
        ),
      );
      resource._projectSessionsError = null;
    } catch (e) {
      if (_closed || generation != resource._projectGeneration) return;
      resource._projectSessions = _readonlyWorkspaceRows([]);
      resource._projectSessionsError = e.toString();
    } finally {
      if (!_closed && generation == resource._projectGeneration) {
        resource._projectSessionsLoading = false;
        _changed();
      }
    }
  }

  Future<void> createProject(
    String name,
    String path, {
    required String color,
    required String icon,
    List<String>? agents,
    required bool Function() canDispatch,
  }) => _retainWorkspaceOperation(() async {
    final resource = _writable();
    if (resource._creatingProject) {
      throw StateError(
        'A project is already being created. Wait for it to finish.',
      );
    }
    resource._creatingProject = true;
    _changed();
    try {
      final project = _savedProject(
        await resource.gateway.createProject(
          name,
          path,
          color: color,
          icon: icon,
          agents: agents,
          canDispatch: () =>
              !_closed && identical(_current, resource) && canDispatch(),
        ),
      );
      if (_closed) return;
      _applyProjects(resource, [...resource._projects, project]);
      _browserMutated(
        ProjectBrowserMutation(
          resource.scope,
          project['id'] as String,
          project,
        ),
      );
    } finally {
      resource._creatingProject = false;
      _changed();
    }
  });

  Map<String, dynamic> _savedProject(Map<String, dynamic> project) {
    if (project['id'] is! String || project['name'] is! String) {
      throw const FormatException('Invalid confirmed project');
    }
    return {
      ...project,
      'label': project['name'],
      'path': project['primary_path'],
    };
  }

  ProfileWorkspaceData _projectMutationOwner(
    WorkspaceScope owner,
    String projectId,
  ) {
    final resource = _writable();
    if (resource.scope != owner) {
      throw StateError('Profile changed. Open the project menu again.');
    }
    if (!resource._projects.any((project) => project['id'] == projectId)) {
      throw StateError('Project is unavailable. Refresh and try again.');
    }
    return resource;
  }

  void _applyProjects(
    ProfileWorkspaceData resource,
    List<Map<String, dynamic>> projects, {
    String? deletedId,
    String? selectedSessionAtMutation,
  }) {
    resource._projects = _readonlyWorkspaceRows(projects);
    _invalidateProjectMembership(resource);
    resource._projectsError = null;
    if (deletedId != null) {
      for (final chat in resource._chats.values) {
        if (chat._projectId == deletedId) {
          chat._projectId = null;
          chat._projectLoading = false;
          chat._projectLookupFailed = false;
        }
      }
    }
    final selectedId = resource._selectedProject?['id'];
    if (deletedId != null && selectedId == deletedId) {
      resource._selectedProject = null;
      if (resource._selectedSession == selectedSessionAtMutation) {
        resource._selectedSession = null;
      }
      resource._projectGeneration++;
      resource._projectSessions = _readonlyWorkspaceRows([]);
      resource._projectSessionsLoading = false;
      resource._projectSessionsError = null;
    } else if (selectedId != null) {
      resource._selectedProject = _readonlyOptionalWorkspaceRow(
        resource._projects
                .where((project) => project['id'] == selectedId)
                .firstOrNull ??
            resource._selectedProject,
      );
    }
  }

  Future<void> updateProject(
    WorkspaceScope owner,
    String id, {
    String? name,
    String? color,
    String? icon,
    String? path,
    required bool Function() canDispatch,
  }) => _retainWorkspaceOperation(() async {
    final resource = _projectMutationOwner(owner, id);
    if (name != null && name.trim().isEmpty ||
        path != null && path.trim().isEmpty) {
      throw ArgumentError('A project name and folder must not be empty');
    }
    bool admitted() =>
        !_closed && identical(current, resource) && canDispatch();
    void publish(Map<String, dynamic> confirmed) {
      if (_closed) return;
      final project = _savedProject(confirmed);
      _applyProjects(resource, [
        for (final existing in resource._projects)
          if (existing['id'] == id)
            {
              if (path == null && existing['sessionIds'] != null)
                'sessionIds': existing['sessionIds'],
              ...project,
            }
          else
            existing,
      ]);
      _browserMutated(ProjectBrowserMutation(resource.scope, id, project));
    }

    var folderSaved = false;
    if (path != null) {
      publish(
        await resource.gateway.replaceProjectFolder(
          id,
          path,
          canDispatch: admitted,
          onConfirmed: (confirmed) {
            folderSaved = true;
            publish(confirmed);
          },
        ),
      );
    }
    if (name != null || color != null || icon != null) {
      try {
        publish(
          await resource.gateway.updateProject(
            id,
            name: name,
            color: color,
            icon: icon,
            canDispatch: admitted,
          ),
        );
      } catch (_) {
        if (folderSaved) {
          throw StateError(
            "Folder saved. Other changes weren't confirmed. Try saving again.",
          );
        }
        rethrow;
      }
    } else if (path == null) {
      throw ArgumentError('No project changes supplied');
    }
  });

  /// Reads the agents attached to [projectId] via `projects.get`.
  /// Returns `null` when the server omits `agents` (older Hermes versions).
  Future<List<String>?> readProjectAgents(
    WorkspaceScope owner,
    String projectId,
  ) async {
    final resource = _resource(owner.profileName);
    final project = await resource.gateway.getProject(
      projectId,
      canDispatch: () => !_closed && _resources[owner] == resource,
    );
    final agents = parseProjectAgents(project['agents']);
    if (!_closed && agents != null) {
      final updated = [
        for (final existing in resource._projects)
          if (existing['id'] == projectId)
            {...existing, 'agents': agents}
          else
            existing,
      ];
      resource._projects = _readonlyWorkspaceRows(updated);
      _changed(saveReading: false);
    }
    return agents;
  }

  /// Updates the agents sharing [projectId] via `projects.set_agents`.
  /// If [owner]'s profile is removed from [agents], detaches the project from
  /// [owner]'s local list without deleting it for sibling agents.
  Future<Map<String, dynamic>> setProjectAgents(
    WorkspaceScope owner,
    String projectId,
    List<String> agents, {
    required bool Function() canDispatch,
  }) => _retainWorkspaceOperation(() async {
    final resource = _projectMutationOwner(owner, projectId);
    final selectedSession = resource._selectedSession;
    final confirmed = _savedProject(
      await resource.gateway.setProjectAgents(
        projectId,
        agents,
        canDispatch: () =>
            !_closed && identical(_current, resource) && canDispatch(),
      ),
    );
    if (_closed) return confirmed;
    final nextAgents =
        parseProjectAgents(confirmed['agents']) ??
        parseProjectAgents(agents) ??
        const <String>[];
    final remainsOnOwner = nextAgents.contains(owner.profileName);
    if (!remainsOnOwner) {
      _applyProjects(
        resource,
        resource._projects
            .where((project) => project['id'] != projectId)
            .toList(),
        deletedId: projectId,
        selectedSessionAtMutation: selectedSession,
      );
      _browserMutated(ProjectBrowserMutation(resource.scope, projectId, null));
    } else {
      _applyProjects(resource, [
        for (final existing in resource._projects)
          if (existing['id'] == projectId)
            {
              if (existing['sessionIds'] != null)
                'sessionIds': existing['sessionIds'],
              ...confirmed,
            }
          else
            existing,
      ]);
      _browserMutated(
        ProjectBrowserMutation(resource.scope, projectId, confirmed),
      );
    }
    for (final sibling in _resources.values) {
      if (!identical(sibling, resource)) {
        _invalidateProjectMembership(sibling);
      }
    }
    _changed();
    return confirmed;
  });

  /// Removes [projectId] from [owner]'s agent only (preserving it for other
  /// shared agents). Throws [StateError] if [owner] is the sole attached agent.
  Future<void> unshareProjectFromCurrentAgent(
    WorkspaceScope owner,
    String projectId, {
    required bool Function() canDispatch,
  }) async {
    final resource = _projectMutationOwner(owner, projectId);
    final cached = resource._projects
        .where((project) => project['id'] == projectId)
        .firstOrNull;
    final currentAgents =
        await readProjectAgents(owner, projectId) ??
        parseProjectAgents(cached?['agents']);
    if (currentAgents == null || currentAgents.length <= 1) {
      throw StateError(
        'This project is only attached to ${owner.profileName}. Delete it instead.',
      );
    }
    final remaining = [
      for (final agent in currentAgents)
        if (agent != owner.profileName) agent,
    ];
    await setProjectAgents(
      owner,
      projectId,
      remaining,
      canDispatch: canDispatch,
    );
  }

  Future<void> deleteProject(
    WorkspaceScope owner,
    String id, {
    required bool Function() canDispatch,
  }) => _retainWorkspaceOperation(() async {
    final resource = _projectMutationOwner(owner, id);
    final selectedSession = resource._selectedSession;
    await resource.gateway.deleteProject(
      id,
      canDispatch: () =>
          !_closed && identical(_current, resource) && canDispatch(),
    );
    if (_closed) return;
    _applyProjects(
      resource,
      resource._projects.where((project) => project['id'] != id).toList(),
      deletedId: id,
      selectedSessionAtMutation: selectedSession,
    );
    _browserMutated(ProjectBrowserMutation(resource.scope, id, null));
  });

  Future<void> addAttachments(
    ProfileChat chat,
    List<({String path, String name})> files,
  ) async {
    _commandOwner(chat);
    if (!canAddAttachment(chat)) throw StateError('Wait for the current turn');
    await chat.composer.addFiles(files);
    await _drainQueuedPrompts(chat);
  }

  Future<void> addPastedImage(
    ProfileChat chat,
    Future<Uint8List> Function() readImage,
  ) async {
    _commandOwner(chat);
    if (!canAddAttachment(chat)) throw StateError('Wait for the current turn');
    await chat.composer.pasteImage(readImage);
    await _drainQueuedPrompts(chat);
  }

  Future<void> removeAttachment(ProfileChat chat, String id) async {
    _commandOwner(chat);
    if (!canRemoveAttachment(chat, id)) return;
    // Uploads are staging-only: dropping the draft revokes its reference.
    await chat.composer.removeAttachment(id);
  }

  bool canAddAttachment(ProfileChat chat) {
    final resource = _resources[chat._key.workspace];
    return !_closed &&
        identical(resource?._chats[chat._key.sessionId], chat) &&
        !resource!.blocksSession(chat._key.sessionId) &&
        !resource._mutatingSessions.contains(chat._key.sessionId) &&
        !chat._replacingExpiredRuntime &&
        chat.composer.canAddAttachment;
  }

  bool canRemoveAttachment(ProfileChat chat, String id) =>
      canAddAttachment(chat) && chat.composer.canRemoveAttachment(id);

  ProfileSessionKey? get voiceTarget {
    final chat = notificationChat ?? current?.chat;
    return _closed ||
            switching ||
            chat?.composer.observation.editingEntry != null
        ? null
        : chat?.key;
  }

  bool admitsVoice(ProfileChat chat, ProfileSessionKey target) =>
      voiceTarget == target &&
      chat.key == target &&
      identical(notificationChat ?? current?.chat, chat);

  bool admitsDictation(ProfileChat chat, ProfileSessionKey target) =>
      admitsVoice(chat, target) &&
      !chat.runtime.opening &&
      !chat.runtime.commandRunning &&
      !chat.runtime.changingAnswer;

  bool canDictate(ProfileChat chat) => admitsDictation(chat, chat.key);

  VoiceReplyKey voiceReplyKey(ProfileChat chat, Map<String, dynamic> message) =>
      VoiceReplyKey(chat.key, answerMessageId(message) ?? message);

  VoiceReply voiceReply(ProfileChat chat, Map<String, dynamic> message) =>
      VoiceReply(
        key: voiceReplyKey(chat, message),
        text: answerMessageText(message),
      );

  RemoteVoice voiceForChat(ProfileChat chat, ProfileSessionKey target) {
    _owned(chat);
    if (!admitsVoice(chat, target)) {
      throw StateError('This voice target is no longer available.');
    }
    return HermesVoice.forConnection(access, target.workspace.profileName);
  }

  ComposerVoiceDraft captureVoiceDraft(ProfileChat chat) {
    _commandOwner(chat);
    if (!canDictate(chat)) {
      throw StateError('This chat is not available for dictation.');
    }
    return chat.composer.captureVoiceDraft();
  }

  Future<void> applyVoiceDraft(
    ProfileChat chat,
    ComposerVoiceDraft capture,
    String text,
  ) {
    _commandOwner(chat);
    if (!admitsVoice(chat, capture.key)) {
      throw StateError('This chat is not available for dictation.');
    }
    return chat.composer.applyVoiceDraft(capture, text);
  }

  Future<void> updateDraft(
    ProfileChat chat,
    String text, {
    ComposerReference? reference,
  }) async {
    _commandOwner(chat);
    final replacement = chat._replacementCompletion;
    if (replacement != null) {
      await replacement.future;
      return updateDraft(chat, text, reference: reference);
    }
    await chat.composer.editText(text, reference: reference);
  }

  Future<void> stageSharedDraft(
    ProfileChat chat,
    AndroidSharePayload payload,
  ) async {
    _commandOwner(chat);
    if (!canAddAttachment(chat)) throw StateError('Wait for the current turn');
    await chat.composer.stageShared(payload);
    await _drainQueuedPrompts(chat);
  }

  Future<void> _restoreDraft(ProfileChat chat) async {
    if (chat.readingInboxResult) return;
    await chat.composer.restore();
  }

  Future<void> _restoreWaitingOutboxes() async {
    for (final profile in _discovery!.profiles) {
      final waiting = _drafts
          .summaries(profileName: profile.name)
          .where((draft) => draft.queuedCount > 0)
          .toList();
      if (waiting.isEmpty || _closed) continue;
      final resource = _resource(profile.name);
      for (final draft in waiting) {
        if (resource.blocksSession(draft.sessionId)) continue;
        final chat = resource._chats.putIfAbsent(
          draft.sessionId,
          () => _createChatRecord(
            key: ProfileSessionKey(resource.scope, draft.sessionId),
            runtimeId: draft.sessionId,
            title: 'Chat',
          ).._runtime.installOfflineReading(),
        );
        await _restoreDraft(chat);
      }
      if (!_closed) {
        await _reconnectResource(resource, allowSilent: true);
      }
    }
  }

  Future<void> _clearStoredDraft(WorkspaceScope scope, String sessionId) {
    return _drafts.write(
      profileName: scope.profileName,
      sessionId: sessionId,
      text: '',
      attachments: const [],
    );
  }

  static execution.ChatRuntime _createRuntime(
    ProfileSessionKey key,
    String runtimeId,
  ) => execution.ChatRuntime(runtimeId: runtimeId);

  ProfileChat _createChatRecord({
    required ProfileSessionKey key,
    required String runtimeId,
    required String title,
    String source = '',
    String? clientName,
    String? parentSessionId,
    int? forkAfterRowId,
    String? projectId,
  }) {
    final runtime = _runtimeFactory(key, runtimeId);
    if (runtime.observation.runtimeId != runtimeId) {
      runtime.dispose();
      throw StateError(
        'The composed runtime must retain the captured live identity.',
      );
    }
    late final ProfileChat chat;
    final composer = _createComposer(key, () => chat);
    chat = ProfileChat(
      key: key,
      runtime: runtime,
      title: title,
      source: source,
      clientName: clientName,
      parentSessionId: parentSessionId,
      forkAfterRowId: forkAfterRowId,
      projectId: projectId,
      composer: composer,
      reading:
          TranscriptReading(
            readingMemory: ConversationReadingRegistry(preferences).chat(key),
            gateway: _resource(key.workspace.profileName).gateway,
          )..restoreToolDurations(
            _snapshots.readToolDurations(
              key.workspace.profileName,
              key.sessionId,
            ),
          ),
    );
    final questions = HermesQuestionHistory(
      preferences,
      jsonEncode([
        'chat',
        key.workspace.connectionIdentity,
        key.workspace.profileName,
        key.sessionId,
      ]),
    );
    chat.reading.questionHistory = questions;
    runtime.onQuestion = (question) => chat.reading.observeQuestion(
      question,
      afterTool: runtime.observation.activityEntries
          .whereType<ChatToolEntry>()
          .lastOrNull
          ?.activity
          .toolId,
    );
    runtime.onQuestionReconciliation = (kind, active) =>
        questions.reconcile(active, kind: kind);
    runtime.publishQuestionHistory();
    _savedToolDurationRevisions[chat] = (
      key,
      chat.reading.toolDurationRevision,
    );
    return chat;
  }

  ComposerSession _createComposer(
    ProfileSessionKey key,
    ProfileChat Function() chat,
  ) {
    return ComposerSession(
      key: key,
      store: _drafts,
      attachments: attachments,
      ensureAvailable: () {
        _commandOwner(chat());
      },
      acknowledgedDeletion: () =>
          _resources[key.workspace]?.deletedSessions.contains(key.sessionId) ==
              true ||
          _deletedDrafts
                  .receipt(key.workspace.profileName, key.sessionId)
                  ?.confirmed ==
              true,
      runtime: () => _composerRuntime(chat()),
      isImmediateCommand: (text) => isImmediateComposerCommand(chat(), text),
      onChanged: (change) {
        if (_closed) return;
        switch (change) {
          case ComposerChange.text:
            _composerChanges.notifyListeners();
          case ComposerChange.work:
          case ComposerChange.status:
            _changed();
          case ComposerChange.retention:
            _scheduleRetention();
        }
      },
    );
  }

  ComposerRuntimeObservation _composerRuntime(ProfileChat chat) {
    final resource = _resources[chat._key.workspace];
    return ComposerRuntimeObservation(
      runtimeId: chat.runtime.runtimeId,
      working: chat.runtime.blocksTurnAdmission,
      canSteer: chat.runtime.canSteer,
      attachmentBlocked: chat.attachmentBlocked,
      connected:
          !_closed &&
          !chat.runtime.opening &&
          !chat.runtime.offline &&
          resource?._recovering == false &&
          resource?._offlineSnapshot == false &&
          connectionStatus.access != ConnectionAvailability.unavailable &&
          (!connectionStatus.hasLiveObservation(
                chat._key.workspace.profileName,
              ) ||
              connectionStatus.liveAvailable(chat._key.workspace.profileName)),
      automaticDrainAvailable:
          !_closed &&
          !chat.runtime.opening &&
          !chat.runtime.offline &&
          resource?._recovering == false &&
          resource?._offlineSnapshot == false &&
          connectionStatus.access == ConnectionAvailability.available &&
          connectionStatus.liveAvailable(chat._key.workspace.profileName),
      switching: switching,
      changingAnswer: chat.runtime.changingAnswer,
      commandRunning: chat.runtime.commandRunning,
      changingIntelligence: chat._changingIntelligence,
      failedOrCancelled: {
        ChatExecution.failed,
        ChatExecution.cancelled,
      }.contains(chat.runtime.execution),
      historyAvailable: chat.reading.historyError == null,
    );
  }

  ProfileWorkspaceData _owned(ProfileChat chat) {
    final resource = _resources[chat._key.workspace];
    if (resource == null ||
        !identical(resource._chats[chat._key.sessionId], chat)) {
      throw ArgumentError('Chat does not belong to this controller');
    }
    return resource;
  }

  ProfileWorkspaceData _commandOwner(ProfileChat chat) {
    final resource = _owned(chat);
    if (chat.readingInboxResult) {
      throw StateError(
        'This routine is still running. Reply when it finishes.',
      );
    }
    if (_recoveringStoredDrafts.contains(chat._key)) {
      throw StateError(
        'This saved draft is moving to its new chat. Local work is kept.',
      );
    }
    if (_closed ||
        resource.blocksSession(chat._key.sessionId) ||
        _deletedDrafts.blocks(
          chat._key.workspace.profileName,
          chat._key.sessionId,
        )) {
      throw StateError(
        'Chat deletion is pending or the workspace closed. Local work is kept.',
      );
    }
    return resource;
  }

  /// A resume read can replace only the facts it still owns. Live events and
  /// newer reads take precedence, even when they leave the status unchanged.
  ({bool Function() owned, bool Function() current}) _captureResume(
    ProfileWorkspaceData resource,
    ProfileChat chat, {
    bool startRead = true,
  }) {
    final key = chat._key;
    final capture = chat._runtime.captureRead(startRead: startRead);
    final runtime = capture.runtimeId;
    bool owned() =>
        !_closed &&
        identical(_resources[key.workspace], resource) &&
        !resource.blocksSession(key.sessionId) &&
        chat._key == key &&
        identical(resource._chats[key.sessionId], chat) &&
        chat.runtime.runtimeId == runtime;
    bool currentRead() => owned() && capture.current;
    return (owned: owned, current: currentRead);
  }

  String? _serverParent(Object? value, String sessionId) {
    if (value is! String || value.trim().isEmpty || value == sessionId) {
      return null;
    }
    return value;
  }

  void _applyServerParentRows(
    ProfileWorkspaceData resource,
    String sessionId,
    Object? value,
  ) {
    final parent = _serverParent(value, sessionId);
    List<Map<String, dynamic>> updated(List<Map<String, dynamic>> rows) => [
      for (final row in rows)
        row['id'] == sessionId ? {...row, 'parent_session_id': parent} : row,
    ];
    resource._sessions = _readonlyWorkspaceRows(updated(resource._sessions));
    resource._projectSessions = _readonlyWorkspaceRows(
      updated(resource._projectSessions),
    );
  }

  int? _serverForkAfterRowId(Object? value) =>
      value is int && value > 0 ? value : null;

  void _applyServerForkRows(
    ProfileWorkspaceData resource,
    String sessionId,
    Object? value,
  ) {
    final rowId = _serverForkAfterRowId(value);
    List<Map<String, dynamic>> updated(List<Map<String, dynamic>> rows) => [
      for (final row in rows)
        row['id'] == sessionId ? {...row, 'fork_after_row_id': rowId} : row,
    ];
    resource._sessions = _readonlyWorkspaceRows(updated(resource._sessions));
    resource._projectSessions = _readonlyWorkspaceRows(
      updated(resource._projectSessions),
    );
  }

  int? forkAfterRowId(ProfileChat chat) {
    final resource = _owned(chat);
    final rows = <Map<String, dynamic>>[
      ...resource.visibleSessions,
      ...resource._sessions,
    ];
    for (final row in rows.where((row) => row['id'] == chat._key.sessionId)) {
      if (row.containsKey('fork_after_row_id')) {
        return _serverForkAfterRowId(row['fork_after_row_id']);
      }
    }
    return chat._forkAfterRowId;
  }

  String? parentSessionId(ProfileChat chat) {
    final resource = _owned(chat);
    final rows = <Map<String, dynamic>>[
      ...resource.visibleSessions,
      ...resource._sessions,
    ];
    for (final row in rows.where((row) => row['id'] == chat._key.sessionId)) {
      if (row.containsKey('parent_session_id')) {
        return _serverParent(row['parent_session_id'], chat._key.sessionId);
      }
    }
    return chat._parentSessionId;
  }

  Future<String?> openParentChat(
    ProfileChat chat, {
    int? forkAfterRowId,
  }) async {
    final resource = _commandOwner(chat);
    final parent = parentSessionId(chat);
    if (parent == null) throw StateError('This chat has no server parent');
    final targetRowId =
        _serverForkAfterRowId(forkAfterRowId) ?? this.forkAfterRowId(chat);
    final opened = await openSession(ProfileSessionKey(resource.scope, parent));
    if (opened != null && targetRowId != null) {
      return jumpToMessage(opened, rowId: targetRowId);
    }
    return null;
  }

  /// Canonical branch preparation and commit both require an idle source.
  bool canBranchAnswer(ProfileChat chat) =>
      branchAnswerRestriction(chat) == null;

  /// The same admission decision supplies the saved-answer control's feedback.
  String? branchAnswerRestriction(
    ProfileChat chat, {
    Map<String, dynamic>? message,
  }) {
    if (message != null) {
      final reason = answerBranchRestriction(message);
      if (reason != null) return reason;
    }
    if (_closed || switching) {
      return 'Wait for this chat to finish opening before branching.';
    }
    if (chat.readOnlyReason != null) {
      return 'This chat is read-only. Branching is unavailable.';
    }
    if (chat.runtime.opening) {
      return 'Wait for this chat to finish opening before branching.';
    }
    if (recovering || chat.runtime.reconnecting) {
      return 'Wait for this chat to reconnect before branching.';
    }
    if (chat.runtime.offline) {
      return 'Reconnect before branching this chat.';
    }
    if (chat.runtime.blocksTurnAdmission) {
      return 'Wait for this turn to finish, or stop it, before branching.';
    }
    if (chat.runtime.changingAnswer || chat.branchingAnswer) {
      return 'Wait for the current answer action to finish before branching.';
    }
    if (chat.changingIntelligence) {
      return 'Wait for the model settings to finish changing before branching.';
    }
    return null;
  }

  /// Branches an answer, or regenerates it in place to match Desktop rewind.
  Future<ProfileChat?> branchAnswer(
    ProfileChat source,
    int messageIndex, {
    bool regenerate = false,
    int? expectedLaterTurns,
    bool Function()? isCurrentRequest,
  }) async {
    final resource = _commandOwner(source);
    if ((regenerate
            ? source.runtime.blocksTurnAdmission
            : !canBranchAnswer(source)) ||
        source.runtime.changingAnswer ||
        source.branchingAnswer ||
        source._changingIntelligence ||
        switching) {
      return null;
    }
    if (messageIndex < 0 || messageIndex >= source.reading.messages.length) {
      throw ArgumentError('Unknown answer');
    }
    final selected = source.reading.messages[messageIndex];
    final restriction = regenerate ? null : answerBranchRestriction(selected);
    if (restriction != null) throw StateError(restriction);
    final selectedId = answerMessageId(selected);
    if (selectedId == null) {
      throw StateError('Wait for this answer to be saved');
    }
    final navigation = _navigationGeneration;
    final profileGeneration = _generation;
    if (regenerate) {
      source._runtime.beginAnswerChange(submitting: false);
    } else {
      source._branchingAnswer = true;
    }
    _changed();
    try {
      // Address the saved row, even when only the newest history page is visible.
      final history = regenerate
          ? await resource.gateway.fullHistory(source.runtime.runtimeId)
          : await resource.gateway.branchHistory(
              source._key.sessionId,
              throughRowId: selectedId,
            );
      final targetIndex = history.indexWhere(
        (m) => answerMessageId(m) == selectedId,
      );
      final target = AnswerTarget.at(history, targetIndex);
      if (target == null ||
          answerMessageText(history[targetIndex]) !=
              answerMessageText(selected)) {
        throw StateError(
          'History changed. Reconnect to reload before branching.',
        );
      }
      if (regenerate && target.userOrdinal < 0) {
        throw StateError('This answer has no saved prompt to regenerate');
      }
      if (regenerate) {
        if (!await _regenerate(
          source,
          target,
          expectedLaterTurns: expectedLaterTurns,
        )) {
          throw StateError(source.runtime.error ?? 'Regeneration failed');
        }
        return source;
      }
      final expected = history
          .take(targetIndex + 1)
          .where(isBranchMessage)
          .toList();
      final result = await resource.gateway.branch(
        source.runtime.runtimeId,
        selectedId,
      );
      final id = result['stored_session_id'];
      if (id is! String ||
          id.isEmpty ||
          id == source._key.sessionId ||
          resource._chats.containsKey(id)) {
        throw const FormatException(
          'Branch has no new durable session identity',
        );
      }
      final parent = source._key.sessionId;
      final child = _createChatRecord(
        key: ProfileSessionKey(resource.scope, id),
        runtimeId: result['session_id'] as String,
        source: source._source,
        parentSessionId: parent,
        forkAfterRowId: selectedId,
        projectId: source._projectId,
        title: result['title']?.toString() ?? '${source.title} branch',
      );
      // Hydration observes model controls through the canonical chat owner.
      // Register the durable child before any owner-checked observations.
      resource._chats[id] = child;
      _invalidateProjectMembership(resource);
      _recordLocalProjectMembership(resource, id, child._projectId);
      _hydrate(child, result);
      // Retain the returned child even on validation failure, so it is reachable.
      resource._sessions = _readonlyWorkspaceRows([
        {
          'id': id,
          'title': child._title,
          'source': child._source,
          'profile': resource.scope.profileName,
          'parent_session_id': parent,
          'fork_after_row_id': selectedId,
        },
        ...resource._sessions,
      ]);
      final copied = await resource.gateway.branchHistory(id);
      child.reading.installSavedHistory(answerHistoryRows(copied));
      if (copied.length != expected.length ||
          List.generate(expected.length, (i) => i).any(
            (i) =>
                copied[i]['role'] != expected[i]['role'] ||
                answerMessageText(copied[i]) != answerMessageText(expected[i]),
          )) {
        throw StateError(
          'The fork was created, but its saved history does not match the selected answer. '
          'It is available in Chats. The original is unchanged.',
        );
      }
      if (_current == resource &&
          resource.chat == source &&
          (isCurrentRequest?.call() ?? true) &&
          navigation == _navigationGeneration &&
          profileGeneration == _generation &&
          !switching) {
        resource._selectedSession = id;
      }
      _changed();
      await refreshHistory(child);
      return child;
    } finally {
      if (regenerate) {
        source._runtime.finishAnswerChange();
      } else {
        source._branchingAnswer = false;
      }
      _changed();
    }
  }

  GitReviewSession openGitReview(ProfileChat chat) {
    final resource = _owned(chat);
    final runtime = chat.runtime.runtimeId;
    final authority = resource.gateway.canonical.session(runtime);
    void requireCurrent() {
      final current = resource.gateway.canonical.session(runtime);
      if (_closed ||
          !identical(_resources[chat._key.workspace], resource) ||
          !_isOwnedChat(chat) ||
          chat.runtime.runtimeId != runtime ||
          authority == null ||
          current?.authorityEpoch != authority.authorityEpoch ||
          current?.replayEpoch != authority.replayEpoch) {
        throw StateError('This conversation changed. Reopen Git review.');
      }
    }

    return GitReviewSession(
      server: administration(),
      requireCurrent: requireCurrent,
      readWorktrees: () async {
        requireCurrent();
        final worktrees = await readGitWorktrees(chat);
        requireCurrent();
        return worktrees;
      },
    );
  }

  bool _isDestructiveMutationRefusal(Object error) =>
      error is JsonRpcError &&
      error.method == 'session.mutate' &&
      const {
        'invalid_params',
        'revision_conflict',
        'stale_generation',
        'session_busy',
        'unknown_execution',
        'permission_denied',
        'session_read_only',
        'session_superseded',
        'not_found',
        'profile_mismatch',
      }.contains(error.reason);

  void _requireFailedTurnAdmission(
    ProfileChat chat,
    ProfileGateway gateway,
    TurnFailure expected, {
    required bool requireCanContinue,
    required String rejectedMessage,
  }) {
    if (!identical(chat.runtime.failure, expected) ||
        (requireCanContinue && !expected.canContinue) ||
        gateway.canonical.session(chat.runtime.runtimeId)?.pending.isNotEmpty ==
            true ||
        chat.runtime.blocksTurnAdmission ||
        chat.composer.observation.sending ||
        chat.composer.observation.preparing ||
        _current?.chat != chat) {
      throw StateError(rejectedMessage);
    }
  }

  Future<void> _submitFailedTurnRecovery(
    ProfileChat chat,
    ProfileGateway gateway,
    TurnFailure expected,
    String prompt,
  ) async {
    await _submitRevisionPrompt(chat, prompt);
    if (identical(chat.runtime.failure, expected) &&
        gateway.canonical
                .session(chat.runtime.runtimeId)
                ?.pending
                .any((row) => !row.queued) ==
            true) {
      chat._runtime.beginTurn(submitting: false);
      _changed();
    }
  }

  Future<void> continueFailedTurn(
    ProfileChat chat,
    TurnFailure expected,
  ) async {
    final gateway = _commandOwner(chat).gateway;
    _requireFailedTurnAdmission(
      chat,
      gateway,
      expected,
      requireCanContinue: true,
      rejectedMessage: 'Review the current conversation before continuing.',
    );
    await _submitFailedTurnRecovery(chat, gateway, expected, 'continue');
  }

  /// Retries a retryable or rate-limit-recovered failed turn by re-submitting
  /// the last user prompt (or `'continue'` when continuation is offered)
  /// without disturbing the user's current composer draft.
  Future<void> retryFailedTurn(ProfileChat chat, TurnFailure expected) async {
    final gateway = _commandOwner(chat).gateway;
    _requireFailedTurnAdmission(
      chat,
      gateway,
      expected,
      requireCanContinue: false,
      rejectedMessage: 'Review the current conversation before retrying.',
    );
    String? prompt;
    for (var i = chat.reading.messages.length - 1; i >= 0; i--) {
      final entry = chat.reading.messages[i];
      if (entry['role'] == 'user') {
        final content = (entry['content'] ?? entry['text'] ?? '')
            .toString()
            .trim();
        if (content.isNotEmpty) {
          prompt = content;
          break;
        }
      }
    }
    if (prompt == null) {
      if (expected.canContinue) {
        await continueFailedTurn(chat, expected);
        return;
      }
      throw StateError('No previous prompt is available to retry.');
    }
    await _submitFailedTurnRecovery(chat, gateway, expected, prompt);
  }

  Future<void> _submitRevisionPrompt(ProfileChat chat, String text) async {
    final gateway = _commandOwner(chat).gateway;
    final runtime = chat.runtime.runtimeId;
    final ticket = await chat.composer.beginSubmission(
      prompt: text,
      preserveComposer: true,
    );
    var dispatched = false;
    try {
      final payload = <String, dynamic>{
        'session_id': runtime,
        'submission_id': ticket.submissionId,
        'text': text,
        if (gateway.canonicalClarifyBatch) 'clarify_batch': true,
      };
      await chat.composer.prepareDispatch(ticket, payload: payload);
      _commandOwner(chat);
      if (chat.runtime.runtimeId != runtime) {
        throw StateError('Conversation changed before replay.');
      }
      final observedSequence = gateway.canonical.session(runtime)!.sequence;
      dispatched = true;
      final receipt = CanonicalAdmission.fromJson(
        await gateway.call('prompt.submit', payload),
      );
      if (receipt.sessionId != runtime) {
        throw const FormatException(
          'Replay receipt belongs to another conversation',
        );
      }
      gateway.canonical.admission(
        receipt,
        inputId: ticket.submissionId,
        text: ticket.text,
        observedSequence: observedSequence,
      );
      _observeCanonicalPending(chat);
      try {
        await chat.composer.settle(ticket, ComposerDelivery.accepted);
      } finally {
        // The server owns accepted work even if local journal cleanup fails.
        await _refreshCanonicalPending(chat);
      }
    } catch (_) {
      await chat.composer.settle(
        ticket,
        dispatched
            ? ComposerDelivery.uncertain
            : ComposerDelivery.definitelyUnsent,
      );
      rethrow;
    }
  }

  void _requireRevisionDepth(
    List<Map<String, dynamic>> history,
    int index,
    int? expected, {
    int maxUnpersistedTail = 0,
  }) {
    if (expected == null) return;
    final actual = history.skip(index + 1).where(isHumanAnswerPrompt).length;
    final minimum = math.max(0, expected - maxUnpersistedTail);
    if (actual > expected || actual < minimum) {
      throw const FormatException(
        'Later work changed. Review the affected turns before revising this message.',
      );
    }
  }

  Future<bool> _regenerate(
    ProfileChat chat,
    AnswerTarget target, {
    int? expectedLaterTurns,
  }) async {
    final resource = _commandOwner(chat);
    final originalReading = chat.reading.captureBranch();
    final runtimeChange = chat._runtime.beginAnswerChange(submitting: true);
    _changed();
    var submitted = false;
    var rejected = false;
    try {
      _commandOwner(chat);
      await resource.gateway.requireProfile();
      final fence = resource.gateway.canonical.session(chat.runtime.runtimeId)!;
      final history = await resource.gateway.fullHistory(
        chat.runtime.runtimeId,
      );
      final users = history.where(isAnswerPrompt).toList();
      if (target.userRowId == null ||
          target.userRowId! <= 0 ||
          target.userOrdinal >= users.length ||
          users[target.userOrdinal]['row_id'] != target.userRowId ||
          answerMessageText(users[target.userOrdinal]) != target.prompt) {
        throw StateError(
          'Could not locate the original prompt in this conversation',
        );
      }
      final prompt = users[target.userOrdinal];
      _requireRevisionDepth(
        history,
        history.indexOf(prompt),
        expectedLaterTurns,
      );
      if (!isHumanAnswerPrompt(prompt)) {
        throw StateError('An internal delivery cannot be replayed as a prompt');
      }
      final rowId = prompt['row_id'];
      if (rowId is! int || rowId <= 0) {
        throw StateError(
          'The gateway did not return a saved prompt address for regeneration',
        );
      }
      _commandOwner(chat);
      final wireText = await _prepareReferences(
        chat,
        answerMessageDisplayText(prompt),
        selected: _savedReferences(prompt),
      );
      await _journal();
      _commandOwner(chat);
      chat.reading.stageRegeneration(history, history.indexOf(prompt));
      chat._runtime.acceptTurn();
      _changed();
      _commandOwner(chat);
      submitted = true;
      await resource.gateway.mutateSession(chat.runtime.runtimeId, 'rewind', {
        'target_message_id': rowId,
      }, expected: fence);
      await _submitRevisionPrompt(chat, wireText);
    } catch (e) {
      _observeCanonicalPending(chat);
      if (!submitted || _isDestructiveMutationRefusal(e)) {
        rejected = true;
        chat.reading.restoreBranch(
          originalReading,
          restoreStreaming: !submitted,
        );
        chat._runtime.rejectRegeneration(
          runtimeChange,
          dispatched: submitted,
          error: e is FormatException && !submitted
              ? e.message.toString()
              : 'Hermes did not accept the regeneration. The conversation is unchanged.',
        );
      } else {
        chat._runtime.deliveryUncertain(
          'Regeneration status is uncertain. Reconnect to check history.',
        );
        _scheduleReconnect(resource);
      }
    }
    await _journal();
    chat._runtime.finishAnswerChange();
    _changed();
    return !rejected;
  }

  ({int? previousSavedRowId, int humanOffsetAfterBoundary})?
  _inFlightPromptAnchor(ProfileChat chat, Map<String, dynamic> selected) {
    if (!isHumanAnswerPrompt(selected) || answerMessageId(selected) != null) {
      return null;
    }
    final messages = chat.reading.messages;
    final selectedIndex = messages.indexWhere(
      (row) => identical(row, selected),
    );
    if (selectedIndex < 0) return null;
    final lastSavedIndex = messages.lastIndexWhere(
      (row) => (answerMessageId(row) ?? 0) > 0,
    );
    if (selectedIndex <= lastSavedIndex) return null;
    var humanOffset = 0;
    for (var i = lastSavedIndex + 1; i < selectedIndex; i++) {
      if (isHumanAnswerPrompt(messages[i])) humanOffset++;
    }
    return (
      previousSavedRowId: lastSavedIndex >= 0
          ? answerMessageId(messages[lastSavedIndex])
          : null,
      humanOffsetAfterBoundary: humanOffset,
    );
  }

  /// Whether a visible transcript row is eligible to show the Edit action.
  bool isEditablePromptRow(ProfileChat chat, Map<String, dynamic> selected) =>
      isHumanAnswerPrompt(selected) &&
      ((answerMessageId(selected) ?? 0) > 0 ||
          _inFlightPromptAnchor(chat, selected) != null);

  /// Captures durable or boundary-anchored identity for editing a prompt across
  /// ongoing-turn settlement and history refresh.
  PromptEditTarget capturePromptEditTarget(
    ProfileChat chat,
    Map<String, dynamic> selected,
  ) {
    final savedId = answerMessageId(selected);
    final anchor = savedId == null
        ? _inFlightPromptAnchor(chat, selected)
        : null;
    final submission = answerMessageDisplayMetadata(selected)['submission_id'];
    final content = UserMessageContent.fromMessage(selected);
    return PromptEditTarget._(
      selected: selected,
      savedId: savedId,
      previousSavedRowId: anchor?.previousSavedRowId,
      humanOffsetAfterBoundary: anchor?.humanOffsetAfterBoundary ?? 0,
      originalText: answerMessageText(selected),
      originalDisplayText: answerMessageDisplayText(selected).trim(),
      originalUserText: content.text.trim(),
      hasAttachments: content.attachments.isNotEmpty,
      submissionId: submission is String && submission.isNotEmpty
          ? submission
          : null,
    );
  }

  bool _promptRowMatches(
    Map<String, dynamic> candidate, {
    required String originalText,
    required String originalDisplayText,
    required String originalUserText,
    required bool originalHasAttachments,
    String? submissionId,
  }) {
    if (!isHumanAnswerPrompt(candidate)) return false;
    if (submissionId != null &&
        answerMessageDisplayMetadata(candidate)['submission_id'] ==
            submissionId) {
      return true;
    }
    if (answerMessageText(candidate) == originalText ||
        answerMessageDisplayText(candidate).trim() == originalDisplayText) {
      return true;
    }
    final candidateContent = UserMessageContent.fromMessage(candidate);
    final candidateUserText = candidateContent.text.trim();
    if (originalUserText.isNotEmpty && candidateUserText == originalUserText) {
      return true;
    }
    if (originalUserText.isEmpty &&
        originalHasAttachments &&
        candidateContent.attachments.isNotEmpty &&
        (candidateUserText.isEmpty ||
            candidateUserText == 'What do you see in this image?')) {
      return true;
    }
    return false;
  }

  bool _matchesPromptTarget(
    Map<String, dynamic> row,
    PromptEditTarget target,
  ) => _promptRowMatches(
    row,
    originalText: target.originalText,
    originalDisplayText: target.originalDisplayText,
    originalUserText: target.originalUserText,
    originalHasAttachments: target.hasAttachments,
    submissionId: target.submissionId,
  );

  ({int index, Map<String, dynamic> row})? _resolvePromptTargetInReading(
    ProfileChat chat,
    PromptEditTarget target,
  ) {
    final messages = chat.reading.messages;
    if (target.savedId != null) {
      final index = messages.indexWhere(
        (row) => answerMessageId(row) == target.savedId,
      );
      return index < 0 ? null : (index: index, row: messages[index]);
    }
    final direct = messages.indexWhere(
      (row) => identical(row, target.selected),
    );
    if (direct >= 0) return (index: direct, row: messages[direct]);
    final boundaryIndex = target.previousSavedRowId == null
        ? -1
        : messages.indexWhere(
            (row) => answerMessageId(row) == target.previousSavedRowId,
          );
    if (target.previousSavedRowId != null && boundaryIndex < 0) return null;
    final suffixHumans = <int>[
      for (var i = boundaryIndex + 1; i < messages.length; i++)
        if (isHumanAnswerPrompt(messages[i])) i,
    ];
    if (target.submissionId != null) {
      for (final index in suffixHumans) {
        if (answerMessageDisplayMetadata(messages[index])['submission_id'] ==
            target.submissionId) {
          return (index: index, row: messages[index]);
        }
      }
    }
    if (target.humanOffsetAfterBoundary >= suffixHumans.length) return null;
    final candidateIndex = suffixHumans[target.humanOffsetAfterBoundary];
    final candidate = messages[candidateIndex];
    if (!_matchesPromptTarget(candidate, target)) return null;
    return (index: candidateIndex, row: candidate);
  }

  /// Number of later human prompts in the currently loaded transcript.
  int laterUserTurnsForPrompt(ProfileChat chat, PromptEditTarget target) {
    final resolved = _resolvePromptTargetInReading(chat, target);
    if (resolved == null) return 0;
    return chat.reading.messages
        .skip(resolved.index + 1)
        .where(isHumanAnswerPrompt)
        .length;
  }

  /// Admission for the durable prompt edit command, shared by its UI entry points.
  bool canEditSavedPrompt(ProfileChat chat, Map<String, dynamic> selected) =>
      _canReplaceSavedPrompt(chat, selected, restore: false);

  /// Admission for a captured edit target, surviving live-turn settlement while
  /// the edit sheet remains open.
  bool canEditPromptTarget(ProfileChat chat, PromptEditTarget target) {
    final resolved = _resolvePromptTargetInReading(chat, target);
    if (resolved == null) return false;
    return _canReplaceSavedPrompt(chat, resolved.row, restore: false);
  }

  bool canRestoreSavedPrompt(ProfileChat chat, Map<String, dynamic> selected) =>
      _canReplaceSavedPrompt(chat, selected, restore: true) &&
      answerMessageDisplayText(selected).trim().isNotEmpty;

  bool _canReplaceSavedPrompt(
    ProfileChat chat,
    Map<String, dynamic> selected, {
    required bool restore,
  }) {
    if (_closed ||
        chat.readOnlyReason != null ||
        chat.runtime.opening ||
        chat.runtime.offline ||
        recovering ||
        chat.runtime.reconnecting ||
        chat.runtime.execution == ChatExecution.submitting ||
        chat.runtime.changingAnswer ||
        chat.branchingAnswer ||
        chat._changingIntelligence ||
        chat.runtime.commandRunning ||
        chat.composer.observation.sending ||
        chat.composer.observation.draining ||
        switching ||
        !isHumanAnswerPrompt(selected)) {
      return false;
    }
    if ((answerMessageId(selected) ?? 0) > 0) return true;
    return !restore && _inFlightPromptAnchor(chat, selected) != null;
  }

  /// Replaces one saved or in-flight user turn and everything after it in this
  /// session.
  Future<bool> editSavedPrompt(
    ProfileChat chat,
    Map<String, dynamic> selected,
    String rawText, {
    int? expectedLaterTurns,
  }) => _replaceSavedPrompt(
    chat,
    capturePromptEditTarget(chat, selected),
    rawText,
    restore: false,
    expectedLaterTurns: expectedLaterTurns,
  );

  /// Replaces a captured prompt edit target and everything after it.
  Future<bool> editPromptTarget(
    ProfileChat chat,
    PromptEditTarget target,
    String rawText, {
    int? expectedLaterTurns,
  }) => _replaceSavedPrompt(
    chat,
    target,
    rawText,
    restore: false,
    expectedLaterTurns: expectedLaterTurns,
  );

  /// Desktop checkpoint restore: cut this prompt and its tail, then rerun it.
  Future<bool> restoreSavedPrompt(
    ProfileChat chat,
    Map<String, dynamic> selected, {
    int? expectedLaterTurns,
  }) => _replaceSavedPrompt(
    chat,
    capturePromptEditTarget(chat, selected),
    answerMessageDisplayText(selected),
    restore: true,
    expectedLaterTurns: expectedLaterTurns,
  );

  Future<Map<String, dynamic>> _waitForRevisionIdle(
    ProfileChat chat,
    ProfileGateway gateway,
    CanonicalSessionObservation stopped,
    void Function() requireOwner, {
    required bool restore,
  }) async {
    final action = restore ? 'restoring' : 'editing';
    final elapsed = Stopwatch()..start();
    const limit = Duration(seconds: 10);
    while (elapsed.elapsed < limit) {
      requireOwner();
      final remaining = limit - elapsed.elapsed;
      if (remaining <= Duration.zero) break;
      final Map<String, dynamic> snapshot;
      try {
        snapshot = await gateway
            .resume(chat._key.sessionId)
            .timeout(
              remaining,
              onTimeout: () => throw FormatException(
                'Hermes is still stopping. Wait for the turn to finish before $action this prompt.',
              ),
            );
      } on JsonRpcError catch (error) {
        if (error.reason == 'snapshot_superseded') {
          requireOwner();
          final waitLeft = limit - elapsed.elapsed;
          if (waitLeft <= Duration.zero) break;
          await Future<void>.delayed(
            waitLeft < const Duration(milliseconds: 200)
                ? waitLeft
                : const Duration(milliseconds: 200),
          );
          continue;
        }
        rethrow;
      }
      requireOwner();
      final current = gateway.canonical.session(stopped.sessionId);
      if (snapshot['session_id'] != stopped.sessionId ||
          current == null ||
          current.generation != stopped.generation ||
          current.authorityEpoch != stopped.authorityEpoch ||
          current.replayEpoch != stopped.replayEpoch) {
        throw FormatException(
          'The running turn changed. Review the conversation before $action this prompt.',
        );
      }
      if (current.pending.any((row) => row.queued || row.unknown)) {
        throw FormatException(
          'Queued or uncertain messages still belong to this conversation. Resolve them before $action this prompt.',
        );
      }
      if (snapshot['running'] == false &&
          current.pending.every((row) => row.status == 'terminal')) {
        return snapshot;
      }
      if (snapshot['running'] is! bool) {
        throw const FormatException(
          'Hermes did not confirm whether the turn has stopped.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    throw FormatException(
      'Hermes is still stopping. Wait for the turn to finish before $action this prompt.',
    );
  }

  Future<bool> _replaceSavedPrompt(
    ProfileChat chat,
    PromptEditTarget target,
    String rawText, {
    required bool restore,
    int? expectedLaterTurns,
  }) async {
    final resource = _commandOwner(chat);
    final runtimeId = chat.runtime.runtimeId;
    final key = chat._key;
    void requireOwner() {
      if (!identical(_commandOwner(chat), resource) ||
          chat._key != key ||
          chat.runtime.runtimeId != runtimeId) {
        throw StateError('The conversation changed during the request');
      }
    }

    final text = rawText.trim();
    if (text.isEmpty || (!restore && text == target.originalDisplayText)) {
      return false;
    }
    final resolved = _resolvePromptTargetInReading(chat, target);
    final activeRow = resolved?.row ?? target.selected;
    final activeSavedId = answerMessageId(activeRow);
    final inFlightAnchor = activeSavedId == null
        ? _inFlightPromptAnchor(chat, activeRow)
        : null;
    if (!isHumanAnswerPrompt(activeRow) ||
        (activeSavedId == null && (restore || inFlightAnchor == null))) {
      throw StateError('Wait for this message to be saved');
    }
    if (!_canReplaceSavedPrompt(chat, activeRow, restore: restore)) {
      return false;
    }
    final unpersistedAfterTarget = resolved == null
        ? 0
        : chat.reading.messages
              .skip(resolved.index + 1)
              .where(
                (row) =>
                    isHumanAnswerPrompt(row) && answerMessageId(row) == null,
              )
              .length;
    final interruptFirst = chat.runtime.blocksTurnAdmission;
    final originalReading = chat.reading.captureBranch();
    var runtimeChange = chat._runtime.beginAnswerChange(submitting: true);
    _changed();
    ComposerPauseCapture? queuePause;
    var submitted = false;
    var acknowledged = false;
    try {
      queuePause = await chat.composer.pauseForAnswerEdit();
      requireOwner();
      await resource.gateway.requireProfile();
      if (interruptFirst) {
        requireOwner();
        final stopped = resource.gateway.canonical.session(runtimeId)!;
        try {
          await resource.gateway.call('session.interrupt', {
            'session_id': runtimeId,
          });
        } on JsonRpcError catch (error) {
          if (error.reason == 'stale_generation') {
            throw FormatException(
              'The running turn changed. Review the conversation before '
              '${restore ? 'restoring' : 'editing'} this prompt.',
            );
          }
          rethrow;
        }
        final idle = await _waitForRevisionIdle(
          chat,
          resource.gateway,
          stopped,
          requireOwner,
          restore: restore,
        );
        chat._runtime.installResume(idle);
        runtimeChange = chat._runtime.beginAnswerChange(submitting: true);
      }
      final fence = resource.gateway.canonical.session(runtimeId)!;
      final history = await resource.gateway.fullHistory(runtimeId);
      final int targetIndex;
      int? rowId;
      if (activeSavedId != null) {
        targetIndex = history.indexWhere(
          (message) => answerMessageId(message) == activeSavedId,
        );
        final activeContent = UserMessageContent.fromMessage(activeRow);
        if (targetIndex < 0 ||
            !_promptRowMatches(
              history[targetIndex],
              originalText: answerMessageText(activeRow),
              originalDisplayText: answerMessageDisplayText(activeRow).trim(),
              originalUserText: activeContent.text.trim(),
              originalHasAttachments: activeContent.attachments.isNotEmpty,
            )) {
          throw StateError(
            'History changed. Reconnect to reload before replacing this prompt.',
          );
        }
        _requireRevisionDepth(
          history,
          targetIndex,
          expectedLaterTurns,
          maxUnpersistedTail: interruptFirst ? unpersistedAfterTarget : 0,
        );
        final persistedId = history[targetIndex]['row_id'];
        if (persistedId is! int || persistedId <= 0) {
          throw StateError(
            'The gateway did not return a saved message address',
          );
        }
        rowId = persistedId;
      } else {
        final anchor = inFlightAnchor!;
        final boundaryIndex = anchor.previousSavedRowId == null
            ? -1
            : history.indexWhere(
                (message) =>
                    answerMessageId(message) == anchor.previousSavedRowId,
              );
        if (anchor.previousSavedRowId != null && boundaryIndex < 0) {
          throw StateError(
            'History changed. Reconnect to reload before replacing this prompt.',
          );
        }
        final suffixHumans = <int>[
          for (var i = boundaryIndex + 1; i < history.length; i++)
            if (isHumanAnswerPrompt(history[i])) i,
        ];
        if (suffixHumans.isEmpty &&
            anchor.humanOffsetAfterBoundary == 0 &&
            history.length == boundaryIndex + 1) {
          if (expectedLaterTurns != null &&
              expectedLaterTurns > unpersistedAfterTarget) {
            throw const FormatException(
              'Later work changed. Review the affected turns before revising this message.',
            );
          }
          targetIndex = history.length;
        } else {
          int? matchedIndex;
          if (target.submissionId != null) {
            for (final index in suffixHumans) {
              if (answerMessageDisplayMetadata(
                    history[index],
                  )['submission_id'] ==
                  target.submissionId) {
                matchedIndex = index;
                break;
              }
            }
          }
          matchedIndex ??= anchor.humanOffsetAfterBoundary < suffixHumans.length
              ? suffixHumans[anchor.humanOffsetAfterBoundary]
              : null;
          if (matchedIndex == null ||
              !_matchesPromptTarget(history[matchedIndex], target)) {
            throw StateError(
              'History changed. Reconnect to reload before replacing this prompt.',
            );
          }
          _requireRevisionDepth(
            history,
            matchedIndex,
            expectedLaterTurns,
            maxUnpersistedTail: interruptFirst ? unpersistedAfterTarget : 0,
          );
          final persistedId = history[matchedIndex]['row_id'];
          if (persistedId is! int || persistedId <= 0) {
            throw StateError(
              'The gateway did not return a saved message address',
            );
          }
          targetIndex = matchedIndex;
          rowId = persistedId;
        }
      }
      _commandOwner(chat);
      final wireText = await _prepareReferences(
        chat,
        text,
        selected: _savedReferences(activeRow),
      );
      requireOwner();
      await _journal();
      _commandOwner(chat);
      chat.reading.stageSavedPromptEdit(history, targetIndex, text);
      chat._runtime.acceptTurn();
      _changed();
      requireOwner();
      submitted = true;
      if (rowId != null) {
        await resource.gateway.mutateSession(runtimeId, 'rewind', {
          'target_message_id': rowId,
        }, expected: fence);
      }
      await _submitRevisionPrompt(chat, wireText);
      acknowledged = true;
    } catch (e) {
      _observeCanonicalPending(chat);
      if (!submitted || _isDestructiveMutationRefusal(e)) {
        chat.reading.restoreBranch(
          originalReading,
          restoreStreaming: !submitted,
        );
        var queueRestored = true;
        if (!submitted) {
          if (queuePause != null) {
            try {
              await chat.composer.finishAnswerEditPause(
                queuePause,
                definitelyUnsent: true,
              );
            } catch (_) {
              queueRestored = false;
            }
          }
        }
        chat._runtime.rejectSavedPromptEdit(
          runtimeChange,
          dispatched: submitted,
          error: e is FormatException && !submitted && queueRestored
              ? e.message.toString()
              : queueRestored
              ? restore
                    ? 'Hermes did not accept the restore. The conversation is unchanged.'
                    : 'Hermes did not accept the edited message.'
              : 'The message was not sent. Local queue recovery could not be saved.',
        );
      } else {
        chat._runtime.deliveryUncertain(
          '${restore ? 'Restore' : 'Edit'} status is uncertain. Reconnect to check history.',
        );
        _scheduleReconnect(resource);
      }
    } finally {
      if (queuePause != null) {
        await chat.composer.finishAnswerEditPause(
          queuePause,
          definitelyUnsent: false,
        );
      }
      chat._runtime.finishAnswerChange();
      await _journal();
      _changed();
    }
    return acknowledged;
  }

  bool _hydrateIntelligence(
    ProfileChat chat,
    Map<String, dynamic> response, {
    String? committedOperation,
  }) {
    final info = response['info'];
    var routeChanged = false;
    if (info is Map) {
      if (const [
        'model',
        'provider',
        'reasoning_effort',
      ].any(info.containsKey)) {
        chat._intelligenceRevision++;
      }
      if (!info.containsKey('stored_session_id') ||
          info['stored_session_id'] == chat._key.sessionId) {
        _hydrateTitle(chat, info['title']);
        _hydrateClientName(chat, parseSessionClientName(info));
      }
      routeChanged = _updateEffectiveRoute(
        chat,
        model: info['model']?.toString(),
        provider: info['provider']?.toString(),
      );
      if (info.containsKey('reasoning_effort')) {
        chat._reasoningEffort = info['reasoning_effort']?.toString();
      }
      final routeControls = _resources[chat.key.workspace]
          ?.gateway
          .modelCatalog
          .snapshot
          ?.choice(chat._provider ?? '', chat._model ?? '')
          ?.controls;
      if (routeControls != null) {
        chat._reasoningEffort = routeControls.normalizeEffortForModel(
          chat._reasoningEffort,
        );
      } else if (routeChanged &&
          !info.containsKey('reasoning_effort') &&
          chat._reasoningEffort?.trim().toLowerCase() == 'persistent') {
        chat._reasoningEffort = null;
      }
      if (info['yolo'] is bool) chat._yolo = info['yolo'] as bool;
      final pending = chat._pendingIntelligence;
      final clearedByCommit =
          committedOperation == 'model' ||
          (committedOperation == 'reasoning' &&
              pending != null &&
              chat.model == pending.choice.model &&
              (pending.useProfileDefault ||
                  chat.provider == pending.choice.provider));
      final matchesPending =
          pending != null &&
          chat.model == pending.choice.model &&
          (pending.useProfileDefault ||
              chat.provider == pending.choice.provider) &&
          chat.reasoningEffort == pending.reasoningEffort;
      if (clearedByCommit || matchesPending) {
        chat._pendingIntelligence = null;
        chat._pendingIntelligenceConfirmation = null;
      }
    }
    return routeChanged;
  }

  PendingIntelligenceConfirmation? _parsePendingIntelligenceConfirmation(
    ProfileChat chat,
    Map<String, dynamic> data, {
    Map<String, dynamic>? fallbackPayload,
  }) {
    final token = data['confirm'];
    if (token is! String || token.isEmpty) return null;
    final rawPayload = data['payload'];
    final payload = rawPayload is Map
        ? Map<String, dynamic>.from(rawPayload)
        : fallbackPayload != null
        ? Map<String, dynamic>.from(fallbackPayload)
        : <String, dynamic>{};
    final targetModel =
        (data['target_model'] ??
                payload['model'] ??
                chat.pendingIntelligence?.choice.model)
            ?.toString()
            .trim() ??
        '';
    final targetProvider =
        (data['target_provider'] ??
                payload['provider'] ??
                chat.pendingIntelligence?.choice.provider)
            ?.toString()
            .trim() ??
        '';
    if (targetModel.isEmpty) return null;
    payload.putIfAbsent('model', () => targetModel);
    if (targetProvider.isNotEmpty) {
      payload.putIfAbsent('provider', () => targetProvider);
    }
    final reasoning = payload['reasoning']?.toString().trim();
    final rawMessage = data['confirm_message']?.toString().trim() ?? '';
    final committedModel = data['committed_model']?.toString().trim();
    final committedProvider = data['committed_provider']?.toString().trim();
    return PendingIntelligenceConfirmation(
      runtimeId: chat.runtime.runtimeId,
      token: token,
      message: rawMessage.isEmpty
          ? 'Hermes requires confirmation before using this model.'
          : rawMessage,
      payload: payload,
      targetModel: targetModel,
      targetProvider: targetProvider,
      reasoningEffort: reasoning != null && reasoning.isNotEmpty
          ? reasoning
          : chat.pendingIntelligence?.reasoningEffort,
      committedModel: committedModel != null && committedModel.isNotEmpty
          ? committedModel
          : null,
      committedProvider:
          committedProvider != null && committedProvider.isNotEmpty
          ? committedProvider
          : null,
    );
  }

  bool _updateEffectiveRoute(
    ProfileChat chat, {
    String? model,
    String? provider,
  }) {
    final nextModel = model ?? chat._model;
    final nextProvider = provider ?? chat._provider;
    if (nextModel == chat._model && nextProvider == chat._provider) {
      return false;
    }
    chat._model = nextModel;
    chat._provider = nextProvider;
    chat._context = null;
    _invalidateContextDetails(chat);
    return true;
  }

  void _hydrateTitle(ProfileChat chat, Object? title) {
    if (title is! String || title.trim().isEmpty) return;
    final confirmed = title.trim();
    var changed = chat._title != confirmed;
    chat._title = confirmed;
    // A later Chats visit starts from these cached rows. Retain the confirmed
    // title there too, so its initial frame does not restore the old name.
    final resource = _resources[chat.key.workspace];
    List<Map<String, dynamic>> retitled(List<Map<String, dynamic>> rows) {
      if (!rows.any(
        (row) => row['id'] == chat.key.sessionId && row['title'] != confirmed,
      )) {
        return rows;
      }
      changed = true;
      return _readonlyWorkspaceRows([
        for (final row in rows)
          row['id'] == chat.key.sessionId ? {...row, 'title': confirmed} : row,
      ]);
    }

    if (resource != null) {
      resource._sessions = retitled(resource._sessions);
      resource._projectSessions = retitled(resource._projectSessions);
    }
    if (!changed) return;
    // Resume/info/title receipts already contain the confirmed title. Publish
    // it locally; the caller owns notification and no catalog read is needed.
    if (!_closed) {
      _browserMutations.value = SessionTitleObservation(
        chat.key.workspace,
        chat.key.sessionId,
        confirmed,
      );
    }
  }

  void _hydrateClientName(ProfileChat chat, String? clientName) {
    if (clientName == null || clientName.trim().isEmpty) return;
    final confirmed = clientName.trim();
    var changed = chat._clientName != confirmed;
    chat._clientName = confirmed;
    final resource = _resources[chat.key.workspace];
    if (resource != null) {
      if (resource._recordClientName(chat.key.sessionId, confirmed)) {
        changed = true;
      }
      List<Map<String, dynamic>> tagged(List<Map<String, dynamic>> rows) {
        if (!rows.any(
          (row) =>
              row['id'] == chat.key.sessionId &&
              parseSessionClientName(row) != confirmed,
        )) {
          return rows;
        }
        changed = true;
        return _readonlyWorkspaceRows([
          for (final row in rows)
            row['id'] == chat.key.sessionId
                ? {...row, 'client_name': confirmed}
                : row,
        ]);
      }

      resource._sessions = tagged(resource._sessions);
      resource._projectSessions = tagged(resource._projectSessions);
    }
    if (changed) _readingSnapshotDirty = true;
  }

  ModelChoice? modelObservation(ProfileChat chat) {
    final catalog = _owned(chat).gateway.modelCatalog.snapshot;
    return catalog?.choice(chat.provider ?? '', chat.model ?? '');
  }

  Future<void> _observeModelControls(ProfileChat chat) async {
    final resource = _owned(chat);
    final runtime = chat.runtime.runtimeId;
    final revision = chat._intelligenceRevision;
    final read = chat._intelligenceReadGeneration;
    try {
      final results = await Future.wait<Object>([
        resource.gateway.modelCatalog.load(),
        resource.gateway.call('config.get', {
          'session_id': runtime,
          'key': 'fast',
        }),
        resource.gateway.call('config.get', {
          'session_id': runtime,
          'key': 'reasoning',
        }),
      ]);
      if (_closed ||
          chat.runtime.runtimeId != runtime ||
          chat._intelligenceRevision != revision ||
          chat._intelligenceReadGeneration != read ||
          chat._changingIntelligence ||
          !identical(_resources[chat.key.workspace], resource)) {
        return;
      }
      chat._fastMode = ChatFastMode.fromValue(
        (results[1] as Map<String, dynamic>)['value'],
      );
      final routeControls = resource.gateway.modelCatalog.snapshot
          ?.choice(chat._provider ?? '', chat._model ?? '')
          ?.controls;
      final observedEffort = WsClient.normalizeReasoningEffort(
        (results[2] as Map<String, dynamic>)['value'],
      );
      chat._reasoningEffort = routeControls != null
          ? routeControls.normalizeEffortForModel(observedEffort)
          : observedEffort;
      chat._intelligenceRevision++;
      _changed();
    } catch (_) {
      // Optional controls wait for a successful read. Opening the picker can retry.
    }
  }

  /// Reads and writes always use this chat's immutable profile owner and live ID.
  Future<
    ({List<ModelChoice> choices, String defaultModel, String? defaultProvider})
  >
  loadIntelligence(ProfileChat chat) async {
    final resource = _commandOwner(chat);
    final gateway = resource.gateway;
    final key = chat._key;
    final runtime = chat.runtime.runtimeId;
    final read = ++chat._intelligenceReadGeneration;
    final revision = chat._intelligenceRevision;
    void requireCurrentRead() {
      if (_closed ||
          chat._key != key ||
          !identical(_resources[key.workspace], resource) ||
          !identical(resource._chats[key.sessionId], chat) ||
          chat.runtime.runtimeId != runtime ||
          read != chat._intelligenceReadGeneration ||
          revision != chat._intelligenceRevision ||
          chat._changingIntelligence) {
        throw StateError('Chat changed. Choose the model again.');
      }
      _commandOwner(chat);
    }

    requireCurrentRead();
    final results = await Future.wait<Object>([
      gateway.read('model/info'),
      gateway.modelCatalog.load(),
      gateway.call('config.get', {'session_id': runtime, 'key': 'reasoning'}),
      gateway.call('config.get', {'session_id': runtime, 'key': 'fast'}),
    ]);
    requireCurrentRead();
    final defaults = results[0] as Map<String, dynamic>;
    final choices = (results[1] as ModelCatalog).choices;
    if (choices.isEmpty) {
      throw StateError('This profile returned no selectable models.');
    }
    chat._intelligenceRevision++;
    chat._model ??= defaults['model']?.toString();
    chat._provider ??= defaults['provider']?.toString();
    final loadedEffort = WsClient.normalizeReasoningEffort(
      (results[2] as Map<String, dynamic>)['value'],
    );
    final loadedControls = (results[1] as ModelCatalog)
        .choice(chat._provider ?? '', chat._model ?? '')
        ?.controls;
    chat._reasoningEffort = loadedControls != null
        ? loadedControls.normalizeEffortForModel(loadedEffort)
        : loadedEffort;
    chat._fastMode = ChatFastMode.fromValue(
      (results[3] as Map<String, dynamic>)['value'],
    );
    _changed();
    return (
      choices: choices,
      defaultModel: defaults['model']?.toString() ?? 'Default',
      defaultProvider: defaults['provider']?.toString(),
    );
  }

  ValueListenable<int> modelCatalogRevision(ProfileChat chat) =>
      _owned(chat).gateway.modelCatalog.revisionNotifier;

  Future<List<ModelChoice>> refreshModelChoices(ProfileChat chat) async {
    final gateway = _owned(chat).gateway;
    final catalog = await gateway.modelCatalog.load(refresh: true);
    _owned(chat);
    _changed();
    return catalog.choices;
  }

  Future<bool> _writeIntelligence(
    ProfileChat chat,
    ChatIntelligenceSelection selection, {
    required Future<bool> Function(String message) confirmModelChange,
  }) async {
    final gateway = _commandOwner(chat).gateway;
    if (!reasoningEffortLadder.contains(selection.reasoningEffort)) {
      throw ArgumentError('Unsupported reasoning effort');
    }
    final runtime = chat.runtime.runtimeId;
    void requireCurrent() => _requireIntelligenceChatCurrent(chat, runtime);

    await gateway.requireProfile();
    requireCurrent();
    if (selection.useProfileDefault) {
      final result = await gateway.mutateSession(runtime, 'model', {
        'model': 'reset',
      });
      requireCurrent();
      if (result['status'] == 'deferred') {
        final model = result['model'];
        if (model is! String || model.isEmpty) {
          throw const FormatException('Missing deferred profile model');
        }
        chat._pendingIntelligenceConfirmation = null;
        chat._pendingIntelligence = ChatIntelligenceSelection(
          choice: ModelChoice(provider: '', model: model),
          reasoningEffort: chat.reasoningEffort ?? selection.reasoningEffort,
          fastMode: chat.fastMode ?? selection.fastMode,
          useProfileDefault: true,
        );
      } else {
        // Read the resolved session policy; never paint the literal reset token
        // or assume the profile catalog is still current.
        final observed = await gateway.resume(runtime);
        requireCurrent();
        chat._pendingIntelligenceConfirmation = null;
        chat._pendingIntelligence = null;
        _hydrateIntelligence(chat, observed);
      }
      chat._intelligenceRevision++;
      chat._intelligenceRuntime = runtime;
      return true;
    }
    final pending = chat.pendingIntelligence;
    final pendingNeedsDispatch =
        pending != null &&
        (chat._pendingIntelligenceConfirmation != null ||
            !chat.runtime.blocksTurnAdmission);
    final routeChanged =
        (pending?.choice.model ?? chat.model) != selection.choice.model ||
        (pending?.choice.provider ?? chat.provider) !=
            selection.choice.provider ||
        (pendingNeedsDispatch &&
            (chat.model != selection.choice.model ||
                chat.provider != selection.choice.provider));
    final targetControls =
        gateway.modelCatalog.snapshot
            ?.choice(selection.choice.provider, selection.choice.model)
            ?.controls ??
        selection.choice.controls;
    final normalizedSelectionEffort = targetControls != null
        ? targetControls.normalizeEffortForModel(selection.reasoningEffort)
        : ModelControls.normalizeEffort(selection.reasoningEffort);
    final clearedPersistentOnSwitch =
        routeChanged &&
        selection.reasoningEffort.trim().toLowerCase() == 'persistent' &&
        normalizedSelectionEffort == null;
    final effectiveEffort = normalizedSelectionEffort;
    final changedEffort =
        !clearedPersistentOnSwitch &&
        ((pending?.reasoningEffort ?? chat.reasoningEffort) !=
                selection.reasoningEffort ||
            (pendingNeedsDispatch &&
                chat.reasoningEffort != selection.reasoningEffort));
    final acceptsEffort =
        effectiveEffort != null &&
        (targetControls?.reasoningChoices.contains(effectiveEffort) ?? true);
    if (changedEffort && !routeChanged && !acceptsEffort) {
      throw StateError(
        'Choose one of the reasoning levels available for this model.',
      );
    }
    if (changedEffort &&
        routeChanged &&
        selection.effortExplicitlyEdited &&
        !acceptsEffort) {
      throw StateError(
        'Choose one of the reasoning levels available for this model.',
      );
    }
    var modelChangeAccepted = false;
    if (routeChanged || changedEffort) {
      final operation = routeChanged ? 'model' : 'reasoning';
      // When switching models without explicitly changing effort, omit
      // `reasoning` so Hermes applies the target model's `configured_effort`
      // (`agent.reasoning_overrides`) instead of overwriting it with the
      // previous chat effort.
      final sendReasoningOnSwitch =
          acceptsEffort && selection.effortExplicitlyEdited;
      final payload = <String, dynamic>{
        if (routeChanged) ...{
          'model': selection.choice.model,
          'provider': selection.choice.provider,
          if (sendReasoningOnSwitch) 'reasoning': effectiveEffort,
        } else
          'effort': effectiveEffort,
      };
      var result = await gateway.mutateSession(runtime, operation, payload);
      requireCurrent();
      if (result['status'] == 'confirmation_required') {
        final token = result['confirm'];
        if (token is! String || token.isEmpty) {
          throw const FormatException('Missing model confirmation');
        }
        final message = result['confirm_message']?.toString().trim() ?? '';
        if (!await confirmModelChange(
          message.isEmpty
              ? 'Hermes requires confirmation before using this model.'
              : message,
        )) {
          return false;
        }
        requireCurrent();
        result = await gateway.mutateSession(runtime, operation, {
          ...payload,
          'confirm': token,
        });
        requireCurrent();
        if (result['status'] == 'confirmation_required') {
          throw StateError(
            'The model confirmation expired. Choose the model again.',
          );
        }
      }
      if (result['status'] == 'deferred') {
        chat._pendingIntelligenceConfirmation = null;
        chat._pendingIntelligence = clearedPersistentOnSwitch
            ? ChatIntelligenceSelection(
                choice: selection.choice,
                reasoningEffort: 'medium',
                fastMode: selection.fastMode,
                useProfileDefault: selection.useProfileDefault,
                effortExplicitlyEdited: false,
              )
            : selection;
      } else {
        chat._pendingIntelligenceConfirmation = null;
        chat._pendingIntelligence = null;
        _updateEffectiveRoute(
          chat,
          model: selection.choice.model,
          provider: selection.choice.provider,
        );
        final effort = result['effort'];
        if (effort is String && reasoningEffortLadder.contains(effort)) {
          chat._reasoningEffort = targetControls != null
              ? targetControls.normalizeEffortForModel(effort)
              : effort;
        } else if (clearedPersistentOnSwitch) {
          chat._reasoningEffort = null;
        } else if (!routeChanged && acceptsEffort) {
          chat._reasoningEffort = effectiveEffort;
        } else if (routeChanged && sendReasoningOnSwitch) {
          chat._reasoningEffort = effectiveEffort;
        } else if (routeChanged && targetControls?.configuredEffort != null) {
          chat._reasoningEffort = targetControls!.configuredEffort;
        } else if (targetControls != null) {
          chat._reasoningEffort = targetControls.normalizeEffortForModel(
            chat._reasoningEffort,
          );
        }
        // Publish route retirement before the separately awaited Fast write.
        _changed();
      }
      chat._intelligenceRevision++;
      modelChangeAccepted = true;
    }
    if (chat.fastMode != selection.fastMode) {
      final Map<String, dynamic> fast;
      try {
        fast = await gateway.call('config.set', {
          'session_id': runtime,
          'key': 'fast',
          'value': selection.fastMode.name,
        });
      } catch (error) {
        final refusal = SettingsWriteRejected.fromFailure(error);
        if (refusal != null) {
          throw StateError(
            '${modelChangeAccepted ? 'The model and reasoning choice was accepted. ' : ''}'
            'Fast mode was refused. ${refusal.message}',
          );
        }
        throw StateError('Fast mode could not be confirmed. Try again.');
      }
      requireCurrent();
      chat._fastMode = ChatFastMode.fromValue(fast['value']);
      if (chat.fastMode != selection.fastMode) {
        throw StateError(
          'Hermes did not confirm fast mode. The model choice was accepted.',
        );
      }
    }
    chat._intelligenceRuntime = runtime;
    return true;
  }

  void _requireIntelligenceChatCurrent(ProfileChat chat, String runtime) {
    _commandOwner(chat);
    if (_closed ||
        switching ||
        _current?.chat != chat ||
        chat.runtime.runtimeId != runtime ||
        chat.runtime.opening ||
        chat.runtime.reconnecting ||
        chat.runtime.commandRunning ||
        chat.runtime.changingAnswer) {
      throw StateError('Chat changed. Choose the model again.');
    }
  }

  Future<T> _runIntelligenceChange<T>(
    ProfileChat chat,
    Future<T> Function(String? previousModel, String? previousProvider) action,
  ) async {
    chat._intelligenceRevision++;
    chat._changingIntelligence = true;
    final previousModel = chat.model;
    final previousProvider = chat.provider;
    _changed();
    try {
      return await action(previousModel, previousProvider);
    } on JsonRpcError catch (error) {
      final refusal = SettingsWriteRejected.fromFailure(error);
      if (refusal != null) throw StateError(refusal.message);
      rethrow;
    } finally {
      _observeCanonicalPending(chat);
      chat._changingIntelligence = false;
      if (chat.model != previousModel || chat.provider != previousProvider) {
        unawaited(refreshContext(chat));
      }
      _changed();
    }
  }

  Future<bool> setIntelligence(
    ProfileChat chat,
    ChatIntelligenceSelection selection, {
    required Future<bool> Function(String message) confirmModelChange,
  }) async {
    _commandOwner(chat);
    if (_closed ||
        chat._replacingExpiredRuntime ||
        chat.runtime.opening ||
        chat.runtime.commandRunning ||
        chat.runtime.reconnecting ||
        chat.readOnlyReason != null ||
        chat.runtime.changingAnswer ||
        chat._changingIntelligence ||
        switching ||
        _current?.chat != chat) {
      throw StateError(
        'Wait for this chat to be ready before changing its model.',
      );
    }
    return _runIntelligenceChange<bool>(chat, (
      previousModel,
      previousProvider,
    ) async {
      final applied = await _writeIntelligence(
        chat,
        selection,
        confirmModelChange: confirmModelChange,
      );
      if (!applied) return false;
      if (!selection.useProfileDefault &&
          (selection.choice.model != previousModel ||
              selection.choice.provider != previousProvider) &&
          selection.choice.provider.trim().isNotEmpty &&
          selection.choice.model.trim().isNotEmpty) {
        unawaited(
          appPreferences.recordRecentModel(
            selection.choice.provider,
            selection.choice.model,
          ),
        );
      }
      return true;
    });
  }

  Future<void> confirmPendingIntelligence(
    ProfileChat chat,
    PendingIntelligenceConfirmation confirmation,
  ) async {
    final resource = _commandOwner(chat);
    final runtime = chat.runtime.runtimeId;
    if (_closed ||
        switching ||
        _current?.chat != chat ||
        chat._replacingExpiredRuntime ||
        chat.runtime.opening ||
        chat.runtime.commandRunning ||
        chat.runtime.reconnecting ||
        chat.readOnlyReason != null ||
        chat.runtime.changingAnswer ||
        chat._changingIntelligence ||
        chat._pendingIntelligenceConfirmation != confirmation ||
        confirmation.runtimeId != runtime) {
      throw StateError('Chat changed. Choose the model again.');
    }
    void requireCurrent() => _requireIntelligenceChatCurrent(chat, runtime);

    await _runIntelligenceChange<void>(chat, (
      previousModel,
      previousProvider,
    ) async {
      await resource.gateway.requireProfile();
      requireCurrent();
      final result = await resource.gateway.mutateSession(runtime, 'model', {
        ...confirmation.payload,
        'confirm': confirmation.token,
      });
      requireCurrent();
      if (result['status'] == 'confirmation_required') {
        final refreshed = _parsePendingIntelligenceConfirmation(
          chat,
          result,
          fallbackPayload: confirmation.payload,
        );
        if (refreshed != null) {
          chat._pendingIntelligenceConfirmation = refreshed;
        }
        throw StateError(
          'The model confirmation expired. Confirm again to switch.',
        );
      }
      if (result['status'] == 'deferred') {
        chat._pendingIntelligenceConfirmation = null;
        chat._pendingIntelligence ??= ChatIntelligenceSelection(
          choice: ModelChoice(
            provider: confirmation.targetProvider,
            model: confirmation.targetModel,
          ),
          reasoningEffort:
              confirmation.reasoningEffort ?? chat.reasoningEffort ?? 'medium',
          fastMode: chat.fastMode ?? ChatFastMode.normal,
        );
      } else {
        chat._pendingIntelligenceConfirmation = null;
        chat._pendingIntelligence = null;
        final rawModel = result['model']?.toString().trim();
        final appliedModel = rawModel != null && rawModel.isNotEmpty
            ? rawModel
            : confirmation.targetModel;
        final rawProvider = result['provider']?.toString().trim();
        final appliedProvider = rawProvider != null && rawProvider.isNotEmpty
            ? rawProvider
            : confirmation.targetProvider;
        _updateEffectiveRoute(
          chat,
          model: appliedModel,
          provider: appliedProvider,
        );
        final appliedControls = resource.gateway.modelCatalog.snapshot
            ?.choice(appliedProvider, appliedModel)
            ?.controls;
        final effort = result['effort'];
        if (effort is String && reasoningEffortLadder.contains(effort)) {
          chat._reasoningEffort = appliedControls != null
              ? appliedControls.normalizeEffortForModel(effort)
              : effort;
        } else if (confirmation.reasoningEffort != null &&
            reasoningEffortLadder.contains(confirmation.reasoningEffort)) {
          chat._reasoningEffort = appliedControls != null
              ? appliedControls.normalizeEffortForModel(
                  confirmation.reasoningEffort,
                )
              : confirmation.reasoningEffort;
        } else if (appliedControls != null) {
          chat._reasoningEffort = appliedControls.normalizeEffortForModel(
            chat._reasoningEffort,
          );
        }
        if (appliedProvider.isNotEmpty &&
            appliedModel.isNotEmpty &&
            (appliedModel != previousModel ||
                appliedProvider != previousProvider)) {
          unawaited(
            appPreferences.recordRecentModel(appliedProvider, appliedModel),
          );
        }
      }
      chat._intelligenceRevision++;
      chat._intelligenceRuntime = runtime;
    });
  }

  void dismissPendingIntelligenceConfirmation(
    ProfileChat chat,
    PendingIntelligenceConfirmation confirmation,
  ) {
    if (_closed || chat._pendingIntelligenceConfirmation != confirmation) {
      return;
    }
    chat._pendingIntelligenceConfirmation = null;
    chat._pendingIntelligence = null;
    if (confirmation.committedModel != null &&
        confirmation.committedModel!.isNotEmpty) {
      _updateEffectiveRoute(
        chat,
        model: confirmation.committedModel,
        provider: confirmation.committedProvider,
      );
    }
    chat._intelligenceRevision++;
    _changed();
  }

  SlashInput _composerInput(ProfileChat chat, String text) {
    final cached = _resources[chat.key.workspace]?._commandCatalog;
    return SlashInput.classify(
      text,
      cached?.runtimeId == chat.runtime.runtimeId ? cached?.value : null,
    );
  }

  bool isImmediateComposerCommand(ProfileChat chat, String text) =>
      _composerInput(chat, text).isImmediateCommand;

  Future<SlashCatalog> commandCatalog(ProfileChat chat) {
    final resource = _owned(chat);
    final runtime = chat.runtime.runtimeId;
    final cached = resource._commandCatalog;
    if (cached != null && cached.runtimeId == runtime) return cached.future;
    final generation = resource._commandCatalogGeneration;
    final read = _CommandCatalogRead(runtime);
    resource._commandCatalog = read;
    return read.future = (() async {
      try {
        final catalog = SlashCatalog.fromJson(
          await resource.gateway.call('commands.catalog', {
            'session_id': runtime,
          }),
        );
        if (_closed ||
            !identical(_resources[chat.key.workspace], resource) ||
            chat.runtime.runtimeId != runtime) {
          throw StateError('Chat reconnected while loading commands.');
        }
        if (resource._commandCatalogGeneration != generation ||
            !identical(resource._commandCatalog, read)) {
          return await commandCatalog(chat);
        }
        read.value = catalog;
        _composerChanges.notifyListeners();
        _changed();
        return catalog;
      } catch (_) {
        if (identical(resource._commandCatalog, read)) {
          resource._commandCatalog = null;
        }
        rethrow;
      }
    })();
  }

  /// Rescan Hermes first; a failed reload leaves Wing's confirmed catalog intact.
  Future<void> refreshCommandCatalog(ProfileChat chat) async {
    final resource = _owned(chat);
    final runtimeId = chat.runtime.runtimeId;
    void requireCaptured() {
      if (_closed ||
          !identical(_owned(chat), resource) ||
          chat.runtime.runtimeId != runtimeId) {
        throw StateError('The command refresh owner is no longer current');
      }
    }

    requireCaptured();
    final result = await resource.gateway.call('skills.reload', {
      'session_id': runtimeId,
    });
    requireCaptured();
    if (result['output'] is! String || result['result'] is! Map) {
      throw const FormatException('Invalid skills reload response');
    }
    resource._commandCatalogGeneration++;
    resource._commandCatalog = null;
    await commandCatalog(chat);
    requireCaptured();
  }

  Future<SlashCompletion> completeCommand(ProfileChat chat, String text) async {
    final resource = _owned(chat);
    final runtimeId = chat.runtime.runtimeId;
    void requireCaptured() {
      if (_closed ||
          !identical(_owned(chat), resource) ||
          chat.runtime.runtimeId != runtimeId) {
        throw StateError('The command completion owner is no longer current');
      }
    }

    requireCaptured();
    if (SlashCompletion.usesCatalog(text)) {
      final catalog = await commandCatalog(chat);
      requireCaptured();
      return SlashCompletion.fromCatalog(text, catalog);
    }
    final result = await resource.gateway.completeSlash(
      sessionId: runtimeId,
      text: text,
    );
    requireCaptured();
    return SlashCompletion.fromJson(text, result);
  }

  Future<String?> send(
    ProfileChat chat, {
    Future<bool> Function(String message)? confirmMcpReload,
  }) async {
    final resource = _commandOwner(chat);
    if (chat.attachmentBlocked ||
        chat._replacingExpiredRuntime ||
        chat.composer.observation.preparing ||
        chat.runtime.commandRunning ||
        chat._changingIntelligence ||
        switching) {
      return null;
    }
    final hasCitations = chat.composer.observation.citations.isNotEmpty;
    final input = _composerInput(chat, chat.composer.observation.text);
    final catalog = _resources[chat.key.workspace]?._commandCatalog;
    final hasCatalog =
        catalog?.runtimeId == chat.runtime.runtimeId && catalog?.value != null;
    if (!hasCitations &&
        (input.isImmediateCommand ||
            !hasCatalog &&
                input.invocation != null &&
                !chat.runtime.opening &&
                !chat.runtime.offline &&
                !resource._recovering)) {
      if (chat.runtime.opening ||
          chat.runtime.offline ||
          resource._recovering) {
        return null;
      }
      await _sendCommand(chat, confirmMcpReload: confirmMcpReload);
      final notification = chat._commandNotification;
      chat._commandNotification = null;
      return notification;
    }
    if (chat.composer.observation.text.trim().isEmpty &&
        !hasCitations &&
        chat.composer.observation.attachments.isEmpty) {
      return null;
    }
    await _enqueuePrompt(chat, chat.composer.observation.text, fromSend: true);
    return null;
  }

  Future<void> _sendCommand(
    ProfileChat chat, {
    required Future<bool> Function(String message)? confirmMcpReload,
  }) async {
    if (chat.runtime.changingAnswer) return;
    final invocation = SlashInvocation.parse(chat.composer.observation.text);
    if (invocation == null) {
      chat._runtime.reportCommandError(
        'Choose a command or enter its name after /.',
      );
      _changed();
      return;
    }
    final resource = _commandOwner(chat);
    final original = chat.composer.observation.text;
    final draftRevision = chat.composer.observation.revision;
    final draftTextRevision = chat.composer.observation.textRevision;
    final commandRuntime = chat.runtime.runtimeId;
    chat._commandNotification = null;
    chat._runtime.beginCommand();
    _changed();
    try {
      await chat.composer.saveWork();
      _commandOwner(chat);
      await resource.gateway.requireProfile();
      final catalog = await commandCatalog(chat);
      _commandOwner(chat);
      final input = SlashInput.classify(original, catalog);
      if (!input.isImmediateCommand) {
        chat._runtime.finishCommand();
        await _enqueuePrompt(
          chat,
          original,
          fromSend: true,
          draftRevision: draftRevision,
        );
        return;
      }
      final retired = catalog.retiredNotice(invocation.name);
      if (retired != null) {
        chat.reading.appendCommandNotice(
          retired,
          command: '/${invocation.name}',
        );
        await chat.composer.finishCommand(draftRevision);
        return;
      }
      var name = catalog.resolve(invocation.name);
      var argument = invocation.argument;
      final visited = <String>{};
      while (true) {
        if (!visited.add(name) || visited.length > 16) {
          throw StateError('Command alias cycle');
        }
        if (name == 'compress' || name == 'compact') {
          final unavailable = catalog.unavailable(name);
          if (unavailable != null) throw StateError(unavailable);
          await _compressCommand(chat, resource, commandRuntime, argument);
          await chat.composer.finishCommand(draftRevision);
          break;
        }
        if (name == 'reload') {
          final parts = argument.toLowerCase().split(RegExp(r'\s+'));
          if (parts.first == 'mcp') {
            if (parts.length > 1) {
              throw StateError('Enter /reload mcp and confirm in the dialog.');
            }
            if (await _reloadChatMcp(
              chat,
              resource,
              commandRuntime,
              confirm: confirmMcpReload,
            )) {
              await chat.composer.finishCommand(draftRevision);
            }
            break;
          }
        }
        // Session navigation belongs to the phone; slash workers own a different
        // CLI session and must never create, rename or select it on our behalf.
        if (await _localCommand(chat, name, argument)) {
          await chat.composer.finishCommand(
            draftRevision,
            textRevision: draftTextRevision,
          );
          break;
        }
        final unavailable = catalog.unavailable(name);
        if (unavailable != null) throw StateError(unavailable);
        if (chat.runtime.blocksTurnAdmission &&
            !chat._runtime.canContinueCommandPrompt) {
          throw StateError(
            'Wait for the current turn or stop it before running /$name.',
          );
        }
        const slashExecAttachmentCommands = {'review', 'refine'};
        final wantsSlashAttachments =
            slashExecAttachmentCommands.contains(name) &&
            chat.composer.observation.attachments.isNotEmpty;
        ComposerSubmission? slashAttachmentTicket =
            await _beginOptionalStagedAttachments(
              chat,
              prompt: original,
              capture: wantsSlashAttachments,
            );
        ComposerDelivery? slashAttachmentSettlement;
        var slashDispatched = false;
        var slashConsumedMediaKeys = const <String>[];
        final runtimeId = chat.runtime.runtimeId;
        Map<String, dynamic> result;
        try {
          List<Map<String, dynamic>>? slashMediaAttachments;
          String? slashCommandArgument;
          if (slashAttachmentTicket != null) {
            final partitioned = await _uploadAndPartitionAttachments(
              resource,
              chat,
              slashAttachmentTicket,
              runtime: runtimeId,
            );
            // Pass `attachments` even when empty (plain `@file:` refs only) so
            // stock Hermes validates attachment capability for the command.
            slashMediaAttachments = partitioned.mediaAttachments;
            slashConsumedMediaKeys = partitioned.consumedMediaKeys;
            slashCommandArgument = [
              argument,
              ...partitioned.plainFileRefs,
            ].where((v) => v.isNotEmpty).join('\n');
            if (!identical(_commandOwner(chat), resource) ||
                chat.runtime.runtimeId != runtimeId) {
              throw StateError(
                'Chat changed. The command result was not applied.',
              );
            }
          }
          chat._runtime.beginCommandDispatch();
          try {
            slashDispatched = true;
            result = await resource.gateway.dispatchCommand(
              sessionId: runtimeId,
              name: name,
              argument: argument,
              attachments: slashMediaAttachments,
              slashCommandArgument: slashCommandArgument,
              canDispatch: () {
                try {
                  return identical(_commandOwner(chat), resource) &&
                      chat.runtime.runtimeId == runtimeId;
                } on StateError {
                  return false;
                }
              },
            );
          } finally {
            chat._runtime.finishCommandDispatch();
          }
          final type = result['type'];
          if (type == 'alias') {
            if (slashAttachmentTicket != null) {
              final ticketToSettle = slashAttachmentTicket;
              slashAttachmentTicket = null;
              await chat.composer.settle(
                ticketToSettle,
                ComposerDelivery.definitelyUnsent,
              );
            }
            final target = result['target'] as String? ?? '';
            final alias = SlashInvocation.parse(
              '${target.startsWith('/') ? '' : '/'}$target',
            );
            if (alias == null) {
              throw const FormatException('Invalid command alias');
            }
            name = catalog.resolve(alias.name);
            argument = [
              alias.argument,
              argument,
            ].where((s) => s.isNotEmpty).join(' ');
            continue;
          }
          for (final key in ['notice', 'warning', 'output']) {
            final line = result[key];
            if (line is String && line.isNotEmpty) {
              chat.reading.appendCommandNotice(line, command: '/$name');
            }
          }
          if (type == 'skill' || type == 'send' || type == 'prefill') {
            if (slashAttachmentTicket != null) {
              final ticketToSettle = slashAttachmentTicket;
              slashAttachmentTicket = null;
              await chat.composer.settle(
                ticketToSettle,
                ComposerDelivery.definitelyUnsent,
              );
            }
            var message = result['message'];
            if (message is! String || message.isEmpty) {
              throw const FormatException('Command returned an empty prompt');
            }
            if (type == 'prefill') {
              await chat.composer.finishCommand(
                draftRevision,
                prefill: message,
              );
              // /undo changes server history. Read through the runtime owner.
              await refreshHistory(chat);
            } else {
              if (type == 'skill') {
                final extraSkills = await _expandInlineSkills(
                  chat,
                  original,
                  excluding: {'/$name'},
                );
                if (extraSkills != null) message = '$message\n\n$extraSkills';
              }
              await _sendPrompt(
                chat,
                prompt: message,
                display: result['display'] as String? ?? original,
                commandPrompt: chat._runtime.captureCommandPrompt(),
                goalResume: result['goal_resume'],
              );
            }
          } else if ((type == null || type == 'exec' || type == 'plugin') &&
              result['output'] is String) {
            if (slashAttachmentTicket != null) {
              final ticketToSettle = slashAttachmentTicket;
              slashAttachmentTicket = null;
              final attachmentsUsed = result['attachments_used'] == true;
              if (attachmentsUsed) {
                for (final key in slashConsumedMediaKeys) {
                  chat._stagedMediaByRef.remove(key);
                }
                await chat.composer.settle(
                  ticketToSettle,
                  ComposerDelivery.accepted,
                );
              } else {
                await chat.composer.settle(
                  ticketToSettle,
                  ComposerDelivery.definitelyUnsent,
                );
              }
            }
            if (chat.composer.observation.attachments.isNotEmpty) {
              chat.reading.appendCommandNotice(
                'Attachments remain in the composer for your next message.',
              );
            }
            await chat.composer.finishCommand(
              draftRevision,
              textRevision: draftTextRevision,
            );
            try {
              await refreshHistory(chat);
              await _refreshSessions(resource);
            } catch (_) {
              chat.reading.appendCommandNotice(
                'Command finished. Refresh to reload history.',
              );
            }
          } else {
            throw FormatException('Unsupported command response: $type');
          }
        } catch (error) {
          slashAttachmentSettlement ??= _failedAttachmentSettlement(
            dispatched: slashDispatched,
            error: error,
          );
          rethrow;
        } finally {
          if (slashAttachmentTicket != null) {
            await chat.composer.settle(
              slashAttachmentTicket,
              slashAttachmentSettlement ?? ComposerDelivery.definitelyUnsent,
            );
          }
        }
        break;
      }
    } catch (e) {
      final uncertain = switch (e) {
        TimeoutException() => true,
        JsonRpcError(reason: 'request_timeout' || 'connection_closed') => true,
        JsonRpcError(
          method: 'slash.exec',
          code: 5030,
          message: 'slash worker timed out',
        ) =>
          true,
        _ => false,
      };
      chat._runtime.reportCommandError(
        uncertain
            ? 'Command status is uncertain. It was not retried. Check the session before running it again.'
            : _formatCommandError(e),
      );
    } finally {
      chat._runtime.finishCommand();
      await chat.composer.saveWork();
      _changed();
    }
  }

  String _formatCommandError(Object error) {
    if (error is FormatException) return error.message.toString();
    if (error is StateError) return error.message.toString();
    if (error is JsonRpcError) {
      if (error.method == 'session.mutate') {
        switch (error.reason) {
          case 'revision_conflict':
          case 'stale_generation':
            return 'This chat changed while running the command. Try again.';
          case 'session_busy':
            return 'Wait for this chat to finish before running this command.';
          case 'session_read_only':
          case 'session_superseded':
            return 'This conversation is read-only. Start a new chat to continue.';
          case 'permission_denied':
            return 'Hermes denied permission to run this command.';
        }
      }
      final message = error.message.trim();
      return message.isNotEmpty ? message : 'Command failed.';
    }
    return error.toString();
  }

  Future<bool> _reloadChatMcp(
    ProfileChat chat,
    ProfileWorkspaceData resource,
    String runtime, {
    required Future<bool> Function(String message)? confirm,
  }) async {
    bool canDispatch() =>
        !_closed &&
        !switching &&
        identical(current, resource) &&
        identical(resource.chat, chat) &&
        chat.runtime.runtimeId == runtime &&
        chat.readOnlyReason == null &&
        identical(_commandOwner(chat), resource);

    Future<Map<String, dynamic>> request({required bool confirmed}) async {
      try {
        return await resource.gateway.reloadMcp(
          sessionId: runtime,
          confirm: confirmed,
          canDispatch: canDispatch,
          onDispatched: chat._runtime.beginCommandDispatch,
        );
      } finally {
        chat._runtime.finishCommandDispatch();
      }
    }

    String messageOf(Map<String, dynamic> result) {
      final message = result['message'];
      if (message is! String || message.trim().isEmpty) {
        throw const FormatException(
          'Hermes did not report the MCP reload result.',
        );
      }
      return message;
    }

    var result = await request(confirmed: false);
    if (!canDispatch()) return false;
    if (result['status'] == 'confirm_required') {
      if (confirm == null) {
        throw StateError('Open the chat to confirm the MCP reload.');
      }
      if (!await confirm(messageOf(result)) || !canDispatch()) return false;
      result = await request(confirmed: true);
      if (!canDispatch()) return false;
    }
    if (result['status'] != 'reloaded') {
      throw const FormatException('Hermes did not confirm the MCP reload.');
    }
    chat.reading.appendCommandNotice(messageOf(result), command: '/reload mcp');
    return true;
  }

  /// Canonical compression owns its parser and history mutation. The ordinary
  /// command lifetime owns pending feedback, draft revision and uncertain errors.
  Future<void> _compressCommand(
    ProfileChat chat,
    ProfileWorkspaceData resource,
    String runtime,
    String argument,
  ) async {
    void requireCaptured() {
      if (!identical(_commandOwner(chat), resource) ||
          !identical(current, resource) ||
          !identical(resource.chat, chat) ||
          switching ||
          chat.runtime.runtimeId != runtime) {
        throw StateError(
          'Chat changed. Check its compression result before running the command again.',
        );
      }
    }

    requireCaptured();
    await resource.gateway.connect();
    requireCaptured();
    if (chat.readOnlyReason != null ||
        !chat._runtime.canContinueCommandPrompt) {
      throw StateError(
        'Wait for this chat to be writable and idle before compressing.',
      );
    }
    chat._runtime.beginCommandDispatch();
    final Map<String, dynamic> result;
    try {
      final before = resource.gateway.canonical.session(runtime);
      Map<String, dynamic> attempted;
      try {
        attempted = await resource.gateway.mutateSession(runtime, 'compress', {
          'focus': argument,
        });
      } on JsonRpcError catch (error) {
        final fenceRefusal =
            error.method == 'session.mutate' &&
            (error.reason == 'revision_conflict' ||
                error.reason == 'stale_generation');
        if (!fenceRefusal) rethrow;
        requireCaptured();
        if (chat.readOnlyReason != null ||
            !chat._runtime.canContinueCommandPrompt) {
          rethrow;
        }
        final after = resource.gateway.canonical.session(runtime);
        final advanced =
            before != null &&
            after != null &&
            (after.revision > before.revision ||
                after.generation > before.generation);
        if (!advanced) rethrow;
        attempted = await resource.gateway.mutateSession(runtime, 'compress', {
          'focus': argument,
        });
      }
      result = attempted;
    } finally {
      chat._runtime.finishCommandDispatch();
    }
    requireCaptured();
    if (result['session_id'] != runtime || result['operation'] != 'compress') {
      throw const FormatException(
        'Hermes did not confirm this compression request.',
      );
    }
    final status = result['status'];
    final List<String> lines;
    if (status == 'preview') {
      final report = result['lines'];
      if (report is! List ||
          report.isEmpty ||
          report.any((line) => line is! String)) {
        throw const FormatException(
          'Hermes returned an invalid compression preview.',
        );
      }
      lines = report.cast<String>();
    } else {
      final summary = result['summary'];
      if ((status != null && status != 'noop') ||
          summary is! Map ||
          summary['headline'] is! String ||
          (summary['headline'] as String).trim().isEmpty ||
          (status != 'noop' &&
              (result['revision'] is! int ||
                  result['execution_generation'] is! int))) {
        throw const FormatException(
          'Hermes did not return a confirmed compression result.',
        );
      }
      lines = [
        summary['headline'] as String,
        for (final key in ['token_line', 'note'])
          if (summary[key] case final String line when line.isNotEmpty) line,
      ];
    }
    if (status == 'preview' || status == 'noop') {
      chat.reading.appendCommandNotice(lines.join('\n'), command: '/compress');
      return;
    }
    _invalidateContextDetails(chat);
    var refreshFailed = false;
    try {
      await _refreshHistory(chat, propagateFailure: true, awaitContext: true);
      requireCaptured();
    } catch (_) {
      requireCaptured();
      refreshFailed = true;
    }
    // Compression can replace every saved row ID. Publish its receipt after
    // readback so retaining old local notices cannot move this result to the top.
    chat.reading.appendCommandNotice(lines.join('\n'), command: '/compress');
    if (refreshFailed) {
      chat.reading.appendCommandNotice(
        'Compression finished. Refresh to reload history and context.',
      );
    }
  }

  Future<bool> _localCommand(
    ProfileChat chat,
    String name,
    String argument,
  ) async {
    final resource = _commandOwner(chat);
    switch (name) {
      case 'new':
      case 'reset':
        if (_current != resource || _current?.chat != chat || switching) {
          throw StateError('Return to this chat to create a session.');
        }
        await createChat(
          canDispatch: () =>
              !_closed &&
              !switching &&
              identical(current, resource) &&
              identical(resource.chat, chat),
        );
      case 'profile':
        if (argument.isEmpty) {
          chat.reading.appendCommandNotice(
            'Profile: ${resource.scope.profileName}',
          );
        } else if (_current == resource &&
            _current?.chat == chat &&
            !switching) {
          if (!await switchProfile(argument)) {
            throw StateError(error ?? 'Profile switch failed');
          }
        } else {
          throw StateError('Return to this chat to switch profiles.');
        }
      case 'resume':
        if (_current != resource || _current?.chat != chat || switching) {
          throw StateError('Return to this chat to select a session.');
        }
        if (argument.isEmpty) {
          showList();
        } else {
          final matches = resource._sessions
              .where((s) => s['id'] == argument || s['title'] == argument)
              .toList();
          if (matches.length != 1) {
            throw StateError(
              'Choose a session from Chats, or use its exact ID or title.',
            );
          }
          await openSession(
            ProfileSessionKey(resource.scope, matches.single['id'] as String),
          );
        }
      case 'title':
        if (argument.isEmpty) {
          chat.reading.appendCommandNotice(chat._title);
          break;
        }
        _commandOwner(chat);
        final result = await resource.gateway.mutateSession(
          chat.runtime.runtimeId,
          'rename',
          {'title': argument},
        );
        chat._title = result['title'] as String? ?? argument;
        chat.reading.appendCommandNotice('Session title: ${chat.title}');
      case 'branch':
      case 'fork':
        final index = chat.reading.messages.lastIndexWhere(
          (m) =>
              m['role'] == 'assistant' &&
              isBranchMessage(m) &&
              answerMessageId(m) != null,
        );
        if (index < 0) {
          throw StateError('Send a message before branching this chat.');
        }
        final child = await branchAnswer(chat, index);
        if (child == null) throw StateError('Could not branch this chat.');
        if (argument.isNotEmpty) {
          _commandOwner(chat);
          final result = await resource.gateway.mutateSession(
            child.runtime.runtimeId,
            'rename',
            {'title': argument},
          );
          child._title = result['title'] as String? ?? argument;
        }
      case 'save':
        _commandOwner(chat);
        final result = await resource.gateway.call('session.save', {
          'session_id': chat.runtime.runtimeId,
        });
        final file = result['file'];
        if (file is! String || file.isEmpty) {
          throw const FormatException(
            'The server did not return the saved file path.',
          );
        }
        chat.reading.appendCommandNotice('Saved on the Hermes host: $file');
      case 'status':
        _commandOwner(chat);
        final result = await resource.gateway.call('slash.exec', {
          'session_id': chat.runtime.runtimeId,
          'command': argument.isEmpty ? '/status' : '/status $argument',
        });
        if (result['type'] != 'exec' || result['output'] is! String) {
          throw const FormatException(
            'Hermes did not return the session status.',
          );
        }
        chat.reading.appendCommandNotice(result['output'] as String);
      case 'yolo':
        if (argument.isNotEmpty) throw StateError('Usage: /yolo');
        if (chat._yolo == null) {
          final read = _captureResume(resource, chat);
          _commandOwner(chat);
          final response = await resource.gateway.resume(chat._key.sessionId);
          if (!read.owned()) {
            throw StateError('Chat changed while reconnecting.');
          }
          if (read.current()) _hydrate(chat, response);
        }
        final currentValue = chat._yolo;
        if (currentValue == null) {
          throw const FormatException(
            'The server did not report this session\'s YOLO state. '
            'Reconnect and try again.',
          );
        }
        final runtime = chat.runtime.runtimeId;
        _commandOwner(chat);
        final result = await resource.gateway.call('config.set', {
          'session_id': runtime,
          'key': 'yolo',
          'value': currentValue ? '0' : '1',
        });
        if (chat.runtime.runtimeId != runtime) {
          throw StateError('Chat reconnected. Check YOLO before trying again.');
        }
        final effectiveValue = result['value']?.toString();
        if (effectiveValue != '0' && effectiveValue != '1') {
          throw const FormatException(
            'The server did not confirm this session\'s YOLO state.',
          );
        }
        chat._yolo = effectiveValue == '1';
        final feedback = chat._yolo!
            ? 'YOLO enabled for this session.'
            : 'YOLO disabled for this session.';
        if (chat._replaceableUnsubmittedRuntime &&
            chat.reading.messages.isEmpty &&
            !chat.runtime.blocksTurnAdmission) {
          chat._commandNotification = feedback;
        } else {
          chat.reading.appendCommandNotice(feedback);
        }
      case 'history':
        await refreshHistory(chat);
        chat.reading.appendCommandNotice('Conversation history refreshed.');
      case 'bg':
        if (argument.isEmpty) throw StateError('Usage: /$name <message>');
        await _startTaskDelivery(
          chat,
          resource,
          kind: SideQuestionDeliveryKind.backgroundTask,
          method: 'prompt.background',
          prompt: argument,
        );
        chat.reading.appendCommandNotice('Started /$name on the Hermes host.');
      case 'btw':
        if (argument.isEmpty) throw StateError('Usage: /btw <message>');
        await _startTaskDelivery(
          chat,
          resource,
          kind: SideQuestionDeliveryKind.sideQuestion,
          method: 'prompt.btw',
          prompt: argument,
        );
        chat.reading.appendCommandNotice('Started /btw on the Hermes host.');
      case 'stop':
        final runtime = chat.runtime.runtimeId;
        await stop(chat);
        chat.reading.appendCommandNotice('Interrupt requested.');
        // Stop only processes confirmed for this session.
        if (chat.runtime.runtimeId != runtime ||
            !await _refreshProcesses(chat, requireCurrentRead: true) ||
            !_processOwnerIsCurrent(resource, chat, runtime)) {
          throw StateError(
            'Background processes could not be confirmed. Refresh before trying again.',
          );
        }
        final running = chat._processes.where((p) => p.isRunning).toList();
        var stopped = 0;
        for (final process in running) {
          if (chat.runtime.runtimeId != runtime ||
              !await stopProcess(
                chat,
                process.id,
                canDispatch: () =>
                    _processOwnerIsCurrent(resource, chat, runtime),
              )) {
            throw StateError(
              'Background process stop could not be confirmed. Refresh before trying again.',
            );
          }
          stopped++;
        }
        chat.reading.appendCommandNotice(
          'Background processes stopped: $stopped',
        );
      case 'skills':
        if (argument.isNotEmpty && argument != 'list') return false;
        final catalog = await commandCatalog(chat);
        chat.reading.appendCommandNotice(
          catalog.commands
              .where((c) => c.category.toLowerCase().contains('skill'))
              .map((c) => '${c.text}  ${c.description}')
              .join('\n'),
        );
        if (catalog.warning.isNotEmpty) {
          chat.reading.appendCommandNotice(catalog.warning);
        }
      case 'help':
        final catalog = await commandCatalog(chat);
        chat.reading.appendCommandNotice(
          catalog.commands.map((c) => '${c.text}  ${c.description}').join('\n'),
        );
        if (catalog.warning.isNotEmpty) {
          chat.reading.appendCommandNotice(catalog.warning);
        }
      case 'steer':
        if (argument.isEmpty && chat.composer.observation.attachments.isEmpty) {
          throw StateError('Usage: /steer <message>');
        }
        if (!await steer(chat, argument)) {
          throw StateError('Hermes rejected the steering message.');
        }
      default:
        return false;
    }
    return true;
  }

  static bool _isMediaMethodUnsupported(JsonRpcError error) {
    if (error.code == -32601 || error.reason == 'method_not_found') {
      return true;
    }
    final lower = error.message.toLowerCase();
    return lower.contains('unknown method') ||
        lower.contains('method not found') ||
        lower.contains('not supported');
  }

  Future<AttachmentUploadReceipt> _uploadDraftAttachment(
    ProfileWorkspaceData resource,
    ProfileChat chat, {
    required String runtime,
    required ComposerUpload file,
    bool Function()? canContinue,
  }) async {
    _commandOwner(chat);
    if (canContinue != null && !canContinue()) {
      throw StateError('The command continuation has changed.');
    }
    if (chat.runtime.runtimeId != runtime) {
      throw StateError('Chat reconnected while uploading.');
    }

    Never throwUploadError(JsonRpcError error) {
      if (error.reason == 'request_timeout') {
        throw AttachmentDraftException(
          'Uploading ${file.name} timed out. Check your connection and try again.',
        );
      }
      if (error.reason == 'connection_closed') {
        throw AttachmentDraftException(
          'Connection interrupted while uploading ${file.name}. Reconnect and try again.',
        );
      }
      throw error;
    }

    final comma = file.dataUrl.indexOf(',');
    final base64Body = comma >= 0
        ? file.dataUrl.substring(comma + 1)
        : file.dataUrl;

    if (file.isImage) {
      final Map<String, dynamic> result;
      try {
        result = await resource.gateway.call('image.attach_bytes', {
          'session_id': runtime,
          'filename': file.name,
          'content_base64': base64Body,
        });
      } on JsonRpcError catch (error) {
        throwUploadError(error);
      }
      chat._replaceableUnsubmittedRuntime = false;
      final path = result['path'];
      if (result['attached'] != true || path is! String || path.isEmpty) {
        throw AttachmentDraftException(
          result['message'] as String? ?? 'Could not attach ${file.name}.',
        );
      }
      return ImageAttachmentReceipt(path: path, sessionId: runtime);
    }

    if (isSupportedAttachmentMediaName(file.name)) {
      final estimatedBytes = (base64Body.length * 3) ~/ 4;
      if (estimatedBytes <= maxChatMediaUploadBytes) {
        try {
          Map<String, dynamic> mediaResult;
          if (estimatedBytes <= maxInlineMediaAttachBytes) {
            mediaResult = await resource.gateway.attachMediaBytes(
              sessionId: runtime,
              contentBase64: base64Body,
              filename: file.name,
            );
          } else {
            try {
              final uploaded = await resource.gateway.uploadChatMedia(
                dataUrl: file.dataUrl,
                filename: file.name,
              );
              final uploadedPath = uploaded['path'];
              if (uploaded['ok'] == false ||
                  uploadedPath is! String ||
                  uploadedPath.trim().isEmpty) {
                throw AttachmentDraftException(
                  'Could not stage ${file.name} on the Hermes host.',
                );
              }
              final path = uploadedPath.trim();
              final rawMime = uploaded['mime_type'] ?? uploaded['mime'];
              final mime = rawMime is String && rawMime.trim().isNotEmpty
                  ? rawMime.trim()
                  : inferAttachmentMediaType(file.name);
              chat._replaceableUnsubmittedRuntime = false;
              chat._stagedMediaByRef[path] = (path: path, mime: mime);
              return FileAttachmentReceipt(path);
            } on StateError {
              // Dashboard HTTP writes unavailable (e.g. unit fixtures): fall
              // back to inline media.attach_bytes directly.
              mediaResult = await resource.gateway.attachMediaBytes(
                sessionId: runtime,
                contentBase64: base64Body,
                filename: file.name,
              );
            } on DashboardHttpException catch (error) {
              if (error.statusCode != 404 && error.statusCode != 405) rethrow;
              mediaResult = await resource.gateway.attachMediaBytes(
                sessionId: runtime,
                contentBase64: base64Body,
                filename: file.name,
              );
            }
          }
          chat._replaceableUnsubmittedRuntime = false;
          final path = mediaResult['path'];
          if (mediaResult['attached'] != true ||
              path is! String ||
              path.isEmpty) {
            throw AttachmentDraftException(
              mediaResult['message'] as String? ??
                  'Could not attach ${file.name}.',
            );
          }
          final rawMime = mediaResult['mime'];
          final mime = rawMime is String && rawMime.trim().isNotEmpty
              ? rawMime.trim()
              : inferAttachmentMediaType(file.name);
          chat._stagedMediaByRef[path] = (path: path, mime: mime);
          return FileAttachmentReceipt(path);
        } on JsonRpcError catch (error) {
          if (!_isMediaMethodUnsupported(error)) {
            throwUploadError(error);
          }
          // Pre-v1.1.0 servers without media.attach* fall through to file.attach.
        }
      }
    }

    final Map<String, dynamic> result;
    try {
      result = await resource.gateway.call('file.attach', {
        'session_id': runtime,
        'name': file.name,
        'data_url': file.dataUrl,
      });
    } on JsonRpcError catch (error) {
      throwUploadError(error);
    }
    chat._replaceableUnsubmittedRuntime = false;
    final ref = result['ref_text'];
    if (result['attached'] != true || ref is! String || ref.isEmpty) {
      throw const FormatException('Missing attachment reference');
    }
    return FileAttachmentReceipt(ref);
  }

  Future<ComposerSubmission?> _beginOptionalStagedAttachments(
    ProfileChat chat, {
    required String prompt,
    required bool capture,
  }) async {
    if (!capture || chat.composer.observation.attachments.isEmpty) {
      return null;
    }
    return chat.composer.beginSubmission(
      prompt: prompt,
      preserveComposer: true,
      captureAttachments: true,
      durableOutbox: false,
    );
  }

  Future<
    ({
      List<String> plainFileRefs,
      List<Map<String, dynamic>> mediaAttachments,
      List<String> consumedMediaKeys,
    })
  >
  _uploadAndPartitionAttachments(
    ProfileWorkspaceData resource,
    ProfileChat chat,
    ComposerSubmission ticket, {
    required String runtime,
  }) async {
    final uploaded = await chat.composer.upload(
      ticket,
      runtimeId: runtime,
      upload: (file) => _uploadDraftAttachment(
        resource,
        chat,
        runtime: runtime,
        file: file,
      ),
    );
    return _partitionUploadedAttachments(
      chat,
      fileReferences: uploaded.fileReferences,
      images: uploaded.images,
    );
  }

  ComposerDelivery _failedAttachmentSettlement({
    required bool dispatched,
    required Object error,
  }) => dispatched && !_isExplicitGatewayRefusal(error)
      ? ComposerDelivery.uncertain
      : ComposerDelivery.definitelyUnsent;

  ({
    List<String> plainFileRefs,
    List<Map<String, dynamic>> mediaAttachments,
    List<String> consumedMediaKeys,
  })
  _partitionUploadedAttachments(
    ProfileChat chat, {
    required List<String> fileReferences,
    required List<({String path, String mime})> images,
  }) {
    final plainFileRefs = <String>[];
    final mediaAttachments = <Map<String, dynamic>>[
      for (final image in images) {'path': image.path, 'mime': image.mime},
    ];
    final consumedMediaKeys = <String>[];
    for (final ref in fileReferences) {
      final media = chat._stagedMediaByRef[ref];
      if (media != null) {
        mediaAttachments.add({'path': media.path, 'mime': media.mime});
        consumedMediaKeys.add(ref);
      } else {
        plainFileRefs.add(ref);
      }
    }
    return (
      plainFileRefs: plainFileRefs,
      mediaAttachments: mediaAttachments,
      consumedMediaKeys: consumedMediaKeys,
    );
  }

  static bool _isExplicitGatewayRefusal(Object error) =>
      error is JsonRpcError &&
      (const {
            'invalid_params',
            'permission_denied',
            'session_read_only',
            'session_superseded',
            'not_found',
            'profile_mismatch',
            'admission_conflict',
            'unsupported_control',
            'method_not_found',
          }.contains(error.reason) ||
          (error.code != null &&
              (error.code == -32602 ||
                  error.code == -32601 ||
                  (error.code! >= 4000 && error.code! < 5000))));

  Future<void> _startTaskDelivery(
    ProfileChat chat,
    ProfileWorkspaceData resource, {
    required SideQuestionDeliveryKind kind,
    required String method,
    required String prompt,
  }) async {
    chat._replaceableUnsubmittedRuntime = false;
    _commandOwner(chat);
    final runtime = chat.runtime.runtimeId;
    final attachmentTicket = await _beginOptionalStagedAttachments(
      chat,
      prompt: prompt,
      capture: true,
    );
    ComposerDelivery? settlement;
    var dispatched = false;
    var consumedMediaKeys = const <String>[];
    try {
      var plainFileRefs = const <String>[];
      var mediaAttachments = const <Map<String, dynamic>>[];
      if (attachmentTicket != null) {
        final partitioned = await _uploadAndPartitionAttachments(
          resource,
          chat,
          attachmentTicket,
          runtime: runtime,
        );
        plainFileRefs = partitioned.plainFileRefs;
        mediaAttachments = partitioned.mediaAttachments;
        consumedMediaKeys = partitioned.consumedMediaKeys;
      }
      final wireText = await _prepareReferences(
        chat,
        prompt,
        selected:
            attachmentTicket?.references ??
            chat.composer.observation.references,
      );
      final combinedText = [
        plainFileRefs.join('\n'),
        wireText,
      ].where((v) => v.isNotEmpty).join('\n\n');
      _commandOwner(chat);
      if (chat.runtime.runtimeId != runtime) {
        throw StateError('The conversation changed before sending.');
      }
      dispatched = true;
      final result = await resource.gateway.call(method, {
        'session_id': runtime,
        'text': combinedText,
        if (mediaAttachments.isNotEmpty) 'attachments': mediaAttachments,
      });
      final rawTaskId = result['task_id'];
      if (rawTaskId is! String || rawTaskId.trim().isEmpty) {
        final task = kind == SideQuestionDeliveryKind.sideQuestion
            ? 'side question'
            : 'background task';
        throw FormatException(
          'Hermes did not confirm the $task. '
          'Check whether it started before sending this draft again.',
        );
      }
      final taskId = rawTaskId.trim();
      for (final key in consumedMediaKeys) {
        chat._stagedMediaByRef.remove(key);
      }
      settlement = ComposerDelivery.accepted;
      final index = chat._sideQuestionDeliveries.indexWhere(
        (delivery) => delivery.kind == kind && delivery.taskId == taskId,
      );
      if (index < 0) {
        chat._sideQuestionDeliveries.add(
          SideQuestionDelivery(
            kind: kind,
            taskId: taskId,
            question: prompt,
            state: SideQuestionDeliveryState.pending,
          ),
        );
      } else {
        final delivery = chat._sideQuestionDeliveries[index];
        if (delivery.question.isEmpty &&
            delivery.state == SideQuestionDeliveryState.completed) {
          chat._sideQuestionDeliveries[index] = delivery.complete(
            result: delivery.result,
            question: prompt,
          );
        }
      }
    } catch (error) {
      settlement ??= _failedAttachmentSettlement(
        dispatched: dispatched,
        error: error,
      );
      rethrow;
    } finally {
      if (attachmentTicket != null) {
        await chat.composer.settle(
          attachmentTicket,
          settlement ?? ComposerDelivery.definitelyUnsent,
        );
      }
    }
  }

  void _completeTaskDelivery(
    ProfileChat chat,
    SideQuestionDeliveryKind kind,
    Map<String, dynamic> data, {
    bool skipBlankResult = false,
  }) {
    final response = data['text']?.toString().trim() ?? '';
    if (response.isEmpty && skipBlankResult) return;
    final result = response.isEmpty
        ? 'No response text was returned.'
        : response;
    final rawTaskId = data['task_id'];
    final taskId = rawTaskId is String && rawTaskId.trim().isNotEmpty
        ? rawTaskId.trim()
        : null;
    final questionWire = data['question']?.toString().trim() ?? '';
    final question =
        PreparedComposerMessage.parse(questionWire)?.message ?? questionWire;
    final index = taskId == null
        ? -1
        : chat._sideQuestionDeliveries.indexWhere(
            (delivery) => delivery.kind == kind && delivery.taskId == taskId,
          );
    if (index >= 0) {
      chat._sideQuestionDeliveries[index] = chat._sideQuestionDeliveries[index]
          .complete(result: result, question: question);
    } else {
      chat._sideQuestionDeliveries.add(
        SideQuestionDelivery(
          kind: kind,
          taskId: taskId,
          question: question,
          state: SideQuestionDeliveryState.completed,
          result: result,
        ),
      );
    }
    _notify(
      chat,
      ChatNotificationContent.reply(response),
      focus: taskId == null
          ? null
          : NotificationFocus(
              kind == SideQuestionDeliveryKind.backgroundTask
                  ? 'background'
                  : 'side',
              taskId,
            ),
      eventId: _notificationEventId(data),
    );
  }

  Future<bool> _sendPrompt(
    ProfileChat chat, {
    String? prompt,
    String? display,
    bool preserveComposer = false,
    ComposerQueueId? queuedPrompt,
    execution.ChatRuntimeCommandPrompt? commandPrompt,
    Object? goalResume,
  }) async {
    final resource = _commandOwner(chat);
    final work = chat.composer.observation;
    final admittingQueue =
        queuedPrompt != null && chat.runtime.blocksTurnAdmission;
    if (chat.readOnlyReason != null ||
        chat._replacingExpiredRuntime ||
        (commandPrompt == null
            ? (!admittingQueue && chat.runtime.blocksTurnAdmission)
            : !commandPrompt.current) ||
        work.sending ||
        work.saving ||
        work.preparing ||
        chat.runtime.changingAnswer ||
        chat._changingIntelligence ||
        ((prompt ?? work.text).trim().isEmpty &&
            work.citations.isEmpty &&
            work.attachments.isEmpty &&
            queuedPrompt == null)) {
      return false;
    }
    if (commandPrompt == null && !admittingQueue) {
      chat._runtime.beginTurn(submitting: true);
    } else if (commandPrompt != null) {
      chat._runtime.beginCommandPrompt(commandPrompt);
    }
    final preparingTurn = chat._runtime.turnRevision;
    final replyTo = queuedPrompt != null
        ? chat.composer.queuedReplyTo(queuedPrompt)
        : (!preserveComposer ? chat._replyingTo : null);
    if (queuedPrompt == null && !preserveComposer && replyTo != null) {
      chat._replyingTo = null;
    }
    chat.reading.cancelReads();
    chat._lastActive = DateTime.now().millisecondsSinceEpoch / 1000;
    ComposerSubmission? ticket;
    var submitted = false, acknowledged = false;
    try {
      ticket = await chat.composer.beginSubmission(
        prompt: prompt,
        preserveComposer: preserveComposer,
        queued: queuedPrompt,
        replyTo: replyTo,
      );
      final effectiveReplyTo =
          chat.composer.submissionReplyTo(ticket) ?? replyTo;
      final remoteFollowUp = chat.composer.submissionRemoteFollowUp(ticket);
      _changed();
      _commandOwner(chat);
      if (commandPrompt != null && !commandPrompt.current) {
        throw StateError('The command continuation has changed.');
      }
      await resource.gateway.requireProfile();
      await _journal();
      final runtime = chat.runtime.runtimeId;
      final uploaded = await chat.composer.upload(
        ticket,
        runtimeId: runtime,
        upload: (file) => _uploadDraftAttachment(
          resource,
          chat,
          runtime: runtime,
          file: file,
          canContinue: commandPrompt == null
              ? null
              : () => commandPrompt.current,
        ),
      );
      _commandOwner(chat);
      if (commandPrompt != null && !commandPrompt.current) {
        throw StateError('The command continuation has changed.');
      }
      await resource.gateway.requireProfile();
      _commandOwner(chat);
      if (commandPrompt != null && !commandPrompt.current) {
        throw StateError('The command continuation has changed.');
      }
      if (chat.runtime.runtimeId != runtime) {
        throw StateError('Chat reconnected while preparing this prompt.');
      }
      final draftText = ticket.text.trim();
      final expanded = commandPrompt == null && display == null
          ? await _expandInlineSkills(chat, draftText, excluding: const {})
          : null;
      final text = expanded ?? draftText;
      final displayText = display ?? (text == draftText ? null : draftText);
      final preparedText = await _prepareReferences(
        chat,
        text,
        selected: ticket.references,
      );
      final citedPreparedText = formatPromptWithCitations(
        ticket.citations,
        preparedText,
      );
      final citedBubbleText = formatPromptWithCitations(
        ticket.citations,
        text,
      );
      final citedDisplayText = displayText == null
          ? null
          : formatPromptWithCitations(ticket.citations, displayText);
      final followUpPreparedText = remoteFollowUp == null
          ? citedPreparedText
          : [
              remoteFollowUp.promptContextPrefix(),
              if (citedPreparedText.isNotEmpty) citedPreparedText,
            ].join('\n\n');
      final partitioned = _partitionUploadedAttachments(
        chat,
        fileReferences: uploaded.fileReferences,
        images: uploaded.images,
      );
      // Hermes consumes file.attach receipts as native file directives while
      // images and staged audio/video clips travel in `attachments`.
      final promptText = [
        partitioned.plainFileRefs.join('\n'),
        followUpPreparedText,
      ].where((v) => v.isNotEmpty).join('\n\n');
      final attachmentsPayload = partitioned.mediaAttachments;
      final submittedText = promptText.isEmpty && attachmentsPayload.isNotEmpty
          ? (uploaded.images.isNotEmpty &&
                    attachmentsPayload.length == uploaded.images.length
                ? 'What do you see in this image?'
                : 'Please review this attachment.')
          : promptText;
      final hasGoalResume =
          goalResume != null &&
          (goalResume is! String || goalResume.isNotEmpty);
      final payload = <String, dynamic>{
        'session_id': runtime,
        'submission_id': ticket.submissionId,
        if (admittingQueue) 'queued': true,
        'text': submittedText,
        if (ticket.voiceContext != null) ...{
          'surface': 'voice-live',
          'voice_context': ticket.voiceContext,
        },
        if (resource.gateway.canonicalClarifyBatch) 'clarify_batch': true,
        if (attachmentsPayload.isNotEmpty) 'attachments': attachmentsPayload,
        if (effectiveReplyTo != null) 'reply_to': effectiveReplyTo.toJson(),
        if (hasGoalResume) 'goal_resume': goalResume,
      };
      await chat.composer.prepareDispatch(ticket, payload: payload);
      _commandOwner(chat);
      if (commandPrompt != null && !commandPrompt.current) {
        throw StateError('The command continuation has changed.');
      }
      if (chat.runtime.runtimeId != runtime) {
        throw StateError('Chat reconnected before sending this prompt.');
      }
      if (resource.gateway.canonical.session(runtime) == null ||
          resource.gateway.canonical.needsSnapshot(runtime)) {
        await _refreshCanonicalPending(chat);
        _commandOwner(chat);
        if (chat.runtime.runtimeId != runtime ||
            commandPrompt != null && !commandPrompt.current) {
          throw StateError('The conversation changed before sending.');
        }
      }
      final authority = resource.gateway.canonical.session(runtime);
      if (authority == null) {
        throw StateError(
          'Reconnect to attach this conversation before sending.',
        );
      }
      if (queuedPrompt != null &&
          !chat.composer.canDispatchQueuedPrompt(queuedPrompt)) {
        // An automatic drain can lose admission during file/reference
        // preparation. A new prompt would release Hermes's hold.
        await chat.composer.settle(ticket, ComposerDelivery.definitelyUnsent);
        if (!admittingQueue &&
            chat.runtime.runtimeId == runtime &&
            chat._runtime.turnRevision == preparingTurn &&
            chat.runtime.execution == ChatExecution.submitting) {
          chat._runtime.completeTurn(
            failed: false,
            cancelled: true,
            error: null,
          );
        }
        return false;
      }
      chat._replaceableUnsubmittedRuntime = false;
      if (!admittingQueue) {
        chat.reading.appendSubmittedPrompt(
          inputId: ticket.submissionId,
          text: citedBubbleText,
          displayText: citedDisplayText,
          displayMetadata: effectiveReplyTo != null
              ? {'reply_to': effectiveReplyTo.toJson()}
              : null,
          attachments: uploaded.display,
        );
        chat.reading.updateStreaming('');
        chat._runtime.acceptTurn();
      }
      if (chat._title == 'New chat') {
        chat._title =
            citedDisplayText ??
            (citedBubbleText.isEmpty ? 'Attachment' : citedBubbleText);
      }
      final observedSequence = authority.sequence;
      submitted = true;
      final reply = resource.gateway.call('prompt.submit', payload);
      _changed();
      final receipt = CanonicalAdmission.fromJson(await reply);
      if (receipt.sessionId != runtime) {
        throw const FormatException(
          'Submission receipt belongs to another conversation',
        );
      }
      if (receipt.status == 'unknown') {
        throw StateError(
          'Hermes recovered an unknown outcome. Review this submission before continuing.',
        );
      }
      acknowledged = true;
      for (final key in partitioned.consumedMediaKeys) {
        chat._stagedMediaByRef.remove(key);
      }
      if (effectiveReplyTo != null && receipt.queued) {
        chat._submissionReplyQuotes[receipt.id] = effectiveReplyTo;
      }
      _observeVoiceAdmission(chat, receipt);
      resource.gateway.canonical.admission(
        receipt,
        inputId: ticket.submissionId,
        text: submittedText,
        observedSequence: observedSequence,
      );
      _observeCanonicalPending(chat);
      // The receipt and live pending events already establish acceptance.
      // Resuming here races those events with an older snapshot and can turn
      // successful delivery into a false local-save failure.
      await chat.composer.settle(ticket, ComposerDelivery.accepted);
    } catch (error) {
      if (ticket == null &&
          !submitted &&
          queuedPrompt == null &&
          !preserveComposer &&
          replyTo != null &&
          chat._replyingTo == null) {
        chat._replyingTo = replyTo;
      }
      final rejected =
          error is JsonRpcError &&
          const {
            'invalid_params',
            'permission_denied',
            'session_read_only',
            'session_superseded',
            'not_found',
            'profile_mismatch',
            'admission_conflict',
          }.contains(error.reason);
      final uncertain = submitted && !rejected;
      _observeCanonicalPending(chat);
      chat._runtime.reportError(
        acknowledged
            ? 'The message was accepted. Remaining unsent work could not be saved.'
            : uncertain
            ? 'Delivery or completion is uncertain. Reconnect to check the original submission.'
            : error.toString(),
      );
      if (!acknowledged) {
        if (uncertain) {
          chat._runtime.beginRecovery();
        } else if (!admittingQueue) {
          chat._runtime.completeTurn(
            failed: true,
            cancelled: false,
            error: chat.runtime.error,
          );
        }
      }
      if (ticket != null) {
        await chat.composer.settle(
          ticket,
          acknowledged
              ? ComposerDelivery.accepted
              : uncertain
              ? ComposerDelivery.uncertain
              : ComposerDelivery.definitelyUnsent,
          error: chat.runtime.error,
        );
      }
      if (acknowledged) await chat.composer.pause();
      if (uncertain && !acknowledged) _scheduleReconnect(resource);
    } finally {
      _changed();
    }
    await _journal();
    _changed();
    if (acknowledged && !chat.runtime.blocksTurnAdmission) {
      unawaited(_drainQueuedPrompts(chat));
    }
    return acknowledged;
  }

  Future<void> stop(ProfileChat chat, {bool holdQueue = true}) async {
    final resource = _commandOwner(chat);
    final gateway = resource.gateway;
    final runtime = chat.runtime.runtimeId;
    final read = _captureResume(resource, chat, startRead: false);
    final captured = gateway.canonical.session(runtime);
    if (captured == null || gateway.canonical.needsSnapshot(runtime)) {
      throw StateError('Refresh this chat before stopping the reply.');
    }
    bool active() {
      if (!read.owned()) return false;
      final current = gateway.canonical.session(runtime);
      return current == null ||
          (current.authorityEpoch == captured.authorityEpoch &&
              current.replayEpoch == captured.replayEpoch &&
              current.generation == captured.generation);
    }

    await chat.composer.stop(
      () async {
        if (!active()) {
          throw StateError(
            'The running reply changed. Review it before stopping.',
          );
        }
        try {
          await gateway.call('session.interrupt', {
            'session_id': runtime,
            if (holdQueue) 'hold_queue': true,
          });
        } on JsonRpcError catch (error) {
          if (error.reason != 'stale_generation') rethrow;
          throw StateError(
            'The running reply changed. Review it before stopping.',
          );
        }
      },
      active: active,
      outcomeUnknown: (error) {
        final unknown =
            error is! DashboardRequestNotSentException &&
            isTemporaryWorkspaceFailure(error);
        if (unknown && active()) {
          chat._runtime.reportError(
            'Stop was unconfirmed. Reconnecting to check this chat.',
          );
          _scheduleReconnect(resource);
        }
        return unknown;
      },
    );
  }

  void _appendAcceptedSteer(
    ProfileChat chat,
    String text, {
    String? submissionId,
  }) {
    chat.reading.splitReplyForSteering(
      turnGeneration: chat._runtime.turnRevision,
    );
    chat._runtime.finishSegment();
    final trimmedId = submissionId?.trim();
    chat.reading.appendPrompt(
      text: PreparedComposerMessage.parse(text)?.message ?? text,
      steering: true,
      displayMetadata: trimmedId != null && trimmedId.isNotEmpty
          ? {'submission_id': trimmedId}
          : null,
    );
  }

  Future<bool> _steerRuntime(
    ProfileChat chat,
    String text, {
    required Iterable<ComposerReference> selected,
    List<ComposerCitation> citations = const [],
    bool includeStagedAttachments = false,
    RemoteFollowUpContext? remoteFollowUp,
  }) async {
    final resource = _commandOwner(chat);
    final runtime = chat.runtime.runtimeId;
    final authority = resource.gateway.canonical.session(runtime);
    if (authority == null ||
        resource.gateway.canonical.needsSnapshot(runtime)) {
      throw StateError(
        'Reconnect to refresh the running turn before steering.',
      );
    }
    final attachmentTicket = await _beginOptionalStagedAttachments(
      chat,
      prompt: text,
      capture: includeStagedAttachments,
    );
    ComposerDelivery? settlement;
    var dispatched = false;
    var consumedMediaKeys = const <String>[];
    try {
      var plainFileRefs = const <String>[];
      var mediaAttachments = const <Map<String, dynamic>>[];
      if (attachmentTicket != null) {
        final partitioned = await _uploadAndPartitionAttachments(
          resource,
          chat,
          attachmentTicket,
          runtime: runtime,
        );
        plainFileRefs = partitioned.plainFileRefs;
        mediaAttachments = partitioned.mediaAttachments;
        consumedMediaKeys = partitioned.consumedMediaKeys;
      }
      final expanded = text.trim().isEmpty
          ? null
          : await _expandInlineSkills(chat, text, excluding: const {});
      final prepared = await _prepareReferences(
        chat,
        expanded ?? text,
        selected: selected,
      );
      final citedPrepared = formatPromptWithCitations(citations, prepared);
      final followUpPrepared = remoteFollowUp == null
          ? citedPrepared
          : [
              remoteFollowUp.promptContextPrefix(),
              if (citedPrepared.isNotEmpty) citedPrepared,
            ].join('\n\n');
      final steerText = [
        plainFileRefs.join('\n'),
        followUpPrepared,
      ].where((v) => v.isNotEmpty).join('\n\n');
      final current = resource.gateway.canonical.session(runtime);
      if (!identical(_commandOwner(chat), resource) ||
          chat.runtime.runtimeId != runtime ||
          current == null ||
          current.generation != authority.generation ||
          current.authorityEpoch != authority.authorityEpoch ||
          current.replayEpoch != authority.replayEpoch ||
          resource.gateway.canonical.needsSnapshot(runtime) ||
          current.readOnlyReason != null) {
        throw StateError(
          'The running turn changed. Review it before steering.',
        );
      }
      dispatched = true;
      final result = await resource.gateway.call('session.steer', {
        'session_id': runtime,
        'execution_generation': authority.generation,
        'text': steerText,
        if (mediaAttachments.isNotEmpty) 'attachments': mediaAttachments,
      });
      if (chat.runtime.runtimeId != runtime) {
        settlement = ComposerDelivery.uncertain;
        throw StateError(
          'Chat reconnected while steering. Check its history before trying again.',
        );
      }
      final status = result['status']?.toString();
      final submissionId = result['submission_id'] is String
          ? result['submission_id'] as String
          : null;
      if (status == 'queued') {
        for (final key in consumedMediaKeys) {
          chat._stagedMediaByRef.remove(key);
        }
        settlement = ComposerDelivery.accepted;
        _appendAcceptedSteer(
          chat,
          formatPromptWithCitations(citations, text),
          submissionId: submissionId,
        );
        _changed();
        return true;
      }
      if (status == 'rejected') {
        settlement = ComposerDelivery.definitelyUnsent;
        return false;
      }
      settlement = ComposerDelivery.uncertain;
      throw const FormatException('Unsupported steering response.');
    } catch (error) {
      settlement ??= _failedAttachmentSettlement(
        dispatched: dispatched,
        error: error,
      );
      rethrow;
    } finally {
      if (attachmentTicket != null) {
        await chat.composer.settle(
          attachmentTicket,
          settlement ?? ComposerDelivery.definitelyUnsent,
        );
      }
    }
  }

  Future<bool> steer(ProfileChat chat, String rawText) async {
    _commandOwner(chat);
    // Unified attachment-aware steering: captures text, references, and staged
    // attachments atomically under one composer revision.
    return chat.composer.steer(
      rawText,
      (capture) => _steerRuntime(
        chat,
        capture.text,
        selected: capture.references,
        citations: capture.citations,
        includeStagedAttachments: capture.hasAttachments,
        remoteFollowUp: capture.remoteFollowUp,
      ),
    );
  }

  void _observeCanonicalPending(ProfileChat chat, {bool notify = true}) {
    final state = _owned(
      chat,
    ).gateway.canonical.session(chat.runtime.runtimeId);
    if (state == null) return;
    for (final receipt in state.pending) {
      _observeVoiceAdmission(chat, receipt);
      chat.reading.observePromptAdmission(receipt.inputId, receipt.id);
    }
    chat.reading.observePendingReplyAdmissions(
      state.pending.where((row) => !row.queued).map((row) => row.id),
    );
    chat._readOnlyReason = state.readOnlyReason;
    chat.composer.observePending(
      state.pending,
      held: state.queueHeld,
      notify: notify,
    );
  }

  Future<void> _refreshCanonicalPending(ProfileChat chat) async {
    final resource = _commandOwner(chat);
    final runtime = chat.runtime.runtimeId;
    await resource.gateway.resume(runtime);
    if (chat.runtime.runtimeId == runtime) _observeCanonicalPending(chat);
  }

  final _submissionRecoveries = <ProfileChat>{};
  Future<void> _reconcileCanonicalSubmissions(ProfileChat chat) async {
    if (!chat.composer.hasRecoverableSubmissions ||
        !_submissionRecoveries.add(chat)) {
      return;
    }
    try {
      final gateway = _commandOwner(chat).gateway;
      await chat.composer.reconcileSubmissions(
        (payload) async => CanonicalAdmission.fromJson(
          await gateway.call('prompt.submit', payload),
        ),
      );
      await _refreshCanonicalPending(chat);
    } catch (error) {
      chat._runtime.reportError(
        'Submission recovery is not confirmed. Reconnect to check the original receipt: $error',
      );
    } finally {
      _submissionRecoveries.remove(chat);
      _changed();
    }
  }

  final _canonicalRecoveries = <ProfileChat>{};
  Future<void> _recoverCanonicalSnapshot(ProfileChat chat) async {
    if (!_canonicalRecoveries.add(chat)) return;
    // Borrowed reads must observe lost authority before its replacement awaits I/O.
    _changed(saveReading: false);
    try {
      final resource = _owned(chat);
      final read = _captureResume(resource, chat);
      final result = await resource.gateway.resume(chat.key.sessionId);
      if (!read.current()) return;
      _hydrate(chat, result);
      await refreshHistory(chat);
      if (read.owned() &&
          connectionStatus.liveAvailable(resource.scope.profileName) &&
          chat.runtime.reconnecting) {
        chat._runtime.recovered();
      }
    } catch (error) {
      chat._runtime.reportError(
        'Conversation updates were interrupted. Reconnect to reload: $error',
      );
    } finally {
      _canonicalRecoveries.remove(chat);
      _changed();
    }
  }

  Future<void> sendQueuedNext(ProfileChat chat, ComposerQueueId id) async {
    if (!chat.composer.queueActions(id).canSendNext ||
        !await _serverQueueControl(chat, id, 'prompt.send_queued_next')) {
      throw StateError('This message can no longer run next.');
    }
  }

  Future<bool> _serverQueueControl(
    ProfileChat chat,
    ComposerQueueId id,
    String action, {
    bool exitEdit = false,
  }) async {
    final row = chat.composer.serverAdmission(id);
    if (row == null) return false;
    if (chat.readOnlyReason != null ||
        action == 'prompt.cancel' &&
            !chat.composer.queueActions(id).canDelete) {
      throw StateError(
        'This admission can no longer be changed. Refresh the conversation.',
      );
    }
    final gateway = _commandOwner(chat).gateway;
    var shouldRefresh = false;
    var bestEffortRefresh = false;
    await chat.composer.serverQueueAction(() async {
      final runtime = chat.runtime.runtimeId;
      try {
        final response = await gateway
            .call(row.unknown ? 'prompt.resolve_unknown' : action, {
              'session_id': runtime,
              'admission_id': row.id,
              if (row.unknown) 'execution_generation': row.generation,
            });
        if (action == 'prompt.send_queued_next') {
          final receipt = CanonicalAdmission.fromJson(response);
          if (receipt.id != row.id ||
              receipt.sessionId != runtime ||
              !(receipt.queued || receipt.status == 'started')) {
            throw const FormatException('Unexpected run-next receipt.');
          }
        }
        if (action == 'prompt.steer_queued' &&
            response['status'] == 'started') {
          final responseSubId = response['submission_id'];
          final submissionId =
              responseSubId is String && responseSubId.trim().isNotEmpty
              ? responseSubId.trim()
              : (row.inputId.isNotEmpty ? row.inputId : null);
          _appendAcceptedSteer(chat, row.text, submissionId: submissionId);
        }
        if (exitEdit) {
          shouldRefresh = true;
        } else {
          await _refreshCanonicalPending(chat);
        }
      } catch (error) {
        if (action == 'prompt.send_queued_next' &&
            (error is TimeoutException ||
                error is FormatException ||
                error is JsonRpcError &&
                    const {
                      'admission_started',
                      'request_timeout',
                      'connection_closed',
                    }.contains(error.reason))) {
          try {
            final receipt = await gateway.admissionReceipt(runtime, row.id);
            await _refreshCanonicalPending(chat);
            if (receipt.id == row.id &&
                receipt.sessionId == runtime &&
                receipt.status == 'started') {
              return;
            }
          } catch (_) {
            // Preserve uncertainty. Never re-send an interrupt on reconnect.
          }
          throw StateError(
            'Could not confirm which message ran next. Check the queue before trying again.',
          );
        }
        if (action != 'prompt.steer_queued' || row.unknown) rethrow;
        final mayHaveDelivered =
            error is TimeoutException ||
            (error is JsonRpcError &&
                const {
                  'admission_started',
                  'request_timeout',
                  'connection_closed',
                }.contains(error.reason));
        if (!mayHaveDelivered) rethrow;
        String? evidence;
        try {
          final receipt = await gateway.admissionReceipt(runtime, row.id);
          evidence = receipt.steerEvidence;
        } catch (_) {
          if (error is JsonRpcError) {
            final detail = '${error.data['detail'] ?? ''} ${error.message}'
                .toLowerCase();
            if (detail.contains('steer_evidence=consumed')) {
              evidence = 'consumed';
            } else if (detail.contains('steer_evidence=needs_confirmation')) {
              evidence = 'needs_confirmation';
            } else if (detail.contains('steer_evidence=unknown')) {
              evidence = 'unknown';
            }
          }
        }
        if (evidence == 'consumed') {
          if (exitEdit) {
            shouldRefresh = true;
            bestEffortRefresh = true;
            return;
          }
          try {
            await _refreshCanonicalPending(chat);
          } catch (_) {
            // Reconnect/refresh will converge if the socket is still settling.
          }
          return;
        }
        if (evidence == 'needs_confirmation' || evidence == 'unknown') {
          try {
            await _refreshCanonicalPending(chat);
          } catch (_) {
            // Preserve the confirmation warning even when refresh fails.
          }
          const warning =
              'The turn ended before a model response to this steered message '
              'was confirmed. Review what changed before sending it again.';
          chat._runtime.reportError(warning);
          throw StateError(warning);
        }
        rethrow;
      }
    });
    if (shouldRefresh) {
      await chat.composer.cancelEdit();
      await chat.composer.serverQueueAction(() async {
        if (bestEffortRefresh) {
          try {
            await _refreshCanonicalPending(chat);
          } catch (_) {
            // Reconnect/refresh will converge if the socket is still settling.
          }
        } else {
          await _refreshCanonicalPending(chat);
        }
      });
    }
    return true;
  }

  Future<void> queueScreenMessage(ProfileChat chat, String text) async {
    _commandOwner(chat);
    await chat.composer.enqueueExternal(text);
    unawaited(_drainQueuedPrompts(chat));
  }

  Future<void> queuePrompt(ProfileChat chat, String rawText) =>
      _enqueuePrompt(chat, rawText);

  /// Resolve prose references through stock Hermes; never execute built-ins
  /// mentioned inside a message. The submission ticket retains the exact draft.
  Future<String?> _expandInlineSkills(
    ProfileChat chat,
    String text, {
    required Set<String> excluding,
  }) async {
    if (!SlashSkillReference.hasReference(text)) return null;
    final resource = _commandOwner(chat);
    final runtime = chat.runtime.runtimeId;
    void requireCaptured() {
      if (!identical(_commandOwner(chat), resource) ||
          chat.runtime.runtimeId != runtime) {
        throw StateError('Chat reconnected while loading skills.');
      }
    }

    final catalog = await commandCatalog(chat);
    requireCaptured();
    final references = catalog.skillReferences(text);
    final names = <String, int>{};
    for (final reference in references) {
      if (!excluding.contains(reference.text)) {
        names.putIfAbsent(reference.text, () => reference.start);
      }
    }
    if (names.isEmpty) return null;
    final messages = <String>[];
    for (final entry in names.entries) {
      final name = entry.key;
      final argument = text.substring(0, entry.value).trim().isEmpty
          ? SlashInvocation.parse(text)?.argument ?? text
          : text;
      final result = await resource.gateway.call('command.dispatch', {
        'session_id': runtime,
        'name': name.substring(1),
        'arg': argument,
      });
      requireCaptured();
      final message = result['message'];
      if (!{'skill', 'send'}.contains(result['type']) ||
          message is! String ||
          message.isEmpty) {
        throw StateError('Could not load $name. Your message is kept.');
      }
      for (final key in ['notice', 'warning', 'output']) {
        final line = result[key];
        if (line is String && line.isNotEmpty) {
          chat.reading.appendCommandNotice(line, command: name);
        }
      }
      messages.add(message);
    }
    return messages.join('\n\n');
  }

  Future<void> _enqueuePrompt(
    ProfileChat chat,
    String rawText, {
    bool fromSend = false,
    int? draftRevision,
  }) async {
    _commandOwner(chat);
    if (chat._replacingExpiredRuntime) {
      throw StateError('Another queued message is still being saved.');
    }
    final replyTo = chat._replyingTo;
    try {
      await chat.composer.enqueue(
        rawText,
        fromSend: fromSend,
        draftRevision: draftRevision,
        replyTo: replyTo,
      );
      if (replyTo != null && chat._replyingTo == replyTo) {
        chat._replyingTo = null;
      }
    } finally {
      await _drainQueuedPrompts(chat);
    }
  }

  Future<void> beginQueuedPromptEdit(
    ProfileChat chat,
    ComposerQueueId prompt,
  ) async {
    _commandOwner(chat);
    await chat.composer.beginEdit(prompt);
  }

  void updateQueuedPromptEdit(
    ProfileChat chat,
    String text, {
    ComposerReference? reference,
  }) {
    _commandOwner(chat);
    chat.composer.editQueuedText(text, reference: reference);
  }

  Future<void> cancelQueuedPromptEdit(ProfileChat chat) async {
    _commandOwner(chat);
    await chat.composer.cancelEdit();
    await _drainQueuedPrompts(chat);
  }

  Future<void> saveQueuedPromptEdit(ProfileChat chat) async {
    _commandOwner(chat);
    final editing = chat.composer.observation.editing;
    final row = editing == null ? null : chat.composer.serverAdmission(editing);
    if (editing != null && row != null) {
      final editingId = editing;
      final text = chat.composer.observation.editText.trim();
      final selected = chat.composer.observation.references;
      await chat.composer.serverQueueAction(() async {
        final expanded = await _expandInlineSkills(
          chat,
          text,
          excluding: const {},
        );
        final prepared = formatPromptWithCitations(
          chat.composer.observation.citations,
          await _prepareReferences(
            chat,
            expanded ?? text,
            selected: selected,
          ),
        );
        final submission = const Uuid().v4();
        final voiceContext = _prepareVoiceReplacement(chat, row.id, submission);
        final replyTo =
            chat.composer.queuedReplyTo(editingId) ??
            chat._submissionReplyQuotes[row.id];
        final receipt = await _commandOwner(chat).gateway.replaceQueuedPrompt(
          sessionId: chat.runtime.runtimeId,
          admissionId: row.id,
          submissionId: submission,
          text: prepared,
          voiceContext: voiceContext,
          replyTo: replyTo,
        );
        if (replyTo != null) {
          chat._submissionReplyQuotes.remove(row.id);
          chat._submissionReplyQuotes[receipt.id] = replyTo;
        }
        _observeVoiceAdmission(chat, receipt);
      });
      await chat.composer.cancelEdit();
      await chat.composer.serverQueueAction(
        () => _refreshCanonicalPending(chat),
      );
    } else {
      await chat.composer.saveEdit();
      await _drainQueuedPrompts(chat);
    }
  }

  Future<bool> steerQueuedPromptEdit(ProfileChat chat) async {
    _commandOwner(chat);
    final editing = chat.composer.observation.editing;
    if (editing != null && chat.composer.serverAdmission(editing) != null) {
      if (!chat.composer.queueActions(editing).canSteer) return false;
      return _serverQueueControl(
        chat,
        editing,
        'prompt.steer_queued',
        exitEdit: true,
      );
    }
    final remoteFollowUp = editing == null
        ? null
        : chat.composer.queuedRemoteFollowUp(editing);
    final citations = editing == null
        ? const <ComposerCitation>[]
        : chat.composer.observation.citations;
    final accepted = await chat.composer.steerEdit(
      (text, references) => _steerRuntime(
        chat,
        text,
        selected: references,
        citations: citations,
        remoteFollowUp: remoteFollowUp,
      ),
    );
    await _drainQueuedPrompts(chat);
    return accepted;
  }

  Future<bool> steerQueuedPrompt(ProfileChat chat, ComposerQueueId id) async {
    _commandOwner(chat);
    if (chat.composer.serverAdmission(id) != null) {
      if (!chat.composer.queueActions(id).canSteer) return false;
      return _serverQueueControl(chat, id, 'prompt.steer_queued');
    }
    final remoteFollowUp = chat.composer.queuedRemoteFollowUp(id);
    final citations = chat.composer.queuedCitations(id);
    final accepted = await chat.composer.steerQueued(
      id,
      (text, references) => _steerRuntime(
        chat,
        text,
        selected: references,
        citations: citations,
        remoteFollowUp: remoteFollowUp,
      ),
    );
    await _drainQueuedPrompts(chat);
    return accepted;
  }

  Future<void> removeQueuedPrompt(
    ProfileChat chat,
    ComposerQueueId prompt,
  ) async {
    _commandOwner(chat);
    if (await _serverQueueControl(chat, prompt, 'prompt.cancel')) return;
    await chat.composer.removeQueued(prompt);
    await _drainQueuedPrompts(chat);
  }

  Future<void> resumeQueue(ProfileChat chat) async {
    final resource = _commandOwner(chat);
    if (chat._replacingExpiredRuntime) return;
    await chat.composer.resume(() async {
      final read = _captureResume(resource, chat);
      final response = await resource.gateway.resume(chat._key.sessionId);
      if (!read.owned()) return false;
      final applied = read.current();
      if (applied) _hydrate(chat, response);
      final continuation = _captureResume(resource, chat, startRead: false);
      await refreshHistory(chat);
      if (!continuation.current()) return false;
      if (applied) chat._runtime.resetCompleted();
      return true;
    }, releaseServerQueue: () => _resumeHermesQueue(resource, chat));
    await _drainQueuedPrompts(chat);
  }

  Future<void> _resumeHermesQueue(
    ProfileWorkspaceData resource,
    ProfileChat chat,
  ) async {
    final gateway = resource.gateway;
    final runtime = chat.runtime.runtimeId;
    final read = _captureResume(resource, chat, startRead: false);
    final captured = gateway.canonical.session(runtime);
    if (captured == null || gateway.canonical.needsSnapshot(runtime)) {
      throw StateError('Refresh this chat before resuming queued messages.');
    }
    if (!captured.queueHeld) return;

    bool active() {
      final current = gateway.canonical.session(runtime);
      return read.owned() &&
          current?.authorityEpoch == captured.authorityEpoch &&
          current?.replayEpoch == captured.replayEpoch;
    }

    try {
      await gateway.call('prompt.resume_queue', {'session_id': runtime});
      if (!active()) {
        throw StateError(
          'This chat reconnected. Check its queue before resuming.',
        );
      }
      if (gateway.canonical.session(runtime)?.queueHeld == true) {
        await gateway.resume(runtime);
        if (!active()) {
          throw StateError(
            'This chat reconnected. Check its queue before resuming.',
          );
        }
        _observeCanonicalPending(chat);
        if (gateway.canonical.session(runtime)?.queueHeld == true) {
          throw StateError(
            'Hermes still shows the queue paused. Review it before resuming.',
          );
        }
      }
    } catch (error) {
      if (read.owned() && isTemporaryWorkspaceFailure(error)) {
        chat._runtime.reportError(
          'Resume was unconfirmed. Reconnecting to check queued messages.',
        );
        _scheduleReconnect(resource);
      } else if (error is JsonRpcError) {
        throw StateError(
          error.reason == 'permission_denied'
              ? 'Hermes denied permission to resume these messages.'
              : 'Hermes could not resume queued messages. Refresh the chat before trying again.',
        );
      }
      rethrow;
    }
  }

  Future<void> _drainQueuedPrompts(ProfileChat chat) {
    final resource = _resources[chat._key.workspace];
    if (_closed ||
        resource == null ||
        !identical(resource._chats[chat._key.sessionId], chat) ||
        resource.blocksSession(chat._key.sessionId) ||
        _deletedDrafts.blocks(
          chat._key.workspace.profileName,
          chat._key.sessionId,
        ) ||
        chat._replacingExpiredRuntime ||
        chat.readingInboxResult) {
      return Future.value();
    }
    return chat.composer.drain(
      (prompt) =>
          _sendPrompt(chat, preserveComposer: true, queuedPrompt: prompt),
    );
  }

  void _requireNativePromptAuthority(
    ProfileGateway gateway,
    String runtime,
    int? generation, {
    bool restoredClarify = false,
  }) {
    final current = gateway.canonical.session(runtime);
    if (generation == null ||
        current == null ||
        (!restoredClarify && current.generation != generation) ||
        (restoredClarify &&
            (generation < 0 || generation > current.generation)) ||
        gateway.canonical.needsSnapshot(runtime)) {
      throw StateError(
        'Refresh the conversation to review this request before answering.',
      );
    }
  }

  void _receiveNativePrompt(ProfileChat chat, Map<String, dynamic> prompt) {
    final state = _owned(
      chat,
    ).gateway.canonical.session(chat.runtime.runtimeId);
    final isRestoredClarify =
        prompt['kind'] == 'clarify' && prompt['restored'] == true;
    final promptGeneration = prompt['execution_generation'];
    if (state == null ||
        promptGeneration is! int ||
        promptGeneration < 0 ||
        (!isRestoredClarify && promptGeneration != state.generation) ||
        (isRestoredClarify && promptGeneration > state.generation)) {
      return;
    }
    if (!chat._runtime.receiveNativePrompt(prompt)) return;
    if (prompt['kind'] == 'approval') {
      final request = chat.runtime.approvals
          .where(
            (row) =>
                row.requestId == prompt['prompt_id'] &&
                row.nativeGeneration == state.generation,
          )
          .firstOrNull;
      if (request != null) _notifyApproval(chat, request);
      _maybeAutoAuditApproval(chat);
    } else {
      _notify(
        chat,
        ChatNotificationContent.input(
          chat.runtime.pendingQuestion?.question ?? '',
        ),
      );
    }
  }

  void _receiveApproval(ProfileChat chat, Map<String, dynamic> request) {
    final added = chat._runtime.receiveApproval(request);
    if (added) {
      final issued = chat.runtime.approvals
          .where((a) => a.requestId == request['request_id'])
          .firstOrNull;
      if (issued != null) _notifyApproval(chat, issued);
    }
    _maybeAutoAuditApproval(chat);
  }

  void _notifyApproval(ProfileChat chat, ChatApproval request) => _notify(
    chat,
    ChatNotificationContent.input(request.request.description),
    eventId: request.eventId,
  );

  Future<void> _refreshApprovals(
    ProfileChat chat, {
    bool notifyNew = true,
  }) async {
    final capture = chat._runtime.captureApprovalRead();
    final runtime = capture.runtimeId;
    final previousIds = chat.runtime.approvals.map((r) => r.requestId).toSet();
    try {
      final gateway = _owned(chat).gateway;
      final authority = gateway.canonical.session(runtime);
      if (authority == null || gateway.canonical.needsSnapshot(runtime)) return;
      final result = await gateway.call('approval.pending', {
        'session_id': runtime,
      });
      final current = gateway.canonical.session(runtime);
      if (_closed ||
          current?.generation != authority.generation ||
          current?.authorityEpoch != authority.authorityEpoch ||
          gateway.canonical.needsSnapshot(runtime) ||
          result['approvals'] is! List ||
          !chat._runtime.reconcileNativeApprovals(
            capture,
            ProfileGateway.records(result['approvals']),
            authority.generation,
          )) {
        return;
      }
      final issued = chat.runtime.approvals;
      for (final request in issued) {
        if (notifyNew && !previousIds.contains(request.requestId)) {
          _notifyApproval(chat, request);
        }
      }
      _pruneApprovalAudits(chat);
      _maybeAutoAuditApproval(chat);
      _changed();
      for (final request in issued) {
        if (_closed || runtime != chat.runtime.runtimeId) return;
        if (request.nativeGeneration == null) continue;
        await gateway.call('approval.received', {
          'session_id': runtime,
          'request_id': request.requestId,
        });
      }
    } catch (_) {
      // Failure preserves requests; reconnect reads, never repeats a decision.
    }
  }

  /// Load the current request for a notification action without opening a chat.
  Future<ProfileChat?> loadNotificationApproval(ProfileSessionKey key) =>
      _retainWorkspaceOperation(() async {
        if (!owns(key) || _closed) return null;
        final owner = _resource(key.workspace.profileName);
        if (owner.blocksSession(key.sessionId)) return null;
        final existing = owner._chats[key.sessionId];
        if (existing != null && !existing.runtime.offline) {
          if (existing.runtime.approval == null) {
            await _refreshApprovals(existing, notifyNew: false);
          }
          return existing;
        }
        final read = existing == null ? null : _captureResume(owner, existing);
        await owner.gateway.connect();
        final resumed = await owner.gateway.resume(key.sessionId);
        final title = await _pendingChatTitle(owner, key.sessionId);
        if (_closed || owner.blocksSession(key.sessionId)) {
          return null;
        }
        if (owner._chats[key.sessionId] case final concurrent?
            when !identical(concurrent, existing)) {
          return concurrent;
        }
        if (read != null && !read.owned()) return null;
        if (read != null && !read.current()) return existing;
        if (owner.gateway.resumeDurableId(resumed) != key.sessionId) {
          return null;
        }
        final chat =
            existing ??
            _createChatRecord(
              key: key,
              runtimeId: resumed['session_id'] as String,
              title: title,
            );
        chat._runtime.recovered();
        owner._chats[key.sessionId] = chat;
        _hydrate(chat, resumed);
        await _refreshApprovals(chat, notifyNew: false);
        await _journal();
        _changed();
        return chat;
      });

  /// An explicit notification tap owns one bounded recovery attempt. The choice
  /// is never queued for replay, and approval rechecks its exact request after
  /// recovery (which may have discovered a resolved or replaced request).
  Future<void> approveNotification(
    ProfileChat chat,
    String choice, {
    required String requestId,
    required String command,
    Object? correlation,
  }) async {
    final runtime = chat.runtime.runtimeId;
    final resource = _commandOwner(chat);
    try {
      if (resource._recovering ||
          resource._reconnectError != null ||
          chat.runtime.offline ||
          chat.runtime.reconnecting) {
        await reconnect(
          chat._key.workspace,
        ).timeout(const Duration(seconds: 15));
      }
      if (_closed ||
          resource._recovering ||
          resource._reconnectError != null ||
          chat.runtime.runtimeId != runtime ||
          chat.runtime.opening ||
          chat.runtime.offline ||
          chat.runtime.reconnecting) {
        throw StateError('Reconnect to review this approval.');
      }
      if ((chat.runtime.approval?.request.isSandbox == true &&
              correlation == null) ||
          (correlation != null &&
              !identical(chat.runtime.approval?.correlation, correlation))) {
        throw StateError('Request changed. Review the current request.');
      }
      if (choice != 'deny' &&
          chat.runtime.approval != null &&
          chat.runtime.approval!.request.command.trim() != command) {
        throw StateError('Command changed. Review the current request.');
      }
      await approve(
        chat,
        choice,
        requestId: requestId,
        correlation: correlation,
      );
    } catch (_) {
      if (!_closed && chat.runtime.approval?.requestId == requestId) {
        chat._runtime.reportDecisionError(
          requestId,
          'Decision not confirmed · review or retry',
        );
        _changed();
      }
      rethrow;
    }
  }

  Future<void> approve(
    ProfileChat chat,
    String choice, {
    required String requestId,
    Object? correlation,
    String? reason,
    List<int>? include,
  }) async {
    final gateway = _commandOwner(chat).gateway;
    final request = chat.runtime.approval;
    if (correlation != null && !identical(request?.correlation, correlation)) {
      throw StateError('Request changed. Review the current request.');
    }
    final answer = request?.request.answer(
      choice,
      reason: reason,
      include: include,
    );
    final List<int>? validatedInclude = answer?['include'] is List
        ? List<int>.from(answer!['include'] as List)
        : (include != null &&
                  choice != 'deny' &&
                  request?.request.hasJobs != true
              ? (include.toSet().toList()..sort())
              : null);
    final capture = chat._runtime.beginApprovalAnswer(requestId, choice);
    _changed();
    var accepted = false;
    String? decisionError;
    try {
      _commandOwner(chat);
      final generation = request!.nativeGeneration;
      if (request.serverRequestId == null) {
        _requireNativePromptAuthority(gateway, capture.runtimeId, generation);
      }
      final response = request.serverRequestId != null
          ? await gateway.call('request.answer', {
              'id': request.serverRequestId,
              'result': answer,
            })
          : await gateway.respondToApproval(
              sessionId: capture.runtimeId,
              choice: choice,
              promptId: requestId,
              executionGeneration: generation!,
              include: validatedInclude,
            );
      if (request.serverRequestId == null &&
          response['prompt_id'] == requestId &&
          response['status'] == 'already_resolved') {
        chat._runtime.settleNativePrompt('approval', requestId, generation!);
        await _refreshApprovals(chat);
        return;
      }
      accepted = request.serverRequestId != null
          ? response['status'] == 'ok'
          : response['prompt_id'] == requestId &&
                response['status'] == 'resolved';
      if (!accepted) throw StateError('This approval is no longer pending.');
      chat._runtime.finishApprovalAnswer(capture, requestId, accepted: true);
      await _refreshApprovals(chat);
      final next = chat.runtime.approval;
      _pruneApprovalAudits(chat);
      _maybeAutoAuditApproval(chat);
      if (next != null) {
        chat.reading.revealNotification(
          NotificationFocus('approval', next.requestId),
        );
      }
    } catch (_) {
      decisionError = 'Decision not confirmed · review or retry';
      unawaited(_refreshApprovals(chat));
      rethrow;
    } finally {
      chat._runtime.finishApprovalAnswer(
        capture,
        requestId,
        accepted: accepted,
        error: decisionError,
      );
      _changed();
    }
  }

  /// Saves a timed-out approval's proposed rule via `approval.save_rule`.
  /// Never re-runs the expired command. Exposes pending/error state on
  /// [chat] for `ExpiredApprovalRuleCard`.
  Future<String?> saveExpiredApprovalRule(
    ProfileChat chat,
    ExpiredApprovalRule rule,
  ) async {
    final resource = _commandOwner(chat);
    final requestId = rule.requestId;
    if (chat._savingExpiredApprovalRules.contains(requestId)) return null;
    final runtime = chat.runtime.runtimeId;
    chat._savingExpiredApprovalRules.add(requestId);
    chat._expiredApprovalRuleErrors.remove(requestId);
    _changed(saveReading: false);
    try {
      final status = await resource.gateway.saveExpiredApprovalRule(
        sessionId: runtime,
        requestId: requestId,
      );
      if (_closed || !_isOwnedChat(chat) || chat.runtime.runtimeId != runtime) {
        return null;
      }
      switch (status) {
        case 'saved':
        case 'already_covered':
        case 'already_saved':
          chat._runtime.dismissExpiredApprovalRule(requestId);
          chat._expiredApprovalRuleErrors.remove(requestId);
        case 'unknown':
          chat._expiredApprovalRuleErrors[requestId] =
              'This expired approval is no longer remembered by the gateway.';
        case 'pending':
          chat._expiredApprovalRuleErrors[requestId] =
              'This approval is still pending. Review the active approval card.';
        case 'not_allowed':
          chat._expiredApprovalRuleErrors[requestId] =
              'Saving a permanent rule is not allowed for this command.';
        case 'profile_gone':
          chat._expiredApprovalRuleErrors[requestId] =
              'This profile is no longer available on the gateway.';
        case 'not_saved':
        default:
          chat._expiredApprovalRuleErrors[requestId] =
              'The rule could not be saved. Try again.';
      }
      return status;
    } on JsonRpcError catch (error) {
      if (!_closed && _isOwnedChat(chat) && chat.runtime.runtimeId == runtime) {
        chat._expiredApprovalRuleErrors[requestId] =
            error.code == -32601 || error.reason == 'method_not_found'
            ? 'This Hermes server does not support saving expired approval rules.'
            : (error.message.trim().isNotEmpty
                  ? error.message.trim()
                  : 'Could not save this rule. Try again.');
      }
      return null;
    } catch (_) {
      if (!_closed && _isOwnedChat(chat) && chat.runtime.runtimeId == runtime) {
        chat._expiredApprovalRuleErrors[requestId] =
            'Could not save this rule. Check the connection and try again.';
      }
      return null;
    } finally {
      chat._savingExpiredApprovalRules.remove(requestId);
      if (!_closed) _changed(saveReading: false);
    }
  }

  /// Dismisses a retained expired approval rule notice from [chat].
  void dismissExpiredApprovalRule(ProfileChat chat, String requestId) {
    if (_closed || !_isOwnedChat(chat)) return;
    chat._savingExpiredApprovalRules.remove(requestId);
    chat._expiredApprovalRuleErrors.remove(requestId);
    chat._runtime.dismissExpiredApprovalRule(requestId);
    _changed(saveReading: false);
  }

  void _pruneApprovalAudits(ProfileChat chat) {
    if (chat._approvalAudits.isEmpty && chat._approvalAuditTokens.isEmpty) {
      return;
    }
    final activeKeys = {
      for (final item in chat.runtime.approvals)
        ProfileChat.approvalAuditKey(item),
    };
    chat._approvalAudits.removeWhere((key, _) => !activeKeys.contains(key));
    chat._approvalAuditTokens.removeWhere((key, _) => !activeKeys.contains(key));
  }

  void _maybeAutoAuditApproval(ProfileChat chat) {
    if (_closed || !_isOwnedChat(chat)) return;
    if (!identical(_current?.chat, chat)) return;
    final approval = chat.runtime.approval;
    if (approval == null || !approval.request.shouldAutoAudit) return;
    final existing = chat.approvalAuditState(approval);
    if (existing.status != ApprovalAuditStatus.idle) return;
    unawaited(auditApproval(chat, approval));
  }

  /// Ensures an auto-eligible approval on [chat] starts auditing when opened.
  void ensureApprovalAudit(ProfileChat chat, ChatApproval approval) {
    if (_closed || !_isOwnedChat(chat)) return;
    if (!approval.request.shouldAutoAudit) return;
    final existing = chat.approvalAuditState(approval);
    if (existing.status != ApprovalAuditStatus.idle) return;
    unawaited(auditApproval(chat, approval));
  }

  /// Extracts only current-turn live intent (streaming reply or latest live
  /// reasoning), never reaching across historical saved turn boundaries.
  String? _latestApprovalIntent(ProfileChat chat) {
    final streamingRaw = chat.reading.streamingMessage?['content'];
    if (streamingRaw is String && streamingRaw.trim().isNotEmpty) {
      return streamingRaw.trim();
    }
    for (final entry in chat.runtime.activityEntries.reversed) {
      if (entry is ChatReasoningEntry) {
        final text = entry.text.trim().isNotEmpty
            ? entry.text.trim()
            : (entry.availableText ?? '').trim();
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  /// Runs an asynchronous independent command audit via stock `llm.oneshot`.
  /// Never blocks approval display or decision submission.
  Future<void> auditApproval(
    ProfileChat chat,
    ChatApproval approval, {
    bool force = false,
  }) async {
    if (_closed ||
        !_isOwnedChat(chat) ||
        !approval.request.supportsCommandAudit) {
      return;
    }
    final auditKey = ProfileChat.approvalAuditKey(approval);
    final existing = chat._approvalAudits[auditKey];
    if (existing != null && existing.isLoading) return;
    if (!force && existing?.status == ApprovalAuditStatus.ready) return;

    final resource = _owned(chat);
    final runtimeId = chat.runtime.runtimeId;
    final attemptToken = Object();
    chat._approvalAuditTokens[auditKey] = attemptToken;
    chat._approvalAudits[auditKey] = const ApprovalAuditState.loading();
    _changed(saveReading: false);

    bool stillCurrent() =>
        !_closed &&
        _isOwnedChat(chat) &&
        chat.runtime.runtimeId == runtimeId &&
        identical(chat._approvalAuditTokens[auditKey], attemptToken) &&
        chat.runtime.approvals.any(
          (item) => ProfileChat.approvalAuditKey(item) == auditKey,
        );

    try {
      final result = await resource.gateway.auditApprovalCommand(
        request: approval.request,
        sessionId: runtimeId,
        statedIntent: _latestApprovalIntent(chat),
        canDispatch: stillCurrent,
      );
      if (!stillCurrent()) return;
      chat._approvalAudits[auditKey] = ApprovalAuditState.ready(result);
      _changed(saveReading: false);
    } catch (_) {
      if (!stillCurrent()) return;
      chat._approvalAudits[auditKey] = const ApprovalAuditState.failed(
        'Script audit unavailable · Review raw command below',
      );
      _changed(saveReading: false);
    }
  }

  Future<void> skipClarification(
    ProfileChat chat,
    ChatQuestions expected,
  ) async {
    if (chat._answeringQuestion) return;
    final resource = _commandOwner(chat);
    final question = chat.runtime.pendingQuestion;
    final capture = chat._runtime.beginQuestionAnswer(expected);
    if (capture == null || question == null) return;
    chat._answeringQuestion = true;
    _changed();
    try {
      if (expected.nativeGeneration != null || question.questionId == null) {
        await _clarify(chat, '', expectedRequest: expected);
      } else {
        final result = await resource.gateway.call('request.answer', {
          'id': question.requestId,
          'result': <String, dynamic>{},
        });
        if (result['status'] == 'expired') {
          await _expireClarification(
            chat,
            resource,
            question.requestId,
            capture,
          );
          return;
        }
        if (capture.runtimeId == chat.runtime.runtimeId &&
            chat.runtime.pendingQuestion?.requestId == question.requestId) {
          chat._runtime.cancelQuestion(question.requestId);
        }
      }
    } finally {
      chat._answeringQuestion = false;
      _changed();
    }
  }

  /// Locks the reviewed set sequentially: the final lock completes the waiter.
  /// A partial failure leaves confirmed locks in runtime and unsent form drafts.
  Future<void> clarifySet(
    ProfileChat chat,
    Map<String, String?> answers, {
    required ChatQuestions expectedRequest,
  }) async {
    if (chat._answeringQuestion) return;
    final runtime = chat.runtime.runtimeId;
    final requestId = expectedRequest.pending?.requestId;
    if (requestId == null ||
        chat.runtime.questions?.pending?.requestId != requestId) {
      throw StateError(
        'This clarification has changed. Review the current request.',
      );
    }
    chat._answeringQuestion = true;
    _changed();
    try {
      while (chat.runtime.runtimeId == runtime) {
        final current = chat.runtime.questions;
        final pending = current?.pending;
        if (current == null ||
            pending == null ||
            pending.requestId != requestId) {
          return;
        }
        final id = pending.questionId ?? pending.requestId;
        if (!answers.containsKey(id)) return;
        if (!await _clarify(chat, answers[id], expectedRequest: current)) {
          return;
        }
      }
    } finally {
      chat._answeringQuestion = false;
      _changed();
    }
  }

  Future<void> clarify(
    ProfileChat chat,
    String answer, {
    ChatQuestions? expectedRequest,
  }) async {
    if (chat._answeringQuestion) return;
    chat._answeringQuestion = true;
    _changed();
    try {
      await _clarify(chat, answer, expectedRequest: expectedRequest);
    } finally {
      chat._answeringQuestion = false;
      _changed();
    }
  }

  bool canAnswerWithComposer(ProfileChat chat) {
    final work = chat.composer.observation;
    return chat.runtime.pendingQuestion != null &&
        !chat.answeringQuestion &&
        !chat.runtime.offline &&
        !chat.runtime.reconnecting &&
        !switching &&
        !work.saving &&
        !work.sending &&
        !work.preparing &&
        work.editing == null &&
        work.attachments.isEmpty &&
        work.references.isEmpty &&
        work.text.trim().isNotEmpty;
  }

  Future<void> answerWithComposer(ProfileChat chat) async {
    _commandOwner(chat);
    if (!canAnswerWithComposer(chat)) return;
    final work = chat.composer.observation;
    final question = chat.runtime.questions!;
    chat._answeringQuestion = true;
    _changed();
    try {
      if (await _clarify(chat, work.text.trim(), expectedRequest: question)) {
        await chat.composer.finishCommand(work.revision);
      }
    } finally {
      chat._answeringQuestion = false;
      _changed();
    }
  }

  Future<void> _expireClarification(
    ProfileChat chat,
    ProfileWorkspaceData resource,
    String requestId,
    execution.ChatRuntimeAnswer capture,
  ) async {
    if (capture.runtimeId != chat.runtime.runtimeId ||
        chat.runtime.pendingQuestion?.requestId != requestId) {
      return;
    }
    chat._runtime.closeQuestion(requestId);
    _changed();
    await reconnect(resource.scope);
  }

  final _clarifyActivityInFlight = <(ProfileSessionKey, String)>{};

  /// Reports active user input on a pending clarify prompt so Hermes resets its
  /// question timeout. Throttled at the card and guarded against overlapping
  /// requests; unsupported or refused calls are ignored silently.
  Future<void> reportClarifyActivity(
    ProfileChat chat,
    String requestId,
  ) async {
    if (_closed || requestId.isEmpty) return;
    final pending = chat.runtime.pendingQuestion;
    if (pending == null ||
        pending.requestId != requestId ||
        chat.answeringQuestion) {
      return;
    }
    final runtimeId = chat.runtime.runtimeId;
    if (runtimeId.isEmpty) return;
    final key = (chat.key, requestId);
    if (!_clarifyActivityInFlight.add(key)) return;
    try {
      final resource = _resources[chat._key.workspace];
      if (resource == null ||
          !identical(resource._chats[chat._key.sessionId], chat) ||
          chat.runtime.offline) {
        return;
      }
      final result = await resource.gateway.call('clarify.activity', {
        'session_id': runtimeId,
        'request_id': requestId,
      });
      if (_closed ||
          chat.runtime.runtimeId != runtimeId ||
          chat.runtime.pendingQuestion?.requestId != requestId) {
        return;
      }
      if (result['status'] == 'ok' &&
          chat._runtime.renewClarification(requestId)) {
        _changed();
      }
    } catch (_) {
      // Older gateways without `clarify.activity` (-32601), expired prompts, or
      // transient network drops must never disrupt typing or show an error.
    } finally {
      _clarifyActivityInFlight.remove(key);
    }
  }

  void dismissExpiredClarification(ProfileChat chat) {
    if (_closed) return;
    chat._runtime.dismissExpiredClarification();
    _changed();
  }

  Future<bool> _clarify(
    ProfileChat chat,
    String? answer, {
    ChatQuestions? expectedRequest,
  }) async {
    final resource = _commandOwner(chat);
    final nativeGeneration = chat.runtime.questions?.nativeGeneration;
    final question = chat.runtime.pendingQuestion;
    final capture = chat._runtime.beginQuestionAnswer(expectedRequest);
    if (capture == null || question == null) return false;
    if (nativeGeneration != null) {
      _requireNativePromptAuthority(
        resource.gateway,
        capture.runtimeId,
        nativeGeneration,
        restoredClarify: question.restored,
      );
      final result = await resource.gateway.call('clarify.respond', {
        'session_id': capture.runtimeId,
        'execution_generation': nativeGeneration,
        'prompt_id': question.requestId,
        'answer': answer ?? '',
      });
      if (result['prompt_id'] != question.requestId ||
          !{'resolved', 'already_resolved'}.contains(result['status'])) {
        throw StateError('The clarification response was not confirmed.');
      }
      if (capture.runtimeId != chat.runtime.runtimeId) return false;
      if (result['status'] == 'already_resolved') {
        chat._runtime.settleNativePrompt(
          'clarify',
          question.requestId,
          nativeGeneration,
        );
        _changed();
        return false;
      }
      chat._runtime.finishQuestionAnswer(
        capture,
        answer: answer ?? '',
        remaining: null,
      );
      _changed();
      return true;
    }
    final batch = question.questionId != null;
    _commandOwner(chat);
    final result = await resource.gateway.call(
      batch ? 'clarify.lock' : 'request.answer',
      batch
          ? {
              'request_id': question.requestId,
              'answer': answer,
              'question_id': question.questionId,
            }
          : {
              'id': question.requestId,
              'result': {'answer': answer ?? ''},
            },
    );
    if (result['status'] == 'expired') {
      // This receipt closes the whole request, even if another surface has
      // advanced its batch. It cannot close a different request or runtime.
      await _expireClarification(chat, resource, question.requestId, capture);
    } else {
      if (!capture.current) return false;
      chat._runtime.finishQuestionAnswer(
        capture,
        answer: answer ?? '',
        remaining: result['remaining'] is List
            ? (result['remaining'] as List).whereType<String>().toList()
            : null,
      );
    }
    _changed();
    return result['status'] != 'expired';
  }

  Future<void> respondSensitivePrompt(
    ProfileChat chat,
    String value, {
    required GatewaySensitivePromptRequest expectedRequest,
  }) async {
    final resource = _commandOwner(chat);
    final capture = chat._runtime.beginSecureAnswer(expectedRequest);
    final responseValue = expectedRequest.normalizeResponseValue(value);
    _changed();
    var accepted = false;
    try {
      _commandOwner(chat);
      await resource.gateway.respondToRequest(expectedRequest.requestId, {
        'value': responseValue,
      });
      accepted = true;
    } finally {
      chat._runtime.finishSecureAnswer(capture, accepted: accepted);
      _changed();
    }
  }

  void _applyTodoSnapshot(
    ProfileChat chat,
    dynamic value, {
    bool live = false,
  }) {
    final snapshot = GatewayTodoSnapshot.parse(value);
    if (snapshot == null) return;
    chat._taskState.observe(
      snapshot,
      liveTurn: live && chat.runtime.executionActive
          ? chat._runtime.turnRevision
          : null,
    );
  }

  void _mergeChild(
    ProfileChat chat,
    List<GatewaySubagentActivity> next,
    GatewaySubagentActivity update,
    int turn, {
    bool snapshot = false,
  }) {
    final index = next.indexWhere((item) => item.id == update.id);
    final previous = index < 0 ? null : next[index];
    if (previous != null && previous.differsFrom(update)) {
      chat._retiredSubagents.add(previous.run);
      chat._subagentCompletionTurns.remove(previous.run);
    }
    final merged = previous?.merge(update, snapshot: snapshot) ?? update;
    if (index < 0) {
      next.add(merged);
    } else {
      next[index] = merged;
    }
    if (merged.isTerminal) {
      chat._subagentCompletionTurns.putIfAbsent(merged.run, () => turn);
    }
  }

  void _upsertSubagent(
    ProfileChat chat,
    String eventType,
    Map<String, dynamic> data,
  ) {
    final update = GatewaySubagentActivity.fromGatewayEvent(eventType, data);
    if (update == null) return;
    final next = List<GatewaySubagentActivity>.from(chat._subagents);
    if (chat._retiredSubagents.contains(update.run)) return;
    _mergeChild(chat, next, update, chat._runtime.turnRevision);
    chat._subagents = next;
    chat._unconfirmedSubagentIds.remove(update.id);
    chat._subagentsRevision++;
    chat._subagentsError = null;
  }

  static bool _eventTargetsProfile(
    Map<String, dynamic> data,
    String profileName,
  ) {
    final names = data['profiles'];
    if (names is List && names.isNotEmpty) {
      return names.contains(profileName);
    }
    final single = data['profile'];
    if (single is String && single.trim().isNotEmpty) {
      return single.trim() == profileName;
    }
    return true;
  }

  void _event(ProfileWorkspaceData resource, StreamEvent event) {
    if (_closed) return;
    if (event.type == 'provider.auth.changed') {
      final profile = resource.scope.profileName;
      if (!_eventTargetsProfile(event.data, profile)) return;
      final parsed = _providerAuthHealth.applyChangedPayload(
        event.data,
        profile: profile,
      );
      if (parsed != null) {
        _onProviderAuthChanged?.call(
          connection.id,
          parsed,
          profileName: profile,
        );
      }
      return;
    }
    if (event.type == 'model_catalog.changed') {
      final profile = resource.scope.profileName;
      if (!_eventTargetsProfile(event.data, profile)) return;
      resource.gateway.modelCatalog.invalidate();
      _changed(saveReading: false);
      return;
    }
    if (event.type == 'skills.changed') {
      final profile = resource.scope.profileName;
      if (!_eventTargetsProfile(event.data, profile)) return;
      resource._commandCatalogGeneration++;
      resource._commandCatalog = null;
      _composerChanges.notifyListeners();
      _changed(saveReading: false);
      return;
    }
    if (event.type == 'sessions.changed' || event.type == 'projects.changed') {
      final sessions = event.type == 'sessions.changed';
      if (sessions && onAttention != null) {
        unawaited(_groupNotifications.refresh());
        _observeNotificationSessionNotice(event.data);
        unawaited(_scheduleNotificationReconciliation(resource));
      }
      final names = event.data['profiles'];
      final profile = resource.scope.profileName;
      if (names is List && names.isNotEmpty && !names.contains(profile)) {
        return;
      }
      if (sessions) {
        _scheduleInboxNotificationCheck(resource);
        if (_sessionNoticeKeepsProjectMembership(resource, event.data)) return;
      }
      _invalidateProjectMembership(resource);
      return;
    }
    final chat = resource._chats.values
        .where((c) => c.runtime.runtimeId == event.sessionId)
        .firstOrNull;
    if (chat == null || resource.blocksSession(chat._key.sessionId)) return;
    if (!resource.gateway.canonical.event(event)) {
      if (resource.gateway.canonical.needsSnapshot(chat.runtime.runtimeId) &&
          !resource._reconnecting) {
        unawaited(_recoverCanonicalSnapshot(chat));
      }
      return;
    }
    // Only facts a resume snapshot can replace invalidate its read. Independent
    // usage/control/review observations must not hold execution in recovery.
    if (event.data['turn_id'] is String &&
        !((event.type == 'message.complete' || event.type == 'turn.end') &&
            isContentRefusedCompletion(event.data))) {
      chat.reading.observeReplyAdmission(
        event.envelope['admission_id'],
        turn: event.data['turn_id'],
      );
    }
    final compactingBefore = chat.runtime.compacting;
    chat._runtime.observeEvent(event.type, event.data);
    final activityBefore = chat.runtime.mainActivity;
    final statusBefore = chat.runtime.execution;
    final completionEvent =
        CompletionDiagnostics.enabled &&
        (event.type == 'message.complete' || event.type == 'turn.end');
    final completionWasBusy =
        completionEvent && chat.runtime.blocksTurnAdmission;
    final completionStarted = CompletionDiagnostics.enabled && completionEvent
        ? CompletionDiagnostics.start()
        : 0;
    switch (event.type) {
      case 'connection.request':
        _observeConnectionOperation(chat, event.data);
      case 'connection.update':
        _observeConnectionOperation(chat, event.data, update: true);
      case 'session.updated':
        final updateStatus = event.data['status'];
        if (updateStatus == 'confirmation_required') {
          final confirmation = _parsePendingIntelligenceConfirmation(
            chat,
            event.data,
          );
          if (confirmation != null) {
            chat._pendingIntelligenceConfirmation = confirmation;
            chat._pendingIntelligence = ChatIntelligenceSelection(
              choice: ModelChoice(
                provider: confirmation.targetProvider,
                model: confirmation.targetModel,
              ),
              reasoningEffort:
                  confirmation.reasoningEffort ??
                  chat.pendingIntelligence?.reasoningEffort ??
                  chat.reasoningEffort ??
                  'medium',
              fastMode:
                  chat.pendingIntelligence?.fastMode ??
                  chat.fastMode ??
                  ChatFastMode.normal,
            );
            if (confirmation.committedModel != null) {
              _updateEffectiveRoute(
                chat,
                model: confirmation.committedModel,
                provider: confirmation.committedProvider,
              );
            }
            chat._intelligenceRevision++;
          } else {
            chat._runtime.reportError(
              'The next-turn model needs confirmation. Open Models to review the pending choice.',
            );
          }
          break;
        }
        if (updateStatus == 'deferred') {
          break;
        }
        if (updateStatus == 'refused') {
          chat._pendingIntelligence = null;
          chat._pendingIntelligenceConfirmation = null;
          chat._runtime.reportError(
            'The next-turn model choice could not be applied: ${event.data['reason'] ?? 'choose another model'}.',
          );
        }
        final routeChanged = _hydrateIntelligence(
          chat,
          {
            'info': {
              ...event.data,
              if (event.data.containsKey('effort'))
                'reasoning_effort': event.data['effort'],
            },
          },
          committedOperation: updateStatus == 'refused'
              ? null
              : event.data['operation']?.toString(),
        );
        if (routeChanged) unawaited(refreshContext(chat));
        unawaited(_observeModelControls(chat));
      case 'session.title':
        if (event.data['session_id'] == chat._key.sessionId) {
          _hydrateTitle(chat, event.data['title']);
        }
      case 'session.info':
        _observeCanonicalPending(chat);
        _observeReferenceWorkspace(chat, event.data);
        _hydrateIntelligence(chat, {'info': event.data});
        if (event.data.containsKey('side_tasks')) {
          _hydrateSideTasks(chat, event.data['side_tasks']);
        }
        if (event.data.containsKey('prompts')) {
          final generation = _owned(
            chat,
          ).gateway.canonical.session(chat.runtime.runtimeId)?.generation;
          if (generation != null) {
            chat._runtime.reconcileNativePrompts(
              event.data['prompts'],
              generation,
            );
          }
        }
        if (event.data.containsKey('open_requests')) {
          chat._runtime.reconcileOpenRequests(event.data['open_requests']);
        }
        // Canonical execution updates do not carry prompt inventory or a
        // transcript turn ID. Fence older completion reads when work resumes.
        if (event.data['running'] == true && !chat.runtime.executionActive) {
          chat._runtime.beginTurn(submitting: false);
          chat.reading.cancelReads();
        }
        chat._runtime.observeExecutionSnapshot(event.data);
        if (event.data['usage'] is Map) {
          _updateContext(chat, event.data['usage'] as Map);
        }
        // Cold resume can answer before the agent exists. Its ready event may
        // still have no measured usage; fetch the server's history estimate.
        if (event.data['lazy'] != true) {
          unawaited(refreshContext(chat));
        }
        if (!chat._sessionControlReadAttempted) {
          unawaited(refreshSessionControl(chat));
        }
      case 'session.control.update':
        final snapshot = SessionControlSnapshot.parse(event.data['control']);
        if (snapshot != null) {
          chat._sessionControl = snapshot;
          chat._sessionControlEventRevision++;
          chat._sessionControlReadAttempted = true;
          chat._sessionControlError = null;
        }
      case 'session.usage':
        _updateContext(chat, {
          if (event.data['usage'] is Map)
            ...Map<String, dynamic>.from(event.data['usage'] as Map),
          ...event.data,
        });
      case 'plugin.card':
        chat.reading.appendPluginCard(event.data);
      case 'message.start':
        final admissionId = event.envelope['admission_id'];
        final pending = resource.gateway.canonical
            .session(chat.runtime.runtimeId)
            ?.pending
            .where((row) => row.id == admissionId && row.queued)
            .firstOrNull;
        final rawDisplayKind = event.data['display_kind'] is String
            ? event.data['display_kind'] as String
            : null;
        final rawMessageUid =
            event.data['message_uid'] is String &&
                (event.data['message_uid'] as String).trim().isNotEmpty
            ? (event.data['message_uid'] as String).trim()
            : (event.data['turn_id'] is String &&
                      (event.data['turn_id'] as String).trim().isNotEmpty
                  ? (event.data['turn_id'] as String).trim()
                  : null);
        if (event.data['user_prompt_deferred'] == true ||
            event.data['user_prompt_batch'] == true) {
          chat._needsPostSettleHistoryRefresh = true;
        }
        if (pending != null && pending.text.isNotEmpty) {
          chat.reading.appendSubmittedPrompt(
            inputId: pending.inputId,
            text: pending.text,
            displayKind: rawDisplayKind,
            messageUid:
                rawDisplayKind == 'process_complete' ||
                    rawDisplayKind == 'async_delegation_complete'
                ? rawMessageUid
                : null,
            displayMetadata: event.data['display_text'] is String
                ? {'display_text': event.data['display_text']}
                : null,
          );
        }
        applyChatTranscriptEvent(
          runtime: chat._runtime,
          reading: chat.reading,
          type: event.type,
          data: event.data,
        );
      case 'message.delta':
      case 'message.interim':
      case 'tool.generating':
      case 'tool.start':
      case 'tool.progress':
      case 'tool.complete':
        if (event.type == 'tool.complete' &&
            const {
              'terminal',
              'process',
              'process_manage',
            }.contains(event.data['name'])) {
          _processToolSettled(chat);
        }
        applyChatTranscriptEvent(
          runtime: chat._runtime,
          reading: chat.reading,
          type: event.type,
          data: event.data,
        );
      case 'todo.updated':
        _applyTodoSnapshot(chat, event.data, live: true);
      case 'subagent.spawn_requested':
      case 'subagent.start':
      case 'subagent.thinking':
      case 'subagent.tool':
      case 'subagent.progress':
      case 'subagent.complete':
        _upsertSubagent(chat, event.type, event.data);
      case 'reasoning.delta':
      case 'reasoning.available':
        applyChatTranscriptEvent(
          runtime: chat._runtime,
          reading: chat.reading,
          type: event.type,
          data: event.data,
        );
      case 'review.summary':
        final sequence = event.envelope['seq'];
        final notice = event.data['text'] is String
            ? GatewayNotice.fromGatewayEvent(event.type, event.data)
            : null;
        final identity = '${chat.runtime.runtimeId}:$sequence';
        if (notice != null &&
            sequence is int &&
            sequence > 0 &&
            !chat._reviewNotices.any(
              (existing) => existing.identity == identity,
            )) {
          chat._reviewNotices.add((notice: notice, identity: identity));
          chat.reading.appendReviewNotice(
            identity: identity,
            text: 'review:${notice.text}',
            timestamp: event.data['timestamp'] is num
                ? event.data['timestamp'] as num
                : null,
          );
          if (chat._reviewNotices.length > _maxReviewNotices) {
            final removed = chat._reviewNotices.removeAt(0);
            chat.reading.retireReviewNotice(removed.identity);
          }
        }
      case 'btw.complete':
        _completeTaskDelivery(
          chat,
          SideQuestionDeliveryKind.sideQuestion,
          event.data,
          skipBlankResult: true,
        );
      case 'background.complete':
        _completeTaskDelivery(
          chat,
          SideQuestionDeliveryKind.backgroundTask,
          event.data,
        );
      case 'approval.request':
      case 'clarify.request':
        _receiveNativePrompt(chat, event.data);
      case 'approval.settled':
      case 'clarify.settled':
        final promptId = event.data['prompt_id'];
        final generation = event.data['execution_generation'];
        final reason = event.data['reason'] is String
            ? event.data['reason'] as String
            : null;
        if (promptId is String && generation is int) {
          chat._runtime.settleNativePrompt(
            event.type.split('.').first,
            promptId,
            generation,
            reason: reason,
          );
          if (event.type == 'approval.settled') {
            _pruneApprovalAudits(chat);
            _maybeAutoAuditApproval(chat);
          }
        }
      case 'approval':
        _receiveApproval(chat, event.data);
        unawaited(_refreshApprovals(chat));
      case 'clarify':
        chat._runtime.receiveQuestions(event.data);
        _notify(
          chat,
          ChatNotificationContent.input(
            chat.runtime.pendingQuestion?.question ?? '',
          ),
          eventId: _notificationEventId(event.data),
        );
      case 'request.cancel':
        chat._runtime.cancelRequest(event.data);
        _pruneApprovalAudits(chat);
        _maybeAutoAuditApproval(chat);
      case 'sudo':
      case 'secret':
      case 'vault.unlock_prompt':
      case 'vault.save_login':
      case 'vault.code':
        final request = GatewaySensitivePromptRequest.fromEventData(
          kind: switch (event.type) {
            'sudo' => GatewaySensitivePromptKind.sudo,
            'secret' => GatewaySensitivePromptKind.secret,
            'vault.unlock_prompt' => GatewaySensitivePromptKind.vaultUnlock,
            'vault.save_login' => GatewaySensitivePromptKind.vaultSaveLogin,
            _ => GatewaySensitivePromptKind.vaultCode,
          },
          data: event.data,
        );
        if (request != null) {
          chat._runtime.receiveSecure(request);
          _notify(
            chat,
            ChatNotificationContent.secureInput,
            eventId: _notificationEventId(event.data),
          );
        }
      case 'message.complete':
      case 'turn.end':
        chat.reading.observeVoiceCompletion(event.data);
        final completionText = chat.reading.completionText(event.data);
        for (final voice
            in _liveVoiceChats[chat] ??
                const <_WorkspaceLiveVoiceConversation>{}) {
          voice.observeCompletion(
            event.envelope['admission_id'],
            completionText,
          );
        }
        if (chat.runtime.blocksTurnAdmission) {
          unawaited(
            _settle(
              resource,
              chat,
              event.data,
              admission: event.envelope['admission_id'],
            ).catchError((Object e) {
              chat._runtime.reportError(e.toString());
              _changed();
            }),
          );
        } else if (chat._needsPostSettleHistoryRefresh) {
          chat._needsPostSettleHistoryRefresh = false;
          unawaited(refreshHistory(chat));
        }
      case 'error':
      case 'turn.error':
        chat.reading.retireReply();
        chat._runtime.failTurn(
          event.data['message']?.toString() ?? 'Turn failed',
          executionGeneration: resource.gateway.canonical
              .session(chat.runtime.runtimeId)
              ?.generation,
        );
        _notify(
          chat,
          ChatNotificationContent.failed,
          eventId: _notificationEventId(event.data),
        );
        unawaited(_journal().catchError((Object _) {}));
    }
    if (event.type == 'message.delta' || event.type == 'reasoning.delta') {
      _streamChanged(
        chat,
        immediate:
            chat.runtime.compacting != compactingBefore ||
            chat.runtime.mainActivity != activityBefore ||
            chat.runtime.execution != statusBefore,
      );
    } else {
      _changed(browserChat: chat._key);
    }
    if (CompletionDiagnostics.enabled && completionEvent) {
      CompletionDiagnostics.finish(
        event.type == 'message.complete'
            ? 'controller.message_complete_sync'
            : 'controller.turn_end_sync',
        completionStarted,
        values: {'wasBusy': completionWasBusy ? 1 : 0},
      );
    }
  }

  Future<void> _settle(
    ProfileWorkspaceData resource,
    ProfileChat chat,
    Map<String, dynamic> completion, {
    Object? admission,
  }) async {
    _pendingCompletions++;
    final privateWorker = chat.source == 'bot_room';
    if (privateWorker) _pendingPrivateCompletions++;
    try {
      await _settleTurn(resource, chat, completion, admission: admission);
    } finally {
      _pendingCompletions--;
      if (privateWorker) _pendingPrivateCompletions--;
      _changed(browserChat: chat._key);
    }
  }

  Future<void> _settleTurn(
    ProfileWorkspaceData resource,
    ProfileChat chat,
    Map<String, dynamic> completion, {
    Object? admission,
  }) async {
    final refused = isContentRefusedCompletion(completion);
    if (refused &&
        chat.reading.isSupersededReplyCompletion(completion, admission)) {
      return;
    }
    final handoffStarted = CompletionDiagnostics.enabled
        ? CompletionDiagnostics.start()
        : 0;
    final turnGeneration = chat._runtime.turnRevision;
    final navigationGeneration = _navigationGeneration;
    bool isCurrentTurn() => chat._runtime.turnRevision == turnGeneration;
    final rawContinued = completion['continued_session_id'];
    final continuedSessionId =
        rawContinued is String &&
            rawContinued.trim().isNotEmpty &&
            rawContinued.trim() != chat._key.sessionId &&
            rawContinued.trim() != chat.runtime.runtimeId
        ? rawContinued.trim()
        : null;
    final failed = completion['status'] == 'error';
    final cancelled = completion['status'] == 'interrupted';
    final turnFailure = TurnFailure.fromCompletion(completion);
    final failure = failed ? turnFailure?.message ?? 'Turn failed' : null;
    chat._runtime.completeTurn(
      failed: failed,
      cancelled: cancelled,
      error: failure,
      failure: turnFailure,
      executionGeneration: resource.gateway.canonical
          .session(chat.runtime.runtimeId)
          ?.generation,
    );
    if ((failed || cancelled) && chat.composer.observation.queue.isNotEmpty) {
      chat.composer.recordRuntimeFailure();
    }
    final finalText = chat.reading.completionText(completion);
    final excerptStarted = CompletionDiagnostics.enabled
        ? CompletionDiagnostics.start()
        : 0;
    final notificationContent = failed
        ? turnFailure == null
              ? ChatNotificationContent.failed
              : ChatNotificationContent.failure(turnFailure)
        : cancelled
        ? ChatNotificationContent.stopped
        : ChatNotificationContent.reply(finalText);
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.finish(
        'controller.notification_content_sync',
        excerptStarted,
        values: {'reply': !failed && !cancelled ? 1 : 0},
      );
    }
    final notification = _notification(
      chat,
      notificationContent,
      eventId: _notificationEventId(completion),
      focus: NotificationFocus(
        failed || cancelled || finalText.trim().isEmpty ? 'status' : 'answer',
        _notificationEventId(completion) ??
            '${chat.runtime.runtimeId}:${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    if (refused) {
      chat.reading.refuseReply(completion, admission: admission);
      chat._runtime.finishActivity();
    } else if (finalText.isNotEmpty) {
      chat.reading.appendAssistant(
        finalText,
        turnGeneration: chat._runtime.turnRevision,
        reasoning: completion['reasoning'] is String
            ? completion['reasoning'] as String
            : '',
        persistedTurn: completion['persisted_turn'],
        responsePreviewed: completion['response_previewed'] == true,
        responseTransformed: completion['response_transformed'] == true,
        responseReused:
            !failed && !cancelled && completion['response_reused'] == true,
      );
    }
    chat.reading.retireReply();
    chat.reading.updateStreaming('');
    // The received result is authoritative before optional history/list/project
    // enrichment. Publish it now so a held read cannot delay another chat's cue.
    if (!failed &&
        !cancelled &&
        finalText.trim().isNotEmpty &&
        SessionVisibility.chats.includes(chat.source) &&
        chat.reading.messages.isNotEmpty &&
        _recentUnreadAnswer([chat.reading.messages.last], null) == true) {
      // The first answer may have no saved-message observation yet. Refine the
      // existing scoped row cache from this received fact before enrichment.
      final before =
          _recentSessionRows[chat.key] ??
          resource._sessions
              .where((row) => row['id'] == chat.key.sessionId)
              .firstOrNull;
      _recentSessionRows[chat.key] = {
        ...?before,
        'id': chat.key.sessionId,
        'unread': true,
      };
    }
    if (failed ||
        cancelled ||
        chat.composer.observation.queue.isEmpty ||
        chat.composer.observation.hasPausedQueue) {
      _deliverNotification(chat, notification);
    }
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.finish(
        'controller.completion_handoff_sync',
        handoffStarted,
        values: {'rows': chat.reading.messages.length},
      );
    }
    final historyStarted = CompletionDiagnostics.enabled
        ? CompletionDiagnostics.start()
        : 0;
    try {
      await refreshHistory(chat);
      chat._needsPostSettleHistoryRefresh = false;
      if (CompletionDiagnostics.enabled) {
        CompletionDiagnostics.finish(
          'controller.completion_history_wall',
          historyStarted,
        );
      }
      if (!isCurrentTurn()) return;
      if (chat.reading.historyError != null) {
        throw StateError('History refresh failed');
      }
      chat._runtime.finishActivity();
      if (!switching) await _refreshSessions(resource);
      if (!isCurrentTurn()) return;
      try {
        resource._projects = _readonlyWorkspaceRows(
          await resource.gateway.projects(),
        );
        if (!isCurrentTurn()) return;
        final selectedId = resource._selectedProject?['id'];
        if (selectedId != null) {
          resource._selectedProject = _readonlyOptionalWorkspaceRow(
            resource._projects
                    .where((project) => project['id'] == selectedId)
                    .firstOrNull ??
                resource._selectedProject,
          );
        }
        resource._projectsError = null;
      } catch (_) {
        resource._projectsError = 'Could not refresh projects.';
      }
      final project = resource._selectedProject;
      if (project != null) await _loadProject(resource, project);
      if (!isCurrentTurn()) return;
    } catch (_) {
      if (!isCurrentTurn()) return;
      if (!refused) {
        chat._runtime.reportError(
          failure ??
              'Turn finished. History refresh failed; reconnect to reload.',
        );
      }
    }
    if ((failed || cancelled) && chat.composer.observation.queue.isNotEmpty) {
      await chat.composer.saveWork();
    }
    await _journal();
    if (!isCurrentTurn()) return;
    if (!failed && !cancelled) {
      if (continuedSessionId != null) {
        if (!_closed &&
            !switching &&
            visible &&
            _navigationGeneration == navigationGeneration &&
            identical(_current, resource) &&
            identical(_current?.chat, chat)) {
          _changed();
          unawaited(
            openSession(
              ProfileSessionKey(resource.scope, continuedSessionId),
            ).catchError((_) => null),
          );
          return;
        }
      } else {
        unawaited(_drainQueuedPrompts(chat));
      }
    }
    _changed();
  }

  String? _notificationEventId(Map<String, dynamic> data) {
    final value = data['mobile_push_event_id'];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  ProfileNotification _notification(
    ProfileChat chat,
    ChatNotificationContent content, {
    String? eventId,
    NotificationFocus? focus,
  }) => ProfileNotification(
    key: chat._key,
    title: chat._title,
    connectionLabel: connection.label,
    content: content,
    eventId: eventId,
    focus: focus,
  );

  void _notifyRecoveredResult(ProfileChat chat) {
    if (chat.runtime.execution == ChatExecution.failed) {
      final failure = chat.runtime.failure;
      _notify(
        chat,
        failure == null
            ? ChatNotificationContent.failed
            : ChatNotificationContent.failure(failure),
      );
      return;
    }
    if (chat.runtime.execution == ChatExecution.cancelled) {
      _notify(chat, ChatNotificationContent.stopped);
      return;
    }
    if (chat.reading.historyError != null) return;
    final answer = _latestVisibleAnswer(chat.reading.messages);
    if (answer == null) {
      if (notificationResultFor?.call(chat._key)?.kind == 'answer') return;
      _notify(chat, ChatNotificationContent.updated);
      return;
    }
    final id = answer['id'];
    _notify(
      chat,
      ChatNotificationContent.reply(answerMessageText(answer)),
      focus: NotificationFocus(
        'answer',
        id is int
            ? '${chat.runtime.runtimeId}:$id'
            : '${chat.runtime.runtimeId}:${DateTime.now().microsecondsSinceEpoch}',
        messageId: id is int ? id : null,
      ),
    );
  }

  void _notify(
    ProfileChat chat,
    ChatNotificationContent content, {
    String? eventId,
    NotificationFocus? focus,
  }) {
    // Hosted discussion workers are private implementation sessions. Their
    // answers and approvals belong to the room, never a UUID-titled chat alert.
    if (chat.source == 'bot_room') return;
    if (content.category == ChatNotificationCategory.inputNeeded) {
      _publishNotificationInputs(chat, alert: true);
    }
    final target =
        focus ??
        NotificationFocus(
          'status',
          eventId ??
              '${chat.runtime.runtimeId}:${DateTime.now().microsecondsSinceEpoch}',
        );
    _deliverNotification(
      chat,
      _notification(chat, content, eventId: eventId, focus: target),
    );
  }

  void _deliverNotification(
    ProfileChat chat,
    ProfileNotification notification,
  ) {
    // Live completion reaches this boundary directly, without _notify. Keep
    // private workers silent across both live and recovered delivery paths.
    if (chat.source == 'bot_room' ||
        (!notification.content.needsAttention &&
            notification.focus?.kind != 'side' &&
            notification.focus?.kind != 'background' &&
            _isBotExchangeReply(chat))) {
      return;
    }
    if (notification.focus != null &&
        notification.content.category != ChatNotificationCategory.inputNeeded) {
      chat.reading.recordNotificationResult(notification.focus);
      if (notification.focus!.kind == 'answer') {
        final messageId = notification.focus!.messageId;
        if (messageId != null) {
          _recordNotifiedAnswerId(chat._key, messageId);
        }
      }
    }
    if (visible &&
        _current?.chat == chat &&
        !notification.content.needsAttention) {
      // Suppress the new alert, but keep an already-visible notice current.
      if (onNotificationInputs == null) return;
      notification = ProfileNotification(
        key: notification.key,
        title: notification.title,
        connectionLabel: notification.connectionLabel,
        content: notification.content,
        eventId: notification.eventId,
        focus: notification.focus,
        alert: false,
      );
    }
    _enqueueAttentionNotification(notification);
  }

  void _enqueueAttentionNotification(ProfileNotification notification) {
    final callback = onAttention;
    if (callback != null) {
      _pendingNotifications++;
      _changed();
      unawaited(
        Future<void>.sync(
          () => callback(notification),
        ).catchError((Object _) {}).whenComplete(() {
          _pendingNotifications--;
          _changed();
        }),
      );
    }
  }

  /// Observes finished routine Inbox deliveries for [scope]. The first read
  /// seeds a quiet baseline so launch/reconnect never replays history; any
  /// newly finished unread delivery afterward fires a native Inbox alert.
  void _observeInboxNotifications(
    WorkspaceScope scope,
    List<ProfileInboxItem> inbox,
  ) {
    final baseline = _inboxNotifiedBaseline[scope];
    if (baseline == null) {
      _inboxNotifiedBaseline[scope] = {
        for (final item in inbox)
          if (!item.running) item.sessionId,
      };
      return;
    }
    for (final item in inbox) {
      if (item.running) continue;
      final isNew = baseline.add(item.sessionId);
      if (!isNew || !item.unread || onAttention == null) continue;
      final key = ProfileSessionKey(scope, item.sessionId);
      final suppressAlert = visible && _current?.chat?._key == key;
      _enqueueAttentionNotification(
        ProfileNotification(
          key: key,
          title: item.title,
          connectionLabel: connection.label,
          content: ChatNotificationContent.inboxResult(item.preview),
          eventId: 'inbox:${item.sessionId}',
          focus: NotificationFocus('inbox', item.sessionId),
          alert: !suppressAlert,
        ),
      );
    }
  }

  void _scheduleInboxNotificationCheck(ProfileWorkspaceData resource) {
    if (_closed || onAttention == null) return;
    final scope = resource.scope;
    if (_inboxNotificationChecks.containsKey(scope)) {
      _inboxNotificationRecheck.add(scope);
      return;
    }
    late final Future<void> run;
    run =
        (() async {
          do {
            _inboxNotificationRecheck.remove(scope);
            await _checkProfileInboxNotifications(resource);
          } while (_inboxNotificationRecheck.contains(scope) &&
              !_closed &&
              onAttention != null);
        })().whenComplete(() {
          if (identical(_inboxNotificationChecks[scope], run)) {
            _inboxNotificationChecks.remove(scope);
          }
          _inboxNotificationRecheck.remove(scope);
        });
    _inboxNotificationChecks[scope] = run;
    unawaited(run);
  }

  Future<void> _checkProfileInboxNotifications(
    ProfileWorkspaceData resource,
  ) async {
    if (_closed) return;
    final capturedReadVersion = _inboxReadVersion;
    final inbox = await _readRecentsInbox(
      resource.scope,
      canRead: () => !_closed,
    );
    if (_closed || inbox == null) return;
    final scope = resource.scope;
    final items = {
      for (final item in inbox) ProfileSessionKey(scope, item.sessionId): item,
    };
    var changed = false;
    final removedKeys = [
      for (final key in _recentInbox.keys)
        if (key.workspace == scope && !items.containsKey(key)) key,
    ];
    if (removedKeys.isNotEmpty) {
      for (final key in removedKeys) {
        _recentInbox.remove(key);
      }
      changed = true;
    }
    for (final MapEntry(key: key, value: item) in items.entries) {
      if ((_inboxArchivedVersions[key] ?? 0) > capturedReadVersion) continue;
      if ((_inboxReadVersions[key] ?? 0) > capturedReadVersion) continue;
      final previous = _recentInbox[key];
      if (previous == null ||
          previous.jobId != item.jobId ||
          previous.title != item.title ||
          previous.preview != item.preview ||
          previous.unread != item.unread ||
          previous.running != item.running ||
          previous.failed != item.failed ||
          previous.supportsArchive != item.supportsArchive ||
          previous.deliveredAt != item.deliveredAt) {
        _recentInbox[key] = item;
        changed = true;
      }
      final chat = _resources[scope]?._chats[key.sessionId];
      if (chat != null &&
          chat._inboxReading &&
          chat._inboxRunActive != item.running) {
        chat._inboxRunActive = item.running;
        changed = true;
      }
    }
    _inboxArchivedVersions.removeWhere(
      (key, version) =>
          key.workspace == scope &&
          version <= capturedReadVersion &&
          !items.containsKey(key),
    );
    _observeInboxNotifications(scope, inbox);
    if (changed) {
      _changed();
    }
  }

  Future<void> _scheduleNotificationReconciliation(
    ProfileWorkspaceData resource, {
    ProfileDiscovery? discovery,
  }) {
    if (_closed || onAttention == null) return Future<void>.value();
    if (_notificationReconciliation != null) {
      _notificationReconcileAgain = true;
      return _notificationReconciliation!;
    }
    _notificationReconciliation =
        (() async {
          var nextDiscovery = discovery;
          do {
            _notificationReconcileAgain = false;
            await _reconcileNotificationActivity(
              resource,
              discovery: nextDiscovery,
            );
            nextDiscovery = null;
          } while (_notificationReconcileAgain && !_closed);
        })().whenComplete(() {
          _notificationReconciliation = null;
        });
    return _notificationReconciliation!;
  }

  Future<void> _reconcileNotificationActivity(
    ProfileWorkspaceData source, {
    ProfileDiscovery? discovery,
  }) async {
    if (_closed || onAttention == null) return;
    final connectionEpoch = _notificationConnectionEpoch;
    final cachedActivity = _liveActivity;
    final turnGenerations = {
      for (final resource in _resources.values)
        for (final chat in resource._chats.values)
          chat: chat._runtime.turnRevision,
    };
    try {
      final profiles = discovery ?? await source.gateway.discover();
      if (discovery == null &&
          !_closed &&
          _adoptDiscovery(profiles) &&
          _initialized) {
        _changed(saveReading: false);
      }
      unawaited(_refreshDetachedWork(source, discovery: profiles));
      if (_closed) return;
      final response = await source.gateway.call('session.active_list');
      if (response['sessions'] is! List) {
        throw const FormatException('Missing active sessions');
      }
      final activeRows = ProfileGateway.records(response['sessions']);
      if (activeRows.length != (response['sessions'] as List).length) {
        throw const FormatException('Invalid active sessions');
      }
      final liveIdentities = <String, String>{};
      for (final row in activeRows) {
        final runtimeId = row['id'];
        final sessionId = row['session_key'];
        final status = row['status'];
        final lastActive = row['last_active'];
        final sideTasks = row['side_tasks_running'];
        if (runtimeId is! String ||
            runtimeId.isEmpty ||
            liveIdentities.containsKey(runtimeId) ||
            sessionId is! String ||
            sessionId.isEmpty ||
            status is! String ||
            (lastActive != null && lastActive is! num) ||
            (sideTasks != null && (sideTasks is! int || sideTasks < 0))) {
          throw const FormatException('Invalid active session');
        }
        liveIdentities[runtimeId] = sessionId;
      }
      if (_closed) return;
      // The stock list is complete and excludes finalized runtimes. Retiring
      // an absent watch does not claim a completed answer or clear a notice.
      // Validate the whole list first; failed/partial reads establish nothing.
      final retiredWorking = <ProfileSessionKey>{
        for (final entry in (_notificationSnapshot ?? const {}).entries)
          if (liveIdentities[entry.key] != entry.value.chat._key.sessionId &&
              entry.value.activity != _NotificationActivity.idle &&
              !_hasLoadedNotificationChat(
                entry.key,
                entry.value.chat._key.sessionId,
              ))
            entry.value.chat._key,
      };
      _notificationSnapshot?.removeWhere(
        (runtime, entry) => liveIdentities[runtime] != entry.chat.key.sessionId,
      );
      _backgroundChats = {
        for (final entry in _backgroundChats.entries)
          if (liveIdentities[entry.key] == entry.value.sessionId)
            entry.key: entry.value,
      };
      _uncertainNotificationRuntimes.retainAll(_backgroundChats.keys);

      final rows = <Map<String, dynamic>>[];
      final workingRuntimes = <String>{};
      for (final row in activeRows) {
        final runtimeId = row['id'] as String;
        final sessionId = row['session_key'] as String;
        final status = row['status'] as String;
        final sideTasks = row['side_tasks_running'] as int? ?? 0;
        final working = status == 'working' || sideTasks > 0;
        if (working) {
          workingRuntimes.add(runtimeId);
        }
        final loaded = _loadedNotificationChat(runtimeId, sessionId);
        if (loaded != null) {
          // An idle chat can be omitted when the socket reconnects from the
          // chat list. A later desktop turn therefore arrives first through
          // the global working snapshot, not through message.start.
          final remoteWorking = status == 'working';
          final localInputs = jsonEncode(
            _notificationInputs(loaded).map((input) => input.toJson()).toList(),
          );
          // Desktop can resolve input without sending request.cancel. A global
          // non-waiting snapshot is a reason to read the current request state,
          // not permission to discard a locally pending request on its own.
          final inputStateChanged =
              loaded.runtime.needsInput && (status == 'idle' || remoteWorking);
          final missedCompletion =
              loaded.runtime.execution == ChatExecution.running &&
              status == 'idle';
          if (!loaded.runtime.commandRunning &&
              !loaded.composer.observation.sending &&
              loaded._runtime.turnRevision == turnGenerations[loaded] &&
              ((!loaded.runtime.blocksTurnAdmission && remoteWorking) ||
                  inputStateChanged ||
                  missedCompletion)) {
            final generation = loaded._runtime.turnRevision;
            final previousStatus = loaded.runtime.execution;
            final owner = _resources[loaded._key.workspace]!;
            final read = _captureResume(owner, loaded);
            final resumed = await owner.gateway.resume(sessionId);
            if (_closed) return;
            // A live start, new input, answer or navigation can overtake it.
            if (read.current() &&
                loaded.runtime.runtimeId == runtimeId &&
                loaded._runtime.turnRevision == generation &&
                loaded.runtime.execution == previousStatus &&
                !loaded.runtime.commandRunning &&
                !loaded.composer.observation.sending &&
                localInputs ==
                    jsonEncode(
                      _notificationInputs(
                        loaded,
                      ).map((input) => input.toJson()).toList(),
                    )) {
              _hydrate(loaded, resumed);
              _readingSnapshotDirty = true;
              loaded._runtime.recovered();
              final continuation = _captureResume(
                owner,
                loaded,
                startRead: false,
              );
              await _journal();
              if (!continuation.current()) continue;
              if (missedCompletion && !loaded.runtime.blocksTurnAdmission) {
                await refreshHistory(loaded);
                if (!continuation.current()) continue;
                if (loaded.reading.historyError == null) {
                  loaded.reading.updateStreaming('');
                }
                _notifyRecoveredResult(loaded);
                await _drainQueuedPrompts(loaded);
              }
            }
          }
          continue;
        }
        final tracked = _notificationSnapshot?[runtimeId];
        final relevant =
            status == 'waiting' ||
            working ||
            status == 'idle' &&
                tracked != null &&
                tracked.chat._key.sessionId == sessionId;
        if (!relevant) continue;
        rows.add(row);
      }

      final sessionIds = rows
          .map((row) => row['session_key'] as String)
          .toSet();
      final profileNames = profiles.profiles.map((p) => p.name).toSet();
      final workingOwners = <String, WorkspaceScope>{};
      final requireOwnershipScan = <String>{};
      for (final row in rows) {
        final runtimeId = row['id'] as String;
        final sessionId = row['session_key'] as String;
        final known = _notificationSnapshot?[runtimeId];
        if (row['status'] != 'working' ||
            known == null ||
            known.activity != _NotificationActivity.running ||
            known.chat._key.sessionId != sessionId ||
            _uncertainNotificationRuntimes.contains(runtimeId) ||
            !profileNames.contains(known.chat._key.workspace.profileName)) {
          requireOwnershipScan.add(sessionId);
          continue;
        }
        final scope = known.chat._key.workspace;
        if (workingOwners[sessionId] case final previous?
            when previous != scope) {
          requireOwnershipScan.add(sessionId);
        }
        workingOwners[sessionId] = scope;
      }
      workingOwners.removeWhere((id, _) => requireOwnershipScan.contains(id));
      final ownership = await Future.wait(
        profiles.profiles.map((profile) async {
          final resource = _resource(profile.name);
          final matches = <String, Map<String, dynamic>>{};
          for (final sessionId in sessionIds) {
            // Reuse only a certain, still-working runtime's verified identity.
            // Read its metadata again, but leave unrelated profiles alone.
            // Input, completion and recovery retain full ownership validation.
            final knownOwner = workingOwners[sessionId];
            if (knownOwner != null && knownOwner != resource.scope) continue;
            final metadata = await resource.gateway.sessionMetadata(sessionId);
            if (metadata != null) matches[sessionId] = metadata;
          }
          return (resource: resource, matches: matches);
        }),
      );
      if (_closed) return;

      // This already-fetched snapshot also supersedes the list's earlier
      // activity read. Otherwise a resolved question can stay Needs input even
      // after the loaded chat has cleared it. Only update known identities;
      // missing/unknown rows are not evidence of completion, and a newer full
      // activity refresh must win over this in-flight reconciliation.
      var liveActivityChanged = false;
      if (identical(_liveActivity, cachedActivity)) {
        final reported = {
          for (final row in ProfileGateway.records(response['sessions']))
            (row['id'], row['session_key']): row,
        };
        final reconciled = List<ProfileLiveActivity>.unmodifiable([
          for (final item in cachedActivity)
            ..._reconciledActivity(
              item,
              reported[(item.runtimeId, item.sessionId)],
            ),
        ]);
        liveActivityChanged =
            reconciled.length != cachedActivity.length ||
            () {
              for (var i = 0; i < reconciled.length; i++) {
                final a = reconciled[i];
                final b = cachedActivity[i];
                if (a.runtimeId != b.runtimeId ||
                    a.sessionId != b.sessionId ||
                    a.state != b.state ||
                    a.sideTasksRunning != b.sideTasksRunning) {
                  return true;
                }
              }
              return false;
            }();
        _liveActivity = reconciled;
      }

      final next = <String, _NotificationSession>{};
      for (final row in rows) {
        final runtimeId = row['id'] as String;
        final sessionId = row['session_key'] as String;
        ProfileChat? chat;
        final savedOwners = ownership
            .where((owner) => owner.matches.containsKey(sessionId))
            .toList();
        if (savedOwners.length == 1) {
          final owner = savedOwners.single;
          final metadata = owner.matches[sessionId]!;
          final rawTitle = owner.matches[sessionId]?['title'];
          final title = rawTitle is String ? rawTitle.trim() : '';
          chat = _createChatRecord(
            key: ProfileSessionKey(owner.resource.scope, sessionId),
            runtimeId: runtimeId,
            title: title.isEmpty ? 'Hermes session' : title,
            source: metadata['source'] is String
                ? metadata['source'] as String
                : '',
          );
        }
        if (chat == null) continue;
        if (chat.source == 'bot_room') continue;
        final status = row['status'] as String;
        final sideTasks = row['side_tasks_running'] as int? ?? 0;
        final activity = status == 'waiting'
            ? _NotificationActivity.waiting
            : status == 'starting' || status == 'working' || sideTasks > 0
            ? _NotificationActivity.running
            : status == 'idle'
            ? _NotificationActivity.idle
            : null;
        if (activity == null) continue;
        next[runtimeId] = _NotificationSession(chat, activity);
      }

      final previous = _notificationSnapshot;
      // Retain verified unfinished identities until a corroborated observation
      // settles them. Ownership ambiguity and unknown/initializing states are
      // uncertainty, not completion. Absent runtimes were retired above.
      _notificationSnapshot = {...?previous};
      _backgroundChats = {..._backgroundChats};
      _uncertainNotificationRuntimes.addAll(_backgroundChats.keys);
      for (final entry in next.entries) {
        final before = previous?[entry.key];
        final after = entry.value;
        if (before != null && before.chat._key != after.chat._key) continue;
        if (after.activity == _NotificationActivity.idle) continue;
        _notificationSnapshot![entry.key] = after;
        _uncertainNotificationRuntimes.remove(entry.key);
        if (workingRuntimes.contains(entry.key)) {
          _backgroundChats[entry.key] = after.chat._key;
        } else {
          _backgroundChats.remove(entry.key);
        }
      }
      final baselineTargets = _notificationSessionBaselineTargets(
        profiles,
        activeScope: source.scope,
        initial: previous == null,
      );
      if (baselineTargets.isNotEmpty) {
        if (liveActivityChanged) {
          liveActivityChanged = false;
          _monitoringChanged();
        }
        await _seedNotificationSessionBaselines(
          baselineTargets,
          connectionEpoch,
        );
      }
      if (_closed || connectionEpoch != _notificationConnectionEpoch) return;
      if (previous == null) return;
      final handledSessions = <ProfileSessionKey>{};
      for (final entry in next.entries) {
        final before = previous[entry.key];
        final after = entry.value;
        if (before != null && before.chat._key != after.chat._key) continue;
        if (_hasLoadedNotificationChat(
          after.chat.runtime.runtimeId,
          after.chat._key.sessionId,
        )) {
          continue;
        }
        if (after.activity == _NotificationActivity.waiting &&
            before?.activity != _NotificationActivity.waiting) {
          await _loadNotificationInput(after.chat);
          if (_closed) return;
        } else if (after.activity == _NotificationActivity.idle &&
            before != null &&
            before.activity != _NotificationActivity.idle) {
          final owner = _resources[after.chat._key.workspace]!;
          try {
            final history = await owner.gateway.history(
              after.chat._key.sessionId,
              runtimeId: after.chat.runtime.runtimeId,
            );
            if (_closed ||
                _hasLoadedNotificationChat(
                  after.chat.runtime.runtimeId,
                  after.chat._key.sessionId,
                )) {
              continue;
            }
            after.chat.reading.installSavedHistory(
              answerHistoryRows(history.rows),
            );
          } catch (_) {
            // Keep this exact work pending for the next existing recovery or
            // activity observation; do not replace a useful reply with a guess.
            continue;
          }
          if (!_closed) {
            _notifyRecoveredResult(after.chat);
            handledSessions.add(after.chat._key);
            final metadata = ownership
                .where(
                  (item) => item.resource.scope == after.chat._key.workspace,
                )
                .firstOrNull
                ?.matches[after.chat._key.sessionId];
            final messageCount = metadata?['message_count'];
            if (messageCount is int) {
              _notificationSessionMessageCounts[after.chat._key] = messageCount;
            }
            _notificationSnapshot?.remove(entry.key);
            _backgroundChats.remove(entry.key);
            _uncertainNotificationRuntimes.remove(entry.key);
          }
        }
      }
      if (!_closed &&
          connectionEpoch == _notificationConnectionEpoch &&
          _pendingNotificationSessionChanges.isNotEmpty) {
        if (liveActivityChanged) {
          liveActivityChanged = false;
          _monitoringChanged();
        }
        await _reconcileNotificationSessionDeltas(
          profiles: profiles,
          activeRows: activeRows,
          retiredWorking: retiredWorking,
          handledSessions: handledSessions,
          connectionEpoch: connectionEpoch,
        );
      }
    } catch (_) {
      // A failed read cannot settle previously verified work. Preserve its
      // transition history; only a genuinely cold connection needs a baseline.
      _uncertainNotificationRuntimes.addAll(_backgroundChats.keys);
    } finally {
      _monitoringChanged();
    }
  }

  /// Adopt only the live request state; opening a conversation and loading its
  /// transcript remain separate user actions. Register before awaiting resume
  /// so a newer live request can overtake the snapshot safely.
  Future<void> _loadNotificationInput(ProfileChat candidate) async {
    final owner = _resources[candidate._key.workspace]!;
    final session = candidate._key.sessionId;
    final runtime = candidate.runtime.runtimeId;
    if (owner.blocksSession(session)) return;
    final existing = owner._chats[session];
    if (existing != null &&
        (existing._key != candidate._key ||
            !existing.runtime.offline ||
            existing.runtime.blocksTurnAdmission ||
            existing.runtime.opening ||
            _current?.chat == existing)) {
      return;
    }
    // Reading snapshots restore durable IDs, not current runtime IDs. Reuse the
    // cached object so its transcript and any navigation/draft references survive.
    final chat = existing ?? candidate;
    final previousRuntime = chat.runtime.runtimeId;
    final previousRecovery = chat.runtime.recovery;
    final previousLiveSessionConfirmed = chat.runtime.liveSessionConfirmed;
    owner._chats[session] = chat;
    // Bind the verified live runtime before resume so an overtaking event owns
    // live state on this same object. A failed unchanged read rolls both back.
    chat._runtime.bindProvisional(runtime);
    _pendingNotifications++;
    final generation = chat._runtime.turnRevision;
    final resumeGeneration = chat._runtime.resumeRevision;
    final status = chat.runtime.execution;
    final read = _captureResume(owner, chat);
    final runtimeRead = chat._runtime.captureRead(startRead: false);
    bool unchanged() =>
        read.current() &&
        identical(owner._chats[session], chat) &&
        chat.runtime.runtimeId == runtime &&
        chat._runtime.turnRevision == generation &&
        chat._runtime.resumeRevision == resumeGeneration &&
        !chat.runtime.opening &&
        chat.runtime.execution == status &&
        _notificationInputs(chat).isEmpty;
    void rollback() {
      if (existing == null) {
        chat.composer.cancelPreparation();
        owner._chats.remove(session);
        chat._runtime.dispose();
        chat.reading.dispose();
      } else {
        chat._runtime.rollbackProvisional(
          runtimeRead,
          runtimeId: previousRuntime,
          recovery: previousRecovery,
          liveSessionConfirmed: previousLiveSessionConfirmed,
        );
      }
      _notificationSnapshot?.remove(runtime);
    }

    try {
      final resumed = await owner.gateway.resume(session);
      if (_closed || owner.blocksSession(session)) return;
      if (!unchanged()) return;
      if (resumed['session_id'] != runtime ||
          owner.gateway.resumeDurableId(resumed) != session) {
        rollback();
        return;
      }
      _hydrate(chat, resumed);
      chat._runtime.recovered();
      if (_notificationInputs(chat).isEmpty) {
        // Resolution during the read does not justify deleting saved reading
        // state. Only discard an idle placeholder created solely by this read.
        if (existing == null && !chat.runtime.blocksTurnAdmission) {
          chat.composer.cancelPreparation();
          owner._chats.remove(session);
          chat._runtime.dispose();
          chat.reading.dispose();
        }
        return;
      }
      // This snapshot is an observed new request, not a reconnect baseline.
      // Publish before yielding: hydration also starts approval.pending, whose
      // completion calls _changed and would otherwise consume the input's
      // fingerprint quietly before this notification can alert.
      _notify(chat, ChatNotificationContent.input(''));
      await _journal();
    } catch (_) {
      // Failed reads roll back only our provisional runtime binding. A newer
      // event or navigation owns its state and must never be undone here.
      if (unchanged()) rollback();
      return;
    } finally {
      _pendingNotifications--;
    }
  }

  Iterable<ProfileLiveActivity> _reconciledActivity(
    ProfileLiveActivity item,
    Map<String, dynamic>? row,
  ) sync* {
    if (row == null ||
        !{'waiting', 'starting', 'working', 'idle'}.contains(row['status'])) {
      yield item;
      return;
    }
    final sideTasks = row['side_tasks_running'] as int? ?? 0;
    if (row['status'] == 'idle' && sideTasks == 0) return;
    yield ProfileLiveActivity(
      workspace: item.workspace,
      runtimeId: item.runtimeId,
      sessionId: item.sessionId,
      title: item.title,
      source: item.source,
      lastActive: (row['last_active'] as num?)?.toDouble() ?? item.lastActive,
      state: row['status'] == 'waiting'
          ? ProfileLiveActivityState.needsInput
          : ProfileLiveActivityState.running,
      sideTasksRunning: sideTasks,
    );
  }

  bool _hasLoadedNotificationChat(String runtimeId, String sessionId) =>
      _loadedNotificationChat(runtimeId, sessionId) != null;

  ProfileChat? _loadedNotificationChat(String runtimeId, String sessionId) =>
      _resources.values
          .expand((resource) => resource._chats.values)
          .where(
            (chat) =>
                chat.runtime.runtimeId == runtimeId &&
                chat._key.sessionId == sessionId,
          )
          .firstOrNull;

  void _scheduleReconnect(
    ProfileWorkspaceData resource, {
    bool silent = false,
  }) {
    if (_closed || resource._reconnecting) {
      return;
    }
    if (resource._retry != null) {
      if (!silent && !resource._recovering) {
        // Promote a pending silent background retry when transport actually drops.
        resource._retry!.cancel();
        resource._retry = null;
      } else {
        return;
      }
    }
    if (!silent) {
      resource._recovering = true;
      connectionStatus.waitForRecovery(resource.scope.profileName);
    }
    final delay = _recoveryDelay(resource._reconnectAttempt);
    logConnectionDiagnostic(
      'workspace.recovery_scheduled',
      details: {
        'connection': connection.id,
        'profile': resource.scope.profileName,
        'attempt': resource._reconnectAttempt + 1,
        'delay_ms': delay.inMilliseconds,
        'silent': silent,
      },
    );
    // Cap the delay, not the number of attempts: the network can return while
    // the user stays on this screen without another focus/connectivity event.
    resource._reconnectAttempt++;
    resource._retry = Timer(delay, () {
      resource._retry = null;
      unawaited(_reconnect(resource, allowSilent: silent));
    });
  }

  Future<void> reconnect(WorkspaceScope scope) async {
    final resource = _resources[scope];
    if (resource == null || _closed) return;
    await _reconnectResource(resource, allowSilent: false);
  }

  Future<void> _reconnectResource(
    ProfileWorkspaceData resource, {
    required bool allowSilent,
  }) async {
    if (_closed) return;
    _invalidateProjectMembership(resource);
    // A user retry or app resume doesn't wait for the next scheduled attempt.
    resource._retry?.cancel();
    resource._retry = null;
    resource._reconnectAttempt = 0;
    resource._reconnectError = null;
    await _reconnect(resource, allowSilent: allowSilent);
  }

  Future<void> _reconnect(
    ProfileWorkspaceData resource, {
    bool allowSilent = false,
  }) {
    // A notification tap must await recovery already started by another caller.
    if (resource._reconnectFuture case final pending?) return pending;
    final completion = Completer<void>();
    resource._reconnectFuture = completion.future;
    unawaited(() async {
      try {
        do {
          resource._restartReconnect = false;
          await _performReconnect(resource, allowSilent: allowSilent);
        } while (!_closed && resource._restartReconnect);
        completion.complete();
      } catch (error, stack) {
        completion.completeError(error, stack);
      } finally {
        resource._reconnectFuture = null;
      }
    }());
    return completion.future;
  }

  Future<void> _performReconnect(
    ProfileWorkspaceData resource, {
    bool allowSilent = false,
  }) async {
    if (_closed) return;
    // A retry of a recovery that visibly failed for this profile keeps showing
    // its progress to the end; background pending restoration on a live socket
    // must not hold the connection indicator or disable workspace actions.
    final retryingFailure = connectionStatus.hasFailedRecovery(
      resource.scope.profileName,
    );
    final silent =
        allowSilent && _isConnectionLiveForBackgroundRestore(resource);
    final stopwatch = Stopwatch()..start();
    resource._reconnecting = true;
    if (!silent) {
      resource._recovering = true;
      connectionStatus.beginRecovery(resource.scope.profileName);
    }
    logConnectionDiagnostic(
      'workspace.recovery_started',
      details: {
        'connection': connection.id,
        'profile': resource.scope.profileName,
        'attempt': resource._reconnectAttempt,
        'silent': silent,
      },
    );
    if (!silent) _changed();
    var retry = false;
    var releasedIndicator = false;
    var snapshotsRestored = false;
    var liveBackgroundRetry = false;
    final resumedChats = <ProfileChat>[];
    try {
      resource._authStatusRequestedForConnection = false;
      await resource.gateway.connect();
      if (_closed || resource._restartReconnect) return;
      final liveGeneration = resource._liveConnectionGeneration;
      // The WebSocket and handshake are live. Slow session.resume RPCs,
      // paginated transcript history reads, background pending-chat
      // restoration, and session-list refreshes can take many seconds on a
      // busy server; they must not hold the connection indicator on
      // "Reconnecting" while Server access and Live chat are already available.
      if (!silent &&
          !retryingFailure &&
          connectionStatus.liveAvailable(resource.scope.profileName)) {
        releasedIndicator = true;
        resource._recovering = false;
        resource._offlineSnapshot = false;
        connectionStatus.endRecovery(resource.scope.profileName);
        _changed();
      }
      _scheduleProviderAuthStatusRefresh(resource);
      final sessionsRefreshFuture = _refreshSessions(resource);
      sessionsRefreshFuture.ignore();
      final chatsToResume = <ProfileChat>[
        for (final chat in resource._chats.values.toList())
          if (!resource.blocksSession(chat._key.sessionId) &&
              !_unrestoredPending.contains(chat._key) &&
              (chat.runtime.blocksTurnAdmission ||
                  chat == resource.chat ||
                  chat.composer.observation.queue.isNotEmpty))
            chat,
      ];
      Future<
        ({
          ProfileChat chat,
          bool wasBusy,
          bool applied,
          ({bool Function() owned, bool Function() current}) read,
          ({bool Function() owned, bool Function() current}) continuation,
        })?
      >
      resumeSnapshot(ProfileChat chat) async {
        final wasBusy = chat.runtime.blocksTurnAdmission;
        final read = _captureResume(resource, chat);
        Map<String, dynamic>? result;
        try {
          result = await resource.gateway.resume(chat._key.sessionId);
        } on JsonRpcError catch (error) {
          if (!read.owned() || !read.current()) return null;
          if (_isDefinitivelyExpiredDraft(chat, error)) {
            await _replaceExpiredDraftRuntime(resource, chat);
          } else if (_isMissingSessionResume(error) &&
              chat.composer.observation.queue.isNotEmpty) {
            chat._runtime.installOfflineReading();
            chat._runtime.completeTurn(
              failed: true,
              cancelled: false,
              error: null,
            );
            chat.composer.recordRuntimeFailure();
            chat._runtime.reportError(
              'This conversation is no longer available. Your unsent messages are kept.',
            );
            await chat.composer.saveWork();
            return null;
          } else {
            rethrow;
          }
        } catch (_) {
          final stayedLive =
              resource._liveConnectionGeneration == liveGeneration &&
              connectionStatus.liveAvailable(resource.scope.profileName);
          if (!read.owned() || (!read.current() && stayedLive)) return null;
          rethrow;
        }
        if (_closed || resource._restartReconnect) return null;
        if (!read.owned()) return null;
        final applied = result != null && read.current();
        if (applied) _hydrate(chat, result);
        final continuation = _captureResume(resource, chat, startRead: false);
        return (
          chat: chat,
          wasBusy: wasBusy,
          applied: applied,
          read: read,
          continuation: continuation,
        );
      }

      Future<void> finishResumedHistory(
        ({
          ProfileChat chat,
          bool wasBusy,
          bool applied,
          ({bool Function() owned, bool Function() current}) read,
          ({bool Function() owned, bool Function() current}) continuation,
        })
        item,
      ) async {
        final chat = item.chat;
        try {
          await refreshHistory(chat, propagateFailure: true);
        } catch (_) {
          if (!item.continuation.current()) return;
          rethrow;
        }
        if (_closed || resource._restartReconnect) return;
        if (!item.continuation.owned()) return;
        final stillCurrent = item.continuation.current();
        final stayedLive =
            resource._liveConnectionGeneration == liveGeneration &&
            connectionStatus.liveAvailable(resource.scope.profileName);
        if (!stillCurrent && !(stayedLive && chat.runtime.reconnecting)) {
          return;
        }
        if (stillCurrent && !chat.runtime.blocksTurnAdmission) {
          chat.reading.updateStreaming('');
        }
        chat._runtime.recovered();
        if (item.applied && item.wasBusy && !chat.runtime.blocksTurnAdmission) {
          _notifyRecoveredResult(chat);
        }
        if (item.applied) resumedChats.add(chat);
      }

      final resumedSnapshots =
          <
            ({
              ProfileChat chat,
              bool wasBusy,
              bool applied,
              ({bool Function() owned, bool Function() current}) read,
              ({bool Function() owned, bool Function() current}) continuation,
            })
          >[];
      if (chatsToResume.length == 1) {
        final snapshot = await resumeSnapshot(chatsToResume.single);
        if (snapshot != null) resumedSnapshots.add(snapshot);
      } else if (chatsToResume.length > 1) {
        final snapshots = await Future.wait(chatsToResume.map(resumeSnapshot));
        for (final snapshot in snapshots) {
          if (snapshot != null) resumedSnapshots.add(snapshot);
        }
      }
      if (_closed || resource._restartReconnect) return;
      snapshotsRestored = true;
      if (resumedSnapshots.length == 1) {
        await finishResumedHistory(resumedSnapshots.single);
      } else if (resumedSnapshots.length > 1) {
        await Future.wait(resumedSnapshots.map(finishResumedHistory));
      }
      if (_closed || resource._restartReconnect) return;
      resumedChats.addAll(await _restorePendingForResource(resource));
      if (_closed || resource._restartReconnect) return;
      if (_unrestoredPending.any(
        (key) =>
            key.workspace == resource.scope &&
            !resource.blocksSession(key.sessionId),
      )) {
        throw JsonRpcError(
          'session.resume',
          'A newer conversation observation superseded pending restoration.',
          reason: 'snapshot_superseded',
        );
      }
      await _journal();
      await sessionsRefreshFuture;
      if (_closed || resource._restartReconnect) return;
      logConnectionDiagnostic(
        'workspace.recovered',
        details: {
          'connection': connection.id,
          'profile': resource.scope.profileName,
          'attempt': resource._reconnectAttempt,
          'silent': silent,
          'elapsed_ms': stopwatch.elapsedMilliseconds,
        },
      );
      resource._reconnectAttempt = 0;
      resource._reconnectError = null;
      resource._recovering = false;
      resource._offlineSnapshot = false;
      if (!silent && !releasedIndicator) {
        connectionStatus.endRecovery(resource.scope.profileName);
      }
      for (final chat in resumedChats) {
        await _drainQueuedPrompts(chat);
      }
      if (_failedSwitchProfile == resource.scope.profileName) {
        if (_error == _failedSwitchError) _error = null;
        _failedSwitchProfile = null;
        _failedSwitchError = null;
      }
      // Notification reconciliation can scan every profile and continue while
      // sessions change. A restored chat socket must not stay orange during it.
      unawaited(_scheduleNotificationReconciliation(resource));
    } catch (failure, stack) {
      if (_closed || resource._restartReconnect) return;
      retry = isTemporaryWorkspaceFailure(failure);
      logConnectionDiagnostic(
        'workspace.recovery_failed',
        details: {
          'connection': connection.id,
          'profile': resource.scope.profileName,
          'attempt': resource._reconnectAttempt,
          ...workspaceFailureDiagnostic(failure),
        },
        error: failure,
        stackTrace: stack,
      );
      if (retry &&
          !connectionStatus.liveAvailable(resource.scope.profileName)) {
        try {
          final discovered = await resource.gateway.discover();
          if (!_closed && _adoptDiscovery(discovered) && _initialized) {
            _changed(saveReading: false);
          }
        } catch (_) {
          /* Observed by the shared connection state. */
        }
      }
      liveBackgroundRetry =
          retry &&
          (silent || (releasedIndicator && snapshotsRestored)) &&
          connectionStatus.liveAvailable(resource.scope.profileName) &&
          resource.chat?.runtime.reconnecting != true;
      resource._recovering = retry && !liveBackgroundRetry;
      resource._reconnectError = retry
          ? null
          : workspaceFailureMessage(failure);
      if (!retry) {
        connectionStatus.failRecovery(
          resource.scope.profileName,
          resource._reconnectError!,
        );
      }
    } finally {
      resource._reconnecting = false;
      _changed();
      // Idle conversations and the session list also need recovery. A failed
      // connection must not depend on whether a prompt happens to be running.
      final hasReconnectingChats = resource._chats.values.any(
        (c) =>
            !resource.blocksSession(c._key.sessionId) && c.runtime.reconnecting,
      );
      final silentFollowUp =
          liveBackgroundRetry ||
          (!retry &&
              hasReconnectingChats &&
              (silent || releasedIndicator) &&
              connectionStatus.liveAvailable(resource.scope.profileName));
      if (!resource._restartReconnect &&
          (retry || resource._reconnectError == null && hasReconnectingChats)) {
        _scheduleReconnect(resource, silent: silentFollowUp);
      }
    }
  }

  final OAuthLoopbackFactory _bindOAuthLoopback;
  final _connectionOAuthRelays =
      <(ProfileSessionKey, String), _InChatMcpOAuthRelay>{};

  void _closeConnectionOAuthRelaysForChat(
    ProfileSessionKey key, {
    String? keepOpId,
    Set<String>? keepInitiatedTargets,
  }) {
    final matching = _connectionOAuthRelays.entries
        .where((entry) {
          if (entry.key.$1 != key) return false;
          if (keepOpId != null &&
              entry.value.opId == keepOpId &&
              (keepInitiatedTargets == null ||
                  keepInitiatedTargets.contains(entry.key.$2))) {
            return false;
          }
          return true;
        })
        .toList();
    for (final entry in matching) {
      _connectionOAuthRelays.remove(entry.key);
      unawaited(entry.value.close());
    }
  }

  void _pruneDepartedConnectionOAuthRelays() {
    if (_connectionOAuthRelays.isEmpty) return;
    final activeKey = _current?.chat?._key;
    final departed = _connectionOAuthRelays.entries
        .where((entry) => entry.key.$1 != activeKey)
        .toList();
    for (final entry in departed) {
      _connectionOAuthRelays.remove(entry.key);
      unawaited(entry.value.close());
    }
  }

  void _closeAllConnectionOAuthRelays() {
    final active = _connectionOAuthRelays.values.toList();
    _connectionOAuthRelays.clear();
    for (final relay in active) {
      unawaited(relay.close());
    }
  }

  void _observeConnectionOperation(
    ProfileChat chat,
    Object? value, {
    bool update = false,
    bool snapshot = false,
  }) {
    if (value == null && snapshot) {
      chat._connectionOperation = null;
      chat._connectionOperationAction = null;
      _closeConnectionOAuthRelaysForChat(chat._key);
      return;
    }
    if (value is! Map) return;
    final previous = chat._connectionOperation;
    if (update) {
      if (previous == null ||
          previous.settled ||
          value['op_id'] != previous.id) {
        return;
      }
      final applied = previous.applyStatus(Map<String, dynamic>.from(value));
      chat._connectionOperation = applied;
      if (applied.settled) {
        _closeConnectionOAuthRelaysForChat(chat._key);
      } else {
        _closeConnectionOAuthRelaysForChat(
          chat._key,
          keepOpId: applied.id,
          keepInitiatedTargets: {
            for (final t in applied.targets)
              if (t.kind == 'mcp' && t.state == 'initiated') t.name,
          },
        );
      }
      return;
    }
    final next = HostedConnectionOperation.fromJson(
      Map<String, dynamic>.from(value),
    );
    if (previous != null &&
        previous.id == next.id &&
        previous.sequence >= next.sequence) {
      return;
    }
    if (previous?.id != next.id) chat._connectionOperationAction = null;
    chat._connectionOperation = next;
    if (next.settled) {
      _closeConnectionOAuthRelaysForChat(chat._key);
    } else {
      _closeConnectionOAuthRelaysForChat(
        chat._key,
        keepOpId: next.id,
        keepInitiatedTargets: {
          for (final t in next.targets)
            if (t.kind == 'mcp' && t.state == 'initiated') t.name,
        },
      );
    }
  }

  bool canRefreshConnectionOperation(
    ProfileChat chat,
    HostedConnectionOperation expected,
  ) {
    final resource = _resources[chat._key.workspace];
    return !_closed &&
        !switching &&
        resource != null &&
        identical(resource._chats[chat._key.sessionId], chat) &&
        !resource.blocksSession(chat._key.sessionId) &&
        !_recoveringStoredDrafts.contains(chat._key) &&
        !_deletedDrafts.blocks(
          chat._key.workspace.profileName,
          chat._key.sessionId,
        ) &&
        identical(chat.connectionOperation, expected) &&
        !expected.settled &&
        !chat.connectionOperationWorking &&
        !chat.runtime.opening &&
        !chat.runtime.offline &&
        !chat.runtime.reconnecting;
  }

  bool canContinueConnectionOperation(
    ProfileChat chat,
    HostedConnectionOperation expected,
  ) =>
      chat.readOnlyReason == null &&
      canRefreshConnectionOperation(chat, expected);

  Future<void> continueConnectionOperation(
    ProfileChat chat,
    HostedConnectionOperation expected,
  ) => _connectionOperationRequest(
    chat,
    expected,
    answer: const {'settled_by': 'continue'},
  );

  Future<void> refreshConnectionOperation(
    ProfileChat chat,
    HostedConnectionOperation expected,
  ) => _connectionOperationRequest(chat, expected);

  /// Authorizes a connection target on an in-chat connection card.
  ///
  /// Hosted connectors open their server-provided `connectUrl`. MCP targets call
  /// stock `connection.sign_in` with Wing's phone-loopback `client_redirect_uri`
  /// and relay the redirect back via `mcp.servers.oauth.callback`, falling back
  /// to `target.connectUrl` only on older gateways that return `-32601`.
  /// Returns `true` when an external sign-in URL was opened, or `false` when
  /// Hermes indicated the row already moved on and status was refreshed.
  Future<bool> authorizeConnectionTarget(
    ProfileChat chat,
    HostedConnectionOperation expected,
    HostedConnectionTarget target, {
    required Future<bool> Function(Uri uri) openUrl,
  }) async {
    final resource = _commandOwner(chat);
    if (!canContinueConnectionOperation(chat, expected) ||
        !expected.targets.contains(target) ||
        !target.needsAuthorization) {
      throw StateError('This connection request has changed.');
    }
    if (target.kind != 'mcp') {
      final url = target.connectUrl;
      if (url == null) {
        throw StateError('Authorization link is unavailable.');
      }
      if (!await openUrl(url)) {
        throw StateError('Authorization could not open.');
      }
      return true;
    }

    final key = chat._key;
    final runtime = chat.runtime.runtimeId;
    final relayKey = (key, target.name);
    final previousRelay = _connectionOAuthRelays.remove(relayKey);
    if (previousRelay != null) {
      await previousRelay.close();
    }

    final defaultCallback = McpOAuth.stableLoopbackCallback(
      connectionId: connection.id,
      profileName: key.workspace.profileName,
      name: target.name,
    );
    final relay = _InChatMcpOAuthRelay(opId: expected.id);

    Future<bool> handleCallback(Uri callbackUri) async {
      if (_closed || relay.closed || relay.relayed) return false;
      final flowId = relay.flowId;
      if (flowId == null || flowId.isEmpty) return false;
      if (!McpOAuth.isValidLoopbackCallbackUri(
        callbackUri,
        expectedCallback: relay.expectedCallback,
        expectedState: relay.expectedState,
      )) {
        return false;
      }
      final currentResource = _resources[key.workspace];
      final currentChat = currentResource?._chats[key.sessionId];
      if (currentResource == null ||
          !identical(currentChat, chat) ||
          !identical(_current, currentResource) ||
          !identical(_current?.chat, chat) ||
          chat.runtime.runtimeId != runtime ||
          chat.connectionOperation?.id != expected.id ||
          chat.connectionOperation?.settled == true) {
        if (identical(_connectionOAuthRelays[relayKey], relay)) {
          _connectionOAuthRelays.remove(relayKey);
        }
        unawaited(relay.close());
        return false;
      }
      relay.relayed = true;
      try {
        final reply = await currentResource.gateway.call(
          'mcp.servers.oauth.callback',
          {
            'name': target.name,
            'session_id': flowId,
            for (final param in ['code', 'state', 'error', 'iss'])
              if (callbackUri.queryParameters.containsKey(param))
                param: callbackUri.queryParameters[param],
          },
        );
        if (reply['ok'] != true) {
          relay.relayed = false;
          return false;
        }
        if (identical(_connectionOAuthRelays[relayKey], relay)) {
          _connectionOAuthRelays.remove(relayKey);
        }
        unawaited(relay.close());
        final op = chat.connectionOperation;
        if (op != null &&
            op.id == expected.id &&
            !op.settled &&
            canRefreshConnectionOperation(chat, op)) {
          unawaited(
            refreshConnectionOperation(chat, op).catchError((_) {}),
          );
        }
        return true;
      } catch (_) {
        relay.relayed = false;
        return false;
      }
    }

    OAuthLoopback? listener;
    try {
      listener = await _bindOAuthLoopback(defaultCallback, handleCallback);
      relay.attach(listener);
      Map<String, dynamic> reply;
      try {
        reply = await resource.gateway.call('connection.sign_in', {
          'owner': {'type': 'session', 'session_id': runtime},
          'op_id': expected.id,
          'name': target.name,
          'client_redirect_uri': defaultCallback.toString(),
        });
      } on JsonRpcError catch (error) {
        await relay.close();
        if (error.code == -32601) {
          final fallback = target.connectUrl;
          if (fallback != null) {
            if (!await openUrl(fallback)) {
              throw StateError('Authorization could not open.');
            }
            return true;
          }
          throw const ConnectionSignInFailure(
            'This Hermes server does not support phone sign-in on chat cards. Update Hermes or sign in from Administration.',
          );
        }
        if (error.reason == 'NO_PUBLIC_ADDRESS') {
          throw ConnectionSignInFailure(
            '${target.title} needs a public sign-in address on Hermes.',
          );
        }
        if (error.reason == 'SIGN_IN_REFUSED' ||
            error.reason == 'REISSUE_REFUSED') {
          throw const ConnectionSignInFailure(
            'Hermes refused this sign-in attempt. Refresh the request and try again.',
          );
        }
        rethrow;
      }

      if (_closed ||
          !identical(_resources[key.workspace], resource) ||
          !identical(resource._chats[key.sessionId], chat) ||
          !identical(_current, resource) ||
          !identical(_current?.chat, chat) ||
          chat.runtime.runtimeId != runtime ||
          chat.connectionOperation?.id != expected.id ||
          chat.connectionOperation?.settled == true) {
        await relay.close();
        throw StateError('This connection request has changed.');
      }

      final rawUrl = reply['connect_url'];
      if (rawUrl == null || (rawUrl is String && rawUrl.trim().isEmpty)) {
        await relay.close();
        final currentOp = chat.connectionOperation;
        if (currentOp != null &&
            currentOp.id == expected.id &&
            canRefreshConnectionOperation(chat, currentOp)) {
          await refreshConnectionOperation(chat, currentOp);
        }
        return false;
      }
      final connectUrl = rawUrl is String ? Uri.tryParse(rawUrl.trim()) : null;
      final flowId = reply['flow_id'] is String
          ? (reply['flow_id'] as String).trim()
          : '';
      if (connectUrl == null ||
          !{'http', 'https'}.contains(connectUrl.scheme) ||
          connectUrl.host.isEmpty ||
          connectUrl.userInfo.isNotEmpty) {
        await relay.close();
        throw const ConnectionSignInFailure(
          'Hermes returned an invalid sign-in link. Refresh the request and try again.',
        );
      }

      final returnedRedirect = Uri.tryParse(
        connectUrl.queryParameters['redirect_uri'] ?? '',
      );
      var activeCallback = defaultCallback;
      if (returnedRedirect != null &&
          returnedRedirect.scheme.isNotEmpty &&
          returnedRedirect != defaultCallback) {
        if (OAuthLoopback.isPhoneLoopback(returnedRedirect)) {
          await relay.closeListenerOnly();
          listener = await _bindOAuthLoopback(returnedRedirect, handleCallback);
          relay.attach(listener);
          activeCallback = returnedRedirect;
        } else {
          // Server owns a non-loopback redirect (e.g. public HTTPS callback).
          await relay.close();
        }
      }

      if (!relay.closed) {
        final state = connectUrl.queryParameters['state'];
        if (flowId.isEmpty || state == null || state.isEmpty) {
          await relay.close();
          throw const ConnectionSignInFailure(
            'Hermes returned an incomplete sign-in link. Refresh the request and try again.',
          );
        }
        relay.arm(
          flowId: flowId,
          expectedCallback: activeCallback,
          expectedState: state,
        );
        _connectionOAuthRelays[relayKey] = relay;
      }

      if (!await openUrl(connectUrl)) {
        if (identical(_connectionOAuthRelays[relayKey], relay)) {
          _connectionOAuthRelays.remove(relayKey);
        }
        await relay.close();
        throw StateError('Authorization could not open.');
      }
      return true;
    } catch (_) {
      if (identical(_connectionOAuthRelays[relayKey], relay)) {
        _connectionOAuthRelays.remove(relayKey);
      }
      await relay.close();
      rethrow;
    }
  }

  Future<void> respondToConnectionTarget(
    ProfileChat chat,
    HostedConnectionOperation expected,
    HostedConnectionTarget target, {
    bool skip = false,
    Map<String, String> credentials = const {},
  }) async {
    if (!expected.targets.contains(target) ||
        (skip
            ? !target.canSkip
            : !const {
                HostedConnectionStep.enable,
                HostedConnectionStep.install,
                HostedConnectionStep.retry,
              }.contains(target.step))) {
      throw StateError('This connector action is no longer available.');
    }
    if (!skip && target.kind == 'connector') {
      await _connectionOperationRequest(chat, expected, retryTarget: target);
      return;
    }
    final env = {
      for (final field in target.fields)
        if (credentials[field.name]?.isNotEmpty == true)
          field.name: credentials[field.name]!,
    };
    if (!skip && !target.hasRequiredCredentials(env)) {
      throw StateError('Enter the required connector credentials.');
    }
    await _connectionOperationRequest(
      chat,
      expected,
      answer: {
        'targets': [
          {
            'name': target.name,
            'status': skip ? 'skipped' : 'approved',
            if (!skip && env.isNotEmpty) 'env': env,
          },
        ],
      },
    );
  }

  Future<void> _connectionOperationRequest(
    ProfileChat chat,
    HostedConnectionOperation expected, {
    Map<String, dynamic>? answer,
    HostedConnectionTarget? retryTarget,
  }) async {
    final resource = _commandOwner(chat);
    if (!(answer != null || retryTarget != null
        ? canContinueConnectionOperation(chat, expected)
        : canRefreshConnectionOperation(chat, expected))) {
      throw StateError(
        'This connection request changed. Refresh the conversation.',
      );
    }
    final key = chat._key;
    final runtime = chat.runtime.runtimeId;
    final action = Object();
    final params = <String, dynamic>{
      'owner': {'type': 'session', 'session_id': runtime},
      'op_id': expected.id,
    };
    void requireCurrent() {
      if (_closed ||
          chat._key != key ||
          !identical(_resources[key.workspace], resource) ||
          !identical(resource._chats[key.sessionId], chat) ||
          chat.runtime.runtimeId != runtime ||
          chat.connectionOperation?.id != expected.id ||
          chat.runtime.offline ||
          chat.runtime.reconnecting ||
          !identical(chat._connectionOperationAction, action)) {
        throw StateError('The connection request is no longer current.');
      }
      _commandOwner(chat);
    }

    chat._connectionOperationAction = action;
    _changed();
    try {
      requireCurrent();
      if (retryTarget != null) {
        // Stock retries the named target on the session's current operation.
        final status = await resource.gateway.call('connectors.connect', {
          'owner': params['owner'],
          'connectors': [retryTarget.name],
          'reconnect': true,
          if (retryTarget.alias != null)
            'alias': retryTarget.alias
          else if (retryTarget.connectionId != null)
            'connection_id': retryTarget.connectionId,
        });
        requireCurrent();
        if (status['op_id'] != expected.id) {
          throw const FormatException(
            'Connection retry belongs to another request.',
          );
        }
        _observeConnectionOperation(chat, status, update: true);
        return;
      }
      if (answer != null) {
        final receipt = await resource.gateway.call('connection.respond', {
          ...params,
          'result': answer,
        });
        requireCurrent();
        if (receipt['status'] != 'ok' || receipt['settled'] is! bool) {
          throw const FormatException(
            'Connection response was not acknowledged.',
          );
        }
        if (receipt['settled'] == true) {
          // Stock closes the operation before replying; it can no longer be read.
          _closeConnectionOAuthRelaysForChat(chat._key);
          if (answer['settled_by'] == 'continue' ||
              chat.connectionOperation?.settled != true) {
            chat._connectionOperation = null;
          }
          return;
        }
      }
      Map<String, dynamic> status;
      try {
        status = await resource.gateway.call(
          'connectors.operation.status',
          params,
        );
      } on JsonRpcError catch (error) {
        if (error.method != 'connectors.operation.status' ||
            error.reason != 'UNKNOWN_OPERATION') {
          rethrow;
        }
        requireCurrent();
        final read = _captureResume(resource, chat);
        final snapshot = await resource.gateway.resume(key.sessionId);
        requireCurrent();
        if (!read.current() || snapshot['session_id'] != runtime) {
          throw StateError(
            'The conversation changed while checking this request.',
          );
        }
        _observeCanonicalPending(chat);
        _observeConnectionOperation(
          chat,
          snapshot['pending_connection'],
          snapshot: true,
        );
        return;
      }
      requireCurrent();
      if (status['op_id'] != expected.id) {
        throw const FormatException(
          'Connection status belongs to another request.',
        );
      }
      _observeConnectionOperation(chat, status, update: true);
    } finally {
      if (identical(chat._connectionOperationAction, action)) {
        chat._connectionOperationAction = null;
      }
      _changed();
    }
  }

  void _hydrate(ProfileChat chat, Map<String, dynamic> result) {
    chat._attachmentRefused = false;
    _observeConnectionOperation(
      chat,
      result['pending_connection'],
      snapshot: true,
    );
    _observeReferenceWorkspace(
      chat,
      result['info'] as Map? ?? const {},
      replace: true,
    );
    final source = (result['info'] as Map?)?['source'];
    if (source is String && source.isNotEmpty) chat._source = source;
    final hydratedInfo = result['info'] is Map ? result['info'] as Map : null;
    if (result.containsKey('fork_after_row_id') ||
        hydratedInfo?.containsKey('fork_after_row_id') == true) {
      chat._forkAfterRowId = _serverForkAfterRowId(
        result.containsKey('fork_after_row_id')
            ? result['fork_after_row_id']
            : hydratedInfo!['fork_after_row_id'],
      );
    }
    final runtime = result['session_id'] as String;
    if (chat.runtime.runtimeId != runtime) {
      chat._replyingTo = null;
      if (!chat.readingInboxResult && chat.composer.remoteFollowUp != null) {
        unawaited(
          chat.composer.clearRemoteFollowUp().catchError((Object _) {}),
        );
      }
      chat._submissionReplyQuotes.clear();
      chat._stagedMediaByRef.clear();
      chat._savingExpiredApprovalRules.clear();
      chat._expiredApprovalRuleErrors.clear();
      chat._approvalAudits.clear();
      chat._approvalAuditTokens.clear();
      chat._needsPostSettleHistoryRefresh = false;
      chat._connectionOperationAction = null;
      chat._intelligenceRevision++;
      chat._context = null;
      _invalidateContextDetails(chat);
      chat._contextCompressions = null;
      chat._runtime.finishActivity();
      chat._taskState = GatewayTodoState();
      chat._subagents = [];
      chat._worktrees = const [];
      chat._worktreesRevision++;
      chat._subagentCompletionTurns.clear();
      chat._retiredSubagents.clear();
      chat._outcomes = const {};
      chat._unconfirmedSubagentIds.clear();
      chat._subagentsRevision++;
      chat._subagentsLoading = false;
      chat._subagentsError = null;
      chat._subagentsLoadGeneration++;
      chat._processes = [];
      chat._processCompletionTurns.clear();
      chat._processesLoading = false;
      chat._processesError = null;
      chat._passiveProcessFailure = false;
      if (_reportedProcessIncidentChats.contains(chat._key)) {
        _clearProcessOperationalError(chat._key);
      }
      chat._dismissedProcessIds.clear();
      chat._stoppingProcessIds.clear();
      chat._processesReadGeneration++;
      chat._sessionControl = null;
      chat._sessionControlLoading = false;
      chat._sessionControlWorking = false;
      chat._sessionControlError = null;
      chat._sessionControlNotice = null;
      chat._sessionControlGeneration++;
      chat._sessionControlEventRevision++;
      chat._sessionControlReadAttempted = false;
      chat._sideQuestionDeliveries.clear();
      chat._pendingIntelligence = null;
      chat._pendingIntelligenceConfirmation = null;
    }
    chat._runtime.installResume(result);
    // Publish notifications only after this complete snapshot has been installed.
    _observeCanonicalPending(chat, notify: false);
    unawaited(_reconcileCanonicalSubmissions(chat));
    _hydrateIntelligence(chat, result);
    final usage = (result['info'] as Map?)?['usage'];
    if (usage is Map) _updateContext(chat, usage);
    chat._notificationInputsQuiet = true;
    if (result['open_requests'] is List &&
        _notificationInputsFor?.call(chat.key).isNotEmpty == true) {
      _publishNotificationInputs(chat, alert: false, confirmedSnapshot: true);
    }
    chat._fastMode = null;
    unawaited(_observeModelControls(chat));
    _applyTodoSnapshot(chat, result['todo_state']);
    final inflight = result['inflight'] as Map?;
    chat.reading.applyReplySnapshot(inflight?['assistant']?.toString());
    unawaited(_refreshApprovals(chat, notifyNew: false));
    if (result.containsKey('side_tasks')) {
      _hydrateSideTasks(chat, result['side_tasks']);
    }
    if (chat.composer.observation.submissionUncertain) {
      chat._runtime.reportError(
        'Delivery is uncertain. Check the server history before sending this draft again.',
      );
    } else if (chat.composer.observation.queue.any(
      (prompt) => prompt.submissionUncertain,
    )) {
      chat._runtime.reportError(
        'Delivery of a queued message is uncertain. Check history, then edit or remove it before resuming.',
      );
    }
  }

  void _hydrateSideTasks(ProfileChat chat, Object? snapshot) {
    chat._sideQuestionDeliveries
      ..clear()
      ..addAll(SideQuestionDelivery.parseSnapshot(snapshot));
  }

  Future<void> _journal() {
    try {
      // Notification actions may write before initialize. Import unresolved
      // owners before the first snapshot, never again after they settle.
      _seedPendingOwners();
    } catch (failure, stack) {
      return Future.error(failure, stack);
    }
    final snapshot = {
      ..._unrestoredPending,
      ...activity
          .where((c) => c.runtime.blocksTurnAdmission)
          .map((c) => c._key),
    }.map((key) => jsonEncode(key.toJson())).toList();
    final write = _journalQueue.then((_) async {
      if (!await preferences.setStringList(_journalKey, snapshot)) {
        throw StateError('Could not save pending chat owners');
      }
    });
    _journalQueue = write.catchError((Object _) {});
    return write;
  }

  Future<String> _pendingChatTitle(
    ProfileWorkspaceData resource,
    String sessionId,
  ) async {
    final loaded = <Map<String, dynamic>>[
      ...resource.visibleSessions,
      ...resource._sessions,
    ].where((row) => row['id'] == sessionId);
    for (final row in loaded) {
      final title = row['title'];
      if (title is String && title.trim().isNotEmpty) return title.trim();
    }
    try {
      final metadata = await resource.gateway.sessionMetadata(sessionId);
      if (metadata != null) {
        final title = metadata['title'];
        if (title is String && title.trim().isNotEmpty) return title.trim();
      }
    } catch (_) {
      // Metadata failure must not prevent recovering the running turn.
      // Activity refresh can resolve the title when the profile is reachable.
    }
    return _fallbackSessionTitle(sessionId);
  }

  static String _fallbackSessionTitle(String sessionId) {
    // Date-prefixed session IDs share their leading characters.
    final shortId = sessionId.length <= 8
        ? sessionId
        : sessionId.substring(sessionId.length - 8);
    return 'Hermes session · $shortId';
  }

  void _seedPendingOwners() {
    if (_pendingOwnersSeeded) return;
    final restored = <ProfileSessionKey>{};
    try {
      for (final raw in preferences.getStringList(_journalKey) ?? <String>[]) {
        final key = ProfileSessionKey.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (!owns(key)) continue;
        restored.add(key);
      }
    } catch (_) {
      _error =
          'Saved pending chat owners could not be read. Local work is kept.';
      throw const FormatException('Could not read saved pending chat owners');
    }
    _unrestoredPending.addAll(restored);
    _pendingOwnersSeeded = true;
  }

  Future<void> _restorePending() async {
    _seedPendingOwners();
    // Pending owners borrow the same profile recovery as live conversations so
    // retries, diagnostics and permanent refusals stay in one owner, without
    // flashing Reconnecting when the profile's socket is already live.
    final scopes = _unrestoredPending.map((key) => key.workspace).toSet();
    await Future.wait([
      for (final scope in scopes)
        _reconnectResource(_resource(scope.profileName), allowSilent: true),
    ]);
  }

  Future<List<ProfileChat>> _restorePendingForResource(
    ProfileWorkspaceData resource,
  ) async {
    final keys = _unrestoredPending
        .where((key) => key.workspace == resource.scope)
        .toList();
    if (keys.isEmpty) return <ProfileChat>[];

    Future<ProfileChat?> restoreOne(ProfileSessionKey key) async {
      if (resource.blocksSession(key.sessionId)) return null;
      final existing = resource._chats[key.sessionId];
      final read = existing == null ? null : _captureResume(resource, existing);
      final titleFuture = _pendingChatTitle(resource, key.sessionId);
      titleFuture.ignore();
      final result = await resource.gateway.resume(key.sessionId);
      final title = await titleFuture;
      if (_closed || resource._restartReconnect) return null;
      if (!identical(_resources[key.workspace], resource) ||
          resource.blocksSession(key.sessionId)) {
        return null;
      }
      final concurrent = resource._chats[key.sessionId];
      if (!identical(concurrent, existing)) {
        if (concurrent != null && !concurrent.runtime.offline) {
          _unrestoredPending.remove(key);
        }
        return null;
      }
      if (read != null && !read.current()) return null;
      final chat =
          existing ??
          _createChatRecord(
            key: key,
            runtimeId: result['session_id'] as String,
            title: title,
          );
      resource._chats[key.sessionId] = chat;
      chat._runtime.beginRecovery();
      _hydrate(chat, result);
      final continuation = _captureResume(resource, chat, startRead: false);
      await _restoreDraft(chat);
      if (_closed || resource._restartReconnect) return null;
      if (!continuation.current()) return null;
      await refreshHistory(chat, propagateFailure: true);
      if (_closed || resource._restartReconnect) return null;
      if (!continuation.current()) return null;
      chat._runtime.recovered();
      _unrestoredPending.remove(key);
      if (!chat.runtime.blocksTurnAdmission) {
        _notifyRecoveredResult(chat);
      }
      return chat;
    }

    if (keys.length == 1) {
      final restored = await restoreOne(keys.single);
      return [?restored];
    }
    final results = await Future.wait(keys.map(restoreOne));
    return [for (final chat in results) ?chat];
  }

  @override
  void dispose() {
    _groupNotifications.removeListener(_monitoringChanged);
    _groupNotifications.dispose();
    groupObservations.dispose();
    appPreferences.state.removeListener(_visibilityChanged);
    _profileSelection.removeListener(_selectionChanged);
    _closed = true;
    _closeAllConnectionOAuthRelays();
    _clearNotificationSessionDeltas();
    _notificationSessionMessageCounts.clear();
    _notificationBaselineSeeded.clear();
    _notificationBaselineDirty.clear();
    _notifiedDeltaAnswerIds.clear();
    _notificationServerClockCutoff = null;
    _inboxNotificationChecks.clear();
    _inboxNotificationRecheck.clear();
    _processWatchTimer?.cancel();
    _processWatchTarget = null;
    _processWatchRead = null;
    _activeReadingWindow = null;
    for (final resource in _resources.values) {
      for (final chat in resource._chats.values) {
        chat.composer.dispose();
        chat._runtime.dispose();
        chat.reading.dispose();
      }
    }
    attachments.cancelImagePreparations();
    _streamPresentationTimer?.cancel();
    _composerChanges.dispose();
    _retentionChanges.dispose();
    _browserChanges.dispose();
    _browserMutations.dispose();
    _deletedDraftCleanupPresentation.dispose();
    _hostResources?.dispose();
    _healthSession?.dispose();
    _providerAuthHealth.dispose();
    _notificationRetry?.cancel();
    unawaited(_saveReadingSnapshot());
    connectionStatus.dispose();
    _initializationRetry?.cancel();
    for (final resource in _resources.values) {
      resource._retry?.cancel();
      resource.gateway.close();
    }
    if (_ownsGatewayConnection) _gatewayConnection.close();
    super.dispose();
  }
}

/// Captured read access, retained only by its Find route or adopted reader window.
final class _WorkspaceChatReading {
  _WorkspaceChatReading(
    this.controller,
    this.resource,
    this.chat,
    this.request,
    this.origin,
  ) : key = chat._key,
      historyGeneration = chat.reading.historyGeneration,
      sessionId = chat.reading.historySessionId ?? chat._key.sessionId;

  final ProfileWorkspaceController controller;
  final ProfileWorkspaceData resource;
  final ProfileChat chat;
  final ProfileSessionKey key;
  final int historyGeneration;
  final String sessionId;
  final int request;
  final ChatReadingOrigin origin;

  bool get _ownsHistory =>
      !controller._closed &&
      identical(controller._resources[key.workspace], resource) &&
      identical(resource._chats[key.sessionId], chat) &&
      chat._key == key &&
      chat.reading.historyGeneration == historyGeneration &&
      (chat.reading.historySessionId ?? chat._key.sessionId) == sessionId &&
      !resource.blocksSession(key.sessionId);

  bool get _sameHistory =>
      _ownsHistory && identical(controller.current?.chat, chat);

  bool get current =>
      _sameHistory && controller._readingRequestGeneration == request;

  Future<ProfileHistoryPage> read(int offset, String? beforeCursor) => chat
      .reading
      .savedPage(sessionId, offset: offset, beforeCursor: beforeCursor);

  bool show(SavedHistoryWindow page, int rowId) {
    controller._activeReadingWindow = _ChatReadingWindow(this, page, rowId);
    controller._changed();
    return current;
  }
}

final class _ChatReadingWindow {
  _ChatReadingWindow(this.source, this.page, int rowId)
    : focus = ChatReadingFocus(
        offset: page.offset,
        rowId: rowId,
        origin: source.origin,
      );
  final _WorkspaceChatReading source;
  final SavedHistoryWindow page;
  final ChatReadingFocus focus;
}

final class _CachedTimelineIndex {
  const _CachedTimelineIndex({
    required this.entries,
    required this.hasMore,
    required this.nextCursor,
    required this.lastRowId,
    required this.observedUserRowId,
  });

  final List<TimelineRailEntry> entries;
  final bool hasMore;
  final int? nextCursor;
  final int? lastRowId;
  final int observedUserRowId;
}

// Stock workspace indexes contain JSON rows; observers receive detached values.
List<Map<String, dynamic>> _readonlyWorkspaceRows(
  Iterable<Map<String, dynamic>> rows,
) => List.unmodifiable(rows.map(_readonlyWorkspaceRow));
Map<String, dynamic>? _readonlyOptionalWorkspaceRow(
  Map<String, dynamic>? row,
) => row == null ? null : _readonlyWorkspaceRow(row);
Map<String, dynamic> _readonlyWorkspaceRow(Map<String, dynamic> row) =>
    row is _WorkspaceRow ? row : _WorkspaceRow(row);

final class _WorkspaceRow extends UnmodifiableMapView<String, dynamic> {
  _WorkspaceRow(Map<String, dynamic> row)
    : super({
        for (final entry in row.entries)
          entry.key: _readonlyWorkspaceValue(entry.value),
      });
}

Object? _readonlyWorkspaceValue(Object? value) => switch (value) {
  Map value => Map<String, dynamic>.unmodifiable({
    for (final entry in value.entries)
      entry.key as String: _readonlyWorkspaceValue(entry.value),
  }),
  List value => List<dynamic>.unmodifiable(value.map(_readonlyWorkspaceValue)),
  _ => value,
};

final class _WorkspaceLibrarySource implements WorkspaceLibrarySource {
  _WorkspaceLibrarySource(this._controller, this._onOpenSourceMessage);

  final ProfileWorkspaceController _controller;
  final Future<void> Function(LibraryItem) _onOpenSourceMessage;

  bool _isDefaultProfile(String profileName) =>
      _controller.discovery?.named(profileName)?.isDefault ??
      (profileName == 'default');

  DateTime _updatedAtFromSeconds(num? seconds) {
    if (seconds == null || seconds <= 0) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
    return DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round());
  }

  @override
  Future<void> refreshObservedChats() => _controller.refreshRecents();

  @override
  List<LibraryChatSummary> observedChats() {
    if (_controller._closed) return const [];
    final byKey = <(String, String), LibraryChatSummary>{};

    void record({
      required String profileName,
      required String sessionId,
      required String title,
      required DateTime updatedAt,
    }) {
      if (profileName.isEmpty || sessionId.isEmpty) return;
      final scope = WorkspaceScope(
        connectionId: _controller.connection.id,
        connectionIdentity: _controller.connectionIdentity,
        profileName: profileName,
      );
      if (_controller._resources[scope]?.blocksSession(sessionId) == true) {
        return;
      }
      final key = (profileName, sessionId);
      final normalizedTitle = title.trim().isEmpty
          ? 'Untitled chat'
          : title.trim();
      final existing = byKey[key];
      if (existing == null || updatedAt.isAfter(existing.updatedAt)) {
        byKey[key] = LibraryChatSummary(
          profileName: profileName,
          sessionId: sessionId,
          title: normalizedTitle,
          updatedAt: updatedAt,
          isDefaultProfile: _isDefaultProfile(profileName),
        );
      }
    }

    for (final item in [
      ..._controller._savedRecents,
      ..._controller.recentChats(),
    ]) {
      if (!SessionVisibility.chats.includes(item.source)) continue;
      record(
        profileName: item.key.workspace.profileName,
        sessionId: item.key.sessionId,
        title: item.title,
        updatedAt: _updatedAtFromSeconds(item.lastActive),
      );
    }

    for (final resource in _controller._resources.values) {
      final profileName = resource.scope.profileName;
      for (final chat in resource._chats.values) {
        if (!SessionVisibility.chats.includes(chat._source)) continue;
        final latest = _controller
            ._recentReadingSummary(chat.reading.messages)
            .time;
        record(
          profileName: profileName,
          sessionId: chat._key.sessionId,
          title: chat._title,
          updatedAt: _updatedAtFromSeconds(latest),
        );
      }
      for (final row in resource._sessions) {
        final id = row['id']?.toString() ?? '';
        final source = row['source']?.toString() ?? '';
        if (id.isEmpty || !SessionVisibility.chats.includes(source)) continue;
        final lastActive = row['last_active'];
        final seconds = lastActive is num
            ? lastActive
            : num.tryParse(lastActive?.toString() ?? '');
        record(
          profileName: profileName,
          sessionId: id,
          title: row['title']?.toString() ?? '',
          updatedAt: _updatedAtFromSeconds(seconds),
        );
      }
    }

    final result = byKey.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return result;
  }

  @override
  List<Map<String, dynamic>> cachedMessages(
    String profileName,
    String sessionId,
  ) {
    if (_controller._closed) return const [];
    final scope = WorkspaceScope(
      connectionId: _controller.connection.id,
      connectionIdentity: _controller.connectionIdentity,
      profileName: profileName,
    );
    final chat = _controller._resources[scope]?._chats[sessionId];
    if (chat == null || chat.reading.messages.isEmpty) return const [];
    return List<Map<String, dynamic>>.unmodifiable(chat.reading.messages);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchRecentMessages(
    String profileName,
    String sessionId, {
    int limit = 100,
  }) async {
    if (_controller._closed) {
      throw StateError('This workspace controller is closed.');
    }
    final resource = _controller._resource(profileName);
    if (resource.blocksSession(sessionId)) return const [];
    final page = await resource.gateway.history(
      sessionId,
      limit: limit,
      inlineImages: false,
    );
    return page.rows;
  }

  @override
  OwnedRemoteFiles openRemoteFiles(String profileName, String sessionId) {
    if (_controller._closed) {
      throw StateError('This workspace controller is closed.');
    }
    final files = RemoteFilesClient(
      dashboard: _controller._gatewayConnection.createFileReadClient(),
    );
    return OwnedRemoteFiles(
      source: files,
      profileName: profileName,
      storedSessionId: sessionId,
      release: files.close,
    );
  }

  @override
  Future<void> openSourceMessage(LibraryItem item) =>
      _onOpenSourceMessage(item);
}

/// Captured durable or boundary-anchored identity for editing a user prompt
/// while a turn is ongoing or after it settles into saved history.
final class PromptEditTarget {
  const PromptEditTarget._({
    required this.selected,
    required this.savedId,
    required this.previousSavedRowId,
    required this.humanOffsetAfterBoundary,
    required this.originalText,
    required this.originalDisplayText,
    required this.originalUserText,
    required this.hasAttachments,
    required this.submissionId,
  });

  final Map<String, dynamic> selected;
  final int? savedId;
  final int? previousSavedRowId;
  final int humanOffsetAfterBoundary;
  final String originalText;
  final String originalDisplayText;
  final String originalUserText;
  final bool hasAttachments;
  final String? submissionId;
}

typedef _RecentObservationCacheEntry = ({
  double lastActive,
  int messageCount,
  bool rowUnread,
  double? lastRead,
  int? localRead,
  double? time,
  String preview,
  bool unread,
});

final class _InChatMcpOAuthRelay {
  _InChatMcpOAuthRelay({required this.opId});

  final String opId;
  OAuthLoopback? _listener;
  String? flowId;
  Uri? expectedCallback;
  String? expectedState;
  bool relayed = false;
  bool _closed = false;

  bool get closed => _closed;

  void attach(OAuthLoopback listener) {
    _listener = listener;
  }

  void arm({
    required String flowId,
    required Uri expectedCallback,
    required String expectedState,
  }) {
    this.flowId = flowId;
    this.expectedCallback = expectedCallback;
    this.expectedState = expectedState;
  }

  Future<void> closeListenerOnly() async {
    final listener = _listener;
    _listener = null;
    if (listener != null) {
      await listener.close();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    flowId = null;
    expectedCallback = null;
    expectedState = null;
    await closeListenerOnly();
  }
}
