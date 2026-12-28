import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { showFlash } from "flash"

// Ticket picker for a pull request's linked tickets. The candidates endpoint
// (remoteUrl) lists the repository's linkable tickets — see
// PullRequest.linkable_tickets_for — open ones first, finished ones last;
// the menu's search box (the shared one, search_box_controller, which
// debounces and announces each query as `search-box:search`) queries it and
// scrolling to the bottom loads the next page.
//   mode "form": shared/ticket_select_list partial in the new-PR form. Multi
//     select: the hidden input holds comma-separated ids, the trigger shows
//     "ident title" chips with an × badge that removes one.
//   mode "sync": the PR sidebar "Linked tickets" section. Every toggle sends
//     the full linked set (pull_request[related_ticket_ids][]) with `url`; the
//     Turbo Stream reply replaces #pr_linked_ticket_rows and flashes. The ×
//     of a linked row (unlink) sends the set without that id.
export default class extends Controller {
  static targets = ["input", "label", "list"]
  static values = {
    mode: { type: String, default: "form" },
    url: { type: String, default: "" },
    remoteUrl: { type: String, default: "" },
    perPage: { type: Number, default: 10 },
    // [{ id, ident, title }] — the tickets already selected (form mode)
    preselected: { type: Array, default: [] },
    // [id, ...] — the linked tickets (sync mode)
    linked: { type: Array, default: [] },
  }

  #page = 1
  #query = ""
  #request = 0
  #exhausted = false
  #loading = false
  #loaded = false
  #finishedHeaderShown = false
  // id -> { ident, title } of every ticket seen or selected, so chips
  // survive remote re-fetches that drop selected rows from the DOM.
  #meta = new Map()
  #linked = new Set()

