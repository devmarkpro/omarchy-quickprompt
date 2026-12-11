import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Markdown.js" as Markdown

// Theme-aware block Markdown renderer for QuickPrompt streaming and final output.
// Uses SafeMarkdownText (escaped StyledText) for inline formatting and PlainText
// for fenced code blocks so untrusted model output can never load remote resources.
Column {
  id: root

  property string sourceText: ""
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property color accent: Commons.Color.menu.selectedText
  property string fontFamily: Style.font.menuFamily
  property int innerRadius: Math.min(Style.cornerRadius, Style.space(6))

  readonly property var blocks: Markdown.parseBlocks(sourceText)

  spacing: Style.spacing.md

  Repeater {
    model: root.blocks

    Item {
      id: blockWrap
      required property var modelData

      readonly property string kind: modelData ? String(modelData.type || "paragraph") : "paragraph"

      width: root.width
      height: blockLoader.item ? blockLoader.item.implicitHeight : 0

      Loader {
        id: blockLoader
        width: parent.width
        sourceComponent: {
          if (blockWrap.kind === "heading") return headingComp
          if (blockWrap.kind === "code") return codeComp
          if (blockWrap.kind === "blockquote") return quoteComp
          if (blockWrap.kind === "list") return listComp
          if (blockWrap.kind === "table") return tableComp
          if (blockWrap.kind === "hr") return hrComp
          return paragraphComp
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
    id: paragraphComp
    SafeMarkdownText {
      property var block: ({ text: "" })
      width: parent ? parent.width : 0
      rawText: block.text || ""
      color: root.foreground
      codeColor: root.accent
      accentColor: root.accent
      font.family: root.fontFamily
      font.pixelSize: Style.font.subtitle
      lineHeight: 1.45
    }
  }

  Component {
    id: headingComp
    SafeMarkdownText {
      property var block: ({ level: 2, text: "" })
      width: parent ? parent.width : 0
      rawText: block.text || ""
      color: root.foreground
      codeColor: root.accent
      accentColor: root.accent
      font.family: root.fontFamily
      font.bold: true
      font.pixelSize: block.level === 1
        ? Style.font.heading
        : (block.level === 2 ? Style.font.title : Style.font.subtitle)
      topPadding: block.level <= 2 ? Style.spacing.sm : Style.spacing.xs
      lineHeight: 1.3
    }
  }

  Component {
    id: codeComp
    Rectangle {
      id: codeBox
      property var block: ({ lang: "", text: "" })
      width: parent ? parent.width : 0
      implicitHeight: codeCol.implicitHeight + Style.space(18)
      radius: root.innerRadius
      color: Util.alpha(root.foreground, 0.06)

      Column {
        id: codeCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(9)
        spacing: Style.spacing.xs

        PlainText {
          visible: !!(codeBox.block && codeBox.block.lang)
          width: parent.width
          text: codeBox.block ? String(codeBox.block.lang || "") : ""
          color: Util.alpha(root.foreground, 0.55)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        PlainText {
          width: parent.width
          text: codeBox.block ? String(codeBox.block.text || "") : ""
          color: root.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WrapAnywhere
          lineHeight: 1.38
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
        lineHeight: 1.42
      }
    }
  }

  Component {
    id: listComp
    Column {
      id: listCol
      property var block: ({ ordered: false, items: [] })
      width: parent ? parent.width : 0
      spacing: Style.spacing.xs

      Repeater {
        model: listCol.block && Array.isArray(listCol.block.items) ? listCol.block.items : []

        Item {
          id: itemRow
          required property var modelData
          readonly property real indentPx: Style.space(14) * (modelData.indent || 0)
          readonly property real markerWidth: listCol.block.ordered ? Style.space(22) : Style.space(14)

          width: listCol.width
          height: itemBody.implicitHeight

          PlainText {
            x: itemRow.indentPx
            width: itemRow.markerWidth
            text: itemRow.modelData.marker || "•"
            color: Util.alpha(root.foreground, 0.65)
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
            lineHeight: 1.45
          }

          SafeMarkdownText {
            id: itemBody
            x: itemRow.indentPx + itemRow.markerWidth + Style.space(4)
            width: Math.max(Style.space(40), itemRow.width - x)
            rawText: itemRow.modelData.text || ""
            color: root.foreground
            codeColor: root.accent
            accentColor: root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.subtitle
            lineHeight: 1.45
          }
        }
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
              lineHeight: 1.3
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
              model: Array.isArray(dataRow.modelData) ? dataRow.modelData : []
              SafeMarkdownText {
                required property var modelData
                width: dataRow.colWidth
                rawText: String(modelData || "")
                color: Util.alpha(root.foreground, 0.85)
                codeColor: root.accent
                accentColor: root.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                lineHeight: 1.32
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
