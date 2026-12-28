"""Offline proofs for the upstream Hermes attachment-note drift detector."""
from __future__ import annotations

from pathlib import Path
import shutil
import tempfile
import textwrap
import unittest

from tools.qa import check_upstream_attachment_notes as checker


TURNS_PY = textwrap.dedent('''\
    from typing import Any, Mapping, Optional

    _NON_TEXT_PART_TYPES = {"image", "image_url", "input_image", "audio", "input_audio"}
    _TEXT_KEYS = ("text", "content", "input_text", "output_text", "summary_text")

    def _field(value: Any, key: str) -> Any:
        return value.get(key) if isinstance(value, Mapping) else getattr(value, key, None)

    def _text_from_part(part: Any) -> str:
        if part is None:
            return ""
        if isinstance(part, str):
            return part
        if str(_field(part, "type") or "").strip().lower() in _NON_TEXT_PART_TYPES:
            return ""
        for key in _TEXT_KEYS:
            text = _field(part, key)
            if isinstance(text, str):
                return text
        return ""

    def flatten_message_text(content: Any, *, sep: str = "\\n") -> str:
        if content is None:
            return ""
        if isinstance(content, str):
            return content
        if isinstance(content, list):
            return sep.join(chunk for chunk in map(_text_from_part, content) if chunk)
        return str(content)

    STEER_DISPLAY_KIND = "steer"
    STEER_MARKER_OPEN = "[OUT-OF-BAND USER MESSAGE — direct]"
    STEER_MARKER_CLOSE = "[/OUT-OF-BAND USER MESSAGE]"
    _STEER_MARKER_LEAD = "[OUT-OF-BAND USER MESSAGE"

    def steer_marker_text(text: Any) -> Optional[str]:
        if not isinstance(text, str) or not text:
            return None
        start = text.find(STEER_MARKER_OPEN)
        if start == -1:
            return None
        start += len(STEER_MARKER_OPEN)
        end = text.find(STEER_MARKER_CLOSE, start)
        if end == -1:
            return None
        return text[start:end].strip() or None

    def steer_display_text(message: Mapping[str, Any]) -> Optional[str]:
        sidecar = message.get("api_content")
        return steer_marker_text(flatten_message_text(message.get("content"))) or (
            steer_marker_text(sidecar) if isinstance(sidecar, str) else None
        )
''')

PROMPT_BUILDER_PY = textwrap.dedent('''\
    from typing import Any

    def format_steer_marker(steer_text: str) -> str:
        return f"\\n\\n{STEER_MARKER_OPEN}\\n{steer_text}\\n{STEER_MARKER_CLOSE}"

    def steer_user_row(steer_text: str) -> dict[str, Any]:
        return {
            "role": "user",
            "content": format_steer_marker(steer_text).lstrip(),
            "display_kind": STEER_DISPLAY_KIND,
        }
''')

RUN_INBOUND_PY = textwrap.dedent('''\
    import os
    import re
    from typing import Optional

    class GatewayInboundMixin:
        @staticmethod
        def _inbound_attachment_display_name(path: str, original_name: str = "") -> tuple[str, Optional[str]]:
            from terminal_backends.credential_files import to_agent_visible_cache_path
            basename = os.path.basename(path)
            name = os.path.basename(original_name.strip()) if original_name else ""
            visible = to_agent_visible_cache_path(path, host_spill=os.path.isabs(path))
            if not name:
                name = basename
            return re.sub(r'[^\\w.\\- ]', '_', name), visible

        @classmethod
        def _prepend_inbound_media_file_notes(
            cls, message_text: str, audio_file_paths: list[str], video_paths: list[str],
            original_names: Optional[dict[str, str]] = None,
        ) -> str:
            names = original_names or {}
            for kind, noun, verb, tool, paths in (
                ("an audio file attachment", "audio", "transcribe or process", "a transcription or media tool", audio_file_paths),
                ("a video attachment", "video", "inspect or process", "a video analysis or media tool", video_paths),
            ):
                for _path in paths:
                    _display, _agent_path = cls._inbound_attachment_display_name(_path, names.get(_path, ""))
                    message_text = (
                        f"[The user sent {kind}: '{_display}'. "
                        f"It is saved at: {_agent_path}. "
                        f"Its content is not inlined here. If the user's request involves "
                        f"what the {noun} contains, {verb} it yourself — for "
                        f"example by passing the path to {tool} — "
                        f"instead of asking the user to describe it. Only ask what to do "
                        f"with it if their intent is genuinely unclear.]"
                        f"\\n\\n{message_text}"
                    )
            return message_text
''')

