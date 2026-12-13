import 'package:flutter/material.dart';

import '../models/profile_colors.dart';
import 'wing_theme.dart';

/// Desktop's name-derived profile hue (unsigned 32-bit UTF-16 hash).
/// Verified against Hermes 7c6f21a5e12ba9b1c674ec9b410fa6b8c45de4f8.
Color? desktopProfileColor(String name) {
  final key = name.trim();
  if (key.isEmpty || key == 'default') return null;
  final hash = key.codeUnits.fold<int>(
    0,
    (hash, unit) => (hash * 31 + unit) & 0xffffffff,
  );
  return HSLColor.fromAHSL(1, (hash % 360).toDouble(), .68, .58).toColor();
}

/// Desktop's twelve profile picker hues, spaced thirty degrees apart.
final List<Color> desktopProfileSwatches = List.unmodifiable([
  for (var hue = 0; hue < 360; hue += 30)
    HSLColor.fromAHSL(1, hue.toDouble(), .68, .58).toColor(),
]);

/// Rendering interprets typed choices; it does not decode stored values.
Color? profileChoiceColor(String name, ProfileColorChoice? choice) =>
    switch (choice?.slot) {
      final slot? => desktopProfileSwatches[slot],
      null => desktopProfileColor(name),
    };

/// Shared selection treatment for selectable profile pills across Wing,
/// matching [ChatProfileBar]'s bold selected border and quiet unselected pills.
@immutable
class ProfilePillStyle {
  const ProfilePillStyle({
    required this.foreground,
    required this.background,
    required this.borderColor,
    required this.borderWidth,
    required this.selected,
  });

  final Color foreground;
  final Color background;
  final Color borderColor;
  final double borderWidth;
  final bool selected;

  BorderSide get side => BorderSide(color: borderColor, width: borderWidth);

  /// Resolves the pill colors for [profileName] (`null` for neutral "All"
  /// filter pills beside profile pills).
  factory ProfilePillStyle.resolve({
    required WingTokens tokens,
    required String? profileName,
    ProfileColorChoice? choice,
    required bool selected,
  }) {
    final dark = tokens.brightness == Brightness.dark;
    final rawColor = profileName == null
        ? null
        : profileChoiceColor(profileName, choice);
    final isNeutral = rawColor == null;
    final baseColor = isNeutral
        ? tokens.muted
        : HSLColor.fromColor(
            rawColor,
          ).withLightness(dark ? .68 : .34).toColor();
    final emphasisColor = isNeutral ? tokens.onSurface : baseColor;

    if (selected) {
      return ProfilePillStyle(
        foreground: emphasisColor,
        background: emphasisColor.withValues(alpha: dark ? .22 : .13),
        borderColor: emphasisColor.withValues(alpha: dark ? .95 : .90),
        borderWidth: 2,
        selected: true,
      );
    }

    return ProfilePillStyle(
      foreground: baseColor.withValues(alpha: dark ? .62 : .65),
      background: baseColor.withValues(alpha: dark ? .04 : .03),
      borderColor: tokens.border.withValues(alpha: dark ? .45 : .60),
      borderWidth: 1,
      selected: false,
    );
  }
}
