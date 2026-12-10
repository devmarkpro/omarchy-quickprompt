import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons

// Theme-aware agent SVG mark loaded from Omarchy's shipped agent assets.
// Light-theme detection uses opaque menu.text luminance (< 0.4) rather than
// alpha-composed menu.background so translucent themes classify reliably.
Image {
  id: root

  property string logoId: "local"
  property real markSize: Style.space(14)
  property color inkColor: Commons.Color.menu.text

  readonly property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  readonly property bool isLightTheme: (0.2126 * inkColor.r + 0.7152 * inkColor.g + 0.0722 * inkColor.b) < 0.4
  readonly property string safeId: /^[a-z0-9-]+$/.test(logoId) ? logoId : "local"
  // Assets that ship a dedicated -light.svg variant in Omarchy.
  readonly property var lightVariants: ({
    "agy": true,
    "codex": true,
    "copilot": true,
    "cursor": true,
    "devin": true,
    "grok": true,
    "hermes": true,
    "kimi": true,
    "local": true,
    "minimax": true,
    "muse": true,
    "ollama": true,
    "opencode": true,
    "openrouter": true,
    "synthetic": true,
    "zai": true
  })
  readonly property string filename: (isLightTheme && lightVariants[safeId]) ? (safeId + "-light.svg") : (safeId + ".svg")
  readonly property real dpr: (Screen && Screen.devicePixelRatio > 0) ? Screen.devicePixelRatio : 1

  width: markSize
  height: markSize
  source: Util.fileUrl(omarchyPath + "/shell/plugins/agents/assets/" + filename)
  sourceSize: Qt.size(Math.max(1, Math.round(markSize * dpr)), Math.max(1, Math.round(markSize * dpr)))
  fillMode: Image.PreserveAspectFit
  smooth: true
  mipmap: true
  asynchronous: true
}
