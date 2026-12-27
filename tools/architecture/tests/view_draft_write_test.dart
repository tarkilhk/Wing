import '../rules/view_draft_write.dart' as rule;
import 'proof_test_harness.dart';

/// Pure Dart guard fixtures, materialized outside production analyzer discovery.
/// Run: dart run tools/architecture/tests/view_draft_write_test.dart
Future<void> main(List<String> arguments) => runJsonFixtureRuleProof(
  arguments: arguments,
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/view_draft_write.dart',
  fixturePath: 'tools/architecture/fixtures/view_draft_write.fixture.json',
  tempPrefix: 'wing-draft-write-',
  feature: 'fixture',
  cliCases: const {'direct', 'controller-command', 'dynamic-is-unverifiable'},
  invalidSdkCase: 'controller-command',
);
