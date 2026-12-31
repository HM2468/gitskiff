# frozen_string_literal: true

require_relative '../test_helper'

class QuickNavigationMenuIntegrationTest < IntegrationTests::TestCase
  def test_menu_follows_renames_access_and_deletion
    user = IntegrationTests::Fixtures.create_user('itest-quick-nav')
    team = IntegrationTests::Fixtures.create_team('itest-quick-nav', members: { user => TeamRole::DEVELOPER })
    repo = IntegrationTests::Fixtures.create_repo(user, path: 'quick-nav', user:)

    sign_in user
    post '/quick_navigation_menu', params: { repo_id: repo.id, team_id: team.id }, as: :json
    assert_response :no_content

    get '/quick_navigation_menu'
    assert_select "a[href='/#{team.complete_path}/activities']", text: /#{team.name}/
    assert_select "a[href='/#{repo.path_with_namespace}']"

    team.update!(name: 'Renamed team')
    get '/quick_navigation_menu'
    assert_select "a[href='/#{team.complete_path}/activities']", text: /Renamed team/

    team.team_members.find_by!(user_id: user.id).update!(active: false)
    get '/quick_navigation_menu'
    assert_select "a[href='/#{team.complete_path}/activities']", count: 0

    href = "/#{repo.path_with_namespace}"
    repo.destroy!
    get '/quick_navigation_menu'
    assert_select "a[href='#{href}']", count: 0
    assert_empty Sidekiq.redis { |redis| redis.call('ZRANGE', "recent_navigation:#{user.id}:repos", 0, -1) }
  end
end
