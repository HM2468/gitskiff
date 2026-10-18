# frozen_string_literal: true

require_relative 'e2e_helper'

# Pull requests: /namespaces/{namespace_path}/repos/{repo_path}/pulls[/{iid}/...].
# Fixture: repo_full_path (API_E2E_REPO) has at least one pull request. Iids,
# titles and authors are derived from the list response.
# Write tests run in sandbox_repo (API_E2E_SANDBOX_REPO): each opens its own
# `e2e-` pull request from Config.pr_source_branch into the default branch and
# closes it again (pull requests cannot be deleted).
class PullsE2ETest < ApiE2E::TestCase
  PULLS = '/namespaces/{namespace_path}/repos/{repo_path}/pulls'
  PULL  = "#{PULLS}/{iid}".freeze
  COMMENT = "#{PULL}/comments/{id}".freeze
  SUBRESOURCES = %w[commits files comments reviews].freeze
  STATES = %w[open merged closed].freeze

  def base
    namespace_path, repo_path = repo_full_path.split('/', 2)
    "/namespaces/#{namespace_path}/repos/#{repo_path}/pulls"
  end

  def all_pulls
    self.class.cache[:all_pulls] ||= get(base, state: 'all', per_page: 100).tap { |r| assert_status 200, r }.json
  end

  def a_pull = all_pulls.first || flunk("fixture repo #{repo_full_path} needs a pull request")

  def detail
    self.class.cache[:pull_detail] ||= get("#{base}/#{a_pull['iid']}").tap { |r| assert_status 200, r }.json
  end

  # --- GET pulls ---------------------------------------------------------

  def test_list_all_states
    resp = get(base, state: 'all', per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, PULLS

    refute_empty resp.json
    assert(resp.json.all? { |pr| pr.dig('repo', 'path') == repo_full_path })
    assert_equal resp.json.size, resp.header('x-total-count').to_i
  end

  def test_states_partition_all
    counts = STATES.to_h do |state|
      resp = get(base, state:, per_page: 100)
      assert_status 200, resp
      assert_matches_spec resp, :get, PULLS
      flags = resp.json.map { |pr| pr.values_at('is_opened', 'is_merged', 'is_closed') }
      assert(flags.all? { |f| f == STATES.map { |s| s == state } }, "state=#{state} returns only #{state} PRs")
      [ state, resp.header('x-total-count').to_i ]
    end
    assert_equal all_pulls.size, counts.values.sum
    assert_equal counts['open'], get(base).header('x-total-count').to_i, 'state defaults to open'
  end

  def test_author_filter
    author = a_pull.dig('author', 'username')

    resp = get(base, state: 'all', author:, per_page: 100)
    assert_status 200, resp
    assert_includes resp.json.map { |pr| pr['id'] }, a_pull['id']
    assert(resp.json.all? { |pr| pr.dig('author', 'username') == author })

    assert_empty get(base, state: 'all', author: 'no-such-user-e2e').json, 'unknown authors match nothing'
  end

  def test_reviewer_filter_matches_detail_reviewers
    reviewer = detail['reviewers'].first&.dig('user', 'username') or skip('fixture PR has no reviewer')

    resp = get(base, state: 'all', reviewer:, per_page: 100)
    assert_status 200, resp
    assert_includes resp.json.map { |pr| pr['id'] }, a_pull['id']
  end

  def test_search_and_sort
    found = get(base, state: 'all', search: a_pull['title'], per_page: 100).json
    assert_includes found.map { |pr| pr['id'] }, a_pull['id']
    assert_empty get(base, state: 'all', search: 'zzz-e2e-no-match').json

    asc = get(base, state: 'all', direction: 'asc', per_page: 100).json.map { |pr| pr['created_at'] }
    assert_equal asc.sort, asc
    updated = get(base, state: 'all', sort: 'updated', per_page: 100).json.map { |pr| pr['updated_at'] }
    assert_equal updated.sort.reverse, updated
  end

  def test_list_rejects_invalid_enums
    { state: 'opened', sort: 'title', direction: 'up' }.each do |name, value|
      resp = get(base, name => value)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', name.to_s)
      assert_matches_spec resp, :get, PULLS
    end
  end

  # --- GET pulls/{iid} ---------------------------------------------------

  def test_show_matches_list_row
    resp = get("#{base}/#{a_pull['iid']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, PULL

    keys = %w[id iid title state author source_branch target_branch]
    assert_equal a_pull.slice(*keys), resp.json.slice(*keys)
    assert resp.json['html_url'].end_with?("/#{repo_full_path}/pull/#{a_pull['iid']}"), resp.json['html_url']
    refute_nil resp.json.dig('head', 'sha')
    refute_nil resp.json.dig('base', 'sha')
  end

  def test_show_unknown_iid
    resp = get("#{base}/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, PULL
    SUBRESOURCES.each { |sub| assert_error get("#{base}/999999999/#{sub}"), 404, 'not_found' }
  end

  # --- GET pulls/{iid}/commits|files|comments|reviews --------------------

  def test_commits_match_detail
    resp = get("#{base}/#{a_pull['iid']}/commits", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{PULL}/commits"

    assert_equal detail['commits_count'], resp.header('x-total-count').to_i
    assert_equal detail.dig('head', 'sha'), resp.json.first&.dig('id'), 'newest commit is the head'
  end

  def test_files_list_changed_paths
    resp = get("#{base}/#{a_pull['iid']}/files", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{PULL}/files"

    skip 'fixture PR diff is not computable' if resp.json.empty?
    assert(resp.json.all? { |f| f['new_path'].to_s != '' || f['old_path'].to_s != '' })
  end

  def test_comments_count_matches_detail
    resp = get("#{base}/#{a_pull['iid']}/comments", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{PULL}/comments"

    assert_operator resp.header('x-total-count').to_i, :>=, detail['comment_count'].to_i
    ids = resp.json.map { |c| c['id'] }
    assert_equal ids.sort, ids, 'oldest first'
  end

  def test_reviews_match_detail_reviewers
    resp = get("#{base}/#{a_pull['iid']}/reviews", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{PULL}/reviews"

    assert_equal detail['reviewers'].size, resp.header('x-total-count').to_i
  end

  # --- writes (API_E2E_ALLOW_WRITE=1) ------------------------------------

  def sandbox
    self.class.cache[:pulls_sandbox] ||= begin
      url = repo_url(sandbox_repo)
      branches = get("#{url}/branches", per_page: 100).json.map { |b| b['name'] }
      unless branches.include?(config.pr_source_branch)
        skip "push branch #{config.pr_source_branch} (commits the default branch lacks) to #{sandbox_repo}"
      end
      "#{url}/pulls"
    end
  end

  def config = ApiE2E::Config

  # Opens an e2e pull request, yields it and always closes it again. A PR
  # left open by an aborted run would block the new one as a duplicate.
  def with_pull(**attrs)
    close_open_e2e_pulls
    resp = post(sandbox, { title: "e2e-#{Time.now.to_i}-#{rand(1000)}", source_branch: config.pr_source_branch }.merge(attrs))
    assert_status 201, resp
    pull = resp.json
    yield pull, resp
  ensure
    patch("#{sandbox}/#{pull['iid']}", { state: 'closed' }) if pull
  end

  def close_open_e2e_pulls
    get(sandbox, per_page: 100).json
      .select { |pr| pr.dig('source_branch', 'name').to_s.end_with?(":#{config.pr_source_branch}") }
      .each { |pr| patch("#{sandbox}/#{pr['iid']}", { state: 'closed' }) }
  end

  # [path, new_line] of the first added line in the pull request's diff
  def first_added_line(pull)
    get("#{sandbox}/#{pull['iid']}/files", per_page: 100).json.each do |file|
      new_line = nil
      file['patch'].to_s.each_line do |line|
        if (hunk = line.match(/\A@@ -\d+(?:,\d+)? \+(\d+)/))
          new_line = hunk[1].to_i
        elsif new_line && line.start_with?('+')
          return [ file['new_path'], new_line ]
        elsif new_line && !line.start_with?('-', '\\')
          new_line += 1
        end
      end
    end
    skip 'sandbox pull request diff has no added line'
  end

  def test_create_update_close_and_reopen_pull
    with_pull(body: 'e2e body', draft: true) do |pull, created|
      assert_matches_spec created, :post, PULLS
      assert created.header('location').end_with?("/pulls/#{pull['iid']}"), created.header('location')
      assert_equal 'e2e body', pull['body']
      assert pull['is_draft']
      assert pull['is_opened']
      assert pull.dig('source_branch', 'name').end_with?(":#{config.pr_source_branch}")

      url = "#{sandbox}/#{pull['iid']}"
      patched = patch(url, { title: "#{pull['title']}-edited", body: 'edited by e2e', draft: false })
      assert_status 200, patched
      assert_matches_spec patched, :patch, PULL
      assert_equal "#{pull['title']}-edited", patched.json['title']
      assert_equal 'edited by e2e', patched.json['body']
      refute patched.json['is_draft']
      assert_equal patched.json.slice('title', 'body', 'is_draft'), get(url).json.slice('title', 'body', 'is_draft')

      closed = patch(url, { state: 'closed' })
      assert_status 200, closed
      assert_matches_spec closed, :patch, PULL
      assert closed.json['is_closed']

      reopened = patch(url, { state: 'open' })
      assert_status 200, reopened
      assert reopened.json['is_opened']
    end
  end

  def test_create_pull_validation
    title = "e2e-#{Time.now.to_i}"
    source_branch = config.pr_source_branch
    {
      { source_branch: } => 'title',
      { title: } => 'source_branch',
      { title:, source_branch:, reviewer_ids: [ 999_999_999 ] } => 'reviewer_ids',
      { title:, source_branch:, label_ids: 'x' } => 'label_ids'
    }.each do |body, field|
      resp = post(sandbox, body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', field), "#{field}: #{resp.body}"
      assert_matches_spec resp, :post, PULLS
    end

    resp = post(sandbox, { title:, source_branch: 'no-such-branch-e2e' })
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :post, PULLS
  end

  def test_update_pull_validation
    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}"
      { { title: '' } => 'title', { state: 'merged' } => 'state', { reviewer_ids: [ 'a' ] } => 'reviewer_ids' }.each do |body, field|
        resp = patch(url, body)
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', field), "#{field}: #{resp.body}"
        assert_matches_spec resp, :patch, PULL
      end
    end

    resp = patch("#{sandbox}/999999999", { title: 'x' })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :patch, PULL
  end

  def test_pull_comment_lifecycle
    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}/comments"
      created = post(url, { body: 'e2e comment' })
      assert_status 201, created
      assert_matches_spec created, :post, "#{PULL}/comments"
      assert created.header('location').end_with?("/comments/#{created.json['id']}"), created.header('location')
      assert_nil created.json['thread']

      reply = post(url, { body: 'e2e reply', reply_to_id: created.json['id'] })
      assert_status 201, reply
      assert_equal created.json['id'], reply.json['parent_id']

      edited = patch("#{url}/#{created.json['id']}", { body: 'e2e comment edited' })
      assert_status 200, edited
      assert_matches_spec edited, :patch, COMMENT
      assert_equal 'e2e comment edited', edited.json['body']
      assert_includes get(url).json.map { |c| c['body'] }, 'e2e comment edited'

      removed = delete("#{url}/#{created.json['id']}")
      assert_status 204, removed
      assert_matches_spec removed, :delete, COMMENT
      assert_empty get(url).json.map { |c| c['id'] } & [ created.json['id'], reply.json['id'] ], 'replies are deleted with the comment'
    end
  end

  def test_inline_comment_on_diff_line
    with_pull do |pull|
      path, new_line = first_added_line(pull)
      url = "#{sandbox}/#{pull['iid']}/comments"

      created = post(url, { body: 'e2e inline', path:, new_line: })
      assert_status 201, created
      assert_matches_spec created, :post, "#{PULL}/comments"
      thread = created.json['thread']
      refute_nil thread, 'inline comments embed their thread'
      assert_equal [ path, new_line ], thread.values_at('new_path', 'new_line')
      assert_equal thread['id'], created.json['thread_id']

      assert_status 204, delete("#{url}/#{created.json['id']}")
    end
  end

  def test_pull_comment_validation
    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}/comments"
      path, new_line = first_added_line(pull)
      {
        { body: '' } => 'body',
        { body: 'x', reply_to_id: 999_999_999 } => 'reply_to_id',
        { body: 'x', path: } => 'new_line',
        { body: 'x', path:, new_line: 999_999 } => 'path',
        { body: 'x', path: 'no/such/file-e2e', new_line: } => 'path'
      }.each do |body, field|
        resp = post(url, body)
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', field), "#{field}: #{resp.body}"
        assert_matches_spec resp, :post, "#{PULL}/comments"
      end

      %i[patch delete].each do |verb|
        resp = send(verb, "#{url}/999999999", { body: 'x' })
        assert_error resp, 404, 'not_found'
        assert_matches_spec resp, verb, COMMENT
      end
    end
  end

  def test_review_validation
    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}/reviews"
      resp = post(url, { event: 'merge' })
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'event')
      assert_matches_spec resp, :post, "#{PULL}/reviews"

      resp = post(url, { event: 'approve' })
      assert_error resp, 403, 'forbidden'
      assert_matches_spec resp, :post, "#{PULL}/reviews"
    end
  end

  def test_write_endpoints_require_valid_token
    iid = a_pull['iid']
    [
      [ :post, base, PULLS ], [ :patch, "#{base}/#{iid}", PULL ],
      [ :post, "#{base}/#{iid}/comments", "#{PULL}/comments" ],
      [ :patch, "#{base}/#{iid}/comments/1", COMMENT ], [ :delete, "#{base}/#{iid}/comments/1", COMMENT ],
      [ :post, "#{base}/#{iid}/reviews", "#{PULL}/reviews" ]
    ].each do |verb, path, template|
      resp = send(verb, path, {}, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, verb, template
    end
  end

  # --- Auth --------------------------------------------------------------

  def test_endpoints_require_valid_token
    iid = a_pull['iid']
    resp = get(base, token: 'gsk_invalid')
    assert_error resp, 401, 'unauthorized'
    assert_matches_spec resp, :get, PULLS

    [ [ "#{base}/#{iid}", PULL ], *SUBRESOURCES.map { |s| [ "#{base}/#{iid}/#{s}", "#{PULL}/#{s}" ] } ].each do |path, template|
      resp = get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, template
    end
  end

  def test_missing_repo_answers_not_found
    namespace_path = repo_full_path.split('/').first
    resp = get("/namespaces/#{namespace_path}/repos/no-such-repo-e2e/pulls")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, PULLS
  end
end
