require 'test_helper'

class TicketSearchTest < ActiveSupport::TestCase
  include TicketCrudFixtures
  self.use_transactional_tests = true

  test 'PostgreSQL regenerates the vector when title and body change' do
    user, team = fixture_user, fixture_team
    ensure_owner_membership!(team, user)
    ticket = create_ticket!(team:, user:, title: 'Quasar')
    snapshot = TicketSearch.find(ticket.id)
    assert TicketSearch.where(ticket_id: ticket.id).where("document @@ to_tsquery('english', 'quasar')").exists?
    snapshot.update!(title: 'Nebula', body: 'Pulsar')
    assert TicketSearch.where(ticket_id: ticket.id).where("document @@ to_tsquery('english', 'nebula & pulsar')").exists?
    assert_not TicketSearch.where(ticket_id: ticket.id).where("document @@ to_tsquery('english', 'quasar')").exists?
  end
end
