"""Select native families from their executable inputs, conservatively.

The nightly catalog lives here. Dart imports connect production and shared
scenario changes to their Android entrypoints. Unmapped executable inputs run
the whole catalog; an incomplete graph must never turn into a green skip.
"""
import ast
import json
import posixpath
from pathlib import Path
import subprocess
from urllib.parse import unquote, urlsplit


ROOT = Path(__file__).resolve().parents[1]
DART_IMPORTS = 'tools/architecture/native_impact_imports.dart'
DEV_BOOTSTRAP = 'integration_test/file_transfer_native_test.dart'
SHARE_FIXTURES = 'integration_test/fixtures/external_share/'

# Include files opened as data or passed as targets to subprocesses. Python
# imports alone identify imported helpers, not which commands their callers run.
FAMILY_INPUTS = {
    'journeys': (
        'scripts/test_journeys.py',
        'integration_test/critical_journeys_test.dart',
        'integration_test/roadmap_emulator_test.dart',
        'integration_test/outbox_process_recovery_native_test.dart',
    ),
    'notification-actions': ('integration_test/notification_revamp_device.dart', 'tools/qa/check_notification_revamp.py'),
    'notification-restore': ('integration_test/notification_revamp_device.dart', 'scripts/test_native_notification_restore.py'),
    'notification-counts': ('integration_test/notification_revamp_device.dart', 'scripts/test_native_notification_counts.py'),
    'notification-cold': ('integration_test/notification_cold_input_device.dart', 'scripts/test_native_cold_notification.py'),
    'background': ('integration_test/background_monitoring_device.dart', 'tools/qa/check_background_monitoring.py'),
    'health-normal': ('integration_test/health_alerts_native_test.dart',),
    'health-large': ('integration_test/health_alerts_native_test.dart',),
    'health-retention': ('integration_test/health_alerts_native_test.dart',),
    'backup': (DEV_BOOTSTRAP, 'scripts/test_native_config_backup.py',
               'integration_test/config_backup_native_test.dart',
               'tools/qa/check_external_share.py', SHARE_FIXTURES),
    'bots': (DEV_BOOTSTRAP, 'scripts/test_native_bots.py', 'integration_test/bots_native_test.dart'),
    'file-transfer': (DEV_BOOTSTRAP, 'scripts/test_native_file_transfer.py', SHARE_FIXTURES),
    'voice': (DEV_BOOTSTRAP, 'scripts/test_native_voice.py', SHARE_FIXTURES,
              'integration_test/voice_native_test.dart', 'integration_test/voice_permission_native_test.dart',
              'integration_test/live_voice_native_test.dart'),
    **{name: (DEV_BOOTSTRAP, 'scripts/test_native_recents.py',
              'integration_test/recent_conversation_native_test.dart',
              'integration_test/fixtures/recents_touch/')
       for name in ('recents', 'recents-code', 'recents-events', 'recents-momentum')},
    'platform-plugins': (DEV_BOOTSTRAP, 'integration_test/dependency_plugins_native_test.dart'),
    'scheduled-tasks': (DEV_BOOTSTRAP, 'integration_test/scheduled_tasks_native_test.dart'),
    'administration': (DEV_BOOTSTRAP, 'integration_test/administration_native_test.dart'),
    'queue-editing': ('integration_test/queued_message_edit_test.dart',),
    'health-entry': (DEV_BOOTSTRAP, 'integration_test/administration_health_entry_test.dart'),
    'transcript-expansion': (DEV_BOOTSTRAP, 'integration_test/profile_expansion_scroll_test.dart'),
    'slash': ('integration_test/slash_completion_native_test.dart',),
    'html': ('integration_test/large_html_native_preview.dart', 'scripts/check-large-html-native.mjs'),
    'stock-hermes': ('scripts/test_vanilla_hermes.py', 'integration_test/profile_admin_live_test.dart'),
    'external-share': ('integration_test/share_intake_device.dart', 'tools/qa/check_external_share.py', SHARE_FIXTURES),
    'clipboard': ('integration_test/clipboard_device_test.dart', 'tools/qa/check_external_share.py', SHARE_FIXTURES),
}
FAMILIES = tuple(FAMILY_INPUTS)


def dart_imports(root):
    result = subprocess.run(
        ['dart', '--packages=.dart_tool/package_config.json', DART_IMPORTS, str(root.resolve())],
        cwd=ROOT, text=True, capture_output=True, check=True, timeout=60,
    )
    graph = json.loads(result.stdout)
    if not isinstance(graph, dict) or any(
        uris is not None and (
            not isinstance(uris, list) or not all(isinstance(uri, str) for uri in uris))
        for uris in graph.values()
    ):
        raise ValueError('Invalid Dart dependency graph')
    return graph


def dart_targets(name, uris):
    for uri in uris:
        parts = urlsplit(uri)
        if parts.scheme == 'package' and parts.path.startswith('wing/'):
            location = 'lib/' + unquote(parts.path.removeprefix('wing/'))
        elif not parts.scheme:
            location = posixpath.join(posixpath.dirname(name), unquote(parts.path))
        elif parts.scheme in {'dart', 'package'}:
            continue
        else:
            raise ValueError('Unrecognized Dart import URI')
        target = posixpath.normpath(location)
        if parts.netloc or parts.query or parts.fragment or target in {'.', '..'} or target.startswith(('/', '../')):
            raise ValueError('Dart import leaves its checkout')
        yield target


