import '../rules/usage_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/administration_repository.dart';
const _otherAdapter = 'lib/core/services/usage_analytics.dart';
const _owner = 'lib/core/services/usage_analytics_session.dart';
const _model = 'lib/core/models/usage_analytics.dart';
const _part = 'lib/core/screens/administration/usage_part.dart';
const _page = 'class UsageDashboard {}';

// Accepted capabilities fixtures retain the shared namespace robustness.
// This is the completed boundary's relevant set, not another variants matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../../services/administration_repository.dart';\n$_page",
    _adapter: 'class ProfileAdministration {}',
  }, 1),
  SnapshotProofCase(
    'second-adapter-barrel',
    {
      _view: "import '../../../barrel.dart'; $_page",
      'lib/barrel.dart': "export 'core/services/usage_analytics.dart';",
      _otherAdapter: 'class UsageAnalyticsReader {}',
    },
    1,
    subject: 'import:../../../barrel.dart#1',
  ),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../../services/administration_repository.dart';\npart 'usage_part.dart';",
      _part: "part of 'admin_usage_dashboard.dart'; $_page",
      _adapter: 'class ProfileAdministration {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../../services/usage_analytics_session.dart'; import '../../models/usage_analytics.dart'; class UsageDashboard { UsageDashboard({required this.createSession}); final UsageAnalyticsSession Function() createSession; }",
    _owner:
        "import 'administration_repository.dart'; import 'usage_analytics.dart'; class UsageAnalyticsSession {}",
    _model:
        'class UsageDaily { const UsageDaily(this.rows); final List<String> rows; }',
    _adapter: 'class ProfileAdministration {}',
    _otherAdapter: 'class UsageAnalyticsReader {}',
    'lib/core/screens/analytics_content.dart':
        "import '../services/administration_repository.dart'; import '../services/usage_analytics.dart'; void compose(ProfileAdministration profile) {}",
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../../models/administration_repository.dart'; $_page class OtherView { void read() {} void search() {} }",
    'lib/core/models/administration_repository.dart':
        'class ProfileAdministration {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'usage_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/usage_view_dependencies.dart',
  tempPrefix: 'wing-usage-deps-',
  feature: 'usage',
  defaultFile: _view,
  defaultSubject: 'import:../../services/administration_repository.dart#1',
  cases: _cases,
);
