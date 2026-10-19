# frozen_string_literal: true

require_relative '../../test_helper'

class SprintPlanningIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-sprint-planning', members: { alice => TeamRole::DEVELOPER }
    )
  end

  def test_backlog_planning_move_and_reopen_completed_sprint
    ticket = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue')
    sprint_response = api_post("/teams/#{team.path}/sprints", {
      title: "itest planning #{SecureRandom.hex(3)}", start_date: '2032-01-05', end_date: '2032-01-18'
    }, token: token_for(alice))
    assert_status 201, sprint_response
    sprint = team.sprints.find(sprint_response.json['id'])

    sign_in alice
    get "/#{team.path}/sprints/planning", params: { q: ticket.title }
    assert_response :success
    assert_includes response.body, ticket.title

    patch "/#{team.path}/sprints/move_tickets",
          params: { ticket_ids: [ ticket.id ], sprint_id: sprint.id }, as: :json
    assert_response :success
    assert_equal 1, response.parsed_body['moved']
    assert_equal sprint.id, ticket.reload.sprint_id

    sign_out :user
    sign_in administrator
    post "/#{team.path}/sprints/#{sprint.id}/start"
    assert_response :redirect
    post "/#{team.path}/sprints/#{sprint.id}/complete"
    assert_response :redirect
    assert sprint.reload.completed?
    post "/#{team.path}/sprints/#{sprint.id}/reopen"
    assert_response :redirect
    assert sprint.reload.active?
  end
end
