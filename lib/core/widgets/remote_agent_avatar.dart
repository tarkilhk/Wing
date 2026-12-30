import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/remote_agent.dart';
import '../theme/oklch_color.dart';
import '../theme/profile_colors.dart';
import '../theme/wing_theme.dart';

/// Shared Remote Agent identity avatar with a persistent bottom-right circular
/// external/remote badge so Remote agents stay visually unmistakable from
/// Local bots at every size (30 dp, 34 dp framed, 38 dp list, 56 dp detail).
class RemoteAgentAvatar extends StatelessWidget {
  const RemoteAgentAvatar({
    super.key,
    required this.name,
    this.appearance,
    this.color,
    this.shape,
    this.imageBytes,
    this.size = 38,
    this.badgeSurfaceColor,
    this.semanticsLabel,
  });

  final String name;
  final RemoteAgentAppearance? appearance;
  final String? color;
  final String? shape;
  final Uint8List? imageBytes;
  final double size;
  final Color? badgeSurfaceColor;
  final String? semanticsLabel;

  static const Map<String, Color> _namedColors = {
    'teal': Color(0xFF148588),
    'cyan': Color(0xFF0E8AA8),
    'blue': Color(0xFF2B6CB0),
    'indigo': Color(0xFF4F46E5),
    'violet': Color(0xFF7C3AED),
    'purple': Color(0xFF7C3AED),
    'emerald': Color(0xFF15803D),
    'green': Color(0xFF15803D),
    'amber': Color(0xFFD97706),
    'yellow': Color(0xFFD97706),
    'orange': Color(0xFFEA580C),
    'coral': Color(0xFFDC2626),
    'rose': Color(0xFFE11D48),
    'red': Color(0xFFDC2626),
    'slate': Color(0xFF475569),
    'gray': Color(0xFF475569),
  };

  /// Resolves a configured named/hex/HSL color or deterministic name color.
  static Color resolveColor(String? color, String name) {
    final trimmed = color?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      final named = _namedColors[trimmed.toLowerCase()];
      if (named != null) return named;
      final parsed = _parseCssColor(trimmed);
      if (parsed != null) return parsed;
    }
    return desktopProfileColor(name) ?? const Color(0xFF8B5CF6);
  }

  static Color? _parseCssColor(String text) {
    if (RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(text)) {
      return Color(0xFF000000 | int.parse(text.substring(1), radix: 16));
    }
    final hsl = RegExp(
      r'^hsl\(\s*([\d.]+)[,\s]+([\d.]+)%[,\s]+([\d.]+)%\s*\)$',
    ).firstMatch(text);
    if (hsl != null) {
      final h = double.parse(hsl[1]!);
      final s = double.parse(hsl[2]!) / 100;
      final l = double.parse(hsl[3]!) / 100;
      if (h <= 360 && s <= 1 && l <= 1) {
        return HSLColor.fromAHSL(1, h, s, l).toColor();
      }
    }
    return null;
  }

  /// Extracts crisp 1–2 character uppercase initials from an agent identifier.
  static String initialsFor(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '';
    final parts = trimmed
        .split(RegExp(r'[-_.\s]+'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) return 'RA';
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    final single = parts.first;
    return single.length >= 2
        ? single.substring(0, 2).toUpperCase()
        : single.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final dark = theme.brightness == Brightness.dark;
    final effectiveColor = color ?? appearance?.color;
    final effectiveShape = (shape ?? appearance?.shape ?? '').trim().toLowerCase();
    final accent = resolveColor(effectiveColor, name);
    final radius = effectiveShape == 'circle'
        ? BorderRadius.circular(size / 2)
        : BorderRadius.circular((size * 0.22).clamp(6.0, 12.0));
    final badgeSize = (size * 0.42).clamp(14.0, 22.0);
    final badgeIconSize = (badgeSize * 0.64).clamp(9.0, 14.0);
    final badgeSurface = badgeSurfaceColor ?? tokens.surface;
    final badgeAccent = readableForeground(
      accent,
      [badgeSurface],
      theme.brightness,
      minimum: 3.0,
    );

    final tile = _buildTile(
      context,
      tokens: tokens,
      dark: dark,
      accent: accent,
      radius: radius,
    );

    final label = semanticsLabel ??
        (name.trim().isEmpty
            ? 'Remote agent'
            : '${name.trim()}, Remote agent');

    return Semantics(
      label: label,
      image: true,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: tile),
            PositionedDirectional(
              end: -2,
              bottom: -2,
              child: Container(
                key: const ValueKey('remote-agent-avatar-badge'),
                width: badgeSize,
                height: badgeSize,
                decoration: BoxDecoration(
                  color: badgeSurface,
                  shape: BoxShape.circle,
                  border: Border.all(color: badgeAccent, width: 1.4),
                  boxShadow: [
                    BoxShadow(color: badgeSurface, spreadRadius: 1.2),
                  ],
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.public,
                  size: badgeIconSize,
                  color: badgeAccent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTile(
    BuildContext context, {
    required WingTokens tokens,
    required bool dark,
    required Color accent,
    required BorderRadius radius,
  }) {
    final fallback = _buildInitialsTile(
      tokens: tokens,
      dark: dark,
      accent: accent,
      radius: radius,
    );
    final bytes = imageBytes;
    if (bytes == null || bytes.isEmpty) {
      return fallback;
    }
    return ClipRRect(
      borderRadius: radius,
      child: Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }

  Widget _buildInitialsTile({
    required WingTokens tokens,
    required bool dark,
    required Color accent,
    required BorderRadius radius,
  }) {
    final fill = Color.lerp(tokens.raised, accent, dark ? 0.28 : 0.16)!;
    final border = Color.lerp(tokens.border, accent, dark ? 0.55 : 0.45)!;
    final foreground = readableForeground(
      accent,
      [fill],
      tokens.brightness,
      minimum: 4.5,
    );
    final initials = initialsFor(name);
    final fontSize = (size * 0.36).clamp(11.0, 20.0);

    return Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        border: Border.all(color: border),
      ),
      alignment: Alignment.center,
      child: initials.isEmpty
          ? Icon(
              Icons.public,
              size: (size * 0.50).clamp(14.0, 28.0),
              color: foreground,
            )
          : Text(
              initials,
              maxLines: 1,
              softWrap: false,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontFamily: WingTypography.sans,
                fontSize: fontSize,
                height: 1,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: foreground,
              ),
            ),
    );
  }
}
