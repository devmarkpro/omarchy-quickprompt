import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PromptModel.js" as PromptModel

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
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(6))
  property int contentMargin: Style.spacing.panelPadding
  property int headerHeight: Math.max(Style.space(34), Style.font.title + Style.spacing.controlPaddingY * 2)
  property int contentSpacing: Style.spacing.md
  property bool modalOpen: false

  property string filterText: ""
  property int selectedIndex: 0
  property bool cursorActive: true
  property var filteredPrompts: []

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
  readonly property bool anyEnumPopupOpen: {
    for (var i = 0; i < enumRepeater.count; i++) {
      var item = enumRepeater.itemAt(i)
      if (item && item.popupOpen) return true
    }
    return false
  }

  onFilterTextChanged: {
    if (filterInput.text !== filterText) filterInput.text = filterText
    rebuildFiltered()
  }

  function reset(keepSelectionId) {
    filterText = ""
    cursorActive = true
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
    for (var i = 0; i < enumRepeater.count; i++) {
      var item = enumRepeater.itemAt(i)
      if (item && item.popupOpen) item.close()
    }
  }

  function openPrimaryEnum() {
    if (enumRepeater.count === 0) return false
    var item = enumRepeater.itemAt(0)
    if (!item) return false
    item.open()
    return true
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
    pointerGate.reset()
    cursorActive = true
    selectedIndex = (selectedIndex + delta + filteredPrompts.length) % filteredPrompts.length
    promptList.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function moveSelectionAbsolute(idx) {
    if (filteredPrompts.length === 0) return
    pointerGate.reset()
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

  function handleEscape() {
    if (anyEnumPopupOpen) {
      closeAllDropdowns()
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

      if (ctrl && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
        if (root.service) root.service.toggleContextSource()
        event.accepted = true
      } else if (event.key === Qt.Key_Tab || (event.key === Qt.Key_Right && root.filterText.length === 0)) {
        if (root.openPrimaryEnum()) event.accepted = true
      } else if (event.key === Qt.Key_Down || (ctrl && event.key === Qt.Key_J)) {
        root.moveSelection(1)
        event.accepted = true
      } else if (event.key === Qt.Key_Up || (ctrl && event.key === Qt.Key_K)) {
        root.moveSelection(-1)
        event.accepted = true
      } else if (event.key === Qt.Key_PageDown) {
        root.moveSelection(5)
        event.accepted = true
      } else if (event.key === Qt.Key_PageUp) {
        root.moveSelection(-5)
        event.accepted = true
      } else if (event.key === Qt.Key_Home) {
        root.moveSelectionAbsolute(0)
        event.accepted = true
      } else if (event.key === Qt.Key_End) {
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
    spacing: root.contentSpacing

    // Top search bar (mirrors Clipboard.qml: transparent header + single right action)
    Item {
      width: parent.width
      height: root.headerHeight

      PlainText {
        id: searchIcon
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        text: "󰍉"
        color: Util.alpha(root.foreground, 0.55)
        font.family: root.fontFamily
        font.pixelSize: Style.font.heading
      }

      Item {
        anchors.left: searchIcon.right
        anchors.leftMargin: Style.spacing.lg
        anchors.right: newButton.left
        anchors.rightMargin: Style.spacing.sm
        anchors.top: parent.top
        anchors.bottom: parent.bottom

        PlainText {
          visible: filterInput.text.length === 0
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          text: root.strings.t("picker.searchPlaceholder")
          color: Util.alpha(root.foreground, 0.55)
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

      PanelActionButton {
        id: newButton
        enabled: !root.modalOpen
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        iconText: "󰐕"
        tooltipText: root.strings.t("picker.newPrompt")
        foreground: Util.alpha(root.foreground, 0.55)
        hoverColor: root.selectedText
        fontFamily: root.fontFamily
        onClicked: root.newRequested()
      }
    }

    // 50/50 split stage (matching Clipboard.qml)
    Item {
      width: parent.width
      height: parent.height - root.headerHeight - root.contentSpacing

      Row {
        anchors.fill: parent
        spacing: 0
        visible: root.filteredPrompts.length > 0

        // Left pane: Prompt list
        Item {
          width: Math.floor(parent.width * 0.48)
          height: parent.height
          clip: true

          ListView {
            id: promptList
            anchors.fill: parent
            anchors.rightMargin: root.contentMargin
            model: root.filteredPrompts
            clip: true
            spacing: Style.space(4)
            boundsBehavior: Flickable.StopAtBounds

            WheelHandler {
              acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
              target: null
              onWheel: function(event) { Util.wheelScroll(promptList, event, Style.space(44) * 3) }
            }

            delegate: BorderSurface {
              id: row
              required property int index
              required property var modelData

              readonly property bool hasCursor: root.cursorActive && index === root.selectedIndex
              readonly property string subtitleText: PromptModel.rowSubtitle(
                modelData,
                root.service ? root.service.installedAgents : [],
                root.strings.t("picker.asksFor")
              )
              readonly property bool hasSubtitle: subtitleText.length > 0

              width: ListView.view.width
              height: hasSubtitle
                ? Math.max(Style.space(44), Style.font.title + Style.font.caption + Style.spacing.sm + Style.space(12))
                : Math.max(Style.space(36), Style.font.title + Style.space(14))
              radius: root.innerRadius
              color: hasCursor ? root.selectedBackground : "transparent"
              borderSpec: hasCursor ? root.selectedBorderSpec : Border.none()

              readonly property string shortcutLabel: PromptModel.formatShortcutDisplay(modelData.shortcut)
              readonly property bool showHoverActions: row.hasCursor && rowHover.hovered && !root.modalOpen
              readonly property bool showRowKeys: !showHoverActions && (index < 9 || shortcutLabel.length > 0)

              HoverHandler { id: rowHover }

              Row {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: row.showHoverActions
                  ? Style.space(62)
                  : (row.showRowKeys ? (rowKeys.implicitWidth + Style.space(18)) : Style.space(10))
                spacing: Style.space(10)

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: row.modelData.icon || "󰭹"
                  color: row.hasCursor ? root.selectedText : Util.alpha(root.foreground, 0.72)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                  width: Style.space(18)
                  horizontalAlignment: Text.AlignHCenter
                }

                Column {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - Style.space(28)
                  spacing: Style.spacing.xxs

                  PlainText {
                    width: parent.width
                    text: row.modelData.name
                    color: row.hasCursor ? root.selectedText : root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.title
                    elide: Text.ElideRight
                  }

                  PlainText {
                    visible: row.hasSubtitle
                    width: parent.width
                    text: row.subtitleText
                    color: row.hasCursor ? Util.alpha(root.selectedText, 0.72) : Util.alpha(root.foreground, 0.55)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }
              }

              MouseArea {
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

              // Quiet global shortcut + 1-9 quick key badges (yield to hover actions)
              Row {
                id: rowKeys
                visible: row.showRowKeys
                anchors.right: parent.right
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(8)

                PlainText {
                  visible: row.shortcutLabel.length > 0
                  anchors.verticalCenter: parent.verticalCenter
                  text: row.shortcutLabel
                  color: row.hasCursor ? Util.alpha(root.selectedText, 0.72) : Util.alpha(root.foreground, 0.55)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                PlainText {
                  visible: row.index < 9
                  anchors.verticalCenter: parent.verticalCenter
                  text: String(row.index + 1)
                  color: row.hasCursor ? Util.alpha(root.selectedText, 0.65) : Util.alpha(root.foreground, 0.42)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  width: Style.space(12)
                  horizontalAlignment: Text.AlignRight
                }
              }

              // Hover-only actions on selected row tinted with selectedText (Clipboard pattern)
              Row {
                visible: row.showHoverActions
                anchors.right: parent.right
                anchors.rightMargin: Style.space(6)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                PanelActionButton {
                  iconText: "󰏫"
                  tooltipText: root.strings.t("picker.editPrompt")
                  foreground: Util.alpha(root.selectedText, 0.55)
                  hoverColor: root.selectedText
                  fontFamily: root.fontFamily
                  fontSize: Style.font.body
                  onClicked: root.editRequested(row.modelData)
                }

                PanelActionButton {
                  iconText: "✕"
                  tooltipText: root.strings.t("picker.deletePrompt")
                  foreground: Util.alpha(root.selectedText, 0.55)
                  hoverColor: Commons.Color.urgent
                  fontFamily: root.fontFamily
                  fontSize: Style.font.body
                  onClicked: root.deleteRequested(row.modelData)
                }
              }
            }
          }
        }

        // Right pane: Inspector, inline enum picker, context preview, bottom-right actions
        Item {
          id: inspectorPane
          width: parent.width - Math.floor(parent.width * 0.48)
          height: parent.height
          clip: true

          // Single hairline divider recipe (border 0.28, matching Clipboard.qml)
          Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Style.normalBorderWidth
            color: Util.alpha(root.border, 0.28)
          }

          Item {
            anchors.fill: parent
            anchors.leftMargin: root.contentMargin

            Column {
              id: inspectorContent
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.bottom: actionFooter.top
              anchors.bottomMargin: Style.spacing.md
              spacing: Style.spacing.xxl

              // Prompt identity + quiet agent/model line (no badge box)
              Column {
                width: parent.width
                spacing: Style.spacing.xs

                Row {
                  width: parent.width
                  spacing: Style.spacing.lg

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.activePrompt ? (root.activePrompt.icon || "󰭹") : ""
                    color: root.selectedText
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.heading
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - Style.space(28)
                    text: root.activePrompt ? root.activePrompt.name : ""
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.heading
                    elide: Text.ElideRight
                  }
                }

                Row {
                  width: parent.width
                  spacing: Style.spacing.md

                  readonly property string resolvedAgentId: root.service && root.activePrompt
                    ? root.service.resolvedAgentFor(root.activePrompt)
                    : ""
                  readonly property string agentName: PromptModel.agentDisplayName(
                    resolvedAgentId,
                    root.service ? root.service.installedAgents : []
                  )
                  readonly property string modelLabel: {
                    if (!root.activePrompt || !root.activePrompt.model) return root.strings.t("picker.modelDefault")
                    var list = root.service ? root.service.modelsFor(resolvedAgentId) : []
                    return PromptModel.modelDisplayName(root.activePrompt.model, list)
                  }

                  AgentMark {
                    anchors.verticalCenter: parent.verticalCenter
                    logoId: PromptModel.agentLogoId(
                      parent.resolvedAgentId,
                      root.service ? root.service.installedAgents : []
                    )
                    markSize: Style.space(13)
                    inkColor: root.foreground
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - Style.space(22)
                    text: {
                      var base = parent.agentName + " · " + parent.modelLabel
                      var sc = root.activePrompt ? PromptModel.formatShortcutDisplay(root.activePrompt.shortcut) : ""
                      return sc ? (base + " · " + sc) : base
                    }
                    color: Util.alpha(root.foreground, 0.72)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                  }
                }
              }

              // Inline enum placeholder selectors (Tab opens -> Enter runs immediately)
              Column {
                width: parent.width
                spacing: Style.spacing.md
                visible: enumRepeater.count > 0

                Repeater {
                  id: enumRepeater
                  model: root.activeParsed.enums

                  Item {
                    id: enumSlot
                    required property int index
                    required property var modelData

                    readonly property bool popupOpen: dropdown.popupOpen
                    function open() { dropdown.open() }
                    function close() { dropdown.close() }

                    width: parent.width
                    height: enumSlotCol.implicitHeight

                    Column {
                      id: enumSlotCol
                      width: parent.width
                      spacing: Style.spacing.xs

                      Item {
                        width: parent.width
                        height: enumLabel.implicitHeight

                        SectionLabel {
                          id: enumLabel
                          anchors.left: parent.left
                          anchors.verticalCenter: parent.verticalCenter
                          text: enumSlot.modelData.label
                          foreground: root.foreground
                          fontFamily: root.fontFamily
                        }

                        PlainText {
                          visible: enumSlot.index === 0
                          anchors.right: parent.right
                          anchors.verticalCenter: parent.verticalCenter
                          text: "Tab"
                          color: Util.alpha(root.foreground, 0.55)
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                        }
                      }

                      SearchableDropdown {
                        id: dropdown
                        width: parent.width
                        showLabel: false
                        options: enumSlot.modelData.options
                        value: (root.service && root.activePrompt)
                          ? root.service.lastChoiceFor(root.activePrompt.id, enumSlot.modelData.key, enumSlot.modelData.defaultValue)
                          : enumSlot.modelData.defaultValue
                        foreground: root.foreground
                        background: root.background
                        popupBorder: root.border
                        accent: root.selectedText
                        fontFamily: root.fontFamily
                        onPopupOpenChanged: {
                          if (!popupOpen && root.visible && !root.modalOpen) root.focusFilter()
                        }
                        onChanged: function(val) {
                          if (root.service && root.activePrompt) {
                            root.service.setLastChoice(root.activePrompt.id, enumSlot.modelData.key, val)
                          }
                          if (enumSlot.index + 1 < enumRepeater.count) {
                            var nextEnum = enumRepeater.itemAt(enumSlot.index + 1)
                            if (nextEnum) Qt.callLater(function() { nextEnum.open() })
                          } else if (root.activeParsed.texts.length === 0) {
                            Qt.callLater(function() { root.triggerRun() })
                          } else {
                            root.focusFilter()
                          }
                        }
                      }
                    }
                  }
                }
              }

              // Clean template preview (3-4 lines, 0.72 ink, no box)
              PlainText {
                width: parent.width
                text: root.activePrompt ? PromptModel.previewTemplate(root.activePrompt.template) : ""
                color: Util.alpha(root.foreground, 0.72)
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                wrapMode: Text.Wrap
                maximumLineCount: 4
                elide: Text.ElideRight
                lineHeight: 1.38
              }

              // Single borderless context inset (fg 0.06, clamped radius)
              Rectangle {
                id: contextInset
                width: parent.width
                height: contextCol.implicitHeight + Style.space(20)
                radius: root.innerRadius
                color: Util.alpha(root.foreground, 0.06)

                readonly property string ctxSource: root.service ? root.service.effectiveContextSource : "empty"
                readonly property string ctxText: root.service ? root.service.effectiveContextText : ""
                readonly property bool canSwap: !!(root.service && root.service.capturedPrimary.length > 0 && root.service.capturedClipboard.length > 0)

                Column {
                  id: contextCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(10)
                  spacing: Style.spacing.sm

                  Item {
                    width: parent.width
                    height: sourceCaption.implicitHeight

                    PlainText {
                      id: sourceCaption
                      anchors.left: parent.left
                      anchors.right: swapHint.visible ? swapHint.left : parent.right
                      anchors.rightMargin: Style.spacing.sm
                      text: {
                        if (contextInset.ctxSource === "empty") return root.strings.t("context.empty")
                        var srcLabel = contextInset.ctxSource === "primary"
                          ? root.strings.t("context.selection")
                          : root.strings.t("context.clipboard")
                        var countStr = root.strings.tn("context.chars", contextInset.ctxText.length)
                          .arg(Commons.I18n.formatNumber(contextInset.ctxText.length))
                        return srcLabel + " · " + countStr
                      }
                      color: Util.alpha(root.foreground, 0.55)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      elide: Text.ElideRight
                    }

                    PlainText {
                      id: swapHint
                      visible: contextInset.canSwap
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      text: root.strings.t("context.swapHint")
                      color: Util.alpha(root.foreground, 0.55)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.service) root.service.toggleContextSource()
                      }
                    }
                  }

                  PlainText {
                    visible: contextInset.ctxText.length > 0
                    width: parent.width
                    text: contextInset.ctxText
                    color: Util.alpha(root.foreground, 0.72)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    lineHeight: 1.35
                  }
                }
              }
            }

            // Bottom-right actions + quiet plain hints (Clipboard.qml placement, no footer bar)
            Item {
              id: actionFooter
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              height: runButton.implicitHeight

              PlainText {
                anchors.left: parent.left
                anchors.right: runButton.left
                anchors.rightMargin: Style.spacing.lg
                anchors.verticalCenter: parent.verticalCenter
                text: {
                  var hints = [root.strings.t("picker.hintRun")]
                  if (root.filteredPrompts.length > 0) {
                    hints.push(root.filterText.length > 0
                      ? root.strings.t("picker.hintQuickRunFiltered")
                      : root.strings.t("picker.hintQuickRun"))
                  }
                  if (root.primaryEnum) hints.push(root.strings.t("picker.hintPick").arg(root.primaryEnum.label))
                  hints.push(root.strings.t("picker.hintEdit"))
                  return hints.join("   ")
                }
                color: Util.alpha(root.foreground, 0.55)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }

              Button {
                id: runButton
                enabled: !root.modalOpen && root.activePrompt !== null
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                selected: true
                text: root.strings.t("picker.run")
                foreground: root.foreground
                accent: root.selectedText
                fontFamily: root.fontFamily
                fontSize: Style.font.bodySmall
                onClicked: root.triggerRun()
              }
            }
          }
        }
      }

      // Empty / no-matches state
      Column {
        anchors.centerIn: parent
        width: parent.width - 2 * root.contentMargin
        spacing: Style.space(8)
        visible: root.filteredPrompts.length === 0

        PlainText {
          text: "󰭹"
          color: root.selectedText
          opacity: 0.75
          font.family: root.fontFamily
          font.pixelSize: Style.font.displayLarge
          anchors.horizontalCenter: parent.horizontalCenter
        }

        PlainText {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: root.filterText.length > 0
            ? root.strings.t("picker.noMatches").arg(root.filterText)
            : root.strings.t("picker.empty")
          color: Util.alpha(root.foreground, 0.72)
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          elide: Text.ElideRight
        }
      }
    }
  }
}
