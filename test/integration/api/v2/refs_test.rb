# frozen_string_literal: true

require_relative '../../../test_helper'
require 'cgi'

# Refs: branches, tags and releases under
# /namespaces/{namespace_path}/repos/{repo_path}.
# Every case prepares its own ref state just-in-time in the demo team
# (docs/integration_test_plan.md §4/§5): read cases use refs_repo — two extra
# branches, two annotated tags and a release on each, the minimum the
# pagination cases need; write cases run against their own sandbox repo and
# delete what they create; the empty-repo case uses a repo created without
# commits. Names and ids are derived from responses.
class RefsIntegrationTest < IntegrationTests::TestCase
  R = '/namespaces/{namespace_path}/repos/{repo_path}'
  FIXTURE_TAG     = 'e2e-tag-fixture'
  FIXTURE_RELEASE = 'e2e-release-fixture'

  # Every read operation, for the auth checks
  READ_OPERATIONS = %w[
    /refs /branches /branch /tags /tag /releases /releases/{id}
  ].freeze

  # --- helpers -----------------------------------------------------------

  def base = repo_url("#{team_path}/#{refs_repo.path}")

  def op(suffix) = "#{R}#{suffix}"

  # The read fixture: a demo-team repo with the ref state the list cases
  # assert on. Pagination cases need two branches / tags / releases; both
  # releases sit on the pre-created tags, so tags_count stays deterministic.
  def refs_repo
    @refs_repo ||= begin
      repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'e2e-refs',
                                                           files: { 'docs/e2e.md' => "refs fixture\n" })
      IntegrationTests::Fixtures.branch(repo, name: 'e2e/feature-one')
      IntegrationTests::Fixtures.branch(repo, name: 'e2e/feature-two')
      IntegrationTests::Fixtures.tag(repo, name: 'e2e-tag-one')
      IntegrationTests::Fixtures.tag(repo, name: 'e2e-tag-two')
      IntegrationTests::Fixtures.release(repo, tag_version: 'e2e-tag-one', title: 'e2e release one')
      IntegrationTests::Fixtures.release(repo, tag_version: 'e2e-tag-two', title: 'e2e release two')
      repo
    end
  end

  def summary
    @summary ||= api_get(base).tap { |r| assert_status 200, r }.json
  end

  def default_branch = summary['default_branch']

  # A repo without any commit, built on demand
  def empty_repo_url
    @empty_repo_url ||= begin
      repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'e2e-refs-empty', readme: false)
      repo_url("#{team_path}/#{repo.path}")
    end
  end

  # Write cases run in their own repo: nothing they leave behind can affect
  # another case (create_repo auto-uniquifies the path within the run).
  def sandbox
    @sandbox ||= begin
      repo = IntegrationTests::Fixtures.create_repo(demo_team, path: 'e2e-refs-sandbox')
      repo_url("#{team_path}/#{repo.path}")
    end
  end

  def sandbox_default_branch
    @sandbox_default_branch ||= api_get(sandbox).tap { |r| assert_status 200, r }.json['default_branch']
  end

  # /branch?name= or /tag?name=
  def named_url(url, kind, name) = "#{url}/#{kind}?name=#{CGI.escape(name)}"
  def branch_url(url, name) = named_url(url, 'branch', name)

  def unique_name = "e2e/branch-#{Time.now.to_i}-#{rand(1000)}"

  # Creates a branch in the sandbox, yields it and always deletes it again
  def with_branch(name = unique_name)
    resp = api_post("#{sandbox}/branches", { name:, ref: sandbox_default_branch })
    assert_status 201, resp
    yield name, resp
  ensure
    api_delete(branch_url(sandbox, name)) if resp&.status == 201
  end

  # The fixed sandbox tag, created on first use
  def fixture_tag
    resp = api_get("#{sandbox}/tag", name: FIXTURE_TAG)
    return resp.json if resp.status == 200

    created = api_post("#{sandbox}/tags", { name: FIXTURE_TAG, message: 'e2e fixture' })
    assert_status 201, created
    assert_matches_spec created, :post, op('/tags')
    created.json
  end

  # The fixed sandbox release, created on first use
  def fixture_release
    found = api_get("#{sandbox}/releases", per_page: 100).json.find { |r| r['tag_version'] == FIXTURE_RELEASE }
    return api_get("#{sandbox}/releases/#{found['id']}").json if found

    created = api_post("#{sandbox}/releases", { tag_version: FIXTURE_RELEASE, title: 'e2e release', description: 'e2e notes' })
    assert_status 201, created
    assert_matches_spec created, :post, op('/releases')
    assert_includes created.header('location').to_s, "/releases/#{created.json['id']}"
    created.json
  end

  # --- GET R/refs --------------------------------------------------------

  def test_refs_branches_by_default
    resp = api_get("#{base}/refs")
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/refs')

    assert_equal 'branches', resp.json['type']
    assert_equal default_branch, resp.json['default_branch']
    assert_includes resp.json['refs'].map { |r| r['name'] }, default_branch
  end

  def test_refs_tags_and_filter
    tags = api_get("#{base}/tags", per_page: 100).json.map { |t| t['name'] }

    resp = api_get("#{base}/refs", type: 'tags')
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/refs')
    assert_equal tags.sort, resp.json['refs'].map { |r| r['name'] }.sort

    filtered = api_get("#{base}/refs", q: default_branch).json['refs'].map { |r| r['name'] }
    assert_includes filtered, default_branch
    assert(filtered.all? { |name| name.downcase.include?(default_branch.downcase) })
  end

  def test_refs_rejects_unknown_type
    resp = api_get("#{base}/refs", type: 'heads')
    assert_error resp, 422, 'validation_failed'
    assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', 'type')
    assert_matches_spec resp, :get, op('/refs')
  end

  # --- GET R/branches ----------------------------------------------------

  def test_branches_list
    resp = api_get("#{base}/branches", per_page: 100)
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, op('/branches')

    assert_equal summary['branches_count'], resp.header('x-total-count').to_i
    defaults = resp.json.select { |b| b['default'] }
    assert_equal [ default_branch ], defaults.map { |b| b['name'] }
  end

  def test_branches_paginate
    first  = api_get("#{base}/branches", per_page: 1)
    second = api_get("#{base}/branches", per_page: 1, page: 2)
    assert_equal 1, second.json.size
    refute_equal first.json.first['name'], second.json.first['name']
    assert_equal summary['branches_count'].to_s, first.header('x-total-pages')
    assert_includes first.header('link').to_s, 'rel="next"'
  end

  def test_branches_scope_sort_and_search
    all = api_get("#{base}/branches", per_page: 100).header('x-total-count').to_i
    active = api_get("#{base}/branches", scope: 'active', per_page: 100)
    stale  = api_get("#{base}/branches", scope: 'stale', per_page: 100)
    assert(active.json.all? { |b| b['state'] == 'active' })
    assert(stale.json.all? { |b| b['state'] == 'stale' })
    assert_equal all, active.header('x-total-count').to_i + stale.header('x-total-count').to_i

    first, *names = api_get("#{base}/branches", sort: 'name_asc', per_page: 100).json.map { |b| b['name'] }
    assert_equal default_branch, first, 'the default branch is pinned first'
    assert_equal names.sort, names

    resp = api_get("#{base}/branches", q: default_branch)
    assert_includes resp.json.map { |b| b['name'] }, default_branch
  end

  def test_branches_reject_invalid_enums
    { scope: 'merged', sort: 'name' }.each do |name, value|
      resp = api_get("#{base}/branches", name => value)
      assert_error resp, 422, 'validation_failed'
      assert_equal [ 'is invalid' ], resp.json.dig('error', 'details', name.to_s)
      assert_matches_spec resp, :get, op('/branches')
    end
  end

  # --- GET R/branch ------------------------------------------------------

  def test_show_default_branch
    resp = api_get("#{base}/branch", name: default_branch)
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/branch')
    assert_equal default_branch, resp.json['name']
    assert resp.json['default']
    refute_nil resp.json.dig('commit', 'id')
  end

  def test_show_missing_or_unnamed_branch
    resp = api_get("#{base}/branch", name: 'no-such-branch-e2e')
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, op('/branch')

    resp = api_get("#{base}/branch")
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :get, op('/branch')
  end

  # --- GET R/tags --------------------------------------------------------

  def test_tags_list_and_search
    resp = api_get("#{base}/tags")
    assert_status 200, resp
    assert_paginated resp
    assert_matches_spec resp, :get, op('/tags')
    assert_equal summary['tags_count'], resp.header('x-total-count').to_i

    tag = resp.json.first
    found = api_get("#{base}/tags", q: tag['name']).json.map { |t| t['name'] }
    assert_includes found, tag['name']
    assert_empty api_get("#{base}/tags", q: 'zzz-e2e-no-match').json
  end

  def test_tags_paginate
    resp = api_get("#{base}/tags", per_page: 1, page: 2)
    assert_status 200, resp
    assert_equal 1, resp.json.size
    assert_equal summary['tags_count'].to_s, resp.header('x-total-pages')
  end

  # --- GET R/tag ---------------------------------------------------------

  def test_show_tag
    tag = api_get("#{base}/tags").json.first
    refute_nil tag, 'refs_repo seeds two tags'

    resp = api_get("#{base}/tag", name: tag['name'])
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/tag')
    assert_equal tag.slice('name', 'message'), resp.json.slice('name', 'message')

    assert_error api_get("#{base}/tag", name: 'no-such-tag-e2e'), 404, 'not_found'
    resp = api_get("#{base}/tag")
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :get, op('/tag')
  end

  # --- GET R/releases ----------------------------------------------------

  def test_releases_list_and_show
    list = api_get("#{base}/releases")
    assert_status 200, list
    assert_paginated list
    assert_matches_spec list, :get, op('/releases')
    assert_equal summary['releases_count'], list.header('x-total-count').to_i

    release = list.json.first
    resp = api_get("#{base}/releases/#{release['id']}")
    assert_status 200, resp
    assert_matches_spec resp, :get, op('/releases/{id}')
    assert_equal release.slice('id', 'title', 'tag_version'), resp.json.slice('id', 'title', 'tag_version')
  end

  def test_releases_paginate
    resp = api_get("#{base}/releases", per_page: 1, page: 2)
    assert_status 200, resp
    assert_equal 1, resp.json.size
    assert_includes resp.header('link').to_s, 'rel="prev"'
  end

  def test_release_unknown_id
    resp = api_get("#{base}/releases/999999999")
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :get, op('/releases/{id}')
  end

  # --- branch writes (sandbox) -----------------------------------------

  def test_create_rename_and_delete
    with_branch do |name, created|
      assert_matches_spec created, :post, op('/branches')
      assert_equal name, created.json['name']
      refute created.json['default']
      assert_includes created.header('location').to_s, "/branch?name=#{CGI.escape(name)}"

      resp = api_get("#{sandbox}/branch", name:)
      assert_status 200, resp
      assert_equal created.json.dig('commit', 'id'), resp.json.dig('commit', 'id')

      dup = api_post("#{sandbox}/branches", { name:, ref: sandbox_default_branch })
      assert_error dup, 409, 'conflict'
      assert_matches_spec dup, :post, op('/branches')

      new_name = "#{name}-renamed"
      renamed = api_patch(branch_url(sandbox, name), { new_name: })
      assert_status 200, renamed
      assert_matches_spec renamed, :patch, op('/branch')
      assert_equal new_name, renamed.json['name']
      assert_error api_get("#{sandbox}/branch", name:), 404, 'not_found'

      deleted = api_delete(branch_url(sandbox, new_name))
      assert_status 204, deleted
      assert_matches_spec deleted, :delete, op('/branch')
      assert_error api_get("#{sandbox}/branch", name: new_name), 404, 'not_found'
    ensure
      api_delete(branch_url(sandbox, "#{name}-renamed")) if name
    end
  end

  def test_create_defaults_to_the_default_branch
    name = unique_name
    resp = api_post("#{sandbox}/branches", { name: })
    assert_status 201, resp
    head = api_get("#{sandbox}/branch", name: sandbox_default_branch).json.dig('commit', 'id')
    assert_equal head, resp.json.dig('commit', 'id')
  ensure
    api_delete(branch_url(sandbox, name)) if resp&.status == 201
  end

  def test_create_validation
    [ {}, { name: 'bad..name' }, { name: 'e2e/bad name' } ].each do |body|
      resp = api_post("#{sandbox}/branches", body)
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, op('/branches')
    end

    resp = api_post("#{sandbox}/branches", { name: unique_name, ref: 'no-such-ref-e2e' })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :post, op('/branches')
  end

  def test_rename_validation
    with_branch do |name|
      resp = api_patch(branch_url(sandbox, name), {})
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :patch, op('/branch')

      resp = api_patch(branch_url(sandbox, name), { new_name: sandbox_default_branch })
      assert_error resp, 409, 'conflict'
      assert_matches_spec resp, :patch, op('/branch')
    end

    resp = api_patch(branch_url(sandbox, 'no-such-branch-e2e'), { new_name: unique_name })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :patch, op('/branch')
  end

  def test_delete_default_or_missing_branch
    resp = api_delete(branch_url(sandbox, sandbox_default_branch))
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :delete, op('/branch')

    resp = api_delete(branch_url(sandbox, 'no-such-branch-e2e'))
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :delete, op('/branch')
  end

  # --- tag writes (sandbox) ----------------------------------------------

  def test_create_and_update_tag
    tag = fixture_tag
    assert_equal FIXTURE_TAG, tag['name']

    dup = api_post("#{sandbox}/tags", { name: FIXTURE_TAG })
    assert_error dup, 409, 'conflict'
    assert_matches_spec dup, :post, op('/tags')

    message = "e2e message #{Time.now.to_i}"
    resp = api_patch(named_url(sandbox, 'tag', FIXTURE_TAG), { message: })
    assert_status 200, resp
    assert_matches_spec resp, :patch, op('/tag')
    assert_equal message, resp.json['message']
    assert_equal tag.dig('commit', 'id'), resp.json.dig('commit', 'id'), 'the tag stays on its commit'
    assert_equal message, api_get("#{sandbox}/tag", name: FIXTURE_TAG).json['message']
  end

  def test_create_tag_validation
    [ {}, { name: 'bad..tag' } ].each do |body|
      resp = api_post("#{sandbox}/tags", body)
      assert_error resp, 422, 'validation_failed'
      assert_matches_spec resp, :post, op('/tags')
    end

    resp = api_post("#{sandbox}/tags", { name: "e2e-never-#{Time.now.to_i}", ref: 'no-such-ref-e2e' })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :post, op('/tags')
  end

  def test_update_tag_validation
    resp = api_patch(named_url(sandbox, 'tag', 'no-such-tag-e2e'), { message: 'x' })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :patch, op('/tag')

    resp = api_patch(named_url(sandbox, 'tag', FIXTURE_TAG), {})
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :patch, op('/tag')
  end

  # --- release writes (sandbox) ------------------------------------------

  def test_create_and_update_release
    release = fixture_release
    assert_equal FIXTURE_RELEASE, release['tag_version']
    assert_status 200, api_get("#{sandbox}/tag", name: FIXTURE_RELEASE)

    dup = api_post("#{sandbox}/releases", { tag_version: FIXTURE_RELEASE, title: 'dup', description: 'dup' })
    assert_error dup, 422, 'validation_failed'
    assert_matches_spec dup, :post, op('/releases')

    title = "e2e release #{Time.now.to_i}"
    resp = api_patch("#{sandbox}/releases/#{release['id']}", { title:, description: "notes #{title}", prerelease: true })
    assert_status 200, resp
    assert_matches_spec resp, :patch, op('/releases/{id}')
    assert_equal [ title, "notes #{title}", true, FIXTURE_RELEASE ],
                 resp.json.values_at('title', 'description', 'prerelease', 'tag_version')

    resp = api_patch("#{sandbox}/releases/#{release['id']}", { prerelease: false })
    assert_status 200, resp
    assert_equal [ title, false ], resp.json.values_at('title', 'prerelease'), 'unsent fields are kept'
  end

  def test_release_write_validation
    resp = api_post("#{sandbox}/releases", { title: 'no tag' })
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :post, op('/releases')
    assert_equal %w[tag_version description].sort, resp.json.dig('error', 'details').keys.sort

    resp = api_patch("#{sandbox}/releases/#{fixture_release['id']}", { title: '' })
    assert_error resp, 422, 'validation_failed'
    assert_matches_spec resp, :patch, op('/releases/{id}')

    resp = api_patch("#{sandbox}/releases/999999999", { title: 'x' })
    assert_error resp, 404, 'not_found'
    assert_matches_spec resp, :patch, op('/releases/{id}')
  end

  # --- Empty repo --------------------------------------------------------

  def test_empty_repo_lists_are_empty
    url = empty_repo_url

    %w[/branches /tags /commits /releases].each do |suffix|
      resp = api_get("#{url}#{suffix}")
      assert_status 200, resp
      assert_empty resp.json, "#{suffix} of an empty repo"
      assert_equal '0', resp.header('x-total-count')
    end
    assert_empty api_get("#{url}/files/search", q: 'a').json
    assert_empty api_get("#{url}/refs").json['refs']
  end

  # --- auth --------------------------------------------------------------

  def test_read_operations_require_valid_token
    READ_OPERATIONS.each do |suffix|
      resp = api_get("#{base}#{suffix.sub('{id}', '1')}", token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, :get, op(suffix)
    end
  end

  def test_write_operations_require_valid_token
    [
      [ :post, '/branches', "#{sandbox}/branches" ], [ :patch, '/branch', branch_url(sandbox, 'x') ],
      [ :delete, '/branch', branch_url(sandbox, 'x') ], [ :post, '/tags', "#{sandbox}/tags" ],
      [ :patch, '/tag', named_url(sandbox, 'tag', 'x') ], [ :post, '/releases', "#{sandbox}/releases" ],
      [ :patch, '/releases/{id}', "#{sandbox}/releases/1" ]
    ].each do |verb, spec, path|
      resp = public_send(:"api_#{verb}", path, { name: 'x' }, token: 'gsk_invalid')
      assert_error resp, 401, 'unauthorized'
      assert_matches_spec resp, verb, op(spec)
    end
  end
end
