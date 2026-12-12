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
    super.key,
  }) : _leadingIcon = null,
       _compact = false,
       _swapLeadingWhenBusy = true;

  /// Centers an unchanged icon and caption as a group.
  const StudioActionLabel.compact(
    this.label, {
    required this.busy,
    this.confirmed = false,
    required IconData icon,
    super.key,
  }) : _leadingIcon = icon,
       _compact = true,
       _swapLeadingWhenBusy = false;

  /// A check action label whose leading slot transitions between an optional
  /// resting icon, a pending progress ring, and a brief green check cue.
  const StudioActionLabel.check(
    this.label, {
    required this.busy,
    required this.confirmed,
    IconData? icon,
    super.key,
  }) : _leadingIcon = icon,
       _compact = icon != null,
       _swapLeadingWhenBusy = true;

  /// A left-aligned caption whose action icon stays visible while pending.
  const StudioActionLabel.row(
    this.label, {
    required this.busy,
    this.confirmed = false,
    required IconData icon,
    super.key,
  }) : _leadingIcon = icon,
       _compact = false,
       _swapLeadingWhenBusy = false;

  final String label;
  final bool busy;
  final bool confirmed;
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
        color: WingTokens.of(context).success,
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
