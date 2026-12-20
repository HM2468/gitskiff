import { Controller } from "@hotwired/stimulus"

// Branch / tag selector (shared/_ref_selector). The panel's search box is the
// shared one (search_box_controller): it debounces the typing and announces
// each query as `search-box:search`; an Escape in the empty box arrives as
// `search-box:escape` and closes the panel.
export default class extends Controller {
  static targets = ["trigger", "panel", "label", "icon", "search", "list", "branchesTab", "tagsTab", "panelTitle", "hiddenInput"]
  static values  = {
    branchesUrl:   String,
    tagsUrl:       String,
    currentRef:    String,
    defaultBranch: String,
    urlTemplate:   String,  // navigate to urlTemplate with {ref} replaced on select
    inputName:     String,  // update a hidden input instead of navigating
    i18nLoading:           String,
    i18nNoResults:         String,
    i18nLoadFailed:        String,
    i18nSwitchTitle:       String,
    i18nBranches:          String,
    i18nTags:              String,
  }

  connect() {
    this._currentType = "branches"
    this._cache = {}
    this._query = ""       // the query the box last announced
    this._request = 0      // only the latest request may render
    document.addEventListener("click", this._onOutsideClick)
    if (this.hasPanelTitleTarget)  this.panelTitleTarget.textContent  = this.i18nSwitchTitleValue
    if (this.hasBranchesTabTarget) this.branchesTabTarget.textContent = this.i18nBranchesValue
    if (this.hasTagsTabTarget)     this.tagsTabTarget.textContent     = this.i18nTagsValue
    this._detectRefType()
  }

  async _detectRefType() {
    const cur = this.currentRefValue
    if (!cur || !this.hasIconTarget) return
    // Check branches first; if not found, check tags
    try {
      const branchUrl = new URL(this.branchesUrlValue, location.href)
      branchUrl.searchParams.set("q", cur)
      const resp = await fetch(branchUrl, { headers: { Accept: "application/json" } })
      if (resp.ok) {
        const data = await resp.json()
        const names = (data.refs || []).map(r => r.name || r)
        if (names.includes(cur)) return  // it's a branch, icon stays as branch
      }
    } catch(_) {}
    // Not found in branches — assume tag
    this.iconTarget.className = this.iconTarget.className
      .replace(/ri-\S+/, "ri-price-tag-3-line")
  }

  disconnect() {
    document.removeEventListener("click", this._onOutsideClick)
  }

  _onOutsideClick = (e) => {
    if (!this.element.contains(e.target)) this.close()
  }

  async toggle() {
    if (this.panelTarget.classList.contains("hidden")) {
      this.panelTarget.classList.remove("hidden")
      this.triggerTarget.setAttribute("aria-expanded", "true")
      this.searchTarget.focus()
      await this._load("branches")
    } else {
      this.close()
    }
  }

  // Also the search-box:escape action (Escape in an empty box). The box is
  // emptied without searching (search-box:reset, search_box_controller), so
  // the next opening lists every ref again.
  close() {
    this.panelTarget.classList.add("hidden")
    this.triggerTarget.setAttribute("aria-expanded", "false")
    this._query = ""
    this.searchTarget.dispatchEvent(new CustomEvent("search-box:reset", { bubbles: true }))
  }

  async showBranches() {
    this._currentType = "branches"
    this.branchesTabTarget.classList.add("tab-active");    this.branchesTabTarget.classList.remove("tab-inactive")
    this.tagsTabTarget.classList.remove("tab-active");     this.tagsTabTarget.classList.add("tab-inactive")
    await this._load("branches", this._query)
  }

  async showTags() {
    this._currentType = "tags"
    this.tagsTabTarget.classList.add("tab-active");        this.tagsTabTarget.classList.remove("tab-inactive")
    this.branchesTabTarget.classList.remove("tab-active"); this.branchesTabTarget.classList.add("tab-inactive")
    await this._load("tags", this._query)
  }

  // search-box:search — the box announced a query
  async filter(event) {
    this._query = event.detail.query
    await this._load(this._currentType, this._query)
  }

