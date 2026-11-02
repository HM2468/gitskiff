# frozen_string_literal: true

module IntegrationTests
  # CI/CD runs for page and gate cases: a main run with its child checks is
  # built directly (no trigger webhook is sent), and CI callbacks go through
  # the real validation and state machine (Cicd::CallbackPayload,
  # Cicd::RunTransitions).
  module CicdRuns
    def create_cicd_trigger(job:, checks:, head_sha:, pull_request: nil, ref: 'refs/heads/main')
      identity = { repo: job.repo, integration_id: job.integration_id, integration_repo: job, pull_request:,
                   source_key: "cicd_integration:#{job.integration_id}", head_sha:, ref:,
                   execution_created_at: Time.current, status: 'queued' }
      key = "job:#{job.id}:itest:#{SecureRandom.hex(6)}"
      main = Checks::Run.new(identity.merge(check_key: job.binding_key, name: job.binding_key, kind: 'pipeline', idempotency_key: key))
      main.requested_checks = checks
      main.dispatched_at = Time.current
      main.assign_callback_token
      main.save!
      checks.each do |check|
        Checks::Run.create!(identity.merge(parent_run: main, check_key: job.full_check_name(check), name: job.check_label(check),
                                           kind: 'check', idempotency_key: "#{key}:check:#{check}"))
      end
      main
    end

    def report_cicd(main, **body)
      payload = Cicd::CallbackPayload.new(body.to_json)
      raise "invalid fixture callback: #{payload.errors.inspect}" unless payload.valid?

      Cicd::RunTransitions.apply_callback!(main, payload)
    end
  end
end
