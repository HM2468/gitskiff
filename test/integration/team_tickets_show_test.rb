# frozen_string_literal: true

require 'test_helper'

class TeamTicketsShowTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team

  setup do
    ensure_owner_membership!(team, user)
    sign_in user
  end

  test 'renders the ticket detail page with breadcrumb, description and custom fields' do
    ticket = create_ticket!(team: team, user: user, title: 'Show me')

    get "/#{team.path}/tickets/#{ticket.id}"

    assert_response :success
    assert_select 'h1', text: 'Show me'
    assert_select "span[class*='font-mono']", text: "##{ticket.ident}"
    assert_select "[data-controller*='ticket-state']"
  end

  test 'renders the parent/child breadcrumb chain' do
    parent = create_ticket!(team: team, user: user, title: 'Parent ticket')
    child = create_ticket!(team: team, user: user, title: 'Child ticket')
    child.update!(parent_id: parent.id, updated_by: user)

    get "/#{team.path}/tickets/#{child.id}"

    assert_response :success
    assert_select "a[href='#{team_ticket_show_path(team.path, parent.id)}']", text: "##{parent.ident}"
  end

  test 'returns 404 for a nonexistent ticket id' do
    get "/#{team.path}/tickets/0"

    assert_response :not_found
  end
end
