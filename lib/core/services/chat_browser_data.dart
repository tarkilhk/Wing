import 'server_files_browser.dart';
import '../models/transcript_message.dart';
import 'package:wing/core/models/chat_runtime.dart';
import '../models/profile_session_key.dart';
import 'package:wing/core/models/chat_list_status.dart';
import 'dart:math' as math;
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/chat_list_view.dart';
import '../models/browser_actions.dart';
import '../models/browser_mutation.dart';
import '../models/session_visibility.dart';
import '../models/chat_browser_preferences.dart';
import '../models/hermes_profile.dart';
import '../models/bots.dart';
import 'bots_repository.dart';
import 'bots_session.dart';
import 'profile_workspace_controller.dart';
import 'profile_gateway.dart' show ProfileCanonicalBotChat, ProfileGateway;
import 'connection_manager.dart'
    show DashboardHttpException, DashboardRequestNotSentException;
import 'workspace_connection_failure.dart';
import 'connection_diagnostics.dart';
import 'ws_client.dart' show JsonRpcError;

typedef _BrowserSources = ({
  List<Object> snapshots,
  Set<ProfileSessionKey> chats,
});

/// Authoritative vs. unsupported vs. unknown result of checking which agents
/// share a project (`U18`).
enum ProjectMembershipStatus {
  /// Server authoritatively returned the project's current agent membership.
  authoritative,

  /// Older server omits `agents` metadata or does not implement `projects.get`.
  unsupported,

  /// Membership could not be verified (timeout, network, or server error).
  unknown,
}

/// Result of a fresh project-membership lookup (`U18`).
final class ProjectMembershipLookup {
  const ProjectMembershipLookup._({
    required this.status,
    this.agents = const [],
    this.error,
  });

  ProjectMembershipLookup.authoritative(Iterable<String> agents)
    : this._(
        status: ProjectMembershipStatus.authoritative,
        agents: List.unmodifiable(agents),
      );

  const ProjectMembershipLookup.unsupported()
    : this._(status: ProjectMembershipStatus.unsupported);

  const ProjectMembershipLookup.unknown(String error)
    : this._(status: ProjectMembershipStatus.unknown, error: error);

  final ProjectMembershipStatus status;
  final List<String> agents;
  final String? error;

  bool get isAuthoritative => status == ProjectMembershipStatus.authoritative;
  bool get isUnsupported => status == ProjectMembershipStatus.unsupported;
  bool get isUnknown => status == ProjectMembershipStatus.unknown;
  bool get isShared => isAuthoritative && agents.length > 1;
}

/// Returns `true` only when the server explicitly reported that project
/// membership lookup is unsupported (`-32601` / `method_not_found`).
bool isUnsupportedProjectMembershipError(Object error) {
  final failure = error is DashboardRequestNotSentException
      ? error.cause
      : error;
  if (failure is JsonRpcError) {
    if (failure.code == -32601 || failure.reason == 'method_not_found') {
      return true;
    }
    final lower = failure.message.toLowerCase();
    return lower.contains('method not found') ||
        lower.contains('unknown method');
  }
  return false;
}

/// User-facing explanation when project membership could not be verified.
String describeProjectMembershipError(Object error) {
  final failure = error is DashboardRequestNotSentException
      ? error.cause
      : error;
  if (failure is TimeoutException) {
    return 'Could not verify which agents share this project before the request timed out. Retry before deleting.';
  }
  if (failure is StateError) {
    final message = failure.message.toString().trim();
    if (message.isNotEmpty) return message;
  }
  return 'Could not verify which agents share this project. Retry before deleting.';
}

/// Performs a fresh project-membership lookup and distinguishes authoritative
/// membership, explicit server non-support, and transient lookup failure.
Future<ProjectMembershipLookup> lookupProjectMembership(
  Future<List<String>?> Function() readAgents,
) async {
  try {
    final agents = await readAgents();
    if (agents == null) {
      return const ProjectMembershipLookup.unsupported();
    }
    final normalized = parseProjectAgents(agents) ?? const <String>[];
    return ProjectMembershipLookup.authoritative(normalized);
  } catch (error) {
    if (isUnsupportedProjectMembershipError(error)) {
      return const ProjectMembershipLookup.unsupported();
    }
    return ProjectMembershipLookup.unknown(
      describeProjectMembershipError(error),
    );
  }
}

/// Parses optional server-confirmed `agents` list on project metadata (`U18`).
List<String>? parseProjectAgents(Object? raw) {
  if (raw is! List) return null;
  final seen = <String>{};
  final result = <String>[];
  for (final item in raw) {
    if (item is! String) continue;
    final trimmed = item.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      result.add(trimmed);
    }
  }
  return List.unmodifiable(result);
}

/// Scope-bound undo token emitted after archiving a chat (`U24a`).
/// Cleared automatically when the active connection or profile changes.
final class ArchivedChatUndo {
  const ArchivedChatUndo({
    required this.connectionId,
    required this.profileName,
    required this.sessionId,
    required this.title,
  });

  final String connectionId;
  final String profileName;
  final String sessionId;
  final String title;

  bool matchesScope(WorkspaceScope scope) =>
      scope.connectionId == connectionId && scope.profileName == profileName;

  @override
  bool operator ==(Object other) =>
      other is ArchivedChatUndo &&
      connectionId == other.connectionId &&
      profileName == other.profileName &&
      sessionId == other.sessionId &&
      title == other.title;

  @override
  int get hashCode => Object.hash(connectionId, profileName, sessionId, title);
}

enum BrowserChoiceDecoration { status, profile, project, home }

/// Passive menu facts; the selected command carries its domain intent.
class BrowserFilterChoice {
  const BrowserFilterChoice({
    required this.id,
    required this.label,
    required this.decoration,
    required this.selected,
    required this.intent,
    this.status,
    this.project,
  });
  final String id;
  final String label;
  final BrowserChoiceDecoration decoration;
  final bool selected;
  final BrowserPreferenceIntent intent;
  final ChatListStatus? status;
  final BrowserProject? project;
}

final class ChatBrowserProjection {
  ChatBrowserProjection({
    required Iterable<ChatListEntry> entries,
    required Iterable<ChatListGroup> groups,
  }) : entries = List.unmodifiable(entries),
       groups = List.unmodifiable([
         for (final group in groups)
           ChatListGroup(
             group.key,
             group.label,
             List.unmodifiable(group.entries),
             project: group.project,
             scope: group.scope,
           ),
       ]);
  final List<ChatListEntry> entries;
  final List<ChatListGroup> groups;
}

class _BrowserValue<T> extends ValueNotifier<T> {
  _BrowserValue(super.value);
  int _depth = 0;
  bool _disposed = false;
  @override
  void notifyListeners() {
    if (_disposed) return;
    _depth++;
    try {
      super.notifyListeners();
    } finally {
      if (--_depth == 0 && _disposed) super.dispose();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_depth == 0) super.dispose();
  }
}

/// Removed rows remain valid until their last mounted listener detaches.
class _BrowserRow extends _BrowserValue<ChatListEntry> {
  _BrowserRow(super.value, this.onUnused);
  final VoidCallback onUnused;
  bool retired = false;

  bool get unused => !hasListeners;

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (retired && unused) onUnused();
  }
}

/// A read-only connection-wide index. Up to six profiles at a time, 100 rows
/// per request. Publication is generation guarded and never changes chat
/// ownership.
class _BrowserPage {
  _BrowserPage(Iterable<Map<String, dynamic>> source)
    : wire = List.unmodifiable(
        source.map((row) => Map<String, dynamic>.unmodifiable(row)),
      );
  final List<Map<String, dynamic>> wire;
}

final class ChatBrowserData extends ChangeNotifier {
  ChatBrowserData(this._controller, {this._readBotAppearances}) {
    _preferences = _controller.appPreferences.browserPreferencesFor(
      _controller.connectionIdentity,
    );
    _publishEntries();
    _workspaceRevision = _workspaceSource();
    _preferences.addListener(_preferencesChanged);
    _controller.browserChanges.addListener(_controllerChanged);
    _controller.browserMutations.addListener(_mutationChanged);
  }
  final ProfileWorkspaceController _controller;
  final Future<Map<ProfileSessionKey, BotRecord>> Function(
    Iterable<ProfileSessionKey> conversations,
  )?
  _readBotAppearances;
  BotsSession? _botAppearanceOwner;
  BotsSession get avatarOwner => _botAppearanceOwner ??= BotsSession(
    (_) async => [
      BotsRepository.forServer(
        _controller.administration(),
        groupObservations: _controller.groupObservations,
      ),
    ],
  );
  final _botAppearances = <ProfileSessionKey, BotRecord>{};
  BotRecord? botAppearance(ProfileSessionKey key) => _readBotAppearances != null
      ? _botAppearances[key]
      : _botAppearanceOwner?.cachedAppearance(key);
  late final ValueListenable<BrowserPreferencesFact> _preferences;
  final _arrangement = ChatListArrangement();
  bool _initialReadSettled = false;
  String _projectionQuery = '';
  BrowserPreferencesFact get viewPreferences => _preferences.value;

  Future<BrowserPreferencesSaveOutcome> chooseView(
    BrowserPreferenceIntent intent,
  ) {
    if (_disposed) {
      return Future.value(BrowserPreferencesSaveOutcome.retired);
    }
    final reorder =
        viewPreferences.canChoose &&
        intent.operation == BrowserPreferenceOperation.ordering;
    if (reorder) _arrangement.reset();
    final result = _controller.appPreferences.chooseBrowserPreferences(
      _controller.connectionIdentity,
      intent,
    );
    // An explicit ordering command establishes a fresh order even when its
    // enum already matches, or another pending choice makes the fact equal.
    if (reorder && !_disposed) _notify();
    return result;
  }

  BrowserPreferenceIntent groupingIntent(String id) =>
      BrowserPreferenceIntent.grouping(ChatGrouping.values.byName(id));
  BrowserPreferenceIntent orderingIntent(String id) =>
      BrowserPreferenceIntent.ordering(ChatOrdering.values.byName(id));
  BrowserPreferenceIntent detailIntent(String id) =>
      BrowserPreferenceIntent.detail(ChatDetail.values.byName(id));

  Future<void> verifyViewPreferences() async {
    try {
      await _controller.appPreferences.reload();
    } catch (_) {
      // The shared owner publishes its explicit unverified observation.
    }
  }

  void _preferencesChanged() {
    if (!_disposed) _notify();
  }

  bool _includesSavedDraft(String profile, String query) {
    if (_archived || query.isNotEmpty) return false;
    final view = viewPreferences.display;
    return view == null ||
        ((view.statuses.isEmpty ||
                view.statuses.contains(ChatListStatus.draft)) &&
            view.projects.isEmpty &&
            (view.profiles.isEmpty || view.profiles.contains(profile)));
  }

