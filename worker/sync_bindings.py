#!/usr/bin/env python3
"""Sync per-prompt global Hyprland keybindings for Omarchy QuickPrompt.

Reads a JSON payload {"prompts": [...]} from stdin, writes a managed Lua file at
~/.config/omarchy/quickprompt/bindings.lua, ensures ~/.config/hypr/bindings.lua
loads it via a guarded dofile(...) line when at least one shortcut is set, and
reloads Hyprland with automatic rollback if Hyprland reports any config error.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

PLUGIN_ID = "io.github.devmarkpro.quickprompt"
MODIFIER_ORDER = ("SUPER", "CTRL", "ALT", "SHIFT")
MODIFIER_ALIASES = {
    "SUPER": "SUPER",
    "META": "SUPER",
    "WIN": "SUPER",
    "MOD4": "SUPER",
    "CTRL": "CTRL",
    "CONTROL": "CTRL",
    "ALT": "ALT",
    "MOD1": "ALT",
    "SHIFT": "SHIFT",
}
NAMED_KEYS = {
    "SPACE": "SPACE",
    "RETURN": "RETURN",
    "ENTER": "RETURN",
    "TAB": "TAB",
    "BACKSPACE": "BACKSPACE",
    "DELETE": "DELETE",
    "INSERT": "INSERT",
    "HOME": "HOME",
    "END": "END",
    "PAGEUP": "PAGE_UP",
    "PAGE_UP": "PAGE_UP",
    "PAGEDOWN": "PAGE_DOWN",
    "PAGE_DOWN": "PAGE_DOWN",
    "UP": "UP",
    "DOWN": "DOWN",
    "LEFT": "LEFT",
    "RIGHT": "RIGHT",
    "MINUS": "MINUS",
    "EQUAL": "EQUAL",
    "BRACKETLEFT": "BRACKETLEFT",
    "BRACKETRIGHT": "BRACKETRIGHT",
    "SEMICOLON": "SEMICOLON",
    "APOSTROPHE": "APOSTROPHE",
    "COMMA": "COMMA",
    "PERIOD": "PERIOD",
    "SLASH": "SLASH",
    "BACKSLASH": "BACKSLASH",
    "GRAVE": "GRAVE",
}

DOFILE_MARKER = "/omarchy/quickprompt/bindings.lua"
DOFILE_SNIPPET = (
    "-- Added by QuickPrompt: per-prompt global shortcuts managed in QuickPrompt.\n"
    'do local path = (os.getenv("XDG_CONFIG_HOME") or os.getenv("HOME") .. "/.config")'
    ' .. "/omarchy/quickprompt/bindings.lua"; local file = io.open(path, "r");'
    " if file then file:close(); dofile(path) end end\n"
)


def config_root() -> Path:
    return Path(os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config"))


def normalize_shortcut(raw: Any) -> str | None:
    text = str(raw or "").strip()
    if not text:
        return ""
    mods: set[str] = set()
    key_token = ""
    for part in text.split("+"):
        tok = part.strip()
        if not tok:
            return None
        upper = tok.upper()
        if upper in MODIFIER_ALIASES:
            mods.add(MODIFIER_ALIASES[upper])
            continue
        if key_token:
            return None
        if upper in NAMED_KEYS:
            key_token = NAMED_KEYS[upper]
        elif re.fullmatch(r"F([1-9]|1[0-2])", upper):
            key_token = upper
        elif re.fullmatch(r"[A-Z0-9]", upper):
            key_token = upper
        elif re.fullmatch(r"[A-Za-z0-9_]{2,24}", tok):
            key_token = tok
        else:
            return None
    ordered_mods = [m for m in MODIFIER_ORDER if m in mods]
    if not ordered_mods or not key_token:
        return None
    return " + ".join(ordered_mods + [key_token])


def lua_escape(value: str) -> str:
    cleaned = re.sub(r"[\r\n\x00-\x1f]", " ", str(value or "")).strip()
    return cleaned.replace("\\", "\\\\").replace('"', '\\"')


def render_bindings_lua(prompts: list[dict[str, Any]]) -> tuple[str, int]:
    lines = [
        "-- Managed by QuickPrompt. Edit shortcuts inside QuickPrompt (Ctrl+E).",
        "",
    ]
    seen_shortcuts: set[str] = set()
    count = 0
    for prompt in prompts:
        if not isinstance(prompt, dict):
            continue
        prompt_id = str(prompt.get("id") or "").strip()
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", prompt_id):
            continue
        shortcut = normalize_shortcut(prompt.get("shortcut"))
        if not shortcut or shortcut in seen_shortcuts:
            continue
        seen_shortcuts.add(shortcut)
        name = lua_escape(str(prompt.get("name") or prompt_id))[:64]
        desc = f"QuickPrompt: {name}"
        payload = json.dumps({"promptId": prompt_id}, separators=(",", ":"))
        cmd = f"omarchy-shell shell summon {PLUGIN_ID} '{payload}'"
        lines.append(f'o.bind("{shortcut}", "{desc}", "{lua_escape(cmd)}")')
        count += 1
    return "\n".join(lines).rstrip() + "\n", count


def atomic_write(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(content, encoding="utf-8")
    tmp.replace(path)


def ensure_hypr_hook(hypr_bindings_path: Path) -> bool:
    """Append the guarded dofile line to ~/.config/hypr/bindings.lua if absent.

    Returns True if the file was modified.
    """
    existing = ""
    if hypr_bindings_path.is_file():
        existing = hypr_bindings_path.read_text(encoding="utf-8")
        if DOFILE_MARKER in existing:
            return False
    prefix = existing
    if prefix and not prefix.endswith("\n"):
        prefix += "\n"
    if prefix:
        prefix += "\n"
    atomic_write(hypr_bindings_path, prefix + DOFILE_SNIPPET)
    return True


def run_hyprctl(*args: str, timeout: float = 5.0) -> tuple[int, str]:
    try:
        res = subprocess.run(
            ["hyprctl", *args],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
        return res.returncode, (res.stdout or "").strip()
    except (OSError, subprocess.SubprocessError) as exc:
        return 1, str(exc)


def sync_bindings(
    prompts: list[dict[str, Any]],
    *,
    cfg_root: Path | None = None,
    reload_hyprland: bool = True,
) -> dict[str, Any]:
    root = cfg_root or config_root()
    managed_path = root / "omarchy" / "quickprompt" / "bindings.lua"
    hypr_bindings_path = root / "hypr" / "bindings.lua"

    rendered, count = render_bindings_lua(prompts)
    had_managed = managed_path.is_file()
    prev_managed = managed_path.read_text(encoding="utf-8") if had_managed else None

    hook_added = False
    if count > 0:
        hook_added = ensure_hypr_hook(hypr_bindings_path)

    changed = (prev_managed != rendered) or hook_added
    if count > 0 or had_managed:
        atomic_write(managed_path, rendered)

    if not reload_hyprland or not changed:
        return {"ok": True, "count": count, "reloaded": False}

    # Check pre-existing config errors so we only fail on errors introduced by our update.
    _, pre_errors = run_hyprctl("configerrors")
    rc, reload_out = run_hyprctl("reload")
    if rc != 0:
        return {"ok": False, "count": count, "error": reload_out or "hyprctl reload failed"}

    _, post_errors = run_hyprctl("configerrors")
    if post_errors and post_errors != pre_errors:
        # Roll back managed bindings file and reload Hyprland cleanly.
        if prev_managed is not None:
            atomic_write(managed_path, prev_managed)
        elif managed_path.is_file():
            try:
                managed_path.unlink()
            except OSError:
                pass
        run_hyprctl("reload")
        return {"ok": False, "count": count, "error": post_errors}

    return {"ok": True, "count": count, "reloaded": True}


def main() -> int:
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw or "{}")
    except ValueError:
        sys.stdout.write(json.dumps({"ok": False, "error": "Invalid JSON input"}) + "\n")
        return 1
    prompts = payload.get("prompts") if isinstance(payload, dict) else []
    if not isinstance(prompts, list):
        prompts = []
    result = sync_bindings(prompts)
    sys.stdout.write(json.dumps(result, ensure_ascii=False) + "\n")
    return 0 if result.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())
