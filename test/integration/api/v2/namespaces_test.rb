# frozen_string_literal: true

require_relative '../../../test_helper'

# GET /namespaces, /namespaces/{namespace_path}, GET|POST /namespaces/{namespace_path}/repos.
# Fixtures: the token owner is alice; the team namespace is a team of the
# class's own with alice as Developer (the repo cases compare totals across
# requests, which repo writers of other lanes would shift in the demo team);
# the "other user" namespace is bob's, and the foreign team (a team no demo
# user belongs to) is created just-in-time (docs/testing/integration_test_plan.md §5). Repos under a namespace are created just-in-time through
# IntegrationTests::Fixtures.create_repo; the POST cases write directly — the
# test database is rebuilt on every run, so there is no write gating.
class NamespacesIntegrationTest < IntegrationTests::TestCase
  MISSING = 'no-such-namespace-itest'
  SHOW  = '/namespaces/{namespace_path}'
  REPOS = '/namespaces/{namespace_path}/repos'

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-ns', members: { alice => TeamRole::DEVELOPER })
  end

  def team_path = team.path

  # Every page of GET /namespaces: alice is a member of other classes' teams
  # too, so the first page need not hold this class's one
  def all_namespaces(**params)
    (1..).each_with_object([]) do |page, rows|
      resp = api_get('/namespaces', per_page: PageSizes::PAGE_SIZE_MAX, page:, **params)
      assert_status 200, resp
      rows.concat(resp.json)
      break rows unless resp.header('link').to_s.include?('rel="next"')
    end
  end

  # Built before any request: the /namespaces cases expect it listed
  setup { team }

  # Two team repos — one private, one public — so the listing, sorting
  # and filtering assertions are never vacuous. Public team repos are
  # reserved to the team owner (RepoPolicy#open_source!), so the public one
  # is created by administrator.
  shared_fixture(:team_repos) do
    [
      IntegrationTests::Fixtures.create_repo(team, path: 'itest-ns-team'),
      IntegrationTests::Fixtures.create_repo(team, path: 'itest-ns-team-public', visibility: 'public', user: administrator)
    ]
  end

  # Two repos in alice's personal namespace, created by alice herself
  shared_fixture(:user_repos) do
    [
      IntegrationTests::Fixtures.create_repo(alice, path: 'itest-ns-alpha'),
      IntegrationTests::Fixtures.create_repo(alice, path: 'itest-ns-beta')
    ]
  end

  # bob's repos: a private one that must stay invisible to alice, and a
  # public one — created by bob, the owner of his personal namespace
  shared_fixture(:other_user_repos) do
    [
      IntegrationTests::Fixtures.create_repo(bob, path: 'itest-ns-other', user: bob),
      IntegrationTests::Fixtures.create_repo(bob, path: 'itest-ns-other-public', visibility: 'public', user: bob)
    ]
  end

  # --- GET /namespaces --------------------------------------------------

  def test_index_lists_own_namespace_first_then_teams_with_role
    resp = api_get('/namespaces')
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, '/namespaces'

    first, *teams = all_namespaces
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
    users = api_get('/namespaces', kind: 'user')
    assert_status 200, users
    assert_equal [ user_path ], users.json.map { |n| n['path'] }

    teams = api_get('/namespaces', kind: 'team')
    assert_status 200, teams
    assert_matches_spec teams, :get, '/namespaces'
    assert(teams.json.all? { |n| n['kind'] == 'team' })
    assert_includes all_namespaces(kind: 'team').map { |n| n['path'] }, team_path
  end

  def test_index_paginates
    first = api_get('/namespaces', per_page: 1)
    assert_status 200, first
    assert_equal 1, first.json.size
    assert_equal user_path, first.json.first['path']
    assert_includes first.header('link').to_s, 'rel="next"'

    second = api_get('/namespaces', per_page: 1, page: 2)
    assert_status 200, second
    assert_equal 1, second.json.size
    assert_equal 'team', second.json.first['kind']
    assert_includes second.header('link').to_s, 'rel="prev"'
  end

  def test_index_rejects_unknown_kind
    resp = api_get('/namespaces', kind: 'group')
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'kind')
    assert_matches_spec resp, :get, '/namespaces'
  end

  def test_index_requires_valid_token
    resp = api_get('/namespaces', token: 'gsk_invalid')
    assert_error resp, 401, 'unauthorized'
    assert_matches_spec resp, :get, '/namespaces'

    assert_error api_get('/namespaces', token: nil), 401, 'unauthorized'
  end

  # --- GET /namespaces/{namespace_path} ----------------------------------

  def test_show_user_namespace
    resp = api_get("/namespaces/#{user_path}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW
    assert_equal({ 'kind' => 'user', 'path' => user_path, 'role' => nil }, resp.json.slice('kind', 'path', 'role'))
    assert_nil resp.json['description']
    assert_nil resp.json['members_count']
  end

  def test_show_team_namespace_with_detail
    listed = all_namespaces(kind: 'team').find { |n| n['path'] == team_path }

    resp = api_get("/namespaces/#{team_path}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW
    assert_equal 'team', resp.json['kind']
    assert_operator resp.json['members_count'], :>=, 1
    assert resp.json.key?('description')
    assert_equal listed['role'], resp.json['role']
    assert resp.json['web_url'].end_with?("/#{team_path}"), resp.json['web_url']
  end

  # The builtin maintainer role is carried by its ident, display name and
  # repository role (the RepoMember access_levels key) — eve holds it in the
  # demo team
  def test_show_team_namespace_carries_the_builtin_maintainer_role
    resp = api_get("/namespaces/#{demo_team.path}", token: token_for(eve))
    assert_status 200, resp
    assert_equal({ 'ident' => 'maintainer', 'name' => 'Maintainer', 'repo_access_level' => 'maintainer' }, resp.json['role'])
  end

  # The contractor holds the No access tier: `none`
  def test_show_team_namespace_carries_the_contractor_no_access_tier
    contractor = IntegrationTests::Fixtures.create_user('itest-ns-contractor')
    contractors_team = IntegrationTests::Fixtures.create_team('itest-ns-forbid', members: { contractor => TeamRole::CONTRACTOR })

    resp = api_get("/namespaces/#{contractors_team.path}", token: token_for(contractor))
    assert_status 200, resp
    assert_equal({ 'ident' => 'contractor', 'name' => 'Contractor', 'repo_access_level' => 'none' }, resp.json['role'])
  end

  def test_show_is_case_insensitive
    [ user_path, team_path ].each do |path|
      resp = api_get("/namespaces/#{path.upcase}")
      assert_status 200, resp
      assert_equal path, resp.json['path']
    end
  end

  # A user namespace that is not the token owner's: bob from the base set
  def test_show_other_user_namespace
    resp = api_get("/namespaces/#{bob.username}")
    assert_status 200, resp
    assert_matches_spec resp, :get, SHOW
    assert_equal 'user', resp.json['kind']
    assert_nil resp.json['role']
  end

  def test_show_hides_missing_namespace
    resp = api_get("/namespaces/#{MISSING}")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, SHOW
  end

  def test_show_hides_foreign_team
    assert_error api_get("/namespaces/#{foreign_team.path}"), 404, 'not_found'
  end

  # --- GET /namespaces/{namespace_path}/repos ----------------------------

  def test_repos_of_user_namespace_sorted_by_name
    user_repos
    resp = api_get("/namespaces/#{user_path}/repos")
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
    team_repos
    resp = api_get("/namespaces/#{team_path}/repos")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, REPOS

    refute_empty resp.json
    resp.json.each do |repo|
      assert_equal({ 'kind' => 'team', 'path' => team_path }, repo['namespace'].slice('kind', 'path'))
    end
  end

  def test_repos_paginate
    team_repos
    total = api_get("/namespaces/#{team_path}/repos").header('x-total-count').to_i
    assert_operator total, :>=, 2, 'the board creates two team repos'

    resp = api_get("/namespaces/#{team_path}/repos", per_page: 1, page: 2)
    assert_status 200, resp
    assert_equal 1, resp.json.size
    assert_equal total.to_s, resp.header('x-total-pages')
  end

  def test_repos_visibility_filter
    team_repos
    all = api_get("/namespaces/#{team_path}/repos", per_page: 100)
    priv = api_get("/namespaces/#{team_path}/repos", visibility: 'private', per_page: 100)
    pub = api_get("/namespaces/#{team_path}/repos", visibility: 'public', per_page: 100)
    [ all, priv, pub ].each { |r| assert_status 200, r }

    assert(priv.json.all? { |r| r['private'] })
    assert(pub.json.none? { |r| r['private'] })
    assert_equal all.header('x-total-count').to_i,
                 priv.header('x-total-count').to_i + pub.header('x-total-count').to_i
  end

  def test_repos_sort_and_direction
    team_repos
    path = "/namespaces/#{team_path}/repos"

    updated = api_get(path, sort: 'updated').json.map { |r| r['updated_at'] }
    assert_equal updated.sort.reverse, updated, 'sort=updated defaults to desc'

    created = api_get(path, sort: 'created', direction: 'asc').json.map { |r| r['created_at'] }
    assert_equal created.sort, created

    names = api_get(path, sort: 'name', direction: 'desc').json.map { |r| r['name'].downcase }
    assert_equal names.sort.reverse, names
  end

  def test_repos_search
    team_repos
    sample = api_get("/namespaces/#{team_path}/repos").json.first

    resp = api_get("/namespaces/#{team_path}/repos", search: sample['name'].upcase)
    assert_status 200, resp
    assert_includes resp.json.map { |r| r['id'] }, sample['id']

    resp = api_get("/namespaces/#{team_path}/repos", search: 'zzz-itest-no-match')
    assert_status 200, resp
    assert_empty resp.json
    assert_equal '0', resp.header('x-total-count')
  end

  def test_repos_of_other_user_are_public_only
    other_user_repos

    resp = api_get("/namespaces/#{bob.username}/repos")
    assert_status 200, resp
    assert(resp.json.none? { |r| r['private'] })
  end

  def test_repos_hidden_for_missing_and_foreign_namespaces
    resp = api_get("/namespaces/#{MISSING}/repos")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, REPOS

    assert_error api_get("/namespaces/#{foreign_team.path}/repos"), 404, 'not_found'
  end

  def test_repos_reject_invalid_enums
    { visibility: 'internal', sort: 'full_name', direction: 'up' }.each do |name, value|
      resp = api_get("/namespaces/#{team_path}/repos", name => value)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', name.to_s), "details must name #{name}"
      assert_matches_spec resp, :get, REPOS
    end
  end

  # --- POST /namespaces/{namespace_path}/repos ---------------------------

  # The repo is created through the API itself (unique random path), found in
  # the listing, and the same path is then rejected as taken.
  def test_create_repo
    full_path = "#{team_path}/itest-ns-api-#{SecureRandom.hex(4)}"
    namespace_path, repo_path = full_path.split('/', 2)

    created = api_post("/namespaces/#{namespace_path}/repos", { path: repo_path, readme: true })
    assert_status 201, created
    assert_matches_spec created, :post, REPOS
    assert_equal full_path, created.json['path']

    resp = api_get("/namespaces/#{namespace_path}/repos", search: repo_path)
    assert_status 200, resp
    repo = resp.json.find { |r| r['path'] == full_path }
    refute_nil repo, "#{full_path} is listed in its namespace"
    assert_equal namespace_path, repo.dig('namespace', 'path')

    taken = api_post("/namespaces/#{namespace_path}/repos", { path: repo_path })
    assert_error taken, 422, 'validation_failed'
    assert taken.json.dig('error', 'details', 'path'), taken.body
    assert_matches_spec taken, :post, REPOS
  end

  def test_create_repo_validation
    path = "/namespaces/#{team_path}/repos"
    [
      [ { name: 'no path' }, 'path' ],
      [ { path: 'itest-invalid', visibility: 'internal' }, 'visibility' ],
      [ { path: 'itest invalid!' }, 'path' ],
      [ { path: 'itest-invalid.git' }, 'path' ]
    ].each do |body, key|
      resp = api_post(path, body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
      assert_matches_spec resp, :post, REPOS
    end
  end

  # Bodies without `path`: even a regressed permission check creates nothing
  def test_create_repo_outside_own_namespaces
    resp = api_post("/namespaces/#{MISSING}/repos", {})
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :post, REPOS

    resp = api_post("/namespaces/#{bob.username}/repos", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :post, REPOS

    assert_error api_post("/namespaces/#{foreign_team.path}/repos", {}), 404, 'not_found'
  end

  def test_create_repo_requires_valid_token
    resp = api_post("/namespaces/#{team_path}/repos", {}, token: 'gsk_invalid')
    assert_error resp, 401, 'unauthorized'
    assert_matches_spec resp, :post, REPOS
  end
end
