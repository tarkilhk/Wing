import '../rules/slash_completion_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/profile_workspace_controller.dart';
const _model = 'lib/core/models/slash_command.dart';
const _part = 'lib/core/widgets/slash_part.dart';
const _page = 'class SlashCommandSuggestions {}';

// The accepted capabilities fixtures retain the shared namespace robustness.
// These cases protect this actual completed boundary without another matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../services/profile_workspace_controller.dart';\n$_page",
    _adapter: 'class ProfileWorkspaceController {}',
  }, 1),
  SnapshotProofCase('adapter-barrel', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart':
        "export 'core/services/profile_workspace_controller.dart';",
    _adapter: 'class ProfileWorkspaceController {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../services/profile_workspace_controller.dart';\npart 'slash_part.dart';",
      _part: "part of 'slash_command_suggestions.dart'; $_page",
      _adapter: 'class ProfileWorkspaceController {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../models/slash_command.dart'; class SlashCommandSuggestions { SlashCommandSuggestions({required this.loadCompletion}); final Future<SlashCompletion> Function(String) loadCompletion; }",
    _model: 'class SlashCompletion {}',
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../models/profile_workspace_controller.dart'; $_page class OtherView { void completeCommand() {} void commandCatalog() {} }",
    'lib/core/models/profile_workspace_controller.dart':
        'class ProfileWorkspaceController {}',
  }, 0),
  SnapshotProofCase('missing-part', {_view: "part 'slash_part.dart'; $_page"}, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/slash_completion_view_dependencies.dart',
  tempPrefix: 'wing-slash-completion-deps-',
  feature: 'slash-completion',
  defaultFile: _view,
  cliRepresentativeExits: const {
    'original-direct': 1,
    'typed-owner': 0,
    'missing-part': 2,
  },
  cases: _cases,
);
