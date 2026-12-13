#!/usr/bin/env python3
"""Capture current Hyprland window info, active selection, and clipboard as JSON.

Many Wayland apps (notably Electron / Chromium rich-text editors such as
Capacities and Notion, as well as keyboard selections across toolkits) do not
populate Wayland's PRIMARY selection. To capture selections reliably across all
apps, we snapshot the existing clipboard, dispatch a synthetic copy shortcut
(`Ctrl+C`, or `Ctrl+Shift+C` in terminals) to the focused window while watching
for a new clipboard selection event, read the copied text, and restore the
previous clipboard. If the active window does not produce a new copy, we fall
back to Wayland's PRIMARY selection.
"""

from __future__ import annotations

import json
import select
import subprocess
import sys
import time

MAX_CAPTURE_CHARS = 100_000
MAX_RESTORE_BYTES = 20 * 1024 * 1024

TEXT_MIME_PRIORITY = (
    "text/plain;charset=utf-8",
    "text/plain",
    "UTF8_STRING",
    "STRING",
    "TEXT",
)
IMAGE_MIME_PRIORITY = (
    "image/png",
    "image/jpeg",
    "image/webp",
    "image/gif",
    "image/bmp",
    "image/tiff",
)
SENSITIVE_MIME = "x-kde-passwordManagerHint"

TERMINAL_CLASSES = (
    "com.mitchellh.ghostty",
    "ghostty",
    "foot",
    "footclient",
    "kitty",
    "alacritty",
    "org.wezfurlong.wezterm",
    "org.omarchy.terminal",
    "org.omarchy.agent",
)


def read_cmd(cmd: list[str], timeout: float = 0.4) -> str:
    try:
        res = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
            check=False,
        )
        if res.returncode == 0:
            return res.stdout[:MAX_CAPTURE_CHARS]
    except (OSError, subprocess.SubprocessError):
        pass
    return ""


def read_cmd_bytes(cmd: list[str], timeout: float = 0.4, max_bytes: int = MAX_RESTORE_BYTES) -> bytes | None:
    try:
        res = subprocess.run(cmd, capture_output=True, timeout=timeout, check=False)
        if res.returncode == 0 and len(res.stdout) <= max_bytes:
            return res.stdout
    except (OSError, subprocess.SubprocessError):
        pass
    return None


def read_active_window() -> tuple[str, bool]:
    raw = read_cmd(["hyprctl", "activewindow", "-j"], timeout=0.4)
    if not raw.strip():
        return "", False
    try:
        win = json.loads(raw)
        if not isinstance(win, dict):
            return "", False
        address = str(win.get("address") or "")
        tags = win.get("tags") or []
        is_term = any(str(t).rstrip("*") == "terminal" for t in tags)
        if not is_term:
            cls = str(win.get("class") or "").lower()
            is_term = cls in TERMINAL_CLASSES
        return address, is_term
    except ValueError:
        return "", False


def read_mime_types(primary: bool = False, timeout: float = 0.25) -> list[str]:
    cmd = ["wl-paste", "--list-types"]
    if primary:
        cmd.insert(1, "--primary")
    raw = read_cmd(cmd, timeout=timeout)
    if not raw:
        return []
    return [line.strip() for line in raw.splitlines() if line.strip()]


def pick_text_mime(types: list[str]) -> str | None:
    type_set = set(types)
    for mime in TEXT_MIME_PRIORITY:
        if mime in type_set:
            return mime
    return None


def pick_image_mime(types: list[str]) -> str | None:
    type_set = set(types)
    for mime in IMAGE_MIME_PRIORITY:
        if mime in type_set:
            return mime
    return None


def read_wayland_text(primary: bool = False, types: list[str] | None = None, timeout: float = 0.35) -> str:
    if types is None:
        types = read_mime_types(primary=primary, timeout=min(timeout, 0.25))
    if not types or SENSITIVE_MIME in types:
        return ""

    chosen = pick_text_mime(types)
    if not chosen:
        return ""

    base = ["wl-paste", "--primary", "--no-newline"] if primary else ["wl-paste", "--no-newline"]
    text = read_cmd(base + ["--type", chosen], timeout=timeout)
    if text:
        return text
    if chosen != "text":
        return read_cmd(base + ["--type", "text"], timeout=timeout)
    return ""


def snapshot_clipboard(timeout: float = 0.35) -> dict:
    types = read_mime_types(primary=False, timeout=min(timeout, 0.25))
    if not types:
        return {"kind": "empty", "mime": "", "data": b"", "text": ""}

    if SENSITIVE_MIME in types:
        mime = pick_text_mime(types) or next((t for t in types if t != SENSITIVE_MIME), "")
        data = read_cmd_bytes(["wl-paste", "--no-newline", "--type", mime], timeout=timeout) if mime else None
        return {"kind": "sensitive", "mime": mime, "data": data or b"", "text": ""}

    text_mime = pick_text_mime(types)
    if text_mime:
        text = read_wayland_text(primary=False, types=types, timeout=timeout)
        return {
            "kind": "text",
            "mime": text_mime,
            "data": text.encode("utf-8"),
            "text": text,
        }

    image_mime = pick_image_mime(types)
    if image_mime:
        data = read_cmd_bytes(["wl-paste", "--type", image_mime], timeout=timeout)
        if data is not None:
            return {"kind": "image", "mime": image_mime, "data": data, "text": ""}

    return {"kind": "other", "mime": "", "data": b"", "text": ""}


