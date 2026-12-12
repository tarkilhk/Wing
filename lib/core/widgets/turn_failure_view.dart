import 'dart:async';

import 'package:flutter/material.dart';

import '../models/turn_failure.dart';
import '../theme/wing_theme.dart';
import 'studio_error.dart';
import 'selection_viewport.dart';

/// Recovery choices for a captured failure. Callbacks keep chat authority.
class TurnFailureView extends StatefulWidget {
  const TurnFailureView({
    super.key,
    required this.failure,
    this.onChooseModel,
    this.onReviewProvider,
    this.onSelectModel,
    this.onContinue,
    this.onReviewEndpoint,
    this.onRetry,
    this.now = DateTime.now,
  });
  final TurnFailure failure;
  final Future<void> Function()? onChooseModel,
      onReviewProvider,
      onContinue,
      onReviewEndpoint;
  final Future<bool> Function(TurnModelSuggestion)? onSelectModel;
  final VoidCallback? onRetry;
  final DateTime Function() now;

  @override
  State<TurnFailureView> createState() => _TurnFailureViewState();
}

class _TurnFailureViewState extends State<TurnFailureView> {
  Object? _pending;
  String? _error;
  String? _selected;
  Timer? _resetTimer;

  DateTime? get _effectiveReset =>
      widget.failure.usageLimit?.resetsAt ?? widget.failure.resetsAt;

  @override
  void initState() {
    super.initState();
    _syncResetTimer();
  }

  void _syncResetTimer() {
    _resetTimer?.cancel();
    _resetTimer = null;
    if (!mounted) return;
    final reset = _effectiveReset;
    if (reset == null) return;
    final current = widget.now();
    if (!reset.isAfter(current)) return;
    final remaining = reset.difference(current);
    final Duration delay;
    if (remaining <= const Duration(seconds: 60)) {
      delay = const Duration(seconds: 1);
    } else {
      final untilFast = remaining - const Duration(seconds: 60);
      delay = untilFast < const Duration(minutes: 1)
          ? untilFast
          : const Duration(minutes: 1);
    }
    _resetTimer = Timer(delay, () {
      if (!mounted) return;
      setState(() {});
      _syncResetTimer();
    });
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    _resetTimer = null;
    super.dispose();
  }

