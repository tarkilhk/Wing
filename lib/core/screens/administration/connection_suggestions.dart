import 'package:flutter/material.dart';

import '../../models/app_connections.dart';
import '../../models/connection_suggestion.dart';
import '../../services/app_connections_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/connection_artwork.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';

/// The 9 × 3 sheet is rendered from the public Hermes connector catalog.
/// The sheet contains only artwork. It is never used to infer availability.
const _logoIndex = <String, int>{
  "airtable": 0,
  "asana": 1,
  "better_stack_mcp": 2,
  "box": 3,
  "calendly": 4,
  "canva_mcp": 5,
  "confluence": 6,
  "datadog_mcp": 7,
  "gmail": 8,
  "googlecalendar": 9,
  "googledocs": 10,
  "googledrive": 11,
  "googleslides": 12,
  "googletasks": 13,
  "granola_mcp": 14,
  "intercom_mcp": 15,
  "jira": 16,
  "linear": 17,
  "metabase": 18,
  "notion": 19,
  "posthog_mcp": 20,
  "sentry_mcp": 21,
  "shopify": 22,
  "slack": 23,
  "stripe_mcp": 24,
  "todoist_mcp": 25,
  "vercel_mcp": 26,
};

class ConnectionMark extends StatelessWidget {
  const ConnectionMark(this.item, {super.key});
  final AppConnectionItem item;

  /// True when [slug] has a bundled full-color sprite in `assets/connections/catalog.png`.
  static bool hasCatalogLogo(String slug) => _logoIndex.containsKey(slug);

  @override
  Widget build(BuildContext context) {
    final index = _logoIndex[item.targetId];
    final health = item.kind == AppConnectionKind.mcpServer;
    if (!health && index == null) return const Icon(Icons.apps_outlined, size: 22);
    return ExcludeSemantics(
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
        ),
        child: health
            ? const Icon(
                Icons.monitor_heart_rounded,
                color: Color(0xffdc5365),
                size: 23,
              )
            : Image.asset(
                'assets/connections/catalog.png',
                width: 22,
                height: 22,
                scale: 96 / 22,
                fit: BoxFit.none,
                alignment: Alignment((index! % 9) / 4 - 1, (index ~/ 9) - 1.0),
              ),
      ),
    );
  }
}

class ConnectionSuggestions extends StatefulWidget {
  const ConnectionSuggestions({
    super.key,
    required this.session,
    required this.onOpen,
    required this.onDraft,
  });
  final AppConnectionsSession session;
  final Future<void> Function(AppConnectionItem) onOpen;
  final ValueChanged<String> onDraft;

  void _open(BuildContext anchor, ConnectionIdea idea) {
    adminPush<void>(
      anchor,
      (_) => _SuggestionDetail(
        idea: idea,
        session: session,
        onOpen: onOpen,
        onDraft: onDraft,
      ),
    );
  }

