import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/model_choice.dart';
import '../../theme/wing_theme.dart';
import '../../services/administration_repository.dart';
import '../../services/delegation_model_session.dart';
import '../../widgets/model_chooser.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';

class AdminDelegationModelPage extends StatefulWidget {
  const AdminDelegationModelPage({super.key, required this.profile});
  final ProfileAdministration profile;
  @override
  State<AdminDelegationModelPage> createState() =>
      _AdminDelegationModelPageState();
}

class _AdminDelegationModelPageState extends State<AdminDelegationModelPage> {
  late final _session = DelegationModelSession(widget.profile);
  bool _leaving = false;
  @override
  void initState() {
    super.initState();
    _session.load();
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_session.edit.saving) return;
    if (_session.edit.dirtyCount > 0 &&
        !await adminConfirm(
          context,
          'Discard subagent model changes?',
          'Your unsaved route will be discarded.',
          action: 'Discard',
          actionIcon: Icons.delete_outline,
          destructive: true,
        )) {
      return;
    }
    if (mounted) {
      setState(() => _leaving = true);
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final tokens = WingTokens.of(context);
      final state = _session.edit;
      final conflicted = state.fields.any((field) => field.conflicted);
      return PopScope(
        canPop: _leaving || (!state.saving && state.dirtyCount == 0),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close();
        },
        child: AdminPage(
          title: 'Subagent model',
          scope: widget.profile.label,
          bottomNavigationBar: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.raised,
              border: Border(top: BorderSide(color: tokens.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: WingSpacing.lg,
                  vertical: WingSpacing.sm,
                ),
                child: StudioFormActions(
                  onCancel: state.saving ? null : _close,
                  onConfirm: state.canSave ? _session.save : null,
                  confirmLabel: 'Save subagent model',
                  busy: state.saving,
                  progressLabel: 'Saving subagent model',
                ),
              ),
            ),
          ),
          child: StudioPageLoading(
            active: _session.loading,
            label: 'Loading subagent model',
            child: LayoutBuilder(
              builder: (context, constraints) {
                final screenCap = MediaQuery.sizeOf(context).height * 0.35;
                final urgentHeader = conflicted || _session.error != null;
                final maxStatusHeight = constraints.hasBoundedHeight
                    ? math.min(
                        screenCap,
                        urgentHeader
                            ? constraints.maxHeight * 0.35
                            : math.min(
                                constraints.maxHeight * 0.35,
                                math.max(0.0, constraints.maxHeight - 124.0),
                              ),
                      )
                    : screenCap;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxStatusHeight),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(
                          WingSpacing.lg,
                          WingSpacing.md,
                          WingSpacing.lg,
                          WingSpacing.sm,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (state.hasObservation)
                              AdminStatusCard(
                                icon: Icons.account_tree_outlined,
                                iconColor: _session.hasDirectEndpoint
                                    ? tokens.warning
                                    : tokens.accent,
                                title: _session.routeLabel,
                                detail: _session.hasDirectEndpoint
                                    ? 'A new route clears this direct endpoint, key and protocol when saved.'
                                    : null,
                                actions: [
                                  if (conflicted) ...[
                                    StudioButtonPress(
                                      child: TextButton(
                                        onPressed: () =>
                                            _session.resolve(useServer: true),
                                        child: const Text('Use current route'),
                                      ),
                                    ),
                                    StudioButtonPress(
                                      child: OutlinedButton(
                                        onPressed: () =>
                                            _session.resolve(useServer: false),
                                        child: const Text('Keep my choice'),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            if (_session.error != null) ...[
                              const SizedBox(height: WingSpacing.sm),
                              AdminNotice.error(
                                _session.error!,
                                retry: state.saving
                                    ? null
                                    : state.uncertain
                                    ? _session.reviewUncertain
                                    : _session.load,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (!state.hasObservation ||
                        _session.loading && _session.choices.isEmpty)
                      const Expanded(child: SizedBox.shrink())
                    else
                      Expanded(
                        child: IgnorePointer(
                          ignoring: !_session.canChoose,
                          child: ModelChooser(
                            enabled: _session.canChoose,
                            choices: _session.choices,
                            selected: _session.selection,
                            onSelected: _session.choose,
                            onRefresh: () => _session.catalog(refresh: true),
                            specialOptions: const [
                              ModelSpecialOption(
                                ModelSpecialChoice.automatic,
                                'Inherit parent model',
                                description:
                                    'Use the parent agent’s provider and model',
                              ),
                            ],
                            scopeLabel: 'Subagents · ${widget.profile.name}',
                            keyPrefix: 'delegation-model',
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      );
    },
  );
}
