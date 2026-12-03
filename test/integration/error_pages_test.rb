# frozen_string_literal: true

require 'test_helper'

# The production exceptions app (ErrorsController): 4xx render for every
# request method and format, 5xx answer with the bare status for the
# gateway's static pages (docker/nginx/errors/). The test environment raises
# instead, so each test switches to production behavior.
class ErrorPagesTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team

  setup do
    ensure_owner_membership!(team, user)
    sign_in user
    @env_config = Rails.application.env_config.slice('action_dispatch.show_exceptions',
                                                     'action_dispatch.show_detailed_exceptions')
    Rails.application.env_config['action_dispatch.show_exceptions'] = :all
    Rails.application.env_config['action_dispatch.show_detailed_exceptions'] = false
  end

  teardown do
    Rails.application.env_config.merge!(@env_config)
    ActionController::Base.allow_forgery_protection = false
    # The fixture user is demo-alice: the locale case must not leave her
    # pages in Chinese for the classes that run after it in this process
    Users::LocaleService.new(user.id).set('en')
  end

  test 'unknown routes render the 404 page for any method, JSON for JSON' do
    post '/itest-no-such/page'
    assert_response :not_found
    assert_select 'title', text: /#{I18n.t('errors.404.title')}/

    get '/itest-no-such/page', headers: { 'Accept' => 'application/json' }
    assert_response :not_found
    assert_equal({ 'error' => 'Not Found' }, response.parsed_body)
  end

  test 'a rejected CSRF token renders the error page instead of a blank one' do
    ActionController::Base.allow_forgery_protection = true
    patch '/theme', params: { theme: 'navy' }
    assert_response :unprocessable_content
    assert_select 'title', text: /#{I18n.t('errors.400.title')}/
  end

  test '5xx answer with the bare status for the gateway pages' do
    with_failing_ticket_list do
      get "/#{team.path}/home/tickets"
      assert_response :internal_server_error
      assert_empty response.body

      sign_in user
      get "/#{team.path}/home/tickets", headers: { 'Accept' => 'application/json' }
      assert_response :internal_server_error
    end
  end

  test 'the user locale is mirrored into the cookie the gateway pages read' do
    get "/#{team.path}/home/tickets"
    assert_equal 'en', cookies[Users::LocaleService::COOKIE]

    patch '/locale', params: { locale: 'zh-CN' }
    assert_response :success
    assert_equal 'zh-CN', cookies[Users::LocaleService::COOKIE]
  end

  private

  def with_failing_ticket_list
    TeamTicketsController.alias_method :__itest_index, :index
    TeamTicketsController.define_method(:index) { raise 'itest boom' }
    yield
  ensure
    TeamTicketsController.alias_method :index, :__itest_index
    TeamTicketsController.remove_method :__itest_index
  end
end
