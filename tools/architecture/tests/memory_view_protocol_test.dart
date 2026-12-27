import '../rules/memory_view_protocol.dart' as rule;
import 'proof_test_harness.dart';

/// Pure Dart guard fixtures, materialized outside production analyzer discovery.
/// Run: dart run tools/architecture/tests/memory_view_protocol_test.dart
Future<void> main(List<String> arguments) => runJsonFixtureRuleProof(
  arguments: arguments,
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/memory_view_protocol.dart',
  fixturePath: 'tools/architecture/fixtures/memory_view_protocol.fixture.json',
  tempPrefix: 'wing-memory-protocol-',
  feature: 'administration-memory',
  cliCases: const {'direct', 'owner-command', 'dynamic-is-unverifiable'},
);