BUSY_CONTROLS_PY = textwrap.dedent('''\
    def steer_media_text(text, paths, mimes):
        from gateway.run_inbound import GatewayInboundMixin
        images = [path for path, mime in zip(paths, mimes) if mime.startswith('image/')]
        audio = [path for path, mime in zip(paths, mimes) if mime.startswith('audio/')]
        video = [path for path, mime in zip(paths, mimes) if mime.startswith('video/')]
        notes = GatewayInboundMixin._prepend_inbound_media_file_notes('', audio, video).strip()
        image_notes = '\\n\\n'.join(
            f"[The user attached an image with this message. It is saved at: {path}. Its content is not "
            f"inlined here: look at it yourself with vision_analyze using image_url: {path} instead of asking "
            f"the user to describe it.]" for path in images)
        return '\\n\\n'.join(part for part in (image_notes, notes, text.strip()) if part)

    async def correct(connection, ref, params, *, verb):
        return steer_media_text(params['text'], [], [])
''')

INTERRUPT_PY = 'from gateway.session_busy_controls import steer_media_text\n'


def _write_fixture(root: Path, *, busy: str = BUSY_CONTROLS_PY, prompt_builder: str = PROMPT_BUILDER_PY) -> Path:
    files = {
        'session_rules/turns.py': TURNS_PY,
        'agent/prompt_builder.py': prompt_builder,
        'gateway/run_inbound.py': RUN_INBOUND_PY,
        'gateway/session_busy_controls.py': busy,
        'tui_gateway/methods_session_interrupt.py': INTERRUPT_PY,
    }
    for relative, content in files.items():
        target = root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding='utf-8')
    return root


class UpstreamAttachmentNotesCheckTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.flutter = shutil.which('flutter')

    def test_current_upstream_shape_passes_flutter_verifier(self) -> None:
        if not self.flutter:
            self.skipTest('flutter executable not on PATH')
        with tempfile.TemporaryDirectory(prefix='wing-upstream-ok-') as tmp:
            code, output = checker.run_check(_write_fixture(Path(tmp)), flutter_bin=self.flutter)
        self.assertEqual(code, 0, output)
        self.assertIn('Verified 6 upstream Hermes attachment-note cases', output)

    def test_reworded_image_note_triggers_drift_failure(self) -> None:
        if not self.flutter:
            self.skipTest('flutter executable not on PATH')
        reworded = BUSY_CONTROLS_PY.replace('instead of asking', 'rather than asking')
        with tempfile.TemporaryDirectory(prefix='wing-upstream-reword-') as tmp:
            code, output = checker.run_check(
                _write_fixture(Path(tmp), busy=reworded),
                flutter_bin=self.flutter,
            )
        self.assertNotEqual(code, 0)
        self.assertIn('DRIFT in case "single_image_steer_with_caption"', output)
        self.assertIn('rather than asking', output)

    def test_structured_steer_adoption_is_detected(self) -> None:
        structured = BUSY_CONTROLS_PY.replace(
            'f"[The user attached an image with this message. It is saved at: {path}. Its content is not "\n'
            '        f"inlined here: look at it yourself with vision_analyze using image_url: {path} instead of asking "\n'
            '        f"the user to describe it.]"',
            'f"@image:{path}"',
        )
        with tempfile.TemporaryDirectory(prefix='wing-upstream-structured-') as tmp:
            code, output = checker.run_check(_write_fixture(Path(tmp), busy=structured))
        self.assertNotEqual(code, 0)
        self.assertIn('UPSTREAM_STRUCTURED_SUPPORT', output)

    def test_removed_steer_media_text_call_is_detected(self) -> None:
        replaced = BUSY_CONTROLS_PY.replace(
            "return steer_media_text(params['text'], [], [])",
            "return params['text']",
        )
        with tempfile.TemporaryDirectory(prefix='wing-upstream-removed-') as tmp:
            code, output = checker.run_check(_write_fixture(Path(tmp), busy=replaced))
        self.assertNotEqual(code, 0)
        self.assertIn('UPSTREAM_STRUCTURED_SUPPORT', output)


if __name__ == '__main__':
    unittest.main()
