# frozen_string_literal: true

require_relative '../../test_helper'

class TicketRecycleBinIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-ticket-recycle', members: { alice => TeamRole::DEVELOPER }
    )
  end

  def test_delete_restores_entire_subtree_and_hard_delete_is_permanent
    parent = IntegrationTests::Fixtures.ticket(team:, user: administrator, type_name: 'issue')
    child = IntegrationTests::Fixtures.ticket(team:, user: administrator, type_name: 'issue', parent_id: parent.id)
    grandchild = IntegrationTests::Fixtures.ticket(team:, user: administrator, type_name: 'issue', parent_id: child.id)

    sign_in administrator
    delete "/#{team.path}/tickets/#{parent.id}/recycle_bin"
    assert_response :redirect
    assert_predicate parent.reload.deleted_at, :present?
    assert_predicate child.reload.deleted_at, :present?
    assert_predicate grandchild.reload.deleted_at, :present?

    put "/#{team.path}/tickets/#{parent.id}/recover"
    assert_response :redirect
    assert_nil parent.reload.deleted_at
    assert_nil child.reload.deleted_at
    assert_nil grandchild.reload.deleted_at

    delete "/#{team.path}/tickets/#{parent.id}/recycle_bin"
    delete "/#{team.path}/tickets/#{parent.id}"
    assert_response :redirect
    assert_not Ticket.exists?(parent.id)
    assert_not Ticket.exists?(child.id)
    assert_not Ticket.exists?(grandchild.id)
  end
end
