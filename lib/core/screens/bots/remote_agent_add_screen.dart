import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../models/remote_agent.dart';
import '../../models/wing_plugin.dart';
import '../../services/remote_agents_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/remote_agent_avatar.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_action_label.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/wing_app_bar.dart';
import '../administration/admin_widgets.dart'
    show AdminActionResult, adminConfirmAction;

/// Optional image picker callback returning PNG/JPEG/WebP avatar bytes (<= 45 KB).
typedef RemoteAgentAvatarPicker =
    Future<({String contentType, Uint8List bytes})?> Function();

/// Maximum avatar payload size enforced by Wing Companion's A2A avatar store.
const int remoteAgentMaxAvatarBytes = 45 * 1024;

/// Allowed MIME types for server-synced remote agent avatars.
const Set<String> remoteAgentAllowedAvatarMimeTypes = {
  'image/png',
  'image/jpeg',
  'image/webp',
};

/// Studio named swatches supported by [RemoteAgentAvatar].
const List<({String name, String label})> remoteAgentColorSwatches = [
  (name: 'teal', label: 'Teal'),
  (name: 'cyan', label: 'Cyan'),
  (name: 'blue', label: 'Blue'),
  (name: 'indigo', label: 'Indigo'),
  (name: 'violet', label: 'Violet'),
  (name: 'emerald', label: 'Emerald'),
  (name: 'amber', label: 'Amber'),
  (name: 'orange', label: 'Orange'),
  (name: 'coral', label: 'Coral'),
  (name: 'rose', label: 'Rose'),
  (name: 'slate', label: 'Slate'),
];

/// Supported shape options for [RemoteAgentAvatar].
const List<({String value, String label})> remoteAgentShapeChoices = [
  (value: 'hexagon', label: 'Rounded square'),
  (value: 'circle', label: 'Circle'),
];

final RegExp _remoteAgentNamePattern = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$',
);

/// Serializes [agent] into the host `PUT /api/plugins/wing/a2a/v1/config`
/// agent payload format, optionally including a write-only [token].
Map<String, dynamic> remoteAgentConfigToSavePayload(
  RemoteAgentConfig agent, {
  String? token,
  bool omitAvatarHash = false,
}) => {
  'agent': agent.agent,
  if (agent.url != null && agent.url!.trim().isNotEmpty) 'url': agent.url!.trim(),
  'allowed_profiles': agent.allowedProfiles,
  'appearance': {
    if (agent.appearance.shape.trim().isNotEmpty)
      'shape': agent.appearance.shape.trim(),
    if (agent.appearance.color.trim().isNotEmpty)
      'color': agent.appearance.color.trim(),
    if (!omitAvatarHash &&
        agent.appearance.avatarHash != null &&
        agent.appearance.avatarHash!.trim().isNotEmpty)
      'avatar_hash': agent.appearance.avatarHash!.trim(),
  },
  if (token != null && token.trim().isNotEmpty) 'token': token.trim(),
};

/// Validates an avatar selection against Wing Companion's 45 KB / MIME rules.
String? validateRemoteAgentAvatarSelection({
  required String contentType,
  required Uint8List bytes,
}) {
  final normalizedMime = contentType.trim().toLowerCase();
  if (!remoteAgentAllowedAvatarMimeTypes.contains(normalizedMime)) {
    return 'Choose a PNG, JPEG, or WebP image.';
  }
  if (bytes.isEmpty) {
    return 'Selected image is empty.';
  }
  if (bytes.length > remoteAgentMaxAvatarBytes) {
    return 'Avatar image must be 45 KB or smaller.';
  }
  return null;
}

/// Normalizes a callback base URL into the host A2A notification endpoint.
String remoteAgentCallbackNotificationsUrl(String callbackBaseUrl) {
  final trimmed = callbackBaseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  if (trimmed.isEmpty) return '';
  if (trimmed.endsWith('/a2a/notifications')) return trimmed;
  return '$trimmed/a2a/notifications';
}

/// Dedicated full-screen create/edit screen for a Remote A2A agent.
class RemoteAgentAddScreen extends StatefulWidget {
  const RemoteAgentAddScreen({
    super.key,
    required this.session,
    this.editingAgent,
    this.onConfigureHostCallback,
    this.onOpenDeployWing,
    this.onEnableToolsetForProfile,
    this.onPickAvatar,
  });

