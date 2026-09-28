# frozen_string_literal: true

class Api::V2::Repos::ReleasesController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/releases
  def index
    render_collection(@repo.releases.includes(:author, :repo).order(id: :desc), as: :release)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/releases/:id
  def show
    release = @repo.releases.includes(:author, :attach_files, :zip_attach_file, :tar_gz_attach_file).find(params[:id])
    render_resource(release, as: :release, with_traits: :detail)
  end
end
