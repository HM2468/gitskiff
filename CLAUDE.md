# Gitskiff

Git hosting platform, independently developed by its author, providing repository management, Ticket tracking, Pull Requests, team management, and CI/CD. Gitaly and a few Git-layer modules (`lib/git_object/`, `lib/gitaly/client/`, `app/git/`) are derived from GitLab CE — see README "Origins and Attribution".

Ruby 4.0.10, Rails 8.1, Go 1.26 (`golang/`), PostgreSQL 18, Redis + Sidekiq, Hotwire + Tailwind with importmap (no Node). Main branch: `main`.

**This file is an index.** Read the documents for what you are about to change before changing it, in full; their rules bind as if written here. (`AGENTS.md` is a link to this file.)

In Claude Code this is enforced: `.claude/rules/*.md` loads the hard rules of an area when one of its files is opened, and `.claude/hooks/require_docs.rb` refuses an edit until the documents on the rule's "Read before editing" line have been read. A new area or document is added there as well as to the table below. Files changed by shell commands pass neither, so edit with the file tools.

## Never

- Run migrations: generate the file, the user runs it. Never hand-edit `db/schema.rb`.
- Start `bin/dev` or the Docker stacks to validate a change: the container entrypoints run migrations.
- Change any local account's password or credentials; reuse the existing ones (seeded accounts, or `CLAUDE.local.md`).

## Always

- Code comments in English.
- `bin/lint` passes before a commit; `bin/lint --fix` formats.
- User-facing text through `t('key')`, in both `en` and `zh-CN`. A team's ticket is "ticket" / 工作项, with no synonym.
- Follow Rails defaults; tests mirror the source path and are listed in `test/integration_plan.rb` and `docs/testing/features.md`.

## What to read

| Before you … | Read |
|---|---|
| write or change any code | [docs/coding_rules/general.md](docs/coding_rules/general.md) (`§G1`…) |
| commit; change locales, `db/schema.rb` or a lint setting | [docs/coding_rules/lint.md](docs/coding_rules/lint.md) (`§G12`) |
| change anything a user sees (views, CSS, Stimulus, frontend dependencies) | [docs/coding_rules/frontend.md](docs/coding_rules/frontend.md) (`§F1`…) |
| write or change a control or shared component | [docs/coding_rules/components.md](docs/coding_rules/components.md) (`§F1`) |
| touch colors, app chrome or themes | [docs/coding_rules/themes.md](docs/coding_rules/themes.md) (`§F9`) |
| look for where something lives; touch the database | [docs/project_layout.md](docs/project_layout.md) |
| need how the components fit together, or error pages | [docs/architecture.md](docs/architecture.md) |
| add or change an API endpoint | [docs/api/api_design.md](docs/api/api_design.md) |
| change ticket models, fields, queries or seeds | [docs/design/ticket_system.md](docs/design/ticket_system.md) |
| change CI/CD integrations, `check_runs` or merge gates | [docs/design/cicd_design.md](docs/design/cicd_design.md) |
| add a notification or event, or touch `notify_*` | [docs/design/event_bus_design.md](docs/design/event_bus_design.md) |
| change PR reviews or the review gate | [docs/design/pull_request_reviews.md](docs/design/pull_request_reviews.md) |
| change renames, transfers or path lookup | [docs/design/path_history.md](docs/design/path_history.md) |
| add configuration or a setting | [docs/operations/configuration.md](docs/operations/configuration.md) |
| set up, run or test locally | [docs/operations/development.md](docs/operations/development.md) |

Every other document is listed in [docs/README.md](docs/README.md).
