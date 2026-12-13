import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PromptModel.js" as PromptModel

// Raycast-style single-column AI Commands palette.
Item {
  id: root

  required property var service
  required property var strings
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  property var selectedBorderSpec: Border.surfaceSpec("menu", "selected-border", Commons.Color.menu.selectedBorder, 0)
  property string fontFamily: Style.font.menuFamily
  property int cornerRadius: Style.cornerRadius
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(7))
  property bool modalOpen: false

  property string filterText: ""
  property int selectedIndex: 0
  property bool cursorActive: true
  property var filteredPrompts: []
  // Collapsible bottom peek drawer: "", "context" (^O), or "template" (^I)
  property string peekMode: ""

  signal runRequested(var promptObj, var enumOverrides)
  signal newRequested()
  signal editRequested(var promptObj)
  signal deleteRequested(var promptObj)
  signal closeRequested()

  readonly property var activePrompt: (selectedIndex >= 0 && selectedIndex < filteredPrompts.length)
    ? filteredPrompts[selectedIndex]
    : null
  readonly property var activeParsed: activePrompt
    ? PromptModel.parsePlaceholders(activePrompt.template)
    : ({ usesSelection: false, usesClipboard: false, custom: [], enums: [], texts: [] })
  readonly property var primaryEnum: (activeParsed.enums && activeParsed.enums.length > 0)
    ? activeParsed.enums[0]
    : null
  readonly property bool anyEnumPopupOpen: enumPopover.opened
  readonly property string ctxSource: service ? service.effectiveContextSource : "empty"
  readonly property string ctxText: service ? service.effectiveContextText : ""
  readonly property bool canSwapContext: !!(service && service.capturedPrimary.length > 0 && service.capturedClipboard.length > 0)

  readonly property string activeAgentId: (service && activePrompt)
    ? service.resolvedAgentFor(activePrompt)
    : (service ? service.defaultAgent : "")
  readonly property string activeAgentName: PromptModel.agentDisplayName(
    activeAgentId,
    service ? service.installedAgents : []
  )
  readonly property string activeModelLabel: {
    if (!activePrompt || !activePrompt.model) return strings.t("picker.modelDefault")
    var list = service ? service.modelsFor(activeAgentId) : []
    return PromptModel.modelDisplayName(activePrompt.model, list)
  }

  onFilterTextChanged: {
    if (filterInput.text !== filterText) filterInput.text = filterText
    rebuildFiltered()
  }

  function reset(keepSelectionId) {
    filterText = ""
    cursorActive = true
    peekMode = ""
    actionPopover.close()
    closeAllDropdowns()
    pointerGate.reset()
    rebuildFiltered(keepSelectionId)
    focusFilter()
  }

  function focusFilter() {
    Qt.callLater(function() {
      if (root.visible && !root.modalOpen) filterInput.forceActiveFocus()
    })
  }

  function closeAllDropdowns() {
    enumPopover.close()
  }

  function openEnumAt(enumIdx, anchorItem) {
    var p = activePrompt
    if (!p) return false
    var enums = activeParsed.enums || []
    if (enumIdx < 0 || enumIdx >= enums.length) return false
    var ph = enums[enumIdx]
    var curVal = service ? service.lastChoiceFor(p.id, ph.key, ph.defaultValue) : ph.defaultValue
    var targetAnchor = anchorItem || null
    if (!targetAnchor) {
      promptList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
      var rowItem = promptList.itemAtIndex(root.selectedIndex)
      if (rowItem && typeof rowItem.pillItemAt === "function") {
        targetAnchor = rowItem.pillItemAt(enumIdx)
      }
    }
    actionPopover.close()
    enumPopover.open(p.id, enumIdx, ph.key, ph.label, ph.options, curVal, targetAnchor)
    return true
  }

  function openPrimaryEnum() {
    return openEnumAt(0, null)
  }

  function openEnumForRow(rowIdx, enumIdx, anchorItem) {
    if (rowIdx < 0 || rowIdx >= filteredPrompts.length) return
    cursorActive = true
    selectedIndex = rowIdx
    openEnumAt(enumIdx, anchorItem)
  }

  function currentEnumOverrides(promptObj) {
    var overrides = {}
    if (!promptObj) return overrides
    var parsed = PromptModel.parsePlaceholders(promptObj.template)
    for (var i = 0; i < parsed.enums.length; i++) {
      var ph = parsed.enums[i]
      overrides[ph.key] = service
        ? service.lastChoiceFor(promptObj.id, ph.key, ph.defaultValue)
        : ph.defaultValue
    }
    return overrides
  }

  function rowSummaryText(promptObj) {
    if (!promptObj) return ""
    var parsed = PromptModel.parsePlaceholders(promptObj.template)
    if (parsed.enums && parsed.enums.length > 0) {
      var ph = parsed.enums[0]
      var val = service ? service.lastChoiceFor(promptObj.id, ph.key, ph.defaultValue) : ph.defaultValue
      return ph.label + ": " + val
    }
    if (parsed.texts && parsed.texts.length > 0) {
      return strings.t("picker.asksFor").arg(parsed.texts[0].label.toLowerCase())
    }
    return PromptModel.firstLineSnippet(PromptModel.previewTemplate(promptObj.template), 64)
  }

  function rowModelBadge(promptObj) {
    if (!promptObj || !promptObj.model) return ""
    var aId = service ? service.resolvedAgentFor(promptObj) : ""
    var list = service ? service.modelsFor(aId) : []
    return PromptModel.modelDisplayName(promptObj.model, list)
  }

  function rebuildFiltered(preserveId) {
    var all = (service && Array.isArray(service.prompts)) ? service.prompts : []
    var prevId = preserveId || (activePrompt ? activePrompt.id : "")
    filteredPrompts = PromptModel.filterPrompts(all, filterText)
    var nextIdx = 0
    if (prevId) {
      for (var i = 0; i < filteredPrompts.length; i++) {
        if (filteredPrompts[i].id === prevId) {
          nextIdx = i
          break
        }
      }
    }
    if (filteredPrompts.length === 0) selectedIndex = 0
    else selectedIndex = Math.max(0, Math.min(nextIdx, filteredPrompts.length - 1))
    Qt.callLater(function() {
      if (filteredPrompts.length > 0) {
        promptList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
      }
    })
  }

  function moveSelection(delta) {
    if (filteredPrompts.length === 0) return
    cursorActive = true
    var next = selectedIndex + delta
    if (next < 0) next = 0
    if (next >= filteredPrompts.length) next = filteredPrompts.length - 1
    selectedIndex = next
    promptList.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function moveSelectionAbsolute(idx) {
    if (filteredPrompts.length === 0) return
    cursorActive = true
    selectedIndex = Math.max(0, Math.min(idx, filteredPrompts.length - 1))
    promptList.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function triggerRun() {
    if (!activePrompt) return
    runRequested(activePrompt, currentEnumOverrides(activePrompt))
  }

  function digitFromKey(key) {
    if (key >= Qt.Key_1 && key <= Qt.Key_9) return key - Qt.Key_1
    return -1
  }

  function triggerRunIndex(idx) {
    if (idx < 0 || idx >= filteredPrompts.length) return
    selectedIndex = idx
    cursorActive = true
    triggerRun()
  }

  function buildActions() {
    var p = activePrompt
    var list = []
    if (p) {
      list.push({ id: "run", icon: "󰐊", label: strings.t("picker.actionRun"), shortcut: "↵" })
      if (primaryEnum) {
        list.push({
          id: "pick-enum",
          icon: "󰒺",
          label: strings.t("picker.actionPick").arg(primaryEnum.label),
          shortcut: "Tab"
        })
      }
    }
    list.push({
      id: "toggle-context",
      icon: "󰈈",
      label: peekMode === "context" ? strings.t("picker.actionHideContext") : strings.t("picker.actionShowContext"),
      shortcut: "^O"
    })
    if (canSwapContext) {
      list.push({
        id: "swap-context",
        icon: "󰓡",
        label: ctxSource === "primary" ? strings.t("picker.actionUseClipboard") : strings.t("picker.actionUseSelection"),
        shortcut: "^Tab"
      })
    }
    if (p) {
      list.push({
        id: "toggle-template",
        icon: "󰅩",
        label: peekMode === "template" ? strings.t("picker.actionHideTemplate") : strings.t("picker.actionInspectTemplate"),
        shortcut: "^I"
      })
      list.push({ id: "edit", icon: "󰏫", label: strings.t("picker.editPrompt"), shortcut: "^E" })
    }
    list.push({ id: "new", icon: "󰐕", label: strings.t("picker.newPrompt"), shortcut: "^N" })
    if (p) {
      list.push({ id: "delete", icon: "󰆴", label: strings.t("picker.deletePrompt"), shortcut: "Del", destructive: true })
    }
    return list
  }

  function openActions() {
    closeAllDropdowns()
    actionPopover.open(buildActions())
  }

  function executeAction(actionId) {
    var p = activePrompt
    if (actionId === "run" && p) {
      triggerRun()
      return
    } else if (actionId === "pick-enum") {
      Qt.callLater(function() { root.openPrimaryEnum() })
      return
    } else if (actionId === "toggle-context") {
      peekMode = (peekMode === "context") ? "" : "context"
    } else if (actionId === "swap-context") {
      if (service) service.toggleContextSource()
    } else if (actionId === "toggle-template" && p) {
      peekMode = (peekMode === "template") ? "" : "template"
    } else if (actionId === "edit" && p) {
      editRequested(p)
      return
    } else if (actionId === "new") {
      newRequested()
      return
    } else if (actionId === "delete" && p) {
      deleteRequested(p)
      return
    }
    focusFilter()
  }

  function handleEscape() {
    if (actionPopover.opened) {
      actionPopover.close()
      focusFilter()
      return true
    }
    if (anyEnumPopupOpen) {
      closeAllDropdowns()
      focusFilter()
      return true
    }
    if (peekMode.length > 0) {
      peekMode = ""
      focusFilter()
      return true
    }
    if (filterText.length > 0) {
      filterText = ""
      return true
    }
    closeRequested()
    return true
  }

  Connections {
    target: root.service
    function onPromptsChanged() { root.rebuildFiltered() }
  }

  PointerMoveGate {
    id: pointerGate
    referenceItem: root
  }

  Item {
    id: pickerKeys
    Keys.onPressed: function(event) {
      if (root.modalOpen) return

      if (actionPopover.opened) {
        actionPopover.handleKey(event)
        event.accepted = true
        return
      }

      var ctrl = !!(event.modifiers & Qt.ControlModifier)
      var alt = !!(event.modifiers & Qt.AltModifier)
      var shift = !!(event.modifiers & Qt.ShiftModifier)
      var meta = !!(event.modifiers & Qt.MetaModifier)

      if (event.key === Qt.Key_Escape) {
        root.handleEscape()
        event.accepted = true
        return
      }
      if (root.anyEnumPopupOpen) return

      var digitIdx = root.digitFromKey(event.key)
      if (digitIdx >= 0 && digitIdx < root.filteredPrompts.length) {
        if ((alt || ctrl) && !meta) {
          root.triggerRunIndex(digitIdx)
          event.accepted = true
          return
        }
        if (!alt && !ctrl && !shift && !meta && root.filterText.length === 0) {
          root.triggerRunIndex(digitIdx)
          event.accepted = true
          return
        }
      }

      if (ctrl && event.key === Qt.Key_K) {
        root.openActions()
        event.accepted = true
      } else if (ctrl && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
        if (root.service) root.service.toggleContextSource()
        event.accepted = true
      } else if (ctrl && event.key === Qt.Key_O) {
        root.peekMode = (root.peekMode === "context") ? "" : "context"
        event.accepted = true
      } else if (ctrl && event.key === Qt.Key_I) {
        if (root.activePrompt) root.peekMode = (root.peekMode === "template") ? "" : "template"
        event.accepted = true
      } else if (event.key === Qt.Key_Tab || (event.key === Qt.Key_Right && root.filterText.length === 0)) {
        if (root.openPrimaryEnum()) event.accepted = true
      } else if (event.key === Qt.Key_Down || (ctrl && event.key === Qt.Key_J)) {
        root.moveSelection(1)
        event.accepted = true
      } else if (event.key === Qt.Key_Up) {
        root.moveSelection(-1)
        event.accepted = true
      } else if (event.key === Qt.Key_PageDown) {
        root.moveSelection(5)
        event.accepted = true
      } else if (event.key === Qt.Key_PageUp) {
        root.moveSelection(-5)
        event.accepted = true
      } else if (event.key === Qt.Key_Home && root.filterText.length === 0) {
        root.moveSelectionAbsolute(0)
        event.accepted = true
      } else if (event.key === Qt.Key_End && root.filterText.length === 0) {
        root.moveSelectionAbsolute(root.filteredPrompts.length - 1)
        event.accepted = true
      } else if (ctrl && event.key === Qt.Key_N) {
        root.newRequested()
        event.accepted = true
      } else if (ctrl && event.key === Qt.Key_E) {
        if (root.activePrompt) root.editRequested(root.activePrompt)
        event.accepted = true
      } else if (event.key === Qt.Key_Delete) {
        if (root.activePrompt) root.deleteRequested(root.activePrompt)
        event.accepted = true
      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
        root.triggerRun()
        event.accepted = true
      }
    }
  }

  Column {
    anchors.fill: parent
    spacing: 0

    // 1. Top Command Bar (50px, matching Raycast & sarah.snippets)
    Item {
      id: topBar
      width: parent.width
      height: Style.space(50)

      PlainText {
        id: searchIcon
        anchors.left: parent.left
        anchors.leftMargin: Style.space(16)
        anchors.verticalCenter: parent.verticalCenter
        text: "✦"
        color: root.selectedText
        font.family: root.fontFamily
        font.pixelSize: Style.font.heading
      }

      Item {
        anchors.left: searchIcon.right
        anchors.leftMargin: Style.space(12)
        anchors.right: topRightMeta.left
        anchors.rightMargin: Style.space(12)
        anchors.top: parent.top
        anchors.bottom: parent.bottom

        PlainText {
          visible: filterInput.text.length === 0
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          text: root.strings.t("picker.searchPlaceholder")
          color: Util.alpha(root.foreground, 0.48)
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
          elide: Text.ElideRight
        }

        FilterInput {
          id: filterInput
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          keyHandler: pickerKeys
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
          onTextEdited: {
            root.filterText = text
            root.selectedIndex = 0
            root.cursorActive = true
          }
        }
      }

      Row {
        id: topRightMeta
        anchors.right: parent.right
        anchors.rightMargin: Style.space(14)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(8)

        // Context pill: [Selection · 123c] or [Clipboard · 48c] (click or ^O to peek)
        Rectangle {
          id: contextPill
          height: Style.space(26)
          width: Math.min(Style.space(190), ctxPillRow.implicitWidth + Style.space(16))
          radius: Style.space(6)
          color: (root.peekMode === "context" || ctxPillMouse.containsMouse)
            ? Util.alpha(root.selectedText, 0.16)
            : Util.alpha(root.foreground, 0.07)
          border.width: 1
          border.color: root.peekMode === "context"
            ? Util.alpha(root.selectedText, 0.45)
            : Util.alpha(root.foreground, 0.10)
          anchors.verticalCenter: parent.verticalCenter

          Row {
            id: ctxPillRow
            anchors.centerIn: parent
            spacing: Style.space(6)

            Rectangle {
              width: Style.space(6)
              height: Style.space(6)
              radius: Math.round(width / 2)
              anchors.verticalCenter: parent.verticalCenter
              color: root.ctxSource === "empty"
                ? Util.alpha(root.foreground, 0.35)
                : root.selectedText
            }

            PlainText {
              text: {
                if (root.ctxSource === "empty") return root.strings.t("context.empty")
                var srcLabel = root.ctxSource === "primary"
                  ? root.strings.t("context.selection")
                  : root.strings.t("context.clipboard")
                return srcLabel + " · " + Commons.I18n.formatNumber(root.ctxText.length) + "c"
              }
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: root.peekMode === "context" ? root.selectedText : Util.alpha(root.foreground, 0.78)
              elide: Text.ElideRight
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          MouseArea {
            id: ctxPillMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.peekMode = (root.peekMode === "context") ? "" : "context"
          }
        }

        // New prompt chip [+ ^N]
        Rectangle {
          height: Style.space(26)
          width: newChipRow.implicitWidth + Style.space(16)
          radius: Style.space(6)
          color: newMouse.containsMouse
            ? Util.alpha(root.foreground, 0.14)
            : Util.alpha(root.foreground, 0.07)
          border.width: 1
          border.color: Util.alpha(root.foreground, 0.10)
          anchors.verticalCenter: parent.verticalCenter

          Row {
            id: newChipRow
            anchors.centerIn: parent
            spacing: Style.space(5)

            PlainText {
              text: "+"
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
              color: root.foreground
            }
            PlainText {
              text: "^N"
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: Util.alpha(root.foreground, 0.6)
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          MouseArea {
            id: newMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.newRequested()
          }
        }
      }
    }

    Rectangle {
      width: parent.width
      height: 1
      color: Util.alpha(root.foreground, 0.10)
    }

    // 2. Single-column AI Commands list (fixed position — never shifts vertically)
    Item {
      id: listHost
      width: parent.width
      height: parent.height
        - topBar.height
        - 2
        - footerBar.height
        - (peekDrawer.visible ? (peekDrawer.height + 1) : 0)
      clip: true

      // Section header
      Item {
        id: sectionHeader
        visible: root.filteredPrompts.length > 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        anchors.topMargin: Style.space(6)
        height: Style.space(26)

        PlainText {
          anchors.left: parent.left
          anchors.leftMargin: Style.space(10)
          anchors.bottom: parent.bottom
          anchors.bottomMargin: Style.space(4)
          text: root.filterText.trim().length > 0
            ? (root.strings.t("picker.sectionMatches") + " · " + root.filteredPrompts.length)
            : root.strings.t("picker.sectionCommands")
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
          font.letterSpacing: 0.6
          color: Util.alpha(root.foreground, 0.52)
        }
      }

      ListView {
        id: promptList
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: sectionHeader.bottom
        anchors.bottom: parent.bottom
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        anchors.bottomMargin: Style.space(6)
        model: root.filteredPrompts
        spacing: Style.space(2)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        visible: root.filteredPrompts.length > 0

        WheelHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          target: null
          onWheel: function(event) { Util.wheelScroll(promptList, event, Style.space(42) * 3) }
        }

        delegate: Rectangle {
          id: row
          required property int index
          required property var modelData

          readonly property bool hasCursor: root.cursorActive && index === root.selectedIndex
          readonly property var rowParsed: PromptModel.parsePlaceholders(modelData.template)
          readonly property var rowEnums: (rowParsed && rowParsed.enums) ? rowParsed.enums : []
          readonly property string summaryText: root.rowSummaryText(modelData)
          readonly property string modelBadgeText: root.rowModelBadge(modelData)
          readonly property string shortcutLabel: PromptModel.formatShortcutDisplay(modelData.shortcut)
          readonly property bool showQuickDigit: root.filterText.trim().length === 0 && index < 9

          function pillItemAt(enumIdx) {
            return enumPillRepeater.itemAt(enumIdx)
          }

          width: promptList.width
          height: Style.space(40)
          radius: root.innerRadius
          color: hasCursor
            ? root.selectedBackground
            : (rowMouse.containsMouse ? Util.alpha(root.foreground, 0.05) : "transparent")
          border.width: hasCursor ? 1 : 0
          border.color: hasCursor ? Util.alpha(root.selectedText, 0.25) : "transparent"

          MouseArea {
            id: rowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPositionChanged: function(mouse) {
              if (!pointerGate.moved(row, mouse)) return
              root.cursorActive = true
              root.selectedIndex = row.index
            }
            onClicked: {
              root.cursorActive = true
              root.selectedIndex = row.index
              root.triggerRun()
            }
          }

          // Left 24x24 icon tile
          Rectangle {
            id: iconTile
            width: Style.space(24)
            height: Style.space(24)
            radius: Style.space(6)
            anchors.left: parent.left
            anchors.leftMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            color: row.hasCursor
              ? Util.alpha(root.selectedText, 0.16)
              : Util.alpha(root.foreground, 0.07)

            PlainText {
              anchors.centerIn: parent
              text: row.modelData.icon || "󰭹"
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              color: row.hasCursor ? root.selectedText : Util.alpha(root.foreground, 0.78)
            }
          }

          // Title + inline enum pill(s) or muted single-line subtitle
          Item {
            id: midArea
            anchors.left: iconTile.right
            anchors.leftMargin: Style.space(10)
            anchors.right: rightMeta.left
            anchors.rightMargin: Style.space(12)
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            clip: true

            Row {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(10)

              PlainText {
                id: nameText
                text: row.modelData.name
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: row.hasCursor
                color: row.hasCursor ? root.selectedText : root.foreground
                elide: Text.ElideRight
                width: Math.min(implicitWidth, Style.space(210))
                anchors.verticalCenter: parent.verticalCenter
              }

              // Inline Raycast-style interactive enum pill(s)
              Row {
                id: enumPillRow
                visible: row.rowEnums.length > 0
                spacing: Style.space(6)
                anchors.verticalCenter: parent.verticalCenter

                Repeater {
                  id: enumPillRepeater
                  model: row.rowEnums

                  Rectangle {
                    id: enumPill
                    required property int index
                    required property var modelData

                    readonly property bool isPopoverOpen: enumPopover.opened
                      && enumPopover.promptId === row.modelData.id
                      && enumPopover.enumIndex === index
                    readonly property string choiceValue: {
                      // Depend on service.lastChoices so updates repaint immediately.
                      var choices = root.service ? root.service.lastChoices : null
                      var entry = choices && choices[row.modelData.id]
                      if (entry && entry[modelData.key] !== undefined && entry[modelData.key] !== "") {
                        return String(entry[modelData.key])
                      }
                      return String(modelData.defaultValue || "")
                    }
                    readonly property bool showFieldPrefix: row.rowEnums.length === 1
                    readonly property int availWidth: Math.max(Style.space(80), midArea.width - nameText.width - Style.space(10))
                    readonly property int maxPillWidth: row.rowEnums.length > 1
                      ? Math.max(Style.space(80), Math.floor((availWidth - Style.space(6) * (row.rowEnums.length - 1)) / row.rowEnums.length))
                      : availWidth

                    height: Style.space(24)
                    width: Math.min(maxPillWidth, pillContent.implicitWidth + Style.space(14))
                    radius: Style.space(5)
                    anchors.verticalCenter: parent.verticalCenter
                    color: isPopoverOpen
                      ? Util.alpha(root.selectedText, 0.22)
                      : (row.hasCursor
                        ? Util.alpha(root.selectedText, pillMouse.containsMouse ? 0.20 : 0.12)
                        : Util.alpha(root.foreground, pillMouse.containsMouse ? 0.12 : 0.06))
                    border.width: 1
                    border.color: isPopoverOpen
                      ? Util.alpha(root.selectedText, 0.55)
                      : (row.hasCursor
                        ? Util.alpha(root.selectedText, pillMouse.containsMouse ? 0.45 : 0.26)
                        : Util.alpha(root.foreground, pillMouse.containsMouse ? 0.22 : 0.11))

                    Row {
                      id: pillContent
                      anchors.centerIn: parent
                      spacing: Style.space(4)

                      PlainText {
                        id: pillPrefixText
                        visible: enumPill.showFieldPrefix
                        text: enumPill.modelData.label + ":"
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        color: row.hasCursor
                          ? Util.alpha(root.selectedText, 0.65)
                          : Util.alpha(root.foreground, 0.48)
                        anchors.verticalCenter: parent.verticalCenter
                      }

                      PlainText {
                        id: pillValText
                        text: enumPill.choiceValue
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        font.bold: row.hasCursor || enumPill.isPopoverOpen
                        color: row.hasCursor
                          ? root.selectedText
                          : Util.alpha(root.foreground, 0.82)
                        elide: Text.ElideRight
                        width: Math.min(
                          implicitWidth,
                          Math.max(
                            Style.space(36),
                            enumPill.maxPillWidth - Style.space(26) - (enumPill.showFieldPrefix ? (pillPrefixText.implicitWidth + Style.space(4)) : 0)
                          )
                        )
                        anchors.verticalCenter: parent.verticalCenter
                      }

                      PlainText {
                        text: "▾"
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        color: row.hasCursor
                          ? Util.alpha(root.selectedText, 0.72)
                          : Util.alpha(root.foreground, 0.45)
                        anchors.verticalCenter: parent.verticalCenter
                      }
                    }

                    MouseArea {
                      id: pillMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onPositionChanged: function(mouse) {
                        if (!pointerGate.moved(enumPill, mouse)) return
                        root.cursorActive = true
                        root.selectedIndex = row.index
                      }
                      onClicked: {
                        if (enumPill.isPopoverOpen) {
                          enumPopover.close()
                          root.focusFilter()
                        } else {
                          root.openEnumForRow(row.index, enumPill.index, enumPill)
                        }
                      }
                    }
                  }
                }
              }

              PlainText {
                visible: row.rowEnums.length === 0 && row.summaryText.length > 0
                text: row.summaryText
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                color: row.hasCursor
                  ? Util.alpha(root.selectedText, 0.72)
                  : Util.alpha(root.foreground, 0.48)
                elide: Text.ElideRight
                width: Math.max(0, parent.width - nameText.width - Style.space(10))
                anchors.verticalCenter: parent.verticalCenter
              }
            }
          }

          // Right side: optional pinned model pill + global shortcut + [1..9] keycap
          Row {
            id: rightMeta
            anchors.right: parent.right
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)

            Rectangle {
              visible: row.modelBadgeText.length > 0
              height: Style.space(22)
              width: Math.min(Style.space(190), modelBadgeLabel.implicitWidth + Style.space(12))
              radius: Style.space(5)
              color: row.hasCursor
                ? Util.alpha(root.selectedText, 0.14)
                : Util.alpha(root.foreground, 0.07)
              anchors.verticalCenter: parent.verticalCenter

              PlainText {
                id: modelBadgeLabel
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - Style.space(10))
                text: row.modelBadgeText
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                color: row.hasCursor ? root.selectedText : Util.alpha(root.foreground, 0.65)
                elide: Text.ElideRight
              }
            }

            Rectangle {
              visible: row.shortcutLabel.length > 0
              height: Style.space(22)
              width: scLabel.implicitWidth + Style.space(12)
              radius: Style.space(5)
              color: row.hasCursor
                ? Util.alpha(root.selectedText, 0.16)
                : Util.alpha(root.foreground, 0.08)
              anchors.verticalCenter: parent.verticalCenter

              PlainText {
                id: scLabel
                anchors.centerIn: parent
                text: row.shortcutLabel
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                color: row.hasCursor ? root.selectedText : Util.alpha(root.foreground, 0.75)
              }
            }

            Rectangle {
              visible: row.showQuickDigit
              width: Style.space(20)
              height: Style.space(20)
              radius: Style.space(4)
              color: Util.alpha(root.foreground, row.hasCursor ? 0.14 : 0.06)
              border.width: 1
              border.color: Util.alpha(root.foreground, 0.10)
              anchors.verticalCenter: parent.verticalCenter

              PlainText {
                anchors.centerIn: parent
                text: String(row.index + 1)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                color: row.hasCursor ? root.selectedText : Util.alpha(root.foreground, 0.50)
              }
            }
          }
        }
      }

      // Empty / no-matches state
      Column {
        anchors.centerIn: parent
        width: parent.width - Style.space(40)
        spacing: Style.space(10)
        visible: root.filteredPrompts.length === 0

        PlainText {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: root.filterText.length > 0
            ? root.strings.t("picker.noMatches").arg(root.filterText)
            : root.strings.t("picker.empty")
          color: Util.alpha(root.foreground, 0.65)
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }

        Rectangle {
          anchors.horizontalCenter: parent.horizontalCenter
          width: emptyCta.implicitWidth + Style.space(20)
          height: Style.space(30)
          radius: Style.space(6)
          color: emptyMouse.containsMouse ? root.selectedBackground : Util.alpha(root.foreground, 0.08)
          border.width: 1
          border.color: Util.alpha(root.foreground, 0.14)

          PlainText {
            id: emptyCta
            anchors.centerIn: parent
            text: root.strings.t("picker.newPrompt") + " (^N)"
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            color: emptyMouse.containsMouse ? root.selectedText : root.foreground
          }

          MouseArea {
            id: emptyMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.newRequested()
          }
        }
      }
    }

    // Optional collapsible peek drawer (^O selection preview or ^I prompt template)
    Rectangle {
      visible: root.peekMode.length > 0
      width: parent.width
      height: 1
      color: Util.alpha(root.foreground, 0.10)
    }

    Rectangle {
      id: peekDrawer
      visible: root.peekMode.length > 0
      width: parent.width
      height: Style.space(116)
      color: Util.alpha(root.foreground, 0.035)
      clip: true

      Column {
        anchors.fill: parent
        anchors.margins: Style.space(12)
        spacing: Style.space(6)

        Item {
          width: parent.width
          height: Style.space(18)

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: {
              if (root.peekMode === "template" && root.activePrompt) {
                return root.activePrompt.name + "  ·  " + root.activeAgentName + " · " + root.activeModelLabel
              }
              if (root.ctxSource === "empty") return root.strings.t("context.empty")
              var srcLabel = root.ctxSource === "primary"
                ? root.strings.t("context.selection")
                : root.strings.t("context.clipboard")
              var countStr = root.strings.tn("context.chars", root.ctxText.length)
                .arg(Commons.I18n.formatNumber(root.ctxText.length))
              return srcLabel + "  ·  " + countStr
            }
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
            color: Util.alpha(root.foreground, 0.65)
          }

          PlainText {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: (root.peekMode === "context" && root.canSwapContext)
              ? (root.strings.t("context.swapHint") + "  ·  Esc close")
              : "Esc close"
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            color: Util.alpha(root.foreground, 0.50)

            MouseArea {
              anchors.fill: parent
              cursorShape: (root.peekMode === "context" && root.canSwapContext) ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: {
                if (root.peekMode === "context" && root.canSwapContext && root.service) {
                  root.service.toggleContextSource()
                }
              }
            }
          }
        }

        Flickable {
          width: parent.width
          height: parent.height - Style.space(24)
          contentWidth: width
          contentHeight: peekText.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          PlainText {
            id: peekText
            width: parent.width
            text: {
              if (root.peekMode === "template") {
                return root.activePrompt ? PromptModel.previewTemplate(root.activePrompt.template) : ""
              }
              return root.ctxText.length > 0 ? root.ctxText : root.strings.t("context.empty")
            }
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            color: Util.alpha(root.foreground, 0.85)
            wrapMode: Text.Wrap
            lineHeight: 1.35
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

      // Left: Agent mark + active agent/model + optional ^Tab swap hint
      Row {
        anchors.left: parent.left
        anchors.leftMargin: Style.space(14)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(7)

        AgentMark {
          anchors.verticalCenter: parent.verticalCenter
          logoId: PromptModel.agentLogoId(root.activeAgentId, root.service ? root.service.installedAgents : [])
          markSize: Style.space(13)
          inkColor: root.foreground
        }

        PlainText {
          text: {
            var base = root.activeAgentName + " · " + root.activeModelLabel
            return root.canSwapContext ? (base + "  ·  " + root.strings.t("context.swapHint")) : base
          }
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          color: Util.alpha(root.foreground, 0.56)
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      // Right: Run ↵ | optional Tab <Enum> | Actions ^K
      Row {
        anchors.right: parent.right
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(6)

        // Primary action: Run ↵
        Rectangle {
          visible: root.activePrompt !== null
          height: Style.space(26)
          width: runRow.implicitWidth + Style.space(14)
          radius: Style.space(5)
          color: runMouse.containsMouse ? root.selectedBackground : "transparent"

          Row {
            id: runRow
            anchors.centerIn: parent
            spacing: Style.space(6)

            PlainText {
              text: root.strings.t("picker.run")
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
              color: runMouse.containsMouse ? root.selectedText : root.foreground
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
                color: runMouse.containsMouse ? root.selectedText : Util.alpha(root.foreground, 0.72)
              }
            }
          }

          MouseArea {
            id: runMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.triggerRun()
          }
        }

        Rectangle {
          visible: root.primaryEnum !== null
          width: 1
          height: Style.space(14)
          color: Util.alpha(root.foreground, 0.14)
          anchors.verticalCenter: parent.verticalCenter
        }

        // Inline enum trigger chip (only when prompt has enum)
        Rectangle {
          visible: root.primaryEnum !== null
          height: Style.space(26)
          width: enumChipRow.implicitWidth + Style.space(12)
          radius: Style.space(5)
          color: enumChipMouse.containsMouse ? Util.alpha(root.foreground, 0.08) : "transparent"

          Row {
            id: enumChipRow
            anchors.centerIn: parent
            spacing: Style.space(5)

            PlainText {
              text: root.primaryEnum ? root.primaryEnum.label : ""
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              color: Util.alpha(root.foreground, 0.72)
              anchors.verticalCenter: parent.verticalCenter
            }

            Rectangle {
              width: enumKeyText.implicitWidth + Style.space(10)
              height: Style.space(18)
              radius: Style.space(4)
              color: Util.alpha(root.foreground, 0.08)
              anchors.verticalCenter: parent.verticalCenter

              PlainText {
                id: enumKeyText
                anchors.centerIn: parent
                text: "Tab"
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                color: Util.alpha(root.foreground, 0.62)
              }
            }
          }

          MouseArea {
            id: enumChipMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.openPrimaryEnum()
          }
        }

        Rectangle {
          visible: root.activePrompt !== null
          width: 1
          height: Style.space(14)
          color: Util.alpha(root.foreground, 0.14)
          anchors.verticalCenter: parent.verticalCenter
        }

        // Actions ^K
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
      root.focusFilter()
    }
  }

  EnumPopover {
    id: enumPopover
    anchors.fill: parent
    z: 22
    background: root.background
    foreground: root.foreground
    border: root.border
    selectedBackground: root.selectedBackground
    selectedText: root.selectedText
    fontFamily: root.fontFamily
    topBound: topBar.height + Style.space(6)
    bottomBound: footerBar.height + Style.space(6)
    onPicked: function(pId, eIdx, eKey, val) {
      if (root.service && pId) {
        root.service.setLastChoice(pId, eKey, val)
      }
      var enums = root.activeParsed.enums || []
      if (eIdx + 1 < enums.length) {
        Qt.callLater(function() { root.openEnumAt(eIdx + 1, null) })
      } else if (root.activeParsed.texts.length === 0) {
        Qt.callLater(function() { root.triggerRun() })
      } else {
        root.focusFilter()
      }
    }
    onDismissed: root.focusFilter()
  }
}
