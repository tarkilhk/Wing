import '../../widgets/selection_viewport.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../controllers/profile_voice_controller.dart';
import '../../models/profile_voice.dart';
import '../../models/profile_tool_setup.dart';
import '../../services/administration_operation_session.dart';
import '../../widgets/studio_selection_tile.dart';
import '../../widgets/studio_select.dart';
import '../../widgets/studio_operation_banner.dart';
import 'admin_widgets.dart';

class AdminSpeechSynthesisPage extends StatefulWidget {
  const AdminSpeechSynthesisPage({
    super.key,
    required this.createSession,
    required this.onCredential,
    required this.onResult,
  });
  final ProfileVoiceController Function() createSession;
  final Future<void> Function(BuildContext, ToolSetupCredential) onCredential;
  final Future<void> Function(BuildContext, AdministrationOperationSession)
  onResult;
  @override
  State<AdminSpeechSynthesisPage> createState() =>
      _AdminSpeechSynthesisPageState();
}

class _AdminSpeechSynthesisPageState extends State<AdminSpeechSynthesisPage>
    with WidgetsBindingObserver {
  late final _session = widget.createSession();
  final _custom = TextEditingController();
  final StudioOperationController _operation = StudioOperationController();
  int _voiceOpSeq = 0;

  @override
  void initState() {
    super.initState();
    _session.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(_session.stopPreview());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_changed);
    _operation.dispose();
    _session.dispose();
    _custom.dispose();
    super.dispose();
  }

  Future<void> _runVoiceSelect(
    String voice, {
    required bool clearCustom,
  }) async {
    final trimmed = voice.trim();
    final before = _session.state;
    if (clearCustom) _custom.clear();
    if (!before.canSelectVoice ||
        trimmed.isEmpty ||
        trimmed.length > 256 ||
        (!before.saving && trimmed == before.settings?.voice)) {
      await _session.select(voice);
      return;
    }
    final seq = ++_voiceOpSeq;
    _operation.start(title: 'Updating voice…');
    await _session.select(voice);
    if (!mounted || seq != _voiceOpSeq) return;
    final after = _session.state;
    if (after.error == null && after.settings?.voice == trimmed) {
      _operation.succeed(
        title: 'Voice updated',
        detail: 'Using ${after.selectedName}.',
      );
    } else {
      _operation.clear();
    }
  }

  void _select(String? voice) {
    if (voice == null) return;
    unawaited(_runVoiceSelect(voice, clearCustom: true));
  }

  void _customVoice() {
    final text = _custom.text.trim();
    if (text.isEmpty || text == _session.state.selected) return;
    unawaited(_runVoiceSelect(text, clearCustom: false));
  }

  Future<void> _refresh() {
    _custom.clear();
    return _session.load();
  }

  Future<void> _selectProvider(String? name) async {
    if (name == null) return;
    final before = _session.state;
    if (!before.enabled || before.provider?.name == name) return;
    _custom.clear();
    _operation.start(title: 'Switching speech provider…', detail: name);
    await _session.selectProvider(name);
    if (!mounted) return;
    final after = _session.state;
    if (after.error == null && after.provider?.name == name) {
      _operation.succeed(
        title: 'Speech provider updated',
        detail: 'Using $name.',
      );
    } else {
      _operation.clear();
    }
  }

  Future<void> _setup(String key) async {
    var started = false;
    await _session.setup(
      key,
      confirm: () async {
        final confirmed = await adminConfirm(
          context,
          'Install setup requirements?',
          'Hermes may download and install dependencies on the server. Other profiles can share those dependencies.',
          action: 'Run setup',
          actionIcon: Icons.build_outlined,
          destructive: false,
        );
        if (confirmed && mounted) {
          started = true;
          _operation.start(title: 'Starting speech setup…');
        }
        return confirmed;
      },
      openResult: (operation) async {
        _operation.clear();
        if (mounted) {
          await widget.onResult(context, operation);
        }
      },
    );
    if (mounted && started) {
      _operation.clear();
    }
  }

  Future<void> _secret(ToolSetupCredential field) => _session.reviewCredentials(
    field,
    () => widget.onCredential(context, field),
  );

  Future<void> _pickVoice(List<ProfileVoiceChoice> choices) async {
    await _session.stopPreview();
    if (!mounted) return;
    var search = '';
    final value = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final filtered = choices.where((v) => v.matches(search)).toList();
          return Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * .65,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _session.state.suggestedVoices
                        ? 'Suggested voices'
                        : 'Voices',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  if (choices.length > 8) ...[
                    viewportSelection(
                      TextField(
                        decoration: const InputDecoration(
                          labelText: 'Search voices',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (value) => update(() => search = value),
                        selectionWidthStyle: .tight,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Expanded(
                    child: RadioGroup<String>(
                      groupValue: _session.state.selected,
                      onChanged: (value) => Navigator.pop(context, value),
                      child: filtered.isEmpty
                          ? const Center(child: Text('No matching voices.'))
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final voice = filtered[index];
                                return StudioRadioTile<String>(
                                  value: voice.id,
                                  title: Text(voice.name),
                                  subtitle: voice.detail.isEmpty
                                      ? null
                                      : Text(voice.detail),
                                );
                              },
                            ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted && value != null) _select(value);
  }

  @override
  Widget build(BuildContext context) {
    final state = _session.state;
    final settings = state.settings;
    final provider = state.provider;
    final ready = state.ready;
    final rows = state.displayChoices;
    final playing = state.playing;
    final play = StudioButtonPress(
      child: TextButton.icon(
        onPressed: state.canPlay ? _session.play : null,
        icon: Icon(playing ? Icons.stop : Icons.play_arrow),
        label: Text(playing ? 'Stop' : 'Play'),
      ),
    );
    final voice = Semantics(
      button: true,
      child: StudioButtonPress(
        child: InkWell(
          onTap: state.canPickVoice ? () => _pickVoice(rows) : null,
          borderRadius: BorderRadius.circular(6),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: 'Voice',
              enabled: state.canEnterVoice,
              suffixIcon: const Icon(Icons.expand_more),
            ),
            child: Text(state.selectedName),
          ),
        ),
      ),
    );
    return AdminPage(
      title: 'Speech synthesis',
      scope: _session.scopeLabel,
      child: StudioPageLoading(
        active: state.showProgress || state.saving,
        label: switch (state.phase) {
          ProfileVoicePhase.savingVoice => 'Saving voice',
          ProfileVoicePhase.changingProvider => 'Switching speech provider',
          ProfileVoicePhase.runningSetup => 'Starting speech setup',
          _ => 'Loading speech settings',
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StudioOperationBanner.controlled(
              controller: _operation,
              dismissTooltip: 'Dismiss speech status',
            ),
            Expanded(
              child: StudioRefresh(
                available: state.readiness != null,
                enabled: state.canRefresh,
                label: 'Loading speech settings',
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(WingSpacing.lg),
                children: [
                  if (state.error != null)
                    AdminNotice.error(state.error!, retry: _refresh),
                  if (state.readiness?.providers.isNotEmpty == true) ...[
                    AdminGroup(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(WingSpacing.md),
                          child: StudioSelect<String>(
                            label: 'Provider',
                            value: provider?.name,
                            options: [
                              for (final row in state.readiness!.providers)
                                (value: row.name, label: row.name),
                            ],
                            onChanged: state.enabled ? _selectProvider : null,
                          ),
                        ),
                        if (ready && settings != null)
                          Padding(
                            padding: const EdgeInsets.all(WingSpacing.md),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    if (MediaQuery.textScalerOf(
                                          context,
                                        ).scale(16) >
                                        24) {
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          voice,
                                          const SizedBox(
                                            height: WingSpacing.sm,
                                          ),
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: play,
                                          ),
                                        ],
                                      );
                                    }
                                    return Row(
                                      children: [
                                        Expanded(child: voice),
                                        const SizedBox(width: WingSpacing.sm),
                                        play,
                                      ],
                                    );
                                  },
                                ),
                                if (state.saving)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: WingSpacing.sm,
                                    ),
                                    child: Text(
                                      'Saving…',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ),
                                if (state.preparing)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: WingSpacing.sm,
                                    ),
                                    child: Text(
                                      'Preparing audio…',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    if (ready && state.playbackError != null) ...[
                      const SizedBox(height: WingSpacing.sm),
                      AdminNotice.error(state.playbackError!),
                    ],
                    if (ready && state.catalogueError != null) ...[
                      const SizedBox(height: WingSpacing.sm),
                      AdminNotice.error(state.catalogueError!, retry: _refresh),
                    ],
                  ] else if (!state.busy && state.error == null)
                    const AdminNotice('No speech providers are available.'),
                  if (provider != null && !ready) ...[
                    const SizedBox(height: WingSpacing.md),
                    AdminStatusCard(
                      icon: Icons.build_outlined,
                      iconColor: WingTokens.of(context).warning,
                      title: 'Setup required',
                      detail: state.readinessNotice,
                      actions: [
                        if (provider.setupKey != null)
                          StudioButtonPress(
                            child: OutlinedButton(
                              onPressed: !state.enabled
                                  ? null
                                  : () => _setup(provider.setupKey!),
                              child: const Text('Setup requirements'),
                            ),
                          ),
                      ],
                    ),
                    if (provider.credentials.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.md),
                      AdminGroup(children: _credentials(provider)),
                    ],
                  ],
                  if (provider != null) ...[
                    const SizedBox(height: WingSpacing.md),
                    AdminDisclosureCard(
                      title: 'Advanced',
                      children: [
                        if (ready && settings?.key != null)
                          Focus(
                            onFocusChange: (focused) {
                              if (!focused && state.canEnterVoice) {
                                _customVoice();
                              }
                            },
                            child: viewportSelection(
                              TextField(
                                controller: _custom,
                                enabled: state.canEnterVoice,
                                maxLength: 256,
                                decoration: const InputDecoration(
                                  labelText: 'Voice ID',
                                ),
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _customVoice(),
                                selectionWidthStyle: .tight,
                              ),
                            ),
                          ),
                        if (ready && provider.credentials.isNotEmpty) ...[
                          const SizedBox(height: WingSpacing.sm),
                          AdminGroup(children: _credentials(provider)),
                        ],
                        if (ready && provider.setupKey != null) ...[
                          const SizedBox(height: WingSpacing.sm),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: StudioButtonPress(
                              child: OutlinedButton(
                                onPressed: !state.enabled
                                    ? null
                                    : () => _setup(provider.setupKey!),
                                child: const Text('Setup requirements'),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _credentials(ToolSetupProvider provider) {
    final tokens = WingTokens.of(context);
    return [
      for (final field in provider.credentials)
        StudioButtonPress(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: WingSpacing.md,
            ),
            minTileHeight: 52,
            leading: Icon(
              Icons.key_outlined,
              size: 20,
              color: field.isSet ? tokens.success : tokens.muted,
            ),
            title: Text(
              field.prompt,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            subtitle: Text(
              field.isSet ? 'Configured' : 'Not configured',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            trailing: Icon(Icons.chevron_right, size: 20, color: tokens.muted),
            onTap: _session.state.canReviewCredentials
                ? () => _secret(field)
                : null,
          ),
        ),
    ];
  }
}
