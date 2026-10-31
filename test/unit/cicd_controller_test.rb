# frozen_string_literal: true

return if defined?(Rails.application) && Rails.application

# Exercise the production controllers against real fixture models and Rails
# requests, with only the application authentication/layout shell replaced.
require_relative 'cicd_ui_rendering_test'
require 'action_controller/test_case'
require_relative '../../app/controllers/concerns/team_scoped'

class ApplicationController < ActionController::Base
  layout false
  include PageSizes
  include CicdUiRenderingTest::ROUTES.url_helpers
  helper UiComponentsHelper, CicdHelper, CicdUiRenderingTest::ROUTES.url_helpers
  helper do
    def default_url_options = {}
  end
  prepend_view_path File.expand_path('../../app/views', __dir__)
  helper_method :current_user

  def current_user = request.env['cicd.test_user']
  def authenticate_user!
    head(:unauthorized) unless current_user
  end
  def render_403 = head(:forbidden)
  def render_404 = head(:not_found)
  def page_param(key = :page) = [ params[key].to_i, DEFAULT_PAGE ].max
end

class RepoResourceController < ApplicationController
  before_action do
    @repo = Repo.find_by(id: params[:repo_path])
    head(:not_found) unless @repo && current_user
  end

  # Stands in for can?(current_user, :setting, @repo): the repo admin check
  def authorize_admin_repo!
    head(:forbidden) unless current_user&.configuration_allowed?
  end
end

require_relative '../../app/controllers/team_cicd_controller'
require_relative '../../app/controllers/repo_cicd_controller'
require_relative '../../app/controllers/repo_cicd_settings_controller'

class TeamCicdControllerTest < ActionController::TestCase
  include CicdUiFixtures
  tests TeamCicdController

  setup do
    setup_cicd_fixtures
    @routes = CicdUiRenderingTest::ROUTES
    @controller.instance_variable_set(:@_routes, @routes)
    @request.env['cicd.test_user'] = User.create!(name: 'Manager', configuration_allowed: true)
  end
  teardown { teardown_cicd_fixtures }

  test 'a member without configuration permission cannot list integrations' do
    @request.env['cicd.test_user'].update!(configuration_allowed: false)
    get :index, params: { namespace: 'team' }
    assert_response :forbidden
  end

  test 'the settings page works with no integrations' do
    @binding.delete
    @integration.delete
    get :index, params: { namespace: 'team' }
    assert_response :success
    assert_includes response.body, 'No CI/CD integrations'
  end

  test 'create ignores client ownership and provider overrides' do
    post :create, params: { namespace: 'team', integration: { name: 'New', enabled: '1',
      configuration_json: { base_url: 'http://jenkins:8080' }.to_json, scope_type: 'global', scope_id: 999, provider: 'other' } }
    assert_response :redirect
    created = Cicd::Integration.order(:id).last
    assert_equal 'team', created.scope_type
    assert_equal @team.id, created.scope_id
    assert_equal 'jenkins', created.provider
    assert_equal 'http://jenkins:8080', created.base_url
  end

  test 'create keeps a supported provider' do
    post :create, params: { namespace: 'team', integration: { name: 'Hook', enabled: '1', provider: 'webhook',
      configuration_json: { base_url: 'https://ci.example', signing_secret: 'fixture-secret' }.to_json } }
    assert_response :redirect
    created = Cicd::Integration.order(:id).last
    assert_equal 'webhook', created.provider
    assert_equal 'fixture-secret', created.secret_value(:config, :signing_secret)
  end

  test 'the new page preselects the provider from the add menu' do
    get :new, params: { namespace: 'team', provider: 'webhook' }
    assert_response :success
    assert_includes response.body, 'Generic webhook'
    assert_includes response.body, 'integration[provider]'
  end

  test 'another teams integration is not found' do
    other = Team.create!(name: 'Other', path: 'other', complete_path: 'other')
    assert_raises(ActiveRecord::RecordNotFound) do
      get :edit, params: { namespace: other.path, id: @integration.id }
    end
  end

  test 'invalid endpoint returns form errors without echoing credentials' do
    post :create, params: { namespace: 'team', integration: { name: 'Invalid',
      configuration_json: { base_url: 'javascript:bad', signing_secret: 'fixture-token' }.to_json } }
    assert_response :unprocessable_entity
    assert_includes response.body, 'Enter an HTTP(S) CI server URL'
    refute_includes response.body, 'fixture-token'
    assert_equal 1, Cicd::Integration.count
  end

  test 'saving settings preserves a secret when input is blank' do
    @integration.update!(signing_secret: 'fixture-token', base_url: 'http://jenkins:8080')
    ciphertext = @integration.reload.config.fetch('signing_secret')
    patch :update, params: { namespace: 'team', id: @integration.id,
      integration: { name: 'Renamed', enabled: '1',
        configuration_json: { base_url: 'http://jenkins:8080', signing_secret: '', auth_token_secret: 'fixture-bearer' }.to_json } }
    assert_response :redirect
    assert_equal ciphertext, @integration.reload.config.fetch('signing_secret')
    assert_equal 'fixture-bearer', @integration.secret_value(:config, :auth_token_secret)
  end

  test 'v7 connection keys are rejected without echoing them' do
    post :create, params: { namespace: 'team', integration: { name: 'New',
      configuration_json: { base_url: 'http://jenkins:8080', username: 'admin', api_token_secret: 'fixture-token' }.to_json } }
    assert_response :unprocessable_entity
    assert_includes response.body, 'using only base_url, signing_secret and auth_token_secret'
    refute_includes response.body, 'fixture-token'
    assert_equal 1, Cicd::Integration.count
  end
