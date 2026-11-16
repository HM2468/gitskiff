# frozen_string_literal: true

require 'test_helper'

# Sprint-assignment rules on the model layer: the backlog (unscheduled) scope,
# the sprint-managed due-date sync and the sprint assignment validation.
class TicketTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team
  def field_set = @field_set ||= task_field_set(team)
  # Named *_f to avoid clashing with the fixtures' deadline_field(field_set)
  def deadline_f = @deadline_f ||= field_set.ticket_fields.find_by!(field_key: Ticket::DEADLINE_FIELD_KEY)
  def plan_start_f = @plan_start_f ||= field_set.ticket_fields.find_by!(field_key: 'cf_plan_started_at')
  def started_f = @started_f ||= field_set.ticket_fields.find_by!(field_key: 'cf_started_at')

  setup { ensure_owner_membership!(team, user) }

  def create_sprint!(end_date: Date.new(2032, 3, 20))
    team.sprints.create!(title: "Sprint #{SecureRandom.hex(4)}", start_date: Date.new(2032, 3, 9), end_date:)
  end

  # Direct value_dt row write, bypassing the services (test setup only)
  def write_dt_field!(ticket, field, value)
    fv = ticket.ticket_field_values.find_or_initialize_by(field_id: field.id)
    fv.value_dt = value
    fv.save!
  end

  def deadline_of(ticket)
    ticket.reload.field_value_for(Ticket::DEADLINE_FIELD_KEY)&.value_dt
  end

  # -- backlog scope ---------------------------------------------------------

  test 'unscheduled scopes the backlog to tickets without a sprint' do
    backlog = create_ticket!(team:, user:, title: 'backlog ticket')
    scheduled = create_ticket!(team:, user:, title: 'sprint ticket')
    scheduled.update!(sprint: create_sprint!)

    ids = team.tickets.unscheduled.ids
    assert_includes ids, backlog.id
    refute_includes ids, scheduled.id
  end

  # -- sprint-managed due date ------------------------------------------------

  test 'sprint_managed_deadline? requires a sprint with an end date' do
    ticket = create_ticket!(team:, user:, deadline: Date.new(2030, 1, 15))
    refute ticket.sprint_managed_deadline?

    # a sprint without an end date never manages the field: the due date set
    # before the assignment survives untouched
    ticket.update!(sprint: create_sprint!(end_date: nil))
    refute ticket.reload.sprint_managed_deadline?
    assert_equal Date.new(2030, 1, 15), deadline_of(ticket).to_date

    ticket.update!(sprint: create_sprint!)
    assert ticket.reload.sprint_managed_deadline?
  end

  test 'assigning a sprint syncs the due date to the sprint end of day' do
    sprint = create_sprint!(end_date: Date.new(2032, 3, 20))
    ticket = create_ticket!(team:, user:, deadline: Date.new(2030, 1, 15))

    ticket.update!(sprint: sprint)

    deadline = deadline_of(ticket)
    assert_equal Date.new(2032, 3, 20), deadline.to_date
    assert_equal [ 23, 59 ], [ deadline.hour, deadline.min ], 'the due date lands at the end of the day'
  end

  test 'the sync clears both start fields when they fall after the sprint due date' do
    sprint = create_sprint!(end_date: Date.new(2032, 3, 20))
    ticket = create_ticket!(team:, user:, title: 'stale starts')
    write_dt_field!(ticket, plan_start_f, Time.zone.local(2032, 3, 21, 9))
    write_dt_field!(ticket, started_f, Time.zone.local(2032, 3, 25, 9))

    ticket.update!(sprint: sprint)

    assert_nil ticket.reload.field_value_for('cf_plan_started_at')&.value_dt
    assert_nil ticket.reload.field_value_for('cf_started_at')&.value_dt
  end

  test 'the sync keeps start fields on or before the sprint due date' do
    sprint = create_sprint!(end_date: Date.new(2032, 3, 20))
    ticket = create_ticket!(team:, user:, title: 'fresh starts')
    write_dt_field!(ticket, plan_start_f, Time.zone.local(2032, 3, 20, 9))
    write_dt_field!(ticket, started_f, Time.zone.local(2032, 3, 10, 9))

    ticket.update!(sprint: sprint)

    ticket.reload
    assert_equal Time.zone.local(2032, 3, 20, 9), ticket.field_value_for('cf_plan_started_at')&.value_dt
    assert_equal Time.zone.local(2032, 3, 10, 9), ticket.field_value_for('cf_started_at')&.value_dt
  end

  # -- sprint assignment validation -------------------------------------------

  test 'rejects a sprint of another team' do
    foreign_team = Team.create!(name: 'ticket-test-foreign', path: "ticket-test-foreign-#{SecureRandom.hex(3)}",
                                owner_id: user.id)
    foreign_sprint = foreign_team.sprints.create!(title: 'Foreign sprint', start_date: Date.new(2032, 3, 9),
                                                  end_date: Date.new(2032, 3, 20))
    ticket = create_ticket!(team:, user:)
    ticket.sprint_id = foreign_sprint.id

    refute ticket.valid?
    assert_includes ticket.errors.details[:sprint_id].map { |d| d[:error] }, :not_in_team
  end

  test 'rejects an unknown sprint id' do
    ticket = create_ticket!(team:, user:)
    ticket.sprint_id = 999_999_999

    refute ticket.valid?
    assert_includes ticket.errors.details[:sprint_id].map { |d| d[:error] }, :not_in_team
  end

  test 'rejects a completed sprint' do
    sprint = create_sprint!
    sprint.update!(status: 'completed')
    ticket = create_ticket!(team:, user:)
    ticket.sprint_id = sprint.id

    refute ticket.valid?
    assert_includes ticket.errors.details[:sprint_id].map { |d| d[:error] }, :completed
  end

  test 'rejects a sprint on a team-less (personal repo) ticket' do
    ticket = Ticket.new(team_id: 0, sprint_id: 42)

    refute ticket.valid?
    assert_includes ticket.errors.details[:sprint_id].map { |d| d[:error] }, :not_available
  end

  test 'a ticket may stay in a sprint that completed afterwards' do
    sprint = create_sprint!
    ticket = create_ticket!(team:, user:)
    ticket.update!(sprint: sprint)
    sprint.update!(status: 'completed')

    # the validation only fires on sprint_id CHANGE: re-saving the resident
    # must not fail
    assert ticket.reload.valid?
    ticket.update!(assignee_id: user.id)
    assert_equal sprint.id, ticket.reload.sprint_id
  end
end
