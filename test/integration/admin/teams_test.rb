# frozen_string_literal: true

require_relative '../../test_helper'

class AdminTeamsIntegrationTest < IntegrationTests::TestCase
  def test_teams_admin_can_open_team_settings_and_transfer_ownership
    owner = administrator
    admin = IntegrationTests::Fixtures.create_user('itest-admin-teams-panel')
    admin.assign_admin_roles(super_admin: false, can_create_team: false, panels: [ :teams ])
    admin.save!
    recipient = IntegrationTests::Fixtures.create_user('itest-admin-team-recipient')
    team = IntegrationTests::Fixtures.create_team('itest-admin-teams')
    settings_path = "/#{team.complete_path}/settings"

    sign_in admin
    get '/admin'
    assert_select "a[href='/admin/teams']"
    assert_select "a[href='/admin/users']", count: 0
    assert_nil admin.team_member(team)
    get '/admin/teams'
    assert_response :success
    assert admin.can?(:create_ticket, team)
    assert admin.can?(:global_read_kb, team)
    assert_select "a[href='#{settings_path}'] span", text: team.name
    get settings_path
    assert_response :success

    patch "/admin/teams/#{team.id}/owner", params: { owner_id: owner.id }
    assert_response :see_other
    assert_equal owner.id, team.reload.owner_id

    assert_nil team.all_team_members.find_by(user_id: recipient.id)
    patch "/admin/teams/#{team.id}/owner", params: { owner_id: recipient.id }
    assert_response :see_other
    assert_equal recipient.id, team.reload.owner_id
    assert_equal recipient.id, team.namespace.reload.owner_id
    assert_equal TeamRole::OWNER, team.all_team_members.find_by!(user_id: recipient.id).team_role.ident
    assert_equal TeamRole::MANAGER, team.all_team_members.find_by!(user_id: owner.id).team_role.ident

    sign_in recipient
    get '/admin/teams'
    assert_response :not_found
    # No route takes a non-admin's request, which leaves the test sign-in
    # waiting for a session: without a new one the next request is the admin's
    sign_in recipient
    patch "/admin/teams/#{team.id}/owner", params: { owner_id: owner.id }
    assert_response :not_found
    assert_equal recipient.id, team.reload.owner_id
  end

  def test_teams_admin_only_inherits_owner_access_for_team_repositories
    admin = IntegrationTests::Fixtures.create_user('itest-admin-teams-repos')
    admin.assign_admin_roles(super_admin: false, can_create_team: false, panels: [ :teams ])
    admin.save!
    team = IntegrationTests::Fixtures.create_team('itest-teams-admin-repos')
    team_repo = IntegrationTests::Fixtures.create_repo(team, path: 'private-team', user: administrator)
    personal_repo = IntegrationTests::Fixtures.create_repo(administrator, path: 'private-personal', user: administrator)

    assert_equal RepoMember::OWNER, admin.repo_access_level(team_repo)
    assert admin.can?(:setting, team_repo)
    assert_not admin.can_read_repo?(personal_repo)
    visible_repos = Activities::ObjectScope.new(admin).repos
    assert visible_repos.exists?(team_repo.id)
    assert_not visible_repos.exists?(personal_repo.id)
  end
end
