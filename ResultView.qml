import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PromptModel.js" as PromptModel
import "Markdown.js" as Markdown

// Raycast-style AI Command streaming result view.
Item {
  id: root

  required property var service
  required property var strings
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  property string fontFamily: Style.font.menuFamily
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(7))

  property bool originalExpanded: false
  property bool userScrolledUp: false

  signal backRequested()
  signal closeRequested()

  readonly property bool isRunning: !!(service && service.running)
  readonly property string resultText: service ? service.streamingText : ""
  readonly property string errorText: service ? service.runError : ""
  readonly property bool isCancelled: !!(service && service.runCancelled)
  readonly property bool hasResult: resultText.length > 0
  readonly property string originalText: service ? service.activeOriginalText : ""
  readonly property bool hasOriginal: originalText.length > 0

  readonly property bool isMultilineTerminal: !!(service && service.activeWindowIsTerminal && resultText.indexOf("\n") !== -1)
  readonly property bool isClipboardFallback: !!(service && service.activeSourceUsed !== "primary")
  readonly property bool safeToPaste: hasResult && !isClipboardFallback && !isMultilineTerminal

  readonly property string formattedElapsed: {
    var ms = service ? service.elapsedMs : 0
    return Commons.I18n.formatNumber(ms / 1000, 1) + "s"
  }

  function prepare() {
    originalExpanded = false
    userScrolledUp = false
    actionPopover.close()
    refineField.text = ""
    resultFlick.contentY = 0
    focusActiveControl()
  }

  function focusActiveControl() {
    Qt.callLater(function() {
      if (!root.visible) return
      if (!root.isRunning && root.hasResult) refineField.forceActiveFocus()
      else resultKeys.forceActiveFocus()
    })
  }

  function cleanOutputForCopy(text) {
    var out = String(text || "")
    if (isMultilineTerminal) out = out.replace(/\n+$/, "")
    return out
  }

  function executePaste() {
    if (!hasResult || !service) return
    var out = cleanOutputForCopy(resultText)
    closeRequested()
    service.pasteResult(out, false, strings.t("app.title"), strings.t("result.copiedNotice"))
  }

  function executeCopy() {
    if (!hasResult || !service) return
    var out = cleanOutputForCopy(resultText)
    closeRequested()
    service.pasteResult(out, true, "", "")
  }

  function executeCopyPlain() {
    if (!hasResult || !service) return
    var plain = Markdown.toPlainText(resultText)
    var out = cleanOutputForCopy(plain || resultText)
    closeRequested()
    service.pasteResult(out, true, "", "")
  }

  function executePrimary() {
    if (safeToPaste) executePaste()
    else executeCopy()
  }

  function buildActions() {
    var list = []
    if (isRunning) {
      list.push({ id: "stop", icon: "󰓛", label: strings.t("result.stop"), shortcut: "Esc", destructive: true })
    } else {
      if (hasResult) {
        if (safeToPaste) {
          list.push({ id: "paste", icon: "󰆒", label: strings.t("result.paste"), shortcut: "↵" })
        }
        list.push({ id: "copy", icon: "󰆏", label: strings.t("result.actionCopyMarkdown"), shortcut: safeToPaste ? "^C" : "↵" })
        list.push({ id: "copy-plain", icon: "󰦨", label: strings.t("result.copyPlain"), shortcut: "^⇧C" })
      }
      list.push({ id: "retry", icon: "󰑐", label: strings.t("result.retry"), shortcut: "^R" })
    }
    if (hasOriginal) {
      list.push({
        id: "toggle-original",
        icon: "󰈈",
        label: originalExpanded ? strings.t("result.actionHideOriginal") : strings.t("result.actionShowOriginal"),
        shortcut: "^O"
      })
    }
    list.push({ id: "back", icon: "←", label: strings.t("input.back"), shortcut: "Esc" })
    return list
  }

  function openActions() {
    actionPopover.open(buildActions())
  }

  function executeAction(actionId) {
    if (actionId === "stop") {
      if (service) service.cancelRun()
    } else if (actionId === "paste") {
      executePaste()
      return
    } else if (actionId === "copy") {
      executeCopy()
      return
    } else if (actionId === "copy-plain") {
      executeCopyPlain()
      return
    } else if (actionId === "retry") {
      if (service) service.regenerate()
    } else if (actionId === "toggle-original") {
      originalExpanded = !originalExpanded
    } else if (actionId === "back") {
      if (isRunning && service) service.cancelRun()
      backRequested()
      return
    }
    focusActiveControl()
  }

  function handleSharedKey(event, inRefineField) {
    if (actionPopover.opened) {
      if (actionPopover.handleKey(event)) {
        event.accepted = true
        return true
      }
      return true
    }

    var ctrl = !!(event.modifiers & Qt.ControlModifier)
    var shift = !!(event.modifiers & Qt.ShiftModifier)

    if (event.key === Qt.Key_Escape) {
      root.handleEscape()
      event.accepted = true
      return true
    }
    if (ctrl && event.key === Qt.Key_K) {
      root.openActions()
      event.accepted = true
      return true
    }
    if (ctrl && shift && event.key === Qt.Key_C && root.hasResult) {
      root.executeCopyPlain()
      event.accepted = true
      return true
    }
    if (ctrl && event.key === Qt.Key_C && root.hasResult && (!inRefineField || refineField.selectedText.length === 0)) {
      root.executeCopy()
      event.accepted = true
      return true
    }
    if (ctrl && event.key === Qt.Key_R && !root.isRunning) {
      if (root.service) root.service.regenerate()
      event.accepted = true
      return true
    }
    if (ctrl && event.key === Qt.Key_O && root.hasOriginal) {
      root.originalExpanded = !root.originalExpanded
      event.accepted = true
      return true
    }
    if (event.key === Qt.Key_PageUp) {
      root.scrollCanvas(-resultFlick.height * 0.85)
      event.accepted = true
      return true
    }
    if (event.key === Qt.Key_PageDown) {
      root.scrollCanvas(resultFlick.height * 0.85)
      event.accepted = true
      return true
    }
    if (!inRefineField || refineField.text.length === 0) {
      if (event.key === Qt.Key_Up) {
        root.scrollCanvas(-Style.font.subtitle * 3)
        event.accepted = true
        return true
      }
      if (event.key === Qt.Key_Down) {
        root.scrollCanvas(Style.font.subtitle * 3)
        event.accepted = true
        return true
      }
    }
    return false
  }

  function submitRefineOrPrimary() {
    if (isRunning) return
    var txt = refineField.text.trim()
    if (txt.length > 0) {
      refineField.text = ""
      userScrolledUp = false
      resultFlick.contentY = 0
      service.refinePrompt(txt)
      focusActiveControl()
    } else if (hasResult) {
      executePrimary()
    }
  }

  function scrollCanvas(deltaY) {
    var maxY = Math.max(0, resultFlick.contentHeight - resultFlick.height)
    var nextY = Math.max(0, Math.min(maxY, resultFlick.contentY + deltaY))
    resultFlick.contentY = nextY
    userScrolledUp = (maxY - nextY) > Style.space(24)
  }

  // Esc ladder: close actions -> cancel stream -> clear refine -> back to picker
  function handleEscape() {
    if (actionPopover.opened) {
      actionPopover.close()
      focusActiveControl()
      return true
    }
    if (isRunning) {
      if (service) service.cancelRun()
      focusActiveControl()
      return true
    }
    if (refineField.text.length > 0) {
      refineField.text = ""
      return true
    }
    backRequested()
    return true
  }

  onIsRunningChanged: {
    if (!isRunning && visible) focusActiveControl()
  }

  onResultTextChanged: {
    if (isRunning && !userScrolledUp) {
      Qt.callLater(function() {
        var maxY = Math.max(0, resultFlick.contentHeight - resultFlick.height)
        if (maxY > 0) resultFlick.contentY = maxY
      })
    }
  }

  Item {
    id: resultKeys
    anchors.fill: parent
    focus: true

    Keys.onPressed: function(event) {
      if (root.handleSharedKey(event, false)) return
      var shift = !!(event.modifiers & Qt.ShiftModifier)
      if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !root.isRunning && root.hasResult) {
        if (shift) root.executeCopy()
        else root.executePrimary()
        event.accepted = true
      }
    }
  }

  Column {
    anchors.fill: parent
    spacing: 0

    // 1. Top Header Bar (50px)
    Item {
      id: topBar
      width: parent.width
      height: Style.space(50)

      Row {
        anchors.left: parent.left
        anchors.leftMargin: Style.space(12)
        anchors.right: statusRight.left
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(8)

        Rectangle {
          width: Style.space(28)
          height: Style.space(28)
          radius: Style.space(6)
          color: backMouse.containsMouse ? Util.alpha(root.foreground, 0.10) : "transparent"
          anchors.verticalCenter: parent.verticalCenter

          PlainText {
            anchors.centerIn: parent
            text: "←"
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
            color: root.foreground
          }

          MouseArea {
            id: backMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (root.isRunning && root.service) root.service.cancelRun()
              root.backRequested()
            }
          }
        }

        Rectangle {
          width: Style.space(24)
          height: Style.space(24)
          radius: Style.space(6)
          color: Util.alpha(root.selectedText, 0.14)
          anchors.verticalCenter: parent.verticalCenter

          PlainText {
            anchors.centerIn: parent
            text: (root.service && root.service.activePrompt) ? (root.service.activePrompt.icon || "󰭹") : "󰭹"
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            color: root.selectedText
          }
        }

        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: (root.service && root.service.activePrompt) ? root.service.activePrompt.name : ""
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
          font.bold: true
          elide: Text.ElideRight
        }
      }

      Row {
        id: statusRight
        anchors.right: parent.right
        anchors.rightMargin: Style.space(14)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(8)

        readonly property string agentId: root.service ? root.service.activeAgent : ""
        readonly property string modelName: {
          if (!root.service || !root.service.activeModel) return ""
          return PromptModel.modelDisplayName(root.service.activeModel, root.service.modelsFor(agentId))
        }

        // Status pill (pulse dot + agent/model + elapsed)
        Row {
          spacing: Style.space(6)
          anchors.verticalCenter: parent.verticalCenter

          Rectangle {
            visible: root.isRunning
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(6)
            height: Style.space(6)
            radius: Math.round(width / 2)
            color: root.selectedText
            opacity: 1.0

            SequentialAnimation on opacity {
              running: root.isRunning && !Style.reduceMotion
              loops: Animation.Infinite
              NumberAnimation { from: 1.0; to: 0.3; duration: Style.duration(600); easing.type: Easing.OutCubic }
              NumberAnimation { from: 0.3; to: 1.0; duration: Style.duration(600); easing.type: Easing.OutCubic }
            }
          }

          AgentMark {
            anchors.verticalCenter: parent.verticalCenter
            logoId: PromptModel.agentLogoId(statusRight.agentId, root.service ? root.service.installedAgents : [])
            markSize: Style.space(12)
            inkColor: root.foreground
          }

          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: {
              var aName = PromptModel.agentDisplayName(statusRight.agentId, root.service ? root.service.installedAgents : [])
              var base = statusRight.modelName ? (aName + " · " + statusRight.modelName) : aName
              return base + " · " + root.formattedElapsed
            }
            color: Util.alpha(root.foreground, 0.65)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }

        // Original text toggle pill [Original ^O]
        Rectangle {
          visible: root.hasOriginal
          height: Style.space(24)
          width: origPillRow.implicitWidth + Style.space(14)
          radius: Style.space(6)
          color: (root.originalExpanded || origPillMouse.containsMouse)
            ? Util.alpha(root.selectedText, 0.16)
            : Util.alpha(root.foreground, 0.07)
          border.width: 1
          border.color: root.originalExpanded
            ? Util.alpha(root.selectedText, 0.45)
            : Util.alpha(root.foreground, 0.10)
          anchors.verticalCenter: parent.verticalCenter

          Row {
            id: origPillRow
            anchors.centerIn: parent
            spacing: Style.space(5)

            PlainText {
              text: root.strings.t("result.original")
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: root.originalExpanded ? root.selectedText : Util.alpha(root.foreground, 0.78)
            }
            PlainText {
              text: "^O"
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: root.originalExpanded ? Util.alpha(root.selectedText, 0.8) : Util.alpha(root.foreground, 0.5)
            }
          }

          MouseArea {
            id: origPillMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.originalExpanded = !root.originalExpanded
          }
        }
      }
    }

    Rectangle {
      width: parent.width
      height: 1
      color: Util.alpha(root.foreground, 0.10)
    }

    // Optional collapsible original source drawer (^O)
    Rectangle {
      id: originalDrawer
      visible: root.hasOriginal && root.originalExpanded
      width: parent.width
      height: visible ? Math.min(Style.space(104), origText.implicitHeight + Style.space(22)) : 0
      color: Util.alpha(root.foreground, 0.035)
      clip: true

      Flickable {
        anchors.fill: parent
        anchors.leftMargin: Style.space(16)
        anchors.rightMargin: Style.space(16)
        anchors.topMargin: Style.space(10)
        anchors.bottomMargin: Style.space(10)
        contentWidth: width
        contentHeight: origText.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        PlainText {
          id: origText
          width: parent.width
          text: root.originalText
          color: Util.alpha(root.foreground, 0.72)
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.Wrap
          lineHeight: 1.35
        }
      }
    }

    Rectangle {
      visible: originalDrawer.visible
      width: parent.width
      height: 1
      color: Util.alpha(root.foreground, 0.08)
    }

    // 2. Clean Centered Markdown Answer Canvas
    Item {
      id: canvasHost
      width: parent.width
      height: parent.height
        - topBar.height
        - 2
        - footerBar.height
        - refineStrip.height
        - (originalDrawer.visible ? (originalDrawer.height + 1) : 0)
      clip: true

      Flickable {
        id: resultFlick
        anchors.fill: parent
        anchors.leftMargin: Style.space(20)
        anchors.rightMargin: Style.space(20)
        anchors.topMargin: Style.space(16)
        anchors.bottomMargin: Style.space(12)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: canvasContent.implicitHeight

        WheelHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          target: null
          onWheel: function(event) {
            Util.wheelScroll(resultFlick, event, Style.font.subtitle * 4)
            var maxY = Math.max(0, resultFlick.contentHeight - resultFlick.height)
            root.userScrolledUp = (maxY - resultFlick.contentY) > Style.space(24)
          }
        }

        Column {
          id: canvasContent
          width: Math.min(resultFlick.width, Style.space(660))
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.spacing.md

          PlainText {
            visible: root.isRunning && !root.hasResult
            width: parent.width
            text: root.strings.t("result.generating")
            color: Util.alpha(root.foreground, 0.55)
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
          }

          MarkdownView {
            visible: root.hasResult
            width: parent.width
            sourceText: root.resultText
            foreground: root.foreground
            border: root.border
            accent: root.selectedText
            fontFamily: root.fontFamily
            innerRadius: root.innerRadius
          }

          PlainText {
            visible: !root.isRunning && root.isCancelled && !root.errorText
            width: parent.width
            text: root.strings.t("result.cancelled")
            color: Util.alpha(root.foreground, 0.55)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Column {
            visible: !root.isRunning && root.errorText.length > 0
            width: parent.width
            spacing: Style.spacing.xs

            Row {
              spacing: Style.spacing.md

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: "󰀪"
                color: Commons.Color.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
              }

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: root.strings.t("result.errorTitle")
                color: Commons.Color.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
              }
            }

            PlainText {
              width: parent.width
              text: root.errorText
              color: Util.alpha(root.foreground, 0.72)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
              lineHeight: 1.4
            }
          }
        }
      }
    }

    // Slim Follow-Up Refinement Strip
    Item {
      id: refineStrip
      width: parent.width
      height: (root.hasResult || root.isRunning) ? (refineCol.implicitHeight + Style.space(16)) : 0
      visible: root.hasResult || root.isRunning

      Column {
        id: refineCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Style.space(16)
        anchors.rightMargin: Style.space(16)
        spacing: Style.space(6)

        PlainText {
          visible: !root.isRunning && root.hasResult && !root.safeToPaste
          width: parent.width
          text: root.isMultilineTerminal
            ? root.strings.t("result.terminalMultilineNote")
            : root.strings.t("result.clipboardFallbackNote")
          color: Util.alpha(root.foreground, 0.55)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }

        TextField {
          id: refineField
          enabled: !root.isRunning && root.hasResult
          width: parent.width
          foreground: root.foreground
          accent: root.selectedText
          font.family: root.fontFamily
          placeholderText: root.isRunning
            ? root.strings.t("result.refinePlaceholderStreaming")
            : root.strings.t("result.refinePlaceholder").arg(
                root.safeToPaste ? root.strings.t("result.paste").toLowerCase() : root.strings.t("result.copy").toLowerCase()
              )
          Keys.onPressed: function(event) {
            if (root.handleSharedKey(event, true)) return
            var shift = !!(event.modifiers & Qt.ShiftModifier)
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              if (shift) root.executeCopy()
              else root.submitRefineOrPrimary()
              event.accepted = true
            }
          }
        }
      }
    }

    Rectangle {
      width: parent.width
      height: 1
      color: Util.alpha(root.foreground, 0.10)
    }

    // 3. Raycast Bottom Action Bar (40px)
    Item {
      id: footerBar
      width: parent.width
      height: Style.space(40)

      // Left: Stop (while running) or Regenerate ^R (when idle)
      Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        height: Style.space(26)
        width: leftActionRow.implicitWidth + Style.space(12)
        radius: Style.space(5)
        color: leftActionMouse.containsMouse
          ? (root.isRunning ? Util.alpha(Commons.Color.urgent, 0.14) : Util.alpha(root.foreground, 0.08))
          : "transparent"

        Row {
          id: leftActionRow
          anchors.centerIn: parent
          spacing: Style.space(6)

          PlainText {
            text: root.isRunning ? root.strings.t("result.stop") : root.strings.t("result.retry")
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            color: root.isRunning ? Commons.Color.urgent : Util.alpha(root.foreground, 0.68)
            anchors.verticalCenter: parent.verticalCenter
          }

          Rectangle {
            width: leftKeyLabel.implicitWidth + Style.space(10)
            height: Style.space(18)
            radius: Style.space(4)
            color: Util.alpha(root.foreground, 0.08)
            anchors.verticalCenter: parent.verticalCenter

            PlainText {
              id: leftKeyLabel
              anchors.centerIn: parent
              text: root.isRunning ? "Esc" : "^R"
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: root.isRunning ? Commons.Color.urgent : Util.alpha(root.foreground, 0.60)
            }
          }
        }

        MouseArea {
          id: leftActionMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            if (root.isRunning) {
              if (root.service) root.service.cancelRun()
            } else if (root.service) {
              root.service.regenerate()
            }
          }
        }
      }

      // Right: Paste/Copy ↵ | Copy ⇧↵ | Actions ^K
      Row {
        anchors.right: parent.right
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(6)

        Rectangle {
          visible: !root.isRunning && root.hasResult
          height: Style.space(26)
          width: primaryRow.implicitWidth + Style.space(14)
          radius: Style.space(5)
          color: primaryMouse.containsMouse ? root.selectedBackground : "transparent"

          Row {
            id: primaryRow
            anchors.centerIn: parent
            spacing: Style.space(6)

            PlainText {
              text: root.safeToPaste ? root.strings.t("result.paste") : root.strings.t("result.copy")
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
              color: primaryMouse.containsMouse ? root.selectedText : root.foreground
              anchors.verticalCenter: parent.verticalCenter
            }

            Rectangle {
              width: Style.space(20)
              height: Style.space(18)
              radius: Style.space(4)
              color: Util.alpha(root.foreground, 0.10)
              anchors.verticalCenter: parent.verticalCenter

              PlainText {
                anchors.centerIn: parent
                text: "↵"
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                color: primaryMouse.containsMouse ? root.selectedText : Util.alpha(root.foreground, 0.72)
              }
            }
          }

          MouseArea {
            id: primaryMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.executePrimary()
          }
        }

        Rectangle {
          visible: !root.isRunning && root.hasResult && root.safeToPaste
          width: 1
          height: Style.space(14)
          color: Util.alpha(root.foreground, 0.14)
          anchors.verticalCenter: parent.verticalCenter
        }

        Rectangle {
          visible: !root.isRunning && root.hasResult && root.safeToPaste
          height: Style.space(26)
          width: copyRow.implicitWidth + Style.space(12)
          radius: Style.space(5)
          color: copyMouse.containsMouse ? Util.alpha(root.foreground, 0.08) : "transparent"

          Row {
            id: copyRow
            anchors.centerIn: parent
            spacing: Style.space(5)

            PlainText {
              text: root.strings.t("result.copy")
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              color: Util.alpha(root.foreground, 0.72)
              anchors.verticalCenter: parent.verticalCenter
            }

            Rectangle {
              width: copyKey.implicitWidth + Style.space(12)
              height: Style.space(18)
              radius: Style.space(4)
              color: Util.alpha(root.foreground, 0.08)
              anchors.verticalCenter: parent.verticalCenter

              PlainText {
                id: copyKey
                anchors.centerIn: parent
                text: "⇧↵"
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                color: Util.alpha(root.foreground, 0.62)
              }
            }
          }

          MouseArea {
            id: copyMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.executeCopy()
          }
        }

        Rectangle {
          visible: !root.isRunning && root.hasResult
          width: 1
          height: Style.space(14)
          color: Util.alpha(root.foreground, 0.14)
          anchors.verticalCenter: parent.verticalCenter
        }

        Rectangle {
          height: Style.space(26)
          width: actionsRow.implicitWidth + Style.space(12)
          radius: Style.space(5)
          color: (actionPopover.opened || actionsMouse.containsMouse)
            ? Util.alpha(root.foreground, 0.11)
            : "transparent"

          Row {
            id: actionsRow
            anchors.centerIn: parent
            spacing: Style.space(5)

            PlainText {
              text: root.strings.t("common.actions")
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              color: actionPopover.opened ? root.selectedText : Util.alpha(root.foreground, 0.78)
              anchors.verticalCenter: parent.verticalCenter
            }

            Rectangle {
              width: actionsKey.implicitWidth + Style.space(12)
              height: Style.space(18)
              radius: Style.space(4)
              color: Util.alpha(root.foreground, 0.08)
              anchors.verticalCenter: parent.verticalCenter

              PlainText {
                id: actionsKey
                anchors.centerIn: parent
                text: "^K"
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                color: actionPopover.opened ? root.selectedText : Util.alpha(root.foreground, 0.65)
              }
            }
          }

          MouseArea {
            id: actionsMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (actionPopover.opened) actionPopover.close()
              else root.openActions()
            }
          }
        }
      }
    }
  }

  ActionPopover {
    id: actionPopover
    anchors.fill: parent
    z: 20
    background: root.background
    foreground: root.foreground
    border: root.border
    selectedBackground: root.selectedBackground
    selectedText: root.selectedText
    fontFamily: root.fontFamily
    onTriggered: function(actionId) { root.executeAction(actionId) }
    onDismissed: {
      actionPopover.close()
      root.focusActiveControl()
    }
  }
}
