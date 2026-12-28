# frozen_string_literal: true

module Cicd
  # Creates one trigger of a job: a queued main run plus one child run per
  # requested check, then enqueues its delivery (docs/design/cicd_design.md 5.3).
  #
  # Idempotent per trigger source: the key comes from the source event or the
  # rerun request, never from attempt, so a repeated source returns the
  # existing main run and nothing is delivered twice. The job row lock keeps
  # attempt numbers unique; the unique index is the backstop.
  #
  # Older unfinished runs of the same job on the same pull request (or, for
  # push triggers, the same branch) are superseded by the new commit.
  class RunCreator
    def self.call(**) = new(**).call

    # source: "event:<notify_event_id>" or "rerun:<request_id>"
    # trigger_event / trigger_reason: Checks::Schema RUN_DETAIL values
    def initialize(job:, checks:, head_sha:, ref:, source:, trigger_event:, trigger_reason:, base_sha: nil,
                   pull_request: nil, triggered_by: nil)
      @job, @checks, @head_sha, @ref, @base_sha = job, checks, head_sha, ref, base_sha
      @pull_request, @triggered_by = pull_request, triggered_by
      @trigger_event, @trigger_reason = trigger_event, trigger_reason
      @idempotency_key = "job:#{job.id}:#{source}"
      @source_key = "cicd_integration:#{job.integration_id}"
    end

    # The main run, or nil when nothing was requested
    def call
      return if @checks.empty?

      created = false
      main = ActiveRecord::Base.transaction do
        @job.lock!
        existing || begin
          supersede!
          created = true
          create_runs!
        end
      end
      Cicd::DispatchJob.perform_later(main.id) if created
      main
    rescue ActiveRecord::RecordNotUnique
      existing || raise
    end

    private

    def existing = Checks::Run.pipelines.find_by(repo_id: @job.repo_id, source_key: @source_key, idempotency_key: @idempotency_key)

    def create_runs!
      now = Time.current
      main = Checks::Run.new(identity(now).merge(check_key: @job.binding_key, name: @job.binding_key, kind: 'pipeline',
                                                 attempt: next_attempt(Checks::Run.pipelines, @job.binding_key),
                                                 idempotency_key: @idempotency_key))
      main.trigger_event = @trigger_event
      main.trigger_reason = @trigger_reason
      main.requested_checks = @checks
      main.assign_callback_token
      main.save!
      @checks.each do |key|
        name = @job.full_check_name(key)
        Checks::Run.create!(identity(now).merge(parent_run: main, check_key: name, name: @job.check_label(key), kind: 'check',
                                                attempt: next_attempt(Checks::Run.child_checks, name),
                                                idempotency_key: "#{@idempotency_key}:check:#{key}"))
      end
      main
    end

    def identity(now)
      { repo_id: @job.repo_id, integration_id: @job.integration_id, integration_repo: @job, pull_request: @pull_request,
        triggered_by: @triggered_by, source_key: @source_key, head_sha: @head_sha, base_sha: @base_sha, ref: @ref,
        execution_created_at: now, status: CheckLifecycle::QUEUED }
    end

    # Per commit and check name, so a single-check rerun only bumps that check
    def next_attempt(scope, check_key)
      scope.where(repo_id: @job.repo_id, head_sha: @head_sha, check_key:).maximum(:attempt).to_i + 1
    end

    def supersede!
      older = @job.check_runs.pipelines.unfinished.where.not(head_sha: @head_sha)
      older = @pull_request ? older.where(pull_request_id: @pull_request.id) : older.where(pull_request_id: nil, ref: @ref)
      older.order(:id).each { |run| RunTransitions.finish!(run, 'cancelled', reason: 'superseded') }
    end
  end
end
