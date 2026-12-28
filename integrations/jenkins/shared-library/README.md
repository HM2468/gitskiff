# Gitskiff Jenkins Shared Library

Reports the results of one Gitskiff trigger from a Jenkinsfile: the pipeline
and each check Gitskiff asked for (`run.checks` of the `check_run.requested`
payload) are sent to the run's callback URL. Design: [docs/design/cicd_design.md](../../../docs/design/cicd_design.md)
sections 7, 8, 11 and 12.1; setup: [docs/operations/jenkins_ci.md](../../../docs/operations/jenkins_ci.md#gitskiff-checks).

## Setup in Jenkins

- Plugins: Pipeline (Groovy libraries) and Generic Webhook Trigger. Nothing else: callbacks use the JDK HTTP client.
- **Global Pipeline Library** `gitskiff`, retrieved from the repository's **target branch** with library path
  `integrations/jenkins/shared-library/`, **"Allow default version to be overridden" off**, not implicit.
  It must be a global (trusted) library: it parses the payload and calls back from the controller.
- **Generic Webhook Trigger** on the pipeline: token selecting the job (the Gitskiff job's trigger path
  `/generic-webhook-trigger/invoke?token=<token>`), variable `GITSKIFF_PAYLOAD` = JSONPath `$`, job parameters
  filled from `$.head_sha` to check out that commit, a filter on `$.event` = `check_run.requested` so pings build
  nothing, and `printPostContent` / `printContributedVariables` **off** (the payload holds the callback token).
- **Whitelist** (Manage Jenkins → System → Generic Webhook Trigger): HMAC on, header `X-Gitskiff-Signature`,
  algorithm `HmacSHA256`, a Secret text credential holding the integration's `signing_secret`. Forged triggers are
  then refused before a build is queued.

`docker/jenkins/casc.yaml` configures all of this for the local stack.

## Jenkinsfile

```groovy
@Library('gitskiff') _

pipeline {
  agent any
  stages {
    stage('Start') { steps { script { gitskiff.start() } } }
    stage('Checks') {
      parallel {
        stage('Lint') { steps { script { gitskiff.check('lint') { sh 'bin/rubocop' } } } }
        stage('Test') { steps { script { gitskiff.check('test') { sh 'bin/rails test' } } } }
      }
    }
  }
  post { always { script { gitskiff.finish() } } }
}
```

| Step | Behavior |
| --- | --- |
| `start()` | Reads `GITSKIFF_PAYLOAD`, refuses triggers older than 5 minutes, reports the pipeline `in_progress` with `JOB_NAME#BUILD_NUMBER` and `BUILD_URL`. Called implicitly by the other steps; returns whether the build reports |
| `active()` | Whether this build reports to Gitskiff (false when started by hand, without a trigger) |
| `requested(key)` | Whether the trigger asked for the check (always true without a trigger) |
| `check(key, [buildResult: 'FAILURE']) { ... }` | Skips unrequested checks; otherwise reports `in_progress`, runs the body with `GITSKIFF_PAYLOAD` emptied, reports `success`, or `failure` with the error message as summary (marking stage and build failed and continuing, like `catchError`), or `cancelled` on abort |
| `finish()` | Maps `currentBuild.currentResult` (SUCCESS → success, UNSTABLE → warning, FAILURE → failure, ABORTED → cancelled, NOT_BUILT → skipped) and reports the pipeline `completed`; checks never reported become `cancelled` in Gitskiff |
| `report(body)` | One callback with the given JSON body (`status` / `conclusion` / …), the primitive the other steps use |
| `headSha()`, `checkout(credentialsId)` | The trigger's commit, and a checkout of it from the payload's clone URL |

Callbacks never fail the build: a lost one is covered by Gitskiff's timeouts, and a `404` (run already finished)
stops further reporting. A build Jenkins never finishes (agent lost, killed) is ended by Gitskiff's timeout sweep.

## Trust boundary

The pipeline reads the pull request's Jenkinsfile, so changes to it, to this library and to the scripts the
Jenkinsfile runs need a code owner's approval (`CODEOWNERS`); the checks' own content (tests, lint rules) is
reviewed like any code. Give the pipeline least-privilege credentials only (a read-only checkout token): the
Jenkinsfile of a pull request runs before it is approved. A repository without CODEOWNERS should make Jenkins
read the Jenkinsfile of the target branch instead.
