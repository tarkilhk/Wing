import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/wing_theme.dart';

/// How long a completed inline operation confirmation stays visible before
/// smoothly fading and collapsing away.
const Duration studioOperationConfirmationDuration = Duration(seconds: 5);

/// Visual phase for a [StudioOperationBanner].
enum StudioOperationTone {
  /// Active remote/background work: card border and soft accent wash gently
  /// breathe on the shared 1600 ms sine cycle without a progress ring.
  running,

  /// Paused awaiting explicit user review (for example capability consent or
  /// caution security-scan confirmation): static warning border and soft wash.
  attention,

  /// Settled success: steady green border, inline check icon, and optional
  /// icon-only dismiss; auto-dismisses after [studioOperationConfirmationDuration]
  /// when driven by [StudioOperationController].
  succeeded,

  /// Settled failure: steady danger framing that stays visible until dismissed
  /// or replaced. Never auto-dismisses.
  failed,
}

/// Immutable observation rendered by [StudioOperationBanner].
@immutable
final class StudioOperationStatus {
  const StudioOperationStatus({
    required this.tone,
    required this.title,
    this.details = const [],
    this.semanticsLabel,
    this.elapsedSeconds = 0,
    this.dismissible,
    this.singleLineTitle = false,
  });

  factory StudioOperationStatus.running({
    required String title,
    String? detail,
    List<String> details = const [],
    String? semanticsLabel,
    int elapsedSeconds = 0,
    bool singleLineTitle = false,
  }) => StudioOperationStatus(
    tone: StudioOperationTone.running,
    title: title,
    details: detail != null && detail.isNotEmpty ? [detail, ...details] : details,
    semanticsLabel: semanticsLabel,
    elapsedSeconds: elapsedSeconds,
    dismissible: false,
    singleLineTitle: singleLineTitle,
  );

  factory StudioOperationStatus.attention({
    required String title,
    String? detail,
    List<String> details = const [],
    String? semanticsLabel,
    bool dismissible = false,
    bool singleLineTitle = false,
  }) => StudioOperationStatus(
    tone: StudioOperationTone.attention,
    title: title,
    details: detail != null && detail.isNotEmpty ? [detail, ...details] : details,
    semanticsLabel: semanticsLabel,
    dismissible: dismissible,
    singleLineTitle: singleLineTitle,
  );

  factory StudioOperationStatus.succeeded({
    required String title,
    String? detail,
    List<String> details = const [],
    String? semanticsLabel,
    bool dismissible = true,
    bool singleLineTitle = false,
  }) => StudioOperationStatus(
    tone: StudioOperationTone.succeeded,
    title: title,
    details: detail != null && detail.isNotEmpty ? [detail, ...details] : details,
    semanticsLabel: semanticsLabel,
    dismissible: dismissible,
    singleLineTitle: singleLineTitle,
  );

  factory StudioOperationStatus.failed({
    required String title,
    String? detail,
    List<String> details = const [],
    String? semanticsLabel,
    bool dismissible = true,
    bool singleLineTitle = false,
  }) => StudioOperationStatus(
    tone: StudioOperationTone.failed,
    title: title,
    details: detail != null && detail.isNotEmpty ? [detail, ...details] : details,
    semanticsLabel: semanticsLabel,
    dismissible: dismissible,
    singleLineTitle: singleLineTitle,
  );

  final StudioOperationTone tone;
  final String title;
  final List<String> details;
  final String? semanticsLabel;
  final int elapsedSeconds;
  final bool? dismissible;
  final bool singleLineTitle;

  bool get isRunning => tone == StudioOperationTone.running;
  bool get isPending =>
      tone == StudioOperationTone.running ||
      tone == StudioOperationTone.attention;
  bool get isSucceeded => tone == StudioOperationTone.succeeded;
  bool get isFailed => tone == StudioOperationTone.failed;
  bool get canDismiss => dismissible ?? (isSucceeded || isFailed);

  StudioOperationStatus withElapsedSeconds(int seconds) =>
      StudioOperationStatus(
        tone: tone,
        title: title,
        details: details,
        semanticsLabel: semanticsLabel,
        elapsedSeconds: seconds,
        dismissible: dismissible,
        singleLineTitle: singleLineTitle,
      );
}

