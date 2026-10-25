# frozen_string_literal: true

class TeamCicdController < ApplicationController
  before_action :authenticate_user!
  include TeamScoped
  before_action :authorize_configuration!
  before_action :load_integration, only: %i[edit update create_binding update_binding]
  before_action { @sidebar_tab = 'settings'; @sub = 'cicd' }

  def index
    @integrations = integrations.order(:name, :id).page(page_param).per(PAGE_SIZE_LG)
    @binding_counts = Cicd::IntegrationRepo.where(integration_id: @integrations.map(&:id))
                                         .group(:integration_id).distinct.count(:repo_id)
  end

  def new
    @integration = integrations.new(provider: 'jenkins', enabled: true)
    @initial_bindings = []
    @initial_repositories = {}
  end

  def repositories
    repos = candidate_repositories.order(:name, :id)
    if params[:q].present?
      repos = repos.where('repos.name ILIKE ?', "%#{Repo.sanitize_sql_like(params[:q].to_s.first(255))}%")
    end
    repos = repos.page(page_param).per(PAGE_SIZE_LG)
    render json: { items: repos.map { |repo| { id: repo.id, name: repo.name } }, next_page: repos.next_page }
  end

  def create
    @integration = integrations.new(provider: 'jenkins')
    @integration.assign_attributes(integration_attributes)
    load_initial_bindings
    if valid_configuration? && save_with_initial_bindings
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

  def create_binding
    @binding = @integration.integration_repos.new
    attrs = binding_attributes
    @binding.repo = candidate_repositories.find(attrs.delete(:repo_id))
    @binding.binding_key = attrs.delete(:binding_key)
    save_binding(attrs)
  end

  def update_binding
    @binding = @integration.integration_repos.find(params[:binding_id])
    raise ActiveRecord::RecordNotFound unless candidate_repositories.exists?(@binding.repo_id)

    save_binding(binding_attributes.except(:repo_id, :binding_key))
  end

  private

  def load_initial_bindings
    values = params.require(:integration).permit(initial_bindings: %i[repo_id configuration_json])
    submitted = values[:initial_bindings] || []
    unless submitted.is_a?(Array) && submitted.size <= PAGE_SIZE_MAX
      @integration.errors.add(:base, t('cicd.errors.initial_bindings'))
      submitted = []
    end
    @initial_bindings = submitted.map { |row| parse_initial_binding(row) }
    @initial_repositories = candidate_repositories.where(id: @initial_bindings.map { |row| row['repo_id'] }).index_by(&:id)
  end

  def parse_initial_binding(values)
    row = { 'repo_id' => values[:repo_id].to_s.strip }
    text = values[:configuration_json].to_s
    if text.bytesize <= 16.kilobytes
      configuration = JSON.parse(text, max_nesting: 4)
      keys = %w[binding_key external_project_id]
      if configuration.is_a?(Hash) && (configuration.keys - keys).empty? &&
         configuration.values.all? { |value| value.is_a?(String) }
        return row.merge(configuration.transform_values(&:strip))
      end
    end
    invalid_initial_binding_json(row)
  rescue JSON::ParserError
    invalid_initial_binding_json(row)
  end

  def invalid_initial_binding_json(row)
    # Do not echo raw JSON or parser messages, which may contain unsupported sensitive data.
    @integration.errors.add(:base, t('cicd.errors.binding_configuration_json'))
    row
  end

  def save_with_initial_bindings
    Cicd::Integration.transaction do
      # Lock selected repositories so ownership cannot change between validation and binding creation.
      repos = candidate_repositories.where(id: @initial_bindings.map { |row| row['repo_id'] }).order(:id).lock.index_by(&:id)
      @integration.save!
      @initial_bindings.each do |row|
        repo = row['repo_id'].match?(/\A[1-9]\d*\z/) && repos[row['repo_id'].to_i]
        unless repo && row['external_project_id'].present?
          @integration.errors.add(:base, t('cicd.errors.initial_bindings'))
          raise ActiveRecord::RecordInvalid, @integration
        end
        @integration.integration_repos.create!(repo:, binding_key: row['binding_key'],
          external_project_id: row['external_project_id'], enabled: true)
      end
    end
    true
  rescue ActiveRecord::RecordInvalid => error
    @integration.errors.add(:base, t('cicd.errors.initial_bindings')) unless error.record == @integration
    false
  end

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

  def candidate_repositories
    Repo.joins(:namespace).where(team_id: @team.id, type: [ nil, '', 'Repo' ], namespaces: { kind: 'team', entity_id: @team.id })
  end

  def load_bindings
    @bindings = @integration.integration_repos.includes(repo: :namespace).order(:repo_id, :id)
                            .page(page_param).per(PAGE_SIZE_LG)
    @binding ||= @integration.integration_repos.new(enabled: true)
    @candidate_repositories = candidate_repositories.order(:name, :id)
    if params[:q].present?
      @candidate_repositories = @candidate_repositories.where('repos.name ILIKE ?', "%#{Repo.sanitize_sql_like(params[:q].to_s.first(255))}%")
    end
    @candidate_repositories = @candidate_repositories.page(page_param(:repo_page)).per(PAGE_SIZE_LG)
  end

  def binding_attributes
    values = params.require(:binding).permit(:repo_id, :binding_key, :external_project_id, :enabled, :branch_filters, :job_params)
    @binding_inputs = values.slice(:branch_filters, :job_params).to_h
    config = (@binding.config || {}).merge('branch_filters' => values[:branch_filters].to_s.lines.map(&:strip).reject(&:blank?),
                                          'job_params' => {})
    values[:job_params].to_s.lines.reject { |line| line.strip.empty? }.each do |line|
      key, value = line.strip.split('=', 2)
      if key.blank? || value.nil? || config['job_params'].key?(key) || JsonbFields::SENSITIVE_KEY.match?(key)
        @binding_inputs.delete('job_params') if JsonbFields::SENSITIVE_KEY.match?(key.to_s)
        @binding.errors.add(:base, t('cicd.errors.parameters'))
        next
      end

      config['job_params'][key] = value
    end
    values.slice(:repo_id, :binding_key, :enabled).to_h.symbolize_keys.merge(
      external_project_id: values[:external_project_id].presence, config:)
  end

  def save_binding(attributes)
    if @binding.errors.empty? && Cicd::Configuration.save_binding(@binding, attributes)
      redirect_to team_cicd_edit_path(params[:namespace], @integration), notice: t('cicd.saved')
    else
      @binding.assign_attributes(attributes)
      load_bindings
      render :edit, status: :unprocessable_entity
    end
  end
end
