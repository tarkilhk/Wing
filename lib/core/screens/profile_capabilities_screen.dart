import '../widgets/selection_viewport.dart';
import '../widgets/studio_form_actions.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../widgets/wing_app_bar.dart';
import '../widgets/activity/skill_document_viewer.dart';
import '../widgets/studio_error.dart';
import 'package:flutter/material.dart';

import '../models/profile_capabilities.dart';
import '../services/profile_capabilities_session.dart';
import '../widgets/compact_switch.dart';
import '../widgets/studio_operation_banner.dart';
import '../widgets/studio_select.dart';
import '../presentation/skill_document.dart';

/// Controls the capabilities of the captured server profile, never a chat override.
class ProfileCapabilitiesScreen extends StatefulWidget {
  const ProfileCapabilitiesScreen({
    required this.createSession,
    required this.connectionLabel,
    required this.onToolSetup,
    required this.onLibrary,
    required this.onHub,
    required this.onPlugins,
    required this.onConnectedApps,
    required this.onMcpConnectors,
    super.key,
  });

  final ProfileCapabilitiesSession Function() createSession;
  final String connectionLabel;
  final Future<void> Function(String name) onToolSetup;
  final Future<void> Function() onLibrary;
  final Future<void> Function() onHub;
  final Future<void> Function() onPlugins;
  final Future<void> Function() onConnectedApps;
  final Future<void> Function() onMcpConnectors;

  @override
  State<ProfileCapabilitiesScreen> createState() =>
      _ProfileCapabilitiesScreenState();
}

class _ProfileCapabilitiesScreenState extends State<ProfileCapabilitiesScreen> {
  late final _session = widget.createSession();
  final StudioOperationController _operation = StudioOperationController();
  ProfileCapabilityKind _kind = ProfileCapabilityKind.tools;
  String _query = '';
  ProfileCapabilityFilter _filter = ProfileCapabilityFilter.all;
  ProfileCapabilitiesState get _state => _session.state;
  bool get _skills => _kind == ProfileCapabilityKind.skills;

  @override
  void initState() {
    super.initState();
    _session.addListener(_changed);
    _session.load(_kind);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _operation.dispose();
    _session.removeListener(_changed);
    _session.dispose();
    super.dispose();
  }

  Future<void> _toggleCapability(ProfileCapability row, bool value) async {
    if (!_state.canToggle || row.isRevoked) return;
    final targetKind = _kind;
    final needsConfirmation =
        targetKind == ProfileCapabilityKind.tools &&
        value &&
        row.needsEnableConfirmation;
    var started = false;
    void beginBanner() {
      started = true;
      _operation.start(
        title: 'Saving ${row.title}…',
        detail: targetKind == ProfileCapabilityKind.skills
            ? 'Updating skill on ${_session.profileName}'
            : 'Updating capability on ${_session.profileName}',
      );
    }

    if (!needsConfirmation) {
      beginBanner();
    }
    await _session.toggle(
      targetKind,
      row.name,
      value,
      path: row.path,
      confirm: (target) async {
        final approved = await _confirmEnable(target);
        if (approved && mounted) {
          beginBanner();
        }
        return approved;
      },
    );
    if (!mounted || !started) return;
    if (_kind != targetKind) {
      _operation.clear();
      return;
    }
    final notice = _state.notice;
    if (_state.error == null && notice != null) {
      _operation.succeed(
        title: '${row.title} ${value ? 'enabled' : 'disabled'}',
        detail: notice,
      );
    } else {
      _operation.clear();
    }
  }

