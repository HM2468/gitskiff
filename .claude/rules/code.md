---
paths:
  - "app/**/*"
  - "lib/**/*"
  - "config/**/*"
  - "db/**/*"
  - "test/**/*"
  - "script/**/*"
---

# Any code

- Never run migrations or hand-edit `db/schema.rb`.
- Comments in English. User-facing text through `t()`, in `en` and `zh-CN`.
- Rails defaults (REST routes, Zeitwerk names, `load_defaults 8.1`). Tests mirror the source path and are listed in `test/integration_plan.rb` and `docs/testing/features.md`.
- `bin/lint --fix` before committing; no other formatter.
- Page sizes from `PageSizes`; `Time.current` / `Date.current`, never `Time.now` / `Date.today`.

Read before editing: `docs/coding_rules/general.md`
