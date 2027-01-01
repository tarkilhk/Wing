import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_error.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/profile_identity_edit.dart';
import '../../services/profile_identity_edit_session.dart';
import '../../widgets/dirty_editor_guard.dart';
import '../../widgets/server_connection_label.dart';
import 'admin_widgets.dart';

Future<bool> showAdminIdentityEditor(
  BuildContext context, {
  required ProfileIdentityEditSession Function() createSession,
}) async {
  final status = ServerConnectionScope.of(context);
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) {
            final page = AdminIdentityPage(createSession: createSession);
            return status == null
                ? page
                : ServerConnectionScope(status: status, child: page);
          },
        ),
      ) ??
      false;
}

/// Input, focus and navigation for one route-owned identity edit session.
class AdminIdentityPage extends StatefulWidget {
  const AdminIdentityPage({super.key, required this.createSession});
  final ProfileIdentityEditSession Function() createSession;

  @override
  State<AdminIdentityPage> createState() => _AdminIdentityPageState();
}

class _AdminIdentityPageState extends State<AdminIdentityPage> {
  final _guardKey = GlobalKey<DirtyEditorGuardState>();
  final _noticeAnchor = GlobalKey();
  final _description = TextEditingController();
  final _soul = TextEditingController();
  late final ProfileIdentityEditSession _session;
  bool _syncingText = false;
  bool _closeResult = false;
  String? _visibleError;
  ProfileIdentityEditState get _state => _session.state;

  @override
  void initState() {
    super.initState();
    _session = widget.createSession();
    _syncText();
    _description.addListener(_descriptionEdited);
    _soul.addListener(_soulEdited);
    _session.addListener(_changed);
  }

  @override
  void dispose() {
    _session.removeListener(_changed);
    _session.dispose();
    _description.dispose();
    _soul.dispose();
    super.dispose();
  }

  void _descriptionEdited() {
    if (!_syncingText) {
      _session.edit(ProfileIdentityField.description, _description.text);
    }
  }

  void _soulEdited() {
    if (!_syncingText) {
      _session.edit(ProfileIdentityField.soul, _soul.text);
    }
  }

  void _syncText() {
    _syncingText = true;
    try {
      if (_description.text != _state.description.text) {
        _description.text = _state.description.text;
      }
      if (_soul.text != _state.soul.text) _soul.text = _state.soul.text;
    } finally {
      _syncingText = false;
    }
  }

  void _changed() {
    if (!mounted) return;
    _syncText();
    setState(() {});
    if (_state.error != null && _state.error != _visibleError) {
      revealAdminNotice(context, _noticeAnchor);
    }
    _visibleError = _state.error;
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final outcome = await _session.save();
    if (mounted && outcome == ProfileIdentitySaveOutcome.confirmed) {
      await _guardKey.currentState?.requestClose();
    }
  }

  Future<bool> _confirmLeave() async {
    var decision = _session.requestClose();
    if (decision.needsDiscardConfirmation) {
      final discard = await adminConfirm(
        context,
        'Discard unsaved changes?',
        'Edits that were not saved will be lost.',
        action: 'Discard edits',
        actionIcon: Icons.delete_outline,
        destructive: true,
      );
      if (!discard || !mounted) return false;
      decision = _session.requestClose(discard: true);
    }
    if (!decision.canClose) return false;
    _closeResult = decision.result;
    return true;
  }

  Future<void> _close() async {
    await _guardKey.currentState?.requestClose();
  }

  Widget _comparison(
    ProfileIdentityField field,
    ProfileIdentityFieldState value,
  ) {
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
                'Current server value: ${value.serverText ?? ''}',
                style: tokens.typography.body.copyWith(
                  fontSize: 13,
                  height: 1.35,
                  color: tokens.onSurface,
                ),
              ),
              const SizedBox(height: WingSpacing.sm),
              Wrap(
                spacing: WingSpacing.sm,
                runSpacing: WingSpacing.xs,
                children: [
                  StudioButtonPress(
                    child: OutlinedButton(
                      onPressed: _state.saving
                          ? null
                          : () => _session.resolve(field, useServer: false),
                      child: const Text('Keep my value'),
                    ),
                  ),
                  StudioButtonPress(
                    child: TextButton(
                      onPressed: _state.saving
                          ? null
                          : () => _session.resolve(field, useServer: true),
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

  @override
  Widget build(BuildContext context) => DirtyEditorGuard(
    key: _guardKey,
    dirty: _state.dirtyCount > 0,
    busy: _state.saving,
    canPopWhenClean: false,
    onLeave: _confirmLeave,
    popResult: () => _closeResult,
    child: AdminPage(
      title: 'Identity',
      scope: _state.scopeLabel,
      bottomNavigationBar: !_state.hasObservation
          ? null
          : AdminEditorActions(
              dirtyCount: _state.dirtyCount,
              saving: _state.saving,
              onClose: _close,
              onSave: _state.canSave ? _save : null,
            ),
      child: StudioPageLoading(
        active: _state.loading,
        label: 'Loading profile identity',
        child: _state.loading && !_state.hasObservation
            ? const SizedBox.shrink()
            : !_state.hasObservation
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: AdminNotice.error(
                  _state.error!,
                  retry: _session.load,
                ),
              )
            : SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.all(WingSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AdminScopeNote(
                      'Stored for this profile on ${_state.connectionLabel}. Description identifies this profile; SOUL guides how the agent works.',
                    ),
                    const SizedBox(height: WingSpacing.md),
                    Column(
                      key: _noticeAnchor,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_state.notice != null) AdminNotice(_state.notice!),
                        if (_state.error != null)
                          AdminNotice.error(
                            _state.error!,
                            retry: _state.loading ? null : _session.load,
                          ),
                      ],
                    ),
                    AdminGroup(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(WingSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              viewportSelection(
                                TextField(
                                  key: const ValueKey(
                                    'profile-description-field',
                                  ),
                                  controller: _description,
                                  enabled: _state.description.enabled,
                                  minLines: 2,
                                  maxLines: 6,
                                  decoration: InputDecoration(
                                    labelText: 'Description',
                                    hintText: 'What this profile is for',
                                    alignLabelWithHint: true,
                                    errorText: _state.description.issue,
                                    errorMaxLines: 4,
                                  ),
                                  selectionWidthStyle: .tight,
                                ),
                              ),
                              if (_state.description.conflicted)
                                _comparison(
                                  ProfileIdentityField.description,
                                  _state.description,
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(WingSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              viewportSelection(
                                TextField(
                                  key: const ValueKey('profile-soul-field'),
                                  controller: _soul,
                                  enabled: _state.soul.enabled,
                                  minLines: 12,
                                  maxLines: null,
                                  decoration: InputDecoration(
                                    labelText: 'SOUL',
                                    hintText:
                                        'Instructions that shape this profile',
                                    alignLabelWithHint: true,
                                    errorText: _state.soul.issue,
                                    errorMaxLines: 4,
                                  ),
                                  selectionWidthStyle: .tight,
                                ),
                              ),
                              if (_state.soul.conflicted)
                                _comparison(
                                  ProfileIdentityField.soul,
                                  _state.soul,
                                ),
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
  );
}
