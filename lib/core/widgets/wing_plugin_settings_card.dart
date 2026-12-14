import 'dart:async';
import 'package:flutter/material.dart';
import '../models/profile_plugins.dart';
import '../models/wing_plugin.dart';
import '../screens/administration/admin_plugin_detail_page.dart';
import '../screens/administration/admin_plugins_page.dart';
import '../services/profile_plugins_session.dart';
import '../theme/wing_theme.dart';
import 'studio_error.dart';
import 'studio_loading.dart';

/// Displays the active profile's Wing plugin version and routes straight into
/// Hermes's unified Agent plugins screen for Wing.
class WingPluginSettingsCard extends StatefulWidget {
  const WingPluginSettingsCard({
    super.key,
    required this.createPluginsSession,
    this.openCardsChat,
    this.onRunTerminalAction,
  });

  final ProfilePluginsSession Function()? createPluginsSession;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;
  final ValueChanged<PluginTerminalAction>? onRunTerminalAction;

  @override
  State<WingPluginSettingsCard> createState() => _WingPluginSettingsCardState();
}

class _WingPluginSettingsCardState extends State<WingPluginSettingsCard> {
  late final ProfilePluginsSession? _session =
      widget.createPluginsSession?.call();
  MaterialPageRoute<void>? _route;

  @override
  void initState() {
    super.initState();
    unawaited(_session?.refresh());
  }

  void _openCardsChat(WingCardsChatRequest request) {
    final open = widget.openCardsChat;
    if (open == null) return;
    final route = _route;
    if (route != null && route.isActive) {
      route.navigator?.removeRoute(route);
    }
    open(request);
  }

  Future<void> _open() async {
    final session = _session;
    final createSession = widget.createPluginsSession;
    if (!mounted || session == null || createSession == null || _route != null) {
      return;
    }
    final wing = session.state.rows
        .where((row) => row.isWingCompanion)
        .firstOrNull;
    final route = MaterialPageRoute<void>(
      builder: (_) => wing != null
          ? AdminPluginDetailPage(
              session: session,
              pluginKey: wing.key,
              openCardsChat: widget.openCardsChat == null
                  ? null
                  : _openCardsChat,
              onRunTerminalAction: widget.onRunTerminalAction,
            )
          : AdminPluginsPage(
              createSession: createSession,
              initialMarketTab: true,
              openCardsChat: widget.openCardsChat == null
                  ? null
                  : _openCardsChat,
              onRunTerminalAction: widget.onRunTerminalAction,
            ),
    );
    _route = route;
    try {
      await Navigator.of(context).push(route);
      if (mounted && wing == null) {
        unawaited(session.refresh());
      }
    } finally {
      if (identical(_route, route)) _route = null;
    }
  }

  @override
  void dispose() {
    _session?.dispose();
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navigator = route.navigator;
        if (route.isActive && navigator != null && navigator.mounted) {
          navigator.removeRoute(route);
        }
      });
    }
    super.dispose();
  }

  String _summary(ProfilePluginsSession session) {
    final state = session.state;
    if (!state.hasObservation && state.busy) {
      return 'Checking Wing plugin…';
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
        state != null && !state.hasObservation && !state.busy && state.error != null;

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
                        'Wing plugin',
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
