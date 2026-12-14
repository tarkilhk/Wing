import 'package:flutter/material.dart';

import '../../models/profile_plugins.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';

/// Option A force-install / caution-override glyph: a download arrow into a
/// tray paired with a compact `!` caution badge at bottom-right.
class PluginCautionDownloadIcon extends StatelessWidget {
  const PluginCautionDownloadIcon({
    super.key,
    required this.cutoutColor,
    this.size = 24,
  });

  final Color cutoutColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color =
        IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _CautionDownloadPainter(
          color: color,
          cutoutColor: cutoutColor,
        ),
      ),
    );
  }
}

class _CautionDownloadPainter extends CustomPainter {
  const _CautionDownloadPainter({
    required this.color,
    required this.cutoutColor,
  });

  final Color color;
  final Color cutoutColor;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;
    canvas.save();
    canvas.scale(sx, sy);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Vertical download shaft + arrowhead.
    canvas.drawLine(const Offset(11.5, 3), const Offset(11.5, 13.5), stroke);
    final arrow = Path()
      ..moveTo(7.2, 9.4)
      ..lineTo(11.5, 13.8)
      ..lineTo(15.8, 9.4);
    canvas.drawPath(arrow, stroke);

    // Open left tray base so bottom-right corner cleanly hosts the caution badge.
    final tray = Path()
      ..moveTo(4, 16.5)
      ..lineTo(4, 18.8)
      ..quadraticBezierTo(4, 20.5, 5.7, 20.5)
      ..lineTo(13.2, 20.5);
    canvas.drawPath(tray, stroke);

    // Solid caution circle badge + inverted `!` mark.
    final badgeFill = Paint()..color = color;
    canvas.drawCircle(const Offset(18.5, 17.5), 4.3, badgeFill);

    final bangStroke = Paint()
      ..color = cutoutColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      const Offset(18.5, 15.4),
      const Offset(18.5, 17.7),
      bangStroke,
    );
    canvas.drawCircle(
      const Offset(18.5, 19.6),
      0.95,
      Paint()..color = cutoutColor,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(_CautionDownloadPainter oldDelegate) =>
      color != oldDelegate.color || cutoutColor != oldDelegate.cutoutColor;
}

/// Presents security-scan findings when Hermes blocks a plugin install or
/// update. Returns `true` only when [canForceScan] is true (`caution` verdict)
/// and the user explicitly confirms overriding the scan.
Future<bool> showPluginScanBlockedDialog(
  BuildContext context, {
  required String pluginName,
  required String? scanVerdict,
  required List<PluginScanFinding> scanFindings,
  required bool canForceScan,
  required bool isInstall,
  String? fallbackDetail,
}) async {
  final verdict = scanVerdict ?? 'blocked';
  final blockedTitle = isInstall
      ? 'Security scan blocked install'
      : 'Security scan blocked update';
  final bodyText = isInstall
      ? (canForceScan
            ? 'The security scan returned "$verdict" for $pluginName. Nothing was installed. Review the findings before deciding whether to install this plugin.'
            : 'The security scan returned "$verdict" for $pluginName and blocked this install. It cannot be forced.')
      : (canForceScan
            ? 'The security scan returned "$verdict" for $pluginName. Nothing was changed. Review the findings before deciding whether to apply this update.'
            : 'The security scan returned "$verdict" for $pluginName and blocked this update. It cannot be forced.');
  final trimmedFallback = fallbackDetail?.trim();

  final severityOrder = <String>['critical', 'high', 'medium', 'low'];
  final severityCounts = <String, int>{};
  for (final finding in scanFindings) {
    final key = finding.severity.toLowerCase();
    severityCounts[key] = (severityCounts[key] ?? 0) + 1;
  }
  final presentSeverities = [
    for (final sev in severityOrder)
      if ((severityCounts[sev] ?? 0) > 0) sev,
  ];

  return await showDialog<bool>(
        context: context,
        builder: (context) {
          String? selectedSeverity;
          return StatefulBuilder(
            builder: (context, setDialogState) {
              final tokens = WingTokens.of(context);
              final visibleFindings = selectedSeverity == null
                  ? scanFindings
                  : [
                      for (final finding in scanFindings)
                        if (finding.severity.toLowerCase() == selectedSeverity)
                          finding,
                    ];

              return StudioDialog(
                title: Text(
                  canForceScan ? 'Security scan caution' : blockedTitle,
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(bodyText),
                    if (scanFindings.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.md),
                      if (presentSeverities.length > 1) ...[
                        Wrap(
                          spacing: WingSpacing.xs,
                          runSpacing: WingSpacing.xs,
                          children: [
                            StudioButtonPress(
                              child: ChoiceChip(
                                showCheckmark: false,
                                label: Text('All (${scanFindings.length})'),
                                selected: selectedSeverity == null,
                                onSelected: (_) => setDialogState(
                                  () => selectedSeverity = null,
                                ),
                              ),
                            ),
                            for (final sev in presentSeverities)
                              StudioButtonPress(
                                child: ChoiceChip(
                                  showCheckmark: false,
                                  label: Text(
                                    '${sev[0].toUpperCase()}${sev.substring(1)} (${severityCounts[sev]})',
                                  ),
                                  selected: selectedSeverity == sev,
                                  onSelected: (_) => setDialogState(
                                    () => selectedSeverity = sev,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: WingSpacing.sm),
                      ] else if (scanFindings.length > 1) ...[
                        Text(
                          '${scanFindings.length} findings',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: tokens.muted),
                        ),
                        const SizedBox(height: WingSpacing.xs),
                      ],
                      for (final finding in visibleFindings)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: WingSpacing.sm,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: WingSpacing.xs,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _SeverityBadge(severity: finding.severity),
                                  Text(
                                    [
                                      finding.category,
                                      if (finding.file.isNotEmpty)
                                        finding.line > 0
                                            ? '(${finding.file}:${finding.line})'
                                            : '(${finding.file})',
                                    ].join(' '),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelMedium,
                                  ),
                                ],
                              ),
                              if (finding.description.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(finding.description),
                              ],
                            ],
                          ),
                        ),
                    ] else if (trimmedFallback != null &&
                        trimmedFallback.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.md),
                      viewportSelection(
                        SelectableText(
                          trimmedFallback,
                          style: Theme.of(context).textTheme.bodySmall,
                          selectionWidthStyle: .tight,
                        ),
                      ),
                    ],
                  ],
                ),
                actions: [
                  if (canForceScan)
                    StudioFormActions(
                      onCancel: () => Navigator.pop(context, false),
                      onConfirm: () => Navigator.pop(context, true),
                      cancelLabel: isInstall
                          ? 'Cancel install'
                          : 'Keep current version',
                      confirmLabel: isInstall
                          ? 'Install anyway'
                          : 'Apply update anyway',
                      caution: true,
                      confirmIconWidget: PluginCautionDownloadIcon(
                        cutoutColor: tokens.warning,
                      ),
                    )
                  else
                    StudioButtonPress(
                      child: IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context, false),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ) ??
      false;
}

class _SeverityBadge extends StatelessWidget {
  const _SeverityBadge({required this.severity});

  final String severity;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final normalized = severity.toLowerCase();
    final (Color bg, Color fg) = switch (normalized) {
      'critical' || 'high' => (tokens.dangerSurface, tokens.danger),
      'medium' => (tokens.warningSurface, tokens.warning),
      _ => (tokens.surface, tokens.muted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
        border: normalized == 'low' ? Border.all(color: tokens.border) : null,
      ),
      child: Text(
        severity.toUpperCase(),
        style: tokens.typography.label.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        ),
      ),
    );
  }
}
