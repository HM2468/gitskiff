# frozen_string_literal: true

require_relative '../../../test_helper'

# Repo issues: /namespaces/{namespace_path}/repos/{repo_path}/issues[/...].
# Repos are built just-in-time, once per class (TestCase.shared_fixture,
# docs/integration_test_plan.md §5): reads run against issue_board — a
# demo-team repo holding one issue by the token owner and one by the
# administrator for the foreign-author case — and the write tests share a separate sandbox repo:
# each creates its own `itest-` issue, kept for the cases that follow. The personal-repo
# case builds a repo under alice's namespace.
class RepoIssuesIntegrationTest < IntegrationTests::TestCase
  R = '/namespaces/{namespace_path}/repos/{repo_path}'
  I = "#{R}/issues/{ident}"
  C = "#{I}/comments/{id}"

  READ_OPERATIONS = %w[/issues /issues/{ident} /issues/{ident}/comments].freeze

  # --- helpers -----------------------------------------------------------

  def op(suffix) = "#{R}#{suffix}"

  # Read fixture: a private demo-team repo with one issue by the token owner
  # and one by the administrator (team owner) — the foreign-author case.
  # Creating repo issues needs repo write access (RepoConcerns::Issue), which
  # bob (Member: Reader on team repos) lacks.
  shared_fixture(:issue_board) do
    repo    = IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-issues')
    own     = create_issue_via_api(repo, title: 'itest issue by alice')
    foreign = create_issue_via_api(repo, token_for(administrator), title: 'itest issue by administrator')
    { repo:, own:, foreign: }
  end

  def base = repo_url(issue_board[:repo].path_with_namespace)
  def an_issue = issue_board[:own]

  # Write sandbox shared by the write cases (Fixtures uniquifies a taken path)
  shared_fixture(:sandbox_repo) do
    IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-issues-write').path_with_namespace
  end

  def sandbox = repo_url(sandbox_repo)

  # Issues are created through the API under test, authored by tok's user
  def create_issue_via_api(repo, tok = token, **attrs)
    resp = api_post("#{repo_url(repo.path_with_namespace)}/issues", { title: 'itest issue' }.merge(attrs), token: tok)
    assert_status 201, resp
    resp.json
  end

  # Creates an issue in the sandbox and yields it; the issue is kept
  def with_issue(**attrs)
    resp = api_post("#{sandbox}/issues", { title: "itest-#{SecureRandom.hex(4)}" }.merge(attrs))
    assert_status 201, resp
    issue = resp.json
    yield issue, resp
  end

  # --- reads -------------------------------------------------------------

  def test_issues_list
    board = issue_board
    resp = api_get("#{base}/issues")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, op('/issues')
    assert(resp.json.all? { |t| t.dig('repo', 'path') == board[:repo].path_with_namespace })
    assert(resp.json.all? { |t| t['parent_id'].zero? }, 'repo issues are flat')

    assert_empty api_get("#{base}/issues", q: 'zzz-itest-no-match').json
  end

  def test_issue_show
    resp = api_get("#{base}/issues/#{an_issue['ident']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, I
    assert_equal an_issue['id'], resp.json['id']
  end

  def test_issue_comments
    resp = api_get("#{base}/issues/#{an_issue['ident']}/comments")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{I}/comments"
  end

  def test_issue_unknown_ident
    %w[/issues/no-such-issue-itest /issues/no-such-issue-itest/comments].each do |suffix|
      resp = api_get("#{base}#{suffix}")
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :get, op(suffix.sub('no-such-issue-itest', '{ident}'))
    end
  end

  # Personal repos have issues too, all of the built-in repo_issue type
  def test_personal_repo_issues
    repo    = IntegrationTests::Fixtures.create_repo(alice, path: 'itest-issues-personal')
    url     = repo_url(repo.path_with_namespace)
    created = api_post("#{url}/issues", { title: 'itest personal issue' })
    assert_status 201, created

    resp = api_get("#{url}/issues", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, op('/issues')
    issue = resp.json.first

    detail = api_get("#{url}/issues/#{issue['ident']}").json
    assert_equal [ 0, 'repo_issue' ], [ detail['team_id'], detail.dig('ticket_type', 'type_name') ]
  end

  def test_read_operations_require_valid_token
    READ_OPERATIONS.each do |suffix|
      resp = api_get("#{base}#{suffix.sub('{ident}', 'x')}", token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, op(suffix)
    end
  end

  # --- writes -------------------------------------------------------------

  def test_create_update_and_delete_issue
    with_issue(description: 'created by itest') do |issue, resp|
      assert_matches_spec resp, :post, op('/issues')
      assert_equal 'created by itest', issue['description']
      assert_equal sandbox_repo, issue.dig('repo', 'path')
      assert_equal 'issue', issue.dig('ticket_type', 'type_name'), "team repos use the team's issue type"
      assert_includes resp.header('location').to_s, "/issues/#{issue['ident']}"

      url = "#{sandbox}/issues/#{issue['ident']}"
      patched = api_patch(url, { title: "#{issue['title']}-edited", description: 'edited by itest' })
      assert_status 200, patched
      assert_matches_spec patched, :patch, I
      assert_equal "#{issue['title']}-edited", patched.json['title']
      assert_equal 'edited by itest', api_get(url).json['description']

      # Repo issues are flat: parent_ident is ignored
      with_issue(parent_ident: issue['ident']) { |other| assert_equal 0, other['parent_id'] }
    end
  end

  def test_deleted_issue_is_gone
    ident = nil
    with_issue { |issue| ident = issue['ident'] }
    assert_status 204, api_delete("#{sandbox}/issues/#{ident}")

    resp = api_get("#{sandbox}/issues/#{ident}")
    assert_error resp, 404, 'not_found'
    resp = api_delete("#{sandbox}/issues/#{ident}")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :delete, I
  end

  def test_create_issue_validation
    [
      [ { description: 'no title' }, 'title' ],
      [ { title: 'itest-invalid', priority_level: 999_999 }, 'priority_level' ],
      [ { title: 'itest-invalid', field_values: { cf_no_such_field: 1 } }, 'field_values.cf_no_such_field' ],
      [ { title: 'itest-invalid', field_values: 'nope' }, 'field_values' ]
    ].each do |body, key|
      resp = api_post("#{sandbox}/issues", body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
      assert_matches_spec resp, :post, op('/issues')
    end
  end

  def test_update_issue_validation
    with_issue do |issue|
      url = "#{sandbox}/issues/#{issue['ident']}"
      [ [ { title: '' }, 'title' ], [ { priority_level: 999_999 }, 'priority_level' ] ].each do |body, key|
        resp = api_patch(url, body)
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
        assert_matches_spec resp, :patch, I
      end
    end
  end

  # Writes are author-only. The empty body changes nothing even if the check
  # regressed; DELETE is not probed — the 403 on update proves the author check.
  def test_update_foreign_issue_is_forbidden
    resp = api_patch("#{base}/issues/#{issue_board[:foreign]['ident']}", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, I
  end

  def test_issue_comment_lifecycle
    with_issue do |issue|
      url = "#{sandbox}/issues/#{issue['ident']}/comments"

      created = api_post(url, { body: 'itest comment' })
      assert_status 201, created
      assert_matches_spec created, :post, "#{I}/comments"
      assert_equal 'itest comment', created.json['body']
      assert_includes created.header('location').to_s, "/comments/#{created.json['id']}"

      reply = api_post(url, { body: 'itest reply', reply_to_id: created.json['id'] })
      assert_status 201, reply
      assert_equal created.json['id'], reply.json['parent_id']

      list = api_get(url)
      assert_status 200, list
      assert_equal [ created.json['id'], reply.json['id'] ], list.json.map { |c| c['id'] }

      edited = api_patch("#{url}/#{created.json['id']}", { body: 'itest comment edited' })
      assert_status 200, edited
      assert_matches_spec edited, :patch, C
      assert_equal 'itest comment edited', edited.json['body']

      removed = api_delete("#{url}/#{created.json['id']}")
      assert_status 204, removed
      assert_empty api_get(url).json, 'replies are deleted with the comment'
    end
  end

  def test_issue_comment_validation
    with_issue do |issue|
      url = "#{sandbox}/issues/#{issue['ident']}/comments"
      [ [ { body: '' }, 'body' ], [ { body: 'x', reply_to_id: 999_999_999 }, 'reply_to_id' ] ].each do |body, key|
        resp = api_post(url, body)
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
        assert_matches_spec resp, :post, "#{I}/comments"
      end

      resp = api_patch("#{url}/999999999", { body: 'x' })
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :patch, C
    end
  end
end
