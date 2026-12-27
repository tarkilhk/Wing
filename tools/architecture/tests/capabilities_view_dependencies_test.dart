import '../rules/capabilities_view_dependencies.dart' as rule;
import 'proof_test_harness.dart';

const _view = rule.view;
const _gateway = 'lib/core/services/profile_gateway.dart';
const _repository = 'lib/core/services/administration_repository.dart';
const _owner = 'lib/core/services/profile_capabilities_session.dart';
const _part = 'lib/core/screens/capabilities_part.dart';
const _page = 'class ProfileCapabilitiesScreen {}';

const _cases = [
  SnapshotProofCase('original-direct', {
    _view: "import '../services/profile_gateway.dart';\n$_page",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('package-prefix', {
    _view:
        "import 'package:wing/core/services/profile_gateway.dart' as raw; $_page",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('package-dot-segments', {
    _view:
        "import 'package:wing/core/models/../services/profile_gateway.dart'; $_page",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('relative-dot-segments', {
    _view: "import '../screens/../services/profile_gateway.dart'; $_page",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('hidden-declared-adapter', {
    _view:
        "import '../services/profile_gateway.dart' hide ProfileGateway; $_page",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('deferred-adapter', {
    _view: "import '../services/profile_gateway.dart' deferred as raw; $_page",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase('repository-export', {
    _view: "export '../services/administration_repository.dart'; $_page",
    _repository: 'class AdministrationRepository {}',
  }, 1),
  SnapshotProofCase('nested-barrel', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'second.dart';",
    'lib/second.dart': "export 'core/services/profile_gateway.dart';",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase(
    'conditional-import',
    {
      _view:
          "import '../services/profile_capabilities_session.dart'\n if (dart.library.io) '../services/profile_gateway.dart'; $_page",
      _owner: 'class ProfileCapabilitiesSession {}',
      _gateway: 'class ProfileGateway {}',
    },
    1,
    line: 2,
  ),
  SnapshotProofCase('conditional-export', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart':
        "export 'safe.dart' if (dart.library.io) 'core/services/administration_repository.dart';",
    'lib/safe.dart': 'class Safe {}',
    _repository: 'class AdministrationRepository {}',
  }, 1),
  SnapshotProofCase(
    'actual-part',
    {
      _view:
          "import '../services/profile_gateway.dart';\npart 'capabilities_part.dart';",
      _part: "part of 'profile_capabilities_screen.dart'; $_page",
      _gateway: 'class ProfileGateway {}',
    },
    1,
    libraries: {_part: _view},
  ),
  SnapshotProofCase(
    'malformed-part-namespace',
    {
      _view: "part 'capabilities_part.dart'; $_page",
      _part:
          "part of 'profile_capabilities_screen.dart';\nimport '../services/profile_gateway.dart';",
      _gateway: 'class ProfileGateway {}',
    },
    2,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('typed-owner', {
    _view: "import '../services/profile_capabilities_session.dart'; $_page",
    _owner:
        "import 'profile_gateway.dart'; class ProfileCapabilitiesSession {}",
    _gateway: 'class ProfileGateway {}',
  }, 0),
  SnapshotProofCase('session-and-immutable-model', {
    _view:
        "import '../services/profile_capabilities_session.dart'; import '../models/capabilities.dart'; $_page",
    _owner:
        "import 'administration_repository.dart'; class ProfileCapabilitiesSession {}",
    _repository: 'class AdministrationRepository {}',
    'lib/core/models/capabilities.dart':
        'class CapabilityObservation { const CapabilityObservation(this.enabled); final bool enabled; }',
  }, 0),
  SnapshotProofCase('homonymous-symbol-and-library', {
    _view:
        "import '../models/profile_gateway.dart'; class ProfileCapabilitiesScreen { void read() {} }",
    'lib/core/models/profile_gateway.dart': 'class ProfileGateway {}',
  }, 0),
  SnapshotProofCase('safe-export-cycle', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'second.dart';",
    'lib/second.dart': "export 'barrel.dart'; class Safe {}",
  }, 0),
  SnapshotProofCase('adapter-export-cycle', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart': "export 'second.dart';",
    'lib/second.dart':
        "export 'barrel.dart'; export 'core/services/profile_gateway.dart';",
    _gateway: 'class ProfileGateway {}',
  }, 1),
  SnapshotProofCase(
    'named-part',
    {
      _view: "library capabilities; part 'capabilities_part.dart'; $_page",
      _part: 'part of capabilities; class PresentationState {}',
    },
    0,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('missing-scope', {'lib/other.dart': 'class Other {}'}, 2),
  SnapshotProofCase('missing-class', {_view: 'class Other {}'}, 2),
  SnapshotProofCase(
    'ambiguous-class',
    {
      _view: "part 'capabilities_part.dart'; $_page",
      _part: "part of 'profile_capabilities_screen.dart'; $_page",
    },
    2,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('missing-part', {_view: "part 'capabilities_part.dart'; $_page"}, 2),
  SnapshotProofCase('unsupported-part-namespace', {
    _view: "part 'package:outside/missing.dart'; $_page",
  }, 2),
  SnapshotProofCase(
    'ambiguous-part-owner',
    {
      _view: "part 'capabilities_part.dart'; $_page",
      'lib/core/screens/other.dart':
          "part 'capabilities_part.dart'; class Other {}",
      _part:
          "part of 'profile_capabilities_screen.dart'; class PresentationState {}",
    },
    2,
    libraries: {_part: _view},
  ),
  SnapshotProofCase(
    'mismatched-named-part',
    {
      _view: "library capabilities; part 'capabilities_part.dart'; $_page",
      _part: 'part of other; class PresentationState {}',
    },
    2,
    libraries: {_part: _view},
  ),
  SnapshotProofCase('detached-part', {
    _view: _page,
    _part:
        "part of 'profile_capabilities_screen.dart'; class PresentationState {}",
  }, 2),
  SnapshotProofCase('detached-named-part', {
    _view: 'library capabilities; $_page',
    _part: 'part of capabilities; class PresentationState {}',
  }, 2),
  SnapshotProofCase(
    'manifest-cannot-hide-scope',
    {_view: _page},
    2,
    libraries: {_view: 'lib/other.dart'},
  ),
  SnapshotProofCase('missing-visible-barrel', {
    _view: "import '../../barrel.dart'; $_page",
  }, 2),
  SnapshotProofCase('missing-conditional-export', {
    _view: "import '../../barrel.dart'; $_page",
    'lib/barrel.dart':
        "export 'safe.dart' if (dart.library.io) 'missing.dart';",
    'lib/safe.dart': 'class Safe {}',
  }, 2),
];

Future<void> main() => runSnapshotRuleProof(
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/capabilities_view_dependencies.dart',
  tempPrefix: 'wing-capabilities-deps-',
  feature: 'capabilities',
  defaultFile: _view,
  cliRepresentatives: const {'original-direct', 'typed-owner', 'missing-scope'},
  cases: _cases,
);
