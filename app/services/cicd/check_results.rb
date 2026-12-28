# frozen_string_literal: true

module Cicd
  # The latest child check run per full check name on one commit
  # (docs/design/cicd_design.md 5.3): largest execution_created_at, attempt, id.
  # Results are per commit and check name, not per job record, so a job
  # replaced on another integration keeps its history.
  module CheckResults
    module_function

    # { "ci/lint" => Checks::Run, ... }; names without a run are absent
    def latest(repo_id:, head_sha:, names:)
      return {} if names.empty?

      Checks::Run.child_checks.where(repo_id:, head_sha:, check_key: names)
                 .latest_first.each_with_object({}) { |run, latest| latest[run.check_key] ||= run }
    end

    # Check keys of the job still needing a run on head_sha: no result yet, or
    # a finished one that did not pass. Running and passed checks are skipped,
    # so a repeated event for the same commit triggers nothing.
    def unsettled_keys(job, head_sha)
      results = latest(repo_id: job.repo_id, head_sha:, names: job.check_keys.map { |key| job.full_check_name(key) })
      job.check_keys.reject do |key|
        run = results[job.full_check_name(key)]
        run && (run.status != CheckLifecycle::COMPLETED || run.passed?)
      end
    end
  end
end