  Future<void> _perform(
    Object action,
    Future<String?> Function() perform,
  ) async {
    if (_pending != null) return;
    final failure = widget.failure;
    setState(() {
      _pending = action;
      _error = null;
      _selected = null;
    });
    try {
      final message = await perform();
      if (mounted && identical(widget.failure, failure)) {
        setState(() => _selected = message);
      }
    } catch (error) {
      if (mounted && identical(widget.failure, failure)) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && identical(widget.failure, failure)) {
        setState(() => _pending = null);
      }
    }
  }

  Future<void> _select(TurnModelSuggestion suggestion) =>
      _perform(suggestion, () async {
        final selected = await widget.onSelectModel!(suggestion);
        return selected
            ? '${suggestion.label} selected. Send your next message when ready.'
            : null;
      });

  @override
  void didUpdateWidget(TurnFailureView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.failure, widget.failure)) {
      _pending = null;
      _error = null;
      _selected = null;
      _syncResetTimer();
    } else if (!identical(oldWidget.now, widget.now)) {
      _syncResetTimer();
    }
  }

  static String _formatCountdown(Duration remaining) {
    if (remaining <= Duration.zero) return '0s';
    if (remaining.inDays >= 1) {
      final hours = remaining.inHours % 24;
      return hours > 0
          ? '${remaining.inDays}d ${hours}h'
          : '${remaining.inDays}d';
    }
    if (remaining.inHours >= 1) {
      final minutes = remaining.inMinutes % 60;
      return minutes > 0
          ? '${remaining.inHours}h ${minutes}m'
          : '${remaining.inHours}h';
    }
    if (remaining.inMinutes >= 1) {
      return '${remaining.inMinutes}m';
    }
    final seconds = remaining.inSeconds < 1 ? 1 : remaining.inSeconds;
    return '${seconds}s';
  }

  @override
  Widget build(BuildContext context) {
    final failure = widget.failure;
    final limit = failure.usageLimit;
    final reset = limit?.resetsAt ?? failure.resetsAt;
    final current = widget.now();
    final resetReady = reset != null && !current.isBefore(reset);
    final canRetry =
        widget.onRetry != null && (failure.retryable == true || resetReady);
    final colors = WingTokens.of(context);
    final local = reset?.toLocal();
    final material = MaterialLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StudioError(
          failure.title,
          severity: failure.blocking
              ? StudioErrorSeverity.error
              : StudioErrorSeverity.noResult,
        ),
        if (limit != null) Text(limit.message),
        if (failure.description case final description? when limit == null)
          Text(description),
        if (failure.recovery case final recovery?) Text(recovery),
        if (local != null && reset != null)
          Wrap(
            spacing: WingSpacing.sm,
            runSpacing: WingSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Resets ${material.formatShortDate(local)} · ${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}',
                style: colors.typography.label.copyWith(color: colors.muted),
              ),
              Text(
                resetReady
                    ? 'Ready to retry'
                    : 'Resets in ${_formatCountdown(reset.difference(current))}',
                key: const ValueKey('turn-failure-countdown'),
                style: colors.typography.label.copyWith(
                  color: resetReady ? colors.success : colors.warning,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        for (final suggestion
            in limit?.suggestions ?? const <TurnModelSuggestion>[])
          Row(
            children: [
              Expanded(
                child: Text(
                  '${suggestion.label}${suggestion.note == 'free'
                      ? ' · Free'
                      : suggestion.note == 'included'
                      ? ' · Included'
                      : ''}',
                ),
              ),
              _FailureAction(
                label: 'Use ${suggestion.label}',
                icon: Icons.swap_horiz,
                onPressed: widget.onSelectModel == null || _pending != null
                    ? null
                    : () => _select(suggestion),
                busy: identical(_pending, suggestion),
              ),
            ],
          ),
        if (_selected case final selected?) Text(selected),
        if (_error case final error?) StudioError(error),
        if (limit?.creditsAction != null)
          Text(
            'Credits are managed in your provider account. Model selection does not enable credit spending.',
            style: colors.typography.label.copyWith(color: colors.muted),
          ),
        Wrap(
          children: [
            if (canRetry)
              _FailureAction(
                label: 'Retry turn',
                icon: Icons.refresh,
                onPressed: _pending == null ? widget.onRetry : null,
              ),
            if (failure.canContinue && widget.onContinue != null)
              _FailureAction(
                label: 'Continue',
                icon: Icons.play_arrow_outlined,
                busy: _pending == 'continue',
                onPressed: _pending == null && _selected == null
                    ? () => _perform('continue', () async {
                        await widget.onContinue!();
                        return 'Continuation accepted. Your draft is unchanged.';
                      })
                    : null,
              ),
            if (failure.canReviewEndpoint && widget.onReviewEndpoint != null)
              _FailureAction(
                label: 'Review model endpoint',
                icon: Icons.dns_outlined,
                busy: _pending == 'endpoint',
                onPressed: _pending == null
                    ? () => _perform('endpoint', () async {
                        await widget.onReviewEndpoint!();
                        return null;
                      })
                    : null,
              ),
            if (failure.canChooseModel && widget.onChooseModel != null)
              _FailureAction(
                label: 'Choose model',
                icon: Icons.tune,
                busy: _pending == 'model',
                onPressed: _pending == null
                    ? () => _perform('model', () async {
                        await widget.onChooseModel!();
                        return null;
                      })
                    : null,
              ),
            if (failure.canReviewProvider && widget.onReviewProvider != null)
              _FailureAction(
                label: 'Review provider access',
                icon: Icons.key_outlined,
                busy: _pending == 'provider',
                onPressed: _pending == null
                    ? () => _perform('provider', () async {
                        await widget.onReviewProvider!();
                        return null;
                      })
                    : null,
              ),
          ],
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Error details'),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: viewportSelection(
                SelectableText(
                  [
                    failure.message,
                    if (failure.provider != null)
                      'Provider: ${failure.providerLabel ?? failure.provider}',
                    if (failure.model != null) 'Model: ${failure.model}',
                    if (failure.code.isNotEmpty) 'Code: ${failure.code}',
                    if (failure.retryable case final retryable?)
                      'Retryable: ${retryable ? 'yes' : 'no'}',
                  ].join('\n'),
                  selectionWidthStyle: .tight,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _FailureAction extends StatelessWidget {
  const _FailureAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.busy = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) => StudioButtonPress(
    child: IconButton(
      tooltip: label,
      onPressed: busy ? null : onPressed,
      icon: busy
          ? SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                backgroundColor: Theme.of(context).colorScheme.outlineVariant,
                semanticsLabel: label,
                value: MediaQuery.disableAnimationsOf(context) ? .75 : null,
              ),
            )
          : Icon(icon),
    ),
  );
}
