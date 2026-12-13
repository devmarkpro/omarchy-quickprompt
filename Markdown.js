.pragma library

// Safe Markdown parser, inline StyledText formatter, and plain-text stripper.
// Security invariant: ALL untrusted characters (<, >, &, ", ') are escaped BEFORE
// emitting a strictly whitelisted subset of Qt StyledText tags (<b>, <i>, <s>,
// <u>, <font>, <br/>). Raw HTML and Markdown images NEVER become <img> or <a> tags.

function escapeHtml(text) {
  return String(text || "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;")
}

function safeColorAttr(colorStr) {
  var c = String(colorStr || "").trim()
  if (/^#[0-9a-fA-F]{3,8}$/.test(c)) return c
  return ""
}

function formatNonCodeSpan(escapedText, accentHex) {
  var out = escapedText

  // Markdown images ![alt](url) -> plain alt text (never emit <img>)
  out = out.replace(/!\[([^\]]*)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)/g, function(_, alt) {
    return alt || ""
  })

  // Markdown links [label](url) -> underlined styled text (no clickable/fetchable tags)
  out = out.replace(/\[([^\]]+)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)/g, function(_, label) {
    if (accentHex) return '<font color="' + accentHex + '"><u>' + label + "</u></font>"
    return "<u>" + label + "</u>"
  })

  // Bold + italic ***text***
  out = out.replace(/\*\*\*([^*\n]+?)\*\*\*/g, "<b><i>$1</i></b>")

  // Bold **text** or __text__ (word-boundary safe for underscores)
  out = out.replace(/\*\*([^*\n]+?)\*\*/g, "<b>$1</b>")
  out = out.replace(/(^|[\s(\[{:;,.!?])__([^_\n]+?)__(?=$|[\s)\]}:;,.!?])/g, "$1<b>$2</b>")

  // Strikethrough ~~text~~
  out = out.replace(/~~([^~\n]+?)~~/g, "<s>$1</s>")

  // Italic *text* or _text_ (avoid mangling snake_case_identifiers)
  out = out.replace(/(^|[^*])\*([^*\n]+?)\*(?!\*)/g, "$1<i>$2</i>")
  out = out.replace(/(^|[\s(\[{:;,.!?])_([^_\n]+?)_(?=$|[\s)\]}:;,.!?])/g, "$1<i>$2</i>")

  // Preserve soft line breaks inside a paragraph
  out = out.replace(/\n/g, "<br/>")
  return out
}

