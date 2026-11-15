# Gitaly upstream synchronization status

Last reviewed: **2026-11-15**. The stdout/cancellation follow-up is committed as
`dc127534`; GetBlobs/FindLocalBranches is committed as `6c69d735`. The cache pool,
maintenance and last-modified follow-up is committed as `7caab6d0`. The remaining
branch-list RPCs, raw tree lookup and conditional object-type filtering described
below are included in this commit, as is the final RPC-replacement batch (trash
retention, migrate-layer and gate-limiter cleanup). Production images
have not been rebuilt or deployed.

**The Joplin plan is partially implemented, not complete.** The main correctness
and security backports and selected performance changes are implemented. This
is a selective backport, not equivalence with upstream v19.6 or deployment
and security clearance.

## Reference points

| Item | Current reference |
| --- | --- |
| Source plan | [Joplin synchronization checklist](joplin://x-callback-url/openNote?id=e771ac91c3b949ebb448213247a188bc) |
| Upstream source | `../gitaly` at `ab8f8484fed6f61308d206639773608736ee06d5`, VERSION `19.6.0-rc2` |
| Fork | `golang/gitaly`, module `gitskiff.dev/gitaly/v15`, VERSION `15.202504.1` |
| Backport baseline | GitSkiff `86de1424` |
| Implementation commit | `27a47647ff22133e626f5aacca877484e64966de` |
| Build follow-up | `c9c97f7c`: synchronize git-gate Go minimum and dependencies |
| Command watcher follow-up | `55771d10`: release watchers after explicit Wait |
| Stdout/cancellation follow-up | `dc127534`: close unread stdout and preserve paginated reference listing |
| Runtime compatibility | System Git, minimum 2.47; fork RPC contracts retained |

The original fork has no established single upstream ancestor. The audit found
roughly v17.5-era Git command code, v15-era catfile/housekeeping code and mixed
service code. The version string is a fork identifier. Statements in the old
audit that no v18/v19 fixes were present described the pre-port snapshot.
The upstream SHA above is the review target, not a claim that every preceding
commit has been merged.

## Plan completion review

| Plan stage | Status | Remaining boundary |
| --- | --- | --- |
| 1. catfile/gitpipe correctness | Implemented for the selected patch set | Queue dirtiness, cancellation/ownership, framing and modern responses are covered below; the full older-range audit remains open. |
| 2. Independent fixes | Implemented for the selected fixes | Blob checks, diff escapes, language-cache recovery, cache locks, ticker, stale directories, clone hardening and reference fsync are ported. Structured dangling-ref errors remain deferred. |
| 3. DNS rebinding | Implemented in server and Rails source | Validated addresses are passed to Gitaly and DNS failures are blocked. Deploy the server before the updated client. |
| 4. Dependencies and Git security | Partial | Go 1.26.8 and planned modules are updated, including git-gate. JWT remains indirect. Vulnerability findings and Debian Git patch verification remain open. |
| 5. Cache/traversal performance | Partial | Cross-request reuse, template capacity 32, bounded ListCommits and stdin revisions are implemented. Four idle processes per repository/cache kind and small-object draining are committed in `7caab6d0`. Production-representative benchmarks remain open. |
| 6. Larger optimizations | Partial | GetBlobs copy-buffer reuse and FindLocalBranches single-command retrieval are implemented and benchmarked below. Geometric/cruft/MIDX maintenance, auto pack-refs and last-modified with fallback are committed in `7caab6d0`. FindAllBranches/FindAllRemoteBranches, matched-only tree parsing and conditional object-type filtering are included in this commit; production-scale validation remains open. |
| 7. RPC/client modernization | Implemented for the selected scope | FindAll\* enumeration RPCs, the info/attributes machinery (attr.tree = HEAD), SetConfig/DeleteConfig and the upload-pack sidechannel migration are removed end to end, and the trash-retention `CleanupTrash` RPC with its `Git::TrashCleanupJob` sweep is in place. Not ported by decision: `GetFileAttributes` (C6) and the `SetSvnUuidToConfig` fork RPC stays. |
| 8. Full v15.1..v17.5 audit | Incomplete | That interval was sampled only. |

This review checked the committed changes and current queue/cache, clone,
remote-resolution, protobuf, Rails URL validation, housekeeping and module/config
sources. The original runtime and vulnerability-scan results below come from
the first implementation runs. The command-lifecycle follow-up has separate
fresh verification recorded below; the vulnerability scan was not rerun.

## Implemented changes

| Area | Upstream sources | Adaptation in GitSkiff |
| --- | --- | --- |
| cat-file cache correctness | `4b83e5996`, `21579e114`, `bc8484d4d`, `49ccf030b` | Outstanding requests, active queues and in-progress reads keep a reader dirty. Protocol/I/O errors poison the queue so its process cannot be reused. |
| Cancellation and queue ownership | `bee7ceb4e`, `e263ba26e`, `367265057`, `a4a40d320`, `1bfbf59b7`; v17.5 gitpipe | Reference-count queue ownership across producer/consumer goroutines, flush on cancellation, context-aware info iteration, and avoid holding the object mutex across response I/O. Keep existing ObjectReader/InfoQueue APIs. |
| Request framing | `1cf54f1d4`, `9f9eae92c`, `6ef382568` | Use Git's `-Z` mode for NUL-terminated requests and responses. Support newline paths and reject embedded NUL bytes. GitSkiff's minimum Git 2.47 supports this mode. The standalone newline parser remains for batch-all-objects callers. |
| Modern Git responses | `ebb834bcf`, `20861a440` | Treat `missing`, `submodule`, and `ambiguous` responses as object-not-found and preserve the requested revision. |
| Cache shutdown and eviction | `e509649d1`, `a4bc51405` | Remove entries under the mutex, close processes after unlocking, and close the monitor channel to stop. Also cancel checked-out processes on shutdown and reject late returns to a stopped cache. |
| UserCommitFiles | `fdfb9c464` | UPDATE accepts blobs only, rejecting directory/submodule entries through the existing index-error contract. |
| Language statistics | `ce98002ca` | Recalculate all statistics if the cached commit no longer exists. |
| Diff parsing | `80ae3dbfb` | Decode `\\a` and `\\v` in quoted paths. |
| Timer lifecycle | `a9ccadb74` | Use the upstream timer initialization/reset pattern for Go 1.23 and newer. |
| Abandoned object directories | `a1915d876`, `21471143c` | Find direct `objects/tmp_objdir*` directories older than 72 hours; prune their contents without following symlink entries. Keep the existing seven-day loose-file grace period. |
| Remote HEAD | `77ac5bab2` | Fetch with `remote.<name>.followRemoteHEAD=never`. |
| Reference errors | `9caf5a006`, `ca94f3f61` | Recognize packed-reference file/directory conflicts and the new non-commit/nonexistent-object diagnostics while retaining older formats. |
| Signature parsing | `2b2217ebc` | Require the exact `gpgsig ` field prefix; retain the exported fork API. |
| Path validation | `7ea1ef40f` | Reject absolute and escaping paths in LastCommitForPath; preserve empty path and `/` as repository root. |
| Hook error responses | `02956a039` | Chunk large pre-receive error messages using the existing stream writer and preserve exit status. |
| Repository removal | `ca5da5d9f3` | Release the repository lock before pruning the staged directory, including error paths. |
| Hidden references | `4a789524c` | Hide `refs/tmp/` and `refs/keep-around/` from upload-pack advertisement; keep existing read-only GitSkiff reference namespaces visible. |
| Clone security | `b2412dba1`, `c5ce7f5a3` | Disable file transport, bundle URI discovery and HTTP redirects for URL cloning. Test seeds are served over HTTP from a writable mirror copy. |
| pkt-line lengths | `0e2cdf320` | Parse unsigned four-digit hexadecimal lengths, rejecting signed headers. |
| DNS rebinding | `5735004a2`, `b158ebdc4`, upstream `gitcmd/command_resolve.go` | Add optional, wire-compatible `resolved_address` fields and regenerate Go/Ruby messages. Rails validates all DNS results, fails closed on resolution errors, and passes a validated address. Clone, fetch, remote existence/root-ref queries and mirror push use that address; redirects are disabled. HTTP(S) preserves hostname/SNI via curloptResolve. SSH/git URLs pin the connection address, preserve SSH ports/IPv6 syntax and use HostKeyAlias for hostname-based known-hosts checks. |
| Shared cat-file cache | `d43abbeeb` | Key reuse by repository/object directories and a five-minute generation rather than RPC session. Increase the checked-in template capacity from 4 to 32; leave the developer's generated configuration unchanged. |
| Bounded history traversal | `f030401d4`, `a1d7920df` | Add rev-list max-count for the first non-reverse ListCommits page. Keep token/reverse requests uncapped. Pass validated revisions over stdin and always reap the subprocess. Cancel the local pipeline when ListCommits returns. |
| Git defaults | Upstream command factory | Add reference fsync, a 50 MB big-file threshold, packed/loose reference lock timeouts, and disable automatic maintenance/receive GC. |
| Dependencies and TLS | `b099fb5bc`, `777bc23ad`, upstream go.mod/toolchain | Go/Docker toolchain 1.26.8; gRPC 1.85.0; x/crypto 0.58.0, x/net 0.61.0, x/oauth2 0.37.0, circl 1.6.3 and go-crypto 1.1.6, with the resolved transitive updates. Preserve legacy TLS compatibility using upstream's ALPN-compatible credentials constructor. JWT is no longer a direct dependency; an existing transitive dependency still requires it. |
| Command lifecycle follow-up | `af3ad6db5905137174c6dfb592be4e33d76b27a6` | Release the cancellation-watcher goroutine after explicit Wait completes instead of retaining it until the RPC context is cancelled. Preserve cancellation-driven process-group termination and one-time reaping/accounting. |
| Command stdout and pagination follow-up | `12016efaf99cd593d3dc6b11536cb0e5dc2fe02c`, `065ad266cc5732a7214d97ba85568d7d74465140`, `e016bd1625e737a1f7aa89c63d37f93390d02617`, `899b60ac6345e425512ad863a4924abd743bf9c7` | Close unread stdout instead of draining it in Wait. Close standard streams before signalling on cancellation so readers detect truncated output. Tolerate SIGPIPE from for-each-ref only after successfully sending the requested page, with a live context; retain other failures. Reap the listing process on sender errors too. |
| GetBlobs copy buffers | `5c15530bd8901a38b16300a5a0281429ee19ff46` | Reuse 32 KiB copy buffers across blobs/requests. Preserve limit handling, short-read errors, existing gRPC statuses and object draining after send errors. |
| FindLocalBranches retrieval | `c3b864d2c3d6cdb8b758dbf064154a1ba46d8624`, `a9cffc0054fec3db1baee2baaebcb28c8dbaa696`, framing follow-up `06e02ebccb1260f8542ad8a214ea592efc2e4953` | Adapt the single-for-each-ref design. Use Git's raw/raw:size atoms and length framing, then the existing catfile commit parser, rather than copying upstream's field parser. This preserves NUL-containing messages, original BodySize/truncation, signature handling and legacy response fields. Normal branches need no per-branch cat-file request. Unusual non-commit refs retain the old peeling/error path. |
| FindAll\* RPC removal | `8e7b5c484`, `a164256cf` (FindAllBranchNames/FindAllTagNames, upstream v16.0), `524b55db3` + `2c2c1fe85` (FindAllCommits, upstream v19.4) | Delete the three RPCs end to end: proto entries, Go handlers and tests, and the Ruby client methods. `GitObject::Repository#branch_count` now counts `list_refs(['refs/heads/'])` (same semantics: includes `refs/heads/` symbolic refs, excludes HEAD); `tag_count` had no callers and is gone, as do `RefService#branch_names`/`#tag_names`, `CommitService#find_all_commits`, `GitObject::Commit.find_all`, the dead `app/git/network` graph, and `BranchesQueryService#total`. The hot branch-list path (`Repos::Branches::ListService`) reads the Rails-cache-backed `Repository#branch_names` size instead of issuing a counting RPC. `listRefNames` moves next to its remaining callers in `refnames_containing.go` (List*NamesContainingCommit stay). Go and Ruby stubs regenerated (`make proto`, `script/gitaly-generate-ruby-proto` with grpc-tools 1.85.0). |
| attr.tree replaces info/attributes | `c10249b8a` (attr.tree origin, flag era), `76f2d1aaa`, `22dc5b6aa`, `dbb219a5f` (housekeeping removal, ported verbatim), `d2aa15bb5` | Inject `attr.tree = HEAD` for the whitelisted subcommands (`diff`, `merge`, `merge-tree`, `check-attr`, `worktree`, `archive`, `log`, `format-patch`) in `ExecCommandFactory.AttrTreeConfig` — unconditional, no feature flag. Delete the info/attributes machinery end to end: `ApplyGitattributes` and `GetInfoAttributes` RPCs (proto, handlers, tests, praefect transaction route, protoregistry entries), `syncInfoAttributes` from `ReplicateRepository` (`writeFile` stays for gitconfig), and the Ruby clients (`apply_gitattributes`, `info_attributes`, `copy_gitattributes`, dead `attributes`/`gitattribute`/`attributes_at` and both attribute parsers). `CleanStaleData` removes `info/attributes` (upstream `dbb219a5f`) and prunes `info/attributes.lock`; a one-off `bin/rails gitaly:remove_info_attributes` cleans local storages immediately. Attributes now follow HEAD with no copy step: per-commit reads still win (`check-attr --source` beats the config). Upstream keeps `GetInfoAttributes` in its proto for compatibility; the fork removes it because no side reads attributes via Gitaly anymore. |

| SetConfig / DeleteConfig removal | `6cfa8f2da` (Remove `SetConfig()` RPC), `9c57226c3` (Remove `DeleteConfig()` RPC), both upstream 2021-09 | Catch up with the upstream removal the fork skipped: the only key either side ever wrote was `receive.denyNonFastForwards`. The gates now send `receive.denyNonFastForwards=<true\|false>` as a per-push command-line config (request level beats the gitconfig, so stale on-disk values are inert — this also fixes the pre-existing residue bug where a failed disable left `true` behind and kept rejecting force pushes). Rails drops the `repo.rb` after-update write, `RepoBranches#set_forbid_force_push` keeps only the personal-repo bit clear, the never-populated `set_config:` plumbing (`Repos::CreateService`, `Repository::ImportJob`, `Repository::FetchJob#fetch_repo`) and the `set_config`/`delete_config` Ruby clients are deleted, and the fork drops both RPCs (proto, handlers, tests, praefect transaction routes; `SetSvnUuidToConfig` stays — fork-specific, evaluated separately). `forbid_force_push` reaches the gates through the existing `dnffs` authorize field. A one-off `bin/rails gitaly:unset_deny_non_fast_forwards` clears leftovers from local storages. |
| Upload-pack sidechannel migration | `7d681ebd6` (PostUploadPackWithSidechannel), `a9b6f4a42` (Unavailable on sidechannel errors), `10bed3e86`/`fe0b2f617`/`278146437` (remove the streaming RPCs), `623f0e49e`, `f93ed972e` (drop `GITALY_USE_SIDECHANNEL`), `a80341741` (fork via sidechannel) | Replace the streaming `PostUploadPack`/`SSHUploadPack` RPCs with their sidechannel variants everywhere and delete the old ones, three sides in one change (no gray release): the fork's proto (both requests gain `app_session = 4` for call-link tracing), handlers (the `opennig sidechannel` typo and stale option comments stay verbatim for mergeability), `gitaly-ssh` (always sidechannel, env flag gone), public client (`UploadPackWithSidechannelWithResult` returning `UploadPackResult{ExitCode, PackfileNegotiationStatistics}`, gate-limiter and protoregistry maps, `WithInternalFetchWithSidechannel` inlined into `create_fork`), and git-gate (both gates dial every connection with `client.DialSidechannel` over one `SidechannelRegistry`; http-gate's `postUploadPack` registers a callback that copies the request body to the sidechannel, half-closes and drains the response — retrying once on `Unavailable` while no client bytes flowed (upstream `a9b6f4a42`), mapping `Canceled` to the old silent path — and `transferPack`'s context now follows the client connection so a disconnect cancels the gitaly call; `gitalyssh.UploadPack` keeps its `(code, reqBytes, resBytes, err)` signature via `proxy.CountingReader`/`CountingWriter`, so access logs keep their byte counts). `streamPackBody` remains for receive-pack only. Rails never called the removed RPCs. Go and Ruby stubs regenerated. |
| Trash retention, dead migrate layer, gate rate limiter | Fork-specific (no upstream source; the RPC annotations follow upstream `MAINTENANCE`/`STORAGE` conventions, cf. `backup.proto`) | Three cleanups in one change. **Trash retention**: new storage-scoped `CleanupTrash` RPC removes `<storage>/trash/<hash>_<unix-time>.{del,trans}` entries past the retention window and streams each removed path; entries without a parseable timestamp are logged and left for an operator. Rails runs it daily from the new `Git::TrashCleanupJob` (sidekiq-cron `clean_git_trash`) over every configured storage, with the threshold as the `git_trash_days` system setting (`:retention` section, default `gitskiff.git.trash_retention_days: 30` in settings.yml). `GitObject::Repository#remove` no longer swallows rename errors — a failed move into the trash must surface (and abort the destroy) instead of silently orphaning the git data; the never-called `.trans` variant `remove_by_trans` is gone. **Migrate layer removal**: `Storages::CheckService`, `Storages::MigrateBaseService`, `Storages::MigrateRepoService`, `Storages::MigrateWikiInfoService` and the `legacy_disk_path` helper are deleted — disk paths are id-hashed and never move with the namespace (census: 0 non-hashed rows; `MigrateWikiInfoService` already raised `NoMethodError` on `WikiSpace`), so `Repository::TransferJob` only expires caches and reloads wikis. **Gate rate limiter removal**: the global gate read/write concurrency limiter in gitaly's interceptor chain was dead code — `Limit()` short-circuits whenever the per-repo quota metadata is absent, and nothing had sent it since per-repo quotas were removed — so `gate_limithandler.go`, its server wiring and the `gate_max_write`/`gate_max_read` config keys are deleted rather than ported to the sidechannel path. |
| Audit batch A: clone credentials, stale locks, command error classification | `0ef2a4308` (security), `db79f9379`, `38de5e1a2`, `54c68059e`, `370889cfd` + `ebec60281` (paired), `7f40da33b` | First port batch of the v15.1..v17.5 audit. **Security**: `cloneFromURLCommand` passes the Authorization header via `GIT_CONFIG_KEY/VALUE` environment (`WithConfigEnv`) instead of `-c http.extraHeader=…` on the argv, so URL-import credentials are no longer world-readable via `/proc/<pid>/cmdline`; tests now assert the credentials are absent from the argv and present in the environment. **Stale lock pruning**: `objects/info/alternates.lock` and `objects/pack/multi-pack-index.lock` join the `CleanStaleData` lockfiles list — since `7caab6d0` every geometric repack writes a MIDX, and one crashed write previously failed housekeeping for the repository forever (upstream customer incident); the `withSpecificFile` test table gains an `entryInSubdir` wrapper and the three nested-path lock cases. **Loose object names**: `estimateLooseObjectCount` validates names with a hand-rolled hex check instead of the `LastIndexAny` pattern that accepted `tmp_abc`-style names, deflating spurious repack triggers. **Command error classification** (must stay paired): `Wait()` wraps the wait error with the context error when the process was reaped due to cancellation (`signal: …: context canceled`), and `ExitStatus` uses `errors.As` so wrapped exit errors keep their status retrievable; the fork's `syscall.WaitStatus` core is retained. **stderr log level**: stderr output of a succeeding command (exit 0) is logged at Warn instead of Error, matching the actual outcome. Verification: `go build ./...`, `go test -race` on `internal/command`, `internal/git/housekeeping` (excluding the four documented pre-existing `TestPruneIfNeeded` subtest failures, re-confirmed against the pre-change tree) and the clone-from-URL tests. |
| govulncheck cleanup: pgx v4→v5, git-lfs /v3, aws SDK, Go 1.26.11 | Fork-specific dependency hygiene; module choices follow upstream `v17.5` go.mod (`jackc/pgx/v5 v5.12.0`, `git-lfs/git-lfs/v3 v3.8.1`) | Clears every reachable `govulncheck` finding (gitaly baseline: 20). **pgx/v4 → pgx/v5** in the two users (`datastore/listener.go`, `datastore/glsql/postgres.go` + tests): the `pgx.Conn` API is identical, `StringArray` ports to `pgtype.Text` + `pgtype.NewMap().SQLScanner`, `pgconn` moves to the v5 subpackage. This is the only way to clear GO-2026-5004 / GO-2026-4518 — the pgx/v4 and pgproto3/v2 lines have no fixed versions ("Fixed in: N/A"); the v5 line also supersedes the GO-2024-2606/2605 bumps. **Critical v4→v5 difference caught by the tests**: v5 no longer recognizes `prefer_simple_protocol` as a client-side DSN knob and forwards it to the server as a startup parameter — PostgreSQL rejects the connection (`unrecognized configuration parameter`), so every Praefect connection would have failed in production; the DSN now emits `default_query_exec_mode=simple_protocol` (v5's spelling, same simple-protocol behavior). **git-lfs → git-lfs/v3**: `lfs.DecodeFrom` is API-identical, one import swap in `gitaly-lfs-smudge`; the old unversioned module is frozen at a 2021 pseudo-version and its GO-2025-4038/3390 findings will never be fixed. **aws-sdk**: `service/s3` v1.53.1→v1.97.3 + `eventstream` 1.7.8 (GO-2026-5764). **Transitives**: `klauspost/compress` →v1.20.2 (pulled to a flagged version by git-lfs/v3). **Toolchain**: `go` directive 1.26.11 in all seven modules (gitaly, git-gate, git-hook, git-lfs, auth, common, mcp) clears the 13 stdlib findings (fixed in 1.26.9–1.26.11); `docker/Dockerfile.go-base` GO_VERSION=1.26.11. lfsd also bumps `x/text` →v0.41.0 (two findings); git-hook bumps `x/crypto`/`x/net`/`x/sys`/`x/text` to the current set. Verification: `govulncheck ./...` = **0 reachable in all seven modules** (git-hook scanned natively with the Makefile's `PKG_CONFIG_PATH=_build/deps/libgit2/build` and `-tags "static,system_libgit2"`); `go build ./...` + `go vet` everywhere; the `glsql` package in full (incl. `TestStringArray`/`TestDSN`), listener and `RepositoryStore`/`Assignment` tests green against the local PostgreSQL; `gitaly-lfs-smudge` tests green; `make build` in gitaly, git-gate, git-lfs, git-hook. |
| Error contracts: RefExists dangling refs, UserCommitFiles access check, UserCherryPick CAS mismatch | `77a22b9c7` (RefExists dangling), `318c1c859` (UserCommitFiles access check), `80d04e7de` (UserCherryPick mismatch) | Three structured-error contracts ported with Rails lockstep. **RefExists** (`77a22b9c7`): a reference that exists but points to a missing object now returns `FAILED_PRECONDITION` with a `RefExistsError{unresolvable_reference}` detail (new `ReferenceUnresolvableError` message in `errors.proto`, oneof in `ref.proto`) instead of an opaque `INTERNAL: exit status 128`. Detection is the exit code 128 from `show-ref --verify` confirmed by `ResolveRevision` + `ReadObjectInfo` (`localrepo.InvalidObjectError`); anything not conclusively a dangling ref keeps surfacing as INTERNAL, and the handler moves from the raw command factory to `localrepo.Repo.Exec`. Rails: `RefService#ref_exists?` rescues `GRPC::FailedPrecondition`, decodes the detail (same `decode_detailed_error` idiom as the operation client, copied into the class) and raises the new `GitObject::Repository::DanglingReferenceError`; other FailedPreconditions re-raise. **UserCommitFiles** (`318c1c859`): a `/internal/allowed` rejection (`hook.NotAllowedError`) maps to `PERMISSION_DENIED` with a `UserCommitFilesError{access_check}` detail carrying message/user/protocol/changes, matching the UserMergeBranch/UserCreateTag pattern; Rails `OperationService#user_commit_files` rescues `GRPC::PermissionDenied` and raises `GitObject::PreReceiveError.new(fallback_message:)`. That keyword required porting upstream's `PreReceiveError#initialize(message, fallback_message:)` — the fork's class accepted only a positional message while two existing call sites (`user_update_submodule`, `user_rebase_remote`) already passed `fallback_message:`, so those paths raised `ArgumentError` before this fix. **UserCherryPick** (`80d04e7de`): losing the compare-and-swap on the branch tip (`git/updateref.MismatchingStateError`) is `FAILED_PRECONDITION`, not INTERNAL; no Rails change (the cherry-pick/revert client has no rescue and no code rescues `GRPC::Internal`) and no test port — upstream only retargeted an expectation in a race test the fork doesn't carry. Tests: `TestRefExists_danglingReference` (loose + packed refs/keep-around cases, full status-proto comparison via `testhelper.RequireGrpcError`) and `TestUserCommitFiles_accessCheck` (disallowed + failing allowed-callback through the mock hook manager) are new and green; the whole `TestUserCommitFiles*`/`TestUserCherryPick*` families green (`-vet=off`: two pre-existing printf findings in `tags.go`/`branches_test.go` fail the package's default test-vet, confirmed on the pre-change tree). Go and Ruby stubs regenerated (`make proto`, `script/gitaly-generate-ruby-proto`); `make build` rebuilt the binaries. |
| Error contracts: DeleteRefs structured errors | `ae7289155` (base), `236406e61` (locked→Aborted), `f6d0f260b` (packed-refs locked→Aborted), `9ac19eed1` (file-directory conflict→FailedPrecondition); Rails pairing `4b41b57abf3` | DeleteRefs leaves the legacy in-band `GitError` contract: every failure is now a real gRPC error with a proto detail. Handler: refnames failing `git.ValidateRevision` → `InvalidArgument` + `DeleteRefsError{invalid_format}`; `Prepare()` maps `updateref.FileDirectoryConflictError` → `FailedPrecondition` + new `DeleteRefsError{reference_conflict}` detail (`ReferenceConflictError` message added to `errors.proto`, oneof field 3 in `ref.proto`, numbered and worded as upstream), `AlreadyLockedError`/`ErrPackedRefsLocked` → `Aborted` + `references_locked` (the locked ref is named; the packed-refs lock covers the whole file so no ref is reported), anything else → `Internal`; `Delete()`/`Commit()` failures are `Internal` too (dropping the old TODO). The fork already carried `UpdateReferences` with the same contract and `DeleteRefsError` fields 1–2, so the proto delta was exactly `9ac19eed1`'s. Not ported, deliberately: upstream's `DeleteRefsStructuredErrors` feature flag (fork style is unconditional), `updateref.WithNoDeref()` (`edcba3a90`, separate commit) and the `Preparing`/`Prepared` two-phase vote reordering — the fork keeps its vote phases (`Prepared` after Prepare, `Committed` after Commit). Rails lockstep mirrors `4b41b57abf3` + master end-state: `GitObject::InvalidRefFormatError`/`ReferencesLockedError` (< `BaseError`) and a kwargs `GitObject::ReferenceConflictError` in `git_object.rb`; `RefService#delete_refs` rescues `GRPC::BadStatus`, decodes via the class-local `decode_detailed_error` (from the RefExists batch) and raises the typed errors, keeping the in-band `git_error` raise like upstream; call sites are untouched (upstream's pairing commit touched none — the typed errors bubble past `wrapped_gitaly_errors` since they are not GRPC errors). Tests: `TestDeleteRefs_invalidRefFormat` rewritten to the full status-proto expectation; new `TestDeleteRefs_refLocked`, `TestDeleteRefs_packedRefsLocked` (both `Aborted` "cannot lock references" — the fork has no aborted-message-rewriting interceptor, so unlike upstream's test the message is not replaced) and `TestDeleteRefs_referenceConflict` (`FailedPrecondition` + detail + the all-or-nothing guarantee that the blocking ref survives). Fork adaptations: no `ToInterceptedMetadata`/`WithInterceptedMetadataItems` (fork lacks those helpers — `RequireGrpcError` compares status protos incl. details, metadata never reaches the wire), `gittest.FilesOrReftables` kept (fork has it), final refs asserted via `localrepo.GetReferences(ctx, pattern)`. Whole `TestDeleteRefs*` family green; the ref package's two pre-existing failures (`TestFindLocalBranchesPaginationWithIncorrectToken`, `TestGetTagSignatures`) re-confirmed on the pre-change tree. Stubs regenerated; `make build` rebuilt the binaries. | `v17.5` go.mod (`jackc/pgx/v5 v5.12.0`, `git-lfs/git-lfs/v3 v3.8.1`) | Clears every reachable `govulncheck` finding (gitaly baseline: 20). **pgx/v4 → pgx/v5** in the two users (`datastore/listener.go`, `datastore/glsql/postgres.go` + tests): the `pgx.Conn` API is identical, `StringArray` ports to `pgtype.Text` + `pgtype.NewMap().SQLScanner`, `pgconn` moves to the v5 subpackage. This is the only way to clear GO-2026-5004 / GO-2026-4518 — the pgx/v4 and pgproto3/v2 lines have no fixed versions ("Fixed in: N/A"); the v5 line also supersedes the GO-2024-2606/2605 bumps. **Critical v4→v5 difference caught by the tests**: v5 no longer recognizes `prefer_simple_protocol` as a client-side DSN knob and forwards it to the server as a startup parameter — PostgreSQL rejects the connection (`unrecognized configuration parameter`), so every Praefect connection would have failed in production; the DSN now emits `default_query_exec_mode=simple_protocol` (v5's spelling, same simple-protocol behavior). **git-lfs → git-lfs/v3**: `lfs.DecodeFrom` is API-identical, one import swap in `gitaly-lfs-smudge`; the old unversioned module is frozen at a 2021 pseudo-version and its GO-2025-4038/3390 findings will never be fixed. **aws-sdk**: `service/s3` v1.53.1→v1.97.3 + `eventstream` 1.7.8 (GO-2026-5764). **Transitives**: `klauspost/compress` →v1.20.2 (pulled to a flagged version by git-lfs/v3). **Toolchain**: `go` directive 1.26.11 in all seven modules (gitaly, git-gate, git-hook, git-lfs, auth, common, mcp) clears the 13 stdlib findings (fixed in 1.26.9–1.26.11); `docker/Dockerfile.go-base` GO_VERSION=1.26.11. lfsd also bumps `x/text` →v0.41.0 (two findings); git-hook bumps `x/crypto`/`x/net`/`x/sys`/`x/text` to the current set. Verification: `govulncheck ./...` = **0 reachable in all seven modules** (git-hook scanned natively with the Makefile's `PKG_CONFIG_PATH=_build/deps/libgit2/build` and `-tags "static,system_libgit2"`); `go build ./...` + `go vet` everywhere; the `glsql` package in full (incl. `TestStringArray`/`TestDSN`), listener and `RepositoryStore`/`Assignment` tests green against the local PostgreSQL; `gitaly-lfs-smudge` tests green; `make build` in gitaly, git-gate, git-lfs, git-hook. |
| Correctness batch: GetTreeEntries pagination token, FindChangedPaths root commit, fsck output, CreateFork fsck, FindTag/FindBranch codes | `1ab723e39` (token carries tree OID, same-tree pinning), `e23a98450` (`--root` for FindChangedPaths), `b5d0d0415` (fork-creation fetch.fsckObjects=false), `798a57d8e` (FindTag NotFound), `0eab2fafa` (FindBranch ambiguous→InvalidArgument), `aa9f210c7` (fsck single output buffer); dropped `d3ed5e824` (fsck symlink ignore) | **GetTreeEntries**: the page token is now a Base64-encoded JSON `{file_name, tree_oid}` (`encodePageToken`/`decodePageToken`); the OID continues to name the last entry's path while the tree OID pins paginated requests to the tree the first page was served from — a token carrying a tree OID overrides the listing revision, so pagination continues in the same tree even if the reference moved between requests (both the recursive `lstree` and flat `catfile` paths resolve `listingRevision+"^{tree}"` first). Raw-OID tokens are still accepted via the legacy fallback so in-flight pagination survives the rollout; the "could not find starting OID" error message and `TestGetTreeEntries_unsuccessful` stay. Not ported: upstream's `localrepo.ReadTree`-based rewrite (fork keeps its catfile architecture). Tests: the three literal cursor expectations in `TestGetTreeEntries_successful` now use a `cursorFor(t, entry, rootOid)` helper; legacy-OID pageToken inputs unchanged (fallback coverage); new `TestGetTreeEntries_pageTokenPinsTree` (upstream's concurrent-commit regression, fresh repo, first page limit 2 → move `main` → second page returns the OLD tree's entries). **FindChangedPaths**: `--root` added after `--no-commit-id` so the initial commit reports its paths as additions; new `TestFindChangedPathsRequest_initialCommit`. **CreateFork**: the internal clone sets `fetch.fsckObjects=false` (the fork's `clone` command description already carries `fetchFsckConfiguration()`; without the override a retroactively tightened check would make forking existing repositories impossible). **FindTag**: missing tag → `structerr.NewNotFound("no tag found")` instead of Internal (error-budget fix), new `TestNotFoundFindTagRequest`. **FindBranch**: `git.ErrReferenceAmbiguous` → `InvalidArgument` "target reference is ambiguous: %w"; `TestFailedFindBranchRequest` gains an ambiguous-branch case and new `TestFindBranch_ambiguousReference` asserts the full message (branch name `ambiguous-*` — the seed's `b*` space collides with `before-create-delete-modify-move`). **Fsck RPC**: one `strings.Builder` for stdout+stderr preserves interleaving. **Dropped, deliberately** — `d3ed5e824` (`fsck.symlinkPointsToGitDir=ignore`): the vulnerable window is Git 2.42.2/2.43.4/2.44.1/2.45.1–2, the fork's minimum is 2.47.0, and upstream itself removed the workaround in `b6b1b4870`; on modern Git the config is not merely an unknown-key warning but makes `git fsck` fatal (`Unhandled message id: symlinkpointstogitdir`, verified empirically). **Housekeeping comment fix** (no behavior change): `pruneIfNeeded`'s comments claimed a two-week grace period while the code counts loose objects older than a day and prunes with `--expire 8.hours.ago` (the 8h value came with the initial fork import) — comments now state 8 hours / one day. Verification: `go build ./...`; commit/diff/ref/repository/housekeeping packages race-tested — every failure re-confirmed on the pre-change tree (commit: `TestListCommits` topo/date order + `TestSuccessfulListCommitsByRefNameRequest`; diff: `TestSuccessfulCommitDiffRequestWithIgnoreWhitespaceChange`; ref: `TestFindLocalBranchesPaginationWithIncorrectToken`, `TestGetTagSignatures`; repository: `TestCreateRepositoryFromURL_successful`, `TestCreateRepositoryFromSnapshot_success`, `TestFetchRemoteOverHTTP`, `TestFetchRemote_force`, `TestFetchInternal_force`, `TestRepositorySize_*` (2), `TestGarbageCollectDeletesPackedRefs*` (2); housekeeping: `TestPruneIfNeeded`). No proto change, no Rails change. Binaries rebuilt. |
| Commit-graph vs prune: rewrite the chain after pruning | `8e372baf6` (graph write after prune), `83802e116` (`--split=replace` when pruned), `e972e73d0` (PruneUnreachableObjects rewrites), `0920b15a0` (GC rewrites) | Pruning unreachable objects can leave the commit-graph chain referring to commits that no longer exist — `git-fsck(1)` reports the graph as inconsistent and parsing those commits fails directly. `housekeeping.WriteCommitGraph` now takes a `WriteCommitGraphConfig{ReplaceChain bool}` (`--split=replace` also stays forced by the pre-existing missing-bloom-filters detection); all three call sites updated: the `WriteCommitGraph` RPC and `RepackObjects` keep the bloom-driven default, while **GarbageCollect** (upstream `0920b15a0`) and **PruneUnreachableObjects** (upstream `e972e73d0`) rewrite the whole chain after pruning. **OptimizeRepository** (upstream `8e372baf6`+`83802e116` combined): the fork's step order stays repack→prune→pack-refs (its graph write lives inside `RepackObjects`, unlike upstream's later separate step), so the port adds a post-pack-refs `WriteCommitGraph(ReplaceChain: true)` whenever `pruneIfNeeded` pruned, emitting the upstream `written_commit_graph_full` optimization key. Tests: new `TestPruneUnreachableObjects/repository_with_commit-graph` (verified it fails with "Could not read <oid>" before the fix) and `TestGarbageCollectCommitGraphsWithPrunedObjects` (asserts the broken chain pre-RPC, verifies clean post-RPC); `TestOptimizeRepository/old_loose_objects_get_pruned` gains the `written_commit_graph_full` metric line. **Lockstep test semantics change** (upstream's own version of this test): `TestGarbageCollectDeletesFileLocks` now expects GarbageCollect to ERROR with "Another git process seems to be running in this repository" when a fresh `commit-graph-chain.lock` exists — with `ReplaceChain: true` the rewrite always takes the chain lock, so GC must fail while a concurrent process holds it (upstream's `gc_test.go` documented exactly this); stale locks (>15 min) are still removed by `CleanStaleData` first and those cases keep passing. Verification: housekeeping package green except the pre-existing `TestPruneIfNeeded`; the repository package's failure set is exactly the pre-existing baseline of nine; both new tests proven to fail on the unfixed handler via `git stash`. No proto change, no Rails change. Binaries rebuilt. |
| pack-*.keep cleanup: stale packfile locks left by interrupted fetches/pushes | `7562da2cf` | `git-receive-pack(1)` and `git-fetch-pack(1)` write a `.keep` file next to each incoming packfile so a concurrent GC cannot delete it before the refs point to its objects; a Git race on signals can leave the lock behind, and since Git never touches a pack with a `.keep` file the packs accumulate forever. `CleanStaleData` gains a `packfilelocks` finder (upstream's `findStalePackFileLocks`, unexported to match the fork): glob `objects/pack/pack-*.keep`, apply a 7-day grace period (`packFileLockGracePeriod`), and delete only locks whose contents start with `receive-pack ` or `fetch-pack ` — the message Git writes into them — so manual admin `.keep` files survive. The fork's other `.keep` touchpoints are read-only (quarantine and object-pool copy-ordering by `packCopyPriority`/`objectPriority`; `commit_files.go`'s `.keep` placeholder lives in the worktree, not `objects/pack`), so nothing else needs the grace period. Checked upstream master since `7562da2cf`: only renames/exports of the same logic (`eed18540d`'s configurable-jobs refactor deliberately stays out of this fork); the grace period is unchanged at HEAD. Tests: the fork's positional entry DSL gains a `contents` field (`fWithData`) since the writer-identification message is the core of the fix; five upstream cases ported into `TestRepositoryManager_CleanStaleData` (recent unattributed/receive-pack kept, stale manual kept, stale receive-pack/fetch-pack deleted with `packfilelocks` metric 1); `cleanStaleDataMetrics` and its exact-family comparison gain the new label like every other finder. Verification: `go build ./...`; housekeeping race-tested — only the four documented pre-existing `TestPruneIfNeeded` subtests fail, all `TestRepositoryManager_CleanStaleData*` green. No proto change, no Rails change. Binaries rebuilt. |
| Hook-execution synchronization vote (`SYNCHRONIZED_PHASE`) | `09cbc1d93` (phase enum), `38e01406b` (`synchronizeHookExecution` behind flag), `07fb2d1b6` (flag removed — end state ported unconditionally, fork style) | Hooks run only on the primary node, so secondaries forge ahead and lock references while the primary is still executing the hook — widening the locks' critical section and causing contention, gravely so for deletions which take the global `packed-refs` lock and block all concurrent deletions. The hook manager gains `synchronizeHookExecution` (upstream `38e01406b`): a `voting.Synchronized` vote on `VoteFromData("synchronize <hook> hook")` cast through `runWithTransaction` before `PreReceiveHook`, `UpdateHook` and `PostReceiveHook` return on the primary, so secondaries only reach the lock phase after the primary finished the hook. Proto: `SYNCHRONIZED_PHASE = 3` added after `COMMITTED_PHASE` (upstream also grew `PREPARING_PHASE = 4` later — deliberately not ported; the fork has no preparing-vote path); Go and Ruby stubs regenerated (`make proto`, `script/gitaly-generate-ruby-proto`). `voting.Synchronized` joins the phase constants and `ToProto`; the `panic` in `ToProto`'s default branch is fixed from `%q` to `%d` to match upstream (the pre-existing vet failure surfaced by the test build). Vote semantics: primary + hook success → sync vote; primary + failure (rejected by the allowed check, counter mismatch, nonzero hook exit) → no vote, the early return and `stopTransaction` path stay untouched; secondary → always votes. **No praefect changes**: the fork's transaction server ignores the phase field (its rounds are vote-count driven), so `Phase` only needs to survive `PoolManager.Vote` → `ToProto`. **Post-receive end state**: upstream later removed the post-receive sync vote in `eebf92123` (replaced by a `waitForPraefectSignal` registry/backchannel subsystem) — deliberately not ported, out of this batch's scope; the port matches the `38e01406b`+`07fb2d1b6` state. Vote-count arithmetic (empirically confirmed through the real `gitaly-hooks` chain — the three sync-vote SHA1s equal `sha1("synchronize <hook> hook")`): one update-with-hooks pass = 3 sync votes + Prepared + Committed = 5. Tests: both hook testhelpers gain a `synchronizedVote(hook)` helper; `TestPrereceive_customHooks`/`TestUpdateHook`/`TestPostReceiveHook` switch to a `TrackingManager` with explicit `expectedVotes` per case (primary/secondary success cases expect the sync vote, failure cases expect none); `TestPreReceiveHook_Primary` gains a first "primary votes on success" case and `TestHooksMissingStdin` asserts the post-receive sync vote via an injected `TrackingManager`; `TestPoolManager_Vote` gains the "successful synchronized vote" case asserting `SYNCHRONIZED_PHASE` on the wire; transactional vote counts updated — `TestUserCreateBranchWithTransaction` and `TestUserDeleteBranch` 2→5, `TestUserCreateTagWithTransaction` 2→5, both rebase transactional cases 2→5 in `rebase_confirmable_test.go` and `rebase_remote_test.go`, `TestUserApplyPatch` 12→15. The dead `testReceivePackTransactional` in `ssh/receive_pack_test.go` (no callers) keeps its stale counts untouched. Verification: `go build ./...`; hook, service/hook, service/ssh, transaction, voting, objectpool and reputil packages race-tested green; operations at exactly its seven pre-existing failures (stable-ID `null byte` family, re-confirmed on the pre-change tree); localrepo identical to its seven pre-existing failures; ref (2) and repository (9) at their documented baselines — zero new failures. Binaries rebuilt. |

The module path, custom RPCs, Hook/authentication integration, system-Git version
support, and existing protobuf field numbers are retained. New fields use unused
numbers: Remote=6, CreateRepositoryFromURLRequest=6,
FindRemoteRootRefRequest=6, FindRemoteRepositoryRequest=3, and the nested
UpdateRemoteMirrorRequest.Remote=4. Roll out the updated Gitaly server before the
Rails client: an older server ignores these fields and cannot enforce DNS pinning.

`golang/git-gate` imports this module through a local replacement and must also
declare Go 1.26.11. Keeping the minimum versions in sync lets a Go 1.26.2 launcher
with `GOTOOLCHAIN=auto` select the required toolchain before loading dependencies.
Run `go mod tidy` in git-gate after Gitaly dependency upgrades to synchronize its
module graph and checksums as well.

## Verification

### Trash retention, migrate-layer and gate-limiter cleanup (2026-11-15)

- `go test -race ./internal/gitaly/service/repository/ -run TestCleanupTrash`:
  three tests, all green — expired `.del`/`.trans` entries removed and
  streamed, fresh and unparseable entries left in place, missing trash
  directory is a clean empty stream, and the validation table (empty
  storage name / negative retention / unknown storage → `InvalidArgument`)
  follows the upstream server-streaming assertion pattern (error surfaces
  on `Recv()`, not the initial call).
- `go test -race` on the full changed set — `service/repository`,
  `server`, `config`: `server` and `config` pass outright;
  `service/repository` shows only the 8 environment failures already
  documented for the attr.tree/SetConfig batches (BSD `du --exclude`,
  homebrew fetch, snapshot, packed-refs mtime) — the same list, no new
  failure. `make build` and `make -C golang/git-gate` both succeed; the
  test stack boots gitaly from the trimmed `gitaly.toml.tmpl` (no
  `gate_max_*` keys) without validation errors.
- New `CleanupJobsTest#test_trash_cleanup_removes_only_expired_entries`
  (settings stage, same suite as the other retention jobs): writes three
  entries into the stack storage's `trash/`, runs `Git::TrashCleanupJob`
  end to end through the integration gitaly, asserts only the expired one
  is gone. Suite: 7 runs, 39 assertions, 0 failures.
- Unit level: `test/models/system_setting_test.rb` (registry validation
  of the new `git_trash_days` field) and
  `test/unit/sidekiq_cron_config_test.rb` (the `clean_git_trash` entry)
  pass; `i18n-tasks normalize` applied and both locales carry the field
  label.
- `bin/test test/integration/repos/transfer_import_test.rb` (transfer +
  destroy + import coverage for the `TransferJob`/`remove` changes):
  the 3 failures are byte-identical to the commit-3 baseline list — the
  redirect expectation is stale since `53205449` (the controller now
  redirects to the namespace repo list) and the two remote-import
  failures pre-date the whole plan. No new failure.
- Repo-wide greps find no remaining references to the deleted services,
  `legacy_disk_path`, `remove_by_trans`, `gate_max_*`, `GateLimiter` or
  `configureGateMaxConcurrent` (the upstream `limithandler.LimiterMiddleware`
  per-RPC concurrency limiter is unrelated and stays).
- Full-suite comparison, the whole 5-commit plan vs the pre-plan baseline
  (`2f7bd802`, detached checkout + rebuilt Go binaries): both fail the same
  lanes with byte-identical failure lists except two additions at HEAD —
  `post_receive_test.rb:163` (branch-creation event delivered 3× instead of
  1×) and `accounts/public_pages_test.rb:120` (one extra `Event` row). Both
  files pass cleanly in isolation at HEAD (16 runs, 0 failures), i.e. they
  are order-dependent flakes of the same pre-existing `Branch.modify!`
  state-poisoning cascade (the git lane also gained the 7 sidechannel
  transport cases between the runs, shifting lane composition). Baseline
  totals: 12 failures / 29 errors; HEAD: 13 / 29. The cascade — 28 errors
  across http_push_pull/ssh/lfs/push_rules/gpg/large_transfer, plus
  downstream data-dependent failures in pulls/code/misc — is untouched by
  the plan and predates it.

### Upload-pack sidechannel migration (2026-11-14)

- `go test -race` on the fork's changed packages: `service/ssh` (rewritten
  upload-pack tests plus the moved `requireFailedSSHStream` in
  `upload_archive_test.go`), `cmd/gitaly-ssh`, `service/smarthttp`
  (`TestServer_Post*` all pass; only the two receive-pack hook failures
  pre-dating this work remain), `service/repository` (`TestCreateFork`
  passes — internal fetch goes through the sidechannel), `git/gitcmd`,
  `client`, `grpc/protoregistry`, `grpc/sidechannel`, `grpc/backchannel`
  (benchmark vehicle moved to `SSHReceivePack`) and
  `grpc/middleware/limithandler` are green. `internal/praefect` shows only
  its usual `PGHOST` environment aborts, and every failing test also fails
  on the stashed baseline.
