# Coding rules — general

Rules for every change. [CLAUDE.md](../../CLAUDE.md) points here. Rules are cited as `§G1`…; the
ones for everything a user sees are `§F1`… in [coding_rules/frontend.md](frontend.md).

| Group | Rules |
|---|---|
| Code organization | G1 Rails Conventions · G2 Comments · G3 Regular expressions |
| Data and backend | G4 Migrations · G5 Pagination · G6 Time zones · G7 Alba serializers · G8 Team knowledge base storage |
| Text and documentation | G9 User-facing text · G10 User manual · G11 Feature map |
| Lint and generated files | G12, in [lint.md](lint.md): `bin/lint`, locales, `db/schema.rb` |

---

## Code organization

### G1. Rails Conventions

Convention over configuration: a URL, a constant name or a source file must be enough to find the related files without searching. These rules bind **new code**; code that predates them is migrated in separate, move-only changes.

- **Routes**: `resources` / `resource`. An action that is not CRUD becomes a sub-resource controller (merging a pull request is `pull_requests/merges#create`, not a `merge` action). Glob routes over `ref + path`, the machine API and webhook callbacks are the exceptions.
- **Controllers**: the user's own pages (`config/routes/user.rb`, the public profile and Devise) live in `app/controllers/users/`, team pages in `app/controllers/teams/`, repository pages in `app/controllers/repos/`, with views in the matching directory — no new `team_*` / `repo_*` controller names.
- **Services**: `app/services/<plural resource>/`, class `XxxService` with one public `call`. A feature keeps one module name across `services/`, `jobs/`, `serializers/` and `policies/`.
- **`app/` or `lib/`**: code that depends on the application (models, settings, jobs) goes in `app/`; `lib/` holds code that does not.
- **Tests** mirror the source path: `app/x/y.rb` → `test/x/y_test.rb`, `lib/y.rb` → `test/lib/y_test.rb`; request flows are under `test/integration/`. Every test file is listed in `test/integration_plan.rb`. Suites built on stub classes instead of the application (the CI/CD ones using `test/test_helpers/`) go in the plan's `standalone` stage, which runs without Rails.
- **Associations**: a `belongs_to` is required by default; declare `optional: true` when the foreign key may be nil or `0` ("none": a personal repository's `team_id`, an unbound ticket's `repo_id`), and on log records that outlive what they point at. Presence is checked when the key is nil or changes. A `has_many` / `has_one` with a custom foreign key, class or scope names its `inverse_of`, or a child built under an unsaved parent fails that check.
- **Framework defaults**: `config.load_defaults 8.1` is on; do not set a default back. CSRF tokens are bound to a form's action and method, so a form that is submitted elsewhere (`formaction`, or an `action` rewritten in JavaScript) passes `authenticity_token: form_authenticity_token`. Tests run without forgery protection, so such a form needs a case that switches it on.
- **No new configuration for loading**: no custom inflection, autoload path, `$LOAD_PATH` entry or core-class patch. File names follow Zeitwerk's defaults.

### G2. Comments — English only

All code comments (`#`, `//`, `<%#`) must be written in English. Chinese is never allowed in source file comments. This applies to the ENTIRE repository — `app/`, `lib/`, `config/`, `db/`, `golang/` (all Go projects), `docker/`, scripts, Makefiles, and config templates. Documentation files (`*.md`) written for developers must also use English. When writing or editing any comment, always use English regardless of the surrounding context (even when nearby comments or docs are in Chinese).

### G3. Regular expressions — non-trivial patterns live in `lib/gitskiff/regex.rb`

