import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Markdown.js" as Markdown

// Safe, mouse-selectable inline/prose Markdown text renderer.
// Every character of untrusted text is HTML-escaped inside Markdown.js
// before a strictly whitelisted subset of tags (<b>, <i>, <s>, <u>, <font>,
// <br/>, <p>) is emitted. Raw HTML and <img> tags can never be interpreted.
TextEdit {
  id: root

  property string rawText: ""
  property string richHtml: ""
  property real lineHeightFactor: 1.45
  property color codeColor: Commons.Color.menu.selectedText
  property color accentColor: Commons.Color.menu.selectedText
  property string monoFamily: Style.font.family
  property Item keyHandler: null

  readonly property string selectedPlainText: String(selectedText || "").replace(/\u2029|\u2028/g, "\n")

  signal selectionActivated(var editor)

  readOnly: true
  selectByMouse: true
  selectByKeyboard: true
  persistentSelection: true
  cursorVisible: false
  activeFocusOnTab: false
  textFormat: TextEdit.RichText
  text: {
    if (richHtml.length > 0) return richHtml
    if (!rawText) return ""
    var lhPct = Math.round(Math.max(1.0, Math.min(2.5, lineHeightFactor)) * 100)
    return '<p style="margin:0; line-height:' + lhPct + '%;">'
      + Markdown.renderInlineHtml(rawText, String(codeColor), String(accentColor), monoFamily)
      + "</p>"
  }
  color: Commons.Color.menu.text
  selectionColor: Util.alpha(accentColor, 0.30)
  selectedTextColor: color
  font.family: Style.font.menuFamily
  font.pixelSize: Style.font.subtitle
  wrapMode: TextEdit.Wrap

  Keys.priority: Keys.BeforeItem
  Keys.forwardTo: keyHandler ? [keyHandler] : []

  onSelectedTextChanged: {
    if (selectedText.length > 0) selectionActivated(root)
  }

  HoverHandler {
    cursorShape: Qt.IBeamCursor
  }
}
