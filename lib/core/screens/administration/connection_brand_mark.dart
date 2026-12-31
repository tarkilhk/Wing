import 'package:flutter/material.dart';

import '../../models/app_connections.dart';
import '../../theme/wing_theme.dart';
import 'admin_messaging_platform_page.dart';
import 'connection_brand_vectors.dart';
import 'connection_suggestions.dart';

export 'connection_brand_vectors.dart' show BrandVectorSpec, kBrandVectorSpecs;

/// Convenience accessors for core 24×24 brand SVG paths (backed by
/// [kBrandVectorSpecs]).
class BrandVectorPaths {
  const BrandVectorPaths._();

  static String get openai => kBrandVectorSpecs['openai']!.path;
  static String get openrouter => kBrandVectorSpecs['openrouter']!.path;
  static String get anthropic => kBrandVectorSpecs['anthropic']!.path;
  static String get gemini => kBrandVectorSpecs['gemini']!.path;
  static String get telegram => kBrandVectorSpecs['telegram']!.path;
  static String get discord => kBrandVectorSpecs['discord']!.path;
  static String get homeAssistant => kBrandVectorSpecs['homeassistant']!.path;
  static String get github => kBrandVectorSpecs['github']!.path;
}

/// Parses an SVG path `d` attribute into a cached Flutter [Path].
/// Supports M/m, L/l, H/h, V/v, C/c, S/s, Q/q, T/t, A/a, Z/z commands,
/// including implicit repeated coordinates and compact arc flag syntax.
final _parsedSvgCache = <String, Path>{};

