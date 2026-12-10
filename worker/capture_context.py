#!/usr/bin/env python3
"""Capture current Hyprland window info, primary selection, and clipboard as JSON."""

from __future__ import annotations

import json
import subprocess
import sys

MAX_CAPTURE_CHARS = 100_000


def read_cmd(cmd: list[str], timeout: float = 0.4) -> str:
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=False)
        if res.returncode == 0:
            return res.stdout[:MAX_CAPTURE_CHARS]
    except (OSError, subprocess.SubprocessError):
        pass
    return ""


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
            is_term = cls in (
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
        return address, is_term
    except ValueError:
        return "", False


def main() -> int:
    address, is_terminal = read_active_window()
    primary = read_cmd(["wl-paste", "--primary", "--no-newline", "--type", "text/plain"], timeout=0.35)
    if not primary:
        primary = read_cmd(["wl-paste", "--primary", "--no-newline"], timeout=0.35)
    clipboard = read_cmd(["wl-paste", "--no-newline", "--type", "text/plain"], timeout=0.35)
    if not clipboard:
        clipboard = read_cmd(["wl-paste", "--no-newline"], timeout=0.35)

    sys.stdout.write(json.dumps({
        "address": address,
        "isTerminal": is_terminal,
        "primary": primary,
        "clipboard": clipboard,
    }, ensure_ascii=False) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
