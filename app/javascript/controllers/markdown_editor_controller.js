import { Controller }   from "@hotwired/stimulus"
import { EditorView, basicSetup } from "codemirror"
import { EditorState }            from "@codemirror/state"
import { markdown }               from "@codemirror/lang-markdown"
import { HighlightStyle, syntaxHighlighting } from "@codemirror/language"
import { tags }         from "@lezer/highlight"
import { mentionCompletion } from "lib/mention_completion"
import { MentionPicker }   from "lib/mention_picker"
import { mentionText }     from "lib/mention_search"

// Kept in sync with MarkdownAssetsController::ALLOWED_EXT — only types the
// Markdown pipeline can actually render (images as <img>, these video
// extensions get upgraded to a <video> player by MediaLinkFilter).
const UPLOADABLE_MIME_TYPES = [
  "image/jpeg", "image/png", "image/gif", "image/webp", "image/svg+xml",
  "video/mp4", "video/ogg", "video/webm", "video/mpeg",
]

const markdownHighlight = HighlightStyle.define([
  { tag: tags.heading1,   fontSize: "1.4em", fontWeight: "700", color: "var(--app-header-fg)" },
  { tag: tags.heading2,   fontSize: "1.2em", fontWeight: "700", color: "var(--app-header-fg)" },
  { tag: tags.heading3,   fontSize: "1.1em", fontWeight: "600", color: "var(--app-header-fg)" },
  { tag: tags.heading4,   fontWeight: "600", color: "var(--app-header-fg)" },
  { tag: tags.strong,     fontWeight: "700" },
  { tag: tags.emphasis,   fontStyle: "italic" },
  { tag: tags.link,       color: "var(--color-primary)", textDecoration: "underline" },
  { tag: tags.url,        color: "var(--color-primary)" },
  { tag: tags.monospace,  fontFamily: "ui-monospace, SFMono-Regular, SF Mono, Menlo, Consolas, monospace", color: "var(--md-code-fg)", background: "var(--md-code-inline-bg)", borderRadius: "4px", padding: "0 2px" },
  { tag: tags.quote,      color: "var(--app-header-control-fg)", fontStyle: "italic" },
  { tag: tags.processingInstruction, color: "var(--color-danger)" },
  { tag: tags.comment,    color: "var(--app-header-control-fg)" },
])

const editorTheme = EditorView.theme({
  "&": {
    fontSize:     "14px",
    fontFamily:   "ui-sans-serif, system-ui, -apple-system, sans-serif",
    background:   "var(--app-content-bg)",
  },
  ".cm-content": {
    padding:    "12px 16px",
    lineHeight: "1.6",
    // Overridable per instance via --md-editor-min-height on .markdown-editor
    minHeight:  "var(--md-editor-min-height, 320px)",
    caretColor: "var(--color-primary)",
  },
  "&.cm-focused": { outline: "none" },
  ".cm-cursor, .cm-dropCursor": { borderLeftColor: "var(--color-primary)" },
  ".cm-selectionBackground, ::selection": { background: "var(--app-tab-selected-bg) !important" },
  // Semi-transparent so it layers over (rather than occludes) the selection
  // highlight, which paints behind the line in .cm-selectionLayer.
  ".cm-activeLine":   { background: "color-mix(in srgb, var(--app-tab-selected-bg) 50%, transparent)" },
  ".cm-gutters":      { display: "none" },
  ".cm-line":         { padding: "0" },
  ".cm-scroller":     { overflowX: "hidden", overflowY: "auto" },
})

export default class extends Controller {
  static targets = ["input", "editorMount", "writeTab", "previewTab", "previewPane"]
  // mentionUrl: the target's mention_candidates endpoint; set only on comment editors
  static values  = { content: String, previewUrl: String, uploadUrl: String, mentionUrl: String, previewFailedMessage: String }

  connect() {
    this.inputTarget.style.display = "none"

    const initial = this.contentValue || this.inputTarget.value || ""
    const mountTarget = this.hasEditorMountTarget ? this.editorMountTarget : this.element

    this._view = new EditorView({
      state: EditorState.create({
        doc: initial,
        extensions: [
          basicSetup,
          EditorView.lineWrapping,
          markdown(),
          syntaxHighlighting(markdownHighlight),
          editorTheme,
          EditorView.domEventHandlers({
            paste: (event) => this._handleFiles(event.clipboardData?.files, event),
            drop:  (event) => this._handleFiles(event.dataTransfer?.files, event),
          }),
          EditorView.updateListener.of(update => {
            if (update.docChanged) {
              this.inputTarget.value = this._view.state.doc.toString()
              this.inputTarget.dispatchEvent(new Event("input", { bubbles: true }))
            }
          }),
          ...this._mentionExtensions(),
        ],
      }),
      parent: mountTarget,
    })
  }

