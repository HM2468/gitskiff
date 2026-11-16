# frozen_string_literal: true

require_relative '../../../test_helper'

# Team sprints: /teams/{team_namespace}/sprints[/{id}]. The board is built
# just-in-time through the API under test (create / update / delete) plus the
# team web lifecycle routes (start / complete — status is never submitted
# directly); see docs/integration_test_plan.md §5.
class SprintsIntegrationTest < IntegrationTests::TestCase
  LIST = '/teams/{team_namespace}/sprints'
  SHOW = '/teams/{team_namespace}/sprints/{id}'

  def base = "/teams/#{team_path}"

  teardown :cleanup_board_sprints

  # --- board ---------------------------------------------------------------

  # Creates a sprint through the API under test and remembers it for the
  # teardown cleanup.
  def board_create(**attrs)
    resp = api_post("#{base}/sprints", { title: "itest-#{SecureRandom.hex(4)}" }.merge(attrs))
    assert_status 201, resp
    (@board_sprint_ids ||= []) << resp.json['id']
    resp.json
  end

  # Three sprints in three statuses: completed, active and planned. The
  # active one is completed again at the end of the case that needs it (only
  # one sprint per team runs at a time, so no active sprint may outlive its
  # case); teardown deletes every board sprint, so no case ever sees
  # another case's sprints.
  def sprint_board
    @sprint_board ||= begin
      completed = board_create(title: 'itest-sprints-completed', start_date: '2031-01-05', end_date: '2031-01-18')
      active    = board_create(title: 'itest-sprints-active',    start_date: '2031-02-05', end_date: '2031-02-18')
      planned   = board_create(title: 'itest-sprints-planned',   start_date: '2031-03-05', end_date: '2031-03-18')

      with_team_authority do
        post "/#{team_path}/sprints/#{completed['id']}/start"
        post "/#{team_path}/sprints/#{completed['id']}/complete"
        post "/#{team_path}/sprints/#{active['id']}/start"
      end
      { completed:, active:, planned: }
    end
  end

  def complete_active_sprint
    return if @sprint_board.nil?

    with_team_authority { post "/#{team_path}/sprints/#{@sprint_board[:active]['id']}/complete" }
  end

  # The lifecycle routes are team web routes; drive them signed in as the
  # team owner, then sign out so later API calls stay token-only.
  def with_team_authority
    sign_in alice
    yield
    sign_out :user
  end

  def cleanup_board_sprints
    (@board_sprint_ids || []).each { |id| api_delete("#{base}/sprints/#{id}") }
  end

  # The list row of one board sprint (statuses change after creation, so the
  # row is re-read instead of reusing the create response)
  def a_sprint
    @a_sprint ||= begin
      board = sprint_board
      resp = api_get("#{base}/sprints", per_page: 100)
      assert_status 200, resp
      resp.json.find { |s| s['id'] == board[:planned]['id'] } ||
        flunk('the planned board sprint is not listed')
    end
  end

  # Creates a sprint, yields it and always deletes it again
  def with_sprint(**attrs)
    resp = api_post("#{base}/sprints", { title: "itest-#{SecureRandom.hex(4)}" }.merge(attrs))
    assert_status 201, resp
    sprint = resp.json
    yield sprint, resp
  ensure
    api_delete("#{base}/sprints/#{sprint['id']}") if sprint
  end

  # --- reads ----------------------------------------------------------------

  def test_list_orders_active_planned_completed
    sprint_board
    complete_active_sprint
    resp = api_get("#{base}/sprints", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, LIST

    ranks = resp.json.map { |s| %w[active planned completed].index(s['status']) }
    assert_equal ranks.sort, ranks
    assert_operator resp.json.count { |s| s['status'] == 'active' }, :<=, 1
  end

  def test_list_filters_by_status
    board = sprint_board
    expected = { 'completed' => board[:completed]['id'], 'active' => board[:active]['id'],
                 'planned' => board[:planned]['id'] }
    expected.each do |status, id|
      resp = api_get("#{base}/sprints", status:, per_page: 100)
      assert_status 200, resp
      assert(resp.json.all? { |s| s['status'] == status }, "status=#{status}")
      assert_equal [id], resp.json.map { |s| s['id'] }, "status=#{status}"
    end
  end

  def test_list_rejects_invalid_status
    sprint_board
    resp = api_get("#{base}/sprints", status: 'bogus')
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'status')
    assert_matches_spec resp, :get, LIST
  end

  def test_show_matches_list_row
    resp = api_get("#{base}/sprints/#{a_sprint['id']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW
    assert_equal a_sprint, resp.json.except('ticket_count', 'completed_ticket_count')
    assert_operator resp.json['completed_ticket_count'], :<=, resp.json['ticket_count']
  end

  def test_show_unknown_sprint
    sprint_board
    resp = api_get("#{base}/sprints/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, SHOW
  end

  def test_endpoints_require_valid_token
    { "#{base}/sprints" => LIST, "#{base}/sprints/1" => SHOW }.each do |path, template|
      resp = api_get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, template
    end
  end

  def test_unknown_team_answers_not_found
    sprint_board
    assert_error api_get('/teams/no-such-team-itest/sprints'), 404, 'not_found'
    assert_error api_get("/teams/#{foreign_team.path}/sprints"), 404, 'not_found'
  end

  # --- writes -----------------------------------------------------------------

  def test_create_update_and_delete_sprint
    with_sprint(description: 'created by itest', start_date: '2031-01-05', end_date: '2031-01-18') do |sprint, created|
      assert_matches_spec created, :post, LIST
      assert_equal "#{sprint['id']}", created.header('location').to_s.split('/').last
      assert_equal %w[planned 2031-01-05 2031-01-18 0],
                   [ sprint['status'], sprint['start_date'], sprint['end_date'], sprint['ticket_count'].to_s ]

      url = "#{base}/sprints/#{sprint['id']}"
      patched = api_patch(url, { title: "#{sprint['title']}-edited", end_date: nil })
      assert_status 200, patched
      assert_matches_spec patched, :patch, SHOW
      assert_equal "#{sprint['title']}-edited", patched.json['title']
      assert_nil patched.json['end_date']
      assert_equal 'created by itest', patched.json['description'], 'keys not sent stay unchanged'

      deleted = api_delete(url)
      assert_equal 204, deleted.status
      assert_error api_get(url), 404, 'not_found'
    end
  end

  def test_create_sprint_validation
    [
      [ {}, 'title' ],
      [ { title: "itest-bad-#{SecureRandom.hex(3)}", start_date: 'soon' }, 'start_date' ]
    ].each do |body, key|
      resp = api_post("#{base}/sprints", body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', key), "details.#{key}"
      assert_matches_spec resp, :post, LIST
    end

    resp = api_post("#{base}/sprints", { title: "itest-bad-#{SecureRandom.hex(3)}",
                                         start_date: '2031-02-10', end_date: '2031-02-01' })
    assert_error resp, 422, 'validation_failed'
  end

  def test_update_sprint_validation
    with_sprint do |sprint|
      url = "#{base}/sprints/#{sprint['id']}"
      assert_error api_patch(url, { title: '' }), 422, 'validation_failed'
      assert_error api_patch(url, { end_date: 'later' }), 422, 'validation_failed'
      assert_error api_patch("#{base}/sprints/999999999", { title: 'x' }), 404, 'not_found'
    end
  end

  # end_date changes cascade to the sprint-managed due dates of sprint tickets
  def test_end_date_changes_cascade_to_sprint_tickets
    type = api_get("#{base}/ticket_types").json.find { |t| t['type_name'] != 'repo_issue' } ||
           flunk("#{team_path} needs a team ticket type")
    ticket = nil
    with_sprint(start_date: '2032-01-05', end_date: '2032-01-18') do |sprint|
      created = api_post("#{base}/tickets", { title: "itest cascade #{SecureRandom.hex(3)}", ticket_type_id: type['id'] })
      assert_status 201, created
      ticket = created.json

      # joining the sprint syncs the due date to its end date
      assert_status 200, api_patch("#{base}/tickets/#{ticket['ident']}", { sprint_id: sprint['id'] })
      assert_equal Date.new(2032, 1, 18), managed_deadline_of(ticket).to_date

      # a new end date re-syncs every sprint ticket
      patched = api_patch("#{base}/sprints/#{sprint['id']}", { end_date: '2032-02-28' })
      assert_status 200, patched
      assert_matches_spec patched, :patch, SHOW
      assert_equal Date.new(2032, 2, 28), managed_deadline_of(ticket).to_date

      # clearing the end date leaves the due date untouched
      cleared = api_patch("#{base}/sprints/#{sprint['id']}", { end_date: nil })
      assert_status 200, cleared
      assert_nil cleared.json['end_date']
      assert_equal Date.new(2032, 2, 28), managed_deadline_of(ticket).to_date
    ensure
      api_delete("#{base}/tickets/#{ticket['ident']}") if ticket
    end
  end

  private

  def managed_deadline_of(api_ticket)
    demo_team.tickets.find(api_ticket['id']).field_value_for(Ticket::DEADLINE_FIELD_KEY)&.value_dt
  end
end
