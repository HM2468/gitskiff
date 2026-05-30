module PullRequests
  class BaseService < ::BaseService
    ValidationError = Class.new(StandardError)

    private

    attr_accessor :pull_request

    delegate :target_repo,
      :target_branch,
      :source_repo,
      :source_branch,
      :target_branch_exists?,
      :source_branch_exists?,
      :errors,
      to: :pull_request

    def raise_error(message)
      raise ValidationError, message
    end

    def repos_and_branches_valid?
      validate_repos!
      validate_branches!

      duplicate = pull_request.duplicate_pull
      return true unless duplicate

      link = link_to("!#{duplicate.iid} #{duplicate.title}", url_helpers.repo_pull_request_path(owner: duplicate.repo.owner_name, repo_path: duplicate.repo.path, iid: duplicate.iid))
      raise_error(('A Pull Request with the same source branch and target branch already exists: %{url}' % { url: link }).html_safe)
    rescue ValidationError => ex
      errors.add(:base, ex.message)
      false
    end

    def url_helpers
      Gitskiff::Routes.url_helpers
    end

    def link_to(*args)
      ActionController::Base.helpers.link_to(*args)
    end

    def validate_repos!
      raise_error('Target repository does not exist') if target_repo.nil?
      raise_error('Source repository does not exist') if source_repo.nil?

      raise_error('Cannot create Pull Request as the target repository is in a Pending/Closed state') unless target_repo.started?
      raise_error('The target repository is performing repository GC, please wait') if target_repo.git_gc_locked?
      raise_error('The target repository has not enabled Pull Request.') unless target_repo.pull_requests_enabled?
      raise_error('No permission to create a new Pull Request.') unless can?(current_user, :write_pull_request, target_repo)

      unless can?(current_user, :download_code, source_repo)
        pull_request.source_repo = nil
        raise_error('No permission to fetch source repository code')
      end

      raise_error('Target repository is empty') if target_repo.empty_repo?
      raise_error('Source repository is empty') if source_repo.empty_repo?
    end

    def validate_branches!
      raise_error('Source branch and target branch must be selected') unless branches_present?
      raise_error('Must select a different branch') if same_source_and_target?

      raise_error(('Target branch %{branch} does not exist.' % { branch: target_branch })) unless target_branch_exists?
      raise_error(('Source branch %{branch} does not exist' % { branch: source_branch })) unless source_branch_exists?

      raise_error(('The target branch %{branch} is a read-only branch' % { branch: target_branch })) if target_branch_readonly?
    end

    def branches_present?
      target_branch.present? && source_branch.present?
    end

    def same_repo?
      source_repo == target_repo
    end

    def same_source_and_target?
      same_repo? && target_branch == source_branch
    end

    def target_branch_readonly?
      target_repo.protected_branch_isreadonly?(target_branch)
    end
  end
end
