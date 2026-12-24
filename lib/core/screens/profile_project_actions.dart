import 'dart:async';

import '../models/server_reference.dart';
import '../widgets/selection_viewport.dart';
import '../widgets/studio_form_actions.dart';
import '../models/project_icon.dart';
import '../theme/project_icon_glyphs.dart';
import '../widgets/project_icon_picker.dart';
import '../services/server_files_browser.dart';
import '../widgets/studio_error.dart';
import '../widgets/project_folder_picker.dart';
import 'package:flutter/material.dart';
import '../theme/wing_theme.dart';
import '../theme/wing_icons.dart';
import '../widgets/workspace_action_menu.dart';

import '../models/chat_list_view.dart';
import '../models/browser_actions.dart';
import '../models/hermes_profile.dart' show WorkspaceScope;
import '../services/chat_browser_data.dart';

typedef ProjectFilesOpener =
    FutureOr<void> Function(WorkspaceScope scope, BrowserProject project);

/// Dialog result returned by [ProjectEditorDialog] after a confirmed save.
typedef ProjectEditorResult = ({
  ProjectDraft draft,
  List<String>? agents,
});

const _projectColors = <String>[
  'hsl(0 68% 58%)',
  'hsl(30 68% 58%)',
  'hsl(60 68% 58%)',
  'hsl(90 68% 58%)',
  'hsl(120 68% 58%)',
  'hsl(150 68% 58%)',
  'hsl(180 68% 58%)',
  'hsl(210 68% 58%)',
  'hsl(240 68% 58%)',
  'hsl(270 68% 58%)',
  'hsl(300 68% 58%)',
  'hsl(330 68% 58%)',
];

Future<void> showProjectActions(
  BuildContext context,
  BrowserActionSession session, {
  ProjectFilesOpener? onBrowseProjectFiles,
  List<String>? sharedAgents,
  bool membershipUnknown = false,
  String? membershipError,
  Future<ProjectMembershipLookup> Function()? onVerifyMembership,
  Future<void> Function()? onUnshareFromCurrentAgent,
  List<String>? availableAgents,
  List<String>? initialAgents,
  Future<void> Function(ProjectDraft draft, List<String>? agents)?
  onSaveProjectWithAgents,
}) async {
  final visibleChoices = [
    for (final choice in session.choices)
      if (choice.action != BrowserAction.browseFiles ||
          onBrowseProjectFiles != null)
        choice,
  ];
  final choice = await showWorkspaceActionMenu(
    context,
    session.title,
    session.scope.profileName,
    [
      for (final choice in visibleChoices)
        (
          choice.action == BrowserAction.newChat ? 'new' : choice.action.name,
          choice.label,
          switch (choice.action) {
            BrowserAction.newChat => WingIcons.newChat,
            BrowserAction.browseFiles => Icons.folder_open_outlined,
            BrowserAction.editProject => Icons.edit_outlined,
            _ => Icons.delete_outline,
          },
          choice.enabled,
        ),
    ],
    keyPrefix: 'project-action',
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'new') {
    if (!await session.perform(BrowserAction.newChat) &&
        session.state.error != null) {
      throw StateError(session.state.error!);
    }
    return;
  }
  final action = BrowserAction.values.byName(choice);
  if (action == BrowserAction.browseFiles) {
    final project = session.project;
    if (project != null && onBrowseProjectFiles != null) {
      await onBrowseProjectFiles(session.scope, project);
    }
    return;
  }
  if (action == BrowserAction.editProject) {
    final resolvedAvailable = availableAgents ?? const <String>[];
    final resolvedInitial =
        initialAgents ?? session.projectAgents ?? [session.scope.profileName];
    await showDialog<ProjectEditorResult>(
      context: context,
      builder: (_) => ProjectEditorDialog.edit(
        project: session.project!,
        createFolders: session.createFilesBrowser,
        availableAgents: resolvedAvailable,
        initialAgents: resolvedInitial,
        onSaveWithAgents: onSaveProjectWithAgents,
        save: (draft) async {
          final saved = await session.perform(
            BrowserAction.editProject,
            name: draft.name,
            path: draft.replaceFolder ? draft.path : null,
            color: draft.color,
            icon: draft.icon,
          );
          if (!saved) {
            throw StateError(
              session.state.error ?? 'Could not save the project. Try again.',
            );
          }
        },
      ),
    );
    return;
  }
  await showProjectDeleteDialog(
    context,
    session,
    sharedAgents: sharedAgents ?? session.sharedAgents,
    membershipUnknown: membershipUnknown,
    membershipError: membershipError,
    onVerifyMembership: onVerifyMembership,
    onUnshareFromCurrentAgent: onUnshareFromCurrentAgent,
  );
}

