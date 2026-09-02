# frozen_string_literal: true

module Comments
  class LoadService < Service::RepoBase
    def call
      target_type = params[:target_type]
      target_id   = params[:target_id]

      case target_type
      when 'ticket'
        repo.issues.find(target_id).comments.inc_author_repo.fresh
      when 'pull_request'
        repo.pull_requests.find(target_id).pr_comments.inc_author_repo.fresh
      end
    end
  end
end
