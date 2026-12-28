import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["tab", "panel"]
  static values = { active: { type: String, default: "" } }

  connect() {
    if (this.activeValue) this.showTab(this.activeValue)
  }

  switch(event) {
    event.preventDefault()
    const tab = event.currentTarget.dataset.tab
    this.showTab(tab)
    this.activeValue = tab
  }

  showTab(name) {
    this.tabTargets.forEach((tab) => {
      tab.classList.toggle("tab-active", tab.dataset.tab === name)
    })
    this.panelTargets.forEach((panel) => {
      panel.classList.toggle("hidden", panel.dataset.tab !== name)
    })
  }
}
