import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_operation_banner.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../../widgets/read_recovery.dart';
import '../../models/profile_tool_setup.dart';
import '../../services/profile_tool_setup_session.dart';
import 'package:flutter/material.dart';
import '../../widgets/model_chooser.dart';
import 'admin_widgets.dart';
import 'admin_operations_page.dart';

class AdminToolSetupPage extends StatefulWidget {
  const AdminToolSetupPage({
    super.key,
    required this.createSession,
    required this.onCredential,
  });
  final ProfileToolSetupSession Function() createSession;
  final Future<void> Function(BuildContext, ToolSetupCredential) onCredential;
  @override
  State<AdminToolSetupPage> createState() => _AdminToolSetupPageState();
}

class _AdminToolSetupPageState extends State<AdminToolSetupPage> {
  late final _session = widget.createSession();
  final StudioOperationController _operation = StudioOperationController();

  @override
  void initState() {
    super.initState();
    _session.refresh();
  }

  @override
  void dispose() {
    _operation.dispose();
    _session.dispose();
    super.dispose();
  }

  Future<void> _models(String provider) async {
    final editor = _session.openModelEditor(provider);
    try {
      await adminPushCapturedProfile(
        context,
        (context) => AdminToolModelsPage(session: _session, editor: editor),
      );
    } finally {
      _session.releaseModelEditor(editor);
    }
  }

  Future<void> _selectProvider(
    String name, {
    required ToolWebCapability? capability,
  }) async {
    if (!_session.state.canChooseProvider) return;
    _operation.start(
      title: 'Switching provider…',
      detail: capability != null ? '$name (${capability.name})' : name,
    );
    await _session.selectProvider(name, capability: capability);
    if (!mounted) return;
    final state = _session.state;
    if (state.error == null &&
        state.acknowledgement?.kind == ToolSetupWriteKind.provider &&
        state.notice != null) {
      _operation.succeed(title: state.notice!);
    } else {
      _operation.clear();
    }
  }

