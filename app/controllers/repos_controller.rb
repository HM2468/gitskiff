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

    if request.headers['X-Repos-List-Partial'] == '1'
      render partial: 'repos/repos_list_items', locals: { repos: @repos }
    else
      render template: 'repos/repos_list', layout: false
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

  private

  def repo_params
    params.require(:repo).permit(:name, :path, :description, :visibility, :namespace_id,
                                 :namespace_path, :initialize_with_readme, :default_branch)
  end
end