  disconnect() {
    this._previewRequest?.abort()
    this._mentionPicker?.destroy()
    this._view?.destroy()
    this._view = null
    if (this.hasInputTarget) this.inputTarget.style.display = ""
  }

  //  Tab switching

  showWrite() {
    this._previewRequest?.abort()
    this.editorMountTarget.classList.remove("hidden")
    if (this.hasPreviewPaneTarget) this.previewPaneTarget.classList.add("hidden")
    if (this.hasWriteTabTarget)   this._setTabActive(this.writeTabTarget, true)
    if (this.hasPreviewTabTarget) this._setTabActive(this.previewTabTarget, false)
  }

  async showPreview() {
    if (!this.hasPreviewPaneTarget || !this.previewUrlValue.trim()) return

    this._mentionPicker?.close()
    this.editorMountTarget.classList.add("hidden")
    this.previewPaneTarget.classList.remove("hidden")
    if (this.hasWriteTabTarget)   this._setTabActive(this.writeTabTarget, false)
    if (this.hasPreviewTabTarget) this._setTabActive(this.previewTabTarget, true)

    const content = this._view ? this._view.state.doc.toString() : this.inputTarget.value
    this._previewRequest?.abort()
    const request = new AbortController()
    this._previewRequest = request
    this.previewPaneTarget.innerHTML = '<span class="text-gray-400 text-sm">Loading…</span>'

    try {
      const token = document.querySelector('meta[name="csrf-token"]')?.content
      const resp = await fetch(this.previewUrlValue, {
        method: "POST",
        signal: request.signal,
        headers: { "Content-Type": "application/x-www-form-urlencoded", "X-CSRF-Token": token },
        body: new URLSearchParams({ content })
      })
      if (!resp.ok) throw new Error("Preview request failed")
      const html = await resp.text()
      if (request.signal.aborted || this._previewRequest !== request || !this.element.isConnected) return
      this.previewPaneTarget.innerHTML = html
    } catch {
      if (request.signal.aborted || this._previewRequest !== request || !this.element.isConnected) return
      this.previewPaneTarget.innerHTML = `<span class="text-red-500 text-sm">${this.previewFailedMessageValue}</span>`
    }
  }

  _setTabActive(tab, active) {
    tab.classList.toggle("is-active", active)
  }

  //  Toolbar actions

  bold()          { this._wrap("**", "**", "bold text") }
  italic()        { this._wrap("*", "*", "italic text") }
  strikethrough() { this._wrap("~~", "~~", "strikethrough text") }
  code()          { this._wrapCode() }
  quote()         { this._prefixLine("> ") }
  heading()       { this._prefixLine("# ") }
  heading2()      { this._prefixLine("## ") }
  heading3()      { this._prefixLine("### ") }
  unorderedList() { this._prefixLine("- ") }
  orderedList()   { this._prefixLine("1. ") }
  taskList()      { this._prefixLine("- [ ] ") }
  hr()            { this._insertAtCursor("\n\n---\n\n") }

  link() {
    const sel = this._selected()
    const text = sel || "link text"
    this._replace(`[${text}](url)`, text.length + 3, 3)
  }

  image() {
    this._insertAtCursor("![alt text](image-url)")
  }

  // Toolbar "@" picker (only rendered when the target has mention candidates):
  // a dropdown with its own search box, for writers who never type "@"
  mention(event) {
    if (!this.mentionUrlValue) return
    // Inserting needs the visible editor, not the preview pane
    if (this.hasEditorMountTarget && this.editorMountTarget.classList.contains("hidden")) this.showWrite()
    this._pickerFor(event.currentTarget).toggle()
  }

  //  Private helpers

  _mentionExtensions() {
    return this.mentionUrlValue ? mentionCompletion(this.mentionUrlValue) : []
  }

  // One picker per editor, anchored to the toolbar button that opened it
  _pickerFor(button) {
    if (!this._mentionPicker) {
      this._mentionPicker = new MentionPicker(button, {
        url:           this.mentionUrlValue,
        placeholder:   button.dataset.mentionPlaceholder,
        noResultsText: button.dataset.mentionNoResults,
        onInsert:      user => this._insertMention(user),
      })
    }
    return this._mentionPicker
  }

