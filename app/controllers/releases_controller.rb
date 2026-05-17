# frozen_string_literal: true

class ReleasesController < RepoResourceController
  before_action :require_write_access, only: [:new, :create, :edit, :update, :destroy]
  before_action :load_release, only: [:show, :edit, :update, :destroy]

  # GET /:owner/:repo_path/releases
  def index
    @page     = (params[:page] || 1).to_i
    per_page  = 20
    all       = @repo.releases.order(id: :desc)
    paginated = Kaminari.paginate_array(all.to_a).page(@page).per(per_page)
    @releases     = paginated
    @total_pages  = paginated.total_pages
    @can_admin    = can?(current_user, :push_code, @repo)
  end

  # GET /:owner/:repo_path/releases/new
  def new
    @release = Release.new
    @refs    = @repo.repository.branch_names + @repo.repository.tag_names
  end

  # POST /:owner/:repo_path/releases
  def create
    result = Releases::CreateService.new(@repo, current_user, {
      release: release_params,
      attach_id_array: attach_id_array_param
    }).execute

    if result[:status] == :success
      redirect_to repo_releases_path(params[:owner], params[:repo_path]),
                  notice: t('repos.releases.create_success', name: result[:release].title)
    else
      @release = Release.new(release_params)
      @refs    = @repo.repository.branch_names + @repo.repository.tag_names
      flash.now[:alert] = result[:message]
      render :new, status: :unprocessable_entity
    end
  end

  # GET /:owner/:repo_path/releases/:id
  def show
    @can_admin = can?(current_user, :push_code, @repo)
  end

  # GET /:owner/:repo_path/releases/:id/edit
  def edit
    @refs = @repo.repository.branch_names + @repo.repository.tag_names
  end

  # PATCH /:owner/:repo_path/releases/:id
  def update
    result = Releases::UpdateService.new(@repo, current_user, {
      id: @release.id,
      release: release_params,
      attach_id_array: attach_id_array_param
    }).execute

    if result[:status] == :success
      redirect_to repo_releases_path(params[:owner], params[:repo_path]),
                  notice: t('repos.releases.update_success', name: result[:release].title)
    else
      @refs = @repo.repository.branch_names + @repo.repository.tag_names
      flash.now[:alert] = result[:message]
      render :edit, status: :unprocessable_entity
    end
  end

  # DELETE /:owner/:repo_path/releases/:id
  def destroy
    @release.destroy!
    redirect_to repo_releases_path(params[:owner], params[:repo_path]),
                notice: t('repos.releases.delete_success', name: @release.title)
  end

  private

  def load_release
    @release = @repo.releases.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_404
  end

  def release_params
    params.require(:release).permit(:tag_version, :title, :description, :ref, :release_type)
  end

  def attach_id_array_param
    Array(params[:attach_id_array]).map(&:to_i).reject(&:zero?)
  end

  def require_write_access
    render_403 unless can?(current_user, :push_code, @repo)
  end
end
