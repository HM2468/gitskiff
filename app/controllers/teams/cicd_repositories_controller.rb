# frozen_string_literal: true

# Team Settings → CI/CD → an integration's repositories and jobs. Read-only:
# the jobs are managed in each repository's settings
# (Repos::CicdSettingsController).
class Teams::CicdRepositoriesController < ApplicationController
  include TeamScoped
  before_action :authorize_configuration!
  before_action { @sidebar_tab = 'settings'; @sub = 'cicd' }

  def index
    @integration = Cicd::Integration.where(scope_type: 'team', scope_id: @team.id).find(params[:id])
    @bindings = @integration.integration_repos.includes(repo: :namespace).order(:repo_id, :id)
                            .page(page_param).per(PAGE_SIZE_LG)
  end

  private

  def authorize_configuration!
    return render_403 unless @team.setting_scope_allowed?(current_user, :cicd)
    render_404 unless Cicd::RepositoryAccess.available?
  end
end
