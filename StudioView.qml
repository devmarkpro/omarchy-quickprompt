import QtQuick
import QtQuick.Controls as QQC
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
  property color selectedText: Commons.Color.menu.selectedText
  property string fontFamily: Style.font.menuFamily
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(6))
  property int headerHeight: Math.max(Style.space(34), Style.font.title + Style.spacing.controlPaddingY * 2)
  property int contentSpacing: Style.spacing.md
  property bool modalOpen: false

  property bool editingExisting: false
  property string promptId: ""
  property string selectedAgent: ""
  property string selectedModel: ""
  property bool systemExpanded: false
  property bool recordingShortcut: false
  property string validationError: ""
  property bool bindCopiedFlash: false

  signal backRequested()
  signal saved(var promptObj)
  signal deleteRequested(var promptObj)

  readonly property string effectiveAgentId: selectedAgent || (service ? service.defaultAgent : "agy")
  readonly property bool anyPopupOpen: agentDropdown.popupOpen || modelDropdown.popupOpen

  readonly property var agentOptions: {
    var defId = service ? service.defaultAgent : "agy"
    var list = service && Array.isArray(service.installedAgents) ? service.installedAgents : []
    var defName = PromptModel.agentDisplayName(defId, list)
    var opts = [{ value: "", label: strings.t("studio.agentFollowDefault").arg(defName) }]
    for (var i = 0; i < list.length; i++) {
      opts.push({ value: list[i].id, label: list[i].name })
    }
    return opts
  }

  readonly property var modelOptions: {
    var opts = [{ value: "", label: strings.t("studio.modelDefault") }]
    var list = service ? service.modelsFor(effectiveAgentId) : []
    var hasSelected = selectedModel === ""
    for (var i = 0; i < list.length; i++) {
      var id = String(list[i].id || "")
      var name = String(list[i].name || id)
      if (id === selectedModel) hasSelected = true
      opts.push({ value: id, label: name, description: name !== id ? id : "" })
    }
    if (!hasSelected && selectedModel) {
      opts.splice(1, 0, { value: selectedModel, label: selectedModel })
    }
    return opts
  }

  readonly property bool modelsRefreshing: !!(service && service.isRefreshingModels(effectiveAgentId))

  function loadPrompt(promptObj) {
    validationError = ""
    bindCopiedFlash = false
    recordingShortcut = false
    if (promptObj) {
      editingExisting = true
      promptId = String(promptObj.id || "")
      nameField.text = String(promptObj.name || "")
      iconField.text = String(promptObj.icon || "󰭹")
      selectedAgent = String(promptObj.agent || "")
      selectedModel = String(promptObj.model || "")
      shortcutField.text = PromptModel.formatShortcutDisplay(promptObj.shortcut)
      templateArea.text = String(promptObj.template || "")
      systemArea.text = String(promptObj.system || "")
      systemExpanded = systemArea.text.trim().length > 0
    } else {
      editingExisting = false
      promptId = ""
      nameField.text = ""
      iconField.text = "󰭹"
      selectedAgent = ""
      selectedModel = ""
      shortcutField.text = ""
      templateArea.text = "{selection}"
      systemArea.text = ""
      systemExpanded = false
    }
    if (service) {
      service.requestAgents()
      service.requestModels(effectiveAgentId, false)
    }
    Qt.callLater(function() { nameField.forceActiveFocus() })
  }

  function startRecordingShortcut() {
    validationError = ""
    recordingShortcut = true
    Qt.callLater(function() { shortcutRecorder.forceActiveFocus() })
  }

  function stopRecordingShortcut() {
    recordingShortcut = false
    Qt.callLater(function() { shortcutField.forceActiveFocus() })
  }

  function handleEscape() {
    if (recordingShortcut) { stopRecordingShortcut(); return true }
    if (agentDropdown.popupOpen) { agentDropdown.close(); return true }
    if (modelDropdown.popupOpen) { modelDropdown.close(); return true }
    backRequested()
    return true
  }

  function attemptSave() {
    recordingShortcut = false
    var name = nameField.text.trim()
    var tpl = templateArea.text.trim()
    var rawShortcut = shortcutField.text.trim()
    var normShortcut = PromptModel.normalizeShortcut(rawShortcut)
    if (!name) {
      validationError = strings.t("studio.validationName")
      nameField.forceActiveFocus()
      return
    }
    if (!tpl) {
      validationError = strings.t("studio.validationTemplate")
      templateArea.forceActiveFocus()
      return
    }
    if (rawShortcut.length > 0 && normShortcut === null) {
      validationError = strings.t("studio.validationShortcut")
      shortcutField.forceActiveFocus()
      return
    }
    if (normShortcut && service) {
      var conflict = service.findPromptByShortcut(normShortcut, editingExisting ? promptId : "")
      if (conflict) {
        validationError = strings.t("studio.validationShortcutDuplicate").arg(PromptModel.stripMarkup(conflict.name))
        shortcutField.forceActiveFocus()
        return
      }
    }
    validationError = ""
    var obj = {
      id: editingExisting ? promptId : "",
      name: name,
      icon: iconField.text.trim() || "󰭹",
      agent: selectedAgent,
      model: selectedModel,
      shortcut: normShortcut || "",
      template: templateArea.text,
      system: systemArea.text.trim()
    }
    if (service) {
      var persisted = service.savePrompt(obj)
      if (persisted) saved(persisted)
    }
  }

  function copyKeybind() {
    if (!service) return
    var tempObj = {
      id: editingExisting && promptId ? promptId : PromptModel.slugify(nameField.text.trim()),
      name: nameField.text.trim() || "Prompt",
      shortcut: shortcutField.text.trim()
    }
    service.copyText(PromptModel.hyprBindSnippet(tempObj))
    bindCopiedFlash = true
    copyFlashTimer.restart()
  }

  Timer {
    id: copyFlashTimer
    interval: 1600
    repeat: false
    onTriggered: root.bindCopiedFlash = false
  }

  // Fallback key handler when focus sits on a button, dropdown, or the form surface.
  Keys.onPressed: function(event) {
    if (root.modalOpen || root.recordingShortcut) return
    if (event.key === Qt.Key_Escape) {
      root.handleEscape()
      event.accepted = true
    } else if ((event.modifiers & Qt.ControlModifier)
        && (event.key === Qt.Key_S || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
      root.attemptSave()
      event.accepted = true
    }
  }

  Column {
    anchors.fill: parent
    spacing: root.contentSpacing

    // Header: muted "Prompts /" + New/Edit Prompt + Copy bind + Delete
    Item {
      width: parent.width
      height: root.headerHeight

      Row {
        anchors.left: parent.left
        anchors.right: headerActions.left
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
            onClicked: root.backRequested()
          }
        }

        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: root.editingExisting ? root.strings.t("studio.editTitle") : root.strings.t("studio.newTitle")
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
        }
      }

      Row {
        id: headerActions
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.spacing.sm

        PlainText {
          visible: root.bindCopiedFlash
          anchors.verticalCenter: parent.verticalCenter
          text: root.strings.t("studio.bindCopied")
          color: root.selectedText
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        PanelActionButton {
          id: copyBindBtn
          enabled: !root.modalOpen
          focusable: true
          iconText: "󰌌"
          tooltipText: root.strings.t("studio.copyBind")
          foreground: Util.alpha(root.foreground, 0.55)
          hoverColor: root.selectedText
          fontFamily: root.fontFamily
          onClicked: root.copyKeybind()
        }

        PanelActionButton {
          id: deleteBtn
          visible: root.editingExisting
          enabled: !root.modalOpen
          focusable: true
          iconText: "󰆴"
          tooltipText: root.strings.t("studio.delete")
          foreground: Util.alpha(root.foreground, 0.55)
          hoverColor: Commons.Color.urgent
          fontFamily: root.fontFamily
          onClicked: root.deleteRequested({ id: root.promptId, name: nameField.text.trim() })
        }
      }
    }

    Rectangle {
      width: parent.width
      height: Style.normalBorderWidth
      color: Util.alpha(root.border, 0.28)
    }

    // Compact 5-field form
    Item {
      width: parent.width
      height: parent.height - root.headerHeight - root.contentSpacing * 2 - Style.normalBorderWidth

      Flickable {
        id: studioFlick
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: studioBottom.top
        anchors.bottomMargin: Style.spacing.lg
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: studioCol.implicitHeight + Style.spacing.lg

        WheelHandler {
          acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
          target: null
          onWheel: function(event) { Util.wheelScroll(studioFlick, event, Style.space(48)) }
        }

        Column {
          id: studioCol
          width: parent.width
          topPadding: Style.spacing.sm
          spacing: Style.spacing.xl

          // Field 1: Name + Icon
          Row {
            width: parent.width
            spacing: Style.spacing.lg

            Column {
              width: parent.width - iconCol.width - Style.spacing.lg
              spacing: Style.spacing.xs

              SectionLabel {
                text: root.strings.t("studio.name")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              TextField {
                id: nameField
                width: parent.width
                foreground: root.foreground
                accent: root.selectedText
                font.family: root.fontFamily
                placeholderText: root.strings.t("studio.namePlaceholder")
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) { root.handleEscape(); event.accepted = true }
                  else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_S || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                    root.attemptSave(); event.accepted = true
                  }
                }
              }
            }

            Column {
              id: iconCol
              width: Style.space(92)
              spacing: Style.spacing.xs

              SectionLabel {
                text: root.strings.t("studio.icon")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              TextField {
                id: iconField
                width: parent.width
                foreground: root.foreground
                accent: root.selectedText
                font.family: root.fontFamily
                horizontalAlignment: TextInput.AlignHCenter
                maximumLength: 8
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) { root.handleEscape(); event.accepted = true }
                  else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_S || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                    root.attemptSave(); event.accepted = true
                  }
                }
              }
            }
          }

          // Fields 2 & 3: Agent -> Dynamic Model loading
          Row {
            width: parent.width
            spacing: Style.spacing.lg

            Column {
              width: Math.floor((parent.width - Style.spacing.lg) * 0.44)
              spacing: Style.spacing.xs

              Item {
                width: parent.width
                height: Math.max(agentLabel.implicitHeight, Style.space(18))

                Row {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.spacing.sm

                  AgentMark {
                    anchors.verticalCenter: parent.verticalCenter
                    logoId: PromptModel.agentLogoId(root.effectiveAgentId, root.service ? root.service.installedAgents : [])
                    markSize: Style.space(12)
                    inkColor: root.foreground
                  }

                  SectionLabel {
                    id: agentLabel
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.strings.t("studio.agent")
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                  }
                }
              }

              Dropdown {
                id: agentDropdown
                width: parent.width
                showLabel: false
                options: root.agentOptions
                value: root.selectedAgent
                foreground: root.foreground
                background: root.background
                popupBorder: root.border
                accent: root.selectedText
                fontFamily: root.fontFamily
                onChanged: function(val) {
                  if (val === root.selectedAgent) return
                  root.selectedAgent = val
                  root.selectedModel = ""
                  if (root.service) root.service.requestModels(root.effectiveAgentId, false)
                }
              }
            }

            Column {
              width: parent.width - Math.floor((parent.width - Style.spacing.lg) * 0.44) - Style.spacing.lg
              spacing: Style.spacing.xs

              Item {
                width: parent.width
                height: Math.max(modelLabel.implicitHeight, Style.space(18))

                SectionLabel {
                  id: modelLabel
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.strings.t("studio.model")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }

                PlainText {
                  visible: root.modelsRefreshing
                  anchors.right: refreshModelsBtn.left
                  anchors.rightMargin: Style.spacing.xs
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.strings.t("studio.modelRefreshing")
                  color: Util.alpha(root.foreground, 0.55)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                PanelActionButton {
                  id: refreshModelsBtn
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  focusable: true
                  iconText: "󰑐"
                  tooltipText: root.strings.t("studio.refreshModels")
                  foreground: Util.alpha(root.foreground, 0.55)
                  hoverColor: root.selectedText
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  onClicked: if (root.service) root.service.requestModels(root.effectiveAgentId, true)
                }
              }

              SearchableDropdown {
                id: modelDropdown
                width: parent.width
                showLabel: false
                options: root.modelOptions
                value: root.selectedModel
                foreground: root.foreground
                background: root.background
                popupBorder: root.border
                accent: root.selectedText
                fontFamily: root.fontFamily
                onChanged: function(val) { root.selectedModel = val }
              }
            }
          }

          // Field 4: Global Hyprland shortcut (record or type directly)
          Column {
            width: parent.width
            spacing: Style.spacing.xs

            Item {
              width: parent.width
              height: shortcutLabel.implicitHeight

              SectionLabel {
                id: shortcutLabel
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.strings.t("studio.shortcut")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              PlainText {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: root.strings.t("studio.shortcutHint")
                color: Util.alpha(root.foreground, 0.55)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Row {
              width: parent.width
              spacing: Style.spacing.sm

              Item {
                width: parent.width - recordShortcutBtn.implicitWidth - Style.spacing.sm
                  - (clearShortcutBtn.visible ? (clearShortcutBtn.implicitWidth + Style.spacing.sm) : 0)
                height: shortcutField.implicitHeight

                TextField {
                  id: shortcutField
                  anchors.fill: parent
                  enabled: !root.recordingShortcut
                  foreground: root.foreground
                  accent: root.selectedText
                  font.family: root.fontFamily
                  placeholderText: root.recordingShortcut
                    ? root.strings.t("studio.shortcutRecording")
                    : root.strings.t("studio.shortcutPlaceholder")
                  Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Escape) { root.handleEscape(); event.accepted = true }
                    else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_S || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                      root.attemptSave(); event.accepted = true
                    }
                  }
                }

                Item {
                  id: shortcutRecorder
                  anchors.fill: parent
                  visible: root.recordingShortcut
                  focus: root.recordingShortcut

                  Keys.onPressed: function(event) {
                    if (!root.recordingShortcut) return
                    event.accepted = true
                    if (event.key === Qt.Key_Escape && event.modifiers === Qt.NoModifier) {
                      root.stopRecordingShortcut()
                      return
                    }
                    if ((event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete) && event.modifiers === Qt.NoModifier) {
                      shortcutField.text = ""
                      root.validationError = ""
                      root.stopRecordingShortcut()
                      return
                    }
                    var captured = PromptModel.shortcutFromQtEvent(event.key, event.modifiers)
                    if (captured === "") return
                    if (captured === null) {
                      root.validationError = root.strings.t("studio.validationShortcutModifier")
                      return
                    }
                    shortcutField.text = PromptModel.formatShortcutDisplay(captured)
                    root.validationError = ""
                    root.stopRecordingShortcut()
                  }
                }
              }

              Button {
                id: recordShortcutBtn
                anchors.verticalCenter: parent.verticalCenter
                focusable: true
                selected: root.recordingShortcut
                text: root.recordingShortcut
                  ? root.strings.t("studio.shortcutRecording")
                  : root.strings.t("studio.shortcutRecord")
                foreground: root.foreground
                accent: root.selectedText
                fontFamily: root.fontFamily
                fontSize: Style.font.bodySmall
                onClicked: {
                  if (root.recordingShortcut) root.stopRecordingShortcut()
                  else root.startRecordingShortcut()
                }
              }

              PanelActionButton {
                id: clearShortcutBtn
                visible: shortcutField.text.length > 0 && !root.recordingShortcut
                anchors.verticalCenter: parent.verticalCenter
                focusable: true
                iconText: "✕"
                tooltipText: root.strings.t("studio.shortcutClear")
                foreground: Util.alpha(root.foreground, 0.55)
                hoverColor: Commons.Color.urgent
                fontFamily: root.fontFamily
                onClicked: {
                  shortcutField.text = ""
                  root.validationError = ""
                }
              }
            }
          }

          // Field 5: Prompt template (inline {var:a|b|c} syntax, Tab moves focus)
          Column {
            width: parent.width
            spacing: Style.spacing.xs

            SectionLabel {
              text: root.strings.t("studio.template")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Rectangle {
              width: parent.width
              height: Style.space(116)
              radius: root.innerRadius
              color: Util.alpha(root.foreground, 0.06)

              QQC.ScrollView {
                anchors.fill: parent
                anchors.margins: Style.space(10)
                clip: true

                QQC.TextArea {
                  id: templateArea
                  wrapMode: TextEdit.Wrap
                  color: root.foreground
                  selectionColor: Style.selectionFillFor(root.foreground, root.selectedText)
                  selectedTextColor: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  background: null
                  padding: 0
                  activeFocusOnTab: true
                  Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Escape) {
                      root.handleEscape()
                      event.accepted = true
                    } else if (event.key === Qt.Key_Tab) {
                      var nextCtrl = templateArea.nextItemInFocusChain(true)
                      if (nextCtrl) nextCtrl.forceActiveFocus(Qt.TabFocusReason)
                      event.accepted = true
                    } else if (event.key === Qt.Key_Backtab) {
                      var prevCtrl = templateArea.nextItemInFocusChain(false)
                      if (prevCtrl) prevCtrl.forceActiveFocus(Qt.BacktabFocusReason)
                      event.accepted = true
                    } else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_S || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                      root.attemptSave()
                      event.accepted = true
                    }
                  }
                }
              }
            }

            PlainText {
              width: parent.width
              text: root.strings.t("studio.templateHint")
              color: Util.alpha(root.foreground, 0.55)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }
          }

          // Field 6: Optional System instruction override (keyboard-focusable disclosure)
          Column {
            width: parent.width
            spacing: Style.spacing.sm

            Button {
              id: systemDisclosureBtn
              focusable: true
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xxs
              text: (root.systemExpanded ? "▾ " : "▸ ") + root.strings.t("studio.systemDisclosure")
              foreground: Util.alpha(root.foreground, 0.72)
              accent: root.selectedText
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              onClicked: root.systemExpanded = !root.systemExpanded
            }

            Rectangle {
              visible: root.systemExpanded
              width: parent.width
              height: Style.space(76)
              radius: root.innerRadius
              color: Util.alpha(root.foreground, 0.06)

              QQC.ScrollView {
                anchors.fill: parent
                anchors.margins: Style.space(10)
                clip: true

                QQC.TextArea {
                  id: systemArea
                  wrapMode: TextEdit.Wrap
                  color: root.foreground
                  selectionColor: Style.selectionFillFor(root.foreground, root.selectedText)
                  selectedTextColor: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  placeholderText: root.strings.t("studio.systemPlaceholder")
                  placeholderTextColor: Util.alpha(root.foreground, 0.55)
                  background: null
                  padding: 0
                  activeFocusOnTab: true
                  Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Escape) {
                      root.handleEscape()
                      event.accepted = true
                    } else if (event.key === Qt.Key_Tab) {
                      var nextCtrl = systemArea.nextItemInFocusChain(true)
                      if (nextCtrl) nextCtrl.forceActiveFocus(Qt.TabFocusReason)
                      event.accepted = true
                    } else if (event.key === Qt.Key_Backtab) {
                      var prevCtrl = systemArea.nextItemInFocusChain(false)
                      if (prevCtrl) prevCtrl.forceActiveFocus(Qt.BacktabFocusReason)
                      event.accepted = true
                    } else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_S || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                      root.attemptSave()
                      event.accepted = true
                    }
                  }
                }
              }
            }
          }
        }
      }

      // Bottom-right actions + validation error
      Item {
        id: studioBottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: saveButton.implicitHeight

        PlainText {
          anchors.left: parent.left
          anchors.right: studioBtns.left
          anchors.rightMargin: Style.spacing.lg
          anchors.verticalCenter: parent.verticalCenter
          readonly property string errorMsg: root.validationError || (root.service ? root.service.bindingsError : "")
          text: errorMsg || root.strings.t("studio.hintSave")
          color: errorMsg ? Commons.Color.urgent : Util.alpha(root.foreground, 0.55)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }

        Row {
          id: studioBtns
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.sm

          Button {
            id: cancelButton
            focusable: true
            text: root.strings.t("studio.cancel")
            foreground: root.foreground
            accent: root.selectedText
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            onClicked: root.backRequested()
          }

          Button {
            id: saveButton
            selected: true
            focusable: true
            text: root.strings.t("studio.save")
            foreground: root.foreground
            accent: root.selectedText
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            onClicked: root.attemptSave()
          }
        }
      }
    }
  }
}
