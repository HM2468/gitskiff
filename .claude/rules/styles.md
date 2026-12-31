---
paths:
  - "app/assets/**/*"
---

# Styles

- Colors come from the theme tokens, checked in every theme; font sizes and families only in `modules/typography.css`.
- Control heights come from the `--control-height*` variables.
- Fix a style bug at the declaration that causes it (§F16): no compensating offsets, overrides or `!important`; revert a failed attempt before the next.

Read before editing: `docs/coding_rules/frontend.md` `docs/coding_rules/themes.md`
