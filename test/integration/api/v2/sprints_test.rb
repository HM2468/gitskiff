# frozen_string_literal: true

require_relative 'e2e_helper'

# Team sprints: /teams/{team_namespace}/sprints[/{id}].
# Fixture: team_path (API_E2E_TEAM); the token needs the team:read scope
# (team:write for the write tests). Write tests create their own `e2e-`
# sprint and delete it again.
class SprintsE2ETest < ApiE2E::TestCase
  LIST = '/teams/{team_namespace}/sprints'
  SHOW = '/teams/{team_namespace}/sprints/{id}'

  def base = "/teams/#{team_path}"

  def sprints
    self.class.cache[:sprints] ||= begin
      resp = get("#{base}/sprints", per_page: 100)
      skip_if_insufficient_scope(resp)
      assert_status 200, resp
      resp.json
    end
  end

  def a_sprint = sprints.first || skip("#{team_path} has no sprints")

  # Creates an e2e sprint, yields it and always deletes it again
  def with_sprint(**attrs)
    resp = post("#{base}/sprints", { title: "e2e-#{Time.now.to_i}-#{rand(1000)}" }.merge(attrs))
    assert_status 201, resp
    sprint = resp.json
    yield sprint, resp
  ensure
    delete("#{base}/sprints/#{sprint['id']}") if sprint
  end

  # --- reads -------------------------------------------------------------

  def test_list_orders_active_planned_completed
    resp = get("#{base}/sprints", per_page: 100)
    skip_if_insufficient_scope(resp)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, LIST

    ranks = resp.json.map { |s| %w[active planned completed].index(s['status']) }
    assert_equal ranks.sort, ranks
    assert_operator resp.json.count { |s| s['status'] == 'active' }, :<=, 1
  end

  def test_list_filters_by_status
    sprints
    %w[active planned completed].each do |status|
      resp = get("#{base}/sprints", status:, per_page: 100)
      assert_status 200, resp
      assert(resp.json.all? { |s| s['status'] == status }, "status=#{status}")
      assert_equal sprints.count { |s| s['status'] == status }, resp.json.size
    end
  end

  def test_list_rejects_invalid_status
    sprints
    resp = get("#{base}/sprints", status: 'bogus')
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'status')
    assert_matches_spec resp, :get, LIST
  end

  def test_show_matches_list_row
    resp = get("#{base}/sprints/#{a_sprint['id']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW
    assert_equal a_sprint, resp.json.except('ticket_count', 'completed_ticket_count')
    assert_operator resp.json['completed_ticket_count'], :<=, resp.json['ticket_count']
  end

  def test_show_unknown_sprint
    sprints
    resp = get("#{base}/sprints/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, SHOW
  end

  def test_endpoints_require_valid_token
    { "#{base}/sprints" => LIST, "#{base}/sprints/1" => SHOW }.each do |path, template|
      resp = get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, template
    end
  end

  def test_unknown_team_answers_not_found
    sprints
    assert_error get('/teams/no-such-team-e2e/sprints'), 404, 'not_found'
    foreign = ENV['API_E2E_FOREIGN_TEAM'] or skip('API_E2E_FOREIGN_TEAM not set')
    assert_error get("/teams/#{foreign}/sprints"), 404, 'not_found'
  end

  # --- writes ------------------------------------------------------------

  def test_create_update_and_delete_sprint
    with_sprint(description: 'created by e2e', start_date: '2031-01-05', end_date: '2031-01-18') do |sprint, created|
      assert_matches_spec created, :post, LIST
      assert_equal "#{sprint['id']}", created.header('location').to_s.split('/').last
      assert_equal %w[planned 2031-01-05 2031-01-18 0],
                   [ sprint['status'], sprint['start_date'], sprint['end_date'], sprint['ticket_count'].to_s ]

      url = "#{base}/sprints/#{sprint['id']}"
      patched = patch(url, { title: "#{sprint['title']}-edited", end_date: nil })
      assert_status 200, patched
      assert_matches_spec patched, :patch, SHOW
      assert_equal "#{sprint['title']}-edited", patched.json['title']
      assert_nil patched.json['end_date']
      assert_equal 'created by e2e', patched.json['description'], 'keys not sent stay unchanged'

      deleted = delete(url)
      assert_equal 204, deleted.status
      assert_error get(url), 404, 'not_found'
    end
  end

  def test_create_sprint_validation
    [
      [ {}, 'title' ],
      [ { title: "e2e-bad-#{rand(1000)}", start_date: 'soon' }, 'start_date' ]
    ].each do |body, key|
      resp = post("#{base}/sprints", body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', key), "details.#{key}"
      assert_matches_spec resp, :post, LIST
    end

    resp = post("#{base}/sprints", { title: "e2e-bad-#{rand(1000)}", start_date: '2031-02-10', end_date: '2031-02-01' })
    assert_error resp, 422, 'validation_failed'
  end

  def test_update_sprint_validation
    with_sprint do |sprint|
      url = "#{base}/sprints/#{sprint['id']}"
      assert_error patch(url, { title: '' }), 422, 'validation_failed'
      assert_error patch(url, { end_date: 'later' }), 422, 'validation_failed'
      assert_error patch("#{base}/sprints/999999999", { title: 'x' }), 404, 'not_found'
    end
  end
end