Path parseSvgPathData(
  String data, {
  PathFillType fillType = PathFillType.nonZero,
}) {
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

/// Maps Hermes provider slugs, env var names, messaging IDs, MCP server names,
/// and hosted connector slugs to their canonical [kBrandVectorSpecs] key.
String? resolveBrandVectorKey(String rawId) {
  final lower = rawId.trim().toLowerCase();
  if (lower.isEmpty) return null;

  // Strip common env/MCP/plan suffixes before matching.
  var stripped = lower
      .replaceAll(
        RegExp(
          r'(_api_key|_api_url|_base_url|_access_key|_access_token|_bot_token|_app_token|_token|_key|_url|_mcp|-mcp|-oauth|-coding|-plan|-cloud|-api)$',
        ),
        '',
      )
      .trim();
  if (stripped.isEmpty) stripped = lower;

  final squashed = stripped.replaceAll(RegExp(r'[^a-z0-9]'), '');
  final fullSquashed = lower.replaceAll(RegExp(r'[^a-z0-9]'), '');

  // Explicit alias table for Hermes env vars, provider slugs, and platforms.
  const exactAliases = <String, String>{
    'openaicodex': 'openai',
    'chatgpt': 'openai',
    'voicetoolsopenai': 'openai',
    'claudecode': 'claude',
    'googleaiultra': 'gemini',
    'googleai': 'gemini',
    'google': 'gemini',
    'geminicli': 'gemini',
    'antigravity': 'gemini',
    'vertexai': 'vertex',
    'vertexcredentialspath': 'vertex',
    'hf': 'huggingface',
    'dashscope': 'qwen',
    'hermesqwen': 'qwen',
    'alibabacoding': 'alibaba',
    'alibabacloud': 'alibaba',
    'glm': 'zhipu',
    'zai': 'zhipu',
    'moonshot': 'kimi',
    'kimicn': 'kimi',
    'minimaxcn': 'minimax',
    'arceeai': 'arcee',
    'lm': 'lmstudio',
    'nebiustokenfactory': 'nebius',
    'tencenttokenhub': 'tencent',
    'tencenttokenplan': 'tencent',
    'opencodezen': 'opencode',
    'opencodego': 'opencode',
    'azurefoundry': 'azure',
    'awsbedrock': 'bedrock',
    'awsregion': 'aws',
    'awsprofile': 'aws',
    'aigateway': 'vercel',
    'metaai': 'meta',
    'bravesearch': 'brave',
    'whatsappcloud': 'whatsapp',
    'bluebubbles': 'apple',
    'weixin': 'wechat',
    'qqbot': 'qq',
    'yuanbao': 'bilibili',
    'email': 'gmail',
    'hass': 'homeassistant',
    'postgres': 'postgresql',
    'twitter': 'x',
    'microsoftteams': 'teams',
    'msteams': 'teams',
    'githubcopilot': 'githubcopilot',
    'copilot': 'githubcopilot',
    'gcal': 'googlecalendar',
    'gsheets': 'googlesheets',
    'gdrive': 'googledrive',
    'gdocs': 'googledocs',
    'gmeet': 'googlemeet',
    'gslides': 'googleslides',
    'gtasks': 'googletasks',
  };

  if (exactAliases[squashed] case final aliased?) return aliased;
  if (exactAliases[fullSquashed] case final aliased?) return aliased;
  if (kBrandVectorSpecs.containsKey(squashed)) return squashed;
  if (kBrandVectorSpecs.containsKey(fullSquashed)) return fullSquashed;

  // Ordered substring matches (longest/most specific first so e.g.
  // `openrouter` matches before `openai`, `googlecalendar` before `google`).
  const orderedSubstrings = <String, String>{
    'openrouter': 'openrouter',
    'openai': 'openai',
    'chatgpt': 'openai',
    'anthropic': 'anthropic',
    'claude': 'claude',
    'antigravity': 'gemini',
    'googlecalendar': 'googlecalendar',
    'googlesheets': 'googlesheets',
    'googledrive': 'googledrive',
    'googledocs': 'googledocs',
    'googlemeet': 'googlemeet',
    'googleslides': 'googleslides',
    'googletasks': 'googletasks',
    'googlechat': 'googlechat',
    'googlecloud': 'googlecloud',
    'googleai': 'gemini',
    'gemini': 'gemini',
    'vertex': 'vertex',
    'deepseek': 'deepseek',
    'mistral': 'mistral',
    'nvidia': 'nvidia',
    'huggingface': 'huggingface',
    'ollama': 'ollama',
    'perplexity': 'perplexity',
    'qwen': 'qwen',
    'dashscope': 'qwen',
    'alibaba': 'alibaba',
    'xiaomi': 'xiaomi',
    'groq': 'groq',
    'grok': 'grok',
    'fireworks': 'fireworks',
    'together': 'together',
    'minimax': 'minimax',
    'kimi': 'kimi',
    'moonshot': 'kimi',
    'zhipu': 'zhipu',
    'stepfun': 'stepfun',
    'upstage': 'upstage',
    'novita': 'novita',
    'nebius': 'nebius',
    'deepinfra': 'deepinfra',
    'arcee': 'arcee',
    'lmstudio': 'lmstudio',
    'kilocode': 'kilocode',
    'opencode': 'opencode',
    'tencent': 'tencent',
    'bedrock': 'bedrock',
    'azure': 'azure',
    'cohere': 'cohere',
    'replicate': 'replicate',
    'vercel': 'vercel',
    'cloudflare': 'cloudflare',
    'brave': 'brave',
    'elevenlabs': 'elevenlabs',
    'deepgram': 'deepgram',
    'searxng': 'searxng',
    'firecrawl': 'firecrawl',
    'tavily': 'tavily',
    'krea': 'krea',
    'telegram': 'telegram',
    'discord': 'discord',
    'whatsapp': 'whatsapp',
    'signal': 'signal',
    'matrix': 'matrix',
    'mattermost': 'mattermost',
    'slack': 'slack',
    'wechat': 'wechat',
    'weixin': 'wechat',
    'bilibili': 'bilibili',
    'homeassistant': 'homeassistant',
    'github': 'github',
    'gitlab': 'gitlab',
    'gitea': 'gitea',
    'bitbucket': 'bitbucket',
    'figma': 'figma',
    'notion': 'notion',
    'linear': 'linear',
    'stripe': 'stripe',
    'sentry': 'sentry',
    'datadog': 'datadog',
    'supabase': 'supabase',
    'postgres': 'postgresql',
    'redis': 'redis',
    'mongodb': 'mongodb',
    'firebase': 'firebase',
    'docker': 'docker',
    'kubernetes': 'kubernetes',
    'grafana': 'grafana',
    'proxmox': 'proxmox',
    'tailscale': 'tailscale',
    'obsidian': 'obsidian',
    'dropbox': 'dropbox',
    'trello': 'trello',
    'hubspot': 'hubspot',
    'spotify': 'spotify',
    'youtube': 'youtube',
    'reddit': 'reddit',
    'bluesky': 'bluesky',
    'mastodon': 'mastodon',
    'zapier': 'zapier',
    'netlify': 'netlify',
    'paypal': 'paypal',
    'todoist': 'todoist',
    'airtable': 'airtable',
    'asana': 'asana',
    'confluence': 'confluence',
    'shopify': 'shopify',
    'intercom': 'intercom',
    'posthog': 'posthog',
    'webflow': 'webflow',
    'wordpress': 'wordpress',
    'clickup': 'clickup',
    'zendesk': 'zendesk',
    'twilio': 'twilio',
    'resend': 'resend',
    'postman': 'postman',
    'jellyfin': 'jellyfin',
    'nextcloud': 'nextcloud',
    'strava': 'strava',
    'garmin': 'garmin',
    'fitbit': 'fitbit',
    'calendly': 'calendly',
    'canva': 'canva',
    'metabase': 'metabase',
    'betterstack': 'betterstack',
    'gmail': 'gmail',
  };

  for (final entry in orderedSubstrings.entries) {
    if (fullSquashed.contains(entry.key)) {
      return entry.value;
    }
  }

  // Short token matches that require exact segment boundaries to avoid false hits
  // (e.g. `fal`, `exa`, `xai`, `n8n`, `qq`, `box`, `jira`, `miro`, `plex`, `zoom`, `line`).
  final segments = lower.split(RegExp(r'[^a-z0-9]+')).where((s) => s.isNotEmpty);
  const segmentMatches = <String, String>{
    'fal': 'fal',
    'exa': 'exa',
    'xai': 'xai',
    'n8n': 'n8n',
    'qq': 'qq',
    'box': 'box',
    'jira': 'jira',
    'miro': 'miro',
    'plex': 'plex',
    'zoom': 'zoom',
    'line': 'line',
    'meta': 'meta',
    'aws': 'aws',
    'glm': 'zhipu',
    'zai': 'zhipu',
    'hf': 'huggingface',
    'ntfy': 'ntfy',
    'square': 'square',
    'teams': 'teams',
  };
  for (final seg in segments) {
    if (segmentMatches[seg] case final matched?) {
      return matched;
    }
  }

  return null;
}

/// Renders a real official 24×24 brand vector mark inside a styled Studio badge,
/// or uses Wing's bundled `assets/connections/catalog.png` for cataloged hosted
/// apps (falling back to the vector brand registry for any hosted app outside
/// the 27-icon sprite sheet).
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
    // Use Wing's full-color sprite sheet for cataloged hosted apps; for any
    // hosted app not in `catalog.png`, fall through to our 139-brand SVG registry.
    if (hostedItem != null &&
        kind == AppConnectionKind.hostedApp &&
        ConnectionMark.hasCatalogLogo(hostedItem!.targetId)) {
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

    // Special visual treatments for key flagship providers:
    // - ChatGPT / Codex subscription: OpenAI emerald badge + blossom knot.
    // - OpenAI API / voice key: OpenAI monochrome badge + blossom knot.
    if (norm.contains('openai-codex') || norm.contains('chatgpt')) {
      return badge(
        bg: const Color(0xFF10A37F),
        child: vector(BrandVectorPaths.openai, Colors.white),
      );
    }
    if (norm.contains('openai')) {
      return badge(
        bg: isDark ? const Color(0xFF1B2024) : const Color(0xFF111417),
        borderColor: isDark ? const Color(0xFF343D44) : null,
        child: vector(BrandVectorPaths.openai, Colors.white),
      );
    }

    // Resolve against the 139-brand verified SVG vector registry.
    final brandKey = resolveBrandVectorKey(id);
    if (brandKey != null) {
      final spec = kBrandVectorSpecs[brandKey]!;
      if (brandKey == 'gemini') {
        return badge(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF4285F4), Color(0xFF8E6BF6)],
          ),
          child: vector(spec.path, Colors.white),
        );
      }
      final borderColor = spec.background == Colors.white
          ? (isDark ? null : tokens.border)
          : spec.darkBorder && isDark
          ? const Color(0xFF343D44)
          : null;
      return badge(
        bg: spec.background,
        borderColor: borderColor,
        child: vector(
          spec.path,
          spec.foreground,
          fillType: spec.evenOdd ? PathFillType.evenOdd : PathFillType.nonZero,
          iconSize: size * spec.scale,
        ),
      );
    }

    // Branded badges for Hermes-specific services not in Simple Icons / LobeHub.
    if (norm.contains('nous') || norm.contains('hermes_anon')) {
      return _monogramBadge(
        badge: badge,
        label: 'N',
        bg: const Color(0xFF1D4ED8),
        size: size,
      );
    }
    if (norm.contains('browserbase') || norm.contains('browser_use')) {
      return badge(
        bg: const Color(0xFFF97316),
        child: Icon(Icons.public_rounded, color: Colors.white, size: glyphSize),
      );
    }
    if (norm.contains('mem0') ||
        norm.contains('supermemory') ||
        norm.contains('honcho') ||
        norm.contains('hindsight') ||
        norm.contains('openviking')) {
      return badge(
        bg: const Color(0xFF7C3AED),
        child: Icon(
          Icons.psychology_outlined,
          color: Colors.white,
          size: glyphSize,
        ),
      );
    }
    if (norm.contains('porcupine')) {
      return badge(
        bg: const Color(0xFF377DFF),
        child: Icon(Icons.mic_rounded, color: Colors.white, size: glyphSize),
      );
    }
    if (norm.contains('feishu') || norm.contains('lark')) {
      return _monogramBadge(
        badge: badge,
        label: 'F',
        bg: const Color(0xFF3370FF),
        size: size,
      );
    }
    if (norm.contains('dingtalk')) {
      return _monogramBadge(
        badge: badge,
        label: 'D',
        bg: const Color(0xFF0089FF),
        size: size,
      );
    }
    if (norm.contains('wecom')) {
      return _monogramBadge(
        badge: badge,
        label: 'W',
        bg: const Color(0xFF07C160),
        size: size,
      );
    }
    if (norm.contains('photon')) {
      return _monogramBadge(
        badge: badge,
        label: 'P',
        bg: const Color(0xFF6366F1),
        size: size,
      );
    }
    if (norm.contains('commandcode') ||
        norm.contains('gmi') ||
        norm.contains('actual') ||
        norm.contains('solstice') ||
        norm.contains('keenable') ||
        norm.contains('parallel')) {
      final letter = norm.isNotEmpty ? norm[0].toUpperCase() : '?';
      return _monogramBadge(
        badge: badge,
        label: letter,
        bg: const Color(0xFF334155),
        size: size,
      );
    }

    // Messaging fallback.
    if (kind == AppConnectionKind.messaging) {
      return badge(
        bg: tokens.accent.withValues(alpha: 0.16),
        borderColor: tokens.accent.withValues(alpha: 0.32),
        child: Icon(
          messagingPlatformIcon(norm),
          color: tokens.accent,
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

  Widget _monogramBadge({
    required Widget Function({
      Color? bg,
      Gradient? gradient,
      Color? borderColor,
      required Widget child,
    })
    badge,
    required String label,
    required Color bg,
    required double size,
  }) => badge(
    bg: bg,
    child: Text(
      label,
      style: TextStyle(
        color: Colors.white,
        fontSize: size * 0.48,
        fontWeight: FontWeight.w700,
        height: 1,
      ),
    ),
  );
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

    // Crisp `+` badge at bottom-right.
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
