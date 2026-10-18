# frozen_string_literal: true

require_relative 'e2e_helper'

# Integration: a repository created through the API, then every wiki and
# issue endpoint exercised in it as one flow per resource. Needs
# API_E2E_ALLOW_WRITE=1 and the repo / wiki / ticket write scopes.
#
# - Wiki: in personal_sandbox_repo (API_E2E_PERSONAL_SANDBOX_REPO, default
#   "<API_E2E_USER>/e2e-sandbox"), created on first use.
# - Issues: the same flow in the personal sandbox (built-in `repo_issue` type)
#   and in the team sandbox_repo (API_E2E_SANDBOX_REPO, the team's `issue` type).
#
# The data of each run is KEPT for inspection afterwards: pages, issues and
# comments are named "e2e-<timestamp>". DELETE is exercised on separate
# "...-deleted" items only.
class RepoLifecycleE2ETest < ApiE2E::TestCase
  REPOS = '/namespaces/{namespace_path}/repos'
  R     = "#{REPOS}/{repo_path}"
  PAGE  = "#{R}/wiki/pages/{sort_id}"
  ISSUE = "#{R}/issues/{ident}"
  NOTE  = "#{ISSUE}/comments/{id}"

  def e2e_name = "e2e-#{Time.now.strftime('%Y%m%d-%H%M%S')}-#{rand(1000)}"

  def test_create_repo_in_own_namespace
    full_path = personal_sandbox_repo
    resp = get(repo_url(full_path))
    assert_status 200, resp
    assert_matches_spec resp, :get, R

    listed = get("/namespaces/#{user_path}/repos", search: full_path.split('/', 2).last)
    assert_status 200, listed
    repo = listed.json.find { |r| r['path'] == full_path }
    refute_nil repo, "#{full_path} is listed in #{user_path}"
    assert_equal({ 'kind' => 'user', 'path' => user_path }, repo['namespace'].slice('kind', 'path'))
    assert repo['private'], 'visibility defaults to private'

    taken = post("/namespaces/#{user_path}/repos", { path: full_path.split('/', 2).last })
    assert_error taken, 422, 'validation_failed'
    assert taken.json.dig('error', 'details', 'path'), taken.body
  end

  def test_wiki_crud_in_personal_repo
    base = "#{repo_url(personal_sandbox_repo)}/wiki"
    title = e2e_name

    created = post("#{base}/pages", { title:, content: 'v1', message: 'e2e: create' })
    assert_status 201, created
    assert_matches_spec created, :post, "#{R}/wiki/pages"
    page = created.json
    url = "#{base}/pages/#{page['id']}"
    assert_equal [ title, 'v1' ], page.values_at('name', 'content')
    assert_includes created.header('location').to_s, "/wiki/pages/#{page['id']}"

    list = get("#{base}/pages")
    assert_status 200, list
    assert_matches_spec list, :get, "#{R}/wiki/pages"
    assert_includes list.json.map { |p| p['id'] }, page['id']

    shown = get(url)
    assert_status 200, shown
    assert_matches_spec shown, :get, PAGE
    assert_equal 'v1', shown.json['content']

    found = get("#{base}/search", q: title)
    assert_status 200, found
    assert_matches_spec found, :get, "#{R}/wiki/search"
    assert_includes found.json.map { |p| p['id'] }, page['id']

    edited = patch(url, { content: 'v2', last_updated_at: shown.json['last_updated_at'], message: 'e2e: edit' })
    assert_status 200, edited
    assert_matches_spec edited, :patch, PAGE
    assert_equal 'v2', edited.json['content']

    history = get("#{url}/history")
    assert_status 200, history
    assert_paginated history
    assert_matches_spec history, :get, "#{PAGE}/history"
    assert_operator history.json.size, :>=, 2

    first = history.json.last
    version = get("#{url}/history/#{first['id']}")
    assert_status 200, version
    assert_matches_spec version, :get, "#{PAGE}/history/{sha}"
    assert_equal 'v1', version.json['content'], 'the oldest version keeps the original content'

    # History follows the current file path (like the Web wiki), so it is
    # checked before the rename
    renamed = patch(url, { title: "#{title}-renamed" })
    assert_status 200, renamed
    assert_equal [ "#{title}-renamed", 'v2' ], renamed.json.values_at('name', 'content')

    throwaway = post("#{base}/pages", { title: "#{title}-deleted", content: 'to be deleted' })
    assert_status 201, throwaway
    throwaway_url = "#{base}/pages/#{throwaway.json['id']}"
    deleted = delete(throwaway_url)
    assert_equal 204, deleted.status
    assert_matches_spec deleted, :delete, PAGE
    assert_error get(throwaway_url), 404, 'not_found'
    refute_includes get("#{base}/pages").json.map { |p| p['id'] }, throwaway.json['id']
    assert_includes get("#{base}/pages").json.map { |p| p['id'] }, page['id'], 'the main page is kept'
  end

  def test_issue_crud_in_personal_repo
    issue_crud(personal_sandbox_repo, 'repo_issue') do |base, issue|
      assert_equal 0, issue['team_id']
      # Personal repos have no sprints
      no_sprint = post(base, { title: "#{issue['title']}-sprint", sprint_id: 1 })
      assert_error no_sprint, 422, 'validation_failed'
      assert_matches_spec no_sprint, :post, "#{R}/issues"
    end
  end

  def test_issue_crud_in_team_repo
    issue_crud(sandbox_repo, 'issue') { |_base, issue| refute_equal 0, issue['team_id'] }
  end

  private

  # Create / list / show / edit / flat check / comments / delete in one repo;
  # yields (issues_url, issue) for repo-specific checks
  def issue_crud(full_path, type_name)
    base = "#{repo_url(full_path)}/issues"
    title = e2e_name

    created = post(base, { title:, description: 'v1' })
    assert_status 201, created
    assert_matches_spec created, :post, "#{R}/issues"
    issue = created.json
    url = "#{base}/#{issue['ident']}"
    assert_equal [ title, 'v1', full_path ], [ issue['title'], issue['description'], issue.dig('repo', 'path') ]
    assert_equal [ user_path, type_name ], [ issue.dig('author', 'username'), issue.dig('ticket_type', 'type_name') ]
    yield base, issue

    list = get(base, q: title)
    assert_status 200, list
    assert_matches_spec list, :get, "#{R}/issues"
    assert_equal [ issue['id'] ], list.json.map { |t| t['id'] }

    shown = get(url)
    assert_status 200, shown
    assert_matches_spec shown, :get, ISSUE

    edited = patch(url, { title: "#{title}-edited", description: 'v2' })
    assert_status 200, edited
    assert_matches_spec edited, :patch, ISSUE
    assert_equal [ "#{title}-edited", 'v2' ], get(url).json.values_at('title', 'description')

    # Repo issues are flat: parent_ident is ignored, the issue stays root-level
    flat = post(base, { title: "#{title}-flat", parent_ident: issue['ident'] })
    assert_status 201, flat
    assert_equal [ 0, 0 ], [ flat.json['parent_id'], get(url).json['parent_id'] ]

    comment_flow(url)

    # DELETE on a separate issue; the main issue is kept
    doomed = post(base, { title: "#{title}-deleted" })
    assert_status 201, doomed
    doomed_url = "#{base}/#{doomed.json['ident']}"
    deleted = delete(doomed_url)
    assert_equal 204, deleted.status
    assert_matches_spec deleted, :delete, ISSUE
    assert_error get(doomed_url), 404, 'not_found'
    assert_status 200, get(url)
  end

  def comment_flow(issue_url)
    url = "#{issue_url}/comments"

    created = post(url, { body: 'e2e comment' })
    assert_status 201, created
    assert_matches_spec created, :post, "#{ISSUE}/comments"
    note = created.json

    list = get(url)
    assert_status 200, list
    assert_matches_spec list, :get, "#{ISSUE}/comments"
    assert_equal [ note['id'] ], list.json.map { |c| c['id'] }

    edited = patch("#{url}/#{note['id']}", { body: 'e2e comment edited' })
    assert_status 200, edited
    assert_matches_spec edited, :patch, NOTE
    assert_equal 'e2e comment edited', edited.json['body']

    doomed = post(url, { body: 'e2e comment to be deleted' })
    assert_status 201, doomed
    removed = delete("#{url}/#{doomed.json['id']}")
    assert_equal 204, removed.status
    assert_matches_spec removed, :delete, NOTE
    assert_equal [ note['id'] ], get(url).json.map { |c| c['id'] }, 'the edited comment is kept'
  end
end
