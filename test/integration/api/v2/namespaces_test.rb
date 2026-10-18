# frozen_string_literal: true

require_relative 'e2e_helper'

# GET /namespaces, /namespaces/{namespace_path}, GET|POST /namespaces/{namespace_path}/repos.
# Fixtures: user_path (API_E2E_USER) and team_path (API_E2E_TEAM, a team the
# user belongs to that owns repos). Optional: API_E2E_OTHER_USER,
# API_E2E_FOREIGN_TEAM (a team the user is not a member of).
# Repo creation is covered by sandbox_repo (created once, then reused); the
# other POST tests are rejected before anything is created.
class NamespacesE2ETest < ApiE2E::TestCase
  MISSING = 'no-such-namespace-e2e'
  SHOW  = '/namespaces/{namespace_path}'
  REPOS = '/namespaces/{namespace_path}/repos'

  # --- GET /namespaces --------------------------------------------------

  def test_index_lists_own_namespace_first_then_teams_with_role
    resp = get('/namespaces')
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, '/namespaces'

    first, *teams = resp.json
    assert_equal({ 'kind' => 'user', 'path' => user_path, 'role' => nil }, first.slice('kind', 'path', 'role'))
    assert_includes teams.map { |n| n['path'] }, team_path
    teams.each do |ns|
      assert_equal 'team', ns['kind']
      refute_nil ns.dig('role', 'ident'), "team #{ns['path']} must carry the role"
      refute_nil ns.dig('role', 'name')
    end
    assert_equal teams.map { |n| n['path'] }.sort, teams.map { |n| n['path'] }, 'teams are ordered by path'
  end

  def test_index_filters_by_kind
    users = get('/namespaces', kind: 'user')
    assert_status 200, users
    assert_equal [ user_path ], users.json.map { |n| n['path'] }

    teams = get('/namespaces', kind: 'team')
    assert_status 200, teams
    assert_matches_spec teams, :get, '/namespaces'
    assert(teams.json.all? { |n| n['kind'] == 'team' })
    assert_includes teams.json.map { |n| n['path'] }, team_path
  end

  def test_index_paginates
    first = get('/namespaces', per_page: 1)
    assert_status 200, first
    assert_equal 1, first.json.size
    assert_equal user_path, first.json.first['path']
    assert_includes first.header('link').to_s, 'rel="next"'

    second = get('/namespaces', per_page: 1, page: 2)
    assert_status 200, second
    assert_equal 1, second.json.size
    assert_equal 'team', second.json.first['kind']
    assert_includes second.header('link').to_s, 'rel="prev"'
  end

  def test_index_rejects_unknown_kind
    resp = get('/namespaces', kind: 'group')
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'kind')
    assert_matches_spec resp, :get, '/namespaces'
  end

  def test_index_requires_valid_token
    resp = get('/namespaces', token: 'gsk_invalid')
    assert_error resp, 401, 'unauthorized'
    assert_matches_spec resp, :get, '/namespaces'

    assert_error get('/namespaces', token: nil), 401, 'unauthorized'
  end

  # --- GET /namespaces/{namespace_path} ----------------------------------

  def test_show_user_namespace
    resp = get("/namespaces/#{user_path}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW
    assert_equal({ 'kind' => 'user', 'path' => user_path, 'role' => nil }, resp.json.slice('kind', 'path', 'role'))
    assert_nil resp.json['description']
    assert_nil resp.json['members_count']
  end

  def test_show_team_namespace_with_detail
    listed = get('/namespaces', kind: 'team').json.find { |n| n['path'] == team_path }

    resp = get("/namespaces/#{team_path}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW
    assert_equal 'team', resp.json['kind']
    assert_operator resp.json['members_count'], :>=, 1
    assert resp.json.key?('description')
    assert_equal listed['role'], resp.json['role']
    assert resp.json['web_url'].end_with?("/#{team_path}"), resp.json['web_url']
  end

  def test_show_is_case_insensitive
    [ user_path, team_path ].each do |path|
      resp = get("/namespaces/#{path.upcase}")
      assert_status 200, resp
      assert_equal path, resp.json['path']
    end
  end

  def test_show_other_user_namespace
    other = ENV['API_E2E_OTHER_USER'] or skip('API_E2E_OTHER_USER not set')

    resp = get("/namespaces/#{other}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW
    assert_equal 'user', resp.json['kind']
    assert_nil resp.json['role']
  end

  def test_show_hides_missing_namespace
    resp = get("/namespaces/#{MISSING}")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, SHOW
  end

  def test_show_hides_foreign_team
    foreign = ENV['API_E2E_FOREIGN_TEAM'] or skip('API_E2E_FOREIGN_TEAM not set')

    assert_error get("/namespaces/#{foreign}"), 404, 'not_found'
  end

  # --- GET /namespaces/{namespace_path}/repos ----------------------------

  def test_repos_of_user_namespace_sorted_by_name
    resp = get("/namespaces/#{user_path}/repos")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, REPOS

    refute_empty resp.json
    resp.json.each do |repo|
      assert_equal({ 'kind' => 'user', 'path' => user_path }, repo['namespace'].slice('kind', 'path'))
      assert repo['path'].start_with?("#{user_path}/"), repo['path']
    end
    names = resp.json.map { |r| r['name'].downcase }
    assert_equal names.sort, names
  end

  def test_repos_of_team_namespace
    resp = get("/namespaces/#{team_path}/repos")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, REPOS

    refute_empty resp.json
    resp.json.each do |repo|
      assert_equal({ 'kind' => 'team', 'path' => team_path }, repo['namespace'].slice('kind', 'path'))
    end
  end

  def test_repos_paginate
    total = get("/namespaces/#{team_path}/repos").header('x-total-count').to_i
    skip 'needs at least 2 repos' if total < 2

    resp = get("/namespaces/#{team_path}/repos", per_page: 1, page: 2)
    assert_status 200, resp
    assert_equal 1, resp.json.size
    assert_equal total.to_s, resp.header('x-total-pages')
  end

  def test_repos_visibility_filter
    all = get("/namespaces/#{team_path}/repos", per_page: 100)
    priv = get("/namespaces/#{team_path}/repos", visibility: 'private', per_page: 100)
    pub = get("/namespaces/#{team_path}/repos", visibility: 'public', per_page: 100)
    [ all, priv, pub ].each { |r| assert_status 200, r }

    assert(priv.json.all? { |r| r['private'] })
    assert(pub.json.none? { |r| r['private'] })
    assert_equal all.header('x-total-count').to_i,
                 priv.header('x-total-count').to_i + pub.header('x-total-count').to_i
  end

  def test_repos_sort_and_direction
    path = "/namespaces/#{team_path}/repos"

    updated = get(path, sort: 'updated').json.map { |r| r['updated_at'] }
    assert_equal updated.sort.reverse, updated, 'sort=updated defaults to desc'

    created = get(path, sort: 'created', direction: 'asc').json.map { |r| r['created_at'] }
    assert_equal created.sort, created

    names = get(path, sort: 'name', direction: 'desc').json.map { |r| r['name'].downcase }
    assert_equal names.sort.reverse, names
  end

  def test_repos_search
    sample = get("/namespaces/#{team_path}/repos").json.first

    resp = get("/namespaces/#{team_path}/repos", search: sample['name'].upcase)
    assert_status 200, resp
    assert_includes resp.json.map { |r| r['id'] }, sample['id']

    resp = get("/namespaces/#{team_path}/repos", search: 'zzz-e2e-no-match')
    assert_status 200, resp
    assert_empty resp.json
    assert_equal '0', resp.header('x-total-count')
  end

  def test_repos_of_other_user_are_public_only
    other = ENV['API_E2E_OTHER_USER'] or skip('API_E2E_OTHER_USER not set')

    resp = get("/namespaces/#{other}/repos")
    assert_status 200, resp
    assert(resp.json.none? { |r| r['private'] })
  end

  def test_repos_hidden_for_missing_and_foreign_namespaces
    resp = get("/namespaces/#{MISSING}/repos")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, REPOS

    foreign = ENV['API_E2E_FOREIGN_TEAM'] or skip('API_E2E_FOREIGN_TEAM not set')
    assert_error get("/namespaces/#{foreign}/repos"), 404, 'not_found'
  end

  def test_repos_reject_invalid_enums
    { visibility: 'internal', sort: 'full_name', direction: 'up' }.each do |name, value|
      resp = get("/namespaces/#{team_path}/repos", name => value)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', name.to_s), "details must name #{name}"
      assert_matches_spec resp, :get, REPOS
    end
  end

  # --- POST /namespaces/{namespace_path}/repos (API_E2E_ALLOW_WRITE=1) ----

  def test_create_repo
    namespace_path, repo_path = sandbox_repo.split('/', 2)

    resp = get("/namespaces/#{namespace_path}/repos", search: repo_path)
    assert_status 200, resp
    repo = resp.json.find { |r| r['path'] == sandbox_repo }
    refute_nil repo, "#{sandbox_repo} is listed in its namespace"
    assert_equal namespace_path, repo.dig('namespace', 'path')

    taken = post("/namespaces/#{namespace_path}/repos", { path: repo_path })
    assert_error taken, 422, 'validation_failed'
    assert taken.json.dig('error', 'details', 'path'), taken.body
    assert_matches_spec taken, :post, REPOS
  end

  def test_create_repo_validation
    path = "/namespaces/#{team_path}/repos"
    [
      [ { name: 'no path' }, 'path' ],
      [ { path: 'e2e-invalid', visibility: 'internal' }, 'visibility' ],
      [ { path: 'e2e invalid!' }, 'path' ],
      [ { path: 'e2e-invalid.git' }, 'path' ]
    ].each do |body, key|
      resp = post(path, body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
      assert_matches_spec resp, :post, REPOS
    end
  end

  # Bodies without `path`: even a regressed permission check creates nothing
  def test_create_repo_outside_own_namespaces
    resp = post("/namespaces/#{MISSING}/repos", {})
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :post, REPOS

    other = ENV['API_E2E_OTHER_USER'] or skip('API_E2E_OTHER_USER not set')
    resp = post("/namespaces/#{other}/repos", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :post, REPOS

    foreign = ENV['API_E2E_FOREIGN_TEAM'] or return
    assert_error post("/namespaces/#{foreign}/repos", {}), 404, 'not_found'
  end

  def test_create_repo_requires_valid_token
    resp = post("/namespaces/#{team_path}/repos", {}, token: 'gsk_invalid')
    assert_error resp, 401, 'unauthorized'
    assert_matches_spec resp, :post, REPOS
  end
end
