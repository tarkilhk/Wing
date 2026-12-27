import '../rules/outputs_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/profile_gateway.dart';
const _otherAdapter = 'lib/core/services/remote_file_saver.dart';
const _owner = 'lib/core/services/chat_outputs_session.dart';
const _model = 'lib/core/models/chat_output.dart';
const _part = 'lib/core/screens/output_part.dart';
const _page = 'class ChatOutputsScreen {}';

// The accepted capabilities fixtures retain the shared namespace robustness.
// These cases protect this actual completed boundary without another matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../services/profile_gateway.dart';\n$_page",
    _adapter: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('second-adapter-barrel', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'core/services/remote_file_saver.dart';",
    _otherAdapter: 'class RawAdapter {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../services/profile_gateway.dart';\npart 'output_part.dart';",
      _part: "part of 'chat_outputs_screen.dart'; $_page",
      _adapter: 'class ProfileGateway {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../services/chat_outputs_session.dart'; import '../models/chat_output.dart'; $_page",
    _owner:
        "import 'profile_gateway.dart'; import 'remote_file_saver.dart'; class ChatOutputsSession {}",
    _model:
        'class ChatOutput { const ChatOutput(this.text); final String text; }',
    _adapter: 'class ProfileGateway {}',
    _otherAdapter: 'class RawAdapter {}',
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../models/profile_gateway.dart'; $_page class OtherView { void read() {} void loadHistory() {} }",
    'lib/core/models/profile_gateway.dart': 'class ProfileGateway {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'output_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/outputs_view_dependencies.dart',
  tempPrefix: 'wing-outputs-deps-',
  feature: 'outputs',
  defaultFile: _view,
  cases: _cases,
);