  bool _matchesView(ChatListEntry entry, String query) {
    if (!_controller.includesSession(entry.source, hidden: entry.hidden)) {
      return false;
    }
    final view = viewPreferences.display;
    if (view != null &&
        ((view.statuses.isNotEmpty && !view.statuses.contains(entry.status)) ||
            (view.profiles.isNotEmpty &&
                !view.profiles.contains(entry.profile)) ||
            (view.projects.isNotEmpty &&
                !view.projects.contains(entry.projectKey)))) {
      return false;
    }
    return query.isEmpty ||
        '${entry.title} ${entry.preview}'.toLowerCase().contains(query) ||
        (_searchMatches[entry.profile]?.contains(entry.id) ?? false) ||
        (entry.isBotChat &&
            (_searchMatches[entry.profile]?.contains(
                  _canonicalBotChats[entry.profile]?.tipId,
                ) ??
                false));
  }

  /// The view supplies its transient query; this owner supplies membership,
  /// stable ordering, grouping and current saved-filter intent.
  ChatBrowserProjection project(String query) {
    _projectionQuery = query;
    final visible = _entries
        .where((entry) => _matchesView(entry, query))
        .toList();
    final view = viewPreferences.display;
    if (view == null) {
      // An explicitly unavailable preference does not impersonate a default.
      return ChatBrowserProjection(
        entries: visible,
        groups: visible.isEmpty
            ? const []
            : [ChatListGroup('all', 'Chats', visible)],
      );
    }
    final sourceVisible = _entries
        .where(
          (entry) =>
              _controller.includesSession(entry.source, hidden: entry.hidden),
        )
        .toList();
    final empty = <ChatListGroup>[];
    if (view.grouping == ChatGrouping.project &&
        !_archived &&
        query.isEmpty &&
        view.statuses.isEmpty) {
      for (final profile in _controller.discovery?.profiles ?? []) {
        if (view.profiles.isNotEmpty && !view.profiles.contains(profile.name)) {
          continue;
        }
        for (final project in _projectRows(profile.name)) {
          final key = '${profile.name}/${project['id']}';
          if (project['isNoProject'] == true ||
              sourceVisible.any((entry) => entry.projectKey == key) ||
              view.projects.isNotEmpty && !view.projects.contains(key)) {
            continue;
          }
          empty.add(
            ChatListGroup(
              key,
              project['name'].toString(),
              [],
              project: BrowserProject.fromWire(project),
              scope: _controller.browserResource(profile.name).scope,
            ),
          );
        }
      }
    }
    // Startup previews and pages are still establishing the list. Do not freeze
    // their partial order before the first connection-wide read has settled.
    if (!_initialReadSettled) _arrangement.reset();
    final arranged = _arrangement.apply(
      sourceVisible,
      view.grouping,
      view.ordering,
      emptyGroups: empty,
    );
    final keys = visible.map((entry) => entry.sessionKey).toSet();
    return ChatBrowserProjection(
      entries: visible,
      groups: [
        for (final group in arranged)
          if (group.entries.isEmpty ||
              group.entries.any((entry) => keys.contains(entry.sessionKey)))
            ChatListGroup(
              group.key,
              group.label,
              group.entries
                  .where((entry) => keys.contains(entry.sessionKey))
                  .toList(),
              project: group.project,
              scope: group.scope,
            ),
      ],
    );
  }

  List<BrowserFilterChoice> filterChoices(BrowserFilter filter) {
    final selected =
        viewPreferences.display?.filter(filter) ?? const <String>{};
    BrowserFilterChoice choice(
      String id,
      String label,
      BrowserChoiceDecoration decoration, {
      ChatListStatus? status,
      BrowserProject? project,
    }) => BrowserFilterChoice(
      id: id,
      label: label,
      decoration: decoration,
      selected: selected.contains(id),
      intent: BrowserPreferenceIntent.toggle(filter, id),
      status: status,
      project: project,
    );
    switch (filter) {
      case BrowserFilter.status:
        return [
          for (final value in ChatListStatus.values)
            choice(
              value.name,
              value.label,
              BrowserChoiceDecoration.status,
              status: value,
            ),
        ];
      case BrowserFilter.profile:
        final profiles = [...?_controller.discovery?.profiles]
          ..sort(HermesProfile.compareForDisplay);
        return [
          for (final profile in profiles)
            choice(
              profile.name,
              profile.label,
              BrowserChoiceDecoration.profile,
            ),
        ];
      case BrowserFilter.project:
        final profiles = viewPreferences.display?.profiles ?? const <String>{};
        final recency = <String, num>{};
        for (final entry in _entries.where(
          (entry) =>
              _controller.includesSession(entry.source, hidden: entry.hidden),
        )) {
          final time = entry.updatedAt;
          if (time > (recency[entry.projectKey] ?? 0)) {
            recency[entry.projectKey] = time;
          }
        }
        final projects =
            <BrowserFilterChoice>[
              for (final profile in _controller.discovery?.profiles ?? [])
                if (profiles.isEmpty || profiles.contains(profile.name)) ...[
                  choice(
                    '${profile.name}/home',
                    '< ${profile.name} >',
                    BrowserChoiceDecoration.home,
                  ),
                  for (final project in _projectRows(profile.name))
                    if (project['isNoProject'] != true)
                      choice(
                        '${profile.name}/${project['id']}',
                        '${project['name']} · ${profile.label}',
                        BrowserChoiceDecoration.project,
                        project: BrowserProject.fromWire(project),
                      ),
                ],
            ]..sort((a, b) {
              final recent = (recency[b.id] ?? 0).compareTo(recency[a.id] ?? 0);
              return recent != 0
                  ? recent
                  : a.label.toLowerCase().compareTo(b.label.toLowerCase());
            });
        return projects;
    }
  }

  BrowserReadState get state => BrowserReadState(
    available:
        _projects.isNotEmpty ||
        (_controller.discovery?.profiles.any(
              (profile) => _controller.browserResource(profile.name).loaded,
            ) ??
            false),
    archived: _archived,
    loading: _loading,
    searching: _searching,
    searchLimited: _searchLimited,
    searchError: _searchError,
    profiles: {
      for (final profile in _controller.discovery?.profiles ?? [])
        profile.name: BrowserProfileRead(
          error: _errors[profile.name],
          complete: _complete.contains(profile.name),
          searchMatches: _searchMatches[profile.name] ?? const <String>{},
        ),
    },
  );
  BrowserWorkspaceState get workspace {
    final visibility = _controller.visibilityControl;
    return BrowserWorkspaceState(
      initialized: _controller.initialized,
      profiles: _controller.discovery?.profiles ?? const [],
      scope: _controller.current?.scope,
      switching: _controller.switching,
      repairRequired: _controller.requiresProfileSelectionRepair,
      repairBusy:
          _controller.requiresProfileSelectionRepair &&
          _controller.profileSelectionRepairBusy,
      recovering: _controller.recovering,
      offline: _controller.current?.offlineSnapshot == true,
      mutating:
          _controller.current?.creatingProject == true ||
          _controller.current?.mutatingSessions.isNotEmpty == true,
      error: _controller.error,
      visibility: _controller.sessionVisibility,
      visibilityNotice: visibility.notice,
      visibilityError: visibility.error,
      canChooseVisibility: visibility.choose != null,
    );
  }

  String? get readFailure {
    if (_errors.isEmpty) return null;
    if (_errors.length == 1) return _errors.values.single;
    return _errors.keys.any(hasCompleteSnapshot)
        ? 'Could not refresh chats for ${_errors.keys.join(', ')}.'
        : 'Could not finish loading chats for ${_errors.keys.join(', ')}.';
  }

  final _actions = <BrowserActionSession>{};
  final _recentsYieldWakeups = <void Function()>[];
  int _openGeneration = 0;
  String? _opening;
  bool _running = false;
  bool _started = false;
  bool _visitStarted = false;
  bool _reportedInitialLoad = false;

  void _beginInitialLoad() {
    if (_reportedInitialLoad || _disposed) return;
    _reportedInitialLoad = true;
    _controller.beginInitialBrowserLoad();
  }

  void _wakeRecentsYields() {
    if (_recentsYieldWakeups.isEmpty) return;
    final wakeups = List<void Function()>.of(_recentsYieldWakeups);
    _recentsYieldWakeups.clear();
    for (final wake in wakeups) {
      wake();
    }
  }

  Future<void> _yieldWhileRecentsLoading(bool Function() isActive) async {
    if (!isActive() || !_controller.recentsLoading) return;
    final done = Completer<void>();
    void check() {
      if (done.isCompleted) return;
      if (!isActive() || !_controller.recentsLoading) {
        done.complete();
      }
    }

    _controller.addListener(check);
    _recentsYieldWakeups.add(check);
    try {
      check();
      await done.future;
    } finally {
      _controller.removeListener(check);
      _recentsYieldWakeups.remove(check);
    }
  }

  void _endInitialLoad() {
    if (!_reportedInitialLoad) return;
    _reportedInitialLoad = false;
    _controller.endInitialBrowserLoad();
  }

  void start() {
    if (_disposed) return;
    _visitStarted = true;
    _controllerChanged();
  }

  Object? _workspaceRevision;
  String? _notice;
  String? get notice => _notice;
  ArchivedChatUndo? _pendingArchiveUndo;
  ArchivedChatUndo? get pendingArchiveUndo => _pendingArchiveUndo;
  bool get busy => _running;

  void _recordArchiveUndo(ArchivedChatUndo undo) {
    if (_disposed) return;
    _pendingArchiveUndo = undo;
    _notify();
  }

  void clearArchiveUndo([ArchivedChatUndo? undo]) {
    if (_disposed || _pendingArchiveUndo == null) return;
    if (undo != null && _pendingArchiveUndo != undo) return;
    _pendingArchiveUndo = null;
    _notify();
  }

  /// Reverses a scoped archive mutation if the active connection and profile
  /// still match [undo]. Clears stale undo records without writing.
  Future<bool> undoArchive(ArchivedChatUndo undo) async {
    if (_disposed) return false;
    final currentScope = _controller.current?.scope;
    if (currentScope == null ||
        _controller.switching ||
        !undo.matchesScope(currentScope)) {
      clearArchiveUndo(undo);
      return false;
    }
    if (_pendingArchiveUndo == undo) {
      _pendingArchiveUndo = null;
      _notify();
    }
    try {
      await _controller.mutateSession(
        ProfileSessionKey(currentScope, undo.sessionId),
        changes: const {'archived': false},
        canDispatch: () =>
            !_disposed &&
            !_controller.switching &&
            _controller.current?.scope == currentScope,
      );
      return !_disposed;
    } catch (error) {
      if (!_disposed) {
        _notice = error is StateError
            ? error.message.toString()
            : 'Could not restore the archived chat. Please retry.';
        _notify();
      }
      return false;
    }
  }

  /// Optional server-confirmed agent/profile list sharing [projectId] on
  /// [profile], or null when project metadata omits `agents`.
  List<String>? projectAgents(String profile, String projectId) {
    final row = _projectRows(profile)
        .where((project) => project['id'] == projectId)
        .firstOrNull;
    return parseProjectAgents(row?['agents']);
  }
  Future<bool> run(Future<void> Function() command) async {
    if (_disposed || _running) return false;
    _running = true;
    _notice = null;
    _notify();
    try {
      if (_disposed) return false;
      await command();
      return !_disposed;
    } catch (error) {
      if (!_disposed) {
        _notice = error is StateError
            ? error.message.toString()
            : 'Could not complete that action. Please retry.';
      }
      return false;
    } finally {
      _running = false;
      _notify();
    }
  }

