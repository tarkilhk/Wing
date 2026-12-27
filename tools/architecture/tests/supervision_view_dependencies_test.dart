import '../rules/supervision_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = 'lib/core/widgets/profile_subagent_panel.dart';
const _goal = 'lib/core/widgets/profile_goal_panel.dart';
const _work = 'lib/core/widgets/profile_background_work_panel.dart';
const _adapter = 'lib/core/services/profile_workspace_controller.dart';
const _owner = 'lib/core/services/profile_supervision_session.dart';
const _part = 'lib/core/widgets/supervision_part.dart';
const _page = 'class ProfileSubagentPanel {}';
const _goalPage = 'class ProfileGoalPanel {}';
const _workPage = 'class ProfileBackgroundWorkPanel {}';

// Shared helper namespace proofs are retained separately; these cases bind
// the exact completed panels and their real former raw dependency.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../services/profile_workspace_controller.dart';\n$_page",
    _adapter: 'class ProfileWorkspaceController {}',
  }, 1),
  SnapshotProofCase(
    'original-goal',
    {
      _goal:
          "import '../services/profile_workspace_controller.dart';\n$_goalPage",
      _adapter: 'class ProfileWorkspaceController {}',
    },
    1,
    file: _goal,
  ),
  SnapshotProofCase(
    'original-work',
    {
      _work:
          "import '../services/profile_workspace_controller.dart';\n$_workPage",
      _adapter: 'class ProfileWorkspaceController {}',
    },
    1,
    file: _work,
  ),
  SnapshotProofCase('raw-barrel', {
    _view:
        "import '../../barrel.dart' as raw show ProfileWorkspaceController;\n$_page",
    'lib/barrel.dart':
        "export 'core/services/profile_workspace_controller.dart';",
    _adapter: 'class ProfileWorkspaceController {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view: "part 'supervision_part.dart';",
      _part: "part of 'profile_subagent_panel.dart';\n$_page",
    },
    0,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view: "import '../services/profile_supervision_session.dart';\n$_page",
    _owner:
        "import 'profile_workspace_controller.dart'; class ProfileSupervisionSession {}",
    _adapter: 'class ProfileWorkspaceController {}',
  }, 0),
  SnapshotProofCase('homonymous-library', {
    _view: "import '../models/profile_workspace_controller.dart';\n$_page",
    'lib/core/models/profile_workspace_controller.dart':
        'class ProfileWorkspaceController {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'supervision_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/supervision_view_dependencies.dart',
  tempPrefix: 'wing-supervision-deps-',
  feature: 'supervision',
  defaultFile: _view,
  baseFiles: const {_view: _page, _goal: _goalPage, _work: _workPage},
  isViewRole: (path, fixture) =>
      rule.views.containsKey(path) || fixture.libraries.containsKey(path),
  cliRepresentativeExits: const {
    'original-direct': 1,
    'typed-owner': 0,
    'missing-part': 2,
  },
  cases: _cases,
);
