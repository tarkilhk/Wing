import 'package:flutter/material.dart';

import '../../models/app_connections.dart';
import '../../theme/wing_theme.dart';
import 'admin_messaging_platform_page.dart';
import 'connection_suggestions.dart';

/// Official 24×24 Simple Icons / brand SVG `d` paths rendered natively via
/// [CustomPainter] so real brand marks work completely offline with zero
/// external package dependencies.
class BrandVectorPaths {
  const BrandVectorPaths._();

  /// Official OpenAI 6-petal blossom knot (24×24).
  static const openai =
      'M22.2819 9.8211a5.9847 5.9847 0 0 0-.5157-4.9108 6.0462 6.0462 0 0 0-6.5098-2.9A6.0651 6.0651 0 0 0 4.9807 4.1818a5.9847 5.9847 0 0 0-3.9977 2.9 6.0462 6.0462 0 0 0 .7427 7.0966 5.98 5.98 0 0 0 .511 4.9107 6.051 6.051 0 0 0 6.5146 2.9001A5.9847 5.9847 0 0 0 13.2599 24a6.0557 6.0557 0 0 0 5.7718-4.2058 5.9894 5.9894 0 0 0 3.9977-2.9001 6.0557 6.0557 0 0 0-.7475-7.0729zm-9.022 12.6081a4.4755 4.4755 0 0 1-2.8764-1.0408l.1419-.0804 4.7783-2.7582a.7948.7948 0 0 0 .3927-.6813v-6.7369l2.02 1.1686a.071.071 0 0 1 .038.052v5.5826a4.504 4.504 0 0 1-4.4945 4.4944zm-9.6607-4.1254a4.4708 4.4708 0 0 1-.5346-3.0137l.142.0852 4.783 2.7582a.7712.7712 0 0 0 .7806 0l5.8428-3.3685v2.3324a.0804.0804 0 0 1-.0332.0615L9.74 19.9502a4.4992 4.4992 0 0 1-6.1408-1.6464zM2.3408 7.8956a4.485 4.485 0 0 1 2.3655-1.9728V11.6a.7664.7664 0 0 0 .3879.6765l5.8144 3.3543-2.0201 1.1685a.0757.0757 0 0 1-.071 0l-4.8303-2.7865A4.504 4.504 0 0 1 2.3408 7.872zm16.5963 3.8558L13.1038 8.364 15.1192 7.2a.0757.0757 0 0 1 .071 0l4.8303 2.7913a4.4944 4.4944 0 0 1-.6765 8.1042v-5.6772a.79.79 0 0 0-.407-.667zm2.0107-3.0231l-.142-.0852-4.7735-2.7818a.7759.7759 0 0 0-.7854 0L9.409 9.2297V6.8974a.0662.0662 0 0 1 .0284-.0615l4.8303-2.7866a4.4992 4.4992 0 0 1 6.6802 4.66zM8.3065 12.863l-2.02-1.1638a.0804.0804 0 0 1-.038-.0567V6.0742a4.4992 4.4992 0 0 1 7.3757-3.4537l-.142.0805L8.704 5.459a.7948.7948 0 0 0-.3927.6813zm1.0976-2.3654l2.602-1.4998 2.6069 1.4998v2.9994l-2.5974 1.4997-2.6067-1.4997Z';

  /// Official Simple Icons OpenRouter branching-arrows logo (24×24).
  static const openrouter =
      'M16.778 1.844v1.919q-.569-.026-1.138-.032q-.708-.008-1.415.037c-1.93.126-4.023.728-6.149 2.237c-2.911 2.066-2.731 1.95-4.14 2.75c-.396.223-1.342.574-2.185.798c-.841.225-1.753.333-1.751.333v4.229s.768.108 1.61.333c.842.224 1.789.575 2.185.799c1.41.798 1.228.683 4.14 2.75c2.126 1.509 4.22 2.11 6.148 2.236c.88.058 1.716.041 2.555.005v1.918l7.222-4.168l-7.222-4.17v2.176c-.86.038-1.611.065-2.278.021c-1.364-.09-2.417-.357-3.979-1.465c-2.244-1.593-2.866-2.027-3.68-2.508c.889-.518 1.449-.906 3.822-2.59c1.56-1.109 2.614-1.377 3.978-1.466c.667-.044 1.418-.017 2.278.02v2.176L24 6.014Z';

