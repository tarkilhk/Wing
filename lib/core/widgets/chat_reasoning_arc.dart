import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../presentation/chat_model_labels.dart';
import '../theme/wing_theme.dart';

@immutable
class _LevelSpec {
  const _LevelSpec({
    required this.energy,
    required this.rush,
    required this.particles,
    required this.waveRows,
    required this.description,
    required this.darkColor,
    required this.lightColor,
  });

  final double energy;
  final double rush;
  final int particles;
  final int waveRows;
  final String description;
  final Color darkColor;
  final Color lightColor;

  Color colorFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkColor : lightColor;
}

const _defaultLevelSpec = _LevelSpec(
  energy: 0.55,
  rush: 1.15,
  particles: 84,
  waveRows: 5,
  description: 'Structured reasoning',
  darkColor: Color(0xFF65C7BC),
  lightColor: Color(0xFF126D70),
);

// Ultrathink ramp: Slate -> Wing Teal -> Sky -> Blue -> Indigo -> Violet -> Crimson Red (Max) -> Rainbow (Ultra) -> Persistent
const Map<String, _LevelSpec> _levelSpecs = {
  'none': _LevelSpec(
    energy: 0.0,
    rush: 0.0,
    particles: 0,
    waveRows: 0,
    description: 'No extended reasoning',
    darkColor: Color(0xFF82949E),
    lightColor: Color(0xFF64747C),
  ),
  'minimal': _LevelSpec(
    energy: 0.14,
    rush: 0.22,
    particles: 14,
    waveRows: 2,
    description: 'Quick sanity pass',
    darkColor: Color(0xFF65C7BC),
    lightColor: Color(0xFF126D70),
  ),
  'low': _LevelSpec(
    energy: 0.28,
    rush: 0.44,
    particles: 30,
    waveRows: 3,
    description: 'Light structured thinking',
    darkColor: Color(0xFF38BDF8),
    lightColor: Color(0xFF0284C7),
  ),
  'medium': _LevelSpec(
    energy: 0.44,
    rush: 0.80,
    particles: 56,
    waveRows: 4,
    description: 'Balanced depth & speed',
    darkColor: Color(0xFF60A5FA),
    lightColor: Color(0xFF2563EB),
  ),
  'high': _LevelSpec(
    energy: 0.60,
    rush: 1.32,
    particles: 92,
    waveRows: 5,
    description: 'Deep multi-step reasoning',
    darkColor: Color(0xFF818CF8),
    lightColor: Color(0xFF4F46E5),
  ),
  'xhigh': _LevelSpec(
    energy: 0.76,
    rush: 2.05,
    particles: 132,
    waveRows: 7,
    description: 'Extended verification',
    darkColor: Color(0xFFC084FC),
    lightColor: Color(0xFF7C3AED),
  ),
  'max': _LevelSpec(
    energy: 0.89,
    rush: 2.95,
    particles: 175,
    waveRows: 9,
    description: 'Maximum token budget',
    darkColor: Color(0xFFEF4444),
    lightColor: Color(0xFFDC2626),
  ),
  'ultra': _LevelSpec(
    energy: 1.0,
    rush: 4.15,
    particles: 220,
    waveRows: 11,
    description: 'Redline harmonic surge',
    darkColor: Color(0xFFFF7A90),
    lightColor: Color(0xFFD9467A),
  ),
  'persistent': _LevelSpec(
    energy: 0.94,
    rush: 3.45,
    particles: 196,
    waveRows: 10,
    description: 'Sustained continuous flow',
    darkColor: Color(0xFFF5B83D),
    lightColor: Color(0xFFB45309),
  ),
};

_LevelSpec _specFor(String effort) =>
    _levelSpecs[effort.trim().toLowerCase()] ?? _defaultLevelSpec;

Color reasoningArcLevelColor(String effort, Brightness brightness) =>
    _specFor(effort).colorFor(brightness);

Color _rainbowAt(double phase, bool isDark) => HSLColor.fromAHSL(
  1.0,
  (phase * 360.0) % 360.0,
  isDark ? 0.88 : 0.78,
  isDark ? 0.68 : 0.44,
).toColor();

String reasoningArcFullLabel(String effort) =>
    effort.trim().toLowerCase() == 'persistent'
    ? 'Persistent'
    : chatReasoningEffortLabel(effort);

double _lerp(double a, double b, double t) => a + (b - a) * t;

double _tanh(double x) {
  final e2x = math.exp(2.0 * x.clamp(-10.0, 10.0));
  return (e2x - 1.0) / (e2x + 1.0);
}

double _lensFactor(int index, double smoothIndex) =>
    math.exp(-math.pow((index - smoothIndex).abs() / 1.15, 2));

Color _brightAccent(Color accent, bool isDark) => isDark
    ? Color.lerp(accent, Colors.white, 0.50)!
    : Color.lerp(accent, Colors.black, 0.24)!;

({double gap, double alpha}) _chipMetrics(
  int index,
  double smoothIndex,
  bool selected,
  double dragFocus,
) {
  final lens = _lensFactor(index, smoothIndex);
  return (
    gap: _lerp(
      selected ? 9.0 : 7.5,
      selected ? 12.5 : _lerp(6.5, 9.5, lens),
      dragFocus,
    ),
    alpha: _lerp(1.0, selected ? 1.0 : _lerp(0.60, 0.94, lens), dragFocus),
  );
}

/// Pure circular arc geometry anchored above the composer reasoning trigger.
@immutable
class _ArcGeometry {
  const _ArcGeometry({
    required this.viewport,
    required this.topInset,
    required this.start,
    required this.center,
    required this.radius,
    required this.startAngle,
    required this.sweep,
    required this.sign,
    required this.arcLength,
    required this.mirror,
  });

