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
import '../../widgets/studio_loading.dart';
import '../../widgets/wing_app_bar.dart';
import '../administration/admin_widgets.dart';
import 'remote_agent_add_screen.dart';

/// Dedicated Remote Agent detail & management screen.
///
/// Mounts immediately on frame 0 with loading feedback if config is still
/// loading, uses pull-to-refresh ([StudioRefresh]), keeps two-step profile
/// access grants under one header loading cue with honest partial-failure
/// recovery, and uses [adminConfirmAction] for destructive removal.
class RemoteAgentDetailScreen extends StatefulWidget {
  const RemoteAgentDetailScreen({
    super.key,
    required this.session,
    required this.agentName,
    this.initialAgent,
    this.onConfigureHostCallback,
    this.onOpenDeployWing,
    this.onEnableToolsetForProfile,
    this.onDelegateVia,
    this.onOpenDelegationChat,
    this.onPickAvatar,
  });

  final RemoteAgentsSession session;
  final String agentName;
  final RemoteAgentConfig? initialAgent;
  final VoidCallback? onConfigureHostCallback;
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
  bool _refreshing = false;
  bool _savingAppearance = false;
  bool _testing = false;
  bool _testConfirmed = false;
  Timer? _testConfirmTimer;

  String? _grantingProfile;
  String? _partialToolsetProfile;
  String? _profileAccessError;
  String? _appearanceError;
  String? _testMessage;
  String? _testError;
  RemoteAgentCard? _testedCard;

  @override
  void initState() {
    super.initState();
    if (widget.session.config == null && !widget.session.loadingConfig) {
      unawaited(widget.session.refreshConfig(explicit: true));
    }
    _startDetailPolling(
      immediate:
          !widget.session.hasAgentDelegations(widget.agentName) &&
          !widget.session.loadingDelegations,
    );
  }

