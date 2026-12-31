#!/usr/bin/env python3
"""Verify Wing's attachment-note parser against live upstream Hermes producers.

Catches two classes of upstream drift in NousResearch/hermes-agent main:
1. Upstream begins carrying structured steer attachments natively (or strips
   attachment notes server-side), signaling that Wing's leading-note parser
   can be simplified or retired.
2. Upstream rewords or changes the format of `steer_media_text`,
   `_prepend_inbound_media_file_notes`, `steer_user_row`, or
   `steer_display_text`, which would otherwise silently degrade rendered user
   bubbles back into raw note prose.

Runs with stock Python 3 + `flutter test --no-pub` (no Hermes virtualenv or Android emulator).
"""
from __future__ import annotations

import argparse
import ast
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import types
from typing import Any, Mapping, Optional

ROOT = Path(__file__).resolve().parents[2]
UPSTREAM = 'https://github.com/NousResearch/hermes-agent.git'
DART_VERIFIER = ROOT / 'tools/qa/verify_upstream_attachment_notes_test.dart'


class ContractDriftError(RuntimeError):
    """Raised when upstream Hermes changed or superseded the steer-note contract."""


def upstream_git_environment() -> dict[str, str]:
    env = {key: value for key, value in os.environ.items() if key in {
        'PATH', 'LANG', 'LC_ALL', 'SSL_CERT_FILE', 'SSL_CERT_DIR',
        'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY', 'NO_PROXY',
        'https_proxy', 'http_proxy', 'all_proxy', 'no_proxy',
    }}
    env.update(
        GIT_CONFIG_NOSYSTEM='1',
        GIT_CONFIG_GLOBAL=os.devnull,
        GIT_TERMINAL_PROMPT='0',
    )
    return env


def clone_upstream_main(target: Path) -> str:
    subprocess.run(
        [
            'git', '-c', 'credential.helper=', 'clone',
            '--depth', '1', '--branch', 'main',
            '--filter=blob:none', '--sparse',
            UPSTREAM, str(target),
        ],
        check=True,
        env=upstream_git_environment(),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=120,
    )
    subprocess.run(
        [
            'git', '-C', str(target), 'sparse-checkout', 'set', '--no-cone',
            'gateway/session_busy_controls.py',
            'gateway/run_inbound.py',
            'agent/prompt_builder.py',
            'session_rules/turns.py',
            'tui_gateway/methods_session_interrupt.py',
            'hermes_cli/web_routers/sessions.py',
        ],
        check=True,
        env=upstream_git_environment(),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=60,
    )
    return subprocess.check_output(
        ['git', '-C', str(target), 'rev-parse', 'HEAD'],
        text=True,
        stderr=subprocess.PIPE,
        timeout=30,
    ).strip()


def checkout_revision(source: Path) -> str:
    try:
        return subprocess.check_output(
            ['git', '-C', str(source), 'rev-parse', 'HEAD'],
            text=True,
            stderr=subprocess.PIPE,
            timeout=15,
        ).strip()
    except (OSError, subprocess.CalledProcessError):
        return 'local-fixture'


def _read_ast(source: Path, relative: str) -> tuple[str, ast.Module]:
    path = source / relative
    if not path.is_file():
        raise ContractDriftError(
            f'UPSTREAM_CONTRACT_CHANGED: expected file {relative} is missing. '
            'Inspect upstream Hermes to check whether steer attachments moved '
            'to a structured representation.'
        )
    text = path.read_text(encoding='utf-8-sig')
    return text, ast.parse(text, filename=relative)


def _find_function(tree: ast.Module, name: str, relative: str) -> ast.FunctionDef | ast.AsyncFunctionDef:
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == name:
            return node
    raise ContractDriftError(
        f'UPSTREAM_CONTRACT_CHANGED: {relative} no longer defines `{name}`. '
        'Hermes may now carry steer attachments natively or have refactored the producer.'
    )


def _calls_name(node: ast.AST, name: str) -> bool:
    for child in ast.walk(node):
        if isinstance(child, ast.Call):
            func = child.func
            if isinstance(func, ast.Name) and func.id == name:
                return True
            if isinstance(func, ast.Attribute) and func.attr == name:
                return True
    return False


