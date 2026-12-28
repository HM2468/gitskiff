import { Controller } from "@hotwired/stimulus"
import { MentionSearch, MENTION_BEFORE_CARET, DEBOUNCE_MS, mentionText } from "lib/mention_search"
import { MentionMenu } from "lib/mention_menu"

// @mention autocomplete for a plain <textarea> (PR inline comments, replies
// and comment edits; CodeMirror editors use lib/mention_completion instead).
//
//   <textarea data-controller="mention-textarea"
//             data-mention-textarea-url-value="<%= mention_candidates_path %>"></textarea>
//
// Typing "@" (outside code and quotes) lists the candidates under the caret
// in the shared MentionMenu: ↑/↓ to move, Enter/Tab to insert "@username ",
// Esc to close.

// Styles copied onto the mirror element that measures the caret position
const MIRROR_PROPS = [
  "boxSizing",
  "width",
  "borderTopWidth",
  "borderRightWidth",
  "borderBottomWidth",
  "borderLeftWidth",
  "paddingTop",
  "paddingRight",
  "paddingBottom",
  "paddingLeft",
  "fontStyle",
  "fontVariant",
  "fontWeight",
  "fontSize",
  "lineHeight",
  "fontFamily",
  "letterSpacing",
  "wordSpacing",
  "tabSize",
  "textIndent",
]

export default class extends Controller {
  static values = { url: String }

  connect() {
    this._search = new MentionSearch(this.urlValue)
    this._menu = new MentionMenu(this.element, (user) => this._insert(user))
    this._composing = false
    this._listeners = {
      input: () => {
        if (!this._composing) this._schedule()
      },
      keydown: (event) => {
        if (this._menu.handleKey(event)) {
          event.preventDefault()
          event.stopPropagation()
        }
      },
      blur: () => {
        this._blurTimer = setTimeout(() => this._menu.hide(), 150)
      },
      compositionstart: () => {
        this._composing = true
        this._menu.hide()
      },
      compositionend: () => {
        this._composing = false
        this._schedule()
      },
    }
    Object.entries(this._listeners).forEach(([name, fn]) => this.element.addEventListener(name, fn))
  }

  disconnect() {
    Object.entries(this._listeners || {}).forEach(([name, fn]) => this.element.removeEventListener(name, fn))
    clearTimeout(this._timer)
    clearTimeout(this._blurTimer)
    this._request?.abort()
    this._menu?.destroy()
  }

  //  Lookup

  _schedule() {
    clearTimeout(this._timer)
    const token = this._currentToken()
    if (!token) return this._menu.hide()

    this._timer = setTimeout(() => this._lookup(token), DEBOUNCE_MS)
  }

  async _lookup(token) {
    this._request?.abort()
    const request = new AbortController()
    this._request = request

    const users = await this._search.search(token.query, request.signal)
    if (request.signal.aborted || this._request !== request || !this.element.isConnected) return

    // The text may have moved on while the request was in flight
    const current = this._currentToken()
    if (!current || current.from !== token.from || current.query !== token.query) return
    if (users.length === 0) return this._menu.hide()

    this._menu.show(users, this._caretCoordinates(token.from))
  }

  // { from, query } of the "@query" right before the caret, or null
  _currentToken() {
    const el = this.element
    if (el.selectionStart !== el.selectionEnd) return null

    const before = el.value.slice(0, el.selectionStart)
    if (this._insideCodeOrQuote(before)) return null

    const match = before.match(MENTION_BEFORE_CARET)
    return match ? { from: el.selectionStart - match[0].length, query: match[1] } : null
  }

  // Unclosed fence above, a quote line, or an open `inline code` span
  _insideCodeOrQuote(before) {
    const fences = (before.match(/^\s*(```|~~~)/gm) || []).length
    if (fences % 2 === 1) return true

    const line = before.slice(before.lastIndexOf("\n") + 1)
    if (/^\s*>/.test(line)) return true
    return (line.match(/`/g) || []).length % 2 === 1
  }

  // Replaces the "@query" with "@username "; execCommand keeps native undo
  _insert(user) {
    const token = this._currentToken()
    if (!token) return

    const el = this.element
    const text = mentionText(user)
    el.focus()
    el.setSelectionRange(token.from, el.selectionStart)
    if (!document.execCommand("insertText", false, text)) {
      el.setRangeText(text, token.from, el.selectionEnd, "end")
      el.dispatchEvent(new Event("input", { bubbles: true }))
    }
  }

  //  Caret position (mirror element with the same text metrics)

  _caretCoordinates(position) {
    const el = this.element
    const style = window.getComputedStyle(el)
    const mirror = document.createElement("div")
    MIRROR_PROPS.forEach((prop) => {
      mirror.style[prop] = style[prop]
    })
    Object.assign(mirror.style, {
      position: "absolute",
      visibility: "hidden",
      top: "0",
      left: "-9999px",
      whiteSpace: "pre-wrap",
      overflowWrap: "break-word",
    })
    mirror.textContent = el.value.slice(0, position)
    const marker = document.createElement("span")
    marker.textContent = "@"
    mirror.appendChild(marker)
    document.body.appendChild(mirror)

    const rect = el.getBoundingClientRect()
    const lineHeight = parseFloat(style.lineHeight) || parseFloat(style.fontSize) * 1.4
    const top = rect.top + marker.offsetTop - el.scrollTop
    const left = rect.left + marker.offsetLeft - el.scrollLeft
    mirror.remove()
    return { top, bottom: top + lineHeight, left }
  }
}