/// Opens the Studio-styled project delete/unshare confirmation dialog (`U18`).
Future<void> showProjectDeleteDialog(
  BuildContext context,
  BrowserActionSession session, {
  List<String> sharedAgents = const [],
  bool membershipUnknown = false,
  String? membershipError,
  Future<ProjectMembershipLookup> Function()? onVerifyMembership,
  Future<void> Function()? onUnshareFromCurrentAgent,
}) => showDialog<void>(
  context: context,
  builder: (context) => _ProjectDeleteDialog(
    session: session,
    sharedAgents: sharedAgents,
    membershipUnknown: membershipUnknown,
    membershipError: membershipError,
    onVerifyMembership: onVerifyMembership,
    onUnshareFromCurrentAgent: onUnshareFromCurrentAgent,
  ),
);

Widget projectAvatar(
  BuildContext context,
  BrowserProject project, {
  double size = 36,
}) {
  final scheme = Theme.of(context).colorScheme;
  final color = _parseProjectColor(project.color) ?? scheme.secondary;
  final icon = ProjectIconGlyphs.of(project.icon);
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: WingRadius.control,
    ),
    alignment: Alignment.center,
    child: Icon(icon, size: (size * 0.55).clamp(16.0, 24.0), color: color),
  );
}

class _ProjectDeleteDialog extends StatefulWidget {
  const _ProjectDeleteDialog({
    required this.session,
    this.sharedAgents = const [],
    this.membershipUnknown = false,
    this.membershipError,
    this.onVerifyMembership,
    this.onUnshareFromCurrentAgent,
  });
  final BrowserActionSession session;
  final List<String> sharedAgents;
  final bool membershipUnknown;
  final String? membershipError;
  final Future<ProjectMembershipLookup> Function()? onVerifyMembership;
  final Future<void> Function()? onUnshareFromCurrentAgent;

  @override
  State<_ProjectDeleteDialog> createState() => _ProjectDeleteDialogState();
}

class _ProjectDeleteDialogState extends State<_ProjectDeleteDialog> {
  late List<String> _sharedAgents = List<String>.of(widget.sharedAgents);
  late bool _membershipUnknown = widget.membershipUnknown;
  late String? _membershipError = widget.membershipError;
  bool _verifying = false;
  bool _unsharing = false;
  String? _unshareError;

