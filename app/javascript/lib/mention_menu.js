// The @mention candidate list, in the app-wide dropdown style
// (.dropdown-menu / .dropdown-item, .selected for the active row). Shared by
// the CodeMirror editors (lib/mention_completion) and plain textareas
// (controllers/mention_textarea_controller); they decide when to show it and
// insert the chosen user.
//
//   const menu = new MentionMenu(editorElement, user => insert(user))
//   menu.show(users, { top, bottom, left })   // viewport coordinates of the "@"
//   menu.handleKey(event)                     // true when the key was consumed
//   menu.hide(); menu.destroy()
//
// mentionItem(user, { selected, onPointerDown }) renders one candidate row;
// lib/mention_picker (the toolbar picker) reuses it.

// One candidate row: avatar, name, @username, with the app dropdown-item
// styles and the mousedown-choose behavior (mousedown, not click, so the
// editor keeps its focus and caret).
export function mentionItem(user, { selected, onPointerDown }) {
  const item = document.createElement("button")
  item.type = "button"
  item.tabIndex = -1
  item.setAttribute("role", "option")
  item.setAttribute("aria-selected", String(selected))
  item.className = `dropdown-item${selected ? " selected" : ""}`
  item.addEventListener("mousedown", onPointerDown)

  const name = document.createElement("span")
  name.className = "min-w-0 truncate font-medium"
  name.textContent = user.name
  name.title = user.name
  const username = document.createElement("span")
  username.className = "ml-auto shrink-0 text-xs font-normal text-gray-500"
  username.textContent = `@${user.username}`

  item.append(mentionAvatar(user), name, username)
  return item
}

// Same fallback as the user selects: the image, else the colored initial
export function mentionAvatar(user) {
  const letter = () => {
    const span = document.createElement("span")
    span.className =
      "w-5 h-5 rounded-full text-white text-2xs font-bold select-none inline-flex items-center justify-center flex-shrink-0"
    span.style.backgroundColor = user.avatar_color || "#6B7280"
    span.textContent = (user.name || user.username || "?").charAt(0).toUpperCase()
    return span
  }
  if (!user.avatar_url) return letter()

  const img = document.createElement("img")
  img.src = user.avatar_url
  img.alt = ""
  img.className = "w-5 h-5 rounded-full object-cover flex-shrink-0"
  img.onerror = () => img.replaceWith(letter())
  return img
}

export class MentionMenu {
  constructor(anchor, onChoose) {
    this.anchor = anchor
    this.onChoose = onChoose
    this.users = []
    this.active = 0
    this.element = null
  }

  get isOpen() {
    return Boolean(this.element && !this.element.hidden && this.users.length)
  }

  show(users, coords) {
    this.users = users
    this.active = 0
    this.#render()
    this.#position(coords)
  }

  hide() {
    this.users = []
    if (this.element) this.element.hidden = true
  }

  destroy() {
    this.element?.remove()
    this.element = null
    this.users = []
  }

  // ↑/↓ move, Enter/Tab choose, Esc close; anything else is left to the editor
  handleKey(event) {
    if (!this.isOpen || event.isComposing) return false

    switch (event.key) {
      case "ArrowDown":
      case "ArrowUp":
        this.#move(event.key === "ArrowDown" ? 1 : -1)
        return true
      case "Enter":
      case "Tab":
        this.#choose(this.active)
        return true
      case "Escape":
        this.hide()
        return true
      default:
        return false
    }
  }

  #move(step) {
    this.active = (this.active + step + this.users.length) % this.users.length
    this.#render()
    this.element.children[this.active]?.scrollIntoView({ block: "nearest" })
  }

  #choose(index) {
    const user = this.users[index]
    this.hide()
    if (user) this.onChoose(user)
  }

  #render() {
    if (!this.element) {
      this.element = document.createElement("div")
      this.element.setAttribute("role", "listbox")
      // fixed: placed by viewport coordinates; inside an open <dialog> so the
      // top layer does not hide it
      this.element.className = "dropdown-menu dropdown-menu-w-md fixed z-50 mt-0 max-h-64 overflow-y-auto py-1"
      ;(this.anchor.closest("dialog") || document.body).appendChild(this.element)
    }
    this.element.replaceChildren(...this.users.map((user, index) => this.#item(user, index)))
    this.element.hidden = false
  }

  #item(user, index) {
    return mentionItem(user, {
      selected: index === this.active,
      onPointerDown: (event) => {
        event.preventDefault()
        this.#choose(index)
      },
    })
  }

  // Below the "@", or above it when the viewport has no room left
  #position({ top, bottom, left }) {
    const height = this.element.offsetHeight
    const width = this.element.offsetWidth
    const y = bottom + 4 + height > window.innerHeight ? top - height - 4 : bottom + 4
    this.element.style.top = `${Math.max(y, 4)}px`
    this.element.style.left = `${Math.max(Math.min(left, window.innerWidth - width - 4), 4)}px`
  }
}