end

class RepoCicdSettingsControllerTest < ActionController::TestCase
  include CicdUiFixtures
  tests RepoCicdSettingsController

  setup do
    setup_cicd_fixtures
    @routes = CicdUiRenderingTest::ROUTES
    @controller.instance_variable_set(:@_routes, @routes)
    @request.env['cicd.test_user'] = User.create!(name: 'Repo admin', configuration_allowed: true)
  end
  teardown { teardown_cicd_fixtures }

  def repo_params(**extra) = { namespace: 'team', repo_path: @repo.id, **extra }

  def job_params(**extra)
    { integration_id: @integration.id, binding_key: 'deploy', trigger_path: '/job/deploy', checks: 'lint',
      events: [ '', 'pull_request' ], timeout_minutes: '60', enabled: '1' }.merge(extra)
  end

  test 'only repo admins see the page' do
    @request.env['cicd.test_user'].update!(configuration_allowed: false)
    get :index, params: repo_params
    assert_response :forbidden
  end

  test 'the page lists the repository jobs with their full check names' do
    get :index, params: repo_params
    assert_response :success
    assert_includes response.body, '>tests<'
    assert_includes response.body, 'tests/unit'
  end

  test 'personal repositories have no CI/CD settings' do
    personal = Repo.create!(name: 'Personal', team_id: 0, namespace: Namespace.create!(kind: 'user', entity_id: 1))
    get :index, params: { namespace: 'user', repo_path: personal.id }
    assert_response :not_found
  end

  test 'a job saves its name, trigger path, checks, events, timeout, branches and parameters' do
    post :create, params: repo_params(binding: job_params(checks: "lint=Lint\n\ntest", events: [ '', 'pull_request', 'push', 'tag' ],
      timeout_minutes: '30', branch_filters: "main\nrelease/*", job_params: "MODE=demo\nREGION=local"))
    assert_response :redirect
    saved = @integration.integration_repos.find_by!(binding_key: 'deploy')
    assert_equal @repo.id, saved.repo_id
    assert_equal '/job/deploy', saved.trigger_path
    assert_equal [ { 'key' => 'lint', 'name' => 'Lint' }, { 'key' => 'test' } ], saved.checks
    assert_equal %w[pull_request push], saved.events
    assert_equal 30, saved.timeout_minutes
    assert_equal [ 'main', 'release/*' ], saved.branch_filters
    assert_equal({ 'MODE' => 'demo', 'REGION' => 'local' }, saved.job_params)
  end

  test 'an empty trigger path uses the base URL' do
    post :create, params: repo_params(binding: job_params(trigger_path: ' '))
    assert_response :redirect
    assert_nil @integration.integration_repos.find_by!(binding_key: 'deploy').trigger_path
  end

  test 'invalid job names, trigger paths, checks, events and timeouts are rejected' do
    { binding_key: 'Deploy/X', trigger_path: 'job/deploy', checks: "lint\nlint", events: [ '' ],
      timeout_minutes: '0' }.each do |field, value|
      post :create, params: repo_params(binding: job_params(field => value))
      assert_response :unprocessable_entity, field
    end
    post :create, params: repo_params(binding: job_params(checks: ''))
    assert_response :unprocessable_entity
    assert_includes response.body, 'Declare 1 to 50 checks'
    assert_equal 1, @integration.integration_repos.count
  end

  test 'a job name used by another enabled job of the repository is rejected' do
    other = Cicd::Integration.create!(provider: 'jenkins', name: 'Other Jenkins', scope_type: 'team', scope_id: @team.id)
    post :create, params: repo_params(binding: job_params(integration_id: other.id, binding_key: 'tests'))
    assert_response :unprocessable_entity
    assert_includes response.body, 'already uses this name'
    assert_equal 0, other.integration_repos.count
  end

  test 'a binding cannot use another teams integration' do
    other_team = Team.create!(name: 'Other', path: 'other', complete_path: 'other')
    foreign = Cicd::Integration.create!(provider: 'jenkins', name: 'Foreign', scope_type: 'team', scope_id: other_team.id)
    post :create, params: repo_params(binding: job_params(integration_id: foreign.id))
    assert_response :unprocessable_entity
    assert_equal 0, foreign.integration_repos.count
  end

  test 'invalid binding parameters render an actionable error without saving' do
    post :create, params: repo_params(binding: job_params(job_params: 'INVALID'))
    assert_response :unprocessable_entity
    assert_includes response.body, 'Use unique non-secret'
    assert_equal 1, @integration.integration_repos.count
  end

  test 'a disabled integration cannot be chosen' do
    @integration.update!(enabled: false)
    post :create, params: repo_params(binding: job_params)
    assert_response :unprocessable_entity
    assert_equal 1, @integration.integration_repos.count
  end

  test 'choosing another integration replaces the job and keeps its name' do
    other = Cicd::Integration.create!(provider: 'jenkins', name: 'Other Jenkins', scope_type: 'team', scope_id: @team.id, enabled: true)
    patch :update, params: repo_params(id: @binding.id, binding: job_params(integration_id: other.id,
      binding_key: 'ignored', trigger_path: '/job/tests', branch_filters: 'main'))
    assert_response :redirect
    refute @binding.reload.enabled?, 'the old binding is disabled, not moved'
    assert_equal @integration.id, @binding.integration_id
    replacement = other.integration_repos.find_by!(repo_id: @repo.id)
    assert_equal @binding.binding_key, replacement.binding_key
    assert replacement.enabled?
    assert_equal [ 'main' ], replacement.branch_filters
  end

  test 'a job keeps its integration and name when the same integration is submitted' do
    patch :update, params: repo_params(id: @binding.id, binding: job_params(binding_key: 'renamed', trigger_path: '/job/renamed'))
    assert_response :redirect
    assert_equal '/job/renamed', @binding.reload.trigger_path
    assert_equal 'tests', @binding.binding_key
    assert_equal 1, Cicd::IntegrationRepo.where(repo_id: @repo.id).count
  end

  test 'another repositorys binding is not found' do
    other = Repo.create!(name: 'Other', namespace: @namespace, team_id: @team.id)
    assert_raises(ActiveRecord::RecordNotFound) do
      patch :update, params: { namespace: 'team', repo_path: other.id, id: @binding.id,
        binding: job_params }
    end
  end

  test 'secret job parameters are rejected and not echoed' do
    post :create, params: repo_params(binding: job_params(job_params: 'API_TOKEN=fixture-private-value'))
    assert_response :unprocessable_entity
    refute_includes response.body, 'fixture-private-value'
    assert_equal 1, @integration.integration_repos.count
  end