def restore_clipboard(snapshot: dict, timeout: float = 0.35) -> None:
    kind = snapshot.get("kind")
    # Never capture stdout/stderr from wl-copy: it forks a background daemon
    # that inherits open pipes and would block subprocess.run until timeout.
    try:
        if kind == "empty":
            subprocess.run(
                ["wl-copy", "--clear"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=timeout,
                check=False,
            )
            return

        data = snapshot.get("data")
        mime = str(snapshot.get("mime") or "")
        if kind == "sensitive":
            if data:
                cmd = ["wl-copy", "--sensitive"]
                if mime and mime not in TEXT_MIME_PRIORITY:
                    cmd.extend(["--type", mime])
                subprocess.run(
                    cmd,
                    input=data,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=timeout,
                    check=False,
                )
            else:
                subprocess.run(
                    ["wl-copy", "--clear"],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=timeout,
                    check=False,
                )
            return

        if kind == "text" and isinstance(data, (bytes, bytearray)):
            # Omit --type for plain text so wl-copy advertises all standard
            # text MIME types (text/plain;charset=utf-8, text/plain, UTF8_STRING).
            subprocess.run(
                ["wl-copy"],
                input=bytes(data),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=timeout,
                check=False,
            )
            return

        if kind == "image" and isinstance(data, (bytes, bytearray)):
            cmd = ["wl-copy"]
            if mime:
                cmd.extend(["--type", mime])
            subprocess.run(
                cmd,
                input=bytes(data),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=timeout,
                check=False,
            )
    except (OSError, subprocess.SubprocessError):
        pass


def _hypr_dispatch_ok(args: list[str], timeout: float = 0.2) -> bool:
    try:
        res = subprocess.run(
            ["hyprctl", "dispatch", *args],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
        return res.returncode == 0 and res.stdout.strip().lower() == "ok"
    except (OSError, subprocess.SubprocessError):
        return False


def dispatch_copy_shortcut(address: str, is_terminal: bool, hold_seconds: float = 0.035) -> bool:
    mods = "CTRL SHIFT" if is_terminal else "CTRL"

    # Prefer Omarchy's Lua Hyprland dispatcher (same mechanism as o.universal_paste).
    down_lua = f'hl.dsp.send_key_state({{ mods = "{mods}", key = "C", state = "down" }})'
    up_lua = f'hl.dsp.send_key_state({{ mods = "{mods}", key = "C", state = "up" }})'
    if _hypr_dispatch_ok([down_lua]):
        try:
            time.sleep(hold_seconds)
        finally:
            _hypr_dispatch_ok([up_lua])
        return True

    # Fallback for classic non-Lua Hyprland syntax.
    target = f"address:{address}" if address else "activewindow"
    if _hypr_dispatch_ok(["sendkeystate", f"{mods}, C, down, {target}"]):
        try:
            time.sleep(hold_seconds)
        finally:
            _hypr_dispatch_ok(["sendkeystate", f"{mods}, C, up, {target}"])
        return True

    return False


def _read_watch_line(proc: subprocess.Popen[str], timeout: float) -> str | None:
    if not proc.stdout:
        return None
    deadline = time.monotonic() + max(0.0, timeout)
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return None
        try:
            ready, _, _ = select.select([proc.stdout], [], [], remaining)
        except (OSError, ValueError):
            return None
        if not ready:
            return None
        line = proc.stdout.readline()
        if not line:
            return None
        return line.strip()


def capture_via_synthetic_copy(
    address: str,
    is_terminal: bool,
    snapshot: dict,
    wait_timeout: float = 0.16,
) -> str:
    if not address:
        return ""

    watcher: subprocess.Popen[str] | None = None
    try:
        watcher = subprocess.Popen(
            ["wl-paste", "--watch", "sh", "-c", 'printf "EVENT:%s\\n" "${CLIPBOARD_STATE:-}"'],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            bufsize=1,
        )
    except OSError:
        return ""

    changed = False
    try:
        # Drain the initial startup event emitted by wl-paste --watch when it connects.
        initial_wait = 0.06 if snapshot.get("kind") != "empty" else 0.025
        _read_watch_line(watcher, initial_wait)

        if not dispatch_copy_shortcut(address, is_terminal):
            return ""

        deadline = time.monotonic() + wait_timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            line = _read_watch_line(watcher, remaining)
            if line is None:
                break
            if line == "EVENT:data":
                changed = True
                break
    finally:
        if watcher is not None:
            try:
                watcher.terminate()
                watcher.wait(timeout=0.2)
            except (OSError, subprocess.SubprocessError):
                try:
                    watcher.kill()
                    watcher.wait(timeout=0.1)
                except (OSError, subprocess.SubprocessError):
                    pass

    if not changed:
        return ""

    copied_types = read_mime_types(primary=False, timeout=0.25)
    copied_text = read_wayland_text(primary=False, types=copied_types, timeout=0.35)

    # Restore previous clipboard unless it already held the identical plain text.
    if not (snapshot.get("kind") == "text" and copied_text == snapshot.get("text")):
        restore_clipboard(snapshot)

    return copied_text


def capture_context() -> dict[str, object]:
    address, is_terminal = read_active_window()
    snapshot = snapshot_clipboard()
    clipboard = str(snapshot.get("text") or "")

    selection = capture_via_synthetic_copy(address, is_terminal, snapshot)
    if not selection:
        selection = read_wayland_text(primary=True, timeout=0.35)

    return {
        "address": address,
        "isTerminal": is_terminal,
        "primary": selection,
        "clipboard": clipboard,
    }


def main() -> int:
    sys.stdout.write(json.dumps(capture_context(), ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
