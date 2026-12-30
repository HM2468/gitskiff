# Project layout

Where things live, the stack, and the database.

## Stack

| Layer | Technology |
|-------|-----------|
| Language | Ruby **4.0.10** (`.ruby-version`; rbenv here — `RBENV_VERSION=4.0.10 rbenv exec bundle exec …`) |
| Go (golang/*) | Go **1.27** — every module pins `go 1.27.4` (auth, common, git-gate, git-hook, git-lfs, gitaly, mcp); docker builds use `gitskiff/go-base` (`docker/Dockerfile.go-base`: debian:trixie-slim + Go tarball, `GO_VERSION`) |
| Framework | Rails **8.1.4.1** |
| Database | PostgreSQL 18 |
| Cache / Queue | Redis + Sidekiq + sidekiq-cron |
| Git backend | Gitaly (gRPC; generated Ruby stubs in `lib/gitaly/proto/`, entry point `lib/gitaly/proto.rb`) |
| Auth | Devise + Doorkeeper (OAuth2) + Pundit |
| Serialization | Alba 3.x |
| Frontend | Rails Views + Turbo + Stimulus + Tailwind CSS (Propshaft) |
| Asset JS | Importmap (`config/importmap.rb`) |

**Notable gems**: `aasm` (state machines), `kaminari` (pagination), `batch-loader` (N+1 prevention), `commonmarker` + `sanitize` (Markdown), `aws-sdk-s3`.

## Project layout

```
app/
  controllers/      # Rails controllers
    api/v1/         # Machine API: HMAC-signed internal endpoints and inbound hooks
    api/v2/         # REST API v2 controllers
    users/          # The user's own pages: home, inbox, profile settings, public profile, Devise (views in views/users/<controller>/)
    teams/          # Team pages (views in views/teams/<controller>/)
    repos/          # Repository pages; Repos::BaseController loads the repository (views in views/repos/<controller>/)
    admin/          # Admin-panel controllers
  models/           # ActiveRecord models
  services/         # Service objects, nested by feature (Service::Base in services/service/base.rb)
  jobs/             # Sidekiq jobs
  serializers/      # Alba serializers (API v2, webhooks/v1)
  policies/         # Pundit policies
  helpers/          # View helpers (ui_icons_helper.rb, ui_components_helper.rb …)
  views/            # ERB templates grouped by controller; shared components in views/shared/ (§F1)
  javascript/
    application.js  # Turbo setup, custom confirm dialog
    flash.js        # The shared flash renderer (§F6 "Flash messages")
    controllers/    # Stimulus controllers (controllers/index.js eager-loads them)
    lib/            # Controller-independent helpers (debounce, mention picker, mermaid renderer, time_format …)
  mailers/
  validators/
  channels/         # ActionCable connection
  git/              # Git-layer domain objects (blob, tree, commit, diff, conflict …)
  lib/              # App-dependent code that is none of the above (PageSizes, Manual, FlyoutMenus, markdown/ …)
lib/                # Code independent of the application (gitskiff/, git_object/, gitaly/, core_ext/, tasks/ …)
config/
  routes.rb         # Draws 8 sub-files from config/routes/
  routes/           # api_v2.rb, api_v1.rb, auth.rb, misc.rb, admin.rb, team.rb, user.rb, repo.rb
  settings.yml      # Main app config (gitskiff: key under each environment)
  importmap.rb      # JS package pins (CodeMirror 6, flatpickr, Stimulus, Turbo)
  locales/          # Split per top-level key; config/i18n-tasks.yml routes each key to its file
    app.en.yml / app.zh-CN.yml      # application strings (§G9)
    templates.*.yml                 # the team description templates (README, pull request, ticket, KB document)
    kb_notifications.*.yml          # knowledge-base notification and inbox texts
    manuals.*.yml                   # the user manual (§G10)
db/
  schema.rb         # see Database
  migrate/
  seeds/            # Idempotent, loaded in order by db:seed
    001_admin_user.rb           # the super-admin account
    002_ticket_data.rb          # priorities / states / field sets / fields
    003_team_roles.rb           # the system team roles
    004_system_settings.rb      # one empty row per settings section
    005_ci_bot_user.rb          # the CI bot account
    006_mcp_oauth_applications.rb  # one MCP OAuth application per account
    demo/                       # demo team / tickets / knowledge base — `bin/rails seeder:demo`, not db:seed;
                                #   `seeder:install` (presets + demo, once per database) is hooked onto db:migrate
    test.rb                     # the integration suites' base set (test environment only)
docker/
  compose.yml       # Shared application services
  compose.dev.yml   # Full local container stack, including PG/Redis/MinIO/Mailpit
  compose.prod.yml  # Customer deployment; external infrastructure by default
  compose.infra.yml # Optional production/demo PG/Redis/MinIO
  compose.ci.yml    # Optional Jenkins CI stack (compose.sh dev --ci / ci); integrations/jenkins/README.md
  compose.sh        # Explicit dev/prod entrypoint
  docker-bake.hcl   # Image build graph (group `web` = rails + gateway)
  Dockerfile.rails  # Rails image + gateway image (nginx with the same build's assets)
  Dockerfile.golang # git-gate (http-gate / ssh-gate), lfsd and mcp images; gitaly, jenkins and
                    #   the CI image have their own Dockerfile.<name>
  rails/            # entrypoint.sh, production.rb, puma.rb
  nginx/            # Reverse-proxy + SSH stream config, the static error pages
  postgres/         # init.sh
  git-gate/ gitaly/ lfsd/ mcp/ jenkins/ minio/ secrets/   # per-service config templates and entrypoints
docs/               # Developer docs by subject (README.md is the index): coding_rules/, operations/,
                    #   design/, git/, api/ (api/v2/ = OpenAPI sources), frontend/, testing/
                    #   (testing/features.md = feature → test map, §G11)
integrations/jenkins/   # Shared Library of the CI/CD integration and the Jenkins README; the root
                    #   Jenkinsfile is Gitskiff's own checks
golang/             # auth, common, git-gate, git-hook, git-lfs, gitaly, mcp
```

## Database

```yaml
# config/database.yml — all values env-driven
development:
  adapter: postgresql
  database: $DB_NAME          # default: gitskiff_dev
  username: $DB_USERNAME
  password: $DB_PASSWORD
  host:     $DB_HOST
  port:     $DB_PORT
  pool:     $DB_POOL          # default: 5
```

Schema version: `2026_12_27_000002` — **80 tables**. `bin/test` re-dumps `db/schema.rb` from the migrated test database; never hand-edit it.
