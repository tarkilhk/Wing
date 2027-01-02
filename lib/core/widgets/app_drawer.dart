import '../models/navigation_menu_preferences.dart';
import '../services/connection_access.dart';
import 'drawer_versions.dart';
import '../services/versions_controller.dart';
import '../services/server_connection_status.dart';
import 'package:flutter/material.dart';
import '../theme/wing_theme.dart';
import 'playful_portrait.dart';
import 'wing_wordmark.dart';

enum AppDestination {
  chats('Chats', Icons.chat_bubble_outline),
  activity('Recents', Icons.history),
  library('Library', Icons.collections_bookmark_outlined),
  routines('Routines', Icons.event_repeat_outlined),
  bots('Agents', Icons.smart_toy_outlined),
  groups('Groups', Icons.groups_outlined),
  connections('Fleet', Icons.dns_outlined),
  settings('App settings', Icons.tune_outlined),
  administration('Hermes administration', Icons.manage_accounts_outlined),
  health('Hermes health', Icons.health_and_safety_outlined),
  analytics('Usage', Icons.bar_chart_outlined);

  const AppDestination(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Navigation only. Selecting a destination never writes backend configuration.
class AppDrawer extends StatelessWidget {
  const AppDrawer({
    super.key,
    required this.selected,
    required this.onSelected,
    this.access,
    this.versionsControllerFactory,
    this.connectionStatus,
    this.hasConnection = true,
    this.badges = const {},
    this.menuConfig,
  });

  final AppDestination selected;
  final ValueChanged<AppDestination> onSelected;
  final ConnectionAccess? access;
  final VersionsControllerFactory? versionsControllerFactory;
  final ServerConnectionStatus? connectionStatus;
  final bool hasConnection;
  final Map<AppDestination, int> badges;
  final NavigationMenuConfig? menuConfig;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
    final config = menuConfig ?? NavigationMenuConfig.defaults();
    final visible = config.visibleOrdered(
      AppDestination.values,
      (d) => d.name,
    );
    final sections = <List<AppDestination>>[
      for (var section = 0; section <= 2; section++)
        [
          for (final destination in visible)
            if (NavigationMenuConfig.sectionOfId(destination.name) == section)
              destination,
        ],
    ].where((group) => group.isNotEmpty).toList(growable: false);
    return Drawer(
      backgroundColor: colors.surfaceContainerLow,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 20, 12, 4),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight - 24,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                        child: Row(
                          children: [
                            PlayfulPortrait(size: largeText ? 64 : 96),
                            const SizedBox(width: 20),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: WingWordmark(
                                  width: largeText ? 176 : 144,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      for (var i = 0; i < sections.length; i++) ...[
                        if (i > 0)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Divider(),
                          ),
                        for (final destination in sections[i])
                          _DrawerTile(
                            tileKey: ValueKey('nav-${destination.name}'),
                            destination: destination,
                            label: destination.label,
                            icon: destination.icon,
                            largeText: largeText,
                            selected: selected == destination,
                            badgeCount: badges[destination] ?? 0,
                            isAlert: destination == AppDestination.health,
                            enabled:
                                hasConnection ||
                                destination == AppDestination.connections ||
                                destination == AppDestination.settings,
                            onTap: () {
                              Navigator.of(context).pop();
                              onSelected(destination);
                            },
                          ),
                      ],
                    ],
                  ),
                  DrawerVersions(
                    access: access,
                    connectionStatus: connectionStatus,
                    controllerFactory: versionsControllerFactory,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DrawerTile extends StatelessWidget {
  const _DrawerTile({
    required this.tileKey,
    required this.destination,
    required this.label,
    required this.icon,
    required this.largeText,
    required this.onTap,
    this.selected = false,
    this.enabled = true,
    this.badgeCount = 0,
    this.isAlert = false,
  });

  final Key tileKey;
  final AppDestination destination;
  final String label;
  final IconData icon;
  final bool largeText, selected, enabled, isAlert;
  final int badgeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final badgeColor = isAlert ? tokens.danger : tokens.accent;
    final badgeText = badgeCount > 99 ? '99+' : '$badgeCount';
    final badge = badgeCount > 0
        ? ExcludeSemantics(
            child: Container(
              key: ValueKey('nav-badge-${destination.name}'),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
              ),
              child: Text(
                badgeText,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: badgeColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          )
        : null;
    final tile = StudioButtonPress(
      child: ListTile(
        key: tileKey,
        shape: RoundedRectangleBorder(borderRadius: WingRadius.control),
        selected: selected,
        selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
        leading: largeText ? null : Icon(icon),
        title: largeText
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Icon(icon), const SizedBox(height: 4), Text(label)],
              )
            : Text(label),
        trailing: badge,
        enabled: enabled,
        onTap: onTap,
      ),
    );
    if (badgeCount <= 0) return tile;
    return Semantics(
      label: '$label, $badgeCount ${isAlert ? 'alerts' : 'unread'}',
      child: tile,
    );
  }
}
