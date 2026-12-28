import { Controller } from "@hotwired/stimulus"

// Generic user select (shared/user_dropdown_list partial).
// Two data sources:
//   - local:  the partial renders options from its `users:` local; search
//     filters the DOM, no requests.
//   - remote: `url` value set; search queries the endpoint (q + page) and
//     scrolling to the bottom loads the next page.
// The search box of the menu is the shared one (search_box_controller): it
// debounces the typing and announces each query as `search-box:search`.
// mode "single":   picks one user, closes on select, hidden input holds the id.
// mode "multiple": toggles users; trigger shows avatar-only chips (name on
//                  hover) with an X badge to deselect; hidden input holds
//                  comma-separated ids.
export default class extends Controller {
  static targets = ["input", "label", "list", "item"]
  static values = {
    mode: { type: String, default: "single" },
    url: { type: String, default: "" },
    // Injected by the partial from ApplicationController::PAGE_SIZE_LG so the
    // page size stays defined in one place (the backend).
    perPage: { type: Number, default: 20 },
    preselected: { type: Array, default: [] },
    // Optional linkage: when an input matching refreshOn fires a change event
    // anywhere on the page, its value is sent as refreshParam and the list is
    // reloaded (selections are cleared — they may no longer be valid).
    refreshOn: { type: String, default: "" },
    refreshParam: { type: String, default: "" },
  }

  #page = 1
  #query = ""
  #request = 0
  #exhausted = false
  #loading = false
  #loaded = false
  // id -> { name, avatarUrl, avatarColor } for every selected user, so chips
  // survive remote re-fetches that drop selected rows from the DOM.
  #meta = {}

  connect() {
    this.preselectedValue.forEach((u) => {
      this.#meta[String(u.id)] = { name: u.name, avatarUrl: u.avatar_url, avatarColor: u.avatar_color }
    })
    this.#syncItemStates()
    this.#renderTrigger()
  }

