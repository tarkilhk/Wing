import '../rules/visibility_key_owner.dart' as rule;
import 'proof_test_harness.dart';

const caller = 'lib/caller.dart';
const modelImport =
    "import 'package:wing/core/models/session_visibility.dart';";
const model =
    'enum SessionVisibility { chats, all; static String preferenceKey(String id) => id; }';

class Case extends CompiledProofCase {
  const Case(
    super.name,
    super.source, {
    super.extra = const {},
    super.count = 0,
    super.input = false,
    super.file = caller,
    super.cli = false,
    super.line = 2,
  });
}

Future<void> main(List<String> args) => runCompiledApiCliProof(
  args: args,
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/visibility_key_owner.dart',
  createWorkspace: () => RebasedProofWorkspace(
    tempPrefix: 'wing-visibility-key-',
    sourcePath: caller,
    baseSources: const {
      rule.definition: model,
      rule.owner: 'class AppPreferences {}',
    },
    role: 'application',
    feature: 'app-preferences',
  ),
  runAllCompiled: true,
  cases: [
    const Case(
      'direct use',
      "$modelImport\nString read() => SessionVisibility.preferenceKey('id');",
      count: 1,
      cli: true,
    ),
    const Case(
      'tearoff',
      '$modelImport\nfinal derive = SessionVisibility.preferenceKey;',
      count: 1,
    ),
    const Case(
      'prefix',
      "import 'package:wing/core/models/session_visibility.dart' as m;\nfinal derive = m.SessionVisibility.preferenceKey;",
      count: 1,
    ),
    const Case(
      'typedef',
      '$modelImport\ntypedef Choice = SessionVisibility;\nfinal derive = Choice.preferenceKey;',
      count: 1,
      line: 3,
    ),
    const Case(
      'barrel',
      "import 'package:wing/bridge.dart';\nfinal derive = SessionVisibility.preferenceKey;",
      count: 1,
      extra: {
        'lib/bridge.dart': "export 'core/models/session_visibility.dart';",
      },
    ),
    const Case(
      'two actual accesses',
      "$modelImport\nfinal a = SessionVisibility.preferenceKey; final b = SessionVisibility.preferenceKey('id');",
      count: 2,
    ),
    const Case(
      'captured alias use',
      "$modelImport\nString read() { final derive = SessionVisibility.preferenceKey; return derive('id'); }",
      count: 1,
    ),
    const Case(
      'qualified return',
      '$modelImport\nObject get derive => SessionVisibility.preferenceKey;',
      count: 1,
    ),
    const Case(
      'caller part',
      "library caller;\n$modelImport\npart 'caller_part.dart';",
      count: 1,
      file: 'lib/caller_part.dart',
      extra: {
        'lib/caller_part.dart':
            "part of 'caller.dart';\nfinal derive = SessionVisibility.preferenceKey;",
      },
    ),
    const Case(
      'named caller part',
      "library caller;\n$modelImport\npart 'caller_part.dart';",
      count: 1,
      file: 'lib/caller_part.dart',
      extra: {
        'lib/caller_part.dart':
            'part of caller;\nfinal derive = SessionVisibility.preferenceKey;',
      },
    ),
    const Case(
      'definition part provenance',
      "$modelImport\nfinal derive = SessionVisibility.preferenceKey;",
      count: 1,
      extra: {
        rule.definition: "part 'visibility_part.dart';",
        'lib/core/models/visibility_part.dart':
            "part of 'session_visibility.dart';\n$model",
      },
    ),
    const Case(
      'model self-call is not an owner exemption',
      'class Caller {}',
      count: 1,
      file: rule.definition,
      line: 1,
      extra: {
        rule.definition:
            "enum SessionVisibility { chats, all; static String preferenceKey(String id) => id; static String self() => preferenceKey('id'); }",
      },
    ),
    const Case(
      'canonical owner use',
      'class Caller {}',
      extra: {
        rule.owner:
            "$modelImport\nclass AppPreferences { String key(String id) => SessionVisibility.preferenceKey(id); }",
      },
      cli: true,
    ),
    const Case(
      'canonical owner part use',
      'class Caller {}',
      extra: {
        rule.owner:
            "library preferences;\n$modelImport\npart 'preferences_part.dart';\nclass AppPreferences {}",
        'lib/core/services/preferences_part.dart':
            "part of 'app_preferences.dart';\nfinal derive = SessionVisibility.preferenceKey;",
      },
    ),
    const Case(
      'canonical owner named part use',
      'class Caller {}',
      extra: {
        rule.owner:
            "library preferences;\n$modelImport\npart 'preferences_part.dart';\nclass AppPreferences {}",
        'lib/core/services/preferences_part.dart':
            'part of preferences;\nfinal derive = SessionVisibility.preferenceKey;',
      },
    ),
    const Case(
      'enum ordinary use',
      '$modelImport\nfinal choice = SessionVisibility.chats;',
    ),
    const Case(
      'unrelated same name',
      "class SessionVisibility { static String preferenceKey(String id) => id; }\nfinal derive = SessionVisibility.preferenceKey;",
    ),
    const Case(
      'foreign same name',
      "import 'package:wing/other.dart';\nfinal derive = SessionVisibility.preferenceKey;",
      extra: {
        'lib/other.dart':
            'class SessionVisibility { static String preferenceKey(String id) => id; }',
      },
    ),
    const Case(
      'local parameter shadows member',
      "$modelImport\nString read(String Function(String) preferenceKey) => preferenceKey('id');",
    ),
    const Case(
      'local getter unrelated',
      "class Caller { String preferenceKey(String id) => id; String read() => preferenceKey('id'); }",
    ),
    const Case(
      'unrelated cascade',
      "class Caller { void preferenceKey(String id) {} }\nfinal value = Caller()..preferenceKey('id');",
    ),
    const Case(
      'static method through cascade',
      "$modelImport\nfinal value = SessionVisibility.chats..preferenceKey('id');",
      count: 1,
    ),
    const Case(
      'literal key outside narrow property',
      "final raw = 'session_visibility_v2_id';",
    ),
    const Case(
      'unresolved member',
      'final derive = unknown.preferenceKey;',
      input: true,
      cli: true,
    ),
    const Case(
      'conditional provenance',
      "import 'package:wing/core/models/session_visibility.dart' if (dart.library.io) 'package:wing/other.dart';\nfinal derive = SessionVisibility.preferenceKey;",
      input: true,
      extra: {'lib/other.dart': model},
    ),
    const Case(
      'mismatched caller part',
      "$modelImport\npart 'caller_part.dart';",
      input: true,
      extra: {
        'lib/caller_part.dart':
            "part of 'other.dart';\nfinal derive = SessionVisibility.preferenceKey;",
      },
    ),
    const Case('malformed source', 'class Caller {', input: true),
  ],
);
