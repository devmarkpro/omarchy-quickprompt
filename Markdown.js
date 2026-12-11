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

  // Split around inline code spans (`...`) before applying emphasis so markdown
  // symbols inside backticks stay literal.
  var result = ""
  var idx = 0
  var len = src.length
  while (idx < len) {
    var tick = src.indexOf("`", idx)
    if (tick === -1) {
      result += formatNonCodeSpan(escapeHtml(src.slice(idx)), accentHex)
      break
    }
    if (tick > idx) {
      result += formatNonCodeSpan(escapeHtml(src.slice(idx, tick)), accentHex)
    }
    var closeTick = src.indexOf("`", tick + 1)
    if (closeTick === -1) {
      // Unclosed backtick (common mid-stream): render remainder safely as text
      result += formatNonCodeSpan(escapeHtml(src.slice(tick)), accentHex)
      break
    }
    var codeContent = escapeHtml(src.slice(tick + 1, closeTick))
    var attrs = ""
    if (face) attrs += ' face="' + face + '"'
    if (codeHex) attrs += ' color="' + codeHex + '"'
    result += "<font" + attrs + ">" + codeContent + "</font>"
    idx = closeTick + 1
  }
  return result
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
