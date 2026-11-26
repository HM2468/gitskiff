# frozen_string_literal: true

require 'test_helper'

class Tickets::UpdateServiceTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team
  def field_set = @field_set ||= task_field_set(team)
  def deadline = @deadline ||= deadline_field(field_set)
  def ticket = @ticket ||= create_ticket!(team:, user:, title: 'test update')

  setup do
    ensure_owner_membership!(team, user)
    ticket
  end

  def call(params)
    Tickets::UpdateService.new(team, user, params).call
  end

  test 'updates plain attributes (assignee)' do
    resp = call(id: ticket.id, ticket: { assignee_id: user.id })

    assert resp.success?, resp.message
    assert_equal user.id, ticket.reload.assignee_id
  end

  test 'updates main attributes and dynamic field values' do
    closed = field_set.ticket_state_set.ticket_states.find_by!(phase: 'resolved')

    resp = call(
      id: ticket.id,
      ticket: { title: 'test update v2', state_id: closed.id },
      ticket_field_values: [ { field_id: deadline.id, value: '2026-10-15' } ]
    )

    assert resp.success?, resp.message
    ticket.reload
    assert_equal 'test update v2', ticket.title
    assert ticket.phase_resolved?
    assert ticket.ticket_field_values.find_by(field_id: deadline.id)&.value_dt.present?
  end

  test 'a state change carries the phase along and keeps the chosen state' do
    set = field_set.ticket_state_set
    set.ticket_states.create!(title: 'Done later', phase: 'resolved', serial: 90)
    progressing = set.ticket_states.find_by!(phase: 'progressing')
    later_resolved = set.ticket_states.where(phase: 'resolved').order(:serial, :id).last

    resp = call(id: ticket.id, ticket: { state_id: progressing.id })
    assert resp.success?, resp.message
    assert_equal 'progressing', ticket.reload.phase

    # A non-default state of its phase is kept: only a move by phase (a
    # sprint board drop) lands on the phase's default state
    resp = call(id: ticket.id, ticket: { state_id: later_resolved.id })
    assert resp.success?, resp.message
    assert_equal 'resolved', ticket.reload.phase
    assert_equal later_resolved.id, ticket.state_id
  end

  test 'rejects a state outside the ticket type state set' do
    foreign_state = TicketState.where.not(ticket_state_set_id: field_set.ticket_state_set_id).first
    skip 'no foreign state available' if foreign_state.blank?

    resp = call(id: ticket.id, ticket: { state_id: foreign_state.id })
    assert resp.error?
    assert_equal 'Invalid ticket state', resp.message
  end

  test 'rejects an empty update' do
    resp = call(id: ticket.id, ticket: {})
    assert resp.error?
    assert_equal 'Nothing to update', resp.message
  end

  test 'returns 404 for missing tickets' do
    resp = call(id: 999_999_999, ticket: { title: 'x' })
    assert resp.error?
    assert_equal 404, resp.http_status
  end

  test 'denies users without permission' do
    resp = Tickets::UpdateService.new(team, nil, id: ticket.id, ticket: { title: 'nope' }).call
    assert resp.error?
    assert_equal 403, resp.http_status
  end

  # -- sprint-managed due date -------------------------------------------------

  def sprint_with_end_date
    team.sprints.create!(title: "Sprint #{SecureRandom.hex(4)}",
                         start_date: Date.new(2032, 3, 9), end_date: Date.new(2032, 3, 20))
  end

  test 'assigning a sprint through the service syncs the due date' do
    sprint = sprint_with_end_date

    resp = call(id: ticket.id, ticket: { sprint_id: sprint.id })

    assert resp.success?, resp.message
    assert_equal Date.new(2032, 3, 20),
                 ticket.reload.field_value_for(Ticket::DEADLINE_FIELD_KEY).value_dt.to_date
  end

  test 'rejects a due date submission while the sprint owns it, rolling back the whole save' do
    ticket.update!(sprint: sprint_with_end_date)

    resp = call(
      id: ticket.id,
      ticket: { assignee_id: user.id },
      ticket_field_values: [ { field_id: deadline.id, value: '2030-01-15' } ]
    )

    assert resp.error?
    assert_equal 422, resp.http_status
    assert_equal I18n.t('tickets.errors.deadline_managed_by_sprint'), resp.message
    ticket.reload
    # nothing of the rejected save may survive
    assert_not_equal user.id, ticket.assignee_id
    assert_equal Date.new(2032, 3, 20), ticket.field_value_for(Ticket::DEADLINE_FIELD_KEY).value_dt.to_date
  end

  test 'other attributes stay editable while the sprint owns the due date' do
    ticket.update!(sprint: sprint_with_end_date)

    resp = call(id: ticket.id, ticket: { title: 'still editable' })

    assert resp.success?, resp.message
    assert_equal 'still editable', ticket.reload.title
  end

  test 'leaving the sprint keeps the synced due date and re-enables manual edits' do
    ticket.update!(sprint: sprint_with_end_date)

    resp = call(id: ticket.id, ticket: { sprint_id: '' })

    assert resp.success?, resp.message
    assert_nil ticket.reload.sprint_id
    assert_equal Date.new(2032, 3, 20), ticket.field_value_for(Ticket::DEADLINE_FIELD_KEY).value_dt.to_date

    resp = call(id: ticket.id, ticket_field_values: [ { field_id: deadline.id, value: '2031-06-30' } ])
    assert resp.success?, resp.message
    assert_equal Date.new(2031, 6, 30), ticket.reload.field_value_for(Ticket::DEADLINE_FIELD_KEY).value_dt.to_date
  end
end
