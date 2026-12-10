import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/transcript_timeline_rail.dart';
import '../theme/wing_theme.dart';

/// Immutable scroll-driven observation consumed by [TranscriptTimelineRail].
@immutable
final class TimelineRailViewportState {
  const TimelineRailViewportState({
    this.activeIndex = 0,
    this.visibleIndices = const <int>{},
    this.scrollSerial = 0,
  });

  final int activeIndex;
  final Set<int> visibleIndices;
  final int scrollSerial;

  @override
  bool operator ==(Object other) =>
      other is TimelineRailViewportState &&
      other.activeIndex == activeIndex &&
      other.scrollSerial == scrollSerial &&
      setEquals(other.visibleIndices, visibleIndices);

  @override
  int get hashCode =>
      Object.hash(activeIndex, scrollSerial, Object.hashAllUnordered(visibleIndices));
}

/// Right-edge horizontal-tick conversation timeline rail shared by all
/// `ProfileTranscript` surfaces (normal chats, Bot Chats, group discussions,
/// and child runs). Fades quietly when idle, wakes on scroll or touch, scrubs
/// with Gaussian fish-eye magnification and a floating preview card, and jumps
/// directly on tap or release.
class TranscriptTimelineRail extends StatefulWidget {
  const TranscriptTimelineRail({
    super.key,
    required this.entries,
    required this.viewportState,
    required this.onJump,
    this.busyRowId,
  });

  final List<TimelineRailEntry> entries;
  final ValueListenable<TimelineRailViewportState> viewportState;
  final ValueChanged<TimelineRailEntry> onJump;
  final int? busyRowId;

  static const int _maxPaintedTicks = 48;
  static const double _idleOpacity = 0.16;
  static const double _hitWidth = 24.0;
  static const double _rightInset = 4.0;

  @override
  State<TranscriptTimelineRail> createState() => _TranscriptTimelineRailState();
}

