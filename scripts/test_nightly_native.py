#!/usr/bin/env python3
"""Run one nightly Android family on an owned, disposable API 36 emulator.

Each matrix entry runs regardless of failures in other families. Existing native
drivers own behavioral verdicts; direct Flutter suites require exact test names.
No physical device, existing backend or production package is accepted.
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from scripts.test import fingerprint, stop_process_group  # noqa: E402
from scripts.test_journeys import export_journey_frames, verdict  # noqa: E402
from scripts.test_vanilla_hermes import RunInterrupted, cleanup_signals  # noqa: E402
from scripts.test_native_bots import input_view_visible  # noqa: E402
from tools.qa import run_notification_gate as android  # noqa: E402
from scripts.native_impact import FAMILIES, plan as impact_plan, resolve_base_ref  # noqa: E402

DEV = 'com.tarkilhk.wing.dev'
QA = 'com.tarkilhk.wing.notificationqa'
SHARED_APK_SPECS = (
    {
        'name': 'dev-bootstrap.apk',
        'target': 'integration_test/file_transfer_native_test.dart',
        'qa': False,
        'defines': (),
        'native_share_qa': 'false',
        'families': frozenset({
            'backup', 'bots', 'file-transfer', 'voice',
            'recents', 'recents-code', 'recents-events', 'recents-momentum',
            'platform-plugins', 'scheduled-tasks', 'administration',
            'health-entry', 'transcript-expansion',
        }),
    },
    {
        'name': 'notification-revamp-qa.apk',
        'target': 'integration_test/notification_revamp_device.dart',
        'qa': True,
        'defines': (),
        'native_share_qa': 'false',
        'families': frozenset({
            'notification-actions', 'notification-restore', 'notification-counts',
        }),
    },
)


def needed_shared_apks(families) -> list[dict]:
    """Select shared APKs reused by at least two selected native families."""
    selected = set(families)
    return [spec for spec in SHARED_APK_SPECS if len(selected & spec['families']) >= 2]


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def keytool_path(env=None) -> str:
    """Resolve keytool from JAVA_HOME when configured, else PATH."""
    mapping = os.environ if env is None else env
    java_home = mapping.get('JAVA_HOME', '').strip()
    if java_home:
        candidate = Path(java_home) / 'bin' / 'keytool'
        if candidate.is_file():
            return str(candidate)
    return 'keytool'


def create_debug_keystore(path: Path, env=None) -> Path:
    """Create an ephemeral Android debug keystore with standard debug credentials."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        path.unlink()
    subprocess.run([
        keytool_path(env), '-genkeypair', '-noprompt',
        '-keystore', str(path),
        '-storepass', 'android',
        '-alias', 'AndroidDebugKey',
        '-keypass', 'android',
        '-keyalg', 'RSA',
        '-keysize', '2048',
        '-validity', '30',
        '-dname', 'CN=Android Debug,O=Android,C=US',
    ], check=True, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return path


def build_shared_apks(output_dir: Path, families) -> dict:
    """Build shared x64 debug APKs once and write a source-bound manifest."""
    specs = needed_shared_apks(families)
    output_dir.mkdir(parents=True, exist_ok=True)
    source_before = fingerprint()
    manifest = {'schema': 1, 'source_fingerprint': source_before, 'apks': []}
    if not specs:
        (output_dir / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
        return manifest
    runner = Runner(output_dir / 'build-logs')
    (output_dir / 'build-logs').mkdir(parents=True, exist_ok=True)
    # Downstream matrix runners invoke `flutter test --no-uninstall`, which
    # rebuilds and upgrades the installed debug package in-place. Generate and
    # share an explicit run-scoped debug keystore via `wingDebugKeystore` so
    # every runner signs with the same certificate regardless of AGP's default
    # keystore directory, avoiding signature-mismatch uninstalls that wipe `-g`
    # runtime permissions.
    keystore_dest = (output_dir / 'debug.keystore').resolve()
    create_debug_keystore(keystore_dest, runner.environment)
    runner.environment['ORG_GRADLE_PROJECT_wingDebugKeystore'] = str(keystore_dest)
    built_apk = ROOT / 'build/app/outputs/flutter-apk/app-debug.apk'
    for spec in specs:
        runner.environment['ORG_GRADLE_PROJECT_nativeShareQa'] = spec['native_share_qa']
        runner.build(spec['target'], qa=spec['qa'], defines=spec['defines'])
        destination = output_dir / spec['name']
        shutil.copyfile(built_apk, destination)
        manifest['apks'].append({
            'name': spec['name'],
            'target': spec['target'],
            'qa': spec['qa'],
            'defines': list(spec['defines']),
            'native_share_qa': spec['native_share_qa'],
            'sha256': sha256_file(destination),
        })
    manifest['debug_keystore'] = {
        'name': keystore_dest.name,
        'sha256': sha256_file(keystore_dest),
    }
    if fingerprint() != source_before:
        raise RuntimeError('Sources changed while building shared native APKs')
    (output_dir / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    return manifest


def resolve_prebuilt_debug_keystore(prebuilt_dir: Path, source_fingerprint: str) -> Path:
    """Verify and return the run-scoped debug keystore matching prebuilt APKs."""
    manifest_path = prebuilt_dir / 'manifest.json'
    manifest = json.loads(manifest_path.read_text())
    if manifest.get('schema') != 1 or manifest.get('source_fingerprint') != source_fingerprint:
        raise ValueError('Prebuilt native APK manifest does not match current source fingerprint')
    entry = manifest.get('debug_keystore')
    if not isinstance(entry, dict) or not entry.get('name') or not entry.get('sha256'):
        raise ValueError('Prebuilt native APK manifest is missing debug_keystore metadata')
    source = prebuilt_dir / entry['name']
    if not source.is_file():
        raise FileNotFoundError(f'Missing prebuilt debug keystore declared in manifest: {source}')
    if sha256_file(source) != entry['sha256']:
        raise ValueError(f'Prebuilt debug keystore checksum mismatch: {source}')
    return source.resolve()


def resolve_prebuilt_apk(prebuilt_dir: Path | None, source_fingerprint: str,
                         target: str, *, qa: bool, defines: tuple[str, ...],
                         native_share_qa: str) -> Path | None:
    """Return a verified prebuilt APK matching exact build inputs and source."""
    if prebuilt_dir is None:
        return None
    manifest_path = prebuilt_dir / 'manifest.json'
    if not manifest_path.is_file():
        return None
    manifest = json.loads(manifest_path.read_text())
    if manifest.get('schema') != 1 or manifest.get('source_fingerprint') != source_fingerprint:
        raise ValueError('Prebuilt native APK manifest does not match current source fingerprint')
    for entry in manifest.get('apks', ()):
        if (entry.get('target') == target
                and entry.get('qa') is qa
                and tuple(entry.get('defines', ())) == tuple(defines)
                and entry.get('native_share_qa') == native_share_qa):
            apk = prebuilt_dir / entry['name']
            if not apk.is_file():
                raise FileNotFoundError(f'Missing prebuilt APK declared in manifest: {apk}')
            if sha256_file(apk) != entry.get('sha256'):
                raise ValueError(f'Prebuilt APK checksum mismatch: {apk}')
            return apk
    return None


class _CaptureRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _download_github_artifact_zip(url: str, headers: dict[str, str],
                                  destination: Path, *, timeout: float = 120) -> None:
    """Download a GitHub Actions artifact zip without forwarding auth to blob storage."""
    no_redirect = urllib.request.build_opener(_CaptureRedirect())
    request = urllib.request.Request(url, headers=headers)
    try:
        with no_redirect.open(request, timeout=timeout) as response:
            destination.write_bytes(response.read())
            return
    except urllib.error.HTTPError as error:
        if error.code not in (301, 302, 303, 307, 308) or not error.headers.get('Location'):
            raise
        redirect_url = error.headers['Location']
    # Signed Azure Blob Storage URLs reject GitHub Bearer auth headers.
    plain_request = urllib.request.Request(redirect_url, headers={'User-Agent': headers.get('User-Agent', 'wing-ci')})
    with urllib.request.urlopen(plain_request, timeout=timeout) as response, destination.open('wb') as out:
        shutil.copyfileobj(response, out)


def wait_for_workflow_artifact(
    artifact_name: str,
    output_dir: Path,
    *,
    producer_job: str = '',
    repository: str = '',
    run_id: str = '',
    token: str = '',
    api_url: str = 'https://api.github.com',
    timeout_seconds: float = 900,
    poll_interval: float = 5,
    opener=urllib.request.urlopen,
    downloader=_download_github_artifact_zip,
) -> Path:
    """Wait for a sibling job in the same workflow run to upload an artifact and extract it."""
    parts = repository.split('/')
    if len(parts) != 2 or not all(parts) or not run_id:
        raise ValueError('GITHUB_REPOSITORY and GITHUB_RUN_ID are required to wait for a workflow artifact')
    owner, repo = (urllib.parse.quote(part, safe='') for part in parts)
    base = api_url.rstrip('/')
    headers = {
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': 'wing-ci-artifact-wait',
    }
    if token:
        headers['Authorization'] = f'Bearer {token}'
    artifacts_url = (
        f'{base}/repos/{owner}/{repo}/actions/runs/{urllib.parse.quote(str(run_id), safe="")}'
        f'/artifacts?{urllib.parse.urlencode({"name": artifact_name, "per_page": 10})}'
    )
    jobs_url = (
        f'{base}/repos/{owner}/{repo}/actions/runs/{urllib.parse.quote(str(run_id), safe="")}'
        '/jobs?per_page=100'
    )
    started = time.monotonic()
    deadline = started + timeout_seconds
    producer_succeeded_at = None
    while True:
        download_url = None
        try:
            with opener(urllib.request.Request(artifacts_url, headers=headers), timeout=20) as response:
                payload = json.loads(response.read().decode('utf-8'))
            matching = [
                item for item in payload.get('artifacts', ())
                if isinstance(item, dict)
                and item.get('name') == artifact_name
                and not item.get('expired')
                and item.get('archive_download_url')
            ]
            if matching:
                matching.sort(key=lambda item: item.get('created_at', ''), reverse=True)
                download_url = matching[0]['archive_download_url']
            elif producer_job:
                with opener(urllib.request.Request(jobs_url, headers=headers), timeout=20) as response:
                    jobs_payload = json.loads(response.read().decode('utf-8'))
                job = next((
                    j for j in jobs_payload.get('jobs', ())
                    if isinstance(j, dict) and j.get('name') == producer_job
                ), None)
                if job and job.get('status') == 'completed':
                    conclusion = job.get('conclusion')
                    if conclusion != 'success':
                        raise RuntimeError(
                            f'Producer job {producer_job!r} finished with conclusion={conclusion!r}')
                    if producer_succeeded_at is None:
                        producer_succeeded_at = time.monotonic()
                    elif time.monotonic() - producer_succeeded_at >= 30:
                        raise RuntimeError(
                            f'Producer job {producer_job!r} succeeded but artifact {artifact_name!r} never appeared')
        except (OSError, json.JSONDecodeError, urllib.error.URLError) as error:
            if time.monotonic() >= deadline:
                raise TimeoutError(f'Timed out waiting for artifact {artifact_name!r}: {error}') from error
            print(f'Transient error polling artifact {artifact_name!r}: {error}', file=sys.stderr, flush=True)
        if download_url:
            output_dir.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(prefix='wing-artifact-') as tmp:
                archive_path = Path(tmp) / f'{artifact_name}.zip'
                try:
                    downloader(download_url, headers, archive_path)
                except (OSError, urllib.error.URLError) as error:
                    if time.monotonic() >= deadline:
                        raise TimeoutError(
                            f'Timed out downloading artifact {artifact_name!r}: {error}') from error
                    print(f'Transient error downloading artifact {artifact_name!r}: {error}',
                          file=sys.stderr, flush=True)
                    time.sleep(poll_interval)
                    continue
                resolved_output = output_dir.resolve()
                with zipfile.ZipFile(archive_path) as archive:
                    for member in archive.infolist():
                        target = (resolved_output / member.filename).resolve()
                        if target != resolved_output and resolved_output not in target.parents:
                            raise ValueError(f'Unsafe artifact entry path: {member.filename}')
                    archive.extractall(resolved_output)
            manifest = output_dir / 'manifest.json'
            if not manifest.is_file():
                raise FileNotFoundError(f'Artifact {artifact_name!r} did not contain manifest.json')
            print(f'Downloaded workflow artifact {artifact_name!r} after {time.monotonic() - started:.1f}s',
                  flush=True)
            return output_dir
        if time.monotonic() >= deadline:
            raise TimeoutError(f'Timed out waiting for artifact {artifact_name!r} after {timeout_seconds:.0f}s')
        time.sleep(poll_interval)
ADB_INPUT_TIMEOUT_EXIT = 75
ADB_COMMAND_TIMEOUT_EXIT = 76
ADB_COMMAND_FAILURE_EXIT = 77
CLIPBOARD_DEFINES = ('--dart-define=HERMES_CLIPBOARD_DEVICE_TEST=true',)
SLASH_DEFINES = ('--dart-define=SLASH_NATIVE_INPUT=true',)
DIRECT_SUITES = {
    'dependency_plugins_native_test.dart': frozenset({
        'native package metadata and app storage remain available',
        'native notifications preserve content and cancel only their ID',
    }),
    'scheduled_tasks_native_test.dart': frozenset({
        'Android task creation, keyboard, anchored menu and back navigation',
    }),
    'administration_native_test.dart': frozenset({
        'Android runtime findings survive reviewing the same operation',
        'Android editors: keyboard, conflict, accessibility action and discard',
        'Android full-screen Identity retains long draft on back',
        'Android provider ownership and separate capability actions at large text',
        'Connected apps retain named-account drafts through held failure and retry',
        'Subagent route and prepared compression save through production controls',
        'Conversation connection requests retain owner through pending failure and retry',
        'Conversation MCP enable approves the exact target and follows Hermes progress',
    }),
    'queued_message_edit_test.dart': frozenset({
        'long press opens the native keyboard; Queue restores text and files',
        'Cancel restores the draft and discards only the queue edit',
        'red cross asks before deleting just the selected instruction',
        'Steer waits for acknowledgement, sends once and restores the draft',
        'rejected and failed canonical steering preserve the admitted instruction',
        'server claim retires an outdated edit without resubmission',
        'unaccepted attachment draft survives editing at large text with the keyboard',
    }),
}


def registered_names(lines):
    """Enumerate loaded wrapper suites without copying their host test catalog."""
    names, hidden = {}, set()
    for line in lines:
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict):
            continue
        if event.get('type') == 'testStart':
            names[event['test']['id']] = event['test']['name']
        elif event.get('type') == 'testDone' and event.get('hidden'):
            hidden.add(event['testID'])
    return frozenset(name for identity, name in names.items() if identity not in hidden)


class Runner:
    def __init__(self, output: Path, *, prebuilt_dir: Path | None = None,
                 source_fingerprint: str | None = None):
        self.output = output
        self.device = None
        self.prepared = None
        self.prebuilt_dir = prebuilt_dir
        self.source_fingerprint = source_fingerprint
        self.steps = []
        self.input_timeout_at = None
        self.adb_failure_at = None
        self.environment = dict(os.environ)
        self.environment.update({
            'ORG_GRADLE_PROJECT_notificationQa': 'false',
            'ORG_GRADLE_PROJECT_nativeShareQa': 'false',
            'ORG_GRADLE_PROJECT_performanceQa': 'false',
            'ORG_GRADLE_PROJECT_wingDevelopment': 'false',
        })

    def run(self, name, command, *, expected=None, checkpoint=None, timeout=1200):
        log_path = self.output / (name + '.log')
        step = {'name': name, 'command': list(map(str, command)), 'passed': False}
        self.steps.append(step)
        print('START ' + name, flush=True)
        with log_path.open('w') as log:
            child = subprocess.Popen(command, cwd=ROOT, env=self.environment,
                                     stdout=log, stderr=subprocess.STDOUT,
                                     start_new_session=True)
            try:
                deadline = time.monotonic() + timeout
                while child.poll() is None:
                    if time.monotonic() >= deadline:
                        raise TimeoutError(name + ' exceeded its execution deadline')
                    if checkpoint:
                        checkpoint()
                    time.sleep(.25)
                step['exit_code'] = child.returncode
            finally:
                stop_process_group(child)
        if expected is not None:
            lines = log_path.read_text().splitlines()
            if expected == 'registered':
                expected = registered_names(lines)
            step.update(verdict(lines, child.returncode, expected))
        else:
            step['passed'] = child.returncode == 0
        if not step['passed']:
            if (len(command) > 3 and Path(command[0]).name == 'adb' and
                    list(command[1:3]) == ['-s', self.device]):
                self.adb_failure_at = time.time()
            print(log_path.read_text()[-16000:], file=sys.stderr)
            raise RuntimeError(name + ' failed; see ' + str(log_path))
        print('PASS ' + name, flush=True)

    def adb(self, *parts):
        return android.device(self.device, *parts)

    def shell(self, *parts):
        return self.adb('shell', *parts)

    def capture_failure(self):
        return android.capture_failure(self.device, self.output)

    def build(self, target, *, qa=False, defines=()):
        self.environment['ORG_GRADLE_PROJECT_notificationQa'] = str(qa).lower()
        key = (target, qa, tuple(defines), self.environment['ORG_GRADLE_PROJECT_nativeShareQa'])
        if self.prepared == key:
            return
        self.run('build-' + Path(target).stem, [
            'flutter', 'build', 'apk', '--debug', '--no-pub',
            '--target-platform', 'android-x64', '-t', target, *defines,
        ])
        self.prepared = key

    def install(self, target, *, qa=False, defines=()):
        prebuilt = None
        if self.prebuilt_dir is not None and self.source_fingerprint is not None:
            prebuilt = resolve_prebuilt_apk(
                self.prebuilt_dir,
                self.source_fingerprint,
                target,
                qa=qa,
                defines=tuple(defines),
                native_share_qa=self.environment['ORG_GRADLE_PROJECT_nativeShareQa'],
            )
        if prebuilt is not None:
            keystore = resolve_prebuilt_debug_keystore(
                self.prebuilt_dir,
                self.source_fingerprint,
            )
            self.environment['ORG_GRADLE_PROJECT_wingDebugKeystore'] = str(keystore)
            self.environment['ORG_GRADLE_PROJECT_notificationQa'] = str(qa).lower()
            self.prepared = (target, qa, tuple(defines), self.environment['ORG_GRADLE_PROJECT_nativeShareQa'])
            apk_path = prebuilt
        else:
            self.build(target, qa=qa, defines=defines)
            apk_path = ROOT / 'build/app/outputs/flutter-apk/app-debug.apk'
        self.run('install-' + Path(target).stem, [
            android.adb_path(), '-s', self.device, 'install', '--no-incremental',
            '-r', '-g', str(apk_path),
        ], timeout=180)

    def launch(self, package):
        self.shell('am', 'force-stop', package)
        self.shell('am', 'start', '-W', '-n', package + '/com.tarkilhk.wing.MainActivity')

    def flutter(self, target, expected, *, defines=(), checkpoint=None,
                capture_package=None):
        name = Path(target).stem
        if capture_package is not None:
            defines = (*defines, '--dart-define=CAPTURE_JOURNEYS=true')
        try:
            self.run(name, [
                'flutter', 'test', '--no-pub', '--no-uninstall', '-d', self.device,
                '--reporter=json', 'integration_test/' + target, *defines,
            ], expected=expected, checkpoint=checkpoint)
        finally:
            if capture_package is not None:
                export_journey_frames(self.device, capture_package,
                                      self.output / (name + '.log'),
                                      self.output / (name + '-frames'),
                                      self.steps[-1], require_frames=True)
        if capture_package is not None and not self.steps[-1]['passed']:
            raise RuntimeError(name + ' frame export failed; see capture_errors in receipt')

    @contextmanager
    def forward(self, remote):
        port = self.adb('forward', 'tcp:0', remote)
        try:
            yield port
        finally:
            self.adb('forward', '--remove', 'tcp:' + port)

    def driver(self, script, *args):
        # Let legacy driver finally blocks retire their own Flutter process groups
        # when the outer deadline/cancellation sends SIGTERM.
        trampoline = (
            'import os,runpy,signal,subprocess,sys,traceback\n'
            'def stop(signum, frame): raise KeyboardInterrupt("Nightly cancelled")\n'
            'signal.signal(signal.SIGTERM, stop)\n'
            'serial = sys.argv[1]\n'
            'sys.argv = sys.argv[2:]\n'
            'try:\n'
            '    runpy.run_path(sys.argv[0], run_name="__main__")\n'
            'except Exception as error:\n'
            '    original, seen = error, set()\n'
            '    while original.__context__ is not None and id(original) not in seen:\n'
            '        seen.add(id(original))\n'
            '        original = original.__context__\n'
            '    cmd = original.cmd if isinstance(original, (subprocess.TimeoutExpired, subprocess.CalledProcessError)) else None\n'
            '    if (isinstance(cmd, (tuple, list)) and len(cmd) > 3\n'
            '            and os.path.basename(cmd[0]) == "adb"\n'
            '            and list(cmd[1:3]) == ["-s", serial]):\n'
            '        traceback.print_exc()\n'
            '        if isinstance(original, subprocess.CalledProcessError):\n'
            f'            sys.exit({ADB_COMMAND_FAILURE_EXIT})\n'
            f'        sys.exit({ADB_INPUT_TIMEOUT_EXIT} if list(cmd[3:5]) == ["shell", "input"]\n'
            f'                 else {ADB_COMMAND_TIMEOUT_EXIT})\n'
            '    raise\n'
        )
        try:
            self.run(Path(script).stem, [sys.executable, '-c', trampoline,
                                       str(self.device), script, *map(str, args)], timeout=3000)
        except RuntimeError:
            code = self.steps[-1].get('exit_code')
            if code in (ADB_INPUT_TIMEOUT_EXIT, ADB_COMMAND_TIMEOUT_EXIT, ADB_COMMAND_FAILURE_EXIT):
                self.adb_failure_at = time.time()
            if code == ADB_INPUT_TIMEOUT_EXIT:
                self.input_timeout_at = self.adb_failure_at
            raise

    def wait_fixture(self, port):
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            try:
                with urllib.request.urlopen('http://127.0.0.1:' + port + '/', timeout=2) as response:
                    if json.load(response).get('ready') is True:
                        return
            except (OSError, ValueError):
                pass
            time.sleep(.25)
        raise TimeoutError('Notification fixture did not become ready')

    def family(self, family, hermes_source=None):
        if family not in FAMILIES:
            raise ValueError('Unknown nightly family: ' + family)
        if family == 'journeys':
            self.driver('scripts/test_journeys.py', '--device', self.device,
                        '--output', self.output / 'journeys')
        elif family == 'stock-hermes':
            if hermes_source is not None:
                source = ('--hermes-source', hermes_source)
            elif self.environment.get('GITHUB_ACTIONS') == 'true':
                source = ('--prepare-current-upstream',)
            else:
                raise ValueError('stock-hermes requires --hermes-source with prepared current stock dependencies')
            self.driver('scripts/test_vanilla_hermes.py', *source,
                        '--output', self.output / 'stock')
        elif family in ('notification-actions', 'notification-restore',
                        'notification-counts', 'notification-cold'):
            target = ('notification_cold_input_device.dart' if family == 'notification-cold'
                      else 'notification_revamp_device.dart')
            self.install('integration_test/' + target, qa=True)
            if family == 'notification-actions':
                self.driver('tools/qa/check_notification_revamp.py', '--serial', self.device,
                            '--output', self.output / 'actions')
            elif family == 'notification-counts':
                self.shell('dumpsys', 'deviceidle', 'whitelist', '+' + QA)
                self.launch(QA)
                with self.forward('tcp:18766') as port:
                    self.wait_fixture(port)
                    self.driver('scripts/test_native_notification_counts.py',
                                '--serial', self.device, '--port', port)
            else:
                if family == 'notification-cold':
                    # Onboarding reads this permission at startup. Granting it
                    # after launch cannot establish the monitoring prerequisite.
                    self.shell('dumpsys', 'deviceidle', 'whitelist', '+' + QA)
                    self.launch(QA)
                script = ('test_native_cold_notification.py' if family == 'notification-cold'
                          else 'test_native_notification_restore.py')
                self.driver('scripts/' + script, '--serial', self.device)
        elif family == 'background':
            self.install('integration_test/background_monitoring_device.dart')
            self.driver('tools/qa/check_background_monitoring.py', '--serial', self.device,
                        '--output', self.output / 'background')
        elif family == 'external-share':
            self.environment['ORG_GRADLE_PROJECT_nativeShareQa'] = 'true'
            self.install('integration_test/share_intake_device.dart', qa=True,
                         defines=['--dart-define=WING_NATIVE_SHARE_QA=true'])
            self.launch(QA)
            self.driver('tools/qa/check_external_share.py', '--serial', self.device,
                        '--provider-faults', '--output', self.output / 'external-share')
        elif family in ('health-normal', 'health-large', 'health-retention'):
            large = family == 'health-large'
            retention = family == 'health-retention'
            defines = ['--dart-define=ALERT_RETENTION_NATIVE=true'] if retention else [
                '--dart-define=ALERT_EXPECT_LARGE=' + str(large).lower()]
            self.install('integration_test/health_alerts_native_test.dart', qa=True, defines=defines)
            if large:
                self.shell('wm', 'density', '420')
                self.shell('wm', 'size', '840x2215')
            self.shell('settings', 'put', 'system', 'font_scale', '2.0' if large else '1.0')
            self.shell('dumpsys', 'deviceidle', 'whitelist', '+' + QA)
            expected = frozenset({'Android health threshold retention through real Home and reopen'}) if retention else frozenset(
                f'Android health alerts {theme}, large={str(large).lower()}'
                for theme in ('dark', 'light'))
            self.flutter('health_alerts_native_test.dart', expected, defines=defines,
                         checkpoint=self.retention_checkpoint() if retention else None)
        elif family == 'html':
            self.html()
        elif family == 'clipboard':
            self.install('integration_test/clipboard_device_test.dart', defines=CLIPBOARD_DEFINES)
            self.clipboard()
        elif family == 'queue-editing':
            target = 'queued_message_edit_test.dart'
            self.install('integration_test/' + target)
            self.flutter(target, DIRECT_SUITES[target])
        elif family == 'slash':
            self.install('integration_test/slash_completion_native_test.dart', defines=SLASH_DEFINES)
            self.slash()
        else:
            # Drivers using --no-uninstall require a dev package on the fresh AVD.
            self.install('integration_test/file_transfer_native_test.dart')
            direct = {'platform-plugins': 'dependency_plugins_native_test.dart',
                      'scheduled-tasks': 'scheduled_tasks_native_test.dart',
                      'administration': 'administration_native_test.dart'}
            if family in direct:
                target = direct[family]
                if family == 'administration':
                    self.administration()
                else:
                    self.flutter(target, DIRECT_SUITES[target],
                                 capture_package=DEV if family == 'scheduled-tasks' else None)
            elif family in ('health-entry', 'transcript-expansion'):
                # These entrypoints reuse complete host suites; all registered
                # cases must finish, with no errors, skips or empty verdict.
                target = ('administration_health_entry_test.dart' if family == 'health-entry'
                          else 'profile_expansion_scroll_test.dart')
                self.flutter(target, expected='registered')
            else:
                script = {'backup': 'config_backup', 'bots': 'bots',
                          'file-transfer': 'file_transfer', 'voice': 'voice',
                          'recents': 'recents', 'recents-code': 'recents',
                          'recents-events': 'recents', 'recents-momentum': 'recents'}[family]
                extra = ['--' + family.removeprefix('recents-') + '-only'] if family.startswith('recents-') else []
                self.driver('scripts/test_native_' + script + '.py', '--device', self.device,
                            '--output', self.output / family, *extra)

    def clipboard(self):
        helper = 'com.tarkilhk.wing.shareqa.fixture'
        output = self.output / 'clipboard-fixture'
        self.run('build-clipboard-fixture', [sys.executable, '-c',
            'import os,sys; from pathlib import Path; '
            'from tools.qa.check_external_share import build_helper; '
            'build_helper(Path(os.environ["ANDROID_HOME"]), Path(os.environ["JAVA_HOME"]), Path(sys.argv[1]))',
            str(output)])
        self.run('install-clipboard-fixture', [android.adb_path(), '-s', self.device,
            'install', '--no-incremental', str(output / 'external-share-fixture.apk')])
        try:
            self.shell('am', 'start', '-W', '-n', helper + '/.ClipboardSenderActivity')
            self.flutter('clipboard_device_test.dart', frozenset({
                'synthetic image clip crosses Android clipboard with exact pixels',
                'long-press Paste stages an image beside a picked-image thumbnail',
            }), defines=CLIPBOARD_DEFINES)
        finally:
            try:
                for name, command in {
                    'clipboard-logcat.txt': ('logcat', '-d', '-t', '3000'),
                    'clipboard-window.txt': ('shell', 'dumpsys', 'window'),
                    'clipboard-service.txt': ('shell', 'dumpsys', 'clipboard'),
                }.items():
                    (self.output / name).write_text(self.adb(*command))
            finally:
                self.adb('uninstall', helper)

    def read_checkpoint(self, package, path):
        result = subprocess.run([
            android.adb_path(), '-s', self.device, 'shell', 'run-as', package,
            'cat', path,
        ], capture_output=True, text=True, timeout=25)
        if result.returncode:
            return None
        try:
            stage = json.loads(result.stdout)
        except json.JSONDecodeError:
            # Dart can be between truncation and completion of writeAsString.
            # The existing fixture/child deadlines still bound missing records.
            return None
        if not isinstance(stage, dict):
            raise ValueError('Native checkpoint must be a JSON object')
        return stage

    def administration(self):
        seen = set()
        captures = set()
        expected = {
            f'{surface}-{theme}-{scale}{state}'
            for theme in ('dark', 'light') for scale in ('1.0', '2.0')
            for surface, states in (
                ('hosted-account', ('-keyboard', '-pending', '-failed')),
                ('delegation', ('-keyboard', '-pending')),
                ('prepared-compression', ('',)),
                ('connection-request', ('-request', '-pending', '-failed')),
                ('connection-mcp-enable', ('-request', '-menu', '-pending', '-failed', '-enabled')),
            ) for state in states
        }

        def checkpoint():
            stage = self.read_checkpoint(DEV, 'code_cache/wing-administration-stage.json')
            if stage is None or stage['token'] in seen:
                return
            token, name = stage['token'], stage['name']
            if name not in expected:
                raise ValueError('Unknown administration checkpoint: ' + name)
            keyboard = self.shell('dumpsys', 'input_method')
            (self.output / (name + '-input-method.txt')).write_text(keyboard)
            if stage.get('keyboard') is True and not input_view_visible(keyboard):
                raise RuntimeError('Administration checkpoint requires a visible keyboard: ' + name)
            with (self.output / (name + '.png')).open('wb') as capture:
                subprocess.run([android.adb_path(), '-s', self.device, 'exec-out',
                                'screencap', '-p'], stdout=capture, check=True, timeout=25)
            subprocess.run([android.adb_path(), '-s', self.device, 'shell', 'run-as', DEV,
                            'sh', '-c', '"cat > code_cache/wing-administration-ack"'],
                           input=token, text=True, check=True, timeout=25)
            seen.add(token)
            captures.add(name)

        self.flutter('administration_native_test.dart', DIRECT_SUITES['administration_native_test.dart'],
                     defines=('--dart-define=ADMINISTRATION_NATIVE_CAPTURE=true',), checkpoint=checkpoint)
        if captures != expected:
            raise RuntimeError('Missing administration captures: ' + ', '.join(sorted(expected - captures)))

    def slash(self):
        seen = set()

        def checkpoint():
            stage = self.read_checkpoint(DEV, 'code_cache/wing-slash-stage.json')
            if stage is None:
                return
            token, name = stage['token'], stage['name']
            if token in seen:
                return
            if name.endswith('-configure'):
                self.shell('wm', 'density', '420')
                self.shell('wm', 'size', '840x2215' if '-2.0-' in name else '1024x2215')
                self.shell('settings', 'put', 'system', 'font_scale', '2.0' if '-2.0-' in name else '1.0')
                self.shell('cmd', 'uimode', 'night', 'yes' if name.startswith('dark-') else 'no')
                self.shell('wm', 'dismiss-keyguard')
                time.sleep(.8)
            elif name.endswith('-type-inline'):
                self.shell('input', 'text', 'Please%suse%s/a-')
            elif name.endswith('-type-suffix'):
                self.shell('input', 'text', 'for%sthis%stask')
            elif name.endswith('-type-post-compression'):
                self.shell('input', 'text', 'Keep%sthis%snewer%sdraft')
            elif name.endswith('-backspace'):
                self.shell('input', 'keyevent', 'KEYCODE_DEL')
            elif not name.endswith(('-picker-ready', '-selected', '-suffix-ready', '-post-compression-ready')):
                raise ValueError('Unknown slash native checkpoint: ' + name)
            if name.endswith(('-picker-ready', '-selected', '-suffix-ready', '-post-compression-ready')):
                keyboard = self.shell('dumpsys', 'input_method')
                (self.output / (name + '-input-method.txt')).write_text(keyboard)
                if not input_view_visible(keyboard):
                    raise RuntimeError('Slash checkpoint requires a visible Android keyboard: ' + name)
            with (self.output / (name + '.png')).open('wb') as capture:
                subprocess.run([android.adb_path(), '-s', self.device, 'exec-out',
                                'screencap', '-p'], stdout=capture, check=True, timeout=25)
            # Token is generated by the fixture; stdin avoids shell interpolation.
            subprocess.run([android.adb_path(), '-s', self.device, 'shell', 'run-as', DEV,
                            'sh', '-c', '"cat > code_cache/wing-slash-ack"'],
                           input=token, text=True, check=True, timeout=25)
            seen.add(token)

        self.flutter('slash_completion_native_test.dart', frozenset(
            f'/app selection {theme} {scale}' for theme in ('dark', 'light')
            for scale in ('1.0', '2.0')), defines=SLASH_DEFINES,
            checkpoint=checkpoint)

    def retention_checkpoint(self):
        seen = set()

        def checkpoint():
            stage = self.read_checkpoint(QA, 'code_cache/wing-health-retention-stage.json')
            if stage is None:
                return
            token = stage['token']
            if token in seen:
                return
            if stage['action'] == 'background':
                seconds = stage['seconds']
                if seconds not in (30, 120):
                    raise ValueError('Unexpected health retention interval')
                self.shell('input', 'keyevent', 'KEYCODE_HOME')
                time.sleep(seconds)
                self.shell('am', 'start', '-W', '-n', QA + '/com.tarkilhk.wing.MainActivity')
            elif stage['action'] != 'capture':
                raise ValueError('Unexpected health retention action')
            subprocess.run([android.adb_path(), '-s', self.device, 'shell', 'run-as', QA,
                            'sh', '-c', '"cat > code_cache/wing-health-retention-ack"'],
                           input=token, text=True, check=True, timeout=25)
            seen.add(token)
        return checkpoint

    def html(self):
        self.install('integration_test/large_html_native_preview.dart')
        self.launch(DEV)
        deadline = time.monotonic() + 90
        while time.monotonic() < deadline:
            remote = 'webview_devtools_remote_' + self.shell('pidof', DEV)
            if remote in self.shell('cat', '/proc/net/unix'):
                break
            time.sleep(.3)
        else:
            raise TimeoutError('Android WebView debug socket did not become ready')
        with self.forward('localabstract:' + remote) as port:
            self.environment.update(WING_ADB_SERIAL=self.device,
                                    WING_CDP_ENDPOINT='http://127.0.0.1:' + port)
            self.run('html-isolation', ['node', 'scripts/check-large-html-native.mjs'], timeout=300)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('family', choices=FAMILIES, nargs='?')
    parser.add_argument('--matrix', action='store_true', help='Publish every enrolled native family to CI')
    parser.add_argument('--changed-since', help='With --matrix, select affected families; an unknown base runs all')
    parser.add_argument('--resolve-push-base', action='store_true',
                        help='With --changed-since on main push events, diff from the last successful main push run')
    parser.add_argument('--exclude-families', action='append', default=[],
                        help='With --matrix, omit comma-separated families already covered by another required workflow')
    parser.add_argument('--output', type=Path, default=ROOT / 'build/nightly-native')
    parser.add_argument('--hermes-source', type=Path)
    parser.add_argument('--build-shared-apks', type=Path,
                        help='Build shared x64 debug APKs reused across native families into this directory')
    parser.add_argument('--check-shared-apks', action='store_true',
                        help='Check whether --for-families benefits from building shared APKs')
    parser.add_argument('--for-families',
                        help='JSON array of selected native families for --build-shared-apks / --check-shared-apks')
    parser.add_argument('--wait-artifact',
                        help='Wait for a sibling job in this workflow run to upload this artifact and extract it to --output')
    parser.add_argument('--producer-job', default='',
                        help='With --wait-artifact, fail fast if this sibling job finishes with a non-success conclusion')
    args = parser.parse_args()
    if args.changed_since is not None and not args.matrix:
        parser.error('--changed-since requires --matrix')
    if args.resolve_push_base and args.changed_since is None:
        parser.error('--resolve-push-base requires --changed-since')
    excluded_families: list[str] = []
    if args.exclude_families:
        if not args.matrix:
            parser.error('--exclude-families requires --matrix')
        seen_excluded: set[str] = set()
        for raw in args.exclude_families:
            for item in raw.split(','):
                name = item.strip()
                if not name:
                    continue
                if name not in FAMILIES:
                    parser.error(f'Unknown family in --exclude-families: {name!r}')
                if name not in seen_excluded:
                    seen_excluded.add(name)
                    excluded_families.append(name)
    if args.wait_artifact:
        wait_for_workflow_artifact(
            args.wait_artifact,
            args.output.resolve(),
            producer_job=args.producer_job,
            repository=os.environ.get('GITHUB_REPOSITORY', ''),
            run_id=os.environ.get('GITHUB_RUN_ID', ''),
            token=os.environ.get('GITHUB_TOKEN', ''),
            api_url=os.environ.get('GITHUB_API_URL', 'https://api.github.com'),
        )
        return 0
    if args.check_shared_apks:
        families = json.loads(args.for_families) if args.for_families else list(FAMILIES)
        needed = needed_shared_apks(families)
        flag = 'true' if needed else 'false'
        if 'GITHUB_OUTPUT' in os.environ:
            with Path(os.environ['GITHUB_OUTPUT']).open('a') as output:
                output.write(f'needed={flag}\n')
        print(json.dumps([spec['name'] for spec in needed]))
        return 0
    if args.build_shared_apks is not None:
        os.chdir(ROOT)
        families = json.loads(args.for_families) if args.for_families else list(FAMILIES)
        manifest = build_shared_apks(args.build_shared_apks.resolve(), families)
        if 'GITHUB_OUTPUT' in os.environ:
            with Path(os.environ['GITHUB_OUTPUT']).open('a') as output:
                output.write(f'uploaded={"true" if manifest["apks"] else "false"}\n')
        print(json.dumps(manifest, indent=2))
        return 0
    if args.matrix:
        if not FAMILIES or len(set(FAMILIES)) != len(FAMILIES):
            raise ValueError('Nightly native catalog must be nonempty with unique families')
        base_ref = args.changed_since
        base_source = None
        if base_ref is not None and args.resolve_push_base:
            base_ref, base_source = resolve_base_ref(
                ROOT,
                base_ref,
                event_name=os.environ.get('GITHUB_EVENT_NAME', ''),
                ref=os.environ.get('GITHUB_REF', ''),
                repository=os.environ.get('GITHUB_REPOSITORY', ''),
                token=os.environ.get('GITHUB_TOKEN', ''),
                api_url=os.environ.get('GITHUB_API_URL', 'https://api.github.com'),
                current_run_id=os.environ.get('GITHUB_RUN_ID', ''),
            )
            print(f'Native impact base: {base_ref or "<unavailable>"} ({base_source})',
                  file=sys.stderr, flush=True)
        selection = (impact_plan(ROOT, base_ref) if base_ref is not None
                     else {'families': list(FAMILIES), 'reasons': {}, 'omitted': {}, 'changed': None})
        if excluded_families:
            excluded_set = set(excluded_families)
            removed = [family for family in selection['families'] if family in excluded_set]
            selection['families'] = [family for family in selection['families'] if family not in excluded_set]
            if isinstance(selection.get('reasons'), dict):
                for family in removed:
                    selection['reasons'].pop(family, None)
            selection['excluded'] = removed
        if base_source is not None:
            selection['base'] = base_ref
            selection['base_source'] = base_source
        matrix = json.dumps(selection['families'])
        if 'GITHUB_OUTPUT' in os.environ:
            with Path(os.environ['GITHUB_OUTPUT']).open('a') as output:
                output.write('families=' + matrix + '\n')
        if 'GITHUB_STEP_SUMMARY' in os.environ:
            with Path(os.environ['GITHUB_STEP_SUMMARY']).open('a') as summary:
                summary.write('### Native verification selection\n\n')
                if base_source is not None:
                    summary.write(f'Base revision: `{base_ref or "<unavailable>"}` ({base_source}).\n\n')
                summary.write(f"Selected {len(selection['families'])} of {len(FAMILIES)} families.\n\n")
                if selection.get('excluded'):
                    excluded_list = ', '.join(f'`{family}`' for family in selection['excluded'])
                    summary.write(
                        f'Excluded from this workflow (covered by another required gate): {excluded_list}.\n\n'
                    )
                for family, paths in selection['reasons'].items():
                    summary.write(f'- **{family}**: ' + ', '.join(
                        f'`{path}` ({reason})' for path, reason in paths.items()) + '\n')
                for path, reason in selection['omitted'].items():
                    summary.write(f'- `{path}` uses host verification only ({reason}).\n')
        args.output.mkdir(parents=True, exist_ok=True)
        (args.output / 'selection.json').write_text(json.dumps(selection, indent=2) + '\n')
        print(matrix)
        return 0
    if args.family is None:
        parser.error('Choose a native family or --matrix')
    os.chdir(ROOT)
    output = args.output.resolve() / args.family
    receipt = run_family_attempt(args, output,
                                 detect_emulator_failure=os.environ.get('GITHUB_ACTIONS') == 'true')
    if receipt.get('emulator_failure') and not receipt.get('source_changed'):
        recovery = Path(tempfile.mkdtemp(prefix='emulator-retry-', dir=output))
        first_receipt = recovery / 'first-attempt.json'
        (output / 'receipt.json').replace(first_receipt)
        print(f"Android emulator failure ({receipt['emulator_failure']}); "
              'repeating the complete family on a fresh emulator.',
              flush=True)
        retry = run_family_attempt(args, recovery)
        if retry['source_before'] != receipt['source_before']:
            retry.update(passed=False, source_changed=True)
        retry['emulator_recovery'] = {
            'reason': receipt['emulator_failure'],
            'first_receipt': str(first_receipt.relative_to(output)),
            'retry_receipt': str((recovery / 'receipt.json').relative_to(output)),
        }
        receipt = retry
        (output / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print(json.dumps(receipt, indent=2), flush=True)
    return 0 if receipt['passed'] else 1


def run_family_attempt(args, output, *, detect_emulator_failure=False):
    output.mkdir(parents=True, exist_ok=True)
    previous_output = android.OUTPUT
    android.OUTPUT = output
    source_before = fingerprint()
    prebuilt_env = os.environ.get('WING_PREBUILT_APKS_DIR', '').strip()
    prebuilt_dir = Path(prebuilt_env) if prebuilt_env and Path(prebuilt_env).is_dir() else None
    runner = Runner(output, prebuilt_dir=prebuilt_dir, source_fingerprint=source_before)
    attempt_started_at = time.time()
    boot_started = False
    receipt = {'family': args.family, 'passed': False, 'source_before': source_before,
               'steps': runner.steps}
    try:
        with cleanup_signals():
            if args.family == 'clipboard':
                # Build before boot: System UI must own focus for the real clipboard grant.
                runner.build('integration_test/clipboard_device_test.dart', defines=CLIPBOARD_DEFINES)
            elif args.family == 'queue-editing':
                runner.build('integration_test/queued_message_edit_test.dart')
            elif args.family == 'slash':
                runner.build('integration_test/slash_completion_native_test.dart', defines=SLASH_DEFINES)
            if args.family == 'stock-hermes':
                # The stock runner admits current upstream before it boots its
                # own emulator. A wrapper-owned boot would make that prepared
                # source stale if upstream advances during Android startup.
                runner.family(args.family, args.hermes_source)
            else:
                stalled = None
                boot_started = True
                with android.owned_emulator() as device:
                    runner.device = device
                    android.require_emulator(device)
                    receipt['device'] = device
                    try:
                        runner.family(args.family, args.hermes_source)
                    except (Exception, KeyboardInterrupt) as error:
                        report = runner.capture_failure()
                        if (not detect_emulator_failure or runner.input_timeout_at is None or
                                isinstance(error, (KeyboardInterrupt, RunInterrupted)) or
                                not android.has_graphics_input_anr(report, runner.input_timeout_at)):
                            raise
                        stalled = error
                # Recovery is safe only after the first AVD has retired.
                if stalled is not None:
                    receipt['emulator_failure'] = 'graphics_input_anr'
                    raise stalled
        receipt['passed'] = bool(runner.steps) and all(step['passed'] for step in runner.steps)
    except (Exception, KeyboardInterrupt) as error:
        receipt['error'] = str(error) or type(error).__name__
        if (detect_emulator_failure and
                (runner.adb_failure_at is not None or (boot_started and runner.device is None)) and
                not isinstance(error, (KeyboardInterrupt, RunInterrupted)) and
                android.has_native_emulator_crash(output, attempt_started_at)):
            receipt['emulator_failure'] = 'native_sigsegv'
    finally:
        android.OUTPUT = previous_output
        receipt['source_after'] = fingerprint()
        if receipt['source_before'] != receipt['source_after']:
            receipt.update(passed=False, source_changed=True)
        (output / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    return receipt


if __name__ == '__main__':
    raise SystemExit(main())
