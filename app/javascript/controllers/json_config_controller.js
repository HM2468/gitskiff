import { Controller } from "@hotwired/stimulus"

// Highlighted read-only JSON that turns into a CodeMirror editor on click.
// The editor element carries the code-editor controller attributes; the
// controller is attached only when editing starts, so the editor loads lazily.
export default class extends Controller {
  static targets = ["preview", "editor"]

  edit() {
    if (this.editorTarget.dataset.controller) return

    this.previewTarget.hidden = true
    this.editorTarget.hidden  = false
    this.editorTarget.dataset.codeEditorAutofocusValue = "true"
    this.editorTarget.dataset.controller = "code-editor"
  }

  editOnKey(event) {
    if (event.key === "Enter" || event.key === " ") {
      event.preventDefault()
      this.edit()
    }
  }
}