  factory _ArcGeometry.compute({
    required Rect anchor,
    required Size viewport,
    required double topInset,
    required int choiceCount,
    required double rootAngle,
    required double sweepFlex,
  }) {
    final mirror = anchor.center.dx < viewport.width * 0.42;
    final sign = mirror ? 1.0 : -1.0;
    const baseSweep = 80.0 * math.pi / 180.0;
    final sweepMag = (baseSweep + sweepFlex).clamp(
      64.0 * math.pi / 180.0,
      100.0 * math.pi / 180.0,
    );
    final sweep = sign * sweepMag;

    final startX = anchor.center.dx
        .clamp(44.0, math.max(44.0, viewport.width - 44.0))
        .toDouble();
    final startY = (anchor.top - 10.0)
        .clamp(
          topInset + 96.0,
          math.max(topInset + 96.0, viewport.height - 24.0),
        )
        .toDouble();
    final start = Offset(startX, startY);

    final availHeight = (startY - topInset - 96.0).clamp(112.0, 268.0);
    final maxLenByHeight = (availHeight / 0.78).clamp(132.0, 316.0);
    final horizAvail = (mirror ? viewport.width - startX - 38.0 : startX - 38.0)
        .clamp(110.0, 260.0);
    final maxLenByWidth = (horizAvail / 0.52).clamp(140.0, 316.0);
    final desiredByCount = (118.0 + math.max(1, choiceCount - 1) * 25.0).clamp(
      146.0,
      316.0,
    );
    final arcLength = math.min(
      desiredByCount,
      math.min(maxLenByHeight, maxLenByWidth),
    );
    final radius = arcLength / sweepMag;
    final cx = start.dx - sign * math.sin(rootAngle) * radius;
    final cy = start.dy + sign * math.cos(rootAngle) * radius;

    return _ArcGeometry(
      viewport: viewport,
      topInset: topInset,
      start: start,
      center: Offset(cx, cy),
      radius: radius,
      startAngle: rootAngle - sign * (math.pi / 2.0),
      sweep: sweep,
      sign: sign,
      arcLength: arcLength,
      mirror: mirror,
    );
  }

  static const double trackWidth = 45.0;

  static double defaultRootAngle({required bool mirror}) =>
      mirror ? -0.54 * math.pi : -0.46 * math.pi;

  final Size viewport;
  final double topInset;
  final Offset start;
  final Offset center;
  final double radius;
  final double startAngle;
  final double sweep;
  final double sign;
  final double arcLength;
  final bool mirror;

  double stopU(num index, int count) =>
      count <= 1 ? 0.5 : 0.05 + 0.90 * (index / (count - 1)).clamp(0.0, 1.0);

  ({Offset point, Offset inwardNormal, Offset tangent}) sample(double u) {
    final angle = startAngle + u.clamp(0.0, 1.0) * sweep;
    final cosA = math.cos(angle);
    final sinA = math.sin(angle);
    return (
      point: Offset(center.dx + cosA * radius, center.dy + sinA * radius),
      inwardNormal: Offset(-cosA, -sinA),
      tangent: Offset(-sinA * sign, cosA * sign),
    );
  }

  /// Midpoint-anchored O(1) projection onto the circular arc (no +/-pi jumps).
  ({double u, double distance}) project(Offset point) {
    final ang = math.atan2(point.dy - center.dy, point.dx - center.dx);
    var dMid = ang - (startAngle + sweep * 0.5);
    while (dMid > math.pi) {
      dMid -= math.pi * 2.0;
    }
    while (dMid < -math.pi) {
      dMid += math.pi * 2.0;
    }
    final u = (0.5 + dMid / sweep).clamp(0.0, 1.0);
    return (u: u, distance: (point - sample(u).point).distance);
  }

  Rect chipRect({
    required int index,
    required int count,
    required Size chipSize,
    required double gap,
  }) {
    final s = sample(stopU(index, count));
    final ox = -s.inwardNormal.dx;
    final oy = -s.inwardNormal.dy;
    const rimStart = trackWidth * 0.5 + 2.0;
    final anchorX = s.point.dx + ox * (rimStart + gap);
    final anchorY = s.point.dy + oy * (rimStart + gap);
    final left = (anchorX - chipSize.width * 0.5 + ox * (chipSize.width * 0.44))
        .clamp(8.0, math.max(8.0, viewport.width - chipSize.width - 8.0))
        .toDouble();
    final top =
        (anchorY - chipSize.height * 0.5 + oy * (chipSize.height * 0.36))
            .clamp(
              topInset + 52.0,
              math.max(
                topInset + 52.0,
                viewport.height - chipSize.height - 8.0,
              ),
            )
            .toDouble();
    return Rect.fromLTWH(left, top, chipSize.width, chipSize.height);
  }
}

class _ArcParticle {
  _ArcParticle({
    required this.u,
    required this.lane,
    required this.speedMul,
    required this.size,
    required this.phase,
  });

  double u;
  final double lane;
  final double speedMul;
  final double size;
  final double phase;
}

/// Controller driving the curved arc's spring swivel, curvature flex,
/// velocity-adaptive magnetic detents, and unidirectional particle stream.
///
/// Notifies listeners on every animation frame (for the isolated `CustomPaint`),
/// and separately notifies [layoutListenable] only when chip positions, focus,
/// or selection change so steady particle motion triggers zero widget rebuilds.
class ReasoningArcController extends ChangeNotifier {
  ReasoningArcController({
    required List<String> choices,
    required String initialEffort,
    required Rect anchor,
    required Size viewport,
    required this._topInset,
    required Brightness brightness,
    required bool tapMode,
  }) : _choices = List<String>.unmodifiable(choices),
       _committedEffort = initialEffort,
       _previewIndex = _resolveIndex(choices, initialEffort),
       _anchor = anchor,
       _viewport = viewport,
       _brightness = brightness,
       _tapMode = tapMode,
       _dragFocus = tapMode ? 0.0 : 1.0,
       _particles = _buildParticles() {
    final mirror = anchor.center.dx < viewport.width * 0.42;
    _rootAngleTarget = _ArcGeometry.defaultRootAngle(mirror: mirror);
    _rootAngle = _rootAngleTarget;
    _smoothIndex = _previewIndex.toDouble();
    final spec = _specFor(currentEffort);
    _smoothEnergy = spec.energy;
    _smoothRush = spec.rush;
    _smoothCount = spec.particles.toDouble();
    _smoothRows = spec.waveRows.toDouble();
    _smoothColor = reasoningArcLevelColor(currentEffort, brightness);
  }

  static const double _cancelDistance = 152.0;

  static int _resolveIndex(List<String> choices, String effort) {
    final idx = choices.indexOf(effort);
    if (idx >= 0) return idx;
    return choices.isEmpty ? 0 : choices.length ~/ 2;
  }