  connect() {
    this.preselectedValue.forEach((ticket) => this.#meta.set(String(ticket.id), ticket))
    this.linkedValue.forEach((id) => this.#linked.add(String(id)))
    this.#syncItemStates()
    this.#renderLabel()
  }

  // Trigger click: load the first page lazily.
  open() {
    if (!this.#loaded) this.#fetch(true)
  }

  search(event) {
    this.#query = event.detail.query
    this.#fetch(true)
  }

  // Infinite scroll.
  scroll() {
    if (this.#loading || this.#exhausted) return
    const el = this.listTarget
    if (el.scrollTop + el.clientHeight >= el.scrollHeight - 40) {
      this.#page += 1
      this.#fetch(false)
    }
  }

  // Menu item: toggle the ticket. The menu stays open for further picks.
  select(event) {
    const item = event.currentTarget
    const id = String(item.dataset.id)
    this.#meta.set(id, { ident: item.dataset.ident, title: item.dataset.title })

    if (this.modeValue === "sync") {
      this.#linked.has(id) ? this.#linked.delete(id) : this.#linked.add(id)
      this.#syncItemStates()
      this.#save()
      return
    }

    const ids = this.#selectedIds()
    const index = ids.indexOf(id)
    index >= 0 ? ids.splice(index, 1) : ids.push(id)
    this.inputTarget.value = ids.join(",")
    this.#syncItemStates()
    this.#renderLabel()
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
  }

  // × badge on a form-mode chip.
  remove(event) {
    event.stopPropagation()
    const id = String(event.currentTarget.dataset.id)
    this.inputTarget.value = this.#selectedIds()
      .filter((value) => value !== id)
      .join(",")
    this.#syncItemStates()
    this.#renderLabel()
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
  }

  // × button of a linked row in the sidebar (sync mode).
  unlink(event) {
    this.#linked.delete(String(event.currentTarget.dataset.id))
    this.#syncItemStates()
    this.#save()
  }

  #selectedIds() {
    return this.hasInputTarget
      ? this.inputTarget.value
          .split(",")
          .map((s) => s.trim())
          .filter(Boolean)
      : []
  }

  #isLinked(id) {
    return this.modeValue === "sync" ? this.#linked.has(id) : this.#selectedIds().includes(id)
  }

  #syncItemStates() {
    this.listTarget.querySelectorAll("[data-id]").forEach((el) => {
      el.classList.toggle("selected", this.#isLinked(String(el.dataset.id)))
    })
  }

  async #save() {
    const body = new URLSearchParams()
    body.append("_method", "patch")
    // An empty set must still carry the key: without it the server sees no
    // list at all and leaves the links as they are (a blank id is ignored)
    if (this.#linked.size === 0) body.append("pull_request[related_ticket_ids][]", "")
    this.#linked.forEach((id) => body.append("pull_request[related_ticket_ids][]", id))
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "text/vnd.turbo-stream.html",
        },
        body,
      })
      if (!response.ok) {
        const data = await response.json().catch(() => ({}))
        // The sidebar rows still show the server's truth: take it back.
        this.#linked = new Set(this.rowIds())
        this.#syncItemStates()
        showFlash("alert", data.error || this.listTarget.dataset.failedText)
        return
      }
      Turbo.renderStreamMessage(await response.text())
    } catch {
      this.#linked = new Set(this.rowIds())
      this.#syncItemStates()
      showFlash("alert", this.listTarget.dataset.failedText)
    }
  }

  rowIds() {
    return Array.from(this.element.querySelectorAll("[data-ticket-select-target~='row']")).map((row) =>
      String(row.dataset.id)
    )
  }

  #renderLabel() {
    if (!this.hasLabelTarget) return
    const label = this.labelTarget
    label.replaceChildren()
    const ids = this.#selectedIds()

    if (ids.length === 0) {
      const empty = document.createElement("span")
      empty.className = "text-gray-400"
      empty.textContent = label.dataset.placeholder || ""
      label.appendChild(empty)
      return
    }

    ids.forEach((id) => {
      const meta = this.#meta.get(id)
      if (!meta) return
      const chip = document.createElement("span")
      chip.className =
        "inline-flex max-w-full items-center gap-1 rounded-full bg-gray-100 py-0.5 pl-2 pr-1 text-xs text-gray-700"

      const text = document.createElement("span")
      text.className = "truncate"
      text.textContent = `${meta.ident} ${meta.title}`
      chip.appendChild(text)

      const remove = document.createElement("button")
      remove.type = "button"
      remove.dataset.id = id
      remove.dataset.action = "click->ticket-select#remove"
      remove.className =
        "flex h-4 w-4 flex-shrink-0 items-center justify-center rounded-full leading-none text-red-500 hover:text-red-700"
      remove.setAttribute("aria-label", label.dataset.removeLabel || "")
      remove.textContent = "×"
      chip.appendChild(remove)

      label.appendChild(chip)
    })
  }

  // Single entry point for every load — first page, search and scroll pages
  // alike — so the current query is always carried along. Only the latest
  // request may render: a query sent while a slower one is still in flight
  // wins.
  async #fetch(reset) {
    if (reset) {
      this.#page = 1
      this.#exhausted = false
      this.#finishedHeaderShown = false
      this.listTarget.innerHTML = `<div class="px-3 py-2 text-xs text-gray-400">${this.listTarget.dataset.loadingText}</div>`
    }
    this.#loading = true
    const request = ++this.#request

    const url = new URL(this.remoteUrlValue, window.location.origin)
    if (this.#query) url.searchParams.set("q", this.#query)
    url.searchParams.set("page", String(this.#page))
    url.searchParams.set("per_page", String(this.perPageValue))

    try {
      const response = await fetch(url, { headers: { Accept: "application/json" } })
      const data = await response.json()
      if (request !== this.#request) return
      const items = data.items || []
      // A short page means there is no next page (open tickets come before
      // the finished ones, so a page never ends early).
      if (items.length < this.perPageValue) this.#exhausted = true
      if (reset) this.listTarget.innerHTML = ""
      if (items.length === 0 && reset) {
        const empty = document.createElement("div")
        empty.className = "px-3 py-2 text-xs text-gray-400"
        empty.textContent = this.#query ? this.listTarget.dataset.emptyText : this.listTarget.dataset.noRepoTicketsText
        this.listTarget.appendChild(empty)
      } else {
        items.forEach((ticket) => this.listTarget.appendChild(this.#buildItem(ticket)))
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

  #buildItem(ticket) {
    // Finished tickets (resolved / rejected) follow the open ones under a
    // header; the header is shown once per search.
    if (ticket.finished && !this.#finishedHeaderShown) {
      this.#finishedHeaderShown = true
      const header = document.createElement("div")
      header.className = "dropdown-header"
      header.textContent = this.listTarget.dataset.finishedLabel
      this.listTarget.appendChild(header)
    }

    const button = document.createElement("button")
    // A two-line row: whitespace-normal lifts the shared item's nowrap, the
    // ident stays on the first line (items-start, same line height as the
    // title) and the title wraps into the second line, clamped there; the
    // full title stays in the tooltip.
    button.type = "button"
    button.className = `dropdown-item w-full text-left items-start whitespace-normal min-h-14 ${this.#isLinked(String(ticket.id)) ? "selected" : ""} ${ticket.finished ? "opacity-60" : ""}`
    button.title = ticket.title
    button.dataset.action = "click->ticket-select#select"
    button.dataset.id = ticket.id
    button.dataset.ident = ticket.ident
    button.dataset.title = ticket.title

    const ident = document.createElement("span")
    ident.className = "flex-shrink-0 font-mono text-xs leading-5 text-gray-500"
    ident.textContent = ticket.ident

    const title = document.createElement("span")
    title.className = "min-w-0 flex-1 line-clamp-2"
    title.textContent = ticket.title

    button.append(ident, title)
    return button
  }
}
