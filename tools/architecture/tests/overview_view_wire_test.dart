import '../rules/overview_view_wire.dart' as rule;
import 'proof_test_harness.dart';

/// Pure Dart guard fixtures, materialized outside production analyzer discovery.
/// Run: dart run tools/architecture/tests/overview_view_wire_test.dart
Future<void> main(List<String> arguments) => runJsonFixtureRuleProof(
  arguments: arguments,
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/overview_view_wire.dart',
  fixturePath: 'tools/architecture/fixtures/overview_view_wire.fixture.json',
  tempPrefix: 'wing-overview-wire-',
  feature: 'administration',
  cliCases: const {
    'direct',
    'owner-command',
    'dynamic-is-unverifiable',
    'bare-inherited-capability',
    'bare-unrelated-callback',
  },
);