class _TranscriptTimelineRailState extends State<TranscriptTimelineRail>
    with SingleTickerProviderStateMixin {
  Timer? _idleTimer;
  late final AnimationController _busyPulse;
  bool _awake = false;
  bool _focused = false;
  bool _scrubbing = false;
  int? _candidateIndex;
  double? _pointerFraction;
  double _fingerViewportY = 0;
  int _lastScrollSerial = 0;

  @override
  void initState() {
    super.initState();
    _lastScrollSerial = widget.viewportState.value.scrollSerial;
    widget.viewportState.addListener(_onViewportChanged);
    _busyPulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBusyPulse();
  }

  @override
  void didUpdateWidget(covariant TranscriptTimelineRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewportState != widget.viewportState) {
      oldWidget.viewportState.removeListener(_onViewportChanged);
      _lastScrollSerial = widget.viewportState.value.scrollSerial;
      widget.viewportState.addListener(_onViewportChanged);
    }
    if (oldWidget.busyRowId != widget.busyRowId) {
      _syncBusyPulse();
    }
    if (_candidateIndex != null && _candidateIndex! >= widget.entries.length) {
      _candidateIndex = widget.entries.isEmpty
          ? null
          : widget.entries.length - 1;
    }
  }

  void _syncBusyPulse() {
    final active =
        widget.busyRowId != null &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (active) {
      if (!_busyPulse.isAnimating) {
        _busyPulse.repeat(reverse: true);
      }
    } else {
      if (_busyPulse.isAnimating) {
        _busyPulse.stop();
      }
      _busyPulse.value = 0;
    }
  }

  void _onViewportChanged() {
    if (!mounted) return;
    final serial = widget.viewportState.value.scrollSerial;
    if (serial != _lastScrollSerial) {
      _lastScrollSerial = serial;
      _wakeBriefly();
    }
  }

  void _wakeBriefly() {
    _idleTimer?.cancel();
    if (!_awake) {
      setState(() => _awake = true);
    }
    _idleTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted && !_scrubbing && !_focused) {
        setState(() => _awake = false);
      }
    });
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    widget.viewportState.removeListener(_onViewportChanged);
    _busyPulse.dispose();
    super.dispose();
  }

  int _indexForLocalY(double localY, double railHeight) {
    final count = widget.entries.length;
    if (count <= 1) return 0;
    const pad = 8.0;
    final inner = math.max(1.0, railHeight - pad * 2);
    final fraction = ((localY - pad) / inner).clamp(0.0, 1.0);
    return (fraction * (count - 1)).round().clamp(0, count - 1);
  }

  double _fractionForLocalY(double localY, double railHeight) {
    const pad = 8.0;
    final inner = math.max(1.0, railHeight - pad * 2);
    return ((localY - pad) / inner).clamp(0.0, 1.0);
  }

  void _beginScrub(
    double localY,
    double railTop,
    double railHeight,
  ) {
    _idleTimer?.cancel();
    final idx = _indexForLocalY(localY, railHeight);
    final frac = _fractionForLocalY(localY, railHeight);
    setState(() {
      _awake = true;
      _scrubbing = true;
      _candidateIndex = idx;
      _pointerFraction = frac;
      _fingerViewportY = railTop + localY;
    });
  }

  void _updateScrub(
    double localY,
    double railTop,
    double railHeight,
  ) {
    if (!_scrubbing) return;
    final idx = _indexForLocalY(localY, railHeight);
    final frac = _fractionForLocalY(localY, railHeight);
    if (idx != _candidateIndex) {
      unawaited(HapticFeedback.selectionClick());
    }
    setState(() {
      _candidateIndex = idx;
      _pointerFraction = frac;
      _fingerViewportY = railTop + localY;
    });
  }

  void _endScrub({required bool commit}) {
    final target = _candidateIndex;
    setState(() {
      _scrubbing = false;
      _candidateIndex = null;
      _pointerFraction = null;
    });
    _wakeBriefly();
    if (commit && target != null && target >= 0 && target < widget.entries.length) {
      widget.onJump(widget.entries[target]);
    }
  }

  void _tapAt(double localY, double railHeight) {
    if (widget.entries.isEmpty) return;
    _wakeBriefly();
    final idx = _indexForLocalY(localY, railHeight);
    unawaited(HapticFeedback.selectionClick());
    widget.onJump(widget.entries[idx]);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || widget.entries.isEmpty) {
      return KeyEventResult.ignored;
    }
    final active = widget.viewportState.value.activeIndex.clamp(
      0,
      widget.entries.length - 1,
    );
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => math.max(0, active - 1),
      LogicalKeyboardKey.arrowDown => math.min(
        widget.entries.length - 1,
        active + 1,
      ),
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => widget.entries.length - 1,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    _wakeBriefly();
    widget.onJump(widget.entries[next]);
    return KeyEventResult.handled;
  }

  ({int start, int end}) _visibleSlice(int focusIndex) {
    final total = widget.entries.length;
    if (total <= TranscriptTimelineRail._maxPaintedTicks) {
      return (start: 0, end: total);
    }
    const maxCount = TranscriptTimelineRail._maxPaintedTicks;
    var start = focusIndex - maxCount ~/ 2;
    if (start < 0) start = 0;
    if (start + maxCount > total) start = total - maxCount;
    return (start: start, end: start + maxCount);
  }

  String _formatClock(DateTime timestamp) {
    final local = timestamp.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.entries.length;
    if (count < 2) return const SizedBox.shrink();

    final tokens = WingTokens.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportHeight = constraints.maxHeight;
        final viewportWidth = constraints.maxWidth;
        if (viewportHeight < 96 || viewportWidth < 120) {
          return const SizedBox.shrink();
        }

        final paintedCount = math.min(
          count,
          TranscriptTimelineRail._maxPaintedTicks,
        );
        final maxRailHeight = math.max(72.0, viewportHeight * 0.54);
        final pitch = ((maxRailHeight - 16.0) / paintedCount).clamp(6.5, 12.0);
        final railHeight = math.max(
          48.0,
          math.min(maxRailHeight, paintedCount * pitch + 16.0),
        );
        final railTop = (viewportHeight - railHeight) / 2;

        return ValueListenableBuilder<TimelineRailViewportState>(
          valueListenable: widget.viewportState,
          builder: (context, vp, _) {
            final activeIndex = vp.activeIndex.clamp(0, count - 1);
            final focusIndex = _candidateIndex ?? activeIndex;
            final slice = _visibleSlice(focusIndex);
            final sliceCount = slice.end - slice.start;
            final pointerInSlice = _scrubbing && _pointerFraction != null
                ? _pointerFraction! * (sliceCount - 1)
                : null;
            final visibleOpacity =
                _awake || _scrubbing || _focused || widget.busyRowId != null
                ? 1.0
                : TranscriptTimelineRail._idleOpacity;
            final activeEntry = widget.entries[activeIndex];
            final candidateEntry =
                _scrubbing &&
                    _candidateIndex != null &&
                    _candidateIndex! < count
                ? widget.entries[_candidateIndex!]
                : null;

            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  right: 0,
                  top: railTop,
                  width: TranscriptTimelineRail._hitWidth,
                  height: railHeight,
                  child: Focus(
                    onFocusChange: (focused) {
                      setState(() => _focused = focused);
                      if (!focused) _wakeBriefly();
                    },
                    onKeyEvent: _handleKey,
                    child: Semantics(
                      container: true,
                      label: 'Conversation timeline',
                      value:
                          'Turn ${activeIndex + 1} of $count. ${activeEntry.preview}',
                      increasedValue: activeIndex + 1 < count
                          ? 'Turn ${activeIndex + 2} of $count. ${widget.entries[activeIndex + 1].preview}'
                          : null,
                      decreasedValue: activeIndex > 0
                          ? 'Turn $activeIndex of $count. ${widget.entries[activeIndex - 1].preview}'
                          : null,
                      onIncrease: activeIndex + 1 < count
                          ? () => widget.onJump(widget.entries[activeIndex + 1])
                          : null,
                      onDecrease: activeIndex > 0
                          ? () => widget.onJump(widget.entries[activeIndex - 1])
                          : null,
                      child: GestureDetector(
                        key: const ValueKey('transcript-timeline-rail'),
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (details) =>
                            _tapAt(details.localPosition.dy, railHeight),
                        onVerticalDragStart: (details) => _beginScrub(
                          details.localPosition.dy,
                          railTop,
                          railHeight,
                        ),
                        onVerticalDragUpdate: (details) => _updateScrub(
                          details.localPosition.dy,
                          railTop,
                          railHeight,
                        ),
                        onVerticalDragEnd: (_) => _endScrub(commit: true),
                        onVerticalDragCancel: () => _endScrub(commit: false),
                        child: AnimatedOpacity(
                          opacity: visibleOpacity,
                          duration: reducedMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 200),
                          curve: WingMotion.curve,
                          child: AnimatedBuilder(
                            animation: _busyPulse,
                            builder: (context, _) => CustomPaint(
                              painter: _TimelineRailPainter(
                                entries: widget.entries,
                                sliceStart: slice.start,
                                sliceEnd: slice.end,
                                activeIndex: activeIndex,
                                visibleIndices: vp.visibleIndices,
                                candidateIndex: _candidateIndex,
                                pointerInSlice: pointerInSlice,
                                scrubbing: _scrubbing,
                                busyRowId: widget.busyRowId,
                                busyPulseValue: _busyPulse.value,
                                idleColor: tokens.muted.withValues(alpha: 0.38),
                                archivedColor: tokens.muted.withValues(
                                  alpha: 0.22,
                                ),
                                visibleColor: tokens.onSurface.withValues(
                                  alpha: 0.92,
                                ),
                                accentColor: tokens.accent,
                                rightInset: TranscriptTimelineRail._rightInset,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (candidateEntry != null)
                  _buildPreviewCard(
                    context: context,
                    tokens: tokens,
                    entry: candidateEntry,
                    index: _candidateIndex!,
                    total: count,
                    viewportHeight: viewportHeight,
                    viewportWidth: viewportWidth,
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPreviewCard({
    required BuildContext context,
    required WingTokens tokens,
    required TimelineRailEntry entry,
    required int index,
    required int total,
    required double viewportHeight,
    required double viewportWidth,
  }) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final estimatedHeight = (66.0 * textScale).clamp(62.0, 140.0);
    final top = (_fingerViewportY - estimatedHeight / 2)
        .clamp(8.0, math.max(8.0, viewportHeight - estimatedHeight - 8.0))
        .toDouble();
    final maxWidth = math.min(268.0, math.max(140.0, viewportWidth - 52.0));
    final subtitleParts = <String>[
      if (entry.sender != null && entry.sender!.isNotEmpty) entry.sender!,
      if (entry.timestamp != null) _formatClock(entry.timestamp!),
    ];

    return Positioned(
      right: 36,
      top: top,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: DecoratedBox(
            key: const ValueKey('timeline-scrub-preview'),
            decoration: BoxDecoration(
              color: tokens.raised,
              borderRadius: WingRadius.card,
              border: Border.all(color: tokens.border),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: tokens.brightness == Brightness.dark ? 0.36 : 0.14,
                  ),
                  offset: const Offset(0, 4),
                  blurRadius: 16,
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '#${index + 1} / $total',
                        style: tokens.typography.label.copyWith(
                          color: tokens.accent,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (subtitleParts.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            subtitleParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.typography.label.copyWith(
                              color: tokens.muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                      if (entry.archived) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(
                              context,
                            ).colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'Archived',
                            style: tokens.typography.label.copyWith(
                              fontSize: 10,
                              color: tokens.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    entry.preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.typography.body.copyWith(
                      fontSize: 13,
                      height: 1.38,
                      color: tokens.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TimelineRailPainter extends CustomPainter {
  const _TimelineRailPainter({
    required this.entries,
    required this.sliceStart,
    required this.sliceEnd,
    required this.activeIndex,
    required this.visibleIndices,
    required this.candidateIndex,
    required this.pointerInSlice,
    required this.scrubbing,
    required this.busyRowId,
    required this.busyPulseValue,
    required this.idleColor,
    required this.archivedColor,
    required this.visibleColor,
    required this.accentColor,
    required this.rightInset,
  });

  final List<TimelineRailEntry> entries;
  final int sliceStart;
  final int sliceEnd;
  final int activeIndex;
  final Set<int> visibleIndices;
  final int? candidateIndex;
  final double? pointerInSlice;
  final bool scrubbing;
  final int? busyRowId;
  final double busyPulseValue;
  final Color idleColor;
  final Color archivedColor;
  final Color visibleColor;
  final Color accentColor;
  final double rightInset;

  @override
  void paint(Canvas canvas, Size size) {
    final count = sliceEnd - sliceStart;
    if (count <= 0) return;

    const pad = 8.0;
    final inner = math.max(1.0, size.height - pad * 2);
    final step = count == 1 ? 0.0 : inner / (count - 1);
    final paint = Paint()..style = PaintingStyle.fill;

    for (var local = 0; local < count; local++) {
      final index = sliceStart + local;
      final entry = entries[index];
      final y = count == 1 ? size.height / 2 : pad + local * step;
      final isCandidate = scrubbing && index == candidateIndex;
      final isBusy = busyRowId != null && entry.rowId == busyRowId;
      final isVisible = index == activeIndex || visibleIndices.contains(index);

      final barWidth = timelineRailBarWidth(
        local,
        pointerInSlice,
        scrubbing: scrubbing,
        restingWidth: 10.0,
        minScrubWidth: 8.0,
        maxScrubWidth: 20.0,
      );
      final barHeight = isCandidate ? 3.2 : 2.2;

      Color color;
      if (isCandidate || isBusy) {
        color = accentColor;
      } else if (isVisible) {
        color = visibleColor;
      } else if (entry.archived) {
        color = archivedColor;
      } else {
        color = idleColor;
      }

      if (isBusy) {
        color = color.withValues(alpha: 1.0 - 0.65 * busyPulseValue);
      }

      paint.color = color;
      final right = size.width - rightInset;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTRB(
          right - barWidth,
          y - barHeight / 2,
          right,
          y + barHeight / 2,
        ),
        Radius.circular(barHeight / 2),
      );
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TimelineRailPainter oldDelegate) =>
      oldDelegate.sliceStart != sliceStart ||
      oldDelegate.sliceEnd != sliceEnd ||
      oldDelegate.activeIndex != activeIndex ||
      oldDelegate.candidateIndex != candidateIndex ||
      oldDelegate.pointerInSlice != pointerInSlice ||
      oldDelegate.scrubbing != scrubbing ||
      oldDelegate.busyRowId != busyRowId ||
      oldDelegate.busyPulseValue != busyPulseValue ||
      oldDelegate.idleColor != idleColor ||
      oldDelegate.archivedColor != archivedColor ||
      oldDelegate.visibleColor != visibleColor ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.entries.length != entries.length ||
      !setEquals(oldDelegate.visibleIndices, visibleIndices);
}
