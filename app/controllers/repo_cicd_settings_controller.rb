# frozen_string_literal: true

# Repository settings → CI/CD jobs: what this repository triggers, listed on
# the index and created / edited on their own pages. Each job picks one of
# the team's enabled integrations (Team Settings → CI/CD keeps the endpoints
# and secrets, which this page never shows) and sets its name (the prefix of
# its check names, fixed on creation), trigger path, declared checks, trigger
# events, branch filters, non-secret parameters and timeout. Repo admins
# manage them; only team-owned repositories have CI/CD.
class RepoCicdSettingsController < RepoResourceController
  before_action :authenticate_user!
  before_action :authorize_admin_repo!
  before_action :require_team_cicd!
  before_action :load_binding, only: %i[edit update]
  before_action :load_integrations, except: :index

  def index
    @bindings = Cicd::IntegrationRepo.where(repo_id: @repo.id, integration_id: integrations.select(:id))
                                     .includes(:integration).order(:binding_key, :id)
                                     .page(page_param).per(PAGE_SIZE_LG)
    @has_integrations = integrations.exists?
  end

  def new
    @binding = Cicd::IntegrationRepo.new(repo: @repo, enabled: true)
  end

  def edit; end

  def create
    @binding = Cicd::IntegrationRepo.new(repo: @repo)
    attrs = binding_attributes
    @binding.integration = integrations.enabled.find_by(id: attrs.delete(:integration_id))
    @binding.binding_key = attrs.delete(:binding_key)
    unless @binding.integration
      @binding.errors.add(:base, t('cicd.errors.integration_required'))
      return render :new, status: :unprocessable_entity
    end

    save_binding(attrs, :new)
  end

  # The integration and job name are the job's identity (check runs record
  # both), so choosing another integration replaces the job: this one is
  # disabled with its history, and the same name moves to the new one.
  def update
    attrs = binding_attributes
    attrs.delete(:binding_key)
    integration_id = attrs.delete(:integration_id).to_i
    @selected_integration_id = integration_id if integration_id.positive?
    if integration_id.zero? || integration_id == @binding.integration_id || @binding.errors.any?
      return save_binding(attrs, :edit)
    end

    integration = integrations.enabled.find_by(id: integration_id)
    return render_with_error(t('cicd.errors.integration_required')) unless integration

    replace_binding(integration, attrs)
  end

  private

  def require_team_cicd!
    render_404 unless Cicd::RepositoryAccess.available? && Cicd::RepositoryAccess.team_owned?(@repo)
  end

  # The repository's team, never another scope a client might submit
  def integrations
    Cicd::Integration.where(scope_type: 'team', scope_id: @repo.team_id)
  end

  def load_binding
    @binding = Cicd::IntegrationRepo.where(repo_id: @repo.id, integration_id: integrations.select(:id)).find(params[:id])
  end

  # Enabled integrations only; a saved binding keeps showing its current one
  def load_integrations
    @integrations = integrations.enabled.or(integrations.where(id: @binding&.integration_id))
                                .order(:name, :id).to_a
  end

  def binding_attributes
    values = params.require(:binding).permit(:integration_id, :binding_key, :trigger_path, :enabled, :checks,
                                             :timeout_minutes, :branch_filters, :job_params, events: [])
    @binding_inputs = values.slice(:checks, :timeout_minutes, :branch_filters, :job_params).to_h
    binding_key = values[:binding_key].to_s.strip
    if @binding.new_record? && !Gitskiff::Regex::CICD_NAME.match?(binding_key)
      @binding.errors.add(:base, t('cicd.errors.job_name'))
    end
    trigger_path = values[:trigger_path].to_s.strip.presence
    if trigger_path && !Gitskiff::Regex::LOCAL_PATH.match?(trigger_path)
      @binding.errors.add(:base, t('cicd.errors.trigger_path'))
    end
    config = (@binding.config || {}).merge(
      'checks' => parse_checks(values[:checks]),
      'events' => Array(values[:events]) & Cicd::Schema::TRIGGER_EVENTS,
      'timeout_minutes' => parse_timeout(values[:timeout_minutes]),
      'branch_filters' => values[:branch_filters].to_s.lines.map(&:strip).reject(&:blank?),
      'job_params' => parse_job_params(values[:job_params])
    ).compact
    values.slice(:integration_id, :enabled).to_h.symbolize_keys.merge(
      binding_key: binding_key.presence, trigger_path:, config:)
  end

  # One check per line: "key" or "key=Display name"
  def parse_checks(text)
    checks = text.to_s.lines.map(&:strip).reject(&:empty?).map do |line|
      key, name = line.split('=', 2).map(&:strip)
      { 'key' => key, 'name' => name.presence }.compact
    end
    keys = checks.map { |check| check['key'] }
    if checks.size > Cicd::Schema::MAX_CHECKS || keys.uniq.size != keys.size ||
       keys.any? { |key| !Gitskiff::Regex::CICD_NAME.match?(key) }
      @binding.errors.add(:base, t('cicd.errors.checks'))
    end
    checks
  end

  def parse_timeout(text)
    minutes = Integer(text.to_s.strip, 10)
    return minutes if minutes.between?(1, 1440)

    @binding.errors.add(:base, t('cicd.errors.timeout'))
    nil
  rescue ArgumentError
    @binding.errors.add(:base, t('cicd.errors.timeout'))
    nil
  end

  def parse_job_params(text)
    job_params = {}
    text.to_s.lines.reject { |line| line.strip.empty? }.each do |line|
      key, value = line.strip.split('=', 2)
      if key.blank? || value.nil? || job_params.key?(key) || Gitskiff::Regex::SENSITIVE_KEY.match?(key)
        # Never echo a rejected secret back into the form
        @binding_inputs.delete('job_params') if Gitskiff::Regex::SENSITIVE_KEY.match?(key.to_s)
        @binding.errors.add(:base, t('cicd.errors.parameters'))
        next
      end

      job_params[key] = value
    end
    job_params
  end

  def replace_binding(integration, attributes)
    replacement = Cicd::IntegrationRepo.find_or_initialize_by(repo: @repo, integration:, binding_key: @binding.binding_key)
    ActiveRecord::Base.transaction do
      unless Cicd::Configuration.save_binding(@binding, enabled: false) && Cicd::Configuration.save_binding(replacement, attributes)
        replacement.errors.full_messages.each { |message| @binding.errors.add(:base, message) }
        raise ActiveRecord::Rollback
      end
    end
    return redirect_to(repo_settings_cicd_path(params[:namespace], params[:repo_path]), notice: t('cicd.saved')) if @binding.errors.empty?

    @binding.assign_attributes(attributes)
    render :edit, status: :unprocessable_entity
  end

  def render_with_error(message)
    @binding.errors.add(:base, message)
    render :edit, status: :unprocessable_entity
  end

  def save_binding(attributes, failure_template)
    if @binding.errors.empty? && Cicd::Configuration.save_binding(@binding, attributes)
      redirect_to repo_settings_cicd_path(params[:namespace], params[:repo_path]), notice: t('cicd.saved')
    else
      @binding.assign_attributes(attributes)
      render failure_template, status: :unprocessable_entity
    end
  end
end
