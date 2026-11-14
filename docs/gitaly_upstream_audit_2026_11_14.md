# Gitaly upstream audit: 2026-11-14

Implemented backports and current verification results are recorded in the [port ledger](gitaly_upstream_ports_2026_11_14.md). The audit below describes the pre-port baseline.

This report records how far the embedded Gitaly fork (`golang/gitaly`) lags
behind upstream Gitaly, and which missing security fixes, bug fixes,
features and updates matter for GitSkiff. It replaces the first version of
this audit, whose baseline assumption and shortlist turned out to be
incomplete (see [Changes to the first version](#changes-to-the-first-version)).
Porting workflow: [the upstream sync workflow](gitaly_upstream_sync.md).

## Scope and method

| Item | Value |
| --- | --- |
| Upstream | `../gitaly` at `ab8f8484fed6f61308d206639773608736ee06d5` (2026-11-11, VERSION `19.6.0-rc2`, module `gitlab.com/gitlab-org/gitaly/v19`) |
| Fork | `golang/gitaly` at GitSkiff `a5664fe7` (module `gitskiff.dev/gitaly/v15`; VERSION `15.202504.1` is not an upstream version) |
| Runtime Git | System Git, not the bundled one: `GITALY_GIT_BIN_PATH=/usr/bin/git` (Debian trixie, Git 2.47.x, in `docker/Dockerfile.gitaly`; Apple Git 2.54 on the development Mac). The Makefile pins of Git 2.47.2 / 2.50.0 are unused at runtime |
| Deployment | Single Gitaly node; no Praefect, WAL, MVCC or Raft |

Method:

1. **Baseline.** Every fork file was compared with upstream tags v15.0–v19.6
   and with sampled master commits after normalising module paths and
   stripping comments and whitespace (raw blob comparison, used by the first
   version, counts every import-path and comment difference as a change).
2. **Five review tracks**, each reading the upstream patches and the
   corresponding fork code: security and dependencies; proto/RPC surface;
   core-layer fixes (`internal/command`, `internal/git/*`, gRPC middleware);
   service-level fixes (`internal/gitaly/service/*`, hooks, internal API
   client); performance, Git compatibility and operability.
3. **Verification.** Every item below rated high or medium was checked
   against the fork source at the cited location. Items marked *(inferred)*
   rest on reasoning or on upstream commit messages, not on reproduction.

Nothing was ported, built, reproduced at runtime or benchmarked, except one
experiment: Git 2.54 was confirmed to answer `<oid> submodule` for gitlink
lookups (item C6). No CVE database was available offline, so advisory IDs
come from upstream commit messages or general knowledge and need
confirmation (for example with `govulncheck ./...` when network access is
available).

## Baseline: the fork is a mosaic, not one upstream version

The fork does not correspond to any single upstream release. Different
subsystems sit at different vintages:

| Area | Closest upstream state | Evidence |
| --- | --- | --- |
| Overall non-test Go code | master around 2024-10-18 (v17.5.0 tagged 2024-10-16): 251 of 604 files identical at the peak, falling off on both sides | Normalised comparison across tags and master commits |
| `internal/git/updateref`, `gitcmd`, `localrepo`, `internal/git/version.go` | v17.5 | `updateref.go` is within 11 lines of v17.5.1; minimum Git 2.47.0 (upstream raised it to 2.47 on 2024-10-16) |
| `internal/git/catfile`, `internal/git/gitpipe`, `internal/command` | v15.0–v15.1 (mid-2022) | No `-z`, no `isReadingObject`, `isDirty` ignores `queueInUse`, spawn-token queue still present |
| `internal/git/housekeeping`, `objectpool`, `stats` | v15.0–v15.8 (2022) | Full `repack -A` only; no geometric repack, cruft packs, multi-pack index or commit-graph step |
| `internal/grpc/middleware/limithandler` | v15/v16 | No `internal/limiter` package |
| Service layer (`internal/gitaly/service`, `hook`, `internal/gitlab`) | Mixed: of 184 files, 72 closest to v17.5 (including files upstream never changed), 82 closest to v15.2–v16.3 although upstream changed them before v17.5 | e.g. `commit/tree_entries.go`, `ref/delete_refs.go`, `operations/tags.go`, `repository/fetch_remote.go`, `ssh/receive_pack.go`, `hook/*` |
| Proto / RPC surface | v15.6–v15.10 RPC set | 26 upstream RPCs missing, 34 local RPCs not in upstream HEAD |
| Fork-only code | 13 RPCs that no upstream commit ever contained, all added in GitSkiff `9c2d6ec7` (2026-09-03) | `ListSimpleTree`, `CommitsStats`, `GetInfoByShortLog`, `CommitLines`, `UserRebaseRemote`, `UserRewriteCommit`, `FetchInternal`, `SnapshotFetch`, `SetSvnUuidToConfig`, four Praefect helpers |

No fork file matches only a v18 or v19 version, so nothing after about
v17.5 was backported. Consequences:

- **Upstream v17.5.0..HEAD contains 2592 non-merge commits.** About 375
  concern WAL/MVCC/Raft/partitions and 67 Praefect, which do not apply here;
  483 are dependency updates; 166 have fix-like titles.
- **For catfile, gitpipe, command, housekeeping and about half of the
  service layer, fixes from v15.1–v17.5 are missing too.** That range has
  7695 more upstream commits. The most severe correctness findings below
  come from it; it was only sampled, not exhaustively reviewed.
- Every upstream fix needs a hand port: module paths differ (v15/v18/v19),
  the code around it is older, and some prerequisites are years old.

## Priority summary

| # | Item | Category | Severity | Effort |
| --- | --- | --- | --- | --- |
| 1 | catfile process returned to the cache with unread responses: later RPCs in the same request can read the wrong object (C1–C4) | Correctness | High | S–M (one patch set) |
| 2 | Cancelled streaming RPCs leak `git cat-file` processes, file descriptors and goroutines (C2) | Reliability | High | S–M |
| 3 | `UserCommitFiles` UPDATE on a directory or submodule path writes a corrupt tree (S2) | Data integrity | Medium–high | S |
| 4 | Diff parser drops `\a`/`\v` escapes: files can be hidden from PR review (X4) | Security | Medium | S |
| 5 | DNS-rebinding SSRF on URL import and mirroring; `resolved_address` missing (X1), plus Rails `UrlBlocker` lets unresolvable hosts pass | Security | Medium | M |
| 6 | Git ≥ 2.51 `<oid> submodule` and ambiguous short IDs break object-info parsing (C6) | Compatibility | Medium (high on Git ≥ 2.51) | S |
| 7 | cat-file processes are never reused across requests (session-id cache key) (P1) | Performance | High value | S |
| 8 | grpc v1.67.1 vs v1.85.0 (GO-2026-6443 per upstream), Go 1.26.2 vs 1.26.8 (X6, X7) | Security updates | Medium | S |
| 9 | `protocol.file.allow=never` and `transfer.bundleURI=false` absent on clone/fetch (X2, X3) | Hardening | Medium–low | S |
| 10 | `ListLastCommitsForTree` runs one `git log` per entry (P2) | Performance | High value; needs Git ≥ 2.52 | M |
| 11 | Housekeeping is 2022-vintage: no geometric repack, cruft packs or MIDX (P3) | Performance / disk | High value; measure first | L |
| 12 | Clone/fetch rely on RPCs upstream removed (`PostUploadPack`, `SSHUploadPack`, …) and fork-only RPCs (A2, A3) | Upgrade risk | High for future upgrades | M–L |

## Security and dependencies

| ID | Upstream change | First tag | Fork status (evidence) | Severity | Action |
| --- | --- | --- | --- | --- | --- |
| X1 | `b158ebdc4` / `f036667b0` (2026-08) add `resolved_address` to `FindRemoteRepository`; `resolved_address` on CreateRepositoryFromURL, FetchRemote, FindRemoteRootRef, UpdateRemoteMirror since `5735004a2` (v15.6.0), replacing `http_host` (removed v16.0.0) | v15.6.0 / v19.5.0 | Missing: fork protos carry only `http_host`; `ls-remote` and clone run on the raw URL (`internal/gitaly/service/remote/find_remote_repository.go:15-25`, `repository/create_repository_from_url.go:20-77`). Rails validates once at save time; Gitaly resolves again later. `http.followRedirects=false` is set (`gitcmd/command_description.go:67,112`), so redirects are closed | Medium | Port `resolved_address` and have Rails pass the validated address, or re-validate at connect time |
| X1b | — (GitSkiff Rails) | — | `Gitskiff::UrlBlocker.validate!` returns `true` on `SocketError` (`lib/gitskiff/url_blocker.rb:20-26`): a host that fails to resolve at validation time passes, and can resolve to an internal address when Gitaly connects | Medium | Treat resolution failure as blocked for import and mirror URLs |
| X2 | `b2412dba1` (2026-04-10) clone: `protocol.file.allow=never` | patch branches only | Missing (`command_description.go:61-71`). Rails `UrlBlocker` already restricts the scheme to http/https, but the `URI.regexp` format check in `app/models/repo.rb:164` is unanchored | Low–medium | Add to clone, fetch and ls-remote descriptions |
| X3 | `c5ce7f5a3` (2026-04-24) disable bundle URIs when cloning from URL (SSRF); backports `d5149ba29`, `00eff621a`, `be7c76304` | v19.1.0 | Not set; Git's default is off, so exposure exists only if system or user config enables `transfer.bundleURI` | Low | One config pair in `create_repository_from_url.go` |
| X4 | `80ae3dbfb` (2026-01-27) diff: unescape additional characters (Changelog: security) | v18.9.0 | Missing: `unescape()` handles only `" \ / ' b f n r t` (`internal/gitaly/diff/diff.go:429-460`). A path containing BEL or VT stays escaped and the file is dropped or garbled in commit and PR diffs | Medium | Add `\a` and `\v` cases plus the upstream test |
| X5 | `0e2cdf320` (2026-10-20) pktline: reject signed length headers | v19.6.0-rc1 | Missing (`internal/git/pktline/pktline.go:90` uses `ParseInt`); negative lengths are rejected later at line 98 | Low | Switch to `ParseUint` |
| X6 | `b099fb5bc` (2026-11-10) grpc v1.85.0, "GO-2026-6443 is fixed … reachable in Gitaly" | unreleased | Fork pins grpc v1.67.1 (`go.mod:55`). Fork auth checks only the token, not method names (`internal/gitaly/server/auth/auth.go:32-58`), which limits authorization-bypass class issues *(inferred)* | Medium | Bump grpc with x/net, otel; if TLS is used, port the ALPN workaround `777bc23ad` |
| X7 | `41bf7e730` (2026-08) Go bump: govulncheck found 23 reachable stdlib vulnerabilities in the previous Go | — | Fork and `docker/Dockerfile.go-base` use Go 1.26.2; upstream pins 1.26.8 | Medium–low | Move to the newest 1.26.x |
| X8 | Other dependency lag | — | `golang.org/x/crypto` v0.26.0 (upstream v0.58.0; only used for SSH commit signing, no SSH server), `x/net` v0.28.0 (indirect), `x/oauth2` v0.22.0 (backup sinks only), `cloudflare/circl` v1.3.7 (upstream bumped for a vulnerability in `a3bbca0c7`, v18.2.0), `ProtonMail/go-crypto` v1.0.0. `golang-jwt/jwt/v5` v5.2.1 is declared but imported by no `.go` file. Praefect-only pgx v4 and go-redis are not exposed | Low | One dependency batch; drop the unused jwt requirement |
| X9 | `6750237ed` (v19.3.0), `eeb3acc84` (v19.4.0) symlink hardening in snapshot tar extraction | v19.3.0 / v19.4.0 | Not applicable as code: the fork shells out to system `tar` (`repository/create_repository_from_snapshot.go:71`, `replicate.go:196`); chained-symlink behaviour of that tar is unverified | Low | Only relevant if snapshot sources become untrusted |
| X10 | Git security level | — | Upstream no longer checks a minimum Git version (`12760cf28`, v18.4.0) and ships its own Git 2.56.1 with security backports (`6af2e6060`, 2026-11-11). GitSkiff uses Debian trixie Git, so its patch level, not the fork's 2.47.0 floor, determines exposure. Server-side exposure to the 2025 Git CVEs is low (bare repositories, bundle URI off); the patch level of trixie Git for the 2.56.1 fixes could not be verified offline | Medium (unverified) | Rebuild images regularly to pick up trixie-security; confirm against the Debian tracker |

Not applicable: go-git, go-jose, badger and gokrb5 advisories (the fork
does not use them), the empty-username authentication fix `e0282c6cc`
(no such helper locally), reftable parser bounds fixes (no Go reftable
parser), S3/MVCC credential handling.

## Correctness and reliability fixes

### Core layers

| ID | Upstream fix | First tag | Fork evidence | Failure scenario | Severity | Effort |
| --- | --- | --- | --- | --- | --- | --- |
| C1 | `4b83e5996`, `21579e114`, `bc8484d4d`: dirtiness must include outstanding requests and in-use queues | v15.1.0 / v15.10.0 / v16.4.0 | `catfile/request_queue.go:53-68` returns `currentObject.isDirty()` without looking at `outstandingRequests`; `object_reader.go:109` and `object_info_reader.go:207` ignore `queueInUse`. Upstream checks all three | An RPC that stops early (limit reached, error, client disconnect) returns a process with pending responses to the cache. Rails reuses one session id for all Gitaly calls of a web request (`lib/gitaly_client.rb:246,272`), so a later call in the same request can silently receive the wrong blob or commit, or fail with "object queue already in use" | High | S |
| C2 | `bee7ceb4e`, `e263ba26e`: deadlocks on cancellation with unflushed requests and while reading a new object | v15.1.0 | `gitpipe/catfile_object.go`, `catfile_info.go` return on `ctx.Done()` without flushing; `request_queue.go:125-165` holds `currentObjectLock` across a blocking read that `isDirty()` and `close()` also need | A cancelled ListCommits / ListBlobs / GetTagSignatures stream leaves a cat-file process, its descriptors and goroutines stuck until Gitaly restarts | High | S–M |
| C3 | `49ccf030b`: keep the queue dirty when reading object info fails | v15.1.0 | No `isReadingObject`; a failed `readInfo()` leaves the queue reported clean | A desynchronised process (for example after C6) poisons later reads | Medium | S (needs C2) |
| C4 | `367265057`, `a4a40d320`, `1bfbf59b7`: gitpipe releases the queue too early | v15.1.0 / v16.0.0 / v16.7.0 | `gitpipe/catfile_object.go:41-46`, `catfile_info.go:65-69` run `defer cleanup()` when the constructor returns while goroutines still use the queue | The in-use guard is defeated, so two users can interleave on one cat-file pipe; latent until a handler overlaps readers | Medium | S |
| C5 | `1cf54f1d4`, `9f9eae92c`, `6ef382568`: NUL-terminated cat-file requests | v16.2.0 | Requests end with `\n` (`request_queue.go:94-99`); no `-z`/`-Z` | A `rev:path` lookup for a file name containing a newline (any pushed file name) splits into two requests and desynchronises a cached process | Medium | M |
| C6 | `ebb834bcf` (Git ≥ 2.51 `submodule` reply), `20861a440` (ambiguous short IDs) | v18.4.0 / v19.6.0-rc2 | `ParseObjectInfo` handles only ` missing` (`catfile/object_info_reader.go:76-96`); reproduced the `<oid> submodule` reply with Git 2.54 | Gitlink lookups fail with Internal on Git ≥ 2.51 (development Mac); an ambiguous abbreviated SHA returns 500 instead of 404; the reader is left dirty | Medium (high on Git ≥ 2.51) | S |
| C7 | `e509649d1` + `a4bc51405`: close evicted processes outside the cache lock; buffered Stop handshake | v19.6.0-rc1 / v17.10.0 | `catfile/cache.go` closes processes (which waits for exit) under `entriesMutex` | One wedged cat-file stalls every cache operation and SIGTERM shutdown | Medium–low | S |
| C8 | `a9ccadb74`: timer-ticker constructor deadlock with Go ≥ 1.23 timer semantics | v19.0.0 | `internal/helper/ticker.go` uses `NewTimer(0)` plus a blocking drain; go.mod is 1.26.2 | Used by the graceful-stop ticker, the cat-file monitor and the maintenance walker; symptom upstream was a late or never-firing timer | Medium–low | S |
| C9 | `a1915d876`, `21471143c`: clean stale `tmp_objdir-*` quarantine directories | v18.3.0 | `housekeeping/clean_stale_data.go` skips every directory | Pushes killed mid-receive leave directories that are never removed | Low–medium | S |
| C10 | `77ac5bab2`: `remote.<name>.followRemoteHEAD=never` on fetch | v17.7.0 | Missing from fetch config (`localrepo/remote.go`) | With Git ≥ 2.48 a mirror fetch may move the hosted repository's HEAD; not reproduced with 2.54 *(inferred low)* | Low–medium | S |
| C11 | `9caf5a006` files-backend conflict regex; `ca94f3f61` updateref error messages for newer Git | v19.5.0-rc3 / v19.1.0 | `internal/git/reference_backend.go:18-19,38-43` | Ref conflicts and invalid-object errors surface as bare Internal errors; `ca94f3f61` matters from Git 2.55 *(inferred)* | Low | S |
| C12 | `af3ad6db5`; `065ad266c`, `e016bd162` (+ caller fix `899b60ac6`) | v15.3.0 / v16.4.0–v16.5.0 | `command.go` goroutine waits only on context cancel; stdout drained with `io.Copy` on teardown | Lingering goroutines; early-exit callers wait for the whole remaining output; truncated output on cancel | Low–medium | M |

Verified not needed or not applicable: `d63ecf138` (no post-start cgroup
add path), `c6897726c` (no returned cancel function), updateref fixes up to
v17.5 (present), object-pool fetch fixes (GitSkiff does not use object pools
from Rails), the housekeeping middleware fixes (package absent), limiter
goroutine leak `457e99daf` (code absent). Also noted: the spawn-token queue
upstream removed in `96299e7cf` (v17.5.0) is still present; it limits
parallel process spawns to 10 with a 10-second timeout.

### Service layer

| ID | Upstream fix | First tag | RPC (GitSkiff caller) | Fork evidence | Failure scenario | Severity | Effort |
| --- | --- | --- | --- | --- | --- | --- | --- |
| S1 | `80ae3dbfb` | v18.9.0 | CommitDiff / diff parser | See X4 | Hidden or garbled files in diffs | Medium | S |
| S2 | `fdfb9c464` (2026-06-25) reject UPDATE on non-blob paths | v19.2.0 | UserCommitFiles (web editor, API file updates) | `operations/commit_files.go:262-270` sets `entry.OID` without checking the entry type; `moveFile` does check | Updating a path that is now a directory or submodule writes a blob OID into a tree or gitlink entry: corrupt tree, failing clones and fsck | Medium–high | S |
| S3 | `ce98002ca` recover from a stale cached commit in language statistics | v19.2.0 | CommitLanguages (repository language bar) | `linguist/linguist.go:192-211` diffs against the cached commit without checking it exists | After a force-push plus gc, every call fails with Internal until the cache file is removed | Medium | S |
| S4 | `02956a039` chunk PreReceiveHook error output | v18.0.0 | Pre-receive hook | `service/hook/pre_receive.go:66-75` sends stderr in one message | More than 4 MiB of hook output fails the push with a transport error | Low | S |
| S5 | `ca5da5d9f3` release the repository lock before pruning on removal | unreleased | RemoveRepository | `repoutil/remove.go:67` locks, `:90` prunes before unlock | Recreating or forking to the same path blocks while a large deletion runs | Low | S |
| S6 | `77a22b9c7` RefExists structured error for dangling refs | v19.2.0 | RefExists | No exit-128 handling | Dangling ref returns opaque Internal | Low | S |
| S7 | `7ea1ef40f` LastCommitForPath rejects paths escaping the repository | v16.4.0 | LastCommitForPath | No path check | `../x` returns Internal instead of InvalidArgument | Low | S |
| S8 | `2b2217ebc` gpgsig header prefix | v16.3.0 | GetCommitSignatures | `commit/commit_signatures.go:19` matches `gpgsig` without a trailing space | `gpgsig-sha256` headers are parsed into the signature (SHA-256 / dual-signed commits) | Low | S |
| S9 | `4a789524c` hide internal refs from upload-pack | v15.3.0 | InfoRefs / upload-pack | No `uploadpack.hideRefs` for internal prefixes | `refs/pull/*`, `refs/keep-around/*` are advertised; may be intended for pull refs — decide product behaviour | Low | S |
| S10 | Error-code and typed-detail changes: `318c1c859`, `1ac7f3755`, `80d04e7de`, `9ac19eed1`, `f6d0f260b`, `505580de7`, `9d5cc9c81`, `5f7d281db`, `6749c86cc` | v18.4–v19.6 | UserCommitFiles, UserApplyPatch, UserCherryPick, DeleteRefs, GetTreeEntries, UserMergeToRef, UserUpdateSubmodule | Plain errors | Wrong gRPC status codes only; no benefit without matching Rails error handling (for example showing branch-protection denials from UserCommitFiles) | Low | S each |

Likely missing but not read in detail: `899b60ac6` (SIGPIPE when truncating
`for-each-ref` output; affects branch lists with limits) and `871cf1c26`
(RepositorySize during concurrent deletion).

Verified not needed or not applicable: `490dd77291` (tag existence via
ResolveRevision — the following update-ref fails with the same
FailedPrecondition, and UserCreateTag has no pre-check), `e56f55f81` and
`b3fea142b` (no `language_id` path locally), `0827329c6` (incremental
language statistics already ignore submodules), ListCommits / ListRefs
pagination fixes (features absent), internal API 429 handling (no 429 path
locally), DiffStats whitespace fixes (no whitespace toggle in the UI yet;
becomes relevant with Git ≥ 2.51 if one is added).

## Git compatibility

- The fork enforces a minimum of Git 2.47.0 at startup
  (`internal/git/version.go:16`, `internal/cli/gitaly/serve.go:198`) and has
  no other version gates. Upstream HEAD has no version parsing at all and
  assumes its bundled Git (≥ 2.52, now 2.56.1), so **any backport that uses
  newer Git commands needs its own capability check** in the fork.
- Production (trixie Git 2.47) and development (Apple Git 2.54) differ in
  behaviour that the fork already trips over: C6 fails on 2.54 only. Run
  integration tests against both.
- Upstream features that need newer Git than production has: `git
  last-modified` (P2, Git ≥ 2.52 *(inferred)*), `cat-file
  --filter=object:type` (P8), `diff-pairs`, `git replay`.
- Further compatibility gaps: C10 (`followRemoteHEAD`, Git ≥ 2.48), C11
  (`ca94f3f61`, Git ≥ 2.55 *(inferred)*), SHA-256 (the tree parser hardcodes
  SHA-1 object IDs in `catfile/tree_entries.go`; GitSkiff repositories are
  SHA-1).

## Performance and feature updates

| ID | Upstream change | First tag | Fork status | Expected benefit | Effort |
| --- | --- | --- | --- | --- | --- |
| P1 | `d43abbeeb` (2024-11-01) cat-file cache key no longer requires a session id | v17.6.0 | `catfile/cache.go:335-347` refuses to cache without a session id; Rails generates a new one per web request and git-gate per session, so processes are only reused inside one request | Every web request pays process spawn and cold caches; measure hit rate before and after. Fix C1–C4 first: cross-request reuse widens the blast radius of a dirty process | S |
| P1b | `6754855a3`, `8ef2c354e`, `b30aca236`, `6d566d1f0` several processes per repository; `81fe63f99` + `2fb78bff5`, `c715844d4` drain small partially read objects; `gitaly.toml.tmpl` `catfile_cache_size = 4` | v19.6.0-rc2 / unreleased | Missing; the template caps the whole cache at 4 entries (code default 100) | Concurrent reads of one repository and limited reads (file previews) currently discard processes; revisit the cache size together with P1 | S–M |
| P2 | `84e8a1166` + `4b605eeb1`, `823d9395c`, `fb56d4515`: `git last-modified` for ListLastCommitsForTree | v18.6.0 (default v18.9.0) | `commit/list_last_commits_for_tree.go:54-68` runs `git log -1` per entry (up to 25 per directory page; Rails: `app/helpers/tree_helper.rb:116`, `app/services/repos/logs_tree_service.rb:33`) | Largest win for directory browsing; needs Git ≥ 2.52 and a fallback | M |
| P3 | `d1c0a77c4` geometric repacking, `c0b74cb61` cruft packs, `ab8b4a46a` multi-pack index, `7c5792bd8` `pack-refs --auto`, later strategy work | v15.9.0–v18.1.0 | `housekeeping/objects.go:30-50` only runs full `repack -A` (unreachable objects explode into loose objects); heuristics from 2022 | Incremental repacks, less disk churn, multi-pack bitmap reuse for clones. Test forks/alternates. Measure on a large repository first | L |
| P4 | Global Git config: `core.fsync=objects,derived-metadata,reference` + `core.fsyncMethod`, `core.bigFileThreshold=50m`, `core.packedRefsTimeout`, `core.filesRefLockTimeout`, `maintenance.auto=0`, `receive.autogc=false`, `pack.allowPackReuse=multi` | v15.0–v18.8 | `gitcmd/command_factory.go:22-43` sets only `core.fsync=objects`, `gc.auto=0`, `core.autocrlf`, `core.useReplaceRefs` | Reference durability after a crash on the single node; cheaper large blobs; fewer lock-timeout failures | S |
| P5 | `c3b864d2c`, `a9cffc005`, `d5708e84e`, `06e02ebcc` branch listing from `for-each-ref --format` | v18.3.0 | `ref/refs.go:100-153` reads every branch commit through cat-file | Faster branch pages with many branches | M |
| P6 | `f030401d4` bound `rev-list` with `--max-count` in ListCommits | v19.2.0 | `commit/list_commits.go:117-123` stops reading but rev-list is unbounded | Deep histories | S |
| P7 | `437058990`, `4ae8fcc86`, `70c05f751` parse only the matching tree entry; `5c15530bd` reuse GetBlobs copy buffers | unreleased | `catfile/tree_entries.go:37-60` parses and caches all entries of a directory; `blob/get_blobs.go:147` allocates per blob | Allocation and GC pressure (upstream: about 17 % and 11 % of Gitaly allocations on GitLab.com); benchmark locally | S–M |
| P8 | `7e449770e` and follow-ups: `cat-file --filter=object:type` for `ListAll*` | v18.0.0 | `gitpipe/catfile_info.go:178-190` scans every object | Large repositories with push-time or LFS scans (upstream: 41× on Chromium); needs newer Git and bitmaps | M |
| P9 | `a1d7920df` pass rev-list revisions on stdin | v17.9.0 | `gitpipe/revision.go:266` passes revisions as arguments | Avoids argument-length failures | S |
| P10 | `3b5f78996`, `574b85309` `receive.unpackLimit=0`, `fetch.unpackLimit=0` | v19.6.0-rc1 | Missing | Adopt only with P3: with the old heuristics every small push becomes a pack and triggers full repacks more often *(inferred)* | S |

Not recommended now: the libp2p yamux backchannel (`8a1b5bf43`, reverted
upstream as default in `1e8f75507`), `diff-pairs` DiffBlobs, UserApplyPatch
without worktrees and `git replay` rebase (Rails does not call those RPCs),
adaptive limiting and the new limiter stack (the fork uses its own gates).

## API surface

### A1: upstream RPCs and fields relevant to GitSkiff features

| Feature area | Upstream additions (first tag) |
| --- | --- |
| Security | `resolved_address` (v15.6.0 / v19.5.0), see X1 |
| File history and browsing | ListCommits `paths` (v18.5.0), `follow` (v19.4.0), `skip` (v17.5.0), pagination cursor (v18.7.0); GetTreeEntries `with_last_commit` (v19.2.0, would replace the separate ListLastCommitsForTree call); GetBlob/TreeEntry `line_range` (unreleased); RawBlame `.git-blame-ignore-revs` (v17.7.0) |
| Diffs | CommitDiff `whitespace_changes` (v15.9.0; replaces the removed bool the fork still uses), `collect_all_paths` (v16.1.0), per-file `lines_added`/`lines_removed` even when a patch is cut (v18.9.0), `max_patch_bytes_for_file_extension` (v15.8.0) — directly relevant to the `diff_settings` limits; FindChangedPaths rename detection and filters (v15.2.0–v18.6.0) |
| Refs | ListRefs pagination (v18.2.0) and filters (v15.9.0–unreleased); FindAllTags semantic-version sort (v15.3.0) |
| Safe concurrent writes | `expected_old_oid` on UserDeleteBranch, UserDeleteTag, UserApplyPatch, UserCherryPick, UserRevert (v15.6.0), UserMergeToRef (v16.2.0); FetchSourceBranch `expected_target_old_oid` (v17.1.0) |
| Commit signing | `sign` on UserCommitFiles (v17.0.0), UserMergeBranch, UserMergeToRef, UserSquash, UserRevert, UserCherryPick (v18.6.0–v18.7.0); ServerSignature (v17.3.0); signer details in GetCommitSignatures (v16.2.0–v18.2.0) |
| LFS and attributes | LFSPointer `file_oid`/`file_size` (v16.10.0); GetFileAttributes (v16.5.0), the replacement for ApplyGitattributes |
| Pull requests | RangeDiff (v16.11.0), GetPatchID (v15.8.0), UserRebaseToRef (v16.2.0) |
| Repository management | RewriteHistory for secret and large-file removal (v16.9.0), RepositoryInfo (v15.11.0), ObjectsSize (v16.2.0), CreateFork `revision` (v16.4.0), OptimizeRepository `strategy` (v15.6.0), bundle-URI generation (v17.0.0), ReadinessCheck (v15.3.0) |
| Search | SearchFilesByContent limits and pathspecs (unreleased) |

### A2: RPCs removed upstream that GitSkiff still calls

| RPC | Removed (commit, tag) | GitSkiff caller | Replacement |
| --- | --- | --- | --- |
| SmartHTTPService.PostUploadPack | `10bed3e86`, v15.9.0 | `golang/git-gate/server/http-gate/gitaly.go:181` (HTTP clone/fetch) | PostUploadPackWithSidechannel (already in the fork proto) |
| SSHService.SSHUploadPack | `fe0b2f617`, v17.8.0 | `golang/git-gate/internal/gitalyssh/upload_pack.go:18`, `server/ssh-gate/gitaly.go:67` (SSH clone/fetch) | SSHUploadPackWithSidechannel (already in the fork proto) |
| RefService.FindAllBranchNames / FindAllTagNames | `8e7b5c484`, `a164256cf`, v16.0.0 | `lib/gitaly_client/ref_service.rb:59,65`, `Repository#branch_names` / `tag_names` | ListRefs |
| CommitService.FindAllCommits | `2c2c1fe85`, v19.4.0 | network graph (`app/git/network/graph.rb:101`) | ListCommits |
| RepositoryService.ApplyGitattributes | `d2aa15bb5`, v17.6.0 | `repo_import.rb:138`, `repo_branches.rb:73` | Gitaly reads attributes at read time; GetFileAttributes |
| RepositoryService.SetConfig | `6cfa8f2da`, v14.4.0 | `receive.denyNonFastForwards` in `app/models/repo.rb:390`, `repo_branches.rb:169` | None upstream; GitSkiff's gates already pass `receive.denyNonFastForwards` per push |
| RepositoryService.RenameRepository | `652a1a2c2`, v16.7.0 | storage migration (`app/services/storages/migrate_base_service.rb:18`) | None |
| GarbageCollect, SetFullPath, Cleanup, RepackFull/Incremental, MidxRepack, WriteCommitGraph, PackRefs, ReduplicateRepository, PackObjectsHook, ClockSynced, DatalossCheck | v15.0–v17.7 | Wrapper only or unused | OptimizeRepository / none |

The two git-gate items matter most: clone and fetch use RPC variants
upstream no longer maintains, while the sidechannel variants already exist
in the fork.

### A3: fork-only RPCs in use

ListSimpleTree (file search, LFS scan), CommitsStats (commit statistics),
GetInfoByShortLog (contributors, insights) and FetchInternal (cross-repository
branch creation) are called by GitSkiff and have no upstream counterpart, so
upstream will never fix them. UserRebaseRemote, UserRewriteCommit,
CommitLines, SnapshotFetch, SetSvnUuidToConfig and the Praefect helpers
have no caller found.

### A4: wire and contract divergences

- **Field numbers collide with upstream** with different meanings in
  FindCommitsRequest (`authors`=13, `query`=18 vs upstream `author`=13,
  `include_referenced_by`=18), CountCommitsRequest, ListConflictFilesRequest,
  ResolveConflictsResponse, UserRebaseConfirmableRequest.Header,
  UserUpdateSubmoduleRequest and CommitStatsResponse. Mixing upstream-built
  stubs with this server misparses silently, so protos must be ported field
  by field with renumbering, never copied.
- **Errors use the legacy embedded strings** (`pre_receive_error`,
  `git_error`, `create_tree_error`, `commit_error`, `resolution_error`) that
  upstream replaced with structured errors in v16.0–v16.5 (`36669f213`,
  `bbe1bd68a`, `f6883fee0`, `6edddfdc1`, `e6357b86c`). The Rails client
  (`lib/gitaly_client/operation_service.rb`) depends on them; adopting
  upstream operations code requires a coordinated Rails change.
- FetchRemote uses the fork-only `check_refs_changed`; upstream has
  `check_tags_changed` / `repo_changed`. CreateRepository uses the fork's
  `initial_branch`; upstream has `default_branch`.

## Operability and upgrade blockers

- **System Git support:** upstream removed `git.bin_path` and
  `git.use_bundled_binaries` (`a84a3ab65`, v18.3.0) and version parsing
  (`c93a46797`, v19.0.0). GitSkiff runs system Git through `bin_path`; this is
  the main reason upstream code cannot be taken wholesale.
- **Shutdown:** `35da133e5` (v19.4.0) cancels pack-objects on shutdown, but
  only affects the pack-objects cache hook, which `gitaly.toml.tmpl` does not
  enable. C7 and C8 are the shutdown risks that apply today.
- **Cgroups:** the template has no `[cgroups]` section, so Git processes run
  without memory or CPU limits on the single node. The fork supports it
  (opt-in).
- **Config removed upstream** that the fork still has: `[[rate_limiting]]`
  (`63b7122a4`, v18.0.0; unused by the template). New opt-in upstream
  config the fork lacks: negotiation timeouts for upload-pack and
  upload-archive, `packobjects_hook_max_proc`, load shedding and adaptive
  limiting, `gitlab.token_file`, signing-key rotation.

## Recommended sequence

1. **cat-file correctness patch set** (C1–C4, then C3/C6): port from upstream
   v17.5.0 `catfile/{request_queue,object_reader,object_info_reader,cache}.go`
   and `gitpipe/catfile_{object,info}.go`, which are close to drop-in
   references apart from module paths, together with their tests.
2. **Small, independent fixes:** S2, X4/S1, S3, C7, C8, C9, X2, X3, X5, P4
   (`core.fsync` first).
3. **SSRF:** X1 together with the Rails `UrlBlocker` change X1b.
4. **Dependency batch:** Go 1.26.x, grpc, x/*, circl, go-crypto; drop the
   unused jwt requirement; confirm trixie Git's patch level.
5. **Performance after (1):** P1, then P1b with a larger cache size; P6, P9;
   measure before and after.
6. **Measured projects:** P3 (housekeeping, then P10), P2 behind a Git
   capability check, P5, P7, P8.
7. **API hygiene before any larger upgrade:** move git-gate to the
   sidechannel upload-pack RPCs, replace FindAllBranchNames/FindAllTagNames
   and FindAllCommits with ListRefs/ListCommits, and decide the future of
   the fork-only RPCs.
8. **Complete the older-range audit:** review v15.1.0..v17.5.0 for the
   subsystems at that vintage (catfile, gitpipe, command, housekeeping,
   stats and the 82 service files listed above). This audit only sampled it.

Each port should follow [the upstream sync workflow](gitaly_upstream_sync.md):
reproduce first, port the minimal change with its upstream test, and record
`Upstream-Commit: <full SHA>`.

## Changes to the first version

- **Baseline.** The first version treated the fork as roughly 15.x with an
  unknown base and scanned only commit titles. The normalised comparison
  places most code at about v17.5, the proto surface at v15.6–v15.10, and
  catfile, gitpipe, command and housekeeping at v15.0–v15.8. The scanner's
  raw blob comparison (`script/gitaly-upstream-audit.py`) undercounts
  matches because module paths and comments differ in almost every file.
- **Shortlist re-verified.**
  - `490dd77291` (tag existence): not needed (see the service layer).
  - `35da133e51` (pack-objects on shutdown): low; only with the
    pack-objects cache enabled.
  - `1bfbf59b78`: listed as "not approved" before; the bug is present
    because the fork's gitpipe predates the upstream design (C4).
  - `d63ecf1380` and `c6897726c1`: confirmed not applicable.
  - `e509649d14` and `a9ccadb740`: still missing, medium-low.
  - The language-statistics group: only `ce98002ca` applies (S3).
  - The multi-process cache, drain and tree-entry commits are performance
    work (P1b, P7), not fixes.
- **New areas.** Security fixes and dependencies, Git compatibility, the
  proto/API surface, the pre-v17.5 catfile and gitpipe defects, and
  operability are covered for the first time.

## Limits

- Not runtime-verified: no fix was reproduced except C6 (the Git 2.54
  reply), and no benchmark was run. Severity ratings are assessments.
- The v15.1.0..v17.5.0 range was sampled, not exhaustively reviewed.
- Advisory IDs for Go modules and Git could not be checked against a
  vulnerability database offline; run `govulncheck ./...` and check the
  Debian security tracker before relying on the dependency table.
- "Called by GitSkiff" was determined by searching `app`, `lib` and
  `golang/*`; dynamic dispatch could hide callers.
