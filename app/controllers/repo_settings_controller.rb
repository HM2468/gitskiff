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
    if @repo.update(basic_params)
      flash[:notice] = t('repos.settings.basic.save_success')
      redirect_to repo_settings_basic_path(params[:owner], params[:repo_path])
    else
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

  # PATCH /:owner/:repo_path/settings/archive
  def update_archive
    archived = ActiveModel::Type::Boolean.new.cast(params.require(:repo)[:archived])
    if @repo.update(archived:)
      flash[:notice] = t("repos.settings.danger.#{archived ? 'archive' : 'unarchive'}_success")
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
      :merge_enabled, :squash_enabled, :rebase_enabled,
      :template_enabled, :readonly_enabled, :web_edit_enabled, :pr_close_issue_enabled,
      :forbid_force_push
    )
  end
end
