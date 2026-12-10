import 'package:flutter/material.dart';

import '../theme/wing_icons.dart';
import '../theme/wing_theme.dart';

/// Muted, icon-only cue for a server-confirmed session origin (`source`).
///
/// Renders nothing when [source] is null or blank so the UI never fabricates an
/// origin. Unknown non-empty sources fall back to a neutral device icon with
/// the exact trimmed source label in the tooltip and accessibility label.
class SessionSourceCue extends StatelessWidget {
  const SessionSourceCue({
    super.key,
    required this.source,
    this.color,
    this.size = 14,
  });

  final String? source;
  final Color? color;
  final double size;

  static bool isVisible(String? source) =>
      source != null && source.trim().isNotEmpty;

  static ({IconData icon, String label})? describe(String? source) {
    final trimmed = source?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return switch (trimmed.toLowerCase()) {
      'mobile' || 'wing' => (
        icon: Icons.smartphone_outlined,
        label: 'Source: Mobile',
      ),
      'gui' || 'desktop' => (
        icon: Icons.desktop_windows_outlined,
        label: 'Source: Desktop',
      ),
      'web' || 'dashboard' => (
        icon: Icons.language_outlined,
        label: 'Source: Web',
      ),
      'cli' => (icon: Icons.terminal_outlined, label: 'Source: CLI'),
      'local' => (icon: Icons.computer_outlined, label: 'Source: Local'),
      'api' || 'acp' => (icon: Icons.api_outlined, label: 'Source: API'),
      'telegram' => (icon: Icons.send_outlined, label: 'Source: Telegram'),
      'discord' => (icon: Icons.forum_outlined, label: 'Source: Discord'),
      'slack' => (icon: Icons.tag_outlined, label: 'Source: Slack'),
      'whatsapp' => (icon: Icons.chat_outlined, label: 'Source: WhatsApp'),
      'signal' => (icon: Icons.chat_outlined, label: 'Source: Signal'),
      'imessage' => (icon: Icons.chat_outlined, label: 'Source: iMessage'),
      'sms' => (icon: Icons.chat_outlined, label: 'Source: SMS'),
      'email' => (icon: Icons.mail_outline, label: 'Source: Email'),
      'matrix' => (icon: Icons.hub_outlined, label: 'Source: Matrix'),
      'homeassistant' => (
        icon: Icons.home_outlined,
        label: 'Source: Home Assistant',
      ),
      'cron' || 'cron_output' => (
        icon: Icons.event_repeat_outlined,
        label: 'Source: Scheduled',
      ),
      'subagent' => (
        icon: Icons.account_tree_outlined,
        label: 'Source: Subagent',
      ),
      'tool' || 'oneshot' => (icon: Icons.build_outlined, label: 'Source: Tool'),
      'bot_room' => (icon: Icons.groups_outlined, label: 'Source: Bot room'),
      _ => (icon: Icons.devices_other_outlined, label: 'Source: $trimmed'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final described = describe(source);
    if (described == null) return const SizedBox.shrink();
    final resolvedColor = color ?? WingTokens.of(context).muted;
    return Tooltip(
      message: described.label,
      excludeFromSemantics: true,
      child: Semantics(
        label: described.label,
        child: ExcludeSemantics(
          child: Icon(described.icon, size: size, color: resolvedColor),
        ),
      ),
    );
  }
}

/// Muted, icon-only cue for a server-confirmed forked chat (`parentSessionId`).
///
/// Renders nothing when [parentSessionId] is null or blank.
class SessionForkCue extends StatelessWidget {
  const SessionForkCue({
    super.key,
    required this.parentSessionId,
    this.color,
    this.size = 14,
  });

  static const tooltipLabel = 'Has parent chat';

  final String? parentSessionId;
  final Color? color;
  final double size;

  static bool isVisible(String? parentSessionId) =>
      parentSessionId != null && parentSessionId.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    if (!isVisible(parentSessionId)) return const SizedBox.shrink();
    final resolvedColor = color ?? WingTokens.of(context).muted;
    return Tooltip(
      message: tooltipLabel,
      excludeFromSemantics: true,
      child: Semantics(
        label: tooltipLabel,
        child: ExcludeSemantics(
          child: Icon(WingIcons.fork, size: size, color: resolvedColor),
        ),
      ),
    );
  }
}