def python_targets(name, source):
    for node in ast.walk(ast.parse(source)):
        modules = []
        if isinstance(node, ast.Import):
            modules = [entry.name for entry in node.names]
        elif isinstance(node, ast.ImportFrom):
            module = node.module or ''
            if node.level:
                parents = name.split('/')[:-node.level]
                module = '.'.join([*parents, *module.split('.')]).rstrip('.')
            if module:
                modules = [module, *(module + '.' + entry.name for entry in node.names)]
        for module in modules:
            if module.split('.')[0] in {'scripts', 'tools'}:
                target = module.replace('.', '/')
                yield target + '.py'
                yield target + '/__init__.py'


def dependencies(root, seeds, imports, edges):
    seen, pending = set(), list(seeds)
    while pending:
        name = pending.pop()
        if name in seen:
            continue
        seen.add(name)
        if name.endswith('/'):
            continue  # Explicit fixture trees also match deleted children.
        if name in edges:
            pending.extend(edges[name])
            continue
        path = root / name
        if path.is_symlink() or path.is_dir():
            raise ValueError('Ambiguous executable input')
        if not path.is_file():
            continue  # Deleted inputs remain in the graph.
        if path.suffix == '.dart':
            uris = imports.get(name)
            if uris is None:
                raise ValueError('Cannot parse native Dart input: ' + name)
            edges[name] = tuple(dart_targets(name, uris))
        elif path.suffix == '.py':
            edges[name] = tuple(python_targets(name, path.read_text()))
        else:
            edges[name] = ()
        pending.extend(edges[name])
    return seen


def is_documentation(name):
    return name != 'PRIVACY.md' and (
        name.startswith(('docs/', 'internal/')) or
        name.endswith('.md') and (Path(name).parent == Path('.') or name.startswith('.agents/')))


def is_infrastructure(name):
    return name.startswith(('.github/', 'android/', 'assets/')) or name in {
        'PRIVACY.md', 'pubspec.yaml', 'pubspec.lock', 'scripts/test.py',
        'scripts/test_nightly_native.py', 'scripts/native_impact.py',
        'tools/qa/run_notification_gate.py', DART_IMPORTS, 'dart_test.yaml',
    } or Path(name).name == 'flutter_test_config.dart'


def select(root: Path, paths, *, modified=()):
    executable = [name for name in sorted(set(paths)) if not is_documentation(name)]
    if not executable:
        return {}, {}
    inferred = [name for name in executable if not is_infrastructure(name)]
    affected = {}
    omitted = {}
    if inferred:
        try:
            imports = dart_imports(root)
            edges = {}
            shared = dependencies(root, ['scripts/test_nightly_native.py'], imports, edges)
            families = {
                family: dependencies(root, seeds, imports, edges)
                for family, seeds in FAMILY_INPUTS.items()
            }
        except (OSError, ValueError, SyntaxError, subprocess.SubprocessError):
            affected = {name: (FAMILIES, 'dependency graph unavailable') for name in inferred}
        else:
            for name in inferred:
                if name in shared:
                    affected[name] = FAMILIES, 'shared runner input'
                    continue
                selected = [
                    family for family, inputs in families.items()
                    if name in inputs or any(item.endswith('/') and name.startswith(item) for item in inputs)
                ]
                if selected:
                    affected[name] = selected, 'native input or dependency'
                elif (name in modified and name.startswith('test/') and
                      name.endswith('_test.dart') and imports.get(name) is not None):
                    omitted[name] = 'modified host suite outside the native dependency graph'
                else:
                    affected[name] = FAMILIES, 'unmapped executable input'
    reasons = {family: {} for family in FAMILIES}
    for name in executable:
        if name in omitted:
            continue
        selected, reason = affected.get(name, (FAMILIES, 'shared build or selection input'))
        for family in selected:
            reasons[family][name] = reason
    return {family: inputs for family, inputs in reasons.items() if inputs}, omitted


def changed_paths(root: Path, reference: str):
    if not reference or set(reference) == {'0'}:
        return None
    try:
        revision = subprocess.check_output(
            ['git', 'rev-parse', '--verify', '--end-of-options', reference + '^{commit}'],
            cwd=root, stderr=subprocess.DEVNULL, text=True).strip()
        changed = subprocess.check_output(
            ['git', 'diff', '--no-renames', '--name-status', '-z', revision, '--'], cwd=root)
        untracked = subprocess.check_output(
            ['git', 'ls-files', '--others', '--exclude-standard', '-z'], cwd=root)
    except (OSError, subprocess.CalledProcessError):
        return None
    entries = changed.decode(errors='surrogateescape').split('\0')[:-1]
    statuses = dict(zip(entries[1::2], entries[::2], strict=True))
    unknown = untracked.decode(errors='surrogateescape').split('\0')[:-1]
    return sorted(set(statuses).union(unknown)), {name for name, status in statuses.items() if status == 'M'}


def plan(root: Path, reference: str):
    changes = changed_paths(root, reference)
    if changes is None:
        reasons = {family: {'<base>': 'base revision unavailable'} for family in FAMILIES}
        return {'families': list(reasons), 'reasons': reasons, 'omitted': {}, 'changed': None}
    paths, modified = changes
    reasons, omitted = select(root, paths, modified=modified)
    return {'families': list(reasons), 'reasons': reasons, 'omitted': omitted, 'changed': paths}
