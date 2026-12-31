import 'dart:convert';
import 'dart:typed_data';

import '../models/remote_agent.dart';
import 'administration_repository.dart';
import 'connection_manager.dart';
import 'profile_gateway.dart';

typedef RemoteAgentsBytesReader =
    Future<Uint8List?> Function(String endpoint, Map<String, String> query);

/// Testable HTTP transport seam for Wing Companion A2A endpoints
/// (`/api/plugins/wing/a2a/v1/*`).
abstract interface class RemoteAgentsTransport {
  Future<Map<String, dynamic>> getJson(
    String endpoint, {
    Map<String, String> query = const {},
  });

  Future<Map<String, dynamic>> putJson(
    String endpoint,
    Map<String, dynamic> body, {
    Map<String, String> query = const {},
  });

  Future<Map<String, dynamic>> postJson(
    String endpoint,
    Map<String, dynamic> body, {
    Map<String, String> query = const {},
  });

  Future<Map<String, dynamic>> deleteJson(
    String endpoint, {
    Map<String, String> query = const {},
  });

  Future<Uint8List?> getBytes(
    String endpoint, {
    Map<String, String> query = const {},
  });
}

/// Concrete [RemoteAgentsTransport] backed by Wing's existing [ProfileGateway]
/// or [AdministrationRepository] HTTP helpers.
class ProfileGatewayRemoteAgentsTransport implements RemoteAgentsTransport {
  ProfileGatewayRemoteAgentsTransport(
    ProfileGateway gateway, {
    RemoteAgentsBytesReader? readBytes,
    bool Function()? canDispatch,
  }) : _gateway = gateway,
       _server = null,
       // ignore: prefer_initializing_formals
       _readBytes = readBytes,
       _canDispatch = canDispatch ?? _alwaysTrue;

  ProfileGatewayRemoteAgentsTransport.forServer(
    AdministrationRepository server, {
    bool Function()? canDispatch,
  }) : _gateway = server.gateway('default'),
       _server = server,
       _readBytes = null,
       _canDispatch = canDispatch ?? _alwaysTrue;

  final ProfileGateway _gateway;
  final AdministrationRepository? _server;
  final RemoteAgentsBytesReader? _readBytes;
  final bool Function() _canDispatch;

  static bool _alwaysTrue() => true;
  static void _noop() {}

  String _endpointWithQuery(String endpoint, Map<String, String> query) {
    if (query.isEmpty) return endpoint;
    final uri = Uri.parse(endpoint);
    return uri
        .replace(queryParameters: {...uri.queryParameters, ...query})
        .toString();
  }

  @override
  Future<Map<String, dynamic>> getJson(
    String endpoint, {
    Map<String, String> query = const {},
  }) {
    if (_server case final server?) {
      return server.request('GET', endpoint, query, null);
    }
    return _gateway.read(endpoint, query);
  }

  @override
  Future<Map<String, dynamic>> putJson(
    String endpoint,
    Map<String, dynamic> body, {
    Map<String, String> query = const {},
  }) {
    if (_server case final server?) {
      return server.request('PUT', endpoint, query, body);
    }
    return _gateway.putOwned(
      _endpointWithQuery(endpoint, query),
      body,
      canDispatch: _canDispatch,
      onDispatched: _noop,
    );
  }

  @override
  Future<Map<String, dynamic>> postJson(
    String endpoint,
    Map<String, dynamic> body, {
    Map<String, String> query = const {},
  }) {
    if (_server case final server?) {
      return server.request('POST', endpoint, query, body);
    }
    return _gateway.postOwned(
      _endpointWithQuery(endpoint, query),
      body,
      canDispatch: _canDispatch,
      onDispatched: _noop,
    );
  }

  @override
  Future<Map<String, dynamic>> deleteJson(
    String endpoint, {
    Map<String, String> query = const {},
  }) {
    if (_server case final server?) {
      return server.request('DELETE', endpoint, query, null);
    }
    return _gateway.deleteJsonOwned(
      _endpointWithQuery(endpoint, query),
      const {},
      canDispatch: _canDispatch,
      onDispatched: _noop,
    );
  }

  @override
  Future<Uint8List?> getBytes(
    String endpoint, {
    Map<String, String> query = const {},
  }) async {
    if (_server case final server?) {
      final download = server.downloadBytes;
      if (download == null) return null;
      final result = await download(endpoint, query);
      return result.bytes;
    }
    final reader = _readBytes;
    if (reader == null) return null;
    return reader(endpoint, query);
  }
}