// Convert untrusted inline Markdown into strictly sanitized Qt StyledText HTML.
function renderInlineHtml(rawText, codeColor, accentColor, monoFamily) {
  var src = String(rawText || "")
  if (!src) return ""

  var codeHex = safeColorAttr(codeColor)
  var accentHex = safeColorAttr(accentColor)
  var face = String(monoFamily || "").replace(/[^A-Za-z0-9 _-]/g, "").trim()

  // Protect code spans while formatting emphasis across their boundaries.
  // Reserve NUL for internal placeholders so input cannot forge one.
  var spans = []
  var attrs = ""
  if (face) attrs += ' face="' + face + '"'
  if (codeHex) attrs += ' color="' + codeHex + '"'
  var masked = src.replace(/\u0000/g, "\uFFFD").replace(/`([^`]*)`/g, function(_, code) {
    var index = spans.length
    spans.push("<font" + attrs + ">" + escapeHtml(code) + "</font>")
    return "\u0000" + index + "\u0000"
  })
  var html = formatNonCodeSpan(escapeHtml(masked), accentHex)
  return html.replace(/\u0000(\d+)\u0000/g, function(_, index) {
    return spans[Number(index)]
  })
}

function splitTableRow(line) {
  var trimmed = String(line || "").trim()
  if (trimmed.charAt(0) === "|") trimmed = trimmed.slice(1)
  if (trimmed.charAt(trimmed.length - 1) === "|") trimmed = trimmed.slice(0, -1)
  var cells = trimmed.split("|")
  var out = []
  for (var i = 0; i < cells.length; i++) out.push(cells[i].trim())
  return out
}

function isTableSeparator(line) {
  var trimmed = String(line || "").trim()
  if (trimmed.indexOf("|") === -1) return false
  return /^\|?(\s*:?-{3,}:?\s*\|)+\s*:?-{3,}:?\s*\|?$/.test(trimmed)
}

// Parse Markdown (complete or mid-stream) into structured block objects.
function parseBlocks(markdownText) {
  var raw = String(markdownText || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n")
  if (!raw.trim()) return []

  var lines = raw.split("\n")
  var blocks = []
  var i = 0
  var n = lines.length

  while (i < n) {
    var line = lines[i]
    var trimmed = line.trim()

    if (!trimmed) {
      i++
      continue
    }

    // Fenced code block (``` or ~~~) — handles unclosed fences while streaming
    var fenceMatch = line.match(/^\s*(`{3,}|~{3,})\s*([^\s`~]*)\s*$/)
    if (fenceMatch) {
      var fenceChar = fenceMatch[1].charAt(0)
      var fenceLen = fenceMatch[1].length
      var lang = String(fenceMatch[2] || "").slice(0, 32)
      var codeLines = []
      i++
      while (i < n) {
        var closeMatch = lines[i].match(/^\s*(`{3,}|~{3,})\s*$/)
        if (closeMatch && closeMatch[1].charAt(0) === fenceChar && closeMatch[1].length >= fenceLen) {
          i++
          break
        }
        codeLines.push(lines[i])
        i++
      }
      blocks.push({ type: "code", lang: lang, text: codeLines.join("\n") })
      continue
    }

    // Horizontal rule
    if (/^\s*([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
      blocks.push({ type: "hr" })
      i++
      continue
    }

    // ATX Heading (# .. ######)
    var headingMatch = line.match(/^\s*(#{1,6})\s+(.+?)\s*#*\s*$/)
    if (headingMatch) {
      blocks.push({
        type: "heading",
        level: Math.min(4, headingMatch[1].length),
        text: headingMatch[2]
      })
      i++
      continue
    }

    // Blockquote (> ...)
    if (/^\s*>\s?/.test(line)) {
      var quoteLines = []
      while (i < n && /^\s*>\s?/.test(lines[i])) {
        quoteLines.push(lines[i].replace(/^\s*>\s?/, ""))
        i++
      }
      blocks.push({ type: "blockquote", text: quoteLines.join("\n").trim() })
      continue
    }

    // Markdown table (header + separator row)
    if (trimmed.indexOf("|") !== -1 && (i + 1) < n && isTableSeparator(lines[i + 1])) {
      var headers = splitTableRow(line)
      i += 2
      var rows = []
      while (i < n && lines[i].trim() && lines[i].indexOf("|") !== -1) {
        rows.push(splitTableRow(lines[i]))
        i++
      }
      blocks.push({ type: "table", headers: headers, rows: rows })
      continue
    }

    // Unordered list (-, *, +)
    if (/^\s*[-*+]\s+/.test(line)) {
      var uItems = []
      while (i < n && /^\s*[-*+]\s+/.test(lines[i])) {
        var m = lines[i].match(/^(\s*)[-*+]\s+(.*)$/)
        var indent = Math.min(2, Math.floor((m[1] ? m[1].length : 0) / 2))
        var itemText = m[2]
        i++
        while (i < n && lines[i].trim() !== "" && /^\s{2,}\S/.test(lines[i])
            && !/^\s*[-*+]\s+/.test(lines[i]) && !/^\s*\d+[.)]\s+/.test(lines[i])) {
          itemText += " " + lines[i].trim()
          i++
        }
        uItems.push({ marker: "•", indent: indent, text: itemText })
      }
      blocks.push({ type: "list", ordered: false, items: uItems })
      continue
    }

    // Ordered list (1. or 1))
    if (/^\s*\d+[.)]\s+/.test(line)) {
      var oItems = []
      while (i < n && /^\s*\d+[.)]\s+/.test(lines[i])) {
        var om = lines[i].match(/^(\s*)(\d+)[.)]\s+(.*)$/)
        var oIndent = Math.min(2, Math.floor((om[1] ? om[1].length : 0) / 2))
        var oText = om[3]
        i++
        while (i < n && lines[i].trim() !== "" && /^\s{2,}\S/.test(lines[i])
            && !/^\s*[-*+]\s+/.test(lines[i]) && !/^\s*\d+[.)]\s+/.test(lines[i])) {
          oText += " " + lines[i].trim()
          i++
        }
        oItems.push({ marker: om[2] + ".", indent: oIndent, text: oText })
      }
      blocks.push({ type: "list", ordered: true, items: oItems })
      continue
    }

    // Paragraph (coalesce contiguous plain lines until blank line or next block)
    var paraLines = []
    while (i < n) {
      var cur = lines[i]
      if (!cur.trim()) break
      if (paraLines.length > 0 && (
          /^\s*(`{3,}|~{3,})/.test(cur)
          || /^\s*#{1,6}\s+/.test(cur)
          || /^\s*>\s?/.test(cur)
          || /^\s*[-*+]\s+/.test(cur)
          || /^\s*\d+[.)]\s+/.test(cur)
          || /^\s*([-*_])(?:\s*\1){2,}\s*$/.test(cur)
          || (cur.indexOf("|") !== -1 && (i + 1) < n && isTableSeparator(lines[i + 1]))
      )) {
        break
      }
      paraLines.push(cur)
      i++
    }
    blocks.push({ type: "paragraph", text: paraLines.join("\n") })
  }

  return blocks
}

