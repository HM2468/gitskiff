# frozen_string_literal: true

require_relative '../../test_helper'

# Read-only Web pages around a user: the global profile (/profile/:username
# with its events feed and contribution calendar), the UI locale and theme
# switches, the private /:user/home teams / repos lists and the team home /
# repositories pages. The profile owner, the team and its repos are built per class so
# the lists compare against data of their own, never the demo team.
class PublicPagesIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:owner) { IntegrationTests::Fixtures.create_user('itest-profile') }
  shared_fixture(:teammate) { IntegrationTests::Fixtures.create_user('itest-profile-mate') }
  shared_fixture(:stranger) { IntegrationTests::Fixtures.create_user('itest-profile-stranger') }

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-profile-team',
                                           members: { owner => TeamRole::DEVELOPER, teammate => TeamRole::DEVELOPER })
  end

  # Only the team owner may create a public team repo
  shared_fixture(:public_repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'itest-profile-public', visibility: 'public', user: administrator)
  end

  shared_fixture(:private_repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'itest-profile-private', user: owner)
  end

  # One push event of the owner in each repo: public follows the repo
  # visibility (Events::Factory), so only the first is visible to strangers
  shared_fixture(:events) do
    [ public_repo, private_repo ].to_h do |repo|
      branch = "itest-profile-#{SecureRandom.hex(3)}"
      IntegrationTests::Fixtures.branch(repo, name: branch)
      Event.create_ref_event(repo, owner, repo.repository.find_branch(branch))
      [ repo, Event.where(author_id: owner.id, repo_id: repo.id).order(:id).last! ]
    end
  end

  # --- profile -------------------------------------------------------------

  def test_profile_page_shows_the_user_and_their_teams
    team
    sign_in stranger
    get "/profile/#{owner.username}"
    assert_response :success
    assert_includes response.body, owner.name
    assert_includes response.body, team.name

    get '/profile/no-such-user-itest'
    assert_response :not_found
  end

  # Like every page, a profile needs signing in; every signed-in user sees the email
  def test_profile_pages_need_signing_in
    sign_out :user
    [ '', '/events', '/contribution_calendar' ].each do |suffix|
      get "/profile/#{owner.username}#{suffix}"
      assert_redirected_to new_user_session_path
    end

    sign_in stranger
    get "/profile/#{owner.username}"
    assert_includes response.body, owner.email
  end

  def test_profile_events_hide_private_repo_activity_from_outsiders
    assert events[public_repo].public
    refute events[private_repo].public

    # viewer => sees the private repo event
    { stranger => false, teammate => true, owner => true }.each do |viewer, sees_private|
      sign_in viewer
      label = viewer.username
      get "/profile/#{owner.username}/events", params: { limit: 50 }
      assert_response :success
      assert_includes response.body, public_repo.path, "#{label} sees the public repo event"
      if sees_private
        assert_includes response.body, private_repo.path, "#{label} sees the private repo event"
      else
        refute_includes response.body, private_repo.path, "#{label} must not see the private repo event"
      end
    end
  end

  def test_profile_events_paginate_by_prev_id
    events
    sign_in owner
    get "/profile/#{owner.username}/events", params: { limit: 1 }
    assert_response :success
    assert_equal 'true', response.headers['X-Events-Has-More']
    prev_id = response.headers['X-Events-Prev-Id'].to_i
    assert_equal events[private_repo].id, prev_id, 'newest event first'

    get "/profile/#{owner.username}/events", params: { limit: 1, prev_id: }
    assert_equal events[public_repo].id, response.headers['X-Events-Prev-Id'].to_i
  end

  def test_contribution_calendar_and_years
    today = Date.current
    old_date = Date.new(today.year - 2, 6, 1)
    [ today, old_date ].each do |date|
      Event.create!(author: owner, repo: public_repo, target: public_repo,
        action: Event::CREATED, created_at: date.in_time_zone + 12.hours)
    end

    sign_in stranger
    get "/profile/#{owner.username}/contribution_calendar"
    assert_response :success
    calendar = response.parsed_body
    assert_equal today.iso8601, calendar['to']
    assert calendar['contributions'].key?(today.iso8601)
    assert_equal calendar['contributions'].values.sum, calendar['total']

    get "/profile/#{owner.username}/contribution_calendar", params: { year: old_date.year }
    assert_equal 1, response.parsed_body['contributions'][old_date.iso8601]
    assert_equal Date.new(old_date.year, 1, 1).iso8601, response.parsed_body['from']

    get "/profile/#{owner.username}/contribution_years"
    assert_response :success
    assert_includes response.parsed_body['years'], old_date.year
  end

  def test_quiet_team_ticket_creation_is_counted_once_without_a_repository
    type = IntegrationTests::Fixtures.ticket_type(team, 'feature')
    ticket = team.tickets.create!(ticket_type: type, title: 'Quiet contribution regression',
      author: owner, updated_by: owner, skip_notify: true, state_id: type.first_not_started_state_id)
    assert_equal 0, ticket.repo_id.to_i
    assert_equal 1, Event.where(target: ticket, action: Event::CREATED).count
    assert_no_difference -> { Event.where(target: ticket).count } do
      Events::Factory.create_activity(ticket, Event::CREATED)
    end
    sign_in owner
    get "/profile/#{owner.username}/contribution_calendar"
    assert_operator response.parsed_body['contributions'][ticket.created_at.to_date.iso8601], :>=, 1
  end

  # --- locale --------------------------------------------------------------

  def test_locale_switch_persists_for_the_user
    user = IntegrationTests::Fixtures.create_user('itest-locale')
    sign_in user

    patch '/locale', params: { locale: 'zh-CN' }
    assert_response :ok
    assert_equal 'zh-CN', Users::LocaleService.new(user.id).get
    get "/#{user.username}/home/teams"
    assert_includes response.body, I18n.t('home.dashboard.no_teams', locale: 'zh-CN'), 'pages render in the stored locale'

    patch '/locale', params: { locale: 'xx-YY' }
    assert_response :unprocessable_entity
    assert_equal 'zh-CN', Users::LocaleService.new(user.id).get, 'an unknown locale keeps the stored one'

    patch '/locale', params: { locale: 'en' }
    assert_response :ok
    assert_equal 'en', Users::LocaleService.new(user.id).get

    sign_out :user
    patch '/locale', params: { locale: 'zh-CN' }
    assert_response :redirect, 'anonymous visitors are sent to log in'
  end

  # --- theme ---------------------------------------------------------------

  def test_theme_switch_persists_and_renders_on_the_html_element
    user = IntegrationTests::Fixtures.create_user('itest-theme')
    sign_in user

    get "/#{user.username}/home/teams"
    assert_select 'html[data-theme="classic"]', 1, 'a user without a choice gets the default theme'
    Users::ThemeService::AVAILABLE_THEMES.each do |theme|
      assert_select "#gs-header button[data-action='click->theme#switch'][data-theme-param='#{theme}']", 1
    end
    assert_select "#gs-header button.selected[data-theme-param='classic']", 1

    patch '/theme', params: { theme: 'navy' }
    assert_response :ok
    assert_equal 'navy', Users::ThemeService.new(user.id).get
    get "/#{user.username}/home/teams"
    assert_select 'html[data-theme="navy"]', 1
    assert_select "#gs-header button.selected[data-theme-param='navy']", 1

    patch '/theme', params: { theme: 'neon' }
    assert_response :unprocessable_entity
    assert_equal 'navy', Users::ThemeService.new(user.id).get, 'an unknown theme keeps the stored one'

    sign_out :user
    patch '/theme', params: { theme: 'frame' }
    assert_response :redirect, 'anonymous visitors are sent to log in'
    get '/login'
    assert_select 'html[data-theme="classic"]', 1, 'guests see the default theme'
  end

  # --- user home -----------------------------------------------------------

  def test_home_teams_lists_own_teams_by_role
    owned = IntegrationTests::Fixtures.create_team('itest-profile-owned')
    team
    sign_in owner

    get "/#{owner.username}/home/teams"
    assert_response :success
    assert_includes response.body, team.name
    refute_includes response.body, owned.name, 'teams the user is not in are not listed'

    get "/#{owner.username}/home/teams", params: { sub: 'owner' }
    assert_response :success
    refute_includes response.body, team.name, 'a developer does not own the team'

    get "/#{owner.username}/home/teams", params: { sub: 'member' }
    assert_includes response.body, team.name
  end

  # Repo names listed in the repo table (the sidebar may name repos too)
  def listed_repos = css_select('tbody tr td a.font-medium').map { |a| a.text.strip }

  # "My repos" is the user's personal namespace; team repos live on the team home
  def test_home_repos_lists_the_personal_namespace
    personal = IntegrationTests::Fixtures.create_repo(teammate, path: 'itest-profile-personal', user: teammate)
    private_repo
    sign_in teammate
    get "/#{teammate.username}/home/repos"
    assert_response :success
    assert_includes listed_repos, personal.name
    refute_includes listed_repos, private_repo.name

    get "/#{teammate.username}/home/repos", params: { q: 'no-such-repo-itest' }
    assert_response :success
    assert_empty listed_repos

    sign_in stranger
    get "/#{stranger.username}/home/repos"
    assert_response :success
    refute_includes listed_repos, personal.name
  end

  def test_home_pages_are_private_to_their_owner
    sign_in stranger
    get "/#{owner.username}/home/teams"
    assert_response :forbidden
    get "/#{owner.username}/home/repos"
    assert_response :forbidden

    sign_out :user
    get "/#{owner.username}/home/teams"
    assert_response :redirect
  end

  # --- team home -----------------------------------------------------------

  def test_team_home_and_repositories_for_members_only
    public_repo
    private_repo
    sign_in teammate
    get "/#{team.path}/home"
    assert_response :success
    assert_includes response.body, team.name

    get "/#{team.path}/home/repos"
    assert_response :success
    assert_equal [ private_repo.name, public_repo.name ].sort, listed_repos.sort

    sign_in stranger
    get "/#{team.path}/home"
    assert_response :forbidden
    get "/#{team.path}/home/repos"
    assert_response :forbidden
  end
end
