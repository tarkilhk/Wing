import 'package:flutter/material.dart';

import '../models/chat_list_view.dart';
import '../theme/wing_icons.dart';
import '../theme/wing_theme.dart';
import 'studio_loading.dart';

/// Muted, icon-only cue for a server-confirmed session origin (`source`) and
/// optional server-confirmed client name (`client.name`).
///
/// Renders nothing when the effective origin is null or blank so the UI never
/// fabricates an origin. Unknown non-empty sources fall back to a neutral
/// device icon with the exact trimmed source label in the tooltip and
/// accessibility label.
class SessionSourceCue extends StatelessWidget {
  const SessionSourceCue({
    super.key,
    required this.source,
    this.clientName,
    this.color,
    this.size = 14,
  });

  final String? source;
  final String? clientName;
  final Color? color;
  final double size;

  static String? effectiveSource(String? source, {String? clientName}) =>
      effectiveSessionOrigin(source, clientName: clientName);

  static bool isVisible(String? source, {String? clientName}) {
    final resolved = effectiveSource(source, clientName: clientName);
    return resolved != null && resolved.trim().isNotEmpty;
  }

  static ({IconData? icon, String label, bool isWingMark})? describe(
    String? source, {
    String? clientName,
  }) {
    final trimmed = effectiveSource(source, clientName: clientName)?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return switch (trimmed.toLowerCase()) {
      'wing' => (icon: null, label: 'Source: Wing', isWingMark: true),
      'mobile' => (
        icon: Icons.smartphone_outlined,
        label: 'Source: Mobile',
        isWingMark: false,
      ),
      'gui' || 'desktop' => (
        icon: Icons.desktop_windows_outlined,
        label: 'Source: Desktop',
        isWingMark: false,
      ),
      'web' || 'dashboard' => (
        icon: Icons.language_outlined,
        label: 'Source: Web',
        isWingMark: false,
      ),
      'cli' => (
        icon: Icons.terminal_outlined,
        label: 'Source: CLI',
        isWingMark: false,
      ),
      'local' => (
        icon: Icons.computer_outlined,
        label: 'Source: Local',
        isWingMark: false,
      ),
      'api' || 'acp' => (
        icon: Icons.api_outlined,
        label: 'Source: API',
        isWingMark: false,
      ),
      'telegram' => (
        icon: Icons.send_outlined,
        label: 'Source: Telegram',
        isWingMark: false,
      ),
      'discord' => (
        icon: Icons.forum_outlined,
        label: 'Source: Discord',
        isWingMark: false,
      ),
      'slack' => (
        icon: Icons.tag_outlined,
        label: 'Source: Slack',
        isWingMark: false,
      ),
      'whatsapp' => (
        icon: Icons.chat_outlined,
        label: 'Source: WhatsApp',
        isWingMark: false,
      ),
      'signal' => (
        icon: Icons.chat_outlined,
        label: 'Source: Signal',
        isWingMark: false,
      ),
      'imessage' => (
        icon: Icons.chat_outlined,
        label: 'Source: iMessage',
        isWingMark: false,
      ),
      'sms' => (
        icon: Icons.chat_outlined,
        label: 'Source: SMS',
        isWingMark: false,
      ),
      'email' => (
        icon: Icons.mail_outline,
        label: 'Source: Email',
        isWingMark: false,
      ),
      'matrix' => (
        icon: Icons.hub_outlined,
        label: 'Source: Matrix',
        isWingMark: false,
      ),
      'homeassistant' => (
        icon: Icons.home_outlined,
        label: 'Source: Home Assistant',
        isWingMark: false,
      ),
      'cron' || 'cron_output' => (
        icon: Icons.event_repeat_outlined,
        label: 'Source: Scheduled',
        isWingMark: false,
      ),
      'subagent' => (
        icon: Icons.account_tree_outlined,
        label: 'Source: Subagent',
        isWingMark: false,
      ),
      'tool' || 'oneshot' => (
        icon: Icons.build_outlined,
        label: 'Source: Tool',
        isWingMark: false,
      ),
      'bot_room' => (
        icon: Icons.groups_outlined,
        label: 'Source: Bot room',
        isWingMark: false,
      ),
      _ => (
        icon: Icons.devices_other_outlined,
        label: 'Source: $trimmed',
        isWingMark: false,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final described = describe(source, clientName: clientName);
    if (described == null) return const SizedBox.shrink();
    final resolvedColor = color ?? WingTokens.of(context).muted;
    return Tooltip(
      message: described.label,
      excludeFromSemantics: true,
      child: Semantics(
        label: described.label,
        child: ExcludeSemantics(
          child: described.isWingMark
              ? WingMarkIcon(size: size, color: resolvedColor)
              : Icon(described.icon, size: size, color: resolvedColor),
        ),
      ),
    );
  }
}

/// Muted, icon-only cue for a server-confirmed forked chat (`parentSessionId`)
/// and optional saved branch point (`forkAfterRowId`).
///
/// Renders nothing when [parentSessionId] is null or blank.
class SessionForkCue extends StatelessWidget {
  const SessionForkCue({
    super.key,
    required this.parentSessionId,
    this.forkAfterRowId,
    this.onTap,
    this.color,
    this.size = 14,
  });

  static const tooltipLabel = 'Has parent chat';

  final String? parentSessionId;
  final int? forkAfterRowId;
  final void Function(String parentSessionId, int? forkAfterRowId)? onTap;
  final Color? color;
  final double size;

  static bool isVisible(String? parentSessionId) =>
      parentSessionId != null && parentSessionId.trim().isNotEmpty;

  static int? parseForkAfterRowId(Object? raw) =>
      raw is int && raw > 0 ? raw : null;

  int? get effectiveForkAfterRowId => parseForkAfterRowId(forkAfterRowId);

  @override
  Widget build(BuildContext context) {
    if (!isVisible(parentSessionId)) return const SizedBox.shrink();
    final resolvedParent = parentSessionId!.trim();
    final rowId = effectiveForkAfterRowId;
    final resolvedColor = color ?? WingTokens.of(context).muted;
    final icon = Icon(WingIcons.fork, size: size, color: resolvedColor);
    if (onTap == null) {
      return Tooltip(
        message: tooltipLabel,
        excludeFromSemantics: true,
        child: Semantics(
          label: tooltipLabel,
          child: ExcludeSemantics(child: icon),
        ),
      );
    }
    final actionLabel = rowId != null
        ? 'Open parent chat at branch point'
        : 'Open parent chat';
    return Tooltip(
      message: actionLabel,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: actionLabel,
        child: ExcludeSemantics(
          child: StudioButtonPress(
            child: InkWell(
              borderRadius: WingRadius.control,
              onTap: () => onTap!(resolvedParent, rowId),
              child: Padding(padding: const EdgeInsets.all(4), child: icon),
            ),
          ),
        ),
      ),
    );
  }
}
