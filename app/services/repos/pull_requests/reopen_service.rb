module PullRequests
  class ReopenService < ::PullRequests::BaseService
    def initialize(current_user, repo, params, pull_request)
      @repo, @params, @current_user = repo, params, current_user
      self.pull_request = pull_request
    end

    def call
      unless pull_request.closed?
        pull_request.errors.add(:base, 'A non-closed pull request cannot be reopened')
        return pull_request
      end
      if check_reopen
        PullRequests::UpdateService.new(@repo, @current_user, { state_event: :reopen }).call(pull_request)
      end

      pull_request
    end

    def check_reopen
      if research_pull_request.source.blank?
        errors.add(:base, 'Source branch does not exist')
        return false
      end

      repos_and_branches_valid?
    end

    def research_pull_request
      @research_pull_request ||= @repo.pull_requests.find_by(id: pull_request.id)
    end
  end
end
