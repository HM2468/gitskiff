# Coding rules — frontend

Rules for everything a user sees. [CLAUDE.md](../../CLAUDE.md) points here. Rules are cited as `§F1`…;
`§G1`… are in [coding_rules/general.md](general.md). How the frontend is put together:
[frontend.md](../frontend/frontend.md).

| Group | Rules |
|---|---|
| Components and interaction | F1 Reuse shared view components · F2 Icons · F3 Buttons · F4 Unified control height · F5 No native browser dialogs · F6 Second-confirm dialogs · F7 Search boxes · F8 List dividers |
| Visual design | F9 Color themes · F10 Typography · F11 Page maximum width · F12 Design for long translations |
| Content, layout and assets | F13 Markdown rendering and editing · F14 Layout behavior · F15 Vendored dependencies |

---

## Components and interaction

### F1. Reuse shared view components — never re-implement

Before writing any form control or common UI element, check `app/views/shared/` and `app/helpers/ui_components_helper.rb` for an existing component. Known components:

| Need | Use |
|------|-----|
| Single date input | `render 'shared/date_picker', name: 'model[field]'` — never a raw `<input type="date">` or manual flatpickr. Locals: `value` ("YYYY-MM-DD"), `placeholder`, `alt_input_class`, `append_to_closest_dialog` (true inside a `<dialog>`) |
| Date range | `render 'shared/date_range_picker', ...` |
| Dropdown menu (any trigger opening a floating panel) | `render layout: 'shared/dropdown', locals: { trigger:, menu_class:, … } do %> rows <% end` — the one shell: the `dropdown` controller's wrapper, the captured trigger and the `.dropdown-menu` panel; `search: { placeholder:, data: }` adds the filter row on top (`shared/_dropdown_search`), the only difference between a searchable menu and a plain one. `ui_dropdown` and `ui_select_dropdown` render through it. Never write `data-controller="dropdown"`, a `data-dropdown-target="menu"` panel or a filter row by hand, and never give a panel its own background, border, shadow or row hover (locals are listed in the partial; menus built in JavaScript use the same `.dropdown-menu` / `.dropdown-item` classes) |
| Select dropdown | `ui_select_dropdown name:, options:, selected:` helper |
| Search box (every search / filter text input: a list page's search, a dropdown menu's filter, a picker panel, a file-tree filter) | `render 'shared/search_form', url:, hidden:, placeholder:` — a GET form with the page's other query parameters, sent after a pause in typing and on Enter; `render 'shared/search_box', name:, value:, placeholder:` — the box alone (`submit: true` only when it sits in a GET form it should send; `name: nil` for a box only read in the browser); `render 'shared/search_clear_btn', value:, extra_class:` beside the input of a menu's own filter row. Never hand-roll a debounce, an `input->…#search` action, a clear button or a bare `<input type="search">` (§F7) |
| File tree (the pane beside a page's content — a search box on top, tree rows under it: the repository file tree on `repos/trees/show` and `repos/blobs/show`, the knowledge base's tree and its flat lists) | The classes of `modules/file_tree.css`: `aside.file-tree-pane` (the `sidebar-resize` target, `min` 200 / `max` 480; 288px by default), `div.file-tree-search` around a `shared/search_box`, the scrolling lists as `.file-tree`, every row as `.file-tree-row` with its depth in `style="--file-tree-depth: N"` (a row that opens nothing adds `.file-tree-row--static`), the icon `.file-tree-icon` and the name `.file-tree-name`; the handle is `render 'shared/file_tree_resize_handle', label:`; the open file / document is `.is-selected` (with `aria-current`). Only the folder color differs between the trees: `.repo-folder-*` / `.kb-folder-*` (§F9) on the folder's icon and name. Never give a tree rows of its own (utility-built rows, a per-tree padding, indent or search input); rows built in JS (`repo_sidebar_controller`, `kb_tree_controller#_buildNode`) use the same classes as their partial |
| User select (single/multiple, searchable, avatar chips) | `render 'shared/user_dropdown_list', input_name:, mode:` + either `users:` (lean `[{id:, name:, avatar_url:}]` array, local filter) or `remote_url:` (JSON endpoint with q/page, infinite scroll). Submits comma-separated user ids |
| Informational banner (system usage notes) | `render 'shared/info_banner', message:, extra_class:` — sky style; use `full_width: true` for page-level notices so they align with the page content (§F11). The default `max-w-3xl` cap is for local hints. |
| Empty state | `render 'shared/empty_state', icon:, title:, description:` — optional `icon_class:` (classes replacing the icon's default `text-5xl text-gray-300`, e.g. a tinted badge) and `content:` (a pre-rendered block under the description, such as the compare page's list of refs to pick) |
| Phase column (a not_started / progressing / resolved / rejected board column) | `section.phase-column` > `header.phase-column-header.phase-<phase>` > `h?.section-title.phase-column-title` with a bare `ticket_phase_tag(phase)` and an optional `span.phase-column-count`, then the cards in `.phase-column-list` (`modules/shared.css`; the sprint board and the ticket states page). The page only supplies the grid around the columns and the card padding — never hand-roll the framed column, the tinted band, the tag wrapping or the count pill, and never pass an extra class to the tag. The band's tint alone (a surface plus the matching ink, no layout) is `.phase-tint`: the icon rail carries it, mixing `--app-rail-tint` into `--app-sidebar-bg` (§F9) |
| Frosted-glass card (a ticket card / row on a phase column or a tinted pane, an icon-rail tile) | `.glass-card` (static; also the rail's items) or `.sprint-card` (lifts on hover) — the translucent surface, frame, shadow and `rounded-md` corners are in the class; the padding stays in the markup (`px-3.5` keeps the text flush with the column header). A dark surface retints it through `--glass-bg` / `--glass-top-edge` / `--glass-frame` set on the card (the dark rails — navy, forest, charcoal — in `themes.css`) |
| Flyout menu (the secondary navigation beside the icon rail in the application / profile_settings layouts) | Not a column of the layout but a flyout of the rail: the shell mounts `flyout-menu` + `sidebar-resize`, the menu is `#gs-flyout-menu` (`shared/team_flyout_menu`, `shared/user_flyout_menu`) holding one panel per tile of the rail — `render layout: 'shared/flyout_menu_panel'`: the tile's wording for a title, the rows inside `.gs-flyout-menu-scroll`, keyed to its tile by `data-flyout-menu-scope` — every tile's menu is rendered on every page of its namespace (the rail and the menus share `namespace_rail_items`; the data is `FlyoutMenus`, reached as `flyout_menus` in a controller or view), the page's own shown and the others `hidden` until the pointer rests on their tile, as a flyout a card beside the tile whose menu it shows, as tall as its rows, on the rail's own ground (the `--app-flyout-menu-*` tokens, so it follows every theme). Rows come from `render 'shared/flyout_menu_nav', items:, active_sub:` (`a.flyout-menu-tab.selected-tab` is a frosted-glass tile with the open tab's color bar on its right edge; only the page's own menu has a selected row) — and nothing else: every layout menu holds its title (the flyout menu only) and tabs, never a caption, a group heading or any other text that is not a tab (the repository settings and insights panels included, which have no title); lists that were told apart by a caption sit a gap apart and keep its wording as the nav's `aria_label:`. The user's Workspaces menu is the one menu with a control besides its rows: the header's namespace list (`FlyoutMenus#workspaces`, described by `namespace_list_entries`, the personal workspace first) under the shared search box, which narrows the rows in the browser (`list-filter` on a wrapper inside the panel; a row is matched by its `data-search`); a row takes an `avatar:` and a `hint:` in place of its icon and count. Hover intent on the rail opens it, the card follows the tile under the pointer, it folds once the pointer and the focus have left, it stays across Turbo visits, and its width is dragged at the card's right edge; without a hover or below 768px it is the in-flow column. Never size it, place it or color it in a view, and never hand-roll its hover, carry-over or highlight motion — change the controller / `modules/shell.css` "Flyout menu" ("Layout behavior" below) |
| On/off switch (boolean field) | `render 'shared/switch', name:, checked:, label:, data:` — submits `1`/`0` (hidden fallback). Where a form builder / custom input is needed, inline a `peer sr-only` checkbox followed by `<span class="switch-track"></span>` — never re-type the track utilities. Checked colors (switches, checkboxes, radios via inherited `accent-color`) come from `--control-accent`; never put `accent-*` / `text-*` / `peer-checked:bg-*` colors on a control |
| Confirm dialog | `shared/second_confirm` partial or `turbo_confirm` (see §F6) |
| Command or snippet to copy | `shared/code_block`. See §F13 for rendering and palette rules. |
| Submenu inside a dropdown (e.g. avatar menu → Language / Theme) | `data-controller="submenu"` with a `trigger` button and a `panel` (`submenu_controller.js`: hover intent, close grace period, sibling switch delay, click / keyboard toggle) — never a CSS `group-hover` submenu, which drops as soon as the pointer slips out |
| A menu on the rail's ground (the header's create (+) menu only; the account menu and its Language / Theme panels are light dropdowns) | `menu_class: 'dropdown-on-rail'` on the `ui_dropdown` — the flyout menu's card as a floating menu: its ground, inks, hover wash and selected tile (the frosted tile with the right-edge color bar) come from the `--app-flyout-menu-*` tokens, so it follows every theme and its rows carry no color utility (icons `dropdown-item-icon` + a size utility, rules `dropdown-divider`). Every other dropdown keeps the light `.dropdown-menu` surface |
| Avatar | `render 'shared/avatar', subject:, size:, link:` |
| Avatar with its upload control (the general settings page of a team and of the user: the column at the right of the Profile details form) | `render 'shared/avatar_editor', subject:, upload_url:` — the avatar with the Change avatar button and the format hint stacked under it (`avatar_upload_controller` opens the picker and submits the chosen file). It lives on the settings page only, never in the flyout menu (a hover flyout, which shows no avatar); the upload endpoint's turbo stream replaces `#settings-avatar-editor` and redraws the header's avatars |
| Any button (`<button>`, `button_to`, or a `link_to` styled as a button) | `.btn` + `.btn-{sm,md,lg}` + one variant, or the `ui_button` / `ui_button_class` helper — full rules and the variant list in §F3. Never hand-roll `border` + `px-*` + `py-*` + `rounded-*` on a button — that's how button heights drift out of sync across pages. `.btn` always reserves a 1px transparent border, so bordered and borderless variants render at the same height. |
| Icon-only square button (copy/edit/delete/download/close triggers) | `.btn-icon` + `.btn-icon-{sm,md,lg}` + one icon variant (§F3). Exempt: `markdown-editor-toolbar-btn`, `pagination-btn`, `diff-file-action-btn` — those are intentionally separate systems, don't migrate them to `.btn-icon`. |
| Copy icon with "Copied" feedback | `render 'shared/clipboard_btn', text: (or url:)` — tooltip, copied label and icon size come from the partial; never hand-roll a copy `<button>` + `tooltip-tip`. |
| Edit pencil with a tooltip | `render 'shared/edit_btn', tooltip:, data: { action: }` — the pencil counterpart of `shared/clipboard_btn` (md ghost button, `text-lg` icon); `href:` renders a link instead, `extra_class:` for layout only, `tooltip_extend: :left | :right` when the control sits at an `overflow-hidden` container's edge (a centered tip would be clipped). Pass the full wording as `tooltip:` (e.g. "Edit description"), it is the `aria-label` too. |
| Save / Cancel actions | One canonical pair of keys: submit `t('common.save')`, cancel `t('common.cancel')` — generic UI wording always reuses the existing `common.*` keys (don't reinvent the wheel, never mint per-page save/cancel duplicates). **Dialogs**: bottom footer right-aligned, `[Cancel btn-secondary btn-md]` `[Save btn-primary btn-md]`, `flex justify-end gap-3` (canonical footer: `flex justify-end gap-3 px-6 py-4 border-t border-gray-100`). **Page forms** (full pages + inline collapse forms): bottom row left-aligned (`flex flex-wrap gap-3`), `[Save btn-primary btn-md]` `[Cancel btn-secondary btn-md]`. Create and edit both say Save — no create/edit label switching. Verb submits keep their verb (Send test, Add members, Generate token, Commit, Transfer, Delete, Change namespace, Submit review, Save draft…) but follow the position rules. Inline comment/reply edit rows keep their own compact btn-sm sizing. |

### F2. Icons — `remix_icon` helper only

Never hardcode `<i class="ri-*">` in views. Always:
1. Register a semantic key in `app/helpers/ui_icons_helper.rb` → `REMIX_ICONS` hash (e.g. `:ticket`, `:branch`)
2. Use `<%= remix_icon(:key) %>` or `<%= remix_icon(:key, extra_class: '...') %>` in views
3. Extra HTML attrs: `remix_icon(:key, extra_class: '...', data: { foo: 'bar' })`
4. Check for an existing semantically-similar key before adding a new one.

### F3. Buttons — one shared system, colors only from `--btn-*` tokens

Every button in the app — `<button>`, `button_to`, `f.submit`, `button_tag`, a `link_to` or JS template styled as a button — uses the shared classes in `modules/buttons.css`, or the `ui_button` / `ui_button_class` helper (`app/helpers/ui_components_helper.rb`) that emits them. Nothing else defines button colors, so a theme switch recolors all of them at once.

- **Structure**: text buttons are `.btn` + a size `.btn-{sm,md,lg}` + exactly one variant; icon-only buttons are `.btn-icon` + `.btn-icon-{sm,md,lg}` + exactly one icon variant. Heights come from the control-height variables (§F4) and never change per variant or theme; layout utilities (`w-full`, `ml-auto`, `mt-*`, `absolute …`, `flex-shrink-0`) are fine.
- **Text variants**:

  | Variant | Use for |
  |---------|---------|
  | `btn-primary` | the one main action of a view or dialog (at most one per screen region) |
  | `btn-secondary` | accent outline: cancel, the alternative next to a primary |
  | `btn-outline` | neutral bordered: toolbar actions, "Add file", unselected filter tabs |
  | `btn-subtle` | neutral filled: inline "Add …" rows in forms |
  | `btn-tint` | accent tint: inline counters that link to a view ("3 commits") |
  | `btn-ghost` | no chrome until hover: low-emphasis and dropdown triggers in toolbars |
  | `btn-black` | strongest neutral: the selected tab of a segmented filter |
  | `btn-glass` | a filter chip on a glass ground (the inbox and shared filter rows, the merge box's secondary actions): the `glass-card` surface with the header bar's control ink and hover wash; modifiers `btn-glass-selected` (the active chip, on the header's selected tile), `btn-glass-danger` (destructive), `btn-glass-accent` (the selected ink) |
  | `btn-danger` / `btn-danger-outline` | destructive actions (filled for the confirming step) |

  Split buttons: the arrow segment adds `btn-split-end`; a filled trigger's caret is a bare `dropdown-caret` — it inherits the button's ink (the `forms.css` rule for primary / black / danger). Never add `text-white` to a caret or anything else on an accent surface: forest's accent takes a dark `--btn-accent-fg`, and only the tokens follow the theme.
- **Icon variants**: `btn-icon-ghost` (default: copy, edit, menu, and every dialog / modal close button as `btn-icon btn-icon-sm btn-icon-ghost`), `btn-icon-on-dark` (dark terminal-style blocks), `btn-icon-outline` (bordered, beside form rows), `btn-icon-strong-outline` (dark bordered add / reorder controls), `btn-icon-danger` (destructive). Modifier `btn-icon-hover-danger` keeps a remove / delete button quiet until hovered. Icon-only buttons always have an `aria-label` (and usually a tooltip).
- **Never on a button**: color utilities (`bg-*`, `text-*`, `border-*`, `hover:*`, `focus:ring-*`), inline `style` colors, a hand-rolled `rounded` + `px-*` + `py-*` combination, or a per-file CSS rule with its own hex values. Third-party widgets restyled in CSS (e.g. Swagger's dialog buttons) read the `--btn-*` tokens too.
- **States are built in**: disabled → `disabled` attribute (opacity + not-allowed cursor; hover is suppressed), keep the same variant — never swap in gray classes for a disabled look. Focus shows a `:focus-visible` outline from the shared rule — never remove it. A pending submit shows the `[data-submitting]` spinner (`data-debounce` forms, `app/javascript/lib/debounce.js`).
- **Missing a look?** Add a variant — the rule in `modules/buttons.css`, its `--btn-*` tokens in `modules/tokens.css` (`:root`) and `modules/themes.css` with values for every theme, a line in the tables above and in the `ui_button` doc comment — instead of styling a single button.
- **Exempt systems** (keep their own classes, don't migrate): `markdown-editor-toolbar-btn`, `pagination-btn`, `diff-file-action-btn`, the Markdown code-block / diagram toolbars on code surfaces, and header bar controls (`.gs-header-control`, §F9).

### F4. Unified control height — never hardcode heights on inline controls

All single-line controls (buttons, icon buttons, text inputs, selects, dropdown triggers, search boxes) share one height system, defined by three CSS variables in the `:root` block of `app/assets/tailwind/modules/tokens.css`:

```css
--control-height-sm        /* 26px */
--control-height           /* 30px — md, the default */
--control-height-lg        /* 34px */
--control-height-textarea  /* 78px — every multi-line field (3 text rows) */
--input-max-width          /* 48rem — the one field measure, never full-bleed */
```

Classes already wired to these variables: `.btn` (+ `.btn-{sm,md,lg}`), `.btn-icon-{sm,md,lg}`, `.form-input` (single-line only; textareas get `--control-height-textarea`, `select[multiple]` keeps natural height), `.form-textarea`, `.search-box`. Every multi-line input is one height site-wide, regardless of its `rows` attribute; the auto-resize comment boxes opt out with `!h-auto`, and code-editor hosts (CodeMirror textareas) are a separate system. Every text field and textarea also stops at `--input-max-width` instead of stretching full-bleed — narrower containers (dialogs, panels) keep filling their own width, so never wrap an input in a per-page width hack (`w-1/2`, `w-96`); form columns use `max-w-3xl`.

Rules:
- **Never** put `h-8` / `h-9` / `h-10` / `py-*` on any inline control in a view. Height comes from the class (`.btn`, `.form-input`, `.search-box`); adjust size with the `sm`/`md`/`lg` variants only.
- Dropdown trigger buttons must use `form-input` or `btn btn-md dropdown-trigger` — never hand-roll `border + px-* + py-*` triggers. Every `.form-input` / `.form-textarea` carries the one base look: the filled flat surface (idle `#eef1f4`, hover `#e4e9ef`, focus opens to white with the shared 3px ring — the `--input-*` tokens of §F9, values in `modules/tokens.css`, rules in `modules/forms.css`). `form-input-borderless` is a legacy no-op next to `form-input`; it remains only for non-input control surfaces (wrapper divs around a bare inner input, dropdown trigger rows).
- If a one-off container must match control height and no class fits, use the arbitrary-value utility `h-(--control-height)` — still driven by the same variable.
- Filter/search inputs **inside** dropdown panels (`.dropdown-filter`, user-select panel search) are not inline controls — leave their own sizing alone.
- To retune heights app-wide, change the three variables — nothing else.

### F5. No native browser dialogs — always use in-page `<dialog>` partials

Never use `window.prompt()`, `window.alert()`, or `window.confirm()` in JS. They render unstyled browser chrome (shows "site says…"), can't be styled or i18n-formatted, and break the confirm-dialog conventions in §F6. Instead:

- **Confirmations**: `shared/second_confirm` partial or `turbo_confirm` (see §F6); for JS-driven dynamic content, render a `<dialog>` partial with a message target the controller fills in.
- **Text input / forms**: render a `<dialog>` partial (modal pattern: `data-controller="modal"` + `dialog#showModal()`, or controller-managed targets) with `.form-input` fields.
- Dialog markup convention: `rounded-xl border border-gray-200 shadow-xl backdrop:bg-black/40`, backdrop click closes (compare `repos/tags/_new_tag_modal.html.erb`, `teams/knowledge_bases/_create_dialog.html.erb`).

### F6. Second-confirm dialogs — object in bold italic

Never wrap the operation object in quotes (`"%{name}"` / `「%{name}」`) in confirm messages. Always render it as bold italic:

1. Put the markup in the locale value, and name the key with an `_html` suffix so Rails marks it html-safe and auto-escapes interpolated values:
   ```yaml
   # app.en.yml / app.zh-CN.yml
   confirm_delete_html: Are you sure you want to delete <em><strong>%{name}</strong></em>?
   ```
2. In views, pass the raw value — do NOT pre-escape with `ERB::Util.html_escape` (double-escaping bug) and do NOT wrap it with markup helpers:
   ```erb
   t('...confirm_delete_html', name: tag.name)
   ```
3. Two supported implementations, both render HTML bodies:
   - Dialog partial: `render 'shared/second_confirm', title:, message: t('..._html', ...)`
   - Turbo form confirm (custom dialog from `app/javascript/application.js`): `form: { data: { turbo_confirm: t('..._html', ...) } }` or a JSON payload `{ title:, body: }`
4. Never use `data: { confirm: }` / `data-confirm` — nothing handles it (no Rails UJS). Always use `turbo_confirm`.

**Flash messages.** Render the operation target in bold italic (`<em><strong>…</strong></em>`) across success, error, and informational flashes. The shared Rails and JavaScript flash renderers convert paired quotation delimiters around target names into this emphasis and escape the text. Use those renderers for new flashes and pass localized plain text. Keep apostrophes that are part of a word or name.

### F7. Search boxes — one controller, the same behavior everywhere

Every search or filter text input — a list page's search, the filter row of a dropdown menu, a picker panel, a file-tree filter — is driven by the one `search-box` controller (`app/javascript/controllers/search_box_controller.js`): type, pause, search. Auto-submitting, clearing and the keys are its job, globally; page code only shows the results. Never hand-roll a debounce, an `input->…#search` / `#filter` action, a clear button or a bare `<input type="search">`. **Read [docs/frontend/search_box.md](../frontend/search_box.md) before changing the controller's timings or the typing carried across the page swap** — the pause values, their rationale and the retuning procedure live there.

- **Markup**: `render 'shared/search_form', url:, hidden:, …` for a list page (a GET form carrying the page's other query parameters, so a search keeps them); `render 'shared/search_box', name:, value:, placeholder:, submit:` for the box alone — `submit: true` only when the box sits in a GET form it should send (the new-repository form's .gitignore filter is inside a POST form: its box only announces its query); `name: nil` for a box that is only read in the browser; `manual: true` for a search too costly to run while typing (code search): it searches on Enter and on clearing only. A dropdown menu or picker panel gets its filter row from `shared/_dropdown_search` (`search:` on `shared/_dropdown`): the row mounts the controller itself, so it travels with the menu when the `dropdown` controller portals it under `<body>`, which drops the targets and actions of any controller outside it.
- **Behavior**: a query is searched once the user pauses — 300 ms after the last keystroke when the results change in place (a picker, a list filtered in the browser), 500 ms when the box sends its form, because that navigates the page and a premature submit cuts a word in two (trimmed; the same query is not searched twice) — and announced on the input as `search-box:search` (`event.detail.query`, bubbles). A box that sends its form keeps the typing going across that navigation: Turbo replaces the page, so the controller copies the text typed while it was loading into the new page's box (`turbo:before-render`) and the connecting box takes the focus and the caret back, searching the newer text once its own pause is over; a link followed meanwhile or a history restoration drops it. Enter searches at once and never submits a surrounding form implicitly; the clear button and Escape in a box with text empty the box, search again and keep the focus; Escape in an empty box is announced as `search-box:escape` (the shared `dropdown` controller closes its menu on it). Page code that empties a box itself dispatches `search-box:reset` (`bubbles: true`) on the input: the box clears without searching. An IME composition is never cut short.
- **Consumers show results only**: a controller that filters or fetches takes `search(event)` and reads `event.detail.query` — `data-action="search-box:search->my-controller#search"` on an ancestor inside the same scope, or a listener wired by hand on the input when the consumer sits outside a portaled menu (`repo_switcher_controller`). It keeps no timer and no `search` target; a fetching consumer drops stale responses (a request counter). `auto-submit` forms ignore the box's `change` event — the box sends its own form.
- Not search boxes (they keep their own code): the @-mention picker (`app/javascript/lib/mention_picker.js`, an autocomplete popover) and CodeMirror's search panel.

### F8. List dividers — use the shared theme-aware CSS

Use `app/assets/tailwind/modules/list_dividers.css` for standard list and table separators, including API docs, commits, branches, tags, and LFS files. Both utilities draw the line in `--app-list-divider` (derived from `--app-panel-border` in `tokens.css`) so the line follows the active theme; the hovered / focused row takes `--app-list-divider-highlight`.

- Use `list-dividers` on the list container or `tbody` for separators between direct child rows.
- Use `list-divider` on a row or header that needs a bottom line. For third-party markup such as Swagger UI, apply it with `@apply list-divider` in the feature stylesheet. API docs use it on every operation, including the last one in each group.
- `list-header` (a table header's band, `--app-header-hover-bg`) and `list-surface` (the list's ground) live in the same module.
- Keep the divider width and color in the shared module. Use equal top and bottom padding to center row content between separators.

## Visual design

### F9. Color themes — chrome and button colors come from tokens only

Themes: `paper` (default, warm white and black — guests and the sign-in / sign-up pages included), `classic` (the original look, the `:root` token values), `airy` (light blue-tinted chrome), `sage` (mist green), `navy` (dark icon rail), `forest` (dark green icon rail), `charcoal` (near-black icon rail with acid green) — the header bar stays light in all of them: white in `classic`, the theme's own light tint in the others. Every value lives in `app/assets/tailwind/modules/`: the `:root` block in `tokens.css` is classic, the `html[data-theme="…"]` blocks in `themes.css` override it.

- **What a theme may change**: only the chrome tokens (`--app-*`: icon rail, flyout menu, content canvas and the header's `--app-header-*` family — its light tint and the open tab's selected pair, see the next bullet), the button tokens (`--btn-*`, §F3, which `--control-accent` — switches, checkboxes, radios — follows), the input tokens (`--input-*`: the filled form-control family — idle fill, hover step, focus background and ring, disabled surface; the error edge and input text colors stay semantic), the tooltip tokens (`--tooltip-tip-*`: the short hint's dark pill; `--tooltip-card-*`: the light card of long text, tinted by the theme through `tokens.css`) and the folder tokens (`--repo-folder-*` / `--kb-folder-*`). Folder icons and names in repo trees / listings and knowledge-base trees use `.repo-folder-icon` / `.repo-folder-name` (tree) / `.repo-folder-row-name` (listing) and `.kb-folder-icon` / `.kb-folder-name` — never a color utility or hex; repo folders stay the blue family and KB folders the amber family in every theme. Repository source views use the scoped `--code-*` and `--syn-*` palette in `.code-theme`. Markdown surfaces and embedded code follow §F13. Form input surfaces retint through the `--input-*` family in `modules/forms.css`. The primary link color `--color-primary` and the semantic colors (`--color-success` / `-danger` / `-warning`) stay the same in every theme.
- **The header stays light in every theme — the theme's lightest tint, never its dark rail color**: the header bar (`#gs-header`) is a light bar in all seven themes: white in `classic` (the `:root` values in `tokens.css`), and in every other theme the lightest step of its hue. The theme block sets `--app-header-bg`, `-border`, `-hover-bg`, `-control-bg` and `-control-hover-bg` as one ramp, a step apart so hover and the filled controls still read on the bar — never the rail's own tone, which is too deep to leave a visible hover step (sage's leaves 1.03:1) — and darkens `--app-header-fg-muted` (to gray-600) and `--app-header-link-hover` (to `--color-primary-hover`) by one step, because gray-500 and `--color-primary` fall below 4.5:1 on a tint. The inks stay dark, so the bar is still the place for plain text. `navy`, `forest` and `charcoal` darken the icon rail and its flyout menu alone — a dark rail never takes the header with it. Nothing scoped to `#gs-header` recolors the brand wordmark. The open repository tab is the one selected state on the bar and follows the theme through the header's own selected pair, `--app-header-selected-bg` / `-fg`: `:root` points them at the flyout menu's `--app-flyout-menu-selected-*` (classic and the light themes take that wash and ink as they are), and `navy`, `forest` and `charcoal` — whose flyout is dark with a light ink — set a dark ink of their hue for the light bar (navy its wash too, since the flyout's is white). Do not give a theme a dark header bar — forest and charcoal had one and it was removed on purpose. A light accent (forest's green) takes a dark `--btn-accent-fg`; everything that sits on the accent — the primary button, the checked switch's knob, a filled trigger's caret — reads that token instead of a literal white, and danger keeps its own `--btn-danger-fg`.
- **Chrome markup carries no colors**: never put color utilities (`text-gray-*`, `bg-*`, `hover:bg-*`, `border-*`) on the header bar, the rail (`#gs-namespace-sidebar`), the flyout menu or the content canvas. Header bar elements use the token utilities (`text-(--app-header-fg)` / `-fg-muted` / `-fg-faint`) and `.gs-header-control` (+ `.gs-header-control-filled`) for its buttons; the repository tabs (`.repo-nav-tab`, `repo.css`) and the status chips (`.gs-header-chip`) read the same tokens in their idle and hover pills, the open tab a frosted-glass tile in the `--app-header-selected-*` pair (the flyout menu's selected look — lit top edge and hairline frame; the frame is inset because the nav clips at its edges and the row's first tab sits flush with the left one) — never an underline on the header. Dropdown menus opened from the header stay light and use the normal classes, except the create (+) menu, which opens on the rail's ground (`dropdown-on-rail`, §F1): it reads the `--app-flyout-menu-*` tokens and carries no color utility either. Rail icons inherit `currentColor` — no color on `remix_icon` / `svg_icon` there.
- **Light-on-dark is scoped**: a token that only works on a dark surface (e.g. the inverted white tooltip pill inside `.code-theme`, the dark glass of the rail's tiles and of the flyout menu's and the create menu's selected rows on navy, forest and charcoal) is overridden inside that surface (`html[data-theme="…"] .code-theme { … }`), never globally — auth and landing pages reuse the same classes on light ground.
- **Storage — same as the locale**: `Users::ThemeService` (Redis key `user-theme:<user_id>`, 7-day TTL, unknown / missing → `paper`), `ThemesController#update` at `PATCH /theme`, `ApplicationController#current_theme` (helper; guests get `classic`). Every HTML layout renders it server-side as `<html lang="…" data-theme="<%= current_theme %>">`, so pages load in the right colors without a flash — a new layout must do the same.
- **Front-end selection**: the avatar menu's Theme submenu in `layouts/_header.html.erb` (same hover structure as the Language submenu) lists `Users::ThemeService::AVAILABLE_THEMES`; the current one carries `.selected`. `theme_controller.js` PATCHes the choice and, on success, sets `document.documentElement.dataset.theme` and moves `.selected` — no reload (unlike the locale, a theme only swaps CSS variables). Never read or switch the theme anywhere else (no localStorage, cookies or per-page toggles).
- **Contrast**: every token pair of every theme is checked — text ≥ 4.5:1, icons and control borders ≥ 3:1 — before it ships.
- **Adding a theme**: a token block in `modules/themes.css` (chrome + flyout menu + button + input tokens; a dark rail also sets the header's selected pair for the open repository tab — at least `--app-header-selected-fg`, a dark ink of its hue, and `-bg` too when its flyout's wash would vanish on the light bar), an `AVAILABLE_THEMES` entry, `layouts.header.themes.<id>` in both locales, and the contrast check. A theme with a dark rail retints the rail's glass tiles — the dark-glass rule's selector list takes `#gs-namespace-sidebar .glass-card`, `#gs-flyout-menu` and `.dropdown-on-rail` (the create menu's selected tile) — and sets the flyout menu's own ground and inks (`--app-flyout-menu-*`: the rail's tone, light inks, the selected tile's ink like the selected rail tile; the create menu follows by reading the same tokens). Its header block follows the rule above: the lightest tint of its hue, never the dark rail color.

**Tab hover.** Every tab darkens its ground (`--tab-hover-bg`) on hover and draws no underline; an underline marks the open tab only. Use `.code-page-tab`, `.repo-ref-link`, `.repo-nav-tab` or `.tab-active` / `.tab-inactive` (`modules/navigation.css` "Tab hover") and never add `hover:*` utilities to a tab.

### F10. Typography — every font size and family lives in `modules/typography.css`

All font sizes and families are defined once in `app/assets/tailwind/modules/typography.css`; everything else (views, helpers, JS templates, `repo.css` / `diff.css` / `api_doc.css`, the other modules) only references them. CSS structure: `app/assets/tailwind/application.css` is a pure import manifest — the design system lives in `app/assets/tailwind/modules/` (typography, base, prose, tokens, themes, chrome, file_tree, forms, dropdown, navigation, shared, list_dividers, buttons, tooltips, editor, shell), and import order is the cascade order of the compiled sheet.

- **Tokens** — the `@theme` block: `--font-mono`, plus custom sizes on top of the default Tailwind scale (`text-xs` 12px, `text-sm` 14px, `text-base` 16px, `text-xl` 20px …):

  | Token → utility | Size | Use for |
  |-----------------|------|---------|
  | `text-2xs` | 10px | glyphs inside tiny fixed-size shapes only: counter badges, avatar initials, 16px help circles, chart axis labels |
  | `text-code` | 13px | code: diffs, blame, file views, code tables |
  | `text-code-block` | 14px | Markdown code blocks (`.markdown-code-block`) |
  | `text-dropdown-caret` | 19.6px | the dropdown trigger caret (`i.dropdown-caret`) |
  | `text-inline-code` | 0.85em | inline code / code blocks relative to surrounding text |
  | `text-prose` | 15px | Markdown body (`.prose`) |
  | `text-display` / `text-display-lg` | 40px / 88px | brand wordmark (auth / landing page), error codes |

- **Text roles** — component classes; use them instead of repeating the utilities:

  | Text | Class |
  |------|-------|
  | Page title (top `h2` of a page) | `.page-title` |
  | Section / card / dialog title | `.section-title` |
  | Auth page heading (sign in / sign up / password) | `.auth-title` |
  | Error page status code | `.error-code` |
  | Form field label | `.form-label` |
  | Help text under a field / field error | `.form-hint` / `.form-error-msg` |
  | Body text, table cells, list rows, option / checkbox labels | `text-sm` |
  | Metadata, badges, timestamps, small group captions | `text-xs` |

Rules:
- **Never** use arbitrary sizes (`text-[11px]`, `text-[0.8rem]`) or inline `style="font-size: …"` / `font-family` in views, helpers or JS templates — use a utility, token or role class. A size that doesn't fit the scale gets a new token in `@theme` first.
- CSS files other than `modules/typography.css` use `var(--text-*)` / `var(--font-mono)`, never literal `px` / `rem` sizes or font stacks. Relative `em` sizing is only allowed through `--text-inline-code`.
- `text-xs` is for secondary information only — never for labels, primary content or anything the user must read to fill a form; `text-2xs` never for readable text.
- Control text sizes come from the control classes (`.btn-*`, `.form-input`), see §F4.
- Exempt: mailer views (`app/views/dispatcher/mailer/`, `layouts/*mailer*`) — email clients need inline styles; SVG illustration attributes (`<text font-size=…>` in error-page artwork); icon-font declarations (`font-family: remixicon`).
- To retune typography app-wide, change the tokens / role classes in `modules/typography.css` — nothing else.

### F11. Page maximum width

Page containers globally use Tailwind's `max-w-7xl` for their maximum width. Do not hardcode pixel values or introduce a different page maximum width for an individual feature. Left and right whitespace adapts to the available screen width; this rule does not prescribe fixed padding or margins.

### F12. Design for long translations — never size UI around Chinese text

Layouts are often eyeballed in Chinese, where labels are 2–4 characters. The same label in English is typically 2–3× wider, and German / Russian can be wider still (e.g. "Sprint planning" / "Планирование спринта" vs 迭代规划). Every UI text slot must survive the longest likely translation:

- **Narrow containers** (the flyout menu, `--app-flyout-menu-width` = 15rem and draggable; sidebars, dropdown menus, table cells): never place more than **two** text-bearing boxes side by side; put action links, filter cards and nav items **one per row**, full width (icon + label + optional count/chevron).
- **Labels must not silently truncate**: UI labels (buttons, nav items, headings, card titles) wrap (`min-w-0 flex-1 break-words`) rather than `truncate`. Reserve `truncate` for user-supplied data (names, titles, paths) and always add a `title=` tooltip there.
- **Line breaking is global**: `body { overflow-wrap: break-word }` in `app/assets/tailwind/modules/base.css` wraps text at spaces and breaks only over-long words / URLs. Never add `break-all` to prose (names, descriptions, emails, links) — it splits ordinary words mid-word; it is only for spaceless strings (fingerprints, hashes).
- **Buttons and badges**: no fixed widths (`w-24` etc.) on anything that contains text; let them size to content (`.btn` padding) and allow the row to wrap (`flex-wrap`).
- **Grids of text cards**: only use 3+ columns when the container is wide (main content area); in side panels use `grid-cols-1` or at most `grid-cols-2` with short numeric content.
- When reviewing a layout, mentally substitute the English label and a ~40% longer Russian one; if either would clip or overflow, redesign.

## Content, layout and assets

### F13. Markdown rendering and editing

#### Rendering and layout

Render Markdown through the shared server pipeline. Use `shared/document_prose` for rendered document bodies in knowledge base documents, tickets, and Blob previews. It provides shared prose and themed table styles.

Detail pages must fit the available width without page-level horizontal scrolling. Let long prose wrap and allow flex content columns to shrink. Keep horizontal scrolling inside wide elements such as Markdown tables, code blocks, and diffs.

#### Document titles and editing

Use `shared/document_title` for titles above Markdown content in knowledge base documents, tickets, pull requests, and sprint details. The knowledge base document is the reference. Display at most two lines, place the edit pencil immediately after the visible title, and show the full title in a tooltip when the ellipsis is hovered or focused. The tooltip opens above the ellipsis when space permits and flips below near the top of the pane. Editable titles reuse `ticket-edit`. The input grows from one line to two, then scrolls internally. Enter or clicking outside saves, and Escape cancels. Use the same display component for read-only titles.

Use `shared/markdown_editor` for Markdown editing. Its toolbar, write area, preview, and focus states use the shared theme tokens in `modules/editor.css`. Put the body edit control in its own row at the top of the content card with `shared/markdown_edit_bar`. The row aligns `shared/markdown_edit_action` to the right, with the standard edit pencil and localized **Edit** label. Breadcrumbs are for navigation. Keep the prose selectable and its links clickable.

#### Code blocks and diagrams

Markdown fences and copyable examples share the code-block header, language label, and copy control. Use `shared/code_block` for standalone commands and examples. Pass `code:` for plain text, add `lang:` for Rouge highlighting, or pass `body:` for markup with the shared command, argument, and string classes. The optional `label:` defaults to `bash`. Code samples and the code editor share Breakers-inspired light and Mariana-inspired dark palettes. Mermaid uses the same canvas colors.

Markdown Mermaid rendering uses the shared server pipeline, trusted-layout
Stimulus integration and a locally bundled runtime. Read
[docs/frontend/mermaid_rendering.md](../frontend/mermaid_rendering.md) before changing its
markers, SVG sanitization, Turbo lifecycle or vendored dependencies. Do not
allow user Markdown to set controllers, loosen the HTML sanitizer for SVG,
or introduce runtime CDN dependencies for diagrams.

### F14. Layout behavior

- **Frontend**: Rails 8 Turbo + Stimulus + Tailwind. Layout: `app/views/layouts/application.html.erb`
- **App shell**: pages with a workspace (`.gs-app-shell` — application / repo / profile_settings layouts) never scroll as a document: the body is the viewport, the header keeps its own height and the shell takes the rest, so the icon rail is an in-flow column attached under the header. Only the panes inside (flyout menu, `.gs-workspace-content`, file trees) scroll. Never make the rail `fixed` / `sticky` or give the shell a height computed from the header again.
- **Flyout menu**: in the application and profile_settings layouts the flyout menu (`#gs-flyout-menu`, `shared/namespace_flyout_menu`) is not a column of the layout but a flyout of the icon rail — `flyout_menu_controller` on the shell, the motion in `modules/shell.css` "Flyout menu". With a fine pointer, from 768px up, it is an absolutely positioned card over the content (z-index 29, under the rail's 30, whose tiles the card must never cover; the rail's tooltips are dropped there for every tile — the card names the tile it shows in its title), docked beside the tile whose menu it shows — the one under the pointer, else the page's own — with its title level with the tile, and only as tall as its rows: the controller writes its top as `--gs-flyout-top` (a card whose rows would run past the shell's bottom edge moves up, a taller one scrolls) and places it again on a resize. The rail holds one layout menu per tile (`shared/_flyout_menu_panel`, keyed to its tile by `data-flyout-menu-scope`): every tile's menu is rendered on every page of the namespace, the page's own is in the layout and the others are `hidden` until the pointer rests on their tile — showing a tile's menu is not navigating, the card returns to the page's own menu once the pointer has rested on the rail's blank ground for 250 ms, off the rail it keeps the menu it shows, and only the page's own menu has a selected row. The pointer coming onto the rail opens it after an 80 ms intent delay, the focus reaching the rail or the menu opens it too, it folds 250 ms after the pointer and the focus have both left, Escape folds it, and a menu that was open under the pointer reopens at once after a Turbo visit. The content pane is never a column beside it and never reflows on a hover; without a hover (touch) or below 768px the menu is the in-flow column. The card wears the theme's rail — the rail's ground and the `--app-flyout-menu-*` inks — and its selected row is a frosted-glass tile (`::before`: the rail's selected wash, a lit top edge, a hairline frame — `width: auto`, the sidebars' rule above leaves it 3px wide) with the open tab's color bar on the tile's right edge (`::after`, in the selected ink). The selected rail tile and the menu's selected row draw their highlight on pseudo-elements so it can glide from the item the previous page had selected (`--gs-slide-from`, set by the controller; the previous position travels in sessionStorage, keyed by namespace and by the rail tile the navigation sits under), and the card glides with them (`--gs-card-slide-from`). A tile's navigation is the block of its `render layout: 'shared/flyout_menu_panel'` in `shared/team_flyout_menu` / `shared/user_flyout_menu` — as `nav.flyout-menu-tabs` with `a.flyout-menu-tab.selected-tab` rows from `shared/_flyout_menu_nav`, which carry no color utilities, and a selected row only for the page's own menu — never by mounting its own hover logic.
- **Collapsing header**: in the repo layout `collapsing_header_controller` sits on the body and folds the header — and on the code pages the ref bar — into their rows while a page is read (`body.gs-header-collapsed` in `modules/shell.css`: each bar is pulled away by its own negative margin and the shell grows — never by clipping the header, whose menus are not all portaled; while they fold, the pane's scroll follows its top edge so the content being read stays put). A pane marked `data-collapsing-header-target="scroller"` — the layout's `<main>`, the file list `#main-tree`, the file view's scrollers — collapses it on a downward scroll past 32px; the bars stay folded on any later scroll and return only on a further upward scroll at the pane's top (any wheel tick, ArrowUp / PageUp / Home, a touch pull), on the file view's back-to-top button (`top` target), or on a pane navigating in its frame. A new scrollable pane on a repo page that should drive this takes the `scroller` target; a pane that should not (the file tree) takes nothing.

### F15. Vendored dependencies

Every frontend dependency — CSS, fonts, JavaScript — is vendored
(`vendor/assets/`, `vendor/javascript/`) so private-network deployments
work offline; versions and the upgrade procedure are in
[vendor/javascript/README.md](../../vendor/javascript/README.md). Never link a CDN
in a layout or pin a remote URL in `config/importmap.rb` — the image build
fails on it. The gateway image (nginx + the same build's assets) is built
together with the rails image (bake group `web`); ship them as a pair.
