# frozen_string_literal: true

require 'test_helper'

class Tickets::UpdateServiceTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team
  def field_set = @field_set ||= task_field_set(team)
  def deadline = @deadline ||= deadline_field(field_set)
  def ticket = @ticket ||= create_ticket!(team: team, user: user, title: 'test update')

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
    closed = field_set.ticket_state_set.ticket_states.find_by!(phase: 'closed')

    resp = call(
      id: ticket.id,
      ticket: { title: 'test update v2', state_id: closed.id },
      ticket_field_values: [ { field_id: deadline.id, value: '2026-10-15' } ]
    )

    assert resp.success?, resp.message
    ticket.reload
    assert_equal 'test update v2', ticket.title
    assert ticket.is_closed?
    assert ticket.ticket_field_values.find_by(field_id: deadline.id)&.value_dt.present?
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
end
