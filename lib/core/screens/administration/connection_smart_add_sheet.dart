import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/app_connections.dart';
import '../../models/provider_inventory.dart';
import '../../services/operator_tools_session.dart';
import '../../services/provider_credential_edit_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';

/// How a pasted API key should be persisted when the target provider already
/// has a primary key stored.
enum _SaveMode { primary, backup }

/// Result reported back to [AdminAppConnectionsPage] when the smart-add sheet
/// closes after saving a key or requesting navigation to another catalog.
sealed class SmartAddSheetResult {
  const SmartAddSheetResult();
}

final class SmartAddSavedKey extends SmartAddSheetResult {
  const SmartAddSavedKey({
    required this.envKey,
    required this.displayName,
    required this.asBackup,
  });

  final String envKey;
  final String displayName;
  final bool asBackup;
}

final class SmartAddOpenServiceKey extends SmartAddSheetResult {
  const SmartAddOpenServiceKey(this.envKey);
  final String envKey;
}

final class SmartAddSwitchFilter extends SmartAddSheetResult {
  const SmartAddSwitchFilter(this.filter);
  final AppConnectionsFilter filter;
}

final class SmartAddOpenCatalog extends SmartAddSheetResult {
  const SmartAddOpenCatalog();
}

final class SmartAddOpenAllMcp extends SmartAddSheetResult {
  const SmartAddOpenAllMcp();
}

/// Paste-first bottom sheet launched from the Connections floating action
/// button. Detects common API key prefixes (never auto-guessing ambiguous
/// `sk-` prefixes), offers Replace vs. Backup when a provider is already set,
/// and surfaces popular providers & other connection types when empty.
class ConnectionSmartAddSheet extends StatefulWidget {
  const ConnectionSmartAddSheet({
    super.key,
    required this.profileName,
    required this.fields,
    required this.providersFocus,
    this.createCredentialEditor,
    this.poolSession,
    this.canOpenServiceKey = false,
    this.canOpenCatalog = false,
    this.canOpenMcp = false,
    this.readClipboard,
  });

  final String profileName;
  final List<ProviderEnvironmentField> fields;
  final bool providersFocus;
  final ProviderCredentialEditSession Function(String key, bool isSet)?
  createCredentialEditor;
  final CredentialPoolSession? poolSession;
  final bool canOpenServiceKey;
  final bool canOpenCatalog;
  final bool canOpenMcp;
  final Future<String?> Function()? readClipboard;

  @override
  State<ConnectionSmartAddSheet> createState() =>
      _ConnectionSmartAddSheetState();
}

class _ConnectionSmartAddSheetState extends State<ConnectionSmartAddSheet> {
  final _keyController = TextEditingController();
  final _labelController = TextEditingController();
  final _pickerSearchController = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  bool _showOverridePicker = false;
  String? _manualEnvKey;
  String? _lastResolvedEnvKey;
  _SaveMode _saveMode = _SaveMode.primary;
  String? _error;

  late final Map<String, ProviderEnvironmentField> _fieldsByKey = {
    for (final f in widget.fields)
      if (f.editable) f.key: f,
  };

  List<ProviderEnvironmentField> get _popularProviders {
    const order = [
      'OPENAI_API_KEY',
      'ANTHROPIC_API_KEY',
      'GEMINI_API_KEY',
      'OPENROUTER_API_KEY',
      'DEEPSEEK_API_KEY',
      'XAI_API_KEY',
      'GROQ_API_KEY',
    ];
    final result = <ProviderEnvironmentField>[];
    final seen = <String>{};
    for (final key in order) {
      final field = _fieldsByKey[key];
      if (field != null && field.isModelProvider && seen.add(field.key)) {
        result.add(field);
      }
    }
    for (final field in widget.fields) {
      if (field.isModelProvider && seen.add(field.key)) {
        result.add(field);
      }
    }
    return result.take(6).toList();
  }

