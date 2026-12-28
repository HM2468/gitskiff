# frozen_string_literal: true

require_relative '../../../test_helper'
require 'base64'
require 'cgi'
require 'time'

# Repositories: summary, files, commits, compare, members and attachments.
# Branches, tags and releases are covered by refs_test.rb.
# Fixtures: everything is built in-test through IntegrationTests::Fixtures
# (docs/testing/integration_test_plan.md §5) and shared by the class
# (TestCase.shared_fixture) — a fixture repo with commits, a branch and a
# tagged release for the read cases, an empty repo for the no-tree case, and
# a sandbox repo for the commit writes (every write case commits on its own
# branch, kept after the case like all repo data). No env vars. Shas and file paths are derived from
# responses.
class ReposIntegrationTest < IntegrationTests::TestCase
  R = '/namespaces/{namespace_path}/repos/{repo_path}'
  MISSING = 'no-such-repo-itest'
  ZERO_SHA = '0' * 40
  # 1x1 transparent PNG
  PNG = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=')

  # Every read operation, for the auth checks
  READ_OPERATIONS = %w[
    / /tree /contents /blame /files/search /logs_tree /commits /commits/{sha} /compare /members
  ].freeze

  # --- fixtures ----------------------------------------------------------

  # The read-fixture repo (the old API_E2E_REPO): a README commit plus one
  # committed folder file (two commits), an extra branch and a tagged
  # release — every counter the summary asserts on is >= 1.
  shared_fixture(:fixture_repo) do
    repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-repos',
                                                         files: { 'docs/fixture.md' => "fixture doc\n" })
    IntegrationTests::Fixtures.branch(repo, name: 'itest-repos-side')
    IntegrationTests::Fixtures.release(repo, title: 'itest repos release')
    # A team repo has no creator record: the members list shows explicit grants
    repo.repo_members.create!(user: IntegrationTests::Fixtures.create_user('itest-repos-member'),
                              access_level: :developer, invited_by: administrator)
    repo
  end

  def repo_full_path = fixture_repo.path_with_namespace

  # A repo without any commit (the old optional API_E2E_EMPTY_REPO)
  shared_fixture(:empty_repo_url) do
    repo_url(IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-repos-empty', readme: false).path_with_namespace)
  end

  # Write target of the commit cases, created by the token owner; each case
  # commits on its own branch (with_commit_branch), so they never collide
  shared_fixture(:sandbox) do
    repo_url(IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-repos-sandbox').path_with_namespace)
  end

  # --- helpers -----------------------------------------------------------

  # "ns/repo" => /namespaces/ns/repos/repo
  def base = repo_url(repo_full_path)
  def op(suffix) = suffix == '/' ? R : "#{R}#{suffix}"

  def summary
    @summary ||= api_get(base).tap { |r| assert_status 200, r }.json
  end

  def default_branch = summary['default_branch']

  def root_tree
    @root_tree ||= api_get("#{base}/tree").tap { |r| assert_status 200, r }.json
  end

  def a_file = root_tree.dig('tree', 'files').first
  def a_folder = root_tree.dig('tree', 'folders').first

  def recent_commits
    @recent_commits ||= api_get("#{base}/commits", per_page: 2).tap { |r| assert_status 200, r }.json
  end

  def commit_branch_name = "itest/commit-#{SecureRandom.hex(4)}"

  def sandbox_file(branch, path)
    api_get("#{sandbox}/contents", ref: branch, path:)
  end

  # Creates a fresh `itest/` branch from the sandbox default branch, commits a
  # new file onto it and yields the branch and the commit response. The
  # branch stays: repo data is kept for the cases that follow and for
  # tracing the run afterwards.
  def with_commit_branch(path = "itest/#{SecureRandom.hex(4)}.txt")
    branch = commit_branch_name
    created = api_post("#{sandbox}/branches", { name: branch, ref: sandbox_default_branch })
    assert_status 201, created
    resp = api_post("#{sandbox}/commits", {
      branch:, message: 'itest: add file',
      actions: [ { action: 'create', file_path: path, content: "hello itest\n" } ]
    })
    assert_status 201, resp
    yield branch, resp, path
  end

  shared_fixture(:sandbox_default_branch) { api_get(sandbox).tap { |r| assert_status 200, r }.json['default_branch'] }

  # --- GET R -------------------------------------------------------------

  def test_show_repo_summary
    resp = api_get(base)
    assert_status 200, resp
    assert_matches_spec resp, :get, R

    namespace_path = repo_full_path.split('/').first
    assert_equal repo_full_path, resp.json['path']
    assert_equal namespace_path, resp.json.dig('namespace', 'path')
    refute_nil resp.json['default_branch']
    assert_equal resp.json['default_branch'], resp.json['ref'], 'ref defaults to the default branch'
    %w[commits_count branches_count tags_count releases_count].each do |key|
      assert_operator resp.json[key], :>=, 1, "fixture repo needs #{key} >= 1"
    end
  end

  def test_show_at_a_tag
    tag = api_get("#{base}/tags").json.first

    resp = api_get(base, ref: tag['name'])
    assert_status 200, resp
    assert_equal tag['name'], resp.json['ref']
  end

  def test_hidden_or_missing_repo_answers_not_found
    namespace_path = repo_full_path.split('/').first
    [ "/namespaces/#{namespace_path}/repos/#{MISSING}", "/namespaces/no-such-namespace-itest/repos/#{MISSING}" ].each do |path|
      resp = api_get(path)
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :get, R
      assert_error api_get("#{path}/branches"), 404, 'not_found'
    end
  end

  def test_read_operations_require_valid_token
    READ_OPERATIONS.each do |suffix|
      path = "#{base}#{suffix == '/' ? '' : suffix.sub('{sha}', ZERO_SHA)}"
      resp = api_get(path, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, op(suffix)
    end
  end

  def test_old_repos_prefix_is_gone
    [ token, nil ].each do |tok|
      resp = api_get("/repos/#{repo_full_path}", token: tok)
      assert_error resp, 404, 'not_found'
    end
  end

  # --- GET R/tree --------------------------------------------------------

  def test_tree_root
    resp = api_get("#{base}/tree")
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/tree')

    assert_equal default_branch, resp.json['ref']
    refute resp.json['file_list_empty']
    refute_empty resp.json.dig('tree', 'files') + resp.json.dig('tree', 'folders')
    refute_nil resp.json.dig('recent_commit', 'id')
  end

  def test_tree_subfolder
    folder = a_folder

    resp = api_get("#{base}/tree", path: folder['raw_path'])
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/tree')
    assert_equal folder['raw_path'], resp.json['path']
    assert resp.json['up_dir']
  end

  def test_tree_unknown_ref
    resp = api_get("#{base}/tree", ref: 'no-such-ref-itest')
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, op('/tree')
  end

  # --- GET R/contents ----------------------------------------------------

  def test_contents_json
    file = a_file

    resp = api_get("#{base}/contents", path: file['raw_path'])
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/contents')
    assert_equal file['raw_path'], resp.json['path']
    assert_equal file['blob_id'], resp.json['sha']
  end

  def test_contents_raw_bytes
    file = a_file
    size = api_get("#{base}/contents", path: file['raw_path']).json['size']

    resp = api_get("#{base}/contents", path: file['raw_path'], accept: 'application/octet-stream')
    assert_status 200, resp
    assert_includes resp.header('content-type'), 'application/octet-stream'
    assert_equal size, resp.body.bytesize
  end

  def test_contents_errors
    resp = api_get("#{base}/contents")
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :get, op('/contents')

    resp = api_get("#{base}/contents", path: 'no/such/file-itest')
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, op('/contents')

    assert_error api_get("#{base}/contents", path: a_file['raw_path'], ref: 'no-such-ref-itest'), 404, 'not_found'
  end

  # --- GET R/files/search ------------------------------------------------

  def test_files_search
    file = a_file

    resp = api_get("#{base}/files/search", q: file['name'].upcase)
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/files/search')
    assert_equal file['raw_path'], resp.json.first['path'], 'exact name match ranks first'

    assert_empty api_get("#{base}/files/search", q: 'zzz-itest-no-match').json
  end

  def test_files_search_requires_q
    resp = api_get("#{base}/files/search")
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is missing' ], resp.json.dig('error', 'details', 'q')
    assert_matches_spec resp, :get, op('/files/search')
  end

  # --- GET R/logs_tree ---------------------------------------------------

  def test_logs_tree
    resp = api_get("#{base}/logs_tree")
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/logs_tree')

    names = (root_tree.dig('tree', 'files') + root_tree.dig('tree', 'folders')).map { |e| e['name'] }
    refute_empty resp.json['logs_tree']
    assert_empty resp.json['logs_tree'].keys - names, 'entries are keyed by tree entry names'
  end

  def test_logs_tree_offset_past_the_end
    resp = api_get("#{base}/logs_tree", offset: 100_000)
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/logs_tree')
    assert_empty resp.json['logs_tree']
  end

  # --- GET R/commits -----------------------------------------------------

  def test_commits_list
    resp = api_get("#{base}/commits")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, op('/commits')

    assert_equal summary['commits_count'], resp.header('x-total-count').to_i
    dates = resp.json.map { |c| Time.zone.parse(c['committed_date']) }
    assert_equal dates.sort.reverse, dates, 'newest first'
  end

  def test_commits_paginate
    second = api_get("#{base}/commits", per_page: 1, page: 2)
    assert_status 200, second
    assert_equal recent_commits[1]['id'], second.json.first['id']
    assert_includes second.header('link').to_s, 'rel="prev"'
  end

  def test_commit_graph_uses_the_requested_branch
    branch = 'itest-repos-side'
    resp = api_get("#{base}/commits/graph", ref: branch)
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/commits/graph')
    assert_equal branch, resp.json['ref']
    assert_equal fixture_repo.repository.commit(branch).id, resp.json.dig('commits', 0, 'id')
    assert_nil resp.json['next_cursor']

    assert_error api_get("#{base}/commits/graph", ref: 'no-such-ref-itest'), 404, 'not_found'
  end

  def test_commits_filters
    path = api_get("#{base}/commits", path: a_file['raw_path'])
    assert_status 200, path
    assert_matches_spec path, :get, op('/commits')
    refute_empty path.json
    assert_operator path.header('x-total-count').to_i, :<=, summary['commits_count']

    old = api_get("#{base}/commits", until: '2000-01-01')
    assert_status 200, old
    assert_empty old.json
    assert_equal '0', old.header('x-total-count')
  end

  def test_commit_show_with_files
    sha = recent_commits.first['id']

    resp = api_get("#{base}/commits/#{sha}")
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/commits/{sha}')
    assert_equal sha, resp.json['id']
    assert_kind_of Array, resp.json['files']

    assert_equal sha, api_get("#{base}/commits/#{sha[0, 8]}").json&.dig('id'), 'short shas resolve'
  end

  # --- POST R/commits (sandbox) -----------------------------------------

  def test_create_commit
    with_commit_branch do |branch, resp, path|
      assert_matches_spec resp, :post, op('/commits')
      assert_equal 'itest: add file', resp.json['title']
      assert_equal me['username'], resp.json.dig('author', 'username')
      assert resp.header('location').to_s.end_with?("/commits/#{resp.json['id']}")

      file = sandbox_file(branch, path)
      assert_status 200, file
      assert_equal "hello itest\n", file.json['content']
      assert_equal resp.json['id'], api_get("#{sandbox}/branch", name: branch).json.dig('commit', 'id')
    end
  end

  def test_create_commit_actions
    with_commit_branch do |branch, created, path|
      moved = "#{path}.moved"
      binary = path.sub(/\.txt\z/, '.png')
      resp = api_post("#{sandbox}/commits", {
        branch:, message: 'itest: several actions',
        actions: [
          { action: 'update', file_path: path, content: "changed\n", last_commit_id: created.json['id'] },
          { action: 'create', file_path: binary, content: Base64.strict_encode64(PNG), encoding: 'base64' }
        ]
      })
      assert_status 201, resp
      assert_equal "changed\n", sandbox_file(branch, path).json['content']
      assert_equal PNG.bytesize, sandbox_file(branch, binary).json['size']

      resp = api_post("#{sandbox}/commits", {
        branch:, message: 'itest: move, chmod, delete',
        actions: [
          { action: 'move', previous_path: path, file_path: moved },
          { action: 'chmod', file_path: moved, execute_filemode: true },
          { action: 'delete', file_path: binary }
        ]
      })
      assert_status 201, resp
      assert_error sandbox_file(branch, path), 404, 'not_found'
      assert_error sandbox_file(branch, binary), 404, 'not_found'
      assert_equal "changed\n", sandbox_file(branch, moved).json['content']
    end
  end

  def test_create_commit_conflicts
    with_commit_branch do |branch, created, path|
      # The file changed after last_commit_id
      api_post("#{sandbox}/commits", { branch:, message: 'itest: bump',
                                       actions: [ { action: 'update', file_path: path, content: "v2\n" } ] })
        .then { |r| assert_status 201, r }
      parent = api_get("#{sandbox}/commits/#{created.json['id']}").json['parent_ids']&.first || ZERO_SHA
      resp = api_post("#{sandbox}/commits", {
        branch:, message: 'itest: stale',
        actions: [ { action: 'update', file_path: path, content: "v3\n", last_commit_id: parent } ]
      })
      assert_error resp, 409, 'conflict'
      assert_matches_spec resp, :post, op('/commits')
      assert_equal "v2\n", sandbox_file(branch, path).json['content']

      # Without last_commit_id the change applies unconditionally
      resp = api_post("#{sandbox}/commits", { branch:, message: 'itest: overwrite',
                                              actions: [ { action: 'update', file_path: path, content: "v3\n" } ] })
      assert_status 201, resp
      assert_equal "v3\n", sandbox_file(branch, path).json['content']

      # Creating an existing file fails
      resp = api_post("#{sandbox}/commits", { branch:, message: 'itest',
                                              actions: [ { action: 'create', file_path: path, content: 'x' } ] })
      assert_error resp, 422, 'validation_failed'
    end
  end

  def test_create_commit_validation
    url = "#{sandbox}/commits"
    file = [ { action: 'create', file_path: 'itest/x.txt', content: 'x' } ]
    [
      { message: 'm', actions: file },
      { branch: 'itest/x', actions: file },
      { branch: 'itest/x', message: 'm' },
      { branch: 'itest/x', message: 'm', actions: [] },
      { branch: 'itest/x', message: 'm', actions: [ { action: 'rename', file_path: 'a' } ] },
      { branch: 'itest/x', message: 'm', actions: [ { action: 'create', file_path: 'a' } ] },
      { branch: 'itest/x', message: 'm', actions: [ { action: 'move', file_path: 'a' } ] },
      { branch: 'itest/x', message: 'm', actions: [ { action: 'create', file_path: 'a', content: 'x', encoding: 'hex' } ] },
      { branch: 'itest/x', message: 'm', actions: [ { action: 'chmod', file_path: 'a' } ] },
      { branch: 'itest/x', message: 'm', actions: Array.new(101) { |i| { action: 'delete', file_path: "f#{i}" } } }
    ].each do |body|
      resp = api_post(url, body)
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, op('/commits')
    end
  end

  def test_create_commit_on_unknown_branch
    resp = api_post("#{sandbox}/commits", {
      branch: 'itest/no-such-branch', message: 'itest',
      actions: [ { action: 'create', file_path: 'itest/x.txt', content: 'x' } ]
    })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :post, op('/commits')
  end

  def test_create_commit_requires_token
    resp = api_post("#{sandbox}/commits", { branch: 'x', message: 'x', actions: [] }, token: nil)
    assert_error resp, 401, 'unauthorized'
  end

  def test_commit_show_unknown_sha
    resp = api_get("#{base}/commits/#{ZERO_SHA}")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, op('/commits/{sha}')
  end

  # --- GET R/compare -----------------------------------------------------

  def test_compare_parent_to_head
    head = recent_commits.first
    parent = head['parent_ids'].first

    resp = api_get("#{base}/compare", base: parent, head: head['id'])
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/compare')
    assert_equal head['id'], resp.json['head_sha']
    assert_equal parent, resp.json['merge_base_sha']
    assert_equal 1, resp.json['total_commits']
    assert_equal [ head['id'] ], resp.json['commits'].map { |c| c['id'] }
  end

  def test_compare_branches_by_name
    resp = api_get("#{base}/compare", base: default_branch, head: default_branch)
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/compare')
    assert_equal 0, resp.json['total_commits']
  end

  def test_compare_requires_base_and_head
    { base: { head: default_branch }, head: { base: default_branch } }.each do |missing, params|
      resp = api_get("#{base}/compare", **params)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is missing' ], resp.json.dig('error', 'details', missing.to_s)
      assert_matches_spec resp, :get, op('/compare')
    end
  end

  # --- GET R/members -----------------------------------------------------

  def test_members_are_listed_with_access_level
    resp = api_get("#{base}/members")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, op('/members')

    refute_empty resp.json
    assert(resp.json.all? { |m| m['repo_id'] == summary['id'] })
    assert_includes resp.json.map { |m| m['access_level'] }, 'developer'
  end

  # --- Empty repo --------------------------------------------------------

  def test_empty_repo_has_no_tree
    url = empty_repo_url
    assert_nil api_get(url).json['default_branch']

    %w[/tree /logs_tree].each do |suffix|
      resp = api_get("#{url}#{suffix}")
      assert_error resp, 404, 'not_found'
      assert_matches_spec resp, :get, op(suffix)
    end
    assert_error api_get("#{url}/contents", path: 'README.md'), 404, 'not_found'
  end

  # --- POST / DELETE R/attachments ----------------------------------------

  def test_upload_attachment
    resp = api_post("#{base}/attachments", form: { file: upload_file(PNG, filename: 'itest.png', content_type: 'image/png') })
    assert_status 201, resp
    assert_matches_spec resp, :post, op('/attachments')
    assert_equal({ 'name' => 'itest.png', 'size' => PNG.bytesize }, resp.json.slice('name', 'size'))
    refute_empty resp.json['url']
  end

  def test_upload_attachment_requires_file
    resp = api_post("#{base}/attachments", form: { note: 'no file' })
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :post, op('/attachments')
  end

  def test_delete_unknown_attachment
    resp = api_delete("#{base}/attachments/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :delete, op('/attachments/{id}')
  end
end
