// Toolbar "@" picker: a dropdown with a search box and the mention
// candidates under the editor toolbar's mention button, for writers who
// never type "@" themselves. Shares the candidate requests (MentionSearch,
// with its per-editor cache) and the row rendering with the typing
// autocomplete (lib/mention_completion + lib/mention_menu).
//
//   const picker = new MentionPicker(button, {
//     url, placeholder, noResultsText,
//     onInsert: user => editor.insertMention(user),
//   })
//   picker.toggle() / open() / close() / destroy()
import { MentionSearch, DEBOUNCE_MS } from "lib/mention_search"
import { mentionItem } from "lib/mention_menu"

export class MentionPicker {
  constructor(button, { url, placeholder, noResultsText, onInsert }) {
    this.button = button
    this.placeholder = placeholder
    this.noResultsText = noResultsText
    this.onInsert = onInsert
    this.search = new MentionSearch(url)
    this.users = []
    this.active = 0
    this.timer = null
    this.request = null
    this.panel = null

    this.onOutside = this.onOutside.bind(this)
    this.onInput = this.onInput.bind(this)
    this.onKey = this.onKey.bind(this)
  }

  get isOpen() {
    return Boolean(this.panel && !this.panel.hidden)
  }

  toggle() {
    this.isOpen ? this.close() : this.open()
  }

  open() {
    this.#build()
    this.panel.hidden = false
    document.addEventListener("mousedown", this.onOutside)
    this.input.focus()
    this.input.select()
    this.#runQuery(this.#query())
    this.#position()
  }

  close() {
    if (!this.isOpen) return
    this.panel.hidden = true
    document.removeEventListener("mousedown", this.onOutside)
    clearTimeout(this.timer)
    this.request?.abort()
  }

  destroy() {
    this.close()
    this.panel?.remove()
    this.panel = null
  }

  //  Private

  // Panel: filter row + scrollable list. fixed: positioned by viewport
  // coordinates, so the editor's overflow-hidden root cannot clip it, and
  // appended inside an open <dialog> so the top layer does not hide it.
  #build() {
    if (this.panel) return

    this.panel = document.createElement("div")
    this.panel.setAttribute("role", "listbox")
    this.panel.className = "dropdown-menu dropdown-menu-w-md fixed z-50 mt-0"

    const filter = document.createElement("div")
    filter.className = "dropdown-filter"
    const filterBox = document.createElement("div")
    filterBox.className = "relative"
    const searchIcon = document.createElement("i")
    searchIcon.className =
      "ri-search-line absolute left-2 top-1/2 -translate-y-1/2 text-gray-400 text-xs pointer-events-none"
    this.input = document.createElement("input")
    this.input.type = "search"
    this.input.autocomplete = "off"
    this.input.spellcheck = false
    this.input.placeholder = this.placeholder
    this.input.setAttribute("aria-label", this.placeholder)
    this.input.addEventListener("input", this.onInput)
    this.input.addEventListener("keydown", this.onKey)
    filterBox.append(searchIcon, this.input)
    filter.append(filterBox)

    this.list = document.createElement("div")
    this.list.className = "max-h-64 overflow-y-auto py-1"

    this.panel.append(filter, this.list)
    this.panel.hidden = true
    ;(this.button.closest("dialog") || document.body).appendChild(this.panel)
  }

  onInput() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.#runQuery(this.#query()), DEBOUNCE_MS)
  }

  // Same keys the typing autocomplete takes; handled here because the panel
  // is driven from a plain input (Enter would submit the surrounding form)
  onKey(event) {
    if (!this.isOpen || event.isComposing) return

    switch (event.key) {
      case "ArrowDown":
        event.preventDefault()
        this.#move(1)
        break
      case "ArrowUp":
        event.preventDefault()
        this.#move(-1)
        break
      case "Enter":
      case "Tab":
        event.preventDefault()
        this.#choose(this.active)
        break
      case "Escape":
        event.preventDefault()
        this.close()
        this.button.focus()
        break
    }
  }

  // Click anywhere but the panel and its button closes it; the button's own
  // click then re-toggles through data-action
  onOutside(event) {
    if (this.isOpen && !this.panel.contains(event.target) && !this.button.contains(event.target)) this.close()
  }

  // The input query, normalized the way the autocomplete token is: leading
  // "@" gone (typing one in the box is natural), lowercase
  #query() {
    return this.input.value.trim().replace(/^@+/, "").toLowerCase().slice(0, 35)
  }

  async #runQuery(query) {
    this.request?.abort()
    const request = new AbortController()
    this.request = request

    const users = await this.search.search(query, request.signal)
    if (request.signal.aborted || this.request !== request || !this.isOpen) return

    this.users = users
    this.active = 0
    this.#render()
    this.#position() // the panel height changed; re-anchor and flip if needed
  }

  #render() {
    if (!this.users.length) {
      const empty = document.createElement("div")
      empty.className = "px-3 py-2 text-xs text-gray-400"
      empty.textContent = this.noResultsText
      this.list.replaceChildren(empty)
      return
    }

    this.list.replaceChildren(
      ...this.users.map((user, index) =>
        mentionItem(user, {
          selected: index === this.active,
          onPointerDown: (event) => {
            event.preventDefault()
            this.#choose(index)
          },
        })
      )
    )
  }

  #move(step) {
    if (!this.users.length) return
    this.active = (this.active + step + this.users.length) % this.users.length
    this.#render()
    this.list.children[this.active]?.scrollIntoView({ block: "nearest" })
  }

  #choose(index) {
    const user = this.users[index]
    this.close()
    if (user) this.onInsert(user)
  }

  // Below the button, right-aligned with it (it sits at the toolbar's right
  // end, so the panel grows leftward), or above when the viewport has no
  // room left
  #position() {
    const rect = this.button.getBoundingClientRect()
    const height = this.panel.offsetHeight
    const width = this.panel.offsetWidth
    const y = rect.bottom + 4 + height > window.innerHeight ? rect.top - height - 4 : rect.bottom + 4
    this.panel.style.top = `${Math.max(y, 4)}px`
    this.panel.style.left = `${Math.max(rect.right - width, 4)}px`
  }
}
