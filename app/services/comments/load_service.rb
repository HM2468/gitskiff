# frozen_string_literal: true

module Comments
  class LoadService < Service::RepoBase
    def call
      repo.pull_requests.find(params[:target_id]).pr_comments.inc_author_repo.fresh
    end
  end
end
