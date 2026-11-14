# Reviewing and porting upstream Gitaly updates

Implemented backports and current verification results are recorded in the [port ledger](gitaly_upstream_ports_2026_11_14.md). The audit below describes the pre-port baseline.

## Local findings (2026-11-14)

| Item | GitSkiff | Upstream |
| --- | --- | --- |
| Source location | `golang/gitaly` | Sibling directory `../gitaly` |
| Version identifier | `15.202504.1`, module `gitskiff.dev/gitaly/v15` | `19.6.0-rc2`, module `gitlab.com/gitlab-org/gitaly/v19` |
| Commit inspected | Main repository `896a83db` | `ab8f8484fed6f61308d206639773608736ee06d5` |
| History | First imported in `9c2d6ec7`; subsequent customizations live in the main repository | Complete upstream Git history; not a shallow clone |

Do not treat `15.202504.1` as an exact upstream version or fork date. The
existing README identifies a 15.x base without recording its upstream SHA.
Comparing the initially imported Go files against sampled minor-version `.0`
tags found 270 identical blobs among 815 matching source paths in `v15.1.0`;
other samples had fewer matches. This does not establish a baseline: the
import may already have contained substantial modifications. Do not assume
every commit since `v15.1.0` is missing, or use 202504 in the version string
as the starting date for an audit.

## Recommended approach: triage commits, check applicability, port small patches

Use upstream Git history as the main source, with directory diffs to inspect
individual candidates. Whole-directory diffs are dominated by module paths,
generated code, test infrastructure and storage architecture changes.
Replacing the fork with the entire v19 tree would lose local customizations.

The repository provides a read-only scanner. It requires no network access
and does not modify either Gitaly source tree:

```sh
python3 script/gitaly-upstream-audit.py \
  --upstream ../gitaly \
  --target ab8f8484fed6f61308d206639773608736ee06d5 \
  --since 2026-05-01 --limit 30 \
  --output tmp/gitaly-upstream-audit.json
```

The report contains the target SHA, candidate upstream commits, affected
files, local paths changed since import, and file comparisons that ignore
Go module path differences: identical to the parent, identical to the
candidate commit, or diverged. `changed_since_import` reports raw blob
differences, including module renames; it does not establish a business
logic conflict. The report also records whether the fork working tree is
clean. Start with clean source files to make results reproducible.

The initial scan from 2026-05-01 found 52 candidate commits touching Go
source paths that also exist locally. This window validates the tool;
**it is not a complete inventory of missing updates**. For the first full
audit, use an earlier starting point such as 2022-01-01, review changes in
version-sized batches, and separately inspect release notes, dependency
vulnerabilities, and new or renamed files. Ranking uses title and path
heuristics. It cannot determine vulnerability applicability, dependency
closure, revert relationships or performance gains, and never applies
patches automatically. Updates consisting only of new files or dependency
upgrades may be absent from the candidate list. Absence does not imply
that an update is unimportant.

## Initial candidates for manual review

The upstream commits and corresponding local implementations have been
inspected. Priorities indicate review order; the fixes have not yet been
ported or reproduced locally.

| Priority | Upstream commit | Change and local evidence | Porting considerations |
| --- | --- | --- | --- |
| P1 | `e509649d14` | Close cat-file processes outside the cache lock. Add/TTL/Evict in local `internal/git/catfile/cache.go` still call close under `entriesMutex`; a stuck process may block other cache operations | Port tests first, then adjust entry removal, cancellation and closure. Cover replacement, TTL, capacity eviction and concurrent Stop. This fix alone does not bound a close that waits indefinitely |
| P1 | `35da133e51` | Cancel pack-objects on shutdown. The local hook uses a custom `contextWithoutCancel`; verify whether service shutdown can still stop shared processes | Touches service lifecycle, dependency injection and hooks across five files. Do not tie a shared cache process directly to a single client's cancellation |
| P1 | `490dd77291` | Check tag existence through actual reference lookup. Local `operations/tags.go` still uses ResolveRevision, which may resolve a nonexistent tag such as `v1.0-1-gabc123` to a commit | Preserve existing RPC error and atomic update contracts. Test annotated/lightweight tags, concurrent same-name operations and describe-style names |
| P2 | `e56f55f810` | Fix stale language-analysis caches causing `language_id not found` | Compare linguist cache keys and dependency versions; add local invalidation and concurrency tests |
| P2 | `6754855a3`, `b30aca2369` | Cache several cat-file processes per repository and bound pool size, potentially reducing concurrent read contention | Review all prerequisites. Measure current throughput, tail latency, process count and memory before copying a four-process constant |
| Undetermined | `ca5da5d9f3` | Release the repository lock before removal cleanup so old cleanup cannot interfere with recreation. Local remove still defers unlock | Local storage and transaction mechanisms differ from upstream. Reconstruct the full concurrent removal, recreation and cleanup sequence |

