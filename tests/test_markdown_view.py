"""Render nested Markdown models in Qt without starting the desktop shell."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


PLUGIN = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("qml6"), "requires Qt 6 qml6 runtime")
class MarkdownViewTests(unittest.TestCase):
    def test_list_items_and_table_cells_are_visible(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            shutil.copy(PLUGIN / "Markdown.js", root)
            # Replace only the shell theme. Keep Qt's real Loader and Repeaters.
            for name in ("MarkdownView.qml", "PlainText.qml", "SafeMarkdownText.qml"):
                source = (PLUGIN / name).read_text()
                source = source.replace("import qs.Commons as Commons", "")
                source = source.replace("import qs.Commons", 'import "Theme.js" as Theme')
                for prefix in ("Commons.Color", "Style", "Util"):
                    source = source.replace(prefix + ".", "Theme.")
                (root / name).write_text(source)
            (root / "Theme.js").write_text("""
var menu = { text: "white", border: "gray", selectedText: "yellow" }
var font = { family: "monospace", menuFamily: "sans", heading: 18, title: 16, subtitle: 14, body: 14, bodySmall: 12, caption: 11 }
var spacing = { md: 8, sm: 6, xs: 4 }
var cornerRadius = 4
var normalBorderWidth = 1
function space(n) { return n }
function alpha(color, opacity) { return color }
""")
            view = root / "Check.qml"
            view.write_text(r"""
import QtQuick
MarkdownView {
    id: view
    width: 600
    sourceText: "**Examples**\n- first\n- second\n\n1. numbered\n\n| A | B |\n| --- | --- |\n| left | right |"
    function collect(item, result) {
        if ((item.rawText || item.richHtml) && item.height > 0 && item.width > 0) {
            if (typeof item.getText === "function" && item.length > 0) {
                result.push(item.getText(0, item.length).replace(/\u2029|\u2028/g, "\n"))
            } else if (item.rawText) {
                result.push(item.rawText)
            }
        }
        for (let child of item.children) collect(child, result)
    }
    Timer {
        running: true
        interval: 100
        onTriggered: {
            let result = []
            view.collect(view, result)
            console.warn("Rendered " + result.join("|"))
            Qt.quit()
        }
    }
}
""")
            run = subprocess.run(
                ["qml6", str(view)], capture_output=True, text=True, timeout=10,
                env=dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_FORCE_STDERR_LOGGING="1"),
            )
            self.assertEqual(run.returncode, 0, run.stderr)
            for expected in ("Examples", "first", "second", "numbered", "A|B|left|right"):
                self.assertIn(expected, run.stderr)
