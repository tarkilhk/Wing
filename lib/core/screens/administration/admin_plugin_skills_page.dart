import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/profile_plugins.dart';
import '../../models/profile_skills.dart';
import '../../presentation/skill_document.dart';
import '../../services/profile_plugins_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/activity/activity_detail_actions.dart';
import '../../widgets/activity/skill_document_viewer.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';

/// Standalone screen opened from plugin detail to review and toggle
/// which skills inside a plugin bundle stay enabled for the profile.
class AdminPluginSkillsPage extends StatefulWidget {
  const AdminPluginSkillsPage({
    super.key,
    required this.session,
    required this.plugin,
    this.activation,
  });

  final ProfilePluginsSession session;
  final ProfilePlugin plugin;
  final PluginActivationReceipt? activation;

  @override
  State<AdminPluginSkillsPage> createState() => _AdminPluginSkillsPageState();
}

class _AdminPluginSkillsPageState extends State<AdminPluginSkillsPage> {
  List<PluginBundledSkill>? _skills;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final skills = await widget.session.loadBundledSkills(
        widget.plugin,
        activation: widget.activation,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _skills = skills;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _loading = false;
        _error = 'Could not load bundled skills: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PluginSkillsScaffold(
    session: widget.session,
    plugin: widget.plugin,
    skills: _skills,
    loading: _loading,
    error: _error,
    postInstall: false,
    onRetryLoad: _load,
    onSkipOrCancel: () => Navigator.pop(context),
    onSaved: (enabledCount, totalCount) {
      adminMessage(
        context,
        'Saved · $enabledCount of $totalCount skills active.',
      );
      Navigator.pop(context, (enabledCount, totalCount));
    },
  );
}

class PluginSkillsScaffold extends StatefulWidget {
  const PluginSkillsScaffold({
    super.key,
    required this.session,
    required this.plugin,
    required this.skills,
    required this.loading,
    required this.error,
    required this.postInstall,
    required this.onRetryLoad,
    required this.onSkipOrCancel,
    required this.onSaved,
  });

  final ProfilePluginsSession session;
  final ProfilePlugin plugin;
  final List<PluginBundledSkill>? skills;
  final bool loading;
  final String? error;
  final bool postInstall;
  final VoidCallback onRetryLoad;
  final VoidCallback onSkipOrCancel;
  final void Function(int enabledCount, int totalCount) onSaved;

  @override
  State<PluginSkillsScaffold> createState() => _PluginSkillsScaffoldState();
}

