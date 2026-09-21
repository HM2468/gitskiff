import { Controller } from "@hotwired/stimulus"

// Multi-select label dropdown: checkbox options, comma-separated ids in a
// hidden input, colored chips in the trigger. Pairs with dropdown_controller.
export default class extends Controller {
  static targets = ["input", "chips", "placeholder", "option"]

  toggle(event) {
    const btn = event.currentTarget
    btn.classList.toggle("selected")
    this.sync()
  }

  sync() {
    const selected = this.optionTargets.filter((o) => o.classList.contains("selected"))
    this.inputTarget.value = selected.map((o) => o.dataset.id).join(",")

    this.chipsTarget.innerHTML = ""
    this.placeholderTarget.classList.toggle("hidden", selected.length > 0)

    selected.forEach((o) => {
      const chip = document.createElement("span")
      chip.className = "inline-flex items-center px-2 py-0.5 rounded-full text-xs text-white"
      chip.style.backgroundColor = `#${o.dataset.color}`
      chip.textContent = o.dataset.name
      this.chipsTarget.appendChild(chip)
    })

    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
  }
}