  void _browse(BuildContext context) {
    adminPush<void>(
      context,
      (anchor) => ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final choices = session.suggestions;
          return AdminPage(
            title: 'Things to try',
            scope: session.scopeLabel,
            child: StudioPageLoading(
              active: session.ideasLoading,
              label: 'Refreshing connections',
              child: choices.isEmpty
                  ? const _Unavailable()
                  : ListView.separated(
                      padding: const EdgeInsets.all(WingSpacing.lg),
                      itemCount: choices.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: WingSpacing.md),
                      itemBuilder: (_, i) => _SuggestionCard(
                        row: choices[i],
                        onTap: () => _open(anchor, choices[i].idea),
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }

  @override
  State<ConnectionSuggestions> createState() => _ConnectionSuggestionsState();
}

class _ConnectionSuggestionsState extends State<ConnectionSuggestions> {
  final _pages = PageController();
  late AppConnectionsFilter _lastFilter = widget.session.state.filter;
  late String _lastQuery = widget.session.state.query;
  int _page = 0;

  @override
  void didUpdateWidget(ConnectionSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    final state = widget.session.state;
    if (state.filter != _lastFilter || state.query != _lastQuery) {
      _lastFilter = state.filter;
      _lastQuery = state.query;
      _page = 0;
      if (_pages.hasClients) {
        _pages.jumpToPage(0);
      }
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session, results = session.suggestions;
    final rows = results.take(4).toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final current = _page.clamp(0, rows.length - 1);
    final tokens = WingTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                session.state.query.trim().isNotEmpty
                    ? 'Matching ideas'
                    : rows[current].ready
                    ? 'Ready to try'
                    : 'Discover',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (results.length > rows.length)
              StudioButtonPress(
                child: IconButton(
                  tooltip: 'Browse all ${results.length} ideas',
                  onPressed: () => widget._browse(context),
                  icon: const Icon(Icons.grid_view_rounded),
                ),
              ),
          ],
        ),
        const SizedBox(height: WingSpacing.xs),
        // Measure only the four captions at the user's actual text scale.
        // Swiping never resizes the viewport or moves the next control.
        Stack(
          children: [
            for (final row in rows)
              ExcludeSemantics(
                child: Visibility(
                  visible: false,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: _Caption(row: row, measure: true),
                ),
              ),
            Positioned.fill(
              child: PageView.builder(
                controller: _pages,
                itemCount: rows.length,
                onPageChanged: (i) {
                  if (i != _page) setState(() => _page = i);
                },
                itemBuilder: (_, i) => _SuggestionCard(
                  row: rows[i],
                  onTap: () => widget._open(context, rows[i].idea),
                ),
              ),
            ),
          ],
        ),
        if (rows.length > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < rows.length; i++)
                Semantics(
                  selected: current == i,
                  child: StudioButtonPress(
                    child: IconButton(
                      tooltip: 'Show ${rows[i].idea.title}',
                      onPressed: () {
                        if (MediaQuery.disableAnimationsOf(context)) {
                          _pages.jumpToPage(i);
                          return;
                        }
                        _pages.animateToPage(
                          i,
                          duration: const Duration(milliseconds: 190),
                          curve: Curves.easeOutCubic,
                        );
                      },
                      icon: Container(
                        width: i == current ? 24 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i == current
                              ? Theme.of(context).colorScheme.primary
                              : tokens.muted,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          )
        else
          const SizedBox(height: WingSpacing.md),
      ],
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({required this.row, required this.onTap});
  final ConnectionSuggestion row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final names = row.connections.map((item) => item.name).join(' and ');
    return Semantics(
      button: true,
      label: '${row.idea.title}. $names. ${row.idea.subtitle}',
      onTap: onTap,
      excludeSemantics: true,
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: BorderRadius.circular(WingRadius.xl),
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(WingRadius.xl),
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Positioned.fill(
                  child: ConnectionArtwork(row.idea.scene, captioned: true),
                ),
                _Caption(row: row),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption({required this.row, this.measure = false});
  final ConnectionSuggestion row;
  final bool measure;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final large =
          MediaQuery.textScalerOf(context).scale(16) > 21 || box.maxWidth < 285;
      final theme = Theme.of(context).textTheme;
      return Container(
        width: box.maxWidth,
        constraints: const BoxConstraints(minHeight: 156),
        alignment: Alignment.centerLeft,
        decoration: !measure && large
            ? const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xf20f2937),
                    Color(0xed0f2937),
                    Color(0x000f2937),
                  ],
                  stops: [0, .65, 1],
                ),
              )
            : null,
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          large ? 16 : box.maxWidth * .42,
          large ? 108 : 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 30,
              child: measure
                  ? null
                  : Row(
                      children: [
                        for (final app in row.connections)
                          Padding(
                            padding: const EdgeInsets.only(right: 5),
                            child: ConnectionMark(app),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 10),
            Text(
              row.idea.title,
              style: theme.titleMedium!.copyWith(
                fontSize: 18,
                color: Colors.white,
                fontWeight: FontWeight.w600,
                height: 1.22,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              row.idea.subtitle,
              style: theme.bodySmall!.copyWith(
                fontSize: 13.5,
                color: const Color(0xffe1f0f5),
                height: 1.35,
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _Unavailable extends StatelessWidget {
  const _Unavailable();
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(16),
    child: Text(
      'These connections are no longer available. Go back to Connections to review access.',
    ),
  );
}

class _SuggestionDetail extends StatelessWidget {
  const _SuggestionDetail({
    required this.idea,
    required this.session,
    required this.onOpen,
    required this.onDraft,
  });
  final ConnectionIdea idea;
  final AppConnectionsSession session;
  final Future<void> Function(AppConnectionItem) onOpen;
  final ValueChanged<String> onDraft;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final row = session.suggestion(idea);
      final theme = Theme.of(context).textTheme;
      return AdminPage(
        title: idea.title,
        scope: session.scopeLabel,
        child: StudioPageLoading(
          active: session.ideaLoading(idea),
          label: 'Updating connections',
          child: row == null
              ? Center(
                  child: session.canRecover
                      ? AdminNotice.error(
                          'Could not update connections.',
                          retry: session.loading ? null : session.refresh,
                        )
                      : const _Unavailable(),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 540),
                        child: ClipRRect(
                          borderRadius: WingRadius.card,
                          child: AspectRatio(
                            aspectRatio: 360 / 156,
                            child: ConnectionArtwork(idea.scene),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(idea.subtitle),
                    const SizedBox(height: 20),
                    Text('Connections', style: theme.titleMedium),
                    const SizedBox(height: 8),
                    AdminGroup(
                      children: [
                        for (final app in row.connections)
                          StudioButtonPress(
                            child: ListTile(
                              leading: ConnectionMark(app),
                              title: Text(app.name),
                              subtitle: Text(
                                app.kind == AppConnectionKind.mcpServer
                                    ? 'Workout tool connected'
                                    : app.hasActiveAccount
                                    ? app.accountSummary
                                    : app.statusLabel,
                              ),
                              trailing: Icon(
                                app.hasActiveAccount ||
                                        app.kind == AppConnectionKind.mcpServer
                                    ? Icons.chevron_right
                                    : Icons.add_link,
                              ),
                              enabled: !session.ideaLoading(idea),
                              onTap: () => onOpen(app),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text('Chat draft', style: theme.titleMedium),
                    const SizedBox(height: 8),
                    viewportSelection(SelectableText(idea.prompt, selectionWidthStyle: .tight)),
                    const SizedBox(height: 20),
                    if (row.ready)
                      StudioButtonPress(
                        child: FilledButton(
                          onPressed: session.ideaLoading(idea)
                              ? null
                              : () {
                                  if (ModalRoute.isCurrentOf(context) != true) {
                                    return;
                                  }
                                  final prompt = session.draftFor(idea);
                                  if (prompt != null) {
                                    onDraft(prompt);
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Connection changed. Check the app or tool and try again.',
                                        ),
                                      ),
                                    );
                                  }
                                },
                          child: const Text('Open in chat'),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      row.ready
                          ? 'You can edit this in a new chat before sending.'
                          : 'Connect the apps above to open this draft in chat.',
                      style: theme.bodySmall,
                    ),
                  ],
                ),
        ),
      );
    },
  );
}