// Coalesce contiguous prose blocks (headings, paragraphs, lists) into a single
// continuous flow so users can drag-select smoothly across them, while keeping
// card blocks (code, blockquote, table, hr) as distinct styled elements.
function groupBlocksForRender(blocks) {
  var src = blocks || []
  var out = []
  var prose = []

  function flushProse() {
    if (prose.length > 0) {
      out.push({ type: "prose", blocks: prose })
      prose = []
    }
  }

  for (var i = 0; i < src.length; i++) {
    var b = src[i]
    if (!b) continue
    var kind = String(b.type || "paragraph")
    if (kind === "heading" || kind === "paragraph" || kind === "list") {
      prose.push(b)
    } else {
      flushProse()
      out.push(b)
    }
  }
  flushProse()
  return out
}

function safePx(val, fallback) {
  var n = Math.round(Number(val))
  if (!isFinite(n) || n < 6 || n > 96) return fallback
  return n
}

// Render a sequence of prose blocks (heading, paragraph, list) into sanitized
// Qt RichText HTML. Every user/model string passes through renderInlineHtml()
// or escapeHtml() so untrusted HTML/images can never be interpreted.
function renderProseBlocksHtml(proseBlocks, opts) {
  var list = proseBlocks || []
  if (list.length === 0) return ""

  var o = opts || ({})
  var codeColor = o.codeColor || ""
  var accentColor = o.accentColor || ""
  var monoFamily = o.monoFamily || ""
  var mutedHex = safeColorAttr(o.mutedColor)
  var bodyPx = safePx(o.bodySize, 15)
  var h1Px = safePx(o.h1Size, 20)
  var h2Px = safePx(o.h2Size, 17)
  var h3Px = safePx(o.h3Size, 15)

  var parts = []
  for (var i = 0; i < list.length; i++) {
    var b = list[i]
    if (!b) continue
    var isLast = (i === list.length - 1)
    var kind = String(b.type || "paragraph")

    if (kind === "heading") {
      var lvl = Number(b.level) || 2
      var hPx = lvl === 1 ? h1Px : (lvl === 2 ? h2Px : h3Px)
      var topM = (i === 0) ? 0 : (lvl <= 2 ? 12 : 8)
      var botM = isLast ? 0 : 8
      var hHtml = renderInlineHtml(b.text || "", codeColor, accentColor, monoFamily)
      parts.push(
        '<p style="margin-top:' + topM + "px; margin-bottom:" + botM
        + "px; line-height:130%; font-size:" + hPx + 'px; font-weight:700;">'
        + hHtml + "</p>"
      )
    } else if (kind === "list") {
      var items = b.items || []
      for (var j = 0; j < items.length; j++) {
        var it = items[j]
        if (!it) continue
        var lastItem = (j === items.length - 1)
        var itemBot = lastItem ? (isLast ? 0 : 10) : 4
        var indentPx = Math.max(0, Math.min(2, Number(it.indent) || 0)) * 16
        var marker = escapeHtml(String(it.marker || "•"))
        var markerHtml = mutedHex
          ? '<font color="' + mutedHex + '">' + marker + "</font>&nbsp;&nbsp;"
          : (marker + "&nbsp;&nbsp;")
        var itHtml = renderInlineHtml(it.text || "", codeColor, accentColor, monoFamily)
        parts.push(
          '<p style="margin-top:0px; margin-bottom:' + itemBot
          + "px; margin-left:" + indentPx + "px; line-height:145%; font-size:" + bodyPx + 'px;">'
          + markerHtml + itHtml + "</p>"
        )
      }
    } else {
      var pBot = isLast ? 0 : 10
      var pHtml = renderInlineHtml(b.text || "", codeColor, accentColor, monoFamily)
      parts.push(
        '<p style="margin-top:0px; margin-bottom:' + pBot
        + "px; line-height:145%; font-size:" + bodyPx + 'px;">'
        + pHtml + "</p>"
      )
    }
  }
  return parts.join("")
}