- Never hardcode a non-trivial format pattern — user input, names, paths, URLs, hosts, idents, ids / digests, keys, Markdown syntax, commit-message commands, anything with lookarounds, nested groups or long alternations — in a model, service, controller, helper, job, view or `lib/` class. Define it once in `Gitskiff::Regex` (`lib/gitskiff/regex.rb`; path and route patterns in `lib/gitskiff/path_regex.rb`, included into it) and use `Gitskiff::Regex::NAME` at the call site — no local alias constant (`PATTERN = Gitskiff::Regex::…`). Reuse an existing constant before adding one (`ONLY_DIGITS`, `GIT_OID`, `SHA256_HEX`, `UUID`, `HOSTNAME`, `LOCAL_PATH` …).
- **Constants only** — no `def foo_regex` accessor methods. Name the constant after what it matches, without a `_REGEX` suffix (`EMAIL`, `REPO_PATH`, `TICKET_IDENT`), with a one-line comment saying what it matches; keep a reusable fragment as a source string (`TICKET_IDENT_KEY`, `PATH_SEGMENT`, `CICD_NAME_SOURCE`) and compose the larger patterns from it. No `.freeze` (regex literals are frozen).
- A pattern completed at run time (team state titles in `Gitskiff::TicketExtractor`, search phrases) composes its fixed pieces from `Gitskiff::Regex` sources; only the runtime part is built at the call site. The file must load without the application (`test/lib/gitskiff/regex_test.rb` runs standalone), so a pattern built from `Settings` or a model's constants stays with that class (`PersonalAccessToken` scopes). A pattern shared with JavaScript keeps one source, checked by `test/lib/gitskiff/regex_test.rb`.
- **May stay inline**: trivial one-offs (`/\.git\z/`, `/[\s,]+/`, `/^Bearer /`, a single-character class); patterns matching our own internal names or third-party message text (operate-log action keys, Rouge token types, Gitaly / git error strings); route constraints in `config/routes/`; boot-time config (`config/settings.rb`, `config/environments/`, initializers); and the GitLab-derived Git layer listed in [docs/attribution.md](../attribution.md) (`lib/git_object/`, `lib/gitaly/client/`, `app/git/`, `lib/extracts_path.rb`, `lib/gitskiff/url_blocker.rb`, `submodule_links.rb`, `gpg_key.rb` …), kept close to upstream.

## Data and backend

### G4. Migrations — never auto-run

Only generate migration files. The user runs `rails db:migrate` manually. Never run it automatically. (Outside the test environment `db:migrate` ends in `seeder:install`, which seeds a still-empty database with the demo content — `lib/tasks/seeder/install.rake`.)

### G5. Pagination — all sizes come from `PageSizes`, never ad-hoc

Every pagination size in the app is owned by the `PageSizes` module (`app/lib/page_sizes.rb`) — the single source of truth:

| Constant | Value | Use for |
|----------|-------|---------|
| `PAGE_SIZE_XS` | 3 | teaser lists (previews, "recent N" blocks) |
| `PAGE_SIZE_SM` | 5 | compact lists (releases, milestones) |
| `PAGE_SIZE_MD` | 10 | medium-density lists (events, dashboard feeds) |
| `PAGE_SIZE_ML` | 15 | roomy row lists (team members) |
| `PAGE_SIZE_LG` | 20 | standard tables (tags, branches) |
| `PAGE_SIZE_XL` | 50 | large datasets (commits, contributors, search results) |
| `PAGE_SIZE_MAX` | 100 | hard per-page ceiling (API / bulk endpoints) |

The one size an administrator sets is how many files the diff pages load at a time:
the `git_diff_limit.files_per_page` system setting (default `PAGE_SIZE_SM`).

Rules:
- **Never** define per-controller/per-service page-size constants (e.g. `PER_PAGE = 10`, `HTML_PER_PAGE = 25`), hardcode `.per(20)` / `.first(15)` for pagination, or hand-roll `params[:page].presence || 1` / `(params[:page] || 1).to_i`.
- `PageSizes` is already included at the base layers — `ApplicationController` and `Service::Base` (`app/services/service/base.rb`) — so every controller and service uses `PAGE_SIZE_*` directly (no prefix, no extra `include`). Do NOT re-include it in subclasses.
- **Controllers**: read params via the `page_param` / `per_page_param(default:, max:)` helpers, e.g. `per_page_param(default: PAGE_SIZE_MD)`. A page number outside `ApplicationController` (the API controllers) comes from `PageSizes.page_number(raw)`, the one definition behind `page_param` and `Pageable#page` — never a hand-rolled `[params[:page].to_i, 1].max`.
- **List services**: `include Pageable` (`app/services/pageable.rb`) and paginate with `.page(page).per(per_page)`; it reads `:page` / `:per_page` from the service params. To use a non-default density, have the controller pass `per_page: per_page_param(default: PAGE_SIZE_MD)` into the service params rather than hardcoding a number in the service.
- **Untrusted per-page values must be clamped**: never feed `params[:per_page]` (or any user-supplied size) directly into `.per(...)` — a huge value becomes a DoS vector. Use `clamp_per_page(raw, default: PAGE_SIZE_*)` (instance method wherever PageSizes is included; `PageSizes.clamp_per_page` for plain classes). It clamps into `[1, PAGE_SIZE_MAX]` and falls back to `default` for absent/invalid input. `Pageable#per_page` and `per_page_param` already do this.
- **No magic numbers in pagination expressions** — the `default:` of `clamp_per_page` / `per_page_param` must be a `PAGE_SIZE_*` constant, never a bare number (`default: 15` ✗, `default: PAGE_SIZE_MD` ✓). Arithmetic like the fetch-one-extra-row has-more probe must keep the constant and the offset visibly separate: `.per(per_page + 1)` with `rows.count > per_page` — never pre-bake the offset into the size (`per = clamp_per_page(...) + 1` ✗).
- To adjust a density app-wide, change it once in `PageSizes` — nothing else.

