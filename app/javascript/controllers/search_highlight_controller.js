import { Controller } from "@hotwired/stimulus"

// Highlights the search phrase inside an opened item (KB document, ticket
// description) and scrolls the first hit into view. The server passes PG's
// own lexemes, word gaps and surrounding stop words for fulltext queries
// (no stemming here — a word matches its lexeme only through PG's stemming
// remainders via #wordMatches, exactly like Search::Highlight#word_matches?),
// or the literal text for substring queries. Code blocks and inline code are
// skipped.
export default class extends Controller {
  static values = { lexemes: Array, gaps: Array, stops: Array, text: String }

  connect() {
    const first =
      this.hasLexemesValue && this.lexemesValue.length > 0
        ? this.#highlightPhrase()
        : this.#highlightSubstring()
    if (first) first.scrollIntoView({ block: "center" })
  }

  // -- phrase mode -------------------------------------------------------------

  #highlightPhrase() {
    const lexemes = this.lexemesValue.map((lexeme) => lexeme.toLowerCase())
    const gaps = this.gapsValue || []
    const words = this.#words()
    const ranges = []
    words.forEach((word, start) => {
      if (!this.#wordMatches(word.text, lexemes[0])) return
      const chain = [start]
      const matched = gaps.every((gap, index) => {
        const candidate = words[chain[chain.length - 1] + gap]
        if (!candidate || !this.#wordMatches(candidate.text, lexemes[index + 1])) return false
        chain.push(chain[chain.length - 1] + gap)
        return true
      })
      if (!matched) return
      const [begin, end] = this.#absorbStops(words, chain[0], chain[chain.length - 1])
      // One contiguous range per chain, per text node — everything between
      // the chain's first and last word lights up (gap words, dashes and
      // commas included), exactly like render_phrase's spans.
      const span = new Map()
      for (let i = begin; i <= end; i += 1) {
        const w = words[i]
        const r = span.get(w.node) || [w.start, w.end]
        r[0] = Math.min(r[0], w.start)
        r[1] = Math.max(r[1], w.end)
        span.set(w.node, r)
      }
      span.forEach((r, node) => ranges.push([node, r[0], r[1]]))
    })
    return this.#wrapRanges(ranges)
  }

  // Whether PG's english config lexizes the document word to the query
  // lexeme — same remainders as Search::Highlight#word_matches? (probed on
  // PG 18): only the es / ed / ing / s / d / e / ly suffixes stem away,
  // -ing / -ed double the final consonant, a trailing y swaps for i, and a
  // dropped e is never restored. A bare prefix check would over-match:
  // 'Gitaly' for 'git' and 'HookService' for 'hook' both pass startsWith
  // although PG never lexizes them that way. Approximation only — R1/R2
  // suffixes like -ment (deployment → deploy, statement stays whole) are
  // not modeled; server-side marking resolves those exactly via PG.
  #wordMatches(word, lexeme) {
    const bare = word.toLowerCase().replace(/^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu, "")
    if (!bare) return false
    const forms = [bare, bare.replace(/['’]s$/u, "")]
    if (forms.some((form) => form === lexeme)) return true
    if (lexeme.endsWith("i") && forms.some((form) => form === lexeme.slice(0, -1) + "y")) return true
    return ["es", "ed", "ing", "s", "d", "e", "ly"].some((suffix) => {
      if (!bare.endsWith(suffix)) return false
      const stem = bare.slice(0, -suffix.length)
      return stem === lexeme ||
        stem === lexeme + lexeme.slice(-1) ||
        (lexeme.endsWith("e") && stem === lexeme.slice(0, -1)) ||
        (lexeme.endsWith("i") && stem === lexeme.slice(0, -1) + "y")
    })
  }

  // Stop words dropped by PG ('How' in 'How MCP works') are pulled back
  // into the hit run when the adjacent document words are those stops.
  #absorbStops(words, begin, end) {
    const stopSets = this.hasStopsValue ? this.stopsValue : []
    const leading = [...(stopSets[0] || [])].reverse()
    const trailing = [...(stopSets[1] || [])]
    while (leading.length > 0 && words[begin - 1] && words[begin - 1].text.toLowerCase() === leading[0]) {
      begin -= 1
      leading.shift()
    }
    while (trailing.length > 0 && words[end + 1] && words[end + 1].text.toLowerCase() === trailing[0]) {
      end += 1
      trailing.shift()
    }
    return [begin, end]
  }

  // -- substring mode ----------------------------------------------------------

  #highlightSubstring() {
    if (!this.hasTextValue) return null
    const needle = this.textValue.toLowerCase()
    if (!needle) return null
    const firsts = []
    this.#textNodes().forEach((node) => {
      const full = node.nodeValue.toLowerCase()
      let current = node
      let base = 0
      let index = full.indexOf(needle)
      while (index !== -1 && current) {
        const mark = document.createElement("mark")
        const target = current.splitText(index - base)
        const tail = target.splitText(needle.length)
        current.parentNode.insertBefore(mark, target)
        mark.appendChild(target)
        firsts.push(mark)
        current = tail
        base = index + needle.length
        index = full.indexOf(needle, base)
      }
    })
    return firsts[0] || null
  }

  // -- shared ------------------------------------------------------------------

  // Every word token in the element, in document order, with the text node
  // and offsets it lives at. Punctuation between words is not part of any
  // token, mirroring how the gap arithmetic counts words. Hyphenated
  // compounds split into their parts ('git-hook' is two adjacent words) —
  // PG indexes each part as its own lexeme position, so gaps stay honest;
  // apostrophe joins stay one word ('Gitaly's' lexizes as a unit).
  #words() {
    const words = []
    const token = /[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*/gu
    this.#textNodes().forEach((node) => {
      let match
      while ((match = token.exec(node.nodeValue))) {
        words.push({ text: match[0], node, start: match.index, end: match.index + match[0].length })
      }
    })
    return words
  }

  #textNodes() {
    const nodes = []
    const walker = document.createTreeWalker(this.element, NodeFilter.SHOW_TEXT, {
      acceptNode: (node) => {
        if (!/\S/.test(node.nodeValue)) return NodeFilter.FILTER_REJECT
        for (let el = node.parentElement; el && el !== this.element; el = el.parentElement) {
          if (el.tagName === "PRE" || el.tagName === "CODE") return NodeFilter.FILTER_REJECT
        }
        return NodeFilter.FILTER_ACCEPT
      }
    })
    while (walker.nextNode()) nodes.push(walker.currentNode)
    return nodes
  }

  // Wrap the hit ranges in <mark> elements. Ranges of one text node that
  // overlap or touch merge into a single mark (two chains sharing a word
  // stay one span, like merge_spans); wrapping mutates text nodes, so each
  // node's ranges are wrapped from the end backwards to keep earlier
  // offsets valid. Node order is document order, so the first mark of the
  // first marking node is the first hit in the document.
  #wrapRanges(ranges) {
    if (ranges.length === 0) return null
    const byNode = new Map()
    ranges.forEach(([node, begin, end]) => {
      if (!byNode.has(node)) byNode.set(node, [])
      byNode.get(node).push([begin, end])
    })
    let first = null
    byNode.forEach((nodeRanges, node) => {
      const merged = []
      nodeRanges.sort((a, b) => a[0] - b[0]).forEach(([begin, end]) => {
        const last = merged[merged.length - 1]
        if (last && begin <= last[1]) last[1] = Math.max(last[1], end)
        else merged.push([begin, end])
      })
      const marks = []
      ;[...merged].reverse().forEach(([begin, end]) => {
        const mark = document.createElement("mark")
        const target = node.splitText(begin)
        target.splitText(end - begin)
        node.parentNode.insertBefore(mark, target)
        mark.appendChild(target)
        marks.unshift(mark)
      })
      first ||= marks[0]
    })
    return first
  }
}
