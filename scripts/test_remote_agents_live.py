#!/usr/bin/env python3
"""End-to-end Android emulator acceptance for Wing Remote Agents against a live
unmodified upstream Hermes gateway running wing-hermes-plugin 0.7.0 and a live
A2A v3 HTTP peer.

Owns:
- Isolated temporary HERMES_HOME with real `hermes gateway run` (default + ops-bot + travel)
- Real packaged `wing-hermes-plugin` installed on `default` and `ops-bot` (absent on `travel`)
- Real local A2A v3 HTTP peer (Agent Card discovery, Bearer auth, SendMessage,
  HMAC-SHA256 signed push notification callbacks to Hermes's live HostBroker)
- Exclusively owned disposable API36 Android emulator via `tools/qa/run_notification_gate.py`
- Real Android screencap export (`adb exec-out screencap -p`) at every milestone
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager, nullcontext
import hashlib
import hmac
import http.cookiejar
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import parse_qs, urlsplit
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
WORKSPACE = ROOT.parent
sys.path.insert(0, str(ROOT))
from scripts.test import fingerprint, stop_process_group  # noqa: E402
from scripts.test_journeys import verdict  # noqa: E402
from scripts.test_vanilla_hermes import (  # noqa: E402
    backend_environment,
    cleanup_signals,
    flutter_environment,
    local_request,
    private_file,
)
from tools.qa import run_notification_gate as android  # noqa: E402

TARGET = "integration_test/remote_agents_live_test.dart"
PACKAGE = "com.tarkilhk.wing.notificationqa"
EXPECTED = frozenset({
    "remote agents full end-to-end lifecycle against live Hermes and A2A peer",
})
EXPECTED_SECRET = "e2e-live-secret-123456"


def _reserve_port() -> int:
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


def _install_plugin_package(plugin_source: Path, dest_dir: Path) -> None:
    """Install the exact files shipped by wing-hermes-plugin/scripts/package.py."""
    sys.path.insert(0, str(plugin_source))
    try:
        from scripts.package import FILES as PLUGIN_FILES  # type: ignore
    finally:
        sys.path.pop(0)
    if dest_dir.exists():
        shutil.rmtree(dest_dir)
    for rel in PLUGIN_FILES:
        src = plugin_source / rel
        dst = dest_dir / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        raise ValueError("Unexpected redirect from owned local service")


class _AuthedHermesClient:
    def __init__(self, origin: str, username: str, password: str):
        self.origin = origin
        self.username = username
        self.password = password
        self.cookies = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}),
            _NoRedirect(),
            urllib.request.HTTPCookieProcessor(self.cookies),
        )

    def login(self) -> None:
        self.post(
            "/auth/password-login",
            {"provider": "basic", "username": self.username, "password": self.password},
        )

    def get(self, path: str) -> dict:
        req = urllib.request.Request(self.origin + path)
        with self.opener.open(req, timeout=30) as resp:
            return json.load(resp)

    def post(self, path: str, body: dict) -> dict:
        req = urllib.request.Request(
            self.origin + path,
            data=json.dumps(body).encode("utf-8"),
            headers={"Content-Type": "application/json"},
        )
        with self.opener.open(req, timeout=30) as resp:
            return json.load(resp)


class LiveA2APeerAndController:
    """Serves a real A2A v3 HTTP peer + E2E screenshot/dispatch hooks on loopback."""

    def __init__(
        self,
        *,
        plugin_source: Path,
        output: Path,
        expected_secret: str,
    ):
        self.plugin_source = plugin_source
        self.output = output
        self.expected_secret = expected_secret
        self.port = _reserve_port()
        self.serial: str | None = None
        self.hermes_home: Path | None = None
        self.hermes_client: _AuthedHermesClient | None = None
        self.dispatches: list[dict] = []
        self.callbacks: list[dict] = []
        self.captured_screens: list[str] = []
        self._lock = threading.Lock()
        self._server: ThreadingHTTPServer | None = None
        self._thread: threading.Thread | None = None

    def start(self) -> None:
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, fmt, *args):
                # Keep stdout clean; peer events are captured in receipt.json.
                pass

            def _send_json(self, code: int, payload: dict) -> None:
                body = json.dumps(payload).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def _read_json(self) -> dict:
                length = int(self.headers.get("Content-Length", "0") or "0")
                raw = self.rfile.read(length) if length > 0 else b"{}"
                return json.loads(raw.decode("utf-8"))

            def do_GET(self):
                parsed = urlsplit(self.path)
                if parsed.path == "/.well-known/agent-card.json":
                    auth = self.headers.get("Authorization", "")
                    if auth and auth != f"Bearer {owner.expected_secret}":
                        self._send_json(401, {"error": "invalid bearer token"})
                        return
                    self._send_json(
                        200,
                        {
                            "name": "Pi SRE",
                            "description": (
                                "Homelab observability, log triage, and alert "
                                "verification agent."
                            ),
                            "version": "1.2.0",
                            "url": f"http://127.0.0.1:{owner.port}/a2a",
                            "supportedInterfaces": [
                                {
                                    "protocolBinding": "JSONRPC",
                                    "protocolVersion": "1.0",
                                    "url": f"http://127.0.0.1:{owner.port}/a2a",
                                }
                            ],
                            "capabilities": {"pushNotifications": True},
                            "skills": [
                                {
                                    "id": "log-triage",
                                    "name": "Log triage",
                                    "description": "Correlate recurring service errors",
                                },
                                {
                                    "id": "alert-verify",
                                    "name": "Alert verify",
                                    "description": "Separate live incidents from stale alerts",
                                },
                            ],
                        },
                    )
                    return
                if parsed.path == "/_e2e/health":
                    self._send_json(200, {"ok": True})
                    return
                self._send_json(404, {"error": "not found"})

            def do_POST(self):
                parsed = urlsplit(self.path)
                if parsed.path == "/a2a":
                    self._handle_a2a()
                    return
                if parsed.path in ("/v1/chat/completions", "/chat/completions"):
                    self._handle_mock_llm()
                    return
                if parsed.path == "/_e2e/capture":
                    self._handle_capture(parse_qs(parsed.query))
                    return
                if parsed.path == "/_e2e/dispatch":
                    self._handle_dispatch()
                    return
                self._send_json(404, {"error": "not found"})

            def _handle_mock_llm(self) -> None:
                body = self._read_json()
                messages = body.get("messages") or []
                last_user = ""
                for msg in reversed(messages):
                    if isinstance(msg, dict) and msg.get("role") == "user":
                        content = msg.get("content")
                        if isinstance(content, str):
                            last_user = content
                            break
                if "180 recurring" in last_user or "needs_input" in last_user:
                    reply = (
                        "**Pi SRE** found **180 recurring Home Assistant errors** "
                        "(status code 1) across 168 log partitions.\n\n"
                        "Before continuing, it asks whether you'd like it to also "
                        "inspect container OOM logs for Home Assistant."
                    )
                else:
                    reply = (
                        "### Six-hour application error summary\n\n"
                        "**Pi SRE** verified all **168 log partitions** across 9 services. "
                        "All 10 alert findings reproduced cleanly with zero collection failures."
                    )
                if body.get("stream"):
                    chunk_id = f"chatcmpl-{secrets.token_hex(4)}"
                    created = int(time.time())
                    events = [
                        {
                            "id": chunk_id,
                            "object": "chat.completion.chunk",
                            "created": created,
                            "model": body.get("model", "mock-hermes"),
                            "choices": [
                                {
                                    "index": 0,
                                    "delta": {"role": "assistant", "content": reply},
                                    "finish_reason": None,
                                }
                            ],
                        },
                        {
                            "id": chunk_id,
                            "object": "chat.completion.chunk",
                            "created": created,
                            "model": body.get("model", "mock-hermes"),
                            "choices": [
                                {"index": 0, "delta": {}, "finish_reason": "stop"}
                            ],
                        },
                    ]
                    payload_bytes = (
                        "".join(f"data: {json.dumps(e)}\n\n" for e in events)
                        + "data: [DONE]\n\n"
                    ).encode("utf-8")
                    self.send_response(200)
                    self.send_header("Content-Type", "text/event-stream")
                    self.send_header("Content-Length", str(len(payload_bytes)))
                    self.end_headers()
                    self.wfile.write(payload_bytes)
                    return
                self._send_json(
                    200,
                    {
                        "id": f"chatcmpl-{secrets.token_hex(4)}",
                        "object": "chat.completion",
                        "created": int(time.time()),
                        "model": body.get("model", "mock-hermes"),
                        "choices": [
                            {
                                "index": 0,
                                "message": {"role": "assistant", "content": reply},
                                "finish_reason": "stop",
                            }
                        ],
                        "usage": {
                            "prompt_tokens": 42,
                            "completion_tokens": 36,
                            "total_tokens": 78,
                        },
                    },
                )

            def _handle_a2a(self) -> None:
                auth = self.headers.get("Authorization", "")
                if auth != f"Bearer {owner.expected_secret}":
                    self._send_json(401, {"error": "missing or wrong bearer token"})
                    return
                body = self._read_json()
                req_id = body.get("id", "rpc-1")
                params = body.get("params") or {}
                message = params.get("message") or {}
                context_id = message.get("contextId") or ""
                parts = message.get("parts") or []
                prompt_text = ""
                for part in parts:
                    if isinstance(part, dict) and isinstance(part.get("text"), str):
                        prompt_text = part["text"]
                        break
                cfg_obj = params.get("configuration") or {}
                push = (
                    cfg_obj.get("taskPushNotificationConfig")
                    or cfg_obj.get("pushNotificationConfig")
                    or {}
                )
                callback_url = push.get("url", "")
                if not context_id or not callback_url:
                    self._send_json(
                        400, {"error": "missing contextId or taskPushNotificationConfig.url"}
                    )
                    return

                with owner._lock:
                    owner.dispatches.append(
                        {
                            "context_id": context_id,
                            "prompt_text": prompt_text,
                            "callback_url": callback_url,
                        }
                    )

                is_completed = "[completed]" in prompt_text.lower()

                def send_signed_callback() -> None:
                    time.sleep(0.35)
                    if is_completed:
                        state = "TASK_STATE_COMPLETED"
                        data = {
                            "summary": (
                                "Verified 168 log partitions across 9 services. "
                                "All 10 alert findings reproduced cleanly with zero collection failures."
                            ),
                            "evidence": [
                                "loki://app/home-assistant?window=6h",
                                "partitions:168/168",
                            ],
                        }
                    else:
                        state = "TASK_STATE_INPUT_REQUIRED"
                        data = {
                            "summary": (
                                "Found 180 recurring Home Assistant status code 1 errors "
                                "in the 6-hour window across 168 partitions."
                            ),
                            "question": (
                                "Should I also inspect container OOM logs for Home Assistant?"
                            ),
                            "evidence": [
                                "loki://app/home-assistant?window=6h",
                                "count:180",
                            ],
                        }
                    payload = {
                        "task": {
                            "id": context_id,
                            "contextId": context_id,
                            "status": {
                                "state": state,
                                "message": {
                                    "messageId": f"msg-{secrets.token_hex(4)}",
                                    "role": "ROLE_AGENT",
                                    "parts": [{"data": data}],
                                },
                            },
                        }
                    }
                    raw = json.dumps(payload, separators=(",", ":")).encode("utf-8")
                    sig = (
                        "sha256="
                        + hmac.new(
                            owner.expected_secret.encode("utf-8"), raw, hashlib.sha256
                        ).hexdigest()
                    )
                    req = urllib.request.Request(
                        callback_url,
                        data=raw,
                        headers={
                            "Content-Type": "application/a2a+json",
                            "X-A2A-Signature": sig,
                        },
                        method="POST",
                    )
                    opener = urllib.request.build_opener(
                        urllib.request.ProxyHandler({}), _NoRedirect()
                    )
                    status_code = 0
                    err_text = None
                    try:
                        with opener.open(req, timeout=15) as resp:
                            status_code = resp.status
                    except Exception as exc:  # pragma: no cover - diagnostic capture
                        err_text = f"{type(exc).__name__}: {exc}"
                    with owner._lock:
                        owner.callbacks.append(
                            {
                                "context_id": context_id,
                                "state": state,
                                "status_code": status_code,
                                "error": err_text,
                            }
                        )

                threading.Thread(target=send_signed_callback, daemon=True).start()
                self._send_json(
                    200,
                    {
                        "jsonrpc": "2.0",
                        "id": req_id,
                        "result": {
                            "task": {
                                "id": context_id,
                                "contextId": context_id,
                                "status": {"state": "TASK_STATE_WORKING"},
                            }
                        },
                    },
                )

            def _handle_capture(self, query: dict) -> None:
                name = (query.get("name") or ["frame"])[0]
                safe = "".join(c if c.isalnum() or c in "-_" else "_" for c in name)
                if not owner.serial:
                    self._send_json(500, {"error": "emulator serial not attached"})
                    return
                png = subprocess.check_output(
                    ["adb", "-s", owner.serial, "exec-out", "screencap", "-p"],
                    timeout=25,
                )
                target = owner.output / f"{safe}.png"
                target.write_bytes(png)
                with owner._lock:
                    owner.captured_screens.append(target.name)
                print(f"[e2e] captured {target.name} ({len(png)} bytes)", flush=True)
                self._send_json(200, {"ok": True, "file": target.name, "bytes": len(png)})

            def _handle_dispatch(self) -> None:
                body = self._read_json()
                profile = str(body.get("profile") or "default")
                session_id = str(body.get("session_id") or "")
                agent = str(body.get("agent") or "pi-sre")
                task = str(body.get("task") or "")
                follow_up_to = body.get("follow_up_to")
                if not owner.hermes_home or not owner.hermes_client:
                    self._send_json(500, {"error": "hermes backend not attached"})
                    return
                sock_path = (
                    owner.hermes_home / "plugin-data" / "wing" / "a2a" / "broker.sock"
                )
                rpc_payload = {
                    "action": "dispatch",
                    "origin_profile": profile,
                    "session_id": session_id,
                    "agent": agent,
                    "task": task,
                    "follow_up_to": str(follow_up_to or ""),
                }
                wire = (
                    json.dumps(rpc_payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
                    + b"\n"
                )
                sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                sock.settimeout(30.0)
                try:
                    sock.connect(str(sock_path))
                    sock.sendall(wire)
                    chunks = bytearray()
                    while len(chunks) <= 65536:
                        chunk = sock.recv(4096)
                        if not chunk:
                            break
                        chunks.extend(chunk)
                        if b"\n" in chunk:
                            break
                    result = json.loads(bytes(chunks).split(b"\n", 1)[0].decode("utf-8"))
                finally:
                    sock.close()

                if "error" in result or not result.get("request_id"):
                    self._send_json(502, {"ok": False, "broker_result": result})
                    return

                request_id = result["request_id"]
                # Wait for real callback + real Hermes gateway delivery into the session!
                delivered_row = None
                deadline = time.monotonic() + 30.0
                while time.monotonic() < deadline:
                    try:
                        listing = owner.hermes_client.get(
                            f"/api/plugins/wing/a2a/v1/requests?origin_profile={profile}&limit=20"
                        )
                        for row in listing.get("requests") or []:
                            status_val = row.get("delivery_status") or row.get("status")
                            if row.get("id") == request_id and status_val == "delivered":
                                delivered_row = row
                                break
                        if delivered_row is not None:
                            break
                    except Exception:
                        pass
                    time.sleep(0.25)

                if delivered_row is None:
                    self._send_json(
                        504,
                        {
                            "ok": False,
                            "request_id": request_id,
                            "error": "Timed out waiting for Hermes delivery of signed A2A callback",
                            "callbacks": list(owner.callbacks),
                        },
                    )
                    return

                self._send_json(
                    200,
                    {
                        "ok": True,
                        "request_id": request_id,
                        "row": delivered_row,
                    },
                )

        self._server = ThreadingHTTPServer(("127.0.0.1", self.port), Handler)
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        if self._server is not None:
            self._server.shutdown()
            self._server.server_close()
            self._server = None


@contextmanager
def owned_remote_agents_backend(
    hermes_source: Path,
    plugin_source: Path,
    output: Path,
    peer: LiveA2APeerAndController,
    *,
    startup_timeout: float = 120,
):
    with tempfile.TemporaryDirectory(prefix="wing-remote-e2e-") as directory:
        temporary = Path(directory)
        env = backend_environment(hermes_source, temporary, os.environ)
        env["HERMES_DISABLE_LAZY_INSTALLS"] = "1"
        a2a_port = _reserve_port()
        env["HERMES_A2A_BIND"] = "127.0.0.1"
        env["HERMES_A2A_PORT"] = str(a2a_port)
        for key in (
            "HOME",
            "HERMES_HOME",
            "TMPDIR",
            "XDG_CONFIG_HOME",
            "XDG_CACHE_HOME",
            "XDG_DATA_HOME",
        ):
            Path(env[key]).mkdir(parents=True, exist_ok=True, mode=0o700)
        home = Path(env["HERMES_HOME"])
        hermes_port = _reserve_port()
        username, password = "wing-ci", secrets.token_urlsafe(24)
        origin = f"http://127.0.0.1:{hermes_port}"

        # Install our real packaged wing-hermes-plugin 0.7.0 onto default.
        _install_plugin_package(plugin_source, home / "plugins" / "wing")

        with private_file(home / "config.yaml") as cfg:
            cfg.write(
                f"webapp:\n"
                f"  enabled: true\n"
                f"  host: 127.0.0.1\n"
                f"  port: {hermes_port}\n"
                f"  public_url: http://wing-ci.test\n"
                f"dashboard:\n"
                f"  basic_auth:\n"
                f"    username: {username}\n"
                f"    password: {password}\n"
                f"plugins:\n"
                f"  enabled:\n"
                f"    - wing\n"
                f"platform_toolsets:\n"
                f"  cli:\n"
                f"    - hermes-cli\n"
                f"    - wing_a2ui\n"
                f"    - wing_email\n"
                f"    - wing_a2a\n"
            )
        (home / ".env").write_text("")
        (home / ".no-bundled-skills").write_text(
            "Disposable profile: essential stock skills only.\n"
        )

        defines = temporary / "android-defines.json"
        with private_file(defines) as stream:
            json.dump(
                {
                    "HERMES_TEST_PORT": hermes_port,
                    "HERMES_TEST_USERNAME": username,
                    "HERMES_TEST_PASSWORD": password,
                    "A2A_PEER_PORT": peer.port,
                    "A2A_BROKER_PORT": a2a_port,
                    "A2A_SHARED_SECRET": peer.expected_secret,
                },
                stream,
            )

        # Pre-seed sibling profiles BEFORE gateway startup so Hermes loads
        # ops-bot's wing-hermes-plugin 0.7.0 and registers wing_a2a on boot,
        # while travel deliberately has no wing plugin (testing Deploy Wing).
        ops_home = home / "profiles" / "ops-bot"
        ops_home.mkdir(parents=True, exist_ok=True, mode=0o700)
        _install_plugin_package(plugin_source, ops_home / "plugins" / "wing")
        with private_file(ops_home / "config.yaml") as cfg:
            cfg.write(
                f"plugins:\n"
                f"  enabled:\n"
                f"    - wing\n"
                f"model:\n"
                f"  provider: custom\n"
                f"  default: mock-hermes\n"
                f"  base_url: http://127.0.0.1:{peer.port}/v1\n"
            )
        (ops_home / ".env").write_text("OPENAI_API_KEY=mock-e2e-key\n")
        (ops_home / ".no-bundled-skills").write_text(
            "Disposable profile: essential stock skills only.\n"
        )

        travel_home = home / "profiles" / "travel"
        travel_home.mkdir(parents=True, exist_ok=True, mode=0o700)
        with private_file(travel_home / "config.yaml") as cfg:
            json.dump({}, cfg)
        (travel_home / ".env").write_text("")
        (travel_home / ".no-bundled-skills").write_text(
            "Disposable profile: essential stock skills only.\n"
        )

        command = [
            str(hermes_source / ".venv/bin/python"),
            "-m",
            "hermes_cli.main",
            "gateway",
            "run",
        ]
        with private_file(output / "backend.log") as log:
            process = subprocess.Popen(
                command,
                cwd=hermes_source,
                env=env,
                stdout=log,
                stderr=subprocess.STDOUT,
                start_new_session=True,
            )
            try:
                deadline = time.monotonic() + startup_timeout
                while time.monotonic() < deadline:
                    if process.poll() is not None:
                        raise RuntimeError(
                            "Live Hermes exited during startup; inspect backend.log"
                        )
                    try:
                        local_request(hermes_port, "/api/health")
                        break
                    except (OSError, ValueError):
                        pass
                    time.sleep(0.15)
                else:
                    raise TimeoutError("Live Hermes startup timed out")

                client = _AuthedHermesClient(origin, username, password)
                client.login()

                # Wait until Wing Companion's A2A HostBroker is ready and serving API.
                broker_ready_deadline = time.monotonic() + 30.0
                host_cfg = None
                while time.monotonic() < broker_ready_deadline:
                    try:
                        candidate = client.get("/api/plugins/wing/a2a/v1/config")
                        if candidate.get("receiver", {}).get("ready") is True:
                            host_cfg = candidate
                            break
                    except Exception:
                        pass
                    time.sleep(0.25)
                if host_cfg is None:
                    raise RuntimeError(
                        "Wing Companion A2A HostBroker did not report receiver.ready=true"
                    )

                profiles_by_name = {
                    p["profile"]: p for p in (host_cfg.get("profiles") or [])
                }
                if not profiles_by_name.get("ops-bot", {}).get("wing_installed"):
                    raise RuntimeError(
                        f"Expected ops-bot wing_installed=True, got: {profiles_by_name}"
                    )
                if profiles_by_name.get("travel", {}).get("wing_installed"):
                    raise RuntimeError(
                        f"Expected travel wing_installed=False, got: {profiles_by_name}"
                    )

                # Confirm ops-bot actually exposes wing_a2a in /api/tools/toolsets!
                ops_ts = client.get("/api/tools/toolsets?profile=ops-bot")
                ops_items = (
                    ops_ts if isinstance(ops_ts, list) else (ops_ts.get("toolsets") or [])
                )
                ops_names = {
                    t.get("name") for t in ops_items if isinstance(t, dict)
                }
                if "wing_a2a" not in ops_names:
                    raise RuntimeError(
                        f"Expected wing_a2a in ops-bot toolsets, got: {sorted(n for n in ops_names if n)}"
                    )

                peer.hermes_home = home
                peer.hermes_client = client
                print(
                    f"[e2e] Live Hermes ready on :{hermes_port} "
                    f"(HostBroker A2A receiver on :{a2a_port}, peer on :{peer.port})",
                    flush=True,
                )
                yield {
                    "hermes_port": hermes_port,
                    "a2a_port": a2a_port,
                    "peer_port": peer.port,
                    "pid": process.pid,
                    "temporary_home": str(home),
                    "defines_file": str(defines),
                }
                if process.poll() is not None:
                    raise RuntimeError("Live Hermes exited before acceptance completed")
            finally:
                stop_process_group(process)


def run(
    hermes_source: Path,
    plugin_source: Path,
    output: Path,
    device: str | None = None,
) -> dict:
    hermes_source = hermes_source.resolve()
    plugin_source = plugin_source.resolve()
    output = output.resolve()
    output.mkdir(parents=True, exist_ok=True, mode=0o700)
    before = fingerprint()
    receipt: dict = {
        "passed": False,
        "source_before": before,
        "target": TARGET,
        "expected": sorted(EXPECTED),
        "hermes_source": str(hermes_source),
        "plugin_source": str(plugin_source),
    }
    previous_output = android.OUTPUT
    stage = "peer startup"
    peer = LiveA2APeerAndController(
        plugin_source=plugin_source,
        output=output,
        expected_secret=EXPECTED_SECRET,
    )
    try:
        peer.start()
        android.OUTPUT = output
        stage = "emulator admission"
        with nullcontext(device) if device else android.owned_emulator() as serial:
            android.require_emulator(serial)
            receipt["device"] = serial
            peer.serial = serial
            stage = "backend initialization"
            try:
                with owned_remote_agents_backend(
                    hermes_source, plugin_source, output, peer
                ) as backend:
                    receipt["backend"] = backend
                    hermes_ep = f'tcp:{backend["hermes_port"]}'
                    peer_ep = f'tcp:{backend["peer_port"]}'
                    forwarded: list[str] = []
                    stage = "Android E2E journey"
                    try:
                        for ep in (hermes_ep, peer_ep):
                            android.device(serial, "reverse", "--no-rebind", ep, ep)
                            forwarded.append(ep)
                        command = [
                            "flutter",
                            "test",
                            "--no-pub",
                            "-d",
                            serial,
                            "--reporter=json",
                            "--dart-define-from-file=" + backend["defines_file"],
                            TARGET,
                        ]
                        receipt["command"] = command
                        with private_file(output / "journeys.jsonl") as log:
                            process = subprocess.Popen(
                                command,
                                cwd=ROOT,
                                stdout=log,
                                stderr=subprocess.STDOUT,
                                start_new_session=True,
                                env=flutter_environment(os.environ),
                            )
                            try:
                                code = process.wait(timeout=900)
                            finally:
                                stop_process_group(process)
                        receipt["journeys"] = verdict(
                            (output / "journeys.jsonl").read_text().splitlines(),
                            code,
                            EXPECTED,
                        )
                        receipt["passed"] = receipt["journeys"]["passed"]
                    finally:
                        try:
                            android.device(serial, "shell", "am", "force-stop", PACKAGE)
                        finally:
                            for ep in forwarded:
                                android.device(serial, "reverse", "--remove", ep)
            finally:
                if not receipt["passed"]:
                    android.capture_failure(serial, output)
    except Exception as error:
        receipt.update(
            passed=False,
            failed_stage=stage,
            error_type=type(error).__name__,
            error=str(error),
        )
    finally:
        peer.stop()
        android.OUTPUT = previous_output
        receipt["captured_screens"] = list(peer.captured_screens)
        receipt["peer_dispatches"] = list(peer.dispatches)
        receipt["peer_callbacks"] = list(peer.callbacks)
        if "backend" in receipt:
            receipt["backend_cleaned"] = not Path(
                receipt["backend"]["temporary_home"]
            ).exists()
            if not receipt["backend_cleaned"]:
                receipt["passed"] = False
        receipt["source_after"] = fingerprint()
        if receipt["source_after"] != before:
            receipt.update(passed=False, source_changed=True)
        with private_file(output / "receipt.json") as result:
            result.write(json.dumps(receipt, indent=2) + "\n")
    return receipt


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--hermes-source",
        type=Path,
        default=WORKSPACE / "hermes-voice-session-upstream",
    )
    parser.add_argument(
        "--plugin-source",
        type=Path,
        default=WORKSPACE / "wing-hermes-plugin",
    )
    parser.add_argument(
        "--device",
        help="Reuse a caller-owned disposable emulator; never a physical device",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "build/feature-verification/remote-agents-e2e",
    )
    args = parser.parse_args()
    with cleanup_signals():
        result = run(args.hermes_source, args.plugin_source, args.output, args.device)
    print(json.dumps(result, indent=2))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
