import contextlib
import io
import json
import os
import sys
import tempfile
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch
import urllib.error

from scripts import native_impact as impact
from scripts import test_nightly_native as nightly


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

    def git(self, *args):
        return subprocess.check_output(
            ['git', *args], cwd=self.root, text=True, stderr=subprocess.PIPE).strip()

    def commit_file(self, name, content, message):
        self.write(name, content)
        self.git('add', name)
        self.git('-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
                 'commit', '-qm', message)
        return self.git('rev-parse', 'HEAD')

    def init_repo_history(self):
        self.git('init', '-q', '-b', 'main')
        base = self.commit_file('README.md', 'initial\n', 'base')
        intermediate = self.commit_file('integration_test/bots_native_test.dart',
                                        'void main() {}\n', 'cancelled bots push')
        head = self.commit_file('docs/features/conversation.md', 'docs\n', 'docs only push')
        return base, intermediate, head

    def fake_response(self, payload):
        raw = payload if isinstance(payload, bytes) else json.dumps(payload).encode('utf-8')
        return contextlib.closing(io.BytesIO(raw))

    def test_resolve_base_ref_uses_last_successful_main_push_ancestor(self):
        base, intermediate, _ = self.init_repo_history()
        captured = {}

        def opener(request, timeout=None):
            captured['url'] = request.full_url
            captured['auth'] = request.get_header('Authorization')
            captured['timeout'] = timeout
            return self.fake_response({
                'workflow_runs': [{
                    'id': 42,
                    'status': 'completed',
                    'conclusion': 'success',
                    'event': 'push',
                    'head_branch': 'main',
                    'head_sha': base,
                }],
            })

        resolved, source = impact.resolve_base_ref(
            self.root,
            intermediate,
            event_name='push',
            ref='refs/heads/main',
            repository='tarkilhk/Wing',
            token='secret-token',
            opener=opener,
        )
        self.assertEqual(resolved, base)
        self.assertEqual(source, 'last successful main push run')
        self.assertEqual(
            captured['url'],
            'https://api.github.com/repos/tarkilhk/Wing/actions/workflows/'
            'native-impact.yml/runs?branch=main&event=push&status=success&per_page=10',
        )
        self.assertEqual(captured['auth'], 'Bearer secret-token')
        # Diffing against the last successful ancestor still catches the
        # intermediate cancelled bots push even though HEAD only changed docs.
        paths, _ = impact.changed_paths(self.root, resolved)
        self.assertIn('integration_test/bots_native_test.dart', paths)
        selected, _ = impact.select(self.root, paths)
        self.assertEqual(set(selected), {'bots'})

    def test_resolve_base_ref_skips_non_ancestor_and_falls_back_safely(self):
        base, intermediate, head = self.init_repo_history()
        # Create a side commit that is NOT an ancestor of main HEAD.
        self.git('checkout', '-qb', 'rewritten', base)
        non_ancestor = self.commit_file('lib/side.dart', 'const side = 1;\n', 'side')
        self.git('checkout', '-q', 'main')
        self.assertEqual(self.git('rev-parse', 'HEAD'), head)

        def run_entry(sha, *, run_id=100, status='completed', conclusion='success',
                      event='push', branch='main'):
            return {
                'id': run_id,
                'status': status,
                'conclusion': conclusion,
                'event': event,
                'head_branch': branch,
                'head_sha': sha,
            }

        # When a newer run is not an ancestor but an older run is, pick the ancestor.
        resolved, source = impact.resolve_base_ref(
            self.root,
            intermediate,
            event_name='push',
            ref='refs/heads/main',
            repository='tarkilhk/Wing',
            opener=lambda request, timeout=None: self.fake_response({
                'workflow_runs': [run_entry(non_ancestor, run_id=2), run_entry(base, run_id=1)],
            }),
        )
        self.assertEqual(resolved, base)
        self.assertEqual(source, 'last successful main push run')

        # Non-ancestor only, unknown SHA, empty list, non-matching runs, current run,
        # and API/JSON errors all fall back cleanly to github.event.before.
        fallback_cases = [
            ('non-ancestor', lambda req, timeout=None: self.fake_response(
                {'workflow_runs': [run_entry(non_ancestor)]})),
            ('missing sha', lambda req, timeout=None: self.fake_response(
                {'workflow_runs': [run_entry('f' * 40)]})),
            ('empty runs', lambda req, timeout=None: self.fake_response({'workflow_runs': []})),
            ('wrong state/event/branch/self', lambda req, timeout=None: self.fake_response({
                'workflow_runs': [
                    run_entry(base, status='in_progress'),
                    run_entry(base, conclusion='failure'),
                    run_entry(base, event='pull_request'),
                    run_entry(base, branch='other'),
                    run_entry(base, run_id=999),
                ],
            })),
            ('url error', lambda req, timeout=None: (_ for _ in ()).throw(
                urllib.error.URLError('network down'))),
            ('http error', lambda req, timeout=None: (_ for _ in ()).throw(
                urllib.error.HTTPError(req.full_url, 403, 'Forbidden', {}, None))),
            ('timeout', lambda req, timeout=None: (_ for _ in ()).throw(TimeoutError('timed out'))),
            ('bad json', lambda req, timeout=None: self.fake_response(b'{not-json')),
            ('bad payload', lambda req, timeout=None: self.fake_response({'workflow_runs': 'oops'})),
        ]
        for label, opener in fallback_cases:
            with self.subTest(case=label):
                resolved, source = impact.resolve_base_ref(
                    self.root,
                    intermediate,
                    event_name='push',
                    ref='refs/heads/main',
                    repository='tarkilhk/Wing',
                    current_run_id='999',
                    opener=opener,
                )
                self.assertEqual(resolved, intermediate)
                self.assertTrue(source.startswith('fallback'), source)

        # If fallback itself is unavailable (e.g. all-zeros before SHA), plan runs all families.
        resolved, _ = impact.resolve_base_ref(
            self.root,
            '0' * 40,
            event_name='push',
            ref='refs/heads/main',
            repository='tarkilhk/Wing',
            opener=lambda req, timeout=None: self.fake_response({'workflow_runs': []}),
        )
        self.assertEqual(resolved, '0' * 40)
        self.assertEqual(set(impact.plan(self.root, resolved)['families']), set(impact.FAMILIES))

    def test_resolve_base_ref_preserves_pull_request_and_non_main_events(self):
        called = False

        def unexpected(*args, **kwargs):
            nonlocal called
            called = True
            raise AssertionError('API must not be queried for non-main-push events')

        for event_name, ref in (
            ('pull_request', 'refs/pull/12/merge'),
            ('pull_request', 'refs/heads/main'),
            ('push', 'refs/heads/feature'),
            ('', ''),
        ):
            with self.subTest(event_name=event_name, ref=ref):
                resolved, source = impact.resolve_base_ref(
                    self.root,
                    'abc1234',
                    event_name=event_name,
                    ref=ref,
                    repository='tarkilhk/Wing',
                    opener=unexpected,
                )
                self.assertEqual(resolved, 'abc1234')
                self.assertEqual(source, 'event base')
                self.assertFalse(called)

    def test_matrix_cli_resolves_push_base_and_records_selection_metadata(self):
        output = self.root / 'out'
        summary = self.root / 'summary.md'
        gh_output = self.root / 'github-output.txt'
        with patch.object(sys, 'argv', ['nightly', '--matrix', '--changed-since', 'before-sha',
                                        '--resolve-push-base', '--output', str(output)]), \
             patch.dict(os.environ, {
                 'GITHUB_EVENT_NAME': 'push',
                 'GITHUB_REF': 'refs/heads/main',
                 'GITHUB_REPOSITORY': 'tarkilhk/Wing',
                 'GITHUB_TOKEN': 'tok',
                 'GITHUB_RUN_ID': '77',
                 'GITHUB_OUTPUT': str(gh_output),
                 'GITHUB_STEP_SUMMARY': str(summary),
             }), \
             patch.object(nightly, 'resolve_base_ref',
                          return_value=('resolved-sha', 'last successful main push run')) as resolver, \
             patch.object(nightly, 'impact_plan',
                          return_value={'families': ['bots'], 'reasons': {'bots': {'a': 'b'}},
                                        'omitted': {}, 'changed': ['a']}) as planner, \
             contextlib.redirect_stdout(io.StringIO()) as stdout, \
             contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(nightly.main(), 0)
        resolver.assert_called_once()
        self.assertEqual(resolver.call_args.args[1], 'before-sha')
        self.assertEqual(resolver.call_args.kwargs['event_name'], 'push')
        self.assertEqual(resolver.call_args.kwargs['ref'], 'refs/heads/main')
        self.assertEqual(resolver.call_args.kwargs['repository'], 'tarkilhk/Wing')
        self.assertEqual(resolver.call_args.kwargs['token'], 'tok')
        self.assertEqual(resolver.call_args.kwargs['current_run_id'], '77')
        planner.assert_called_once_with(nightly.ROOT, 'resolved-sha')
        self.assertEqual(json.loads(stdout.getvalue()), ['bots'])
        selection = json.loads((output / 'selection.json').read_text())
        self.assertEqual(selection['base'], 'resolved-sha')
        self.assertEqual(selection['base_source'], 'last successful main push run')
        self.assertIn('`resolved-sha` (last successful main push run)', summary.read_text())

    def test_native_impact_workflow_contract(self):
        root = Path(__file__).resolve().parents[2]
        workflow = (root / '.github/workflows/native-impact.yml').read_text()

        def section(name):
            lines = workflow.splitlines()
            start = next(i for i, line in enumerate(lines) if line == f'{name}:')
            body = []
            for line in lines[start + 1:]:
                if line and not line.startswith(' '):
                    break
                body.append(line)
            return '\n'.join(body)

        permissions = section('permissions')
        self.assertIn('  contents: read', permissions)
        self.assertIn('  actions: read', permissions)

        concurrency = section('concurrency')
        self.assertIn('  group: native-impact-${{ github.event.pull_request.number || github.ref }}', concurrency)
        self.assertIn('  cancel-in-progress: true', concurrency)
        self.assertNotIn('github.run_id', concurrency)

        self.assertIn(
            "    if: github.event_name != 'pull_request' || "
            "github.event.pull_request.user.login != 'dependabot[bot]'",
            workflow,
        )
        self.assertIn(
            "    if: always() && (github.event_name != 'pull_request' || "
            "github.event.pull_request.user.login != 'dependabot[bot]')",
            workflow,
        )
        self.assertIn('          GITHUB_TOKEN: ${{ github.token }}', workflow)
        self.assertIn('          NATIVE_BASE_REF: ${{ github.event.pull_request.base.sha || github.event.before }}', workflow)
        self.assertIn(
            '        run: python3 scripts/test_nightly_native.py --matrix '
            '--changed-since "$NATIVE_BASE_REF" --resolve-push-base --exclude-families journeys',
            workflow,
        )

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
