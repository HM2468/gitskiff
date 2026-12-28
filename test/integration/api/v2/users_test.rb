# frozen_string_literal: true

require_relative '../../../test_helper'

# GET /user, /user/tickets, /user/pull_requests, /user/events.
# Fixtures: the token owner is a user of the class's own (Developer of a
# team of its own, bob is a Member there) — /user/* lists span everything
# the owner touches, and the cases compare totals across requests, so no
# other class may write into them while this one runs (other lanes do write
# as alice, into the demo team). Tickets, pull requests and activity are
# prepared just-in-time, once per class (TestCase.shared_fixture,
# docs/testing/integration_test_plan.md §5).
class UsersIntegrationTest < IntegrationTests::TestCase
  MISSING = 'no-such-namespace-itest'
  TICKET_PHASES = %w[not_started progressing resolved rejected].freeze
  PR_STATES     = %w[open merged closed].freeze

  shared_fixture(:owner) { IntegrationTests::Fixtures.create_user('itest-users') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-users',
                                           members: { owner => TeamRole::DEVELOPER, bob => TeamRole::MEMBER })
  end

  def token     = @token ||= token_for(owner)
  def user_path = owner.username
  def team_path = team.path
  def team_base = "/teams/#{team_path}"

  def a_type
    @a_type ||= api_get("#{team_base}/ticket_types").tap { |r| assert_status 200, r }.json
                              .find { |t| t['type_name'] != 'repo_issue' } ||
                flunk("#{team_path} needs a team ticket type")
  end

  def create_ticket_via_api(tok, **attrs)
    resp = api_post("#{team_base}/tickets", { ticket_type_id: a_type['id'] }.merge(attrs), token: tok)
    assert_status 201, resp
    resp.json
  end

  # One ticket created by the owner (also assigned to them), one plain
  # ticket by the owner, and one by bob (Member: tickets only) assigned to
  # the owner — enough
  # for every scope / filter assertion.
  shared_fixture(:ticket_board) do
    owned    = create_ticket_via_api(token, title: 'itest owned and assigned', assignee_id: owner.id)
    plain    = create_ticket_via_api(token, title: 'itest owned plain')
    assigned = create_ticket_via_api(token_for(bob), title: 'itest assigned to owner',
                                                      assignee_id: owner.id)
    { owned:, plain:, assigned: }
  end

  # A private team repo with one pull request by the token owner and one by
  # the team owner (administrator — Members are read-only on repos, so they cannot
  # push a PR branch) that has the token owner as reviewer.
  shared_fixture(:pulls_board) do
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-users', files: { 'docs/itest.md' => "owner activity\n" },
                                                        user: owner)
    own   = IntegrationTests::Fixtures.pull_request(repo, title: 'itest owned pull request', user: owner)
    review = IntegrationTests::Fixtures.pull_request(repo, user: administrator, reviewers: [ owner ],
                                             title: 'itest review by owner')
    { repo:, own:, review: }
  end

  # Branch creations are visible activity of the token owner
  def create_branch!(repo, name)
    result = Repos::Branches::CreateService.new(repo, owner, branch_name: name, ref: repo.default_branch).call
    assert result.success?, "fixture branch #{name} failed: #{result.message}"
  end

  shared_fixture(:activity_board) do
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-users-events', user: owner)
    create_branch!(repo, 'itest-event-1')
    create_branch!(repo, 'itest-event-2')
    create_branch!(repo, 'itest-event-3')
    repo
  end

  # --- GET /user ---------------------------------------------------------

  def test_show_returns_token_owner_with_private_fields
    resp = api_get('/user')
    assert_status 200, resp
    assert_matches_spec resp, :get, '/user'

    assert_equal user_path, resp.json['username']
    assert_kind_of Integer, resp.json['id']
    assert resp.json.key?('email'), 'the token owner sees their own email'
  end

  def test_endpoints_require_valid_token
    %w[/user /user/tickets /user/pull_requests /user/events].each do |path|
      resp = api_get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, path
    end
  end

  # --- GET /user/tickets -------------------------------------------------

  def test_tickets_default_scope_is_involved
    ticket_board
    resp = api_get('/user/tickets')
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, '/user/tickets'

    explicit = api_get('/user/tickets', scope: 'involved')
    assert_equal resp.header('x-total-count'), explicit.header('x-total-count')
  end

  def test_tickets_scopes
    ticket_board
    scopes = %w[involved created assigned collaborating].to_h { |scope| [ scope, api_get('/user/tickets', scope:, per_page: 100) ] }
    scopes.each_value do |resp|
      assert_status 200, resp
      assert_matches_spec resp, :get, '/user/tickets'
    end
    created, assigned, collaborating = scopes.values_at('created', 'assigned', 'collaborating').map(&:json)

    refute_empty created
    assert(created.all? { |t| t.dig('author', 'username') == user_path })
    assert(assigned.all? { |t| t.dig('assignee', 'username') == user_path })
    refute_empty assigned, 'the board assigns a ticket to the token owner'

    ids = ->(list) { list.map { |t| t['id'] } }
    assert_empty ids.(assigned) - ids.(collaborating), 'collaborating covers assigned'
    # Pages of 100 may cut the unions short; compare only when everything fits
    if scopes.values.all? { |resp| resp.header('x-total-pages').to_i <= 1 }
      assert_equal (ids.(created) | ids.(collaborating)).sort, ids.(scopes['involved'].json).sort,
                   'involved = created + collaborating'
    end
  end

  def test_tickets_with_counts_headers
    ticket_board
    resp = api_get('/user/tickets', scope: 'created', with_counts: true)
    assert_status 200, resp

    counts = TICKET_PHASES.to_h { |phase| [ phase, resp.header("x-count-#{phase.dasherize}") ] }
    counts.each { |phase, value| assert_match(/\A\d+\z/, value.to_s, "X-Count-#{phase} missing") }
    assert_equal resp.header('x-total-count').to_i, counts.values.sum(&:to_i)

    refute api_get('/user/tickets', scope: 'created').header('x-count-open'), 'counts only with with_counts=true'
  end

  def test_tickets_paginate
    ticket_board
    total = api_get('/user/tickets', scope: 'created').header('x-total-count').to_i
    assert_operator total, :>=, 2, 'the board creates two tickets as the owner'

    first  = api_get('/user/tickets', scope: 'created', per_page: 1)
    second = api_get('/user/tickets', scope: 'created', per_page: 1, page: 2)
    assert_equal 1, first.json.size
    assert_equal 1, second.json.size
    refute_equal first.json.first['id'], second.json.first['id']
    assert_equal total.to_s, first.header('x-total-pages')
    assert_includes first.header('link').to_s, 'rel="next"'
  end

  def test_tickets_search_by_title
    ticket_board
    sample = api_get('/user/tickets', scope: 'created').json.first

    resp = api_get('/user/tickets', scope: 'created', search: sample['title'])
    assert_status 200, resp
    assert_includes resp.json.map { |t| t['id'] }, sample['id']
  end

  def test_tickets_namespace_filter_by_team
    ticket_board
    all  = api_get('/user/tickets', scope: 'created')
    team = api_get('/user/tickets', scope: 'created', namespace_path: team_path, with_counts: true)
    assert_status 200, team
    assert_matches_spec team, :get, '/user/tickets'

    refute_empty team.json
    assert_operator team.header('x-total-count').to_i, :<=, all.header('x-total-count').to_i
    assert_equal team.header('x-total-count').to_i, TICKET_PHASES.sum { |p| team.header("x-count-#{p.dasherize}").to_i }
  end

  def test_tickets_namespace_filter_by_user_keeps_own_repo_issues
    repo = IntegrationTests::Fixtures.create_repo(owner, path: 'itest-users-personal', user: owner)
    created = api_post("#{repo_url("#{user_path}/#{repo.path}")}/issues", { title: 'itest personal issue' })
    assert_status 201, created

    resp = api_get('/user/tickets', namespace_path: user_path, per_page: 100)
    assert_status 200, resp
    refute_empty resp.json
    assert(resp.json.all? { |t| t.dig('repo', 'path').to_s.start_with?("#{user_path}/") })
  end

  def test_tickets_namespace_filter_is_case_insensitive
    ticket_board
    lower = api_get('/user/tickets', scope: 'created', namespace_path: team_path)
    upper = api_get('/user/tickets', scope: 'created', namespace_path: team_path.upcase)
    assert_status 200, upper
    assert_equal lower.header('x-total-count'), upper.header('x-total-count')
  end

  def test_tickets_reject_invalid_params
    resp = api_get('/user/tickets', scope: 'everything')
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'scope')
    assert_matches_spec resp, :get, '/user/tickets'

    resp = api_get('/user/tickets', namespace_path: MISSING)
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'namespace_path')

    assert_error api_get('/user/tickets', namespace_path: foreign_team.path), 422, 'validation_failed'
  end

  # --- GET /user/pull_requests -------------------------------------------

  def test_pull_requests_scopes
    pulls_board
    %w[created-by-me review-by-me].each do |scope|
      resp = api_get('/user/pull_requests', scope:)
      assert_status 200, resp
      assert_paginated resp
      assert_matches_spec resp, :get, '/user/pull_requests'
    end

    created = api_get('/user/pull_requests', per_page: 100)
    refute_empty created.json
    assert(created.json.all? { |pr| pr.dig('author', 'username') == user_path }, 'defaults to created-by-me')
    assert_equal created.json, api_get('/user/pull_requests', scope: 'created-by-me', per_page: 100).json
  end

  # Team members can read private team repos, so their PRs must be listed too
  def test_pull_requests_include_private_team_repos
    board = pulls_board
    repos = api_get("/namespaces/#{team_path}/repos", visibility: 'private', per_page: 100).json
    mine = repos.flat_map do |repo|
      namespace_path, repo_path = repo['path'].split('/', 2)
      api_get("/namespaces/#{namespace_path}/repos/#{repo_path}/pulls", state: 'all', per_page: 100).json
            .select { |pr| pr.dig('author', 'username') == user_path }
    end
    refute_empty mine.map { |pr| pr['id'] }, 'the board opens a PR in a private team repo'
    assert_includes mine.map { |pr| pr['id'] }, board[:own].id

    listed = api_get('/user/pull_requests', scope: 'created-by-me', status: 'all', per_page: 100)
    assert_status 200, listed
    assert_matches_spec listed, :get, '/user/pull_requests'
    assert_empty mine.map { |pr| pr['id'] } - listed.json.map { |pr| pr['id'] }
  end

  # review-by-me must list every PR of the team's repos that has me as reviewer
  def test_pull_requests_review_by_me_matches_repo_reviewer_filter
    pulls_board
    repos = api_get("/namespaces/#{team_path}/repos", per_page: 100).json
    expected = repos.flat_map do |repo|
      namespace_path, repo_path = repo['path'].split('/', 2)
      api_get("/namespaces/#{namespace_path}/repos/#{repo_path}/pulls", state: 'all', reviewer: user_path, per_page: 100)
        .json.map { |pr| pr['id'] }
    end
    refute_empty expected, 'the board opens a PR reviewed by the token owner'

    listed = api_get('/user/pull_requests', scope: 'review-by-me', status: 'all', namespace_path: team_path, per_page: 100)
    assert_status 200, listed
    assert_matches_spec listed, :get, '/user/pull_requests'
    assert_equal expected.sort, listed.json.map { |pr| pr['id'] }.sort
  end

  def test_pull_requests_with_counts_headers
    pulls_board
    resp = api_get('/user/pull_requests', scope: 'created-by-me', with_counts: true)
    assert_status 200, resp

    PR_STATES.each { |state| assert_match(/\A\d+\z/, resp.header("x-count-#{state}").to_s, "X-Count-#{state} missing") }
    assert_operator PR_STATES.sum { |s| resp.header("x-count-#{s}").to_i }, :>=, resp.json.size
  end

  def test_pull_requests_namespace_filter
    pulls_board
    team = api_get('/user/pull_requests', scope: 'created-by-me', namespace_path: team_path, per_page: 100)
    assert_status 200, team
    assert_matches_spec team, :get, '/user/pull_requests'
    refute_empty team.json
    assert(team.json.all? { |pr| pr.dig('repo', 'path').start_with?("#{team_path}/") })

    user = api_get('/user/pull_requests', scope: 'created-by-me', namespace_path: user_path, per_page: 100)
    assert_status 200, user
    assert(user.json.all? { |pr| pr.dig('repo', 'path').start_with?("#{user_path}/") })
  end

  def test_pull_requests_reject_invalid_params
    %w[bogus cared].each do |scope|
      resp = api_get('/user/pull_requests', scope:)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'scope')
      assert_matches_spec resp, :get, '/user/pull_requests'
    end

    resp = api_get('/user/pull_requests', status: 'opened')
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'status')
    assert_matches_spec resp, :get, '/user/pull_requests'

    resp = api_get('/user/pull_requests', namespace_path: MISSING)
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'namespace_path')
  end

  # --- GET /user/events --------------------------------------------------

  def test_events_newest_first
    activity_board
    resp = api_get('/user/events')
    assert_status 200, resp
    assert_matches_spec resp, :get, '/user/events'

    ids = resp.json.map { |e| e['id'] }
    refute_empty ids, 'the token owner has activity'
    assert_equal ids.sort.reverse, ids
    assert_operator ids.size, :<=, 20, 'default limit is 20'
  end

  def test_events_limit_is_clamped
    activity_board
    assert_equal 3, api_get('/user/events', limit: 3).json.size

    resp = api_get('/user/events', limit: 500)
    assert_status 200, resp
    assert_matches_spec resp, :get, '/user/events'
    assert_operator resp.json.size, :<=, 100
  end

  def test_events_cursor_paging
    activity_board
    page = api_get('/user/events', limit: 3).json
    assert_operator page.size, :>=, 3, 'the board creates three events'

    older = api_get('/user/events', limit: 3, prev_id: page.last['id'])
    assert_status 200, older
    # In-process the board's repo creation itself emits events (created +
    # initial push), so the feed is longer than three — assert the cursor
    # semantics instead of exhaustion.
    assert_empty (older.json.map { |e| e['id'] } & page.map { |e| e['id'] }), 'cursor page must not repeat entries'
    assert(older.json.all? { |e| e['id'] < page.last['id'] }, 'cursor page is strictly older')
  end

  def test_events_scope_my
    activity_board
    resp = api_get('/user/events', scope: 'my', limit: 50)
    assert_status 200, resp
    assert_matches_spec resp, :get, '/user/events'
    assert(resp.json.all? { |e| e.dig('author', 'username') == user_path })
  end

  def test_events_unknown_team_scope_is_empty
    resp = api_get('/user/events', scope: '999999999')
    assert_status 200, resp
    assert_empty resp.json
  end
end
