import 'wing_client_identity_fixture.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Consume connection-level negotiation before scenario-specific RPC handlers.
/// The capability transport tests separately enforce delivery and ordering on
/// every connection; application-RPC counts should exclude this exchange.
Stream<dynamic> gatewayApplicationRequests(WebSocket socket) => socket.where((
  raw,
) {
  final frame = jsonDecode(raw as String) as Map<String, dynamic>;
  if (frame['method'] != 'client.hello') return true;
  expect(frame['params']['capabilities'], {
    'server_requests': true,
    'control_refusal_generation': true,
    'client': testWingClientIdentity.wire,
  });
  expect(frame['id'], isA<int>());
  socket.add(
    jsonEncode({
      'jsonrpc': '2.0',
      'id': frame['id'],
      'result': {
        'capabilities_result': {'canonical_clarify_batch': true},
        'per_session_replay': [
          for (final entry in (frame['params']['watermarks'] as Map).entries)
            {
              'session_id': entry.key,
              'events': <Object>[],
              'latest_seq': entry.value,
              'replay_epoch': frame['params']['session_epochs'][entry.key],
              'truncated': false,
              'snapshot_required': false,
              'error': null,
            },
        ],
        'open_requests': <Object>[],
        'skin_etag': '',
      },
    }),
  );
  return false;
});