  @override
  void didUpdateWidget(RemoteAgentDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.stopPolling();
      _startDetailPolling(
        immediate:
            !widget.session.hasAgentDelegations(widget.agentName) &&
            !widget.session.loadingDelegations,
      );
    } else if (oldWidget.agentName != widget.agentName) {
      _startDetailPolling(
        immediate:
            !widget.session.hasAgentDelegations(widget.agentName) &&
            !widget.session.loadingDelegations,
      );
    }
  }

  void _startDetailPolling({bool immediate = true}) {
    if (widget.session.pluginUnavailable) return;
    widget.session.startPolling(
      agent: widget.agentName,
      immediate: immediate,
    );
  }

  @override
  void dispose() {
    _testConfirmTimer?.cancel();
    widget.session.stopPolling();
    super.dispose();
  }

  RemoteAgentConfig? _currentAgent(RemoteAgentsConfigSnapshot? config) {
    final fromConfig = config?.agents
        .where((item) => item.agent == widget.agentName)
        .firstOrNull;
    if (fromConfig != null) return fromConfig;
    if (config == null) return widget.initialAgent;
    return null;
  }

  List<RemoteDelegation> _agentDelegations() =>
      widget.session.delegationsForAgent(widget.agentName);

  bool get _headerOperationBusy =>
      _refreshing || _savingAppearance || _grantingProfile != null;

  String get _headerLoadingLabel {
    if (_grantingProfile != null) {
      return 'Updating profile access for $_grantingProfile';
    }
    if (_savingAppearance) return 'Saving avatar appearance';
    if (_refreshing) return 'Refreshing ${widget.agentName}';
    return 'Loading ${widget.agentName}';
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await Future.wait([
        widget.session.refreshConfig(explicit: true),
        widget.session.refreshDelegations(
          agent: widget.agentName,
          explicit: true,
        ),
      ]);
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  Future<void> _openEdit(RemoteAgentConfig agent) async {
    widget.session.stopPolling();
    try {
      await Navigator.of(context).push<RemoteAgentConfig?>(
        MaterialPageRoute(
          builder: (_) => RemoteAgentAddScreen(
            session: widget.session,
            editingAgent: agent,
            onConfigureHostCallback: widget.onConfigureHostCallback,
            onOpenDeployWing: widget.onOpenDeployWing,
            onEnableToolsetForProfile: widget.onEnableToolsetForProfile,
            onPickAvatar: widget.onPickAvatar,
          ),
        ),
      );
    } finally {
      if (mounted) {
        _startDetailPolling(immediate: false);
      }
    }
  }

  Future<void> _confirmRemove(RemoteAgentConfig agent) async {
    final config = widget.session.config;
    if (config == null || !config.writable) return;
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
        agent.appearance.color == color) {
      return;
    }
    setState(() {
      _savingAppearance = true;
      _appearanceError = null;
    });
    final updatedAgents = [
      for (final item in config.agents)
        item.agent == agent.agent
            ? remoteAgentConfigToSavePayload(
                item.copyWith(
                  appearance: item.appearance.copyWith(color: color),
                ),
              )
            : remoteAgentConfigToSavePayload(item),
    ];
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

  Future<void> _uploadAvatar(RemoteAgentConfig agent) async {
    final picker = widget.onPickAvatar;
    if (picker == null || _headerOperationBusy) return;
    setState(() => _appearanceError = null);
    final picked = await picker();
    if (!mounted || picked == null) return;
    final problem = validateRemoteAgentAvatarSelection(
      contentType: picked.contentType,
      bytes: picked.bytes,
    );
    if (problem != null) {
      setState(() => _appearanceError = problem);
      return;
    }
    setState(() {
      _savingAppearance = true;
      _appearanceError = null;
    });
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
    if (_headerOperationBusy) return;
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
    if (_testing) return;
    final url = agent.url?.trim() ?? '';
    if (url.isEmpty) {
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
    });
    try {
      final result = await widget.session.testConnection(
        agent: agent.agent,
        url: url,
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
    if (config == null || !config.writable || _headerOperationBusy) return;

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

    final updatedAgents = [
      for (final item in config.agents)
        item.agent == agent.agent
            ? remoteAgentConfigToSavePayload(
                item.copyWith(allowedProfiles: nextAllowed),
              )
            : remoteAgentConfigToSavePayload(item),
    ];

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
    if (profile == null || enableToolset == null || _headerOperationBusy) {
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
    if (delegation.isWorking) return tokens.running;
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
      final delegations = _agentDelegations();

      return Scaffold(
        appBar: WingAppBar(
          context: context,
          title: Text(agent?.agent ?? widget.agentName),
          actions: [
            if (agent != null && writable) ...[
              StudioButtonPress(
                child: IconButton(
                  key: const ValueKey('remote-agent-detail-edit'),
                  tooltip: 'Edit remote agent',
                  onPressed: pageBusy ? null : () => _openEdit(agent),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
              StudioButtonPress(
                child: IconButton(
                  key: const ValueKey('remote-agent-detail-remove'),
                  tooltip: 'Remove remote agent',
                  onPressed: pageBusy ? null : () => _confirmRemove(agent),
                  icon: Icon(
                    Icons.delete_outline,
                    color: pageBusy
                        ? Theme.of(context).disabledColor
                        : WingTokens.of(context).danger,
                  ),
                ),
              ),
            ],
          ],
        ),
        body: StudioPageLoading(
          key: const ValueKey('remote-agent-detail-page-loading'),
          active: pageBusy,
          label: _headerLoadingLabel,
          child: StudioRefresh(
            available: agent != null,
            enabled: !pageBusy,
            label: 'Refreshing ${widget.agentName}',
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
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
                      onRetry: pageBusy ? null : _refresh,
                    ),
                    const SizedBox(height: WingSpacing.md),
                  ],
                  _buildIdentityCard(
                    context,
                    agent: agent,
                    writable: writable,
                    pageBusy: pageBusy,
                  ),
                  const SizedBox(height: WingSpacing.lg),
                  _buildProfileAccessSection(
                    context,
                    config: config,
                    agent: agent,
                    writable: writable,
                    pageBusy: pageBusy,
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
      '${widget.agentName} is no longer configured on this host.',
    );
  }

  Widget _buildIdentityCard(
    BuildContext context, {
    required RemoteAgentConfig agent,
    required bool writable,
    required bool pageBusy,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final avatarBytes = widget.session.avatarFor(agent.agent);
    final hasCustomAvatar =
        avatarBytes != null || (agent.appearance.avatarHash?.isNotEmpty ?? false);
    final card = _testedCard ?? agent.card;
    final endpoint = agent.url?.trim() ?? '';

    final avatar = RemoteAgentAvatar(
      key: const ValueKey('remote-agent-detail-avatar'),
      name: agent.agent,
      appearance: agent.appearance,
      imageBytes: avatarBytes,
      size: 56,
      badgeSurfaceColor: tokens.raised,
    );

    final headingColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          card != null && card.name.isNotEmpty ? card.name : agent.agent,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (card != null && card.name.isNotEmpty && card.name != agent.agent) ...[
          const SizedBox(height: 2),
          Text(
            '@${agent.agent}',
            style: tokens.typography.mono.copyWith(color: tokens.muted),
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
            if (endpoint.isNotEmpty) ...[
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
                      child: viewportSelection(
                        SelectableText(
                          endpoint,
                          key: const ValueKey('remote-agent-detail-url'),
                          style: tokens.typography.mono.copyWith(
                            color: tokens.muted,
                          ),
                          selectionWidthStyle: .tight,
                        ),
                      ),
                    ),
                    StudioButtonPress(
                      child: IconButton(
                        tooltip: 'Copy endpoint URL',
                        onPressed: () =>
                            Clipboard.setData(ClipboardData(text: endpoint)),
                        icon: const Icon(Icons.copy, size: 18),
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
                  if (widget.onPickAvatar != null)
                    StudioButtonPress(
                      child: IconButton(
                        key: const ValueKey('remote-agent-detail-upload-avatar'),
                        tooltip: 'Upload avatar',
                        onPressed: pageBusy ? null : () => _uploadAvatar(agent),
                        icon: const Icon(Icons.upload_outlined),
                      ),
                    ),
                  if (hasCustomAvatar)
                    StudioButtonPress(
                      child: IconButton(
                        key: const ValueKey('remote-agent-detail-remove-avatar'),
                        tooltip: 'Remove avatar',
                        onPressed: pageBusy ? null : () => _removeAvatar(agent),
                        icon: const Icon(Icons.image_not_supported_outlined),
                      ),
                    ),
                ],
              ),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final swatch in remoteAgentColorSwatches)
                    _buildDetailSwatch(
                      context,
                      agent: agent,
                      swatch: swatch,
                      enabled: !pageBusy,
                    ),
                ],
              ),
              if (_appearanceError != null) ...[
                const SizedBox(height: WingSpacing.sm),
                StudioError(_appearanceError!),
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
                      onPressed: agent.allowedProfiles.isEmpty
                          ? null
                          : () => _openDelegateViaSheet(agent),
                      child: const Text('Delegate via…'),
                    ),
                  ),
                StudioButtonPress(
                  child: OutlinedButton(
                    key: const ValueKey('remote-agent-detail-test'),
                    onPressed: _testing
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
          ],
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
    required bool pageBusy,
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
                    onPressed: pageBusy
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
                  onChanged: writable && !pageBusy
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
                            onPressed: pageBusy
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
                      agent: widget.agentName,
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

  Widget _buildDelegationRow(
    BuildContext context,
    RemoteDelegation delegation,
  ) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final statusColor = _delegationStatusColor(tokens, delegation);
    final preview = delegation.needsInput && (delegation.question?.isNotEmpty ?? false)
        ? delegation.question!
        : delegation.taskPreview.isNotEmpty
        ? delegation.taskPreview
        : delegation.summaryPreview.isNotEmpty
        ? delegation.summaryPreview
        : 'Delegation ${delegation.id}';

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
        trailing: widget.onOpenDelegationChat == null
            ? null
            : Icon(Icons.chevron_right, size: 20, color: tokens.muted),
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
