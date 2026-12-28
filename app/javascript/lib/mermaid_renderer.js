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
  constructor(reason) {
    super(reason)
    this.reason = reason
  }
}

// Mermaid mounts its markup to measure it, so whatever could make the browser
// fetch a resource is refused before rendering; cleaning the final SVG would be
// too late. Text that merely looks like a URL is only drawn, and is allowed.
const RESOURCE_SYNTAX = new RegExp(
  [
    String.raw`url\(`,
    String.raw`@import`,
    String.raw`image-set\(`,
    String.raw`<\s*(?:img|image|iframe|script|style|link|object|embed|video|audio|source|picture|input|svg)\b`,
    String.raw`!\[`, // Markdown image in a label
    String.raw`@\{[^}]*\b(?:img|icon)\s*:`, // image and icon node shapes
    String.raw`\$sprite`, // C4 image
    String.raw`(?:^|[;\n])\s*(?:properties|details)\b`, // sequence actor images
  ].join("|"),
  "i"
)

// Statements whose text becomes CSS. CSS can hide a fetch behind escapes or
// break out of its rule, so these are held to plain declarations.
const STYLE_STATEMENT =
  /(?:^|[;\n])[ \t]*(?:classDef|linkStyle|style|UpdateElementStyle|UpdateRelStyle|UpdateLayoutConfig)\b[^\n]*/gi
const UNSAFE_IN_STYLE = /[\\{}<@]|\/\/|(?:image|src|expression)\s*\(/i

// Front matter and %%{...}%% directives configure Mermaid itself. They are
// dropped, not refused: the diagram renders with the application's settings.
const FRONT_MATTER = /^\s*---[ \t]*\r?\n[\s\S]*?\r?\n[ \t]*---[ \t]*(?:\r?\n|$)/
const DIRECTIVE = /%%\s*\{[\s\S]*?\}\s*%%/g

// The source to hand to Mermaid, or a DiagramError saying why not
export function prepareSource(source) {
  if (new TextEncoder().encode(source).length > MAX_SOURCE_BYTES) throw new DiagramError("limit")
  const prepared = source
    .replace(/^\uFEFF/, "")
    .replace(FRONT_MATTER, "")
    .replace(DIRECTIVE, "")
  if (!prepared.trim()) throw new DiagramError("invalid")
  if (/%%\s*\{/.test(prepared)) throw new DiagramError("configuration")
  const styles = prepared.match(STYLE_STATEMENT) || []
  if (RESOURCE_SYNTAX.test(prepared) || styles.some((statement) => UNSAFE_IN_STYLE.test(statement))) {
    throw new DiagramError("unsupported")
  }
  return prepared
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
  "fill",
  "fill-opacity",
  "stroke",
  "stroke-width",
  "stroke-opacity",
  "stroke-dasharray",
  "stroke-dashoffset",
  "stroke-linecap",
  "stroke-linejoin",
  "color",
  "background-color",
  "font-family",
  "font-size",
  "font-weight",
  "font-style",
  "opacity",
  "text-anchor",
  "dominant-baseline",
  "text-decoration",
  "text-align",
  "white-space",
  "paint-order",
  "visibility",
  "display",
  "rx",
  "ry",
  "marker-start",
  "marker-mid",
  "marker-end",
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
    // classDef colors are !important rules: without it the theme's win
    const priority = style.getPropertyPriority(property) ? " !important" : ""
    if (STYLE_PROPERTIES.has(property) && safeValue(value)) clean.push(`${property}:${value}${priority}`)
  }
  return clean.join(";")
}

export function sanitizeSVG(svg, id, DOMPurify) {
  const fragment = DOMPurify.sanitize(svg, {
    USE_PROFILES: { svg: true, svgFilters: true },
    RETURN_DOM_FRAGMENT: true,
    FORBID_TAGS: [
      "foreignObject",
      "a",
      "image",
      "use",
      "script",
      "animate",
      "animateMotion",
      "animateTransform",
      "set",
    ],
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
    style.textContent = [...sheet.cssRules]
      .filter(
        (rule) =>
          rule.type === CSSRule.STYLE_RULE &&
          rule.selectorText
            .split(",")
            .every(
              (selector) => new RegExp(`^#${id}(?:[\\s.:>+~\\[#]|$)`).test(selector.trim()) && !/[\\<]/.test(selector)
            )
      )
      .map((rule) => `${rule.selectorText}{${cleanDeclarations(rule.style)}}`)
      .join("\n")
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
  const width = Number(
    root
      .getAttribute("viewBox")
      ?.trim()
      .split(/[\s,]+/)[2]
  )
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
    (_, prefix, label) => prefix + label.replace(/#\w+;|;(?=[ \t]+\S)/g, (token) => (token === ";" ? "#59;" : token))
  )
  if (escaped === source || (await mermaid.parse(source, { suppressErrors: true }))) return source
  return escaped
}

export function renderDiagram(source, isCurrent) {
  const task = queue.then(async () => {
    const prepared = prepareSource(source)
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
      const renderSource = await sequenceSource(mermaid, prepared)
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