- git-gate: `make` builds both servers, `go vet` is clean on all changed
  packages, `make test` passes (`TestGitConfigOptions` included — pushes
  are untouched).
- New `test/integration/git/transport_features_test.rb` (git lane, seven
  cases, never pushes so the known post-receive errors cannot leak in):
  protocol v0/v1/v2 clone + follow-up fetch, `--depth=1` then
  `--unshallow`, `--shallow-since`, `--filter=blob:none` with a lazy blob
  fetch, a hand-gzip-compressed raw upload-pack request
  (`Content-Encoding: gzip` against the gate), an aborted mid-request
  client (gate stays healthy; gitaly logs `code = Canceled … spawning
  upload-pack: context canceled` — the client context now reaches the git
  process), and SSH `--depth`/`--unshallow`. 9 runs (with
  `integration/nginx/large_transfer_test.rb`), 62 assertions, 0 failures.
- gitaly's integration log confirms every fetch went through
  `PostUploadPackWithSidechannel` / `SSHUploadPackWithSidechannel` (unary)
  with `grpc.request.AppSession` populated; receive-pack and info/refs
  stayed on their streaming RPCs.
- Stash-baseline comparison of the git lane
  (`http_push_pull`, `ssh`, `post_receive`): byte-identical failure lists
  (the known 14 `Branch.modify!` post-receive errors) before and after the
  change.
