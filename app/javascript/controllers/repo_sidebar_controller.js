import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["sidebarTree", "mainTree", "navBar", "navPath",
                    "fileSearch", "fileSearchInput", "fileSearchDropdown", "fileSearchKbd"]
  static values  = { owner: String, repo: String, ref: String, logsBase: String,
                     filesSearchUrl: String, i18nNoFiles: String }

  connect() {
    this._pathStack    = []
    this._rootHtml     = this.sidebarTreeTarget.innerHTML
    this._searchTimer  = null
    this._searchActive = false
    this._selectedIdx  = -1

    this._boundDocClick  = this._onDocClick.bind(this)
    this._boundDocKeydown = this._onDocKeydown.bind(this)
    this._boundFrameLoad = this._onBlobFrameLoad.bind(this)
    document.addEventListener("click", this._boundDocClick)
    document.addEventListener("keydown", this._boundDocKeydown)
    document.addEventListener("turbo:frame-load", this._boundFrameLoad)
    // Mark a file as open the moment it is clicked, before its frame loads
    this._boundTreeClick = this._onTreeClick.bind(this)
    this.sidebarTreeTarget.addEventListener("click", this._boundTreeClick)

    // blob page: auto-expand tree to the directory containing the current file
    const blobPath   = this.sidebarTreeTarget.dataset.blobPath
    const blobId     = this.sidebarTreeTarget.dataset.blobId
    if (blobPath) {
      this._initBlobSidebar(blobPath, blobId)
    }
  }

  disconnect() {
    document.removeEventListener("click", this._boundDocClick)
    document.removeEventListener("keydown", this._boundDocKeydown)
    document.removeEventListener("turbo:frame-load", this._boundFrameLoad)
    this.sidebarTreeTarget.removeEventListener("click", this._boundTreeClick)
    clearTimeout(this._searchTimer)
  }

  // Toggle sidebar folder open/closed on click
  async toggleFolder(event) {
    event.preventDefault()
    const link   = event.currentTarget
    const path   = link.dataset.path
    const item   = link.closest(".sidebar-folder-item")
    const depth  = parseInt(item.dataset.depth || "0")
    const icon   = link.querySelector(".sidebar-folder-icon")
    const isOpen = item.dataset.open === "true"

    if (isOpen) {
      this._removeChildren(item)
      item.dataset.open = "false"
      icon.className = icon.className.replace("ri-folder-open-fill", "ri-folder-fill")
      return
    }

    const data = await this._fetchTree(path)
    if (!data) return

    item.dataset.open = "true"
    icon.className = icon.className.replace("ri-folder-fill", "ri-folder-open-fill")

    const indent   = (depth + 1) * 12
    const fragment = document.createDocumentFragment()

    ;(data.tree?.folders || []).forEach(folder => {
      const div = document.createElement("div")
      div.className          = "sidebar-folder-item"
      div.dataset.path       = folder.raw_path
      div.dataset.depth      = depth + 1
      div.dataset.parentPath = path
      div.innerHTML = `
        <a data-action="click->repo-sidebar#toggleFolder"
           data-path="${this._esc(folder.raw_path)}"
           class="flex items-center gap-2 py-2 hover:bg-gray-100 rounded-sm mx-1 cursor-pointer group"
           style="padding-left: ${indent + 12}px;">
          <i class="ri-folder-fill repo-folder-icon text-sm flex-shrink-0 sidebar-folder-icon"></i>
          <span class="repo-folder-name truncate font-medium">${this._esc(folder.name)}</span>
        </a>`
      fragment.appendChild(div)
    })

    ;(data.tree?.files || []).forEach(file => {
      const a = document.createElement("a")
      a.href               = this._blobUrl(file)
      a.dataset.blobId     = file.blob_id || ""
      a.dataset.path       = file.raw_path || file.path || ""
      a.dataset.parentPath = path
      a.dataset.turboFrame = "blob-content"
      a.className          = "repo-tree-file flex items-center gap-2 py-2 hover:bg-gray-100 rounded-sm mx-1 cursor-pointer sidebar-child-item"
      a.style.paddingLeft  = `${indent + 12}px`
      a.innerHTML = `
        <i class="ri-file-text-line text-gray-400 text-sm flex-shrink-0"></i>
        <span class="truncate font-medium text-gray-900">${this._esc(file.name)}</span>`
      fragment.appendChild(a)
    })

    item.after(fragment)
    this._renderMain(data, path)
  }

  // Folder link clicked in main area → re-render the entire sidebar tree for that directory
  async navigateToFolder(event) {
    event.preventDefault()
    const path = event.currentTarget.dataset.path
    const data = await this._fetchTree(path)
    if (!data) return

    const parentPath = path.includes("/") ? path.split("/").slice(0, -1).join("/") : ""
    this._pathStack.push(parentPath)

    this._renderSidebar(data, path)
    this._renderMain(data, path)
    this._updateNavBar(path)
  }

  //  File search

  fileSearchFocus() {
    if (this.hasFileSearchKbdTarget) {
      this.fileSearchKbdTarget.classList.add("hidden")
    }
  }

  fileSearchInput(event) {
    clearTimeout(this._searchTimer)
    const q = event.target.value.trim()
    if (!q) {
      this._closeDropdown()
      if (this.hasFileSearchKbdTarget) {
        this.fileSearchKbdTarget.classList.remove("hidden")
      }
      return
    }
    this._searchTimer = setTimeout(() => this._runSearch(q), 200)
  }

  fileSearchKeydown(event) {
    if (!this._searchActive) return
    const items = this.fileSearchDropdownTarget.querySelectorAll("[data-file-result]")
    if (!items.length) return

    if (event.key === "ArrowDown") {
      event.preventDefault()
      this._selectedIdx = Math.min(this._selectedIdx + 1, items.length - 1)
      this._highlightResult(items)
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      this._selectedIdx = Math.max(this._selectedIdx - 1, 0)
      this._highlightResult(items)
    } else if (event.key === "Enter") {
      event.preventDefault()
      if (this._selectedIdx >= 0 && items[this._selectedIdx]) {
        items[this._selectedIdx].click()
      }
    } else if (event.key === "Escape") {
      this._closeDropdown()
      this.fileSearchInputTarget.blur()
    }
  }

  async _runSearch(query) {
    if (!this.hasFilesSearchUrlValue) return
    const url = `${this.filesSearchUrlValue}?ref=${encodeURIComponent(this.refValue)}&q=${encodeURIComponent(query)}`
    try {
      const resp = await fetch(url, { headers: { Accept: "application/json" } })
      if (!resp.ok) return
      const data = await resp.json()
      this._renderSearchResults(data.files || [], query)
    } catch(e) { /* ignore */ }
  }

  _renderSearchResults(files, query) {
    const dropdown = this.fileSearchDropdownTarget
    this._selectedIdx = -1

    if (!files.length) {
      dropdown.innerHTML = `<div class="px-4 py-3 text-sm text-gray-400">${this._esc(this.i18nNoFilesValue)}</div>`
    } else {
      dropdown.innerHTML = files.map(file => {
        const isTree = file.type === "tree"
        const path   = file.path
        const parts  = path.split("/")
        const name   = parts[parts.length - 1]
        const dir    = parts.slice(0, -1).join("/")

        // Highlight matched segments in dir and name separately
        const nameHl = this._highlight(name, query)
        const dirHl  = dir ? `<span class="text-gray-400">${this._highlight(dir, query)}/</span>` : ""
        const icon   = isTree
          ? `<i class="ri-folder-fill repo-folder-icon flex-shrink-0 text-sm"></i>`
          : `<i class="ri-file-text-line text-gray-400 flex-shrink-0 text-sm"></i>`
        const href = this._esc(isTree
          ? `/${this.ownerValue}/${this.repoValue}/tree/${this.refValue}/${path}`
          : this._blobUrl(file))

        return `<a href="${href}"
                   data-file-result
                   class="flex items-center gap-2 px-4 py-2 hover:bg-gray-100 cursor-pointer text-sm">
                  ${icon}
                  <span class="truncate min-w-0">${dirHl}<span class="text-gray-900 font-semibold">${nameHl}</span></span>
                </a>`
      }).join("")
    }

    dropdown.classList.remove("hidden")
    this._searchActive = true
  }

  _highlight(text, query) {
    if (!query) return this._esc(text)
    const safe = this._esc(text)
    const safeQ = query.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    return safe.replace(new RegExp(safeQ, "gi"), m => `<strong>${m}</strong>`)
  }

  _highlightResult(items) {
    items.forEach((el, i) => {
      el.classList.toggle("bg-blue-50", i === this._selectedIdx)
    })
    if (this._selectedIdx >= 0) {
      items[this._selectedIdx].scrollIntoView({ block: "nearest" })
    }
  }

  _closeDropdown() {
    if (this.hasFileSearchDropdownTarget) {
      this.fileSearchDropdownTarget.classList.add("hidden")
      this.fileSearchDropdownTarget.innerHTML = ""
    }
    this._searchActive = false
    this._selectedIdx  = -1
    if (this.hasFileSearchKbdTarget) {
      this.fileSearchKbdTarget.classList.remove("hidden")
    }
  }

  // The frame element keeps its original attributes across loads (Turbo
  // swaps only its content), so the open file is read from the new content.
  _onBlobFrameLoad(event) {
    if (event.target?.id !== "blob-content") return
    const path = this.hasMainTreeTarget ? this.mainTreeTarget.dataset.blobPath : null
    if (path) this._markOpenFile(path)
  }

  _onTreeClick(event) {
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    const link = event.target.closest("a.repo-tree-file[data-turbo-frame]")
    if (link) this._selectTreeFile(link, { reveal: false })
  }

  _onDocClick(e) {
    if (!this._searchActive) return
    if (this.hasFileSearchTarget && this.fileSearchTarget.contains(e.target)) return
    this._closeDropdown()
  }

  _onDocKeydown(e) {
    if (e.key !== "t" && e.key !== "T") return
    const tag = document.activeElement?.tagName
    if (tag === "INPUT" || tag === "TEXTAREA" || document.activeElement?.isContentEditable) return
    e.preventDefault()
    if (this.hasFileSearchInputTarget) {
      this.fileSearchInputTarget.focus()
      this.fileSearchInputTarget.select()
    }
  }

  // Navigate back to the root directory
  async goRoot() {
    this._pathStack = []
    const data = await this._fetchTree("")
    if (!data) {
      this.sidebarTreeTarget.innerHTML = this._rootHtml
      this._hideNavBar()
      return
    }
    this._renderSidebar(data, "")
    this._renderMain(data, "")
    this._hideNavBar()
  }

  // Navigate up one level
  async goUp() {
    const parentPath = this._pathStack.pop() ?? ""
    const data = await this._fetchTree(parentPath)
    if (!data) return

    this._renderSidebar(data, parentPath)
    this._renderMain(data, parentPath)

    if (parentPath === "") {
      this._hideNavBar()
    } else {
      this._updateNavBar(parentPath)
    }
  }

  //  Private methods

  // blob page init: load root tree then expand level by level to the file's directory
  async _initBlobSidebar(blobPath, blobId) {
    const parts = blobPath.split("/")

    if (parts.length === 1) {
      const data = await this._fetchTree("")
      if (!data) return
      this._renderSidebar(data, "")
      this._markOpenFile(blobPath, blobId)
      return
    }

    const rootData = await this._fetchTree("")
    if (!rootData) return
    this._renderSidebar(rootData, "")

    const dirParts = parts.slice(0, -1)
    for (let i = 0; i < dirParts.length; i++) {
      const dirPath = dirParts.slice(0, i + 1).join("/")
      await this._expandSidebarFolder(dirPath, i)
    }
    this._markOpenFile(blobPath, blobId)
  }

  // Expand a specific folder in the sidebar tree
  async _expandSidebarFolder(folderPath, depth) {
    const item = this.sidebarTreeTarget.querySelector(`.sidebar-folder-item[data-path="${CSS.escape(folderPath)}"]`)
    if (!item || item.dataset.open === "true") return

    const data = await this._fetchTree(folderPath)
    if (!data) return

    item.dataset.open = "true"
    const icon = item.querySelector(".sidebar-folder-icon")
    if (icon) icon.className = icon.className.replace("ri-folder-fill", "ri-folder-open-fill")

    const indent   = (depth + 1) * 12
    const fragment = document.createDocumentFragment()

    ;(data.tree?.folders || []).forEach(folder => {
      const div = document.createElement("div")
      div.className          = "sidebar-folder-item"
      div.dataset.path       = folder.raw_path
      div.dataset.depth      = depth + 1
      div.dataset.parentPath = folderPath
      div.innerHTML = `
        <a data-action="click->repo-sidebar#toggleFolder"
           data-path="${this._esc(folder.raw_path)}"
           class="flex items-center gap-2 py-2 hover:bg-gray-100 rounded-sm mx-1 cursor-pointer group"
           style="padding-left: ${indent + 12}px;">
          <i class="ri-folder-fill repo-folder-icon text-sm flex-shrink-0 sidebar-folder-icon"></i>
          <span class="repo-folder-name truncate font-medium">${this._esc(folder.name)}</span>
        </a>`
      fragment.appendChild(div)
    })

    ;(data.tree?.files || []).forEach(file => {
      const a = document.createElement("a")
      a.href               = this._blobUrl(file)
      a.dataset.blobId     = file.blob_id || ""
      a.dataset.path       = file.raw_path || file.path || ""
      a.dataset.parentPath = folderPath
      a.dataset.turboFrame = "blob-content"
      a.className          = "repo-tree-file flex items-center gap-2 py-2 hover:bg-gray-100 rounded-sm mx-1 cursor-pointer sidebar-child-item"
      a.style.paddingLeft  = `${indent + 12}px`
      a.innerHTML = `
        <i class="ri-file-text-line text-gray-400 text-sm flex-shrink-0"></i>
        <span class="truncate font-medium text-gray-900">${this._esc(file.name)}</span>`
      fragment.appendChild(a)
    })

    item.after(fragment)
  }

  // Mark the open file in the tree, matched by path (files with identical
  // content share a blob id); the blob id is only a fallback. A file opened
  // from outside the tree (search, breadcrumbs) gets its folders expanded.
  async _markOpenFile(path, blobId = null) {
    let el = this._treeFile(path, blobId)
    if (!el && path?.includes("/")) {
      const dirs = path.split("/").slice(0, -1)
      for (let i = 0; i < dirs.length; i++) await this._expandSidebarFolder(dirs.slice(0, i + 1).join("/"), i)
      el = this._treeFile(path, blobId)
    }
    if (el) this._selectTreeFile(el, { reveal: true })
  }

  _treeFile(path, blobId) {
    const tree = this.sidebarTreeTarget
    if (path) return tree.querySelector(`a.repo-tree-file[data-path="${CSS.escape(path)}"]`)
    return blobId ? tree.querySelector(`a.repo-tree-file[data-blob-id="${CSS.escape(blobId)}"]`) : null
  }

  _selectTreeFile(el, { reveal }) {
    this.sidebarTreeTarget.querySelectorAll("a.repo-tree-file.is-selected").forEach(other => {
      if (other === el) return
      other.classList.remove("is-selected")
      other.removeAttribute("aria-current")
    })
    el.classList.add("is-selected")
    el.setAttribute("aria-current", "page")
    if (reveal) this._revealInTree(el)
  }

  // Scroll the tree (only the tree) so the item sits in its middle — unless
  // it is already fully visible, so a click never makes the list jump
  _revealInTree(el) {
    const tree = this.sidebarTreeTarget
    const top = el.getBoundingClientRect().top - tree.getBoundingClientRect().top + tree.scrollTop
    const bottom = top + el.offsetHeight
    if (top >= tree.scrollTop && bottom <= tree.scrollTop + tree.clientHeight) return
    tree.scrollTop = Math.max(0, top - (tree.clientHeight - el.offsetHeight) / 2)
  }

  async _fetchTree(path) {
    const url = path
      ? `/${this.ownerValue}/${this.repoValue}/tree/${this.refValue}/${path}`
      : `/${this.ownerValue}/${this.repoValue}`
    try {
      const resp = await fetch(url, { headers: { Accept: "application/json" } })
      if (!resp.ok) return null
      return await resp.json()
    } catch(e) { return null }
  }

  _blobUrl(file) {
    const blobId   = typeof file === 'object' ? file.blob_id : file
    const filePath = typeof file === 'object' ? (file.raw_path || file.path || null) : null
    const base     = `/${this.ownerValue}/${this.repoValue}/blob/${blobId}`
    const params   = new URLSearchParams()
    params.set('ref', this.refValue)
    if (filePath) params.set('path', filePath)
    return `${base}?${params}`
  }

  _renderSidebar(data, currentPath) {
    const folders = data.tree?.folders || []
    const files   = data.tree?.files   || []
    const html    = [
      ...folders.map(folder => `
        <div class="sidebar-folder-item" data-path="${this._esc(folder.raw_path)}" data-depth="0">
          <a data-action="click->repo-sidebar#toggleFolder"
             data-path="${this._esc(folder.raw_path)}"
             class="flex items-center gap-2 px-3 py-2 hover:bg-gray-100 rounded-sm mx-1 cursor-pointer group">
            <i class="ri-folder-fill repo-folder-icon text-sm flex-shrink-0 sidebar-folder-icon"></i>
            <span class="repo-folder-name truncate font-medium">${this._esc(folder.name)}</span>
          </a>
        </div>`),
      ...files.map(file => `
        <a href="${this._esc(this._blobUrl(file))}"
           data-blob-id="${this._esc(file.blob_id || '')}"
           data-path="${this._esc(file.raw_path || file.path || '')}"
           data-turbo-frame="blob-content"
           class="repo-tree-file flex items-center gap-2 px-3 py-2 hover:bg-gray-100 rounded-sm mx-1 cursor-pointer">
          <i class="ri-file-text-line text-gray-400 text-sm flex-shrink-0"></i>
          <span class="truncate font-medium text-gray-900">${this._esc(file.name)}</span>
        </a>`)
    ].join("")
    this.sidebarTreeTarget.innerHTML = html
  }

  _renderMain(data, path) {
    const logsBase = `/${this.ownerValue}/${this.repoValue}/logs_tree/${this.refValue}`
    const logsUrl  = path ? `${logsBase}/${path}` : `${logsBase}`
    const rows     = []

    const rc = data.recent_commit
    if (rc) {
      const avatar = rc.author?.avatar_url
        ? `<img src="${this._esc(rc.author.avatar_url)}" class="w-5 h-5 rounded-full">`
        : `<span class="w-5 h-5 rounded-full bg-gray-400 flex items-center justify-center text-2xs text-white font-bold">${this._esc((rc.author?.name||"").charAt(0).toUpperCase())}</span>`
      rows.push(`
        <div class="grid items-center px-4 py-2.5 bg-[#f6f8fa] border-b border-gray-200 text-xs"
             style="grid-template-columns: 1.5rem 1fr 2fr 9rem;">
          <span>${avatar}</span>
          <a class="font-semibold text-gray-900 truncate">${this._esc(rc.author?.name||"")}</a>
          <span class="text-gray-600 truncate">${this._esc(rc.title||"")}</span>
          <div class="flex items-center gap-3 justify-end text-gray-500">
            <span class="font-mono text-(--color-primary)">${this._esc(rc.short_id||"")}</span>
          </div>
        </div>`)
    }

    ;(data.tree?.folders || []).forEach(folder => {
      rows.push(`
        <div class="grid items-center px-4 py-2 border-b border-gray-200 hover:bg-[#f6f8fa] transition-colors"
             style="grid-template-columns: 1.5rem 1fr 2fr 9rem;"
             data-path="${this._esc(folder.name)}">
          <span><i class="ri-folder-fill repo-folder-icon"></i></span>
          <a data-action="click->repo-sidebar#navigateToFolder"
             data-path="${this._esc(folder.raw_path)}"
             class="repo-folder-row-name hover:underline text-xs truncate cursor-pointer">${this._esc(folder.name)}</a>
          <span class="text-gray-500 text-xs logs-tree-commit truncate"></span>
          <span class="text-gray-400 text-xs logs-tree-time text-right whitespace-nowrap"></span>
        </div>`)
    })

    ;(data.tree?.files || []).forEach(file => {
      rows.push(`
        <div class="grid items-center px-4 py-2 border-b border-gray-200 last:border-b-0 hover:bg-[#f6f8fa] transition-colors"
             style="grid-template-columns: 1.5rem 1fr 2fr 9rem;"
             data-path="${this._esc(file.raw_path)}">
          <span class="text-gray-400"><i class="ri-file-text-line"></i></span>
          <a href="${this._esc(this._blobUrl(file))}"
             class="text-(--color-primary) hover:underline text-xs truncate cursor-pointer">${this._esc(file.name)}</a>
          <span class="text-gray-500 text-xs logs-tree-commit truncate"></span>
          <span class="text-gray-400 text-xs logs-tree-time text-right whitespace-nowrap"></span>
        </div>`)
    })

    let readmeHtml = ""
    if (data.readme) {
      readmeHtml = `
        <div class="border border-gray-200 rounded-md overflow-hidden">
          <div class="flex items-center gap-2 px-4 py-2.5 bg-[#f6f8fa] border-b border-gray-200 text-sm font-semibold text-gray-700">
            <i class="ri-file-text-line text-gray-500"></i>
            ${this._esc(data.readme.name)}
          </div>
          <div class="px-8 py-6 prose max-w-none">${data.readme.data || ""}</div>
        </div>`
    }

    // On a code page the pane is laid out as an editor (blobs/show); a
    // directory listing scrolls like a page again
    this.mainTreeTarget.classList.remove("flex", "flex-col", "overflow-hidden")
    this.mainTreeTarget.classList.add("overflow-auto")
    this.mainTreeTarget.innerHTML = `
      <div class="border border-gray-200 rounded-md overflow-hidden text-sm mb-4"
           data-controller="file-tree"
           data-file-tree-url-value="${logsUrl}">
        ${rows.join("")}
      </div>` + readmeHtml
  }

  _updateNavBar(path) {
    const parts = path.split("/")
    this.navPathTarget.textContent = "/" + parts[parts.length - 1]
    this.navBarTarget.classList.remove("hidden")
  }

  _hideNavBar() {
    this.navBarTarget.classList.add("hidden")
    this.navPathTarget.textContent = ""
  }

  _removeChildren(item) {
    const path = item.dataset.path
    let next = item.nextElementSibling
    while (next) {
      const pp = next.dataset.parentPath
      if (!pp) break
      if (pp === path || pp.startsWith(path + "/")) {
        const toRemove = next
        next = next.nextElementSibling
        toRemove.remove()
      } else { break }
    }
  }

  _esc(str) {
    return String(str||"").replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;")
  }
}
