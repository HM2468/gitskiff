import { Controller } from "@hotwired/stimulus"
import { showFlash, renderMessageWithEmphasis } from "flash"

// Repository picker (shared/repo_select_list partial): the shared `dropdown`
// controller with the repo-header switcher items (shared/repo_dropdown_list,
// button mode; each option carries data-repo-id / data-repo-label). Picking an
// option updates the trigger label, then
//   input target present (form mode): the hidden input gets the id (0 =
//     none) and fires a change event;
//   url value set (sync mode): ticket[repo_id] is PUT to the URL right away,
//     the server message is flashed and the hint under the trigger is
//     re-rendered from `hintTemplate` ("%{repo}" → the bold-italic label), or
//     `noneHint` while no repository is selected.
export default class extends Controller {
  static targets = ["label", "text", "icon", "input", "hint", "search", "list", "noResults"]
  static values = {
    url: { type: String, default: "" },
    failed: { type: String, default: "" },
    hintTemplate: { type: String, default: "" },
    noneHint: { type: String, default: "" },
  }

  // What the server last confirmed (the option rendered as selected), so a
  // failed request can put the trigger back.
  #selected = { id: "0", label: "" }

  connect() {
    const current = this.#options().find((option) => option.classList.contains("selected"))
    if (current) this.#selected = { id: current.dataset.repoId, label: current.dataset.repoLabel }
  }

  open() {
    if (this.listTarget.closest(".dropdown-menu").classList.contains("hidden")) return
    this.searchTarget.dispatchEvent(new CustomEvent("search-box:reset", { bubbles: true }))
    this.#filterOptions("")
    this.searchTarget.focus()
  }

  select(event) {
    const option = event.currentTarget
    const { repoId, repoLabel } = option.dataset
    this.#markSelected(option)
    this.#renderLabel(repoId, repoLabel)
    option.closest(".dropdown-menu")?.classList.add("hidden")

    if (this.hasInputTarget) {
      this.inputTarget.value = repoId
      this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
      return
    }
    this.#sync(repoId, repoLabel)
  }

  filter(event) {
    this.#filterOptions(event.detail.query)
  }

  chooseFirst(event) {
    if (event.isComposing) return
    event.preventDefault()
    this.#filterOptions(event.currentTarget.value)
    if (event.currentTarget.value.trim()) {
      this.#options()
        .find((option) => option.dataset.repoId !== "0" && !option.classList.contains("hidden"))
        ?.click()
    }
  }

  #filterOptions(value) {
    const query = value.trim().toLowerCase()
    let matches = 0
    this.#options().forEach((option) => {
      const matchesQuery = [option.dataset.repoLabel, option.title].some((text) => text.toLowerCase().includes(query))
      option.classList.toggle("hidden", !matchesQuery)
      if (matchesQuery && option.dataset.repoId !== "0") matches++
    })
    this.noResultsTarget.classList.toggle("hidden", !query || matches > 0)
    this.listTarget.scrollTop = 0
  }
  #options() {
    return Array.from(this.element.querySelectorAll(".dropdown-item[data-repo-id]"))
  }

  #markSelected(option) {
    this.#options().forEach((el) => el.classList.toggle("selected", el === option))
  }

  #renderLabel(id, label) {
    const none = id === "0"
    this.labelTarget.classList.toggle("text-gray-400", none)
    if (this.hasIconTarget) this.iconTarget.classList.toggle("hidden", none)
    this.textTarget.textContent = none ? this.labelTarget.dataset.placeholder || "" : label
    this.textTarget.title = none ? "" : label
  }

  #renderHint(label) {
    if (!this.hasHintTarget) return
    // Same bold-italic rendering as the server-side hint (flash_message_content).
    const text = label ? this.hintTemplateValue.replace("%{repo}", `"${label}"`) : this.noneHintValue
    renderMessageWithEmphasis(this.hintTarget, text)
  }

  async #sync(id, label) {
    const body = new URLSearchParams()
    body.append("_method", "put")
    body.append("ticket[repo_id]", id)
    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body,
      })
      const data = await resp.json().catch(() => ({}))
      if (!resp.ok) {
        this.#restore()
        showFlash("alert", data.error || this.failedValue)
        return
      }
      this.#selected = { id, label }
      this.#renderHint(label)
      showFlash("notice", data.message)
    } catch {
      this.#restore()
      showFlash("alert", this.failedValue)
    }
  }

  #restore() {
    this.#markSelected(this.#options().find((option) => option.dataset.repoId === this.#selected.id))
    this.#renderLabel(this.#selected.id, this.#selected.label)
  }
}
