#!/usr/bin/env python3
"""Persistent stdio NDJSON worker for Omarchy QuickPrompt.

Manages warm ACP/RPC agent servers (agy, opencode, copilot), streaming one-shot
adapters (claude, codex, pi, local), cached dynamic model discovery, and
follow-up refinements. Every adapter sends prompt text over stdin/stdio,
enforces text-only tool restrictions, and drains stdout/stderr concurrently
under explicit byte/character caps and a per-run deadline.
"""

from __future__ import annotations

import codecs
import json
import os
import re
import select
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any, Callable

CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "omarchy" / "quickprompt"
MODELS_CACHE_PATH = CACHE_DIR / "models.json"
WORKDIR_PATH = CACHE_DIR / "workdir"

IDLE_TIMEOUT_SEC = 20 * 60
RUN_TIMEOUT_SEC = 180.0
MAX_RESULT_CHARS = 250_000
MAX_STDOUT_BYTES = 4 * 1024 * 1024
MAX_STDERR_BYTES = 64 * 1024
MAX_ERROR_CHARS = 2_000

OPENCODE_RESTRICTED_PERMISSION = json.dumps({"*": "deny"}, separators=(",", ":"))
OPENCODE_RESTRICTED_CONFIG = json.dumps({"permission": {"*": "deny"}, "mcp": {}}, separators=(",", ":"))

KNOWN_AGENTS: list[dict[str, Any]] = [
    {"id": "agy", "name": "Antigravity", "logo": "agy", "warm": True},
    {"id": "claude", "name": "Claude", "logo": "claude", "warm": False},
    {"id": "codex", "name": "Codex", "logo": "codex", "warm": False},
    {"id": "opencode", "name": "OpenCode", "logo": "opencode", "warm": True},
    {"id": "pi", "name": "Pi", "logo": "local", "warm": False},
    {"id": "local", "name": "Local Model", "logo": "local", "warm": False},
    {"id": "copilot", "name": "Copilot", "logo": "copilot", "warm": True},
]

SUPPORTED_AGENT_IDS: frozenset[str] = frozenset(entry["id"] for entry in KNOWN_AGENTS)
ACP_AGENT_IDS: frozenset[str] = frozenset({"agy", "opencode", "copilot"})

CLAUDE_DEFAULT_MODELS: list[dict[str, str]] = [
    {"id": "sonnet", "name": "Claude Sonnet"},
    {"id": "opus", "name": "Claude Opus"},
    {"id": "haiku", "name": "Claude Haiku"},
]

_emit_lock = threading.Lock()


def emit(payload: dict[str, Any]) -> None:
    line = json.dumps(payload, ensure_ascii=False)
    with _emit_lock:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()


def ensure_dirs() -> None:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    WORKDIR_PATH.mkdir(parents=True, exist_ok=True)


def sanitize_error(text: str) -> str:
    cleaned = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", text or "").strip()
    if len(cleaned) > MAX_ERROR_CHARS:
        cleaned = cleaned[:MAX_ERROR_CHARS] + "..."
    return cleaned or "Agent exited without returning output."


def read_default_agent() -> str:
    default_file = Path.home() / ".config" / "omarchy" / "defaults" / "agent"
    if default_file.is_file():
        try:
            val = default_file.read_text(encoding="utf-8").strip()
            if val:
                return val
        except OSError:
            pass
    try:
        res = subprocess.run(
            ["omarchy-default-agent"],
            capture_output=True,
            text=True,
            timeout=3,
            check=False,
        )
        if res.returncode == 0 and res.stdout.strip():
            return res.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        pass
    return "agy"


def agent_is_installed(agent_id: str) -> bool:
    if shutil.which("omarchy-default-agent"):
        try:
            res = subprocess.run(
                ["omarchy-default-agent", "--installed", agent_id],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=2,
                check=False,
            )
            if res.returncode == 0:
                return True
        except (OSError, subprocess.SubprocessError):
            pass
    if agent_id == "local":
        return shutil.which("omarchy-models") is not None and shutil.which("pi") is not None
    return shutil.which(agent_id) is not None


def list_installed_agents() -> tuple[str, list[dict[str, Any]]]:
    default_agent = read_default_agent()
    found: list[dict[str, Any]] = []
    for entry in KNOWN_AGENTS:
        if agent_is_installed(entry["id"]) or entry["id"] == default_agent:
            found.append(dict(entry))
    return default_agent, found


