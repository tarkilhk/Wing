import 'dart:async';
import 'package:flutter/material.dart';
import '../models/hermes_profile.dart';
import '../models/wing_plugin.dart';
import '../screens/administration/admin_navigation.dart';
import '../screens/administration/admin_plugins_page.dart';
import '../services/profile_plugins_session.dart';
import '../theme/wing_theme.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

/// Displays the active profile's Wing Companion version and routes into
/// Hermes's unified Agent plugins screen (Custom filter if installed, or
/// Market prefiltered to Wing companion if not yet installed), preserving
/// [ServerConnectionScope] and live profile switching across stacked routes.
class WingPluginSettingsCard extends StatefulWidget {
  const WingPluginSettingsCard({
    super.key,
    required this.createPluginsSession,
    this.openCardsChat,
    this.onRunPluginCommand,
  });

  final ProfilePluginsSession Function()? createPluginsSession;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;
  final void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand;

  @override
  State<WingPluginSettingsCard> createState() => _WingPluginSettingsCardState();
}

class _WingPluginSettingsCardState extends State<WingPluginSettingsCard> {
  late final ProfilePluginsSession? _session =
      widget.createPluginsSession?.call();
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    unawaited(_session?.refresh());
  }

  Future<void> _open() async {
    final session = _session;
    final createSession = widget.createPluginsSession;
    if (!mounted || session == null || createSession == null || _opening) {
      return;
    }
    final state = session.state;
    final wing = state.rows.where((row) => row.isWingCompanion).firstOrNull;
    final knownInstalled = state.hasObservation && wing != null;
    final knownMissing = state.hasObservation && wing == null;
    final initialProfile = session.profileName;
    final root = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    final openCardsChat = widget.openCardsChat;
    final onRunPluginCommand = widget.onRunPluginCommand;
    _opening = true;
    try {
      await adminPushFollowingProfile<void>(
        context,
        initialProfile,
        (_, selectedProfile) {
          final isInitial = selectedProfile == initialProfile;
          return AdminPluginsPage(
            createSession: isInitial
                ? createSession
                : () => session.forProfileName(selectedProfile),
            initialMarketTab: isInitial && knownMissing,
            initialCustomFilter: !(isInitial && knownMissing),
            initialMarketQuery: isInitial && knownInstalled
                ? ''
                : 'Wing companion',
            autoOpenMarketIfWingMissing: isInitial
                ? !state.hasObservation
                : true,
            openCardsChat: openCardsChat == null
                ? null
                : (request) {
                    openCardsChat(request);
                    if (navigator.mounted) {
                      navigator.popUntil((route) => route == root);
                    }
                  },
            onRunPluginCommand: onRunPluginCommand == null
                ? null
                : (owner, prompt) {
                    onRunPluginCommand(owner, prompt);
                    if (navigator.mounted) {
                      navigator.popUntil((route) => route == root);
                    }
                  },
          );
        },
      );
      if (mounted) {
        unawaited(session.refresh());
      }
    } finally {
      _opening = false;
    }
  }

  @override
  void dispose() {
    _session?.dispose();
    super.dispose();
  }

  String _summary(ProfilePluginsSession session) {
    final state = session.state;
    if (!state.hasObservation && state.busy) {
      return 'Checking Wing Companion…';
    }
    final wing = state.rows.where((row) => row.isWingCompanion).firstOrNull;
    if (wing == null) {
      return '${session.profileName} · Not installed';
    }
    final version = wing.version.isNotEmpty ? 'v${wing.version}' : 'Installed';
    final statusSuffix = wing.enabled ? '' : ' · Disabled';
    return '${session.profileName} · $version · ${wing.wingChannel.label}$statusSuffix';
  }

  Widget _card(BuildContext context) {
    final session = _session;
    final state = session?.state;
    final colors = Theme.of(context).colorScheme;
    final failedInitial =
        state != null &&
        !state.hasObservation &&
        !state.busy &&
        state.error != null;

    return Card(
      child: StudioButtonPress(
        child: InkWell(
          key: const ValueKey('wing-plugin-settings-card'),
          onTap: session == null ? null : () => unawaited(_open()),
          borderRadius: WingRadius.control,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const StudioWingMark(),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Wing Companion',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (session != null) const Icon(Icons.chevron_right),
                  ],
                ),
                const SizedBox(height: 10),
                const Text('Extra features for Wing.'),
                const Divider(height: 28),
                if (failedInitial)
                  const StudioError(
                    'Plugin status unavailable',
                    detail: 'Tap to open Agent plugins and retry.',
                    icon: Icons.extension_outlined,
                  )
                else
                  Row(
                    children: [
                      Icon(
                        Icons.extension_outlined,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          session == null
                              ? 'Connect to Hermes to manage the plugin.'
                              : _summary(session),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _session == null
      ? _card(context)
      : ListenableBuilder(
          listenable: _session,
          builder: (context, _) => _card(context),
        );
}
