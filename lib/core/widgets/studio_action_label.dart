import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/wing_theme.dart';

/// How long a manual check button keeps its semantic OK confirmation cue.
const Duration studioCheckConfirmationDuration = Duration(seconds: 2);

const Duration _kStudioCheckTransitionDuration = Duration(milliseconds: 180);

/// Formats a local observation time with seconds so repeated manual checks
/// within the same minute produce a visible timestamp update.
String formatCheckedTime(BuildContext context, DateTime time) {
  final local = time.toLocal();
  final minute = local.minute.toString().padLeft(2, '0');
  final second = local.second.toString().padLeft(2, '0');
  if (MediaQuery.alwaysUse24HourFormatOf(context)) {
    final hour = local.hour.toString().padLeft(2, '0');
    return '$hour:$minute:$second';
  }
  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final period = local.hour >= 12 ? 'PM' : 'AM';
  return '$hour12:$minute:$second $period';
}

/// Owns manual check admission and the brief post-success confirmation cue for
/// check buttons across Wing without triggering on automatic background reads.
class StudioCheckAction extends StatefulWidget {
  const StudioCheckAction({
    super.key,
    required this.onCheck,
    required this.builder,
    this.busy = false,
    this.enabled = true,
    this.confirmationDuration = studioCheckConfirmationDuration,
  });

  /// Runs the check and returns `true` when it succeeded without error.
  final Future<bool> Function() onCheck;
  final bool busy;
  final bool enabled;
  final Duration confirmationDuration;
  final Widget Function(
    BuildContext context, {
    required bool busy,
    required bool confirmed,
    required VoidCallback? onPressed,
  })
  builder;

  @override
  State<StudioCheckAction> createState() => _StudioCheckActionState();
}

class _StudioCheckActionState extends State<StudioCheckAction> {
  bool _running = false;
  bool _confirmed = false;
  Timer? _confirmTimer;

  @override
  void didUpdateWidget(StudioCheckAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    final interrupted =
        (widget.busy && !oldWidget.busy) ||
        (!widget.enabled && oldWidget.enabled);
    if (interrupted && !_running && _confirmed) {
      _confirmTimer?.cancel();
      _confirmTimer = null;
      _confirmed = false;
    }
  }

  @override
  void dispose() {
    _confirmTimer?.cancel();
    _confirmTimer = null;
    super.dispose();
  }

