# frozen_string_literal: true

class ReposController < RepoResourceController
  NEW_ACTIONS = [ :index, :new, :create, :check_path ].freeze

  skip_before_action :load_repo,            only: NEW_ACTIONS
  skip_before_action :load_repository,      only: NEW_ACTIONS
  skip_before_action :check_block,          only: NEW_ACTIONS
  skip_before_action :check_content_review, only: NEW_ACTIONS
  skip_before_action :set_repo_nav_counts,  only: NEW_ACTIONS
  skip_after_action  :release_resource,     only: NEW_ACTIONS

  before_action :authenticate_user!, only: NEW_ACTIONS
  before_action :set_ref_and_path,   only: [ :show, :tree, :logs_tree ]
  before_action :load_blob_params,   only: [ :blob, :raw ]

  # GET /repos
  def index
    @q    = params[:q].to_s.strip
    @sort = params[:sort].presence || 'updated'
    @type = params[:type].presence || 'all'

    repos = current_user.repos
                        .joins(:namespace).readonly(false)
                        .includes(namespace: [ :team ], lang: [])

    repos = repos.where("repos.name ILIKE :q OR repos.path ILIKE :q", q: "%#{@q}%") if @q.present?

    repos = case @type
            when 'public'   then repos.where(visibility: 'public')
            when 'private'  then repos.where(visibility: 'private')
            when 'internal' then repos.where(visibility: 'internal')
            else repos
            end

    repos = case @sort
            when 'name'  then repos.reorder('repos.name asc')
            when 'stars' then repos.reorder('repos.stars_count desc nulls last')
            else              repos.reorder('repos.updated_at desc nulls last')
            end

    @repos = repos.page(params[:page] || 1).per(20)

    if request.xhr?
      render 'home/repos_list_items', layout: false, locals: { repos: @repos }
    else
      render 'home/repos_list', layout: false
    end
  end

  # GET /repos/check_path?namespace_path=xxx&path=yyy
  def check_path
    namespace_path = params[:namespace_path].to_s.strip
    path           = params[:path].to_s.strip

    if path.blank?
      return render json: { available: false, message: t('repos.new.path_blank') }
    end

    namespace = Namespace.find_by(complete_path: namespace_path)
    unless namespace
      return render json: { available: false, message: t('repos.new.namespace_not_found') }
    end

    if Repo.exists_same_path_with_namespace?(namespace.id, path)
      render json: { available: false, message: t('repos.new.path_taken') }
    else
      render json: { available: true, message: t('repos.new.path_available') }
    end
  end

  # GET /repos/new
  def new
    @repo = Repo.new(visibility: 'private')
    @namespaces = Namespace.where(owner_id: current_user.id).order(:path)
    @gitignore_options = Repo::GIT_INGORE_LANGUAGE
  end

  # POST /repos
  def create
    rp = repo_params.to_h
    rp[:name] = rp[:path] if rp[:name].blank?
    svc_params = {
      repo:       rp,
      readme:     params[:readme].present? ? '1' : nil,
      ignore:     params[:ignore].presence,
      getlocal:   I18n.locale.to_s
    }.compact
    @repo = Repos::CreateService.new(current_user, svc_params).create
    if @repo.persisted?
      redirect_to repo_path(@repo.namespace.path, @repo.path)
    else
      flash.now[:alert] = @repo.errors[:base].first if @repo.errors[:base].any?
      @namespaces = Namespace.where(owner_id: current_user.id).order(:path)
      @gitignore_options = Repo::GIT_INGORE_LANGUAGE
      render :new, status: :unprocessable_entity
    end
  end

  # GET /:owner/:repo_path
  def show
    result = Repos::SummaryService.new(@repo, current_user, ref: @ref).execute
    @summary = result

    if @repo.empty_repo?
      render :empty and return
    end

    tree_result = Repos::TreeService.new(@repo, current_user, ref_and_path: @ref).execute
    if tree_result[:status] == :error
      @error = tree_result[:message]
      render :error, status: tree_result[:http_status] || :unprocessable_entity
      return
    end

    @tree = tree_result
    respond_to do |fmt|
      fmt.html
      fmt.json { render json: tree_result }
    end
  end

  # GET /:owner/:repo_path/tree/*ref_and_path
  def tree
    result = Repos::TreeService.new(@repo, current_user, ref_and_path: params[:ref_and_path]).execute
    if result[:status] == :error
      @error = result[:message]
      respond_to do |fmt|
        fmt.html { render :error, status: result[:http_status] || :unprocessable_entity }
        fmt.json { render json: { error: result[:message] }, status: result[:http_status] || :unprocessable_entity }
      end
      return
    end
    @tree = result
    @summary = Repos::SummaryService.new(@repo, current_user, ref: result[:ref]).execute
    respond_to do |fmt|
      fmt.html { render :show }
      fmt.json { render json: result }
    end
  end

  # GET /:owner/:repo_path/files/search?ref=...&q=...
  # GET /:owner/:repo_path/commits/*ref
  def commits
    @ref        = params[:ref].presence || @repo.default_branch
    @page       = (params[:page] || 1).to_i
    per_page    = 35
    @author     = params[:author].presence
    @since      = params[:since].presence
    @until      = params[:until].presence

    after_time  = @since.present? ? (Time.zone.parse(@since) rescue nil) : nil
    before_time = @until.present? ? (Time.zone.parse(@until).end_of_day rescue nil) : nil

    filter_opts = {
      limit:  per_page,
      offset: (@page - 1) * per_page,
      author: @author,
      after:  after_time,
      before: before_time
    }.compact

    @commits = @repo.repository.commits(@ref, **filter_opts) || []

    count_opts = { ref: @ref, author: @author, after: after_time, before: before_time }.compact
    total_count  = @repo.repository.raw_repository.count_commits(count_opts)
    @total_pages = [(total_count.to_f / per_page).ceil, 1].max

    # contributors for author filter dropdown (top 20 by recent commit)
    @contributors = @repo.repository.commits(@ref, limit: 200)
                         .map { |c| { name: c.author_name, email: c.author_email } }
                         .uniq { |c| c[:email] }
                         .first(20)

    # pre-fetch users by email to avoid N+1 and power avatar display
    emails = (@commits.map(&:author_email) + @contributors.map { |c| c[:email] }).uniq
    @commit_users_by_email = User.where(email: emails).index_by(&:email)
  end

  def files_search
    ref   = params[:ref].presence || @repo.default_branch
    query = params[:q].to_s.strip

    return render json: { files: [] } if query.blank?

    # One Gitaly call returns all blobs and trees with path + id.
    # Match against the full path, then rank by match position (name > prefix > anywhere).
    pattern = Regexp.new(Regexp.escape(query), Regexp::IGNORECASE)
    entries = @repo.repository.raw_repository.ls_tree(ref, recursive: true, trees: true)
                   .select { |e| e.path.to_s =~ pattern }

    # Rank: 0 = name exact, 1 = name contains, 2 = path contains
    ranked = entries.sort_by do |e|
      name = File.basename(e.path.to_s)
      if name.downcase == query.downcase then 0
      elsif name =~ pattern             then 1
      else                                   2
      end
    end

    files = ranked.first(50).map do |e|
      { path: e.path.to_s, blob_id: e.id, type: e.type.to_s }
    end

    render json: { files: files }
  end

  # GET /:owner/:repo_path/refs?type=branches|tags&q=filter
  def refs
    default_branch = @repo.default_branch

    if params[:type] == 'tags'
      tags = @repo.repository.tags
      q    = params[:q].to_s.strip.downcase
      tags = tags.select { |t| t.name.downcase.include?(q) } if q.present?

      render json: {
        type:           'tags',
        default_branch:,
        refs:           tags.map { |t|
          commit = t.dereferenced_target
          {
            name:           t.name,
            committed_date: commit&.committed_date,
            message:        commit&.safe_message&.lines&.first&.strip
          }
        }
      }
    else
      result  = Branches::ListService.new(@repo, current_user).execute(
        scope:   'all',
        search:  params[:q].to_s.presence,
        page:    1,
        per_page: 100
      )

      render json: {
        type:           'branches',
        default_branch:,
        refs:           result[:branches].map { |b|
          commit = b.commit
          {
            name:           b.name,
            committed_date: commit&.committed_date,
            message:        commit&.safe_message&.lines&.first&.strip
          }
        }
      }
    end
  end

  # GET /:owner/:repo_path/branches
  # GET /:owner/:repo_path/blob/:blob_id?ref=...&path=...
  def blob
    result = Repos::BlobService.new(@repo, current_user,
                                    ref: @blob_ref, blob_id: @blob_id, path: @blob_path).execute
    if result[:status] == :error
      @error = result[:message]
      render :error, status: result[:http_status] || :unprocessable_entity
      return
    end

    @blob    = result
    @summary = Repos::SummaryService.new(@repo, current_user, ref: @blob_ref || @repo.default_branch).execute

    respond_to do |fmt|
      fmt.html
      fmt.json { render json: result.except(:content, :raw_content) }
    end
  end

  # GET /:owner/:repo_path/raw/:blob_id
  def raw
    result = Repos::BlobService.new(@repo, current_user,
                                    ref: @blob_ref, blob_id: @blob_id, path: @blob_path).execute
    if result[:status] == :error
      render plain: result[:message], status: result[:http_status] || :not_found
      return
    end

    if result[:is_binary] && !result[:is_image]
      send_data result[:raw_content].to_s,
                type: result[:mime_type] || 'application/octet-stream',
                disposition: 'inline',
                filename: result[:name]
    else
      render plain: result[:raw_content].to_s,
             content_type: result[:mime_type] || 'text/plain; charset=utf-8'
    end
  end

  # GET /:owner/:repo_path/logs_tree/*ref_and_path
  def logs_tree
    result = Repos::LogsTreeService.new(
      @repo, current_user,
      ref_and_path: params[:ref_and_path],
      offset:       params[:offset].to_i
    ).execute

    if result[:status] == :error
      render plain: result[:message], status: result[:http_status] || :unprocessable_entity
      return
    end

    render json: RepoLogsTreeSerializer.new(result).as_json
  end

  private

  def repo_params
    params.require(:repo).permit(:name, :path, :description, :visibility, :namespace_id,
                                 :namespace_path, :initialize_with_readme, :default_branch)
  end

  def load_repo
    @repo = Repo.find_with_namespace("#{params[:owner]}/#{params[:repo_path]}")

    unless @repo
      render_404 and return
    end

    unless @repo.visibility_public? || can?(current_user, :read, @repo)
      logged_in? ? render_403 : login_required
      nil
    end
  end

  def set_ref_and_path
    @ref = params[:ref] || @repo.default_branch
  end

  def load_blob_params
    @blob_id   = params[:blob_id]
    @blob_ref  = params[:ref].presence
    @blob_path = params[:path].presence
  end
end
