# frozen_string_literal: true

require_relative '../../test_helper'

class AdminTeamsIntegrationTest < IntegrationTests::TestCase
  def test_super_admin_can_open_team_settings_and_transfer_ownership
    owner = administrator
    admin = IntegrationTests::Fixtures.create_user('itest-admin-teams-super')
    admin.assign_admin_roles(super_admin: true, can_create_team: false)
    admin.save!
    member = IntegrationTests::Fixtures.create_user('itest-admin-team-member')
    team = IntegrationTests::Fixtures.create_team('itest-admin-teams',
      members: { member => TeamRole::MEMBER })
    settings_path = "/#{team.complete_path}/settings"

    sign_in admin
    get '/admin'
    assert_select "a[href='/admin/teams']"
    get '/admin/teams'
    assert_response :success
    assert_select "a[href='#{settings_path}']", text: team.name
    get settings_path
    assert_response :success

    patch "/admin/teams/#{team.id}/owner", params: { owner_id: admin.id }
    assert_response :see_other
    assert_equal owner.id, team.reload.owner_id

    patch "/admin/teams/#{team.id}/owner", params: { owner_id: member.id }
    assert_response :see_other
    assert_equal member.id, team.reload.owner_id
    assert_equal member.id, team.namespace.reload.owner_id

    sign_in member
    get '/admin/teams'
    assert_response :not_found
    patch "/admin/teams/#{team.id}/owner", params: { owner_id: owner.id }
    assert_response :not_found
    assert_equal member.id, team.reload.owner_id
  end
end
