# Repo Import Status

Last reviewed: 2026-10-20

## Product purpose

Treat Repo Import as an operator-run repository migration tool. An administrator or operator starts a migration through a backend script; end users do not need a repository-import UI or public API. The script should create a repository from an existing Git source, preserve Git history and refs, and report whether the migration is waiting, running, complete, or failed.

Private deployments may have no public internet access. The feature is still useful when the deployment can reach an approved enterprise Git host or another Gitskiff repository. A fully isolated installation needs an offline transfer path (for example, importing a Git bundle); that path does not exist today.

## Current status

The backend has partial import plumbing. The intended product scope is a backend script, not a user-facing migration workflow. A supported script/command entry point has not been added yet.

### Implemented backend pieces

- `Repo#import_url` is validated and included in daily import-limit checks.
- `Repos::CreateService` branches into repository import when `import_url` is present. It uses `Repository::ImportInternalJob` for a recognized, authorized Gitskiff repository, or queues `Repository::ImportJob` for a remote Git source.
- The remote import job fetches the repository, fetches its Wiki, and synchronizes branches. Importing issues, pull requests, comments, reviews, and other platform data is not implemented as part of this flow.
- `RepoImport` stores fetch bookkeeping in the cache and calculates waiting, in-progress, completed, and failed states. Repository and branch policies use fetch state to restrict some operations while content is being fetched.
- `Repos::ImportService` contains URL and credential preflight checks, including messages for private repositories and common connection failures.

### Current access paths and intended scope

- The web repository-creation form and API v2 create action do not accept import parameters. This is intentional under the operator-script scope; no UI or public API is planned.
- No supported command/script currently wraps `Repos::CreateService` and `Repos::ImportService`. Internal code can call the service with import attributes, but operators do not yet have a documented entry point.
- `RepoImport#import_state` calculates status, but no page or serializer/API consumer was found that presents it. A backend script should report or poll this state instead.

As a result, imports can currently be started only by code that invokes the service directly; there is no supported operator workflow yet.

## Network and security constraints

- The preflight service rejects localhost and local-network destinations for HTTP(S) sources (`allow_localhost: false`, `allow_local_network: false`, `allow_internal: false`).
- The remote fetch path also rejects local-network destinations. This protects the application from server-side request forgery, but prevents importing from arbitrary intranet Git hosts.
- The import path can treat a URL as an internal Gitskiff repository when its host matches configured Gitskiff hosts and the source repository is found and authorized. This is a special internal-repository path, not general support for private Git servers.
- A private-deployment migration workflow needs an administrator-managed allowlist of source hosts and a safe policy for redirects and DNS resolution. It should not allow arbitrary private IP addresses.
- Credentials are passed to the preflight/fetch flow as parameters and formatted into the fetch URL. Before exposing this flow through a script, verify that credentials are not persisted in logs, job arguments, URLs, caches, or error reports longer than necessary.

## Suggested follow-up work

1. Define the supported migration scope and communicate it in the command help and operator documentation. Current scope is Git repository content and Wiki; explicitly state whether platform data is excluded.
2. Add a documented operator command or script that accepts the source URL, destination namespace/path, visibility, and optional credentials without exposing secrets in shell history or process arguments.
3. Have the script validate inputs and authorization, run the preflight check once, enqueue the import, and report the repository identifier and job status. Support checking progress and surfacing useful failure details.
4. Add administrator configuration for approved migration hosts, while keeping private-network access constrained to those hosts. A script must follow the same URL security policy as web requests.
5. Define safe retry, cancellation, and duplicate-target behavior for operators.
6. Consider an offline Git bundle import for air-gapped deployments. This is a separate capability from URL-based import.
7. Add tests for authorization, credential handling, allowed/blocked hosts, asynchronous state transitions, and script failure/retry behavior.

## Code map

- `app/models/repo.rb` — `import_url` field validation.
- `app/models/concerns/repo_import.rb` — import bookkeeping and state calculation.
- `app/services/repos/create_service.rb` — import dispatch and daily limit.
- `app/services/repos/import_service.rb` — remote URL preflight.
- `app/jobs/repository/import_job.rb` — remote Git/Wiki import job.
- `app/jobs/repository/import_internal_job.rb` — same-instance repository import.
- `app/controllers/repos_controller.rb` and `app/views/repos/new.html.erb` — end-user repository-creation flow; imports are intentionally out of scope here.
- `app/controllers/api/v2/namespaces_controller.rb` — public API repository-creation flow; imports are intentionally out of scope here.
- `lib/gitskiff/url_blocker.rb` — URL/network destination restrictions.

## Known implementation issue to revisit

`Repos::ImportService#try_repo_import_with_cache` calls `try_repo_import` once for its return value and a second time when writing the cache. When the operator script uses this preflight method, reuse the first result so the same remote check is not performed twice.
