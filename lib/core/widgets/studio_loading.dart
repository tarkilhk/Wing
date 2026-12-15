import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/wing_theme.dart';

/// Wing's three feathers keep their shape while a quiet highlight passes across.
class StudioLoading extends StatefulWidget {
  const StudioLoading({
    super.key,
    required this.label,
    this.size = 24,
    this.color,
    this.initialPhase,
  });

  final String label;
  final double size;
  final Color? color;
  final double? initialPhase;

  @override
  State<StudioLoading> createState() => _StudioLoadingState();
}

/// Static brand artwork, independent of work or loading state.
class StudioWingMark extends StatelessWidget {
  const StudioWingMark({super.key, this.size = 28});
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: _WingGlyph(
      label: 'Wing',
      size: size,
      color: Theme.of(context).colorScheme.primary,
      pulse: const AlwaysStoppedAnimation<double>(0),
      animate: false,
    ),
  );
}

/// Static 24×24 monochrome three-feather Wing mark for inline icons.
class WingMarkIcon extends StatelessWidget {
  const WingMarkIcon({super.key, this.size = 14, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _Feathers(
      color:
          color ??
          IconTheme.of(context).color ??
          Theme.of(context).colorScheme.primary,
      pulse: const AlwaysStoppedAnimation<double>(0),
      animate: false,
    ),
  );
}

/// A Wing-only mark for confirmed work. Callers render non-working states
/// separately; the conversation pulse takes priority over nested work.
class StudioWorkingIndicator extends StatefulWidget {
  const StudioWorkingIndicator({
    super.key,
    required this.label,
    required this.color,
    this.size = 18,
    this.conversation = false,
  }) : _independent = false;

  /// Separate roster/card work has its own status, not a nested conversation cue.
  const StudioWorkingIndicator.independent({
    super.key,
    required this.label,
    required this.color,
    this.size = 18,
  }) : conversation = false,
       _independent = true;
  final bool _independent;
  final bool conversation;
  final String label;
  final Color color;
  final double size;
  @override
  State<StudioWorkingIndicator> createState() => _StudioWorkingIndicatorState();
}

class _StudioWorkingIndicatorState extends State<StudioWorkingIndicator> {
  final _identity = Object();
  _LoadingPresentation? _presentation;
  void _report() {
    if (widget._independent) {
      _presentation?.work(_identity, false);
      _presentation = null;
      return;
    }
    final next = _LoadingPresentation.of(context);
    if (!identical(next, _presentation)) {
      _presentation?.work(_identity, false);
      _presentation = next;
    }
    next.work(
      _identity,
      (ModalRoute.isCurrentOf(context) ?? true) &&
          TickerMode.valuesOf(context).enabled,
      conversation: widget.conversation,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _report();
  }

  @override
  void didUpdateWidget(StudioWorkingIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _report();
  }

  @override
  void dispose() {
    _presentation?.work(_identity, false);
    super.dispose();
  }

  Widget _glyph(bool selected) => SizedBox.square(
    dimension: widget.size,
    child: selected && (ModalRoute.isCurrentOf(context) ?? true)
        ? StudioLoading(
            label: widget.label,
            color: widget.color,
            size: widget.size,
          )
        : widget.conversation || widget._independent
        ? _WingGlyph(
            label: widget.label,
            size: widget.size,
            color: widget.color,
            pulse: const AlwaysStoppedAnimation<double>(0),
            animate: false,
          )
        : const SizedBox.shrink(),
  );
  @override
  Widget build(BuildContext context) => widget._independent
      ? _glyph(true)
      : ValueListenableBuilder<_LoadingState>(
          valueListenable: _presentation!,
          builder: (_, state, _) => _glyph(
            identical(state.work, _identity) &&
                !(state.headerLabel != null && state.slot != null),
          ),
        );
}

class _StudioLoadingState extends State<StudioLoading>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    value: widget.initialPhase == null ? 0.0 : widget.initialPhase! % 1.0,
  );
  bool _animate = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        !MediaQuery.disableAnimationsOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (_animate) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _WingGlyph(
    label: widget.label,
    size: widget.size,
    color: widget.color,
    pulse: _pulse,
    animate: _animate,
  );
}

