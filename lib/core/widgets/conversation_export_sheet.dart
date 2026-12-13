import 'dart:async';

import 'package:flutter/material.dart';

import '../models/conversation_export.dart';
import '../services/conversation_export_session.dart';
import '../theme/wing_theme.dart';
import 'compact_switch.dart';
import 'studio_error.dart';
import 'studio_form_actions.dart';
import 'studio_loading.dart';
import 'studio_selection_tile.dart';

/// Opens the Studio conversation export sheet backed by a fresh export session.
Future<ConversationExportOutcome?> showConversationExportSheet(
  BuildContext context, {
  required ConversationExportSession Function() createSession,
}) => showModalBottomSheet<ConversationExportOutcome>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => ConversationExportSheet(createSession: createSession),
);

/// Passive Studio sheet for exporting a saved conversation via save or share.
class ConversationExportSheet extends StatefulWidget {
  const ConversationExportSheet({super.key, required this.createSession});

  final ConversationExportSession Function() createSession;

  @override
  State<ConversationExportSheet> createState() =>
      _ConversationExportSheetState();
}

class _ConversationExportSheetState extends State<ConversationExportSheet> {
  late final ConversationExportSession _session = widget.createSession();
  bool _allowPop = false;

  @override
  void initState() {
    super.initState();
    unawaited(_session.start());
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final outcome = await _session.save();
    if (!mounted || outcome != ConversationExportOutcome.saved) return;
    _allowPop = true;
    Navigator.of(context).pop(outcome);
  }

