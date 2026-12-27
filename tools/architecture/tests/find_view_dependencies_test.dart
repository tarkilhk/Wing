import '../rules/find_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/profile_gateway.dart';
const _otherAdapter = 'lib/core/services/profile_workspace_controller.dart';
const _owner = 'lib/core/services/chat_reading_session.dart';
const _model = 'lib/core/models/chat_reading.dart';
const _part = 'lib/core/widgets/find_part.dart';
const _page = 'class ChatFindSheet {}';

// The accepted capabilities fixtures retain the shared namespace robustness.
// These cases protect this actual completed boundary without another matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../services/profile_gateway.dart';\n$_page",
    _adapter: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('second-adapter-barrel', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart':
        "export 'core/services/profile_workspace_controller.dart';",
    _otherAdapter: 'class RawAdapter {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../services/profile_gateway.dart';\npart 'find_part.dart';",
      _part: "part of 'chat_find_sheet.dart'; $_page",
      _adapter: 'class ProfileGateway {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../services/chat_reading_session.dart'; import '../models/chat_reading.dart'; $_page",
    _owner:
        "import 'profile_gateway.dart'; import 'profile_workspace_controller.dart'; class ChatReadingSession {}",
    _model:
        'class ChatReadingMatch { const ChatReadingMatch(this.text); final String text; }',
    _adapter: 'class ProfileGateway {}',
    _otherAdapter: 'class RawAdapter {}',
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../models/profile_gateway.dart'; $_page class OtherView { void read() {} void loadHistory() {} }",
    'lib/core/models/profile_gateway.dart': 'class ProfileGateway {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'find_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/find_view_dependencies.dart',
  tempPrefix: 'wing-find-deps-',
  feature: 'find',
  defaultFile: _view,
  cases: _cases,
);
