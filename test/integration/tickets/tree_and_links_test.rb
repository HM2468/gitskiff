# frozen_string_literal: true

require_relative '../../test_helper'

class TicketTreeAndLinksIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-ticket-tree', members: { alice => TeamRole::DEVELOPER, bob => TeamRole::DEVELOPER }
    )
  end

  def test_ticket_tree_links_labels_and_collaborators_stay_in_sync
    parent = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue')
    child = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', parent_id: parent.id)
    grandchild = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue', parent_id: child.id)
    linked = IntegrationTests::Fixtures.ticket(team:, user: alice, type_name: 'issue')

    assert_equal [ child.id, grandchild.id ].sort,
                 Tickets::TreeService.new(parent).descendants(parent).pluck(:id).sort

    link = TicketLink.create!(ticket: parent, target_ticket: linked, actor: alice,
                              source_type: TicketLink::SOURCE_TICKET)
    listed_links = Tickets::ListService.new(alice).ticket_link_tickets(parent)
    assert_includes listed_links.map(&:id), linked.id
    assert_equal TicketLink::NORMAL, link.reload.ref_type

    label = team.labels.create!(name: "itest-ticket-label-#{SecureRandom.hex(3)}", color: '13579B')
    updated = Tickets::UpdateService.new(team, alice, {
      id: parent.id, ticket: { label_ids: [ label.id ], collaborator_ids: [ bob.id ] }
    }).call
    assert updated.success?, updated.message
    assert_includes parent.reload.labels.pluck(:id), label.id
    assert_equal [ bob.id ], parent.ticket_collaborators.pluck(:user_id)
  end
end
