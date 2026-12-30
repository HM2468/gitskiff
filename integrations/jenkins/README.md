# Connecting Jenkins to Gitskiff

Gitskiff triggers a Jenkins pipeline with a signed webhook, and the pipeline
reports each check back; the results appear on the pull request and can be
required for merging. Gitskiff never runs builds itself: your repository's
`Jenkinsfile` decides what runs.

```text
Gitskiff ──signed webhook──▶ Jenkins ──runs your Jenkinsfile
Gitskiff ◀──callback per check── Shared Library "gitskiff"
```

Jenkins and Gitskiff must reach each other over HTTP(S). The protocol is in
[cicd_design.md](../../docs/design/cicd_design.md) sections 7, 8, 11 and 12.1.

## 1. Run Jenkins

Any current Jenkins LTS with Pipeline support works; skip this step if you have
one. The reference version is `jenkins/jenkins:2.580.1-lts-jdk21`:

```bash
docker run -d --name jenkins -p 8080:8080 \
  -v jenkins_home:/var/jenkins_home jenkins/jenkins:2.580.1-lts-jdk21
```

Plugins: **Pipeline** (with Pipeline: Groovy Libraries), **Git** and **Generic
Webhook Trigger**. Callbacks need nothing else: they use the JDK HTTP client.

## 2. Configure Jenkins

- **Global Pipeline Library** named `gitskiff`: copy
  [shared-library/vars/gitskiff.groovy](shared-library/vars/gitskiff.groovy)
  into `vars/` of a library repository of your own and point Jenkins at it,
  with **"Allow default version to be overridden" off** and not implicit. It
  must be a global (trusted) library: it parses the payload and calls back from
  the controller.
- **Generic Webhook Trigger** on the pipeline: a token selecting the job,
  variable `GITSKIFF_PAYLOAD` = JSONPath `$`, job parameters filled from
  `$.head_sha` to check out that commit, a filter on `$.event` =
  `check_run.requested` so pings build nothing, and `printPostContent` /
  `printContributedVariables` **off** (the payload holds the callback token).
- **Whitelist** (Manage Jenkins → System → Generic Webhook Trigger): HMAC on,
  header `X-Gitskiff-Signature`, algorithm `HmacSHA256`, a Secret text
  credential holding the integration's signing secret. Forged triggers are then
  refused before a build is queued. The whitelist applies to every job that uses
  the plugin.

## 3. Configure Gitskiff

| Where | What |
| --- | --- |
| Team Settings → CI/CD | An integration: the Jenkins base URL and the signing secret |
| Repository Settings → CI/CD jobs | A job: name, trigger path `/generic-webhook-trigger/invoke?token=<token>`, the check names, trigger events and branches |
| Repository Settings → Branch protection | The checks that must pass before merging, e.g. `ci/test` |
| `/admin/system_settings` (`cicd.allowed_hosts`) | Jenkins's host, when it has a private or loopback address |

**Send test** on the integration page delivers a ping that builds nothing.

## 4. Write the Jenkinsfile

```groovy
@Library('gitskiff') _

pipeline {
  agent any
  stages {
    stage('Start') { steps { script { gitskiff.start() } } }
    stage('Checks') {
      parallel {
        stage('Lint') { steps { script { gitskiff.check('lint') { sh 'make lint' } } } }
        stage('Test') { steps { script { gitskiff.check('test') { sh 'make test' } } } }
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

Callbacks never fail the build: a lost one is covered by Gitskiff's timeouts,
and a `404` (run already finished) stops further reporting. A build Jenkins
never finishes (agent lost, killed) is ended by Gitskiff's timeout sweep.

## Trust boundary

The pipeline reads the pull request's `Jenkinsfile`, so require a code owner's
approval (`CODEOWNERS`) for it, for the scripts it runs and for `CODEOWNERS`
itself; the checks' own content (tests, lint rules) is reviewed like any code.
Give the pipeline least-privilege credentials only (a read-only checkout
token): the `Jenkinsfile` of a pull request runs before it is approved. A
repository without `CODEOWNERS` should make Jenkins read the `Jenkinsfile` of
the target branch instead.
