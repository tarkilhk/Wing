import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../models/profile_plugins.dart';
import '../../services/profile_plugins_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_plugin_skills_page.dart';
import 'admin_widgets.dart';

/// Runs the interactive single-plugin update workflow, prompting at most once
/// for widened capability consent and at most once for a caution security scan
/// while preserving previously accepted flags across chained prompts.
Future<PluginSingleUpdateOutcome?> runInteractivePluginUpdate({
  required BuildContext context,
  required ProfilePluginsSession session,
  required ProfilePlugin plugin,
}) async {
  var acceptCapabilities = false;
  var force = false;
  var current = plugin;

  while (true) {
    final outcome = await session.updatePlugin(
      current,
      acceptCapabilities: acceptCapabilities,
      force: force,
    );
    if (!context.mounted || outcome == null) return outcome;

    switch (outcome.kind) {
      case PluginSingleUpdateKind.updated:
        ScaffoldMessenger.of(context).clearSnackBars();
        adminMessage(context, 'Updated ${outcome.name}.');
        return outcome;
      case PluginSingleUpdateKind.unchanged:
        ScaffoldMessenger.of(context).clearSnackBars();
        adminMessage(context, '${outcome.name} is already up to date.');
        return outcome;
      case PluginSingleUpdateKind.consentRequired:
        if (acceptCapabilities) return outcome;
        final approved = await _showPluginCapabilityConsentDialog(
          context,
          outcome,
        );
        if (!context.mounted || !approved) return outcome;
        acceptCapabilities = true;
        current = session.state.pluginByKey(current.key) ?? current;
      case PluginSingleUpdateKind.scanBlocked:
        if (force) return outcome;
        final forceApproved = await showPluginScanBlockedDialog(
          context,
          pluginName: outcome.name,
          scanVerdict: outcome.scanVerdict,
          scanFindings: outcome.scanFindings,
          canForceScan: outcome.canForceScan,
          isInstall: false,
          fallbackDetail: outcome.error,
        );
        if (!context.mounted || !forceApproved) return outcome;
        force = true;
        current = session.state.pluginByKey(current.key) ?? current;
    }
  }
}

Future<bool> _showPluginCapabilityConsentDialog(
  BuildContext context,
  PluginSingleUpdateOutcome outcome,
) async {
  final lines = outcome.deltaLines.isNotEmpty
      ? outcome.deltaLines
      : [
          for (final entry in outcome.delta.entries)
            '${entry.key}: ${entry.value.join(', ')}',
        ];
  return await showDialog<bool>(
        context: context,
        builder: (context) => StudioDialog(
          title: const Text('Review new capabilities'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Updating ${outcome.name} widens its declared capabilities. Nothing has changed yet.',
              ),
              if (outcome.sha != null) ...[
                const SizedBox(height: WingSpacing.sm),
                Text(
                  'Target commit: ${outcome.sha}',
                  style: WingTokens.of(context).typography.mono,
                ),
              ],
              if (lines.isNotEmpty) ...[
                const SizedBox(height: WingSpacing.md),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: WingSpacing.xs),
                    child: Text('• $line'),
                  ),
              ],
            ],
          ),
          actions: [
            StudioFormActions(
              onCancel: () => Navigator.pop(context, false),
              onConfirm: () => Navigator.pop(context, true),
              cancelLabel: 'Cancel update',
              confirmLabel: 'Accept capabilities and update',
              confirmIcon: Icons.check,
            ),
          ],
        ),
      ) ??
      false;
}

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
    final color = IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _CautionDownloadPainter(color: color, cutoutColor: cutoutColor),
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
    canvas.drawLine(const Offset(18.5, 15.4), const Offset(18.5, 17.7), bangStroke);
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
                                onSelected: (_) =>
                                    setDialogState(() => selectedSeverity = null),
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
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                        const SizedBox(height: WingSpacing.xs),
                      ],
                      for (final finding in visibleFindings)
                        Padding(
                          padding: const EdgeInsets.only(bottom: WingSpacing.sm),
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
                                    style: Theme.of(context).textTheme.labelMedium,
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
        border: normalized == 'low'
            ? Border.all(color: tokens.border)
            : null,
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

/// Prompts the user to review and explicitly approve handing off a concrete
/// terminal-only `hermes plugins ...` command to Hermes chat.
Future<bool> confirmAndRunPluginTerminalAction({
  required BuildContext context,
  required PluginTerminalAction action,
  required String profileName,
  required ValueChanged<PluginTerminalAction> onApprove,
}) async {
  final approved =
      await showDialog<bool>(
        context: context,
        builder: (context) => StudioDialog(
          title: const Text('Approve Hermes plugin command?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Stock Hermes requires terminal review for ${action.pluginName}. '
                'If you approve, Wing will ask Hermes in "$profileName" to run this command:',
              ),
              const SizedBox(height: WingSpacing.sm),
              Container(
                padding: const EdgeInsets.all(WingSpacing.sm),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: WingRadius.control,
                ),
                child: viewportSelection(
                  SelectableText(
                    action.command,
                    style: WingTokens.of(context).typography.mono,
                    selectionWidthStyle: .tight,
                  ),
                ),
              ),
              const SizedBox(height: WingSpacing.sm),
              Text(
                action.reason,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            StudioFormActions(
              onCancel: () => Navigator.pop(context, false),
              onConfirm: () => Navigator.pop(context, true),
              cancelLabel: 'Cancel',
              confirmLabel: 'Approve and run with Hermes',
              confirmIcon: Icons.check,
            ),
          ],
        ),
      ) ??
      false;
  if (approved) {
    onApprove(action);
  }
  return approved;
}

