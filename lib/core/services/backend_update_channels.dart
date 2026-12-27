import '../models/backend_update.dart';
import 'profile_gateway.dart';

const backendUpdateSelectableChannels = {'stable', 'canary', 'main'};

/// Stock Hermes update check and channel-switch transport.
/// Reads `GET /api/hermes/update/check` and persists channel selection via
/// `POST /api/hermes/update/channel`.
class BackendUpdateChannels {
  BackendUpdateChannels(this.gateway);
  final ProfileGateway gateway;

  Future<(BackendUpdateCheck, BackendUpdateChannel?)> check() async {
    final result = BackendUpdateCheck.fromJson(
      await gateway.read('hermes/update/check', {'force': 'true'}),
    );
    return (result, BackendUpdateChannel.fromCheck(result));
  }

  Future<BackendUpdateCheck> selectChannel(
    String channel, {
    required bool Function() canDispatch,
  }) async {
    final normalized = channel.trim().toLowerCase();
    if (!backendUpdateSelectableChannels.contains(normalized)) {
      throw ArgumentError.value(channel);
    }
    final response = await gateway.postOwned(
      'hermes/update/channel',
      {'channel': normalized},
      canDispatch: canDispatch,
      onDispatched: () {},
    );
    return BackendUpdateCheck.fromJson(response);
  }
}
