"""Ownership, credential isolation and completion guards for live acceptance."""
import io
import json
import os
import signal
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from scripts import test_vanilla_hermes as runner
from scripts import test_existing_hermes_next as existing_runner
from scripts.tests.test_journey_runner import events


class HermesV1ProductionOwnership(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='wing-v1-receipts-')
        self.addCleanup(self.directory.cleanup)
        self.output = Path(self.directory.name)
        self.nonce = 'wing-qa-owned-v1'

    def write(self, kind, **changes):
        receipt = {'nonce': self.nonce, 'kind': kind, 'profile': self.nonce,
                   'cleanup': 'confirmed absent', **changes}
        (self.output / f'wing-prod-owned-{self.nonce}-{kind}.json').write_text(json.dumps(receipt))

    def validate(self, suite, cases, profiles=None):
        existing_runner.validate_v1_manifests(
            self.output, self.nonce, suite, cases, profiles or [self.nonce])

    def test_worktree_profile_retained_until_chat_and_files_are_both_clean(self):
        self.write('v1-worktrees-chat')
        with self.assertRaises(AssertionError):
            self.validate('v1-worktrees', ['HERMES_V1_WORKTREES'])
        self.write('v1-worktrees-files', cleanup='unconfirmed')
        with self.assertRaises(AssertionError):
            self.validate('v1-worktrees', ['HERMES_V1_WORKTREES'])
        self.write('v1-worktrees-files')
        self.validate('v1-worktrees', ['HERMES_V1_WORKTREES'])

    def test_a_different_profile_cannot_satisfy_plugin_cleanup(self):
        self.write('v1-plugin-mcp', profile='default')
        with self.assertRaises(AssertionError):
            self.validate('v1-admin', ['HERMES_V1_PLUGIN_MCP'])
        self.write('v1-plugin-mcp')
        self.validate('v1-admin', ['HERMES_V1_PLUGIN_MCP'])

    def test_membership_cleanup_accounts_for_the_third_profile(self):
        profiles = [self.nonce + suffix for suffix in ('-a', '-b', '-c')]
        self.write('membership', profiles=profiles[:2], room_id=self.nonce + '-membership')
        with self.assertRaises(AssertionError):
            self.validate('v1-groups', ['HERMES_V1_GROUP_MEMBERSHIP'], profiles)
        self.write('membership', profiles=profiles, room_id=self.nonce + '-membership')
        self.validate('v1-groups', ['HERMES_V1_GROUP_MEMBERSHIP'], profiles)

    def test_unexpected_resource_receipt_prevents_profile_deletion(self):
        self.write('v1-reconnect')
        self.write('v1-inbox', cleanup='still running')
        with self.assertRaises(AssertionError):
            self.validate('v1-sessions', ['HERMES_V1_RECONNECT'])


