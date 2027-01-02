import 'conversation_reading_scope.dart';
import 'conversation_page.dart';
import 'package:flutter/material.dart';

import '../models/bots.dart';
import '../models/transcript_message.dart';
import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import '../theme/bot_bubble_colors.dart';
import 'bot_avatar.dart';
import 'bot_group_identity.dart';
import 'bot_mention_scope.dart';
import 'profile_message.dart';
import 'user_message_attachment.dart';
import '../models/chat_output.dart';
import 'wing_app_bar.dart';
import 'profile_tool_activity.dart';
import 'compact_activity_row.dart';
import 'activity_time.dart';
import 'profile_tool_call.dart';
import '../presentation/tool_call_presentation.dart';

/// One discussion frame for live chats and passive Recents preparation.
/// Callers supply content and action authority; this widget owns only paint.
class BotGroupConversation extends StatelessWidget {
  const BotGroupConversation({
    super.key,
    required this.group,
    required this.appearances,
    required this.instanceHeader,
    required this.transcript,
    required this.composer,
    required this.actions,
    this.scaffoldKey,
    this.drawer,
    this.onOpenMenu,
    this.onBack,
    this.interceptSystemBack = false,
    this.beforeComposer = const [],
    this.suggestions,
    this.composerController,
    this.membersAnchor,
    this.onMembers,
    this.onEdit,
    this.showMembers = true,
  });
  final BotGroup group;
  final Iterable<BotRecord> appearances;
  final Widget instanceHeader;
  final Widget transcript, composer;
  final List<Widget> actions, beforeComposer;
  final Widget? suggestions;
  final TextEditingController? composerController;
  final GlobalKey<ScaffoldState>? scaffoldKey;
  final Widget? drawer;
  final GlobalKey? membersAnchor;
  final VoidCallback? onMembers, onEdit, onOpenMenu, onBack;
  final bool interceptSystemBack;
  final bool showMembers;

  @override
  Widget build(BuildContext context) =>
      ConversationReadingScope(key: ValueKey(group.key), builder: _build);

  Widget _build(BuildContext context) {
    final reading = ConversationReadingScope.maybeOf(context)!;
    final landscape = ConversationReadingScope.compact(context);
    final desktopShell = WingWindowLayout.of(context).isTwoPane;
    final hideContext = reading.active && !landscape;
    final bots = BotGroupAppearance.forGroup(group, appearances).byHandle;
    final palette = botBubblePalette({
      for (final member in group.members)
        member.handle: BotAvatar.resolveColor(
          bots[member.handle]?.color ?? '',
          bots[member.handle]?.title ?? member.name,
        ),
    }, Theme.of(context));
    final page = ConversationPage(
      scaffoldKey: scaffoldKey,
      drawer: desktopShell ? null : drawer,
      header: WingAppBar(
        context: context,
        inlineContext: landscape || reading.active || desktopShell,
        automaticallyImplyLeading: !desktopShell,
        leading: desktopShell
            ? null
            : onOpenMenu != null || onBack == null
            ? StudioButtonPress(
                child: IconButton(
                  icon: const Icon(Icons.menu),
                  tooltip: 'Open navigation menu',
                  onPressed: onOpenMenu,
                ),
              )
            : StudioButtonPress(
                child: BackButton(
                  onPressed: reading.active ? reading.exit : onBack,
                ),
              ),
        title: Builder(
          builder: (context) {
            final title = WingConversationTitle(
              title: group.name,
              avatar: BotGroupIdentity(
                group: group,
                bots: appearances,
                size: 32,
              ),
            );
            return onEdit == null
                ? title
                : Tooltip(
                    message: 'Edit group',
                    child: Semantics(
                      button: true,
                      child: StudioButtonPress(
                        child: InkWell(
                          onTap: onEdit,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: title,
                          ),
                        ),
                      ),
                    ),
                  );
          },
        ),
        actions: actions,
        contextRow: hideContext ? null : instanceHeader,
        contextActions: [
          if (showMembers && !hideContext)
            SizedBox(
              key: membersAnchor,
              child: StudioButtonPress(
                child: IconButton(
                  key: const ValueKey('group-members-entry'),
                  tooltip: 'Show group members · ${group.members.length} agents',
                  onPressed: onMembers,
                  icon: const Icon(Icons.group_outlined, size: 18),
                ),
              ),
            ),
        ],
      ),
      body: BotConversationScope(
        bot: null,
        name: null,
        child: _GroupBubblePalette(
          colors: palette,
          child: ConversationLayout(
            needsInput: false,
            transcript: transcript,
            footerBuilder: (context, constraints) => ConversationFooter(
              constraints: constraints,
              controller: composerController,
              suggestions: suggestions,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [...beforeComposer, composer],
              ),
            ),
          ),
        ),
      ),
    );
    if (!interceptSystemBack) return page;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (reading.active) {
            reading.exit();
          } else if (scaffoldKey?.currentState?.isDrawerOpen == true) {
            scaffoldKey!.currentState!.closeDrawer();
          } else {
            onBack?.call();
          }
        }
      },
      child: page,
    );
  }
}