- Throughput: the 120 MiB random pack of `large_transfer_test` clones in
  3.21 s through nginx → http-gate → sidechannel → gitaly (≈ 39 MB/s on
  the container loopback), access log `ResBytes = 125,877,969`. The push
  (unchanged streaming receive-pack path) measured 3.40 s on the baseline
  build and 3.88 s on the changed build — same code, i.e. the run-to-run
  noise band; the sidechannel clone sits inside it.

### SetConfig / DeleteConfig removal (2026-11-14)

- `go test -race ./internal/gitaly/service/repository/` shows only the 8
  environment failures already documented for the attr.tree change (BSD
  `du --exclude`, packed-refs mtime, homebrew fetch/snapshot); the retained
  `TestGetConfig` passes. `internal/praefect` cannot run locally (its tests
  need a `PGHOST`-addressed PostgreSQL); the package builds and the change
  there is two route-map deletions.
- New `TestGitConfigOptions` in both gates asserts the D1 contract: pushes
  always carry `receive.denyNonFastForwards=false|true` (plus the push-only
  hidden refs), pulls never do.
- End-to-end §5.4 matrix via a throwaway integration test (registered in the
  git lane for the run, then deleted): with `forbid_force_push` on, a normal
  HTTP push succeeds while force pushes rewriting published history are
  rejected over both HTTP and SSH; with the flag off and a hand-planted
  `receive.denyNonFastForwards = true` left in the on-disk gitconfig, the
  force push succeeds and the remote advances — the per-request `=false`
  overrides the residue. 18 assertions, 0 failures.
