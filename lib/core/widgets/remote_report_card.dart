import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/remote_agent.dart';
import '../theme/bot_bubble_colors.dart';
import '../theme/oklch_color.dart';
import '../theme/wing_theme.dart';
import 'markdown_message_content.dart';
import 'remote_agent_avatar.dart';
import 'selection_viewport.dart';
import 'studio_error.dart'
    show StudioErrorSeverity, dismissTransientError, showTransientError;
import 'studio_loading.dart' show StudioRefreshMorphButton;

/// Collapsed-by-default Remote agent report message rendered in Wing's
/// [ProfileMessage] / [BotConversationScope] floating-avatar bot-bubble family.
///
/// - `Completed` reports collapse to header + tinted bottom footer so Hermes's
///   follow-up summary remains the primary reading surface.
/// - `Needs input` and `Failed` reports show a compact 1–2 line inline preview
///   even while collapsed.
/// - Expanding reveals any `Question from <agent>` callout, rendered Markdown
///   summary, structured Evidence list, and monospace Request ID.
class RemoteReportCard extends StatefulWidget {
  const RemoteReportCard({
    super.key,
    required this.report,
    this.timestamp,
    this.appearance,
    this.avatarBytes,
    this.initiallyExpanded = false,
    this.onFollowUp,
    this.onCopy,
    this.onOpenAgent,
    this.showCopyAction = true,
  });

  /// Exact floating-avatar geometry shared with `BotConversationScope` in
  /// `profile_message.dart` (kept local here to avoid a circular import when
  /// `ProfileMessage` embeds `RemoteReportCard`).
  static const double avatarInset = 12.0;
  static const double avatarSize = 54.0;
  static const double avatarSurround = 5.0;
  static const double avatarTopOffset = 22.0;

  final RemoteReportEnvelope report;
  final DateTime? timestamp;
  final RemoteAgentAppearance? appearance;
  final Uint8List? avatarBytes;
  final bool initiallyExpanded;
  final VoidCallback? onFollowUp;
  final VoidCallback? onCopy;
  final VoidCallback? onOpenAgent;
  final bool showCopyAction;

  @override
  State<RemoteReportCard> createState() => _RemoteReportCardState();
}

class _RemoteReportCardState extends State<RemoteReportCard> {
  late bool _expanded = widget.initiallyExpanded;
  bool _copied = false;
  Timer? _copyReset;

