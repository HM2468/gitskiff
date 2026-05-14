import { Controller }                         from "@hotwired/stimulus"
import { EditorView, basicSetup }             from "codemirror"
import { EditorState }                        from "@codemirror/state"
import { StreamLanguage, HighlightStyle,
         syntaxHighlighting }                 from "@codemirror/language"
import { tags }                               from "@lezer/highlight"

// Mirror the Rouge/GitHub color scheme used in repo.css .highlight rules
const codeHighlight = HighlightStyle.define([
  { tag: tags.keyword,                        color: "#cf222e" },
  { tag: tags.controlKeyword,                 color: "#cf222e" },
  { tag: tags.definitionKeyword,              color: "#cf222e" },
  { tag: tags.moduleKeyword,                  color: "#cf222e" },
  { tag: tags.operatorKeyword,                color: "#cf222e" },
  { tag: tags.string,                         color: "#0a3069" },
  { tag: tags.special(tags.string),           color: "#0a3069" },
  { tag: tags.number,                         color: "#0550ae" },
  { tag: tags.bool,                           color: "#0550ae" },
  { tag: tags.null,                           color: "#0550ae" },
  { tag: tags.operator,                       color: "#0550ae" },
  { tag: tags.comment,                        color: "#6e7781" },
  { tag: tags.lineComment,                    color: "#6e7781" },
  { tag: tags.blockComment,                   color: "#6e7781" },
  { tag: tags.typeName,                       color: "#953800" },
  { tag: tags.className,                      color: "#953800" },
  { tag: tags.namespace,                      color: "#953800" },
  { tag: tags.function(tags.variableName),    color: "#8250df" },
  { tag: tags.function(tags.definition(tags.variableName)), color: "#8250df" },
  { tag: tags.definition(tags.function(tags.variableName)), color: "#8250df" },
  { tag: tags.propertyName,                   color: "#0550ae" },
  { tag: tags.attributeName,                  color: "#116329" },
  { tag: tags.tagName,                        color: "#116329" },
  { tag: tags.variableName,                   color: "#24292f" },
  { tag: tags.punctuation,                    color: "#24292f" },
  { tag: tags.separator,                      color: "#24292f" },
  { tag: tags.bracket,                        color: "#24292f" },
  { tag: tags.angleBracket,                   color: "#24292f" },
  { tag: tags.squareBracket,                  color: "#24292f" },
  { tag: tags.paren,                          color: "#24292f" },
  { tag: tags.brace,                          color: "#24292f" },
  { tag: tags.meta,                           color: "#6e7781" },
  { tag: tags.atom,                           color: "#0550ae" },
  { tag: tags.self,                           color: "#953800" },
  { tag: tags.emphasis,                       fontStyle: "italic" },
  { tag: tags.strong,                         fontWeight: "bold" },
])

const ESM = "https://esm.sh/@codemirror/legacy-modes/mode"

// Rouge lexer tag → CodeMirror StreamLanguage loader (lazy via esm.sh)
const LANGUAGE_MAP = {
  ruby:         () => import(`${ESM}/ruby`).then(m => StreamLanguage.define(m.ruby)),
  python:       () => import(`${ESM}/python`).then(m => StreamLanguage.define(m.python)),
  javascript:   () => import(`${ESM}/javascript`).then(m => StreamLanguage.define(m.javascript)),
  typescript:   () => import(`${ESM}/javascript`).then(m => StreamLanguage.define(m.typescript)),
  go:           () => import(`${ESM}/go`).then(m => StreamLanguage.define(m.go)),
  rust:         () => import(`${ESM}/rust`).then(m => StreamLanguage.define(m.rust)),
  java:         () => import(`${ESM}/clike`).then(m => StreamLanguage.define(m.java)),
  kotlin:       () => import(`${ESM}/clike`).then(m => StreamLanguage.define(m.kotlin)),
  scala:        () => import(`${ESM}/clike`).then(m => StreamLanguage.define(m.scala)),
  cpp:          () => import(`${ESM}/clike`).then(m => StreamLanguage.define(m.cpp)),
  c:            () => import(`${ESM}/clike`).then(m => StreamLanguage.define(m.c)),
  'c#':         () => import(`${ESM}/clike`).then(m => StreamLanguage.define(m.csharp)),
  php:          () => import(`${ESM}/php`).then(m => StreamLanguage.define(m.php)),
  shell:        () => import(`${ESM}/shell`).then(m => StreamLanguage.define(m.shell)),
  bash:         () => import(`${ESM}/shell`).then(m => StreamLanguage.define(m.shell)),
  sql:          () => import(`${ESM}/sql`).then(m => StreamLanguage.define(m.standardSQL)),
  yaml:         () => import(`${ESM}/yaml`).then(m => StreamLanguage.define(m.yaml)),
  toml:         () => import(`${ESM}/toml`).then(m => StreamLanguage.define(m.toml)),
  css:          () => import(`${ESM}/css`).then(m => StreamLanguage.define(m.css)),
  html:         () => import(`${ESM}/htmlmixed`).then(m => StreamLanguage.define(m.htmlMixed)),
  xml:          () => import(`${ESM}/xml`).then(m => StreamLanguage.define(m.xml)),
  dockerfile:   () => import(`${ESM}/dockerfile`).then(m => StreamLanguage.define(m.dockerFile)),
  diff:         () => import(`${ESM}/diff`).then(m => StreamLanguage.define(m.diff)),
  nginx:        () => import(`${ESM}/nginx`).then(m => StreamLanguage.define(m.nginx)),
  lua:          () => import(`${ESM}/lua`).then(m => StreamLanguage.define(m.lua)),
  swift:        () => import(`${ESM}/swift`).then(m => StreamLanguage.define(m.swift)),
  groovy:       () => import(`${ESM}/groovy`).then(m => StreamLanguage.define(m.groovy)),
  perl:         () => import(`${ESM}/perl`).then(m => StreamLanguage.define(m.perl)),
  erlang:       () => import(`${ESM}/erlang`).then(m => StreamLanguage.define(m.erlang)),
  elixir:       () => import(`${ESM}/erlang`).then(m => StreamLanguage.define(m.erlang)),
  haskell:      () => import(`${ESM}/haskell`).then(m => StreamLanguage.define(m.haskell)),
  coffeescript: () => import(`${ESM}/coffeescript`).then(m => StreamLanguage.define(m.coffeeScript)),
  clojure:      () => import(`${ESM}/clojure`).then(m => StreamLanguage.define(m.clojure)),
  r:            () => import(`${ESM}/r`).then(m => StreamLanguage.define(m.r)),
}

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
    background:  "#f6f8fa",
    borderRight: "1px solid #d0d7de",
    color:       "#6e7781",
    minWidth:    "48px",
  },
  ".cm-lineNumbers .cm-gutterElement": {
    padding:   "0 12px 0 8px",
    minWidth:  "32px",
    textAlign: "right",
  },
  ".cm-scroller": { overflow: "auto" },
})

