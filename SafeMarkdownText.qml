import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Markdown.js" as Markdown

// Safe inline Markdown text renderer.
// Every character of `rawText` is HTML-escaped inside Markdown.renderInlineHtml()
// before a strictly whitelisted subset of StyledText tags (<b>, <i>, <s>, <u>,
// <font>, <br/>) is emitted. Raw HTML and <img> tags can never be interpreted.
Text {
  id: root

  property string rawText: ""
  property color codeColor: Commons.Color.menu.selectedText
  property color accentColor: Commons.Color.menu.selectedText
  property string monoFamily: Style.font.family

  textFormat: Text.StyledText
  text: Markdown.renderInlineHtml(rawText, String(codeColor), String(accentColor), monoFamily)
  color: Commons.Color.menu.text
  font.family: Style.font.menuFamily
  font.pixelSize: Style.font.subtitle
  wrapMode: Text.Wrap
  lineHeight: 1.45
}
