# frozen_string_literal: true

require_relative '../../test_helper'

# Team creation and membership administration use the Web-only management
# routes. Every team is created by this class or the production fixture
# builder so defaults, member events, and danger-zone rules are exercised.
class TeamLifecycleIntegrationTest < IntegrationTests::TestCase
  setup { sign_in administrator }

  def create_team_via_web(name: "itest-team-#{SecureRandom.hex(4)}")
    post '/teams', params: { team: { name:, path: name } }
    assert_response :redirect
    Team.find_by!(path: name)
  end

  def test_create_team_invite_change_role_and_remove_member
    team = create_team_via_web

    assert_equal administrator.id, team.owner_id
    assert_equal TeamRole.system(TeamRole::MEMBER).id, team.default_role_id
    assert team.labels.exists?(name: 'bug'), 'team creation seeds the default labels'
    assert team.ticket_types.exists?(type_name: 'issue'), 'team creation seeds ticket types'
    assert team.kb_documents.exists?(title: I18n.t('knowledge_base.sample_space_name')),
           'the after-create job provisions the sample knowledge base space'

    developer = team.available_roles.find_by!(ident: TeamRole::DEVELOPER)
    post "/#{team.path}/home/members", params: { role_id: developer.id, user_ids: bob.id }
    assert_response :redirect
    member = team.reload.member(bob)
    assert_equal developer.id, member.role_id

    contractor = team.available_roles.find_by!(ident: TeamRole::CONTRACTOR)
    patch "/#{team.path}/home/members/#{member.id}/role", params: { role_id: contractor.id }
    assert_response :redirect
    assert_equal contractor.id, member.reload.role_id

    delete "/#{team.path}/home/members/#{member.id}"
    assert_response :redirect
    refute TeamMember.exists?(member.id)
  end

  def test_transfer_changes_owner_and_preserves_the_previous_owner_as_manager
    team = IntegrationTests::Fixtures.create_team(
      'itest-team-transfer', members: { bob => TeamRole::MANAGER }
    )
    post "/#{team.path}/settings/danger_zone/transfer",
         params: { owner_id: bob.id, confirm_name: team.path }

    assert_response :redirect
    assert_equal bob.id, team.reload.owner_id
    assert_equal TeamRole::OWNER, team.member(bob).team_role.ident
    assert_equal TeamRole::MANAGER, team.member(administrator).team_role.ident
  end

  def test_empty_team_can_be_deleted_from_the_danger_zone
    # The async after-create job would add a sample KB document, which is a
    # real deletion blocker. Hold that job for this empty-team lifecycle case.
    stub_singleton_method(Team::ManageJob, :perform_later) { |_action, *_args| nil }
    team = create_team_via_web
    restore_singleton_method(Team::ManageJob, :perform_later)

    assert_empty Teams::DestroyService.blockers(team)
    delete "/#{team.path}/settings/danger_zone", params: { confirm_name: team.path }

    assert_response :redirect
    assert_not Team.exists?(team.id)
    assert_not Namespace.exists?(kind: 'team', entity_id: team.id)
  ensure
    restore_singleton_method(Team::ManageJob, :perform_later)
  end
end
