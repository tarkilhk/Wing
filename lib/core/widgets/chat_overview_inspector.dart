import 'package:flutter/material.dart';

import '../theme/profile_colors.dart';
import '../theme/wing_theme.dart';
import 'chat_overview_sheet.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

/// Docked 320dp right-pane inspector displaying strictly chat-scoped context
/// and actions on wide displays (`>= 1200dp`, e.g. Samsung DeX and desktop).
class ChatOverviewInspector extends StatelessWidget {
  const ChatOverviewInspector({
    super.key,
    required this.snapshot,
    this.onReviewNeed,
    this.onOpenChatItems,
    this.onOpenFiles,
    this.filesSubtitle,
    this.onOpenBotOverview,
    this.onOpenScreen,
    this.onCloseInspector,
    this.width = 320,
  });

  final ChatOverviewSnapshot snapshot;
  final VoidCallback? onReviewNeed;
  final VoidCallback? onOpenChatItems;
  final VoidCallback? onOpenFiles;
  final String? filesSubtitle;
  final VoidCallback? onOpenBotOverview;
  final VoidCallback? onOpenScreen;
  final VoidCallback? onCloseInspector;
  final double width;

  Widget _agentBadge(BuildContext context) {
    final tokens = WingTokens.of(context);
    final color = desktopProfileColor(snapshot.profileName) ?? tokens.muted;
    final labelSource = snapshot.agentName.trim().isNotEmpty
        ? snapshot.agentName.trim()
        : snapshot.profileName.trim();
    final initial = labelSource.isEmpty
        ? '?'
        : labelSource.characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        key: const ValueKey('chat-inspector-agent-badge'),
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: color.withValues(alpha: .20),
          borderRadius: WingRadius.control,
          border: Border.all(color: color.withValues(alpha: .35)),
        ),
        child: Center(
          child: snapshot.isDefaultProfile
              ? Icon(Icons.home_outlined, size: 18, color: color)
              : Text(
                  initial,
                  style: TextStyle(
                    color: color,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
    final subtitle = snapshot.isDefaultProfile
        ? 'Default profile'
        : snapshot.profileName.trim();

    final actions = <Widget>[
      if (onOpenBotOverview != null)
        StudioButtonPress(
          child: IconButton(
            key: const ValueKey('chat-inspector-bot-settings'),
            tooltip: 'Bot overview',
            icon: const Icon(Icons.tune_outlined),
            onPressed: onOpenBotOverview,
          ),
        ),
      if (onCloseInspector != null)
        StudioButtonPress(
          child: IconButton(
            key: const ValueKey('chat-inspector-close'),
            tooltip: 'Close inspector',
            icon: const Icon(Icons.close),
            onPressed: onCloseInspector,
          ),
        ),
    ];

    final identityText = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(snapshot.agentName, style: theme.textTheme.titleMedium),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(subtitle, style: theme.textTheme.bodySmall),
        ],
      ],
    );

