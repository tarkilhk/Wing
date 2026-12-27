import '../rules/tool_setup_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _gateway = 'lib/core/services/profile_gateway.dart';
const _repository = 'lib/core/services/administration_repository.dart';
const _owner = 'lib/core/services/profile_tool_setup_session.dart';
const _model = 'lib/core/models/profile_tool_setup.dart';
const _part = 'lib/core/screens/administration/tool_setup_part.dart';
const _page = 'class AdminToolSetupPage {} class AdminToolModelsPage {}';

// Shared namespace robustness remains covered by the unchanged capabilities
// fixtures. These are the tool boundary's relevant cases, not a syntax matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../../services/administration_repository.dart';\n$_page",
    _repository: 'class ProfileAdministration {}',
  }, 1),
  SnapshotProofCase('package-prefixed-normalized-gateway', {
    _view:
        "import 'package:wing/core/models/../services/profile_gateway.dart' as raw hide ProfileGateway; $_page",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('conditional-export-barrel', {
    _view: "import '../../../barrel.dart'; $_page",
    'lib/barrel.dart':
        "export 'safe.dart' if (dart.library.io) 'core/services/administration_repository.dart';",
    'lib/safe.dart': 'class Safe {}',
    _repository: 'class ProfileAdministration {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../../services/administration_repository.dart';\npart 'tool_setup_part.dart';",
      _part: "part of 'admin_tool_setup_page.dart'; $_page",
      _repository: 'class ProfileAdministration {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../../services/profile_tool_setup_session.dart'; import '../../models/profile_tool_setup.dart'; $_page",
    _owner:
        "import 'profile_gateway.dart'; import 'administration_repository.dart'; class ProfileToolSetupSession {}",
    _model:
        'class ToolSetupReadiness { const ToolSetupReadiness(this.configured); final bool configured; }',
    _gateway: 'class ProfileGateway {}',
    _repository: 'class ProfileAdministration {}',
  }, 0),
  SnapshotProofCase('homonymous-model-library-and-members', {
    _view:
        "import '../../models/profile_gateway.dart'; class AdminToolSetupPage { void read() {} } class AdminToolModelsPage { void put() {} }",
    'lib/core/models/profile_gateway.dart': 'class ProfileGateway {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'tool_setup_part.dart'; $_page"}, 2),
  SnapshotProofCase('missing-conditional-export-even-with-adapter', {
    _view: "import '../../../barrel.dart'; $_page",
    'lib/barrel.dart':
        "export 'core/services/administration_repository.dart' if (dart.library.io) 'missing.dart';",
    _repository: 'class ProfileAdministration {}',
  }, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/tool_setup_view_dependencies.dart',
  tempPrefix: 'wing-tool-setup-deps-',
  feature: 'tool-setup',
  defaultFile: _view,
  cases: _cases,
);
