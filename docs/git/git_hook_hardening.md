# Git hook failure handling and regression tests

Current behavior: [Git hook business logic](git_hooks.md). This page maps
audit findings to fixes and tests; it is not the lifecycle specification.

This is the third step of the hook review. It completes the remaining small
fixes after Rails took over object validation and post-receive delivery.
It requires no schema change or historical-data migration.

## Remaining hook fixes

- **H07:** both pre-receive and update require an explicit integer `result: 0`
  in a 2xx `application/json` response. Missing/null/wrong-type results and
  denied results fail. Redirects are not followed; malformed JSON, a second
  JSON value, damaged trailing input and truncated HTTP bodies fail. Optional
  policy fields may remain absent. Reusing a response object cannot reuse an
  earlier successful result or stale readonly policy.
- **H12:** both hook config loaders and the HTTP authorization client require
  `auth_timeout >= 1s`. Missing, zero, negative and sub-second values are
  configuration errors. Templates keep their existing `10s` timeout. Network
  and deadline errors retain their causes when propagated to the executor.
- **N07:** `ENABLE_PUSH_CHECKS` defaults to true. Only explicit false/0/no
  disables it; true/1/yes enables it, case-insensitively. Empty and unknown
  values fail rather than disabling validation.
- **H03:** the stdin scanner returns its read error; regression tests inject
  an interrupted reader and an oversized line. Complete input still reads
  all 1482 branches even when mixed with 1482 internal refs.

## Findings already removed by the migration

| Findings | Current path and regression coverage |
| --- | --- |
| H01, H02 | The Go ref truncation and Redis pipeline are gone. Rails receives all changes and checks standard ActiveJob enqueue results. `test/jobs/git/post_receive_job_test.rb` covers 51 refs, queue errors, aborted enqueues and recovery; `test/integration/api/v1/internal/gitaly_test.rb` checks the HTTP 503 response and retained recovery record. |
| H04, H11 | The Go commit walker and loop-local deferred C commit frees are gone. Rails traverses Gitaly results without a commit-count cap. `push_validation_service_test.rb` tests a commit enumeration RPC failure after successful blob validation; real-object tests cover more than 100 commits. |
| H05 | Filesystem size scanning is gone. Missing quarantine and Gitaly object-RPC errors fail validation. |
| H12 size semantics | Rails preserves fractional MB, rejects missing/negative/non-finite limits, and treats zero as unlimited for that individual quota. Another positive quota still applies. No deprecated Go size fields are restored. |

The removed implementations are not brought back just to attach tests to
them. Regression tests exercise the live owners of each behavior.

## Five original diagnostics, now permanent

| Original diagnostic | Permanent test | Expected behavior |
| --- | --- | --- |
| 8 MiB highly compressible loose blob vs 1 MiB limit | `push_validation_objects_test.rb`: `rejects an 8 MiB highly compressible loose blob against a 1 MiB limit` | Reject using decompressed blob size. |
| 8 MiB highly compressible packed blob vs 1 MiB limit | Same file: `rejects an 8 MiB highly compressible packed blob against a 1 MiB limit` | Reject even though the pack is smaller than 1 MiB and the loose copy has been removed. |
| Missing object directory | Same file: `missing quarantine fails instead of skipping object checks` | Propagate the Gitaly error. |
| HTTP 200/401/403/500 plus `{}` accepted by update | `golang/git-hook/internal/auth/auth_test.go`: `TestReviewAuthorizationRequiresExplicitSuccess` | Both authorization response types reject all four combinations. HTTP/client tests additionally cover the complete malformed-response matrix and executor propagation. |
| Annotated tag and a simple commit message rule | `push_validation_objects_test.rb`: `annotated tag is accepted when the tagged commit matches the message rule` | Validate the target commit, without applying its message rule to the tag message. |

Run with the normal integration stack and the built libgit2 dependency:

```sh
bin/test test/services/git_api/push_validation_service_test.rb \
  test/integration/git/push_validation_objects_test.rb \
  test/jobs/git/post_receive_job_test.rb \
  test/integration/api/v1/internal/gitaly_test.rb

cd golang/git-hook
PKG_CONFIG_PATH="$PWD/_build/deps/libgit2/install./op/lib/pkgconfig" \
  go test -tags static,system_libgit2 ./...
```

## Follow-up fixes

- **H09:** Gitaly's ancestry RPC interprets only `merge-base` exit 0/1 as a
  result. Missing objects and other execution errors propagate instead of
  becoming a force-push flag. Regression tests cover positive/negative
  ancestry, missing objects, missing alternates and cancellation; Rails also
  exercises the rebuilt server with real objects.
- **N06:** read-only updates inspect file-level diffs. Exact paths and
  descendants match at a directory boundary with or without a trailing slash,
  consistently in Go and Rails. Deleting a branch containing protected paths
  remains intentionally blocked; remove the policy first. Real-object tests
  distinguish public edits, protected removal/rename and deletion trees.
- **N04 input contract:** both Rails `/allowed` and the Go stdin parser reject
  duplicate refs before the write; the receipt parser also rejects them.
- **H13:** the build/install guide states the actual Go version, build tags,
  internal API endpoints and explicit runtime-config generation. Installation
  does not activate example secrets or overwrite existing runtime YAML.
- **H14:** log timestamps use UTC RFC3339Nano. Failed writes report the error
  and original record to stderr, without changing authorization results.
  A failed error-log initialization closes the already-open access log.

The real-object tests use isolated integration repositories and Gitaly RPCs;
they do not push test data into the development/demo repositories. These tests
do not replace the separate full web-write acceptance test documented in
[post_receive.md](post_receive.md).