  Future<void> open(ChatListEntry entry) async {
    if (_disposed || _running || _opening == entry.key) return;
    final generation = ++_openGeneration;
    _opening = entry.key;
    bool active() => !_disposed && generation == _openGeneration;
    try {
      await _controller.openBrowserSession(
        entry.sessionKey,
        title: entry.title,
        isCurrentRequest: active,
      );
    } catch (error) {
      if (active()) {
        _notice = error is StateError
            ? error.message.toString()
            : 'Could not open that chat. Please retry.';
      }
    } finally {
      if (active()) {
        _opening = null;
        _notify();
      }
    }
  }

  Future<bool> _select(WorkspaceScope scope) async {
    if (_disposed) return false;
    if (_controller.current?.scope != scope &&
        !await _controller.switchProfile(
          scope.profileName,
          resetNavigation: true,
        )) {
      return false;
    }
    return !_disposed &&
        _controller.current?.scope == scope &&
        !_controller.switching;
  }

  BrowserActionSession _issue(
    ProfileWorkspaceData resource, {
    ChatListEntry? entry,
    BrowserProject? project,
    BrowserDraft? draft,
  }) {
    if (_disposed ||
        !identical(_controller.current, resource) ||
        _controller.switching) {
      throw StateError('Profile changed. Open the menu again.');
    }
    final issued = BrowserActionSession._(
      this,
      resource,
      entry: entry,
      project: project,
      draft: draft,
    );
    _actions.add(issued);
    return issued;
  }

  Future<BrowserActionSession?> actionsFor(ChatListEntry entry) async {
    if (!_controller.owns(entry.sessionKey) || !await _select(entry.scope)) {
      return null;
    }
    return _issue(_controller.current!, entry: entry);
  }

  Future<BrowserActionSession?> projectActionsFor(
    WorkspaceScope scope,
    BrowserProject project,
  ) async {
    if (!await _select(scope)) return null;
    return _issue(_controller.current!, project: project);
  }

  Future<BrowserActionSession?> draftActionsFor(BrowserDraft draft) async {
    if (!await _select(draft.key.workspace)) return null;
    return _issue(_controller.current!, draft: draft);
  }

  BrowserActionSession chatActionsFor(ProfileSessionKey key) {
    final resource = _controller.current;
    if (resource == null ||
        resource.scope != key.workspace ||
        !_controller.owns(key)) {
      throw StateError('Profile changed. Open the chat actions again.');
    }
    final raw = resource.sessions
        .where((row) => row['id'] == key.sessionId)
        .firstOrNull;
    final chat = resource.chats[key.sessionId];
    final entry =
        _entries.where((entry) => entry.sessionKey == key).firstOrNull ??
        ChatListEntry.fromWire(
          scope: key.workspace,
          row: {
            ...?raw,
            'id': key.sessionId,
            'title': chat?.title ?? raw?['title'] ?? '',
          },
          clientName: chat?.clientName ?? resource.clientNameFor(key.sessionId),
          status: ChatListStatus.idle,
        );
    return _issue(resource, entry: entry);
  }

  List<BrowserDraft> savedDrafts(
    String query,
    Iterable<ChatListEntry> visible,
  ) => List.unmodifiable([
    for (final profile in workspace.profiles)
      if (_includesSavedDraft(profile.name, query))
        for (final draft in _controller.savedDrafts(
          _controller.browserResource(profile.name).scope,
        ))
          if (!visible.any(
            (entry) =>
                entry.profile == profile.name && entry.id == draft.sessionId,
          ))
            BrowserDraft(
              key: ProfileSessionKey(
                _controller.browserResource(profile.name).scope,
                draft.sessionId,
              ),
              text: draft.text,
              attachmentCount: draft.attachmentCount,
              queuedCount: draft.queuedCount,
              submissionUncertain: draft.submissionUncertain,
            ),
  ]);
  Future<void> openDraft(BrowserDraft draft) async {
    final action = await draftActionsFor(draft);
    if (action == null) return;
    try {
      await action.perform(BrowserAction.editDraft);
    } finally {
      action.dispose();
    }
  }

  Future<void> markVisibleRead(String query) async {
    final captured = project(
      query,
    ).entries.where((entry) => entry.unread).toList();
    for (final entry in captured) {
      if (_disposed) return;
      if (!await _select(entry.scope)) {
        throw StateError('Could not open ${entry.profile}.');
      }
      final resource = _controller.current!;
      await _controller.mutateSession(
        entry.sessionKey,
        changes: {'unread': false},
        canDispatch: () =>
            !_disposed && identical(_controller.current, resource),
      );
    }
  }