  /// Official Simple Icons Anthropic mark (24×24).
  static const anthropic =
      'M17.304 3.541h-3.672l6.696 16.918H24Zm-10.608 0L0 20.459h3.744l1.37-3.553h7.005l1.369 3.553h3.744L10.536 3.541Zm-.371 10.223L8.616 7.82l2.291 5.945Z';

  /// Official Simple Icons Google Gemini 4-point star (24×24).
  static const gemini =
      'M11.04 19.32Q12 21.51 12 24q0-2.49.93-4.68.96-2.19 2.58-3.81t3.81-2.55Q21.51 12 24 12q-2.49 0-4.68-.93a12.3 12.3 0 0 1-3.81-2.58 12.3 12.3 0 0 1-2.58-3.81Q12 2.49 12 0q0 2.49-.96 4.68-.93 2.19-2.55 3.81a12.3 12.3 0 0 1-3.81 2.58Q2.49 12 0 12q2.49 0 4.68.96 2.19.93 3.81 2.55t2.55 3.81';

  /// Official Simple Icons Telegram circle + paper plane cutout (24×24, evenOdd).
  static const telegram =
      'M12 0C5.373 0 0 5.373 0 12s5.373 12 12 12 12-5.373 12-12S18.627 0 12 0zm5.568 8.16c-.169 1.858-.896 3.463-2.001 4.811-1.045 1.27-2.618 2.656-3.791 3.73-.207.189-.399.362-.572.518-.323.295-.595.42-.906.417-.229-.002-.559-.092-.857-.864l-1.39-4.597c-.328-1.085-.141-1.637.218-1.921.246-.196.611-.32 1.05-.39 2.505-.407 5.093-1.427 7.625-2.28 1.144-.383 2.213-.74 3.031-.99 1.112-.341 2.086.155 1.705 2.577z';

  /// Official Simple Icons Discord Clyde mark (24×24, evenOdd).
  static const discord =
      'M20.317 4.37a19.791 19.791 0 0 0-4.885-1.515.074.074 0 0 0-.079.037c-.21.375-.444.864-.608 1.25a18.27 18.27 0 0 0-5.487 0 12.64 12.64 0 0 0-.617-1.25.077.077 0 0 0-.079-.037A19.736 19.736 0 0 0 3.677 4.37a.07.07 0 0 0-.032.027C.533 9.046-.32 13.58.099 18.057a.082.082 0 0 0 .031.057 19.9 19.9 0 0 0 5.993 3.03.078.078 0 0 0 .084-.028c.462-.63.874-1.295 1.226-1.994.021-.041.001-.09-.041-.106a13.107 13.107 0 0 1-1.872-.892.077.077 0 0 1-.008-.128 10.2 10.2 0 0 0 .372-.292.074.074 0 0 1 .077-.011c3.927 1.793 8.18 1.793 12.061 0a.074.074 0 0 1 .078.01c.12.098.246.198.373.292a.077.077 0 0 1-.006.127 12.299 12.299 0 0 1-1.873.892.077.077 0 0 0-.041.107c.36.698.772 1.362 1.225 1.993a.076.076 0 0 0 .084.028 19.839 19.839 0 0 0 6.002-3.03.077.077 0 0 0 .032-.054c.5-5.177-.838-9.674-3.549-13.66a.061.061 0 0 0-.031-.028zM8.02 15.33c-1.183 0-2.157-1.085-2.157-2.419 0-1.333.956-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.42 0 1.333-.956 2.418-2.157 2.418zm7.975 0c-1.183 0-2.157-1.085-2.157-2.419 0-1.333.955-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.42 0 1.333-.946 2.418-2.157 2.418z';

