import 'package:flutter/material.dart';
import '../widgets/studio_form_actions.dart' show StudioFormHeader;
import '../widgets/studio_loading.dart';
import '../models/bots.dart';
import '../models/chat_runtime.dart';
import '../models/health_alert.dart';
import '../models/profile_live_activity.dart';
import '../services/bots_session.dart';
import '../services/profile_workspace_controller.dart';
import '../services/server_connection_status.dart';
import '../services/workspace_recents_session.dart';
import '../widgets/recent_identity_card.dart';
import '../widgets/selection_viewport.dart';
import '../widgets/studio_error.dart';
import '../theme/wing_theme.dart';
export 'administration/administration_content.dart';

enum _RecentsSegment { all, attention, inbox }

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
    this.unreadBotGroups,
    this.healthAlerts = const [],
    this.onOpenHealthAlert,
    this.attentionCoverageCaption,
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
  final List<BotGroup>? unreadBotGroups;
  final List<HealthAlertGroup> healthAlerts;
  final ValueChanged<HealthAlertGroup>? onOpenHealthAlert;
  final String? attentionCoverageCaption;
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
  _RecentsSegment _segment = _RecentsSegment.all;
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
        (item.group != null && 'bot group'.contains(query))) {
      return true;
    }
    if (contains(item.chat?.key.workspace.profileName) ||
        contains(item.bot?.profile.name)) {
      return true;
    }
    return contains(item.messagePreview);
  }

  bool _matchesAlertFilter(HealthAlertGroup group, String query) {
    bool contains(String? value) =>
        value != null && value.toLowerCase().contains(query);
    return contains(group.lead.title) ||
        contains(group.lead.detail) ||
        contains(group.lead.profileName) ||
        contains(group.lead.connectionLabel);
  }

  List<WorkspaceRecentItem> _attentionRecentItems(
    List<WorkspaceRecentItem> allItems,
  ) {
    final result = <WorkspaceRecentItem>[];
    final seenGroups = <String>{};
    for (final item in allItems) {
      if (item.group case final group?) {
        if (group.blocked || item.unread) {
          seenGroups.add(group.key);
          result.add(item);
        }
        continue;
      }
      final chat = item.chat;
      if (chat == null) continue;
      final failed =
          widget.controller.browserChat(chat.key)?.runtime.execution ==
          ChatExecution.failed;
      if (chat.state == ProfileLiveActivityState.needsInput || failed) {
        result.add(item);
      }
    }
    for (final group in widget.unreadBotGroups ?? const <BotGroup>[]) {
      if (seenGroups.add(group.key)) {
        result.add(WorkspaceRecentItem.group(group, true));
      }
    }
    return List<WorkspaceRecentItem>.unmodifiable(result);
  }

  String _attentionCoverageText() {
    if (widget.attentionCoverageCaption case final custom?
        when custom.trim().isNotEmpty) {
      return custom.trim();
    }
    final profiles = widget.controller.discovery?.profiles.length ?? 0;
    final parts = <String>[
      profiles > 0
          ? 'Observed across $profiles ${profiles == 1 ? 'profile' : 'profiles'}'
          : 'Observed on this connection',
      if (widget.controller.recentsProfileErrors.isNotEmpty)
        'some profiles could not be checked',
      if (widget.controller.connectionStatus.transportAvailability ==
          ConnectionAvailability.unavailable)
        'offline snapshot'
      else
        'pull to refresh for latest',
    ];
    return parts.join(' · ');
  }

  Widget _attentionCoverageBanner(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Padding(
      key: const ValueKey('recents-attention-coverage'),
      padding: const EdgeInsets.only(bottom: WingSpacing.sm),
      child: Text(
        _attentionCoverageText(),
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: tokens.muted),
      ),
    );
  }

  Widget _healthAlertCard(BuildContext context, HealthAlertGroup group) {
    final tokens = WingTokens.of(context);
    final lead = group.lead;
    final critical = lead.severity == HealthAlertSeverity.critical;
    final tone = critical ? tokens.danger : tokens.warning;
    final meta = [
      lead.connectionLabel,
      if (lead.profileName case final profile? when profile.isNotEmpty) profile,
      if (lead.lastKnown) 'Last known',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        key: ValueKey('attention-health-alert-${group.id}'),
        color: tokens.raised,
        shape: RoundedRectangleBorder(
          borderRadius: WingRadius.card,
          side: BorderSide(color: tone.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: StudioButtonPress(
          child: InkWell(
            onTap: widget.onOpenHealthAlert == null
                ? null
                : () => widget.onOpenHealthAlert!(group),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    critical
                        ? Icons.error_outline
                        : Icons.warning_amber_outlined,
                    size: 20,
                    color: tone,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          lead.title,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: tokens.onSurface,
                              ),
                        ),
                        if (lead.detail.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            lead.detail,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: tokens.muted),
                          ),
                        ],
                        if (meta.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            meta,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: tokens.muted),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabChips(int inboxUnread, int attentionCount) => Wrap(
    spacing: WingSpacing.sm,
    runSpacing: WingSpacing.sm,
    children: [
      StudioButtonPress(
        child: ChoiceChip(
          key: const ValueKey('recents-tab-all'),
          showCheckmark: false,
          label: const Text('All recent'),
          selected: _segment == _RecentsSegment.all,
          onSelected: (_) {
            if (_segment != _RecentsSegment.all) {
              setState(() => _segment = _RecentsSegment.all);
            }
          },
        ),
      ),
      StudioButtonPress(
        child: ChoiceChip(
          key: const ValueKey('recents-tab-attention'),
          showCheckmark: false,
          avatar: const Icon(Icons.notifications_outlined, size: 18),
          label: Text(
            attentionCount > 0 ? 'Attention ($attentionCount)' : 'Attention',
          ),
          selected: _segment == _RecentsSegment.attention,
          onSelected: (_) {
            if (_segment != _RecentsSegment.attention) {
              setState(() => _segment = _RecentsSegment.attention);
            }
          },
        ),
      ),
      StudioButtonPress(
        child: ChoiceChip(
          key: const ValueKey('recents-tab-inbox'),
          showCheckmark: false,
          avatar: const Icon(Icons.inbox_outlined, size: 18),
          label: Text(inboxUnread > 0 ? 'Inbox ($inboxUnread)' : 'Inbox'),
          selected: _segment == _RecentsSegment.inbox,
          onSelected: (_) {
            if (_segment != _RecentsSegment.inbox) {
              setState(() => _segment = _RecentsSegment.inbox);
            }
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(
            switch (_segment) {
              _RecentsSegment.inbox => Icons.inbox_outlined,
              _RecentsSegment.attention => Icons.notifications_none_outlined,
              _RecentsSegment.all => Icons.history,
            },
            size: 40,
          ),
          const SizedBox(height: 16),
          Text(
            switch (_segment) {
              _RecentsSegment.inbox => 'No routine results yet',
              _RecentsSegment.attention => 'Nothing needs attention',
              _RecentsSegment.all => 'No recent chats',
            },
            textAlign: TextAlign.center,
          ),
          if (_segment == _RecentsSegment.inbox &&
              widget.onOpenRoutines != null) ...[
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
    required List<HealthAlertGroup> alerts,
    required int inboxUnread,
    required int attentionCount,
    required DateTime now,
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
    final visibleAlerts = hasFilter
        ? alerts
              .where((alert) => _matchesAlertFilter(alert, normalizedQuery))
              .toList(growable: false)
        : alerts;
    final showAttention = _segment == _RecentsSegment.attention;
    final emptyVisible =
        visibleItems.isEmpty && (!showAttention || visibleAlerts.isEmpty);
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
                    _tabChips(inboxUnread, attentionCount),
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
                      if (showAttention) _attentionCoverageBanner(context),
                      if (_session.catalog.error case final error?)
                        _errorBanner(error),
                      if (emptyVisible &&
                          _session.contentAvailable &&
                          _session.catalog.error == null)
                        _emptyState(filtered: hasFilter),
                      if (showAttention)
                        for (final alert in visibleAlerts)
                          _healthAlertCard(context, alert),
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
    final attentionItems = _attentionRecentItems(allItems);
    final attentionAlerts = widget.healthAlerts;
    final attentionCount = attentionItems.length + attentionAlerts.length;
    final items = switch (_segment) {
      _RecentsSegment.all => allItems,
      _RecentsSegment.attention => attentionItems,
      _RecentsSegment.inbox => inboxItems,
    };
    final showAttention = _segment == _RecentsSegment.attention;
    final inboxUnread = _session.inboxUnreadCount;
    final now = DateTime.now();
    final colors = controller.appPreferences.profileColorsFor(
      controller.connectionIdentity,
    );
    final loadingActive =
        _session.contentLoading || _refreshing || awaitingInitial;
    final loadingLabel = _refreshing
        ? 'Refreshing recent chats'
        : 'Loading recent chats';
    return ValueListenableBuilder(
      valueListenable: colors,
      builder: (context, choices, _) {
        Widget buildCard(
          WorkspaceRecentItem item,
          List<WorkspaceRecentItem> displayed, {
          required bool compactDesktop,
        }) => RecentIdentityCard(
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
              widget.selectedIdentity == item.identity,
          onSecondaryTapDown: widget.onItemSecondaryTap == null
              ? null
              : (details) =>
                    widget.onItemSecondaryTap!(item, details.globalPosition),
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
        if (widget.desktopSplit) {
          return _buildDesktopSplit(
            context,
            items: items,
            alerts: showAttention ? attentionAlerts : const [],
            inboxUnread: inboxUnread,
            attentionCount: attentionCount,
            now: now,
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
                  child: _tabChips(inboxUnread, attentionCount),
                ),
                if (showAttention) _attentionCoverageBanner(context),
                if (_session.catalog.error case final error?)
                  _errorBanner(error),
                if (items.isEmpty &&
                    (!showAttention || attentionAlerts.isEmpty) &&
                    _session.contentAvailable &&
                    _session.catalog.error == null)
                  _emptyState(filtered: false),
                if (showAttention)
                  for (final alert in attentionAlerts)
                    _healthAlertCard(context, alert),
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