### G6. Time zones — the server is UTC, pages show the viewer's zone

- Everything server-side is UTC: `config.time_zone = 'UTC'`, `ENV['TZ'] = 'UTC'` (`config/boot.rb`), the PostgreSQL session zone (`config/database.yml`), Gitaly commit dates and API / webhook times (ISO 8601 `Z`).
- Use `Time.current` / `Date.current` / `Time.zone.*`, never `Time.now` / `Date.today` / `Time.at` / `Time.parse` (rubocop `Rails/TimeZone` strict, `Rails/Date`).
- Render instants with `local_time_tag(time, format:)` — the `local-time` Stimulus controller converts them to the browser's zone; never `l(time)` / `strftime` a Time in a view. "N minutes ago" is `format: :relative`.
- Day-boundary logic (today / this week / per-day or per-week grouping) uses `viewer_time_zone` (browser zone from the `tz` cookie, UTC fallback), not `Time.zone`.
- Calendar dates — ticket date / datetime fields (date-only pickers) and sprint start / end — are never converted between zones: ticket fields store the day at its UTC midnight (compare with `LocalDay.day_range`), read them with `.to_date`.
- No browser (mail, notifications, exports): show UTC and label it.
- When background jobs run is the one local-time setting: `GITSKIFF_CRON_TIME_ZONE` (`Gitskiff::CronTimeZone`) is appended to the `config/sidekiq_cron.yml` expressions, defaults the backup window's zone, and is the zone of gitaly's daily maintenance hour (`GITALY_MAINTENANCE_START_HOUR`, midnight when unset; `[daily_maintenance] time_zone`). Nothing else reads it — `config.time_zone` and `ENV['TZ']` stay UTC.

### G7. Alba serializers

- `include Alba::Resource`
- `attributes :x` for simple delegation, `attribute(:x) { |o| o.x }` for computed values
- No `.to_a` on AR relations — Alba 3 handles collections automatically

### G8. Team knowledge base storage

