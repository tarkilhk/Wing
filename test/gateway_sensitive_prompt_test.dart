import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/gateway_sensitive_prompt.dart';

void main() {
  group('GatewaySensitivePromptRequest', () {
    test('ignores a request without request_id', () {
      expect(
        GatewaySensitivePromptRequest.fromEventData(
          kind: GatewaySensitivePromptKind.secret,
          data: {'env_var': 'MISSING_ID'},
        ),
        isNull,
      );
    });

    for (final entry in <String, Object?>{
      'null': null,
      'empty': const {},
      'unknown method': {'id': 'id', 'method': 'unknown', 'params': {}},
      'non-object params': {
        'id': 'id',
        'method': 'sudo',
        'params': 'not-an-object',
      },
      'missing identity': {'method': 'sudo', 'params': {}},
      'non-string identity': {'id': 7, 'method': 'sudo', 'params': {}},
      'non-string prompt': {
        'id': 'id',
        'method': 'secret',
        'params': {'prompt': 7},
      },
      'supplied password': {
        'id': 'id',
        'method': 'sudo',
        'params': {'password': 'must-not-appear'},
      },
    }.entries) {
      test('rejects ${entry.key} pending-sensitive snapshot', () {
        expect(
          GatewaySensitivePromptRequest.fromServerRequest(entry.value),
          isNull,
        );
      });
    }
  });
}
