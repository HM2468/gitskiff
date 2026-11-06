# Origins and Attribution

GitSkiff combines original work, substantial adaptations and reused upstream
components. The provenance of these parts is documented explicitly:

| Component         | Origin                                                                                                                       | GitSkiff work                                                                                                                                                                                                                                                                                                                      |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Rails application | Original GitSkiff development by the author. The repository, pull request, permission and event domain is modelled on GitLab CE's design (repository over Gitaly, merge-request style diffs and positions, Git access checks) but implemented independently | Product design, data model and application code: repos and pull requests, ticket system with dynamic fields, sprints, knowledge base, teams and repo permissions, event bus notifications, CI/CD integration, API v2 with OpenAPI, OAuth 2.1, admin panel, Markdown rendering (`app/lib/markdown/`) and the Turbo/Stimulus UI. The Git-facing layer listed below is derived from GitLab CE code |
| `golang/gitaly`   | Forked from [GitLab Gitaly](https://gitlab.com/gitlab-org/gitaly) 15.x (MIT, © GitLab B.V.)                                  | GitSkiff module/install integration, configuration and targeted operational customizations                                                                                                                                                                                                                                         |
| `golang/git-lfs`  | Forked from [git-lfs-server](https://github.com/unknwon/git-lfs-server) by Joe Chen, commit `a05d57b` (MIT, © 2026 Joe Chen) | GitSkiff forge authorization via the Rails internal API, pure-SSH `git-lfs-transfer` sessions bridged by ssh-gate, admin object-list API, storage/config rework                                                                                                                                                                                    |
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
[GitLab Community Edition](https://gitlab.com/gitlab-org/gitlab-foss) around
release 13.12 (MIT, © GitLab B.V., now GitLab Inc.), renamed and adapted to
GitSkiff. They cover the Git-facing layer; the rest of the application is
GitSkiff's own code. The MIT license text is in
[LICENSES/GitLab-CE-MIT.txt](../LICENSES/GitLab-CE-MIT.txt).

| Path | Derived from | Purpose |
| --- | --- | --- |
| `lib/git_object.rb`, `lib/git_object/` | GitLab `lib/gitlab/git.rb`, `lib/gitlab/git/` | Git object wrappers over Gitaly (repository, commit, blob, tree, diff, conflict, blame) |
| `lib/gitaly_client.rb`, `lib/gitaly_client/` | GitLab `lib/gitlab/gitaly_client.rb`, `lib/gitlab/gitaly_client/` | Gitaly gRPC client services |
| `app/git/` (`diff/`, `conflict/`, `network/`, blob / commit / compare / tree) | GitLab `lib/gitlab/diff/`, `lib/gitlab/conflict/`, `app/models/network/`, `app/models/{blob,commit,compare,tree}.rb` | Diff parsing, highlighting, positions, conflict files, network graph |
| `lib/rouge/formatters/`, `lib/extracts_path.rb` | GitLab | File-view syntax-highlight formatter, ref/path extraction from URLs |
| `lib/gitskiff/`: `gpg.rb`, `gpg/signature.rb`, `encoding_helper.rb`, `string_range_marker.rb`, `repository_cache.rb`, `repository_cache_adapter.rb`, `request_context.rb`, `null_request_store.rb`, `safe_request_store.rb`, `utils/strong_memoize.rb`, `instrumentation_helper.rb`, `runtime.rb`, `logger.rb`, `backtrace_cleaner.rb`, `path_regex.rb`, `blob_helper.rb`, `highlight.rb`, `url_blocker.rb`, `submodule_links.rb`, `middleware/common_logger.rb` | GitLab `lib/gitlab/` (same names; `url_blocker.rb` from `lib/gitlab/url_blocker.rb`, `gpg/signature.rb` from `lib/gitlab/gpg/commit.rb`) | Shared Git, encoding, GPG, caching and request utilities |
| `app/models/gpg_key.rb`, `app/models/gpg_signature.rb` | GitLab `app/models/gpg_key.rb`, `app/models/gpg_signature.rb` | GPG keys and commit signature records |
| `app/validators/abstract_path_validator.rb`, `app/validators/namespace_path_validator.rb` | GitLab `app/validators/` | Reserved-path validation |
| `app/services/gitskiff/refs_query_service.rb`, `app/services/gitskiff/branches_query_service.rb` | GitLab `app/finders/git_refs_finder.rb`, `app/finders/branches_finder.rb` | Branch and tag queries |
| `app/services/repos/commits/`, `app/services/repos/filex/`, `app/services/repos/submodules/` | GitLab `app/services/commits/`, `app/services/files/`, `app/services/submodules/` | Web commits, file edits, submodule updates |
| `app/models/repository.rb` (partially) | GitLab `app/models/repository.rb` | Gitaly call wrappers and repository caching; the rest is GitSkiff's own |

Each upstream component remains subject to its respective license and copyright
notices, kept in the component's `LICENSE` file
([LICENSES/GitLab-CE-MIT.txt](../LICENSES/GitLab-CE-MIT.txt),
[golang/gitaly/LICENSE](../golang/gitaly/LICENSE),
[golang/git-lfs/LICENSE](../golang/git-lfs/LICENSE)) and summarized in
[NOTICE](../NOTICE). See the component READMEs and repository history for the
upstream versions and GitSkiff changes.
