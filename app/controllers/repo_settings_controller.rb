# frozen_string_literal: true

class RepoSettingsController < RepoResourceController
  before_action :authenticate_user!
  before_action :authorize_admin_repo!

  # GET /:owner/:repo_path/settings
  def show
    redirect_to repo_settings_basic_path(params[:owner], params[:repo_path])
  end

  # GET /:owner/:repo_path/settings/basic
  def basic; end

  # PATCH /:owner/:repo_path/settings/basic
  def update_basic
    result = Repos::Settings::UpdateBasicService.new(@repo, current_user, basic_params.to_h.symbolize_keys).call
    if result.success?
      flash[:notice] = t('repos.settings.basic.save_success')
      redirect_to repo_settings_basic_path(params[:owner], params[:repo_path])
    else
      flash.now[:alert] = result.message
      render :basic, status: :unprocessable_entity
    end
  end

  # GET /:owner/:repo_path/settings/features
  def features; end

  # PATCH /:owner/:repo_path/settings/features
  def update_features
    result = Repos::Settings::UpdateFeatureTogglesService.new(@repo, current_user, features_params.to_h.symbolize_keys).call
    if result.success?
      render json: { ok: true }
    else
      render json: { ok: false, error: result.message }, status: :unprocessable_entity
    end
  end

  # GET /:owner/:repo_path/settings/danger
  def danger_zone; end

  # PATCH /:owner/:repo_path/settings/visibility
  def update_visibility
    result = Repos::Settings::UpdateVisibilityService.new(@repo, current_user, visibility_params.to_h.symbolize_keys).call
    if result.success?
      flash[:notice] = t('repos.settings.danger.visibility_success')
    else
      flash[:alert] = result.message
    end
    redirect_to repo_settings_danger_path(params[:owner], params[:repo_path])
  end

  # PATCH /:owner/:repo_path/settings/archive
  def update_archive
    result = Repos::Settings::UpdateArchiveService.new(@repo, current_user, archive_params.to_h.symbolize_keys).call
    archived = ActiveModel::Type::Boolean.new.cast(params.require(:repo)[:archived])
    if result.success?
      flash[:notice] = t("repos.settings.danger.#{archived ? 'archive' : 'unarchive'}_success")
    else
      flash[:alert] = result.message
    end
    redirect_to repo_settings_danger_path(params[:owner], params[:repo_path])
  end

  # DELETE /:owner/:repo_path/settings/danger (destroy repo)
  def destroy_repo
    unless params[:confirm_name] == @repo.path_with_namespace
      flash[:alert] = t('repos.settings.danger.name_mismatch')
      return redirect_to repo_settings_danger_path(params[:owner], params[:repo_path])
    end

    result = Repos::DestroyService.new(@repo, current_user, request:).call
    if result.success?
      flash[:notice] = t('repos.settings.danger.delete_success')
      redirect_to dashboard_path(scope: :repos)
    else
      flash[:alert] = result.message
      redirect_to repo_settings_danger_path(params[:owner], params[:repo_path])
    end
  end

  private

  def basic_params
    params.require(:repo).permit(:name, :description, :default_branch)
  end

  def features_params
    params.require(:repo).permit(
      :fork_enabled, :issue_enabled, :pr_enabled, :wiki_enabled,
      :squash_enabled, :rebase_enabled,
      :readonly_enabled, :web_edit_enabled, :pr_close_issue_enabled,
      :forbid_force_push
    )
  end

  def visibility_params
    params.require(:repo).permit(:visibility)
  end

  def archive_params
    params.require(:repo).permit(:archived)
  end
end