class _GroupBubblePalette extends InheritedWidget {
  const _GroupBubblePalette({required this.colors, required super.child});
  final Map<String, BotBubbleColors> colors;
  static BotBubbleColors? forMessage(BuildContext context, String? handle) =>
      context
          .dependOnInheritedWidgetOfExactType<_GroupBubblePalette>()
          ?.colors[handle];
  @override
  bool updateShouldNotify(_GroupBubblePalette oldWidget) =>
      colors != oldWidget.colors;
}

/// Shared discussion message, including the room's resolved mention styling.
class BotGroupMessage extends StatelessWidget {
  const BotGroupMessage({
    super.key,
    required this.group,
    required this.message,
    required this.appearance,
    required this.senderAvatarVisible,
    this.loadImages = true,
    this.onSenderTap,
    this.onReply,
    this.loadAttachmentImage,
    this.videoThumbnailScope,
    this.onDownloadAttachment,
  });
  final UserAttachmentImageLoader? loadAttachmentImage;
  final Object? videoThumbnailScope;
  final Future<bool> Function(ChatOutput)? onDownloadAttachment;
  final BotGroup group;
  final TranscriptMessage message;
  final BotRecord? appearance;
  final bool senderAvatarVisible;
  final bool loadImages;
  final void Function(BuildContext anchor)? onSenderTap;
  final VoidCallback? onReply;

  @override
  Widget build(BuildContext context) => BotMentionScope(
    names: {for (final member in group.members) member.handle: member.name},
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProfileMessage(
          message: message,
          senderAppearance: appearance,
          senderAvatarVisible: senderAvatarVisible,
          botBubbleColors: message.sender == null
              ? null
              : _GroupBubblePalette.forMessage(context, message.senderHandle),
          onSenderTap: onSenderTap,
          onReply: onReply,
          loadImages: loadImages,
          loadAttachmentImage: loadAttachmentImage,
          videoThumbnailScope: videoThumbnailScope,
          onDownloadRemoteFile: onDownloadAttachment,
        ),
        if (message.groupTools.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
            child: ProfileActivitySection(
              key: ValueKey(('group-tool-receipts', message.id)),
              label:
                  'Activity · ${message.groupTools.length} ${message.groupTools.length == 1 ? 'tool' : 'tools'}',
              detailsBuilder: (context) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final tool in message.groupTools)
                    CompactActivityRow(
                      icon: Icon(ProfileToolCall.iconFor(tool.name)),
                      title: Text(
                        ToolCallPresentation.titleFor(
                          tool.name,
                          completed: true,
                        ),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          height: 1.3,
                        ),
                      ),
                      lines: tool.error
                          ? [
                              Text(
                                'Failed',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ]
                          : const [],
                      time: ActivityTime(durationSeconds: tool.durationSeconds),
                    ),
                  if (message.groupToolsOmitted > 0)
                    Text(
                      '${message.groupToolsOmitted} more tool calls were not included',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