  /// Official Simple Icons Home Assistant house-circuit mark (24×24).
  static const homeAssistant =
      'M22.939 10.627L13.061.749a1.505 1.505 0 0 0-2.121 0l-9.879 9.878C.478 11.21 0 12.363 0 13.187v9c0 .826.675 1.5 1.5 1.5h9.227l-4.063-4.062a2 2 0 0 1-.664.113c-1.13 0-2.05-.92-2.05-2.05s.92-2.05 2.05-2.05s2.05.92 2.05 2.05c0 .233-.041.456-.113.665l3.163 3.163V9.928a2.05 2.05 0 0 1-1.15-1.84c0-1.13.92-2.05 2.05-2.05s2.05.92 2.05 2.05a2.05 2.05 0 0 1-1.15 1.84v8.127l3.146-3.146A2.05 2.05 0 0 1 18 12.239c1.13 0 2.05.92 2.05 2.05s-.92 2.05-2.05 2.05a2.05 2.05 0 0 1-.709-.13L12.9 20.602v3.088h9.6c.825 0 1.5-.675 1.5-1.5v-9c0-.825-.477-1.977-1.061-2.561z';

  /// Official Simple Icons GitHub Octocat mark (24×24).
  static const github =
      'M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12';
}

/// Parses an SVG path `d` attribute into a cached Flutter [Path].
/// Supports M/m, L/l, H/h, V/v, C/c, S/s, Q/q, T/t, A/a, Z/z commands,
/// including implicit repeated coordinates and compact arc flag syntax.
final _parsedSvgCache = <String, Path>{};

