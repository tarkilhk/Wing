import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../models/composer_citation.dart';
import '../models/reading_snapshot_message.dart';
import '../services/composer_attachment_picker.dart';
import '../theme/wing_theme.dart';
import 'adaptive_conversation_composer.dart';
import 'composer_citation_strip.dart';
import 'composer_scrub.dart';
import 'conversation_reading_scope.dart';
import 'adaptive_workspace_shell.dart' show isHardwareSendShortcut;
import 'selection_viewport.dart';

part 'composer_attachment_menu.dart';

enum ComposerAttachmentSource {
  photoLibrary('Photo library', Icons.photo_library_outlined),
  camera('Camera', Icons.camera_alt_outlined),
  files('Files', Icons.folder_open_outlined);

  const ComposerAttachmentSource(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef ComposerAttachmentRequest = ({
  ComposerAttachmentSource source,
  List<PickedComposerAttachment> recent,
});

extension ComposerAttachmentSelection on ComposerAttachmentRequest {
  Future<List<PickedComposerAttachment>> pick({required int maxItems}) async {
    if (recent.isNotEmpty) return recent;
    return switch (source) {
      ComposerAttachmentSource.photoLibrary =>
        ComposerAttachmentPicker.pickPhotoLibrary(maxItems: maxItems),
      ComposerAttachmentSource.files => ComposerAttachmentPicker.pickFiles(),
      ComposerAttachmentSource.camera => throw StateError(
        'Camera requires a draft destination.',
      ),
    };
  }
}

typedef ComposerAttachCallback =
    Future<void> Function(ComposerAttachmentRequest request);

/// Shared composer surface and responsive controls; callers supply capabilities.
class ConversationComposer extends StatelessWidget {
  const ConversationComposer({
    super.key,
    required this.field,
    required this.focusNode,
    required this.primaryAction,
    this.controls = const [],
    this.beforeField = const [],
    this.replyingTo,
    this.onClearReply,
    this.citations = const [],
    this.onRemoveCitation,
    this.onUpdateCitationNote,
    this.dock,
    this.editing = false,
    this.onAttach,
    this.attachmentOwner,
    this.remainingAttachments,
    this.canCapturePhoto = false,
  });

  final Widget field, primaryAction;
  final List<Widget> controls;
  final FocusNode focusNode;
  final List<Widget> beforeField;
  final MessageReplyQuote? replyingTo;
  final VoidCallback? onClearReply;
  final List<ComposerCitation> citations;
  final ValueChanged<String>? onRemoveCitation;
  final void Function(String id, String? note)? onUpdateCitationNote;
  final Widget? dock;
  final bool editing;
  final ComposerAttachCallback? onAttach;
  final Object? attachmentOwner;
  final int? remainingAttachments;
  final bool canCapturePhoto;

  @override
  Widget build(BuildContext context) {
    final keyboard = ConversationReadingScope.compactKeyboard(context);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, keyboard ? 0 : 8, 16, keyboard ? 0 : 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?dock,
          DecoratedBox(
            key: const ValueKey('conversation-composer'),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: dock == null
                  ? WingRadius.card
                  : const BorderRadius.vertical(bottom: Radius.circular(8)),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: EdgeInsets.all(keyboard ? 4 : 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (replyingTo case final reply?)
                    _ComposerReplyBar(reply: reply, onClear: onClearReply),
                  if (citations.isNotEmpty)
                    ComposerCitationStrip(
                      citations: citations,
                      onRemove: onRemoveCitation,
                      onUpdateNote: onUpdateCitationNote,
                    ),
                  ...beforeField,
                  AdaptiveConversationComposer(
                    field: field,
                    controls: [
                      if (!editing)
                        _AttachmentMenu(
                          key: ValueKey(attachmentOwner),
                          composer: context,
                          remaining: remainingAttachments,
                          canCapture: canCapturePhoto,
                          onAttach: onAttach,
                        ),
                      ...controls,
                    ],
                    primaryAction: primaryAction,
                    focusNode: focusNode,
                    editing: editing,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Native editing and field geometry shared by every writable conversation.
class ConversationComposerField extends StatelessWidget {
  const ConversationComposerField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    this.fieldKey,
    this.enabled = true,
    this.readOnly = false,
    this.microphone,
    this.onChanged,
    this.onHardwareSend,
    this.contentInsertionConfiguration,
    this.contextMenuBuilder,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final Key? fieldKey;
  final String hintText;
  final bool enabled, readOnly;
  final Widget? microphone;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onHardwareSend;
  final ContentInsertionConfiguration? contentInsertionConfiguration;
  final EditableTextContextMenuBuilder? contextMenuBuilder;

  @override
  Widget build(BuildContext context) {
    final textField = viewportSelection(
      TextField(
        key: fieldKey,
        controller: controller,
        focusNode: focusNode,
        enabled: enabled,
        readOnly: readOnly,
        minLines: 1,
        maxLines: ConversationReadingScope.compact(context)
            ? 1
            : ConversationReadingScope.keyboardOpen(context) &&
                  MediaQuery.textScalerOf(context).scale(16) >= 24
            ? 2
            : 5,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        selectionWidthStyle: .tight,
        onChanged: onChanged,
        contentInsertionConfiguration: contentInsertionConfiguration,
        contextMenuBuilder:
            contextMenuBuilder ??
            (context, editableText) =>
                AdaptiveTextSelectionToolbar.editableText(
                  editableTextState: editableText,
                ),
        decoration: InputDecoration(
          suffixIcon: microphone,
          isDense: true,
          hintMaxLines: 1,
          hintText: hintText,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: ConversationReadingScope.compactKeyboard(context)
                ? 4
                : 12,
          ),
        ),
      ),
    );
    if (onHardwareSend == null) return textField;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (isHardwareSendShortcut(event)) {
          onHardwareSend!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: textField,
    );
  }
}

class _ComposerReplyBar extends StatelessWidget {
  const _ComposerReplyBar({required this.reply, this.onClear});

  final MessageReplyQuote reply;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final author = reply.isUser ? 'You' : 'Hermes';
    return Padding(
      key: const ValueKey('composer-reply-bar'),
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
                        'Replying to $author',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        reply.excerpt,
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
                    key: const ValueKey('composer-reply-cancel'),
                    tooltip: 'Cancel reply',
                    onPressed: onClear,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(40, 40),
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
