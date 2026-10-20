# frozen_string_literal: true

require_relative '../../test_helper'

# File blame: GET R/blame (API v2) and the Web blame page.
# Fixture: a repo of its own whose blame.txt was written by one commit and
# had its middle line changed by a second, so the blame has three ranges
# over two commits; plus a binary file for the rejection case.
class RepoBlameIntegrationTest < IntegrationTests::TestCase
  R = '/namespaces/{namespace_path}/repos/{repo_path}'
  FILE = 'blame.txt'

  shared_fixture(:repo) do
    repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-blame',
                                                          files: { FILE => "one\ntwo\nthree\n",
                                                                   'bin.dat' => "\x00\x01\x02binary".b })
    IntegrationTests::Fixtures.commit(repo, branch: repo.default_branch, message: 'itest: change line two',
                                            files: [ { method: 'update', path: FILE, content: "one\nTWO\nthree\n" } ])
    repo
  end

  def base = repo_url(repo.path_with_namespace)
  def op = "#{R}/blame"

  # --- API ---------------------------------------------------------------

  def test_blame_groups_lines_by_commit
    resp = api_get("#{base}/blame", path: FILE)
    assert_status 200, resp
    assert_matches_spec resp, :get, op

    body = resp.json
    assert_equal [ repo.default_branch, FILE ], [ body['ref'], body['path'] ]
    ranges = body['ranges']
    assert_equal [ [ 1, 1 ], [ 2, 2 ], [ 3, 3 ] ], ranges.map { |r| [ r['start_line'], r['end_line'] ] }
    assert_equal %w[one TWO three], ranges.flat_map { |r| r['lines'] }

    first, second, third = ranges.map { |r| r['commit_id'] }
    assert_equal first, third
    refute_equal first, second
    assert_equal second, body['commit_id'], 'line two comes from the head commit'
    assert_equal [ first, second ].sort, body['commits'].map { |c| c['id'] }.sort
    assert_equal 'itest: change line two', body['commits'].find { |c| c['id'] == second }['title']
  end

  def test_blame_at_an_older_ref
    head = api_get("#{base}/blame", path: FILE).json
    older = head['commits'].map { |c| c['id'] }.find { |id| id != head['commit_id'] }

    resp = api_get("#{base}/blame", path: FILE, ref: older)
    assert_status 200, resp
    assert_equal [ older ], resp.json['ranges'].map { |r| r['commit_id'] }.uniq
    assert_equal %w[one two three], resp.json['ranges'].flat_map { |r| r['lines'] }
  end

  def test_blame_errors
    resp = api_get("#{base}/blame")
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :get, op

    resp = api_get("#{base}/blame", path: 'no/such/file-itest')
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, op

    assert_error api_get("#{base}/blame", path: FILE, ref: 'no-such-ref-itest'), 404, 'not_found'

    resp = api_get("#{base}/blame", path: 'bin.dat')
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :get, op
  end

  def test_blame_auth
    resp = api_get("#{base}/blame", path: FILE, token: 'gsk_invalid')
    assert_error resp, 401, 'unauthorized'
    assert_matches_spec resp, :get, op

    assert_error api_get("#{base}/blame", path: FILE, token: token_for(alice, 'user:read')), 403, 'insufficient_scope'

    outsider = IntegrationTests::Fixtures.create_user('itest-blame')
    assert_error api_get("#{base}/blame", path: FILE, token: token_for(outsider)), 404, 'not_found'
  end

  # --- Web ---------------------------------------------------------------

  def web_blame_path(**params) = "/#{repo.path_with_namespace}/blame?#{params.to_query}"

  def test_web_blame_page
    sign_in alice
    get web_blame_path(path: FILE)
    assert_response :success
    assert_select '.blame-view .blame-commit', 3
    assert_select '.blame-view .blame-line-numbers a[href="#L2"]', 1
    assert_select '.blame-view .blame-code-line', 3
    assert_includes response.body, 'itest: change line two'
  end

  def test_web_blob_page_links_to_blame
    sign_in alice
    blob = repo.repository.blob_at(repo.default_branch, FILE)
    get "/#{repo.path_with_namespace}/blob/#{blob.id}?#{{ ref: repo.default_branch, path: FILE }.to_query}"
    assert_response :success
    assert_select 'a[href=?]', web_blame_path(ref: repo.default_branch, path: FILE)
  end

  def test_web_blame_errors
    sign_in alice
    get web_blame_path(path: 'bin.dat')
    assert_response :unprocessable_entity

    get web_blame_path(path: 'no/such/file-itest')
    assert_response :not_found

    sign_in IntegrationTests::Fixtures.create_user('itest-blame-web')
    get web_blame_path(path: FILE)
    assert_response :forbidden
  end
end