/// Animated and covered conversation states share the exact same Wing artwork.
class _WingGlyph extends StatelessWidget {
  const _WingGlyph({
    required this.label,
    required this.size,
    required this.color,
    required this.pulse,
    required this.animate,
  });
  final String label;
  final double size;
  final Color? color;
  final Animation<double> pulse;
  final bool animate;
  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    label: label,
    child: ExcludeSemantics(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: size,
            child: CustomPaint(
              painter: _Feathers(
                color: color ?? Theme.of(context).colorScheme.primary,
                pulse: pulse,
                animate: animate,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Feathers extends CustomPainter {
  _Feathers({required this.color, required this.pulse, required this.animate})
    : super(repaint: animate ? pulse : null);

  final Color color;
  final Animation<double> pulse;
  final bool animate;
  // Canonical paths from assets/icon/wing.svg and Android ic_stat_wing.
  static final _shapes = [
    Path()
      ..moveTo(2.8, 17.8)
      ..cubicTo(5, 9, 17, 8, 22, 2)
      ..cubicTo(22, 9, 9, 10, 2.8, 17.8)
      ..close(),
    Path()
      ..moveTo(2.4, 20.4)
      ..cubicTo(7, 12.6, 16, 13, 20.3, 9.4)
      ..cubicTo(18.3, 16, 9, 14.8, 2.4, 20.4)
      ..close(),
    Path()
      ..moveTo(2, 22)
      ..cubicTo(6, 16.8, 12.2, 18.3, 16.3, 15.6)
      ..cubicTo(14.2, 22, 7.3, 18.8, 2, 22)
      ..close(),
  ];

  static final _mark = Path()
    ..addPath(_shapes[0], Offset.zero)
    ..addPath(_shapes[1], Offset.zero)
    ..addPath(_shapes[2], Offset.zero);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width, size.height) / 24;
    canvas.save();
    canvas.translate(
      (size.width - 24 * scale) / 2,
      (size.height - 24 * scale) / 2,
    );
    canvas.scale(scale);
    if (!animate) {
      canvas.drawPath(_mark, Paint()..color = color);
    } else {
      for (var i = 0; i < _shapes.length; i++) {
        final opacity =
            .70 +
            .30 * (.5 - .5 * math.cos(2 * math.pi * (pulse.value - i * .145)));
        canvas.drawPath(
          _shapes[i],
          Paint()..color = color.withValues(alpha: opacity),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Feathers oldDelegate) =>
      color != oldDelegate.color || animate != oldDelegate.animate;
}

/// The presentation belongs to a page Scaffold or an explicit modal frame.
/// Weak Scaffold keys keep independent pages isolated without an app-wide ledger.
final _pagePresentations = Expando<_LoadingPresentation>();

class _LoadingState {
  const _LoadingState({
    this.headerLabel,
    this.slot,
    this.work,
    this.slotHeld = false,
  });
  final String? headerLabel;
  final Object? slot, work;
  final bool slotHeld;
}

class _LoadingPresentation extends ValueNotifier<_LoadingState> {
  _LoadingPresentation() : super(const _LoadingState());
  final _operations = <Object, String>{};
  final _slots = <Object>{};
  final _slotCenters = <Object, Offset? Function()>{};
  final _flightHolds = <Object>{};
  final _works = <Object, bool>{};
  Object? _activeFlightId;
  VoidCallback? _activeFlightCancel;
  double? _handoffPhase;
  bool _queued = false, _disposed = false;

  static _LoadingPresentation of(BuildContext context) {
    final frame = context
        .dependOnInheritedWidgetOfExactType<_LoadingFrameScope>();
    if (frame != null) return frame.presentation;
    final page = Scaffold.of(context);
    return _pagePresentations[page] ??= _LoadingPresentation();
  }

  static _LoadingPresentation? maybeOf(BuildContext context) {
    final frame = context
        .dependOnInheritedWidgetOfExactType<_LoadingFrameScope>();
    if (frame != null) return frame.presentation;
    final page = Scaffold.maybeOf(context);
    if (page == null) return null;
    return _pagePresentations[page] ??= _LoadingPresentation();
  }

  bool get hasActiveOperation => _operations.isNotEmpty;

  bool get hasActiveSlot => !_disposed && _slots.isNotEmpty;

  bool get isSlotCurrentlyShowing =>
      value.headerLabel != null && value.slot != null && !value.slotHeld;

  void claimFlight(Object identity, VoidCallback cancel) {
    if (_disposed) return;
    if (!identical(_activeFlightId, identity)) {
      final previousCancel = _activeFlightCancel;
      _activeFlightId = identity;
      _activeFlightCancel = cancel;
      previousCancel?.call();
    } else {
      _activeFlightCancel = cancel;
    }
  }

  void releaseFlight(Object identity) {
    if (identical(_activeFlightId, identity)) {
      _activeFlightId = null;
      _activeFlightCancel = null;
    }
  }

  double? takeHandoffPhase() {
    final phase = _handoffPhase;
    _handoffPhase = null;
    return phase;
  }

  Offset? activeSlotCenter() {
    if (_disposed) return null;
    final active = value.slot ?? _slots.firstOrNull;
    if (active == null) return null;
    return _slotCenters[active]?.call();
  }

  void holdSlotForFlight(
    Object identity,
    bool active, {
    double? handoffPhase,
  }) {
    if (_disposed) return;
    if (!active && handoffPhase != null) {
      _handoffPhase = handoffPhase % 1.0;
    }
    final changed = active
        ? _flightHolds.add(identity)
        : _flightHolds.remove(identity);
    if (changed) _publish();
  }

  void report(Object operation, String? label) {
    if (_disposed || _operations[operation] == label) return;
    if (label == null) {
      _operations.remove(operation);
    } else {
      _operations[operation] = label;
    }
    _publish();
  }

  void slot(
    Object identity,
    bool present, {
    Offset? Function()? center,
  }) {
    if (_disposed) return;
    if (present && center != null) {
      _slotCenters[identity] = center;
    } else if (!present) {
      _slotCenters.remove(identity);
    }
    _register(_slots, identity, present);
  }

  void work(Object identity, bool present, {bool conversation = false}) {
    if (_disposed) return;
    if (!present) {
      if (_works.remove(identity) != null) _publish();
    } else if (_works[identity] != conversation) {
      _works[identity] = conversation;
      _publish();
    }
  }

  void _register(Set<Object> entries, Object identity, bool present) {
    if (_disposed) return;
    if (present ? entries.add(identity) : entries.remove(identity)) _publish();
  }

  void _publish() {
    if (_queued) return;
    _queued = true;
    // Sibling header/body changes are published together after build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!_disposed) {
        value = _LoadingState(
          headerLabel: _operations.values.firstOrNull,
          slot: _slots.firstOrNull,
          work:
              _works.entries.where((entry) => entry.value).firstOrNull?.key ??
              _works.keys.firstOrNull,
          slotHeld: _flightHolds.isNotEmpty,
        );
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    final activeCancel = _activeFlightCancel;
    _activeFlightId = null;
    _activeFlightCancel = null;
    _operations.clear();
    _slots.clear();
    _slotCenters.clear();
    _flightHolds.clear();
    _works.clear();
    activeCancel?.call();
    super.dispose();
  }
}

/// Gives a modal or an immersive page its own loading lifetime and header slot.
class StudioLoadingFrame extends StatefulWidget {
  const StudioLoadingFrame({super.key, required this.child});
  final Widget child;
  @override
  State<StudioLoadingFrame> createState() => _StudioLoadingFrameState();
}

class _StudioLoadingFrameState extends State<StudioLoadingFrame> {
  final _presentation = _LoadingPresentation();
  @override
  void dispose() {
    _presentation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _LoadingFrameScope(
    presentation: _presentation,
    child: _LoadingScope(active: false, child: widget.child),
  );
}

class _LoadingFrameScope extends InheritedWidget {
  const _LoadingFrameScope({required this.presentation, required super.child});
  final _LoadingPresentation presentation;
  @override
  bool updateShouldNotify(_LoadingFrameScope oldWidget) =>
      presentation != oldWidget.presentation;
}

/// A fixed header compartment; its width stays reserved when the page is ready.
class StudioLoadingSlot extends StatefulWidget {
  const StudioLoadingSlot({super.key, this.height = 48});
  final double height;
  @override
  State<StudioLoadingSlot> createState() => _StudioLoadingSlotState();
}

class _StudioLoadingSlotState extends State<StudioLoadingSlot> {
  final _identity = Object();
  final _centerKey = GlobalKey();
  _LoadingPresentation? _presentation;

  Offset? _globalCenter() {
    final render = _centerKey.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize || !render.attached) {
      return null;
    }
    return render.localToGlobal(render.size.center(Offset.zero));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _LoadingPresentation.of(context);
    if (!identical(next, _presentation)) {
      _presentation?.slot(_identity, false);
      _presentation = next;
    }
    next.slot(
      _identity,
      (ModalRoute.isCurrentOf(context) ?? true) &&
          TickerMode.valuesOf(context).enabled,
      center: _globalCenter,
    );
  }

  @override
  void dispose() {
    _presentation?.slot(_identity, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const ValueKey('studio-loading-slot'),
    width: 32,
    height: widget.height,
    child: Center(
      key: _centerKey,
      child: ValueListenableBuilder<_LoadingState>(
        valueListenable: _presentation!,
        builder: (_, state, _) =>
            state.headerLabel == null ||
                state.slotHeld ||
                !identical(state.slot, _identity) ||
                !(ModalRoute.isCurrentOf(context) ?? true)
            ? const SizedBox.shrink()
            : Tooltip(
                message: state.headerLabel!,
                child: StudioLoading(
                  label: state.headerLabel!,
                  size: 18,
                  initialPhase: _presentation!.takeHandoffPhase(),
                ),
              ),
      ),
    ),
  );
}

/// Reports page loading to its header without painting over or moving content.
class StudioPageLoading extends StatefulWidget {
  const StudioPageLoading({
    super.key,
    required this.active,
    required this.label,
    required this.child,
  });
  const StudioPageLoading.waiting({super.key, required this.label})
    : active = true,
      child = const SizedBox.shrink();
  final bool active;
  final String label;
  final Widget child;
  @override
  State<StudioPageLoading> createState() => _StudioPageLoadingState();
}

class _StudioPageLoadingState extends State<StudioPageLoading> {
  final _operation = Object();
  _LoadingPresentation? _presentation;
  void _report() {
    if (!widget.active) {
      _presentation?.report(_operation, null);
      _presentation = null;
      return;
    }
    final next = _LoadingPresentation.of(context);
    if (!identical(next, _presentation)) {
      _presentation?.report(_operation, null);
      _presentation = next;
    }
    _presentation!.report(_operation, widget.label);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _report();
  }

  @override
  void didUpdateWidget(StudioPageLoading oldWidget) {
    super.didUpdateWidget(oldWidget);
    _report();
  }

  @override
  void dispose() {
    _presentation?.report(_operation, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _StudioSkeletonPulseScope.maybeOf(context) != null
      ? widget.child
      : _StudioSkeletonPulseHost(child: widget.child);
}

/// Synchronizes one slow breathing pulse across all mounted skeleton bars on a
/// page and stops its ticker the instant the last placeholder unmounts.
class _StudioSkeletonPulseHost extends StatefulWidget {
  const _StudioSkeletonPulseHost({required this.child});
  final Widget child;
  @override
  State<_StudioSkeletonPulseHost> createState() =>
      _StudioSkeletonPulseHostState();
}

class _StudioSkeletonPulseHostState extends State<_StudioSkeletonPulseHost>
    with SingleTickerProviderStateMixin {
  static const _cycle = Duration(milliseconds: 1600);
  AnimationController? _pulse;
  int _subscribers = 0;
  bool _canAnimate = false;

  AnimationController _ensureController() => _pulse ??= AnimationController(
    vsync: this,
    duration: _cycle,
  );

  Animation<double> get pulse => _ensureController();

  void attach() {
    _subscribers++;
    _sync();
  }

  void detach() {
    if (_subscribers > 0) _subscribers--;
    _sync();
  }

  void _sync() {
    final controller = _pulse;
    if (_subscribers > 0 && _canAnimate) {
      final active = _ensureController();
      if (!active.isAnimating) active.repeat();
    } else if (controller != null && controller.isAnimating) {
      controller.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next =
        !MediaQuery.disableAnimationsOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (next != _canAnimate) {
      _canAnimate = next;
      _sync();
    }
  }

  @override
  void dispose() {
    _pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _StudioSkeletonPulseScope(
    host: this,
    animating: _canAnimate,
    child: widget.child,
  );
}

class _StudioSkeletonPulseScope extends InheritedWidget {
  const _StudioSkeletonPulseScope({
    required this.host,
    required this.animating,
    required super.child,
  });

  final _StudioSkeletonPulseHostState host;
  final bool animating;

  static _StudioSkeletonPulseScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StudioSkeletonPulseScope>();

  @override
  bool updateShouldNotify(_StudioSkeletonPulseScope oldWidget) =>
      host != oldWidget.host || animating != oldWidget.animating;
}

/// Wing's single shared loading placeholder bar. Reserves the exact final
/// geometry while breathing slowly in unison with sibling placeholders on the
/// page, and settles to a static neutral bar under reduced motion or when a
/// route is covered.
class StudioSkeletonBar extends StatefulWidget {
  const StudioSkeletonBar({
    super.key,
    required this.height,
    this.width,
    this.widthFactor,
    this.radius = 4,
  });

  final double height;
  final double? width;
  final double? widthFactor;
  final double radius;

  /// Alpha range used during the synchronized breathing pulse.
  static const double minAlpha = 0.30;
  static const double maxAlpha = 0.68;
  static const double staticAlpha = 0.48;

  static double alphaForPhase(double phase) =>
      minAlpha +
      (maxAlpha - minAlpha) * (0.5 - 0.5 * math.cos(2 * math.pi * phase));

  @override
  State<StudioSkeletonBar> createState() => _StudioSkeletonBarState();
}

class _StudioSkeletonBarState extends State<StudioSkeletonBar>
    with SingleTickerProviderStateMixin {
  _StudioSkeletonPulseHostState? _host;
  AnimationController? _fallbackPulse;
  bool _animate = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = _StudioSkeletonPulseScope.maybeOf(context);
    final nextHost = scope?.host;
    if (!identical(_host, nextHost)) {
      _host?.detach();
      _host = nextHost;
      _host?.attach();
    }
    if (_host != null) {
      _animate = scope!.animating;
      _fallbackPulse?.stop();
    } else {
      _animate =
          !MediaQuery.disableAnimationsOf(context) &&
          (ModalRoute.isCurrentOf(context) ?? true) &&
          TickerMode.valuesOf(context).enabled;
      if (_animate) {
        final local = _fallbackPulse ??= AnimationController(
          vsync: this,
          duration: _StudioSkeletonPulseHostState._cycle,
        );
        if (!local.isAnimating) local.repeat();
      } else {
        _fallbackPulse?.stop();
      }
    }
  }

  @override
  void dispose() {
    _host?.detach();
    _fallbackPulse?.dispose();
    super.dispose();
  }

  Widget _box(Color color) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(widget.radius),
    ),
    child: SizedBox(width: widget.width ?? double.infinity, height: widget.height),
  );

  @override
  Widget build(BuildContext context) {
    final baseColor = WingTokens.of(context).border;
    final pulse = _host?.pulse ?? _fallbackPulse;
    final Widget bar = _animate && pulse != null
        ? RepaintBoundary(
            child: AnimatedBuilder(
              animation: pulse,
              builder: (context, _) => _box(
                baseColor.withValues(
                  alpha: StudioSkeletonBar.alphaForPhase(pulse.value),
                ),
              ),
            ),
          )
        : _box(baseColor.withValues(alpha: StudioSkeletonBar.staticAlpha));
    return ExcludeSemantics(
      child: widget.widthFactor != null
          ? Align(
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: widget.widthFactor,
                child: bar,
              ),
            )
          : bar,
    );
  }
}

/// A [StudioSkeletonBar] sized to a text style's line box so normal and
/// enlarged text scales reserve the exact settled row height.
class StudioSkeletonLine extends StatelessWidget {
  const StudioSkeletonLine({
    super.key,
    required this.style,
    required this.widthFactor,
    this.semanticsLabel,
  });

  final TextStyle? style;
  final double widthFactor;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final fontSize =
        style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 14;
    final barHeight = (MediaQuery.textScalerOf(context).scale(fontSize) * 0.62)
        .clamp(10.0, 26.0);
    final line = SizedBox(
      width: double.infinity,
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: Text('M', maxLines: 1, style: style),
          ),
          StudioSkeletonBar(height: barHeight, widthFactor: widthFactor),
        ],
      ),
    );
    if (semanticsLabel == null) return ExcludeSemantics(child: line);
    return Semantics(
      label: semanticsLabel,
      excludeSemantics: true,
      child: line,
    );
  }
}

/// Availability admits a page pulse; nested regions share the outer operation.
class StudioLoadingRegion extends StatelessWidget {
  const StudioLoadingRegion({
    super.key,
    required this.busy,
    required this.available,
    required this.label,
    required this.child,
  });
  final bool busy, available;
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final inherited = _LoadingScope.maybeOf(context);
    final blocked = busy && !available;
    return StudioPageLoading(
      active: blocked && !inherited,
      label: label,
      child: _LoadingScope(active: blocked || inherited, child: child),
    );
  }
}

class _LoadingScope extends InheritedWidget {
  const _LoadingScope({required this.active, required super.child});
  final bool active;
  static bool maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_LoadingScope>()?.active ??
      false;
  @override
  bool updateShouldNotify(_LoadingScope oldWidget) =>
      active != oldWidget.active;
}

/// Retains Android's refresh gesture by opening space above the content where
/// the borderless Wing mark fades in and pulses while held, then launches along
/// a straight 1-DOF rubber-band trajectory into the top-right header Wing slot.
class StudioRefresh extends StatefulWidget {
  const StudioRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    required this.available,
    this.label = 'Refreshing',
    this.enabled = true,
  });

  final RefreshCallback onRefresh;
  final Widget child;
  final String label;
  final bool available;
  final bool enabled;

  @override
  State<StudioRefresh> createState() => _StudioRefreshState();
}

