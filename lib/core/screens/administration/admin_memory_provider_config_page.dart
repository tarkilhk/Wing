import 'package:flutter/material.dart';

import '../../models/memory_layers.dart';
import '../../models/settings_edit.dart';
import '../../services/administration_repository.dart';
import '../../services/memory_layers_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/studio_select.dart';
import 'admin_widgets.dart';

/// Full schema-driven configuration editor for an external memory provider
/// (e.g. Hindsight). Evaluates `when` conditions live against draft values so
/// duplicate keys under inactive branches stay hidden.
class AdminMemoryProviderConfigPage extends StatefulWidget {
  const AdminMemoryProviderConfigPage({
    super.key,
    required this.profile,
    required this.providerName,
    this.providerLabel,
    this.initialConfig,
    this.layersSession,
  });

  final ProfileAdministration profile;
  final String providerName;
  final String? providerLabel;
  final MemoryProviderConfig? initialConfig;
  final MemoryLayersSession? layersSession;

  @override
  State<AdminMemoryProviderConfigPage> createState() =>
      _AdminMemoryProviderConfigPageState();
}

class _AdminMemoryProviderConfigPageState
    extends State<AdminMemoryProviderConfigPage> {
  static const _connectionKeys = <String>{
    'mode',
    'api_url',
    'base_url',
    'url',
    'host',
    'port',
    'api_key',
    'token',
    'auth_token',
    'hindsight_api_url',
    'hindsight_api_key',
    'llm_provider',
    'llm_model',
    'llm_api_key',
    'embed_provider',
    'embed_model',
  };

  static const _bankKeys = <String>{
    'bank_id',
    'bank_name',
    'namespace',
    'project',
    'tenant',
    'user_id',
    'memory_mode',
    'mission',
    'bank_mission',
    'reflect_mode',
  };

  static const _recallKeys = <String>{
    'recall_budget',
    'auto_recall',
    'auto_retain',
    'retain_every_n_turns',
    'max_recall_tokens',
    'recall_max_tokens',
    'recall_limit',
    'recall_top_k',
    'prefetch',
    'retain_mode',
  };

  final _noticeAnchor = GlobalKey();
  late final MemoryLayersSession _session =
      widget.layersSession ?? MemoryLayersSession(widget.profile);
  late final bool _ownsSession = widget.layersSession == null;

  MemoryProviderConfig? _config;
  final _baselineValues = <String, Object?>{};
  final _draftValues = <String, Object?>{};
  final _branchDraftValues = <String, Object?>{};
  final _editedBranches = <String>{};
  final _secretDrafts = <String, String>{};
  final _controllers = <String, TextEditingController>{};
  final _fieldErrors = <String, String>{};
  bool _showValidation = false;
  bool _advancedExpanded = false;
  bool _leave = false;
  String? _localError;

  String get _title =>
      _config?.label ??
      widget.providerLabel ??
      memoryProviderDisplayName(widget.providerName);

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSessionChanged);
    final seed =
        widget.initialConfig ?? _session.state.configFor(widget.providerName);
    if (seed != null) {
      _hydrate(seed);
    } else {
      _loadConfig();
    }
  }

  @override
  void dispose() {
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
    setState(() {});
  }

  Future<void> _loadConfig() async {
    setState(() => _localError = null);
    final loaded = await _session.loadProviderConfig(widget.providerName);
    if (!mounted) return;
    if (loaded != null) {
      setState(() => _hydrate(loaded));
    }
  }

  String _branchId(MemoryProviderField field, int index) =>
      '${field.key}#$index';

  void _hydrate(MemoryProviderConfig config) {
    _config = config;
    final initial = config.initialValues();
    _baselineValues
      ..clear()
      ..addAll(initial);
    _draftValues
      ..clear()
      ..addAll(initial);
    _branchDraftValues.clear();
    _editedBranches.clear();
    _secretDrafts.clear();
    _fieldErrors.clear();
    _showValidation = false;
    _localError = null;

    for (var i = 0; i < config.fields.length; i++) {
      final field = config.fields[i];
      final id = _branchId(field, i);
      if (field.kind != MemoryProviderFieldKind.secret) {
        _branchDraftValues[id] = field.value;
      }
      final controller = _controllers.putIfAbsent(
        id,
        TextEditingController.new,
      );
      final text = field.kind == MemoryProviderFieldKind.secret
          ? ''
          : (field.value?.toString() ?? '');
      if (controller.text != text) {
        controller.text = text;
      }
    }
  }

  List<({MemoryProviderField field, int index})> _visibleEntries() {
    final config = _config;
    if (config == null) return const [];
    final result = <({MemoryProviderField field, int index})>[];
    for (var i = 0; i < config.fields.length; i++) {
      final field = config.fields[i];
      if (field.matchesWhen(_draftValues)) {
        result.add((field: field, index: i));
      }
    }
    return result;
  }

  void _syncNewlyVisibleBranches(Set<String> previouslyVisibleIds) {
    final config = _config;
    if (config == null) return;
    for (var i = 0; i < config.fields.length; i++) {
      final field = config.fields[i];
      if (!field.matchesWhen(_draftValues)) continue;
      final id = _branchId(field, i);
      if (previouslyVisibleIds.contains(id)) continue;
      if (field.kind == MemoryProviderFieldKind.secret) {
        final controller = _controllers.putIfAbsent(
          id,
          TextEditingController.new,
        );
        final secretText = _secretDrafts[field.key] ?? '';
        if (controller.text != secretText) {
          controller.text = secretText;
        }
        continue;
      }
      final branchVal = _editedBranches.contains(id)
          ? _branchDraftValues[id]
          : field.value;
      _branchDraftValues[id] = branchVal;
      _draftValues[field.key] = branchVal;
      final controller = _controllers.putIfAbsent(
        id,
        TextEditingController.new,
      );
      final text = branchVal?.toString() ?? '';
      if (controller.text != text) {
        controller.text = text;
      }
    }
  }

  void _updateValue(
    MemoryProviderField field,
    int index,
    Object? nextValue,
  ) {
    if (_session.state.savingConfig) return;
    final previousVisible = {
      for (final entry in _visibleEntries())
        _branchId(entry.field, entry.index),
    };
    final id = _branchId(field, index);
    setState(() {
      if (field.kind == MemoryProviderFieldKind.secret) {
        final text = nextValue?.toString() ?? '';
        if (text.trim().isEmpty) {
          _secretDrafts.remove(field.key);
        } else {
          _secretDrafts[field.key] = text;
        }
      } else {
        _editedBranches.add(id);
        _branchDraftValues[id] = nextValue;
        _draftValues[field.key] = nextValue;
      }
      _syncNewlyVisibleBranches(previousVisible);
      final problem = field.validate(nextValue, alreadySet: field.isSet);
      if (problem == null) {
        _fieldErrors.remove(id);
      } else {
        _fieldErrors[id] = problem;
      }
      _localError = null;
      _session.clearActionError();
    });
  }

  bool _isEntryDirty(MemoryProviderField field, int index) {
    if (field.kind == MemoryProviderFieldKind.secret) {
      return (_secretDrafts[field.key]?.trim().isNotEmpty ?? false);
    }
    final current = _draftValues[field.key];
    final baseline = _baselineValues[field.key];
    return !sameSetting(current, baseline);
  }

  int get _dirtyCount {
    final visible = _visibleEntries();
    final dirtyKeys = <String>{};
    for (final entry in visible) {
      if (_isEntryDirty(entry.field, entry.index)) {
        dirtyKeys.add(entry.field.key);
      }
    }
    return dirtyKeys.length;
  }

  Future<void> _close() async {
    if (_session.state.savingConfig) return;
    if (_dirtyCount > 0 &&
        !await adminConfirm(
          context,
          'Discard edits?',
          'Your unsaved changes to $_title will be discarded.',
          action: 'Discard',
          actionIcon: Icons.delete_outline,
          destructive: true,
        )) {
      return;
    }
    if (mounted) {
      setState(() => _leave = true);
      Navigator.pop(context);
    }
  }

  Future<void> _save() async {
    final config = _config;
    if (config == null || _session.state.savingConfig || _dirtyCount == 0) {
      return;
    }
    FocusScope.of(context).unfocus();

    final visible = _visibleEntries();
    final errors = <String, String>{};
    var hasAdvancedError = false;
    final sections = _partitionSections(visible);
    final advancedIds = {
      for (final entry in sections.advanced)
        _branchId(entry.field, entry.index),
    };

    for (final entry in visible) {
      final field = entry.field;
      final id = _branchId(field, entry.index);
      final raw = field.kind == MemoryProviderFieldKind.secret
          ? (_secretDrafts[field.key] ?? '')
          : _draftValues[field.key];
      final problem = field.validate(raw, alreadySet: field.isSet);
      if (problem != null) {
        errors[id] = problem;
        if (advancedIds.contains(id)) {
          hasAdvancedError = true;
        }
      }
    }

    if (errors.isNotEmpty) {
      setState(() {
        _fieldErrors
          ..clear()
          ..addAll(errors);
        _showValidation = true;
        if (hasAdvancedError) {
          _advancedExpanded = true;
        }
        _localError = 'Review the highlighted fields before saving.';
      });
      revealAdminNotice(context, _noticeAnchor);
      return;
    }

    final payload = <String, Object?>{};
    for (final entry in visible) {
      final field = entry.field;
      if (field.kind == MemoryProviderFieldKind.secret) {
        final secret = _secretDrafts[field.key]?.trim() ?? '';
        if (secret.isNotEmpty) {
          payload[field.key] = secret;
        }
        continue;
      }
      if (_isEntryDirty(field, entry.index) ||
          _editedBranches.contains(_branchId(field, entry.index)) ||
          field.when != null) {
        payload[field.key] = field.coerceForSubmit(_draftValues[field.key]);
      }
    }

    final saved = await _session.saveProviderConfig(
      widget.providerName,
      payload,
      schema: config,
    );
    if (!mounted) return;
    if (saved) {
      final refreshed = _session.state.configFor(widget.providerName);
      if (refreshed != null) {
        setState(() => _hydrate(refreshed));
      }
      adminMessage(context, '$_title configuration saved.');
    } else {
      revealAdminNotice(context, _noticeAnchor);
    }
  }

  ({
    List<({MemoryProviderField field, int index})> connection,
    List<({MemoryProviderField field, int index})> bank,
    List<({MemoryProviderField field, int index})> recall,
    List<({MemoryProviderField field, int index})> general,
    List<({MemoryProviderField field, int index})> advanced,
  }) _partitionSections(
    List<({MemoryProviderField field, int index})> visible,
  ) {
    final connection = <({MemoryProviderField field, int index})>[];
    final bank = <({MemoryProviderField field, int index})>[];
    final recall = <({MemoryProviderField field, int index})>[];
    final remaining = <({MemoryProviderField field, int index})>[];

    for (final entry in visible) {
      final key = entry.field.key;
      if (_connectionKeys.contains(key)) {
        connection.add(entry);
      } else if (_bankKeys.contains(key)) {
        bank.add(entry);
      } else if (_recallKeys.contains(key)) {
        recall.add(entry);
      } else if (entry.field.required) {
        connection.add(entry);
      } else {
        remaining.add(entry);
      }
    }

    if (visible.length <= 8) {
      return (
        connection: connection,
        bank: bank,
        recall: recall,
        general: remaining,
        advanced: const [],
      );
    }

    return (
      connection: connection,
      bank: bank,
      recall: recall,
      general: const [],
      advanced: remaining,
    );
  }

  Widget _buildField(MemoryProviderField field, int index) {
    final saving = _session.state.savingConfig;
    final id = _branchId(field, index);
    final error = _showValidation ? _fieldErrors[id] : null;
    final labelText = field.required ? '${field.label} *' : field.label;

    if (field.kind == MemoryProviderFieldKind.boolean) {
      final current = _draftValues[field.key] == true;
      return CompactSwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(labelText),
        subtitle: field.description.isEmpty ? null : Text(field.description),
        value: current,
        onChanged: saving ? null : (val) => _updateValue(field, index, val),
      );
    }

    if (field.kind == MemoryProviderFieldKind.select) {
      final current = _draftValues[field.key]?.toString() ?? '';
      final options = <({String value, String label})>[
        for (final opt in field.options) (value: opt.value, label: opt.label),
        if (current.isNotEmpty &&
            !field.options.any((opt) => opt.value == current))
          (value: current, label: current),
      ];
      final selectedOption = field.options
          .where((opt) => opt.value == current)
          .firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioSelect<String>(
            key: ValueKey('provider-select:$id'),
            value: options.any((opt) => opt.value == current) ? current : null,
            label: labelText,
            options: options,
            onChanged: saving
                ? null
                : (val) {
                    if (val != null) _updateValue(field, index, val);
                  },
          ),
          if (selectedOption != null && selectedOption.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                selectedOption.description,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (field.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                field.description,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                error,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
      );
    }

    if (field.kind == MemoryProviderFieldKind.secret) {
      final scheme = Theme.of(context).colorScheme;
      final controller = _controllers.putIfAbsent(
        id,
        TextEditingController.new,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  labelText,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: field.isSet
                      ? scheme.secondaryContainer
                      : scheme.surfaceContainerHighest,
                  borderRadius: WingRadius.control,
                ),
                child: Text(
                  field.isSet ? 'Set on server' : 'Not set',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: field.isSet
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          viewportSelection(
            TextFormField(
              key: ValueKey('provider-field:$id'),
              controller: controller,
              enabled: !saving,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                hintText: field.isSet
                    ? 'Leave blank to keep current value'
                    : (field.placeholder.isNotEmpty
                          ? field.placeholder
                          : 'Enter secret value'),
                helperText: field.description.isEmpty
                    ? null
                    : field.description,
                helperMaxLines: 6,
                errorText: error,
              ),
              onChanged: (text) => _updateValue(field, index, text),
              selectionWidthStyle: .tight,
            ),
          ),
        ],
      );
    }

    final controller = _controllers.putIfAbsent(id, TextEditingController.new);
    final keyboardType = switch (field.kind) {
      MemoryProviderFieldKind.integer => TextInputType.number,
      MemoryProviderFieldKind.number => const TextInputType.numberWithOptions(
        decimal: true,
      ),
      _ => null,
    };

    return viewportSelection(
      TextFormField(
        key: ValueKey('provider-field:$id'),
        controller: controller,
        enabled: !saving,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          labelText: labelText,
          hintText: field.placeholder.isEmpty ? null : field.placeholder,
          helperText: field.description.isEmpty ? null : field.description,
          helperMaxLines: 6,
          errorText: error,
        ),
        onChanged: (text) => _updateValue(field, index, text),
        selectionWidthStyle: .tight,
      ),
    );
  }

  Widget _buildSection(
    String title,
    List<({MemoryProviderField field, int index})> entries,
  ) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        AdminGroup(
          children: [
            for (final entry in entries)
              Padding(
                padding: const EdgeInsets.all(14),
                child: _buildField(entry.field, entry.index),
              ),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _session.state;
    final loading = state.loadingConfig && _config == null;
    final saving = state.savingConfig;
    final busy = state.loadingConfig || state.busy;
    final error = _localError ?? state.actionError ?? state.configError;
    final visible = _visibleEntries();
    final sections = _partitionSections(visible);
    final dirtyCount = _dirtyCount;

    return PopScope(
      canPop: _leave || (!saving && dirtyCount == 0),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _close();
        }
      },
      child: AdminPage(
        title: '$_title configuration',
        scope: widget.profile.label,
        actions: [
          StudioRefreshMorphButton(
            tooltip: 'Reload provider configuration',
            onPressed: saving ? null : _loadConfig,
          ),
        ],
        bottomNavigationBar: _config == null
            ? null
            : AdminEditorActions(
                dirtyCount: dirtyCount,
                saving: saving,
                onClose: _close,
                onSave: dirtyCount > 0 && !saving ? _save : null,
              ),
        child: ReadRecovery(
          shouldRetry: () => _config == null && !state.loadingConfig,
          retry: _loadConfig,
          child: StudioPageLoading(
            active: state.loadingConfig || saving,
            label: saving
                ? 'Saving $_title configuration'
                : 'Loading $_title configuration',
            child: loading
                ? const SizedBox.expand()
                : StudioRefresh(
                    available: true,
                    enabled: dirtyCount == 0 && !busy,
                    label: 'Loading $_title configuration',
                    onRefresh: _loadConfig,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (error != null)
                          KeyedSubtree(
                            key: _noticeAnchor,
                            child: AdminNotice.error(
                              error,
                              retry: _config == null ? _loadConfig : null,
                            ),
                          ),
                        if (_config != null && visible.isEmpty)
                          const AdminNotice(
                            'This memory provider has no configurable fields.',
                          ),
                        if (_config != null && visible.isNotEmpty) ...[
                          _buildSection('Connection', sections.connection),
                          _buildSection('Memory bank', sections.bank),
                          _buildSection('Recall & retain', sections.recall),
                          _buildSection('General', sections.general),
                          if (sections.advanced.isNotEmpty)
                            AdminGroup(
                              children: [
                                StudioButtonPress(
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 4,
                                    ),
                                    title: Text(
                                      'Advanced fields (${sections.advanced.length})',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    trailing: Icon(
                                      _advancedExpanded
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                    ),
                                    onTap: () => setState(
                                      () => _advancedExpanded =
                                          !_advancedExpanded,
                                    ),
                                  ),
                                ),
                                if (_advancedExpanded)
                                  for (final entry in sections.advanced)
                                    Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: _buildField(
                                        entry.field,
                                        entry.index,
                                      ),
                                    ),
                              ],
                            ),
                        ],
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
