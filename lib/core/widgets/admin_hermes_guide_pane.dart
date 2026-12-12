import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/admin_hermes_guide.dart';
import '../theme/wing_icons.dart';
import '../theme/wing_theme.dart';
import 'adaptive_inspector_pane.dart';
import 'selection_viewport.dart';

/// Docked right-hand **Hermes guide** pane for wide DeX (`>= 1200dp`)
/// Administration workspaces. Renders offline vanilla-Hermes v1.0.0 config
/// semantics, gotchas, and a copyable `config.yaml` reference synced to the
/// active Administration section or Behavior sub-section.
class AdminHermesGuidePane extends StatelessWidget {
  const AdminHermesGuidePane({
    super.key,
    required this.entry,
    required this.onClose,
    this.onAskHermes,
    this.width = 324,
  });

  final AdminHermesGuideEntry entry;
  final VoidCallback onClose;
  final VoidCallback? onAskHermes;
  final double width;

  Future<void> _copySnippet(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: entry.yamlSnippet));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied ${entry.title} YAML reference.'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    return AdaptiveInspectorPane(
      key: ValueKey('admin-hermes-guide-${entry.id}'),
      title: 'Hermes guide',
      width: width,
      semanticsLabel: 'Hermes guide for ${entry.title}',
      onClose: onClose,
      actions: [
        if (onAskHermes != null)
          StudioButtonPress(
            child: IconButton(
              key: const ValueKey('admin-guide-ask-hermes'),
              icon: const Icon(WingIcons.newChat, size: 18),
              tooltip: 'Ask Hermes about ${entry.title}',
              visualDensity: VisualDensity.compact,
              onPressed: onAskHermes,
            ),
          ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Text(
            entry.title,
            style: theme.textTheme.titleMedium?.copyWith(
              color: tokens.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          viewportSelection(
            SelectableText(
              entry.summary,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 13,
                height: 1.45,
                color: tokens.muted,
              ),
              selectionWidthStyle: .tight,
            ),
          ),
          const SizedBox(height: 16),
          AdaptiveInspectorSection(
            title: 'Config mapping',
            child: AdaptiveInspectorCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdaptiveInspectorKeyValue(
                    label: 'Key',
                    value: entry.configKey,
                    monospace: true,
                  ),
                  AdaptiveInspectorKeyValue(
                    label: 'Scope',
                    value: entry.fileScope,
                    showDivider: false,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          AdaptiveInspectorSection(
            title: 'Behavior & gotchas',
            child: AdaptiveInspectorCard(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < entry.gotchas.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6, right: 8),
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: tokens.accent,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            entry.gotchas[i],
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: tokens.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          AdaptiveInspectorSection(
            title: 'Hermes config.yaml reference',
            trailing: StudioButtonPress(
              child: IconButton(
                key: const ValueKey('admin-guide-copy-yaml'),
                icon: const Icon(Icons.content_copy_outlined, size: 16),
                tooltip: 'Copy YAML reference',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                onPressed: () => _copySnippet(context),
              ),
            ),
            child: AdaptiveInspectorCard(
              padding: const EdgeInsets.all(12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: viewportSelection(
                  SelectableText(
                    entry.yamlSnippet,
                    style: tokens.typography.mono.copyWith(
                      fontSize: 12,
                      height: 1.45,
                      color: tokens.onSurface,
                    ),
                    selectionWidthStyle: .tight,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