class ProductionRequestEvidence(unittest.TestCase):
    def exercise_setup(self, failure=None):
        """Drive real runner setup/cleanup through a fake HTTP transport only."""
        directory = tempfile.TemporaryDirectory(prefix='wing-prod-requests-')
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        output = root / 'evidence'
        secret = 'synthetic-credential-must-stay-private'
        login = root / 'login.json'
        login.write_text(json.dumps(dict(provider='basic', username=secret, password=secret)))
        calls = []
        profiles = {'default'}

        class Response(io.BytesIO):
            status = 200

            def read(self, *args):
                if failure == 'body' and getattr(self, 'creation', False):
                    raise TimeoutError(secret)
                return super().read(*args)

        def open_request(request, *, timeout):
            method = request.get_method()
            path = existing_runner.urlsplit(request.full_url).path
            # A durable start record must already exist if this call hangs or
            # the runner is interrupted before the transport returns headers.
            current = json.loads((output / 'requests.jsonl').read_text().splitlines()[-1])
            self.assertEqual((current['event'], current['method'], current['endpoint']),
                             ('started', method, path))
            calls.append((method, path, timeout))
            value = {}
            creation = method == 'POST' and path == '/api/profiles'
            if creation:
                profiles.add(json.loads(request.data)['name'])
                if failure == 'headers':
                    raise TimeoutError(secret)
                value = {'model_set': True}
            elif path == '/auth/password-login':
                value = {'token': secret}
            elif path == '/api/health':
                value = {'commit': 'a' * 40, 'version': '1.0.0'}
            elif path == '/api/profiles':
                value = {'profiles': [{'name': name} for name in sorted(profiles)]}
            elif path == '/api/model/info':
                value = {'provider': 'fixture', 'model': 'fixture-model'}
            elif method == 'DELETE':
                profiles.remove(path.rsplit('/', 1)[-1])
            else:
                self.fail('Unexpected setup request: ' + method + ' ' + path)
            response = Response(json.dumps(value).encode())
            response.creation = creation
            return response

        arguments = ['test_existing_hermes_next.py', '--url', 'https://example.invalid',
                     '--login-file', str(login), '--output', str(output), '--suite', 'v1-sessions']
        with patch.object(sys, 'argv', arguments), \
             patch.object(existing_runner.urllib.request, 'build_opener') as transport, \
             patch.object(existing_runner, 'fingerprint', return_value='stable'), \
             patch.object(existing_runner.subprocess, 'check_output', return_value='b' * 40), \
             patch.object(existing_runner, 'Runner') as android_runner, \
             patch.object(existing_runner.android, 'owned_emulator') as emulator, \
             patch('builtins.print'):
            transport.return_value.open.side_effect = open_request
            android_runner.return_value.steps = []
            android_runner.return_value.build.side_effect = RuntimeError('Stop before Android')
            with self.assertRaises(SystemExit):
                existing_runner.main()
        emulator.assert_not_called()
        journal = (output / 'requests.jsonl').read_text()
        self.assertNotIn(secret, journal)
        self.assertNotIn('?profile=', journal)
        self.assertNotIn(secret, (output / 'receipt.json').read_text())
        self.assertEqual(profiles, {'default'}, 'Server-created profile must still be cleaned after response loss')
        self.assertEqual(json.loads((output / 'receipt.json').read_text())['profile_cleanup'], 'confirmed-absent')
        return [json.loads(line) for line in journal.splitlines()], calls, android_runner.return_value

    def test_profile_provisioning_budget_does_not_expand_reads_or_cleanup(self):
        journal, calls, android_runner = self.exercise_setup()
        self.assertEqual([timeout for method, path, timeout in calls
                          if method == 'POST' and path == '/api/profiles'], [150])
        self.assertTrue(all(timeout == 60 for method, path, timeout in calls
                            if (method, path) != ('POST', '/api/profiles')))
        android_runner.build.assert_called_once()
        for request in {row['request'] for row in journal}:
            events = [row['event'] for row in journal if row['request'] == request]
            self.assertEqual(events, ['started', 'headers', 'complete'])
        self.assertTrue(all(isinstance(row['elapsed_ms'], int) and row['elapsed_ms'] >= 0
                            for row in journal))

    def test_failed_headers_and_body_leave_distinct_evidence_without_retrying_mutation(self):
        for phase in ('headers', 'body'):
            with self.subTest(phase=phase):
                journal, calls, android_runner = self.exercise_setup(phase)
                self.assertEqual(sum(method == 'POST' and path == '/api/profiles'
                                     for method, path, _ in calls), 1)
                android_runner.build.assert_not_called()
                failures = [row for row in journal if row['event'] == 'failed']
                self.assertEqual(len(failures), 1)
                self.assertEqual((failures[0]['endpoint'], failures[0]['phase'],
                                  failures[0]['error_type']),
                                 ('/api/profiles', phase, 'TimeoutError'))
                creation = [row['event'] for row in journal
                            if row['request'] == failures[0]['request']]
                self.assertEqual(creation, ['started', 'failed'] if phase == 'headers'
                                 else ['started', 'headers', 'failed'])


