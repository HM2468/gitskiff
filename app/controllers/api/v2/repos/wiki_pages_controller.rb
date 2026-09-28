# frozen_string_literal: true

# Read-only repo wiki. Same read rule as the Web wiki (WikiSpace#can?(:read));
# a wiki the user cannot read answers 404.
class Api::V2::Repos::WikiPagesController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'wiki:read'

  before_action :load_wiki_space
  before_action :load_node, only: %i[show history version]

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages
  def index
    return render json: [] unless @wiki_space

    render_resource(reader.nodes, as: :wiki_page)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages/:sort_id
  def show
    render_resource(@node, as: :wiki_page, with_traits: :detail)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages/:sort_id/history
  def history
    page     = [ params[:page].to_i, DEFAULT_PAGE ].max
    per_page = clamp_per_page(params[:per_page], default: PAGE_SIZE_LG)
    commits, total = reader.history(@node, page:, per_page:)

    # History is paged by Gitaly, so the array already is the requested page
    records = Kaminari.paginate_array(commits, total_count: total).page(page).per(per_page)
    set_pagination_headers(records)
    render_resource(commits, as: :commit)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages/:sort_id/history/:sha
  def version
    content, commit = reader.version(@node, params[:sha])
    return not_found if content.nil?

    version = WikiVersionSerializer::Version.new(page: @node, sha: params[:sha], content:, commit:)
    render_resource(version, as: :wiki_version)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/search?q=
  def search
    query = params[:q].to_s.strip
    return validation_failed('q is required', { q: [ 'is missing' ] }) if query.blank?
    return render_page([]) unless @wiki_space

    render_collection(reader.search(query), as: :wiki_page)
  end

  private

  # Not initialized: list endpoints answer an empty array, page endpoints 404
  def load_wiki_space
    @wiki_space = @repo.wiki_space
    not_found if @wiki_space && !@wiki_space.can?(:read, current_user)
  end

  def load_node
    @node = @wiki_space && reader.find_node(params[:sort_id])
    not_found unless @node
  end

  def reader
    @reader ||= Repos::Wikis::ReadService.new(nil, current_user, @wiki_space)
  end
end
