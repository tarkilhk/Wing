import 'package:flutter/material.dart';

import '../models/app_preferences.dart';
import '../services/app_preferences.dart';
import '../theme/wing_theme.dart';
import 'compact_switch.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

/// Studio settings card for phone-local subscription quota & pace cues.
class QuotaDisplaySettingsCard extends StatelessWidget {
  const QuotaDisplaySettingsCard({super.key, required this.state});

  final AppPreferencesState state;

  @override
  Widget build(BuildContext context) {
    final cue = state.composerQuotaCue;
    final notch = state.quotaPaceNotch;
    final floor = state.quotaLowCreditFloorUsd;
    final dailyCap = state.quotaPostpaidDailyTargetUsd;

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: StudioLoadingRegion(
              available: !cue.busy,
              busy: cue.busy,
              label: 'Saving composer quota cue',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Provider usage & pace cues',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Show the active chat’s quota, credits, or pace above the message field.',
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in const [
                        (ComposerQuotaCueMode.off, 'Off'),
                        (
                          ComposerQuotaCueMode.nearOrFastPace,
                          'Near limit or fast pace',
                        ),
                        (ComposerQuotaCueMode.always, 'Always'),
                      ])
                        StudioButtonPress(
                          child: ChoiceChip(
                            key: ValueKey('quota-cue-${option.$1.name}'),
                            showCheckmark: false,
                            label: Text(option.$2),
                            selected: cue.selected == option.$1,
                            onSelected: cue.choose == null
                                ? null
                                : (_) => cue.choose!(option.$1),
                          ),
                        ),
                    ],
                  ),
                  if (cue.notice != null) StudioError(cue.notice!),
                  if (cue.error != null) StudioError(cue.error!),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          StudioLoadingRegion(
            available: !notch.busy,
            busy: notch.busy,
            label: 'Saving pace notch setting',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (notch.selected case final bool selected)
                  CompactSwitchListTile(
                    key: const ValueKey('quota-pace-notch-switch'),
                    title: const Text('Linear-time notch & pace'),
                    subtitle: const Text(
                      'Mark elapsed window time on quota bars and warn when burning faster than reset.',
                    ),
                    value: selected,
                    onChanged: notch.choose,
                  )
                else
                  ListTile(
                    title: const Text('Linear-time notch & pace'),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final option in const [
                            (true, 'On'),
                            (false, 'Off'),
                          ])
                            StudioButtonPress(
                              child: ChoiceChip(
                                showCheckmark: false,
                                selected: false,
                                label: Text(option.$2),
                                onSelected: notch.choose == null
                                    ? null
                                    : (_) => notch.choose!(option.$1),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (notch.notice != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: StudioError(notch.notice!),
                  ),
                if (notch.error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: StudioError(notch.error!),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(16),
            child: StudioLoadingRegion(
              available: !floor.busy,
              busy: floor.busy,
              label: 'Saving low-credit floor',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Low-credit alert floor',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Highlight prepaid balances (OpenRouter, Nous) below this amount.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final usd in quotaLowCreditFloorChoices)
                        StudioButtonPress(
                          child: ChoiceChip(
                            key: ValueKey('quota-credit-floor-$usd'),
                            showCheckmark: false,
                            label: Text('\$$usd'),
                            selected: floor.selected == usd,
                            onSelected: floor.choose == null
                                ? null
                                : (_) => floor.choose!(usd),
                          ),
                        ),
                    ],
                  ),
                  if (floor.notice != null) StudioError(floor.notice!),
                  if (floor.error != null) StudioError(floor.error!),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(16),
            child: StudioLoadingRegion(
              available: !dailyCap.busy,
              busy: dailyCap.busy,
              label: 'Saving postpaid daily target',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Postpaid daily soft target',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Optional local pace bar for pay-as-you-go API keys using estimated spend.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final usd in quotaPostpaidDailyTargetChoices)
                        StudioButtonPress(
                          child: ChoiceChip(
                            key: ValueKey('quota-daily-target-$usd'),
                            showCheckmark: false,
                            label: Text(usd == 0 ? 'Off' : '\$$usd/day'),
                            selected: dailyCap.selected == usd,
                            onSelected: dailyCap.choose == null
                                ? null
                                : (_) => dailyCap.choose!(usd),
                          ),
                        ),
                    ],
                  ),
                  if (dailyCap.notice != null) StudioError(dailyCap.notice!),
                  if (dailyCap.error != null) StudioError(dailyCap.error!),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
