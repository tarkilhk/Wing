import '../models/gateway_restart_status.dart';
import 'administration_repository.dart';

/// Shared reader for stock Hermes gateway-restart observation.
///
/// Queries `GET /api/actions/gateway-restart/status` and
/// `GET /api/hermes/update/active-work` independently so older servers or
/// partial read failures still yield the best available status.
Future<GatewayRestartObservation> observeGatewayRestart(
  AdministrationRepository server, {
  int? expectedPid,
  bool? gatewayDraining,
}) async {
  Future<Map<String, dynamic>?> safeRead(
    String endpoint, [
    Map<String, String> query = const {},
  ]) async {
    try {
      return await server.read(endpoint, query);
    } catch (_) {
      return null;
    }
  }

  final results = await Future.wait<Map<String, dynamic>?>([
    safeRead('actions/gateway-restart/status', const {'lines': '80'}),
    safeRead('hermes/update/active-work'),
  ]);

  return GatewayRestartObservation.fromResponses(
    expectedPid: expectedPid,
    actionStatus: results[0],
    activeWorkResponse: results[1],
    gatewayDraining: gatewayDraining,
  );
}
