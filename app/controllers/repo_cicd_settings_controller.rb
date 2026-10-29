# frozen_string_literal: true

# Repository settings → CI/CD: the Jenkins jobs this repository runs. Each
# binding picks one of the team's integrations (Team Settings → CI/CD keeps
# the endpoints and credentials, which this page never shows) and names the
# job, its stable check key, branch filters and non-secret parameters. Repo
# admins manage them; only team-owned repositories have CI/CD.
class RepoCicdSettingsController < RepoResourceController
  before_action :authenticate_user!
  before_action :authorize_admin_repo!
  before_action :require_team_cicd!
  before_action :load_binding, only: :update

  def index
    load_page
  end

  def create
    @binding = Cicd::IntegrationRepo.new(repo: @repo)
    attrs = binding_attributes
    @binding.integration = integrations.find_by(id: attrs.delete(:integration_id))
    @binding.binding_key = attrs.delete(:binding_key)
    return render_page_with_error(t('cicd.errors.integration_required')) unless @binding.integration

    save_binding(attrs)
  end

  def update
    save_binding(binding_attributes.except(:integration_id, :binding_key))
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

  def load_page
    @integrations = integrations.order(:name, :id).to_a
    @bindings = Cicd::IntegrationRepo.where(repo_id: @repo.id, integration_id: @integrations.map(&:id))
                                     .includes(:integration).order(:binding_key, :id)
                                     .page(page_param).per(PAGE_SIZE_LG)
    @binding ||= Cicd::IntegrationRepo.new(repo: @repo, enabled: true)
  end

  def binding_attributes
    values = params.require(:binding).permit(:integration_id, :binding_key, :external_project_id, :enabled,
                                             :branch_filters, :job_params)
    @binding_inputs = values.slice(:branch_filters, :job_params).to_h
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
    values.slice(:integration_id, :binding_key, :enabled).to_h.symbolize_keys.merge(
      external_project_id: values[:external_project_id].presence, config:)
  end

  def save_binding(attributes)
    if @binding.errors.empty? && Cicd::Configuration.save_binding(@binding, attributes)
      redirect_to repo_settings_cicd_path(params[:namespace], params[:repo_path]), notice: t('cicd.saved')
    else
      @binding.assign_attributes(attributes)
      load_page
      render :index, status: :unprocessable_entity
    end
  end

  def render_page_with_error(message)
    @binding.errors.add(:base, message)
    load_page
    render :index, status: :unprocessable_entity
  end
end
