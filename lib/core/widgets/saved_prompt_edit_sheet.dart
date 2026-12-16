import 'package:flutter/material.dart';

import '../theme/wing_theme.dart';
import 'selection_viewport.dart';
import 'studio_error.dart';
import 'studio_form_actions.dart';

typedef SavedPromptEditSubmit =
    Future<bool> Function(String text, {required int expectedLaterTurns});

/// Shared revision-impact description for replacing a saved or active prompt.
String savedPromptRevisionImpact(int laterTurns, {bool turnOngoing = false}) {
  if (turnOngoing) {
    return laterTurns == 0
        ? 'Stops the current reply, replaces this message, and runs it again.'
        : 'Stops the current reply, replaces this message, and removes '
              '$laterTurns later user ${laterTurns == 1 ? 'turn' : 'turns'} '
              'and their answers before running it again.';
  }
  return laterTurns == 0
      ? 'This answer is replaced and the prompt runs again.'
      : 'This removes $laterTurns later user '
            '${laterTurns == 1 ? 'turn' : 'turns'} and their answers, then runs '
            'this prompt again.';
}

/// Opens a compact, context-preserving bottom sheet for editing a saved prompt.
///
/// The sheet sizes to its fields above the keyboard so the upper conversation
/// remains visible for reference while editing.
Future<void> showSavedPromptEditSheet(
  BuildContext context, {
  required String initialText,
  required int Function() laterTurns,
  required bool Function() canEdit,
  required SavedPromptEditSubmit onSubmit,
  bool Function()? turnOngoing,
  String? Function()? errorMessage,
  Listenable? listenable,
  String confirmLabel = 'Replace message and resend',
  String progressLabel = 'Replacing message',
  bool destructive = true,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (sheetContext) => SavedPromptEditSheet(
    initialText: initialText,
    laterTurns: laterTurns,
    canEdit: canEdit,
    onSubmit: onSubmit,
    turnOngoing: turnOngoing,
    errorMessage: errorMessage,
    listenable: listenable,
    confirmLabel: confirmLabel,
    progressLabel: progressLabel,
    destructive: destructive,
  ),
);

/// Context-preserving saved prompt editor rendered inside a bottom sheet.
class SavedPromptEditSheet extends StatefulWidget {
  const SavedPromptEditSheet({
    super.key = const ValueKey('saved-message-edit-sheet'),
    required this.initialText,
    required this.laterTurns,
    required this.canEdit,
    required this.onSubmit,
    this.turnOngoing,
    this.errorMessage,
    this.listenable,
    this.confirmLabel = 'Replace message and resend',
    this.progressLabel = 'Replacing message',
    this.destructive = true,
  });

  final String initialText;
  final int Function() laterTurns;
  final bool Function() canEdit;
  final SavedPromptEditSubmit onSubmit;
  final bool Function()? turnOngoing;
  final String? Function()? errorMessage;
  final Listenable? listenable;
  final String confirmLabel;
  final String progressLabel;
  final bool destructive;

  @override
  State<SavedPromptEditSheet> createState() => _SavedPromptEditSheetState();
}

class _SavedPromptEditSheetState extends State<SavedPromptEditSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );
  late final String _originalText = widget.initialText.trim();
  bool _submitting = false;
  bool? _submittingOngoing;
  int? _submittingLaterTurns;
  String? _inlineError;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit(int laterTurns, {required bool ongoing}) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _submittingOngoing = ongoing;
      _submittingLaterTurns = laterTurns;
      _inlineError = null;
    });
    var accepted = false;
    try {
      accepted = await widget.onSubmit(
        _controller.text,
        expectedLaterTurns: laterTurns,
      );
    } catch (_) {}
    if (!mounted) return;
    if (accepted) {
      Navigator.pop(context);
      return;
    }
    final reported = widget.errorMessage?.call()?.trim();
    setState(() {
      _submitting = false;
      _submittingOngoing = null;
      _submittingLaterTurns = null;
      _inlineError = (reported != null && reported.isNotEmpty)
          ? reported
          : 'Hermes did not accept the edited message.';
    });
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final laterTurns = _submitting
        ? (_submittingLaterTurns ?? widget.laterTurns())
        : widget.laterTurns();
    final ongoing = _submitting
        ? (_submittingOngoing ?? widget.turnOngoing?.call() ?? false)
        : (widget.turnOngoing?.call() ?? false);
    final trimmed = _controller.text.trim();
    final canSubmit =
        !_submitting &&
        widget.canEdit() &&
        trimmed.isNotEmpty &&
        trimmed != _originalText;
    final impactText = ongoing
        ? savedPromptRevisionImpact(laterTurns, turnOngoing: true)
        : 'Resending replaces this message. '
              '${savedPromptRevisionImpact(laterTurns)}';
    return PopScope(
      canPop: !_submitting,
      child: StudioFormSheet(
        header: Semantics(
          header: true,
          child: Text('Edit message', style: theme.textTheme.titleMedium),
        ),
        actions: StudioFormActions(
          onCancel: _submitting ? null : () => Navigator.pop(context),
          onConfirm: canSubmit
              ? () => _submit(laterTurns, ongoing: ongoing)
              : null,
          confirmLabel: widget.confirmLabel,
          confirmIcon: Icons.check,
          destructive: widget.destructive,
          busy: _submitting,
          progressLabel: widget.progressLabel,
        ),
        children: [
          Text(
            impactText,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
          ),
          const SizedBox(height: WingSpacing.md),
          Semantics(
            label: 'Message text',
            child: viewportSelection(
              TextFormField(
                key: const ValueKey('saved-message-edit-input'),
                controller: _controller,
                enabled: !_submitting,
                autofocus: true,
                minLines: 3,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                style: theme.textTheme.bodyLarge,
                decoration: InputDecoration(fillColor: tokens.surface),
                onChanged: (_) => setState(() => _inlineError = null),
                selectionWidthStyle: .tight,
              ),
            ),
          ),
          if (_inlineError != null) ...[
            const SizedBox(height: WingSpacing.md),
            StudioError(
              _inlineError!,
              key: const ValueKey('edit-message-error'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.listenable == null
      ? _buildContent(context)
      : ListenableBuilder(
          listenable: widget.listenable!,
          builder: (context, _) => _buildContent(context),
        );
}
