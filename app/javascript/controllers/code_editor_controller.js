import { Controller }              from "@hotwired/stimulus"
import { EditorView, basicSetup }  from "codemirror"
import { EditorState }             from "@codemirror/state"

const editorTheme = EditorView.theme({
  "&": {
    fontSize:   "13px",
    fontFamily: "ui-monospace, SFMono-Regular, SF Mono, Menlo, Consolas, Liberation Mono, monospace",
    background: "#ffffff",
    height:     "100%",
  },
  ".cm-content": {
    padding:    "0",
    lineHeight: "1.6",
    caretColor: "#0969da",
  },
  "&.cm-focused":  { outline: "none" },
  "&.cm-focused .cm-cursor": { borderLeftColor: "#0969da" },
  ".cm-selectionBackground, ::selection": { background: "#c8dfff !important" },
  ".cm-activeLine":    { background: "#f0f3f6" },
  ".cm-gutters":       {
    background:   "#f6f8fa",
    borderRight:  "1px solid #d0d7de",
    color:        "#6e7781",
    minWidth:     "48px",
  },
  ".cm-lineNumbers .cm-gutterElement": {
    padding:   "0 12px 0 8px",
    minWidth:  "32px",
    textAlign: "right",
  },
  ".cm-scroller": { overflow: "auto" },
})

export default class extends Controller {
  static targets = ["input", "editorMount"]
  static values  = { content: String, language: String }

  connect() {
    this.inputTarget.style.display = "none"

    const initial = this.contentValue || this.inputTarget.value || ""

    this._view = new EditorView({
      state: EditorState.create({
        doc: initial,
        extensions: [
          basicSetup,
          editorTheme,
          EditorView.lineWrapping,
          EditorView.updateListener.of(update => {
            if (update.docChanged) {
              this.inputTarget.value = this._view.state.doc.toString()
            }
          }),
        ],
      }),
      parent: this.editorMountTarget,
    })
  }

  disconnect() {
    this._view?.destroy()
    this._view = null
    if (this.hasInputTarget) this.inputTarget.style.display = ""
  }
}
