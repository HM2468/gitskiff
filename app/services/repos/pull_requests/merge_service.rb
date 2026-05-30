module PullRequests
  class MergeService < BaseService
    TARGET_READONLY_ITEMS_DISPLAY_LIMIT = 100

    attr_reader :readonly_items

    def call(pull_request)
      self.pull_request = pull_request
      pull_request.merge_type = if squash?
        # PullRequest::FLAT_BRANCH
        'Flatten'
                                elsif rebase?
        # PullRequest::REBASE_AND_MERGE
        'Rebase'
                                else
        'Merge'
                                  # PullRequest::MERGE_BRANCH
                                end
      validate!
      merge!

      # update used size of repo after merge
      repo.async_update_size
      success
    rescue PullRequests::BaseService::ValidationError => ex
      error(ex.message)
    end

    private

    def validate!
      validate_choose_merge_type!
      validate_pull_request!
      validate_repo!
      validate_branch!
      validate_readonly_items!
      validate_code_owner!
    end


    def validate_choose_merge_type!
      repo_disabled = {
        "merge": repo.merge_disabled,
        "squash": repo.squash_disabled,
        "rebase": repo.rebase_disabled
      }
      res_true = []
      res_false = []
      repo_disabled.each do |key, value|
        if value
          res_true.push(key)
        else
          res_false.push(key)
        end
      end
      if params[:merge_type] == 'merge' && repo.merge_disabled ||
         params[:merge_type] == 'squash' && repo.squash_disabled ||
         params[:merge_type] == 'rebase' && repo.rebase_disabled
        raise_error(('>- The current Pull Request in the repository has been closed and merged %{close_pr}. Please use another merge method (currently available' % { close_pr: res_true.join('/'), open_pr: res_false.join('/') }))
      end
    end

    def validate_code_owner!
      raise_error('pull_request.cannot_merge.state_changed') if pull_request.code_owner_checking?
    end

    def validate_pull_request!
      raise_error('Pull Request marked as draft') if pull_request.draft
      raise_error('No operation permission, failed to merge Pull Request.') unless can?(current_user, :accept_pr, repo)
      raise_error('Pull Request has been merged or closed.') unless pull_request.opened?
      raise_error('Cannot be automatically merged')           unless pull_request.can_be_merged? || pull_request.unchecked?
      raise_error('This Pull Request did not pass the set review')       unless pull_request.already_check?
      raise_error('This Pull Request did not pass the set tests')         unless pull_request.already_test?
      raise_error('Check failed, you are not an administrator and cannot skip the merge check') if repo.check_run? && !can?(current_user, :setting, repo) && pull_request.check_failed?
      raise_error('There are unmerged Pull Request dependencies in the current Pull Request. Please handle the Pull Request dependencies before merging.') unless pull_request.pr_blocks_merged?
    end

    def validate_repo!
      if !can?(current_user, :manage_readonly_pull_request, repo)
        raise_error('The current repository has disabled the Pull Request function and does not support Pull Request operation')
      end
      if repo.in_git_gc?
        raise_error('Merge failed, the repository is undergoing GC, please wait and try again')
      end
    end

    def validate_branch!
      protected_branch = repo.fetch_protected_branch_by_name(pull_request.target_branch)
      branch_type = protected_branch.try(:branch_type)

      case branch_type
      when ProtectedBranch::PB_TYPE_READONLY
        raise_error('The current PR target branch is read-only')
      when ProtectedBranch::PB_TYPE_PROTECTED
        raise_error('No operation permission, failed to merge Pull Request.') unless protected_branch&.really_protected_allow_merge?(current_user)
      end
    end

    def validate_readonly_items!
      return unless repo.paid_team_and_can_readonly?

      exist_readonly_items = repo.readonly_items_under_branch(pull_request.target_branch)
      return if exist_readonly_items.blank?

      origin_modified_items = pull_request.diffs.diff_files.map(&:old_path)
      return if origin_modified_items.blank?

      @readonly_items = origin_modified_items.take(TARGET_READONLY_ITEMS_DISPLAY_LIMIT).select do |item|
        ReadonlyItem.path_readonly?(exist_readonly_items, item)
      end

      raise_error('Unable to merge the Pull Request because the source branch has modified the read-only files set in the target branch.') if @readonly_items.present?
    end

    def merge!
      unless pull_request.diff_refs.base_sha
        raise Gitskiff::Git::Repository::ConflictError, 'Cannot be automatically merged'
      end

      newrev = try_merge

      unless newrev
        raise_error('Cannot be automatically merged')
      end

      pull_request.destroy_source_branch
    rescue Gitskiff::Git::Repository::ConflictError => e
      pull_request.mark_as_unchecked
      pull_request.mark_as_unmergeable
      raise_error(e.message)
    rescue Gitskiff::Git::CommandError, Gitskiff::Git::Repository::GitError => e
      message = e.message
      if squash? && message.include?('conflicts have not been resolved')
        message = "Conflict exists in flattening branch merge, please try the default merge method\n#{message}"
      end
      raise_error(message)
    rescue StandardError => e
      log_hash = {
        repo: repo.path_with_namespace,
        iid: pull_request.iid,
        message: e.message
      }
      Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{log_hash}"
      raise_error('Cannot be automatically merged')
    end

    def squash?
      params[:merge_type] == 'squash'
    end

    def rebase?
      params[:merge_type] == 'rebase'
    end

    def commit_message
      params[:message].presence || "Merge pull request !#{pull_request.iid} from #{pull_request.name}/#{pull_request.source_branch}\n"
    end

    def try_merge
      if squash?
        repository.squash(current_user, pull_request, commit_message, remote_ip:)
      elsif rebase?
        repository.rebase(current_user, pull_request, remote_ip:)
      else
        repository.merge(current_user, pull_request.diff_refs.head_sha, pull_request, commit_message, remote_ip:)
      end
    end

    def prune_source_branch
      params[:prune_source_branch] || pull_request.prune_branch
    end

    def remote_ip
      params[:remote_ip]
    end
  end
end
