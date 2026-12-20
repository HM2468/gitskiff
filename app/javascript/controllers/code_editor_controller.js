import { Controller }                         from "@hotwired/stimulus"
import { EditorView, basicSetup }             from "codemirror"
import { EditorState }                        from "@codemirror/state"
import { StreamLanguage, HighlightStyle,
         syntaxHighlighting }                 from "@codemirror/language"
import { tags }                               from "@lezer/highlight"

// Mirror the Rouge/GitHub color scheme used in repo.css .highlight rules
const codeHighlight = HighlightStyle.define([
  { tag: tags.keyword,                        color: "var(--syn-keyword)" },
  { tag: tags.controlKeyword,                 color: "var(--syn-keyword)" },
  { tag: tags.definitionKeyword,              color: "var(--syn-keyword)" },
  { tag: tags.moduleKeyword,                  color: "var(--syn-keyword)" },
  { tag: tags.operatorKeyword,                color: "var(--syn-keyword)" },
  { tag: tags.string,                         color: "var(--syn-string)" },
  { tag: tags.special(tags.string),           color: "var(--syn-string)" },
  { tag: tags.number,                         color: "var(--syn-constant)" },
  { tag: tags.bool,                           color: "var(--syn-constant)" },
  { tag: tags.null,                           color: "var(--syn-constant)" },
  { tag: tags.operator,                       color: "var(--syn-constant)" },
  { tag: tags.comment,                        color: "var(--syn-comment)" },
  { tag: tags.lineComment,                    color: "var(--syn-comment)" },
  { tag: tags.blockComment,                   color: "var(--syn-comment)" },
  { tag: tags.typeName,                       color: "var(--syn-variable)" },
  { tag: tags.className,                      color: "var(--syn-variable)" },
  { tag: tags.namespace,                      color: "var(--syn-variable)" },
  { tag: tags.function(tags.variableName),    color: "var(--syn-function)" },
  { tag: tags.function(tags.definition(tags.variableName)), color: "var(--syn-function)" },
  { tag: tags.definition(tags.function(tags.variableName)), color: "var(--syn-function)" },
  { tag: tags.propertyName,                   color: "var(--syn-constant)" },
  { tag: tags.attributeName,                  color: "var(--syn-attr)" },
  { tag: tags.tagName,                        color: "var(--syn-attr)" },
  { tag: tags.variableName,                   color: "var(--syn-text)" },
  { tag: tags.punctuation,                    color: "var(--syn-text)" },
  { tag: tags.separator,                      color: "var(--syn-text)" },
  { tag: tags.bracket,                        color: "var(--syn-text)" },
  { tag: tags.angleBracket,                   color: "var(--syn-text)" },
  { tag: tags.squareBracket,                  color: "var(--syn-text)" },
  { tag: tags.paren,                          color: "var(--syn-text)" },
  { tag: tags.brace,                          color: "var(--syn-text)" },
  { tag: tags.meta,                           color: "var(--syn-comment)" },
  { tag: tags.atom,                           color: "var(--syn-constant)" },
  { tag: tags.self,                           color: "var(--syn-variable)" },
  { tag: tags.emphasis,                       fontStyle: "italic" },
  { tag: tags.strong,                         fontWeight: "bold" },
])

// Vendored legacy modes, pinned in config/importmap.rb (no CDN at runtime)
const ESM = "@codemirror/legacy-modes/mode"
const sl = (loader) => loader.then(m => { const [key, val] = Object.entries(m)[0]; return StreamLanguage.define(val) })
const slKey = (key, loader) => loader.then(m => StreamLanguage.define(m[key]))

