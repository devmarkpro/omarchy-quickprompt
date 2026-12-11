import QtQuick
import Quickshell
import Quickshell.Io
import "PromptModel.js" as PromptModel

// Long-lived service owned by omarchy-shell: manages prompt storage,
// persistent warm ACP/RPC worker, cached dynamic model discovery,
// context capture, and focus-verified paste-back.
QtObject {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string pluginDir: {
    if (manifest && manifest.__sourceDir) return String(manifest.__sourceDir).replace(/\/+$/, "")
    return decodeURIComponent(Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "")).replace(/\/+$/, "")
  }
  readonly property string configDir: home + "/.config/omarchy/quickprompt"
  readonly property string storePath: configDir + "/prompts.json"
  readonly property string defaultsPath: pluginDir + "/defaults/prompts.json"
  readonly property string defaultAgentPath: home + "/.config/omarchy/defaults/agent"
  readonly property string workerScript: pluginDir + "/worker/runner.py"
  readonly property string captureScript: pluginDir + "/worker/capture_context.py"
  readonly property string pasteScript: pluginDir + "/worker/paste_back.sh"
  readonly property string syncBindingsScript: pluginDir + "/worker/sync_bindings.py"

  // Prompt store state
  property var prompts: []
  property string defaultSystem: "Return only the final result without preamble, explanations, or markdown code fences unless the prompt asks for them."
  property var lastChoices: ({})
  property bool storeLoaded: false
  property string bindingsError: ""
  property bool syncBindingsQueued: false
  property var fallbackStore: ({ version: 1, defaultSystem: defaultSystem, prompts: [], lastChoices: ({}) })

  // Agent & model discovery state
  property string defaultAgent: "agy"
  property var installedAgents: []
  property var modelsByAgent: ({})
  property var modelsRefreshing: ({})
  property bool workerReady: false
  property var pendingCommands: []

  // Captured desktop context at summon time
  property string capturedPrimary: ""
  property string capturedClipboard: ""
  property string activeWindowAddress: ""
  property bool activeWindowIsTerminal: false
  property string preferredSource: "primary" // "primary" or "clipboard"

  // Active / last prompt execution state
  property bool running: false
  property string activeRunId: ""
  property var activePrompt: null
  property string activeAgent: ""
  property string activeModel: ""
  property string activeOriginalText: ""
  property string activeSourceUsed: "primary"
  property string activeRenderedPrompt: ""
  property string activeSystemPrompt: ""
  property string streamingText: ""
  property string runError: ""
  property bool runCancelled: false
  property bool canRefine: false
  property int elapsedMs: 0
  property double runStartedAt: 0

  signal contextCaptured()
  signal runFinished(string runId, bool ok)

  readonly property string effectiveContextText: {
    if (preferredSource === "clipboard") return capturedClipboard
    if (capturedPrimary.length > 0) return capturedPrimary
    return capturedClipboard
  }
  readonly property string effectiveContextSource: {
    if (preferredSource === "clipboard") return capturedClipboard.length > 0 ? "clipboard" : "empty"
    if (capturedPrimary.length > 0) return "primary"
    if (capturedClipboard.length > 0) return "clipboard"
    return "empty"
  }

  function nextRunId() {
    return "run-" + Date.now() + "-" + Math.floor(Math.random() * 10000)
  }

  function sendWorkerCommand(obj) {
    var payload = JSON.stringify(obj) + "\n"
    if (workerProc.running && workerReady) {
      workerProc.write(payload)
      return
    }
    var next = pendingCommands.slice()
    next.push(payload)
    pendingCommands = next
    if (!workerProc.running) workerProc.running = true
  }

  function flushPendingCommands() {
    if (!workerProc.running || !workerReady || pendingCommands.length === 0) return
    var queue = pendingCommands
    pendingCommands = []
    for (var i = 0; i < queue.length; i++) {
      workerProc.write(queue[i])
    }
  }

  function handleWorkerEvent(line) {
    var raw = String(line || "").trim()
    if (!raw) return
    var ev
    try { ev = JSON.parse(raw) } catch (e) { return }
    if (!ev || typeof ev !== "object") return

    var kind = String(ev.event || "")
    if (kind === "ready") {
      workerReady = true
      if (ev.defaultAgent) defaultAgent = String(ev.defaultAgent)
      flushPendingCommands()
      sendWorkerCommand({ cmd: "list_agents" })
      sendWorkerCommand({ cmd: "list_models", agent: defaultAgent, refresh: false })
    } else if (kind === "agents") {
      if (ev.defaultAgent) defaultAgent = String(ev.defaultAgent)
      if (Array.isArray(ev.agents)) installedAgents = ev.agents
    } else if (kind === "models") {
      var agentId = String(ev.agent || "")
      if (!agentId) return
      var nextMap = Object.assign({}, modelsByAgent)
      nextMap[agentId] = Array.isArray(ev.models) ? ev.models : []
      modelsByAgent = nextMap

      var nextRef = Object.assign({}, modelsRefreshing)
      nextRef[agentId] = !!ev.refreshing
      modelsRefreshing = nextRef
    } else if (kind === "started") {
      if (ev.runId !== activeRunId) return
      running = true
      runError = ""
      runCancelled = false
      if (ev.agent) activeAgent = String(ev.agent)
      if (ev.model) activeModel = String(ev.model)
      canRefine = !!ev.canRefine
    } else if (kind === "chunk") {
      if (ev.runId !== activeRunId) return
      var piece = String(ev.text || "")
      if (piece.length > 0) streamingText += piece
    } else if (kind === "done") {
      if (ev.runId !== activeRunId) return
      running = false
      elapsedTimer.stop()
      if (ev.elapsedMs !== undefined) elapsedMs = Number(ev.elapsedMs) || 0
      if (ev.agent) activeAgent = String(ev.agent)
      if (ev.model) activeModel = String(ev.model)
      if (typeof ev.text === "string" && ev.text.length > 0 && streamingText.length === 0) {
        streamingText = ev.text
      }
      canRefine = !!ev.canRefine
      runFinished(activeRunId, true)
    } else if (kind === "cancelled") {
      if (ev.runId !== activeRunId) return
      running = false
      elapsedTimer.stop()
      runCancelled = true
      if (ev.elapsedMs !== undefined) elapsedMs = Number(ev.elapsedMs) || 0
      runFinished(activeRunId, false)
    } else if (kind === "error") {
      if (ev.runId !== activeRunId) return
      running = false
      elapsedTimer.stop()
      runError = String(ev.message || "Prompt failed")
      if (ev.elapsedMs !== undefined) elapsedMs = Number(ev.elapsedMs) || 0
      runFinished(activeRunId, false)
    }
  }

  function requestAgents() {
    sendWorkerCommand({ cmd: "list_agents" })
  }

  function requestModels(agentId, forceRefresh) {
    var target = String(agentId || "").trim() || defaultAgent
    var nextRef = Object.assign({}, modelsRefreshing)
    nextRef[target] = true
    modelsRefreshing = nextRef
    sendWorkerCommand({ cmd: "list_models", agent: target, refresh: !!forceRefresh })
  }

  function modelsFor(agentId) {
    var target = String(agentId || "").trim() || defaultAgent
    return Array.isArray(modelsByAgent[target]) ? modelsByAgent[target] : []
  }

  function isRefreshingModels(agentId) {
    var target = String(agentId || "").trim() || defaultAgent
    return !!modelsRefreshing[target]
  }

  function prewarmDefault() {
    sendWorkerCommand({ cmd: "prewarm", agent: defaultAgent })
  }

  function captureContext() {
    preferredSource = "primary"
    if (captureProc.running) captureProc.running = false
    captureProc.running = true
  }

  function toggleContextSource() {
    if (capturedPrimary.length === 0 || capturedClipboard.length === 0) return
    preferredSource = (preferredSource === "primary") ? "clipboard" : "primary"
  }

  function resolvedAgentFor(promptObj) {
    var a = promptObj && promptObj.agent ? String(promptObj.agent).trim() : ""
    return a || defaultAgent
  }

  function runPrompt(promptObj, renderedPrompt, originalText, sourceUsed) {
    if (!promptObj) return
    var runId = nextRunId()
    var agentId = resolvedAgentFor(promptObj)
    var modelId = promptObj.model ? String(promptObj.model).trim() : ""
    var systemText = (promptObj.system && String(promptObj.system).trim().length > 0)
      ? String(promptObj.system).trim()
      : defaultSystem

    activeRunId = runId
    activePrompt = promptObj
    activeAgent = agentId
    activeModel = modelId
    activeOriginalText = String(originalText || "")
    activeSourceUsed = String(sourceUsed || effectiveContextSource)
    activeRenderedPrompt = String(renderedPrompt || "")
    activeSystemPrompt = systemText
    streamingText = ""
    runError = ""
    runCancelled = false
    canRefine = false
    elapsedMs = 0
    runStartedAt = Date.now()
    running = true
    elapsedTimer.start()

    sendWorkerCommand({
      cmd: "run",
      runId: runId,
      agent: agentId,
      model: modelId,
      prompt: activeRenderedPrompt,
      system: systemText
    })
  }

  function regenerate() {
    if (!activePrompt) return
    runPrompt(activePrompt, activeRenderedPrompt, activeOriginalText, activeSourceUsed)
  }

  function refinePrompt(instruction) {
    var text = String(instruction || "").trim()
    if (!text || running) return
    var runId = nextRunId()
    activeRunId = runId
    streamingText = ""
    runError = ""
    runCancelled = false
    elapsedMs = 0
    runStartedAt = Date.now()
    running = true
    elapsedTimer.start()

    sendWorkerCommand({
      cmd: "refine",
      runId: runId,
      agent: activeAgent || defaultAgent,
      model: activeModel || "",
      system: activeSystemPrompt,
      instruction: text
    })
  }

  function cancelRun() {
    if (!running) return
    sendWorkerCommand({ cmd: "cancel", runId: activeRunId })
    running = false
    runCancelled = true
    elapsedTimer.stop()
  }

  function pasteResult(text, copyOnly, notifyTitle, notifyBody) {
    var content = String(text || "")
    if (!content) return
    var args = [pasteScript]
    if (copyOnly) {
      args.push("--copy-only")
    } else if (activeWindowAddress) {
      args.push("--address", activeWindowAddress)
    }
    if (notifyTitle) args.push("--notify-title", PromptModel.stripMarkup(notifyTitle))
    if (notifyBody) args.push("--notify-body", PromptModel.stripMarkup(notifyBody))
    pasteProc.payload = content
    pasteProc.command = args
    pasteProc.stdinEnabled = true
    pasteProc.running = true
  }

  function copyText(text) {
    pasteResult(text, true, "", "")
  }

  // Prompt persistence
  function applyStore(storeObj) {
    defaultSystem = storeObj.defaultSystem || defaultSystem
    prompts = storeObj.prompts || []
    lastChoices = storeObj.lastChoices || ({})
    storeLoaded = true
    var hasShortcut = false
    for (var i = 0; i < prompts.length; i++) {
      if (prompts[i] && prompts[i].shortcut) {
        hasShortcut = true
        break
      }
    }
    if (hasShortcut) syncHyprlandBindings()
  }

  function findPromptByShortcut(shortcut, excludeId) {
    var norm = PromptModel.normalizeShortcut(shortcut)
    if (!norm) return null
    var skip = String(excludeId || "")
    for (var i = 0; i < prompts.length; i++) {
      var p = prompts[i]
      if (!p || (skip && p.id === skip)) continue
      if (PromptModel.normalizeShortcut(p.shortcut) === norm) return p
    }
    return null
  }

  function syncHyprlandBindings() {
    var payload = JSON.stringify({ prompts: prompts })
    if (syncBindingsProc.running) {
      syncBindingsQueued = true
      return
    }
    syncBindingsProc.payload = payload
    syncBindingsProc.stdinEnabled = true
    syncBindingsProc.running = true
  }

  function persistStore() {
    if (!storeLoaded) return
    var payload = JSON.stringify({
      version: 1,
      defaultSystem: defaultSystem,
      prompts: prompts,
      lastChoices: lastChoices
    }, null, 2) + "\n"
    storeFile.setText(payload)
  }

  function promptById(id) {
    var target = String(id || "")
    for (var i = 0; i < prompts.length; i++) {
      if (prompts[i] && prompts[i].id === target) return prompts[i]
    }
    return null
  }

  function lastChoiceFor(promptId, placeholderKey, fallback) {
    var p = lastChoices && lastChoices[promptId]
    if (p && p[placeholderKey] !== undefined && p[placeholderKey] !== "") return String(p[placeholderKey])
    return String(fallback || "")
  }

  function setLastChoice(promptId, placeholderKey, value) {
    if (!promptId || !placeholderKey) return
    var next = Object.assign({}, lastChoices)
    var entry = Object.assign({}, next[promptId] || {})
    entry[placeholderKey] = String(value || "")
    next[promptId] = entry
    lastChoices = next
    persistStore()
  }

  function savePrompt(promptObj) {
    var normalized = PromptModel.normalizePrompt(promptObj)
    if (!normalized) return null
    var existing = prompts.slice()
    var foundIdx = -1
    var usedIds = {}
    for (var i = 0; i < existing.length; i++) {
      usedIds[existing[i].id] = true
      if (existing[i].id === normalized.id) foundIdx = i
    }
    if (foundIdx >= 0) {
      existing[foundIdx] = normalized
    } else {
      if (!promptObj.id || usedIds[normalized.id]) {
        normalized.id = PromptModel.slugify(normalized.name, usedIds)
      }
      existing.push(normalized)
    }
    prompts = existing
    persistStore()
    syncHyprlandBindings()
    return normalized
  }

  function deletePrompt(promptId) {
    var target = String(promptId || "")
    var next = prompts.filter(function(p) { return p && p.id !== target })
    if (next.length === prompts.length) return false
    prompts = next
    persistStore()
    syncHyprlandBindings()
    return true
  }

  // Child processes & file watchers
  property Timer elapsedTimer: Timer {
    interval: 100
    repeat: true
    onTriggered: {
      if (root.running && root.runStartedAt > 0) {
        root.elapsedMs = Math.max(0, Math.round(Date.now() - root.runStartedAt))
      }
    }
  }

  property FileView defaultsFile: FileView {
    path: root.defaultsPath
    watchChanges: false
    printErrors: false
    onLoaded: {
      root.fallbackStore = PromptModel.parseStore(text(), root.fallbackStore)
      if (!root.storeLoaded) initStoreProc.running = true
    }
    onLoadFailed: {
      if (!root.storeLoaded) initStoreProc.running = true
    }
  }

  property Process initStoreProc: Process {
    command: ["mkdir", "-p", root.configDir]
    onExited: storeFile.path = root.storePath
  }

  property FileView storeFile: FileView {
    path: ""
    atomicWrites: true
    watchChanges: false
    printErrors: false
    onLoaded: {
      var parsed = PromptModel.parseStore(text(), root.fallbackStore)
      if (!parsed.prompts || parsed.prompts.length === 0) {
        root.applyStore(root.fallbackStore)
        root.persistStore()
      } else {
        root.applyStore(parsed)
      }
    }
    onLoadFailed: {
      root.applyStore(root.fallbackStore)
      root.persistStore()
    }
  }

  property FileView defaultAgentFile: FileView {
    path: root.defaultAgentPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var val = String(text() || "").trim()
      if (val && val !== root.defaultAgent) {
        root.defaultAgent = val
        if (root.workerReady) {
          root.requestAgents()
          root.requestModels(val, false)
        }
      }
    }
  }

  property Process workerProc: Process {
    command: ["setpriv", "--pdeathsig", "TERM", "python3", "-u", root.workerScript]
    stdinEnabled: true
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.handleWorkerEvent(line) }
    }
    onExited: {
      root.workerReady = false
      if (root.running) {
        root.running = false
        root.runError = "Worker stopped unexpectedly."
        elapsedTimer.stop()
      }
      workerRestartTimer.restart()
    }
  }

  property Timer workerRestartTimer: Timer {
    interval: 1500
    repeat: false
    onTriggered: {
      if (!workerProc.running) workerProc.running = true
    }
  }

  property Process captureProc: Process {
    command: ["python3", root.captureScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var data = JSON.parse(String(text || "{}"))
          root.activeWindowAddress = String(data.address || "")
          root.activeWindowIsTerminal = !!data.isTerminal
          root.capturedPrimary = String(data.primary || "")
          root.capturedClipboard = String(data.clipboard || "")
        } catch (e) {
          root.activeWindowAddress = ""
          root.activeWindowIsTerminal = false
          root.capturedPrimary = ""
          root.capturedClipboard = ""
        }
        root.contextCaptured()
      }
    }
  }

  property Process pasteProc: Process {
    property string payload: ""
    onStarted: {
      if (stdinEnabled) {
        write(payload)
        payload = ""
        stdinEnabled = false
      }
    }
  }

  property Process syncBindingsProc: Process {
    property string payload: ""
    command: ["python3", root.syncBindingsScript]
    onStarted: {
      if (stdinEnabled) {
        write(payload)
        payload = ""
        stdinEnabled = false
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var res = JSON.parse(String(text || "{}"))
          root.bindingsError = res.ok === false ? String(res.error || "Failed to reload Hyprland bindings") : ""
        } catch (e) {
          root.bindingsError = ""
        }
      }
    }
    onExited: {
      if (root.syncBindingsQueued) {
        root.syncBindingsQueued = false
        root.syncHyprlandBindings()
      }
    }
  }

  Component.onDestruction: {
    workerRestartTimer.stop()
    elapsedTimer.stop()
    if (workerProc.running) {
      try { workerProc.write('{"cmd":"shutdown"}\n') } catch (e) {}
      workerProc.running = false
    }
  }
}
