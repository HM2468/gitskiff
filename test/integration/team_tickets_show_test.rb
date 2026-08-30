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

  test 'renders the inline edit controls for a user who can modify the ticket' do
    ticket = create_ticket!(team: team, user: user, title: 'Editable')

    get "/#{team.path}/tickets/#{ticket.id}"

    assert_response :success
    assert_select "[data-controller*='ticket-edit']"
    assert_select "[data-action='click->ticket-edit#editTitle']"
    assert_select "[data-action='click->ticket-edit#editDescription']"
    assert_select "input[name='ticket[title]'][value='Editable']"
  end

  test 'syntax highlights fenced code in the ticket description' do
    ticket = create_ticket!(team: team, user: user, title: 'Highlighted code')
    ticket.update!(description: "```ruby\nclass Ticket\nend\n```", updated_by: user)

    get "/#{team.path}/tickets/#{ticket.id}"

    assert_response :success
    assert_select '.markdown-code-block .k', text: 'class'
    assert_select '.markdown-code-block .nc', text: 'Ticket'
  end

  test 'updates title, description and a custom field value through the update endpoint' do
    fs = issue_field_set(team)
    deadline = deadline_field(fs)
    ticket = create_ticket!(team: team, user: user, title: 'Before edit', field_set: fs)

    put "/#{team.path}/tickets/#{ticket.id}", params: {
      ticket: { title: 'After edit', description: 'new body' },
      ticket_field_values: { deadline.id.to_s => '2027-01-15' }
    }, as: :json

    assert_response :success
    ticket.reload
    assert_equal 'After edit', ticket.title
    assert_equal 'new body', ticket.description
    assert_equal Date.new(2027, 1, 15), ticket.field_value_for('cf_deadline').value_dt.to_date
  end
end
