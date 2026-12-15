import 'package:flutter/material.dart';

import '../theme/wing_theme.dart';
import 'studio_error.dart';
import 'studio_form_actions.dart';

/// Keep the decision buttons visible while a long Hermes warning scrolls.
///
/// When [onConfirm] is provided, the dialog stays open with an active progress
/// indicator while the confirmation write runs, blocks Back/outside dismissal,
/// and surfaces any failure inline for retry or cancellation.
Future<bool> showChatModelConfirmation(
  BuildContext context, {
  required String message,
  Future<void> Function()? onConfirm,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  return await showDialog<bool>(
        context: context,
        builder: (context) =>
            _ModelConfirmationDialog(message: message, onConfirm: onConfirm),
      ) ??
      false;
}

class _ModelConfirmationDialog extends StatefulWidget {
  const _ModelConfirmationDialog({required this.message, this.onConfirm});

  final String message;
  final Future<void> Function()? onConfirm;

  @override
  State<_ModelConfirmationDialog> createState() =>
      _ModelConfirmationDialogState();
}

class _ModelConfirmationDialogState extends State<_ModelConfirmationDialog> {
  final _scroll = ScrollController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    final action = widget.onConfirm;
    if (action == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is StateError
            ? error.message.toString()
            : 'Could not switch the model. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: StudioDialog(
      scrollable: false,
      insetPadding: const EdgeInsets.all(WingSpacing.md),
      title: Text(
        'Confirm model change',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scroll,
                child: Padding(
                  padding: const EdgeInsets.only(right: WingSpacing.sm),
                  child: Text(widget.message),
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: WingSpacing.sm),
            StudioError(_error!),
          ],
        ],
      ),
      actions: [
        StudioFormActions(
          busy: _busy,
          progressLabel: 'Switching model',
          onCancel: _busy ? null : () => Navigator.pop(context, false),
          onConfirm: _busy ? null : _confirm,
          confirmLabel: 'Switch model',
        ),
      ],
    ),
  );
}