  Future<bool> _confirmEnable(ProfileCapability row) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => StudioDialog(
          title: Text('Enable ${row.title}?'),
          content: const Text(
            'This toolset still needs setup. Hermes may start its existing setup process on the server. Enabling it does not guarantee it is ready.',
          ),
          actions: [
            StudioFormActions(
              onCancel: () => Navigator.pop(context, false),
              onConfirm: () => Navigator.pop(context, true),
              confirmLabel: 'Enable capability',
              confirmIcon: Icons.toggle_on_outlined,
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _readSkill(ProfileCapability row) async {
    try {
      final instructions = await _session.instructions(
        row.name,
        path: row.path,
      );
      if (!mounted || instructions == null) return;
      final document = SkillDocument.fromReceived(
        name: instructions.name,
        content: instructions.content,
        sourcePath: instructions.sourcePath,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SkillDocumentViewer(
            document: document,
            createReader: () => _session.reader(document.readerTarget),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      showStudioError(
        context,
        'Could not read this skill. Check the connection and try again.',
      );
    }
  }

  Future<void> _openManagedRoute(Future<void> Function() open) async {
    await open();
    if (mounted) await _session.load(_kind);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final metadataStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w400,
      letterSpacing: 0,
      color: theme.colorScheme.onSurfaceVariant,
    );
    final rows = _state.rows
        .where(
          (row) =>
              row.matches(_query) && (_skills || row.matchesFilter(_filter)),
        )
        .toList();
    return Scaffold(
      appBar: WingAppBar(
        context: context,

        title: const Text('Skills and tools', maxLines: 6, softWrap: true),
        actions: [
          StudioButtonPress(
            child: PopupMenuButton<String>(
              tooltip: 'Manage capabilities',
              onSelected: (value) async {
                switch (value) {
                  case 'plugins':
                    await _openManagedRoute(widget.onPlugins);
                  case 'apps':
                    await _openManagedRoute(widget.onConnectedApps);
                  case 'mcp':
                    await _openManagedRoute(widget.onMcpConnectors);
                }
              },
              itemBuilder: (_) => const [
                StudioPopupMenuItem(
                  value: 'plugins',
                  child: Text('Agent plugins'),
                ),
                StudioPopupMenuItem(
                  value: 'apps',
                  child: Text('Connected apps'),
                ),
                StudioPopupMenuItem(
                  value: 'mcp',
                  child: Text('MCP connectors'),
                ),
              ],
            ),
          ),
        ],
      ),
      body: StudioPageLoading(
        active: _state.loading || _state.saving,
        label: _state.saving ? 'Saving capability' : 'Loading capabilities',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StudioOperationBanner.controlled(
              controller: _operation,
              bannerKey: const ValueKey('capabilities-operation-banner'),
              pulseBoxKey: const ValueKey('capabilities-operation-pulse-box'),
              settledBoxKey: const ValueKey(
                'capabilities-operation-settled-box',
              ),
              successIndicatorKey: const ValueKey(
                'capabilities-operation-success-icon',
              ),
              dismissKey: const ValueKey('capabilities-operation-dismiss'),
              dismissTooltip: 'Dismiss status',
            ),
            Expanded(
              child: StudioRefresh(
                available: _state.error == null,
                enabled: !(_state.loading || _state.busy),
                label: 'Loading capabilities',
                onRefresh: () => _session.load(_kind),
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '${widget.connectionLabel} · ${_session.profileName}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Changes are saved on Hermes and affect other clients using this profile.',
                                style: metadataStyle,
                              ),
                              const SizedBox(height: 12),
                              LayoutBuilder(
                                builder: (context, constraints) =>
                                    SegmentedButton<ProfileCapabilityKind>(
                                      showSelectedIcon: false,
                                      direction:
                                          constraints.maxWidth <
                                              MediaQuery.textScalerOf(
                                                context,
                                              ).scale(300)
                                          ? Axis.vertical
                                          : Axis.horizontal,
                                      segments: const [
                                        ButtonSegment(
                                          value: ProfileCapabilityKind.tools,
                                          label: Text('Capabilities'),
                                        ),
                                        ButtonSegment(
                                          value: ProfileCapabilityKind.skills,
                                          label: Text('Installed skills'),
                                        ),
                                      ],
                                      selected: {_kind},
                                      onSelectionChanged: _state.busy
                                          ? null
                                          : (value) {
                                              _operation.clear();
                                              setState(
                                                () => _kind = value.single,
                                              );
                                              _session.load(_kind);
                                            },
                                    ),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: WingSpacing.sm,
                                runSpacing: WingSpacing.xs,
                                children: [
                                  StudioButtonPress(
                                    child: ActionChip(
                                      key: const ValueKey(
                                        'capabilities-skill-hub',
                                      ),
                                      label: const Text('Skill Hub'),
                                      onPressed: () =>
                                          _openManagedRoute(widget.onHub),
                                    ),
                                  ),
                                  StudioButtonPress(
                                    child: ActionChip(
                                      key: const ValueKey(
                                        'capabilities-skill-library',
                                      ),
                                      label: const Text('Skill library'),
                                      onPressed: () =>
                                          _openManagedRoute(widget.onLibrary),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              viewportSelection(
                                TextField(
                                  decoration: InputDecoration(
                                    hintText:
                                        _kind == ProfileCapabilityKind.tools
                                        ? 'Find a capability'
                                        : 'Find a skill',
                                    prefixIcon: Icon(Icons.search),
                                  ),
                                  onChanged: (value) =>
                                      setState(() => _query = value),
                                  selectionWidthStyle: .tight,
                                ),
                              ),
                              if (!_skills) ...[
                                const SizedBox(height: 12),
                                StudioSelect<ProfileCapabilityFilter>(
                                  value: _filter,
                                  label: 'Show capabilities',
                                  options: const [
                                    (
                                      value: ProfileCapabilityFilter.all,
                                      label: 'All capabilities',
                                    ),
                                    (
                                      value: ProfileCapabilityFilter.enabled,
                                      label: 'Enabled',
                                    ),
                                    (
                                      value: ProfileCapabilityFilter.needsSetup,
                                      label: 'Needs setup',
                                    ),
                                  ],
                                  onChanged: (value) {
                                    if (value != null) {
                                      setState(() => _filter = value);
                                    }
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (_state.error != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: StudioRetryNotice(
                              message: _state.error!,
                              onRetry: _state.loading || _state.busy
                                  ? null
                                  : () => _session.load(_kind),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!_state.loading && rows.isEmpty && _state.error == null)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text(
                          _query.isEmpty &&
                                  (_skills ||
                                      _filter == ProfileCapabilityFilter.all)
                              ? 'No ${_skills ? 'skills' : 'tools'} returned by this profile.'
                              : 'No matching capabilities.',
                        ),
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        final name = row.name;
                        final title = row.title;
                        final tools = row.tools;
                        final group = row.group;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!_skills &&
                                (index == 0 || rows[index - 1].group != group))
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  16,
                                  16,
                                  8,
                                ),
                                child: Text(
                                  switch (group) {
                                    ProfileCapabilityGroup.needsSetup =>
                                      'Needs setup',
                                    ProfileCapabilityGroup.enabled =>
                                      'Enabled capabilities',
                                    ProfileCapabilityGroup.disabled =>
                                      'Not enabled',
                                  },
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ExpansionTile(
                              key: ValueKey((_kind, row.identityKey)),
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              minTileHeight: 56,
                              childrenPadding: const EdgeInsets.fromLTRB(
                                16,
                                0,
                                16,
                                12,
                              ),
                              title: row.isRevoked
                                  ? Wrap(
                                      spacing: WingSpacing.sm,
                                      runSpacing: WingSpacing.xs,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          title,
                                          style: theme.textTheme.bodyLarge,
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: WingSpacing.sm,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: WingTokens.of(
                                              context,
                                            ).danger.withValues(alpha: 0.14),
                                            borderRadius: WingRadius.control,
                                            border: Border.all(
                                              color: WingTokens.of(
                                                context,
                                              ).danger.withValues(alpha: 0.35),
                                            ),
                                          ),
                                          child: Text(
                                            'Revoked',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: WingTokens.of(
                                                    context,
                                                  ).danger,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ),
                                      ],
                                    )
                                  : Text(
                                      title,
                                      style: theme.textTheme.bodyLarge,
                                    ),
                              subtitle: row.isRevoked
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          row.subtitle(_kind),
                                          style: metadataStyle,
                                        ),
                                        const SizedBox(height: WingSpacing.xs),
                                        Text(
                                          row.revoked!,
                                          style: WingTokens.of(context)
                                              .typography
                                              .body
                                              .copyWith(
                                                fontSize: 13,
                                                height: 1.35,
                                                color: WingTokens.of(
                                                  context,
                                                ).danger,
                                              ),
                                        ),
                                      ],
                                    )
                                  : Text(
                                      row.subtitle(_kind),
                                      style: metadataStyle,
                                    ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_skills)
                                    SizedBox.square(
                                      dimension: 48,
                                      child: StudioButtonPress(
                                        child: IconButton(
                                          tooltip:
                                              'Read instructions for $title',
                                          onPressed: () => _readSkill(row),
                                          icon: const Icon(
                                            Icons.visibility_outlined,
                                          ),
                                        ),
                                      ),
                                    ),
                                  CompactSwitch(
                                    semanticLabel: 'Enable $title',
                                    value: row.enabled,
                                    onChanged:
                                        (!_state.canToggle || row.isRevoked)
                                        ? null
                                        : (value) =>
                                              _toggleCapability(row, value),
                                  ),
                                ],
                              ),
                              expandedCrossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                if (row.isRevoked)
                                  Text(
                                    row.provenance == 'hub'
                                        ? 'This skill is revoked and disabled. Open Skill library to uninstall it from ${_session.profileName}.'
                                        : row.path != null
                                        ? 'This skill is revoked and disabled. Remove ${row.path} on the server to clear this notice.'
                                        : 'This skill is revoked and disabled. Remove this skill folder on the server to clear this notice.',
                                    style: metadataStyle,
                                  )
                                else
                                  Text(row.description),
                                if (!_skills)
                                  StudioButtonPress(
                                    child: IconButton(
                                      tooltip:
                                          'Setup and providers for $title',
                                      onPressed: _state.busy
                                          ? null
                                          : () => _session.reviewSetup(
                                              name,
                                              widget.onToolSetup,
                                            ),
                                      icon: const Icon(Icons.tune, size: 18),
                                    ),
                                  ),
                                if (!_skills && row.hasTools) ...[
                                  const SizedBox(height: 8),
                                  viewportSelection(
                                    SelectableText(
                                      tools.join(', '),
                                      selectionWidthStyle: .tight,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        );
                      },
                    ),
                ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