  bool get _pending => widget.session.state.submitting || _unsharing || _verifying;
  String? get _error => _unshareError ?? widget.session.state.error;
  String get _currentAgent => widget.session.scope.profileName;
  List<String> get _otherAgents => [
    for (final agent in _sharedAgents)
      if (agent.trim().isNotEmpty && agent != _currentAgent) agent,
  ];
  bool get _isShared => !_membershipUnknown && _sharedAgents.length > 1;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  Future<void> _verifyMembership() async {
    final verify = widget.onVerifyMembership;
    if (_pending || verify == null) return;
    setState(() {
      _verifying = true;
      _unshareError = null;
    });
    try {
      final result = await verify();
      if (!mounted) return;
      setState(() {
        if (result.isUnknown) {
          _membershipUnknown = true;
          _membershipError = result.error;
        } else {
          _membershipUnknown = false;
          _membershipError = null;
          _sharedAgents = List<String>.of(result.agents);
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _membershipUnknown = true;
        _membershipError = describeProjectMembershipError(error);
      });
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  Future<void> _delete() async {
    if (_pending || _membershipUnknown) return;
    if (_unshareError != null) setState(() => _unshareError = null);
    final verify = widget.onVerifyMembership;
    if (verify != null) {
      final wasShared = _isShared;
      final previousAgents = Set<String>.of(_sharedAgents);
      setState(() => _verifying = true);
      final ProjectMembershipLookup fresh;
      try {
        fresh = await verify();
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _verifying = false;
          _membershipUnknown = true;
          _membershipError = describeProjectMembershipError(error);
        });
        return;
      }
      if (!mounted) return;
      if (fresh.isUnknown) {
        setState(() {
          _verifying = false;
          _membershipUnknown = true;
          _membershipError = fresh.error;
        });
        return;
      }
      if (fresh.isShared &&
          (!wasShared ||
              fresh.agents.any((agent) => !previousAgents.contains(agent)))) {
        final others = [
          for (final agent in fresh.agents)
            if (agent.trim().isNotEmpty && agent != _currentAgent) agent,
        ];
        setState(() {
          _verifying = false;
          _membershipUnknown = false;
          _membershipError = null;
          _sharedAgents = List<String>.of(fresh.agents);
          _unshareError = others.isEmpty
              ? 'This project is now shared across multiple agents. Review the options before deleting.'
              : 'This project is now shared with ${others.join(', ')}. Review the options before deleting.';
        });
        return;
      }
      setState(() {
        _verifying = false;
        _membershipUnknown = false;
        _membershipError = null;
        _sharedAgents = List<String>.of(fresh.agents);
      });
    }
    if (await widget.session.perform(BrowserAction.delete) && mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _unshare() async {
    final action = widget.onUnshareFromCurrentAgent;
    if (_pending || action == null) return;
    setState(() {
      _unsharing = true;
      _unshareError = null;
    });
    try {
      await action();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(
          () => _unshareError = error is StateError
              ? error.message.toString()
              : 'Could not remove this project from $_currentAgent. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _unsharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final others = _otherAgents;
    final shared = _isShared;
    final unknown = _membershipUnknown;
    final colors = Theme.of(context).colorScheme;
    final deletingOrVerifying = widget.session.state.submitting || _verifying;
    return PopScope(
      canPop: !_pending,
      child: StudioDialog(
        scrollable: true,
        title: Text(shared ? 'Remove shared project?' : 'Delete project?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (unknown) ...[
              Text(
                'Could not verify whether "${widget.session.title}" is shared with other agents. Global deletion is disabled until current membership is verified.',
              ),
              const SizedBox(height: 12),
              if (widget.onVerifyMembership != null)
                StudioRetryNotice(
                  key: const ValueKey('project-membership-retry'),
                  message:
                      _membershipError ??
                      'Could not verify which agents share this project. Retry before deleting.',
                  onRetry: _verifyMembership,
                  busy: _verifying,
                  tooltip: 'Retry membership check',
                )
              else
                StudioError(
                  _membershipError ??
                      'Could not verify which agents share this project. Retry before deleting.',
                ),
            ] else if (shared) ...[
              Text(
                others.isEmpty
                    ? '"${widget.session.title}" is shared across multiple agents. Removing it from $_currentAgent keeps the project for other agents. Deleting it for all agents removes it everywhere; files on the host will not be deleted.'
                    : '"${widget.session.title}" is shared with ${others.join(', ')}. Removing it from $_currentAgent keeps the project for ${others.join(', ')}. Deleting it for all agents removes it everywhere; files on the host will not be deleted.',
              ),
              const SizedBox(height: 12),
              StudioButtonPress(
                child: TextButton(
                  key: const ValueKey('project-delete-all-confirm'),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.error,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                  ),
                  onPressed: _pending ? null : _delete,
                  child: const Text('Delete for all agents'),
                ),
              ),
            ] else
              Text(
                'Remove "${widget.session.title}" from Hermes? Its chats will remain in Recents and All chats. Files on the host will not be deleted.',
              ),
            if (!unknown)
              if (_error case final failure?) ...[
                const SizedBox(height: 12),
                StudioError(failure),
              ],
          ],
        ),
        actions: [
          if (unknown)
            StudioFormActions(
              onCancel: _pending ? null : () => Navigator.pop(context),
              onConfirm: null,
              confirmKey: const ValueKey('project-delete-confirm'),
              confirmLabel: 'Delete project',
              confirmIcon: Icons.delete_outline,
              destructive: true,
              busy: false,
            )
          else if (shared)
            StudioFormActions(
              onCancel: _pending ? null : () => Navigator.pop(context),
              onConfirm:
                  _pending || widget.onUnshareFromCurrentAgent == null
                  ? null
                  : _unshare,
              confirmKey: const ValueKey('project-unshare-confirm'),
              confirmLabel: 'Remove from this agent',
              confirmIcon: Icons.link_off,
              caution: !deletingOrVerifying,
              destructive: deletingOrVerifying,
              busy: _pending,
              progressLabel: _verifying
                  ? 'Checking project membership'
                  : widget.session.state.submitting
                  ? 'Deleting project for all agents'
                  : 'Removing from this agent',
            )
          else
            StudioFormActions(
              onCancel: _pending ? null : () => Navigator.pop(context),
              onConfirm: _pending ? null : _delete,
              confirmKey: const ValueKey('project-delete-confirm'),
              confirmLabel: 'Delete project',
              confirmIcon: Icons.delete_outline,
              destructive: true,
              busy: _pending,
              progressLabel: _verifying
                  ? 'Checking project membership'
                  : 'Deleting project',
            ),
        ],
      ),
    );
  }
}

class _ProjectAppearancePicker extends StatelessWidget {
  const _ProjectAppearancePicker({
    required this.color,
    required this.icon,
    required this.enabled,
    required this.onColor,
    required this.onIcon,
  });

  final String color;
  final String icon;
  final bool enabled;
  final ValueChanged<String> onColor;
  final ValueChanged<String> onIcon;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Color'),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _ChoiceButton(
            key: const ValueKey('project-color-none'),
            selected: color.isEmpty,
            label: 'Default color',
            onPressed: !enabled ? null : () => onColor(''),
            child: const Icon(Icons.block, size: 20),
          ),
          for (var index = 0; index < _projectColors.length; index++)
            _ChoiceButton(
              key: ValueKey('project-color-$index'),
              selected: color == _projectColors[index],
              label: 'Color ${index + 1}',
              onPressed: !enabled ? null : () => onColor(_projectColors[index]),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _parseProjectColor(_projectColors[index]),
                  shape: BoxShape.circle,
                ),
                child: const SizedBox.square(dimension: 20),
              ),
            ),
        ],
      ),
      const SizedBox(height: 20),
      const Text('Icon'),
      const SizedBox(height: 8),
      Row(
        children: [
          StudioButtonPress(
            child: IconButton(
              key: const ValueKey('project-choose-icon'),
              tooltip: 'Choose project icon',
              style: IconButton.styleFrom(
                backgroundColor:
                    (_parseProjectColor(color) ??
                            Theme.of(context).colorScheme.primary)
                        .withValues(alpha: .16),
                foregroundColor:
                    _parseProjectColor(color) ??
                    Theme.of(context).colorScheme.primary,
              ),
              onPressed: !enabled
                  ? null
                  : () async {
                      final chosen = await showProjectIconPicker(
                        context,
                        initialIcon: icon,
                        color: _parseProjectColor(color),
                      );
                      if (chosen != null && context.mounted) onIcon(chosen);
                    },
              icon: Icon(ProjectIconGlyphs.of(icon)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(projectIconLabel(icon))),
        ],
      ),
    ],
  );
}

