import 'dart:async';
import 'package:flutter/material.dart';
import '../services/wing_plugin_session.dart';
import '../models/wing_plugin.dart';
import '../theme/wing_theme.dart';
import 'studio_error.dart';
import 'studio_loading.dart';
import 'wing_plugin_page.dart';

/// Owns one captured backend across the settings card and the plugin manager route.
class WingPluginSettingsCard extends StatefulWidget {
  const WingPluginSettingsCard({
    super.key,
    required this.createSession,
    this.openCardsChat,
  });
  final ValueChanged<WingCardsChatRequest>? openCardsChat;
  final WingPluginSession Function()? createSession;
  @override
  State<WingPluginSettingsCard> createState() => _WingPluginSettingsCardState();
}

class _WingPluginSettingsCardState extends State<WingPluginSettingsCard> {
  late final WingPluginSession? _session = widget.createSession?.call();
  MaterialPageRoute<void>? _route;

  @override
  void initState() {
    super.initState();
    unawaited(_session?.refresh(explicit: false));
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
    if (!mounted || _session == null || _route != null) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => WingPluginPage(
        session: _session,
        askForCards: widget.openCardsChat == null
            ? null
            : (profile) => _openCardsChat((
                owner: _session.server.profile(profile.name).scope,
                prompt: WingCardsSetup.permissionRequest(profile.name),
              )),
        askForAllCards: widget.openCardsChat == null
            ? null
            : () {
                final request = _session.allCardsRequest;
                if (request != null) _openCardsChat(request);
              },
      ),
    );
    _route = route;
    try {
      await Navigator.of(context).push(route);
    } finally {
      if (identical(_route, route)) _route = null;
    }
  }

  @override
  void dispose() {
    _session?.dispose();
    // An underlying connection/settings replacement retires the borrowed page.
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

  Widget _card(BuildContext context) {
    final overview = _session?.overview;
    final colors = Theme.of(context).colorScheme;
    return StudioPageLoading(
      active: _session?.explicitBusy ?? false,
      label: _session?.progressLabel ?? 'Checking Wing plugin versions',
      child: Card(
        child: StudioButtonPress(
          child: InkWell(
            onTap: _session == null ? null : () => unawaited(_open()),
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
                      if (_session != null) const Icon(Icons.chevron_right),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('Extra features for Wing.'),
                  const Divider(height: 28),
                  if (overview != null && overview.needsAttention)
                    StudioError(
                      overview.summary,
                      detail: overview.detail,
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
                            overview?.summary ??
                                'Connect to Hermes to manage the plugin.',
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
