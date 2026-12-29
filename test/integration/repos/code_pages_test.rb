# frozen_string_literal: true

require_relative '../../test_helper'

# Read-only code browsing pages on the Web: tree, logs_tree, raw, commits,
# commit detail, compare and the compare / diff JSON endpoints. The repo is
# private to a team of its own where bob is a plain member (read access).
# Fixture history on the default branch: the README commit, a commit adding
# docs/, src/ and a binary file, then "itest: bump app" changing
# src/app.txt; branch feature-x adds feature.txt on top.
class RepoCodePagesIntegrationTest < IntegrationTests::TestCase
  include ActiveSupport::Testing::ConstantStubbing

  FEATURE = 'feature-x'
  JSON_HEADERS = { 'Accept' => 'application/json' }.freeze

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-code-pages', members: { bob => TeamRole::MEMBER })
  end
  shared_fixture(:repo) do
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'code-pages', user: administrator,
                                                        files: { 'docs/guide.txt' => "guide line\n",
                                                                 'src/app.txt' => "app version one\n",
                                                                 'src/deep/note.txt' => "deep note\n",
                                                                 'bin.dat' => "\x00\x01\x02binary".b })
    IntegrationTests::Fixtures.commit(repo, branch: repo.default_branch, user: administrator,
                                            message: 'itest: bump app',
                                            files: [ { method: 'update', path: 'src/app.txt', content: "app version two\n" } ])
    IntegrationTests::Fixtures.commit(repo, branch: FEATURE, user: administrator, message: 'itest: add feature file',
                                            files: [ { method: 'add', path: 'feature.txt', content: "feature body\n" } ])
    repo
  end
  shared_fixture(:outsider) { IntegrationTests::Fixtures.create_user('itest-code-outsider') }

  def base = "/#{repo.path_with_namespace}"
  def main = repo.default_branch

  # A fresh repository handle: the fixture's one caches refs
  def repository = Repo.find(repo.id).repository
  def head_commit(ref = main) = repository.commit(ref)

  def tree_json(ref_and_path)
    get "#{base}/tree/#{ref_and_path}", headers: JSON_HEADERS
    assert_response :success
    response.parsed_body
  end

  def blob_id(path) = repository.blob_at(main, path).id

  def test_commit_graph_keeps_the_selected_ref_and_links_to_commit_details
    sign_in bob
    head = head_commit(FEATURE)

    get "#{base}/commits", params: { ref: FEATURE, view: 'graph' }
    assert_response :success
    assert_select 'nav a[aria-current="page"][href*="view=graph"]'
    assert_select "svg a[href='#{base}/commit/#{head.id}']"

    get "#{base}/commits", params: { ref: FEATURE, view: 'graph' }, headers: JSON_HEADERS
    assert_response :success
    graph = response.parsed_body
    assert_equal FEATURE, graph['ref']
    assert_equal head.id, graph.dig('commits', 0, 'id')
    assert_equal head.parent_ids, graph.dig('commits', 0, 'parent_ids')
    assert_equal graph.dig('commits', 0, 'parent_lanes'), graph.dig('commits', 1, 'incoming')

    get "#{base}/commits", params: { ref: 'no-such-ref-itest', view: 'graph' }, headers: JSON_HEADERS
    assert_response :not_found
  end

  def test_commit_graph_load_more_returns_the_next_rows_only
    sign_in bob
    head = head_commit(FEATURE)
    parent = head.parent_ids.first
    graph_params = { ref: FEATURE, view: 'graph' }

    stub_const(Repos::Commits::GraphService, :LIMIT, 1) do
      get "#{base}/commits", params: graph_params
      assert_response :success
      assert_select '[data-commit-graph-target="button"]'
      cursor = css_select('[data-commit-graph-cursor-value]').first['data-commit-graph-cursor-value']
      assert_predicate cursor, :present?

      get "#{base}/commits", params: graph_params.merge(cursor:), xhr: true, headers: { 'Accept' => 'text/html' }
      assert_response :success
      assert_equal 'true', response.headers['X-Commit-Graph-Has-More']
      assert_select "svg a[href='#{base}/commit/#{parent}']"
      assert_select "svg a[href='#{base}/commit/#{head.id}']", count: 0
      assert_select '[data-controller="commit-graph"]', count: 0
    end
  end

  # --- tree / logs_tree ------------------------------------------------------

  def test_repo_without_git_storage_shows_empty_setup
    empty_repo = IntegrationTests::Fixtures.create_repo(team, path: 'missing-git-storage', readme: false, user: administrator)
    empty_repo.repository.raw_repository.remove
    empty_repo.repository.expire_exists_cache

    sign_in bob
    get "/#{empty_repo.path_with_namespace}"

    assert_response :success
    assert_select '[data-controller="empty-setup"]'
    assert_includes response.body, empty_repo.http_url_to_repo
  end

  def test_tree_lists_folders_and_files_of_root_and_subdir
    sign_in bob
    root = tree_json(main)
    assert_equal main, root['ref']
    assert_equal %w[docs src], root.dig('tree', 'folders').map { |f| f['name'] }.sort
    assert_includes root.dig('tree', 'files').map { |f| f['name'] }, 'bin.dat'
    assert_equal head_commit.id, root.dig('recent_commit', 'id')

    sub = tree_json("#{main}/src")
    assert_equal 'src', sub['path']
    assert_equal [ [ 'app.txt', 'src/app.txt' ] ], sub.dig('tree', 'files').map { |f| [ f['name'], f['raw_path'] ] }
    assert_equal [ [ 'deep', 'src/deep' ] ], sub.dig('tree', 'folders').map { |f| [ f['name'], f['raw_path'] ] }
    assert sub['up_dir']
    assert_equal 'itest: bump app', sub.dig('recent_commit', 'title')

    get "#{base}/tree/#{main}/src"
    assert_response :success
    assert_includes response.body, 'app.txt'

    get "#{base}/tree/#{FEATURE}", headers: JSON_HEADERS
    assert_includes response.parsed_body.dig('tree', 'files').map { |f| f['name'] }, 'feature.txt'
  end

  def test_tree_unknown_ref_is_not_found
    sign_in bob
    get "#{base}/tree/no-such-ref-itest", headers: JSON_HEADERS
    assert_response :not_found

    get "#{base}/tree/no-such-ref-itest"
    assert_response :not_found
  end

  def test_logs_tree_gives_the_latest_commit_per_entry
    sign_in bob
    get "#{base}/logs_tree/#{main}"
    assert_response :success
    logs = response.parsed_body['logs_tree']
    assert_equal 'itest: bump app', logs.dig('src', 'commit', 'title')
    assert_equal head_commit.id, logs.dig('src', 'commit', 'id')
    refute_equal head_commit.id, logs.dig('docs', 'commit', 'id'), 'docs/ was last touched by an older commit'
    assert_equal logs.dig('docs', 'commit', 'id'), logs.dig('bin.dat', 'commit', 'id')

    get "#{base}/logs_tree/#{main}/src"
    assert_response :success
    assert_equal head_commit.id, response.parsed_body.dig('logs_tree', 'src/app.txt', 'commit', 'id')

    get "#{base}/logs_tree/no-such-ref-itest"
    assert_response :not_found
  end

  # --- commit diff -------------------------------------------------------------

  def test_commit_page_loads_one_diff_view_in_pages
    sign_in bob
    commit = head_commit
    page = "#{base}/commit/#{commit.id}"
    preview = { from: commit.parent_id, to: commit.id, single: 1 }

    %w[unified split].each do |view|
      get page, params: { view: }
      assert_response :success
      assert_select '#compare-panel-files [data-file-path="src/app.txt"]'
      assert_select "a.dropdown-item[aria-current='true'][href='#{page}?view=#{view}']"

      get "#{base}/diffs/pull_preview", params: preview.merge(view:)
      assert_response :success
      html = response.parsed_body['html']
      assert_includes html, "data-diff-view-target=\"#{view}View\""
      refute_includes html, "data-diff-view-target=\"#{view == 'split' ? 'unified' : 'split'}View\""
    end
  end

  # --- raw ---------------------------------------------------------------------

  def test_raw_serves_file_bytes
    sign_in bob
    get "#{base}/raw/#{blob_id('src/app.txt')}", params: { ref: main, path: 'src/app.txt' }
    assert_response :success
    assert_equal "app version two\n", response.body
    assert_match %r{\Atext/plain}, response.media_type
    assert_match(/\Ainline; filename="app.txt"/, response.headers['Content-Disposition'])

    get "#{base}/raw/#{blob_id('bin.dat')}", params: { ref: main, path: 'bin.dat' }
    assert_response :success
    assert_equal "\x00\x01\x02binary".b, response.body.b
    assert_match(/\Ainline; filename="bin.dat"/, response.headers['Content-Disposition'])

    # The blob is looked up by oid; path only supplies the file name
    get "#{base}/raw/#{'0' * 40}", params: { ref: main, path: 'src/app.txt' }
    assert_response :not_found
  end

  # --- raw of large files ---------------------------------------------------------

  # Own sandbox repo (not the shared :repo fixture, whose exact commit
  # history other cases assert on): a single commit with one file over
  # Repos::BlobService::RENDERABLE_TEXT_LIMIT (2MB). The blob page gets no
  # rendered preview above the limit, but /raw still serves the full bytes
  # (raw_data is not capped by the same limit).
  shared_fixture(:large_file_repo) do
    large_repo = IntegrationTests::Fixtures.create_repo(team, path: 'code-pages-large', user: administrator)
    content = 'a' * (Repos::BlobService::RENDERABLE_TEXT_LIMIT + 512.kilobytes)
    IntegrationTests::Fixtures.commit(large_repo, branch: large_repo.default_branch, user: administrator,
                                            message: 'itest: large file',
                                            files: [ { method: 'add', path: 'big.txt', content: } ])
    Repo.find(large_repo.id)
  end

  def test_raw_serves_full_bytes_above_the_renderable_text_limit
    sign_in bob
    large_repo = large_file_repo
    large_base = "/#{large_repo.path_with_namespace}"
    large_ref  = large_repo.default_branch
    content = 'a' * (Repos::BlobService::RENDERABLE_TEXT_LIMIT + 512.kilobytes)
    blob_id = large_repo.repository.blob_at(large_ref, 'big.txt').id

    get "#{large_base}/raw/#{blob_id}", params: { ref: large_ref, path: 'big.txt' }
    assert_response :success
    assert_equal content.bytesize, response.body.bytesize,
                 'the raw endpoint is not capped by the renderable-text limit'

    get "#{large_base}/blob/#{blob_id}", params: { ref: large_ref, path: 'big.txt' }, headers: JSON_HEADERS
    assert_response :success
    payload = response.parsed_body
    assert payload['too_large'], 'the blob page marks the file too large to render'
    assert_nil payload['content']
  end

  # --- commits -------------------------------------------------------------------

  # Web commits (UserCommitFiles) are written by gitaly with the timezone Rails
  # passes on the Gitaly user: the application zone, not +0000.
  def test_web_commit_records_the_application_time_zone_offset
    branch = 'tz-offset'
    IntegrationTests::Fixtures.commit(repo, branch:, user: administrator, message: 'itest: tz offset',
                                            files: [ { method: 'add', path: 'tz.txt', content: "tz\n" } ])
    raw = head_commit(branch).raw_commit
    offset = Time.zone.now.formatted_offset(false)

    assert_equal offset, raw.author.timezone
    assert_equal offset, raw.committer.timezone
  end

  def test_commit_list_follows_the_ref
    sign_in bob
    get "#{base}/commits"
    assert_response :success
    assert_includes response.body, 'itest: bump app'
    assert_includes response.body, head_commit.short_id
    refute_includes response.body, 'itest: add feature file'

    get "#{base}/commits", params: { ref: FEATURE }
    assert_response :success
    assert_includes response.body, 'itest: add feature file'
    assert_includes response.body, 'itest: bump app', 'the branch carries the default branch history'
  end

  def test_commit_detail_and_file_content
    sign_in bob
    sha = head_commit.id
    get "#{base}/commit/#{sha}"
    assert_response :success
    assert_includes response.body, 'itest: bump app'
    assert_includes response.body, 'src/app.txt'
    assert_select '#compare-diff-list .diff-file-block', count: 0

    get "#{base}/commit_file", params: { sha:, path: 'src/app.txt' }
    assert_response :success
    rows = response.parsed_body['unified_html']
    assert_includes rows, 'diff-row-add'
    assert_includes rows, 'app version <span class="idiff left right">two</span>', 'inline diff markup is not escaped'
    assert_includes rows, 'app version <span class="idiff left right">one</span>', 'the removed line is kept as a del row'

    get "#{base}/commit/deadbeef00"
    assert_response :not_found

    get "#{base}/commit_file", params: { sha: }
    assert_response :bad_request
    get "#{base}/commit_file", params: { sha:, path: 'docs/guide.txt' }
    assert_response :not_found, 'the file is not part of this commit'
    get "#{base}/commit_file", params: { sha: 'deadbeef00', path: 'src/app.txt' }
    assert_response :not_found
  end

  # --- compare / diffs -------------------------------------------------------------

  def test_compare_loads_files_beyond_the_initial_patch_limit
    branch = 'large-compare'
    files = (1..205).map do |number|
      { method: 'add', path: format('large/file-%03d.txt', number), content: "file #{number} body\n" }
    end
    IntegrationTests::Fixtures.commit(repo, branch:, user: administrator,
                                            message: 'itest: add 205 compare files', files:)

    sign_in bob
    get "#{base}/compare/#{main}...#{branch}"
    assert_response :success
    assert_select '#compare-panel-files [data-file-path]', count: 205
    assert_select '#compare-diff-list .diff-file-block', count: 0

    get "#{base}/diffs/compare_diffs", params: { from: main, to: branch, page: 201 }
    assert_response :success
    assert_includes response.parsed_body['html'], 'large/file-205.txt'
    refute response.parsed_body['has_more']

    get "#{base}/diffs/compare_diffs", params: { from: main, to: branch, path: 'large/file-205.txt' }
    assert_response :success
    assert_includes response.parsed_body['html'], 'file 205 body'
  end

  def test_compare_page_and_paged_endpoints
    sign_in bob
    get "#{base}/compare/#{main}...#{FEATURE}"
    assert_response :success
    assert_includes response.body, 'itest: add feature file'
    assert_includes response.body, 'feature.txt'
    refute_includes response.body, 'itest: bump app', 'commits already on the base are not listed'

    get "#{base}/diffs/compare_commits", params: { from: main, to: FEATURE }
    assert_response :success
    assert_includes response.parsed_body['html'], 'itest: add feature file'
    refute response.parsed_body['has_more']

    get "#{base}/diffs/compare_diffs", params: { from: main, to: FEATURE }
    assert_response :success
    assert_includes response.parsed_body['html'], 'feature.txt'

    get "#{base}/diffs/compare_diffs", params: { from: main, to: FEATURE, path: 'feature.txt' }
    assert_response :success
    assert_includes response.parsed_body['html'], 'feature body'
    get "#{base}/diffs/compare_diffs", params: { from: main, to: FEATURE, path: 'src/app.txt' }
    assert_response :not_found

    get "#{base}/diffs/file_content", params: { from: main, to: FEATURE, path: 'feature.txt' }
    assert_response :success
    assert_includes response.parsed_body['unified_html'], 'feature body'
    get "#{base}/diffs/file_content", params: { sha: head_commit.id, path: 'src/app.txt' }
    assert_response :success
    assert_includes response.parsed_body['unified_html'], '<span class="idiff left right">two</span>'
    get "#{base}/diffs/file_content", params: { path: 'feature.txt' }
    assert_response :bad_request
  end

  # A patch over git_diff_limit.max_patch_bytes arrives without a body: both
  # diff views must name that limit (and link the file) instead of an empty
  # block; raising the setting renders the same file at once.
  def test_too_large_diff_names_the_patch_limit_and_follows_the_setting
    branch = 'large-diff'
    # Few long lines: over the patch limit, yet small enough rendered to stay
    # under the preview's response budget (DiffPreview::RESPONSE_BYTES)
    content = (1..500).map { |i| "generated line #{i} #{'x' * 500}\n" }.join
    assert_operator content.bytesize, :>, GitObject::Diff::DEFAULT_MAX_PATCH_BYTES
    assert_operator content.bytesize, :<, GitObject::Diff::MAX_PATCH_BYTES_UPPER_BOUND
    IntegrationTests::Fixtures.commit(repo, branch:, user: administrator, message: 'itest: add large file',
                                            files: [ { method: 'add', path: 'large.txt', content: } ])
    sign_in bob
    patch_of_large = lambda do
      get "#{base}/diffs/compare_diffs", params: { from: main, to: branch, path: 'large.txt' }
      assert_response :success
      response.parsed_body['html']
    end

    html = patch_of_large.call
    assert_includes html, '200 KB'
    assert_includes html, 'max_patch_bytes'
    assert_includes html, I18n.t('repos.commits.show.view_file')
    refute_includes html, 'generated line 1', 'no patch body is rendered'

    commit = head_commit(branch)
    get "#{base}/diffs/pull_preview", params: { from: commit.parent_id, to: commit.id }
    assert_response :success
    assert_includes response.parsed_body['html'], 'max_patch_bytes'

    # The row may already exist (db/seeds/004_system_settings.rb seeds every
    # section), so update it in place and restore the original value afterwards.
    setting = SystemSetting.find_or_initialize_by(key: 'git_diff_limit')
    original = setting.new_record? ? nil : setting.value
    begin
      setting.value = { 'max_patch_bytes' => GitObject::Diff::MAX_PATCH_BYTES_UPPER_BOUND }
      setting.save!(validate: false)
      SystemSetting.reset_cache
      html = patch_of_large.call
      assert_includes html, 'generated line 1', 'a raised limit applies without a restart'
      refute_includes html, 'max_patch_bytes'
    ensure
      if original.nil?
        SystemSetting.where(key: 'git_diff_limit').delete_all
      else
        SystemSetting.where(key: 'git_diff_limit').update_all(value: original)
      end
      SystemSetting.reset_cache
    end
  end

  # --- access --------------------------------------------------------------------------

  def test_private_repo_pages_reject_non_members
    sha = head_commit.id
    paths = [
      "#{base}/tree/#{main}", "#{base}/logs_tree/#{main}",
      "#{base}/raw/#{blob_id('src/app.txt')}?ref=#{main}&path=src/app.txt",
      "#{base}/commits", "#{base}/commit/#{sha}", "#{base}/commit_file?sha=#{sha}&path=src/app.txt",
      "#{base}/compare/#{main}...#{FEATURE}", "#{base}/diffs/compare_commits?from=#{main}&to=#{FEATURE}",
      "#{base}/diffs/compare_diffs?from=#{main}&to=#{FEATURE}"
    ]

    sign_in outsider
    paths.each do |path|
      get path
      assert_response :not_found, path
    end

    reset!
    get "#{base}/tree/#{main}"
    assert_response :redirect
    assert_match %r{/login}, response.location
  end
end
