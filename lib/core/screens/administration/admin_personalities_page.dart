import 'package:flutter/material.dart';

import '../../models/conversation_styles.dart';
import '../../services/administration_repository.dart';
import '../../services/profile_personalities_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';

/// Profile-scoped reusable conversation styles (`display.personality` and
/// `agent.personalities`).
class AdminPersonalitiesPage extends StatefulWidget {
  const AdminPersonalitiesPage({super.key, required this.profile});

  final ProfileAdministration profile;

  @override
  State<AdminPersonalitiesPage> createState() => _AdminPersonalitiesPageState();
}

class _AdminPersonalitiesPageState extends State<AdminPersonalitiesPage> {
  static const _scopeBanner =
      'Saved for this profile. Takes effect on the next turn. Separate from Identity (SOUL.md) and model defaults.';

  late final session = ProfilePersonalitiesSession(widget.profile);

  @override
  void initState() {
    super.initState();
    session.refresh();
  }

  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }

  Future<void> _apply(String nameOrEmpty) async {
    final outcome = await session.applyStyle(nameOrEmpty);
    if (!mounted) return;
    if (outcome == PersonalitySaveOutcome.confirmed) {
      final label = nameOrEmpty.isEmpty ? 'None (default)' : nameOrEmpty;
      adminMessage(context, 'Conversation style set to $label.');
    }
  }

  Future<void> _openEditor({ConversationStyle? editing}) async {
    session.clearActionError();
    final savedName = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _CustomStyleEditorSheet(session: session, editing: editing),
    );
    if (savedName != null && mounted) {
      adminMessage(context, 'Saved conversation style "$savedName".');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final state = session.state;
      final snapshot = state.snapshot;
      final busy = state.saving;

      return AdminPage(
        title: 'Conversation styles',
        scope: session.profile.label,
        actions: [
          StudioButtonPress(
            child: IconButton(
              tooltip: 'Add conversation style',
              icon: const Icon(Icons.add),
              onPressed: snapshot == null || busy ? null : () => _openEditor(),
            ),
          ),
        ],
        child: ReadRecovery(
          shouldRetry: () => session.state.canRecover,
          retry: session.refresh,
          child: StudioPageLoading(
            active: busy,
            label: 'Saving conversation style',
            child: StudioLoadingRegion(
              available: snapshot != null,
              busy: state.loading,
              label: 'Loading conversation styles',
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const AdminNotice(_scopeBanner),
                  if (state.error case final error?)
                    AdminNotice.error(
                      error,
                      retry: state.loading ? null : session.refresh,
                    ),
                  if (state.actionError case final actionError?)
                    AdminNotice.error(actionError),
                  if (snapshot != null) ...[
                    if (snapshot.hasUnknownConfiguredStyle)
                      AdminNotice(
                        'The configured style "${snapshot.rawConfiguredName}" is not defined in this profile. Choose any style below to replace it.',
                      ),
                    AdminGroup(
                      children: [
                        _StyleRadioTile(
                          title: 'None (default)',
                          subtitle: 'No conversation style overlay.',
                          selected: snapshot.activeName.isEmpty,
                          enabled: !busy,
                          onTap: () => _apply(''),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Custom styles',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (snapshot.customStyles.isEmpty)
                      const AdminNotice(
                        'No custom conversation styles yet. Use + to save a reusable style for this profile.',
                      )
                    else
                      AdminGroup(
                        children: [
                          for (final style in snapshot.customStyles)
                            _StyleRadioTile(
                              title: style.name,
                              subtitle: style.preview.isEmpty
                                  ? 'Custom prompt'
                                  : style.preview,
                              badge: style.overridesBuiltin
                                  ? 'Overrides built-in'
                                  : style.isLegacyRoot
                                  ? 'Legacy config'
                                  : null,
                              selected: snapshot.activeName == style.name,
                              enabled: !busy,
                              onTap: () => _apply(style.name),
                              trailing: StudioButtonPress(
                                child: IconButton(
                                  tooltip: 'Edit style',
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: busy
                                      ? null
                                      : () => _openEditor(editing: style),
                                ),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 16),
                    Text(
                      'Built-in styles (${snapshot.builtinStyles.length})',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    AdminGroup(
                      children: [
                        for (final style in snapshot.builtinStyles)
                          _StyleRadioTile(
                            title: style.name,
                            subtitle: style.preview,
                            selected: snapshot.activeName == style.name,
                            enabled: !busy,
                            onTap: () => _apply(style.name),
                          ),
                      ],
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
}

class _StyleRadioTile extends StatelessWidget {
  const _StyleRadioTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.badge,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final String? badge;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return StudioButtonPress(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        minTileHeight: 56,
        leading: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          color: selected ? scheme.primary : null,
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: WingRadius.control,
                ),
                child: Text(
                  badge!,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        trailing: trailing,
        enabled: enabled,
        onTap: enabled ? onTap : null,
      ),
    );
  }
}

class _CustomStyleEditorSheet extends StatefulWidget {
  const _CustomStyleEditorSheet({required this.session, this.editing});

  final ProfilePersonalitiesSession session;
  final ConversationStyle? editing;

  @override
  State<_CustomStyleEditorSheet> createState() =>
      _CustomStyleEditorSheetState();
}

class _CustomStyleEditorSheetState extends State<_CustomStyleEditorSheet> {
  late final _nameController = TextEditingController(
    text: widget.editing?.name ?? '',
  );
  late final _promptController = TextEditingController(
    text: widget.editing?.systemPrompt ?? '',
  );
  late bool _applyImmediately = widget.editing == null;
  String? _nameError;
  String? _promptError;
  bool _overridesBuiltin = false;

  bool get _isEditing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    _overridesBuiltin =
        widget.editing?.overridesBuiltin ??
        validateCustomStyleName(_nameController.text).overridesBuiltin;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _promptController.dispose();
    super.dispose();
  }

  void _onNameChanged(String value) {
    final validation = validateCustomStyleName(value);
    setState(() {
      _nameError = value.trim().isEmpty ? null : validation.error;
      _overridesBuiltin = validation.isValid && validation.overridesBuiltin;
    });
    widget.session.clearActionError();
  }

  void _onPromptChanged(String value) {
    if (_promptError != null && value.trim().isNotEmpty) {
      setState(() => _promptError = null);
    }
    widget.session.clearActionError();
  }

  Future<void> _submit() async {
    final validation = validateCustomStyleName(_nameController.text);
    final prompt = _promptController.text.trim();
    if (!validation.isValid || prompt.isEmpty) {
      setState(() {
        _nameError = validation.error;
        _promptError = prompt.isEmpty ? 'Enter a prompt for this style.' : null;
      });
      return;
    }

    FocusScope.of(context).unfocus();
    final outcome = await widget.session.saveCustomStyle(
      name: validation.folded,
      prompt: prompt,
      applyImmediately: _applyImmediately,
    );
    if (!mounted) return;
    if (outcome == PersonalitySaveOutcome.confirmed) {
      Navigator.pop(context, validation.folded);
    }
  }

  @override
  Widget build(BuildContext context) => StudioLoadingFrame(
    child: ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final state = widget.session.state;
        final saving = state.saving;
        return StudioPageLoading(
          active: saving,
          label: 'Saving conversation style',
          child: StudioFormSheet(
            actions: StudioFormActions(
              onCancel: saving ? null : () => Navigator.pop(context),
              onConfirm: saving ? null : _submit,
              confirmLabel: _isEditing ? 'Save changes' : 'Save style',
              busy: saving,
              progressLabel: 'Saving conversation style',
            ),
            children: [
              StudioFormHeader(
                title: Text(
                  _isEditing
                      ? 'Edit conversation style'
                      : 'Add conversation style',
                ),
              ),
              const SizedBox(height: 12),
              if (state.actionError case final actionError?)
                AdminNotice.error(actionError),
              viewportSelection(
                TextFormField(
                  key: const ValueKey('style-name-input'),
                  controller: _nameController,
                  enabled: !_isEditing && !saving,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Style name',
                    hintText: 'e.g. concise-reviewer',
                    errorText: _nameError,
                    helperText: _overridesBuiltin
                        ? 'Overrides the built-in style of the same name for this profile.'
                        : null,
                    helperMaxLines: 3,
                  ),
                  onChanged: _onNameChanged,
                  selectionWidthStyle: .tight,
                ),
              ),
              const SizedBox(height: 12),
              viewportSelection(
                TextFormField(
                  key: const ValueKey('style-prompt-input'),
                  controller: _promptController,
                  enabled: !saving,
                  minLines: 4,
                  maxLines: 8,
                  decoration: InputDecoration(
                    labelText: 'Style prompt',
                    hintText: 'Describe the tone, structure, or persona…',
                    errorText: _promptError,
                  ),
                  onChanged: _onPromptChanged,
                  selectionWidthStyle: .tight,
                ),
              ),
              if (widget.editing?.isStructured == true) ...[
                const SizedBox(height: 8),
                Text(
                  'Other structured fields (such as tone, style, or description) will be preserved.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 8),
              CompactSwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Apply style now'),
                subtitle: const Text('Takes effect on the next turn.'),
                value: _applyImmediately,
                onChanged: saving
                    ? null
                    : (val) => setState(() => _applyImmediately = val),
              ),
            ],
          ),
        );
      },
    ),
  );
}
