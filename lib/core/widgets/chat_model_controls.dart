import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../models/chat_intelligence.dart';
import '../presentation/chat_model_labels.dart';
import '../screens/administration/connection_brand_vectors.dart';
import '../theme/wing_theme.dart';
import 'chat_reasoning_arc.dart';

const _shortEfforts = {
  'none': 'Off',
  'minimal': 'Min',
  'low': 'Low',
  'medium': 'Med',
  'high': 'High',
  'xhigh': 'XHigh',
  'max': 'Max',
  'ultra': 'Ultra',
  'persistent': 'Persist',
};
const _effortBadges = {
  'none': '0',
  'minimal': 'm',
  'low': 'L',
  'medium': 'M',
  'high': 'H',
  'xhigh': 'X',
  'max': '+',
  'ultra': 'U',
  'persistent': 'P',
};

String _shortReasoningLabel(String effort, {required bool compact}) {
  if (compact && effort == 'xhigh') return 'XHi';
  if (compact && effort == 'persistent') return 'Pers';
  return _shortEfforts[effort] ?? reasoningArcFullLabel(effort);
}

/// A small face inside a full touch target; the level menu appears only on intent.
class ChatReasoningControl extends StatelessWidget {
  const ChatReasoningControl({
    required this.effort,
    required this.onChanged,
    required this.choices,
    super.key,
  });
  final String effort;
  final List<String> choices;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Builder(
      builder: (anchor) => StudioButtonPress(
        child: IconButton(
          key: const Key('chat-reasoning-control'),
          style: IconButton.styleFrom(
            minimumSize: const Size(36, 36),
            padding: const EdgeInsets.all(2),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.standard,
          ),
          tooltip: 'Reasoning: ${reasoningArcFullLabel(effort)}',
          onPressed: onChanged == null || choices.isEmpty
              ? null
              : () async {
                  final box = anchor.findRenderObject() as RenderBox;
                  final origin = box.localToGlobal(Offset.zero);
                  final size = MediaQuery.sizeOf(context);
                  final scale = MediaQuery.textScalerOf(context).scale(1);
                  final width = math.min(
                    scale > 1.3 ? 272.0 : 218.0,
                    size.width - 16,
                  );
                  final rowHeight = math.max(50.0, 50 * scale / 1.5);
                  final height = rowHeight * ((choices.length + 3) ~/ 4) + 8;
                  final left = (origin.dx - 8).clamp(
                    8.0,
                    math.max(8.0, size.width - width - 8),
                  );
                  final top = origin.dy >= height + 8
                      ? origin.dy - height - 4
                      : origin.dy + box.size.height + 4;
                  final value = await showDialog<String>(
                    context: context,
                    barrierColor: Colors.transparent,
                    builder: (menuContext) => Stack(
                      children: [
                        Positioned(
                          left: left.toDouble(),
                          top: top.toDouble().clamp(
                            8.0,
                            math.max(8.0, size.height - height - 8),
                          ),
                          width: width,
                          child: Material(
                            key: const Key('reasoning-menu'),
                            elevation: 0,
                            color: tokens.raised,
                            shape: RoundedRectangleBorder(
                              borderRadius: WingRadius.card,
                              side: BorderSide(color: tokens.border),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: FocusTraversalGroup(
                                child: Wrap(
                                  children: [
                                    for (final option in choices)
                                      SizedBox(
                                        width: (width - 8) / 4,
                                        height: rowHeight,
                                        child: Semantics(
                                          selected: option == effort,
                                          label:
                                              'Reasoning ${reasoningArcFullLabel(option)}',
                                          child: Tooltip(
                                            message: reasoningArcFullLabel(
                                              option,
                                            ),
                                            child: StudioButtonPress(
                                              child: TextButton(
                                                key: Key('reasoning-$option'),
                                                autofocus: option == effort,
                                                style: TextButton.styleFrom(
                                                  padding: EdgeInsets.zero,
                                                  minimumSize: const Size(
                                                    48,
                                                    48,
                                                  ),
                                                  foregroundColor:
                                                      option == effort
                                                      ? tokens.accent
                                                      : tokens.onSurface,
                                                  backgroundColor:
                                                      option == effort
                                                      ? tokens.accent
                                                            .withValues(
                                                              alpha: 0.12,
                                                            )
                                                      : Colors.transparent,
                                                  textStyle:
                                                      tokens.typography.label,
                                                ),
                                                onPressed: () => Navigator.pop(
                                                  menuContext,
                                                  option,
                                                ),
                                                child: Text(
                                                  _shortReasoningLabel(
                                                    option,
                                                    compact: scale > 1.3,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                  if (value != null) onChanged?.call(value);
                },
          icon: SizedBox.square(
            dimension: 32,
            child: Stack(
              children: [
                Center(
                  child: CircuitBrainIcon(
                    color: onChanged == null ? tokens.muted : tokens.accent,
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: tokens.raised,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      _effortBadges[effort] ?? '',
                      style: tokens.typography.label.copyWith(
                        fontSize: 10,
                        color: tokens.accent,
                      ),
                    ),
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

class ChatFastControl extends StatelessWidget {
  const ChatFastControl({
    required this.mode,
    required this.onChanged,
    super.key,
  });
  final ChatFastMode mode;
  final ValueChanged<ChatFastMode>? onChanged;
  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final icon = Icon(
      mode.enabled ? Icons.bolt : Icons.bolt_outlined,
      size: 22,
    );
    void toggle() =>
        onChanged?.call(mode.enabled ? ChatFastMode.normal : ChatFastMode.fast);
    final style = TextButton.styleFrom(
      minimumSize: const Size(36, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      foregroundColor: mode.enabled ? tokens.accent : tokens.muted,
      backgroundColor: mode.enabled
          ? tokens.accent.withValues(alpha: 0.12)
          : Colors.transparent,
    );
    return Tooltip(
      message: 'Fast: ${mode.enabled ? 'On' : 'Off'}',
      child: Semantics(
        toggled: mode.enabled,
        label: 'Fast mode',
        child: StudioButtonPress(
          child: TextButton(
            key: const Key('chat-fast-control'),
            onPressed: onChanged == null ? null : toggle,
            style: style,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                Text(
                  mode.enabled ? 'On' : 'Off',
                  style: tokens.typography.label,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Matches Send's held-pointer gesture: preview while sliding, commit on lift.
/// The picker keeps its separate tap menu; this compact face belongs to composer.
class ChatReasoningScrubControl extends StatefulWidget {
  const ChatReasoningScrubControl({
    required this.effort,
    required this.choices,
    required this.onChanged,
    super.key,
  });
  final String effort;
  final List<String> choices;
  final ValueChanged<String>? onChanged;
  @override
  State<ChatReasoningScrubControl> createState() =>
      _ChatReasoningScrubControlState();
}

class _ChatReasoningScrubControlState extends State<ChatReasoningScrubControl>
    with WidgetsBindingObserver {
  final _anchorKey = GlobalKey();
  OverlayEntry? _overlay;
  ReasoningArcController? _arcController;
  RawDialogRoute<void>? _menuRoute;

  List<String> get _efforts => widget.choices;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(ChatReasoningScrubControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effort != widget.effort ||
        !listEquals(oldWidget.choices, widget.choices) ||
        (oldWidget.onChanged == null) != (widget.onChanged == null)) {
      _close();
    }
  }

  @override
  void didChangeMetrics() => _close();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _close();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _close(notify: false);
    super.dispose();
  }

  void _disposeLater(ReasoningArcController? controller) {
    if (controller == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  void _close({bool notify = true}) {
    final hadOpen =
        _overlay != null || _menuRoute != null || _arcController != null;
    _overlay?.remove();
    _overlay?.dispose();
    _overlay = null;
    final route = _menuRoute;
    _menuRoute = null;
    final controller = _arcController;
    _arcController = null;
    if (route != null) {
      HardwareKeyboard.instance.removeHandler(_dismissKey);
      void dismiss() {
        if (route.isActive) route.navigator?.removeRoute(route);
        _disposeLater(controller);
      }

      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => dismiss());
      } else {
        dismiss();
      }
    } else {
      _disposeLater(controller);
    }
    if (notify && hadOpen && mounted) {
      setState(() {});
    }
  }

  bool _dismissKey(KeyEvent event) {
    if (_menuRoute == null ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    _close();
    return true;
  }

  void _openMenu() => _open(interactive: true);

  void _openHeld(LongPressStartDetails details) =>
      _open(initialGlobalPosition: details.globalPosition);

  void _open({
    bool interactive = false,
    bool keyboard = false,
    Offset? initialGlobalPosition,
  }) {
    if (_overlay != null ||
        _menuRoute != null ||
        widget.onChanged == null ||
        _efforts.isEmpty) {
      return;
    }
    final overlay = Overlay.of(context);
    final overlayBox = overlay.context.findRenderObject()! as RenderBox;
    final box = _anchorKey.currentContext!.findRenderObject()! as RenderBox;
    final anchor =
        box.localToGlobal(Offset.zero, ancestor: overlayBox) & box.size;
    final media = MediaQuery.of(context);
    final brightness = WingTokens.of(context).brightness;
    final controller = ReasoningArcController(
      choices: _efforts,
      initialEffort: widget.effort,
      anchor: anchor,
      viewport: overlayBox.size,
      topInset: media.padding.top,
      brightness: brightness,
      tapMode: interactive,
    );
    if (!interactive) {
      final startPoint = initialGlobalPosition == null
          ? anchor.center
          : overlayBox.globalToLocal(initialGlobalPosition);
      controller.beginDrag(startPoint, fromTrigger: true);
    }
    _arcController = controller;
    if (mounted) setState(() {});

    if (interactive) {
      final themes = InheritedTheme.capture(from: context, to: overlay.context);
      final route = RawDialogRoute<void>(
        pageBuilder: (routeContext, _, _) => themes.wrap(
          Focus(
            autofocus: keyboard,
            onKeyEvent: _menuKey,
            child: _buildSelector(routeContext, controller, interactive: true),
          ),
        ),
        barrierColor: Colors.transparent,
        barrierLabel: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        requestFocus: keyboard,
        transitionDuration: Duration.zero,
      );
      _menuRoute = route;
      HardwareKeyboard.instance.addHandler(_dismissKey);
      Navigator.of(context).push(route).then((_) {
        if (identical(_menuRoute, route)) {
          HardwareKeyboard.instance.removeHandler(_dismissKey);
          _menuRoute = null;
          if (identical(_arcController, controller)) {
            _arcController = null;
          }
          controller.dispose();
          if (mounted) setState(() {});
        }
      });
    } else {
      _overlay = OverlayEntry(
        builder: (_) => InheritedTheme.captureAll(
          context,
          Builder(
            builder: (overlayContext) =>
                _buildSelector(overlayContext, controller, interactive: false),
          ),
        ),
      );
      overlay.insert(_overlay!);
    }
    HapticFeedback.selectionClick();
  }

  void _choose(String? selected) {
    final canApply = _overlay != null || _menuRoute != null;
    _close();
    if (canApply &&
        selected != null &&
        selected != widget.effort &&
        _efforts.contains(selected)) {
      widget.onChanged?.call(selected);
    }
  }

  KeyEventResult _menuKey(FocusNode _, KeyEvent event) {
    final controller = _arcController;
    if (controller == null || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
    } else if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      _choose(controller.selectedEffort);
    } else if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final index = _efforts.indexOf(controller.currentEffort);
      final delta = event.logicalKey == LogicalKeyboardKey.arrowDown ? 1 : -1;
      final next = _efforts[(index + delta).clamp(0, _efforts.length - 1)];
      controller.setPreviewEffort(next);
      if (mounted) setState(() {});
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _buildSelector(
    BuildContext context,
    ReasoningArcController controller, {
    required bool interactive,
  }) => ChatReasoningArcOverlay(
    controller: controller,
    interactive: interactive,
    labelFor: _shortReasoningLabel,
    onSelect: _choose,
    onDismiss: _close,
    onDragChanged: () {
      HapticFeedback.selectionClick();
      if (mounted) setState(() {});
    },
  );

  void _move(LongPressMoveUpdateDetails details) {
    final controller = _arcController;
    if (_overlay == null || controller == null) return;
    final overlayBox =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final point = overlayBox.globalToLocal(details.globalPosition);
    if (controller.updateDrag(
      point,
      fromTrigger: true,
      snapImmediate: MediaQuery.disableAnimationsOf(context),
    )) {
      HapticFeedback.selectionClick();
      if (mounted) setState(() {});
    }
  }

  void _release(LongPressEndDetails _) =>
      _choose(_arcController?.selectedEffort);

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final controller = _arcController;
    final isOpen = controller != null;
    final isCancelled = controller?.cancelled == true;
    final displayEffort = isOpen
        ? (controller.selectedEffort ?? widget.effort)
        : widget.effort;
    final liveColor = isCancelled
        ? tokens.danger
        : reasoningArcLevelColor(displayEffort, tokens.brightness);
    return Semantics(
      button: true,
      label: 'Reasoning ${reasoningArcFullLabel(widget.effort)}',
      hint:
          'Tap to choose a level, or hold and slide along the arc, then release. Slide far above to cancel. Keyboard: Down arrow opens levels.',
      onTap: widget.onChanged == null ? null : _openMenu,
      onLongPress: widget.onChanged == null ? null : _openMenu,
      customSemanticsActions: {
        if (widget.onChanged != null)
          for (final effort in _efforts)
            CustomSemanticsAction(label: reasoningArcFullLabel(effort)): () =>
                widget.onChanged?.call(effort),
      },
      child: Focus(
        canRequestFocus: widget.onChanged != null,
        skipTraversal: widget.onChanged == null,
        onKeyEvent: (_, event) {
          if (widget.onChanged != null &&
              event is KeyDownEvent &&
              [
                LogicalKeyboardKey.arrowDown,
                LogicalKeyboardKey.contextMenu,
                LogicalKeyboardKey.enter,
                LogicalKeyboardKey.space,
              ].contains(event.logicalKey)) {
            _open(interactive: true, keyboard: true);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: StudioButtonPress(
          child: GestureDetector(
            key: const Key('composer-reasoning-control'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onChanged == null ? null : _openMenu,
            onLongPressStart: widget.onChanged == null ? null : _openHeld,
            onLongPressMoveUpdate: _move,
            onLongPressEnd: _release,
            onLongPressCancel: _close,
            child: ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: isOpen
                      ? liveColor.withValues(alpha: 0.14)
                      : Colors.transparent,
                  borderRadius: WingRadius.control,
                  border: isOpen
                      ? Border.all(
                          color: liveColor.withValues(alpha: 0.72),
                          width: 1.0,
                        )
                      : null,
                ),
                child: SizedBox(
                  key: _anchorKey,
                  height: 32,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 14,
                          child: CircuitBrainIcon(
                            color: isOpen ? liveColor : tokens.muted,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          compactChatReasoningLabel(displayEffort),
                          style: tokens.typography.label.copyWith(
                            fontSize: 12,
                            height: 1.25,
                            color: isOpen ? liveColor : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Circuit brain stroke artwork, following the existing Lucide icon language.
class CircuitBrainIcon extends StatelessWidget {
  const CircuitBrainIcon({required this.color, super.key});
  final Color color;
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(22),
    painter: _CircuitBrainPainter(color),
  );
}

class _CircuitBrainPainter extends CustomPainter {
  _CircuitBrainPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(12, 5)
      ..cubicTo(12, 1, 6, 1, 6, 5.125)
      ..cubicTo(2, 5, 1, 8.5, 3.477, 10.896)
      ..cubicTo(0, 13, 1, 16, 4.033, 17.484)
      ..cubicTo(3, 23, 12, 24, 12, 18)
      ..close()
      ..moveTo(9, 13)
      ..cubicTo(11, 12.5, 12, 10.5, 12, 9)
      ..moveTo(6.003, 5.125)
      ..lineTo(6.401, 6.5)
      ..moveTo(3.477, 10.896)
      ..lineTo(4.062, 10.5)
      ..moveTo(6, 18)
      ..lineTo(4.033, 17.484)
      ..moveTo(12, 13)
      ..lineTo(16, 13)
      ..moveTo(12, 18)
      ..lineTo(18, 18)
      ..quadraticBezierTo(20, 18, 20, 20)
      ..lineTo(20, 21)
      ..moveTo(12, 8)
      ..lineTo(20, 8)
      ..moveTo(16, 8)
      ..lineTo(16, 5)
      ..quadraticBezierTo(16, 3, 18, 3);
    canvas.drawPath(path, pen);
    for (final point in [
      const Offset(16, 13),
      const Offset(18, 3),
      const Offset(20, 21),
      const Offset(20, 8),
    ]) {
      canvas.drawCircle(point, 0.5, pen);
    }
  }

  @override
  bool shouldRepaint(_CircuitBrainPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Resolves a model ID (and optional provider route/label) to a verified brand
/// vector key in [kBrandVectorSpecs]. Model family takes precedence over
/// aggregator/provider routing (e.g. `anthropic/claude-opus-4` on OpenRouter
/// resolves to `claude`, while an unrecognized local model falls back to its
/// provider such as `ollama`).
String? resolveModelBrandKey({
  required String model,
  String? provider,
  String? providerLabel,
}) {
  final modelMatch = _resolveModelFamilyBrandKey(model);
  if (modelMatch != null) return modelMatch;
  if (provider != null) {
    final providerMatch = _resolveModelProviderBrandKey(provider);
    if (providerMatch != null) return providerMatch;
  }
  if (providerLabel != null) {
    final labelMatch = _resolveModelProviderBrandKey(providerLabel);
    if (labelMatch != null) return labelMatch;
  }
  return null;
}

const _modelFamilyPrefixes = <(List<String>, String)>[
  (['claude'], 'claude'),
  (['gemini', 'gemma'], 'gemini'),
  (['gpt', 'chatgpt', 'codex'], 'openai'),
  (['deepseek'], 'deepseek'),
  (['grok'], 'grok'),
  (
    [
      'mistral',
      'mixtral',
      'codestral',
      'pixtral',
      'devstral',
      'magistral',
      'ministral',
    ],
    'mistral',
  ),
  (['qwen', 'qwq', 'qvq'], 'qwen'),
  (['llama'], 'meta'),
  (['kimi', 'moonshot'], 'kimi'),
  (['glm', 'zhipu'], 'zhipu'),
  (['minimax', 'abab'], 'minimax'),
  (['hermes', 'deephermes'], 'nousresearch'),
  (['step-', 'stepfun'], 'stepfun'),
  (['doubao', 'seed-'], 'doubao'),
  (['command-', 'command'], 'cohere'),
  (['sonar'], 'perplexity'),
  (['nemotron'], 'nvidia'),
  (['nova-'], 'amazon'),
  (['phi-'], 'microsoft'),
  (['jamba'], 'ai21'),
];

const _providerBrandMatches = <(String, String)>[
  ('openrouter', 'openrouter'),
  ('anthropic', 'anthropic'),
  ('claude', 'claude'),
  ('openai', 'openai'),
  ('chatgpt', 'openai'),
  ('codex', 'openai'),
  ('gemini', 'gemini'),
  ('antigravity', 'gemini'),
  ('googleai', 'gemini'),
  ('vertex', 'vertex'),
  ('google', 'gemini'),
  ('deepseek', 'deepseek'),
  ('mistral', 'mistral'),
  ('xai', 'grok'),
  ('grok', 'grok'),
  ('qwen', 'qwen'),
  ('dashscope', 'qwen'),
  ('alibaba', 'alibaba'),
  ('metallama', 'meta'),
  ('meta', 'meta'),
  ('kimi', 'kimi'),
  ('moonshot', 'kimi'),
  ('zhipu', 'zhipu'),
  ('zai', 'zai'),
  ('minimax', 'minimax'),
  ('nousresearch', 'nousresearch'),
  ('nous', 'nousresearch'),
  ('cohere', 'cohere'),
  ('perplexity', 'perplexity'),
  ('nvidia', 'nvidia'),
  ('ollama', 'ollama'),
  ('lmstudio', 'lmstudio'),
  ('bedrock', 'bedrock'),
  ('amazon', 'amazon'),
  ('azure', 'azureai'),
  ('githubcopilot', 'githubcopilot'),
  ('copilot', 'githubcopilot'),
  ('huggingface', 'huggingface'),
  ('groq', 'groq'),
  ('fireworks', 'fireworks'),
  ('together', 'together'),
  ('cerebras', 'cerebras'),
  ('sambanova', 'sambanova'),
  ('stepfun', 'stepfun'),
  ('doubao', 'doubao'),
  ('bytedance', 'doubao'),
  ('microsoft', 'microsoft'),
  ('ai21', 'ai21'),
];

final _openaiReasoningSeriesPattern = RegExp(r'^o[134]($|[-._])');
final _nonAlnumPattern = RegExp(r'[^a-z0-9]');

String? _resolveModelFamilyBrandKey(String rawModel) {
  final normalized = rawModel.trim().toLowerCase();
  if (normalized.isEmpty || normalized == 'model') return null;

  final parts = normalized
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .toList();
  final modelSlug = parts.isEmpty ? normalized : parts.last;

  if (_openaiReasoningSeriesPattern.hasMatch(modelSlug)) return 'openai';
  for (final (prefixes, brand) in _modelFamilyPrefixes) {
    for (final prefix in prefixes) {
      if (prefix == 'command'
          ? modelSlug == prefix
          : modelSlug.startsWith(prefix)) {
        return brand;
      }
    }
  }
  return parts.length > 1 ? _resolveModelProviderBrandKey(parts.first) : null;
}

String? _resolveModelProviderBrandKey(String rawProvider) {
  final squashed = rawProvider.trim().toLowerCase().replaceAll(
    _nonAlnumPattern,
    '',
  );
  if (squashed.isEmpty) return null;
  for (final (token, brand) in _providerBrandMatches) {
    if (squashed.contains(token) && kBrandVectorSpecs.containsKey(brand)) {
      return brand;
    }
  }
  return null;
}

/// Compact model brand glyph for the composer message box. Uses the shared
/// offline [kBrandVectorSpecs] registry and falls back to [Icons.memory_rounded]
/// when neither the model family nor provider maps to a known brand mark.
class ModelBrandIcon extends StatelessWidget {
  const ModelBrandIcon({
    required this.model,
    this.provider,
    this.providerLabel,
    this.size = 15,
    this.enabled = true,
    super.key,
  });

  final String model;
  final String? provider;
  final String? providerLabel;
  final double size;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final brandKey = resolveModelBrandKey(
      model: model,
      provider: provider,
      providerLabel: providerLabel,
    );
    final spec = brandKey == null ? null : kBrandVectorSpecs[brandKey];
    if (spec == null) {
      return Icon(
        Icons.memory_rounded,
        key: const ValueKey('model-brand-fallback'),
        size: size - 1,
      );
    }

    final tokens = WingTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final Gradient? gradient = brandKey == 'gemini' && enabled
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF4285F4), Color(0xFF8E6BF6)],
          )
        : null;
    final Color glyphColor;
    if (!enabled) {
      glyphColor = tokens.muted.withValues(alpha: 0.55);
    } else if (spec.darkBorder || spec.background.computeLuminance() < 0.06) {
      glyphColor = tokens.onSurface.withValues(alpha: 0.86);
    } else if (isDark && spec.background.computeLuminance() < 0.12) {
      glyphColor = Color.lerp(spec.background, Colors.white, 0.28)!;
    } else if (!isDark && spec.background.computeLuminance() > 0.65) {
      glyphColor = Color.lerp(spec.background, Colors.black, 0.24)!;
    } else {
      glyphColor = spec.background;
    }

    return SizedBox.square(
      key: ValueKey('model-brand-$brandKey'),
      dimension: size,
      child: CustomPaint(
        painter: BrandVectorGlyphPainter(
          pathData: spec.path,
          color: glyphColor,
          gradient: gradient,
          fillType: spec.evenOdd ? PathFillType.evenOdd : PathFillType.nonZero,
          viewBox: spec.viewBox,
        ),
      ),
    );
  }
}
