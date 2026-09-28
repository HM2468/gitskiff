# frozen_string_literal: true

# Read-only: member management is a repo-settings surface and stays in the Web
# repo settings. Listing needs the same permission as the settings page.
class Api::V2::Repos::MembersController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/members
  def index
    return unless authorize_repo!(:setting)

    render_collection(@repo.repo_members.includes(:user).order(access_level: :desc, created_at: :asc), as: :repo_member)
  end
end
