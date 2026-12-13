import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Markdown.js" as Markdown

// Theme-aware block Markdown renderer for QuickPrompt streaming and final output.
// Contiguous prose blocks (headings, paragraphs, lists) render in a unified
// SafeMarkdownText (read-only TextEdit) so users can drag-select seamlessly
// across them, while code blocks, blockquotes, and tables remain distinct cards
// with selectable text and one-click code copy.
Column {
  id: root

  property string sourceText: ""
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property color accent: Commons.Color.menu.selectedText
  property string fontFamily: Style.font.menuFamily
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(6))
  property Item keyHandler: null

  property var activeSelectionEditor: null
  readonly property string selectedText: (activeSelectionEditor && activeSelectionEditor.selectedText && activeSelectionEditor.selectedText.length > 0)
    ? String(activeSelectionEditor.selectedText).replace(/\u2029|\u2028/g, "\n")
    : ""
  readonly property bool hasSelection: selectedText.length > 0

  signal selectionActivated(var editor)
  signal copySnippetRequested(string text)

  function registerSelection(editor) {
    if (activeSelectionEditor && activeSelectionEditor !== editor) {
      try { activeSelectionEditor.deselect() } catch (e) {}
    }
    activeSelectionEditor = editor || null
    if (editor) selectionActivated(editor)
  }

  function clearSelection() {
    if (activeSelectionEditor) {
      try { activeSelectionEditor.deselect() } catch (e) {}
      activeSelectionEditor = null
    }
  }

  onSourceTextChanged: {
    // Drop stale editor reference if blocks rebuild during streaming/regeneration.
    if (activeSelectionEditor && !activeSelectionEditor.selectedText) {
      activeSelectionEditor = null
    }
  }

  readonly property var blocks: Markdown.groupBlocksForRender(Markdown.parseBlocks(sourceText))

  spacing: Style.spacing.md

  Repeater {
    model: root.blocks

    Item {
      id: blockWrap
      required property var modelData

      readonly property string kind: modelData ? String(modelData.type || "prose") : "prose"

      width: root.width
      height: blockLoader.item ? blockLoader.item.implicitHeight : 0

      Loader {
        id: blockLoader
        width: parent.width
        sourceComponent: {
          if (blockWrap.kind === "code") return codeComp
          if (blockWrap.kind === "blockquote") return quoteComp
          if (blockWrap.kind === "table") return tableComp
          if (blockWrap.kind === "hr") return hrComp
          return proseComp
        }
      }

      Binding {
        target: blockLoader.item
        property: "block"
        value: blockWrap.modelData
        when: blockLoader.item !== null
      }
    }
  }

  Component {
    id: proseComp
    SafeMarkdownText {
      property var block: ({ blocks: [] })
      width: parent ? parent.width : 0
      richHtml: Markdown.renderProseBlocksHtml(block ? (block.blocks || []) : [], {
        codeColor: String(root.accent),
        accentColor: String(root.accent),
        monoFamily: Style.font.family,
        mutedColor: String(Util.alpha(root.foreground, 0.65)),
        bodySize: Style.font.subtitle,
        h1Size: Style.font.heading,
        h2Size: Style.font.title,
        h3Size: Style.font.subtitle
      })
      color: root.foreground
      codeColor: root.accent
      accentColor: root.accent
      font.family: root.fontFamily
      font.pixelSize: Style.font.subtitle
      keyHandler: root.keyHandler
      onSelectionActivated: function(ed) { root.registerSelection(ed) }
    }
  }

  Component {
    id: codeComp
    Rectangle {
      id: codeBox
      property var block: ({ lang: "", text: "" })
      property bool justCopied: false
      width: parent ? parent.width : 0
      implicitHeight: codeCol.implicitHeight + Style.space(18)
      radius: root.innerRadius
      color: Util.alpha(root.foreground, 0.06)

      Timer {
        id: copiedResetTimer
        interval: 1400
        repeat: false
        onTriggered: codeBox.justCopied = false
      }

      Column {
        id: codeCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(9)
        spacing: Style.spacing.xs

        Item {
          width: parent.width
          height: Style.space(20)

          PlainText {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            visible: !!(codeBox.block && codeBox.block.lang)
            text: codeBox.block ? String(codeBox.block.lang || "") : ""
            color: Util.alpha(root.foreground, 0.55)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Rectangle {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: Style.space(20)
            width: codeCopyLabel.implicitWidth + Style.space(12)
            radius: Style.space(4)
            color: codeBox.justCopied
              ? Util.alpha(root.accent, 0.20)
              : (codeCopyMouse.containsMouse ? Util.alpha(root.foreground, 0.14) : Util.alpha(root.foreground, 0.06))

            PlainText {
              id: codeCopyLabel
              anchors.centerIn: parent
              text: codeBox.justCopied ? "✓ Copied" : "Copy"
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              color: codeBox.justCopied ? root.accent : Util.alpha(root.foreground, 0.72)
            }

            MouseArea {
              id: codeCopyMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                var txt = codeBox.block ? String(codeBox.block.text || "") : ""
                if (txt.length > 0) {
                  root.copySnippetRequested(txt)
                  codeBox.justCopied = true
                  copiedResetTimer.restart()
                }
              }
            }
          }
        }

        TextEdit {
          id: codeEdit
          width: parent.width
          readOnly: true
          selectByMouse: true
          selectByKeyboard: true
          persistentSelection: true
          cursorVisible: false
          activeFocusOnTab: false
          textFormat: TextEdit.PlainText
          text: codeBox.block ? String(codeBox.block.text || "") : ""
          color: root.foreground
          selectionColor: Util.alpha(root.accent, 0.30)
          selectedTextColor: root.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          wrapMode: TextEdit.WrapAnywhere

          Keys.priority: Keys.BeforeItem
          Keys.forwardTo: root.keyHandler ? [root.keyHandler] : []

          onSelectedTextChanged: {
            if (selectedText.length > 0) root.registerSelection(codeEdit)
          }

          HoverHandler {
            cursorShape: Qt.IBeamCursor
          }
        }
      }
    }
  }

  Component {
    id: quoteComp
    Item {
      id: quoteBox
      property var block: ({ text: "" })
      width: parent ? parent.width : 0
      implicitHeight: quoteText.implicitHeight + Style.space(4)

      Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: Style.space(2)
        radius: width / 2
        color: Util.alpha(root.accent, 0.55)
      }

      SafeMarkdownText {
        id: quoteText
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        rawText: quoteBox.block ? String(quoteBox.block.text || "") : ""
        color: Util.alpha(root.foreground, 0.8)
        codeColor: root.accent
        accentColor: root.accent
        font.family: root.fontFamily
        font.pixelSize: Style.font.subtitle
        lineHeightFactor: 1.42
        keyHandler: root.keyHandler
        onSelectionActivated: function(ed) { root.registerSelection(ed) }
      }
    }
  }

  Component {
    id: tableComp
    Rectangle {
      id: tableBox
      property var block: ({ headers: [], rows: [] })
      width: parent ? parent.width : 0
      implicitHeight: tableCol.implicitHeight + Style.space(14)
      radius: root.innerRadius
      color: Util.alpha(root.foreground, 0.05)

      Column {
        id: tableCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(8)
        spacing: Style.spacing.xs

        Row {
          id: headerRow
          width: parent.width
          spacing: Style.space(8)
          readonly property int colCount: Math.max(1, (tableBox.block.headers || []).length)
          readonly property real colWidth: Math.max(Style.space(40), (width - spacing * (colCount - 1)) / colCount)

          Repeater {
            model: tableBox.block.headers || []
            SafeMarkdownText {
              required property var modelData
              width: headerRow.colWidth
              rawText: String(modelData || "")
              color: root.foreground
              codeColor: root.accent
              accentColor: root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
              lineHeightFactor: 1.3
              keyHandler: root.keyHandler
              onSelectionActivated: function(ed) { root.registerSelection(ed) }
            }
          }
        }

        Rectangle {
          width: parent.width
          height: Style.normalBorderWidth
          color: Util.alpha(root.border, 0.28)
        }

        Repeater {
          model: tableBox.block.rows || []

          Row {
            id: dataRow
            required property var modelData
            width: tableCol.width
            spacing: Style.space(8)
            readonly property int colCount: Math.max(1, (tableBox.block.headers || []).length)
            readonly property real colWidth: Math.max(Style.space(40), (width - spacing * (colCount - 1)) / colCount)

            Repeater {
              model: dataRow.modelData || []
              SafeMarkdownText {
                required property var modelData
                width: dataRow.colWidth
                rawText: String(modelData || "")
                color: Util.alpha(root.foreground, 0.85)
                codeColor: root.accent
                accentColor: root.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                lineHeightFactor: 1.32
                keyHandler: root.keyHandler
                onSelectionActivated: function(ed) { root.registerSelection(ed) }
              }
            }
          }
        }
      }
    }
  }

  Component {
    id: hrComp
    Item {
      width: parent ? parent.width : 0
      implicitHeight: Style.space(8)

      Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: Style.normalBorderWidth
        color: Util.alpha(root.border, 0.28)
      }
    }
  }
}
