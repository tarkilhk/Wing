import 'package:flutter/widgets.dart';
import '../../models/app_connections.dart';
import '../../models/profile_connectors.dart';
import '../../services/administration_repository.dart';
import '../../services/app_connections_session.dart';
import '../../services/messaging_platforms_session.dart';
import '../../services/operator_tools_session.dart';
import '../../services/profile_connectors_session.dart';
import '../../services/provider_credential_edit_session.dart';
import '../../services/provider_inventory_session.dart';
import '../../services/provider_recovery.dart';
import 'admin_app_connections_page.dart';
import 'admin_connectors_page.dart';
import 'admin_hosted_connector_accounts_page.dart';
import 'admin_mcp_setup_page.dart';
import 'admin_messaging_platform_page.dart';
import 'admin_navigation.dart';
import 'admin_provider_credentials.dart';
import 'provider_recovery_routes.dart';

/// Composition captures the server; explicit picker selections issue new owners.
Widget profileHostedAppsPage(
  ProfileAdministration profile, {
  List<String> suggested = const [],
  String? focusedSlug,
  ProviderAuthHealthStore? authHealthStore,
  ProviderAuthRefreshRpc? onRefreshAuth,
}) => AdminHostedConnectorAccountsPage(
  profile: profile,
  suggested: suggested,
  focusedSlug: focusedSlug,
  onOpenProfileSignIn: (context) => adminPushProfile(
    context,
    profile,
    (_, selected) => profileConnectionsPage(
      selected,
      initialFilter: AppConnectionsFilter.providers,
      authHealthStore: authHealthStore,
      onRefreshAuth: onRefreshAuth,
    ),
  ),
);

Widget profileConnectionsPage(
  ProfileAdministration profile, {
  AppConnectionsFilter initialFilter = AppConnectionsFilter.all,
  ValueChanged<String>? onOpenDraft,
  Future<void> Function(String guideKey, Future<void> Function() action)?
  wrapNavigation,
  ProviderAuthHealthStore? authHealthStore,
  ProviderAuthRefreshRpc? onRefreshAuth,
}) {
  Future<void> navigate(String guideKey, Future<void> Function() action) =>
      wrapNavigation != null ? wrapNavigation(guideKey, action) : action();

  return AdminAppConnectionsPage(
    key: ValueKey(profile.scope),
    onOpenDraft: onOpenDraft,
    authHealthStore: authHealthStore,
    onRefreshAuth: onRefreshAuth,
    createSession: () =>
        AppConnectionsSession(profile, initialFilter: initialFilter),
    createPairingSession: () => MessagingPairingSession(profile),
    createServiceKeysSession: () => ProviderInventorySession(
      profile,
      scope: ProviderInventoryScope.serviceKeys,
    ),
    createCredentialPoolSession: () => CredentialPoolSession(profile),
    createCredentialEditor: (key, isSet) =>
        ProviderCredentialEditSession(profile, key: key, isSet: isSet),
    onOpenProvider: (context, providerId) => navigate(
      'providers',
      () => adminPushProfile(
        context,
        profile,
        (_, selected) => providerRecoveryPage(
          profile: selected,
          providerId: providerId,
          authHealthStore: authHealthStore,
          onRefreshAuth: onRefreshAuth,
        ),
      ),
    ),
    onOpenServiceKey: (context, keyName) => navigate(
      'providers',
      () => adminPushProfile(
        context,
        profile,
        (_, selected) => AdminSecretPage(profile: selected, name: keyName),
      ),
    ),
    onOpenServiceKeyCatalog: (context) => navigate(
      'providers',
      () => adminPushProfile(
        context,
        profile,
        (_, selected) => AdminServiceKeyCatalog(profile: selected),
      ),
    ),
    onOpenHostedApp: (context, connectorSlug) => navigate(
      'access',
      () => adminPushProfile(
        context,
        profile,
        (_, selected) =>
            profileHostedAppsPage(selected, focusedSlug: connectorSlug),
      ),
    ),
    onOpenMcpServer: (context, serverName, pluginName) => navigate(
      'connectors',
      () => adminPushProfile(
        context,
        profile,
        (_, selected) =>
            profileConnectorIssuePage(selected, serverName, plugin: pluginName),
      ),
    ),
    onOpenMessagingPlatform: (context, platformId) => navigate(
      'messaging',
      () => adminPushProfile(
        context,
        profile,
        (_, selected) => AdminMessagingPlatformPage(
          createSession: () => MessagingPlatformsSession(selected),
          platformId: platformId,
        ),
      ),
    ),
    onOpenAllMcp: (context) => navigate(
      'connectors',
      () => adminPushProfile(
        context,
        profile,
        (_, selected) => profileConnectorsPage(selected),
      ),
    ),
  );
}

Widget profileConnectorsPage(ProfileAdministration profile) =>
    AdminConnectorsPage(
      createSession: () => ProfileConnectorsSession(profile),
      pushDetail: (context, initial, createRoute) async {
        await adminPushProfile<void>(
          context,
          profile.server.profile(initial),
          (_, selected) => AdminConnectorDetail(
            createRoute: () => createRoute(selected.name),
          ),
        );
      },
      pushSetup: (context, createSession) =>
          adminPushProfile<(String, ProfileConnector)>(
            context,
            profile,
            (_, selected) => AdminMcpSetupPage(
              createSession: () => createSession(selected.name),
            ),
          ),
    );

Widget profileConnectorIssuePage(
  ProfileAdministration profile,
  String name, {
  required String? plugin,
}) => AdminConnectorDetail(
  createRoute: () => ProfileConnectorsSession.openStandaloneDetail(
    profile,
    name,
    owner: (plugin: plugin),
  ),
);