  List<HermesProfile> get creationProfiles => List.unmodifiable(
    [...workspace.profiles]
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase())),
  );
  String? get suggestedCreationProfile =>
      viewPreferences.display?.profiles.length == 1
      ? viewPreferences.display!.profiles.single
      : creationProfiles.length == 1
      ? creationProfiles.single.name
      : null;
  Future<bool> chooseCreationProfile(String name) async {
    if (_disposed || !creationProfiles.any((profile) => profile.name == name)) {
      return false;
    }
    if (_controller.current?.scope.profileName != name &&
        !await _controller.switchProfile(name, resetNavigation: true)) {
      return false;
    }
    if (_disposed || _controller.current?.scope.profileName != name) {
      return false;
    }
    await _controller.selectProject(null);
    return !_disposed && _controller.current?.scope.profileName == name;
  }

  Future<void> createProject({
    required Future<void> Function(
      ServerFilesBrowser Function(),
      Future<String> Function(),
      Future<void> Function(ProjectDraft),
    )
    showEditor,
  }) async {
    final resource = _controller.current;
    if (_disposed || resource == null || _controller.switching) return;
    bool active() =>
        !_disposed &&
        identical(_controller.current, resource) &&
        !_controller.switching;
    await showEditor(
      () =>
          ServerFilesBrowser(files: resource.gateway.files, isCurrent: active),
      () async {
        if (!active()) {
          throw StateError('Profile changed. Open the project dialog again.');
        }
        final path = await resource.gateway.files.defaultDirectory();
        if (!active()) {
          throw StateError('Profile changed. Open the project dialog again.');
        }
        return path;
      },
      (draft) async {
        if (!active()) {
          throw StateError('Profile changed. Open the project dialog again.');
        }
        await _controller.createProject(
          draft.name.trim(),
          draft.path.trim(),
          color: draft.color,
          icon: draft.icon,
          canDispatch: active,
        );
      },
    );
  }

  Future<void> newChat(String profileName) async {
    if (!_disposed) {
      await _controller.createBrowserChat(
        profileName: profileName,
        canDispatch: () => !_disposed,
      );
    }
  }

  Future<void> retryConnection() async {
    if (!_disposed) await _controller.retry();
  }

  Future<void> selectProfile(String name) async {
    if (!_disposed) await _controller.switchProfile(name);
  }

  Future<void> toggleVisibility() async {
    if (_disposed) return;
    await _controller.toggleSessionVisibility();
    if (!_disposed) await refresh(archivedOnly: _archived);
  }

  Future<void> chooseVisibility(SessionVisibility visibility) async {
    if (_disposed) return;
    await _controller.setSessionVisibility(visibility);
    if (!_disposed) await refresh(archivedOnly: _archived);
  }

  int _notifications = 0;
  bool _storageDisposed = false;
  void _notify() {
    if (_disposed) return;
    _notifications++;
    try {
      super.notifyListeners();
    } finally {
      if (--_notifications == 0 && _disposed && !_storageDisposed) {
        _disposeStorage();
        super.dispose();
      }
    }
  }

  void _disposeStorage() {
    if (_storageDisposed) return;
    _storageDisposed = true;
    _rowChanges.dispose();
    for (final value in _values.values) {
      value.dispose();
    }
  }

  final _values = <ProfileSessionKey, _BrowserRow>{};
  final _positions = <ProfileSessionKey, int>{};
  final _localEntries = <ProfileSessionKey>{};
  _BrowserSources _sources = (snapshots: [], chats: {});
  Set<ProfileSessionKey> _activityKeys = {};
  List<ChatListEntry> _entries = [];
  final _rowChanges = _BrowserValue<Set<ProfileSessionKey>>(
    Set<ProfileSessionKey>.unmodifiable(const <ProfileSessionKey>{}),
  );
  ValueListenable<Set<ProfileSessionKey>> get rowChanges => _rowChanges;
  final _sessionMutations = <ProfileSessionKey, SessionBrowserMutation>{};
  final _projectMutations = <(String, String), ProjectBrowserMutation>{};
  int _mutationRevision = 0;
  bool _mutationRefreshScheduled = false;

  void _mutationChanged() {
    if (_disposed) return;
    switch (_controller.browserMutations.value) {
      case SessionTitleObservation observation:
        _recordSessionMutation(
          SessionBrowserMutation(
            observation.owner,
            observation.id,
            changes: {'title': observation.title},
          ),
        );
        // This observation is complete. Keep it over an older in-flight
        // snapshot without starting or repeating any catalog reads.
        _changed();
        return;
      case SessionBrowserMutation mutation:
        _recordSessionMutation(mutation);
      case ProjectBrowserMutation mutation:
        _projectMutations[(mutation.owner.profileName, mutation.id)] = mutation;
      case null:
        return;
    }
    _mutationRevision++;
    _changed();
    if (_mutationRefreshScheduled) return;
    _mutationRefreshScheduled = true;
    scheduleMicrotask(() {
      _mutationRefreshScheduled = false;
      if (!_disposed) {
        unawaited(_startRefresh(archivedOnly: _archived, failedOnly: false));
      }
    });
  }

  void _recordSessionMutation(SessionBrowserMutation mutation) {
    final key = ProfileSessionKey(mutation.owner, mutation.id);
    final previous = _sessionMutations[key];
    _sessionMutations[key] = SessionBrowserMutation(
      mutation.owner,
      mutation.id,
      changes: {...?previous?.changes, ...mutation.changes},
      projectId: mutation.changes.containsKey('cwd')
          ? mutation.projectId
          : mutation.projectId ?? previous?.projectId,
      deleted: mutation.deleted,
    );
  }

  List<Map<String, dynamic>> _projectRows(String profile) {
    final merged = {
      for (final project
          in _projects[profile] ??
              _controller.browserResource(profile).projects)
        project['id'] as String: project,
    };
    for (final entry in _projectMutations.entries) {
      if (entry.key.$1 != profile) continue;
      final project = entry.value.project;
      if (project == null) {
        merged.remove(entry.key.$2);
      } else {
        merged[entry.key.$2] = {...?merged[entry.key.$2], ...project};
      }
    }
    return merged.values.where(ProfileGateway.isSavedProject).toList();
  }

  List<ChatListEntry> get entries => List.unmodifiable(_entries);
  @visibleForTesting
  int get retainedRowCount => _values.length;
  ValueListenable<ChatListEntry> row(ProfileSessionKey key) => _values[key]!;

  void _retireRow(ProfileSessionKey key, _BrowserRow row) {
    if (_disposed ||
        !row.retired ||
        !row.unused ||
        !identical(_values[key], row)) {
      return;
    }
    _values.remove(key);
    row.dispose();
  }

  String? _runtimeLabel(ProfileChat? chat) => chat?.runtime.reconnecting == true
      ? 'Reconnecting'
      : chat?.runtime.execution == ChatExecution.failed
      ? 'Failed'
      : null;

  bool _sameEntry(ChatListEntry a, ChatListEntry b) => a == b;
  bool _samePlacement(ChatListEntry a, ChatListEntry b) =>
      a.projectKey == b.projectKey &&
      a.pinned == b.pinned &&
      a.source == b.source &&
      a.project == b.project;

  Object _workspaceSource() => (
    _controller.initialized,
    _controller.current,
    _controller.discovery,
    _controller.error,
    _controller.switching,
    _controller.requiresProfileSelectionRepair,
    _controller.requiresProfileSelectionRepair &&
        _controller.profileSelectionRepairBusy,
    _controller.recovering,
    _controller.current?.offlineSnapshot,
    _controller.current?.mutatingSessions.length,
    _controller.current?.creatingProject,
    _controller.sessionVisibility,
    _controller.savedDraftRevision,
  );

  void _controllerChanged() {
    if (_disposed) return;
    final activeScope = _controller.current?.scope;
    if (_pendingArchiveUndo != null &&
        (activeScope == null ||
            !_pendingArchiveUndo!.matchesScope(activeScope))) {
      _pendingArchiveUndo = null;
      _notify();
      if (_disposed) return;
    }
    for (final action in _actions.toList()) {
      if (!identical(_controller.current, action._resource) ||
          _controller.switching) {
        action._revoke();
      }
    }
    if (_disposed) return;
    final nextWorkspace = _workspaceSource();
    if (nextWorkspace != _workspaceRevision) {
      _workspaceRevision = nextWorkspace;
      _notify();
      if (_disposed) return;
    }
    if (_visitStarted &&
        !_started &&
        _controller.discovery != null &&
        (_controller.current != null || _controller.startupBrowserReady)) {
      _started = true;
      _beginInitialLoad();
      unawaited(_refreshInitial());
    }
    final key = _controller.browserChanges.value.chat;
    if (key != null) {
      if (_positions.containsKey(key)) {
        _refreshRow(key);
      } else if (!_sources.chats.contains(key)) {
        if (_publishEntries()) _notify();
      }
      return;
    }
    final sources = _readSources();
    final membershipChanged =
        sources.chats
            .difference(_sources.chats)
            .any((key) => !_positions.containsKey(key)) ||
        _sources.chats.difference(sources.chats).any(_localEntries.contains);
    if (!listEquals(sources.snapshots, _sources.snapshots) ||
        membershipChanged) {
      if (_publishEntries(sources)) _notify();
      return;
    }
    _sources = sources;
    final active = _controller.browserRuntimeKeys.toSet();
    for (final key in {..._activityKeys, ...active}) {
      if (_positions.containsKey(key)) _refreshRow(key);
    }
    _activityKeys = active;
  }

  _BrowserSources _readSources() {
    final snapshots = <Object>[];
    final chats = <ProfileSessionKey>{};
    for (final profile in _controller.discovery?.profiles ?? []) {
      final owner = _controller.browserResource(profile.name);
      snapshots.add((
        profile.name,
        owner.sessions,
        owner.sessionGeneration,
        owner.projects,
        owner.projectGeneration,
        owner.archivedOnly,
        owner.offlineSnapshot,
        owner.deletedSessions.length,
        owner.quarantinedSessions.length,
        owner.clientNamesRevision,
      ));
      chats.addAll(owner.chats.values.map((chat) => chat.key));
    }
    return (snapshots: snapshots, chats: chats);
  }

  void _refreshRow(ProfileSessionKey key) {
    final before = _values[key]!.value;
    final chat = _controller.browserChat(key);
    final runtime = chat?.listObservation;
    final activity =
        chat?.runtime.activity(
          backgroundWorking: chat.subagents.any((item) => !item.isTerminal),
        ) ??
        _controller.reportedActivityFor(key);
    final status = chatListStatus(
      {'unread': before.unread, 'message_count': before.messageCount},
      runtime: runtime,
      activity: activity,
    );
    final next = _localEntries.contains(key) && chat != null
        ? ChatListEntry.fromWire(
            scope: before.scope,
            row: {..._localRow(chat), 'hidden': before.hidden},
            project: before.project,
            status: status,
            runtimeLabel: _runtimeLabel(chat),
            clientName: chat.clientName ?? before.clientName,
            isBotChat: before.isBotChat,
          )
        : before.withRuntime(status, _runtimeLabel(chat));
    if (_sameEntry(before, next)) return;
    _entries[_positions[key]!] = next;
    _values[key]!.value = next;
    if (_disposed) return;
    _rowChanges.value = Set.unmodifiable({key});
    if (_matchesView(before, _projectionQuery) !=
            _matchesView(next, _projectionQuery) &&
        !_disposed) {
      _notify();
    }
  }

  /// Reconcile saved snapshots only on a workspace/data change. Transcript
  /// deltas use the single-row path above and never rebuild this index.
  bool _publishEntries([_BrowserSources? sources]) {
    _sources = sources ?? _readSources();
    _activityKeys = _controller.browserRuntimeKeys.toSet();
    final next = _readEntries();
    var structural = next.length != _entries.length;
    var membershipChanged = false;
    final changed = <ProfileSessionKey>{};
    for (final entry in next) {
      final key = entry.sessionKey;
      final before = _values[key]?.value;
      if (!_positions.containsKey(key) || before == null) {
        structural = true;
      } else if (!_samePlacement(before, entry)) {
        structural = true;
      }
      if (before != null &&
          _matchesView(before, _projectionQuery) !=
              _matchesView(entry, _projectionQuery)) {
        membershipChanged = true;
      }
      if (before == null || !_sameEntry(before, entry)) changed.add(key);
    }
    if (structural) {
      _entries = next;
      _positions.clear();
      for (var i = 0; i < next.length; i++) {
        _positions[next[i].sessionKey] = i;
      }
    }
    for (final entry in next) {
      final key = entry.sessionKey;
      _values[key]?.retired = false;
      if (!_values.containsKey(key)) {
        late final _BrowserRow row;
        row = _BrowserRow(entry, () => _retireRow(key, row));
        _values[key] = row;
      } else if (changed.contains(key)) {
        _entries[_positions[key]!] = entry;
        _values[key]!.value = entry;
        if (_disposed) return false;
      }
      _values[key]!.retired = false;
    }
    for (final item in _values.entries.toList()) {
      if (!_positions.containsKey(item.key)) {
        item.value.retired = true;
        _retireRow(item.key, item.value);
      }
    }
    if (_disposed) return false;
    if (changed.isNotEmpty) _rowChanges.value = Set.unmodifiable(changed);
    // Row listeners render changed facts, but only this owner publishes the
    // list arrangement when a refreshed row enters or leaves its filter/query.
    return structural || membershipChanged;
  }

  Map<String, dynamic> _localRow(ProfileChat chat) => {
    'id': chat.key.sessionId,
    'title': chat.title,
    'source': chat.source,
    if (chat.clientName != null) 'client_name': chat.clientName,
    'parent_session_id': chat.parentSessionId,
    'message_count': chat.reading.messages.length,
    'last_active': chat.lastActive,
    'archived': chat.archived,
    'hidden': chat.hidden != false,
  };
  final _canonicalBotChats = <String, ProfileCanonicalBotChat>{};
  final _rows = <String, _BrowserPage>{};
  final _projects = <String, List<Map<String, dynamic>>>{};
  final _liveProjects = <String>{};
  final _errors = <String, String>{};
  final _complete = <String>{};
  final _completeSnapshots = <String>{};
  bool hasCompleteSnapshot(String profile) =>
      _completeSnapshots.contains(profile);
  final _retryableProfiles = <String>{};
  final _pendingProfiles = <String>{};
  final _searchFailures = <String>{};
  final _retryableSearch = <String>{};
  final _pendingSearch = <String>{};
  String _query = '';
  final _searchRows = <String, _BrowserPage>{};
  final _baselineRows = <String, Map<String, Map<String, dynamic>>>{};
  final _searchMatches = <String, Set<String>>{};
  bool _loading = false;
  bool _searching = false;
  bool _searchLimited = false;
  String? _searchError;
  int _generation = 0, _searchGeneration = 0;
  bool _disposed = false;
  bool _readActive = true;
  bool? _deferredRefreshArchived;
  bool _archived = false;
  Future<void>? _refreshing;
  bool? _refreshingArchived;
  SessionVisibility? _refreshingVisibility;

  /// The view forwards lifecycle admission; this owner retires read generations
  /// and remembers unfinished profiles. Shared conversation sockets stay owned
  /// by the workspace, and late background failures cannot become list errors.
  void setReadActive(bool active) {
    if (_disposed || _readActive == active) return;
    _readActive = active;
    if (!active) {
      _retryableProfiles.addAll(_pendingProfiles);
      _retryableSearch.addAll(_pendingSearch);
      _pendingProfiles.clear();
      _pendingSearch.clear();
      _generation++;
      _searchGeneration++;
      _visitRefreshGeneration++;
      _refreshing = null;
      _loading = false;
      _searching = false;
      _changed();
      return;
    }
    // A fresh visible attempt replaces a temporary failure with progress.
    // Permanent failures remain actionable until an explicit refresh.
    _errors.removeWhere((profile, _) => _retryableProfiles.contains(profile));
    _searchFailures.removeAll(_retryableSearch);
    _searchError = _searchFailures.isEmpty
        ? null
        : 'Some message searches failed. Loaded titles still match.';
    final deferred = _deferredRefreshArchived;
    _deferredRefreshArchived = null;
    if (deferred != null) {
      unawaited(refresh(archivedOnly: deferred));
    } else {
      unawaited(recover());
    }
    _changed();
  }

  void _changed() {
    if (!_disposed) {
      _publishEntries();
      if (!_disposed) _notify();
    }
  }

  bool get needsRecovery =>
      !_loading && _retryableProfiles.isNotEmpty ||
      !_searching && _retryableSearch.isNotEmpty;

  Future<void> recover() async {
    if (_disposed || !_readActive) return;
    await Future.wait([
      if (!_loading && _retryableProfiles.isNotEmpty)
        _startRefresh(archivedOnly: _archived, failedOnly: true),
      if (!_searching && _retryableSearch.isNotEmpty)
        _search(_query, failedOnly: true),
    ]);
  }

  int _visitRefreshGeneration = 0;

  Future<void> _refreshInitial() async {
    try {
      final visit = ++_visitRefreshGeneration;
      await _startRefresh(
        archivedOnly: _archived,
        failedOnly: false,
        initialAutomatic: true,
      );
      if (_disposed || !_readActive || visit != _visitRefreshGeneration) {
        return;
      }
      if (!_disposed) {
        unawaited(
          _controller.refreshActivity(discovery: _controller.discovery),
        );
      }
    } finally {
      _endInitialLoad();
    }
  }

  Future<void> refresh({required bool archivedOnly}) async {
    final visit = ++_visitRefreshGeneration;
    await _startRefresh(archivedOnly: archivedOnly, failedOnly: false);
    if (_disposed ||
        !_readActive ||
        visit != _visitRefreshGeneration ||
        _archived != archivedOnly) {
      return;
    }
    if (!_disposed) unawaited(_controller.refreshActivity());
  }

  Future<void> _startRefresh({
    required bool archivedOnly,
    required bool failedOnly,
    bool initialAutomatic = false,
  }) {
    final active = _refreshing;
    if (_disposed) return Future.value();
    if (!_readActive) {
      _deferredRefreshArchived = archivedOnly;
      return Future.value();
    }
    if (active != null &&
        _refreshingArchived == archivedOnly &&
        _refreshingVisibility == _controller.sessionVisibility) {
      return active;
    }
    if (_refreshingArchived != archivedOnly) _arrangement.reset();
    _refreshingArchived = archivedOnly;
    _refreshingVisibility = _controller.sessionVisibility;
    late final Future<void> pending;
    pending =
        _drainRefresh(
          archivedOnly: archivedOnly,
          failedOnly: failedOnly,
          initialAutomatic: initialAutomatic,
        ).whenComplete(() {
          if (identical(_refreshing, pending)) _refreshing = null;
        });
    return _refreshing = pending;
  }

  Future<void> _drainRefresh({
    required bool archivedOnly,
    required bool failedOnly,
    bool initialAutomatic = false,
  }) async {
    var recoverOnly = failedOnly;
    var reuseInitial = initialAutomatic;
    while (!_disposed) {
      final revision = _mutationRevision;
      final generation = _generation + 1;
      await _refresh(
        archivedOnly: archivedOnly,
        failedOnly: recoverOnly,
        initialAutomatic: reuseInitial,
      );
      reuseInitial = false;
      if (_disposed || _archived != archivedOnly || generation != _generation) {
        return;
      }
      if (!recoverOnly && revision == _mutationRevision && _query.isNotEmpty) {
        await _search(_query);
      }
      if (_disposed ||
          generation != _generation ||
          revision == _mutationRevision) {
        return;
      }
      // One more read covers every mutation confirmed during the in-flight
      // snapshot. Readers coalesce; mutations are never replayed.
      recoverOnly = false;
    }
  }

  Future<void> _refresh({
    required bool archivedOnly,
    required bool failedOnly,
    bool initialAutomatic = false,
  }) async {
    final generation = ++_generation;
    _wakeRecentsYields();
    final visibility = _controller.sessionVisibility;
    final requestVisibility = visibility ?? SessionVisibility.chats;
    if (!failedOnly) {
      _searchGeneration++;
      _pendingSearch.clear();
      _searching = false;
      _searchFailures.clear();
      _retryableSearch.clear();
      _searchError = null;
    }
    if (_archived != archivedOnly) {
      _rows.clear();
      _projects.clear();
      _liveProjects.clear();
      _searchMatches.clear();
      _searchRows.clear();
      _completeSnapshots.clear();
    }
    _archived = archivedOnly;
    _loading = true;
    final initialWatch = initialAutomatic ? (Stopwatch()..start()) : null;
    var deferredProjectsCount = 0;
    var pagesFetched = 0;
    var firstPagesMs = -1;
    final preferredProfiles =
        viewPreferences.display?.profiles ?? const <String>{};
    final currentProfile = _controller.current?.scope.profileName;
    int profilePriority(HermesProfile profile) {
      if (preferredProfiles.contains(profile.name)) return 0;
      if (profile.name == currentProfile) return 1;
      return 2;
    }

    final indexedProfiles = (_controller.discovery?.profiles ?? [])
        .where((p) => !failedOnly || _retryableProfiles.contains(p.name))
        .indexed
        .toList()
      ..sort((a, b) {
        final byPriority = profilePriority(a.$2).compareTo(
          profilePriority(b.$2),
        );
        return byPriority != 0 ? byPriority : a.$1.compareTo(b.$1);
      });
    final profiles = [for (final entry in indexedProfiles) entry.$2];
    _pendingProfiles
      ..clear()
      ..addAll(profiles.map((profile) => profile.name));
    if (!failedOnly) {
      _complete.clear();
      _errors.clear();
      _retryableProfiles.clear();
    }
    _changed();
    final hasPreferredFilter =
        preferredProfiles.isNotEmpty &&
        profiles.any((profile) => preferredProfiles.contains(profile.name));
    final primaryProfiles = hasPreferredFilter
        ? [
            for (final profile in profiles)
              if (preferredProfiles.contains(profile.name)) profile,
          ]
        : profiles;
    final backgroundProfiles = hasPreferredFilter
        ? [
            for (final profile in profiles)
              if (!preferredProfiles.contains(profile.name)) profile,
          ]
        : const <HermesProfile>[];
    bool valid() =>
        !_disposed &&
        _readActive &&
        generation == _generation &&
        _controller.sessionVisibility == visibility;
    var primaryFirstPagesRemaining = primaryProfiles.length;
    Future<void> runPool(
      List<HermesProfile> batch, {
      required int concurrency,
      required int pageBatchSize,
      required bool yieldToRecents,
      bool isPrimaryBatch = false,
    }) async {
      var cursor = 0;
      Future<void> worker() async {
        while (valid() && cursor < batch.length) {
          if (yieldToRecents) {
            await _yieldWhileRecentsLoading(valid);
            if (!valid()) return;
          }
          final profile = batch[cursor++].name;
          var primaryFirstPageAccounted = !isPrimaryBatch;
          void markPrimaryFirstPageDone({bool hasMore = false}) {
            if (primaryFirstPageAccounted) return;
            primaryFirstPageAccounted = true;
            if (--primaryFirstPagesRemaining == 0) {
              firstPagesMs = initialWatch?.elapsedMilliseconds ?? -1;
            }
          }
        final resource = _controller.browserResource(profile);
        bool active() =>
            valid() &&
            _controller.discovery?.named(profile) != null &&
            identical(_controller.browserResource(profile), resource);
        final hadRows = _rows.containsKey(profile);
        final hasVisibleSnapshot =
            hadRows ||
            (resource.archivedOnly == archivedOnly &&
                resource.sessions.isNotEmpty);
        final hasProjectSnapshot =
            archivedOnly ||
            _projects.containsKey(profile) ||
            (resource.loaded && resource.projectsError == null) ||
            resource.projects.isNotEmpty;
        final fetched = <String, Map<String, dynamic>>{};
        final baseline = {
          for (final row in resource.sessions) row['id'] as String: row,
        };
        final sessionMutations = Map.of(_sessionMutations);
        final projectMutations = Map.of(_projectMutations);
        final startProjectGeneration = resource.projectGeneration;
        final pendingInitialTree = initialAutomatic && !archivedOnly && !failedOnly
            ? _controller.pendingInitialProjects(profile)
            : null;
        final canReuseInitialProjects =
            pendingInitialTree == null &&
            initialAutomatic &&
            !archivedOnly &&
            !failedOnly &&
            _controller.freshBrowserProjects(profile, minSessionLimit: 0) !=
                null;
        Future<List<Map<String, dynamic>>>? projectsFuture;
        var deferredProjects = false;
        var requestedProjectLimit = 0;
        Future<ProfileCanonicalBotChat?>? canonicalFuture;
        Future<ProfileCanonicalBotChat?> startCanonicalRead() {
          final future = retryTransientRead(
            () => _controller.browserCanonicalBotChat(profile, canRead: active),
            isActive: active,
          );
          future.ignore();
          return future;
        }

        final savedProjectSnapshot =
            _projects[profile] ??
            (resource.hasPersistedProjects ? resource.projects : null);
        final deferProjectFetchUpfront =
            initialAutomatic &&
            !archivedOnly &&
            !failedOnly &&
            !canReuseInitialProjects &&
            pendingInitialTree == null &&
            savedProjectSnapshot != null;
        try {
          if (!active()) return;
          unawaited(
            _controller.syncWingSessionsForProfile(profile, isActive: active),
          );
          if (pendingInitialTree == null &&
              !canReuseInitialProjects &&
              !deferProjectFetchUpfront) {
            requestedProjectLimit = ProfileGateway.projectSessionScanLimit;
            projectsFuture = retryTransientRead(() {
              if (!active()) throw StateError('Browser is closed');
              return _controller.browserProjects(
                profile,
                sessionLimit: requestedProjectLimit,
                canRead: active,
              );
            }, isActive: active);
            projectsFuture.ignore();
          }
          if (visibility == SessionVisibility.all ||
              resource.chats.values.any((chat) => chat.title == 'Bot Chat')) {
            canonicalFuture = startCanonicalRead();
          }
          final firstPage = await retryTransientRead(() {
            if (!active()) throw StateError('Browser is closed');
            return resource.gateway.sessions(
              visibility: requestVisibility,
              archivedOnly: archivedOnly,
              offset: 0,
              limit: 100,
            );
          }, isActive: active);
          if (!active()) return;
          pagesFetched++;
          for (final row in firstPage.rows) {
            fetched[row['id'] as String] = row;
          }
          markPrimaryFirstPageDone(hasMore: firstPage.nextOffset != null);
          // Show a first page promptly on entry only when the profile has no
          // visible snapshot yet and project membership is already known (or
          // unused for archived chats). Otherwise keep existing rows stable
          // until the complete page set and project tree are ready.
          if (!hasVisibleSnapshot && hasProjectSnapshot) {
            _rows[profile] = _BrowserPage(fetched.values);
            _changed();
          }
          if (canonicalFuture == null &&
              fetched.values.any((row) => row['title'] == 'Bot Chat')) {
            canonicalFuture = startCanonicalRead();
          }
          var nextOffset = firstPage.nextOffset;
          var knownTotal = firstPage.total;
          while (nextOffset != null) {
            if (yieldToRecents) {
              await _yieldWhileRecentsLoading(active);
            }
            if (!active()) return;
            final batchOffsets = <int>[];
            while (nextOffset != null && batchOffsets.length < pageBatchSize) {
              batchOffsets.add(nextOffset);
              final candidate = nextOffset + 100;
              nextOffset = candidate < knownTotal ? candidate : null;
            }
            final pages = await Future.wait(
              batchOffsets.map(
                (pageOffset) => retryTransientRead(() {
                  if (!active()) throw StateError('Browser is closed');
                  return resource.gateway.sessions(
                    visibility: requestVisibility,
                    archivedOnly: archivedOnly,
                    offset: pageOffset,
                    limit: 100,
                  );
                }, isActive: active),
              ),
            );
            if (!active()) return;
            pagesFetched += pages.length;
            var maxFetchedEnd = batchOffsets.last + 100;
            for (final page in pages) {
              for (final row in page.rows) {
                fetched[row['id'] as String] = row;
              }
              if (page.total > knownTotal) {
                knownTotal = page.total;
              }
            }
            if (nextOffset == null && maxFetchedEnd < knownTotal) {
              nextOffset = maxFetchedEnd;
            }
          }
          if (canonicalFuture == null &&
              fetched.values.any((row) => row['title'] == 'Bot Chat')) {
            canonicalFuture = startCanonicalRead();
          }
          if (canonicalFuture != null) {
            final canonical = await canonicalFuture;
            if (!active()) return;
            if (canonical == null) {
              _canonicalBotChats.remove(profile);
            } else {
              _canonicalBotChats[profile] = canonical;
            }
          }
          // Ask for enough membership rows for the entire active list, not
          // just the desktop's preview. Archived chats are outside this tree.
          if (!active()) return;
          final freshProjects = canReuseInitialProjects
              ? _controller.freshBrowserProjects(
                  profile,
                  minSessionLimit: fetched.length,
                )
              : null;
          final deferLiveProjects =
              initialAutomatic &&
              !archivedOnly &&
              !failedOnly &&
              freshProjects == null &&
              savedProjectSnapshot != null &&
              (deferProjectFetchUpfront ||
                  (pendingInitialTree != null && fetched.length <= 2000) ||
                  (projectsFuture != null &&
                      fetched.length <= requestedProjectLimit));
          final List<Map<String, dynamic>> tree;
          if (deferLiveProjects) {
            deferredProjects = true;
            deferredProjectsCount++;
            tree = savedProjectSnapshot;
            final Future<List<Map<String, dynamic>>?> backgroundTree =
                pendingInitialTree ??
                (projectsFuture ??
                        (() async {
                          if (yieldToRecents) {
                            await _yieldWhileRecentsLoading(active);
                          }
                          if (!active()) throw StateError('Browser is closed');
                          return retryTransientRead(() {
                            if (!active()) {
                              throw StateError('Browser is closed');
                            }
                            return _controller.browserProjects(
                              profile,
                              sessionLimit: math.max(
                                ProfileGateway.projectSessionScanLimit,
                                fetched.length,
                              ),
                              canRead: active,
                            );
                          }, isActive: active);
                        })())
                    .then<List<Map<String, dynamic>>?>((value) => value);
            unawaited(
              backgroundTree.then(
                (freshTree) {
                  if (!active() ||
                      freshTree == null ||
                      resource.projectGeneration != startProjectGeneration) {
                    return;
                  }
                  _projects[profile] = freshTree;
                  _liveProjects.add(profile);
                  _projectMutations.removeWhere(
                    (key, mutation) =>
                        key.$1 == profile &&
                        identical(projectMutations[key], mutation),
                  );
                  _changed();
                },
                onError: (Object _, StackTrace _) {
                  // Keep the persisted project snapshot on transient failure.
                },
              ),
            );
          } else if (pendingInitialTree != null && fetched.length <= 2000) {
            final initialProjects = await pendingInitialTree;
            if (!active()) return;
            if (initialProjects != null &&
                resource.projectGeneration == startProjectGeneration) {
              tree = initialProjects;
            } else {
              tree = await retryTransientRead(() {
                if (!active()) throw StateError('Browser is closed');
                return _controller.browserProjects(
                  profile,
                  sessionLimit: math.max(
                    ProfileGateway.projectSessionScanLimit,
                    fetched.length,
                  ),
                  canRead: active,
                );
              }, isActive: active);
            }
          } else if (freshProjects != null &&
              resource.projectGeneration == startProjectGeneration) {
            tree = freshProjects;
          } else if (projectsFuture != null &&
              fetched.length <= requestedProjectLimit) {
            tree = await projectsFuture;
          } else {
            tree = await retryTransientRead(() {
              if (!active()) throw StateError('Browser is closed');
              return _controller.browserProjects(
                profile,
                sessionLimit: math.max(
                  ProfileGateway.projectSessionScanLimit,
                  fetched.length,
                ),
                canRead: active,
              );
            }, isActive: active);
          }
          if (!active()) return;
          _rows[profile] = _BrowserPage(fetched.values);
          _projects[profile] = tree;
          if (!deferredProjects) {
            _liveProjects.add(profile);
          }
          _baselineRows[profile] = baseline;
          // Only retire changes that predate this read. A later confirmed
          // action must continue to win over this response.
          _sessionMutations.removeWhere(
            (key, mutation) =>
                key.workspace.profileName == profile &&
                identical(sessionMutations[key], mutation),
          );
          if (!deferredProjects) {
            _projectMutations.removeWhere(
              (key, mutation) =>
                  key.$1 == profile &&
                  identical(projectMutations[key], mutation),
            );
          }
          _complete.add(profile);
          _completeSnapshots.add(profile);
          _errors.remove(profile);
          _retryableProfiles.remove(profile);
        } catch (error, stack) {
          if (active()) {
            logConnectionDiagnostic(
              'browser.profile_load_failed',
              details: {
                'connection': _controller.connection.id,
                'profile': profile,
                'partial_rows': fetched.length,
                ...workspaceFailureDiagnostic(error),
              },
              error: error,
              stackTrace: stack,
            );
            if (!hadRows && fetched.isNotEmpty) {
              _rows[profile] = _BrowserPage(fetched.values);
            }
            _errors[profile] = hadRows
                ? 'Could not refresh chats for $profile.'
                : 'Could not finish loading $profile.';
            if (isTemporaryWorkspaceFailure(error)) {
              _retryableProfiles.add(profile);
            } else {
              _retryableProfiles.remove(profile);
            }
          }
        } finally {
          markPrimaryFirstPageDone();
          if (projectsFuture != null && !deferredProjects) {
            try {
              await projectsFuture;
            } catch (_) {}
          }
          if (canonicalFuture != null) {
            try {
              await canonicalFuture;
            } catch (_) {}
          }
        }
        if (active()) {
          _pendingProfiles.remove(profile);
          _changed();
        }
      }
    }

      if (batch.isEmpty) return;
      await Future.wait(
        List.generate(math.min(concurrency, batch.length), (_) => worker()),
      );
    }

    await runPool(
      primaryProfiles,
      concurrency: 6,
      pageBatchSize: requestVisibility == SessionVisibility.all ? 2 : 4,
      yieldToRecents: false,
      isPrimaryBatch: true,
    );
    if (initialWatch != null && valid()) {
      logConnectionDiagnostic(
        'browser.primary_ready',
        details: {
          'connection': _controller.connection.id,
          'visibility': requestVisibility.name,
          'elapsed_ms': initialWatch.elapsedMilliseconds,
          'first_pages_ms': firstPagesMs,
          'pages_fetched': pagesFetched,
          'profiles_primary': primaryProfiles.length,
          'profiles_total': profiles.length,
          'rows': _entries.length,
          'deferred_projects': deferredProjectsCount,
        },
      );
    }
    // Once the visible filtered profile(s) settle, release startup gating so
    // Recents warm-up starts immediately instead of waiting behind hidden
    // profiles' full historical pagination.
    if (initialAutomatic && backgroundProfiles.isNotEmpty && valid()) {
      _endInitialLoad();
    }
    if (backgroundProfiles.isNotEmpty && valid()) {
      await runPool(
        backgroundProfiles,
        concurrency: 1,
        pageBatchSize: 1,
        yieldToRecents: true,
      );
    }
    if (valid()) {
      _loading = false;
      _initialReadSettled = true;
      if (!failedOnly) _arrangement.reset();
      _changed();
      if (initialWatch != null) {
        logConnectionDiagnostic(
          'browser.initial_ready',
          details: {
            'connection': _controller.connection.id,
            'visibility': requestVisibility.name,
            'elapsed_ms': initialWatch.elapsedMilliseconds,
            'first_pages_ms': firstPagesMs,
            'pages_fetched': pagesFetched,
            'profiles_total': profiles.length,
            'profiles_complete': _complete.length,
            'rows': _entries.length,
            'deferred_projects': deferredProjectsCount,
          },
        );
      }
      if (valid()) await _refreshBotAppearances(valid);
    } else if (initialWatch != null) {
      logConnectionDiagnostic(
        'browser.initial_canceled',
        details: {
          'connection': _controller.connection.id,
          'visibility': requestVisibility.name,
          'elapsed_ms': initialWatch.elapsedMilliseconds,
          'first_pages_ms': firstPagesMs,
          'pages_fetched': pagesFetched,
          'profiles_total': profiles.length,
          'profiles_complete': _complete.length,
          'rows': _entries.length,
          'deferred_projects': deferredProjectsCount,
        },
      );
    }
  }

  Future<void> _refreshBotAppearances(bool Function() isCurrent) async {
    final keys = _entries
        .where(
          (entry) =>
              entry.isBotChat &&
              _controller.includesSession(entry.source, hidden: entry.hidden),
        )
        .map((entry) => entry.sessionKey)
        .toSet();
    _botAppearances.removeWhere((key, _) => !keys.contains(key));
    if (keys.isEmpty) return;
    try {
      final appearances = _readBotAppearances != null
          ? await _readBotAppearances(keys)
          : await avatarOwner.appearancesForConversations(
              keys,
              canRead: isCurrent,
            );
      if (!isCurrent()) return;
      for (final key in keys) {
        final bot = appearances[key];
        if (bot?.describesConversation(key) == true) {
          _botAppearances[key] = bot!;
        } else {
          _botAppearances.remove(key);
        }
      }
      _notify();
    } catch (_) {
      // Decoration failure retains matching saved appearance and readable chats.
    }
  }

  Future<void> search(String query) => _search(query);

  Future<void> _search(String query, {bool failedOnly = false}) async {
    if (_disposed) return;
    final generation = ++_searchGeneration;
    _query = query;
    if (!failedOnly) {
      _searchMatches.clear();
      _searchRows.clear();
      _searchFailures.clear();
      _retryableSearch.clear();
      _searchError = null;
      _searchLimited = false;
    }
    if (query.isEmpty) {
      _pendingSearch.clear();
      _retryableSearch.clear();
      _searching = false;
      _changed();
      return;
    }
    if (!_readActive) {
      _retryableSearch.addAll(
        (_controller.discovery?.profiles ?? []).map((profile) => profile.name),
      );
      _searching = false;
      _changed();
      return;
    }
    _searching = true;
    _changed();
    final profiles = (_controller.discovery?.profiles ?? [])
        .where((p) => !failedOnly || _retryableSearch.contains(p.name))
        .toList();
    _pendingSearch
      ..clear()
      ..addAll(profiles.map((profile) => profile.name));
    var cursor = 0;
    bool valid() =>
        !_disposed && _readActive && generation == _searchGeneration;
    Future<void> worker() async {
      while (valid() && cursor < profiles.length) {
        final profile = profiles[cursor++].name;
        final resource = _controller.browserResource(profile);
        bool active() =>
            valid() &&
            _controller.discovery?.named(profile) != null &&
            identical(_controller.browserResource(profile), resource);
        try {
          if (!active()) return;
          final matches = await resource.gateway.search(
            query,
            visibility: SessionVisibility.all,
          );
          if (!active()) return;
          // Stock search can find hidden chats but omits the hidden flag.
          // A normal list row proves visibility; otherwise read exact metadata.
          final listed = {
            for (final row in _rows[profile]?.wire ?? resource.sessions)
              row['id'] as String: row,
          };
          final verified = <Map<String, dynamic>>[];
          for (final match in matches) {
            if (!active()) return;
            final id = match['id'] as String;
            final metadata =
                listed[id] ?? await resource.gateway.sessionMetadata(id);
            if (!active()) return;
            if (metadata == null) continue;
            verified.add({
              ...match,
              'hidden': metadata['hidden'] == true || metadata['hidden'] == 1,
            });
          }
          _searchRows[profile] = _BrowserPage(verified);
          _searchMatches[profile] = verified
              .map((r) => r['id'] as String)
              .toSet();
          if (matches.length >= 100) _searchLimited = true;
          _searchFailures.remove(profile);
          _retryableSearch.remove(profile);
        } catch (error) {
          if (active()) {
            _searchFailures.add(profile);
            if (isTemporaryWorkspaceFailure(error)) {
              _retryableSearch.add(profile);
            } else {
              _retryableSearch.remove(profile);
            }
          }
        }
        if (active()) _pendingSearch.remove(profile);
      }
    }

    await Future.wait(
      List.generate(math.min(6, profiles.length), (_) => worker()),
    );
    if (valid()) {
      _searching = false;
      _searchError = _searchFailures.isEmpty
          ? null
          : 'Some message searches failed. Loaded titles still match.';
      _changed();
    }
  }

  static String? _normalizeProjectPath(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed == '/') return '/';
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  static Map<String, Map<String, dynamic>> _projectFoldersIndex(
    Iterable<Map<String, dynamic>> projects,
  ) {
    final byPath = <String, Map<String, dynamic>>{};
    void register(Object? raw, Map<String, dynamic> project) {
      final normalized = _normalizeProjectPath(raw);
      if (normalized != null) byPath.putIfAbsent(normalized, () => project);
    }

    for (final project in projects) {
      if (project['isNoProject'] == true) continue;
      register(project['primary_path'], project);
      register(project['path'], project);
      final folders = project['folders'];
      if (folders is List) {
        for (final folder in folders) {
          if (folder is Map) register(folder['path'], project);
        }
      }
    }
    return byPath;
  }

  List<ChatListEntry> _readEntries() {
    final result = <ChatListEntry>[];
    _localEntries.clear();
    final activity = {
      for (final item in _controller.liveActivity)
        ProfileSessionKey(item.workspace, item.sessionId): item.state,
    };
    for (final profile in _controller.discovery?.profiles ?? []) {
      final owner = _controller.browserResource(profile.name);
      final members = <String, Map<String, dynamic>>{};
      final effectiveProjects = _projectRows(profile.name);
      final projectsById = <String, Map<String, dynamic>>{};
      for (final project in effectiveProjects) {
        if (project['isNoProject'] == true) continue;
        final projectId = project['id'];
        if (projectId is String) projectsById[projectId] = project;
        for (final id in (project['sessionIds'] as List?) ?? []) {
          if (id is String) members[id] = project;
        }
      }
      final projectsByPath = _projectFoldersIndex(effectiveProjects);
      final merged = <String, Map<String, dynamic>>{
        for (final row
            in _rows[profile.name]?.wire ??
                (owner.archivedOnly == _archived
                    ? owner.sessions
                    : <Map<String, dynamic>>[]))
          row['id'] as String: row,
      };
      final canonical = _canonicalBotChats[profile.name];
      if (_controller.sessionVisibility == SessionVisibility.all &&
          canonical != null &&
          (canonical.row['archived'] == true) == _archived) {
        merged[canonical.row['id'] as String] = canonical.row;
      }
      // A confirmed controller mutation or fresh runtime read wins over the
      // index snapshot. Unchanged cached rows cannot overwrite newer REST data.
      for (final row in owner.sessions) {
        if (!identical(_baselineRows[profile.name]?[row['id']], row)) {
          merged[row['id'] as String] = row;
        }
      }
      for (final row
          in _searchRows[profile.name]?.wire ?? <Map<String, dynamic>>[]) {
        final id = row['id'] as String;
        merged[id] = {
          ...row,
          ...?merged[id],
          if (row['snippet'] != null) 'snippet': row['snippet'],
        };
      }
      // Locally owned runtimes may contain new, not-yet-listed drafts.
      for (final chat in owner.chats.values) {
        if (chat.archived != _archived ||
            chat.runtime.offline && !owner.offlineSnapshot) {
          continue;
        }
        if (!merged.containsKey(chat.key.sessionId)) {
          _localEntries.add(chat.key);
        }
        // Before this visit has read live project membership, seed its preview
        // from the opened chat. A fresh catalog always owns later grouping.
        if (_localEntries.contains(chat.key) ||
            !_liveProjects.contains(profile.name)) {
          final project = effectiveProjects
              .where((project) => project['id'] == chat.projectId)
              .firstOrNull;
          if (project != null) members[chat.key.sessionId] = project;
        }
        merged.putIfAbsent(chat.key.sessionId, () => _localRow(chat));
      }
      // One row per canonical conversation, even if its current compression
      // tip is retained as a separate local runtime.
      if (canonical != null &&
          canonical.tipId != canonical.row['id'] &&
          merged.containsKey(canonical.row['id'])) {
        final snippet = merged[canonical.tipId]?['snippet'];
        if (snippet != null) {
          final rootId = canonical.row['id'] as String;
          merged[rootId] = {...merged[rootId]!, 'snippet': snippet};
        }
        merged.remove(canonical.tipId);
      }
      if (canonical != null) {
        for (final id in {canonical.row['id'] as String, canonical.tipId}) {
          if (merged.containsKey(id)) {
            merged[id] = {...merged[id]!, 'hidden': canonical.row['hidden']};
          }
        }
      }
      for (final mutation in _sessionMutations.values) {
        if (mutation.owner != owner.scope) continue;
        if (mutation.deleted) {
          merged.remove(mutation.id);
        } else if (merged.containsKey(mutation.id)) {
          merged[mutation.id] = {...merged[mutation.id]!, ...mutation.changes};
          if (mutation.projectId != null ||
              mutation.changes.containsKey('cwd')) {
            final project = effectiveProjects
                .where((p) => p['id'] == mutation.projectId)
                .firstOrNull;
            if (project != null) {
              members[mutation.id] = project;
            } else {
              members.remove(mutation.id);
            }
          }
        }
      }
      for (final row in merged.values) {
        final id = row['id'] as String;
        if (owner.blocksSession(id) ||
            ((row['archived'] == true) != _archived &&
                !(_searchMatches[profile.name]?.contains(id) == true &&
                    !_archived))) {
          continue;
        }
        // Stock Hermes omits 0-message/draft sessions from projects.tree even
        // while /api/sessions lists them with their project cwd. When a row is
        // not explicitly placed in projects.tree (neither in a saved project
        // nor confirmed unassigned), match its server project_id or cwd against
        // saved projects only.
        var assignedProject = members[id];
        if (assignedProject == null && !owner.confirmsUnassignedProject(id)) {
          final rowProjectId = row['project_id'];
          if (rowProjectId is String) {
            assignedProject = projectsById[rowProjectId];
          }
          if (assignedProject == null) {
            final normalizedCwd = _normalizeProjectPath(row['cwd']);
            if (normalizedCwd != null) {
              assignedProject = projectsByPath[normalizedCwd];
            }
          }
        }
        result.add(
          ChatListEntry.fromWire(
            scope: owner.scope,
            row: row,
            project: assignedProject == null
                ? null
                : BrowserProject.fromWire(assignedProject),
            runtimeLabel: _runtimeLabel(owner.chats[id]),
            clientName: owner.chats[id]?.clientName ?? owner.clientNameFor(id),
            isBotChat:
                canonical != null &&
                (id == canonical.row['id'] || id == canonical.tipId),
            status: chatListStatus(
              row,
              runtime: owner.chats[id]?.listObservation,
              activity: activity[ProfileSessionKey(owner.scope, id)],
            ),
          ),
        );
      }
    }
    return result;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _wakeRecentsYields();
    _endInitialLoad();
    _preferences.removeListener(_preferencesChanged);
    _controller.browserChanges.removeListener(_controllerChanged);
    _controller.browserMutations.removeListener(_mutationChanged);
    for (final action in _actions.toList()) {
      action._revoke();
    }
    _actions.clear();
    _generation++;
    _searchGeneration++;
    _openGeneration++;
    _pendingArchiveUndo = null;
    _botAppearanceOwner?.dispose();
    _botAppearances.clear();
    if (_notifications == 0) {
      _disposeStorage();
      super.dispose();
    }
  }
}

