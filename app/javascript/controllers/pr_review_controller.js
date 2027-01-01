import { Controller } from "@hotwired/stimulus"
import { showFlash } from "flash"

// Inline review comments on the PR "Files changed" tab.
//
// Attached to the files panel root. Delegates events so it keeps working on
// rows loaded later by the infinite-scroll loader:
//   - hover over a commentable diff row shows a "+" gutter button
//   - clicking it inserts a comment form row under that line
//   - submit POSTs to the comments endpoint with nested
//     comment[diff_position_attributes], then reloads the page
export default class extends Controller {
  static values = {
    url: String, // comments endpoint
    targetId: Number, // pull request id
    baseSha: String,
    startSha: String,
    headSha: String,
    placeholder: String,
    submitLabel: String,
    cancelLabel: String,
    mentionUrl: String, // mention_candidates endpoint for the @mention autocomplete
    postFailedMessage: String,
  }

  connect() {
    this._over = this._over.bind(this)
    this._out = this._out.bind(this)
    this._click = this._click.bind(this)
    this.element.addEventListener("mouseover", this._over)
    this.element.addEventListener("mouseout", this._out)
    this.element.addEventListener("click", this._click)

    this._placeThreads()
    // Diff rows stream in via the infinite-scroll loader — retry placement
    // whenever new file blocks land.
    this._observer = new MutationObserver(() => this._placeThreads())
    this._observer.observe(this.element, { childList: true, subtree: true })
  }

  disconnect() {
    this.element.removeEventListener("mouseover", this._over)
    this.element.removeEventListener("mouseout", this._out)
    this.element.removeEventListener("click", this._click)
    this._observer?.disconnect()
  }

  // Move each server-rendered thread under its matching diff row.
  _placeThreads() {
    const stash = this.element.querySelector("[data-pr-review-threads]")
    if (!stash) return

    stash.querySelectorAll(".pr-review-thread").forEach((thread) => {
      const fileBlock = this._findFileBlock(thread.dataset.filePath, thread.dataset.oldPath)
      if (!fileBlock) return

      const row = this._findRow(fileBlock, thread.dataset.newLine, thread.dataset.oldLine)
      if (!row) return

      const colCount = row.children.length
      const threadRow = document.createElement("tr")
      threadRow.className = "pr-review-thread-row"
      const cell = document.createElement("td")
      cell.colSpan = colCount
      cell.className = "p-2 bg-(--app-content-bg)"
      cell.appendChild(thread)
      thread.classList.remove("hidden")
      threadRow.appendChild(cell)
      row.after(threadRow)
      this._clampToViewport(thread, row)
    })
  }

  // Wide diffs overflow their scroll container; a colspan cell spans the full
  // table width, dragging comment boxes off-screen. Pin the box to the
  // visible area instead (sticky + clamp to the scroller's client width).
  _clampToViewport(box, row) {
    const scroller = row.closest(".overflow-x-auto")
    if (!box || !scroller) return
    box.style.position = "sticky"
    box.style.left = "8px"
    box.style.maxWidth = `${scroller.clientWidth - 16}px`
  }

  _findFileBlock(filePath, oldPath) {
    return this.element.querySelector(
      `[data-pr-review-file-path="${CSS.escape(filePath || "")}"], [data-pr-review-old-path="${CSS.escape(oldPath || "")}"]`
    )
  }

  _findRow(fileBlock, newLine, oldLine) {
    if (newLine) {
      const row = fileBlock.querySelector(`tr[data-new-line="${CSS.escape(newLine)}"]`)
      if (row) return row
    }
    if (oldLine) return fileBlock.querySelector(`tr[data-old-line="${CSS.escape(oldLine)}"]`)
    return null
  }

  _row(event) {
    const row = event.target.closest("tr[data-new-line], tr[data-old-line]")
    return row && row.closest(".pr-review-table") ? row : null
  }

  _over(event) {
    const row = this._row(event)
    if (!row || row.querySelector(".pr-review-add-btn")) return
    const cell = row.querySelector("td.diff-code")
    if (!cell) return
    const btn = document.createElement("button")
    btn.type = "button"
    btn.className = "pr-review-add-btn"
    btn.textContent = "+"
    cell.prepend(btn)
  }

  _out(event) {
    const row = this._row(event)
    if (!row) return
    if (row.contains(event.relatedTarget)) return
    row.querySelector(".pr-review-add-btn")?.remove()
  }

