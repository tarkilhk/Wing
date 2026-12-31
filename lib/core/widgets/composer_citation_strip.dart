import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/composer_citation.dart';
import '../theme/wing_theme.dart';
import 'selection_viewport.dart';
import 'studio_form_actions.dart';

/// Compact T3-style inline citation pill rendered inside a composer `TextField`
/// via `WidgetSpan` at the exact cursor position where the user pressed Cite.
///
/// Tapping the pill opens [showComposerCitationNoteSheet] to inspect the full
/// quote or attach an optional note; the icon-only close button removes it.
class InlineComposerCitationChip extends StatelessWidget {
  const InlineComposerCitationChip({
    super.key,
    required this.citation,
    this.onTap,
    this.onRemove,
  });

  final ComposerCitation citation;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final maxWidth = math.max(
      112.0,
      math.min(220.0, MediaQuery.sizeOf(context).width - 128),
    );
    final bg = colors.surfaceContainerHighest.withValues(alpha: 0.72);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Material(
          key: ValueKey(('composer-citation-chip', citation.id)),
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: WingRadius.control,
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Semantics(
                  button: onTap != null,
                  label: citation.hasNote
                      ? 'Citation: ${citation.excerptPreview}. Note: ${citation.notePreview}'
                      : 'Citation: ${citation.excerptPreview}',
                  hint: onTap != null ? 'Inspect quote or edit note' : null,
                  child: ExcludeSemantics(
                    child: StudioButtonPress(
                      child: InkWell(
                        onTap: onTap,
                        child: Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(
                            6,
                            3,
                            onRemove == null ? 6 : 2,
                            3,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.format_quote_outlined,
                                size: 14,
                                color: colors.primary,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  citation.excerptPreview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurface,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                              if (citation.hasNote) ...[
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.notes_outlined,
                                  size: 13,
                                  color: colors.primary,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (onRemove != null)
                Tooltip(
                  message: 'Remove citation',
                  child: Semantics(
                    button: true,
                    label: 'Remove citation',
                    child: ExcludeSemantics(
                      child: StudioButtonPress(
                        child: InkWell(
                          key: ValueKey((
                            'composer-citation-remove',
                            citation.id,
                          )),
                          onTap: onRemove,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 4,
                            ),
                            child: Icon(
                              Icons.close,
                              size: 14,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the keyboard-aware Studio sheet to inspect [citation]'s full excerpt,
/// edit its optional note, or remove it from the composer.
Future<void> showComposerCitationNoteSheet(
  BuildContext context, {
  required ComposerCitation citation,
  ValueChanged<String>? onRemove,
  void Function(String id, String? note)? onUpdateNote,
}) async {
  final result = await showModalBottomSheet<_CitationEditResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CitationNoteSheet(
      citation: citation,
      canRemove: onRemove != null,
      canEditNote: onUpdateNote != null,
    ),
  );
  if (result == null) return;
  if (result.removed) {
    onRemove?.call(citation.id);
  } else if (result.saved) {
    onUpdateNote?.call(citation.id, result.note);
  }
}

final class _CitationEditResult {
  const _CitationEditResult.saved(this.note) : saved = true, removed = false;
  const _CitationEditResult.removed()
    : saved = false,
      removed = true,
      note = null;

  final bool saved;
  final bool removed;
  final String? note;
}

class _CitationNoteSheet extends StatefulWidget {
  const _CitationNoteSheet({
    required this.citation,
    required this.canRemove,
    required this.canEditNote,
  });

  final ComposerCitation citation;
  final bool canRemove;
  final bool canEditNote;

  @override
  State<_CitationNoteSheet> createState() => _CitationNoteSheetState();
}

class _CitationNoteSheetState extends State<_CitationNoteSheet> {
  late final _noteController = TextEditingController(
    text: widget.citation.note ?? '',
  );

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return StudioFormSheet(
      header: Text('Cited text', style: theme.textTheme.titleMedium),
      actions: StudioFormActions(
        cancelKey: const ValueKey('citation-note-cancel'),
        confirmKey: const ValueKey('citation-note-save'),
        confirmLabel: 'Save note',
        onCancel: () => Navigator.of(context).pop(),
        onConfirm: widget.canEditNote
            ? () => Navigator.of(
                context,
              ).pop(_CitationEditResult.saved(_noteController.text))
            : null,
        leadingActions: [
          if (widget.canRemove) ...[
            StudioButtonPress(
              child: IconButton(
                key: const ValueKey('citation-note-remove'),
                tooltip: 'Remove citation',
                onPressed: () => Navigator.of(
                  context,
                ).pop(const _CitationEditResult.removed()),
                icon: Icon(Icons.delete_outline, color: colors.error),
              ),
            ),
            const SizedBox(width: WingSpacing.sm),
          ],
        ],
      ),
      children: [
        ClipRRect(
          borderRadius: WingRadius.control,
          child: Container(
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
              border: BorderDirectional(
                start: BorderSide(color: colors.primary, width: 2.5),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                child: viewportSelection(
                  SelectableText(
                    widget.citation.text,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurface,
                      height: 1.4,
                    ),
                    selectionWidthStyle: .tight,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (widget.canEditNote) ...[
          const SizedBox(height: WingSpacing.md),
          viewportSelection(
            TextField(
              key: const ValueKey('citation-note-field'),
              controller: _noteController,
              minLines: 1,
              maxLines: 4,
              maxLength: ComposerCitation.maxNoteLength,
              selectionWidthStyle: .tight,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                hintText: 'Add a note for this quote',
                counterText: '',
              ),
            ),
          ),
        ],
      ],
    );
  }
}
