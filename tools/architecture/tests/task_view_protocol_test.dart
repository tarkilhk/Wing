import '../rules/task_view_protocol.dart' as rule;
import 'proof_test_harness.dart';

/// Pure Dart guard fixtures, materialized outside production analyzer discovery.
/// Run: dart run tools/architecture/tests/task_view_protocol_test.dart
Future<void> main(List<String> arguments) => runJsonFixtureRuleProof(
  arguments: arguments,
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/task_view_protocol.dart',
  fixturePath: 'tools/architecture/fixtures/task_view_protocol.fixture.json',
  tempPrefix: 'wing-task-protocol-',
  feature: 'scheduled-tasks',
  cliCases: const {
    'direct',
    'owner-command',
    'dynamic-is-unverifiable',
    'bare-inherited-capability',
    'bare-unrelated-callback',
    'inherited-closure-alias',
    'proven-own-field',
  },
);