/// Wire repository for Wing Companion Remote Agents (`/api/plugins/wing/a2a/v1/*`).
class RemoteAgentsRepository {
  RemoteAgentsRepository({
    required this.transport,
    void Function()? retain,
    void Function()? release,
  }) : _retain = retain ?? _noop,
       _release = release ?? _noop;

  factory RemoteAgentsRepository.forGateway(
    ProfileGateway gateway, {
    RemoteAgentsBytesReader? readBytes,
    bool Function()? canDispatch,
  }) => RemoteAgentsRepository(
    transport: ProfileGatewayRemoteAgentsTransport(
      gateway,
      readBytes: readBytes,
      canDispatch: canDispatch,
    ),
  );

  factory RemoteAgentsRepository.forServer(
    AdministrationRepository server, {
    bool Function()? canDispatch,
  }) => RemoteAgentsRepository(
    transport: ProfileGatewayRemoteAgentsTransport.forServer(
      server,
      canDispatch: canDispatch,
    ),
    retain: server.retain,
    release: server.release,
  );

  static const String basePath = 'plugins/wing/a2a/v1';
  static const String configEndpoint = '$basePath/config';
  static const String testEndpoint = '$basePath/agents/test';
  static const String requestsEndpoint = '$basePath/requests';

  static String avatarEndpoint(String agent) =>
      '$basePath/agents/${Uri.encodeComponent(agent)}/avatar';

  static String renameEndpoint(String agent) =>
      '$basePath/agents/${Uri.encodeComponent(agent)}/rename';

  static String cancelRequestEndpoint(String requestId) =>
      '$requestsEndpoint/${Uri.encodeComponent(requestId)}/cancel';

  static String checkRequestEndpoint(String requestId) =>
      '$requestsEndpoint/${Uri.encodeComponent(requestId)}/check';

  static void _noop() {}

  final RemoteAgentsTransport transport;
  final void Function() _retain;
  final void Function() _release;

  void retain() => _retain();
  void release() => _release();

