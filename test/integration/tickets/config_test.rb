# frozen_string_literal: true

require_relative '../../test_helper'

class TicketConfigurationIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-ticket-config') }

  def test_custom_state_and_priority_sets_and_saved_ticket_view
    issue_type = team.ticket_types.find_by!(type_name: 'issue')
    ticket = IntegrationTests::Fixtures.ticket(team:, user: administrator, type_name: 'issue')
    original_state_id = ticket.state_id

    states = TicketAttributes::STATE_PHASES.map do |phase|
      { title: "itest #{phase}", phase:, color: '#8C92A4', icon: 'state-open' }
    end.each_with_index.to_h { |state, index| [ index.to_s, state ] }
    state_service = TicketStates::SettingsService.new(
      team, administrator,
      ActionController::Parameters.new(preset_name: "itest states #{SecureRandom.hex(3)}", states:)
    )
    custom_states = state_service.create!
    TicketTypes::SettingsService.new(
      team, administrator, ActionController::Parameters.new(ticket_state_set_id: custom_states.id)
    ).update!(issue_type.id)

    assert_equal original_state_id, ticket.reload.state_id,
                 'switching a ticket type to another state set must preserve saved ticket state ids'

    priority_rows = [
      { name: 'itest low', color: '#336699' },
      { name: 'itest high', color: '#993366' }
    ].each_with_index.to_h { |priority, index| [ index.to_s, priority ] }
    priorities = TicketPriorities::SettingsService.new(
      team, administrator,
      ActionController::Parameters.new(preset_name: "itest priorities #{SecureRandom.hex(3)}", priorities: priority_rows)
    )
    priorities.create!
    assert_equal team.ticket_priority_sets.custom.order(:id).last.id, team.reload.ticket_priority_set_id
    assert_equal [ 'itest low', 'itest high' ], team.effective_priorities.map(&:name)

    view_service = TicketViews::CreateService.new(team, administrator, 'TicketView', 'ticket')
    view_service.skip_sync = true
    view = view_service.call(
      title: "itest saved view #{SecureRandom.hex(3)}", visibility: 'private', type_category: 0,
      display_type: TicketView::LIST, mode: TicketView::TREE,
      sort_field: 'created_at', sort_direction: TicketView::DESC,
      filter_conditions: [ { property: TicketViewCondition::TICKET_CREATED_BY_ME } ]
    ).payload
    assert view.persisted?

    original_title = view.title
    update_service = TicketViews::UpdateService.new(team, administrator, 'ticket', view)
    update_service.skip_sync = true
    update_service.call(title: "#{original_title} edited", type_category: 0)
    assert_equal "#{original_title} edited", view.reload.title
  end
end
