# frozen_string_literal: true

module Cicd
  # Reruns a job on a pull request's current head (docs/cicd_design.md 7.1):
  # all its checks, those whose latest result did not pass (failed), or one
  # declared check (single). request_id is the UUID the rerun form carries, so
  # a double submit or replay returns the same main run. Callers check that
  # the user may write to the repository.
  module Rerun
    MODES = %w[all failed single].freeze
    REQUEST_ID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

    module_function

    # The main run, or nil when nothing needs to run
    def call(job:, pull_request:, mode:, request_id:, user:, check_key: nil)
      raise ArgumentError, "unknown rerun mode #{mode.inspect}" unless MODES.include?(mode)
      raise ArgumentError, 'invalid request id' unless REQUEST_ID.match?(request_id.to_s)
      return unless job.enabled? && job.integration.enabled? && pull_request.opened? && pull_request.repo_id == job.repo_id

      head_sha = pull_request.head_sha
      RunCreator.call(job:, checks: checks(job, mode, head_sha, check_key), head_sha:,
                      base_sha: pull_request.target_branch_sha, ref: "refs/heads/#{pull_request.source_branch}",
                      pull_request:, triggered_by: user, source: "rerun:#{request_id.downcase}",
                      trigger_event: 'rerun', trigger_reason: "rerun_#{mode}")
    end

    def checks(job, mode, head_sha, check_key)
      case mode
      when 'all' then job.check_keys
      when 'failed' then CheckResults.unsettled_keys(job, head_sha)
      else job.check_keys & [ check_key.to_s ]
      end
    end
  end
end
