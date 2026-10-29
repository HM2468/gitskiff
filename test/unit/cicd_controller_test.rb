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

  test 'another teams integration is not found' do
    other = Team.create!(name: 'Other', path: 'other', complete_path: 'other')
    assert_raises(ActiveRecord::RecordNotFound) do
      get :edit, params: { namespace: other.path, id: @integration.id }
    end
  end

  test 'invalid endpoint returns form errors without echoing credentials' do
    post :create, params: { namespace: 'team', integration: { name: 'Invalid',
      configuration_json: { base_url: 'javascript:bad', api_token_secret: 'fixture-token' }.to_json } }
    assert_response :unprocessable_entity
    assert_includes response.body, 'Enter an HTTP(S) Jenkins URL'
    refute_includes response.body, 'fixture-token'
    assert_equal 1, Cicd::Integration.count
  end

  test 'saving settings preserves a secret when input is blank' do
    @integration.update!(api_token_secret: 'fixture-token', base_url: 'http://jenkins:8080')
    ciphertext = @integration.reload.config.fetch('api_token_secret')
    patch :update, params: { namespace: 'team', id: @integration.id,
      integration: { name: 'Renamed', enabled: '1',
        configuration_json: { base_url: 'http://jenkins:8080', username: 'builder', api_token_secret: '' }.to_json } }
    assert_response :redirect
    assert_equal ciphertext, @integration.reload.config.fetch('api_token_secret')
    assert_equal 'builder', @integration.settings['username']
  end

  test 'API token authentication requires the Jenkins account name' do
    post :create, params: { namespace: 'team', integration: { name: 'New',
      configuration_json: { base_url: 'http://jenkins:8080', api_token_secret: 'fixture-token' }.to_json } }
    assert_response :unprocessable_entity
    assert_includes response.body, 'Enter the Jenkins account name'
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

  test 'only repo admins see the page' do
    @request.env['cicd.test_user'].update!(configuration_allowed: false)
    get :index, params: repo_params
    assert_response :forbidden
  end

  test 'the page lists the repository bindings' do
    get :index, params: repo_params
    assert_response :success
    assert_includes response.body, 'folder/tests'
  end

  test 'personal repositories have no CI/CD settings' do
    personal = Repo.create!(name: 'Personal', team_id: 0, namespace: Namespace.create!(kind: 'user', entity_id: 1))
    get :index, params: { namespace: 'user', repo_path: personal.id }
    assert_response :not_found
  end

  test 'a binding saves branches and nonsecret parameters for this repository' do
    post :create, params: repo_params(binding: { integration_id: @integration.id,
      external_project_id: 'folder/deploy', enabled: '1', branch_filters: "main\nrelease/*", job_params: "MODE=demo\nREGION=local" })
    assert_response :redirect
    saved = @integration.integration_repos.find_by!(binding_key: 'folder/deploy')
    assert_equal @repo.id, saved.repo_id
    assert_equal [ 'main', 'release/*' ], saved.branch_filters
    assert_equal({ 'MODE' => 'demo', 'REGION' => 'local' }, saved.job_params)
  end

  test 'a binding cannot use another teams integration' do
    other_team = Team.create!(name: 'Other', path: 'other', complete_path: 'other')
    foreign = Cicd::Integration.create!(provider: 'jenkins', name: 'Foreign', scope_type: 'team', scope_id: other_team.id)
    post :create, params: repo_params(binding: { integration_id: foreign.id,
      external_project_id: 'other/job', enabled: '1' })
    assert_response :unprocessable_entity
    assert_equal 0, foreign.integration_repos.count
  end

  test 'invalid binding parameters render an actionable error without saving' do
    post :create, params: repo_params(binding: { integration_id: @integration.id,
      external_project_id: 'folder/deploy', enabled: '1', job_params: 'INVALID' })
    assert_response :unprocessable_entity
    assert_includes response.body, 'Use unique non-secret'
    assert_equal 1, @integration.integration_repos.count
  end

  test 'a disabled integration cannot be chosen' do
    @integration.update!(enabled: false)
    post :create, params: repo_params(binding: { integration_id: @integration.id,
      external_project_id: 'folder/deploy', enabled: '1' })
    assert_response :unprocessable_entity
    assert_equal 1, @integration.integration_repos.count
  end

  test 'choosing another integration replaces the binding and keeps its check key' do
    other = Cicd::Integration.create!(provider: 'jenkins', name: 'Other Jenkins', scope_type: 'team', scope_id: @team.id, enabled: true)
    patch :update, params: repo_params(id: @binding.id, binding: { integration_id: other.id,
      external_project_id: 'folder/tests', enabled: '1', branch_filters: 'main' })
    assert_response :redirect
    refute @binding.reload.enabled?, 'the old binding is disabled, not moved'
    assert_equal @integration.id, @binding.integration_id
    replacement = other.integration_repos.find_by!(repo_id: @repo.id)
    assert_equal @binding.binding_key, replacement.binding_key
    assert replacement.enabled?
    assert_equal [ 'main' ], replacement.branch_filters
  end

  test 'a binding keeps its integration when the same one is submitted' do
    patch :update, params: repo_params(id: @binding.id, binding: { integration_id: @integration.id,
      external_project_id: 'folder/renamed', enabled: '1' })
    assert_response :redirect
    assert_equal 'folder/renamed', @binding.reload.external_project_id
    assert_equal 'tests', @binding.binding_key
    assert_equal 1, Cicd::IntegrationRepo.where(repo_id: @repo.id).count
  end

  test 'another repositorys binding is not found' do
    other = Repo.create!(name: 'Other', namespace: @namespace, team_id: @team.id)
    assert_raises(ActiveRecord::RecordNotFound) do
      patch :update, params: { namespace: 'team', repo_path: other.id, id: @binding.id,
        binding: { external_project_id: 'x', enabled: '1' } }
    end
  end

  test 'secret job parameters are rejected and not echoed' do
    post :create, params: repo_params(binding: { integration_id: @integration.id,
      external_project_id: 'folder/deploy', enabled: '1', job_params: 'API_TOKEN=fixture-private-value' })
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
    @integration.integration_repos.create!(repo: other, binding_key: 'tests', external_project_id: 'other/tests')
    assert_raises(ActiveRecord::RecordNotFound) do
      get :show, params: { namespace: 'team', repo_path: other.id, id: run.id }
    end
  end

  test 'unpublished report data is never rendered as findings or metrics' do
    run = build_run(detail: { expected_reports: [ 'scan' ] })
    run.save!
    report = run.reports.create!(report_key: 'scan', format: 'sarif', content_digest: 'a' * 64)
    report.findings.create!(run:, finding_key: 'one', tool_key: 'scan', level: 'failure', detail: { title: 'Unpublished fixture finding' })
    get :report, params: { namespace: 'team', repo_path: @repo.id, run_id: run.id, id: report.id }
    assert_response :success
    assert_includes response.body, 'unavailable until import has completed'
    refute_includes response.body, 'Unpublished fixture finding'
  end

  test 'ready report renders escaped findings tests and metrics' do
    run = build_run(detail: { expected_reports: [ 'scan' ] })
    run.save!
    report = run.reports.create!(report_key: 'scan', format: 'sarif', content_digest: 'a' * 64)
    report.findings.create!(run:, finding_key: 'one', tool_key: 'scan', level: 'failure', detail: { title: '<script>unsafe()</script>' })
    report.test_results.create!(run:, case_key: 'case', result: 'failed', detail: { name: 'Unit test', failure_message: 'Fixture failure' })
    report.metrics.create!(run:, key: 'coverage', value: 75, detail: { unit: '%' })
    report.update!(state: 'ready', imported_at: Time.current)
    get :report, params: { namespace: 'team', repo_path: @repo.id, run_id: run.id, id: report.id }
    assert_response :success
    assert_includes response.body, '&lt;script&gt;'
    refute_includes response.body, '<script>unsafe()'
    assert_includes response.body, 'Fixture failure'
    assert_includes response.body, '75'
  end

  test 'pagination links retain result filters' do
    (PageSizes::PAGE_SIZE_LG + 1).times { build_run(ref: 'main').save! }
    get :index, params: { namespace: 'team', repo_path: @repo.id, ref: 'main', status: 'queued' }
    assert_response :success
    links = Nokogiri::HTML(response.body).css('[data-pagination] a').map { |node| node['href'] }
    assert links.any? { |url| url.include?('page=2') && url.include?('ref=main') && url.include?('status=queued') }
  end
end
