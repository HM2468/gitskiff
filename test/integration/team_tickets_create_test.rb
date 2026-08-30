# frozen_string_literal: true

require 'test_helper'

class TeamTicketsCreateTest < ActionDispatch::IntegrationTest
  include TicketCrudFixtures
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = true

  def user = @user ||= fixture_user
  def team = @team ||= fixture_team

  setup do
    ensure_owner_membership!(team, user)
    sign_in user
  end

  test 'tickets page renders the shared new-ticket dialog skeleton' do
    get "/#{team.path}/dashboard/tickets"
    assert_response :success
    assert_select 'dialog[data-ticket-form-target="dialog"]'
    assert_select 'button[data-action="ticket-form#open"]'
    assert_select 'main[data-ticket-form-meta-url-value]'
  end

  test 'header new-ticket action uses the current team without a namespace picker' do
    get "/#{team.path}/dashboard/tickets"
    assert_response :success

    assert_select '#gs-header[data-controller~="ticket-form"]' do
      assert_select 'button[data-action="ticket-form#open"]', text: /New ticket|新建工单/
      assert_select 'dialog[data-ticket-form-target="dialog"]', count: 1
      assert_select '[data-ticket-form-target="namespaceLabel"]', count: 0
      assert_select "[data-ticket-form-meta-url-value='/#{team.path}/tickets/new']"
      assert_select "[data-ticket-form-url-value='/#{team.path}/tickets']"
    end
  end

  test 'header new-ticket dialog on a user namespace lists teams but not the user namespace' do
    get "/#{user.username}/dashboard/tickets"
    assert_response :success

    assert_select '#gs-header[data-controller~="ticket-form"]' do
      assert_select '[data-ticket-form-target="namespaceLabel"]', text: team.name
      assert_select "button[data-namespace-path='#{team.complete_path.presence || team.path}']"
      assert_select "button[data-namespace-path='#{user.username}']", count: 0
    end
  end

  test 'header new-ticket dialog outside a namespace also requires a team selection' do
    get new_repo_path
    assert_response :success

    assert_select '#gs-header[data-controller~="ticket-form"]' do
      assert_select '[data-ticket-form-target="namespaceLabel"]', text: team.name
      assert_select "button[data-namespace-path='#{team.complete_path.presence || team.path}']"
    end
  end

  test 'form meta endpoint returns types, default issue fields and members' do
    get "/#{team.path}/tickets/new", as: :json
    assert_response :success

    meta = JSON.parse(response.body)
    issue = team.ticket_types.where(visible: true).find_by(type_name: 'issue')
    assert_equal issue.id, meta['selected_field_set_id']
    assert meta['types'].any? { |t| t['type_name'] == 'issue' }
    assert meta['fields'].any? { |f| f['field_key'] == 'cf_deadline' }
    assert meta['fields'].none? { |f| ['cf_title', 'cf_description'].include?(f['field_key']) }
    assert meta['members'].any? { |m| m['id'] == user.id }
  end

  test 'form meta fields follow the requested ticket type' do
    bug = team.ticket_types.where(visible: true).find_by(type_name: 'bug')

    get "/#{team.path}/tickets/new", params: { field_set_id: bug.id }, as: :json
    assert_response :success

    meta = JSON.parse(response.body)
    assert_equal bug.id, meta['selected_field_set_id']
    keys = meta['fields'].map { |f| f['field_key'] }
    assert_includes keys, 'cf_branch'
    assert_not_includes keys, 'cf_top_level' # removed field
  end

  test 'creates a ticket through the endpoint with dynamic field values' do
    fs = issue_field_set(team)
    deadline = deadline_field(fs)

    assert_difference -> { team.tickets.count }, 1 do
      post "/#{team.path}/tickets", params: {
        ticket: { title: 'from dialog', description: 'body', field_set_id: fs.id, assignee_id: user.id },
        ticket_field_values: { deadline.id.to_s => '2026-12-31' }
      }, as: :json
    end

    assert_response :success
    ticket = team.tickets.order(:id).last
    assert_equal 'from dialog', ticket.title
    assert_equal user.id, ticket.assignee_id
    assert ticket.ticket_field_values.find_by(field_id: deadline.id)&.value_dt.present?
  end

  test 'returns validation errors as json' do
    fs = issue_field_set(team)

    post "/#{team.path}/tickets", params: {
      ticket: { title: '', field_set_id: fs.id }
    }, as: :json

    assert_response :unprocessable_entity
    assert_equal 'Title cannot be blank', JSON.parse(response.body)['error']
  end
end