  Future<void> _setup(String key) async {
    var started = false;
    await _session.runSetup(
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
          _operation.start(title: 'Starting setup…');
        }
        return confirmed;
      },
      showResult: (operation) async {
        _operation.clear();
        if (mounted) {
          await adminPushCapturedProfile(
            context,
            (context) => AdminActionPage(
              operation: operation,
              title: 'Tool setup',
              scope: _session.scopeLabel,
            ),
          );
        }
      },
    );
    if (mounted && started) {
      _operation.clear();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      final state = _session.state;
      final data = state.readiness;
      final loadingActive =
          state.saving ||
          state.phase == ToolSetupPhase.loadingReadiness ||
          state.phase == ToolSetupPhase.reviewingResult;
      return AdminPage(
        title: '${_session.tool} setup',
        scope: _session.scopeLabel,
        child: ReadRecovery(
          shouldRetry: () => _session.canRecoverReadiness,
          retry: _session.refresh,
          child: StudioPageLoading(
            active: loadingActive,
            label: state.saving
                ? 'Saving tool settings'
                : 'Loading tool settings',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StudioOperationBanner.controlled(
                  controller: _operation,
                  dismissTooltip: 'Dismiss tool setup status',
                ),
                if (data == null && state.error != null)
                  Expanded(
                    child: StudioRefresh(
                      available: false,
                      enabled: !state.busy,
                      label: 'Loading tool settings',
                      onRefresh: _session.refresh,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.lg,
                        ),
                        children: [
                          AdminNotice.error(
                            state.error!,
                            retry: state.busy ? null : _session.refresh,
                          ),
                        ],
                      ),
                    ),
                  ),
                if (data != null)
                  Expanded(
                    key: const ValueKey('content'),
                    child: StudioRefresh(
                      available: true,
                      enabled: !state.busy,
                      label: 'Loading tool settings',
                      onRefresh: _session.refresh,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(WingSpacing.lg),
                      children: [
                        if (state.notice case final notice?
                            when state.acknowledgement?.kind !=
                                ToolSetupWriteKind.provider)
                          AdminNotice(notice),
                        if (state.error case final error?)
                          AdminNotice.error(error),
                        if (data.providers.isEmpty)
                          const AdminNotice(
                            'No guided provider setup is reported for this toolset.',
                          ),
                        for (final row in data.providers)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: WingSpacing.md,
                            ),
                            child: AdminGroup(
                              key: Key('tool-provider-${row.name}'),
                              selected: row.selected,
                              children: [
                                Semantics(
                                  selected: row.selected,
                                  child: Padding(
                                    padding: const EdgeInsets.all(
                                      WingSpacing.md,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Wrap(
                                          spacing: WingSpacing.sm,
                                          runSpacing: WingSpacing.xs,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              row.name,
                                              style: tokens.typography.section
                                                  .copyWith(fontSize: 15),
                                            ),
                                            if (row.selectedLabel
                                                case final label?)
                                              AdminStatusPill(
                                                label: label,
                                                color: tokens.accent,
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          row.status,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (row.capabilities.isNotEmpty ||
                                    data.offersProviderSelection ||
                                    data.hasModelCatalog ||
                                    row.setupKey != null)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: WingSpacing.md,
                                      vertical: WingSpacing.xs,
                                    ),
                                    child: Wrap(
                                      spacing: WingSpacing.sm,
                                      runSpacing: WingSpacing.xs,
                                      children: [
                                        if (row.capabilities.isNotEmpty)
                                          for (final capability
                                              in row.capabilities)
                                            StudioButtonPress(
                                              child: OutlinedButton(
                                                onPressed:
                                                    state.canChooseProvider
                                                    ? () => _selectProvider(
                                                        row.name,
                                                        capability: capability,
                                                      )
                                                    : null,
                                                child: Text(
                                                  'Use for ${capability.name}',
                                                ),
                                              ),
                                            )
                                        else if (data.offersProviderSelection)
                                          StudioButtonPress(
                                            child: OutlinedButton(
                                              onPressed: state.canChooseProvider
                                                  ? () => _selectProvider(
                                                      row.name,
                                                      capability: null,
                                                    )
                                                  : null,
                                              child: const Text('Use provider'),
                                            ),
                                          ),
                                        if (data.hasModelCatalog)
                                          StudioButtonPress(
                                            child: TextButton(
                                              onPressed: state.canOpenModels
                                                  ? () => _models(row.name)
                                                  : null,
                                              child: const Text('Models'),
                                            ),
                                          ),
                                        if (row.setupKey case final key?)
                                          StudioButtonPress(
                                            child: TextButton(
                                              onPressed: state.canRunSetup
                                                  ? () => _setup(key)
                                                  : null,
                                              child: const Text(
                                                'Setup requirements',
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                for (final field in row.credentials)
                                  StudioButtonPress(
                                    child: ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: WingSpacing.md,
                                          ),
                                      minTileHeight: 52,
                                      leading: Icon(
                                        Icons.key_outlined,
                                        size: 20,
                                        color: field.isSet
                                            ? tokens.success
                                            : tokens.muted,
                                      ),
                                      title: Text(
                                        field.prompt,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      subtitle: Text(
                                        field.isSet
                                            ? 'Available to this profile'
                                            : 'Not available',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                      trailing: Icon(
                                        Icons.chevron_right,
                                        size: 20,
                                        color: tokens.muted,
                                      ),
                                      onTap: state.canReviewCredentials
                                          ? () => _session.reviewCredentials(
                                              () => widget.onCredential(
                                                context,
                                                field,
                                              ),
                                            )
                                          : null,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class AdminToolModelsPage extends StatefulWidget {
  const AdminToolModelsPage({
    super.key,
    required this.session,
    required this.editor,
  });
  final ProfileToolSetupSession session;
  final ToolModelEditor editor;
  @override
  State<AdminToolModelsPage> createState() => _AdminToolModelsPageState();
}

class _AdminToolModelsPageState extends State<AdminToolModelsPage> {
  late final _session = widget.session;
  late final _editor = widget.editor;
  bool _initialReadPending = true;

  @override
  void initState() {
    super.initState();
    // AdminToolSetupPage still listens to this borrowed session while
    // Navigator builds the models route. Notify it only after that frame,
    // keeping loading visible now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _initialReadPending = false;
      _session.loadModels(_editor);
      if (!_session.state.busy) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    if (_session.state.phase == ToolSetupPhase.loadingModels) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _session.releaseModelEditor(_editor);
      });
    } else {
      _session.releaseModelEditor(_editor);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminPage(
    title: '${_editor.provider} models',
    scope: _session.scopeLabel,
    child: ReadRecovery(
      shouldRetry: () => _session.canRecoverModels(_editor),
      retry: () => _session.loadModels(_editor),
      child: ListenableBuilder(
        listenable: _session,
        builder: (context, _) {
          final state = _session.state;
          final models = state.models?.provider == _editor.provider
              ? state.models
              : null;
          return StudioLoadingRegion(
            available: models != null && !state.saving,
            busy: _initialReadPending || state.busy,
            label: state.saving ? 'Saving model' : 'Loading models',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.error case final error?)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AdminNotice.error(
                      error,
                      retry: state.busy
                          ? null
                          : () => _session.loadModels(_editor),
                    ),
                  ),
                if (state.notice case final notice?)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AdminNotice(notice),
                  ),
                if (models != null && !models.hasModels)
                  const Expanded(
                    child: Center(
                      child: AdminNotice(
                        'This tool provider does not expose a model catalog here.',
                      ),
                    ),
                  )
                else if (models != null)
                  Expanded(
                    key: const ValueKey('content'),
                    child: ModelChooser(
                      choices: models.choices,
                      selected: state.modelSelection,
                      onSelected: (selection) {
                        if (selection.choice case final choice?) {
                          _session.stageModel(_editor, choice);
                        }
                      },
                      onRefresh: () => _session.refreshModelChoices(_editor),
                      scopeLabel: 'Models for ${_editor.provider}',
                      keyPrefix: 'tool-model',
                      groupByProvider: false,
                      promoteSelected: true,
                      selectedStatus: state.modelSelectionStatus,
                      enabled: state.canStageModel,
                    ),
                  ),
                if (models?.hasModels == true)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: WingTokens.of(context).raised,
                      border: Border(
                        top: BorderSide(color: WingTokens.of(context).border),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.lg,
                          vertical: WingSpacing.sm,
                        ),
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: StudioFormActions(
                            onCancel: state.saving
                                ? null
                                : () => Navigator.maybePop(context),
                            onConfirm: state.canSaveModel
                                ? () => _session.saveModel(_editor)
                                : null,
                            confirmLabel: 'Save tool model',
                            busy: state.saving,
                            progressLabel: 'Saving tool model',
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );
}