def _load_producers(source: Path) -> dict[str, Any]:
    """Load the real unchanged upstream functions via AST without third-party deps."""
    _, turns_tree = _read_ast(source, 'session_rules/turns.py')
    _, pb_tree = _read_ast(source, 'agent/prompt_builder.py')
    _, inbound_tree = _read_ast(source, 'gateway/run_inbound.py')
    _, busy_tree = _read_ast(source, 'gateway/session_busy_controls.py')

    # Verify canonical steer callers still route attachments through steer_media_text.
    correct_fn = _find_function(busy_tree, 'correct', 'gateway/session_busy_controls.py')
    if not _calls_name(correct_fn, 'steer_media_text'):
        raise ContractDriftError(
            'UPSTREAM_STRUCTURED_SUPPORT: gateway/session_busy_controls.py::correct '
            'no longer calls steer_media_text. Hermes may now support structured '
            'steer attachments natively — inspect upstream and simplify Wing.'
        )
    interrupt_path = source / 'tui_gateway/methods_session_interrupt.py'
    if interrupt_path.is_file():
        interrupt_src = interrupt_path.read_text(encoding='utf-8-sig')
        if 'steer_media_text' not in interrupt_src:
            raise ContractDriftError(
                'UPSTREAM_STRUCTURED_SUPPORT: tui_gateway/methods_session_interrupt.py '
                'no longer references steer_media_text. Inspect upstream steer '
                'attachment handling.'
            )

    # 1. Load steer marker / display helpers from session_rules/turns.py.
    turns_consts = {
        'STEER_DISPLAY_KIND', 'STEER_MARKER_OPEN', 'STEER_MARKER_CLOSE',
        '_STEER_MARKER_LEAD', '_NON_TEXT_PART_TYPES', '_TEXT_KEYS',
    }
    turns_funcs = {
        '_field', '_text_from_part', 'flatten_message_text',
        'steer_marker_text', 'steer_display_text',
    }
    turns_nodes: list[ast.stmt] = []
    found_turns_funcs: set[str] = set()
    for node in turns_tree.body:
        if isinstance(node, ast.Assign) and any(
            isinstance(t, ast.Name) and t.id in turns_consts for t in node.targets
        ):
            turns_nodes.append(node)
        elif isinstance(node, ast.FunctionDef) and node.name in turns_funcs:
            turns_nodes.append(node)
            found_turns_funcs.add(node.name)
    missing_turns = {'flatten_message_text', 'steer_marker_text', 'steer_display_text'} - found_turns_funcs
    if missing_turns:
        raise ContractDriftError(
            f'UPSTREAM_CONTRACT_CHANGED: session_rules/turns.py missing {sorted(missing_turns)}.'
        )
    turns_ns: dict[str, Any] = {'Any': Any, 'Mapping': Mapping, 'Optional': Optional, 're': re}
    exec(compile(ast.Module(body=turns_nodes, type_ignores=[]), 'session_rules/turns.py', 'exec'), turns_ns)

    # 2. Load format_steer_marker and steer_user_row from agent/prompt_builder.py.
    pb_nodes: list[ast.stmt] = []
    for name in ('format_steer_marker', 'steer_user_row'):
        pb_nodes.append(_find_function(pb_tree, name, 'agent/prompt_builder.py'))
    pb_ns: dict[str, Any] = {
        'Any': Any,
        'STEER_DISPLAY_KIND': turns_ns['STEER_DISPLAY_KIND'],
        'STEER_MARKER_OPEN': turns_ns['STEER_MARKER_OPEN'],
        'STEER_MARKER_CLOSE': turns_ns['STEER_MARKER_CLOSE'],
    }
    exec(compile(ast.Module(body=pb_nodes, type_ignores=[]), 'agent/prompt_builder.py', 'exec'), pb_ns)

    # 3. Load GatewayInboundMixin._prepend_inbound_media_file_notes from gateway/run_inbound.py.
    mixin_methods: list[ast.stmt] = []
    for node in inbound_tree.body:
        if isinstance(node, ast.ClassDef) and node.name == 'GatewayInboundMixin':
            for item in node.body:
                if isinstance(item, ast.FunctionDef) and item.name in (
                    '_inbound_attachment_display_name',
                    '_prepend_inbound_media_file_notes',
                ):
                    mixin_methods.append(item)
    if len(mixin_methods) != 2:
        raise ContractDriftError(
            'UPSTREAM_CONTRACT_CHANGED: gateway/run_inbound.py::GatewayInboundMixin '
            'no longer defines _inbound_attachment_display_name and '
            '_prepend_inbound_media_file_notes.'
        )
    class_node = ast.ClassDef(
        name='GatewayInboundMixin',
        bases=[],
        keywords=[],
        body=mixin_methods,
        decorator_list=[],
    )
    ast.fix_missing_locations(class_node)

    # Provide only the host-path identity function so paths pass through untouched.
    mod_cred = types.ModuleType('terminal_backends.credential_files')
    mod_cred.to_agent_visible_cache_path = lambda path, host_spill=True: path
    mod_tb = types.ModuleType('terminal_backends')
    mod_inbound = types.ModuleType('gateway.run_inbound')
    mod_gateway = types.ModuleType('gateway')

    saved_modules = {
        key: sys.modules.get(key)
        for key in (
            'terminal_backends',
            'terminal_backends.credential_files',
            'gateway',
            'gateway.run_inbound',
        )
    }
    try:
        sys.modules['terminal_backends'] = mod_tb
        sys.modules['terminal_backends.credential_files'] = mod_cred
        inbound_ns: dict[str, Any] = {
            'os': os,
            're': re,
            'Optional': Optional,
            '_RELAY_MEDIA_PREFIX': 'relay_',
            '_UNKNOWN_ATTACHMENT_NAME': 'attachment',
            'clean_attachment_filename': lambda raw: os.path.basename(str(raw or '').strip()),
        }
        exec(
            compile(ast.Module(body=[class_node], type_ignores=[]), 'gateway/run_inbound.py', 'exec'),
            inbound_ns,
        )
        mod_inbound.GatewayInboundMixin = inbound_ns['GatewayInboundMixin']
        sys.modules['gateway'] = mod_gateway
        sys.modules['gateway.run_inbound'] = mod_inbound

        # 4. Load steer_media_text from gateway/session_busy_controls.py.
        steer_fn = _find_function(busy_tree, 'steer_media_text', 'gateway/session_busy_controls.py')
        steer_ns: dict[str, Any] = {}
        exec(
            compile(ast.Module(body=[steer_fn], type_ignores=[]), 'gateway/session_busy_controls.py', 'exec'),
            steer_ns,
        )
        return {
            'steer_media_text': steer_ns['steer_media_text'],
            'prepend_inbound_media_file_notes': inbound_ns['GatewayInboundMixin']._prepend_inbound_media_file_notes,
            'steer_user_row': pb_ns['steer_user_row'],
            'steer_display_text': turns_ns['steer_display_text'],
            '_restore_modules': saved_modules,
            '_active_modules': {
                'terminal_backends': mod_tb,
                'terminal_backends.credential_files': mod_cred,
                'gateway': mod_gateway,
                'gateway.run_inbound': mod_inbound,
            },
        }
    except Exception:
        for key, previous in saved_modules.items():
            if previous is None:
                sys.modules.pop(key, None)
            else:
                sys.modules[key] = previous
        raise


