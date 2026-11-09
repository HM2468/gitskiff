// @mention autocomplete core, shared by the CodeMirror source
// (lib/mention_completion) and the plain-textarea controller
// (controllers/mention_textarea_controller): when to trigger, and the
// candidate requests against the target's mention_candidates endpoint.

// "@query" right before the caret. Not glued to a word, path, "@" or "\"
// (an escaped "\@" is never a mention), mirroring Markdown::References.
export const MENTION_BEFORE_CARET = /(?<![\w@.\/\\])@([\w.\-]{0,35})$/

export const DEBOUNCE_MS = 150

export const delay = (ms) => new Promise(resolve => setTimeout(resolve, ms))

// One per editor: caches answers per query for the life of the editor, so
// typing back and forth does not refetch. Callers pass an AbortSignal; a
// failed request resolves to [] (the editor keeps working).
export class MentionSearch {
  constructor(url) {
    this.url = url
    this.cache = new Map()
  }

  async search(query, signal) {
    const key = query.toLowerCase()
    if (this.cache.has(key)) return this.cache.get(key)

    try {
      const url = new URL(this.url, window.location.origin)
      url.searchParams.set("q", key)
      const resp = await fetch(url, { signal, headers: { Accept: "application/json" } })
      if (!resp.ok) return []
      const items = (await resp.json()).items || []
      this.cache.set(key, items)
      return items
    } catch {
      return []
    }
  }
}

// Text inserted for a candidate: the username plus a trailing space
export const mentionText = (user) => `@${user.username} `
