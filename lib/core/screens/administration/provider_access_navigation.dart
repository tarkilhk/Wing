import 'package:flutter/material.dart';

import '../../models/app_connections.dart';
import '../../services/administration_repository.dart';
import '../../services/server_connection_status.dart';
import '../../widgets/server_connection_label.dart';
import 'admin_connector_routes.dart';
import 'admin_defaults_page.dart';

/// Opens account access for the profile captured by the calling chat.
Future<void> openProfileProviderAccess(
  BuildContext context, {
  required ProfileAdministration profile,
  required ServerConnectionStatus connectionStatus,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ServerConnectionScope(
        status: connectionStatus,
        child: profileConnectionsPage(
          profile,
          initialFilter: AppConnectionsFilter.providers,
        ),
      ),
    ),
  );
}

/// Opens model defaults and routing for the profile captured by the calling chat.
Future<void> openProfileModelDefaults(
  BuildContext context, {
  required ProfileAdministration profile,
  required ServerConnectionStatus connectionStatus,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ServerConnectionScope(
        status: connectionStatus,
        child: AdminDefaultsPage(profile: profile),
      ),
    ),
  );
}
