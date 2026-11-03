# Gitskiff CI/CD: Webhook-Based Check Loop (v8)

This document is the design for Gitskiff's CI/CD integration. v8 is scoped to **one closed loop**: Gitskiff sends a trigger webhook, the external CI runs, the external CI reports results back through a callback, Turbo refreshes the PR page, and the merge gate reads the results.

Gitskiff is the code-hosting side only. It is not an executor. Anything not needed by this loop (generic result platform, report import, findings, deployments) is out of scope and can be redesigned later when needed.

Jenkins is the first client: it is triggered through the Generic Webhook Trigger plugin, and a Jenkinsfile calls a per-run callback URL through a Gitskiff Shared Library (section 11). No Jenkins plugin is written and there is no Gitea API compatibility in the first version.

## Contents

0. Changes from v7
1. Conclusions first
2. Scope
3. Core flow
4. Concepts
5. Data model
6. State machine
7. Sending: trigger webhook
8. Receiving: callback webhook
9. Frontend
10. Merge gate
11. How Jenkins is triggered and reports back
12. Security (12.1 Jenkinsfile trust boundary)
13. Implementation slices
14. Relationship to existing code
15. Open decisions

## 0. Changes from v7

v7 was designed as a generic result platform (15 tables, adapter layer, SARIF/JUnit report import, finding dismissals, deployment membership snapshots), which is too heavy for a first version.

| Topic | v7 | v8 |
| --- | --- | --- |
| Trigger | Reuse push/PR webhooks, or an adapter calls the platform API | Gitskiff creates the run first, then sends a **dedicated CI webhook** to the job's trigger URL |
| Check granularity | One external execution = one run, optionally with a steps tree | **One trigger = one main run + several child check runs**; the check list comes from the trigger parameter `checks` |
| Check definition | Adapter declares a stable check_key | Gitskiff job declares a list of check names; execution details live in the repository's Jenkinsfile |
| Result reporting | API v2 + PAT (`repo:checks`), inbound webhook + adapter `ingest` | One callback endpoint, authenticated by a **one-time token per trigger** |
| Result claiming | Unique routing by `integration + external_project_id` | The main run id is in the callback URL, checks are told apart by name in the body; no claiming by job path |
| Platform adaptation | `Cicd::Adapters::*`, one adapter per platform | No adapter layer; a generic JSON contract, Jenkins is just the first user |
| Result content | runs, steps, reports, findings, tests, metrics, artifacts | Runs only (main run + child checks); detailed reports stay in the CI platform and are reached by link |
| Gate | Source + check_key, baseline, metrics, ticket and iteration rules, manual override | The latest result of each required check (e.g. `ci/lint`, `ci/test`) on head_sha must pass |
| Deployments | Environments, deployment records, PR membership snapshots | Tables removed, out of scope for the first version |
| Tables | 15 new tables + 1 modified | 4 kept (`cicd_integrations`, `cicd_integration_repos`, `cicd_integration_events`, `check_runs`) + the existing column `status_check_rules`; 11 removed |
| UI refresh | Events + page refresh | Turbo Streams refresh broadcast + morph (`turbo_stream_from pull_request, :checks`; each user re-renders with their own permissions) |
| Jenkins integration | Notification / Generic Webhook plugin + remote trigger API, Jenkins adapter | Generic Webhook Trigger + Shared Library reporting; no plugin, no calls to the Jenkins API |
| Effort | 4 batches, no estimate | 7 slices (S0-S6), about 7 AI coding days |

## 1. Conclusions first

- Gitskiff is **only the code-hosting side**: it defines which pipeline to trigger, when, and which checks to run; sends the trigger request; receives and displays results; and blocks merges based on them. It is **not an executor**. How lint, i18n and the various tests actually run is **written in the repository's Jenkinsfile (Groovy)**, versioned and reviewed together with the code.
- **One trigger, several checks**: one Gitskiff job (e.g. `ci`) declares a set of checks (`lint`, `i18n`, `test`). On each trigger, the `checks` parameter tells Jenkins which ones to run this time. Gitskiff creates a child run for each in advance and Jenkins reports them one by one. The gate, the display and reruns all work per check.
- Cross-system communication uses **webhooks only**: one contract for sending and one for receiving, both generic JSON. Any CI that can send and receive HTTP (Jenkins, GitLab CI, GitHub Actions, Woodpecker, a hand-written script) can be connected without writing an adapter.
- Everything is centered on the run: **create the run first, then send the request**. The payload carries a dedicated callback URL and token; the external CI just echoes them back. No PAT, and no matching by job path.
- Webhooks will be lost, duplicated and reordered. The first version must handle five things: **send retries, state only moves forward, idempotent duplicate callbacks, timeout sweeps, and a check that was requested but never reported must not count as passed**. Otherwise the merge gate is either blocked forever or wrongly opened.
- No custom channel on the frontend: after a run changes, one Turbo **refresh** is broadcast and the PR page re-fetches itself with morph. The merge box and the rerun buttons depend on the current user's permissions, so they must not be rendered in the background and broadcast to everyone.
- **The Jenkinsfile is governed by CODEOWNERS**: the Jenkinsfile evolves with the PR (the pipeline reads the PR head), but a PR that changes it must be approved by a Code Owner. Otherwise the PR author could change one line of the Jenkinsfile and make a required check "pass" (section 12.1).
- **Jenkins integration**: triggering uses the Generic Webhook Trigger plugin (an existing plugin; Gitskiff does not store Jenkins credentials). Reporting happens in the Jenkinsfile by calling the callback URL, wrapped by a Gitskiff-provided Shared Library as `gitskiff.start()`, `gitskiff.check('lint') { ... }` and `gitskiff.finish()`. **No Jenkins plugin has to be written.**

## 2. Scope

| In (first version) | Out |
| --- | --- |
| integration: CI server address + signing secret (team settings) | runner, pipeline engine, variable and secret management |
| job: name, trigger path, trigger events, branch filters, **check list**, parameters, timeout (repository settings) | defining the execution steps of a check inside Gitskiff |
| Sending the trigger webhook with signature, retries and a delivery log | SARIF / JUnit / Code Climate report import, findings, test details, metrics, artifacts (tables removed) |
| Receiving the callback webhook and advancing state per check | the steps tree inside a check (`check_steps` removed) |
| Timeout sweep, rerun all / rerun failed / rerun a single check, a new push supersedes the old run | finding dismissals, manual gate override (tables removed) |
| PR merge box, checks tab, commit status icons, real-time Turbo Streams refresh | deployment environments, deployment records, PR membership snapshots (tables removed) |
| Merge gate: required checks, one rule for the Web / API / MCP merge entry points | multi-platform adapter layer, calling the Jenkins REST API |
| Jenkins Shared Library and integration guide | native LLM review (to be added later as an ordinary job); ticket / iteration linkage rules, freeze windows |

## 3. Core flow

```mermaid
sequenceDiagram
    autonumber
    participant U as Developer
    participant G as Gitskiff
    participant Q as Sidekiq
    participant J as Jenkins
    participant B as Browser (PR page)

    U->>G: Create PR / push new commit
    G->>G: EventBus event (pull_request.created / push_code / reopened)
    G->>G: Match the repository's jobs by event and branch filter<br/>for each job: create main run (ci) + child check runs (ci/lint, ci/i18n, ci/test), all queued<br/>generate callback token, supersede unfinished older runs of the same job on the same PR
    G-->>B: Turbo Stream refresh: each check shows queued
    G->>Q: Cicd::DispatchJob (main run)
    Q->>J: POST trigger URL (HMAC signed, payload has checks=[lint,i18n,test] + callback_url + callback_token)
    J-->>Q: 2xx (on failure retry with backoff, when retries are exhausted the main run and all child checks are set to error)
    J->>G: callback {status: in_progress, details_url}
    par Parallel stages in the Jenkinsfile
        J->>G: callback {checks: [{key: lint, status: completed, conclusion: success}]}
    and
        J->>G: callback {checks: [{key: test, status: in_progress}]} ... completed
    end
    G-->>B: Broadcast a refresh after every callback, the browser re-renders check rows and merge box with morph
    J->>G: callback {status: completed, conclusion: failure}
    G->>G: Main run is terminal: unfinished child checks are set to cancelled (not reported when the pipeline ended)<br/>invalidate token, recompute gate
    G-->>B: Turbo Stream refresh: final state
    Note over G: sidekiq-cron timeout sweep: runs without callbacks are set to timed_out
```

## 4. Concepts