/// One issued menu owns its captured target and pending mutation. A mounted
/// menu is insufficient authority after its browser or profile is retired.
final class BrowserActionSession extends ChangeNotifier {
  BrowserActionSession._(
    this._browser,
    this._resource, {
    this.entry,
    this.project,
    this.draft,
  }) {
    final rawProjects = _resource.projects.where(ProfileGateway.isSavedProject);
    final currentId = entry == null
        ? null
        : _resource.chats[entry!.id]?.projectId ??
              (_resource.projectSessions.any((row) => row['id'] == entry!.id)
                  ? (_resource.selectedProject?['id'] as String?)
                  : null);
    final all = rawProjects.map(BrowserProject.fromWire).toList();
    final capturedProjectRow = project == null
        ? null
        : rawProjects.where((row) => row['id'] == project!.id).firstOrNull;
    projectAgents = parseProjectAgents(capturedProjectRow?['agents']);
    final seenAgents = <String>{};
    availableAgents = List.unmodifiable([
      for (final profile in _browser.workspace.profiles)
        if (seenAgents.add(profile.name)) profile.name,
    ]);
    currentProject = all
        .where(
          (item) =>
              item.id == currentId ||
              entry?.cwd != null && item.directory == entry!.cwd,
        )
        .firstOrNull;
    projects = List.unmodifiable(
      all.where(
        (item) =>
            !item.isHome &&
            item.directory.isNotEmpty &&
            item.id != currentId &&
            item.directory != entry?.cwd,
      ),
    );
    final busy =
        entry != null &&
        _resource.chats[entry!.id]?.runtime.blocksTurnAdmission == true;
    choices = List.unmodifiable(
      project != null
          ? [
              const BrowserActionChoice(
                BrowserAction.newChat,
                'New chat',
                true,
              ),
              BrowserActionChoice(
                BrowserAction.browseFiles,
                'Files',
                project!.directory.trim().isNotEmpty,
              ),
              const BrowserActionChoice(
                BrowserAction.editProject,
                'Edit project',
                true,
              ),
              const BrowserActionChoice(BrowserAction.delete, 'Delete', true),
            ]
          : draft != null
          ? [
              const BrowserActionChoice(
                BrowserAction.editDraft,
                'Continue editing',
                true,
              ),
              const BrowserActionChoice(
                BrowserAction.delete,
                'Discard draft',
                true,
              ),
            ]
          : [
              const BrowserActionChoice(BrowserAction.rename, 'Rename', true),
              BrowserActionChoice(
                BrowserAction.pin,
                entry!.pinned ? 'Unpin' : 'Pin',
                true,
              ),
              BrowserActionChoice(
                BrowserAction.unread,
                entry!.unread ? 'Mark as read' : 'Mark as unread',
                true,
              ),
              const BrowserActionChoice(BrowserAction.copy, 'Copy ID', true),
              BrowserActionChoice(BrowserAction.move, 'Move to project', !busy),
              BrowserActionChoice(
                BrowserAction.archive,
                entry!.archived || _resource.archivedOnly
                    ? 'Unarchive'
                    : 'Archive',
                !busy,
              ),
              BrowserActionChoice(BrowserAction.delete, 'Delete', !busy),
            ],
    );
  }
  final ChatBrowserData _browser;
  final ProfileWorkspaceData _resource;
  final ChatListEntry? entry;
  final BrowserProject? project;
  final BrowserDraft? draft;
  late final List<BrowserActionChoice> choices;
  late final List<BrowserProject> projects;
  late final BrowserProject? currentProject;
  /// Cached agent membership from the browser list snapshot (not guaranteed
  /// current for destructive delete admission).
  late final List<String>? projectAgents;
  late final List<String> availableAgents;
  List<String> get sharedAgents => projectAgents ?? const [];

