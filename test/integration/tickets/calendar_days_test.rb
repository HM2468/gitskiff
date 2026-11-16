# frozen_string_literal: true

require 'test_helper'

# Ticket date fields are calendar days (date-only pickers): stored at the
# day's UTC midnight, read back unchanged, and compared with the viewer's
# local date — not with the current instant.
class TicketCalendarDaysTest < ActiveSupport::TestCase
  include TicketCrudFixtures

  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team

  setup { ensure_owner_membership!(team, user) }

  def deadline_value(ticket) = ticket.field_value_for('cf_deadline').value_dt

  test 'a picked date is stored at its UTC midnight and reads back as the same day' do
    ticket = create_ticket!(team:, user:, deadline: Date.new(2030, 5, 1))

    assert_equal Time.utc(2030, 5, 1), deadline_value(ticket)
    assert_equal Date.new(2030, 5, 1), deadline_value(ticket).to_date
  end

  # 20:00 UTC on May 1 is already May 2 in Shanghai but still May 1 in New York
  test 'overdue follows the viewer calendar, and a ticket due today is not overdue' do
    ticket = travel_to(Time.utc(2030, 4, 1)) { create_ticket!(team:, user:, deadline: Date.new(2030, 5, 1)) }

    travel_to Time.utc(2030, 5, 1, 20, 0) do
      overdue_for = ->(zone) { Ticket.where(id: ticket.id).overdue_tickets(LocalDay.today(LocalDay.zone(zone))).exists? }

      assert overdue_for.call('Asia/Shanghai'), 'due yesterday for a Shanghai viewer'
      refute overdue_for.call('America/New_York'), 'due today for a New York viewer'
      refute overdue_for.call('UTC')
    end
  end
end