class VanillaSourceAdmission(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='wing-source-guard-')
        self.addCleanup(self.directory.cleanup)
        self.source = Path(self.directory.name)
        (self.source / '.venv/bin').mkdir(parents=True)
        (self.source / '.venv/bin/python').symlink_to(sys.executable)
        (self.source / '.gitignore').write_text('.venv/\n.env\n')
        (self.source / 'stock.py').write_text('value = 1\n')
        self.git('init', '-q')
        self.git('add', '.')
        self.git('-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
                 'commit', '-qm', 'stock fixture')
        self.revision = self.git('rev-parse', 'HEAD').strip()

    def git(self, *arguments):
        return subprocess.check_output(['git', *arguments], cwd=self.source,
                                       text=True, stderr=subprocess.PIPE)

    def test_clean_current_prepared_source_is_admitted(self):
        with patch.object(runner, 'current_upstream_revision', return_value=self.revision):
            self.assertEqual(runner.validate_source(self.source), self.revision)

    def test_stale_revision_is_rejected_before_backend_start(self):
        with patch.object(runner, 'current_upstream_revision', return_value='a' * 40):
            with self.assertRaises(ValueError):
                runner.validate_source(self.source)

    def test_stale_source_cannot_allocate_emulator_or_backend(self):
        with tempfile.TemporaryDirectory() as output, \
             patch.object(runner, 'current_upstream_revision', return_value='b' * 40), \
             patch.object(runner, 'fingerprint', return_value='stable'), \
             patch.object(runner.android, 'owned_emulator') as emulator, \
             patch.object(runner, 'owned_backend') as backend:
            result = runner.run(self.source, Path(output))
        self.assertFalse(result['passed'])
        self.assertEqual(result['failed_stage'], 'source validation')
        self.assertEqual(result['error_type'], runner.UpstreamAdvanced.__name__)
        self.assertEqual(result['prepared_hermes_revision'], self.revision)
        self.assertEqual(result['upstream_revision'], 'b' * 40)
        self.assertIn(self.revision, result['error'])
        self.assertIn('b' * 40, result['error'])
        emulator.assert_not_called()
        backend.assert_not_called()

    def test_modified_backend_code_is_rejected(self):
        (self.source / 'stock.py').write_text('value = 2\n')
        with self.assertRaises(ValueError):
            runner.checkout_revision(self.source)

    def test_untracked_backend_extension_is_rejected(self):
        (self.source / 'extension.py').write_text('value = 2\n')
        with self.assertRaises(ValueError):
            runner.checkout_revision(self.source)

    def test_ignored_project_credentials_are_rejected(self):
        (self.source / '.env').write_text('UNKNOWN_PROVIDER_SECRET=do-not-load\n')
        self.assertEqual(self.git('status', '--porcelain'), '')
        with self.assertRaises(ValueError):
            runner.checkout_revision(self.source)

    def test_checkout_subdirectory_cannot_redirect_bootstrap(self):
        nested = self.source / 'nested'
        nested.mkdir()
        with self.assertRaises(ValueError):
            runner.checkout_revision(nested)