  Future<void> _share() async {
    final outcome = await _session.share();
    if (!mounted || outcome != ConversationExportOutcome.shared) return;
    _allowPop = true;
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) => _buildSheet(context, _session.observation),
  );

  Widget _buildSheet(BuildContext context, ConversationExportObservation state) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final summaryStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.muted,
    );

    return StudioLoadingFrame(
      child: PopScope(
        canPop: !state.busy || _allowPop,
        child: StudioPageLoading(
          active: state.loading,
          label: 'Loading conversation history',
          child: StudioFormSheet(
            actions: _footer(context, state),
            children: [
              const StudioFormHeader(title: Text('Export chat')),
              const SizedBox(height: WingSpacing.xs),
              Text(
                state.chatTitle,
                key: const Key('conversation-export-title'),
                style: tokens.typography.section.copyWith(
                  fontSize: 15,
                  color: tokens.onSurface,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (state.ready && !state.retired) ...[
                const SizedBox(height: WingSpacing.xs),
                Text(
                  state.isEmpty
                      ? 'No saved messages to export.'
                      : _summaryLabel(state),
                  key: const Key('conversation-export-summary'),
                  style: summaryStyle,
                ),
                if (state.truncated) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Text(
                    'Only the most recent saved history pages are included.',
                    key: const Key('conversation-export-truncated'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.warning,
                    ),
                  ),
                ],
                if (state.exceedsByteLimit && state.actionError == null) ...[
                  const SizedBox(height: WingSpacing.sm),
                  const StudioError(
                    'This export exceeds the size limit. Try excluding tool summaries.',
                    key: Key('conversation-export-size-error'),
                  ),
                ],
              ],
              if (state.retired) ...[
                const SizedBox(height: WingSpacing.sm),
                state.refreshable
                    ? StudioRetryNotice(
                        key: const Key('conversation-export-refresh'),
                        message: 'This chat changed. Refresh to update.',
                        tooltip: 'Refresh export',
                        severity: StudioErrorSeverity.noResult,
                        onRetry: state.canRefresh ? _session.refresh : null,
                        busy: state.loading,
                      )
                    : const StudioError(
                        'This chat changed. Close Export and open it again.',
                        key: Key('conversation-export-retired-error'),
                      ),
              ] else if (state.loadError != null) ...[
                const SizedBox(height: WingSpacing.sm),
                state.canRetry
                    ? StudioRetryNotice(
                        key: const Key('conversation-export-retry'),
                        message: state.loadError!,
                        onRetry: _session.retry,
                        busy: state.loading,
                      )
                    : StudioError(
                        state.loadError!,
                        key: const Key('conversation-export-load-error'),
                      ),
              ],
              const SizedBox(height: WingSpacing.md),
              Text(
                'Format',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: tokens.muted,
                ),
              ),
              const SizedBox(height: WingSpacing.xs),
              RadioGroup<ConversationExportFormat>(
                groupValue: state.options.format,
                onChanged: (value) {
                  if (value != null && state.canChangeOptions) {
                    _session.setFormat(value);
                  }
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StudioRadioTile<ConversationExportFormat>(
                      key: const Key('conversation-export-format-markdown'),
                      value: ConversationExportFormat.markdown,
                      enabled: state.canChangeOptions,
                      title: Text(ConversationExportFormat.markdown.label),
                    ),
                    const SizedBox(height: WingSpacing.xs),
                    StudioRadioTile<ConversationExportFormat>(
                      key: const Key('conversation-export-format-plain-text'),
                      value: ConversationExportFormat.plainText,
                      enabled: state.canChangeOptions,
                      title: Text(ConversationExportFormat.plainText.label),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: WingSpacing.sm),
              CompactSwitchListTile(
                key: const Key('conversation-export-tools-toggle'),
                contentPadding: EdgeInsets.zero,
                value: state.options.includeToolSummaries,
                onChanged: state.canChangeOptions
                    ? _session.setIncludeToolSummaries
                    : null,
                title: const Text('Include compact tool summaries'),
                subtitle: const Text(
                  'Adds one-line tool labels without raw arguments or outputs.',
                ),
              ),
              const SizedBox(height: WingSpacing.sm),
              Text(
                'Excludes private/secret prompts, approval tokens, auth headers, credentials, and unsent drafts.',
                key: const Key('conversation-export-privacy-note'),
                style: summaryStyle,
              ),
              if (state.actionError != null) ...[
                const SizedBox(height: WingSpacing.sm),
                StudioError(
                  state.actionError!,
                  key: const Key('conversation-export-action-error'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _footer(BuildContext context, ConversationExportObservation state) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final saving = state.activeAction == ConversationExportAction.save;
    final sharing = state.activeAction == ConversationExportAction.share;
    final colors = Theme.of(context).colorScheme;

    return Align(
      alignment: AlignmentDirectional.centerEnd,
      heightFactor: 1,
      widthFactor: 1,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          StudioButtonPress(
            child: IconButton(
              key: const Key('conversation-export-cancel'),
              tooltip: 'Cancel',
              onPressed: state.busy
                  ? null
                  : () => Navigator.of(context).maybePop(),
              style: _buttonStyle(context, filled: false),
              icon: const Icon(Icons.close),
            ),
          ),
          const SizedBox(width: WingSpacing.sm),
          StudioButtonPress(
            child: IconButton.filledTonal(
              key: const Key('conversation-export-save'),
              tooltip: 'Save to device',
              onPressed: state.canExport ? _save : null,
              style: _buttonStyle(context, filled: false),
              icon: saving
                  ? SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        value: reducedMotion ? 0.75 : null,
                        strokeWidth: 2,
                        semanticsLabel: 'Saving conversation',
                      ),
                    )
                  : const Icon(Icons.download_outlined),
            ),
          ),
          const SizedBox(width: WingSpacing.sm),
          StudioButtonPress(
            child: IconButton.filled(
              key: const Key('conversation-export-share'),
              tooltip: 'Share conversation',
              onPressed: state.canExport ? _share : null,
              style: _buttonStyle(context, filled: true).copyWith(
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.disabled)
                      ? null
                      : colors.onPrimary,
                ),
              ),
              icon: sharing
                  ? SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        value: reducedMotion ? 0.75 : null,
                        strokeWidth: 2,
                        semanticsLabel: 'Sharing conversation',
                      ),
                    )
                  : const Icon(Icons.share_outlined),
            ),
          ),
        ],
      ),
    );
  }

  ButtonStyle _buttonStyle(BuildContext context, {required bool filled}) {
    final colors = Theme.of(context).colorScheme;
    return ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      fixedSize: const WidgetStatePropertyAll(Size(48, 48)),
      padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: WingRadius.control),
      ),
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(
                color: filled ? colors.onPrimary : colors.primary,
                width: 2,
              )
            : null,
      ),
    );
  }
}

String _summaryLabel(ConversationExportObservation state) {
  final parts = <String>[
    '${_formatCount(state.messageCount)} ${state.messageCount == 1 ? 'message' : 'messages'}',
    if (state.toolSummaryCount > 0)
      '${_formatCount(state.toolSummaryCount)} ${state.toolSummaryCount == 1 ? 'tool' : 'tools'}',
    _formatBytes(state.byteLength),
  ];
  return parts.join(' · ');
}

String _formatCount(int value) {
  final digits = value.toString();
  final firstGroup = digits.length % 3;
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (index - firstGroup) % 3 == 0) buffer.write(',');
    buffer.write(digits[index]);
  }
  return buffer.toString();
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    final kb = bytes / 1024;
    return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  }
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(1)} MB';
}
