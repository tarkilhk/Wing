import '../rules/project_actions_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/profile_workspace_controller.dart';
const _otherAdapter = 'lib/core/services/profile_gateway.dart';
const _owner = 'lib/core/services/chat_browser_data.dart';
const _model = 'lib/core/models/browser_actions.dart';
const _part = 'lib/core/screens/project_actions_part.dart';
const _page = 'class ProjectEditorDialog {}';

// Accepted capabilities fixtures retain the shared namespace robustness.
// This is the completed boundary's relevant set, not another variants matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../services/profile_workspace_controller.dart';\n$_page",
    _adapter: 'class ProfileWorkspaceController {}',
  }, 1),
  SnapshotProofCase('second-adapter-barrel', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'core/services/profile_gateway.dart';",
    _otherAdapter: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../services/profile_workspace_controller.dart';\npart 'project_actions_part.dart';",
      _part: "part of 'profile_project_actions.dart'; $_page",
      _adapter: 'class ProfileWorkspaceController {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../services/chat_browser_data.dart'; import '../models/browser_actions.dart'; $_page",
    _owner:
        "import 'profile_workspace_controller.dart'; import 'profile_gateway.dart'; class ChatBrowserData {}",
    _model:
        'class AdministrationLogSnapshot { const AdministrationLogSnapshot(this.lines); final List<String> lines; }',
    _adapter: 'class ProfileWorkspaceController {}',
    _otherAdapter: 'class ProfileGateway {}',
    'lib/core/screens/profile_workspace_screen.dart':
        "import '../services/profile_workspace_controller.dart'; void compose(ProfileWorkspaceController server) {}",
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../models/profile_workspace_controller.dart'; $_page class OtherView { void read() {} void search() {} }",
    'lib/core/models/profile_workspace_controller.dart':
        'class ProfileWorkspaceController {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'project_actions_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/project_actions_view_dependencies.dart',
  tempPrefix: 'wing-project_actions-deps-',
  feature: 'project_actions',
  defaultFile: _view,
  cases: _cases,
);
