# frozen_string_literal: true

require_relative '../../../test_helper'

# Read-only wiki API on a repo wiki built just-in-time (content lives in
# Gitaly, so the page is created through the wiki service — see
# docs/integration_test_plan.md §5).
class WikiIntegrationTest < IntegrationTests::TestCase
  # One repo + page for the whole class: every case only reads them
  shared_fixture(:wiki_repo) { IntegrationTests::Fixtures.create_repo(demo_team, path: 'itest-wiki') }
  shared_fixture(:wiki_node) do
    IntegrationTests::Fixtures.wiki_page(wiki_repo, title: 'itest wiki page', content: "itest wiki content\n")
  end

  setup do
    @repo  = wiki_repo
    @node  = wiki_node
    @token = token_for(alice, 'wiki:read')
    @base  = "#{repo_url(@repo.path_with_namespace)}/wiki"
  end

  def test_lists_the_page_tree
    resp = api_get("#{@base}/pages", token: @token)
    assert_status 200, resp

    assert(resp.json.any? { |n| n['id'] == @node.id && n['type'] == 'file' && n.key?('parent_id') })
  end

  def test_shows_a_page_with_its_content
    resp = api_get("#{@base}/pages/#{@node.id}", token: @token)
    assert_status 200, resp

    assert_equal @node.git_path, resp.json['path']
    assert resp.json.key?('content')
  end

  def test_lists_page_history_with_pagination_headers_and_reads_a_version
    resp = api_get("#{@base}/pages/#{@node.id}/history", token: @token, per_page: 1)
    assert_status 200, resp
    assert_paginated resp
    refute_empty resp.json, 'the fixture page has no history'

    sha = resp.json.first['id']
    version = api_get("#{@base}/pages/#{@node.id}/history/#{sha}", token: @token)
    assert_status 200, version
    assert_equal sha, version.json['sha']
    assert_equal @node.id, version.json.dig('page', 'id')
    assert_equal sha, version.json.dig('commit', 'id')
  end

  def test_returns_404_for_an_unknown_version
    resp = api_get("#{@base}/pages/#{@node.id}/history/0000000", token: @token)
    assert_error resp, 404, 'not_found'
  end

  def test_returns_404_for_a_missing_page
    resp = api_get("#{@base}/pages/0", token: @token)
    assert_error resp, 404, 'not_found'
  end

  def test_searches_pages_by_name
    resp = api_get("#{@base}/search", token: @token, q: @node.name)
    assert_status 200, resp
    assert_paginated resp

    assert(resp.json.any? { |n| n['id'] == @node.id })
  end

  def test_requires_q_for_search
    resp = api_get("#{@base}/search", token: @token)
    assert_error resp, 422, 'validation_failed'
  end

  def test_requires_the_wiki_read_scope
    resp = api_get("#{@base}/pages", token: token_for(alice, 'repo:read'))
    assert_error resp, 403, 'insufficient_scope'
  end

  def test_requires_a_token
    resp = api_get("#{@base}/pages", token: nil)
    assert_status 401, resp
  end
end
