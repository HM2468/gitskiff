# frozen_string_literal: true

class RepoPullRequestsController < RepoResourceController
  before_action :authenticate_user!

  # GET /:owner/:repo_path/pull/new
  def new
    @base_branch    = params[:base]    || @repo.default_branch
    @compare_branch = params[:compare] || @repo.default_branch
  end
end
