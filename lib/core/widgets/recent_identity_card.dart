import 'studio_loading.dart';
import 'package:flutter/material.dart';
import '../models/bots.dart';
import '../models/profile_live_activity.dart';
import '../models/profile_colors.dart';
import '../services/profile_workspace_controller.dart';
import '../theme/profile_colors.dart';
import '../theme/wing_theme.dart';
import '../screens/profile_project_actions.dart' show projectAvatar;
import 'bot_avatar.dart';
import 'bot_group_identity.dart';
import 'session_origin_cues.dart';

class RecentIdentityCard extends StatelessWidget {
  const RecentIdentityCard({
    super.key,
    required this.item,
    required this.bots,
    required this.now,
    required this.profileChoice,
    required this.isDefault,
    required this.onTap,
    this.compactDesktop = false,
    this.selected = false,
    this.onSecondaryTapDown,
    this.onArchive,
    this.archiving = false,
  });
  final WorkspaceRecentItem item;
  final Iterable<BotRecord> bots;
  final DateTime now;
  final ProfileColorChoice? profileChoice;
  final bool isDefault;
  final VoidCallback? onTap;
  final bool compactDesktop;
  final bool selected;
  final GestureTapDownCallback? onSecondaryTapDown;
  final VoidCallback? onArchive;
  final bool archiving;
  bool get _isFailed =>
      item.group?.blocked != true &&
      item.chat?.state != ProfileLiveActivityState.needsInput &&
      item.group?.working != true &&
      item.chat?.activity == null &&
      item.chat?.inbox?.running != true &&
      item.chat?.inbox?.failed == true;
  String get statusLabel =>
      item.group?.blocked == true ||
          item.chat?.state == ProfileLiveActivityState.needsInput
      ? 'Needs your input'
      : item.group?.working == true ||
            item.chat?.activity != null ||
            item.chat?.inbox?.running == true
      ? 'Running'
      : _isFailed
      ? 'Failed'
      : '';

