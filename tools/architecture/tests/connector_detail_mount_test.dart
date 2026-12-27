import '../rules/connector_detail_mount.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.library;

// One encountered initialization pattern, one repaired form and one input error.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view:
        'class _AdminConnectorDetailState { void initState() { super.initState(); _load(); } }',
  }, 1),
  SnapshotProofCase('post-frame', {
    _view:
        'class _AdminConnectorDetailState { void initState() { super.initState(); final route = _route; final session = route.session; WidgetsBinding.instance.addPostFrameCallback((_) { if (!mounted || !identical(route, _route) || !identical(session, _session)) return; _load(); }); } }',
  }, 0),
  SnapshotProofCase('missing-method', {_view: 'class _AdminConnectorDetailState {}'}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/connector_detail_mount.dart',
  tempPrefix: 'wing-connector-mount-',
  feature: 'connectors',
  defaultFile: _view,
  defaultSubject: rule.subject,
  cliRepresentatives: const {'original-direct', 'post-frame', 'missing-method'},
  cases: _cases,
);