function stripInlineMarkdown(line) {
  var out = String(line || "")
  // Preserve inline code content without backticks
  out = out.replace(/`([^`\n]+)`/g, "$1")
  // Images ![alt](url) -> alt
  out = out.replace(/!\[([^\]]*)\]\([^)]*\)/g, "$1")
  // Links [label](url) -> label (url) unless label already looks like the url
  out = out.replace(/\[([^\]]+)\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g, function(_, label, url) {
    if (label.trim() === url.trim()) return label
    return label + " (" + url + ")"
  })
  // Bold + italic, bold, strikethrough, italic
  out = out.replace(/\*\*\*([^*\n]+?)\*\*\*/g, "$1")
  out = out.replace(/\*\*([^*\n]+?)\*\*/g, "$1")
  out = out.replace(/(^|[\s(\[{:;,.!?])__([^_\n]+?)__(?=$|[\s)\]}:;,.!?])/g, "$1$2")
  out = out.replace(/~~([^~\n]+?)~~/g, "$1")
  out = out.replace(/(^|[^*])\*([^*\n]+?)\*(?!\*)/g, "$1$2")
  out = out.replace(/(^|[\s(\[{:;,.!?])_([^_\n]+?)_(?=$|[\s)\]}:;,.!?])/g, "$1$2")
  return out
}

// Convert Markdown into clean unformatted plain text for Copy Plain.
function toPlainText(markdownText) {
  var raw = String(markdownText || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n")
  if (!raw.trim()) return ""

  var lines = raw.split("\n")
  var out = []
  var inCode = false
  var fenceChar = ""
  var fenceLen = 0

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (inCode) {
      var closeMatch = line.match(/^\s*(`{3,}|~{3,})\s*$/)
      if (closeMatch && closeMatch[1].charAt(0) === fenceChar && closeMatch[1].length >= fenceLen) {
        inCode = false
      } else {
        out.push(line)
      }
      continue
    }

    var fenceMatch = line.match(/^\s*(`{3,}|~{3,})\s*[^\s`~]*\s*$/)
    if (fenceMatch) {
      inCode = true
      fenceChar = fenceMatch[1].charAt(0)
      fenceLen = fenceMatch[1].length
      continue
    }

    if (/^\s*([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
      continue
    }

    if (isTableSeparator(line)) {
      continue
    }

    // Table rows -> tab-separated plain values
    if (line.trim().indexOf("|") !== -1
        && ((i + 1 < lines.length && isTableSeparator(lines[i + 1]))
            || (i > 0 && (isTableSeparator(lines[i - 1]) || lines[i - 1].trim().indexOf("|") !== -1)))) {
      var cells = splitTableRow(line)
      var plainCells = []
      for (var c = 0; c < cells.length; c++) plainCells.push(stripInlineMarkdown(cells[c]))
      out.push(plainCells.join("\t"))
      continue
    }

    // Headings
    var hMatch = line.match(/^\s*#{1,6}\s+(.+?)\s*#*\s*$/)
    if (hMatch) {
      out.push(stripInlineMarkdown(hMatch[1]))
      continue
    }

    // Blockquotes
    if (/^\s*>\s?/.test(line)) {
      out.push(stripInlineMarkdown(line.replace(/^\s*>\s?/, "")))
      continue
    }

    // Unordered list items -> normalize bullet to "- "
    var uMatch = line.match(/^(\s*)[-*+]\s+(.*)$/)
    if (uMatch) {
      out.push(uMatch[1] + "- " + stripInlineMarkdown(uMatch[2]))
      continue
    }

    // Ordered list items
    var oMatch = line.match(/^(\s*\d+[.)]\s+)(.*)$/)
    if (oMatch) {
      out.push(oMatch[1] + stripInlineMarkdown(oMatch[2]))
      continue
    }

    out.push(stripInlineMarkdown(line))
  }

  return out.join("\n").replace(/\n{3,}/g, "\n\n").trim()
}