  static List<_ArcParticle> _buildParticles() {
    final rng = math.Random(42);
    return List<_ArcParticle>.generate(
      220,
      (_) => _ArcParticle(
        u: rng.nextDouble(),
        lane: (rng.nextDouble() - 0.5) * 2.0,
        speedMul: 0.75 + rng.nextDouble() * 0.55,
        size: 0.75 + rng.nextDouble() * 1.4,
        phase: rng.nextDouble() * math.pi * 2.0,
      ),
      growable: false,
    );
  }

  final List<String> _choices;
  final String _committedEffort;
  final Rect _anchor;
  final Size _viewport;
  final double _topInset;
  final Brightness _brightness;
  final List<_ArcParticle> _particles;
  final _layoutNotifier = _LayoutSignal();

  int _previewIndex;
  bool _disposed = false;
  bool _tapMode;
  bool _dragging = false;
  bool _enteredTrack = false;
  bool _cancelled = false;

  double _dragFocus;
  double _time = 0.0;
  double _smoothIndex = 0.0;
  double _smoothEnergy = 0.0;
  double _smoothRush = 0.0;
  double _smoothCount = 0.0;
  double _smoothRows = 0.0;
  Color _smoothColor = const Color(0xFF65C7BC);
  double _detentPulse = 0.0;

  double _rootAngleTarget = -0.46 * math.pi;
  double _rootAngle = -0.46 * math.pi;
  double _rootAngleVel = 0.0;
  double _sweepFlex = 0.0;
  double _sweepFlexVel = 0.0;

  Offset _pointer = Offset.zero;
  Offset? _prevPointer;
  DateTime? _lastMoveTime;
  double _smoothArcSpeed = 0.0;

  List<String> get choices => _choices;
  String get committedEffort => _committedEffort;
  String get currentEffort => _choices.isEmpty
      ? _committedEffort
      : _choices[_previewIndex.clamp(0, _choices.length - 1)];
  String? get selectedEffort => _cancelled ? null : currentEffort;
  bool get cancelled => _cancelled;
  Listenable get layoutListenable => _layoutNotifier;

  bool get _isRainbowActive =>
      !_cancelled && currentEffort.trim().toLowerCase() == 'ultra';

  bool get _isPersistentActive =>
      !_cancelled && currentEffort.trim().toLowerCase() == 'persistent';