  async _load(type, q = "") {
    const url = new URL(type === "branches" ? this.branchesUrlValue : this.tagsUrlValue, location.href)
    if (q) url.searchParams.set("q", q)

    const cacheKey = url.toString()
    let data = this._cache[cacheKey]
    if (data) return this._render(data)

    this.listTarget.innerHTML = `<div class="px-4 py-6 text-sm text-gray-400 text-center">${this.i18nLoadingValue}</div>`
    // Only the latest request may render: a query sent while a slower one is
    // still in flight wins
    const request = ++this._request
    try {
      const resp = await fetch(url, { headers: { Accept: "application/json" } })
      if (!resp.ok) throw new Error(`HTTP ${resp.status}`)
      data = await resp.json()
      this._cache[cacheKey] = data
      if (request !== this._request) return
    } catch(e) {
      if (request !== this._request) return
      console.error("[ref-selector] fetch failed:", e, url.toString())
      this.listTarget.innerHTML = `<div class="px-4 py-6 text-sm text-red-400 text-center">${this.i18nLoadFailedValue}</div>`
      return
    }

    this._render(data)
  }

  _render(data) {
    const refs        = data.refs || []
    const defRef      = this.defaultBranchValue
    const curRef      = this.currentRefValue
    const isBranch    = (data.type || this._currentType) === "branches"
    const iconClass   = isBranch ? "ri-git-branch-line" : "ri-price-tag-3-line"

    // sync trigger icon if the current ref is found in this list
    const names = refs.map(r => r.name || r)
    if (this.hasIconTarget && names.includes(curRef)) {
      this.iconTarget.className = this.iconTarget.className
        .replace(/ri-\S+/, iconClass)
    }
    const hasTemplate  = this.urlTemplateValue.length > 0
    const hasInputName = this.inputNameValue.length > 0
    const useButton    = hasTemplate || hasInputName

    if (refs.length === 0) {
      this.listTarget.innerHTML = `<div class="px-4 py-6 text-sm text-gray-400 text-center">${this.i18nNoResultsValue}</div>`
      return
    }

    this.listTarget.innerHTML = refs.map(ref => {
      const name      = ref.name || ref
      const isCurrent = name === curRef
      const isDefault = name === defRef && isBranch
      const badge     = isDefault
        ? `<span class="text-xs rounded-full px-2 py-0.5 flex-shrink-0 font-normal border" style="border-color:var(--color-primary);color:var(--color-primary)">default</span>`
        : ""
      const cls   = `dropdown-item${isCurrent ? " selected" : ""}`
      const inner = `<i class="${iconClass} text-sm flex-shrink-0"></i><span class="truncate flex-1">${this._escape(name)}</span>${badge}`

      if (useButton) {
        return `<button type="button" class="${cls}" data-action="click->ref-selector#_selectItem" data-ref="${this._escape(name)}">${inner}</button>`
      } else {
        return `<a href="${this._refUrl(name)}" class="${cls}">${inner}</a>`
      }
    }).join("")
  }

  _selectItem(e) {
    const btn = e.target.closest("[data-ref]")
    if (!btn) return
    const ref = btn.dataset.ref
    if (this.hasLabelTarget) {
      this.labelTarget.textContent = ref
      this.labelTarget.title = ref
    }
    this.currentRefValue = ref
    if (this.hasIconTarget) {
      const isBranch = this._currentType === "branches"
      this.iconTarget.className = this.iconTarget.className
        .replace(/ri-\S+/, isBranch ? "ri-git-branch-line" : "ri-price-tag-3-line")
    }
    this.close()

    if (this.inputNameValue.length > 0) {
      // input mode: update hidden field and fire change so parent controllers can react
      if (this.hasHiddenInputTarget) {
        this.hiddenInputTarget.value = ref
        this.hiddenInputTarget.dispatchEvent(new Event("change", { bubbles: true }))
      }
    } else {
      window.location.href = this.urlTemplateValue.replace("{ref}", encodeURIComponent(ref))
    }
  }

  _refUrl(ref) {
    const base = window.location.pathname.replace(/\/tree\/.*$/, "")
    return `${base}/tree/${encodeURIComponent(ref)}`
  }

  _escape(str) {
    return String(str).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;")
  }
}
