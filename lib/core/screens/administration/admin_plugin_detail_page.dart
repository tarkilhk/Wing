import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/hermes_profile.dart';
import '../../models/profile_plugins.dart';
import '../../models/wing_plugin.dart';
import '../../services/profile_plugins_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_plugin_skills_page.dart';
import 'admin_widgets.dart';

/// How long a completed plugin update or live-only activation confirmation
/// stays visible before smoothly auto-dismissing.
const Duration pluginUpdateConfirmationDuration = Duration(seconds: 5);

/// Active stages reported by [runInteractivePluginUpdate] so the calling
/// screen can render immediate inline progress through consent/scan prompts.
enum PluginUpdateActivityPhase {
  updating,
  awaitingReview,
  applyingApproved,
}

/// Runs the interactive single-plugin update workflow, prompting at most once
/// for widened capability consent and at most once for a caution security scan
/// while preserving previously accepted flags across chained prompts.
Future<PluginSingleUpdateOutcome?> runInteractivePluginUpdate({
  required BuildContext context,
  required ProfilePluginsSession session,
  required ProfilePlugin plugin,
  ValueChanged<PluginUpdateActivityPhase>? onPhaseChanged,
  bool showCompletionSnackbar = true,
}) async {
  var acceptCapabilities = false;
  var force = false;
  var current = plugin;

  while (true) {
    onPhaseChanged?.call(
      acceptCapabilities || force
          ? PluginUpdateActivityPhase.applyingApproved
          : PluginUpdateActivityPhase.updating,
    );
    final outcome = await session.updatePlugin(
      current,
      acceptCapabilities: acceptCapabilities,
      force: force,
    );
    if (!context.mounted || outcome == null) return outcome;

    switch (outcome.kind) {
      case PluginSingleUpdateKind.updated:
        if (showCompletionSnackbar) {
          ScaffoldMessenger.of(context).clearSnackBars();
          adminMessage(context, 'Updated ${outcome.name}.');
        }
        return outcome;
      case PluginSingleUpdateKind.unchanged:
        if (showCompletionSnackbar) {
          ScaffoldMessenger.of(context).clearSnackBars();
          adminMessage(context, '${outcome.name} is already up to date.');
        }
        return outcome;
      case PluginSingleUpdateKind.consentRequired:
        if (acceptCapabilities) return outcome;
        onPhaseChanged?.call(PluginUpdateActivityPhase.awaitingReview);
        final approved = await _showPluginCapabilityConsentDialog(
          context,
          outcome,
        );
        if (!context.mounted || !approved) return outcome;
        acceptCapabilities = true;
        current = session.state.pluginByKey(current.key) ?? current;
      case PluginSingleUpdateKind.scanBlocked:
        if (force) return outcome;
        onPhaseChanged?.call(PluginUpdateActivityPhase.awaitingReview);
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
    required ProfilePluginsSession this.session,
    required this.pluginKey,
    this.openCardsChat,
    this.onRunPluginCommand,
    this.onRunTerminalAction,
    this.onInstallWing,
  }) : createSession = null;

  /// Creates a route-owned detail page for a newly switched profile, refreshing
  /// and disposing its own [ProfilePluginsSession].
  const AdminPluginDetailPage.forProfile({
    super.key,
    required ProfilePluginsSession Function() this.createSession,
    required this.pluginKey,
    this.openCardsChat,
    this.onRunPluginCommand,
    this.onRunTerminalAction,
    this.onInstallWing,
  }) : session = null;

  final ProfilePluginsSession? session;
  final ProfilePluginsSession Function()? createSession;
  final String pluginKey;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;
  final void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand;
  final ValueChanged<PluginTerminalAction>? onRunTerminalAction;
  final Future<void> Function(
    BuildContext context,
    ProfilePluginsSession session,
  )? onInstallWing;

  @override
  State<AdminPluginDetailPage> createState() => _AdminPluginDetailPageState();
}

class _AdminPluginDetailPageState extends State<AdminPluginDetailPage> {
  late final ProfilePluginsSession _session =
      widget.session ?? widget.createSession!();
  bool get _ownsSession => widget.session == null;
  String? _metadataLoadedKey;
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, Object?> _draftValues = {};
  final Map<String, String> _fieldErrors = {};
  String _schemaSignature = '';
  bool _dirty = false;
  (int enabled, int total)? _bundledSkillCounts;
  _PluginUpdateStatus? _updateStatus;
  String? _channelBanner;
  Timer? _updateDismissTimer;
  Timer? _updateElapsedTimer;
  Timer? _liveReceiptTimer;
  PluginActivationReceipt? _timedLiveReceipt;

  ProfilePlugin? get _plugin => _session.state.pluginByKey(widget.pluginKey);

  ValueChanged<PluginTerminalAction>? get _terminalActionHandler {
    final runCommand = widget.onRunPluginCommand;
    if (runCommand != null) {
      return (action) => runCommand(
        _session.profileScope,
        action.promptForProfile(_session.profileName),
      );
    }
    return widget.onRunTerminalAction;
  }

  bool get _hasInlineUpdateProgress => _updateStatus?.isPending ?? false;

