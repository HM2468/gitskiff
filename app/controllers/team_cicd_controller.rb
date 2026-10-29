# frozen_string_literal: true

# Team Settings → CI/CD: the team's Jenkins integrations (endpoint, account,
# secrets). Which repository runs which job is set per repository, in its
# settings (RepoCicdSettingsController); the edit page only lists them.
class TeamCicdController < ApplicationController
  before_action :authenticate_user!
  include TeamScoped
  before_action :authorize_configuration!
  before_action :load_integration, only: %i[edit update]
  before_action { @sidebar_tab = 'settings'; @sub = 'cicd' }

  def index
    @integrations = integrations.order(:name, :id).page(page_param).per(PAGE_SIZE_LG)
    @binding_counts = Cicd::IntegrationRepo.where(integration_id: @integrations.map(&:id))
                                         .group(:integration_id).distinct.count(:repo_id)
  end

  def new
    @integration = integrations.new(provider: 'jenkins', enabled: true)
  end

  def create
    @integration = integrations.new(provider: 'jenkins')
    @integration.assign_attributes(integration_attributes)
    if valid_configuration? && @integration.save
      redirect_to team_cicd_edit_path(params[:namespace], @integration), notice: t('cicd.saved')
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    load_bindings
  end

  def update
    attributes = integration_attributes
    @integration.assign_attributes(attributes)
    if valid_configuration?
      # with_lock must start with a clean persisted record; keep submitted values on failure.
      @integration.reload
      if Cicd::Configuration.save_integration(@integration, attributes)
        redirect_to team_cicd_edit_path(params[:namespace], @integration), notice: t('cicd.saved')
        return
      end
    end
    load_bindings
    render :edit, status: :unprocessable_entity
  end

  private

  def authorize_configuration!
    return render_403 unless @team.setting_scope_allowed?(current_user, :cicd)
    render_404 unless Cicd::RepositoryAccess.available?
  end

  def integrations
    Cicd::Integration.where(scope_type: 'team', scope_id: @team.id)
  end

  def load_integration
    @integration = integrations.find(params[:id])
  end

  def integration_attributes
    values = params.require(:integration).permit(:name, :enabled, :configuration_json)
    attributes = values.slice(:name, :enabled).to_h
    text = values[:configuration_json].to_s
    return invalid_integration_json(attributes) if text.bytesize > 16.kilobytes

    configuration = JSON.parse(text, max_nesting: 4)
    allowed_keys = %w[base_url username api_token_secret webhook_secret]
    unless configuration.is_a?(Hash) && (configuration.keys - allowed_keys).empty? &&
           configuration.values.all? { |value| value.is_a?(String) }
      return invalid_integration_json(attributes)
    end

    attributes['base_url'] = configuration['base_url'].to_s.strip
    attributes['settings'] = (@integration.settings || {}).merge('username' => configuration['username'].to_s.strip)
    %w[api_token_secret webhook_secret].each do |key|
      attributes[key] = configuration[key] if configuration[key].present?
    end
    attributes
  rescue JSON::ParserError
    invalid_integration_json(attributes)
  end

  def invalid_integration_json(attributes)
    # Never echo parser details or raw JSON: either can contain submitted credentials.
    @integration.errors.add(:base, t('cicd.errors.configuration_json'))
    attributes
  end

  def valid_configuration?
    @integration.errors.add(:base, t('cicd.errors.endpoint')) unless Cicd::HttpUrl.safe(@integration.base_url)
    if @integration.api_token_secret.present? && @integration.settings['username'].blank?
      @integration.errors.add(:base, t('cicd.errors.username'))
    end
    @integration.errors.empty?
  end

  # Read-only: bindings are managed in each repository's settings
  def load_bindings
    @bindings = @integration.integration_repos.includes(repo: :namespace).order(:repo_id, :id)
                            .page(page_param).per(PAGE_SIZE_LG)
  end
end
