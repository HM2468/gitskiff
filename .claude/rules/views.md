---
paths:
  - "app/views/**/*"
  - "app/helpers/**/*"
  - "app/javascript/**/*"
  - "config/importmap.rb"
  - "vendor/javascript/**/*"
---

# Views, helpers, JavaScript

- Reuse the shared component in `app/views/shared/` / `ui_components_helper.rb` before writing any control.
- Icons through `remix_icon`. No color, height or font-size utilities on buttons and controls.
- No `alert` / `confirm` / `prompt`; no user-facing literal in JavaScript.
- A form submitted to another action (`formaction`, rewritten `action`) passes `authenticity_token: form_authenticity_token`.
- Dependencies are vendored, never from a CDN.

Read before editing: `docs/coding_rules/frontend.md` `docs/coding_rules/components.md`
