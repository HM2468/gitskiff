# Demo recording data

Three tasks for the demo-video pipeline. The driver lives in the separate
`demo-video-gen` checkout, which documents the whole flow (its
`docs/demo-env.md` and `docs/gitskiff_data/pull-requests.md`). The demo
content itself — the demo team with its six members, a sprint, tickets and
knowledge-base documents — is not made here: it comes from
`bin/rails seeder:demo` (`app/lib/seeder/demo_*.rb`, `db/seeds/demo/`),
which the first `db:migrate` runs once on a new database. The tasks only add
what a recording needs on top of it.

| Task | Adds | Needs |
|------|------|-------|
| `demo:create_pat` | a personal access token per demo account | the database |
| `demo:create_ssh_key` | an SSH public key on a demo user | the database; the SSH gate for the self-check |
| `demo:create_pull_requests` | twenty pull requests on `demo-team/gitskiff` | the dev stack (Gitaly) |

Every task is idempotent, aborts with a message when its data is missing,
and resets nothing.

## Personal access tokens

```sh
bin/rails demo:create_pat
```

Runs for every seeded account: the super admin
(`db/seeds/001_admin_user.rb`) and the six demo-team members
(`DemoSeed::USERS`). The demo user seed (`db/seeds/demo/01_users.rb`) already
creates these tokens in development; the task repeats the same step when the
raw value was lost (the database keeps a digest only, so the token is
replaced) and for the other environments. A token that is still valid is
reused instead — `DEMO_ALICE_PAT`, else the value in `tmp/pat_<user>`. The
raw values are written to `tmp/pat_<user>` (git-ignored) for the
demo-video-gen scripts to read; the task prints them masked only. The reuse
rule is `Seeder::DemoPat` (`app/lib/seeder/demo_pat.rb`).

| Variable | Meaning | Default |
|----------|---------|---------|
| `PAT_NAME` | Token name; a timestamp suffix is appended on collision | `demo-video-gen` |
| `PAT_SCOPES` | Comma-separated scopes from `PersonalAccessToken::RESOURCES` × `ACCESS_LEVELS` | `repo:write` |
| `PAT_EXPIRY_DAYS` | `never`, `30`, `90` or `365` | `never` |
| `DEMO_ALICE_PAT` | An earlier token, checked for reuse before creating one | — |

## SSH key

```sh
SSH_PUB_KEY=~/.ssh/id_ed25519.pub bin/rails demo:create_ssh_key
```

Registers the public key with a demo user so the demo can clone and push over
SSH. The same key already on the user is a no-op; a key owned by another user
aborts (sha256 fingerprints are unique). Creation goes through the model, so
the fingerprint and the `system.ssh_key_added` event match the web profile,
and ssh-gate looks the fingerprint up live — the key works at once, no
restart. The task ends with a non-fatal `ssh -T` self-check against
`GITSKIFF_HOST`.

| Variable | Meaning | Default |
|----------|---------|---------|
| `GS_USER` | User receiving the key | `demo-alice` |
| `SSH_PUB_KEY` | The public key line itself, or the path of a `*.pub` file — the reliable form: pasting a 500+ character line has corrupted the key before | — (required) |
| `SSH_KEY_TITLE` | Key title | the key's comment |
| `SKIP_SSH_CHECK` | `1` skips the `ssh -T` self-check | — |

## Pull requests

```sh
bin/rails demo:create_pull_requests DRY_RUN=1   # the plan, nothing opened
bin/rails demo:create_pull_requests
```

Opens one pull request per numbered branch pair on `demo-team/gitskiff`:
`source-NN-<sha>` → `target-NN-<sha>`, four pairs per demo member in
numbering order, so `#NN` is the pair NN on a repository without pull
requests yet. The branches are pushed beforehand — they are real `main`
commits, so every pair compares clean — and the task only reads them; the
numbers in the two names are all that has to match. Each pull request gets
the title, label and summary written for its number in
`Seeder::DemoPullRequests::PULLS` (a number without an entry takes its
newest commit's title), followed by its newest commits.

Once a pull request is open, its author asks two of the other members for a
review and adds a second label — through `UpdateService`, the updates the
page's reviewer and label pickers send, so both appear in the pull request's
activity under the author's name. The reviewers are the authors who may
review the repository — Repo Developer and above — and never the author of
the pull request; each of an author's colleagues who may review gets the
same number of their pull requests, give or take one. The second label is
any of the team's other labels, never the pull request's own. Both draws are
seeded (by the author, by the source branch's name), so the dry run and the
real run do the same.

Idempotent: a pair that already has a pull request, open or not, is skipped.
Needs the dev stack (Gitaly); each opening publishes the same events as the
web UI — `pull_request.created`, `pull_request.review_requested` per
reviewer, `pull_request.reviewer_assigned`, `pull_request.label_updated` —
so inbox rows and Mailpit mail follow. The application has no pull request
deletion — there is no undo, hence `DRY_RUN=1`. Every author with a pending
pair must have permission to open pull requests; the task checks all such
authors before opening the first pair.

| Variable | Meaning | Default |
|----------|---------|---------|
| `DRY_RUN` | `1` prints the plan and opens nothing | — |
| `DEMO_PR_REPO` | Another `team/repository` | `demo-team/gitskiff` |
| `DEMO_PR_USERS` | The authors in another order, comma-separated, four pairs each | `demo-dave,demo-carol,demo-bob,demo-eve,demo-alice` |

The planning half is `Seeder::DemoPullRequests`
(`app/lib/seeder/demo_pull_requests.rb`), covered by
`test/lib/seeder/demo_pull_requests_test.rb`.
