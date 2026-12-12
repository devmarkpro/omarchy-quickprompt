import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "PromptModel.js" as PromptModel

Item {
  id: root

  // Injected by omarchy-shell when loaded via the overlay loader.
  property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  property var shell: null
  property var manifest: null
  property var service: null

  property bool opened: false
  // Active subview: "picker", "input", "result", "studio"
  property string activeView: "picker"
  property string pendingDirectPromptId: ""
  property var deleteTarget: null
  property bool deleteConfirmOpen: false

  // Shares Omarchy's central [menu] surface tokens (matching Clipboard.qml & Menu.qml).
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color scrim: Commons.Color.menu.scrim
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  property var selectedBorderSpec: Border.surfaceSpec("menu", "selected-border", Commons.Color.menu.selectedBorder, 0)
  readonly property int cornerRadius: Style.cornerRadius
  property string fontFamily: Style.font.menuFamily
  property int contentMargin: Style.spacing.panelPadding

  // Compact Raycast command-bar footprint (740x480) for picker/input, expanding
  // smoothly to 760x560 when streaming answers or editing prompts.
  readonly property bool expandedMode: activeView === "result" || activeView === "studio"
  property int cardWidth: Math.min(Style.space(expandedMode ? 760 : 740), panel.width - Style.gapsOut * 2)
  property int cardHeight: Math.min(Style.space(expandedMode ? 560 : 480), panel.height - Style.gapsOut * 2)

  readonly property var resolvedService: service
    || (shell && typeof shell.serviceFor === "function" ? shell.serviceFor("io.github.devmarkpro.quickprompt") : null)

  Commons.Translations {
    id: i18n
    directory: Qt.resolvedUrl("i18n")
  }

  function open(payloadJson) {
    var payload = ({})
    try { payload = JSON.parse(payloadJson || "{}") } catch (e) { payload = ({}) }
    if (payload.fontFamily) root.fontFamily = payload.fontFamily

    root.deleteConfirmOpen = false
    root.deleteTarget = null
    root.pendingDirectPromptId = payload.promptId ? String(payload.promptId) : ""

    // Re-open directly to Result view if a run is currently streaming and no direct prompt was requested.
    if (!root.pendingDirectPromptId && resolvedService && resolvedService.running) {
      root.activeView = "result"
      root.opened = true
      resultView.focusActiveControl()
      return
    }

    // If the overlay is already open and a direct prompt shortcut fires, keep the
    // previously captured window/selection instead of recapturing the overlay itself.
    if (root.opened && root.pendingDirectPromptId) {
      finishOpenAfterCapture()
      return
    }

    if (resolvedService) {
      resolvedService.prewarmDefault()
      resolvedService.captureContext()
    } else {
      finishOpenAfterCapture()
    }
  }

  function finishOpenAfterCapture() {
    root.opened = true
    if (root.pendingDirectPromptId && resolvedService) {
      var target = resolvedService.promptById(root.pendingDirectPromptId)
      root.pendingDirectPromptId = ""
      if (target) {
        var parsed = PromptModel.parsePlaceholders(target.template)
        var enumVals = {}
        for (var i = 0; i < parsed.enums.length; i++) {
          var ph = parsed.enums[i]
          enumVals[ph.key] = resolvedService.lastChoiceFor(target.id, ph.key, ph.defaultValue)
        }
        launchPrompt(target, enumVals)
        return
      }
    }
    root.activeView = "picker"
    pickerView.reset("")
  }

  function close() {
    root.deleteConfirmOpen = false
    root.deleteTarget = null
    root.opened = false
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function") {
      root.shell.hide((root.manifest && root.manifest.id) || "io.github.devmarkpro.quickprompt")
    }
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function launchPrompt(promptObj, enumOverrides) {
    if (!promptObj || !resolvedService) return
    var parsed = PromptModel.parsePlaceholders(promptObj.template)
    var ctxText = resolvedService.effectiveContextText
    var ctxSource = resolvedService.effectiveContextSource
    var needsSelection = parsed.usesSelection && ctxText.length === 0
    var needsTexts = parsed.texts.length > 0

    if (needsSelection || needsTexts) {
      inputView.prepare(promptObj, enumOverrides, needsSelection)
      root.activeView = "input"
      return
    }

    executePrompt(promptObj, enumOverrides || ({}), ctxText, ctxSource)
  }

  function executePrompt(promptObj, values, selectionText, sourceUsed) {
    if (!promptObj || !resolvedService) return
    var map = Object.assign({}, values || ({}), {
      selection: selectionText,
      clipboard: resolvedService.capturedClipboard
    })
    var rendered = PromptModel.renderTemplate(promptObj.template, map)
    root.activeView = "result"
    resolvedService.runPrompt(promptObj, rendered, selectionText, sourceUsed)
    resultView.prepare()
  }

  function openStudio(promptObj) {
    root.activeView = "studio"
    studioView.loadPrompt(promptObj)
  }

  function requestDelete(promptObj) {
    if (!promptObj) return
    root.deleteTarget = promptObj
    // Cancel focused by default (0 = Cancel, 1 = Delete) to prevent accidental deletion.
    deleteConfirm.selectedIndex = 0
    root.deleteConfirmOpen = true
    Qt.callLater(function() { confirmCatcher.forceActiveFocus() })
  }

  function cancelDelete() {
    root.deleteConfirmOpen = false
    root.deleteTarget = null
    if (root.activeView === "picker") pickerView.focusFilter()
  }

  function confirmDelete() {
    var target = root.deleteTarget
    root.deleteConfirmOpen = false
    root.deleteTarget = null
    if (target && resolvedService) {
      resolvedService.deletePrompt(target.id)
    }
    root.activeView = "picker"
    pickerView.reset("")
  }

  Connections {
    target: root.resolvedService
    function onContextCaptured() {
      root.finishOpenAfterCapture()
    }
  }

  OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "omarchy-quickprompt"

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: 0

      Behavior on width {
        enabled: !Style.reduceMotion
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }
      Behavior on height {
        enabled: !Style.reduceMotion
        NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
      }

      MouseArea { anchors.fill: parent; onClicked: {} }

      // Confirmation modal host (above active view)
      Item {
        id: confirmCatcher
        anchors.fill: parent
        z: root.deleteConfirmOpen ? 30 : -1
        visible: root.deleteConfirmOpen

        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          if (root.deleteConfirmOpen && deleteConfirm.handleKey(event)) {
            event.accepted = true
          }
        }

        ConfirmDialog {
          id: deleteConfirm
          anchors.fill: parent
          opened: root.deleteConfirmOpen
          message: root.deleteTarget
            ? i18n.t("picker.deleteConfirm").arg(PromptModel.stripMarkup(root.deleteTarget.name))
            : ""
          cancelText: i18n.t("common.cancel")
          confirmText: i18n.t("common.delete")
          background: root.background
          foreground: root.foreground
          scrim: root.scrim
          selectedBackground: root.selectedBackground
          selectedText: root.selectedText
          fontFamily: root.fontFamily
          cornerRadius: root.cornerRadius
          onCanceled: root.cancelDelete()
          onConfirmed: root.confirmDelete()
        }
      }

      // Main content stage (opacity-only 120ms crossfade between views)
      Item {
        id: stage
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset

        Keys.onPressed: function(event) {
          if (root.deleteConfirmOpen) return
          if (event.key === Qt.Key_Escape) {
            if (root.activeView === "studio") studioView.handleEscape()
            else if (root.activeView === "input") inputView.handleEscape()
            else if (root.activeView === "result") resultView.handleEscape()
            else pickerView.handleEscape()
            event.accepted = true
          }
        }

        PickerView {
          id: pickerView
          anchors.fill: parent
          visible: root.activeView === "picker" || opacity > 0
          opacity: root.activeView === "picker" ? 1 : 0
          enabled: root.activeView === "picker" && !root.deleteConfirmOpen
          service: root.resolvedService
          strings: i18n
          background: root.background
          foreground: root.foreground
          border: root.border
          selectedBackground: root.selectedBackground
          selectedText: root.selectedText
          selectedBorderSpec: root.selectedBorderSpec
          fontFamily: root.fontFamily
          cornerRadius: root.cornerRadius
          modalOpen: root.deleteConfirmOpen
          onRunRequested: function(p, enumOverrides) { root.launchPrompt(p, enumOverrides) }
          onNewRequested: root.openStudio(null)
          onEditRequested: function(p) { root.openStudio(p) }
          onDeleteRequested: function(p) { root.requestDelete(p) }
          onCloseRequested: root.dismiss()

          Behavior on opacity {
            NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }
        }

        InputView {
          id: inputView
          anchors.fill: parent
          anchors.margins: root.contentMargin
          visible: root.activeView === "input" || opacity > 0
          opacity: root.activeView === "input" ? 1 : 0
          enabled: root.activeView === "input" && !root.deleteConfirmOpen
          service: root.resolvedService
          strings: i18n
          background: root.background
          foreground: root.foreground
          border: root.border
          selectedText: root.selectedText
          fontFamily: root.fontFamily
          onBackRequested: {
            root.activeView = "picker"
            pickerView.focusFilter()
          }
          onSubmitRequested: function(p, vals, manualSel) {
            var useText = inputView.needsManualSelection ? manualSel : (root.resolvedService ? root.resolvedService.effectiveContextText : "")
            var useSrc = inputView.needsManualSelection ? "manual" : (root.resolvedService ? root.resolvedService.effectiveContextSource : "empty")
            root.executePrompt(p, vals, useText, useSrc)
          }

          Behavior on opacity {
            NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }
        }

        ResultView {
          id: resultView
          anchors.fill: parent
          visible: root.activeView === "result" || opacity > 0
          opacity: root.activeView === "result" ? 1 : 0
          enabled: root.activeView === "result" && !root.deleteConfirmOpen
          service: root.resolvedService
          strings: i18n
          background: root.background
          foreground: root.foreground
          border: root.border
          selectedBackground: root.selectedBackground
          selectedText: root.selectedText
          fontFamily: root.fontFamily
          onBackRequested: {
            root.activeView = "picker"
            pickerView.focusFilter()
          }
          onCloseRequested: root.dismiss()

          Behavior on opacity {
            NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }
        }

        StudioView {
          id: studioView
          anchors.fill: parent
          anchors.margins: root.contentMargin
          visible: root.activeView === "studio" || opacity > 0
          opacity: root.activeView === "studio" ? 1 : 0
          enabled: root.activeView === "studio" && !root.deleteConfirmOpen
          service: root.resolvedService
          strings: i18n
          background: root.background
          foreground: root.foreground
          border: root.border
          selectedText: root.selectedText
          fontFamily: root.fontFamily
          modalOpen: root.deleteConfirmOpen
          onBackRequested: {
            root.activeView = "picker"
            pickerView.focusFilter()
          }
          onSaved: function(savedPrompt) {
            root.activeView = "picker"
            pickerView.reset(savedPrompt ? savedPrompt.id : "")
          }
          onDeleteRequested: function(p) { root.requestDelete(p) }

          Behavior on opacity {
            NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic }
          }
        }
      }
    }
  }
}