  /// All secret/password provider and tool keys eligible for paste-first save.
  /// Excludes non-secret URL/path/numeric settings like `*_BASE_URL` or `SEARXNG_URL`.
  List<ProviderEnvironmentField> get _selectableTargets {
    final providers = widget.fields.where((f) => f.isModelProvider).toList();
    final tools = widget.fields
        .where((f) => f.isToolKey && f.isPassword)
        .toList();
    return [...providers, ...tools];
  }

  ApiKeyPrefixDetection get _detection =>
      ApiKeyPrefixDetection.detect(_keyController.text);

  String? get _resolvedEnvKey {
    if (_manualEnvKey != null) return _manualEnvKey;
    final det = _detection;
    if (det.kind == ApiKeyDetectionKind.exact && det.match != null) {
      return det.match!.envKey;
    }
    return null;
  }

  ProviderEnvironmentField? get _resolvedField {
    final key = _resolvedEnvKey;
    if (key == null) return null;
    return _fieldsByKey[key];
  }

  String _displayNameForKey(String envKey) {
    final field = _fieldsByKey[envKey];
    if (field != null) return field.displayName;
    final det = _detection;
    if (det.match?.envKey == envKey) return det.match!.label;
    for (final c in det.candidates) {
      if (c.envKey == envKey) return c.label;
    }
    return envKey;
  }

  String _providerSlugForKey(String envKey) {
    final field = _fieldsByKey[envKey];
    if (field != null && field.canonicalProviderSlug.isNotEmpty) {
      return field.canonicalProviderSlug;
    }
    final det = _detection;
    if (det.match?.envKey == envKey) return det.match!.providerSlug;
    for (final c in det.candidates) {
      if (c.envKey == envKey) return c.providerSlug;
    }
    return '';
  }

  bool _canAddBackupFor(String? envKey) {
    if (envKey == null || widget.poolSession == null) return false;
    final field = _fieldsByKey[envKey];
    if (field == null || !field.isSet || !field.isModelProvider) return false;
    return _providerSlugForKey(envKey).isNotEmpty;
  }

  bool get _canAddBackup => _canAddBackupFor(_resolvedEnvKey);

  _SaveMode _defaultSaveModeFor(String? envKey) =>
      _canAddBackupFor(envKey) ? _SaveMode.backup : _SaveMode.primary;

  bool get _canConfirm {
    if (_saving) return false;
    final trimmed = _keyController.text.trim();
    if (trimmed.isEmpty) return false;
    final target = _resolvedEnvKey;
    if (target == null) return false;
    if (_saveMode == _SaveMode.backup) {
      return _canAddBackup;
    }
    return widget.createCredentialEditor != null &&
        (_fieldsByKey.containsKey(target) || widget.fields.isEmpty);
  }

  @override
  void dispose() {
    _keyController.clear();
    _keyController.dispose();
    _labelController.dispose();
    _pickerSearchController.dispose();
    super.dispose();
  }

  void _onDraftChanged(String value) {
    final det = ApiKeyPrefixDetection.detect(value);
    setState(() {
      _error = null;
      if (value.trim().isEmpty) {
        _manualEnvKey = null;
        _lastResolvedEnvKey = null;
        _showOverridePicker = false;
        _pickerSearchController.clear();
        _saveMode = _SaveMode.primary;
        return;
      }
      if (det.kind == ApiKeyDetectionKind.exact &&
          det.match != null &&
          _manualEnvKey != null &&
          _manualEnvKey != det.match!.envKey &&
          !_showOverridePicker) {
        // A new unmistakable prefix supersedes an earlier manual pick.
        _manualEnvKey = null;
      }
      final nextTarget = _resolvedEnvKey;
      if (nextTarget != _lastResolvedEnvKey) {
        _lastResolvedEnvKey = nextTarget;
        _saveMode = _defaultSaveModeFor(nextTarget);
      } else if (_saveMode == _SaveMode.backup && !_canAddBackupFor(nextTarget)) {
        _saveMode = _SaveMode.primary;
      }
    });
  }