  @override
  void initState() {
    super.initState();
    _syncDraftFromPlugin(_plugin, force: true);
    _session.addListener(_onSessionChanged);
    _syncLiveReceiptAutoDismiss();
    if (_ownsSession) {
      unawaited(_session.refresh());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadDetailMetadata();
    });
  }

  void _loadDetailMetadata({bool forceWingCards = false}) {
    final plugin = _plugin;
    if (plugin == null) return;
    _metadataLoadedKey = plugin.key;
    if (plugin.isUserInstall) {
      unawaited(_session.loadPluginOrigin(plugin));
    }
    if (plugin.isWingCompanion) {
      unawaited(_session.loadWingCards(forceRefresh: forceWingCards));
      unawaited(_session.loadCatalog());
      unawaited(
        _session.loadWingGithubRelease(forceRefresh: forceWingCards),
      );
    }
    final activation = _session.state.activationFor(widget.pluginKey);
    if (plugin.portable || (activation?.liveSkills.isNotEmpty ?? false)) {
      unawaited(_session.loadDisabledSkills());
    }
  }

  @override
  void dispose() {
    _updateDismissTimer?.cancel();
    _updateElapsedTimer?.cancel();
    _liveReceiptTimer?.cancel();
    _session.removeListener(_onSessionChanged);
    if (_ownsSession) {
      _session.dispose();
    }
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final plugin = _plugin;
    if (plugin != null) {
      if (!_dirty) {
        _syncDraftFromPlugin(plugin, force: false);
      }
      if (_metadataLoadedKey != plugin.key) {
        _loadDetailMetadata();
      }
    }
    _syncLiveReceiptAutoDismiss();
  }

  void _syncLiveReceiptAutoDismiss() {
    final activation = _session.state.activationFor(widget.pluginKey);
    final ownedByUpdateBanner =
        _updateStatus != null &&
        (_updateStatus!.isPending || _updateStatus!.absorbsLiveOnlyReceipt);
    if (activation != null &&
        activation.isTransientLiveOnly &&
        !ownedByUpdateBanner) {
      if (!identical(activation, _timedLiveReceipt)) {
        _timedLiveReceipt = activation;
        _liveReceiptTimer?.cancel();
        _liveReceiptTimer = Timer(pluginUpdateConfirmationDuration, () {
          if (!mounted) return;
          _timedLiveReceipt = null;
          _session.clearActivation(widget.pluginKey);
        });
      }
    } else {
      _liveReceiptTimer?.cancel();
      _liveReceiptTimer = null;
      _timedLiveReceipt = null;
    }
  }

  void _startUpdateElapsedTimer() {
    _updateElapsedTimer?.cancel();
    final startedAt = DateTime.now();
    _updateElapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final current = _updateStatus;
      if (current == null || !current.isActivelyRunning) return;
      final elapsed = DateTime.now().difference(startedAt).inSeconds;
      if (elapsed != current.elapsedSeconds) {
        setState(() {
          _updateStatus = current.withElapsedSeconds(elapsed);
        });
      }
    });
  }

  void _clearUpdateBanner({bool clearTransientActivation = false}) {
    _updateDismissTimer?.cancel();
    _updateDismissTimer = null;
    _updateElapsedTimer?.cancel();
    _updateElapsedTimer = null;
    final shouldClearActivation =
        clearTransientActivation &&
        (_session.state
                .activationFor(widget.pluginKey)
                ?.isTransientLiveOnly ??
            false);
    if (_updateStatus != null && mounted) {
      setState(() => _updateStatus = null);
    }
    if (shouldClearActivation) {
      _session.clearActivation(widget.pluginKey);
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
    final saved = await _session.saveSettings(plugin, payload);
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
    _clearUpdateBanner(clearTransientActivation: true);
    await _session.toggle(plugin, enabled);
    if (!mounted) return;
    final state = _session.state;
    if (state.error == null && state.acknowledgement?.restartRequired == true) {
      adminMessage(
        context,
        'Plugin change saved. Restart Hermes to apply it to running handlers.',
      );
    }
  }

  Future<void> _refreshPlugin() async {
    _clearUpdateBanner(clearTransientActivation: true);
    if (_channelBanner != null) {
      setState(() => _channelBanner = null);
    }
    await _session.refresh();
    if (!mounted) return;
    if (_plugin?.isWingCompanion == true) {
      await Future.wait([
        _session.loadWingCards(forceRefresh: true),
        _session.loadWingGithubRelease(forceRefresh: true),
      ]);
    }
  }

  Future<void> _switchWingChannel(
    ProfilePlugin plugin,
    WingPluginChannel target,
  ) async {
    if (!_session.state.canToggle ||
        plugin.wingChannel == target ||
        target == WingPluginChannel.pinned) {
      return;
    }
    final catalogVersion = _session.state.catalog
        .where((entry) => entry.name == 'wing')
        .map((entry) => entry.version)
        .where((v) => v.isNotEmpty)
        .firstOrNull;
    final githubVersion = _session.state.wingGithubVersion;
    final fromLabel = plugin.version.isNotEmpty
        ? '${plugin.wingChannel.label} (v${plugin.version})'
        : plugin.wingChannel.label;
    final toLabel = switch (target) {
      WingPluginChannel.catalog =>
        catalogVersion != null
            ? 'Official Hermes catalog (v$catalogVersion)'
            : 'Official Hermes catalog',
      WingPluginChannel.githubMain =>
        githubVersion != null
            ? 'GitHub main (tarkilhk) (v$githubVersion)'
            : 'GitHub main (tarkilhk)',
      WingPluginChannel.pinned => 'Pinned',
    };
    final removesPinnedCopy =
        target == WingPluginChannel.githubMain &&
        ((plugin.pinnedSha?.isNotEmpty ?? false) ||
            (plugin.catalogName?.isNotEmpty ?? false));
    final detail = switch (target) {
      WingPluginChannel.catalog =>
        'Hermes reinstalls wing from plugin-catalog/wing.yaml '
            '(catalog_name: "wing", force: true). Your conversation.cards '
            'permission, wing_a2ui, and wing_email settings stay intact.',
      WingPluginChannel.githubMain => removesPinnedCopy
          ? 'Hermes removes the pinned copy and reinstalls wing unpinned from '
                'tarkilhk/wing-hermes-plugin so native Update & Auto-update '
                'track GitHub main. Because Hermes clears plugin capability '
                'grants on remove, you may need to re-approve conversation.cards '
                'in chat afterward.'
          : 'Hermes reinstalls wing unpinned from tarkilhk/wing-hermes-plugin '
                '(force: true), and Hermes native Update & Auto-update will '
                'track GitHub main going forward.',
      WingPluginChannel.pinned => '',
    };
    _clearUpdateBanner(clearTransientActivation: true);
    setState(() => _channelBanner = null);
    final outcome = await adminConfirmAction<PluginInstallOutcome>(
      context,
      'Switch Wing update channel?',
      'Switch wing in ${_session.profileName} from $fromLabel to $toLabel.\n\n$detail',
      action: 'Switch to ${target.label}',
      actionIcon: Icons.check,
      destructive: false,
      progressLabel: 'Switching to ${target.label}',
      onConfirm: () async {
        final result = await _session.switchWingChannel(
          target,
          enable: plugin.enabled,
        );
        if (result == null || _session.state.error != null) {
          return AdminActionResult.failed(
            _session.state.error ??
                'Could not switch wing to ${target.label}.',
          );
        }
        return AdminActionResult.completed(result);
      },
    );
    if (!mounted || outcome == null) return;
    if (outcome.isScanBlocked) {
      await showPluginScanBlockedDialog(
        context,
        pluginName: outcome.pluginName,
        scanVerdict: outcome.scanVerdict,
        scanFindings: outcome.scanFindings,
        canForceScan: false,
        isInstall: true,
        fallbackDetail: outcome.error,
      );
      return;
    }
    final updated = _plugin;
    final ver = (updated?.version.isNotEmpty ?? false)
        ? ' (v${updated!.version})'
        : '';
    final needsCardsReapproval =
        target == WingPluginChannel.githubMain &&
        _session.state.wingCards?.granted == false;
    setState(() {
      _channelBanner = switch (target) {
        WingPluginChannel.catalog =>
          'Now tracking Official Hermes catalog$ver. Auto-updates when Hermes bumps plugin-catalog/wing.yaml.',
        WingPluginChannel.githubMain => needsCardsReapproval
            ? 'Now tracking GitHub main$ver. Re-approve conversation.cards under Chat cards below.'
            : 'Now tracking GitHub main$ver. Hermes native Update & Auto-update track tarkilhk/wing-hermes-plugin.',
        WingPluginChannel.pinned => null,
      };
    });
  }

  Future<void> _updatePlugin(ProfilePlugin plugin) async {
    if (plugin.isWingCompanion &&
        plugin.wingChannel == WingPluginChannel.pinned) {
      await _switchWingChannel(plugin, WingPluginChannel.githubMain);
      return;
    }
    if (!_session.state.canToggle || _hasInlineUpdateProgress) return;
    _updateDismissTimer?.cancel();
    _updateDismissTimer = null;
    _liveReceiptTimer?.cancel();
    _liveReceiptTimer = null;
    _timedLiveReceipt = null;
    _session.clearActivation(widget.pluginKey);
    setState(() {
      _updateStatus = _PluginUpdateStatus.active(
        phase: PluginUpdateActivityPhase.updating,
        pluginName: plugin.name,
      );
    });
    _startUpdateElapsedTimer();

    final outcome = await runInteractivePluginUpdate(
      context: context,
      session: _session,
      plugin: plugin,
      showCompletionSnackbar: false,
      onPhaseChanged: (phase) {
        if (!mounted) return;
        if (phase == PluginUpdateActivityPhase.awaitingReview) {
          _updateElapsedTimer?.cancel();
          _updateElapsedTimer = null;
        } else {
          _startUpdateElapsedTimer();
        }
        setState(() {
          _updateStatus = _PluginUpdateStatus.active(
            phase: phase,
            pluginName: plugin.name,
          );
        });
      },
    );

    if (!mounted) return;
    _updateElapsedTimer?.cancel();
    _updateElapsedTimer = null;

    final failed = _session.state.error != null;
    if (outcome == null ||
        failed ||
        (outcome.kind != PluginSingleUpdateKind.updated &&
            outcome.kind != PluginSingleUpdateKind.unchanged)) {
      setState(() => _updateStatus = null);
      return;
    }

    final refreshed = _plugin;
    setState(() {
      _updateStatus = _PluginUpdateStatus.succeeded(
        pluginName: outcome.name,
        outcome: outcome,
        resolvedVersion: refreshed?.version ?? plugin.version,
      );
    });
    _updateDismissTimer?.cancel();
    _updateDismissTimer = Timer(
      pluginUpdateConfirmationDuration,
      () => _clearUpdateBanner(clearTransientActivation: true),
    );
  }

  Future<void> _removePlugin(ProfilePlugin plugin) async {
    _clearUpdateBanner(clearTransientActivation: true);
    final outcome = await adminConfirmAction<PluginRemoveOutcome>(
      context,
      'Remove ${plugin.name}?',
      'Uninstall this user plugin from ${_session.profileName}. Bundled plugins cannot be removed.',
      action: 'Remove plugin',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing ${plugin.name}',
      onConfirm: () async {
        final result = await _session.removePlugin(plugin);
        if (result == null) {
          return AdminActionResult.failed(
            _session.state.error ?? 'Could not remove ${plugin.name}.',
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

  String _installedVersionSummary(ProfilePlugin plugin) {
    final parts = <String>[];
    if (plugin.version.isNotEmpty) {
      parts.add('Installed v${plugin.version}');
    }
    if (plugin.isWingCompanion && plugin.isUserInstall) {
      parts.add(plugin.wingChannel.label);
    } else if (plugin.pinnedSha case final pin? when pin.isNotEmpty) {
      parts.add('Pinned');
    }
    final rawSha = (plugin.installedSha?.isNotEmpty ?? false)
        ? plugin.installedSha!
        : (plugin.pinnedSha ?? '');
    if (rawSha.isNotEmpty) {
      parts.add(rawSha.length > 7 ? rawSha.substring(0, 7) : rawSha);
    }
    if (!plugin.enabled) {
      final label = plugin.status.label;
      parts.add(
        label.isEmpty ? label : '${label[0].toUpperCase()}${label.substring(1)}',
      );
    }
    if (parts.isEmpty) {
      return 'Status: ${plugin.status.label}';
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final state = _session.state;
      final plugin = state.pluginByKey(widget.pluginKey);
      final activation = state.activationFor(widget.pluginKey);
      final editableFields =
          plugin?.settingsSchema.where((f) => !f.isSecret).toList() ?? const [];
      final terminalHandler = _terminalActionHandler;
      final isInitialLoad = !state.hasObservation && state.busy;

      return AdminPage(
        title: plugin?.name ?? widget.pluginKey,
        scope: _session.scopeLabel,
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
              onPressed: state.canRefresh ? _refreshPlugin : null,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ],
        child: StudioPageLoading(
          active: state.busy || state.busyWingToolset != null,
          label: switch (state.phase) {
            ProfilePluginsPhase.updating => 'Updating plugin',
            ProfilePluginsPhase.installing => 'Switching plugin channel',
            ProfilePluginsPhase.saving => 'Saving plugin changes',
            ProfilePluginsPhase.removing => 'Removing plugin',
            _ =>
              state.busyWingToolset != null
                  ? 'Updating ${state.busyWingToolset}'
                  : 'Refreshing plugin',
          },
          child: plugin == null
              ? isInitialLoad
                    ? const _PluginDetailSkeleton()
                    : ListView(
                        padding: const EdgeInsets.all(WingSpacing.lg),
                        children: [
                          if (state.error != null)
                            AdminNotice.error(
                              state.error!,
                              retry: state.canRefresh ? _refreshPlugin : null,
                            )
                          else ...[
                            AdminNotice(
                              '${widget.pluginKey} is not installed in ${_session.profileName}.',
                            ),
                            if (widget.pluginKey == 'wing' &&
                                widget.onInstallWing != null) ...[
                              const SizedBox(height: WingSpacing.sm),
                              AdminGroup(
                                children: [
                                  AdminRow(
                                    key: const ValueKey(
                                      'plugin-detail-install-wing',
                                    ),
                                    title: 'Install Wing Companion',
                                    subtitle:
                                        'Choose Official Hermes catalog or GitHub main for ${_session.profileName}',
                                    icon: Icons.download_outlined,
                                    onTap: state.busy
                                        ? null
                                        : () => unawaited(
                                            widget.onInstallWing!(
                                              context,
                                              _session,
                                            ),
                                          ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ],
                      )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PluginUpdateStatusBanner(
                      status: _updateStatus,
                      onDismiss: () => _clearUpdateBanner(
                        clearTransientActivation: true,
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(WingSpacing.lg),
                        children: [
                          if (state.error != null) AdminNotice.error(state.error!),
                          if (_channelBanner != null) ...[
                            _WingChannelStatusBanner(
                              message: _channelBanner!,
                              onDismiss: () =>
                                  setState(() => _channelBanner = null),
                            ),
                            const SizedBox(height: WingSpacing.md),
                          ],
                          _AnimatedActivationReceipt(
                            receipt:
                                activation != null &&
                                    !(_updateStatus?.absorbsLiveOnlyReceipt ==
                                            true &&
                                        activation.isTransientLiveOnly)
                                ? activation
                                : null,
                            isSkillDisabled: state.isSkillDisabled,
                            onDismiss: () => _session.clearActivation(
                              widget.pluginKey,
                            ),
                          ),
                    if (plugin.isUserInstall &&
                        (plugin.updateAvailable == true ||
                            state.maintenanceResultFor(plugin)?.status ==
                                PluginUpdateStatus.needsReview ||
                            state.maintenanceResultFor(plugin)?.status ==
                                PluginUpdateStatus.failed ||
                            (terminalHandler != null &&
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
                              terminalHandler == null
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
                                              _session.profileName,
                                          onApprove: terminalHandler!,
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
                            _installedVersionSummary(plugin),
                            key: const ValueKey(
                              'plugin-detail-installed-version',
                            ),
                          ),
                          value: plugin.enabled,
                          onChanged: state.canToggle
                              ? (value) => _togglePlugin(plugin, value)
                              : null,
                        ),
                      ],
                    ),
                    if (plugin.isWingCompanion && plugin.isUserInstall) ...[
                      const SizedBox(height: WingSpacing.lg),
                      _WingUpdateChannelSection(
                        plugin: plugin,
                        catalogVersion: state.catalog
                            .where((entry) => entry.name == 'wing')
                            .map((entry) => entry.version)
                            .where((v) => v.isNotEmpty)
                            .firstOrNull,
                        githubVersion: state.wingGithubVersion,
                        enabled: state.canToggle,
                        onSelectChannel: (target) =>
                            _switchWingChannel(plugin, target),
                      ),
                      const SizedBox(height: WingSpacing.lg),
                      _WingChatCardsSection(
                        cards: state.wingCards,
                        loading: state.wingCardsLoading,
                        error: state.wingCardsError,
                        busyToolset: state.busyWingToolset,
                        canMutate: !state.busy && state.busyWingToolset == null,
                        onRetry: () =>
                            _session.loadWingCards(forceRefresh: true),
                        onAskCardsPermission: widget.openCardsChat == null
                            ? null
                            : () => widget.openCardsChat!((
                                owner: _session.profileScope,
                                prompt: WingCardsSetup.permissionRequest(
                                  _session.profileName,
                                ),
                              )),
                        onToggleToolset: (toolset, enabled) =>
                            _session.toggleWingToolset(toolset, enabled),
                      ),
                    ],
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
                                  session: _session,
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

class _PluginDetailSkeleton extends StatelessWidget {
  const _PluginDetailSkeleton();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ListView(
      key: const ValueKey('plugin-detail-loading-placeholder'),
      padding: const EdgeInsets.all(WingSpacing.lg),
      children: const [
        AdminGroup(
          children: [
            ListTile(
              title: StudioSkeletonBar(height: 15, widthFactor: 0.34),
              subtitle: Padding(
                padding: EdgeInsets.only(top: 6),
                child: StudioSkeletonBar(height: 12, widthFactor: 0.62),
              ),
              trailing: StudioSkeletonBar(height: 22, width: 38, radius: 11),
            ),
          ],
        ),
        SizedBox(height: WingSpacing.lg),
        AdminGroup(
          children: [
            ListTile(
              title: StudioSkeletonBar(height: 15, widthFactor: 0.52),
              subtitle: Padding(
                padding: EdgeInsets.only(top: 6),
                child: StudioSkeletonBar(height: 12, widthFactor: 0.84),
              ),
            ),
            ListTile(
              title: StudioSkeletonBar(height: 15, widthFactor: 0.48),
              subtitle: Padding(
                padding: EdgeInsets.only(top: 6),
                child: StudioSkeletonBar(height: 12, widthFactor: 0.78),
              ),
            ),
          ],
        ),
      ],
    ),
  );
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

final class _PluginUpdateStatus {
  const _PluginUpdateStatus._({
    required this.pluginName,
    this.activityPhase,
    this.outcome,
    this.resolvedVersion = '',
    this.elapsedSeconds = 0,
  });

  factory _PluginUpdateStatus.active({
    required PluginUpdateActivityPhase phase,
    required String pluginName,
  }) => _PluginUpdateStatus._(
    pluginName: pluginName,
    activityPhase: phase,
  );

  factory _PluginUpdateStatus.succeeded({
    required String pluginName,
    required PluginSingleUpdateOutcome outcome,
    String resolvedVersion = '',
  }) => _PluginUpdateStatus._(
    pluginName: pluginName,
    outcome: outcome,
    resolvedVersion: resolvedVersion,
  );

  final String pluginName;
  final PluginUpdateActivityPhase? activityPhase;
  final PluginSingleUpdateOutcome? outcome;
  final String resolvedVersion;
  final int elapsedSeconds;

  bool get isSucceeded => outcome != null;
  bool get isPending => activityPhase != null;
  bool get isActivelyRunning =>
      activityPhase == PluginUpdateActivityPhase.updating ||
      activityPhase == PluginUpdateActivityPhase.applyingApproved;
  bool get absorbsLiveOnlyReceipt =>
      isSucceeded && (outcome?.activation?.isTransientLiveOnly ?? false);

  _PluginUpdateStatus withElapsedSeconds(int seconds) => _PluginUpdateStatus._(
    pluginName: pluginName,
    activityPhase: activityPhase,
    outcome: outcome,
    resolvedVersion: resolvedVersion,
    elapsedSeconds: seconds,
  );
}

class _CollapsiblePresence<T> extends StatefulWidget {
  const _CollapsiblePresence({
    required this.value,
    required this.builder,
  });

  final T? value;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<_CollapsiblePresence<T>> createState() => _CollapsiblePresenceState<T>();
}

class _CollapsiblePresenceState<T> extends State<_CollapsiblePresence<T>>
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
  void didUpdateWidget(_CollapsiblePresence<T> oldWidget) {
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

class _PluginUpdateStatusBanner extends StatelessWidget {
  const _PluginUpdateStatusBanner({
    required this.status,
    required this.onDismiss,
  });

  final _PluginUpdateStatus? status;
  final VoidCallback onDismiss;

  static String _formatElapsed(int seconds) {
    final mins = seconds ~/ 60;
    final secs = (seconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return _CollapsiblePresence<_PluginUpdateStatus>(
      value: status,
      builder: (context, current) => Padding(
        key: const ValueKey('plugin-update-status-banner'),
        padding: const EdgeInsets.fromLTRB(
          WingSpacing.lg,
          WingSpacing.md,
          WingSpacing.lg,
          0,
        ),
        child: _PluginUpdateStatusCard(
          status: current,
          reducedMotion: reducedMotion,
          elapsedText: current.elapsedSeconds > 0
              ? _formatElapsed(current.elapsedSeconds)
              : null,
          onDismiss: onDismiss,
        ),
      ),
    );
  }
}

class _PluginUpdateStatusCard extends StatefulWidget {
  const _PluginUpdateStatusCard({
    required this.status,
    required this.reducedMotion,
    required this.elapsedText,
    required this.onDismiss,
  });

  final _PluginUpdateStatus status;
  final bool reducedMotion;
  final String? elapsedText;
  final VoidCallback onDismiss;

  @override
  State<_PluginUpdateStatusCard> createState() =>
      _PluginUpdateStatusCardState();
}

class _PluginUpdateStatusCardState extends State<_PluginUpdateStatusCard>
    with SingleTickerProviderStateMixin {
  static const _pulseCycle = Duration(milliseconds: 1600);
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: _pulseCycle,
  );
  bool _canAnimate = false;

  void _syncPulse() {
    final shouldPulse = widget.status.isActivelyRunning && _canAnimate;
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
  void didUpdateWidget(_PluginUpdateStatusCard oldWidget) {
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
    final outcome = status.outcome;
    final isSucceeded = outcome != null;
    final isAwaitingReview =
        status.activityPhase == PluginUpdateActivityPhase.awaitingReview;
    final isApplyingApproved =
        status.activityPhase == PluginUpdateActivityPhase.applyingApproved;

    final Color toneColor;
    final String title;
    final List<String> details;
    final String semanticsLabel;

    if (isSucceeded) {
      toneColor = tokens.success;
      if (outcome.kind == PluginSingleUpdateKind.unchanged) {
        title = 'Already up to date';
        details = [
          if (status.resolvedVersion.isNotEmpty)
            'Version ${status.resolvedVersion} is current.'
          else
            'No newer commit was available.',
        ];
        semanticsLabel = '${status.pluginName} is already up to date';
      } else {
        final activation = outcome.activation;
        final liveLines = activation?.isTransientLiveOnly == true
            ? activation!.liveSummaryLines
            : const <String>[];
        if (liveLines.isNotEmpty) {
          title = 'Updated · Live now';
          details = liveLines;
        } else {
          title = status.resolvedVersion.isNotEmpty
              ? 'Updated to v${status.resolvedVersion}'
              : 'Updated ${status.pluginName}';
          details = [
            if (activation?.needsRestart == true)
              'Restart Hermes to finish applying this update.'
            else
              'Plugin reloaded on Hermes.',
          ];
        }
        semanticsLabel = 'Updated ${status.pluginName}';
      }
    } else if (isAwaitingReview) {
      toneColor = tokens.warning;
      title = 'Review required';
      details = const ['Waiting for your confirmation'];
      semanticsLabel = 'Waiting for update confirmation';
    } else if (isApplyingApproved) {
      toneColor = tokens.accent;
      title = 'Applying update…';
      details = [
        elapsedText == null
            ? 'Running approved update on Hermes'
            : 'Running approved update on Hermes · $elapsedText',
      ];
      semanticsLabel = 'Applying update for ${status.pluginName}';
    } else {
      toneColor = tokens.accent;
      title = 'Updating ${status.pluginName}…';
      details = [
        elapsedText == null
            ? 'Checking source and applying update'
            : 'Checking source and applying update · $elapsedText',
      ];
      semanticsLabel = 'Updating ${status.pluginName}';
    }

    final baseCardColor = theme.cardTheme.color ?? tokens.raised;

    Widget buildBody() => Padding(
      padding: EdgeInsets.fromLTRB(
        WingSpacing.md,
        WingSpacing.md,
        isSucceeded ? WingSpacing.xs : WingSpacing.md,
        WingSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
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
                          key: const ValueKey('plugin-update-indicator-success'),
                          size: 18,
                          color: tokens.success,
                        ),
                      ),
                      const SizedBox(width: WingSpacing.xs + 2),
                    ],
                    Expanded(
                      child: Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: isSucceeded
                              ? tokens.success
                              : isAwaitingReview
                              ? tokens.warning
                              : tokens.onSurface,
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
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ],
            ),
          ),
          if (isSucceeded)
            StudioButtonPress(
              child: IconButton(
                key: const ValueKey('plugin-update-status-dismiss'),
                tooltip: 'Dismiss update status',
                onPressed: widget.onDismiss,
                icon: Icon(Icons.close, size: 18, color: tokens.muted),
              ),
            ),
        ],
      ),
    );

    final body = buildBody();

    return Semantics(
      container: true,
      liveRegion: true,
      label: semanticsLabel,
      child: status.isActivelyRunning && _canAnimate
          ? RepaintBoundary(
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, child) {
                  final wave =
                      0.5 - 0.5 * math.cos(2 * math.pi * _pulse.value);
                  final borderAlpha = 0.28 + 0.52 * wave;
                  final fillAlpha = 0.03 + 0.11 * wave;
                  return DecoratedBox(
                    key: const ValueKey('plugin-update-pulse-box'),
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
              key: ValueKey(
                status.isActivelyRunning
                    ? 'plugin-update-pulse-box'
                    : 'plugin-update-settled-box',
              ),
              duration: duration,
              curve: WingMotion.curve,
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  toneColor.withValues(alpha: isSucceeded ? 0.07 : 0.08),
                  baseCardColor,
                ),
                borderRadius: WingRadius.card,
                border: Border.all(
                  color: toneColor.withValues(alpha: 0.55),
                ),
              ),
              child: body,
            ),
    );
  }
}

class _AnimatedActivationReceipt extends StatelessWidget {
  const _AnimatedActivationReceipt({
    required this.receipt,
    required this.isSkillDisabled,
    required this.onDismiss,
  });

  final PluginActivationReceipt? receipt;
  final bool Function(String qualifiedName) isSkillDisabled;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => _CollapsiblePresence<PluginActivationReceipt>(
    value: receipt,
    builder: (context, current) => Padding(
      key: const ValueKey('plugin-activation-receipt-slot'),
      padding: const EdgeInsets.only(bottom: WingSpacing.md),
      child: _ActivationReceiptBanner(
        receipt: current,
        isSkillDisabled: isSkillDisabled,
        onDismiss: onDismiss,
      ),
    ),
  );
}

class _ActivationReceiptBanner extends StatelessWidget {
  const _ActivationReceiptBanner({
    required this.receipt,
    required this.isSkillDisabled,
    this.onDismiss,
  });

  final PluginActivationReceipt receipt;
  final bool Function(String qualifiedName) isSkillDisabled;
  final VoidCallback? onDismiss;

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

    final liveLines = receipt.liveSummaryLines;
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
        padding: EdgeInsets.fromLTRB(
          WingSpacing.md,
          WingSpacing.md,
          onDismiss != null ? WingSpacing.xs : WingSpacing.md,
          WingSpacing.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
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
                      if (liveLines.isNotEmpty)
                        const SizedBox(height: WingSpacing.sm),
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
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: tokens.muted,
                                            decoration:
                                                TextDecoration.lineThrough,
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
                                        border: Border.all(
                                          color: tokens.border,
                                        ),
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
            if (onDismiss != null)
              StudioButtonPress(
                child: IconButton(
                  key: const ValueKey('plugin-activation-receipt-dismiss'),
                  tooltip: 'Dismiss notice',
                  onPressed: onDismiss,
                  icon: Icon(Icons.close, size: 18, color: tokens.muted),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WingChannelStatusBanner extends StatelessWidget {
  const _WingChannelStatusBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Card(
      key: const ValueKey('wing-channel-status-banner'),
      margin: EdgeInsets.zero,
      color: tokens.success.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.success.withValues(alpha: 0.38)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          WingSpacing.md,
          WingSpacing.sm,
          WingSpacing.xs,
          WingSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle_outline, size: 20, color: tokens.success),
            const SizedBox(width: WingSpacing.sm),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.onSurface,
                ),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Dismiss notice',
                onPressed: onDismiss,
                icon: Icon(Icons.close, size: 18, color: tokens.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WingUpdateChannelSection extends StatelessWidget {
  const _WingUpdateChannelSection({
    required this.plugin,
    required this.catalogVersion,
    required this.githubVersion,
    required this.enabled,
    required this.onSelectChannel,
  });

  final ProfilePlugin plugin;
  final String? catalogVersion;
  final String? githubVersion;
  final bool enabled;
  final ValueChanged<WingPluginChannel> onSelectChannel;

  String? _resolvedGithubBadge() {
    final installed =
        plugin.wingChannel == WingPluginChannel.githubMain &&
            plugin.version.isNotEmpty
        ? plugin.version
        : null;
    final release = githubVersion;
    if (release == null || release.isEmpty) return installed;
    if (installed != null) {
      final installedVer = WingPluginVersion.parse(installed);
      final releaseVer = WingPluginVersion.parse(release);
      if (installedVer != null &&
          releaseVer != null &&
          installedVer.compareTo(releaseVer) > 0) {
        return installed;
      }
    }
    return release;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final current = plugin.wingChannel;
    final shortPin = plugin.pinnedSha != null && plugin.pinnedSha!.length > 7
        ? plugin.pinnedSha!.substring(0, 7)
        : (plugin.pinnedSha ?? '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Update channel', style: theme.textTheme.titleMedium),
        const SizedBox(height: WingSpacing.sm),
        if (current == WingPluginChannel.pinned) ...[
          Card(
            key: const ValueKey('wing-pinned-channel-notice'),
            margin: EdgeInsets.zero,
            color: tokens.warning.withValues(alpha: 0.14),
            shape: RoundedRectangleBorder(
              borderRadius: WingRadius.card,
              side: BorderSide(color: tokens.warning.withValues(alpha: 0.4)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(WingSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 18, color: tokens.warning),
                  const SizedBox(width: WingSpacing.sm),
                  Expanded(
                    child: Text(
                      plugin.version.isNotEmpty && shortPin.isNotEmpty
                          ? 'Installed v${plugin.version} (pinned to commit $shortPin). Hermes skips auto-updates for pinned copies — choose a tracked channel below.'
                          : shortPin.isNotEmpty
                          ? 'Pinned to commit $shortPin. Hermes skips auto-updates for pinned copies — choose a tracked channel below.'
                          : plugin.version.isNotEmpty
                          ? 'Installed v${plugin.version} (pinned to a specific commit). Hermes skips auto-updates for pinned copies — choose a tracked channel below.'
                          : 'Pinned to a specific commit. Hermes skips auto-updates for pinned copies — choose a tracked channel below.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: WingSpacing.sm),
        ],
        AdminGroup(
          children: [
            _WingChannelTile(
              key: const ValueKey('wing-channel-catalog'),
              title: 'Official Hermes catalog',
              badge: catalogVersion != null ? 'v$catalogVersion' : null,
              subtitle:
                  'Reviewed catalog pin (plugin-catalog/wing.yaml). Auto-updates when Hermes bumps the catalog.',
              selected: current == WingPluginChannel.catalog,
              onTap: enabled && current != WingPluginChannel.catalog
                  ? () => onSelectChannel(WingPluginChannel.catalog)
                  : null,
            ),
            _WingChannelTile(
              key: const ValueKey('wing-channel-github'),
              title: 'GitHub main (tarkilhk)',
              badge: switch (_resolvedGithubBadge()) {
                final v? when v.isNotEmpty => 'v$v',
                _ => null,
              },
              subtitle:
                  'Unpinned tarkilhk/wing-hermes-plugin tracked natively by Hermes Update & Auto-update.',
              selected: current == WingPluginChannel.githubMain,
              onTap: enabled && current != WingPluginChannel.githubMain
                  ? () => onSelectChannel(WingPluginChannel.githubMain)
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

class _WingChannelTile extends StatelessWidget {
  const _WingChannelTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    this.badge,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String? badge;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return StudioButtonPress(
      child: ListTile(
        tileColor: selected
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
            : null,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.xs,
        ),
        title: Wrap(
          spacing: WingSpacing.sm,
          runSpacing: WingSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: selected ? tokens.accent : null,
              ),
            ),
            if (badge != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? tokens.accent.withValues(alpha: 0.16)
                      : tokens.raised,
                  borderRadius: WingRadius.control,
                  border: Border.all(
                    color: selected
                        ? tokens.accent.withValues(alpha: 0.4)
                        : tokens.border,
                  ),
                ),
                child: Text(
                  badge!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? tokens.accent : tokens.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(subtitle, style: theme.textTheme.bodySmall),
        ),
        onTap: onTap,
      ),
    );
  }
}

class _WingChatCardsSection extends StatelessWidget {
  const _WingChatCardsSection({
    required this.cards,
    required this.loading,
    required this.error,
    required this.busyToolset,
    required this.canMutate,
    required this.onRetry,
    required this.onAskCardsPermission,
    required this.onToggleToolset,
  });

  final WingPluginCardsState? cards;
  final bool loading;
  final String? error;
  final String? busyToolset;
  final bool canMutate;
  final VoidCallback onRetry;
  final VoidCallback? onAskCardsPermission;
  final Future<bool> Function(String toolset, bool enabled) onToggleToolset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final granted = cards?.granted;
    final a2ui = cards?.a2uiTool;
    final email = cards?.emailTool;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Chat cards', style: theme.textTheme.titleMedium),
        const SizedBox(height: WingSpacing.sm),
        if (error != null) ...[
          AdminNotice.error(error!, retry: loading ? null : onRetry),
          const SizedBox(height: WingSpacing.sm),
        ],
        AdminGroup(
          children: [
            ListTile(
              key: const ValueKey('wing-cards-permission-row'),
              title: const Text('Allow posting cards'),
              subtitle: Text(
                granted == true
                    ? 'Hermes granted conversation.cards'
                    : granted == false
                    ? 'Hermes requires terminal approval in chat'
                    : loading
                    ? 'Checking conversation.cards permission…'
                    : 'Permission status unavailable',
              ),
              trailing: granted == true
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check, size: 16, color: tokens.success),
                        const SizedBox(width: 4),
                        Text(
                          'Allowed',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.success,
                          ),
                        ),
                      ],
                    )
                  : granted == false && onAskCardsPermission != null
                  ? StudioButtonPress(
                      child: IconButton(
                        key: const ValueKey('wing-cards-ask-chat'),
                        tooltip: 'Ask Hermes to allow cards',
                        onPressed: canMutate ? onAskCardsPermission : null,
                        style: IconButton.styleFrom(
                          backgroundColor: tokens.warning.withValues(
                            alpha: 0.18,
                          ),
                          foregroundColor: tokens.warning,
                        ),
                        icon: const Icon(Icons.chat_bubble_outline),
                      ),
                    )
                  : null,
            ),
            CompactSwitchListTile(
              key: const ValueKey('wing-toolset-a2ui'),
              title: const Text('Interactive UI toolset'),
              subtitle: Text(
                a2ui != null
                    ? WingCardsSetup.toolset
                    : loading
                    ? '${WingCardsSetup.toolset} · Checking…'
                    : '${WingCardsSetup.toolset} · Not listed by Hermes yet',
                style: tokens.typography.mono.copyWith(color: tokens.muted),
              ),
              value: a2ui?.enabled ?? false,
              onChanged: canMutate && a2ui != null
                  ? (value) => unawaited(
                      onToggleToolset(WingCardsSetup.toolset, value),
                    )
                  : null,
            ),
            CompactSwitchListTile(
              key: const ValueKey('wing-toolset-email'),
              title: const Text('Email drafts toolset'),
              subtitle: Text(
                email != null
                    ? WingCardsSetup.emailToolset
                    : loading
                    ? '${WingCardsSetup.emailToolset} · Checking…'
                    : '${WingCardsSetup.emailToolset} · Not listed by Hermes yet',
                style: tokens.typography.mono.copyWith(color: tokens.muted),
              ),
              value: email?.enabled ?? false,
              onChanged: canMutate && email != null
                  ? (value) => unawaited(
                      onToggleToolset(WingCardsSetup.emailToolset, value),
                    )
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}
