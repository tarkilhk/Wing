import 'package:flutter/material.dart';
import '../widgets/studio_form_actions.dart' show StudioFormHeader;
import '../widgets/studio_loading.dart';
import '../models/bots.dart';
import '../models/profile_session_key.dart';
import '../services/bots_session.dart';
import '../services/profile_workspace_controller.dart';
import '../services/workspace_recents_session.dart';
import '../widgets/recent_identity_card.dart';
import '../widgets/selection_viewport.dart';
import '../widgets/studio_error.dart';
import '../theme/wing_theme.dart';
export 'administration/administration_content.dart';

class WorkspaceActivityContent extends StatefulWidget {
  const WorkspaceActivityContent({
    super.key,
    required this.recents,
    required this.onOpen,
    required this.onOpenGroup,
    required this.visible,
    this.onOpenRoutines,
    this.desktopSplit = false,
    this.selectedIdentity,
    this.onNewChat,
    this.onItemSecondaryTap,
  });
  final WorkspaceRecentsSession recents;
  ProfileWorkspaceController get controller => recents.controller;
  BotsSession get bots => recents.bots;
  final bool visible;
  final void Function(ProfileRecentChat, List<WorkspaceRecentItem>) onOpen;
  final Future<void> Function(BotGroup) onOpenGroup;
  final VoidCallback? onOpenRoutines;
  final bool desktopSplit;
  final Object? selectedIdentity;
  final VoidCallback? onNewChat;
  final void Function(WorkspaceRecentItem item, Offset globalPosition)?
  onItemSecondaryTap;
  @override
  State<WorkspaceActivityContent> createState() =>
      _WorkspaceActivityContentState();
}