/// Pure presentation controller for [StudioOperationBanner].
///
/// Owns only the displayed status, the optional 1-second elapsed timer during
/// [StudioOperationTone.running], and the 5-second auto-dismiss timer after
/// [StudioOperationTone.succeeded]. Holds no business I/O or protocol state.
class StudioOperationController extends ChangeNotifier {
  StudioOperationStatus? _status;
  Timer? _elapsedTimer;
  Timer? _dismissTimer;
  VoidCallback? _onDismissed;
  bool _disposed = false;

  StudioOperationStatus? get status => _status;
  bool get isPending => _status?.isPending ?? false;
  bool get isRunning => _status?.isRunning ?? false;
  bool get isSucceeded => _status?.isSucceeded ?? false;

  void _cancelTimers() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _dismissTimer?.cancel();
    _dismissTimer = null;
  }

  void _startElapsedTimer() {
    _elapsedTimer?.cancel();
    final startedAt = DateTime.now();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) return;
      final current = _status;
      if (current == null || !current.isRunning) {
        _elapsedTimer?.cancel();
        _elapsedTimer = null;
        return;
      }
      final next = DateTime.now().difference(startedAt).inSeconds;
      if (next != current.elapsedSeconds) {
        _status = current.withElapsedSeconds(next);
        notifyListeners();
      }
    });
  }

  /// Immediately enters the pulsating ongoing state on frame 0.
  void start({
    required String title,
    String? detail,
    List<String> details = const [],
    String? semanticsLabel,
    bool trackElapsed = true,
    bool singleLineTitle = false,
  }) {
    if (_disposed) return;
    _cancelTimers();
    _onDismissed = null;
    _status = StudioOperationStatus.running(
      title: title,
      detail: detail,
      details: details,
      semanticsLabel: semanticsLabel,
      singleLineTitle: singleLineTitle,
    );
    if (trackElapsed) {
      _startElapsedTimer();
    }
    notifyListeners();
  }

  /// Pauses pulsing in a static warning state (e.g. while a confirmation
  /// dialog is open).
  void pause({
    required String title,
    String? detail,
    List<String> details = const [],
    String? semanticsLabel,
    bool dismissible = false,
  }) {
    if (_disposed) return;
    _cancelTimers();
    _status = StudioOperationStatus.attention(
      title: title,
      detail: detail,
      details: details,
      semanticsLabel: semanticsLabel,
      dismissible: dismissible,
    );
    notifyListeners();
  }

  /// Transitions to steady green confirmation and schedules automatic fade-out
  /// after [duration] (default 5 seconds).
  void succeed({
    required String title,
    String? detail,
    List<String> details = const [],
    String? semanticsLabel,
    Duration? duration = studioOperationConfirmationDuration,
    VoidCallback? onDismissed,
  }) {
    if (_disposed) return;
    _cancelTimers();
    _onDismissed = onDismissed;
    _status = StudioOperationStatus.succeeded(
      title: title,
      detail: detail,
      details: details,
      semanticsLabel: semanticsLabel,
    );
    if (duration != null) {
      _dismissTimer = Timer(duration, dismiss);
    }
    notifyListeners();
  }

  /// Transitions to a persistent failure banner (never auto-dismisses).
  void fail({
    required String title,
    String? detail,
    List<String> details = const [],
    String? semanticsLabel,
  }) {
    if (_disposed) return;
    _cancelTimers();
    _onDismissed = null;
    _status = StudioOperationStatus.failed(
      title: title,
      detail: detail,
      details: details,
      semanticsLabel: semanticsLabel,
    );
    notifyListeners();
  }

  /// Clears the banner immediately and invokes any pending `onDismissed`
  /// callback registered with [succeed].
  void dismiss() {
    if (_disposed) return;
    _cancelTimers();
    final callback = _onDismissed;
    _onDismissed = null;
    final hadStatus = _status != null;
    _status = null;
    if (hadStatus) {
      notifyListeners();
    }
    callback?.call();
  }

  /// Clears the banner without firing [onDismissed] (for example when a new
  /// unrelated action replaces it or an operation fails and the page shows its
  /// own inline error notice).
  void clear() {
    if (_disposed) return;
    _cancelTimers();
    _onDismissed = null;
    if (_status != null) {
      _status = null;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    _onDismissed = null;
    super.dispose();
  }
}