/// Pure 1-DOF Newtonian rubber-band physics along the straight movement axis:
///   x'' = -omega^2 * x - 2 * zeta * omega * v - c2 * |v| * v
/// Starts at rest at x(0) = -distance, launches toward x = 0 (header slot),
/// overshoots cleanly past the slot within the available margin, and oscillates
/// back and forth with strictly decreasing velocity (dE/dt <= 0) until settled.
class _RubberBandFlightSim {
  _RubberBandFlightSim({
    required this.distance,
    required this.c2,
  }) : _x = -distance;

  // Approved motion profile: Wider overshoot + Light bounciness + 1.1x tempo.
  static const double omega = 23.5 * 1.1; // 25.85 rad/s
  static const double _k = omega * omega;
  static const double _zeta = 0.17;
  static const double _c1 = 2.0 * _zeta * omega;
  static const double baseC2 = 0.0242 * 0.80; // 0.01936
  static const double nominalOvershoot = 16.0;
  static const double _dtStep = 1.0 / 960.0;
  static const double maxDurationSec = 1.2;

  final double distance;
  final double c2;

  double _x;
  double _v = 0.0;
  double _elapsed = 0.0;
  bool _crossed = false;
  double? _firstCrossSec;
  bool _done = false;

  double get position => _done ? 0.0 : _x;
  bool get crossed => _crossed;
  double? get firstCrossSec => _firstCrossSec;
  bool get done => _done;
  double get elapsed => _elapsed;

