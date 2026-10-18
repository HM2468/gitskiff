# frozen_string_literal: true

require_relative 'e2e_helper'

# Repo issues: /namespaces/{namespace_path}/repos/{repo_path}/issues[/...].
# Fixture: repo_full_path (API_E2E_REPO, a team repo with issues enabled) for
# reads. Write tests run in sandbox_repo (API_E2E_SANDBOX_REPO, created on
# first use): each creates its own `e2e-` issue and deletes it again.
class RepoIssuesE2ETest < ApiE2E::TestCase
  R = '/namespaces/{namespace_path}/repos/{repo_path}'
  I = "#{R}/issues/{ident}"
  C = "#{I}/comments/{id}"

  READ_OPERATIONS = %w[/issues /issues/{ident} /issues/{ident}/comments].freeze

  # --- helpers -----------------------------------------------------------

  def base = repo_url(repo_full_path)
  def sandbox = repo_url(sandbox_repo)
  def op(suffix) = "#{R}#{suffix}"

  def an_issue
    self.class.cache[:an_issue] ||= get("#{base}/issues").tap { |r| assert_status 200, r }.json.first ||
                                    skip('fixture repo has no issues')
  end

  # Creates an e2e issue, yields it and always deletes it again
  def with_issue(**attrs)
    resp = post("#{sandbox}/issues", { title: "e2e-#{Time.now.to_i}-#{rand(1000)}" }.merge(attrs))
    assert_status 201, resp
    issue = resp.json
    yield issue, resp
  ensure
    delete("#{sandbox}/issues/#{issue['ident']}") if issue
  end

  # --- reads -------------------------------------------------------------

  def test_issues_list
    resp = get("#{base}/issues")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, op('/issues')
    assert(resp.json.all? { |t| t.dig('repo', 'path') == repo_full_path })
    assert(resp.json.all? { |t| t['parent_id'].zero? }, 'repo issues are flat')

    assert_empty get("#{base}/issues", q: 'zzz-e2e-no-match').json
  end

  def test_issue_show
    resp = get("#{base}/issues/#{an_issue['ident']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, I
    assert_equal an_issue['id'], resp.json['id']
  end

  def test_issue_comments
    resp = get("#{base}/issues/#{an_issue['ident']}/comments")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{I}/comments"
  end

  def test_issue_unknown_ident
    %w[/issues/no-such-issue-e2e /issues/no-such-issue-e2e/comments].each do |suffix|
      resp = get("#{base}#{suffix}")
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :get, op(suffix.sub('no-such-issue-e2e', '{ident}'))
    end
  end

  # Personal repos have issues too, all of the built-in repo_issue type
  def test_personal_repo_issues
    repo = get("/namespaces/#{user_path}/repos").json.first or skip('token owner has no personal repo')

    resp = get("#{repo_url(repo['path'])}/issues", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, op('/issues')
    issue = resp.json.first or return

    detail = get("#{repo_url(repo['path'])}/issues/#{issue['ident']}").json
    assert_equal [ 0, 'repo_issue' ], [ detail['team_id'], detail.dig('ticket_type', 'type_name') ]
  end

  def test_read_operations_require_valid_token
    READ_OPERATIONS.each do |suffix|
      resp = get("#{base}#{suffix.sub('{ident}', 'x')}", token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, op(suffix)
    end
  end

  # --- writes (API_E2E_ALLOW_WRITE=1) ------------------------------------

  def test_create_update_and_delete_issue
    with_issue(description: 'created by e2e') do |issue, resp|
      assert_matches_spec resp, :post, op('/issues')
      assert_equal 'created by e2e', issue['description']
      assert_equal sandbox_repo, issue.dig('repo', 'path')
      assert_equal 'issue', issue.dig('ticket_type', 'type_name'), "team repos use the team's issue type"
      assert_includes resp.header('location').to_s, "/issues/#{issue['ident']}"

      url = "#{sandbox}/issues/#{issue['ident']}"
      patched = patch(url, { title: "#{issue['title']}-edited", description: 'edited by e2e' })
      assert_status 200, patched
      assert_matches_spec patched, :patch, I
      assert_equal "#{issue['title']}-edited", patched.json['title']
      assert_equal 'edited by e2e', get(url).json['description']

      # Repo issues are flat: parent_ident is ignored
      with_issue(parent_ident: issue['ident']) { |other| assert_equal 0, other['parent_id'] }
    end
  end

  def test_deleted_issue_is_gone
    ident = nil
    with_issue { |issue| ident = issue['ident'] }

    resp = get("#{sandbox}/issues/#{ident}")
    assert_error resp, 404, 'not_found'
    resp = delete("#{sandbox}/issues/#{ident}")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :delete, I
  end

  def test_create_issue_validation
    [
      [ { description: 'no title' }, 'title' ],
      [ { title: 'e2e-invalid', priority_level: 999_999 }, 'priority_level' ],
      [ { title: 'e2e-invalid', field_values: { cf_no_such_field: 1 } }, 'field_values.cf_no_such_field' ],
      [ { title: 'e2e-invalid', field_values: 'nope' }, 'field_values' ]
    ].each do |body, key|
      resp = post("#{sandbox}/issues", body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
      assert_matches_spec resp, :post, op('/issues')
    end
  end

  def test_update_issue_validation
    with_issue do |issue|
      url = "#{sandbox}/issues/#{issue['ident']}"
      [ [ { title: '' }, 'title' ], [ { priority_level: 999_999 }, 'priority_level' ] ].each do |body, key|
        resp = patch(url, body)
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
        assert_matches_spec resp, :patch, I
      end
    end
  end

  # Writes are author-only. The empty body changes nothing even if the check
  # regressed; DELETE is not probed on real data.
  def test_update_foreign_issue_is_forbidden
    foreign = get("#{base}/issues", per_page: 100).json.find { |i| i.dig('author', 'username') != user_path } or
              skip('fixture repo has no issue by another user')

    resp = patch("#{base}/issues/#{foreign['ident']}", {})
    assert_error resp, 403, 'forbidden'
    assert_matches_spec resp, :patch, I
  end

  def test_issue_comment_lifecycle
    with_issue do |issue|
      url = "#{sandbox}/issues/#{issue['ident']}/comments"

      created = post(url, { body: 'e2e comment' })
      assert_status 201, created
      assert_matches_spec created, :post, "#{I}/comments"
      assert_equal 'e2e comment', created.json['body']
      assert_includes created.header('location').to_s, "/comments/#{created.json['id']}"

      reply = post(url, { body: 'e2e reply', reply_to_id: created.json['id'] })
      assert_status 201, reply
      assert_equal created.json['id'], reply.json['parent_id']

      list = get(url)
      assert_status 200, list
      assert_equal [ created.json['id'], reply.json['id'] ], list.json.map { |c| c['id'] }

      edited = patch("#{url}/#{created.json['id']}", { body: 'e2e comment edited' })
      assert_status 200, edited
      assert_matches_spec edited, :patch, C
      assert_equal 'e2e comment edited', edited.json['body']

      removed = delete("#{url}/#{created.json['id']}")
      assert_status 204, removed
      assert_empty get(url).json, 'replies are deleted with the comment'
    end
  end

  def test_issue_comment_validation
    with_issue do |issue|
      url = "#{sandbox}/issues/#{issue['ident']}/comments"
      [ [ { body: '' }, 'body' ], [ { body: 'x', reply_to_id: 999_999_999 }, 'reply_to_id' ] ].each do |body, key|
        resp = post(url, body)
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', key), "details.#{key} expected: #{resp.body}"
        assert_matches_spec resp, :post, "#{I}/comments"
      end

      resp = patch("#{url}/999999999", { body: 'x' })
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :patch, C
    end
  end
end
