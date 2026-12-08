import tempfile
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

from scripts import native_impact as impact


class NativeImpact(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.imports = {}
        self.parser = patch.object(impact, 'dart_imports', return_value=self.imports)
        self.parser.start()
        self.addCleanup(self.parser.stop)

    def write(self, name, content, *, imports=()):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        if name.endswith('.dart'):
            self.imports[name] = list(imports)

    def test_dart_directives_enroll_parts_and_conditional_branches(self):
        self.parser.stop()
        self.write('integration_test/administration_native_test.dart',
                   "import '../test/support/editor.dart';")
        self.write('test/support/editor.dart', """
export 'package:wing/editor.dart'
  if (dart.library.io) 'package:wing/native_editor.dart'
  if (dart.library.js_interop) 'package:wing/web_editor.dart';
""")
        self.write('lib/editor.dart', """
part 'editor_state.dart';
// import 'unrelated.dart';
bool isRelative(String part) => part == '..' || part == '.';
""")
        self.write('integration_test/health_alerts_native_test.dart',
                   "import 'package:wing/unrelated.dart';")
        self.write('lib/unrelated.dart', '')
        self.write('lib/editor_state.dart', '')
        changed = ('test/support/editor.dart', 'lib/editor.dart', 'lib/editor_state.dart',
                   'lib/native_editor.dart', 'lib/web_editor.dart')
        selected, omitted = impact.select(self.root, (*changed, 'lib/unrelated.dart'))
        self.assertEqual(set(selected), {'administration', 'health-normal', 'health-large', 'health-retention'})
        self.assertEqual(set(selected['administration']), set(changed))
        self.assertEqual(set(selected['health-normal']), {'lib/unrelated.dart'})
        self.assertFalse(omitted)

    def test_declared_driver_suite_and_python_import_select_only_the_consumer(self):
        self.write('scripts/test_native_bots.py',
                   'from tools.qa import gestures\n')
        self.write('tools/qa/gestures.py', '')
        self.write('integration_test/bots_native_test.dart', '')
        changed = ('tools/qa/gestures.py', 'integration_test/bots_native_test.dart')
        selected, _ = impact.select(self.root, changed)
        self.assertEqual(set(selected), {'bots'})
        self.assertEqual(set(selected['bots']), set(changed))

    def test_path_literals_in_imported_helpers_do_not_select_native_families(self):
        self.write('scripts/test_vanilla_hermes.py', 'from scripts.test import fingerprint\n')
        self.write('scripts/test.py', 'OTHER_TARGET = "tools/testing/test_batches.dart"\n')
        self.write('tools/testing/test_batches.dart', "const other = 'test/host_test.dart';\n")
        name = 'test/host_test.dart'
        self.write(name, 'void main() {}')
        selected, omitted = impact.select(self.root, [name], modified={name})
        self.assertFalse(selected)
        self.assertEqual(omitted, {name: 'modified host suite outside the native dependency graph'})
        selected, omitted = impact.select(self.root, [name])
        self.assertEqual(set(selected), set(impact.FAMILIES))
        self.assertFalse(omitted)

    def test_a_host_named_suite_imported_by_android_still_selects_its_consumer(self):
        name = 'test/host_test.dart'
        self.write(name, 'void main() {}')
        self.write('integration_test/administration_native_test.dart', "import '../test/host_test.dart';",
                   imports=['../test/host_test.dart'])
        selected, omitted = impact.select(self.root, [name], modified={name})
        self.assertEqual(set(selected), {'administration'})
        self.assertFalse(omitted)

    def test_deleted_import_and_native_helper_remain_affected(self):
        self.write('integration_test/administration_native_test.dart',
                   "import '../test/support/deleted.dart';", imports=['../test/support/deleted.dart'])
        selected, _ = impact.select(self.root, ['test/support/deleted.dart'])
        self.assertEqual(set(selected), {'administration'})
        selected, _ = impact.select(self.root,
                                    ['integration_test/fixtures/recents_touch/NativeRecentsTouch.java'])
        self.assertEqual(set(selected),
            {'recents', 'recents-code', 'recents-events', 'recents-momentum'})

    def test_unknown_executable_build_dependency_and_workflow_changes_run_all(self):
        changed = ('lib/new.dart', 'assets/example.md', 'android/app/build.gradle.kts', 'pubspec.lock',
                   'scripts/test_nightly_native.py', 'tools/qa/run_notification_gate.py',
                   '.github/workflows/native-impact.yml', 'PRIVACY.md')
        selected, _ = impact.select(self.root, changed)
        self.assertEqual(set(selected), set(impact.FAMILIES))
        self.assertTrue(all(set(paths) == set(changed) for paths in selected.values()))

    def test_unavailable_graph_does_not_omit_modified_host_suites(self):
        name = 'test/known_host_test.dart'
        self.write(name, 'void main() {}')
        with patch.object(impact, 'dart_imports', side_effect=FileNotFoundError):
            selected, omitted = impact.select(self.root, [name], modified={name})
        self.assertEqual(set(selected), set(impact.FAMILIES))
        self.assertEqual(selected['stock-hermes'], {name: 'dependency graph unavailable'})
        self.assertFalse(omitted)
        self.write('integration_test/administration_native_test.dart', 'import')
        self.imports['integration_test/administration_native_test.dart'] = None
        selected, omitted = impact.select(self.root, [name], modified={name})
        self.assertEqual(set(selected), set(impact.FAMILIES))
        self.assertFalse(omitted)

    def test_only_known_documentation_can_omit_native_work(self):
        self.assertEqual(impact.select(self.root, ['README.md', 'docs/features/conversation.md']), ({}, {}))
        self.assertEqual(impact.select(self.root, []), ({}, {}))

    def test_missing_or_invalid_base_runs_every_family(self):
        for reference in ('', '0' * 40, 'not-a-ref'):
            self.assertEqual(set(impact.plan(self.root, reference)['families']), set(impact.FAMILIES))

    def test_git_status_distinguishes_modified_new_and_deleted_inputs(self):
        modified = 'test/modified_test.dart'
        deleted = 'test/deleted_test.dart'
        new = 'test/new_test.dart'
        for name in (modified, deleted):
            self.write(name, 'void main() {}')
        for command in [
            ['init', '-q'],
            ['add', '.'],
            ['-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
             'commit', '-qm', 'base'],
        ]:
            subprocess.run(['git', *command], cwd=self.root, check=True, capture_output=True)
        self.write(modified, 'void main() { print("edited"); }')
        (self.root / deleted).unlink()
        self.write(new, 'void main() {}')
        paths, established = impact.changed_paths(self.root, 'HEAD')
        self.assertEqual(set(paths), {modified, deleted, new})
        self.assertEqual(established, {modified})

    def test_current_catalog_has_real_inputs_and_affected_failure_families(self):
        self.parser.stop()
        root = Path(__file__).resolve().parents[2]
        for family, seeds in impact.FAMILY_INPUTS.items():
            for seed in seeds:
                self.assertTrue((root / seed).exists(), (family, seed))
        changed = ['integration_test/recent_conversation_native_test.dart',
                   'test/support/upstream_capabilities_scenarios.dart',
                   'integration_test/background_monitoring_device.dart']
        imports = impact.dart_imports(root)
        with patch.object(impact, 'dart_imports', return_value=imports):
            selected, _ = impact.select(root, changed)
            self.assertTrue({'recents', 'recents-code', 'recents-events', 'recents-momentum',
                             'administration', 'background'}.issubset(selected))
            # Imports of the common runner affect every family; named driver
            # targets do not become common inputs merely because of those imports.
            for shared in ('scripts/test_native_bots.py', 'scripts/test_journeys.py',
                           'scripts/test_vanilla_hermes.py'):
                selected, _ = impact.select(root, [shared])
                self.assertEqual(set(selected), set(impact.FAMILIES))
            selected, omitted = impact.select(root, ['test/administration_usage_test.dart'],
                                              modified={'test/administration_usage_test.dart'})
            self.assertNotIn('stock-hermes', selected)
            self.assertIn('test/administration_usage_test.dart', omitted)


if __name__ == '__main__':
    unittest.main()