/// Creation and editing share one name, primary-folder and appearance draft.
class ProjectEditorDialog extends StatefulWidget {
  const ProjectEditorDialog.create({
    super.key,
    required this.createFolders,
    required this.save,
    required Future<String> Function() this.loadDefaultFolder,
    this.availableAgents = const [],
    this.initialAgents = const [],
    this.onSaveWithAgents,
  }) : project = null;

  const ProjectEditorDialog.edit({
    super.key,
    required BrowserProject this.project,
    required this.createFolders,
    required this.save,
    this.availableAgents = const [],
    this.initialAgents = const [],
    this.onSaveWithAgents,
  }) : loadDefaultFolder = null;

  final Future<String> Function()? loadDefaultFolder;
  final BrowserProject? project;
  final ServerFilesBrowser Function() createFolders;
  final Future<void> Function(ProjectDraft) save;
  final List<String> availableAgents;
  final List<String> initialAgents;
  final Future<void> Function(ProjectDraft draft, List<String>? agents)?
  onSaveWithAgents;

  @override
  State<ProjectEditorDialog> createState() => _ProjectEditorDialogState();
}

class _ProjectEditorDialogState extends State<ProjectEditorDialog> {
  late final _name = TextEditingController(text: widget.project?.name ?? '');
  final _errorScroll = ScrollController();
  late final _location = TextEditingController(
    text: widget.project?.directory ?? '',
  );
  String get _path => _location.text.trim();
  String? _defaultFolder;
  bool _customFolder = false;
  bool _loadingFolder = false;
  String? _folderFailure;
  late String _color = widget.project?.color ?? '';
  late String _icon = widget.project?.icon ?? 'folder-library';
  late final List<String> _availableAgents = _dedupeAgents(
    widget.availableAgents,
  );
  late final List<String> _selectedAgents = _initialSelectedAgents();
  bool get _showsAgents => _availableAgents.length > 1;
  bool get _editing => widget.project != null;
  bool _pending = false;
  String? _failure;

