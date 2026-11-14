# Gitaly upstream port ledger — 2026-11-14

This records the source changes ported from `/Users/c-mhuang/work/projects/gitaly`
at `ab8f8484fed6f61308d206639773608736ee06d5`, following Joplin note
`e771ac91c3b949ebb448213247a188bc` and the [upstream audit](gitaly_upstream_audit_2026_11_14.md).
The GitSkiff baseline is `86de1424`. This is a selective backport, not a replacement
of the fork with upstream v19.6.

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

The module path, custom RPCs, Hook/authentication integration, system-Git version
support, and existing protobuf field numbers are retained. New fields use unused
numbers: Remote=6, CreateRepositoryFromURLRequest=6,
FindRemoteRootRefRequest=6, FindRemoteRepositoryRequest=3, and the nested
UpdateRemoteMirrorRequest.Remote=4. Roll out the updated Gitaly server before the
Rails client: an older server ignores these fields and cannot enforce DNS pinning.

`golang/git-gate` imports this module through a local replacement and must also
declare Go 1.26.8. Keeping the minimum versions in sync lets a Go 1.26.2 launcher
with `GOTOOLCHAIN=auto` select the required toolchain before loading dependencies.
Run `go mod tidy` in git-gate after Gitaly dependency upgrades to synchronize its
module graph and checksums as well.

## Verification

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

- Multiple cached processes per repository and draining partially consumed small objects.
- Geometric/cruft/MIDX housekeeping, automatic pack-refs, and unpackLimit changes.
- Git >=2.52 last-modified acceleration, branch-list rewrites, tree/GetBlobs
  micro-optimizations and cat-file object-type filtering. The plan requires
  representative benchmarks and system-Git fallbacks before these changes.
- Deprecated RPC/client replacement, structured dangling-ref errors and other
  coordinated Rails error-contract changes. Existing clients remain compatible.
- A complete audit of the v15.1..v17.5 interval and optional new upstream features
  such as signing, rewrite-history and expected-old-OID APIs.

Docker build inputs are updated, but production images have not been rebuilt or
deployed as part of this source migration.
