import QtQuick
import qs.Commons
import qs.Commons as Commons

// Alpha-stepped muted section label (0.55 ink floor). Unlike Qt.darker(),
// alpha stays subordinate on both dark and light Omarchy themes.
Text {
  id: root

  property color foreground: Commons.Color.menu.text
  property string fontFamily: Style.font.menuFamily
  property real fontSize: Style.font.caption

  textFormat: Text.PlainText
  color: Util.alpha(foreground, 0.55)
  font.family: fontFamily
  font.pixelSize: fontSize
  font.bold: true
  topPadding: Math.ceil(fontSize * 0.15)
}
