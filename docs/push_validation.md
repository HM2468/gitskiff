# Push validation through Rails /allowed

Lifecycle and responsibilities: [Git hook business logic](git_hooks.md).

Gitaly calls `POST /api/v1/internal/allowed` before updating refs, for Git pushes and web operations. Rails checks branch permissions and incoming objects through Gitaly RPCs. `GitApi::PushValidationService` owns file-size and commit rules.

## Incoming objects

The signed request's `env` contains `GIT_OBJECT_DIRECTORY_RELATIVE` and `GIT_ALTERNATE_OBJECT_DIRECTORIES_RELATIVE`. Request-scoped `GitObject::HookEnv` applies these to outgoing Gitaly repository descriptors. Repo wikis retain their own Git subject and object database; quotas come from the backing repo.

With quarantine, Rails uses `ListAllBlobs` and `list_new_commits(allow_quarantine: true)` / `ListAllCommits`, omitting alternate object directories while enumerating incoming objects. `CheckObjectsExist` against the main object database excludes objects already present, including resent objects. Its stream sends a repository header first, then revision messages; incomplete replies fail validation.

Without quarantine, revision traversal excludes all existing refs (`--not --all`). Blob enumeration has no 2000-object limit. Deletions and no-op changes introduce no objects. An explicitly supplied quarantine that is missing or unreadable is an error, never a reason to skip checks.

## Rules and failures

- File size means the blob's uncompressed byte size. No blob contents are downloaded for size checks. Non-object files and non-blob objects are not compared to file limits.
- Limits use MB (1,048,576 bytes). The smallest positive platform/repository limit applies; zero means unlimited. Missing, negative or non-finite limits fail validation. Fractional MB values are preserved.
- Commit message, email suffix, pusher-registered email, ownership and registered-author rules apply to genuinely new commits. Existing commits are not rechecked on branch creation, merge or rebase. Ownership requires author and committer emails to match and belong to the pusher. Registered author requires the author email to belong to any active registered user (`User.find_by_commit_email`, the match `Git::ProcessCommitMessagesJob` uses to credit commit-message actions).
- Repository rule enablement and manager exceptions use `RepoPushConfig#allow_invoke?`. The platform file limit still applies to exempt users.
- Patterns use Ruby regular expressions. Use `\A` and `\z` to anchor the entire message. Large messages are fetched in full if metadata is truncated; display placeholders are never used for rule checks.
- There is no commit-count rejection limit. The obsolete `push_rules_max_commits` setting and UI text are removed.
- Object validation has a 50-second monotonic budget. RPC deadlines and regex matching use the remaining budget. Rule violations return `status: false`; timeouts and object-RPC failures return HTTP 503 with `status: false`; malformed input returns HTTP 400. Gitaly rejects these responses before refs change.

## Deployment and scope

The custom Go pre-receive hook retains authorization and trace output. Its loose-object scanner, pack/idx parser and compressed-size warnings are removed. The update hook retains readonly-path validation; commit traversal and commit-rule response fields are removed. Deploy Rails and rebuilt hook binaries together because the old size/rule response fields no longer exist.

The integrated Gitaly stack still supports SHA-1 pushes only. Parser removal does not implement SHA-256 support. Post-receive delivery and bulk-push activity/webhook policy are described in [post_receive.md](post_receive.md). No historical-data migration, backfill or cleanup is required.

## Verification

```sh
bin/test test/services/git_api/push_validation_service_test.rb \
  test/integration/api/v1/internal/gitaly_test.rb \
  test/integration/git/push_validation_objects_test.rb \
  test/integration/admin/system_settings_test.rb \
  test/models/system_setting_test.rb
```

Real Git/Gitaly tests cover highly compressible large loose/packed blobs, more than 100 commits, resent existing commits, annotated tags, non-object metadata, missing quarantine and large full commit messages. Service/endpoint tests cover more than 2000 blobs, rule variants, fractional/zero limits, RPC failures, incomplete replies, request isolation and wiki routing.