- `bin/test test/integration/git/http_push_pull_test.rb
  test/integration/git/ssh_test.rb test/integration/repos/transfer_import_test.rb`
  produces the byte-identical 17-case failure list before and after the
  change (stash → rebuild → rerun), all pre-dating this work.
- `bin/rails gitaly:unset_deny_non_fast_forwards` cleans a scratch storage
  (unsets the key, second run reports 0) and found 0 leftovers on the local
  development storage.
- Repo-wide greps find no remaining references to `set_config`,
  `delete_config`, `SetConfig` or `DeleteConfig` in app/, lib/, config/ or
  test/ (the fork's internal `localrepo.Repo.SetConfig` helper and the
  fork-specific `SetSvnUuidToConfig` RPC are unrelated and stay).

### attr.tree replaces info/attributes (2026-11-14)

- `go build ./...` passes for the fork; git-gate builds against the updated
  module (git-hook's libgit2/pkg-config failure is the usual local cgo
  environment issue, unrelated). `go vet` is clean on all changed packages.
- `go test -race` on `internal/git/gitcmd` (new
  `TestExecCommandFactory_addAttrTree`), `internal/git/housekeeping` (new
  `TestRepositoryManager_CleanStaleData_infoattributes`; `TestPruneIfNeeded`
  fails identically on unmodified HEAD), `internal/grpc/protoregistry`,
  `internal/gitaly/server`, `internal/gitaly/service/repository`
  (`TestReplicateRepository*` updated for the removed attributes sync) shows
  only failures reproduced on the baseline. The repository package
  previously could not even run under `go test` (13 printf-vet errors in its
  test files); fixing them surfaced 8 environment failures (BSD `du
  --exclude`, packed-refs mtime handling, homebrew fetch/snapshot behavior)
  that reproduce identically on HEAD with `-vet=off`. `internal/gitaly/service/diff`
  (`TestSuccessfulCommitDiffRequestWithIgnoreWhitespaceChange`) and
  `internal/gitaly/service/operations` (7 tag/branch tests) likewise fail
  identically with and without this change.
