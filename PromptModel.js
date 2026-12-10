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

function normalizePrompt(raw) {
  if (!raw || typeof raw !== "object") return null
  var name = String(raw.name || "").trim()
  var template = String(raw.template || "")
  if (!name || !template.trim()) return null
  return {
    id: String(raw.id || slugify(name)),
    name: name.slice(0, 80),
    icon: String(raw.icon || "󰭹").trim().slice(0, 8) || "󰭹",
    agent: String(raw.agent || "").trim().slice(0, 40),
    model: String(raw.model || "").trim().slice(0, 120),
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
  var name = prompt && prompt.name ? String(prompt.name).replace(/"/g, '\\"') : "Prompt"
  return 'o.bind("SUPER + ALT + <KEY>", "' + name + '", "omarchy-shell shell summon io.github.devmarkpro.quickprompt \'{\\"promptId\\":\\"' + id + '\\"}\'")'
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
