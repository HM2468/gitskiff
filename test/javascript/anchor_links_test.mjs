import { test } from "node:test"
import assert from "node:assert/strict"

let onClick
const announced = []
globalThis.document = {
  addEventListener: (_name, listener) => (onClick = listener),
  dispatchEvent: (event) => announced.push(event.type),
}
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

test("announces the jump", () => {
  announced.length = 0
  cancelled("http://host/repo/commit/abc?view=split#diff-b")
  cancelled("http://host/repo/commit/def#diff-b")
  assert.deepEqual(announced, ["anchor:jump"])
})

test("keeps Turbo visits for other pages", () => {
  assert.equal(cancelled("http://host/repo/commit/def#diff-b"), false)
  assert.equal(cancelled("http://host/repo/commit/abc?view=unified#diff-b"), false)
  assert.equal(cancelled("http://host/repo/commit/abc?view=split"), false)
})
