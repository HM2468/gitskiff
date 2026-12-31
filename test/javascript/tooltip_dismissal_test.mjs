import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { runInNewContext } from "node:vm"

const source = readFileSync(new URL("../../app/javascript/lib/tooltip_dismissal.js", import.meta.url), "utf8")

function setup() {
  const listeners = new Map()
  const tips = []
  runInNewContext(source, {
    document: {
      querySelectorAll: () => tips,
      addEventListener: (type, handler, capture) => listeners.set(type, { handler, capture }),
    },
  })
  const fire = (type, options = {}) => listeners.get(type).handler({ type, ...options })
  function hint() {
    const child = {}
    const owner = {
      hovered: true,
      contains: (target) => target === owner || target === child,
      matches(selector) {
        return selector === ":hover" ? this.hovered : this.hovered || this.focused
      },
    }
    const classes = new Set()
    const tip = {
      isConnected: true,
      closest: () => owner,
      classList: { add: (name) => classes.add(name), remove: (name) => classes.delete(name) },
    }
    tips.push(tip)
    return { owner, child, tip, hidden: () => classes.has("tooltip-dismissed") }
  }
  return { listeners, fire, hint }
}

test("pointer activation hides hints before a dropdown can stop propagation", () => {
  const { listeners, fire, hint } = setup()
  const item = hint()
  assert.equal(listeners.get("pointerdown").capture, true)
  assert.equal(listeners.get("click").capture, true)
  fire("pointerdown", { target: item.child })
  assert.equal(item.hidden(), true)
  fire("click", { target: item.child })
  assert.equal(item.hidden(), true)
})

test("moving inside a trigger keeps it dismissed; leaving restores the next hover", () => {
  const { fire, hint } = setup()
  const item = hint()
  fire("click", { target: item.child })
  fire("pointerout", { target: item.child, relatedTarget: item.owner })
  assert.equal(item.hidden(), true)
  fire("pointerout", { target: item.owner, relatedTarget: {} })
  assert.equal(item.hidden(), false)
})

test("moving focus into an open menu does not restore a still-hovered hint", () => {
  const { fire, hint } = setup()
  const item = hint()
  fire("click", { target: item.child })
  fire("focusout", { target: item.owner, relatedTarget: {} })
  assert.equal(item.hidden(), true)
  item.owner.hovered = false
  fire("pointerout", { target: item.owner, relatedTarget: {} })
  assert.equal(item.hidden(), false)
})

test("keyboard activation and Escape dismiss hints, ordinary typing does not", () => {
  for (const key of ["Enter", " ", "Escape", "a"]) {
    const { fire, hint } = setup()
    const item = hint()
    item.owner.hovered = false
    item.owner.focused = true
    fire("keydown", { target: item.child, key })
    assert.equal(item.hidden(), key !== "a")
  }
})

test("delegation covers hints inserted after initial page load", () => {
  const { fire, hint } = setup()
  fire("click", { target: {} })
  const item = hint()
  fire("click", { target: item.child })
  assert.equal(item.hidden(), true)
})

test("Turbo clears transient dismissal before caching or replacing the page", () => {
  for (const event of ["turbo:before-cache", "turbo:before-render"]) {
    const { fire, hint } = setup()
    const item = hint()
    fire("click", { target: item.child })
    fire(event)
    assert.equal(item.hidden(), false)
  }
})