Path parseSvgPathData(String data, {PathFillType fillType = PathFillType.nonZero}) {
  final cacheKey = '${fillType.index}:$data';
  final cached = _parsedSvgCache[cacheKey];
  if (cached != null) return cached;

  final path = Path()..fillType = fillType;
  final reader = _SvgPathReader(data);

  var cx = 0.0, cy = 0.0;
  var sx = 0.0, sy = 0.0;
  var lastCubicX = 0.0, lastCubicY = 0.0;
  var lastQuadX = 0.0, lastQuadY = 0.0;
  var prevCmd = '';
  var cmd = '';

  while (reader.hasMore) {
    if (reader.isCommand) {
      cmd = reader.readCommand();
    } else if (cmd.isEmpty) {
      break;
    } else if (cmd == 'M') {
      cmd = 'L';
    } else if (cmd == 'm') {
      cmd = 'l';
    }

    switch (cmd) {
      case 'M' || 'm':
        final rel = cmd == 'm';
        final x = reader.readNumber() + (rel ? cx : 0.0);
        final y = reader.readNumber() + (rel ? cy : 0.0);
        path.moveTo(x, y);
        cx = sx = x;
        cy = sy = y;
      case 'L' || 'l':
        final rel = cmd == 'l';
        final x = reader.readNumber() + (rel ? cx : 0.0);
        final y = reader.readNumber() + (rel ? cy : 0.0);
        path.lineTo(x, y);
        cx = x;
        cy = y;
      case 'H' || 'h':
        final rel = cmd == 'h';
        final x = reader.readNumber() + (rel ? cx : 0.0);
        path.lineTo(x, cy);
        cx = x;
      case 'V' || 'v':
        final rel = cmd == 'v';
        final y = reader.readNumber() + (rel ? cy : 0.0);
        path.lineTo(cx, y);
        cy = y;
      case 'C' || 'c':
        final rel = cmd == 'c';
        final x1 = reader.readNumber() + (rel ? cx : 0.0);
        final y1 = reader.readNumber() + (rel ? cy : 0.0);
        final x2 = reader.readNumber() + (rel ? cx : 0.0);
        final y2 = reader.readNumber() + (rel ? cy : 0.0);
        final x = reader.readNumber() + (rel ? cx : 0.0);
        final y = reader.readNumber() + (rel ? cy : 0.0);
        path.cubicTo(x1, y1, x2, y2, x, y);
        lastCubicX = x2;
        lastCubicY = y2;
        cx = x;
        cy = y;
      case 'S' || 's':
        final rel = cmd == 's';
        final reflect =
            prevCmd == 'C' || prevCmd == 'c' || prevCmd == 'S' || prevCmd == 's';
        final x1 = reflect ? 2 * cx - lastCubicX : cx;
        final y1 = reflect ? 2 * cy - lastCubicY : cy;
        final x2 = reader.readNumber() + (rel ? cx : 0.0);
        final y2 = reader.readNumber() + (rel ? cy : 0.0);
        final x = reader.readNumber() + (rel ? cx : 0.0);
        final y = reader.readNumber() + (rel ? cy : 0.0);
        path.cubicTo(x1, y1, x2, y2, x, y);
        lastCubicX = x2;
        lastCubicY = y2;
        cx = x;
        cy = y;
      case 'Q' || 'q':
        final rel = cmd == 'q';
        final x1 = reader.readNumber() + (rel ? cx : 0.0);
        final y1 = reader.readNumber() + (rel ? cy : 0.0);
        final x = reader.readNumber() + (rel ? cx : 0.0);
        final y = reader.readNumber() + (rel ? cy : 0.0);
        path.quadraticBezierTo(x1, y1, x, y);
        lastQuadX = x1;
        lastQuadY = y1;
        cx = x;
        cy = y;
      case 'T' || 't':
        final rel = cmd == 't';
        final reflect =
            prevCmd == 'Q' || prevCmd == 'q' || prevCmd == 'T' || prevCmd == 't';
        final x1 = reflect ? 2 * cx - lastQuadX : cx;
        final y1 = reflect ? 2 * cy - lastQuadY : cy;
        final x = reader.readNumber() + (rel ? cx : 0.0);
        final y = reader.readNumber() + (rel ? cy : 0.0);
        path.quadraticBezierTo(x1, y1, x, y);
        lastQuadX = x1;
        lastQuadY = y1;
        cx = x;
        cy = y;
      case 'A' || 'a':
        final rel = cmd == 'a';
        final rx = reader.readNumber().abs();
        final ry = reader.readNumber().abs();
        final rotation = reader.readNumber();
        final largeArc = reader.readFlag();
        final sweep = reader.readFlag();
        final x = reader.readNumber() + (rel ? cx : 0.0);
        final y = reader.readNumber() + (rel ? cy : 0.0);
        if (rx == 0 || ry == 0) {
          path.lineTo(x, y);
        } else {
          path.arcToPoint(
            Offset(x, y),
            radius: Radius.elliptical(rx, ry),
            rotation: rotation,
            largeArc: largeArc,
            clockwise: sweep,
          );
        }
        cx = x;
        cy = y;
      case 'Z' || 'z':
        path.close();
        cx = sx;
        cy = sy;
        cmd = '';
      default:
        break;
    }
    prevCmd = cmd;
  }

  _parsedSvgCache[cacheKey] = path;
  return path;
}

class _SvgPathReader {
  _SvgPathReader(this._src);

  final String _src;
  int _pos = 0;

