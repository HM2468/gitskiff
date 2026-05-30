module PullRequests
  class BuildService < ::PullRequests::BaseService
    def call
      self.pull_request = PullRequest.new
      pull_request.title = params[:title]
      pull_request.prune_branch = params[:prune_branch]
      pull_request.author = current_user
      pull_request.repo   = find_target_repo
      pull_request.source = find_source_repo
      pull_request.target_branch  = find_target_branch
      pull_request.source_branch  = find_source_branch
      pull_request.can_be_created = repos_and_branches_valid?
      pull_request.close_related_ticket = repo&.pr_make_ticket_complete?
      pull_request
    end

    private

    def find_target_repo
      repo
    end

    def find_source_repo
      if params[:source_repo].present?
        Repo.find_by(id: params[:source_repo])
      elsif params[:source_user] != params[:target_user]
        repo.user_fork(params[:source_user])
      else
        repo
      end
    end

    def find_target_branch
      params[:target_branch].presence || target_repo.default_branch
    end

    def find_source_branch
      params[:source_branch].presence || params[:branch].presence || source_repo.default_branch
    end
  end
end
