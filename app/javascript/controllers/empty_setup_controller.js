// Swaps the clone URL protocol (HTTPS / SSH) across the empty-repository
// quick-setup card. The server renders the HTTPS variant, so the page works
// without JS; the tabs only rewrite the URL text in place.
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "url", "httpsTab", "sshTab" ]
  static values = { httpsUrl: String, sshUrl: String }

  selectHttps() {
    this._apply(this.httpsUrlValue, this.httpsTabTarget, this.sshTabTarget)
  }

  selectSsh() {
    this._apply(this.sshUrlValue, this.sshTabTarget, this.httpsTabTarget)
  }

  // Mirrors the ref-selector tab idiom: tab-active / tab-inactive classes.
  _apply(url, activeTab, inactiveTab) {
    this.urlTargets.forEach(node => {
      node.textContent = url
      // Keep the truncation tooltip (if any) in sync with the swapped URL.
      if (node.hasAttribute("title")) node.setAttribute("title", url)
    })
    activeTab.classList.add("tab-active")
    activeTab.classList.remove("tab-inactive")
    activeTab.setAttribute("aria-pressed", "true")
    inactiveTab.classList.add("tab-inactive")
    inactiveTab.classList.remove("tab-active")
    inactiveTab.setAttribute("aria-pressed", "false")
  }
}