  /// Reads current server membership for this project via `projects.get`.
  Future<ProjectMembershipLookup> readFreshProjectMembership() async {
    final target = project;
    if (target == null) {
      return const ProjectMembershipLookup.unsupported();
    }
    if (!_active) {
      return const ProjectMembershipLookup.unknown(
        'Profile changed. Open the menu again.',
      );
    }
    return lookupProjectMembership(
      () => _browser._controller.readProjectAgents(scope, target.id),
    );
  }
  bool get canRemoveProject =>
      currentProject != null && !currentProject!.isHome;
  BrowserActionState _state = const BrowserActionState();
  BrowserActionState get state => _state;
  WorkspaceScope get scope => _resource.scope;
  ServerFilesBrowser createFilesBrowser() => ServerFilesBrowser(
    files: _resource.gateway.files,
    isCurrent: () => _active,
  );
  String get title {
    if (project case final project?) {
      return project.name.trim().isEmpty
          ? 'Untitled project'
          : project.name.trim();
    }
    final title = entry == null
        ? null
        : _resource.chats[entry!.id]?.title ?? entry!.title;
    return title?.isNotEmpty == true ? title! : 'Untitled chat';
  }

  bool _retired = false;
  bool _revoked = false;
  void _revoke() {
    if (_revoked || _retired) return;
    _revoked = true;
    _publish(
      const BrowserActionState(error: 'Profile changed. Open the menu again.'),
    );
  }

