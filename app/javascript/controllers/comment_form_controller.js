import { Controller } from "@hotwired/stimulus"

// New-comment form of the discussion panel: Cancel clears the editor.
export default class extends Controller {
  static targets = ["editor"]

  cancel() {
    const editor = this.application.getControllerForElementAndIdentifier(
      this.editorTarget.querySelector("[data-controller~='markdown-editor']"),
      "markdown-editor"
    )
    editor?.setContent("")
    editor?.showWrite()
    document.activeElement?.blur()
    this.element.querySelector("#discussion_comments_error")?.replaceChildren()
  }
}