  static List<String> _dedupeAgents(List<String> agents) {
    final seen = <String>{};
    return [
      for (final agent in agents)
        if (agent.trim().isNotEmpty && seen.add(agent.trim())) agent.trim(),
    ];
  }

  List<String> _initialSelectedAgents() {
    if (_availableAgents.length <= 1) return const [];
    final availableSet = _availableAgents.toSet();
    final initial = [
      for (final agent in _dedupeAgents(widget.initialAgents))
        if (availableSet.contains(agent)) agent,
    ];
    return initial.isEmpty ? [_availableAgents.first] : initial;
  }

  void _toggleAgent(String agent, bool selected) {
    if (_pending) return;
    if (selected) {
      if (!_selectedAgents.contains(agent)) {
        setState(() => _selectedAgents.add(agent));
      }
    } else if (_selectedAgents.length > 1) {
      setState(() => _selectedAgents.remove(agent));
    }
  }

  @override
  void initState() {
    super.initState();
    if (!_editing) unawaited(_loadDefaultFolder());
  }

  Future<void> _loadDefaultFolder() async {
    setState(() {
      _loadingFolder = true;
      _folderFailure = null;
    });
    try {
      final folder = await widget.loadDefaultFolder!();
      if (!mounted) return;
      setState(() {
        _defaultFolder = folder;
        _suggestFolder();
      });
    } catch (_) {
      if (mounted && !_customFolder) {
        setState(() {
          _folderFailure =
              'Could not load the profile folder. Retry or choose a location.';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingFolder = false);
    }
  }

  void _suggestFolder() {
    final base = _defaultFolder;
    if (_editing || _customFolder || base == null) return;
    final folderName = _name.text
        .replaceAllMapped(
          RegExp(r'([a-z0-9])([A-Z])'),
          (m) => '${m[1]}-${m[2]}',
        )
        .replaceAllMapped(
          RegExp(r'([A-Z])([A-Z][a-z])'),
          (m) => '${m[1]}-${m[2]}',
        )
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    _location.text = folderName.isEmpty
        ? base
        : ServerReferencePath.pathContext.join(base, folderName);
  }

  @override
  void dispose() {
    _name.dispose();
    _location.dispose();
    _errorScroll.dispose();
    super.dispose();
  }

  Future<void> _chooseFolder() async {
    final path = await showDialog<String>(
      context: context,
      builder: (_) => ProjectFolderPickerDialog(
        createBrowser: widget.createFolders,
        initialPath: _editing || _customFolder
            ? (_path.isEmpty ? null : _path)
            : _defaultFolder,
      ),
    );
    if (!mounted || path == null) return;
    setState(() {
      _customFolder = true;
      _location.text = path;
      _folderFailure = null;
    });
  }

  Future<void> _save() async {
    if (_pending || _name.text.trim().isEmpty || _path.isEmpty) return;
    setState(() {
      _pending = true;
      _failure = null;
    });
    final draft = (
      name: _name.text.trim(),
      path: _path,
      color: _color,
      icon: _icon,
      replaceFolder: !_editing || _customFolder,
    );
    final selectedAgents = _showsAgents
        ? List<String>.unmodifiable(_selectedAgents)
        : null;
    try {
      if (widget.onSaveWithAgents != null) {
        await widget.onSaveWithAgents!(draft, selectedAgents);
      } else {
        await widget.save(draft);
      }
      if (mounted) {
        Navigator.pop<ProjectEditorResult>(context, (
          draft: draft,
          agents: selectedAgents,
        ));
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _failure = error is StateError
              ? error.message.toString()
              : error.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_pending,
    child: StudioDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(_editing ? 'Edit project' : 'New project'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                projectAvatar(
                  context,
                  BrowserProject(
                    id: 'draft',
                    name: _name.text,
                    color: _color,
                    icon: _icon,
                  ),
                  size: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: viewportSelection(
                    TextField(
                      key: const ValueKey('project-name-field'),
                      controller: _name,
                      enabled: !_pending,
                      maxLength: 200,
                      onChanged: (_) => setState(_suggestFolder),
                      decoration: const InputDecoration(
                        labelText: 'Project name',
                        counterText: '',
                      ),
                      selectionWidthStyle: .tight,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _editing
                      ? Text(
                          _path,
                          key: const ValueKey('project-chosen-folder'),
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      : viewportSelection(
                          TextField(
                            key: const ValueKey('project-folder-field'),
                            controller: _location,
                            enabled: !_pending,
                            onChanged: (_) => setState(() {
                              _customFolder = true;
                              _folderFailure = null;
                            }),
                            decoration: const InputDecoration(
                              labelText: 'Folder location',
                            ),
                            selectionWidthStyle: .tight,
                          ),
                        ),
                ),
                const SizedBox(width: 8),
                if (_loadingFolder)
                  SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      value: MediaQuery.disableAnimationsOf(context)
                          ? .75
                          : null,
                      strokeWidth: 2,
                      semanticsLabel: 'Loading profile folder',
                    ),
                  ),
                StudioButtonPress(
                  child: IconButton.outlined(
                    key: const ValueKey('project-choose-folder'),
                    tooltip: _editing
                        ? 'Change project folder'
                        : 'Choose project folder',
                    onPressed: _pending ? null : _chooseFolder,
                    icon: const Icon(Icons.folder_open_outlined),
                  ),
                ),
              ],
            ),
            if (_folderFailure case final failure?)
              Row(
                children: [
                  Expanded(child: StudioError(failure)),
                  StudioButtonPress(
                    child: IconButton(
                      tooltip: 'Retry profile folder',
                      onPressed: _loadingFolder || _pending
                          ? null
                          : () => unawaited(_loadDefaultFolder()),
                      icon: const Icon(Icons.refresh),
                    ),
                  ),
                ],
              ),
            if (_editing) ...[
              const SizedBox(height: 4),
              Text(
                'Choosing a folder replaces the project’s folder links. Chats keep their working folders.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 20),
            _ProjectAppearancePicker(
              color: _color,
              icon: _icon,
              enabled: !_pending,
              onColor: (value) => setState(() => _color = value),
              onIcon: (value) => setState(() => _icon = value),
            ),
            if (_showsAgents) ...[
              const SizedBox(height: 20),
              const Text('Agents'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final agent in _availableAgents)
                    StudioButtonPress(
                      child: FilterChip(
                        key: ValueKey('project-agent-chip-$agent'),
                        showCheckmark: false,
                        label: Text(agent),
                        selected: _selectedAgents.contains(agent),
                        onSelected: _pending
                            ? null
                            : (selected) => _toggleAgent(agent, selected),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_failure != null) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 120),
                  child: Scrollbar(
                    controller: _errorScroll,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      key: const ValueKey('project-save-error'),
                      controller: _errorScroll,
                      primary: false,
                      child: DefaultTextStyle.merge(
                        style: Theme.of(context).textTheme.bodySmall,
                        child: StudioError(_failure!),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              StudioFormActions(
                onCancel: _pending ? null : () => Navigator.pop(context),
                onConfirm:
                    _pending || _name.text.trim().isEmpty || _path.isEmpty
                    ? null
                    : _save,
                confirmLabel: _editing ? 'Save changes' : 'Create project',
                busy: _pending,
                progressLabel: _editing ? 'Saving project' : 'Creating project',
                confirmKey: ValueKey(
                  _editing ? 'project-edit-confirm' : 'project-create-confirm',
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
    super.key,
    required this.selected,
    required this.label,
    required this.onPressed,
    required this.child,
  });

  final bool selected;
  final String label;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    selected: selected,
    child: StudioButtonPress(
      child: IconButton(
        tooltip: label,
        isSelected: selected,
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => selected
                ? Theme.of(context).colorScheme.primaryContainer
                : null,
          ),
          side: WidgetStateProperty.resolveWith((states) {
            final colors = Theme.of(context).colorScheme;
            if (states.contains(WidgetState.disabled)) {
              return BorderSide(color: colors.outlineVariant);
            }
            if (states.contains(WidgetState.focused)) {
              return BorderSide(color: colors.primary, width: 3);
            }
            return null;
          }),
        ),
        onPressed: onPressed,
        icon: child,
      ),
    ),
  );
}

Color? _parseProjectColor(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  final hex = RegExp(r'^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$').firstMatch(value);
  if (hex != null) {
    var digits = hex.group(1)!;
    if (digits.length == 3) {
      digits = digits.split('').map((digit) => '$digit$digit').join();
    }
    return Color(0xff000000 | int.parse(digits, radix: 16));
  }
  final hsl = RegExp(
    r'^hsl\(\s*(-?\d+(?:\.\d+)?)\s*[, ]\s*(\d+(?:\.\d+)?)%\s*[, ]\s*(\d+(?:\.\d+)?)%\s*\)$',
    caseSensitive: false,
  ).firstMatch(value);
  if (hsl == null) return null;
  final hue = double.parse(hsl.group(1)!) % 360;
  final saturation = double.parse(hsl.group(2)!).clamp(0, 100) / 100;
  final lightness = double.parse(hsl.group(3)!).clamp(0, 100) / 100;
  return HSLColor.fromAHSL(
    1,
    hue < 0 ? hue + 360 : hue,
    saturation,
    lightness,
  ).toColor();
}