- Behavior spot-check of `-c attr.tree=HEAD` in a bare repository on Homebrew
  Git 2.51.1 and Apple Git 2.54.0: `check-attr` resolves
  `unspecified → union`; `diff` applies `-diff` (text → "Binary files
  differ"); `check-attr --source=<rev>` still overrides the config (per-commit
  linguist reads unchanged — Gitaly always passes `--source`);
  `merge-tree` merges the union driver case cleanly (modern Git loads
  attributes from the merged trees on its own); `archive` reads
  `.gitattributes` from the exported tree natively, so `export-ignore` works
  regardless. Dropping a rule in a new HEAD commit flips the diff output on
  the very next command, and switching HEAD between branches switches rule
  sets immediately — no copy or sync step in between.
- `bin/test test/integration/git/http_push_pull_test.rb
  test/integration/git/ssh_test.rb test/integration/repos/transfer_import_test.rb`
  produces the byte-identical 17-case failure list before and after the
  change (verified by stash → rebuild → rerun), all pre-dating this work.
- Repo-wide greps find no remaining references to `ApplyGitattributes`,
  `GetInfoAttributes`, `copy_gitattributes`, `info_attributes`,
  `AttributesParser`, `attributes_at` or `gitattribute` in app/, lib/,
  config/ or test/.
