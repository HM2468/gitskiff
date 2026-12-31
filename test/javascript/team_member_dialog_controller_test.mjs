import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { runInNewContext } from "node:vm"

const source = readFileSync(
  new URL("../../app/javascript/controllers/team_member_dialog_controller.js", import.meta.url),
  "utf8"
)
  .replace(/^import .*$/m, "")
  .replace("export default class", "class TeamMemberDialogController")

for (const kind of ["remark", "role"]) {
  test(`portaled menu opens the shared ${kind} dialog for the selected member`, () => {
    const calls = []
    const input = { value: "stale" }
    const name = { textContent: "stale" }
    const form = { querySelector: () => (kind === "remark" ? input : null) }
    const dialog = {
      querySelector: () => form,
      querySelectorAll: () => [name],
      showModal: () => calls.push("show"),
    }
    const id = `team-member-${kind}-dialog`
    const Controller = runInNewContext(`${source}\nTeamMemberDialogController`, {
      Controller: class {},
      CustomEvent: class {
        constructor(type) {
          this.type = type
        }
      },
      document: {
        getElementById: (requested) => {
          assert.equal(requested, id)
          return dialog
        },
        dispatchEvent: (event) => calls.push(event.type),
      },
    })
    const controller = new Controller()
    // The portaled menu has no shared dialog within its own subtree.
    controller.element = { querySelector: () => null }
    controller.selectRole = (selectedForm, role) => {
      assert.equal(selectedForm, form)
      assert.equal(role, "3")
      calls.push("role")
    }
    controller.open({
      params: { dialog: id },
      currentTarget: {
        dataset: {
          url: `/members/42/${kind}`,
          name: "Alice",
          remark: "Updated",
          ...(kind === "role" ? { roleId: "3" } : {}),
        },
      },
    })
    assert.equal(form.action, `/members/42/${kind}`)
    assert.equal(name.textContent, "Alice")
    if (kind === "remark") assert.equal(input.value, "Updated")
    assert.deepEqual(calls, kind === "role" ? ["role", "dropdown:open", "show"] : ["dropdown:open", "show"])
  })
}