class _WorkspaceActivityContentState extends State<WorkspaceActivityContent> {
  late WorkspaceRecentsSession _session;
  final TextEditingController _filterController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _opening = false;
  bool _refreshing = false;
  bool _inboxOnly = false;
  bool _inboxUnreadOnly = false;
  bool _markingAllRead = false;
  bool _restoringInbox = false;
  String? _inboxActionError;
  final Set<ProfileSessionKey> _archivingInbox = <ProfileSessionKey>{};
  final Set<String> _expandedInboxGroups = <String>{};
  String _filterQuery = '';
  void _attach() {
    _session = widget.recents;
    _session.addListener(_changed);
    _syncVisibility();
    final session = _session;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_session, session)) {
        session.prepareAppearances();
      }
    });
  }

  void _syncVisibility() {
    final session = _session;
    // Hiding cancels polling immediately and cannot publish a refresh.
    if (!widget.visible) {
      session.setVisible(this, false);
      return;
    }
    // Both attachment and widget updates can run during route composition.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_session, session)) {
        session.setVisible(this, widget.visible);
      }
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(WorkspaceActivityContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recents != widget.recents) {
      _refreshing = false;
      _filterController.clear();
      _filterQuery = '';
      _session.removeListener(_changed);
      _session.setVisible(this, false);
      _attach();
    } else {
      _syncVisibility();
    }
  }

  @override
  void dispose() {
    _filterController.dispose();
    _scrollController.dispose();
    _session.removeListener(_changed);
    _session.setVisible(this, false);
    super.dispose();
  }

  Future<void> _openGroup(BotGroup group) async {
    if (_opening) return;
    setState(() => _opening = true);
    _session.setVisible(this, false);
    try {
      await widget.onOpenGroup(group);
    } finally {
      if (mounted) {
        _session.setVisible(this, widget.visible);
        setState(() => _opening = false);
      }
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    final session = _session;
    setState(() => _refreshing = true);
    try {
      await session.refresh(force: true, retryFailures: true);
    } finally {
      if (mounted && identical(_session, session)) {
        setState(() => _refreshing = false);
      }
    }
  }

  bool _matchesFilter(WorkspaceRecentItem item, String query) {
    bool contains(String? value) =>
        value != null && value.toLowerCase().contains(query);
    if (contains(item.group?.name) ||
        contains(item.bot?.title) ||
        contains(item.chat?.title)) {
      return true;
    }
    if (contains(item.chat?.project?.name) ||
        (item.chat?.inbox != null && 'hermes inbox'.contains(query)) ||
        (item.group != null &&
            ('agent group'.contains(query) || 'bot group'.contains(query)))) {
      return true;
    }
    if (contains(item.chat?.key.workspace.profileName) ||
        contains(item.bot?.profile.name)) {
      return true;
    }
    return contains(item.messagePreview);
  }

  Future<void> _archiveInboxItem(WorkspaceRecentItem item) async {
    final chat = item.chat;
    if (chat == null || _archivingInbox.contains(chat.key)) return;
    final controller = widget.controller;
    final key = chat.key;
    final title = chat.title;
    setState(() {
      _archivingInbox.add(key);
      _inboxActionError = null;
    });
    try {
      await controller.archiveInboxItem(key, archived: true);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Archived $title'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              if (mounted) {
                setState(() {
                  _restoringInbox = true;
                  _inboxActionError = null;
                });
              }
              controller
                  .archiveInboxItem(key, archived: false)
                  .catchError((_) {
                    if (mounted) {
                      setState(
                        () => _inboxActionError =
                            'Could not restore $title. Refresh to check.',
                      );
                    }
                  })
                  .whenComplete(() {
                    if (mounted) {
                      setState(() => _restoringInbox = false);
                    }
                  });
            },
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _inboxActionError = 'Could not archive $title. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _archivingInbox.remove(key));
    }
  }

  Future<void> _markAllInboxRead(List<WorkspaceRecentItem> inboxItems) async {
    if (_markingAllRead) return;
    final unreadKeys = [
      for (final item in inboxItems)
        if (item.unread && item.chat != null) item.chat!.key,
    ];
    if (unreadKeys.isEmpty) return;
    setState(() {
      _markingAllRead = true;
      _inboxActionError = null;
    });
    try {
      final result = await widget.controller.markAllInboxRead(unreadKeys);
      if (!mounted) return;
      if (result.failed > 0) {
        setState(
          () => _inboxActionError =
              'Could not mark ${result.failed} ${result.failed == 1 ? 'result' : 'results'} read.',
        );
      }
    } finally {
      if (mounted) setState(() => _markingAllRead = false);
    }
  }

  Widget _inboxToolbar(
    BuildContext context, {
    required List<WorkspaceRecentItem> allInboxItems,
    required int inboxUnread,
  }) {
    final disabledMotion = MediaQuery.disableAnimationsOf(context);
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: WingSpacing.sm,
            runSpacing: WingSpacing.xs,
            children: [
              StudioButtonPress(
                child: ChoiceChip(
                  key: const ValueKey('recents-inbox-filter-all'),
                  showCheckmark: false,
                  label: const Text('All'),
                  selected: !_inboxUnreadOnly,
                  onSelected: (_) {
                    if (_inboxUnreadOnly) {
                      setState(() => _inboxUnreadOnly = false);
                    }
                  },
                ),
              ),
              StudioButtonPress(
                child: ChoiceChip(
                  key: const ValueKey('recents-inbox-filter-unread'),
                  showCheckmark: false,
                  label: Text(
                    inboxUnread > 0 ? 'Unread ($inboxUnread)' : 'Unread',
                  ),
                  selected: _inboxUnreadOnly,
                  onSelected: (_) {
                    if (!_inboxUnreadOnly) {
                      setState(() => _inboxUnreadOnly = true);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        StudioButtonPress(
          child: IconButton(
            key: const ValueKey('inbox-mark-all-read'),
            tooltip: _markingAllRead ? 'Marking all read' : 'Mark all read',
            onPressed: inboxUnread > 0 && !_markingAllRead
                ? () => _markAllInboxRead(allInboxItems)
                : null,
            icon: _markingAllRead
                ? SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      value: disabledMotion ? 0.75 : null,
                      semanticsLabel: 'Marking all read',
                    ),
                  )
                : const Icon(Icons.done_all_rounded),
          ),
        ),
      ],
    );
  }

  String _foldedSummary(InboxRoutineGroup group) {
    final parts = <String>[
      '${group.olderCount} older ${group.olderCount == 1 ? 'run' : 'runs'}',
      if (group.olderUnreadCount > 0) '${group.olderUnreadCount} unread',
      if (group.olderFailedCount > 0) '${group.olderFailedCount} failed',
      if (group.olderRunningCount > 0) '${group.olderRunningCount} running',
    ];
    return parts.join(' · ');
  }

  List<Widget> _buildInboxEntries(
    BuildContext context, {
    required List<WorkspaceRecentItem> displayed,
    required Widget Function(
      WorkspaceRecentItem item,
      List<WorkspaceRecentItem> displayed,
    )
    cardBuilder,
  }) {
    final tokens = WingTokens.of(context);
    final groups = WorkspaceRecentsSession.groupInboxItems(displayed);
    final widgets = <Widget>[];
    for (final group in groups) {
      widgets.add(cardBuilder(group.latest, displayed));
      if (group.older.isNotEmpty) {
        final expanded = _expandedInboxGroups.contains(group.key);
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              key: ValueKey('inbox-fold-${group.key}'),
              borderRadius: WingRadius.control,
              onTap: () => setState(() {
                if (!expanded) {
                  _expandedInboxGroups.add(group.key);
                } else {
                  _expandedInboxGroups.remove(group.key);
                }
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                      color: tokens.muted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _foldedSummary(group),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.3,
                          color: group.olderFailedCount > 0
                              ? tokens.danger
                              : tokens.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        if (expanded) {
          for (final older in group.older) {
            widgets.add(
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: cardBuilder(older, displayed),
              ),
            );
          }
        }
      }
    }
    return widgets;
  }

  Widget _tabChips(int inboxUnread) => Wrap(
    spacing: WingSpacing.sm,
    runSpacing: WingSpacing.sm,
    children: [
      StudioButtonPress(
        child: ChoiceChip(
          key: const ValueKey('recents-tab-all'),
          showCheckmark: false,
          label: const Text('All recent'),
          selected: !_inboxOnly,
          onSelected: (_) {
            if (_inboxOnly) setState(() => _inboxOnly = false);
          },
        ),
      ),
      StudioButtonPress(
        child: ChoiceChip(
          key: const ValueKey('recents-tab-inbox'),
          showCheckmark: false,
          avatar: const Icon(Icons.inbox_outlined, size: 18),
          label: Text(inboxUnread > 0 ? 'Inbox ($inboxUnread)' : 'Inbox'),
          selected: _inboxOnly,
          onSelected: (_) {
            if (!_inboxOnly) setState(() => _inboxOnly = true);
          },
        ),
      ),
    ],
  );

  Widget _errorBanner(String error) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: StudioErrorFrame(
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Row(
          children: [
            Expanded(child: StudioError(error, framed: false)),
            const SizedBox(width: WingSpacing.sm),
            StudioRefreshMorphButton(
              tooltip: 'Retry loading recent chats',
              onPressed: _refreshing ? null : _refresh,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _emptyState({required bool filtered}) {
    if (filtered) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
        child: Column(
          children: [
            Icon(
              Icons.search_off,
              size: 36,
              color: WingTokens.of(context).muted,
            ),
            const SizedBox(height: 12),
            const Text('No matching recent chats', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            StudioButtonPress(
              child: IconButton.outlined(
                key: const ValueKey('recents-desktop-clear-filter-empty'),
                tooltip: 'Clear filter',
                onPressed: () {
                  _filterController.clear();
                  setState(() => _filterQuery = '');
                },
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      );
    }
    final unreadFilteredEmpty = _inboxOnly && _inboxUnreadOnly;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(_inboxOnly ? Icons.inbox_outlined : Icons.history, size: 40),
          const SizedBox(height: 16),
          Text(
            unreadFilteredEmpty
                ? (_session.inboxReadIncomplete
                      ? 'No unread results loaded'
                      : 'No unread routine results')
                : _inboxOnly
                ? 'No routine results yet'
                : 'No recent chats',
            textAlign: TextAlign.center,
          ),
          if (_inboxOnly && !unreadFilteredEmpty && widget.onOpenRoutines != null) ...[
            const SizedBox(height: 12),
            StudioButtonPress(
              child: IconButton.outlined(
                key: const ValueKey('inbox-open-routines'),
                tooltip: 'Open routines',
                onPressed: widget.onOpenRoutines,
                icon: const Icon(Icons.schedule_outlined),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDesktopSplit(
    BuildContext context, {
    required List<WorkspaceRecentItem> items,
    required List<WorkspaceRecentItem> allInboxItems,
    required int inboxUnread,
    required bool loadingActive,
    required String loadingLabel,
    required Widget Function(
      WorkspaceRecentItem item,
      List<WorkspaceRecentItem> displayed,
    )
    cardBuilder,
  }) {
    final tokens = WingTokens.of(context);
    final hairline = tokens.border.withValues(alpha: 0.55);
    final normalizedQuery = _filterQuery.trim().toLowerCase();
    final hasFilter = normalizedQuery.isNotEmpty;
    final visibleItems = hasFilter
        ? List<WorkspaceRecentItem>.unmodifiable(
            items.where((item) => _matchesFilter(item, normalizedQuery)),
          )
        : items;
    return Material(
      type: MaterialType.transparency,
      child: StudioLoadingFrame(
        child: StudioPageLoading(
          active: loadingActive,
          label: loadingLabel,
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: hairline)),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: WingSpacing.md,
                    right: WingSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: StudioFormHeader(
                          title: Text(
                            'Recents',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      StudioRefreshMorphButton(
                        key: const ValueKey('recents-desktop-refresh'),
                        tooltip: 'Refresh recent chats',
                        onPressed: _refreshing ? null : _refresh,
                      ),
                      if (widget.onNewChat != null)
                        StudioButtonPress(
                          child: IconButton(
                            key: const ValueKey('recents-desktop-new-chat'),
                            tooltip: 'New chat',
                            onPressed: widget.onNewChat,
                            icon: const Icon(Icons.add),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: hairline)),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.md,
                  WingSpacing.sm,
                  WingSpacing.md,
                  WingSpacing.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _tabChips(inboxUnread),
                    if (_inboxOnly) ...[
                      const SizedBox(height: WingSpacing.xs),
                      _inboxToolbar(
                        context,
                        allInboxItems: allInboxItems,
                        inboxUnread: inboxUnread,
                      ),
                    ],
                    const SizedBox(height: WingSpacing.sm),
                    viewportSelection(
                      TextField(
                        key: const ValueKey('recents-desktop-filter'),
                        controller: _filterController,
                        onChanged: (value) =>
                            setState(() => _filterQuery = value),
                        textInputAction: TextInputAction.search,
                        style: TextStyle(fontSize: 13, color: tokens.onSurface),
                        decoration: InputDecoration(
                          hintText: 'Filter…',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          prefixIcon: const Icon(Icons.search, size: 18),
                          prefixIconConstraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 34,
                          ),
                          suffixIcon: _filterQuery.isEmpty
                              ? null
                              : StudioButtonPress(
                                  child: IconButton(
                                    key: const ValueKey(
                                      'recents-desktop-filter-clear',
                                    ),
                                    tooltip: 'Clear filter',
                                    onPressed: () {
                                      _filterController.clear();
                                      setState(() => _filterQuery = '');
                                    },
                                    icon: const Icon(Icons.close, size: 16),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 34,
                                      minHeight: 34,
                                    ),
                                    style: IconButton.styleFrom(
                                      minimumSize: const Size(34, 34),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ),
                                ),
                          suffixIconConstraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 34,
                          ),
                        ),
                        selectionWidthStyle: .tight,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Scrollbar(
                controller: _scrollController,
                child: StudioRefresh(
                  available: true,
                  onRefresh: _refresh,
                  child: ListView(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.md,
                      WingSpacing.sm,
                      WingSpacing.md,
                      WingSpacing.md,
                    ),
                    children: [
                      if (_session.catalog.error case final error?)
                        _errorBanner(error),
                      if (_inboxOnly && _inboxActionError != null)
                        _errorBanner(_inboxActionError!),
                      if (visibleItems.isEmpty &&
                          _session.contentAvailable &&
                          _session.catalog.error == null)
                        _emptyState(filtered: hasFilter),
                      if (_inboxOnly)
                        ..._buildInboxEntries(
                          context,
                          displayed: visibleItems,
                          cardBuilder: cardBuilder,
                        )
                      else
                        for (final item in visibleItems)
                          cardBuilder(item, visibleItems),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final rawAllItems = _session.items();
    final awaitingInitial =
        widget.visible &&
        _session.awaitingInitialLoad &&
        rawAllItems.every(
          (item) =>
              item.group == null &&
              item.chat?.activity == null &&
              item.chat?.inbox == null,
        );
    final allItems = awaitingInitial
        ? const <WorkspaceRecentItem>[]
        : rawAllItems;
    final inboxItems = _session.inboxItems();
    final filteredInboxItems = _inboxUnreadOnly
        ? List<WorkspaceRecentItem>.unmodifiable(
            inboxItems.where((item) => item.unread),
          )
        : inboxItems;
    final items = _inboxOnly ? filteredInboxItems : allItems;
    final inboxUnread = _session.inboxUnreadCount;
    final now = DateTime.now();
    final colors = controller.appPreferences.profileColorsFor(
      controller.connectionIdentity,
    );
    final loadingActive =
        _session.contentLoading ||
        _refreshing ||
        _restoringInbox ||
        awaitingInitial;
    final loadingLabel = _restoringInbox
        ? 'Restoring result'
        : _refreshing
        ? 'Refreshing recent chats'
        : 'Loading recent chats';
    return ValueListenableBuilder(
      valueListenable: colors,
      builder: (context, choices, _) {
        Widget buildCard(
          WorkspaceRecentItem item,
          List<WorkspaceRecentItem> displayed, {
          required bool compactDesktop,
        }) {
          final inbox = item.chat?.inbox;
          final canArchive =
              _inboxOnly &&
              inbox != null &&
              inbox.supportsArchive &&
              !inbox.running;
          final archiving =
              item.chat != null && _archivingInbox.contains(item.chat!.key);
          return RecentIdentityCard(
            item: item,
            bots: widget.bots.state.bots,
            now: now,
            profileChoice: choices
                .profiles[item.chat?.key.workspace.profileName]
                ?.displayChoice,
            isDefault:
                controller.discovery
                    ?.named(item.chat?.key.workspace.profileName ?? '')
                    ?.isDefault ==
                true,
            compactDesktop: compactDesktop,
            selected:
                compactDesktop &&
                widget.selectedIdentity != null &&
                (widget.selectedIdentity == item.conversation.key ||
                    widget.selectedIdentity == item.identity),
            onSecondaryTapDown: widget.onItemSecondaryTap == null
                ? null
                : (details) =>
                      widget.onItemSecondaryTap!(item, details.globalPosition),
            onArchive: canArchive ? () => _archiveInboxItem(item) : null,
            archiving: archiving,
            onTap: controller.switching || _opening
                ? null
                : () {
                    if (item.group case final group?) {
                      _openGroup(group);
                    } else {
                      widget.onOpen(item.chat!, displayed);
                    }
                  },
          );
        }
        if (widget.desktopSplit) {
          return _buildDesktopSplit(
            context,
            items: items,
            allInboxItems: inboxItems,
            inboxUnread: inboxUnread,
            loadingActive: loadingActive,
            loadingLabel: loadingLabel,
            cardBuilder: (item, displayed) =>
                buildCard(item, displayed, compactDesktop: true),
          );
        }
        return StudioPageLoading(
          active: loadingActive,
          label: loadingLabel,
          child: StudioRefresh(
            available: true,
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _tabChips(inboxUnread),
                      if (_inboxOnly) ...[
                        const SizedBox(height: WingSpacing.xs),
                        _inboxToolbar(
                          context,
                          allInboxItems: inboxItems,
                          inboxUnread: inboxUnread,
                        ),
                      ],
                    ],
                  ),
                ),
                if (_session.catalog.error case final error?)
                  _errorBanner(error),
                if (_inboxOnly && _inboxActionError != null)
                  _errorBanner(_inboxActionError!),
                if (items.isEmpty &&
                    _session.contentAvailable &&
                    _session.catalog.error == null)
                  _emptyState(filtered: false),
                if (_inboxOnly)
                  ..._buildInboxEntries(
                    context,
                    displayed: items,
                    cardBuilder: (item, displayed) =>
                        buildCard(item, displayed, compactDesktop: false),
                  )
                else
                  for (final item in items)
                    buildCard(item, items, compactDesktop: false),
              ],
            ),
          ),
        );
      },
    );
  }
}