  _ArcGeometry _geometry({double? rootAngleOverride}) => _ArcGeometry.compute(
    anchor: _anchor,
    viewport: _viewport,
    topInset: _topInset,
    choiceCount: _choices.length,
    rootAngle: rootAngleOverride ?? _rootAngle,
    sweepFlex: _sweepFlex,
  );

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _layoutNotifier.dispose();
    super.dispose();
  }

  void _emit({bool layout = false}) {
    if (_disposed) return;
    if (layout) _layoutNotifier.bump();
    notifyListeners();
  }

  void beginDrag(Offset position, {required bool fromTrigger}) {
    _dragging = true;
    _enteredTrack = !fromTrigger;
    _cancelled = false;
    _pointer = position;
    _prevPointer = position;
    _lastMoveTime = DateTime.now();
    _smoothArcSpeed = 0.0;
    if (!fromTrigger) _tapMode = false;
    _emit(layout: true);
  }

  void setPreviewEffort(String effort, {bool pulse = true}) {
    final nextIdx = _choices.indexOf(effort);
    if (nextIdx < 0) return;
    final delta = nextIdx - _previewIndex;
    _previewIndex = nextIdx;
    _cancelled = false;
    if (pulse && delta != 0) _triggerDetent(delta);
    _emit(layout: true);
  }

  void snapToTargets() {
    _smoothIndex = _previewIndex.toDouble();
    final spec = _specFor(currentEffort);
    _smoothEnergy = _cancelled ? 0.0 : spec.energy;
    _smoothRush = _cancelled ? 0.0 : spec.rush;
    _smoothCount = _cancelled ? 0.0 : spec.particles.toDouble();
    _smoothRows = spec.waveRows.toDouble();
    _smoothColor = reasoningArcLevelColor(currentEffort, _brightness);
    _dragFocus = _tapMode ? 0.0 : 1.0;
    _rootAngle = _rootAngleTarget;
    _rootAngleVel = 0.0;
    _sweepFlex = 0.0;
    _sweepFlexVel = 0.0;
    _emit(layout: true);
  }

  /// Processes a live drag update. Returns true when the highlighted effort or
  /// cancel state changed.
  bool updateDrag(
    Offset position, {
    required bool fromTrigger,
    bool snapImmediate = false,
  }) {
    if (_choices.isEmpty) return false;
    _dragging = true;
    _tapMode = false;
    _pointer = position;

    final now = DateTime.now();
    final dtSec = _lastMoveTime == null
        ? 0.016
        : (now.difference(_lastMoveTime!).inMicroseconds / 1e6).clamp(
            0.004,
            0.08,
          );
    final geo = _geometry();
    if (fromTrigger &&
        !_enteredTrack &&
        (position - _anchor.center).distance < 18.0) {
      _prevPointer = position;
      _lastMoveTime = now;
      return false;
    }
    _enteredTrack = true;

    bool enterCancel() {
      final entered = !_cancelled;
      _cancelled = true;
      _prevPointer = position;
      _lastMoveTime = now;
      if (snapImmediate) snapToTargets();
      _emit(layout: entered);
      return entered;
    }

    if (position.dy < _topInset + 18.0) return enterCancel();

    final proj = geo.project(position);
    final distFromStart = (position - geo.start).distance;
    final idealRoot = _ArcGeometry.defaultRootAngle(mirror: geo.mirror);
    final heightAboveBase = geo.start.dy - position.dy;
    var candidateRoot = _rootAngleTarget;

    if (distFromStart > 52.0 && heightAboveBase > 32.0) {
      final thumbAng = math.atan2(
        position.dy - geo.start.dy,
        position.dx - geo.start.dx,
      );
      const baseSweep = 80.0 * math.pi / 180.0;
      const maxDeflect = 11.0 * math.pi / 180.0;
      final desiredRoot =
          thumbAng - 0.5 * proj.u.clamp(0.28, 1.0) * geo.sign * baseSweep;
      final elasticTarget =
          idealRoot + _tanh((desiredRoot - idealRoot) / 0.38) * maxDeflect;
      final steerWeight = ((heightAboveBase - 32.0) / 60.0).clamp(0.0, 1.0);
      candidateRoot = _lerp(
        _rootAngleTarget,
        elasticTarget,
        0.22 + 0.38 * steerWeight,
      );
    } else {
      candidateRoot = _lerp(_rootAngleTarget, idealRoot, 0.08);
    }

    final targetGeo = _geometry(rootAngleOverride: candidateRoot);
    final targetProj = targetGeo.project(position);
    final effectiveDist = math.min(proj.distance, targetProj.distance);
    final tipPoint = targetGeo.sample(1.0).point;
    final pastTipSide = targetGeo.mirror
        ? position.dx > tipPoint.dx + 48.0
        : position.dx < tipPoint.dx - 48.0;
    final verticalFromTip = (position.dy - tipPoint.dy).abs();

    // Forgiving inside-arc corridor: cutting through the concave hollow or
    // extending straight past the arc end never cancels; deliberate cancel
    // requires moving clearly past the arc end AND significantly up or down,
    // or pulling far away from the upper arc.
    final inCancelZone = pastTipSide
        ? (verticalFromTip > 92.0 && effectiveDist > 96.0)
        : (heightAboveBase > 84.0 &&
              (effectiveDist > _cancelDistance ||
                  distFromStart > targetGeo.arcLength + 150.0));
    if (inCancelZone) return enterCancel();

    final prev = _prevPointer ?? position;
    final delta = position - prev;
    if (delta.distance < 1.8 && !_cancelled) return false;

    final wasCancelled = _cancelled;
    _cancelled = false;
    _rootAngleTarget = candidateRoot;

    // Velocity-adaptive magnetic detent hysteresis via unit-tangent speed.
    final tangent = targetGeo.sample(targetProj.u).tangent;
    final dsPx = delta.dx * tangent.dx + delta.dy * tangent.dy;
    final rawSpeed = dsPx.abs() / dtSec;
    _smoothArcSpeed = _lerp(
      _smoothArcSpeed,
      rawSpeed,
      rawSpeed < _smoothArcSpeed ? 0.55 : 0.22,
    );
    final speedT = ((_smoothArcSpeed - 140.0) / (620.0 - 140.0)).clamp(
      0.0,
      1.0,
    );
    final hyst = _lerp(0.24, 0.02, speedT * speedT * (3.0 - 2.0 * speedT));

    final maxIdx = _choices.length - 1;
    final directFloat = maxIdx <= 0
        ? 0.0
        : ((targetProj.u - 0.05) / 0.90).clamp(0.0, 1.0) * maxIdx;

    var nextIdx = _previewIndex;
    while (directFloat > nextIdx + 0.5 + hyst && nextIdx < maxIdx) {
      nextIdx += 1;
    }
    while (directFloat < nextIdx - 0.5 - hyst && nextIdx > 0) {
      nextIdx -= 1;
    }

    final changed = wasCancelled || nextIdx != _previewIndex;
    if (nextIdx != _previewIndex) {
      final step = nextIdx - _previewIndex;
      _previewIndex = nextIdx;
      _triggerDetent(step);
    }

    _prevPointer = position;
    _lastMoveTime = now;
    if (snapImmediate) snapToTargets();
    _emit(layout: changed);
    return changed;
  }

  void endDrag() {
    _dragging = false;
    _prevPointer = null;
    _emit(layout: true);
  }

  void step(double dt) {
    final clampedDt = dt.clamp(0.001, 0.033);
    final targetSpec = _specFor(currentEffort);
    final isDark = _brightness == Brightness.dark;
    final Color targetColor = _isRainbowActive
        ? _rainbowAt(_time * 0.35, isDark)
        : reasoningArcLevelColor(currentEffort, _brightness);
    final k = 1.0 - math.exp(-clampedDt * 18.0);
    final kColor = 1.0 - math.exp(-clampedDt * 9.0);

    final prevSmoothIndex = _smoothIndex;
    final prevDragFocus = _dragFocus;
    final prevRootAngle = _rootAngle;
    final prevSweepFlex = _sweepFlex;
    final prevColor = _smoothColor;

    _smoothIndex = _lerp(_smoothIndex, _previewIndex.toDouble(), k);
    if (_dragging && !_cancelled && _lastMoveTime != null) {
      if (DateTime.now().difference(_lastMoveTime!).inMilliseconds > 45) {
        _smoothArcSpeed = _lerp(
          _smoothArcSpeed,
          0.0,
          1.0 - math.exp(-clampedDt * 14.0),
        );
      }
    }
    _smoothEnergy = _lerp(
      _smoothEnergy,
      _cancelled ? 0.0 : targetSpec.energy,
      kColor,
    );
    _smoothRush = _lerp(
      _smoothRush,
      _cancelled ? 0.0 : targetSpec.rush,
      kColor,
    );
    _smoothCount = _lerp(
      _smoothCount,
      _cancelled ? 0.0 : targetSpec.particles.toDouble(),
      kColor,
    );
    _smoothRows = _lerp(_smoothRows, targetSpec.waveRows.toDouble(), kColor);
    _smoothColor = Color.lerp(_smoothColor, targetColor, kColor) ?? targetColor;
    _dragFocus = _lerp(
      _dragFocus,
      _tapMode ? 0.0 : 1.0,
      1.0 - math.exp(-clampedDt * 12.0),
    );

    const swivelK = 105.0;
    const swivelD = 12.0;
    const flexK = 95.0;
    const flexD = 10.0;
    _rootAngleVel +=
        ((_rootAngleTarget - _rootAngle) * swivelK - _rootAngleVel * swivelD) *
        clampedDt;
    _rootAngle += _rootAngleVel * clampedDt;

    _sweepFlexVel +=
        (-_sweepFlex * flexK - _sweepFlexVel * flexD + _rootAngleVel * 4.2) *
        clampedDt;
    _sweepFlex = (_sweepFlex + _sweepFlexVel * clampedDt).clamp(-0.28, 0.28);

    _time += clampedDt;
    _detentPulse = math.max(0.0, _detentPulse - clampedDt * 3.8);

    final rushStep = clampedDt * _smoothRush * 0.52;
    if (rushStep > 0) {
      for (final p in _particles) {
        p.u += rushStep * p.speedMul;
        if (p.u > 1.0) p.u -= 1.0;
      }
    }

    final layoutChanged =
        (_smoothIndex - prevSmoothIndex).abs() > 0.002 ||
        (_dragFocus - prevDragFocus).abs() > 0.002 ||
        (_rootAngle - prevRootAngle).abs() > 0.0005 ||
        (_sweepFlex - prevSweepFlex).abs() > 0.0005 ||
        _smoothColor != prevColor;
    _emit(layout: layoutChanged);
  }

  void _triggerDetent(int delta) {
    _detentPulse = 1.0;
    _sweepFlexVel += (delta > 0 ? 1.0 : -1.0) * 0.9;
  }
}

