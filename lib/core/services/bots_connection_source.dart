import 'dart:async';

import 'bots_repository.dart';
import '../models/operational_error.dart';
import 'bots_session.dart';
import 'connection_manager.dart';
import 'profile_workspace_controller.dart';
import 'profile_workspace_registry.dart';

/// App composition: resolve secure saved authority through the existing registry,
/// sharing its OAuth owner and administration clients instead of creating logins.
BotsSession savedBotsSession(
  ConnectionManager manager,
  ProfileWorkspaceRegistry registry, {
  OperationalErrorReporter? onOperationalError,
}) {
  ProfileWorkspaceController? ownerFor(String connectionIdentity) => registry
      .controllers
      .where((owner) => owner.connectionIdentity == connectionIdentity)
      .firstOrNull;
  return BotsSession(
    onOperationalError: onOperationalError,
    onIdentityChanged: registry.observeMonitoringBotIdentity,
    (canUse) async {
      final connections = await manager.loadConnectionsWithSecrets();
      if (!canUse() || connections.isEmpty) return const [];
      final resolved = await Future.wait(
        connections.map((connection) async {
          if (!canUse()) return null;
          final controller = await registry.forConnection(connection);
          if (!canUse()) return null;
          // Activate group notifications once in the background without
          // re-sweeping all group rooms on every BotsSession.refresh().
          unawaited(
            controller.ensureGroupNotificationsActivated().catchError(
              (Object _, StackTrace _) {},
            ),
          );
          return BotsRepository.forServer(
            controller.healthSession().server,
            groupObservations: controller.groupObservations,
            isCurrent: () {
              try {
                manager.accessFor(controller.connection);
                return true;
              } catch (_) {
                return false;
              }
            },
          );
        }),
      );
      if (!canUse()) return const [];
      return [for (final source in resolved) ?source];
    },
    onGroupRead: (group, sequence) async {
      await ownerFor(
        group.scope.connectionIdentity,
      )?.acknowledgeGroupAnswer(group, sequence);
    },
    beforeGroupSend: (group, eventId) async {
      final owner = ownerFor(group.scope.connectionIdentity);
      if (owner == null) throw StateError('Group connection is unavailable');
      await owner.beginGroupSend(group, eventId);
    },
    afterGroupSend: (group, outcome) async {
      await ownerFor(group.scope.connectionIdentity)?.finishGroupSend(
        group,
        outcome.eventId,
        dispatched: outcome.dispatched,
        sequence: outcome.sequence,
      );
    },
  );
}
