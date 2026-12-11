import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PromptModel.js" as PromptModel
import "Markdown.js" as Markdown

Item {
  id: root

  required property var service
  required property var strings
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property color selectedText: Commons.Color.menu.selectedText
  property string fontFamily: Style.font.menuFamily
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(6))
  property int headerHeight: Math.max(Style.space(34), Style.font.title + Style.spacing.controlPaddingY * 2)
  property int contentSpacing: Style.spacing.md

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

  function focusableControls() {
    var list = []
    if (refineField.visible && refineField.enabled) list.push(refineField)
    if (stopBtn.visible && stopBtn.enabled) list.push(stopBtn)
    if (retryBtn.visible && retryBtn.enabled) list.push(retryBtn)
    if (copyPlainBtn.visible && copyPlainBtn.enabled) list.push(copyPlainBtn)
    if (copyMdBtn.visible && copyMdBtn.enabled) list.push(copyMdBtn)
    if (primaryBtn.visible && primaryBtn.enabled) list.push(primaryBtn)
    if (origToggleBtn.visible && origToggleBtn.enabled) list.push(origToggleBtn)
    return list
  }

  function focusableActionButtons() {
    var list = []
    if (stopBtn.visible && stopBtn.enabled) list.push(stopBtn)
    if (retryBtn.visible && retryBtn.enabled) list.push(retryBtn)
    if (copyPlainBtn.visible && copyPlainBtn.enabled) list.push(copyPlainBtn)
    if (copyMdBtn.visible && copyMdBtn.enabled) list.push(copyMdBtn)
    if (primaryBtn.visible && primaryBtn.enabled) list.push(primaryBtn)
    return list
  }

  function cycleFocus(delta) {
    var list = focusableControls()
    if (list.length === 0) return false
    var current = -1
    for (var i = 0; i < list.length; i++) {
      if (list[i].activeFocus) {
        current = i
        break
      }
    }
    var nextIdx = current === -1
      ? (delta > 0 ? 0 : list.length - 1)
      : (current + delta + list.length) % list.length
    list[nextIdx].forceActiveFocus()
    return true
  }

  function cycleActionButton(delta) {
    var list = focusableActionButtons()
    if (list.length === 0) return false
    var current = -1
    for (var i = 0; i < list.length; i++) {
      if (list[i].activeFocus) {
        current = i
        break
      }
    }
    if (current === -1) return false
    var nextIdx = (current + delta + list.length) % list.length
    list[nextIdx].forceActiveFocus()
    return true
  }

  function handleSharedKey(event, inRefineField) {
    var ctrl = !!(event.modifiers & Qt.ControlModifier)
    var shift = !!(event.modifiers & Qt.ShiftModifier)

    if (event.key === Qt.Key_Escape) {
      root.handleEscape()
      event.accepted = true
      return true
    }
    if (event.key === Qt.Key_Tab) {
      root.cycleFocus(1)
      event.accepted = true
      return true
    }
    if (event.key === Qt.Key_Backtab) {
      root.cycleFocus(-1)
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
    if (!inRefineField) {
      if (event.key === Qt.Key_Left && root.cycleActionButton(-1)) {
        event.accepted = true
        return true
      }
      if (event.key === Qt.Key_Right && root.cycleActionButton(1)) {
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

  // Explicit Esc ladder: cancel stream (stay) -> clear refine field -> back to picker
  function handleEscape() {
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
    spacing: root.contentSpacing

    // Top header: muted "Prompts /" + prompt title + agent mark & status dot
    Item {
      width: parent.width
      height: root.headerHeight

      Row {
        anchors.left: parent.left
        anchors.right: statusMeta.left
        anchors.rightMargin: Style.spacing.lg
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.spacing.md

        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: root.strings.t("app.prompts") + " /"
          color: Util.alpha(root.foreground, 0.55)
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (root.isRunning && root.service) root.service.cancelRun()
              root.backRequested()
            }
          }
        }

        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: (root.service && root.service.activePrompt) ? root.service.activePrompt.name : ""
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
          elide: Text.ElideRight
        }
      }

      Row {
        id: statusMeta
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.spacing.md

        readonly property string agentId: root.service ? root.service.activeAgent : ""
        readonly property string modelName: {
          if (!root.service || !root.service.activeModel) return ""
          return PromptModel.modelDisplayName(root.service.activeModel, root.service.modelsFor(agentId))
        }

        // Static accent dot when animations are disabled; gentle pulse when streaming.
        Rectangle {
          id: statusDot
          visible: root.isRunning
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(6)
          height: Style.space(6)
          radius: width / 2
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
          logoId: PromptModel.agentLogoId(parent.agentId, root.service ? root.service.installedAgents : [])
          markSize: Style.space(13)
          inkColor: root.foreground
        }

        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: {
            var aName = PromptModel.agentDisplayName(parent.agentId, root.service ? root.service.installedAgents : [])
            var base = parent.modelName ? (aName + " · " + parent.modelName) : aName
            return base + " · " + root.formattedElapsed
          }
          color: Util.alpha(root.foreground, 0.72)
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
      }
    }

    Rectangle {
      width: parent.width
      height: Style.normalBorderWidth
      color: Util.alpha(root.border, 0.28)
    }

    // Main stage: optional original strip + 640px-measure canvas + refine bar + actions
    Item {
      width: parent.width
      height: parent.height - root.headerHeight - root.contentSpacing * 2 - Style.normalBorderWidth

      // Collapsible original source strip (Ctrl+O)
      Column {
        id: originalBlock
        visible: root.hasOriginal
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.spacing.sm

        Button {
          id: origToggleBtn
          visible: root.hasOriginal
          focusable: true
          horizontalPadding: Style.spacing.sm
          verticalPadding: Style.spacing.xxs
          text: (root.originalExpanded ? "▾ " : "▸ ")
            + root.strings.t("result.original") + " · "
            + root.strings.tn("context.chars", root.originalText.length)
              .arg(Commons.I18n.formatNumber(root.originalText.length))
          foreground: Util.alpha(root.foreground, 0.72)
          accent: root.selectedText
          fontFamily: root.fontFamily
          fontSize: Style.font.caption
          onClicked: root.originalExpanded = !root.originalExpanded
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) { root.handleSharedKey(event, false) }
        }

        Rectangle {
          visible: root.originalExpanded
          width: Math.min(parent.width, Style.space(640))
          height: Math.min(Style.space(104), origText.implicitHeight + Style.space(18))
          radius: root.innerRadius
          color: Util.alpha(root.foreground, 0.06)
          clip: true

          Flickable {
            anchors.fill: parent
            anchors.margins: Style.space(9)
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
      }

      // Result prose canvas (capped at 640px measure, no forced horizontalAlignment for RTL)
      Flickable {
        id: resultFlick
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: originalBlock.visible ? originalBlock.bottom : parent.top
        anchors.topMargin: originalBlock.visible ? Style.spacing.lg : Style.spacing.sm
        anchors.bottom: bottomControls.top
        anchors.bottomMargin: Style.spacing.lg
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
          width: Math.min(resultFlick.width, Style.space(640))
          spacing: Style.spacing.md

          // Waiting placeholder before first token
          PlainText {
            visible: root.isRunning && !root.hasResult
            width: parent.width
            text: root.strings.t("result.generating")
            color: Util.alpha(root.foreground, 0.55)
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
          }

          // Streaming / final Markdown output (safe escaped StyledText + code/quote/list blocks)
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

          // Cancelled note
          PlainText {
            visible: !root.isRunning && root.isCancelled && !root.errorText
            width: parent.width
            text: root.strings.t("result.cancelled")
            color: Util.alpha(root.foreground, 0.55)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          // Clean native error presentation (no left accent bar)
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

      // Bottom area: single-focus refine field + safety notice + bottom-right actions
      Column {
        id: bottomControls
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        spacing: Style.spacing.md

        // Quiet safety note when Enter defaults to Copy instead of Paste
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

        // Single-focus refine input: empty Enter pastes/copies, text Enter refines
        TextField {
          id: refineField
          visible: root.hasResult || root.isRunning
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

        // Action row (quiet plain hints left, native Buttons right)
        Item {
          width: parent.width
          height: Math.max(primaryBtn.implicitHeight, stopBtn.implicitHeight)

          PlainText {
            anchors.left: parent.left
            anchors.right: actionButtons.left
            anchors.rightMargin: Style.spacing.lg
            anchors.verticalCenter: parent.verticalCenter
            text: {
              if (root.isRunning) return "Esc " + root.strings.t("result.stop")
              var hints = []
              if (root.hasResult) {
                hints.push(root.safeToPaste ? root.strings.t("result.hintPaste") : root.strings.t("result.hintCopyPrimary"))
                hints.push(root.strings.t("result.hintCopyPlain"))
              }
              hints.push(root.strings.t("result.hintTabActions"))
              hints.push(root.strings.t("result.hintRegenerate"))
              if (root.hasOriginal) hints.push(root.strings.t("result.hintCompare"))
              return hints.join("   ")
            }
            color: Util.alpha(root.foreground, 0.55)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Row {
            id: actionButtons
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.sm

            Button {
              id: stopBtn
              visible: root.isRunning
              focusable: true
              text: root.strings.t("result.stop")
              foreground: root.foreground
              accent: Commons.Color.urgent
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              onClicked: if (root.service) root.service.cancelRun()
              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) { root.handleSharedKey(event, false) }
            }

            Button {
              id: retryBtn
              visible: !root.isRunning
              focusable: true
              iconText: "󰑐"
              text: root.strings.t("result.retry")
              foreground: root.foreground
              accent: root.selectedText
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              iconSize: Style.font.bodySmall
              onClicked: if (root.service) root.service.regenerate()
              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) { root.handleSharedKey(event, false) }
            }

            Button {
              id: copyPlainBtn
              visible: !root.isRunning && root.hasResult
              focusable: true
              iconText: "󰦨"
              text: root.strings.t("result.copyPlain")
              tooltipText: root.strings.t("result.copyPlainTooltip")
              foreground: root.foreground
              accent: root.selectedText
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              iconSize: Style.font.bodySmall
              onClicked: root.executeCopyPlain()
              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) { root.handleSharedKey(event, false) }
            }

            Button {
              id: copyMdBtn
              visible: !root.isRunning && root.hasResult && root.safeToPaste
              focusable: true
              iconText: "󰆏"
              text: root.strings.t("result.copy")
              tooltipText: root.strings.t("result.copyTooltip")
              foreground: root.foreground
              accent: root.selectedText
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              iconSize: Style.font.bodySmall
              onClicked: root.executeCopy()
              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) { root.handleSharedKey(event, false) }
            }

            Button {
              id: primaryBtn
              visible: !root.isRunning && root.hasResult
              focusable: true
              selected: true
              iconText: root.safeToPaste ? "󰆒" : "󰆏"
              text: root.safeToPaste ? root.strings.t("result.paste") : root.strings.t("result.copy")
              tooltipText: root.safeToPaste ? "" : root.strings.t("result.copyTooltip")
              foreground: root.foreground
              accent: root.selectedText
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              iconSize: Style.font.bodySmall
              onClicked: root.executePrimary()
              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) { root.handleSharedKey(event, false) }
            }
          }
        }
      }
    }
  }
}
