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

  test 'tickets page links to the full new-ticket page without rendering a dialog' do
    get "/#{team.path}/home/tickets"
    assert_response :success
    assert_select "a[href='/#{team.path}/tickets/new']", text: /New ticket|新建工单/
    assert_select 'dialog[data-ticket-form-target="dialog"]', count: 0
    assert_select 'main[data-controller~="ticket-form"]', count: 0
  end

  test 'header shows the new-ticket page link in a team namespace' do
    get "/#{team.path}/home/tickets"
    assert_response :success

    assert_select '#gs-header' do
      assert_select "a[href='/#{team.path}/tickets/new']", text: /New ticket|新建工单/
    end
  end

  test 'header hides new ticket in a user namespace' do
    get "/#{user.username}/home/tickets"
    assert_response :success

    assert_select '#gs-header' do
      assert_select "a[href$='/tickets/new']", count: 0
    end
  end

  test 'header hides new ticket outside a namespace' do
    get new_repo_path
    assert_response :success

    assert_select '#gs-header' do
      assert_select "a[href$='/tickets/new']", count: 0
    end
  end

  test 'new-ticket HTML page uses the team layout and full-page form' do
    get "/#{team.path}/tickets/new", params: { parent_id: 123 }
    assert_response :success

    assert_select 'aside.w-24'
    assert_select 'aside.w-64'
    assert_select 'main[data-controller~="ticket-form"]' do
      assert_select "form[action='/#{team.path}/tickets'][method='post']"
      assert_select 'section.flex-1 input.form-input-borderless[name="ticket[title]"]'
      assert_select 'section.flex-1 button[type="submit"][data-ticket-form-target="submitBtn"]'
      assert_select 'aside[class*="lg:w-80"] [data-ticket-form-target="typeLabel"]'
      assert_select 'aside[class*="lg:w-80"] [data-ticket-form-target="fields"]'
      assert_select 'aside[class*="lg:w-80"] button[type="submit"]', count: 0
      assert_select "input[name='ticket[parent_id]'][value='123']"
      assert_select "a[href='/#{team.path}/home/tickets']", text: /Cancel|取消/
      assert_select 'dialog', count: 0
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
    assert meta['fields'].none? { |f| [ 'cf_title', 'cf_description' ].include?(f['field_key']) }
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

    post "/#{team.path}/tickets", params: {
      ticket: { title: 'from page', description: 'body', field_set_id: fs.id, assignee_id: user.id },
      ticket_field_values: { deadline.id.to_s => '2026-12-31' }
    }, as: :json

    assert_response :success
    ticket = created_ticket(JSON.parse(response.body)['url'])
    assert_equal 'from page', ticket.title
    assert_equal user.id, ticket.assignee_id
    assert ticket.ticket_field_values.find_by(field_id: deadline.id)&.value_dt.present?
  end

  test 'HTML ticket creation redirects to the new ticket page' do
    fs = issue_field_set(team)

    post "/#{team.path}/tickets", params: {
      ticket: { title: 'from full page', description: 'body', field_set_id: fs.id },
      ticket_field_values: { deadline_field(fs).id.to_s => '2026-12-31' }
    }

    assert_response :redirect
    assert_equal 'from full page', created_ticket(URI(response.location).path).title
  end

  test 'returns validation errors as json' do
    fs = issue_field_set(team)

    post "/#{team.path}/tickets", params: {
      ticket: { title: '', field_set_id: fs.id }
    }, as: :json

    assert_response :unprocessable_entity
    assert_equal 'Title cannot be blank', JSON.parse(response.body)['error']
  end

  private

  # The fixture team is shared with other lanes, so the new ticket is found
  # from the URL the endpoint returns, never from counts or the newest row
  def created_ticket(path)
    id = path.to_s[%r{\A/#{Regexp.escape(team.path)}/tickets/(\d+)\z}, 1]
    assert id, "not a ticket page: #{path.inspect}"
    team.tickets.find(id)
  end
end
