#!/usr/bin/env python3
"""Unit and regression tests for Omarchy QuickPrompt."""

from __future__ import annotations

import importlib.util
import json
import subprocess
import unittest
from pathlib import Path

PLUGIN_DIR = Path(__file__).resolve().parent.parent
RUNNER_PATH = PLUGIN_DIR / "worker" / "runner.py"
MODEL_JS_PATH = PLUGIN_DIR / "PromptModel.js"
DEFAULTS_PATH = PLUGIN_DIR / "defaults" / "prompts.json"
I18N_PATH = PLUGIN_DIR / "i18n" / "en.json"


def load_runner_module():
    spec = importlib.util.spec_from_file_location("prompt_runner_worker", RUNNER_PATH)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def run_prompt_model_js(expr: str):
    # Strip QML `.pragma library` directive and evaluate in Node.
    src = MODEL_JS_PATH.read_text(encoding="utf-8").replace(".pragma library", "")
    script = f"{src}\nconsole.log(JSON.stringify(({expr})));\n"
    res = subprocess.run(["node", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(res.stdout)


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

    def test_sanitize_error_strips_ansi_and_bounds_length(self) -> None:
        raw = "\x1b[31mError:\x1b[0m " + ("x" * 5000)
        cleaned = self.runner.sanitize_error(raw)
        self.assertNotIn("\x1b", cleaned)
        self.assertTrue(cleaned.startswith("Error: "))
        self.assertLessEqual(len(cleaned), self.runner.MAX_ERROR_CHARS + 3)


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
        # Regression check: every QML Text element outside PlainText.qml and SectionLabel.qml
        # must either use PlainText/SectionLabel or declare textFormat: Text.PlainText.
        for qml in PLUGIN_DIR.glob("*.qml"):
            if qml.name in ("PlainText.qml", "SectionLabel.qml"):
                continue
            text = qml.read_text(encoding="utf-8")
            self.assertNotRegex(text, r"\bText\s*\{", f"Raw Text element found in {qml.name}; use PlainText")


if __name__ == "__main__":
    unittest.main()