  void _skipSeparators() {
    while (_pos < _src.length) {
      final c = _src.codeUnitAt(_pos);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x2C) {
        _pos++;
      } else {
        break;
      }
    }
  }

  bool get hasMore {
    _skipSeparators();
    return _pos < _src.length;
  }

  bool get isCommand {
    _skipSeparators();
    if (_pos >= _src.length) return false;
    final c = _src.codeUnitAt(_pos);
    return (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
  }

  String readCommand() {
    _skipSeparators();
    return _src[_pos++];
  }

  bool readFlag() {
    _skipSeparators();
    if (_pos >= _src.length) return false;
    final ch = _src[_pos++];
    return ch == '1';
  }

  double readNumber() {
    _skipSeparators();
    final start = _pos;
    if (_pos < _src.length && (_src[_pos] == '+' || _src[_pos] == '-')) {
      _pos++;
    }
    var hasDot = false;
    var hasExp = false;
    while (_pos < _src.length) {
      final c = _src.codeUnitAt(_pos);
      if (c >= 0x30 && c <= 0x39) {
        _pos++;
      } else if (c == 0x2E && !hasDot && !hasExp) {
        hasDot = true;
        _pos++;
      } else if ((c == 0x65 || c == 0x45) && !hasExp && _pos > start) {
        hasExp = true;
        _pos++;
        if (_pos < _src.length && (_src[_pos] == '+' || _src[_pos] == '-')) {
          _pos++;
        }
      } else {
        break;
      }
    }
    if (_pos == start) return 0.0;
    return double.tryParse(_src.substring(start, _pos)) ?? 0.0;
  }
}

class _SvgGlyphPainter extends CustomPainter {
  const _SvgGlyphPainter({
    required this.pathData,
    required this.color,
    this.fillType = PathFillType.nonZero,
  });

  final String pathData;
  final Color color;
  final PathFillType fillType;

  @override
  void paint(Canvas canvas, Size size) {
    final path = parseSvgPathData(pathData, fillType: fillType);
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SvgGlyphPainter oldDelegate) =>
      oldDelegate.pathData != pathData ||
      oldDelegate.color != color ||
      oldDelegate.fillType != fillType;
}

/// Renders a real official 24×24 brand vector mark inside a styled Studio badge,
/// or delegates hosted apps to Wing's bundled `assets/connections/catalog.png`.
class ConnectionBrandMark extends StatelessWidget {
  const ConnectionBrandMark({
    super.key,
    required this.id,
    this.kind,
    this.hostedItem,
    this.size = 38,
  });

  /// Canonical slug, provider ID, platform ID, or env key (e.g. `openai-api`,
  /// `OPENAI_API_KEY`, `openrouter`, `telegram`, `home-assistant`).
  final String id;
  final AppConnectionKind? kind;
  final AppConnectionItem? hostedItem;
  final double size;

  factory ConnectionBrandMark.fromItem(
    AppConnectionItem item, {
    Key? key,
    double size = 38,
  }) => ConnectionBrandMark(
    key: key,
    id: item.targetId,
    kind: item.kind,
    hostedItem: item.kind == AppConnectionKind.hostedApp ? item : null,
    size: size,
  );