/// Smoothly reveals and collapses an optional banner without `AnimatedSize`
/// `Duration.zero` layout re-entrancy under reduced motion.
class StudioCollapsiblePresence<T> extends StatefulWidget {
  const StudioCollapsiblePresence({
    super.key,
    required this.value,
    required this.builder,
  });

  final T? value;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<StudioCollapsiblePresence<T>> createState() =>
      _StudioCollapsiblePresenceState<T>();
}

class _StudioCollapsiblePresenceState<T>
    extends State<StudioCollapsiblePresence<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: WingMotion.standard,
    value: widget.value != null ? 1.0 : 0.0,
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: WingMotion.curve,
    reverseCurve: WingMotion.curve.flipped,
  );
  T? _renderedValue;

  @override
  void initState() {
    super.initState();
    _renderedValue = widget.value;
    _controller.addStatusListener(_onStatusChanged);
  }

  void _onStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        widget.value == null &&
        _renderedValue != null &&
        mounted) {
      setState(() => _renderedValue = null);
    }
  }

  @override
  void didUpdateWidget(StudioCollapsiblePresence<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (widget.value != null) {
      _renderedValue = widget.value;
      if (reducedMotion) {
        _controller.value = 1.0;
      } else if (_controller.status != AnimationStatus.completed &&
          _controller.status != AnimationStatus.forward) {
        _controller.forward();
      }
    } else if (oldWidget.value != null) {
      if (reducedMotion) {
        _controller.value = 0.0;
        _renderedValue = null;
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatusChanged);
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = _renderedValue;
    if (current == null) {
      return const SizedBox.shrink();
    }
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final child = widget.builder(context, current);
    if (reducedMotion) {
      return child;
    }
    return ClipRect(
      child: SizeTransition(
        sizeFactor: _curved,
        alignment: Alignment.topCenter,
        child: FadeTransition(
          opacity: _curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.97, end: 1.0).animate(_curved),
            alignment: Alignment.topCenter,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Shared Studio inline status banner for slow user-initiated operations
/// (installing, updating, switching channels, syncing, setup, backups, uploads).
///
/// While [StudioOperationTone.running], the card gently breathes on the shared
/// 1600 ms sine cycle alongside the normal top-right header Wing (no progress
/// ring and no duplicate Wing). On [StudioOperationTone.succeeded], it settles
/// into a calm green confirmation with an inline check and icon-only dismiss,
/// then smoothly fades and collapses away after the confirmation window.
class StudioOperationBanner extends StatelessWidget {
  const StudioOperationBanner({
    super.key,
    required this.status,
    this.onDismiss,
    this.onTap,
    this.floating = false,
    this.padding = const EdgeInsets.fromLTRB(
      WingSpacing.lg,
      WingSpacing.md,
      WingSpacing.lg,
      0,
    ),
    this.bannerKey,
    this.pulseBoxKey,
    this.settledBoxKey,
    this.successIndicatorKey,
    this.dismissKey,
    this.dismissTooltip = 'Dismiss status',
  }) : controller = null;

  /// Convenience constructor wired directly to a [StudioOperationController].
  const StudioOperationBanner.controlled({
    super.key,
    required this.controller,
    this.onTap,
    this.floating = false,
    this.padding = const EdgeInsets.fromLTRB(
      WingSpacing.lg,
      WingSpacing.md,
      WingSpacing.lg,
      0,
    ),
    this.bannerKey,
    this.pulseBoxKey,
    this.settledBoxKey,
    this.successIndicatorKey,
    this.dismissKey,
    this.dismissTooltip = 'Dismiss status',
  }) : status = null,
       onDismiss = null;

  final StudioOperationController? controller;
  final StudioOperationStatus? status;
  final VoidCallback? onDismiss;
  final VoidCallback? onTap;
  final bool floating;
  final EdgeInsetsGeometry padding;
  final Key? bannerKey;
  final Key? pulseBoxKey;
  final Key? settledBoxKey;
  final Key? successIndicatorKey;
  final Key? dismissKey;
  final String dismissTooltip;

  static String formatElapsed(int seconds) {
    final mins = seconds ~/ 60;
    final secs = (seconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Widget _buildPresence(
    BuildContext context,
    StudioOperationStatus? currentStatus,
    VoidCallback? dismissCallback,
  ) => StudioCollapsiblePresence<StudioOperationStatus>(
    value: currentStatus,
    builder: (context, current) => Padding(
      key: bannerKey ?? const ValueKey('studio-operation-banner'),
      padding: padding,
      child: _StudioOperationCard(
        status: current,
        reducedMotion: MediaQuery.disableAnimationsOf(context),
        elapsedText: current.elapsedSeconds > 0
            ? formatElapsed(current.elapsedSeconds)
            : null,
        onDismiss: dismissCallback,
        onTap: onTap,
        floating: floating,
        pulseBoxKey: pulseBoxKey,
        settledBoxKey: settledBoxKey,
        successIndicatorKey: successIndicatorKey,
        dismissKey: dismissKey,
        dismissTooltip: dismissTooltip,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final activeController = controller;
    if (activeController == null) {
      return _buildPresence(context, status, onDismiss);
    }
    return ListenableBuilder(
      listenable: activeController,
      builder: (context, _) => _buildPresence(
        context,
        activeController.status,
        activeController.dismiss,
      ),
    );
  }
}

class _StudioOperationCard extends StatefulWidget {
  const _StudioOperationCard({
    required this.status,
    required this.reducedMotion,
    required this.elapsedText,
    required this.onDismiss,
    required this.onTap,
    required this.floating,
    this.pulseBoxKey,
    this.settledBoxKey,
    this.successIndicatorKey,
    this.dismissKey,
    required this.dismissTooltip,
  });

  final StudioOperationStatus status;
  final bool reducedMotion;
  final String? elapsedText;
  final VoidCallback? onDismiss;
  final VoidCallback? onTap;
  final bool floating;
  final Key? pulseBoxKey;
  final Key? settledBoxKey;
  final Key? successIndicatorKey;
  final Key? dismissKey;
  final String dismissTooltip;

  @override
  State<_StudioOperationCard> createState() => _StudioOperationCardState();
}

class _StudioOperationCardState extends State<_StudioOperationCard>
    with SingleTickerProviderStateMixin {
  static const _pulseCycle = Duration(milliseconds: 1600);
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: _pulseCycle,
  );
  bool _canAnimate = false;

  void _syncPulse() {
    final shouldPulse = widget.status.isRunning && _canAnimate;
    if (shouldPulse) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else if (_pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canAnimate =
        !MediaQuery.disableAnimationsOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    _syncPulse();
  }

  @override
  void didUpdateWidget(_StudioOperationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPulse();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final status = widget.status;
    final reducedMotion = widget.reducedMotion;
    final elapsedText = widget.elapsedText;
    final duration = reducedMotion ? Duration.zero : WingMotion.standard;
    final isRunning = status.isRunning;
    final isAttention = status.tone == StudioOperationTone.attention;
    final isSucceeded = status.isSucceeded;
    final isFailed = status.isFailed;
    final showDismiss = status.canDismiss && widget.onDismiss != null;

    final Color toneColor = switch (status.tone) {
      StudioOperationTone.running => tokens.accent,
      StudioOperationTone.attention => tokens.warning,
      StudioOperationTone.succeeded => tokens.success,
      StudioOperationTone.failed => tokens.danger,
    };

    final Color titleColor = switch (status.tone) {
      StudioOperationTone.running => tokens.onSurface,
      StudioOperationTone.attention => tokens.warning,
      StudioOperationTone.succeeded => tokens.success,
      StudioOperationTone.failed => tokens.danger,
    };

    final details = <String>[
      if (status.details.isNotEmpty)
        ...status.details.indexed.map((entry) {
          final (index, line) = entry;
          if (isRunning &&
              index == 0 &&
              elapsedText != null &&
              status.details.length == 1) {
            return '$line · $elapsedText';
          }
          return line;
        })
      else if (isRunning && elapsedText != null)
        elapsedText,
    ];

    final baseCardColor = theme.cardTheme.color ?? tokens.raised;

    final rawBody = Padding(
      padding: EdgeInsets.fromLTRB(
        WingSpacing.md,
        WingSpacing.md,
        showDismiss ? WingSpacing.xs : WingSpacing.md,
        WingSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isSucceeded) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.check_rounded,
                          key:
                              widget.successIndicatorKey ??
                              const ValueKey('studio-operation-success-icon'),
                          size: 18,
                          color: tokens.success,
                        ),
                      ),
                      const SizedBox(width: WingSpacing.xs + 2),
                    ] else if (isFailed) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.error_outline,
                          size: 18,
                          color: tokens.danger,
                        ),
                      ),
                      const SizedBox(width: WingSpacing.xs + 2),
                    ],
                    Expanded(
                      child: Text(
                        status.title,
                        maxLines: status.singleLineTitle ? 1 : null,
                        softWrap: status.singleLineTitle ? false : null,
                        overflow: status.singleLineTitle
                            ? TextOverflow.ellipsis
                            : null,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: titleColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  for (final line in details)
                    Text(
                      details.length > 1 ? '• $line' : line,
                      maxLines: status.singleLineTitle ? 2 : null,
                      overflow: status.singleLineTitle
                          ? TextOverflow.ellipsis
                          : null,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ],
            ),
          ),
          if (showDismiss)
            StudioButtonPress(
              child: IconButton(
                key:
                    widget.dismissKey ??
                    const ValueKey('studio-operation-dismiss'),
                tooltip: widget.dismissTooltip,
                onPressed: widget.onDismiss,
                icon: Icon(Icons.close, size: 18, color: tokens.muted),
              ),
            )
          else if (widget.onTap != null)
            Padding(
              padding: const EdgeInsets.only(left: WingSpacing.xs),
              child: Icon(
                Icons.chevron_right,
                size: 20,
                color: isAttention ? tokens.warning : tokens.muted,
              ),
            ),
        ],
      ),
    );

    final body = widget.onTap == null
        ? rawBody
        : Material(
            type: MaterialType.transparency,
            child: StudioButtonPress(
              child: InkWell(
                borderRadius: WingRadius.card,
                onTap: widget.onTap,
                child: rawBody,
              ),
            ),
          );

    final pulseKey =
        widget.pulseBoxKey ?? const ValueKey('studio-operation-pulse-box');
    final settledKey =
        widget.settledBoxKey ?? const ValueKey('studio-operation-settled-box');
    final staticFillColor = isFailed
        ? tokens.dangerSurface
        : isAttention
        ? tokens.warningSurface
        : Color.alphaBlend(
            toneColor.withValues(alpha: isSucceeded ? 0.07 : 0.08),
            baseCardColor,
          );

    final card = isRunning && _canAnimate
        ? RepaintBoundary(
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (context, child) {
                final wave =
                    0.5 - 0.5 * math.cos(2 * math.pi * _pulse.value);
                final borderAlpha = 0.28 + 0.52 * wave;
                final fillAlpha = 0.03 + 0.11 * wave;
                return DecoratedBox(
                  key: pulseKey,
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(
                      toneColor.withValues(alpha: fillAlpha),
                      baseCardColor,
                    ),
                    borderRadius: WingRadius.card,
                    border: Border.all(
                      color: toneColor.withValues(alpha: borderAlpha),
                    ),
                  ),
                  child: child,
                );
              },
              child: body,
            ),
          )
        : AnimatedContainer(
            key: isRunning ? pulseKey : settledKey,
            duration: duration,
            curve: WingMotion.curve,
            decoration: BoxDecoration(
              color: staticFillColor,
              borderRadius: WingRadius.card,
              border: Border.all(
                color: toneColor.withValues(alpha: 0.55),
              ),
            ),
            child: body,
          );

    return Semantics(
      container: true,
      liveRegion: true,
      button: widget.onTap != null,
      label: status.semanticsLabel ?? status.title,
      child: widget.floating
          ? Material(
              color: Colors.transparent,
              elevation: 5,
              shadowColor: theme.colorScheme.shadow.withValues(alpha: 0.25),
              borderRadius: WingRadius.card,
              clipBehavior: Clip.antiAlias,
              child: card,
            )
          : card,
    );
  }
}
