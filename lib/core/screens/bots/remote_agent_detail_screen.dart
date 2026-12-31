import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
import '../../widgets/studio_loading.dart';
import '../../widgets/wing_app_bar.dart';
import '../administration/admin_widgets.dart';
import 'remote_agent_add_screen.dart';

/// Dedicated Remote Agent detail & direct-edit screen.
///
/// Mounts immediately on frame 0 with loading feedback if config is still
/// loading, lets the user directly update avatar image, shape, color, A2A
/// connection URL/secret, and profile access without pushing a duplicate edit
/// screen, uses pull-to-refresh ([StudioRefresh]) when not editing text fields,
/// keeps two-step profile access grants under one header loading cue with
/// honest partial-failure recovery, and uses [adminConfirmAction] for
/// destructive removal and secret rotation during active delegations.
class RemoteAgentDetailScreen extends StatefulWidget {
  const RemoteAgentDetailScreen({
    super.key,
    required this.session,
    required this.agentName,
    this.initialAgent,
    this.onOpenDeployWing,
    this.onEnableToolsetForProfile,
    this.onDelegateVia,
    this.onOpenDelegationChat,
    this.onPickAvatar,
  });

  final RemoteAgentsSession session;
  final String agentName;
  final RemoteAgentConfig? initialAgent;
  final ValueChanged<String>? onOpenDeployWing;
  final Future<bool> Function(String profileName, String toolset)?
  onEnableToolsetForProfile;
  final Future<void> Function(String profileName, String agentName)?
  onDelegateVia;
  final Future<void> Function(RemoteDelegation delegation)?
  onOpenDelegationChat;
  final RemoteAgentAvatarPicker? onPickAvatar;

  @override
  State<RemoteAgentDetailScreen> createState() =>
      _RemoteAgentDetailScreenState();
}