- `bin/rails gitaly:remove_info_attributes` removed the two legacy
  `info/attributes` files from the local development storage (repos, none in
  wikis) and is idempotent.

### FindAll\* old-RPC removal (2026-11-14)

- `go build ./...` and `go vet` pass for the fork. `go test -race` on the four
  changed packages (`internal/gitaly/service/ref`, `internal/gitaly/service/commit`,
  `internal/grpc/protoregistry`, `internal/grpc/middleware/commandstatshandler`)
  shows only failures also reproduced on unmodified HEAD (git-ordering dependent
  `TestListCommits`, `TestSuccessfulListCommitsByRefNameRequest`,
  `TestFindLocalBranchesPaginationWithIncorrectToken`, `TestGetTagSignatures`);
  the removed RPCs' tests and every ref/commit listing test pass.
- Repo-wide greps find no remaining references to `find_all_branch_names`,
  `find_all_tag_names`, `find_all_commits`, `FindAllBranchNames`, `FindAllTagNames`,
  `FindAllCommits`, `tag_count`, `Network::` or `Commit.find_all`.
- Test-repos fixtures must be pre-cloned with `make prepare-test-repos` in a clean
  shell; the hermetic test env (`GIT_CONFIG_GLOBAL=/`, `GIT_DIR=/dev/null`) leaks
  into auto-invoked `make` children and always fails.
- The commandstats stream-interceptor test now exercises `ListRefs`.
- `bin/test test/integration/git/http_push_pull_test.rb` fails the same cases as
  unmodified HEAD (13 vs 14 of the same set; `http_push_pull_test.rb:65` flips
  with test order). The local HEAD baseline is currently broken: 28
  `Branch.modify!` RecordNotFound errors in `main/git` reproduce identically with
  and without this change (pre-dating it; see `56160232`/`54a9e2fb` suspects) and
  need separate investigation. Lane totals with the change: 9 failures/29 errors
  vs baseline 8/29 — the one-case delta is order-dependent flake.
- Two incidental repairs ride along: explicit `"%s"` formats in
  `pack_refs_test.go` (new Go printf-vet) and removal of the now-dead
  `containsRef` test helper.

### Remaining branch RPCs, raw trees and object filters (2026-11-14)

- **FindAllBranches / FindAllRemoteBranches:** share FindLocalBranches' single
  `for-each-ref` raw/raw:size reader. Preserve name order, merged-only and explicit
  merged-branch patterns, remote prefixes and protobuf fields. Length framing and
  the existing commit parser preserve binary/NUL/non-UTF8 messages, signatures,
  original BodySize and message truncation. Unusual non-commit refs still use the
  existing peeling/error path. Remove the unused per-reference writer helpers.
  This extends the adaptation of upstream
  `c3b864d2c3d6cdb8b758dbf064154a1ba46d8624` without replacing fork RPC contracts.
- **TreeEntryFinder:** cache raw tree bytes instead of protobufs for every entry.
  The first lookup scans entry boundaries and constructs only the matching
  TreeEntry. A second lookup builds a name-to-offset index for subsequent reuse;
  missing trees are negatively cached. Keep CommitOid, RootOid, TreeOid, modes,
  path-cleaning comparisons and missing/non-tree behavior. The raw decoder sizes
  object IDs from their actual encoded length; unit tests cover 20/32-byte IDs.
  This is not certification of every fork RPC for SHA-256 repositories.
  Sources: `437058990e66abc56e77416e9f884e840639ae34` and
  `70c05f7514b430697a04ac0b6061ace9f0138b1a`.
