import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/app_connections.dart';
import '../../services/administration_repository.dart';
import '../../services/connection_custom_icon_store.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';
import 'connection_brand_vectors.dart';

export 'connection_brand_vectors.dart' show BrandVectorSpec, kBrandVectorSpecs;

/// Provides the host-scoped [ConnectionCustomIconStore] and active
/// [AdministrationRepository] to descendant [ConnectionBrandMark] widgets so
/// uploaded custom icons render live everywhere and can be customized cleanly.
class ConnectionCustomIconScope extends InheritedWidget {
  const ConnectionCustomIconScope({
    super.key,
    required this.store,
    required this.server,
    required super.child,
  });

  final ConnectionCustomIconStore store;
  final AdministrationRepository server;

  static ConnectionCustomIconScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ConnectionCustomIconScope>();

  @override
  bool updateShouldNotify(ConnectionCustomIconScope oldWidget) =>
      !identical(store, oldWidget.store) ||
      !identical(server, oldWidget.server);
}

/// Opens a compact bottom sheet to upload, replace, or reset a cross-device
/// custom icon for [id] via the Wing Companion plugin.
Future<void> showConnectionCustomIconSheet(
  BuildContext context, {
  required ConnectionCustomIconStore store,
  required AdministrationRepository server,
  required String id,
  String? label,
  AppConnectionKind? kind,
  AppConnectionItem? hostedItem,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (_) => ConnectionCustomIconScope(
    store: store,
    server: server,
    child: _ConnectionCustomIconSheet(
      store: store,
      server: server,
      id: id,
      label: label,
      kind: kind,
      hostedItem: hostedItem,
    ),
  ),
);

class _ConnectionCustomIconSheet extends StatefulWidget {
  const _ConnectionCustomIconSheet({
    required this.store,
    required this.server,
    required this.id,
    this.label,
    this.kind,
    this.hostedItem,
  });

  final ConnectionCustomIconStore store;
  final AdministrationRepository server;
  final String id;
  final String? label;
  final AppConnectionKind? kind;
  final AppConnectionItem? hostedItem;

  @override
  State<_ConnectionCustomIconSheet> createState() =>
      _ConnectionCustomIconSheetState();
}

class _ConnectionCustomIconSheetState
    extends State<_ConnectionCustomIconSheet> {
  String? _localError;

  String get _hostId => widget.server.connectionIdentity;
  String get _displayName {
    final trimmed = widget.label?.trim() ?? '';
    return trimmed.isNotEmpty ? trimmed : widget.id;
  }

  @override
  void initState() {
    super.initState();
    widget.store.clearError(_hostId, widget.id);
    if (widget.store.pluginSupportedFor(_hostId) == null) {
      unawaited(widget.store.refresh(widget.server));
    }
  }

  Future<void> _pickAndUpload() async {
    if (widget.store.isBusy(_hostId, widget.id)) return;
    setState(() => _localError = null);
    try {
      final rawBytes = await widget.store.pickImage();
      if (rawBytes == null || !mounted) return;
      final ok = await widget.store.upload(widget.server, widget.id, rawBytes);
      if (ok && mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _localError = error is StateError && error.message.trim().isNotEmpty
            ? error.message.trim()
            : 'Choose a valid PNG, JPEG, or WebP image.';
      });
    }
  }

  Future<void> _remove() async {
    if (widget.store.isBusy(_hostId, widget.id)) return;
    setState(() => _localError = null);
    final ok = await widget.store.remove(widget.server, widget.id);
    if (ok && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final busy = widget.store.isBusy(_hostId, widget.id);
        final hasCustom = widget.store.hasCustomIcon(_hostId, widget.id);
        final supported = widget.store.pluginSupportedFor(_hostId);
        final error = _localError ?? widget.store.errorFor(_hostId, widget.id);

        return PopScope(
          canPop: !busy,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              WingSpacing.lg,
              WingSpacing.md,
              WingSpacing.lg,
              WingSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: WingSpacing.md),
                    decoration: BoxDecoration(
                      color: tokens.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ConnectionBrandMark(
                      id: widget.id,
                      label: widget.label,
                      kind: widget.kind,
                      hostedItem: widget.hostedItem,
                      size: 56,
                      allowCustomize: false,
                    ),
                    const SizedBox(width: WingSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$_displayName icon',
                            style: theme.textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            supported == false
                                ? 'Install or update the Wing Companion plugin on this server to sync custom icons across devices.'
                                : 'Resized on-device and synced across your devices via Wing Companion.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (busy) ...[
                  const SizedBox(height: WingSpacing.md),
                  Semantics(
                    liveRegion: true,
                    label: 'Updating icon',
                    child: const LinearProgressIndicator(
                      key: ValueKey('custom-icon-busy-indicator'),
                      minHeight: 2,
                    ),
                  ),
                ],
                if (error != null) ...[
                  const SizedBox(height: WingSpacing.md),
                  StudioError(error),
                ],
                const SizedBox(height: WingSpacing.lg),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (hasCustom) ...[
                      StudioButtonPress(
                        child: IconButton.outlined(
                          key: const ValueKey('custom-icon-reset-button'),
                          tooltip: 'Reset to default icon',
                          onPressed: busy ? null : _remove,
                          icon: const Icon(Icons.restore_outlined),
                        ),
                      ),
                      const SizedBox(width: WingSpacing.sm),
                    ],
                    StudioButtonPress(
                      child: IconButton.outlined(
                        key: const ValueKey('custom-icon-close-button'),
                        tooltip: 'Close',
                        onPressed: busy
                            ? null
                            : () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                    const SizedBox(width: WingSpacing.sm),
                    StudioButtonPress(
                      child: IconButton.filled(
                        key: const ValueKey('custom-icon-upload-button'),
                        tooltip: hasCustom
                            ? 'Replace custom icon'
                            : 'Upload custom icon',
                        onPressed: busy || supported == false
                            ? null
                            : _pickAndUpload,
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The 9 × 3 sheet is rendered from the public Hermes connector catalog.
/// The sheet contains only artwork. It is never used to infer availability.
const _logoIndex = <String, int>{
  'airtable': 0,
  'asana': 1,
  'better_stack_mcp': 2,
  'box': 3,
  'calendly': 4,
  'canva_mcp': 5,
  'confluence': 6,
  'datadog_mcp': 7,
  'gmail': 8,
  'googlecalendar': 9,
  'googledocs': 10,
  'googledrive': 11,
  'googleslides': 12,
  'googletasks': 13,
  'granola_mcp': 14,
  'intercom_mcp': 15,
  'jira': 16,
  'linear': 17,
  'metabase': 18,
  'notion': 19,
  'posthog_mcp': 20,
  'sentry_mcp': 21,
  'shopify': 22,
  'slack': 23,
  'stripe_mcp': 24,
  'todoist_mcp': 25,
  'vercel_mcp': 26,
};

/// Returns the fallback Studio icon for a stock Hermes messaging platform id.
IconData messagingPlatformIcon(String platformId) =>
    switch (platformId.trim().toLowerCase()) {
      'telegram' => Icons.send_outlined,
      'discord' => Icons.forum_outlined,
      'slack' => Icons.tag_outlined,
      'whatsapp' || 'whatsapp_cloud' || 'signal' || 'imessage' || 'sms' =>
        Icons.chat_outlined,
      'email' => Icons.mail_outline,
      'matrix' => Icons.hub_outlined,
      'homeassistant' => Icons.home_outlined,
      'api_server' => Icons.api_outlined,
      _ => Icons.chat_bubble_outline,
    };

/// Renders a bundled full-color sprite from `assets/connections/catalog.png`
/// for cataloged hosted apps, or delegates to [ConnectionBrandMark] for any
/// service outside the 27-icon sprite sheet.
class ConnectionMark extends StatelessWidget {
  const ConnectionMark(this.item, {super.key});
  final AppConnectionItem item;

  /// True when [slug] has a bundled full-color sprite in `assets/connections/catalog.png`.
  static bool hasCatalogLogo(String slug) => _logoIndex.containsKey(slug);

  @override
  Widget build(BuildContext context) {
    final index = _logoIndex[item.targetId];
    final health = item.kind == AppConnectionKind.mcpServer;
    if (!health && index == null) {
      return ConnectionBrandMark.fromItem(item, size: 30);
    }
    return ExcludeSemantics(
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
        ),
        child: health
            ? const Icon(
                Icons.monitor_heart_rounded,
                color: Color(0xffdc5365),
                size: 23,
              )
            : Image.asset(
                'assets/connections/catalog.png',
                width: 22,
                height: 22,
                scale: 96 / 22,
                fit: BoxFit.none,
                alignment: Alignment((index! % 9) / 4 - 1, (index ~/ 9) - 1.0),
              ),
      ),
    );
  }
}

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
    final beforePos = reader._pos;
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
    if (reader._pos == beforePos) {
      // Defensive guard: never spin on malformed or unexpected path tokens.
      reader._pos++;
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
    this.viewBox = 24.0,
  });

  final String pathData;
  final Color color;
  final PathFillType fillType;
  final double viewBox;

  @override
  void paint(Canvas canvas, Size size) {
    final path = parseSvgPathData(pathData, fillType: fillType);
    canvas.save();
    canvas.scale(size.width / viewBox, size.height / viewBox);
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
      oldDelegate.fillType != fillType ||
      oldDelegate.viewBox != viewBox;
}

/// Maps Hermes provider slugs, env var names, messaging IDs, MCP server names,
/// and hosted connector slugs to their canonical [kBrandVectorSpecs] key.
String? resolveBrandVectorKey(String rawId, {String? label}) {
  final primary = _resolveSingleBrandKey(rawId);
  if (primary != null) return primary;
  if (label != null && label.trim().isNotEmpty && label != rawId) {
    return _resolveSingleBrandKey(label);
  }
  return null;
}

String? _resolveSingleBrandKey(String rawId) {
  final lower = rawId.trim().toLowerCase();
  if (lower.isEmpty) return null;

  // Preserve non-brand Hermes plumbing/router keys before brand matching so
  // e.g. `RAMP_ROUTER_API_KEY` isn't mistaken for Ramp corporate cards.
  final fullSquashed = lower.replaceAll(RegExp(r'[^a-z0-9]'), '');
  const nonBrandPlumbing = <String>{
    'router',
    'routerapikey',
    'routercapswarm',
    'ramprouter',
    'ramprouterapikey',
    'modelapikey',
    'custom',
    'apiserver',
    'apiserverenabled',
    'apiserverhost',
    'apiserverkey',
    'apiservermodelname',
    'apiserverport',
    'connectorgatewayurl',
    'toolgatewayurl',
    'toolgatewaydomain',
    'toolgatewayscheme',
    'toolgatewayusertoken',
    'gatewayallowallusers',
    'gatewayproxykey',
    'gatewayproxyurl',
    'webhook',
    'webhookenabled',
    'webhookport',
    'webhooksecret',
    'sudopassword',
    'hermesephemeralsystemprompt',
    'hermesprefillmessagesfile',
    'hermesproxytoken',
    'a2a',
    'raft',
    'irc',
    'ircchannel',
    'ircnickname',
    'ircnickservpassword',
    'ircserver',
    'ircserverpassword',
    'sms',
    'buzz',
    'solstice',
    'actual',
    'actualapikey',
  };
  if (nonBrandPlumbing.contains(fullSquashed)) return null;

  // Strip common env/MCP/plan/catalog suffixes before matching.
  var stripped = lower
      .replaceAll(
        RegExp(
          r'(_api_key|_api_url|_base_url|_access_key|_access_token|_bot_token|_app_token|_token|_key|_url|_endpoint|_project_id|_browser_ttl|_gateway_url|_secret|_password|_domain|_scheme|_mcp|-mcp|-oauth|-coding-plan-cn|-coding-plan|-token-plan-cn|-token-plan|-coding|-plan|-cloud|-api|-official|_official|-com|\.com|\.io|\.ai)$',
        ),
        '',
      )
      .trim();
  if (stripped.isEmpty) stripped = lower;

  final squashed = stripped.replaceAll(RegExp(r'[^a-z0-9]'), '');

  // Explicit alias table for Hermes env vars, provider slugs, hosted apps,
  // and messaging platforms.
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
    'alibabacodingplan': 'alibaba',
    'alibabacodingplancn': 'alibaba',
    'alibabatokenplan': 'alibaba',
    'alibabatokenplancn': 'alibaba',
    'alibabacloud': 'alibaba',
    'alibabacn': 'alibaba',
    'glm': 'zhipu',
    'zai': 'zai',
    'z_ai': 'zai',
    'moonshot': 'kimi',
    'kimicn': 'kimi',
    'kimicoding': 'kimi',
    'minimaxcn': 'minimax',
    'minimaxoauth': 'minimax',
    'arceeai': 'arcee',
    'lm': 'lmstudio',
    'nebiustokenfactory': 'nebius',
    'tencenttokenhub': 'tencent',
    'tencenttokenplan': 'tencent',
    'tokenhub': 'tencent',
    'tokenplan': 'tencent',
    'opencodezen': 'opencode',
    'opencodego': 'opencode',
    'commandcode': 'commandcode',
    'commandcodeanthropic': 'commandcode',
    'nous': 'nousresearch',
    'hermesanon': 'nousresearch',
    'hermesanonapisecret': 'nousresearch',
    'hermes': 'hermesagent',
    'gmi': 'gmicloud',
    'azurefoundry': 'azure',
    'awsbedrock': 'bedrock',
    'awsregion': 'aws',
    'awsprofile': 'aws',
    'awsknowledge': 'aws',
    'aigateway': 'vercel',
    'metaai': 'meta',
    'metamodel': 'meta',
    'bravesearch': 'brave',
    'whatsappcloud': 'whatsapp',
    'bluebubbles': 'apple',
    'weixin': 'wechat',
    'qqbot': 'qq',
    'yuanbao': 'bilibili',
    'email': 'gmail',
    'lark': 'feishu',
    'hass': 'homeassistant',
    'postgres': 'postgresql',
    'prismapostgres': 'prisma',
    'twitter': 'x',
    'microsoftteams': 'teams',
    'msteams': 'teams',
    'microsoftlearn': 'microsoft',
    'mslearn': 'microsoft',
    'outlook': 'microsoftoutlook',
    'onedrive': 'microsoftonedrive',
    'sharepoint': 'microsoftsharepoint',
    'onenote': 'microsoftonenote',
    'excel': 'microsoftexcel',
    'word': 'microsoftword',
    'powerpoint': 'microsoftpowerpoint',
    'githubcopilot': 'githubcopilot',
    'copilot': 'githubcopilot',
    'gcal': 'googlecalendar',
    'gsheets': 'googlesheets',
    'gdrive': 'googledrive',
    'gdocs': 'googledocs',
    'gmeet': 'googlemeet',
    'gslides': 'googleslides',
    'gtasks': 'googletasks',
    'gcontacts': 'googlecontacts',
    'gkeep': 'googlekeep',
    'gmaps': 'googlemaps',
    'gforms': 'googleforms',
    'ganalytics': 'googleanalytics',
    'gads': 'googleads',
    'gphotos': 'googlephotos',
    'gclassroom': 'googleclassroom',
    'gtranslate': 'googletranslate',
    'bigquery': 'googlebigquery',
    'comfy': 'comfyui',
    'comfycloud': 'comfyui',
    'browseruse': 'browser_use',
    'granola': 'granola_mcp',
    'granolamcp': 'granola_mcp',
    'twelvedata': 'twelve_data',
    'mondaycom': 'monday',
    'wordpresscom': 'wordpress',
    'coinbaseagents': 'coinbase',
    'coinbaseagent': 'coinbase',
    'coinbasewallet': 'coinbase',
    'adobemarketingagent': 'adobe',
    'twiliodocs': 'twilio',
    'unreal': 'unrealengine',
    'atlassianconfluence': 'confluence',
    'discordbot': 'discord',
    'cal': 'caldotcom',
    'calcom': 'caldotcom',
    'apolloio': 'apollo',
    'betterstack': 'betterstack',
    'betterstackmcp': 'betterstack',
    'fly': 'flydotio',
    'flyio': 'flydotio',
    'devto': 'devdotto',
    'nats': 'natsdotio',
    'booking': 'bookingdotcom',
    'bookingcom': 'bookingdotcom',
    'drawio': 'diagramsdotnet',
    'diagramsnet': 'diagramsdotnet',
    'convertkit': 'kit',
    'plausible': 'plausibleanalytics',
    'wandb': 'weightsandbiases',
    'paperless': 'paperlessngx',
    'traefik': 'traefikproxy',
    'superset': 'apachesuperset',
    'airflow': 'apacheairflow',
    'kafka': 'apachekafka',
    'godot': 'godotengine',
    'zed': 'zedindustries',
    'nodejs': 'nodedotjs',
    'wolframalpha': 'wolfram',
  };

  if (exactAliases[squashed] case final aliased?) return aliased;
  if (exactAliases[fullSquashed] case final aliased?) return aliased;
  if (kBrandVectorSpecs.containsKey(stripped)) return stripped;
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
    'googlecontacts': 'googlecontacts',
    'googlekeep': 'googlekeep',
    'googlemaps': 'googlemaps',
    'googleforms': 'googleforms',
    'googlephotos': 'googlephotos',
    'googleanalytics': 'googleanalytics',
    'googleads': 'googleads',
    'googleclassroom': 'googleclassroom',
    'googletranslate': 'googletranslate',
    'googlebigquery': 'googlebigquery',
    'googlescholar': 'googlescholar',
    'googleai': 'gemini',
    'gemini': 'gemini',
    'vertex': 'vertex',
    'microsoftoutlook': 'microsoftoutlook',
    'microsoftonedrive': 'microsoftonedrive',
    'microsoftsharepoint': 'microsoftsharepoint',
    'microsoftonenote': 'microsoftonenote',
    'microsoftexcel': 'microsoftexcel',
    'microsoftword': 'microsoftword',
    'microsoftpowerpoint': 'microsoftpowerpoint',
    'microsoftteams': 'teams',
    'microsoftlearn': 'microsoft',
    'outlook': 'microsoftoutlook',
    'onedrive': 'microsoftonedrive',
    'sharepoint': 'microsoftsharepoint',
    'onenote': 'microsoftonenote',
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
    'commandcode': 'commandcode',
    'nousresearch': 'nousresearch',
    'hermesagent': 'hermesagent',
    'gmicloud': 'gmicloud',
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
    'assemblyai': 'assemblyai',
    'searxng': 'searxng',
    'firecrawl': 'firecrawl',
    'tavily': 'tavily',
    'krea': 'krea',
    'browserbase': 'browserbase',
    'browseruse': 'browser_use',
    'supermemory': 'supermemory',
    'mem0': 'mem0',
    'keenable': 'keenable',
    'telegram': 'telegram',
    'discord': 'discord',
    'whatsapp': 'whatsapp',
    'signal': 'signal',
    'matrix': 'matrix',
    'mattermost': 'mattermost',
    'slack': 'slack',
    'wechat': 'wechat',
    'weixin': 'wechat',
    'wecom': 'wecom',
    'feishu': 'feishu',
    'dingtalk': 'dingtalk',
    'bilibili': 'bilibili',
    'photon': 'photon',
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
    'salesforce': 'salesforce',
    'linkedin': 'linkedin',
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
    'docusign': 'docusign',
    'pandadoc': 'pandadoc',
    'granola': 'granola_mcp',
    'fireflies': 'fireflies',
    'higgsfield': 'higgsfield',
    'comfyui': 'comfyui',
    'cloudinary': 'cloudinary',
    'coinbase': 'coinbase',
    'robinhood': 'robinhood',
    'twelvedata': 'twelve_data',
    'ahrefs': 'ahrefs',
    'sendgrid': 'sendgrid',
    'semrush': 'semrush',
    'customerio': 'customerio',
    'klaviyo': 'klaviyo',
    'attio': 'attio',
    'ashby': 'ashby',
    'indeed': 'indeed',
    'amplitude': 'amplitude',
    'statsig': 'statsig',
    'mixpanel': 'mixpanel',
    'clickhouse': 'clickhouse',
    'algolia': 'algolia',
    'railway': 'railway',
    'turso': 'turso',
    'prisma': 'prisma',
    'unrealengine': 'unrealengine',
    'globalping': 'globalping',
    'greptile': 'greptile',
    'mintlify': 'mintlify',
    'buildkite': 'buildkite',
    'circleci': 'circleci',
    'trivago': 'trivago',
    'alltrails': 'alltrails',
    'context7': 'context7',
    'deepwiki': 'deepwiki',
    'wolfram': 'wolfram',
    'mailchimp': 'mailchimp',
    'quickbooks': 'quickbooks',
    'snowflake': 'snowflake',
    'databricks': 'databricks',
    'pagerduty': 'pagerduty',
    'newrelic': 'newrelic',
    '1password': '1password',
    'bitwarden': 'bitwarden',
    'pipedrive': 'pipedrive',
    'bamboohr': 'bamboohr',
    'workday': 'workday',
    'playwright': 'playwright',
    'tableau': 'tableau',
    'weaviate': 'weaviate',
    'pinecone': 'pinecone',
    'qdrant': 'qdrant',
    'coolify': 'coolify',
    'launchdarkly': 'launchdarkly',
    'greenhouse': 'greenhouse',
    'postmark': 'postmark',
    'smartsheet': 'smartsheet',
    'withings': 'withings',
    'raindrop': 'raindrop',
    'beehiiv': 'beehiiv',
    'gorgias': 'gorgias',
    'semgrep': 'semgrep',
    'gong': 'gong',
  };

  for (final entry in orderedSubstrings.entries) {
    if (fullSquashed.contains(entry.key)) {
      return entry.value;
    }
  }

  // Word-boundary segment matching (adjacent 2-word pairs first, then single
  // segments) against exact aliases and the full 641-icon registry.
  final segments = lower
      .split(RegExp(r'[^a-z0-9]+'))
      .where((s) => s.isNotEmpty)
      .toList();
  for (var i = 0; i + 1 < segments.length; i++) {
    final pair = '${segments[i]}${segments[i + 1]}';
    final pairUnderscore = '${segments[i]}_${segments[i + 1]}';
    if (exactAliases[pair] case final aliased?) return aliased;
    if (kBrandVectorSpecs.containsKey(pair)) return pair;
    if (kBrandVectorSpecs.containsKey(pairUnderscore)) return pairUnderscore;
  }

  const shortSegmentAllowlist = <String, String>{
    'fal': 'fal',
    'exa': 'exa',
    'xai': 'xai',
    'n8n': 'n8n',
    'qq': 'qq',
    'box': 'box',
    'miro': 'miro',
    'plex': 'plex',
    'zoom': 'zoom',
    'line': 'line',
    'meta': 'meta',
    'aws': 'aws',
    'ibm': 'ibm',
    'sap': 'sap',
    'glm': 'zhipu',
    'zai': 'zai',
    'hf': 'huggingface',
    'gmi': 'gmicloud',
    'cal': 'caldotcom',
    'ntfy': 'ntfy',
    'jira': 'jira',
    'neon': 'neon',
    'zoho': 'zoho',
    'odoo': 'odoo',
    'wise': 'wise',
    'xero': 'xero',
    'coda': 'coda',
    'loom': 'loom',
    'okta': 'okta',
    'snyk': 'snyk',
    'uber': 'uber',
    'lyft': 'lyft',
    'brex': 'brex',
    'ynab': 'ynab',
    'ramp': 'ramp',
    'wix': 'wix',
    'ebay': 'ebay',
    'etsy': 'etsy',
    'vk': 'vk',
    'ovh': 'ovh',
    'rss': 'rss',
    'dbt': 'dbt',
    'npm': 'npm',
    'bun': 'bun',
    'v0': 'v0',
    'yi': 'yi',
    'poe': 'poe',
    'amp': 'amp',
    'bfl': 'bfl',
    'mcp': 'mcp',
    'nous': 'nousresearch',
    'teams': 'teams',
    'square': 'square',
    'adobe': 'adobe',
    'monday': 'monday',
    'apollo': 'apollo',
    'gamma': 'gamma',
    'crisp': 'crisp',
    'lever': 'lever',
    'wrike': 'wrike',
    'braze': 'braze',
    'drift': 'drift',
    'brevo': 'brevo',
    'plain': 'plain',
    'close': 'close',
    'front': 'front',
    'parallel': 'parallel',
  };

  // Generic English words that should only match as exact/standalone brand ids
  // (already handled above), never as incidental segments inside another key.
  const genericSegments = <String>{
    'go',
    'kit',
    'make',
    'spark',
    'code',
    'cloud',
    'mail',
    'chat',
    'open',
    'live',
    'flow',
    'data',
    'work',
    'test',
    'auth',
    'plan',
    'free',
    'plus',
    'pro',
    'user',
    'home',
    'api',
    'key',
    'url',
    'token',
    'app',
    'bot',
    'server',
    'gateway',
    'default',
    'local',
    'remote',
    'agent',
    'model',
    'voice',
    'search',
    'web',
    'tool',
    'tools',
  };

  for (final seg in segments) {
    if (genericSegments.contains(seg)) continue;
    if (shortSegmentAllowlist[seg] case final matched?) return matched;
    if (seg.length >= 4) {
      if (exactAliases[seg] case final aliased?) return aliased;
      if (kBrandVectorSpecs.containsKey(seg)) return seg;
    }
  }

  return null;
}

/// Renders a real official brand vector mark inside a styled Studio badge,
/// a user-uploaded custom icon from Wing Companion when configured, or Wing's
/// bundled `assets/connections/catalog.png` for cataloged hosted apps.
class ConnectionBrandMark extends StatelessWidget {
  const ConnectionBrandMark({
    super.key,
    required this.id,
    this.label,
    this.kind,
    this.hostedItem,
    this.size = 38,
    this.allowCustomize = true,
    this.tapToCustomize = false,
  });

  /// Canonical slug, provider ID, platform ID, or env key (e.g. `openai-api`,
  /// `OPENAI_API_KEY`, `openrouter`, `telegram`, `home-assistant`).
  final String id;

  /// Optional human-readable display name used both for secondary brand lookup
  /// and deterministic monogram fallback when no vector logo exists.
  final String? label;
  final AppConnectionKind? kind;
  final AppConnectionItem? hostedItem;
  final double size;

  /// Allows long-pressing the badge to open the custom icon picker when a
  /// [ConnectionCustomIconScope] is present and [size] >= 28.
  final bool allowCustomize;

  /// Allows tapping the badge directly (with a subtle edit indicator when the
  /// plugin is available) on detail headers.
  final bool tapToCustomize;

  factory ConnectionBrandMark.fromItem(
    AppConnectionItem item, {
    Key? key,
    double size = 38,
    bool allowCustomize = true,
    bool tapToCustomize = false,
  }) => ConnectionBrandMark(
    key: key,
    id: item.targetId,
    label: item.name,
    kind: item.kind,
    hostedItem: item.kind == AppConnectionKind.hostedApp ? item : null,
    size: size,
    allowCustomize: allowCustomize,
    tapToCustomize: tapToCustomize,
  );

  @override
  Widget build(BuildContext context) {
    final customScope = ConnectionCustomIconScope.maybeOf(context);
    if (customScope == null) {
      return _buildDefaultMark(context);
    }

    return ListenableBuilder(
      listenable: customScope.store,
      builder: (context, _) {
        final hostId = customScope.server.connectionIdentity;
        final customBytes =
            customScope.store.bytesFor(hostId, id) ??
            (label != null
                ? customScope.store.bytesFor(hostId, label!)
                : null);

        final tokens = WingTokens.of(context);
        final radius = BorderRadius.circular(size * 0.27);
        final Widget visual = customBytes != null && customBytes.isNotEmpty
            ? ExcludeSemantics(
                child: Container(
                  key: ValueKey('custom-brand-icon-$id'),
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: tokens.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.memory(
                    customBytes,
                    width: size,
                    height: size,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => _buildDefaultMark(context),
                  ),
                ),
              )
            : _buildDefaultMark(context);

        final canInteract =
            allowCustomize &&
            size >= 28 &&
            normalizeConnectionIconSlug(id) != null;
        if (!canInteract) return visual;

        void openSheet() => unawaited(
          showConnectionCustomIconSheet(
            context,
            store: customScope.store,
            server: customScope.server,
            id: id,
            label: label,
            kind: kind,
            hostedItem: hostedItem,
          ),
        );

        final showEditPip =
            tapToCustomize &&
            customScope.store.pluginSupportedFor(hostId) != false;
        final decorated = showEditPip
            ? Stack(
                clipBehavior: Clip.none,
                children: [
                  visual,
                  PositionedDirectional(
                    end: -3,
                    bottom: -3,
                    child: ExcludeSemantics(
                      child: Container(
                        width: (size * 0.40).clamp(14.0, 20.0),
                        height: (size * 0.40).clamp(14.0, 20.0),
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: tokens.border),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.edit_outlined,
                          size: (size * 0.24).clamp(9.0, 12.0),
                          color: tokens.onSurface,
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : visual;

        if (tapToCustomize) {
          final display = (label?.trim().isNotEmpty ?? false)
              ? label!.trim()
              : id;
          return Tooltip(
            message: 'Customize $display icon',
            child: Semantics(
              button: true,
              label: 'Customize $display icon',
              child: InkWell(
                borderRadius: radius,
                onTap: openSheet,
                onLongPress: openSheet,
                child: decorated,
              ),
            ),
          );
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: openSheet,
          child: decorated,
        );
      },
    );
  }

  Widget _buildDefaultMark(BuildContext context) {
    // Use Wing's full-color sprite sheet for cataloged hosted apps across both
    // the Connections overview and every hosted-app detail/form screen; for any
    // hosted app outside `catalog.png`, fall through to our offline SVG registry.
    final catalogSlug = hostedItem?.targetId ?? id;
    if (kind == AppConnectionKind.hostedApp &&
        ConnectionMark.hasCatalogLogo(catalogSlug)) {
      final index = _logoIndex[catalogSlug]!;
      final tokens = WingTokens.of(context);
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(size * 0.27),
            border: isDark ? null : Border.all(color: tokens.border),
          ),
          child: SizedBox.square(
            dimension: size * (22 / 30),
            child: FittedBox(
              fit: BoxFit.contain,
              child: Image.asset(
                'assets/connections/catalog.png',
                width: 22,
                height: 22,
                scale: 96 / 22,
                fit: BoxFit.none,
                alignment: Alignment((index % 9) / 4 - 1, (index ~/ 9) - 1.0),
              ),
            ),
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
      double viewBox = 24.0,
    }) => SizedBox.square(
      dimension: iconSize ?? glyphSize,
      child: CustomPaint(
        painter: _SvgGlyphPainter(
          pathData: path,
          color: color,
          fillType: fillType,
          viewBox: viewBox,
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

    // Resolve against the full verified offline SVG vector registry.
    final brandKey = resolveBrandVectorKey(id, label: label);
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
          viewBox: spec.viewBox,
        ),
      );
    }

    // Purposeful themed marks for Hermes built-in plumbing, memory, voice,
    // routing, and gateway entries that have no external brand SVG.
    if (norm.contains('honcho') ||
        norm.contains('hindsight') ||
        norm.contains('openviking')) {
      return badge(
        bg: const Color(0xFF7C3AED),
        child: Icon(
          Icons.psychology_rounded,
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
    if (norm.contains('tenor')) {
      return badge(
        bg: const Color(0xFF007ADD),
        child: Icon(
          Icons.gif_box_rounded,
          color: Colors.white,
          size: glyphSize,
        ),
      );
    }
    if (norm.contains('router') || norm == 'custom' || norm == 'model_api_key') {
      return badge(
        bg: const Color(0xFF0F766E),
        child: Icon(
          Icons.alt_route_rounded,
          color: Colors.white,
          size: glyphSize,
        ),
      );
    }
    if (norm.contains('api_server') || norm.contains('gateway')) {
      return badge(
        bg: const Color(0xFF334155),
        child: Icon(Icons.dns_rounded, color: Colors.white, size: glyphSize),
      );
    }
    if (norm.contains('webhook')) {
      return badge(
        bg: const Color(0xFF475569),
        child: Icon(
          Icons.webhook_rounded,
          color: Colors.white,
          size: glyphSize,
        ),
      );
    }
    if (norm == 'irc' || norm.startsWith('irc_')) {
      return badge(
        bg: const Color(0xFF475569),
        child: Icon(Icons.tag_rounded, color: Colors.white, size: glyphSize),
      );
    }
    if (norm == 'sms') {
      return badge(
        bg: const Color(0xFFF43F5E),
        child: Icon(Icons.sms_rounded, color: Colors.white, size: glyphSize),
      );
    }
    if (norm == 'a2a' || norm == 'raft') {
      return badge(
        bg: const Color(0xFF0284C7),
        child: Icon(Icons.hub_rounded, color: Colors.white, size: glyphSize),
      );
    }
    if (norm.contains('sudo_password') ||
        norm.contains('ephemeral') ||
        norm.contains('prefill') ||
        norm.contains('proxy_token')) {
      return badge(
        bg: const Color(0xFF475569),
        child: Icon(Icons.tune_rounded, color: Colors.white, size: glyphSize),
      );
    }

    // Messaging fallback for unrecognized custom platforms.
    if (kind == AppConnectionKind.messaging) {
      return badge(
        bg: _monogramPaletteColor(label ?? id),
        child: Icon(
          messagingPlatformIcon(norm),
          color: Colors.white,
          size: glyphSize,
        ),
      );
    }

    // Deterministic brand-colored monogram badge for any custom or niche
    // hosted app, MCP server, provider, or tool not in the SVG catalog.
    final displayText = (label != null && label!.trim().isNotEmpty)
        ? label!.trim()
        : id.trim();
    final initials = _monogramInitials(displayText);
    if (initials.isNotEmpty) {
      return _monogramBadge(
        badge: badge,
        label: initials,
        bg: _monogramPaletteColor(displayText),
        size: size,
      );
    }

    // Final safety fallback if both id and label are empty.
    return badge(
      bg: tokens.accent.withValues(alpha: 0.14),
      borderColor: tokens.accent.withValues(alpha: 0.30),
      child: Icon(
        kind == AppConnectionKind.mcpServer
            ? Icons.hub_outlined
            : kind == AppConnectionKind.provider
            ? Icons.auto_awesome_outlined
            : Icons.apps_outlined,
        color: tokens.accent,
        size: glyphSize,
      ),
    );
  }

  static String _monogramInitials(String raw) {
    final cleaned = raw
        .replaceAll(
          RegExp(
            r'(_api_key|_api_url|_base_url|_token|_key|_url|_mcp|-mcp)$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    final words = cleaned
        .split(RegExp(r'[^a-zA-Z0-9]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return '';
    if (words.length >= 2) {
      return '${words[0][0]}${words[1][0]}'.toUpperCase();
    }
    final word = words[0];
    if (word.length >= 2) return word.substring(0, 2).toUpperCase();
    return word.toUpperCase();
  }

  static Color _monogramPaletteColor(String seed) {
    const palette = <Color>[
      Color(0xFF2563EB), // Cobalt
      Color(0xFF7C3AED), // Violet
      Color(0xFF0D9488), // Teal
      Color(0xFFD97706), // Amber
      Color(0xFFE11D48), // Rose
      Color(0xFF4F46E5), // Indigo
      Color(0xFF059669), // Emerald
      Color(0xFF0284C7), // Sky
      Color(0xFFEA580C), // Orange
      Color(0xFF9333EA), // Purple
    ];
    var hash = 0;
    for (final unit in seed.toLowerCase().codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return palette[hash % palette.length];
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
        fontSize: label.length > 1 ? size * 0.38 : size * 0.48,
        fontWeight: FontWeight.w700,
        letterSpacing: label.length > 1 ? -0.3 : 0,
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

/// Shared Studio hero identity card for every detail and configuration screen
/// opened from Connections (AI providers, hosted apps, MCP servers, messaging
/// channels, and sign-in flows). Keeps brand identity, status pill, summary,
/// optional inline detail/status strip, and tonal action footer consistent with
/// the Connections overview.
class ConnectionDetailHeroCard extends StatelessWidget {
  const ConnectionDetailHeroCard({
    super.key,
    required this.leading,
    required this.title,
    this.titleColor,
    this.statusLabel,
    this.statusColor,
    this.statusFilled = true,
    this.subtitle,
    this.detail,
    this.trailing,
    this.body,
    this.actions = const [],
    this.footerMeta,
    this.highlightColor,
    this.surfaceColor,
    this.busyBadge = false,
    this.busySemanticsLabel,
    this.liveRegion = false,
  });

  final Widget leading;
  final String title;
  final Color? titleColor;
  final String? statusLabel;
  final Color? statusColor;
  final bool statusFilled;
  final String? subtitle;
  final String? detail;
  final Widget? trailing;
  final Widget? body;
  final List<Widget> actions;
  final Widget? footerMeta;
  final Color? highlightColor;
  final Color? surfaceColor;
  final bool busyBadge;
  final String? busySemanticsLabel;
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final dark = tokens.brightness == Brightness.dark;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    final hasDetail = detail != null && detail!.isNotEmpty;
    final pillColor = statusColor ?? tokens.muted;

    final badge = busyBadge
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              leading,
              Positioned(
                right: -4,
                bottom: -4,
                child: Semantics(
                  container: true,
                  liveRegion: liveRegion,
                  child: Container(
                    width: 22,
                    height: 22,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: tokens.raised,
                      shape: BoxShape.circle,
                      border: Border.all(color: tokens.border),
                    ),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: tokens.accent,
                      value: reducedMotion ? 0.75 : null,
                      semanticsLabel: busySemanticsLabel,
                    ),
                  ),
                ),
              ),
            ],
          )
        : leading;

    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: WingSpacing.sm,
          runSpacing: WingSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                height: 1.25,
                color: titleColor ?? tokens.onSurface,
              ),
            ),
            if (statusLabel != null && statusLabel!.isNotEmpty)
              AdminStatusPill(
                label: statusLabel!,
                color: pillColor,
                filled: statusFilled,
              ),
          ],
        ),
        if (!largeText && hasSubtitle) ...[
          const SizedBox(height: 3),
          Text(
            subtitle!,
            style: tokens.typography.body.copyWith(
              fontSize: 13.5,
              height: 1.38,
              color: tokens.muted,
            ),
          ),
        ],
      ],
    );

    final effectiveSurface =
        surfaceColor ??
        (highlightColor == null
            ? null
            : highlightColor == tokens.danger
            ? tokens.dangerSurface
            : tokens.warningSurface);
    final effectiveShape = highlightColor == null
        ? null
        : RoundedRectangleBorder(
            borderRadius: WingRadius.card,
            side: BorderSide(color: highlightColor!.withValues(alpha: 0.4)),
          );

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: effectiveSurface,
      shape: effectiveShape,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.all(largeText ? WingSpacing.md : WingSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: largeText
                      ? CrossAxisAlignment.start
                      : CrossAxisAlignment.center,
                  children: [
                    badge,
                    const SizedBox(width: WingSpacing.md),
                    Expanded(child: titleBlock),
                    if (!largeText && trailing != null) ...[
                      const SizedBox(width: WingSpacing.xs),
                      trailing!,
                    ],
                  ],
                ),
                if (largeText && hasSubtitle) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Text(
                    subtitle!,
                    style: tokens.typography.body.copyWith(
                      fontSize: 13,
                      height: 1.35,
                      color: tokens.muted,
                    ),
                  ),
                ],
                if (largeText && trailing != null) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: trailing!,
                  ),
                ],
                if (hasDetail) ...[
                  const SizedBox(height: WingSpacing.sm),
                  Text(
                    detail!,
                    style: tokens.typography.body.copyWith(
                      fontSize: 13,
                      height: 1.4,
                      color: tokens.muted,
                    ),
                  ),
                ],
                if (body case final content?) ...[
                  SizedBox(height: largeText ? WingSpacing.sm : WingSpacing.md),
                  content,
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty || footerMeta != null) ...[
            const Divider(height: 1),
            ColoredBox(
              color: tokens.surface.withValues(alpha: dark ? 0.34 : 0.48),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: largeText ? WingSpacing.md : WingSpacing.lg,
                  vertical: largeText ? WingSpacing.xs : WingSpacing.sm + 2,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (actions.isNotEmpty)
                      Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: WingSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: actions,
                      ),
                    if (footerMeta case final meta?) ...[
                      if (actions.isNotEmpty)
                        const SizedBox(height: WingSpacing.xs + 2),
                      meta,
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Framed subtle inset panel used inside [ConnectionDetailHeroCard.body] for
/// structured runtime/probe/channel metadata without creating nested cards.
class ConnectionDetailInset extends StatelessWidget {
  const ConnectionDetailInset({
    super.key,
    required this.child,
    this.accentColor,
  });

  final Widget child;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final dark = tokens.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: WingSpacing.md,
        vertical: WingSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: accentColor != null
            ? accentColor!.withValues(alpha: dark ? 0.12 : 0.08)
            : tokens.surface.withValues(alpha: dark ? 0.55 : 0.72),
        borderRadius: WingRadius.control,
        border: Border.all(
          color: accentColor != null
              ? accentColor!.withValues(alpha: 0.34)
              : tokens.border.withValues(alpha: 0.7),
        ),
      ),
      child: child,
    );
  }
}

/// Shared breathing skeleton placeholder for Connection detail and list routes.
/// Reserves the real hero card and section card geometry on frame 0 so loading
/// never flashes an empty void.
class ConnectionDetailSkeleton extends StatelessWidget {
  const ConnectionDetailSkeleton({
    super.key,
    this.sectionRows = 2,
    this.showActionFooter = true,
  });

  final int sectionRows;
  final bool showActionFooter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final dark = tokens.brightness == Brightness.dark;
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(WingSpacing.lg),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const StudioSkeletonBar(
                        width: 48,
                        height: 48,
                        radius: 13,
                      ),
                      const SizedBox(width: WingSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            StudioSkeletonLine(
                              style: theme.textTheme.titleMedium,
                              widthFactor: 0.54,
                            ),
                            const SizedBox(height: WingSpacing.xs),
                            StudioSkeletonLine(
                              style: theme.textTheme.bodySmall,
                              widthFactor: 0.82,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (showActionFooter) ...[
                  const Divider(height: 1),
                  ColoredBox(
                    color: tokens.surface.withValues(alpha: dark ? 0.34 : 0.48),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: WingSpacing.lg,
                        vertical: WingSpacing.md,
                      ),
                      child: Row(
                        children: [
                          StudioSkeletonBar(width: 128, height: 34, radius: 6),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (sectionRows > 0) ...[
            const SizedBox(height: WingSpacing.md),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < sectionRows; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(WingSpacing.md),
                      child: Row(
                        children: [
                          const StudioSkeletonBar(
                            width: 34,
                            height: 34,
                            radius: 9,
                          ),
                          const SizedBox(width: WingSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                StudioSkeletonLine(
                                  style: theme.textTheme.titleSmall,
                                  widthFactor: 0.44,
                                ),
                                const SizedBox(height: 4),
                                StudioSkeletonLine(
                                  style: theme.textTheme.bodySmall,
                                  widthFactor: 0.68,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
