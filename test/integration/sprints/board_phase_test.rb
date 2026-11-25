# frozen_string_literal: true

require_relative '../../test_helper'

class SprintBoardPhaseIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-board-phase', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::CONTRACTOR })
  end

  def test_phase_move_uses_the_entry_state_and_rejects_stale_writes
    sprint, ticket = board_ticket
    sign_in alice
    get "/#{team.path}/home/sprint_tickets", params: { sprint_id: sprint.id }
    assert_response :success
    assert_select '[data-sprint-board-target="column"]', count: 4
    assert_select '[data-sprint-board-target="column"][data-phase="rejected"]'
    assert_select "#sprint_board_ticket_#{ticket.id} [data-sprint-board-handle]"

    original = ticket.state_id
    move(sprint, ticket, phase: 'progressing', state_id: original)
    assert_response :success
    assert_includes response.body, "sprint_board_ticket_#{ticket.id}"
    assert_equal ticket.ticket_type.entry_state('progressing').id, ticket.reload.state_id

    before = ticket.updated_at
    move(sprint, ticket, phase: 'progressing', state_id: ticket.state_id)
    assert_response :success
    assert_equal before, ticket.reload.updated_at

    move(sprint, ticket, phase: 'rejected', state_id: original)
    assert_response :conflict
    assert ticket.phase_progressing?
  end

  def test_rejection_requires_confirmation_and_resolving_closes_children
    sprint, ticket = board_ticket
    child = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', parent_id: ticket.id, sprint_id: sprint.id)
    sign_in alice

    move(sprint, ticket, phase: 'rejected', state_id: ticket.state_id)
    assert_response :unprocessable_entity
    move(sprint, ticket, phase: 'rejected', state_id: ticket.state_id, confirmed: true)
    assert_response :success
    assert ticket.reload.phase_rejected?
    assert child.reload.phase_not_started?

    move(sprint, ticket, phase: 'resolved', state_id: ticket.state_id, confirmed: true, confirmed_children: 1)
    assert_response :success
    assert ticket.reload.phase_resolved?
    assert child.reload.phase_resolved?
  end

  def test_non_editor_cannot_change_phase
    sprint, ticket = board_ticket
    sign_in bob
    move(sprint, ticket, phase: 'progressing', state_id: ticket.state_id)
    assert_response :forbidden
    assert ticket.reload.phase_not_started?
  end

  def test_service_uses_the_lowest_serial_state_and_requires_the_selected_sprint
    sprint, ticket = board_ticket
    set = team.ticket_state_sets.create!(name: "Board workflow #{SecureRandom.hex(4)}")
    set.ticket_states.create!(title: 'Review later', phase: 'progressing', serial: 20)
    entry = set.ticket_states.create!(title: 'Working now', phase: 'progressing', serial: 10)
    type = ticket.ticket_type
    original_set_id = type.ticket_state_set_id
    original_state_id = ticket.state_id
    type.update_columns(ticket_state_set_id: set.id)

    input = { id: ticket.id, sprint_id: sprint.id, state_id: ticket.state_id, phase: 'progressing' }
    wrong_sprint = Tickets::ChangePhaseService.new(team, alice, input.merge(sprint_id: 0)).call
    assert_equal 404, wrong_sprint.http_status
    result = Tickets::ChangePhaseService.new(team, alice, input).call
    assert result.success?, result.message
    assert_equal entry.id, ticket.reload.state_id
  ensure
    type&.update_columns(ticket_state_set_id: original_set_id)
    ticket.update_columns(state_id: original_state_id) if original_state_id
  end

  private

  def board_ticket
    sprint = team.sprints.create!(title: "Board #{SecureRandom.hex(4)}", status: 'active')
    ticket = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', sprint_id: sprint.id)
    [sprint, ticket]
  end

  def move(sprint, ticket, **params)
    patch "/#{team.path}/home/sprint_tickets/#{ticket.id}/phase",
          params: params.merge(sprint_id: sprint.id), as: :json,
          headers: { 'Accept' => 'text/vnd.turbo-stream.html, application/json' }
  end
end
