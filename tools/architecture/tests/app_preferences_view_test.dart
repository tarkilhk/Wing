import '../rules/app_preferences_view.dart' as rule;
import 'proof_test_harness.dart';

const app = 'lib/core/screens/app_settings_content.dart';
const importPrefs =
    "import 'package:shared_preferences/shared_preferences.dart';";
String read(String expression, {String imports = importPrefs}) =>
    '$imports\nclass AppSettingsContent {\n  final SharedPreferences preferences;\n  AppSettingsContent(this.preferences);\n  Object? load() => $expression;\n}';

class Case extends CompiledProofCase {
  const Case(
    super.name,
    super.source, {
    super.extra = const {},
    super.count = 0,
    super.input = false,
    super.line = 5,
    super.file = app,
    super.cli = false,
  });
}

class Workspace extends RebasedProofWorkspace {
  Workspace()
    : super(
        tempPrefix: 'wing-app-prefs-view-',
        sourcePath: app,
        baseSources: {
          for (final entry in rule.completedViews.entries)
            entry.key: 'class ${entry.value} {}',
        },
        role: 'view',
        feature: 'app-preferences',
        cleanDirectories: const ['lib', 'tools'],
      );
}

void require(bool condition, String message) => requireProof(condition, message);

Future<void> main(List<String> args) => runCompiledApiCliProof(
  args: args,
  ruleId: rule.id,
  check: rule.check,
  ruleScript: 'tools/architecture/rules/app_preferences_view.dart',
  createWorkspace: Workspace.new,
  runAllCompiled: true,
  requireTaggedInvalidSdkError: true,
  cases: [
    Case('direct read', read("preferences.getString('key')"), count: 1),
    Case('write', read("preferences.setBool('key', true)"), count: 1),
    Case(
      'two occurrences stay distinct',
      read("[preferences.getString('a'), preferences.getString('b')]"),
      count: 2,
    ),
    Case('reload', read('preferences.reload()'), count: 1),
    Case(
      'static prefix',
      "import 'package:shared_preferences/shared_preferences.dart' as storage;\nclass AppSettingsContent { Object? load() => storage.SharedPreferences.getInstance(); }",
      count: 1,
      line: 2,
    ),
    Case(
      'typedef static',
      '$importPrefs\ntypedef Store = SharedPreferences;\nclass AppSettingsContent { Object? load() => Store.getInstance(); }',
      count: 1,
      line: 3,
    ),
    Case(
      'barrel re-export',
      read(
        "preferences.getString('key')",
        imports: "import 'package:wing/bridge.dart';",
      ),
      extra: {
        'lib/bridge.dart':
            "export 'package:shared_preferences/shared_preferences.dart';",
      },
      count: 1,
    ),
    Case('cascade', read("preferences..getString('key')"), count: 1),
    Case('capture tearoff', read('preferences.getString'), count: 1),
    Case(
      'capture Function.apply',
      read("Function.apply(preferences.getString, ['key'])"),
      count: 1,
    ),
    Case(
      'bare inherited closure',
      '$importPrefs\nabstract class Base implements SharedPreferences {}\nabstract class AppSettingsContent extends Base { Object? capture() => () => getString(\'key\'); }',
      count: 1,
      line: 3,
    ),
    Case(
      'helper extension direct read',
      '$importPrefs\nclass AppSettingsContent {}\nextension Reads on SharedPreferences { Object? read() => getString(\'key\'); }',
      count: 1,
      line: 3,
    ),
    Case(
      'same-name extension',
      "class AppSettingsContent { Object? read() => Local('text').getString('key'); }\nextension Local on String { String getString(String key) => this; }",
    ),
    Case(
      'unrelated class same name',
      "class SharedPreferences { Object? getString(String key) => key; }\nclass AppSettingsContent { Object? read(SharedPreferences value) => value.getString('key'); }",
    ),
    Case(
      'bare method shadow',
      "class AppSettingsContent { String getString(String key) => key; Object? read() => getString('key'); }",
    ),
    Case(
      'parameter shadow',
      "class AppSettingsContent { Object? read(String Function(String) getString) => getString('key'); }",
    ),
    Case(
      'own callback field',
      "class AppSettingsContent { final String Function(String) getString = (key) => key; Object? read() => getString('key'); }",
    ),
    Case(
      'callback initializer cannot hide capture',
      '$importPrefs\nclass AppSettingsContent {\n  final SharedPreferences preferences;\n  AppSettingsContent(this.preferences);\n  late final getString = preferences.getString;\n  Object? read() => getString(\'key\');\n}',
      count: 1,
    ),
    Case(
      'owner reload and raw voice forwarding',
      '$importPrefs\nclass Owner { Future<void> reload() async {} }\nclass VoiceRoute { VoiceRoute(SharedPreferences preferences); }\nclass AppSettingsContent { final Owner owner; final SharedPreferences voicePreferences; AppSettingsContent(this.owner, this.voicePreferences); Object? read() { owner.reload(); return VoiceRoute(voicePreferences); } }',
    ),
    Case(
      'outside completed scope',
      'class AppSettingsContent {}',
      extra: {
        'lib/unfinished_voice_view.dart':
            '$importPrefs\nclass VoiceView { Object? read(SharedPreferences p) => p.getString(\'key\'); }',
      },
    ),
    Case(
      'actual URI part',
      '$importPrefs\npart \'parts/read.dart\';\nclass AppSettingsContent {}',
      extra: {
        'lib/core/screens/parts/read.dart':
            "part of '../app_settings_content.dart';\nclass _Helper { Object? read(SharedPreferences p) => p.getString('key'); }",
      },
      count: 1,
      file: 'lib/core/screens/parts/read.dart',
      line: 2,
    ),
    Case(
      'actual named part',
      'library completed.preferences;\n$importPrefs\npart \'parts/read.dart\';\nclass AppSettingsContent {}',
      extra: {
        'lib/core/screens/parts/read.dart':
            "part of completed.preferences;\nclass _Helper { Object? read(SharedPreferences p) => p.getString('key'); }",
      },
      count: 1,
      file: 'lib/core/screens/parts/read.dart',
      line: 2,
    ),
    Case(
      'valid named part owner callback',
      'library completed.preferences;\n$importPrefs\npart \'parts/read.dart\';\nclass AppSettingsContent {}',
      extra: {
        'lib/core/screens/parts/read.dart':
            'part of completed.preferences;\nclass Owner { void reload() {} }\nclass _Helper { void read(Owner owner) => owner.reload(); }',
      },
    ),
    Case(
      'dynamic input cannot prove provenance',
      'class AppSettingsContent { Object? read(dynamic value) => value.getString(\'key\'); }',
      input: true,
    ),
    Case(
      'conditional candidate cannot prove all branches',
      read(
        "preferences.getString('key')",
        imports:
            "import 'package:wing/a.dart' if (dart.library.io) 'package:wing/b.dart';",
      ),
      extra: {
        'lib/a.dart':
            "export 'package:shared_preferences/shared_preferences.dart';",
        'lib/b.dart':
            "export 'package:shared_preferences/shared_preferences.dart';",
      },
      input: true,
    ),
    Case('missing completed class fails scope', 'class Other {}', input: true),
    Case(
      'duplicate part ownership cannot hide read',
      '$importPrefs\npart \'parts/read.dart\';\nclass AppSettingsContent {}',
      extra: {
        'lib/other.dart': "part 'core/screens/parts/read.dart';",
        'lib/core/screens/parts/read.dart':
            "part of '../app_settings_content.dart';\nclass _Helper { Object? read(SharedPreferences p) => p.getString('key'); }",
      },
      input: true,
    ),
    Case(
      'Home remembered entry raw read and write',
      'class AppSettingsContent {}',
      extra: {
        rule.homeLibrary:
            '$importPrefs\nclass HomeScreenState { Future<Object?> open(SharedPreferences preferences) async { final previous = preferences.getString("last_connection_id"); await preferences.setString("last_connection_id", "selected"); return previous; } }',
      },
      count: 2,
      file: rule.homeLibrary,
      line: 2,
      cli: true,
    ),
    Case(
      'Home typed owner permits unrelated bootstrap permission and local APIs',
      'class AppSettingsContent {}',
      extra: {
        rule.homeLibrary:
            '$importPrefs\nclass Owner { String? externalConnection() => null; }\nclass HomeScreenState { final Owner owner; HomeScreenState(this.owner); Object? open() => owner.externalConnection(); String getString(String key) => key; }\nclass WingAppState { Object? pendingPermission(SharedPreferences preferences) => preferences.getBool("notification_permission_requested"); }\nFuture<void> bootstrap() async { await SharedPreferences.getInstance(); }',
      },
      cli: true,
    ),
    Case(
      'Home unresolved raw access fails input',
      'class AppSettingsContent {}',
      extra: {
        rule.homeLibrary:
            'class HomeScreenState { Object? open(dynamic preferences) => preferences.getString("last_connection_id"); }',
      },
      input: true,
      cli: true,
    ),
  ],
);
