import 'package:wing/core/theme/wing_theme.dart';
import 'package:flutter/material.dart';

/// The shared floating Studio transcript navigation control in every chat.
///
/// Ordinary scroll-back renders a compact icon-only 8 dp Studio chip. When the
/// user is scrolled away from a pending approval, question, or sensitive input
/// request, [attention] elevates it with an amber hairline border, live status
/// dot, and prompt-specific status text alongside the downward arrow.
class TranscriptLatestButton extends StatelessWidget {
  const TranscriptLatestButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.attention = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final dark = tokens.brightness == Brightness.dark;
    final background = tokens.raised.withValues(alpha: dark ? .96 : .98);
    final borderColor = attention
        ? tokens.warning.withValues(alpha: dark ? .58 : .65)
        : tokens.border;
    final shadowColor = Colors.black.withValues(alpha: dark ? .45 : .14);
    final foreground = attention
        ? (dark ? const Color(0xFFF8E8B5) : tokens.onSurface)
        : tokens.onSurface;
    final iconColor = attention ? tokens.warning : tokens.onSurface;

    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: StudioButtonPress(
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: background,
            foregroundColor: foreground,
            surfaceTintColor: Colors.transparent,
            elevation: dark ? 6 : 3,
            shadowColor: shadowColor,
            side: BorderSide(color: borderColor),
            shape: const RoundedRectangleBorder(borderRadius: WingRadius.card),
            minimumSize: const Size(48, 36),
            tapTargetSize: MaterialTapTargetSize.padded,
            padding: attention
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 7)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          child: attention
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tokens.warning,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: foreground,
                              fontWeight: FontWeight.w500,
                            ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(icon, size: 15, color: iconColor),
                  ],
                )
              : Icon(
                  icon,
                  size: 18,
                  color: iconColor,
                  semanticLabel: label,
                ),
        ),
      ),
    );
  }
}

/// One motion contract for either transcript direction.
Future<void> scrollToTranscriptLatest(
  BuildContext context,
  ScrollController controller, {
  required double offset,
}) async {
  if (!controller.hasClients) return;
  if (MediaQuery.disableAnimationsOf(context)) {
    controller.jumpTo(offset);
  } else {
    await controller.animateTo(
      offset,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }
}
