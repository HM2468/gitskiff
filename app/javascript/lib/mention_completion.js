// @mention autocomplete for the CodeMirror editors. A view plugin watches the
// "@query" before the caret and shows the shared MentionMenu (the app-wide
// dropdown style) under it; a highest-precedence keymap lets the menu take
// ↑/↓/Enter/Tab/Esc while it is open. Uses only the already pinned
// @codemirror/state, view and language packages.
//
//   extensions: [ ...mentionCompletion(url) ]
import { Prec } from "@codemirror/state"
import { EditorView, ViewPlugin, keymap } from "@codemirror/view"
import { syntaxTree } from "@codemirror/language"
import { MentionSearch, MENTION_BEFORE_CARET, DEBOUNCE_MS, mentionText } from "lib/mention_search"
import { MentionMenu } from "lib/mention_menu"

// Markdown nodes whose text is never a mention (Markdown::References skips
// links and code; Mentions::Parser also quotes)
const SKIPPED_NODES = new Set([
  "InlineCode",
  "FencedCode",
  "CodeBlock",
  "CodeText",
  "Link",
  "Image",
  "URL",
  "Autolink",
  "HTMLTag",
  "HTMLBlock",
  "Blockquote",
  "Escape",
])

const insideSkippedNode = (state, pos) => {
  for (let node = syntaxTree(state).resolveInner(pos, -1); node; node = node.parent) {
    if (SKIPPED_NODES.has(node.name)) return true
  }
  return false
}

// { from, to, query } of the "@query" before a single empty selection, or null
const currentToken = (state) => {
  const { ranges, main } = state.selection
  if (ranges.length > 1 || !main.empty) return null

  const line = state.doc.lineAt(main.head)
  const match = line.text.slice(0, main.head - line.from).match(MENTION_BEFORE_CARET)
  if (!match) return null

  const from = main.head - match[0].length
  return insideSkippedNode(state, main.head) ? null : { from, to: main.head, query: match[1] }
}

export function mentionCompletion(url) {
  const search = new MentionSearch(url)

  const plugin = ViewPlugin.fromClass(
    class {
      constructor(view) {
        this.view = view
        this.menu = new MentionMenu(view.dom, (user) => this.insert(user))
        this.request = null
        this.timer = null
      }

      update(update) {
        if (update.docChanged || update.selectionSet || update.focusChanged) this.schedule()
      }

      destroy() {
        clearTimeout(this.timer)
        this.request?.abort()
        this.menu.destroy()
      }

      schedule() {
        clearTimeout(this.timer)
        const token = this.view.hasFocus && !this.view.composing ? currentToken(this.view.state) : null
        if (!token) return this.menu.hide()

        this.timer = setTimeout(() => this.lookup(token), DEBOUNCE_MS)
      }

      async lookup(token) {
        this.request?.abort()
        const request = new AbortController()
        this.request = request

        const users = await search.search(token.query, request.signal)
        if (request.signal.aborted || this.request !== request) return

        // The text may have moved on while the request was in flight
        const current = currentToken(this.view.state)
        if (!current || current.from !== token.from || current.query !== token.query) return
        if (users.length === 0) return this.menu.hide()

        const coords = this.view.coordsAtPos(token.from)
        if (coords) this.menu.show(users, coords)
      }

      insert(user) {
        const token = currentToken(this.view.state)
        if (!token) return

        const text = mentionText(user)
        this.view.dispatch({
          changes: { from: token.from, to: token.to, insert: text },
          selection: { anchor: token.from + text.length },
          userEvent: "input.complete",
        })
        this.view.focus()
      }
    }
  )

  const keys = Prec.highest(
    keymap.of(
      ["ArrowDown", "ArrowUp", "Enter", "Tab", "Escape"].map((key) => ({
        key,
        run: (view) => view.plugin(plugin)?.menu.handleKey({ key }) || false,
      }))
    )
  )

  // Closing on blur waits a moment: the menu's own mousedown keeps the focus
  const blur = EditorView.domEventHandlers({
    blur: (_event, view) => {
      setTimeout(() => {
        if (!view.hasFocus) view.plugin(plugin)?.menu.hide()
      }, 150)
    },
  })

  return [plugin, keys, blur]
}
