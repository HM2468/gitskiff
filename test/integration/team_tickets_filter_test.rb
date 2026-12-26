# frozen_string_literal: true

require 'test_helper'

class TeamTicketsFilterTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team

  setup do
    ensure_owner_membership!(team, user)
    sign_in user
  end

  test 'renders ticket type assignee priority state and title filters' do
    get "/#{team.path}/tickets"

    assert_response :success
    assert_select '[data-testid="ticket-filters"]'
    assert_select '[data-testid="ticket-type-filter"]'
    assert_select '[data-controller="dropdown"] .dropdown-menu i.ri-issues-line'
    assert_select '[data-testid="assignee-filter"]'
    assert_select '[data-testid="priority-filter"]'
    assert_select '[data-testid="state-filter"]'
    assert_select 'form[data-testid="ticket-title-search"] input[name="q"]'
    assert_select 'a', text: /All assignees|全部负责人/
  end

  test 'combines ticket type assignee priority state and title search filters' do
    type = issue_field_set(team)
    priority = type.ticket_priorities.where.not(level: 0).first || type.ticket_priorities.first
    state = type.ticket_states.first
    matching = create_ticket!(team:, user:, field_set: type, title: 'Unique payment reconciliation')
    create_ticket!(team:, user:, field_set: type, title: 'Unrelated ticket')
    matching.update_columns(assignee_id: user.id, priority_id: priority.level, state_id: state.id, updated_by_id: user.id)

    get "/#{team.path}/tickets", params: {
      ticket_type_id: type.id,
      assignee_id: user.id,
      priority: "#{type.ticket_priority_set_id}:#{priority.level}",
      state_id: state.id,
      q: 'payment reconciliation'
    }

    assert_response :success
    assert_select '[data-testid="clear-ticket-type-filter"] i.ri-close-line'
    assert_select '[data-controller="dropdown"] .dropdown-menu a.dropdown-item.selected i.ri-issues-line'
    assert_select '[data-testid="clear-assignee-filter"] i.ri-close-line'
    assert_select '[data-testid="clear-priority-filter"] i.ri-close-line'
    assert_select '[data-testid="clear-state-filter"] i.ri-close-line'
    assert_select '[data-testid="clear-title-search"] i.ri-close-line'
    assert_select 'tbody tr', text: /Unique payment reconciliation/
    assert_select 'tbody tr', text: /Unrelated ticket/, count: 0
  end

  test 'lists values from every priority and state set used by team ticket types' do
    options = Tickets::DashboardFilterOptionsService.new(team, user).call
    type = issue_field_set(team)

    assert_includes options[:ticket_types].map { |item| item[:id] }, type.id
    assert_includes options[:priority_sets].map { |set| set[:id] }, type.ticket_priority_set_id
    assert_includes options[:state_sets].map { |set| set[:id] }, type.ticket_state_set_id
    assert options[:priority_sets].find { |set| set[:id] == type.ticket_priority_set_id }[:values].any?
    assert options[:state_sets].find { |set| set[:id] == type.ticket_state_set_id }[:values].any?
  end
end
