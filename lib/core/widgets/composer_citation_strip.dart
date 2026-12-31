import 'package:flutter/material.dart';

import '../models/composer_citation.dart';
import '../theme/wing_theme.dart';
import 'selection_viewport.dart';
import 'studio_form_actions.dart';

/// Compact T3-style strip of staged citation chips rendered inside
/// [ConversationComposer]. Tapping a chip opens its full quote and optional
/// note editor; its icon-only close button removes it immediately.
class ComposerCitationStrip extends StatelessWidget {
  const ComposerCitationStrip({
    super.key,
    required this.citations,
    this.onRemove,
    this.onUpdateNote,
  });

  final List<ComposerCitation> citations;
  final ValueChanged<String>? onRemove;
  final void Function(String id, String? note)? onUpdateNote;

  Future<void> _openEditor(
    BuildContext context,
    ComposerCitation citation,
  ) async {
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

  @override
  Widget build(BuildContext context) {
    if (citations.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('composer-citation-strip'),
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final citation in citations)
              _ComposerCitationChip(
                key: ValueKey(('composer-citation-chip', citation.id)),
                citation: citation,
                onTap: onUpdateNote != null || onRemove != null
                    ? () => _openEditor(context, citation)
                    : null,
                onRemove: onRemove == null
                    ? null
                    : () => onRemove!(citation.id),
              ),
          ],
        ),
      ),
    );
  }
}

class _ComposerCitationChip extends StatelessWidget {
  const _ComposerCitationChip({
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
    final bg = colors.surfaceContainerHighest.withValues(alpha: 0.55);
    final chipBody = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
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
                    borderRadius: WingRadius.control,
                    onTap: onTap,
                    child: Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                        8,
                        6,
                        onRemove == null ? 8 : 4,
                        6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.format_quote_outlined,
                            size: 16,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  citation.excerptPreview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurface,
                                  ),
                                ),
                                if (citation.notePreview case final note?)
                                  Text(
                                    note,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.onSurfaceVariant,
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
            ),
          ),
          if (onRemove != null)
            StudioButtonPress(
              child: IconButton(
                key: ValueKey(('composer-citation-remove', citation.id)),
                tooltip: 'Remove citation',
                onPressed: onRemove,
                style: IconButton.styleFrom(
                  minimumSize: const Size(40, 40),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  Icons.close,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
    return ClipRRect(
      borderRadius: WingRadius.control,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: WingRadius.control,
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: chipBody,
      ),
    );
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