  Future<void> _trigger() async {
    if (_running || widget.busy || !widget.enabled) {
      return;
    }
    _confirmTimer?.cancel();
    _confirmTimer = null;
    setState(() {
      _running = true;
      _confirmed = false;
    });
    var ok = false;
    try {
      ok = await widget.onCheck();
    } catch (_) {
      ok = false;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _running = false;
      _confirmed = ok;
    });
    if (ok) {
      _confirmTimer = Timer(widget.confirmationDuration, () {
        if (!mounted) {
          return;
        }
        setState(() => _confirmed = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeBusy = _running || widget.busy;
    return widget.builder(
      context,
      busy: activeBusy,
      confirmed: !activeBusy && _confirmed,
      onPressed: activeBusy || !widget.enabled ? null : _trigger,
    );
  }
}

/// Keeps an icon-only check button's glyph geometry fixed while transitioning
/// between resting, pending progress, and brief OK confirmation.
class StudioCheckIcon extends StatelessWidget {
  const StudioCheckIcon({
    super.key,
    required this.icon,
    required this.busy,
    required this.confirmed,
    this.size = 20,
    this.busySemanticsLabel,
    this.confirmedSemanticsLabel,
    this.busyWidget,
  });

  final IconData icon;
  final bool busy;
  final bool confirmed;
  final double size;
  final String? busySemanticsLabel;
  final String? confirmedSemanticsLabel;
  final Widget? busyWidget;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final Widget child;
    if (busy) {
      child = KeyedSubtree(
        key: const ValueKey('busy'),
        child:
            busyWidget ??
            CircularProgressIndicator(
              strokeWidth: 2,
              value: reducedMotion ? 0.75 : null,
              semanticsLabel: busySemanticsLabel,
            ),
      );
    } else if (confirmed) {
      child = Semantics(
        key: const ValueKey('confirmed'),
        label: confirmedSemanticsLabel ?? 'Checked',
        liveRegion: true,
        child: Icon(
          Icons.check,
          size: size,
          color: WingTokens.of(context).success,
        ),
      );
    } else {
      child = Icon(icon, key: ValueKey(icon), size: size);
    }
    return SizedBox.square(
      dimension: size,
      child: AnimatedSwitcher(
        duration: reducedMotion
            ? Duration.zero
            : _kStudioCheckTransitionDuration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeOutCubic,
        child: child,
      ),
    );
  }
}

/// Keeps an action's caption and measured size unchanged while work is pending.
class StudioActionLabel extends StatelessWidget {
  const StudioActionLabel(
    this.label, {
    required this.busy,
    this.confirmed = false,
    this.confirmedColor,
    super.key,
  }) : _leadingIcon = null,
       _compact = false,
       _swapLeadingWhenBusy = true;

  /// A check action label whose leading slot transitions between an optional
  /// resting icon, a pending progress ring, and a brief green check cue.
  const StudioActionLabel.check(
    this.label, {
    required this.busy,
    required this.confirmed,
    IconData? icon,
    this.confirmedColor,
    super.key,
  }) : _leadingIcon = icon,
       _compact = icon != null,
       _swapLeadingWhenBusy = true;

  /// A left-aligned caption whose action icon stays visible while pending.
  const StudioActionLabel.row(
    this.label, {
    required this.busy,
    required IconData icon,
    super.key,
  }) : confirmed = false,
       confirmedColor = null,
       _leadingIcon = icon,
       _compact = false,
       _swapLeadingWhenBusy = false;

  final String label;
  final bool busy;
  final bool confirmed;
  final Color? confirmedColor;
  final IconData? _leadingIcon;
  final bool _compact;
  final bool _swapLeadingWhenBusy;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final semanticLabel = busy
        ? '$label, in progress'
        : confirmed
        ? '$label, checked'
        : label;
    final Widget leadingChild;
    if (busy && _swapLeadingWhenBusy) {
      leadingChild = CircularProgressIndicator(
        key: const ValueKey('busy'),
        strokeWidth: 2,
        value: reducedMotion ? 0.75 : null,
      );
    } else if (confirmed && _swapLeadingWhenBusy) {
      leadingChild = Icon(
        Icons.check,
        key: const ValueKey('confirmed'),
        size: 16,
        color: confirmedColor ?? WingTokens.of(context).success,
      );
    } else if (_leadingIcon != null) {
      leadingChild = Icon(_leadingIcon, key: ValueKey(_leadingIcon), size: 16);
    } else {
      leadingChild = const SizedBox.shrink(key: ValueKey('idle'));
    }

    return Semantics(
      label: semanticLabel,
      liveRegion: busy || confirmed,
      child: ExcludeSemantics(
        child: _leadingIcon != null && !_compact && !_swapLeadingWhenBusy
            ? Row(
                children: [
                  SizedBox.square(
                    dimension: 20,
                    child: Icon(_leadingIcon, size: 20),
                  ),
                  const SizedBox(width: WingSpacing.md),
                  Expanded(child: Text(label)),
                ],
              )
            : Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      left: 24,
                      right: _compact ? 0 : 24,
                    ),
                    child: Text(label, textAlign: TextAlign.center),
                  ),
                  Positioned(
                    left: 0,
                    child: SizedBox.square(
                      dimension: 16,
                      child: AnimatedSwitcher(
                        duration: reducedMotion
                            ? Duration.zero
                            : _kStudioCheckTransitionDuration,
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeOutCubic,
                        child: leadingChild,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Semantic tone for inline connection/credential test results rendered by
/// [StudioTestFeedback].
enum StudioTestFeedbackTone { success, warning, error, info }

/// Shared inline test-result capsule anchored inside a connection card or
/// editor so MCP connectors, Messaging channels, Provider keys and Remote
/// agents present test outcomes with one consistent Studio language and never
/// push the hero card down with separate top banners.
class StudioTestFeedback extends StatefulWidget {
  const StudioTestFeedback({
    super.key,
    required this.tone,
    required this.message,
    this.icon,
    this.boldMessage = false,
    this.trailingMeta,
    this.detail,
    this.detailLabel = 'Failure details',
    this.liveRegion = true,
  });

  final StudioTestFeedbackTone tone;
  final String message;
  final IconData? icon;
  final bool boldMessage;
  final String? trailingMeta;
  final String? detail;
  final String detailLabel;
  final bool liveRegion;

  @override
  State<StudioTestFeedback> createState() => _StudioTestFeedbackState();
}

class _StudioTestFeedbackState extends State<StudioTestFeedback> {
  bool _expanded = false;

  @override
  void didUpdateWidget(StudioTestFeedback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.detail != widget.detail) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final dark = tokens.brightness == Brightness.dark;
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final (
      IconData defaultIcon,
      Color iconColor,
      Color fill,
      Color border,
      Color textColor,
    ) = switch (widget.tone) {
      StudioTestFeedbackTone.success => (
        Icons.check_circle_outline,
        tokens.success,
        tokens.success.withValues(alpha: dark ? 0.12 : 0.09),
        tokens.success.withValues(alpha: 0.34),
        widget.boldMessage ? tokens.success : tokens.onSurface,
      ),
      StudioTestFeedbackTone.warning => (
        Icons.warning_amber_outlined,
        tokens.warning,
        tokens.warningSurface,
        tokens.warning.withValues(alpha: 0.38),
        tokens.onSurface,
      ),
      StudioTestFeedbackTone.error => (
        Icons.error_outline,
        tokens.danger,
        tokens.dangerSurface,
        tokens.danger.withValues(alpha: 0.40),
        tokens.onSurface,
      ),
      StudioTestFeedbackTone.info => (
        Icons.info_outline,
        tokens.muted,
        tokens.surface.withValues(alpha: dark ? 0.55 : 0.72),
        tokens.border,
        tokens.muted,
      ),
    };
    final meta = widget.trailingMeta?.trim();
    final hasMeta = meta != null && meta.isNotEmpty;
    final detail = widget.detail?.trim();
    final hasDetail = detail != null && detail.isNotEmpty;
    final metaWidget = hasMeta
        ? Text(
            meta,
            style: tokens.typography.label.copyWith(
              fontSize: 11.5,
              color: tokens.muted,
              fontWeight: FontWeight.w400,
              letterSpacing: 0,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          )
        : null;

    return Semantics(
      container: true,
      liveRegion: widget.liveRegion,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.sm + 2,
        ),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: WingRadius.control,
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: hasMeta && !largeText
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: hasMeta && !largeText ? 0 : 2),
                  child: Icon(
                    widget.icon ?? defaultIcon,
                    size: 18,
                    color: iconColor,
                  ),
                ),
                const SizedBox(width: WingSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.message,
                        style: tokens.typography.body.copyWith(
                          fontSize: 13,
                          height: 1.38,
                          fontWeight: widget.boldMessage
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: textColor,
                        ),
                      ),
                      if (largeText && metaWidget != null) ...[
                        const SizedBox(height: 2),
                        metaWidget,
                      ],
                    ],
                  ),
                ),
                if (!largeText && metaWidget != null) ...[
                  const SizedBox(width: WingSpacing.sm),
                  metaWidget,
                ],
              ],
            ),
            if (hasDetail) ...[
              const SizedBox(height: WingSpacing.xs),
              Padding(
                padding: EdgeInsets.only(left: largeText ? 0 : 26),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InkWell(
                      key: ValueKey(detail),
                      borderRadius: WingRadius.control,
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                widget.detailLabel,
                                style: tokens.typography.label.copyWith(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: iconColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              _expanded
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                              size: 16,
                              color: iconColor,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_expanded)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          detail,
                          style: tokens.typography.body.copyWith(
                            fontSize: 12,
                            height: 1.4,
                            color: tokens.muted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
