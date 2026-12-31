# Frontend

Server-rendered ERB with Hotwire. There is no Node toolchain and no bundler:
Propshaft serves fingerprinted files, tailwindcss-rails compiles the CSS with
the standalone Tailwind binary, and JavaScript modules load through importmap.

| Concern | Technology |
|---------|-----------|
| Templates | ERB (`app/views/`) |
| Navigation, partial updates | Turbo Drive, Turbo Frames, Turbo Streams, morph refreshes over Action Cable |
| Behavior | Stimulus (`app/javascript/controllers/`) |
| CSS | Tailwind CSS v4 (tailwindcss-rails, standalone binary) |
| JS modules | importmap-rails; third-party packages from esm.sh |
| Asset pipeline | Propshaft (digests only, no transpiling) |
| Icons | Remix Icon webfont + inline SVG helpers |
| Markdown | CodeMirror 6 editor; rendered on the server by `Markdown::Renderer` |
| Code highlighting | Rouge, on the server |

The conventions every view must follow — icons, shared components, control
heights, typography, themes, confirm dialogs, long translations — are the
numbered rules in [coding_rules/frontend.md](../coding_rules/frontend.md); i18n and pagination
stay in [coding_rules/general.md](../coding_rules/general.md). This document describes
how the frontend is put together; it does not repeat them.

## Page shell

### Layouts