    if (largeText) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _agentBadge(context),
              const Spacer(),
              ...actions,
            ],
          ),
          const SizedBox(height: WingSpacing.sm),
          identityText,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: _agentBadge(context),
        ),
        const SizedBox(width: WingSpacing.md),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: identityText,
          ),
        ),
        ...actions,
      ],
    );
  }

  Widget _sectionHeading(BuildContext context, String title) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(
        top: WingSpacing.lg,
        bottom: WingSpacing.sm,
      ),
      child: Semantics(
        header: true,
        child: Text(title, style: theme.textTheme.titleMedium),
      ),
    );
  }

  IconData _needIcon(String kind) => switch (kind.toLowerCase()) {
    'approval' => Icons.gpp_maybe_outlined,
    'question' => Icons.help_outline,
    'secret' => Icons.lock_outline,
    _ => Icons.warning_amber_rounded,
  };

  Widget _needsSection(BuildContext context) {
    final needs = snapshot.needs;
    final tokens = WingTokens.of(context);
    final tint = StudioErrorSeverity.noResult.color(tokens);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sectionHeading(context, 'Needs you'),
        StudioErrorFrame(
          key: const ValueKey('chat-inspector-needs-card'),
          severity: StudioErrorSeverity.noResult,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var index = 0; index < needs.length; index++) ...[
                if (index > 0)
                  Divider(height: 1, color: tint.withValues(alpha: .22)),
                Builder(
                  builder: (context) {
                    final need = needs[index];
                    return StudioButtonPress(
                      child: InkWell(
                        key: ValueKey('chat-inspector-need-$index'),
                        onTap: onReviewNeed,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: WingSpacing.md,
                              vertical: WingSpacing.sm,
                            ),
                            child: Row(
                              children: [
                                ExcludeSemantics(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: tint.withValues(alpha: .14),
                                    ),
                                    child: SizedBox.square(
                                      dimension: 34,
                                      child: Icon(
                                        _needIcon(need.kind),
                                        size: 18,
                                        color: tint,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: WingSpacing.md),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        need.title,
                                        style: tokens.typography.section
                                            .copyWith(
                                              fontSize: 14,
                                              color: tokens.onSurface,
                                            ),
                                      ),
                                      if (need.detail case final detail?
                                          when detail.trim().isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          detail.trim(),
                                          style: tokens.typography.label
                                              .copyWith(
                                                color: tokens.muted,
                                                fontWeight: FontWeight.w400,
                                                letterSpacing: 0,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (onReviewNeed != null) ...[
                                  const SizedBox(width: WingSpacing.sm),
                                  Icon(
                                    Icons.chevron_right,
                                    size: 20,
                                    color: tokens.muted,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _group(BuildContext context, List<Widget> children, {Key? key}) {
    final tokens = WingTokens.of(context);
    return Material(
      key: key,
      color: tokens.raised,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0) const Divider(height: 1),
            children[index],
          ],
        ],
      ),
    );
  }

  Widget _sessionRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    bool monospace = false,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
    final valueStyle = monospace
        ? tokens.typography.mono.copyWith(
            color: tokens.onSurface,
            fontSize: 12.5,
          )
        : theme.textTheme.bodySmall?.copyWith(
            color: tokens.onSurface,
            fontWeight: FontWeight.w500,
          );

    if (largeText) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                ExcludeSemantics(
                  child: Icon(icon, size: 16, color: tokens.muted),
                ),
                const SizedBox(width: WingSpacing.sm),
                Expanded(child: Text(label, style: theme.textTheme.bodySmall)),
              ],
            ),
            const SizedBox(height: 2),
            Text(value, style: valueStyle),
          ],
        ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.sm,
        ),
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(icon, size: 16, color: tokens.muted)),
            const SizedBox(width: WingSpacing.sm),
            Text(label, style: theme.textTheme.bodySmall),
            const SizedBox(width: WingSpacing.md),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: valueStyle,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _sessionSection(BuildContext context) {
    final rows = <Widget>[
      if (snapshot.connectionLabel case final connection?
          when connection.trim().isNotEmpty)
        _sessionRow(
          context,
          icon: Icons.dns_outlined,
          label: 'Instance',
          value: connection.trim(),
        ),
      if (snapshot.modelLabel case final model? when model.trim().isNotEmpty)
        _sessionRow(
          context,
          icon: Icons.memory_outlined,
          label: 'Model',
          value: model.trim(),
          monospace: true,
        ),
      if (snapshot.contextSummary case final summary?
          when summary.trim().isNotEmpty)
        _sessionRow(
          context,
          icon: Icons.donut_large_outlined,
          label: 'Context',
          value: summary.trim(),
        ),
    ];
    if (rows.isEmpty) return null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sectionHeading(context, 'Session'),
        _group(
          context,
          rows,
          key: const ValueKey('chat-inspector-session-card'),
        ),
      ],
    );
  }

  Widget? _chatActionsSection(BuildContext context) {
    final theme = Theme.of(context);
    final rows = <Widget>[
      if (onOpenChatItems != null)
        StudioButtonPress(
          child: ListTile(
            key: const ValueKey('chat-inspector-chat-items'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            minTileHeight: 52,
            minVerticalPadding: 6,
            leading: const Icon(Icons.folder_outlined, size: 20),
            title: Text('Chat items', style: theme.textTheme.titleSmall),
            subtitle: Text(
              switch (snapshot.chatItemsCount) {
                null => 'Files, code and outputs from this chat',
                0 => 'No saved items yet',
                1 => '1 item in this chat',
                final count => '$count items in this chat',
              },
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: onOpenChatItems,
          ),
        ),
      if (onOpenFiles != null)
        StudioButtonPress(
          child: ListTile(
            key: const ValueKey('chat-inspector-files'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            minTileHeight: 52,
            minVerticalPadding: 6,
            leading: const Icon(Icons.folder_open_outlined, size: 20),
            title: Text('Files', style: theme.textTheme.titleSmall),
            subtitle: Text(
              filesSubtitle?.trim().isNotEmpty == true
                  ? filesSubtitle!.trim()
                  : 'Browse, preview and edit server files',
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: onOpenFiles,
          ),
        ),
      if (onOpenScreen != null)
        StudioButtonPress(
          child: ListTile(
            key: const ValueKey('chat-inspector-view-screen'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            minTileHeight: 52,
            minVerticalPadding: 6,
            leading: const Icon(Icons.monitor_outlined, size: 20),
            title: Text('View screen', style: theme.textTheme.titleSmall),
            subtitle: Text(
              'Open the bot’s live display',
              style: theme.textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: onOpenScreen,
          ),
        ),
    ];
    if (rows.isEmpty) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sectionHeading(context, 'Chat actions'),
        _group(context, rows),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final session = _sessionSection(context);
    final chatActions = _chatActionsSection(context);
    return SizedBox(
      width: width,
      child: Material(
        color: tokens.surface,
        child: StudioLoadingFrame(
          child: SafeArea(
            left: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                WingSpacing.lg,
                WingSpacing.md,
                WingSpacing.lg,
                WingSpacing.xl,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _header(context),
                  if (snapshot.needs.isNotEmpty) _needsSection(context),
                  ?session,
                  ?chatActions,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
