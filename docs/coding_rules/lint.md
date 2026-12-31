# Coding rules — lint and generated files (§G12)

[CLAUDE.md](../../CLAUDE.md) points here. The goal: the same source gives the same files and the
same verdict on every machine.

## One entry point

```bash
bin/lint              # check everything
bin/lint rails        # the application: ruby erb js+css i18n schema
bin/lint go           # the Go modules
bin/lint shell        # shell scripts and Dockerfiles
bin/lint --fix        # rewrite what the tools can, report the rest (also with a target)
```

Run `bin/lint --fix` before committing and leave it green. Read the diff it produced: ERB and Ruby
autocorrection can change behavior (see [ERB](#erb)).

`rails`, `go` and `shell` are the only targets. A failure names the check that failed:

| Check | Tool | Configuration | Version pinned by |
|---|---|---|---|
| `ruby` | RuboCop (`rubocop-rails-omakase`) | `.rubocop.yml` | `Gemfile.lock` |
| `erb` | `erb_lint` | `.erb_lint.yml` | `Gemfile.lock` |
| `js+css` | Biome, lint and format | `biome.jsonc` | `bin/biome` (version and SHA-256) |
| `shellcheck` | ShellCheck | `.shellcheckrc` | `bin/shellcheck` (version and SHA-256) |
| `hadolint` | hadolint | `.hadolint.yaml` | `bin/hadolint` (version and SHA-256) |
| `i18n` | `i18n-tasks health` | `config/i18n-tasks.yml` | `Gemfile.lock` |
| `schema` | checks in `bin/lint` | — | — |
| `go` | `golangci-lint`, formatters included (`golang/lint.sh`) | `golang/.golangci.yml`, or the module's own | `bin/golangci-lint` (version and SHA-256) |

- A tool is upgraded on purpose, in a commit of its own that also holds the files it reformats.
- A rule is switched off in the configuration file with a comment saying why. An inline disable names
  the rule and gives the reason.
- Editors follow `.editorconfig`; line endings are LF (`.gitattributes`). Do not format with other
  tools (Prettier, a global RuboCop).
- Ruby is the version in `.ruby-version`, gems are installed with `bundle install` from the lock file.
  Run tools through `bundle exec`.

## Ruby

Omakase style plus the settings in `.rubocop.yml`. `db/migrate` is linted like any other code.

## ERB

The default `erb_lint` linters; Ruby inside templates is not run through RuboCop. `--fix` is not safe
for dynamic attribute names: `<%= name %>="…"` loses its `=`. Use `tag.attributes(hash)`. A comment
tag is `<%#`, and it must not contain code: everything up to `%>` is the comment.

## JavaScript and CSS

Biome, over every `.js` / `.mjs` / `.css` file outside `vendor/`, `public/`, `golang/` and what
`.gitignore` lists: 2 spaces, double quotes, no semicolons, 120 columns. No Node: `bin/biome`
downloads the pinned binary into `.cache/biome/` on first use. Errors fail the check; warnings are
printed only.

## Shell and Dockerfiles

`bin/lint shell`: ShellCheck over every `.sh` file and every script with a `sh` / `bash` shebang, and
hadolint over every `Dockerfile*`, `vendor/` and `testdata/` fixtures excepted. Both wrappers
download the pinned binary into `.cache/` on first use. Neither has a `--fix`.

The Groovy files (`Jenkinsfile`, the Jenkins shared library) and the one Python script are not
linted.

## Locales

`bin/lint --fix rails` normalizes (key order, one file per key family), then reports missing, unused
and inconsistent keys. Never reorder or reflow a locale file by hand or with an editor formatter.
Key rules are in [general.md §G9](general.md#g9-user-facing-text--i18n-required).

## Database schema

- `db/schema.rb` is only written by Rails (`db:migrate`, `db:schema:dump`), never by hand.
- Dump from a PostgreSQL 18 database that holds this branch's migrations and nothing else. A table or
  column left over from another branch ends up in the file: check the diff contains only your
  migration's changes.
- PostgreSQL prints `IN (…)` lists differently for a migrated and for a loaded database.
  `Gitskiff::SchemaCanonicalizer` rewrites every dump to one form; a `::text[]` cast in the file means
  it was bypassed.
- After a migration, refresh the model annotations (needs the database, so `bin/lint` does not check
  them):

```bash
bundle exec ruby script/annotate_models.rb
bundle exec ruby script/annotate_models.rb --frozen   # verify
```

  Look at where a new block lands: in a namespaced model with a class comment it can be inserted in
  the middle of the comment; move it above `module`.

## Go

`golang/lint.sh` (run by `bin/lint go`; a module name limits it) runs the pinned `golangci-lint` in
every module, format checks included; `bin/lint --fix go` formats. Go is the version in `.go-version`.
`git-hook` links `libgit2`: build it once with `make -C golang/git-hook libgit2`.

| Module | Configuration |
|---|---|
| `gitaly` | upstream Gitaly's (below) |
| `git-lfs`, `mcp` | their own `.golangci.yml` |
| the others | `golang/.golangci.yml` |

**Gitaly** takes upstream's `.golangci.yml` with the module path renamed, so ported code passes and
the files can be diffed; the `gitaly-linters` plugin is not enabled yet. The whole module passes: keep
it at zero.
