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

  property var promptObj: null
  property var enumOverrides: ({})
  property bool needsManualSelection: false
  property var textFields: []
  property var valuesMap: ({})
  property string manualSelectionText: ""

  signal backRequested()
  signal submitRequested(var promptObj, var values, string manualSelection)

  function prepare(prompt, overrides, requireSelection) {
    promptObj = prompt
    enumOverrides = overrides || ({})
    needsManualSelection = !!requireSelection
    manualSelectionText = ""

    var parsed = prompt ? PromptModel.parsePlaceholders(prompt.template) : ({ texts: [] })
    textFields = parsed.texts || []
    var initVals = {}
    for (var i = 0; i < textFields.length; i++) {
      initVals[textFields[i].key] = ""
    }
    valuesMap = initVals
    selectionArea.text = ""

    Qt.callLater(function() {
      if (textRepeater.count > 0) {
        var first = textRepeater.itemAt(0)
        if (first && first.inputItem) first.inputItem.forceActiveFocus()
      } else if (root.needsManualSelection) {
        selectionArea.forceActiveFocus()
      }
    })
  }

  function submit() {
    if (!promptObj) return
    var merged = Object.assign({}, enumOverrides, valuesMap)
    submitRequested(promptObj, merged, selectionArea.text)
  }

  function handleEscape() {
    backRequested()
    return true
  }

  Keys.onPressed: function(event) {
    if (event.key === Qt.Key_Escape) {
      root.handleEscape()
      event.accepted = true
    } else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
      root.submit()
      event.accepted = true
    }
  }

  Column {
    anchors.fill: parent
    spacing: root.contentSpacing

    // Header: muted "Prompts /" prefix + prompt title + agent mark
    Item {
      width: parent.width
      height: root.headerHeight

      Row {
        anchors.left: parent.left
        anchors.right: agentMeta.left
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
          text: root.promptObj ? root.promptObj.name : ""
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
          elide: Text.ElideRight
        }
      }

      Row {
        id: agentMeta
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.spacing.md

        readonly property string agentId: root.service && root.promptObj ? root.service.resolvedAgentFor(root.promptObj) : ""

        AgentMark {
          anchors.verticalCenter: parent.verticalCenter
          logoId: PromptModel.agentLogoId(parent.agentId, root.service ? root.service.installedAgents : [])
          markSize: Style.space(13)
          inkColor: root.foreground
        }

        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: PromptModel.agentDisplayName(parent.agentId, root.service ? root.service.installedAgents : [])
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

    // Centered focused input sheet
    Item {
      width: parent.width
      height: parent.height - root.headerHeight - root.contentSpacing * 2 - Style.normalBorderWidth

      Flickable {
        id: inputFlick
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: bottomRow.top
        anchors.bottomMargin: Style.spacing.lg
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: formCol.implicitHeight

        Column {
          id: formCol
          width: Math.min(parent.width, Style.space(560))
          anchors.horizontalCenter: parent.horizontalCenter
          topPadding: Style.spacing.xl
          spacing: Style.spacing.xxl

          // Context preview inset when selection/clipboard already exists
          Rectangle {
            visible: !root.needsManualSelection && root.service && root.service.effectiveContextText.length > 0
            width: parent.width
            height: ctxPreviewCol.implicitHeight + Style.space(20)
            radius: root.innerRadius
            color: Util.alpha(root.foreground, 0.06)

            Column {
              id: ctxPreviewCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(10)
              spacing: Style.spacing.xs

              SectionLabel {
                text: {
                  if (!root.service) return ""
                  var src = root.service.effectiveContextSource === "primary"
                    ? root.strings.t("context.selection")
                    : root.strings.t("context.clipboard")
                  var len = root.service.effectiveContextText.length
                  return src + " · " + root.strings.tn("context.chars", len).arg(Commons.I18n.formatNumber(len))
                }
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              PlainText {
                width: parent.width
                text: root.service ? root.service.effectiveContextText : ""
                color: Util.alpha(root.foreground, 0.72)
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                lineHeight: 1.35
              }
            }
          }

          // Free-text custom placeholders
          Repeater {
            id: textRepeater
            model: root.textFields

            Column {
              id: fieldWrap
              required property int index
              required property var modelData
              readonly property alias inputItem: fieldInput

              width: parent.width
              spacing: Style.spacing.sm

              SectionLabel {
                text: fieldWrap.modelData.label
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              TextField {
                id: fieldInput
                width: parent.width
                foreground: root.foreground
                accent: root.selectedText
                font.family: root.fontFamily
                placeholderText: root.strings.t("input.fieldPlaceholder").arg(fieldWrap.modelData.label.toLowerCase())
                onTextChanged: {
                  var next = Object.assign({}, root.valuesMap)
                  next[fieldWrap.modelData.key] = text
                  root.valuesMap = next
                }
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) {
                    root.backRequested()
                    event.accepted = true
                  } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    var isCtrl = !!(event.modifiers & Qt.ControlModifier)
                    if (isCtrl || (!root.needsManualSelection && fieldWrap.index === textRepeater.count - 1)) {
                      root.submit()
                    } else if (fieldWrap.index + 1 < textRepeater.count) {
                      var nextItem = textRepeater.itemAt(fieldWrap.index + 1)
                      if (nextItem && nextItem.inputItem) nextItem.inputItem.forceActiveFocus()
                    } else if (root.needsManualSelection) {
                      selectionArea.forceActiveFocus()
                    }
                    event.accepted = true
                  }
                }
              }
            }
          }

          // Multiline manual selection box (only if prompt needs {selection} and nothing was captured)
          Column {
            visible: root.needsManualSelection
            width: parent.width
            spacing: Style.spacing.sm

            SectionLabel {
              text: root.strings.t("input.selectionLabel")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Rectangle {
              width: parent.width
              height: Style.space(180)
              radius: root.innerRadius
              color: Util.alpha(root.foreground, 0.06)

              QQC.ScrollView {
                anchors.fill: parent
                anchors.margins: Style.space(10)
                clip: true

                QQC.TextArea {
                  id: selectionArea
                  wrapMode: TextEdit.Wrap
                  color: root.foreground
                  selectionColor: Style.selectionFillFor(root.foreground, root.selectedText)
                  selectedTextColor: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  placeholderText: root.strings.t("input.selectionPlaceholder")
                  placeholderTextColor: Util.alpha(root.foreground, 0.55)
                  background: null
                  padding: 0
                  activeFocusOnTab: true
                  Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Escape) {
                      root.backRequested()
                      event.accepted = true
                    } else if (event.key === Qt.Key_Tab) {
                      var nextCtrl = selectionArea.nextItemInFocusChain(true)
                      if (nextCtrl) nextCtrl.forceActiveFocus(Qt.TabFocusReason)
                      event.accepted = true
                    } else if (event.key === Qt.Key_Backtab) {
                      var prevCtrl = selectionArea.nextItemInFocusChain(false)
                      if (prevCtrl) prevCtrl.forceActiveFocus(Qt.BacktabFocusReason)
                      event.accepted = true
                    } else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                      root.submit()
                      event.accepted = true
                    }
                  }
                }
              }
            }
          }
        }
      }

      // Bottom-right actions
      Item {
        id: bottomRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: runBtn.implicitHeight

        PlainText {
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          text: root.needsManualSelection
            ? root.strings.t("input.hintMultilineSubmit")
            : root.strings.t("input.hintSubmit")
          color: Util.alpha(root.foreground, 0.55)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        Row {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.sm

          Button {
            id: backBtn
            focusable: true
            text: root.strings.t("input.back")
            foreground: root.foreground
            accent: root.selectedText
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            onClicked: root.backRequested()
          }

          Button {
            id: runBtn
            focusable: true
            selected: true
            text: root.strings.t("picker.run")
            foreground: root.foreground
            accent: root.selectedText
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            onClicked: root.submit()
          }
        }
      }
    }
  }
}
