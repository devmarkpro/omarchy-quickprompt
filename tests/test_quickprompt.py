#!/usr/bin/env python3
"""Unit and regression tests for Omarchy QuickPrompt."""

from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

PLUGIN_DIR = Path(__file__).resolve().parent.parent
RUNNER_PATH = PLUGIN_DIR / "worker" / "runner.py"
SYNC_BINDINGS_PATH = PLUGIN_DIR / "worker" / "sync_bindings.py"
CAPTURE_CONTEXT_PATH = PLUGIN_DIR / "worker" / "capture_context.py"
MODEL_JS_PATH = PLUGIN_DIR / "PromptModel.js"
MARKDOWN_JS_PATH = PLUGIN_DIR / "Markdown.js"
DEFAULTS_PATH = PLUGIN_DIR / "defaults" / "prompts.json"
I18N_PATH = PLUGIN_DIR / "i18n" / "en.json"


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def load_runner_module():
    return load_module("prompt_runner_worker", RUNNER_PATH)


def load_sync_bindings_module():
    return load_module("prompt_sync_bindings", SYNC_BINDINGS_PATH)


def load_capture_context_module():
    return load_module("prompt_capture_context", CAPTURE_CONTEXT_PATH)


def run_js_file(path: Path, expr: str):
    # Strip QML `.pragma library` directive and evaluate in Node.
    src = path.read_text(encoding="utf-8").replace(".pragma library", "")
    script = f"{src}\nconsole.log(JSON.stringify(({expr})));\n"
    res = subprocess.run(["node", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(res.stdout)


def run_prompt_model_js(expr: str):
    return run_js_file(MODEL_JS_PATH, expr)


def run_markdown_js(expr: str):
    return run_js_file(MARKDOWN_JS_PATH, expr)


class WorkerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.runner = load_runner_module()

    def test_parse_agy_models_output(self) -> None:
        sample = (
            "Fetching available models...\n"
            "gemini-4-neon-high\tGemini 4 Neon (High)\n"
            "claude-opus-5-5-medium\tClaude Opus 5.5 (Medium)\n"
            "gemini-4-neon-high\tDuplicate\n"
        )
        models = self.runner.parse_agy_models_output(sample)
        self.assertEqual(
            models,
            [
                {"id": "gemini-4-neon-high", "name": "Gemini 4 Neon (High)"},
                {"id": "claude-opus-5-5-medium", "name": "Claude Opus 5.5 (Medium)"},
            ],
        )

    def test_parse_opencode_models_output(self) -> None:
        sample = (
            "opencode/big-pickle\n"
            "openrouter/~anthropic/claude-opus-latest\n"
            "not a model line\n"
            "opencode/big-pickle\n"
        )
        models = self.runner.parse_opencode_models_output(sample)
        self.assertEqual(
            models,
            [
                {"id": "opencode/big-pickle", "name": "opencode/big-pickle"},
                {"id": "openrouter/~anthropic/claude-opus-latest", "name": "openrouter/~anthropic/claude-opus-latest"},
            ],
        )

    def test_compose_prompt(self) -> None:
        self.assertEqual(self.runner.compose_prompt("Hello", ""), "Hello")
        self.assertEqual(
            self.runner.compose_prompt("Hello", "Return only text."),
            "Instructions: Return only text.\n\nHello",
        )
        acp_prompt = self.runner.compose_acp_prompt("Hello", "Return only text.")
        self.assertIn("Return only text.", acp_prompt)
        self.assertIn("do not invoke any tools", acp_prompt.lower())
        self.assertTrue(acp_prompt.endswith("\n\nHello"))

    def test_build_permission_denial_result_prefers_reject_option(self) -> None:
        params = {
            "options": [
                {"optionId": "allow", "kind": "allow_once"},
                {"optionId": "deny", "kind": "reject_once"},
            ]
        }
        self.assertEqual(
            self.runner.build_permission_denial_result(params),
            {"outcome": {"outcome": "selected", "optionId": "deny"}},
        )
        self.assertEqual(
            self.runner.build_permission_denial_result({"options": []}),
            {"outcome": {"outcome": "cancelled"}},
        )

    def test_sanitize_error_strips_ansi_and_bounds_length(self) -> None:
        raw = "\x1b[31mError:\x1b[0m " + ("x" * 5000)
        cleaned = self.runner.sanitize_error(raw)
        self.assertNotIn("\x1b", cleaned)
        self.assertTrue(cleaned.startswith("Error: "))
        self.assertLessEqual(len(cleaned), self.runner.MAX_ERROR_CHARS + 3)

    def test_adapter_commands_enforce_text_only_policy_and_omit_prompt_from_argv(self) -> None:
        secret = "SENSITIVE_CLIPBOARD_SELECTION_9941"

        claude_cmd = self.runner.build_claude_command("sonnet", "Return only text.")
        self.assertIn("--tools", claude_cmd)
        self.assertEqual(claude_cmd[claude_cmd.index("--tools") + 1], "")
        self.assertIn("--strict-mcp-config", claude_cmd)
        self.assertIn("--permission-mode", claude_cmd)
        self.assertEqual(claude_cmd[claude_cmd.index("--permission-mode") + 1], "dontAsk")
        self.assertIn("--permission-prompts", claude_cmd)
        self.assertEqual(claude_cmd[claude_cmd.index("--permission-prompts") + 1], "none")

        codex_cmd = self.runner.build_codex_command("o3")
        self.assertEqual(codex_cmd[-1], "-")
        self.assertIn("--sandbox", codex_cmd)
        self.assertEqual(codex_cmd[codex_cmd.index("--sandbox") + 1], "read-only")
        self.assertIn("--ephemeral", codex_cmd)
        self.assertIn("shell_tool", codex_cmd)
        self.assertIn("unified_exec", codex_cmd)
        self.assertIn('approval_policy="never"', codex_cmd)
        self.assertIn("mcp_servers={}", codex_cmd)
        self.assertIn('web_search="disabled"', codex_cmd)

        pi_cmd = self.runner.build_pi_command(model="anthropic/claude")
        for flag in ("--no-tools", "--no-mcp", "--no-session", "--no-skills", "--no-context-files", "--no-extensions"):
            self.assertIn(flag, pi_cmd)

        local_cmd = self.runner.build_pi_command(local_overlay=("/ext.js", "local", "qwen"))
        self.assertIn("--no-tools", local_cmd)
        self.assertIn("--no-extensions", local_cmd)
        self.assertIn("--extension", local_cmd)

        agy_print_cmd = self.runner.build_agy_print_command("gemini")
        self.assertIn("--disable-slash-commands", agy_print_cmd)
        self.assertIn("--sandbox", agy_print_cmd)
        self.assertIn("--mode", agy_print_cmd)
        self.assertEqual(agy_print_cmd[agy_print_cmd.index("--mode") + 1], "plan")
        self.assertEqual(agy_print_cmd[-2:], ["--print", ""])

        agy_acp_cmd = self.runner.AcpEngine("agy")._command()
        self.assertIn("--include-default-customizations=false", agy_acp_cmd)
        self.assertIn("--sandbox", agy_acp_cmd)

        opencode_env = self.runner.build_restricted_env("opencode")
        self.assertIsNotNone(opencode_env)
        assert opencode_env is not None
        self.assertEqual(json.loads(opencode_env["OPENCODE_PERMISSION"]), {"*": "deny"})
        self.assertEqual(json.loads(opencode_env["OPENCODE_CONFIG_CONTENT"]), {"permission": {"*": "deny"}, "mcp": {}})

        copilot_acp_cmd = self.runner.AcpEngine("copilot")._command()
        self.assertIn("--available-tools", copilot_acp_cmd)
        self.assertEqual(copilot_acp_cmd[copilot_acp_cmd.index("--available-tools") + 1], "")
        self.assertIn("--disable-builtin-mcps", copilot_acp_cmd)
        self.assertIn("--no-custom-instructions", copilot_acp_cmd)

        worker = self.runner.PromptWorker()
        try:
            for agent_id in ("pi", "opencode", "agy"):
                captured: dict[str, object] = {}

                def fake_plain(cmd, on_chunk, stdin_text=None, env=None):
                    captured["cmd"] = cmd
                    captured["stdin_text"] = stdin_text
                    captured["env"] = env
                    return "ok"

                with mock.patch.object(worker, "_run_plain_streaming", side_effect=fake_plain):
                    worker._run_generic(agent_id, f"Summarize: {secret}", "Return text.", "m1", lambda _: None)

                cmd_list = captured["cmd"]
                assert isinstance(cmd_list, list)
                self.assertTrue(all(secret not in str(arg) for arg in cmd_list), f"secret leaked in argv for {agent_id}")
                self.assertIn(secret, str(captured["stdin_text"]))

            with self.assertRaises(RuntimeError):
                worker._run_generic("unknown-agent", f"Summarize: {secret}", "", "", lambda _: None)
        finally:
            worker.shutdown()

    def test_bounded_process_drains_heavy_stderr_without_deadlock(self) -> None:
        worker = self.runner.PromptWorker()
        try:
            script = (
                "import sys\n"
                "prompt = sys.stdin.read()\n"
                "sys.stderr.write('E' * (256 * 1024))\n"
                "sys.stderr.flush()\n"
                "sys.stdout.write('OK:' + prompt)\n"
                "sys.stdout.flush()\n"
            )
            received: list[str] = []
            rc, stderr_text, stopped = worker._run_bounded_process(
                [sys.executable, "-c", script],
                lambda chunk: (received.append(chunk) or True),
                stdin_text="hello-stdin",
                line_mode=False,
                timeout=10.0,
                max_stderr_bytes=1024,
            )
            self.assertEqual(rc, 0)
            self.assertFalse(stopped)
            self.assertEqual("".join(received), "OK:hello-stdin")
            self.assertEqual(len(stderr_text), 1024)
        finally:
            worker.shutdown()

    def test_codex_enforces_result_char_cap(self) -> None:
        worker = self.runner.PromptWorker()
        try:
            script = (
                "import json, sys\n"
                "sys.stdin.read()\n"
                "for _ in range(50):\n"
                "    print(json.dumps({'item': {'type': 'agent_message', 'text': 'A' * 100}}), flush=True)\n"
            )
            streamed: list[str] = []
            with mock.patch.object(self.runner, "MAX_RESULT_CHARS", 250), mock.patch.object(
                self.runner, "build_codex_command", return_value=[sys.executable, "-c", script]
            ):
                out = worker._run_codex("prompt", "system", "", streamed.append)
            self.assertEqual(len(out), 250)
            self.assertEqual("".join(streamed), out)
        finally:
            worker.shutdown()

    def test_bounded_process_enforces_stdout_byte_cap_and_deadline(self) -> None:
        worker = self.runner.PromptWorker()
        try:
            # Byte cap terminates a noisy producer cleanly.
            noisy_script = "import sys\nfor _ in range(500):\n    sys.stdout.write('X' * 1024)\n    sys.stdout.flush()\n"
            got: list[str] = []
            _, _, stopped = worker._run_bounded_process(
                [sys.executable, "-c", noisy_script],
                lambda chunk: (got.append(chunk) or True),
                line_mode=False,
                timeout=10.0,
                max_stdout_bytes=4096,
            )
            self.assertTrue(stopped)
            self.assertLessEqual(len("".join(got).encode("utf-8")), 4096)

            # Deadline terminates a stalled producer promptly.
            t0 = time.monotonic()
            with self.assertRaisesRegex(RuntimeError, "timed out"):
                worker._run_bounded_process(
                    [sys.executable, "-c", "import time; time.sleep(30)"],
                    lambda _: True,
                    line_mode=False,
                    timeout=0.4,
                )
            self.assertLess(time.monotonic() - t0, 5.0)
        finally:
            worker.shutdown()

    def test_acp_ensure_started_stops_process_on_initialize_error(self) -> None:
        eng = self.runner.AcpEngine("agy")
        stopped = []

        class DummyProc:
            stdin = None
            stdout = None
            stderr = None
            terminated = False
            def poll(self):
                return 0 if self.terminated else None
            def terminate(self):
                self.terminated = True
            def wait(self, timeout=None):
                return 0

        orig_popen = self.runner.subprocess.Popen
        try:
            self.runner.subprocess.Popen = lambda *a, **kw: DummyProc()
            eng._send = lambda payload: None
            eng._wait_response = lambda expected_id, on_update=None: (_ for _ in ()).throw(RuntimeError("init boom"))
            orig_stop = eng.stop
            def spy_stop():
                stopped.append(True)
                orig_stop()
            eng.stop = spy_stop
            with self.assertRaises(RuntimeError):
                eng.ensure_started()
            self.assertEqual(stopped, [True])
            self.assertIsNone(eng.proc)
        finally:
            self.runner.subprocess.Popen = orig_popen


class PromptModelJsTests(unittest.TestCase):
    def test_parse_inline_enum_and_text_placeholders(self) -> None:
        parsed = run_prompt_model_js(
            'parsePlaceholders("Translate to {language:English|Spanish|Persian} in {tone} style: {selection} {clipboard}")'
        )
        self.assertTrue(parsed["usesSelection"])
        self.assertTrue(parsed["usesClipboard"])
        self.assertEqual(len(parsed["enums"]), 1)
        self.assertEqual(parsed["enums"][0]["key"], "language")
        self.assertEqual(parsed["enums"][0]["options"], ["English", "Spanish", "Persian"])
        self.assertEqual(len(parsed["texts"]), 1)
        self.assertEqual(parsed["texts"][0]["key"], "tone")

    def test_render_template_replaces_inline_enum_syntax(self) -> None:
        out = run_prompt_model_js(
            'renderTemplate("Translate to {language:English|Spanish}:\\n\\n{selection}", {language: "Spanish", selection: "Hello"})'
        )
        self.assertEqual(out, "Translate to Spanish:\n\nHello")

    def test_strip_markup_neutralizes_html_and_image_tags(self) -> None:
        payload = '<img src="https://example.invalid/tracker"><b>Hello</b>'
        cleaned = run_prompt_model_js(f"stripMarkup({json.dumps(payload)})")
        self.assertNotIn("<", cleaned)
        self.assertNotIn(">", cleaned)
        self.assertIn("Hello", cleaned)

    def test_defaults_and_i18n_valid_json(self) -> None:
        defaults = json.loads(DEFAULTS_PATH.read_text(encoding="utf-8"))
        self.assertGreaterEqual(len(defaults["prompts"]), 7)
        i18n = json.loads(I18N_PATH.read_text(encoding="utf-8"))
        self.assertIn("picker.searchPlaceholder", i18n)
        self.assertIsInstance(i18n["context.chars"], dict)

    def test_fuzzy_filter_prioritizes_name_matches(self) -> None:
        prompts = json.loads(DEFAULTS_PATH.read_text(encoding="utf-8"))["prompts"]
        matched = run_prompt_model_js(f"filterPrompts({json.dumps(prompts)}, 'trans')")
        self.assertEqual(matched[0]["id"], "translate")

    def test_no_raw_autotext_in_plugin_qml(self) -> None:
        # Regression check: every QML Text element outside PlainText.qml, SectionLabel.qml,
        # and SafeMarkdownText.qml must use PlainText/SectionLabel/SafeMarkdownText.
        for qml in PLUGIN_DIR.glob("*.qml"):
            if qml.name in ("PlainText.qml", "SectionLabel.qml", "SafeMarkdownText.qml"):
                continue
            text = qml.read_text(encoding="utf-8")
            self.assertNotRegex(text, r"\bText\s*\{", f"Raw Text element found in {qml.name}; use PlainText")

        safe_md = (PLUGIN_DIR / "SafeMarkdownText.qml").read_text(encoding="utf-8")
        self.assertIn("textFormat: TextEdit.RichText", safe_md)
        self.assertIn("readOnly: true", safe_md)
        self.assertIn("selectByMouse: true", safe_md)
        self.assertIn("Markdown.renderInlineHtml(", safe_md)

    def test_shortcut_normalization_and_display(self) -> None:
        self.assertEqual(run_prompt_model_js('normalizeShortcut("meta + alt + g")'), "SUPER + ALT + G")
        self.assertEqual(run_prompt_model_js('normalizeShortcut("Shift+Control+Enter")'), "CTRL + SHIFT + RETURN")
        self.assertEqual(run_prompt_model_js('normalizeShortcut("")'), "")
        self.assertIsNone(run_prompt_model_js('normalizeShortcut("G")'))
        self.assertIsNone(run_prompt_model_js('normalizeShortcut("SUPER + G\\"; os.execute(\\"id\\")")'))
        self.assertEqual(run_prompt_model_js('formatShortcutDisplay("SUPER + ALT + G")'), "Super+Alt+G")
        self.assertEqual(run_prompt_model_js('formatShortcutDisplay("CTRL + SHIFT + RETURN")'), "Ctrl+Shift+Enter")

    def test_shortcut_from_qt_event(self) -> None:
        # Qt.Key_G = 0x47, MetaModifier | AltModifier = 0x18000000
        self.assertEqual(run_prompt_model_js("shortcutFromQtEvent(0x47, 0x18000000)"), "SUPER + ALT + G")
        # Bare Shift modifier key
        self.assertEqual(run_prompt_model_js("shortcutFromQtEvent(0x01000020, 0x02000000)"), "")
        # Unmodified G rejected
        self.assertIsNone(run_prompt_model_js("shortcutFromQtEvent(0x47, 0)"))

    def test_hypr_bind_snippet_uses_prompt_shortcut(self) -> None:
        snippet = run_prompt_model_js(
            'hyprBindSnippet({id: "fix-grammar", name: "Fix \\"Grammar\\"", shortcut: "super+alt+g"})'
        )
        self.assertIn('o.bind("SUPER + ALT + G", "Fix \\"Grammar\\""', snippet)
        self.assertIn('\\"promptId\\":\\"fix-grammar\\"', snippet)


class SyncBindingsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.sync = load_sync_bindings_module()

    def test_render_bindings_lua_escapes_and_deduplicates(self) -> None:
        prompts = [
            {"id": "fix-grammar", "name": 'Fix "Grammar"\nNow', "shortcut": "super+alt+g"},
            {"id": "dup", "name": "Duplicate", "shortcut": "SUPER + ALT + G"},
            {"id": "bad id!", "name": "Bad", "shortcut": "SUPER + ALT + B"},
            {"id": "no-key", "name": "No Key", "shortcut": ""},
        ]
        lua, count = self.sync.render_bindings_lua(prompts)
        self.assertEqual(count, 1)
        self.assertIn('o.bind("SUPER + ALT + G", "QuickPrompt: Fix \\"Grammar\\" Now"', lua)
        self.assertNotIn("Duplicate", lua)
        self.assertNotIn("Bad", lua)

    def test_sync_bindings_writes_managed_file_and_idempotent_hook(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            cfg = Path(td)
            hypr_file = cfg / "hypr" / "bindings.lua"
            hypr_file.parent.mkdir(parents=True)
            hypr_file.write_text("-- existing\n", encoding="utf-8")

            # No shortcuts: does not modify ~/.config/hypr/bindings.lua
            res_empty = self.sync.sync_bindings(
                [{"id": "translate", "name": "Translate", "shortcut": ""}],
                cfg_root=cfg,
                reload_hyprland=False,
            )
            self.assertTrue(res_empty["ok"])
            self.assertEqual(res_empty["count"], 0)
            self.assertEqual(hypr_file.read_text(encoding="utf-8"), "-- existing\n")

            # Adding a shortcut writes managed bindings.lua and appends guarded hook once
            res = self.sync.sync_bindings(
                [{"id": "fix-grammar", "name": "Fix Grammar", "shortcut": "Super+Alt+G"}],
                cfg_root=cfg,
                reload_hyprland=False,
            )
            self.assertTrue(res["ok"])
            self.assertEqual(res["count"], 1)
            managed = cfg / "omarchy" / "quickprompt" / "bindings.lua"
            self.assertTrue(managed.is_file())
            self.assertIn('o.bind("SUPER + ALT + G"', managed.read_text(encoding="utf-8"))

            # Second sync must not duplicate the dofile hook
            self.sync.sync_bindings(
                [{"id": "fix-grammar", "name": "Fix Grammar", "shortcut": "Super+Alt+G"}],
                cfg_root=cfg,
                reload_hyprland=False,
            )
            hypr_text = hypr_file.read_text(encoding="utf-8")
            self.assertEqual(hypr_text.count("/omarchy/quickprompt/bindings.lua"), 1)


class MarkdownJsTests(unittest.TestCase):
    def test_bold_around_inline_code(self):
        for phrase in ("try + noun / -ing", "try + to + verb", "**literal**"):
            text = f"**`{phrase}`** = meaning"
            html = run_markdown_js(f'renderInlineHtml({json.dumps(text)}, "#ffaa00")')
            self.assertEqual(html, f'<b><font color="#ffaa00">{phrase}</font></b> = meaning')
        text = "**Key phrase: `a < b`**"
        html = run_markdown_js(f'renderInlineHtml({json.dumps(text)})')
        self.assertEqual(html, "<b>Key phrase: <font>a &lt; b</font></b>")

    def test_parse_blocks_handles_markdown_and_streaming_fences(self) -> None:
        sample = (
            "# Title\n\n"
            "Intro with **bold** and `code`.\n\n"
            "- Item one\n"
            "- Item two\n\n"
            "> A quote\n\n"
            "```python\n"
            "def hi():\n"
            "    return 1\n"
        )
        blocks = run_markdown_js(f"parseBlocks({json.dumps(sample)})")
        kinds = [b["type"] for b in blocks]
        self.assertEqual(kinds, ["heading", "paragraph", "list", "blockquote", "code"])
        self.assertEqual(blocks[0]["level"], 1)
        self.assertEqual(blocks[4]["lang"], "python")
        self.assertIn("return 1", blocks[4]["text"])

    def test_render_inline_html_escapes_untrusted_markup_and_images(self) -> None:
        payload = (
            '<img src="https://example.invalid/tracker">'
            "<script>alert(1)</script> "
            "![px](https://example.invalid/px.png) "
            "**bold** and `**literal**` and snake_case_var"
        )
        html = run_markdown_js(f'renderInlineHtml({json.dumps(payload)}, "#7aa2f7", "#7aa2f7", "monospace")')
        self.assertNotIn("<img", html.lower())
        self.assertNotIn("<script", html.lower())
        self.assertNotIn("<a ", html.lower())
        self.assertIn("&lt;img src=&quot;https://example.invalid/tracker&quot;&gt;", html)
        self.assertIn("<b>bold</b>", html)
        self.assertIn('<font face="monospace" color="#7aa2f7">**literal**</font>', html)
        self.assertIn("snake_case_var", html)

    def test_to_plain_text_strips_markdown_cleanly(self) -> None:
        sample = (
            "## Summary\n\n"
            "Use **bold**, *italic*, ~~old~~, and `snake_case_id`.\n\n"
            "> Quoted line\n\n"
            "```sh\n"
            "echo hi\n"
            "```\n\n"
            "See [Omarchy](https://omarchy.org) now."
        )
        plain = run_markdown_js(f"toPlainText({json.dumps(sample)})")
        self.assertEqual(
            plain,
            "Summary\n\n"
            "Use bold, italic, old, and snake_case_id.\n\n"
            "Quoted line\n\n"
            "echo hi\n\n"
            "See Omarchy (https://omarchy.org) now.",
        )

    def test_group_and_render_prose_blocks_coalesces_and_escapes(self) -> None:
        sample = (
            "# Overview\n\n"
            "First paragraph with **bold** and <script>bad()</script>.\n\n"
            "- Bullet ![img](https://evil.invalid/x.png) one\n"
            "- Bullet two\n\n"
            "```py\n"
            "print(1)\n"
            "```\n\n"
            "Closing line."
        )
        grouped = run_markdown_js(f"groupBlocksForRender(parseBlocks({json.dumps(sample)}))")
        self.assertEqual([b["type"] for b in grouped], ["prose", "code", "prose"])
        self.assertEqual([b["type"] for b in grouped[0]["blocks"]], ["heading", "paragraph", "list"])

        html = run_markdown_js(
            f"renderProseBlocksHtml(groupBlocksForRender(parseBlocks({json.dumps(sample)}))[0].blocks, "
            '{codeColor: "#7aa2f7", accentColor: "#7aa2f7", monoFamily: "monospace", bodySize: 15})'
        )
        self.assertIn("<b>bold</b>", html)
        self.assertIn("&lt;script&gt;bad()&lt;/script&gt;", html)
        self.assertNotIn("<script", html.lower())
        self.assertNotIn("<img", html.lower())
        self.assertIn("Bullet img one", html)
        self.assertIn("Bullet two", html)


class CaptureContextTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.capture = load_capture_context_module()

    def test_synthetic_copy_captures_selection_and_restores_text_clipboard(self) -> None:
        fake_proc = mock.MagicMock()
        fake_proc.stdout = object()
        watch_lines = iter(["EVENT:data", "EVENT:data"])

        with (
            mock.patch.object(self.capture, "read_active_window", return_value=("0x1234", False)),
            mock.patch.object(
                self.capture,
                "snapshot_clipboard",
                return_value={"kind": "text", "mime": "text/plain;charset=utf-8", "data": b"Old clip", "text": "Old clip"},
            ),
            mock.patch.object(self.capture.subprocess, "Popen", return_value=fake_proc),
            mock.patch.object(self.capture, "_read_watch_line", side_effect=lambda proc, timeout: next(watch_lines, None)),
            mock.patch.object(self.capture, "dispatch_copy_shortcut", return_value=True) as mock_dispatch,
            mock.patch.object(self.capture, "read_mime_types", return_value=["text/plain;charset=utf-8"]),
            mock.patch.object(self.capture, "read_wayland_text", return_value="Selected in Capacities") as mock_read,
            mock.patch.object(self.capture, "restore_clipboard") as mock_restore,
        ):
            result = self.capture.capture_context()

        self.assertEqual(
            result,
            {
                "address": "0x1234",
                "isTerminal": False,
                "primary": "Selected in Capacities",
                "clipboard": "Old clip",
            },
        )
        mock_dispatch.assert_called_once_with("0x1234", False)
        mock_read.assert_called_once_with(primary=False, types=["text/plain;charset=utf-8"], timeout=0.35)
        mock_restore.assert_called_once()
        fake_proc.terminate.assert_called_once()

    def test_falls_back_to_primary_when_synthetic_copy_has_no_selection(self) -> None:
        fake_proc = mock.MagicMock()
        fake_proc.stdout = object()
        # Only the initial watch event arrives; no clipboard update after Ctrl+C.
        watch_lines = iter(["EVENT:data"])

        with (
            mock.patch.object(self.capture, "read_active_window", return_value=("0x1234", True)),
            mock.patch.object(
                self.capture,
                "snapshot_clipboard",
                return_value={"kind": "text", "mime": "text/plain", "data": b"Old clip", "text": "Old clip"},
            ),
            mock.patch.object(self.capture.subprocess, "Popen", return_value=fake_proc),
            mock.patch.object(self.capture, "_read_watch_line", side_effect=lambda proc, timeout: next(watch_lines, None)),
            mock.patch.object(self.capture, "dispatch_copy_shortcut", return_value=True) as mock_dispatch,
            mock.patch.object(self.capture, "read_wayland_text", return_value="Primary fallback") as mock_read,
            mock.patch.object(self.capture, "restore_clipboard") as mock_restore,
        ):
            result = self.capture.capture_context()

        self.assertEqual(result["primary"], "Primary fallback")
        self.assertEqual(result["clipboard"], "Old clip")
        mock_dispatch.assert_called_once_with("0x1234", True)
        mock_read.assert_called_once_with(primary=True, timeout=0.35)
        mock_restore.assert_not_called()

    def test_dispatch_copy_shortcut_uses_terminal_mods_and_releases_key(self) -> None:
        calls: list[list[str]] = []

        def fake_ok(args: list[str], timeout: float = 0.2) -> bool:
            calls.append(args)
            return True

        with mock.patch.object(self.capture, "_hypr_dispatch_ok", side_effect=fake_ok):
            self.assertTrue(self.capture.dispatch_copy_shortcut("0xabc", is_terminal=True, hold_seconds=0.0))
            self.assertTrue(self.capture.dispatch_copy_shortcut("0xabc", is_terminal=False, hold_seconds=0.0))

        self.assertEqual(
            calls,
            [
                ['hl.dsp.send_key_state({ mods = "CTRL SHIFT", key = "C", state = "down" })'],
                ['hl.dsp.send_key_state({ mods = "CTRL SHIFT", key = "C", state = "up" })'],
                ['hl.dsp.send_key_state({ mods = "CTRL", key = "C", state = "down" })'],
                ['hl.dsp.send_key_state({ mods = "CTRL", key = "C", state = "up" })'],
            ],
        )

    def test_restore_clipboard_handles_text_image_empty_and_sensitive_without_pipes(self) -> None:
        run_calls: list[tuple[list[str], dict]] = []

        def fake_run(cmd, **kwargs):
            run_calls.append((cmd, kwargs))
            return subprocess.CompletedProcess(cmd, 0)

        with mock.patch.object(self.capture.subprocess, "run", side_effect=fake_run):
            self.capture.restore_clipboard({"kind": "empty", "mime": "", "data": b"", "text": ""})
            self.capture.restore_clipboard({"kind": "text", "mime": "UTF8_STRING", "data": b"hello", "text": "hello"})
            self.capture.restore_clipboard({"kind": "image", "mime": "image/png", "data": b"\x89PNG", "text": ""})
            self.capture.restore_clipboard(
                {"kind": "sensitive", "mime": "text/plain", "data": b"s3cr3t", "text": ""}
            )

        self.assertEqual(run_calls[0][0], ["wl-copy", "--clear"])
        self.assertEqual(run_calls[1][0], ["wl-copy"])
        self.assertEqual(run_calls[1][1]["input"], b"hello")
        self.assertEqual(run_calls[2][0], ["wl-copy", "--type", "image/png"])
        self.assertEqual(run_calls[2][1]["input"], b"\x89PNG")
        self.assertEqual(run_calls[3][0], ["wl-copy", "--sensitive"])
        self.assertEqual(run_calls[3][1]["input"], b"s3cr3t")
        for _, kwargs in run_calls:
            self.assertEqual(kwargs["stdout"], subprocess.DEVNULL)
            self.assertEqual(kwargs["stderr"], subprocess.DEVNULL)

    def test_sensitive_clipboard_is_not_exposed_as_context(self) -> None:
        with (
            mock.patch.object(
                self.capture,
                "read_mime_types",
                return_value=["text/plain;charset=utf-8", "x-kde-passwordManagerHint"],
            ),
            mock.patch.object(self.capture, "read_cmd_bytes", return_value=b"super-secret"),
        ):
            snap = self.capture.snapshot_clipboard()
            text = self.capture.read_wayland_text(primary=False, types=["text/plain", "x-kde-passwordManagerHint"])

        self.assertEqual(snap["kind"], "sensitive")
        self.assertEqual(snap["text"], "")
        self.assertEqual(snap["data"], b"super-secret")
        self.assertEqual(text, "")


if __name__ == "__main__":
    unittest.main()
