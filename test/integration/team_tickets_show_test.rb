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
    ticket = create_ticket!(team:, user:, title: 'Show me')

    get "/#{team.path}/tickets/#{ticket.id}"

    assert_response :success
    assert_select 'h1', text: 'Show me'
    assert_select "span[class*='font-mono']", text: "##{ticket.ident}"
    assert_select "[data-controller*='ticket-state']"
  end

  test 'renders the parent/child breadcrumb chain' do
    parent = create_ticket!(team:, user:, title: 'Parent ticket')
    child = create_ticket!(team:, user:, title: 'Child ticket')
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
    ticket = create_ticket!(team:, user:, title: 'Editable')

    get "/#{team.path}/tickets/#{ticket.id}"

    assert_response :success
    assert_select "[data-controller*='ticket-edit']"
    assert_select "[data-action='click->ticket-edit#editTitle']"
    assert_select "[data-action='click->ticket-edit#editDescription']"
    assert_select "input[name='ticket[title]'][value='Editable']"
  end

  test 'syntax highlights fenced code in the ticket description' do
    ticket = create_ticket!(team:, user:, title: 'Highlighted code')
    ticket.update!(description: "```ruby\nclass Ticket\nend\n```", updated_by: user)

    get "/#{team.path}/tickets/#{ticket.id}"

    assert_response :success
    assert_select '.markdown-code-block .k', text: 'class'
    assert_select '.markdown-code-block .nc', text: 'Ticket'
  end

  test 'updates title, description and a custom field value through the update endpoint' do
    fs = issue_field_set(team)
    deadline = deadline_field(fs)
    ticket = create_ticket!(team:, user:, title: 'Before edit', field_set: fs)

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

  # -- sprint-managed due date -------------------------------------------------

  def sprint_with_end_date
    team.sprints.create!(title: "Sprint #{SecureRandom.hex(4)}",
                         start_date: Date.new(2032, 3, 9), end_date: Date.new(2032, 3, 20))
  end

  test 'renders the sprint end date read-only with a tooltip while a sprint owns it' do
    fs = issue_field_set(team)
    plan_start = fs.ticket_fields.find_by!(field_key: 'cf_plan_started_at')
    ticket = create_ticket!(team:, user:, title: 'Sprint managed', field_set: fs)
    ticket.update!(sprint: sprint_with_end_date)

    get "/#{team.path}/tickets/#{ticket.id}"

    assert_response :success
    assert_select "[data-ticket-field-field-id-value='#{deadline_field(fs).id}']", 0,
                  'the due date editor is hidden'
    assert_select "input[readonly][value='#{I18n.l(Date.new(2032, 3, 20))}']"
    assert_select '.tooltip-card', text: I18n.t('tickets.errors.deadline_managed_by_sprint')
    # other fields keep their editors
    assert_select "[data-ticket-field-field-id-value='#{plan_start.id}']"
  end

  test 'rejects a due date update while a sprint owns it' do
    fs = issue_field_set(team)
    deadline = deadline_field(fs)
    ticket = create_ticket!(team:, user:, title: 'Locked deadline', field_set: fs)
    ticket.update!(sprint: sprint_with_end_date)

    put "/#{team.path}/tickets/#{ticket.id}", params: {
      ticket_field_values: { deadline.id.to_s => '2030-01-15' }
    }, as: :json

    assert_response :unprocessable_entity
    assert_equal I18n.t('tickets.errors.deadline_managed_by_sprint'), JSON.parse(response.body)['error']
    assert_equal Date.new(2032, 3, 20), ticket.reload.field_value_for('cf_deadline').value_dt.to_date
  end

  test 'leaving the sprint through the switcher keeps the due date and re-enables edits' do
    fs = issue_field_set(team)
    deadline = deadline_field(fs)
    ticket = create_ticket!(team:, user:, title: 'Sprint switch', field_set: fs)
    ticket.update!(sprint: sprint_with_end_date)

    put "/#{team.path}/tickets/#{ticket.id}", params: { ticket: { sprint_id: '' } }, as: :json

    assert_response :success
    assert_nil ticket.reload.sprint_id
    assert_equal Date.new(2032, 3, 20), ticket.field_value_for('cf_deadline').value_dt.to_date

    put "/#{team.path}/tickets/#{ticket.id}", params: {
      ticket_field_values: { deadline.id.to_s => '2031-06-30' }
    }, as: :json

    assert_response :success
    assert_equal Date.new(2031, 6, 30), ticket.reload.field_value_for('cf_deadline').value_dt.to_date
  end
end
