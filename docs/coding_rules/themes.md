# Color themes

§F9 of the frontend rules; the others are in [frontend.md](frontend.md).

### F9. Color themes — chrome and button colors come from tokens only

Themes: `gray_white` (default, Gray White, the `:root` token values — guests and the sign-in / sign-up pages included), `airy` (light blue-tinted chrome), `sage` (mist green), `paper` (warm white and black), `navy` (dark icon rail), `forest` (dark green icon rail), `charcoal` (near-black icon rail with acid green). Every value lives in `app/assets/tailwind/modules/`: the `:root` block in `tokens.css` is Gray White, the `html[data-theme="…"]` blocks in `themes.css` override it. Where each part takes its color is set by the ramp and the state tables below.

- **What a theme may change**: only the color ramp (`--theme-*`, below), the chrome tokens (`--app-*`: icon rail, flyout menu, content canvas and the header's `--app-header-*` family; most of them read the ramp in `tokens.css`, so a theme sets its ramp and only the inks that differ), the button tokens (`--btn-*`, §F3, which `--control-accent` — switches, checkboxes, radios — follows), the input tokens (`--input-*`: the filled form-control family — focus ring and disabled surface, the fill and its hover step come from the ramp; the error edge and input text colors stay semantic), the tooltip tokens (`--tooltip-tip-*`: the short hint's dark pill; `--tooltip-card-*`: the light card of long text, tinted by the theme through `tokens.css`) and the folder tokens (`--repo-folder-*` / `--kb-folder-*`). Folder icons and names in repo trees / listings and knowledge-base trees use `.repo-folder-icon` / `.repo-folder-name` (tree) / `.repo-folder-row-name` (listing) and `.kb-folder-icon` / `.kb-folder-name` — never a color utility or hex; repo folders stay the blue family and KB folders the amber family in every theme. Repository source views use the scoped `--code-*` and `--syn-*` palette in `.code-theme`. Markdown surfaces and embedded code follow §F13. Form input surfaces retint through the `--input-*` family in `modules/forms.css`. The primary link color `--color-primary` and the semantic colors (`--color-success` / `-danger` / `-warning`) stay the same in every theme.
- **The header stays light in every theme**: the global header bar (`#gs-header`) is `theme-300` with its hover and filled controls on 400; the repository tab row under it is `theme-200` with hover on 300 and the open tab on 400. `navy`, `forest` and `charcoal` darken the icon rail and its flyout menu alone. `tokens.css` states this once for every theme; a theme overrides only `--app-header-selected-fg`, a dark ink of its hue, because the primary blue does not reach 4.5:1 on 400. Nothing scoped to `#gs-header` recolors the brand wordmark. A light accent (forest's green) takes a dark `--btn-accent-fg`; everything that sits on the accent — the primary button, the checked switch's knob, a filled trigger's caret — reads that token instead of a literal white, and danger keeps its own `--btn-danger-fg`.
- **Chrome markup carries no colors**: never put color utilities (`text-gray-*`, `bg-*`, `hover:bg-*`, `border-*`) on the header bar, the rail (`#gs-namespace-sidebar`), the flyout menu or the content canvas. Header bar elements use the token utilities (`text-(--app-header-fg)` / `-fg-muted` / `-fg-faint`) and `.gs-header-control` (+ `.gs-header-control-filled`) for its buttons; the repository tabs (`.repo-nav-tab`, `repo.css`) and the status chips (`.gs-header-chip`) read the same tokens in their idle and hover pills, the open tab a frosted-glass tile in the `--app-header-selected-*` pair (with a lit top edge and hairline frame; the frame is inset because the nav clips at its edges and the row's first tab sits flush with the left one) — never an underline on the header. Dropdown menus opened from the header stay light and use the normal classes, except the create (+) menu, which opens on the rail's ground (`dropdown-on-rail`, §F1): it reads the `--app-flyout-menu-*` tokens and carries no color utility either. Rail icons inherit `currentColor` — no color on `remix_icon` / `svg_icon` there.
- **Light-on-dark is scoped**: a token that only works on a dark surface (the inverted tooltip pill inside `.code-theme`, the dark glass of the rail's tiles, the flyout menu and the create menu) is overridden inside that surface, never globally — auth and landing pages reuse the same classes on light ground. The dark tone's rail inks and glass are written once in `themes.css` ("Dark tone"), for all dark themes together.
- **Storage — same as the locale**: `Users::ThemeService` (Redis key `user-theme:<user_id>`, 7-day TTL, unknown / missing → `gray_white`), `ThemesController#update` at `PATCH /theme`, `ApplicationController#current_theme` (helper; guests get `gray_white`). Every HTML layout renders it server-side as `<html lang="…" data-theme="<%= current_theme %>">`, so pages load in the right colors without a flash — a new layout must do the same.
- **Front-end selection**: the avatar menu's Theme submenu in `layouts/_header.html.erb` (same hover structure as the Language submenu) lists `Users::ThemeService::AVAILABLE_THEMES`; the current one carries `.selected`. `theme_controller.js` PATCHes the choice and, on success, sets `document.documentElement.dataset.theme` and moves `.selected` — no reload (unlike the locale, a theme only swaps CSS variables). Never read or switch the theme anywhere else (no localStorage, cookies or per-page toggles).
- **Contrast**: text ≥ 4.5:1, icons and control borders ≥ 3:1. `test/lib/theme_tokens_test.rb` checks every theme's tone, ramp steps and main text pairs; check by eye what it does not cover.
- **Adding a theme**: a token block in `modules/themes.css` (`--theme-tone`, the ramp its tone requires, button, input and folder tokens, and the few inks that differ), an `AVAILABLE_THEMES` entry, `layouts.header.themes.<id>` in both locales, and the theme test. A dark theme also joins the two "Dark tone" selector lists and gets the rail, flyout menu and create menu from them.

**Tab hover.** Every tab darkens its ground (`--tab-hover-bg`) on hover and draws no underline; an underline marks the open tab only. Use `.code-page-tab`, `.repo-ref-link`, `.repo-nav-tab` or `.tab-active` / `.tab-inactive` (`modules/navigation.css` "Tab hover") and never add `hover:*` utilities to a tab.

## Color ramp and naming

The system for every color in the app. Write a ground as its ramp step (`bg-theme-300`), not as a part's name ("header color", "list surface", "tint").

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
- Surfaces get lighter from the outside in, one step per layer: side chrome and global header, the bars under it, the content. Lists and cards on the content keep its ground; their frame and title band set them off.

| Layer | light | dark |
|---|---|---|
| icon rail (sidebar) | 300 | 600 |
| flyout menu, create (+) menu | 200 | 600 |
| global header bar (`--app-global-header-bg`) | 300 | 300 |
| repository tabs, ref bar, component title bars (`--app-header-bg`) | 200 | 200 |
| content, sub-page tab bar | 100 | 100 |
| lists and cards on the content | 100 | 100 |
| dropdown panels, dialogs | white | white |

### Content and header states

| Ground | hover (+1) | selected / emphasis (+2) |
|---|---|---|
| `theme-100` | 200 | 300 |
| white surface (dropdown panels, dialogs) | 200 | 300 |
| `theme-200` (bars under the header) | 300 | 400 |
| `theme-300` (global header) | 400 | — |

### Side chrome states (rail, flyout menu, create menu)

Glass tells the states apart, in both tones — no deeper ramp step, no solid accent fill, no tint mixed into the ground.

| State | light | dark |
|---|---|---|
| rail tile at rest | white 55% | white 8% |
| menu row at rest | transparent | transparent |
| hover | white 80% with a lit top edge | white 16% with a lit top edge, white ink |
| selected rail tile | white tile, 1px accent frame, `theme-500` ink | white 24%, 1px frame and ink in `theme-600-accent` |
| selected menu row | white tile, hairline frame, accent color bar, `theme-500` ink | white 24%, hairline frame, color bar and ink in `theme-600-accent` |
| idle ink | dark | white 72% |

Selected differs from hover by its frame or color bar and its ink, not by lightness alone. A dark ground never takes `theme-500` for selected: navy's 500 and 600 are the same color.

### Where each step goes

- Lists and cards: `bg-theme-100`, the content's own ground — neither a white block nor a deeper fill.
- Table headers and list title bands: 200. The latest commit row of a file list: 300, so it reads as the theme's own.
- Inputs: 200, hover 300.
- Frames and bar borders: 400 (`border-theme-400`); row separators inside a list: 300 (`list-divider` / `list-dividers`, `border-theme-300`); white 14% on dark side chrome. No `gray-50` … `gray-300` grounds or borders; floating surfaces stay `bg-white`.
- Text and icons on 500: `theme-500-fg`.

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

Yellow is amber (no `yellow-*`) and red is `--color-danger`, form errors included. A danger button hovers with `--color-danger-hover`. Write the tokens (`text-warning`, `bg-warning-bg`, `border-warning-border`), never the Tailwind shades of the table: they are what the tokens hold.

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

Variables: `--glass-bg`, `--glass-edge`, `--glass-border`, `--glass-blur`. `btn-secondary` keeps its name.

**Floating surfaces** — `--tooltip-tip-*` (short hint), `--tooltip-card-*` (long text), dialog scrim `backdrop:bg-black/40`.

**Categories** — ticket phases `--phase-*`, labels `--label-color`, folder icons `--repo-folder-*` / `--kb-folder-*`, the contribution heatmap, the brand `--color-accent`.
