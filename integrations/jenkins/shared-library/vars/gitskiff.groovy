// Gitskiff Shared Library (docs/design/cicd_design.md 11.4, integrations/jenkins/README.md):
// reports one Gitskiff trigger's results from a Jenkinsfile.
//
//   @Library('gitskiff') _
//   pipeline {
//     stages {
//       stage('Lint') { steps { script { gitskiff.check('lint') { sh 'bin/rubocop' } } } }
//     }
//     post { always { script { gitskiff.finish() } } }
//   }
//
// The Generic Webhook Trigger passes the whole check_run.requested payload as
// GITSKIFF_PAYLOAD. The first call reads it (start() does so explicitly):
// the callback URL and token stay in this script's state on the controller,
// never in an environment variable, a command line or the log, and every
// check body runs with GITSKIFF_PAYLOAD emptied, so commands of the pull
// request cannot report on behalf of other checks (docs/design/cicd_design.md
// 12.1). Builds started without a payload run every check and report
// nothing.
//
// Load it as a trusted global library whose default version cannot be
// overridden, from the target branch (docker/jenkins/casc.yaml).

import groovy.json.JsonOutput
import groovy.json.JsonSlurperClassic
import groovy.transform.Field
import java.time.Duration
import java.time.Instant
import org.jenkinsci.plugins.workflow.steps.FlowInterruptedException

// Triggers older than this are refused (replay protection; the signature is
// checked by the Generic Webhook Trigger whitelist before the build queues)
@Field static final Duration MAX_TRIGGER_AGE = Duration.ofMinutes(5)
@Field static final Map CONCLUSIONS = [SUCCESS: 'success', UNSTABLE: 'warning', FAILURE: 'failure',
                                       ABORTED: 'cancelled', NOT_BUILT: 'skipped']

@Field Map trigger = null
@Field boolean started = false

// Reads the payload and reports the pipeline as running. Ends the build
// without reporting when the trigger is too old. Returns whether this build
// reports to Gitskiff.
boolean start() {
  if (started) {
    return active()
  }
  started = true
  String raw = env.GITSKIFF_PAYLOAD
  if (!raw?.trim()) {
    echo 'gitskiff: not triggered by Gitskiff; every check runs and nothing is reported'
    return false
  }
  Map payload = parsePayload(raw)
  if (payload == null) {
    error('gitskiff: GITSKIFF_PAYLOAD is not a check_run.requested payload')
  }
  if (tooOld(payload.sent_at as String)) {
    error('gitskiff: the trigger is older than 5 minutes; refusing a replayed request')
  }
  trigger = [callbackUrl: payload.run.callback_url, token: payload.run.callback_token,
             checks: (payload.run.checks ?: []) as List, headSha: payload.head_sha, cloneUrl: payload.repo?.clone_url]
  report([status: 'in_progress', external_id: "${env.JOB_NAME}#${env.BUILD_NUMBER}".toString(),
          details_url: env.BUILD_URL])
  return true
}

// Whether this build reports to Gitskiff
boolean active() {
  return trigger?.token != null
}

// Whether the trigger asked for this check; every check without Gitskiff
boolean requested(String key) {
  start()
  return !active() || trigger.checks.contains(key)
}

// The trigger's commit, for builds that check out themselves
String headSha() {
  start()
  return trigger?.headSha
}

// Checks out the trigger's commit from its clone URL
void checkout(String credentialsId) {
  start()
  if (!active()) {
    error('gitskiff.checkout() needs a Gitskiff trigger')
  }
  steps.checkout([$class: 'GitSCM', branches: [[name: trigger.headSha]],
                  userRemoteConfigs: [[url: trigger.cloneUrl, credentialsId: credentialsId]]])
}

// Runs one check when requested and reports it. A failure marks the stage
// and the build failed (opts.buildResult, default FAILURE) and the next
// stages still run, like catchError; an abort is reported as cancelled and
// stops the build.
void check(String key, Map opts = [:], Closure body) {
  if (!requested(key)) {
    echo "gitskiff: ${key} was not requested by this trigger; skipped"
    return
  }
  report([checks: [[key: key, status: 'in_progress', details_url: "${env.BUILD_URL}console".toString()]]])
  catchError(buildResult: opts.buildResult ?: 'FAILURE', stageResult: 'FAILURE', catchInterruptions: false) {
    try {
      withEnv(['GITSKIFF_PAYLOAD=']) {
        body()
      }
      report([checks: [[key: key, status: 'completed', conclusion: 'success']]])
    } catch (FlowInterruptedException e) {
      report([checks: [[key: key, status: 'completed', conclusion: 'cancelled']]])
      throw e
    } catch (Throwable e) {
      report([checks: [[key: key, status: 'completed', conclusion: 'failure', summary: failureSummary(e)]]])
      throw e
    }
  }
}

// Reports the pipeline's end; checks it never reported become cancelled in
// Gitskiff. Call it from post { always { } }.
void finish() {
  start()
  if (!active()) {
    return
  }
  String result = currentBuild.currentResult
  report([status: 'completed', conclusion: CONCLUSIONS.get(result, 'failure')])
}

// One callback. Never fails the build: a lost callback is covered by
// Gitskiff's timeouts. A 404 means the run is over, so reporting stops.
void report(Map body) {
  if (!active()) {
    return
  }
  int status = httpPost(trigger.callbackUrl as String, trigger.token as String, JsonOutput.toJson(body))
  if (status == 404) {
    echo 'gitskiff: the run is no longer open in Gitskiff; reporting stops'
    trigger.token = null
  } else if (status < 200 || status > 299) {
    echo "gitskiff: callback answered ${status}; Gitskiff's timeouts cover a lost update"
  }
}

@NonCPS
private static Map parsePayload(String raw) {
  try {
    Object data = new JsonSlurperClassic().parseText(raw)
    return (data instanceof Map && data.event == 'check_run.requested' && data.run instanceof Map) ? (Map) data : null
  } catch (Exception ignored) {
    return null
  }
}

@NonCPS
private static boolean tooOld(String sentAt) {
  try {
    return Duration.between(Instant.parse(sentAt), Instant.now()).compareTo(MAX_TRIGGER_AGE) > 0
  } catch (Exception ignored) {
    return true
  }
}

@NonCPS
private static String failureSummary(Throwable e) {
  String message = e.message ?: e.class.simpleName
  return message.length() > 2000 ? message.substring(0, 2000) : message
}

// HTTP status, or -1 when the request did not complete. Runs on the
// controller; the token only ever goes into the Authorization header.
@NonCPS
private static int httpPost(String url, String token, String body) {
  HttpURLConnection connection = null
  try {
    connection = (HttpURLConnection) new URL(url).openConnection()
    connection.requestMethod = 'POST'
    connection.connectTimeout = 10000
    connection.readTimeout = 10000
    connection.doOutput = true
    connection.setRequestProperty('Content-Type', 'application/json')
    connection.setRequestProperty('Authorization', "Bearer ${token}".toString())
    connection.outputStream.withWriter('UTF-8') { writer -> writer << body }
    return connection.responseCode
  } catch (Exception ignored) {
    return -1
  } finally {
    connection?.disconnect()
  }
}
