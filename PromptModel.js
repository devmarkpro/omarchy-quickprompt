.pragma library

// Pure model helpers for QuickPrompt: template placeholder parsing,
// inline enum syntax ({language:English|Spanish}), fuzzy filtering,
// markup neutralization for Omarchy-owned sinks, and prompt normalization.

function stripMarkup(text) {
  return String(text || "").replace(/[<>]/g, function(ch) {
    return ch === "<" ? "\u2039" : "\u203A"
  })
}

function slugify(name, existingIds) {
  var base = String(name || "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
  if (!base) base = "prompt"
  var used = existingIds || {}
  if (!used[base]) return base
  for (var n = 2; n < 1000; n++) {
    var candidate = base + "-" + n
    if (!used[candidate]) return candidate
  }
  return base + "-" + Date.now()
}

// Parse placeholders from a template string.
// Supports:
//   {selection}                      -> built-in selection
//   {clipboard}                      -> built-in clipboard
//   {instruction}                    -> free-text custom placeholder
//   {language:English|Spanish|...}   -> inline enum dropdown placeholder
function parsePlaceholders(template) {
  var text = String(template || "")
  var regex = /\{([A-Za-z_][A-Za-z0-9_-]*)(?::([^}]+))?\}/g
  var seen = {}
  var result = {
    usesSelection: false,
    usesClipboard: false,
    custom: [],
    enums: [],
    texts: []
  }
  var match
  while ((match = regex.exec(text)) !== null) {
    var key = match[1]
    var optionsRaw = match[2] || ""
    if (key === "selection") {
      result.usesSelection = true
      continue
    }
    if (key === "clipboard") {
      result.usesClipboard = true
      continue
    }
    if (seen[key]) continue
    seen[key] = true

    var label = key.replace(/[_-]+/g, " ")
    label = label.charAt(0).toUpperCase() + label.slice(1)

    var options = []
    if (optionsRaw.length > 0) {
      var rawParts = optionsRaw.split("|")
      for (var i = 0; i < rawParts.length; i++) {
        var opt = rawParts[i].trim()
        if (opt.length > 0 && options.indexOf(opt) === -1) options.push(opt)
      }
    }

    var item = {
      key: key,
      label: label,
      type: options.length > 0 ? "enum" : "text",
      options: options,
      defaultValue: options.length > 0 ? options[0] : ""
    }
    result.custom.push(item)
    if (item.type === "enum") result.enums.push(item)
    else result.texts.push(item)
  }
  return result
}

function renderTemplate(template, values) {
  var text = String(template || "")
  var map = values || {}
  return text.replace(/\{([A-Za-z_][A-Za-z0-9_-]*)(?::[^}]+)?\}/g, function(_, key) {
    if (map[key] !== undefined && map[key] !== null) return String(map[key])
    return ""
  }).replace(/\n{3,}/g, "\n\n").trim()
}

// Human-friendly preview of template with inline option lists shortened to {name}
// and trailing standalone {selection} trimmed (since the selection inset sits right below).
function previewTemplate(template) {
  return String(template || "")
    .replace(/\{([A-Za-z_][A-Za-z0-9_-]*):[^}]+\}/g, "{$1}")
    .replace(/\s*\n\s*\{selection\}\s*$/, "")
    .replace(/:\s*$/, "")
    .trim()
}

var MODIFIER_ORDER = ["SUPER", "CTRL", "ALT", "SHIFT"]
var MODIFIER_ALIASES = {
  "SUPER": "SUPER",
  "META": "SUPER",
  "WIN": "SUPER",
  "MOD4": "SUPER",
  "CTRL": "CTRL",
  "CONTROL": "CTRL",
  "ALT": "ALT",
  "MOD1": "ALT",
  "SHIFT": "SHIFT"
}