  _click(event) {
    const btn = event.target.closest(".pr-review-add-btn")
    if (!btn) return
    event.preventDefault()
    const row = btn.closest("tr")
    btn.remove()
    this._openForm(row)
  }

  _openForm(row) {
    // one open form at a time
    this.element.querySelector(".pr-review-form-row")?.remove()

    const fileBlock = row.closest("[data-pr-review-file-path]")
    if (!fileBlock) return

    // Same shell as .pr-review-thread rows so form and threads align.
    const colCount = row.children.length
    const formRow = document.createElement("tr")
    formRow.className = "pr-review-form-row"
    formRow.innerHTML = `
      <td colspan="${colCount}" class="p-2 bg-(--app-content-bg)">
        <div class="border border-(--app-panel-border) rounded-lg bg-theme-200 p-3">
          <textarea class="form-input w-full !h-auto min-h-[72px] text-sm font-sans" rows="3"
                    placeholder="${this.placeholderValue}"></textarea>
          <div class="flex gap-2 mt-2">
            <button type="button" class="btn btn-sm btn-primary" data-pr-review-submit>${this.submitLabelValue}</button>
            <button type="button" class="btn btn-sm btn-secondary" data-pr-review-cancel>${this.cancelLabelValue}</button>
          </div>
        </div>
      </td>`
    row.after(formRow)
    this._clampToViewport(formRow.querySelector("td > div"), row)

    const textarea = formRow.querySelector("textarea")
    if (this.mentionUrlValue) {
      textarea.dataset.mentionTextareaUrlValue = this.mentionUrlValue
      textarea.dataset.controller = "mention-textarea"
    }
    textarea.focus()

    formRow.querySelector("[data-pr-review-cancel]").addEventListener("click", () => formRow.remove())
    formRow.querySelector("[data-pr-review-submit]").addEventListener("click", () => {
      this._submit(textarea.value.trim(), row, fileBlock, formRow)
    })
  }

  async _submit(body, row, fileBlock, formRow) {
    if (!body) return

    const data = new FormData()
    data.append("comment[body]", body)
    data.append("comment[target_id]", this.targetIdValue)
    data.append("comment[target_type]", "PullRequest")
    data.append("comment[diff_position_attributes][new_path]", fileBlock.dataset.prReviewFilePath)
    data.append(
      "comment[diff_position_attributes][old_path]",
      fileBlock.dataset.prReviewOldPath || fileBlock.dataset.prReviewFilePath
    )
    if (row.dataset.newLine) data.append("comment[diff_position_attributes][new_line]", row.dataset.newLine)
    if (row.dataset.oldLine) data.append("comment[diff_position_attributes][old_line]", row.dataset.oldLine)
    data.append("comment[diff_position_attributes][base_sha]", this.baseShaValue)
    data.append("comment[diff_position_attributes][start_sha]", this.startShaValue)
    data.append("comment[diff_position_attributes][head_sha]", this.headShaValue)
    data.append("render_html", "1")

    try {
      const resp = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          Accept: "application/json",
        },
        body: data,
      })
      const json = await resp.json().catch(() => ({}))

      if (!resp.ok || json.error) {
        showFlash(
          "alert",
          Array.isArray(json.error) ? json.error.join(", ") : json.error || this.postFailedMessageValue
        )
        return
      }

      formRow.remove()
      if (json.thread_html) this._insertThread(json.thread_html, row)
    } catch {
      showFlash("alert", this.postFailedMessageValue)
    }
  }

  // Drop a freshly-created thread (server-rendered .pr-review-thread markup)
  // right under the diff row it was commented on — same wrapper shape
  // _placeThreads uses for threads present at page load.
  _insertThread(html, row) {
    const wrapper = document.createElement("template")
    wrapper.innerHTML = html.trim()
    const thread = wrapper.content.firstElementChild
    if (!thread) return

    const colCount = row.children.length
    const threadRow = document.createElement("tr")
    threadRow.className = "pr-review-thread-row"
    const cell = document.createElement("td")
    cell.colSpan = colCount
    cell.className = "p-2 bg-(--app-content-bg)"
    cell.appendChild(thread)
    threadRow.appendChild(cell)
    row.after(threadRow)
    this._clampToViewport(thread, row)
  }
}