class _LayoutSignal extends ChangeNotifier {
  void bump() => notifyListeners();
}

/// Full-viewport overlay hosting the curved elastic thinking-level arc,
/// isolated particle canvas, floating readout pill, and real interactive
/// option chips for direct tapping and screen-reader navigation.
class ChatReasoningArcOverlay extends StatefulWidget {
  const ChatReasoningArcOverlay({
    super.key,
    required this.controller,
    required this.interactive,
    required this.labelFor,
    required this.onSelect,
    required this.onDismiss,
    required this.onDragChanged,
  });

  final ReasoningArcController controller;
  final bool interactive;
  final String Function(String effort, {required bool compact}) labelFor;
  final ValueChanged<String> onSelect;
  final VoidCallback onDismiss;
  final VoidCallback onDragChanged;

  @override
  State<ChatReasoningArcOverlay> createState() =>
      _ChatReasoningArcOverlayState();
}

class _ChatReasoningArcOverlayState extends State<ChatReasoningArcOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  Duration _lastElapsed = Duration.zero;
  bool _panActive = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(ChatReasoningArcOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  bool get _canAnimate =>
      mounted &&
      TickerMode.valuesOf(context).enabled &&
      !MediaQuery.disableAnimationsOf(context);

  void _syncTicker() {
    if (_canAnimate) {
      if (!_ticker.isActive) {
        _lastElapsed = Duration.zero;
        _ticker.start();
      }
    } else {
      if (_ticker.isActive) _ticker.stop();
      widget.controller.snapToTargets();
    }
  }

  void _onTick(Duration elapsed) {
    if (_lastElapsed == Duration.zero) {
      _lastElapsed = elapsed;
      return;
    }
    final dt = (elapsed - _lastElapsed).inMicroseconds / 1e6;
    _lastElapsed = elapsed;
    widget.controller.step(dt);
  }

  Offset? _toLocal(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox?;
    return box?.globalToLocal(globalPosition);
  }

  String? _hitTestArcOrChip(Offset point) {
    final geo = widget.controller._geometry();
    final choices = widget.controller.choices;
    if (choices.isEmpty) return null;

    // 1. Direct hit anywhere on or near the curved arc track selects the nearest stop.
    final proj = geo.project(point);
    if (proj.distance <= _ArcGeometry.trackWidth * 0.5 + 22.0) {
      final maxIdx = choices.length - 1;
      final idx = maxIdx <= 0
          ? 0
          : (((proj.u - 0.05) / 0.90).clamp(0.0, 1.0) * maxIdx).round();
      return choices[idx.clamp(0, maxIdx)];
    }

    // 2. Generous fallback around every stop dot and its outer chip center.
    String? best;
    var bestDist = 42.0;
    for (var i = 0; i < choices.length; i++) {
      final s = geo.sample(geo.stopU(i, choices.length));
      final chipCenter =
          s.point - s.inwardNormal * (_ArcGeometry.trackWidth * 0.5 + 28.0);
      final d = math.min(
        (point - s.point).distance,
        (point - chipCenter).distance,
      );
      if (d < bestDist) {
        bestDist = d;
        best = choices[i];
      }
    }
    return best;
  }

  void _handleBackdropTapUp(TapUpDetails details) {
    if (!widget.interactive) return;
    final point = _toLocal(details.globalPosition);
    if (point != null) {
      final hit = _hitTestArcOrChip(point);
      if (hit != null) {
        widget.onSelect(hit);
        return;
      }
    }
    widget.onDismiss();
  }

  void _handlePanStart(DragStartDetails details) {
    if (!widget.interactive) return;
    final point = _toLocal(details.globalPosition);
    if (point == null) return;
    if (widget.controller._geometry().project(point).distance > 74.0) return;
    _panActive = true;
    widget.controller.beginDrag(point, fromTrigger: false);
    widget.onDragChanged();
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (!_panActive || !widget.interactive) return;
    final point = _toLocal(details.globalPosition);
    if (point == null) return;
    if (widget.controller.updateDrag(
      point,
      fromTrigger: false,
      snapImmediate: !_canAnimate,
    )) {
      widget.onDragChanged();
    }
  }

  void _handlePanEnd(DragEndDetails _) {
    if (!_panActive) return;
    _panActive = false;
    final selected = widget.controller.selectedEffort;
    widget.controller.endDrag();
    if (selected != null) {
      widget.onSelect(selected);
    } else {
      widget.onDismiss();
    }
  }

  void _handlePanCancel() {
    if (!_panActive) return;
    _panActive = false;
    widget.controller.endDrag();
  }

  Size _measureChipSize(
    String text, {
    required TextStyle style,
    required double minWidth,
    required double padX,
    required double height,
    required TextScaler textScaler,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    return Size(math.max(minWidth, tp.width + padX * 2.0), height);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final controller = widget.controller;
    final rawScale = MediaQuery.textScalerOf(context).scale(1);
    final compactLabels = rawScale > 1.3;
    final chipTextScaler = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: 1.45);

    final paintedLayer = Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _ReasoningArcPainter(
              controller: controller,
              tokens: tokens,
              reducedMotion: !_canAnimate,
            ),
          ),
        ),
      ),
    );

    return IgnorePointer(
      ignoring: !widget.interactive,
      child: ListenableBuilder(
        listenable: controller.layoutListenable,
        child: paintedLayer,
        builder: (context, staticPaintedLayer) {
          final geo = controller._geometry();
          final choices = controller.choices;
          final df = controller._dragFocus;
          final accent = controller._smoothColor;
          final accentBright = _brightAccent(accent, isDark);

          return Stack(
            key: const Key('composer-reasoning-selector'),
            children: [
              if (widget.interactive)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: _handleBackdropTapUp,
                    onPanStart: _handlePanStart,
                    onPanUpdate: _handlePanUpdate,
                    onPanEnd: _handlePanEnd,
                    onPanCancel: _handlePanCancel,
                    child: const SizedBox.expand(),
                  ),
                ),
              staticPaintedLayer!,
              for (var i = 0; i < choices.length; i++)
                _buildChip(
                  context,
                  index: i,
                  effort: choices[i],
                  count: choices.length,
                  geo: geo,
                  tokens: tokens,
                  isDark: isDark,
                  accent: accent,
                  accentBright: accentBright,
                  df: df,
                  rawScale: rawScale,
                  compactLabels: compactLabels,
                  chipTextScaler: chipTextScaler,
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildChip(
    BuildContext context, {
    required int index,
    required String effort,
    required int count,
    required _ArcGeometry geo,
    required WingTokens tokens,
    required bool isDark,
    required Color accent,
    required Color accentBright,
    required double df,
    required double rawScale,
    required bool compactLabels,
    required TextScaler chipTextScaler,
  }) {
    final controller = widget.controller;
    final isSel = !controller._cancelled && index == controller._previewIndex;
    final lens = _lensFactor(index, controller._smoothIndex);
    final metrics = _chipMetrics(index, controller._smoothIndex, isSel, df);
    final label = widget.labelFor(effort, compact: compactLabels);

    final fontSize = _lerp(
      isSel ? 12.2 : 11.3,
      isSel ? 14.5 : _lerp(10.5, 12.6, lens),
      df,
    );
    final padX = _lerp(
      isSel ? 8.5 : 7.0,
      isSel ? 11.0 : _lerp(6.5, 8.5, lens),
      df,
    );
    final minW = _lerp(
      isSel ? 40.0 : 34.0,
      isSel ? 48.0 : _lerp(31.0, 40.0, lens),
      df,
    );
    final pillH =
        _lerp(isSel ? 23.0 : 20.0, isSel ? 27.0 : _lerp(18.0, 22.0, lens), df) *
        (rawScale > 1.3 ? 1.15 : 1.0);
    final textStyle = tokens.typography.label.copyWith(
      fontSize: fontSize,
      fontWeight: isSel ? FontWeight.w700 : FontWeight.w600,
      height: 1.05,
      color: isSel ? (isDark ? accentBright : accent) : tokens.onSurface,
    );
    final size = _measureChipSize(
      label,
      style: textStyle,
      minWidth: minW,
      padX: padX,
      height: pillH,
      textScaler: chipTextScaler,
    );
    final rect = geo.chipRect(
      index: index,
      count: count,
      chipSize: size,
      gap: metrics.gap,
    );

    return Positioned.fromRect(
      rect: rect,
      child: Opacity(
        opacity: metrics.alpha.clamp(0.0, 1.0),
        child: Semantics(
          button: widget.interactive,
          selected: isSel,
          label: reasoningArcFullLabel(effort),
          child: GestureDetector(
            key: Key('composer-reasoning-choice-$effort'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.interactive ? () => widget.onSelect(effort) : null,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: isSel
                    ? Color.alphaBlend(
                        accent.withValues(alpha: isDark ? 0.20 : 0.13),
                        tokens.raised.withValues(alpha: isDark ? 0.96 : 0.98),
                      )
                    : tokens.raised.withValues(alpha: isDark ? 0.90 : 0.95),
                borderRadius: BorderRadius.circular(rect.height * 0.5),
                border: Border.all(
                  color: isSel
                      ? accent
                      : tokens.border.withValues(alpha: isDark ? 0.85 : 0.95),
                  width: isSel ? 1.5 : 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: isSel
                        ? accent.withValues(alpha: isDark ? 0.34 : 0.20)
                        : Colors.black.withValues(alpha: isDark ? 0.32 : 0.10),
                    blurRadius: isSel ? 10 : 5,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Center(
                child: MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: chipTextScaler),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: textStyle,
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

class _ReasoningArcPainter extends CustomPainter {
  _ReasoningArcPainter({
    required this.controller,
    required this.tokens,
    required this.reducedMotion,
  }) : super(repaint: controller);

  final ReasoningArcController controller;
  final WingTokens tokens;
  final bool reducedMotion;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || controller.choices.isEmpty) return;

    final geo = controller._geometry();
    final isDark = tokens.brightness == Brightness.dark;
    final accent = controller._smoothColor;
    final accentBright = _brightAccent(accent, isDark);
    final cancelled = controller._cancelled;
    final energy = cancelled ? 0.0 : controller._smoothEnergy;
    final rush = cancelled ? 0.0 : controller._smoothRush;
    final tActive = geo.stopU(
      controller._smoothIndex,
      controller.choices.length,
    );
    final thumbPoint = geo.sample(tActive).point;

    _paintTrack(
      canvas,
      geo: geo,
      thumbPoint: thumbPoint,
      tActive: tActive,
      accent: accent,
      energy: energy,
      cancelled: cancelled,
      isDark: isDark,
    );
    if (energy > 0.02 && !cancelled) {
      _paintParticles(
        canvas,
        geo: geo,
        tActive: tActive,
        accent: accent,
        accentBright: accentBright,
        energy: energy,
        rush: rush,
      );
    }
    _paintStopsAndThumb(
      canvas,
      geo: geo,
      thumbPoint: thumbPoint,
      accent: accent,
      accentBright: accentBright,
      cancelled: cancelled,
      isDark: isDark,
    );
    _paintReadout(
      canvas,
      geo: geo,
      accent: accent,
      energy: energy,
      cancelled: cancelled,
    );
  }

  void _paintTrack(
    Canvas canvas, {
    required _ArcGeometry geo,
    required Offset thumbPoint,
    required double tActive,
    required Color accent,
    required double energy,
    required bool cancelled,
    required bool isDark,
  }) {
    const trackW = _ArcGeometry.trackWidth;
    final arcRect = Rect.fromCircle(center: geo.center, radius: geo.radius);

    // Ambient radial glow centered on the active ring.
    final glowRadius = (geo.arcLength * 0.72).clamp(130.0, 220.0);
    canvas.drawCircle(
      thumbPoint,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            (cancelled ? tokens.danger : accent).withValues(
              alpha: cancelled ? 0.12 : (0.07 + energy * 0.15),
            ),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: thumbPoint, radius: glowRadius)),
    );

    // Pure circular glass track capsule.
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      arcRect,
      geo.startAngle,
      geo.sweep,
      false,
      stroke
        ..strokeWidth = trackW + 2.4
        ..color = cancelled ? tokens.danger : tokens.border,
    );
    canvas.drawArc(
      arcRect,
      geo.startAngle,
      geo.sweep,
      false,
      stroke
        ..strokeWidth = trackW
        ..color = tokens.raised,
    );
    if (tActive > 0.02 && !cancelled) {
      canvas.drawArc(
        arcRect,
        geo.startAngle,
        geo.sweep * tActive,
        false,
        stroke
          ..strokeWidth = math.max(4.0, trackW - 4.0)
          ..color = accent.withValues(alpha: isDark ? 0.16 : 0.12),
      );
    }

    // Quiet embossed dot grid ahead of the active selection.
    final quietDot = Paint()
      ..color = tokens.muted.withValues(alpha: isDark ? 0.16 : 0.18);
    final quietSpacing = (trackW * 0.21).clamp(4.0, 11.0);
    for (var i = 0; i <= 42; i++) {
      final u = i / 42.0;
      if (u <= tActive && !cancelled) continue;
      final s = geo.sample(u);
      for (var row = -1; row <= 1; row++) {
        canvas.drawCircle(
          s.point + s.inwardNormal * (row * quietSpacing),
          1.0,
          quietDot,
        );
      }
    }
  }

  void _paintParticles(
    Canvas canvas, {
    required _ArcGeometry geo,
    required double tActive,
    required Color accent,
    required Color accentBright,
    required double energy,
    required double rush,
  }) {
    const trackW = _ArcGeometry.trackWidth;
    final arcSteps = math.max(16, (tActive * 88.0).floor());
    final rows = math.max(2, controller._smoothRows.round());
    final phase = reducedMotion ? 1.2 : controller._time * (1.6 + rush * 1.9);
    final maxDisp = (trackW * 0.42) * (0.28 + energy * 0.72);
    final isDark = tokens.brightness == Brightness.dark;
    final rainbow = controller._isRainbowActive;
    final persistDual = controller._isPersistentActive;
    final dotPaint = Paint();

    for (var i = 0; i <= arcSteps; i++) {
      final u = (i / math.max(1, arcSteps)) * tActive;
      final s = geo.sample(u);
      final pinch =
          1.0 -
          controller._detentPulse *
              0.52 *
              math.exp(-math.pow((u - tActive) / 0.085, 2));
      final stepBase = rainbow
          ? _rainbowAt(
              u * 1.15 - (reducedMotion ? 0.0 : controller._time * 0.55),
              isDark,
            )
          : accent;
      final stepBright = rainbow
          ? _brightAccent(stepBase, isDark)
          : accentBright;

      for (var j = 0; j < rows; j++) {
        final v = rows == 1 ? 0.0 : (j / (rows - 1)) * 2.0 - 1.0;
        final w1 = math.sin(u * (14.0 + energy * 20.0) - phase + j * 0.65);
        final w2 = math.sin(
          u * (24.0 + energy * 28.0) - phase * 1.45 - j * 0.4,
        );
        final inter = (w1 + w2 * (0.35 + energy * 0.65)) * 0.5;
        final lat =
            ((v * (0.52 - energy * 0.14) + inter * 0.60) * maxDisp * pinch)
                .clamp(-trackW * 0.42, trackW * 0.42);
        final lum = 0.22 + 0.78 * inter.abs();
        final alpha =
            (0.14 + lum * (0.28 + energy * 0.24)) *
            (0.55 + 0.45 * (u / math.max(0.01, tActive)));
        // Persistent mixes two interwoven wave types: deep obsidian black & molten gold.
        final Color waveColor;
        if (persistDual && j.isOdd) {
          waveColor = const Color(
            0xFF05070B,
          ).withValues(alpha: (alpha * 1.25).clamp(0.0, 0.92));
        } else {
          waveColor = (lum > 0.72 ? stepBright : stepBase).withValues(
            alpha: alpha.clamp(0.0, 1.0),
          );
        }
        dotPaint.color = waveColor;
        canvas.drawCircle(
          s.point + s.inwardNormal * lat,
          0.75 + lum * (0.38 + energy * 0.42),
          dotPaint,
        );
      }
    }

    final activeCount = math.min(
      controller._particles.length,
      controller._smoothCount.round(),
    );
    final streakLen = reducedMotion ? 0.0 : (0.009 + rush * 0.020);
    final streakPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < activeCount; i++) {
      final pt = controller._particles[i];
      final uHead = pt.u * tActive;
      if (uHead <= 0.008 || uHead >= tActive - 0.006) continue;
      final headSample = geo.sample(uHead);
      final sway =
          math.sin(
            uHead * 12.0 -
                (reducedMotion ? 0.0 : controller._time * (2.0 + rush * 0.8)) +
                pt.phase,
          ) *
          2.1 *
          energy;
      final lat = (pt.lane * (trackW * 0.36) + sway).clamp(
        -trackW * 0.40,
        trackW * 0.40,
      );
      final head = headSample.point + headSample.inwardNormal * lat;
      final edgeFade = math.sin((uHead / math.max(0.01, tActive)) * math.pi);
      final alpha = ((0.35 + energy * 0.60) * (0.3 + 0.7 * edgeFade)).clamp(
        0.0,
        0.95,
      );
      final bool isBlackParticle = persistDual && i.isOdd;
      final Color ptColor;
      if (rainbow) {
        ptColor = _brightAccent(
          _rainbowAt(
            uHead * 1.15 - (reducedMotion ? 0.0 : controller._time * 0.55),
            isDark,
          ),
          isDark,
        );
      } else if (isBlackParticle) {
        ptColor = const Color(0xFF05070B);
      } else if (persistDual) {
        ptColor = isDark
            ? (i % 4 == 0 ? const Color(0xFFFEF08A) : const Color(0xFFF5B83D))
            : (i % 4 == 0 ? const Color(0xFFD97706) : const Color(0xFFB45309));
      } else {
        ptColor = accentBright;
      }
      final effectiveAlpha = isBlackParticle
          ? (alpha * 1.12).clamp(0.0, 0.96)
          : alpha;

      if (streakLen > 0.012) {
        final tailSample = geo.sample(
          math.max(0.003, uHead - streakLen * pt.speedMul),
        );
        streakPaint
          ..color = ptColor.withValues(alpha: effectiveAlpha * 0.62)
          ..strokeWidth = 0.75 + pt.size * (0.30 + energy * 0.40);
        canvas.drawLine(
          tailSample.point + tailSample.inwardNormal * lat,
          head,
          streakPaint,
        );
      }

      dotPaint.color = ptColor.withValues(alpha: effectiveAlpha);
      canvas.drawCircle(
        head,
        0.85 + pt.size * (0.30 + energy * 0.36),
        dotPaint,
      );
    }
  }

  void _paintStopsAndThumb(
    Canvas canvas, {
    required _ArcGeometry geo,
    required Offset thumbPoint,
    required Color accent,
    required Color accentBright,
    required bool cancelled,
    required bool isDark,
  }) {
    final count = controller.choices.length;
    final df = controller._dragFocus;
    const rimStart = _ArcGeometry.trackWidth * 0.5 + 2.0;
    const thumbRadius = 21.0;
    final dotPaint = Paint();
    final tickPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < count; i++) {
      final s = geo.sample(geo.stopU(i, count));
      final isSel = !cancelled && i == controller._previewIndex;
      final lens = _lensFactor(i, controller._smoothIndex);
      final metrics = _chipMetrics(i, controller._smoothIndex, isSel, df);

      dotPaint.color =
          (i <= controller._previewIndex && !cancelled
                  ? accentBright
                  : tokens.muted)
              .withValues(
                alpha: isSel
                    ? 1.0
                    : (i <= controller._previewIndex ? 0.85 : 0.56),
              );
      canvas.drawCircle(
        s.point,
        isSel ? _lerp(3.8, 4.6, df) : _lerp(2.2, 2.1 + lens * 1.0, df),
        dotPaint,
      );

      final outward = -s.inwardNormal;
      tickPaint
        ..strokeWidth = isSel ? 1.9 : 1.2
        ..color = (isSel ? accent : tokens.muted).withValues(
          alpha: (isSel ? 1.0 : 0.45) * metrics.alpha,
        );
      canvas.drawLine(
        s.point + outward * rimStart,
        s.point + outward * (rimStart + metrics.gap - 1.5),
        tickPaint,
      );
    }

    // Translucent glass ring thumb (obsidian black center + molten gold ring on Persistent).
    final persistDual = controller._isPersistentActive;
    canvas.drawCircle(
      thumbPoint,
      thumbRadius,
      Paint()..color = tokens.raised.withValues(alpha: isDark ? 0.86 : 0.94),
    );
    canvas.drawCircle(
      thumbPoint,
      thumbRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.3
        ..color = cancelled ? tokens.danger : accentBright,
    );
    canvas.drawCircle(
      thumbPoint,
      persistDual ? 4.4 : 3.5,
      Paint()
        ..color = cancelled
            ? tokens.danger
            : (persistDual ? const Color(0xFF05070B) : accent),
    );

    if (controller._dragging && cancelled) {
      _drawDashedLine(
        canvas,
        thumbPoint,
        controller._pointer,
        Paint()
          ..color = tokens.danger.withValues(alpha: 0.60)
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _paintReadout(
    Canvas canvas, {
    required _ArcGeometry geo,
    required Color accent,
    required double energy,
    required bool cancelled,
  }) {
    final activeEffort = controller.currentEffort;
    final title = cancelled
        ? 'Release to cancel'
        : reasoningArcFullLabel(activeEffort);
    final sub = cancelled
        ? 'Keeps ${reasoningArcFullLabel(controller.committedEffort)}'
        : _specFor(activeEffort).description;

    final titlePainter = TextPainter(
      text: TextSpan(
        text: title,
        style: tokens.typography.label.copyWith(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: cancelled ? tokens.danger : tokens.onSurface,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: geo.viewport.width - 56.0);

    final subPainter = TextPainter(
      text: TextSpan(
        text: sub,
        style: tokens.typography.label.copyWith(
          fontSize: 11.0,
          fontWeight: FontWeight.w500,
          color: tokens.muted,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: geo.viewport.width - 48.0);

    final boxW = math.min(
      geo.viewport.width - 24.0,
      math.max(
        136.0,
        math.max(titlePainter.width + 38.0, subPainter.width + 28.0),
      ),
    );
    const boxH = 46.0;
    final tip = geo.sample(1.0).point;
    final preferredCenterX = geo.mirror ? geo.viewport.width - 114.0 : 114.0;
    final bx = (preferredCenterX - boxW * 0.5)
        .clamp(12.0, math.max(12.0, geo.viewport.width - boxW - 12.0))
        .toDouble();
    final by = math
        .min(tip.dy - 104.0, geo.start.dy - geo.arcLength * 1.02)
        .clamp(
          geo.topInset + 10.0,
          math.max(geo.topInset + 10.0, geo.viewport.height - boxH - 12.0),
        )
        .toDouble();
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(bx, by, boxW, boxH),
      const Radius.circular(11.0),
    );

    canvas.drawRRect(
      rrect,
      Paint()
        ..color = tokens.raised.withValues(
          alpha: tokens.brightness == Brightness.dark ? 0.95 : 0.97,
        ),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..color = cancelled ? tokens.danger : accent.withValues(alpha: 0.58),
    );
    canvas.drawCircle(
      Offset(bx + 15.0, by + 16.5),
      4.0,
      Paint()
        ..color = cancelled
            ? tokens.danger
            : (energy > 0 ? accent : tokens.muted),
    );

    titlePainter.paint(canvas, Offset(bx + 26.0, by + 7.5));
    subPainter.paint(canvas, Offset(bx + 14.0, by + 27.0));
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    final total = (b - a).distance;
    if (total <= 1.0) return;
    final dir = (b - a) / total;
    for (var d = 0.0; d < total; d += 9.0) {
      canvas.drawLine(a + dir * d, a + dir * math.min(total, d + 4.5), paint);
    }
  }

  @override
  bool shouldRepaint(_ReasoningArcPainter oldDelegate) =>
      !identical(oldDelegate.controller, controller) ||
      oldDelegate.tokens != tokens ||
      oldDelegate.reducedMotion != reducedMotion;
}