var NAMED_KEYS = {
  "SPACE": "SPACE",
  "RETURN": "RETURN",
  "ENTER": "RETURN",
  "TAB": "TAB",
  "BACKSPACE": "BACKSPACE",
  "DELETE": "DELETE",
  "INSERT": "INSERT",
  "HOME": "HOME",
  "END": "END",
  "PAGEUP": "PAGE_UP",
  "PAGE_UP": "PAGE_UP",
  "PAGEDOWN": "PAGE_DOWN",
  "PAGE_DOWN": "PAGE_DOWN",
  "UP": "UP",
  "DOWN": "DOWN",
  "LEFT": "LEFT",
  "RIGHT": "RIGHT",
  "MINUS": "MINUS",
  "EQUAL": "EQUAL",
  "BRACKETLEFT": "BRACKETLEFT",
  "BRACKETRIGHT": "BRACKETRIGHT",
  "SEMICOLON": "SEMICOLON",
  "APOSTROPHE": "APOSTROPHE",
  "COMMA": "COMMA",
  "PERIOD": "PERIOD",
  "SLASH": "SLASH",
  "BACKSLASH": "BACKSLASH",
  "GRAVE": "GRAVE"
}

// Normalize a shortcut string into canonical Hyprland Lua syntax ("SUPER + ALT + G").
// Returns "" for empty input, or null if invalid (requires >= 1 modifier and 1 key).
function normalizeShortcut(raw) {
  var text = String(raw || "").trim()
  if (!text) return ""
  var parts = text.split("+")
  var mods = {}
  var keyToken = ""
  for (var i = 0; i < parts.length; i++) {
    var tok = parts[i].trim()
    if (!tok) return null
    var upper = tok.toUpperCase()
    if (MODIFIER_ALIASES[upper]) {
      mods[MODIFIER_ALIASES[upper]] = true
      continue
    }
    if (keyToken) return null
    if (NAMED_KEYS[upper]) {
      keyToken = NAMED_KEYS[upper]
    } else if (/^F([1-9]|1[0-2])$/.test(upper)) {
      keyToken = upper
    } else if (/^[A-Z0-9]$/.test(upper)) {
      keyToken = upper
    } else if (/^[A-Za-z0-9_]{2,24}$/.test(tok)) {
      keyToken = tok
    } else {
      return null
    }
  }
  var orderedMods = []
  for (var m = 0; m < MODIFIER_ORDER.length; m++) {
    if (mods[MODIFIER_ORDER[m]]) orderedMods.push(MODIFIER_ORDER[m])
  }
  if (orderedMods.length === 0 || !keyToken) return null
  return orderedMods.join(" + ") + " + " + keyToken
}

// Format a canonical shortcut for compact display ("Super+Alt+G").
function formatShortcutDisplay(shortcut) {
  var norm = normalizeShortcut(shortcut)
  if (!norm) return ""
  var parts = norm.split(/\s*\+\s*/)
  var labels = []
  for (var i = 0; i < parts.length; i++) {
    var p = parts[i]
    if (p === "SUPER") labels.push("Super")
    else if (p === "CTRL") labels.push("Ctrl")
    else if (p === "ALT") labels.push("Alt")
    else if (p === "SHIFT") labels.push("Shift")
    else if (p === "PAGE_UP") labels.push("PgUp")
    else if (p === "PAGE_DOWN") labels.push("PgDn")
    else if (p === "RETURN") labels.push("Enter")
    else if (p === "BACKSPACE") labels.push("Bksp")
    else if (p === "SPACE") labels.push("Space")
    else if (p.length > 1 && /^[A-Z_]+$/.test(p)) {
      labels.push(p.charAt(0) + p.slice(1).toLowerCase())
    } else {
      labels.push(p)
    }
  }
  return labels.join("+")
}

