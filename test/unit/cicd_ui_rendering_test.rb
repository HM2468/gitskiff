# frozen_string_literal: true

return if defined?(Rails.application) && Rails.application

require_relative 'cicd_ui_helper'
require 'action_view'
require 'action_controller'
require 'kaminari/actionview'
require_relative '../../app/helpers/ui_icons_helper'
require_relative '../../app/helpers/ui_components_helper'
require_relative '../../app/helpers/cicd_helper'

class CicdUiRenderingTest < CicdUiTestCase
  ROUTES = ActionDispatch::Routing::RouteSet.new
  ROUTES.draw do
    get '/:namespace/settings/cicd', to: 'team_cicd#index', as: :team_cicd
    get '/:namespace/settings/cicd/integrations/new', to: 'team_cicd#new', as: :team_cicd_new
    post '/:namespace/settings/cicd/integrations', to: 'team_cicd#create', as: :team_cicd_create
    get '/:namespace/settings/cicd/integrations/:id/edit', to: 'team_cicd#edit', as: :team_cicd_edit
    patch '/:namespace/settings/cicd/integrations/:id', to: 'team_cicd#update', as: :team_cicd_update
    post '/:namespace/settings/cicd/integrations/:id/bindings', to: 'team_cicd#create_binding', as: :team_cicd_bindings
    patch '/:namespace/settings/cicd/integrations/:id/bindings/:binding_id', to: 'team_cicd#update_binding', as: :team_cicd_binding
    get '/:namespace/:repo_path/cicd', to: 'repo_cicd#index', as: :repo_cicd
    get '/:namespace/:repo_path/cicd/runs/:id', to: 'repo_cicd#show', as: :repo_cicd_run
    get '/:namespace/:repo_path/cicd/runs/:run_id/reports/:id', to: 'repo_cicd#report', as: :repo_cicd_report
    get '/:namespace/:repo_path/cicd/environments', to: 'repo_cicd#environments', as: :repo_cicd_environments
    get '/:namespace/:repo_path/cicd/environments/:id', to: 'repo_cicd#environment', as: :repo_cicd_environment
  end

  class View < ActionView::Base.with_empty_template_cache
    include UiComponentsHelper
    include CicdHelper
    include ROUTES.url_helpers
    def protect_against_forgery? = false
    def params = ActionController::Parameters.new(namespace: 'team', repo_path: 'app')
  end

  def render_view(template, **assigns)
    view = View.with_view_paths(File.expand_path('../../app/views', __dir__), assigns)
    view.lookup_context.prefixes = [ template.split('/').first ]
    if template.include?('/_')
      view.render(partial: template.sub('/_', '/'), locals: assigns)
    else
      view.render(template:)
    end
  end

  def test_configuration_form_never_echoes_secret_or_ciphertext
    @integration.api_token_secret = 'fixture-private-token'
    @integration.save!
    html = render_view('team_cicd/new', team: @team, integration: @integration)
    assert_includes html, 'integration[api_token_secret]'
    refute_includes html, 'fixture-private-token'
    refute_includes html, @integration.config['api_token_secret']
    assert_includes html, 'not connected yet'
  end

  def test_binding_form_uses_same_team_candidates_and_retains_errors
    @binding.errors.add(:base, 'Fixture binding conflict')
    html = render_view('team_cicd/_binding_form', integration: @integration,
      binding: @binding, candidate_repositories: Repo.where(id: @repo.id))
    assert_includes html, 'Fixture binding conflict'
    assert_includes html, 'folder/tests'
    assert_includes html, 'binding[enabled]'
  end

  def test_empty_results_are_not_presented_as_a_passing_check
    html = render_view('repo_cicd/index', runs: @repo.check_runs.latest_first.page(1).per(PageSizes::PAGE_SIZE_LG))
    assert_includes html, 'Missing results do not mean success'
    assert_includes html, 'No matching check runs'
    refute_includes html, '>Passed<'
  end

  def test_run_detail_escapes_report_text_and_rejects_unsafe_provider_links
    run = build_run(detail: { summary: '<script>fixture()</script>', external_url: 'javascript:alert(1)' })
    run.save!
    html = render_view('repo_cicd/show', run:, steps: run.steps.none.page(1), reports: run.reports.none.page(1), artifacts: run.artifacts.none.page(1))
    assert_includes html, '&lt;script&gt;'
    refute_includes html, '<script>fixture()'
    refute_includes html, 'javascript:'
    assert_includes html, 'Pending'
  end

  def test_expired_artifact_has_no_download_link
    run = build_run
    run.save!
    artifact = run.artifacts.create!(artifact_key: 'archive', expires_at: 1.hour.ago,
      detail: { name: 'Archive', external_url: 'https://objects.example.test/archive.zip' })
    html = render_view('repo_cicd/show', run:, steps: run.steps.none.page(1), reports: run.reports.none.page(1), artifacts: run.artifacts.page(1))
    assert_includes html, 'Expired'
    refute_includes html, 'https://objects.example.test/archive.zip'
  end

  def test_both_locales_render_configuration_and_empty_results
    [ :en, :'zh-CN' ].each do |locale|
      I18n.with_locale(locale) do
        html = render_view('team_cicd/index', team: @team, integrations: [], binding_counts: {})
        refute_includes html, 'translation_missing'
        assert_includes html, I18n.t('cicd.no_integrations')
      end
    end
  end
end
