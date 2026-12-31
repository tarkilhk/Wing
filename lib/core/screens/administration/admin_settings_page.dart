import 'dart:async';
import 'package:flutter/material.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../../models/model_choice.dart';
import '../../models/settings_edit.dart';
import '../../services/administration_repository.dart';
import '../../services/settings_edit_session.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_capacity_meter.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_select.dart';
import 'admin_widgets.dart';

class AdminSettingsPage extends StatefulWidget {
  final ProfileAdministration profile;
  final String title;
  final List<AdminField> fields;
  final String? explanation;
  final ConfiguredModel? expectedModel;
  final String? initialField;
  const AdminSettingsPage({
    super.key,
    required this.profile,
    required this.title,
    required this.fields,
    this.explanation,
    this.expectedModel,
    this.initialField,
  });
  @override
  State<AdminSettingsPage> createState() => _AdminSettingsPageState();
}

class _AdminSettingsPageState extends State<AdminSettingsPage> {
  late final _profile = widget.profile;
  final _noticeAnchor = GlobalKey();
  late final session = SettingsEditSession(
    _profile,
    fields: widget.fields,
    expectedModel: widget.expectedModel,
    autoSave: true,
  );
  SettingsEditState get state => session.state;
  List<SettingsFieldState> get _fields => state.fields;
  final _inputs = <String, TextEditingController>{};
  String? get _error => state.error;
  bool get _saving => state.saving;
  bool get _loading => state.loading;
  bool _leave = false;
  bool _closing = false;
  bool _customLiveVoice = false;
  String? _visibleError;
  final _anchors = <String, GlobalKey>{};
  bool _emphasizeField = false, _revealed = false;
  Timer? _emphasisTimer;
  int get _dirtyCount => state.dirtyCount;
  bool get _dirty => _dirtyCount > 0;

