# frozen_string_literal: true

class WikisController < RepoResourceController
  before_action :load_wiki_space,          except: %i[show init new_page create preview search]
  before_action :load_wiki_node,           only:   %i[page history version edit update update_title delete_page]
  before_action :require_write_permission, only:   %i[new_page create edit update update_title delete_page]

  # GET /:namespace/:repo_path/wiki
  def show
    @wiki_space = @repo.wiki_space
    if @wiki_space.present?
      Repos::Wikis::ListService.new(nil, current_user, @wiki_space, {}).wikis
      @wiki_node = @wiki_space.wiki_nodes.node_file
                              .order(Arel.sql('last_updated_at DESC NULLS LAST, updated_at DESC'))
                              .first

      if @wiki_node.present?
        result          = wiki_service.page_result(@wiki_node)
        @rendered       = result[:rendered]
        @revision_count = result[:revision_count]
        render :page
      end
    end
  end

  # POST /:namespace/:repo_path/wiki/init
  def init
    wiki_space, error = Repos::Wikis::InitService.new(@repo, current_user).init_wiki
    if error
      redirect_to repo_wiki_path(params[:namespace], params[:repo_path]), alert: error
    else
      redirect_to repo_wiki_path(params[:namespace], params[:repo_path]), notice: t('wikis.init_success')
    end
  end

  # GET /:namespace/:repo_path/wiki/new
  def new_page
    @wiki_space      = @repo.wiki_space
    @initial_title   = @repo.wiki_space.nil? ? 'Home' : ''
    # The first page keeps its welcome line; later pages get the page template.
    @initial_content = if @repo.wiki_space.nil?
                         "Welcome to the #{@repo.name} wiki!\n"
                       else
                         TeamTemplates::Resolver.new(@repo.team).content(TeamTemplate::KIND_REPO_WIKI)
                       end
  end

  # POST /:namespace/:repo_path/wiki/pages
  def create
    # Idempotent: also restores the git repo of an existing space when it is gone
    @wiki_space, error = Repos::Wikis::InitService.new(@repo, current_user).init_repo_only
    if error
      flash.now[:alert] = error
      @initial_title   = params[:title].to_s
      @initial_content = params[:content].to_s
      return render :new_page, status: :unprocessable_entity
    end

    wiki_node, = wiki_service.create

    redirect_to repo_wiki_page_path(params[:namespace], params[:repo_path], wiki_node.id),
                notice: t('wikis.create_success')
  rescue Repos::Wikis::ValidationError, Gitskiff::Wiki::CouldNotCreateWikiError => e
    flash.now[:alert] = e.message
    @initial_title   = params[:title].to_s
    @initial_content = params[:content].to_s
    render :new_page, status: :unprocessable_entity
  end

  # GET /:namespace/:repo_path/wiki/search
  def search
    wiki_space = @repo.wiki_space
    q = params[:q].to_s.strip
    if wiki_space.nil? || q.blank?
      @title_results   = []
      @content_results = []
    else
      reader           = Repos::Wikis::ReadService.new(nil, current_user, wiki_space)
      @title_results   = reader.title_matches(q).order(:name).limit(PAGE_SIZE_MD)
      @content_results = reader.path_matches(q).where.not(id: @title_results.pluck(:id))
                               .order(:name).limit(PAGE_SIZE_MD)
    end
    @q = q
    render partial: 'wikis/search_results', locals: {
      owner: params[:namespace], repo_path: params[:repo_path],
      title_results: @title_results, content_results: @content_results, q: @q
    }
  end

  # GET /:namespace/:repo_path/wiki/pages/:sort_id
  def page
    result          = wiki_service.page_result(@wiki_node, version_id: params[:version_id])
    @rendered       = result[:rendered]
    @revision_count = result[:revision_count]
  end

  # GET /:namespace/:repo_path/wiki/pages/:sort_id/history
  def history
    @page_num = (params[:page] || 1).to_i
    @per_page = PAGE_SIZE_LG
    result        = wiki_service.history_result(@wiki_node, page_num: @page_num, per_page: @per_page)
    @commits      = result[:commits]
    @total_count  = result[:total_count]
    @total_pages  = result[:total_pages]
  end

  # GET /:namespace/:repo_path/wiki/pages/:sort_id/history/:sha
  def version
    @sha    = params[:sha]
    result  = wiki_service.version_result(@wiki_node, @sha)
    @rendered = result[:rendered]
    @commit   = result[:commit]
  rescue Repos::Wikis::ValidationError => e
    redirect_to repo_wiki_history_path(params[:namespace], params[:repo_path], @wiki_node.id),
                alert: e.message
  end

  # GET /:namespace/:repo_path/wiki/pages/:sort_id/edit
  def edit
  end

  # PUT /:namespace/:repo_path/wiki/pages/:sort_id
  def update
    wiki_node = Repos::Wikis::WikiService.new(nil, current_user, @wiki_space,
                  params.merge(wiki: (params[:wiki] || {}).merge(sort_id: params[:sort_id]))).update
    redirect_to repo_wiki_page_path(params[:namespace], params[:repo_path], wiki_node.id),
                notice: t('wikis.update_success')
  rescue Repos::Wikis::ValidationError, Repos::Wikis::ConflictError, Gitskiff::Wiki::CouldNotCreateWikiError => e
    flash.now[:alert] = e.message
    @wiki_node = @wiki_space.wiki_nodes.find_by(id: params[:sort_id]) || WikiNode.new
    render :edit, status: :unprocessable_entity
  end

  # PATCH /:namespace/:repo_path/wiki/pages/:sort_id/title
  # Inline rename from the page header (ticket-edit): the page's content is
  # committed as it is, under a generated message. An unchanged title — the
  # editor already drops it; this guards other callers — makes no commit.
  def update_title
    title = params.require(:wiki)[:title].to_s.strip
    return render json: { message: nil } if title == @wiki_node.name

    Repos::Wikis::WikiService.new(nil, current_user, @wiki_space,
      params.merge(wiki: { sort_id: params[:sort_id], new_title: title, content: @wiki_node.content,
                           message: t('wikis.rename_commit_message', old: @wiki_node.name, new: title) })).update
    render json: { message: t('wikis.title_update_success') }
  rescue ActionController::ParameterMissing, Repos::Wikis::ValidationError,
         Repos::Wikis::ConflictError, Gitskiff::Wiki::CouldNotCreateWikiError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # DELETE /:namespace/:repo_path/wiki/pages/:sort_id
  def delete_page
    wiki_service.delete
    redirect_to repo_wiki_path(params[:namespace], params[:repo_path]),
                notice: t('wikis.delete_success')
  rescue Repos::Wikis::ValidationError, Gitskiff::Wiki::CouldNotCreateWikiError => e
    redirect_to repo_wiki_path(params[:namespace], params[:repo_path]), alert: e.message
  end

  private

  def wiki_service
    @wiki_service ||= Repos::Wikis::WikiService.new(nil, current_user, @wiki_space, params)
  end

  def load_wiki_node
    @wiki_node = @wiki_space.wiki_nodes.find(params[:sort_id])
  end

  def load_wiki_space
    @wiki_space = @repo.wiki_space
    unless @wiki_space
      redirect_to repo_wiki_path(params[:namespace], params[:repo_path]),
                  alert: t('wikis.errors.not_initialized')
    end
  end

  # Creating a page: Repo Developer and above (a repository without a wiki
  # yet answers through RepoPolicy). Editing or deleting one: Repo Maintainer
  # and above, or its creator with Repo Developer (RepoConcerns::Wiki)
  def require_write_permission
    allowed = case action_name
              when 'edit', 'update', 'update_title'
                @wiki_space.can?(:update, current_user) { page_creator? }
              when 'delete_page'
                @wiki_space.can?(:delete, current_user) { page_creator? }
              else
                @wiki_space ? @wiki_space.can?(:write, current_user) : RepoPolicy.new(current_user, @repo).write_wiki?
              end
    unless allowed
      redirect_to repo_wiki_path(params[:namespace], params[:repo_path]),
                  alert: t('wikis.errors.no_permission')
    end
  end

  def page_creator?
    current_user && @wiki_node&.creator_id == current_user.id
  end
end
