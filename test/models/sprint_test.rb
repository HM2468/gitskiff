# frozen_string_literal: true

require 'test_helper'

class SprintTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team

  setup { ensure_owner_membership!(team, user) }

  test 'requires an end date on or after the start date' do
    sprint = Sprint.new(title: 'Sprint 1', status: 'planned', start_date: Date.new(2026, 9, 14), end_date: Date.new(2026, 9, 1))

    assert_not sprint.valid?
    assert sprint.errors[:end_date].present?
  end

  test 'accepts the supported statuses' do
    Sprint::STATUSES.each do |status|
      sprint = Sprint.new(status:)
      sprint.validate

      assert_empty sprint.errors[:status]
    end
  end

  test 'rejects an unsupported status' do
    sprint = Sprint.new(status: 'cancelled')
    sprint.validate

    assert sprint.errors[:status].present?
  end

  # -- lifecycle ----------------------------------------------------------------

  test 'lifecycle only moves planned → active → completed → active' do
    sprint = team.sprints.create!(title: "Sprint #{SecureRandom.hex(4)}")

    assert sprint.planned?
    assert_not sprint.may_complete?
    assert_not sprint.may_reopen?

    sprint.start!
    assert sprint.active?
    assert sprint.started_at.present?
    assert_not sprint.may_start?

    sprint.complete!
    assert sprint.completed?
    assert sprint.completed_at.present?

    sprint.reopen!
    assert sprint.active?
    assert_nil sprint.completed_at
    assert sprint.started_at.present?, 'reopen keeps the original start time'
  end

  test 'runs several active sprints in one team' do
    first  = team.sprints.create!(title: "Sprint #{SecureRandom.hex(4)}")
    second = team.sprints.create!(title: "Sprint #{SecureRandom.hex(4)}")
    second.start!
    second.complete!

    # starting and reopening both work while another sprint is active
    first.start!
    second.reopen!

    assert first.reload.active?
    assert second.reload.active?
  end

  # -- sprint-managed due dates ------------------------------------------------

  def create_sprint!(end_date: Date.new(2032, 3, 20))
    team.sprints.create!(title: "Sprint #{SecureRandom.hex(4)}", start_date: Date.new(2032, 3, 9), end_date:)
  end

  def deadline_of(ticket)
    ticket.reload.field_value_for(Ticket::DEADLINE_FIELD_KEY)&.value_dt
  end

  test 'attach_tickets! assigns the sprint and syncs the managed due dates' do
    sprint = create_sprint!
    one = create_ticket!(team:, user:, title: 'attach one', deadline: Date.new(2030, 1, 15))
    two = create_ticket!(team:, user:, title: 'attach two', deadline: Date.new(2030, 2, 20))

    moved = sprint.attach_tickets!(team.tickets.active.where(id: [ one.id, two.id ]))

    assert_equal 2, moved
    [ one, two ].each do |ticket|
      assert_equal sprint.id, ticket.reload.sprint_id
      assert_equal Date.new(2032, 3, 20), deadline_of(ticket).to_date
    end
  end

  test 'attach_tickets! without an end date leaves the due dates untouched' do
    sprint = create_sprint!(end_date: nil)
    ticket = create_ticket!(team:, user:, title: 'attach no end', deadline: Date.new(2030, 1, 15))

    moved = sprint.attach_tickets!(team.tickets.active.where(id: ticket.id))

    assert_equal 1, moved
    assert_equal Date.new(2030, 1, 15), deadline_of(ticket).to_date
  end

  test 'sync_ticket_deadlines! re-syncs every sprint ticket to the current end date' do
    sprint = create_sprint!
    ticket = create_ticket!(team:, user:, title: 'resync')
    sprint.attach_tickets!(team.tickets.active.where(id: ticket.id))

    sprint.update!(end_date: Date.new(2032, 4, 3)) # direct model write: no cascade
    sprint.sync_ticket_deadlines!

    assert_equal Date.new(2032, 4, 3), deadline_of(ticket).to_date
  end

  test 'sync_ticket_deadlines! skips deleted tickets' do
    sprint = create_sprint!
    live = create_ticket!(team:, user:, title: 'live one')
    deleted = create_ticket!(team:, user:, title: 'deleted one')
    sprint.attach_tickets!(team.tickets.active.where(id: [ live.id, deleted.id ]))
    deleted.update_column(:deleted_at, Time.current)

    sprint.update!(end_date: Date.new(2032, 4, 3))
    sprint.sync_ticket_deadlines!

    assert_equal Date.new(2032, 4, 3), deadline_of(live).to_date
    assert_equal Date.new(2032, 3, 20), deadline_of(deleted).to_date
  end

  test 'sync_ticket_deadlines! runs as a no-op without an end date' do
    sprint = create_sprint!(end_date: nil)

    assert_nothing_raised { sprint.sync_ticket_deadlines! }
  end
end
