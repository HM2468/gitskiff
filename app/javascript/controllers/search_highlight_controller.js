import { Controller } from "@hotwired/stimulus"

// Marks search hits inside an opened item (KB document, ticket description)
// and scrolls the first one into view. The server sends the query phrase
// (Search::Highlight::Phrase): `terms` lists, per query word, the item's
// words PG stems to it, and `joiners` the separator before each later word
// ("hyphen" must be a hyphen, "space" is any run of spaces or punctuation),
// so 'git-hook' marks as one span, never a lone 'git' or 'hook'. Substring
// queries send the literal `text`. Code is skipped unless the view opts in.
// A phrase split across elements (bold inside it) is not marked — unless the
// view names its lines (lineSelector, the code view): a hit is then found in
// the line's whole text, across the highlighter's token spans.
// The code view's own #L anchor decides where the page scrolls.
export default class extends Controller {
  static values = {
    terms: Array,
    joiners: Array,
    text: String,
    includeCode: Boolean,
    caseSensitive: Boolean,
    lineSelector: String,
    scroll: { type: Boolean, default: true },
  }

  connect() {
    const pattern = this.#pattern()
    if (!pattern) return
    const marks = this.#groups().flatMap((nodes) => this.#wrap(nodes, pattern))
    if (!this.scrollValue || (this.lineSelectorValue && window.location.hash)) return
    marks[0]?.scrollIntoView({ block: "center" })
  }

  #pattern() {
    const escapeRegExp = (value) => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    if (this.termsValue.length > 0) {
      // Longest alternative first, so "hooks" wins over "hook"; the
      // lookarounds keep a hit from starting or ending inside a longer word.
      const body = this.termsValue
        .map((words, index) => {
          const term = `(?:${[...words]
            .sort((a, b) => b.length - a.length)
            .map(escapeRegExp)
            .join("|")})`
          if (index === 0) return term
          return (this.joinersValue[index - 1] === "hyphen" ? "-" : "[^\\p{L}\\p{N}]+") + term
        })
        .join("")
      return new RegExp(`(?<![\\p{L}\\p{N}])${body}(?![\\p{L}\\p{N}])`, "giu")
    }
    return this.textValue ? new RegExp(escapeRegExp(this.textValue), this.caseSensitiveValue ? "gu" : "giu") : null
  }

  // The text nodes a hit may run across: one line's, else each node alone
  #groups() {
    if (!this.lineSelectorValue) return this.#textNodes(this.element).map((node) => [node])
    return [...this.element.querySelectorAll(this.lineSelectorValue)].map((line) => this.#textNodes(line))
  }

  // Finds the hits in the nodes' joined text and wraps each node's part of
  // them in a <mark>; returns the marks in document order.
  #wrap(nodes, pattern) {
    const hits = [
      ...nodes
        .map((node) => node.nodeValue)
        .join("")
        .matchAll(pattern),
    ].map((match) => [match.index, match.index + match[0].length])
    const marks = []
    let offset = 0
    for (const node of nodes) {
      const text = node.nodeValue
      const start = offset
      offset += text.length
      const parts = hits
        .filter(([from, to]) => from < offset && to > start)
        .map(([from, to]) => [Math.max(from - start, 0), Math.min(to - start, text.length)])
      if (parts.length === 0) continue

      const fragment = document.createDocumentFragment()
      let last = 0
      for (const [from, to] of parts) {
        fragment.append(text.slice(last, from))
        const mark = document.createElement("mark")
        mark.textContent = text.slice(from, to)
        fragment.append(mark)
        marks.push(mark)
        last = to
      }
      fragment.append(text.slice(last))
      node.replaceWith(fragment)
    }
    return marks
  }

  // Within a line, blank nodes count: they are the spaces between tokens
  #textNodes(root) {
    const nodes = []
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: (node) => {
        if (!this.lineSelectorValue && !/\S/.test(node.nodeValue)) return NodeFilter.FILTER_REJECT
        for (let el = node.parentElement; el && el !== root; el = el.parentElement) {
          if (el.tagName === "BUTTON" || el.tagName === "MARK") return NodeFilter.FILTER_REJECT
          if (!this.includeCodeValue && (el.tagName === "PRE" || el.tagName === "CODE")) return NodeFilter.FILTER_REJECT
        }
        return NodeFilter.FILTER_ACCEPT
      },
    })
    while (walker.nextNode()) nodes.push(walker.currentNode)
    return nodes
  }
}