// Rouge lexer tag → CodeMirror StreamLanguage (lazy-loaded on demand)
// Covers all 103 modes in @codemirror/legacy-modes plus common aliases
const LANGUAGE_MAP = {
  //  Web
  javascript:     () => slKey('javascript',   import(`${ESM}/javascript`)),
  'js':           () => slKey('javascript',   import(`${ESM}/javascript`)),
  typescript:     () => slKey('typescript',   import(`${ESM}/javascript`)),
  'ts':           () => slKey('typescript',   import(`${ESM}/javascript`)),
  json:           () => slKey('json',         import(`${ESM}/javascript`)),
  jsonld:         () => slKey('jsonld',       import(`${ESM}/javascript`)),
  css:            () => slKey('css',          import(`${ESM}/css`)),
  scss:           () => slKey('sCSS',         import(`${ESM}/css`)),
  less:           () => slKey('less',         import(`${ESM}/css`)),
  sass:           () => sl(import(`${ESM}/sass`)),
  stylus:         () => sl(import(`${ESM}/stylus`)),
  html:           () => slKey('html',         import(`${ESM}/xml`)),
  xml:            () => slKey('xml',          import(`${ESM}/xml`)),
  dtd:            () => sl(import(`${ESM}/dtd`)),
  pug:            () => sl(import(`${ESM}/pug`)),
  velocity:       () => sl(import(`${ESM}/velocity`)),
  jinja:          () => slKey('jinja',        import(`${ESM}/jinja2`)),
  jinja2:         () => slKey('jinja',        import(`${ESM}/jinja2`)),
  //  Systems / Native
  c:              () => slKey('c',            import(`${ESM}/clike`)),
  cpp:            () => slKey('cpp',          import(`${ESM}/clike`)),
  'c++':          () => slKey('cpp',          import(`${ESM}/clike`)),
  java:           () => slKey('java',         import(`${ESM}/clike`)),
  kotlin:         () => slKey('kotlin',       import(`${ESM}/clike`)),
  scala:          () => slKey('scala',        import(`${ESM}/clike`)),
  csharp:         () => slKey('csharp',       import(`${ESM}/clike`)),
  'c#':           () => slKey('csharp',       import(`${ESM}/clike`)),
  dart:           () => slKey('dart',         import(`${ESM}/clike`)),
  objectivec:     () => slKey('objectiveC',   import(`${ESM}/clike`)),
  'objective-c':  () => slKey('objectiveC',   import(`${ESM}/clike`)),
  squirrel:       () => slKey('squirrel',     import(`${ESM}/clike`)),
  ceylon:         () => slKey('ceylon',       import(`${ESM}/clike`)),
  swift:          () => sl(import(`${ESM}/swift`)),
  rust:           () => sl(import(`${ESM}/rust`)),
  go:             () => sl(import(`${ESM}/go`)),
  d:              () => sl(import(`${ESM}/d`)),
  verilog:        () => sl(import(`${ESM}/verilog`)),
  vhdl:           () => sl(import(`${ESM}/vhdl`)),
  gas:            () => slKey('gas',          import(`${ESM}/gas`)),
  wast:           () => sl(import(`${ESM}/wast`)),
  //  Scripting
  ruby:           () => sl(import(`${ESM}/ruby`)),
  rb:             () => sl(import(`${ESM}/ruby`)),
  python:         () => sl(import(`${ESM}/python`)),
  py:             () => sl(import(`${ESM}/python`)),
  cython:         () => slKey('cython',       import(`${ESM}/python`)),
  perl:           () => sl(import(`${ESM}/perl`)),
  lua:            () => sl(import(`${ESM}/lua`)),
  tcl:            () => sl(import(`${ESM}/tcl`)),
  groovy:         () => sl(import(`${ESM}/groovy`)),
  coffeescript:   () => slKey('coffeeScript', import(`${ESM}/coffeescript`)),
  livescript:     () => slKey('liveScript',   import(`${ESM}/livescript`)),
  crystal:        () => sl(import(`${ESM}/crystal`)),
  puppet:         () => sl(import(`${ESM}/puppet`)),
  //  Shell / Ops
  shell:          () => sl(import(`${ESM}/shell`)),
  bash:           () => sl(import(`${ESM}/shell`)),
  sh:             () => sl(import(`${ESM}/shell`)),
  powershell:     () => slKey('powerShell',   import(`${ESM}/powershell`)),
  dockerfile:     () => slKey('dockerFile',   import(`${ESM}/dockerfile`)),
  nginx:          () => sl(import(`${ESM}/nginx`)),
  nsis:           () => sl(import(`${ESM}/nsis`)),
  //  Data / Config
  yaml:           () => sl(import(`${ESM}/yaml`)),
  toml:           () => sl(import(`${ESM}/toml`)),
  properties:     () => sl(import(`${ESM}/properties`)),
  ini:            () => sl(import(`${ESM}/properties`)),
  cmake:          () => sl(import(`${ESM}/cmake`)),
  protobuf:       () => sl(import(`${ESM}/protobuf`)),
  webidl:         () => slKey('webIDL',       import(`${ESM}/webidl`)),
  //  Database / Query
  sql:            () => slKey('standardSQL',  import(`${ESM}/sql`)),
  mssql:          () => slKey('msSQL',        import(`${ESM}/sql`)),
  mysql:          () => slKey('mySQL',        import(`${ESM}/sql`)),
  mariadb:        () => slKey('mariaDB',      import(`${ESM}/sql`)),
  sqlite:         () => slKey('sqlite',       import(`${ESM}/sql`)),
  cassandra:      () => slKey('cassandra',    import(`${ESM}/sql`)),
  plsql:          () => slKey('plSQL',        import(`${ESM}/sql`)),
  hive:           () => slKey('hive',         import(`${ESM}/sql`)),
  pgsql:          () => slKey('pgSQL',        import(`${ESM}/sql`)),
  postgresql:     () => slKey('pgSQL',        import(`${ESM}/sql`)),
  sparql:         () => sl(import(`${ESM}/sparql`)),
  cypher:         () => sl(import(`${ESM}/cypher`)),
  xquery:         () => slKey('xQuery',       import(`${ESM}/xquery`)),
  solr:           () => sl(import(`${ESM}/solr`)),
  pig:            () => sl(import(`${ESM}/pig`)),
  //  Functional
  haskell:        () => sl(import(`${ESM}/haskell`)),
  erlang:         () => sl(import(`${ESM}/erlang`)),
  elixir:         () => sl(import(`${ESM}/erlang`)),
  clojure:        () => sl(import(`${ESM}/clojure`)),
  commonlisp:     () => slKey('commonLisp',   import(`${ESM}/commonlisp`)),
  lisp:           () => slKey('commonLisp',   import(`${ESM}/commonlisp`)),
  scheme:         () => sl(import(`${ESM}/scheme`)),
  ocaml:          () => slKey('oCaml',        import(`${ESM}/mllike`)),
  fsharp:         () => slKey('fSharp',       import(`${ESM}/mllike`)),
  'f#':           () => slKey('fSharp',       import(`${ESM}/mllike`)),
  sml:            () => slKey('sml',          import(`${ESM}/mllike`)),
  elm:            () => sl(import(`${ESM}/elm`)),
  julia:          () => sl(import(`${ESM}/julia`)),
  r:              () => sl(import(`${ESM}/r`)),
  octave:         () => sl(import(`${ESM}/octave`)),
  matlab:         () => sl(import(`${ESM}/octave`)),
  mathematica:    () => sl(import(`${ESM}/mathematica`)),
  apl:            () => sl(import(`${ESM}/apl`)),
  q:              () => sl(import(`${ESM}/q`)),
  fortran:        () => sl(import(`${ESM}/fortran`)),
  cobol:          () => sl(import(`${ESM}/cobol`)),
  pascal:         () => sl(import(`${ESM}/pascal`)),
  //  Markup / Docs
  diff:           () => sl(import(`${ESM}/diff`)),
  textile:        () => sl(import(`${ESM}/textile`)),
  asciidoc:       () => slKey('asciiArmor',   import(`${ESM}/asciiarmor`)),
  gherkin:        () => sl(import(`${ESM}/gherkin`)),
  //  Visual Basic
  vb:             () => sl(import(`${ESM}/vb`)),
  vbscript:       () => slKey('vbScript',     import(`${ESM}/vbscript`)),
  //  Misc
  haxe:           () => slKey('haxe',         import(`${ESM}/haxe`)),
  sas:            () => sl(import(`${ESM}/sas`)),
  idl:            () => sl(import(`${ESM}/idl`)),
  dylan:          () => sl(import(`${ESM}/dylan`)),
  eiffel:         () => sl(import(`${ESM}/eiffel`)),
  forth:          () => sl(import(`${ESM}/forth`)),
  smalltalk:      () => sl(import(`${ESM}/smalltalk`)),
  brainfuck:      () => sl(import(`${ESM}/brainfuck`)),
  ntriples:       () => sl(import(`${ESM}/ntriples`)),
  turtle:         () => sl(import(`${ESM}/turtle`)),
  spreadsheet:    () => sl(import(`${ESM}/spreadsheet`)),
  http:           () => sl(import(`${ESM}/http`)),
  mbox:           () => sl(import(`${ESM}/mbox`)),
  sieve:          () => sl(import(`${ESM}/sieve`)),
  rpm:            () => slKey('rpmSpec',      import(`${ESM}/rpm`)),
  z80:            () => slKey('z',            import(`${ESM}/z80`)),
  stex:           () => sl(import(`${ESM}/stex`)),
  latex:          () => sl(import(`${ESM}/stex`)),
  tex:            () => sl(import(`${ESM}/stex`)),
  troff:          () => sl(import(`${ESM}/troff`)),
}

