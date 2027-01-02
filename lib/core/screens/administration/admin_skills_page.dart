import '../../widgets/dirty_editor_guard.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_operation_banner.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../../widgets/activity/activity_detail_actions.dart';
import '../../widgets/activity/skill_document_viewer.dart';
import 'package:flutter/material.dart';
import '../../models/profile_skills.dart';
import '../../presentation/skill_document.dart';
import '../../theme/wing_theme.dart';
import '../../services/profile_skills_session.dart';
import '../../services/administration_operation_session.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/read_recovery.dart';
import 'admin_widgets.dart';
import 'admin_operations_page.dart';

bool _isTransientSkillOperationNotice(String notice) =>
    notice == 'Update started.' ||
    notice == 'Install started.' ||
    notice == 'Uninstall started.' ||
    notice.startsWith('Inventory refreshed:');

Future<void> _showResult(
  BuildContext context,
  ProfileSkillsSession session,
  AdministrationOperationSession operation,
  String title,
) => adminPush(
  context,
  (context) => AdminActionPage(
    operation: operation,
    title: title,
    scope: session.scopeLabel,
  ),
);

Future<void> _runConfirmedSkillOperation({
  required BuildContext context,
  required bool Function() isMounted,
  required ProfileSkillsSession session,
  required StudioOperationController operation,
  required Future<bool> Function() confirm,
  required String startTitle,
  required String startDetail,
  required String startSemanticsLabel,
  required String resultTitle,
  required String successTitle,
  required String Function() successDetail,
  required String successSemanticsLabel,
  required Future<void> Function({
    required Future<bool> Function() confirm,
    required Future<void> Function(AdministrationOperationSession operation)
    showResult,
  })
  execute,
}) async {
  var confirmed = false;
  var openedResult = false;
  await execute(
    confirm: () async {
      final ok = await confirm();
      if (ok && isMounted()) {
        confirmed = true;
        operation.start(
          title: startTitle,
          detail: startDetail,
          semanticsLabel: startSemanticsLabel,
        );
      }
      return ok;
    },
    showResult: (resultOp) async {
      if (isMounted()) {
        openedResult = true;
        operation.clear();
        await _showResult(context, session, resultOp, resultTitle);
      }
    },
  );
  if (!isMounted() || !confirmed) return;
  if (session.state.error != null || !openedResult) {
    operation.clear();
    return;
  }
  operation.succeed(
    title: successTitle,
    detail: successDetail(),
    semanticsLabel: successSemanticsLabel,
  );
}

class AdminSkillLibraryPage extends StatefulWidget {
  const AdminSkillLibraryPage({super.key, required this.createSession});
  final ProfileSkillsSession Function() createSession;
  @override
  State<AdminSkillLibraryPage> createState() => _AdminSkillLibraryPageState();
}

class _AdminSkillLibraryPageState extends State<AdminSkillLibraryPage> {
  late final _session = widget.createSession();
  final _search = TextEditingController();
  String _query = '';
  bool _usageOrder = false;
  @override
  void initState() {
    super.initState();
    _session.refresh();
  }