  int _notifications = 0;
  bool get available => _active;
  bool get _active =>
      !_retired &&
      !_revoked &&
      !_browser._disposed &&
      identical(_browser._controller.current, _resource) &&
      !_browser._controller.switching;
  void _publish(BrowserActionState state) {
    if (_retired) return;
    _state = state;
    _notifications++;
    try {
      notifyListeners();
    } finally {
      if (--_notifications == 0 && _retired) super.dispose();
    }
  }

  Future<String?> generateTitle() async {
    if (!_active ||
        entry == null ||
        _state.submitting ||
        _state.generatingTitle) {
      return null;
    }
    _publish(const BrowserActionState(generatingTitle: true));
    try {
      if (!_active) return null;
      final chat = _resource.chats[entry!.id];
      final page = await _resource.gateway.history(
        entry!.id,
        limit: 50,
        inlineImages: false,
        runtimeId: chat?.runtime.runtimeId,
      );
      if (!_active) return null;
      final messages = page.rows
          .map(TranscriptMessage.fromRow)
          .where(
            (message) =>
                message.kind == TranscriptMessageKind.dialogue &&
                (message.role == 'user' || message.role == 'assistant') &&
                message.copyText.trim().isNotEmpty,
          )
          .toList();
      if (messages.isEmpty) {
        throw StateError('Send a message before generating a chat title.');
      }
      final input = messages
          .skip(math.max(0, messages.length - 24))
          .map((message) {
            final text = message.copyText.trim();
            return '${message.role}: ${text.length > 500 ? text.substring(0, 500) : text}';
          })
          .join('\n');
      final title = await _resource.gateway.suggestChatTitle(
        input,
        canDispatch: () => _active,
      );
      if (!_active) return null;
      _publish(const BrowserActionState());
      return title;
    } catch (error) {
      if (_active) {
        _publish(
          BrowserActionState(
            error: error is StateError
                ? error.message.toString()
                : 'Could not generate a title. Check the connection and try again.',
          ),
        );
      }
      return null;
    }
  }