def _restore_modules(saved: dict[str, Any]) -> None:
    for key, previous in saved.items():
        if previous is None:
            sys.modules.pop(key, None)
        else:
            sys.modules[key] = previous


def _assert_not_yet_structured(row: dict[str, Any], display_text: Optional[str], image_path: str) -> None:
    """Fail loudly if Hermes starts emitting structured steer attachments natively."""
    if 'attachments' in row or isinstance(row.get('content'), list):
        raise ContractDriftError(
            'UPSTREAM_STRUCTURED_SUPPORT: steer_user_row now returns structured '
            f'attachments/parts ({sorted(row.keys())}). Wing can adopt the native '
            'field and simplify or retire leading-note parsing.'
        )
    if display_text is None:
        raise ContractDriftError(
            'UPSTREAM_CONTRACT_CHANGED: steer_display_text returned None for a '
            'freshly built steer_user_row.'
        )
    if f'@image:{image_path}' in display_text or f'[Image attached at: {image_path}]' in display_text:
        raise ContractDriftError(
            'UPSTREAM_STRUCTURED_SUPPORT: steer_media_text now emits native '
            '@image:/[Image attached at:] references instead of the prose note. '
            'Wing can retire the leading steer-note parser.'
        )
    if '[The user ' not in display_text:
        raise ContractDriftError(
            'UPSTREAM_STRUCTURED_SUPPORT: steer_display_text no longer contains '
            'the `[The user ...]` prose note (Hermes may now strip it server-side '
            'or emit structured attachment metadata).'
        )