class VanillaCiPreparation(unittest.TestCase):
    def test_upstream_preparation_uses_official_git_and_stock_pm_in_owned_storage(self):
        with tempfile.TemporaryDirectory() as directory, \
             patch.object(runner.subprocess, 'Popen') as process, \
             patch.object(runner, 'stop_process_group') as stop, \
             patch.dict(os.environ, {'UNKNOWN_PROVIDER_TOKEN': 'private', 'PYTHONPATH': '/local'}):
            process.return_value.wait.return_value = 0
            temporary = Path(directory)
            source = runner.prepare_current_source(temporary, temporary / 'prepare.log')
        clone, build = process.call_args_list
        self.assertEqual(clone.args[0][-2:], [runner.UPSTREAM, str(source)])
        self.assertIn('main', clone.args[0])
        self.assertEqual(clone.kwargs['env']['GIT_CONFIG_GLOBAL'], os.devnull)
        self.assertEqual(build.args[0],
                         [sys.executable, '-m', 'pm.build_env', '--source', '.', '--out', '.venv', '--extra', 'web'])
        self.assertEqual(build.kwargs['cwd'], source)
        self.assertEqual(build.kwargs['env']['HERMES_HOME'], str(temporary / 'hermes'))
        self.assertNotIn('UNKNOWN_PROVIDER_TOKEN', build.kwargs['env'])
        self.assertNotIn('PYTHONPATH', build.kwargs['env'])
        self.assertEqual(stop.call_count, 2)

    def exercise(self, outcomes, expected_attempts, *, changed=False):
        preparations = []

        def prepare(directory, log):
            self.assertTrue(directory.is_dir())
            self.assertTrue(log.parent.is_dir())
            preparations.append(directory)
            return directory / 'source'

        def run(source, output):
            self.assertEqual(source.parent, preparations[-1])
            result = {'source_before': 'stable', 'source_after': 'stable', **next(outcomes)}
            (output / 'receipt.json').write_text(json.dumps(result))
            return result

        with tempfile.TemporaryDirectory() as directory, \
             patch.object(runner, 'prepare_current_source', side_effect=prepare), \
             patch.object(runner, 'run', side_effect=run), \
             patch.object(runner, 'fingerprint', side_effect=lambda: (
                 'modified' if changed and preparations else 'stable')):
            output = Path(directory) / 'proof'
            result = runner.run_current_in_ci(output)
            for attempt in result['attempts']:
                self.assertEqual(json.loads((output / attempt['receipt']).read_text()), attempt['verdict'])
            self.assertEqual(json.loads((output / 'receipt.json').read_text()), result)
        self.assertEqual(len(set(preparations)), expected_attempts)
        self.assertFalse(any(directory.exists() for directory in preparations))
        return result

    def test_upstream_advance_reprepares_once_and_retains_both_receipts(self):
        stale = {'passed': False, 'error_type': runner.UpstreamAdvanced.__name__,
                 'failed_stage': 'source validation', 'prepared_hermes_revision': 'a' * 40,
                 'upstream_revision': 'b' * 40}
        passed = {'passed': True, 'hermes_revision': 'b' * 40}
        verdict = self.exercise(iter([stale, passed]), 2)
        self.assertTrue(verdict['passed'])
        self.assertEqual(verdict['hermes_revision'], 'b' * 40)
        self.assertEqual(verdict['attempts'][0]['verdict']['prepared_hermes_revision'], 'a' * 40)
        self.assertFalse(self.exercise(iter([stale, stale]), 2)['passed'])

    def test_real_failures_and_changed_wing_input_do_not_get_reprepared(self):
        for stage in ('source validation', 'Android journeys'):
            with self.subTest(stage=stage):
                failed = {'passed': False, 'error_type': 'PreconditionError', 'failed_stage': stage}
                self.assertFalse(self.exercise(iter([failed]), 1)['passed'])
        verdict = self.exercise(iter([]), 1, changed=True)
        self.assertFalse(verdict['passed'])
        self.assertTrue(verdict['source_changed'])