  @override
  Widget build(BuildContext context) {
    if (hostedItem != null && kind == AppConnectionKind.hostedApp) {
      return ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: FittedBox(
            fit: BoxFit.contain,
            child: ConnectionMark(hostedItem!),
          ),
        ),
      );
    }

    final tokens = WingTokens.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final norm = id.trim().toLowerCase();
    final radius = BorderRadius.circular(size * 0.27);
    final glyphSize = size * 0.56;

    Widget badge({
      Color? bg,
      Gradient? gradient,
      Color? borderColor,
      required Widget child,
    }) => ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: gradient == null ? bg : null,
          gradient: gradient,
          borderRadius: radius,
          border: borderColor == null ? null : Border.all(color: borderColor),
        ),
        child: child,
      ),
    );

    Widget vector(
      String path,
      Color color, {
      PathFillType fillType = PathFillType.nonZero,
      double? iconSize,
    }) => SizedBox.square(
      dimension: iconSize ?? glyphSize,
      child: CustomPaint(
        painter: _SvgGlyphPainter(
          pathData: path,
          color: color,
          fillType: fillType,
        ),
      ),
    );

    // ChatGPT / Codex subscription (OpenAI official emerald badge + blossom knot).
    if (norm.contains('openai-codex') || norm.contains('chatgpt')) {
      return badge(
        bg: const Color(0xFF10A37F),
        child: vector(BrandVectorPaths.openai, Colors.white),
      );
    }

    // OpenAI API (OpenAI official monochrome blossom knot).
    if (norm.contains('openai')) {
      return badge(
        bg: isDark ? const Color(0xFF1B2024) : const Color(0xFF111417),
        borderColor: isDark ? const Color(0xFF343D44) : null,
        child: vector(BrandVectorPaths.openai, Colors.white),
      );
    }

    // OpenRouter (official branching arrows).
    if (norm.contains('openrouter')) {
      return badge(
        bg: const Color(0xFF6366F1),
        child: vector(BrandVectorPaths.openrouter, Colors.white),
      );
    }

    // Anthropic / Claude.
    if (norm.contains('anthropic') || norm.contains('claude')) {
      return badge(
        bg: const Color(0xFFD97757),
        child: vector(BrandVectorPaths.anthropic, Colors.white),
      );
    }

    // Google Gemini / Google AI Ultra / Antigravity.
    if (norm.contains('gemini') ||
        norm.contains('google-ai') ||
        norm.contains('antigravity') ||
        norm == 'google_api_key') {
      return badge(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF4285F4), Color(0xFF8E6BF6)],
        ),
        child: vector(BrandVectorPaths.gemini, Colors.white),
      );
    }

    // Telegram (official sky blue circle with white paper plane cutout).
    if (norm.contains('telegram')) {
      return badge(
        bg: Colors.white,
        borderColor: isDark ? null : tokens.border,
        child: vector(
          BrandVectorPaths.telegram,
          const Color(0xFF26A5E4),
          fillType: PathFillType.evenOdd,
          iconSize: size * 0.72,
        ),
      );
    }

    // Discord (official blurple + Clyde).
    if (norm.contains('discord')) {
      return badge(
        bg: const Color(0xFF5865F2),
        child: vector(
          BrandVectorPaths.discord,
          Colors.white,
          fillType: PathFillType.evenOdd,
        ),
      );
    }

    // Home Assistant.
    if (norm.contains('home-assistant') ||
        norm.contains('home_assistant') ||
        norm == 'hass') {
      return badge(
        bg: const Color(0xFF18BCF2),
        child: vector(BrandVectorPaths.homeAssistant, Colors.white),
      );
    }

    // GitHub.
    if (norm.contains('github')) {
      return badge(
        bg: const Color(0xFF24292F),
        borderColor: isDark ? const Color(0xFF3E464F) : null,
        child: vector(BrandVectorPaths.github, Colors.white),
      );
    }

    // Health Connect / workout MCP servers.
    if (norm.contains('health') || norm.contains('workout')) {
      return badge(
        bg: Colors.white,
        borderColor: isDark ? null : tokens.border,
        child: Icon(
          Icons.monitor_heart_rounded,
          color: const Color(0xFFDC5365),
          size: size * 0.62,
        ),
      );
    }

    // DeepSeek.
    if (norm.contains('deepseek')) {
      return badge(
        bg: const Color(0xFF4D6BFE),
        child: Icon(Icons.waves_rounded, color: Colors.white, size: glyphSize),
      );
    }

    // xAI / Grok.
    if (norm == 'xai' || norm.contains('xai_') || norm.contains('grok')) {
      return badge(
        bg: const Color(0xFF15181C),
        borderColor: isDark ? const Color(0xFF333942) : null,
        child: Text(
          '𝕏',
          style: TextStyle(
            color: Colors.white,
            fontSize: size * 0.5,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
      );
    }

    // Groq.
    if (norm.contains('groq')) {
      return badge(
        bg: const Color(0xFFF55036),
        child: Icon(Icons.bolt_rounded, color: Colors.white, size: glyphSize),
      );
    }

    // Brave Search.
    if (norm.contains('brave')) {
      return badge(
        bg: const Color(0xFFFB542B),
        child: Icon(Icons.shield_rounded, color: Colors.white, size: glyphSize),
      );
    }

    // Firecrawl.
    if (norm.contains('firecrawl')) {
      return badge(
        bg: const Color(0xFFFF6B35),
        child: Icon(
          Icons.local_fire_department_rounded,
          color: Colors.white,
          size: glyphSize,
        ),
      );
    }

    // Fal.ai.
    if (norm == 'fal' || norm.contains('fal_')) {
      return badge(
        bg: const Color(0xFF8B5CF6),
        child: Icon(
          Icons.auto_awesome_rounded,
          color: Colors.white,
          size: glyphSize,
        ),
      );
    }

    // SearXNG / Tavily / Web search tools.
    if (norm.contains('searxng') || norm.contains('tavily')) {
      return badge(
        bg: const Color(0xFF0EA5E9),
        child: Icon(Icons.travel_explore_rounded, color: Colors.white, size: glyphSize),
      );
    }

    // Messaging fallback (WhatsApp, Slack, Signal, Matrix, etc.).
    if (kind == AppConnectionKind.messaging) {
      final color = switch (norm) {
        'whatsapp' => const Color(0xFF25D366),
        'slack' => const Color(0xFF4A154B),
        'signal' => const Color(0xFF3A76F0),
        'matrix' => const Color(0xFF0DBD8B),
        _ => tokens.accent,
      };
      return badge(
        bg: color,
        child: Icon(
          messagingPlatformIcon(norm),
          color: Colors.white,
          size: glyphSize,
        ),
      );
    }

    // MCP fallback.
    if (kind == AppConnectionKind.mcpServer) {
      return badge(
        bg: tokens.accent.withValues(alpha: 0.14),
        borderColor: tokens.accent.withValues(alpha: 0.30),
        child: Icon(Icons.hub_outlined, color: tokens.accent, size: glyphSize),
      );
    }

    // Generic provider/tool key fallback.
    return badge(
      bg: tokens.accent.withValues(alpha: 0.14),
      borderColor: tokens.accent.withValues(alpha: 0.30),
      child: Icon(
        kind == AppConnectionKind.provider
            ? Icons.auto_awesome_outlined
            : Icons.key_outlined,
        color: tokens.accent,
        size: glyphSize,
      ),
    );
  }
}

