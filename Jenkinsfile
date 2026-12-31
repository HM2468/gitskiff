// Gitskiff's own checks for the optional Jenkins stack (docker/compose.ci.yml,
// docs/operations/jenkins_ci.md). The `gitskiff` job seeded by docker/jenkins/casc.yaml
// supplies the parameters. Every check runs in the CI_IMAGE container
// (docker/Dockerfile.ci) on the stack's Docker-in-Docker daemon; the agent
// itself has no toolchain.
//
// Triggered by the CI/CD job "ci" of the repository (bin/rails ci:seed), each
// stage is one check of that job and reports through the Gitskiff Shared
// Library (integrations/jenkins/shared-library): only the checks the trigger
// requested run, and their results reach the PR checks tab and the merge
// gate. Started by hand, every check runs and nothing is reported.
//
// Owned by CODEOWNERS: this file decides what the required checks do.

@Library('gitskiff') _

// --network host joins the DinD daemon's network namespace: the ports that
// sidecars and Procfile.test's MinIO publish on its loopback are reachable,
// and compose names (docker, gitskiff.test, registry.gitskiff.test) resolve.
// /cache keeps gems and Go build output across builds (named volume on DinD).
def ciArgs() {
  return '--network host -v gitskiff-ci-cache:/cache -v /certs/client:/certs/client:ro ' +
         '-e DOCKER_HOST=tcp://docker:2376 -e DOCKER_TLS_VERIFY=1 -e DOCKER_CERT_PATH=/certs/client'
}

def inCi(Closure body) {
  docker.image(params.CI_IMAGE).inside(ciArgs(), body)
}

// One stage per Gitskiff check: gitskiff.check skips checks the trigger did
// not request and reports the result; a failure marks its stage and the
// build, and the remaining checks still run
def check(String key, Closure body) {
  gitskiff.check(key) { inCi(body) }
}

pipeline {
  agent { label 'docker' }

  options {
    timestamps()
    disableConcurrentBuilds()
    timeout(time: 2, unit: 'HOURS')
    buildDiscarder(logRotator(numToKeepStr: '30'))
  }

  stages {
    stage('checkout') {
      steps {
        script {
          // Reads the trigger and reports the pipeline as running
          gitskiff.start()
          def sha = (params.COMMIT_SHA ?: '').trim()
          if (sha) {
            if (!(sha ==~ /[0-9a-f]{7,40}/)) {
              error('COMMIT_SHA must be a hexadecimal commit id')
            }
            sh "git checkout --quiet --detach ${sha}"
          }
          env.CHECK_SHA = sh(script: 'git rev-parse HEAD', returnStdout: true).trim()
          currentBuild.description = env.CHECK_SHA.take(12)
        }
      }
    }

    stage('prepare') {
      steps {
        script {
          // The :dev tag is mutable; always run the latest pushed image
          docker.image(params.CI_IMAGE).pull()
        }
        script {
          inCi { sh 'bundle install' }
        }
      }
    }

    stage('lint') {
      steps { script { check('lint') { sh 'bin/lint rails shell' } } }
    }

    stage('i18n') {
      steps {
        script {
          check('i18n') {
            sh 'bundle exec i18n-tasks health'
          }
        }
      }
    }

    stage('api-docs') {
      steps {
        script {
          check('api-docs') { sh 'eval "$(bin/gen-secrets)" && RAILS_ENV=test bin/rails api:docs:check' }
        }
      }
    }

    stage('go-test') {
      steps {
        script {
          check('go-test') { sh 'make -C golang/git-hook libgit2 && bin/lint go && make -C golang/git-gate test && make -C golang/git-lfs test' }
        }
      }
    }

    stage('test') {
      when { expression { params.RUN_INTEGRATION != false } }
      steps {
        script {
          gitskiff.check('test') {
            // Throwaway services, removed when the closures exit
            docker.image('postgres:18-alpine').withRun('-p 127.0.0.1:5432:5432 -e POSTGRES_PASSWORD=gitskiff-ci') { pg ->
              docker.image('redis:alpine').withRun('-p 127.0.0.1:6379:6379') { redis ->
                inCi {
                  sh '''
                    export DB_HOST=127.0.0.1 DB_PORT=5432 DB_USERNAME=postgres DB_PASSWORD=gitskiff-ci DB_SSLMODE=disable
                    export REDIS_URL=redis://127.0.0.1:6379
                    for attempt in $(seq 60); do
                      pg_isready -q -h "$DB_HOST" -p "$DB_PORT" && break
                      sleep 1
                    done
                    pg_isready -h "$DB_HOST" -p "$DB_PORT"

                    # Procfile.test runs the local gitaly and git-hook builds
                    make -C golang/gitaly
                    (cd golang/git-hook && make build && make hookd PREFIX=_build && mkdir -p _build/logs _build/config)

                    # An aborted build can leave Procfile.test's MinIO and nginx
                    # running on the DinD daemon, holding their names and ports
                    docker rm -f gitskiff-test-minio gitskiff-test-nginx >/dev/null 2>&1 || true
                    bin/test
                  '''
                }
              }
            }
          }
        }
      }
      post {
        always {
          archiveArtifacts artifacts: 'tmp/integration_logs/**, tmp/integration_*_logs/**', allowEmptyArchive: true
        }
      }
    }
  }

  post {
    // Reports the pipeline's end; checks it never reported become cancelled
    always { script { gitskiff.finish() } }
  }
}
