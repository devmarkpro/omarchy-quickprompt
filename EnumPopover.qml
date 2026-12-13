import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Raycast-style floating searchable enum popover anchored to an inline row pill.
Item {
  id: root

  property bool opened: false
  property string promptId: ""
  property int enumIndex: 0
  property string enumKey: ""
  property string enumLabel: ""
  property var options: []
  property string currentValue: ""
  property string filterText: ""
  property var filteredOptions: []
  property int selectedIndex: 0

  property bool hasAnchor: false
  property real anchorX: 0
  property real anchorY: 0
  property real anchorHeight: 0

  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  property string fontFamily: Style.font.menuFamily
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(8))
  property int topBound: Style.space(54)
  property int bottomBound: Style.space(46)

  signal picked(string promptId, int enumIndex, string enumKey, string value)
  signal dismissed()

  visible: opened || opacity > 0
  opacity: opened ? 1 : 0

  Behavior on opacity {
    NumberAnimation { duration: Style.duration(100); easing.type: Easing.OutCubic }
  }

  function recomputeFiltered(keepCurrentValue) {
    var q = String(filterText || "").trim().toLowerCase()
    var list = Array.isArray(options) ? options : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var opt = String(list[i])
      if (!q || opt.toLowerCase().indexOf(q) !== -1) out.push(opt)
    }
    filteredOptions = out
    var nextIdx = 0
    if (keepCurrentValue && currentValue) {
      for (var j = 0; j < out.length; j++) {
        if (out[j] === currentValue) {
          nextIdx = j
          break
        }
      }
    }
    selectedIndex = out.length > 0 ? Math.max(0, Math.min(nextIdx, out.length - 1)) : 0
    Qt.callLater(function() {
      if (out.length > 0) optionList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
    })
  }

  function open(pId, eIdx, eKey, eLabel, optList, curVal, anchorItem) {
    promptId = String(pId || "")
    enumIndex = Number(eIdx) || 0
    enumKey = String(eKey || "")
    enumLabel = String(eLabel || "")
    options = Array.isArray(optList) ? optList.slice() : []
    currentValue = String(curVal || "")
    filterText = ""
    if (enumFilterInput.text !== "") enumFilterInput.text = ""
    pointerGate.reset()

    if (anchorItem) {
      var pt = anchorItem.mapToItem(root, 0, 0)
      anchorX = pt.x
      anchorY = pt.y
      anchorHeight = anchorItem.height
      hasAnchor = true
    } else {
      hasAnchor = false
    }

    recomputeFiltered(true)
    opened = true
    Qt.callLater(function() {
      if (root.opened) enumFilterInput.forceActiveFocus()
    })
  }

  function close() {
    opened = false
    filterText = ""
    if (enumFilterInput.text !== "") enumFilterInput.text = ""
  }

  function commitSelection(idx) {
    if (idx < 0 || idx >= filteredOptions.length) return
    var val = String(filteredOptions[idx])
    var pId = promptId
    var eIdx = enumIndex
    var eKey = enumKey
    close()
    picked(pId, eIdx, eKey, val)
  }

  PointerMoveGate {
    id: pointerGate
    referenceItem: optionList
  }

  Item {
    id: enumKeys
    Keys.onPressed: function(event) {
      if (!root.opened) return
      var ctrl = !!(event.modifiers & Qt.ControlModifier)
      if (event.key === Qt.Key_Escape) {
        root.close()
        root.dismissed()
        event.accepted = true
        return
      }
      if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab || (ctrl && event.key === Qt.Key_J)) {
        if (root.filteredOptions.length > 0) {
          pointerGate.reset()
          root.selectedIndex = (root.selectedIndex + 1) % root.filteredOptions.length
          optionList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
        }
        event.accepted = true
        return
      }
      if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab || (ctrl && event.key === Qt.Key_P)) {
        if (root.filteredOptions.length > 0) {
          pointerGate.reset()
          root.selectedIndex = (root.selectedIndex - 1 + root.filteredOptions.length) % root.filteredOptions.length
          optionList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
        }
        event.accepted = true
        return
      }
      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
        root.commitSelection(root.selectedIndex)
        event.accepted = true
        return
      }
    }
  }

  MouseArea {
    anchors.fill: parent
    enabled: root.opened
    onClicked: {
      root.close()
      root.dismissed()
    }
  }

  Rectangle {
    id: popup
    readonly property int rowH: Style.space(30)
    readonly property int rowGap: Style.space(2)
    readonly property int searchH: Style.space(34)
    readonly property int listContentH: root.filteredOptions.length > 0
      ? (root.filteredOptions.length * rowH + Math.max(0, root.filteredOptions.length - 1) * rowGap)
      : Style.space(34)
    readonly property int maxH: Math.max(Style.space(120), Math.min(Style.space(260), root.height - root.topBound - root.bottomBound - Style.space(8)))

    width: Style.space(236)
    height: Math.min(maxH, searchH + 1 + listContentH + Style.space(12))

    x: {
      var margin = Style.space(12)
      if (!root.hasAnchor) return Math.max(margin, root.width - width - margin)
      return Math.max(margin, Math.min(root.anchorX, root.width - width - margin))
    }
    y: {
      var gap = Style.space(4)
      var minY = root.topBound
      var maxY = Math.max(minY, root.height - root.bottomBound - height)
      if (!root.hasAnchor) return maxY
      var belowY = root.anchorY + root.anchorHeight + gap
      if (belowY + height <= root.height - root.bottomBound) return belowY
      var aboveY = root.anchorY - height - gap
      if (aboveY >= minY) return aboveY
      return Math.max(minY, Math.min(belowY, maxY))
    }

    radius: root.innerRadius
    color: root.background
    border.width: 1
    border.color: Util.alpha(root.border, 0.55)

    MouseArea { anchors.fill: parent; onClicked: {} }

    Column {
      anchors.fill: parent
      spacing: 0

      // Embedded search header
      Item {
        width: parent.width
        height: popup.searchH

        PlainText {
          id: filterGlyph
          anchors.left: parent.left
          anchors.leftMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          text: "󰍉"
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          color: Util.alpha(root.foreground, 0.5)
        }

        Item {
          anchors.left: filterGlyph.right
          anchors.leftMargin: Style.space(7)
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.top: parent.top
          anchors.bottom: parent.bottom

          PlainText {
            visible: enumFilterInput.text.length === 0
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: root.enumLabel ? ("Filter " + root.enumLabel.toLowerCase() + "...") : "Filter..."
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            color: Util.alpha(root.foreground, 0.45)
            elide: Text.ElideRight
          }

          FilterInput {
            id: enumFilterInput
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            keyHandler: enumKeys
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            onTextEdited: {
              root.filterText = text
              root.recomputeFiltered(false)
            }
          }
        }
      }

      Rectangle {
        width: parent.width
        height: 1
        color: Util.alpha(root.foreground, 0.10)
      }

      Item {
        width: parent.width
        height: popup.height - popup.searchH - 1

        PlainText {
          visible: root.filteredOptions.length === 0
          anchors.centerIn: parent
          text: Commons.I18n.t("common.noMatches")
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          color: Util.alpha(root.foreground, 0.5)
        }

        ListView {
          id: optionList
          anchors.fill: parent
          anchors.margins: Style.space(6)
          spacing: popup.rowGap
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          model: root.filteredOptions
          visible: root.filteredOptions.length > 0

          WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            target: null
            onWheel: function(event) { Util.wheelScroll(optionList, event, popup.rowH * 3) }
          }

          delegate: Rectangle {
            id: optRow
            required property int index
            required property var modelData

            readonly property bool isCurrent: index === root.selectedIndex
            readonly property bool isSaved: String(modelData) === root.currentValue

            width: optionList.width
            height: popup.rowH
            radius: Math.max(Style.space(4), root.innerRadius - Style.space(2))
            color: isCurrent
              ? root.selectedBackground
              : (optMouse.containsMouse ? Util.alpha(root.foreground, 0.05) : "transparent")

            MouseArea {
              id: optMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onPositionChanged: function(mouse) {
                if (!pointerGate.moved(optRow, mouse)) return
                root.selectedIndex = optRow.index
              }
              onClicked: root.commitSelection(optRow.index)
            }

            PlainText {
              anchors.left: parent.left
              anchors.leftMargin: Style.space(10)
              anchors.right: checkMark.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              text: String(optRow.modelData)
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: optRow.isCurrent
              color: optRow.isCurrent ? root.selectedText : root.foreground
              elide: Text.ElideRight
            }

            PlainText {
              id: checkMark
              anchors.right: parent.right
              anchors.rightMargin: Style.space(10)
              anchors.verticalCenter: parent.verticalCenter
              text: optRow.isSaved ? "✓" : ""
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              color: optRow.isCurrent ? root.selectedText : Util.alpha(root.foreground, 0.6)
            }
          }
        }
      }
    }
  }
}