  double _accel(double x, double v) => -_k * x - _c1 * v - c2 * v.abs() * v;

  void stepTo(double targetSec) {
    if (_done) return;
    final clamped = targetSec.clamp(0.0, maxDurationSec);
    while (_elapsed + 1e-6 < clamped) {
      final h = math.min(_dtStep, clamped - _elapsed);
      final k1x = _v;
      final k1v = _accel(_x, _v);
      final k2x = _v + 0.5 * h * k1v;
      final k2v = _accel(_x + 0.5 * h * k1x, _v + 0.5 * h * k1v);
      final k3x = _v + 0.5 * h * k2v;
      final k3v = _accel(_x + 0.5 * h * k2x, _v + 0.5 * h * k2v);
      final k4x = _v + h * k3v;
      final k4v = _accel(_x + h * k3x, _v + h * k3v);
      _x += (h / 6.0) * (k1x + 2.0 * k2x + 2.0 * k3x + k4x);
      _v += (h / 6.0) * (k1v + 2.0 * k2v + 2.0 * k3v + k4v);
      _elapsed += h;
      if (!_crossed && _x >= 0.0) {
        _crossed = true;
        _firstCrossSec = _elapsed;
      }
      if (_crossed &&
          ((_x.abs() < 0.35 && _v.abs() < 12.0) || _elapsed >= maxDurationSec)) {
        _x = 0.0;
        _v = 0.0;
        _done = true;
        break;
      }
    }
  }
}

/// Shared resolved geometry and paint inputs for a 1-DOF rubber-band flight
/// into the active header [StudioLoadingSlot].
class _WingFlightPlan {
  const _WingFlightPlan({
    required this.overlay,
    required this.endLocal,
    required this.unitAxis,
    required this.distance,
    required this.c2,
    required this.accent,
  });

  final OverlayState overlay;
  final Offset endLocal;
  final Offset unitAxis;
  final double distance;
  final double c2;
  final Color accent;
}

typedef _WingFlightGlyphBuilder =
    Widget Function(
      BuildContext context, {
      required Offset position,
      required double elapsedSec,
      required double pulsePhase,
      required double opacity,
      required Color accent,
    });

/// Handle returned by [_launchWingFlight] so widget owners (such as
/// [StudioRefresh]) can cancel an in-flight overlay cleanly on dispose.
class _WingFlightHandle {
  _WingFlightHandle(this._cancel);

  final void Function({bool releaseHold, double? handoffPhase}) _cancel;
  bool _active = true;

  bool get isActive => _active;

  void _markClosed() {
    _active = false;
  }

  void cancel({bool releaseHold = true, double? handoffPhase}) {
    if (!_active) return;
    _active = false;
    _cancel(releaseHold: releaseHold, handoffPhase: handoffPhase);
  }
}

Offset? _globalCenterOfKey(GlobalKey key) {
  final render = key.currentContext?.findRenderObject();
  if (render is! RenderBox || !render.hasSize || !render.attached) {
    return null;
  }
  return render.localToGlobal(render.size.center(Offset.zero));
}

Offset? _globalCenterOfContext(BuildContext context) {
  final render = context.findRenderObject();
  if (render is! RenderBox || !render.hasSize || !render.attached) {
    return null;
  }
  return render.localToGlobal(render.size.center(Offset.zero));
}

_WingFlightPlan? _resolveWingFlightPlan(
  BuildContext context, {
  required Offset? startGlobal,
  required _LoadingPresentation? presentation,
}) {
  if (MediaQuery.disableAnimationsOf(context) ||
      !TickerMode.valuesOf(context).enabled) {
    return null;
  }
  final endGlobal = presentation?.activeSlotCenter();
  final overlay = Overlay.maybeOf(context);
  if (startGlobal == null || endGlobal == null || overlay == null) {
    return null;
  }
  final overlayRender = overlay.context.findRenderObject();
  if (overlayRender is! RenderBox || !overlayRender.hasSize) {
    return null;
  }
  final startLocal = overlayRender.globalToLocal(startGlobal);
  final endLocal = overlayRender.globalToLocal(endGlobal);
  final delta = endLocal - startLocal;
  final distance = delta.distance;
  if (distance < 8.0) return null;

  final unit = delta / distance;
  // Keep the natural +16 dp overshoot whenever clearance allows; on tighter
  // AppBars, smoothly raise quadratic drag c2 so the Wing stays inside the
  // viewport without ever touching the screen edge.
  var c2 = _RubberBandFlightSim.baseC2;
  if (unit.dx > 0.05) {
    final rightClearance =
        (overlayRender.size.width - 11.0 - endLocal.dx) / unit.dx;
    if (rightClearance < _RubberBandFlightSim.nominalOvershoot) {
      c2 =
          _RubberBandFlightSim.baseC2 *
          (_RubberBandFlightSim.nominalOvershoot /
              rightClearance.clamp(
                6.0,
                _RubberBandFlightSim.nominalOvershoot,
              ));
    }
  }

  final theme = Theme.of(context);
  final tokens = theme.extension<WingTokens>();
  final accent = tokens?.accent ?? theme.colorScheme.primary;
  return _WingFlightPlan(
    overlay: overlay,
    endLocal: endLocal,
    unitAxis: unit,
    distance: distance,
    c2: c2,
    accent: accent,
  );
}

Widget? _buildWingFlightHalo({
  required Offset center,
  required Color accent,
  required double elapsedSec,
  required double? firstCrossSec,
}) {
  if (firstCrossSec == null) return null;
  final haloU = ((elapsedSec - firstCrossSec) / 0.42).clamp(0.0, 1.0);
  if (haloU >= 1.0) return null;
  final eased = Curves.easeOutCubic.transform(haloU);
  final haloScale = ui.lerpDouble(0.55, 1.5, eased)!;
  final haloOpacity = haloU < 0.45
      ? ui.lerpDouble(0.85, 0.40, haloU / 0.45)!
      : ui.lerpDouble(0.40, 0.0, (haloU - 0.45) / 0.55)!;
  if (haloOpacity <= 0.005) return null;
  return Positioned(
    left: center.dx - 18.0,
    top: center.dy - 18.0,
    width: 36.0,
    height: 36.0,
    child: Transform.scale(
      scale: haloScale,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              accent.withValues(alpha: 0.30 * haloOpacity),
              accent.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.75],
          ),
        ),
      ),
    ),
  );
}

_WingFlightHandle? _launchWingFlight(
  BuildContext context, {
  required Offset? startGlobal,
  required _LoadingPresentation? presentation,
  required double initialPulsePhase,
  required bool Function(_LoadingPresentation presentation) isWaitingInSlot,
  required _WingFlightGlyphBuilder glyphBuilder,
}) {
  if (presentation == null) return null;
  final plan = _resolveWingFlightPlan(
    context,
    startGlobal: startGlobal,
    presentation: presentation,
  );
  if (plan == null) return null;

  final identity = Object();
  // If the top-right header Wing is already pulsing for an ongoing refresh,
  // keep it visible until the incoming Wing arrives at the slot so it never
  // blinks out prematurely; otherwise hold the slot from launch so two Wings
  // never appear simultaneously.
  var slotHeld = !presentation.isSlotCurrentlyShowing;
  var closed = false;
  late final OverlayEntry entry;
  late final _WingFlightHandle handle;
  VoidCallback? stopController;

  void finish({bool releaseHold = true, double? handoffPhase}) {
    if (closed) return;
    closed = true;
    handle._markClosed();
    stopController?.call();
    presentation.releaseFlight(identity);
    if (entry.mounted) {
      entry.remove();
    }
    if (releaseHold && (slotHeld || handoffPhase != null)) {
      slotHeld = false;
      presentation.holdSlotForFlight(
        identity,
        false,
        handoffPhase: handoffPhase,
      );
    }
  }

  handle = _WingFlightHandle(finish);

  // Claim exclusive flight ownership on this presentation, cancelling any
  // previous pull or morph flight before holding the slot.
  presentation.claimFlight(identity, () => finish(releaseHold: true));

  if (slotHeld) {
    presentation.holdSlotForFlight(identity, true);
  }

  entry = OverlayEntry(
    builder: (context) => _StudioWingFlightOverlay(
      presentation: presentation,
      plan: plan,
      initialPulsePhase: initialPulsePhase,
      isSlotHeld: () => slotHeld,
      markSlotHeld: () {
        if (closed || slotHeld) return;
        slotHeld = true;
        presentation.holdSlotForFlight(identity, true);
      },
      isWaitingInSlot: () => isWaitingInSlot(presentation),
      registerStop: (stop) => stopController = stop,
      onFinish: ({double? handoffPhase}) =>
          finish(releaseHold: true, handoffPhase: handoffPhase),
      onOverlayDisposed: () {
        if (closed) return;
        closed = true;
        handle._markClosed();
        presentation.releaseFlight(identity);
        if (slotHeld) {
          slotHeld = false;
          presentation.holdSlotForFlight(identity, false);
        }
      },
      glyphBuilder: glyphBuilder,
    ),
  );

  plan.overlay.insert(entry);
  return handle;
}

