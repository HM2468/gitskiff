# CI/CD design and implementation tracking

This is the repository reference for Gitskiff's CI/CD integrations, check results, PR merge gates, and deployment tracking. It captures the core decisions from the seventh-edition design dated October 23, 2026.

- Source: [Joplin design](joplin://x-callback-url/openNote?id=b1fb5b849c844d8a83e0879f15450b75).
- Synchronized: October 25, 2026. This is an English synthesis; the migration and models define exact persisted fields and constraints.
- Current implementation: persistence, team configuration/job binding UI, team ownership/capability guards, conditional repository check/report/environment read pages and a read-only current-head PR Checks tab exist. Runtime ingestion, report import, gate evaluation, merge integration, adapters, public APIs/events, private artifact downloads, and deployment activation/membership calculation remain planned. Read pages do not establish a working Jenkins integration or merge protection.
- First integration target: a local Jenkins LTS pipeline, a local Docker Registry for application images, and Jenkins/MinIO for other artifacts. This is the next implementation priority. An opt-in validation stack exists ([jenkins_ci.md](jenkins_ci.md)); the end-to-end flow is not implemented yet.
- Product scope: only ordinary repositories in team namespaces support CI/CD. Team Settings owns integration configuration (endpoints, accounts, secrets); each repository's settings own its job bindings, chosen from its team's integrations; repository CI/CD result UI appears only for effectively enabled bindings. New integration/binding/result writes have model guards; future inbound/trigger services must enforce the same boundary with concurrency-safe authorization.
- Implementation plan: [CI/CD implementation plan](cicd_imp.md) tracks detailed delivery and UI acceptance. Update it after each implemented slice; this document remains the domain and contract reference.
- A migration's presence does not establish that it has been applied. Agents must not run migrations automatically or edit `db/schema.rb` by hand.

Keep this reference updated when design or implementation changes. Preserve tracking IDs in follow-up work, distinguish implemented behavior from proposed contracts, and resolve discrepancies with the code explicitly.

## Contents

- [Scope and workflow](#scope-and-workflow)
- [Team ownership, configuration, and UI visibility](#team-ownership-configuration-and-ui-visibility)
- [Domain names and model inventory](#domain-names-and-model-inventory)
- [Relationships](#relationships)
- [JSONB and persistence boundaries](#jsonb-and-persistence-boundaries)
- [Check identity and lifecycle](#check-identity-and-lifecycle)
- [Reports and normalized results](#reports-and-normalized-results)
- [PR gates and audited exceptions](#pr-gates-and-audited-exceptions)
- [Deployment history and membership](#deployment-history-and-membership)
- [Planned integration contracts](#planned-integration-contracts)
- [First integration: local Jenkins and artifact storage](#first-integration-local-jenkins-and-artifact-storage)
- [User experience and native review](#user-experience-and-native-review)
- [Implementation tracking and verification](#implementation-tracking-and-verification)
- [Open decisions](#open-decisions)

## Scope and workflow

Gitskiff owns the code-hosting side of CI/CD: normalize results, display findings, enforce merge policy, accept generic reports, record deployments, and trace **ticket → PR → check → deployment**. Third-party systems execute checks and deployments. Any script can report through the generic API without a platform adapter.

```text
Push / PR event → third-party execution
  → signed webhook → sanitized integration event → adapter ingestion
  OR generic API → idempotent run creation and updates
  → declared report manifest → validated, atomic report publication
  → completed execution + ready required reports → gate evaluation
  → PR display, notifications, and final merge-time validation
```

Deployment reports record a target SHA and environment. Activation updates the current pointer; an asynchronous builder publishes complete PR membership. Existing PR-to-ticket associations provide ticket delivery views.

Out of scope: runners, pipeline YAML engines/scheduling, execution-variable/secret/cache management, deployment orchestration/approval workflows, rollback execution, artifact/package registries, and full log storage. Large files normally remain external/object-storage references. Integration credentials still require safe storage.

## Team ownership, configuration, and UI visibility

### Team-only integrations

CI/CD is supported only for ordinary repositories whose namespace belongs to a team. Personal-namespace repositories cannot configure or bind integrations, trigger CI/CD, or accept CI/CD check/report/deployment writes. Generic reporting and provider callbacks must enforce the same boundary; they are not exceptions. Native review, if introduced under this design, follows the same scope.

Create integrations with `scope_type: team` and the owning team's ID derived server-side. A repository binding must belong to that exact team; no implicit assignment to all repositories, cross-team bindings, or inherited assignment to child teams. Moving a repository to another team or a personal namespace invalidates its old bindings until explicitly reconfigured by an authorized target-team manager. Preserve historical records without carrying over credentials or granting the destination access to the old team's configuration.

The database schema retains `global`, `team`, and `repo` scope values for compatibility, but new integration creation accepts team scope only. `Cicd::Integration#scoped_to_repo?` now requires exact team ownership and an ordinary team repository; legacy global/repo integrations cannot enable repository UI or create bindings. Review legacy records before rollout without silently deleting history. Future ingress/trigger services must reauthorize current ownership and enabled bindings under consistent locks. No migration has been applied by this work.

### Integrations in Team Settings, job bindings in repository settings

Configuration is split by who owns it (decided 2026-10-29, replacing the earlier "Team Settings owns everything" arrangement):

- **Team Settings → CI/CD** manages the team's Jenkins integrations: name, enabled state, endpoint, account and secrets, behind the team `cicd` setting permission. One integration serves any number of the team's repositories, so credentials are stored and rotated once and never reach repository admins. Its edit page lists the repositories bound to it, read-only, each linking to that repository's settings.
- **Repository settings → CI/CD** (`RepoCicdSettingsController`) manages the repository's own job bindings, behind the repository `setting` permission (repo admin). A binding picks one of the repository's enabled team integrations by name only, never its endpoint or secrets, and sets the Jenkins job path, branch filters, non-secret job parameters and enabled state. The immutable `binding_key` (check key) is taken from the job path on creation and is not shown as a field. Choosing another integration on the edit page never mutates the binding (check runs record both its integration and binding): it disables the binding, keeping its history, and saves a replacement with the same `binding_key` on the selected integration, reusing an earlier disabled one if it exists. A repository can have several bindings, including several jobs on one integration distinguished by `binding_key`. The page exists for ordinary team repositories only; with no team integration it explains that a team admin has to add one first.

The authorized settings entry points stay discoverable without any existing binding. Personal settings never get a CI/CD editor. Repository-specific merge policy remains in the existing branch-protection settings.

### Repository UI visibility

Use one shared server-side capability calculation. A repository has effective CI/CD configuration only when its namespace is a team namespace, its owning team matches the integration's team scope, and at least one explicit binding and its integration are both enabled. Scope matching alone, historical runs, or an integration with zero assigned repositories do not enable the repository UI. Branch filters affect execution, not whether configuration exists.

Only effectively configured repositories show CI/CD navigation, check badges, PR checks panels, CI/CD merge-status details, new gate-rule editors, environment/deployment pages, and related ticket/sprint delivery UI. Each surface additionally requires its normal resource-read/action authorization. An enabled repository with no runs shows an honest empty/pending state; missing runs or reports never imply success. Personal and unconfigured repositories show none of these new elements, including setup prompts in ordinary repository pages.

Disabling the last effective binding hides normal repository CI/CD entry points and rejects normal CI/CD result/history page requests. Disabled integrations stay manageable in Team Settings and disabled bindings in the repository's settings. Preserve history for retention/audit, with any future administrative history access separately authorized. The delivered configuration/transfer guards conservatively reject changes while checks are running, reports are pending, or deployments are running; completed report failures do not permanently block changes. Transfers disable old bindings. Future callback routing and execution creation must share an explicit locking/reconciliation contract so races cannot bypass changed ownership or enablement.

Visibility never authorizes a merge. Disabling or unbinding a required integration must not silently pass or remove its existing required-check rules. Preserve those rules and block the merge until configuration or policy is deliberately resolved. If normal CI/CD panels are hidden, show a generic actionable merge-block reason to authorized users and link to the appropriate policy/settings page without exposing provider details. Other branch-protection and review checks remain independently enforced.

See [the UI implementation plan](cicd_imp.md) for delivered page structure, permission/visibility cases, remaining work and acceptance evidence. Configuration and read pages exist; the merge-safety requirements above still require the real evaluator and shared Web/API/MCP enforcement. No enforcement editor or bypass action is exposed while that backend is absent.

## Domain names and model inventory

Name each business domain separately:

- `Cicd` / `cicd_*`: CI/CD platform instances, repository bindings, and message history shared by checks and deployments.
- `Checks` / `check_*`: commit executions and normalized results, including direct status reports and native review.
- `PullRequests`: gate evaluation and rule schemas. `PrGateOverride` uses `pr_gate_overrides` and retains `pull_request_id`.
- Deployment models retain their top-level domain names.

`cicd_integrations` is specific to CI/CD. Future notification, ticketing, or identity integrations belong to their own domains. A general plugin platform is unnecessary here. Earlier `ci_*` and `pull_request_gate_overrides` names are superseded.

The design adds **15 tables** and modifies **one existing table**. This inventory summarizes responsibilities rather than listing every column.

| Table | Rails model | Key relational/lifecycle data | JSONB |
| --- | --- | --- | --- |
| `cicd_integrations` | `Cicd::Integration` | Provider/name, stored global/team/repo scope (product supports team only), inbound token, bot user, enabled | `config` |
| `cicd_integration_repos` | `Cicd::IntegrationRepo` | Integration/repo, binding key, external project, enabled | `config` |
| `cicd_integration_events` | `Cicd::IntegrationEvent` | Integration/repo, direction, delivery ID, processing state, attempts, retry/processed times | `request`, `result` |
| `check_runs` | `Checks::Run` | Repo, optional integration/binding/PR/parent/actor, source/check identity, name/kind, head/base SHA, external ID, attempt, idempotency/correlation keys, execution/provider times, status/conclusion, report readiness | `detail`, `provider_data` |
| `check_steps` | `Checks::Step` | Run, optional parent, external ID, attempt, position, lifecycle/provider time | `detail`, `provider_data` |
| `check_reports` | `Checks::Report` | Run, report key, format, digest, import state/time | `detail` |
| `check_findings` | `Checks::Finding` | Run/report, optional step, finding/tool keys, path, level, severity, fingerprint | `detail`, `provider_data` |
| `check_test_results` | `Checks::TestResult` | Run/report, optional step, case key, result, fingerprint | `detail` |
| `check_metrics` | `Checks::Metric` | Run/report, metric key, finite numeric value | `detail` |
| `check_artifacts` | `Checks::Artifact` | Run, optional step, stable artifact key, expiry | `detail` |
| `check_finding_dismissals` | `Checks::FindingDismissal` | Repo/source/tool/fingerprint, user, expiry/revocation | `detail` |
| `pr_gate_overrides` | `PrGateOverride` | PR/user/head, action, context digest, expiry/revocation | `detail` |
| `branch_protection_policies` (modified) | `BranchProtectionPolicy` | Existing branch protection columns | Added `status_check_rules` |
| `deployment_environments` | `DeploymentEnvironment` | Repo/name, current deployment pointer | `detail` |
| `deployments` | `Deployment` | Repo/environment, optional integration/run/actor/previous deployment, source/SHA/external ID, idempotency, status, activation/finish/provider times, membership state | `detail`, `provider_data` |
| `deployment_pull_requests` | `DeploymentPullRequest` | Deployment/PR; complete membership snapshot | None |

Concise `integration_id` / `integration_repo_id` foreign keys explicitly reference `Cicd` models/tables through `class_name` and `to_table`. A repository may have multiple jobs on one integration, distinguished by `binding_key`.

## Relationships

Core persisted associations appear below, including nullable links. User/actor associations and some repository edges are omitted for readability. Rule selectors, dismissal matching, and audit snapshot IDs are logical references rather than foreign keys to a particular result.

```mermaid
erDiagram
    repos ||--o{ cicd_integration_repos : binds
    cicd_integrations ||--o{ cicd_integration_repos : configures
    cicd_integrations ||--o{ cicd_integration_events : exchanges
    repos o|--o{ cicd_integration_events : contextualizes
    repos ||--o{ check_runs : checks
    cicd_integrations o|--o{ check_runs : supplies
    cicd_integration_repos o|--o{ check_runs : routes
    pull_requests o|--o{ check_runs : trigger_context
    check_runs o|--o{ check_runs : parent
    check_runs ||--o{ check_steps : contains
    check_steps o|--o{ check_steps : parent
    check_runs ||--o{ check_reports : imports
    check_runs ||--o{ check_findings : records
    check_reports ||--o{ check_findings : publishes
    check_steps o|--o{ check_findings : locates
    check_runs ||--o{ check_test_results : records
    check_reports ||--o{ check_test_results : publishes
    check_steps o|--o{ check_test_results : locates
    check_runs ||--o{ check_metrics : measures
    check_reports ||--o{ check_metrics : publishes
    check_runs ||--o{ check_artifacts : references
    check_steps o|--o{ check_artifacts : produces
    repos ||--o{ check_finding_dismissals : scopes
    repos ||--o{ branch_protection_policies : protects
    pull_requests ||--o{ pr_gate_overrides : audits
    repos ||--o{ deployment_environments : defines
    repos ||--o{ deployments : records
    deployment_environments ||--o{ deployments : history
    deployment_environments o|--o| deployments : current_pointer
    cicd_integrations o|--o{ deployments : reports
    check_runs o|--o{ deployments : precedes
    deployments o|--o{ deployments : previous
    deployments ||--o{ deployment_pull_requests : snapshots
    pull_requests ||--o{ deployment_pull_requests : included
```

Composite foreign keys enforce same-run report/result and step/result ownership, same-run step parents, binding integration/repository ownership, parent-run repository ownership, deployment environment repository ownership, same-repository deployment runs, and same-environment current/previous pointers. Models additionally validate PR repository ownership, integration scope, and multi-level cycles.

## JSONB and persistence boundaries

Prefer JSONB for configuration, display text, summaries, locations, links, provider extensions, report statistics, metric units/reference thresholds, rules, human reasons, and audit snapshots. Keep identity, real foreign keys, uniqueness/idempotency, lifecycle, ordering/versioning, expiry, and known core query fields in ordinary columns. Frequent reads alone do not justify promoting a field.

| JSONB field | Ownership |
| --- | --- |
| `config` | System-defined structure; provider-specific `settings` validated by adapters |
| `detail` | System-defined presentation and business metadata |
| `provider_data` | Bounded adapter-owned extensions |
| `request`, `result` | Sanitized event input and processing output |
| `status_check_rules` | Versioned gate-rule schema |

These columns are non-null objects with `{}` defaults; declared nested fields may contain arrays. Use [JsonbFields](../app/models/concerns/jsonb_fields.rb) and the schemas in [Cicd](../app/models/cicd/schema.rb), [Checks](../app/models/checks/schema.rb), [gate rules](../app/models/pull_requests/gate_rules.rb), and [deployments](../app/models/deployments/schema.rb). Unknown system fields are rejected; failed casts produce errors. Current global bounds are 1 MB, depth 12, and 10,000 array items, with smaller per-field limits.

Evolve schemas compatibly: accept a new field, backfill if necessary, then require it. JSONB still needs data migration strategies. Avoid blanket GIN indexes; index actual queries and promote stable constraint/query fields when justified. Finding path lookup uses run plus `md5(path)` with an exact-path comparison to avoid oversized UTF-8 B-tree entries.

Declared integration secrets use existing Active Record Encryption on normal saves. Accessors return `[FILTERED]`; serialization omits secret keys. Adapters explicitly call `integration.secret_value(:config, :api_token_secret)`. Re-submitting an unchanged secret or mask preserves ciphertext. Existing encryption keys must be configured; bulk SQL must not bypass encryption.

Named sensitive fields are redacted recursively on normal saves/serialization. Ingress must sanitize free text and URLs too. Verify signatures on original bytes **before** sanitizing. Large reports, logs, and artifacts belong in object storage; avoid copying payloads across event/run/report/finding rows.

## Check identity and lifecycle

1. A run is **one execution attempt**. Stable identity is `(source_key, check_key)`; name is display only. Derive source server-side as `cicd_integration:<id>` or `reporter:<id>` from authenticated authority.
2. External IDs include the true project/job namespace, e.g. `project123/pipeline456`; build numbers alone are not globally unique. Retries preserve history as separate attempts.
3. POST creates a stable run ID idempotently; PATCH updates that run. Never upsert a vaguely matched latest row by name. Identity is immutable. A new requested rerun gets a new correlation key.
4. Select latest execution/attempt for current head by `execution_created_at`, attempt, and ID, not callback arrival or `updated_at`. New pending attempts supersede old success. Ingestion needs provider-version checks and locks/conditional updates; reconcile timestamp/version ties with the provider.
5. Results belong to repo + commit SHA. Optional PR linkage is trigger context; results can serve multiple PRs, each with its own base/freshness comparison.

Status is `queued`, `waiting`, `in_progress`, or `completed`. Only completed runs have a conclusion: `success`, `failure`, `neutral`, `warning`, `cancelled`, `skipped`, `timed_out`, `action_required`, or `error`. Planned `Checks::StatusMapping` must normalize actual provider payloads.

Success/neutral/skipped normally pass status evaluation; warning passes unless configured otherwise. Pending execution never passes; required reports/metrics cannot be silently skipped. `stale` is a computed PR/base relationship, not an execution conclusion. Model terminal-state guards do not implement concurrent version arbitration.

## Reports and normalized results

Execution completion and result readiness are independent. Run `reports_state` is `pending`, `ready`, or `failed`; report state is `pending`, `importing`, `ready`, or `failed`.

- Declare logical keys in `detail.expected_reports`. Status-only runs explicitly declare none and become report-ready. Freeze the manifest once execution completes.
- `(run_id, report_key)` is unique. Same key/digest retries reuse the record. Changed content conflicts and requires another attempt, never silently overwriting published results.
- Validate/parse, then write derived rows and report-ready atomically. Lock the run when publishing aggregate manifest readiness. Emit events after commit; replay/recomputation must be safe.
- Gates/statistics read published reports only. Missing/pending/failed/deleted data must never imply zero findings or a passing metric. Model validation does not implement importer transactions or HTTP conflict semantics.

A finding key identifies an occurrence in one report; a fingerprint identifies an issue across executions under source/tool namespaces. Findings do not duplicate repo/head or store universal `introduced` flags. Compute new issues against a reliable ready baseline for the PR's current base and same source/tool. Missing baseline is unknown; the proposed gate default blocks unless explicitly allowed.

Dismissals match repo/source/tool/fingerprint across heads; expired/revoked dismissals do not apply. Unreliable fingerprints cannot support automatic cross-run dismissal. The partial unique index excludes revoked rows, not expired rows: revoke an old row before regranting to preserve history.

Initially store failed/error/skipped test cases plus complete aggregate statistics. An absent passed-case row proves neither execution nor success; accurate flaky rates need complete or defined sampled history. Metrics must be finite; duplicate keys require explicit aggregation or conflict. Policy thresholds are authoritative, provider thresholds only references. Artifacts have stable keys, external/object references, and expiry; cleanup coordinates storage and database state.

## PR gates and audited exceptions

Rules stay in `branch_protection_policies.status_check_rules`, validated by `PullRequests::GateRules`. An illustrative version-1 policy:

```json
{
  "version": 1,
  "required_checks": [
    {"source_key": "cicd_integration:42", "check_key": "backend/tests"},
    {"source_key": "cicd_integration:43", "check_key": "security/scan"}
  ],
  "warning_blocks": false,
  "missing_baseline": "block",
  "findings": [{
    "source_key": "cicd_integration:43", "check_key": "security/scan",
    "tool_key": "semgrep", "max_introduced": {"high": 0, "critical": 0},
    "unknown_severity": "block"
  }],
  "metrics": [{
    "source_key": "cicd_integration:42", "check_key": "backend/tests",
    "key": "new_coverage", "comparator": "gte", "threshold": 80, "missing": "block"
  }],
  "require_linked_ticket": true,
  "linked_ticket_states": [12, 13],
  "freeze_windows": [{
    "sprint_id": 42,
    "from": "2026-11-01T00:00:00+08:00", "to": "2026-11-04T00:00:00+08:00"
  }]
}
```

Planned `PullRequests::GateEvaluator.new(pull_request).call` returns pass/fail, context digest, selected checks/run IDs, missing/pending/stale states, rule outcomes, and applied overrides. It reads current head/base, policy, latest source/check runs, ready reports, baselines, dismissals, metrics, tickets, and sprint rules.

`require_status_checks` remains the master switch. Strict freshness requires the actual tested target-base SHA; a claimed rebase is insufficient. Merge-ref tests need verified tested-SHA context. During migration, union legacy `required_status_check_contexts` with new requirements. Ambiguous names/unknown sources cannot satisfy a check. Wildcards must be source-scoped; zero matches cannot pass. Freeze windows require offsets and use `[from, to)`.

Overrides have two actions:

- `mark_passed`: scoped, revocable, expiring permission bound to `context_digest` covering head/base, policy, selected runs/reports, and relevant input versions. Reruns, report/policy changes, and target changes invalidate it.
- `bypass_merge`: audit of one actual merge, not reusable permission. Preserve actor, original reason, and snapshot; revocation adds time/reason without overwriting history.

Web/API v2/MCP merges share the evaluator. Immediately before merging, re-read actual head/base and inputs using the existing merge lock or compare-and-swap. Display caches cannot authorize merging.

Cache keys need PR/head/base plus a gate revision covering runs/reports, policy, dismissals, overrides, ticket links/states, and sprint rules. Expiry and freeze boundaries require timed invalidation; the latest run timestamp alone is insufficient.

## Deployment history and membership

Environments explicitly point to `current_deployment_id`; historical successes stay successful. Every rollback is a new deployment with its own external/idempotency identity, even for a previously deployed SHA.

Membership is a **complete PR snapshot**, not a delta. Newly included PRs are current minus previous snapshot. Forward deployment can use complete previous membership plus a verified delta; first deploy, rollback, and non-ancestor targets require full target-set calculation.

Membership is inferred from merge/squash/known fast-forward commit reachability. Cherry-picks, partial reverts, and configuration outside SHA limit the inference. Product wording should say “inferred from commit history.” Use existing PR-ticket relationships.

Planned activation locks the environment and compares provider order/activation time. Late old success cannot move current backward; uncertain ordering requires platform reconciliation. Current points to the actual deployed record even while membership is pending; UI shows “calculating.” Build rows while pending, atomically publish complete membership as ready, and expose/retry failed calculations.

Current/previous pointers stay within one environment; linked runs stay in the same repo. Rollback updates inferred ticket/sprint delivery without erasing history.

## Planned integration contracts

### Generic API and webhook

These routes are proposed. Machine writes from CI belong to the machine API v1, reads for users to the public API v2; follow [API design](api_design.md#machine-api-v1) (v1) and its v2 rules (OpenAPI, integration tests) during implementation.

Writes (machine API v1, not in the OpenAPI document):

| Method | API v1 path | Purpose |
| --- | --- | --- |
| POST | `/api/v1/cicd/{inbound_token}/repos/{ns}/{repo}/commits/{sha}/check_runs` | Idempotently create attempt and manifest |
| PATCH | `/api/v1/cicd/{inbound_token}/repos/{ns}/{repo}/check_runs/{id}` | Update status/summary/steps without changing identity |
| POST | `/api/v1/cicd/{inbound_token}/repos/{ns}/{repo}/check_runs/{id}/reports` | Accept SARIF, JUnit, Code Climate, metrics, annotations |
| POST | `/api/v1/cicd/{inbound_token}/repos/{ns}/{repo}/deployments` | Report deployment |
| PATCH | `/api/v1/cicd/{inbound_token}/repos/{ns}/{repo}/deployments/{id}` | Update deployment |
| POST | `/api/v1/hooks/cicd/{inbound_token}` | Provider-native webhook (see below) |

Reads (public API v2, user tokens with existing scopes):

| Method | API v2 path | Scope | Purpose |
| --- | --- | --- | --- |
| GET | `/api/v2/namespaces/{ns}/repos/{repo}/check_runs/{id}/reports` | `repo:read` | Read import state/errors |
| GET | `/api/v2/namespaces/{ns}/repos/{repo}/commits/{sha}/check_runs` | `repo:read` | Read commit results |
| GET | `/api/v2/namespaces/{ns}/repos/{repo}/pulls/{iid}/gate` | `pull_request:read` | Read gate evaluation |

CI reporting authentication: `inbound_token` in the path only routes to a `Cicd::Integration`; it never authenticates. The request carries `Authorization: Bearer <ingest secret>`, a declared encrypted secret in the integration `config` (`ingest_token_secret`, added to `Cicd::Schema`; jsonb, no migration), generated and rotated in Team Settings → CI/CD and stored as a Jenkins credential; Rails compares it with `secure_compare`. PATs, OAuth tokens, sessions and the internal HMAC are never accepted, so no `repo:checks` / `repo:deployments` PAT scopes exist. The integration must be enabled; the repository must be an ordinary repository of the integration's team with an enabled binding to that integration matching the run's `binding_key`; anything else answers `404` without revealing existence. Writes act as the integration's `bot_user` (EventBus actor, audit) and grant no code-read, policy, override, or merge permission. Derive/authorize source server-side. Creation returns a stable ID; changed identity under the same idempotency key conflicts. Async report acceptance may return 202 with report IDs; same key/digest reuses the record, changed digest returns 409. Bound compressed/decompressed sizes, record counts, and parse time.

Minimal lint integration: idempotently create a run declaring `expected_reports: ["sarif/lint"]`, upload that report, and PATCH completion. Either arrival order works; readiness requires both execution and reports.

`POST /api/v1/hooks/cicd/{inbound_token}` routes to an enabled integration, reads the raw body under a size limit, verifies the provider signature (`webhook_secret`) on the original bytes, validates external-project/repo binding, sanitizes/persists the event, answers `202`, then ingests asynchronously. The token routes requests; it does not authenticate them. Delivery identities and retry state support deduplication/replay; a duplicate delivery answers `200` without reprocessing.

### Adapters and shared services

Planned `Cicd::Adapters::Base` methods:

| Method | Responsibility |
| --- | --- |
| `verify_delivery(headers, body)` | Verify provider authenticity |
| `ingest(event)` | Normalize persisted event |
| `trigger(repo, sha, ref, correlation_key)` | Optionally request execution |
| `perform(run, action)` | Optionally rerun/cancel/approve |
| `report_back(run)` | Optionally send results to provider |

Adapters define external namespaces, stable check/report keys, execution order, and version comparison. Native services own gates, dismissal validity, and activation policy. Jenkins is the first real provider; start with the generic reporting API from a Jenkinsfile, then add Jenkins-specific adapter behavior where needed. Add other platforms on demand.

Planned shared services: `Checks::RunUpsertService`, `Checks::StatusMapping`, `Checks::ReportImporter`, `PullRequests::GateEvaluator`, and `Deployments::MembershipBuilder`. Validate mappings/order against real payloads. Future adapter guidance should include schema-derived fields, mapping examples, and an implementation template.

### EventBus

Follow [EventBus design](event_bus_design.md) and [webhook contracts](webhooks.md).

| Planned event | Meaning |
| --- | --- |
| `check.run_completed` | Execution ended; reports may still be pending |
| `check.results_ready` | Required reports published |
| `check.rerun_requested` | User requests provider execution again |
| `pull_request.gate_changed` | Gate changed between passing/failing |
| `deployment.status_changed` | Status changed; success drives activation/membership work |
| `deployment.membership_ready` | Complete PR snapshot available |

Publish after commit and handle retries safely. Add registry declarations, both locales, serializers, webhook docs, and contract tests. Ordinary third-party execution triggers reuse existing push/PR webhooks.

## First integration: local Jenkins and artifact storage

### Goal and boundaries

Prioritize a real, reproducible local end-to-end demonstration before adding other providers. Use Jenkins LTS in Docker and a small sample application hosted in Gitskiff, rather than building the whole Gitskiff application initially. Jenkins can check out an ordinary Git repository and run parameterized pipelines without requiring Gitskiff to implement GitHub/GitLab-compatible APIs or a provider-specific forge extension.

Gitskiff remains responsible for check results, merge gates, artifact references, and deployment history. Jenkins executes the pipeline; external storage owns artifact bytes. This decision does not add a Gitskiff registry or artifact-management subsystem.

### Local components

| Component | Responsibility | Initial choice |
| --- | --- | --- |
| Jenkins controller | Jobs, pipeline orchestration, build UI and logs | Official `jenkins/jenkins` LTS image; persist Jenkins home |
| Jenkins execution environment | Git checkout, tests, scans, image build/push and deployment | Explicitly configured execution node with the sample project's tools and access to a Docker daemon |
| Docker Registry | Store and serve application container images | Local Distribution Registry with persistent storage; no hosted private Docker Hub repository required |
| MinIO | Store downloadable packages and larger/longer-lived artifacts | Reuse the existing local MinIO service with a dedicated CI/CD artifact bucket |
| Sample application | Demonstrate an actual deployment | Small HTTP service exposing the deployed commit SHA |

The official Jenkins image can be pulled from Docker Hub. The local Registry stores images produced by pipelines; these are separate concerns. Do not assume the Jenkins container includes Docker CLI or automatically shares the host Docker daemon. Define the execution node's daemon access explicitly so build, push, pull, and deployment use reachable endpoints.

Keep this validation stack optional and separate from the default Gitskiff development services. Document connection settings for both native `bin/dev` and the full Docker development stack when implementing it. A host `/etc/hosts` entry does not configure container DNS: Jenkins, its execution node, and the deployment runtime must reach Gitskiff, Registry, and MinIO using consistent addresses. Trust development HTTPS certificates where applicable. For a local HTTP Registry, configure each participating Docker daemon explicitly; customer deployments should use authenticated HTTPS endpoints.

### Artifact ownership and identity

| Artifact | Storage owner | Gitskiff metadata |
| --- | --- | --- |
| Application container image | Local Docker Registry | Image repository/reference, immutable digest, producing run and commit |
| Package/archive | MinIO | Object reference, checksum, size and expiry |
| Raw test/scan report | Jenkins archive or MinIO | Report key/digest and source reference; normalized results in `check_*` tables |
| Build log | Jenkins | External build/log URL; no full log copy in Gitskiff |

Use the existing `check_artifacts.detail` schema and external references where supported. Validate any additional metadata against the existing schema before implementation; this plan does not declare new fields or tables. Raw report retention is separate from the report import/publication lifecycle described above. MinIO's S3 interface does not replace the Registry push/pull API.

Example local image naming:

```text
Tag:        registry.gitskiff.test/demo/web:sha-<full-commit-sha>
Deployment: registry.gitskiff.test/demo/web@sha256:<image-digest>
```

The hostname is a proposed local address, not an existing configured endpoint. Commit tags make images discoverable, but are not immutable proof: resolve and record the pushed digest, and deploy by digest. Preserve both the source commit and image digest because one commit can produce different images across builds. Keep deployment-specific metadata in the existing JSONB boundaries rather than adding a registry domain.

Persist Registry and MinIO data across container recreation. Define artifact retention and expiry before enabling automatic cleanup. Registry cleanup must follow the selected version's supported manifest-deletion and garbage-collection procedure; removing or replacing a tag alone does not guarantee reclaimed storage. Preserve images needed by current deployments and retained rollback targets. Expired references must be shown as unavailable rather than silently treated as downloadable artifacts.

Harbor is a later option if project browsing, access management, retention policies, or vulnerability scanning become demonstration requirements. Start with the lighter Registry; no Harbor deployment is required for the first integration.

### First end-to-end acceptance flow

```text
Gitskiff PR / push event
  → trigger Jenkins with repository, exact head SHA and correlation identity
  → check out that SHA; create/update check run through the generic API
  → execute tests and scans; upload declared reports
  → publish completed execution and ready results
  → Gitskiff evaluates the PR gate
  → fix failure, rerun and merge after the gate passes
  → main-branch pipeline builds and pushes an image to the local Registry
  → deployment runtime pulls the image by digest and starts the sample service
  → verify the service exposes the intended SHA, then report deployment success
  → Gitskiff activates the deployment and calculates PR/ticket membership
```

Start with one parameterized Jenkins Pipeline and a Jenkinsfile that calls the proposed generic check/report/deployment APIs. Use generic Webhook triggering or an authenticated parameterized-build request; add provider-specific trigger/rerun/cancel behavior incrementally. Jenkins must not be assumed to report into Gitskiff automatically. The required APIs, report import, evaluator, merge integration, deployment services and visible result surfaces remain implementation work.

The first acceptance demonstration must show a failed check blocking merge, a corrected commit passing, a successful merge, and a real deployment pulled from the Registry with matching commit and image digest. Capture Jenkins build links, Gitskiff run/report IDs, gate outcomes and deployment evidence.

Then extend the same setup to validate retries and separate attempts, duplicate/late callbacks, completion before report readiness, import failures, missing metrics/baselines, stale PR heads, invalidated overrides, and rollback to a retained digest. A rollback must create a new deployment record and update inferred PR/ticket membership. Do not claim the complete design is validated by the happy path alone.

References: [Jenkins Docker installation](https://www.jenkins.io/doc/book/installing/docker/), [Generic Webhook Trigger](https://plugins.jenkins.io/generic-webhook-trigger/), and [Distribution Registry documentation](https://distribution.github.io/distribution/).

## User experience and native review

Delivered read surfaces: conditional repository CI/CD navigation, filtered run list/detail with parent-step labels and attempts, published report findings/tests/metrics, artifact references/checksums/expiry, a current-head PR Checks tab, and persisted environment/deployment history. Team Settings provides Jenkins configuration; repository settings provide each repository's job bindings. These pages do not trigger Jenkins or authorize merges.

Remaining surfaces: evaluator-backed PR merge-box summary and rule editor; inline findings/suggestions/dismissals; aggregate commit/branch status; full/new deployment PR membership; ticket/sprint inferred delivery and pending calculation. Private artifact download resolution and runtime-backed mutation controls also remain planned.

Optional native review is an ordinary integration (`provider: llm_review`) producing `kind: review` runs via Sidekiq. Store complete findings per attempt, then compare with a reliable current-base baseline; absent baseline is unknown. Default behavior is advisory; repositories may explicitly require its source and `check_key: gitskiff/llm-review`.

Planned `system_settings.llm_review` settings cover endpoint, encrypted key, prompt, maximum diff size, and call budget. Enablement, budgets, and initial baseline behavior remain open.

## Implementation tracking and verification

### Existing persistence layer

The reversible [migration](../db/migrate/20261023000001_create_cicd_and_check_result_models.rb) creates the graph before foreign keys, including the environment/current-deployment cycle. It does not backfill or change merge behavior.

Models implement associations, lifecycle/identity validation, ownership constraints, typed bounded JSON, encrypted declared credentials, redaction, and immutable audit snapshots. `Checks::ReportResult` is abstract, not an extra table. Published reports reject new/changed result rows through models. Raw SQL bypasses callbacks and must be limited to validated import/maintenance paths.

Database CHECK constraints cover important enums, conclusion lifecycle, finite metrics, nonblank keys, and JSON object shape. Foreign keys/unique indexes enforce ownership and identities. These do not replace importer transactions, concurrency control, reconciliation, or gate enforcement.

Retention must preserve history and correctness. Disable referenced integrations; users follow existing soft deletion. Audit models refuse normal destruction. Run/report-derived data may be deleted in batches or allowed cascades, but invalidate readiness first and protect current heads/active baselines. Removing findings must not imply a clean check. Run deletion nullifies only deployment `run_id`, preserving deployment/member history. Move current pointers before deleting active deployments; handle parent/previous references in retention order.

### Delivery tracking

Persistence plus the configuration and read UI portions tracked below exist. Runtime work remains planned.

Detailed UI tasks, prerequisites, acceptance cases, and a completion log live in [docs/cicd_imp.md](cicd_imp.md). UI-02/03/04 are implemented with isolated tests; UI-01/05/07/08 have remaining runtime dependencies and UI-06 is blocked on real gate enforcement. This does not imply that reporting, gate evaluation, or provider execution works.

| ID | Status and work | Required acceptance evidence |
| --- | --- | --- |
| CICD-01 | Migration/models/schemas present; database application/verification environment-dependent. Ingress, normalization, replay planned. | Multi-job repo; same build number in distinct projects; concurrent retries; rejected cross-repo/run links; old JSON compatibility |
| CICD-02 | Planned result ingestion/import, baselines/dismissals, evaluator, API/OpenAPI, Web/API/MCP merge integration | Completion before reports; duplicate/conflicting uploads; import rollback; late callbacks; pending retry supersedes success; missing metric/baseline; invalidated overrides |
| CICD-03 | Planned UI, events/webhooks, cache | Base changes; dismissal expiry; ticket changes; freeze boundaries; report cleanup cannot produce false pass |
| CICD-04 | Planned activation/membership, ticket/sprint views, native review, Generic/Jenkins adapters | A→B full history; first deploy; rollback/non-ancestor switch; late success; snapshot retry; concurrent environment updates |

Complete a real adapter end-to-end before estimating remaining work. The original optimistic 4–5 day estimate is not a commitment covering consistency and integration validation.

The immediate priority across CICD-01 through CICD-04 is the [local Jenkins acceptance flow](#first-integration-local-jenkins-and-artifact-storage). Implement the minimum vertical slice across these batches first, then expand consistency and failure coverage. Existing tracking IDs remain unchanged; selecting Jenkins does not mark any runtime work complete.

### Verification entry points

Database-independent tests require neither Rails boot nor migration:

```bash
bundle exec ruby -Itest -e 'require_relative "test/unit/cicd_schema_test"; require_relative "test/unit/jsonb_fields_test"'
```

See [schema tests](../test/unit/cicd_schema_test.rb), [JSONB tests](../test/unit/jsonb_fields_test.rb), and [model helper](../test/unit/cicd_model_helper.rb) for evolution, casting/default isolation, rules, mappings, encryption, and redaction.

After the user manually applies the migration to the intended test database, run [model tests](../test/models/cicd_models_test.rb) through project setup. These exercise real-model and direct-SQL constraints, ownership, readiness, terminal callbacks, dismissals, rollback history, environment pointers, and deployment preservation on run cleanup. Standard Rails test entrypoints may automatically maintain a pending test schema; do not run them before manual migration.

## Open decisions

1. Confirm warning behavior and repository policies for missing baselines/unknown severity. Proposed defaults: warning passes; missing baseline and unknown severity block applicable rules.
2. Define event/report/result retention, capacity limits, and current-head/baseline protection.
3. Accept non-passing-only test persistence or expand for accurate flaky statistics.
4. Define legacy required-context migration and source binding; inspect current consumers.
5. Decide native-review enablement, call budgets, and first reliable baseline.
6. Verify Jenkins job/build identity, retry semantics, timestamps/versions, and deployment ordering against real executions; provider selection is settled.
7. Confirm inference wording and future cherry-pick/revert/multi-repository scope.

Domain names, JSONB boundaries, report-level publication, source identity, complete deployment snapshots, rollback-as-new-deployment, team-only ownership, integrations in Team Settings with job bindings in repository settings, conditional repository UI, and Jenkins as the first integration with local Registry/Jenkins/MinIO artifact storage are settled decisions.