  /// Fetches host or profile-scoped Remote Agents config.
  /// Returns `null` cleanly on HTTP 404/405 when Wing Companion A2A is not
  /// installed; rethrows network, auth, and 5xx failures.
  Future<RemoteAgentsConfigSnapshot?> fetchConfig({String? profile}) async {
    final trimmedProfile = profile?.trim();
    try {
      final result = await transport.getJson(
        configEndpoint,
        query: {
          if (trimmedProfile != null && trimmedProfile.isNotEmpty)
            'profile': trimmedProfile,
        },
      );
      return RemoteAgentsConfigSnapshot.fromJson(result);
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 404 || error.statusCode == 405) {
        return null;
      }
      rethrow;
    }
  }

  /// Saves host-scoped Remote Agents configuration (always routed to `default`).
  Future<RemoteAgentsConfigSnapshot> saveConfig({
    required String revision,
    required String callbackBaseUrl,
    required List<Map<String, dynamic>> agents,
  }) async {
    final result = await transport.putJson(
      configEndpoint,
      {
        'revision': revision,
        'callback_base_url': callbackBaseUrl,
        'agents': agents,
      },
      query: const {'profile': 'default'},
    );
    return RemoteAgentsConfigSnapshot.fromJson(result);
  }

  /// Atomically renames a configured remote agent on `default` with CAS revision checking.
  Future<RemoteAgentsConfigSnapshot> renameAgent({
    required String agent,
    required String newName,
    required String revision,
  }) async {
    final result = await transport.postJson(
      renameEndpoint(agent),
      {'new_name': newName, 'revision': revision},
      query: const {'profile': 'default'},
    );
    return RemoteAgentsConfigSnapshot.fromJson(result);
  }

  /// Tests connectivity to a remote A2A agent and returns parsed Agent Card
  /// metadata when available.
  Future<({bool ok, String message, RemoteAgentCard? card})> testConnection({
    required String agent,
    required String url,
    String token = '',
  }) async {
    final result = await transport.postJson(
      testEndpoint,
      {'agent': agent, 'url': url, 'token': token},
      query: const {'profile': 'default'},
    );
    final ok = result['ok'];
    if (ok is! bool) {
      throw const FormatException('Invalid remote agent test response');
    }
    final message = result['message'] is String
        ? (result['message'] as String).trim()
        : '';
    final rawCard = result['card'];
    final card = rawCard is Map
        ? RemoteAgentCard.fromJson(Map<String, dynamic>.from(rawCard))
        : null;
    return (ok: ok, message: message, card: card);
  }

  /// Lists remote delegations from the host ledger.
  /// Always uses `origin_profile` (never reserved `profile`) for filtering.
  Future<List<RemoteDelegation>> fetchRequests({
    String? originProfile,
    String? sessionId,
    String? agent,
    bool activeOnly = false,
    int limit = 50,
  }) async {
    final query = <String, String>{
      if (originProfile != null && originProfile.trim().isNotEmpty)
        'origin_profile': originProfile.trim(),
      if (sessionId != null && sessionId.trim().isNotEmpty)
        'session_id': sessionId.trim(),
      if (agent != null && agent.trim().isNotEmpty) 'agent': agent.trim(),
      if (activeOnly) 'active_only': 'true',
      'limit': '$limit',
    };
    final result = await transport.getJson(requestsEndpoint, query: query);
    final rawRows = result['requests'];
    if (rawRows is! List) {
      throw const FormatException('Missing remote requests list');
    }
    final rows = <RemoteDelegation>[];
    for (final item in rawRows) {
      if (item is! Map) {
        throw const FormatException('Invalid remote request entry');
      }
      rows.add(RemoteDelegation.fromJson(Map<String, dynamic>.from(item)));
    }
    return List<RemoteDelegation>.unmodifiable(rows);
  }

  /// Cancels an active remote delegation via A2A CancelTask on the host broker.
  Future<void> cancelDelegation(String requestId, {String? profile}) async {
    final trimmedProfile = profile?.trim();
    await transport.postJson(
      cancelRequestEndpoint(requestId),
      const {},
      query: {
        if (trimmedProfile != null && trimmedProfile.isNotEmpty)
          'profile': trimmedProfile,
      },
    );
  }

  /// Runs one immediate on-demand A2A GetTask pull on the host broker.
  Future<Map<String, dynamic>> checkDelegation(
    String requestId, {
    String? profile,
    bool resumePolling = false,
  }) async {
    final trimmedProfile = profile?.trim();
    return transport.postJson(
      checkRequestEndpoint(requestId),
      {if (resumePolling) 'resume_polling': true},
      query: {
        if (trimmedProfile != null && trimmedProfile.isNotEmpty)
          'profile': trimmedProfile,
      },
    );
  }

  /// Fetches custom avatar bytes for [agent], returning `null` on HTTP 404/405.
  Future<Uint8List?> fetchAvatar(String agent) async {
    try {
      final bytes = await transport.getBytes(avatarEndpoint(agent));
      if (bytes == null || bytes.isEmpty) return null;
      return bytes;
    } on DashboardHttpException catch (error) {
      if (error.statusCode == 404 || error.statusCode == 405) {
        return null;
      }
      rethrow;
    }
  }

  /// Uploads a custom avatar for [agent] as a base64 JSON payload on `default`.
  Future<({String avatarHash, String revision})> uploadAvatar(
    String agent, {
    required String contentType,
    required Uint8List bytes,
    String? revision,
  }) async {
    final trimmedRevision = revision?.trim();
    final result = await transport.putJson(
      avatarEndpoint(agent),
      {
        'content_type': contentType,
        'data_base64': base64Encode(bytes),
        if (trimmedRevision != null && trimmedRevision.isNotEmpty)
          'revision': trimmedRevision,
      },
      query: const {'profile': 'default'},
    );
    final avatarHash = result['avatar_hash'];
    final nextRevision = result['revision'];
    if (avatarHash is! String ||
        avatarHash.trim().isEmpty ||
        nextRevision is! String ||
        nextRevision.trim().isEmpty) {
      throw const FormatException('Invalid avatar upload response');
    }
    return (avatarHash: avatarHash.trim(), revision: nextRevision.trim());
  }

  /// Deletes the custom avatar for [agent] on `default` and returns the new
  /// CAS config revision.
  Future<String> deleteAvatar(String agent, {String? revision}) async {
    final trimmedRevision = revision?.trim();
    final result = await transport.deleteJson(
      avatarEndpoint(agent),
      query: {
        'profile': 'default',
        if (trimmedRevision != null && trimmedRevision.isNotEmpty)
          'revision': trimmedRevision,
      },
    );
    final nextRevision = result['revision'];
    if (nextRevision is! String || nextRevision.trim().isEmpty) {
      throw const FormatException('Invalid avatar delete response');
    }
    return nextRevision.trim();
  }
}