  @override
  void didUpdateWidget(RemoteReportCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report.contextId != widget.report.contextId) {
      _expanded = widget.initiallyExpanded;
      _copied = false;
      _copyReset?.cancel();
    }
  }

  @override
  void dispose() {
    _copyReset?.cancel();
    super.dispose();
  }

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
  }

  Future<void> _handleCopy() async {
    if (widget.onCopy != null) {
      widget.onCopy!();
      _flashCopied();
      return;
    }
    dismissTransientError(context, errorKey: 'copy-remote-report');
    try {
      await Clipboard.setData(ClipboardData(text: widget.report.copyText));
      if (!mounted) return;
      _flashCopied();
    } catch (_) {
      if (!mounted) return;
      showTransientError(
        context,
        'Could not copy report. Try again.',
        errorKey: 'copy-remote-report',
        icon: Icons.copy_outlined,
        severity: StudioErrorSeverity.noResult,
      );
    }
  }

  void _flashCopied() {
    _copyReset?.cancel();
    setState(() => _copied = true);
    _copyReset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final dark = theme.brightness == Brightness.dark;
    final surface = theme.colorScheme.surface;
    final report = widget.report;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motionDuration = reduceMotion ? Duration.zero : WingMotion.standard;

    final accentSeed = RemoteAgentAvatar.resolveColor(
      widget.appearance?.color,
      report.agent,
    );
    final fill = Color.lerp(surface, accentSeed, dark ? 0.14 : 0.10)!;
    final footerFill = Color.lerp(surface, fill, 0.5)!;
    final tile = dark
        ? Color.lerp(fill, theme.colorScheme.onSurface, 0.09)!
        : Color.lerp(fill, theme.colorScheme.surfaceContainerLowest, 0.75)!;

    final frame = switch (report.outcome) {
      RemoteReportOutcome.completed =>
        Color.lerp(accentSeed, theme.colorScheme.outlineVariant, 0.55)!,
      RemoteReportOutcome.needsInput =>
        Color.lerp(tokens.warning, theme.colorScheme.outlineVariant, 0.35)!,
      RemoteReportOutcome.failed =>
        Color.lerp(tokens.danger, theme.colorScheme.outlineVariant, 0.35)!,
    };

    final bubblePalette = BotBubbleColors.fromAvatar(accentSeed, theme);
    final primaryText = readableForeground(
      theme.colorScheme.onSurface,
      [fill],
      theme.brightness,
      minimum: 7,
    );
    final mutedText = readableForeground(
      theme.colorScheme.onSurfaceVariant,
      [fill],
      theme.brightness,
    );
    final footerTimestampColor = readableForeground(
      theme.colorScheme.onSurfaceVariant,
      [footerFill],
      theme.brightness,
    );

    final showCollapsedPreview =
        !_expanded &&
        report.outcome != RemoteReportOutcome.completed &&
        report.previewLine.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              key: ValueKey(('remote-report-bubble', report.contextId)),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: WingRadius.card,
                border: Border.all(color: frame),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(
                    context,
                    theme: theme,
                    tokens: tokens,
                    fill: fill,
                    primaryText: primaryText,
                    mutedText: mutedText,
                    motionDuration: motionDuration,
                  ),
                  if (reduceMotion)
                    _buildBodyContent(
                      context,
                      theme: theme,
                      tokens: tokens,
                      fill: fill,
                      palette: bubblePalette,
                      primaryText: primaryText,
                      mutedText: mutedText,
                      showCollapsedPreview: showCollapsedPreview,
                    )
                  else
                    AnimatedSize(
                      duration: motionDuration,
                      curve: WingMotion.curve,
                      alignment: Alignment.topCenter,
                      child: _buildBodyContent(
                        context,
                        theme: theme,
                        tokens: tokens,
                        fill: fill,
                        palette: bubblePalette,
                        primaryText: primaryText,
                        mutedText: mutedText,
                        showCollapsedPreview: showCollapsedPreview,
                      ),
                    ),
                  _buildFooter(
                    context,
                    theme: theme,
                    footerFill: footerFill,
                    timestampColor: footerTimestampColor,
                  ),
                ],
              ),
            ),
            PositionedDirectional(
              start: RemoteReportCard.avatarInset + 1,
              top: -RemoteReportCard.avatarTopOffset,
              child: _buildFloatingAvatar(
                context,
                surface: surface,
                tile: tile,
                frame: frame,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBodyContent(
    BuildContext context, {
    required ThemeData theme,
    required WingTokens tokens,
    required Color fill,
    required BotBubbleColors palette,
    required Color primaryText,
    required Color mutedText,
    required bool showCollapsedPreview,
  }) {
    if (_expanded) {
      return _buildExpandedBody(
        context,
        theme: theme,
        tokens: tokens,
        palette: palette,
        primaryText: primaryText,
        mutedText: mutedText,
      );
    }
    if (showCollapsedPreview) {
      return _buildCollapsedPreview(
        theme: theme,
        tokens: tokens,
        fill: fill,
        primaryText: primaryText,
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildFloatingAvatar(
    BuildContext context, {
    required Color surface,
    required Color tile,
    required Color frame,
  }) {
    final report = widget.report;
    final portrait = Container(
      key: ValueKey(('remote-report-avatar-frame', report.contextId)),
      width: RemoteReportCard.avatarSize,
      height: RemoteReportCard.avatarSize,
      decoration: BoxDecoration(
        color: tile,
        borderRadius: WingRadius.card,
        border: Border.all(color: frame),
        boxShadow: [
          BoxShadow(
            color: surface,
            spreadRadius: RemoteReportCard.avatarSurround,
          ),
        ],
      ),
      alignment: Alignment.center,
      child: RemoteAgentAvatar(
        name: report.agent,
        appearance: widget.appearance,
        imageBytes: widget.avatarBytes,
        size: 34,
        badgeSurfaceColor: tile,
      ),
    );

    final onOpenAgent = widget.onOpenAgent;
    if (onOpenAgent == null) return portrait;
    return Tooltip(
      message: 'Open ${report.agent}',
      child: Semantics(
        button: true,
        label: 'Open ${report.agent}, Remote agent',
        child: StudioButtonPress(
          child: InkWell(
            key: ValueKey(('remote-report-avatar-tap', report.contextId)),
            borderRadius: WingRadius.card,
            onTap: onOpenAgent,
            child: portrait,
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required ThemeData theme,
    required WingTokens tokens,
    required Color fill,
    required Color primaryText,
    required Color mutedText,
    required Duration motionDuration,
  }) {
    final report = widget.report;
    final cueLabel = _expanded ? 'Hide' : 'Report';

    return Semantics(
      button: true,
      expanded: _expanded,
      label:
          '${report.agent}, ${report.outcomeLabel}, ${_expanded ? 'hide report' : 'expand report'}',
      child: InkWell(
        key: ValueKey(('remote-report-header', report.contextId)),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(WingRadius.md),
        ),
        onTap: _toggleExpanded,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(82, 6, 10, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: WingSpacing.sm,
                    runSpacing: WingSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        report.agent,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: primaryText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      _OutcomePill(
                        outcome: report.outcome,
                        label: report.outcomeLabel,
                        tokens: tokens,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: WingSpacing.xs),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      cueLabel,
                      style: tokens.typography.label.copyWith(color: mutedText),
                    ),
                    const SizedBox(width: 2),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: motionDuration,
                      curve: WingMotion.curve,
                      child: Icon(
                        Icons.expand_more,
                        size: 18,
                        color: mutedText,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCollapsedPreview({
    required ThemeData theme,
    required WingTokens tokens,
    required Color fill,
    required Color primaryText,
  }) {
    final report = widget.report;
    final accent = report.outcome == RemoteReportOutcome.needsInput
        ? tokens.warning
        : tokens.danger;
    final indicatorColor = readableForeground(
      accent,
      [fill],
      tokens.brightness,
      minimum: 3.0,
    );
    return Padding(
      key: ValueKey(('remote-report-preview', report.contextId)),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Icon(
              report.outcome == RemoteReportOutcome.needsInput
                  ? Icons.help_outline
                  : Icons.error_outline,
              size: 15,
              color: indicatorColor,
            ),
          ),
          const SizedBox(width: WingSpacing.sm),
          Expanded(
            child: Text(
              report.previewLine,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: primaryText),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedBody(
    BuildContext context, {
    required ThemeData theme,
    required WingTokens tokens,
    required BotBubbleColors palette,
    required Color primaryText,
    required Color mutedText,
  }) {
    final report = widget.report;
    final question = report.question?.trim();
    final showQuestion =
        report.outcome == RemoteReportOutcome.needsInput &&
        question != null &&
        question.isNotEmpty;

    return Padding(
      key: ValueKey(('remote-report-body', report.contextId)),
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showQuestion) ...[
            _QuestionCallout(
              agent: report.agent,
              question: question,
              tokens: tokens,
            ),
            const SizedBox(height: WingSpacing.md),
          ],
          if (report.summary.trim().isNotEmpty)
            Theme(
              data: palette.markdownTheme(theme),
              child: MarkdownMessageContent(
                data: report.summary,
                loadImages: false,
                deliverables: false,
              ),
            ),
          if (report.evidence.isNotEmpty) ...[
            const SizedBox(height: WingSpacing.md),
            Text(
              'Evidence',
              style: tokens.typography.label.copyWith(
                color: mutedText,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: WingSpacing.xs),
            for (final item in report.evidence)
              Padding(
                padding: const EdgeInsets.only(bottom: WingSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Container(
                        width: 4,
                        height: 4,
                        decoration: BoxDecoration(
                          color: mutedText,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: WingSpacing.sm),
                    Expanded(
                      child: viewportSelection(
                        SelectableText(
                          item,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: primaryText,
                          ),
                          selectionWidthStyle: .tight,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (report.contextId.trim().isNotEmpty) ...[
            const SizedBox(height: WingSpacing.sm),
            viewportSelection(
              SelectableText(
                'Request ID: ${report.contextId.trim()}',
                style: tokens.typography.mono.copyWith(
                  fontSize: 12,
                  color: mutedText,
                ),
                selectionWidthStyle: .tight,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFooter(
    BuildContext context, {
    required ThemeData theme,
    required Color footerFill,
    required Color timestampColor,
  }) {
    final report = widget.report;
    final timestamp = _formatTimestamp(context, color: timestampColor);
    final actionStyle = IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      maximumSize: const Size(48, 48),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      foregroundColor: theme.colorScheme.onSurface,
    );

    final controls = <Widget>[
      if (widget.onFollowUp != null)
        StudioButtonPress(
          child: IconButton(
            key: ValueKey(('remote-report-reply', report.contextId)),
            tooltip: 'Follow up with ${report.agent}',
            style: actionStyle,
            onPressed: widget.onFollowUp,
            icon: const Icon(Icons.reply_outlined, size: 18),
          ),
        ),
      if (widget.showCopyAction)
        StudioButtonPress(
          child: IconButton(
            key: ValueKey(('remote-report-copy', report.contextId)),
            tooltip: 'Copy report',
            style: actionStyle,
            onPressed: _handleCopy,
            icon: Icon(
              _copied ? Icons.check : Icons.copy_outlined,
              size: 18,
            ),
          ),
        ),
    ];

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        bottom: Radius.circular(WingRadius.md),
      ),
      child: Material(
        key: ValueKey(('remote-report-footer', report.contextId)),
        color: footerFill,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final enlarged = MediaQuery.textScalerOf(context).scale(12) > 18;
            final availableWidth = bounds.maxWidth - 14;
            final stacked =
                timestamp != null &&
                controls.isNotEmpty &&
                (enlarged ||
                    timestamp.width + 8 + controls.length * 48 > availableWidth);

            return Padding(
              padding: const EdgeInsetsDirectional.only(start: 12, end: 2),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: stacked
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: WingSpacing.sm),
                            child: timestamp.widget,
                          ),
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: controls,
                            ),
                          ),
                        ],
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (timestamp != null)
                            Flexible(child: timestamp.widget)
                          else
                            const SizedBox.shrink(),
                          Row(mainAxisSize: MainAxisSize.min, children: controls),
                        ],
                      ),
              ),
            );
          },
        ),
      ),
    );
  }

  ({Widget widget, double width})? _formatTimestamp(
    BuildContext context, {
    required Color color,
  }) {
    final date = widget.timestamp?.toLocal();
    if (date == null) return null;
    final localizations = MaterialLocalizations.of(context);
    final time = TimeOfDay.fromDateTime(date);
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final compact =
        '${date.day.toString().padLeft(2, '0')} ${months[date.month - 1]}, '
        '${localizations.formatTimeOfDay(time, alwaysUse24HourFormat: true)}';
    final full =
        '${localizations.formatFullDate(date)}, '
        '${localizations.formatTimeOfDay(time, alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.1,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: color,
    );
    final painter = TextPainter(
      text: TextSpan(text: compact, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return (
      widget: Tooltip(
        message: full,
        excludeFromSemantics: true,
        child: Text(
          compact,
          semanticsLabel: full,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
      width: width,
    );
  }
}

class _OutcomePill extends StatelessWidget {
  const _OutcomePill({
    required this.outcome,
    required this.label,
    required this.tokens,
  });

  final RemoteReportOutcome outcome;
  final String label;
  final WingTokens tokens;

  @override
  Widget build(BuildContext context) {
    final dark = tokens.brightness == Brightness.dark;
    final Color accent;
    final Color background;
    switch (outcome) {
      case RemoteReportOutcome.completed:
        accent = tokens.success;
        background = Color.lerp(tokens.raised, tokens.success, dark ? 0.20 : 0.12)!;
      case RemoteReportOutcome.needsInput:
        accent = tokens.warning;
        background = tokens.warningSurface;
      case RemoteReportOutcome.failed:
        accent = tokens.danger;
        background = tokens.dangerSurface;
    }
    final border = Color.lerp(tokens.border, accent, dark ? 0.55 : 0.45)!;
    final textColor = readableForeground(
      accent,
      [background],
      tokens.brightness,
      minimum: 4.5,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: WingRadius.control,
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: tokens.typography.label.copyWith(
          color: textColor,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _QuestionCallout extends StatelessWidget {
  const _QuestionCallout({
    required this.agent,
    required this.question,
    required this.tokens,
  });

  final String agent;
  final String question;
  final WingTokens tokens;

  @override
  Widget build(BuildContext context) {
    final dark = tokens.brightness == Brightness.dark;
    final background = tokens.warningSurface;
    final border = Color.lerp(tokens.border, tokens.warning, dark ? 0.55 : 0.45)!;
    final headingColor = readableForeground(
      tokens.warning,
      [background],
      tokens.brightness,
      minimum: 4.5,
    );
    final bodyColor = readableForeground(
      tokens.onSurface,
      [background],
      tokens.brightness,
      minimum: 7,
    );

    return Container(
      padding: const EdgeInsets.all(WingSpacing.md),
      decoration: BoxDecoration(
        color: background,
        borderRadius: WingRadius.control,
        border: Border.all(color: border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Question from $agent',
            style: tokens.typography.label.copyWith(
              color: headingColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: WingSpacing.xs),
          viewportSelection(
            SelectableText(
              question,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: bodyColor,
              ),
              selectionWidthStyle: .tight,
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders one or more [RemoteReportEnvelope] cards (supporting batched
/// `a2a-async-<uuid>` deliveries cleanly without collapsing distinct senders).
class RemoteReportBatchView extends StatelessWidget {
  const RemoteReportBatchView({
    super.key,
    required this.reports,
    this.timestamp,
    this.appearances = const {},
    this.avatars = const {},
    this.initiallyExpanded = false,
    this.onFollowUp,
    this.onCopy,
    this.onOpenAgent,
    this.showCopyAction = true,
  });

  final List<RemoteReportEnvelope> reports;
  final DateTime? timestamp;
  final Map<String, RemoteAgentAppearance> appearances;
  final Map<String, Uint8List> avatars;
  final bool initiallyExpanded;
  final ValueChanged<RemoteReportEnvelope>? onFollowUp;
  final ValueChanged<RemoteReportEnvelope>? onCopy;
  final ValueChanged<String>? onOpenAgent;
  final bool showCopyAction;

  @override
  Widget build(BuildContext context) {
    if (reports.isEmpty) return const SizedBox.shrink();
    if (reports.length == 1) {
      final report = reports.single;
      return RemoteReportCard(
        key: ValueKey(('remote-report-card', report.contextId)),
        report: report,
        timestamp: timestamp,
        appearance: appearances[report.agent],
        avatarBytes: avatars[report.agent],
        initiallyExpanded: initiallyExpanded,
        onFollowUp: onFollowUp == null ? null : () => onFollowUp!(report),
        onCopy: onCopy == null ? null : () => onCopy!(report),
        onOpenAgent:
            onOpenAgent == null ? null : () => onOpenAgent!(report.agent),
        showCopyAction: showCopyAction,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < reports.length; i++) ...[
          if (i > 0) const SizedBox(height: WingSpacing.sm),
          RemoteReportCard(
            key: ValueKey(('remote-report-card', reports[i].contextId, i)),
            report: reports[i],
            timestamp: timestamp,
            appearance: appearances[reports[i].agent],
            avatarBytes: avatars[reports[i].agent],
            initiallyExpanded: initiallyExpanded,
            onFollowUp:
                onFollowUp == null ? null : () => onFollowUp!(reports[i]),
            onCopy: onCopy == null ? null : () => onCopy!(reports[i]),
            onOpenAgent: onOpenAgent == null
                ? null
                : () => onOpenAgent!(reports[i].agent),
            showCopyAction: showCopyAction,
          ),
        ],
      ],
    );
  }
}

/// Live delegation host callbacks passed into transcript activity sections so
/// [RemoteDelegationSentCard] stays synchronized with `RemoteAgentsSession`.
class RemoteDelegationSentCardHost {
  const RemoteDelegationSentCardHost({
    this.listenable,
    this.delegationFor,
    this.isChecking,
    this.appearanceFor,
    this.avatarBytesFor,
    this.onCheckNow,
    this.onCancel,
    this.onOpenAgent,
  });

  final Listenable? listenable;
  final RemoteDelegation? Function(String requestId)? delegationFor;
  final bool Function(String requestId)? isChecking;
  final RemoteAgentAppearance? Function(String agent)? appearanceFor;
  final Uint8List? Function(String agent)? avatarBytesFor;
  final Future<void> Function(String requestId, String agent)? onCheckNow;
  final Future<void> Function(String requestId, String agent)? onCancel;
  final ValueChanged<String>? onOpenAgent;
}

/// Collapsed-by-default outgoing Remote Agent delegation ("Message sent") card
/// paired with [RemoteReportCard] in the same floating-avatar bot-bubble family.
///
/// Materializes what was dispatched to a remote A2A peer, renders live polling /
/// push / auto-check paused status indicators, and offers an icon-only manual
/// **Check now** pull button (`StudioRefreshMorphButton`) and **Cancel** action
/// right inside the chat transcript.
class RemoteDelegationSentCard extends StatefulWidget {
  const RemoteDelegationSentCard({
    super.key,
    required this.sent,
    this.delegation,
    this.appearance,
    this.avatarBytes,
    this.initiallyExpanded = false,
    this.checking = false,
    this.onCheckNow,
    this.onCancel,
    this.onOpenAgent,
    this.showCopyAction = true,
    this.clock = DateTime.now,
  });

  final RemoteDelegationSentEnvelope sent;
  final RemoteDelegation? delegation;
  final RemoteAgentAppearance? appearance;
  final Uint8List? avatarBytes;
  final bool initiallyExpanded;
  final bool checking;
  final Future<void> Function()? onCheckNow;
  final Future<void> Function()? onCancel;
  final VoidCallback? onOpenAgent;
  final bool showCopyAction;
  final DateTime Function() clock;

  /// Human-friendly relative age for a remote delegation's last status check
  /// (e.g. `<1m ago`, `5m ago`, `2h ago`, `1d ago`).
  static String formatRelativeTime(DateTime checkedAt, {DateTime? now}) {
    final current = (now ?? DateTime.now()).toLocal();
    final diff = current.difference(checkedAt.toLocal());
    if (diff.isNegative || diff.inSeconds < 60) return '<1m ago';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  @override
  State<RemoteDelegationSentCard> createState() =>
      _RemoteDelegationSentCardState();
}

class _RemoteDelegationSentCardState extends State<RemoteDelegationSentCard>
    with WidgetsBindingObserver {
  late bool _expanded = widget.initiallyExpanded;
  bool _copied = false;
  bool _localChecking = false;
  Timer? _copyReset;
  Timer? _relativeTimer;

  bool get _isChecking => widget.checking || _localChecking;

  String get _cardId =>
      widget.sent.requestId ?? '${widget.sent.agent}:${widget.sent.task.hashCode}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRelativeTimer();
  }

  @override
  void didUpdateWidget(RemoteDelegationSentCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sent.requestId != widget.sent.requestId) {
      _expanded = widget.initiallyExpanded;
      _copied = false;
      _copyReset?.cancel();
    }
    _syncRelativeTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncRelativeTimer();
    if (mounted) setState(() {});
  }

  void _syncRelativeTimer() {
    _relativeTimer?.cancel();
    _relativeTimer = null;
    final d = widget.delegation;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (d == null ||
        d.lastCheckedAt == null ||
        !d.isWorking ||
        !TickerMode.valuesOf(context).enabled ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    _relativeTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _copyReset?.cancel();
    _relativeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _toggleExpanded() => setState(() => _expanded = !_expanded);

  Future<void> _handleCopy() async {
    dismissTransientError(context, errorKey: 'copy-remote-sent');
    try {
      await Clipboard.setData(ClipboardData(text: widget.sent.task));
      if (!mounted) return;
      _copyReset?.cancel();
      setState(() => _copied = true);
      _copyReset = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _copied = false);
      });
    } catch (_) {
      if (!mounted) return;
      showTransientError(
        context,
        'Could not copy sent task. Try again.',
        errorKey: 'copy-remote-sent',
        icon: Icons.copy_outlined,
        severity: StudioErrorSeverity.noResult,
      );
    }
  }

  Future<void> _handleCheckNow() async {
    final handler = widget.onCheckNow;
    if (handler == null || _isChecking) return;
    setState(() => _localChecking = true);
    try {
      await handler();
    } finally {
      if (mounted) setState(() => _localChecking = false);
    }
  }

  ({
    String label,
    Color color,
    bool livePulse,
    bool paused,
    bool active,
    bool canCheck,
    String? inlinePreview,
    String? footerStatus,
  })
  _resolveVisualState(WingTokens tokens) {
    final d = widget.delegation;
    final sent = widget.sent;

    if (d != null) {
      if (d.deliveryStatus == RemoteDelegationDeliveryStatus.delivered) {
        return (
          label: switch (d.reportOutcome) {
            RemoteReportOutcome.needsInput => 'Needs input',
            RemoteReportOutcome.failed => 'Failed',
            RemoteReportOutcome.completed || null => 'Replied',
          },
          color: switch (d.reportOutcome) {
            RemoteReportOutcome.needsInput => tokens.warning,
            RemoteReportOutcome.failed => tokens.danger,
            RemoteReportOutcome.completed || null => tokens.muted,
          },
          livePulse: false,
          paused: false,
          active: false,
          canCheck: false,
          inlinePreview: null,
          footerStatus: null,
        );
      }
      if (d.deliveryStatus == RemoteDelegationDeliveryStatus.canceled) {
        return (
          label: 'Canceled',
          color: tokens.muted,
          livePulse: false,
          paused: false,
          active: false,
          canCheck: false,
          inlinePreview: null,
          footerStatus: null,
        );
      }
      if (d.isFailed) {
        return (
          label: d.statusLabel,
          color: tokens.danger,
          livePulse: false,
          paused: false,
          active: false,
          canCheck: false,
          inlinePreview: d.pollError ?? sent.errorMessage,
          footerStatus: null,
        );
      }
      final checkedRel = _relativeTime(d.lastCheckedAt);
      final lastCheckedFooter = _isChecking
          ? 'Checking…'
          : checkedRel != null
          ? 'Last checked $checkedRel'
          : null;
      if (d.isPollPaused) {
        final detail = d.pollError?.isNotEmpty == true
            ? d.pollError!
            : 'Tap check to pull latest status';
        return (
          label: 'Auto-check paused',
          color: tokens.warning,
          livePulse: false,
          paused: true,
          active: true,
          canCheck: d.canCheck && widget.onCheckNow != null,
          inlinePreview: detail,
          footerStatus: lastCheckedFooter,
        );
      }
      if (d.isWaitingPush) {
        return (
          label: 'Waiting for push',
          color: tokens.success,
          livePulse: true,
          paused: false,
          active: true,
          canCheck: d.canCheck && widget.onCheckNow != null,
          inlinePreview: d.statusText,
          footerStatus: lastCheckedFooter,
        );
      }
      if (d.isWaitingSync) {
        return (
          label: 'Waiting (sync)',
          color: tokens.warning,
          livePulse: true,
          paused: false,
          active: true,
          canCheck: false,
          inlinePreview: d.statusText,
          footerStatus: 'No polling',
        );
      }
      return (
        label: d.statusLabel,
        color: tokens.running,
        livePulse: d.isWorking,
        paused: false,
        active: d.isWorking,
        canCheck: d.canCheck && widget.onCheckNow != null,
        inlinePreview: d.statusText,
        footerStatus: lastCheckedFooter,
      );
    }

    // Fallback before live delegation row hydrates (or historical archived call).
    if (sent.errorMessage != null || sent.initialStatus == 'rejected') {
      return (
        label: 'Rejected',
        color: tokens.danger,
        livePulse: false,
        paused: false,
        active: false,
        canCheck: false,
        inlinePreview: sent.errorMessage,
        footerStatus: null,
      );
    }
    if (sent.initialStatus == 'uncertain') {
      return (
        label: 'Outcome unknown',
        color: tokens.warning,
        livePulse: false,
        paused: false,
        active: false,
        canCheck: false,
        inlinePreview: null,
        footerStatus: null,
      );
    }
    return (
      label: 'Sent',
      color: tokens.muted,
      livePulse: false,
      paused: false,
      active: false,
      canCheck: false,
      inlinePreview: null,
      footerStatus: switch (sent.initialDeliveryMode) {
        'push' => 'Push',
        'polling' => 'Polling',
        'sync' => 'Sync only',
        _ => null,
      },
    );
  }

  String? _relativeTime(DateTime? dt) {
    if (dt == null) return null;
    return RemoteDelegationSentCard.formatRelativeTime(
      dt,
      now: widget.clock(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final dark = theme.brightness == Brightness.dark;
    final surface = theme.colorScheme.surface;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motionDuration = reduceMotion ? Duration.zero : WingMotion.standard;
    final state = _resolveVisualState(tokens);

    final accentSeed = RemoteAgentAvatar.resolveColor(
      widget.appearance?.color,
      widget.sent.agent,
    );
    final fill = Color.lerp(surface, accentSeed, dark ? 0.11 : 0.08)!;
    final footerFill = Color.lerp(surface, fill, 0.5)!;
    final tile = dark
        ? Color.lerp(fill, theme.colorScheme.onSurface, 0.09)!
        : Color.lerp(fill, theme.colorScheme.surfaceContainerLowest, 0.75)!;
    final frame = state.paused
        ? Color.lerp(tokens.warning, theme.colorScheme.outlineVariant, 0.35)!
        : state.color == tokens.danger
        ? Color.lerp(tokens.danger, theme.colorScheme.outlineVariant, 0.35)!
        : Color.lerp(accentSeed, theme.colorScheme.outlineVariant, 0.6)!;

    final bubblePalette = BotBubbleColors.fromAvatar(accentSeed, theme);
    final primaryText = readableForeground(
      theme.colorScheme.onSurface,
      [fill],
      theme.brightness,
      minimum: 7,
    );
    final mutedText = readableForeground(
      theme.colorScheme.onSurfaceVariant,
      [fill],
      theme.brightness,
    );
    final footerTextColor = readableForeground(
      theme.colorScheme.onSurfaceVariant,
      [footerFill],
      theme.brightness,
    );

    final showCollapsedPreview =
        !_expanded &&
        (state.inlinePreview != null && state.inlinePreview!.trim().isNotEmpty);

    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              key: ValueKey(('remote-sent-bubble', _cardId)),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: WingRadius.card,
                border: Border.all(color: frame),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(
                    context,
                    theme: theme,
                    tokens: tokens,
                    primaryText: primaryText,
                    mutedText: mutedText,
                    motionDuration: motionDuration,
                    state: state,
                  ),
                  if (reduceMotion)
                    _buildBodyContent(
                      context,
                      theme: theme,
                      tokens: tokens,
                      fill: fill,
                      palette: bubblePalette,
                      primaryText: primaryText,
                      mutedText: mutedText,
                      showCollapsedPreview: showCollapsedPreview,
                      inlinePreview: state.inlinePreview,
                      paused: state.paused,
                    )
                  else
                    AnimatedSize(
                      duration: motionDuration,
                      curve: WingMotion.curve,
                      alignment: Alignment.topCenter,
                      child: _buildBodyContent(
                        context,
                        theme: theme,
                        tokens: tokens,
                        fill: fill,
                        palette: bubblePalette,
                        primaryText: primaryText,
                        mutedText: mutedText,
                        showCollapsedPreview: showCollapsedPreview,
                        inlinePreview: state.inlinePreview,
                        paused: state.paused,
                      ),
                    ),
                  _buildFooter(
                    context,
                    theme: theme,
                    tokens: tokens,
                    footerFill: footerFill,
                    footerTextColor: footerTextColor,
                    state: state,
                  ),
                ],
              ),
            ),
            PositionedDirectional(
              start: RemoteReportCard.avatarInset + 1,
              top: -RemoteReportCard.avatarTopOffset,
              child: _buildFloatingAvatar(
                context,
                surface: surface,
                tile: tile,
                frame: frame,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingAvatar(
    BuildContext context, {
    required Color surface,
    required Color tile,
    required Color frame,
  }) {
    final portrait = Container(
      key: ValueKey(('remote-sent-avatar-frame', _cardId)),
      width: RemoteReportCard.avatarSize,
      height: RemoteReportCard.avatarSize,
      decoration: BoxDecoration(
        color: tile,
        borderRadius: WingRadius.card,
        border: Border.all(color: frame),
        boxShadow: [
          BoxShadow(
            color: surface,
            spreadRadius: RemoteReportCard.avatarSurround,
          ),
        ],
      ),
      alignment: Alignment.center,
      child: RemoteAgentAvatar(
        name: widget.sent.agent,
        appearance: widget.appearance,
        imageBytes: widget.avatarBytes,
        size: 34,
        badgeSurfaceColor: tile,
      ),
    );
    final onOpenAgent = widget.onOpenAgent;
    if (onOpenAgent == null) return portrait;
    return Tooltip(
      message: 'Open ${widget.sent.agent}',
      child: Semantics(
        button: true,
        label: 'Open ${widget.sent.agent}, Remote agent',
        child: StudioButtonPress(
          child: InkWell(
            key: ValueKey(('remote-sent-avatar-tap', _cardId)),
            borderRadius: WingRadius.card,
            onTap: onOpenAgent,
            child: portrait,
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required ThemeData theme,
    required WingTokens tokens,
    required Color primaryText,
    required Color mutedText,
    required Duration motionDuration,
    required ({
      String label,
      Color color,
      bool livePulse,
      bool paused,
      bool active,
      bool canCheck,
      String? inlinePreview,
      String? footerStatus,
    })
    state,
  }) {
    final cueLabel = _expanded ? 'Hide' : 'Task';
    final pillTint = state.color.withValues(alpha: 0.14);
    final pillText = readableForeground(
      state.color,
      [pillTint],
      tokens.brightness,
      minimum: 4.5,
    );

    return Semantics(
      button: true,
      expanded: _expanded,
      label:
          'Sent to ${widget.sent.agent}, ${state.label}, ${_expanded ? 'hide sent task' : 'expand sent task'}',
      child: InkWell(
        key: ValueKey(('remote-sent-header', _cardId)),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(WingRadius.md),
        ),
        onTap: _toggleExpanded,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(82, 6, 10, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: WingSpacing.sm,
                    runSpacing: WingSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.north_east_rounded,
                            size: 14,
                            color: mutedText,
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              widget.sent.agent,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: primaryText,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Container(
                        key: ValueKey(('remote-sent-status-pill', _cardId)),
                        padding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.sm,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: pillTint,
                          borderRadius: WingRadius.control,
                          border: Border.all(
                            color: state.color.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (state.livePulse) ...[
                              _LivePulseDot(color: pillText),
                              const SizedBox(width: 5),
                            ] else if (state.paused) ...[
                              Icon(
                                Icons.pause_circle_outline,
                                size: 12,
                                color: pillText,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: Text(
                                state.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tokens.typography.label.copyWith(
                                  color: pillText,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: WingSpacing.xs),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      cueLabel,
                      style: tokens.typography.label.copyWith(color: mutedText),
                    ),
                    const SizedBox(width: 2),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: motionDuration,
                      curve: WingMotion.curve,
                      child: Icon(
                        Icons.expand_more,
                        size: 18,
                        color: mutedText,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBodyContent(
    BuildContext context, {
    required ThemeData theme,
    required WingTokens tokens,
    required Color fill,
    required BotBubbleColors palette,
    required Color primaryText,
    required Color mutedText,
    required bool showCollapsedPreview,
    required String? inlinePreview,
    required bool paused,
  }) {
    if (_expanded) {
      final d = widget.delegation;
      return Padding(
        key: ValueKey(('remote-sent-body', _cardId)),
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.sent.followUpTo != null) ...[
              Text(
                'Follow-up to ${widget.sent.followUpTo}',
                style: tokens.typography.mono.copyWith(
                  fontSize: 11,
                  color: mutedText,
                ),
              ),
              const SizedBox(height: WingSpacing.xs),
            ],
            Theme(
              data: palette.markdownTheme(theme),
              child: MarkdownMessageContent(
                data: widget.sent.task,
                loadImages: false,
                deliverables: false,
              ),
            ),
            if (d?.pollError != null && d!.pollError!.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              Text(
                d.pollError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: readableForeground(
                    tokens.warning,
                    [fill],
                    tokens.brightness,
                    minimum: 4.5,
                  ),
                ),
              ),
            ],
            if (widget.sent.requestId != null &&
                widget.sent.requestId!.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              viewportSelection(
                SelectableText(
                  'Request ID: ${widget.sent.requestId}',
                  style: tokens.typography.mono.copyWith(
                    fontSize: 12,
                    color: mutedText,
                  ),
                  selectionWidthStyle: .tight,
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (showCollapsedPreview && inlinePreview != null) {
      final accent = paused ? tokens.warning : tokens.muted;
      final iconColor = readableForeground(
        accent,
        [fill],
        tokens.brightness,
        minimum: 3.0,
      );
      return Padding(
        key: ValueKey(('remote-sent-preview', _cardId)),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Icon(
                paused ? Icons.pause_circle_outline : Icons.sync_outlined,
                size: 14,
                color: iconColor,
              ),
            ),
            const SizedBox(width: WingSpacing.sm),
            Expanded(
              child: Text(
                inlinePreview,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: primaryText),
              ),
            ),
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildFooter(
    BuildContext context, {
    required ThemeData theme,
    required WingTokens tokens,
    required Color footerFill,
    required Color footerTextColor,
    required ({
      String label,
      Color color,
      bool livePulse,
      bool paused,
      bool active,
      bool canCheck,
      String? inlinePreview,
      String? footerStatus,
    })
    state,
  }) {
    final actionStyle = IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      maximumSize: const Size(48, 48),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      foregroundColor: theme.colorScheme.onSurface,
    );

    final controls = <Widget>[
      if (state.canCheck)
        StudioRefreshMorphButton(
          key: ValueKey(('remote-sent-check', _cardId)),
          tooltip: 'Check remote status now',
          iconSize: 18,
          style: actionStyle,
          onPressed: _isChecking ? null : () => unawaited(_handleCheckNow()),
        ),
      if (state.active && widget.onCancel != null)
        StudioButtonPress(
          child: IconButton(
            key: ValueKey(('remote-sent-cancel', _cardId)),
            tooltip: 'Cancel delegation',
            style: actionStyle,
            onPressed: () => unawaited(widget.onCancel!()),
            icon: const Icon(Icons.cancel_outlined, size: 18),
          ),
        ),
      if (widget.showCopyAction)
        StudioButtonPress(
          child: IconButton(
            key: ValueKey(('remote-sent-copy', _cardId)),
            tooltip: 'Copy sent task',
            style: actionStyle,
            onPressed: _handleCopy,
            icon: Icon(
              _copied ? Icons.check : Icons.copy_outlined,
              size: 18,
            ),
          ),
        ),
    ];

    final ts = widget.delegation?.createdAt ?? widget.sent.timestamp;
    final formattedTime = ts == null
        ? null
        : MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(ts.toLocal()),
            alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
          );
    final metaParts = [
      ?formattedTime,
      if (state.footerStatus != null && state.footerStatus!.isNotEmpty)
        state.footerStatus!,
    ];
    final metaLabel = metaParts.join(' · ');

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        bottom: Radius.circular(WingRadius.md),
      ),
      child: Material(
        key: ValueKey(('remote-sent-footer', _cardId)),
        color: footerFill,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final enlarged = MediaQuery.textScalerOf(context).scale(12) > 18;
            final style = tokens.typography.label.copyWith(
              color: footerTextColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            );
            var textWidth = 0.0;
            if (metaLabel.isNotEmpty) {
              final painter = TextPainter(
                text: TextSpan(text: metaLabel, style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
              )..layout();
              textWidth = painter.width;
              painter.dispose();
            }
            final availableWidth = bounds.maxWidth - 14;
            final stacked =
                metaLabel.isNotEmpty &&
                controls.isNotEmpty &&
                (enlarged ||
                    textWidth + 8 + controls.length * 48 > availableWidth);

            final metaWidget = Text(
              metaLabel,
              maxLines: stacked ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            );

            return Padding(
              padding: const EdgeInsetsDirectional.only(start: 12, end: 2),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: stacked
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: WingSpacing.sm),
                            child: metaWidget,
                          ),
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: controls,
                            ),
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: metaLabel.isEmpty
                                ? const SizedBox.shrink()
                                : metaWidget,
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: controls,
                          ),
                        ],
                      ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Quiet breathing dot indicating active remote polling or push wait.
/// Freezes solidly under [MediaQuery.disableAnimationsOf].
class _LivePulseDot extends StatefulWidget {
  const _LivePulseDot({required this.color});

  final Color color;

  @override
  State<_LivePulseDot> createState() => _LivePulseDotState();
}

class _LivePulseDotState extends State<_LivePulseDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disable = MediaQuery.disableAnimationsOf(context);
    if (disable) {
      _controller?.dispose();
      _controller = null;
    } else {
      _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      )..repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      );
    }
    return AnimatedBuilder(
      animation: controller,
      builder: (_, _) => Opacity(
        opacity: 0.35 + (controller.value * 0.65),
        child: Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
        ),
      ),
    );
  }
}