  @override
  void dispose() {
    _session.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(InstalledSkill skill) async {
    final route = _session.openSkill(skill);
    try {
      await adminPush(
        context,
        (_) => AdminSkillDetail(session: _session, route: route),
      );
    } finally {
      _session.releaseDetail(route);
    }
    await _session.refresh();
  }

  @override
  Widget build(BuildContext context) => AdminPage(
    title: 'Skill library',
    scope: _session.scopeLabel,
    child: _SkillsRead(
      session: _session,
      retry: _session.refresh,
      builder: (state) {
        final rows = [...state.installed];
        if (_usageOrder) rows.sort((a, b) => b.usage.compareTo(a.usage));
        final matches = rows.where((s) => s.matches(_query)).toList();
        return StudioRefresh(
          available: false,
          enabled: !state.busy,
          label: 'Refreshing skills',
          onRefresh: _session.refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
          children: [
            viewportSelection(
              TextField(
                controller: _search,
                decoration: const InputDecoration(
                  labelText: 'Search installed skills',
                ),
                onChanged: (value) =>
                    setState(() => _query = value.toLowerCase()),
                selectionWidthStyle: .tight,
              ),
            ),
            CompactSwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Order by recorded usage'),
              value: _usageOrder,
              onChanged: (value) => setState(() => _usageOrder = value),
            ),
            for (final skill in matches)
              StudioButtonPress(
                key: ValueKey(skill.identityKey),
                child: ListTile(
                  title: skill.isRevoked
                      ? Wrap(
                          spacing: WingSpacing.sm,
                          runSpacing: WingSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(skill.name),
                            AdminStatusPill(
                              label: 'Revoked',
                              color: WingTokens.of(context).danger,
                            ),
                          ],
                        )
                      : Text(skill.name),
                  subtitle: skill.isRevoked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${skill.provenance} · ${skill.usage} recorded uses',
                            ),
                            const SizedBox(height: WingSpacing.xs),
                            Text(
                              skill.revoked!,
                              style: WingTokens.of(context).typography.body
                                  .copyWith(
                                    fontSize: 13,
                                    height: 1.35,
                                    color: WingTokens.of(context).danger,
                                  ),
                            ),
                            const SizedBox(height: WingSpacing.xs),
                            Text(
                              skill.uninstallable &&
                                      !state.hasCollidingSkillName(skill.name)
                                  ? 'Disabled · Open to uninstall this Hub skill.'
                                  : 'Disabled · Open for removal instructions.',
                              style: WingTokens.of(context).typography.label
                                  .copyWith(
                                    color: WingTokens.of(context).muted,
                                    fontWeight: FontWeight.w400,
                                    letterSpacing: 0,
                                  ),
                            ),
                          ],
                        )
                      : Text(
                          '${skill.provenance} · ${skill.usage} recorded uses${skill.locked ? ' · Locked against agent edits' : ''}',
                        ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: state.canMutate ? () => _open(skill) : null,
                ),
              ),
            if (rows.isEmpty)
              const AdminNotice('No skills reported for this profile.')
            else if (matches.isEmpty) ...[
              const AdminNotice('No installed skills match this search.'),
              StudioButtonPress(
                child: TextButton(
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                  },
                  child: const Text('Clear search'),
                ),
              ),
            ],
          ],
          ),
        );
      },
    ),
  );
}

class AdminSkillDetail extends StatefulWidget {
  const AdminSkillDetail({
    super.key,
    required this.session,
    required this.route,
  });
  final ProfileSkillsSession session;
  final SkillDetailRoute route;
  @override
  State<AdminSkillDetail> createState() => _AdminSkillDetailState();
}

