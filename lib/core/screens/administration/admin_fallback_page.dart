import 'dart:async';
import 'package:flutter/material.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../../models/fallback_model.dart';
import '../../models/model_choice.dart';
import '../../services/administration_repository.dart';
import '../../services/profile_fallback_edit_session.dart';
import '../../widgets/admin_model_picker.dart';
import 'admin_widgets.dart';

class AdminFallbackPage extends StatefulWidget {
  final ProfileAdministration profile;
  const AdminFallbackPage({super.key, required this.profile});
  @override
  State<AdminFallbackPage> createState() => _AdminFallbackPageState();
}

class _AdminFallbackPageState extends State<AdminFallbackPage> {
  late final ProfileFallbackEditSession _edit;
  List<FallbackModel>? get _rows => _edit.rows;
  List<FallbackModel>? get _pendingRows => _edit.pending;
  bool get _busy => _edit.busy;
  bool get _conflict => _edit.conflict;
  String? get _error => _edit.error;

  @override
  void initState() {
    super.initState();
    _edit = ProfileFallbackEditSession(widget.profile)..addListener(_changed);
    unawaited(_edit.load());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _edit.removeListener(_changed);
    _edit.dispose();
    super.dispose();
  }

  String _summary(List<FallbackModel> rows) => rows.isEmpty
      ? 'None'
      : rows.map((row) => '${row.provider} / ${row.model}').join('\n');

  Future<void> _reviewPending() async {
    final review = await _edit.reviewPending();
    if (!mounted || review == null) return;
    final accepted = await adminConfirm(
      context,
      'Review fallback changes',
      'Current list:\n${_summary(review.current)}\n\n'
          'Your pending list:\n${_summary(review.pending)}',
      action: 'Apply pending list',

      actionIcon: Icons.check,
      destructive: false,
    );
    if (!mounted || !accepted) return;
    await _edit.applyReviewed(review);
  }

  Future<void> _pickFallback({int? index}) async {
    final draft = await _edit.prepareSelection(index: index);
    if (!mounted || draft == null) return;
    final row = draft.current;
    final selected = await chooseAdminModel(
      context,
      draft.choices,
      scopeLabel: 'Fallback model for ${widget.profile.name}',
      onRefresh: () => _edit.catalog(refresh: true),
      initialSelection: row == null
          ? null
          : ModelSelection.model(
              ModelChoice(provider: row.provider, model: row.model),
            ),
      actionLabel: index == null ? 'Add fallback' : 'Save fallback',
    );
    final choice = selected?.choice;
    if (choice == null || !mounted) return;
    await _edit.select(choice, draft: draft);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return AdminPage(
      title: 'Fallback models',
      scope: widget.profile.label,
      child: StudioPageLoading(
        active: _busy,
        label: 'Updating fallback models',
        child: StudioRefresh(
          available: false,
          enabled: !_busy,
          label: 'Refreshing fallback models',
          onRefresh: _edit.load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(WingSpacing.lg),
          children: [
            const AdminScopeNote(
              'Hermes tries these models in order. Changes are saved individually.',
            ),
            if (_error != null) ...[
              const SizedBox(height: WingSpacing.sm),
              AdminNotice.error(_error!, retry: _busy ? null : _edit.load),
            ],
            if (_pendingRows != null) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioErrorFrame(
                severity: StudioErrorSeverity.noResult,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WingSpacing.md,
                    vertical: WingSpacing.xs,
                  ),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: StudioButtonPress(
                      child: TextButton(
                        onPressed: _busy
                            ? null
                            : _conflict
                            ? _reviewPending
                            : _edit.retry,
                        child: Text(
                          _conflict
                              ? 'Review pending fallback change'
                              : 'Retry pending fallback change',
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (_rows != null) ...[
              const SizedBox(height: WingSpacing.md),
              if (_rows!.isEmpty)
                AdminStatusCard(
                  icon: Icons.alt_route,
                  iconColor: tokens.muted,
                  title: 'No fallback models configured.',
                  detail:
                      'Add an ordered backup model to use when the primary route is unavailable.',
                )
              else
                AdminGroup(
                  children: [
                    for (final entry in _rows!.indexed)
                      StudioButtonPress(
                        child: ListTile(
                          contentPadding: const EdgeInsets.only(
                            left: WingSpacing.md,
                            right: WingSpacing.xs,
                          ),
                          minTileHeight: 56,
                          minVerticalPadding: WingSpacing.sm,
                          leading: DecoratedBox(
                            decoration: BoxDecoration(
                              color: tokens.surface,
                              borderRadius: WingRadius.control,
                              border: Border.all(color: tokens.border),
                            ),
                            child: SizedBox.square(
                              dimension: 28,
                              child: Center(
                                child: Text(
                                  '${entry.$1 + 1}',
                                  style: tokens.typography.label.copyWith(
                                    color: tokens.muted,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          title: Text(
                            entry.$2.model,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            entry.$2.provider,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          onTap: _busy
                              ? null
                              : () => _pickFallback(index: entry.$1),
                          trailing: StudioButtonPress(
                            child: PopupMenuButton<String>(
                              tooltip: 'Manage fallback ${entry.$1 + 1}',
                              enabled: !_busy,
                              itemBuilder: (_) => [
                                if (entry.$1 > 0)
                                  const StudioPopupMenuItem(
                                    value: 'up',
                                    child: Text('Move up'),
                                  ),
                                if (entry.$1 < _rows!.length - 1)
                                  const StudioPopupMenuItem(
                                    value: 'down',
                                    child: Text('Move down'),
                                  ),
                                const StudioPopupMenuItem(
                                  value: 'remove',
                                  child: Text('Remove'),
                                ),
                              ],
                              onSelected: (action) {
                                if (action == 'remove') {
                                  unawaited(_edit.remove(entry.$1));
                                } else {
                                  unawaited(
                                    _edit.move(entry.$1, up: action == 'up'),
                                  );
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: WingSpacing.md),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: StudioButtonPress(
                  child: IconButton.filled(
                    tooltip: 'Add fallback',
                    onPressed: _busy ? null : () => _pickFallback(),
                    icon: const Icon(Icons.add),
                  ),
                ),
              ),
            ],
          ],
        ),
        ),
      ),
    );
  }
}
