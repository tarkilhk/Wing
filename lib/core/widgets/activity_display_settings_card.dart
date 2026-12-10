import 'package:flutter/material.dart';

import '../models/app_preferences.dart';
import '../services/app_preferences.dart';
import '../theme/wing_theme.dart';
import 'compact_switch.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

/// Studio settings card for phone-local Activity display preferences.
class ActivityDisplaySettingsCard extends StatelessWidget {
  const ActivityDisplaySettingsCard({super.key, required this.state});

  final AppPreferencesState state;

  @override
  Widget build(BuildContext context) {
    final detailStyle = state.activityDetailStyle;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: StudioLoadingRegion(
              available: !detailStyle.busy,
              busy: detailStyle.busy,
              label: 'Saving activity detail style',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Activity display',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Choose how much tool and reasoning detail appears in chat.',
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in const [
                        (ActivityDetailStyle.curated, 'Curated'),
                        (ActivityDetailStyle.technical, 'Technical'),
                        (ActivityDetailStyle.minimal, 'Minimal'),
                      ])
                        StudioButtonPress(
                          child: ChoiceChip(
                            key: ValueKey('activity-detail-${option.$1.name}'),
                            showCheckmark: false,
                            label: Text(option.$2),
                            selected: detailStyle.selected == option.$1,
                            onSelected: detailStyle.choose == null
                                ? null
                                : (_) => detailStyle.choose!(option.$1),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    switch (detailStyle.selected) {
                      ActivityDetailStyle.curated =>
                        'Readable tool titles with formatted details.',
                      ActivityDetailStyle.technical =>
                        'Raw tool names with expandable raw details.',
                      ActivityDetailStyle.minimal =>
                        'Compact summary header until expanded.',
                      null => 'Choose a detail style for activity rows.',
                    },
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (detailStyle.notice != null)
                    StudioError(detailStyle.notice!),
                  if (detailStyle.error != null)
                    StudioError(detailStyle.error!),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          _ActivityPreferenceSwitch(
            title: 'Inline file diffs',
            subtitle: 'Show multi-line file diffs inside tool cards.',
            control: state.activityInlineDiffs,
            loadingLabel: 'Saving inline file diffs',
          ),
          const Divider(height: 1),
          _ActivityPreferenceSwitch(
            title: 'Keep live thinking collapsed',
            subtitle:
                'Replace the live thought heading with a quiet label until expanded.',
            control: state.activityCollapseLiveThinking,
            loadingLabel: 'Saving live thinking setting',
          ),
          const Divider(height: 1),
          _ActivityPreferenceSwitch(
            title: 'Step timestamps',
            subtitle:
                'Show local start times beside activity durations when available.',
            control: state.activityStepTimestamps,
            loadingLabel: 'Saving step timestamps',
          ),
        ],
      ),
    );
  }
}

class _ActivityPreferenceSwitch extends StatelessWidget {
  const _ActivityPreferenceSwitch({
    required this.title,
    required this.subtitle,
    required this.control,
    required this.loadingLabel,
  });

  final String title;
  final String subtitle;
  final AppPreferenceControl<bool> control;
  final String loadingLabel;

  @override
  Widget build(BuildContext context) => StudioLoadingRegion(
    available: !control.busy,
    busy: control.busy,
    label: loadingLabel,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (control.selected case final bool selected)
          CompactSwitchListTile(
            title: Text(title),
            subtitle: Text(subtitle),
            value: selected,
            onChanged: control.choose,
          )
        else
          ListTile(
            title: Text(title),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in const [(true, 'On'), (false, 'Off')])
                    StudioButtonPress(
                      child: ChoiceChip(
                        showCheckmark: false,
                        selected: false,
                        label: Text(option.$2),
                        onSelected: control.choose == null
                            ? null
                            : (_) => control.choose!(option.$1),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (control.notice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: StudioError(control.notice!),
          ),
        if (control.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: StudioError(control.error!),
          ),
      ],
    ),
  );
}
