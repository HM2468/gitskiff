# frozen_string_literal: true

# Repo wiki. Same rules and services as the Web WikisController: reading
# needs Repo Viewer (404 otherwise), creating a page Repo Developer, editing
# or deleting one Repo Maintainer or the page's creator with Repo Developer
# (403 otherwise). The first page created initializes the wiki. A repo wiki
# is a flat list of pages (no folders).
class Api::V2::Repos::WikiPagesController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'wiki:read'
  requires_scope 'wiki:write', only: %i[create update destroy]

  # Error classes live in Repos::Wikis::BaseService's file (not autoloadable by name)
  rescue_from 'Repos::Wikis::ValidationError', 'Repos::Wikis::RepoActionError', 'Gitskiff::Wiki::CouldNotCreateWikiError',
              with: ->(e) { validation_failed(e.message) }
  rescue_from 'Repos::Wikis::ConflictError', with: ->(e) { render_error(e.message, :conflict) }

  before_action :load_wiki_space
  before_action :load_node, only: %i[show history version update destroy]
  before_action :authorize_write!, only: %i[create update destroy]

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages
  def index
    return render json: [] unless @wiki_space

    render_resource(reader.nodes, as: :wiki_page)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages/:sort_id
  def show
    render_resource(@node, as: :wiki_page, with_traits: :detail)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages
  def create
    return validation_failed('title is required', { title: [ 'is missing' ] }) if params[:title].blank?

    # Idempotent: also restores the git repo of an existing space when it is gone
    @wiki_space, error = Repos::Wikis::InitService.new(@repo, current_user).init_repo_only
    return validation_failed(error) if error

    node, = wiki_service(title: params[:title].to_s, content: params[:content].to_s,
                         wiki: { message: params[:message] }).create
    render_created(node, as: :wiki_page, with_traits: :detail,
                         location: api_v2_repo_wiki_page_url(params[:namespace_path], params[:repo_path], node.id))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages/:sort_id
  # Omitted title / content keep their current value. With last_updated_at
  # (from a previous read) a page changed since then answers 409.
  def update
    return validation_failed('Only pages can be updated', { sort_id: [ 'is a folder' ] }) unless @node.file?

    wiki = {
      sort_id: @node.id,
      new_title: params.key?(:title) ? params[:title].to_s : @node.name,
      content: params.key?(:content) ? params[:content].to_s : @node.content,
      message: params[:message],
      last_edit_time: params[:last_updated_at],
      force: params[:last_updated_at].present? ? 0 : 1
    }
    node = wiki_service(wiki:).update
    render_resource(node.reload, as: :wiki_page, with_traits: :detail)
  end

  # DELETE /api/v2/namespaces/:namespace_path/repos/:repo_path/wiki/pages/:sort_id
  def destroy
    wiki_service(sort_id: @node.id).delete
    head :no_content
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

  # Readable but not writable: 403. Creating a page needs Repo Developer;
  # editing or deleting one Repo Maintainer, or the page's creator with Repo
  # Developer (RepoConcerns::Wiki)
  def authorize_write!
    allowed = case action_name
              when 'update'  then @wiki_space.can?(:update, current_user) { page_creator? }
              when 'destroy' then @wiki_space.can?(:delete, current_user) { page_creator? }
              else                @wiki_space ? @wiki_space.can?(:write, current_user) : RepoPolicy.new(current_user, @repo).write_wiki?
              end
    forbidden unless allowed
  end

  def page_creator?
    @node.present? && @node.creator_id == current_user.id
  end

  def wiki_service(service_params)
    Repos::Wikis::WikiService.new(nil, current_user, @wiki_space, service_params)
  end

  def reader
    @reader ||= Repos::Wikis::ReadService.new(nil, current_user, @wiki_space)
  end
end
