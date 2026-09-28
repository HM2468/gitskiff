# frozen_string_literal: true

# Loads @repo from /namespaces/:namespace_path/repos/:repo_path. Repos the user cannot read answer
# 404, so private repo existence is never leaked.
module Api::V2::RepoScoped
  extend ActiveSupport::Concern

  included do
    before_action :load_repo
  end

  private

  def load_repo
    @repo = Repo.find_with_namespace("#{params[:namespace_path]}/#{params[:repo_path]}")
    not_found unless @repo && can?(current_user, :read, @repo)
  end

  # 404 when the repo is hidden from the user, 403 when it is readable but the
  # action is not allowed
  def authorize_repo!(action)
    return true if can?(current_user, action, @repo)

    forbidden
    false
  end
end