class _StudioWingFlightOverlay extends StatefulWidget {
  const _StudioWingFlightOverlay({
    required this.presentation,
    required this.plan,
    required this.initialPulsePhase,
    required this.isSlotHeld,
    required this.markSlotHeld,
    required this.isWaitingInSlot,
    required this.registerStop,
    required this.onFinish,
    required this.onOverlayDisposed,
    required this.glyphBuilder,
  });

  final _LoadingPresentation presentation;
  final _WingFlightPlan plan;
  final double initialPulsePhase;
  final bool Function() isSlotHeld;
  final VoidCallback markSlotHeld;
  final bool Function() isWaitingInSlot;
  final void Function(VoidCallback stop) registerStop;
  final void Function({double? handoffPhase}) onFinish;
  final VoidCallback onOverlayDisposed;
  final _WingFlightGlyphBuilder glyphBuilder;

  @override
  State<_StudioWingFlightOverlay> createState() =>
      _StudioWingFlightOverlayState();
}

class _StudioWingFlightOverlayState extends State<_StudioWingFlightOverlay>
    with SingleTickerProviderStateMixin {
  static const Duration _pulseCycle = Duration(milliseconds: 1100);
  static const Duration _flightCapDuration = Duration(milliseconds: 1200);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _flightCapDuration,
  )..addListener(_onTick);

  late final _RubberBandFlightSim _sim = _RubberBandFlightSim(
    distance: widget.plan.distance,
    c2: widget.plan.c2,
  );

  double? _fadeStartSec;
  bool _cancelling = false;

  @override
  void initState() {
    super.initState();
    widget.registerStop(_stopController);
    widget.presentation.addListener(_onPresentationChanged);
    _controller.forward(from: 0.0);
  }

  void _stopController() {
    if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  void _onPresentationChanged() {
    if (!mounted || _cancelling) return;
    if (!widget.presentation.hasActiveSlot) {
      _cancelling = true;
      _stopController();
      widget.onFinish();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_cancelling) return;
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _cancelling = true;
      _stopController();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onFinish();
      });
    }
  }

  void _onTick() {
    if (!mounted || _cancelling) return;
    if (!widget.presentation.hasActiveSlot) {
      _cancelling = true;
      _stopController();
      widget.onFinish();
      return;
    }

    final tSec = _controller.value * _RubberBandFlightSim.maxDurationSec;
    _sim.stepTo(tSec);

    if (!widget.isSlotHeld() && (_sim.position >= -14.0 || _sim.crossed)) {
      widget.markSlotHeld();
    }

    final waitingInSlot = widget.isWaitingInSlot();
    if (!waitingInSlot && _sim.crossed && tSec >= 0.42) {
      _fadeStartSec ??= tSec;
    } else if (waitingInSlot) {
      _fadeStartSec = null;
    }

    final fadeDone = _fadeStartSec != null && (tSec - _fadeStartSec!) >= 0.18;
    if (_sim.done || fadeDone || _controller.isCompleted) {
      _cancelling = true;
      final endPhase =
          (widget.initialPulsePhase +
              (tSec * 1000.0) / _pulseCycle.inMilliseconds) %
          1.0;
      _stopController();
      widget.onFinish(handoffPhase: endPhase);
      return;
    }

    setState(() {});
  }

  @override
  void dispose() {
    widget.presentation.removeListener(_onPresentationChanged);
    _controller.removeListener(_onTick);
    _controller.dispose();
    widget.onOverlayDisposed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tSec = _sim.elapsed;
    final pos = widget.plan.endLocal + widget.plan.unitAxis * _sim.position;
    final pulsePhase =
        (widget.initialPulsePhase +
            (tSec * 1000.0) / _pulseCycle.inMilliseconds) %
        1.0;
    final opacity = _fadeStartSec == null
        ? 1.0
        : (1.0 - ((tSec - _fadeStartSec!) / 0.18).clamp(0.0, 1.0));
    final halo = _buildWingFlightHalo(
      center: widget.plan.endLocal,
      accent: widget.plan.accent,
      elapsedSec: tSec,
      firstCrossSec: _sim.firstCrossSec,
    );

    return IgnorePointer(
      child: ExcludeSemantics(
        child: Stack(
          children: [
            ?halo,
            widget.glyphBuilder(
              context,
              position: pos,
              elapsedSec: tSec,
              pulsePhase: pulsePhase,
              opacity: opacity,
              accent: widget.plan.accent,
            ),
          ],
        ),
      ),
    );
  }
}