/// Detail, schema-backed settings, activation receipt, and individual
/// update/remove workflows for one installed agent plugin.
class AdminPluginDetailPage extends StatefulWidget {
  const AdminPluginDetailPage({
    super.key,
    required this.session,
    required this.pluginKey,
    this.onOpenWingCompanion,
    this.onRunTerminalAction,
  });

  final ProfilePluginsSession session;
  final String pluginKey;
  final VoidCallback? onOpenWingCompanion;
  final ValueChanged<PluginTerminalAction>? onRunTerminalAction;

  @override
  State<AdminPluginDetailPage> createState() => _AdminPluginDetailPageState();
}

class _AdminPluginDetailPageState extends State<AdminPluginDetailPage> {
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, Object?> _draftValues = {};
  final Map<String, String> _fieldErrors = {};
  String _schemaSignature = '';
  bool _dirty = false;
  (int enabled, int total)? _bundledSkillCounts;

  ProfilePlugin? get _plugin => widget.session.state.pluginByKey(widget.pluginKey);

  @override
  void initState() {
    super.initState();
    _syncDraftFromPlugin(_plugin, force: true);
    widget.session.addListener(_onSessionChanged);
    _loadDetailMetadata();
  }

  void _loadDetailMetadata() {
    final plugin = _plugin;
    if (plugin == null) return;
    if (plugin.isUserInstall) {
      unawaited(widget.session.loadPluginOrigin(plugin));
    }
    final activation = widget.session.state.activationFor(widget.pluginKey);
    if (plugin.portable || (activation?.liveSkills.isNotEmpty ?? false)) {
      unawaited(widget.session.loadDisabledSkills());
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionChanged);
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final plugin = _plugin;
    if (plugin != null && !_dirty) {
      _syncDraftFromPlugin(plugin, force: false);
    }
  }

  String _computeSignature(ProfilePlugin plugin) => jsonEncode([
    for (final field in plugin.settingsSchema)
      if (!field.isSecret) [field.key, field.type.wireName, field.value, field.defaultValue],
  ]);

  String _textForField(PluginSettingField field, Object? value) {
    if (value == null) return '';
    if (field.type == PluginSettingFieldType.json) {
      return value is String ? value : const JsonEncoder.withIndent('  ').convert(value);
    }
    return '$value';
  }

  void _syncDraftFromPlugin(ProfilePlugin? plugin, {required bool force}) {
    if (plugin == null) return;
    final sig = _computeSignature(plugin);
    if (!force && sig == _schemaSignature) return;
    _schemaSignature = sig;
    _dirty = false;
    _fieldErrors.clear();
    _draftValues.clear();

    final keepKeys = <String>{};
    for (final field in plugin.settingsSchema) {
      if (field.isSecret) continue;
      final initial = field.value ?? field.defaultValue;
      _draftValues[field.key] = initial;
      if (field.type == PluginSettingFieldType.string ||
          field.type == PluginSettingFieldType.number ||
          field.type == PluginSettingFieldType.json) {
        keepKeys.add(field.key);
        final text = _textForField(field, initial);
        final existing = _controllers[field.key];
        if (existing == null) {
          _controllers[field.key] = TextEditingController(text: text);
        } else if (existing.text != text) {
          existing.text = text;
        }
      }
    }
    final obsolete = _controllers.keys
        .where((key) => !keepKeys.contains(key))
        .toList();
    for (final key in obsolete) {
      _controllers.remove(key)?.dispose();
    }
  }

