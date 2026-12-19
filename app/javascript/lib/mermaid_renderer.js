// Untrusted Markdown never controls initialization, callbacks or HTML labels.
export const MAX_SOURCE_BYTES = 32 * 1024
export const MAX_DIAGRAMS = 10
let dependencies
let queue = Promise.resolve()
let sequence = 0
let activeTheme

export function diagramTheme() {
  return ["navy", "forest", "charcoal"].includes(document.documentElement.dataset.theme) ? "dark" : "default"
}

export class DiagramError extends Error {
  constructor(reason) { super(reason); this.reason = reason }
}

export function validateSource(source) {
  if (new TextEncoder().encode(source).length > MAX_SOURCE_BYTES) throw new DiagramError("limit")
  if (!source.trim()) throw new DiagramError("invalid")
  // Mermaid permits directives inside comments and YAML configuration up front.
  if (/%%\s*\{/.test(source) || /^\s*(?:\uFEFF)?---(?:\r?\n|$)/.test(source)) {
    throw new DiagramError("configuration")
  }
  // Reject resource-bearing and custom CSS syntax before Mermaid measures its
  // temporary SVG. Cleaning only the final SVG would be too late to stop fetches.
  // CSS functions require an adjacent parenthesis. Labels can say "URL (signed)".
  if (/(?:https?|ftp|data|javascript|file|blob):|\/\/|url\(|@import|<\s*(?:img|image|iframe|script|style)\b|\b(?:img|icon)\s*:|\\|(?:^|[;\n])\s*(?:classDef|linkStyle|style)\b/i.test(source)) {
    throw new DiagramError("unsupported")
  }
}

async function loadDependencies() {
  if (!dependencies) {
    dependencies = import("mermaid-local").catch(() => {
      dependencies = null
      throw new DiagramError("load")
    })
  }
  return dependencies
}

// Only presentation properties survive; user classDef/style cannot position
// content over the application or fetch resources through CSS.
const STYLE_PROPERTIES = new Set([
  "fill", "fill-opacity", "stroke", "stroke-width", "stroke-opacity",
  "stroke-dasharray", "stroke-dashoffset", "stroke-linecap", "stroke-linejoin",
  "color", "background-color", "font-family", "font-size", "font-weight", "font-style",
  "opacity", "text-anchor", "dominant-baseline", "text-decoration", "text-align",
  "white-space", "paint-order", "visibility", "display", "rx", "ry",
  "marker-start", "marker-mid", "marker-end",
])

function safeValue(value) {
  // Reject escape-based obfuscation as well as all external resource references.
  if (/[\\<>@]/.test(value) || /(?:expression|javascript|data)\s*[:(]/i.test(value)) return false
  const withoutLocalURLs = value.replace(/url\(\s*["']?#[\w:.-]+["']?\s*\)/gi, "")
  return !/url\s*\(/i.test(withoutLocalURLs)
}

function cleanDeclarations(style) {
  const clean = []
  for (const property of style) {
    const value = style.getPropertyValue(property)
    if (STYLE_PROPERTIES.has(property) && safeValue(value)) clean.push(`${property}:${value}`)
  }
  return clean.join(";")
}

export function sanitizeSVG(svg, id, DOMPurify) {
  const fragment = DOMPurify.sanitize(svg, {
    USE_PROFILES: { svg: true, svgFilters: true },
    RETURN_DOM_FRAGMENT: true,
    FORBID_TAGS: ["foreignObject", "a", "image", "use", "script", "animate", "animateMotion", "animateTransform", "set"],
    FORBID_ATTR: ["href", "xlink:href"],
  })
  const root = fragment.firstElementChild
  if (!root || root.localName !== "svg" || fragment.children.length !== 1) throw new DiagramError("invalid")

  for (const node of [root, ...root.querySelectorAll("*")]) {
    for (const attribute of [...node.attributes]) {
      if (/^on/i.test(attribute.name) || !safeValue(attribute.value)) node.removeAttribute(attribute.name)
    }
    if (node.hasAttribute("style")) node.setAttribute("style", cleanDeclarations(node.style))
  }
  for (const style of root.querySelectorAll("style")) {
    const sheet = new CSSStyleSheet()
    sheet.replaceSync(style.textContent)
    style.textContent = [...sheet.cssRules].filter(rule =>
      rule.type === CSSRule.STYLE_RULE && rule.selectorText.split(",").every(selector =>
        new RegExp(`^#${id}(?:[\\s.:>+~\\[#]|$)`).test(selector.trim()) && !/[\\<>]/.test(selector)
      )
    ).map(rule => `${rule.selectorText}{${cleanDeclarations(rule.style)}}`).join("\n")
  }
  // Mermaid's default edge-label rectangles are translucent, letting connector
  // lines show through the glyphs. An opaque padded box masks the line beneath
  // both single-line and multiline labels without changing graph coordinates.
  for (const background of root.querySelectorAll(".edgeLabel rect")) {
    background.style.setProperty("fill", "var(--editor-code-bg)", "important")
    background.style.setProperty("fill-opacity", "1", "important")
    background.style.setProperty("opacity", "1", "important")
    background.style.setProperty("stroke", "var(--editor-code-bg)", "important")
    background.style.setProperty("stroke-width", "4px", "important")
    background.style.setProperty("stroke-linejoin", "round", "important")
    background.setAttribute("rx", "2")
  }
  root.removeAttribute("height")
  root.style.removeProperty("max-width")
  const width = Number(root.getAttribute("viewBox")?.trim().split(/[\s,]+/)[2])
  if (Number.isFinite(width) && width > 0) root.style.width = `${width}px`
  root.setAttribute("role", "img")
  return root
}

async function sequenceSource(mermaid, source) {
  if (!/^\s*sequenceDiagram[ \t]*\r?\n/i.test(source)) return source

  // Mermaid treats semicolons as statement separators. Keep valid compact
  // diagrams as written and retry invalid prose labels with escaped punctuation.
  const escaped = source.replace(
    /^([ \t]*(?:[\w.-]+--?>>?[+-]?[\w.-]+|Note[ \t]+(?:over|(?:left|right) of)[ \t]+[\w., -]+)[ \t]*:)([^\r\n]*)/gim,
    (_, prefix, label) => prefix + label.replace(/#\w+;|;(?=[ \t]+\S)/g, token => token === ";" ? "#59;" : token)
  )
  if (escaped === source || await mermaid.parse(source, { suppressErrors: true })) return source
  return escaped
}

export function renderDiagram(source, isCurrent) {
  const task = queue.then(async () => {
    validateSource(source)
    if (!isCurrent()) return null
    const { mermaid, DOMPurify } = await loadDependencies()
    if (!isCurrent()) return null
    const theme = diagramTheme()
    if (activeTheme !== theme) {
      mermaid.initialize({
        startOnLoad: false,
        securityLevel: "strict",
        htmlLabels: false,
        flowchart: { htmlLabels: false },
        theme,
        fontFamily: getComputedStyle(document.body).fontFamily,
        maxTextSize: MAX_SOURCE_BYTES,
        maxEdges: 300,
        suppressErrorRendering: true,
      })
      activeTheme = theme
    }
    const id = `gs-mermaid-${++sequence}`
    const staging = document.createElement("div")
    staging.className = "markdown-mermaid-staging"
    staging.setAttribute("aria-hidden", "true")
    document.body.append(staging)
    try {
      const renderSource = await sequenceSource(mermaid, source)
      if (!isCurrent()) return null
      const { svg } = await mermaid.render(id, renderSource, staging)
      if (!isCurrent()) return null
      return sanitizeSVG(svg, id, DOMPurify)
    } catch (error) {
      if (error instanceof DiagramError) throw error
      throw new DiagramError(/maximum|maxTextSize|maxEdges|too many/i.test(String(error)) ? "limit" : "invalid")
    } finally {
      staging.remove()
    }
  })
  queue = task.catch(() => {})
  return task
}