// Convert a Qt.Key_* code + Qt modifiers bitmask into a canonical Hyprland shortcut.
// Returns "" if the key is a bare modifier or unsupported, or null if no modifier is held.
function shortcutFromQtEvent(qtKey, qtModifiers) {
  // Ignore bare modifier presses.
  if (qtKey === 0x01000020 || qtKey === 0x01000021 || qtKey === 0x01000022
      || qtKey === 0x01000023 || qtKey === 0x01000024 || qtKey === 0x01000025
      || qtKey === 0x01000026 || qtKey === 0x01001103) {
    return ""
  }

  var mods = []
  // Qt.MetaModifier = 0x10000000, ControlModifier = 0x04000000, AltModifier = 0x08000000, ShiftModifier = 0x02000000
  if (qtModifiers & 0x10000000) mods.push("SUPER")
  if (qtModifiers & 0x04000000) mods.push("CTRL")
  if (qtModifiers & 0x08000000) mods.push("ALT")
  if (qtModifiers & 0x02000000) mods.push("SHIFT")

  var keyName = ""
  if (qtKey >= 0x41 && qtKey <= 0x5a) {
    keyName = String.fromCharCode(qtKey)
  } else if (qtKey >= 0x30 && qtKey <= 0x39) {
    keyName = String.fromCharCode(qtKey)
  } else if (qtKey >= 0x01000030 && qtKey <= 0x0100003b) {
    keyName = "F" + String(qtKey - 0x01000030 + 1)
  } else {
    var special = {
      0x20: "SPACE",
      0x01000004: "RETURN",
      0x01000005: "RETURN",
      0x01000001: "TAB",
      0x01000003: "BACKSPACE",
      0x01000007: "DELETE",
      0x01000006: "INSERT",
      0x01000010: "HOME",
      0x01000011: "END",
      0x01000016: "PAGE_UP",
      0x01000017: "PAGE_DOWN",
      0x01000012: "LEFT",
      0x01000013: "UP",
      0x01000014: "RIGHT",
      0x01000015: "DOWN",
      0x2d: "MINUS",
      0x3d: "EQUAL",
      0x5b: "BRACKETLEFT",
      0x5d: "BRACKETRIGHT",
      0x3b: "SEMICOLON",
      0x27: "APOSTROPHE",
      0x2c: "COMMA",
      0x2e: "PERIOD",
      0x2f: "SLASH",
      0x5c: "BACKSLASH",
      0x60: "GRAVE"
    }
    keyName = special[qtKey] || ""
  }

  if (!keyName) return ""
  if (mods.length === 0) return null
  return mods.join(" + ") + " + " + keyName
}

function normalizePrompt(raw) {
  if (!raw || typeof raw !== "object") return null
  var name = String(raw.name || "").trim()
  var template = String(raw.template || "")
  if (!name || !template.trim()) return null
  var normShortcut = normalizeShortcut(raw.shortcut)
  return {
    id: String(raw.id || slugify(name)),
    name: name.slice(0, 80),
    icon: String(raw.icon || "󰭹").trim().slice(0, 8) || "󰭹",
    agent: String(raw.agent || "").trim().slice(0, 40),
    model: String(raw.model || "").trim().slice(0, 120),
    shortcut: normShortcut || "",
    template: template.slice(0, 16000),
    system: String(raw.system || "").slice(0, 4000)
  }
}

function parseStore(rawText, fallbackStore) {
  var fb = fallbackStore || { version: 1, defaultSystem: "", prompts: [], lastChoices: {} }
  try {
    var parsed = JSON.parse(String(rawText || ""))
    if (!parsed || typeof parsed !== "object") return fb
    var list = Array.isArray(parsed.prompts) ? parsed.prompts : []
    var normalized = []
    var seen = {}
    for (var i = 0; i < list.length; i++) {
      var item = normalizePrompt(list[i])
      if (!item) continue
      if (seen[item.id]) item.id = slugify(item.name, seen)
      seen[item.id] = true
      normalized.push(item)
    }
    var lastChoices = (parsed.lastChoices && typeof parsed.lastChoices === "object") ? parsed.lastChoices : {}
    return {
      version: 1,
      defaultSystem: typeof parsed.defaultSystem === "string" ? parsed.defaultSystem : (fb.defaultSystem || ""),
      prompts: normalized,
      lastChoices: lastChoices
    }
  } catch (e) {
    return fb
  }
}

