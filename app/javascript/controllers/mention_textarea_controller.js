import { Controller } from "@hotwired/stimulus"
import { MentionSearch, MENTION_BEFORE_CARET, DEBOUNCE_MS, mentionText } from "lib/mention_search"

// @mention autocomplete for a plain <textarea> (PR inline comments, replies
// and comment edits; CodeMirror editors use lib/mention_completion instead).
//
//   <textarea data-controller="mention-textarea"
//             data-mention-textarea-url-value="<%= mention_candidates_path %>"></textarea>
//
// Typing "@" (outside code and quotes) lists the candidates under the caret:
// ↑/↓ to move, Enter/Tab to insert "@username ", Esc to close.

// Styles copied onto the mirror element that measures the caret position
const MIRROR_PROPS = [
  "boxSizing", "width", "borderTopWidth", "borderRightWidth", "borderBottomWidth", "borderLeftWidth",
  "paddingTop", "paddingRight", "paddingBottom", "paddingLeft", "fontStyle", "fontVariant", "fontWeight",
  "fontSize", "lineHeight", "fontFamily", "letterSpacing", "wordSpacing", "tabSize", "textIndent",
]

export default class extends Controller {
  static values = { url: String }

  connect() {
    this._search = new MentionSearch(this.urlValue)
    this._composing = false
    this._listeners = {
      input:            () => { if (!this._composing) this._schedule() },
      keydown:          (event) => this._keydown(event),
      blur:             () => { this._blurTimer = setTimeout(() => this._close(), 150) },
      compositionstart: () => { this._composing = true; this._close() },
      compositionend:   () => { this._composing = false; this._schedule() },
    }
    Object.entries(this._listeners).forEach(([ name, fn ]) => this.element.addEventListener(name, fn))
  }

  disconnect() {
    Object.entries(this._listeners || {}).forEach(([ name, fn ]) => this.element.removeEventListener(name, fn))
    clearTimeout(this._timer)
    clearTimeout(this._blurTimer)
    this._request?.abort()
    this._close()
    this._menu?.remove()
    this._menu = null
  }

  //  Lookup

  _schedule() {
    clearTimeout(this._timer)
    const token = this._currentToken()
    if (!token) return this._close()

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
    if (users.length === 0) return this._close()

    this._open(token, users)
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

  //  Menu

  _open(token, users) {
    this._token = token
    this._users = users
    this._active = 0
    this._render()
    this._position()
  }

  _close() {
    this._users = null
    if (this._menu) this._menu.hidden = true
  }

  get _isOpen() {
    return Boolean(this._users && this._menu && !this._menu.hidden)
  }

  _render() {
    if (!this._menu) {
      this._menu = document.createElement("div")
      this._menu.setAttribute("role", "listbox")
      this._menu.className = "fixed z-50 max-h-64 w-72 overflow-y-auto rounded-md border border-gray-200 bg-white py-1 shadow-lg"
      document.body.appendChild(this._menu)
    }

    this._menu.replaceChildren(...this._users.map((user, index) => this._option(user, index)))
    this._menu.hidden = false
  }

  _option(user, index) {
    const option = document.createElement("div")
    option.setAttribute("role", "option")
    option.setAttribute("aria-selected", String(index === this._active))
    option.className = "flex cursor-pointer items-center gap-2 px-3 py-1.5" + (index === this._active ? " bg-gray-100" : "")
    option.addEventListener("mousedown", (event) => {
      event.preventDefault() // keep the textarea focused
      this._choose(index)
    })

    const name = document.createElement("span")
    name.className = "min-w-0 flex-1 truncate text-sm text-gray-900"
    name.textContent = user.name
    name.title = user.name
    const username = document.createElement("span")
    username.className = "shrink-0 text-xs text-gray-500"
    username.textContent = `@${user.username}`

    option.append(this._avatar(user), name, username)
    return option
  }

  _avatar(user) {
    if (user.avatar_url) {
      const img = document.createElement("img")
      img.src = user.avatar_url
      img.alt = ""
      img.className = "h-5 w-5 shrink-0 rounded-full object-cover"
      return img
    }
    const initial = document.createElement("span")
    initial.className = "flex h-5 w-5 shrink-0 items-center justify-center rounded-full bg-gray-200 text-2xs text-gray-600"
    initial.textContent = (user.name || user.username).charAt(0).toUpperCase()
    return initial
  }

  _keydown(event) {
    if (!this._isOpen || event.isComposing) return

    switch (event.key) {
      case "ArrowDown":
      case "ArrowUp": {
        event.preventDefault()
        const step = event.key === "ArrowDown" ? 1 : -1
        this._active = (this._active + step + this._users.length) % this._users.length
        this._render()
        this._menu.children[this._active]?.scrollIntoView({ block: "nearest" })
        break
      }
      case "Enter":
      case "Tab":
        event.preventDefault()
        this._choose(this._active)
        break
      case "Escape":
        event.preventDefault()
        event.stopPropagation()
        this._close()
        break
    }
  }

  // Replaces the "@query" with "@username "; execCommand keeps native undo
  _choose(index) {
    const user = this._users?.[index]
    if (!user) return

    const el = this.element
    const text = mentionText(user)
    el.focus()
    el.setSelectionRange(this._token.from, el.selectionStart)
    if (!document.execCommand("insertText", false, text)) {
      el.setRangeText(text, this._token.from, el.selectionEnd, "end")
      el.dispatchEvent(new Event("input", { bubbles: true }))
    }
    this._close()
  }

  //  Caret position (mirror element with the same text metrics)

  _position() {
    const coords = this._caretCoordinates(this._token.from)
    const menuHeight = this._menu.offsetHeight
    const below = coords.bottom + 4
    const top = below + menuHeight > window.innerHeight ? coords.top - menuHeight - 4 : below
    this._menu.style.top = `${Math.max(top, 4)}px`
    this._menu.style.left = `${Math.min(coords.left, window.innerWidth - this._menu.offsetWidth - 4)}px`
  }

  _caretCoordinates(position) {
    const el = this.element
    const style = window.getComputedStyle(el)
    const mirror = document.createElement("div")
    MIRROR_PROPS.forEach(prop => { mirror.style[prop] = style[prop] })
    Object.assign(mirror.style, {
      position: "absolute", visibility: "hidden", top: "0", left: "-9999px",
      whiteSpace: "pre-wrap", overflowWrap: "break-word",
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
