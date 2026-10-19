# frozen_string_literal: true

require_relative '../../../test_helper'

# Integration: a repository created through the API, then every wiki and
# issue endpoint exercised in it as one flow per resource. The default token
# carries every scope, so the repo / wiki / ticket writes just run — no
# write gate anymore.
#
# - Wiki: in the personal sandbox repo ("<user>/itest-lifecycle-<hex>"),
#   created through the API on first use.
# - Issues: the same flow in the personal sandbox (built-in `repo_issue`
#   type) and in the team sandbox repo ("<demo-team>/itest-lifecycle-<hex>",
#   the team's `issue` type).
#
# Every run starts from a fresh database (bin/integration-test rebuilds
# gitskiff_test), so the creation flow is deterministic: each sandbox path
# is drawn once per run and shared by the cases of that run. The data of a
# run is KEPT for inspection afterwards: pages, issues and comments are
# named "itest-<timestamp>-<hex>". DELETE is exercised on separate
# "...-deleted" items only.
class RepoLifecycleIntegrationTest < IntegrationTests::TestCase
  REPOS = '/namespaces/{namespace_path}/repos'
  R     = "#{REPOS}/{repo_path}"
  PAGE  = "#{R}/wiki/pages/{sort_id}"
  ISSUE = "#{R}/issues/{ident}"
  NOTE  = "#{ISSUE}/comments/{id}"

  # Class-level memo (minitest runs each case on a fresh instance): one
  # sandbox repo per namespace per run, created by whichever case arrives
  # first. Cases are non-transactional and the database persists across
  # cases in a run, so a fixed path is never assumed free.
  def self.lifecycle_sandboxes = @lifecycle_sandboxes ||= {}

  def test_create_repo_in_own_namespace
    full_path = personal_sandbox_repo
    resp = api_get(repo_url(full_path))
    assert_status 200, resp
    assert_matches_spec resp, :get, R

    listed = api_get("/namespaces/#{user_path}/repos", search: full_path.split('/', 2).last)
    assert_status 200, listed
    repo = listed.json.find { |r| r['path'] == full_path }
    refute_nil repo, "#{full_path} is listed in #{user_path}"
    assert_equal({ 'kind' => 'user', 'path' => user_path }, repo['namespace'].slice('kind', 'path'))
    assert repo['private'], 'visibility defaults to private'

    taken = api_post("/namespaces/#{user_path}/repos", { path: full_path.split('/', 2).last })
    assert_error taken, 422, 'validation_failed'
    assert taken.json.dig('error', 'details', 'path'), taken.body
  end

  def test_wiki_crud_in_personal_repo
    base = "#{repo_url(personal_sandbox_repo)}/wiki"
    title = itest_name

    created = api_post("#{base}/pages", { title:, content: 'v1', message: 'itest: create' })
    assert_status 201, created
    assert_matches_spec created, :post, "#{R}/wiki/pages"
    page = created.json
    url = "#{base}/pages/#{page['id']}"
    assert_equal [ title, 'v1' ], page.values_at('name', 'content')
    assert_includes created.header('location').to_s, "/wiki/pages/#{page['id']}"

    list = api_get("#{base}/pages")
    assert_status 200, list
    assert_matches_spec list, :get, "#{R}/wiki/pages"
    assert_includes list.json.map { |p| p['id'] }, page['id']

    shown = api_get(url)
    assert_status 200, shown
    assert_matches_spec shown, :get, PAGE
    assert_equal 'v1', shown.json['content']

    found = api_get("#{base}/search", q: title)
    assert_status 200, found
    assert_matches_spec found, :get, "#{R}/wiki/search"
    assert_includes found.json.map { |p| p['id'] }, page['id']

    edited = api_patch(url, { content: 'v2', last_updated_at: shown.json['last_updated_at'], message: 'itest: edit' })
    assert_status 200, edited
    assert_matches_spec edited, :patch, PAGE
    assert_equal 'v2', edited.json['content']

    history = api_get("#{url}/history")
    assert_status 200, history
    assert_paginated history
    assert_matches_spec history, :get, "#{PAGE}/history"
    assert_operator history.json.size, :>=, 2

    first = history.json.last
    version = api_get("#{url}/history/#{first['id']}")
    assert_status 200, version
    assert_matches_spec version, :get, "#{PAGE}/history/{sha}"
    assert_equal 'v1', version.json['content'], 'the oldest version keeps the original content'

    # History follows the current file path (like the Web wiki), so it is
    # checked before the rename
    renamed = api_patch(url, { title: "#{title}-renamed" })
    assert_status 200, renamed
    assert_equal [ "#{title}-renamed", 'v2' ], renamed.json.values_at('name', 'content')

    throwaway = api_post("#{base}/pages", { title: "#{title}-deleted", content: 'to be deleted' })
    assert_status 201, throwaway
    throwaway_url = "#{base}/pages/#{throwaway.json['id']}"
    deleted = api_delete(throwaway_url)
    assert_equal 204, deleted.status
    assert_matches_spec deleted, :delete, PAGE
    assert_error api_get(throwaway_url), 404, 'not_found'
    refute_includes api_get("#{base}/pages").json.map { |p| p['id'] }, throwaway.json['id']
    assert_includes api_get("#{base}/pages").json.map { |p| p['id'] }, page['id'], 'the main page is kept'
  end

  def test_issue_crud_in_personal_repo
    issue_crud(personal_sandbox_repo, 'repo_issue') do |base, issue|
      assert_equal 0, issue['team_id']
      # Personal repos have no sprints
      no_sprint = api_post(base, { title: "#{issue['title']}-sprint", sprint_id: 1 })
      assert_error no_sprint, 422, 'validation_failed'
      assert_matches_spec no_sprint, :post, "#{R}/issues"
    end
  end

  def test_issue_crud_in_team_repo
    issue_crud(sandbox_repo, 'issue') { |_base, issue| refute_equal 0, issue['team_id'] }
  end

  private

  # Names carried a run timestamp in the old out-of-process recipe so runs
  # could coexist on one shared database; the fresh-database run keeps the
  # scheme (timestamp + random hex) so items stay identifiable after the run.
  def itest_name = "itest-#{Time.now.strftime('%Y%m%d-%H%M%S')}-#{SecureRandom.hex(3)}"

  # The personal sandbox (alice's own namespace) and the team sandbox (demo team)
  def personal_sandbox_repo = ensure_sandbox_repo(user_path)
  def sandbox_repo         = ensure_sandbox_repo(team_path)

  # Creates the repo with POST /namespaces/{namespace_path}/repos on first
  # use and reuses it for the rest of the run: repos cannot be deleted
  # through the API, so the lifecycle data stays in its own sandbox instead
  # of a shared fixture repo. On the fresh run database the per-run path is
  # always free, so creation (201) is asserted directly — no existence probe.
  def ensure_sandbox_repo(namespace_path)
    self.class.lifecycle_sandboxes[namespace_path] ||= begin
      full_path = "#{namespace_path}/itest-lifecycle-#{SecureRandom.hex(4)}"
      resp = api_post("/namespaces/#{namespace_path}/repos",
                      { path: full_path.split('/', 2).last, readme: true,
                        description: 'API v2 lifecycle integration tests' })
      assert_status 201, resp
      assert_matches_spec resp, :post, REPOS
      assert_equal full_path, resp.json['path']
      full_path
    end
  end

  # Create / list / show / edit / flat check / comments / delete in one repo;
  # yields (issues_url, issue) for repo-specific checks
  def issue_crud(full_path, type_name)
    base = "#{repo_url(full_path)}/issues"
    title = itest_name

    created = api_post(base, { title:, description: 'v1' })
    assert_status 201, created
    assert_matches_spec created, :post, "#{R}/issues"
    issue = created.json
    url = "#{base}/#{issue['ident']}"
    assert_equal [ title, 'v1', full_path ], [ issue['title'], issue['description'], issue.dig('repo', 'path') ]
    assert_equal [ user_path, type_name ], [ issue.dig('author', 'username'), issue.dig('ticket_type', 'type_name') ]
    yield base, issue

    list = api_get(base, q: title)
    assert_status 200, list
    assert_matches_spec list, :get, "#{R}/issues"
    assert_equal [ issue['id'] ], list.json.map { |t| t['id'] }

    shown = api_get(url)
    assert_status 200, shown
    assert_matches_spec shown, :get, ISSUE

    edited = api_patch(url, { title: "#{title}-edited", description: 'v2' })
    assert_status 200, edited
    assert_matches_spec edited, :patch, ISSUE
    assert_equal [ "#{title}-edited", 'v2' ], api_get(url).json.values_at('title', 'description')

    # Repo issues are flat: parent_ident is ignored, the issue stays root-level
    flat = api_post(base, { title: "#{title}-flat", parent_ident: issue['ident'] })
    assert_status 201, flat
    assert_equal [ 0, 0 ], [ flat.json['parent_id'], api_get(url).json['parent_id'] ]

    comment_flow(url)

    # DELETE on a separate issue; the main issue is kept
    doomed = api_post(base, { title: "#{title}-deleted" })
    assert_status 201, doomed
    doomed_url = "#{base}/#{doomed.json['ident']}"
    deleted = api_delete(doomed_url)
    assert_equal 204, deleted.status
    assert_matches_spec deleted, :delete, ISSUE
    assert_error api_get(doomed_url), 404, 'not_found'
    assert_status 200, api_get(url)
  end

  def comment_flow(issue_url)
    url = "#{issue_url}/comments"

    created = api_post(url, { body: 'itest comment' })
    assert_status 201, created
    assert_matches_spec created, :post, "#{ISSUE}/comments"
    note = created.json

    list = api_get(url)
    assert_status 200, list
    assert_matches_spec list, :get, "#{ISSUE}/comments"
    assert_equal [ note['id'] ], list.json.map { |c| c['id'] }

    edited = api_patch("#{url}/#{note['id']}", { body: 'itest comment edited' })
    assert_status 200, edited
    assert_matches_spec edited, :patch, NOTE
    assert_equal 'itest comment edited', edited.json['body']

    doomed = api_post(url, { body: 'itest comment to be deleted' })
    assert_status 201, doomed
    removed = api_delete("#{url}/#{doomed.json['id']}")
    assert_equal 204, removed.status
    assert_matches_spec removed, :delete, NOTE
    assert_equal [ note['id'] ], api_get(url).json.map { |c| c['id'] }, 'the edited comment is kept'
  end
end
