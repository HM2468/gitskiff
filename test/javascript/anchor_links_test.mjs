import { test } from "node:test"
import assert from "node:assert/strict"

let onClick
globalThis.document = { addEventListener: (_name, listener) => (onClick = listener) }
globalThis.window = { location: { href: "http://host/repo/commit/abc?view=split#diff-a" } }
await import("../../app/javascript/lib/anchor_links.js")

function cancelled(url) {
  let prevented = false
  onClick({ detail: { url }, preventDefault: () => (prevented = true) })
  return prevented
}

test("leaves an anchor of the current page to the browser", () => {
  assert.equal(cancelled("http://host/repo/commit/abc?view=split#diff-b"), true)
})

test("keeps Turbo visits for other pages", () => {
  assert.equal(cancelled("http://host/repo/commit/def#diff-b"), false)
  assert.equal(cancelled("http://host/repo/commit/abc?view=unified#diff-b"), false)
  assert.equal(cancelled("http://host/repo/commit/abc?view=split"), false)
})
