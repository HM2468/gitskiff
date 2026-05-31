# frozen_string_literal: true

class WikisController < RepoResourceController
  before_action :load_wiki_space,          except: %i[show init new_page create preview search]
  before_action :load_wiki_node,           only:   %i[page history version edit update delete_page]
  before_action :require_write_permission, only:   %i[new_page create edit update delete_page]

  # GET /:owner/:repo_path/wiki
  def show
    @wiki_space = @repo.wiki_space
    if @wiki_space.present?
      Repos::Wikis::ListService.new(nil, current_user, @wiki_space, {}).wikis
    end
  end

  # POST /:owner/:repo_path/wiki/init
  def init
    wiki_space, error = Repos::Wikis::InitService.new(@repo, current_user).init_wiki
    if error
      redirect_to repo_wiki_path(params[:owner], params[:repo_path]), alert: error
    else
      redirect_to repo_wiki_path(params[:owner], params[:repo_path]), notice: t('wikis.init_success')
    end
  end

  # POST /:owner/:repo_path/wiki/preview
  def preview
    render html: helpers.markup('content.md', params[:content].to_s, pipeline: :wiki).html_safe
  end

  # GET /:owner/:repo_path/wiki/new
  def new_page
    @initial_title   = @repo.wiki_space.nil? ? 'Home' : ''
    @initial_content = @repo.wiki_space.nil? ? "Welcome to the #{@repo.name} wiki!\n" : ''
  end

  # POST /:owner/:repo_path/wiki/pages
  def create
    if @repo.wiki_space.nil?
      @wiki_space, error = Repos::Wikis::InitService.new(@repo, current_user).init_repo_only
      if error
        flash.now[:alert] = error
        @initial_title   = params[:title].to_s
        @initial_content = params[:content].to_s
        return render :new_page, status: :unprocessable_entity
      end
    else
      @wiki_space = @repo.wiki_space
    end

    service = Repos::Wikis::WikiService.new(nil, current_user, @wiki_space, params)
    wiki_node, = service.create

    redirect_to repo_wiki_page_path(params[:owner], params[:repo_path], wiki_node.id),
                notice: t('wikis.create_success')
  rescue Repos::Wikis::ValidationError => e
    flash.now[:alert] = e.message
    @initial_title   = params[:title].to_s
    @initial_content = params[:content].to_s
    render :new_page, status: :unprocessable_entity
  end

  # GET /:owner/:repo_path/wiki/search
  def search
    wiki_space = @repo.wiki_space
    q = params[:q].to_s.strip
    if wiki_space.nil? || q.blank?
      @title_results   = []
      @content_results = []
    else
      base = wiki_space.wiki_nodes.where(node_type: WikiNode::FILE_TYPE)
      @title_results   = base.where('name ILIKE ?', "%#{q}%").order(:name).limit(10)
      title_ids        = @title_results.pluck(:id)
      @content_results = base.where.not(id: title_ids)
                             .where('git_path ILIKE ?', "%#{q}%")
                             .order(:name).limit(10)
    end
    @q = q
    render partial: 'wikis/search_results', locals: {
      owner: params[:owner], repo_path: params[:repo_path],
      title_results: @title_results, content_results: @content_results, q: @q
    }
  end

  # GET /:owner/:repo_path/wiki/pages/:sort_id
  def page
    wiki_page = @wiki_space.wiki.get_wiki_page(
      @wiki_node.git_path,
      sha:  params[:version_id].presence || Gitskiff::Wiki::BRANCH,
      type: @wiki_node.file? ? :blob : :tree
    )
    @rendered = wiki_page ? helpers.render_wiki_content(wiki_page) : ''

    service = Repos::Wikis::WikiService.new(nil, current_user, @wiki_space,
                params.merge(sort_id: @wiki_node.id, extname: @wiki_node.extname.presence || '.md'))
    commits, = service.history(limit: 1000, offset: 0)
    @revision_count = commits.size
  rescue Repos::Wikis::ValidationError
    @revision_count = 0
  end

  # GET /:owner/:repo_path/wiki/pages/:sort_id/history
  def history
    @page_num  = (params[:page] || 1).to_i
    @per_page  = PAGE_SIZE_LG
    service    = Repos::Wikis::WikiService.new(nil, current_user, @wiki_space, params)
    @commits, @total_count = service.history(limit: @per_page, offset: (@page_num - 1) * @per_page)
    @total_pages = (@total_count.to_f / @per_page).ceil
  rescue Repos::Wikis::ValidationError => e
    redirect_to repo_wiki_page_path(params[:owner], params[:repo_path], params[:sort_id]),
                alert: e.message
  end

  # GET /:owner/:repo_path/wiki/pages/:sort_id/history/:sha
  def version
    sha     = params[:sha]
    service = Repos::Wikis::WikiService.new(nil, current_user, @wiki_space,
                params.merge(extname: @wiki_node.extname.presence || '.md'))
    wiki_page = service.send(:find_page, @wiki_node.title, @wiki_node.parent_path, sha)
    if wiki_page.nil?
      redirect_to repo_wiki_history_path(params[:owner], params[:repo_path], @wiki_node.id),
                  alert: t('wikis.history.version_not_found')
      return
    end
    @sha      = sha
    @rendered = helpers.render_wiki_content(wiki_page)
    raw_commit = @wiki_space.wiki.repository.commit(sha)
    @commit = Commit.new(raw_commit) if raw_commit
  rescue => e
    redirect_to repo_wiki_history_path(params[:owner], params[:repo_path], @wiki_node.id),
                alert: e.message
  end

  # GET /:owner/:repo_path/wiki/pages/:sort_id/edit
  def edit
  end

  # PUT /:owner/:repo_path/wiki/pages/:sort_id
  def update
    merged  = params.merge(wiki: (params[:wiki] || {}).merge(sort_id: params[:sort_id]))
    service = Repos::Wikis::WikiService.new(nil, current_user, @wiki_space, merged)
    wiki_node = service.update
    redirect_to repo_wiki_page_path(params[:owner], params[:repo_path], wiki_node.id),
                notice: t('wikis.update_success')
  rescue Repos::Wikis::ValidationError, Repos::Wikis::ConflictError => e
    flash.now[:alert] = e.message
    @wiki_node = @wiki_space.wiki_nodes.find_by(id: params[:sort_id]) || WikiNode.new
    render :edit, status: :unprocessable_entity
  end

  # DELETE /:owner/:repo_path/wiki/pages/:sort_id
  def delete_page
    service = Repos::Wikis::WikiService.new(nil, current_user, @wiki_space, params.merge(
      sort_id: params[:sort_id],
      is_file:  1
    ))
    service.delete
    redirect_to repo_wiki_path(params[:owner], params[:repo_path]),
                notice: t('wikis.delete_success')
  rescue Repos::Wikis::ValidationError => e
    redirect_to repo_wiki_path(params[:owner], params[:repo_path]), alert: e.message
  end

  private

  def load_wiki_node
    @wiki_node = @wiki_space.wiki_nodes.find(params[:sort_id])
  end

  def load_wiki_space
    @wiki_space = @repo.wiki_space
    unless @wiki_space
      redirect_to repo_wiki_path(params[:owner], params[:repo_path]),
                  alert: t('wikis.errors.not_initialized')
    end
  end

  def require_write_permission
    allowed = if @wiki_space
                @wiki_space.can?(:write, current_user)
              else
                RepoPolicy.new(current_user, @repo).write_wiki?
              end
    unless allowed
      redirect_to repo_wiki_path(params[:owner], params[:repo_path]),
                  alert: t('wikis.errors.no_permission')
    end
  end
end
