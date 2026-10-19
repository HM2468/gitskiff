# frozen_string_literal: true

require_relative '../../test_helper'

class TicketListFiltersIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-ticket-filters', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER }
    )
  end

  def test_combined_type_status_assignee_date_range_and_sort_filters
    issue_type = team.ticket_types.find_by!(type_name: 'issue')
    matching_old = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', assignee_id: bob.id)
    matching_new = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', assignee_id: bob.id)
    stale = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', assignee_id: bob.id)
    other = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', assignee_id: alice.id)
    matching_old.update_columns(created_at: 2.hours.ago.change(usec: 0))
    matching_new.update_columns(created_at: 1.hour.ago.change(usec: 0))
    stale.update_columns(created_at: 2.days.ago.change(usec: 0))
    other.update_columns(created_at: 1.hour.ago.change(usec: 0))

    results = Tickets::ListService.new(alice, {
      ticket_type_id: issue_type.id, ticket_state_id: matching_new.state_id, assignee_id: bob.id,
      created_at_start: 1.day.ago.iso8601, created_at_end: Time.current.iso8601,
      sort: 'created_at', direction: 'desc'
    }).team_tickets(team)

    assert_equal [ matching_new.id, matching_old.id ], results.pluck(:id),
                 'combined type, status, assignee and date filters return only matching tickets in descending order'
  end
end
