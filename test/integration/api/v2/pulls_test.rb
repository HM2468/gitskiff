# frozen_string_literal: true

require_relative '../../../test_helper'

# Pull requests: /namespaces/{namespace_path}/repos/{repo_path}/pulls[/{iid}/...].
# Fixtures (shared by the whole class, see TestCase.shared_fixture): the read
# board is a demo-team repo with three PRs in the three states (open with a
# reviewer, merged, closed) opened through the pull_request builder; the
# merged / closed states are produced deterministically via the merge service
# and the close API under test. Nothing else is ever opened there, so the
# list counts stay exact. Write cases work in a separate sandbox repo and open
# their own `itest` pull request per call from a fresh single-commit branch —
# never reused, so there is nothing to clean up (pull requests cannot be
# deleted). Iids, titles and authors are derived from the list response.
class PullsIntegrationTest < IntegrationTests::TestCase
  PULLS = '/namespaces/{namespace_path}/repos/{repo_path}/pulls'
  PULL  = "#{PULLS}/{iid}".freeze
  COMMENT = "#{PULL}/comments/{id}".freeze
  SUBRESOURCES = %w[commits files comments reviews].freeze
  STATES = %w[open merged closed].freeze

  # Read board repo / write sandbox; create_repo uniquifies the path when an
  # earlier run of the class took it (cases are non-transactional).
  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-pulls') }
  shared_fixture(:sandbox_repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-pulls-write') }

  def base = "#{repo_url(repo.path_with_namespace)}/pulls"
  def sandbox = "#{repo_url(sandbox_repo.path_with_namespace)}/pulls"

  # The open PR (by alice, reviewed by bob) carries the seeded comment thread
  # and is the row every detail / subresource assertion targets. The merged PR
  # is authored and merged by bob (manager — the merge service requires
  # repo-admin access, and a second author gives the author filter something
  # to exclude); the closed PR is closed through the API under test.
  shared_fixture(:board) do
    open   = IntegrationTests::Fixtures.pull_request(repo, title: 'itest open pull request', reviewers: [ bob ])
    seed_board_comments!(open)
    merged = IntegrationTests::Fixtures.pull_request(repo, user: bob, title: 'itest merged pull request')
    merge_pull!(merged)
    closed = IntegrationTests::Fixtures.pull_request(repo, title: 'itest closed pull request')
    close_pull!(closed)
    { open:, merged:, closed: }
  end

  # One conversation comment plus one reply on the open PR, so the comment
  # count / ordering assertions count something.
  def seed_board_comments!(pull)
    created = api_post("#{base}/#{pull.iid}/comments", { body: 'itest board comment' })
    assert_status 201, created
    replied = api_post("#{base}/#{pull.iid}/comments", { body: 'itest board reply', reply_to_id: created.json['id'] })
    assert_status 201, replied
  end

  # Merging has no API endpoint (Web-only), so the merged board PR goes through
  # the same merge service the Web merge action uses.
  def merge_pull!(pull)
    result = Repos::PullRequests::MergeService.new(pull.repo, bob, { merge_type: 'merge' }).call(pull)
    assert result.success?, "fixture merge of !#{pull.iid} failed: #{result.message}"
    pull.reload
  end

  def close_pull!(pull)
    closed = api_patch("#{base}/#{pull.iid}", { state: 'closed' })
    assert_status 200, closed
  end

  def all_pulls
    @all_pulls ||= begin
      board
      api_get(base, state: 'all', per_page: 100).tap { |r| assert_status 200, r }.json
    end
  end

  # The board's open PR as its list row
  def a_pull
    @a_pull ||= all_pulls.find { |pr| pr['iid'] == board[:open].iid } ||
                flunk("board PR !#{board[:open].iid} is not listed")
  end

  def detail
    @detail ||= api_get("#{base}/#{a_pull['iid']}").tap { |r| assert_status 200, r }.json
  end

  # A fresh sandbox branch carrying one commit the default branch lacks
  def commit_source_branch!
    name = "itest-pr-#{SecureRandom.hex(4)}"
    IntegrationTests::Fixtures.commit(sandbox_repo, branch: name,
                                          files: [ { method: 'add', path: "itest/#{name}.md",
                                                     content: "fixture commit #{name}\n" } ],
                                          message: "itest: #{name}")
    name
  end

  # A stable source branch for validation bodies that need a real branch
  shared_fixture(:pr_source_branch) { commit_source_branch! }

  # Opens a pull request through the API under test from its own fresh source
  # branch. Branches are never reused, so no duplicate-PR conflict can happen
  # and no cleanup is needed. Yields the created body, response and branch.
  def with_pull(**attrs)
    source  = commit_source_branch!
    created = api_post(sandbox, { title: "itest pull request #{source}", source_branch: source }.merge(attrs))
    assert_status 201, created
    yield created.json, created, source
  end

  # [path, new_line] of the first added line in the pull request's diff
  def first_added_line(pull)
    api_get("#{sandbox}/#{pull['iid']}/files", per_page: 100).json.each do |file|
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
    flunk 'pull request diff has no added line'
  end

  # --- GET pulls ---------------------------------------------------------

  def test_list_all_states
    board
    resp = api_get(base, state: 'all', per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, PULLS

    refute_empty resp.json
    assert(resp.json.all? { |pr| pr.dig('repo', 'path') == repo.path_with_namespace })
    assert_equal resp.json.size, resp.header('x-total-count').to_i
  end

  def test_states_partition_all
    board
    counts = STATES.to_h do |state|
      resp = api_get(base, state:, per_page: 100)
      assert_status 200, resp
      assert_matches_spec resp, :get, PULLS
      flags = resp.json.map { |pr| pr.values_at('is_opened', 'is_merged', 'is_closed') }
      assert(flags.all? { |f| f == STATES.map { |s| s == state } }, "state=#{state} returns only #{state} PRs")
      [ state, resp.header('x-total-count').to_i ]
    end
    assert_equal all_pulls.size, counts.values.sum
    assert_equal counts['open'], api_get(base).header('x-total-count').to_i, 'state defaults to open'
  end

  def test_author_filter
    author = a_pull.dig('author', 'username')

    resp = api_get(base, state: 'all', author:, per_page: 100)
    assert_status 200, resp
    assert_includes resp.json.map { |pr| pr['id'] }, a_pull['id']
    assert(resp.json.all? { |pr| pr.dig('author', 'username') == author })

    assert_empty api_get(base, state: 'all', author: 'no-such-user-itest').json, 'unknown authors match nothing'
  end

  def test_reviewer_filter_matches_detail_reviewers
    reviewer = detail['reviewers'].first&.dig('user', 'username') or flunk('the board PR always has a reviewer')

    resp = api_get(base, state: 'all', reviewer:, per_page: 100)
    assert_status 200, resp
    assert_includes resp.json.map { |pr| pr['id'] }, a_pull['id']
  end

  def test_search_and_sort
    found = api_get(base, state: 'all', search: a_pull['title'], per_page: 100).json
    assert_includes found.map { |pr| pr['id'] }, a_pull['id']
    assert_empty api_get(base, state: 'all', search: 'zzz-itest-no-match').json

    asc = api_get(base, state: 'all', direction: 'asc', per_page: 100).json.map { |pr| pr['created_at'] }
    assert_equal asc.sort, asc
    updated = api_get(base, state: 'all', sort: 'updated', per_page: 100).json.map { |pr| pr['updated_at'] }
    assert_equal updated.sort.reverse, updated
  end

  def test_list_rejects_invalid_enums
    { state: 'opened', sort: 'title', direction: 'up' }.each do |name, value|
      resp = api_get(base, name => value)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', name.to_s)
      assert_matches_spec resp, :get, PULLS
    end
  end

  # --- GET pulls/{iid} ---------------------------------------------------

  def test_show_matches_list_row
    resp = api_get("#{base}/#{a_pull['iid']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, PULL

    keys = %w[id iid title state author source_branch target_branch]
    assert_equal a_pull.slice(*keys), resp.json.slice(*keys)
    assert resp.json['html_url'].end_with?("/#{repo.path_with_namespace}/pull/#{a_pull['iid']}"), resp.json['html_url']
    refute_nil resp.json.dig('head', 'sha')
    refute_nil resp.json.dig('base', 'sha')
  end

  def test_show_unknown_iid
    resp = api_get("#{base}/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, PULL
    SUBRESOURCES.each { |sub| assert_error api_get("#{base}/999999999/#{sub}"), 404, 'not_found' }
  end

  # --- GET pulls/{iid}/commits|files|comments|reviews --------------------

  def test_commits_match_detail
    resp = api_get("#{base}/#{a_pull['iid']}/commits", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{PULL}/commits"

    assert_equal detail['commits_count'], resp.header('x-total-count').to_i
    assert_equal detail.dig('head', 'sha'), resp.json.first&.dig('id'), 'newest commit is the head'
  end

  def test_files_list_changed_paths
    resp = api_get("#{base}/#{a_pull['iid']}/files", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{PULL}/files"

    refute_empty resp.json, 'the fixture PR always carries a diff'
    assert(resp.json.all? { |f| f['new_path'].to_s != '' || f['old_path'].to_s != '' })
  end

  def test_comments_count_matches_detail
    resp = api_get("#{base}/#{a_pull['iid']}/comments", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{PULL}/comments"

    assert_operator resp.header('x-total-count').to_i, :>=, detail['comment_count'].to_i
    ids = resp.json.map { |c| c['id'] }
    assert_equal ids.sort, ids, 'oldest first'
  end

  def test_reviews_list_submitted_reviews_and_detail_reviewers_carry_verdicts
    resp = api_get("#{base}/#{a_pull['iid']}/reviews", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, "#{PULL}/reviews"

    pull = PullRequest.find(a_pull['id'])
    assert_equal pull.pr_reviews.submitted.count, resp.header('x-total-count').to_i
    # The board's reviewer has not reviewed: the API carries null, like the model
    verdicts = pull.review_verdicts
    detail['reviewers'].each do |reviewer|
      expected = verdicts[reviewer.dig('user', 'id')]
      expected ? assert_equal(expected, reviewer['verdict']) : assert_nil(reviewer['verdict'])
    end
  end

  # --- writes ------------------------------------------------------------

  def test_create_update_close_and_reopen_pull
    with_pull(body: 'itest body', draft: true) do |pull, created, source|
      assert_matches_spec created, :post, PULLS
      assert created.header('location').end_with?("/pulls/#{pull['iid']}"), created.header('location')
      assert_equal 'itest body', pull['body']
      assert pull['is_draft']
      assert pull['is_opened']
      assert pull.dig('source_branch', 'name').end_with?(":#{source}")

      url = "#{sandbox}/#{pull['iid']}"
      patched = api_patch(url, { title: "#{pull['title']}-edited", body: 'edited by itest', draft: false })
      assert_status 200, patched
      assert_matches_spec patched, :patch, PULL
      assert_equal "#{pull['title']}-edited", patched.json['title']
      assert_equal 'edited by itest', patched.json['body']
      refute patched.json['is_draft']
      assert_equal patched.json.slice('title', 'body', 'is_draft'), api_get(url).json.slice('title', 'body', 'is_draft')

      closed = api_patch(url, { state: 'closed' })
      assert_status 200, closed
      assert_matches_spec closed, :patch, PULL
      assert closed.json['is_closed']

      reopened = api_patch(url, { state: 'open' })
      assert_status 200, reopened
      assert reopened.json['is_opened']
    end
  end

  def test_create_pull_validation
    title = "itest-#{Time.now.to_i}"
    source_branch = pr_source_branch
    {
      { source_branch: } => 'title',
      { title: } => 'source_branch',
      { title:, source_branch:, reviewer_ids: [ 999_999_999 ] } => 'reviewer_ids',
      { title:, source_branch:, label_ids: 'x' } => 'label_ids'
    }.each do |body, field|
      resp = api_post(sandbox, body)
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', field), "#{field}: #{resp.body}"
      assert_matches_spec resp, :post, PULLS
    end

    resp = api_post(sandbox, { title:, source_branch: 'no-such-branch-itest' })
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :post, PULLS
  end

  def test_update_pull_validation
    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}"
      { { title: '' } => 'title', { state: 'merged' } => 'state', { reviewer_ids: [ 'a' ] } => 'reviewer_ids' }.each do |body, field|
        resp = api_patch(url, body)
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', field), "#{field}: #{resp.body}"
        assert_matches_spec resp, :patch, PULL
      end
    end

    resp = api_patch("#{sandbox}/999999999", { title: 'x' })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :patch, PULL
  end

  def test_pull_comment_lifecycle
    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}/comments"
      created = api_post(url, { body: 'itest comment' })
      assert_status 201, created
      assert_matches_spec created, :post, "#{PULL}/comments"
      assert created.header('location').end_with?("/comments/#{created.json['id']}"), created.header('location')
      assert_nil created.json['thread']

      reply = api_post(url, { body: 'itest reply', reply_to_id: created.json['id'] })
      assert_status 201, reply
      assert_equal created.json['id'], reply.json['parent_id']

      edited = api_patch("#{url}/#{created.json['id']}", { body: 'itest comment edited' })
      assert_status 200, edited
      assert_matches_spec edited, :patch, COMMENT
      assert_equal 'itest comment edited', edited.json['body']
      assert_includes api_get(url).json.map { |c| c['body'] }, 'itest comment edited'

      removed = api_delete("#{url}/#{created.json['id']}")
      assert_status 204, removed
      assert_matches_spec removed, :delete, COMMENT
      assert_empty api_get(url).json.map { |c| c['id'] } & [ created.json['id'], reply.json['id'] ], 'replies are deleted with the comment'
    end
  end

  def test_inline_comment_on_diff_line
    with_pull do |pull, _created, source|
      path, new_line = first_added_line(pull)
      url = "#{sandbox}/#{pull['iid']}/comments"

      created = api_post(url, { body: 'itest inline', path:, new_line: })
      assert_status 201, created
      assert_matches_spec created, :post, "#{PULL}/comments"
      thread = created.json['thread']
      refute_nil thread, 'inline comments embed their thread'
      assert_equal [ path, new_line ], thread.values_at('new_path', 'new_line')
      assert_equal thread['id'], created.json['thread_id']

      position = DiffPosition.find(thread['id'])
      old_head = position.head_sha
      new_head = IntegrationTests::Fixtures.commit(
        sandbox_repo, branch: source,
        files: [ { method: 'add', path: "itest-extra-#{source}.md", content: "another change\n" } ],
        message: 'itest: move inline position'
      )
      # The PR refresh the push receipt schedules (receipts are processed in
      # the git lane only): it moves the pull head, then the diff positions
      PullRequest::UpdateJob.perform_now(sandbox_repo.id, alice.id, old_head, new_head.id, "refs/heads/#{source}")
      local_pull = PullRequest.find_by!(repo: sandbox_repo, iid: pull['iid'])

      assert_not_equal old_head, position.reload.head_sha
      assert_equal local_pull.reload.diff_refs.head_sha, position.head_sha
      refute position.outdated?, 'an unchanged added line follows the updated diff head'

      assert_status 204, api_delete("#{url}/#{created.json['id']}")
    end
  end

  # { reviewer user_id => verdict } as the API detail lists the reviewers
  def detail_reviewer_verdicts(pull)
    resp = api_get("#{sandbox}/#{pull['iid']}")
    assert_status 200, resp
    resp.json['reviewers'].to_h { |reviewer| [ reviewer.dig('user', 'id'), reviewer['verdict'] ] }
  end

  def test_assigned_reviewer_can_comment_approve_and_request_changes
    with_pull(reviewer_ids: [ bob.id ]) do |pull|
      url = "#{sandbox}/#{pull['iid']}/reviews"
      record = PullRequest.find(pull['id'])
      comment = api_post(url, { event: 'comment', body: 'I left a review note.' }, token: token_for(bob))
      assert_status 200, comment
      assert_matches_spec comment, :post, "#{PULL}/reviews"
      assert_equal 'commented', comment.json['state']
      summary = Comment.find_by!(repo_id: sandbox_repo.id, target: record, author: bob, body: 'I left a review note.')
      assert_equal summary.id, record.pr_reviews.find(comment.json['id']).root_comment_id
      assert_nil record.review_verdicts[bob.id], 'a comment is no verdict'
      assert_nil detail_reviewer_verdicts(pull)[bob.id], 'the detail carries no verdict for a comment'

      approved = api_post(url, { event: 'approve' }, token: token_for(bob))
      assert_status 200, approved
      assert_matches_spec approved, :post, "#{PULL}/reviews"
      assert_equal 'approved', approved.json['state']
      refute approved.json['superseded']
      assert_equal record.diff_refs.head_sha, approved.json['review_head_sha']
      assert_equal 'approved', record.review_verdicts[bob.id]
      assert_equal 'approved', detail_reviewer_verdicts(pull)[bob.id], 'the detail reviewers carry the verdict'

      changes = api_post(url, { event: 'request_changes', body: 'Please revise this.' }, token: token_for(bob))
      assert_status 200, changes
      assert_equal 'changes_requested', changes.json['state']
      assert record.blocking_reviewers.exists?(user_id: bob.id), 'request changes straight after approving'
      assert_equal 'changes_requested', detail_reviewer_verdicts(pull)[bob.id]

      listed = api_get(url, per_page: 100)
      assert_matches_spec listed, :get, "#{PULL}/reviews"
      assert_equal [ false, true, false ], listed.json.map { |r| r['superseded'] }, 'the approval is superseded'
    end
  end

  def test_review_for_an_older_commit_id_answers_409
    with_pull(reviewer_ids: [ bob.id ]) do |pull|
      url = "#{sandbox}/#{pull['iid']}/reviews"
      head = PullRequest.find(pull['id']).diff_refs.head_sha
      stale = api_post(url, { event: 'approve', commit_id: '0' * 40 }, token: token_for(bob))
      assert_error stale, 409, 'conflict'
      assert_matches_spec stale, :post, "#{PULL}/reviews"
      assert_equal [ head ], stale.json.dig('error', 'details', 'head_sha')

      fresh = api_post(url, { event: 'approve', commit_id: head }, token: token_for(bob))
      assert_status 200, fresh
      assert_equal head, fresh.json['review_head_sha']
    end
  end

  def test_pull_request_labels_can_be_updated_through_api
    label = demo_team.labels.create!(name: "iprl-#{SecureRandom.hex(3)}", color: '123ABC')
    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}"
      updated = api_patch(url, { label_ids: [ label.id ], draft: true })
      assert_status 200, updated
      assert_matches_spec updated, :patch, PULL
      assert_equal [ label.id ], updated.json.fetch('labels').map { |item| item['id'] }
      assert updated.json['is_draft']

      labelled = api_get(sandbox, state: 'all', label: label.name, per_page: 100)
      assert_status 200, labelled
      assert_equal [ pull['id'] ], labelled.json.map { |pr| pr['id'] }, 'the label filter matches the labelled PR only'

      removed = api_patch(url, { label_ids: [], draft: false })
      assert_status 200, removed
      assert_empty removed.json.fetch('labels')
      refute removed.json['is_draft']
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
        { body: 'x', path: 'no/such/file-itest', new_line: } => 'path'
      }.each do |body, field|
        resp = api_post(url, body)
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', field), "#{field}: #{resp.body}"
        assert_matches_spec resp, :post, "#{PULL}/comments"
      end

      %i[patch delete].each do |verb|
        resp = public_send("api_#{verb}", "#{url}/999999999", { body: 'x' })
        assert_error resp, 404, 'not_found'
        assert_matches_spec resp, verb, COMMENT
      end
    end
  end

  def test_review_validation
    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}/reviews"
      resp = api_post(url, { event: 'merge' })
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'event')
      assert_matches_spec resp, :post, "#{PULL}/reviews"

      resp = api_post(url, { event: 'approve' })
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
      resp = public_send("api_#{verb}", path, {}, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, verb, template
    end
  end

  # --- linked tickets ------------------------------------------------------

  # A team ticket bound to the sandbox repo — the only kind its pull requests
  # may link (fixtures.ticket passes state_id / repo_id through to the service)
  def sandbox_ticket(title: 'itest linked ticket', **extra)
    IntegrationTests::Fixtures.ticket(team: demo_team, title:, repo_id: sandbox_repo.id, **extra)
  end

  # A resolved state of the team's feature type (the type fixtures.ticket uses)
  def resolved_state_id
    IntegrationTests::Fixtures.ticket_type(demo_team, 'feature').ticket_states.phase_resolved.first!.id
  end

  # The sandbox pull request behind a created body, for fixture writes made
  # outside the API
  def pull_record(pull)
    sandbox_repo.pull_requests.find_by!(iid: pull['iid'])
  end

  # Web page of a team ticket: under its team whichever repository it is
  # bound to (the repository is only the binding)
  def ticket_page(ticket)
    "/#{team_path}/tickets/#{ticket.id}"
  end

  # A team repository of its own for the "bound elsewhere" cases, so the read
  # board repo never gains an issue
  shared_fixture(:elsewhere_repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-pulls-elsewhere') }

  def test_detail_lists_linked_tickets_open_first
    with_pull do |pull|
      open     = sandbox_ticket
      finished = sandbox_ticket(state_id: resolved_state_id)
      recycled = sandbox_ticket
      [ recycled, finished, open ].each { |ticket| pull_record(pull).add_relate_ticket_by_id(ticket.id, alice) }
      recycled.soft_delete!(alice.id)

      resp = api_get("#{sandbox}/#{pull['iid']}")
      assert_status 200, resp
      assert_matches_spec resp, :get, PULL
      assert_equal [ open.id, finished.id ], resp.json['tickets'].map { |t| t['id'] },
                   'open tickets come first; a recycled ticket is not listed'
      row = resp.json['tickets'].first
      assert_equal %w[html_url id ident phase title], row.keys.sort
      assert_equal open.ident, row['ident']
      assert_equal open.title, row['title']
      assert_equal 'not_started', row['phase']
      assert row['html_url'].end_with?(ticket_page(open)), row['html_url']
      assert_equal 'resolved', resp.json['tickets'].last['phase']
    end
  end

  def test_create_and_update_link_tickets_as_a_full_set
    first, second, third = sandbox_ticket, sandbox_ticket, sandbox_ticket

    with_pull(related_ticket_ids: [ first.id, second.id.to_s ]) do |pull, created|
      url = "#{sandbox}/#{pull['iid']}"
      assert_matches_spec created, :post, PULLS
      assert_equal [ first.id, second.id ].sort, created.json['tickets'].map { |t| t['id'] }.sort

      # A full set: the first ticket is left out and so unlinked, the third is added
      resp = api_patch(url, { related_ticket_ids: [ second.id, third.id ] })
      assert_status 200, resp
      assert_matches_spec resp, :patch, PULL
      assert_equal [ second.id, third.id ].sort, resp.json['tickets'].map { |t| t['id'] }.sort
      assert_equal [ second.id, third.id ].sort, pull_record(pull).related_ticket_ids.sort

      # The same set again changes nothing
      resp = api_patch(url, { related_ticket_ids: [ third.id, second.id, third.id ] })
      assert_status 200, resp
      assert_equal [ second.id, third.id ].sort, resp.json['tickets'].map { |t| t['id'] }.sort

      # Another attribute leaves the links alone
      resp = api_patch(url, { title: "#{pull['title']}-edited" })
      assert_status 200, resp
      assert_equal [ second.id, third.id ].sort, resp.json['tickets'].map { |t| t['id'] }.sort

      # An empty set unlinks every ticket
      resp = api_patch(url, { related_ticket_ids: [] })
      assert_status 200, resp
      assert_equal [], resp.json['tickets']
      assert_equal [], pull_record(pull).related_ticket_ids
    end
  end

  # A linked ticket that was bound to another repository afterwards stays
  # listed (its page stays the team's, whatever repository it is bound to)
  # and accepted while it is linked — the user sees it and may remove it —
  # but cannot be linked again once it is gone
  def test_linked_ticket_bound_to_another_repository_stays_until_unlinked
    ticket = sandbox_ticket
    with_pull(related_ticket_ids: [ ticket.id ]) do |pull|
      url = "#{sandbox}/#{pull['iid']}"

      resp = Tickets::UpdateService.new(demo_team, alice, { id: ticket.id, ticket: { repo_id: elsewhere_repo.id } }).call
      assert resp.success?, "binding the ticket elsewhere failed: #{resp.message}"

      detail = api_get(url)
      assert_status 200, detail
      assert_equal [ ticket.id ], detail.json['tickets'].map { |t| t['id'] }
      assert detail.json['tickets'].first['html_url'].end_with?(ticket_page(ticket)), detail.body

      kept = api_patch(url, { related_ticket_ids: [ ticket.id ] })
      assert_status 200, kept
      assert_equal [ ticket.id ], kept.json['tickets'].map { |t| t['id'] }

      removed = api_patch(url, { related_ticket_ids: [] })
      assert_status 200, removed
      assert_equal [], removed.json['tickets']
      assert_equal [], pull_record(pull).related_ticket_ids

      again = api_patch(url, { related_ticket_ids: [ ticket.id ] })
      assert_error again, 422, 'validation_failed'
      assert again.json.dig('error', 'details', 'related_ticket_ids'), again.body
      assert_matches_spec again, :patch, PULL
    end
  end

  def test_linked_ticket_ids_validation
    unbound = IntegrationTests::Fixtures.ticket(team: demo_team) # not bound to the repository
    other   = IntegrationTests::Fixtures.ticket(team: demo_team, repo_id: elsewhere_repo.id)

    # Create: an unknown id, a malformed list, a ticket bound to another
    # repository and an unbound team ticket are all refused
    title = "itest-#{SecureRandom.hex(4)}"
    [ [ 999_999_999 ], [ 'x' ], [ other.id ], [ unbound.id ] ].each do |ids|
      resp = api_post(sandbox, { title:, source_branch: pr_source_branch, related_ticket_ids: ids })
      assert_error resp, 422, 'validation_failed'
      assert resp.json.dig('error', 'details', 'related_ticket_ids'), resp.body
      assert_matches_spec resp, :post, PULLS
    end

    with_pull do |pull|
      url = "#{sandbox}/#{pull['iid']}"
      [ [ 999_999_999 ], [ 'x' ], [ 1, 'x' ], [ other.id ], [ unbound.id ] ].each do |ids|
        resp = api_patch(url, { related_ticket_ids: ids })
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', 'related_ticket_ids'), resp.body
        assert_matches_spec resp, :patch, PULL
      end
      assert_equal [], api_get(url).json['tickets']
    end
  end

  # A merged pull request keeps the links it was merged with: the same set
  # is accepted (nothing changes), any other set is refused
  def test_merged_pull_request_keeps_its_ticket_links
    ticket, other = sandbox_ticket, sandbox_ticket
    with_pull(related_ticket_ids: [ ticket.id ]) do |pull|
      merge_pull!(pull_record(pull))
      url = "#{sandbox}/#{pull['iid']}"

      detail = api_get(url)
      assert_status 200, detail
      assert_equal [ ticket.id ], detail.json['tickets'].map { |t| t['id'] }

      same = api_patch(url, { related_ticket_ids: [ ticket.id ] })
      assert_status 200, same
      assert_equal [ ticket.id ], same.json['tickets'].map { |t| t['id'] }

      [ [], [ other.id ], [ ticket.id, other.id ] ].each do |ids|
        resp = api_patch(url, { related_ticket_ids: ids })
        assert_error resp, 422, 'validation_failed'
        assert resp.json.dig('error', 'details', 'related_ticket_ids'), resp.body
        assert_matches_spec resp, :patch, PULL
      end
      assert_equal [ ticket.id ], pull_record(pull).related_ticket_ids
    end
  end

  # A link to a ticket the token owner cannot read (an issue of carol's
  # private personal repository) is neither listed nor changeable: the full
  # set sync of the visible tickets keeps it, and sending its id is refused
  # like any unknown id
  def test_link_to_a_private_ticket_is_hidden_and_kept
    private_repo = IntegrationTests::Fixtures.create_repo(carol, path: 'itest-pulls-private', user: carol)
    created = api_post("#{repo_url(private_repo.path_with_namespace)}/issues", { title: 'itest private issue' },
                       token: token_for(carol))
    assert_status 201, created
    issue_id = created.json['id']
    ticket   = sandbox_ticket

    with_pull(related_ticket_ids: [ ticket.id ]) do |pull|
      record = pull_record(pull)
      record.add_relate_ticket_by_id(issue_id, carol)
      url = "#{sandbox}/#{pull['iid']}"

      detail = api_get(url)
      assert_status 200, detail
      assert_equal [ ticket.id ], detail.json['tickets'].map { |t| t['id'] }

      resp = api_patch(url, { related_ticket_ids: [] })
      assert_status 200, resp
      assert_equal [], resp.json['tickets']
      assert_equal [ issue_id ], record.related_ticket_ids

      refused = api_patch(url, { related_ticket_ids: [ issue_id ] })
      assert_error refused, 422, 'validation_failed'
      assert refused.json.dig('error', 'details', 'related_ticket_ids'), refused.body
      assert_matches_spec refused, :patch, PULL
    end
  end

  # --- Auth --------------------------------------------------------------

  def test_endpoints_require_valid_token
    iid = a_pull['iid']
    resp = api_get(base, token: 'gsk_invalid')
    assert_error resp, 401, 'unauthorized'
    assert_matches_spec resp, :get, PULLS

    [ [ "#{base}/#{iid}", PULL ], *SUBRESOURCES.map { |s| [ "#{base}/#{iid}/#{s}", "#{PULL}/#{s}" ] } ].each do |path, template|
      resp = api_get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, template
    end
  end

  def test_missing_repo_answers_not_found
    resp = api_get("/namespaces/#{team_path}/repos/no-such-repo-itest/pulls")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, PULLS
  end
end
