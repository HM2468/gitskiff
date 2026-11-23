import { Controller } from "@hotwired/stimulus"

// Marks search hits inside an opened item (KB document, ticket description)
// and scrolls the first one into view. The server sends the query phrase
// (Search::Highlight::Phrase): `terms` lists, per query word, the item's
// words PG stems to it, and `joiners` the separator before each later word
// ("hyphen" must be a hyphen, "space" is any run of spaces or punctuation),
// so 'git-hook' marks as one span, never a lone 'git' or 'hook'. Substring
// queries send the literal `text`. Code is skipped unless the view opts in.
// A phrase split across elements (bold inside it) is not marked.
export default class extends Controller {
  static values = { terms: Array, joiners: Array, text: String, includeCode: Boolean }

  connect() {
    const pattern = this.#pattern()
    if (!pattern) return
    const marks = this.#textNodes().flatMap((node) => this.#wrap(node, pattern))
    marks[0]?.scrollIntoView({ block: "center" })
  }

  #pattern() {
    const escape = (value) => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    if (this.termsValue.length > 0) {
      // Longest alternative first, so "hooks" wins over "hook"; the
      // lookarounds keep a hit from starting or ending inside a longer word.
      const body = this.termsValue.map((words, index) => {
        const term = `(?:${[...words].sort((a, b) => b.length - a.length).map(escape).join("|")})`
        if (index === 0) return term
        return (this.joinersValue[index - 1] === "hyphen" ? "-" : "[^\\p{L}\\p{N}]+") + term
      }).join("")
      return new RegExp(`(?<![\\p{L}\\p{N}])${body}(?![\\p{L}\\p{N}])`, "giu")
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