const editorTheme = EditorView.theme({
  "&": {
    fontSize:   "13px",
    fontFamily: "ui-monospace, SFMono-Regular, SF Mono, Menlo, Consolas, Liberation Mono, monospace",
    background: "var(--editor-code-bg)",
    color:      "var(--syn-text)",
    height:     "100%",
  },
  ".cm-content": {
    padding:    "0",
    lineHeight: "1.6",
    caretColor: "var(--syn-constant)",
  },
  "&.cm-focused":  { outline: "none" },
  "&.cm-focused .cm-cursor": { borderLeftColor: "var(--syn-constant)" },
  ".cm-selectionBackground, ::selection": { background: "var(--app-tab-selected-bg) !important" },
  ".cm-activeLine":    { background: "color-mix(in srgb, var(--app-tab-selected-bg) 50%, transparent)" },
  ".cm-gutters":       {
    background:  "var(--editor-code-gutter-bg)",
    borderRight: "1px solid var(--editor-code-border)",
    color:       "var(--syn-comment)",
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
  static values  = { language: String, previewUrl: String, autofocus: Boolean, previewFailedMessage: String }

  async connect() {
    this.inputTarget.style.display = "none"

    // Read from textarea to preserve original line endings (avoids HTML attribute LF→CRLF normalization)
    const initial = this.inputTarget.value || ""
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
    if (this.autofocusValue) this._view.focus()
  }

  disconnect() {
    this._view?.destroy()
    this._view = null
    if (this.hasInputTarget) this.inputTarget.style.display = ""
  }

  //  Tab switching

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
    const filename = this.filenameValue ||
                     document.querySelector("input[name='file_path']")?.value ||
                     this.element.dataset.codeEditorFilenameValue || ""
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
      this.previewPaneTarget.innerHTML = `<span class="text-red-500 text-sm px-4 py-3 block">${this.previewFailedMessageValue}</span>`
    }
  }

  _setTabActive(tab, active) {
    if (!tab) return
    tab.classList.toggle("tab-active", active)
    tab.classList.toggle("tab-inactive", !active)
  }
}
