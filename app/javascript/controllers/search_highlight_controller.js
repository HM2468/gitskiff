import { Controller } from "@hotwired/stimulus"

// Marks search hits inside an opened item (KB document, ticket description)
// and scrolls the first one into view. The server decides what matches:
// `words` are the item's own words PG stems to a query term (full-text
// queries, marked as whole words), `text` is the literal query (substring
// queries). Code is skipped unless the view opts in.
export default class extends Controller {
  static values = { words: Array, text: String, includeCode: Boolean }

  connect() {
    const pattern = this.#pattern()
    if (!pattern) return
    const marks = this.#textNodes().flatMap((node) => this.#wrap(node, pattern))
    marks[0]?.scrollIntoView({ block: "center" })
  }

  #pattern() {
    const escape = (value) => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    if (this.wordsValue.length > 0) {
      // Longest first, so "ticket's" wins over "ticket"; the lookarounds
      // keep a hit from starting or ending inside a longer word.
      const words = [...this.wordsValue].sort((a, b) => b.length - a.length).map(escape)
      return new RegExp(`(?<![\\p{L}\\p{N}])(?:${words.join("|")})(?![\\p{L}\\p{N}])`, "giu")
    }
    return this.textValue ? new RegExp(escape(this.textValue), "giu") : null
  }

  // Replaces the text node with its text split around the hits, each hit
  // wrapped in a <mark>; returns the marks in document order.
  #wrap(node, pattern) {
    const text = node.nodeValue
    const marks = []
    const fragment = document.createDocumentFragment()
    let last = 0
    for (const match of text.matchAll(pattern)) {
      fragment.append(text.slice(last, match.index))
      const mark = document.createElement("mark")
      mark.textContent = match[0]
      fragment.append(mark)
      marks.push(mark)
      last = match.index + match[0].length
    }
    if (marks.length === 0) return marks
    fragment.append(text.slice(last))
    node.replaceWith(fragment)
    return marks
  }

  #textNodes() {
    const nodes = []
    const walker = document.createTreeWalker(this.element, NodeFilter.SHOW_TEXT, {
      acceptNode: (node) => {
        if (!/\S/.test(node.nodeValue)) return NodeFilter.FILTER_REJECT
        for (let el = node.parentElement; el && el !== this.element; el = el.parentElement) {
          if (el.tagName === "BUTTON" || el.tagName === "MARK") return NodeFilter.FILTER_REJECT
          if (!this.includeCodeValue && (el.tagName === "PRE" || el.tagName === "CODE")) return NodeFilter.FILTER_REJECT
        }
        return NodeFilter.FILTER_ACCEPT
      }
    })
    while (walker.nextNode()) nodes.push(walker.currentNode)
    return nodes
  }
}