| Concept | Owner | Meaning | Table |
| --- | --- | --- | --- |
| Integration | Team settings -> CI/CD integrations | One CI server: address, signing secret, optional auth token. Maintained by team admins | `cicd_integrations` |
| Job | Repository settings -> CI/CD jobs | One **trigger target**: name (e.g. `ci`), which integration to use, trigger path (which pipeline on Jenkins), trigger events, branch filters, **check list** (e.g. `lint`, `i18n`, `test`), non-sensitive parameters, timeout, enabled state. Maintained by repository admins | `cicd_integration_repos` |
| Check | Declared in the job, implemented in the Jenkinsfile | One check under a job. Its full name is `{job}/{check}`, e.g. `ci/lint`. It is the basic unit of the gate, display and rerun | - |
| Main run | System generated | One trigger, i.e. one pipeline execution. Holds the callback token, `details_url` and the overall pipeline conclusion | `check_runs` (`kind=pipeline`) |
| Child check run | System generated, advanced by CI reports | One execution attempt of one check on one head_sha, attached to a main run | `check_runs` (`kind=check`, `parent_run_id` points to the main run) |
| Required check | Branch protection | List of full check names that must pass before merging, e.g. `["ci/lint", "ci/test"]` | `branch_protection_policies.status_check_rules` |

**Division of labor**: Gitskiff declares which checks exist and which ones run this time; the Jenkinsfile decides how each check runs (order, parallelism, environment, commands). After receiving `checks`, the Jenkinsfile executes only the requested checks; checks that were not requested are skipped and not reported.

**Check name rule**: `[a-z0-9][a-z0-9_.-]{0,63}`, unique within a job; the full name `{job}/{check}` is unique within a repository.

## 5. Data model

The first version uses 4 existing tables and adds 1 column. The other 11 tables created by v7, and their code, are removed in S0 (see 5.5).

### 5.1 `cicd_integrations` (no schema change, config fields adjusted)

| Field | Description |
| --- | --- |
| `provider` | `webhook` (generic) or `jenkins`. In the first version both behave the same; `jenkins` only affects examples and copy in the UI |
| `name`, `enabled`, `scope_type='team'`, `scope_id` | Unchanged |
| `config.base_url` | Root address of the CI server; the job's trigger path is appended to it |
| `config.signing_secret` | Outbound HMAC signing secret (kept in the existing `_secret` encrypted storage). S1's migration renamed v7's `webhook_secret` to it in SQL: Active Record Encryption ciphertext is not bound to its key name, so it keeps decrypting |
| `config.auth_token_secret` | Optional, sent as the outbound `Authorization: Bearer` |
| `inbound_token` | No longer used in v8 (callbacks are authenticated per main run); S0 removed this column and its unique index |

**Removed** (S1): `username` (`settings`), `api_token_secret`, `credentials_ref`, `last_event_at`. The first version does not call the Jenkins REST API and needs no Jenkins account; `ci:seed:jenkins_token` is gone. `JsonbFields` rejects undeclared keys on save, so S1's migration drops them from stored rows. `bot_user_id` is kept (only `ci:seed` uses it, to find its integration).

### 5.2 `cicd_integration_repos` = Job (no schema change, field meanings adjusted)

| Field | Meaning in v8 |
| --- | --- |
| `integration_id`, `repo_id` | Unchanged; changing the integration on the edit page creates a replacement job under the existing rule |
| `binding_key` | **Job name** (e.g. `ci`), the prefix of the full check names, `[a-z0-9][a-z0-9_.-]{0,63}`. Unique among the repository's **enabled** jobs (partial unique index `uq_cicd_enabled_job_name`; a job replaced when its integration changes is disabled first, so the replacement keeps the name), cannot be changed after creation, entered by the user |
| `external_project_id` | **Trigger path**: appended to the integration's `base_url`, e.g. `/generic-webhook-trigger/invoke?token=gitskiff-ci`. When empty, `base_url` is used as is. It is no longer a result routing key, so the **"unique within one integration" constraint is dropped** (S1 dropped the unique index `uq_cicd_external_project` and the model validation). Must start with `/`, no scheme or host; v7 values (Jenkins job paths) were cleared by the S1 migration |
| `enabled` | Unchanged |
| `config.checks` | **New**, the check list, each item `{ "key": "lint", "name": "Lint" }`; `name` is optional (for display, defaults to key). At least 1 and at most 50 items, keys unique; required only while the job is enabled, so a v7 job without checks can still be disabled with its history. After an item is removed, entries in required checks that reference it are highlighted in red on the branch protection page |
| `config.events` | Trigger events: `pull_request` (created, reopened, new commits pushed), `push` (branch push). Default `["pull_request"]`; an enabled job needs at least one |
| `config.branch_filters` | Unchanged. For a PR the target branch is matched, for a push the pushed branch is matched; `*` wildcards are supported |
| `config.job_params` | Unchanged, non-sensitive parameters, put into `params` in the payload |
| `config.timeout_minutes` | New, timeout of the whole pipeline, default 60, range 1-1440 |

### 5.3 `check_runs`: main run + child check runs (1 column added, the rest reused)

