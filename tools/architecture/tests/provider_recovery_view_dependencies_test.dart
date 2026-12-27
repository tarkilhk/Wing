import '../rules/provider_recovery_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/administration_repository.dart';
const _otherAdapter = 'lib/core/services/profile_gateway.dart';
const _owner = 'lib/core/services/provider_recovery.dart';
const _model = 'lib/core/models/provider_recovery.dart';
const _part = 'lib/core/screens/administration/provider_recovery_part.dart';
const _page = 'class AdminProviderDetail {}';

// Accepted capabilities fixtures retain the shared namespace robustness.
// This is the completed boundary's relevant set, not another variants matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../../services/administration_repository.dart';\n$_page",
    _adapter: 'class AdministrationRepository {}',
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
          "import '../../services/administration_repository.dart';\npart 'provider_recovery_part.dart';",
      _part: "part of 'admin_provider_detail.dart'; $_page",
      _adapter: 'class AdministrationRepository {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../../services/provider_recovery.dart'; import '../../models/provider_recovery.dart'; $_page",
    _owner:
        "import 'administration_repository.dart'; import 'profile_gateway.dart'; class ProviderRecovery {}",
    _model:
        'class ProviderRecoveryState { const ProviderRecoveryState(this.lines); final List<String> lines; }',
    _adapter: 'class AdministrationRepository {}',
    _otherAdapter: 'class ProfileGateway {}',
    'lib/core/screens/administration/administration_content.dart':
        "import '../../services/administration_repository.dart'; void compose(AdministrationRepository server) {}",
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../../models/administration_repository.dart'; $_page class OtherView { void read() {} void search() {} }",
    'lib/core/models/administration_repository.dart':
        'class AdministrationRepository {}',
  }, 0),
  SnapshotProofCase('missing-part', {
    _view: "part 'provider_recovery_part.dart'; $_page",
  }, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/provider_recovery_view_dependencies.dart',
  tempPrefix: 'wing-provider-recovery-deps-',
  feature: 'provider-recovery',
  defaultFile: _view,
  cases: _cases,
);
