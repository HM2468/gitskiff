# frozen_string_literal: true

# Repository settings → CI/CD jobs: the Jenkins jobs this repository runs,
# listed on the index and created / edited on their own pages. Each
# binding picks one of the team's enabled integrations (Team Settings → CI/CD
# keeps the endpoints and credentials, which this page never shows) and names
# the Jenkins job, its branch filters and non-secret parameters. The stable
# check key is taken from the job path on creation. Repo admins manage them;
# only team-owned repositories have CI/CD.
class RepoCicdSettingsController < RepoResourceController
  before_action :authenticate_user!
  before_action :authorize_admin_repo!
  before_action :require_team_cicd!
  before_action :load_binding, only: %i[edit update]
  before_action :load_integrations, except: :index

  def index
    @bindings = Cicd::IntegrationRepo.where(repo_id: @repo.id, integration_id: integrations.select(:id))
                                     .includes(:integration).order(:external_project_id, :id)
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
    @binding.binding_key = attrs[:external_project_id].to_s.first(128).presence
    unless @binding.integration
      @binding.errors.add(:base, t('cicd.errors.integration_required'))
      return render :new, status: :unprocessable_entity
    end

    save_binding(attrs, :new)
  end

  # The integration and check key are the binding's identity (check runs record
  # both), so choosing another integration replaces the binding: this one is
  # disabled with its history, and the same check key moves to the new one.
  def update
    attrs = binding_attributes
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
    values = params.require(:binding).permit(:integration_id, :external_project_id, :enabled,
                                             :branch_filters, :job_params)
    @binding_inputs = values.slice(:branch_filters, :job_params).to_h
    @binding.errors.add(:base, t('cicd.errors.job_path')) if values[:external_project_id].blank?
    config = (@binding.config || {}).merge('branch_filters' => values[:branch_filters].to_s.lines.map(&:strip).reject(&:blank?),
                                          'job_params' => {})
    values[:job_params].to_s.lines.reject { |line| line.strip.empty? }.each do |line|
      key, value = line.strip.split('=', 2)
      if key.blank? || value.nil? || config['job_params'].key?(key) || JsonbFields::SENSITIVE_KEY.match?(key)
        # Never echo a rejected secret back into the form
        @binding_inputs.delete('job_params') if JsonbFields::SENSITIVE_KEY.match?(key.to_s)
        @binding.errors.add(:base, t('cicd.errors.parameters'))
        next
      end

      config['job_params'][key] = value
    end
    values.slice(:integration_id, :enabled).to_h.symbolize_keys.merge(
      external_project_id: values[:external_project_id].presence, config:)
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
