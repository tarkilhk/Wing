import '../rules/speech_synthesis_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _adapter = 'lib/core/services/administration_repository.dart';
const _otherAdapter = 'lib/core/services/profile_gateway.dart';
const _owner = 'lib/core/controllers/profile_voice_controller.dart';
const _model = 'lib/core/models/profile_voice.dart';
const _part = 'lib/core/screens/administration/speech_synthesis_part.dart';
const _page = 'class AdminSpeechSynthesisPage {}';

// Accepted capabilities fixtures retain the shared namespace robustness.
// This is the completed boundary's relevant set, not another variants matrix.
const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../../services/administration_repository.dart';\n$_page",
    _adapter: 'class AdministrationRepository {}',
  }, 1),
  SnapshotProofCase('gateway-barrel', {
    _view: "import '../../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'core/services/profile_gateway.dart';",
    'lib/core/services/profile_gateway.dart': 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('voice-repository-barrel', {
    _view: "import '../../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'core/services/profile_voice_repository.dart';",
    'lib/core/services/profile_voice_repository.dart':
        'class ProfileVoiceRepository {}',
  }, 1),
  SnapshotProofCase('voice-output-barrel', {
    _view: "import '../../../barrel.dart'; $_page",
    'lib/barrel.dart':
        "export 'core/controllers/voice_output_controller.dart';",
    'lib/core/controllers/voice_output_controller.dart':
        'class VoiceOutputController {}',
  }, 1),
  SnapshotProofCase('native-voice-barrel', {
    _view: "import '../../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'core/services/android_voice.dart';",
    'lib/core/services/android_voice.dart': 'class AndroidVoice {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../../services/administration_repository.dart';\npart 'speech_synthesis_part.dart';",
      _part: "part of 'admin_speech_synthesis_page.dart'; $_page",
      _adapter: 'class AdministrationRepository {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view:
        "import '../../controllers/profile_voice_controller.dart'; import '../../models/profile_voice.dart'; $_page",
    _owner:
        "import '../services/administration_repository.dart'; import '../services/profile_gateway.dart'; import '../services/profile_voice_repository.dart'; import 'voice_output_controller.dart'; import '../services/android_voice.dart'; class ProfileVoiceController {}",
    'lib/core/services/profile_voice_repository.dart':
        'class ProfileVoiceRepository {}',
    'lib/core/controllers/voice_output_controller.dart':
        'class VoiceOutputController {}',
    'lib/core/services/android_voice.dart': 'class AndroidVoice {}',
    _model:
        'class ProfileVoiceSettings { const ProfileVoiceSettings(this.voice); final String voice; }',
    _adapter: 'class AdministrationRepository {}',
    _otherAdapter: 'class ProfileGateway {}',
    'lib/core/screens/administration/admin_voice_routes.dart':
        "import '../../services/administration_repository.dart'; void compose(AdministrationRepository server) {}",
  }, 0),
  SnapshotProofCase('homonymous-model-and-members', {
    _view:
        "import '../../models/administration_repository.dart'; $_page class OtherView { void save() {} void play() {} }",
    'lib/core/models/administration_repository.dart':
        'class AdministrationRepository {}',
  }, 0),
  SnapshotProofCase('missing-part', {
    _view: "part 'speech_synthesis_part.dart'; $_page",
  }, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/speech_synthesis_view_dependencies.dart',
  tempPrefix: 'wing-speech_synthesis-deps-',
  feature: 'voice',
  defaultFile: _view,
  cases: _cases,
);