  Future<bool> perform(
    BrowserAction action, {
    String name = '',
    String color = '',
    String icon = '',
    String? path,
    BrowserProject? target,
    List<String>? agents,
  }) async {
    if (_state.submitting || _state.generatingTitle) return false;
    if (!_active) {
      _publish(
        const BrowserActionState(
          error: 'Profile changed. Open the menu again.',
        ),
      );
      return false;
    }
    // Move and delete eligibility are rechecked by the workspace owner at
    // dispatch. A menu's captured busy flag must not silently swallow
    // confirmation or later retry.
    if (!choices.any(
      (choice) =>
          choice.action == action &&
          (choice.enabled ||
              action == BrowserAction.move ||
              action == BrowserAction.delete),
    )) {
      return false;
    }
    final trimmed = name.trim();
    if (action == BrowserAction.rename &&
        entry != null &&
        _resource.mutatingSessions.contains(entry!.id)) {
      _publish(
        const BrowserActionState(
          error: 'A change to this chat is already in progress. Try again.',
        ),
      );
      return false;
    }
    if ((action == BrowserAction.rename ||
            action == BrowserAction.editProject) &&
        trimmed.isEmpty) {
      return false;
    }
    if (action == BrowserAction.editProject &&
        path != null &&
        path.trim().isEmpty) {
      return false;
    }
    _publish(BrowserActionState(submitting: true, moving: target));
    if (!_active) {
      _publish(
        const BrowserActionState(
          error: 'Profile changed. Open the menu again.',
        ),
      );
      return false;
    }
    final owner = _browser._controller;
    try {
      if (project case final captured?) {
        final raw = _resource.projects
            .where((row) => row['id'] == captured.id)
            .firstOrNull;
        if (raw == null) {
          throw StateError('Project is unavailable. Open the menu again.');
        }
        switch (action) {
          case BrowserAction.newChat:
            await owner.createChat(
              inProject: raw,
              owner: scope,
              canDispatch: () => _active,
            );
          case BrowserAction.editProject:
            await owner.updateProject(
              scope,
              captured.id,
              name: trimmed,
              color: color,
              icon: icon,
              path: path,
              canDispatch: () => _active,
            );
          case BrowserAction.delete:
            await owner.deleteProject(
              scope,
              captured.id,
              canDispatch: () => _active,
            );
          default:
            throw StateError('Unknown action');
        }
      } else if (draft case final captured?) {
        if (action == BrowserAction.editDraft) {
          await owner.openSavedDraft(scope, captured.key.sessionId);
        } else {
          final stored = owner
              .savedDrafts(scope)
              .where((item) => item.sessionId == captured.key.sessionId)
              .firstOrNull;
          if (stored == null) {
            throw StateError('Draft is unavailable. Open the menu again.');
          }
          await owner.discardSavedDraft(scope, stored);
        }
      } else {
        final row = entry!;
        if (action == BrowserAction.move) {
          if (target == null ? !canRemoveProject : !projects.contains(target)) {
            throw StateError('Project is unavailable. Open the menu again.');
          }
          final raw = target == null
              ? null
              : _resource.projects
                    .where((item) => item['id'] == target.id)
                    .firstOrNull;
          if (target != null && raw == null) {
            throw StateError('Project is unavailable. Open the menu again.');
          }
          final moved = await owner.moveSessionToProject(
            row.sessionKey,
            raw,
            canDispatch: () => _active,
          );
          if (!moved) {
            throw StateError(
              'A change to this chat is already in progress. Try again.',
            );
          }
        } else {
          final changes = switch (action) {
            BrowserAction.rename => <String, dynamic>{'title': trimmed},
            BrowserAction.pin => <String, dynamic>{'pinned': !row.pinned},
            BrowserAction.unread => <String, dynamic>{'unread': !row.unread},
            BrowserAction.archive => <String, dynamic>{
              'archived': !(row.archived || _resource.archivedOnly),
            },
            BrowserAction.delete => <String, dynamic>{},
            _ => throw StateError('Unknown action'),
          };
          await owner.mutateSession(
            row.sessionKey,
            changes: changes,
            delete: action == BrowserAction.delete,
            canDispatch: () => _active,
          );
          if (action == BrowserAction.archive && _active) {
            if (changes['archived'] == true) {
              _browser._recordArchiveUndo(
                ArchivedChatUndo(
                  connectionId: scope.connectionId,
                  profileName: scope.profileName,
                  sessionId: row.id,
                  title: title,
                ),
              );
            } else if (_browser.pendingArchiveUndo?.sessionId == row.id &&
                _browser.pendingArchiveUndo?.matchesScope(scope) == true) {
              _browser.clearArchiveUndo();
            }
          }
        }
      }
      final active = _active;
      _publish(
        active
            ? const BrowserActionState()
            : const BrowserActionState(
                error: 'Profile changed. Open the menu again.',
              ),
      );
      return active;
    } catch (error) {
      final failure = error is DashboardRequestNotSentException
          ? error.cause
          : error;
      final message = failure is StateError
          ? failure.message.toString()
          : failure is FormatException
          ? failure.message
          : '';
      final quarantinedDelete =
          action == BrowserAction.delete &&
          entry != null &&
          _resource.quarantinedSessions.contains(entry!.id);
      final deleteFallback = quarantinedDelete
          ? failure is TimeoutException
                ? 'Deletion timed out before the server confirmed it. Retry to check whether it finished, or use Review in Chats.'
                : failure is DashboardHttpException &&
                      failure.statusCode == 409 &&
                      failure.serverMessage == 'session_busy'
                ? 'This chat is still busy on the server. Wait for it to finish, then use Review in Chats.'
                : 'Deletion could not be confirmed. Retry to check whether it finished, or use Review in Chats.'
          : failure is TimeoutException
          ? 'Could not reach the server before the request timed out. Please retry.'
          : 'Could not complete that action. Please retry.';
      _publish(
        BrowserActionState(
          error: project != null
              ? message.startsWith('Profile changed.') ||
                        message.startsWith('Folder saved.') ||
                        message.startsWith(
                          'Project folder change is incomplete.',
                        ) ||
                        message.startsWith('Project is unavailable.')
                    ? message
                    : 'The project change was not acknowledged. Check the connection and try again.'
              : message.isNotEmpty
              ? message
              : action == BrowserAction.delete
              ? deleteFallback
              : 'Could not complete that action. Please retry.',
        ),
      );
      return false;
    }
  }

  @override
  void dispose() {
    if (_retired) return;
    _retired = true;
    _browser._actions.remove(this);
    if (_notifications == 0) super.dispose();
  }
}
