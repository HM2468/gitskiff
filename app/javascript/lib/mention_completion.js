// CodeMirror completion source for @mentions. Registered through language
// data, so the autocompletion of basicSetup shows it: no extra package.
//
//   EditorState.languageData.of(() => [{ autocomplete: mentionCompletionSource(url) }])
import { syntaxTree } from "@codemirror/language"
import { MentionSearch, MENTION_BEFORE_CARET, DEBOUNCE_MS, delay, mentionText } from "lib/mention_search"

// Markdown nodes whose text is never a mention (Markdown::References skips
// links and code; Mentions::Parser also quotes)
const SKIPPED_NODES = new Set([
  "InlineCode", "FencedCode", "CodeBlock", "CodeText", "Link", "Image", "URL",
  "Autolink", "HTMLTag", "HTMLBlock", "Blockquote", "Escape",
])

const insideSkippedNode = (state, pos) => {
  for (let node = syntaxTree(state).resolveInner(pos, -1); node; node = node.parent) {
    if (SKIPPED_NODES.has(node.name)) return true
  }
  return false
}

export function mentionCompletionSource(url) {
  const search = new MentionSearch(url)

  return async (context) => {
    if (context.view?.composing || context.state.selection.ranges.length > 1) return null

    const match = context.matchBefore(MENTION_BEFORE_CARET)
    if (!match || insideSkippedNode(context.state, context.pos)) return null

    await delay(DEBOUNCE_MS)
    if (context.aborted) return null

    const users = await search.search(match.text.slice(1))
    if (context.aborted || users.length === 0) return null

    return {
      from: match.from,
      filter: false,
      options: users.map(user => ({ label: `@${user.username}`, detail: user.name, apply: mentionText(user) })),
    }
  }
}
