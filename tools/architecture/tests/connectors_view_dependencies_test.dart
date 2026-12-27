import '../rules/connectors_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/administration_repository.dart';
const _otherAdapter = 'lib/core/services/profile_gateway.dart';
const _owner = 'lib/core/services/profile_connectors_session.dart';
const _model = 'lib/core/models/profile_connectors.dart';
const _part = 'lib/core/screens/administration/connectors_part.dart';
const _page = 'class AdminConnectorsPage {}';

// Accepted capabilities fixtures retain the shared namespace robustness.
// This is the completed boundary's relevant set, not another variants matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../../services/administration_repository.dart';\n$_page",
    _adapter: 'class ProfileAdministration {}',
  }, 1),
  SnapshotProofCase('second-adapter-barrel', {
    _view: "import '../../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'core/services/profile_gateway.dart';",
    _otherAdapter: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../../services/administration_repository.dart';\npart 'connectors_part.dart';",
      _part: "part of 'admin_connectors_page.dart'; $_page",
      _adapter: 'class ProfileAdministration {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../../services/profile_connectors_session.dart'; import '../../services/mcp_oauth.dart'; import '../../models/profile_connectors.dart'; $_page",
    _owner:
        "import 'administration_repository.dart'; import 'profile_gateway.dart'; class ProfileConnectorsSession {}",
    'lib/core/services/mcp_oauth.dart':
        "import 'administration_repository.dart'; class McpOAuthSession {}",
    _model:
        'class ProfileConnector { const ProfileConnector(this.name); final String name; }',
    _adapter: 'class ProfileAdministration {}',
    _otherAdapter: 'class ProfileGateway {}',
    'lib/core/screens/administration/admin_connector_routes.dart':
        "import '../../services/administration_repository.dart'; void compose(ProfileAdministration profile) {}",
    'lib/core/screens/administration/admin_plugins_page.dart':
        "import '../../services/administration_repository.dart'; class AdminPluginsPage {}",
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../../models/administration_repository.dart'; $_page class OtherView { void write() {} void reload() {} }",
    'lib/core/models/administration_repository.dart':
        'class ProfileAdministration {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'connectors_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/connectors_view_dependencies.dart',
  tempPrefix: 'wing-connectors-deps-',
  feature: 'connectors',
  defaultFile: _view,
  cases: _cases,
);
