# Color themes

§F9 of the frontend rules; the others are in [frontend.md](frontend.md).

### F9. Color themes — chrome and button colors come from tokens only

Themes: `gray_white` (default, Gray White, the `:root` token values — guests and the sign-in / sign-up pages included), `airy` (light blue-tinted chrome), `sage` (mist green), `paper` (warm white and black), `navy` (dark icon rail), `forest` (dark green icon rail), `charcoal` (near-black icon rail with acid green) — the header bar stays light in all of them: white in `gray_white`, the theme's own light tint in the others. Every value lives in `app/assets/tailwind/modules/`: the `:root` block in `tokens.css` is Gray White, the `html[data-theme="…"]` blocks in `themes.css` override it.

- **What a theme may change**: only the color ramp (`--theme-*`, below), the chrome tokens (`--app-*`: icon rail, flyout menu, content canvas and the header's `--app-header-*` family — its light tint and the open tab's selected pair, see the next bullet), the button tokens (`--btn-*`, §F3, which `--control-accent` — switches, checkboxes, radios — follows), the input tokens (`--input-*`: the filled form-control family — idle fill, hover step, focus background and ring, disabled surface; the error edge and input text colors stay semantic), the tooltip tokens (`--tooltip-tip-*`: the short hint's dark pill; `--tooltip-card-*`: the light card of long text, tinted by the theme through `tokens.css`) and the folder tokens (`--repo-folder-*` / `--kb-folder-*`). Folder icons and names in repo trees / listings and knowledge-base trees use `.repo-folder-icon` / `.repo-folder-name` (tree) / `.repo-folder-row-name` (listing) and `.kb-folder-icon` / `.kb-folder-name` — never a color utility or hex; repo folders stay the blue family and KB folders the amber family in every theme. Repository source views use the scoped `--code-*` and `--syn-*` palette in `.code-theme`. Markdown surfaces and embedded code follow §F13. Form input surfaces retint through the `--input-*` family in `modules/forms.css`. The primary link color `--color-primary` and the semantic colors (`--color-success` / `-danger` / `-warning`) stay the same in every theme.
- **The header stays light in every theme — the theme's lightest tint, never its dark rail color**: the header bar (`#gs-header`) is a light bar in all seven themes: white in `gray_white` (the `:root` values in `tokens.css`), and in every other theme the lightest step of its hue. The theme block sets `--app-header-bg`, `-border`, `-hover-bg`, `-control-bg` and `-control-hover-bg` as one ramp, a step apart so hover and the filled controls still read on the bar — never the rail's own tone, which is too deep to leave a visible hover step (sage's leaves 1.03:1) — and darkens `--app-header-fg-muted` (to gray-600) and `--app-header-link-hover` (to `--color-primary-hover`) by one step, because gray-500 and `--color-primary` fall below 4.5:1 on a tint. The inks stay dark, so the bar is still the place for plain text. `navy`, `forest` and `charcoal` darken the icon rail and its flyout menu alone — a dark rail never takes the header with it. Nothing scoped to `#gs-header` recolors the brand wordmark. The open repository tab is the one selected state on the bar and follows the theme through the header's own selected pair, `--app-header-selected-bg` / `-fg`: `:root` points them at the flyout menu's `--app-flyout-menu-selected-*` (Gray White and the light themes take that wash and ink as they are), and `navy`, `forest` and `charcoal` — whose flyout is dark with a light ink — set a dark ink of their hue for the light bar (navy its wash too, since the flyout's is white). Do not give a theme a dark header bar — forest and charcoal had one and it was removed on purpose. A light accent (forest's green) takes a dark `--btn-accent-fg`; everything that sits on the accent — the primary button, the checked switch's knob, a filled trigger's caret — reads that token instead of a literal white, and danger keeps its own `--btn-danger-fg`.
- **Chrome markup carries no colors**: never put color utilities (`text-gray-*`, `bg-*`, `hover:bg-*`, `border-*`) on the header bar, the rail (`#gs-namespace-sidebar`), the flyout menu or the content canvas. Header bar elements use the token utilities (`text-(--app-header-fg)` / `-fg-muted` / `-fg-faint`) and `.gs-header-control` (+ `.gs-header-control-filled`) for its buttons; the repository tabs (`.repo-nav-tab`, `repo.css`) and the status chips (`.gs-header-chip`) read the same tokens in their idle and hover pills, the open tab a frosted-glass tile in the `--app-header-selected-*` pair (the flyout menu's selected wash with a lit top edge and hairline frame; the frame is inset because the nav clips at its edges and the row's first tab sits flush with the left one) — never an underline on the header. Dropdown menus opened from the header stay light and use the normal classes, except the create (+) menu, which opens on the rail's ground (`dropdown-on-rail`, §F1): it reads the `--app-flyout-menu-*` tokens and carries no color utility either. Rail icons inherit `currentColor` — no color on `remix_icon` / `svg_icon` there.
- **Light-on-dark is scoped**: a token that only works on a dark surface (e.g. the inverted white tooltip pill inside `.code-theme`, the dark glass of the rail's tiles and of the flyout menu's and the create menu's selected rows on navy, forest and charcoal) is overridden inside that surface (`html[data-theme="…"] .code-theme { … }`), never globally — auth and landing pages reuse the same classes on light ground.
- **Storage — same as the locale**: `Users::ThemeService` (Redis key `user-theme:<user_id>`, 7-day TTL, unknown / missing → `gray_white`), `ThemesController#update` at `PATCH /theme`, `ApplicationController#current_theme` (helper; guests get `gray_white`). Every HTML layout renders it server-side as `<html lang="…" data-theme="<%= current_theme %>">`, so pages load in the right colors without a flash — a new layout must do the same.
- **Front-end selection**: the avatar menu's Theme submenu in `layouts/_header.html.erb` (same hover structure as the Language submenu) lists `Users::ThemeService::AVAILABLE_THEMES`; the current one carries `.selected`. `theme_controller.js` PATCHes the choice and, on success, sets `document.documentElement.dataset.theme` and moves `.selected` — no reload (unlike the locale, a theme only swaps CSS variables). Never read or switch the theme anywhere else (no localStorage, cookies or per-page toggles).
- **Contrast**: every token pair of every theme is checked — text ≥ 4.5:1, icons and control borders ≥ 3:1 — before it ships.
- **Adding a theme**: a token block in `modules/themes.css` (`--theme-tone` and the ramp its tone requires + chrome + flyout menu + button + input tokens; a dark rail also sets the header's selected pair for the open repository tab — at least `--app-header-selected-fg`, a dark ink of its hue, and `-bg` too when its flyout's wash would vanish on the light bar), an `AVAILABLE_THEMES` entry, `layouts.header.themes.<id>` in both locales, and the contrast check. A theme with a dark rail retints the rail's glass tiles — the dark-glass rule's selector list takes `#gs-namespace-sidebar .glass-card`, `#gs-flyout-menu` and `.dropdown-on-rail` (the create menu's selected tile) — and sets the flyout menu's own ground and inks (`--app-flyout-menu-*`: the rail's tone, light inks, the selected tile's ink like the selected rail tile; the create menu follows by reading the same tokens). Its header block follows the rule above: the lightest tint of its hue, never the dark rail color.

**Tab hover.** Every tab darkens its ground (`--tab-hover-bg`) on hover and draws no underline; an underline marks the open tab only. Use `.code-page-tab`, `.repo-ref-link`, `.repo-nav-tab` or `.tab-active` / `.tab-inactive` (`modules/navigation.css` "Tab hover") and never add `hover:*` utilities to a tab.

## Color ramp and naming

The target system for every color in the app. New work uses it; code that predates it is migrated in phases, and each rule below that depends on a phase says so. Until then the bullets of §F9 above describe what the pages do today.

### First principles

Every color decision is judged by these, in order:

1. **The difference is visible**: ground, hover, selected and emphasis can be told apart at a glance.
2. **It belongs**: it sits well with the theme's hue and the surfaces around it.
3. **It looks good.**

The steps, offsets and values below are defaults to start from. Where a default misses these three, change the step or the technique (glass, a border, a color bar) — for all light or all dark themes, never as an exception for one theme. Text contrast is the floor and is not traded for looks.

### Light and dark themes

Every theme declares `--theme-tone`. A new theme follows the rules of its tone.

| Tone | Themes | Ramp |
|---|---|---|
| `light` | gray_white, airy, sage, paper | `theme-100` … `theme-500` |
| `dark` | navy, forest, charcoal | `theme-100` … `theme-500`, plus `theme-600` |

A higher number is deeper. Use the Tailwind colors (`bg-theme-200`, `hover:bg-theme-300`, `border-theme-400`) or the variables (`var(--theme-200)`). `theme-500-fg` is the ink on 500; a dark theme also has `theme-600-accent`, the selected ink on 600. The values live in `modules/tokens.css` and `modules/themes.css` only.

- `theme-100` is the blank ground of a page's content; `theme-500` is the primary button's color.
- Surfaces get lighter from the outside in: side chrome, header, content.

| Part | light | dark |
|---|---|---|
| icon rail (sidebar) | 300 | 600 |
| flyout menu, create (+) menu | 200 | 600 |
| header bar | 200 | 200 |
| content | 100 | 100 |

The pages move to this table in phase 3: Gray White's header is still white and the rails still mix a tint into their ground.

### Content and header states

| Ground | hover (+1) | selected / emphasis (+2) |
|---|---|---|
| `theme-100` | 200 | 300 |
| white surface (cards, dropdown panels) | 200 | 300 |
| `theme-200` (header, list ground) | 300 | 400 |

Cards and dropdown panels on the content stay white.

### Side chrome states (rail, flyout menu, create menu)

Glass tells the states apart, in both tones — no deeper ramp step, no solid accent fill, no tint mixed into the ground.

| State | light | dark |
|---|---|---|
| rail tile at rest | white 55% | white 8% |
| menu row at rest | transparent | transparent |
| hover | white 80% with a lit top edge | white 16% with a lit top edge, white ink |
| selected | white tile, hairline frame, accent color bar, `theme-500` ink | white 24%, hairline frame, color bar and ink in `theme-600-accent` |
| idle ink | dark | white 72% |

Selected differs from hover by its color bar and ink, not by lightness alone. A dark ground never takes `theme-500` for selected: navy's 500 and 600 are the same color.

### Where each step goes

- Table headers and the latest commit row: 300 (today `list-header`).
- List ground: 200 (today `list-surface`).
- Inputs: 200, hover 300.
- Borders and dividers: 400; white 14% on dark side chrome.
- Text and icons on 500: `theme-500-fg`.

`list-header` and `list-surface` are replaced in phase 2; do not add new uses.

### Contrast

Text is at least 4.5:1. On 300 and 400, secondary text is no lighter than `gray-600`. On 400 links take a dark ink: the primary blue does not reach 4.5:1. Check idle, hover and selected ink on `theme-600` separately. A passing ratio does not show that a difference is visible or that it belongs: look at the page.

### Colors outside the ramp

These carry a fixed meaning and do not follow the steps.

**Status colors**, the same in every theme — a main color (text, icons, solid buttons, bars), a ground and a border:

| Status | Main | Ground | Border |
|---|---|---|---|
| info | `--color-info` `#0969da` | blue-50 | blue-200 |
| success | `--color-success` `#1a7f37` | green-50 | green-200 |
| warning | `--color-warning` `#9a6700` | amber-50 | amber-200 |
| danger | `--color-danger` `#cf222e` | red-50 | red-200 |

Yellow is amber (no `yellow-*`) and red is `--color-danger`, form errors included. A danger button hovers with `--color-danger-hover`. Phase 4 adds `--color-<status>-bg` / `-border` (`bg-warning-bg`, `border-warning-border`); until then write the Tailwind shades of the table.

**Code** — samples and fences `--editor-code-*`, syntax `--syn-*` (the dark palette only in the dark themes' editor and Mermaid), the code view `--code-*`, diffs `--diff-*`.

**Glass** — names are `glass-<function>`, the recipe is written once and a dark ground changes only variables:

| Name | Function |
|---|---|
| `glass-card` | static card |
| `glass-card-hover` | clickable card or row that lifts on hover |
| `glass-panel` | side panel |
| `glass-tile` | rail tile and selected menu row |
| `glass-input` | search box, dropdown trigger |
| `glass-btn` (`-selected`, `-danger`, `-accent`) | button or filter chip |

Variables: `--glass-bg`, `--glass-edge`, `--glass-border`, `--glass-blur`. Only `glass-card` exists under its name today; until the phase 2 rename use `.sprint-card`, `.btn-glass*`, `--glass-top-edge` and `--glass-frame`. `btn-secondary` keeps its name.

**Floating surfaces** — `--tooltip-tip-*` (short hint), `--tooltip-card-*` (long text), dialog scrim `backdrop:bg-black/40`.

**Categories** — ticket phases `--phase-*`, labels `--label-color`, folder icons `--repo-folder-*` / `--kb-folder-*`, the contribution heatmap, the brand `--color-accent`.

### Phases

1. Define `--theme-tone`, the ramp and the Tailwind colors (done).
2. Replace `list-surface` / `list-header` with ramp colors and rename the glass classes.
3. Move the rail, header, dropdowns, tabs and list rows to the state tables.
4. Status color tokens; drop `yellow-*` and hard-coded grounds.
5. Replace hard-coded gray / white, delete the old tokens, test that every theme defines its ramp and passes contrast.
