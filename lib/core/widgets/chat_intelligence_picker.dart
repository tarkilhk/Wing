import 'dart:async';

import 'selection_viewport.dart';
import 'studio_form_actions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../models/chat_intelligence.dart';
import '../models/model_choice.dart';
import '../models/model_selection_preferences.dart';
import '../models/subscription_quota.dart';
import '../presentation/chat_model_labels.dart';
import '../theme/wing_theme.dart';
import 'chat_model_controls.dart';
import 'model_chooser.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

/// Small inline model, tap/held reasoning selector and fast toggle for the chat.
class ChatIntelligenceButton extends StatelessWidget {
  const ChatIntelligenceButton({
    required this.model,
    this.provider,
    required this.reasoningEffort,
    required this.fastMode,
    required this.observation,
    required this.onPressed,
    required this.onReasoningChanged,
    required this.onFastChanged,
    super.key,
  });
  final String model;
  final String? provider;
  final String reasoningEffort;
  final ChatFastMode? fastMode;
  final ModelChoice? observation;
  final VoidCallback? onPressed;
  final ValueChanged<String>? onReasoningChanged;
  final void Function(BuildContext, ChatFastMode)? onFastChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final reasoning = observation?.controls?.reasoningChoices ?? const [];
    final fast = observation?.controls?.fast == true && fastMode != null;
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(24, 32),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      foregroundColor: tokens.muted,
      textStyle: tokens.typography.label.copyWith(fontSize: 12, height: 1.25),
    );
    final modelButton = Tooltip(
      message: 'Model $model',
      child: StudioButtonPress(
        child: TextButton(
          key: const Key('chat-intelligence-button'),
          onPressed: onPressed,
          style: buttonStyle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ModelBrandIcon(
                model: model,
                provider: provider ?? observation?.provider,
                providerLabel: observation?.providerLabel,
                enabled: onPressed != null,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  compactChatModelLabel(model),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final controls = <Widget>[
      if (reasoning.isNotEmpty) ...[
        const SizedBox(width: 4),
        ChatReasoningScrubControl(
          effort: reasoningEffort,
          choices: reasoning,
          onChanged: onPressed == null ? null : onReasoningChanged,
        ),
      ],
      if (fast) ...[
        const SizedBox(width: 4),
        Tooltip(
          message: 'Fast: ${fastMode!.enabled ? 'On' : 'Off'}',
          child: Semantics(
            toggled: fastMode!.enabled,
            label: 'Fast mode',
            child: Builder(
              builder: (anchor) => StudioButtonPress(
                child: TextButton(
                  key: const Key('composer-fast-control'),
                  onPressed: onPressed == null || onFastChanged == null
                      ? null
                      : () => onFastChanged!(
                          anchor,
                          fastMode!.enabled
                              ? ChatFastMode.normal
                              : ChatFastMode.fast,
                        ),
                  style: buttonStyle.copyWith(
                    foregroundColor: WidgetStatePropertyAll(
                      fastMode!.enabled ? tokens.accent : tokens.muted,
                    ),
                  ),
                  child: Icon(
                    fastMode!.enabled ? Icons.bolt : Icons.bolt_outlined,
                    size: 14,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        if (MediaQuery.textScalerOf(context).scale(1) > 1.3 &&
            constraints.maxWidth < 200) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              modelButton,
              Row(mainAxisSize: MainAxisSize.min, children: controls),
            ],
          );
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: modelButton),
            ...controls,
          ],
        );
      },
    );
  }
}

Future<ChatIntelligenceSelection?> showChatIntelligencePicker({
  required BuildContext context,
  required List<ModelChoice> choices,
  required ModelChoice initialChoice,
  required String initialReasoningEffort,
  required ChatFastMode initialFastMode,
  required String defaultModel,
  required String profileName,
  required Future<List<ModelChoice>> Function() refreshModels,
  required Future<void> Function() reviewProviderAccess,
  required Future<bool> Function(ChatIntelligenceSelection) onCommit,
  String? defaultProvider,
  ValueListenable<ModelSelectionPreferencesFact>? modelPreferences,
  ValueChanged<ModelChoice>? onToggleFavorite,
  VoidCallback? onResetModelPreferences,
  Future<void> Function()? openProfileDefaults,
  Future<void> Function()? openQuotas,
  QuotaSeverity quotaSeverity = QuotaSeverity.normal,
  ValueListenable<int>? catalogRevision,
}) async {
  var reviewAccess = false;
  var openDefaults = false;
  var viewQuotas = false;
  final selection = await showModalBottomSheet<ChatIntelligenceSelection>(
    context: context,
    showDragHandle: false,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    builder: (sheetContext) => ChatIntelligenceSheet(
      choices: choices,
      initialChoice: initialChoice,
      initialReasoningEffort: initialReasoningEffort,
      initialFastMode: initialFastMode,
      defaultModel: defaultModel,
      defaultProvider: defaultProvider,
      profileName: profileName,
      onRefreshModels: refreshModels,
      onReviewProviderAccess: () {
        reviewAccess = true;
        Navigator.pop(sheetContext);
      },
      onCancel: () => Navigator.pop(sheetContext),
      onApply: (selection) => Navigator.pop(sheetContext, selection),
      onCommit: onCommit,
      modelPreferences: modelPreferences,
      onToggleFavorite: onToggleFavorite,
      onResetModelPreferences: onResetModelPreferences,
      onOpenProfileDefaults: openProfileDefaults == null
          ? null
          : () {
              openDefaults = true;
              Navigator.pop(sheetContext);
            },
      onOpenQuotas: openQuotas == null
          ? null
          : () {
              viewQuotas = true;
              Navigator.pop(sheetContext);
            },
      quotaSeverity: quotaSeverity,
      catalogRevision: catalogRevision,
    ),
  );
  if (reviewAccess && context.mounted) await reviewProviderAccess();
  if (openDefaults && context.mounted && openProfileDefaults != null) {
    await openProfileDefaults();
  }
  if (viewQuotas && context.mounted && openQuotas != null) {
    await openQuotas();
  }
  return selection;
}

/// One compact model ledger. Model, reasoning and fast stay staged until Apply.
class ChatIntelligenceSheet extends StatefulWidget {
  const ChatIntelligenceSheet({
    required this.choices,
    required this.initialChoice,
    required this.initialReasoningEffort,
    required this.initialFastMode,
    required this.defaultModel,
    required this.profileName,
    required this.onRefreshModels,
    required this.onReviewProviderAccess,
    required this.onApply,
    required this.onCancel,
    required this.onCommit,
    this.defaultProvider,
    this.modelPreferences,
    this.onToggleFavorite,
    this.onResetModelPreferences,
    this.onOpenProfileDefaults,
    this.onOpenQuotas,
    this.quotaSeverity = QuotaSeverity.normal,
    this.catalogRevision,
    super.key,
  });
  final List<ModelChoice> choices;
  final ModelChoice initialChoice;
  final String initialReasoningEffort;
  final ChatFastMode initialFastMode;
  final String defaultModel;
  final String? defaultProvider;
  final String profileName;
  final Future<List<ModelChoice>> Function() onRefreshModels;
  final VoidCallback onReviewProviderAccess;
  final ValueChanged<ChatIntelligenceSelection> onApply;
  final Future<bool> Function(ChatIntelligenceSelection) onCommit;
  final VoidCallback onCancel;
  final ValueListenable<ModelSelectionPreferencesFact>? modelPreferences;
  final ValueChanged<ModelChoice>? onToggleFavorite;
  final VoidCallback? onResetModelPreferences;
  final VoidCallback? onOpenProfileDefaults;
  final VoidCallback? onOpenQuotas;
  final QuotaSeverity quotaSeverity;
  final ValueListenable<int>? catalogRevision;
  @override
  State<ChatIntelligenceSheet> createState() => _ChatIntelligenceSheetState();
}

class _ChatIntelligenceSheetState extends State<ChatIntelligenceSheet> {
  late List<ModelChoice> _choices;
  late ModelChoice _selectedChoice;
  late String _selectedEffort;
  late ChatFastMode _fastMode;
  bool _effortExplicitlyEdited = false;
  bool _applying = false;
  String? _applyError;
  int? _lastCatalogRevision;
  bool _refreshingFromInvalidation = false;
  bool _invalidationPending = false;
  @override
  void initState() {
    super.initState();
    _choices = widget.choices;
    _selectedChoice = widget.initialChoice;
    _selectedEffort = widget.initialReasoningEffort;
    _fastMode = widget.initialFastMode;
    _lastCatalogRevision = widget.catalogRevision?.value;
    widget.catalogRevision?.addListener(_onCatalogRevisionChanged);
  }

  @override
  void didUpdateWidget(ChatIntelligenceSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.catalogRevision, widget.catalogRevision)) {
      oldWidget.catalogRevision?.removeListener(_onCatalogRevisionChanged);
      _lastCatalogRevision = widget.catalogRevision?.value;
      widget.catalogRevision?.addListener(_onCatalogRevisionChanged);
    }
  }

  @override
  void dispose() {
    widget.catalogRevision?.removeListener(_onCatalogRevisionChanged);
    super.dispose();
  }

  void _onCatalogRevisionChanged() {
    final revision = widget.catalogRevision?.value;
    if (revision == null || revision == _lastCatalogRevision) return;
    _lastCatalogRevision = revision;
    unawaited(_refreshForInvalidation());
  }

  Future<void> _refreshForInvalidation() async {
    if (_refreshingFromInvalidation) {
      _invalidationPending = true;
      return;
    }
    _refreshingFromInvalidation = true;
    try {
      do {
        _invalidationPending = false;
        try {
          final choices = await widget.onRefreshModels();
          if (!mounted) return;
          setState(() {
            _choices = choices;
            _selectedChoice =
                choices
                    .where(
                      (c) =>
                          ModelSelection.model(c) ==
                          ModelSelection.model(_selectedChoice),
                    )
                    .firstOrNull ??
                _selectedChoice;
          });
        } catch (_) {
          // Keep current options visible if background refresh fails.
        }
      } while (_invalidationPending && mounted);
    } finally {
      _refreshingFromInvalidation = false;
    }
  }

  void _selectChoice(ModelChoice choice) {
    final baseEffort = _effortExplicitlyEdited
        ? _selectedEffort
        : widget.initialReasoningEffort;
    final next = ChatIntelligenceSelection(
      choice: _selectedChoice,
      reasoningEffort: baseEffort,
      fastMode: _fastMode,
      effortExplicitlyEdited: _effortExplicitlyEdited,
    ).withChoice(choice);
    final isInitialRoute =
        ModelSelection.model(choice) ==
        ModelSelection.model(widget.initialChoice);
    setState(() {
      _selectedChoice = next.choice;
      if (!_effortExplicitlyEdited && isInitialRoute) {
        _selectedEffort = widget.initialReasoningEffort;
      } else {
        final acceptsEffort = choice.controls?.reasoningChoices.contains(
          next.reasoningEffort,
        );
        _selectedEffort = acceptsEffort == false
            ? (choice.controls?.configuredEffort != null &&
                      choice.controls!.reasoningChoices.contains(
                        choice.controls!.configuredEffort,
                      )
                  ? choice.controls!.configuredEffort!
                  : widget.initialReasoningEffort)
            : next.reasoningEffort;
      }
      _fastMode = next.fastMode;
    });
  }

  Future<void> _apply({bool useProfileDefault = false}) async {
    if (_applying) return;
    final selection = ChatIntelligenceSelection(
      choice: _selectedChoice,
      reasoningEffort: _selectedEffort,
      fastMode: _fastMode,
      useProfileDefault: useProfileDefault,
      effortExplicitlyEdited: _effortExplicitlyEdited,
    );
    setState(() {
      _applying = true;
      _applyError = null;
    });
    try {
      final applied = await widget.onCommit(selection);
      if (!mounted) return;
      if (applied) {
        widget.onApply(selection);
      } else {
        setState(
          () => _applyError =
              'Model change cancelled. Your choice is still here.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _applyError = error is StateError
            ? error.message.toString()
            : 'Could not apply the settings. Your choice is still here.',
      );
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _enterModel() async {
    final selected = await showDialog<ModelChoice>(
      context: context,
      builder: (_) => _ManualModelDialog(
        choices: _choices,
        initialProvider: _selectedChoice.provider,
      ),
    );
    if (mounted && selected != null) {
      _selectChoice(selected);
    }
  }

  Widget _buildChooser({
    required ModelRouteKey? defaultRoute,
    List<ModelRouteKey> favorites = const [],
    List<ModelRouteKey> recents = const [],
    ValueChanged<ModelChoice>? onToggleFavorite,
  }) => ModelChooser(
    choices: _choices,
    selected: ModelSelection.model(_selectedChoice),
    enabled: !_applying,
    onSelected: (selection) {
      if (selection.choice != null) {
        _selectChoice(selection.choice!);
      }
    },
    onRefresh: widget.onRefreshModels,
    onChoicesChanged: (choices) => setState(() {
      _choices = choices;
      _selectedChoice =
          choices
              .where(
                (c) =>
                    ModelSelection.model(c) ==
                    ModelSelection.model(_selectedChoice),
              )
              .firstOrNull ??
          _selectedChoice;
    }),
    onReviewProviderAccess: widget.onReviewProviderAccess,
    scopeLabel: 'Models for ${widget.profileName}',
    refreshKey: const Key('refresh-chat-models'),
    defaultRoute: defaultRoute,
    favorites: favorites,
    recents: recents,
    onToggleFavorite: onToggleFavorite,
  );

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final controls = _selectedChoice.controls;
    final defaultRoute =
        widget.defaultModel.isNotEmpty &&
            widget.defaultProvider?.isNotEmpty == true
        ? ModelRouteKey(
            provider: widget.defaultProvider!,
            model: widget.defaultModel,
          )
        : null;
    final matchesDefault = widget.defaultProvider?.isNotEmpty == true
        ? _selectedChoice.provider == widget.defaultProvider &&
              _selectedChoice.model == widget.defaultModel
        : _selectedChoice.model == widget.defaultModel;
    final scopeSummary = widget.defaultModel.isEmpty
        ? null
        : matchesDefault
        ? 'This chat only · Using ${widget.profileName} default'
        : 'This chat only · Overrides ${widget.profileName} default (${compactChatModelLabel(widget.defaultModel)})';
    return StudioLoadingFrame(
      child: PopScope(
        canPop: !_applying,
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: (MediaQuery.sizeOf(context).height * .86 - keyboard)
                    .clamp(0, 720),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Stack(
                      alignment: Alignment.topCenter,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: StudioFormHeader(
                                slotHeight: 36,
                                title: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        'Models',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: tokens.typography.section,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${_choices.length}',
                                      style: tokens.typography.label.copyWith(
                                        color: tokens.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            if (widget.onOpenQuotas != null)
                              StudioButtonPress(
                                child: IconButton(
                                  key: const Key('chat-model-open-quotas'),
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size(36, 36),
                                    padding: EdgeInsets.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    visualDensity: VisualDensity.standard,
                                  ),
                                  tooltip: 'Open Usage › Providers',
                                  onPressed: _applying
                                      ? null
                                      : widget.onOpenQuotas,
                                  icon: _QuotaShortcutIcon(
                                    severity: widget.quotaSeverity,
                                  ),
                                ),
                              ),
                            StudioButtonPress(
                              child: IconButton(
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(36, 36),
                                  padding: EdgeInsets.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.standard,
                                ),
                                tooltip: 'Close',
                                onPressed: _applying ? null : widget.onCancel,
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ),
                          ],
                        ),
                        Positioned(
                          top: 4,
                          child: Container(
                            width: 32,
                            height: 3,
                            decoration: BoxDecoration(
                              color: tokens.border,
                              borderRadius: WingRadius.control,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (scopeSummary != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          scopeSummary,
                          key: const Key('chat-model-scope-summary'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.typography.label.copyWith(
                            fontSize: 11,
                            height: 1.2,
                            color: tokens.muted,
                          ),
                        ),
                      ),
                    ),
                  Flexible(
                    child: widget.modelPreferences == null
                        ? _buildChooser(
                            defaultRoute: defaultRoute,
                            onToggleFavorite: widget.onToggleFavorite,
                          )
                        : ValueListenableBuilder<ModelSelectionPreferencesFact>(
                            valueListenable: widget.modelPreferences!,
                            builder: (context, fact, _) {
                              final prefs =
                                  fact.display ??
                                  ModelSelectionPreferences.empty();
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (fact.error != null)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: StudioError(fact.error!),
                                          ),
                                          if (fact.validity ==
                                                  ModelSelectionPreferencesValidity
                                                      .invalid &&
                                              widget.onResetModelPreferences !=
                                                  null)
                                            StudioButtonPress(
                                              child: TextButton(
                                                key: const Key(
                                                  'reset-model-preferences',
                                                ),
                                                onPressed: _applying
                                                    ? null
                                                    : widget
                                                          .onResetModelPreferences,
                                                child: const Text('Reset'),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  Flexible(
                                    child: _buildChooser(
                                      defaultRoute: defaultRoute,
                                      favorites: prefs.favorites,
                                      recents: prefs.recents,
                                      onToggleFavorite: fact.canEdit
                                          ? widget.onToggleFavorite
                                          : null,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                  if (_selectedChoice.selectionWarning case final warning?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Row(
                        key: const Key('chat-model-selection-warning'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: tokens.warning,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              warning,
                              style: tokens.typography.label.copyWith(
                                color: tokens.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_applyError != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: StudioError(_applyError!),
                    ),
                  Container(
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: tokens.border)),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: OverflowBar(
                      alignment: MainAxisAlignment.spaceBetween,
                      overflowAlignment: OverflowBarAlignment.end,
                      overflowSpacing: 4,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (controls?.reasoningChoices.isNotEmpty == true)
                              ChatReasoningControl(
                                effort: _selectedEffort,
                                choices: controls!.reasoningChoices,
                                onChanged: _applying
                                    ? null
                                    : (value) => setState(() {
                                        _effortExplicitlyEdited = true;
                                        _selectedEffort = value;
                                      }),
                              ),
                            if (controls?.fast == true)
                              ChatFastControl(
                                mode: _fastMode,
                                onChanged: _applying
                                    ? null
                                    : (value) =>
                                          setState(() => _fastMode = value),
                              ),
                            StudioButtonPress(
                              child: PopupMenuButton<String>(
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(36, 36),
                                  padding: EdgeInsets.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.standard,
                                ),
                                padding: EdgeInsets.zero,
                                tooltip: 'More model options',
                                enabled: !_applying,
                                icon: const Icon(Icons.more_horiz_rounded),
                                onSelected: (value) {
                                  if (value == 'default') {
                                    _apply(useProfileDefault: true);
                                  } else if (value == 'manual') {
                                    _enterModel();
                                  } else if (value == 'defaults') {
                                    widget.onOpenProfileDefaults?.call();
                                  } else {
                                    widget.onReviewProviderAccess();
                                  }
                                },
                                itemBuilder: (_) => [
                                  const StudioPopupMenuItem(
                                    value: 'default',
                                    child: Text('Use profile default'),
                                  ),
                                  const StudioPopupMenuItem(
                                    value: 'manual',
                                    child: Text('Enter model ID'),
                                  ),
                                  if (widget.onOpenProfileDefaults != null)
                                    const StudioPopupMenuItem(
                                      value: 'defaults',
                                      child: Text('Profile defaults & routing'),
                                    ),
                                  const StudioPopupMenuItem(
                                    value: 'access',
                                    child: Text('Review provider access'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        StudioFormActions(
                          onCancel: _applying ? null : widget.onCancel,
                          onConfirm: _applying ? null : _apply,
                          confirmLabel: 'Apply model settings',
                          busy: _applying,
                          progressLabel: 'Applying model settings',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// This route owns its input controller until its closing animation ends.
class _ManualModelDialog extends StatefulWidget {
  const _ManualModelDialog({
    required this.choices,
    required this.initialProvider,
  });
  final List<ModelChoice> choices;
  final String initialProvider;
  @override
  State<_ManualModelDialog> createState() => _ManualModelDialogState();
}

class _ManualModelDialogState extends State<_ManualModelDialog> {
  final _id = TextEditingController();
  late final _routes = <String, String>{
    for (final c in widget.choices) c.provider: c.routeLabel,
  };
  late String _provider;
  @override
  void initState() {
    super.initState();
    _provider = _routes.containsKey(widget.initialProvider)
        ? widget.initialProvider
        : _routes.keys.firstOrNull ?? '';
  }

  @override
  void dispose() {
    _id.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final valid = ModelChoice.isValidEnteredId(_id.text);
    return StudioDialog(
      scrollable: true,
      title: const Text('Enter model ID'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          StudioButtonPress(
            child: DropdownButtonFormField<String>(
              initialValue: _routes.containsKey(_provider) ? _provider : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Provider'),
              items: [
                for (final route in _routes.entries)
                  DropdownMenuItem(
                    value: route.key,
                    child: Text(route.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _provider = value);
              },
            ),
          ),
          const SizedBox(height: 16),
          viewportSelection(
            TextField(
              key: const Key('manual-model-id'),
              controller: _id,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Model ID',
                errorText: _id.text.isNotEmpty && !valid
                    ? 'Use a model ID without spaces or command flags.'
                    : null,
              ),
              onChanged: (_) => setState(() {}),
              selectionWidthStyle: .tight,
            ),
          ),
        ],
      ),
      actions: [
        StudioFormActions(
          onCancel: () => Navigator.pop(context),
          onConfirm: !valid || _provider.isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  widget.choices
                          .where(
                            (c) =>
                                c.provider == _provider &&
                                c.model == _id.text.trim(),
                          )
                          .firstOrNull ??
                      ModelChoice(
                        provider: _provider,
                        model: _id.text.trim(),
                        providerLabel: _routes[_provider],
                      ),
                ),
          confirmLabel: 'Use model',
        ),
      ],
    );
  }
}

class _QuotaShortcutIcon extends StatelessWidget {
  const _QuotaShortcutIcon({required this.severity});

  final QuotaSeverity severity;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final dotColor = switch (severity) {
      QuotaSeverity.danger => tokens.danger,
      QuotaSeverity.warning => tokens.warning,
      QuotaSeverity.normal => null,
    };
    if (dotColor == null) {
      return const Icon(Icons.speed_outlined, size: 20);
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        const Icon(Icons.speed_outlined, size: 20),
        Positioned(
          top: -1,
          right: -1,
          child: Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
              border: Border.all(color: tokens.raised, width: 1),
            ),
          ),
        ),
      ],
    );
  }
}
