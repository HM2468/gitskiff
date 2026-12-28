# Path History — Resolving Old Namespace and Repository Addresses

> Status: implemented (2026-12-20) except where [Implementation](#implementation) says *deferred*. Migration `20261220000001_simplify_path_histories` is generated and run by hand.

A repository is addressed as `<namespace path>/<repo path>`. Either half can be renamed, and the old address must keep working for git — a clone made last year still pushes to the same repository. The path is an **address**; the row's id is the **identity**. Path history is nothing more than a map from old addresses to the id that owns them, kept in two small tables — one per half of the address — each written only when its own half is renamed.

## Rules that always apply

- **Path history**: an old namespace or repository address is an alias of the same id, never a second row — one `namespace_path_histories` row per namespace rename (`NsPathHistory`), one `repo_path_histories` row per repository path rename (`RepoPathHistory`), written inside the saving transaction (`after_update`, `saved_change_to_*?`); a transfer records nothing and drops the repository's aliases, a destroy deletes the rows. `Repo.find_with_namespace` resolves the namespace first (current path, else alias), then the repository by `namespace_id` (current path, else alias); the Rails route constraints still match current paths only, so old addresses resolve for git, not for pages. An address still owned by someone is refused before the save (`Namespace.path_taken?`, `Repo.exists_same_path_with_namespace?` / `can_update_path_with_namespace?`, the `path_free_of_aliases` validation), never taken over — no `disabled` flags, no cascades, no cache, no job. Read [docs/design/path_history.md](path_history.md) before changing renames, transfers, `NsPathHistory` / `RepoPathHistory`, `Namespace.find_by_path` / `User.find_by_username` or `Repo.find_with_namespace`.

## Principles

1. **Address, not identity.** `repos.id` and `namespaces.id` are the identity. `path` is the current address; a history row is an old address of the same id. There is never a second `repos` row for a renamed repository.
2. **Resolve the namespace first, then the repository inside it.** Every lookup by full path finds the namespace (current path or an old one), then filters repositories by `namespace_id`, then matches the repository path (current or old). Resolving the namespace is where a renamed team or user is found; no repository row takes part in it.
3. **Each level records only its own renames, one row per rename.** A namespace rename inserts one `namespace_path_histories` row and touches no repository row, however many repositories the namespace holds. A repository path rename inserts one `repo_path_histories` row.
4. **A transfer is a new address, not a rename.** Permissions follow the address, so the old address of a transferred repository must stop working: nothing is written, and the repository's earlier aliases in the old namespace are dropped.
5. **History only maps; it never takes over.** No row is disabled to hand an address to a newcomer and no cascade re-enables an older owner. An address that still belongs to someone is refused *before* the save, as a form error; a unique index is the backstop for the race.
6. **Writes are synchronous and atomic.** One row, written inside the saving transaction; a failure rolls back the rename. There is no job and no batch.

## The Two Tables

| Table | Model | One row per | Columns |
|-------|-------|-------------|---------|
| `namespace_path_histories` | `NsPathHistory` | namespace rename | `namespace_id`, `used_path` (the old path), `applied_time` |
| `repo_path_histories` | `RepoPathHistory` | repository path rename | `repo_id`, `namespace_id`, `used_path` (the old path), `applied_time` |

Both models are top-level (`app/models/ns_path_history.rb`, `app/models/repo_path_history.rb`); the `ResourcePathHistories::` module and its directory are removed.

- `Namespace has_many :path_histories, class_name: 'NsPathHistory', dependent: :delete_all`
- `Repo has_many :path_histories, class_name: 'RepoPathHistory', dependent: :delete_all`
- `repo_path_histories` is keyed by `namespace_id`, not by a namespace path string, so a namespace rename never reaches it. A repository's rows always belong to its current namespace.
- Rows are deleted, never flagged: there is no `disabled` / `deleted` column and no rolling window. The table grows by one row per rename.

Indexes:

- `namespace_path_histories`: `UNIQUE (lower(used_path))` — one owner per live address (principle 5); `(namespace_id)` for the delete on destroy.
- `repo_path_histories`: `UNIQUE (namespace_id, lower(used_path))`; `(repo_id)` for the delete on transfer / destroy.

## Resolution

### Repository by full path

`Repo.find_with_namespace(full_path)` is the one resolver; every git access goes through it (SSH via ssh-gate and HTTP via git-gate both call `POST /api/v1/internal/authorize/access`, which calls it with the `pwn`), as do the API / controller lookups by `namespace_path` + `repo_path`.

```
Repo.find_with_namespace("A/b")
 1. namespace_path = "A", repo_path = "b"
 2. namespace = Namespace.find_by_path("A")                  ← the renamed namespace is found here
      namespaces:          lower(complete_path) = lower("A")
      else NsPathHistory:  lower(used_path) = lower("A") → namespace_id → Namespace.find(namespace_id)
      else return nil
 3. Repo.find_by(namespace_id: namespace.id, path: "b")      ← current address
 4. RepoPathHistory: (namespace_id: namespace.id, lower(used_path) = lower("b")) → repo_id
      → Repo.find_by(id: repo_id, namespace_id: namespace.id) ← old address of a renamed repository
 5. return nil
```

At most four indexed queries on tiny tables; no recursion and no cache (see [Caching](#caching)). Step 4 re-checks `namespace_id`, so an alias can never point across a transfer.

### Namespace and user by path

- `Namespace.find_by_path(path, kind: nil)` — step 2 above, optionally narrowed to `kind: 'team'` / `'user'`. Case-insensitive, like the unique index `idx_namespaces_complete_path_ci` and the route constraints.
- `User.find_by_username(username)` — `find_by(username:)`, else `Namespace.find_by_path(username, kind: 'user')&.user`: the alias is only followed when it is a user's namespace.

### Worked examples

Team `demo-team` (namespace 8) is renamed to `panda-team`; it holds `gitskiff` (repo 2).

| Address | Step 2 | Step 3 / 4 | Result |
|---------|--------|------------|--------|
| `panda-team/gitskiff` | current path | step 3 | repo 2 |
| `demo-team/gitskiff` | alias row `(8, "demo-team")` | step 3 | repo 2 |
| `demo-team/new-repo` (created after the rename) | alias row | step 3 | `new-repo` — the alias stands for the namespace, whatever it holds now |
| `demo-team/gitskiff` after repo 2 is renamed to `gsk` | alias row | step 3 misses `gitskiff`; step 4 finds `(2, 8, "gitskiff")` | repo 2 |
| `panda-team/gitskiff` after repo 2 is transferred to `alice` | current path | steps 3 and 4 miss (its rows were deleted) | nil — new address `alice/gsk` only |

## Events

| Event | `namespace_path_histories` | `repo_path_histories` | Collision check | Old address afterwards |
|-------|----------------------------|-----------------------|-----------------|------------------------|
| Team renamed `O → P` | insert `(namespace_id, O)`; delete the own alias row `P`, if any | untouched | namespace path rules on `P` | `O/<repo>` keeps resolving for git |
| Username renamed | same (the user's namespace row) | untouched | same | `<old username>/<repo>` keeps resolving |
| Repository renamed `o → p` in `N` | untouched | insert `(repo_id, N, o)`; delete the own alias row `p`, if any | repository path rules in `N` on `p` | `N/o` keeps resolving |
| Repository transferred `A/x → B/x` | untouched | **delete all rows of the repository** | repository path rules in `B` on `x` | `A/x` is a 404, and so are its earlier aliases in `A` |
| Repository destroyed | untouched | delete its rows | — | the names are released |
| Namespace destroyed | delete its rows | with its repositories | — | the path is released (held for 10 minutes, see rule N5) |

"Delete the own alias row" keeps the table exact: renaming `A → B → A` leaves the single alias `B`, because `A` is the current path again, not an alias.

A save that changes both `namespace_id` and `path` is a transfer (principle 4): the rows are deleted and nothing is recorded.

### Writes

Both halves run in `after_update` — inside the saving transaction — keyed on the saved changes, through one class method each on the history model (`record_rename(owner, from, to)`: drop the owner's alias equal to `to`, insert `from`):

```ruby
# Namespace (app/models/namespace.rb)
after_update :record_path_rename, if: :saved_change_to_path?

def record_path_rename
  NsPathHistory.record_rename(self, path_before_last_save, path)
end

# Repo (app/models/repo.rb): on_repo_after_update → record_path_change
def record_path_change
  return unless saved_change_to_path? || saved_change_to_namespace_id?

  if saved_change_to_namespace_id?
    path_histories.delete_all               # a transfer: new address
  else
    RepoPathHistory.record_rename(self, path_before_last_save, path)
  end
end
```

(Rails 8.1 applies a save's changes before `after_update` runs: read `saved_change_to_path?` / `path_before_last_save`, never `path_changed?` there.) The rename of a team (`Team#sync_namespace_path` → `namespace.update!`) and of a user (`User#sync_namespace`) already save the namespace row with its callbacks, so both land here without further wiring. A failure raises and rolls the rename back; the settings controller turns it into a flash. Rows are deleted with their owner (`dependent: :delete_all` on both associations); nothing is written on a job — `Namespace::PathHistoryJob` and the `path_history` queue are gone.

## Collision Checks

A namespace rename checks the path against **every namespace path**; a repository rename checks the path against **the repositories of its own namespace**. Nothing else is consulted, and nothing is disabled to make room.

### Namespace path rules

A path `P` is free for namespace `S` (`nil` when creating) when:

| # | Rule | Check |
|---|------|-------|
| N1 | Shape | 2–35 characters, `Gitskiff::Regex::FRONT_PATH` — the same rule for creation and rename |
| N2 | Reserved word | `Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS` includes `P.downcase`; the list must cover every literal first segment of a GET route (`index`, `recent_navigation`, `system`, `theme`, …), guarded by a test |
| N3 | Another namespace's current path | `namespaces`: `lower(complete_path) = lower(P) AND id != S.id` |
| N4 | Another namespace's old path | `NsPathHistory`: `lower(used_path) = lower(P) AND namespace_id != S.id` — refused, never taken over |
| N5 | Just-destroyed namespace | `namespace_retains_<lower(P)>` in the cache, set for 10 minutes by the destroy |

The namespace's own alias is allowed (renaming back, N4 excludes `S`) and its row is removed (see Events).

`Namespace.path_taken?(path, namespace_id: nil)` is N3 + N4 in one call (`false` for a blank path); `Namespace.validate_route_path(path)` is the `[ok, message, code]` form the create form and the live check use, wrapping N1–N5. Backstops: N3 is `idx_namespaces_complete_path_ci`, N4 is the unique index on `namespace_path_histories`.

### Repository path rules

A path `p` is free for repository `R` (`nil` when creating) in namespace `N` when:

| # | Rule | Check |
|---|------|-------|
| R1 | Shape | the repository path rule of `Repos::CreateService` (`Gitskiff::PathRegex::REPO_PATH_FORMAT`, illegal words and suffixes) |
| R2 | Current path of another repository in `N` | `repos`: `namespace_id = N AND lower(path_new) = lower(p) AND id != R.id` |
| R3 | Old path of another existing repository in `N` | `RepoPathHistory`: `namespace_id = N AND lower(used_path) = lower(p) AND repo_id != R.id` — refused, never taken over |

The repository's own alias is allowed (renaming back) and its row is removed. A destroyed repository's rows are gone, so its names are free (R3 only sees existing owners).

`Repo.exists_same_path_with_namespace?(namespace_id, path)` is R2 + R3 for a creation (`can_update_path_with_namespace?(namespace_id, path, repo_id)` leaves the repository's own path and alias out for a rename), and the `Repo` validation `path_free_of_aliases` adds R3 to the model's uniqueness check, so every save — the settings page included — refuses a taken alias with `Path has already been taken` instead of hitting the index. Backstops: R2 is the `repos` uniqueness on `(namespace_id, path)`, R3 is the unique index on `repo_path_histories`.

### Entry points

| Action | Where the check runs |
|--------|----------------------|
| Create a team, create a user | `Teams::BaseService#check_params!`, `TeamsController#create` → `Namespace.validate_route_path` |
| Rename a team, rename a user | `Team#namespace_path_free`, `User#namespace_uniq` → `Namespace.path_taken?(path, namespace_id: own namespace)` |
| Live check while typing | `TeamsController#possible_names` → `Namespace.validate_route_path` |
| Create a repository, `repos#check_path` | `Repos::CreateService#validate_unique_repo_path`, `ReposController#check_path` → `Repo.exists_same_path_with_namespace?` |
| Rename a repository | `Repos::UpdateService` → `Repo.can_update_path_with_namespace?`; every save → the `Repo` validation `path_free_of_aliases` |
| Transfer a repository | `Repos::Transfer::TransferService#validate_namespace!` → `Repo.exists_same_path_with_namespace?` on the target |

## Caching

None. Each lookup is one query on a unique index of a table that grows by one row per rename, which is cheaper than the Redis round trip it would replace and cannot go stale. `CacheKey.namespace_path_history`, `namespace_path_history_by_id`, `repo_path_history` and `repo_path_history_by_id`, and every `expire_path_cache`, are removed.

## Web Pages

The Rails route constraints (`Gitskiff::NamespaceRouteConstraint`, `RepoRouteConstraint`) match current paths only and never consult the history: an old address is a 404 on the web, for pages and for the LFS batch endpoint, which is routed by Rails. Git over SSH and HTTP is routed to the gates by nginx (`^/[^/]+/[^/]+/(info/refs|git-upload-pack|git-receive-pack)$`), so it reaches the resolver and accepts old addresses. A 301 from old to new web addresses is a possible follow-up, not part of this design; the rename notification already asks members to update clones and bookmarks.

## Implementation

Landed 2026-12-20:

1. **Migration** `20261220000001_simplify_path_histories` (run by hand). `repo_path_histories`: adds `namespace_id`, fills it from `belongs_namespace_path` (`namespaces.lower(complete_path)`, then through `namespace_path_histories` for a row written under a former path of its namespace), drops unmappable rows, the disabled / deleted rows and the rows restating a current address, then drops `belongs_namespace_path`; drops `disabled` / `deleted` from both tables; replaces the indexes with the ones above. The dev database holds 0 rows in both tables, so there is nothing to convert there. `db/schema.rb` is regenerated by the migrate.
2. **Models.** `NsPathHistory` (`app/models/ns_path_history.rb`, `self.table_name = 'namespace_path_histories'` — Zeitwerk would infer `ns_path_histories`) and `RepoPathHistory` (`app/models/repo_path_history.rb`): `record_rename`, the resolver's lookup (`namespace_id_by_path` / `repo_for`), `taken?` for the collision checks, `belongs_to` their owner; the owners hold them with `dependent: :delete_all`. Removed: the `ResourcePathHistories::` module and directory, the `PathHistory` concern (`change_path_threshold`, `record_new_or_boundary_data`, `redirect_enabled_for_*`), every `disable_*` / `enable_*` method and scope, `save_space_repos_paths`, `save_or_update`, `init_record_param`, the per-row `expire_path_cache`, the four `CacheKey.*path_history*` keys.
3. **Writes.** `Namespace`: `after_update :record_path_rename` replaces `on_namespace_commit` → `record_path_history_async` → `save_path_history`; `after_destroy` deletes the rows and sets the 10-minute retention (N5). `Repo`: `on_repo_after_update` → `record_path_change` replaces `on_repo_commit` → `repo_record_path_history` and the `disable_repo` of `on_repo_after_destroy`; the `invalidate_route_constraint_cache` callback reads `saved_change_to_path? || saved_change_to_namespace_id?` (its former condition was never true, which left a transferred repository's old page resolving for the 5 minutes of the process cache). `app/jobs/namespace/path_history_job.rb` and the `path_history` queue in `config/sidekiq.yml` are deleted.
4. **Resolver.** `RepoPathNamespace#find_with_namespace` follows [Resolution](#resolution): `has_repo_namespace?`, `get_real_path_by_history`, `get_repo_history_path`, `fetch_real_history_by_repo_id`, `valid_repo_history?`, the recursion and the `repo_prev_*` / `repo_set_history_paths` helpers are gone; `Namespace.find_by_path` and `User.find_by_username` resolve through `namespace_id`.
5. **Collision checks.** `Namespace.path_taken?` covers N3 + N4 and takes the namespace's own id, so a team or user may take a former path back (`Team#namespace_path_free`, `User#namespace_uniq`, `validate_route_path`, `possible_names`); `Repo.exists_same_path_with_namespace?` / `can_update_path_with_namespace?` cover R2 + R3, and the `Repo` validation `path_free_of_aliases` makes R3 hold on every save. The 2-hour rename throttle (`limit_namespace_frq_*`) is removed — under N4 a quick rename only adds a row.
6. **Tests.** `test/integration/path_history_test.rb`: one row per rename at each level and none for the repositories on a namespace rename, renaming back, a user's old username, an old address refused to a newcomer (live check, create form, create service, another owner's rename, a transfer) and released by a destroyed owner; `test/integration/teams/administration_test.rb` and `test/integration/repos/transfer_test.rb` follow (a transferred repository's old page is not found, not redirected).

Deferred — a follow-up change each:

- **One `path_available?` API.** `Namespace.path_available?(path, for: namespace)` and `Namespace#repo_path_available?(path, for: repo)` returning `[ok, reason]`, replacing the boolean checks above, `Team#namespace_path_free` and `User#namespace_uniq`, with the reasons in the locales (`activerecord.errors.models.{team,user}.attributes.{path,username}.{taken_by_history,retained,…}`, the repository `path_taken` variants) and `validate_route_path` a thin wrapper over it — its messages are English literals today, like the rest of the model's errors.
- **`RESERVED_NAMESPACE_PATHS`** gains the missing literal first segments of GET routes, with a guard test; unit matrices of both checks (each rule, a case-only rename, renaming back, a reserved word in mixed case).
- **Web 301** from old addresses.

**Backfill (dev database, by hand).** The 2026-12-13 rename of team 1 recorded nothing: `bin/rails runner "NsPathHistory.record_rename(Namespace.find(8), 'demo-team', 'panda-team')"` — one row — then `Repo.find_with_namespace('demo-team/gitskiff')&.id == 2` and `git ls-remote gs`.

## Open Decisions

- **An address still owned** (R3 / N4) is refused, never handed over — an old clone's push must not land in a different repository. Settled with the implementation.
- **Caching**: dropped; restore a per-path cache only if the resolver ever shows in the git access profile.
- **Post-destroy retention** (N5): 10 minutes as today; longer is a product choice.
- **Web 301** from old addresses: a follow-up.