  bool _recomputeDirty(ProfilePlugin plugin) {
    for (final field in plugin.settingsSchema) {
      if (field.isSecret) continue;
      final baseline = field.value ?? field.defaultValue;
      switch (field.type) {
        case PluginSettingFieldType.string:
        case PluginSettingFieldType.number:
        case PluginSettingFieldType.json:
          final currentText = _controllers[field.key]?.text ?? '';
          if (currentText != _textForField(field, baseline)) return true;
        case PluginSettingFieldType.boolean:
          final currentBool = _draftValues[field.key] == true;
          if (currentBool != (baseline == true)) return true;
        case PluginSettingFieldType.enumValue:
          if (_draftValues[field.key] != baseline) return true;
        case PluginSettingFieldType.secret:
          break;
      }
    }
    return false;
  }

  void _discardDraft(ProfilePlugin plugin) {
    setState(() {
      _syncDraftFromPlugin(plugin, force: true);
    });
  }

  Future<void> _saveSettings(ProfilePlugin plugin) async {
    final errors = <String, String>{};
    final payload = <String, Object?>{};

    for (final field in plugin.settingsSchema) {
      if (field.isSecret) continue;
      switch (field.type) {
        case PluginSettingFieldType.string:
          final text = _controllers[field.key]?.text ?? '';
          if (field.required && text.trim().isEmpty) {
            errors[field.key] = 'Required field.';
          } else {
            payload[field.key] = text;
          }
        case PluginSettingFieldType.number:
          final raw = (_controllers[field.key]?.text ?? '').trim();
          if (raw.isEmpty) {
            if (field.required) {
              errors[field.key] = 'Required number.';
            } else {
              payload[field.key] = null;
            }
          } else {
            final parsedInt = int.tryParse(raw);
            final parsedNum = parsedInt ?? double.tryParse(raw);
            if (parsedNum == null || (parsedNum is double && !parsedNum.isFinite)) {
              errors[field.key] = 'Enter a valid number.';
            } else {
              payload[field.key] = parsedNum;
            }
          }
        case PluginSettingFieldType.boolean:
          payload[field.key] = _draftValues[field.key] == true;
        case PluginSettingFieldType.enumValue:
          final selected = _draftValues[field.key];
          if (field.required && (selected == null || '$selected'.isEmpty)) {
            errors[field.key] = 'Select a value.';
          } else {
            payload[field.key] = selected;
          }
        case PluginSettingFieldType.json:
          final raw = (_controllers[field.key]?.text ?? '').trim();
          if (raw.isEmpty) {
            if (field.required) {
              errors[field.key] = 'Required JSON value.';
            } else {
              payload[field.key] = null;
            }
          } else {
            try {
              payload[field.key] = jsonDecode(raw);
            } on FormatException {
              errors[field.key] = 'Enter valid JSON.';
            }
          }
        case PluginSettingFieldType.secret:
          break;
      }
    }

    if (errors.isNotEmpty) {
      setState(() {
        _fieldErrors
          ..clear()
          ..addAll(errors);
      });
      return;
    }

    setState(() => _fieldErrors.clear());
    final saved = await widget.session.saveSettings(plugin, payload);
    if (!mounted) return;
    if (saved) {
      setState(() {
        _syncDraftFromPlugin(_plugin, force: true);
      });
      ScaffoldMessenger.of(context).clearSnackBars();
      adminMessage(context, 'Plugin settings saved.');
    }
  }

  Future<void> _togglePlugin(ProfilePlugin plugin, bool enabled) async {
    await widget.session.toggle(plugin, enabled);
    if (!mounted) return;
    final state = widget.session.state;
    if (state.error == null && state.acknowledgement?.restartRequired == true) {
      adminMessage(
        context,
        'Plugin change saved. Restart Hermes to apply it to running handlers.',
      );
    }
  }

