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
    assert_select "#planning_backlog .planning-row[data-ticket-id='#{ticket.id}'] a span", text: ticket.title

    patch "/#{team.path}/sprints/move_tickets",
          params: { ticket_ids: [ ticket.id ], sprint_id: sprint.id }, as: :json
    assert_response :success
    assert_equal 1, response.parsed_body['moved']
    assert_equal sprint.id, ticket.reload.sprint_id

    get "/#{team.path}/sprints/planning", params: { q: ticket.title }
    assert_response :success
    assert_select "#planning_backlog .planning-row[data-ticket-id='#{ticket.id}']", count: 0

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

  def test_backlog_search_matches_and_highlights_ticket_descriptions
    ticket = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue',
                                                title: 'Release checklist', description: 'Verify database replication')
    unrelated = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue')
    sign_in alice

    get "/#{team.path}/sprints/planning", params: { q: 'database replication', ticket_type_id: ticket.field_set_id }
    assert_response :success
    assert_select "#planning_backlog .planning-row[data-ticket-id='#{ticket.id}'] mark", text: 'database replication'
    assert_select "#planning_backlog .planning-row[data-ticket-id='#{unrelated.id}']", count: 0
  end

  def test_planning_move_syncs_due_date_and_clears_stale_starts
    ticket = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue')
    field_set = ticket.ticket_type
    deadline_field = field_set.ticket_fields.find_by!(field_key: 'cf_deadline')
    plan_start_field = field_set.ticket_fields.find_by!(field_key: 'cf_plan_started_at')
    started_field = field_set.ticket_fields.find_by!(field_key: 'cf_started_at')
    # a due date plus two start fields that fall after the sprint end
    [ [ deadline_field, Time.zone.parse('2030-01-01 09:00') ],
      [ plan_start_field, Time.zone.parse('2032-02-01 09:00') ],
      [ started_field, Time.zone.parse('2032-02-05 09:00') ] ].each do |field, value|
      fv = ticket.ticket_field_values.find_or_initialize_by(field_id: field.id)
      fv.value_dt = value
      fv.save!
    end

    sprint_response = api_post("/teams/#{team.path}/sprints", {
      title: "itest move cascade #{SecureRandom.hex(3)}", start_date: '2032-01-05', end_date: '2032-01-18'
    }, token: token_for(alice))
    assert_status 201, sprint_response
    sprint = team.sprints.find(sprint_response.json['id'])

    sign_in alice
    patch "/#{team.path}/sprints/move_tickets",
          params: { ticket_ids: [ ticket.id ], sprint_id: sprint.id }, as: :json
    assert_response :success
    assert_equal 1, response.parsed_body['moved']

    ticket.reload
    assert_equal sprint.id, ticket.sprint_id
    assert_equal Date.new(2032, 1, 18), ticket.field_value_for('cf_deadline').value_dt.to_date
    assert_nil ticket.field_value_for('cf_plan_started_at')&.value_dt, 'stale starts are cleared'
    assert_nil ticket.field_value_for('cf_started_at')&.value_dt, 'stale starts are cleared'
  ensure
    api_delete("/teams/#{team.path}/tickets/#{ticket.ident}", token: token_for(alice)) if ticket
    api_delete("/teams/#{team.path}/sprints/#{sprint.id}", token: token_for(alice)) if sprint
  end
end
