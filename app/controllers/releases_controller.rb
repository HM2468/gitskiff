# frozen_string_literal: true

class ReleasesController < RepoResourceController
  before_action :require_write_access, only: [ :new, :create, :edit, :update, :destroy ]
  before_action :load_release, only: [ :show, :edit, :update, :destroy ]
  before_action :authorize_release_update!, only: [ :edit, :update, :destroy ]

  # GET /:namespace/:repo_path/releases
  def index
    @page     = (params[:page] || 1).to_i
    all       = @repo.releases.order(id: :desc)
    paginated = Kaminari.paginate_array(all.to_a).page(@page).per(PAGE_SIZE_SM)
    @releases     = paginated
    @total_pages  = paginated.total_pages
    @can_create   = can?(current_user, :push_code, @repo)
  end

  # GET /:namespace/:repo_path/releases/new
  def new
    @release = Release.new
  end

  # POST /:namespace/:repo_path/releases
  def create
    result = Releases::CreateService.new(@repo, current_user, {
      release: release_params,
      attach_id_array: attach_id_array_param
    }).call

    if result.success?
      redirect_to repo_releases_path(params[:namespace], params[:repo_path]),
                  notice: t('repos.releases.create_success', name: result.payload[:release].title)
    else
      @release = Release.new(release_params)
      flash.now[:alert] = result.message
      render :new, status: :unprocessable_entity
    end
  end

  # GET /:namespace/:repo_path/releases/:id
  def show
  end

  # GET /:namespace/:repo_path/releases/:id/edit
  def edit
  end

  # PATCH /:namespace/:repo_path/releases/:id
  def update
    result = Releases::UpdateService.new(@repo, current_user, {
      id: @release.id,
      release: release_params,
      attach_id_array: attach_id_array_param
    }).call

    if result.success?
      redirect_to repo_releases_path(params[:namespace], params[:repo_path]),
                  notice: t('repos.releases.update_success', name: result.payload[:release].title)
    else
      flash.now[:alert] = result.message
      render :edit, status: :unprocessable_entity
    end
  end

  # DELETE /:namespace/:repo_path/releases/:id
  def destroy
    @release.destroy!
    redirect_to repo_releases_path(params[:namespace], params[:repo_path]),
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

  # Editing or deleting a release: Repo Maintainer and above, or its author
  # with Repo Developer (RepoPolicy#release_update!). Creating one needs
  # push_code! only (require_write_access)
  def authorize_release_update!
    render_403 unless release_policy.release_update!(@release)
  end

  # The edit / delete controls of one release on the index and show pages
  def can_update_release?(release)
    release_policy.release_update!(release)
  end
  helper_method :can_update_release?

  def release_policy
    @release_policy ||= RepoPolicy.new(current_user, @repo)
  end
end
