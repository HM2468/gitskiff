# Origins and Attribution

GitSkiff combines original work, substantial adaptations and reused upstream
components. The provenance of these parts is documented explicitly:

| Component         | Origin                                                                                                                       | GitSkiff work                                                                                                                                                                                                                                                                                                                      |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Rails application | Original GitSkiff development by the author                                                                                  | Product design, data model and application code: repos and pull requests, ticket system with dynamic fields, sprints, knowledge base, teams and repo permissions, event bus notifications, API v2 with OpenAPI, OAuth 2.1, admin panel and the Turbo/Stimulus UI. A few Git-layer modules are derived from GitLab CE, listed below |
| `golang/gitaly`   | Forked from [GitLab Gitaly](https://gitlab.com/gitlab-org/gitaly) 15.x (MIT, © GitLab B.V.)                                  | GitSkiff module/install integration, configuration and targeted operational customizations                                                                                                                                                                                                                                         |
| `golang/git-lfs`  | Forked from [git-lfs-server](https://github.com/unknwon/git-lfs-server) by Joe Chen, commit `a05d57b` (MIT, © 2026 Joe Chen) | GitSkiff forge authorization via the Rails internal API, SSH `git-lfs-authenticate` shared tokens, admin object-list API, storage/config rework                                                                                                                                                                                    |
| `golang/git-gate` | Adapted with reference to [GitLab Shell](https://gitlab.com/gitlab-org/gitlab-shell) and GitLab's Git access flow            | Separate SSH and Smart HTTP gateways, GitSkiff authorization integration, Gitaly streaming, LFS authentication and deployment simplification                                                                                                                                                                                       |
| `golang/git-hook` | Inspired by GitLab/Gitaly's server-side hook architecture                                                                    | GitSkiff-specific push authorization, protected/read-only policies, commit and path validation, large-object checks and Sidekiq event delivery                                                                                                                                                                                     |
| `golang/mcp`      | Original GitSkiff development by the author                                                                                  | MCP server and OAuth resource server for AI agents                                                                                                                                                                                                                                                                                 |

GitLab does provide its own server-side hook implementation. In modern GitLab,
Gitaly's `gitaly-hooks` binary is the Git hook entry point for `pre-receive`,
`update`, `post-receive` and `reference-transaction`; it forwards hook execution
to Gitaly's HookService and GitLab's internal authorization flow. GitSkiff's
`golang/git-hook` is a separate implementation for GitSkiff-specific policies
and events—it is not presented as the upstream GitLab hook implementation.

## Code derived from GitLab CE

The following parts of the Rails application are derived from the open-source
[GitLab Community Edition](https://gitlab.com/gitlab-org/gitlab-foss) (MIT,
© GitLab Inc.), renamed and adapted to GitSkiff. They cover the Git-facing
layer; the rest of the application is GitSkiff's own code.

| Path                                                                                            | Derived from                                      | Purpose                                                                                 |
| ----------------------------------------------------------------------------------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `lib/git_object/`                                                                               | GitLab `lib/gitlab/git/`                          | Git object wrappers over Gitaly (repository, commit, blob, tree, diff, conflict, blame) |
| `lib/gitaly_client/`                                                                            | GitLab `lib/gitlab/gitaly_client/`                | Gitaly gRPC client services                                                             |
| `app/git/diff/`, `app/git/conflict/`                                                            | GitLab `lib/gitlab/diff/`, `lib/gitlab/conflict/` | Diff parsing, highlighting, positions and conflict files                                |
| `lib/banzai/`                                                                                   | GitLab Banzai                                     | Markdown rendering filter pipelines                                                     |
| `lib/rouge/formatters/`, `lib/extracts_path.rb`                                                 | GitLab                                            | Syntax-highlight formatters, ref/path extraction from URLs                              |
| Some helpers in `lib/gitskiff/` (e.g. encoding, GPG, URL blocker, path regex, repository cache) | GitLab `lib/gitlab/`                              | Shared Git and request utilities                                                        |

Each upstream component remains subject to its respective license and copyright
notices, kept in the component's `LICENSE` file
([golang/gitaly/LICENSE](../golang/gitaly/LICENSE),
[golang/git-lfs/LICENSE](../golang/git-lfs/LICENSE)) and summarized in
[NOTICE](../NOTICE). See the component READMEs and repository history for the
upstream versions and GitSkiff changes.