Read [docs/design/knowledge_base_storage.md](../design/knowledge_base_storage.md) before
changing team KB documents. Markdown lives in PostgreSQL `kb_documents`;
`kb_entries.entry_type = 'Document'` resolves to `KbDocument`. Entries
own navigation, ACLs and recycling. Do not initialize hidden Git
repositories for team documents — Gitskiff has no repository wikis. The
KB layer is named `kb` throughout — the `kb` permission resource and its
`*_kb!` policy methods, the `:kb` Markdown pipeline, the `kb_fill` icon —
and no `wiki` name is introduced for it again (the shared Markdown
editor's toolbar texts are `markdown_editor.*`, named after the editor).

## Text and documentation

### G9. User-facing text — i18n required

No hardcoded user-facing strings. Always use `t('key')` / `I18n.t('key')`. Add keys to **both** `config/locales/app.en.yml` and `config/locales/app.zh-CN.yml` (the locale files are split per top-level key — `templates.*`, `kb_notifications.*`, `manuals.*` beside `app.*`; `config/i18n-tasks.yml` lists every file for reading and routes each key family to its file on write, so put a key in the file its family lives in, never in a new file).

**JavaScript has no i18n mechanism of its own.** A Stimulus controller never holds a user-facing literal: the mount point passes the text in as a value — `<div data-controller="x" data-x-failed-message-value="<%= t('common.errors.save_failed') %>">` with `failedMessage: String` on the controller — so the string stays in the locale files like every other one. The fallback texts of a failed request live under `common.errors.*` (reuse a key there before adding one); a controller with many texts takes one hash value (`user_profile_controller` reads `user_profile_i18n_data` from `user_helper`, `kb_tree_controller` its `data-kb-i18n-*` attributes). The confirm dialog's Cancel / OK come from the `<meta name="confirm-labels">` tag that every layout renders (application, repo, admin, profile_settings — a new layout renders it too). A notice raised in the browser is shown with `showFlash(type, message)` from `app/javascript/flash.js` into the shared flash container — never `alert()` (docs/coding_rules/frontend.md §F5).

After any change to locale files under `config/locales/`, always run:

```bash
bin/lint --fix i18n
```

It normalizes the files and reports keys missing in either locale or no longer referenced ([lint.md](lint.md)).

**Dynamic keys are registered in `ignore_unused`.** A key built at run time — interpolated (`t("ticket_states.#{key}")`), stored as data (`name_i18n_key`, `tickets.form.updated_*` maps), passed in as a prefix (`shared/_scope_matrix` `key_prefix:`) or read by a gem (Devise, Doorkeeper, ActiveRecord) — is invisible to i18n-tasks. In the same change that introduces it, add its family to `ignore_unused` in `config/i18n-tasks.yml` with a one-line comment naming the call site (narrowest pattern that covers it, e.g. `'tickets.form.updated_*'`, not `'tickets.*'`); remove the entry when the dynamic call goes. This keeps `i18n-tasks unused` at zero, so whatever it reports is genuinely dead and can be removed with `bundle exec i18n-tasks rm <keys>` without re-auditing dynamic call sites.

**Ticket terminology — one word per language, no synonyms.** A team's ticket is **ticket / Tickets** in English and **工作项** in Chinese, in every string (labels, hints, counts, flashes, mails, notifications, API and MCP descriptions). Never introduce another word for it — no "work item", "issue", "task", "item" in English; no 工单, 事项, 任务, 议题, 问题 in Chinese — not even as a stylistic variant, since every synonym drifts further with each translation round. "Issue" / 议题 exists only for personal-repository issues and as the name of the Issue ticket type. Before adding or editing ticket strings, grep both locales (e.g. `grep -in "work item" config/locales/*.en.yml`) and keep the two languages pairwise: ticket ↔ 工作项.

### G10. User manual — reference pages for users live in one place

Explanations users read to understand the product — which role allows what, how a setting behaves, how to connect a tool — go into the user manual (`/manual/:doc`, the Manual tile of the personal namespace rail), never into a settings page that only some users can open.

- **Anatomy of a page**: pages are registered in `Manual` (`app/lib/manual.rb`, groups → pages, the flyout menu is the table of contents) and rendered from the partial `app/views/manual/_<key>.html.erb`. Texts live under `manuals.<key>.*` in `config/locales/manuals.{en,zh-CN}.yml` — one file per locale for the whole manual, routed there by `config/i18n-tasks.yml`; never put manual text into `app.*.yml`.
- **A page that restates a developer document** in `docs/` (named in that document's header note) changes together with it: a rule change updates both.
- **Article pages** are data only — `title`, `intro`, `sections` of blocks (`p`, `ul`, `table`, `code`, `note`; `Manual::ARTICLE_BLOCKS`), rendered by `manual/_article`; both locales keep the same shape (`test/integration/manual_test.rb`).
- **Every link to the manual opens in a new tab**: use `manual_link_to(doc)` (`ManualHelper`: manual icon, the page title, `target="_blank"`) wherever a settings page or form explains itself; a button-styled link keeps `target: '_blank', rel: 'noopener'`.
- **A page that depends on where the user came from** (a repository's kind, the viewer's role) takes it as query parameters, and the place it is linked from passes them (`Repos::SettingsController#roles` → `manual/repo_roles?repo=&role=`).

### G11. Feature map — `docs/testing/features.md` stays in step

[docs/testing/features.md](../testing/features.md) maps every user-facing feature to its entry points (Web routes, API v2 `operationId`s) and the test files that cover it, with a status mark and a TODO list of coverage and feature gaps. `bin/rails features:check` keeps it honest: every `test/**/*_test.rb` named there must exist, every file of `test/integration_plan.rb` must be named there, and every API v2 `operationId` must appear there in backticks. Update the file in the same change that adds or renames a feature, an API operation or a test file, and run the check before committing; a new test file goes into the plan (`test/integration_plan.rb`) and into the map together.
