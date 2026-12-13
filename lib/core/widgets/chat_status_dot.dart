import 'package:wing/core/models/chat_list_status.dart';
import 'package:flutter/material.dart';
import '../theme/wing_theme.dart';
import 'session_origin_cues.dart';

class ChatStatusDot extends StatelessWidget {
  const ChatStatusDot(
    this.status, {
    super.key,
    this.detail,
    this.source,
    this.clientName,
  });
  final ChatListStatus status;
  final String? detail;
  final String? source;
  final String? clientName;
  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final color = switch (status) {
      ChatListStatus.needsInput => tokens.warning,
      ChatListStatus.working => tokens.accent,
      ChatListStatus.unread => tokens.success,
      ChatListStatus.draft || ChatListStatus.idle => tokens.muted,
    };
    final hollow = status == ChatListStatus.draft;
    final label = detail == null ? status.label : '${status.label} · $detail';
    if (SessionSourceCue.isVisible(source, clientName: clientName)) {
      final showStatusPip = status != ChatListStatus.idle;
      return Semantics(
        label: label,
        child: SizedBox(
          width: 20,
          height: 20,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              SessionSourceCue(
                source: source,
                clientName: clientName,
                size: 16,
                color: showStatusPip ? color : tokens.muted,
              ),
              if (showStatusPip)
                PositionedDirectional(
                  end: 0,
                  top: 0,
                  child: ExcludeSemantics(
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: hollow ? tokens.surface : color,
                        border: Border.all(
                          color: hollow ? color : tokens.surface,
                          width: hollow ? 1.5 : 1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    final size = status == ChatListStatus.idle ? 5.0 : 7.0;
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        child: SizedBox(
          width: 18,
          height: 18,
          child: Center(
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: hollow ? Colors.transparent : color,
                border: hollow ? Border.all(color: color, width: 1.5) : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
