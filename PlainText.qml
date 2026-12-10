import QtQuick
import qs.Commons
import qs.Commons as Commons

// Safe display text wrapper: always PlainText so untrusted prompt names,
// captured selections, and model output can never inject rich text markup.
Text {
  textFormat: Text.PlainText
  color: Commons.Color.menu.text
  font.family: Style.font.menuFamily
  font.pixelSize: Style.font.body
}
