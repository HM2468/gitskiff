import { Controller } from "@hotwired/stimulus"

// Custom select built on the shared `dropdown` controller markup
// (button + .dropdown-menu) with a hidden input holding the submitted
// value. Wrap structure:
//
//   <div data-controller="select-option" data-select-option-field-value="phase">
//     <div class="relative" data-controller="dropdown">
//       <button data-action="click->dropdown#toggle">
//         <span data-select-option-label>...</span>
//       </button>
//       <div data-dropdown-target="menu" class="dropdown-menu ...">
//         <button class="dropdown-item" data-value="x" data-action="select-option#select">...</button>
//       </div>
//     </div>
//     <input type="hidden" data-field="phase">
//   </div>
export default class extends Controller {
  static values = { field: String }

  select(event) {
    const item = event.currentTarget

    if (this.fieldValue) {
      const hidden = this.element.querySelector(`input[data-field='${this.fieldValue}']`)
      if (hidden) hidden.value = item.dataset.value
    }

    const label = this.element.querySelector("[data-select-option-label]")
    if (label) {
      label.textContent = item.textContent.trim()
      label.title = label.textContent
    }

    const menu = item.closest("[data-dropdown-target='menu']")
    if (menu) {
      menu.querySelectorAll(".dropdown-item").forEach((el) => {
        el.classList.toggle("selected", el === item)
      })
      menu.classList.add("hidden")
    }
  }
}
