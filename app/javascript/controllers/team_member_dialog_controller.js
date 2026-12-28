import { Controller } from "@hotwired/stimulus"

// Shared dialogs for per-row member actions (change role / edit remark), so
// the list doesn't render one dialog per row. Triggers pass the dialog id via
// data-team-member-dialog-dialog-param and carry data-url, data-name and
// optionally data-role-id / data-remark; open() points the dialog's form at
// the row and pre-fills its fields.
export default class extends Controller {
  open(event) {
    // Row menus are portaled to body to escape the table's overflow clipping.
    // Their controller travels with them; shared dialogs stay in the table.
    const dialog = document.getElementById(event.params.dialog)
    if (!dialog) return

    const { url, name, roleId, remark } = event.currentTarget.dataset
    const form = dialog.querySelector("form")
    form.action = url
    dialog.querySelectorAll("[data-member-name]").forEach((el) => {
      el.textContent = name
    })
    const remarkInput = form.querySelector("[name='remark']")
    if (remarkInput) remarkInput.value = remark || ""
    if (roleId) this.selectRole(form, roleId)
    document.dispatchEvent(new CustomEvent("dropdown:open"))
    dialog.showModal()
  }

  close(event) {
    event.currentTarget.closest("dialog")?.close()
  }

  backdropClose(event) {
    if (event.target.tagName === "DIALOG") event.target.close()
  }

  // Sync the ui_select_dropdown inside the form without toggling its menu.
  selectRole(form, roleId) {
    const select = form.querySelector("[data-controller~='select-dropdown']")
    if (!select) return
    const options = Array.from(select.querySelectorAll("[data-select-dropdown-target='option']"))
    const option = options.find((el) => el.dataset.value === roleId) || options[0]
    if (!option) return
    select.querySelector("[data-select-dropdown-target='input']").value = option.dataset.value
    select.querySelector("[data-select-dropdown-target='label']").textContent = option.dataset.label
    options.forEach((el) => el.classList.toggle("selected", el === option))
  }
}