/// Crisp vector `Key+` glyph used on the floating action button when the user
/// is on the AI providers tab, signaling "Add API key" at a glance.
class KeyPlusIcon extends StatelessWidget {
  const KeyPlusIcon({super.key, this.size = 24, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? IconTheme.of(context).color ?? Colors.black;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _KeyPlusPainter(fg)),
      ),
    );
  }
}

class _KeyPlusPainter extends CustomPainter {
  const _KeyPlusPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24.0;
    canvas.save();
    canvas.scale(scale, scale);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Key ring (bottom-left).
    canvas.drawCircle(const Offset(7.8, 16.0), 4.0, stroke);
    // Key shaft angled toward center-right.
    canvas.drawLine(const Offset(10.8, 13.0), const Offset(17.8, 6.0), stroke);
    // Key teeth.
    canvas.drawLine(const Offset(15.2, 8.6), const Offset(17.4, 10.8), stroke);
    canvas.drawLine(const Offset(17.6, 6.2), const Offset(19.6, 8.2), stroke);

    // Crisp `+` badge at top-left/bottom-right — place at bottom-right for clean balance.
    final plus = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawLine(const Offset(17.5, 14.5), const Offset(17.5, 20.5), plus);
    canvas.drawLine(const Offset(14.5, 17.5), const Offset(20.5, 17.5), plus);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_KeyPlusPainter oldDelegate) => oldDelegate.color != color;
}
