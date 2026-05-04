import { Controller } from "@hotwired/stimulus"

// SVG path data for the two icons (mirrors SVG_ICONS in ui_icons_helper.rb)
const ICON_UNFOLD = 'm8.177.677 2.896 2.896a.25.25 0 0 1-.177.427H8.75v1.25a.75.75 0 0 1-1.5 0V4H5.104a.25.25 0 0 1-.177-.427L7.823.677a.25.25 0 0 1 .354 0ZM7.25 10.75a.75.75 0 0 1 1.5 0V12h2.146a.25.25 0 0 1 .177.427l-2.896 2.896a.25.25 0 0 1-.354 0l-2.896-2.896A.25.25 0 0 1 5.104 12H7.25v-1.25Zm-5-2a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM6 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 6 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM12 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 12 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5Z'
const ICON_FOLD   = 'M10.896 2H8.75V.75a.75.75 0 0 0-1.5 0V2H5.104a.25.25 0 0 0-.177.427l2.896 2.896a.25.25 0 0 0 .354 0l2.896-2.896A.25.25 0 0 0 10.896 2ZM8.75 15.25a.75.75 0 0 1-1.5 0V14H5.104a.25.25 0 0 1-.177-.427l2.896-2.896a.25.25 0 0 1 .354 0l2.896 2.896a.25.25 0 0 1-.177.427H8.75v1.25Zm-6.5-6.5a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM6 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 6 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM12 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 12 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5Z'

function makeSvg(pathD) {
  return `<svg aria-hidden="true" focusable="false" viewBox="0 0 16 16" width="14" height="14" fill="currentColor" style="vertical-align:text-bottom;display:inline-block;overflow:visible"><path d="${pathD}"></path></svg>`
}

export default class extends Controller {
  static targets = ["content", "chevron", "chevronIcon", "chevronTip", "expandBtn", "expandIcon", "expandTip"]
  static values  = {
    collapsed:          { type: Boolean, default: false },
    owner:              String,
    repo:               String,
    sha:                String,
    path:               String,
    expanded:           { type: Boolean, default: false },
    i18nExpand:         String,
    i18nCollapse:       String,
    i18nExpandFile:     String,
    i18nCollapseFile:   String
  }

  // Chevron: collapse/expand the whole diff block
  toggle() {
    this.collapsedValue = !this.collapsedValue
    if (!this.hasContentTarget) return
    if (this.collapsedValue) {
      this.contentTarget.style.display = "none"
      if (this.hasChevronIconTarget) this.chevronIconTarget.innerHTML = '<i class="ri-arrow-right-s-line text-lg"></i>'
      if (this.hasChevronTipTarget)  this.chevronTipTarget.textContent = this.i18nExpandFileValue
    } else {
      this.contentTarget.style.display = ""
      if (this.hasChevronIconTarget) this.chevronIconTarget.innerHTML = '<i class="ri-arrow-down-s-line text-lg"></i>'
      if (this.hasChevronTipTarget)  this.chevronTipTarget.textContent = this.i18nCollapseFileValue
    }
  }

  // Unfold/fold button: expand full file or collapse back to diff-only
  async toggleExpand(event) {
    event.stopPropagation()

    if (this.expandedValue) {
      // Already expanded — collapse back to original diff
      this._restoreDiff()
      return
    }

    // Mark as expanded immediately to prevent double-clicks
    this.expandedValue = true
    const btn = event.currentTarget
    btn.disabled = true

    const url = `/${this.ownerValue}/${this.repoValue}/commit_file?sha=${encodeURIComponent(this.shaValue)}&path=${encodeURIComponent(this.pathValue)}`

    try {
      const resp = await fetch(url, {
        headers: { Accept: "application/json", "X-Requested-With": "XMLHttpRequest" }
      })
      if (!resp.ok) throw new Error("fetch failed")
      const data = await resp.json()

      if (!this.hasContentTarget) return

      // Save original HTML so we can restore on collapse
      const unifiedTbody = this.contentTarget.querySelector(".diff-table tbody")
      const splitTbodyL  = this.contentTarget.querySelector(".diff-split-pane-l tbody")
      const splitTbodyR  = this.contentTarget.querySelector(".diff-split-pane-r tbody")

      this._originalUnified = unifiedTbody?.innerHTML
      this._originalSplitL  = splitTbodyL?.innerHTML
      this._originalSplitR  = splitTbodyR?.innerHTML

      if (unifiedTbody && data.unified_html) unifiedTbody.innerHTML = data.unified_html
      if (splitTbodyL  && data.split_html_l) splitTbodyL.innerHTML  = data.split_html_l
      if (splitTbodyR  && data.split_html_r) splitTbodyR.innerHTML  = data.split_html_r

      // Switch icon to fold and update tooltip
      this._setExpandIcon(true)
      btn.disabled = false
    } catch (_) {
      btn.disabled = false
      this.expandedValue = false
    }
  }

  _restoreDiff() {
    if (!this.hasContentTarget) return
    const unifiedTbody = this.contentTarget.querySelector(".diff-table tbody")
    const splitTbodyL  = this.contentTarget.querySelector(".diff-split-pane-l tbody")
    const splitTbodyR  = this.contentTarget.querySelector(".diff-split-pane-r tbody")
    if (unifiedTbody && this._originalUnified != null) unifiedTbody.innerHTML = this._originalUnified
    if (splitTbodyL  && this._originalSplitL  != null) splitTbodyL.innerHTML  = this._originalSplitL
    if (splitTbodyR  && this._originalSplitR  != null) splitTbodyR.innerHTML  = this._originalSplitR
    this.expandedValue = false
    this._setExpandIcon(false)
  }

  _setExpandIcon(folded) {
    if (this.hasExpandIconTarget) {
      this.expandIconTarget.innerHTML = makeSvg(folded ? ICON_FOLD : ICON_UNFOLD)
    }
    if (this.hasExpandTipTarget) {
      this.expandTipTarget.textContent = folded ? this.i18nCollapseValue : this.i18nExpandValue
    }
  }
}