  void _sessionChanged() {
    if (!mounted) {
      return;
    }
    if (_error != null && _error != _visibleError && state.hasObservation) {
      revealAdminNotice(context, _noticeAnchor);
    }
    _visibleError = _error;
    if (_loading ||
        !state.hasObservation ||
        _revealed ||
        widget.initialField == null) {
      return;
    }
    _revealed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _revealField();
      }
    });
  }

  void _syncInputs() {
    for (final item in _fields) {
      final key = item.field.key;
      _anchors.putIfAbsent(key, GlobalKey.new);
      final input = _inputs.putIfAbsent(key, TextEditingController.new);
      if (key == 'voice.gpt_live.voice' && _customLiveVoice) {
        final lower = item.text.trim().toLowerCase();
        if (gptLiveSubscriptionVoices.contains(lower) ||
            gptLiveApiVoices.contains(lower)) {
          continue;
        }
      }
      if (input.text != item.text) {
        input.text = item.text;
      }
    }
  }

  Future<void> _revealField() async {
    await WidgetsBinding.instance.endOfFrame;
    final target = _anchors[widget.initialField]?.currentContext;
    if (!mounted || target == null || !target.mounted) {
      return;
    }
    final reduced = MediaQuery.disableAnimationsOf(context);
    setState(() => _emphasizeField = !reduced);
    await Scrollable.ensureVisible(
      target,
      alignment: .15,
      duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
    );
    if (!mounted || reduced) {
      return;
    }
    _emphasisTimer?.cancel();
    _emphasisTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _emphasizeField = false);
      }
    });
  }

  void _resolve(SettingsFieldState item, {required bool useServer}) =>
      session.resolve(item.field.key, useServer: useServer);
  @override
  void initState() {
    super.initState();
    session.addListener(_sessionChanged);
  }

  @override
  void dispose() {
    session.removeListener(_sessionChanged);
    session.dispose();
    _emphasisTimer?.cancel();
    for (final input in _inputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  Future<void> _close() async {
    if (_closing) {
      return;
    }
    _closing = true;
    try {
      FocusScope.of(context).unfocus();
      if (_dirty || _saving) {
        if (!state.uncertain && !_fields.any((item) => item.conflicted)) {
          await session.save();
        }
        if (!mounted) {
          return;
        }
        if (_dirty || _saving) {
          if (_error != null) {
            revealAdminNotice(context, _noticeAnchor);
          }
          if (!await adminConfirm(
            context,
            'Discard edits?',
            'Your unsaved changes to ${_profile.name} will be discarded.',
            action: 'Discard',
            actionIcon: Icons.delete_outline,
            destructive: true,
          )) {
            return;
          }
        }
      }
      if (mounted) {
        setState(() => _leave = true);
        Navigator.pop(context);
      }
    } finally {
      _closing = false;
    }
  }

  void _retrySave() {
    FocusScope.of(context).unfocus();
    unawaited(session.save());
  }

  static const _customLiveVoiceValue = '__custom_live_voice__';

  String get _liveVoiceAuth {
    final value = _fields
        .where((item) => item.field.key == 'voice.gpt_live.auth')
        .firstOrNull
        ?.value;
    return value is String && value.isNotEmpty ? value : 'auto';
  }

  static String _voiceTitle(String name) =>
      name.isEmpty ? name : '${name[0].toUpperCase()}${name.substring(1)}';

  static String _apiVoiceLabel(String voice) {
    final title = _voiceTitle(voice);
    final region = gptLiveApiVoiceRegions[voice];
    return region == null ? title : '$title ($region)';
  }

  Widget _liveVoiceField(SettingsFieldState item) {
    final auth = _liveVoiceAuth;
    final raw = (item.value is String ? item.value as String : '').trim();
    final lower = raw.toLowerCase();
    final allowCustom = auth != 'subscription';
    final inSub = gptLiveSubscriptionVoices.contains(lower);
    final inApi = gptLiveApiVoices.contains(lower);
    final isKnownCatalog = switch (auth) {
      'subscription' => inSub,
      'api_key' || 'nous' => inApi,
      _ => inSub || inApi,
    };
    final isCustomSaved = allowCustom && raw.isNotEmpty && !inSub && !inApi;
    final showCustomInput = allowCustom && (_customLiveVoice || isCustomSaved);

    final options = <({String value, String label})>[
      (
        value: '',
        label: switch (auth) {
          'subscription' => 'Default (Sol)',
          'api_key' || 'nous' => 'Default (Cedar)',
          _ => 'Default (automatic)',
        },
      ),
    ];
    if (auth == 'subscription') {
      for (final voice in gptLiveSubscriptionVoices) {
        options.add((value: voice, label: _voiceTitle(voice)));
      }
      if (raw.isNotEmpty && !inSub) {
        options.add((
          value: raw,
          label: '${_voiceTitle(raw)} (not used by ChatGPT)',
        ));
      }
    } else if (auth == 'api_key' || auth == 'nous') {
      for (final voice in gptLiveApiVoices) {
        options.add((value: voice, label: _apiVoiceLabel(voice)));
      }
      if (inSub) {
        options.add((
          value: raw,
          label: '${_voiceTitle(raw)} (ChatGPT only)',
        ));
      }
      options.add((value: _customLiveVoiceValue, label: 'Custom voice ID…'));
    } else {
      for (final voice in gptLiveSubscriptionVoices) {
        options.add((value: voice, label: '${_voiceTitle(voice)} · ChatGPT'));
      }
      for (final voice in gptLiveApiVoices) {
        options.add((
          value: voice,
          label: '${_apiVoiceLabel(voice)} · API / Nous',
        ));
      }
      options.add((value: _customLiveVoiceValue, label: 'Custom voice ID…'));
    }

    final selected = showCustomInput
        ? _customLiveVoiceValue
        : raw.isEmpty
        ? ''
        : isKnownCatalog
        ? lower
        : raw;

    final helper = switch (auth) {
      'subscription' => 'ChatGPT voice catalog.',
      'api_key' || 'nous' =>
        'OpenAI Live voice catalog, or pick Custom voice ID.',
      _ => 'Used when the active credential supports that voice.',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioSelect<String>(
          key: ValueKey('setting:voice.gpt_live.voice:$auth:$selected'),
          label: item.field.label,
          value: selected,
          menuHeight: 320,
          options: options,
          onChanged: (choice) {
            if (choice == null) return;
            if (choice == _customLiveVoiceValue) {
              setState(() => _customLiveVoice = true);
              if (inSub || inApi) {
                _inputs[item.field.key]?.clear();
              }
              return;
            }
            if (_customLiveVoice) {
              setState(() => _customLiveVoice = false);
            }
            session.setText(item.field.key, choice, immediate: true);
          },
        ),
        if (showCustomInput) ...[
          const SizedBox(height: WingSpacing.sm),
          viewportSelection(
            TextFormField(
              key: const ValueKey('setting:voice.gpt_live.voice:custom'),
              controller: _inputs[item.field.key],
              decoration: const InputDecoration(
                labelText: 'Custom voice ID',
                hintText: 'voice_…',
              ),
              autovalidateMode: AutovalidateMode.always,
              validator: (_) => item.error,
              onChanged: (text) => session.setText(item.field.key, text),
              selectionWidthStyle: .tight,
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(helper, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }

  Widget _liveModelField(SettingsFieldState item) {
    final auth = _liveVoiceAuth;
    if (auth == 'subscription') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioSelect<String>(
            key: const ValueKey('setting:voice.gpt_live.model:subscription'),
            label: item.field.label,
            value: 'gpt-live-1.1-codex',
            options: const [
              (value: 'gpt-live-1.1-codex', label: 'gpt-live-1.1-codex (fixed)'),
            ],
            onChanged: null,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'ChatGPT subscription always uses Codex’s live model.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
    }
    final selected = item.value is String ? item.value as String : '';
    final defaultLabel = switch (auth) {
      'api_key' => 'Default (gpt-live-1.1)',
      'nous' => 'Default (gpt-live-1.2)',
      _ => 'Default (automatic)',
    };
    final options = <({String value, String label})>[
      for (final v in item.choices)
        (
          value: v,
          label: switch (v) {
            '' => defaultLabel,
            'gpt-live-1' => 'gpt-live-1 (deprecated)',
            _ => v,
          },
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioSelect<String>(
          key: ValueKey('setting:voice.gpt_live.model:$auth:$selected'),
          label: item.field.label,
          value: selected,
          options: options,
          onChanged: (v) => session.setValue(item.field.key, v),
        ),
        if (auth == 'auto')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Used for OpenAI API and Nous calls. ChatGPT sign-in uses gpt-live-1.1-codex.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  Widget _field(SettingsFieldState item) {
    final field = item.field;
    final value = item.value;
    if (field.key == 'voice.gpt_live.voice') {
      return _liveVoiceField(item);
    }
    if (field.key == 'voice.gpt_live.model') {
      return _liveModelField(item);
    }
    if (field.kind == AdminFieldKind.toggle) {
      if (value is! bool) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(field.label, style: Theme.of(context).textTheme.bodyLarge),
            const Text(
              'Current value unavailable. Choose explicitly to set it.',
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final enabled in [true, false])
                  StudioButtonPress(
                    child: OutlinedButton(
                      onPressed: () => session.setValue(field.key, enabled),
                      child: Text(enabled ? 'Enable' : 'Disable'),
                    ),
                  ),
              ],
            ),
          ],
        );
      }
      return CompactSwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(field.label),
        subtitle: field.help.isEmpty ? null : Text(field.help),
        value: value == true,
        onChanged: (v) => session.setValue(field.key, v),
      );
    }
    if (field.kind == AdminFieldKind.choice) {
      final choices = item.choices;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioSelect<String>(
            value: value is String ? value : null,
            label: field.label,
            options: [
              for (final v in choices)
                (
                  value: v,
                  label: v.isEmpty
                      ? 'Server default'
                      : field.key == 'agent.reasoning_effort' && v == 'none'
                      ? 'Off'
                      : field.key == 'voice.gpt_live.auth'
                      ? switch (v) {
                          'auto' => 'Auto',
                          'subscription' => 'ChatGPT subscription',
                          'api_key' => 'OpenAI API key',
                          'nous' => 'Nous credits',
                          _ => v,
                        }
                      : v,
                ),
            ],
            onChanged: (v) {
              if (field.key == 'voice.gpt_live.auth' &&
                  v == 'subscription' &&
                  _customLiveVoice) {
                setState(() => _customLiveVoice = false);
              }
              session.setValue(field.key, v);
            },
          ),
          if (item.choiceDescription != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                item.choiceDescription!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (field.help.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                field.help,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      );
    }
    final numeric = {
      AdminFieldKind.integer,
      AdminFieldKind.decimal,
    }.contains(field.kind);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final input = viewportSelection(
      TextFormField(
        key: ValueKey('setting:${field.key}'),
        controller: _inputs[field.key],
        decoration: InputDecoration(
          labelText: largeText ? null : field.label,
          suffixText: field.percentage ? '%' : null,
          helperText: field.help.isEmpty ? null : field.help,
          helperMaxLines: 8,
        ),
        minLines: field.kind == AdminFieldKind.lines
            ? 3
            : field.key == 'voice.gpt_live.instructions'
            ? 2
            : 1,
        maxLines: field.kind == AdminFieldKind.lines
            ? 6
            : field.key == 'voice.gpt_live.instructions'
            ? 5
            : 1,
        keyboardType: numeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : null,
        autovalidateMode: AutovalidateMode.always,
        validator: (_) => item.error,
        onChanged: (text) => session.setText(field.key, text),
        selectionWidthStyle: .tight,
      ),
    );
    if (!largeText) {
      return input;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(field.label, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 8),
        Semantics(label: field.label, child: input),
      ],
    );
  }

  Widget _comparison(SettingsFieldState item) {
    final tokens = WingTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: WingSpacing.sm),
      child: StudioErrorFrame(
        severity: StudioErrorSeverity.noResult,
        child: Padding(
          padding: const EdgeInsets.all(WingSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Current server value: ${item.serverText}',
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  height: 1.35,
                  color: tokens.onSurface,
                ),
              ),
              const SizedBox(height: WingSpacing.xs),
              Text(
                'Your value: ${item.text}',
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  height: 1.35,
                  color: tokens.muted,
                ),
              ),
              const SizedBox(height: WingSpacing.sm),
              Wrap(
                spacing: WingSpacing.sm,
                runSpacing: WingSpacing.xs,
                children: [
                  StudioButtonPress(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => _resolve(item, useServer: false),
                      child: const Text('Keep my value'),
                    ),
                  ),
                  StudioButtonPress(
                    child: TextButton(
                      onPressed: _saving
                          ? null
                          : () => _resolve(item, useServer: true),
                      child: const Text('Use server value'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _compressionDiagram() {
    final tokens = WingTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: WingSpacing.md),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(WingSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Make room in long conversations',
                style: tokens.typography.section.copyWith(fontSize: 14),
              ),
              const SizedBox(height: WingSpacing.xs),
              Text(
                'Compression starts at the threshold and aims for the target below. Recent protected messages stay in context.',
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  height: 1.35,
                  color: tokens.muted,
                ),
              ),
              for (final (key, label) in [
                ('compression.threshold', 'Start at'),
                ('compression.target_ratio', 'Target'),
              ])
                if (_fields.where((item) => item.field.key == key).firstOrNull
                    case final item? when item.value is num) ...[
                  const SizedBox(height: WingSpacing.md),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: WingSpacing.sm,
                    runSpacing: 2,
                    children: [
                      Text(
                        label,
                        style: tokens.typography.body.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        '${item.text}%',
                        style: tokens.typography.label.copyWith(
                          color: tokens.onSurface,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: WingSpacing.xs),
                  StudioCapacityMeter(
                    fraction: (item.value as num).toDouble().clamp(0, 1),
                    label: '$label ${item.text} percent of capacity',
                  ),
                ],
              const SizedBox(height: WingSpacing.sm),
              Text(
                'Configured limits · Not live usage',
                style: tokens.typography.label.copyWith(
                  color: tokens.muted,
                  fontWeight: FontWeight.w400,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      _syncInputs();
      return PopScope(
        canPop: _leave || (!_dirty && !_saving),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            _close();
          }
        },
        child: AdminPage(
          title: widget.title,
          scope: _profile.label,
          child: StudioPageLoading(
            active: _loading || _saving,
            label: _saving ? 'Saving settings' : 'Loading settings',
            child: _loading && !state.hasObservation
                ? const SizedBox.shrink()
                : !state.hasObservation
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: AdminNotice.error(
                      _error ?? 'Settings unavailable',
                      retry: session.load,
                    ),
                  )
                : Form(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        WingSpacing.lg,
                        WingSpacing.lg,
                        WingSpacing.lg,
                        WingSpacing.lg + MediaQuery.paddingOf(context).bottom,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const AdminScopeNote(
                            'Saved automatically for this profile. Existing chats may keep their current settings.',
                          ),
                          const SizedBox(height: WingSpacing.md),
                          if (_fields.any((item) => item.field.percentage))
                            _compressionDiagram(),
                          if (widget.explanation != null)
                            AdminNotice(widget.explanation!),
                          if (_error != null)
                            AdminNotice.error(
                              _error!,
                              key: _noticeAnchor,
                              retry: !state.uncertain && state.canSave
                                  ? _retrySave
                                  : null,
                            ),
                              if (state.uncertain)
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: StudioButtonPress(
                                    child: TextButton(
                                      onPressed: _loading || _saving
                                          ? null
                                          : session.reviewUncertain,
                                      child: const Text('Refresh and review'),
                                    ),
                                  ),
                                ),
                              if (_fields.length < session.requestedCount)
                                const AdminNotice(
                                  'Some settings are not exposed by this server.',
                                ),
                              if (_fields.isNotEmpty)
                                AdminGroup(
                                  children: [
                                    for (final item in _fields)
                                      AnimatedContainer(
                                        key: _anchors[item.field.key],
                                        duration:
                                            MediaQuery.disableAnimationsOf(
                                              context,
                                            )
                                            ? Duration.zero
                                            : WingMotion.standard,
                                        color:
                                            _emphasizeField &&
                                                widget.initialField ==
                                                    item.field.key
                                            ? Theme.of(
                                                context,
                                              ).colorScheme.primaryContainer
                                            : Colors.transparent,
                                        padding: const EdgeInsets.all(
                                          WingSpacing.md,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            _field(item),
                                            if (item.conflicted)
                                              _comparison(item),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      );
    },
  );
}