  Widget _archiveAction(BuildContext context, WingTokens t) {
    final disabledMotion = MediaQuery.disableAnimationsOf(context);
    return IconButton(
      key: ValueKey('inbox-archive-${item.identity}'),
      tooltip: archiving ? 'Archiving result' : 'Archive result',
      visualDensity: VisualDensity.compact,
      onPressed: archiving ? null : onArchive,
      icon: archiving
          ? SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: disabledMotion ? 0.75 : null,
                semanticsLabel: 'Archiving result',
              ),
            )
          : Icon(Icons.archive_outlined, size: 18, color: t.muted),
    );
  }
  Widget _profileMarker(BuildContext context, String profile) {
    final color =
        profileChoiceColor(profile, profileChoice) ??
        WingTokens.of(context).muted;
    return Tooltip(
      message: 'Profile: $profile',
      child: Semantics(
        label: 'Profile: $profile',
        child: ExcludeSemantics(
          child: Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: .2),
              borderRadius: BorderRadius.circular(3),
            ),
            child: isDefault
                ? Icon(Icons.home_outlined, size: 14, color: color)
                : Text(
                    profile.characters.first.toUpperCase(),
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _chatMetadataRow(
    BuildContext context,
    ProfileRecentChat chat,
    WingTokens t,
  ) {
    final showSource =
        chat.inbox == null &&
        SessionSourceCue.isVisible(chat.source, clientName: chat.clientName);
    final showFork = SessionForkCue.isVisible(chat.parentSessionId);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 20),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        alignment: WrapAlignment.start,
        runAlignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (chat.inbox != null) ...[
                Icon(Icons.inbox_outlined, size: 18, color: t.muted),
                const SizedBox(width: 6),
              ] else if (chat.project != null) ...[
                projectAvatar(context, chat.project!, size: 20),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  chat.inbox != null
                      ? 'Hermes Inbox'
                      : chat.project?.name ?? 'No project',
                  style: TextStyle(fontSize: 12, height: 1.2, color: t.muted),
                ),
              ),
            ],
          ),
          if (showSource || showFork)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showSource)
                  SessionSourceCue(
                    source: chat.source,
                    clientName: chat.clientName,
                  ),
                if (showSource && showFork) const SizedBox(width: 4),
                if (showFork)
                  SessionForkCue(parentSessionId: chat.parentSessionId),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildCompactDesktop(
    BuildContext context, {
    required WingTokens t,
    required bool dark,
    required bool large,
    required Color primaryContainer,
    required String age,
    required double seconds,
    required bool active,
  }) {
    final row = item;
    final unreadTint = t.recentUnreadTint(primaryContainer);
    final body = selected
        ? primaryContainer
        : row.unread
        ? Color.lerp(t.raised, unreadTint.withValues(alpha: 1), unreadTint.a)!
        : t.raised;
    final border = selected
        ? Color.lerp(t.border, t.accent, 0.55)!
        : row.unread
        ? t.recentUnreadBorder
        : t.border;
    final band = selected
        ? Color.lerp(primaryContainer, t.accent, dark ? 0.08 : 0.06)!
        : row.unread
        ? primaryContainer
        : Color.lerp(t.raised, t.surface, dark ? 0.35 : 0.7)!;
    final title = row.group?.name ?? row.bot?.title ?? row.chat!.title;
    final time = Text(
      age,
      style: TextStyle(
        fontSize: 12,
        height: 1.3,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: row.lastMessage > 0 && seconds < 1800 ? t.accent : t.muted,
      ),
    );
    final showFooter = active || row.unread;
    final statusColor = _isFailed ? t.danger : t.accent;
    final status = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (statusLabel == 'Running')
          StudioWorkingIndicator.independent(
            label: statusLabel,
            size: 14,
            color: t.accent,
          )
        else if (_isFailed)
          Icon(Icons.error_outline, size: 14, color: t.danger)
        else
          Icon(Icons.chat_bubble_outline, size: 14, color: t.accent),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            statusLabel,
            style: TextStyle(
              fontSize: 12,
              height: 1.3,
              fontWeight: FontWeight.w500,
              color: statusColor,
            ),
          ),
        ),
      ],
    );
    final unreadLabel = Text(
      row.chat?.inbox == null ? 'New answer' : 'New result',
      style: TextStyle(
        fontSize: 12,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: t.accent,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        selected: selected,
        child: Material(
          key: ValueKey(
            row.group == null
                ? 'activity-${row.chat!.key.workspace.profileName}-${row.chat!.key.sessionId}'
                : 'recent-group-${row.group!.key}',
          ),
          color: body,
          shape: RoundedRectangleBorder(
            borderRadius: WingRadius.card,
            side: BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: StudioButtonPress(
            child: InkWell(
              onTap: onTap,
              onSecondaryTapDown: onSecondaryTapDown,
              hoverColor: t.onSurface.withValues(alpha: 0.045),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      10,
                      8,
                      10,
                      showFooter ? 6 : 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: large
                              ? CrossAxisAlignment.start
                              : CrossAxisAlignment.center,
                          children: [
                            if (row.unread) ...[
                              Padding(
                                padding: EdgeInsets.only(top: large ? 7 : 0),
                                child: Container(
                                  key: ValueKey(
                                    'recent-unread-dot-${row.identity}',
                                  ),
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: t.success,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Text(
                                title,
                                maxLines: large ? null : 1,
                                overflow: large
                                    ? TextOverflow.visible
                                    : TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.3,
                                  letterSpacing: -0.1,
                                  fontWeight: row.unread
                                      ? FontWeight.w700
                                      : selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: t.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            time,
                            if (onArchive != null) _archiveAction(context, t),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: row.group != null
                                  ? Text(
                                      'Agent group',
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.2,
                                        color: t.muted,
                                      ),
                                    )
                                  : row.bot != null
                                  ? const SizedBox.shrink()
                                  : _chatMetadataRow(context, row.chat!, t),
                            ),
                            const SizedBox(width: 8),
                            if (row.bot != null)
                              BorrowedBotAvatar(
                                bot: row.bot!,
                                name: row.bot!.title,
                                size: 28,
                              )
                            else if (row.group != null)
                              BotGroupIdentity(
                                group: row.group!,
                                bots: bots,
                                size: 28,
                              )
                            else
                              _profileMarker(
                                context,
                                row.chat!.key.workspace.profileName,
                              ),
                          ],
                        ),
                        if (row.messagePreview.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            row.messagePreview,
                            key: ValueKey('recent-message-${row.identity}'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: t.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (showFooter)
                    Container(
                      constraints: const BoxConstraints(minHeight: 24),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: band,
                        border: Border(
                          top: BorderSide(color: border.withValues(alpha: .5)),
                        ),
                      ),
                      child: large && active && row.unread
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                status,
                                const SizedBox(height: 2),
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: unreadLabel,
                                ),
                              ],
                            )
                          : Row(
                              children: [
                                if (active) Expanded(child: status),
                                if (active && row.unread)
                                  const SizedBox(width: 8),
                                if (row.unread)
                                  active
                                      ? unreadLabel
                                      : Expanded(child: unreadLabel),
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

  @override
  Widget build(BuildContext context) {
    final row = item;
    final large = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final textScaler = MediaQuery.textScalerOf(context);
    final bodyHeight =
        textScaler.scale(20) +
        6 +
        textScaler.scale(14.4).clamp(20.0, double.infinity);
    final t = WingTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final primaryContainer = Theme.of(context).colorScheme.primaryContainer;
    final seconds = (now.millisecondsSinceEpoch / 1000 - row.lastMessage).clamp(
      0.0,
      double.infinity,
    );
    final minutes = seconds ~/ 60;
    final age = row.lastMessage <= 0
        ? '—'
        : minutes == 0
        ? 'now'
        : minutes < 60
        ? '${minutes}m'
        : '${minutes ~/ 60}h';
    final active = statusLabel.isNotEmpty;
    if (compactDesktop) {
      return _buildCompactDesktop(
        context,
        t: t,
        dark: dark,
        large: large,
        primaryContainer: primaryContainer,
        age: age,
        seconds: seconds,
        active: active,
      );
    }
    final tint = t.recentUnreadTint(primaryContainer);
    final body = row.unread
        ? Color.lerp(t.raised, tint.withValues(alpha: 1), tint.a)!
        : t.raised;
    final border = row.unread ? t.recentUnreadBorder : t.border;
    final band = row.unread
        ? primaryContainer
        : Color.lerp(t.raised, t.surface, dark ? 0.35 : 0.7)!;
    final time = Text(
      age,
      style: TextStyle(
        fontSize: 12,
        height: 1.3,
        color: row.lastMessage > 0 && seconds < 1800 ? t.accent : t.muted,
      ),
    );
    final unread = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: t.success, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            row.chat?.inbox == null ? 'New answer' : 'New result',
            style: TextStyle(
              fontSize: 13,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: t.accent,
            ),
          ),
        ),
      ],
    );
    final statusColor = _isFailed ? t.danger : t.accent;
    final status = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (statusLabel == 'Running')
          StudioWorkingIndicator.independent(
            label: statusLabel,
            size: 14,
            color: t.accent,
          )
        else if (_isFailed)
          Icon(Icons.error_outline, size: 14, color: t.danger)
        else
          Icon(Icons.chat_bubble_outline, size: 14, color: t.accent),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            statusLabel,
            style: TextStyle(
              fontSize: 13,
              height: 1.3,
              fontWeight: FontWeight.w500,
              color: statusColor,
            ),
          ),
        ),
      ],
    );
    final right = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (row.unread) ...[Flexible(child: unread), const SizedBox(width: 12)],
        time,
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        key: ValueKey(
          row.group == null
              ? 'activity-${row.chat!.key.workspace.profileName}-${row.chat!.key.sessionId}'
              : 'recent-group-${row.group!.key}',
        ),
        color: body,
        shape: RoundedRectangleBorder(
          borderRadius: WingRadius.card,
          side: BorderSide(color: border),
        ),
        clipBehavior: Clip.antiAlias,
        child: StudioButtonPress(
          child: InkWell(
            onTap: onTap,
            onSecondaryTapDown: onSecondaryTapDown,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  constraints: BoxConstraints(minHeight: bodyHeight + 16),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    crossAxisAlignment: row.bot != null || row.group != null
                        ? CrossAxisAlignment.center
                        : CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              row.group?.name ??
                                  row.bot?.title ??
                                  row.chat!.title,
                              style: TextStyle(
                                fontSize: 16,
                                height: 1.25,
                                letterSpacing: -.192,
                                fontWeight: row.unread
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                            if (row.group != null) ...[
                              const SizedBox(height: 3),
                              Text(
                                'Agent group',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.2,
                                  color: t.muted,
                                ),
                              ),
                            ],
                            if (row.bot == null && row.group == null) ...[
                              const SizedBox(height: 6),
                              _chatMetadataRow(context, row.chat!, t),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (row.bot != null)
                        BorrowedBotAvatar(
                          bot: row.bot!,
                          name: row.bot!.title,
                          size: 46,
                        )
                      else if (row.group != null)
                        BotGroupIdentity(
                          group: row.group!,
                          bots: bots,
                          size: 46,
                        )
                      else
                        _profileMarker(
                          context,
                          row.chat!.key.workspace.profileName,
                        ),
                      if (onArchive != null) _archiveAction(context, t),
                    ],
                  ),
                ),
                if (row.messagePreview.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: SizedBox(
                      height: textScaler.scale(13) * 1.45 * 2,
                      child: Text(
                        row.messagePreview,
                        key: ValueKey('recent-message-${row.identity}'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: t.muted,
                        ),
                      ),
                    ),
                  ),
                Container(
                  constraints: const BoxConstraints(minHeight: 26),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: band,
                    border: Border(
                      top: BorderSide(color: border.withValues(alpha: .5)),
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final boundedRight = ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth,
                        ),
                        child: right,
                      );
                      return large && row.unread && active
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                status,
                                const SizedBox(height: 4),
                                boundedRight,
                              ],
                            )
                          : Row(
                              children: [
                                if (active)
                                  Expanded(child: status)
                                else if (!row.unread)
                                  Expanded(
                                    child: Text(
                                      'Read',
                                      style: TextStyle(
                                        fontSize: 13,
                                        height: 1.3,
                                        color: t.muted,
                                      ),
                                    ),
                                  )
                                else
                                  const Spacer(),
                                boundedRight,
                              ],
                            );
                    },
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