  Future<void> _pasteFromClipboard() async {
    if (_saving) return;
    String? text;
    if (widget.readClipboard != null) {
      text = await widget.readClipboard!();
    } else {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text;
    }
    if (!mounted) return;
    final cleaned = text?.trim() ?? '';
    if (cleaned.isEmpty) {
      setState(() => _error = 'Clipboard is empty.');
      return;
    }
    _keyController.value = TextEditingValue(
      text: cleaned,
      selection: TextSelection.collapsed(offset: cleaned.length),
    );
    _onDraftChanged(cleaned);
  }

  void _selectTarget(String envKey) {
    setState(() {
      _manualEnvKey = envKey;
      _showOverridePicker = false;
      _pickerSearchController.clear();
      _error = null;
      if (envKey != _lastResolvedEnvKey) {
        _lastResolvedEnvKey = envKey;
        _saveMode = _defaultSaveModeFor(envKey);
      } else if (_saveMode == _SaveMode.backup && !_canAddBackupFor(envKey)) {
        _saveMode = _SaveMode.primary;
      }
    });
  }

  Future<void> _save() async {
    if (!_canConfirm) return;
    final envKey = _resolvedEnvKey!;
    final secret = _keyController.text.trim();
    final displayName = _displayNameForKey(envKey);
    final asBackup = _saveMode == _SaveMode.backup && _canAddBackup;

    setState(() {
      _saving = true;
      _error = null;
    });

    if (asBackup) {
      final slug = _providerSlugForKey(envKey);
      final customLabel = _labelController.text.trim();
      final ok = await widget.poolSession!.addKey(
        provider: slug,
        apiKey: secret,
        label: customLabel.isEmpty ? null : customLabel,
      );
      if (!mounted) return;
      if (ok) {
        _keyController.clear();
        Navigator.pop(
          context,
          SmartAddSavedKey(
            envKey: envKey,
            displayName: displayName,
            asBackup: true,
          ),
        );
      } else {
        setState(() {
          _saving = false;
          _error =
              widget.poolSession!.error ?? 'Could not save backup API key.';
        });
      }
      return;
    }

    final editorFactory = widget.createCredentialEditor;
    if (editorFactory == null) {
      setState(() {
        _saving = false;
        _error = 'Saving keys is unavailable in this view.';
      });
      return;
    }

    final field = _fieldsByKey[envKey];
    final editor = editorFactory(envKey, field?.isSet ?? false);
    try {
      editor.setDraft(secret);
      final outcome = await editor.save(remove: false);
      if (!mounted) return;
      if (outcome == ProviderCredentialOutcome.saved) {
        _keyController.clear();
        Navigator.pop(
          context,
          SmartAddSavedKey(
            envKey: envKey,
            displayName: displayName,
            asBackup: false,
          ),
        );
      } else {
        setState(() {
          _saving = false;
          _error = editor.error ?? 'Could not save this API key.';
        });
      }
    } finally {
      editor.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final detection = _detection;
    final hasDraft = _keyController.text.trim().isNotEmpty;
    final targetKey = _resolvedEnvKey;
    final targetField = _resolvedField;

    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              WingSpacing.lg,
              WingSpacing.xs,
              WingSpacing.lg,
              WingSpacing.lg,
            ),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.providersFocus ? 'Add API key' : 'Add connection',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 2),
                Text(
                  'Paste an API key to auto-detect the provider, or pick what to connect for ${widget.profileName}.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.muted,
                  ),
                ),
                const SizedBox(height: WingSpacing.md),
                if (_error case final err?) ...[
                  StudioError(err),
                  const SizedBox(height: WingSpacing.sm),
                ],
                viewportSelection(
                  TextField(
                    key: const ValueKey('smart-add-key-input'),
                    controller: _keyController,
                    enabled: !_saving,
                    obscureText: _obscure,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.done,
                    style: !_obscure
                        ? tokens.typography.mono.copyWith(
                            fontSize: 13.5,
                            color: tokens.onSurface,
                          )
                        : null,
                    decoration: InputDecoration(
                      labelText: 'Paste API key',
                      hintText: 'sk-proj-…, sk-or-…, sk-ant-…, AIza…',
                      prefixIcon: const Icon(Icons.key_outlined, size: 20),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StudioButtonPress(
                            child: IconButton(
                              key: const ValueKey('smart-add-paste-button'),
                              tooltip: 'Paste from clipboard',
                              onPressed: _saving ? null : _pasteFromClipboard,
                              icon: const Icon(
                                Icons.content_paste_rounded,
                                size: 19,
                              ),
                            ),
                          ),
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: _obscure ? 'Show key' : 'Hide key',
                              onPressed: _saving
                                  ? null
                                  : () => setState(() => _obscure = !_obscure),
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 19,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    onChanged: _onDraftChanged,
                    onSubmitted: (_) {
                      if (_canConfirm) unawaited(_save());
                    },
                    selectionWidthStyle: .tight,
                  ),
                ),
                if (hasDraft) ...[
                  const SizedBox(height: WingSpacing.md),
                  _buildDetectionCard(
                    context,
                    detection: detection,
                    targetKey: targetKey,
                    targetField: targetField,
                  ),
                  if (_showOverridePicker ||
                      detection.kind == ApiKeyDetectionKind.unknown) ...[
                    const SizedBox(height: WingSpacing.sm),
                    _buildTargetPicker(context),
                  ],
                  if (_canAddBackup) ...[
                    const SizedBox(height: WingSpacing.md),
                    Text(
                      '${_displayNameForKey(targetKey!)} already has a saved key',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                    const SizedBox(height: WingSpacing.xs),
                    Wrap(
                      spacing: WingSpacing.sm,
                      runSpacing: WingSpacing.xs,
                      children: [
                        ChoiceChip(
                          key: const ValueKey('smart-add-mode-backup'),
                          showCheckmark: false,
                          label: const Text('Add as backup key'),
                          selected: _saveMode == _SaveMode.backup,
                          onSelected: _saving
                              ? null
                              : (_) =>
                                    setState(() => _saveMode = _SaveMode.backup),
                        ),
                        ChoiceChip(
                          key: const ValueKey('smart-add-mode-primary'),
                          showCheckmark: false,
                          label: const Text('Replace primary key'),
                          selected: _saveMode == _SaveMode.primary,
                          onSelected: _saving
                              ? null
                              : (_) => setState(
                                  () => _saveMode = _SaveMode.primary,
                                ),
                        ),
                      ],
                    ),
                    if (_saveMode == _SaveMode.backup) ...[
                      const SizedBox(height: WingSpacing.sm),
                      viewportSelection(
                        TextField(
                          key: const ValueKey('smart-add-backup-label'),
                          controller: _labelController,
                          enabled: !_saving,
                          decoration: const InputDecoration(
                            labelText: 'Backup label (optional)',
                            hintText: 'e.g. Personal fallback',
                          ),
                          selectionWidthStyle: .tight,
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: WingSpacing.md),
                  StudioFormActions(
                    onCancel: _saving ? null : () => Navigator.pop(context),
                    onConfirm: _canConfirm ? () => unawaited(_save()) : null,
                    confirmLabel: _saveMode == _SaveMode.backup && _canAddBackup
                        ? 'Add backup key'
                        : 'Save API key',
                    busy: _saving,
                    progressLabel: 'Saving API key',
                  ),
                ] else ...[
                  if (_popularProviders.isNotEmpty) ...[
                    const SizedBox(height: WingSpacing.lg),
                    Text(
                      'Popular AI providers',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                    const SizedBox(height: WingSpacing.sm),
                    LayoutBuilder(
                      builder: (context, box) {
                        final cols = largeText || box.maxWidth < 300 ? 1 : 2;
                        const gap = WingSpacing.sm;
                        final itemWidth =
                            (box.maxWidth - gap * (cols - 1)) / cols;
                        return Wrap(
                          spacing: gap,
                          runSpacing: gap,
                          children: [
                            for (final field in _popularProviders)
                              SizedBox(
                                width: itemWidth,
                                child: _ProviderQuickTile(
                                  field: field,
                                  onTap: widget.canOpenServiceKey
                                      ? () => Navigator.pop(
                                          context,
                                          SmartAddOpenServiceKey(field.key),
                                        )
                                      : () => _selectTarget(field.key),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                  if (!widget.providersFocus) ...[
                    const SizedBox(height: WingSpacing.lg),
                    Text(
                      'Connect something else',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                    const SizedBox(height: WingSpacing.sm),
                    AdminGroup(
                      children: [
                        AdminActionRow(
                          title: 'Hosted app',
                          subtitle: 'Gmail, Calendar, Notion, Slack, GitHub…',
                          icon: Icons.apps_outlined,
                          onTap: () => Navigator.pop(
                            context,
                            const SmartAddSwitchFilter(
                              AppConnectionsFilter.hostedApps,
                            ),
                          ),
                        ),
                        AdminActionRow(
                          title: 'Messaging channel',
                          subtitle: 'Telegram, Discord, WhatsApp, Signal…',
                          icon: Icons.chat_bubble_outline_rounded,
                          onTap: () => Navigator.pop(
                            context,
                            const SmartAddSwitchFilter(
                              AppConnectionsFilter.messaging,
                            ),
                          ),
                        ),
                        if (widget.canOpenMcp)
                          AdminActionRow(
                            title: 'MCP server',
                            subtitle: 'Add a custom tool server',
                            icon: Icons.hub_outlined,
                            onTap: () => Navigator.pop(
                              context,
                              const SmartAddOpenAllMcp(),
                            ),
                          ),
                        if (widget.canOpenCatalog)
                          AdminActionRow(
                            title: 'All service & tool keys',
                            subtitle: 'Search every supported API key',
                            icon: Icons.key_outlined,
                            onTap: () => Navigator.pop(
                              context,
                              const SmartAddOpenCatalog(),
                            ),
                          ),
                      ],
                    ),
                  ] else if (widget.canOpenCatalog) ...[
                    const SizedBox(height: WingSpacing.md),
                    AdminGroup(
                      children: [
                        AdminActionRow(
                          title: 'Browse all provider & tool keys',
                          subtitle: 'Search every supported environment key',
                          icon: Icons.key_outlined,
                          onTap: () => Navigator.pop(
                            context,
                            const SmartAddOpenCatalog(),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetectionCard(
    BuildContext context, {
    required ApiKeyPrefixDetection detection,
    required String? targetKey,
    required ProviderEnvironmentField? targetField,
  }) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);

    if (detection.kind == ApiKeyDetectionKind.ambiguous && targetKey == null) {
      return Container(
        key: const ValueKey('smart-add-ambiguous-banner'),
        padding: const EdgeInsets.all(WingSpacing.md),
        decoration: BoxDecoration(
          color: tokens.warningSurface,
          borderRadius: WingRadius.card,
          border: Border.all(color: tokens.warning.withValues(alpha: 0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.help_outline_rounded, size: 18, color: tokens.warning),
                const SizedBox(width: WingSpacing.xs),
                Expanded(
                  child: Text(
                    'Multiple providers use sk- keys',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: tokens.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: WingSpacing.xs),
            Text(
              'Choose which provider this key belongs to:',
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
            const SizedBox(height: WingSpacing.sm),
            Wrap(
              spacing: WingSpacing.sm,
              runSpacing: WingSpacing.xs,
              children: [
                for (final candidate in detection.candidates)
                  ChoiceChip(
                    key: ValueKey('smart-add-candidate-${candidate.envKey}'),
                    showCheckmark: false,
                    avatar: ConnectionBrandMark(
                      id: candidate.providerSlug,
                      label: candidate.label,
                      kind: AppConnectionKind.provider,
                      size: 20,
                    ),
                    label: Text(candidate.label),
                    selected: false,
                    onSelected: _saving
                        ? null
                        : (_) => _selectTarget(candidate.envKey),
                  ),
              ],
            ),
          ],
        ),
      );
    }

    if (targetKey != null) {
      final slug = _providerSlugForKey(targetKey);
      final name = _displayNameForKey(targetKey);
      final isExact =
          detection.kind == ApiKeyDetectionKind.exact &&
          detection.match?.envKey == targetKey;
      return Container(
        key: ValueKey('smart-add-detected-$targetKey'),
        padding: const EdgeInsets.all(WingSpacing.md),
        decoration: BoxDecoration(
          color: tokens.success.withValues(alpha: 0.08),
          borderRadius: WingRadius.card,
          border: Border.all(color: tokens.success.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            ConnectionBrandMark(
              id: slug.isNotEmpty ? slug : targetKey,
              label: targetField?.displayName,
              kind: targetField?.isModelProvider == true
                  ? AppConnectionKind.provider
                  : null,
              size: 36,
            ),
            const SizedBox(width: WingSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isExact ? 'Detected $name' : 'Saving to $name',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    targetKey,
                    style: tokens.typography.mono.copyWith(
                      fontSize: 11.5,
                      color: tokens.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (_selectableTargets.length > 1)
              StudioButtonPress(
                child: IconButton(
                  tooltip: 'Choose a different provider',
                  onPressed: _saving
                      ? null
                      : () => setState(
                          () => _showOverridePicker = !_showOverridePicker,
                        ),
                  icon: Icon(
                    _showOverridePicker
                        ? Icons.expand_less
                        : Icons.swap_horiz_rounded,
                    size: 20,
                    color: tokens.muted,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(WingSpacing.md),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.card,
        border: Border.all(color: tokens.border),
      ),
      child: Text(
        detection.hint ?? 'Select which provider or tool this key belongs to.',
        style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
      ),
    );
  }

  Widget _buildTargetPicker(BuildContext context) {
    final targets = _selectableTargets;
    if (targets.isEmpty) return const SizedBox.shrink();
    final filter = _pickerSearchController.text.trim().toLowerCase();
    final matching = filter.isEmpty
        ? targets
        : targets
              .where((f) => f.matches(filter, catalog: true))
              .toList();
    final tokens = WingTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (targets.length > 6) ...[
          viewportSelection(
            TextField(
              key: const ValueKey('smart-add-target-search'),
              controller: _pickerSearchController,
              enabled: !_saving,
              decoration: InputDecoration(
                labelText: 'Find provider or tool',
                prefixIcon: const Icon(Icons.search, size: 19),
                isDense: true,
                suffixIcon: filter.isEmpty
                    ? null
                    : StudioButtonPress(
                        child: IconButton(
                          tooltip: 'Clear filter',
                          onPressed: () {
                            _pickerSearchController.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ),
              ),
              onChanged: (_) => setState(() {}),
              selectionWidthStyle: .tight,
            ),
          ),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (matching.isEmpty)
          Text(
            'No matching providers or tool keys.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.muted),
          )
        else
          Wrap(
            spacing: WingSpacing.xs,
            runSpacing: WingSpacing.xs,
            children: [
              for (final field in matching)
                ChoiceChip(
                  key: ValueKey('smart-add-pick-${field.key}'),
                  showCheckmark: false,
                  avatar: ConnectionBrandMark(
                    id: field.canonicalProviderSlug.isNotEmpty
                        ? field.canonicalProviderSlug
                        : field.key,
                    label: field.displayName,
                    kind: field.isModelProvider
                        ? AppConnectionKind.provider
                        : null,
                    size: 18,
                  ),
                  label: Text(field.displayName),
                  selected: _resolvedEnvKey == field.key,
                  onSelected: _saving ? null : (_) => _selectTarget(field.key),
                ),
            ],
          ),
      ],
    );
  }
}

class _ProviderQuickTile extends StatelessWidget {
  const _ProviderQuickTile({required this.field, required this.onTap});

  final ProviderEnvironmentField field;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: StudioButtonPress(
        child: InkWell(
          borderRadius: WingRadius.card,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: WingSpacing.md,
              vertical: WingSpacing.sm,
            ),
            child: Row(
              children: [
                ConnectionBrandMark(
                  id: field.canonicalProviderSlug.isNotEmpty
                      ? field.canonicalProviderSlug
                      : field.key,
                  label: field.displayName,
                  kind: AppConnectionKind.provider,
                  size: 32,
                ),
                const SizedBox(width: WingSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        field.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        field.isSet ? 'Key saved' : 'Add key',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: field.isSet ? tokens.success : tokens.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
