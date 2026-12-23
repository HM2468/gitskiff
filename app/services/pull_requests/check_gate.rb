# frozen_string_literal: true

module PullRequests
  # The required-checks merge gate (docs/cicd_design.md 10). Active while the
  # pull request's protection policy has require_status_checks on and names
  # required checks; then every required check must have passed on head_sha:
  # its latest child run there completed with a conclusion the CI reported
  # as passing (Checks::Run::PASSING_CONCLUSIONS). A check with no run, one
  # no enabled job declares any more, a running one and one the system ended
  # (cancelled / timed_out / error) all block. Results never carry over from
  # an older commit. Merge (Repos::PullRequests::MergeService) evaluates it on
  # the commit it merges; every future merge entry point must go through it.
  class CheckGate
    Check = Data.define(:name, :run, :state) do
      def passed? = state == :passed
    end
    Result = Data.define(:active, :checks) do
      def passed? = !active || checks.all?(&:passed?)
      def blocking = checks.reject(&:passed?)
      def required_names = checks.map(&:name)
    end

    def initialize(pull_request, head_sha: pull_request.head_sha)
      @pull_request = pull_request
      @head_sha = head_sha
    end

    def call
      names = required_names
      return Result.new(active: false, checks: []) if names.empty?

      runs = Cicd::CheckResults.latest(repo_id: @pull_request.repo_id, head_sha: @head_sha.to_s, names:)
      declared = declared_names
      Result.new(active: true, checks: names.map { |name| check(name, runs[name], declared) })
    end

    private

    def required_names
      policy = @pull_request.current_protection_policy
      return [] unless policy&.require_status_checks

      Array(policy.status_check_rules['required_checks'])
    end

    # Full names of the checks the repository's enabled jobs declare
    def declared_names
      Cicd::RepositoryAccess.bindings(@pull_request.repo).flat_map { |job| job.check_keys.map { |key| job.full_check_name(key) } }
    end

    def check(name, run, declared)
      state = if !declared.include?(name) || run.nil? then :missing
              elsif run.status != CheckLifecycle::COMPLETED then :pending
              elsif run.passed? then :passed
              else :failed
              end
      Check.new(name:, run:, state:)
    end
  end
end
