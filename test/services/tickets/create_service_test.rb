# frozen_string_literal: true

require 'test_helper'

class Tickets::CreateServiceTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  # Tests share the development database; roll back after each test.
  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team
  def field_set = @field_set ||= task_field_set(team)
  def deadline = @deadline ||= deadline_field(field_set)

  setup do
    ensure_owner_membership!(team, user)
  end

  def call(params)
    Tickets::CreateService.new(team, user, params).call
  end

  test 'creates a team ticket with dynamic field values' do
    assert_difference -> { team.tickets.count }, 1 do
      resp = call(
        ticket: { title: 'test create', description: 'hello', field_set_id: field_set.id },
        ticket_field_values: [ { field_id: deadline.id, value: '2026-09-01' } ]
      )

      assert resp.success?, resp.message
      ticket = resp.payload[:ticket]
      assert ticket.ident.present?
      assert_equal user.id, ticket.author_id
      assert_equal field_set.first_open_state_id, ticket.state_id
      assert ticket.ticket_field_values.find_by(field_id: deadline.id)&.value_dt.present?
    end
  end

  test 'accepts an explicit state from the field set state set' do
    closed = field_set.ticket_state_set.ticket_states.find_by!(phase: 'closed')

    resp = call(
      ticket: { title: 'test with state', field_set_id: field_set.id, state_id: closed.id },
      ticket_field_values: []
    )

    assert resp.success?, resp.message
    assert_equal closed.id, resp.payload[:ticket].state_id
  end

  test 'rejects a blank title' do
    resp = call(ticket: { title: '', field_set_id: field_set.id })
    assert resp.error?
    assert_equal 'Title cannot be blank', resp.message
  end

  test 'requires the ticket type (field_set_id)' do
    resp = call(ticket: { title: 'no type' })
    assert resp.error?
    assert_equal 'Ticket type is required', resp.message
  end

  test 'rejects a field set outside the team' do
    foreign = TicketFieldSet.where.not(id: TicketFieldSet.for_team(team).select(:id)).first
    skip 'no foreign field set available' if foreign.blank?

    resp = call(ticket: { title: 'test foreign type', field_set_id: foreign.id })
    assert resp.error?
    assert_equal 'Invalid ticket type', resp.message
  end

  test 'rejects a state outside the field set state set' do
    foreign_state = TicketState.where.not(ticket_state_set_id: field_set.ticket_state_set_id).first
    skip 'no foreign state available' if foreign_state.blank?

    resp = call(ticket: { title: 'test bad state', field_set_id: field_set.id, state_id: foreign_state.id })
    assert resp.error?
    assert_equal 'Invalid ticket state', resp.message
  end

  test 'rejects a dynamic field value with the wrong type' do
    resp = call(
      ticket: { title: 'test bad field value', field_set_id: field_set.id },
      ticket_field_values: [ { field_id: deadline.id, value: 'not-a-date' } ]
    )
    assert resp.error?
    assert_includes resp.message, deadline.display_name
  end

  test 'denies users without permission' do
    resp = Tickets::CreateService.new(team, nil, ticket: { title: 'nope', field_set_id: field_set.id }).call
    assert resp.error?
    assert_equal 403, resp.http_status
  end

  # -- enum contract (option ids on the wire) -------------------------------

  test 'accepts a valid enum option id and stores it in value_int' do
    enum_field = field_set.ticket_fields.create!(
      name: 'test severity', value_type: 'enum', is_system: false,
      options: '[{"id":1,"value":"High"},{"id":2,"value":"Low"}]'
    )

    resp = call(
      ticket: { title: 'test enum ok', field_set_id: field_set.id },
      ticket_field_values: [ { field_id: enum_field.id, value: '2' } ]
    )

    assert resp.success?, resp.message
    assert_equal 2, resp.payload[:ticket].ticket_field_values.find_by(field_id: enum_field.id)&.value_int
  end

  test 'rejects an enum option id outside the defined options' do
    enum_field = field_set.ticket_fields.create!(
      name: 'test severity', value_type: 'enum', is_system: false,
      options: '[{"id":1,"value":"High"},{"id":2,"value":"Low"}]'
    )

    resp = call(
      ticket: { title: 'test enum bad', field_set_id: field_set.id },
      ticket_field_values: [ { field_id: enum_field.id, value: '99' } ]
    )
    assert resp.error?
    assert_includes resp.message, 'outside the options'
  end

  # -- per-type required fields ---------------------------------------------

  test 'rejects a required field of the type that was not provided' do
    field_set.ticket_fields.create!(name: 'test mandatory', value_type: 'text', is_system: false, is_required: true)

    resp = call(ticket: { title: 'test missing required', field_set_id: field_set.id })
    assert resp.error?
    assert_includes resp.message, 'test mandatory'
    assert_includes resp.message, 'required field'
  end

  test 'accepts when the required field is provided' do
    required = field_set.ticket_fields.create!(name: 'test mandatory ok', value_type: 'text', is_system: false, is_required: true)

    resp = call(
      ticket: { title: 'test with required', field_set_id: field_set.id },
      ticket_field_values: [ { field_id: required.id, value: 'here' } ]
    )
    assert resp.success?, resp.message
  end

  test 'a configured default_value satisfies a required field' do
    field_set.ticket_fields.create!(
      name: 'test mandatory default', value_type: 'text', is_system: false, is_required: true, default_value: 'auto'
    )

    resp = call(ticket: { title: 'test default satisfies', field_set_id: field_set.id })
    assert resp.success?, resp.message
  end

  # -- defaults & parent schedule inheritance -------------------------------

  test 'fills ticket field default_value when the caller omits the field' do
    with_default = field_set.ticket_fields.create!(
      name: 'test defaulted', value_type: 'number', is_system: false, default_value: '42'
    )

    resp = call(ticket: { title: 'test defaults', field_set_id: field_set.id })

    assert resp.success?, resp.message
    assert_equal 42, resp.payload[:ticket].ticket_field_values.find_by(field_id: with_default.id)&.value_num
  end

  test 'inherits the parent schedule when the child does not provide one' do
    parent = create_ticket!(team: team, user: user, title: 'test parent')
    plan_start = field_set.ticket_fields.find_by!(field_key: 'cf_plan_started_at')

    resp = call(ticket: { title: 'test child', field_set_id: field_set.id, parent_id: parent.id })

    assert resp.success?, resp.message
    child = resp.payload[:ticket]
    child_deadline = child.ticket_field_values.find_by(field_id: deadline.id)&.value_dt
    child_plan = child.ticket_field_values.find_by(field_id: plan_start.id)&.value_dt
    parent_deadline = parent.ticket_field_values.find_by(field_id: deadline.id)&.value_dt

    assert_equal parent_deadline.to_date, child_deadline.to_date
    assert child_plan.present?
    assert_equal parent.id, child.parent_id
  end

  test 'keeps an explicitly provided schedule over the parent one' do
    parent = create_ticket!(team: team, user: user, title: 'test parent 2')

    resp = call(
      ticket: { title: 'test child own schedule', field_set_id: field_set.id, parent_id: parent.id },
      ticket_field_values: [ { field_id: deadline.id, value: '2030-01-01' } ]
    )

    assert resp.success?, resp.message
    child_deadline = resp.payload[:ticket].ticket_field_values.find_by(field_id: deadline.id)&.value_dt
    assert_equal Date.new(2030, 1, 1), child_deadline.to_date
  end
end
