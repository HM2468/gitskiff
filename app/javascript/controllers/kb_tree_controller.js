import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Knowledge base pane: the shared file tree (modules/file_tree.css — the
// repository file tree's classes, the knowledge base's folder colors), a
// lazy-loading entry tree (mirrors the repo sidebar's toggleFolder pattern),
// node hover actions (+ / …), content search, doc opening into the kb_content
// turbo frame, and creation dialogs for [data-kb-create] triggers anywhere
// on the page. The pane itself is resized by the shared sidebar-resize
// controller (drag handle).
export default class extends Controller {
  static targets = [
    "tree",
    "searchInput",
    "searchResults",
    "node",
    "createDialog",
    "createDialogTitle",
    "createDialogInput",
    "confirmDialog",
    "confirmDialogTitle",
    "confirmDialogMessage",
    "confirmDialogConfirm",
  ]
  static values = { baseUrl: String }

  _childLoads = new WeakMap()
  _breadcrumbRequest = 0

  connect() {
    // "New doc / folder" triggers can live outside this element (the flyout menu
    // button), so creation is picked up by document-level delegation.
    this._onCreateClick = (event) => {
      const trigger = event.target.closest("[data-kb-create]")
      if (!trigger) return
      // Close the menu the item lives in — the dropdown:open event makes
      // every open dropdown close itself, portal ones included (a portaled
      // menu is not an ancestor of the trigger, so closest() can miss it).
      document.dispatchEvent(new CustomEvent("dropdown:open"))
      this._promptAndCreate(trigger.dataset.kbCreate, trigger.dataset.parentId, null)
    }
    document.addEventListener("click", this._onCreateClick)
  }

  disconnect() {
    document.removeEventListener("click", this._onCreateClick)
  }

  // -- tree: expand / collapse / open -----------------------------------------

  navigateBreadcrumb(event) {
    if (!this.hasTreeTarget || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return

    event.preventDefault()
    const link = event.currentTarget
    const entryId = link.dataset.treeEntry
    const request = ++this._breadcrumbRequest
    this.searchInputTarget.dispatchEvent(new Event("search-box:reset", { bubbles: true }))
    this._showTree()

    if (entryId === "root") {
      this._childLoads = new WeakMap()
      this.treeTarget.querySelectorAll('[data-depth="0"][data-open="true"]').forEach((node) => {
        this._removeChildren(node)
        this._setOpen(node, false)
      })
      this.treeTarget.scrollTop = 0
      return
    }

    const path = Array.from(link.closest("nav").querySelectorAll("[data-tree-entry]"))
      .map((crumb) => crumb.dataset.treeEntry)
      .filter((id) => id !== "root")
    return this._revealBreadcrumb(path.slice(0, path.indexOf(entryId) + 1), request)
  }

  restoreBreadcrumb(event) {
    if (event.target.id !== "kb_content" || !this.hasTreeTarget) return
    const url = new URL(window.location.href)
    const entryId = url.searchParams.get("tree_entry")
    if (!entryId) return

    const link = Array.from(event.target.querySelectorAll("[data-tree-entry]")).find(
      (crumb) => crumb.dataset.treeEntry === entryId
    )
    url.searchParams.delete("tree_entry")
    history.replaceState(history.state, "", url)
    link?.click()
  }

  async _revealBreadcrumb(path, request) {
    let node
    for (const id of path) {
      if (request !== this._breadcrumbRequest) return
      node = this.treeTarget.querySelector(`[data-entry-id="${CSS.escape(id)}"]`)
      if (!node) return
      if (node.dataset.entryType === "Folder") await this._expandChildren(node)
    }
    if (!node?.isConnected || request !== this._breadcrumbRequest) return
    if (node.dataset.entryType === "Document") {
      this._highlight(node)
      const tree = this.treeTarget
      const row = node.getBoundingClientRect()
      const viewport = tree.getBoundingClientRect()
      tree.scrollTop += row.top - viewport.top - tree.clientTop - (tree.clientHeight - row.height) / 2
    } else {
      node.scrollIntoView({ block: "nearest" })
    }
  }

  async nodeClick(event) {
    if (event.target.closest("button")) return

    const node = event.currentTarget
    if (node.dataset.entryType === "Document") {
      this._openDocById(node.dataset.entryId)
      this._highlight(node)
    }
    if (node.dataset.hasChildren === "true" || node.dataset.entryType === "Folder") {
      await this._toggleChildren(node)
    }
  }

  openDoc(event) {
    if (event.target.closest("button")) return
    const entryId = event.currentTarget.dataset.entryId
    this._openDocById(entryId)
    // Flat-list rows and search snippets reuse this action; keep the
    // matching tree/search node selected when one is on screen.
    const node = this.element.querySelector(`.file-tree-row[data-entry-id="${entryId}"]`)
    if (node) this._highlight(node)
  }

  _openDocById(entryId) {
    const frame = document.getElementById("kb_content")
    if (frame) {
      // Opening from a search hit carries the query along so the doc body
      // can highlight and scroll to the phrase matches.
      const doc = `${this.baseUrlValue}/docs/${entryId}`
      frame.src = this._searchQuery ? `${doc}?q=${encodeURIComponent(this._searchQuery)}` : doc
    }
    const url = new URL(window.location.href)
    url.searchParams.set("doc", entryId)
    history.replaceState({}, "", url)
  }

  async _toggleChildren(node) {
    if (node.dataset.open === "true") {
      this._removeChildren(node)
      this._setOpen(node, false)
      return
    }

    await this._expandChildren(node)
  }

  _expandChildren(node) {
    if (node.dataset.open === "true") return
    const loads = this._childLoads
    if (!loads.has(node)) {
      loads.set(
        node,
        this._loadChildren(node, loads).finally(() => loads.delete(node))
      )
    }
    return loads.get(node)
  }

  async _loadChildren(node, loads) {
    const resp = await fetch(`${this.baseUrlValue}/entries/${node.dataset.entryId}/children`, {
      headers: { Accept: "application/json" },
    })
    if (!resp.ok) return

    const children = await resp.json()
    if (!node.isConnected || loads !== this._childLoads) return
    const depth = parseInt(node.dataset.depth, 10) + 1
    let anchor = node
    children.forEach((child) => {
      const el = this._buildNode(child, depth)
      anchor.after(el)
      anchor = el
    })
    if (children.length === 0) {
      const hint = document.createElement("div")
      hint.className = "file-tree-row file-tree-row--static file-tree-empty-hint text-xs text-gray-400"
      hint.style.setProperty("--file-tree-depth", depth + 1)
      hint.dataset.childOf = node.dataset.entryId
      hint.textContent = this._t("empty_folder")
      node.after(hint)
    }
    this._setOpen(node, true)
  }

  // Removes all descendant rows (any row with greater depth until a row of
  // equal/lower depth appears) — same walk as the repo sidebar.
  _removeChildren(node) {
    const depth = parseInt(node.dataset.depth, 10)
    let next = node.nextElementSibling
    while (next) {
      const isHint = next.classList.contains("file-tree-empty-hint")
      const nextDepth = isHint ? depth + 1 : parseInt(next.dataset.depth || "-1", 10)
      if (!isHint && (isNaN(nextDepth) || nextDepth <= depth)) break
      const toRemove = next
      next = next.nextElementSibling
      toRemove.remove()
    }
  }

  // Folder open/closed is indicated by the icon itself (repo-tree style).
  _setOpen(node, open) {
    node.dataset.open = open
    const icon = node.querySelector(".file-tree-icon")
    if (!icon || node.dataset.entryType !== "Folder") return
    icon.className = open
      ? icon.className.replace("ri-folder-fill", "ri-folder-open-fill")
      : icon.className.replace("ri-folder-open-fill", "ri-folder-fill")
  }

  // The open document's row (the shared selected look of a file tree, as
  // the open file's in the repository tree)
  _highlight(node) {
    this.element.querySelectorAll(".file-tree-row.is-selected").forEach((el) => {
      el.classList.remove("is-selected")
      el.removeAttribute("aria-current")
    })
    node.classList.add("is-selected")
    node.setAttribute("aria-current", "page")
  }

  // Client-side node markup — must stay in sync with _tree_node.html.erb.
  _buildNode(entry, depth) {
    const el = document.createElement("div")
    el.className = "file-tree-row group"
    el.style.setProperty("--file-tree-depth", depth)
    el.dataset.kbTreeTarget = "node"
    el.dataset.entryId = entry.id
    el.dataset.entryType = entry.entry_type
    el.dataset.entryName = entry.name
    el.dataset.parentId = entry.parent_id
    el.dataset.depth = depth
    el.dataset.hasChildren = entry.has_children
    el.dataset.canWrite = entry.can_write
    el.dataset.action = "click->kb-tree#nodeClick"

    const isFolder = entry.entry_type === "Folder"
    const iconClass = isFolder
      ? "ri-folder-fill"
      : entry.entry_type === "AttachFile"
        ? "ri-attachment-2"
        : "ri-file-text-line"
    // The knowledge base's folder color (amber family); a document's icon
    // keeps the file tree's neutral gray
    const iconColor = isFolder ? " kb-folder-icon" : ""
    // "+" (add child) is folder-only: documents cannot hold children.
    const addBtn = isFolder
      ? '<button type="button" class="btn-icon btn-icon-sm btn-icon-ghost" data-action="kb-tree#openAddMenu"><i class="ri-add-line"></i></button>'
      : ""
    const actions = entry.can_write
      ? `
      <span class="invisible flex h-5 flex-shrink-0 items-center gap-0.5 group-hover:visible">
        ${addBtn}
        <button type="button" class="btn-icon btn-icon-sm btn-icon-ghost" data-action="kb-tree#openActionMenu"><i class="ri-more-2-fill"></i></button>
      </span>`
      : ""

    el.innerHTML = `
      <i class="${iconClass} file-tree-icon${iconColor}"></i>
      <span class="file-tree-name${isFolder ? " kb-folder-name" : ""}"></span>
      ${actions}`
    el.querySelector(".file-tree-name").textContent = entry.name
    return el
  }

  // -- node actions: + (add child) / … (rename, move, delete) -----------------

  openAddMenu(event) {
    event.stopPropagation()
    const node = event.currentTarget.closest(".file-tree-row")
    this._showMenu(event.currentTarget, [
      { label: this._t("new_doc"), action: () => this._createUnder(node, "space") },
      { label: this._t("new_folder"), action: () => this._createUnder(node, "folder") },
    ])
  }

  openActionMenu(event) {
    event.stopPropagation()
    const node = event.currentTarget.closest(".file-tree-row")
    const items = [{ label: this._t("rename"), action: () => this._startRename(node) }]
    // Already at root — offering "move to root" would be a no-op.
    if (node.dataset.parentId !== "0") {
      items.push({ label: this._t("move_to_root"), action: () => this._move(node, 0) })
    }
    items.push({ label: this._t("delete"), danger: true, action: () => this._destroy(node) })
    this._showMenu(event.currentTarget, items)
  }

  // Lightweight one-off popup menu anchored to the trigger button.
  _showMenu(anchor, items) {
    this._closeMenu()
    const menu = document.createElement("div")
    menu.className = "dropdown-menu fixed z-50 w-44"
    menu.id = "kb-popup-menu"
    items.forEach(({ label, action, danger }) => {
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = `dropdown-item w-full text-left${danger ? " text-red-600" : ""}`
      btn.textContent = label
      btn.addEventListener("click", () => {
        this._closeMenu()
        action()
      })
      menu.appendChild(btn)
    })
    document.body.appendChild(menu)
    const rect = anchor.getBoundingClientRect()
    menu.style.left = `${Math.min(rect.left, window.innerWidth - 190)}px`
    menu.style.top = `${rect.bottom + 4}px`
    this._menuCloser = (e) => {
      if (!menu.contains(e.target)) this._closeMenu()
    }
    setTimeout(() => document.addEventListener("click", this._menuCloser), 0)
  }

  _closeMenu() {
    document.getElementById("kb-popup-menu")?.remove()
    if (this._menuCloser) {
      document.removeEventListener("click", this._menuCloser)
      this._menuCloser = null
    }
  }

  _createUnder(node, kind) {
    this._promptAndCreate(kind, node.dataset.entryId, node)
  }

  _promptAndCreate(kind, parentId, parentNode) {
    this._pendingCreate = { kind, parentId, parentNode }
    this.createDialogTitleTarget.textContent = this._t(kind === "folder" ? "new_folder" : "new_doc")
    this.createDialogInputTarget.placeholder = this._t(kind === "folder" ? "new_folder_prompt" : "new_doc_prompt")
    this.createDialogInputTarget.value = ""
    this.createDialogTarget.showModal()
    this.createDialogInputTarget.focus()
  }

  closeCreateDialog() {
    this.createDialogTarget.close()
  }

  async submitCreateDialog() {
    const { kind, parentId, parentNode } = this._pendingCreate || {}
    const name = this.createDialogInputTarget.value.trim()
    if (!kind || !name) return

    const path = kind === "folder" ? "folders" : "spaces"
    const data = await this._post(`${this.baseUrlValue}/${path}`, { name, parent_id: parentId }, "POST")
    if (!data) return

    this.closeCreateDialog()
    showFlash("notice", data.message)
    if (parentNode) {
      // Ensure the parent is expanded, then refresh its children.
      if (parentNode.dataset.open === "true") this._removeChildren(parentNode)
      parentNode.dataset.open = "false"
      parentNode.dataset.hasChildren = "true"
      await this._toggleChildren(parentNode)
    } else {
      window.location.reload()
    }
  }

  dialogBackdropClose(event) {
    if (event.target instanceof HTMLDialogElement) event.target.close()
  }

  _startRename(node) {
    const nameEl = node.querySelector(".file-tree-name")
    const input = document.createElement("input")
    input.type = "text"
    input.value = node.dataset.entryName
    input.className = "form-input form-input-sm w-full"
    nameEl.replaceChildren(input)
    input.focus()
    input.select()

    const finish = async (commit) => {
      const value = input.value.trim()
      if (commit && value && value !== node.dataset.entryName) {
        const data = await this._post(`${this.baseUrlValue}/entries/${node.dataset.entryId}`, { name: value }, "PATCH")
        if (data) {
          node.dataset.entryName = value
          showFlash("notice", data.message)
        }
      }
      nameEl.textContent = node.dataset.entryName
    }
    input.addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault()
        finish(true)
      }
      if (e.key === "Escape") finish(false)
    })
    input.addEventListener("blur", () => finish(true))
    input.addEventListener("click", (e) => e.stopPropagation())
  }

  async _move(node, targetParentId) {
    const data = await this._post(
      `${this.baseUrlValue}/entries/${node.dataset.entryId}/move`,
      { target_parent_id: targetParentId },
      "PATCH"
    )
    if (!data) return
    showFlash("notice", data.message)
    window.location.reload()
  }

  _destroy(node) {
    // A folder with children takes everything in it to the recycle bin, so
    // it asks with its own wording.
    const key = node.dataset.hasChildren === "true" ? "delete_folder_confirm" : "delete_confirm"
    this._showConfirm(key, node.dataset.entryName, this._t("delete"), () => this._destroyNode(node))
  }

  async _destroyNode(node) {
    const data = await this._post(`${this.baseUrlValue}/entries/${node.dataset.entryId}`, {}, "DELETE")
    if (!data) return
    showFlash("notice", data.message)
    if (node.dataset.open === "true") this._removeChildren(node)
    node.remove()
  }

  // The shared confirm dialog: `messageKey` holds "%{name}", rendered as
  // the bold-italic object per the app's confirm-dialog convention;
  // `label` is the title and the confirming button (delete / delete for
  // good). The action runs when the dialog is confirmed.
  _showConfirm(messageKey, name, label, action) {
    this._pendingConfirm = action
    this.confirmDialogTitleTarget.textContent = label
    this.confirmDialogConfirmTarget.textContent = label
    const message = document.createElement("span")
    const parts = this._t(messageKey).split("%{name}")
    message.append(parts[0] ?? "")
    const em = document.createElement("em")
    const strong = document.createElement("strong")
    strong.textContent = name
    em.appendChild(strong)
    message.appendChild(em)
    message.append(parts[1] ?? "")
    this.confirmDialogMessageTarget.replaceChildren(message)
    this.confirmDialogTarget.showModal()
  }

  closeConfirmDialog() {
    this.confirmDialogTarget.close()
  }

  async submitConfirmDialog() {
    const action = this._pendingConfirm
    this.closeConfirmDialog()
    if (action) await action()
  }

  // -- recycle bin ---------------------------------------------------------------

  // A folder row expands to its recycled children, one level per click. The
  // rows come back rendered (the list's own partial) and are appended after
  // the folder with a deeper data-depth, so the tree's collapse walk
  // (_removeChildren) drops them again.
  async toggleRecycleChildren(event) {
    if (event.target.closest("button")) return
    const row = event.currentTarget
    if (row.dataset.open === "true") {
      this._removeChildren(row)
      this._setOpen(row, false)
      return
    }

    // Marked open before the fetch so a second click on the same row
    // collapses it instead of loading the level twice.
    row.dataset.open = "true"
    const resp = await fetch(`${this.baseUrlValue}/entries/${row.dataset.entryId}/children?deleted=1`, {
      headers: { Accept: "text/html" },
    })
    if (!resp.ok) {
      row.dataset.open = "false"
      return
    }

    const depth = parseInt(row.dataset.depth, 10) + 1
    const template = document.createElement("template")
    template.innerHTML = await resp.text()
    let anchor = row
    template.content.querySelectorAll("[data-recycle-row]").forEach((child) => {
      child.dataset.depth = depth
      child.style.setProperty("--file-tree-depth", depth)
      anchor.after(child)
      anchor = child
    })
    this._setOpen(row, true)
  }

  // Row action menu: restore, or delete for good (behind the confirm dialog —
  // a folder takes everything recycled under it).
  openRecycleMenu(event) {
    event.stopPropagation()
    const row = event.currentTarget.closest("[data-recycle-row]")
    this._showMenu(event.currentTarget, [
      { label: this._t("restore"), action: () => this._restoreRow(row) },
      { label: this._t("permanently_delete"), danger: true, action: () => this._confirmPurge(row) },
    ])
  }

  async _restoreRow(row) {
    const data = await this._post(`${this.baseUrlValue}/entries/${row.dataset.entryId}/restore`, {}, "PUT")
    if (!data) return
    showFlash("notice", data.message)
    // An item from inside a recycled folder brings that folder back as its
    // container, and the folder's other content moves to the top of the
    // bin: the list is loaded again rather than patched.
    this._dropRecycleRow(row, row.dataset.depth !== "0")
  }

  _confirmPurge(row) {
    this._showConfirm("purge_confirm", row.dataset.entryName, this._t("permanently_delete"), () => this._purgeRow(row))
  }

  async _purgeRow(row) {
    const data = await this._post(`${this.baseUrlValue}/entries/${row.dataset.entryId}/purge`, {}, "DELETE")
    if (!data) return
    showFlash("notice", data.message)
    // An item inside a recycled folder leaves that folder's item count
    // stale, so the list is loaded again rather than patched.
    this._dropRecycleRow(row, row.dataset.depth !== "0")
  }

  // A top-level row goes away in place — a folder with the rows of its
  // expanded content; `reload` loads the list again instead.
  _dropRecycleRow(row, reload) {
    if (reload) return window.location.reload()
    if (row.dataset.open === "true") this._removeChildren(row)
    row.remove()
  }

  // -- search ------------------------------------------------------------------

  // search-box:search — the tree pane's search box (the shared one,
  // search_box_controller) announced a query after its pause; an empty one
  // brings the tree back
  search(event) {
    const query = event.detail.query
    if (!query) {
      this._showTree()
      return
    }
    this._runSearch(query)
  }

  _showTree() {
    this._searchQuery = null
    this.searchResultsTarget.classList.add("hidden")
    this.treeTarget.classList.remove("hidden")
  }

  async _runSearch(query, page = 1) {
    this._searchQuery = query
    const resp = await fetch(`${this.baseUrlValue}/search?q=${encodeURIComponent(query)}&page=${page}`, {
      headers: { Accept: "application/json" },
    })
    if (!resp.ok) return

    const results = await resp.json()
    if (!this.element.isConnected || this.searchInputTarget.value.trim() !== query) return
    this.treeTarget.classList.add("hidden")
    this.searchResultsTarget.classList.remove("hidden")
    if (page === 1) this.searchResultsTarget.replaceChildren()
    this.searchResultsTarget.querySelector("[data-kb-load-more]")?.remove()

    if (results.length === 0 && page === 1) {
      const template = this.element.querySelector("template[data-kb-search-empty]")
      this.searchResultsTarget.appendChild(template.content.cloneNode(true))
      return
    }
    // Same scripts as Gitskiff::Regex::CJK_SCRIPT_CHARACTER: such queries use substring matching
    if (page === 1 && /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]/u.test(query)) {
      const hint = document.createElement("p")
      hint.className = "px-4 py-2 text-xs text-gray-500"
      hint.textContent = this._t("substring_hint")
      this.searchResultsTarget.appendChild(hint)
    }
    let namesStarted = false
    results.forEach((entry) => {
      if (entry.match === "name" && !namesStarted) {
        const heading = document.createElement("p")
        heading.className = "px-4 py-2 text-xs font-medium text-gray-500"
        heading.textContent = this._t("name_matches")
        heading.dataset.kbNameMatches = "true"
        this.searchResultsTarget.appendChild(heading)
        namesStarted = true
      }
      const append = (node) => {
        const names =
          entry.match === "content" ? this.searchResultsTarget.querySelector("[data-kb-name-matches]") : null
        this.searchResultsTarget.insertBefore(node, names)
      }
      // Search hits are a flat list; doc rows open directly on click — and
      // so do their snippet and breadcrumb lines (same entry id).
      const node = this._buildNode(entry, 0)
      // Server-escaped title with its hits marked (title matches only).
      if (entry.title_html) node.querySelector(".file-tree-name").innerHTML = entry.title_html
      append(node)
      const clickToOpen = (el) => {
        el.dataset.entryId = entry.id
        el.dataset.action = "click->kb-tree#openDoc"
      }
      if (entry.headline) {
        // One line: the body line holding the first hit. The server escapes
        // all source text before inserting mark tags.
        const snippet = document.createElement("p")
        snippet.className = "truncate px-4 pb-2 text-xs text-gray-600 cursor-pointer"
        snippet.innerHTML = entry.headline
        snippet.title = snippet.textContent
        clickToOpen(snippet)
        append(snippet)
      }
      if (entry.breadcrumb?.length) {
        const path = document.createElement("p")
        path.className = "px-4 pb-2 text-xs text-gray-400 cursor-pointer hover:text-gray-600"
        path.textContent = entry.breadcrumb.map((folder) => folder.name).join(" / ")
        clickToOpen(path)
        append(path)
      }
    })
    if (resp.headers.get("X-Has-More") === "true") {
      const more = document.createElement("button")
      more.type = "button"
      more.className = "btn btn-sm btn-secondary m-3"
      more.dataset.kbLoadMore = "true"
      more.textContent = this._t("load_more")
      more.addEventListener("click", async () => {
        more.disabled = true
        try {
          await this._runSearch(query, page + 1)
        } finally {
          more.disabled = false
        }
      })
      this.searchResultsTarget.appendChild(more)
    }
  }

  // -- helpers -----------------------------------------------------------------

  async _post(url, payload, method) {
    const body = new FormData()
    Object.entries(payload).forEach(([key, value]) => body.append(key, value))
    body.append("_method", method.toLowerCase())

    const resp = await fetch(url, {
      method: "POST",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        Accept: "application/json",
      },
      body,
    })
    const data = await resp.json().catch(() => ({}))
    if (!resp.ok) {
      showFlash("alert", data.error || this._t("operation_failed"))
      return null
    }
    return data
  }

  _t(key) {
    return this.element.dataset[`kbI18n${key.replace(/(^|_)(\w)/g, (_, __, c) => c.toUpperCase())}`] || key
  }
}