  get #remote() {
    return this.urlValue.length > 0
  }

  // Trigger click (remote mode): lazy-load the first page.
  open() {
    if (this.#remote && !this.#loaded) this.#fetch({ reset: true })
  }

  // change@window handler — reload candidates when the linked input changes.
  externalChange(e) {
    if (!this.#remote || !this.refreshOnValue) return
    const src = e.target
    if (!src.matches?.(this.refreshOnValue)) return

    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set(this.refreshParamValue || src.name, src.value)
    this.urlValue = url.pathname + url.search

    this.inputTarget.value = ""
    this.#meta = {}
    this.#loaded = false
    this.#renderTrigger()
    this.#fetch({ reset: true })
  }

  search(event) {
    const q = event.detail.query
    if (!this.#remote) {
      const lq = q.toLowerCase()
      this.itemTargets.forEach((el) => {
        el.hidden = lq.length > 0 && !el.dataset.userName.toLowerCase().includes(lq)
      })
      return
    }
    this.#query = q
    this.#fetch({ reset: true })
  }

  // Infinite scroll (remote mode).
  scroll() {
    if (!this.#remote || this.#loading || this.#exhausted) return
    const el = this.listTarget
    if (el.scrollTop + el.clientHeight >= el.scrollHeight - 40) {
      this.#page += 1
      this.#fetch({ reset: false })
    }
  }

  select(e) {
    const item = e.currentTarget
    const id = String(item.dataset.userId)
    this.#meta[id] = {
      name: item.dataset.userName,
      avatarUrl: item.dataset.avatarUrl || "",
      avatarColor: item.dataset.avatarColor || "",
    }

    if (this.modeValue === "multiple") {
      const ids = this.#selectedIds()
      const idx = ids.indexOf(id)
      idx >= 0 ? ids.splice(idx, 1) : ids.push(id)
      this.inputTarget.value = ids.join(",")
    } else {
      this.inputTarget.value = id
      item.closest("[data-dropdown-target='menu']")?.classList.add("hidden")
    }
    this.#syncItemStates()
    this.#renderTrigger()
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
  }

  // Remove one selection from a chip's X badge (multiple mode).
  remove(e) {
    e.stopPropagation()
    const id = String(e.currentTarget.dataset.userId)
    this.inputTarget.value = this.#selectedIds()
      .filter((v) => v !== id)
      .join(",")
    this.#syncItemStates()
    this.#renderTrigger()
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
  }

  #selectedIds() {
    return this.inputTarget.value
      .split(",")
      .map((s) => s.trim())
      .filter(Boolean)
  }

  #syncItemStates() {
    const ids = this.#selectedIds()
    this.itemTargets.forEach((el) => {
      el.classList.toggle("selected", ids.includes(String(el.dataset.userId)))
    })
  }

  #avatarHtml(name, avatarUrl, avatarColor, cls = "w-6 h-6") {
    const letter = () => {
      const span = document.createElement("span")
      span.className = `${cls} rounded-full text-white text-xs font-bold select-none inline-flex items-center justify-center flex-shrink-0`
      span.style.backgroundColor = avatarColor || "#6B7280"
      span.textContent = (name || "?").charAt(0).toUpperCase()
      return span
    }
    if (!avatarUrl) return letter()

    const img = document.createElement("img")
    img.src = avatarUrl
    img.alt = name
    img.className = `${cls} rounded-full object-cover flex-shrink-0`
    img.onerror = () => img.replaceWith(letter())
    return img
  }

  #renderTrigger() {
    const ids = this.#selectedIds()
    const label = this.labelTarget
    label.innerHTML = ""

    if (ids.length === 0) {
      const empty = document.createElement("span")
      empty.className = "text-gray-400"
      empty.textContent = label.dataset.placeholder || ""
      label.appendChild(empty)
      return
    }

    if (this.modeValue !== "multiple") {
      const meta = this.#meta[ids[0]]
      if (!meta) return
      const wrap = document.createElement("span")
      wrap.className = "inline-flex items-center gap-2 min-w-0"
      wrap.appendChild(this.#avatarHtml(meta.name, meta.avatarUrl, meta.avatarColor, "w-5 h-5"))
      const name = document.createElement("span")
      name.className = "truncate"
      name.textContent = meta.name
      wrap.appendChild(name)
      label.appendChild(wrap)
      return
    }

    ids.forEach((id) => {
      const meta = this.#meta[id]
      if (!meta) return
      const chip = document.createElement("span")
      chip.className = "tooltip-wrap relative inline-flex flex-shrink-0"
      chip.appendChild(this.#avatarHtml(meta.name, meta.avatarUrl, meta.avatarColor, "w-6 h-6"))

      const removeBtn = document.createElement("button")
      removeBtn.type = "button"
      removeBtn.dataset.userId = id
      removeBtn.dataset.action = "click->user-select#remove"
      removeBtn.className =
        "user-chip-remove absolute -top-1.5 -right-1.5 flex h-4 w-4 items-center justify-center rounded-full bg-transparent text-red-500 hover:text-red-700"
      removeBtn.innerHTML = '<i class="ri-close-circle-fill text-sm leading-none"></i>'
      chip.appendChild(removeBtn)

      const tip = document.createElement("span")
      tip.className = "tooltip-tip tooltip-tip--below"
      tip.textContent = meta.name
      chip.appendChild(tip)

      label.appendChild(chip)
    })
  }

  // Single entry point for all remote loads — first page, search (q) and
  // infinite-scroll pages all go through here, so the current query is
  // always carried on pagination requests. Only the latest request may
  // render: a query sent while a slower one is still in flight wins.
  async #fetch({ reset }) {
    if (reset) {
      this.#page = 1
      this.#exhausted = false
      this.listTarget.innerHTML = `<div class="px-3 py-2 text-xs text-gray-400">${this.listTarget.dataset.loadingText}</div>`
    }
    this.#loading = true
    const request = ++this.#request

    const url = new URL(this.urlValue, window.location.origin)
    if (this.#query) url.searchParams.set("q", this.#query)
    url.searchParams.set("page", String(this.#page))
    url.searchParams.set("per_page", String(this.perPageValue))

    try {
      const res = await fetch(url, { headers: { Accept: "application/json" } })
      const data = await res.json()
      if (request !== this.#request) return
      const items = data.items || []
      // A short page means there is no next page — no extra empty request needed.
      if (items.length < this.perPageValue) this.#exhausted = true
      if (reset) this.listTarget.innerHTML = ""
      if (items.length === 0 && reset) {
        const empty = document.createElement("div")
        empty.className = "px-3 py-2 text-xs text-gray-400"
        empty.textContent = this.listTarget.dataset.emptyText
        this.listTarget.appendChild(empty)
      } else {
        items.forEach((u) => this.listTarget.appendChild(this.#buildItem(u)))
      }
      this.#loaded = true
    } catch {
      if (request !== this.#request) return
      if (reset) this.listTarget.innerHTML = ""
      this.#exhausted = true
    } finally {
      if (request === this.#request) this.#loading = false
    }
  }

  #buildItem(user) {
    const selected = this.#selectedIds().includes(String(user.id))
    const button = document.createElement("button")
    button.type = "button"
    button.className = `dropdown-item w-full text-left ${selected ? "selected" : ""}`
    button.dataset.action = "click->user-select#select"
    button.dataset.userSelectTarget = "item"
    button.dataset.userId = user.id
    button.dataset.userName = user.name
    button.dataset.avatarUrl = user.avatar_url || ""
    button.dataset.avatarColor = user.avatar_color || ""

    const avatar = document.createElement("span")
    avatar.className = "flex-shrink-0"
    avatar.appendChild(this.#avatarHtml(user.name, user.avatar_url, user.avatar_color))

    const name = document.createElement("span")
    name.className = "truncate font-medium"
    name.textContent = user.name

    button.append(avatar, name)
    return button
  }
}
