import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../models/hermes_profile.dart';
import '../../models/plugin_multi_profile_deploy.dart';
import '../../models/profile_plugins.dart';
import '../../models/remote_agent.dart';
import '../../models/wing_plugin.dart';
import '../../services/plugin_multi_profile_deploy_session.dart';
import '../../services/profile_plugins_session.dart';
import '../../services/remote_agents_repository.dart';
import '../../services/remote_agents_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/dirty_editor_guard.dart';
import '../../widgets/server_connection_label.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/studio_operation_banner.dart';
import '../bots/remote_agent_add_screen.dart';
import 'admin_plugin_deploy_page.dart';
import 'admin_plugin_dialogs.dart';
import 'admin_plugin_skills_page.dart';
import 'admin_widgets.dart';

export 'admin_plugin_dialogs.dart';

/// How long a completed plugin update or live-only activation confirmation
/// stays visible before smoothly auto-dismissing.
const Duration pluginUpdateConfirmationDuration =
    studioOperationConfirmationDuration;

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

/// Prompts the user to confirm disabling [plugin] with `force: true` when
/// Hermes refused because the plugin is currently running another profile
/// elsewhere. Uses [adminConfirmAction] so the dialog stays open with
/// `StudioFormActions(busy: true)` while the forced disable runs.
Future<bool> confirmForceDisablePlugin({
  required BuildContext context,
  required ProfilePluginsSession session,
  required ProfilePlugin plugin,
  required PluginRemoteProfileRefusal refusal,
}) async {
  final affected = refusal.profiles.isEmpty
      ? 'another profile'
      : refusal.profiles.length == 1
      ? 'profile "${refusal.profiles.single}"'
      : 'profiles ${refusal.profiles.map((p) => '"$p"').join(', ')}';
  final confirmed = await adminConfirmAction<bool>(
    context,
    'Disable ${plugin.name} anyway?',
    '${plugin.name} is currently running $affected elsewhere. '
    'Turn it off there first for a clean handoff, or disable it anyway to override the check.',
    action: 'Disable anyway',
    actionIcon: Icons.power_settings_new,
    destructive: true,
    progressLabel: 'Disabling ${plugin.name}',
    onConfirm: () async {
      final current = session.state.pluginByKey(plugin.key) ?? plugin;
      await session.toggle(current, false, force: true);
      final error = session.state.error;
      if (error != null) {
        return AdminActionResult.failed(error);
      }
      return const AdminActionResult.completed(true);
    },
  );
  return confirmed == true;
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
    this.remoteAgentsSession,
    this.onOpenRemoteAgents,
    this.onSwitchToDefaultProfile,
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
    this.remoteAgentsSession,
    this.onOpenRemoteAgents,
    this.onSwitchToDefaultProfile,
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
  final RemoteAgentsSession? remoteAgentsSession;
  final VoidCallback? onOpenRemoteAgents;
  final VoidCallback? onSwitchToDefaultProfile;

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
  final StudioOperationController _operation = StudioOperationController();
  bool _absorbsLiveOnlyReceipt = false;
  Timer? _liveReceiptTimer;
  PluginActivationReceipt? _timedLiveReceipt;

  RemoteAgentsSession? _ownedRemoteSession;
  RemoteAgentsSession? get _remoteSession =>
      widget.remoteAgentsSession ?? _ownedRemoteSession;
  final TextEditingController _callbackUrlController = TextEditingController();
  String _syncedCallbackUrl = '';
  bool _callbackDirty = false;
  bool _savingCallbackUrl = false;
  String? _callbackError;
  String? _callbackRestartNotice;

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

  @override
  void initState() {
    super.initState();
    _syncDraftFromPlugin(_plugin, force: true);
    _session.addListener(_onSessionChanged);
    widget.remoteAgentsSession?.addListener(_onRemoteSessionChanged);
    _syncCallbackFromRemoteConfig(widget.remoteAgentsSession?.config, force: true);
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
    if (plugin.isWingCompanion) {
      unawaited(_session.loadWingCards(forceRefresh: forceWingCards));
      unawaited(_session.loadCatalog());
      unawaited(
        _session.loadWingGithubRelease(forceRefresh: forceWingCards),
      );
      if (_session.profileName == 'default') {
        final injectedRemote = widget.remoteAgentsSession;
        if (injectedRemote != null &&
            (forceWingCards ||
                (injectedRemote.config == null &&
                    !injectedRemote.loadingConfig &&
                    !injectedRemote.pluginUnavailable &&
                    injectedRemote.configError == null))) {
          unawaited(injectedRemote.refreshConfig(explicit: true));
        }
      }
    }
    final activation = _session.state.activationFor(widget.pluginKey);
    if (plugin.portable || (activation?.liveSkills.isNotEmpty ?? false)) {
      unawaited(_session.loadDisabledSkills());
    }
  }

  void _ensureLazyRemoteSessionIfAdvertised() {
    if (_session.profileName != 'default') return;
    if (widget.remoteAgentsSession != null || _ownedRemoteSession != null) return;
    if (_session.state.wingCards?.a2aTool == null) return;
    final owned = RemoteAgentsSession(
      repository: RemoteAgentsRepository.forServer(_session.profile.server),
      profile: 'default',
    );
    _ownedRemoteSession = owned;
    owned.addListener(_onRemoteSessionChanged);
    unawaited(owned.refreshConfig(explicit: true));
  }

  void _onRemoteSessionChanged() {
    if (!mounted) return;
    final config = _remoteSession?.config;
    if (!_callbackDirty) {
      _syncCallbackFromRemoteConfig(config, force: false);
    }
    setState(() {});
  }

  void _syncCallbackFromRemoteConfig(
    RemoteAgentsConfigSnapshot? config, {
    required bool force,
  }) {
    if (config == null) return;
    final next = config.callbackBaseUrl.trim();
    if (!force && next == _syncedCallbackUrl) return;
    _syncedCallbackUrl = next;
    _callbackDirty = false;
    _callbackError = null;
    if (_callbackUrlController.text != next) {
      _callbackUrlController.text = next;
    }
  }

  void _discardCallbackDraft() {
    setState(() {
      _callbackUrlController.text = _syncedCallbackUrl;
      _callbackDirty = false;
      _callbackError = null;
    });
  }

  Future<void> _saveCallbackUrl() async {
    final remote = _remoteSession;
    final config = remote?.config;
    if (remote == null || config == null || !config.writable || _savingCallbackUrl) {
      return;
    }
    final trimmed = _callbackUrlController.text.trim();
    if (trimmed.isNotEmpty) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null ||
          !(uri.scheme == 'http' || uri.scheme == 'https') ||
          uri.host.trim().isEmpty) {
        setState(() {
          _callbackError = 'Enter a valid http:// or https:// callback URL.';
        });
        return;
      }
    }

    setState(() {
      _savingCallbackUrl = true;
      _callbackError = null;
      _callbackRestartNotice = null;
    });

    final saved = await remote.saveConfig(
      revision: config.revision,
      callbackBaseUrl: trimmed,
      agents: [
        for (final agent in config.agents)
          remoteAgentConfigToSavePayload(agent),
      ],
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() {
        _savingCallbackUrl = false;
        _callbackError =
            remote.saveError ?? 'Host callback URL could not be saved.';
      });
      return;
    }
    setState(() {
      _savingCallbackUrl = false;
      _syncCallbackFromRemoteConfig(saved, force: true);
      _callbackRestartNotice =
          'Host callback URL saved. Restart Hermes gateway on default to apply receiver changes.';
    });
    ScaffoldMessenger.of(context).clearSnackBars();
    adminMessage(
      context,
      'Host callback URL saved. Restart Hermes gateway to apply changes.',
    );
  }

  void _switchToDefaultProfile() {
    if (widget.onSwitchToDefaultProfile case final switchProfile?) {
      switchProfile();
      return;
    }
    final navigation = ServerConnectionScope.scopeOf(context)?.profileNavigation;
    if (navigation != null) {
      unawaited(navigation.selectProfile('default'));
      return;
    }
    unawaited(
      adminPush<void>(
        context,
        (_) => AdminPluginDetailPage.forProfile(
          createSession: () => _session.forProfileName('default'),
          pluginKey: widget.pluginKey,
          openCardsChat: widget.openCardsChat,
          onRunPluginCommand: widget.onRunPluginCommand,
          onRunTerminalAction: widget.onRunTerminalAction,
          onInstallWing: widget.onInstallWing,
          remoteAgentsSession: widget.remoteAgentsSession,
          onOpenRemoteAgents: widget.onOpenRemoteAgents,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _operation.dispose();
    _liveReceiptTimer?.cancel();
    _session.removeListener(_onSessionChanged);
    widget.remoteAgentsSession?.removeListener(_onRemoteSessionChanged);
    _ownedRemoteSession?.removeListener(_onRemoteSessionChanged);
    _ownedRemoteSession?.dispose();
    _callbackUrlController.dispose();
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
      if (plugin.isWingCompanion) {
        _ensureLazyRemoteSessionIfAdvertised();
      }
    }
    _syncLiveReceiptAutoDismiss();
  }

  void _syncLiveReceiptAutoDismiss() {
    final activation = _session.state.activationFor(widget.pluginKey);
    final ownedByOperationBanner =
        _operation.isPending || (_operation.isSucceeded && _absorbsLiveOnlyReceipt);
    if (activation != null &&
        activation.isTransientLiveOnly &&
        !ownedByOperationBanner) {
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

  void _clearAbsorbedLiveActivation() {
    final hadAbsorbed = _absorbsLiveOnlyReceipt;
    _absorbsLiveOnlyReceipt = false;
    if (!mounted) return;
    final activation = _session.state.activationFor(widget.pluginKey);
    if (hadAbsorbed && activation?.isTransientLiveOnly == true) {
      _session.clearActivation(widget.pluginKey);
    }
  }

  void _clearUpdateBanner() {
    final shouldClearActivation =
        _session.state.activationFor(widget.pluginKey)?.isTransientLiveOnly ??
        false;
    _absorbsLiveOnlyReceipt = false;
    _operation.clear();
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
    _clearUpdateBanner();
    await _session.toggle(plugin, enabled);
    if (!mounted) return;
    if (!enabled) {
      final refusal = _session.state.remoteProfileRefusal;
      if (refusal != null) {
        await confirmForceDisablePlugin(
          context: context,
          session: _session,
          plugin: plugin,
          refusal: refusal,
        );
        if (!mounted) return;
      }
    }
    final state = _session.state;
    if (state.error == null && state.acknowledgement?.restartRequired == true) {
      adminMessage(
        context,
        'Plugin change saved. Restart Hermes to apply it to running handlers.',
      );
    }
  }

  Future<void> _refreshPlugin() async {
    _clearUpdateBanner();
    await _session.refresh();
    if (!mounted) return;
    if (_plugin?.isWingCompanion == true) {
      final remote = _session.profileName == 'default' ? _remoteSession : null;
      await Future.wait([
        _session.loadWingCards(forceRefresh: true),
        _session.loadWingGithubRelease(forceRefresh: true),
        if (remote != null) remote.refreshConfig(explicit: true),
      ]);
    }
  }

  Future<void> _openDeployToProfiles(
    PluginDeployTarget target, {
    PluginMultiProfileMode initialMode = PluginMultiProfileMode.deploy,
    PluginMultiProfileInitialSelection initialSelection =
        PluginMultiProfileInitialSelection.currentProfile,
    bool allowRemoveMode = false,
  }) async {
    _clearUpdateBanner();
    await adminPush<void>(
      context,
      (_) => AdminPluginDeployPage(
        createSession: () =>
            PluginMultiProfileDeploySession.fromProfileSession(_session, target),
        initialMode: initialMode,
        initialSelection: initialSelection,
        allowRemoveMode: allowRemoveMode,
        openCardsChat: widget.openCardsChat,
      ),
    );
  }

  Future<void> _switchWingChannel(
    ProfilePlugin plugin,
    WingPluginChannel target,
  ) async {
    if (!_session.state.canToggle ||
        _operation.isPending ||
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        title: const Text('Switch Wing update channel?'),
        content: Text(
          'Switch wing in ${_session.profileName} from $fromLabel to $toLabel.\n\n$detail',
        ),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.of(context).pop(false),
            onConfirm: () => Navigator.of(context).pop(true),
            cancelLabel: 'Cancel',
            confirmLabel: 'Switch to ${target.label}',
            confirmIcon: Icons.check,
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    _liveReceiptTimer?.cancel();
    _liveReceiptTimer = null;
    _timedLiveReceipt = null;
    _absorbsLiveOnlyReceipt = false;
    _session.clearActivation(widget.pluginKey);

    final pendingDetail = switch (target) {
      WingPluginChannel.catalog =>
        'Reinstalling wing from Official Hermes catalog',
      WingPluginChannel.githubMain => removesPinnedCopy
          ? 'Removing pinned copy and installing GitHub main'
          : 'Reinstalling wing from GitHub main',
      WingPluginChannel.pinned => 'Updating Wing channel',
    };
    _operation.start(
      title: 'Switching to ${target.label}…',
      detail: pendingDetail,
      semanticsLabel: 'Switching Wing update channel to ${target.label}',
    );

    final outcome = await _session.switchWingChannel(
      target,
      enable: plugin.enabled,
    );
    if (!mounted) return;

    final failed = _session.state.error != null;
    if (outcome == null || failed || outcome.isScanBlocked) {
      _operation.clear();
      if (outcome != null && outcome.isScanBlocked) {
        await showPluginScanBlockedDialog(
          context,
          pluginName: outcome.pluginName,
          scanVerdict: outcome.scanVerdict,
          scanFindings: outcome.scanFindings,
          canForceScan: false,
          isInstall: true,
          fallbackDetail: outcome.error,
        );
      }
      return;
    }

    final updated = _plugin;
    final ver = (updated?.version.isNotEmpty ?? false)
        ? ' (v${updated!.version})'
        : '';
    final needsCardsReapproval =
        target == WingPluginChannel.githubMain &&
        _session.state.wingCards?.granted == false;
    final summary = switch (target) {
      WingPluginChannel.catalog =>
        'Now tracking Official Hermes catalog$ver. Auto-updates when Hermes bumps plugin-catalog/wing.yaml.',
      WingPluginChannel.githubMain => needsCardsReapproval
          ? 'Now tracking GitHub main$ver. Re-approve conversation.cards under Chat cards below.'
          : 'Now tracking GitHub main$ver. Hermes native Update & Auto-update track tarkilhk/wing-hermes-plugin.',
      WingPluginChannel.pinned => null,
    };
    final liveOnly = outcome.activation?.isTransientLiveOnly == true;
    final liveLines = liveOnly
        ? outcome.activation!.liveSummaryLines
        : const <String>[];
    _absorbsLiveOnlyReceipt = liveOnly;
    _operation.succeed(
      title: 'Switched to ${target.label}',
      details: [
        ?summary,
        ...liveLines,
      ],
      semanticsLabel: 'Switched Wing update channel to ${target.label}',
      duration: pluginUpdateConfirmationDuration,
      onDismissed: _clearAbsorbedLiveActivation,
    );
  }

  Future<void> _updatePlugin(ProfilePlugin plugin) async {
    if (plugin.isWingCompanion &&
        plugin.wingChannel == WingPluginChannel.pinned) {
      await _switchWingChannel(plugin, WingPluginChannel.githubMain);
      return;
    }
    if (!_session.state.canToggle || _operation.isPending) return;
    _liveReceiptTimer?.cancel();
    _liveReceiptTimer = null;
    _timedLiveReceipt = null;
    _absorbsLiveOnlyReceipt = false;
    _session.clearActivation(widget.pluginKey);
    _operation.start(
      title: 'Updating ${plugin.name}…',
      detail: 'Checking source and applying update',
      semanticsLabel: 'Updating ${plugin.name}',
    );

    final outcome = await runInteractivePluginUpdate(
      context: context,
      session: _session,
      plugin: plugin,
      showCompletionSnackbar: false,
      onPhaseChanged: (phase) {
        if (!mounted) return;
        switch (phase) {
          case PluginUpdateActivityPhase.updating:
            _operation.start(
              title: 'Updating ${plugin.name}…',
              detail: 'Checking source and applying update',
              semanticsLabel: 'Updating ${plugin.name}',
            );
          case PluginUpdateActivityPhase.awaitingReview:
            _operation.pause(
              title: 'Review required',
              detail: 'Waiting for your confirmation',
              semanticsLabel: 'Waiting for update confirmation',
            );
          case PluginUpdateActivityPhase.applyingApproved:
            _operation.start(
              title: 'Applying update…',
              detail: 'Running approved update on Hermes',
              semanticsLabel: 'Applying update for ${plugin.name}',
            );
        }
      },
    );

    if (!mounted) return;

    final failed = _session.state.error != null;
    if (outcome == null ||
        failed ||
        (outcome.kind != PluginSingleUpdateKind.updated &&
            outcome.kind != PluginSingleUpdateKind.unchanged)) {
      _operation.clear();
      return;
    }

    final refreshed = _plugin;
    final resolvedVersion = refreshed?.version ?? plugin.version;
    if (outcome.kind == PluginSingleUpdateKind.unchanged) {
      _absorbsLiveOnlyReceipt = false;
      _operation.succeed(
        title: 'Already up to date',
        detail: resolvedVersion.isNotEmpty
            ? 'Version $resolvedVersion is current.'
            : 'No newer commit was available.',
        semanticsLabel: '${outcome.name} is already up to date',
        duration: pluginUpdateConfirmationDuration,
      );
      return;
    }

    final activation = outcome.activation;
    final liveOnly = activation?.isTransientLiveOnly == true;
    final liveLines = liveOnly ? activation!.liveSummaryLines : const <String>[];
    _absorbsLiveOnlyReceipt = liveOnly;
    if (liveLines.isNotEmpty) {
      _operation.succeed(
        title: 'Updated · Live now',
        details: liveLines,
        semanticsLabel: 'Updated ${outcome.name}',
        duration: pluginUpdateConfirmationDuration,
        onDismissed: _clearAbsorbedLiveActivation,
      );
    } else {
      final detailText =
          activation != null &&
              activation.dashboardApiFailed.isNotEmpty &&
              !activation.restartRequired
          ? 'Dashboard API failed to reload (${activation.dashboardApiFailed.join(', ')}); the previous version keeps serving.'
          : activation?.needsRestart == true
          ? 'Restart Hermes to finish applying this update.'
          : 'Plugin reloaded on Hermes.';
      _operation.succeed(
        title: resolvedVersion.isNotEmpty
            ? 'Updated to v$resolvedVersion'
            : 'Updated ${outcome.name}',
        detail: detailText,
        semanticsLabel: 'Updated ${outcome.name}',
        duration: pluginUpdateConfirmationDuration,
        onDismissed: _clearAbsorbedLiveActivation,
      );
    }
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
      final deployTarget = plugin == null
          ? null
          : PluginDeployTarget.fromInstalledPlugin(
              plugin,
              originUrl: plugin.installedSource,
            );
      final terminalHandler = _terminalActionHandler;
      final isInitialLoad = !state.hasObservation && state.busy;
      final wingCatalogVersion = state.catalog
          .where((entry) => entry.name == 'wing')
          .map((entry) => entry.version)
          .where((v) => v.isNotEmpty)
          .firstOrNull;
      final wingActiveChannelUpdate =
          plugin != null &&
          plugin.hasActiveChannelUpdate(
            catalogVersion: wingCatalogVersion,
            githubVersion: state.wingGithubVersion,
          );
      final maintenance = plugin == null
          ? null
          : state.maintenanceResultFor(plugin);
      final skipped = plugin == null ? null : state.maintenanceSkipFor(plugin);
      final hasMaintenanceAlert =
          maintenance?.status == PluginUpdateStatus.needsReview ||
          maintenance?.status == PluginUpdateStatus.failed;
      final showTopUpdateRow =
          plugin != null &&
          plugin.isUserInstall &&
          (hasMaintenanceAlert ||
              (!wingActiveChannelUpdate && plugin.updateAvailable == true));
      final showInlineWingChannelUpdate =
          wingActiveChannelUpdate && !showTopUpdateRow;
      final updateButtonMovedInline =
          showInlineWingChannelUpdate || showTopUpdateRow;
      final updateTargetLabel = plugin?.availableUpdateTarget(
        catalogVersion: wingCatalogVersion,
        githubVersion: state.wingGithubVersion,
      );
      final inlineUpdateTooltip =
          updateTargetLabel != null && updateTargetLabel.isNotEmpty
          ? 'Update plugin to $updateTargetLabel'
          : 'Update plugin';
      final terminalAction = plugin == null || terminalHandler == null
          ? null
          : PluginTerminalAction.tryExtract(
                pluginName: plugin.name,
                message: state.error ?? maintenance?.detail,
              ) ??
              PluginTerminalAction.tryAdoptSkipped(
                pluginKey: plugin.key,
                pluginName: plugin.name,
                reason: skipped?.reason,
              );

      final mutating =
          state.phase == ProfilePluginsPhase.saving ||
          state.phase == ProfilePluginsPhase.updating ||
          state.phase == ProfilePluginsPhase.installing ||
          state.phase == ProfilePluginsPhase.removing ||
          state.busyWingToolset != null ||
          _savingCallbackUrl ||
          _operation.isPending;

      return DirtyEditorGuard(
        dirty: _dirty || _callbackDirty,
        busy: mutating,
        confirmDiscard: () => adminConfirm(
          context,
          'Discard unsaved changes?',
          'Your unsaved plugin changes will be discarded.',
          action: 'Discard',
          actionIcon: Icons.delete_outline,
          destructive: true,
        ),
        child: AdminPage(
        title: plugin?.name ?? widget.pluginKey,
        scope: _session.scopeLabel,
        actions: [
          if (plugin != null && plugin.isUserInstall) ...[
            if (!updateButtonMovedInline)
              _AppBarDualActionButton(
                key: const ValueKey('plugin-detail-deploy-action'),
                icon: Icons.system_update_alt,
                tooltip: 'Update plugin',
                semanticsHint: deployTarget != null
                    ? 'Tap for current profile. Hold for all profiles.'
                    : 'Update on current profile.',
                onTap: state.canToggle && !_operation.isPending
                    ? () {
                        if (deployTarget != null) {
                          unawaited(
                            _openDeployToProfiles(
                              deployTarget,
                              initialMode: PluginMultiProfileMode.deploy,
                              initialSelection:
                                  PluginMultiProfileInitialSelection
                                      .currentProfile,
                              allowRemoveMode: true,
                            ),
                          );
                        } else {
                          unawaited(_updatePlugin(plugin));
                        }
                      }
                    : null,
                onLongPress:
                    state.canToggle &&
                        !_operation.isPending &&
                        deployTarget != null
                    ? () => unawaited(
                        _openDeployToProfiles(
                          deployTarget,
                          initialMode: PluginMultiProfileMode.deploy,
                          initialSelection:
                              PluginMultiProfileInitialSelection.all,
                          allowRemoveMode: true,
                        ),
                      )
                    : null,
              ),
            _AppBarDualActionButton(
              key: const ValueKey('plugin-detail-remove-action'),
              icon: Icons.delete_outline,
              tooltip: 'Remove plugin',
              semanticsHint:
                  'Tap for current profile. Hold for all installed profiles.',
              onTap: state.canToggle && !_operation.isPending
                  ? () => unawaited(
                      _openDeployToProfiles(
                        deployTarget ?? PluginDeployTarget.forRemoval(plugin),
                        initialMode: PluginMultiProfileMode.remove,
                        initialSelection:
                            PluginMultiProfileInitialSelection.currentProfile,
                        allowRemoveMode: true,
                      ),
                    )
                  : null,
              onLongPress: state.canToggle && !_operation.isPending
                  ? () => unawaited(
                      _openDeployToProfiles(
                        deployTarget ?? PluginDeployTarget.forRemoval(plugin),
                        initialMode: PluginMultiProfileMode.remove,
                        initialSelection:
                            PluginMultiProfileInitialSelection.all,
                        allowRemoveMode: true,
                      ),
                    )
                  : null,
            ),
          ],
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
                    : StudioRefresh(
                        available: false,
                        enabled: state.canRefresh,
                        label: 'Refreshing plugin',
                        onRefresh: _refreshPlugin,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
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
                      ),
                    )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    StudioOperationBanner.controlled(
                      controller: _operation,
                      bannerKey: const ValueKey('plugin-update-status-banner'),
                      pulseBoxKey: const ValueKey('plugin-update-pulse-box'),
                      settledBoxKey: const ValueKey('plugin-update-settled-box'),
                      successIndicatorKey: const ValueKey(
                        'plugin-update-indicator-success',
                      ),
                      dismissKey: const ValueKey('plugin-update-status-dismiss'),
                      dismissTooltip: 'Dismiss update status',
                    ),
                    Expanded(
                      child: StudioRefresh(
                        available: true,
                        enabled: state.canRefresh,
                        label: 'Refreshing plugin',
                        onRefresh: _refreshPlugin,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(WingSpacing.lg),
                        children: [
                          if (state.error != null) AdminNotice.error(state.error!),
                          ListenableBuilder(
                            listenable: _operation,
                            builder: (context, _) => _AnimatedActivationReceipt(
                              receipt:
                                  activation != null &&
                                      !((_operation.isPending ||
                                              (_operation.isSucceeded &&
                                                  _absorbsLiveOnlyReceipt)) &&
                                          activation.isTransientLiveOnly)
                                  ? activation
                                  : null,
                              isSkillDisabled: state.isSkillDisabled,
                              onDismiss: () => _session.clearActivation(
                                widget.pluginKey,
                              ),
                            ),
                          ),
                    if (plugin.isUserInstall &&
                        (showTopUpdateRow || terminalAction != null)) ...[
                      Builder(
                        builder: (context) {
                          final theme = Theme.of(context);
                          final tokens = WingTokens.of(context);
                          final target = updateTargetLabel;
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
                              if (showTopUpdateRow)
                                StudioButtonPress(
                                  child: ListTile(
                                    key: const ValueKey(
                                      'plugin-detail-update-row',
                                    ),
                                    tileColor: (isReview || isFailed)
                                        ? tokens.warning.withValues(alpha: 0.14)
                                        : theme.colorScheme.primaryContainer
                                              .withValues(alpha: 0.45),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: WingSpacing.md,
                                      vertical: WingSpacing.xs,
                                    ),
                                    title: Text(
                                      title,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: (isReview || isFailed)
                                                ? tokens.warning
                                                : tokens.accent,
                                          ),
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: Text(
                                        subtitle,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                    trailing: _PluginInlineUpdateButton(
                                      key: const ValueKey(
                                        'plugin-detail-deploy-action',
                                      ),
                                      tooltip: inlineUpdateTooltip,
                                      semanticsHint: deployTarget != null
                                          ? 'Tap to update on current profile. Hold for all profiles.'
                                          : 'Update on current profile.',
                                      onTap:
                                          state.canToggle &&
                                              !_operation.isPending
                                          ? () => unawaited(
                                              _updatePlugin(plugin),
                                            )
                                          : null,
                                      onLongPress:
                                          state.canToggle &&
                                              !_operation.isPending &&
                                              deployTarget != null
                                          ? () => unawaited(
                                              _openDeployToProfiles(
                                                deployTarget,
                                                initialMode:
                                                    PluginMultiProfileMode
                                                        .deploy,
                                                initialSelection:
                                                    PluginMultiProfileInitialSelection
                                                        .all,
                                                allowRemoveMode: true,
                                              ),
                                            )
                                          : null,
                                    ),
                                    onTap:
                                        state.canToggle && !_operation.isPending
                                        ? () => _updatePlugin(plugin)
                                        : null,
                                  ),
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
                        catalogVersion: wingCatalogVersion,
                        githubVersion: state.wingGithubVersion,
                        enabled: state.canToggle,
                        inlineUpdateAction: showInlineWingChannelUpdate
                            ? _PluginInlineUpdateButton(
                                key: const ValueKey(
                                  'plugin-detail-deploy-action',
                                ),
                                tooltip: inlineUpdateTooltip,
                                semanticsHint: deployTarget != null
                                    ? 'Tap for current profile. Hold for all profiles.'
                                    : 'Update on current profile.',
                                onTap:
                                    state.canToggle && !_operation.isPending
                                    ? () {
                                        if (deployTarget != null) {
                                          unawaited(
                                            _openDeployToProfiles(
                                              deployTarget,
                                              initialMode:
                                                  PluginMultiProfileMode.deploy,
                                              initialSelection:
                                                  PluginMultiProfileInitialSelection
                                                      .currentProfile,
                                              allowRemoveMode: true,
                                            ),
                                          );
                                        } else {
                                          unawaited(_updatePlugin(plugin));
                                        }
                                      }
                                    : null,
                                onLongPress:
                                    state.canToggle &&
                                        !_operation.isPending &&
                                        deployTarget != null
                                    ? () => unawaited(
                                        _openDeployToProfiles(
                                          deployTarget,
                                          initialMode:
                                              PluginMultiProfileMode.deploy,
                                          initialSelection:
                                              PluginMultiProfileInitialSelection
                                                  .all,
                                          allowRemoveMode: true,
                                        ),
                                      )
                                    : null,
                              )
                            : null,
                        onSelectChannel: (target) =>
                            _switchWingChannel(plugin, target),
                      ),
                      const SizedBox(height: WingSpacing.lg),
                      _WingChatCardsSection(
                        cards: state.wingCards,
                        loading: state.wingCardsLoading,
                        error: state.wingCardsError,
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
                      const SizedBox(height: WingSpacing.lg),
                      _WingRemoteAgentsSection(
                        isDefaultProfile: _session.profileName == 'default',
                        cards: state.wingCards,
                        cardsLoading: state.wingCardsLoading,
                        canMutateToolset:
                            !state.busy && state.busyWingToolset == null,
                        onToggleToolset: (enabled) => _session.toggleWingToolset(
                          WingCardsSetup.a2aToolset,
                          enabled,
                        ),
                        remoteSession: _remoteSession,
                        callbackController: _callbackUrlController,
                        callbackDirty: _callbackDirty,
                        savingCallback: _savingCallbackUrl,
                        callbackError: _callbackError,
                        restartNotice: _callbackRestartNotice,
                        onCallbackChanged: (value) {
                          setState(() {
                            _callbackError = null;
                            _callbackRestartNotice = null;
                            _callbackDirty = value.trim() != _syncedCallbackUrl;
                          });
                        },
                        onDiscardCallback: _discardCallbackDraft,
                        onSaveCallback: _saveCallbackUrl,
                        onOpenRemoteAgents: widget.onOpenRemoteAgents,
                        onSwitchToDefaultProfile: _switchToDefaultProfile,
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
                      originUrl: plugin.installedSource,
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
            ),
          ],
        ),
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
                AdminStatusPill(
                  label: isSet ? 'Set in .env' : 'Not set',
                  color: statusColor,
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
                value: plugin.displayUpdateTarget ?? 'Newer version available',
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
  Widget build(BuildContext context) =>
      StudioCollapsiblePresence<PluginActivationReceipt>(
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
      if (receipt.dashboardApiFailed.isNotEmpty)
        'Dashboard API failed to reload (${receipt.dashboardApiFailed.join(', ')}); the previous version keeps serving.',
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
                    if (hasLiveSection || deferredLines.isNotEmpty)
                      const SizedBox(height: WingSpacing.sm),
                    Text(
                      receipt.restartRequired ||
                              receipt.missingDependencies.isNotEmpty ||
                              receipt.missingIn.isNotEmpty
                          ? 'Needs restart'
                          : 'Reload warnings',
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

class _WingUpdateChannelSection extends StatelessWidget {
  const _WingUpdateChannelSection({
    required this.plugin,
    required this.catalogVersion,
    required this.githubVersion,
    required this.enabled,
    required this.onSelectChannel,
    this.inlineUpdateAction,
  });

  final ProfilePlugin plugin;
  final String? catalogVersion;
  final String? githubVersion;
  final bool enabled;
  final ValueChanged<WingPluginChannel> onSelectChannel;
  final Widget? inlineUpdateAction;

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
              trailing: current == WingPluginChannel.catalog
                  ? inlineUpdateAction
                  : null,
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
              trailing: current == WingPluginChannel.githubMain
                  ? inlineUpdateAction
                  : null,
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
    this.trailing,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String? badge;
  final bool selected;
  final Widget? trailing;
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
        trailing: trailing,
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
    required this.canMutate,
    required this.onRetry,
    required this.onAskCardsPermission,
    required this.onToggleToolset,
  });

  final WingPluginCardsState? cards;
  final bool loading;
  final String? error;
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

class _WingRemoteAgentsSection extends StatelessWidget {
  const _WingRemoteAgentsSection({
    required this.isDefaultProfile,
    required this.cards,
    required this.cardsLoading,
    required this.canMutateToolset,
    required this.onToggleToolset,
    required this.remoteSession,
    required this.callbackController,
    required this.callbackDirty,
    required this.savingCallback,
    required this.callbackError,
    required this.restartNotice,
    required this.onCallbackChanged,
    required this.onDiscardCallback,
    required this.onSaveCallback,
    required this.onOpenRemoteAgents,
    required this.onSwitchToDefaultProfile,
  });

  final bool isDefaultProfile;
  final WingPluginCardsState? cards;
  final bool cardsLoading;
  final bool canMutateToolset;
  final Future<bool> Function(bool enabled) onToggleToolset;
  final RemoteAgentsSession? remoteSession;
  final TextEditingController callbackController;
  final bool callbackDirty;
  final bool savingCallback;
  final String? callbackError;
  final String? restartNotice;
  final ValueChanged<String> onCallbackChanged;
  final VoidCallback onDiscardCallback;
  final VoidCallback onSaveCallback;
  final VoidCallback? onOpenRemoteAgents;
  final VoidCallback onSwitchToDefaultProfile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final a2a = cards?.a2aTool;
    final remote = remoteSession;
    final config = remote?.config;

    return Column(
      key: const ValueKey('wing-remote-agents-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Remote agents (Host)', style: theme.textTheme.titleMedium),
        const SizedBox(height: WingSpacing.sm),
        AdminGroup(
          children: [
            CompactSwitchListTile(
              key: const ValueKey('wing-toolset-a2a'),
              title: const Text('Remote agents toolset'),
              subtitle: Text(
                a2a != null
                    ? WingCardsSetup.a2aToolset
                    : cardsLoading
                    ? '${WingCardsSetup.a2aToolset} · Checking…'
                    : '${WingCardsSetup.a2aToolset} · Not listed by Hermes yet',
                style: tokens.typography.mono.copyWith(color: tokens.muted),
              ),
              value: a2a?.enabled ?? false,
              onChanged: canMutateToolset && a2a != null
                  ? (value) => unawaited(onToggleToolset(value))
                  : null,
            ),
            if (!isDefaultProfile)
              Padding(
                key: const ValueKey('wing-remote-non-default-hint'),
                padding: const EdgeInsets.all(WingSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Host callback receiver and remote agent registry run centrally on default.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                    const SizedBox(height: WingSpacing.sm),
                    StudioButtonPress(
                      child: OutlinedButton(
                        key: const ValueKey('wing-remote-switch-to-default'),
                        onPressed: onSwitchToDefaultProfile,
                        child: const Text('Switch to default'),
                      ),
                    ),
                  ],
                ),
              ),
            if (isDefaultProfile && remote != null && !remote.pluginUnavailable)
              if (config != null)
                Padding(
                  key: const ValueKey('wing-remote-host-config'),
                  padding: const EdgeInsets.all(WingSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: WingSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          AdminStatusPill(
                            key: const ValueKey('wing-remote-receiver-pill'),
                            label: !config.receiver.ready
                                ? 'Broker unavailable'
                                : config.hasCallbackUrl
                                ? 'Push & polling ready'
                                : 'Polling ready',
                            color: config.receiver.ready
                                ? tokens.success
                                : tokens.warning,
                          ),
                          Text(
                            '${config.agents.length} configured ${config.agents.length == 1 ? 'remote agent' : 'remote agents'}',
                            key: const ValueKey('wing-remote-agent-count'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ),
                      if (!config.receiver.ready &&
                          (config.receiver.error?.isNotEmpty ?? false)) ...[
                        const SizedBox(height: WingSpacing.xs),
                        Text(
                          config.receiver.error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.warning,
                          ),
                        ),
                      ],
                      const SizedBox(height: WingSpacing.md),
                      viewportSelection(
                        TextField(
                          key: const ValueKey('wing-remote-callback-url'),
                          controller: callbackController,
                          enabled: config.writable && !savingCallback,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          style: tokens.typography.mono,
                          decoration: InputDecoration(
                            labelText: 'Callback base URL (optional)',
                            hintText: 'https://gateway.example.org',
                            helperText:
                                'Optional. Leave blank for standard A2A GetTask polling. Set an origin reaching port 8644 /a2a/notifications for instant push callbacks.',
                            helperMaxLines: 3,
                            errorText: callbackError,
                          ),
                          onChanged: onCallbackChanged,
                          selectionWidthStyle: .tight,
                        ),
                      ),
                      if (restartNotice != null) ...[
                        const SizedBox(height: WingSpacing.sm),
                        Container(
                          key: const ValueKey(
                            'wing-remote-callback-restart-notice',
                          ),
                          padding: const EdgeInsets.all(WingSpacing.sm),
                          decoration: BoxDecoration(
                            color: tokens.warning.withValues(alpha: 0.12),
                            borderRadius: WingRadius.control,
                            border: Border.all(
                              color: tokens.warning.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            restartNotice!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.onSurface,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: WingSpacing.md),
                      StudioFormActions(
                        cancelKey: const ValueKey('wing-remote-callback-cancel'),
                        confirmKey: const ValueKey('wing-remote-callback-save'),
                        onCancel: callbackDirty && !savingCallback
                            ? onDiscardCallback
                            : null,
                        onConfirm: callbackDirty &&
                                config.writable &&
                                !savingCallback
                            ? onSaveCallback
                            : null,
                        cancelLabel: 'Discard callback URL',
                        confirmLabel: 'Save callback URL',
                        busy: savingCallback,
                        progressLabel: 'Saving host callback URL',
                      ),
                      if (onOpenRemoteAgents != null) ...[
                        const SizedBox(height: WingSpacing.md),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: StudioButtonPress(
                            child: OutlinedButton(
                              key: const ValueKey(
                                'wing-remote-open-bots-remote',
                              ),
                              onPressed: onOpenRemoteAgents,
                              child: const Text('Open Agents → Remote'),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              else if (remote.loadingConfig)
                const Padding(
                  key: ValueKey('wing-remote-host-loading'),
                  padding: EdgeInsets.all(WingSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StudioSkeletonBar(height: 16, widthFactor: 0.4),
                      SizedBox(height: WingSpacing.sm),
                      StudioSkeletonBar(height: 44, widthFactor: 1.0),
                    ],
                  ),
                )
              else if (remote.configError != null)
                Padding(
                  padding: const EdgeInsets.all(WingSpacing.md),
                  child: AdminNotice.error(
                    remote.configError!,
                    retry: () => unawaited(remote.refreshConfig(explicit: true)),
                  ),
                ),
          ],
        ),
      ],
    );
  }
}

class _PluginInlineUpdateButton extends StatelessWidget {
  const _PluginInlineUpdateButton({
    super.key,
    required this.tooltip,
    required this.semanticsHint,
    required this.onTap,
    required this.onLongPress,
  });

  final String tooltip;
  final String semanticsHint;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final enabled = onTap != null || onLongPress != null;
    final foreground = theme.colorScheme.onPrimary;
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        hint: semanticsHint,
        child: StudioButtonPress(
          child: FilledButton(
            onPressed: onTap,
            onLongPress: onLongPress,
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size.square(48)),
              fixedSize: const WidgetStatePropertyAll(Size.square(48)),
              padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
              shape: const WidgetStatePropertyAll(
                RoundedRectangleBorder(borderRadius: WingRadius.control),
              ),
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled)
                    ? tokens.border
                    : tokens.accent,
              ),
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled)
                    ? tokens.muted
                    : foreground,
              ),
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? BorderSide(color: foreground, width: 2)
                    : null,
              ),
            ),
            child: const Icon(Icons.system_update_alt),
          ),
        ),
      ),
    );
  }
}

class _AppBarDualActionButton extends StatelessWidget {
  const _AppBarDualActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.semanticsHint,
    required this.onTap,
    required this.onLongPress,
  });

  final IconData icon;
  final String tooltip;
  final String semanticsHint;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null || onLongPress != null;
    final theme = Theme.of(context);
    final iconColor = enabled
        ? (theme.appBarTheme.actionsIconTheme?.color ??
              theme.appBarTheme.foregroundColor ??
              theme.colorScheme.onSurface)
        : theme.disabledColor;
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        hint: semanticsHint,
        child: StudioButtonPress(
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            onLongPress: onLongPress,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(icon, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}