class _PluginSkillsScaffoldState extends State<PluginSkillsScaffold> {
  final _searchController = TextEditingController();
  String _query = '';
  Set<String>? _selected;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _syncFromSkills(widget.skills);
  }

  @override
  void didUpdateWidget(PluginSkillsScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.skills, widget.skills)) {
      _syncFromSkills(widget.skills);
    }
  }

  void _syncFromSkills(List<PluginBundledSkill>? skills) {
    if (skills == null) return;
    _selected = {
      for (final skill in skills)
        if (skill.enabled) skill.qualifiedName,
    };
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggle(String qualifiedName) {
    if (_saving || _selected == null) return;
    setState(() {
      final next = {..._selected!};
      if (!next.remove(qualifiedName)) {
        next.add(qualifiedName);
      }
      _selected = next;
      _saveError = null;
    });
  }

  void _selectAll(bool enabled) {
    final skills = widget.skills;
    if (_saving || skills == null) return;
    setState(() {
      _selected = enabled
          ? {for (final skill in skills) skill.qualifiedName}
          : <String>{};
      _saveError = null;
    });
  }

  Future<void> _openViewer(PluginBundledSkill skill) async {
    final selected = _selected ?? const <String>{};
    final initialEnabled = selected.contains(skill.qualifiedName);
    final updatedEnabled = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _BundledSkillViewerPage(
          session: widget.session,
          pluginName: widget.plugin.name,
          skill: skill,
          initialEnabled: initialEnabled,
        ),
      ),
    );
    if (!mounted || updatedEnabled == null || updatedEnabled == initialEnabled) {
      return;
    }
    _toggle(skill.qualifiedName);
  }

  Future<void> _apply() async {
    final skills = widget.skills;
    final selected = _selected;
    if (_saving || skills == null || selected == null) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.session.applyBundledSkillSelection(skills, selected);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      widget.onSaved(selected.length, skills.length);
    } catch (error) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _saving = false;
        _saveError = 'Could not save skill selection: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final skills = widget.skills ?? const <PluginBundledSkill>[];
    final selected = _selected ?? const <String>{};
    final needle = _query.trim().toLowerCase();
    final filtered = [
      for (final skill in skills)
        if (skill.matches(needle)) skill,
    ];
    final total = skills.length;
    final enabledCount = selected.length;
    final disabledCount = total - enabledCount;
    final changedCount = [
      for (final skill in skills)
        if (selected.contains(skill.qualifiedName) != skill.enabled) skill,
    ].length;

    final footer = !widget.loading && skills.isNotEmpty
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border(top: BorderSide(color: tokens.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.lg,
                  WingSpacing.sm,
                  WingSpacing.lg,
                  WingSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$enabledCount of $total enabled',
                            key: const ValueKey('plugin-skills-footer-count'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          Text(
                            disabledCount == 0
                                ? 'All active in ${widget.session.profileName}'
                                : '$disabledCount disabled in ${widget.session.profileName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: WingSpacing.sm),
                    StudioFormActions(
                      onCancel: _saving ? null : widget.onSkipOrCancel,
                      onConfirm: _saving || (!widget.postInstall && changedCount == 0)
                          ? null
                          : _apply,
                      cancelLabel: widget.postInstall
                          ? 'Keep all enabled'
                          : 'Cancel',
                      confirmLabel: 'Apply skill selection',
                      busy: _saving,
                      progressLabel: 'Saving skill selection',
                    ),
                  ],
                ),
              ),
            ),
          )
        : null;

    return AdminPage(
      title: widget.postInstall ? 'Choose skills' : 'Included skills',
      scope: '${widget.session.scopeLabel} · ${widget.plugin.name}',
      child: Column(
        children: [
          Expanded(
            child: StudioPageLoading(
              active: widget.loading || _saving,
              label: _saving ? 'Saving skill selection' : 'Loading bundled skills',
              child: widget.loading
                  ? const SizedBox.shrink()
                  : widget.error != null
                  ? ListView(
                      padding: const EdgeInsets.all(WingSpacing.lg),
                      children: [
                        AdminNotice.error(
                          widget.error!,
                          retry: widget.onRetryLoad,
                        ),
                      ],
                    )
                  : skills.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(WingSpacing.lg),
                      children: const [
                        AdminNotice('This plugin does not bundle any skills.'),
                      ],
                    )
                  : ListView(
                      padding: const EdgeInsets.all(WingSpacing.lg),
                      children: [
                        if (_saveError != null) ...[
                          AdminNotice.error(_saveError!),
                          const SizedBox(height: WingSpacing.md),
                        ],
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: WingSpacing.sm,
                          runSpacing: WingSpacing.xs,
                          children: [
                            Text(
                              '$enabledCount of $total skills selected',
                              key: const ValueKey(
                                'plugin-skills-selected-count',
                              ),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            Wrap(
                              spacing: WingSpacing.xs,
                              children: [
                                StudioButtonPress(
                                  child: ActionChip(
                                    key: const ValueKey(
                                      'plugin-skills-select-all',
                                    ),
                                    label: const Text('All'),
                                    onPressed: _saving || enabledCount == total
                                        ? null
                                        : () => _selectAll(true),
                                  ),
                                ),
                                StudioButtonPress(
                                  child: ActionChip(
                                    key: const ValueKey(
                                      'plugin-skills-select-none',
                                    ),
                                    label: const Text('None'),
                                    onPressed: _saving || enabledCount == 0
                                        ? null
                                        : () => _selectAll(false),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (skills.length > 5) ...[
                          const SizedBox(height: WingSpacing.sm),
                          viewportSelection(
                            TextField(
                              key: const ValueKey('plugin-skills-search'),
                              controller: _searchController,
                              decoration: InputDecoration(
                                labelText: 'Filter $total skills',
                                prefixIcon: const Icon(Icons.search),
                                suffixIcon: _query.isEmpty
                                    ? null
                                    : StudioButtonPress(
                                        child: IconButton(
                                          tooltip: 'Clear filter',
                                          onPressed: () {
                                            _searchController.clear();
                                            setState(() => _query = '');
                                          },
                                          icon: const Icon(Icons.close),
                                        ),
                                      ),
                              ),
                              onChanged: (value) =>
                                  setState(() => _query = value),
                              selectionWidthStyle: .tight,
                            ),
                          ),
                        ],
                        const SizedBox(height: WingSpacing.md),
                        if (filtered.isEmpty)
                          const AdminNotice(
                            'No bundled skills match this filter.',
                          )
                        else
                          AdminGroup(
                            children: [
                              for (final skill in filtered)
                                _BundledSkillRow(
                                  skill: skill,
                                  selected: selected.contains(
                                    skill.qualifiedName,
                                  ),
                                  disabled: _saving,
                                  onToggle: () => _toggle(skill.qualifiedName),
                                  onInspect: () => _openViewer(skill),
                                ),
                            ],
                          ),
                      ],
                    ),
            ),
          ),
          ?footer,
        ],
      ),
    );
  }
}

class _BundledSkillRow extends StatelessWidget {
  const _BundledSkillRow({
    required this.skill,
    required this.selected,
    required this.disabled,
    required this.onToggle,
    required this.onInspect,
  });

  final PluginBundledSkill skill;
  final bool selected;
  final bool disabled;
  final VoidCallback onToggle;
  final VoidCallback onInspect;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final checkInk = tokens.brightness == Brightness.dark
        ? const Color(0xFF0B1F1E)
        : Colors.white;
    return AnimatedOpacity(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: WingMotion.curve,
      opacity: selected ? 1.0 : 0.62,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: StudioButtonPress(
                child: InkWell(
                  key: ValueKey('plugin-skill-row-${skill.bareName}'),
                  onTap: disabled ? null : onToggle,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.md,
                      WingSpacing.md,
                      WingSpacing.sm,
                      WingSpacing.md,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: AnimatedContainer(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : WingMotion.fast,
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              color: selected
                                  ? tokens.accent
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: selected ? tokens.accent : tokens.muted,
                                width: 1.8,
                              ),
                            ),
                            child: selected
                                ? Icon(Icons.check, size: 14, color: checkInk)
                                : null,
                          ),
                        ),
                        const SizedBox(width: WingSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: WingSpacing.xs,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    skill.bareName,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (skill.hasLocalCopy)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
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
                                        'Also local',
                                        style: tokens.typography.label.copyWith(
                                          color: tokens.muted,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              if (skill.description.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  skill.description,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.muted,
                                    height: 1.38,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: tokens.border.withValues(alpha: 0.45),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: StudioButtonPress(
                  child: IconButton(
                    key: ValueKey('plugin-skill-eye-${skill.bareName}'),
                    tooltip: 'View ${skill.bareName} instructions',
                    onPressed: onInspect,
                    icon: const Icon(Icons.visibility_outlined, size: 20),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BundledSkillViewerPage extends StatefulWidget {
  const _BundledSkillViewerPage({
    required this.session,
    required this.pluginName,
    required this.skill,
    required this.initialEnabled,
  });

  final ProfilePluginsSession session;
  final String pluginName;
  final PluginBundledSkill skill;
  final bool initialEnabled;

  @override
  State<_BundledSkillViewerPage> createState() =>
      _BundledSkillViewerPageState();
}

class _BundledSkillViewerPageState extends State<_BundledSkillViewerPage> {
  SkillInstructions? _instructions;
  String? _error;
  bool _loading = true;
  late bool _enabled = widget.initialEnabled;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final doc = await widget.session.readBundledSkillDocument(widget.skill);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _instructions = doc;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _loading = false;
        _error = 'Could not read skill instructions: $error';
      });
    }
  }

  void _popWithSelection() => Navigator.pop(context, _enabled);

  @override
  Widget build(BuildContext context) {
    final instructions = _instructions;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _popWithSelection();
      },
      child: instructions == null
          ? AdminPage(
              title: widget.skill.bareName,
              scope: widget.session.scopeLabel,
              child: StudioPageLoading(
                active: _loading,
                label: 'Reading skill instructions',
                child: _loading
                    ? const SizedBox.shrink()
                    : ListView(
                        padding: const EdgeInsets.all(WingSpacing.lg),
                        children: [
                          AdminNotice.error(
                            _error ?? 'Could not read skill instructions.',
                            retry: _load,
                          ),
                        ],
                      ),
              ),
            )
          : SkillDocumentViewer(
              document: SkillDocument.fromReceived(
                name: instructions.name,
                content: instructions.content,
                sourcePath: instructions.sourcePath,
                description: widget.skill.description,
              ),
              createReader: () => widget.session.skillReader(
                SkillDocument.fromReceived(
                  name: instructions.name,
                  content: instructions.content,
                  sourcePath: instructions.sourcePath,
                  description: widget.skill.description,
                ).readerTarget,
              ),
              actions: [
                ActivityDetailAction(
                  label: _enabled ? 'Disable skill' : 'Enable skill',
                  icon: _enabled
                      ? Icons.check_box_outlined
                      : Icons.check_box_outline_blank,
                  onPressed: () => setState(() => _enabled = !_enabled),
                ),
              ],
              bodyBuilder: (context, child) {
                final tokens = WingTokens.of(context);
                final theme = Theme.of(context);
                return Column(
                  children: [
                    Expanded(child: child),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        border: Border(top: BorderSide(color: tokens.border)),
                      ),
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: WingSpacing.lg,
                            vertical: WingSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _enabled
                                          ? 'Enabled in ${widget.pluginName}'
                                          : 'Disabled in ${widget.pluginName}',
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    Text(
                                      widget.skill.qualifiedName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tokens.typography.mono.copyWith(
                                        fontSize: 12,
                                        color: tokens.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: WingSpacing.sm),
                              Semantics(
                                label: _enabled
                                    ? 'Disable ${widget.skill.bareName}'
                                    : 'Enable ${widget.skill.bareName}',
                                toggled: _enabled,
                                child: CompactSwitch(
                                  key: const ValueKey(
                                    'plugin-skill-viewer-switch',
                                  ),
                                  value: _enabled,
                                  onChanged: (value) =>
                                      setState(() => _enabled = value),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}
