# frozen_string_literal: true

# Team Settings → CI/CD: the team's CI servers (base URL, signing secret,
# optional bearer token) that receive trigger webhooks. Which repository
# runs which job is set per repository, in its settings
# (Repos::CicdSettingsController); Teams::CicdRepositoriesController lists them.
class Teams::CicdController < ApplicationController
  include TeamScoped
  before_action :authorize_configuration!
  before_action :load_integration, only: %i[edit update send_test deliveries redeliver]
  before_action { @sidebar_tab = 'settings'; @sub = 'cicd' }

  def index
    @integrations = integrations.order(:name, :id).page(page_param).per(PAGE_SIZE_LG)
    @binding_counts = Cicd::IntegrationRepo.where(integration_id: @integrations.map(&:id))
                                         .group(:integration_id).distinct.count(:repo_id)
  end

  def new
    @integration = integrations.new(provider: provider_param(params[:provider]), enabled: true)
  end

  # The provider is chosen once, on creation (attr_readonly)
  def create
    @integration = integrations.new(provider: provider_param(params.dig(:integration, :provider)))
    @integration.assign_attributes(integration_attributes)
    if valid_configuration? && @integration.save
      redirect_to team_cicd_edit_path(params[:namespace], @integration), notice: t('cicd.saved')
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    load_deliveries
  end

  # POST: one ping to the base URL, logged like every delivery
  def send_test
    result = Cicd::Dispatch.ping(@integration)
    details = { status: result.status.to_s, duration: result.duration_ms }
    return show_delivery_log(t('cicd.test_sent', **details)) if result.success?

    show_delivery_log(t('cicd.test_failed', **details), type: 'alert')
  end

  # GET: the delivery log frame, reloaded on cicd_refresh broadcasts
  def deliveries
    load_deliveries
    render partial: 'deliveries'
  end

  # POST: a ping again, or the trigger of a run that is still open. A failed
  # manual redelivery is only logged; the run keeps its own retries.
  def redeliver
    event = @integration.integration_events.where(direction: 'out').find(params[:event_id])
    notice = if event.event_name == 'ping'
               Cicd::Dispatch.ping(@integration)
               t('cicd.redelivered')
             elsif (run = @integration.check_runs.pipelines.unfinished.find_by(id: event.run_id)) && run.callback_token
               Cicd::DispatchJob.perform_later(run.id, 1, true)
               t('cicd.redelivered')
             else
               t('cicd.redeliver_finished')
             end
    show_delivery_log(notice)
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
    load_deliveries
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

  def provider_param(value)
    Cicd::Integration::PROVIDERS.include?(value.to_s) ? value.to_s : 'jenkins'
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
    allowed_keys = %w[base_url signing_secret auth_token_secret]
    unless configuration.is_a?(Hash) && (configuration.keys - allowed_keys).empty? &&
           configuration.values.all? { |value| value.is_a?(String) }
      return invalid_integration_json(attributes)
    end

    attributes['base_url'] = configuration['base_url'].to_s.strip
    %w[signing_secret auth_token_secret].each do |key|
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
    @integration.errors.empty?
  end

  # Turbo replaces the log, opened, and flashes the message without leaving
  # the page; a plain form post goes back to the edit page.
  def show_delivery_log(message, type: 'notice')
    respond_to do |format|
      format.turbo_stream do
        load_deliveries
        render turbo_stream: [
          turbo_stream.replace('cicd-delivery-log', partial: 'delivery_log', locals: { open: true }),
          helpers.turbo_stream_action_tag(:flash, type:, message:)
        ]
      end
      format.html do
        redirect_to team_cicd_edit_path(params[:namespace], @integration, deliveries: 'open'), notice: message
      end
    end
  end

  # The latest few only: older attempts are of little use on the page
  def load_deliveries
    @deliveries = @integration.integration_events.includes(:repo).order(id: :desc).limit(PAGE_SIZE_SM)
  end
end