def build_contract_payload(source: Path, revision: str) -> dict[str, Any]:
    producers = _load_producers(source)
    saved = producers['_restore_modules']
    try:
        sys.modules.update(producers['_active_modules'])
        steer_media_text = producers['steer_media_text']
        prepend_inbound = producers['prepend_inbound_media_file_notes']
        steer_user_row = producers['steer_user_row']
        steer_display_text = producers['steer_display_text']

        img1 = (
            '/home/hermes/.hermes/profiles/assistant/cache/documents/native-inputs/'
            'b71658fdf71a16245d44a63581306d75899dd731b0c035b9cd4cb8829cc22d41/'
            'upload_pfy8ljyb.jpg'
        )
        img2 = '/server/native-inputs/a1b2/my photo (2).png'
        vid = '/server/native-inputs/c3d4/clip.mp4'
        aud = '/server/native-inputs/e5f6/voice.m4a'

        def make_steer_row(row_id: int, text: str, paths: list[str], mimes: list[str], *, with_display: bool = True) -> dict[str, Any]:
            delivered = steer_media_text(text, paths, mimes)
            row = dict(steer_user_row(delivered))
            row['id'] = row_id
            projected = steer_display_text(row)
            if paths and any(m.startswith('image/') for m in mimes):
                _assert_not_yet_structured(row, projected, paths[0])
            if with_display and projected is not None:
                row['display_content'] = projected
            return row

        single_row = make_steer_row(1001, 'This is where they will go', [img1], ['image/jpeg'])
        raw_only_row = make_steer_row(1002, 'This is where they will go', [img1], ['image/jpeg'], with_display=False)
        image_only_row = make_steer_row(1003, '', [img1], ['image/jpeg'])
        multi_row = make_steer_row(1004, 'Compare both', [img1, img2], ['image/jpeg', 'image/png'])
        mixed_row = make_steer_row(
            1005,
            '@file:/server/notes.txt\n\nCheck all of these',
            [img1, aud, vid],
            ['image/jpeg', 'audio/mp4', 'video/mp4'],
        )
        inbound_text = prepend_inbound('Check these clips', [aud], [vid], {aud: 'voice.m4a', vid: 'clip.mp4'}).strip()
        inbound_row = {'id': 1006, 'role': 'user', 'content': inbound_text}

        return {
            'upstream_revision': revision,
            'cases': [
                {
                    'name': 'single_image_steer_with_caption',
                    'row': single_row,
                    'expected_text': 'This is where they will go',
                    'expected_raw_copy': single_row['display_content'],
                    'expected_attachments': [
                        {'target': img1, 'name': 'upload_pfy8ljyb.jpg', 'is_image': True, 'is_video': False},
                    ],
                },
                {
                    'name': 'single_image_steer_without_display_content',
                    'row': raw_only_row,
                    'expected_text': 'This is where they will go',
                    'expected_attachments': [
                        {'target': img1, 'name': 'upload_pfy8ljyb.jpg', 'is_image': True, 'is_video': False},
                    ],
                },
                {
                    'name': 'image_only_steer',
                    'row': image_only_row,
                    'expected_text': '',
                    'expected_attachments': [
                        {'target': img1, 'name': 'upload_pfy8ljyb.jpg', 'is_image': True, 'is_video': False},
                    ],
                },
                {
                    'name': 'multi_image_steer_with_spaces',
                    'row': multi_row,
                    'expected_text': 'Compare both',
                    'expected_attachments': [
                        {'target': img1, 'name': 'upload_pfy8ljyb.jpg', 'is_image': True, 'is_video': False},
                        {'target': img2, 'name': 'my photo (2).png', 'is_image': True, 'is_video': False},
                    ],
                },
                {
                    'name': 'mixed_steer_image_audio_video_and_file',
                    'row': mixed_row,
                    'expected_text': 'Check all of these',
                    'expected_attachments': [
                        {'target': img1, 'name': 'upload_pfy8ljyb.jpg', 'is_image': True, 'is_video': False},
                        {'target': vid, 'name': 'clip.mp4', 'is_image': False, 'is_video': True},
                        {'target': aud, 'name': 'voice.m4a', 'is_image': False, 'is_video': False},
                        {'target': '/server/notes.txt', 'name': 'notes.txt', 'is_image': False, 'is_video': False},
                    ],
                },
                {
                    'name': 'inbound_audio_and_video_turn',
                    'row': inbound_row,
                    'expected_text': 'Check these clips',
                    'expected_attachments': [
                        {'target': vid, 'name': 'clip.mp4', 'is_image': False, 'is_video': True},
                        {'target': aud, 'name': 'voice.m4a', 'is_image': False, 'is_video': False},
                    ],
                },
            ],
        }
    finally:
        _restore_modules(saved)