| Layout | Used by | Structure |
|--------|---------|-----------|
| `application` | default: dashboards, team / user pages, inbox | header; namespace shell (icon rail + content, with the rail's flyout menu) when the URL is inside a namespace, otherwise a centered `<main>` |
| `repo` | `Repos::BaseController` and its subclasses; `PullRequestsController` when scoped to a repo | header, namespace sidebar, repo header + code tabs, optional flyout menu, `<main>` |
| `profile_settings` | profile, SSH keys, access tokens, authorized applications, notification settings | header, namespace sidebar, settings flyout menu |
| `admin` | `Admin::BaseController` | header, admin sidebar |
| `devise` | sign in / sign up / password, unsubscribe landing | centered card, no header |
| `error` | error pages | standalone |
| `mailer`, `notification_mailer` | mail | inline styles (exempt from the CSS rules) |

Layout partials live next to them: `_header` (top bar, inbox badge, avatar
menu), `_flash` (rendered into a fixed toast container), `_header_avatar`,
`_header_namespace_avatar`, and `_header_repo_meta` (the repository's
visibility and the viewer's role as chips on the bar, before the account
controls).

### The namespace shell

Team and user pages share one frame: an icon rail and the content pane; the
flyout menu is a flyout of the rail:

```
┌───────────────────────────── header ─────────────────────────────┐
├─────────┬────────────────────────────────────────────────────────┤
│ sidebar │  main (yield)                                          │
│ (rail)  │    ┌─────────────┐                                     │
│ [tile]──│──▶ │ flyout menu │  (a card over the content, beside   │
│         │    │ (per-tab    │  the tile whose menu it shows, as   │
│         │    │  nav)       │  tall as its rows, opened while the │
│         │    └─────────────┘  rail is hovered)                   │
└─────────┴────────────────────────────────────────────────────────┘
```

- `Gitskiff::NsPathConstraint` resolves the namespace in the URL and
  stores its kind in `request.env['gitskiff.namespace_kind']`
  (`current_namespace_kind`: `'team'` / `'user'` / nil).
- `shared/namespace_sidebar` renders the rail; the page selects its tab
  with `content_for :sidebar_tab`.
- `shared/namespace_flyout_menu` dispatches to `shared/team_flyout_menu` or
  `shared/user_flyout_menu`, which render one layout menu per tile of the
  rail — `render layout: 'shared/flyout_menu_panel'`: the tile's wording for
  a title, the navigation inside `.gs-flyout-menu-scroll` — every panel keyed
  to its tile by `data-flyout-menu-scope`. Every tile's menu is rendered on
  every page of the namespace, so the pointer reads another tile's menu
  without leaving the page: the page's own is the one in the layout, the
  others are `hidden` until the pointer rests on their tile, and only the
  page's own has a selected row. The rail and the menus share one list of
  tiles (`namespace_rail_items`, `NamespaceShellHelper`), and the data of the
  menus comes from `FlyoutMenus` (`app/lib/flyout_menus.rb`, one per request
  through `flyout_menus` in a controller or view); a page that shows the same
  counts itself reads them from there too.
- In the personal namespace one rail tile, My resources, holds the repository,
  pull request, ticket and team lists (`UserResources::TABS`, in that order):
  the tile is selected on each of them, opens the repositories and
  `users/home/resources_nav` in the user flyout menu switches between them.
  The lists filter with dropdowns in their own header (`repos/filter_dropdown`),
  not with flyout menu links.
- Repo pages keep the sidebar (tab "Repositories") and have no flyout menu:
  the repo header and code tabs take its place
  (`content_for :code_page_tabs_bar`). Repo settings and insights render
  their own flyout menu in the same position.
- Pages that need the full width set `content_for :full_width_main`; otherwise
  `<main>` gets the standard `.gs-page-container`.

Personal and team repos use the same views; only the namespace in the shell
differs.

The shell uses `.gs-app-shell` for the viewport height and `.gs-workspace`
for shared column boundaries. The icon rail is `--app-sidebar-width` wide
(56px); the flyout menu is `--app-flyout-menu-width` (240px), dragged at the
handle on its right edge (`sidebar-resize`, stored per browser under
`gitskiff:flyout-menu-width`). `.gs-workspace-content` is the white,
independently scrolling content area. `--app-content-padding` aligns content
gutters across namespace and repository views. File-tree resizing remains
independent.

**The flyout menu opens from the rail** (`flyout_menu_controller` on the
shell, motion in `modules/shell.css` "Flyout menu"). With a fine pointer,
from 768px up, the menu is an absolutely positioned card over the content's
left edge — the content takes the full width and never reflows on a hover.
It docks beside the tile whose menu it shows — the tile under the pointer,
else the page's own — with its title level with the tile, and is only as
tall as its rows: a card whose rows would run past the shell's bottom edge
moves up as far as it takes, and one taller than the shell starts at the top
and scrolls. The controller writes the top as `--gs-flyout-top` (only the
flyout rules read it) and places the card again when the menu is resized, the
shell changes size or the media query turns.
The pointer coming onto a tile, or below the last one, opens it after an 80 ms
intent delay; it stays while the pointer is there, on the menu or in the strip
of tiles up to the menu (the gaps between the tiles included), or the keyboard
focus is on the rail or the menu, and folds 250 ms after both have left (Escape
folds it at once). A folding card is never swapped or moved while it fades, and
its rows have no motion of their own, so no empty card is ever drawn. It carries
across Turbo visits: a menu that was open under the pointer reopens at once
on the new page, without the motion. The selected rail tile and the menu's
selected row draw their highlight on pseudo-elements, so it glides from the
item the previous page had selected (`--gs-slide-from`, set by the controller;
the previous position travels in sessionStorage, keyed by namespace and by
the rail tile the navigation sits under), and the card itself glides from
where the previous page's sat to the tile of the new page
(`--gs-card-slide-from`).

Every tile of the rail has its own menu, and as a flyout the card shows the
one of the tile the pointer rests on — showing a menu is not navigating,
clicking the tile still opens its page. In the gaps between the tiles the card
keeps the menu it shows; below the last tile it returns to the page's own menu
once the pointer has rested there for 250 ms (`REST_DELAY`); off the rail it
keeps the menu it shows, the pointer being on its way to the card. The rail's
tooltips are dropped there for every tile — the card names the tile it shows
in its title — so no pill lands on the card's rows. Without a hover (touch)
or below 768px none of this applies: the menu is the in-flow column again
with the page's own menu and every tooltip — below 768px stacked above the
content with its own bounded scroll area, while the icon rail stays available
on the left.

**The card wears the theme's rail.** Its ground is the rail's own — the rail
tint mixed into the rail tone, light in the light themes and the theme's dark
in navy, forest and charcoal — and its inks come from the `--app-flyout-menu-*`
tokens (`tokens.css`, overridden per theme in `themes.css`): text ≥ 4.5:1 on
the card, on the hover wash and on the selected tile in every theme. The
selected row is a frosted-glass tile like the rail's own tiles (the rail's
selected wash and a hairline frame) with the open tab's color
bar on the tile's right edge, in the selected ink; a hover lays a thin
wash of the selected ink over the row (`--app-flyout-menu-hover-bg`). Icons and counts are a muted step and follow the
row's ink once it is hovered or selected; a row with something to act on
(`alert:`) keeps the danger color while it is idle.
Rows come from `shared/_flyout_menu_nav` (`flyout-menu-tab-icon` and
`flyout-menu-tab-count` in `navigation.css` carry the colors — no color
utility inside the menu). A row may carry an `avatar:` (a User / Team
picture in the icon's slot) and a `hint:` (a muted word where a count sits),
and every row carries `data-search` — its label, or its `search:` — for a
search box over the rows.

**The header's create and account menus open on the same ground.** The
create (+) menu, the avatar menu and its Language / Theme panels
(`layouts/_header`) carry `dropdown-on-rail`
(`dropdown.css`): they are the card as a floating menu. The menu paints the
card's ground (`--app-flyout-menu-ground`) and maps the dropdown palette
(`--dropdown-*`: surface, hover and selected washes, inks, icons, rules, the
selected row's color bar, the focus ring) onto the `--app-flyout-menu-*`
tokens, so it follows every theme without tokens of its own; a hovered row
lays the card's hover wash over the ground, the selected row is the card's
frosted tile with the color bar at its right edge, and its rows float inside
the panel's 6px inset instead of running flush with its edge. Like the
flyout menu's rows it carries no color utility — `dropdown-item-icon` for
the icons, `dropdown-divider` for the rules. Every other dropdown keeps the
light elevated surface.

**A layout menu holds its title and its tabs only.** The flyout menu's title
is its rail tile's wording, written once by `shared/_flyout_menu_panel`
(`h2.section-title.gs-flyout-menu-title`: the section title's size and
weight — a step over the rows, under the page's title — in the menu's
strongest ink, its left edge in line with the icons of the rows). Besides it
no caption, group heading or any other text that is not a tab — in the flyout
menu as in the side panels of the repository pages, which have no title. The
one control besides rows is the search box of the user's Workspaces menu,
which lists the header's namespace switcher (`FlyoutMenus#workspaces`,
described by `namespace_list_entries` — the personal workspace first) and is
narrowed in the browser by the box (`list-filter`); the box is the shared
one on a glass card, its ink the menu's (`modules/shell.css`).
Lists that were told apart by a caption sit a gap apart
(the manual's groups, the inbox filters and its repositories, the members
overview's status and role rows, the repository settings groups), and the
caption's wording stays with the list as its navigation's accessible name
(`aria_label:` of the partial). The side panels of the repository pages
(settings, insights) are not the flyout menu: they are glass cards with their
own markup.

### View directories

Views are grouped by controller (`team_tickets/`, `repo_pull_requests/`,
`repos/`, …). Partials used by more than one module go to `app/views/shared/`;
the catalog of shared components is coding_rules/components.md §F1. Diff rendering shared by
commits, compare and pull requests lives in `shared/diffs/`.

## Turbo

- **Drive** is on everywhere. Opt out with `data: { turbo: false }` for
  downloads and redirects that leave the app (OAuth).
- **Frames** isolate in-page navigation (tabs, filters, inline edit) and lazy
  panels (`turbo_frame_tag ..., src:, loading: :lazy`) for slow queries.
- **Streams** are rendered inline from controllers (`render turbo_stream: [...]`)
  where a form updates several regions; there are no `.turbo_stream.erb`
  templates.
- **Live updates** use morph refreshes rather than hand-written stream
  actions. A page declares `turbo_refreshes_with method: :morph, scroll:
  :preserve` and subscribes with `turbo_stream_from`; the server broadcasts a
  refresh and Turbo re-fetches and morphs the page. Used by the inbox, the
  header inbox badge and the webhook delivery log; Action Cable runs on Redis
  (`config/cable.yml`). Pages whose own forms redirect back to them
  (notification settings) declare morph without subscribing, so a save keeps
  scroll position and open sections.
- `application.js` keeps a `<details>` the user opened from being collapsed by
  a morph, and reserves bottom padding for a fixed pagination bar.

### Confirm dialogs

`application.js` replaces `Turbo.config.forms.confirm` with an in-page dialog.
`data-turbo-confirm` takes a string or a JSON `{ title, body }` whose body may
contain HTML (the `_html` locale keys of coding_rules/frontend.md §F6); button labels come
from `<meta name="confirm-labels">`, so they follow the page locale. Native
`window.confirm` / `alert` / `prompt` are never used (coding_rules/frontend.md §F5).

## Stimulus

- One controller per file, `foo_bar_controller.js` → `data-controller="foo-bar"`;
  `controllers/index.js` eager-loads everything under `controllers/`.
- Controllers own their lifecycle: anything created in `connect()` (editors,
  charts, listeners, observers) is destroyed in `disconnect()`, so Turbo
  navigations, frame swaps and morphs never leak instances.
- Server data is passed in as Stimulus values (`data-*-value`), URLs included
  — controllers do not hard-code routes.
- Generic building blocks: `dropdown`, `select_dropdown`, `modal`, `tabs`,
  `collapse`, `clipboard`, `auto_submit`, `search_box`,
  `user_select`, `datepicker`, `uploader`, `flash`.
  Feature controllers are named after their feature (`pr_review`,
  `sprint_planning`, `kb_tree`, `ticket_field`, `web_hook_auth`, …).
  `search_box` drives every search input (coding_rules/frontend.md §F7); its timings and
  the reasoning behind them are in [Search boxes](search_box.md).

## Styling

`app/assets/tailwind/application.css` is the single entry: a pure import
manifest of the design system, which lives in `app/assets/tailwind/modules/`
(split by function; import order is the cascade order of the compiled sheet):

- `typography.css` — `@theme` tokens: font sizes (`text-2xs`, `text-code`,
  `text-prose`, …), `--font-mono`; plus the text role classes (`.page-title`,
  `.section-title`, `.form-label`, …).
- `tokens.css` — `:root` design tokens: semantic colors, the control heights
  `--control-height{-sm,,-lg}`, and the chrome / button / folder / syntax /
  code / Markdown variables ("classic"; the default theme is `paper`).
- `themes.css` — per-theme overrides (`html[data-theme="…"]`) and the
  code-view palettes scoped to `.code-theme`.
- The remaining modules hold the semantic classes views use instead of long
  utility chains: `chrome.css` (header bar, icon rail, brand),
  `file_tree.css` (`.file-tree*`: the file tree — the repository file tree
  and the knowledge base's tree, only the folder colors differ),
  `forms.css`
  (`.form-input*`, `.search-box`, switches), `dropdown.css` (`.dropdown-*`),
  `navigation.css` (`.is-selected`, `.flyout-menu-tab*`), `shared.css` (code
  block, tabs, `.pagination-btn*`), `buttons.css` (`.btn*`, `.btn-icon*`),
  `tooltips.css` (`.tooltip-*`), `editor.css` (`.markdown-editor*`),
  `shell.css` (the app shell), `base.css` (body globals) and `prose.css` —
  `.prose` for rendered Markdown (a local rule set, not the typography
  plugin).
- `repo.css` (code views), `diff.css` and `api_doc.css` are top-level feature
  sheets imported by the entry; they only reference the module tokens.

Layout utilities (`flex`, `gap-*`, `min-w-0`, …) are written in views
directly; anything that defines a control's size or a text role goes through
the classes above (coding_rules/frontend.md §F4, §F10).

## Markdown

### Editor

`shared/markdown_editor` (locals `content`, `input_name`, optional
`min_height`) with `markdown_editor_controller.js`:

- CodeMirror 6 (`basicSetup`, Markdown language, line wrapping, a local
  highlight style) mounted over a hidden `<textarea>`, which stays the form
  field: every change is copied back and an `input` event fired, so plain
  form submission and other controllers keep working.
- Write / Preview tabs. Preview posts the text to `POST /preview/markdown`
  (`PreviewController#markdown`), which renders it with the same
  `Markdown::Renderer` as saved content — the preview is exactly what will be displayed.
- Toolbar actions (headings, link, image, bold, italic, code, lists, task
  list, rule) edit the CodeMirror selection.
- Pasting or dropping images and videos uploads them to
  `POST /markdown_assets` (25 MB, image and video extensions the renderer can
  display; the stored `Content-Type` follows the extension) and replaces an
  "Uploading…" placeholder with the returned URL; a failed upload removes the
  placeholder and shows the reason as a flash.

Used for pull request descriptions, comments and reviews, ticket
descriptions, releases, team templates and knowledge base docs.

### File editor

Blob new / edit pages use `code_editor_controller.js`: CodeMirror 6 with
`@codemirror/legacy-modes` language modes, imported on demand from esm.sh by
file extension. Its preview posts to `POST /preview/editor`, which highlights
the content with Rouge.

### Rendering

All Markdown is rendered on the server by `Markdown::Renderer`
(`app/lib/markdown/`) through `MarkupHelper#markup` / `#markup_s`: Commonmarker
(GFM tables, task lists, footnotes, heading ids), then steps on the Nokogiri
fragment — `@user` / `#ticket` / `!pr` / `commit:sha` references in comments,
relative repo links resolved to blob / raw / tree pages, syntax highlighting
(Rouge), front matter as a table, media links (`<img src="*.mp4">` becomes a
player), `rel` / `target` on external links — and the allowlist sanitizer
always last. Code views and diffs are highlighted by
`Gitskiff::Highlight` (Rouge) — no client-side highlighter.

## i18n

Every user-facing string is `t(...)` with keys in both `app.en.yml` and
`app.zh-CN.yml` (coding_rules/general.md §G9; the locale files are split per top-level key,
see `config/i18n-tasks.yml`). The locale is a per-user setting
(`ApplicationController#set_locale`); `locale_controller.js` switches it and
reloads. JavaScript gets translated text from the server — through values,
meta tags or rendered markup — never from string literals in JS.

## Assets

### Files

```
app/assets/
├── tailwind/             # application.css (import manifest), repo.css, diff.css,
│   │                     # api_doc.css, modules/ (design system, split by function)
├── images/
│   ├── favicon.ico
│   ├── logo-transparent.png
│   └── icons/            # custom SVG icons, inlined by inline_svg_asset
└── builds/               # tailwind.css output, git-ignored
app/javascript/
├── application.js        # Turbo setup, confirm dialog
├── flash.js
└── controllers/          # Stimulus controllers
vendor/javascript/
└── swagger-ui/           # Swagger UI bundle + CSS, with its LICENSE / NOTICE
```

- Development: `bin/rails tailwindcss:watch` runs from `Procfile.dev` and
  rewrites `app/assets/builds/tailwind.css`; layouts load it with
  `stylesheet_link_tag 'tailwind'`.
- Reference images through Propshaft (`image_tag`, `asset_path`,
  `favicon_link_tag`) so URLs carry the digest; never hard-code `/assets/...`.
- Avatars have no default image: `shared/avatar` falls back to a generated
  initials avatar (`ui_avatar`) when there is no upload or it fails to load.

### JavaScript packages

`config/importmap.rb`:

| Pin | Source | Used by |
|-----|--------|---------|
| `application`, `flash`, `controllers/*` | `app/javascript/` | |
| `@hotwired/turbo-rails`, `@hotwired/stimulus`, `@hotwired/stimulus-loading` | turbo-rails / stimulus-rails gems | |
| `flatpickr` | esm.sh | `shared/date_picker`, `shared/date_range_picker` |
| `sortablejs` | esm.sh | sprint planning drag and drop |
| `codemirror`, `@codemirror/*`, `@lezer/highlight` | esm.sh | Markdown and file editors |
| `chart.js/auto` | esm.sh | team dashboard and insights charts |

Add a package with a `pin` to an esm.sh URL carrying an exact version.
Swagger UI is too large for every page, so it is vendored: the API docs page
passes its `asset_path` URLs to `api_docs_controller.js`, which loads them on
demand.

### Icons

Three helpers in `app/helpers/ui_icons_helper.rb`, by preference:

| Helper | Renders | Use for |
|--------|---------|---------|
| `remix_icon(:key, extra_class:, **attrs)` | `<i class="ri-…">` from the Remix Icon webfont | almost every icon |
| `svg_icon(:key, size:, extra_class:)` | inline `<svg>` from path data in `SVG_ICONS` | single glyphs Remix Icon lacks |
| `inline_svg_asset('icons/name.svg', size:, extra_class:)` | an SVG file from `app/assets/images/icons/`, inlined | custom multi-path artwork |

All three follow the surrounding text color (inline SVGs use `currentColor`,
which an `<img>` could not).

- Views never write `<i class="ri-*">`: every icon has a semantic key in
  `REMIX_ICONS` (`ticket:`, `branch:`, `merge:`, …); reuse a close key before
  adding one. Size and color come from text utilities in `extra_class:`.
- `SVG_ICONS` entries hold `d:` and optional `view_box:`, `transform:`,
  `fill_rule:`.
- SVG files in `icons/` must have a `viewBox` and `fill="currentColor"`, and
  no fixed `width` / `height`, `<title>` or `id`s; `inline_svg_asset` sets
  size, class and `aria-hidden`.

### Production

`docker/Dockerfile.rails` runs `assets:precompile` (which includes
`tailwindcss:build`) with the `:assets` gem group, then drops the gem and the
Tailwind sources from the image. On each start `docker/rails/entrypoint.sh`
copies `public/assets` to the volume nginx serves `/assets` from; older
fingerprinted files are kept, so pages open during a deploy keep working.

### External CDNs

Browsers load from public CDNs:

- `cdn.jsdelivr.net` — the Remix Icon webfont (`remixicon@4.9.1`, in each
  layout) and the flatpickr stylesheet;
- `esm.sh` — every third-party JS pin and the CodeMirror legacy modes.

An offline installation has to vendor them: download the modules into
`vendor/javascript/` and pin them locally, and serve the webfont and
stylesheet through Propshaft.

## Known gaps

- Mermaid: no client renderer is loaded, so ` ```mermaid ` blocks show as
  their source code.
