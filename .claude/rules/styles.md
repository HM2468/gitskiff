---
paths:
  - "app/assets/**/*"
---

# Styles

- Colors come from the theme tokens, checked in every theme; font sizes and families only in `modules/typography.css`.
- Control heights come from the `--control-height*` variables.
- **No CSS override hell** (§F16): edit the declaration that owns a style; override our own CSS only for a variant or a state; no compensating offsets or `!important`; revert a failed attempt before the next.

Read before editing: `docs/coding_rules/frontend.md` `docs/coding_rules/themes.md`
