import QtQuick
import qs.Commons as Commons
import qs.Ui
import "PromptModel.js" as PromptModel

BarWidget {
  id: root
  moduleName: "io.github.devmarkpro.quickprompt"
  implicitWidth: root.vertical ? root.barSize : button.implicitWidth
  implicitHeight: root.vertical ? button.implicitHeight : root.barSize

  // Exposed for `omarchy agent look plugin --set previewRunning=true` inspection.
  property bool previewRunning: false
  property string previewPromptName: ""

  readonly property var service: (root.bar && root.bar.shell && typeof root.bar.shell.serviceFor === "function")
    ? root.bar.shell.serviceFor("io.github.devmarkpro.quickprompt")
    : null
  readonly property bool isRunning: previewRunning || !!(service && service.running)
  readonly property string activeName: previewPromptName
    || (service && service.activePrompt ? PromptModel.stripMarkup(service.activePrompt.name) : "")

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰭹"
    active: root.isRunning
    tooltipText: root.isRunning && root.activeName
      ? strings.t("bar.tooltipRunning").arg(root.activeName)
      : strings.t("bar.tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton !== Qt.LeftButton || !root.bar) return
      if (!root.bar.shell || typeof root.bar.shell.toggle !== "function"
          || !root.bar.shell.toggle("io.github.devmarkpro.quickprompt", "{}")) {
        if (typeof root.bar.run === "function") {
          root.bar.run("omarchy-shell shell toggle io.github.devmarkpro.quickprompt")
        }
      }
    }
  }
}
