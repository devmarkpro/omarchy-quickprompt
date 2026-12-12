import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Raycast-style bottom-right Actions (^K) floating popover.
Item {
  id: root

  property bool opened: false
  property var actions: []
  property int selectedIndex: 0
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  property string fontFamily: Style.font.menuFamily
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(8))

  signal triggered(string actionId)
  signal dismissed()

  visible: opened || opacity > 0
  opacity: opened ? 1 : 0

  Behavior on opacity {
    NumberAnimation { duration: Style.duration(100); easing.type: Easing.OutCubic }
  }

  function open(actionList) {
    actions = Array.isArray(actionList) ? actionList : []
    selectedIndex = 0
    opened = true
  }

  function close() {
    opened = false
  }

  function handleKey(event) {
    if (!opened) return false
    var ctrl = !!(event.modifiers & Qt.ControlModifier)
    if (event.key === Qt.Key_Escape || (ctrl && event.key === Qt.Key_K)) {
      dismissed()
      return true
    }
    if (event.key === Qt.Key_Down || (ctrl && event.key === Qt.Key_J)) {
      if (actions.length > 0) selectedIndex = (selectedIndex + 1) % actions.length
      return true
    }
    if (event.key === Qt.Key_Up) {
      if (actions.length > 0) selectedIndex = (selectedIndex - 1 + actions.length) % actions.length
      return true
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      if (selectedIndex >= 0 && selectedIndex < actions.length) {
        var act = actions[selectedIndex]
        close()
        triggered(String(act.id || ""))
      }
      return true
    }
    return false
  }

  MouseArea {
    anchors.fill: parent
    enabled: root.opened
    onClicked: root.dismissed()
  }

  Rectangle {
    id: popup
    width: Style.space(264)
    height: Math.min(Style.space(340), actionCol.implicitHeight + Style.space(12))
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    anchors.rightMargin: Style.space(12)
    anchors.bottomMargin: Style.space(48)
    radius: root.innerRadius
    color: root.background
    border.width: 1
    border.color: Util.alpha(root.border, 0.55)

    MouseArea { anchors.fill: parent; onClicked: {} }

    Column {
      id: actionCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Style.space(6)
      spacing: Style.space(2)

      Repeater {
        model: root.actions

        Rectangle {
          required property var modelData
          required property int index

          readonly property bool isCurrent: index === root.selectedIndex
          readonly property bool isDestructive: !!modelData.destructive

          width: actionCol.width
          height: Style.space(32)
          radius: Math.max(Style.space(4), root.innerRadius - Style.space(2))
          color: isCurrent
            ? (isDestructive ? Util.alpha(Commons.Color.urgent, 0.18) : root.selectedBackground)
            : (rowMouse.containsMouse ? Util.alpha(root.foreground, 0.05) : "transparent")

          MouseArea {
            id: rowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: root.selectedIndex = index
            onClicked: {
              root.close()
              root.triggered(String(modelData.id || ""))
            }
          }

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(10)
            anchors.right: shortcutBadge.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(8)

            PlainText {
              text: String(modelData.icon || "")
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              color: isDestructive
                ? Commons.Color.urgent
                : (isCurrent ? root.selectedText : Util.alpha(root.foreground, 0.7))
              anchors.verticalCenter: parent.verticalCenter
            }

            PlainText {
              text: String(modelData.label || "")
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              color: isDestructive
                ? Commons.Color.urgent
                : (isCurrent ? root.selectedText : root.foreground)
              elide: Text.ElideRight
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          Rectangle {
            id: shortcutBadge
            visible: String(modelData.shortcut || "").length > 0
            anchors.right: parent.right
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            width: shortcutText.implicitWidth + Style.space(12)
            height: Style.space(20)
            radius: Style.space(4)
            color: Util.alpha(root.foreground, isCurrent ? 0.12 : 0.07)

            PlainText {
              id: shortcutText
              anchors.centerIn: parent
              text: String(modelData.shortcut || "")
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: isCurrent ? root.selectedText : Util.alpha(root.foreground, 0.65)
            }
          }
        }
      }
    }
  }
}