end

class RepoCicdControllerTest < ActionController::TestCase
  include CicdUiFixtures
  tests RepoCicdController

  setup do
    setup_cicd_fixtures
    @routes = CicdUiRenderingTest::ROUTES
    @controller.instance_variable_set(:@_routes, @routes)
    @request.env['cicd.test_user'] = User.create!(name: 'Reader')
  end
  teardown { teardown_cicd_fixtures }

  test 'unconfigured direct result URLs return 404' do
    @binding.update!(enabled: false)
    get :index, params: { namespace: 'team', repo_path: @repo.id }
    assert_response :not_found
  end

  test 'configured repository with no runs has an honest empty state' do
    get :index, params: { namespace: 'team', repo_path: @repo.id }
    assert_response :success
    assert_includes response.body, 'Missing results do not mean success'
  end

  test 'run detail is scoped to the current repository' do
    run = build_run
    run.save!
    other = Repo.create!(name: 'Other', namespace: @namespace, team_id: @team.id)
    create_job('tests', repo: other)
    assert_raises(ActiveRecord::RecordNotFound) do
      get :show, params: { namespace: 'team', repo_path: other.id, id: run.id }
    end
  end

  test 'pagination links retain result filters' do
    (PageSizes::PAGE_SIZE_LG + 1).times { build_run(ref: 'main').save! }
    get :index, params: { namespace: 'team', repo_path: @repo.id, ref: 'main', status: 'queued' }
    assert_response :success
    links = Nokogiri::HTML(response.body).css('[data-pagination] a').map { |node| node['href'] }
    assert links.any? { |url| url.include?('page=2') && url.include?('ref=main') && url.include?('status=queued') }
  end
end
