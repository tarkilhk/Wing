import '../rules/skills_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/administration_repository.dart';
const _otherAdapter = 'lib/core/services/profile_gateway.dart';
const _owner = 'lib/core/services/profile_skills_session.dart';
const _model = 'lib/core/models/profile_skills.dart';
const _part = 'lib/core/screens/administration/skills_part.dart';
const _page =
    'class AdminSkillLibraryPage {} class AdminSkillDetail {} class AdminSkillEditor {} class AdminSkillHubPage {} class AdminSkillPreview {}';

// The accepted capabilities fixtures retain the shared namespace robustness.
// These cases protect this actual completed boundary without another matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../../services/administration_repository.dart';\n$_page",
    _adapter: 'class ProfileAdministration {}',
  }, 1),
  SnapshotProofCase('second-adapter-barrel', {
    _view: "import '../../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'core/services/profile_gateway.dart';",
    _otherAdapter: 'class RawAdapter {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../../services/administration_repository.dart';\npart 'skills_part.dart';",
      _part: "part of 'admin_skills_page.dart'; $_page",
      _adapter: 'class ProfileAdministration {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../../services/profile_skills_session.dart'; import '../../models/profile_skills.dart'; $_page",
    _owner:
        "import 'administration_repository.dart'; import 'profile_gateway.dart'; class ProfileSkillsSession {}",
    _model:
        'class ProfileSkillsState { const ProfileSkillsState(this.text); final String text; }',
    _adapter: 'class ProfileAdministration {}',
    _otherAdapter: 'class RawAdapter {}',
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../../models/administration_repository.dart'; $_page class OtherView { void read() {} void loadHistory() {} }",
    'lib/core/models/administration_repository.dart':
        'class ProfileAdministration {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'skills_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/skills_view_dependencies.dart',
  tempPrefix: 'wing-skills-deps-',
  feature: 'skills',
  defaultFile: _view,
  cases: _cases,
);
