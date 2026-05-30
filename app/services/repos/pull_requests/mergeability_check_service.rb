# frozen_string_literal: true

module PullRequests
  class MergeabilityCheckService
    LockError = Class.new(StandardError)

    delegate :repo, to: :@pull_request
    delegate :repository, to: :repo

    def initialize(pull_request)
      @pull_request = pull_request
    end

    def call
      pull_request.mark_as_unchecked

      if pull_request.diff_refs.base_sha.blank?
        pull_request.mark_as_unmergeable
      elsif commit_sha = merge_to_ref
        pull_request.update_column(:merge_commit_sha, commit_sha)
        pull_request.mark_as_mergeable
      else
        pr_conflict_service = ::PullRequests::Conflicts::BaseService.new(nil, @pull_request)
        pr_conflict_service.send(:pull_request_validate!)
        pr_conflict_service.send(:conflicts_validate!)
        pull_request.mark_as_resolveable
      end
    rescue ::PullRequests::Conflicts::BaseService::ValidationError
      pull_request.mark_as_unmergeable
    rescue LockError
      # FIXME PG lock timeout
    end

    private

    attr_reader :pull_request

    def merge_to_ref
      message = "Pre Merge pull request !#{pull_request.iid} from #{pull_request.author.name}/#{pull_request.source_branch}\n"

      repository.merge_to_ref(
        pull_request.author,
        source_sha: pull_request.diff_refs.head_sha,
        branch: pull_request.target_branch,
        target_ref: pull_request.merge_reference_name,
        message:,
        first_parent_ref: nil,
        allow_conflicts: false)
    rescue Gitskiff::Git::CommandError => e
      info = {
        repo: repo.id,
        path_with_namespace: repo.path_with_namespace,
        iid: pull_request.iid,
        diff_refs: pull_request.diff_refs.as_json,
        message: e.message
      }
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{info.to_json}"

      raise LockError, e.message if e.message.include?('Please refresh and try again')
      raise LockError, e.message if e.message.include?('canceling statement due to lock timeout')
      raise LockError, e.message if e.message.include?('primary gitaly is not healthy')

      nil
    end
  end
end
