import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../../models/health_alert.dart';
import '../../presentation/health_alert_presentation.dart';
import '../../theme/wing_theme.dart';
import 'health_alerts_scope.dart';
import '../studio_error.dart';

/// One transient notice per application, independent of how many headers are
/// mounted. Never opens a modal automatically or requests native notification.
class HealthAlertNotice extends StatefulWidget {
  const HealthAlertNotice({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  /// Opening the incident review replaces its transient announcement.
  static void dismiss(BuildContext context) {
    final notice = context.findAncestorStateOfType<_HealthAlertNoticeState>();
    notice?._expiry?.cancel();
    notice?._hide();
  }

  /// The open card already provides feedback when the user restores attention.
  static VoidCallback quietRestoration(
    BuildContext context,
    HealthAlertGroup group,
  ) {
    final notice = context.findAncestorStateOfType<_HealthAlertNoticeState>();
    notice?._quietRestorations.add(group.id);
    return () => notice?._quietRestorations.remove(group.id);
  }

  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;
  @override
  State<HealthAlertNotice> createState() => _HealthAlertNoticeState();
}

class _HealthAlertNoticeState extends State<HealthAlertNotice> {
  final _quietRestorations = <String>{};
  HealthAlertsScope? _scope;
  final _seen = <String, HealthAlertGroup>{};
  HealthAlertGroup? _notice;
  Timer? _expiry;
  OverlayEntry? _entry;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = HealthAlertsScope.maybeOf(context);
    final alertsChanged = next?.alerts != _scope?.alerts;
    if (alertsChanged) {
      _scope?.alerts.removeListener(_changed);
    }
    _scope = next;
    if (alertsChanged) {
      _scope?.alerts.addListener(_changed);
      _seen.clear();
      for (final group
          in _scope?.alerts.attentionGroups ?? <HealthAlertGroup>[]) {
        _seen[group.id] = group;
      }
    }
  }

  void _changed() {
    if (!mounted || _scope == null) return;
    final groups = _scope!.alerts.attentionGroups;
    final now = _scope!.alerts.now;
    final fresh = groups
        .where(
          (group) =>
              group.announcesAfter(_seen[group.id], now) &&
              !_quietRestorations.contains(group.id),
        )
        .firstOrNull;
    _seen
      ..clear()
      ..addEntries(groups.map((group) => MapEntry(group.id, group)));
    final visible =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (fresh != null &&
        visible &&
        _scope!.alerts.settings.settings.showNotice) {
      _expiry?.cancel();
      _notice = fresh;
      _show();
      _expiry = Timer(const Duration(milliseconds: 5500), () {
        if (mounted) _hide();
      });
    } else if (_notice != null) {
      final current = groups
          .where((group) => group.id == _notice!.id)
          .firstOrNull;
      if (!visible || current == null) {
        _expiry?.cancel();
        _hide();
      } else {
        _notice = current;
        _show();
      }
    }
  }

  void _hide() {
    _notice = null;
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }

  void _show() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _notice != null) _show();
      });
      return;
    }
    final overlay = widget.navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    if (_entry != null) {
      _entry!.markNeedsBuild();
      return;
    }
    _entry = OverlayEntry(builder: _renderNotice);
    overlay.insert(_entry!);
  }

  @override
  Widget build(BuildContext context) => widget.child;
  Widget _renderNotice(BuildContext context) {
    final tokens = WingTokens.of(context), group = _notice;
    if (group == null) return const SizedBox.shrink();
    final notice = group.lead;
    final media = MediaQuery.of(context);
    final severity = healthAlertErrorSeverity(notice);
    final content = Padding(
      padding: const EdgeInsets.all(WingSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          StudioError(
            healthAlertCopy(notice).headline,
            severity: severity,
            framed: false,
            announce: false,
          ),
          if (healthAlertTriggerSummary(notice) case final summary?) ...[
            const SizedBox(height: WingSpacing.xs),
            Text(summary, style: tokens.typography.label),
          ],
          const SizedBox(height: WingSpacing.xs),
          Text(
            notice.connectionLabel,
            style: tokens.typography.label.copyWith(color: tokens.muted),
          ),
        ],
      ),
    );
    final openArea = notice.canOpen
        ? Tooltip(
            message: healthAlertActionLabel(notice),
            child: StudioButtonPress(
              child: InkWell(
                onTap: () {
                  _expiry?.cancel();
                  _hide();
                  _scope?.openAlert(notice);
                },
                child: content,
              ),
            ),
          )
        : content;
    final dismiss = StudioButtonPress(
      child: IconButton(
        tooltip: 'Dismiss health notice',
        color: tokens.muted,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        onPressed: () {
          _expiry?.cancel();
          _hide();
        },
        icon: const Icon(Icons.close, size: 20),
      ),
    );
    return Positioned(
      // Leave a generous gap below the compact toolbar, growing with text.
      // Keep the notice clear of the composer and keyboard.
      top: media.padding.top + media.textScaler.scale(48) + WingSpacing.xl * 2,
      left: media.padding.left + WingSpacing.xl,
      right: media.padding.right + WingSpacing.xl,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: TweenAnimationBuilder<double>(
            key: ValueKey((group.id, notice.occurrence)),
            tween: Tween(begin: 0, end: 1),
            duration: media.disableAnimations || media.accessibleNavigation
                ? Duration.zero
                : WingMotion.standard,
            curve: WingMotion.curve,
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(0, -WingSpacing.sm * (1 - value)),
                child: child,
              ),
            ),
            child: StudioErrorFrame(
              key: const ValueKey('health-alert-notice-card'),
              severity: severity,
              floating: true,
              child: Semantics(
                liveRegion: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: openArea),
                    dismiss,
                    const SizedBox(width: WingSpacing.xs),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _scope?.alerts.removeListener(_changed);
    _expiry?.cancel();
    _hide();
    super.dispose();
  }
}