class _AdminSkillDetailState extends State<AdminSkillDetail> {
  late final _session = widget.session;
  late final _route = widget.route;
  final StudioOperationController _operation = StudioOperationController();
  bool _initialReadPending = true;
  @override
  void initState() {
    super.initState();
    // The library still listens to this borrowed owner while Navigator builds
    // the detail. Notify it only after that frame, keeping loading visible now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _initialReadPending = false;
      _session.loadDetail(_route);
    });
  }

  @override
  void dispose() {
    _operation.dispose();
    _session.releaseDetail(_route);
    super.dispose();
  }

  Future<void> _edit() async {
    final editor = _session.openEditor(_route);
    try {
      await adminPushCapturedProfile(
        context,
        (_) =>
            AdminSkillEditor(session: _session, route: editor, detail: _route),
      );
    } finally {
      _session.releaseEditor(editor);
    }
    await _session.loadDetail(_route);
  }

  Future<void> _archive() async {
    final removed = await _session.archive(
      _route,
      () => adminConfirm(
        context,
        'Archive ${_route.skill.name}?',
        'Move this local or learned skill out of the active skill library for ${_session.profileName}.',
        action: 'Archive',
        actionIcon: Icons.archive_outlined,
        destructive: true,
      ),
    );
    if (!mounted) return;
    if (removed) {
      Navigator.pop(context);
    } else if (_session.state.error case final error?) {
      adminMessage(context, error, isError: true);
    }
  }

  Future<void> _updateSingleDetail(InstalledSkill current) =>
      _runConfirmedSkillOperation(
        context: context,
        isMounted: () => mounted,
        session: _session,
        operation: _operation,
        confirm: () => adminConfirm(
          context,
          'Update ${current.name}?',
          'Hermes will update ${current.name} in ${_session.profileName}.',
          action: 'Update skill',
          actionIcon: Icons.system_update_alt,
          destructive: false,
        ),
        startTitle: 'Updating ${current.name}…',
        startDetail: 'Starting skill update on Hermes',
        startSemanticsLabel: 'Updating ${current.name}',
        resultTitle: 'Update skill',
        successTitle: 'Hub skill update finished',
        successDetail: () => 'Skill inventory and update status refreshed.',
        successSemanticsLabel: 'Hub skill update finished',
        execute: ({required confirm, required showResult}) => _session.updateOne(
          current.hubLockKey,
          confirm: confirm,
          showResult: showResult,
          isCurrent: () => mounted,
        ),
      );

  Future<void> _uninstall() => _runConfirmedSkillOperation(
    context: context,
    isMounted: () => mounted,
    session: _session,
    operation: _operation,
    confirm: () => adminConfirm(
      context,
      'Uninstall ${_route.skill.name}?',
      'Remove this Hub skill from ${_session.profileName}.',
      action: 'Uninstall',
      actionIcon: Icons.delete_outline,
      destructive: true,
    ),
    startTitle: 'Uninstalling ${_route.skill.name}…',
    startDetail: 'Starting skill uninstall on Hermes',
    startSemanticsLabel: 'Uninstalling ${_route.skill.name}',
    resultTitle: 'Uninstall skill',
    successTitle: 'Skill uninstall finished',
    successDetail: () => 'Skill inventory refreshed.',
    successSemanticsLabel: 'Skill uninstall finished',
    execute: ({required confirm, required showResult}) =>
        _session.uninstall(_route, confirm: confirm, showResult: showResult),
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final state = _session.state;
      final instructions = state.instructions;
      if (instructions == null) {
        return AdminPage(
          title: _route.skill.name,
          scope: _session.scopeLabel,
          child: _SkillsRead(
            session: _session,
            initialReadPending: _initialReadPending,
            retry: () => _session.loadDetail(_route),
            builder: (_) => const SizedBox.shrink(),
          ),
        );
      }
      final current = _session.currentSkill(_route) ?? _route.skill;
      final uninstallAmbiguity = _session.hubUninstallAmbiguity(_route);
      final document = SkillDocument.fromReceived(
        name: instructions.name,
        content: instructions.content,
        sourcePath: instructions.sourcePath,
        description: current.isRevoked && current.description == current.revoked
            ? null
            : current.description,
      );
      return SkillDocumentViewer(
        document: document,
        createReader: () => _session.reader(document.readerTarget),
        actions: [
          ActivityDetailAction(
            label: current.locked
                ? 'Unlock agent edits'
                : 'Lock against agent edits',
            icon: current.locked
                ? Icons.lock_outline
                : Icons.lock_open_outlined,
            onPressed: _session.canSetLocked(_route)
                ? () async {
                    await _session.setLocked(_route, !current.locked);
                  }
                : null,
          ),
          if (current.editable) ...[
            ActivityDetailAction(
              label: 'Edit instructions',
              icon: Icons.edit_outlined,
              onPressed: _session.canEdit(_route) ? _edit : null,
            ),
            ActivityDetailAction(
              label: 'Archive skill',
              icon: Icons.archive_outlined,
              onPressed: _session.canEdit(_route) ? _archive : null,
            ),
          ],
          if (current.uninstallable && !current.isRevoked)
            ActivityDetailAction(
              label: 'Update Hub skill',
              icon: Icons.system_update_alt,
              onPressed: state.canMutate
                  ? () => _updateSingleDetail(current)
                  : null,
            ),
          if (current.uninstallable)
            ActivityDetailAction(
              label: 'Uninstall Hub skill',
              icon: Icons.delete_outline,
              onPressed: _session.canUninstall(_route) ? _uninstall : null,
            ),
        ],
        bodyBuilder: (context, body) => StudioPageLoading(
          active:
              state.saving ||
              state.phase == SkillsPhase.reading ||
              state.phase == SkillsPhase.result,
          label: state.saving || state.phase == SkillsPhase.result
              ? 'Saving skill'
              : 'Refreshing skill',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StudioOperationBanner.controlled(
                controller: _operation,
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.md,
                  WingSpacing.sm,
                  WingSpacing.md,
                  0,
                ),
              ),
              if (current.isRevoked)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.md,
                      WingSpacing.sm,
                      WingSpacing.md,
                      WingSpacing.xs,
                    ),
                    child: StudioError(
                      current.revoked!,
                      detail: uninstallAmbiguity != null
                          ? 'This skill is disabled and cannot be enabled, edited, or locked. $uninstallAmbiguity'
                          : current.uninstallable
                          ? 'This skill is disabled and cannot be enabled, edited, or locked. Use Skill actions to uninstall it from ${_session.profileName}.'
                          : current.path != null
                          ? 'This skill is disabled and cannot be enabled, edited, or locked. Remove ${current.path} on the server to clear this notice.'
                          : 'This skill is disabled and cannot be enabled, edited, or locked. Remove this skill folder on the server to clear this notice.',
                      severity: StudioErrorSeverity.error,
                      announce: false,
                    ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WingSpacing.md,
                    vertical: WingSpacing.xs,
                  ),
                  child: Text(
                    current.locked
                        ? 'Locked against agent edits'
                        : 'Agent edits are not locked',
                  ),
                ),
                if (uninstallAmbiguity != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.md,
                      0,
                      WingSpacing.md,
                      WingSpacing.xs,
                    ),
                    child: StudioError(
                      'Hub uninstall unavailable for duplicate name',
                      detail: uninstallAmbiguity,
                      severity: StudioErrorSeverity.noResult,
                      announce: false,
                    ),
                  ),
              ],
              Expanded(
                child: _SkillsRead(
                  session: _session,
                  initialReadPending: _initialReadPending,
                  retry: () => _session.loadDetail(_route),
                  builder: (_) => StudioRefresh(
                    available: true,
                    enabled: !state.busy,
                    label: 'Refreshing skill',
                    onRefresh: () => _session.loadDetail(_route),
                    child: body,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class AdminSkillEditor extends StatefulWidget {
  const AdminSkillEditor({
    super.key,
    required this.session,
    required this.route,
    required this.detail,
  });
  final ProfileSkillsSession session;
  final SkillEditorRoute route;
  final SkillDetailRoute detail;
  @override
  State<AdminSkillEditor> createState() => _AdminSkillEditorState();
}

class _AdminSkillEditorState extends State<AdminSkillEditor> {
  final _guardKey = GlobalKey<DirtyEditorGuardState>();
  late final _session = widget.session;
  late final _route = widget.route;
  late final _detail = widget.detail;
  late final _input = TextEditingController(text: _route.initial);
  @override
  void dispose() {
    _session.releaseEditor(_route);
    _input.dispose();
    super.dispose();
  }

  Future<bool> _confirmLeave() => _session.requestClose(
    _route,
    () => adminConfirm(
      context,
      'Discard instruction edits?',
      'The unsaved instructions will be discarded.',
      action: 'Discard',
      actionIcon: Icons.delete_outline,
      destructive: true,
    ),
  );

  Future<void> _close() async {
    await _guardKey.currentState?.requestClose();
  }

  Future<void> _save() async {
    await _session.save(_route);
    if (mounted) {
      if (_session.state.notice case final notice?) {
        adminMessage(context, notice);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final state = _session.state;
      return DirtyEditorGuard(
        key: _guardKey,
        dirty: !state.canPopEditor && !state.busy,
        busy: state.busy,
        onLeave: _confirmLeave,
        child: AdminPage(
          title: 'Edit ${_route.name}',
          scope: _session.scopeLabel,
          bottomNavigationBar: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: StudioFormActions(
                onCancel: state.busy ? null : _close,
                onConfirm: state.canSave ? _save : null,
                confirmLabel: 'Save skill',
                busy: state.saving,
                progressLabel: 'Saving skill',
              ),
            ),
          ),
          child: Column(
            children: [
              if (state.error ?? state.edit?.validationError case final error?)
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: AdminNotice.error(
                      error,
                      retry: state.busy
                          ? null
                          : () => _session.loadDetail(_detail),
                    ),
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: viewportSelection(
                    TextField(
                      controller: _input,
                      enabled: !state.busy,
                      expands: true,
                      minLines: null,
                      maxLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: const InputDecoration(
                        labelText: 'Instructions',
                      ),
                      onChanged: (value) => _session.edit(_route, value),
                      selectionWidthStyle: .tight,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class AdminSkillHubPage extends StatefulWidget {
  const AdminSkillHubPage({super.key, required this.createSession});
  final ProfileSkillsSession Function() createSession;
  @override
  State<AdminSkillHubPage> createState() => _AdminSkillHubPageState();
}

class _AdminSkillHubPageState extends State<AdminSkillHubPage> {
  late final _session = widget.createSession();
  final _updateNamesScroll = ScrollController();
  final StudioOperationController _operation = StudioOperationController();
  @override
  void initState() {
    super.initState();
    _session.refresh(automatic: true);
    _session.checkUpdates(automatic: true);
  }

  @override
  void dispose() {
    _operation.dispose();
    _session.dispose();
    _updateNamesScroll.dispose();
    super.dispose();
  }

  Future<void> _open(HubSkill skill) async {
    final route = _session.openPreview(skill);
    try {
      await adminPush(
        context,
        (_) => AdminSkillPreview(session: _session, route: route),
      );
    } finally {
      _session.releasePreview(route);
    }
    await _session.refresh(automatic: true);
  }

  Future<void> _update() => _runConfirmedSkillOperation(
    context: context,
    isMounted: () => mounted,
    session: _session,
    operation: _operation,
    confirm: () => adminConfirm(
      context,
      'Update installed Hub skills?',
      'Hermes will update installed Hub skills in ${_session.profileName} as a group.',
      action: 'Update skills',
      actionIcon: Icons.system_update_alt,
      destructive: false,
    ),
    startTitle: 'Updating Hub skills…',
    startDetail: 'Starting skill update on Hermes',
    startSemanticsLabel: 'Updating Hub skills',
    resultTitle: 'Update skills',
    successTitle: 'Hub skill update finished',
    successDetail: () => 'Catalog and update status refreshed.',
    successSemanticsLabel: 'Hub skill update finished',
    execute: ({required confirm, required showResult}) =>
        _session.update(confirm: confirm, showResult: showResult),
  );

  Future<void> _updateOne(HubSkillUpdate update) => _runConfirmedSkillOperation(
    context: context,
    isMounted: () => mounted,
    session: _session,
    operation: _operation,
    confirm: () => adminConfirm(
      context,
      'Update ${update.name}?',
      'Hermes will update ${update.name} in ${_session.profileName}.',
      action: 'Update skill',
      actionIcon: Icons.system_update_alt,
      destructive: false,
    ),
    startTitle: 'Updating ${update.name}…',
    startDetail: 'Starting skill update on Hermes',
    startSemanticsLabel: 'Updating ${update.name}',
    resultTitle: 'Update skill',
    successTitle: 'Hub skill update finished',
    successDetail: () => 'Catalog and update status refreshed.',
    successSemanticsLabel: 'Hub skill update finished',
    execute: ({required confirm, required showResult}) => _session.updateOne(
      update.name,
      confirm: confirm,
      showResult: showResult,
    ),
  );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final state = _session.state;
      final updates = state.hubUpdates;
      return AdminPage(
        title: 'Skill Hub',
        scope: _session.scopeLabel,
        child: StudioPageLoading(
          active:
              updates.showingProgress ||
              state.showingReadProgress ||
              state.saving ||
              state.phase == SkillsPhase.result,
          label: state.saving || state.phase == SkillsPhase.result
              ? 'Updating Hub skills'
              : state.showingReadProgress
              ? 'Loading skills'
              : 'Checking Hub skill updates',
          child: ReadRecovery(
            shouldRetry: () => _session.canRecoverRead,
            retry: () => _session.refresh(automatic: true),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StudioOperationBanner.controlled(controller: _operation),
                Expanded(
                  child: StudioRefresh(
                    available: false,
                    enabled: !state.busy && !updates.showingProgress,
                    label: 'Refreshing skills',
                    onRefresh: () => Future.wait([
                      _session.refresh(),
                      if (updates.canCheck) _session.checkUpdates(),
                    ]),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: viewportSelection(
                    TextField(
                      decoration: const InputDecoration(
                        labelText: 'Search catalogs',
                        helperMaxLines: 4,
                        helperText: 'Submit to search configured sources.',
                      ),
                      onSubmitted: (value) => _session.refresh(query: value),
                      selectionWidthStyle: .tight,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Installed Hub skills',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: 'Update installed Hub skills',
                              onPressed: state.canMutate ? _update : null,
                              icon: const Icon(Icons.system_update_alt),
                            ),
                          ),
                        ],
                      ),
                      ConstrainedBox(
                        key: const ValueKey('hub-update-status'),
                        constraints: BoxConstraints(
                          minHeight: MediaQuery.textScalerOf(context).scale(72),
                        ),
                        child: updates.error != null
                            ? Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: WingSpacing.sm,
                                ),
                                child: StudioRetryNotice(
                                  message: updates.error!,
                                  tooltip: 'Retry Hub update check',
                                  onRetry: updates.canCheck
                                      ? _session.checkUpdates
                                      : null,
                                ),
                              )
                            : updates.updates == null
                            ? const AdminNotice('Updates not checked')
                            : updates.updates!.isEmpty
                            ? const AdminNotice('No Hub skill updates reported')
                            : ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: MediaQuery.textScalerOf(
                                    context,
                                  ).scale(160),
                                ),
                                child: Scrollbar(
                                  controller: _updateNamesScroll,
                                  thumbVisibility: true,
                                  child: SingleChildScrollView(
                                    controller: _updateNamesScroll,
                                    primary: false,
                                    padding: const EdgeInsets.only(right: 12),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${updates.updates!.length} Hub skill ${updates.updates!.length == 1 ? 'update' : 'updates'} reported',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodyMedium,
                                        ),
                                        for (final update in updates.updates!)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 2,
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Text(update.name),
                                                ),
                                                StudioButtonPress(
                                                  child: IconButton(
                                                    key: ValueKey(
                                                      'hub-update-one-${update.name}',
                                                    ),
                                                    tooltip:
                                                        'Update ${update.name}',
                                                    visualDensity:
                                                        VisualDensity.compact,
                                                    onPressed: state.canMutate
                                                        ? () =>
                                                              _updateOne(update)
                                                        : null,
                                                    icon: const Icon(
                                                      Icons.system_update_alt,
                                                      size: 18,
                                                    ),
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
                      ),
                    ],
                  ),
                ),
                const SizedBox(key: ValueKey('hub-catalog')),
                if (state.error case final error?)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AdminNotice.error(
                      error,
                      retry: state.busy ? null : _session.refresh,
                    ),
                  ),
                if (state.notice case final notice?
                    when !_isTransientSkillOperationNotice(notice))
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AdminNotice(notice),
                  ),
                if (state.partial)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: AdminNotice(
                      'Some sources did not respond. Showing partial results.',
                    ),
                  ),
                if (state.hasObservation && state.catalog.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: AdminNotice('No skills found.'),
                  ),
                for (final skill in state.catalog)
                  StudioButtonPress(
                    child: ListTile(
                      title: Text(skill.name),
                      subtitle: Text('${skill.source} · ${skill.description}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: state.canMutate ? () => _open(skill) : null,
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

class AdminSkillPreview extends StatefulWidget {
  const AdminSkillPreview({
    super.key,
    required this.session,
    required this.route,
  });
  final ProfileSkillsSession session;
  final SkillPreviewRoute route;
  @override
  State<AdminSkillPreview> createState() => _AdminSkillPreviewState();
}

class _AdminSkillPreviewState extends State<AdminSkillPreview> {
  late final _session = widget.session;
  late final _route = widget.route;
  final StudioOperationController _operation = StudioOperationController();
  bool _initialReadPending = true;
  @override
  void initState() {
    super.initState();
    // Hub and preview share the owner, just like library and installed detail.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _initialReadPending = false;
      _session.loadPreview(_route);
    });
  }

  @override
  void dispose() {
    _operation.dispose();
    _session.releasePreview(_route);
    super.dispose();
  }

  Future<bool> _confirmAskInstall(SkillSecurityScan scan) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) {
          final tokens = WingTokens.of(context);
          final reason = scan.policyReason.isNotEmpty
              ? scan.policyReason
              : 'Security scan flagged this skill for review before installation.';
          final summary =
              scan.summary.isNotEmpty && scan.summary != scan.policyReason
              ? scan.summary
              : null;
          return StudioDialog(
            scrollable: true,
            title: const Text('Install despite security review?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StudioError(
                  reason,
                  detail: summary,
                  severity: StudioErrorSeverity.noResult,
                  announce: false,
                ),
                if (scan.findings.isNotEmpty) ...[
                  const SizedBox(height: WingSpacing.md),
                  for (var i = 0; i < scan.findings.length; i++) ...[
                    if (i > 0) const SizedBox(height: WingSpacing.xs),
                    _SkillScanFindingRow(finding: scan.findings[i]),
                  ],
                ],
                const SizedBox(height: WingSpacing.md),
                Text(
                  'Install ${_route.skill.identifier} into ${_session.profileName}?',
                  style: tokens.typography.body.copyWith(fontSize: 14),
                ),
              ],
            ),
            actions: [
              StudioFormActions(
                onCancel: () => Navigator.pop(context, false),
                onConfirm: () => Navigator.pop(context, true),
                confirmLabel: 'Install anyway',
                confirmIcon: Icons.download_outlined,
                destructive: true,
              ),
            ],
          );
        },
      ) ??
      false;

  Future<void> _install() {
    final scan = _session.state.previewScan;
    return _runConfirmedSkillOperation(
      context: context,
      isMounted: () => mounted,
      session: _session,
      operation: _operation,
      confirm: () => scan != null && scan.requiresReviewConfirmation
          ? _confirmAskInstall(scan)
          : adminConfirm(
              context,
              'Install this skill?',
              'Install ${_route.skill.identifier} into ${_session.profileName}. Review its source and instructions first.',
              action: 'Install',
              actionIcon: Icons.download_outlined,
              destructive: false,
            ),
      startTitle: 'Installing ${_route.skill.name}…',
      startDetail: 'Starting skill install on Hermes',
      startSemanticsLabel: 'Installing ${_route.skill.name}',
      resultTitle: 'Install skill',
      successTitle: 'Skill install finished',
      successDetail: () =>
          'Inventory refreshed (${_session.state.installed.length} installed skills).',
      successSemanticsLabel: 'Skill install finished',
      execute: ({required confirm, required showResult}) => _session.install(
        _route,
        reviewedScan: scan,
        confirm: confirm,
        showResult: showResult,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final state = _session.state;
      final preview = state.preview;
      final scan = state.previewScan;
      if (preview == null && scan?.isRevoked == true) {
        return AdminPage(
          title: _route.skill.name,
          scope: _session.scopeLabel,
          actions: const [
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Install skill',
                onPressed: null,
                icon: Icon(Icons.download_outlined),
              ),
            ),
          ],
          child: StudioPageLoading(
            active: state.phase == SkillsPhase.reading,
            label: 'Refreshing skill preview',
            child: StudioRefresh(
              available: true,
              enabled: !state.busy,
              label: 'Refreshing skill preview',
              onRefresh: () => _session.loadPreview(_route),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(WingSpacing.lg),
                children: [_SkillSecurityScanPanel(scan: scan!)],
              ),
            ),
          ),
        );
      }
      if (preview == null) {
        return AdminPage(
          title: 'Skill preview',
          scope: _session.scopeLabel,
          child: _SkillsRead(
            session: _session,
            initialReadPending: _initialReadPending,
            retry: () => _session.loadPreview(_route),
            builder: (_) => const SizedBox.shrink(),
          ),
        );
      }
      final document = SkillDocument.fromReceived(
        name: preview.name,
        content: preview.content,
        description: _route.skill.description,
        tags: preview.tags.isNotEmpty ? preview.tags : null,
      );
      final metaParts = [
        _session.scopeLabel,
        if (preview.source.isNotEmpty) preview.source,
        preview.trust,
        ?preview.repo,
        if (preview.files.isNotEmpty)
          '${preview.files.length} ${preview.files.length == 1 ? 'file' : 'files'}',
      ];
      return SkillDocumentViewer(
        document: document,
        actions: [
          ActivityDetailAction(
            label: 'Install skill',
            icon: Icons.download_outlined,
            busy: state.saving,
            onPressed: _session.canInstall(_route) ? _install : null,
          ),
        ],
        bodyBuilder: (context, body) => StudioPageLoading(
          active:
              state.saving ||
              state.phase == SkillsPhase.reading ||
              state.phase == SkillsPhase.result,
          label: state.saving || state.phase == SkillsPhase.result
              ? 'Installing skill'
              : 'Refreshing skill preview',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StudioOperationBanner.controlled(
                controller: _operation,
                padding: const EdgeInsets.fromLTRB(
                  WingSpacing.md,
                  WingSpacing.sm,
                  WingSpacing.md,
                  0,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(WingSpacing.sm),
                child: Text(
                  metaParts.join(' · '),
                  style: WingTokens.of(context).typography.label.copyWith(
                    color: WingTokens.of(context).muted,
                  ),
                ),
              ),
              if (scan != null)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.42,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.sm,
                      0,
                      WingSpacing.sm,
                      WingSpacing.xs,
                    ),
                    child: _SkillSecurityScanPanel(scan: scan),
                  ),
                )
              else if (state.previewScanError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    WingSpacing.sm,
                    0,
                    WingSpacing.sm,
                    WingSpacing.xs,
                  ),
                  child: Text(
                    'Security scan unavailable. Refresh to review before installing.',
                    style: WingTokens.of(context).typography.label.copyWith(
                      color: WingTokens.of(context).muted,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              Expanded(
                child: _SkillsRead(
                  session: _session,
                  initialReadPending: _initialReadPending,
                  retry: () => _session.loadPreview(_route),
                  builder: (_) => StudioRefresh(
                    available: false,
                    enabled: !state.busy,
                    label: 'Refreshing skill preview',
                    onRefresh: () => _session.loadPreview(_route),
                    child: body,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _SkillSecurityScanPanel extends StatelessWidget {
  const _SkillSecurityScanPanel({required this.scan});

  final SkillSecurityScan scan;

  static String _verdictLabel(String verdict) {
    final trimmed = verdict.trim();
    if (trimmed.isEmpty) return 'Unknown';
    return '${trimmed[0].toUpperCase()}${trimmed.substring(1)}';
  }

  static String? _countsSubtitle(Map<String, int> counts) {
    final parts = <String>[];
    for (final sev in const ['critical', 'high', 'medium', 'low']) {
      final count = counts[sev] ?? 0;
      if (count > 0) parts.add('$count $sev');
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final Color accent;
    final IconData icon;
    final String policyLabel;
    if (scan.isRevoked) {
      accent = tokens.danger;
      icon = Icons.gpp_bad_outlined;
      policyLabel = 'Revoked';
    } else {
      switch (scan.policy) {
        case SkillScanPolicy.block:
          accent = tokens.danger;
          icon = Icons.gpp_bad_outlined;
          policyLabel = 'Blocked';
        case SkillScanPolicy.ask:
          accent = tokens.warning;
          icon = Icons.gpp_maybe_outlined;
          policyLabel = 'Review required';
        case SkillScanPolicy.allow:
          accent = tokens.success;
          icon = Icons.verified_user_outlined;
          policyLabel = 'Allowed';
      }
    }
    final counts = _countsSubtitle(scan.severityCounts);
    final subtitleParts = [
      'Verdict: ${_verdictLabel(scan.verdict)}',
      ?counts,
    ];
    final reason = scan.policyReason.isNotEmpty
        ? scan.policyReason
        : scan.summary;
    final extraSummary =
        scan.summary.isNotEmpty && scan.summary != reason ? scan.summary : null;
    final guidance = scan.isRevoked
        ? 'Installation is disabled because this skill has been revoked.'
        : scan.blocksInstall
        ? 'Installation is blocked by Hermes security policy.'
        : scan.requiresReviewConfirmation
        ? 'Review these findings; explicit confirmation is required to install.'
        : null;
    return AdminStatusCard(
      key: const ValueKey('skill-security-scan-panel'),
      icon: icon,
      iconColor: accent,
      title: 'Security scan',
      trailingMeta: AdminStatusPill(label: policyLabel, color: accent),
      subtitle: subtitleParts.join(' · '),
      detail: reason.isNotEmpty ? reason : null,
      body:
          (extraSummary != null ||
              guidance != null ||
              scan.findings.isNotEmpty)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (extraSummary != null)
                  Text(
                    extraSummary,
                    style: tokens.typography.body.copyWith(
                      fontSize: 13,
                      height: 1.35,
                      color: tokens.onSurface,
                    ),
                  ),
                if (guidance != null) ...[
                  if (extraSummary != null)
                    const SizedBox(height: WingSpacing.xs),
                  Text(
                    guidance,
                    style: tokens.typography.label.copyWith(
                      color: scan.blocksInstall ? tokens.danger : tokens.muted,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0,
                    ),
                  ),
                ],
                if (scan.findings.isNotEmpty) ...[
                  if (extraSummary != null || guidance != null)
                    const SizedBox(height: WingSpacing.sm),
                  for (var i = 0; i < scan.findings.length; i++) ...[
                    if (i > 0) const SizedBox(height: WingSpacing.xs),
                    _SkillScanFindingRow(finding: scan.findings[i]),
                  ],
                ],
              ],
            )
          : null,
    );
  }
}

class _SkillScanFindingRow extends StatelessWidget {
  const _SkillScanFindingRow({required this.finding});

  final SkillSecurityFinding finding;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final severityLower = finding.severity.toLowerCase();
    final Color color = switch (severityLower) {
      'critical' || 'high' => tokens.danger,
      'medium' => tokens.warning,
      _ => tokens.muted,
    };
    return Container(
      padding: const EdgeInsets.all(WingSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: WingSpacing.sm,
            runSpacing: WingSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AdminStatusPill(
                label: finding.severity.toUpperCase(),
                color: color,
              ),
              if (finding.category.isNotEmpty)
                Text(
                  finding.category,
                  style: tokens.typography.label.copyWith(
                    color: tokens.onSurface,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0,
                  ),
                ),
              if (finding.location case final loc?)
                Text(
                  loc,
                  style: tokens.typography.mono.copyWith(
                    fontSize: 12,
                    color: tokens.muted,
                  ),
                ),
            ],
          ),
          if (finding.description.isNotEmpty) ...[
            const SizedBox(height: WingSpacing.xs),
            Text(
              finding.description,
              style: tokens.typography.body.copyWith(
                fontSize: 13,
                height: 1.35,
                color: tokens.onSurface,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Read progress/recovery are presentation; the session decides retry eligibility.
class _SkillsRead extends StatelessWidget {
  const _SkillsRead({
    required this.session,
    required this.retry,
    required this.builder,
    this.initialReadPending = false,
  });
  final ProfileSkillsSession session;
  final Future<void> Function() retry;
  final Widget Function(ProfileSkillsState) builder;
  final bool initialReadPending;
  @override
  Widget build(BuildContext context) => ReadRecovery(
    shouldRetry: () => session.canRecoverRead,
    retry: retry,
    child: ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final state = session.state;
        return StudioLoadingRegion(
          available: state.hasObservation,
          busy:
              initialReadPending ||
              state.phase == SkillsPhase.reading ||
              state.saving,
          label: 'Loading skills',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state.error case final error?)
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AdminNotice.error(
                      error,
                      retry: state.busy ? null : retry,
                    ),
                  ),
                ),
              if (state.notice case final notice?
                  when !_isTransientSkillOperationNotice(notice))
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: AdminNotice(notice),
                ),
              if (state.hasObservation)
                Expanded(key: const ValueKey('content'), child: builder(state)),
            ],
          ),
        );
      },
    ),
  );
}