/// Launches Wing's 1-DOF rubber-band refresh morph flight from an icon button
/// into the active header [StudioLoadingSlot].
///
/// Use [StudioRefreshMorphButton] for standard icon-only refresh/retry actions,
/// or call [StudioRefreshMorph.launch] inside custom icon button wrappers on
/// tap right before invoking the refresh callback.
abstract final class StudioRefreshMorph {
  /// Captures the source icon's global center (from [sourceKey], or from
  /// [context]'s own render object when [sourceKey] is omitted) and launches
  /// the morph-to-Wing flight along the 1-DOF rubber-band axis into the page's
  /// active [StudioLoadingSlot].
  ///
  /// Returns `true` if the flight started, or `false` when reduced motion is
  /// enabled, tickers are disabled, no active [StudioLoadingSlot] or [Overlay]
  /// is present, or the source is already within 8 dp of the slot.
  static bool launch(
    BuildContext context, {
    GlobalKey? sourceKey,
    IconData icon = Icons.refresh,
    double iconSize = 20,
    Color? color,
  }) {
    if (!context.mounted) return false;
    final startGlobal =
        (sourceKey != null ? _globalCenterOfKey(sourceKey) : null) ??
        _globalCenterOfContext(context);
    final presentation = _LoadingPresentation.maybeOf(context);
    final theme = Theme.of(context);
    final iconColor =
        color ??
        IconTheme.of(context).color ??
        theme.colorScheme.onSurfaceVariant;

    final handle = _launchWingFlight(
      context,
      startGlobal: startGlobal,
      presentation: presentation,
      initialPulsePhase: 0.0,
      isWaitingInSlot: (p) => p.hasActiveOperation,
      glyphBuilder: (
        context, {
        required position,
        required elapsedSec,
        required pulsePhase,
        required opacity,
        required accent,
      }) {
        final u = (elapsedSec / 0.14).clamp(0.0, 1.0);
        final iconOpacity = (1.0 - u / 0.65).clamp(0.0, 1.0);
        final iconScale = ui.lerpDouble(1.0, 0.72, u)!;
        final iconAngle = 0.35 * math.pi * u;

        final wingOpacity = ((u - 0.25) / 0.65).clamp(0.0, 1.0);
        final wingScaleU = ((u - 0.25) / 0.75).clamp(0.0, 1.0);
        final wingScale = ui.lerpDouble(
          0.78,
          1.0,
          Curves.easeOutCubic.transform(wingScaleU),
        )!;
        final wingSize = ui.lerpDouble(
          iconSize,
          18.0,
          Curves.easeOutCubic.transform(u),
        )!;
        final boxSize = iconOpacity > 0.001
            ? math.max(iconSize, wingSize)
            : wingSize;

        return Positioned(
          left: position.dx - boxSize / 2.0,
          top: position.dy - boxSize / 2.0,
          width: boxSize,
          height: boxSize,
          child: Opacity(
            opacity: opacity,
            child: RepaintBoundary(
              key: const ValueKey('studio-refresh-morph-wing'),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (iconOpacity > 0.001)
                    Opacity(
                      opacity: iconOpacity,
                      child: Transform.rotate(
                        angle: iconAngle,
                        child: Transform.scale(
                          scale: iconScale,
                          child: Icon(icon, size: iconSize, color: iconColor),
                        ),
                      ),
                    ),
                  if (wingOpacity > 0.001)
                    Opacity(
                      opacity: wingOpacity,
                      child: Transform.scale(
                        scale: wingScale,
                        child: CustomPaint(
                          size: Size.square(wingSize),
                          painter: _Feathers(
                            color: accent,
                            pulse: AlwaysStoppedAnimation<double>(pulsePhase),
                            animate: true,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    return handle != null;
  }
}

/// Icon-only refresh/retry button that morphs its icon into Wing's canonical
/// three-feather mark and flies it along the shared 1-DOF rubber-band
/// trajectory into the top-right header [StudioLoadingSlot] on tap.
///
/// Wrapped in [StudioButtonPress] by default. Under reduced motion, or when no
/// active [StudioLoadingSlot] is mounted, tapping runs [onPressed] immediately
/// with zero tickers.
class StudioRefreshMorphButton extends StatefulWidget {
  const StudioRefreshMorphButton({
    super.key,
    required this.onPressed,
    this.tooltip = 'Refresh',
    this.icon = Icons.refresh,
    this.iconSize,
    this.color,
    this.padding,
    this.constraints,
    this.visualDensity,
    this.style,
    this.autofocus = false,
    this.focusNode,
    this.wrapWithButtonPress = true,
  });

  final VoidCallback? onPressed;
  final String? tooltip;
  final IconData icon;
  final double? iconSize;
  final Color? color;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final VisualDensity? visualDensity;
  final ButtonStyle? style;
  final bool autofocus;
  final FocusNode? focusNode;
  final bool wrapWithButtonPress;

  @override
  State<StudioRefreshMorphButton> createState() =>
      _StudioRefreshMorphButtonState();
}

class _StudioRefreshMorphButtonState extends State<StudioRefreshMorphButton> {
  final _iconKey = GlobalKey();

  void _handlePressed() {
    final callback = widget.onPressed;
    if (callback == null) return;
    final effectiveIconSize =
        widget.iconSize ?? IconTheme.of(context).size ?? 24.0;
    final effectiveColor =
        widget.color ??
        widget.style?.foregroundColor?.resolve(const <WidgetState>{}) ??
        IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurfaceVariant;
    StudioRefreshMorph.launch(
      context,
      sourceKey: _iconKey,
      icon: widget.icon,
      iconSize: effectiveIconSize,
      color: effectiveColor,
    );
    callback();
  }

  @override
  Widget build(BuildContext context) {
    final button = IconButton(
      tooltip: widget.tooltip,
      onPressed: widget.onPressed == null ? null : _handlePressed,
      iconSize: widget.iconSize,
      color: widget.color,
      padding: widget.padding,
      constraints: widget.constraints,
      visualDensity: widget.visualDensity,
      style: widget.style,
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      icon: Icon(widget.icon, key: _iconKey),
    );
    return widget.wrapWithButtonPress
        ? StudioButtonPress(child: button)
        : button;
  }
}

class _StudioRefreshState extends State<StudioRefresh>
    with TickerProviderStateMixin {
  // Approved "Airy" rubber-band pull curve: generous pull feel, smoothly capped.
  static const double _maxGap = 92.0;
  static const double _reducedMaxGap = 60.0;
  static const double _pullTension = 110.0;
  static const double _maxRawDrag = 480.0;
  static const Duration _pulseCycle = Duration(milliseconds: 1100);
  static const Duration _retractDuration = Duration(milliseconds: 250);

  final _pullWingKey = GlobalKey();
  _LoadingPresentation? _presentation;
  _WingFlightHandle? _flightHandle;

  RefreshIndicatorStatus? _status;
  double _dragOffset = 0;
  double _viewportExtent = 640;
  bool _dragging = false;
  bool _gestureOnlyPullActive = false;
  bool _armedHapticFired = false;

  late final AnimationController _retract = AnimationController(
    vsync: this,
    duration: _retractDuration,
  );
  double _retractFromGap = 0;
  double _retractFromProgress = 0;
  bool _retractShowWing = false;

  late final AnimationController _pullPulse = AnimationController(
    vsync: this,
    duration: _pulseCycle,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _LoadingPresentation.maybeOf(context);
    if (!identical(next, _presentation)) {
      _flightHandle?.cancel(releaseHold: true);
      _flightHandle = null;
      _presentation = next;
    }
    _syncPullPulse();
  }

  @override
  void dispose() {
    _flightHandle?.cancel(releaseHold: true);
    _flightHandle = null;
    _pullPulse.dispose();
    _retract.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(StudioRefresh oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && oldWidget.enabled) {
      if (_hasOngoingOperation) {
        // An operation is already ongoing: preserve an active pull as a
        // gesture-only launch so the Wing can still fly to the header slot
        // without triggering a duplicate refresh.
        if (_dragging || _dragOffset > 0) {
          _gestureOnlyPullActive = true;
        }
      } else {
        // Stop accepting further pulls, but let any active gap close or Wing
        // flight finish cleanly (pages often disable pull-to-refresh as soon as
        // onRefresh sets busy=true).
        _dragging = false;
        _gestureOnlyPullActive = false;
        _dragOffset = 0;
        _armedHapticFired = false;
        _pullPulse.stop();
      }
    }
  }

  double get _armThreshold => (_viewportExtent * 0.20).clamp(72.0, 150.0);

  bool get _isIndicatorRefreshing =>
      _status == RefreshIndicatorStatus.snap ||
      _status == RefreshIndicatorStatus.refresh;

  bool get _hasOngoingOperation =>
      _isIndicatorRefreshing || (_presentation?.hasActiveOperation ?? false);

  bool get _canPull => widget.enabled || _hasOngoingOperation;

  /// True when pull-to-refresh should open the gap and send the Wing up into
  /// the header slot on release without triggering a duplicate [onRefresh].
  bool get _isGestureOnlyPull =>
      _isIndicatorRefreshing || (!widget.enabled && _hasOngoingOperation);

  bool get _isPullArmed =>
      _status == RefreshIndicatorStatus.armed ||
      (_gestureOnlyPullActive && _dragOffset >= _armThreshold);

  bool get _isActivelyPulling =>
      _status == RefreshIndicatorStatus.drag ||
      _status == RefreshIndicatorStatus.armed ||
      (_gestureOnlyPullActive && _dragging);

  double get _effectiveDragOffset {
    if (!_canPull && !_gestureOnlyPullActive) return 0;
    if (_status == RefreshIndicatorStatus.armed) {
      return math.max(_dragOffset, _armThreshold);
    }
    return _dragOffset;
  }

  double get _liveProgress {
    if (!_canPull && !_gestureOnlyPullActive) return 0;
    if (_isPullArmed) return 1.0;
    if (_dragOffset <= 0) {
      return _status == RefreshIndicatorStatus.drag ? 0.10 : 0.0;
    }
    final normalized = _dragOffset / _armThreshold;
    return _status == RefreshIndicatorStatus.drag
        ? normalized.clamp(0.10, 0.99)
        : normalized.clamp(0.0, 0.99);
  }

  double _computeGapHeight(double rawDrag, bool reducedMotion) {
    if (rawDrag <= 0.5) return 0.0;
    final cap = reducedMotion ? _reducedMaxGap : _maxGap;
    return cap * (1.0 - math.exp(-rawDrag / _pullTension));
  }

  void _syncPullPulse() {
    if (!mounted) return;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    final shouldPulse =
        (_canPull || _gestureOnlyPullActive) &&
        !reducedMotion &&
        tickerEnabled &&
        (_isActivelyPulling || (_dragging && _dragOffset > 0.5));
    if (shouldPulse) {
      if (!_pullPulse.isAnimating) {
        _pullPulse.repeat();
      }
    } else if (_pullPulse.isAnimating) {
      _pullPulse.stop();
    }
  }

  Offset? _pullWingGlobalCenter() {
    final render = _pullWingKey.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize || !render.attached) {
      return null;
    }
    return render.localToGlobal(render.size.center(Offset.zero));
  }

  void _beginRetract({
    required double fromGap,
    required double fromProgress,
    required bool showWing,
  }) {
    _dragging = false;
    _gestureOnlyPullActive = false;
    _dragOffset = 0;
    _armedHapticFired = false;
    _pullPulse.stop();
    if (fromGap <= 0.5 || (mounted && MediaQuery.disableAnimationsOf(context))) {
      _retract.stop();
      _retract.value = 0;
      _retractFromGap = 0;
      _retractFromProgress = 0;
      _retractShowWing = false;
      return;
    }
    _retractFromGap = fromGap;
    _retractFromProgress = fromProgress;
    _retractShowWing = showWing;
    _retract.value = 1.0;
    _retract.reverse();
  }

  void _updateGestureArmedHaptic(bool reducedMotion) {
    if (!_gestureOnlyPullActive) return;
    if (_dragOffset >= _armThreshold) {
      if (!_armedHapticFired) {
        _armedHapticFired = true;
        if (!reducedMotion) {
          HapticFeedback.selectionClick();
        }
      }
    } else {
      _armedHapticFired = false;
    }
  }

  void _finishGestureOnlyPull() {
    final reducedMotion = mounted && MediaQuery.disableAnimationsOf(context);
    final fromGap = _computeGapHeight(_effectiveDragOffset, reducedMotion);
    final fromProgress = _liveProgress;
    final armed = _dragOffset >= _armThreshold;
    var launchedFlight = false;
    if (armed) {
      launchedFlight = _tryStartFlight();
    }
    setState(() {
      _beginRetract(
        fromGap: fromGap,
        fromProgress: armed ? 1.0 : fromProgress,
        showWing: !launchedFlight,
      );
    });
  }

  bool _tryStartFlight() {
    if (!mounted) return false;
    final handle = _launchWingFlight(
      context,
      startGlobal: _pullWingGlobalCenter(),
      presentation: _presentation,
      initialPulsePhase: _pullPulse.value,
      isWaitingInSlot: (presentation) =>
          presentation.hasActiveOperation ||
          (_status == RefreshIndicatorStatus.snap ||
                  _status == RefreshIndicatorStatus.refresh) &&
              !widget.available,
      glyphBuilder: (
        context, {
        required position,
        required elapsedSec,
        required pulsePhase,
        required opacity,
        required accent,
      }) {
        // Ease Wing size smoothly from pull mark (22 dp) to header slot mark (18 dp).
        final approachU = (elapsedSec / 0.16).clamp(0.0, 1.0);
        final size = ui.lerpDouble(
          22.0,
          18.0,
          Curves.easeOutCubic.transform(approachU),
        )!;
        return Positioned(
          left: position.dx - size / 2.0,
          top: position.dy - size / 2.0,
          width: size,
          height: size,
          child: Opacity(
            opacity: opacity,
            child: RepaintBoundary(
              key: const ValueKey('studio-refresh-flight-wing'),
              child: CustomPaint(
                size: Size.square(size),
                painter: _Feathers(
                  color: accent,
                  pulse: AlwaysStoppedAnimation<double>(pulsePhase),
                  animate: true,
                ),
              ),
            ),
          ),
        );
      },
    );
    if (handle == null) return false;
    _flightHandle = handle;
    return true;
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (!_canPull && !_gestureOnlyPullActive) return false;
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final metrics = notification.metrics;
    if (metrics.viewportDimension > 0) {
      _viewportExtent = metrics.viewportDimension;
    }

    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null && metrics.extentBefore <= 0.5) {
        final gestureOnly = _isGestureOnlyPull;
        if (_retract.isAnimating || _dragOffset != 0) {
          setState(() {
            _retract.stop();
            _retract.value = 0;
            _dragOffset = 0;
            _dragging = true;
            _gestureOnlyPullActive = gestureOnly;
            _armedHapticFired = false;
          });
        } else {
          _dragging = true;
          _gestureOnlyPullActive = gestureOnly;
          _armedHapticFired = false;
        }
        _syncPullPulse();
      }
      return false;
    }

    if (notification is OverscrollNotification) {
      if (notification.dragDetails != null &&
          notification.overscroll < 0 &&
          metrics.extentBefore <= 0.5) {
        final reducedMotion = mounted && MediaQuery.disableAnimationsOf(context);
        setState(() {
          if (!_dragging && _isGestureOnlyPull) {
            _gestureOnlyPullActive = true;
          }
          _dragging = true;
          _retract.stop();
          _retract.value = 0;
          _dragOffset = (_dragOffset - notification.overscroll).clamp(
            0.0,
            _maxRawDrag,
          );
          _updateGestureArmedHaptic(reducedMotion);
        });
        _syncPullPulse();
      } else if (_dragOffset > 0 &&
          notification.dragDetails != null &&
          notification.overscroll > 0) {
        final reducedMotion = mounted && MediaQuery.disableAnimationsOf(context);
        setState(() {
          _dragOffset = math.max(0.0, _dragOffset - notification.overscroll);
          _updateGestureArmedHaptic(reducedMotion);
        });
        _syncPullPulse();
      }
      return false;
    }

    if (notification is ScrollUpdateNotification) {
      if (metrics.pixels < metrics.minScrollExtent) {
        if (_gestureOnlyPullActive &&
            _dragging &&
            notification.dragDetails == null) {
          _finishGestureOnlyPull();
          return false;
        }
        final next = (metrics.minScrollExtent - metrics.pixels).clamp(
          0.0,
          _maxRawDrag,
        );
        if ((next - _dragOffset).abs() > 0.25) {
          final reducedMotion =
              mounted && MediaQuery.disableAnimationsOf(context);
          setState(() {
            if (!_dragging &&
                notification.dragDetails != null &&
                _isGestureOnlyPull) {
              _gestureOnlyPullActive = true;
            }
            _dragging = notification.dragDetails != null;
            _retract.stop();
            _retract.value = 0;
            _dragOffset = next;
            _updateGestureArmedHaptic(reducedMotion);
          });
          _syncPullPulse();
        }
      } else if (_dragOffset > 0 &&
          notification.dragDetails != null &&
          (notification.scrollDelta ?? 0) > 0) {
        final reducedMotion = mounted && MediaQuery.disableAnimationsOf(context);
        setState(() {
          _dragOffset = math.max(0.0, _dragOffset - notification.scrollDelta!);
          _updateGestureArmedHaptic(reducedMotion);
        });
        _syncPullPulse();
      }
      return false;
    }

    if (notification is ScrollEndNotification) {
      if (_dragging || _dragOffset > 0) {
        if (_gestureOnlyPullActive || _isGestureOnlyPull) {
          _finishGestureOnlyPull();
        } else {
          final reducedMotion =
              mounted && MediaQuery.disableAnimationsOf(context);
          final fromGap = _computeGapHeight(_effectiveDragOffset, reducedMotion);
          final fromProgress = _liveProgress;
          setState(() {
            _beginRetract(
              fromGap: fromGap,
              fromProgress: fromProgress,
              showWing: true,
            );
          });
        }
      }
    }
    return false;
  }

  void _handleStatusChange(RefreshIndicatorStatus? status) {
    if (!mounted) return;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final previous = _status;
    final prevProgress = _liveProgress;
    final prevGap = _computeGapHeight(_effectiveDragOffset, reducedMotion);
    final prevArmed = previous == RefreshIndicatorStatus.armed;

    final launching =
        (status == RefreshIndicatorStatus.snap ||
            status == RefreshIndicatorStatus.refresh) &&
        (previous == RefreshIndicatorStatus.drag ||
            previous == RefreshIndicatorStatus.armed);
    var launchedFlight = false;
    if (launching && !(_flightHandle?.isActive ?? false)) {
      launchedFlight = _tryStartFlight();
    }

    setState(() {
      _status = status;
      if (status == RefreshIndicatorStatus.armed) {
        if (!_armedHapticFired) {
          _armedHapticFired = true;
          if (!reducedMotion) {
            HapticFeedback.selectionClick();
          }
        }
      } else if (status == RefreshIndicatorStatus.drag) {
        _armedHapticFired = false;
        _retract.stop();
        _retract.value = 0;
      } else if (status == RefreshIndicatorStatus.snap ||
          status == RefreshIndicatorStatus.refresh ||
          status == RefreshIndicatorStatus.canceled ||
          status == RefreshIndicatorStatus.done ||
          status == null) {
        if (previous == RefreshIndicatorStatus.drag ||
            previous == RefreshIndicatorStatus.armed) {
          _beginRetract(
            fromGap: prevGap,
            fromProgress: prevArmed ? 1.0 : prevProgress,
            showWing: !launchedFlight,
          );
        } else if (!_gestureOnlyPullActive) {
          _dragging = false;
          _dragOffset = 0;
          _armedHapticFired = false;
          _pullPulse.stop();
        }
      }
    });
    _syncPullPulse();
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final content = RefreshIndicator.noSpinner(
      onRefresh: widget.onRefresh,
      notificationPredicate: widget.enabled
          ? defaultScrollNotificationPredicate
          : (_) => false,
      onStatusChange: _handleStatusChange,
      child: NotificationListener<OverscrollIndicatorNotification>(
        onNotification: (notification) {
          if ((_canPull || _gestureOnlyPullActive) &&
              notification.depth == 0 &&
              notification.leading) {
            notification.disallowIndicator();
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: widget.child,
        ),
      ),
    );

    return StudioLoadingRegion(
      available: widget.available,
      // Trigger the top-right pulsating Wing only when the user releases
      // their finger to refresh, never alongside the pull-down Wing.
      busy:
          _status == RefreshIndicatorStatus.snap ||
          _status == RefreshIndicatorStatus.refresh,
      label: widget.label,
      child: AnimatedBuilder(
        animation: Listenable.merge([_retract, _pullPulse]),
        child: content,
        builder: (context, child) {
          final retracting = _retract.isAnimating || _retract.value > 0;
          final active =
              (_canPull || _gestureOnlyPullActive) &&
              (_isActivelyPulling || _dragOffset > 0.5);
          double progress = 0;
          double gapHeight = 0;
          bool armed = false;
          double opacityMultiplier = 0;
          var showWing = false;

          if (active) {
            progress = _liveProgress;
            gapHeight = _computeGapHeight(_effectiveDragOffset, reducedMotion);
            armed = _isPullArmed;
            opacityMultiplier = 1.0;
            showWing = progress > 0.005;
          } else if (retracting) {
            final factor = 1.0 - Curves.easeOutCubic.transform(1.0 - _retract.value);
            gapHeight = _retractFromGap * factor;
            progress = _retractFromProgress * factor;
            opacityMultiplier = factor;
            showWing = _retractShowWing && progress > 0.005;
          }

          return ClipRect(
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                Transform.translate(
                  offset: Offset(0, gapHeight),
                  child: child!,
                ),
                if (showWing && gapHeight > 0.5)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: gapHeight,
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: Center(
                          child: _StudioPullWing(
                            wingKey: _pullWingKey,
                            progress: progress,
                            armed: armed,
                            opacityMultiplier: opacityMultiplier,
                            pulseValue: _pullPulse.value,
                            reducedMotion: reducedMotion,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StudioPullWing extends StatelessWidget {
  const _StudioPullWing({
    required this.wingKey,
    required this.progress,
    required this.armed,
    required this.opacityMultiplier,
    required this.pulseValue,
    required this.reducedMotion,
  });

  final GlobalKey wingKey;
  final double progress;
  final bool armed;
  final double opacityMultiplier;
  final double pulseValue;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<WingTokens>();
    final accent = tokens?.accent ?? theme.colorScheme.primary;
    final muted = tokens?.muted ?? theme.colorScheme.onSurfaceVariant;

    final clamped = progress.clamp(0.0, 1.0);
    // Gradual, smooth fade-in across the opened pull space.
    final slowFade = math.pow(clamped, 1.55).toDouble();
    final opacity = (slowFade * opacityMultiplier).clamp(0.0, 1.0);
    final eased = Curves.easeOutCubic.transform(clamped);

    final pulseAmp = armed
        ? 1.0
        : ((clamped - 0.25) / 0.75).clamp(0.0, 0.75);
    final breath = reducedMotion
        ? 0.0
        : 0.03 * pulseAmp * math.sin(2 * math.pi * pulseValue);
    final baseScale = reducedMotion ? 1.0 : (0.86 + 0.16 * eased);
    final scale = baseScale + breath;

    final featherColor = Color.lerp(
      muted,
      accent,
      armed ? 1.0 : math.pow(clamped, 1.25).toDouble(),
    )!;

    return Opacity(
      opacity: opacity,
      child: Transform.scale(
        scale: scale,
        child: RepaintBoundary(
          key: const ValueKey('studio-refresh-indicator'),
          child: SizedBox.square(
            key: wingKey,
            dimension: 22,
            child: CustomPaint(
              painter: _PullFeathers(
                color: featherColor,
                pulseValue: pulseValue,
                pulseAmplitude: pulseAmp,
                reducedMotion: reducedMotion,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PullFeathers extends CustomPainter {
  const _PullFeathers({
    required this.color,
    required this.pulseValue,
    required this.pulseAmplitude,
    required this.reducedMotion,
  });

  final Color color;
  final double pulseValue;
  final double pulseAmplitude;
  final bool reducedMotion;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width, size.height) / 24;
    canvas.save();
    canvas.translate(
      (size.width - 24 * scale) / 2,
      (size.height - 24 * scale) / 2,
    );
    canvas.scale(scale);
    if (reducedMotion || pulseAmplitude <= 0.001) {
      canvas.drawPath(_Feathers._mark, Paint()..color = color);
    } else {
      for (var i = 0; i < _Feathers._shapes.length; i++) {
        final wave =
            0.5 - 0.5 * math.cos(2 * math.pi * (pulseValue - i * 0.145));
        final alpha = 1.0 - 0.36 * pulseAmplitude * (1.0 - wave);
        canvas.drawPath(
          _Feathers._shapes[i],
          Paint()..color = color.withValues(alpha: alpha),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PullFeathers oldDelegate) =>
      color != oldDelegate.color ||
      pulseValue != oldDelegate.pulseValue ||
      pulseAmplitude != oldDelegate.pulseAmplitude ||
      reducedMotion != oldDelegate.reducedMotion;
}

/// A shared modal heading with a reserved progress slot and close action.
class WingModalHeader extends StatelessWidget {
  const WingModalHeader({
    super.key,
    required this.title,
    required this.onClose,
    required this.closeLabel,
  });
  final Widget title;
  final VoidCallback? onClose;
  final String closeLabel;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: DefaultTextStyle(
          style: Theme.of(context).textTheme.titleMedium!,
          child: title,
        ),
      ),
      const StudioLoadingSlot(),
      StudioButtonPress(
        child: IconButton(
          tooltip: closeLabel,
          onPressed: onClose,
          icon: const Icon(Icons.close),
        ),
      ),
    ],
  );
}