def verify_with_flutter(payload: dict[str, Any], *, flutter_bin: str = 'flutter') -> subprocess.CompletedProcess[str]:
    with tempfile.NamedTemporaryFile(
        mode='w',
        encoding='utf-8',
        prefix='wing-upstream-attach-fixture-',
        suffix='.json',
        delete=False,
    ) as handle:
        json.dump(payload, handle)
        fixture_path = handle.name
    try:
        env = {**os.environ, 'WING_UPSTREAM_ATTACHMENT_FIXTURE': fixture_path}
        return subprocess.run(
            [flutter_bin, 'test', '--no-pub', str(DART_VERIFIER)],
            cwd=ROOT,
            env=env,
            text=True,
            capture_output=True,
            timeout=120,
        )
    finally:
        Path(fixture_path).unlink(missing_ok=True)


def run_check(hermes_source: Optional[Path] = None, *, flutter_bin: str = 'flutter') -> tuple[int, str]:
    try:
        if hermes_source is not None:
            revision = checkout_revision(hermes_source)
            payload = build_contract_payload(hermes_source, revision)
        else:
            with tempfile.TemporaryDirectory(prefix='wing-upstream-attach-check-') as tmp:
                checkout = Path(tmp) / 'hermes-agent'
                revision = clone_upstream_main(checkout)
                payload = build_contract_payload(checkout, revision)
    except ContractDriftError as exc:
        return 1, f'{exc}\n'

    result = verify_with_flutter(payload, flutter_bin=flutter_bin)
    combined = (result.stdout or '') + (result.stderr or '')
    if result.returncode == 0:
        summary = (
            f'Verified {len(payload["cases"])} upstream Hermes attachment-note '
            f'cases at {payload["upstream_revision"]}.\n'
        )
        return 0, summary
    return result.returncode, combined


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        '--hermes-source',
        type=Path,
        default=None,
        help='Optional local NousResearch/hermes-agent checkout; clones official main when omitted.',
    )
    parser.add_argument('--flutter', default='flutter', help='Flutter executable to run the verifier with.')
    args = parser.parse_args(argv)
    code, output = run_check(args.hermes_source, flutter_bin=args.flutter)
    stream = sys.stdout if code == 0 else sys.stderr
    if output:
        stream.write(output)
    return code


if __name__ == '__main__':
    raise SystemExit(main())