  // "@username " at the caret, separated from a preceding word — the mention
  // grammar rejects an "@query" glued to one (same lookbehind as the
  // autocomplete trigger), so such an insertion would never parse
  _insertMention(user) {
    const text = mentionText(user)
    const { from, to } = this._view.state.selection.main
    const before = from > 0 ? this._view.state.doc.sliceString(from - 1, from) : ""
    const insert = /[\w]/.test(before) ? ` ${text}` : text
    this._view.dispatch({
      changes:   { from, to, insert },
      selection: { anchor: from + insert.length },
      userEvent: "input.complete",
    })
    this._view.focus()
  }

  _selected() {
    const { from, to } = this._view.state.selection.main
    return this._view.state.doc.sliceString(from, to)
  }

  _wrap(before, after, placeholder) {
    const { from, to } = this._view.state.selection.main
    const sel  = this._view.state.doc.sliceString(from, to)
    const text = sel || placeholder
    this._view.dispatch({
      changes:   { from, to, insert: `${before}${text}${after}` },
      selection: { anchor: from + before.length, head: from + before.length + text.length },
    })
    this._view.focus()
  }

  _wrapCode() {
    const { from, to } = this._view.state.selection.main
    if (from === to) {
      this._wrap("`", "`", "code")
    } else {
      const sel = this._view.state.doc.sliceString(from, to)
      this._view.dispatch({
        changes:   { from, to, insert: `\`\`\`\n${sel}\n\`\`\`` },
        selection: { anchor: from + 4 + sel.length + 1 },
      })
      this._view.focus()
    }
  }

  _prefixLine(prefix) {
    const { from } = this._view.state.selection.main
    const line = this._view.state.doc.lineAt(from)
    const text = line.text.length > 0 ? line.text : "text"
    this._view.dispatch({
      changes:   { from: line.from, to: line.to, insert: `${prefix}${text}` },
      selection: { anchor: line.from + prefix.length + text.length },
    })
    this._view.focus()
  }

  _insertAtCursor(text) {
    const { from, to } = this._view.state.selection.main
    this._view.dispatch({
      changes:   { from, to, insert: text },
      selection: { anchor: from + text.length },
    })
    this._view.focus()
  }

  // Replace selection and position cursor at anchor + selStart..selStart+selLen
  _replace(text, selStart, selLen) {
    const { from, to } = this._view.state.selection.main
    this._view.dispatch({
      changes:   { from, to, insert: text },
      selection: { anchor: from + selStart, head: from + selStart + selLen },
    })
    this._view.focus()
  }

  //  Paste / drop upload (images & videos — mirrors GitHub's PR-description UX)

  _handleFiles(fileList, event) {
    if (!this.hasUploadUrlValue || !this.uploadUrlValue) return
    const files = [ ...(fileList || []) ].filter(f => UPLOADABLE_MIME_TYPES.includes(f.type))
    if (!files.length) return

    event.preventDefault()
    files.forEach(file => this._uploadFile(file))
    return true
  }

  async _uploadFile(file) {
    const placeholder = `![Uploading ${file.name}…]()`
    const { from } = this._view.state.selection.main
    this._view.dispatch({
      changes:   { from, insert: placeholder },
      selection: { anchor: from + placeholder.length },
    })
    const placeholderFrom = from
    const placeholderTo   = from + placeholder.length

    const body = new FormData()
    body.append("file", file)

    try {
      const resp = await fetch(this.uploadUrlValue, {
        method: "POST",
        headers: { "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content },
        body,
      })
      const data = await resp.json().catch(() => ({}))
      if (!resp.ok) throw new Error(data.error || "Upload failed")

      this._replaceRange(placeholderFrom, placeholderTo, `![${file.name}](${data.url})`)
    } catch {
      this._replaceRange(placeholderFrom, placeholderTo, "")
    }
  }

  // Replaces a specific [from, to) range — used for the upload placeholder,
  // which may no longer be at the current selection by the time the
  // upload settles (e.g. multiple files pasted at once).
  _replaceRange(from, to, text) {
    const docLength = this._view.state.doc.length
    if (from > docLength) return // editor content changed unexpectedly; skip rather than throw
    this._view.dispatch({ changes: { from, to: Math.min(to, docLength), insert: text } })
  }

  // Public: replaces the whole document. Used by ticket-form to prefill the
  // new-ticket description with the locale's TICKET template. The doc-change
  // updateListener already syncs inputTarget.value, so no need to set it here.
  setContent(text) {
    const docLength = this._view.state.doc.length
    this._view.dispatch({ changes: { from: 0, to: docLength, insert: text } })
  }
}