- **ListAllBlobs / ListAllLFSPointers / ListAllCommits:** request native
  `cat-file --filter=object:type=...` only with Git >=2.49, a successful exact
  grammar probe with empty stdin, and a local pack or MIDX bitmap. Older builds,
  missing bitmaps, quarantine/overridden object directories and alternates use
  the Go filter. Native capability rejection falls back; real command errors
  remain errors. Keep Go type/size checks even when native filtering is enabled.
  Paginated ListAllCommits retains legacy enumeration, including tokens naming
  non-commit objects, because native filtering may alter traversal order.
  All-object RPCs cancel their local pipelines on early return; the all-object
  cat-file process is reaped on parse, cancellation and sender failures.
  Source: `7e449770eb53b473a336d160df516aad427244ca`.

Three Linux race-test rounds pass for the selected changed RPCs and new raw-tree
and filter tests. The full catfile package also passes race detection. Actual
Git 2.47.3 covers the fallback; Apple Git 2.54 covers native filtering with pack
and MIDX bitmaps, loose/unreachable objects, unsupported-build simulation and
alternate fallback. Native ListAll RPC tests pass three race rounds. macOS uses
the same test-only process-inspection overlay described below. Linux and macOS
full builds pass. A broader local-branch run still fails the known
`TestFindLocalBranchesPaginationWithIncorrectToken/exact_pagination_token_match=false`
fixture, also reproduced with the committed reference-listing implementation;
this is not a claim of a clean full reference-service suite.

Microbenchmarks use three 200 ms samples; values below are medians. Branch/tree
measurements run on Linux/arm64, Go 1.26.8, Git 2.47.3. Branch fixtures have 1,000
local and 1,000 remote refs pointing to the same small commit; they do not model
varied production histories. Tree measurements isolate parsing of an already
loaded 10,000-entry tree, excluding Git I/O, retained raw bytes and index-build
cost for indexed lookup.

| Operation | Before | After | Before B/op | After B/op |
| --- | --- | --- | --- | --- |
| FindAllBranches, 2,000 refs | 52.62 ms | 22.76 ms | 17,212,000 | 6,721,806 |
| FindAllRemoteBranches, 1,000 refs | 26.90 ms | 12.22 ms | 8,735,354 | 3,497,120 |
| Tree first lookup, match at end | 3.249 ms | 0.202 ms | 3,438,225 | 265 |

Warm indexed tree lookup is about 257 ns / 264 B per operation. Native filtering
on the existing test repository with bitmaps (Apple Git 2.54) reduces allocation
from 278,680 to 140,245 B/op, but is **slower** in this small-repository experiment:
17.04 ms for Go filtering versus 33.17 ms with native filtering, including its
per-request capability probe. Host scheduling is noisy, including one 123.8 ms
native sample. Do not claim a universal latency improvement; larger repositories,
cold caches, concurrent load and production P95/P99 remain unmeasured.

### Cache pool, maintenance and directory history (2026-11-14)

This batch implements the three remaining items selected by the user. It is a
selective adaptation, not a replacement with upstream's storage scheduler.

- **catfile:** retain up to four idle processes for each repository/cache key
  **per reader kind**, within the existing global capacity and TTL. Checkout is
  newest-first; replacement evicts the oldest matching process. Sequential
  requests keep one process hot while unused burst capacity expires. GetBlob and
  TreeEntry drain remaining bytes only when the whole object is at most 16 MiB,
  before returning the owning reader. Canceled requests skip this extra work;
  large or truncated objects remain dirty and cannot be reused. A ten-wave test
  of four overlapping readers creates **31 processes with one cache slot versus
  four with four slots**, including partial reads/draining and cross-request reuse.
- **Maintenance:** automatic full repacks use cruft packs and MIDX; routine
  loose-object repacks use geometric factor two and MIDX. Existing full-repack
  triggers, explicit full/incremental RPC semantics, commit-graphs and alternate
  locality are retained. Cruft objects are **not expired** by this change,
  including old unreachable objects; existing loose-object pruning and pool
  pruning exclusion remain unchanged. This conservative policy can retain more
  disk space and is not an automatic cruft-expiration scheduler. Git chooses
  reference packing via `pack-refs --all --auto`; task reporting compares file
  metadata without reading large packed-refs files into memory.
  Geometric maintenance refreshes MIDX bitmaps for repositories without
  alternates, preventing a missing bitmap from triggering a full repack next time.
- **Directory history:** Git >=2.52 plus an actual `last-modified -h` capability
  probe selects one `last-modified -t --max-depth=0 -z` traversal. Older or
  unsupported builds retain per-path log. NUL-framed output supports unusual
  filenames; map results back into the selected tree order to preserve pagination.
  Actual traversal errors remain errors. All subprocesses are reaped on errors
  and cancellation.

Upstream references: pool `6754855a32d2a0b5d0d83073a625baf43ede95d8`,
`b30aca2369c3ac89116d18af0a3d1149d49dcb41`,
`8ef2c354eecc275b3eb50a871c4956d202eb8468`,
`6d566d1f05e34240ccbb9e2fe79d4102a084387c`; drain
`81fe63f99465af2ecebee5eb051c1393f04813cd`; maintenance
`d1c0a77c4b8df1bd075488d89c4c13f62f00f471`,
`b18ae51043f470a170e815bf40750f65da0dcbc7`,
`ab8b4a46a2e3bcaeae9bde283af43f325eb5f832`,
`7c5792bd8bca0b6ae93bff81c5c65b20dea5c00c`; last-modified
`84e8a1166a3150017510357f7d0c369b974f4ae3`,
`4b605eeb1b34ba8e8dc23d090478c157b1ae1481`,
`823d9395c1640c214d2389cfdf9a644bb39e8322`.
The strategy refactor `c0b74cb61` alone does not implement cruft packs.

Validation uses disposable repositories only. Three Linux race-test rounds pass
for the affected cache, maintenance and RPC tests, including integrity checks,
MIDX verification, repeated repacks, old unreachable-object recovery, mirror
clone/restore, cancellation, invalid configurations and alternate-object locality.
Git 2.47.3 exercises the history fallback; actual Apple Git 2.54 exercises the
fast path against legacy results, directory/newline paths and existing RPC
ordering, pagination, glob and non-UTF8 fixtures. The host test-only overlay omits
unavailable `pgrep` process inspection; goroutine, command-accounting and Wait4
checks remain enabled. Linux retains all process checks. The cache cancellation
test now awaits the return watcher before asserting reader closure.

Full Linux gitcmd/catfile/log packages pass race detection. Both Linux and macOS
`go build ./...` pass. The Git 2.54 fast-path log and relevant commit RPC tests
also pass three race-test rounds using the host overlay described above.

The checked-in `BenchmarkLastCommitsForPaths` uses 100 paths changed across 100
commits, with warm catfile reuse. On Apple M3 Pro/Git 2.54/Go 1.26.8, three
three-iteration samples have medians **3.059 s / 9,880,272 B per operation** for
per-path log versus **70.8 ms / 836,005 B** for last-modified, including the
capability probe. Host scheduling is noisy; these microbenchmarks do not measure
RPC network overhead or establish production P95/P99.

The broad housekeeping suite has four failing subtests, all reproduced with the
committed implementation: root bypasses the inaccessible-directory fixture,
and three external prune tests have stale optimization-log expectations. They
are not reported as a clean full-suite run.

**unpackLimit decision:** leave receive/fetch defaults unchanged. A synthetic
Apple Git 2.54 experiment sends 30 three-object updates containing 8 KiB random
blobs. receive limit 100 vs zero takes 2.075 vs 2.064 seconds; zero changes 90
loose objects into 30 packs and increases apparent object-directory bytes from
252,310 to 289,316 before maintenance. Geometric/MIDX maintenance takes 87.5 vs
51.3 ms and leaves one pack in both cases (261,664 vs 261,600 bytes).
Fetch limit 100 vs zero takes 2.114 vs 1.935 seconds but leaves the same 90 loose
objects on this system, including with file transport. This does not establish
the expected fetch storage benefit. These are single synthetic observations,
not statistically significant latency claims, peak-disk measurements or
production certification. Re-evaluate zero limits on the deployed Git build and
representative workloads before changing defaults. The upstream motivation
includes MVCC, which this fork does not use.

### GetBlobs and FindLocalBranches performance follow-up (2026-11-14)

- GetBlobs tests cover unlimited/zero/boundary limits, binary data, short reads,
  send failures followed by reader reuse, and eight parallel request readers.
  A real gRPC test verifies multiple distinct blobs, metadata and limits.
  These tests and existing request validation pass under `-race -count=3`.
- FindLocalBranches results match the old catfile parser for empty, multiline,
  signed, NUL/non-UTF-8 and oversized messages, including timezone and legacy
  fields. Tests pass against both the old and new service implementations.
- Existing local-branch, large-committer, pagination/sequence and 4,000-branch
  small-page tests pass under `-race -count=3` on Linux with Git 2.47.3.
- The complete ref-service suite has the same eight failing test/subtest names
  before and after: incorrect-token fixture expectations and tag-signature
  fixtures. No new failing test names were observed; this is not a full-suite
  pass. Both baseline and modified runs used the same source/fixtures, with
  only the baseline refs.go mounted over the modified implementation.
- `go build ./...` passes on both Linux and macOS. No development service or
  database was restarted. Logs are ignored `tmp/gitaly-blob-copy-*.log` and
  `tmp/gitaly-branch-*.log`.

Synthetic benchmarks used Linux/arm64, Go 1.26.8, Git 2.47.3 and the same
repositories, with three 200 ms samples. Table values are medians. Blob tests
measure real cat-file reads into a synchronous in-process sender; branch tests
measure complete gRPC responses for 100/1,000 refs pointing at one small commit.
The final branch baseline/modified benchmarks ran sequentially.