function fuzzyScore(query, text) {
  var q = String(query || "").toLowerCase().trim()
  if (!q) return 1
  var t = String(text || "").toLowerCase()
  var idx = t.indexOf(q)
  if (idx === 0) return 100
  if (idx > 0) return 60 - Math.min(idx, 40)
  var qi = 0
  var score = 0
  for (var ti = 0; ti < t.length && qi < q.length; ti++) {
    if (t.charAt(ti) === q.charAt(qi)) {
      score += 2
      qi++
    }
  }
  return qi === q.length ? score : 0
}

function filterPrompts(prompts, query) {
  var list = Array.isArray(prompts) ? prompts : []
  var q = String(query || "").trim()
  if (!q) return list.slice()
  var scored = []
  for (var i = 0; i < list.length; i++) {
    var p = list[i]
    var s = Math.max(
      fuzzyScore(q, p.name) * 2,
      fuzzyScore(q, p.id),
      fuzzyScore(q, p.agent),
      fuzzyScore(q, previewTemplate(p.template))
    )
    if (s > 0) scored.push({ prompt: p, score: s, order: i })
  }
  scored.sort(function(a, b) {
    if (b.score !== a.score) return b.score - a.score
    return a.order - b.order
  })
  return scored.map(function(entry) { return entry.prompt })
}

function firstLineSnippet(text, maxChars) {
  var cleaned = String(text || "").replace(/\s+/g, " ").trim()
  var limit = maxChars || 96
  if (cleaned.length <= limit) return cleaned
  return cleaned.slice(0, limit - 1) + "…"
}

function agentDisplayName(agentId, agentsList) {
  var id = String(agentId || "").trim()
  if (!id) return ""
  var list = Array.isArray(agentsList) ? agentsList : []
  for (var i = 0; i < list.length; i++) {
    if (list[i] && list[i].id === id) return String(list[i].name || id)
  }
  return id.charAt(0).toUpperCase() + id.slice(1)
}

function agentLogoId(agentId, agentsList) {
  var id = String(agentId || "").trim()
  var list = Array.isArray(agentsList) ? agentsList : []
  for (var i = 0; i < list.length; i++) {
    if (list[i] && list[i].id === id && list[i].logo) return String(list[i].logo)
  }
  if (id === "cursor-agent") return "cursor"
  if (id === "pi") return "local"
  return id || "local"
}

function modelDisplayName(modelId, modelsList) {
  var id = String(modelId || "").trim()
  if (!id) return ""
  var list = Array.isArray(modelsList) ? modelsList : []
  for (var i = 0; i < list.length; i++) {
    if (list[i] && list[i].id === id) return String(list[i].name || id)
  }
  return id
}

function hyprBindSnippet(prompt) {
  var id = prompt && prompt.id ? String(prompt.id) : "my-prompt"
  var name = prompt && prompt.name ? String(prompt.name).replace(/\\/g, "\\\\").replace(/"/g, '\\"') : "Prompt"
  var keys = (prompt && normalizeShortcut(prompt.shortcut)) || "SUPER + ALT + <KEY>"
  return 'o.bind("' + keys + '", "' + name + '", "omarchy-shell shell summon io.github.devmarkpro.quickprompt \'{\\"promptId\\":\\"' + id + '\\"}\'")'
}

// Compute informative row subtitle (only shown when useful, never raw template syntax).
function rowSubtitle(prompt, agentsList, asksForLabel) {
  if (!prompt) return ""
  var parts = []
  var parsed = parsePlaceholders(prompt.template)
  if (parsed.custom.length > 0 && asksForLabel) {
    var names = parsed.custom.map(function(c) { return c.label.toLowerCase() }).join(", ")
    parts.push(asksForLabel.arg(names))
  }
  if (prompt.agent) {
    var aName = agentDisplayName(prompt.agent, agentsList)
    parts.push(prompt.model ? (aName + " · " + prompt.model) : aName)
  } else if (prompt.model) {
    parts.push(prompt.model)
  }
  return parts.join(" · ")
}