| Field | Main run (`kind=pipeline`) | Child check run (`kind=check`) |
| --- | --- | --- |
| `repo_id`, `integration_id`, `integration_repo_id` | From the job | Same as main run |
| `parent_run_id` | Empty | Main run id (existing column and constraint) |
| `pull_request_id`, `triggered_by_id` | The PR at trigger time (empty for push triggers); the triggering user | Same as main run |
| `source_key` | `cicd_integration:<id>` (existing constraint) | Same as main run |
| `check_key` | Job name, e.g. `ci` | Full check name, e.g. `ci/lint` |
| `name` | Job name | Display name of the check, e.g. `Lint` |
| `head_sha`, `base_sha`, `ref` | Commit at trigger time, commit of the PR target branch, branch | Same as main run |
| `attempt` | How many times this job was triggered on this head_sha; **used only for display and ordering**, not for idempotency | How many times this check was executed on this head_sha (when a single check is rerun, only that one is incremented) |
| `idempotency_key` | `job:<job_id>:<trigger_source>` (existing unique index); `trigger_source` is described under "Idempotency" below | `<main run key>:check:<key>` |
| `external_id` | Build identifier reported by CI (e.g. `gitskiff-ci#18`), display only | Empty |
| `execution_created_at` | Time the run was created | Same as main run |
| `status`, `conclusion`, `completed_at` | See section 6 | See section 6 |
| `detail` | `details_url`, `summary` (Markdown, <= 64 KB), `trigger_event` (`pull_request` / `push` / `rerun`), `trigger_reason` (`created` / `push_code` / `reopened` / `push` / `rerun_all` / `rerun_failed` / `rerun_single`), `requested_checks`, `dispatch` (status code, error summary and time of the latest delivery), `dispatched_at`, `started_at`, `last_callback_at`, `token_salt`, `reason` (see below) | `details_url` (optional, e.g. log link of that stage), `summary`, `started_at` |
| **`callback_token_digest` (new column, S1)** | `string(64)`, SHA-256 of the callback token; cleared once the main run is terminal, which invalidates the token. The token itself is never stored: it is `gsr_` + hex(HMAC-SHA256(K, `detail.token_salt`)), K derived from `secret_key_base` (`Checks::Run#assign_callback_token` / `#callback_token` / `#callback_token_matches?`), so retries and redeliveries can send it again while the database only holds the salt and the digest | Empty (child checks report through the main run's token; a check constraint enforces it) |

**Idempotency**: the idempotency key must come from the **trigger source**, not from attempt. Otherwise, when the same event is delivered twice, the second time computes attempt+1, produces a new key, and still creates a duplicate run and triggers a duplicate build.

| Trigger source | `trigger_source` | Notes |
| --- | --- | --- |
| EventBus event | `event:<notify_event_id>` | `EventBus::Publisher` creates one `NotifyEvent` per event; when a listener receives the same event twice, the key is the same |
| Rerun from the PR page (all / failed / single) | `rerun:<request_id>` | `request_id` is a UUID generated when the rerun button is rendered and placed in the form; on a double click or request replay the key is the same |
| Redelivery | - | No new run is created; the original main run is reused (section 7.2) |

Run creation flow: inside a transaction, first take a `FOR UPDATE` lock on the job row (`cicd_integration_repos`), then look up by `idempotency_key`; if it exists, return the existing main run (and do not enqueue dispatch again); only if it does not exist compute `attempt = max + 1` and insert the main run and child check runs. The lock guarantees attempt numbers are not duplicated under concurrency; the unique index is the backstop, and a conflict on insert is also treated as "already exists" and does not raise an error.

**Latest result of a check**: on a given head_sha, for each `check_key`, take the child check run with the largest `execution_created_at`, `attempt`, `id`. When a single check is rerun, only that check gets a new run; the other checks keep using their previous results.

**`detail.reason`** (main and child runs): why the system, not the CI, ended a run: `superseded`, `dispatch_failed`, `dispatch_blocked`, `no_response`, `timed_out`, `not_reported`. Pages render it through locale keys (S4); `summary` only ever holds what the CI reported.

**Narrowed constraints** (S1): `kind` is `pipeline` or `check` and `source_key` is always `cicd_integration:<id>` (v7's `status` / `analysis` / `review` kinds and `reporter:<id>` sources are gone).

**Removed columns** (S0): `reports_state`, `correlation_key` (and its unique index `uq_check_run_correlation_key`), `provider_updated_at`, `provider_data`. v8 has no report import, does not compare freshness by external version time, and no longer stores platform extension data. `external_id` is kept for display, but its unique index `uq_check_run_external_attempt` is removed (results are claimed by main run id, the external id is no longer an identity); `ck_check_runs_idempotent_identity` still holds because every run has an `idempotency_key`.

**Reporting an undeclared check**: when Jenkins reports a check that is neither declared in the job nor requested this time, a child check run is created on demand (at most 50 per trigger). It is shown on the PR page but cannot be used as a required check; required checks can only be chosen from the checks declared in the job.

### 5.4 `cicd_integration_events`: delivery log (reused)

- Outbound: one row per trigger attempt (`direction=out`), recording a request summary, response code, duration, `attempts`, `next_retry_at`.
- Inbound: one row per callback (`direction=in`), recording the redacted body and the processing result (applied / ignored / rejected).
- Retention is 30 days (cleaned by sidekiq-cron). The team integration page can show the log and redeliver.

### 5.5 Removed tables and code (S0)

**S0 has been done** in migration `db/migrate/20261031000001_drop_unused_cicd_result_models.rb`. It drops the 11 tables below; removes `check_runs.reports_state`, `correlation_key`, `provider_updated_at` and `provider_data`; removes the indexes `uq_check_run_correlation_key` and `uq_check_run_external_attempt`; and removes `cicd_integrations.inbound_token` together with its unique index. The user runs the migration manually; `db/schema.rb` is updated after they run it.

`uq_cicd_external_project` (the unique index on `external_project_id` within an integration) is intentionally **not** removed in S0. Dropping it is S1 work (5.2, section 13).

All tables came from the same migration of 2026-10-23 (`20261023000001_create_cicd_and_check_result_models.rb`). The project has never published a tag and only local development databases hold data, so removal carries no compatibility burden. If report import or deployment records are needed later, the tables are designed again from the requirements at that time; v7 can serve as a reference.

| Removed table | Original purpose | Why v8 does not need it |
| --- | --- | --- |
| `check_steps` | Execution tree (stage / job / step) | Child check runs already cover stage granularity |
| `check_reports` | Report import state and atomic publishing | Reports are not imported; detailed results stay in the CI platform |
| `check_findings` | Static analysis issues | Same as above |
| `check_test_results` | Test case results | Same as above |
| `check_metrics` | Metrics such as coverage | Same as above |
| `check_artifacts` | Artifact references | Same as above; artifacts are viewed on the CI platform through `details_url` |
| `check_finding_dismissals` | Finding dismissals | There are no findings |
| `pr_gate_overrides` | Manual gate override and bypass audit | Bypass reuses the existing branch protection mechanism (section 10) |
| `deployment_environments` | Deployment environments and current-deployment pointer | No deployments in the first version |
| `deployments` | Deployment records | Same as above |
| `deployment_pull_requests` | Snapshot of PRs included in a deployment | Same as above |

Columns removed at the same time: `check_runs.reports_state`, `correlation_key`, `provider_updated_at`, `provider_data` (5.3), and `cicd_integrations.inbound_token` (5.1).

Code removed at the same time:

| Location | Content |
| --- | --- |
| models | `Checks::Step`, `Report`, `ReportResult`, `Finding`, `TestResult`, `Metric`, `Artifact`, `FindingDismissal`, `PrGateOverride`, `Deployment`, `DeploymentEnvironment`, `DeploymentPullRequest`, `Deployments::Schema`; the fields in `Checks::Schema` and `Cicd::Schema` that only served these tables |
| associations | On `PullRequest` (`pr_gate_overrides`, `deployment_pull_requests`, `deployments`), `User` (`check_finding_dismissals`, `pr_gate_overrides`, `performed_deployments`) and `Repo`, the corresponding `has_many`; the associations on `Checks::Run` pointing to steps, reports, findings, artifacts |
| business logic | In `RepoCicd`, the "refuse transfer / deactivation while a deployment is in progress" check keeps only the check_runs part; in `Cicd::RepositoryAccess.busy?`, the conditions related to report import |
| pages and routes | `repo_cicd#report`, `#environments`, `#environment` and the views `report.html.erb`, `environments.html.erb`, `environment.html.erb`, the matching tabs in `_tabs`; the steps, reports and artifacts parts of `repo_cicd#show` |
| copy | Locale keys used only by the pages above (reports, tests, metrics, artifacts, environments, deployments, etc.); check with `i18n-tasks unused` after removal |
| tests | The parts of `test/models/cicd_models_test.rb`, `test/unit/cicd_schema_test.rb`, `cicd_model_helper.rb`, `cicd_ui_helper.rb`, `cicd_ui_rendering_test.rb` that cover these tables and pages |
| docs | `docs/cicd_design.md` rewritten for v8, `docs/cicd_imp.md` records this cleanup |

Approach: **write a new migration that drops the tables, columns and indexes**, and do not edit the original migration (local development databases have already run it; the new migration can run directly on an existing database). The `down` direction must at least be able to recreate the table structure; restoring data is not required. The migration is only generated as a file; the user runs `db:migrate` manually, and `db/schema.rb` is updated after they run it.

### 5.6 Gate rules: `branch_protection_policies.status_check_rules` (column reused, format simplified)

```json
{ "version": 2, "required_checks": ["ci/lint", "ci/test"] }
```

- `require_status_checks` remains the master switch.
- Required checks can only be chosen from the checks declared by the repository's jobs (the branch protection page offers a multi-select).
- The first version does not implement `strict_status_checks` (require being up to date with the latest target branch); the switch stays as is and the gate does not use it for now.
- `required_status_check_contexts` (the old field) is no longer written or read: migration `20261102000001_convert_status_check_rules_to_v2.rb` (S5) rewrote every row to the v2 object, taking valid full names from it and from v7's `required_checks[].check_key`.
- `PullRequests::GateRules` (S5) accepts only `version: 2` and at most 100 distinct full check names (`<job>/<check>`, both parts `[a-z0-9][a-z0-9_.-]{0,63}`); the v7 rule fields (findings, metrics, freeze windows) are gone. A name no enabled job declares may stay stored (it is shown flagged and blocks merging) so that removing a check from a job never silently drops a requirement.

## 6. State machine

### 6.1 A single run (main run and child check run are the same)

```text
queued --callback in_progress--> in_progress --callback completed--> completed/<conclusion>
  |                                  |
  +--callback completed--------------+---------------------------> completed/<conclusion>
                                     +--timeout--> completed/timed_out
any unfinished state --superseded by new commit / cancelled by user--> completed/cancelled
```

| Rule | Description |
| --- | --- |
| State only moves forward | `queued -> in_progress -> completed`. It cannot go from `in_progress` back to `queued`; it can go from `queued` directly to `completed` |
| Terminal state does not change | Once `completed`, any later callback is ignored (logged, 200 returned). The only way to correct a result is to rerun |
| conclusion values | Reuse the existing constraint: `success`, `failure`, `neutral`, `cancelled`, `skipped`, `timed_out`, `action_required`, `error`, `warning` |
| Concurrency | Use a conditional `UPDATE ... WHERE status IN (allowed previous states)`, or a row lock; multiple updates within one callback are done inside one transaction |

### 6.2 Interaction between main run and child checks

| Event | Main run | Child check runs |
| --- | --- | --- |
| Delivery retries exhausted | `completed/error`, summary states the last status code or error | All unfinished -> `completed/error` |
| Any child check enters `in_progress` or a terminal state | If `queued`, automatically advanced to `in_progress` | - |
| Main run reports `completed` | Records the overall conclusion reported by CI | Still unfinished -> `completed/cancelled`, summary says "not reported when the pipeline ended" |
| Queue timeout: no callback at all within 10 minutes after successful delivery | `completed/timed_out`, summary says "CI did not respond" | All unfinished -> `completed/timed_out` |
| Run timeout: `in_progress` longer than the job's `timeout_minutes` | `completed/timed_out` | All unfinished -> `completed/timed_out` |
| Superseded by a new head_sha, cancelled by user | `completed/cancelled` | All unfinished -> `completed/cancelled` |
| All child checks are terminal but the main run has not reported completion for a long time | After another 5 minutes, automatically `completed`, conclusion summarized from the child checks: `success` if all passed, otherwise `failure` | - |

**A check that was requested but never reported must not count as passed**: a child check counts as passed only when it received an explicit `success`, `neutral` or `skipped` reported by CI. `cancelled`, `timed_out` and `error` set by the system all block the gate.

## 7. Sending: trigger webhook

### 7.1 When to trigger and which checks to run

| Source | Which jobs match | `checks` requested this time |
| --- | --- | --- |
| `pull_request.created` (existing EventBus event, same below) | `events` contains `pull_request` and the branch filter matches the target branch | The **unsettled** checks on the head (see below): on a new commit, all of them |
| `pull_request.push_code` | Same as above | Unsettled checks; a new head also supersedes unfinished runs of the job on the old head |
| `pull_request.reopened` | Same as above | Unsettled checks: those without a passing result on the current head; if all passed, nothing is triggered |
| `repo.push_code` | `events` contains `push` and the branch filter matches the pushed branch; skipped when the job also has `pull_request` and the branch has an open pull request (that pull request's `push_code` triggers it) | Unsettled checks; nothing is triggered when a branch is deleted or a tag is pushed |
| "Rerun all" on the PR page | The specified job | All |
| "Rerun failed" on the PR page | The specified job | The checks whose latest result is not a pass |
| "Rerun" on a single check on the PR page | The job that the check belongs to | That one check only |

Every trigger creates a new main run, and creates child check runs only for the checks requested this time.

**Unsettled checks** (`Cicd::CheckResults.unsettled_keys`): a declared check is unsettled on a commit when it has no child run there yet, or its latest one is finished without a passing conclusion (`Checks::Run::PASSING_CONCLUSIONS`: success, neutral, skipped, warning). Running and passed checks are not requested again. Event triggers request only unsettled checks, and nothing at all when none is left. This is what keeps one commit from being triggered twice: reopening a pull request publishes both `pull_request.reopened` and (from the diff reload) `pull_request.push_code`, and a manual refresh publishes `push_code` for an unchanged head, each with its own `NotifyEvent` id. The event id idempotency key (5.3) covers the same event being processed twice. "Rerun failed" uses the same rule.

Implementation (S2): `EventBus::Listeners` enqueues `Cicd::TriggerJob` with the `NotifyEvent` id after the publishing transaction commits; `Cicd::Trigger` resolves the commit (`metadata.head_sha` of the pull request events, `after` of the push), matches jobs (`File.fnmatch` branch filters, `*` also matching `/`) and calls `Cicd::RunCreator` per job, which enqueues `Cicd::DispatchJob`. Reruns go through `Cicd::Rerun` (the PR page buttons are S4). It does not go through Fanout and does not feed inbox or email; it is just another consumer of the same domain event.

Only team repositories trigger, and only when both the integration and the job are enabled.

### 7.2 Request

```http
POST {base_url}{trigger_path}
Content-Type: application/json
User-Agent: Gitskiff-CI/1
X-Gitskiff-Event: check_run.requested
X-Gitskiff-Delivery: <delivery_id, a UUID per attempt, also cicd_integration_events.delivery_id>
X-Gitskiff-Timestamp: 1790000000                 # informational only, not part of the signature; replay protection uses sent_at in the body
X-Gitskiff-Signature: sha256=<hex(HMAC-SHA256(signing_secret, body))>
Authorization: Bearer <auth_token_secret>        # sent only when an auth token is configured
```

```json
{
  "event": "check_run.requested",
  "delivery_id": "1f0c5a9e-6c0b-4f9e-9a59-0d6f1e1b7c42",
  "sent_at": "2026-10-31T08:00:00Z",
  "run": {
    "id": 123,
    "job": "ci",
    "attempt": 1,
    "checks": ["lint", "i18n", "test"],
    "callback_url": "https://gitskiff.example.com/api/v1/hooks/cicd/runs/123",
    "callback_token": "gsr_... (one-time, valid only for this trigger)",
    "timeout_minutes": 60
  },
  "repo": { "id": 9, "path_with_namespace": "acme/gitskiff", "clone_url": "https://.../acme/gitskiff.git", "ssh_url": "git@...:acme/gitskiff.git", "web_url": "https://..." },
  "trigger": { "kind": "pull_request", "reason": "push_code", "sender": { "id": 7, "username": "ann" } },
  "head_sha": "abc123...",
  "ref": "refs/heads/feat-x",
  "pull_request": { "iid": 42, "title": "...", "source_branch": "feat-x", "target_branch": "main", "base_sha": "def456...", "web_url": "https://..." },
  "params": { "MODE": "ci" }
}
```

- `run.checks` are the checks to execute this time (keys only). CI should execute only these; checks that were not requested are neither executed nor reported.
- The signature reuses the existing webhook HMAC implementation and **uses its defaults** (`WebHook::HMAC_DEFAULTS`: `sign_template = '{body}'`, `value_template = 'sha256={signature}'`, sha256 / hex), i.e. the GitHub-compatible format: only the raw body is signed.
  - A custom format such as `"{timestamp}.{body}"` is not used: the HMAC whitelist built into Generic Webhook Trigger computes the HMAC over the raw body only, so only with the GitHub-compatible format can Jenkins reject forged requests **before the build is queued** (section 11.3). Verifying in the Jenkinsfile would be too late, because the pipeline would already have started.
  - Replay protection: the signed body carries `delivery_id` and `sent_at`. The Shared Library's `start()` rejects a request whose `sent_at` is more than 5 minutes old (it ends the build directly, without a callback). Even if replayed, it can only make the same main run run again; the token is not widened to any other run.
- Sending (`Cicd::Dispatch`) uses `Gitskiff::HttpRequest` with the 10-second timeout of `Dispatcher::HttpDelivery`; any 2xx counts as success. It does not use `HttpDelivery.post!`, which logs to `notify_logs`; every attempt is a `cicd_integration_events` row (direction `out`, `delivery_id`, `attempts`, `next_retry_at`, result status / error / duration). The logged request holds the event, run id and URL without its query (a Generic Webhook Trigger token selects the pipeline), never the body, which carries the callback token. The signature uses `Dispatcher::HmacSigner` (shared with `WebHook`) with `WebHook::HMAC_DEFAULTS`; it is sent only when `signing_secret` is set.
- Retries: at most 5, with backoff intervals of 30 seconds, 2 minutes, 10 minutes, 30 minutes and 1 hour (`Cicd::DispatchJob` reschedules itself; Sidekiq does not retry it). When all fail, the run ends as `error` with reason `dispatch_failed` (6.2). A URL that is not allowed is not retried: `error` with reason `dispatch_blocked`. The integration page can redeliver manually; redelivery reuses the same main run.
- **Private network addresses**: existing webhooks reject localhost and private network addresses (SSRF protection), but an enterprise Jenkins is usually on a private network. A new system setting `cicd.allowed_hosts` (`/admin/system_settings`, a list of host names or CIDRs maintained by admins) lets only the private addresses in the list through; public addresses are sent as usual. `Cicd::OutboundUrl` checks every address the host resolves to (link-local and unspecified addresses are never allowed, even when listed) and the request connects to the checked address (`Gitskiff::HttpRequest` `ipaddr:`), so DNS rebinding cannot redirect it.
- The payload never contains secrets. Credentials needed for cloning are configured on the CI itself (deploy key or PAT).

### 7.3 Send test

The integration page has a "Send test" button: it sends one `event: "ping"` (no run is created), shows the response code and duration, and writes to the delivery log.

## 8. Receiving: callback webhook

### 8.1 Endpoint

```http
POST /api/v1/hooks/cicd/runs/{run_id}
Authorization: Bearer <callback_token>
Content-Type: application/json
```

`run_id` is the main run id. The endpoint lives in the machine API v1 (`/api/v1/hooks/*`, see `docs/api_design.md` "Machine API v1"), never v2 and never at a bare path. It never accepts PAT, OAuth or session. After the main run is found, the SHA-256 of the token is compared with `callback_token_digest` in constant time. The body is limited to 64 KB.

### 8.2 Body (all fields are optional; multiple partial updates are allowed)

```json
{
  "status": "in_progress",
  "conclusion": null,
  "external_id": "gitskiff-ci#18",
  "details_url": "https://jenkins.example.com/job/gitskiff-ci/18/",
  "summary": "Markdown, optional",
  "checks": [
    { "key": "lint", "status": "completed", "conclusion": "success" },
    { "key": "test", "status": "in_progress", "details_url": "https://jenkins.example.com/job/gitskiff-ci/18/pipeline-console/?selected-node=27" },
    { "key": "i18n", "status": "completed", "conclusion": "failure", "summary": "2 keys missing in zh-CN" }
  ]
}
```

- The top-level `status`, `conclusion`, `external_id`, `details_url` and `summary` update the main run.
- Each item in `checks[]` updates the child check run with the same `key`; field meanings are the same as at top level. At most 50 items per callback.

### 8.3 Processing rules

| Case | Response | Behavior |
| --- | --- | --- |
| Wrong or missing token, run does not exist (or is a child run), or main run already finished (token invalidated) | 404 (the cases are not distinguished) | No log entry: before the token matches, the caller is not known to belong to the integration |
| Valid advance | 200 `{"applied": true, "run": "applied", "checks": {"lint": "applied", "test": "applied"}}` | Update main run and child checks in one transaction (main run locked first, then its checks in id order), write the log, broadcast one refresh after commit |
| Duplicate or backward move (e.g. in_progress after completion) | 200, the corresponding item is `"ignored"`; `applied` is false when nothing changed | Log only (state `ignored`), no refresh |
| `checks[].key` is a check that was not requested this time and not declared by the job | 200, the corresponding item is `"created"` | Create a child check run as in 5.3 (cannot be used as a required check) |
| Invalid field (status other than `in_progress` / `completed`, unknown conclusion, missing conclusion when `completed` or a conclusion without it, `details_url` not http(s) or with credentials, `summary` not a string of <= 65 535 characters, empty `external_id`, `checks` not an array of <= 50 objects, a key violating the naming rule or repeated, a body that is not a JSON object) | 422 `validation_failed`, `details` keyed by field path (e.g. `checks[1].key`) | The whole callback updates nothing; logged as `failed` |
| Body over 64 KB | 413 `content_too_large` | Nothing read beyond the limit |
| More than 300 callbacks for one main run within a minute (`Rails.cache` counter) | 429 `rate_limited` | Nothing applied |

- A child check moving to `in_progress` or a terminal state moves a `queued` main run to `in_progress`. When the main run completes, its checks still open become `cancelled` with `detail.reason` `not_reported`.
- `details_url` may carry a query (CI log links do, e.g. `?selected-node=27`); the result pages decide how they render links (S4). Unknown fields are ignored.
- Every callback of a known run is logged in `cicd_integration_events` (direction `in`, the body redacted by `JsonbFields`, never the `Authorization` header) with its result.
- Implementation: `Api::V1::Hooks::CicdRunsController`, `Cicd::CallbackPayload` (validation), `Cicd::RunTransitions.apply_callback!` (state machine). The timeout rules of 6.2 run every minute in `Cicd::TimeoutSweepJob`; a run never delivered at all (e.g. a lost dispatch job) times out 3 hours after creation. `Cicd::IntegrationEventCleanupJob` deletes logs older than 30 days daily.
- `summary` goes through the project's existing Markdown rendering and sanitizing pipeline; raw HTML is not allowed.
- After the main run becomes terminal, `callback_token_digest` is cleared. From then on the token cannot write anything, including child checks.

## 9. Frontend

### 9.1 Team settings -> CI/CD integrations

- Form: name, Provider (Webhook / Jenkins), Base URL, signing secret, optional auth token, enabled switch. Whether to keep the current JSON editor or split into plain fields is decided during implementation (plain fields are more intuitive; the JSON editor is only a convenience).
- New "Send test" button (S4, `POST cicd/integrations/:id/test`): one ping to the base URL, result in the notice and the log.
- New "Recent deliveries" list (S4, `team_cicd/_deliveries`, 30 days): direction, event, result, associated run, time, request and result JSON (never a body or token), with redelivery: a ping is sent again; a trigger is sent again only while its run is open (`Cicd::DispatchJob` with `manual`: a failure is only logged, and a scheduled retry skips a run delivered meanwhile).

### 9.2 Repository settings -> CI/CD jobs (adjusting the existing page)

| Field | Description |
| --- | --- |
| Job name | Required, e.g. `ci`. It is the prefix of full check names; cannot be changed after creation |
| Integration | Dropdown listing only enabled ones (already implemented) |
| Trigger path | Appended to the integration's base_url; shows a Jenkins Generic Webhook Trigger example |
| **Checks** | An add/remove list, one check per row: key (required, e.g. `lint`) + display name (optional, e.g. `Lint`). A hint explains that "how a check actually runs is written in the repository's Jenkinsfile; this only declares which checks exist" |
| Trigger events | Multi-select: merge request (created / reopened / new commits pushed), branch push |
| Branch filters | Existing |
| Parameters | Existing |
| Timeout (minutes) | Default 60 |
| Enabled | Existing |

The "Jenkins job path" field is renamed and its meaning changed to "Trigger path"; the job name is again a user input (the current UI derived it from the job path). The list page shows the checks of each job.

### 9.3 Branch protection

"Required checks" becomes a multi-select whose options come from the checks declared by all enabled jobs of the repository (`ci/lint`, `ci/test`, ...). A selected check that no longer exists is highlighted in red with the hint "this check is no longer in any job, merging will stay blocked". Implemented in S5 as a checkbox list in `repo_settings/_branch_protection_form` (`branch_protection_policy[required_checks][]`); with no declared check it points to the CI/CD jobs settings.

### 9.4 PR page

- **Merge box**: summarizes "N checks: x passed, y failed, z running". When a required check has not passed, the merge button is disabled and the reasons are listed (failed, running, missing).
- **Checks tab**: grouped by job. The group header shows the job name, the status of the latest trigger, the attempt count, "View in CI" (the main run's `details_url`), and "Rerun all" and "Rerun failed". Each check in the group is one row: status icon, check name, whether it is required, duration, "View logs" (the child check's `details_url`) and a "Rerun" button, and it can be expanded to show the summary. Rerun buttons require repository write permission. A repository with no configured job does not show this tab.
- **Real-time refresh** (S4): the checks panel (`repo_pull_requests/_checks_panel`, frame `pr-checks`) and the merge box summary (`_checks_summary`, frame `pr-checks-summary`) are Turbo Frames carrying `data-cicd-refresh-src` (`GET pull/:iid/checks`, `GET pull/:iid/checks/summary`, `PullRequests::ChecksController`). The page subscribes with `turbo_stream_from pull_request, :checks`. After a run changes and the transaction commits, `Cicd::RunTransitions.broadcast` sends the custom stream action `cicd_refresh` (targets `[data-cicd-refresh-src]`, no template) to `[pull_request, :checks]` and `[repo, :checks]`; the action registered in `app/javascript/application.js` reloads each targeted frame (300 ms debounce), every viewer with their own session.
  - **Not a page morph, as first planned**: the PR page lazy-loads its commits and files tabs (`compare-loader`), keeps Markdown editors and JS-inserted comments, and switches tabs client-side by toggling `hidden`. A page refresh would refetch the whole page (diff stats, conversation) for every viewer on every callback and reset those parts; frame reloads touch only the check markup.
  - **Not `broadcast_refresh_later_to`**: the header also subscribes to the inbox stream, so a refresh action could not be told apart; a dedicated action name keeps the two independent.
  - **Never push partials (`broadcast_replace_later_to`)**: the broadcast is rendered in a background job, which has no request and no current user. The rerun buttons (repository write access) and, from S5, the merge decision are user-dependent; the frames are rendered per request instead.
  - The repository runs list and run page (`repo_cicd`) and the integration delivery log (`team_cicd/_deliveries`, stream `[integration, :deliveries]`, broadcast by `Cicd::IntegrationEvent` after commit) use the same action.
- **Rerun** (S4): `POST pull/:iid/checks/rerun` (`job_id`, `mode` all / failed / single, `check_key`, `request_id` rendered into each button as a fresh UUID), repository write access (`push_code`) on an open pull request; inside the frame it answers with the reloaded panel and a notice ("triggered again" or "nothing to rerun").
- **Links and summaries**: `details_url` renders through `Cicd::HttpUrl.link` (http(s) without credentials; a query is allowed, unlike `HttpUrl.safe` for base URLs); `summary` through `markup_s(..., pipeline: :markdown)` inside `.prose`; `detail.reason` through `cicd.reasons.*`.
- **Commit list, branch list**: show an aggregated status icon on head_sha (optional in the first version, placed in the last slice).

### 9.5 Notifications (optional, placed in the last slice)

When a required check fails, notify the PR author: add the EventBus event `pull_request.checks_failed`, declare it in the Registry, add copy for both locales, with the copy coming from the Presenter. It is also sent out through the existing webhook channel, which requires updating `docs/webhooks.md` and the payload tests.

## 10. Merge gate

`PullRequests::CheckGate.new(pull_request, head_sha: ...).call` (S5) returns a `Result`: `active` (the policy resolved for the target branch has `require_status_checks` on and names required checks), `checks` (one `Check` per required name: `name`, the latest child `run` on `head_sha`, `state` `:passed` / `:pending` / `:failed` / `:missing`), `passed?`, `blocking` and `required_names`.

- For each required check, take the latest child check run for that `check_key` on the head_sha (5.3, `Cicd::CheckResults.latest`).
- Passed: `completed` with a conclusion in `Checks::Run::PASSING_CONCLUSIONS` (`success`, `neutral`, `skipped`, and `warning`, open decision 2 resolved as "passes"). The system only ever sets `cancelled`, `timed_out` and `error`, so a check the system ended never passes.
- Missing (no run on the head, or no enabled job declares the check any more) blocks and is never silently let through; this also holds for a repository without any enabled job.
- Non-required checks are only displayed and do not affect merging.
- **Merge entry points**: today only the Web merges (API v2 keeps merging Web-only, MCP has no merge tool). `Repos::PullRequests::MergeService#validate_required_checks!` evaluates the gate on `diff_refs.head_sha`, the exact commit the merge writes, so no extra merge lock is needed: a push after the evaluation changes the head and the old results no longer apply. Any future merge entry point (API v2, MCP) must go through `MergeService`.
- **Merge box**: the whole box is the frame `pr-merge-box` (`repo_pull_requests/_merge_box_frame`, `GET pull/:iid/merge_box`, `target="_top"` so merge / reopen still navigate the page) and reloads on `cicd_refresh` like the checks panel. While the gate blocks, the banner says "Required checks have not passed", lists each blocking check with its reason and the merge button is disabled; the checks tab marks required checks.
- **Bypass**: none. Branch protection stores `bypasser` members, but no code evaluates them for any rule today, so there is no existing bypass to reuse; adding one (with an audit entry) is a separate decision.

## 11. How Jenkins is triggered and reports back

### 11.1 Survey: how Jenkins is usually triggered

Install counts are the current install counts queried from the Jenkins plugin center API on 2026-10-29.

| Method | Mechanism | Representative plugins (installs) | Conclusion |
| --- | --- | --- | --- |
| SCM-specific webhook | The code platform pushes events to an endpoint provided by a plugin (e.g. `/github-webhook/`); the plugin also discovers branches and PRs, fetches code and reports status automatically | GitHub 210k, Bitbucket Branch Source 63k, GitLab 46k, Gitea 4,677; underlying it is Pipeline: Multibranch 234k | Best experience, but every platform needs a dedicated plugin (see 11.5) |
| Generic webhook | Arbitrary JSON pushed to `/generic-webhook-trigger/invoke?token=...`, variables extracted with JSONPath | Generic Webhook Trigger 35k (still updated in 2026-08) | **Adopted** |
| Jenkins built-in remote trigger | `POST /job/X/buildWithParameters?token=...`, usually also needing a Jenkins user's API token | Bundled with Jenkins core; Build Authorization Token Root 8,908 | Requires storing Jenkins credentials, parameters can only be flat key-values, and the CSRF crumb must be handled; not adopted |
| Git notification + polling | `GET /git/notifyCommit?url=...` makes Jenkins poll immediately; or scheduled `pollSCM` | Git plugin 238k | No PR context and no run id; not adopted |
| Jenkins connects out | Jenkins keeps a long connection to the code platform and listens to an event stream | Gerrit Trigger 5,854 (SSH event stream) | Firewall friendly, but only Gerrit does this |
| Polling a URL | Jenkins requests a URL periodically and builds when the content changes | URLTrigger 1,951 | Niche; can serve as a fallback idea when Jenkins is unreachable (see open decisions) |
| Message queue | Listen to MQ messages to trigger | RabbitMQ Consumer 515 (last released 2018), RabbitMQ Build Trigger 189 (2017), JMS Messaging 86 | Niche, mostly unmaintained; not adopted |
| Kafka | - | No trigger plugin, only Kafka Logs 162, Remoting Kafka 57 (2019) | Not a used pattern |
| Redis | - | No trigger plugin, only Redis Fingerprint Storage 61, JRedis Notifier 34 | Not a used pattern |

The mainstream way to report results is **Jenkins actively calling the code platform's REST API**: GitHub Checks 3,853, `updateGitlabCommitStatus` of the GitLab plugin, the Gitea plugin writing commit status; in the generic case, the HTTP Request plugin (30k) sends requests from the Jenkinsfile, or the Notification plugin (3,116) pushes JSON in a fixed format.

What MQ really solves is the network direction problem (Jenkins is on an internal network and Gitskiff cannot connect in). Deploying a separate middleware for that is not worth it, and an external CI that only speaks HTTP could then not be connected.

### 11.2 Chosen approach

| Direction | Method | Reason |
| --- | --- | --- |
| Gitskiff -> Jenkins (trigger) | **Generic Webhook Trigger**: Gitskiff sends signed JSON to `{base_url}/generic-webhook-trigger/invoke?token=<pipeline token>` (section 7.2) | The standard way to connect a platform Jenkins does not know; no Jenkins account stored in Gitskiff; the token in the URL selects the pipeline, which maps exactly to the job's trigger path; it accepts JSON, so PR context and the `checks` list are complete |
| Jenkins -> Gitskiff (report) | **The Jenkinsfile calls the callback URL** (section 8), reporting check by check, wrapped by the Gitskiff Shared Library | The same pattern as the GitHub and GitLab plugins, where Jenkins actively writes commit status; the token is valid for one trigger only, safer than storing a long-lived PAT in Jenkins; the reporting logic is versioned with the code |

Approaches not adopted: Jenkins' built-in `buildWithParameters` (needs credentials, flat parameters); the Notification plugin (fixed format, callback address configured per job, cannot carry a per-trigger token, cannot report per check); MQ, Kafka, Redis (see the table above).

One Gitskiff job maps to **one pipeline** on Jenkins, and each check in the pipeline maps to a stage in the Jenkinsfile (stages can run in parallel). The branch, `head_sha`, PR information and `checks` are all in the payload, so one pipeline can serve all branches and PRs without Multibranch.

### 11.3 Integration steps

1. Install **Generic Webhook Trigger** on Jenkins. Nothing else is needed for callbacks: the Shared Library calls back from the controller with the JDK HTTP client (S6; the HTTP Request plugin and `curl` were dropped: no extra plugin, and the token never appears in a command line).
   - In Global configuration -> Generic Webhook Trigger -> **Whitelist**, add Gitskiff's address and enable **HMAC verification**: request header `X-Gitskiff-Signature`, algorithm HmacSHA256, secret is a Secret text credential identical to the integration's `signing_secret`. Requests with a wrong signature are then rejected before the build is queued. Note: once the whitelist is enabled it applies to all jobs that use GWT.
   - During implementation, verify whether GWT accepts the `sha256=` prefix. If not, change this integration's `value_template` to `{signature}` (the existing HMAC configuration supports changing it); do not change what is signed.
   - Turn off GWT's `printPostContent` and `printContributedVariables`, otherwise the whole payload (including callback_token) is printed into the build log.
2. In Jenkins Global configuration -> Global Pipeline Libraries, add the Gitskiff Shared Library (library name `gitskiff`). The library file lives in the Gitskiff repository at `integrations/jenkins/shared-library/vars/gitskiff.groovy`; users can import it into their own library repository.
3. Create a pipeline, choose "Pipeline script from SCM", and read the Jenkinsfile from the repository (it reads the PR head, with the branch parameter taken from the payload's `head_sha`, see 12.1). For the `gitskiff` library in Global Pipeline Libraries, turn off "Allow default version to be overridden", which prevents a Jenkinsfile from switching to another library version with `@Library('gitskiff@<other version>')`. Configure Generic Webhook Trigger: set the token to `gitskiff-ci`, and use JSONPath to extract the variable `GITSKIFF_PAYLOAD=$` (the whole payload, parsed by the Shared Library).
4. Gitskiff repository: in the CODEOWNERS of the **target branch**, assign owners for `/Jenkinsfile` (and, if any, the directory of CI entry scripts that the Jenkinsfile calls directly) and for `/CODEOWNERS` itself; see 12.1.
5. Gitskiff: set the integration's base_url to `http://jenkins.gitskiff.test:8080`; set the job name to `ci`, the trigger path to `/generic-webhook-trigger/invoke?token=gitskiff-ci`, and the checks to `lint`, `i18n`, `test`.
6. The Jenkinsfile in the repository:

```groovy
@Library('gitskiff') _

pipeline {
  agent any
  stages {
    stage('Start')    { steps { script { gitskiff.start() } } }      // main run -> in_progress + details_url
    stage('Checkout') { steps { script { gitskiff.checkout() } } }   // clone_url + head_sha
    stage('Checks') {
      parallel {
        stage('Lint') { steps { script { gitskiff.check('lint') { sh 'bin/rubocop' } } } }
        stage('I18n') { steps { script { gitskiff.check('i18n') { sh 'bundle exec i18n-tasks missing' } } } }
        stage('Test') { steps { script { gitskiff.check('test') { sh 'bin/rails test' } } } }
      }
    }
  }
  post {
    always { script { gitskiff.finish() } }                           // main run -> completed
  }
}
```

### 11.4 Responsibilities of the Shared Library (`vars/gitskiff.groovy`)

| Method | Behavior |
| --- | --- |
| `start()` | Parses `GITSKIFF_PAYLOAD` and keeps `callback_url` / `callback_token` in Groovy variables; checks `sent_at` and ends the build directly if it is more than 5 minutes old (the signature has already been verified by the GWT whitelist, section 7.2); reports the main run as `status: in_progress`, `external_id: "${JOB_NAME}#${BUILD_NUMBER}"`, `details_url: BUILD_URL` |
| `checkout()` | Checks out using `clone_url` and `head_sha` from the payload; the credential id is passed in as a parameter |
| `requested(key)` | Returns whether `key` is in this trigger's `run.checks` |
| `check(key, Map opts = [:]) { body }` | If not requested, skips directly and does not report. If requested, first reports the check as `in_progress` (with the log link of the current stage), then runs `body` inside `withEnv(['GITSKIFF_PAYLOAD='])` (check commands cannot read callback_token, see 12.1): on normal completion it reports `success`; on an exception it reports `failure` with a summary of the exception message in `summary`, then by default rethrows so that the stage fails (with `opts.failBuild = false` the build is not failed); when `currentBuild` is aborted it reports `cancelled` |
| `finish()` | Maps `currentBuild.currentResult`: SUCCESS -> success, UNSTABLE -> warning, FAILURE -> failure, ABORTED -> cancelled, NOT_BUILT -> skipped; reports the main run as `status: completed`. Checks that are still unreported are marked cancelled by Gitskiff as in 6.2 |
| Common logic | The callback URL and token stay in the library's state on the controller (read from `GITSKIFF_PAYLOAD` once, never put into an environment variable, a command line or the log); callbacks run in `@NonCPS` code with `HttpURLConnection` and a 10-second timeout; a failed report only logs a warning and does not fail the build; when the callback returns 404 (main run already finished), reporting stops |

When Jenkins crashes, an agent goes offline, or a build is killed forcefully, `post` does not run; Gitskiff's timeout sweep then marks the main run and the unfinished checks as `timed_out` (6.2), so reporting does not need to be absolutely reliable.

Other CIs that do not use Jenkins implement sections 7 and 8 themselves: read `run.checks`, call back each item in `checks[]`, and finally call back the main run as completed.

### 11.5 Why not an SCM-specific plugin

The Jenkins plugins for GitHub, GitLab and Gitea, besides receiving webhooks, also discover branches and PRs (Multibranch), fetch code with platform credentials, and report status automatically. The experience is best, but it requires a plugin on Jenkins that knows the platform. Gitskiff has only two ways to take this route:

| Way | Cost |
| --- | --- |
| Write a Gitskiff plugin for Jenkins in Java (SCM API + Branch Source API) | Large effort; users have to install it; it must be maintained for a long time against Jenkins versions; publishing to the plugin center requires review |
| Make Gitskiff compatible with Gitea's webhook, repository / branch / PR API and commit status API, and use the existing Gitea plugin directly | No Java, but Gitskiff must keep following the Gitea API for a long time; incompatible details become hard-to-diagnose problems |

Not done in the first version. When Multibranch auto-discovery is needed later, pick one of these two. Gitskiff's run model and callback interface do not need to change; it is just one more way to connect.

## 12. Security

| Risk | Mitigation |
| --- | --- |
| Forged callback | A random token per trigger (32 bytes); only its SHA-256 is stored in the database; constant-time comparison; invalidated once the main run is terminal; the URL contains only the main run id |
| Forged trigger | Outbound HMAC signature over the body (which contains `delivery_id` and `sent_at`); optional Bearer authentication |
| SSRF | Reuse the webhook private network blocking; a private CI address is allowed only if it is in the admin-maintained `cicd.allowed_hosts` |
| Secret leakage | The payload contains no secrets; sensitive key names are forbidden in parameters (already implemented); inbound logs are redacted and Authorization is not recorded |
| XSS / malicious links | `summary` is rendered after sanitizing; `details_url` allows only http(s) |
| Resource exhaustion | Callback body <= 64 KB; `checks[]` <= 50 items per callback and child checks <= 50 per trigger; callbacks are rate limited per main run; logs are cleaned after 30 days |
| **PR modifies the Jenkinsfile** | See 12.1: the Jenkinsfile is governed by CODEOWNERS, and changes to it must be approved by a Code Owner before merging |
| Tampering with check results | A callback can only write the main run of this trigger and its child checks; it cannot forge results of other jobs or other head_shas. But **the results on this PR's head_sha are exactly what the gate reads**, so the measures in 12.1 are also needed: Jenkinsfile changes need Code Owner approval, and check commands cannot get the callback_token |
| Permissions | Integrations belong to team admins (CI/CD settings permission bit); jobs belong to repository admins; reruns require repository write permission |

### 12.1 Jenkinsfile trust boundary

**Problem**: the pipeline reads the Jenkinsfile at the PR head, and the callback token is in the build's environment variables. Without controls, a PR author only needs to change the Jenkinsfile to `gitskiff.check('test') { }` (empty body), or simply curl the callback to report `success`, and `ci/test` "passes". The required checks would then be meaningless.

**Decision**: still read the PR head (checks evolve with the PR, and adding a check does not have to wait for a merge), and close the hole with the following three measures:

| Measure | How | Basis (existing code) |
| --- | --- | --- |
| The Jenkinsfile is governed by CODEOWNERS | The CODEOWNERS of the target branch assigns owners (usually repository admins or a platform group) for `/Jenkinsfile`, for the CI entry scripts the Jenkinsfile calls directly (if any), and for `/CODEOWNERS` itself. A PR that changes these files must be approved by a Code Owner before it can merge | `Repos::CodeOwners::MatchService` reads CODEOWNERS from the **target branch** commit, so the PR author cannot delete this rule within their own PR; `PrReviewable#review_poll_passed?` requires all matched Code Owners to approve; `ReloadDiffsService#reset_stale_approvals` invalidates old approvals on a new push, so quietly changing the Jenkinsfile after approval is blocked again |
| Check commands cannot get the token | In `start()` the Shared Library keeps the token in a Groovy variable (on the controller only), and when running the body of each `check` it clears the environment variable with `withEnv(['GITSKIFF_PAYLOAD='])`. Even if tests or scripts modified in the PR are executed, they cannot read the token and cannot report `success` for other checks | Section 11.4 |
| The library version cannot be overridden | The `gitskiff` library has "Allow default version to be overridden" turned off | Section 11.3 |

**Accepted residual risks**:
- CODEOWNERS governs which checks run and how they are reported, not the content of the checks. For example, a PR that deletes tests or loosens `.rubocop.yml` is handled by normal code review, the same as the GitHub Actions model.
- A modified Jenkinsfile is executed on Jenkins **before approval**, so it may still read credentials that the pipeline can use in Jenkins. On the Jenkins side this pipeline must use least-privilege credentials (a read-only deploy key, etc.); the integration guide states this.
- On the Gitskiff side, reading the PR head and CODEOWNERS go together. The integration guide states that a repository without CODEOWNERS should make Jenkins read the Jenkinsfile on the target branch. The first version does not enforce in Gitskiff that CODEOWNERS is configured; S6 decides, depending on effort, whether the job settings page shows a hint when the `/Jenkinsfile` rule is missing.

## 13. Implementation slices (estimated in AI coding days)

| Slice | Content | Acceptance | Estimate |
| --- | --- | --- | --- |
| S0 Cleanup (**done**) | Delete the 11 tables, 5 columns and related indexes (new migration), models, associations, pages, routes, locale keys and tests per 5.5; rewrite `docs/cicd_design.md` for v8. Done in migration `db/migrate/20261031000001_drop_unused_cicd_result_models.rb` (drops the 11 tables; removes `check_runs.reports_state`, `correlation_key`, `provider_updated_at`, `provider_data`, the indexes `uq_check_run_correlation_key` and `uq_check_run_external_attempt`, and `cicd_integrations.inbound_token` with its unique index). The user runs it manually; `db/schema.rb` updates after they run it. `uq_cicd_external_project` is intentionally not removed here (S1) | Remaining CI/CD tests pass; `i18n-tasks missing` / `unused` show no new issues; `bin/rails routes` no longer has report and environment routes; after the user runs the migration, `schema.rb` has only the 4 CI/CD tables | 0.5 |
| S1 Models and configuration (**done**, migration not yet applied) | Done in `db/migrate/20261031000002_prepare_cicd_v8_runs.rb` (the user runs it). Migration: `check_runs.callback_token_digest`, drop the unique index on `external_project_id` (`uq_cicd_external_project`); integration config changes to base_url / signing_secret / auth_token_secret; job gets checks, events, timeout_minutes, and the job name goes back to user input; `cicd.allowed_hosts` system setting | Existing CI/CD unit tests pass after updating; old configuration remains readable; check name validation | 0.75 |
| S2 Sending (**done**) | `Cicd::TriggerJob` (EventBus listener) and `Cicd::Trigger`, creation of main run and child check runs and idempotency keys (source event id / rerun request_id, attempt computed inside the job row lock), computing `checks` by source (all / failed / single / reopened only fills in not-yet-successful ones), superseding old runs, `Cicd::DispatchJob` (signature, retries, delivery log), send test | The same `NotifyEvent` delivered twice, a rerun request submitted twice, and concurrent run creation each produce only one main run and one delivery; retries exhausted -> main run and child checks error; private network blocking and allowlist; signature matches the GitHub format (`sha256=hex(HMAC(body))`) and can be verified independently | 1 |
| S3 Receiving and state machine (**done**) | `/api/v1/hooks/cicd/runs/:id`, token verification, state advancing and interaction of main run and child checks (6.2), creation of undeclared checks, timeout sweep cron, automatic wrap-up after the main run completes | Out-of-order, duplicate and backward callbacks; 404 after terminal state; some checks not reported -> cancelled; queue timeout and run timeout; concurrent callbacks | 1.5 |
| S4 PR UI and real-time refresh (**done**) | Checks tab (grouped by job, rerun single / failed / all), merge box summary, `broadcast_refresh_later_to` + morph refresh, integration delivery log page, job form (check list) | Renders in both languages; the page updates after a state change without a manual reload, and with two users open at the same time, one with and one without write permission, each sees the correct merge button and rerun button; a comment being typed is not cleared by a refresh (verified manually by the user) | 1 |
| S5 Merge gate (**done**, migration not yet applied) | `PullRequests::CheckGate`, wire into the three merge entry points, branch protection multi-select of required checks that flags invalid entries, OpenAPI and API integration tests; replace the v7 rule fields still in `PullRequests::GateRules` (findings, metrics, freeze windows) with the `{ "version": 2, "required_checks": [...] }` format | Missing, running, failed and system-set cancelled all block; after a single-check rerun the latest result is used; after a new push the old success no longer counts; an API merge is blocked | 1 |
| S6 End to end and wrap-up (**done** except the user-run end-to-end checklist and the optional parts) | Gitskiff Shared Library (`integrations/jenkins/shared-library`), local Jenkins stack (`docker/jenkins/casc.yaml`) preconfigured with Generic Webhook Trigger (including the HMAC whitelist) and the library, a `/Jenkinsfile` rule added to the repository CODEOWNERS, the Jenkinsfile in the repository root runs the three checks lint / i18n / test end to end, commit status icons, failure notification (optional), docs update (including the Jenkins integration guide) | Full flow PR -> Jenkins -> per-check reporting -> gate works; a single-check rerun executes only that check; a forcibly aborted build is covered by the timeout; a trigger with a wrong signature is rejected by GWT and produces no build; a PR that modifies the Jenkinsfile cannot merge before Code Owner approval; check commands cannot read callback_token | 1.5 |

Total about **7 AI coding days**. Migrations are only generated as files; the user runs them manually.

## 14. Relationship to existing code

| Existing | v8 handling |
| --- | --- |
| `TeamCicdController` and the integration form (JSON editor) | Keep the page, change the config fields; add send test and the delivery log |
| `RepoCicdSettingsController` and the job page (just reworked on 2026-10-29) | Keep the list / create / edit structure; adjust fields per 9.2 and add the check list; keep the "create a replacement job when changing integration" logic |
| `Cicd::Configuration` (locked save, refuse deactivation when busy) | Keep |
| The runs list and detail page of `RepoCicdController` | Keep as repository-level history; the detail page changes to show the main run and its child checks. The reports and environments pages, routes and models are already removed by S0 |
| Root `Jenkinsfile` (local CI stack with lint, i18n, api-docs, go-test, integration test) | S6 switches it to the Shared Library, wrapping each stage in `gitskiff.check(...)`, as a reference example |
| v7's API v2 `check_runs` reporting endpoint (planned, never implemented) | Not in the first version; add it later if a "report directly without a trigger" scenario is needed |
| v7's 11 tables and their models, pages and tests | Already removed by S0 (5.5) |
| `PullRequests::GateRules` | Still has the v7 rule fields (findings, metrics, freeze windows) until S5 replaces the format with `{ "version": 2, "required_checks": [...] }` |
| `docs/cicd_design.md`, `docs/cicd_imp.md` | This document is the v8 design; the implementation log continues to be appended to `docs/cicd_imp.md` |

## 15. Open decisions

1. ~~Keep or delete the frozen tables~~ **Decided (2026-10-29)**: delete, see 5.5 and slice S0 (S0 is done).
2. ~~Whether `warning` (Jenkins UNSTABLE) lets the gate pass~~ **Decided (S5)**: it passes (`Checks::Run::PASSING_CONCLUSIONS`).
3. Whether `strict_status_checks` (require CI to run on the latest target branch) is needed: not in the first version.
4. When a new push supersedes an old run, whether to send `check_run.cancel_requested` to tell CI to stop: the first version only marks it cancelled locally.
5. Whether the generic Webhook and Jenkins providers need to be distinguished: in the first version they differ only in copy and examples.
6. Validity period of the callback token: currently "until the main run is terminal, plus the run timeout as a backstop". Whether to also set an absolute upper bound (for example 24 hours).
7. Whether the integration form becomes plain fields or keeps the JSON editor.
8. **When Gitskiff cannot reach Jenkins** (Jenkins is on an internal network with no inbound channel): the alternative is a pull mode, where Gitskiff provides a "pending runs" interface and Jenkins pulls it periodically (URLTrigger or a scheduled pipeline). Not in the first version; for now `cicd.allowed_hosts` covers the case where Gitskiff can reach Jenkins.
9. **Multibranch auto-discovery**: Gitea API compatibility or a Jenkins plugin (11.5), to be decided when a user needs it.
10. ~~Which ref the Jenkinsfile is read from~~ **Decided (2026-10-31)**: read the PR head, with the Jenkinsfile governed by CODEOWNERS, see 12.1. A repository without CODEOWNERS should read the target branch; this is stated in the integration guide.
11. Whether reporting an undeclared check may create one (5.3; currently allowed but it cannot be a required check), or is always rejected to keep the contract strict.