  final RemoteAgentsSession session;
  final RemoteAgentConfig? editingAgent;
  final VoidCallback? onConfigureHostCallback;
  final ValueChanged<String>? onOpenDeployWing;
  final Future<bool> Function(String profileName, String toolset)?
  onEnableToolsetForProfile;
  final RemoteAgentAvatarPicker? onPickAvatar;

  @override
  State<RemoteAgentAddScreen> createState() => _RemoteAgentAddScreenState();
}

class _RemoteAgentAddScreenState extends State<RemoteAgentAddScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;
  late final TextEditingController _secretController;
  final ScrollController _scrollController = ScrollController();

  late String _color;
  late String _shape;
  late Set<String> _allowedProfiles;

  bool _obscureSecret = true;
  bool _saving = false;
  bool _testing = false;
  bool _testConfirmed = false;
  Timer? _testConfirmTimer;

  String? _nameError;
  String? _urlError;
  String? _secretError;
  String? _avatarError;
  String? _formError;
  String? _testError;
  String? _testMessage;
  RemoteAgentCard? _discoveredCard;

  ({String contentType, Uint8List bytes})? _stagedAvatar;
  bool _removeExistingAvatar = false;

  /// Set after step 1 (`saveConfig`) succeeds in Create mode so retrying a
  /// failed step 2 (avatar upload or sibling `wing_a2a` activation) resumes
  /// only the remaining step(s) instead of failing duplicate-name validation.
  String? _createdAgentName;
  bool _avatarStepPending = false;
  List<String> _pendingToolsetProfiles = const [];
  RemoteAgentConfig? _savedAgentFallback;

  bool get _isEditing => widget.editingAgent != null;
  bool get _configLocked => _createdAgentName != null;

  bool get _urlChangedFromOriginal {
    final original = widget.editingAgent?.url?.trim() ?? '';
    return _isEditing && _urlController.text.trim() != original;
  }

  @override
  void initState() {
    super.initState();
    final editing = widget.editingAgent;
    _nameController = TextEditingController(text: editing?.agent ?? '');
    _urlController = TextEditingController(text: editing?.url ?? '');
    _secretController = TextEditingController();
    _color = editing?.appearance.color.trim().isNotEmpty == true
        ? editing!.appearance.color.trim()
        : 'teal';
    _shape = editing?.appearance.shape.trim().isNotEmpty == true
        ? editing!.appearance.shape.trim()
        : 'hexagon';
    _allowedProfiles = editing != null
        ? Set<String>.from(editing.allowedProfiles)
        : <String>{'default'};
    _discoveredCard = editing?.card;

    if (widget.session.config == null && !widget.session.loadingConfig) {
      unawaited(widget.session.refreshConfig(explicit: true));
    }
  }

  @override
  void dispose() {
    _testConfirmTimer?.cancel();
    _scrollController.dispose();
    _nameController.dispose();
    _urlController.dispose();
    _secretController.dispose();
    super.dispose();
  }

  void _setFormError(String message) {
    setState(() {
      _saving = false;
      _formError = message;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _scrollController.hasClients &&
          _scrollController.offset > 0) {
        _scrollController.jumpTo(0);
      }
    });
  }

  Uint8List? _effectiveAvatarBytes() {
    if (_stagedAvatar != null) return _stagedAvatar!.bytes;
    if (_removeExistingAvatar) return null;
    final editing = widget.editingAgent;
    if (editing == null) return null;
    return widget.session.avatarFor(editing.agent);
  }

  bool get _hasVisibleCustomAvatar {
    if (_stagedAvatar != null) return true;
    if (_removeExistingAvatar) return false;
    final editing = widget.editingAgent;
    if (editing == null) return false;
    return widget.session.avatarFor(editing.agent) != null ||
        (editing.appearance.avatarHash?.isNotEmpty ?? false);
  }

  List<RemoteProfileEligibility> _effectiveProfiles(
    RemoteAgentsConfigSnapshot? config,
  ) {
    final profiles = List<RemoteProfileEligibility>.of(
      config?.profiles ?? const [],
    );
    if (profiles.isEmpty) {
      profiles.add(
        const RemoteProfileEligibility(
          profile: 'default',
          wingInstalled: true,
        ),
      );
    }
    final seen = {for (final p in profiles) p.profile};
    for (final selected in _allowedProfiles) {
      if (!seen.contains(selected)) {
        profiles.add(
          RemoteProfileEligibility(profile: selected, wingInstalled: true),
        );
      }
    }
    return profiles;
  }

  String? _validateUrl(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return 'Enter the A2A agent URL.';
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.trim().isEmpty) {
      return 'Enter a valid http:// or https:// URL.';
    }
    return null;
  }

  Future<void> _pickAvatar() async {
    final picker = widget.onPickAvatar;
    if (picker == null || _saving) return;
    setState(() => _avatarError = null);
    final picked = await picker();
    if (!mounted || picked == null) return;
    final problem = validateRemoteAgentAvatarSelection(
      contentType: picked.contentType,
      bytes: picked.bytes,
    );
    if (problem != null) {
      setState(() => _avatarError = problem);
      return;
    }
    setState(() {
      _stagedAvatar = picked;
      _removeExistingAvatar = false;
      _avatarError = null;
      if (_createdAgentName != null) {
        _avatarStepPending = true;
      }
    });
  }

  void _clearAvatar() {
    if (_saving) return;
    setState(() {
      _stagedAvatar = null;
      _removeExistingAvatar = true;
      _avatarError = null;
      if (_createdAgentName != null) {
        _avatarStepPending = false;
      }
    });
  }

  Future<void> _runTestConnection() async {
    if (_testing || _saving) return;
    final url = _urlController.text.trim();
    final urlError = _validateUrl(url);
    final agentName = _nameController.text.trim();
    final secret = _secretController.text.trim();

    if (urlError != null) {
      setState(() {
        _urlError = urlError;
        _testError = null;
      });
      return;
    }
    if (_urlChangedFromOriginal && secret.isEmpty) {
      setState(() {
        _secretError = 'Enter a fresh shared secret when changing the agent URL.';
        _testError = null;
      });
      return;
    }

    _testConfirmTimer?.cancel();
    setState(() {
      _testing = true;
      _testConfirmed = false;
      _testError = null;
      _testMessage = null;
      _urlError = null;
    });

    try {
      final result = await widget.session.testConnection(
        agent: agentName.isEmpty ? 'remote-agent' : agentName,
        url: url,
        token: secret,
      );
      if (!mounted) return;
      if (result.ok) {
        setState(() {
          _testing = false;
          _testConfirmed = true;
          _testError = null;
          _testMessage = result.message.isNotEmpty
              ? result.message
              : 'Connection verified.';
          if (result.card != null) {
            _discoveredCard = result.card;
          }
        });
        _testConfirmTimer = Timer(studioCheckConfirmationDuration, () {
          if (mounted) setState(() => _testConfirmed = false);
        });
      } else {
        setState(() {
          _testing = false;
          _testConfirmed = false;
          _testMessage = null;
          _testError = result.message.isNotEmpty
              ? result.message
              : 'Connection test failed.';
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testConfirmed = false;
        _testMessage = null;
        _testError = 'Connection test failed: $error';
      });
    }
  }

  List<Map<String, dynamic>> _buildSaveAgentsPayload(
    RemoteAgentsConfigSnapshot config, {
    required String agentName,
    required RemoteAgentConfig nextAgent,
    required String secret,
  }) {
    final nextAgentsPayload = <Map<String, dynamic>>[];
    var replaced = false;
    for (final existing in config.agents) {
      if (_isEditing && existing.agent == agentName) {
        nextAgentsPayload.add(
          remoteAgentConfigToSavePayload(
            nextAgent,
            token: secret.isNotEmpty ? secret : null,
            omitAvatarHash: _removeExistingAvatar,
          ),
        );
        replaced = true;
      } else {
        nextAgentsPayload.add(remoteAgentConfigToSavePayload(existing));
      }
    }
    if (!replaced) {
      nextAgentsPayload.add(
        remoteAgentConfigToSavePayload(
          nextAgent,
          token: secret.isNotEmpty ? secret : null,
          omitAvatarHash: _removeExistingAvatar,
        ),
      );
    }
    return nextAgentsPayload;
  }

  Future<void> _resumePendingSteps({
    required String agentName,
    required RemoteAgentConfig fallbackAgent,
    required bool deleteExistingAvatar,
  }) async {
    if (_avatarStepPending && _stagedAvatar != null) {
      final uploaded = await widget.session.uploadAvatar(
        agentName,
        contentType: _stagedAvatar!.contentType,
        bytes: _stagedAvatar!.bytes,
      );
      if (!mounted) return;
      if (uploaded == null) {
        _setFormError(
          widget.session.saveError ??
              'Remote agent was saved, but uploading the avatar failed.',
        );
        return;
      }
      _avatarStepPending = false;
      _stagedAvatar = null;
    } else if (deleteExistingAvatar) {
      final deleted = await widget.session.deleteAvatar(agentName);
      if (!mounted) return;
      if (deleted == null) {
        _setFormError(
          widget.session.saveError ??
              'Remote agent was saved, but removing the avatar failed.',
        );
        return;
      }
      _removeExistingAvatar = false;
    }

    final enableToolset = widget.onEnableToolsetForProfile;
    if (enableToolset != null && _pendingToolsetProfiles.isNotEmpty) {
      final failedProfiles = <String>[];
      for (final profile in _pendingToolsetProfiles) {
        try {
          final ok = await enableToolset(profile, WingCardsSetup.a2aToolset);
          if (!ok) failedProfiles.add(profile);
        } catch (_) {
          failedProfiles.add(profile);
        }
        if (!mounted) return;
      }
      _pendingToolsetProfiles = failedProfiles;
      if (failedProfiles.isNotEmpty) {
        _setFormError(
          'Saved $agentName on default, but wing_a2a could not be enabled on ${failedProfiles.join(', ')}.',
        );
        return;
      }
    }

    final latestAgents = widget.session.config?.agents ?? const [];
    final updatedAgent = latestAgents
        .where((item) => item.agent == agentName)
        .firstOrNull;
    Navigator.of(context).pop(updatedAgent ?? fallbackAgent);
  }

  Future<void> _save() async {
    if (_saving) return;

    // If step 1 already succeeded in Create mode, resume only the failed step(s)
    // without re-running duplicate-name validation or saveConfig.
    if (_createdAgentName case final createdName?) {
      setState(() {
        _saving = true;
        _formError = null;
      });
      final fallback =
          _savedAgentFallback ??
          widget.session.config?.agents
              .where((item) => item.agent == createdName)
              .firstOrNull ??
          RemoteAgentConfig(agent: createdName);
      await _resumePendingSteps(
        agentName: createdName,
        fallbackAgent: fallback,
        deleteExistingAvatar: false,
      );
      return;
    }

    final config = widget.session.config;
    if (config == null) {
      setState(() {
        _formError =
            'Host remote-agent configuration is not loaded yet. Refresh and retry.';
      });
      return;
    }
    if (!config.writable) {
      setState(() {
        _formError =
            'Remote agent changes must be saved on the default host profile.';
      });
      return;
    }

    final agentName = _isEditing
        ? widget.editingAgent!.agent
        : _nameController.text.trim();
    final url = _urlController.text.trim();
    final secret = _secretController.text.trim();

    String? nameError;
    if (!_isEditing) {
      if (agentName.isEmpty) {
        nameError = 'Enter an agent name.';
      } else if (!_remoteAgentNamePattern.hasMatch(agentName)) {
        nameError =
            'Use letters, numbers, hyphens, underscores, or dots (starting with a letter or number).';
      } else if (config.agents.any((existing) => existing.agent == agentName)) {
        nameError = 'A remote agent named "$agentName" already exists.';
      }
    }

    final urlError = _validateUrl(url);

    String? secretError;
    if (!_isEditing && secret.isEmpty) {
      secretError = 'Enter the shared secret for this remote agent.';
    } else if (_urlChangedFromOriginal && secret.isEmpty) {
      secretError = 'Enter a fresh shared secret when changing the agent URL.';
    }

    if (nameError != null || urlError != null || secretError != null) {
      setState(() {
        _nameError = nameError;
        _urlError = urlError;
        _secretError = secretError;
        _formError = null;
      });
      return;
    }

    final profiles = _effectiveProfiles(config);
    final eligibleNames = {
      for (final p in profiles)
        if (p.wingInstalled) p.profile,
    };
    final orderedAllowed = [
      for (final p in profiles)
        if (p.wingInstalled && _allowedProfiles.contains(p.profile)) p.profile,
      for (final extra in _allowedProfiles)
        if (!profiles.any((p) => p.profile == extra) &&
            eligibleNames.contains(extra))
          extra,
    ];

    final existingAvatarHash = widget.editingAgent?.appearance.avatarHash;
    final nextAgent = RemoteAgentConfig(
      agent: agentName,
      url: url,
      hasSecret: secret.isNotEmpty || (widget.editingAgent?.hasSecret ?? false),
      allowedProfiles: orderedAllowed,
      appearance: RemoteAgentAppearance(
        shape: _shape,
        color: _color,
        avatarHash: _removeExistingAvatar ? null : existingAvatarHash,
      ),
      card: _discoveredCard ?? widget.editingAgent?.card,
    );

    final previouslyAllowed = Set<String>.from(
      widget.editingAgent?.allowedProfiles ?? const [],
    );
    final newlyAddedProfiles = [
      for (final profile in orderedAllowed)
        if (!previouslyAllowed.contains(profile)) profile,
    ];

    final activePendingCount = _isEditing
        ? widget.session
              .delegationsForAgent(agentName)
              .where(
                (row) =>
                    row.isWorking || row.needsInput || row.isUnknownOutcome,
              )
              .length
        : 0;

    RemoteAgentsConfigSnapshot? saved;
    if (_isEditing && secret.isNotEmpty && activePendingCount > 0) {
      setState(() {
        _nameError = null;
        _urlError = null;
        _secretError = null;
        _formError = null;
      });
      saved = await adminConfirmAction<RemoteAgentsConfigSnapshot>(
        context,
        'Rotate shared secret for $agentName?',
        '$agentName has $activePendingCount active '
        '${activePendingCount == 1 ? 'delegation' : 'delegations'} pending. '
        'Rotating the shared secret stops accepting callbacks signed with the '
        'previous secret for in-flight tasks.',
        action: 'Rotate secret and save',
        actionIcon: Icons.vpn_key_outlined,
        destructive: true,
        progressLabel: 'Rotating secret for $agentName',
        onConfirm: () async {
          final latestConfig = widget.session.config ?? config;
          final payload = _buildSaveAgentsPayload(
            latestConfig,
            agentName: agentName,
            nextAgent: nextAgent,
            secret: secret,
          );
          final updated = await widget.session.saveConfig(
            revision: latestConfig.revision,
            callbackBaseUrl: latestConfig.callbackBaseUrl,
            agents: payload,
          );
          if (updated == null) {
            return AdminActionResult.failed(
              widget.session.saveError ?? 'Remote agent could not be saved.',
            );
          }
          return AdminActionResult.completed(updated);
        },
      );
      if (!mounted || saved == null) return;
      _secretController.clear();
      setState(() => _saving = true);
    } else {
      final nextAgentsPayload = _buildSaveAgentsPayload(
        config,
        agentName: agentName,
        nextAgent: nextAgent,
        secret: secret,
      );
      setState(() {
        _saving = true;
        _nameError = null;
        _urlError = null;
        _secretError = null;
        _formError = null;
      });
      saved = await widget.session.saveConfig(
        revision: config.revision,
        callbackBaseUrl: config.callbackBaseUrl,
        agents: nextAgentsPayload,
      );
      if (!mounted) return;
      if (saved == null) {
        _setFormError(
          widget.session.saveError ?? 'Remote agent could not be saved.',
        );
        return;
      }
    }

    if (!_isEditing) {
      _createdAgentName = agentName;
    }
    _savedAgentFallback = nextAgent;
    _avatarStepPending = _stagedAvatar != null;
    _pendingToolsetProfiles = List<String>.of(newlyAddedProfiles);

    await _resumePendingSteps(
      agentName: agentName,
      fallbackAgent: nextAgent,
      deleteExistingAvatar:
          _removeExistingAvatar && (existingAvatarHash?.isNotEmpty ?? false),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final theme = Theme.of(context);
      final tokens = WingTokens.of(context);
      final config = widget.session.config;
      final profiles = _effectiveProfiles(config);
      final avatarBytes = _effectiveAvatarBytes();
      final previewName = _nameController.text.trim().isEmpty
          ? (widget.editingAgent?.agent ?? 'ra')
          : _nameController.text.trim();

      return PopScope(
        canPop: !_saving,
        child: Scaffold(
          appBar: WingAppBar(
            context: context,
            title: Text(
              _isEditing ? 'Edit remote agent' : 'New remote agent',
            ),
          ),
          bottomNavigationBar: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.raised,
              border: Border(top: BorderSide(color: tokens.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  WingSpacing.lg,
                  WingSpacing.sm,
                  WingSpacing.lg,
                  WingSpacing.sm + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: StudioFormActions(
                  cancelKey: const ValueKey('remote-agent-form-cancel'),
                  confirmKey: const ValueKey('remote-agent-form-confirm'),
                  onCancel: _saving ? null : () => Navigator.maybePop(context),
                  onConfirm: _saving ? null : _save,
                  confirmLabel: _configLocked
                      ? 'Retry remaining steps'
                      : _isEditing
                      ? 'Save remote agent'
                      : 'Create remote agent',
                  busy: _saving,
                  progressLabel: _configLocked
                      ? 'Retrying remaining steps'
                      : _isEditing
                      ? 'Saving remote agent'
                      : 'Creating remote agent',
                ),
              ),
            ),
          ),
          body: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.all(WingSpacing.lg),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              _buildCallbackBanner(context, config),
              if (_formError != null) ...[
                const SizedBox(height: WingSpacing.md),
                StudioError(
                  _formError!,
                  key: const ValueKey('remote-agent-form-error'),
                ),
              ],
              const SizedBox(height: WingSpacing.lg),
              Text('Identity & appearance', style: theme.textTheme.titleMedium),
              const SizedBox(height: WingSpacing.sm),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(WingSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildAvatarAndNameRow(
                        context,
                        previewName: previewName,
                        avatarBytes: avatarBytes,
                      ),
                      const SizedBox(height: WingSpacing.md),
                      Text('Color', style: theme.textTheme.labelMedium),
                      const SizedBox(height: WingSpacing.xs),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final swatch in remoteAgentColorSwatches)
                            _buildColorSwatch(context, swatch),
                        ],
                      ),
                      const SizedBox(height: WingSpacing.md),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Shape & image',
                              style: theme.textTheme.labelMedium,
                            ),
                          ),
                          if (widget.onPickAvatar != null)
                            StudioButtonPress(
                              child: IconButton(
                                key: const ValueKey(
                                  'remote-agent-upload-avatar',
                                ),
                                tooltip: 'Upload avatar',
                                onPressed: _saving ? null : _pickAvatar,
                                icon: const Icon(Icons.upload_outlined),
                              ),
                            ),
                          if (_hasVisibleCustomAvatar)
                            StudioButtonPress(
                              child: IconButton(
                                key: const ValueKey(
                                  'remote-agent-remove-avatar',
                                ),
                                tooltip: 'Remove avatar',
                                onPressed: _saving ? null : _clearAvatar,
                                icon: const Icon(
                                  Icons.image_not_supported_outlined,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: WingSpacing.xs),
                      Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: WingSpacing.xs,
                        children: [
                          for (final choice in remoteAgentShapeChoices)
                            Semantics(
                              selected: _shape == choice.value,
                              child: StudioButtonPress(
                                child: IconButton(
                                  key: ValueKey(
                                    'remote-agent-shape-${choice.value}',
                                  ),
                                  tooltip: choice.label,
                                  isSelected: _shape == choice.value,
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size.square(48),
                                    backgroundColor: _shape == choice.value
                                        ? theme.colorScheme.primaryContainer
                                        : null,
                                  ),
                                  onPressed: _saving || _configLocked
                                      ? null
                                      : () =>
                                            setState(() => _shape = choice.value),
                                  icon: RemoteAgentAvatar(
                                    name: previewName,
                                    color: _color,
                                    shape: choice.value,
                                    size: 28,
                                    badgeSurfaceColor: _shape == choice.value
                                        ? theme.colorScheme.primaryContainer
                                        : tokens.raised,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (widget.onPickAvatar != null) ...[
                        const SizedBox(height: WingSpacing.xs),
                        Text(
                          'Optional custom avatar: PNG, JPEG, or WebP up to 45 KB.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (_avatarError != null) ...[
                        const SizedBox(height: WingSpacing.sm),
                        StudioError(_avatarError!),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: WingSpacing.lg),
              Text('A2A connection', style: theme.textTheme.titleMedium),
              const SizedBox(height: WingSpacing.sm),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(WingSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      viewportSelection(
                        TextField(
                          key: const ValueKey('remote-agent-url-field'),
                          controller: _urlController,
                          enabled: !_saving && !_configLocked,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          style: tokens.typography.mono,
                          decoration: InputDecoration(
                            labelText: 'A2A agent URL',
                            hintText: 'https://pi-sre.internal:9000',
                            errorText: _urlError,
                          ),
                          onChanged: (_) {
                            setState(() {
                              _urlError = null;
                              if (_urlChangedFromOriginal &&
                                  _secretController.text.trim().isEmpty) {
                                _secretError =
                                    'Enter a fresh shared secret when changing the agent URL.';
                              } else if (!_urlChangedFromOriginal &&
                                  _secretError ==
                                      'Enter a fresh shared secret when changing the agent URL.') {
                                _secretError = null;
                              }
                            });
                          },
                          selectionWidthStyle: .tight,
                        ),
                      ),
                      const SizedBox(height: WingSpacing.md),
                      viewportSelection(
                        TextField(
                          key: const ValueKey('remote-agent-secret-field'),
                          controller: _secretController,
                          enabled: !_saving && !_configLocked,
                          obscureText: _obscureSecret,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            labelText: 'Shared secret',
                            helperText: _isEditing
                                ? _urlChangedFromOriginal
                                      ? 'URL changed — a fresh shared secret is required.'
                                      : 'Write-only. Leave blank to keep the secret stored in default .env.'
                                : 'Write-only. Stored in default .env and never returned in config.',
                            helperMaxLines: 3,
                            errorText: _secretError,
                            errorMaxLines: 3,
                            suffixIcon: StudioButtonPress(
                              child: IconButton(
                                tooltip: _obscureSecret
                                    ? 'Show shared secret'
                                    : 'Hide shared secret',
                                onPressed: _saving
                                    ? null
                                    : () => setState(
                                        () => _obscureSecret = !_obscureSecret,
                                      ),
                                icon: Icon(
                                  _obscureSecret
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                              ),
                            ),
                          ),
                          onChanged: (_) {
                            if (_secretError != null) {
                              setState(() => _secretError = null);
                            }
                          },
                          selectionWidthStyle: .tight,
                        ),
                      ),
                      const SizedBox(height: WingSpacing.md),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: StudioButtonPress(
                          child: OutlinedButton(
                            key: const ValueKey('remote-agent-test-button'),
                            onPressed: _testing || _saving
                                ? null
                                : _runTestConnection,
                            child: StudioActionLabel(
                              'Test connection',
                              busy: _testing,
                              confirmed: _testConfirmed,
                            ),
                          ),
                        ),
                      ),
                      if (_testError != null) ...[
                        const SizedBox(height: WingSpacing.md),
                        StudioError(
                          _testError!,
                          key: const ValueKey('remote-agent-test-error'),
                        ),
                      ],
                      if (_testMessage != null || _discoveredCard != null) ...[
                        const SizedBox(height: WingSpacing.md),
                        _DiscoveredAgentCardPreview(
                          key: const ValueKey('remote-agent-test-result'),
                          message: _testMessage,
                          card: _discoveredCard,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: WingSpacing.lg),
              Text('Profile access', style: theme.textTheme.titleMedium),
              const SizedBox(height: WingSpacing.xs),
              Text(
                'Choose which local profiles can delegate to this remote agent.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: WingSpacing.sm),
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < profiles.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      _buildProfileAccessRow(context, profiles[i]),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: WingSpacing.xl),
            ],
          ),
        ),
      );
    },
  );

  Widget _buildCallbackBanner(
    BuildContext context,
    RemoteAgentsConfigSnapshot? config,
  ) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final callbackUrl = config == null
        ? ''
        : remoteAgentCallbackNotificationsUrl(config.callbackBaseUrl);
    final hasCallback = callbackUrl.isNotEmpty;

    if (hasCallback) {
      final ready = config!.receiver.ready;
      final accent = ready ? tokens.success : tokens.warning;
      return Card(
        key: const ValueKey('remote-agent-callback-banner'),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: WingRadius.card,
          side: BorderSide(color: accent.withValues(alpha: 0.45)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(WingSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                ready
                    ? Icons.check_circle_outline
                    : Icons.warning_amber_rounded,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: WingSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Callbacks → $callbackUrl',
                      style: tokens.typography.mono.copyWith(
                        color: tokens.onSurface,
                      ),
                    ),
                    if (!ready && config.receiver.error != null) ...[
                      const SizedBox(height: WingSpacing.xs),
                      Text(
                        config.receiver.error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.warning,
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
    }

    return Card(
      key: const ValueKey('remote-agent-callback-warning'),
      margin: EdgeInsets.zero,
      color: tokens.warning.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.warning.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: tokens.warning,
                ),
                const SizedBox(width: WingSpacing.sm),
                Expanded(
                  child: Text(
                    'Host callback URL is not set on default yet. Configure it so remote agents can deliver async reports.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            if (widget.onConfigureHostCallback != null) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioButtonPress(
                child: OutlinedButton(
                  key: const ValueKey('remote-agent-configure-callback'),
                  onPressed: _saving ? null : widget.onConfigureHostCallback,
                  child: const Text('Configure host callback'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAvatarAndNameRow(
    BuildContext context, {
    required String previewName,
    required Uint8List? avatarBytes,
  }) {
    final tokens = WingTokens.of(context);
    final avatar = RemoteAgentAvatar(
      key: const ValueKey('remote-agent-live-avatar'),
      name: previewName,
      color: _color,
      shape: _shape,
      imageBytes: avatarBytes,
      size: 56,
      badgeSurfaceColor: tokens.raised,
    );
    final nameField = viewportSelection(
      TextField(
        key: const ValueKey('remote-agent-name-field'),
        controller: _nameController,
        enabled: !_saving && !_isEditing && !_configLocked,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: 'Agent name',
          hintText: 'pi-sre',
          helperText: _isEditing || _configLocked
              ? 'Agent ID is fixed after creation.'
              : 'Used for @mentions and default .env secret key.',
          helperMaxLines: 3,
          errorText: _nameError,
          errorMaxLines: 3,
        ),
        onChanged: (_) => setState(() => _nameError = null),
        selectionWidthStyle: .tight,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 320 ||
            MediaQuery.textScalerOf(context).scale(16) > 22;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              avatar,
              const SizedBox(height: WingSpacing.md),
              nameField,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: avatar,
            ),
            const SizedBox(width: WingSpacing.md),
            Expanded(child: nameField),
          ],
        );
      },
    );
  }

  Widget _buildColorSwatch(
    BuildContext context,
    ({String name, String label}) swatch,
  ) {
    final swatchColor = RemoteAgentAvatar.resolveColor(swatch.name, swatch.name);
    final selected = _color.toLowerCase() == swatch.name;
    return Semantics(
      selected: selected,
      child: StudioButtonPress(
        child: IconButton(
          key: ValueKey('remote-agent-color-${swatch.name}'),
          tooltip: swatch.label,
          isSelected: selected,
          onPressed: _saving || _configLocked
              ? null
              : () => setState(() => _color = swatch.name),
          icon: Icon(Icons.circle, color: swatchColor, size: 28),
          selectedIcon: Stack(
            alignment: Alignment.center,
            children: [
              Icon(Icons.circle, color: swatchColor, size: 28),
              Icon(
                Icons.check,
                size: 16,
                color: swatchColor.computeLuminance() > 0.4
                    ? Colors.black
                    : Colors.white,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileAccessRow(
    BuildContext context,
    RemoteProfileEligibility eligibility,
  ) {
    final profile = eligibility.profile;
    if (eligibility.wingInstalled) {
      final enabled = _allowedProfiles.contains(profile);
      return CompactSwitchListTile(
        key: ValueKey('remote-agent-profile-$profile'),
        title: Text(profile),
        subtitle: Text(
          profile == 'default'
              ? 'Host broker profile · Will enable wing_a2a'
              : 'Will enable wing_a2a',
        ),
        value: enabled,
        onChanged: _saving || _configLocked
            ? null
            : (next) => setState(() {
                if (next) {
                  _allowedProfiles.add(profile);
                } else {
                  _allowedProfiles.remove(profile);
                }
              }),
      );
    }

    return ListTile(
      key: ValueKey('remote-agent-profile-$profile'),
      minTileHeight: 56,
      title: Text(profile),
      subtitle: const Text('Install Wing Companion first'),
      trailing: widget.onOpenDeployWing == null
          ? null
          : StudioButtonPress(
              child: OutlinedButton(
                key: ValueKey('remote-agent-deploy-$profile'),
                onPressed: _saving
                    ? null
                    : () => widget.onOpenDeployWing!(profile),
                child: const Text('Deploy'),
              ),
            ),
    );
  }
}

class _DiscoveredAgentCardPreview extends StatelessWidget {
  const _DiscoveredAgentCardPreview({
    super.key,
    required this.message,
    required this.card,
  });

  final String? message;
  final RemoteAgentCard? card;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(WingSpacing.md),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.success.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message != null && message!.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 16,
                  color: tokens.success,
                ),
                const SizedBox(width: WingSpacing.xs),
                Expanded(
                  child: Text(
                    message!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          if (card != null) ...[
            if (message != null && message!.isNotEmpty)
              const SizedBox(height: WingSpacing.sm),
            if (card!.name.isNotEmpty)
              Text(
                card!.name,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (card!.description.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(card!.description, style: theme.textTheme.bodySmall),
            ],
            if (card!.skills.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.sm),
              Wrap(
                spacing: WingSpacing.xs,
                runSpacing: WingSpacing.xs,
                children: [
                  for (final skill in card!.skills)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: WingSpacing.sm,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.raised,
                        borderRadius: WingRadius.control,
                        border: Border.all(color: tokens.border),
                      ),
                      child: Text(
                        skill,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.onSurface,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}