def load_models_cache() -> dict[str, Any]:
    if not MODELS_CACHE_PATH.is_file():
        return {}
    try:
        data = json.loads(MODELS_CACHE_PATH.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save_models_cache(cache: dict[str, Any]) -> None:
    try:
        ensure_dirs()
        tmp = MODELS_CACHE_PATH.with_suffix(".tmp")
        tmp.write_text(json.dumps(cache, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        tmp.replace(MODELS_CACHE_PATH)
    except OSError:
        pass


def parse_agy_models_output(raw: str) -> list[dict[str, str]]:
    models: list[dict[str, str]] = []
    seen: set[str] = set()
    for line in (raw or "").splitlines():
        line = line.strip()
        if not line or line.startswith("Fetching ") or line.startswith("Available "):
            continue
        if "\t" in line:
            model_id, name = line.split("\t", 1)
            model_id = model_id.strip()
            name = name.strip() or model_id
        else:
            parts = line.split(None, 1)
            if not parts:
                continue
            model_id = parts[0].strip()
            name = parts[1].strip() if len(parts) > 1 else model_id
        if not model_id or model_id in seen:
            continue
        seen.add(model_id)
        models.append({"id": model_id, "name": name})
    return models


def parse_opencode_models_output(raw: str) -> list[dict[str, str]]:
    models: list[dict[str, str]] = []
    seen: set[str] = set()
    for line in (raw or "").splitlines():
        token = line.strip()
        if not token or " " in token or "/" not in token:
            continue
        if token in seen:
            continue
        seen.add(token)
        models.append({"id": token, "name": token})
    return models


def parse_pi_models_output(raw: str) -> list[dict[str, str]]:
    models: list[dict[str, str]] = []
    seen: set[str] = set()
    for line in (raw or "").splitlines():
        line = line.strip()
        if not line or line.startswith(("Warning:", "No models", "/usr/", "provider", "---")):
            continue
        parts = line.split()
        if len(parts) >= 2 and "/" not in parts[0]:
            model_id = f"{parts[0]}/{parts[1]}"
        elif parts:
            model_id = parts[0]
        else:
            continue
        if model_id in seen:
            continue
        seen.add(model_id)
        models.append({"id": model_id, "name": model_id})
    return models


def discover_models_live(agent_id: str, warm_acp_models: list[dict[str, str]] | None = None) -> list[dict[str, str]]:
    if agent_id == "agy":
        if warm_acp_models:
            return warm_acp_models
        try:
            res = subprocess.run(["agy", "models"], capture_output=True, text=True, timeout=20, check=False)
            if res.returncode == 0:
                parsed = parse_agy_models_output(res.stdout)
                if parsed:
                    return parsed
        except (OSError, subprocess.SubprocessError):
            pass
        return []

    if agent_id == "claude":
        models = list(CLAUDE_DEFAULT_MODELS)
        settings_path = Path(os.environ.get("CLAUDE_CONFIG_DIR", Path.home() / ".claude")) / "settings.json"
        if settings_path.is_file():
            try:
                cfg = json.loads(settings_path.read_text(encoding="utf-8"))
                configured = cfg.get("model")
                if isinstance(configured, str) and configured and all(m["id"] != configured for m in models):
                    models.insert(0, {"id": configured, "name": configured})
            except (OSError, ValueError):
                pass
        return models

    if agent_id == "codex":
        codex_home = Path(os.environ.get("CODEX_HOME", Path.home() / ".codex"))
        cache_path = codex_home / "models_cache.json"
        models: list[dict[str, str]] = []
        seen: set[str] = set()
        if cache_path.is_file():
            try:
                data = json.loads(cache_path.read_text(encoding="utf-8"))
                for item in data.get("models") or []:
                    slug = str(item.get("slug") or "").strip()
                    if not slug or slug in seen:
                        continue
                    seen.add(slug)
                    display = str(item.get("display_name") or item.get("name") or slug).strip()
                    models.append({"id": slug, "name": display})
            except (OSError, ValueError):
                pass
        return models

    if agent_id == "opencode":
        try:
            res = subprocess.run(["opencode", "models"], capture_output=True, text=True, timeout=20, check=False)
            if res.returncode == 0:
                return parse_opencode_models_output(res.stdout)
        except (OSError, subprocess.SubprocessError):
            pass
        return []

    if agent_id == "pi":
        try:
            res = subprocess.run(["pi", "--list-models"], capture_output=True, text=True, timeout=15, check=False)
            if res.returncode == 0:
                return parse_pi_models_output(res.stdout)
        except (OSError, subprocess.SubprocessError):
            pass
        return []

    if agent_id == "local":
        try:
            res = subprocess.run(["omarchy-models", "status", "--json"], capture_output=True, text=True, timeout=10, check=False)
            if res.returncode == 0:
                data = json.loads(res.stdout or "{}")
                out: list[dict[str, str]] = []
                for recipe, meta in (data.get("models") or {}).items():
                    label = recipe
                    if isinstance(meta, dict) and meta.get("name"):
                        label = f"{meta['name']} ({recipe})"
                    out.append({"id": recipe, "name": label})
                return out
        except (OSError, subprocess.SubprocessError, ValueError):
            pass
        return []

    return []


ACP_TEXT_ONLY_POLICY = (
    "Tools are disabled in this text-only overlay: do not invoke any tools, "
    "read files, or load skills; answer directly with text only."
)


def compose_prompt(prompt: str, system: str) -> str:
    sys_text = (system or "").strip()
    body = (prompt or "").strip()
    if not sys_text:
        return body
    return f"Instructions: {sys_text}\n\n{body}"


def compose_acp_prompt(prompt: str, system: str) -> str:
    sys_text = (system or "").strip()
    combined = f"{sys_text} {ACP_TEXT_ONLY_POLICY}" if sys_text else ACP_TEXT_ONLY_POLICY
    return compose_prompt(prompt, combined)


def build_permission_denial_result(params: dict[str, Any] | None) -> dict[str, Any]:
    options = (params or {}).get("options") or []
    if isinstance(options, list):
        for preferred_kind in ("reject_once", "reject_always"):
            for opt in options:
                if isinstance(opt, dict) and opt.get("kind") == preferred_kind and opt.get("optionId"):
                    return {"outcome": {"outcome": "selected", "optionId": str(opt["optionId"])}}
    return {"outcome": {"outcome": "cancelled"}}


def build_restricted_env(agent_id: str) -> dict[str, str] | None:
    if agent_id == "opencode":
        env = dict(os.environ)
        env["OPENCODE_PERMISSION"] = OPENCODE_RESTRICTED_PERMISSION
        env["OPENCODE_CONFIG_CONTENT"] = OPENCODE_RESTRICTED_CONFIG
        return env
    return None


def build_claude_command(model: str, system: str) -> list[str]:
    cmd = [
        "claude",
        "-p",
        "--output-format", "stream-json",
        "--verbose",
        "--include-partial-messages",
        "--no-session-persistence",
        "--setting-sources", "",
        "--strict-mcp-config",
        "--tools", "",
        "--permission-mode", "dontAsk",
        "--permission-prompts", "none",
    ]
    if model:
        cmd.extend(["--model", model])
    if system.strip():
        cmd.extend(["--system-prompt", system.strip()])
    return cmd


def build_codex_command(model: str) -> list[str]:
    cmd = [
        "codex",
        "exec",
        "--json",
        "--skip-git-repo-check",
        "--ephemeral",
        "--sandbox", "read-only",
        "--disable", "shell_tool",
        "--disable", "unified_exec",
        "-c", 'approval_policy="never"',
        "-c", "mcp_servers={}",
        "-c", 'web_search="disabled"',
    ]
    if model:
        cmd.extend(["-m", model])
    cmd.append("-")
    return cmd


def build_pi_command(model: str = "", local_overlay: tuple[str, str, str] | None = None) -> list[str]:
    cmd = [
        "pi",
        "-p",
        "--no-tools",
        "--no-mcp",
        "--no-session",
        "--no-skills",
        "--no-context-files",
        "--no-extensions",
    ]
    if local_overlay is not None:
        ext, provider, local_model = local_overlay
        cmd.extend(["--extension", ext, "--provider", provider, "--model", local_model])
    elif model:
        cmd.extend(["--model", model])
    return cmd


def build_agy_print_command(model: str = "") -> list[str]:
    cmd = [
        "agy",
        "--disable-slash-commands",
        "--mode", "plan",
        "--sandbox",
    ]
    if model:
        cmd.extend(["--model", model])
    # Empty value tells agy print mode to read prompt text from stdin instead of argv.
    cmd.extend(["--print", ""])
    return cmd


def build_opencode_run_command(model: str = "") -> list[str]:
    cmd = ["opencode", "run"]
    if model:
        cmd.extend(["-m", model])
    return cmd


def _terminate_process(proc: subprocess.Popen[Any]) -> None:
    if proc.poll() is not None:
        return
    try:
        proc.terminate()
    except OSError:
        return
    try:
        proc.wait(timeout=2)
    except (OSError, subprocess.TimeoutExpired):
        try:
            proc.kill()
            proc.wait(timeout=2)
        except (OSError, subprocess.TimeoutExpired):
            pass


class AcpEngine:
    """Manages a persistent ACP JSON-RPC stdio server (agy, opencode, or copilot)."""

    def __init__(self, agent_id: str, timeout: float = RUN_TIMEOUT_SEC) -> None:
        self.agent_id = agent_id
        self.timeout = timeout
        self.proc: subprocess.Popen[bytes] | None = None
        self.lock = threading.Lock()
        self.req_id = 0
        self.last_used = 0.0
        self.active_session_id: str | None = None
        self.active_model: str = ""
        self.available_models: list[dict[str, str]] = []
        self._cancel_event = threading.Event()
        self._stderr_buf = bytearray()
        self._stderr_lock = threading.Lock()
        self._stdout_buf = bytearray()

    def _command(self) -> list[str]:
        if self.agent_id == "agy":
            return ["agy", "acp", "--include-default-customizations=false", "--sandbox"]
        if self.agent_id == "opencode":
            return ["opencode", "acp"]
        if self.agent_id == "copilot":
            return [
                "copilot",
                "--acp",
                "--available-tools", "",
                "--disable-builtin-mcps",
                "--no-custom-instructions",
                "--no-ask-user",
                "--disallow-temp-dir",
            ]
        raise RuntimeError(f"Unsupported ACP agent: {self.agent_id}")

    def _env(self) -> dict[str, str] | None:
        return build_restricted_env(self.agent_id)

    def _next_id(self) -> int:
        self.req_id += 1
        return self.req_id

    def _send(self, payload: dict[str, Any]) -> None:
        if not self.proc or not self.proc.stdin:
            raise RuntimeError(f"{self.agent_id} ACP process is not running")
        data = (json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8")
        self.proc.stdin.write(data)
        self.proc.stdin.flush()

    def _drain_stderr(self, proc: subprocess.Popen[bytes]) -> None:
        if not proc.stderr:
            return
        try:
            while True:
                chunk = proc.stderr.read(4096)
                if not chunk:
                    break
                with self._stderr_lock:
                    self._stderr_buf.extend(chunk)
                    if len(self._stderr_buf) > MAX_STDERR_BYTES:
                        del self._stderr_buf[: len(self._stderr_buf) - MAX_STDERR_BYTES]
        except OSError:
            pass

    def _recent_stderr(self) -> str:
        with self._stderr_lock:
            text = self._stderr_buf.decode("utf-8", errors="replace")
        lines = [ln for ln in text.splitlines() if ln.strip()]
        return "\n".join(lines[-5:])

    def _readline_bounded(self, deadline: float, max_bytes_left: int) -> tuple[bytes | None, int]:
        if not self.proc or not self.proc.stdout:
            raise RuntimeError(f"{self.agent_id} ACP process is not running")
        fd = self.proc.stdout.fileno()
        while True:
            nl = self._stdout_buf.find(b"\n")
            if nl != -1:
                line = bytes(self._stdout_buf[: nl + 1])
                del self._stdout_buf[: nl + 1]
                return line, len(line)
            if len(self._stdout_buf) >= max_bytes_left:
                self.stop()
                raise RuntimeError(f"{self.agent_id} ACP output exceeded {MAX_STDOUT_BYTES} bytes.")
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                self.cancel_active()
                self.stop()
                raise RuntimeError(f"Agent timed out after {int(self.timeout)}s.")
            ready, _, _ = select.select([fd], [], [], min(0.5, remaining))
            if not ready:
                continue
            chunk = os.read(fd, min(4096, max_bytes_left - len(self._stdout_buf)))
            if not chunk:
                if self._stdout_buf:
                    line = bytes(self._stdout_buf)
                    self._stdout_buf.clear()
                    return line, len(line)
                return None, 0
            self._stdout_buf.extend(chunk)

    def _wait_response(
        self,
        expected_id: int,
        on_update=None,
        deadline: float | None = None,
        on_permission_denied=None,
    ) -> dict[str, Any]:
        if not self.proc or not self.proc.stdout:
            raise RuntimeError(f"{self.agent_id} ACP process is not running")
        effective_deadline = deadline if deadline is not None else (time.monotonic() + self.timeout)
        bytes_read = 0
        while True:
            remaining_bytes = MAX_STDOUT_BYTES - bytes_read
            if remaining_bytes <= 0:
                self.stop()
                raise RuntimeError(f"{self.agent_id} ACP output exceeded {MAX_STDOUT_BYTES} bytes.")
            raw_bytes, consumed = self._readline_bounded(effective_deadline, remaining_bytes)
            bytes_read += consumed
            if raw_bytes is None:
                err = self._recent_stderr()
                self.stop()
                raise RuntimeError(err or f"{self.agent_id} ACP server closed unexpectedly.")
            raw = raw_bytes.decode("utf-8", errors="replace").strip()
            if not raw:
                continue
            try:
                msg = json.loads(raw)
            except ValueError:
                continue
            if not isinstance(msg, dict):
                continue

            # Deny any server-initiated tool/permission requests so text transforms never mutate files or run shell commands.
            if "method" in msg and "id" in msg:
                if on_permission_denied is not None:
                    on_permission_denied()
                try:
                    self._send({
                        "jsonrpc": "2.0",
                        "id": msg["id"],
                        "result": build_permission_denial_result(msg.get("params") if isinstance(msg.get("params"), dict) else None),
                    })
                except OSError:
                    pass
                continue

            if msg.get("method") == "session/update":
                if on_update is not None:
                    on_update(msg.get("params") or {})
                continue

            if msg.get("id") == expected_id:
                if "error" in msg:
                    err_obj = msg["error"]
                    err_msg = err_obj.get("message") if isinstance(err_obj, dict) else str(err_obj)
                    raise RuntimeError(err_msg or "ACP request failed")
                return msg.get("result") or {}

    def ensure_started(self) -> None:
        if self.proc and self.proc.poll() is None:
            self.last_used = time.monotonic()
            return
        ensure_dirs()
        with self._stderr_lock:
            self._stderr_buf.clear()
        self._stdout_buf.clear()
        self.active_session_id = None
        proc = subprocess.Popen(
            self._command(),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            bufsize=0,
            cwd=str(WORKDIR_PATH),
            env=self._env(),
        )
        self.proc = proc
        threading.Thread(target=self._drain_stderr, args=(proc,), daemon=True).start()

        try:
            init_id = self._next_id()
            self._send({
                "jsonrpc": "2.0",
                "id": init_id,
                "method": "initialize",
                "params": {"protocolVersion": 1, "clientCapabilities": {}},
            })
            self._wait_response(init_id)
        except Exception:
            self.stop()
            raise
        self.last_used = time.monotonic()

    def stop(self) -> None:
        proc = self.proc
        self.proc = None
        self.active_session_id = None
        self._stdout_buf.clear()
        if proc:
            _terminate_process(proc)
            for stream in (proc.stdin, proc.stdout, proc.stderr):
                if stream:
                    try:
                        stream.close()
                    except OSError:
                        pass

    def cancel_active(self) -> None:
        self._cancel_event.set()
        sid = self.active_session_id
        if sid and self.proc and self.proc.poll() is None:
            try:
                self._send({
                    "jsonrpc": "2.0",
                    "method": "session/cancel",
                    "params": {"sessionId": sid},
                })
            except OSError:
                pass

    def run_turn(
        self,
        prompt_text: str,
        model: str,
        reuse_session: bool,
        on_chunk,
    ) -> tuple[str, str, bool]:
        with self.lock:
            self._cancel_event.clear()
            deadline = time.monotonic() + self.timeout
            self.ensure_started()

            if not reuse_session or not self.active_session_id:
                new_id = self._next_id()
                self._send({
                    "jsonrpc": "2.0",
                    "id": new_id,
                    "method": "session/new",
                    "params": {"cwd": str(WORKDIR_PATH), "mcpServers": []},
                })
                res = self._wait_response(new_id, deadline=deadline)
                self.active_session_id = str(res.get("sessionId") or "")
                models_info = res.get("models") or {}
                avail = models_info.get("availableModels") or []
                if isinstance(avail, list) and avail:
                    self.available_models = [
                        {"id": str(m.get("modelId", "")), "name": str(m.get("name") or m.get("modelId", ""))}
                        for m in avail
                        if isinstance(m, dict) and m.get("modelId")
                    ]
                current_model = str(models_info.get("currentModelId") or "")
                self.active_model = current_model

                if model and model != current_model:
                    set_id = self._next_id()
                    self._send({
                        "jsonrpc": "2.0",
                        "id": set_id,
                        "method": "session/set_model",
                        "params": {"sessionId": self.active_session_id, "modelId": model},
                    })
                    self._wait_response(set_id, deadline=deadline)
                    self.active_model = model

            sid = self.active_session_id
            if not sid:
                raise RuntimeError("ACP server did not return a session ID")

            chunks: list[str] = []
            total_len = 0
            permission_denied = False

            def mark_permission_denied() -> None:
                nonlocal permission_denied
                permission_denied = True

            def handle_update(params: dict[str, Any]) -> None:
                nonlocal total_len
                if params.get("sessionId") not in (None, sid):
                    return
                update = params.get("update") or {}
                if update.get("sessionUpdate") != "agent_message_chunk":
                    return
                content = update.get("content") or {}
                if content.get("type") != "text":
                    return
                piece = str(content.get("text") or "")
                if not piece or total_len >= MAX_RESULT_CHARS:
                    return
                remaining = MAX_RESULT_CHARS - total_len
                if len(piece) > remaining:
                    piece = piece[:remaining]
                chunks.append(piece)
                total_len += len(piece)
                on_chunk(piece)

            def send_turn(text: str) -> dict[str, Any]:
                pid = self._next_id()
                self._send({
                    "jsonrpc": "2.0",
                    "id": pid,
                    "method": "session/prompt",
                    "params": {
                        "sessionId": sid,
                        "prompt": [{"type": "text", "text": text}],
                    },
                })
                return self._wait_response(
                    pid,
                    on_update=handle_update,
                    deadline=deadline,
                    on_permission_denied=mark_permission_denied,
                )

            result = send_turn(prompt_text)
            stop_reason = str(result.get("stopReason") or "")
            cancelled = self._cancel_event.is_set() or stop_reason == "cancelled"

            # If a user rule/skill caused the agent to attempt a tool call and
            # end the turn with no text after denial, retry once directly.
            if not chunks and permission_denied and not cancelled:
                permission_denied = False
                result = send_turn(
                    "Tool calls and file reads are disabled in this overlay. "
                    "Answer the previous request directly using text only."
                )
                stop_reason = str(result.get("stopReason") or "")
                cancelled = self._cancel_event.is_set() or stop_reason == "cancelled"

            self.last_used = time.monotonic()
            return "".join(chunks), self.active_model, cancelled


class PromptWorker:
    def __init__(self) -> None:
        self.acp_engines: dict[str, AcpEngine] = {}
        self.models_cache: dict[str, Any] = load_models_cache()
        self.cache_lock = threading.Lock()
        self.run_lock = threading.Lock()
        self.active_run_id: str | None = None
        self.active_proc: subprocess.Popen[bytes] | None = None
        self.active_acp: AcpEngine | None = None
        self.cancel_flag = threading.Event()
        self.last_context: dict[str, Any] = {}
        self._stop_reaper = threading.Event()
        threading.Thread(target=self._idle_reaper, daemon=True).start()

    def _idle_reaper(self) -> None:
        while not self._stop_reaper.wait(60):
            now = time.monotonic()
            for eng in list(self.acp_engines.values()):
                if eng.proc and eng.proc.poll() is None and (now - eng.last_used) > IDLE_TIMEOUT_SEC:
                    if eng.lock.acquire(blocking=False):
                        try:
                            if (now - eng.last_used) > IDLE_TIMEOUT_SEC:
                                eng.stop()
                        finally:
                            eng.lock.release()

    def _get_acp(self, agent_id: str) -> AcpEngine:
        eng = self.acp_engines.get(agent_id)
        if eng is None:
            eng = AcpEngine(agent_id)
            self.acp_engines[agent_id] = eng
        return eng

    def cancel_current(self) -> None:
        self.cancel_flag.set()
        if self.active_acp is not None:
            self.active_acp.cancel_active()
        proc = self.active_proc
        if proc and proc.poll() is None:
            try:
                proc.terminate()
            except OSError:
                pass

    def handle_list_agents(self) -> None:
        default_agent, agents = list_installed_agents()
        emit({"event": "agents", "defaultAgent": default_agent, "agents": agents})

    def handle_list_models(self, agent_id: str, force_refresh: bool) -> None:
        agent_id = (agent_id or "").strip() or read_default_agent()
        with self.cache_lock:
            cached_entry = self.models_cache.get(agent_id)
            cached_models = cached_entry.get("models") if isinstance(cached_entry, dict) else None

        if isinstance(cached_models, list) and cached_models:
            emit({
                "event": "models",
                "agent": agent_id,
                "models": cached_models,
                "cached": True,
                "refreshing": True,
            })
        else:
            emit({
                "event": "models",
                "agent": agent_id,
                "models": [],
                "cached": False,
                "refreshing": True,
            })

        def refresh_worker() -> None:
            warm_models = None
            eng = self.acp_engines.get(agent_id)
            if eng and eng.available_models and not force_refresh:
                warm_models = eng.available_models
            fresh = discover_models_live(agent_id, warm_acp_models=warm_models)
            with self.cache_lock:
                if fresh or agent_id not in self.models_cache:
                    self.models_cache[agent_id] = {
                        "updatedAt": int(time.time()),
                        "models": fresh,
                    }
                    save_models_cache(self.models_cache)
                final_models = self.models_cache.get(agent_id, {}).get("models", fresh)
            emit({
                "event": "models",
                "agent": agent_id,
                "models": final_models,
                "cached": False,
                "refreshing": False,
            })

        threading.Thread(target=refresh_worker, daemon=True).start()

    def handle_prewarm(self, agent_id: str) -> None:
        target = (agent_id or "").strip() or read_default_agent()
        if target not in ACP_AGENT_IDS:
            return

        def warm() -> None:
            eng = self._get_acp(target)
            try:
                with eng.lock:
                    eng.ensure_started()
            except Exception:
                pass

        threading.Thread(target=warm, daemon=True).start()

    def _run_bounded_process(
        self,
        cmd: list[str],
        on_data: Callable[[str], bool],
        *,
        stdin_text: str | None = None,
        line_mode: bool = False,
        env: dict[str, str] | None = None,
        timeout: float = RUN_TIMEOUT_SEC,
        max_stdout_bytes: int = MAX_STDOUT_BYTES,
        max_stderr_bytes: int = MAX_STDERR_BYTES,
    ) -> tuple[int, str, bool]:
        """Run a subprocess with concurrent stdin/stderr pumping, byte caps, and a hard deadline.

        Returns `(returncode, stderr_text, stopped_early)` where `stopped_early` is True
        when reading stopped intentionally due to `on_data` returning False or hitting
        `max_stdout_bytes`.
        """
        ensure_dirs()
        proc = subprocess.Popen(
            cmd,
            stdin=subprocess.PIPE if stdin_text is not None else subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            bufsize=0,
            cwd=str(WORKDIR_PATH),
            env=env,
        )
        self.active_proc = proc
        assert proc.stdout and proc.stderr

        timed_out = threading.Event()
        stderr_buf = bytearray()

        def on_timeout() -> None:
            timed_out.set()
            _terminate_process(proc)

        timer = threading.Timer(timeout, on_timeout)
        timer.daemon = True
        timer.start()

        def drain_stderr() -> None:
            assert proc.stderr
            try:
                while True:
                    chunk = proc.stderr.read(4096)
                    if not chunk:
                        break
                    remaining = max_stderr_bytes - len(stderr_buf)
                    if remaining > 0:
                        stderr_buf.extend(chunk[:remaining])
            except OSError:
                pass

        def feed_stdin() -> None:
            assert proc.stdin
            try:
                if stdin_text:
                    proc.stdin.write(stdin_text.encode("utf-8"))
                proc.stdin.flush()
            except OSError:
                pass
            finally:
                try:
                    proc.stdin.close()
                except OSError:
                    pass

        stderr_thread = threading.Thread(target=drain_stderr, daemon=True)
        stderr_thread.start()

        stdin_thread: threading.Thread | None = None
        if stdin_text is not None and proc.stdin is not None:
            stdin_thread = threading.Thread(target=feed_stdin, daemon=True)
            stdin_thread.start()

        decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
        stdout_bytes = 0
        line_buf = ""
        stopped_early = False

        try:
            while True:
                if self.cancel_flag.is_set() or timed_out.is_set():
                    break
                remaining_stdout = max_stdout_bytes - stdout_bytes
                if remaining_stdout <= 0:
                    stopped_early = True
                    break
                raw = proc.stdout.read(min(4096, remaining_stdout))
                if not raw:
                    break
                stdout_bytes += len(raw)
                decoded = decoder.decode(raw, final=False)
                if not decoded:
                    continue
                if line_mode:
                    line_buf += decoded
                    while "\n" in line_buf:
                        line, line_buf = line_buf.split("\n", 1)
                        if not on_data(line):
                            stopped_early = True
                            break
                    if stopped_early:
                        break
                else:
                    if not on_data(decoded):
                        stopped_early = True
                        break

            if not stopped_early and not self.cancel_flag.is_set() and not timed_out.is_set():
                tail = decoder.decode(b"", final=True)
                if line_mode:
                    line_buf += tail
                    if line_buf:
                        if not on_data(line_buf):
                            stopped_early = True
                elif tail:
                    if not on_data(tail):
                        stopped_early = True
        except BaseException:
            _terminate_process(proc)
            raise
        finally:
            timer.cancel()
            if stopped_early or self.cancel_flag.is_set() or timed_out.is_set():
                _terminate_process(proc)
            try:
                rc = proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                _terminate_process(proc)
                rc = proc.poll() if proc.poll() is not None else -1
            for stream in (proc.stdin, proc.stdout, proc.stderr):
                if stream:
                    try:
                        stream.close()
                    except OSError:
                        pass
            stderr_thread.join(timeout=1.0)
            if stdin_thread is not None:
                stdin_thread.join(timeout=1.0)
            self.active_proc = None

        stderr_text = stderr_buf.decode("utf-8", errors="replace")
        if timed_out.is_set() and not self.cancel_flag.is_set():
            raise RuntimeError(f"Agent timed out after {int(timeout)}s.")
        return rc, stderr_text, stopped_early

    def _run_claude(self, prompt: str, system: str, model: str, on_chunk) -> str:
        cmd = build_claude_command(model, system)
        chunks: list[str] = []
        total_chars = 0
        final_result = ""

        def append_text(piece: str) -> bool:
            nonlocal total_chars
            if not piece:
                return True
            remaining = MAX_RESULT_CHARS - total_chars
            if remaining <= 0:
                return False
            truncated = len(piece) > remaining
            if truncated:
                piece = piece[:remaining]
            chunks.append(piece)
            total_chars += len(piece)
            on_chunk(piece)
            return total_chars < MAX_RESULT_CHARS

        def handle_line(raw: str) -> bool:
            nonlocal final_result
            raw = raw.strip()
            if not raw:
                return True
            try:
                ev = json.loads(raw)
            except ValueError:
                return True
            if not isinstance(ev, dict):
                return True
            ev_type = ev.get("type")
            if ev_type == "stream_event":
                inner = ev.get("event") or {}
                if isinstance(inner, dict) and inner.get("type") == "content_block_delta":
                    delta = inner.get("delta") or {}
                    if isinstance(delta, dict) and delta.get("type") == "text_delta":
                        return append_text(str(delta.get("text") or ""))
            elif ev_type == "result":
                if ev.get("is_error"):
                    raise RuntimeError(str(ev.get("result") or "Claude returned an error"))
                res_text = str(ev.get("result") or "")
                if res_text and not chunks:
                    append_text(res_text)
                final_result = res_text[:MAX_RESULT_CHARS]
            return True

        rc, stderr_text, stopped_early = self._run_bounded_process(
            cmd,
            handle_line,
            stdin_text=prompt,
            line_mode=True,
        )
        if self.cancel_flag.is_set():
            return "".join(chunks)
        if rc != 0 and not chunks and not stopped_early:
            raise RuntimeError(sanitize_error(stderr_text))
        return "".join(chunks) or final_result

    def _run_codex(self, prompt: str, system: str, model: str, on_chunk) -> str:
        full_prompt = compose_prompt(prompt, system)
        cmd = build_codex_command(model)
        chunks: list[str] = []
        total_chars = 0

        def append_text(piece: str) -> bool:
            nonlocal total_chars
            if not piece:
                return True
            remaining = MAX_RESULT_CHARS - total_chars
            if remaining <= 0:
                return False
            if len(piece) > remaining:
                piece = piece[:remaining]
            chunks.append(piece)
            total_chars += len(piece)
            on_chunk(piece)
            return total_chars < MAX_RESULT_CHARS

        def handle_line(raw: str) -> bool:
            raw = raw.strip()
            if not raw:
                return True
            try:
                ev = json.loads(raw)
            except ValueError:
                return True
            if not isinstance(ev, dict):
                return True
            item = ev.get("item") if isinstance(ev.get("item"), dict) else None
            if item and item.get("type") == "agent_message":
                return append_text(str(item.get("text") or ""))
            if ev.get("type") == "error":
                raise RuntimeError(str(ev.get("message") or "Codex error"))
            return True

        rc, stderr_text, stopped_early = self._run_bounded_process(
            cmd,
            handle_line,
            stdin_text=full_prompt,
            line_mode=True,
        )
        if self.cancel_flag.is_set():
            return "".join(chunks)
        if rc != 0 and not chunks and not stopped_early:
            raise RuntimeError(sanitize_error(stderr_text))
        return "".join(chunks)

    def _run_pi_or_local(self, agent_id: str, prompt: str, system: str, model: str, on_chunk) -> str:
        full_prompt = compose_prompt(prompt, system)
        local_overlay: tuple[str, str, str] | None = None
        if agent_id == "local":
            overlay_cmd = ["omarchy-models", "overlay", "pi"]
            if model:
                overlay_cmd.append(model)
            ov = subprocess.run(overlay_cmd, capture_output=True, text=True, timeout=10, check=False)
            lines = [ln.strip() for ln in ov.stdout.splitlines() if ln.strip()]
            if ov.returncode != 0 or len(lines) < 3:
                raise RuntimeError(sanitize_error(ov.stderr or "No local model is running."))
            local_overlay = (lines[0], lines[1], lines[2])
        cmd = build_pi_command(model=model, local_overlay=local_overlay)
        return self._run_plain_streaming(cmd, on_chunk, stdin_text=full_prompt)

    def _run_plain_streaming(
        self,
        cmd: list[str],
        on_chunk,
        stdin_text: str | None = None,
        env: dict[str, str] | None = None,
    ) -> str:
        chunks: list[str] = []
        total_chars = 0

        def handle_chunk(piece: str) -> bool:
            nonlocal total_chars
            if not piece:
                return True
            remaining = MAX_RESULT_CHARS - total_chars
            if remaining <= 0:
                return False
            if len(piece) > remaining:
                piece = piece[:remaining]
            chunks.append(piece)
            total_chars += len(piece)
            on_chunk(piece)
            return total_chars < MAX_RESULT_CHARS

        rc, stderr_text, stopped_early = self._run_bounded_process(
            cmd,
            handle_chunk,
            stdin_text=stdin_text,
            line_mode=False,
            env=env,
        )
        if self.cancel_flag.is_set():
            return "".join(chunks)
        if rc != 0 and not chunks and not stopped_early:
            raise RuntimeError(sanitize_error(stderr_text))
        return "".join(chunks)

    def _run_generic(self, agent_id: str, prompt: str, system: str, model: str, on_chunk) -> str:
        full_prompt = compose_prompt(prompt, system)
        if agent_id == "opencode":
            cmd = build_opencode_run_command(model)
            return self._run_plain_streaming(
                cmd,
                on_chunk,
                stdin_text=full_prompt,
                env=build_restricted_env("opencode"),
            )
        if agent_id == "agy":
            cmd = build_agy_print_command(model)
            return self._run_plain_streaming(cmd, on_chunk, stdin_text=full_prompt)
        if agent_id in ("pi", "local"):
            return self._run_pi_or_local(agent_id, prompt, system, model, on_chunk)
        if agent_id == "claude":
            return self._run_claude(prompt, system, model, on_chunk)
        if agent_id == "codex":
            return self._run_codex(prompt, system, model, on_chunk)
        raise RuntimeError(
            f"Unsupported agent '{agent_id}': no verified text-only stdin adapter is available."
        )

    def _execute_run(
        self,
        run_id: str,
        agent_id: str,
        model: str,
        prompt: str,
        system: str,
        is_refine: bool,
        refine_instruction: str,
    ) -> None:
        t0 = time.monotonic()
        with self.run_lock:
            self.active_run_id = run_id
            self.cancel_flag.clear()
            self.active_acp = None
            self.active_proc = None

            use_acp = agent_id in ACP_AGENT_IDS
            emit({
                "event": "started",
                "runId": run_id,
                "agent": agent_id,
                "model": model,
                "canRefine": True,
            })

            def send_chunk(piece: str) -> None:
                if not self.cancel_flag.is_set():
                    emit({"event": "chunk", "runId": run_id, "text": piece})

            try:
                resolved_model = model
                cancelled = False
                if use_acp:
                    eng = self._get_acp(agent_id)
                    self.active_acp = eng
                    turn_text = (
                        f"{refine_instruction}\n\n({ACP_TEXT_ONLY_POLICY})"
                        if is_refine
                        else compose_acp_prompt(prompt, system)
                    )
                    try:
                        output, resolved_model, cancelled = eng.run_turn(
                            turn_text,
                            model=model,
                            reuse_session=is_refine,
                            on_chunk=send_chunk,
                        )
                    except Exception:
                        if is_refine or agent_id == "copilot":
                            raise
                        # Fall back cleanly to restricted stdin print mode if ACP fails to boot.
                        self.active_acp = None
                        eng.stop()
                        output = self._run_generic(agent_id, prompt, system, model, send_chunk)
                        cancelled = self.cancel_flag.is_set()
                else:
                    if is_refine:
                        prev_out = self.last_context.get("output", "")
                        turn_prompt = (
                            f"Previous result:\n{prev_out}\n\n"
                            f"Apply this refinement and return only the updated result:\n{refine_instruction}"
                        )
                        output = self._run_generic(agent_id, turn_prompt, system, model, send_chunk)
                    else:
                        output = self._run_generic(agent_id, prompt, system, model, send_chunk)
                    cancelled = self.cancel_flag.is_set()

                elapsed_ms = int((time.monotonic() - t0) * 1000)
                if cancelled or self.cancel_flag.is_set():
                    emit({"event": "cancelled", "runId": run_id, "elapsedMs": elapsed_ms})
                    return

                if not output.strip():
                    raise RuntimeError("Agent returned an empty response.")

                self.last_context = {
                    "agent": agent_id,
                    "model": resolved_model or model,
                    "system": system,
                    "output": output,
                }
                emit({
                    "event": "done",
                    "runId": run_id,
                    "agent": agent_id,
                    "model": resolved_model or model,
                    "text": output,
                    "canRefine": True,
                    "elapsedMs": elapsed_ms,
                })
            except Exception as exc:
                elapsed_ms = int((time.monotonic() - t0) * 1000)
                if self.cancel_flag.is_set():
                    emit({"event": "cancelled", "runId": run_id, "elapsedMs": elapsed_ms})
                else:
                    emit({
                        "event": "error",
                        "runId": run_id,
                        "message": sanitize_error(str(exc)),
                        "elapsedMs": elapsed_ms,
                    })
            finally:
                self.active_acp = None
                self.active_proc = None
                if self.active_run_id == run_id:
                    self.active_run_id = None

    def handle_run(self, msg: dict[str, Any]) -> None:
        self.cancel_current()
        run_id = str(msg.get("runId") or f"run-{int(time.time() * 1000)}")
        agent_id = str(msg.get("agent") or "").strip() or read_default_agent()
        model = str(msg.get("model") or "").strip()
        prompt = str(msg.get("prompt") or "")
        system = str(msg.get("system") or "")
        threading.Thread(
            target=self._execute_run,
            args=(run_id, agent_id, model, prompt, system, False, ""),
            daemon=True,
        ).start()

    def handle_refine(self, msg: dict[str, Any]) -> None:
        self.cancel_current()
        run_id = str(msg.get("runId") or f"refine-{int(time.time() * 1000)}")
        instruction = str(msg.get("instruction") or "").strip()
        if not instruction:
            return
        agent_id = str(msg.get("agent") or self.last_context.get("agent") or read_default_agent()).strip()
        model = str(msg.get("model") or self.last_context.get("model") or "").strip()
        system = str(msg.get("system") or self.last_context.get("system") or "")
        threading.Thread(
            target=self._execute_run,
            args=(run_id, agent_id, model, "", system, True, instruction),
            daemon=True,
        ).start()

    def shutdown(self) -> None:
        self._stop_reaper.set()
        self.cancel_current()
        for eng in list(self.acp_engines.values()):
            eng.stop()


def main() -> int:
    ensure_dirs()
    worker = PromptWorker()
    emit({"event": "ready", "defaultAgent": read_default_agent()})
    try:
        for raw in sys.stdin:
            line = raw.strip()
            if not line:
                continue
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            if not isinstance(msg, dict):
                continue
            cmd = msg.get("cmd")
            if cmd == "ping":
                emit({"event": "pong"})
            elif cmd == "list_agents":
                threading.Thread(target=worker.handle_list_agents, daemon=True).start()
            elif cmd == "list_models":
                worker.handle_list_models(str(msg.get("agent") or ""), bool(msg.get("refresh")))
            elif cmd == "prewarm":
                worker.handle_prewarm(str(msg.get("agent") or ""))
            elif cmd == "run":
                worker.handle_run(msg)
            elif cmd == "refine":
                worker.handle_refine(msg)
            elif cmd == "cancel":
                worker.cancel_current()
            elif cmd == "shutdown":
                break
    finally:
        worker.shutdown()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
