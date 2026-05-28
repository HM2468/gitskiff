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

    @repos = Repos::ListService.new(current_user, nil, params).execute

    repo_ids = @repos.map(&:id)

    # latest event per repo (single query)
    latest_event_ids = Event.where(repo_id: repo_ids)
                            .select('DISTINCT ON (repo_id) id, repo_id')
                            .order('repo_id, created_at DESC')
    latest_events    = Event.where(id: latest_event_ids.map(&:id))
                            .includes(:author)
                            .index_by(&:repo_id)
    @latest_event_by_repo = latest_events

    # push counts per repo per day for the last 30 days (sparkline data)
    since = 30.days.ago.beginning_of_day
    rows  = Event.code_push
                 .where(repo_id: repo_ids)
                 .where('created_at >= ?', since)
                 .group(:repo_id, "DATE(created_at AT TIME ZONE 'UTC')")
                 .count

    # build a hash: { repo_id => [count_day0, count_day1, ..., count_day29] }
    days_range = (0..29).map { |i| (Date.today - (29 - i)) }
    @push_sparklines = repo_ids.index_with do |rid|
      days_range.map { |d| rows[[ rid, d ]].to_i }
    end

    @starred_repo_ids = Star.where(creator_id: current_user.id, repo_id: repo_ids).pluck(:repo_id).to_set

    if request.headers['X-Repos-List-Partial'] == '1'
      render partial: 'repos/repos_list_items', locals: {
        repos: @repos,
        latest_event_by_repo: @latest_event_by_repo,
        push_sparklines: @push_sparklines,
        starred_repo_ids: @starred_repo_ids
      }
    elsif request.format.json?
      sidebar_repos = current_user.repos
                                  .joins(:namespace).readonly(false)
                                  .reorder('repos.updated_at desc')
                                  .includes(namespace: [ :team ])
                                  .page(page_param).per(per_page_param)
      render json: {
        items: RepoSerializer.new(sidebar_repos).as_json.map(&:deep_stringify_keys),
        total: sidebar_repos.total_count
      }
    else
      render partial: 'repos/repos_list', layout: false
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