Inspect the commits directly in the upstream repository:

```sh
git -C ../gitaly show e509649d14 -- internal/git/catfile
git -C ../gitaly log --oneline --ancestry-path e509649d14^..HEAD -- internal/git/catfile
```

The second command helps find subsequent related changes. It does not
replace checking prerequisites or whether the patch was reverted. Upstream
HEAD is currently a prerelease development snapshot. Before selecting a
patch, check whether it has reached a stable release and whether follow-up
fixes exist. Record a fixed SHA rather than a moving master branch.

## Porting workflow

1. Select one issue or a closely related commit set per batch. Read commit
   bodies, tests and follow-up fixes, and list prerequisites.
2. Create a clean temporary branch or worktree. Adapt the reproduction test
   to the fork first, confirm it fails against the old implementation, then
   change the implementation.
3. Rewrite module imports in a controlled way. Preserve GitSkiff hooks,
   authentication, global gates and Ruby client protocol customizations.
   Do not replace whole upstream files or skip conflicts. For heavily
   diverged files, port the algorithm or fix and its tests.
4. Run tests for affected Go packages, including `-race`. Cover Linux
   containers for shutdown and file-lock changes. For RPC changes, validate
   both Rails and Go clients. Regenerate code for every consumer when
   modifying protobuf definitions.
5. Run GitSkiff integration regressions for HTTP/SSH push, Web writes,
   branches/tags, hook receipts and retries. Benchmark performance changes
   before and after with the same repository, Git version, cold/warm cache
   state and concurrency. Record P95/P99, CPU and memory.
6. Record `Upstream-Commit: <full SHA>`, prerequisites, adaptations, tests
   and results in each porting commit. Maintain a ledger distinguishing
   ported, not applicable, deferred and superseded fixes to avoid duplication.

The main repository embeds the entire fork, so upstream root-directory
commits cannot be cherry-picked directly into it. When a patch closely
matches the local implementation, save `git format-patch` output to a file,
inspect it, rewrite module imports, then validate paths and context with
`git apply --check --directory=golang/gitaly`. Apply only after checks pass.
`--3way` cannot recover missing common ancestry or upstream objects.

## Ongoing maintenance and major upgrades

Keep the full upstream repository. Generate incremental candidate reports
monthly or after stable releases, excluding reviewed items using the ledger.
Report generation does not update source code; ports still require
reproduction, adaptation and validation. If the exact baseline is established
later, consider maintaining Gitaly as a separate fork with shared upstream
ancestry and bringing it into the main repository through subtree/submodule.
That can reduce future three-way merge costs. Establish the tool and ledger
first instead of restructuring the repository merely to track a version number.

MVCC, WAL/transactional storage, Raft, new reference backends and persistent
layout changes are architecture upgrades. Handle them separately from small
performance fixes, with explicit data compatibility, deployment, recovery
and rollback designs. Validate dependency and Git executable upgrades
separately too. The system Git used by GitSkiff may already be newer than its
bundled Git; an upstream Git version bump does not automatically require the
same local change.

This work adds only the scanner and porting plan. It does not change Gitaly
runtime code, upgrade services or alter repository data.