| Benchmark | Before time/op | After time/op | Before bytes/op | After bytes/op |
| --- | --- | --- | --- | --- |
| GetBlobs, 16 KiB blob | 29.5 us | 24.5 us | 17,510 | 1,063 |
| GetBlobs, 64 KiB blob | 57.0 us | 50.0 us | 34,263 | 1,392 |
| GetBlobs, 1 MiB blob | 548.1 us | 527.5 us | 41,824 | 9,136 |
| FindLocalBranches, 100 branches | 3.19 ms | 2.48 ms | 1,023,973 | 482,159 |
| FindLocalBranches, 1,000 branches | 29.93 ms | 13.02 ms | 9,062,083 | 3,836,863 |

These are development microbenchmarks, not production P95/P99 or memory-residency
measurements. Multi-commit histories, large bodies, cold caches and concurrent
production workloads still need measurement. That earlier commit covered only
FindLocalBranches; the remaining branch RPCs and matched-only tree parsing are
now implemented in the follow-up recorded above.

### Stdout/cancellation follow-up (2026-11-14)

- Before the fix, new tests reproduced silent draining of unread output and
  cancelled output being reported as a successful read. After the fix, the
  full command package passes, including fully consumed output and existing
  command-watcher regressions; the full package passes `-race -count=10`.
- A new real-Git RPC test creates 4,000 branches and requests pages of two,
  with and without a page token, under both exact-token feature settings.
  It also passes under `-race`. Targeted existing branch/tag-name and
  pagination/sequence tests pass. `go build ./...` passes for Gitaly.
- Broad catfile and gitcmd package tests pass. Broad gitpipe/localrepo runs
  have the same 36 failing test/subtest names with and without this stdout
  change, checked in isolated Linux containers using the same fixtures.
  These failures include outdated commit IDs and fetch expectations.
- The existing incorrect-pagination-token test also fails with the old
  command and ref-listing implementations: the fixture now contains branches
  after the token that the test expected to produce no results. This is not
  treated as a passing full ref-service suite.
- Local logs: ignored `tmp/gitaly-stdout-*.log`. These are Linux Go 1.26.8
  checks, without restarting development services or databases.

### Command-lifecycle follow-up (2026-11-14)

- The new regression test first reproduced 20 retained cancellation-watcher
  goroutines after 20 completed commands against the old implementation,
  while keeping the request context alive.
- After the fix, the full `internal/command` package passes in Linux with
  Go 1.26.8, including the normal process/goroutine-leak teardown.
- Both new regression tests pass under `-race -count=10` in Linux: completed
  commands release their watchers, and cancellation with eight concurrent
  Wait callers terminates and reaps the process without races.
- The command package's test files also pass with `-race` on macOS when run
  without `testhelper_test.go`. The normal macOS TestMain cannot finish its
  existing process inspection because `pgrep -P` is restricted in this session.
  The Linux package run includes TestMain and supplies that missing check.
- Linux verification uses the local `gitskiff/ci:dev` image and existing Go
  module/toolchain caches. No development service or database was restarted.

### Original backport verification

Tests run in the existing `gitskiff/ci:dev` Linux container, using the downloaded
Go 1.26.8 toolchain and system Git 2.47.3. Host tests cannot complete their existing
process-leak teardown because process inspection is restricted in this session.
No development server or database was restarted.

- `go build ./...` passes.
- Full package tests pass for catfile, gitcmd, helper, pktline, diff, linguist and internal/git.
- Targeted gitpipe tests pass, including queue cancellation with unread output,
  stdin revision validation and max-count.
- catfile and gitpipe regression tests pass under `-race`.
- Targeted stale-directory, clone/import, DNS-pinned remote lookup, fetch,
  UserCommitFiles, LastCommitForPath, signature, pre-receive response and removal
  tests pass. Hook errors larger than 4 MB are reconstructed from bounded chunks.
- TLS client/server, Hook and removal package tests pass.
- The cross-session test performs two requests with different session IDs and
  observes exactly one spawned cat-file process. This verifies reuse, not a
  production latency or memory benchmark.
- The Ruby URL-blocker tests pass: 7 tests, 13 assertions. They were run against
  the production test file using a standalone harness to avoid Rails boot and
  database/environment-file access. Ruby protobuf descriptors confirm all five
  new field numbers.

Service packages have pre-existing nonconstant-format vet errors with modern Go;
their tests were run with `-vet=off`. Broad suite runs still fail on old hard-coded
fixture commit IDs, history ordering and HTTP fetch expectations. The same tests
were executed on an isolated archive of `86de1424`, using the same fixture files,
to establish the pre-existing failures. This is not a claim that the entire
repository test suite passes.

The final broad run also captured a transient Yamux shutdown log in the expected
error of an internal-fetch test. That test passed in three isolated repetitions.
The invalid-revision expectations were updated for Git's `--stdin` diagnostics,
as in the upstream change.

Detailed local logs are under ignored `tmp/gitaly-port-*.log`; they are not part of
the source migration.

## Security scan follow-up

`govulncheck` was run on `./cmd/gitaly ./cmd/gitaly-hooks` after the dependency
update. It reports **16 reachable findings**, rather than a clean result. The
remaining reports cover standard-library fixes newer than the plan's Go 1.26.8,
and older cilium/ebpf, AWS eventstream/S3 and pgproto3/pgx dependencies. Reported
fixed versions include Go 1.26.11, ebpf 0.22.0, eventstream 1.7.8, S3 1.97.3,
pgproto3/v2 2.3.3 and pgx/v4 4.18.2. These are additional follow-up work beyond
the audited upstream dependency set; the version upgrade alone is not a security
clearance. Debian Git's security patch status has not been independently certified.

## Remaining work from the plan

The following items are **not implemented** in this port:

- Production-representative benchmarks for the implemented branch/tree/filter
  optimizations. Native filtering remains disabled for paginated ListAllCommits
  requests and object-directory/alternate configurations without local coverage.
- Production-scale maintenance/storage measurements. Zero unpack limits were
  evaluated on synthetic repositories and are deliberately not enabled; see the verification record above.
- Deprecated RPC/client replacement is complete for the plan's selected
  scope (FindAll\*, `attr.tree`, SetConfig removal, upload-pack
  sidechannel, trash retention — see the Joplin plan "Gitaly 旧 RPC
  客户端替换技术方案"). Skipped by decision: the `GetFileAttributes`
  port (C6). Structured dangling-ref errors and other coordinated Rails
  error-contract changes remain deferred.
- A complete audit of the v15.1..v17.5 interval and optional new upstream features
  such as signing, rewrite-history and expected-old-OID APIs.

Docker build inputs are updated, but production images have not been rebuilt or
deployed as part of this source migration.

## Review dispositions and additional backlog

- The source audit marked `490dd77291` unnecessary for the existing tag error
  contract; `d63ecf138` and `c6897726c` target absent lifecycle paths;
  `e56f55f81`, `b3fea142b` and `0827329c6` target language paths absent
  or already handled. These are review dispositions, not ported commits.
- `35da133e5` concerns pack-objects-cache shutdown. The template does not
  enable that cache; reassess before enabling it.
- `77a22b9c7` dangling-ref errors and structured-error changes such as
  `318c1c859`, `1ac7f3755`, `80d04e7de`, `9ac19eed1`, `f6d0f260b`
  remain deferred pending coordinated Rails error handling.
- `af3ad6db5` is implemented in the command-watcher follow-up.
  `12016efaf`, `065ad266c`, `e016bd162` and `899b60ac6` are implemented
  together in the stdout/cancellation follow-up, including branch-list
  SIGPIPE handling. The old rollout feature flag is not introduced.
- `871cf1c261c37ffc8b769e768d3f2f34e0592673` is not directly applicable:
  upstream fixes an `os.ErrNotExist` race in `filepath.WalkDir`, while the
  fork's `service/repository/size.go` uses `du -sk` or `localrepo.Size`.
  This disposition does not prove the fork's size calculation handles all
  concurrent-deletion scenarios; the `du` error path can still return zero.
- Snapshot-extraction fixes `6750237ed` and `eeb3acc84` target an upstream
  implementation absent here. The fork uses system tar; its chained-symlink
  behavior remains unverified.
- Keep system-Git support, Hook/authentication integration, custom RPCs and
  existing protobuf field numbers. WAL, MVCC, Raft and new storage layouts
  require a separate architecture and migration project.

## Continuing synchronization

Use upstream Git history for triage; whole-tree diffs contain module-path,
generated-code and architecture noise. The scanner is read-only:

```sh
python3 script/gitaly-upstream-audit.py --upstream ../gitaly --target ab8f8484fed6f61308d206639773608736ee06d5 --since 2026-05-01 --limit 30 --output tmp/gitaly-upstream-audit.json
```

This date window is an example, not complete coverage. New-file-only and
dependency changes can be omitted; rankings do not establish applicability,
vulnerability impact or performance gains. Select a fixed target for each new
review and compare candidates with this ledger. Audit the older interval in
version-sized batches starting at v15.1.

1. Read upstream commit bodies, tests, prerequisites, reverts and follow-ups.
   Check applicability to this fork, system Git and deployment.
2. Reproduce the issue and adapt a minimal patch with regression tests.
   Upstream root commits cannot be cherry-picked directly into the embedded
   directory. Preserve business behavior and regenerate all protocol consumers.
3. Run affected packages, race tests, Linux shutdown/file-lock checks, and
   supported Git versions. Run HTTP/SSH clone, push, Web writes, tags and Hook
   integration checks when affected.
4. Benchmark performance changes with matched repositories, Git versions,
   cache state and concurrency; record latency, CPU and memory.
5. Record full upstream SHAs, adaptations, prerequisites, validation limits
   and implemented/deferred/not-applicable dispositions. Keep source, image
   builds and deployment status separate.

This document supersedes the dated pre-port audit and port ledger; their history
remains in Git and the source Joplin note. The [Git CLI design](gitaly_git_cli.md)
and [Praefect HA design](gitaly_ha.md) cover separate subjects and remain applicable.
