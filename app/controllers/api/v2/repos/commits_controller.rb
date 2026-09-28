# frozen_string_literal: true

class Api::V2::Repos::CommitsController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'repo:read'

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/commits?ref=&path=&author=&since=&until=
  def index
    page     = [ params[:page].to_i, DEFAULT_PAGE ].max
    per_page = clamp_per_page(params[:per_page], default: PAGE_SIZE_LG)
    result   = Repos::Commits::ListService.new(
      @repo, current_user,
      **params.permit(:ref, :path, :author, :since, :until).to_h.symbolize_keys, page:, per_page:
    ).call

    # Gitaly already returns the requested page
    commits = result.payload[:commits]
    set_pagination_headers(Kaminari.paginate_array(commits, total_count: result.payload[:total_count]).page(page).per(per_page))
    render_resource(commits, as: :commit)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/commits/:sha
  def show
    commit = @repo.repository.commit(params[:sha])
    return not_found unless commit

    body = serialize(commit, as: :commit).to_h
    body['files'] = serialize(commit.diffs(@repo, expanded: true).diff_files.to_a, as: :diff_file).to_h
    render json: body
  end
end
