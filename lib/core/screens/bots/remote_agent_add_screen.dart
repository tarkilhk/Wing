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

/// Optional image picker callback returning PNG/JPEG/WebP avatar bytes (<= 45 KB).
typedef RemoteAgentAvatarPicker =
    Future<({String contentType, Uint8List bytes})?> Function();

/// Maximum avatar payload size enforced by Wing Companion's A2A avatar store.
const int remoteAgentMaxAvatarBytes = RemoteAgentsSession.maxAvatarBytes;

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

/// Validates a remote A2A agent slug name against Wing Companion's rules.
String? validateRemoteAgentName(
  String value, {
  Iterable<String> existingNames = const [],
  String? currentName,
}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return 'Enter an agent name.';
  if (!_remoteAgentNamePattern.hasMatch(trimmed)) {
    return 'Use letters, numbers, hyphens, underscores, or dots (starting with a letter or number).';
  }
  if (trimmed != currentName &&
      existingNames.any((existing) => existing == trimmed)) {
    return 'A remote agent named "$trimmed" already exists.';
  }
  return null;
}

/// Validates an A2A remote agent endpoint URL.
String? validateRemoteAgentUrl(String value) {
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

/// Serializes [agent] into the host `PUT /api/plugins/wing/a2a/v1/config`
/// agent payload format, optionally including a write-only [token].
Map<String, dynamic> remoteAgentConfigToSavePayload(
  RemoteAgentConfig agent, {
  String? token,
  bool clearToken = false,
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
  if (clearToken) 'clear_token': true,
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

/// Formats an avatar picker/preparation failure into a concise user message.
String formatRemoteAgentAvatarError(Object error) {
  if (error is StateError && error.message.trim().isNotEmpty) {
    return error.message.trim();
  }
  if (error is FormatException && error.message.trim().isNotEmpty) {
    return error.message.trim();
  }
  return 'Avatar image could not be prepared. Choose a PNG, JPEG, or WebP image.';
}

/// Normalizes a callback base URL into the host A2A notification endpoint.
String remoteAgentCallbackNotificationsUrl(String callbackBaseUrl) {
  final trimmed = callbackBaseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  if (trimmed.isEmpty) return '';
  if (trimmed.endsWith('/a2a/notifications')) return trimmed;
  return '$trimmed/a2a/notifications';
}

/// Dedicated full-screen create screen for a new Remote A2A agent.
///
/// Editing existing remote agents lives directly on [RemoteAgentDetailScreen].
class RemoteAgentAddScreen extends StatefulWidget {
  const RemoteAgentAddScreen({
    super.key,
    required this.session,
    this.onConfigureHostCallback,
    this.onOpenDeployWing,
    this.onEnableToolsetForProfile,
    this.onPickAvatar,
  });

  final RemoteAgentsSession session;
  final VoidCallback? onConfigureHostCallback;
  final ValueChanged<String>? onOpenDeployWing;
  final Future<bool> Function(String profileName, String toolset)?
  onEnableToolsetForProfile;
  final RemoteAgentAvatarPicker? onPickAvatar;

  @override
  State<RemoteAgentAddScreen> createState() => _RemoteAgentAddScreenState();
}

class _RemoteAgentAddScreenState extends State<RemoteAgentAddScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _secretController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String _color = 'teal';
  String _shape = 'hexagon';
  final Set<String> _allowedProfiles = <String>{'default'};

  bool _obscureSecret = true;
  bool _preparingAvatar = false;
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

  /// Set after step 1 (`saveConfig`) succeeds so retrying a failed step 2
  /// (avatar upload or sibling `wing_a2a` activation) resumes only the
  /// remaining step(s) instead of failing duplicate-name validation.
  String? _createdAgentName;
  bool _avatarStepPending = false;
  List<String> _pendingToolsetProfiles = const [];
  RemoteAgentConfig? _savedAgentFallback;

  bool get _configLocked => _createdAgentName != null;

  @override
  void initState() {
    super.initState();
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

  Future<void> _pickAvatar() async {
    if (_saving || _preparingAvatar) return;
    final picker = widget.onPickAvatar ?? widget.session.pickAvatar;
    setState(() {
      _preparingAvatar = true;
      _avatarError = null;
    });
    ({String contentType, Uint8List bytes})? picked;
    try {
      picked = await picker();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _preparingAvatar = false;
        _avatarError = formatRemoteAgentAvatarError(error);
      });
      return;
    }
    if (!mounted) return;
    if (picked == null) {
      setState(() => _preparingAvatar = false);
      return;
    }
    final problem = validateRemoteAgentAvatarSelection(
      contentType: picked.contentType,
      bytes: picked.bytes,
    );
    if (problem != null) {
      setState(() {
        _preparingAvatar = false;
        _avatarError = problem;
      });
      return;
    }
    setState(() {
      _preparingAvatar = false;
      _stagedAvatar = picked;
      _avatarError = null;
      if (_createdAgentName != null) {
        _avatarStepPending = true;
      }
    });
  }

  void _clearAvatar() {
    if (_saving || _preparingAvatar) return;
    setState(() {
      _stagedAvatar = null;
      _avatarError = null;
      if (_createdAgentName != null) {
        _avatarStepPending = false;
      }
    });
  }

  Future<void> _runTestConnection() async {
    if (_testing || _saving) return;
    final url = _urlController.text.trim();
    final urlError = validateRemoteAgentUrl(url);
    final agentName = _nameController.text.trim();
    final secret = _secretController.text.trim();

    if (urlError != null) {
      setState(() {
        _urlError = urlError;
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

  Future<void> _resumePendingSteps({
    required String agentName,
    required RemoteAgentConfig fallbackAgent,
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
    if (_saving || _preparingAvatar) return;

    // If step 1 already succeeded, resume only the failed step(s) without
    // re-running duplicate-name validation or saveConfig.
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

    final agentName = _nameController.text.trim();
    final url = _urlController.text.trim();
    final secret = _secretController.text.trim();

    final nameError = validateRemoteAgentName(
      agentName,
      existingNames: config.agents.map((existing) => existing.agent),
    );

    final urlError = validateRemoteAgentUrl(url);

    if (nameError != null || urlError != null) {
      setState(() {
        _nameError = nameError;
        _urlError = urlError;
        _secretError = null;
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

    final nextAgent = RemoteAgentConfig(
      agent: agentName,
      url: url,
      hasSecret: true,
      allowedProfiles: orderedAllowed,
      appearance: RemoteAgentAppearance(
        shape: _shape,
        color: _color,
      ),
      card: _discoveredCard,
    );

    final nextAgentsPayload = [
      for (final existing in config.agents)
        remoteAgentConfigToSavePayload(existing),
      remoteAgentConfigToSavePayload(nextAgent, token: secret),
    ];

    setState(() {
      _saving = true;
      _nameError = null;
      _urlError = null;
      _secretError = null;
      _formError = null;
    });

    final saved = await widget.session.saveConfig(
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

    _createdAgentName = agentName;
    _savedAgentFallback = nextAgent;
    _avatarStepPending = _stagedAvatar != null;
    _pendingToolsetProfiles = List<String>.of(orderedAllowed);

    await _resumePendingSteps(
      agentName: agentName,
      fallbackAgent: nextAgent,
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
      final avatarBytes = _stagedAvatar?.bytes;
      final previewName = _nameController.text.trim().isEmpty
          ? 'ra'
          : _nameController.text.trim();

      return PopScope(
        canPop: !_saving,
        child: Scaffold(
          appBar: WingAppBar(
            context: context,
            title: const Text('New remote agent'),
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
                  onConfirm: _saving || _preparingAvatar ? null : _save,
                  confirmLabel: _configLocked
                      ? 'Retry remaining steps'
                      : 'Create remote agent',
                  busy: _saving,
                  progressLabel: _configLocked
                      ? 'Retrying remaining steps'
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
                          StudioButtonPress(
                            child: IconButton(
                              key: const ValueKey(
                                'remote-agent-upload-avatar',
                              ),
                              tooltip: 'Upload avatar',
                              onPressed: _saving || _preparingAvatar
                                  ? null
                                  : _pickAvatar,
                              icon: const Icon(Icons.upload_outlined),
                            ),
                          ),
                          if (_stagedAvatar != null)
                            StudioButtonPress(
                              child: IconButton(
                                key: const ValueKey(
                                  'remote-agent-remove-avatar',
                                ),
                                tooltip: 'Remove avatar',
                                onPressed: _saving || _preparingAvatar
                                    ? null
                                    : _clearAvatar,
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
                                    imageBytes: avatarBytes,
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
                      const SizedBox(height: WingSpacing.xs),
                      Text(
                        'PNG, JPEG, or WebP. Resized automatically to fit.',
                        style: theme.textTheme.bodySmall,
                      ),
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
                            hintText: 'https://agent.example.org',
                            errorText: _urlError,
                          ),
                          onChanged: (_) {
                            if (_urlError != null) {
                              setState(() => _urlError = null);
                            }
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
                            labelText: 'Bearer token (optional)',
                            helperText:
                                'Optional. Leave blank for open or local A2A peers. Stored write-only in default .env.',
                            helperMaxLines: 3,
                            errorText: _secretError,
                            errorMaxLines: 3,
                            suffixIcon: StudioButtonPress(
                              child: IconButton(
                                tooltip: _obscureSecret
                                    ? 'Show bearer token'
                                    : 'Hide bearer token',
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
                        StudioTestFeedback(
                          key: const ValueKey('remote-agent-test-error'),
                          tone: StudioTestFeedbackTone.error,
                          message: _testError!,
                        ),
                      ],
                      if (_testMessage != null || _discoveredCard != null) ...[
                        const SizedBox(height: WingSpacing.md),
                        _DiscoveredAgentCardPreview(
                          key: const ValueKey('remote-agent-test-result'),
                          message: _testMessage,
                          card: _discoveredCard,
                          hostHasCallback: config?.hasCallbackUrl ?? false,
                          receiverReady: config?.receiver.isPushReady ?? false,
                          onConfigureHostCallback: widget.onConfigureHostCallback,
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
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.border),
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
                  Icons.sync_outlined,
                  size: 18,
                  color: tokens.muted,
                ),
                const SizedBox(width: WingSpacing.sm),
                Expanded(
                  child: Text(
                    'Using standard A2A polling. Configure an optional host callback URL on default to enable instant push notifications.',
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
    final canPick = !_saving && !_preparingAvatar;
    final avatar = Tooltip(
      message: 'Upload avatar',
      child: StudioButtonPress(
        child: Semantics(
          button: true,
          enabled: canPick,
          label: 'Upload avatar',
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: canPick ? _pickAvatar : null,
            child: RemoteAgentAvatar(
              key: const ValueKey('remote-agent-live-avatar'),
              name: previewName,
              color: _color,
              shape: _shape,
              imageBytes: avatarBytes,
              size: 56,
              badgeSurfaceColor: tokens.raised,
            ),
          ),
        ),
      ),
    );
    final nameField = viewportSelection(
      TextField(
        key: const ValueKey('remote-agent-name-field'),
        controller: _nameController,
        enabled: !_saving && !_configLocked,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: 'Agent name',
          hintText: 'researcher',
          helperText: _configLocked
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

/// Shared delivery-scenario banner showing the resolved A2A async mode
/// (Instant push / Push available · Callback not set / Auto-check / Sync only).
class RemoteDeliveryScenarioBanner extends StatelessWidget {
  const RemoteDeliveryScenarioBanner({
    super.key,
    required this.card,
    required this.hostHasCallback,
    required this.receiverReady,
    this.onConfigureHostCallback,
  });

  final RemoteAgentCard card;
  final bool hostHasCallback;
  final bool receiverReady;
  final VoidCallback? onConfigureHostCallback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final scenario = resolveRemoteAgentDeliveryScenario(
      card,
      hostHasCallback: hostHasCallback,
      receiverReady: receiverReady,
    );
    final accent = switch (scenario.kind) {
      RemoteAgentDeliveryScenarioKind.instantPush => tokens.success,
      RemoteAgentDeliveryScenarioKind.pushCallbackNeeded ||
      RemoteAgentDeliveryScenarioKind.syncOnly => tokens.warning,
      RemoteAgentDeliveryScenarioKind.polling => tokens.running,
    };
    final icon = switch (scenario.kind) {
      RemoteAgentDeliveryScenarioKind.instantPush => Icons.bolt_outlined,
      RemoteAgentDeliveryScenarioKind.pushCallbackNeeded =>
        Icons.notifications_active_outlined,
      RemoteAgentDeliveryScenarioKind.polling => Icons.sync_outlined,
      RemoteAgentDeliveryScenarioKind.syncOnly => Icons.warning_amber_rounded,
    };

    return Container(
      key: ValueKey('remote-delivery-scenario-${scenario.kind.name}'),
      padding: const EdgeInsets.all(WingSpacing.sm),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.09),
        borderRadius: WingRadius.control,
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: accent),
              const SizedBox(width: WingSpacing.xs),
              Expanded(
                child: Text(
                  scenario.label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            scenario.detail,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.onSurface),
          ),
          if (scenario.canConfigurePush && onConfigureHostCallback != null) ...[
            const SizedBox(height: WingSpacing.xs),
            StudioButtonPress(
              child: TextButton(
                key: const ValueKey('remote-scenario-configure-push'),
                onPressed: onConfigureHostCallback,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WingSpacing.sm,
                    vertical: 4,
                  ),
                  minimumSize: const Size(0, 36),
                ),
                child: const Text('Set up push callback'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DiscoveredAgentCardPreview extends StatelessWidget {
  const _DiscoveredAgentCardPreview({
    super.key,
    required this.message,
    required this.card,
    required this.hostHasCallback,
    required this.receiverReady,
    this.onConfigureHostCallback,
  });

  final String? message;
  final RemoteAgentCard? card;
  final bool hostHasCallback;
  final bool receiverReady;
  final VoidCallback? onConfigureHostCallback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final dark = tokens.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: WingSpacing.md,
        vertical: WingSpacing.sm + 2,
      ),
      decoration: BoxDecoration(
        color: tokens.success.withValues(alpha: dark ? 0.12 : 0.09),
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.success.withValues(alpha: 0.34)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message != null && message!.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    Icons.check_circle_outline,
                    size: 18,
                    color: tokens.success,
                  ),
                ),
                const SizedBox(width: WingSpacing.sm),
                Expanded(
                  child: Text(
                    message!,
                    style: tokens.typography.body.copyWith(
                      fontSize: 13,
                      height: 1.38,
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
            RemoteDeliveryScenarioBanner(
              card: card!,
              hostHasCallback: hostHasCallback,
              receiverReady: receiverReady,
              onConfigureHostCallback: onConfigureHostCallback,
            ),
            const SizedBox(height: WingSpacing.sm),
            if (card!.name.isNotEmpty)
              Text(
                card!.name,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (card!.capabilitySummary case final caps?) ...[
              const SizedBox(height: 4),
              Text(
                caps,
                style: theme.textTheme.labelSmall?.copyWith(color: tokens.muted),
              ),
            ],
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