class _RemoteAgentDetailScreenState extends State<RemoteAgentDetailScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _secretController = TextEditingController();

  late String _agentName = widget.agentName;
  bool _refreshing = false;
  bool _savingAppearance = false;
  bool _editingName = false;
  bool _savingName = false;
  bool _editingConnection = false;
  bool _savingConnection = false;
  bool _obscureSecret = true;
  bool _clearSecret = false;
  bool _testing = false;
  bool _testConfirmed = false;
  Timer? _testConfirmTimer;

  String? _grantingProfile;
  String? _partialToolsetProfile;
  String? _profileAccessError;
  String? _appearanceError;
  String? _nameError;
  String? _renameError;
  String? _urlError;
  String? _secretError;
  String? _connectionError;
  String? _testMessage;
  String? _testError;
  RemoteAgentCard? _testedCard;

  @override
  void initState() {
    super.initState();
    if (!widget.session.loadingConfig) {
      unawaited(
        widget.session.refreshConfig(explicit: widget.session.config == null),
      );
    }
    _startDetailPolling(
      immediate:
          !widget.session.hasAgentDelegations(_agentName) &&
          !widget.session.loadingDelegations,
    );
  }

  @override
  void didUpdateWidget(RemoteAgentDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.stopPolling();
      _agentName = widget.agentName;
      _resetInlineNameEditor();
      _resetInlineConnectionEditor();
      _startDetailPolling(
        immediate:
            !widget.session.hasAgentDelegations(_agentName) &&
            !widget.session.loadingDelegations,
      );
    } else if (oldWidget.agentName != widget.agentName) {
      _agentName = widget.agentName;
      _resetInlineNameEditor();
      _resetInlineConnectionEditor();
      _startDetailPolling(
        immediate:
            !widget.session.hasAgentDelegations(_agentName) &&
            !widget.session.loadingDelegations,
      );
    }
  }

  void _resetInlineNameEditor() {
    _editingName = false;
    _savingName = false;
    _nameError = null;
    _renameError = null;
    _nameController.clear();
  }

  void _resetInlineConnectionEditor() {
    _editingConnection = false;
    _savingConnection = false;
    _obscureSecret = true;
    _clearSecret = false;
    _urlError = null;
    _secretError = null;
    _connectionError = null;
    _urlController.clear();
    _secretController.clear();
  }

  void _startDetailPolling({bool immediate = true}) {
    if (widget.session.pluginUnavailable) return;
    widget.session.startPolling(
      agent: _agentName,
      immediate: immediate,
    );
  }

  @override
  void dispose() {
    _testConfirmTimer?.cancel();
    _nameController.dispose();
    _urlController.dispose();
    _secretController.dispose();
    widget.session.stopPolling();
    super.dispose();
  }

  RemoteAgentConfig? _currentAgent(RemoteAgentsConfigSnapshot? config) {
    final fromConfig = config?.agents
        .where((item) => item.agent == _agentName)
        .firstOrNull;
    if (fromConfig != null) return fromConfig;
    if (config == null) return widget.initialAgent;
    return null;
  }

  List<RemoteDelegation> _agentDelegations() =>
      widget.session.delegationsForAgent(_agentName);

  bool get _headerOperationBusy =>
      _refreshing || _savingAppearance || _grantingProfile != null;

  String get _headerLoadingLabel {
    if (_grantingProfile != null) {
      return 'Updating profile access for $_grantingProfile';
    }
    if (_savingAppearance) return 'Saving avatar appearance';
    if (_refreshing) return 'Refreshing $_agentName';
    return 'Loading $_agentName';
  }

  Future<void> _refresh() async {
    if (_refreshing ||
        _editingName ||
        _savingName ||
        _editingConnection ||
        _savingConnection) {
      return;
    }
    setState(() => _refreshing = true);
    try {
      await Future.wait([
        widget.session.refreshConfig(explicit: true),
        widget.session.refreshDelegations(
          agent: _agentName,
          explicit: true,
        ),
      ]);
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  Future<void> _reloadConfigForEditor() async {
    if (_refreshing || _savingName || _savingConnection) return;
    setState(() => _refreshing = true);
    try {
      final refreshed = await widget.session.refreshConfig(explicit: true);
      if (mounted && refreshed != null) {
        setState(() {
          _renameError = null;
          _connectionError = null;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  bool _urlChangedFrom(RemoteAgentConfig agent) =>
      _urlController.text.trim() != (agent.url?.trim() ?? '');

  void _beginEditingName(RemoteAgentConfig agent) {
    if (_headerOperationBusy || _savingConnection || _savingName) return;
    _nameController.text = agent.agent;
    setState(() {
      _editingConnection = false;
      _editingName = true;
      _nameError = null;
      _renameError = null;
    });
  }

  void _cancelEditingName() {
    if (_savingName) return;
    setState(() {
      _editingName = false;
      _nameError = null;
      _renameError = null;
    });
  }

  Future<void> _saveName(RemoteAgentConfig agent) async {
    if (_savingName || _savingConnection || _headerOperationBusy) return;
    final config = widget.session.config;
    if (config == null || !config.writable) {
      setState(() {
        _renameError =
            'Remote agent changes must be saved on the default host profile.';
      });
      return;
    }

    final nextName = _nameController.text.trim();
    if (nextName == agent.agent) {
      _cancelEditingName();
      return;
    }

    final nameError = validateRemoteAgentName(
      nextName,
      existingNames: config.agents.map((item) => item.agent),
      currentName: agent.agent,
    );
    if (nameError != null) {
      setState(() {
        _nameError = nameError;
        _renameError = null;
      });
      return;
    }

    setState(() {
      _savingName = true;
      _nameError = null;
      _renameError = null;
    });

    final saved = await widget.session.renameAgent(
      agent: agent.agent,
      newName: nextName,
      revision: config.revision,
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() {
        _savingName = false;
        _renameError =
            widget.session.saveError ?? 'Remote agent could not be renamed.';
      });
      return;
    }

    setState(() {
      _agentName = nextName;
      _savingName = false;
      _editingName = false;
      _nameError = null;
      _renameError = null;
    });
    _startDetailPolling(immediate: true);
  }

  void _beginEditingConnection(RemoteAgentConfig agent) {
    if (_headerOperationBusy || _savingConnection || _savingName) return;
    _urlController.text = agent.url?.trim() ?? '';
    _secretController.clear();
    setState(() {
      _editingName = false;
      _editingConnection = true;
      _obscureSecret = true;
      _clearSecret = false;
      _urlError = null;
      _secretError = null;
      _connectionError = null;
    });
  }

  void _cancelEditingConnection() {
    if (_savingConnection) return;
    _secretController.clear();
    setState(() {
      _editingConnection = false;
      _obscureSecret = true;
      _clearSecret = false;
      _urlError = null;
      _secretError = null;
      _connectionError = null;
    });
  }

  List<Map<String, dynamic>> _replaceAgentPayload(
    RemoteAgentsConfigSnapshot config,
    RemoteAgentConfig updatedAgent, {
    String? token,
    bool clearToken = false,
  }) => [
    for (final item in config.agents)
      item.agent == updatedAgent.agent
          ? remoteAgentConfigToSavePayload(
              updatedAgent,
              token: token,
              clearToken: clearToken,
            )
          : remoteAgentConfigToSavePayload(item),
  ];

  Future<void> _saveConnection(RemoteAgentConfig agent) async {
    if (_savingConnection || _headerOperationBusy) return;
    final config = widget.session.config;
    if (config == null || !config.writable) {
      setState(() {
        _connectionError =
            'Remote agent changes must be saved on the default host profile.';
      });
      return;
    }

    final url = _urlController.text.trim();
    final secret = _secretController.text.trim();
    final urlChanged = url != (agent.url?.trim() ?? '');
    final clearToken = _clearSecret && secret.isEmpty && agent.hasSecret;

    if (!urlChanged && secret.isEmpty && !clearToken) {
      _cancelEditingConnection();
      return;
    }

    final urlError = validateRemoteAgentUrl(url);
    final secretError =
        urlChanged && agent.hasSecret && secret.isEmpty && !clearToken
        ? 'Enter a fresh bearer token (or clear the saved token) when changing the agent URL.'
        : null;
    if (urlError != null || secretError != null) {
      setState(() {
        _urlError = urlError;
        _secretError = secretError;
        _connectionError = null;
      });
      return;
    }

    final nextAgent = agent.copyWith(
      url: url,
      hasSecret: secret.isNotEmpty || (agent.hasSecret && !clearToken),
      card: _testedCard ?? agent.card,
    );

    final activePendingCount = _agentDelegations()
        .where(
          (row) => row.isWorking || row.needsInput || row.isUnknownOutcome,
        )
        .length;

    if ((secret.isNotEmpty || clearToken) && activePendingCount > 0) {
      setState(() {
        _urlError = null;
        _secretError = null;
        _connectionError = null;
      });
      final rotated = await adminConfirmAction<RemoteAgentsConfigSnapshot>(
        context,
        clearToken
            ? 'Remove bearer token for ${agent.agent}?'
            : 'Rotate bearer token for ${agent.agent}?',
        '${agent.agent} has $activePendingCount active '
        '${activePendingCount == 1 ? 'delegation' : 'delegations'} pending. '
        'Changing credentials may affect in-flight polling or signed push callbacks.',
        action: clearToken ? 'Remove token and save' : 'Rotate token and save',
        actionIcon: Icons.vpn_key_outlined,
        destructive: true,
        progressLabel: 'Updating token for ${agent.agent}',
        onConfirm: () async {
          final latestConfig = widget.session.config ?? config;
          final saved = await widget.session.saveConfig(
            revision: latestConfig.revision,
            callbackBaseUrl: latestConfig.callbackBaseUrl,
            agents: _replaceAgentPayload(
              latestConfig,
              nextAgent,
              token: secret.isNotEmpty ? secret : null,
              clearToken: clearToken,
            ),
          );
          if (saved == null) {
            return AdminActionResult.failed(
              widget.session.saveError ?? 'Connection settings could not be saved.',
            );
          }
          return AdminActionResult.completed(saved);
        },
      );
      if (!mounted || rotated == null) return;
      _secretController.clear();
      setState(() {
        _editingConnection = false;
        _obscureSecret = true;
        _clearSecret = false;
        _urlError = null;
        _secretError = null;
        _connectionError = null;
      });
      return;
    }

    setState(() {
      _savingConnection = true;
      _urlError = null;
      _secretError = null;
      _connectionError = null;
    });

    final saved = await widget.session.saveConfig(
      revision: config.revision,
      callbackBaseUrl: config.callbackBaseUrl,
      agents: _replaceAgentPayload(
        config,
        nextAgent,
        token: secret.isNotEmpty ? secret : null,
        clearToken: clearToken,
      ),
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() {
        _savingConnection = false;
        _connectionError =
            widget.session.saveError ?? 'Connection settings could not be saved.';
      });
      return;
    }

    _secretController.clear();
    setState(() {
      _savingConnection = false;
      _editingConnection = false;
      _obscureSecret = true;
      _clearSecret = false;
      _urlError = null;
      _secretError = null;
      _connectionError = null;
    });
  }

  Future<void> _confirmRemove(RemoteAgentConfig agent) async {
    final config = widget.session.config;
    if (config == null || !config.writable || _savingConnection) return;
    final activeCount = _agentDelegations()
        .where(
          (row) => row.isWorking || row.needsInput || row.isUnknownOutcome,
        )
        .length;
    final baseDetail =
        'Removes ${agent.agent} from host config, revokes profile access, '
        'prunes its cached Agent Card and avatar, and stops accepting pending '
        'callbacks. Its .env credential remains in default until rotated or '
        'removed manually. Existing transcript reports stay readable.';
    final detail = activeCount > 0
        ? '${agent.agent} has $activeCount active '
              '${activeCount == 1 ? 'delegation' : 'delegations'} pending. '
              '$baseDetail'
        : baseDetail;

    final removed = await adminConfirmAction<bool>(
      context,
      'Remove ${agent.agent}?',
      detail,
      action: 'Remove remote agent',
      actionIcon: Icons.delete_outline,
      destructive: true,
      progressLabel: 'Removing ${agent.agent}',
      onConfirm: () async {
        final latestConfig = widget.session.config ?? config;
        final remaining = [
          for (final item in latestConfig.agents)
            if (item.agent != agent.agent) remoteAgentConfigToSavePayload(item),
        ];
        final saved = await widget.session.saveConfig(
          revision: latestConfig.revision,
          callbackBaseUrl: latestConfig.callbackBaseUrl,
          agents: remaining,
        );
        if (saved == null) {
          return AdminActionResult.failed(
            widget.session.saveError ?? 'Could not remove ${agent.agent}.',
          );
        }
        return const AdminActionResult.completed(true);
      },
    );
    if (mounted && removed == true) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _updateColor(RemoteAgentConfig agent, String color) async {
    final config = widget.session.config;
    if (config == null ||
        !config.writable ||
        _headerOperationBusy ||
        _savingConnection ||
        agent.appearance.color.toLowerCase() == color) {
      return;
    }
    setState(() {
      _savingAppearance = true;
      _appearanceError = null;
    });
    final updatedAgents = _replaceAgentPayload(
      config,
      agent.copyWith(appearance: agent.appearance.copyWith(color: color)),
    );
    final saved = await widget.session.saveConfig(
      revision: config.revision,
      callbackBaseUrl: config.callbackBaseUrl,
      agents: updatedAgents,
    );
    if (!mounted) return;
    setState(() {
      _savingAppearance = false;
      if (saved == null) {
        _appearanceError =
            widget.session.saveError ?? 'Could not update avatar color.';
      }
    });
  }

  Future<void> _updateShape(RemoteAgentConfig agent, String shape) async {
    final config = widget.session.config;
    if (config == null ||
        !config.writable ||
        _headerOperationBusy ||
        _savingConnection ||
        agent.appearance.shape.toLowerCase() == shape) {
      return;
    }
    setState(() {
      _savingAppearance = true;
      _appearanceError = null;
    });
    final updatedAgents = _replaceAgentPayload(
      config,
      agent.copyWith(appearance: agent.appearance.copyWith(shape: shape)),
    );
    final saved = await widget.session.saveConfig(
      revision: config.revision,
      callbackBaseUrl: config.callbackBaseUrl,
      agents: updatedAgents,
    );
    if (!mounted) return;
    setState(() {
      _savingAppearance = false;
      if (saved == null) {
        _appearanceError =
            widget.session.saveError ?? 'Could not update avatar shape.';
      }
    });
  }

  Future<void> _uploadAvatar(RemoteAgentConfig agent) async {
    if (_headerOperationBusy || _savingConnection) return;
    final picker = widget.onPickAvatar ?? widget.session.pickAvatar;
    setState(() {
      _savingAppearance = true;
      _appearanceError = null;
    });
    ({String contentType, Uint8List bytes})? picked;
    try {
      picked = await picker();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _savingAppearance = false;
        _appearanceError = formatRemoteAgentAvatarError(error);
      });
      return;
    }
    if (!mounted) return;
    if (picked == null) {
      setState(() => _savingAppearance = false);
      return;
    }
    final problem = validateRemoteAgentAvatarSelection(
      contentType: picked.contentType,
      bytes: picked.bytes,
    );
    if (problem != null) {
      setState(() {
        _savingAppearance = false;
        _appearanceError = problem;
      });
      return;
    }
    final uploaded = await widget.session.uploadAvatar(
      agent.agent,
      contentType: picked.contentType,
      bytes: picked.bytes,
    );
    if (!mounted) return;
    setState(() {
      _savingAppearance = false;
      if (uploaded == null) {
        _appearanceError =
            widget.session.saveError ?? 'Could not upload avatar.';
      }
    });
  }

  Future<void> _removeAvatar(RemoteAgentConfig agent) async {
    if (_headerOperationBusy || _savingConnection) return;
    setState(() {
      _savingAppearance = true;
      _appearanceError = null;
    });
    final revision = await widget.session.deleteAvatar(agent.agent);
    if (!mounted) return;
    setState(() {
      _savingAppearance = false;
      if (revision == null) {
        _appearanceError =
            widget.session.saveError ?? 'Could not remove avatar.';
      }
    });
  }

  Future<void> _runTestConnection(RemoteAgentConfig agent) async {
    if (_testing || _savingConnection) return;
    final url = _editingConnection
        ? _urlController.text.trim()
        : (agent.url?.trim() ?? '');
    final secret = _editingConnection ? _secretController.text.trim() : '';

    if (_editingConnection) {
      final urlError = validateRemoteAgentUrl(url);
      if (urlError != null) {
        setState(() {
          _urlError = urlError;
          _testError = null;
        });
        return;
      }
      if (_urlChangedFrom(agent) && agent.hasSecret && secret.isEmpty && !_clearSecret) {
        setState(() {
          _secretError =
              'Enter a fresh bearer token (or clear the saved token) when changing the agent URL.';
          _testError = null;
        });
        return;
      }
    } else if (url.isEmpty) {
      setState(() {
        _testError = 'This remote agent does not have a URL configured.';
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
        agent: agent.agent,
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
            _testedCard = result.card;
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

  Future<void> _toggleProfileAccess(
    RemoteAgentConfig agent,
    String profile,
    bool allow,
  ) async {
    final config = widget.session.config;
    if (config == null ||
        !config.writable ||
        _headerOperationBusy ||
        _savingConnection) {
      return;
    }

    final nextAllowed = List<String>.of(agent.allowedProfiles);
    if (allow) {
      if (!nextAllowed.contains(profile)) nextAllowed.add(profile);
    } else {
      nextAllowed.remove(profile);
    }

    setState(() {
      _grantingProfile = profile;
      _profileAccessError = null;
      if (!allow && _partialToolsetProfile == profile) {
        _partialToolsetProfile = null;
      }
    });

    final updatedAgents = _replaceAgentPayload(
      config,
      agent.copyWith(allowedProfiles: nextAllowed),
    );

    final saved = await widget.session.saveConfig(
      revision: config.revision,
      callbackBaseUrl: config.callbackBaseUrl,
      agents: updatedAgents,
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() {
        _grantingProfile = null;
        _profileAccessError =
            widget.session.saveError ??
            'Could not update profile access for $profile.';
      });
      return;
    }

    if (allow && widget.onEnableToolsetForProfile != null) {
      var enabled = false;
      try {
        enabled = await widget.onEnableToolsetForProfile!(
          profile,
          WingCardsSetup.a2aToolset,
        );
      } catch (_) {
        enabled = false;
      }
      if (!mounted) return;
      if (!enabled) {
        setState(() {
          _grantingProfile = null;
          _partialToolsetProfile = profile;
          _profileAccessError =
              'Allowed $profile on default, but wing_a2a could not be enabled on $profile.';
        });
        return;
      }
    }

    setState(() {
      _grantingProfile = null;
      if (_partialToolsetProfile == profile) {
        _partialToolsetProfile = null;
      }
      _profileAccessError = null;
    });
  }

  Future<void> _retryEnableToolsetForPartialProfile() async {
    final profile = _partialToolsetProfile;
    final enableToolset = widget.onEnableToolsetForProfile;
    if (profile == null ||
        enableToolset == null ||
        _headerOperationBusy ||
        _savingConnection) {
      return;
    }
    setState(() {
      _grantingProfile = profile;
      _profileAccessError = null;
    });
    var enabled = false;
    try {
      enabled = await enableToolset(profile, WingCardsSetup.a2aToolset);
    } catch (_) {
      enabled = false;
    }
    if (!mounted) return;
    setState(() {
      _grantingProfile = null;
      if (enabled) {
        _partialToolsetProfile = null;
        _profileAccessError = null;
      } else {
        _profileAccessError =
            'Allowed $profile on default, but wing_a2a could not be enabled on $profile.';
      }
    });
  }

  Future<void> _openDelegateViaSheet(RemoteAgentConfig agent) async {
    final onDelegateVia = widget.onDelegateVia;
    if (onDelegateVia == null || agent.allowedProfiles.isEmpty) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final tokens = WingTokens.of(sheetContext);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            WingSpacing.lg,
            0,
            WingSpacing.lg,
            WingSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Delegate to ${agent.agent} via…',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: WingSpacing.xs),
              Text(
                'Choose an allowed local profile to start a conversation with @${agent.agent}.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: WingSpacing.md),
              AdminGroup(
                children: [
                  for (final profile in agent.allowedProfiles)
                    StudioButtonPress(
                      child: ListTile(
                        key: ValueKey('delegate-via-profile-$profile'),
                        minTileHeight: 52,
                        title: Text(
                          profile,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          profile == 'default'
                              ? 'Host profile'
                              : 'Allowed profile',
                          style: theme.textTheme.bodySmall,
                        ),
                        trailing: Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: tokens.muted,
                        ),
                        onTap: () => Navigator.of(sheetContext).pop(profile),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || chosen == null) return;
    await onDelegateVia(chosen, agent.agent);
  }

  List<RemoteProfileEligibility> _effectiveProfiles(
    RemoteAgentsConfigSnapshot? config,
    RemoteAgentConfig agent,
  ) {
    final profiles = List<RemoteProfileEligibility>.of(
      config?.profiles ?? const [],
    );
    final seen = {for (final p in profiles) p.profile};
    for (final allowed in agent.allowedProfiles) {
      if (!seen.contains(allowed)) {
        profiles.add(
          RemoteProfileEligibility(profile: allowed, wingInstalled: true),
        );
        seen.add(allowed);
      }
    }
    if (profiles.isEmpty) {
      profiles.add(
        const RemoteProfileEligibility(profile: 'default', wingInstalled: true),
      );
    }
    return profiles;
  }

  Color _delegationStatusColor(WingTokens tokens, RemoteDelegation delegation) {
    if (delegation.isPollPaused || delegation.isWaitingSync) {
      return tokens.warning;
    }
    if (delegation.isWaitingPush) return tokens.success;
    if (delegation.isWorking) return tokens.running;
    if (delegation.deliveryStatus == RemoteDelegationDeliveryStatus.canceled) {
      return tokens.muted;
    }
    if (delegation.needsInput || delegation.isUnknownOutcome) {
      return tokens.warning;
    }
    if (delegation.isFailed) return tokens.danger;
    return tokens.success;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final config = widget.session.config;
      final agent = _currentAgent(config);
      final writable = config?.writable == true;
      final loadingInitial =
          agent == null && widget.session.loadingConfig;
      final pageBusy = loadingInitial || _headerOperationBusy;
      final controlsLocked = pageBusy || _savingConnection || _savingName;
      final delegations = _agentDelegations();

      return PopScope(
        canPop: !_savingConnection && !_savingName,
        child: Scaffold(
          appBar: WingAppBar(
            context: context,
            title: Text(agent?.agent ?? _agentName),
            actions: [
              if (agent != null && writable)
                StudioButtonPress(
                  child: IconButton(
                    key: const ValueKey('remote-agent-detail-remove'),
                    tooltip: 'Remove remote agent',
                    onPressed: controlsLocked
                        ? null
                        : () => _confirmRemove(agent),
                    icon: Icon(
                      Icons.delete_outline,
                      color: controlsLocked
                          ? Theme.of(context).disabledColor
                          : WingTokens.of(context).danger,
                    ),
                  ),
                ),
            ],
          ),
          body: StudioPageLoading(
            key: const ValueKey('remote-agent-detail-page-loading'),
            active: pageBusy,
            label: _headerLoadingLabel,
            child: StudioRefresh(
              available: agent != null,
              enabled: !controlsLocked && !_editingConnection && !_editingName,
              label: 'Refreshing $_agentName',
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(WingSpacing.lg),
                children: [
                  if (loadingInitial)
                    const _RemoteAgentDetailSkeleton()
                  else if (agent == null)
                    _buildMissingOrError(context)
                  else ...[
                    if (widget.session.configError != null) ...[
                      StudioRetryNotice(
                        message: widget.session.configError!,
                        busy: _refreshing,
                        onRetry: controlsLocked ? null : _refresh,
                      ),
                      const SizedBox(height: WingSpacing.md),
                    ],
                    _buildIdentityCard(
                      context,
                      agent: agent,
                      writable: writable,
                      controlsLocked: controlsLocked,
                    ),
                    const SizedBox(height: WingSpacing.lg),
                    _buildProfileAccessSection(
                      context,
                      config: config,
                      agent: agent,
                      writable: writable,
                      controlsLocked: controlsLocked,
                    ),
                    const SizedBox(height: WingSpacing.lg),
                    _buildDelegationsSection(
                      context,
                      delegations: delegations,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _buildMissingOrError(BuildContext context) {
    final configError = widget.session.configError;
    if (configError != null) {
      return StudioRetryNotice(
        message: configError,
        busy: _refreshing,
        onRetry: _refreshing ? null : _refresh,
      );
    }
    return AdminNotice(
      '$_agentName is no longer configured on this host.',
    );
  }

  Widget _buildIdentityCard(
    BuildContext context, {
    required RemoteAgentConfig agent,
    required bool writable,
    required bool controlsLocked,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final avatarBytes = widget.session.avatarFor(agent.agent);
    final hasCustomAvatar =
        avatarBytes != null || (agent.appearance.avatarHash?.isNotEmpty ?? false);
    final card = _testedCard ?? agent.card;
    final endpoint = agent.url?.trim() ?? '';

    final rawAvatar = RemoteAgentAvatar(
      key: const ValueKey('remote-agent-detail-avatar'),
      name: agent.agent,
      appearance: agent.appearance,
      imageBytes: avatarBytes,
      size: 56,
      badgeSurfaceColor: tokens.raised,
    );
    final avatar = writable
        ? Tooltip(
            message: 'Upload avatar',
            child: StudioButtonPress(
              child: Semantics(
                button: true,
                enabled: !controlsLocked,
                label: 'Upload avatar',
                child: InkWell(
                  key: const ValueKey('remote-agent-detail-avatar-button'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: controlsLocked ? null : () => _uploadAvatar(agent),
                  child: rawAvatar,
                ),
              ),
            ),
          )
        : rawAvatar;

    final headingColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                card != null && card.name.isNotEmpty ? card.name : agent.agent,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (writable && !_editingName)
              StudioButtonPress(
                child: IconButton(
                  key: const ValueKey('remote-agent-detail-edit-name'),
                  tooltip: 'Rename remote agent',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  style: const ButtonStyle(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: controlsLocked
                      ? null
                      : () => _beginEditingName(agent),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
              ),
          ],
        ),
        if (card != null && card.name.isNotEmpty && card.name != agent.agent) ...[
          const SizedBox(height: 2),
          Text(
            '@${agent.agent}',
            style: tokens.typography.mono.copyWith(color: tokens.muted),
          ),
        ],
        if (card != null && card.capabilitySummary != null) ...[
          const SizedBox(height: 2),
          Text(
            card.capabilitySummary!,
            style: theme.textTheme.labelSmall?.copyWith(color: tokens.muted),
          ),
        ],
        if (card != null && card.description.isNotEmpty) ...[
          const SizedBox(height: WingSpacing.xs),
          Text(card.description, style: theme.textTheme.bodySmall),
        ],
      ],
    );

    return Card(
      key: const ValueKey('remote-agent-identity-card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final stacked =
                    constraints.maxWidth < 300 ||
                    MediaQuery.textScalerOf(context).scale(16) > 22;
                if (stacked) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      avatar,
                      const SizedBox(height: WingSpacing.sm),
                      headingColumn,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    avatar,
                    const SizedBox(width: WingSpacing.md),
                    Expanded(child: headingColumn),
                  ],
                );
              },
            ),
            if (_editingName && writable) ...[
              const SizedBox(height: WingSpacing.md),
              _buildInlineNameEditor(context, agent: agent),
            ],
            if (card != null && card.skills.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.md),
              Wrap(
                spacing: WingSpacing.xs,
                runSpacing: WingSpacing.xs,
                children: [
                  for (final skill in card.skills)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: WingSpacing.sm,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surface,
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
            if (_editingConnection && writable) ...[
              const SizedBox(height: WingSpacing.md),
              _buildInlineConnectionEditor(context, agent: agent),
            ] else if (endpoint.isNotEmpty || writable) ...[
              const SizedBox(height: WingSpacing.md),
              Container(
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.md,
                  WingSpacing.xs,
                  WingSpacing.xs,
                  WingSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: WingRadius.control,
                  border: Border.all(color: tokens.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: endpoint.isNotEmpty
                          ? viewportSelection(
                              SelectableText(
                                endpoint,
                                key: const ValueKey('remote-agent-detail-url'),
                                style: tokens.typography.mono.copyWith(
                                  color: tokens.muted,
                                ),
                                selectionWidthStyle: .tight,
                              ),
                            )
                          : Text(
                              'No endpoint URL configured',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.muted,
                              ),
                            ),
                    ),
                    if (endpoint.isNotEmpty)
                      StudioButtonPress(
                        child: IconButton(
                          tooltip: 'Copy endpoint URL',
                          onPressed: () =>
                              Clipboard.setData(ClipboardData(text: endpoint)),
                          icon: const Icon(Icons.copy, size: 18),
                        ),
                      ),
                    if (writable)
                      StudioButtonPress(
                        child: IconButton(
                          key: const ValueKey(
                            'remote-agent-detail-edit-connection',
                          ),
                          tooltip: 'Edit URL & secret',
                          onPressed: controlsLocked
                              ? null
                              : () => _beginEditingConnection(agent),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (writable) ...[
              const SizedBox(height: WingSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Appearance',
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                  StudioButtonPress(
                    child: IconButton(
                      key: const ValueKey('remote-agent-detail-upload-avatar'),
                      tooltip: 'Upload avatar',
                      onPressed: controlsLocked
                          ? null
                          : () => _uploadAvatar(agent),
                      icon: const Icon(Icons.upload_outlined),
                    ),
                  ),
                  if (hasCustomAvatar)
                    StudioButtonPress(
                      child: IconButton(
                        key: const ValueKey('remote-agent-detail-remove-avatar'),
                        tooltip: 'Remove avatar',
                        onPressed: controlsLocked
                            ? null
                            : () => _removeAvatar(agent),
                        icon: const Icon(Icons.image_not_supported_outlined),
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
                    _buildDetailShapeChoice(
                      context,
                      agent: agent,
                      choice: choice,
                      avatarBytes: avatarBytes,
                      enabled: !controlsLocked,
                    ),
                ],
              ),
              const SizedBox(height: WingSpacing.xs),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final swatch in remoteAgentColorSwatches)
                    _buildDetailSwatch(
                      context,
                      agent: agent,
                      swatch: swatch,
                      enabled: !controlsLocked,
                    ),
                ],
              ),
              if (_appearanceError != null) ...[
                const SizedBox(height: WingSpacing.sm),
                StudioError(
                  _appearanceError!,
                  key: const ValueKey('remote-agent-detail-appearance-error'),
                ),
              ],
            ],
            const SizedBox(height: WingSpacing.md),
            Wrap(
              spacing: WingSpacing.sm,
              runSpacing: WingSpacing.sm,
              children: [
                if (widget.onDelegateVia != null)
                  StudioButtonPress(
                    child: FilledButton.tonal(
                      key: const ValueKey('remote-agent-delegate-via'),
                      onPressed:
                          agent.allowedProfiles.isEmpty || _savingConnection
                          ? null
                          : () => _openDelegateViaSheet(agent),
                      child: const Text('Delegate via…'),
                    ),
                  ),
                StudioButtonPress(
                  child: OutlinedButton(
                    key: const ValueKey('remote-agent-detail-test'),
                    onPressed: _testing || _savingConnection
                        ? null
                        : () => _runTestConnection(agent),
                    child: StudioActionLabel(
                      'Test connection',
                      busy: _testing,
                      confirmed: _testConfirmed,
                    ),
                  ),
                ),
              ],
            ),
            if (_testError != null) ...[
              const SizedBox(height: WingSpacing.md),
              StudioError(
                _testError!,
                key: const ValueKey('remote-agent-detail-test-error'),
              ),
            ],
            if (_testMessage != null) ...[
              const SizedBox(height: WingSpacing.md),
              Container(
                key: const ValueKey('remote-agent-detail-test-success'),
                padding: const EdgeInsets.all(WingSpacing.sm),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: WingRadius.control,
                  border: Border.all(
                    color: tokens.success.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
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
                        _testMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (card != null &&
                (card.pushNotifications != null ||
                    card.pollingSupported != null)) ...[
              const SizedBox(height: WingSpacing.md),
              RemoteDeliveryScenarioBanner(
                card: card,
                hostHasCallback: widget.session.config?.hasCallbackUrl ?? false,
                receiverReady:
                    widget.session.config?.receiver.isPushReady ?? false,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInlineNameEditor(
    BuildContext context, {
    required RemoteAgentConfig agent,
  }) {
    final tokens = WingTokens.of(context);
    return Material(
      key: const ValueKey('remote-agent-detail-name-editor'),
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.control,
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            viewportSelection(
              TextField(
                key: const ValueKey('remote-agent-detail-name-field'),
                controller: _nameController,
                enabled: !_savingName,
                autofocus: true,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                style: tokens.typography.mono,
                decoration: InputDecoration(
                  labelText: 'Remote agent name',
                  hintText: 'researcher',
                  errorText: _nameError,
                  errorMaxLines: 3,
                ),
                onChanged: (_) {
                  if (_nameError != null || _renameError != null) {
                    setState(() {
                      _nameError = null;
                      _renameError = null;
                    });
                  }
                },
                onSubmitted: (_) => _saveName(agent),
                selectionWidthStyle: .tight,
              ),
            ),
            if (_renameError != null) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioError(
                _renameError!,
                key: const ValueKey('remote-agent-detail-name-error'),
                action: StudioRefreshMorphButton(
                  key: const ValueKey('remote-agent-detail-name-reload'),
                  tooltip: 'Reload settings',
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                    maximumSize: const Size.square(48),
                  ),
                  onPressed: (_refreshing || _savingName)
                      ? null
                      : () => unawaited(_reloadConfigForEditor()),
                  icon: Icons.refresh,
                  iconSize: 20,
                ),
              ),
            ],
            const SizedBox(height: WingSpacing.md),
            StudioFormActions(
              cancelKey: const ValueKey('remote-agent-detail-name-cancel'),
              confirmKey: const ValueKey('remote-agent-detail-name-save'),
              onCancel: _savingName ? null : _cancelEditingName,
              onConfirm: _savingName ? null : () => _saveName(agent),
              confirmLabel: 'Save name',
              busy: _savingName,
              progressLabel: 'Renaming $_agentName',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineConnectionEditor(
    BuildContext context, {
    required RemoteAgentConfig agent,
  }) {
    final tokens = WingTokens.of(context);
    final urlChanged = _urlChangedFrom(agent);
    return Material(
      key: const ValueKey('remote-agent-detail-connection-editor'),
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.control,
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          viewportSelection(
            TextField(
              key: const ValueKey('remote-agent-detail-url-field'),
              controller: _urlController,
              enabled: !_savingConnection,
              keyboardType: TextInputType.url,
              autocorrect: false,
              style: tokens.typography.mono,
              decoration: InputDecoration(
                labelText: 'A2A agent URL',
                hintText: 'https://agent.example.org',
                errorText: _urlError,
                errorMaxLines: 3,
              ),
              onChanged: (_) {
                setState(() {
                  _urlError = null;
                  _connectionError = null;
                  const freshTokenMsg =
                      'Enter a fresh bearer token (or clear the saved token) when changing the agent URL.';
                  if (_urlChangedFrom(agent) &&
                      agent.hasSecret &&
                      !_clearSecret &&
                      _secretController.text.trim().isEmpty) {
                    _secretError = freshTokenMsg;
                  } else if (_secretError == freshTokenMsg &&
                      (!_urlChangedFrom(agent) || _clearSecret)) {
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
              key: const ValueKey('remote-agent-detail-secret-field'),
              controller: _secretController,
              enabled: !_savingConnection,
              obscureText: _obscureSecret,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Bearer token (optional)',
                helperText: urlChanged && agent.hasSecret && !_clearSecret
                    ? 'URL changed — enter a fresh bearer token or remove the saved token.'
                    : agent.hasSecret && !_clearSecret
                    ? 'Leave blank to keep the saved bearer token.'
                    : 'Optional. Leave blank for open or local A2A peers.',
                helperMaxLines: 5,
                errorText: _secretError,
                errorMaxLines: 5,
                suffixIcon: StudioButtonPress(
                  child: IconButton(
                    tooltip: _obscureSecret
                        ? 'Show bearer token'
                        : 'Hide bearer token',
                    onPressed: _savingConnection
                        ? null
                        : () =>
                              setState(() => _obscureSecret = !_obscureSecret),
                    icon: Icon(
                      _obscureSecret
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              onChanged: (value) {
                if (_secretError != null ||
                    _connectionError != null ||
                    (value.trim().isNotEmpty && _clearSecret)) {
                  setState(() {
                    _secretError = null;
                    _connectionError = null;
                    if (value.trim().isNotEmpty) _clearSecret = false;
                  });
                }
              },
              selectionWidthStyle: .tight,
            ),
          ),
          if (agent.hasSecret) ...[
            const SizedBox(height: WingSpacing.xs),
            CompactSwitchListTile(
              key: const ValueKey('remote-agent-detail-clear-token'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Remove saved bearer token'),
              value: _clearSecret,
              onChanged: _savingConnection
                  ? null
                  : (value) => setState(() {
                      _clearSecret = value;
                      if (value) {
                        _secretController.clear();
                        _secretError = null;
                      }
                    }),
            ),
          ],
          if (_connectionError != null) ...[
            const SizedBox(height: WingSpacing.sm),
            StudioError(
              _connectionError!,
              key: const ValueKey('remote-agent-detail-connection-error'),
              action: StudioRefreshMorphButton(
                key: const ValueKey('remote-agent-detail-connection-reload'),
                tooltip: 'Reload settings',
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(48),
                  maximumSize: const Size.square(48),
                ),
                onPressed: (_refreshing || _savingConnection)
                    ? null
                    : () => unawaited(_reloadConfigForEditor()),
                icon: Icons.refresh,
                iconSize: 20,
              ),
            ),
          ],
          const SizedBox(height: WingSpacing.md),
          StudioFormActions(
            cancelKey: const ValueKey('remote-agent-detail-connection-cancel'),
            confirmKey: const ValueKey('remote-agent-detail-connection-save'),
            onCancel: _savingConnection ? null : _cancelEditingConnection,
            onConfirm: _savingConnection ? null : () => _saveConnection(agent),
            confirmLabel: 'Save connection',
            busy: _savingConnection,
            progressLabel: 'Saving connection',
          ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailShapeChoice(
    BuildContext context, {
    required RemoteAgentConfig agent,
    required ({String value, String label}) choice,
    required Uint8List? avatarBytes,
    required bool enabled,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final selected = agent.appearance.shape.toLowerCase() == choice.value;
    return Semantics(
      selected: selected,
      child: StudioButtonPress(
        child: IconButton(
          key: ValueKey('detail-shape-${choice.value}'),
          tooltip: choice.label,
          isSelected: selected,
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            backgroundColor: selected
                ? theme.colorScheme.primaryContainer
                : null,
          ),
          onPressed: enabled ? () => _updateShape(agent, choice.value) : null,
          icon: RemoteAgentAvatar(
            name: agent.agent,
            color: agent.appearance.color,
            shape: choice.value,
            imageBytes: avatarBytes,
            size: 28,
            badgeSurfaceColor: selected
                ? theme.colorScheme.primaryContainer
                : tokens.raised,
          ),
        ),
      ),
    );
  }

  Widget _buildDetailSwatch(
    BuildContext context, {
    required RemoteAgentConfig agent,
    required ({String name, String label}) swatch,
    required bool enabled,
  }) {
    final swatchColor = RemoteAgentAvatar.resolveColor(swatch.name, swatch.name);
    final selected = agent.appearance.color.toLowerCase() == swatch.name;
    return Semantics(
      selected: selected,
      child: StudioButtonPress(
        child: IconButton(
          key: ValueKey('detail-color-${swatch.name}'),
          tooltip: swatch.label,
          isSelected: selected,
          onPressed: enabled ? () => _updateColor(agent, swatch.name) : null,
          icon: Icon(Icons.circle, color: swatchColor, size: 24),
          selectedIcon: Stack(
            alignment: Alignment.center,
            children: [
              Icon(Icons.circle, color: swatchColor, size: 24),
              Icon(
                Icons.check,
                size: 14,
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

  Widget _buildProfileAccessSection(
    BuildContext context, {
    required RemoteAgentsConfigSnapshot? config,
    required RemoteAgentConfig agent,
    required bool writable,
    required bool controlsLocked,
  }) {
    final theme = Theme.of(context);
    final profiles = _effectiveProfiles(config, agent);

    return Column(
      key: const ValueKey('remote-agent-profile-access-card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Profile access', style: theme.textTheme.titleMedium),
        const SizedBox(height: WingSpacing.sm),
        if (_profileAccessError != null) ...[
          StudioError(
            _profileAccessError!,
            key: const ValueKey('remote-agent-profile-access-error'),
            action: _partialToolsetProfile != null
                ? StudioRefreshMorphButton(
                    key: const ValueKey('remote-agent-profile-retry-toolset'),
                    tooltip: 'Retry enabling wing_a2a',
                    onPressed: controlsLocked
                        ? null
                        : _retryEnableToolsetForPartialProfile,
                  )
                : null,
          ),
          const SizedBox(height: WingSpacing.sm),
        ],
        AdminGroup(
          children: [
            for (final eligibility in profiles)
              if (eligibility.wingInstalled)
                CompactSwitchListTile(
                  key: ValueKey(
                    'detail-profile-switch-${eligibility.profile}',
                  ),
                  title: Text(eligibility.profile),
                  subtitle: Text(
                    _partialToolsetProfile == eligibility.profile
                        ? 'Allowed on default · wing_a2a needs retry'
                        : eligibility.profile == 'default'
                        ? 'Host broker profile'
                        : 'Enables wing_a2a when allowed',
                  ),
                  value: agent.allowedProfiles.contains(eligibility.profile),
                  onChanged: writable && !controlsLocked
                      ? (allow) => unawaited(
                          _toggleProfileAccess(
                            agent,
                            eligibility.profile,
                            allow,
                          ),
                        )
                      : null,
                )
              else
                ListTile(
                  key: ValueKey(
                    'detail-profile-switch-${eligibility.profile}',
                  ),
                  minTileHeight: 56,
                  title: Text(eligibility.profile),
                  subtitle: const Text('Install Wing Companion first'),
                  trailing: widget.onOpenDeployWing == null
                      ? null
                      : StudioButtonPress(
                          child: OutlinedButton(
                            key: ValueKey(
                              'detail-profile-deploy-${eligibility.profile}',
                            ),
                            onPressed: controlsLocked
                                ? null
                                : () => widget.onOpenDeployWing!(
                                    eligibility.profile,
                                  ),
                            child: const Text('Deploy'),
                          ),
                        ),
                ),
          ],
        ),
      ],
    );
  }

  Widget _buildDelegationsSection(
    BuildContext context, {
    required List<RemoteDelegation> delegations,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final delegationsError = widget.session.delegationsError;

    return Column(
      key: const ValueKey('remote-agent-delegations-card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Delegations', style: theme.textTheme.titleMedium),
        const SizedBox(height: WingSpacing.sm),
        if (delegationsError != null) ...[
          StudioRetryNotice(
            message: delegationsError,
            busy: widget.session.loadingDelegations,
            onRetry: widget.session.loadingDelegations
                ? null
                : () => unawaited(
                    widget.session.refreshDelegations(
                      agent: _agentName,
                      explicit: true,
                    ),
                  ),
          ),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (delegations.isEmpty)
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(WingSpacing.md),
              child: Text(
                'No delegations recorded for this agent yet.',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
          )
        else
          AdminGroup(
            children: [
              for (final delegation in delegations)
                _buildDelegationRow(context, delegation),
            ],
          ),
      ],
    );
  }

  Future<void> _checkDelegationNow(RemoteDelegation delegation) async {
    final result = await widget.session.checkDelegation(
      delegation.id,
      agent: delegation.agent,
    );
    if (!mounted) return;
    if (!result.ok && result.error != null) {
      showTransientError(
        context,
        result.error!,
        errorKey: 'check-remote-delegation-${delegation.id}',
      );
    }
  }

  Future<void> _confirmCancelDelegation(RemoteDelegation delegation) async {
    await adminConfirmAction<bool>(
      context,
      'Cancel delegation to ${delegation.agent}?',
      'Requests A2A task cancellation on ${delegation.agent} and stops waiting for its reply.',
      action: 'Cancel delegation',
      actionIcon: Icons.cancel_outlined,
      destructive: true,
      progressLabel: 'Canceling delegation',
      onConfirm: () async {
        final ok = await widget.session.cancelDelegation(
          delegation.id,
          agent: delegation.agent,
        );
        if (!ok) {
          return AdminActionResult.failed(
            widget.session.saveError ?? 'Delegation could not be canceled.',
          );
        }
        return const AdminActionResult.completed(true);
      },
    );
  }

  Widget _buildDelegationRow(
    BuildContext context,
    RemoteDelegation delegation,
  ) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final statusColor = _delegationStatusColor(tokens, delegation);
    final preview =
        delegation.needsInput && (delegation.question?.isNotEmpty ?? false)
        ? delegation.question!
        : delegation.isFailed && delegation.failureDetail != null
        ? delegation.failureDetail!
        : delegation.isPollPaused && (delegation.pollError?.isNotEmpty ?? false)
        ? delegation.pollError!
        : delegation.isWorking && (delegation.statusText?.isNotEmpty ?? false)
        ? delegation.statusText!
        : delegation.taskPreview.isNotEmpty
        ? delegation.taskPreview
        : delegation.summaryPreview.isNotEmpty
        ? delegation.summaryPreview
        : 'Delegation ${delegation.id}';
    final checking = widget.session.isCheckingDelegation(delegation.id);

    return StudioButtonPress(
      child: ListTile(
        key: ValueKey('remote-delegation-${delegation.id}'),
        minTileHeight: 64,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.xs,
        ),
        title: Wrap(
          spacing: WingSpacing.sm,
          runSpacing: WingSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AdminStatusPill(
              label: delegation.statusLabel,
              color: statusColor,
            ),
            Text(
              delegation.originProfile,
              style: tokens.typography.mono.copyWith(
                fontSize: 12,
                color: tokens.muted,
              ),
            ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: WingSpacing.xs),
          child: Text(
            preview,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.onSurface),
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (delegation.canCheck)
              StudioRefreshMorphButton(
                key: ValueKey('remote-delegation-check-${delegation.id}'),
                tooltip: 'Check remote status now',
                iconSize: 20,
                color: tokens.muted,
                onPressed: checking
                    ? null
                    : () => unawaited(_checkDelegationNow(delegation)),
              ),
            if (delegation.isWorking)
              StudioButtonPress(
                child: IconButton(
                  key: ValueKey('remote-delegation-cancel-${delegation.id}'),
                  tooltip: 'Cancel delegation',
                  onPressed: () =>
                      unawaited(_confirmCancelDelegation(delegation)),
                  icon: Icon(
                    Icons.cancel_outlined,
                    size: 20,
                    color: tokens.muted,
                  ),
                ),
              ),
            if (widget.onOpenDelegationChat != null)
              Icon(Icons.chevron_right, size: 20, color: tokens.muted),
          ],
        ),
        onTap: widget.onOpenDelegationChat == null
            ? null
            : () => unawaited(widget.onOpenDelegationChat!(delegation)),
      ),
    );
  }
}

class _RemoteAgentDetailSkeleton extends StatelessWidget {
  const _RemoteAgentDetailSkeleton();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Column(
      key: const ValueKey('remote-agent-detail-skeleton'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: const [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: EdgeInsets.all(WingSpacing.md),
            child: Row(
              children: [
                StudioSkeletonBar(height: 56, width: 56, radius: 12),
                SizedBox(width: WingSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StudioSkeletonBar(height: 18, widthFactor: 0.45),
                      SizedBox(height: 8),
                      StudioSkeletonBar(height: 13, widthFactor: 0.8),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: WingSpacing.lg),
        AdminGroup(
          children: [
            ListTile(
              title: StudioSkeletonBar(height: 15, widthFactor: 0.35),
              subtitle: Padding(
                padding: EdgeInsets.only(top: 6),
                child: StudioSkeletonBar(height: 12, widthFactor: 0.6),
              ),
              trailing: StudioSkeletonBar(height: 22, width: 38, radius: 11),
            ),
          ],
        ),
      ],
    ),
  );
}
