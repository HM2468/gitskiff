import { Controller } from "@hotwired/stimulus"
import { showFlash, renderMessageWithEmphasis } from "flash"

// Repository select dropdown (shared/repo_select_list partial): a local,
// searchable list of the team's repositories next to the shared `dropdown`
// controller. Picking an option updates the trigger label, then
//   input target present (form mode): the hidden input gets the id (0 =
//     none) and fires a change event;
//   url value set (sync mode): ticket[repo_id] is PUT to the URL right away,
//     the server message is flashed and the hint under the trigger is
//     re-rendered from `hintTemplate` ("%{repo}" → the bold-italic label), or
//     `noneHint` while no repository is selected.
export default class extends Controller {
  static targets = ["search", "option", "empty", "label", "input", "hint"]
  static values = {
    url: { type: String, default: "" },
    failed: { type: String, default: "" },
    hintTemplate: { type: String, default: "" },
    noneHint: { type: String, default: "" }
  }

  // What the server last confirmed (the option rendered as selected), so a
  // failed request can put the trigger back.
  #selected = { id: "0", label: "" }

  connect() {
    const current = this.optionTargets.find((option) => option.classList.contains("selected"))
    if (current) this.#selected = { id: current.dataset.id, label: current.dataset.label }
  }

  filter() {
    const query = this.searchTarget.value.trim().toLowerCase()
    let visible = 0
    this.optionTargets.forEach((option) => {
      // The clear option ("No repository") is always available.
      const miss = !option.dataset.clear && query !== "" && !option.dataset.label.toLowerCase().includes(query)
      option.classList.toggle("hidden", miss)
      if (!miss) visible++
    })
    this.emptyTarget.classList.toggle("hidden", visible > 0)
  }

  select(event) {
    const option = event.currentTarget
    this.#markSelected(option)
    this.#renderLabel(option.dataset.id, option.dataset.label)
    option.closest(".dropdown-menu")?.classList.add("hidden")

    if (this.hasInputTarget) {
      this.inputTarget.value = option.dataset.id
      this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
      return
    }
    this.#sync(option.dataset.id, option.dataset.label)
  }

  #markSelected(option) {
    this.optionTargets.forEach((el) => el.classList.toggle("selected", el === option))
  }

  #renderLabel(id, label) {
    this.labelTarget.classList.toggle("text-gray-400", id === "0")
    this.labelTarget.innerHTML = ""
    const text = document.createElement("span")
    text.className = "truncate"
    text.textContent = id === "0" ? this.labelTarget.dataset.placeholder || "" : label
    this.labelTarget.appendChild(text)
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
          "Accept": "application/json"
        },
        body
      })
      const data = await resp.json().catch(() => ({}))
      if (!resp.ok) {
        this.#markSelected(this.optionTargets.find((option) => option.dataset.id === this.#selected.id))
        this.#renderLabel(this.#selected.id, this.#selected.label)
        showFlash("alert", data.error || this.failedValue)
        return
      }
      this.#selected = { id, label }
      this.#renderHint(label)
      showFlash("notice", data.message)
    } catch {
      this.#markSelected(this.optionTargets.find((option) => option.dataset.id === this.#selected.id))
      this.#renderLabel(this.#selected.id, this.#selected.label)
      showFlash("alert", this.failedValue)
    }
  }
}