  Future<void> _updatePlugin(ProfilePlugin plugin) =>
      runInteractivePluginUpdate(
        context: context,
        session: widget.session,
        plugin: plugin,
      );

  Future<void> _removePlugin(ProfilePlugin plugin) async {
    final outcome = await adminConfirmAction<PluginRemoveOutcome>(
      context,
      'Remove ${plugin.name}?',
      'Uninstall this user plugin from ${widget.session.profileName}. Bundled plugins cannot be removed.',
      action: 'Remove plugin',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing ${plugin.name}',
      onConfirm: () async {
        final result = await widget.session.removePlugin(plugin);
        if (result == null) {
          return AdminActionResult.failed(
            widget.session.state.error ?? 'Could not remove ${plugin.name}.',
          );
        }
        return AdminActionResult.completed(result);
      },
    );
    if (!mounted || outcome == null) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    adminMessage(
      context,
      outcome.clearedMemoryProvider
          ? 'Removed ${outcome.name}. Active memory provider was cleared because this plugin provided it.'
          : 'Removed ${outcome.name}.',
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final state = widget.session.state;
      final plugin = state.pluginByKey(widget.pluginKey);
      final activation = state.activationFor(widget.pluginKey);
      final editableFields =
          plugin?.settingsSchema.where((f) => !f.isSecret).toList() ?? const [];

      return AdminPage(
        title: plugin?.name ?? widget.pluginKey,
        scope: widget.session.scopeLabel,
        actions: [
          if (plugin != null && plugin.isUserInstall) ...[
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Update plugin',
                onPressed: state.canToggle ? () => _updatePlugin(plugin) : null,
                icon: const Icon(Icons.system_update_alt),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Remove plugin',
                onPressed: state.canToggle ? () => _removePlugin(plugin) : null,
                icon: const Icon(Icons.delete_outline),
              ),
            ),
          ],
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Refresh plugin',
              onPressed: state.canRefresh ? widget.session.refresh : null,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ],
        child: StudioPageLoading(
          active: state.busy,
          label: switch (state.phase) {
            ProfilePluginsPhase.updating => 'Updating plugin',
            ProfilePluginsPhase.saving => 'Saving plugin changes',
            ProfilePluginsPhase.removing => 'Removing plugin',
            _ => 'Refreshing plugin',
          },
          child: plugin == null
              ? ListView(
                  padding: const EdgeInsets.all(WingSpacing.lg),
                  children: [
                    if (state.error != null) AdminNotice.error(state.error!),
                    const AdminNotice(
                      'This plugin is no longer installed in this profile.',
                    ),
                  ],
                )
              : ListView(
                  padding: const EdgeInsets.all(WingSpacing.lg),
                  children: [
                    if (state.error != null) AdminNotice.error(state.error!),
                    if (activation != null) ...[
                      _ActivationReceiptBanner(
                        receipt: activation,
                        isSkillDisabled: state.isSkillDisabled,
                      ),
                      const SizedBox(height: WingSpacing.md),
                    ],
                    if (plugin.isWingCompanion &&
                        widget.onOpenWingCompanion != null) ...[
                      AdminGroup(
                        children: [
                          AdminRow(
                            title: 'Wing Companion',
                            subtitle:
                                'Manage Wing plugin releases and interactive cards across all profiles',
                            icon: Icons.auto_awesome_outlined,
                            onTap: widget.onOpenWingCompanion,
                          ),
                        ],
                      ),
                      const SizedBox(height: WingSpacing.md),
                    ],
                    if (plugin.isUserInstall &&
                        !plugin.isWingCompanion &&
                        (plugin.updateAvailable == true ||
                            state.maintenanceResultFor(plugin)?.status ==
                                PluginUpdateStatus.needsReview ||
                            state.maintenanceResultFor(plugin)?.status ==
                                PluginUpdateStatus.failed ||
                            (widget.onRunTerminalAction != null &&
                                PluginTerminalAction.tryAdoptSkipped(
                                      pluginKey: plugin.key,
                                      pluginName: plugin.name,
                                      reason: state
                                          .maintenanceSkipFor(plugin)
                                          ?.reason,
                                    ) !=
                                    null))) ...[
                      Builder(
                        builder: (context) {
                          final maintenance = state.maintenanceResultFor(
                            plugin,
                          );
                          final skipped = state.maintenanceSkipFor(plugin);
                          final showUpdateRow =
                              plugin.updateAvailable == true ||
                              maintenance?.status ==
                                  PluginUpdateStatus.needsReview ||
                              maintenance?.status == PluginUpdateStatus.failed;
                          final terminalAction =
                              widget.onRunTerminalAction == null
                              ? null
                              : PluginTerminalAction.tryExtract(
                                  pluginName: plugin.name,
                                  message:
                                      state.error ?? maintenance?.detail,
                                ) ??
                                PluginTerminalAction.tryAdoptSkipped(
                                  pluginKey: plugin.key,
                                  pluginName: plugin.name,
                                  reason: skipped?.reason,
                                );
                          final target =
                              plugin.catalogVersion ??
                              plugin.updateTarget ??
                              plugin.catalogSha;
                          final isReview =
                              maintenance?.status ==
                              PluginUpdateStatus.needsReview;
                          final isFailed =
                              maintenance?.status == PluginUpdateStatus.failed;
                          final title = isReview
                              ? 'Update needs review'
                              : isFailed
                              ? 'Last update failed'
                              : target == null || target.isEmpty
                              ? 'Update available'
                              : 'Update available ($target)';
                          final subtitle =
                              maintenance != null &&
                                  maintenance.detail.isNotEmpty
                              ? maintenance.detail
                              : 'Tap to review and apply this plugin update';
                          return AdminGroup(
                            children: [
                              if (showUpdateRow)
                                AdminRow(
                                  key: const ValueKey(
                                    'plugin-detail-update-row',
                                  ),
                                  title: title,
                                  subtitle: subtitle,
                                  icon: Icons.system_update_alt,
                                  onTap: state.canToggle
                                      ? () => _updatePlugin(plugin)
                                      : null,
                                ),
                              if (terminalAction != null)
                                AdminRow(
                                  key: const ValueKey(
                                    'plugin-detail-terminal-action',
                                  ),
                                  title: 'Approve & run in Hermes',
                                  subtitle: terminalAction.command,
                                  icon: Icons.terminal,
                                  onTap: state.busy
                                      ? null
                                      : () => confirmAndRunPluginTerminalAction(
                                          context: context,
                                          action: terminalAction,
                                          profileName:
                                              widget.session.profileName,
                                          onApprove:
                                              widget.onRunTerminalAction!,
                                        ),
                                ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: WingSpacing.md),
                    ],
                    AdminGroup(
                      children: [
                        CompactSwitchListTile(
                          title: const Text('Enabled'),
                          subtitle: Text(
                            'Status: ${plugin.status.label}',
                          ),
                          value: plugin.enabled,
                          onChanged: state.canToggle
                              ? (value) => _togglePlugin(plugin, value)
                              : null,
                        ),
                      ],
                    ),
                    if (plugin.portable ||
                        (activation?.liveSkills.isNotEmpty ?? false)) ...[
                      const SizedBox(height: WingSpacing.md),
                      AdminGroup(
                        children: [
                          AdminRow(
                            key: const ValueKey('plugin-detail-skills-row'),
                            title: 'Included skills',
                            subtitle: _bundledSkillCounts != null
                                ? '${_bundledSkillCounts!.$1} of ${_bundledSkillCounts!.$2} enabled · Tap to choose active skills'
                                : (activation?.liveSkills.isNotEmpty ?? false)
                                ? '${activation!.liveSkills.length} bundled ${activation.liveSkills.length == 1 ? 'skill' : 'skills'} · Choose active skills'
                                : 'Choose which bundled skills stay enabled',
                            icon: Icons.auto_stories_outlined,
                            onTap: () async {
                              ScaffoldMessenger.of(context).clearSnackBars();
                              final counts = await adminPush<(int, int)>(
                                context,
                                (_) => AdminPluginSkillsPage(
                                  session: widget.session,
                                  plugin: plugin,
                                  activation: activation,
                                ),
                              );
                              if (mounted && counts != null) {
                                setState(() => _bundledSkillCounts = counts);
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: WingSpacing.md),
                    _ProvenanceSection(
                      plugin: plugin,
                      originUrl: state.originFor(plugin),
                    ),
                    if (plugin.servers.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.lg),
                      Text(
                        'MCP servers',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: WingSpacing.sm),
                      AdminGroup(
                        children: [
                          for (final server in plugin.servers)
                            ListTile(
                              title: Text(server.name),
                              subtitle: Text(
                                [
                                  server.stateLabel,
                                  if (server.sentence.isNotEmpty)
                                    server.sentence,
                                ].join('\n'),
                              ),
                              leading: Icon(
                                server.connected
                                    ? Icons.check_circle_outline
                                    : Icons.info_outline,
                                color: server.connected
                                    ? WingTokens.of(context).success
                                    : WingTokens.of(context).muted,
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (plugin.tools.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.lg),
                      Text(
                        'Registered tools (${plugin.tools.length})',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: WingSpacing.sm),
                      Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: WingSpacing.xs,
                        children: [
                          for (final tool in plugin.tools)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: WingSpacing.sm,
                                vertical: WingSpacing.xs,
                              ),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                borderRadius: WingRadius.control,
                              ),
                              child: Text(
                                tool,
                                style: WingTokens.of(context).typography.mono,
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (plugin.settingsSchema.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.lg),
                      Text(
                        'Settings',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: WingSpacing.sm),
                      Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(WingSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < plugin.settingsSchema.length; i++) ...[
                                if (i > 0)
                                  const SizedBox(height: WingSpacing.md),
                                _buildSettingField(
                                  context,
                                  plugin,
                                  plugin.settingsSchema[i],
                                  enabled: state.canToggle,
                                ),
                              ],
                              if (editableFields.isNotEmpty) ...[
                                const SizedBox(height: WingSpacing.lg),
                                StudioFormActions(
                                  onCancel: _dirty && !state.busy
                                      ? () => _discardDraft(plugin)
                                      : null,
                                  onConfirm: _dirty && state.canToggle
                                      ? () => _saveSettings(plugin)
                                      : null,
                                  cancelLabel: 'Discard changes',
                                  confirmLabel: 'Save settings',
                                  busy: state.phase == ProfilePluginsPhase.saving,
                                  progressLabel: 'Saving plugin settings',
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      );
    },
  );

  Widget _buildSettingField(
    BuildContext context,
    ProfilePlugin plugin,
    PluginSettingField field, {
    required bool enabled,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final error = _fieldErrors[field.key];

    switch (field.type) {
      case PluginSettingFieldType.secret:
        final isSet = field.hasValue == true;
        final statusColor = isSet ? tokens.success : tokens.muted;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: WingSpacing.sm,
              runSpacing: WingSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  field.label,
                  style: theme.textTheme.bodyLarge,
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WingSpacing.sm,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: WingRadius.control,
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    isSet ? 'Set in .env' : 'Not set',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (field.env != null && field.env!.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.xs),
              Text(
                'Environment variable: ${field.env}',
                style: tokens.typography.mono.copyWith(color: tokens.muted),
              ),
            ],
            if (field.description.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.xs),
              Text(field.description, style: theme.textTheme.bodySmall),
            ],
          ],
        );

      case PluginSettingFieldType.boolean:
        return CompactSwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(field.label),
          subtitle: field.description.isNotEmpty
              ? Text(field.description)
              : null,
          value: _draftValues[field.key] == true,
          onChanged: enabled
              ? (value) {
                  setState(() {
                    _draftValues[field.key] = value;
                    _dirty = _recomputeDirty(plugin);
                  });
                }
              : null,
        );

      case PluginSettingFieldType.enumValue:
        final current = _draftValues[field.key];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              field.required ? '${field.label} *' : field.label,
              style: theme.textTheme.bodyLarge,
            ),
            if (field.description.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.xs),
              Text(field.description, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: WingSpacing.sm),
            Wrap(
              spacing: WingSpacing.sm,
              runSpacing: WingSpacing.xs,
              children: [
                for (final choice in field.choices)
                  StudioButtonPress(
                    child: ChoiceChip(
                      showCheckmark: false,
                      label: Text(choice),
                      selected: current == choice,
                      onSelected: enabled
                          ? (_) {
                              setState(() {
                                _draftValues[field.key] = choice;
                                _fieldErrors.remove(field.key);
                                _dirty = _recomputeDirty(plugin);
                              });
                            }
                          : null,
                    ),
                  ),
              ],
            ),
            if (error != null) ...[
              const SizedBox(height: WingSpacing.xs),
              Text(
                error,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        );

      case PluginSettingFieldType.string:
      case PluginSettingFieldType.number:
      case PluginSettingFieldType.json:
        final controller = _controllers.putIfAbsent(
          field.key,
          () => TextEditingController(
            text: _textForField(field, _draftValues[field.key]),
          ),
        );
        final isJson = field.type == PluginSettingFieldType.json;
        final isNumber = field.type == PluginSettingFieldType.number;
        return viewportSelection(
          TextField(
            key: ValueKey('plugin-setting-${field.key}'),
            controller: controller,
            enabled: enabled,
            maxLines: isJson ? 4 : 1,
            style: isJson ? tokens.typography.mono : null,
            keyboardType: isNumber
                ? const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  )
                : TextInputType.text,
            decoration: InputDecoration(
              labelText: field.required ? '${field.label} *' : field.label,
              helperText: field.description.isNotEmpty
                  ? field.description
                  : null,
              helperMaxLines: 4,
              errorText: error,
            ),
            onChanged: (_) {
              setState(() {
                _fieldErrors.remove(field.key);
                _dirty = _recomputeDirty(plugin);
              });
            },
            selectionWidthStyle: .tight,
          ),
        );
    }
  }
}

class _ProvenanceSection extends StatelessWidget {
  const _ProvenanceSection({required this.plugin, this.originUrl});

  final ProfilePlugin plugin;
  final String? originUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final trimmedOrigin = originUrl?.trim();
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (plugin.description.isNotEmpty) ...[
              Text(plugin.description),
              const SizedBox(height: WingSpacing.md),
            ],
            _MetaRow(label: 'Source', value: plugin.source),
            if (trimmedOrigin != null && trimmedOrigin.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.xs),
              Text('Installed from', style: theme.textTheme.labelMedium),
              const SizedBox(height: 2),
              viewportSelection(
                SelectableText(
                  trimmedOrigin,
                  key: const ValueKey('plugin-detail-origin-url'),
                  style: tokens.typography.mono.copyWith(color: tokens.muted),
                  selectionWidthStyle: .tight,
                ),
              ),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (plugin.version.isNotEmpty)
              _MetaRow(label: 'Version', value: plugin.version),
            if (plugin.catalogName case final name? when name.isNotEmpty)
              _MetaRow(label: 'Catalog', value: name),
            if (plugin.catalogTier case final tier? when tier.isNotEmpty)
              _MetaRow(label: 'Tier', value: tier),
            if (plugin.installedSha case final sha? when sha.isNotEmpty)
              _MetaRow(label: 'Installed SHA', value: sha, mono: true),
            if (plugin.pinnedSha case final pin? when pin.isNotEmpty)
              _MetaRow(label: 'Pinned SHA', value: pin, mono: true),
            if (plugin.updateAvailable == true)
              _MetaRow(
                label: 'Update available',
                value:
                    plugin.catalogVersion ??
                    plugin.updateTarget ??
                    plugin.catalogSha ??
                    'Newer version available',
              ),
            if (plugin.hasDesktopHalf)
              Padding(
                padding: const EdgeInsets.only(top: WingSpacing.xs),
                child: Text(
                  'Desktop UI half is available for desktop hosts only (not installed on Android).',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (plugin.installDir.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              Text('Install path', style: theme.textTheme.labelMedium),
              const SizedBox(height: 2),
              viewportSelection(
                SelectableText(
                  plugin.installDir,
                  style: tokens.typography.mono.copyWith(color: tokens.muted),
                  selectionWidthStyle: .tight,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.label,
    required this.value,
    this.mono = false,
  });

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: WingSpacing.xs),
      child: Wrap(
        spacing: WingSpacing.sm,
        runSpacing: 2,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          Text(
            value,
            style: mono ? tokens.typography.mono : theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _ActivationReceiptBanner extends StatelessWidget {
  const _ActivationReceiptBanner({
    required this.receipt,
    required this.isSkillDisabled,
  });

  final PluginActivationReceipt receipt;
  final bool Function(String qualifiedName) isSkillDisabled;

  static String _displaySkillName(String qualifiedName) {
    final colon = qualifiedName.indexOf(':');
    return colon >= 0 && colon + 1 < qualifiedName.length
        ? qualifiedName.substring(colon + 1)
        : qualifiedName;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final borderColor = receipt.needsRestart ? tokens.warning : tokens.success;

    final liveLines = <String>[
      if (receipt.gatewayReloaded) 'Gateway reloaded live handlers.',
      for (final entry in receipt.activatedNow.entries)
        '${entry.key.replaceAll('_', ' ')}: ${entry.value.join(', ')}',
      for (final server in receipt.liveMcpServers)
        server.connected
            ? 'MCP ${server.name}: connected (${server.tools.length} ${server.tools.length == 1 ? 'tool' : 'tools'})'
            : 'MCP ${server.name}: ${server.error ?? 'not connected'}',
    ];
    final activeSkills = <PluginLiveSkill>[
      for (final skill in receipt.liveSkills)
        if (!isSkillDisabled(skill.name)) skill,
    ];
    final disabledSkills = <PluginLiveSkill>[
      for (final skill in receipt.liveSkills)
        if (isSkillDisabled(skill.name)) skill,
    ];
    final hasLiveSection =
        liveLines.isNotEmpty || receipt.liveSkills.isNotEmpty;

    final deferredLines = <String>[
      for (final entry in receipt.deferred.entries)
        '${entry.key.replaceAll('_', ' ')}: ${entry.value.join(', ')}',
    ];

    final restartLines = <String>[
      if (receipt.missingDependencies.isNotEmpty)
        'Missing Python dependencies: ${receipt.missingDependencies.join(', ')}',
      if (receipt.missingIn.isNotEmpty)
        'Restart required in: ${receipt.missingIn.join(', ')}',
      if (receipt.restartRequired && receipt.missingIn.isEmpty)
        'Restart Hermes to finish applying this plugin.',
      if (receipt.loadError != null) 'Load error: ${receipt.loadError}',
    ];

    return Card(
      key: const ValueKey('plugin-activation-receipt'),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: borderColor.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasLiveSection) ...[
              Text(
                'Live now',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.success,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: WingSpacing.xs),
              for (final line in liveLines)
                Text('• $line', style: theme.textTheme.bodySmall),
              if (receipt.liveSkills.isNotEmpty) ...[
                if (liveLines.isNotEmpty) const SizedBox(height: WingSpacing.sm),
                Text(
                  disabledSkills.isEmpty
                      ? 'Skills (${activeSkills.length} active)'
                      : 'Skills (${activeSkills.length} of ${receipt.liveSkills.length} active)',
                  key: const ValueKey('plugin-live-skills-summary'),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.muted,
                  ),
                ),
                const SizedBox(height: WingSpacing.xs),
                for (final skill in activeSkills)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.check_circle_outline,
                            size: 15,
                            color: tokens.success,
                          ),
                        ),
                        const SizedBox(width: WingSpacing.xs),
                        Expanded(
                          child: Text(
                            _displaySkillName(skill.name),
                            key: ValueKey(
                              'plugin-live-skill-active-${_displaySkillName(skill.name)}',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                for (final skill in disabledSkills)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.block_outlined,
                            size: 15,
                            color: tokens.muted,
                          ),
                        ),
                        const SizedBox(width: WingSpacing.xs),
                        Expanded(
                          child: Wrap(
                            spacing: WingSpacing.xs,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                _displaySkillName(skill.name),
                                key: ValueKey(
                                  'plugin-live-skill-disabled-${_displaySkillName(skill.name)}',
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.muted,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.surface,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: tokens.border),
                                ),
                                child: Text(
                                  'Disabled',
                                  style: tokens.typography.label.copyWith(
                                    color: tokens.muted,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
            if (deferredLines.isNotEmpty) ...[
              if (hasLiveSection) const SizedBox(height: WingSpacing.sm),
              Text(
                'Next session',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: WingSpacing.xs),
              for (final line in deferredLines)
                Text('• $line', style: theme.textTheme.bodySmall),
            ],
            if (restartLines.isNotEmpty) ...[
              if (liveLines.isNotEmpty || deferredLines.isNotEmpty)
                const SizedBox(height: WingSpacing.sm),
              Text(
                'Needs restart',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.warning,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: WingSpacing.xs),
              for (final line in restartLines)
                Text('• $line', style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