class VanillaEnvironmentAndVerdict(unittest.TestCase):
    def test_inherited_build_flavors_cannot_change_the_owned_qa_package(self):
        inherited = {'ORG_GRADLE_PROJECT_' + key: 'true' for key in
                     ('nativeShareQa', 'wingDevelopment', 'performanceQa')}
        inherited['ORG_GRADLE_PROJECT_notificationQa'] = 'false'
        inherited['ANDROID_HOME'] = '/sdk'
        selected = runner.flutter_environment(inherited)
        self.assertEqual(selected['ORG_GRADLE_PROJECT_notificationQa'], 'true')
        self.assertEqual(selected['ANDROID_HOME'], '/sdk')
        for key in ('nativeShareQa', 'wingDevelopment', 'performanceQa'):
            self.assertEqual(selected['ORG_GRADLE_PROJECT_' + key], 'false')

    def test_unknown_credentials_and_process_injection_never_reach_backend(self):
        inherited = {
            'HOME': '/real/user', 'HERMES_HOME': '/real/hermes',
            'NEW_VENDOR_TOKEN': 'secret', 'OPENAI_API_KEY': 'secret',
            'PYTHONPATH': '/untrusted', 'LD_PRELOAD': '/untrusted/library',
            'HERMES_ENABLE_PROJECT_PLUGINS': '1', 'HTTPS_PROXY': 'http://secret@proxy',
            'LANG': 'C.UTF-8', 'SSL_CERT_FILE': '/public/ca.pem',
        }
        env = runner.backend_environment(Path('/stock'), Path('/owned'), inherited)
        self.assertNotIn('secret', json.dumps(env))
        self.assertNotIn('untrusted', json.dumps(env))
        self.assertFalse(set(inherited).difference({'HOME', 'HERMES_HOME', 'LANG', 'SSL_CERT_FILE'}) & set(env))
        self.assertEqual(env['HOME'], '/owned/user')
        self.assertEqual(env['HERMES_HOME'], '/owned/hermes')
        self.assertEqual(env['SSL_CERT_FILE'], '/public/ca.pem')

    def test_both_exact_completed_journeys_pass(self):
        self.assertTrue(runner.journey_verdict(events(runner.EXPECTED), 0)['passed'])

    def test_each_missing_or_skipped_live_journey_fails(self):
        for name in runner.EXPECTED:
            for field in ('skipped', 'omitted'):
                with self.subTest(name=name, field=field):
                    self.assertFalse(runner.journey_verdict(events(runner.EXPECTED, **{field: name}), 0)['passed'])

    def test_an_extra_passing_journey_cannot_expand_mutation_scope(self):
        result = runner.journey_verdict(events(runner.EXPECTED | {'unapproved workflow'}), 0)
        self.assertFalse(result['passed'])
        self.assertEqual(result['unexpected'], ['unapproved workflow'])

    def test_interrupted_or_nonzero_exit_cannot_pass(self):
        lines = events(runner.EXPECTED)
        self.assertFalse(runner.journey_verdict(lines[:-1], 0)['passed'])
        self.assertFalse(runner.journey_verdict(lines, 1)['passed'])

    def test_backend_request_cannot_target_external_address(self):
        for path in ('https://example.invalid/', '//example.invalid/'):
            with self.subTest(path=path), self.assertRaises(ValueError):
                runner.local_request(12345, path)


# This tiny server tests process/socket ownership, not Hermes interoperability.
# The production runner still starts its standard CLI and creates profiles over
# HTTP. Native acceptance uses only the independently verified upstream checkout.
FAKE_STOCK_CLI = '''
import http.server, json, os, pathlib, sys
assert sys.argv[1:] == ["gateway", "run"], "Must launch the canonical gateway"
assert os.environ.get('HERMES_DISABLE_LAZY_INSTALLS') == '1'
home = pathlib.Path(os.environ['HERMES_HOME'])
config = json.loads((home / 'config.yaml').read_text())
assert config['webapp']['host'] == '127.0.0.1'
assert config['webapp']['public_url'] == 'http://wing-ci.test'
auth = config['dashboard']['basic_auth']
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        assert self.path == '/api/health'
        self.send_response(200); self.end_headers()
        self.wfile.write(b'{"status":"ok"}')
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.path == '/auth/password-login':
            assert body == dict(provider='basic', **auth)
            self.send_response(200)
            self.send_header('Set-Cookie', 'hermes_session_at=synthetic-local-token; Path=/')
        else:
            assert self.path == '/api/profiles'
            assert self.headers['Cookie'] == 'hermes_session_at=synthetic-local-token'
            assert body['no_skills'] is True and set(body) == {'name', 'no_skills'}
            (home / body['name']).write_text('owned profile')
            self.send_response(200)
        self.end_headers(); self.wfile.write(b'{}')
server = http.server.HTTPServer(('127.0.0.1', config['webapp']['port']), Handler)
server.serve_forever()
'''