export default class extends Controller {
  static targets = ["input", "editorMount", "previewPane", "writeTab", "previewTab"]
  static values  = { content: String, language: String, previewUrl: String }

  async connect() {
    this.inputTarget.style.display = "none"

    const initial = this.contentValue || this.inputTarget.value || ""
    const langTag = this.languageValue?.toLowerCase()

    const extensions = [
      basicSetup,
      syntaxHighlighting(codeHighlight),
      editorTheme,
      EditorView.lineWrapping,
      EditorView.updateListener.of(update => {
        if (update.docChanged) {
          this.inputTarget.value = this._view.state.doc.toString()
        }
      }),
    ]

    // Lazy-load language extension if available
    if (langTag && LANGUAGE_MAP[langTag]) {
      try {
        const langExt = await LANGUAGE_MAP[langTag]()
        extensions.splice(1, 0, langExt)  // insert before highlight so tags are defined
      } catch (e) {
        // fall back to plain text on load error
      }
    }

    this._view = new EditorView({
      state: EditorState.create({ doc: initial, extensions }),
      parent: this.editorMountTarget,
    })
  }

  disconnect() {
    this._view?.destroy()
    this._view = null
    if (this.hasInputTarget) this.inputTarget.style.display = ""
  }

  // ── Tab switching ──────────────────────────────────────────

  showWrite() {
    this.editorMountTarget.classList.remove("hidden")
    if (this.hasPreviewPaneTarget) this.previewPaneTarget.classList.add("hidden")
    this._setTabActive(this.writeTabTarget, true)
    this._setTabActive(this.previewTabTarget, false)
  }

  async showPreview() {
    if (!this.hasPreviewPaneTarget || !this.previewUrlValue) return

    this.editorMountTarget.classList.add("hidden")
    this.previewPaneTarget.classList.remove("hidden")
    this._setTabActive(this.writeTabTarget, false)
    this._setTabActive(this.previewTabTarget, true)

    const content  = this._view ? this._view.state.doc.toString() : this.inputTarget.value
    const filename = this.element.dataset.codeEditorFilenameValue || ""
    this.previewPaneTarget.innerHTML = '<span class="text-gray-400 text-sm px-4 py-3 block">Loading…</span>'

    try {
      const token = document.querySelector('meta[name="csrf-token"]')?.content
      const resp  = await fetch(this.previewUrlValue, {
        method:  "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded", "X-CSRF-Token": token },
        body:    new URLSearchParams({ content, filename }),
      })
      this.previewPaneTarget.innerHTML = await resp.text()
    } catch {
      this.previewPaneTarget.innerHTML = '<span class="text-red-500 text-sm px-4 py-3 block">Preview failed</span>'
    }
  }

  _setTabActive(tab, active) {
    if (!tab) return
    if (active) {
      tab.classList.add("text-gray-900", "border-[#fd8c73]", "bg-white")
      tab.classList.remove("text-gray-500", "border-transparent")
    } else {
      tab.classList.remove("text-gray-900", "border-[#fd8c73]", "bg-white")
      tab.classList.add("text-gray-500", "border-transparent")
    }
  }
}
