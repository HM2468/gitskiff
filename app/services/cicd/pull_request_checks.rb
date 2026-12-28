# frozen_string_literal: true

module Cicd
  # What a pull request's checks tab and merge box show (docs/design/cicd_design.md
  # 9.4): one group per job with its latest main run on the current head, and
  # one row per check with its latest child run there. Declared checks
  # without a run are listed as missing; checks the CI reported without
  # being declared are listed after them.
  class PullRequestChecks
    Group = Data.define(:job, :main, :checks)
    Check = Data.define(:key, :name, :full_name, :run, :declared, :required)
    Summary = Data.define(:total, :passed, :failed, :running, :missing)

    attr_reader :head_sha

    # required: full names the merge gate requires (PullRequests::CheckGate)
    def initialize(pull_request, required: [])
      @pull_request = pull_request
      @required = required
      @repo = pull_request.repo
      @head_sha = pull_request.head_sha
    end

    def groups
      @groups ||= jobs.map do |job|
        Group.new(job:, main: mains[job.binding_key], checks: checks_of(job))
      end
    end

    def summary
      checks = groups.flat_map(&:checks)
      runs = checks.map(&:run)
      Summary.new(total: checks.size, passed: runs.count { |run| run&.passed? },
                  failed: runs.count { |run| run && run.status == CheckLifecycle::COMPLETED && !run.passed? },
                  running: runs.count { |run| run && run.status != CheckLifecycle::COMPLETED }, missing: runs.count(&:nil?))
    end

    def any? = groups.any?

    private

    # Enabled jobs, plus disabled ones that ran on this commit
    # An enabled job wins over a disabled one with the same name (the job a
    # replaced integration left behind)
    def jobs
      enabled = RepositoryAccess.bindings(@repo).includes(:integration).to_a
      ran = Cicd::IntegrationRepo.where(id: runs.map(&:integration_repo_id).uniq, repo_id: @repo.id).includes(:integration).to_a
      (enabled + ran).uniq(&:binding_key).sort_by { |job| [ job.binding_key, job.id ] }
    end

    def runs
      @runs ||= if Gitskiff::Regex::GIT_OID.match?(@head_sha.to_s)
                  Checks::Run.where(repo_id: @repo.id, head_sha: @head_sha).latest_first.to_a
                else
                  []
                end
    end

    # Latest main run per job name
    def mains
      @mains ||= runs.select { |run| run.kind == 'pipeline' }.each_with_object({}) { |run, latest| latest[run.check_key] ||= run }
    end

    def latest_checks
      @latest_checks ||= runs.select { |run| run.kind == 'check' }.each_with_object({}) { |run, latest| latest[run.check_key] ||= run }
    end

    def checks_of(job)
      declared = job.check_keys.map do |key|
        name = job.full_check_name(key)
        Check.new(key:, name: job.check_label(key), full_name: name, run: latest_checks[name], declared: true,
                  required: @required.include?(name))
      end
      prefix = "#{job.binding_key}/"
      extra = latest_checks.filter_map do |name, run|
        key = name.delete_prefix(prefix)
        next if !name.start_with?(prefix) || job.check_keys.include?(key)

        Check.new(key:, name: run.name, full_name: name, run:, declared: false, required: false)
      end
      declared + extra.sort_by(&:full_name)
    end
  end
end