class BackendOwnership(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='wing-backend-guard-')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.source = self.root / 'stock'
        (self.source / '.venv/bin').mkdir(parents=True)
        (self.source / '.venv/bin/python').symlink_to(sys.executable)
        (self.source / 'hermes_cli').mkdir()
        (self.source / 'hermes_cli/__init__.py').touch()
        (self.source / 'hermes_cli/main.py').write_text(FAKE_STOCK_CLI)
        self.output = self.root / 'evidence'
        self.output.mkdir()

    def test_owned_profiles_process_and_home_retire_after_caller_failure(self):
        with self.assertRaisesRegex(RuntimeError, 'journey failed'):
            with runner.owned_backend(self.source, self.output, startup_timeout=5) as backend:
                home = Path(backend['temporary_home'])
                defines = Path(backend['defines_file'])
                credentials = json.loads(defines.read_text())
                self.assertEqual(defines.stat().st_mode & 0o777, 0o600)
                self.assertEqual(credentials['HERMES_TEST_PORT'], backend['port'])
                self.assertNotIn(credentials['HERMES_TEST_PASSWORD'], json.dumps(backend))
                self.assertEqual({p.name for p in home.glob('android-qa-*')}, set(runner.PROFILES))
                self.assertEqual(runner.local_request(backend['port'], '/api/health'), '{"status":"ok"}')
                raise RuntimeError('journey failed')
        self.assertFalse(home.exists())
        self.assertFalse(defines.exists())
        with self.assertRaises(ProcessLookupError):
            os.kill(backend['pid'], 0)
        self.assertEqual((self.output / 'backend.log').stat().st_mode & 0o777, 0o600)

    def test_backend_exit_during_startup_is_not_a_ready_server(self):
        (self.source / 'hermes_cli/main.py').write_text('raise SystemExit(7)\n')
        with self.assertRaisesRegex(RuntimeError, 'exited during startup'):
            with runner.owned_backend(self.source, self.output, startup_timeout=5):
                self.fail('Startup failure must never yield a backend')

    def test_termination_signal_unwinds_backend_ownership(self):
        previous = signal.getsignal(signal.SIGTERM)
        with runner.cleanup_signals():
            with self.assertRaises(runner.RunInterrupted):
                with runner.owned_backend(self.source, self.output, startup_timeout=5) as backend:
                    os.kill(os.getpid(), signal.SIGTERM)
        self.assertEqual(signal.getsignal(signal.SIGTERM), previous)
        self.assertFalse(Path(backend['temporary_home']).exists())
        with self.assertRaises(ProcessLookupError):
            os.kill(backend['pid'], 0)

    def test_full_runner_removes_its_forward_and_backend_after_flutter_failure(self):
        commands = []

        def device(serial, *args):
            commands.append((serial, args))
            return ''

        real_popen = subprocess.Popen

        def start(command, **kwargs):
            if command[0] == 'flutter':
                raise OSError('synthetic-local-token must not enter the receipt')
            return real_popen(command, **kwargs)

        with patch.object(runner, 'validate_source', return_value='a' * 40), \
             patch.object(runner, 'fingerprint', return_value='stable'), \
             patch.object(runner.android, 'require_emulator'), \
             patch.object(runner.android, 'device', side_effect=device), \
             patch.object(runner.android, 'capture_failure') as capture, \
             patch.object(runner.subprocess, 'Popen', side_effect=start):
            result = runner.run(self.source, self.output, 'emulator-5562')
        capture.assert_called_once_with('emulator-5562', self.output)
        self.assertFalse(result['passed'])
        self.assertTrue(result['backend_cleaned'])
        self.assertNotIn('synthetic-local-token', json.dumps(result))
        endpoint = f'tcp:{result["backend"]["port"]}'
        self.assertIn(('emulator-5562', ('reverse', '--remove', endpoint)), commands)
        self.assertIn(('emulator-5562', ('shell', 'am', 'force-stop', runner.PACKAGE)), commands)
        with self.assertRaises(ProcessLookupError):
            os.kill(result['backend']['pid'], 0)


if __name__ == '__main__':
    unittest.main()
