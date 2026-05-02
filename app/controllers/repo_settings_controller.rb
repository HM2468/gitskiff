# frozen_string_literal: true

class RepoSettingsController < RepoResourceController
  before_action :authenticate_user!
  before_action :authorize_admin_repo!

  # GET /:owner/:repo_path/settings
  def show
    redirect_to repo_settings_basic_path(params[:owner], params[:repo_path])
  end

  # GET /:owner/:repo_path/settings/basic
  def basic
    @repo_tags = load_language_tags
  end

  # PATCH /:owner/:repo_path/settings/basic
  def update_basic
    if @repo.update(basic_params)
      flash[:notice] = t('repos.settings.basic.save_success')
      redirect_to repo_settings_basic_path(params[:owner], params[:repo_path])
    else
      @repo_tags = load_language_tags
      flash.now[:alert] = @repo.errors.full_messages.first
      render :basic, status: :unprocessable_entity
    end
  end

  # GET /:owner/:repo_path/settings/features
  def features; end

  # PATCH /:owner/:repo_path/settings/features
  def update_features
    if @repo.update(features_params)
      render json: { ok: true }
    else
      render json: { ok: false, error: @repo.errors.full_messages.first }, status: :unprocessable_entity
    end
  end

  # GET /:owner/:repo_path/settings/danger
  def danger_zone; end

  # PATCH /:owner/:repo_path/settings/visibility
  def update_visibility
    if @repo.update(visibility: params.require(:repo)[:visibility])
      flash[:notice] = t('repos.settings.danger.visibility_success')
    else
      flash[:alert] = @repo.errors.full_messages.first
    end
    redirect_to repo_settings_danger_path(params[:owner], params[:repo_path])
  end


  # DELETE /:owner/:repo_path/settings/danger (destroy repo)
  def destroy_repo
    unless params[:confirm_name] == @repo.path_with_namespace
      flash[:alert] = t('repos.settings.danger.name_mismatch')
      return redirect_to repo_settings_danger_path(params[:owner], params[:repo_path])
    end

    result = Repos::DestroyService.new(@repo, current_user, request: request).execute
    if result.success?
      flash[:notice] = t('repos.settings.danger.delete_success')
      redirect_to dashboard_path(scope: :repos)
    else
      flash[:alert] = result.message
      redirect_to repo_settings_danger_path(params[:owner], params[:repo_path])
    end
  end

  private

  def load_language_tags
    Array(RepoTag.languages).sort_by(&:name)
  end

  def basic_params
    params.require(:repo).permit(:name, :description, :lang_id, :default_branch)
  end

  def features_params
    params.require(:repo).permit(:fork_enabled, :tickets_enabled, :pull_requests_enabled, :wiki_enabled)
  end
end
