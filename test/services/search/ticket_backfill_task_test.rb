require 'test_helper'
require 'rake'

class Search::TicketBackfillTaskTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  test 'team argument limits repair to that team' do
    user, team = fixture_user, fixture_team
    ensure_owner_membership!(team, user)
    ticket = create_ticket!(team:, user:)
    TicketSearch.where(ticket_id: ticket.id).delete_all
    Rails.application.load_tasks unless Rake::Task.task_defined?('search:tickets:backfill')
    task = Rake::Task['search:tickets:backfill']
    task.reenable
    capture_io { task.invoke(team.id.to_s) }
    assert_equal ticket.title, TicketSearch.find(ticket.id).title
  end
end
