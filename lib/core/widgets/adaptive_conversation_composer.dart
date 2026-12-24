import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/reading_snapshot_message.dart';
import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import 'conversation_reading_scope.dart';

/// Comfortable desktop reading column width, clamped to the window layout's
/// maximum reading width.
const double _kDesktopReadingWidth = 760;

/// Owns the control row, so a single control keeps the same leading position as
/// several controls. Reflows without owning editing or action admission; the
/// field stays mounted in the same slot in both modes.
class AdaptiveConversationComposer extends StatefulWidget {
  const AdaptiveConversationComposer({
    super.key,
    required this.field,
    required this.controls,
    required this.primaryAction,
    required this.focusNode,
    this.editing = false,
    this.replyingTo,
    this.onClearReply,
  });

  final Widget field, primaryAction;
  final List<Widget> controls;
  final FocusNode focusNode;
  final bool editing;
  final MessageReplyQuote? replyingTo;
  final VoidCallback? onClearReply;

  @override
  State<AdaptiveConversationComposer> createState() => _ComposerState();
}

class _ComposerState extends State<AdaptiveConversationComposer> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.focusNode,
    builder: (context, _) {
      final compact = ConversationReadingScope.compact(context);
      final keyboard = ConversationReadingScope.compactKeyboard(context);
      final showControls =
          !compact ||
          widget.editing ||
          !keyboard && (_expanded || widget.focusNode.hasFocus);
      final layout = WingWindowLayout.of(context);
      final maxWidth = layout.isTwoPane
          ? math.min(_kDesktopReadingWidth, layout.maxReadingWidth)
          : double.infinity;
      return Center(
        widthFactor: 1.0,
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.replyingTo case final reply?)
                _AdaptiveReplyBar(reply: reply, onClear: widget.onClearReply),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(child: widget.field),
                  if (!showControls) widget.primaryAction,
                  if (compact)
                    StudioButtonPress(
                      child: IconButton(
                        tooltip: showControls
                            ? 'Collapse composer controls'
                            : 'Expand composer controls',
                        icon: Icon(
                          showControls ? Icons.expand_more : Icons.expand_less,
                        ),
                        onPressed: () {
                          if (showControls || keyboard) {
                            widget.focusNode.unfocus();
                          }
                          setState(() => _expanded = !showControls);
                        },
                      ),
                    ),
                ],
              ),
              if (showControls)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: widget.controls,
                      ),
                    ),
                    if (!widget.editing) ...[
                      const SizedBox(width: 8),
                      widget.primaryAction,
                    ],
                  ],
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _AdaptiveReplyBar extends StatelessWidget {
  const _AdaptiveReplyBar({required this.reply, this.onClear});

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
