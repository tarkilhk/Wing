import '../rules/shared_draft_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/profile_workspace_controller.dart';
const _otherAdapter = 'lib/core/services/android_share_intent_service.dart';
const _attachments = 'lib/core/services/attachment_draft_service.dart';
const _savedWork = 'lib/core/models/composer_work.dart';
const _owner = 'lib/core/services/shared_draft_session.dart';
const _model = 'lib/core/models/shared_draft.dart';
const _part = 'lib/core/screens/share_part.dart';
const _page = 'class _SharedDraftReview {}';

// The accepted capabilities fixtures retain the shared namespace robustness.
// These cases protect this actual completed boundary without another matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../services/profile_workspace_controller.dart';\n$_page",
    _adapter: 'class ProfileWorkspaceController {}',
  }, 1),
  SnapshotProofCase('native-adapter-barrel', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart':
        "export 'core/services/android_share_intent_service.dart';",
    _otherAdapter: 'class AndroidSharePayload {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../services/attachment_draft_service.dart';\npart 'share_part.dart';",
      _part: "part of 'shared_draft_review.dart'; $_page",
      _attachments: 'class AttachmentDraftService {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('raw-saved-work', {
    _view: "import '../models/composer_work.dart'; $_page",
    _savedWork: 'class ComposerSavedWork {}',
  }, 1),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../services/shared_draft_session.dart'; import '../models/shared_draft.dart'; $_page",
    _owner:
        "import 'profile_workspace_controller.dart'; import 'attachment_draft_service.dart'; import 'android_share_intent_service.dart'; import '../models/composer_work.dart'; class SharedDraftSession {}",
    _model:
        'class SharedDraftFile { const SharedDraftFile(this.name); final String name; }',
    _adapter: 'class ProfileWorkspaceController {}',
    _otherAdapter: 'class AndroidSharePayload {}',
    _attachments: 'class AttachmentDraftService {}',
    _savedWork: 'class ComposerSavedWork {}',
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../models/android_share_intent_service.dart'; $_page class OtherView { void acknowledgeShare() {} void stageSharedDraft() {} }",
    'lib/core/models/android_share_intent_service.dart':
        'class AndroidSharePayload {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'share_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/shared_draft_view_dependencies.dart',
  tempPrefix: 'wing-shared-draft-deps-',
  feature: 'shared-draft',
  defaultFile: _view,
  cliRepresentativeExits: const {
    'original-direct': 1,
    'typed-owner': 0,
    'missing-part': 2,
  },
  cases: _cases,
);
